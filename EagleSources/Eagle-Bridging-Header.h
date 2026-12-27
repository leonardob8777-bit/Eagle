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

// Defined in TerminusRemote/EagleTerminusLegacyRCCompat.m. That header is kept
// out of this bridging header so its shim #defines (kread64 -> etrc_kread64,
// proc_self, ...) don't leak into Swift; forward-declare just this one read.
int terminus_kread64_checked(uint64_t va, uint64_t * _Nullable out);

// LaraKRW sealed-box door (defined in EagleSources/LaraKRW/lk_shim.m). The lara
// engine's own symbols are renamed via LaraKRW_prefix.h so they never clash with
// DarkSword/Terminus; only these lk_* entry points are exposed to Swift. They
// run an isolated kernel read/write check and do NOT enable Prepare or effects.
int lk_init(void);
int lk_selftest(void);
void lk_fini(void);
uint64_t lk_kbase_get(void);

// lara offsets-profile accessors, used by the sealed profile updater
// (LKProfileUpdater, in EagleSources/LaraKRW/lk_profile_updater.swift). These
// names are NOT sealed (they are lara-only, with no DarkSword/Terminus clash),
// so they are declared here directly rather than by importing offsets_profile.h
// — importing that header would pull in LaraKRW_prefix.h and rename DarkSword.
#include <stdbool.h>
#include <stddef.h>
const char *lara_profile_current_machine(void);
const char *lara_profile_current_build(void);
const char *lara_profile_current_kernel_uuid(void);
const char *lara_profile_pubkey_fpr(void);
const char *lara_profile_cached_path(const char *machine, const char *build);
bool lara_profile_supported(const char *machine, const char *build);
bool lara_profile_verify_signed_bytes(const uint8_t *bytes, size_t len,
                                      const char *machine, const char *build,
                                      bool apply, char *err, size_t errsz);
bool lara_profile_load_cached_signed(const char *machine, const char *build,
                                     bool apply, char *err, size_t errsz);

@interface UIDevice(Private)
+ (BOOL)_hasHomeButton;
@end

void test(NSString * _Nonnull path);

#import "EagleAdapters/Preferences/EagleEnginePreferences.h"
