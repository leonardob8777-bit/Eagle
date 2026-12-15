#include "EagleNativeLogNames.h"
#include <stdio.h>
#include <string.h>

// Characterization of the legacy late-open helper. Production native writers
// now use EagleDiagnosticSink; keep this to show why they must not revert.
// The caller prepares an old inode at argv[2] and a replacement at argv[1].
int main(int argc, char **argv) {
    if (argc != 3) return 2;
    struct stat current, old, opened;
    if (stat(argv[1], &current) != 0 || stat(argv[2], &old) != 0) return 3;
    if (current.st_dev == old.st_dev && current.st_ino == old.st_ino) return 4;
    int fd = EagleOpenNativeLogFile(argv[1]);
    if (fd < 0) return 5;
    if (fstat(fd, &opened) != 0) return 6;
    const char *line = "native-late-open\n";
    if (write(fd, line, strlen(line)) != (ssize_t)strlen(line)) return 7;
    if (close(fd) != 0) return 8;
    if (opened.st_dev != current.st_dev || opened.st_ino != current.st_ino) return 9;
    puts("LEGACY CHARACTERIZED: native late open adopted the replacement inode");
    return 0;
}
