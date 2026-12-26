#!/usr/bin/env python3
"""Exercise the production Dock renderer against local UIKit, without an access engine."""
from pathlib import Path
import argparse
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/kexploit/pe/rc.m").read_text()
HEADER = ROOT / "EagleSources/views/new/EagleDockAuraGeometry.h"


def function(marker):
    start = SOURCE.index(marker)
    opening = SOURCE.index("{", start)
    cursor, depth = opening + 1, 1
    while depth:
        depth += (SOURCE[cursor] == "{") - (SOURCE[cursor] == "}")
        cursor += 1
    return SOURCE[start:cursor]


PREFIX = r'''
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <math.h>
@interface RemoteCall:NSObject
@property(nonatomic) BOOL healthy;
@property(nonatomic) BOOL lastCallTimedOut;
@end
@implementation RemoteCall
@end
static struct {
    __unsafe_unretained RemoteCall *proc;
    bool lastMainDispatchSucceeded,lastMainReturnReadSucceeded,budgetExceeded,cleanupBudgetExceeded;
} gEagleRuntimeCache;
static bool reducedMotion=false,dropAnimation=false,throwAnimation=false,dropValues=false,dropDuration=false;
static bool dropPromotion=false,dropRemoval=false,dropOldRemoval=false,exhaustOnFailure=false,normalBudgetExhausted=false,cleanupActive=false;
static bool sawPredecessorDuringAnimation=false;
static UIView *oldDuringAnimation;
static NSUInteger normalCalls=0,cleanupCalls=0,scalarCalls=0,maxNormal=0,maxCleanup=0,mutationCalls=0;
static NSMutableArray<NSString *> *traces;
static void require(BOOL okay,NSString *message) {
    if(!okay){NSLog(@"FAIL: %@",message);fflush(stdout);exit(1);}
}
static uint64_t ID(id value){return (uint64_t)value;}
static bool ready(RemoteCall *proc) {return proc && proc.healthy && !proc.lastCallTimedOut;}
static void eagle_aura_trace(const char *stage,const char *format,...) {
    va_list args;va_start(args,format);
    NSString *detail=[[[NSString alloc] initWithFormat:[NSString stringWithUTF8String:format] arguments:args] autorelease];
    va_end(args);[traces addObject:[NSString stringWithFormat:@"%s %@",stage,detail]];
}
static bool hasTrace(NSString *text) {for(NSString *line in traces)if([line containsString:text])return true;return false;}
static uint64_t eagle_cached_sel(RemoteCall *proc,const char *selector) {(void)proc;return (uint64_t)sel_registerName(selector);}
#define remote_sel eagle_cached_sel
static uint64_t eagle_cached_class(RemoteCall *proc,const char *name) {(void)proc;return (uint64_t)objc_getClass(name);}
static uint64_t eagle_cached_NSString(RemoteCall *proc,const char *text) {(void)proc;return ID([NSString stringWithUTF8String:text]);}
static bool receipt(RemoteCall *proc) {
    gEagleRuntimeCache.proc=proc;
    bool allowed=ready(proc) && (!normalBudgetExhausted || cleanupActive) &&
        (cleanupActive ? cleanupCalls<64 : normalCalls<180);
    gEagleRuntimeCache.lastMainDispatchSucceeded=allowed;
    gEagleRuntimeCache.lastMainReturnReadSucceeded=allowed;
    if(!allowed&&cleanupActive)gEagleRuntimeCache.cleanupBudgetExceeded=true;
    if(allowed){if(cleanupActive)cleanupCalls++;else normalCalls++;}
    return allowed;
}
static uint64_t localMessage(RemoteCall *proc,uint64_t object,const char *selector,
    uint64_t a,uint64_t b,uint64_t c,uint64_t d,bool main) {
    if((main ? !receipt(proc) : !ready(proc))||!object)return 0;
    if(!main)scalarCalls++;
    if(!strncmp(selector,"set",3)||!strcmp(selector,"removeFromSuperview")||
        !strcmp(selector,"addSubview:")||!strcmp(selector,"bringSubviewToFront:")||
        !strcmp(selector,"sendSubviewToBack:")||!strcmp(selector,"insertSubview:aboveSubview:"))mutationCalls++;
    if(dropValues && !strcmp(selector,"setValues:"))return 0;
    if(dropDuration && !strcmp(selector,"setValue:forKey:") && [(id)b isEqual:@"duration"])return 0;
    if(!strcmp(selector,"addAnimation:forKey:")) {
        if(oldDuringAnimation && oldDuringAnimation.superview)sawPredecessorDuringAnimation=true;
        if(throwAnimation){throwAnimation=false;@throw [NSException exceptionWithName:@"FixtureAnimation" reason:@"once" userInfo:nil];}
        if(dropAnimation)return 0;
    }
    if(!strcmp(selector,"removeFromSuperview") && dropRemoval) return 0;
    return ((uint64_t(*)(id,SEL,uint64_t,uint64_t,uint64_t,uint64_t))objc_msgSend)
        ((id)object,sel_registerName(selector),a,b,c,d);
}
static uint64_t eagle_main_msg(RemoteCall *proc,uint64_t object,const char *selector,
    uint64_t a,uint64_t b,uint64_t c,uint64_t d){return localMessage(proc,object,selector,a,b,c,d,true);}
static bool eagle_main_send(RemoteCall *proc,uint64_t object,const char *selector,
    uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    if(!ready(proc)||(!cleanupActive&&normalBudgetExhausted))return false;
    if(dropPromotion && !strcmp(selector,"setTag:") && a==0xEA725) {
        dropPromotion=false;if(exhaustOnFailure){normalBudgetExhausted=true;gEagleRuntimeCache.budgetExceeded=true;}return false;
    }
    if(dropOldRemoval && !strcmp(selector,"removeFromSuperview") && [(id)object tag]==0xEA729){dropOldRemoval=false;return false;}
    eagle_main_msg(proc,object,selector,a,b,c,d);return ready(proc);
}
static uint64_t eagle_main_read(RemoteCall *proc,uint64_t object,const char *selector,
    uint64_t a,uint64_t b,uint64_t c,uint64_t d,bool *readOut) {
    uint64_t result=eagle_main_msg(proc,object,selector,a,b,c,d);
    if(readOut)*readOut=gEagleRuntimeCache.lastMainDispatchSucceeded&&gEagleRuntimeCache.lastMainReturnReadSucceeded;
    return result;
}
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *proc,uint64_t object,const char *selector,
    uint64_t a,uint64_t b,uint64_t c,uint64_t d){return localMessage(proc,object,selector,a,b,c,d,false);}
static uint64_t remote_msg(RemoteCall *proc,uint64_t object,uint64_t selector,
    uint64_t a,uint64_t b,uint64_t c,uint64_t d){return localMessage(proc,object,sel_getName((SEL)selector),a,b,c,d,false);}
static bool eagle_main_get_struct(RemoteCall *proc,uint64_t object,const char *selector,void *out,size_t length) {
    if(!receipt(proc)||!object)return false;
    NSMethodSignature *signature=[(id)object methodSignatureForSelector:sel_registerName(selector)];
    if(!signature||signature.methodReturnLength!=length)return false;
    NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];
    invocation.target=(id)object;invocation.selector=sel_registerName(selector);[invocation invoke];[invocation getReturnValue:out];return true;
}
static bool eagle_main_set_rect(RemoteCall *proc,uint64_t object,const char *selector,CGRect rect) {
    if(!receipt(proc))return false;((void(*)(id,SEL,CGRect))objc_msgSend)((id)object,sel_registerName(selector),rect);return true;
}
static bool eagle_main_set_size(RemoteCall *proc,uint64_t object,const char *selector,CGSize size) {
    if(!receipt(proc))return false;((void(*)(id,SEL,CGSize))objc_msgSend)((id)object,sel_registerName(selector),size);return true;
}
static uint64_t eagle_remote_decimal(RemoteCall *proc,const char *text) {(void)proc;return ID([NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:text]]);}
static bool eagle_cached_remote_responds(RemoteCall *proc,uint64_t object,const char *selector){return ready(proc)&&[(id)object respondsToSelector:sel_registerName(selector)];}
static void localRelease(RemoteCall *proc,uint64_t object) {if(ready(proc))[(id)object release];}
#define RemoteArbCall(proc,fn,object) localRelease(proc,object)
static void eagle_cleanup_scope_begin(RemoteCall *proc){(void)proc;cleanupActive=true;}
static void eagle_cleanup_scope_end(RemoteCall *proc){(void)proc;cleanupActive=false;}
static bool rc_runtime_is_ios16(void){return false;}
static bool gEagleIOS16IslandRendererActive=false,gEagleIOS16DockRendererActive=false;
static bool eagle_island_main_invocation(void){return false;}
static uint64_t eagle_remote_rgba(RemoteCall *proc,int r,int g,int b,CGFloat a) {require(NO,@"New Dock styles never use the float RGBA constructor");return 0;}
static bool fixtureReduceMotion(void){return reducedMotion;}
#define UIAccessibilityIsReduceMotionEnabled fixtureReduceMotion
enum {EagleIslandAuraGlacier=5,EagleIslandAuraEmber=6,EagleIslandAuraAurora=7,EagleIslandAuraSignature=37,
    EagleDockAuraSolidGlow=38,EagleDockAuraSolidRainbow=39,EagleDockGalleryBubblegum=15,EagleDockGalleryRemote=35};
static const NSInteger kEagleDockAuraTag=0xEA725,kEagleDockAuraGlowTag=0xEA726,
    kEagleDockAuraStagingTag=0xEA727,kEagleDockAuraGlowStagingTag=0xEA728,
    kEagleDockAuraRollbackTag=0xEA729,kEagleDockAuraGlowRollbackTag=0xEA72A;
typedef struct {CGRect logicalBounds;bool displayZoomed;} EagleDisplayGeometry;
static EagleDisplayGeometry eagle_display_geometry(void){return (EagleDisplayGeometry){CGRectMake(0,0,393,852),false};}
static bool eagle_aura_uses_iphone14_pro_geometry(void){return false;}
static bool eagle_remote_dock_is_bubblegum(void){return false;}
static bool eagle_is_dock_gallery_mode(int mode){(void)mode;return false;}
static int gEagleDockGalleryIntensity=72;
#define EAGLE_DOCK_GLOW_PADDING 56
static CGPoint fixturePosition;
static CGRect eagle_gallery_position_rect(CGRect frame,int surface){(void)surface;return CGRectOffset(frame,fixturePosition.x,fixturePosition.y);}
static UIImage *eagle_dock_gallery_glow_image(int r,int g,int b,double width,double height){return nil;}
static uint64_t eagle_build_remote_image(RemoteCall *proc,NSData *data,const char *name){return 0;}
static bool eagle_install_dock_gallery_texture(RemoteCall *proc,uint64_t layer,int mode){return false;}
static void eagle_add_island_pulse(RemoteCall *proc,uint64_t layer){}
static bool eagle_verify_island_pulse(RemoteCall *proc,uint64_t layer){return true;}
@interface FixtureDock:UIView
@property(nonatomic,retain) UIView *backgroundView;
@end
@implementation FixtureDock
- (void)dealloc {[_backgroundView release];[super dealloc];}
@end
'''


MAIN = r'''
static BOOL install(RemoteCall *proc,UIView *host,UIColor *color,int mode,bool *rainbow,int *result) {
    normalCalls=0;cleanupCalls=0;scalarCalls=0;mutationCalls=0;
    gEagleRuntimeCache.budgetExceeded=false;gEagleRuntimeCache.cleanupBudgetExceeded=false;
    @try{return eagle_aura_install_dock(proc,ID(host),ID(color),ID(color),mode,rainbow,255,59,48,result);}
    @finally {
        maxNormal=MAX(maxNormal,normalCalls);maxCleanup=MAX(maxCleanup,cleanupCalls);
        require(normalCalls<=180&&cleanupCalls<=64,@"The entire installer respects the existing 180/64 UI budgets");
    }
}
static void oldPair(UIView *host,UIView **outline,UIView **glow) {
    *glow=[[[UIView alloc] initWithFrame:CGRectMake(10,8,373,80)] autorelease];
    (*glow).tag=kEagleDockAuraGlowTag;(*glow).layer.zPosition=-1;[host addSubview:*glow];
    *outline=[[[UIView alloc] initWithFrame:CGRectMake(15,1,363,94)] autorelease];
    (*outline).tag=kEagleDockAuraTag;(*outline).layer.zPosition=2200;
    (*outline).backgroundColor=UIColor.clearColor;[host addSubview:*outline];
}
static void clearOwned(UIView *host) {
    for(UIView *view in [[host.subviews copy] autorelease])if(view.tag>=0xEA725&&view.tag<=0xEA72A)[view removeFromSuperview];
}
static void checkOld(UIView *host,NSArray *order,UIView *oldOutline,UIView *oldGlow) {
    require([host.subviews isEqualToArray:order],@"Rejected full style preserves every previous subview in order");
    require(oldOutline.superview==host&&oldGlow.superview==host&&oldOutline.tag==kEagleDockAuraTag&&oldGlow.tag==kEagleDockAuraGlowTag,@"Previous tags and parents preserved");
    require(oldOutline.layer.zPosition==2200&&oldGlow.layer.zPosition==-1,@"Previous Glow/Gallery zPositions remain byte-identical");
}
static void recovery(RemoteCall *proc,UIView *host,UIView *material,FixtureDock *owner,UIView *icons,UIColor *color) {
    const NSInteger tags[]={0xEA725,0xEA726,0xEA727,0xEA728,0xEA729,0xEA72A};
    bool rainbow=true;int result=0;CGRect stockFrame=material.frame;
    clearOwned(host);UIView *oldOutline=nil,*oldGlow=nil;oldPair(host,&oldOutline,&oldGlow);
    for(NSUInteger index=2;index<6;index++) {
        UIView *interrupted=[[[UIView alloc] initWithFrame:CGRectMake(15,-3,363,102)] autorelease];
        interrupted.tag=tags[index];[host addSubview:interrupted];
    }
    NSArray *before=[[host.subviews copy] autorelease];
    for(int mode=38;mode<=39;mode++) {
        require(!install(proc,host,color,mode,&rainbow,&result)&&result==-21&&mutationCalls==0,
            @"Interrupted staging/promotion rejects the next Full Apply without mutation and permits Restore");
        checkOld(host,before,oldOutline,oldGlow);
    }
    require(hasTrace(@"reason=restore-required"),@"Readable interrupted state asks for Restore");
    normalBudgetExhausted=true;
    require(install(proc,host,color,0,&rainbow,&result)&&result==0,@"Restore cleans final, staging and rollback tags using reserved UI calls");
    normalBudgetExhausted=false;
    require([host.subviews isEqualToArray:@[icons]],@"Restore removes only Eagle overlays and leaves icons in place");
    for(NSUInteger index=0;index<6;index++)require([host viewWithTag:tags[index]]==nil,@"All six tags are absent after interrupted-session Restore");
    for(NSUInteger index=0;index<16;index++) {
        UIView *duplicate=[[[UIView alloc] initWithFrame:CGRectMake(15,-3,363,102)] autorelease];
        duplicate.tag=tags[index%6];[host addSubview:duplicate];
    }
    host.layer.borderWidth=3;host.layer.shadowOpacity=1;host.layer.shadowRadius=26;
    require(install(proc,host,color,0,&rainbow,&result)&&result==0&&cleanupCalls==63,
        @"Sixteen duplicated owned views across all tags restore within exactly63/64 cleanup UI calls");
    require(host.layer.borderWidth==0&&host.layer.shadowOpacity==0&&host.layer.shadowRadius==0,
        @"Legacy Dock layer reset remains verified");
    for(NSUInteger index=0;index<6;index++)require([host viewWithTag:tags[index]]==nil,@"Duplicate Restore verifies every tag absent");
    require([host.subviews isEqualToArray:@[icons]],@"Duplicate Restore preserves the stock icon hierarchy");
    for(NSUInteger index=0;index<17;index++) {
        UIView *duplicate=[[[UIView alloc] initWithFrame:CGRectZero] autorelease];duplicate.tag=tags[0];[host addSubview:duplicate];
    }
    require(!install(proc,host,color,0,&rainbow,&result)&&result==-24&&[host viewWithTag:tags[0]]!=nil,
        @"More than sixteen total views cannot report verified Restore");
    require(install(proc,host,color,0,&rainbow,&result)&&result==0,@"A later Restore can finish the remaining owned view");
    UIView *partial=[[[UIView alloc] initWithFrame:CGRectMake(15,-3,363,102)] autorelease];partial.tag=tags[0];[host addSubview:partial];
    before=[[host.subviews copy] autorelease];
    require(!install(proc,host,color,38,&rainbow,&result)&&result==-21&&mutationCalls==0&&[host.subviews isEqualToArray:before],
        @"A partial stable pair requires Restore without changing the previous view");
    require(install(proc,host,color,0,&rainbow,&result)&&result==0,@"Restore accepts a partial stable pair");
    require(CGRectEqualToRect(material.frame,stockFrame)&&material.layer.cornerRadius==40&&
        [material.layer.cornerCurve isEqual:kCACornerCurveContinuous]&&!material.hidden&&
        [owner.subviews isEqualToArray:@[material,host]]&&[host.subviews isEqualToArray:@[icons]],
        @"Recovery never mutates, hides or removes the stock Dock material and icons");
}
@interface DockTestApp:UIResponder<UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation DockTestApp
- (BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)options {
    self.window=[[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds] autorelease];
    self.window.rootViewController=[[[UIViewController alloc] init] autorelease];
    [self.window makeKeyAndVisible];dispatch_async(dispatch_get_main_queue(),^{[self run];});return YES;
}
- (void)run {
    traces=[NSMutableArray new];RemoteCall *proc=[RemoteCall new];proc.healthy=YES;
    FixtureDock *owner=[[[FixtureDock alloc] initWithFrame:CGRectMake(0,600,393,130)] autorelease];
    [self.window.rootViewController.view addSubview:owner];
    UIView *material=[[[UIView alloc] initWithFrame:CGRectMake(15,1,363,102.333333)] autorelease];
    material.layer.cornerRadius=40;material.layer.cornerCurve=kCACornerCurveContinuous;
    owner.backgroundView=material;[owner addSubview:material];
    UIView *host=[[[UIView alloc] initWithFrame:CGRectMake(0,4,393,100)] autorelease];[owner addSubview:host];
    UIView *icons=[[[UIView alloc] initWithFrame:host.bounds] autorelease];[host addSubview:icons];
    EagleAuraDockMaterial measured=eagle_aura_dock_material(proc,ID(host));
    require(measured.verified&&CGRectEqualToRect(measured.geometry.frame,CGRectMake(15,-3,363,102.333333))&&measured.geometry.cornerRadius==40,@"Stock material is measured through direct parent and translated exactly");
    host.clipsToBounds=YES;
    require(!eagle_aura_dock_material(proc,ID(host)).verified,@"A clipping icon list cannot claim the full material and halo");host.clipsToBounds=NO;
    host.layer.mask=[CALayer layer];require(!eagle_aura_dock_material(proc,ID(host)).verified,@"An arbitrary host mask cannot be verified");host.layer.mask=nil;
    EagleDockAuraGeometry geometry;
    require(eagle_dock_aura_geometry_resolve(CGRectMake(20,8,1200,110),45,CGPointZero,CGSizeMake(1366,1024),&geometry),@"Measured iPad Dock width is admitted");
    require(eagle_dock_aura_geometry_resolve(CGRectMake(15,1,822,102),40,CGPointZero,CGSizeMake(852,393),&geometry),@"Measured landscape Dock width is admitted");
    require(!eagle_dock_aura_geometry_resolve(CGRectMake(0,0,NAN,100),40,CGPointZero,CGSizeMake(393,852),&geometry),@"Nonfinite geometry rejected");
    CGPoint translation=CGPointZero;
    require(!eagle_dock_aura_owner_translation(host.frame,host.bounds,CGAffineTransformMakeScale(.9,.9),&translation),@"Unproven transformed parent conversion rejected");
    bool rainbow=true;int result=0;UIColor *color=UIColor.systemPinkColor;
    UIView *oldOutline=nil,*oldGlow=nil;oldPair(host,&oldOutline,&oldGlow);
    NSArray *before=[[host.subviews copy] autorelease];
    host.clipsToBounds=YES;
    require(!install(proc,host,color,38,&rainbow,&result)&&result==-20,@"Missing visible exact material fails before mutation");
    checkOld(host,before,oldOutline,oldGlow);host.clipsToBounds=NO;
    oldDuringAnimation=oldOutline;dropAnimation=true;sawPredecessorDuringAnimation=false;
    require(!install(proc,host,color,39,&rainbow,&result)&&result==-21,@"Missing mandatory Rainbow motion rejects with verified rollback");dropAnimation=false;
    require(sawPredecessorDuringAnimation,@"Previous style stays attached during candidate animation setup");checkOld(host,before,oldOutline,oldGlow);
    dropValues=true;
    require(!install(proc,host,color,39,&rainbow,&result)&&result==-21,@"Dropped values setter cannot report Rainbow success");dropValues=false;checkOld(host,before,oldOutline,oldGlow);
    dropDuration=true;
    require(!install(proc,host,color,39,&rainbow,&result)&&result==-21,@"Dropped duration setter cannot report Rainbow success");dropDuration=false;checkOld(host,before,oldOutline,oldGlow);
    dropPromotion=true;
    require(!install(proc,host,color,38,&rainbow,&result)&&result==-21,@"Dropped promotion restores previous tags in place");
    checkOld(host,before,oldOutline,oldGlow);
    dropPromotion=true;exhaustOnFailure=true;
    require(!install(proc,host,color,38,&rainbow,&result)&&result==-21,@"Reserved cleanup restores tags even after normal UI budget exhaustion");
    exhaustOnFailure=false;normalBudgetExhausted=false;checkOld(host,before,oldOutline,oldGlow);
    throwAnimation=true;BOOL threw=NO;
    @try {install(proc,host,color,39,&rainbow,&result);}
    @catch(NSException *error){threw=YES;}
    require(threw,@"Injected ordinary animation exception reaches caller");checkOld(host,before,oldOutline,oldGlow);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(2,2),NO,1);
    [UIColor.purpleColor setFill];UIRectFill(CGRectMake(0,0,2,2));UIImage *art=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();
    oldOutline.layer.contents=(id)art.CGImage;oldOutline.layer.cornerRadius=40;
    dropAnimation=true;
    require(!install(proc,host,color,39,&rainbow,&result)&&result==-21,@"Failed full Rainbow preserves a previous Gallery-style image too");dropAnimation=false;
    checkOld(host,before,oldOutline,oldGlow);
    require(oldOutline.layer.contents==(id)art.CGImage&&oldOutline.layer.cornerRadius==40,@"Previous Gallery texture and mask geometry remain identical");
    dropOldRemoval=true;
    require(!install(proc,host,color,38,&rainbow,&result)&&result==-24,@"Uncertain predecessor detach propagates quarantine instead of verified rollback");
    require(hasTrace(@"verified=0 detachedPrevious=1"),@"Diagnostic identifies uncertain predecessor appearance");
    clearOwned(host);oldPair(host,&oldOutline,&oldGlow);
    oldDuringAnimation=nil;
    fixturePosition=CGPointMake(1.5,-.5);
    require(install(proc,host,color,38,&rainbow,&result)&&result==1,@"Opaque full Glow commits after verification");
    UIView *filled=[host viewWithTag:kEagleDockAuraTag];
    require(CGRectEqualToRect(filled.frame,CGRectMake(16.5,-3.5,363,102.333333))&&filled.layer.cornerRadius==40&&[filled.layer.cornerCurve isEqual:kCACornerCurveContinuous],@"Full style has exact translated footprint, position offset, corner and curve");
    require([filled.backgroundColor isEqual:color]&&filled.alpha==1&&filled.layer.borderWidth==0,@"Full Glow owns an opaque unbroken body");
    require([host.subviews indexOfObject:filled]<[host.subviews indexOfObject:icons],@"Filled body remains behind app icons");
    require(oldOutline.superview==nil&&oldGlow.superview==nil,@"Previous pair is detached only after verified promotion");
    clearOwned(host);fixturePosition=CGPointZero;reducedMotion=true;
    UIColor *first=UIColor.systemRedColor;
    require(install(proc,host,first,39,&rainbow,&result),@"Reduce Motion admits the explicit canonical still");
    filled=[host viewWithTag:kEagleDockAuraTag];require(filled.layer.animationKeys.count==0&&[filled.backgroundColor isEqual:first],@"Reduce Motion is static and canonical");
    clearOwned(host);reducedMotion=false;
    require(install(proc,host,first,39,&rainbow,&result)&&rainbow,@"Full Rainbow requires and verifies all existing palette animations");
    filled=[host viewWithTag:kEagleDockAuraTag];UIView *glow=[host viewWithTag:kEagleDockAuraGlowTag];
    require(filled.layer.animationKeys.count==3&&glow.layer.animationKeys.count==2,@"Full body, rim and shadow use five mandatory shared keyframe animations");
    CAKeyframeAnimation *animation=(id)[filled.layer animationForKey:@"eagle.aura.rainbow.background"];
    require(animation.duration==4.8&&animation.values.count==9&&[animation.calculationMode isEqual:kCAAnimationLinear],@"Dock reuses exact Rainbow timing and palette transport");
    NSArray *expected=@[UIColor.systemRedColor,UIColor.systemOrangeColor,UIColor.systemYellowColor,UIColor.systemGreenColor,UIColor.systemCyanColor,UIColor.systemBlueColor,UIColor.systemPurpleColor,UIColor.systemRedColor,UIColor.systemRedColor];
    for(NSUInteger index=0;index<9;index++)require(CGColorEqualToColor((CGColorRef)animation.values[index],((UIColor*)expected[index]).CGColor),@"Every frame uses the production named Dock color route");
    for(id value in animation.values){CGFloat alpha=CGColorGetAlpha((CGColorRef)value);require(alpha==1,@"Every Rainbow background keyframe is opaque");}
    require(!material.hidden&&material.layer.cornerRadius==40&&host.clipsToBounds==NO&&host.layer.mask==nil,@"Stock material and clipping are untouched");
    require(maxNormal>0&&maxCleanup>0,@"Normal rendering and reserved rollback paths exercised");
    [CATransaction flush];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        CALayer *presentation=filled.layer.presentationLayer;
        require(presentation&&presentation.backgroundColor&&!CGColorEqualToColor(presentation.backgroundColor,first.CGColor),@"Real presentation background changes after a render interval");
        require(CGColorGetAlpha(presentation.backgroundColor)==1,@"Animated presentation stays opaque");
        recovery(proc,host,material,owner,icons,first);
        printf("UI budget: installer normal maximum=%lu/180 cleanup maximum=%lu/64;scalar calls are counted separately\n",(unsigned long)maxNormal,(unsigned long)maxCleanup);
        puts("PASS: production Dock full Glow/Rainbow;live material translation/corner/curve;opaque fills;named-color palette;mandatory motion/presentation change;Reduce Motion;clipping rejection;iPad/landscape;offset;old Glow/Gallery order+z preserved on failed setters/animation/promotion/exception;interrupted staging/promotion Restore;16 duplicate views across6tags;partial-pair Apply rejects without mutation;stock material/icons intact;local UIKit only");
        fflush(stdout);exit(0);
    });
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,@"DockTestApp");}}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", required=True)
    args = parser.parse_args()
    dock = function("static bool eagle_aura_install_dock(")
    assert "if (solidFill && !material.verified)" in dock
    assert "eagle_aura_solid_dock_capture(&transaction)" in dock
    assert "eagle_aura_solid_dock_promote(&transaction)" in dock
    wrapper = function("int eagle_set_aura_studio(")
    assert "red, green, blue, &dockApplyResult" in wrapper
    assert "!eagle_aura_is_solid_dock_mode(effectiveMode) && proc.healthy" in wrapper
    start = SOURCE.index("typedef struct {\n    EagleDockAuraGeometry geometry;")
    end = SOURCE.index("// Dock-only copy of the pre-Display-Zoom overlay path.", start)
    helpers = SOURCE[start:end]
    code = PREFIX + "\n" + HEADER.read_text() + "\n"
    code += function("static bool eagle_aura_is_solid_dock_mode(") + "\n"
    for marker in ("static bool eagle_remote_objects_equal(",
                   "static bool eagle_set_remote_decimal_value(",
                   "static uint64_t eagle_dock_palette_color(",
                   "static uint64_t eagle_aura_palette_values(",
                   "static bool eagle_add_aura_palette(",
                   "static bool eagle_add_aura_rainbow(",
                   "static bool eagle_verify_aura_rainbow(",
                   "static void eagle_remove_island_pulse(",
                   "static void eagle_remove_aura_rainbow(",
                   "static bool eagle_dock_set_decimal(",
                   "static bool eagle_aura_remove_dock_overlay(",
                   "static uint64_t eagle_aura_reset_working_dock_layer(",
                   "static bool eagle_aura_dock_read_owned_tag(",
                   "static bool eagle_aura_restore_all_dock_overlays(",
                   "static bool eagle_aura_solid_dock_has_clean_tags("):
        code += function(marker) + "\n"
    code += function("eagle_aura_restore_previous_dock_pair(")
    code = code.replace("eagle_aura_restore_previous_dock_pair(RemoteCall", "static bool eagle_aura_restore_previous_dock_pair(RemoteCall", 1)
    code += "\n" + helpers
    code += function("static bool eagle_aura_install_working_dock_overlay(") + "\n" + dock + "\n" + MAIN
    with tempfile.TemporaryDirectory(prefix="eagle-dock-filled-") as directory:
        work = Path(directory)
        app = work / "DockFilledQA.app"
        app.mkdir()
        source = work / "Fixture.m"
        source.write_text(code)
        (app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "local.eagle.dock-filled-qa", "CFBundleExecutable": "DockFilledQA",
            "CFBundleName": "DockFilledQA", "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
            "CFBundleShortVersionString": "1", "MinimumOSVersion": "16.0", "UIDeviceFamily": [1],
            "UILaunchScreen": {},
        }))
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        subprocess.run(["xcrun", "clang", "-target", "arm64-apple-ios16.0-simulator", "-isysroot", sdk,
                        "-fno-objc-arc", "-fblocks", "-fobjc-exceptions", "-fexceptions", str(source),
                        "-framework", "UIKit", "-framework", "QuartzCore", "-framework", "Foundation",
                        "-framework", "CoreGraphics", "-lobjc", "-o", str(app / "DockFilledQA")], check=True, timeout=60)
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)
        subprocess.run(["xcrun", "simctl", "install", args.simulator, str(app)], check=True, timeout=30)
        result = subprocess.run(["xcrun", "simctl", "launch", "--console", args.simulator,
                                 "local.eagle.dock-filled-qa"], capture_output=True, text=True, timeout=50)
        if "PASS: production Dock full Glow/Rainbow" not in result.stdout:
            raise RuntimeError(result.stdout + "\n" + result.stderr)
        print(result.stdout.strip())


if __name__ == "__main__":
    main()
