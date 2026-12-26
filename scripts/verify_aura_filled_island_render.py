#!/usr/bin/env python3
"""HISTORICAL vector fixture for the builds 112–119 investigation.

This keeps the local test evidence for the superseded CAShapeLayer/archive
implementation. It is not the active Eagle effect and may require its matching
historical source revision. The current effect is verified by
verify_eagle_aura_signature_contents.py. Other local fixtures may reuse this
module's in-process test stubs without executing its vector fixture.
"""
from pathlib import Path
import argparse
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'EagleSources/kexploit/pe/rc.m').read_text()
HEADER = ROOT / 'EagleSources/views/new/EagleAuraNativeVector.h'


def block(source, marker):
    assert source.count(marker) == 1, marker
    start = source.index(marker)
    cursor, depth = source.index('{', start) + 1, 1
    while depth:
        depth += (source[cursor] == '{') - (source[cursor] == '}')
        cursor += 1
    return source[start:cursor]


def verify_wiring():
    native = block(SOURCE, 'static bool eagle_style_island_surface(')
    install = block(SOURCE, 'static bool eagle_install_island_decoration(')
    entry = block(SOURCE, 'int eagle_set_island_aura(')
    header = HEADER.read_text()
    assert 'uint64_t backgroundColor = eagle_island_background_color(' in native
    assert 'eagle_island_background_color(mode, fullColor, tintColor, studioBackground)' in install
    assert 'uint64_t expectedBackground = eagle_island_background_color(' in entry
    assert 'bool requiresTexture = eagle_island_uses_photo_texture(mode);' in install
    assert '? eagle_install_signature_aura_vector(proc, auraLayer, vectorBounds, false, &signaturePalette)' in install
    assert 'bool photoReady = !requiresTexture ||' in install
    assert 'fillReady = backgroundRead && eagle_remote_objects_equal(proc, background, fullColor);' in install
    assert 'photoReady && fillReady && shadowReady' in install
    assert install.index('if (!geometryVerified)') < install.index('if (mode == EagleIslandAuraSignature) {', install.index('if (!geometryVerified)')) < install.index('bool promoted')
    assert 'attached && eagle_install_signature_aura_vector(proc, verifiedLayer, vectorBounds, true, &signaturePalette)' in install
    assert 'motionReady = eagle_verify_signature_aura_vector(proc, verifiedLayer, &signaturePalette);' in install
    assert 'if (!motionReady)' in install and 'eagle_rollback_island_fallback_candidate(' in install
    assert 'eagle_signature_compact_frame(auraFrame)' in install
    assert 'eagle_signature_palette_acquire(proc, &signaturePalette)' in install
    assert install.index('eagle_signature_palette_acquire(') < install.index('eagle_critical_scope_enter(')
    assert 'signaturePalette->colors[EagleSignatureBlack]' in block(SOURCE, 'static bool eagle_style_island_fallback_view(')
    assert 'eagle_signature_vector_color(' not in header
    assert 'eagle_island_ui_msg(proc, colorClass, names[index]' in header
    assert 'UIImage' not in header and 'CGImage' not in header and 'imageNamed' not in header
    assert 'NSKeyedArchiver' in header and 'requiringSecureCoding:YES' in header
    assert 'decodeTopLevelObjectOfClass:forKey:error:' in header
    assert 'eagle.aura.rainbow' not in header and 'eagle.islandAura.pulse' not in header
    assert 'for (int index = 0; index < 48' not in header
    assert not list((ROOT / 'EagleSources/other/media.xcassets').glob('EagleAuraSignature*.imageset')), 'Obsolete raster assets still ship'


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
#include <stdarg.h>

static BOOL reducedMotion = NO, dropWrite = NO;
static const char *missingClass = NULL, *dropSelector = NULL;
static NSUInteger logicalMainCalls = 0;
static BOOL fixtureUIRoute = NO;
static NSUInteger paletteOwnersAlive = 0, paletteColorCalls = 0, paletteCGCalls = 0;
static NSUInteger paletteRetains = 0, paletteReleases = 0;
static NSMutableArray<NSString *> *fixtureCheckpoints;
static NSMutableArray<NSString *> *fixtureSetterCalls;
static const char *dropMainSetter = NULL;
static void eagle_island_trace(const char *stage,const char *format,...) {
    va_list arguments;va_start(arguments,format);
    NSString *detail=[[[NSString alloc] initWithFormat:[NSString stringWithUTF8String:format] arguments:arguments] autorelease];
    va_end(arguments);
    [fixtureCheckpoints addObject:[NSString stringWithFormat:@"%s %@",stage,detail]];
}
static BOOL hasCheckpoint(NSString *text) {
    for(NSString *line in fixtureCheckpoints)if([line containsString:text])return YES;
    return NO;
}
@interface FixturePaletteColor : NSObject { CGColorRef _color; }
- (instancetype)initWithColor:(CGColorRef)color;
- (CGColorRef)CGColor;
@end
@implementation FixturePaletteColor
- (instancetype)initWithColor:(CGColorRef)color {
    if((self=[super init])) {_color=CGColorRetain(color);paletteOwnersAlive++;}return self;
}
- (CGColorRef)CGColor {return _color;}
- (void)dealloc {paletteOwnersAlive--;CGColorRelease(_color);[super dealloc];}
@end
static int dropAnimation = 0; // denied or silently dropped installation
static BOOL fixtureReduceMotion(void) { return reducedMotion; }
static uint64_t ID(id value) { return (uint64_t)value; }
static void require(BOOL okay, NSString *message) {
    if (!okay) { NSLog(@"FAIL: %@", message); fflush(stdout); exit(1); }
}
@interface RemoteCall : NSObject
@property(nonatomic) BOOL healthy;
@property(nonatomic) BOOL lastCallTimedOut;
- (BOOL)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)length;
@end
@implementation RemoteCall
- (BOOL)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)length {
    if (!self.healthy || self.lastCallTimedOut || dropWrite || !address || !bytes) return NO;
    memcpy((void *)(uintptr_t)address,bytes,length); return YES;
}
@end
static BOOL ready(RemoteCall *p) { return p && p.healthy && !p.lastCallTimedOut; }
static uint64_t localArb(RemoteCall *p,const char *name,uint64_t arg) {
    if (!ready(p)) return 0;
    if (!strcmp(name,"malloc")) return (uint64_t)malloc((size_t)arg);
    if (!strcmp(name,"free")) {free((void *)(uintptr_t)arg);return 0;}
    if (!strcmp(name,"objc_release")) {
        if([(id)arg isKindOfClass:FixturePaletteColor.class])paletteReleases++;
        [(id)arg release];return 0;
    }
    require(NO,@"Unexpected local primitive");return 0;
}
#define RemoteArbCall(proc,function,...) localArb(proc,#function,__VA_ARGS__)
static uint64_t eagle_cached_class(RemoteCall *p,const char *name) {
    return ready(p) && (!missingClass || strcmp(missingClass,name)) ? (uint64_t)objc_getClass(name) : 0;
}
static uint64_t eagle_cached_sel(RemoteCall *p,const char *name) {(void)p;return (uint64_t)(uintptr_t)(void *)sel_registerName(name);}
static uint64_t eagle_remote_decimal(RemoteCall *p,const char *text) {
    return ready(p) ? ID([NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:text]]) : 0;
}
static uint64_t eagle_cached_NSString(RemoteCall *p,const char *text) {
    return ready(p) ? ID([NSString stringWithUTF8String:text]) : 0;
}
static bool eagle_cached_remote_responds(RemoteCall *p,uint64_t o,const char *s) {
    return ready(p) && o && [(id)o respondsToSelector:sel_registerName(s)];
}
static uint64_t remote_msg(RemoteCall *p,uint64_t o,uint64_t selector,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    if (!ready(p) || !o) return 0;
    const char *name=sel_getName((SEL)selector);
    if (dropSelector && !strcmp(name,dropSelector)) return 0;
    BOOL colorClass=(id)o==UIColor.class;
    BOOL paletteOwner=!colorClass && [(id)o isKindOfClass:FixturePaletteColor.class];
    BOOL namedColor=colorClass && (!strcmp(name,"darkGrayColor") || !strcmp(name,"grayColor") ||
        !strcmp(name,"blackColor") || !strcmp(name,"whiteColor") || !strcmp(name,"lightGrayColor"));
    if(namedColor || (paletteOwner && !strcmp(name,"CGColor")))
        require(fixtureUIRoute,@"UIColor palette getters must use the UI route even in the local fixture");
    if(namedColor) {
        paletteColorCalls++;
        UIColor *color=((id(*)(id,SEL))objc_msgSend)(UIColor.class,(SEL)selector);
        return (uint64_t)[[[FixturePaletteColor alloc] initWithColor:color.CGColor] autorelease];
    }
    if(paletteOwner && !strcmp(name,"CGColor"))paletteCGCalls++;
    if(paletteOwner && !strcmp(name,"retain"))paletteRetains++;
    return ((uint64_t(*)(id,SEL,uint64_t,uint64_t,uint64_t,uint64_t))objc_msgSend)((id)o,(SEL)selector,a,b,c,d);
}
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    return eagle_cached_remote_responds(p,o,s) ? remote_msg(p,o,eagle_cached_sel(p,s),a,b,c,d) : 0;
}
static uint64_t eagle_main_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    require(NSThread.isMainThread,@"Main UI primitive");logicalMainCalls++;
    BOOL old=fixtureUIRoute;fixtureUIRoute=YES;
    uint64_t result=eagle_cached_safe_remote_msg(p,o,s,a,b,c,d);fixtureUIRoute=old;return result;
}
static uint64_t eagle_main_read(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d,bool *read) {
    bool okay=eagle_cached_remote_responds(p,o,s);
    uint64_t result=okay?eagle_main_msg(p,o,s,a,b,c,d):0;
    if(read)*read=okay && ready(p);return result;
}
static bool eagle_main_send(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    if(!ready(p)||!o)return false;
    if(!strncmp(s,"set",3))[fixtureSetterCalls addObject:[NSString stringWithUTF8String:s]];
    if(dropMainSetter && !strcmp(s,dropMainSetter))return false;
    if(!strcmp(s,"addAnimation:forKey:") && dropAnimation)return dropAnimation==2;
    eagle_main_msg(p,o,s,a,b,c,d);return ready(p);
}
static bool eagle_set_remote_decimal_value(RemoteCall *p,uint64_t o,const char *k,const char *value) {
    if(!ready(p)||!o)return false;
    [(id)o setValue:[NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:value]]
            forKey:[NSString stringWithUTF8String:k]];return true;
}
static bool eagle_main_set_rect(RemoteCall *p,uint64_t o,const char *s,CGRect rect) {
    if(!ready(p)||!o)return false;
    logicalMainCalls++;
    NSMethodSignature *signature=[(id)o methodSignatureForSelector:sel_registerName(s)];
    NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];
    invocation.target=(id)o;invocation.selector=sel_registerName(s);
    [invocation setArgument:&rect atIndex:2];[invocation invoke];return ready(p);
}
static bool eagle_main_get_struct(RemoteCall *p,uint64_t o,const char *s,void *out,size_t length) {
    if(!ready(p)||!o)return false;
    logicalMainCalls++;
    NSMethodSignature *signature=[(id)o methodSignatureForSelector:sel_registerName(s)];
    if(!signature || signature.methodReturnLength!=length)return false;
    NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];
    invocation.target=(id)o;invocation.selector=sel_registerName(s);
    [invocation invoke];[invocation getReturnValue:out];return ready(p);
}

static bool gEagleIOS16IslandRendererActive = false;
static bool eagle_island_main_invocation(void) {return true;}
static uint64_t eagle_island_ui_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    return eagle_main_msg(p,o,s,a,b,c,d);
}
static bool eagle_perform_island_update(RemoteCall *p,uint64_t o,const char *s,uint64_t a) {
    return eagle_main_send(p,o,s,a,0,0,0);
}
static bool eagle_set_decimal_layer_value(RemoteCall *p,uint64_t o,const char *key,const char *value) {
    return eagle_main_send(p,o,"setValue:forKey:",eagle_remote_decimal(p,value),eagle_cached_NSString(p,key),0,0);
}
static bool eagle_set_cgfloat_layer_value(RemoteCall *p,uint64_t o,const char *key,CGFloat value) {
    char text[64];snprintf(text,sizeof(text),"%.17g",(double)value);
    return eagle_set_decimal_layer_value(p,o,key,text);
}
static bool eagle_main_set_size(RemoteCall *p,uint64_t o,const char *s,CGSize size) {
    if(!ready(p)||!o)return false;logicalMainCalls++;
    NSMethodSignature *signature=[(id)o methodSignatureForSelector:sel_registerName(s)];
    NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];
    invocation.target=(id)o;invocation.selector=sel_registerName(s);
    [invocation setArgument:&size atIndex:2];[invocation invoke];return ready(p);
}
static bool eagle_add_aura_rainbow(RemoteCall *p,uint64_t o,bool fill,size_t phase) {
    (void)p;(void)o;(void)fill;(void)phase;require(NO,@"Fixture never calls Rainbow");return false;
}

#define UIAccessibilityIsReduceMotionEnabled fixtureReduceMotion
'''

MAIN = r'''
static void colorPixels(UIView *view,int red,int green,int blue) {
    const size_t width=134,height=44;
    unsigned char *bytes=calloc(width*height,4);
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap=CGBitmapContextCreate(bytes,width,height,8,width*4,space,kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    require(bitmap!=NULL,@"Bitmap allocated");[view.layer renderInContext:bitmap];
    for(int x=26;x<=108;x+=41)for(int y=12;y<=32;y+=10) {
        size_t i=((size_t)y*width+(size_t)x)*4;
        require(abs(bytes[i]-red)<=2 && abs(bytes[i+1]-green)<=2 && abs(bytes[i+2]-blue)<=2 && bytes[i+3]==255,
            @"Glow is opaque and matches selected color throughout its body");
    }
    CGContextRelease(bitmap);CGColorSpaceRelease(space);free(bytes);
}
static void checkPath(CAShapeLayer *shape) {
    require(shape.path!=NULL,@"Secure archive produced a real path");
    CGRect expected=CGRectMake(2,2,130,40),bounds=CGPathGetBoundingBox(shape.path);
    require(fabs(bounds.origin.x-2)<1e-4 && fabs(bounds.origin.y-2)<1e-4 &&
        fabs(bounds.size.width-130)<1e-4 && fabs(bounds.size.height-40)<1e-4,@"Rounded capsule path bounds");
    UIBezierPath *reference=[UIBezierPath bezierPathWithRoundedRect:expected cornerRadius:20];
    int points=0;
    for(CGFloat x=.5;x<134;x+=1)for(CGFloat y=.5;y<44;y+=1) {
        CGPoint point=CGPointMake(x,y);
        require(CGPathContainsPoint(shape.path,NULL,point,false)==CGPathContainsPoint(reference.CGPath,NULL,point,false),
            @"Secure-coded path preserves capsule geometry despite float quantization");points++;
    }
    require(points==5896,@"Dense path containment cases");
}
static RemoteCall *fixtureProcess;
static EagleSignatureVectorPalette fixturePalette;
static UIView *newView(UIWindow *window) {
    UIView *view=[[[UIView alloc] initWithFrame:CGRectMake(40,100,134,44)] autorelease];
    uint64_t layer=0;
    require(eagle_style_island_fallback_view(fixtureProcess,ID(view),ID(UIColor.darkGrayColor),
        (uint64_t)UIColor.whiteColor.CGColor,view.frame,3,38,"1","-1",EagleIslandAuraSignature,0,&layer,&fixturePalette),
        @"Exact common renderer preconfigures the vector base");
    require(layer==ID(view.layer),@"Common renderer returns the owned layer");
    [window.rootViewController.view addSubview:view];return view;
}
@interface TestApp:UIResponder<UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation TestApp
- (BOOL)application:(UIApplication*)application didFinishLaunchingWithOptions:(NSDictionary*)options {
    (void)application;(void)options;
    self.window=[[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds] autorelease];
    self.window.rootViewController=[[[UIViewController alloc] init] autorelease];
    self.window.rootViewController.view.backgroundColor=UIColor.whiteColor;[self.window makeKeyAndVisible];
    dispatch_async(dispatch_get_main_queue(),^{[self run];});return YES;
}
- (void)run {
    fixtureCheckpoints=[NSMutableArray new];fixtureSetterCalls=[NSMutableArray new];
    RemoteCall *proc=[RemoteCall new];proc.healthy=YES;fixtureProcess=proc;
    @autoreleasepool {
        require(eagle_signature_palette_acquire(proc,&fixturePalette),@"Palette resolved through UI route");
    }
    require(paletteOwnersAlive==5 && paletteRetains==5 && paletteColorCalls==5 && paletteCGCalls==5 && logicalMainCalls==15,
        @"Palette keeps every owner alive after the creating autorelease pool drains, resolved once in 15 UI calls");
    for(const char **setter=(const char *[]){"setBackgroundColor:","setValue:forKey:",NULL};*setter;setter++) {
        [fixtureCheckpoints removeAllObjects];[fixtureSetterCalls removeAllObjects];dropMainSetter=*setter;
        UIView *rejected=[[[UIView alloc] initWithFrame:CGRectMake(40,100,134,44)] autorelease];
        uint64_t rejectedLayer=0;
        BOOL styled=eagle_style_island_fallback_view(proc,ID(rejected),ID(UIColor.darkGrayColor),
            (uint64_t)UIColor.whiteColor.CGColor,rejected.frame,3,38,"1","-1",EagleIslandAuraSignature,0,&rejectedLayer,&fixturePalette);
        BOOL staged=styled && eagle_install_signature_aura_vector(proc,rejectedLayer,rejected.bounds,false,&fixturePalette);
        dropMainSetter=NULL;
        require(!styled && !staged && rejectedLayer==0,@"Failed common setter cannot expose a layer or enter vector staging");
        NSString *step=!strcmp(*setter,"setBackgroundColor:") ? @"background" : @"radius";
        require(hasCheckpoint([NSString stringWithFormat:@"signature.base phase=end result=failed step=%@",step]) &&
            !hasCheckpoint(@"signature.shape"),@"Failure checkpoints identify the first failed setter and prove vector did not run");
        NSArray *expected=!strcmp(*setter,"setBackgroundColor:") ? @[@"setBackgroundColor:"] :
            @[@"setBackgroundColor:",@"setBorderColor:",@"setShadowColor:",@"setMasksToBounds:",@"setValue:forKey:"];
        require([fixtureSetterCalls isEqualToArray:expected],@"A failed common setter stops every later setter and vector call");
    }
    [fixtureCheckpoints removeAllObjects];
    UIView *view=newView(self.window);CGRect frame=view.frame,bounds=view.bounds;
    CGAffineTransform transform=view.transform;
    UIColor *tint=[UIColor colorWithWhite:.28 alpha:1],*black=UIColor.blackColor;
    const int colors[][3]={{255,42,149},{31,207,255},{255,255,255},{0,0,0},{64,128,192}};
    for(int i=0;i<5;i++) {
        UIColor *selected=[UIColor colorWithRed:colors[i][0]/255.0 green:colors[i][1]/255.0 blue:colors[i][2]/255.0 alpha:1];
        for(int mode=0;mode<=38;mode++) require(eagle_island_background_color(mode,ID(selected),ID(tint),ID(black))==
            (mode==1?ID(selected):(mode==3?ID(tint):ID(black))),@"Only Glow uses the selected background");
        uint64_t layer=0;
        require(eagle_style_island_fallback_view(proc,ID(view),eagle_island_background_color(1,ID(selected),ID(tint),ID(black)),
            (uint64_t)selected.CGColor,view.frame,8,38,"1","-1",1,0,&layer,NULL),@"Exact common Glow renderer");
        colorPixels(view,colors[i][0],colors[i][1],colors[i][2]);
    }
    [view removeFromSuperview];view=newView(self.window);frame=view.frame;bounds=view.bounds;transform=view.transform;
    logicalMainCalls=0;
    require(eagle_install_signature_aura_vector(proc,ID(view.layer),view.bounds,false,&fixturePalette),@"Exact native vector staging succeeds");
    NSUInteger staticMainCalls=logicalMainCalls;
    require(view.layer.contents==nil && view.layer.sublayers.count==1,@"One vector layer and no image contents");
    CAShapeLayer *shape=(id)eagle_signature_vector_shape(proc,ID(view.layer));
    require([shape isKindOfClass:CAShapeLayer.class],@"A real native shape layer");
    checkPath(shape);
    require(CGColorEqualToColor(shape.strokeColor,UIColor.whiteColor.CGColor) && shape.fillColor==nil &&
        shape.lineWidth==3 && [shape.lineDashPattern isEqualToArray:@[@60,@92]],@"Static native vector stroke/pattern");
    colorPixels(view,85,85,85);
    require(!eagle_verify_signature_aura_vector(proc,ID(view.layer),&fixturePalette),@"Unstarted non-reduced motion is not falsely verified");
    logicalMainCalls=0;
    require(eagle_install_signature_aura_vector(proc,ID(view.layer),view.bounds,true,&fixturePalette),@"Native direct-color and dash animations installed");
    NSUInteger startMainCalls=logicalMainCalls;
    CABasicAnimation *phase=(id)[shape animationForKey:@"eagle.aura.signature.phase"];
    CAKeyframeAnimation *stroke=(id)[shape animationForKey:@"eagle.aura.signature.strokeColor"];
    CAKeyframeAnimation *body=(id)[view.layer animationForKey:@"eagle.aura.signature.bodyColor"];
    require([phase.keyPath isEqualToString:@"lineDashPhase"] && [phase.fromValue doubleValue]==0 &&
        [phase.toValue doubleValue]==-152 && phase.duration==2.4 && phase.repeatCount==999999,@"Continuous native phase contract");
    require([stroke.keyPath isEqualToString:@"strokeColor"] && [body.keyPath isEqualToString:@"backgroundColor"] &&
        stroke.values.count==3 && body.values.count==3 && stroke.duration==2.4 && body.duration==2.4,
        @"Direct CGColor animations, not raster frames");
    require(CGColorEqualToColor((CGColorRef)stroke.values[0],UIColor.whiteColor.CGColor) &&
        CGColorEqualToColor((CGColorRef)stroke.values[1],UIColor.lightGrayColor.CGColor) &&
        CGColorEqualToColor((CGColorRef)body.values[0],UIColor.darkGrayColor.CGColor) &&
        CGColorEqualToColor((CGColorRef)body.values[1],UIColor.grayColor.CGColor),@"Monochrome native color goldens");
    require(CGRectEqualToRect(view.frame,frame) && CGRectEqualToRect(view.bounds,bounds) &&
        CGAffineTransformEqualToTransform(view.transform,transform),@"Vector animation preserves approved 134x44 geometry");
    [CATransaction flush];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,160*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        logicalMainCalls=0;
        require(eagle_verify_signature_aura_vector(proc,ID(view.layer),&fixturePalette),@"Native animation survives a rendering interval");
        NSUInteger reverifyMainCalls=logicalMainCalls;
        require(staticMainCalls+startMainCalls+reverifyMainCalls<=14,@"Vector setup/readback uses at most 14 logical main-thread calls");
        for(NSString *phase in @[@"signature.base result=ready",@"signature.shape phase=end step=create result=ready",
            @"signature.pattern phase=end step=values result=ready",@"signature.path result=ready step=path-copy",
            @"signature.configure phase=end step=shape result=ready",@"signature.attach phase=end selector=addSublayer: result=ready"])
            require(hasCheckpoint(phase),[NSString stringWithFormat:@"Ordinary rendering checkpoint present: %@",phase]);
        printf("PASS: vector main-thread calls static=%lu start=%lu reverify=%lu total=%lu (no budget changes)\n",
            (unsigned long)staticMainCalls,(unsigned long)startMainCalls,(unsigned long)reverifyMainCalls,
            (unsigned long)(staticMainCalls+startMainCalls+reverifyMainCalls));
        CAShapeLayer *presentation=(id)shape.presentationLayer;
        CALayer *presentBody=view.layer.presentationLayer;
        require(presentation && fabs(presentation.lineDashPhase)>0.01 && fabs(presentation.lineDashPhase)<152,
            @"Native dashed stroke actually advances");
        require(!CGColorEqualToColor(presentation.strokeColor,shape.strokeColor) &&
            !CGColorEqualToColor(presentBody.backgroundColor,view.layer.backgroundColor),@"Real presentation colors change directly");
        for(int drop=1;drop<=2;drop++) {
            UIView *bad=newView(self.window);
            require(eagle_install_signature_aura_vector(proc,ID(bad.layer),bad.bounds,false,&fixturePalette),@"Failure fixture staged");
            dropAnimation=drop;
            require(!eagle_install_signature_aura_vector(proc,ID(bad.layer),bad.bounds,true,&fixturePalette),@"Denied/silently dropped motion rejected");
            dropAnimation=0;[bad removeFromSuperview];
        }
        for(const char **selector=(const char *[]){"setPath:","setStrokeColor:","addSublayer:",NULL};*selector;selector++) {
            UIView *bad=newView(self.window);dropSelector=*selector;
            BOOL staged=eagle_install_signature_aura_vector(proc,ID(bad.layer),bad.bounds,false,&fixturePalette);
            require(!staged || !eagle_install_signature_aura_vector(proc,ID(bad.layer),bad.bounds,true,&fixturePalette),@"Dropped path/color/attachment cannot report Apply");
            dropSelector=NULL;[bad removeFromSuperview];
        }
        UIView *wrongBase=newView(self.window);wrongBase.layer.backgroundColor=UIColor.blackColor.CGColor;
        require(!eagle_install_signature_aura_vector(proc,ID(wrongBase.layer),wrongBase.bounds,false,&fixturePalette),@"Incorrect common background is rejected");
        [wrongBase removeFromSuperview];
        for(const char **name=(const char *[]){"CAShapeLayer","NSKeyedUnarchiver",NULL};*name;name++) {
            UIView *bad=newView(self.window);missingClass=*name;
            require(!eagle_install_signature_aura_vector(proc,ID(bad.layer),bad.bounds,false,&fixturePalette),@"Missing native classes rejected");
            missingClass=NULL;[bad removeFromSuperview];
        }
        UIView *bad=newView(self.window);dropWrite=YES;
        require(!eagle_install_signature_aura_vector(proc,ID(bad.layer),bad.bounds,false,&fixturePalette),@"Failed path transfer rejected");
        dropWrite=NO;proc.lastCallTimedOut=YES;
        require(!eagle_install_signature_aura_vector(proc,ID(bad.layer),bad.bounds,false,&fixturePalette),@"Timeout rejected");
        proc.lastCallTimedOut=NO;proc.healthy=NO;
        require(!eagle_install_signature_aura_vector(proc,ID(bad.layer),bad.bounds,false,&fixturePalette),@"Unhealthy channel rejected");
        proc.healthy=YES;[bad removeFromSuperview];
        UIView *still=newView(self.window);reducedMotion=YES;
        require(eagle_install_signature_aura_vector(proc,ID(still.layer),still.bounds,false,&fixturePalette) &&
            eagle_install_signature_aura_vector(proc,ID(still.layer),still.bounds,true,&fixturePalette) &&
            eagle_verify_signature_aura_vector(proc,ID(still.layer),&fixturePalette),@"Reduce Motion verifies static vector");
        CAShapeLayer *stillShape=(id)eagle_signature_vector_shape(proc,ID(still.layer));
        require(still.layer.animationKeys.count==0 && stillShape.animationKeys.count==0 && still.layer.contents==nil,
            @"Reduce Motion uses native static colors, no loops or images");
        reducedMotion=NO;[still removeFromSuperview];[view removeFromSuperview];
        require(paletteColorCalls==5 && paletteCGCalls==5,@"No palette resolution repeats during stage/start/verify");
        eagle_signature_palette_leave(&fixturePalette);
        require(paletteOwnersAlive==0 && paletteReleases==5,@"Operation palette releases every owner exactly once");
        EagleSignatureVectorPalette partial={.proc=proc};
        @autoreleasepool {
            dropSelector="blackColor";
            require(!eagle_signature_palette_acquire(proc,&partial),@"Partial palette failure rejects drawing");
            dropSelector=NULL;eagle_signature_palette_leave(&partial);
        }
        require(paletteOwnersAlive==0,@"Partial palette failure releases preceding owners");
        puts("PASS: failed common setters cannot enter vector; base/shape/pattern/path/configure/attach checkpoints identify renderer phase");
        puts("PASS: operation-owned UIColor palette; UI-only dispatch; autorelease-pool lifetime; no repeated resolution; complete and partial owner cleanup");
        puts("PASS: exact production native-vector header; secure path roundtrip and 5896 containment points;5 opaque Glow colors/45 body pixels; direct CGColors and dash presentation advance;2.4s timing;Reduce Motion and denied/dropped/path/class/transfer/timeout failures;134x44 preserved; no images or video");
        fflush(stdout);exit(0);
    });
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,@"TestApp");}}
'''


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--simulator',required=True)
    args=parser.parse_args()
    verify_wiring()
    enumStart=SOURCE.index("enum {\n    EagleIslandAuraGlacier")
    enumEnd=SOURCE.index("};",enumStart)+2
    helper=SOURCE[enumStart:enumEnd]+"\n"+"\n".join(block(SOURCE,marker) for marker in (
        'static bool eagle_island_uses_photo_texture(',
        'static uint64_t eagle_island_background_color(',
    ))
    with tempfile.TemporaryDirectory(prefix='eagle-filled-vector-render-') as work:
        work=Path(work);app=work/'FilledIslandQA.app';app.mkdir()
        code=work/'Fixture.m'
        code.write_text(PREFIX+'\n'+helper+'\n'+HEADER.read_text()+'\n'+block(SOURCE,'static bool eagle_style_island_fallback_view(')+'\n'+MAIN)
        (app/'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier':'local.eagle.filled-island-qa','CFBundleExecutable':'FilledIslandQA',
            'CFBundleName':'FilledIslandQA','CFBundlePackageType':'APPL','CFBundleVersion':'2',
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
        if 'PASS: exact production native-vector header' not in result.stdout:
            raise RuntimeError(result.stdout+'\n'+result.stderr)
        print(result.stdout.strip())
        original=code.read_text()
        ui_call='eagle_island_ui_msg(proc, colorClass, names[index], 0, 0, 0, 0)'
        assert original.count(ui_call)==1
        code.write_text(original.replace(ui_call,'eagle_cached_safe_remote_msg(proc, colorClass, names[index], 0, 0, 0, 0)'))
        subprocess.run(['xcrun','clang','-target','arm64-apple-ios16.0-simulator','-isysroot',sdk,
                        '-fno-objc-arc','-fblocks',str(code),'-framework','UIKit','-framework','QuartzCore',
                        '-framework','Foundation','-framework','CoreGraphics','-lobjc','-o',str(app/'FilledIslandQA')],
                       check=True,timeout=60)
        subprocess.run(['codesign','--force','--sign','-',str(app)],check=True,capture_output=True)
        subprocess.run(['xcrun','simctl','install',args.simulator,str(app)],check=True,timeout=30)
        rejected=subprocess.run(['xcrun','simctl','launch','--console',args.simulator,'local.eagle.filled-island-qa'],
                                capture_output=True,text=True,timeout=50)
        output=rejected.stdout+'\n'+rejected.stderr
        assert 'UIColor palette getters must use the UI route' in output,output
        assert 'PASS: exact production native-vector header' not in output,output
        print('PASS: reverting the palette getter to scalar dispatch reproduces the rejected UI-route regression')
    print('PASS: native/fallback full-fill wiring and vector-only readback; local Simulator only, no Eagle engine or physical Apply')


if __name__=='__main__':main()
