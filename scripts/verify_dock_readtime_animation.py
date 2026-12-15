#!/usr/bin/env python3
"""Run the Dock texture installer in a fixture app on an iOS Simulator."""
from pathlib import Path
import json
import plistlib
import shutil
import struct
import subprocess
import tempfile
import uuid
import zlib

from eagle_project_paths import app_source_path
from eagle_simulator_fixture_device import shared_simulator

repo = Path(__file__).resolve().parents[1]
source = (repo / app_source_path('kexploit/pe/rc.m')).read_text()
reader = (repo / app_source_path('kexploit/pe/EagleIslandFrameReader.h')).read_text()


def block(marker, text=source):
    start = text.index(marker)
    opening = text.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]


def png(index):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    color = (index * 13 % 256, index * 29 % 256, index * 47 % 256, 255)
    raw = (b'\0' + bytes(color) * 1146) * 318
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 1146, 318, 8, 6, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


enum_start = source.rfind('enum {', 0, source.index('EagleDockGalleryRemote = 35'))
enums = source[enum_start:source.index('};', enum_start) + 2]
native = '\n'.join(block(marker) for marker in (
    'static bool eagle_is_dock_gallery_mode(',
    'static bool eagle_install_dock_gallery_texture(',
))
historical_source = subprocess.check_output([
    'git', 'show', 'e6c83d1e:EagleSources/kexploit/pe/rc.m'
], cwd=repo, text=True)
historical_native = block('static bool eagle_install_dock_gallery_texture(', historical_source)
historical_native = historical_native.replace(
    'eagle_install_dock_gallery_texture(', 'eagle_install_dock_gallery_texture_historic(', 1
)
prefix = r'''
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#include <CommonCrypto/CommonDigest.h>
#include <pthread.h>
@interface RemoteCall : NSObject
@property BOOL healthy;
@property BOOL lastCallTimedOut;
@end
@implementation RemoteCall
@end
static pthread_mutex_t eagle_remote_dock_lock = PTHREAD_MUTEX_INITIALIZER;
static char eagle_remote_dock_directory[4096];
static int eagle_remote_dock_frame_count = 0;
static double eagle_remote_dock_duration = 0;
static unsigned char eagle_remote_dock_hashes[17][CC_SHA256_DIGEST_LENGTH];
static bool eagle_remote_dock_configured = false;
static BOOL testReduceMotion = NO;
#define UIAccessibilityIsReduceMotionEnabled() testReduceMotion
static uint64_t eagle_cached_sel(RemoteCall *p, const char *name) { return (uint64_t)sel_registerName(name); }
static uint64_t remote_sel(RemoteCall *p, const char *name) { return eagle_cached_sel(p,name); }
static uint64_t eagle_cached_class(RemoteCall *p, const char *name) { return (uint64_t)objc_getClass(name); }
static uint64_t eagle_cached_NSString(RemoteCall *p, const char *s) { return (uint64_t)[NSString stringWithUTF8String:s]; }
static uint64_t remote_msg(RemoteCall *p,uint64_t obj,uint64_t sel,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    return ((uint64_t(*)(id,SEL,uint64_t,uint64_t,uint64_t,uint64_t))objc_msgSend)((id)obj,(SEL)sel,a,b,c,d);
}
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *p,uint64_t obj,const char *sel,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    return remote_msg(p,obj,eagle_cached_sel(p,sel),a,b,c,d);
}
static uint64_t eagle_main_msg(RemoteCall *p,uint64_t obj,const char *sel,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    NSCAssert(NSThread.isMainThread,@"UIKit on main");
    return eagle_cached_safe_remote_msg(p,obj,sel,a,b,c,d);
}
static bool eagle_main_send(RemoteCall *p,uint64_t obj,const char *sel,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    eagle_main_msg(p,obj,sel,a,b,c,d); return true;
}
static uint64_t eagle_build_remote_image(RemoteCall *p,NSData *bytes,const char *label) {
    return (uint64_t)[[UIImage imageWithData:bytes] retain];
}
static bool eagle_set_remote_decimal_value(RemoteCall *p,uint64_t obj,const char *key,const char *value) {
    [(id)obj setValue:@(atof(value)) forKey:[NSString stringWithUTF8String:key]]; return true;
}
'''
main = r'''
static void require(BOOL good, NSString *message) { if (!good) { NSLog(@"FAIL: %@",message); exit(1); } }
@interface TestApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation TestApp
- (BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)options {
    self.window = [[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds] autorelease];
    self.window.rootViewController = [[[UIViewController alloc] init] autorelease];
    [self.window makeKeyAndVisible];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{ [self check]; });
    return YES;
}
- (void)check {
    NSString *bundleFrames = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"frames"];
    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:@"frames"];
    [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
    require([NSFileManager.defaultManager copyItemAtPath:bundleFrames toPath:directory error:nil],
            @"writable fixture directory");
    strlcpy(eagle_remote_dock_directory, directory.fileSystemRepresentation, sizeof(eagle_remote_dock_directory));
    for (int i=1; i<=17; i++) {
        NSString *file=[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"frame%02d.png",i]];
        NSData *bytes=[NSData dataWithContentsOfFile:file];
        require(bytes != nil,@"fixture frame exists");
        CC_SHA256(bytes.bytes,(CC_LONG)bytes.length,eagle_remote_dock_hashes[i-1]);
    }
    eagle_remote_dock_configured=true;
    RemoteCall *proc=[RemoteCall new]; proc.healthy=YES;
    eagle_remote_dock_frame_count=1; eagle_remote_dock_duration=1;
    NSString *firstPath=[directory stringByAppendingPathComponent:@"frame01.png"];
    NSData *original=[NSData dataWithContentsOfFile:firstPath];
    NSData *replacement=[NSData dataWithContentsOfFile:
        [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"replacement.png"]];
    require([replacement writeToFile:firstPath atomically:YES],@"valid PNG swap");
    UIView *old=[[[UIView alloc] initWithFrame:CGRectMake(15,15,382,106)] autorelease];
    require(eagle_install_dock_gallery_texture_historic(proc,(uint64_t)old.layer,EagleDockGalleryRemote)
            && old.layer.contents != nil,@"RED: historical Dock accepts swapped valid PNG");
    UIView *guarded=[[[UIView alloc] initWithFrame:CGRectMake(15,15,382,106)] autorelease];
    require(!eagle_install_dock_gallery_texture(proc,(uint64_t)guarded.layer,EagleDockGalleryRemote)
            && guarded.layer.contents == nil,@"GREEN: receipt rejects swapped valid PNG");
    require([original writeToFile:firstPath atomically:YES],@"restore first frame");
    UIView *still=[[[UIView alloc] initWithFrame:CGRectMake(15,150,382,106)] autorelease];
    [self.window.rootViewController.view addSubview:still];
    eagle_remote_dock_frame_count=1; eagle_remote_dock_duration=1;
    require(eagle_install_dock_gallery_texture(proc,(uint64_t)still.layer,EagleDockGalleryRemote),@"static Dock frame");
    require(still.layer.contents != nil && [still.layer animationForKey:@"eagle.dockGallery.remote"]==nil,
            @"static frame without loop");
    UIView *live=[[[UIView alloc] initWithFrame:CGRectMake(15,300,382,106)] autorelease];
    [self.window.rootViewController.view addSubview:live];
    eagle_remote_dock_frame_count=17; eagle_remote_dock_duration=17.0/6.0;
    require(eagle_install_dock_gallery_texture(proc,(uint64_t)live.layer,EagleDockGalleryRemote),@"animated Dock frames");
    CAKeyframeAnimation *animation=(id)[live.layer animationForKey:@"eagle.dockGallery.remote"];
    require(animation.values.count==17 && fabs(animation.duration-17.0/6.0)<0.00001 &&
            animation.repeatCount>1000,@"17-frame persistent loop");
    require([animation.keyPath isEqual:@"contents"] && [animation.calculationMode isEqual:kCAAnimationDiscrete],
            @"discrete contents");
    [CATransaction flush];
    NSMutableSet *seen=[NSMutableSet new];
    __block int samples=0;
    [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
        CALayer *presentation=live.layer.presentationLayer;
        if (presentation.contents) {
            CGImageRef image=(CGImageRef)presentation.contents;
            if (CFGetTypeID(image)==CGImageGetTypeID()) {
                CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(image));
                if (data) { [seen addObject:(NSData*)data]; CFRelease(data); }
            }
        }
        if (++samples<18) return;
        [timer invalidate];
        require(seen.count>=3,[NSString stringWithFormat:@"moving frames=%lu",(unsigned long)seen.count]);
        testReduceMotion=YES;
        UIView *reduced=[[[UIView alloc] initWithFrame:CGRectMake(15,450,382,106)] autorelease];
        [self.window.rootViewController.view addSubview:reduced];
        require(eagle_install_dock_gallery_texture(proc,(uint64_t)reduced.layer,EagleDockGalleryRemote),
                @"Reduce Motion poster");
        require([reduced.layer animationForKey:@"eagle.dockGallery.remote"]==nil,@"no loop in Reduce Motion");
        testReduceMotion=NO;
        eagle_remote_dock_configured=false;
        UIView *invalid=[[[UIView alloc] initWithFrame:CGRectMake(15,600,382,106)] autorelease];
        require(!eagle_install_dock_gallery_texture(proc,(uint64_t)invalid.layer,EagleDockGalleryRemote),
                @"missing receipt fails");
        NSLog(@"PASS: historical Dock accepted a valid swap, new installer rejected it; static, 17-frame motion (%lu distinct), Reduce Motion and missing receipt",
              (unsigned long)seen.count);
        exit(0);
    }];
}
@end
int main(int argc,char **argv) { @autoreleasepool { return UIApplicationMain(argc,argv,nil,@"TestApp"); } }
'''

runtimes = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'runtimes', '-j'], text=True))['runtimes']
runtime = next(item for item in runtimes if item['isAvailable'] and item['name'].startswith('iOS ')
               and item['version'] == '26.5')
device_type = next(item['identifier'] for item in runtime['supportedDeviceTypes']
                   if item['productFamily'] == 'iPhone')
shared_device = shared_simulator(runtime['identifier'])
owned_device = shared_device is None
bundle_id = ('local.eagle.dock-animation-check.' + uuid.uuid4().hex[:8]
             if shared_device else 'local.eagle.dock-animation-check')
work = Path(tempfile.mkdtemp(prefix='eagle-dock-animation-'))
app = work / 'DockAnimationTest.app'
app.mkdir()
(app / 'Info.plist').write_bytes(plistlib.dumps({
    'CFBundleIdentifier':bundle_id, 'CFBundleExecutable':'DockAnimationTest',
    'CFBundleName':'Dock Animation Check', 'CFBundlePackageType':'APPL',
    'CFBundleVersion':'1','CFBundleShortVersionString':'1','MinimumOSVersion':'16.0',
    'UIDeviceFamily':[1], 'UILaunchScreen':{},
}))
frames = app / 'frames'
frames.mkdir()
for index in range(1,18):
    (frames / f'frame{index:02d}.png').write_bytes(png(index))
(app / 'replacement.png').write_bytes(png(19))
(work / 'Test.m').write_text('\n'.join((prefix, enums, reader, native, historical_native, main)))
sdk = subprocess.check_output(['xcrun', '--sdk', 'iphonesimulator', '--show-sdk-path'], text=True).strip()
subprocess.run(['xcrun', '--sdk', 'iphonesimulator', 'clang', '-fno-objc-arc', '-fmodules',
                '-target', 'arm64-apple-ios16.0-simulator', '-isysroot', sdk,
                '-framework', 'UIKit', '-framework', 'QuartzCore',
                str(work / 'Test.m'), '-o', str(app / 'DockAnimationTest')], check=True)
subprocess.run(['codesign','--force','--sign','-',str(app)],check=True)
device = shared_device
installed = False
try:
    if owned_device:
        device = subprocess.check_output(['xcrun','simctl','create',f'Eagle-Dock-Readtime-{uuid.uuid4().hex[:8]}',
                                          device_type,runtime['identifier']],text=True,timeout=30).strip()
        subprocess.run(['xcrun','simctl','boot',device],check=True,timeout=45)
        subprocess.run(['xcrun','simctl','bootstatus',device,'-b'],check=True,timeout=120)
    subprocess.run(['xcrun','simctl','install',device,str(app)],check=True,timeout=45)
    installed = True
    subprocess.run(['xcrun','simctl','launch','--console','--terminate-running-process',device,
                    bundle_id],check=True,timeout=90)
finally:
    if owned_device and device:
        subprocess.run(['xcrun','simctl','shutdown',device],capture_output=True,text=True,timeout=30)
        subprocess.run(['xcrun','simctl','delete',device],check=True,timeout=30)
    elif installed:
        subprocess.run(['xcrun','simctl','uninstall',device,bundle_id],
                       check=False,capture_output=True,text=True,timeout=30)
    shutil.rmtree(work)
