// Local runtime adapters only. No RemoteCall implementation or device access.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void require(BOOL condition, NSString *message) {
    if (!condition) {
        NSLog(@"FAIL: %@", message);
        exit(1);
    }
}

@interface RemoteCall : NSObject
@property BOOL healthy, lastCallTimedOut, trojanMemIsStackFallback;
@property BOOL failMemchr, nilEncoding, throwMetadata;
@property BOOL dropHealthAtMemchr, timeoutAtMemchr;
@property NSUInteger byteReadCalls;
- (BOOL)remoteRead:(uint64_t)address to:(void *)out size:(size_t)size;
@end

@implementation RemoteCall
- (BOOL)remoteRead:(uint64_t)address to:(void *)out size:(size_t)size {
    (void)address; (void)out; (void)size;
    _byteReadCalls++;
    return NO; // Deliberate model: this API cannot copy metadata into the caller.
}
@end

typedef struct {
    RemoteCall *proc;
    int windowIndex, cleanupUnverified;
} EagleCutoutProbe;

static NSUInteger allocatedStrings, freedStrings, retains, objectGets;
static NSUInteger memchrCalls, maximumMemchrSize, fixtureOnlyReclaims;
static NSMutableArray *nameBuffers;
static char lastTrace[512];

static bool eagle_cutout_probe_ready(EagleCutoutProbe *probe) {
    return probe && probe->proc.healthy && !probe->proc.lastCallTimedOut;
}

static uint64_t remote_alloc_str(RemoteCall *proc, const char *name) {
    if (!proc.healthy || proc.lastCallTimedOut) return 0;
    void *buffer = strdup(name);
    require(buffer != NULL, @"Local name allocation succeeded");
    allocatedStrings++;
    [nameBuffers addObject:[NSValue valueWithPointer:buffer]];
    return (uint64_t)buffer;
}

static void eagle_island_trace(const char *stage, const char *format, ...) {
    (void)stage;
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(lastTrace, sizeof(lastTrace), format, arguments);
    va_end(arguments);
}

static uint64_t local_class_getInstanceVariable(RemoteCall *proc, uint64_t cls, uint64_t name) {
    if (proc.throwMetadata)
        @throw [NSException exceptionWithName:@"LocalMetadata" reason:@"fixture" userInfo:nil];
    return (uint64_t)class_getInstanceVariable((Class)cls, (const char *)name);
}

static uint64_t local_ivar_getTypeEncoding(RemoteCall *proc, uint64_t ivar) {
    return proc.nilEncoding ? 0 : (uint64_t)ivar_getTypeEncoding((Ivar)ivar);
}

static uint64_t local_object_getIvar(RemoteCall *proc, uint64_t owner, uint64_t ivar) {
    (void)proc;
    objectGets++;
    return (uint64_t)object_getIvar((id)owner, (Ivar)ivar);
}

static uint64_t local_objc_retain(RemoteCall *proc, uint64_t object) {
    (void)proc;
    retains++;
    return (uint64_t)[(id)object retain];
}

static uint64_t local_free(RemoteCall *proc, uint64_t buffer) {
    require(proc.healthy && !proc.lastCallTimedOut, @"No cleanup call after health loss");
    [nameBuffers removeObject:[NSValue valueWithPointer:(void *)buffer]];
    free((void *)buffer);
    freedStrings++;
    return 0;
}

static uint64_t local_memchr(RemoteCall *proc, uint64_t encoding, int value, size_t size) {
    require(encoding != 0 && size == 1 && value == '@', @"Only the first encoding byte is checked");
    memchrCalls++;
    maximumMemchrSize = MAX(maximumMemchrSize, size);
    uint64_t result = proc.failMemchr ? 0 : (uint64_t)memchr((const void *)encoding, value, size);
    if (proc.dropHealthAtMemchr) proc.healthy = NO;
    if (proc.timeoutAtMemchr) proc.lastCallTimedOut = YES;
    return result;
}

#define RemoteArbCall(proc, fn, ...) local_##fn(proc, __VA_ARGS__)

@interface EncodingFixture : NSObject {
@public
    NSObject *_object;
    NSString *_string;
    id _empty;
    int _integer;
    Class _class;
    const char *_pointer;
}
@end

@implementation EncodingFixture
- (id)init {
    if ((self = [super init])) {
        _object = [NSObject new];
        _string = [@"preserved" copy];
        _empty = nil;
        _integer = 27;
        _class = NSObject.class;
        _pointer = "unchanged";
    }
    return self;
}
- (void)dealloc {
    [_object release];
    [_string release];
    [super dealloc];
}
@end

/* EXTRACTED_PRODUCTION */

int main(void) {
    @autoreleasepool {
        RemoteCall *remote = [RemoteCall new];
        remote.healthy = YES;
        nameBuffers = [NSMutableArray new];
        EagleCutoutProbe probe = {.proc = remote, .windowIndex = 0};
        EncodingFixture *owner = [EncodingFixture new];
        uint64_t cls = (uint64_t)EncodingFixture.class;
        id savedObject = owner->_object;
        NSString *savedString = owner->_string;

        Ivar objectIvar = class_getInstanceVariable(EncodingFixture.class, "_object");
        Ivar integerIvar = class_getInstanceVariable(EncodingFixture.class, "_integer");
        require(ivar_getTypeEncoding(objectIvar)[0] == '@' && ivar_getTypeEncoding(integerIvar)[0] != '@',
                @"Fixture has real object and nonobject runtime encodings");
        char unused = 0;
        require(![remote remoteRead:(uint64_t)ivar_getTypeEncoding(objectIvar) to:&unused size:1],
                @"The injected byte reader actually returns false");
        NSUInteger initialByteReads = remote.byteReadCalls;

        const char *objects[] = {"_object", "_string"};
        id expected[] = {savedObject, savedString};
        for (size_t i = 0; i < 2; i++) {
            NSUInteger beforeGets = objectGets, beforeRetains = retains;
            uint64_t found = eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, objects[i]);
            require(found == (uint64_t)expected[i] && objectGets == beforeGets + 1 && retains == beforeRetains + 1,
                    @"Accepted encoding yields the exact retained object despite false byte reader");
            require(strstr(lastTrace, "encodingPresent=1 encodingChecked=1 objectType=1") != NULL,
                    @"Trace confirms the completed object check");
            [(id)found release];
        }

        NSUInteger beforeGets = objectGets, beforeRetains = retains;
        const char *nonobjects[] = {"_integer", "_class", "_pointer", "_missing"};
        for (size_t i = 0; i < 4; i++) {
            require(eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, nonobjects[i]) == 0,
                    @"Nonobject and missing ivars stay rejected");
        }
        require(objectGets == beforeGets && retains == beforeRetains,
                @"Nonobject metadata never reaches object_getIvar or retain");
        require(strstr(lastTrace, "present=0 encodingPresent=0 encodingChecked=0 objectType=0") != NULL,
                @"Missing ivar is distinguished in the trace");
        require(eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, "_empty") == 0,
                @"Nil object value stays nil");

        beforeGets = objectGets;
        NSUInteger beforeMemchr = memchrCalls;
        remote.nilEncoding = YES;
        require(eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, "_object") == 0 &&
                memchrCalls == beforeMemchr && objectGets == beforeGets,
                @"Missing encoding is never passed to memchr");
        require(strstr(lastTrace, "present=1 encodingPresent=0 encodingChecked=0 objectType=0") != NULL,
                @"Missing encoding remains observable");
        remote.nilEncoding = NO;
        remote.failMemchr = YES;
        require(eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, "_object") == 0 && objectGets == beforeGets,
                @"A nonmatching result cannot authorize object access");
        remote.failMemchr = NO;

        NSUInteger beforeFreed = freedStrings;
        remote.throwMetadata = YES;
        BOOL caught = NO;
        @try {
            eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, "_object");
        } @catch (NSException *exception) {
            (void)exception;
            caught = YES;
        }
        remote.throwMetadata = NO;
        require(caught && freedStrings == beforeFreed + 1 && nameBuffers.count == 0,
                @"Metadata exception still performs healthy finally cleanup");

        NSUInteger beforeAllocated = allocatedStrings;
        beforeMemchr = memchrCalls; beforeGets = objectGets; beforeRetains = retains;
        remote.healthy = NO;
        require(eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, "_object") == 0,
                @"Unhealthy precondition is rejected");
        remote.healthy = YES; remote.lastCallTimedOut = YES;
        require(eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, "_object") == 0,
                @"Timed-out precondition is rejected");
        remote.lastCallTimedOut = NO;
        require(eagle_cutout_probe_ivar(&probe, 0, cls, "_object") == 0 &&
                eagle_cutout_probe_ivar(&probe, (uint64_t)owner, 0, "_object") == 0,
                @"Missing owner and class are rejected");
        require(allocatedStrings == beforeAllocated && memchrCalls == beforeMemchr &&
                objectGets == beforeGets && retains == beforeRetains,
                @"Invalid preconditions perform no metadata work");

        for (int failure = 0; failure < 2; failure++) {
            beforeGets = objectGets; beforeRetains = retains; beforeFreed = freedStrings;
            int beforeUnverified = probe.cleanupUnverified;
            remote.dropHealthAtMemchr = failure == 0;
            remote.timeoutAtMemchr = failure == 1;
            require(eagle_cutout_probe_ivar(&probe, (uint64_t)owner, cls, "_object") == 0 &&
                    objectGets == beforeGets && retains == beforeRetains,
                    @"A matching byte cannot authorize access after health loss or timeout");
            require(strstr(lastTrace, "encodingPresent=1 encodingChecked=0 objectType=0") != NULL,
                    @"Post-call failure is reported as an unchecked encoding");
            require(probe.cleanupUnverified == beforeUnverified + 1 && freedStrings == beforeFreed && nameBuffers.count == 1,
                    @"Unhealthy cleanup is recorded without another runtime call");
            remote.dropHealthAtMemchr = NO; remote.timeoutAtMemchr = NO;
            remote.healthy = YES; remote.lastCallTimedOut = NO;
            // Test-only reclamation, after the helper stopped; no native call.
            free([[nameBuffers lastObject] pointerValue]);
            [nameBuffers removeLastObject];
            fixtureOnlyReclaims++;
        }

        require(owner->_object == savedObject && owner->_string == savedString && owner->_empty == nil &&
                owner->_integer == 27 && owner->_class == NSObject.class && !strcmp(owner->_pointer, "unchanged"),
                @"The owner and all its values remain unchanged");
        require(remote.byteReadCalls == initialByteReads && maximumMemchrSize == 1,
                @"The actual helper never depends on the false byte reader and only checks one byte");
        require(allocatedStrings == freedStrings + fixtureOnlyReclaims && nameBuffers.count == 0 &&
                fixtureOnlyReclaims == 2 && probe.cleanupUnverified == 2,
                @"Healthy cleanup balances; both health-stop buffers were reclaimed by fixture only");

        puts("PASS: actual cutout ivar helper; objects/nonobjects/nil metadata, one-byte check, false byte reader, health/timeout, exception, owner unchanged");
        puts("Local Foundation/runtime only; no native transport linked and no physical-cause claim.");
        [nameBuffers release];
        [owner release];
        [remote release];
    }
    return 0;
}
