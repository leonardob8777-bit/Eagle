/*
 * Eagle's limited bridge to hotd0g by Simon Münch (lostfnm),
 * commit 74196365492f8c1132587869b60984aa7f8ab978.
 * GPL-3.0-or-later; see Hotd0gShim.m and the project notice.
 */
#ifndef EAGLE_HOTD0G_SHIM_H
#define EAGLE_HOTD0G_SHIM_H
#import <Foundation/Foundation.h>
#if EAGLE_HOTD0G_NATIVE_TEST
#import <sys/mount.h>
#endif

NS_ASSUME_NONNULL_BEGIN

void hd_set_carrier(NSData * _Nullable bookmark);
NSDictionary<NSString *, id> *hd_carrier_status_for_bookmark(NSData *bookmark);
NSDictionary<NSString *, id> *hd_signing_info(void);
NSDictionary<NSString *, id> *hd_grant_path(NSString *path);

#if EAGLE_HOTD0G_NATIVE_TEST
typedef long (*HDInodePathResolver)(char * _Nonnull, size_t, fsid_t, uint64_t);
uint64_t hd_test_scan_inode(const char * _Nonnull target, HDInodePathResolver resolver,
                            uint64_t maximumInodes);
#endif

NS_ASSUME_NONNULL_END

#endif
