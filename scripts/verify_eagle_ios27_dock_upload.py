#!/usr/bin/env python3
"""Exercise production image/Dock35 upload with a bounded local page cache.

The data/image/halo/texture functions and operation scopes are production code.
Only memory and Objective-C transport are local. The synthetic quota does not
assert any native engine's capacity. No kernel or physical SpringBoard runs.
"""
import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/kexploit/pe/rc.m").read_text()
DEFAULT_FRAMES = ROOT.parent / "Eagle-Temas-Dock-2026-10-25/03-power-up/dock"


def function(marker):
    start = 0
    while True:
        start = SOURCE.index(marker, start)
        opening = SOURCE.index("{", start)
        if SOURCE.find(";", start, opening) < 0:
            break
        start += len(marker)  # Skip forward declarations.
    cursor, depth = opening + 1, 1
    while depth:
        assert cursor < len(SOURCE), marker
        depth += (SOURCE[cursor] == "{") - (SOURCE[cursor] == "}")
        cursor += 1
    return SOURCE[start:cursor]


def native_type(name):
    end = SOURCE.index("} " + name + ";") + len("} " + name + ";")
    return SOURCE[SOURCE.rfind("typedef struct {", 0, end):end]


PREFIX = r'''
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <CommonCrypto/CommonDigest.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static void require(BOOL good,NSString *message){if(!good){NSLog(@"FAIL: %@",message);fflush(stdout);exit(1);}}
static bool localWrite(uint64_t address,const void *bytes,size_t length);
@interface RemoteCall:NSObject
@property(nonatomic) BOOL healthy,lastCallTimedOut,trojanMemIsStackFallback;
@property(nonatomic) pid_t pid;
- (bool)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)length;
@end
@implementation RemoteCall
- (bool)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)length {
    return self.healthy&&!self.lastCallTimedOut&&localWrite(address,bytes,length);
}
@end
typedef struct {void *base;uint64_t address;size_t capacity;bool freed;} LocalAllocation;
static LocalAllocation allocations[128];
static NSUInteger allocationCount,mallocCalls,freeCalls,writeCalls,appendCalls,streamCalls,imageCalls,animationImageCalls;
static NSUInteger maximumWrite,maximumAllocation,exactImages,failWriteAt,dropAppendAt,pageQuota;
static NSMutableIndexSet *mappedPages;
static NSMutableSet<NSValue *> *dataOwners,*arrayOwners,*imageOwners;
static uint64_t pendingData,pendingArray,pendingAnimation;
static NSMutableSet<NSValue *> *stringAllocations,*detachedOwners;
// The quota fixture models image payload writes. C-string constructors use
// separate owned local buffers and have their own balanced-allocation ledger.
static uint64_t remote_alloc_str(RemoteCall *p,const char *text){
    if(!p.healthy||p.lastCallTimedOut)return 0;char *copy=strdup(text);
    if(copy)[stringAllocations addObject:[NSValue valueWithPointer:copy]];return(uint64_t)copy;
}
static bool throwAppend,badLength;
static NSData *expectedImageBytes;
static NSInteger fixtureIOSMajor=27;
static NSInteger rc_runtime_ios_major_version(void){return fixtureIOSMajor;}
static const NSUInteger pageSize=16384;
static NSUInteger liveAllocations(void){NSUInteger n=0;for(NSUInteger i=0;i<allocationCount;i++)n+=!allocations[i].freed;return n;}
static LocalAllocation *allocationFor(uint64_t address,size_t length){
    for(NSUInteger i=0;i<allocationCount;i++){
        LocalAllocation *a=&allocations[i];
        if(!a->freed&&address>=a->address&&address-a->address<=a->capacity&&length<=a->capacity-(address-a->address))return a;
    }
    return NULL;
}
static bool localWrite(uint64_t address,const void *bytes,size_t length){
    require(allocationFor(address,length)!=NULL,@"Copy stays inside one live transport buffer");
    writeCalls++;maximumWrite=MAX(maximumWrite,length);
    if(failWriteAt&&writeCalls==failWriteAt)return false;
    NSUInteger first=(NSUInteger)(address/pageSize),last=(NSUInteger)((address+length-1)/pageSize);
    NSRange range=NSMakeRange(first,last-first+1);
    NSUInteger added=range.length-[mappedPages countOfIndexesInRange:range];
    if(mappedPages.count+added>pageQuota)return false;
    [mappedPages addIndexesInRange:range];memcpy((void *)address,bytes,length);return true;
}
static uint64_t eagle_cached_sel(RemoteCall *p,const char *s){(void)p;return (uint64_t)sel_registerName(s);}
static uint64_t eagle_cached_class(RemoteCall *p,const char *s){(void)p;return (uint64_t)objc_getClass(s);}
static uint64_t eagle_cached_NSString(RemoteCall *p,const char *s){(void)p;return (uint64_t)[NSString stringWithUTF8String:s];}
static uint64_t remote_sel(RemoteCall *p,const char *s){return eagle_cached_sel(p,s);}
static uint64_t remote_getClass(RemoteCall *p,const char *s){return eagle_cached_class(p,s);}
static uint64_t remote_msg(RemoteCall *p,uint64_t o,uint64_t s,uint64_t a,uint64_t b,uint64_t c,uint64_t d){
    require(p.healthy&&!p.lastCallTimedOut,@"Healthy local Objective-C dispatch");
    const char *name=sel_getName((SEL)s);NSValue *pointer=[NSValue valueWithPointer:(void *)o];
    bool dataAllocation=((id)o==NSMutableData.class||(id)o==NSData.class)&&!strcmp(name,"alloc");
    bool arrayAllocation=(id)o==NSMutableArray.class&&!strcmp(name,"alloc");
    bool animationAllocation=(id)o==CAKeyframeAnimation.class&&!strcmp(name,"alloc");
    bool detachedInit=!strcmp(name,"initWithUTF8String:")||!strcmp(name,"initWithString:")||(o==pendingAnimation&&!strcmp(name,"init"));
    bool dataInit=o==pendingData&&(!strcmp(name,"initWithCapacity:")||!strcmp(name,"initWithBytes:length:"));
    bool arrayInit=o==pendingArray&&!strcmp(name,"initWithCapacity:");
    bool imageInit=!strcmp(name,"initWithData:")&&[(id)o isKindOfClass:UIImage.class];
    bool imageFactory=(id)o==UIImage.class&&!strcmp(name,"imageWithData:");
    if((imageInit||imageFactory)&&expectedImageBytes){
        require([(NSData *)a isEqualToData:expectedImageBytes],@"UIImage receives every original PNG byte exactly");exactImages++;
    }
    if(!strcmp(name,"appendBytes:length:")){
        appendCalls++;if(throwAppend)@throw [NSException exceptionWithName:@"FixtureAppend" reason:nil userInfo:nil];
        if(dropAppendAt&&appendCalls==dropAppendAt)return 0;
    }
    if(!strcmp(name,"length")&&badLength&&[dataOwners containsObject:pointer])return [(NSData *)o length]+1;
    if(!strcmp(name,"release")){[dataOwners removeObject:pointer];[arrayOwners removeObject:pointer];[imageOwners removeObject:pointer];[detachedOwners removeObject:pointer];}
    uint64_t result=((uint64_t(*)(id,SEL,uint64_t,uint64_t,uint64_t,uint64_t))objc_msgSend)((id)o,(SEL)s,a,b,c,d);
    if(dataAllocation)pendingData=result;if(arrayAllocation)pendingArray=result;if(animationAllocation)pendingAnimation=result;
    if(dataInit&&result){[dataOwners addObject:[NSValue valueWithPointer:(void *)result]];pendingData=0;}
    if(arrayInit&&result){[arrayOwners addObject:[NSValue valueWithPointer:(void *)result]];pendingArray=0;}
    if((imageInit||imageFactory)&&result)[imageOwners addObject:[NSValue valueWithPointer:(void *)result]];
    if(detachedInit&&result){[detachedOwners addObject:[NSValue valueWithPointer:(void *)result]];if(o==pendingAnimation)pendingAnimation=0;}
    return result;
}
static uint64_t localArbCall(RemoteCall *p,const char *name,uint64_t value){
    if(!strcmp(name,"malloc")){
        require(allocationCount<128,@"Allocation ledger remains bounded");
        void *base=NULL;size_t rounded=((size_t)value+4096+pageSize-1)/pageSize*pageSize;
        if(posix_memalign(&base,pageSize,rounded))return 0;
        uint64_t address=(uint64_t)base+4096; // Force five pages for a64KiB write.
        allocations[allocationCount++]=(LocalAllocation){base,address,(size_t)value,false};
        mallocCalls++;maximumAllocation=MAX(maximumAllocation,(NSUInteger)value);return address;
    }
    if(!strcmp(name,"free")){
        NSValue *key=[NSValue valueWithPointer:(void *)value];
        if([stringAllocations containsObject:key]){[stringAllocations removeObject:key];free((void *)value);return 0;}
        LocalAllocation *a=allocationFor(value,0);require(a!=NULL,@"Every buffer is freed exactly once");
        memset((void *)a->address,0xA5,a->capacity);a->freed=true;freeCalls++;return 0;
    }
    if(!strcmp(name,"objc_release")){remote_msg(p,value,eagle_cached_sel(p,"release"),0,0,0,0);return 0;}
    require(NO,@"Unexpected local transport primitive");return 0;
}
#define RemoteArbCall(proc,function,value) localArbCall(proc,#function,value)
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d){return remote_msg(p,o,eagle_cached_sel(p,s),a,b,c,d);}
static uint64_t eagle_main_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d){require(NSThread.isMainThread,@"UIKit dispatch stays on main");return eagle_cached_safe_remote_msg(p,o,s,a,b,c,d);}
static bool eagle_main_send(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d){eagle_main_msg(p,o,s,a,b,c,d);return p.healthy&&!p.lastCallTimedOut;}
static bool eagle_cached_remote_responds(RemoteCall *p,uint64_t o,const char *s){return p.healthy&&!p.lastCallTimedOut&&[(id)o respondsToSelector:sel_registerName(s)];}
static bool eagle_set_remote_decimal_value(RemoteCall *p,uint64_t o,const char *s,const char *v){(void)p;[(id)o setValue:@(atof(v)) forKey:[NSString stringWithUTF8String:s]];return true;}
static void eagle_island_trace(const char *s,const char *f,...){printf("%s ",s);va_list a;va_start(a,f);vprintf(f,a);va_end(a);puts("");}
static pthread_mutex_t eagle_remote_dock_lock=PTHREAD_MUTEX_INITIALIZER;
static char eagle_remote_dock_directory[4096];
static int eagle_remote_dock_frame_count=17;
static double eagle_remote_dock_duration=2.833333;
static unsigned char eagle_remote_dock_hashes[17][CC_SHA256_DIGEST_LENGTH];
static bool eagle_remote_dock_configured=true;
static BOOL testReduceMotion=NO;
#define UIAccessibilityIsReduceMotionEnabled() testReduceMotion
'''

DATA_WRAPPER = r'''
static uint64_t eagle_build_remote_image_data(RemoteCall *p,NSData *b,const char *l){streamCalls++;return production_image_data(p,b,l);}
'''
IMAGE_WRAPPER = r'''
static uint64_t eagle_build_remote_image(RemoteCall *p,NSData *b,const char *l){
    imageCalls++;if(!strcmp(l,"dock-gallery-animation"))animationImageCalls++;
    NSData *previous=expectedImageBytes;expectedImageBytes=b;
    @try{return production_image(p,b,l);}@finally{expectedImageBytes=previous;}
}
'''
MAIN = r'''
static pid_t nextPID=100;
static RemoteCall *beginSession(NSUInteger quota,NSInteger major){
    require(liveAllocations()==0,@"Previous session left no live upload buffer");
    for(NSUInteger i=0;i<allocationCount;i++)free(allocations[i].base);
    allocationCount=mallocCalls=freeCalls=writeCalls=appendCalls=streamCalls=imageCalls=animationImageCalls=maximumWrite=maximumAllocation=exactImages=failWriteAt=dropAppendAt=0;
    pendingData=pendingArray=pendingAnimation=0;throwAppend=badLength=false;expectedImageBytes=nil;testReduceMotion=NO;
    [mappedPages release];mappedPages=[NSMutableIndexSet new];pageQuota=quota;
    [dataOwners release];[arrayOwners release];[imageOwners release];[stringAllocations release];[detachedOwners release];
    stringAllocations=[NSMutableSet new];detachedOwners=[NSMutableSet new];
    dataOwners=[NSMutableSet new];arrayOwners=[NSMutableSet new];imageOwners=[NSMutableSet new];
    fixtureIOSMajor=major;RemoteCall *p=[RemoteCall new];p.pid=nextPID++;p.healthy=YES;return p;
}
static void endSession(RemoteCall *p){
    require(liveAllocations()==0&&mallocCalls==freeCalls&&gEagleRuntimeCache.operationDepth==0&&gEagleRuntimeCache.imageUploadBuffer==0,
        @"Outermost real operation releases and clears its scratch exactly once");
    require(dataOwners.count==0&&arrayOwners.count==0&&imageOwners.count==0&&stringAllocations.count==0&&detachedOwners.count==0,@"Temporary NSData, values, UIImage and Live strings/numbers/animation ownership is balanced");[p release];
}
static NSData *payload(NSUInteger n){
    NSMutableData *d=[NSMutableData dataWithLength:n];uint8_t *b=d.mutableBytes;
    for(NSUInteger i=0;i<n;i++)b[i]=(uint8_t)((i*73+i/251)%256);return d;
}
static void checkDataAndScopes(void){
    RemoteCall *p=beginSession(100,27);
    {
        EagleRuntimeOperationScope outer __attribute__((cleanup(eagle_runtime_operation_leave)))=eagle_runtime_operation_enter(p);
        uint64_t buffer=0;const NSUInteger lengths[]={1,65535,65536,65537,196625};
        for(size_t i=0;i<sizeof(lengths)/sizeof(lengths[0]);i++){
            NSData *bytes=payload(lengths[i]);
            {
                EagleRuntimeOperationScope inner __attribute__((cleanup(eagle_runtime_operation_leave)))=eagle_runtime_operation_enter(p);
                uint64_t data=eagle_build_remote_image_data(p,bytes,"boundary");
                require(data&&[(NSData *)data isEqualToData:bytes],@"Chunk boundaries reconstruct every source byte exactly");
                remote_msg(p,data,eagle_cached_sel(p,"release"),0,0,0,0);
                if(!buffer)buffer=gEagleRuntimeCache.imageUploadBuffer;
                require(buffer&&buffer==gEagleRuntimeCache.imageUploadBuffer&&gEagleRuntimeCache.operationDepth==2,@"Nested operations share one live scratch");(void)inner;
            }
            require(gEagleRuntimeCache.operationDepth==1&&gEagleRuntimeCache.imageUploadBuffer==buffer&&freeCalls==0,@"Inner leave preserves outer scratch ownership");
        }
        require(mallocCalls==1&&maximumAllocation==65536&&maximumWrite<=65536&&mappedPages.count==5,@"One64KiB scratch maps at most five worst-aligned pages");(void)outer;
    }
    endSession(p);
    for(unsigned fault=0;fault<4;fault++){
        p=beginSession(100,27);NSData *bytes=payload(65537);bool caught=false;
        if(fault==0)failWriteAt=2;if(fault==1)dropAppendAt=2;if(fault==2)badLength=true;if(fault==3)throwAppend=true;
        @try{
            uint64_t data=eagle_build_remote_image_data(p,bytes,"injected-failure"); // No operation: per-call @finally.
            require(data==0,@"Copy, silent append and length failures cannot report a completed payload");
        }@catch(NSException *e){caught=[e.name isEqualToString:@"FixtureAppend"];}
        require(caught==(fault==3)&&liveAllocations()==0&&dataOwners.count==0,@"Failure and exception release scratch and owned data");endSession(p);
    }
    puts("PASS: exact chunk boundaries, real nested operation lifetimes, copy/append/length/exception rejection and fallback cleanup");
}
static void loadFrames(void){
    NSString *bundle=[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"frames"];
    // simctl can hard-link unchanged bundle resources between reinstalls.
    // Production input is an app-owned generated frame set; materialize that
    // contract instead of weakening the real reader's strict nlink==1 check.
    NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"eagle-verified-frames-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    require([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil],@"Fixture owns a new private input directory");
    strlcpy(eagle_remote_dock_directory,dir.fileSystemRepresentation,sizeof(eagle_remote_dock_directory));
    for(int i=1;i<=17;i++){
        NSString *name=[NSString stringWithFormat:@"frame%02d.png",i];
        NSData *b=[NSData dataWithContentsOfFile:[bundle stringByAppendingPathComponent:name]];
        NSString *path=[dir stringByAppendingPathComponent:name];
        require(b!=nil&&[b writeToFile:path atomically:YES],@"Existing local frame bytes materialize exactly");
        struct stat info={0};require(stat(path.fileSystemRepresentation,&info)==0&&info.st_nlink==1,@"Materialized fixture frames satisfy the unchanged real reader's single-link contract");
        CC_SHA256(b.bytes,(CC_LONG)b.length,eagle_remote_dock_hashes[i-1]);
    }
}

static void checkTexture(NSUInteger quota,int count,bool reduceMotion,bool failCopy){
    RemoteCall *p=beginSession(quota,27);eagle_remote_dock_frame_count=count;testReduceMotion=reduceMotion;
    UIView *view=[[UIView alloc] initWithFrame:CGRectMake(0,100,428,118.666667)];bool installed=false;
    {
        EagleRuntimeOperationScope outer __attribute__((cleanup(eagle_runtime_operation_leave)))=eagle_runtime_operation_enter(p);
        UIImage *halo=eagle_dock_gallery_glow_image(184,122,150,426,116.666667);
        uint64_t image=eagle_build_remote_image(p,UIImagePNGRepresentation(halo),"fixture-halo");
        require(image!=0,@"Real halo fits the bounded session");remote_msg(p,image,eagle_cached_sel(p,"release"),0,0,0,0);
        uint64_t scratch=gEagleRuntimeCache.imageUploadBuffer;if(failCopy)failWriteAt=writeCalls+8;
        {
            EagleRuntimeOperationScope inner __attribute__((cleanup(eagle_runtime_operation_leave)))=eagle_runtime_operation_enter(p);
            installed=eagle_install_dock_gallery_texture(p,(uint64_t)view.layer,EagleDockGalleryRemote);(void)inner;
        }
        require(gEagleRuntimeCache.imageUploadBuffer==scratch&&liveAllocations()==1&&freeCalls==0,@"Shared scratch survives nested texture success and failure");
        CAKeyframeAnimation *animation=(id)[view.layer animationForKey:@"eagle.dockGallery.remote"];
        if(failCopy)require(!installed&&animation==nil&&dataOwners.count==0&&arrayOwners.count==0,@"Failed frame copy rejects the loop and releases incomplete data/values");
        else{
            require(installed&&view.layer.contents!=nil,@"Static/animated Dock textures install from exact copies");
            if(count==17&&!reduceMotion){
                require(animation.values.count==17&&animation.values.firstObject==view.layer.contents&&[animation.keyPath isEqual:@"contents"]&&
                    [animation.calculationMode isEqual:kCAAnimationDiscrete]&&fabs(animation.duration-2.833333)<.000001,@"Seventeen live values reuse poster frame1 and preserve loop timing");
                for(id value in animation.values)require(CFGetTypeID((CFTypeRef)value)==CGImageGetTypeID(),@"All17 CGImages survive temporary owner cleanup");
                require(imageCalls==18&&animationImageCalls==16,@"Frame1 transfers once: halo, poster and sixteen remaining frames");
            }else require(animation==nil&&imageCalls==2,@"Static and Reduce Motion transfer only halo and poster");
            require(exactImages==imageCalls,@"Every UIImage received identical source PNG bytes");
        }
        require(mappedPages.count<=5&&maximumWrite<=65536&&mallocCalls==1,@"Payload stays within five pages under100/128 quotas for the entire clip");
        printf("UPLOAD quota=%lu frames=%d reduceMotion=%d injectedCopy=%d installed=%d images=%lu animationImages=%lu chunks=%lu mappedPages=%lu maxWrite=%lu allocations=%lu\n",
            (unsigned long)quota,count,reduceMotion,failCopy,installed,(unsigned long)imageCalls,(unsigned long)animationImageCalls,
            (unsigned long)writeCalls,(unsigned long)mappedPages.count,(unsigned long)maximumWrite,(unsigned long)mallocCalls);(void)outer;
    }
    [view.layer removeAllAnimations];view.layer.contents=nil;[view release];endSession(p);
}
static void checkLegacy(void){
    RemoteCall *p=beginSession(128,26);
    NSString *path=[[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"frames"] stringByAppendingPathComponent:@"frame01.png"];
    NSData *bytes=[NSData dataWithContentsOfFile:path];
    {
        EagleRuntimeOperationScope outer __attribute__((cleanup(eagle_runtime_operation_leave)))=eagle_runtime_operation_enter(p);
        uint64_t image=eagle_build_remote_image(p,bytes,"legacy26");require(image!=0,@"Legacy26 image constructor remains functional");
        remote_msg(p,image,eagle_cached_sel(p,"release"),0,0,0,0);
        require(streamCalls==0&&appendCalls==0&&gEagleRuntimeCache.imageUploadBuffer==0&&maximumAllocation==bytes.length,
            @"iOS26 retains its full-buffer branch without streamed appends");(void)outer;
    }
    endSession(p);puts("PASS: iOS26 legacy image constructor preserves its full-buffer transport");
}
@interface UploadApp:UIResponder<UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation UploadApp
- (BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)options{
    self.window=[[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds] autorelease];self.window.rootViewController=[[[UIViewController alloc] init] autorelease];
    [self.window makeKeyAndVisible];dispatch_async(dispatch_get_main_queue(),^{[self run];});return YES;
}
- (void)run{
    checkDataAndScopes();loadFrames();checkTexture(100,17,false,false);checkTexture(128,17,false,false);
    checkTexture(100,1,false,false);checkTexture(128,17,true,false);checkTexture(100,17,false,true);checkLegacy();
    puts("PASS: production Dock35 streamed upload; exact bytes;17 values;bounded five-page mapping;operation/fallback cleanup;static/Reduce Motion/copy faults;local transport only");
    fflush(stdout);exit(0);
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,@"UploadApp");}}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", required=True)
    parser.add_argument("--frames", type=Path, default=DEFAULT_FRAMES)
    args = parser.parse_args()
    assert all((args.frames / f"frame{i:02d}.png").is_file() for i in range(1, 18)), "17 local PNGs required"
    image = function("static uint64_t eagle_build_remote_image(")
    assert "if (rc_runtime_ios_major_version() == 27)" in image
    assert "data = eagle_build_remote_image_data(proc, bytes, label);" in image
    assert "remote_write:remoteBuffer" in image
    first = SOURCE.index("enum {\n    kEagleRuntimeCacheCapacity")
    native = SOURCE[first:SOURCE.index("};", first) + 2] + "\n"
    native += "\n".join(native_type(n) for n in ("EagleRuntimeCacheEntry", "EagleRuntimeCache", "EagleRuntimeOperationScope", "EagleRemoteRetainScope"))
    native += "\nstatic __thread EagleRuntimeCache gEagleRuntimeCache={0};\n"
    native += "\n".join(function(m) for m in ("static void eagle_runtime_cache_prepare(", "static EagleRuntimeOperationScope eagle_runtime_operation_enter(",
                                              "static void eagle_runtime_operation_leave(", "static void eagle_remote_retain_scope_leave("))
    native += "\n" + function("static uint64_t eagle_build_remote_image_data(").replace("static uint64_t eagle_build_remote_image_data(", "static uint64_t production_image_data(", 1)
    native += DATA_WRAPPER + image.replace("static uint64_t eagle_build_remote_image(", "static uint64_t production_image(", 1) + IMAGE_WRAPPER
    first = SOURCE.index("enum {\n    EagleIslandAuraGlacier")
    native += SOURCE[first:SOURCE.index("};", first) + 2] + '\n#include "' + str(ROOT / "EagleSources/views/new/DockGalleryGlow.h") + '"\n'
    native += "\n".join(function(m) for m in ("UIImage *eagle_dock_gallery_glow_image(", "static bool eagle_is_dock_gallery_mode(", "static uint64_t eagle_dock_gallery_owned_string(", "static bool eagle_dock_gallery_set_owned_animation_decimal(", "static UIImage *eagle_dock_gallery_bounded_live_frame(", "static bool eagle_install_dock_gallery_texture("))
    reader = (ROOT / "EagleSources/kexploit/pe/EagleIslandFrameReader.h").read_text()
    with tempfile.TemporaryDirectory(prefix="eagle-dock-upload-") as temporary:
        work = Path(temporary)
        app = work / "DockUpload.app"
        app.mkdir()
        shutil.copytree(args.frames, app / "frames")
        (app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "local.eagle.dock-upload-check", "CFBundleExecutable": "DockUpload", "CFBundleName": "DockUpload",
            "CFBundlePackageType": "APPL", "CFBundleVersion": "1", "CFBundleShortVersionString": "1", "MinimumOSVersion": "16.0",
            "UIDeviceFamily": [1], "UILaunchScreen": {},
        }))
        code = work / "Fixture.m"
        code.write_text(PREFIX + reader + native + MAIN)
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        subprocess.run(["xcrun", "clang", "-target", "arm64-apple-ios16.0-simulator", "-isysroot", sdk, "-fno-objc-arc", "-fblocks",
                        "-fobjc-exceptions", "-fexceptions", str(code), "-framework", "UIKit", "-framework", "QuartzCore",
                        "-framework", "Foundation", "-framework", "CoreGraphics", "-lobjc", "-o", str(app / "DockUpload")], check=True, timeout=60)
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)
        subprocess.run(["xcrun", "simctl", "install", args.simulator, str(app)], check=True, timeout=30)
        result = subprocess.run(["xcrun", "simctl", "launch", "--console", args.simulator, "local.eagle.dock-upload-check"],
                                capture_output=True, text=True, timeout=60)
        output = result.stdout + "\n" + result.stderr
        print(output)
        assert "PASS: production Dock35 streamed upload" in output, "Dock upload fixture did not pass"


if __name__ == "__main__":
    main()
