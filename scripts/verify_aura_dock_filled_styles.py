#!/usr/bin/env python3
"""Exercise the production Dock renderer against local UIKit, without an access engine."""
from pathlib import Path
import argparse
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "EagleSources/kexploit/pe/rc.m").read_text()
HEADER = ROOT / "EagleSources/views/new/EagleDockAuraGeometry.h"
EXTRA_BUNDLE_FILES: dict[str, Path] = {}


def function(marker):
    start = SOURCE.index(marker)
    # Ownership helpers also have early forward declarations. Extract the
    # actual definition, preserving the same source body used by the app.
    while SOURCE.find(";", start, SOURCE.index("{", start)) >= 0:
        start = SOURCE.index(marker, start + len(marker))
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
@property(nonatomic) BOOL trojanMemIsStackFallback;
@end
@implementation RemoteCall
@end
static struct {
    __unsafe_unretained RemoteCall *proc;
    uint16_t mainCallCount,criticalCallCount;
    bool lastMainDispatchSucceeded,lastMainReturnReadSucceeded,budgetExceeded,cleanupBudgetExceeded,criticalBudgetExceeded;
} gEagleRuntimeCache;
static bool reducedMotion=false,dropAnimation=false,throwAnimation=false,dropValues=false,dropDuration=false,dropContents=false,dropImage=false;
static bool dropPromotion=false,dropRemoval=false,dropOldRemoval=false,exhaustOnFailure=false,normalBudgetExhausted=false,cleanupActive=false;
static NSInteger oldRemovalFailureTag=0xEA729;
static bool sawPredecessorDuringAnimation=false;
static UIView *oldDuringAnimation;
static NSUInteger normalCalls=0,cleanupCalls=0,scalarCalls=0,maxNormal=0,maxCleanup=0,mutationCalls=0;
static NSUInteger stringBuffersAllocated=0,stringBuffersFreed=0;
static NSInteger fixtureIOSMajor=18;
static NSInteger rc_runtime_ios_major_version(void){return fixtureIOSMajor;}
static bool criticalActive=false;
static NSUInteger criticalCalls=0,mainViewCreates=0,mainRectWrites=0,directRectWrites=0;
typedef struct { bool previous,active; } EagleRuntimeCriticalScope;
static EagleRuntimeCriticalScope eagle_critical_scope_enter(RemoteCall *proc) {
    (void)proc;EagleRuntimeCriticalScope scope={criticalActive,true};criticalActive=true;return scope;
}
static void eagle_critical_scope_leave(EagleRuntimeCriticalScope *scope){if(scope->active)criticalActive=scope->previous;}
static NSMutableArray<NSString *> *traces;
static void require(BOOL okay,NSString *message) {
    if(!okay){NSLog(@"FAIL: %@",message);fflush(stdout);exit(1);}
}
static uint64_t ID(id value){return (uint64_t)value;}
static bool ready(RemoteCall *proc) {return proc && proc.healthy && !proc.lastCallTimedOut;}
static bool eagle_read_object_class_name(RemoteCall *proc,uint64_t object,char *out,size_t capacity) {
    if(!ready(proc)||!object||!out||!capacity)return false;
    snprintf(out,capacity,"%s",class_getName(object_getClass((id)object)));return true;
}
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
    bool allowed=ready(proc) && (!normalBudgetExhausted || cleanupActive || criticalActive) &&
        (cleanupActive ? cleanupCalls<64 : criticalActive ? criticalCalls<64 : normalCalls<180);
    gEagleRuntimeCache.lastMainDispatchSucceeded=allowed;
    gEagleRuntimeCache.lastMainReturnReadSucceeded=allowed;
    if(cleanupActive&&cleanupCalls>=64)gEagleRuntimeCache.cleanupBudgetExceeded=true;
    if(!cleanupActive&&criticalActive&&criticalCalls>=64)gEagleRuntimeCache.criticalBudgetExceeded=true;
    if(!cleanupActive&&!criticalActive&&(normalBudgetExhausted||normalCalls>=180)&&!allowed)
        gEagleRuntimeCache.budgetExceeded=true;
    if(allowed){if(cleanupActive)cleanupCalls++;else if(criticalActive)criticalCalls++;else normalCalls++;}
    gEagleRuntimeCache.mainCallCount=(uint16_t)normalCalls;
    gEagleRuntimeCache.criticalCallCount=(uint16_t)criticalCalls;
    return allowed;
}
static uint64_t localMessage(RemoteCall *proc,uint64_t object,const char *selector,
    uint64_t a,uint64_t b,uint64_t c,uint64_t d,bool main) {
    if((main ? !receipt(proc) : !ready(proc))||!object)return 0;
    if(!main)scalarCalls++;
    if(!strncmp(selector,"set",3)||!strcmp(selector,"removeFromSuperview")||
        !strcmp(selector,"addSubview:")||!strcmp(selector,"bringSubviewToFront:")||
        !strcmp(selector,"sendSubviewToBack:")||!strcmp(selector,"insertSubview:aboveSubview:")||
        !strcmp(selector,"insertSubview:belowSubview:"))mutationCalls++;
    if(dropValues && !strcmp(selector,"setValues:"))return 0;
    if(dropContents && !strcmp(selector,"setContents:"))return 0;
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
    uint64_t a,uint64_t b,uint64_t c,uint64_t d){
    if(fixtureIOSMajor==27)require(NSThread.isMainThread,@"iOS27 fixture UIKit dispatch stays on main");
    if(object==(uint64_t)UIView.class&&!strcmp(selector,"new"))mainViewCreates++;
    return localMessage(proc,object,selector,a,b,c,d,true);}
static bool eagle_main_send(RemoteCall *proc,uint64_t object,const char *selector,
    uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    if(!ready(proc)||(!cleanupActive&&!criticalActive&&normalBudgetExhausted))return false;
    if(dropPromotion && !strcmp(selector,"setTag:") && a==0xEA725) {
        dropPromotion=false;if(exhaustOnFailure){normalBudgetExhausted=true;gEagleRuntimeCache.budgetExceeded=true;}return false;
    }
    if(dropOldRemoval && !strcmp(selector,"removeFromSuperview") && [(id)object tag]==oldRemovalFailureTag){dropOldRemoval=false;return false;}
    eagle_main_msg(proc,object,selector,a,b,c,d);
    return ready(proc)&&gEagleRuntimeCache.lastMainDispatchSucceeded;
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
static uint64_t remote_msg_with_four_CGFloats(RemoteCall *proc,uint64_t object,uint64_t selector,
    CGFloat a,CGFloat b,CGFloat c,CGFloat d) {
    if(!ready(proc)||!object)return 0;scalarCalls++;
    return ((uint64_t(*)(id,SEL,CGFloat,CGFloat,CGFloat,CGFloat))objc_msgSend)((id)object,(SEL)selector,a,b,c,d);
}
static uint64_t remote_alloc_str(RemoteCall *proc,const char *text) {
    if(!ready(proc)||!text)return 0;
    char *copy=strdup(text);if(copy)stringBuffersAllocated++;return (uint64_t)copy;
}
static bool eagle_main_get_struct(RemoteCall *proc,uint64_t object,const char *selector,void *out,size_t length) {
    if(!receipt(proc)||!object)return false;
    NSMethodSignature *signature=[(id)object methodSignatureForSelector:sel_registerName(selector)];
    if(!signature||signature.methodReturnLength!=length)return false;
    NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];
    invocation.target=(id)object;invocation.selector=sel_registerName(selector);[invocation invoke];[invocation getReturnValue:out];return true;
}
static bool eagle_main_set_rect(RemoteCall *proc,uint64_t object,const char *selector,CGRect rect) {
    if(!receipt(proc))return false;mainRectWrites++;
    if(fixtureIOSMajor==27)require(NSThread.isMainThread,@"iOS27 CGRect mutation stays on main");
    ((void(*)(id,SEL,CGRect))objc_msgSend)((id)object,sel_registerName(selector),rect);return true;
}
static void remote_setCGRect(RemoteCall *proc,uint64_t object,uint64_t selector,CGRect rect) {
    (void)proc;directRectWrites++;((void(*)(id,SEL,CGRect))objc_msgSend)((id)object,(SEL)selector,rect);
}
static bool eagle_main_set_size(RemoteCall *proc,uint64_t object,const char *selector,CGSize size) {
    if(!receipt(proc))return false;((void(*)(id,SEL,CGSize))objc_msgSend)((id)object,sel_registerName(selector),size);return true;
}
static uint64_t eagle_remote_decimal(RemoteCall *proc,const char *text) {(void)proc;return ID([NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:text]]);}
static bool eagle_cached_remote_responds(RemoteCall *proc,uint64_t object,const char *selector){return ready(proc)&&[(id)object respondsToSelector:sel_registerName(selector)];}
static uint64_t localRetain(RemoteCall *proc,uint64_t object) {return ready(proc)?ID([(id)object retain]):0;}
static uint64_t localRelease(RemoteCall *proc,uint64_t object) {if(ready(proc))[(id)object release];return 0;}
static uint64_t localFree(RemoteCall *proc,uint64_t object) {if(ready(proc)&&object){free((void *)object);stringBuffersFreed++;}return 0;}
#define EAGLE_FIXTURE_objc_retain localRetain
#define EAGLE_FIXTURE_objc_release localRelease
#define EAGLE_FIXTURE_free localFree
#define RemoteArbCall(proc,fn,object) EAGLE_FIXTURE_##fn(proc,object)
static void eagle_cleanup_scope_begin(RemoteCall *proc){(void)proc;cleanupActive=true;}
static void eagle_cleanup_scope_end(RemoteCall *proc){(void)proc;cleanupActive=false;}
static bool rc_runtime_is_ios16(void){return false;}
static bool gEagleIOS16IslandRendererActive=false,gEagleIOS16DockRendererActive=false;
static bool eagle_island_main_invocation(void){return fixtureIOSMajor==27;}
static uint64_t eagle_remote_rgba(RemoteCall *proc,int r,int g,int b,CGFloat a) {require(NO,@"New Dock styles never use the float RGBA constructor");return 0;}
static bool fixtureReduceMotion(void){return reducedMotion;}
#define UIAccessibilityIsReduceMotionEnabled fixtureReduceMotion
enum {EagleIslandAuraGlacier=5,EagleIslandAuraEmber=6,EagleIslandAuraAurora=7,EagleIslandAuraSignature=37,
    EagleDockAuraSolidGlow=38,EagleDockAuraSolidRainbow=39,EagleDockAuraSignature=40,EagleDockGalleryBubblegum=15,EagleDockGalleryRemote=35};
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
static uint64_t eagle_build_remote_image(RemoteCall *proc,NSData *data,const char *name){return ready(proc)&&!dropImage?ID([[UIImage alloc] initWithData:data]):0;}
static bool eagle_install_dock_gallery_texture(RemoteCall *proc,uint64_t layer,int mode){return false;}
static void eagle_add_island_pulse(RemoteCall *proc,uint64_t layer){}
static bool eagle_verify_island_pulse(RemoteCall *proc,uint64_t layer){return true;}
@interface SBIconListView:UIView
@end
@implementation SBIconListView
@end
@interface SBDockIconListView:SBIconListView
@end
@implementation SBDockIconListView
@end
@interface FixtureDock:UIView
@property(nonatomic,retain) UIView *backgroundView;
@property(nonatomic,retain) UIView *dockListView;
@end
@implementation FixtureDock
- (void)dealloc {[_backgroundView release];[_dockListView release];[super dealloc];}
@end
'''


MAIN = r'''
static NSData *pixels(CGImageRef image) {
    require(image!=NULL,@"Generated CGImage exists");return [(NSData *)CGDataProviderCopyData(CGImageGetDataProvider(image)) autorelease];
}
static void checkGenerator(void) {
    CGSize size=CGSizeMake(363,102.333333);
    NSArray<UIImage *> *frames=EagleDockSignatureFrames(size,40,YES);
    require(frames.count==48,@"Dock has48 generated unique frames");
    CGImageRef first=((UIImage*)frames[0]).CGImage;
    size_t width=CGImageGetWidth(first),height=CGImageGetHeight(first);
    require(width==726&&height==204,@"Phone texture is generated atDock2x geometry, never134x44 stretched");
    require(width*height*4*49<=EAGLE_DOCK_SIGNATURE_DECODED_LIMIT,@"Decoded body+allframes respect32MiB");
    require(![pixels(first) isEqualToData:pixels(((UIImage*)frames[24]).CGImage)],@"Black-dot pattern advances through the cycle");
    UIImage *body=EagleDockSignatureBodyImage(size,40,YES);
    NSData *bodyBytes=pixels(body.CGImage);const uint8_t *bodyPixels=bodyBytes.bytes;
    size_t stride=CGImageGetBytesPerRow(body.CGImage);
    require(bodyPixels[3]==0&&bodyPixels[(height/2)*stride+(width/2)*4]==255&&bodyPixels[(height/2)*stride+(width/2)*4+3]==255,
        @"White body mask follows roundedcorners and remains solid in its center");
    UIImage *circular=EagleDockSignatureBodyImage(size,40,NO);
    require(![bodyBytes isEqualToData:pixels(circular.CGImage)],@"Continuous and circular masks follow different actual CALayer cornercurves");
    NSData *firstBytes=pixels(first);const uint8_t *bytes=firstBytes.bytes;
    unsigned char *pending=calloc(width*height,1);size_t *queue=malloc(width*height*sizeof(size_t));
    size_t components=0;double minX=width,maxX=0,minY=height,maxY=0;
    for(size_t y=0;y<height;y++)for(size_t x=0;x<width;x++) {
        size_t offset=y*CGImageGetBytesPerRow(first)+x*4;
        pending[y*width+x]=bytes[offset+3]>96;
        if(bytes[offset+3]>0)require(bytes[offset]==0&&bytes[offset+1]==0&&bytes[offset+2]==0,@"Textures contain only black dots over transparency");
        if(bytes[offset+3]>128)require(bodyPixels[y*stride+x*4+3]>0,@"Every blackdot stays within the white stock-shaped body");
    }
    for(size_t seed=0;seed<width*height;seed++)if(pending[seed]) {
        size_t head=0,tail=1,total=0;double xsum=0,ysum=0;queue[0]=seed;pending[seed]=0;
        while(head<tail){size_t pos=queue[head++],x=pos%width,y=pos/width;total++;xsum+=x;ysum+=y;
            for(int dy=-1;dy<=1;dy++)for(int dx=-1;dx<=1;dx++){
                long nx=(long)x+dx,ny=(long)y+dy;if(nx<0||ny<0||nx>=(long)width||ny>=(long)height)continue;
                size_t next=(size_t)ny*width+(size_t)nx;if(pending[next]){pending[next]=0;queue[tail++]=next;}
            }
        }
        double x=xsum/total,y=ysum/total;minX=MIN(minX,x);maxX=MAX(maxX,x);minY=MIN(minY,y);maxY=MAX(maxY,y);
        require(total<=16,@"Each mark stays a small disconnected dot");components++;
    }
    free(pending);free(queue);
    require(components>=110&&components<=155&&minX<8&&maxX>width-8&&minY<8&&maxY>height-8,
        @"Separated black dots cover the entire perimeter, including both sides");
    double logicalLeft=(minX+.5)*size.width/width,logicalRight=(maxX+.5)*size.width/width;
    require(logicalLeft>0&&logicalLeft<2.5&&logicalRight>size.width-2.5&&logicalRight<size.width,
        @"Fractional-height texture maps both side dotcenters to the original logical Dock edges");
    NSArray<UIImage *> *wide=EagleDockSignatureFrames(CGSizeMake(1200,110),45,YES);
    require(wide.count==48,@"Wide iPad-sized Dock has motion frames too");
    CGImageRef wideImage=((UIImage*)wide[0]).CGImage;
    require(CGImageGetWidth(wideImage)*CGImageGetHeight(wideImage)*4*49<=EAGLE_DOCK_SIGNATURE_DECODED_LIMIT,
        @"Wide geometry adapts raster scale within32MiB");
}
static BOOL install(RemoteCall *proc,UIView *host,UIColor *color,int mode,bool *rainbow,int *result) {
    normalCalls=0;cleanupCalls=0;scalarCalls=0;mutationCalls=0;
    gEagleRuntimeCache.budgetExceeded=false;gEagleRuntimeCache.cleanupBudgetExceeded=false;
    @try{return eagle_aura_install_dock(proc,ID(host),ID(color),ID(color),mode,rainbow,255,59,48,result);}
    @finally {
        maxNormal=MAX(maxNormal,normalCalls);maxCleanup=MAX(maxCleanup,cleanupCalls);
        require(normalCalls<=180&&cleanupCalls<=64,@"The entire installer respects the existing 180/64 UI budgets");
    }
}
static void oldPair(UIView *host,UIView **outline,UIView **glow);
static void clearOwned(UIView *host);
static void checkOld(UIView *host,NSArray *order,UIView *oldOutline,UIView *oldGlow);
static UIView *signature(RemoteCall *proc,UIView *host,UIView *icons) {
    bool rainbow=true;int result=0;UIColor *white=UIColor.whiteColor;
    for(int mode=38;mode<=39;mode++)for(int percent=0;percent<=100;percent+=50) {
        eagle_configure_aura_shadow_intensity(0,percent);
        UIColor *color=mode==39?UIColor.systemRedColor:UIColor.systemBlueColor;
        require(install(proc,host,color,mode,&rainbow,&result),@"Colored filled styles retain their own renderer at0/50/100 intensity");
        UIView *view=[host viewWithTag:kEagleDockAuraTag];UIView *glow=[host viewWithTag:kEagleDockAuraGlowTag];
        require(fabs(view.layer.shadowOpacity-percent/100.0)<.00001&&fabs(glow.layer.shadowOpacity-percent/100.0)<.00001&&
            CGRectEqualToRect(view.frame,CGRectMake(15,-3,363,102.333333))&&view.layer.cornerRadius==40,
            @"Colored mode intensity changes only shadow opacity, preserving121 geometry and border");
    }
    eagle_configure_aura_shadow_intensity(0,100);
    clearOwned(host);UIView *oldOutline=nil,*oldGlow=nil;oldPair(host,&oldOutline,&oldGlow);
    NSArray *before=[[host.subviews copy] autorelease];
    dropImage=true;require(!install(proc,host,white,40,&rainbow,&result)&&result==-21,@"Failed frame preparation cannot mutate previous appearance");dropImage=false;
    checkOld(host,before,oldOutline,oldGlow);
    dropValues=true;require(!install(proc,host,white,40,&rainbow,&result)&&result==-21,@"Missing image-animation values cannot apply EagleDock");dropValues=false;checkOld(host,before,oldOutline,oldGlow);
    dropDuration=true;require(!install(proc,host,white,40,&rainbow,&result)&&result==-21,@"Missing image-animation duration cannot apply EagleDock");dropDuration=false;checkOld(host,before,oldOutline,oldGlow);
    dropContents=true;require(!install(proc,host,white,40,&rainbow,&result)&&result==-21,@"Dropped poster setter cannot apply EagleDock");dropContents=false;checkOld(host,before,oldOutline,oldGlow);
    dropAnimation=true;require(!install(proc,host,white,40,&rainbow,&result)&&result==-21,@"Dropped contents-animation attachment rejects EagleDock");dropAnimation=false;checkOld(host,before,oldOutline,oldGlow);
    for(int percent=0;percent<=100;percent+=50) {
        eagle_configure_aura_shadow_intensity(0,percent);
        require(install(proc,host,white,40,&rainbow,&result)&&result==1,@"EagleDock applies with each captured shadow intensity");
        UIView *view=[host viewWithTag:kEagleDockAuraTag];UIView *glow=[host viewWithTag:kEagleDockAuraGlowTag];
        require([view.backgroundColor isEqual:white]&&view.alpha==1&&view.layer.borderWidth==0&&!view.hidden,@"Whitebody remains full and visible at every intensity");
        require(fabs(view.layer.shadowOpacity-.85*percent/100.0)<.00001&&view.layer.shadowRadius==14&&
            CGColorEqualToColor(view.layer.shadowColor,UIColor.blackColor.CGColor)&&glow.layer.shadowOpacity==0,
            @"Only black outershadow changes opacity;size/border/motion remain fixed");
        require(CGRectEqualToRect(view.frame,CGRectMake(15,-3,363,102.333333))&&view.layer.cornerRadius==40&&
            [view.layer.cornerCurve isEqual:kCACornerCurveContinuous]&&[host.subviews indexOfObject:view]<[host.subviews indexOfObject:icons],
            @"EagleDock uses measured frame/radius/curve and stays behind icons");
        require([view.layer.contentsGravity isEqual:kCAGravityResize]&&CGRectEqualToRect(view.layer.contentsRect,CGRectMake(0,0,1,1)),
            @"Fractional363x102.333 Dock uses the whole dot texture with resize, without aspectfill sidecropping");
        CAKeyframeAnimation *motion=(id)[view.layer animationForKey:@"eagle.dockAura.signature.contents"];
        require(motion&&motion.values.count==49&&motion.keyTimes.count==49&&motion.values.firstObject==motion.values.lastObject&&
            [motion.keyPath isEqual:@"contents"]&&[motion.calculationMode isEqual:kCAAnimationDiscrete]&&motion.duration==2.4,
            @"EagleDock has49 verified discrete contents values with exact loop closure");
        for(NSUInteger index=0;index<49;index++)require(fabs([motion.keyTimes[index] doubleValue]-(double)index/48)<.00000001,@"Every keytime matches the shared48-phase preview");
    }
    reducedMotion=true;require(install(proc,host,white,40,&rainbow,&result),@"Reduce Motion explicitly admits a verified still poster");
    UIView *view=[host viewWithTag:kEagleDockAuraTag];require(view.layer.contents&&view.layer.animationKeys.count==0&&
        [view.layer.contentsGravity isEqual:kCAGravityResize]&&CGRectEqualToRect(view.frame,CGRectMake(15,-3,363,102.333333)),
        @"Reduce Motion keeps all dots and fractional footprint with the same resize mapping");
    reducedMotion=false;require(install(proc,host,white,40,&rainbow,&result),@"Normal mode restores mandatory orbit motion");
    return [host viewWithTag:kEagleDockAuraTag];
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
static void checkIOS27OwnedPair(UIView *host,NSUInteger stockCount) {
    NSUInteger counts[6]={0};
    for(UIView *view in host.subviews)if(view.tag>=0xEA725&&view.tag<=0xEA72A)counts[view.tag-0xEA725]++;
    require(counts[0]==1&&counts[1]==1&&!counts[2]&&!counts[3]&&!counts[4]&&!counts[5]&&
        host.subviews.count==stockCount+2,@"A real reapply leaves one exact committed pair, no duplicate/staging/rollback views");
}
static void checkIOS27Sequence(RemoteCall *proc,UIView *host,UIView *icons,
                               const int *modes,NSUInteger modeCount,
                               NSUInteger preload,NSUInteger extraStock,
                               bool rejectLast,NSUInteger expectedLastCritical) {
    clearOwned(host);
    NSMutableArray<UIView *> *stock=[NSMutableArray array];
    for(NSUInteger index=0;index<extraStock;index++) {
        UIView *view=[[[UIView alloc] initWithFrame:CGRectZero] autorelease];
        view.tag=100+(NSInteger)index;[host addSubview:view];[stock addObject:view];
    }
    // Clean once per independent scenario; each operation sees its real predecessor.
    for(NSUInteger step=0;step<modeCount;step++) {
        int mode=modes[step];
        NSArray *before=[host.subviews copy]; // Retains previous views across successful retirement.
        UIView *oldOutline=[host viewWithTag:kEagleDockAuraTag];
        UIView *oldGlow=[host viewWithTag:kEagleDockAuraGlowTag];
        CGRect oldFrame=oldOutline.frame;
        UIColor *oldColor=oldOutline.backgroundColor;
        NSArray *oldAnimationKeys=[oldOutline.layer.animationKeys copy];
        UIView *nativeList=[(FixtureDock *)host dockListView],*nativeParent=nativeList.superview;
        CGRect nativeFrame=nativeList.frame;CGFloat nativeZ=nativeList.layer.zPosition,nativeAlpha=nativeList.alpha;
        BOOL nativeHidden=nativeList.hidden;
        NSArray *nativeContents=[[nativeList.subviews copy] autorelease];
        normalCalls=preload;cleanupCalls=scalarCalls=mutationCalls=criticalCalls=0;
        mainViewCreates=mainRectWrites=directRectWrites=0;
        gEagleRuntimeCache.budgetExceeded=false;gEagleRuntimeCache.cleanupBudgetExceeded=false;
        gEagleRuntimeCache.criticalBudgetExceeded=false;
        NSUInteger traceStart=traces.count;
        UIColor *color=step%2?UIColor.systemBlueColor:UIColor.systemRedColor;
        int result=eagle_aura_apply_dock_ios26(proc,ID(host),ID(color),ID(color),mode,255,59,48);
        printf("iOS27 reapply preload=%lu extraStock=%lu step=%lu mode=%d result=%d normal=%lu/180 critical=%lu/64 cleanup=%lu/64 budget=%d\n",
            (unsigned long)preload,(unsigned long)extraStock,(unsigned long)step,mode,result,
            (unsigned long)normalCalls,(unsigned long)criticalCalls,(unsigned long)cleanupCalls,gEagleRuntimeCache.budgetExceeded);
        require(normalCalls<=180&&criticalCalls<=64&&cleanupCalls<=64&&!criticalActive&&!cleanupActive,
            @"Every reapply respects existing budgets and unwinds both nested scopes");
        maxNormal=MAX(maxNormal,normalCalls);maxCleanup=MAX(maxCleanup,cleanupCalls);
        bool rejecting=rejectLast&&step==modeCount-1;
        if(rejecting) {
            require(result==-21&&gEagleRuntimeCache.budgetExceeded&&normalCalls==180&&criticalCalls==0,
                @"A Rainbow too expensive before verification reservation must reject safely");
            require([host.subviews isEqualToArray:before]&&oldOutline.superview==host&&oldGlow.superview==host&&
                [host viewWithTag:kEagleDockAuraTag]==oldOutline&&[host viewWithTag:kEagleDockAuraGlowTag]==oldGlow&&
                CGRectEqualToRect(oldOutline.frame,oldFrame)&&[oldOutline.backgroundColor isEqual:oldColor]&&
                [(oldOutline.layer.animationKeys?:@[]) isEqualToArray:(oldAnimationKeys?:@[])]&&
                nativeList.superview==nativeParent&&CGRectEqualToRect(nativeList.frame,nativeFrame)&&
                nativeList.layer.zPosition==nativeZ&&nativeList.alpha==nativeAlpha&&nativeList.hidden==nativeHidden&&
                [nativeList.subviews isEqualToArray:nativeContents],
                @"Budget rejection preserves the actual previous pair, order, geometry, color, motion and native icon contents");
            bool rejectedPhase=false,verifiedRollback=false;
            for(NSUInteger index=traceStart;index<traces.count;index++) {
                NSString *line=traces[index];
                if([line containsString:@"ios26.dock.reject phase=candidate.style"])rejectedPhase=true;
                if([line containsString:@"ios26.dock.rollback verified=1"])verifiedRollback=true;
            }
            require(rejectedPhase&&verifiedRollback,@"Budget rejection reports its real phase and verifies rollback");
            checkIOS27OwnedPair(host,extraStock+1);
            [oldAnimationKeys release];[before release];
            continue;
        }
        require(result==1&&!gEagleRuntimeCache.budgetExceeded&&!gEagleRuntimeCache.criticalBudgetExceeded,
            @"iOS27 repeated exact-host Dock transaction commits without exhausting either budget");
        UIView *outline=[host viewWithTag:kEagleDockAuraTag];
        UIView *glow=[host viewWithTag:kEagleDockAuraGlowTag];
        require(mainViewCreates==2&&mainRectWrites>=2&&directRectWrites==0,
            @"iOS27 creates both UIViews and writes their CGRects only through main wrappers");
        require(outline&&glow&&outline.superview==host&&glow.superview==host&&
            oldOutline.superview==nil&&oldGlow.superview==nil,
            @"iOS27 stages, verifies, promotes both candidates and retires the previous pair");
        require(CGRectEqualToRect(outline.frame,CGRectMake(15,-3,363,102.333333))&&
            outline.layer.cornerRadius==40&&[outline.layer.cornerCurve isEqual:kCACornerCurveContinuous]&&
            [host.subviews indexOfObject:outline]<[host.subviews indexOfObject:icons],
            @"iOS27 transaction retains measured Dock geometry, curve and icons above the body");
        require(outline.layer.animationKeys.count==(mode==39?3:0)&&
            glow.layer.animationKeys.count==(mode==39?2:0),
            @"iOS27 Glow remains static and Rainbow verifies all five real CALayer animations");
        if(mode==38||mode==39)require([outline.backgroundColor isEqual:color],@"A theme switch keeps the newly requested body color");
        checkIOS27OwnedPair(host,extraStock+1);
        for(UIView *view in stock)require(view.superview==host,@"Reapply preserves every stock child");
        if(step==modeCount-1&&expectedLastCritical)require(criticalCalls==expectedLastCritical,
            @"The maximum-child transaction stays within the measured critical-call bound");
        [oldAnimationKeys release];[before release];
    }
    clearOwned(host);for(UIView *view in stock)[view removeFromSuperview];
    require([host.subviews isEqualToArray:@[icons]],@"Independent scenarios leave the original icon hierarchy intact");
}
static void checkIOS27Transaction(RemoteCall *proc,UIView *host,UIView *icons) {
    fixtureIOSMajor=27;
    const int cycle[]={38,39,38,1,4,39};
    const int pair[]={38,39};
    checkIOS27Sequence(proc,host,icons,cycle,6,0,0,false,0);
    checkIOS27Sequence(proc,host,icons,pair,2,30,0,false,39);
    // Native icon-plane verification consumes real normal-call headroom.
    // These original dense+preload cases must keep their old appearance when
    // that headroom is insufficient, rather than exceeding either ceiling.
    checkIOS27Sequence(proc,host,icons,pair,2,30,5,true,0);
    checkIOS27Sequence(proc,host,icons,pair,2,18,11,true,0);
    checkIOS27Sequence(proc,host,icons,pair,2,30,11,true,0);
    checkIOS27Sequence(proc,host,icons,pair,2,0,11,false,61);
    UIView *branch=[[[UIView alloc] initWithFrame:host.bounds] autorelease];
    [host addSubview:branch];[branch addSubview:icons];
    checkIOS27Sequence(proc,host,branch,pair,2,0,11,false,64);
    [host addSubview:icons];[branch removeFromSuperview];
    clearOwned(host);fixtureIOSMajor=18;
    normalCalls=cleanupCalls=criticalCalls=0;
    gEagleRuntimeCache.budgetExceeded=false;gEagleRuntimeCache.cleanupBudgetExceeded=false;
    gEagleRuntimeCache.criticalBudgetExceeded=false;
    puts("PASS: iOS27 repeated Glow/Rainbow/classic transactions;preload30 succeeds at180/39;all original dense+preload cases reject safely with pair/icons preserved;16-child direct/nested staging succeeds at61/64 and64/64;unchanged normal180/critical64/cleanup64 ceilings");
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
    checkGenerator();
    FixtureDock *owner=[[[FixtureDock alloc] initWithFrame:CGRectMake(0,600,393,130)] autorelease];
    [self.window.rootViewController.view addSubview:owner];
    UIView *material=[[[UIView alloc] initWithFrame:CGRectMake(15,1,363,102.333333)] autorelease];
    material.layer.cornerRadius=40;material.layer.cornerCurve=kCACornerCurveContinuous;
    owner.backgroundView=material;[owner addSubview:material];
    FixtureDock *host=[[[FixtureDock alloc] initWithFrame:CGRectMake(0,4,393,100)] autorelease];[owner addSubview:host];
    UIView *icons=[[[SBIconListView alloc] initWithFrame:host.bounds] autorelease];[host addSubview:icons];host.dockListView=icons;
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
    checkIOS27Transaction(proc,host,icons);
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
        UIView *eagle=signature(proc,host,icons);id poster=eagle.layer.contents;[CATransaction flush];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            id current=eagle.layer.presentationLayer.contents;
            require(current&&![pixels((CGImageRef)current) isEqualToData:pixels((CGImageRef)poster)],@"Real EagleDock presentation contents change after a render interval");
            printf("UI budget: installer normal maximum=%lu/180 cleanup maximum=%lu/64;scalar calls are counted separately\n",(unsigned long)maxNormal,(unsigned long)maxCleanup);
            require(stringBuffersAllocated==stringBuffersFreed,@"All owned constructor C strings are freed without changing UI budgets");
            puts("PASS: production Dock full Glow/Rainbow/Eagle40;realCALayercontinuous/circularshape;opaquewhitebody;fullperimeter movingdots;bounded32MiB raster;0/50/100blackshadowopacity;mandatory49framecontents presentation;ReduceMotion;oldstyles/order/z/Restore preserved;local UIKit only");
            fflush(stdout);exit(0);
        });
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
    frames = ROOT / "EagleSources/EagleAdapters/AuraStudio/EagleDockSignatureFrames.m"
    code = PREFIX + "\n" + frames.with_suffix('.h').read_text() + "\n" + HEADER.read_text() + "\n"
    code += function("static bool eagle_main_responds(") + "\n"
    retain_start = SOURCE.index("typedef struct {\n    __unsafe_unretained RemoteCall *proc;\n    uint64_t object;")
    retain_end = SOURCE.index("} EagleRemoteRetainScope;", retain_start) + len("} EagleRemoteRetainScope;")
    code += SOURCE[retain_start:retain_end] + "\n"
    code += function("static void eagle_remote_retain_scope_leave(") + "\n"
    for marker in ("static uint64_t eagle_dock_gallery_owned_string(",
                   "static bool eagle_dock_gallery_set_owned_animation_decimal(",
                   "static uint64_t eagle_aura_owned_decimal(",
                   "static uint64_t eagle_aura_owned_rgba("):
        code += function(marker) + "\n"
    shared_start = SOURCE.index("static __thread int gEagleAuraShadowIntensity")
    shared_end = SOURCE.index("int ptrace(", shared_start)
    code += SOURCE[shared_start:shared_end] + "\n"
    owner_start = SOURCE.index("typedef struct {", SOURCE.index("// Local frames are transferred"))
    owner_end = SOURCE.index("static bool eagle_prepare_signature_contents(", owner_start)
    code += SOURCE[owner_start:owner_end] + "\n"
    code += function("static bool eagle_aura_is_solid_dock_mode(") + "\n"
    for marker in ("static bool eagle_remote_objects_equal(",
                   "static bool eagle_set_remote_decimal_value(",
                   "static bool eagle_set_decimal_layer_value(",
                   "static bool eagle_set_cgfloat_layer_value(",
                   "static bool eagle_perform_island_update(",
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
    children_start = SOURCE.index("typedef struct {\n    __unsafe_unretained RemoteCall *proc;\n    uint64_t snapshot;")
    children_end = SOURCE.index("} EagleAuraDockChildren;", children_start) + len("} EagleAuraDockChildren;")
    code += SOURCE[children_start:children_end] + "\n"
    code += "\n" + helpers
    code += function("static bool eagle_aura_install_working_dock_overlay(") + "\n" + dock + "\n"
    for marker in ("static bool eagle_aura_is_dock_tag(",
                   "static bool eagle_aura_assign_dock_child(",
                   "static uint64_t eagle_aura_owned_child_with_tag(",
                   "static void eagle_aura_remove_overlay(",
                   "static void eagle_aura_trace_module_exception(",
                   "static bool eagle_aura_view_is_detached(",
                   "static bool eagle_aura_ios26_dock_view_matches(",
                   "static bool eagle_aura_ios26_restore_prior_dock_view(",
                   "static uint64_t eagle_aura_ios26_dock_read(",
                   "static EagleAuraDockChildren eagle_aura_ios26_read_dock_children(",
                   "static bool eagle_aura_install_overlay(",
                   "static int eagle_aura_apply_dock_ios26("):
        if marker == "static int eagle_aura_apply_dock_ios26(":
            reader = function("static EagleAuraDockChildren eagle_aura_ios26_read_dock_children(")
            plane_start = SOURCE.index(reader) + len(reader)
            plane_end = SOURCE.index("// Restore must accept duplicate Eagle tags", plane_start)
            code += SOURCE[plane_start:plane_end] + "\n"
        code += function(marker) + "\n"
    snapshot_start = SOURCE.index("typedef struct {\n    __unsafe_unretained RemoteCall *proc;\n    uint64_t views[16];")
    snapshot_end = SOURCE.index("} EagleAuraIOS26DockSnapshot;", snapshot_start) + len("} EagleAuraIOS26DockSnapshot;")
    code += SOURCE[snapshot_start:snapshot_end] + "\n"
    for marker in ("static void eagle_aura_ios26_dock_snapshot_release(",
                   "eagle_aura_ios26_dock_snapshot(RemoteCall",
                   "static uint64_t eagle_aura_dock_restore_canvas(",
                   "static int eagle_aura_restore_dock_ios27(",
                   "static int eagle_aura_restore_dock_ios26("):
        body = function(marker)
        if marker.startswith("eagle_aura_ios26_dock_snapshot("):
            body = "static EagleAuraIOS26DockSnapshot\n" + body
        code += body + "\n"
    code += MAIN
    with tempfile.TemporaryDirectory(prefix="eagle-dock-filled-") as directory:
        work = Path(directory)
        app = work / "DockFilledQA.app"
        app.mkdir()
        for name, path in EXTRA_BUNDLE_FILES.items():
            shutil.copy2(path, app / name)
        source = work / "Fixture.m"
        source.write_text(code)
        (app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "local.eagle.dock-filled-qa", "CFBundleExecutable": "DockFilledQA",
            "CFBundleName": "DockFilledQA", "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
            "CFBundleShortVersionString": "1", "MinimumOSVersion": "16.0", "UIDeviceFamily": [1],
            "UILaunchScreen": {},
        }))
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        frame_object = work / "DockFrames.o"
        subprocess.run(["xcrun", "clang", "-target", "arm64-apple-ios16.0-simulator", "-isysroot", sdk,
                        "-fobjc-arc", "-fblocks", "-c", str(frames), "-o", str(frame_object)], check=True, timeout=60)
        subprocess.run(["xcrun", "clang", "-target", "arm64-apple-ios16.0-simulator", "-isysroot", sdk,
                        "-fno-objc-arc", "-fblocks", "-fobjc-exceptions", "-fexceptions", str(source), str(frame_object),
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
