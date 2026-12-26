//
//  Eagle-Bridging-Header.h
//  Eagle
//

@import UIKit;
#import <Foundation/Foundation.h>

#import "darksword.h"
#import "offsets.h"
#import "utils.h"
#import "vnode.h"
#import "apfs.h"
#import "vfs.h"
#import "sbx.h"
#import "IconServices.h"
#import "rc.h"
#import "RemoteCall.h"
#import "EagleNativeRemoteLease.h"
#import "decrypt.h"
#import "persistence.h"
#import "ota.h"
#import "screentime.h"
#import "EagleCore/PosterBoard/EagleKamuiBridge.h"
#import "EagleAdapters/Hotd0g/Hotd0gShim.h"
#import "EagleServices/Diagnostics/EagleDiagnosticSink.h"
#import "EagleAdapters/AuraStudio/EagleAuraSignatureFrames.h"
#import "EagleAdapters/AuraStudio/EagleDockSignatureFrames.h"
#import "Terminus/sources/krw/krw.h"
#import "TerminusRemote/EagleTerminusSpringBoardPreflight.h"
#import "TerminusRemote/EagleTerminusLegacyRemoteSession.h"
#import "TerminusIdentity/EagleTerminusSelfIdentity.h"

#import <zlib.h>

long findcachedataoff(const char * _Nonnull mgkey);
void EagleClearIconCache(void);

@interface UIDevice(Private)
+ (BOOL)_hasHomeButton;
@end

void test(NSString * _Nonnull path);

#import "EagleAdapters/Preferences/EagleEnginePreferences.h"
