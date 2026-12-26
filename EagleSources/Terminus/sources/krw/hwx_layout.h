#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

enum {
    KRWHWXNativeReadMapCount = 4,
    KRWHWXGenericReadPromotedMapCount = 2,
    KRWHWXGenericReadCommonMapCount = 2,
    KRWHWXGenericReadPlaneCount =
        KRWHWXGenericReadPromotedMapCount + KRWHWXGenericReadCommonMapCount,
    KRWHWXMaximumZeroMapPairs = 2,
};

// Resolved from the sealed HWX runtime section, symbol table, and relocation
// table. Offsets are file-relative and point at PlanarMap descriptions.
typedef struct {
    NSUInteger mapFileOffsets[KRWHWXNativeReadMapCount];
    NSUInteger commonInputIndex;
    NSUInteger vectorCapacityRecords;
} KRWHWXNativeReadLayout;

// The generic H16/H18 carrier promotes two ordinary maps into the compiler's
// existing two-member common group. Symbol relocations are file-relative.
typedef struct {
    NSUInteger promotedMapFileOffsets[KRWHWXGenericReadPromotedMapCount];
    NSUInteger promotedPrefixRelocationFileOffsets[
        KRWHWXGenericReadPromotedMapCount];
    NSUInteger promotedGroupRelocationFileOffsets[
        KRWHWXGenericReadPromotedMapCount];
    NSUInteger commonMapFileOffsets[KRWHWXGenericReadCommonMapCount];
    uint32_t commonSymbol;
    NSUInteger commonInputIndex;
    NSUInteger vectorCapacityRecords;
    NSUInteger sourceRunLength;
} KRWHWXGenericReadLayout;

typedef struct {
    NSUInteger pairCount;
    NSUInteger lowMapFileOffsets[KRWHWXMaximumZeroMapPairs];
    NSUInteger highMapFileOffsets[KRWHWXMaximumZeroMapPairs];
} KRWHWXZeroMapLayout;

FOUNDATION_EXPORT BOOL KRWHWXResolveNativeReadLayout(
    NSData *data,
    const uint32_t *requiredPlanes,
    KRWHWXNativeReadLayout *layout,
    NSString * _Nullable * _Nullable errorMessage);

FOUNDATION_EXPORT BOOL KRWHWXResolveGenericReadLayout(
    NSData *data,
    const uint32_t *requiredPlanes,
    KRWHWXGenericReadLayout *layout,
    NSString * _Nullable * _Nullable errorMessage);

FOUNDATION_EXPORT BOOL KRWHWXResolveZeroMapLayout(
    NSData *data,
    NSUInteger expectedPairCount,
    KRWHWXZeroMapLayout *layout,
    NSString * _Nullable * _Nullable errorMessage);

NS_ASSUME_NONNULL_END
