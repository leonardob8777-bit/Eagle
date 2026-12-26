#!/usr/bin/env python3
"""HISTORICAL worker-context experiment for the builds 118/119 vector path.

The vector/archive effect is no longer active. This records its local worker
and autorelease-lifetime investigation and does not verify the current effect.
Use verify_eagle_aura_signature_contents.py for the active image/contents path.
"""

import argparse
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

import verify_aura_filled_island_render as base


MAIN = r'''
static EagleSignatureVectorPalette workerPalette;
static RemoteCall *workerProcess;
static UIView *workerView;
static UIColor *workerBackground;
static CGRect workerBounds;
static uint64_t workerLayer;

@interface WorkerTestApp : UIResponder <UIApplicationDelegate>
@property(nonatomic, retain) UIWindow *window;
@end
@implementation WorkerTestApp
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application;(void)options;
    self.window=[[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds] autorelease];
    self.window.rootViewController=[[[UIViewController alloc] init] autorelease];
    self.window.rootViewController.view.backgroundColor=UIColor.whiteColor;
    [self.window makeKeyAndVisible];
    workerProcess=[RemoteCall new];workerProcess.healthy=YES;
    workerView=[[UIView alloc] initWithFrame:CGRectMake(40,100,134,44)];
    workerBounds=workerView.bounds;
    workerBackground=[UIColor.darkGrayColor retain];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        require(!NSThread.isMainThread,@"Vector execution is on a worker");
        @autoreleasepool {
            puts("STAGE: palette.begin");fflush(stdout);
            require(eagle_signature_palette_acquire(workerProcess,&workerPalette),@"Worker palette acquired");
        }
        require(workerPalette.ready,@"Worker palette survives its creating pool");
        @autoreleasepool {
            puts("STAGE: common-style.begin");fflush(stdout);
            uint64_t layer=0;
            require(eagle_style_island_fallback_view(workerProcess,ID(workerView),ID(workerBackground),
                workerPalette.colors[EagleSignatureWhite],CGRectMake(40,100,134,44),3,38,"1","-1",
                EagleIslandAuraSignature,0,&layer,&workerPalette),@"Common styling from a worker");
            workerLayer=layer;
            puts("STAGE: vector-stage.begin");fflush(stdout);
            require(eagle_install_signature_aura_vector(workerProcess,layer,workerBounds,false,&workerPalette),
                @"Worker vector staging");
            dispatch_sync(dispatch_get_main_queue(),^{
                [self.window.rootViewController.view addSubview:workerView];
            });
            puts("STAGE: vector-start.begin");fflush(stdout);
            require(eagle_install_signature_aura_vector(workerProcess,layer,workerBounds,true,&workerPalette),
                @"Worker vector animation installation");
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,180*NSEC_PER_MSEC),
                       dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            @autoreleasepool {
                puts("STAGE: vector-verify.begin");fflush(stdout);
                require(eagle_verify_signature_aura_vector(workerProcess,workerLayer,&workerPalette),
                    @"Worker verification after a drawing interval");
                require(scalarWorkerCalls>0 && uiDispatchCalls>0,
                    @"The test exercised distinct scalar worker and main UI contexts");
                dispatch_sync(dispatch_get_main_queue(),^{
                    CAShapeLayer *shape=(CAShapeLayer *)workerView.layer.sublayers.firstObject;
                    CAShapeLayer *presentation=(CAShapeLayer *)shape.presentationLayer;
                    require(presentation && fabs(presentation.lineDashPhase)>0.01,
                        @"The main runloop renders the worker-configured vector");
                    [workerView removeFromSuperview];
                    [workerView release];workerView=nil;
                });
                eagle_signature_palette_leave(&workerPalette);
                require(!workerPalette.ready,@"Worker operation clears the palette lease");
                for(size_t index=0;index<EagleSignatureColorCount;index++)
                    require(workerPalette.owners[index]==0,@"Worker operation clears every owner");
                printf("PASS: worker scalar calls=%lu, dispatched UI calls=%lu; actual vector stages and presentation advance\n",
                    (unsigned long)scalarWorkerCalls,(unsigned long)uiDispatchCalls);
                fflush(stdout);exit(0);
            }
        });
    });
    return YES;
}
@end
int main(int argc,char **argv) {
    @autoreleasepool {return UIApplicationMain(argc,argv,nil,@"WorkerTestApp");}
}
'''


def insert_dispatch(prefix, marker, call):
    original = base.block(prefix, marker)
    body = original.index("{") + 1
    added = r'''
    if (!NSThread.isMainThread) {
        __block /* RESULT_TYPE */ result=0;
        dispatch_sync(dispatch_get_main_queue(),^{uiDispatchCalls++;result=/* CALL */;});
        return result;
    }
'''
    added = added.replace("/* CALL */", call)
    added = added.replace("/* RESULT_TYPE */", "bool" if "static bool" in marker else "uint64_t")
    return prefix.replace(original, original[:body] + added + original[body:])


def make_prefix(drain_each_scalar):
    prefix = base.PREFIX
    decimal = base.block(prefix, "static uint64_t eagle_remote_decimal(")
    prefix = prefix.replace(decimal, "static uint64_t eagle_remote_decimal(RemoteCall *p,const char *text);")
    # Named UIKit colors are stable objects. The original fixture replaces
    # them with ephemeral proxy objects to test palette ownership in one pool.
    # Keep real named colors here so main-runloop drains do not manufacture a
    # factory lifetime unlike the production UIColor factory.
    proxy = "return (uint64_t)[[[FixturePaletteColor alloc] initWithColor:color.CGColor] autorelease];"
    assert prefix.count(proxy) == 1
    prefix = prefix.replace(proxy, "return ID(color);")
    prefix = prefix.replace("BOOL paletteOwner=!colorClass && [(id)o isKindOfClass:FixturePaletteColor.class];",
                            "BOOL paletteOwner=!colorClass && [(id)o isKindOfClass:UIColor.class];")
    anchor = "static BOOL fixtureUIRoute = NO;"
    assert prefix.count(anchor) == 1
    prefix = prefix.replace(anchor, anchor + "\nstatic NSUInteger scalarWorkerCalls=0,uiDispatchCalls=0;\n")
    for marker, call in [
        ("static uint64_t eagle_main_msg(", "eagle_main_msg(p,o,s,a,b,c,d)"),
        ("static bool eagle_main_set_rect(", "eagle_main_set_rect(p,o,s,rect)"),
        ("static bool eagle_main_get_struct(", "eagle_main_get_struct(p,o,s,out,length)"),
        ("static bool eagle_main_set_size(", "eagle_main_set_size(p,o,s,size)"),
    ]:
        prefix = insert_dispatch(prefix, marker, call)

    original = base.block(prefix, "static uint64_t remote_msg(")
    trace = '''
    const char *traceName=sel_getName((SEL)selector);
    if (!NSThread.isMainThread && !fixtureUIRoute)scalarWorkerCalls++;
    printf("CALL[%s]: %s\\n",fixtureUIRoute?"ui":"scalar-worker",traceName);fflush(stdout);
'''
    body = original.index("{") + 1
    traced = original[:body] + trace + original[body:]
    if drain_each_scalar:
        implementation = traced.replace("static uint64_t remote_msg(", "static uint64_t fixture_scalar_call(", 1)
        wrapper = r'''
static uint64_t remote_msg(RemoteCall *p,uint64_t o,uint64_t selector,
                           uint64_t a,uint64_t b,uint64_t c,uint64_t d) {
    if (!fixtureUIRoute) {
        @autoreleasepool {return fixture_scalar_call(p,o,selector,a,b,c,d);}
    }
    return fixture_scalar_call(p,o,selector,a,b,c,d);
}
'''
        traced = implementation + wrapper
    return prefix.replace(original, traced) + "\n" + base.block(
        base.SOURCE, "static uint64_t eagle_remote_decimal("
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", required=True)
    parser.add_argument("--drain-each-scalar", action="store_true",
                        help="Synthetic lifetime stress; production pool behavior is unknown")
    args = parser.parse_args()
    enum_start = base.SOURCE.index("enum {\n    EagleIslandAuraGlacier")
    enum_end = base.SOURCE.index("};", enum_start) + 2
    helpers = base.SOURCE[enum_start:enum_end] + "\n" + "\n".join(
        base.block(base.SOURCE, marker) for marker in (
            "static bool eagle_island_uses_photo_texture(",
            "static uint64_t eagle_island_background_color(",
        )
    )
    style = base.block(base.SOURCE, "static bool eagle_style_island_fallback_view(")
    with tempfile.TemporaryDirectory(prefix="eagle-vector-worker-") as directory:
        directory = Path(directory)
        app = directory / "VectorWorkerQA.app"
        app.mkdir()
        source = directory / "Fixture.m"
        source.write_text(make_prefix(args.drain_each_scalar) + "\n" + helpers + "\n" +
                          base.HEADER.read_text() + "\n" + style + "\n" + MAIN)
        (app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "local.eagle.vector-worker-qa",
            "CFBundleExecutable": "VectorWorkerQA", "CFBundleName": "VectorWorkerQA",
            "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
            "CFBundleShortVersionString": "1", "MinimumOSVersion": "16.0",
            "UIDeviceFamily": [1], "UILaunchScreen": {},
        }))
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        subprocess.run(["xcrun", "clang", "-target", "arm64-apple-ios16.0-simulator", "-isysroot", sdk,
                        "-fno-objc-arc", "-fblocks", str(source), "-framework", "UIKit",
                        "-framework", "QuartzCore", "-framework", "Foundation", "-framework", "CoreGraphics",
                        "-lobjc", "-o", str(app / "VectorWorkerQA")], check=True, timeout=60)
        subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)
        subprocess.run(["xcrun", "simctl", "install", args.simulator, str(app)], check=True, timeout=30)
        environment = os.environ.copy()
        if args.drain_each_scalar:
            environment["SIMCTL_CHILD_NSZombieEnabled"] = "YES"
            print("SYNTHETIC: a separate autorelease pool drains after every scalar message; not a production assumption", flush=True)
        command = ["xcrun", "simctl", "launch", "--console", args.simulator, "local.eagle.vector-worker-qa"]
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=45, env=environment)
        except subprocess.TimeoutExpired as error:
            subprocess.run(["xcrun", "simctl", "terminate", args.simulator,
                            "local.eagle.vector-worker-qa"], capture_output=True, timeout=10)
            for output in (error.stdout, error.stderr):
                output = output or b""
                print(output.decode(errors="replace") if isinstance(output, bytes) else output)
            raise RuntimeError("Local worker fixture timed out; last printed selector is the last attempted call") from error
        output = result.stdout + "\n" + result.stderr
        print(output.strip())
        if "PASS: worker scalar calls=" not in result.stdout:
            raise RuntimeError("Local worker fixture did not complete; this is not a physical-device proof")
    print("PASS: local-only worker/UI separation; no Eagle engine or physical Apply")


if __name__ == "__main__":
    main()
