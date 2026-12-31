#!/usr/bin/env python3
"""Run exact Dock Gallery transactions and the production halo generator.

Reuses the complete local UIKit suite, including real reapplications. The halo,
overlay and transaction come from production. The process transport is local,
and the static Gallery transfer uses the existing Bubblegum PNG; it does not
test a kernel engine, a physical SpringBoard, or downloaded animation frames.
"""
from pathlib import Path

import verify_aura_dock_filled_styles as fixture


ROOT = Path(__file__).resolve().parents[1]
HALO_HEADER = ROOT / "EagleSources/views/new/DockGalleryGlow.h"
ASSET = ROOT / "EagleSources/other/media.xcassets/DockGalleryBubblegum.imageset/DockGalleryBubblegum.png"


def replace_once(text: str, before: str, after: str) -> str:
    assert text.count(before) == 1, f"fixture seam changed: {before}"
    return text.replace(before, after, 1)


GALLERY_TESTS = r'''
static void galleryHaloPixels(UIImage *image,double width,double height) {
    require(image.CGImage!=nil,@"Admitted Gallery geometry produces a real halo image");
    size_t pixelsWide=(size_t)ceil((width+112)*3),pixelsHigh=(size_t)ceil((height+112)*3);
    require(CGImageGetWidth(image.CGImage)==pixelsWide&&CGImageGetHeight(image.CGImage)==pixelsHigh&&image.scale==3,
        @"Halo keeps the same56pt transparent padding and3x raster geometry");
    NSData *bytes=[(NSData *)CGDataProviderCopyData(CGImageGetDataProvider(image.CGImage)) autorelease];
    const uint8_t *rgba=bytes.bytes;
    size_t center=(pixelsHigh/2)*CGImageGetBytesPerRow(image.CGImage)+(pixelsWide/2)*4;
    require(rgba[3]==0&&rgba[center]==255&&rgba[center+1]==59&&rgba[center+2]==48&&rgba[center+3]==255,
        @"Old and enlarged halo canvases keep transparent corners and the requested opaque center color");
}
static bool galleryContainsColor(CGImageRef image) {
    if(!image)return false;
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image);
    NSMutableData *data=[NSMutableData dataWithLength:width*height*4];
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap=CGBitmapContextCreate(data.mutableBytes,width,height,8,width*4,space,
        kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    require(bitmap!=NULL,@"Gallery pixel verification allocates a bounded bitmap");
    CGContextDrawImage(bitmap,CGRectMake(0,0,width,height),image);
    const uint8_t *rgba=data.bytes;bool colored=false;
    for(size_t i=0;i<width*height&&!colored;i++) {
        int maximum=MAX(rgba[i*4],MAX(rgba[i*4+1],rgba[i*4+2]));
        int minimum=MIN(rgba[i*4],MIN(rgba[i*4+1],rgba[i*4+2]));
        colored=rgba[i*4+3]>128&&maximum-minimum>20;
    }
    CGContextRelease(bitmap);CGColorSpaceRelease(space);return colored;
}
static void checkGalleryHaloGeometry(void) {
    const CGSize admitted[]={{363,102.333333},{391,98},{438,127},
        {248,48},{248,178},{598,48},{598,178},
        {160,24},{160,180},{600,24},{600,180}};
    for(size_t i=0;i<sizeof(admitted)/sizeof(admitted[0]);i++) {
        @autoreleasepool {
        UIImage *image=eagle_dock_gallery_glow_image(255,59,48,admitted[i].width,admitted[i].height);
        galleryHaloPixels(image,admitted[i].width,admitted[i].height);
        }
    }
    const CGSize rejected[]={{159.999,100},{600.001,100},{400,23.999},{400,180.001},
        {NAN,100},{400,NAN},{INFINITY,100},{400,INFINITY},{-INFINITY,100},{400,-INFINITY},{0,0}};
    for(size_t i=0;i<sizeof(rejected)/sizeof(rejected[0]);i++)
        require(eagle_dock_gallery_glow_image(255,59,48,rejected[i].width,rejected[i].height)==nil,
            @"Invalid, non-finite or out-of-range Gallery geometry is rejected");
    puts("PASS: real Gallery halo measured160..600x24..180 limits, all earlier admitted sizes including438x127, and invalid/non-finite limits");
}
static bool gallerySameRect(CGRect actual,CGRect expected) {
    return fabs(actual.origin.x-expected.origin.x)<=.0001&&fabs(actual.origin.y-expected.origin.y)<=.0001&&
        fabs(actual.size.width-expected.size.width)<=.0001&&fabs(actual.size.height-expected.size.height)<=.0001;
}
static void galleryResetBudget(void) {
    require(!criticalActive&&!cleanupActive,@"The previous Gallery scope has closed");
    normalCalls=cleanupCalls=scalarCalls=mutationCalls=criticalCalls=0;
    mainViewCreates=mainRectWrites=directRectWrites=0;
    gEagleRuntimeCache.budgetExceeded=false;gEagleRuntimeCache.cleanupBudgetExceeded=false;
    gEagleRuntimeCache.criticalBudgetExceeded=false;
}
static void checkIOS27Gallery(RemoteCall *proc,UIView *host,UIView *icons) {
    checkGalleryHaloGeometry();
    UIImage *asset=[UIImage imageNamed:@"DockGalleryBubblegum"];
    require(asset.CGImage&&galleryContainsColor(asset.CGImage),@"The existing Gallery PNG loads and contains colored pixels");
    fixtureIOSMajor=27;
    require([host isKindOfClass:FixtureDock.class]&&[(FixtureDock*)host dockListView]==icons&&
        [icons isKindOfClass:SBIconListView.class],@"The fixture exposes a real native-style Dock icon-list getter and class");
    galleryResetBudget();
    EagleAuraDockMaterial initialMaterial=eagle_aura_dock_material(proc,ID(host));
    require(initialMaterial.verified,@"Gallery begins with a real measured stock material");
    UIView *stockMaterial=(UIView*)initialMaterial.material,*stockOwner=(UIView*)initialMaterial.owner;
    CGRect oldHostFrame=host.frame,oldHostBounds=host.bounds,oldIconFrame=icons.frame;
    CGFloat oldIconPlane=icons.layer.zPosition;
    BOOL oldIconHidden=icons.isHidden;
    CGFloat oldIconAlpha=icons.alpha;
    float oldIconOpacity=icons.layer.opacity;
    id oldIconContents=[icons.layer.contents retain];
    NSArray *oldIconChildren=[icons.subviews copy];
    CGRect oldMaterialFrame=stockMaterial.frame;
    CGFloat oldMaterialRadius=stockMaterial.layer.cornerRadius;
    CGFloat oldMaterialPlane=stockMaterial.layer.zPosition;
    NSString *oldMaterialCurve=[stockMaterial.layer.cornerCurve copy];
    BOOL oldHostClipping=host.clipsToBounds,oldHostMasking=host.layer.masksToBounds;
    BOOL oldOwnerClipping=stockOwner.clipsToBounds,oldMaterialMasking=stockMaterial.layer.masksToBounds;
    int oldIntensity=gEagleDockGalleryIntensity;
    const CGSize sizes[]={{393,100},{428,129},{440,129}};
    const CGRect materialRects[]={{15,-3,363,102.333333},{16,8,396,98},{14,3,412,104}};
    const CGFloat materialRadii[]={40,35,37};
    const CGFloat iconPlanes[]={-4,0,2.5};
    const int intensities[]={0,50,50,100,100,72};
    const int modes[]={15,15,38,15,39,15};
    for(size_t scenario=0;scenario<sizeof(sizes)/sizeof(sizes[0]);scenario++) {
        clearOwned(host);
        host.frame=CGRectMake(0,4,sizes[scenario].width,sizes[scenario].height);icons.frame=host.bounds;
        icons.layer.zPosition=iconPlanes[scenario];
        stockMaterial.frame=[host convertRect:materialRects[scenario] toView:stockOwner];
        stockMaterial.layer.cornerRadius=materialRadii[scenario];
        stockMaterial.layer.zPosition=MIN((CGFloat)0,iconPlanes[scenario]-1);
        stockMaterial.layer.cornerCurve=scenario==1?kCACornerCurveCircular:kCACornerCurveContinuous;
        galleryResetBudget();
        EagleAuraDockMaterial measured=eagle_aura_dock_material(proc,ID(host));
        require(measured.verified&&gallerySameRect(measured.geometry.frame,materialRects[scenario])&&
            measured.geometry.cornerRadius==materialRadii[scenario],@"The native material may be smaller and offset inside its enclosing Dock");
        for(size_t step=0;step<sizeof(modes)/sizeof(modes[0]);step++) {
            NSArray *before=[host.subviews copy];
            UIView *oldOutline=[host viewWithTag:kEagleDockAuraTag];
            UIView *oldGlow=[host viewWithTag:kEagleDockAuraGlowTag];
            galleryResetBudget();gEagleDockGalleryIntensity=intensities[step];
            int mode=modes[step];UIColor *color=mode==15?UIColor.whiteColor:UIColor.systemRedColor;
            int result=eagle_aura_apply_dock_ios26(proc,ID(host),ID(color),ID(color),mode,255,59,48);
            printf("iOS27 Gallery bounds=%.0fx%.0f step=%zu mode=%d result=%d main=%lu/180 critical=%lu/64\n",
                sizes[scenario].width,sizes[scenario].height,step,mode,result,(unsigned long)normalCalls,(unsigned long)criticalCalls);
            require(result==1&&!gEagleRuntimeCache.budgetExceeded&&!gEagleRuntimeCache.criticalBudgetExceeded&&
                normalCalls<=180&&criticalCalls<=64&&!criticalActive&&!cleanupActive,
                @"Gallery first application, reapplication and replacement from Glow/Rainbow must commit within existing limits");
            UIView *outline=[host viewWithTag:kEagleDockAuraTag];UIView *glow=[host viewWithTag:kEagleDockAuraGlowTag];
            require(oldOutline.superview==nil&&oldGlow.superview==nil&&mainViewCreates==2&&directRectWrites==0,
                @"Gallery replacement retires the actual previous pair and uses UIKit on main");
            checkIOS27OwnedPair(host,1);
            require(fabs(outline.layer.zPosition-iconPlanes[scenario])<=.0001&&
                fabs(glow.layer.zPosition-iconPlanes[scenario])<=.0001&&
                [host.subviews indexOfObject:glow]<[host.subviews indexOfObject:outline]&&
                [host.subviews indexOfObject:outline]<[host.subviews indexOfObject:icons],
                @"Both decoration layers share the measured native icon plane and are inserted below its UIView anchor");
            NSArray<CALayer *> *nativeLayerOrder=host.layer.sublayers;
            NSUInteger glowLayerIndex=[nativeLayerOrder indexOfObject:glow.layer];
            NSUInteger outlineLayerIndex=[nativeLayerOrder indexOfObject:outline.layer];
            NSUInteger iconLayerIndex=[nativeLayerOrder indexOfObject:icons.layer];
            require(glow.layer.superlayer==host.layer&&outline.layer.superlayer==host.layer&&
                icons.layer.superlayer==host.layer&&glowLayerIndex!=NSNotFound&&
                outlineLayerIndex!=NSNotFound&&iconLayerIndex!=NSNotFound&&
                glowLayerIndex<outlineLayerIndex&&outlineLayerIndex<iconLayerIndex,
                @"The actual Core Animation sibling order also keeps the glow and artwork behind native icons");
            if(mode==15) {
                require(gallerySameRect(outline.frame,measured.geometry.frame)&&
                    gallerySameRect(glow.frame,CGRectInset(measured.geometry.frame,-56,-56)),
                    @"Artwork follows the measured native material while only the halo includes its56pt padding");
                require(outline.layer.cornerRadius==measured.geometry.cornerRadius&&
                    [outline.layer.cornerCurve isEqual:stockMaterial.layer.cornerCurve]&&outline.layer.masksToBounds,
                    @"The artwork uses the measured material radius and native cornercurve");
                require(outline.layer.borderWidth==0&&outline.layer.shadowOpacity==0&&
                    glow.layer.borderWidth==0&&glow.layer.shadowOpacity==0&&glow.layer.shadowRadius==0&&
                    glow.layer.cornerRadius==0&&!glow.layer.masksToBounds,
                    @"Gallery has no residual white border, CA shadow or rounded halo-canvas mask");
                require([outline.layer.contentsGravity isEqual:kCAGravityResizeAspectFill]&&
                    [glow.layer.contentsGravity isEqual:kCAGravityResize]&&
                    fabs(glow.alpha-intensities[step]/100.0)<=.0001,
                    @"Artwork preserves aspect, the padded halo is unstretched and its alpha follows the selected intensity");
                CGImageRef artwork=(CGImageRef)outline.layer.contents,halo=(CGImageRef)glow.layer.contents;
                require(artwork&&halo&&CGImageGetWidth(artwork)==CGImageGetWidth(asset.CGImage)&&
                    CGImageGetHeight(artwork)==CGImageGetHeight(asset.CGImage)&&galleryContainsColor(artwork)&&galleryContainsColor(halo),
                    @"Both committed layers contain the real colored artwork and halo instead of a blank/white image");
                require(CGImageGetWidth(halo)==(size_t)ceil((measured.geometry.frame.size.width+112)*3)&&
                    CGImageGetHeight(halo)==(size_t)ceil((measured.geometry.frame.size.height+112)*3),
                    @"Installed halo pixels correspond exactly to the measured material and transparent padding");
            }
            require(gallerySameRect(stockMaterial.frame,[host convertRect:materialRects[scenario] toView:stockOwner])&&
                stockMaterial.layer.cornerRadius==materialRadii[scenario]&&
                stockMaterial.layer.zPosition==MIN((CGFloat)0,iconPlanes[scenario]-1)&&
                host.clipsToBounds==oldHostClipping&&host.layer.masksToBounds==oldHostMasking&&
                stockOwner.clipsToBounds==oldOwnerClipping&&stockMaterial.layer.masksToBounds==oldMaterialMasking,
                @"Gallery preserves native material geometry and all stock clipping settings");
            require([(FixtureDock*)host dockListView]==icons&&icons.superview==host&&
                icons.layer.zPosition==iconPlanes[scenario]&&icons.isHidden==oldIconHidden&&
                icons.alpha==oldIconAlpha&&icons.layer.opacity==oldIconOpacity&&
                icons.layer.contents==oldIconContents&&[icons.subviews isEqualToArray:oldIconChildren],
                @"Gallery does not hide, fade, repaint, reparent or rearrange the system icon list");
            [before release];
        }
    }
    clearOwned(host);host.frame=oldHostFrame;host.bounds=oldHostBounds;icons.frame=oldIconFrame;
    icons.layer.zPosition=oldIconPlane;[oldIconContents release];[oldIconChildren release];
    stockMaterial.frame=oldMaterialFrame;stockMaterial.layer.cornerRadius=oldMaterialRadius;
    stockMaterial.layer.zPosition=oldMaterialPlane;
    stockMaterial.layer.cornerCurve=oldMaterialCurve;[oldMaterialCurve release];
    gEagleDockGalleryIntensity=oldIntensity;fixtureIOSMajor=18;
    puts("PASS: exact iOS27 measured-material Gallery15 at393x100/428x129/440x129; first/reapply/Glow/Rainbow replacement; native frame/radius/curve, native icon planes -4/0/2.5 with UIView and CA anchor ordering, icon state, padded halo, intensity and stock clips preserved; local transport only");
}
static void checkIOS27GallerySharedBackground(RemoteCall *proc,UIView *fixtureParent) {
    UIImage *asset=[UIImage imageNamed:@"DockGalleryBubblegum"];
    require(asset.CGImage&&galleryContainsColor(asset.CGImage),@"Shared-background Gallery uses the same real colored PNG");
    int oldIntensity=gEagleDockGalleryIntensity;
    const CGSize sizes[]={{402,116},{428,129}};
    const CGRect materialRects[]={{14.667,-2.667,372.333,103.667},{16,8,396,98}};
    const CGFloat radii[]={39,35},backgroundPlanes[]={0,-4},iconPlanes[]={0,2.5};
    const int modes[]={15,15,38,15,39,15};
    const int intensities[]={0,50,50,100,100,72};
    for(size_t scenario=0;scenario<sizeof(sizes)/sizeof(sizes[0]);scenario++) {
        fixtureIOSMajor=27;
        FixtureDock *dock=[[[FixtureDock alloc] initWithFrame:CGRectMake(0,0,sizes[scenario].width,sizes[scenario].height)] autorelease];
        UIView *background=[[[UIView alloc] initWithFrame:materialRects[scenario]] autorelease];
        SBDockIconListView *icons=[[[SBDockIconListView alloc] initWithFrame:background.bounds] autorelease];
        UIView *stockIcon=[[[UIView alloc] initWithFrame:CGRectMake(24,20,48,48)] autorelease];
        stockIcon.backgroundColor=UIColor.systemYellowColor;stockIcon.tag=1001;
        [icons addSubview:stockIcon];[background addSubview:icons];[dock addSubview:background];
        dock.backgroundView=background;dock.dockListView=icons;
        background.layer.cornerRadius=radii[scenario];
        background.layer.cornerCurve=scenario?kCACornerCurveCircular:kCACornerCurveContinuous;
        background.layer.zPosition=backgroundPlanes[scenario];
        background.clipsToBounds=YES;
        background.backgroundColor=UIColor.systemGrayColor;
        background.layer.contents=(id)asset.CGImage;
        icons.layer.zPosition=iconPlanes[scenario];
        icons.layer.contents=(id)asset.CGImage;
        [fixtureParent addSubview:dock];
        NSArray *nativeIconChildren=[icons.subviews copy];
        id nativeBackgroundContents=background.layer.contents,nativeIconContents=icons.layer.contents;
        UIColor *nativeBackgroundColor=background.backgroundColor;
        CGFloat nativeBackgroundAlpha=background.alpha,nativeIconAlpha=icons.alpha;
        BOOL nativeBackgroundHidden=background.isHidden,nativeIconHidden=icons.isHidden;
        float nativeBackgroundOpacity=background.layer.opacity,nativeIconOpacity=icons.layer.opacity;
        CGRect nativeBackgroundFrame=background.frame,nativeIconFrame=icons.frame;
        NSString *nativeCurve=[background.layer.cornerCurve copy];
        galleryResetBudget();
        EagleAuraDockMaterial measured=eagle_aura_dock_material(proc,ID(dock));
        require(measured.verified&&measured.material==ID(background)&&measured.owner==ID(dock)&&
            gallerySameRect(measured.geometry.frame,materialRects[scenario])&&
            measured.geometry.cornerRadius==radii[scenario],
            @"The physical-style shared background is measured directly while its icon list remains a child");
        UIView *legacyOutline=nil,*legacyGlow=nil;
        oldPair(dock,&legacyOutline,&legacyGlow);
        for(size_t step=0;step<sizeof(modes)/sizeof(modes[0]);step++) {
            NSArray *beforeDock=[dock.subviews copy],*beforeBackground=[background.subviews copy];
            UIView *oldOutline=[dock viewWithTag:kEagleDockAuraTag],*oldGlow=[dock viewWithTag:kEagleDockAuraGlowTag];
            galleryResetBudget();gEagleDockGalleryIntensity=intensities[step];
            int mode=modes[step];UIColor *color=mode==15?UIColor.whiteColor:UIColor.systemRedColor;
            int result=eagle_aura_apply_dock_ios26(proc,ID(dock),ID(color),ID(color),mode,255,59,48);
            printf("iOS27 Gallery split bounds=%.0fx%.0f step=%zu mode=%d result=%d main=%lu/180 critical=%lu/64 cleanup=%lu/64\n",
                sizes[scenario].width,sizes[scenario].height,step,mode,result,
                (unsigned long)normalCalls,(unsigned long)criticalCalls,(unsigned long)cleanupCalls);
            require(result==1&&!gEagleRuntimeCache.budgetExceeded&&!gEagleRuntimeCache.criticalBudgetExceeded&&
                !gEagleRuntimeCache.cleanupBudgetExceeded&&normalCalls<=180&&criticalCalls<=64&&cleanupCalls<=64&&
                !criticalActive&&!cleanupActive,@"Shared-background Gallery and replacements commit within the original budgets");
            UIView *outline=[background viewWithTag:kEagleDockAuraTag],*glow=[dock viewWithTag:kEagleDockAuraGlowTag];
            require(outline&&glow&&outline.superview==background&&glow.superview==dock&&
                oldOutline.superview==nil&&oldGlow.superview==nil&&mainViewCreates==2&&directRectWrites==0,
                @"Legacy and split predecessors retire while new artwork and halo use their separate native hosts");
            NSUInteger counts[6]={0};
            for(UIView *parent in @[dock,background])for(UIView *view in parent.subviews)
                if(view.tag>=0xEA725&&view.tag<=0xEA72A)counts[view.tag-0xEA725]++;
            require(counts[0]==1&&counts[1]==1&&!counts[2]&&!counts[3]&&!counts[4]&&!counts[5]&&
                dock.subviews.count==2&&background.subviews.count==2,
                @"Both native hosts contain one exact owned pair without legacy, staging or rollback duplicates");
            require(gallerySameRect(outline.frame,background.bounds)&&
                fabs(outline.layer.zPosition-iconPlanes[scenario])<=.0001&&
                fabs(glow.layer.zPosition-backgroundPlanes[scenario])<=.0001&&
                [background.subviews indexOfObject:outline]<[background.subviews indexOfObject:icons]&&
                [dock.subviews indexOfObject:glow]<[dock.subviews indexOfObject:background],
                @"Artwork uses background coordinates below icons; the halo uses the Dock plane below that background");
            NSArray *backgroundLayers=background.layer.sublayers,*dockLayers=dock.layer.sublayers;
            require(outline.layer.superlayer==background.layer&&glow.layer.superlayer==dock.layer&&
                [backgroundLayers indexOfObject:outline.layer]<[backgroundLayers indexOfObject:icons.layer]&&
                [dockLayers indexOfObject:glow.layer]<[dockLayers indexOfObject:background.layer],
                @"Both actual Core Animation sibling orders preserve the native icon branch");
            if(mode==15) {
                require(gallerySameRect(glow.frame,CGRectInset(measured.geometry.frame,-56,-56))&&
                    outline.layer.cornerRadius==radii[scenario]&&[outline.layer.cornerCurve isEqual:nativeCurve]&&
                    outline.layer.masksToBounds&&glow.layer.cornerRadius==0&&!glow.layer.masksToBounds&&
                    outline.layer.borderWidth==0&&outline.layer.shadowOpacity==0&&
                    glow.layer.borderWidth==0&&glow.layer.shadowOpacity==0&&glow.layer.shadowRadius==0,
                    @"Gallery keeps measured native rounding and the unclipped padded halo in their own coordinate systems");
                require([outline.layer.contentsGravity isEqual:kCAGravityResizeAspectFill]&&
                    [glow.layer.contentsGravity isEqual:kCAGravityResize]&&
                    fabs(glow.alpha-intensities[step]/100.0)<=.0001,
                    @"The split Gallery retains aspect, halo mapping and the selected0/50/100/72 intensity");
                CGImageRef artwork=(CGImageRef)outline.layer.contents,halo=(CGImageRef)glow.layer.contents;
                require(artwork&&halo&&CGImageGetWidth(artwork)==CGImageGetWidth(asset.CGImage)&&
                    CGImageGetHeight(artwork)==CGImageGetHeight(asset.CGImage)&&galleryContainsColor(artwork)&&galleryContainsColor(halo)&&
                    CGImageGetWidth(halo)==(size_t)ceil((measured.geometry.frame.size.width+112)*3)&&
                    CGImageGetHeight(halo)==(size_t)ceil((measured.geometry.frame.size.height+112)*3),
                    @"Both split layers retain real colored pixels and exact measured halo raster dimensions");
            }
            require(dock.backgroundView==background&&dock.dockListView==icons&&background.superview==dock&&icons.superview==background&&
                gallerySameRect(background.frame,nativeBackgroundFrame)&&gallerySameRect(icons.frame,nativeIconFrame)&&
                background.layer.cornerRadius==radii[scenario]&&[background.layer.cornerCurve isEqual:nativeCurve]&&
                background.layer.zPosition==backgroundPlanes[scenario]&&icons.layer.zPosition==iconPlanes[scenario]&&
                background.clipsToBounds&&background.layer.masksToBounds&&!dock.clipsToBounds&&!dock.layer.masksToBounds&&
                background.layer.contents==nativeBackgroundContents&&icons.layer.contents==nativeIconContents&&
                background.backgroundColor==nativeBackgroundColor&&[icons.subviews isEqualToArray:nativeIconChildren]&&
                background.alpha==nativeBackgroundAlpha&&icons.alpha==nativeIconAlpha&&
                background.isHidden==nativeBackgroundHidden&&icons.isHidden==nativeIconHidden&&
                background.layer.opacity==nativeBackgroundOpacity&&icons.layer.opacity==nativeIconOpacity,
                @"The shared native background, its shape and all icon content and visibility stay unchanged");
            [beforeDock release];[beforeBackground release];
        }
        galleryResetBudget();
        int restored=eagle_aura_restore_dock_ios26(proc,ID(dock));
        printf("iOS27 Gallery split Restore bounds=%.0fx%.0f result=%d main=%lu/180 cleanup=%lu/64\n",
            sizes[scenario].width,sizes[scenario].height,restored,(unsigned long)normalCalls,(unsigned long)cleanupCalls);
        require(restored==0&&normalCalls<=180&&criticalCalls<=64&&cleanupCalls<=64&&
            !gEagleRuntimeCache.budgetExceeded&&!gEagleRuntimeCache.criticalBudgetExceeded&&
            !gEagleRuntimeCache.cleanupBudgetExceeded&&!criticalActive&&!cleanupActive&&
            ![dock viewWithTag:kEagleDockAuraTag]&&![dock viewWithTag:kEagleDockAuraGlowTag]&&
            dock.subviews.count==1&&background.subviews.count==1&&
            background.superview==dock&&icons.superview==background&&[icons.subviews isEqualToArray:nativeIconChildren]&&
            gallerySameRect(background.frame,nativeBackgroundFrame)&&gallerySameRect(icons.frame,nativeIconFrame)&&
            background.layer.cornerRadius==radii[scenario]&&[background.layer.cornerCurve isEqual:nativeCurve]&&
            background.clipsToBounds&&background.layer.masksToBounds&&
            background.layer.contents==nativeBackgroundContents&&icons.layer.contents==nativeIconContents&&
            background.backgroundColor==nativeBackgroundColor&&
            background.alpha==nativeBackgroundAlpha&&icons.alpha==nativeIconAlpha&&
            background.isHidden==nativeBackgroundHidden&&icons.isHidden==nativeIconHidden&&
            background.layer.opacity==nativeBackgroundOpacity&&icons.layer.opacity==nativeIconOpacity,
            @"The production Restore removes both halves and preserves the shared material and icons");
        [nativeIconChildren release];[nativeCurve release];[dock removeFromSuperview];
    }
    gEagleDockGalleryIntensity=oldIntensity;fixtureIOSMajor=18;
    puts("PASS:12 shared-background Gallery/Glow/Rainbow applies at402x116 and428x129; legacy migration, two native hosts/planes, colored artwork, padded halo, intensity, native contents and production two-host Restore; local transport only");
}
'''


def main() -> None:
    fixture.PREFIX = replace_once(
        fixture.PREFIX,
        "static UIImage *eagle_dock_gallery_glow_image(int r,int g,int b,double width,double height){return nil;}",
        '#include "' + str(HALO_HEADER) + '"\n' + fixture.function("UIImage *eagle_dock_gallery_glow_image("),
    )
    fixture.PREFIX = replace_once(fixture.PREFIX, "#define EAGLE_DOCK_GLOW_PADDING 56\n", "")
    fixture.PREFIX = replace_once(
        fixture.PREFIX,
        "static bool eagle_is_dock_gallery_mode(int mode){(void)mode;return false;}",
        "static bool eagle_is_dock_gallery_mode(int mode){return mode==EagleDockGalleryBubblegum;}",
    )
    fixture.PREFIX = replace_once(
        fixture.PREFIX,
        "static bool eagle_install_dock_gallery_texture(RemoteCall *proc,uint64_t layer,int mode){return false;}",
        r'''static bool eagle_install_dock_gallery_texture(RemoteCall *proc,uint64_t layer,int mode) {
    if(mode!=EagleDockGalleryBubblegum)return false;
    UIImage *source=[UIImage imageNamed:@"DockGalleryBubblegum"];
    uint64_t image=eagle_build_remote_image(proc,UIImagePNGRepresentation(source),"fixture-static-gallery");
    uint64_t cg=image?eagle_main_msg(proc,image,"CGImage",0,0,0,0):0;
    bool installed=cg&&eagle_main_send(proc,layer,"setContents:",cg,0,0,0)&&
        eagle_main_send(proc,layer,"setContentsGravity:",eagle_cached_NSString(proc,"resizeAspectFill"),0,0,0);
    if(image)remote_msg(proc,image,eagle_cached_sel(proc,"release"),0,0,0,0);
    return installed;
}''',
    )
    fixture.MAIN = replace_once(fixture.MAIN, "@interface DockTestApp:", GALLERY_TESTS + "\n@interface DockTestApp:")
    gallery_checks = ["    checkIOS27Gallery(proc,host,icons);"]
    if "static void checkIOS27GallerySharedBackground(" in GALLERY_TESTS:
        gallery_checks.append("    checkIOS27GallerySharedBackground(proc,host.superview);")
    gallery_checks.append("    checkIOS27Transaction(proc,host,icons);")
    fixture.MAIN = replace_once(
        fixture.MAIN,
        "    checkIOS27Transaction(proc,host,icons);",
        "\n".join(gallery_checks),
    )
    fixture.EXTRA_BUNDLE_FILES = {"DockGalleryBubblegum.png": ASSET}
    fixture.main()


if __name__ == "__main__":
    main()
