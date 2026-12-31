// Local-only UIKit adapters. Production transaction helpers are inserted by the Python runner.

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

static void require(BOOL okay,NSString *message);
__TAGS__

static BOOL injectWhiteOnAttach=NO, dropPostAttachContents=NO;
static NSInteger fixtureMode,fixtureIOSMajor=27;
static UIView *currentCandidate;
static NSUInteger imageCreates,imageReleases,whiteInjections,ownedRebinds,ownedCommits,ownedRollbacks;
static uint64_t lastReboundContents;
static NSUInteger uploadAllocations,uploadFrees,imageWriteCount,maximumImageWrite;
static uint64_t firstImageWrite;
static NSMutableSet *imageOwners;
static NSMutableDictionary *imageContents;
static NSMutableSet *stringBuffers, *stringOwners, *rgbaOwners;
static NSUInteger stringAllocations,stringFrees,stringCreates,stringReleases,rgbaCreates,rgbaReleases,ownedGravityUses;
static NSValue *pointerValue(uint64_t p){return [NSValue valueWithPointer:(void *)(uintptr_t)p];}
static void imageClaim(uint64_t p){if(!p)return;require(![imageOwners containsObject:pointerValue(p)],@"Image +1 is claimed once");[imageOwners addObject:pointerValue(p)];imageCreates++;}
static void imageDrop(uint64_t p){if([imageOwners containsObject:pointerValue(p)]){[imageOwners removeObject:pointerValue(p)];[imageContents removeObjectForKey:pointerValue(p)];imageReleases++;}}
static BOOL imageOwnsContents(uint64_t cg){return [[imageContents allValues] containsObject:pointerValue(cg)];}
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
@property(nonatomic) int pid;
@property(nonatomic) BOOL healthy;
@property(nonatomic) BOOL lastCallTimedOut;
@property(nonatomic) BOOL trojanMemIsStackFallback;
- (BOOL)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)length;
@end
static void recordImageWrite(uint64_t address,size_t length);
@implementation RemoteCall
- (BOOL)remote_write:(uint64_t)address from:(const void *)bytes size:(size_t)length {
    if (!self.healthy || self.lastCallTimedOut || dropWrite || !address || !bytes) return NO;
    recordImageWrite(address,length);memcpy((void *)(uintptr_t)address,bytes,length); return YES;
}
@end
static BOOL ready(RemoteCall *p) { return p && p.healthy && !p.lastCallTimedOut; }

#include <sys/utsname.h>
#include <unistd.h>
__LIMITS__
__RUNTIME_CACHE__
static void recordImageWrite(uint64_t address,size_t length){
    imageWriteCount++;maximumImageWrite=MAX(maximumImageWrite,length);
    if(fixtureIOSMajor==27){
        require(gEagleRuntimeCache.operationDepth>0&&gEagleRuntimeCache.imageUploadBuffer==address,
            @"The image writes through the active outer operation's scratch");
        require(length<=kEagleImageUploadChunkSize,@"Each image chunk is bounded by the production scratch size");
        if(!firstImageWrite)firstImageWrite=address;
        require(address==firstImageWrite,@"All chunks reuse one transfer address for this operation");
    }
}
__BUDGET__
static bool receipt(RemoteCall *p,const char *selector){bool ok=ready(p)&&eagle_main_budget_take(p,selector);gEagleRuntimeCache.lastMainDispatchSucceeded=ok;gEagleRuntimeCache.lastMainReturnReadSucceeded=ok;return ok;}

static uint64_t localArb(RemoteCall *p,const char *name,uint64_t arg) {
    if (!ready(p)) return 0;
    if (!strcmp(name,"malloc")) {void *value=malloc((size_t)arg);if(value)uploadAllocations++;return (uint64_t)value;}
    if (!strcmp(name,"free")) {
        if(arg){
            if([stringBuffers containsObject:pointerValue(arg)]){[stringBuffers removeObject:pointerValue(arg)];stringFrees++;}
            else uploadFrees++;
            free((void *)(uintptr_t)arg);
        }return 0;
    }
    if (!strcmp(name,"objc_release")) {
        if([(id)arg isKindOfClass:FixturePaletteColor.class])paletteReleases++;
        if([stringOwners containsObject:pointerValue(arg)]){[stringOwners removeObject:pointerValue(arg)];stringReleases++;}
        if([rgbaOwners containsObject:pointerValue(arg)]){[rgbaOwners removeObject:pointerValue(arg)];rgbaReleases++;}
        imageDrop(arg);[(id)arg release];return 0;
    }
    require(NO,@"Unexpected local primitive");return 0;
}
#define RemoteArbCall(proc,function,...) localArb(proc,#function,__VA_ARGS__)
static uint64_t remote_alloc_str(RemoteCall *p,const char *text) {
    if(!ready(p)||!text)return 0;
    char *buffer=strdup(text);if(buffer){[stringBuffers addObject:pointerValue((uint64_t)buffer)];stringAllocations++;}
    return (uint64_t)buffer;
}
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
    
    BOOL allocImage=(id)o==UIImage.class&&!strcmp(name,"alloc");
    BOOL retainImage=!strcmp(name,"retain")&&[(id)o isKindOfClass:UIImage.class];
    BOOL initializingImage=!strcmp(name,"initWithData:")&&[imageOwners containsObject:pointerValue(o)];
    BOOL initializingString=!strcmp(name,"initWithUTF8String:")&&[(id)o isKindOfClass:NSString.class];
    if(!strcmp(name,"release")){
        imageDrop(o);
        if([stringOwners containsObject:pointerValue(o)]){[stringOwners removeObject:pointerValue(o)];stringReleases++;}
        if([rgbaOwners containsObject:pointerValue(o)]){[rgbaOwners removeObject:pointerValue(o)];rgbaReleases++;}
    }
    uint64_t result=((uint64_t(*)(id,SEL,uint64_t,uint64_t,uint64_t,uint64_t))objc_msgSend)((id)o,(SEL)selector,a,b,c,d);
    if(allocImage||retainImage)imageClaim(result);
    if(initializingString&&result){require(![stringOwners containsObject:pointerValue(result)],@"Each owned string has one +1 ledger entry");[stringOwners addObject:pointerValue(result)];stringCreates++;}
    if(initializingImage&&result!=o){[imageOwners removeObject:pointerValue(o)];if(result)[imageOwners addObject:pointerValue(result)];else imageReleases++;}
    if(!strcmp(name,"CGImage")&&[imageOwners containsObject:pointerValue(o)]&&result)imageContents[pointerValue(o)]=pointerValue(result);
    return result;
}
static uint64_t eagle_cached_safe_remote_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    return eagle_cached_remote_responds(p,o,s) ? remote_msg(p,o,eagle_cached_sel(p,s),a,b,c,d) : 0;
}
static uint64_t eagle_main_msg(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    require(NSThread.isMainThread,@"Main UI primitive");if(!receipt(p,s))return 0;logicalMainCalls++;
    if(!strcmp(s,"setContentsGravity:")&&fixtureIOSMajor==27&&fixtureMode!=1){
        require([stringOwners containsObject:pointerValue(a)],@"Static texture and post-attach gravity keep their +1 NSString alive through setter");ownedGravityUses++;
    }
    if(!strcmp(s,"removeFromSuperview")&&(id)o==currentCandidate&&fixtureIOSMajor==27&&fixtureMode!=1){require(imageOwners.count==1,@"Source UIImage stays owned until candidate rollback removes it");ownedRollbacks++;}
    if(dropPostAttachContents&&!strcmp(s,"setContents:")&&[(id)o isKindOfClass:CALayer.class]&&[((CALayer*)o).delegate isKindOfClass:UIView.class]&&((UIView*)((CALayer*)o).delegate).superview)return 0;
    if(!strcmp(s,"setContents:")&&[(id)o isKindOfClass:CALayer.class]&&[((CALayer*)o).delegate isKindOfClass:UIView.class]&&((UIView*)((CALayer*)o).delegate).superview&&fixtureIOSMajor==27&&fixtureMode!=1){require(imageOwnsContents(a),@"Expected CGImage owner stays alive through attached rebind");ownedRebinds++;lastReboundContents=a;}
    if(!strcmp(s,"setTag:")&&a==(uint64_t)kEagleIslandAuraTag&&(id)o==currentCandidate&&fixtureIOSMajor==27&&fixtureMode!=1){require(imageOwnsContents((uint64_t)currentCandidate.layer.contents),@"UIImage owner stays alive until candidate promotion");ownedCommits++;}

    BOOL old=fixtureUIRoute;fixtureUIRoute=YES;
    uint64_t result=eagle_cached_safe_remote_msg(p,o,s,a,b,c,d);
    if(!strcmp(s,"addSubview:")&&a&&[(id)a isKindOfClass:UIView.class]&&[(UIView*)a tag]==kEagleIslandAuraStagingTag){
        currentCandidate=(UIView*)a;
        if(injectWhiteOnAttach&&currentCandidate.layer.contents){UIGraphicsBeginImageContextWithOptions(CGSizeMake(2,2),YES,1);[UIColor.whiteColor setFill];UIRectFill(CGRectMake(0,0,2,2));UIImage *white=UIGraphicsGetImageFromCurrentImageContext();currentCandidate.layer.contents=(id)white.CGImage;UIGraphicsEndImageContext();whiteInjections++;}
    }
    fixtureUIRoute=old;return result;
}
static uint64_t eagle_main_read(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d,bool *read) {
    bool okay=eagle_cached_remote_responds(p,o,s);
    uint64_t result=okay?eagle_main_msg(p,o,s,a,b,c,d):0;
    if(read)*read=okay && ready(p) && gEagleRuntimeCache.lastMainDispatchSucceeded;return result;
}
static bool eagle_main_send(RemoteCall *p,uint64_t o,const char *s,uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    if(!ready(p)||!o)return false;
    if(!strncmp(s,"set",3))[fixtureSetterCalls addObject:[NSString stringWithUTF8String:s]];
    if(dropMainSetter && !strcmp(s,dropMainSetter))return false;
    if(!strcmp(s,"addAnimation:forKey:") && dropAnimation)return dropAnimation==2;
    eagle_main_msg(p,o,s,a,b,c,d);return ready(p) && gEagleRuntimeCache.lastMainDispatchSucceeded;
}
static bool eagle_set_remote_decimal_value(RemoteCall *p,uint64_t o,const char *k,const char *value) {
    if(!ready(p)||!o)return false;
    [(id)o setValue:[NSDecimalNumber decimalNumberWithString:[NSString stringWithUTF8String:value]]
            forKey:[NSString stringWithUTF8String:k]];return true;
}
static bool eagle_main_set_rect(RemoteCall *p,uint64_t o,const char *s,CGRect rect) {
    if(!ready(p)||!o)return false;
    if(!receipt(p,s))return false;logicalMainCalls++;
    NSMethodSignature *signature=[(id)o methodSignatureForSelector:sel_registerName(s)];
    NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];
    invocation.target=(id)o;invocation.selector=sel_registerName(s);
    [invocation setArgument:&rect atIndex:2];[invocation invoke];return ready(p);
}
static bool eagle_main_get_struct(RemoteCall *p,uint64_t o,const char *s,void *out,size_t length) {
    if(!ready(p)||!o)return false;
    if(!receipt(p,s))return false;logicalMainCalls++;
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
    if(!ready(p)||!o)return false;if(!receipt(p,s))return false;logicalMainCalls++;
    NSMethodSignature *signature=[(id)o methodSignatureForSelector:sel_registerName(s)];
    NSInvocation *invocation=[NSInvocation invocationWithMethodSignature:signature];
    invocation.target=(id)o;invocation.selector=sel_registerName(s);
    [invocation setArgument:&size atIndex:2];[invocation invoke];return ready(p);
}
static bool eagle_add_aura_rainbow(RemoteCall *p,uint64_t o,bool fill,size_t phase) {
    (void)p;(void)o;(void)fill;(void)phase;require(NO,@"Fixture never calls Rainbow");return false;
}

#define UIAccessibilityIsReduceMotionEnabled fixtureReduceMotion

#import "/Users/leonardobaptiste/Documents/Codex/Eagle-Aura-Eagle-Fix-108-112/EagleSources/EagleAdapters/AuraStudio/EagleAuraSignatureFrames.h"

#define remote_getClass eagle_cached_class
#define remote_sel eagle_cached_sel
#define eagle_safe_remote_msg eagle_cached_safe_remote_msg
#define eagle_remote_responds eagle_cached_remote_responds
static void remote_setCGRect(RemoteCall *p,uint64_t o,uint64_t sel,CGRect value){(void)p;((void(*)(id,SEL,CGRect))objc_msgSend)((id)o,(SEL)sel,value);}
static CGRect remote_getCGRect(RemoteCall *p,uint64_t o,uint64_t sel){(void)p;return ((CGRect(*)(id,SEL))objc_msgSend)((id)o,(SEL)sel);}
static bool gEagleIOS16DockRendererActive=false,gEagleIslandRainbowReady=true;
static int gEagleIslandFallbackError;
static int gEagleIslandGalleryShadowIntensity=72;
static CGFloat eagle_aura_shadow_opacity(int surface,CGFloat base){(void)surface;return base;}
static NSInteger rc_runtime_ios_major_version(void){return fixtureIOSMajor;}
static bool rc_runtime_is_ios16(void){return false;}
static bool eagle_aura_uses_iphone14_pro_geometry(void){return false;}
static bool eagle_aura_uses_iphone16_geometry(void){return false;}
static uint64_t eagle_find_island_fallback_parent(RemoteCall *p){(void)p;return 0;}
typedef struct {CGRect logicalBounds;bool displayZoomed;CGFloat xFactor,yFactor;} EagleDisplayGeometry;
static EagleDisplayGeometry eagle_display_geometry(void){return (EagleDisplayGeometry){CGRectMake(0,0,440,956),false,1,1};}
static CGRect eagle_gallery_position_rect(CGRect r,int surface){(void)surface;return r;}
static bool eagle_main_responds(RemoteCall *p,uint64_t o,const char *sel){return eagle_main_msg(p,o,"respondsToSelector:",eagle_cached_sel(p,sel),0,0,0)!=0;}
static bool eagle_island_ui_responds(RemoteCall *p,uint64_t o,const char *sel){return eagle_main_responds(p,o,sel);}
static uint64_t eagle_remote_rgba(RemoteCall *p,int r,int g,int b,CGFloat a){(void)p;return (uint64_t)[UIColor colorWithRed:r/255.0 green:g/255.0 blue:b/255.0 alpha:a];}
// The RGBA constructor itself has a separate production fixture. This local
// adapter preserves its new +1 return contract for the static transaction.
static uint64_t eagle_aura_owned_rgba(RemoteCall *p,int r,int g,int b,CGFloat a){
    if(!ready(p))return 0;
    uint64_t color=(uint64_t)[[UIColor alloc] initWithRed:r/255.0 green:g/255.0 blue:b/255.0 alpha:a];
    if(color){[rgbaOwners addObject:pointerValue(color)];rgbaCreates++;}
    return color;
}
static uint64_t eagle_dock_palette_color(RemoteCall *p,int r,int g,int b){return eagle_remote_rgba(p,r,g,b,1);}
static bool eagle_install_island_live_texture(RemoteCall *p,uint64_t l,bool a){(void)p;(void)l;(void)a;return false;}
static bool eagle_verify_island_live_animation(RemoteCall *p,uint64_t l){(void)p;(void)l;return false;}
static bool eagle_start_verified_island_pulse(RemoteCall *p,uint64_t v,uint64_t l){(void)p;(void)v;(void)l;return false;}

__PRODUCTION__
static void coloredContents(UIView *view,NSString *label) {
    CGImageRef image=(CGImageRef)view.layer.contents;
    require(image&&CFGetTypeID(image)==CGImageGetTypeID(),@"Gallery contents is a real CGImage");
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image);
    require(width==1200&&height==500,@"Committed content has the original artwork dimensions");
    unsigned char *pixels=calloc(width*height,4);CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap=CGBitmapContextCreate(pixels,width,height,8,width*4,space,kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    require(bitmap!=NULL,@"Color verification allocates its bitmap");
    CGContextDrawImage(bitmap,CGRectMake(0,0,width,height),image);
    size_t visible=0,colored=0;
    for(size_t n=0;n<width*height;n++){unsigned char *p=pixels+n*4;if(p[3]>128){visible++;if(p[0]<225||p[1]<225||p[2]<225)colored++;}}
    require(visible>200000&&colored>visible*0.90,@"Committed image contains the colorful theme, not a white placeholder");
    printf("PIXELS %s visible=%zu colored=%zu\n",label.UTF8String,visible,colored);
    CGContextRelease(bitmap);CGColorSpaceRelease(space);free(pixels);
}

static void resetTransaction(int mode) {
    require(imageOwners.count==0&&imageCreates==imageReleases,@"Every previous +1 image was released exactly once");
    require(!gEagleRuntimeCache.operationDepth&&!gEagleRuntimeCache.imageUploadBuffer&&uploadAllocations==uploadFrees,
        @"The previous operation released its shared scratch before the next apply");
    require(stringBuffers.count==0&&stringOwners.count==0&&rgbaOwners.count==0&&stringAllocations==stringFrees&&stringCreates==stringReleases&&rgbaCreates==rgbaReleases,
        @"Every preceding +1 string/color and C-string buffer was released");
    memset(&gEagleRuntimeCache,0,sizeof(gEagleRuntimeCache));
    fixtureMode=mode;currentCandidate=nil;logicalMainCalls=0;
    imageCreates=imageReleases=whiteInjections=ownedRebinds=ownedCommits=ownedRollbacks=0;lastReboundContents=0;
    uploadAllocations=uploadFrees=imageWriteCount=maximumImageWrite=0;firstImageWrite=0;
    stringAllocations=stringFrees=stringCreates=stringReleases=rgbaCreates=rgbaReleases=ownedGravityUses=0;
    injectWhiteOnAttach=dropPostAttachContents=NO;dropMainSetter=NULL;
    [fixtureCheckpoints removeAllObjects];[fixtureSetterCalls removeAllObjects];
}

static void checkFinished(BOOL okay) {
    printf("TRANSACTION ios=%ld mode=%ld ok=%d error=%d normal=%u critical=%u cleanup=%u owners=%lu/%lu rebinds=%lu\n",
        (long)fixtureIOSMajor,(long)fixtureMode,okay,gEagleIslandFallbackError,
        gEagleRuntimeCache.mainCallCount,gEagleRuntimeCache.criticalCallCount,gEagleRuntimeCache.cleanupCallCount,
        (unsigned long)imageCreates,(unsigned long)imageReleases,(unsigned long)ownedRebinds);
    require(gEagleRuntimeCache.mainCallCount<=kEagleMainCallLimit&&
        gEagleRuntimeCache.criticalCallCount<=kEagleCriticalCallLimit&&
        gEagleRuntimeCache.cleanupCallCount<=kEagleCleanupCallLimit&&
        !gEagleRuntimeCache.budgetExceeded&&!gEagleRuntimeCache.criticalBudgetExceeded&&!gEagleRuntimeCache.cleanupBudgetExceeded,
        @"Transaction and rollback remain within the production 180/64/64 budgets");
    require(!gEagleRuntimeCache.criticalDepth&&!gEagleRuntimeCache.cleanupDepth,@"Every budget scope unwinds");
    require(imageOwners.count==0&&imageContents.count==0&&imageCreates==imageReleases,
        @"Image ownership balances after both commit and rollback");
    require(stringBuffers.count==0&&stringOwners.count==0&&rgbaOwners.count==0&&stringAllocations==stringFrees&&stringCreates==stringReleases&&rgbaCreates==rgbaReleases,
        @"All owned gravity/key strings, palette colors and transport string buffers balance at commit/rollback");
    require(!gEagleRuntimeCache.operationDepth&&!gEagleRuntimeCache.imageUploadBuffer&&uploadAllocations==uploadFrees,
        @"The production operation scope releases the shared scratch after both commit and rollback");
    if(fixtureMode!=1)require(uploadAllocations==1&&imageWriteCount>0,
        @"One image upload uses exactly one temporary buffer allocation");
    if(fixtureIOSMajor==27)require(maximumImageWrite<=kEagleImageUploadChunkSize,@"Gallery writes stay within the64KiB upload chunk bound");
    printf("UPLOAD chunks=%lu maximumWrite=%lu buffers=%lu/%lu\n",(unsigned long)imageWriteCount,
        (unsigned long)maximumImageWrite,(unsigned long)uploadAllocations,(unsigned long)uploadFrees);
    printf("OWNED gravityUses=%lu strings=%lu/%lu stringBuffers=%lu/%lu colors=%lu/%lu\n",(unsigned long)ownedGravityUses,
        (unsigned long)stringCreates,(unsigned long)stringReleases,(unsigned long)stringAllocations,(unsigned long)stringFrees,
        (unsigned long)rgbaCreates,(unsigned long)rgbaReleases);
}

static BOOL runTransaction(RemoteCall *proc,uint64_t parent,uint64_t color,int mode){
    EagleRuntimeOperationScope scope __attribute__((cleanup(eagle_runtime_operation_leave)))=
        eagle_runtime_operation_enter(proc);
    (void)scope;
    return eagle_install_island_decoration(proc,parent,color,color,mode,false);
}

static UIView *applyOkay(RemoteCall *proc,UIWindow *window,int mode,BOOL white) {
    resetTransaction(mode);injectWhiteOnAttach=white;
    UIView *previous=[[window viewWithTag:kEagleIslandAuraTag] retain];
    UIColor *color=mode==1?UIColor.whiteColor:UIColor.systemRedColor;
    BOOL okay=runTransaction(proc,ID(window),ID(color),mode);
    checkFinished(okay);require(okay,@"The full production transaction commits its requested theme");
    UIView *committed=[window viewWithTag:kEagleIslandAuraTag];
    require(committed&&committed!=previous&&committed.superview==window,@"A distinct candidate replaces its predecessor");
    require(!previous||previous.superview==nil,@"The previous view is retired after verified promotion");
    require(![window viewWithTag:kEagleIslandAuraStagingTag]&&![window viewWithTag:kEagleIslandAuraRollbackTag],@"Successful apply leaves no staging or rollback views");
    if(mode!=1){
        coloredContents(committed,[NSString stringWithFormat:@"mode %d",mode]);
        require(imageCreates==1&&imageReleases==1,@"One source UIImage +1 transfers through each Gallery apply");
        if(fixtureIOSMajor==27){
            require(ownedGravityUses==2,@"Static content install and attached rebind both use a live +1 gravity string");
            require(ownedRebinds==1&&ownedCommits==1&&lastReboundContents==(uint64_t)committed.layer.contents,
                @"The owned expected CGImage survives attachment, rebinding and promotion with exact identity");
            if(white)require(whiteInjections==1,@"The wrong white image was injected before being repaired");
        }else require(!ownedRebinds&&!ownedCommits,@"Earlier iOS retains its original presentation path");
    }
    [previous release];return committed;
}

static void checkRejected(RemoteCall *proc,UIWindow *window,const char *setter,BOOL dropRebind) {
    resetTransaction(10);injectWhiteOnAttach=YES;dropPostAttachContents=dropRebind;dropMainSetter=setter;
    UIView *previous=[[window viewWithTag:kEagleIslandAuraTag] retain];
    id previousContents=[previous.layer.contents retain];
    BOOL okay=runTransaction(proc,ID(window),ID(UIColor.systemRedColor),10);
    checkFinished(okay);require(!okay,@"A dropped content/layout setter cannot report Gallery success");
    require(previous&&[window viewWithTag:kEagleIslandAuraTag]==previous&&previous.superview==window&&previous.layer.contents==previousContents,
        @"Rejected Gallery preserves the previous exact view and artwork");
    require(![window viewWithTag:kEagleIslandAuraStagingTag]&&![window viewWithTag:kEagleIslandAuraRollbackTag],
        @"Rejected Gallery removes only its candidate and leaves no ambiguous tags");
    if(dropRebind){require(whiteInjections==1&&ownedRollbacks==1&&gEagleIslandFallbackError==-12,
        @"A persistent dropped repair returns verified rollback, never a white success");}
    coloredContents(previous,@"preserved predecessor");
    [previousContents release];[previous release];
    dropMainSetter=NULL;dropPostAttachContents=injectWhiteOnAttach=NO;
}

@interface IslandGalleryQA:UIResponder<UIApplicationDelegate>
@property(nonatomic,retain) UIWindow *window;
@end
@implementation IslandGalleryQA
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application;(void)options;
    self.window=[[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds]autorelease];
    self.window.rootViewController=[[[UIViewController alloc]init]autorelease];[self.window makeKeyAndVisible];
    dispatch_async(dispatch_get_main_queue(),^{[self run];});return YES;
}
- (void)run {
    fixtureCheckpoints=[NSMutableArray new];fixtureSetterCalls=[NSMutableArray new];
    imageOwners=[NSMutableSet new];imageContents=[NSMutableDictionary new];
    stringBuffers=[NSMutableSet new];stringOwners=[NSMutableSet new];rgbaOwners=[NSMutableSet new];
    RemoteCall *proc=[RemoteCall new];proc.healthy=YES;
    // No clearing between calls: every style must replace the real prior pair.
    const int modes[]={1,9,10,9,8,11,12,13,14,32,33,34};
    for(unsigned n=0;n<sizeof(modes)/sizeof(modes[0]);n++)applyOkay(proc,self.window,modes[n],NO);
    applyOkay(proc,self.window,9,YES);
    checkRejected(proc,self.window,NULL,YES);
    applyOkay(proc,self.window,10,NO);
    checkRejected(proc,self.window,"setContents:",NO);
    checkRejected(proc,self.window,"setContentsGravity:",NO);
    checkRejected(proc,self.window,"layoutIfNeeded",NO);
    fixtureIOSMajor=26;applyOkay(proc,self.window,9,NO);fixtureIOSMajor=27;
    UIView *final=[applyOkay(proc,self.window,10,NO) retain];
    id expected=[final.layer.contents retain];[self.window layoutIfNeeded];[CATransaction flush];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        require(final.layer.contents==expected,@"Exact content identity survives a natural UIKit layout/commit");
        coloredContents(final,@"after natural runloop");
        [final setNeedsLayout];[final layoutIfNeeded];[final setNeedsDisplay];[final.layer displayIfNeeded];[CATransaction flush];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            require(final.layer.contents==expected,@"Exact identity survives explicit display and another runloop");
            coloredContents(final,@"after display runloop");
            puts("PASS: full static Island Gallery sequential replacement, white-content repair, dropped-setter rollback, balanced owner lifetime, exact content identity/pixels, layout/runloop persistence and production 180/64/64 budgets; local UIKit only");
            fflush(stdout);exit(0);
        });
    });
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,@"IslandGalleryQA");}}
