#!/usr/bin/env python3
"""Exercise the actual RemotePointer string getter with a fake remote page."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


def method(source: str, signature: str) -> str:
    start = source.index(signature + " {")
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def main() -> None:
    root = Path(__file__).resolve().parents[1]
    source = (root / app_source_path("kexploit/TaskRop/RemoteCall.m")).read_text()
    getter = method(source, "- (NSString *)string")
    assert "strnlen" in getter and "remoteRead:" in getter

    harness = r'''
#import <Foundation/Foundation.h>
#include <assert.h>
#include <string.h>

@interface RemoteCall : NSObject
@property(nonatomic, copy) NSData *payload;
@property(nonatomic) size_t lengthResult;
@property(nonatomic) BOOL failRead;
@property(nonatomic) NSUInteger readCount;
- (size_t)scanLengthAt:(NSUInteger)address max:(size_t)maximum;
- (BOOL)remoteRead:(NSUInteger)address to:(void *)destination size:(size_t)size;
@end
@implementation RemoteCall
- (size_t)scanLengthAt:(NSUInteger)address max:(size_t)maximum {
    (void)address;
    (void)maximum;
    return self.lengthResult;
}
- (BOOL)remoteRead:(NSUInteger)address to:(void *)destination size:(size_t)size {
    (void)address;
    self.readCount += 1;
    if (self.failRead || size > self.payload.length) return NO;
    memcpy(destination, self.payload.bytes, size);
    return YES;
}
@end

#define RemoteArbCall(instance, function, address, maximum) [instance scanLengthAt:address max:maximum]
@interface RemotePointer : NSObject
@property(nonatomic, strong) RemoteCall *remoteCall;
@property(nonatomic) NSUInteger address;
- (NSString *)string;
@end
@implementation RemotePointer
''' + getter + r'''
@end

int main(void) {
    @autoreleasepool {
        RemoteCall *call = [RemoteCall new];
        RemotePointer *pointer = [RemotePointer new];
        pointer.remoteCall = call;
        pointer.address = 0x1000;

        call.lengthResult = 64 * 1024;
        assert(pointer.string == nil && call.readCount == 0);

        call.lengthResult = 3;
        call.payload = [@"abc" dataUsingEncoding:NSUTF8StringEncoding];
        call.failRead = YES;
        assert(pointer.string == nil && call.readCount == 1);

        call.failRead = NO;
        assert([pointer.string isEqualToString:@"abc"] && call.readCount == 2);

        call.lengthResult = 0;
        assert([pointer.string isEqualToString:@""] && call.readCount == 2);
    }
    puts("PASS: remote string length and read failures are bounded");
    return 0;
}
'''
    with tempfile.TemporaryDirectory(prefix="eagle-remote-string-") as directory:
        work = Path(directory)
        fixture = work / "Fixture.m"
        fixture.write_text(harness)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
            "-framework", "Foundation", str(fixture), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
