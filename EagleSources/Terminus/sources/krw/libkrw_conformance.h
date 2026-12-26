#import "krw.h"

NS_ASSUME_NONNULL_BEGIN

typedef BOOL (^krw_write64_block_t)(uint64_t address,
                                    uint64_t value,
                                    NSError **error);

/// Runs a libkrw-style conformance sequence against a temporary, real kernel
/// heap allocation owned by a Mach receive right. This is intentionally
/// exact-build gated; every kernel layout constant is verified from the
/// matching IDA DB. The direct qword writer is supplied by KRWContext so the
/// receive-queue limit can be verified through mach_port_get_attributes while
/// the complete neighboring qword is preserved and restored exactly.
FOUNDATION_EXPORT BOOL KRWRunLibKRWConformance(
    uint64_t kernelBase,
    uint64_t kernelSlide,
    krw_write64_block_t write64,
    krw_log_block_t logger,
    NSError **error);

NS_ASSUME_NONNULL_END
