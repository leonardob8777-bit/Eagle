#!/usr/bin/env python3
"""Crash-cut a private-file journal model. No Eagle/XPF/device code is run."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from fixtures.eagle_kcache_restart_journal_candidate import (
    JournalCandidate, MAX_RECORD, UnsafeState,
)


MODEL = "FixturePhone1,1"
BUILD = "TEST-BUILD"
A = b"A" * 16
B = b"B" * 16
C = b"C" * 16
CUTS = {
    "before-pending": ("normal-preflight", A, None),
    "pending-temp": ("recovery", A, None),
    "pending": ("recovery", A, None),
    "parked": ("recovery", None, A),
    "published": ("recovery", B, A),
    "parsed": ("recovery", B, A),
    "validated-temp": ("recovery", B, A),
    "validated": ("validated-candidate", B, A),
    "backup-removed": ("validated-candidate", B, None),
    "journal-removed": ("normal-preflight", B, None),
}


def prepare(directory: Path):
    directory.mkdir(mode=0o700)
    (directory / "active").write_bytes(A)
    (directory / "incoming").write_bytes(B)


def stop_at(cut, stage):
    if cut == stage:
        os._exit(0)  # The parent reopens the files as if Eagle just relaunched.


def child(directory: Path, cut: str):
    with JournalCandidate(directory) as journal:
        stop_at(cut, "before-pending")
        record = journal.start_capture(MODEL, BUILD,
                                       stop_before_rename=cut == "pending-temp")
        stop_at(cut, "pending-temp")
        stop_at(cut, "pending")

        os.rename("active", "backup", src_dir_fd=journal.fd,
                  dst_dir_fd=journal.fd)
        os.fsync(journal.fd)
        stop_at(cut, "parked")

        os.rename("incoming", "active", src_dir_fd=journal.fd,
                  dst_dir_fd=journal.fd)
        os.fsync(journal.fd)
        stop_at(cut, "published")

        # A stand-in parser opens an FD and reads a tiny fixture. XPF is not
        # invoked; the retained FD only lets this lab compare inode identity.
        parser_fd = os.open("active", os.O_RDONLY | os.O_NOFOLLOW |
                            os.O_CLOEXEC, dir_fd=journal.fd)
        try:
            parsed = os.read(parser_fd, len(B))
            info = os.fstat(parser_fd)
            parser_identity = [info.st_dev, info.st_ino]
        finally:
            os.close(parser_fd)
        assert parsed == B
        stop_at(cut, "parsed")

        validated = dict(record, phase="validated",
                         active=journal.identity("active"),
                         backup=journal.identity("backup"),
                         parser_fd=parser_identity,
                         parser_digest=hashlib.sha256(parsed).hexdigest())
        assert validated["active"] == parser_identity
        journal.write_record(validated, expected_phase="pending",
                             stop_before_rename=cut == "validated-temp")
        stop_at(cut, "validated-temp")
        stop_at(cut, "validated")

        assert journal.remove_known_backup(validated, MODEL, BUILD)
        stop_at(cut, "backup-removed")
        assert journal.remove_known_journal(validated, MODEL, BUILD)
        stop_at(cut, "journal-removed")
        raise AssertionError("unknown cut")


def run_child(directory: Path, cut: str):
    subprocess.run([sys.executable, str(Path(__file__).resolve()),
                    "--child", str(directory), cut],
                   check=True, timeout=20)


def observed(directory: Path, name: str):
    path = directory / name
    return path.read_bytes() if path.exists() and path.is_file() else None


def assert_crash_table(root: Path):
    for cut, (expected, active, backup) in CUTS.items():
        directory = root / cut
        prepare(directory)
        run_child(directory, cut)
        with JournalCandidate(directory) as journal:
            assert journal.classify(MODEL, BUILD) == expected, cut
        assert observed(directory, "active") == active, cut
        assert observed(directory, "backup") == backup, cut
    print(f"PASS: {len(CUTS)} process-exit cuts preserve expected active/backup states")


def assert_legacy_and_substitution(root: Path):
    legacy = root / "legacy"
    prepare(legacy)
    (legacy / "backup").write_bytes(C)
    with JournalCandidate(legacy) as journal:
        assert journal.classify(MODEL, BUILD) == "recovery"
        try:
            journal.start_capture(MODEL, BUILD)
        except UnsafeState:
            pass
        else:
            raise AssertionError("legacy backup was attributed to a new capture")
    assert observed(legacy, "backup") == C

    orphan = root / "orphan-staging"
    prepare(orphan)
    run_child(orphan, "pending-temp")
    with JournalCandidate(orphan) as journal:
        assert journal.classify(MODEL, BUILD) == "recovery"
        try:
            journal.start_capture(MODEL, BUILD)
        except UnsafeState:
            pass
        else:
            raise AssertionError("orphan journal staging was overwritten")
    assert (orphan / "journal.tmp").is_file()
    assert observed(orphan, "active") == A

    changed = root / "changed-active"
    prepare(changed)
    run_child(changed, "validated")
    (changed / "active").rename(changed / "old-active")
    (changed / "active").write_bytes(C)
    with JournalCandidate(changed) as journal:
        assert journal.classify(MODEL, BUILD) == "recovery"
        record = journal.read_record()
        assert not journal.remove_known_backup(record, MODEL, BUILD)
    assert observed(changed, "backup") == A
    assert observed(changed, "active") == C

    changed_backup = root / "changed-backup"
    prepare(changed_backup)
    run_child(changed_backup, "validated")
    (changed_backup / "backup").rename(changed_backup / "owned-backup")
    (changed_backup / "backup").write_bytes(C)
    with JournalCandidate(changed_backup) as journal:
        assert journal.classify(MODEL, BUILD) == "recovery"
        assert not journal.remove_known_backup(journal.read_record(), MODEL, BUILD)
    assert observed(changed_backup, "backup") == C
    assert observed(changed_backup, "owned-backup") == A

    changed_backup_bytes = root / "changed-backup-bytes"
    prepare(changed_backup_bytes)
    run_child(changed_backup_bytes, "validated")
    with JournalCandidate(changed_backup_bytes) as journal:
        old_backup = journal.identity("backup")
        writer = os.open("backup", os.O_WRONLY | os.O_NOFOLLOW,
                         dir_fd=journal.fd)
        try:
            assert os.pwrite(writer, C, 0) == len(C)
            os.fsync(writer)
        finally:
            os.close(writer)
        assert journal.identity("backup") == old_backup
        assert journal.classify(MODEL, BUILD) == "recovery"
        assert not journal.remove_known_backup(journal.read_record(), MODEL, BUILD)
    assert observed(changed_backup_bytes, "backup") == C

    wrong_runtime = root / "wrong-runtime"
    prepare(wrong_runtime)
    run_child(wrong_runtime, "validated")
    with JournalCandidate(wrong_runtime) as journal:
        assert journal.classify(MODEL, "different-build") == "recovery"
        assert journal.classify("different-model", BUILD) == "recovery"
        record = journal.read_record()
        assert not journal.remove_known_backup(record, MODEL, "different-build")
        stale = dict(record, operation="0" * 32)
        assert not journal.remove_known_backup(stale, MODEL, BUILD)
    assert observed(wrong_runtime, "backup") == A

    changed_transition = root / "changed-transition"
    prepare(changed_transition)
    run_child(changed_transition, "pending")
    with JournalCandidate(changed_transition) as journal:
        record = journal.read_record()
        forged = dict(record, phase="validated", build="different-build",
                      active=record["old_active"], backup=record["old_active"],
                      parser_fd=record["old_active"],
                      parser_digest=hashlib.sha256(A).hexdigest())
        try:
            journal.write_record(forged, expected_phase="pending")
        except UnsafeState:
            pass
        else:
            raise AssertionError("journal transition changed its build")
        assert journal.read_record() == record
        assert not (changed_transition / "journal.tmp").exists()
    print("PASS: legacy backup and model/build/inode/content substitutions retain unknown files")


def assert_unsafe_journal_inputs(root: Path):
    for kind in ("symlink", "hardlink", "fifo", "oversized", "truncated"):
        directory = root / kind
        prepare(directory)
        run_child(directory, "pending")
        journal_path = directory / "journal"
        if kind == "symlink":
            victim = directory / "victim"
            victim.write_bytes(b"untouched")
            journal_path.unlink()
            journal_path.symlink_to(victim)
        elif kind == "hardlink":
            os.link(journal_path, directory / "extra-link")
        elif kind == "fifo":
            journal_path.unlink()
            os.mkfifo(journal_path)
        elif kind == "oversized":
            journal_path.write_bytes(b"x" * (MAX_RECORD + 1))
        else:
            journal_path.write_bytes(b"{")
        with JournalCandidate(directory) as journal:
            assert journal.classify(MODEL, BUILD) == "recovery", kind
        if kind == "symlink":
            assert victim.read_bytes() == b"untouched"
        assert observed(directory, "active") == A
    print("PASS: linked, FIFO, oversized and malformed journals fail closed")


def assert_file_and_directory_hazards(root: Path):
    for name in ("active", "backup"):
        directory = root / f"linked-{name}"
        prepare(directory)
        run_child(directory, "validated")
        original = directory / f"owned-{name}"
        (directory / name).rename(original)
        victim = directory / "victim"
        victim.write_bytes(C)
        (directory / name).symlink_to(victim)
        with JournalCandidate(directory) as journal:
            assert journal.classify(MODEL, BUILD) == "recovery"
            assert not journal.remove_known_backup(journal.read_record(), MODEL, BUILD)
        assert victim.read_bytes() == C
        assert original.read_bytes() == (B if name == "active" else A)

    hardlink = root / "hardlinked-active"
    prepare(hardlink)
    run_child(hardlink, "validated")
    os.link(hardlink / "active", hardlink / "extra-link")
    with JournalCandidate(hardlink) as journal:
        assert journal.classify(MODEL, BUILD) == "recovery"

    directory = root / "directory-replaced"
    prepare(directory)
    run_child(directory, "validated")
    with JournalCandidate(directory) as journal:
        moved = root / "directory-original"
        directory.rename(moved)
        directory.mkdir(mode=0o700)
        (directory / "active").write_bytes(C)
        assert journal.classify(MODEL, BUILD) == "recovery"
        try:
            journal.remove_known_backup(journal.read_record(), MODEL, BUILD)
        except UnsafeState:
            pass
        else:
            raise AssertionError("moved journal directory was trusted")
    assert (directory / "active").read_bytes() == C
    assert (moved / "backup").read_bytes() == A
    print("PASS: active/backup links and directory replacement preserve other occupants")


def assert_parser_and_content_limit(root: Path):
    race = root / "pathname-race"
    prepare(race)
    run_child(race, "validated")
    with JournalCandidate(race) as journal:
        original = journal.read_record()
        assert journal.classify(MODEL, BUILD) == "validated-candidate"
        original_active = journal.identity("active")
        os.rename("active", "active.parked", src_dir_fd=journal.fd,
                  dst_dir_fd=journal.fd)
        (race / "active").write_bytes(C)
        parser_identity = journal.identity("active")
        os.rename("active", "intermediate", src_dir_fd=journal.fd,
                  dst_dir_fd=journal.fd)
        os.rename("active.parked", "active", src_dir_fd=journal.fd,
                  dst_dir_fd=journal.fd)
        assert journal.identity("active") == original_active
        # Pre/post pathname checks would see original_active, but the parser
        # FD would have opened the intermediate inode.
        forged = dict(original, parser_fd=parser_identity)
        (race / "journal").write_bytes(json.dumps(forged).encode())
        assert journal.classify(MODEL, BUILD) == "recovery"

    in_place = root / "in-place-gap"
    prepare(in_place)
    run_child(in_place, "validated")
    with JournalCandidate(in_place) as journal:
        original_active = journal.identity("active")
        writer = os.open("active", os.O_WRONLY | os.O_NOFOLLOW,
                         dir_fd=journal.fd)
        try:
            assert os.pwrite(writer, C, 0) == len(C)
            os.fsync(writer)
        finally:
            os.close(writer)
        assert journal.identity("active") == original_active
        assert observed(in_place, "active") == C
        assert journal.classify(MODEL, BUILD) == "recovery"
        assert not journal.remove_known_backup(journal.read_record(), MODEL, BUILD)
        try:
            journal.digest("active", maximum=8)
        except UnsafeState:
            pass
        else:
            raise AssertionError("digest ignored its caller's byte cap")
    assert observed(in_place, "backup") == A

    tampered = root / "tampered-digest"
    prepare(tampered)
    run_child(tampered, "validated")
    with JournalCandidate(tampered) as journal:
        forged = dict(journal.read_record(), parser_digest=hashlib.sha256(C).hexdigest())
        (tampered / "journal").write_bytes(json.dumps(forged).encode())
        assert journal.classify(MODEL, BUILD) == "recovery"
        assert not journal.remove_known_backup(journal.read_record(), MODEL, BUILD)
    assert observed(tampered, "backup") == A

    # The shipped XPF opens by pathname after Eagle's preflight. An opaque
    # parser could see C during a temporary name swap even when digest checks
    # before and after see the original B and its original inode.
    opaque = root / "opaque-xpf-window"
    prepare(opaque)
    run_child(opaque, "validated")
    with JournalCandidate(opaque) as journal:
        assert journal.classify(MODEL, BUILD) == "validated-candidate"
        os.rename("active", "active.parked", src_dir_fd=journal.fd,
                  dst_dir_fd=journal.fd)
        (opaque / "active").write_bytes(C)
        opaque_fd = os.open("active", os.O_RDONLY | os.O_CLOEXEC,
                            dir_fd=journal.fd)
        try:
            assert os.read(opaque_fd, len(C)) == C
        finally:
            os.close(opaque_fd)
        os.rename("active", "active.transient", src_dir_fd=journal.fd,
                  dst_dir_fd=journal.fd)
        os.rename("active.parked", "active", src_dir_fd=journal.fd,
                  dst_dir_fd=journal.fd)
        assert journal.classify(MODEL, BUILD) == "validated-candidate"
        assert journal.identity("active") == journal.read_record()["active"]
    assert observed(opaque, "backup") == A
    assert observed(opaque, "active.transient") == C
    print("PASS: stable in-place mutation rejected; opaque XPF pathname window remains")


def main():
    with tempfile.TemporaryDirectory(prefix="eagle-kcache-restart-journal-") as temp:
        root = Path(temp)
        assert_crash_table(root)
        assert_legacy_and_substitution(root)
        assert_unsafe_journal_inputs(root)
        assert_file_and_directory_hazards(root)
        assert_parser_and_content_limit(root)


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--child":
        child(Path(sys.argv[2]), sys.argv[3])
    elif len(sys.argv) == 1:
        main()
    else:
        raise SystemExit("usage: lab_kcache_restart_journal.py [--child DIR CUT]")
