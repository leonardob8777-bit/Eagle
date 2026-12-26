#!/usr/bin/env python3
"""Exercise the direct Battery renderer in local UIKit; no Eagle access engine."""
from pathlib import Path
import argparse, plistlib, subprocess, tempfile
ROOT=Path(__file__).resolve().parents[1]
HEADER=ROOT/'EagleSources/views/new/EagleBatteryDirectRenderer.h'
SOURCE=(ROOT/'EagleSources/kexploit/pe/rc.m').read_text()
def block(marker):
    start=SOURCE.index(marker); opening=SOURCE.index('{',start); cursor=opening+1; depth=1
    while depth:
        depth+=(SOURCE[cursor]=='{')-(SOURCE[cursor]=='}');cursor+=1
    return SOURCE[start:cursor]
PREFIX=r'''
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <stdbool.h>
#include <stdint.h>
#include <math.h>
#include <stdio.h>
#include <unistd.h>
@interface RemoteCall:NSObject
@property(nonatomic) BOOL healthy,lastCallTimedOut,creatingExtraThread;
@end
@implementation RemoteCall
@end
static struct {RemoteCall *proc;bool cleanupBudgetExceeded;} gEagleRuntimeCache;
static bool cleanupActive=false,dropSetter=false,failRestore=false,missingCI=false;
static const char *dropName=NULL;
static NSUInteger normalCalls=0,cleanupCalls=0,maxNormal=0,maxCleanup=0,writeCount=0;
static CGFloat shadowPercent=100;
static NSMutableArray<UIView *> *candidates;
static void require(bool b,NSString *m){if(!b){NSLog(@"FAIL: %@",m);exit(1);}}
static uint64_t ID(id x){return (uint64_t)x;}
static bool receipt(RemoteCall *p){
    bool b=p&&p.healthy&&!p.lastCallTimedOut&&(cleanupActive?cleanupCalls<64:normalCalls<180);
    if(b){if(cleanupActive)cleanupCalls++;else normalCalls++;}
    else if(cleanupActive)gEagleRuntimeCache.cleanupBudgetExceeded=true;
    return b;
}
static uint64_t invoke(uint64_t object,const char *name,uint64_t a,uint64_t b,uint64_t c,uint64_t d){
    return ((uint64_t(*)(id,SEL,uint64_t,uint64_t,uint64_t,uint64_t))objc_msgSend)((id)object,sel_registerName(name),a,b,c,d);
}
static uint64_t eagle_cached_sel(RemoteCall *p,const char *s){(void)p;return (uint64_t)sel_registerName(s);}
static uint64_t eagle_cached_class(RemoteCall *p,const char *s){(void)p;return missingCI&&!strcmp(s,"CIColor")?0:(uint64_t)objc_getClass(s);}
static uint64_t eagle_cached_NSString(RemoteCall *p,const char *s){(void)p;return ID([NSString stringWithUTF8String:s]);}
static bool eagle_cached_remote_responds(RemoteCall *p,uint64_t o,const char *s){return p.healthy&&o&&[(id)o respondsToSelector:sel_registerName(s)];}
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d){
    return eagle_cached_remote_responds(p,o,s)?invoke(o,s,a,b,c,d):0;
}
static uint64_t eagle_main_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d){return receipt(p)&&o?invoke(o,s,a,b,c,d):0;}
static bool eagle_main_send(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d){
    if(!receipt(p)||!o)return false;writeCount++;
    if(dropSetter&&dropName&&!strcmp(dropName,s)){dropSetter=false;return true;}
    if(failRestore&&cleanupActive&&dropName&&!strcmp(dropName,s))return true;
    invoke(o,s,a,b,c,d);return p.healthy&&!p.lastCallTimedOut;
}
static uint64_t eagle_main_read(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d,bool *read){
    bool okay=receipt(p)&&o;if(read)*read=okay;return okay?invoke(o,s,a,b,c,d):0;
}
static bool eagle_main_get_struct(RemoteCall *p,uint64_t o,const char *s,void *out,size_t size){
    if(!receipt(p)||!o)return false;NSMethodSignature *m=[(id)o methodSignatureForSelector:sel_registerName(s)];
    if(!m||m.methodReturnLength!=size)return false;
    NSInvocation *i=[NSInvocation invocationWithMethodSignature:m];i.target=(id)o;i.selector=sel_registerName(s);[i invoke];[i getReturnValue:out];return true;
}
static bool eagle_main_set_struct(RemoteCall *p,uint64_t o,const char *s,const void *value,size_t size){
    if(!receipt(p)||!o)return false;NSMethodSignature *m=[(id)o methodSignatureForSelector:sel_registerName(s)];
    if(!m||m.numberOfArguments!=3)return false;NSUInteger n=0;NSGetSizeAndAlignment([m getArgumentTypeAtIndex:2],&n,NULL);if(n!=size)return false;
    NSInvocation *i=[NSInvocation invocationWithMethodSignature:m];i.target=(id)o;i.selector=sel_registerName(s);[i setArgument:(void*)value atIndex:2];[i invoke];return true;
}
static bool eagle_main_set_size(RemoteCall *p,uint64_t o,const char *s,CGSize v){return eagle_main_set_struct(p,o,s,&v,sizeof(v));}
static uint64_t eagle_remote_decimal(RemoteCall *p,const char *s){(void)p;return ID([NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:s]]);}
static void local_objc_release(RemoteCall *p,uint64_t o){if(p.healthy&&o)[(id)o release];}
#define RemoteArbCall(p,fn,...) local_##fn(p,__VA_ARGS__)
static void eagle_battery_associate(RemoteCall *p,uint64_t v,const char *key,uint64_t value){(void)p;objc_setAssociatedObject((id)v,(const void*)sel_registerName(key),(id)value,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
static uint64_t eagle_battery_original_value(RemoteCall *p,uint64_t v,const char *key){(void)p;return ID(objc_getAssociatedObject((id)v,(const void*)sel_registerName(key)));}
static void eagle_battery_trace(const char *stage,const char *format,...){(void)stage;(void)format;}
static void eagle_aura_trace(const char *stage,const char *format,...){(void)stage;(void)format;}
static void eagle_cleanup_scope_begin(RemoteCall *p){(void)p;cleanupActive=true;}
static void eagle_cleanup_scope_end(RemoteCall *p){(void)p;cleanupActive=false;}
typedef struct{RemoteCall *proc;} EagleRuntimeOperationScope;
static EagleRuntimeOperationScope eagle_runtime_operation_enter(RemoteCall *p){normalCalls=0;cleanupCalls=0;writeCount=0;gEagleRuntimeCache.proc=p;gEagleRuntimeCache.cleanupBudgetExceeded=false;return(EagleRuntimeOperationScope){p};}
static void eagle_runtime_operation_leave(EagleRuntimeOperationScope *s){(void)s;maxNormal=MAX(maxNormal,normalCalls);maxCleanup=MAX(maxCleanup,cleanupCalls);}
static NSInteger rc_runtime_ios_major_version(void){return 18;}
static CGFloat eagle_aura_shadow_opacity(int surface,CGFloat base){require(surface==2,@"Battery owns intensity surface2");return base*shadowPercent/100;}
typedef struct{int wrapperCount;} EagleBatteryDiscovery;
static int eagle_collect_battery_views(RemoteCall *p,uint64_t *views,int cap,EagleBatteryDiscovery *d){(void)p;(void)d;int n=MIN((int)candidates.count,cap);for(int i=0;i<n;i++)views[i]=ID(candidates[i]);return n;}
'''
MAIN=r'''
@interface BatteryMock:UIView
@property(nonatomic,retain) UIColor *fillColor,*bodyColor,*pinColor,*boltColor,*textColor;
@property(nonatomic) BOOL showsPercentage,offerText,offerShows,repaint,clearTextWhenHidden,ignoreTextSetter,alwaysClearText;
@property(nonatomic) NSInteger realPercentage;
@end
@implementation BatteryMock
- (instancetype)initWithFrame:(CGRect)r{if((self=[super initWithFrame:r])){self.fillColor=UIColor.systemGreenColor;self.bodyColor=UIColor.whiteColor;self.pinColor=UIColor.whiteColor;self.boltColor=UIColor.whiteColor;self.textColor=UIColor.whiteColor;self.tintColor=UIColor.systemGreenColor;self.offerText=YES;self.offerShows=YES;self.realPercentage=67;self.layer.shadowOpacity=.22;self.layer.shadowRadius=2.5;self.layer.shadowOffset=CGSizeMake(1,2);self.layer.shadowColor=UIColor.redColor.CGColor;}return self;}
- (BOOL)respondsToSelector:(SEL)s{const char *n=sel_getName(s);if(!self.offerText&&(!strcmp(n,"textColor")||!strcmp(n,"setTextColor:")||!strcmp(n,"percentageColor")||!strcmp(n,"setPercentageColor:")))return NO;if(!self.offerShows&&(!strcmp(n,"showsPercentage")||!strcmp(n,"setShowsPercentage:")))return NO;return[super respondsToSelector:s];}
- (UIColor*)_batteryFillColor{return self.fillColor;}
- (UIColor*)_batteryUnfilledColor{return self.bodyColor;}
- (UIColor*)_batteryTextColor{if(self.alwaysClearText||(self.clearTextWhenHidden&&!self.showsPercentage))return UIColor.clearColor;return self.offerText&&!self.ignoreTextSetter?self.textColor:UIColor.whiteColor;}
- (void)_updateFillColor{if(self.repaint)self.fillColor=UIColor.systemGreenColor;}
- (void)_updatePercentage{}
@end
@interface BatteryTestApp:UIResponder<UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation BatteryTestApp
- (BOOL)application:(UIApplication*)a didFinishLaunchingWithOptions:(NSDictionary*)o{(void)a;(void)o;self.window=[[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds]autorelease];self.window.rootViewController=[[[UIViewController alloc]init]autorelease];[self.window makeKeyAndVisible];dispatch_async(dispatch_get_main_queue(),^{[self run];});return YES;}
- (BatteryMock*)fresh{for(UIView *v in candidates)[v removeFromSuperview];BatteryMock *v=[[[BatteryMock alloc]initWithFrame:CGRectMake(250,100,34,17)]autorelease];[self.window.rootViewController.view addSubview:v];candidates=[NSMutableArray arrayWithObject:v];return v;}
- (void)run{
    RemoteCall *p=[RemoteCall new];p.healthy=YES;p.creatingExtraThread=YES;candidates=[NSMutableArray array];
    Class realClass=NSClassFromString(@"_UIBatteryView");
    if(realClass&&[realClass isSubclassOfClass:UIView.class]){
        @try {
            UIView *real=[[[realClass alloc]initWithFrame:CGRectMake(250,60,34,17)]autorelease];
            [self.window.rootViewController.view addSubview:real];
            BOOL fill=eagle_battery_direct_pair(p,ID(real),"fillColor","setFillColor:");
            BOOL body=eagle_battery_direct_pair(p,ID(real),"bodyColor","setBodyColor:");
            BOOL shows=eagle_battery_direct_pair(p,ID(real),"showsPercentage","setShowsPercentage:");
            BOOL text=eagle_battery_direct_pair(p,ID(real),"textColor","setTextColor:")||eagle_battery_direct_pair(p,ID(real),"percentageColor","setPercentageColor:");
            EagleBatteryDirectState original={0};
            BOOL captured=eagle_battery_direct_capture(p,ID(real),&original);
            uint64_t owner=captured?eagle_battery_direct_encode(p,original):0;
            BOOL fillModel=NO,fillDrawn=NO,bodyModel=NO,bodyDrawn=NO,restored=NO;
            if(owner&&fill){
                uint64_t chosen=ID(UIColor.systemPurpleColor),actual=0;
                eagle_main_send(p,ID(real),"setFillColor:",chosen,0,0,0);
                if(body)eagle_main_send(p,ID(real),"setBodyColor:",chosen,0,0,0);
                eagle_battery_direct_refresh(p,ID(real));
                fillModel=eagle_battery_direct_object(p,ID(real),"fillColor",&actual)&&eagle_battery_direct_equal(p,actual,chosen);
                fillDrawn=eagle_cached_remote_responds(p,ID(real),"_batteryFillColor")&&eagle_battery_direct_object(p,ID(real),"_batteryFillColor",&actual)&&eagle_battery_direct_equal(p,actual,chosen);
                bodyModel=body&&eagle_battery_direct_object(p,ID(real),"bodyColor",&actual)&&eagle_battery_direct_equal(p,actual,chosen);
                bodyDrawn=eagle_cached_remote_responds(p,ID(real),"_batteryUnfilledColor")&&eagle_battery_direct_object(p,ID(real),"_batteryUnfilledColor",&actual)&&eagle_battery_direct_equal(p,actual,chosen);
                restored=eagle_battery_direct_restore_state(p,original);
            }
            printf("OPTIONAL UIKit probe: OS=%s class=_UIBatteryView fillPair=%d bodyPair=%d showsPair=%d textPair=%d captured=%d fillModel=%d fillDrawn=%d bodyModel=%d bodyDrawn=%d restored=%d;local getters only,noOS admission change\n",UIDevice.currentDevice.systemVersion.UTF8String,fill,body,shows,text,captured,fillModel,fillDrawn,bodyModel,bodyDrawn,restored);
            if(owner)local_objc_release(p,owner);[real removeFromSuperview];
        }@catch(NSException *exception){printf("OPTIONAL UIKit probe: existing class rejected local init/properties (%s);no product admission change\n",exception.name.UTF8String);}
    }else puts("OPTIONAL UIKit probe: _UIBatteryView is not already available;no framework/class was added");
    BatteryMock *v=[self fresh];Class originalClass=v.class;
    require(eagle_set_battery_aura_direct(p,10,132,255,2)==1,@"Full uses real setters and readback");
    require([v.fillColor isEqual:UIColor.systemBlueColor]&&[v.bodyColor isEqual:UIColor.systemBlueColor],@"Full has chosen system palette");
    require(v.class==originalClass&&v.realPercentage==67,@"No class replacement or percentage write");
    UIColor *applied=v.fillColor;dropSetter=true;dropName="setPinColor:";
    require(eagle_set_battery_aura_direct(p,255,59,48,3)==-10,@"Dropped setter rejects the next style");
    require([v.fillColor isEqual:applied]&&v.class==originalClass,@"Rejected replacement restores the previous verified profile");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==1,@"Restore verifies original getters after refresh");
    require([v.fillColor isEqual:UIColor.systemGreenColor]&&[v.bodyColor isEqual:UIColor.whiteColor]&&v.layer.shadowOpacity==.22f&&v.layer.shadowRadius==2.5&&CGSizeEqualToSize(v.layer.shadowOffset,CGSizeMake(1,2)),@"Real original drawing and shadow are restored");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==0,@"Restore without a direct snapshot never claims a restored view");
    v=[self fresh];shadowPercent=0;
    require(eagle_set_battery_aura_direct(p,255,59,48,3)==1&&v.layer.shadowOpacity==0,@"Neon zero intensity is a real zero");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==1&&v.layer.shadowOpacity==.22f,@"Restore keeps the original shadow rather than the slider default");shadowPercent=100;
    v=[self fresh];
    require(eagle_set_battery_aura_direct(p,10,132,255,4)==1,@"Numbers-only with writable text color verifies");
    require(v.showsPercentage&&[v.fillColor isEqual:UIColor.clearColor]&&[v.bodyColor isEqual:UIColor.clearColor]&&[v.pinColor isEqual:UIColor.clearColor]&&[v.boltColor isEqual:UIColor.clearColor]&&[v.textColor isEqual:UIColor.systemBlueColor]&&v.realPercentage==67,@"Only real percentage remains, with no shape and no fake value");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==1&&!v.showsPercentage&&[v.textColor isEqual:UIColor.whiteColor],@"Numbers-only percentage preference and text restore exactly");
    v=[self fresh];v.offerText=NO;
    require(eagle_set_battery_aura_direct(p,10,132,255,4)==(1|EagleBatteryDirectNativeText),@"Native percentage color is accepted without manufacturing a setter");
    require(v.realPercentage==67&&[v _batteryTextColor]==UIColor.whiteColor,@"Native text remains real and opaque");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==1,@"Native-text style restores");
    for(int style=1;style<=4;style++)for(int level=0;level<=100;level+=50){
        v=[self fresh];shadowPercent=level;
        require(eagle_set_battery_aura_direct(p,10,132,255,style)==1,@"Every offered battery style has an applied shadow slider");
        require(fabs(v.layer.shadowOpacity-.95*level/100)<.00001,@"Battery shadow follows exact0/50/100 intensity");
        require(v.layer.shadowRadius==(style==3?6:3),@"Neon differs by spread while other styles retain a focused shadow");
        require(v.realPercentage==67,@"Intensity never changes the live percentage");
        require(eagle_set_battery_aura_direct(p,0,0,0,0)==1&&v.layer.shadowOpacity==.22f,@"Every intensity restores the original shadow");
    }shadowPercent=100;
    v=[self fresh];v.clearTextWhenHidden=YES;
    require(eagle_set_battery_aura_direct(p,10,132,255,4)==1&&v.showsPercentage,@"Percentage hidden initially is checked only after enabling the real preference");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==1&&!v.showsPercentage,@"Hidden initial percentage preference restores");
    v=[self fresh];v.ignoreTextSetter=YES;
    require(eagle_set_battery_aura_direct(p,10,132,255,4)==(1|EagleBatteryDirectNativeText)&&[v.textColor isEqual:UIColor.whiteColor],@"An ineffective text setter falls back to native ink without a false color claim");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==1,@"Fallback restores the real text property");
    v=[self fresh];v.alwaysClearText=YES;
    require(eagle_set_battery_aura_direct(p,10,132,255,4)==-10&&!v.showsPercentage&&[v.fillColor isEqual:UIColor.systemGreenColor],@"A percentage that remains transparent is rejected and rolled back");
    v=[self fresh];v.offerShows=NO;
    require(eagle_set_battery_aura_direct(p,10,132,255,4)==-12&&writeCount==0,@"Missing real percentage preference rejects before mutation");
    require(!eagle_battery_original_value(p,ID(v),kEagleBatteryDirectSnapshot),@"Unsupported surface has no invented saved profile");
    v=[self fresh];missingCI=true;
    require(eagle_set_battery_aura_direct(p,10,132,255,4)==-12&&writeCount==0,@"Unavailable text-opacity reader rejects Numbers before mutation");missingCI=false;
    v=[self fresh];v.repaint=YES;
    require(eagle_set_battery_aura_direct(p,10,132,255,1)==-10&&[v.fillColor isEqual:UIColor.systemGreenColor],@"UIKit repaint rejects rather than reporting a fake success");
    require(!eagle_battery_original_value(p,ID(v),kEagleBatteryDirectSnapshot),@"Verified rollback clears a failed first snapshot");
    v=[self fresh];require(eagle_set_battery_aura_direct(p,10,132,255,2)==1,@"Precondition for uncertain restore");
    failRestore=YES;dropName="setFillColor:";
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==-24,@"Unverified Restore cannot claim success");failRestore=NO;
    require(eagle_battery_original_value(p,ID(v),kEagleBatteryDirectSnapshot)!=0,@"Failed Restore retains original snapshot");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==1,@"Next healthy Restore can complete");
    v=[self fresh];
    require(eagle_set_battery_aura_direct(p,10,132,255,2)==1,@"First direct snapshot");
    BatteryMock *other=[[[BatteryMock alloc]initWithFrame:CGRectMake(250,130,34,17)]autorelease];other.realPercentage=84;
    [self.window.rootViewController.view addSubview:other];candidates=[NSMutableArray arrayWithObjects:other,v,nil];
    require(eagle_set_battery_aura_direct(p,255,59,48,2)==1,@"Second drawable is a separate direct profile");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==(1|EagleBatteryDirectMoreSaved),@"Bounded Restore reports remaining snapshots instead of global success");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==1,@"Next Restore completes the other direct snapshot");
    require([v.fillColor isEqual:UIColor.systemGreenColor]&&[other.fillColor isEqual:UIColor.systemGreenColor]&&v.realPercentage==67&&other.realPercentage==84,@"Both original drawings and real percentage values survive separate Restore");
    require(eagle_set_battery_aura_direct(p,0,0,0,0)==0,@"No stale snapshot remains");
    printf("UI budget normal maximum=%lu/180 cleanup maximum=%lu/64\n",(unsigned long)maxNormal,(unsigned long)maxCleanup);
    puts("PASS: direct Battery real getters/setters;Full/Neon/Numbers;native text fallback;percentage value unchanged;no class changes;shadow0;exact profile Restore;repaint/dropped setter/unsupported capability/uncertain Restore rejection;local UIKit only");fflush(stdout);exit(0);
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,@"BatteryTestApp");}}
'''
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--simulator',required=True);args=parser.parse_args()
    header=HEADER.read_text()
    assert all(s not in header for s in ['object_setClass','class_addMethod','ensure_instance_subclass','setValue:forKey:','valueForKey:','setChargePercent','setChargeLevel'])
    assert 'eagle_set_battery_aura_direct' in header and 'eagle_battery_direct_state_matches' in header
    assert 'eagle_battery_direct_text_visible' in header and 'eagle_battery_direct_ready' in header
    with tempfile.TemporaryDirectory(prefix='eagle-battery-direct-') as directory:
        work=Path(directory);app=work/'BatteryDirectQA.app';app.mkdir();code=work/'Fixture.m'
        code.write_text(PREFIX+'\n'+block('static uint64_t eagle_dock_palette_color(')+'\n#include "'+str(HEADER)+'"\n'+MAIN)
        (app/'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'local.eagle.battery-direct-qa','CFBundleExecutable':'BatteryDirectQA','CFBundleName':'BatteryDirectQA','CFBundlePackageType':'APPL','CFBundleVersion':'1','CFBundleShortVersionString':'1','MinimumOSVersion':'16.0','UIDeviceFamily':[1],'UILaunchScreen':{}}))
        sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
        subprocess.run(['xcrun','clang','-target','arm64-apple-ios16.0-simulator','-isysroot',sdk,'-fno-objc-arc','-fblocks',str(code),'-framework','UIKit','-framework','QuartzCore','-framework','CoreImage','-framework','Foundation','-framework','CoreGraphics','-lobjc','-o',str(app/'BatteryDirectQA')],check=True,timeout=60)
        subprocess.run(['xattr','-cr',str(app)],check=True)
        subprocess.run(['codesign','--force','--sign','-',str(app)],check=True,capture_output=True)
        subprocess.run(['xcrun','simctl','install',args.simulator,str(app)],check=True,timeout=30)
        r=subprocess.run(['xcrun','simctl','launch','--console',args.simulator,'local.eagle.battery-direct-qa'],capture_output=True,text=True,timeout=50)
        if 'PASS: direct Battery real getters/setters' not in r.stdout:raise RuntimeError(r.stdout+'\n'+r.stderr)
        print(r.stdout.strip())
if __name__=='__main__':main()
