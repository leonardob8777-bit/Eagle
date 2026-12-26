#!/usr/bin/env python3
"""Exercise local white-orbit artwork and the existing UIImage/contents primitive."""
from pathlib import Path
import argparse
import plistlib
import re
import subprocess
import tempfile
# Reuse only local in-process test stubs; no historical vector header or main runs.
from verify_aura_filled_island_render import PREFIX, block

ROOT=Path(__file__).resolve().parents[1]
SOURCE=(ROOT/'EagleSources/kexploit/pe/rc.m').read_text()
FRAME=ROOT/'EagleSources/EagleAdapters/AuraStudio/EagleAuraSignatureFrames.m'
HEADER=FRAME.with_suffix('.h')


def verify_wiring():
    install=block(SOURCE,'static bool eagle_install_island_decoration(')
    assert 'EagleAuraNativeVector.h' not in SOURCE and 'eagle_install_signature_aura_vector(' not in SOURCE
    assert install.index('eagle_prepare_signature_contents(')<install.index('eagle_critical_scope_enter(')<install.index('oldAura =')
    assert 'mode == EagleIslandAuraSignature ? 1 :' in install
    assert 'mode == EagleIslandAuraSignature ? 0.0 :' in install
    assert '? eagle_install_signature_poster(proc, auraLayer, &signatureContents)' in install
    motion=block(install[install.index('    if (!geometryVerified)'):],'    if (mode == EagleIslandAuraSignature)')
    assert 'eagle_start_verified_signature_contents(' in motion and 'eagle_rollback_island_fallback_candidate(' in motion
    assert 'rollbackVerified ? -12 : -24' in motion and 'return false;' in motion
    assert 'eagle_signature_contents_leave' in install


prefix=PREFIX.replace('static BOOL reducedMotion = NO, dropWrite = NO;',
    'static const char *dropDecimalKey=NULL;\nstatic BOOL reducedMotion = NO, dropWrite = NO;')
prefix=prefix.replace('''    if(!ready(p)||!o)return false;
    [(id)o setValue:''','''    if(!ready(p)||!o)return false;
    if(dropDecimalKey && !strcmp(k,dropDecimalKey))return true;
    [(id)o setValue:''',1)
prefix=re.sub(r'static bool eagle_add_aura_rainbow\(.*?\n\}', '', prefix, count=1, flags=re.S)
prefix+=r'''
static bool eagle_add_aura_rainbow(RemoteCall *p,uint64_t l,bool b,size_t f) {
    (void)p;(void)l;(void)b;(void)f;require(NO,@"Eagle never executes Rainbow color animation");return false;
}
static uint64_t remote_getClass(RemoteCall *p,const char *s){return eagle_cached_class(p,s);}
static uint64_t remote_sel(RemoteCall *p,const char *s){return eagle_cached_sel(p,s);}
'''

MAIN=r'''
static void whitePixel(CGImageRef image,size_t x,size_t y) {
    CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(image));const UInt8 *p=CFDataGetBytePtr(data);
    size_t offset=y*CGImageGetBytesPerRow(image)+x*4;
    require(p[offset]==255 && p[offset+1]==255 && p[offset+2]==255 && p[offset+3]==255,@"Capsule body stays fully white");CFRelease(data);
}
static UIView *candidate(RemoteCall *proc,EagleSignatureContents *prepared) {
    UIView *view=[[[UIView alloc] initWithFrame:CGRectMake(40,100,134,44)] autorelease];uint64_t layer=0;
    require(eagle_style_island_fallback_view(proc,(uint64_t)view,(uint64_t)UIColor.whiteColor,
        prepared->shadowColor,view.frame,0,14,"0.85","2000",1,0,&layer,true),@"Exact Glow base with white body and black shadow");
    require(layer==(uint64_t)view.layer && view.layer.borderWidth==0 && view.layer.shadowRadius==14 &&
        fabs(view.layer.shadowOpacity-.85)<.0001 && CGColorEqualToColor(view.layer.shadowColor,UIColor.blackColor.CGColor),@"Fixed black-shadow contract");
    require(eagle_install_signature_poster(proc,layer,prepared),@"Poster CGImage readback verifies");return view;
}
@interface ContentsTestApp:UIResponder<UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation ContentsTestApp
- (BOOL)application:(UIApplication*)application didFinishLaunchingWithOptions:(NSDictionary*)options {
    (void)application;(void)options;self.window=[[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds] autorelease];
    self.window.rootViewController=[[[UIViewController alloc] init] autorelease];[self.window makeKeyAndVisible];
    dispatch_async(dispatch_get_main_queue(),^{[self run];});return YES;
}
- (void)run {
    fixtureCheckpoints=[NSMutableArray new];fixtureSetterCalls=[NSMutableArray new];
    RemoteCall *proc=[RemoteCall new];proc.healthy=YES;
    NSArray<UIImage *> *frames=EagleAuraSignatureFrames();require(frames.count==48 && ![frames isKindOfClass:NSMutableArray.class],@"Immutable exact48-frame cache");
    NSMutableSet *unique=[NSMutableSet set];size_t total=0;double minX=1e9,maxX=-1e9,minY=1e9,maxY=-1e9;
    for(UIImage *image in frames) {
        CGImageRef cg=image.CGImage;require(image.scale==3 && CGSizeEqualToSize(image.size,CGSizeMake(134,44)) && CGImageGetWidth(cg)==402 && CGImageGetHeight(cg)==132,@"Exact134x44@3 texture dimensions");
        total+=CGImageGetBytesPerRow(cg)*CGImageGetHeight(cg);[unique addObject:UIImagePNGRepresentation(image)];
        whitePixel(cg,201,66);whitePixel(cg,90,66);whitePixel(cg,312,66);
        CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(cg));const UInt8 *bytes=CFDataGetBytePtr(data);
        double sx=0,sy=0,n=0;
        for(size_t y=0;y<132;y++)for(size_t x=0;x<402;x++) {
            size_t k=y*CGImageGetBytesPerRow(cg)+x*4;
            if(bytes[k+3]>240 && bytes[k]<64 && bytes[k+1]<64 && bytes[k+2]<64){sx+=x;sy+=y;n++;}
        }
        require(n>100,@"A real black thread exists in every frame");double cx=sx/n,cy=sy/n;
        minX=fmin(minX,cx);maxX=fmax(maxX,cx);minY=fmin(minY,cy);maxY=fmax(maxY,cy);CFRelease(data);
    }
    require(total==10188288 && unique.count==48,@"Cache has48 distinct frames and10,188,288 decoded bytes");
    require(maxX-minX>180 && maxY-minY>70,@"Thread travels around both axes rather than pulsing in place");
    require(EagleAuraSignatureFrameAtPhase(0)==frames[0] && EagleAuraSignatureFrameAtPhase(1)==frames[0] &&
        EagleAuraSignatureFrameAtPhase(-1.0/48)==frames[47] && EagleAuraSignatureFrameAtPhase(NAN)==frames[0],@"Shared preview quantization and wrap");
    EagleSignatureContents prepared={.proc=proc};
    BOOL didPrepare=NO;@autoreleasepool {didPrepare=eagle_prepare_signature_contents(proc,&prepared);}
    require(didPrepare,@"Exact production UIImage transfer prepares48 frames before mutation");
    require(prepared.ready && prepared.values && prepared.first && prepared.animation && prepared.key,@"Prepared objects own the full transaction");
    UIView *view=candidate(proc,&prepared);CGRect original=view.frame;
    require(!eagle_start_verified_signature_contents(proc,(uint64_t)view,(uint64_t)view.layer,&prepared),@"Detached view cannot animate or report applied");
    [self.window.rootViewController.view addSubview:view];
    require(eagle_start_verified_signature_contents(proc,(uint64_t)view,(uint64_t)view.layer,&prepared),@"Attached48-frame contents animation verifies after interval");
    CAKeyframeAnimation *animation=(id)[view.layer animationForKey:@"eagle.aura.signature.contents"];
    require([animation.keyPath isEqualToString:@"contents"] && [animation.calculationMode isEqualToString:@"discrete"] &&
        animation.values.count==48 && animation.duration==2.4 && animation.repeatCount==999999,@"Exact contents animation contract");
    CGImageRef first=CGImageRetain((CGImageRef)prepared.first);eagle_signature_contents_leave(&prepared);
    require(paletteOwnersAlive==0,@"Temporary shadow owner is released after promotion");[CATransaction flush];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,200*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        CALayer *presentation=view.layer.presentationLayer;CGImageRef actual=(CGImageRef)presentation.contents;
        require(actual && actual!=first,@"Real contents presentation advances to another frame");whitePixel(actual,201,66);CGImageRelease(first);
        require(CGRectEqualToRect(view.frame,original) && view.layer.sublayers.count==0,@"No shape/mask/gradient layers or geometry mutation");
        for(const char **missing=(const char *[]){"setValues:","setCalculationMode:","duration",NULL};*missing;missing++) {
            EagleSignatureContents rejected={.proc=proc};
            if(!strcmp(*missing,"duration"))dropDecimalKey="duration";else dropSelector=*missing;
            BOOL preparedOK=NO;@autoreleasepool {preparedOK=eagle_prepare_signature_contents(proc,&rejected);}
            require(preparedOK,@"Silent-setter failure fixture reaches checked readback");
            dropSelector=NULL;dropDecimalKey=NULL;
            UIView *bad=candidate(proc,&rejected);[self.window.rootViewController.view addSubview:bad];
            require(!eagle_start_verified_signature_contents(proc,(uint64_t)bad,(uint64_t)bad.layer,&rejected),@"Missing values/mode/duration cannot report applied");
            [bad removeFromSuperview];eagle_signature_contents_leave(&rejected);require(view.superview!=nil,@"Failed candidate preserves predecessor");
        }
        EagleSignatureContents failed={.proc=proc};dropWrite=YES;
        BOOL failedOK=YES;@autoreleasepool {failedOK=eagle_prepare_signature_contents(proc,&failed);}
        require(!failedOK,@"Image transfer failure rejects before current appearance is touched");dropWrite=NO;eagle_signature_contents_leave(&failed);
        EagleSignatureContents still={.proc=proc};reducedMotion=YES;BOOL staticOK=NO;
        @autoreleasepool {staticOK=eagle_prepare_signature_contents(proc,&still);}
        require(staticOK,@"Reduce Motion prepares poster only");
        UIView *staticView=candidate(proc,&still);[self.window.rootViewController.view addSubview:staticView];
        require(eagle_start_verified_signature_contents(proc,(uint64_t)staticView,(uint64_t)staticView.layer,&still) &&
            staticView.layer.animationKeys.count==0 && still.animation==0,@"Reduce Motion uses one verified static frame");
        eagle_signature_contents_leave(&still);reducedMotion=NO;[staticView removeFromSuperview];[view removeFromSuperview];
        require(paletteOwnersAlive==0,@"All healthy exit paths release temporary palette ownership");
        puts("PASS: exact local48-frame white/black orbit;10,188,288-byte immutable cache;moving pixel centroid;UIImage/contents production helpers;poster+48values/discrete/duration readback;actual presentation advance;Reduce Motion;silent setter and transfer failure rejection;temporary owner cleanup;fixed134x44 and no vector/path/archive target");
        fflush(stdout);exit(0);
    });
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,@"ContentsTestApp");}}
'''


def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--simulator',required=True);args=parser.parse_args();verify_wiring()
    begin=SOURCE.index('typedef struct {\n    __unsafe_unretained RemoteCall *proc;\n    uint64_t values;');end=SOURCE.index('} EagleSignatureContents;',begin)+len('} EagleSignatureContents;')
    enum=SOURCE.index('enum {\n    EagleIslandAuraGlacier');enum_end=SOURCE.index('};',enum)+2
    helpers=SOURCE[enum:enum_end]+'\n'+SOURCE[begin:end]+'\n'+'\n'.join(block(SOURCE,name) for name in (
        'static uint64_t eagle_build_remote_image(', 'static bool eagle_island_uses_photo_texture(',
        'static bool eagle_remote_objects_equal(', 'static bool eagle_signature_base_setter_ready(',
        'static bool eagle_style_island_fallback_view(', 'static void eagle_signature_contents_leave(',
        'static bool eagle_prepare_signature_contents(', 'static bool eagle_install_signature_poster(',
        'static bool eagle_verify_signature_contents(', 'static bool eagle_start_verified_signature_contents(',
    ))
    with tempfile.TemporaryDirectory(prefix='eagle-signature-contents-') as directory:
        work=Path(directory);app=work/'SignatureContentsQA.app';app.mkdir();code=work/'Fixture.m'
        code.write_text(prefix+'\n#import "'+str(HEADER)+'"\n'+helpers+'\n'+MAIN)
        (app/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'local.eagle.signature-contents-qa','CFBundleExecutable':'SignatureContentsQA',
            'CFBundleName':'SignatureContentsQA','CFBundlePackageType':'APPL','CFBundleVersion':'1','CFBundleShortVersionString':'1',
            'MinimumOSVersion':'16.0','UIDeviceFamily':[1],'UILaunchScreen':{}}))
        sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
        subprocess.run(['xcrun','clang','-target','arm64-apple-ios16.0-simulator','-isysroot',sdk,'-fno-objc-arc','-fblocks',str(code),str(FRAME),
            '-framework','UIKit','-framework','QuartzCore','-framework','Foundation','-framework','CoreGraphics','-lobjc','-o',str(app/'SignatureContentsQA')],check=True,timeout=60)
        subprocess.run(['codesign','--force','--sign','-',str(app)],check=True,capture_output=True)
        subprocess.run(['xcrun','simctl','install',args.simulator,str(app)],check=True,timeout=30)
        result=subprocess.run(['xcrun','simctl','launch','--console',args.simulator,'local.eagle.signature-contents-qa'],capture_output=True,text=True,timeout=60)
        if 'PASS: exact local48-frame white/black orbit' not in result.stdout:raise RuntimeError(result.stdout+'\n'+result.stderr)
        print(result.stdout.strip())
    print('PASS: production before-critical preparation and mandatory verified rollback wiring;local UIKit only')


if __name__=='__main__':main()
