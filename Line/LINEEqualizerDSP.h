#import <Foundation/Foundation.h>
#import <MediaToolbox/MediaToolbox.h>

NS_ASSUME_NONNULL_BEGIN
@interface LINEEqualizerDSP : NSObject
- (void)configureEnabled:(BOOL)enabled gains:(NSArray<NSNumber *> *)gains preamp:(float)preamp NS_SWIFT_NAME(configure(enabled:gains:preamp:));
- (nullable MTAudioProcessingTapRef)makeTap CF_RETURNS_RETAINED;
@end
NS_ASSUME_NONNULL_END
