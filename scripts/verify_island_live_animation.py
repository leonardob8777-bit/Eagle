#!/usr/bin/env python3
"""Run production Island media functions against real UIKit/Core Animation.

Only the process transport is replaced by local Objective-C dispatch. This is
an iOS Simulator app; it cannot access SpringBoard or prepare kernel access.
"""
import argparse
from eagle_project_paths import app_source_path
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument('simulator')
parser.add_argument('frames', type=Path)
parser.add_argument('--ios-major', type=int, choices=(26, 27), default=27)
args = parser.parse_args()
repo = Path(__file__).resolve().parents[1]
source = (repo / app_source_path('kexploit/pe/rc.m')).read_text()


def block(marker):
    start = source.index(marker)
    while source.find(';', start, source.index('{', start)) >= 0:
        start = source.index(marker, start + len(marker))
    opening = source.index('{', start)
    end, depth = opening + 1, 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


def structure(name):
    end = source.index('} ' + name + ';') + len('} ' + name + ';')
    return source[source.rfind('typedef struct {', 0, end):end]


limits = re.search(r'enum \{\s*kEagleRuntimeCacheCapacity[\s\S]*?\n\};', source).group()
native = limits + '\n' + '\n'.join(structure(name) for name in (
    'EagleRuntimeCacheEntry', 'EagleRuntimeCache', 'EagleRuntimeOperationScope', 'EagleRemoteRetainScope'))
native += '\nstatic __thread EagleRuntimeCache gEagleRuntimeCache = {0};\n'
native += '\n'.join(block(marker) for marker in [
    'static void eagle_runtime_cache_prepare(',
    'static EagleRuntimeOperationScope eagle_runtime_operation_enter(',
    'static void eagle_runtime_operation_leave(',
    'static void eagle_remote_retain_scope_leave(',
    'static uint64_t eagle_build_remote_image_data(',
    'static uint64_t eagle_build_remote_image(',
    'static uint64_t eagle_dock_gallery_owned_string(',
    'static bool eagle_dock_gallery_set_owned_animation_decimal(',
    'static bool eagle_verify_island_live_animation(',
    'static bool eagle_install_island_live_texture(',
])
frame_reader = (repo / app_source_path('kexploit/pe/EagleIslandFrameReader.h')).read_text()
prefix = r'''
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#include <CommonCrypto/CommonDigest.h>
#include <pthread.h>
#include <stdarg.h>
#include <string.h>
#include <stdlib.h>
static void recordImageWrite(uint64_t address,size_t length);
@interface RemoteCall : NSObject
@property int pid;
@property BOOL healthy;
@property BOOL lastCallTimedOut;
@property BOOL trojanMemIsStackFallback;
- (bool)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)length;
@end
@implementation RemoteCall
- (bool)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)length {
    if(!self.healthy||self.lastCallTimedOut||!address||!bytes)return false;
    recordImageWrite(address,length);memcpy((void *)address,bytes,length);return true;
}
@end
static NSInteger fixtureIOSMajor = FIXTURE_IOS_MAJOR;
static NSInteger rc_runtime_ios_major_version(void){return fixtureIOSMajor;}
static NSUInteger ownedArrays=0,releasedArrays=0,arrayFactories=0,imageConstructors=0,imageFactories=0,releasedImages=0,outstandingBuffers=0;
static NSUInteger bufferAllocations=0,bufferFrees=0,imageWriteCalls=0,maximumImageWrite=0;
static uint64_t operationWriteAddress=0;
static uint64_t pendingArrayAllocation=0,pendingImageAllocation=0,currentValues=0,pendingAnimationAllocation=0;
static NSMutableSet *stringBuffers;
static NSCountedSet *detachedOwners;
static NSUInteger detachedConstructors=0,detachedReleases=0;
static uint64_t remote_alloc_str(RemoteCall *p,const char *text){
    if(!p.healthy||p.lastCallTimedOut)return 0;
    if(!stringBuffers)stringBuffers=[NSMutableSet new];
    char *copy=strdup(text);if(copy)[stringBuffers addObject:[NSValue valueWithPointer:copy]];return(uint64_t)copy;
}
static pthread_mutex_t eagle_island_live_lock = PTHREAD_MUTEX_INITIALIZER;
static char eagle_island_live_directory[4096];
static unsigned char eagle_island_live_hashes[17][CC_SHA256_DIGEST_LENGTH];
static bool eagle_island_live_configured = true;
static BOOL testReduceMotion = NO;
#define UIAccessibilityIsReduceMotionEnabled() testReduceMotion
static uint64_t eagle_cached_sel(RemoteCall *p, const char *name) { return (uint64_t)sel_registerName(name); }
static uint64_t eagle_cached_class(RemoteCall *p, const char *name) { return (uint64_t)objc_getClass(name); }
static uint64_t eagle_cached_NSString(RemoteCall *p, const char *s) { return (uint64_t)[NSString stringWithUTF8String:s]; }
static uint64_t remote_msg(RemoteCall *p,uint64_t obj,uint64_t sel,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    const char *name=sel_getName((SEL)sel);
    if(!detachedOwners)detachedOwners=[NSCountedSet new];
    NSValue *objectPointer=[NSValue valueWithPointer:(void *)obj];
    bool animationAllocation=(id)obj==CAKeyframeAnimation.class&&!strcmp(name,"alloc");
    bool detachedInit=!strcmp(name,"initWithUTF8String:")||!strcmp(name,"initWithString:")||(obj==pendingAnimationAllocation&&!strcmp(name,"init"));
    bool arrayAllocation=(id)obj==NSMutableArray.class&&!strcmp(name,"alloc");
    bool arrayFactory=(id)obj==NSMutableArray.class&&!strcmp(name,"arrayWithCapacity:");
    bool imageAllocation=(id)obj==UIImage.class&&!strcmp(name,"alloc");
    bool arrayInit=obj==pendingArrayAllocation&&!strcmp(name,"initWithCapacity:");
    bool imageInit=obj==pendingImageAllocation&&!strcmp(name,"initWithData:");
    bool imageFactory=(id)obj==UIImage.class&&!strcmp(name,"imageWithData:");
    if(!strcmp(name,"release")&&[(id)obj isKindOfClass:UIImage.class])releasedImages++;
    if(!strcmp(name,"release")&&[detachedOwners containsObject:objectPointer]){detachedReleases++;[detachedOwners removeObject:objectPointer];}
    uint64_t result=((uint64_t(*)(id,SEL,uint64_t,uint64_t,uint64_t,uint64_t))objc_msgSend)((id)obj,(SEL)sel,a,b,c,d);
    if(animationAllocation)pendingAnimationAllocation=result;
    if(detachedInit&&result){detachedConstructors++;[detachedOwners addObject:[NSValue valueWithPointer:(void *)result]];if(obj==pendingAnimationAllocation)pendingAnimationAllocation=0;}
    if(arrayAllocation)pendingArrayAllocation=result;
    if(arrayFactory&&result)arrayFactories++;
    if(imageAllocation)pendingImageAllocation=result;
    if(arrayInit&&result){ownedArrays++;currentValues=result;pendingArrayAllocation=0;}
    if(imageInit&&result){imageConstructors++;pendingImageAllocation=0;}
    if(imageFactory&&result)imageFactories++;
    return result;
}
static uint64_t remote_getClass(RemoteCall *p,const char *name){return eagle_cached_class(p,name);}
static uint64_t remote_sel(RemoteCall *p,const char *name){return eagle_cached_sel(p,name);}
static uint64_t fixtureArbCall(RemoteCall *p,const char *function,uint64_t value) {
    if(!strcmp(function,"malloc")){void *memory=malloc((size_t)value);if(memory){outstandingBuffers++;bufferAllocations++;}return (uint64_t)memory;}
    if(!strcmp(function,"free")){
        NSValue *pointer=[NSValue valueWithPointer:(void *)value];
        if([stringBuffers containsObject:pointer]){[stringBuffers removeObject:pointer];free((void *)value);return 0;}
        if(value){free((void *)value);outstandingBuffers--;bufferFrees++;}return 0;
    }
    if(!strcmp(function,"objc_release")){
        if(value==currentValues){releasedArrays++;currentValues=0;}
        remote_msg(p,value,eagle_cached_sel(p,"release"),0,0,0,0);return 0;
    }
    NSCAssert(NO,@"Unexpected local fixture primitive");return 0;
}
#define RemoteArbCall(proc,function,value) fixtureArbCall(proc,#function,value)
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *p,uint64_t obj,const char *sel,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    return remote_msg(p,obj,eagle_cached_sel(p,sel),a,b,c,d);
}
static uint64_t eagle_main_msg(RemoteCall *p,uint64_t obj,const char *sel,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    NSCAssert(NSThread.isMainThread,@"UIKit must run on main");
    return eagle_cached_safe_remote_msg(p,obj,sel,a,b,c,d);
}
static bool eagle_main_send(RemoteCall *p,uint64_t obj,const char *sel,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    eagle_main_msg(p,obj,sel,a,b,c,d); return true;
}
static bool eagle_cached_remote_responds(RemoteCall *p,uint64_t obj,const char *selector){return p.healthy&&!p.lastCallTimedOut&&[(id)obj respondsToSelector:sel_registerName(selector)];}
static bool eagle_set_remote_decimal_value(RemoteCall *p,uint64_t obj,const char *key,const char *value) {
    [(id)obj setValue:@(atof(value)) forKey:[NSString stringWithUTF8String:key]]; return true;
}
static void eagle_island_trace(const char *stage,const char *format,...) {
    printf("%s ",stage); va_list args; va_start(args,format); vprintf(format,args); va_end(args); puts("");
}
'''
prefix = prefix.replace('FIXTURE_IOS_MAJOR', str(args.ios_major))
main = r'''
static void require(BOOL good, NSString *message) {
    if (!good) { NSLog(@"FAIL: %@",message); exit(1); }
}
static void recordImageWrite(uint64_t address,size_t length) {
    imageWriteCalls++;maximumImageWrite=MAX(maximumImageWrite,length);
    if(fixtureIOSMajor==27){
        require(length<=kEagleImageUploadChunkSize&&gEagleRuntimeCache.operationDepth>0&&
            address==gEagleRuntimeCache.imageUploadBuffer,@"Live writes use the active operation's bounded scratch");
        if(!operationWriteAddress)operationWriteAddress=address;
        require(address==operationWriteAddress,@"All Live frames and chunks reuse one address in the current batch");
    }
}
static bool runLive(RemoteCall *proc,uint64_t layer,bool animate) {
    require(!gEagleRuntimeCache.operationDepth&&!gEagleRuntimeCache.imageUploadBuffer,
        @"The preceding Live operation has ended and released its scratch");
    operationWriteAddress=0;
    EagleRuntimeOperationScope operation __attribute__((cleanup(eagle_runtime_operation_leave)))=
        eagle_runtime_operation_enter(proc);
    (void)operation;
    return eagle_install_island_live_texture(proc,layer,animate);
}
static void checkOwnership(void) {
    require(detachedConstructors==detachedReleases&&detachedOwners.count==0&&stringBuffers.count==0,@"All owned Live strings/numbers/animation and their C buffers are released");
    require(ownedArrays==releasedArrays&&currentValues==0,@"Every owned Live array is released after poster/animation transfer or failure");
    require(imageConstructors+imageFactories==releasedImages&&outstandingBuffers==0,
        @"Every transferred UIImage and temporary byte buffer is released exactly once");
    require(bufferAllocations==bufferFrees&&!gEagleRuntimeCache.operationDepth&&!gEagleRuntimeCache.imageUploadBuffer,
        @"The actual runtime-operation cleanup releases the shared scratch at batch end");
    if(fixtureIOSMajor==27)require(ownedArrays>0&&arrayFactories==0&&imageFactories==0,
        @"iOS27 arrays and images use owned initializers, avoiding unretained factory results");
    else require(ownedArrays==0&&imageConstructors==0&&arrayFactories>0,@"iOS26 preserves its established array/image constructors");
}
@interface TestApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation TestApp
- (BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)options {
    self.window = [[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds] autorelease];
    self.window.rootViewController = [[[UIViewController alloc] init] autorelease];
    self.window.rootViewController.view.backgroundColor = UIColor.blackColor;
    [self.window makeKeyAndVisible];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC/4),dispatch_get_main_queue(),^{ [self check]; });
    return YES;
}
- (void)check {
    NSString *bundleFrames = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"frames"];
    NSString *frames = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    require([NSFileManager.defaultManager createDirectoryAtPath:frames withIntermediateDirectories:YES attributes:nil error:nil],@"Private fixture frame set created");
    strlcpy(eagle_island_live_directory,frames.UTF8String,sizeof(eagle_island_live_directory));
    for (int index = 1; index <= 17; index++) {
        NSString *name=[NSString stringWithFormat:@"frame%02d.png",index];
        NSData *bytes=[NSData dataWithContentsOfFile:[bundleFrames stringByAppendingPathComponent:name]];
        NSString *file=[frames stringByAppendingPathComponent:name];
        require(bytes!=nil&&[bytes writeToFile:file atomically:YES],@"Existing local frame bytes materialize exactly");
        struct stat info={0};require(stat(file.fileSystemRepresentation,&info)==0&&info.st_nlink==1,@"Materialized inputs satisfy the unchanged real reader's single-link contract");
        CC_SHA256(bytes.bytes,(CC_LONG)bytes.length,eagle_island_live_hashes[index-1]);
    }
    RemoteCall *proc = [RemoteCall new]; proc.healthy=YES;
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(114,100,174,67)];
    CGRect original = view.frame;
    require(runLive(proc,(uint64_t)view.layer,false),@"Detached poster stage");
    checkOwnership();
    require(view.layer.contents != nil,@"First frame present");
    CGImageRef poster = (CGImageRef)view.layer.contents;
    require(CGImageGetWidth(poster) == 600 && CGImageGetHeight(poster) == 250,
            @"Runtime texture has a bounded 600x250 memory footprint");
    require([view.layer animationForKey:@"eagle.islandGallery.live"] == nil,@"No animation on detached poster");
    require(!eagle_verify_island_live_animation(proc,(uint64_t)view.layer),@"Still is not verified as Live");
    [self.window.rootViewController.view addSubview:view];
    require(view.window != nil,@"Attached candidate has window");
    require(runLive(proc,(uint64_t)view.layer,true),@"Attached Live installs");
    checkOwnership();
    require(CGRectEqualToRect(original,view.frame),@"Vortex geometry unchanged");
    CAKeyframeAnimation *animation = (id)[view.layer animationForKey:@"eagle.islandGallery.live"];
    require(animation.values.count == 17 && fabs(animation.duration - 17.0/6.0)<0.00001,@"17 frames at 6 FPS");
    require([animation.keyPath isEqual:@"contents"] && [animation.calculationMode isEqual:kCAAnimationDiscrete],@"Discrete contents playback");
    require(animation.repeatCount>1000,@"Persistent looping");
    for(id value in animation.values)require(CFGetTypeID((CFTypeRef)value)==CGImageGetTypeID()&&
        CGImageGetWidth((CGImageRef)value)==600&&CGImageGetHeight((CGImageRef)value)==250,
        @"All17 animation CGImages survive release of the temporary owned values array");
    [CATransaction flush];
    NSMutableSet *seen = [NSMutableSet new];
    __block int samples = 0;
    [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
        CALayer *presentation = view.layer.presentationLayer;
        if (presentation.contents) {
            CGImageRef cg=(CGImageRef)presentation.contents;
            if (CFGetTypeID(cg)==CGImageGetTypeID()) {
                CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(cg));
                if(data) { [seen addObject:(NSData*)data]; CFRelease(data); }
            }
        }
        require(eagle_verify_island_live_animation(proc,(uint64_t)view.layer),@"Live key remains installed across commits");
        require(((CAKeyframeAnimation *)[view.layer animationForKey:@"eagle.islandGallery.live"]).values.count==17,
            @"The animation retains17 values after the install function and autorelease scopes return");
        if (++samples < 18) return;
        [timer invalidate];
        require(seen.count >= 3,[NSString stringWithFormat:@"Presentation must move; distinct frames=%lu",(unsigned long)seen.count]);
        [view.layer removeAnimationForKey:@"eagle.islandGallery.live"];
        require(!eagle_verify_island_live_animation(proc,(uint64_t)view.layer),@"Removed animation must fail verification");
        testReduceMotion=YES;
        require(runLive(proc,(uint64_t)view.layer,true),@"Reduce Motion installs poster");
        checkOwnership();
        require([view.layer animationForKey:@"eagle.islandGallery.live"]==nil,@"Reduce Motion has no animation");
        testReduceMotion=NO;
        require(runLive(proc,(uint64_t)view.layer,true)&&
            eagle_verify_island_live_animation(proc,(uint64_t)view.layer),@"Disabling Reduce Motion restores the17-frame animation");
        checkOwnership();
        eagle_island_live_hashes[0][0]^=1;
        require(!runLive(proc,(uint64_t)view.layer,true),@"Changed frame receipt rejects before changing the current animation");
        eagle_island_live_hashes[0][0]^=1;
        require(eagle_verify_island_live_animation(proc,(uint64_t)view.layer),@"Rejected replacement preserves the previous live animation");
        checkOwnership();
        eagle_island_live_directory[0]='\0';
        eagle_island_live_configured = false;
        require(!runLive(proc,(uint64_t)view.layer,false),@"Invalid media rejected");
        checkOwnership();
        [view.layer removeAllAnimations];view.layer.contents=nil;[view removeFromSuperview];
        require(view.superview==nil&&view.layer.contents==nil&&view.layer.animationKeys.count==0,@"Owned test view and media cleanly restore to an empty layer");
        printf("PASS: iOS%ld production Live/image helpers;17 surviving600x250 CGImages;moving presentation (%lu distinct frames);Reduce Motion and restoration;invalid receipt rollback;owned arrays=%lu/releases=%lu;images=%lu/releases=%lu;buffers=%lu\n",
            (long)fixtureIOSMajor,(unsigned long)seen.count,(unsigned long)ownedArrays,(unsigned long)releasedArrays,
            (unsigned long)(imageConstructors+imageFactories),(unsigned long)releasedImages,(unsigned long)outstandingBuffers);
        require(bufferAllocations==(fixtureIOSMajor==27?4:36),@"iOS27 uses one scratch per batch; iOS26 preserves one buffer per image");
        printf("UPLOAD iOS%ld chunks=%lu maximumWrite=%lu allocations=%lu/frees=%lu\n",(long)fixtureIOSMajor,
            (unsigned long)imageWriteCalls,(unsigned long)maximumImageWrite,(unsigned long)bufferAllocations,(unsigned long)bufferFrees);
        fflush(stdout);
        exit(0);
    }];
}
@end
int main(int argc,char **argv) { @autoreleasepool { return UIApplicationMain(argc,argv,nil,@"TestApp"); } }
'''
work = Path(tempfile.mkdtemp(prefix='eagle-island-animation-qa-'))
app = work/'IslandAnimationTest.app'
app.mkdir()
(app/'Info.plist').write_bytes(plistlib.dumps({
    'CFBundleIdentifier':'local.eagle.island-animation-check', 'CFBundleExecutable':'IslandAnimationTest',
    'CFBundleName':'Island Animation Check', 'CFBundlePackageType':'APPL',
    'CFBundleVersion':'1','CFBundleShortVersionString':'1','MinimumOSVersion':'16.0',
    'UIDeviceFamily':[1], 'UILaunchScreen':{},
}))
(work/'Test.m').write_text(prefix+frame_reader+native+main)
subprocess.run(['cp','-R',str(args.frames),str(app/'frames')],check=True)
sdk = subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
subprocess.run(['xcrun','--sdk','iphonesimulator','clang','-fno-objc-arc','-fmodules','-target',
    'arm64-apple-ios16.0-simulator','-isysroot',sdk,'-framework','UIKit','-framework','QuartzCore',
    str(work/'Test.m'),'-o',str(app/'IslandAnimationTest')],check=True)
subprocess.run(['codesign','--force','--sign','-',str(app)],check=True)
subprocess.run(['xcrun','simctl','install',args.simulator,str(app)],check=True)
result=subprocess.run(['xcrun','simctl','launch','--console','--terminate-running-process',args.simulator,
    'local.eagle.island-animation-check'],check=True,capture_output=True,text=True,timeout=60)
output=result.stdout+'\n'+result.stderr
print(output)
if f'PASS: iOS{args.ios_major} production Live/image helpers' not in output:
    raise RuntimeError('Island Live fixture did not pass')
print('Artifacts:',work)
