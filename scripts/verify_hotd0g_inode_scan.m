#import <Foundation/Foundation.h>
#import "../EagleSources/EagleAdapters/Hotd0g/Hotd0gShim.h"
#import <string.h>

// The harness substitutes only the kernel path lookup and token functions.
// It exercises the production scanner's exact matching and scan bound.
int64_t sandbox_extension_consume(const char *token) { (void)token; return -1; }
int sandbox_extension_release(int64_t handle) { (void)handle; return 0; }

static uint64_t calls = 0;
static long fixturePath(char *buffer, size_t capacity, fsid_t volume, uint64_t inode) {
    (void)volume;
    calls++;
    const char *path = NULL;
    switch (inode) {
        case 2: path = "/private/var/mobile/Library/CachesBackup"; break;
        case 4: path = "/private/var/mobile/Library/Passes"; break;
        case 7: path = "/private/var/mobile/Library/Passes/Cards"; break;
        case 9: path = "/var/mobile/Library/Caches"; break;
        default: return -1;
    }
    size_t length = strlen(path);
    if (length + 1 > capacity) return -1;
    memcpy(buffer, path, length + 1);
    return (long)length;
}

int main(void) {
    @autoreleasepool {
        calls = 0;
        uint64_t found = hd_test_scan_inode(
            "/private/var/mobile/Library/Passes/Cards", fixturePath, 9);
        NSCAssert(found == 7 && calls == 7, @"exact Card directory must win");
        calls = 0;
        found = hd_test_scan_inode(
            "/private/var/mobile/Library/Passes/Cards", fixturePath, 6);
        NSCAssert(found == 0 && calls == 6, @"scan must obey inode bound");
        calls = 0;
        found = hd_test_scan_inode(
            "/private/var/mobile/Library/Caches", fixturePath, 9);
        NSCAssert(found == 9 && calls == 9, @"/var alias must be recognized");
        puts("PASS: exact inode match, bounded scan, and /var alias");
    }
    return 0;
}
