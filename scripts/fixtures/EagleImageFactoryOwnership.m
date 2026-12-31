// Foundation lifetime model only. Each simulated call drains its pool before
// the next one. Expired factory pointers are counted, never dereferenced.
#import <Foundation/Foundation.h>
#include <stdint.h>
static int imageDeaths, arrayDeaths, tokenDeaths;
@interface ProbeImage : NSObject { NSData *_bytes; }
+ (id)imageWithData:(NSData *)data;
- (id)initWithData:(NSData *)data;
@end
@implementation ProbeImage
+ (id)imageWithData:(NSData *)data { return [[[self alloc] initWithData:data] autorelease]; }
- (id)initWithData:(NSData *)data {
    if (!(self = [super init])) return nil;
    if (!data.length) { [self release]; return nil; }
    _bytes = [data retain]; return self;
}
- (void)dealloc { imageDeaths++; [_bytes release]; [super dealloc]; }
@end
@interface ProbeArray : NSMutableArray { NSMutableArray *_storage; }
+ (id)arrayWithCapacity:(NSUInteger)capacity;
- (id)initWithCapacity:(NSUInteger)capacity;
@end
@implementation ProbeArray
+ (id)arrayWithCapacity:(NSUInteger)capacity { return [[[self alloc] initWithCapacity:capacity] autorelease]; }
- (id)initWithCapacity:(NSUInteger)capacity { if ((self=[super init])) _storage=[[NSMutableArray alloc] initWithCapacity:capacity]; return self; }
- (NSUInteger)count { return _storage.count; }
- (id)objectAtIndex:(NSUInteger)i { return [_storage objectAtIndex:i]; }
- (void)insertObject:(id)object atIndex:(NSUInteger)i { [_storage insertObject:object atIndex:i]; }
- (void)removeObjectAtIndex:(NSUInteger)i { [_storage removeObjectAtIndex:i]; }
- (void)replaceObjectAtIndex:(NSUInteger)i withObject:(id)object { [_storage replaceObjectAtIndex:i withObject:object]; }
- (void)dealloc { arrayDeaths++; [_storage release]; [super dealloc]; }
@end
@interface ProbeToken : NSObject @end
@implementation ProbeToken
- (void)dealloc { tokenDeaths++; [super dealloc]; }
@end
static uintptr_t factoryImage(NSData *bytes) { uintptr_t result; @autoreleasepool { result=(uintptr_t)[ProbeImage imageWithData:bytes]; } return result; }
static uintptr_t allocatedImage(void) { uintptr_t result; @autoreleasepool { result=(uintptr_t)[ProbeImage alloc]; } return result; }
static uintptr_t initializedImage(uintptr_t allocated, NSData *bytes) { uintptr_t result; @autoreleasepool { result=(uintptr_t)[(ProbeImage *)allocated initWithData:bytes]; } return result; }
static uintptr_t factoryArray(void) { uintptr_t result; @autoreleasepool { result=(uintptr_t)[ProbeArray arrayWithCapacity:17]; } return result; }
static uintptr_t allocatedArray(void) { uintptr_t result; @autoreleasepool { result=(uintptr_t)[ProbeArray alloc]; } return result; }
static uintptr_t initializedArray(uintptr_t allocated) { uintptr_t result; @autoreleasepool { result=(uintptr_t)[(ProbeArray *)allocated initWithCapacity:17]; } return result; }
typedef struct { ProbeArray *array; } ProbeArrayScope;
static void leaveArrayScope(ProbeArrayScope *scope) { [scope->array release]; scope->array=nil; }
static void scopedArray(BOOL throws) {
    ProbeArrayScope scope __attribute__((cleanup(leaveArrayScope))) = {[[ProbeArray alloc] initWithCapacity:17]};
    (void)scope;
    if (throws) [NSException raise:@"ProbeExpected" format:@"Exercise ordinary Objective-C unwind"];
    return;
}
int main(void) { @autoreleasepool {
    NSData *bytes=[[NSData alloc] initWithBytes:"png" length:3];
    uintptr_t borrowedImage=factoryImage(bytes);
    printf("factoryImage nonzero=%d deallocatedBeforeSeparateRetain=%d\n",borrowedImage!=0,imageDeaths);
    if (!borrowedImage||imageDeaths!=1) return 2;
    uintptr_t image=initializedImage(allocatedImage(),bytes);
    @autoreleasepool { @autoreleasepool {} }
    printf("allocInitImage nonzero=%d deathsBeforeOwnedRelease=%d\n",image!=0,imageDeaths);
    if (!image||imageDeaths!=1) return 3;
    [(id)image release];
    if (imageDeaths!=2) return 4;
    uintptr_t emptyImage=initializedImage(allocatedImage(),[NSData data]);
    printf("failedInit returnsNil=%d deathsAfterFailedInit=%d\n",emptyImage==0,imageDeaths);
    if (emptyImage||imageDeaths!=3) return 5;
    uintptr_t borrowedArray=factoryArray();
    printf("factoryArray nonzero=%d deallocatedBeforeFirstAdd=%d\n",borrowedArray!=0,arrayDeaths);
    if(!borrowedArray||arrayDeaths!=1) return 6;
    uintptr_t ownedArray=initializedArray(allocatedArray());
    ProbeToken *token=[[ProbeToken alloc] init];
    @autoreleasepool { [(NSMutableArray *)ownedArray addObject:token]; }
    [token release];
    @autoreleasepool {}
    printf("allocInitArray count=%lu arrayDeaths=%d tokenDeaths=%d\n",(unsigned long)[(NSArray *)ownedArray count],arrayDeaths,tokenDeaths);
    if (arrayDeaths!=1||tokenDeaths||[(NSArray *)ownedArray count]!=1) return 7;
    [(id)ownedArray release];
    printf("afterArrayRelease arrayDeaths=%d tokenDeaths=%d\n",arrayDeaths,tokenDeaths);
    if(arrayDeaths!=2||tokenDeaths!=1) return 8;
    int beforeScopes=arrayDeaths;
    scopedArray(NO);
    @try { scopedArray(YES); } @catch (NSException *expected) {
        if (![expected.name isEqualToString:@"ProbeExpected"]) return 9;
    }
    printf("arrayScopes normalAndExceptionDeaths=%d\n",arrayDeaths-beforeScopes);
    if(arrayDeaths-beforeScopes!=2) return 10;
    [bytes release];
    puts("PASS: factory lifetime gap; owned image/array; nil-init cleanup; normal/exception scope cleanup; retained element balance");
} return 0; }
