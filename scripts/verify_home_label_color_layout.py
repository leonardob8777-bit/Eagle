#!/usr/bin/env python3
"""Exercise the real label-color renderer with a local, deliberately lazy UIKit label.

Page discovery/target collection are synthetic. The function and its image,
parameter-copy, geometry, attach/readback, cleanup and Restore helpers are real.
This models a UIKit lifecycle contract, not a physical iOS27 private hierarchy.
"""
from pathlib import Path
import argparse
import hashlib
import plistlib
import subprocess
import tempfile
import shutil

import verify_aura_dock_filled_styles as base

ROOT = Path(__file__).resolve().parents[1]


def function(source, marker, last=False):
    start = source.rindex(marker) if last else source.index(marker)
    opening = source.index("{", start)
    cursor, depth = opening + 1, 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


SUPPORT = r'''
enum {kEagleMainCallLimit=180,kEagleCriticalCallLimit=64};
static NSUInteger initialCalls;
static bool intentionalZero,unknownRenderer;
static SBIconListView *fixturePage;
static NSArray *fixtureIcons;
typedef struct {bool active;} EagleRuntimeOperationScope;
static EagleRuntimeOperationScope eagle_runtime_operation_enter(RemoteCall *proc){
    (void)proc;memset(&gEagleRuntimeCache,0,sizeof(gEagleRuntimeCache));normalCalls=initialCalls;criticalCalls=cleanupCalls=mutationCalls=0;cleanupActive=criticalActive=normalBudgetExhausted=false;[traces removeAllObjects];return(EagleRuntimeOperationScope){true};
}
static void eagle_runtime_operation_leave(EagleRuntimeOperationScope *scope){scope->active=false;}
static bool eagle_main_budget_take(RemoteCall *proc,const char *selector){(void)selector;return receipt(proc);}
static uint64_t eagle_safe_remote_msg(RemoteCall *proc,uint64_t object,const char *selector,uint64_t a,uint64_t b,uint64_t c,uint64_t d){return eagle_cached_safe_remote_msg(proc,object,selector,a,b,c,d);}
static uint64_t remote_getClass(RemoteCall *proc,const char *name){return eagle_cached_class(proc,name);}
static uint64_t localMalloc(RemoteCall *proc,uint64_t size){return ready(proc)?(uint64_t)malloc(size):0;}
static uint64_t localFree(RemoteCall *proc,uint64_t pointer){(void)proc;free((void *)pointer);return 0;}
#define EAGLE_FIXTURE_malloc localMalloc
#define EAGLE_FIXTURE_free localFree
typedef struct {uint64_t iconView,imageView;CGRect frame;} EagleHomeIconTarget;
static bool eagle_home_icon_engine_ready(void){return true;}
static uint64_t eagle_home_icon_current_list(RemoteCall *proc){(void)proc;return ID(fixturePage);}
static int eagle_home_icon_collect_targets(RemoteCall *proc,uint64_t list,EagleHomeIconTarget *out,int capacity){
    (void)proc;require(list==ID(fixturePage)&&fixtureIcons.count<=capacity,@"Synthetic page discovery is bounded");
    for(NSUInteger i=0;i<fixtureIcons.count;i++)out[i].iconView=ID(fixtureIcons[i]);return(int)fixtureIcons.count;
}
@interface LabelParameters:NSObject<NSCopying,NSMutableCopying>
@property(nonatomic,retain)UIColor *textColor;
@end
@implementation LabelParameters
-(id)copyWithZone:(NSZone *)zone{LabelParameters *copy=[[LabelParameters allocWithZone:zone]init];copy.textColor=self.textColor;return copy;}
-(id)mutableCopyWithZone:(NSZone *)zone{return[self copyWithZone:zone];}
-(void)dealloc{[_textColor release];[super dealloc];}
@end
@interface SBIconView:UIView
@property(nonatomic,retain)LabelParameters *nativeParameters;
@property(nonatomic)CGRect labelFrame;
@property(nonatomic)NSUInteger updateCount,layoutCount;
@end
@implementation SBIconView
-(instancetype)initWithFrame:(CGRect)frame{if((self=[super initWithFrame:frame])){self.nativeParameters=[[[LabelParameters alloc]init]autorelease];self.nativeParameters.textColor=UIColor.whiteColor;self.backgroundColor=UIColor.systemBlueColor;self.layer.cornerRadius=12;}return self;}
-(BOOL)respondsToSelector:(SEL)selector{if(unknownRenderer&&selector==@selector(labelImageWithParameters:))return NO;return[super respondsToSelector:selector];}
-(void)_updateLabel{self.updateCount++;self.labelFrame=CGRectZero;}
-(void)layoutSubviews{[super layoutSubviews];self.layoutCount++;self.labelFrame=intentionalZero?CGRectZero:CGRectMake(2,48,76,20);}
-(LabelParameters *)_labelImageParameters{return self.nativeParameters;}
-(CGRect)_frameForLabel{return self.labelFrame;}
-(UIImage *)labelImageWithParameters:(LabelParameters *)parameters{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(76,20),NO,1);
    [parameters.textColor setFill];UIRectFill(CGRectMake(0,0,76,20));
    [@"EAGLE QA" drawAtPoint:CGPointMake(4,2) withAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:12],NSForegroundColorAttributeName:UIColor.blackColor}];
    UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();return image;
}
-(void)dealloc{[_nativeParameters release];[super dealloc];}
@end
'''


MAIN = r'''
static UIWindow *fixtureWindow;
static NSUInteger overlays(void){NSUInteger count=0;for(UIView *view in fixturePage.subviews)if(view.tag==kEagleHomeLabelColorTag)count++;return count;}
static void nativeIntact(void){for(SBIconView *icon in fixtureIcons)require(!icon.hidden&&icon.alpha==1&&icon.nativeParameters.textColor==UIColor.whiteColor,@"Native icon visibility and original label parameters remain unchanged");}
static void scene(void){
    [fixturePage removeFromSuperview];fixturePage=[[[SBIconListView alloc]initWithFrame:CGRectMake(0,70,390,700)]autorelease];fixturePage.backgroundColor=[UIColor colorWithWhite:0.12 alpha:1];
    SBIconView *a=[[[SBIconView alloc]initWithFrame:CGRectMake(30,40,80,80)]autorelease];
    SBIconView *b=[[[SBIconView alloc]initWithFrame:CGRectMake(150,40,80,80)]autorelease];
    [fixturePage addSubview:a];[fixturePage addSubview:b];fixtureIcons=@[a,b];[fixtureWindow addSubview:fixturePage];
    [fixturePage layoutIfNeeded];for(SBIconView *icon in fixtureIcons){icon.labelFrame=CGRectZero;icon.layoutCount=0;icon.updateCount=0;}
    intentionalZero=unknownRenderer=failOverlayFrameRead=false;initialCalls=0;
}
static void capture(NSString *name){
    [CATransaction flush];UIGraphicsBeginImageContextWithOptions(fixtureWindow.bounds.size,NO,1);
    require([fixtureWindow drawViewHierarchyInRect:fixtureWindow.bounds afterScreenUpdates:YES],@"Real UIKit drawViewHierarchy captures the composed page");
    UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();
    NSString *directory=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    require([UIImagePNGRepresentation(image) writeToFile:[directory stringByAppendingPathComponent:name] atomically:YES],@"Fixture screenshot saved");
}
static void runTests(void){
    fixtureIOSMajor=27;traces=[NSMutableArray new];RemoteCall *proc=[[[RemoteCall alloc]init]autorelease];proc.healthy=proc.creatingExtraThread=YES;
    scene();capture(@"label-before.png");
    for(SBIconView *icon in fixtureIcons)require(CGRectIsEmpty(icon.labelFrame),@"The local label frame deliberately starts at zero");
    int result=eagle_set_home_label_color(proc,240,30,40,1);
#if EXPECT_BEFORE
    require(result==-6&&overlays()==0,@"Source without native layout batches rejects lazy zero geometry safely");nativeIntact();
    puts("PASS: baseline lazy-layout model rejects zero frame with no overlays; not a physical iOS27 reproduction");fflush(stdout);exit(0);
#else
    require(result==2&&overlays()==2,@"Real renderer creates one image-backed label per synthetic icon after native layout");
    for(SBIconView *icon in fixtureIcons)require(icon.layoutCount>0&&!CGRectIsEmpty(icon.labelFrame),@"setNeedsLayout/layoutIfNeeded runs the native lazy layout before geometry");
    for(UIView *view in fixturePage.subviews)if(view.tag==kEagleHomeLabelColorTag){UIImageView *image=(UIImageView *)view;require(image.image.CGImage&&CGImageGetWidth(image.image.CGImage)==76&&image.frame.size.height==20,@"Installed real UIImageViews retain renderer images and measured geometry");}
    nativeIntact();capture(@"label-enabled.png");NSUInteger firstCalls=normalCalls,firstCritical=criticalCalls;
    require(eagle_set_home_label_color(proc,240,30,40,1)==-9&&overlays()==2,@"Reapply rejects existing overlays without duplication");
    require(eagle_set_home_label_color(proc,0,0,0,0)==2&&overlays()==0,@"Real Restore removes the tagged page copies");nativeIntact();capture(@"label-restored.png");
    for(int failure=0;failure<5;failure++){
        scene();if(failure==0)intentionalZero=true;if(failure==1)fixturePage.bounds=CGRectZero;if(failure==2)unknownRenderer=true;if(failure==3)failOverlayFrameRead=true;if(failure==4)initialCalls=160;
        int rejected=eagle_set_home_label_color(proc,240,30,40,1);
        require(rejected<0&&overlays()==0,@"Zero geometry/bounds/unknown renderer/readback/budget failure cannot leave label copies installed");nativeIntact();
        if(failure==3)require(rejected==-10,@"Final frame readback failure removes attached candidates");
        if(failure==4)require(rejected==-13,@"Budget rejects before renderer mutation");
        require(normalCalls<=180&&criticalCalls<=64&&cleanupCalls<=64,@"Failure paths obey unchanged180/64/64 quotas");
        printf("LABEL reject=%d result=%d main=%lu critical=%lu cleanup=%lu\n",failure,rejected,(unsigned long)normalCalls,(unsigned long)criticalCalls,(unsigned long)cleanupCalls);
    }
    printf("PASS: real label renderer Apply2/reapply/Restore plus5 rejections; lazy UIKit layout; main=%lu critical=%lu; native parameters intact; no engine or physical iOS27 claim\n",(unsigned long)firstCalls,(unsigned long)firstCritical);fflush(stdout);exit(0);
#endif
}
@interface LabelTestApp:UIResponder<UIApplicationDelegate>@property(nonatomic,retain)UIWindow *window;@end
@implementation LabelTestApp
-(BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options{(void)app;(void)options;self.window=[[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds]autorelease];fixtureWindow=self.window;self.window.rootViewController=[[[UIViewController alloc]init]autorelease];[self.window makeKeyAndVisible];dispatch_async(dispatch_get_main_queue(),^{runTests();});return YES;}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,@"LabelTestApp");}}
'''


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--simulator',required=True)
    parser.add_argument('--output',type=Path,default=ROOT/'build/home-label-layout-146')
    parser.add_argument('--source',type=Path,default=ROOT/'EagleSources/kexploit/pe/rc.m')
    parser.add_argument('--expect-before',action='store_true')
    args=parser.parse_args();args.output.mkdir(parents=True,exist_ok=True)
    source=args.source.read_text()
    prefix=base.PREFIX.replace('#include <math.h>','#include <math.h>\n#include <time.h>\nstatic bool failOverlayFrameRead;')
    prefix=prefix.replace('@property(nonatomic) BOOL lastCallTimedOut;','@property(nonatomic) BOOL lastCallTimedOut;\n@property(nonatomic) BOOL creatingExtraThread;\n@property(nonatomic) int pid;\n-(BOOL)remoteRead:(uint64_t)address to:(void *)out size:(size_t)size;\n-(BOOL)remote_write:(uint64_t)address from:(const void *)data size:(size_t)size;')
    prefix=prefix.replace('@implementation RemoteCall\n@end','@implementation RemoteCall\n-(BOOL)remoteRead:(uint64_t)address to:(void *)out size:(size_t)size{memcpy(out,(void *)address,size);return YES;}\n-(BOOL)remote_write:(uint64_t)address from:(const void *)data size:(size_t)size{memcpy((void *)address,data,size);return YES;}\n@end')
    prefix=prefix.replace('if(!receipt(proc)||!object)return false;','if(!receipt(proc)||!object)return false;\n    if(failOverlayFrameRead && !strcmp(selector,"frame") && [(id)object isKindOfClass:UIImageView.class]){failOverlayFrameRead=false;return false;}')
    helpers=''
    start=source.index('typedef struct {\n    __unsafe_unretained RemoteCall *proc;\n    uint64_t object;')
    end=source.index('} EagleRemoteRetainScope;',start)+len('} EagleRemoteRetainScope;')
    helpers+=source[start:end]+'\n'+function(source,'static void eagle_remote_retain_scope_leave(')+'\n'
    for marker in ['static bool eagle_main_responds(', 'static uint64_t eagle_home_icon_custom_color(', 'static uint64_t eagle_home_icon_dictionary(', 'static bool eagle_home_icon_dictionary_set(']:
        helpers+=function(source,marker)+'\n'
    helpers+=function(source,'static bool eagle_home_icon_convert_rect(',last=True)+'\n'
    start=source.index('static const NSInteger kEagleHomeLabelColorTag')
    label=function(source,'int eagle_set_home_label_color(')
    helpers+=source[start:source.index('int eagle_set_home_label_color(',start)]+label+'\n'
    code=f'#define EXPECT_BEFORE {int(args.expect_before)}\n'+prefix+'\n'+SUPPORT+'\n'+helpers+'\n'+MAIN
    (args.output/'Fixture.m').write_text(code)
    (args.output/'source-sha256.txt').write_text(hashlib.sha256(source.encode()).hexdigest()+'\n')
    (args.output/'label-source.m').write_text(label)
    with tempfile.TemporaryDirectory(prefix='eagle-label-layout-') as directory:
        app=Path(directory)/'LabelQA.app';app.mkdir()
        (app/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'local.eagle.home-label-layout-146','CFBundleExecutable':'LabelQA','CFBundleName':'LabelQA','CFBundlePackageType':'APPL','CFBundleVersion':'1','CFBundleShortVersionString':'1','MinimumOSVersion':'16.0','UIDeviceFamily':[1],'UILaunchScreen':{}}))
        sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
        subprocess.run(['xcrun','clang','-target','arm64-apple-ios16.0-simulator','-isysroot',sdk,'-fno-objc-arc','-fblocks','-fobjc-exceptions','-fexceptions',str(args.output/'Fixture.m'),'-framework','UIKit','-framework','QuartzCore','-framework','Foundation','-framework','CoreGraphics','-lobjc','-o',str(app/'LabelQA')],check=True,timeout=60)
        subprocess.run(['codesign','--force','--sign','-',str(app)],capture_output=True,check=True)
        subprocess.run(['xcrun','simctl','install',args.simulator,str(app)],check=True,timeout=30)
        container=Path(subprocess.check_output(['xcrun','simctl','get_app_container',args.simulator,'local.eagle.home-label-layout-146','data'],text=True).strip())
        for image in (container/'Documents').glob('label-*.png'):image.unlink()
        for image in args.output.glob('label-*.png'):image.unlink()
        result=subprocess.run(['xcrun','simctl','launch','--console',args.simulator,'local.eagle.home-label-layout-146'],capture_output=True,text=True,timeout=50)
        print(result.stdout+result.stderr)
        if 'PASS:' not in result.stdout:raise SystemExit(1)
        for image in (container/'Documents').glob('label-*.png'):shutil.copy2(image,args.output/image.name)
        if not args.expect_before:
            original=(args.output/'label-before.png').read_bytes()
            assert (args.output/'label-enabled.png').read_bytes()!=original, 'The composed page must visibly change'
            assert (args.output/'label-restored.png').read_bytes()==original, 'Restore must recover the original composed page'
            print('PASS: composed-page PNG changes on Apply and exactly matches its original after Restore')


if __name__=='__main__':main()
