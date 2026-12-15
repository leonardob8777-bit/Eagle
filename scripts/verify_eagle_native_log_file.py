#!/usr/bin/env python3
"""Verify native writers use the single sink and retain safe legacy opener tests.

The helper below remains a historical regression fixture. Production writers
must no longer open the mutable log pathname themselves.
"""

from pathlib import Path
import os
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
HEADER = ROOT / "EagleSources/EagleServices/Diagnostics/EagleNativeLogNames.h"
NATIVE_WRITERS = (
    ROOT / "EagleSources/kexploit/utils.m",
    ROOT / "EagleSources/kexploit/darksword.m",
)
SINK = ROOT / "EagleSources/EagleServices/Diagnostics/EagleDiagnosticSink.c"


def main() -> None:
    for source in NATIVE_WRITERS:
        text = source.read_text()
        assert "eagle_diagnostic_sink_append(line, (size_t)len, 1)" in text, source
        assert "EagleOpenNativeLogFile" not in text, source
        assert "open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND" not in text
    sink = SINK.read_text()
    for token in ("F_DUPFD_CLOEXEC", "named_inode_safe_locked()", "snapshot_active",
                  "O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC"):
        assert token in sink, "single sink lost reviewed descriptor or pathname guard: " + token

    fixture = r'''
#include "EagleNativeLogNames.h"
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 2) return 64;
    int fd = EagleOpenNativeLogFile(argv[1]);
    if (fd < 0) return 2;
    const char line[] = "NATIVE\n";
    int result = write(fd, line, sizeof(line) - 1) == sizeof(line) - 1 ? 0 : 3;
    close(fd);
    return result;
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-native-log-") as directory:
        root = Path(directory)
        source = root / "check.c"
        source.write_text(fixture)
        binary = root / "check"
        subprocess.run(
            ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
             "-I", str(HEADER.parent), str(source), "-o", str(binary)],
            check=True, cwd=ROOT, timeout=30,
        )

        def check(path: Path, accepted: bool) -> None:
            completed = subprocess.run([str(binary), str(path)], cwd=ROOT, timeout=3)
            assert completed.returncode == (0 if accepted else 2), (path, completed.returncode)

        normal = root / "normal.log"
        normal.write_bytes(b"KEEP\n")
        check(normal, True)
        assert normal.read_bytes() == b"KEEP\nNATIVE\n"

        missing = root / "new.log"
        check(missing, True)
        assert missing.read_bytes() == b"NATIVE\n"
        assert os.stat(missing).st_mode & 0o077 == 0, "New log permits group/other access"

        victim = root / "victim.txt"
        victim.write_bytes(b"KEEP ME")
        linked = root / "linked.log"
        linked.symlink_to(victim)
        check(linked, False)
        assert victim.read_bytes() == b"KEEP ME"

        absent = root / "absent.txt"
        dangling = root / "dangling.log"
        dangling.symlink_to(absent)
        check(dangling, False)
        assert not absent.exists()

        hardlinked = root / "hardlinked.log"
        os.link(victim, hardlinked)
        check(hardlinked, False)
        assert victim.read_bytes() == b"KEEP ME"

        folder = root / "folder.log"
        folder.mkdir()
        check(folder, False)
        assert folder.is_dir()

        fifo = root / "fifo.log"
        os.mkfifo(fifo)
        check(fifo, False)
        assert fifo.is_fifo()

    print("PASS: native writers call one sink; historical safe opener rejects symlink, hardlink, directory and FIFO")


if __name__ == "__main__":
    main()
