#!/usr/bin/env python3
"""Verify actual UIKit compositor pixels for the exact iOS27 Dock transaction.

The production renderer runs against local UIKit transport. Four opaque icon
squares must remain visible at negative native z, including a nested icon-list
branch. An external icon plane must reject without mutation. Snapshots include
the common native ancestor. drawViewHierarchy is intentional: renderInContext
ignores the zPosition defect this test guards. Native UIView/CALayer orders may
diverge; the real402x116 geometry must still apply with visible icons. A material
aliased to the icon anchor uses separate artwork and halo hosts without changing
native clipping. No engine or physical SpringBoard runs.
"""
import argparse
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import re
import shutil
import sys

import verify_eagle_ios27_dock_gallery as gallery

ROOT = Path(__file__).resolve().parents[1]

MONITOR = r'''
static bool visualMonitor=false;
static NSUInteger visualStagingAttachments=0,visualFrontRequests=0;
static CGFloat visualExpectedZ=0;
static UIView *visualRelayoutAnchor;
static int visualRelayout=0;
static bool visualDidRelayout=false;
static UIView *visualPreviousArt,*visualPreviousGlow,*visualPreviousArtHost,*visualPreviousGlowHost;
static bool visualSawPreviousPair=false;
static void visualBeforeSend(const char *selector,uint64_t argument) {
    if(!visualMonitor)return;
    if(strcmp(selector,"addSubview:")&&strcmp(selector,"bringSubviewToFront:"))return;
    UIView *view=(UIView *)argument;
    bool staging=view.tag==0xEA727||view.tag==0xEA728;
    bool owned=view.tag>=0xEA725&&view.tag<=0xEA72A;
    if(owned&&!strcmp(selector,"bringSubviewToFront:")) {
        visualFrontRequests++;require(NO,@"A transient Dock overlay must never be brought in front of system icons");
    }
    if(staging&&!strcmp(selector,"addSubview:")) {
        visualStagingAttachments++;
        require(view.layer.zPosition==visualExpectedZ,@"A staging layer already matches the native icon branch z before attachment");
    }
}
static void visualAfterSend(const char *selector,uint64_t argument) {
    if(!visualMonitor||strcmp(selector,"addSubview:")||visualStagingAttachments!=2)return;
    UIView *view=(UIView *)argument;
    if(view.tag!=0xEA727&&view.tag!=0xEA728)return;
    if(visualPreviousArt&&visualPreviousGlow) {
        require(visualPreviousArt.superview==visualPreviousArtHost&&visualPreviousGlow.superview==visualPreviousGlowHost,
            @"Both predecessor views stay attached to their original hosts through candidate staging");
        visualSawPreviousPair=true;
    }
    if(!visualRelayout||visualDidRelayout)return;
    visualDidRelayout=true;
    if(visualRelayout==1)visualRelayoutAnchor.layer.zPosition+=.5;
    else visualRelayoutAnchor.hidden=YES;
}
'''

VISUAL_TESTS = r'''
static UIImage *visualSnapshot(UIView *view) {
    UIGraphicsImageRendererFormat *format=[UIGraphicsImageRendererFormat defaultFormat];
    format.scale=3;format.opaque=NO;format.preferredRange=UIGraphicsImageRendererFormatRangeStandard;
    UIGraphicsImageRenderer *renderer=[[[UIGraphicsImageRenderer alloc] initWithSize:view.bounds.size format:format] autorelease];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        (void)context;
        require([view drawViewHierarchyInRect:view.bounds afterScreenUpdates:YES],@"UIKit compositor snapshot succeeds");
    }];
}
static NSData *visualRGBA(UIImage *image) {
    size_t width=CGImageGetWidth(image.CGImage),height=CGImageGetHeight(image.CGImage);
    NSMutableData *bytes=[NSMutableData dataWithLength:width*height*4];
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap=CGBitmapContextCreate(bytes.mutableBytes,width,height,8,width*4,space,
        kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    require(bitmap!=NULL,@"Compositor verification bitmap allocates");
    CGContextDrawImage(bitmap,CGRectMake(0,0,width,height),image.CGImage);
    CGContextRelease(bitmap);CGColorSpaceRelease(space);return bytes;
}
static NSUInteger visualIconSamples(UIImage *image) {
    NSData *bytes=visualRGBA(image);const uint8_t *rgba=bytes.bytes;
    size_t width=CGImageGetWidth(image.CGImage);NSUInteger visible=0;
    const int expected[4][3]={{255,0,0},{0,255,0},{0,0,255},{255,255,0}};
    for(int icon=0;icon<4;icon++)for(int ix=0;ix<3;ix++)for(int iy=0;iy<3;iy++) {
        size_t x=(22+icon*100+12+ix*20)*3,y=(34+iy*20)*3;
        const uint8_t *pixel=rgba+(y*width+x)*4;
        visible+=abs(pixel[0]-expected[icon][0])<8&&abs(pixel[1]-expected[icon][1])<8&&
            abs(pixel[2]-expected[icon][2])<8&&pixel[3]>248;
    }
    return visible;
}
static int visualHaloAlpha(UIImage *image) {
    NSData *bytes=visualRGBA(image);const uint8_t *rgba=bytes.bytes;
    return rgba[((54*3)*CGImageGetWidth(image.CGImage)+5*3)*4+3];
}
static void visualSave(UIImage *image,NSString *name) {
    NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"dock-visual-" stringByAppendingString:name]];
    require([UIImagePNGRepresentation(image) writeToFile:path atomically:YES],@"Visual artifact writes");
    printf("VISUAL_IMAGE=%s\n",path.UTF8String);
}
static void visualReset(void) {
    normalCalls=cleanupCalls=scalarCalls=mutationCalls=criticalCalls=0;
    mainViewCreates=mainRectWrites=directRectWrites=0;
    gEagleRuntimeCache.budgetExceeded=false;gEagleRuntimeCache.cleanupBudgetExceeded=false;
    gEagleRuntimeCache.criticalBudgetExceeded=false;
    visualStagingAttachments=visualFrontRequests=0;
}
static bool visualRectNear(CGRect actual,CGRect expected) {
    // UIKit derives a UIView frame through center/bounds; thirds of a point
    // can differ by a few double-precision ULPs. One millionth of a point is
    // far below the3x raster's1/3-point pixel and still checks live geometry.
    return fabs(actual.origin.x-expected.origin.x)<=.000001&&fabs(actual.origin.y-expected.origin.y)<=.000001&&
        fabs(actual.size.width-expected.size.width)<=.000001&&fabs(actual.size.height-expected.size.height)<=.000001;
}
static void visualAddIcons(UIView *icons) {
    NSArray *colors=@[UIColor.redColor,UIColor.greenColor,UIColor.blueColor,UIColor.yellowColor];
    for(int i=0;i<4;i++) {
        UIView *icon=[[[UIView alloc] initWithFrame:CGRectMake(22+i*100,22,64,64)] autorelease];
        icon.backgroundColor=colors[i];[icons addSubview:icon];
    }
}
static void checkVisualLayout(RemoteCall *proc,UIWindow *window,bool ancestor,int nested,CGFloat radius) {
    @autoreleasepool {
    NSString *kind=[NSString stringWithFormat:@"%s-%s",ancestor?"ancestor":"direct",nested==2?"nested2":nested?"nested":"list"];
    FixtureDock *owner=[[[FixtureDock alloc] initWithFrame:CGRectMake(0,120,428,118.666667)] autorelease];
    owner.clipsToBounds=NO;owner.layer.masksToBounds=NO;
    FixtureDock *dock=ancestor?[[[FixtureDock alloc] initWithFrame:owner.bounds] autorelease]:owner;
    CGRect nativeFrame=CGRectMake(15,1,398,94);
    UIView *material=[[[UIView alloc] initWithFrame:nativeFrame] autorelease];
    material.backgroundColor=[UIColor colorWithWhite:.15 alpha:1];material.layer.cornerRadius=radius;
    material.layer.cornerCurve=kCACornerCurveContinuous;material.layer.masksToBounds=YES;
    material.layer.zPosition=-4;
    owner.backgroundView=material;[owner addSubview:material];
    if(ancestor){dock.layer.zPosition=-3;[owner addSubview:dock];}
    dock.clipsToBounds=NO;dock.layer.masksToBounds=NO;
    SBIconListView *icons=[[[SBIconListView alloc] initWithFrame:dock.bounds] autorelease];
    UIView *anchor=nested?[[[UIView alloc] initWithFrame:dock.bounds] autorelease]:icons;
    anchor.layer.zPosition=-1.25;[dock addSubview:anchor];
    UIView *iconParent=dock;
    if(nested) {
        iconParent=anchor;
        if(nested==2) {
            iconParent=[[[UIView alloc] initWithFrame:dock.bounds] autorelease];[anchor addSubview:iconParent];
        }
        icons.layer.zPosition=7;[iconParent addSubview:icons];
    }
    dock.dockListView=icons;visualAddIcons(icons);
    NSArray *nativeIcons=[icons.subviews copy];CGRect iconFrame=icons.frame;
    NSArray *nativeAnchorChildren=[anchor.subviews copy];
    [window.rootViewController.view addSubview:owner];[CATransaction flush];
    EagleAuraDockMaterial measured=eagle_aura_dock_material(proc,ID(dock));
    require(measured.verified&&CGRectEqualToRect(measured.geometry.frame,nativeFrame)&&measured.geometry.cornerRadius==radius,
        @"Direct and ancestor hosts resolve the exact native material rectangle and radius");
    UIImage *baseline=visualSnapshot(owner);
    require(visualIconSamples(baseline)==36,@"All four native icon colors are visible before Apply");
    visualSave(baseline,[NSString stringWithFormat:@"%@-r%.0f-before.png",kind,radius]);
    UIView *legacyOutline=nil,*legacyGlow=nil;oldPair(dock,&legacyOutline,&legacyGlow);
    require(legacyOutline.layer.zPosition==2200&&legacyGlow.layer.zPosition==-1&&
        visualIconSamples(visualSnapshot(owner))==36,@"A transparent legacy pair begins above the system plane and is replaced by the first real Apply");
    const int modes[]={1,38,39,15,15,15,1};
    const int intensities[]={100,100,100,0,50,100,100};
    int haloAlpha[3]={0};NSUInteger haloIndex=0;
    for(size_t step=0;step<sizeof(modes)/sizeof(modes[0]);step++) {
        NSArray *before=[dock.subviews copy];
        UIView *oldOutline=[dock viewWithTag:kEagleDockAuraTag],*oldGlow=[dock viewWithTag:kEagleDockAuraGlowTag];
        visualReset();visualExpectedZ=anchor.layer.zPosition;visualMonitor=true;gEagleDockGalleryIntensity=intensities[step];
        UIColor *color=UIColor.whiteColor;
        int result=eagle_aura_apply_dock_ios26(proc,ID(dock),ID(color),ID(color),modes[step],24,128,255);
        visualMonitor=false;
        require(result==1&&normalCalls<=180&&criticalCalls<=64&&!gEagleRuntimeCache.budgetExceeded,
            @"Measured visual replacement commits within the existing call limits");
        UIView *outline=[dock viewWithTag:kEagleDockAuraTag],*glow=[dock viewWithTag:kEagleDockAuraGlowTag];
        require(visualStagingAttachments==2&&visualFrontRequests==0&&
            outline.layer.zPosition==anchor.layer.zPosition&&glow.layer.zPosition==anchor.layer.zPosition,
            @"Transient staging and committed decorations match the actual native icon branch plane");
        require(oldOutline.superview==nil&&oldGlow.superview==nil,@"A real reapply retires its predecessor pair");
        require(CGRectEqualToRect(outline.frame,nativeFrame)&&outline.layer.cornerRadius==radius&&
            [outline.layer.cornerCurve isEqual:kCACornerCurveContinuous],@"Artwork follows native material geometry and continuous corners");
        NSUInteger gi=[dock.subviews indexOfObject:glow],oi=[dock.subviews indexOfObject:outline],ii=[dock.subviews indexOfObject:anchor];
        require(gi<oi&&oi<ii,@"Final draw order is glow, artwork and the untouched native icon branch");
        if(!ancestor)require([dock.subviews indexOfObject:material]<gi,@"Direct material remains below every owned decoration");
        else require([owner.subviews isEqualToArray:@[material,dock]],@"Ancestor material remains below the original Dock branch");
        if(modes[step]==15) {
            require(CGRectEqualToRect(glow.frame,CGRectInset(nativeFrame,-56,-56))&&
                glow.layer.borderWidth==0&&glow.layer.shadowOpacity==0&&glow.layer.shadowRadius==0&&
                glow.layer.cornerRadius==0&&!glow.layer.masksToBounds&&[glow.layer.contentsGravity isEqual:kCAGravityResize],
                @"The halo has an exact56pt padding canvas and no clipping, extra border or shadow");
            require(outline.layer.borderWidth==0&&outline.layer.shadowOpacity==0&&outline.layer.masksToBounds&&
                fabs(glow.alpha-intensities[step]/100.0)<.000001,@"Gallery removes corner lines and applies captured0/50/100 intensity");
            CGImageRef halo=(CGImageRef)glow.layer.contents;
            require(halo&&CGImageGetWidth(halo)==1530&&CGImageGetHeight(halo)==618&&outline.layer.contents,
                @"Halo pixels match measured398x94 material plus transparent padding");
        }
        require(material.superview==owner&&CGRectEqualToRect(material.frame,nativeFrame)&&material.layer.cornerRadius==radius&&
            [material.layer.cornerCurve isEqual:kCACornerCurveContinuous]&&material.layer.masksToBounds&&!material.hidden&&
            material.layer.zPosition==-4&&anchor.layer.zPosition==-1.25&&!anchor.hidden&&
            !dock.clipsToBounds&&!dock.layer.masksToBounds&&dock.layer.mask==nil&&!owner.clipsToBounds&&
            dock.dockListView==icons&&icons.superview==iconParent&&CGRectEqualToRect(icons.frame,iconFrame)&&
            [icons.subviews isEqualToArray:nativeIcons]&&[anchor.subviews isEqualToArray:nativeAnchorChildren],
            @"Apply preserves native material, clipping, actual icon plane and its internal hierarchy");
        [CATransaction flush];UIImage *image=visualSnapshot(owner);NSUInteger visible=visualIconSamples(image);
        printf("VISUAL layout=%s radius=%.0f mode=%d intensity=%d visible=%lu/36 nativeZ=%.2f ownedZ=%.2f,%.2f order=%lu,%lu,%lu calls=%lu/%lu\n",
            kind.UTF8String,radius,modes[step],intensities[step],(unsigned long)visible,anchor.layer.zPosition,
            glow.layer.zPosition,outline.layer.zPosition,(unsigned long)gi,(unsigned long)oi,(unsigned long)ii,
            (unsigned long)normalCalls,(unsigned long)criticalCalls);
        require(visible==36,@"The common-ancestor compositor preserves all36 icon pixels across every style and reapply");
        if(modes[step]==15)haloAlpha[haloIndex++]=visualHaloAlpha(image);
        if(modes[step]!=15||intensities[step]==100)
            visualSave(image,[NSString stringWithFormat:@"%@-r%.0f-mode%d-p%d.png",kind,radius,modes[step],intensities[step]]);
        [before release];
    }
    printf("HALO_PIXELS layout=%s radius=%.0f alpha0=%d alpha50=%d alpha100=%d\n",kind.UTF8String,radius,haloAlpha[0],haloAlpha[1],haloAlpha[2]);
    require(haloIndex==3&&haloAlpha[0]==0&&haloAlpha[1]>8&&haloAlpha[2]>haloAlpha[1]+8&&
        abs(2*haloAlpha[1]-haloAlpha[2])<=3,@"A real halo pixel is absent at0,half strength at50 and visibly stronger at100");
    // Simulate a native relayout between candidate attachment and commit, without changing the renderer.
    for(int change=1;change<=2;change++) {
        NSArray *before=[dock.subviews copy];UIView *oldOutline=[dock viewWithTag:kEagleDockAuraTag],*oldGlow=[dock viewWithTag:kEagleDockAuraGlowTag];
        CGFloat oldZ=anchor.layer.zPosition;bool oldHidden=anchor.hidden;
        visualReset();visualExpectedZ=oldZ;visualRelayoutAnchor=anchor;visualRelayout=change;visualDidRelayout=false;visualMonitor=true;
        int result=eagle_aura_apply_dock_ios26(proc,ID(dock),ID(UIColor.whiteColor),ID(UIColor.whiteColor),38,24,128,255);
        visualMonitor=false;visualRelayout=0;visualRelayoutAnchor=nil;
        require(visualDidRelayout&&result<0&&[dock.subviews isEqualToArray:before]&&
            oldOutline.superview==dock&&oldGlow.superview==dock&&[dock viewWithTag:kEagleDockAuraTag]==oldOutline&&
            [dock viewWithTag:kEagleDockAuraGlowTag]==oldGlow,@"A changed native z/visibility after staging rejects and preserves the original pair and order");
        require(change==1?anchor.layer.zPosition==oldZ+.5:anchor.hidden,
            @"Rollback never resets the native relayout supplied by the system");
        anchor.layer.zPosition=oldZ;anchor.hidden=oldHidden;[CATransaction flush];
        require(visualIconSamples(visualSnapshot(owner))==36,@"After the native state returns, rollback leaves all icon colors visible");
        printf("RELAYOUT layout=%s change=%s result=%d restoredVisible=36/36 calls=%lu/%lu cleanup=%lu\n",kind.UTF8String,
            change==1?"z":"hidden",result,(unsigned long)normalCalls,(unsigned long)criticalCalls,(unsigned long)cleanupCalls);
        [before release];
    }
    clearOwned(dock);require([icons.subviews isEqualToArray:nativeIcons],@"Removing owned views leaves original icon contents intact");
    [nativeAnchorChildren release];[nativeIcons release];[owner removeFromSuperview];
    }
}
static void checkExternalPlane(RemoteCall *proc,UIWindow *window,int mode) {
    @autoreleasepool {
    FixtureDock *owner=[[[FixtureDock alloc] initWithFrame:CGRectMake(0,120,428,118.666667)] autorelease];
    UIView *material=[[[UIView alloc] initWithFrame:CGRectMake(15,1,398,94)] autorelease];
    material.backgroundColor=[UIColor colorWithWhite:.15 alpha:1];material.layer.cornerRadius=38;
    material.layer.cornerCurve=kCACornerCurveContinuous;material.layer.masksToBounds=YES;material.layer.zPosition=-2;
    owner.backgroundView=material;[owner addSubview:material];
    SBIconListView *icons=[[[SBIconListView alloc] initWithFrame:owner.bounds] autorelease];visualAddIcons(icons);[owner addSubview:icons];
    FixtureDock *dock=[[[FixtureDock alloc] initWithFrame:owner.bounds] autorelease];dock.layer.zPosition=1;dock.dockListView=icons;[owner addSubview:dock];
    // A retained but invisible pair also has to survive unsupported-host admission unchanged.
    UIView *oldOutline=nil,*oldGlow=nil;oldPair(dock,&oldOutline,&oldGlow);oldOutline.hidden=oldGlow.hidden=YES;
    [window.rootViewController.view addSubview:owner];[CATransaction flush];
    require(visualIconSamples(visualSnapshot(owner))==36,@"The external sibling plane starts visibly above its material");
    NSArray *before=[dock.subviews copy];visualReset();visualExpectedZ=icons.layer.zPosition;visualMonitor=true;
    int result=eagle_aura_apply_dock_ios26(proc,ID(dock),ID(UIColor.whiteColor),ID(UIColor.whiteColor),mode,24,128,255);
    visualMonitor=false;
    require(result<0&&mutationCalls==0&&mainViewCreates==0&&visualStagingAttachments==0&&
        [dock.subviews isEqualToArray:before]&&oldOutline.superview==dock&&oldGlow.superview==dock&&
        oldOutline.hidden&&oldGlow.hidden&&oldOutline.layer.zPosition==2200&&oldGlow.layer.zPosition==-1,
        @"An external icon-list plane rejects before any mutation and preserves even a previous owned pair");
    [CATransaction flush];UIImage *image=visualSnapshot(owner);
    require(visualIconSamples(image)==36,@"Rejecting an external plane preserves all36 real common-ancestor icon pixels");
    printf("EXTERNAL mode=%d result=%d mutation=%lu created=%lu visible=36/36 calls=%lu/%lu\n",mode,result,
        (unsigned long)mutationCalls,(unsigned long)mainViewCreates,(unsigned long)normalCalls,(unsigned long)criticalCalls);
    visualSave(image,[NSString stringWithFormat:@"external-rejected-mode%d.png",mode]);
    [before release];[owner removeFromSuperview];
    }
}
static void checkNativeLayerOrder(RemoteCall *proc,UIWindow *window,int mode) {
    @autoreleasepool {
    FixtureDock *dock=[[[FixtureDock alloc] initWithFrame:CGRectMake(0,120,402,116)] autorelease];
    UIView *anchor=[[[UIView alloc] initWithFrame:dock.bounds] autorelease];
    SBDockIconListView *icons=[[[SBDockIconListView alloc] initWithFrame:anchor.bounds] autorelease];
    [dock addSubview:anchor];[anchor addSubview:icons];dock.dockListView=icons;visualAddIcons(icons);
    CGRect nativeFrame=CGRectMake(44.0/3,-8.0/3,1117.0/3,311.0/3);
    UIView *material=[[[UIView alloc] initWithFrame:nativeFrame] autorelease];
    material.backgroundColor=[UIColor colorWithWhite:.15 alpha:1];material.layer.cornerRadius=39;
    material.layer.cornerCurve=kCACornerCurveContinuous;material.layer.masksToBounds=YES;
    dock.backgroundView=material;[dock addSubview:material];
    // Read UIKit's cached view order before the independent native layer move.
    // Without this read, UIKit can derive a fresh view array from the new CA
    // order, and the intended divergent-order regression would not exist.
    require([dock.subviews isEqualToArray:@[anchor,material]],@"The cached native UIView order begins with icons before material");
    [dock.layer insertSublayer:material.layer below:anchor.layer];
    require([dock.subviews isEqualToArray:@[anchor,material]]&&
        [dock.layer.sublayers isEqualToArray:@[material.layer,anchor.layer]]&&
        material.layer.zPosition==0&&anchor.layer.zPosition==0,
        @"The native fixture deliberately has reversed UIView order and visible material-before-icons CALayer order");
    NSArray *nativeIcons=[icons.subviews copy];
    [window.rootViewController.view addSubview:dock];[CATransaction flush];
    UIImage *baseline=visualSnapshot(dock);
    require(visualIconSamples(baseline)==36,@"The real402x116 native hierarchy visibly preserves all icon samples before Apply");
    visualSave(baseline,[NSString stringWithFormat:@"native-order-mode%d-before.png",mode]);
    EagleAuraDockMaterial measured=eagle_aura_dock_material(proc,ID(dock));
    printf("NATIVE_GEOMETRY verified=%d materialMatch=%d layerMatch=%d measured=%.17g,%.17g,%.17g,%.17g expected=%.17g,%.17g,%.17g,%.17g radius=%.17g\n",
        measured.verified,measured.material==ID(material),measured.layer==ID(material.layer),
        measured.geometry.frame.origin.x,measured.geometry.frame.origin.y,measured.geometry.frame.size.width,measured.geometry.frame.size.height,
        nativeFrame.origin.x,nativeFrame.origin.y,nativeFrame.size.width,nativeFrame.size.height,measured.geometry.cornerRadius);
    require(measured.verified&&measured.material==ID(material)&&measured.layer==ID(material.layer)&&
        visualRectNear(measured.geometry.frame,nativeFrame)&&measured.geometry.cornerRadius==39,
        @"Live native geometry matches14.667,-2.667,372.333x103.667 with continuous radius39");
    visualReset();visualExpectedZ=0;visualMonitor=true;gEagleDockGalleryIntensity=100;
    int result=eagle_aura_apply_dock_ios26(proc,ID(dock),ID(UIColor.whiteColor),ID(UIColor.whiteColor),mode,24,128,255);
    visualMonitor=false;[CATransaction flush];
    UIImage *image=visualSnapshot(dock);NSUInteger visible=visualIconSamples(image);
    UIView *outline=[dock viewWithTag:kEagleDockAuraTag],*glow=[dock viewWithTag:kEagleDockAuraGlowTag];
    NSUInteger mi=[dock.layer.sublayers indexOfObject:material.layer],gi=[dock.layer.sublayers indexOfObject:glow.layer],
        oi=[dock.layer.sublayers indexOfObject:outline.layer],ai=[dock.layer.sublayers indexOfObject:anchor.layer];
    printf("NATIVE_ORDER mode=%d result=%d visible=%lu/36 materialIsAnchor=%d layerSame=%d viewMaterial=%lu viewAnchor=%lu layerOrder=%lu,%lu,%lu,%lu calls=%lu/%lu\n",
        mode,result,(unsigned long)visible,material==anchor,material.layer==anchor.layer,
        (unsigned long)[dock.subviews indexOfObject:material],(unsigned long)[dock.subviews indexOfObject:anchor],
        (unsigned long)mi,(unsigned long)gi,(unsigned long)oi,(unsigned long)ai,
        (unsigned long)normalCalls,(unsigned long)criticalCalls);
    visualSave(image,[NSString stringWithFormat:@"native-order-mode%d-after.png",mode]);
    require(result==1&&visible==36&&visualStagingAttachments==2&&visualFrontRequests==0&&
        normalCalls<=180&&criticalCalls<=64&&!gEagleRuntimeCache.budgetExceeded&&mi<gi&&gi<oi&&oi<ai,
        @"Solid and Gallery accept the compositor-valid native layer order while keeping every icon pixel visible");
    // UIKit may normalize its cached UIView array when a new view is inserted.
    // Preserve native identities, parents, geometry and draw order instead.
    require(material.superview==dock&&anchor.superview==dock&&icons.superview==anchor&&
        dock.backgroundView==material&&dock.dockListView==icons&&[icons.subviews isEqualToArray:nativeIcons]&&
        visualRectNear(material.frame,nativeFrame)&&material.layer.cornerRadius==39&&
        [material.layer.cornerCurve isEqual:kCACornerCurveContinuous]&&material.layer.masksToBounds&&
        !material.hidden&&!anchor.hidden&&material.alpha==1&&anchor.alpha==1&&
        !dock.clipsToBounds&&!dock.layer.masksToBounds&&material.layer.zPosition==0&&anchor.layer.zPosition==0&&
        outline.layer.zPosition==0&&glow.layer.zPosition==0&&visualRectNear(outline.frame,nativeFrame),
        @"Accepting native CA order never hides, reparents or restyles stock material or icon contents");
    if(mode==15)require(outline.layer.contents&&glow.layer.contents&&outline.layer.borderWidth==0&&
        glow.layer.borderWidth==0&&glow.layer.shadowOpacity==0&&
        visualRectNear(glow.frame,CGRectInset(nativeFrame,-56,-56)),
        @"Gallery keeps real artwork, measured masking and its padded halo in the accepted native plane");
    [nativeIcons release];clearOwned(dock);[dock removeFromSuperview];
    }
}
static void visualAliasState(UIView *dock,UIView *background,UIView *icons,CGRect nativeFrame,bool clips,int mode) {
    UIView *art=[dock viewWithTag:kEagleDockAuraTag],*glow=[dock viewWithTag:kEagleDockAuraGlowTag];
    NSUInteger counts[6]={0};
    for(UIView *host in @[dock,background])for(UIView *view in host.subviews)
        if(view.tag>=0xEA725&&view.tag<=0xEA72A)counts[view.tag-0xEA725]++;
    require(counts[0]==1&&counts[1]==1&&!counts[2]&&!counts[3]&&!counts[4]&&!counts[5]&&
        art.superview==background&&glow.superview==dock&&
        [background.layer.sublayers indexOfObject:art.layer]<[background.layer.sublayers indexOfObject:icons.layer]&&
        [dock.layer.sublayers indexOfObject:glow.layer]<[dock.layer.sublayers indexOfObject:background.layer]&&
        art.layer.zPosition==icons.layer.zPosition&&glow.layer.zPosition==background.layer.zPosition,
        @"An aliased native background has one artwork below its icon branch and one halo below the background in the Dock");
    require(visualRectNear(art.frame,background.bounds)&&art.layer.cornerRadius==39&&
        [art.layer.cornerCurve isEqual:kCACornerCurveContinuous]&&(mode!=15||art.layer.masksToBounds)&&
        visualRectNear(background.frame,nativeFrame)&&background.layer.cornerRadius==39&&
        [background.layer.cornerCurve isEqual:kCACornerCurveContinuous]&&background.clipsToBounds==clips&&
        background.layer.masksToBounds==clips&&background.layer.mask==nil&&!background.hidden&&background.alpha==1&&
        background.superview==dock&&icons.superview==background&&icons.layer.zPosition==0&&
        !dock.clipsToBounds&&!dock.layer.masksToBounds,
        @"The two-host style follows BG-local bounds while leaving every native clipping and geometry setting unchanged");
    if(mode==15)require(art.layer.contents&&glow.layer.contents&&art.layer.borderWidth==0&&glow.layer.borderWidth==0&&
        glow.layer.shadowOpacity==0&&visualRectNear(glow.frame,CGRectInset(nativeFrame,-56,-56)),
        @"Aliased Gallery owns real artwork and an unclipped padded halo outside the native background");
}
static void checkAliasedMaterial(RemoteCall *proc,UIWindow *window,bool clips) {
    @autoreleasepool {
    FixtureDock *dock=[[[FixtureDock alloc] initWithFrame:CGRectMake(0,120,402,116)] autorelease];
    CGRect nativeFrame=CGRectMake(44.0/3,-8.0/3,1117.0/3,311.0/3);
    UIView *background=[[[UIView alloc] initWithFrame:nativeFrame] autorelease];
    UIColor *nativeColor=[UIColor colorWithWhite:.15 alpha:1];background.backgroundColor=nativeColor;
    background.layer.cornerRadius=39;background.layer.cornerCurve=kCACornerCurveContinuous;
    background.clipsToBounds=clips;background.layer.masksToBounds=clips;
    SBDockIconListView *icons=[[[SBDockIconListView alloc] initWithFrame:background.bounds] autorelease];
    [dock addSubview:background];[background addSubview:icons];
    NSArray *colors=@[UIColor.redColor,UIColor.greenColor,UIColor.blueColor,UIColor.yellowColor];
    for(int i=0;i<4;i++) {
        UIView *icon=[[[UIView alloc] initWithFrame:CGRectMake(22+i*100-nativeFrame.origin.x,22-nativeFrame.origin.y,64,64)] autorelease];
        icon.backgroundColor=colors[i];[icons addSubview:icon];
    }
    dock.backgroundView=background;dock.dockListView=icons;
    [window.rootViewController.view addSubview:dock];[CATransaction flush];
    EagleAuraDockMaterial material=eagle_aura_dock_material(proc,ID(dock));
    require(material.verified&&material.material==ID(background)&&material.layer==ID(background.layer)&&icons.superview==background,
        @"The physical alias fixture makes backgroundView and the native icon ancestor the same UIView and CALayer");
    NSArray *nativeIcons=[icons.subviews copy];CGRect nativeIconFrame=icons.frame;
    require(visualIconSamples(visualSnapshot(dock))==36,@"The clipped/unclipped aliased background starts with all native icon samples visible");
    visualSave(visualSnapshot(dock),[NSString stringWithFormat:@"alias-clip%d-native.png",clips]);
    // Reproduce the direct Dock pair left by legacy builds before migrating it.
    UIView *legacyArt=nil,*legacyGlow=nil;oldPair(dock,&legacyArt,&legacyGlow);
    legacyArt.frame=nativeFrame;legacyArt.backgroundColor=UIColor.whiteColor;legacyArt.layer.cornerRadius=39;
    legacyArt.layer.masksToBounds=YES;if(clips)legacyArt.layer.zPosition=legacyGlow.layer.zPosition=0;
    [CATransaction flush];NSUInteger legacyVisible=visualIconSamples(visualSnapshot(dock));
    require(legacyVisible<36,@"The legacy direct artwork visibly reproduces icon occlusion before the two-host migration");
    const int modes[]={38,15,15,38,38};
    for(NSUInteger step=0;step<sizeof(modes)/sizeof(modes[0]);step++) {
        NSArray *dockBefore=[dock.subviews copy],*backgroundBefore=[background.subviews copy];
        UIView *oldArt=[dock viewWithTag:kEagleDockAuraTag],*oldGlow=[dock viewWithTag:kEagleDockAuraGlowTag];
        UIView *oldArtHost=oldArt.superview,*oldGlowHost=oldGlow.superview;
        CGRect oldArtFrame=oldArt.frame,oldGlowFrame=oldGlow.frame;
        id oldContents=oldArt.layer.contents;UIColor *oldColor=oldArt.backgroundColor;
        NSArray *oldAnimationKeys=[oldArt.layer.animationKeys copy];
        visualReset();visualExpectedZ=0;visualMonitor=true;gEagleDockGalleryIntensity=100;
        visualPreviousArt=oldArt;visualPreviousGlow=oldGlow;visualPreviousArtHost=oldArtHost;visualPreviousGlowHost=oldGlowHost;
        visualSawPreviousPair=false;dropImage=step==2;dropPromotion=step==3;dropOldRemoval=step==4;
        oldRemovalFailureTag=step==4?kEagleDockAuraGlowRollbackTag:kEagleDockAuraRollbackTag;
        int result=eagle_aura_apply_dock_ios26(proc,ID(dock),ID(UIColor.whiteColor),ID(UIColor.whiteColor),modes[step],24,128,255);
        bool promotionInjected=step!=3||!dropPromotion,removalInjected=step!=4||!dropOldRemoval;
        dropImage=dropPromotion=dropOldRemoval=false;oldRemovalFailureTag=kEagleDockAuraRollbackTag;visualMonitor=false;
        visualPreviousArt=visualPreviousGlow=visualPreviousArtHost=visualPreviousGlowHost=nil;
        [CATransaction flush];UIImage *image=visualSnapshot(dock);NSUInteger currentVisible=visualIconSamples(image);
        printf("ALIAS_ATTEMPT clip=%d step=%lu mode=%d result=%d visible=%lu/36 previousParentsIntact=%d previousOrderIntact=%d calls=%lu/%lu cleanup=%lu\n",
            clips,(unsigned long)step,modes[step],result,(unsigned long)currentVisible,
            oldArt.superview==oldArtHost&&oldGlow.superview==oldGlowHost,
            [dock.subviews isEqualToArray:dockBefore]&&[background.subviews isEqualToArray:backgroundBefore],
            (unsigned long)normalCalls,(unsigned long)criticalCalls,(unsigned long)cleanupCalls);
        if(step>=2)visualSave(image,[NSString stringWithFormat:@"alias-clip%d-fault%lu.png",clips,(unsigned long)step]);
        require(visualSawPreviousPair&&normalCalls<=180&&criticalCalls<=64&&cleanupCalls<=64&&!criticalActive&&!cleanupActive,
            @"Both predecessors survive staging and every split-host outcome stays within180/64/64");
        if(step<2) {
            require(result==1&&oldArt.superview==nil&&oldGlow.superview==nil,@"The split-host transaction migrates/reapplies and retires both old parents only after verification");
        } else {
            require(result<0&&promotionInjected&&removalInjected&&[dock.subviews isEqualToArray:dockBefore]&&
                [background.subviews isEqualToArray:backgroundBefore]&&oldArt.superview==oldArtHost&&oldGlow.superview==oldGlowHost&&
                [dock viewWithTag:kEagleDockAuraTag]==oldArt&&[dock viewWithTag:kEagleDockAuraGlowTag]==oldGlow&&
                CGRectEqualToRect(oldArt.frame,oldArtFrame)&&CGRectEqualToRect(oldGlow.frame,oldGlowFrame)&&oldArt.layer.contents==oldContents&&
                (oldArt.backgroundColor==oldColor||[oldArt.backgroundColor isEqual:oldColor])&&
                [(oldArt.layer.animationKeys?:@[]) isEqualToArray:(oldAnimationKeys?:@[])],
                @"Image, promotion and old-removal failures preserve both real parents, tags, order, geometry, artwork and motion");
        }
        visualAliasState(dock,background,icons,nativeFrame,clips,step<2?modes[step]:15);
        require([icons.subviews isEqualToArray:nativeIcons]&&CGRectEqualToRect(icons.frame,nativeIconFrame)&&
            [background.backgroundColor isEqual:nativeColor],@"Split-host Apply and rollback never rewrite native icon contents or background color");
        require(currentVisible==36,@"Aliased Solid/Gallery and every verified rollback preserve all36 real icon samples");
        printf("ALIAS clip=%d step=%lu mode=%d fault=%s result=%d materialIsAnchor=1 materialLayerIsAnchor=1 artHostBG=1 glowHostDock=1 visible=36/36 legacyBefore=%lu calls=%lu/%lu cleanup=%lu\n",
            clips,(unsigned long)step,modes[step],step==2?"image":step==3?"promotion":step==4?"old-removal":"none",result,
            (unsigned long)legacyVisible,(unsigned long)normalCalls,(unsigned long)criticalCalls,(unsigned long)cleanupCalls);
        if(step<2)visualSave(image,[NSString stringWithFormat:@"alias-clip%d-mode%d.png",clips,modes[step]]);
        [oldAnimationKeys release];[backgroundBefore release];[dockBefore release];
    }
    // Restore also needs to recover interrupted tags distributed across hosts.
    UIView *staged=[[[UIView alloc] initWithFrame:CGRectZero] autorelease];staged.tag=kEagleDockAuraStagingTag;[background addSubview:staged];
    UIView *rollback=[[[UIView alloc] initWithFrame:CGRectZero] autorelease];rollback.tag=kEagleDockAuraGlowRollbackTag;[dock addSubview:rollback];
    dock.dockListView=nil; // Cleanup must not depend on Apply's icon admission.
    visualReset();int restored=eagle_aura_restore_dock_ios26(proc,ID(dock));
    require(restored==0&&[dock.subviews isEqualToArray:@[background]]&&[background.subviews isEqualToArray:@[icons]]&&
        [icons.subviews isEqualToArray:nativeIcons]&&background.clipsToBounds==clips&&background.layer.masksToBounds==clips&&
        [background.backgroundColor isEqual:nativeColor]&&visualRectNear(background.frame,nativeFrame)&&
        dock.dockListView==nil&&normalCalls<=180&&cleanupCalls<=64&&!cleanupActive,
        @"Restore removes final/staging/rollback views from both hosts even without an icon getter, preserving stock state");
    [CATransaction flush];UIImage *restoredImage=visualSnapshot(dock);require(visualIconSamples(restoredImage)==36,@"Two-host Restore preserves every icon sample");
    printf("ALIAS_RESTORE clip=%d result=%d ownedDock=0 ownedBG=0 iconGetterNil=1 visible=36/36 calls=%lu/%lu cleanup=%lu\n",clips,restored,
        (unsigned long)normalCalls,(unsigned long)criticalCalls,(unsigned long)cleanupCalls);
    visualSave(restoredImage,[NSString stringWithFormat:@"alias-clip%d-restored.png",clips]);
    dock.dockListView=icons;
    [nativeIcons release];[dock removeFromSuperview];
    }
}
static void checkIOS27Gallery(RemoteCall *proc,UIView *unused,UIView *unusedIcons) {
    (void)unusedIcons;fixtureIOSMajor=27;fixturePosition=CGPointZero;
    UIWindow *window=unused.window;CGRect oldWindowFrame=window.frame,oldRootFrame=window.rootViewController.view.frame;
    int oldIntensity=gEagleDockGalleryIntensity;
    window.frame=CGRectMake(0,0,428,926);window.rootViewController.view.frame=window.bounds;
    for(int ancestor=0;ancestor<2;ancestor++)for(int nested=0;nested<3;nested++)for(int shape=0;shape<2;shape++)
        checkVisualLayout(proc,window,ancestor,nested,shape?43:38);
    checkExternalPlane(proc,window,38);checkExternalPlane(proc,window,15);
    window.frame=CGRectMake(0,0,402,874);window.rootViewController.view.frame=window.bounds;
    checkNativeLayerOrder(proc,window,38);checkNativeLayerOrder(proc,window,15);
    checkAliasedMaterial(proc,window,false);checkAliasedMaterial(proc,window,true);
    window.frame=oldWindowFrame;window.rootViewController.view.frame=oldRootFrame;
    gEagleDockGalleryIntensity=oldIntensity;fixtureIOSMajor=18;
    puts("PASS: actual compositor preserves4 icon colors for Glow/solid/Rainbow/Gallery/reapply;negative native z;direct+nested branches;native402x116 divergent UIView/CALayer order accepted;material/anchor aliases use BG artwork and Dock halo;two-host migration/reapply/rollback/Restore;external planes reject without mutation;native relayout rolls back;56pt halo;0/50/100 pixels;native identities intact");
}

'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", required=True)
    parser.add_argument("--output-dir", type=Path, default=ROOT / "build/dock-native-order-144/visual-alias-after")
    args = parser.parse_args()
    fixture = gallery.fixture
    fixture.PREFIX = gallery.replace_once(
        fixture.PREFIX,
        "static bool eagle_main_send(RemoteCall *proc,uint64_t object,const char *selector,",
        MONITOR + "\nstatic bool eagle_main_send(RemoteCall *proc,uint64_t object,const char *selector,",
    )
    fixture.PREFIX = gallery.replace_once(
        fixture.PREFIX,
        "    if(!ready(proc)||(!cleanupActive&&!criticalActive&&normalBudgetExhausted))return false;",
        "    visualBeforeSend(selector,a);\n    if(!ready(proc)||(!cleanupActive&&!criticalActive&&normalBudgetExhausted))return false;",
    )
    fixture.PREFIX = gallery.replace_once(
        fixture.PREFIX,
        "    eagle_main_msg(proc,object,selector,a,b,c,d);\n    return ready(proc)&&gEagleRuntimeCache.lastMainDispatchSucceeded;",
        "    eagle_main_msg(proc,object,selector,a,b,c,d);\n    visualAfterSend(selector,a);\n    return ready(proc)&&gEagleRuntimeCache.lastMainDispatchSucceeded;",
    )
    gallery.GALLERY_TESTS = VISUAL_TESTS
    sys.argv = [sys.argv[0], "--simulator", args.simulator]
    captured = StringIO()
    error = None
    try:
        with redirect_stdout(captured):
            gallery.main()
    except Exception as exc:
        error = exc
    output = captured.getvalue() + ("\n" + str(error) if error else "")
    print(output)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    for value in re.findall(r"VISUAL_IMAGE=([^\n]+\.png)", output):
        path = Path(value)
        if path.is_file():
            shutil.copy2(path, args.output_dir / path.name)
    if error:
        raise error
    assert "PASS: actual compositor preserves4 icon colors" in output


if __name__ == "__main__":
    main()
