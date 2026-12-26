#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
enum { EagleDockSignatureFrameCount = 48, EagleDockSignatureValueCount = 49 };
#define EAGLE_DOCK_SIGNATURE_DURATION 2.4
#define EAGLE_DOCK_SIGNATURE_DECODED_LIMIT (32u * 1024u * 1024u)
#define EAGLE_DOCK_SIGNATURE_DOT_DIAMETER 1.5
#define EAGLE_DOCK_SIGNATURE_SHADOW_RADIUS 14.0
#define EAGLE_DOCK_SIGNATURE_SHADOW_OPACITY 0.85

/// Local, size-specific Core Animation mask and full-perimeter black dots.
/// Frames contain transparent pixels and black dots only; the native Dock
/// owns the white body and its measured corner curve. One geometry is cached.
FOUNDATION_EXPORT NSArray<UIImage *> *EagleDockSignatureFrames(CGSize size, CGFloat cornerRadius, BOOL continuous);
FOUNDATION_EXPORT UIImage * _Nullable EagleDockSignatureBodyImage(CGSize size, CGFloat cornerRadius, BOOL continuous);
FOUNDATION_EXPORT UIImage * _Nullable EagleDockSignatureFrameAtPhase(CGSize size, CGFloat cornerRadius, BOOL continuous, double phase);
NS_ASSUME_NONNULL_END
