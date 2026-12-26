#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

enum { EagleAuraSignatureFrameCount = 48, EagleAuraSignatureDotCount = 48 };
#define EAGLE_AURA_SIGNATURE_WIDTH 134.0
#define EAGLE_AURA_SIGNATURE_HEIGHT 44.0
#define EAGLE_AURA_SIGNATURE_SCALE 3.0
#define EAGLE_AURA_SIGNATURE_DURATION 2.4
#define EAGLE_AURA_SIGNATURE_DOT_DIAMETER 1.5
#define EAGLE_AURA_SIGNATURE_SHADOW_RADIUS 14.0
#define EAGLE_AURA_SIGNATURE_SHADOW_OPACITY 0.85

/// One immutable 48-frame cache (~10.2 MB decoded), drawn in Eagle itself.
/// Every frame has a white capsule and 48 black dots around its entire edge.
/// The pattern advances one dot spacing per cycle, closing without a jump.
FOUNDATION_EXPORT NSArray<UIImage *> *EagleAuraSignatureFrames(void);
FOUNDATION_EXPORT UIImage *EagleAuraSignatureFrameAtIndex(NSUInteger index);
FOUNDATION_EXPORT UIImage *EagleAuraSignatureFrameAtPhase(double phase);

NS_ASSUME_NONNULL_END
