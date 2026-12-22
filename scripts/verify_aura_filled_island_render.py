#!/usr/bin/env python3
"""Run exact Island texture helpers on real UIKit/CALayer in Simulator.

Only transport primitives and Reduce Motion input are local adapters. This
never links Eagle's access engine, connects to a physical device, or proves a
SpringBoard effect. The fixture app is installed only on the chosen Simulator.
"""
from pathlib import Path
import argparse
import json
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'EagleSources/kexploit/pe/rc.m').read_text()
ASSETS = ROOT / 'EagleSources/other/media.xcassets'


def block(marker):
    assert SOURCE.count(marker) == 1, marker
    start = SOURCE.index(marker)
    opening = SOURCE.index('{', start)
    cursor, depth = opening + 1, 1
    while depth:
        depth += (SOURCE[cursor] == '{') - (SOURCE[cursor] == '}')
        cursor += 1
    return SOURCE[start:cursor]


def verify_wiring():
    native = block('static bool eagle_style_island_surface(')
    install = block('static bool eagle_install_island_decoration(')
    entry = block('int eagle_set_island_aura(')
    assert 'uint64_t backgroundColor = eagle_island_background_color(' in native
    assert 'eagle_island_background_color(mode, fullColor, tintColor, studioBackground)' in install
    assert 'uint64_t expectedBackground = eagle_island_background_color(' in entry
    assert 'bool requiresTexture = eagle_island_uses_photo_texture(mode) || mode == EagleIslandAuraSignature;' in install
    assert '? eagle_install_signature_aura_texture(proc, auraLayer, false)' in install
    assert 'bool photoReady = !requiresTexture ||' in install
    assert '(photoContentsRead && verifiedPhotoContents != 0)' in install
    assert 'fillReady = backgroundRead && eagle_remote_objects_equal(proc, background, fullColor);' in install
    assert 'photoReady && fillReady && shadowReady' in install
    assert install.index('if (!geometryVerified)') < install.index('if (mode == EagleIslandAuraSignature) {') < install.index('bool promoted')
    assert 'attached && eagle_install_signature_aura_texture(proc, verifiedLayer, true)' in install
    assert 'usleep(80 * 1000)' in install
    assert 'motionReady = eagle_verify_signature_aura_animation(proc, verifiedLayer);' in install
    signature = block('static bool eagle_install_signature_aura_texture(')
    assert 'eagle.islandAura.pulse' not in signature and 'eagle.aura.rainbow' not in signature
    assert 'if (!motionReady)' in install and 'eagle_rollback_island_fallback_candidate(' in install


PREFIX = r'''
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdbool.h>
#include <string.h>

@interface RemoteCall : NSObject
@property(nonatomic) BOOL healthy;
@property(nonatomic) BOOL lastCallTimedOut;
@end
@implementation RemoteCall
@end
static BOOL reducedMotion = NO;
static int dropAnimation = 0; // 1=denied send, 2=silent dropped setter
static BOOL dropContents = NO;
static NSString *missingAsset = nil;
static BOOL fixtureReduceMotion(void) { return reducedMotion; }
static uint64_t ID(id value) { return (uint64_t)value; }
static void require(BOOL okay, NSString *message) {
    if (!okay) { NSLog(@"FAIL: %@", message); fflush(stdout); exit(1); }
}

// Controlled asset absence still executes UIImage's real bundle lookup for
// every other name. Production texture bodies are inserted unchanged below.
@interface UIImage (EagleFixtureLookup)
+ (UIImage *)eagleFixtureImageNamed:(NSString *)name;
@end
@implementation UIImage (EagleFixtureLookup)
+ (UIImage *)eagleFixtureImageNamed:(NSString *)name {
    if (missingAsset && [name isEqualToString:missingAsset]) return nil;
    return [self eagleFixtureImageNamed:name];
}
@end

static BOOL ready(RemoteCall *proc) { return proc && proc.healthy && !proc.lastCallTimedOut; }
static uint64_t eagle_cached_class(RemoteCall *proc, const char *name) {
    return ready(proc) ? (uint64_t)objc_getClass(name) : 0;
}
static uint64_t eagle_cached_sel(RemoteCall *proc, const char *name) {
    (void)proc; return (uint64_t)sel_registerName(name);
}
static uint64_t remote_sel(RemoteCall *proc, const char *name) { return eagle_cached_sel(proc, name); }
static uint64_t eagle_remote_decimal(RemoteCall *proc, const char *text) {
    return ready(proc) ? ID([NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:text]]) : 0;
}
static uint64_t eagle_cached_NSString(RemoteCall *proc, const char *text) {
    return ready(proc) ? ID([NSString stringWithUTF8String:text]) : 0;
}
static uint64_t remote_msg(RemoteCall *proc, uint64_t object, uint64_t selector,
                           uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!ready(proc) || !object) return 0;
    return ((uint64_t (*)(id,SEL,uint64_t,uint64_t,uint64_t,uint64_t))objc_msgSend)
        ((id)object, (SEL)selector, a,b,c,d);
}
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *proc, uint64_t object,
        const char *selector, uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    return remote_msg(proc, object, eagle_cached_sel(proc,selector), a,b,c,d);
}
static uint64_t eagle_main_msg(RemoteCall *proc, uint64_t object,
        const char *selector, uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    require(NSThread.isMainThread, @"UIKit helpers remain on main");
    return eagle_cached_safe_remote_msg(proc,object,selector,a,b,c,d);
}
static bool eagle_main_send(RemoteCall *proc, uint64_t object,
        const char *selector, uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!ready(proc) || !object) return false;
    if (!strcmp(selector,"addAnimation:forKey:") && dropAnimation) return dropAnimation == 2;
    if (!strcmp(selector,"setContents:") && dropContents) return false;
    eagle_main_msg(proc,object,selector,a,b,c,d); return ready(proc);
}
static bool eagle_set_remote_decimal_value(RemoteCall *proc, uint64_t object,
                                           const char *key, const char *value) {
    if (!ready(proc) || !object) return false;
    [(id)object setValue:@(atof(value)) forKey:[NSString stringWithUTF8String:key]];
    return true;
}
static uint64_t eagle_build_remote_image(RemoteCall *proc, NSData *bytes, const char *label) {
    (void)label;
    return ready(proc) && bytes ? ID([[UIImage alloc] initWithData:bytes]) : 0;
}
#define UIAccessibilityIsReduceMotionEnabled fixtureReduceMotion
'''

MAIN = r'''
static void colorPixels(UIView *view, int red, int green, int blue) {
    const size_t width = 134, height = 44;
    unsigned char *bytes = calloc(width*height,4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap = CGBitmapContextCreate(bytes,width,height,8,width*4,space,
        kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    require(bitmap != NULL,@"RGBA bitmap allocated");
    [view.layer renderInContext:bitmap];
    for (int x=26;x<=108;x+=41) for (int y=12;y<=32;y+=10) {
        size_t i=((size_t)y*width+(size_t)x)*4;
        require(abs(bytes[i]-red)<=2 && abs(bytes[i+1]-green)<=2 && abs(bytes[i+2]-blue)<=2 && bytes[i+3]==255,
            [NSString stringWithFormat:@"Glow fully fills body at %d,%d: %u,%u,%u,%u",x,y,bytes[i],bytes[i+1],bytes[i+2],bytes[i+3]]);
    }
    CGContextRelease(bitmap); CGColorSpaceRelease(space); free(bytes);
}
static NSData *imageData(CGImageRef image) {
    if (!image) return nil;
    CFDataRef bytes=CGDataProviderCopyData(CGImageGetDataProvider(image));
    return [(NSData *)bytes autorelease];
}
static void checkEagleImage(CGImageRef image) {
    require(image && CGImageGetWidth(image)==402 && CGImageGetHeight(image)==132,@"Real texture dimensions");
    size_t width=402,height=132;
    unsigned char *pixels=calloc(width*height,4);
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap=CGBitmapContextCreate(pixels,width,height,8,width*4,space,
        kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(bitmap,CGRectMake(0,0,width,height),image);
    for (int x=80;x<=320;x+=120) {
        size_t p=(66*width+(size_t)x)*4;
        require(pixels[p+3]==255 && abs(pixels[p]-pixels[p+1])<=1 && abs(pixels[p+1]-pixels[p+2])<=1,
            @"Eagle body is opaque grayscale, including its center");
    }
    CGContextRelease(bitmap);CGColorSpaceRelease(space);free(pixels);
}
@interface TestApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation TestApp
- (BOOL)application:(UIApplication*)application didFinishLaunchingWithOptions:(NSDictionary*)options {
    (void)application;(void)options;
    self.window=[[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds] autorelease];
    self.window.rootViewController=[[[UIViewController alloc] init] autorelease];
    self.window.rootViewController.view.backgroundColor=UIColor.whiteColor;
    [self.window makeKeyAndVisible];
    dispatch_async(dispatch_get_main_queue(),^{[self run];});
    return YES;
}
- (void)run {
    method_exchangeImplementations(class_getClassMethod(UIImage.class,@selector(imageNamed:)),
        class_getClassMethod(UIImage.class,@selector(eagleFixtureImageNamed:)));
    RemoteCall *proc=[RemoteCall new];proc.healthy=YES;
    UIView *view=[[[UIView alloc] initWithFrame:CGRectMake(40,100,134,44)] autorelease];
    view.layer.cornerRadius=22;
    [self.window.rootViewController.view addSubview:view];
    CGRect frame=view.frame,bounds=view.bounds;CGAffineTransform transform=view.transform;
    UIColor *tint=[UIColor colorWithWhite:.28 alpha:1], *black=UIColor.blackColor;
    const int colors[][3]={{255,42,149},{31,207,255},{255,255,255},{0,0,0},{64,128,192}};
    for (int i=0;i<5;i++) {
        UIColor *selected=[UIColor colorWithRed:colors[i][0]/255.0 green:colors[i][1]/255.0 blue:colors[i][2]/255.0 alpha:1];
        for (int mode=0;mode<=38;mode++) {
            uint64_t actual=eagle_island_background_color(mode,ID(selected),ID(tint),ID(black));
            require(actual==(mode==1?ID(selected):(mode==3?ID(tint):ID(black))),@"Only Glow background selection changes");
        }
        view.backgroundColor=(id)eagle_island_background_color(1,ID(selected),ID(tint),ID(black));
        colorPixels(view,colors[i][0],colors[i][1],colors[i][2]);
    }
    view.backgroundColor=UIColor.blackColor;
    require(eagle_install_signature_aura_texture(proc,ID(view.layer),false),@"Production poster installation succeeds");
    require(view.layer.contents != nil && [view.layer.contentsGravity isEqualToString:kCAGravityResizeAspectFill],@"Poster CGImage/gravity read back");
    checkEagleImage((CGImageRef)view.layer.contents);
    require([view.layer animationForKey:@"eagle.aura.signature.loop"]==nil,@"Staging poster has no animation");
    require(!eagle_verify_signature_aura_animation(proc,ID(view.layer)),@"Poster is not falsely called moving");
    NSData *poster=[imageData((CGImageRef)view.layer.contents) copy];
    require(eagle_install_signature_aura_texture(proc,ID(view.layer),true),@"Production attached animation installed and verified");
    CAKeyframeAnimation *animation=(id)[view.layer animationForKey:@"eagle.aura.signature.loop"];
    require([animation.keyPath isEqualToString:@"contents"] && animation.values.count==48,@"48-frame contents animation");
    require(fabs(animation.duration-1.6)<1e-9 && animation.repeatCount==999999 &&
        [animation.calculationMode isEqualToString:kCAAnimationDiscrete],@"Native timing/count/discrete sampling exact");
    NSMutableSet *unique=[NSMutableSet set];
    for (id value in animation.values) { checkEagleImage((CGImageRef)value); [unique addObject:imageData((CGImageRef)value)]; }
    require(unique.count==48,@"All decoded frames differ, not a repeated static picture");
    require(CGRectEqualToRect(view.frame,frame) && CGRectEqualToRect(view.bounds,bounds) &&
        CGAffineTransformEqualToTransform(view.transform,transform),@"134x44 geometry unchanged by native texture helpers");
    [CATransaction flush];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,80*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        require(eagle_verify_signature_aura_animation(proc,ID(view.layer)),@"Animation survives a rendering interval");
        CALayer *presentation=view.layer.presentationLayer;
        require(presentation.contents != nil,@"Live UIKit presentation has contents");
        require(![imageData((CGImageRef)presentation.contents) isEqualToData:poster],@"Presentation advances beyond the poster frame");
        [view.layer removeAllAnimations];
        for (int drop=1;drop<=2;drop++) {
            dropAnimation=drop;
            require(!eagle_install_signature_aura_texture(proc,ID(view.layer),true),@"Denied/silently dropped motion cannot report Apply success");
        }
        dropAnimation=0;
        proc.lastCallTimedOut=YES;
        require(!eagle_install_signature_aura_texture(proc,ID(view.layer),true),@"Timed-out animation rejected");
        require(!eagle_install_signature_aura_texture(proc,ID(view.layer),false),@"Timed-out poster rejected");
        proc.lastCallTimedOut=NO;proc.healthy=NO;
        require(!eagle_install_signature_aura_texture(proc,ID(view.layer),true),@"Unhealthy animation rejected");
        proc.healthy=YES;dropContents=YES;
        require(!eagle_install_signature_aura_texture(proc,ID(view.layer),false),@"Dropped contents setter rejected");
        dropContents=NO;
        missingAsset=@"EagleAuraSignature";
        require(!eagle_install_signature_aura_texture(proc,ID(view.layer),false),@"Missing poster rejected");
        missingAsset=@"EagleAuraSignature17";
        require(!eagle_install_signature_aura_texture(proc,ID(view.layer),true),@"Missing intermediate frame rejected");
        missingAsset=nil;
        UIView *still=[[[UIView alloc] initWithFrame:frame] autorelease];
        [self.window.rootViewController.view addSubview:still];
        reducedMotion=YES;
        require(eagle_install_signature_aura_texture(proc,ID(still.layer),true) &&
            eagle_verify_signature_aura_animation(proc,ID(still.layer)),@"Reduce Motion accepts a verified poster");
        require(still.layer.contents != nil && still.layer.animationKeys.count==0,@"Reduce Motion creates no looping animation");
        checkEagleImage((CGImageRef)still.layer.contents);
        reducedMotion=NO;
        [still removeFromSuperview];[view removeFromSuperview];
        require(view.superview==nil && still.superview==nil,@"Owned test layers removed without changing the window");
        [poster release];
        puts("PASS: exact production background/static/Eagle helpers; 5 opaque Glow colors and 45 body pixels; 48 unique grayscale frames, live presentation advances, 1.6s loop survives 80ms; Reduce Motion poster; dropped sends/contents, timeout, unhealthy and missing assets rejected; 134x44 preserved");
        fflush(stdout);exit(0);
    });
}
@end
int main(int argc,char **argv) { @autoreleasepool {return UIApplicationMain(argc,argv,nil,@"TestApp");} }
'''


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--simulator', required=True)
    args=parser.parse_args()
    verify_wiring()
    helpers='\n\n'.join(block(marker) for marker in (
        'static uint64_t eagle_island_background_color(',
        'static bool eagle_install_island_static_texture(',
        'static bool eagle_verify_signature_aura_animation(',
        'static bool eagle_install_signature_aura_texture(',
    ))
    resources=[]
    for index in range(48):
        name='EagleAuraSignature'+(f'{index:02d}' if index else '')
        folder=ASSETS/(name+'.imageset')
        info=json.loads((folder/'Contents.json').read_text())
        entries=[entry for entry in info['images'] if entry.get('filename')]
        assert len(entries)==1 and entries[0]['scale']=='3x', name
        resource=folder/entries[0]['filename']
        assert resource.is_file(), str(resource)
        resources.append(resource)
    with tempfile.TemporaryDirectory(prefix='eagle-filled-island-render-') as work:
        work=Path(work);app=work/'FilledIslandQA.app';app.mkdir()
        code=work/'Fixture.m';code.write_text(PREFIX+'\n'+helpers+'\n'+MAIN)
        for resource in resources: shutil.copyfile(resource,app/resource.name)
        (app/'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier':'local.eagle.filled-island-qa','CFBundleExecutable':'FilledIslandQA',
            'CFBundleName':'FilledIslandQA','CFBundlePackageType':'APPL','CFBundleVersion':'1',
            'CFBundleShortVersionString':'1','MinimumOSVersion':'16.0','UIDeviceFamily':[1],'UILaunchScreen':{},
        }))
        sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
        subprocess.run(['xcrun','clang','-target','arm64-apple-ios16.0-simulator','-isysroot',sdk,
                        '-fno-objc-arc','-fblocks',str(code),'-framework','UIKit','-framework','QuartzCore',
                        '-framework','Foundation','-framework','CoreGraphics','-lobjc','-o',str(app/'FilledIslandQA')],
                       check=True,timeout=60)
        subprocess.run(['codesign','--force','--sign','-',str(app)],check=True,capture_output=True)
        subprocess.run(['xcrun','simctl','install',args.simulator,str(app)],check=True,timeout=30)
        result=subprocess.run(['xcrun','simctl','launch','--console',args.simulator,'local.eagle.filled-island-qa'],
                              capture_output=True,text=True,timeout=50)
        if 'PASS: exact production background/static/Eagle helpers' not in result.stdout:
            raise RuntimeError(result.stdout+'\n'+result.stderr)
        print(result.stdout.strip())
    print('PASS: native/fallback full-fill wiring and texture/fill readback gates; local Simulator only, no Eagle engine or physical Apply')


if __name__=='__main__': main()
