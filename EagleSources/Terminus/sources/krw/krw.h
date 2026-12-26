#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^krw_log_block_t)(NSString *line);

typedef NS_ENUM(NSInteger, KRWStatus) {
    KRWStatusOK = 0,
    KRWStatusSlideStaged = 1,
    KRWStatusNotReady = -1,
    KRWStatusInvalidArgument = -2,
    KRWStatusOutOfRange = -3,
    KRWStatusPrimitiveFailed = -4,
    KRWStatusVerificationFailed = -5,
};

typedef NS_OPTIONS(uint64_t, KRWCapabilities) {
    KRWCapabilityBootKCRead = 1ULL << 0,
    KRWCapabilityBootKCWrite = 1ULL << 1,
    KRWCapabilityUnalignedBufferIO = 1ULL << 2,
    KRWCapabilityExactRelayRestore = 1ULL << 3,
    // A zero-first diagnostic carrier exists. This does not imply arbitrary
    // write support; check KRWCapabilityArbitraryMappedWrite separately.
    KRWCapabilityTransientZeroWrite = 1ULL << 4,
    KRWCapabilityArbitraryMappedRead = 1ULL << 5,
    KRWCapabilityArbitraryMappedWrite = 1ULL << 6,
    KRWCapabilityCrossQwordIO = 1ULL << 7,
    KRWCapabilityCrossPageIO = 1ULL << 8,
    KRWCapabilityNeighborPreserving = 1ULL << 9,
    KRWCapabilityNoTargetZero = 1ULL << 10,
    // The session survives separate API calls. This bit does not mean ANE
    // has stopped or that reads and writes use a reusable carrier.
    KRWCapabilityPersistentLifecycle = 1ULL << 11,
};

typedef struct {
    uint64_t kernelSlide;
    uint64_t kernelBase;
    uint64_t readableBase;
    uint64_t readableSize;
    uint64_t capabilities;
    /// Native aligned read width used to compose public buffer reads.
    size_t primitiveReadSize;
    /// Required mapped bytes following each aligned primitive read target.
    size_t sourceGuardSize;
    /// Bytes copied by one acknowledged bulk-cache window.
    size_t bulkReadWindowSize;
    /// Start address of a reversible kernel scratch span, or zero if absent.
    /// Carrier setup and explicit proofs use this span, then restore it.
    /// Callers must snapshot and restore every byte they modify and must not
    /// run a KRW proof while the span is borrowed.
    uint64_t reversibleScratchBase;
    /// Scratch span size in bytes, valid only for the current KRW session.
    size_t reversibleScratchSize;
} KRWInfo;

/// Process-wide, serialized Terminus boundary. The caller supplies a mapped
/// canonical kernel range, including the reported read source guard. On build
/// 24B156 for iPad16,1 or iPhone12,8, initialization creates a socket carrier
/// and stops ANE.
/// Public buffer reads and writes then use the socket in chunks of at most
/// eight bytes, with write readback and rollback on failure.
FOUNDATION_EXPORT int krw_init(krw_log_block_t _Nullable logger);
FOUNDATION_EXPORT int krw_deinit(void);
FOUNDATION_EXPORT int krw_kreadbuf(uint64_t kaddr,
                                   void *output,
                                   size_t size);
/// Opens the exact profile's acknowledged host_statistics64 cache session.
/// Repeated reads in the current 16-byte window need no ANE model load.
/// Always pair a successful begin with krw_kread_bulk_session_end().
/// While open, krw_kreadbuf() and krw_kwritebuf() share this fast backend.
/// Unavailable on the 24B156 socket targets after carrier setup.
FOUNDATION_EXPORT int krw_kread_bulk_session_begin(void);
FOUNDATION_EXPORT int krw_kread_bulk_session_end(void);
/// Exact aligned-qword store observed through an open bulk session.
/// Unavailable on the 24B156 socket targets after carrier setup.
FOUNDATION_EXPORT int krw_kwrite64_observed(uint64_t kaddr, uint64_t value);
/// Atomic unsigned-max qword store: the target becomes max(old, value) in one
/// carrier transaction. No transient zero, so it is safe for live kernel
/// fields whose new value is numerically greater than the current one.
/// Unavailable on the 24B156 socket targets after ANE stops.
FOUNDATION_EXPORT int krw_kmax64(uint64_t kaddr, uint64_t value);
/// Set exactly eight bytes to zero. The 24B156 socket routes use the
/// socket; other profiles use the ANE zero carrier. Callers must account for
/// every field in those eight bytes.
FOUNDATION_EXPORT int krw_kzero64(uint64_t kaddr);
/// Exact aligned-qword store. On the 24B156 socket targets this uses the
/// socket and checks the target after writing. On transient-zero profiles it composes
/// zero+unsigned-max; callers must keep the target owner quiescent until
/// that sequence returns.
FOUNDATION_EXPORT int krw_kwrite64_exact(uint64_t kaddr, uint64_t value);
/// Drains every delayed ANE unload queued before this serialized call.
FOUNDATION_EXPORT int krw_transport_quiesce(uint32_t timeout_ms);
FOUNDATION_EXPORT int krw_kwritebuf(uint64_t kaddr,
                                    const void *input,
                                    size_t size);
FOUNDATION_EXPORT BOOL krw_is_ready(void);
FOUNDATION_EXPORT KRWInfo krw_info(void);
FOUNDATION_EXPORT NSString *krw_last_error(void);
FOUNDATION_EXPORT int krw_run_probe(void);
/// Bounded read/write/restore regression for the acknowledged bulk backend.
FOUNDATION_EXPORT int krw_run_bulk_probe(void);

NS_ASSUME_NONNULL_END
