"""Disposable kernelcache restart-journal model; never imported by Eagle.

The model checks file and journal identity under one private directory FD. It
does not run XPF, pin kernel vnodes, or establish iPhone fsync durability.
"""

import hashlib
import json
import os
import stat
import uuid
from pathlib import Path


MAX_RECORD = 4096
MAX_IMAGE = 1 << 30
JOURNAL = "journal"
TEMP = "journal.tmp"


class UnsafeState(Exception):
    pass


def _identity(info):
    return [info.st_dev, info.st_ino]


class JournalCandidate:
    def __init__(self, directory: Path):
        named = directory.lstat()
        if not stat.S_ISDIR(named.st_mode):
            raise UnsafeState("directory path is not a directory")
        self.directory = directory
        self.fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY |
                          os.O_NOFOLLOW | os.O_CLOEXEC)
        opened = os.fstat(self.fd)
        if _identity(named) != _identity(opened):
            self.close()
            raise UnsafeState("directory changed while opening")

    def close(self):
        if self.fd >= 0:
            os.close(self.fd)
            self.fd = -1

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    def _directory_still_owned(self):
        try:
            named = self.directory.lstat()
            opened = os.fstat(self.fd)
        except OSError as error:
            raise UnsafeState("directory identity unreadable") from error
        if not stat.S_ISDIR(named.st_mode) or _identity(named) != _identity(opened):
            raise UnsafeState("directory pathname changed")

    def identity(self, name: str, maximum: int = MAX_IMAGE):
        self._directory_still_owned()
        try:
            fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK |
                         os.O_CLOEXEC, dir_fd=self.fd)
        except FileNotFoundError:
            return None
        except OSError as error:
            raise UnsafeState(f"cannot open {name} without following links") from error
        try:
            opened = os.fstat(fd)
            named = os.stat(name, dir_fd=self.fd, follow_symlinks=False)
            if (not stat.S_ISREG(opened.st_mode) or opened.st_nlink != 1 or
                opened.st_size < 0 or opened.st_size > maximum or
                _identity(opened) != _identity(named)):
                raise UnsafeState(f"unsafe {name} identity")
            return _identity(opened)
        except OSError as error:
            raise UnsafeState(f"cannot stat {name}") from error
        finally:
            os.close(fd)

    def digest(self, name: str, maximum: int = MAX_IMAGE):
        """Hash a bounded, checked FD, never a pathname reopened for each chunk.

        This detects stable changes at recovery. It does not prove what an
        opaque XPF pathname open consumed between two checks.
        """
        self._directory_still_owned()
        try:
            fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK |
                         os.O_CLOEXEC, dir_fd=self.fd)
        except FileNotFoundError:
            return None
        except OSError as error:
            raise UnsafeState(f"cannot open {name} for digest") from error
        try:
            before = os.fstat(fd)
            named = os.stat(name, dir_fd=self.fd, follow_symlinks=False)
            if (not stat.S_ISREG(before.st_mode) or before.st_nlink != 1 or
                before.st_size <= 0 or before.st_size > maximum or
                _identity(before) != _identity(named)):
                raise UnsafeState(f"unsafe {name} digest source")
            result = hashlib.sha256()
            remaining = before.st_size
            while remaining:
                chunk = os.read(fd, min(1 << 20, remaining))
                if not chunk:
                    raise UnsafeState(f"short {name} digest read")
                result.update(chunk)
                remaining -= len(chunk)
            if os.read(fd, 1):
                raise UnsafeState(f"{name} grew during digest")
            after = os.fstat(fd)
            named_after = os.stat(name, dir_fd=self.fd, follow_symlinks=False)
            if (_identity(before) != _identity(after) or
                _identity(before) != _identity(named_after) or
                not stat.S_ISREG(after.st_mode) or after.st_nlink != 1 or
                not stat.S_ISREG(named_after.st_mode) or named_after.st_nlink != 1 or
                before.st_size != after.st_size or
                before.st_mtime_ns != after.st_mtime_ns or
                before.st_ctime_ns != after.st_ctime_ns):
                raise UnsafeState(f"{name} changed during digest")
            return result.hexdigest()
        except OSError as error:
            raise UnsafeState(f"cannot hash {name}") from error
        finally:
            os.close(fd)

    def _temporary_exists(self):
        self._directory_still_owned()
        try:
            os.stat(TEMP, dir_fd=self.fd, follow_symlinks=False)
        except FileNotFoundError:
            return False
        return True

    def read_record(self):
        self._directory_still_owned()
        try:
            fd = os.open(JOURNAL, os.O_RDONLY | os.O_NOFOLLOW |
                         os.O_NONBLOCK | os.O_CLOEXEC, dir_fd=self.fd)
        except FileNotFoundError:
            return None
        except OSError as error:
            raise UnsafeState("journal cannot be opened safely") from error
        try:
            before = os.fstat(fd)
            if (not stat.S_ISREG(before.st_mode) or before.st_nlink != 1 or
                before.st_size <= 0 or before.st_size > MAX_RECORD):
                raise UnsafeState("journal size or type invalid")
            data = bytearray()
            while len(data) < before.st_size:
                chunk = os.read(fd, before.st_size - len(data))
                if not chunk:
                    raise UnsafeState("journal ended early")
                data.extend(chunk)
            if os.read(fd, 1):
                raise UnsafeState("journal grew while reading")
            after = os.fstat(fd)
            named = os.stat(JOURNAL, dir_fd=self.fd, follow_symlinks=False)
            if (_identity(before) != _identity(after) or
                _identity(before) != _identity(named) or
                before.st_size != after.st_size):
                raise UnsafeState("journal changed while reading")
            try:
                record = json.loads(data)
            except (UnicodeError, ValueError) as error:
                raise UnsafeState("journal encoding invalid") from error
            self._validate_record(record)
            return record
        except OSError as error:
            raise UnsafeState("journal read failed") from error
        finally:
            os.close(fd)

    @staticmethod
    def _validate_record(record):
        fields = {"schema", "operation", "phase", "model", "build",
                  "old_active", "old_active_digest", "active", "backup",
                  "parser_fd", "parser_digest"}
        if (not isinstance(record, dict) or set(record) != fields or
            type(record["schema"]) is not int or record["schema"] != 2 or
            record["phase"] not in ("pending", "validated") or
            not isinstance(record["operation"], str) or
            len(record["operation"]) != 32 or
            any(c not in "0123456789abcdef" for c in record["operation"])):
            raise UnsafeState("journal schema invalid")
        for key in ("model", "build"):
            value = record[key]
            if not isinstance(value, str) or not (1 <= len(value) <= 64):
                raise UnsafeState("journal runtime identity invalid")
        for key in ("old_active", "active", "backup", "parser_fd"):
            value = record[key]
            if value is not None and (not isinstance(value, list) or
                                      len(value) != 2 or
                                      any(type(n) is not int or n <= 0 for n in value)):
                raise UnsafeState("journal file identity invalid")
        if record["old_active"] is None:
            raise UnsafeState("journal has no original active identity")
        old_digest = record["old_active_digest"]
        if (not isinstance(old_digest, str) or len(old_digest) != 64 or
            any(c not in "0123456789abcdef" for c in old_digest)):
            raise UnsafeState("journal has no original active digest")
        digest = record["parser_digest"]
        if record["phase"] == "pending":
            if any(record[key] is not None for key in
                   ("active", "backup", "parser_fd", "parser_digest")):
                raise UnsafeState("pending journal claims validation")
        elif (record["active"] is None or record["parser_fd"] is None or
              record["backup"] != record["old_active"] or
              not isinstance(digest, str) or len(digest) != 64 or
              any(c not in "0123456789abcdef" for c in digest)):
            raise UnsafeState("validated capture lacks active/parser/backup identity")

    def write_record(self, record, expected_phase=None, stop_before_rename=False):
        self._validate_record(record)
        if self._temporary_exists():
            raise UnsafeState("unknown journal staging file")
        previous = self.read_record()
        previous_identity = self.identity(JOURNAL, MAX_RECORD)
        if expected_phase is None:
            if previous is not None or record["phase"] != "pending":
                raise UnsafeState("cannot replace existing journal")
        elif (expected_phase != "pending" or record["phase"] != "validated" or
              previous is None or previous["phase"] != expected_phase or
              previous["operation"] != record["operation"] or
              previous["old_active"] != record["old_active"] or
              previous["old_active_digest"] != record["old_active_digest"] or
              previous["model"] != record["model"] or
              previous["build"] != record["build"]):
            raise UnsafeState("journal transition has no matching owner")
        encoded = json.dumps(record, sort_keys=True, separators=(",", ":")).encode()
        if len(encoded) > MAX_RECORD:
            raise UnsafeState("journal too large")
        fd = os.open(TEMP, os.O_WRONLY | os.O_CREAT | os.O_EXCL |
                     os.O_NOFOLLOW | os.O_CLOEXEC, 0o600, dir_fd=self.fd)
        try:
            offset = 0
            while offset < len(encoded):
                written = os.write(fd, encoded[offset:])
                if written <= 0:
                    raise UnsafeState("journal write incomplete")
                offset += written
            os.fsync(fd)
            staged = os.fstat(fd)
            named_stage = os.stat(TEMP, dir_fd=self.fd, follow_symlinks=False)
            if (not stat.S_ISREG(staged.st_mode) or staged.st_nlink != 1 or
                staged.st_size != len(encoded) or
                _identity(staged) != _identity(named_stage)):
                raise UnsafeState("journal staging identity changed")
        finally:
            os.close(fd)
        if stop_before_rename:
            return
        # The private-directory lease is an external requirement. Recheck a
        # cooperative transition; this is not an atomic defence against a
        # process that can replace names between this check and rename.
        if (self.read_record() != previous or
            self.identity(JOURNAL, MAX_RECORD) != previous_identity):
            raise UnsafeState("journal changed before publication")
        os.replace(TEMP, JOURNAL, src_dir_fd=self.fd, dst_dir_fd=self.fd)
        os.fsync(self.fd)

    def start_capture(self, model, build, stop_before_rename=False):
        if (self._temporary_exists() or self.read_record() is not None or
                self.identity("backup") is not None):
            raise UnsafeState("previous journal or backup needs recovery")
        old_active = self.identity("active")
        if old_active is None:
            raise UnsafeState("no active cache to park")
        old_digest = self.digest("active")
        if old_digest is None or self.identity("active") != old_active:
            raise UnsafeState("active cache changed while recording")
        record = pending_record(model, build, old_active, old_digest)
        self.write_record(record, stop_before_rename=stop_before_rename)
        return record

    def classify(self, model: str, build: str):
        try:
            if self._temporary_exists():
                return "recovery"
            active = self.identity("active")
            backup = self.identity("backup")
            record = self.read_record()
        except UnsafeState:
            return "recovery"
        if record is None:
            return "recovery" if backup else "normal-preflight"
        if record["phase"] != "validated":
            return "recovery"
        if (record["model"] != model or record["build"] != build or
            active != record["active"] or
            record["parser_fd"] != record["active"] or
            (backup is not None and backup != record["backup"])):
            return "recovery"
        try:
            active_digest = self.digest("active")
            backup_digest = self.digest("backup") if backup is not None else None
        except UnsafeState:
            return "recovery"
        if (active_digest != record["parser_digest"] or
            (backup is not None and backup_digest != record["old_active_digest"])):
            return "recovery"
        return "validated-candidate"

    def remove_known_backup(self, record, runtime_model, runtime_build):
        if (self.classify(runtime_model, runtime_build) != "validated-candidate" or
            self.read_record() != record):
            return False
        backup = self.identity("backup")
        if backup is None:
            return True
        if backup != record["backup"]:
            return False
        os.unlink("backup", dir_fd=self.fd)
        os.fsync(self.fd)
        return True

    def remove_known_journal(self, record, runtime_model, runtime_build):
        if (self.classify(runtime_model, runtime_build) != "validated-candidate" or
            self.identity("backup") is not None or self.read_record() != record):
            return False
        os.unlink(JOURNAL, dir_fd=self.fd)
        os.fsync(self.fd)
        return True


def pending_record(model, build, old_active, old_active_digest):
    return {"schema": 2, "operation": uuid.uuid4().hex, "phase": "pending",
            "model": model, "build": build, "old_active": old_active,
            "old_active_digest": old_active_digest,
            "active": None, "backup": None, "parser_fd": None,
            "parser_digest": None}
