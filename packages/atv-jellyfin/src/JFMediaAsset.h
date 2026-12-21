#import "BackRowHeaders.h"

void JFRegisterMediaAssetClass(void);

id JFCreateMediaAsset(NSDictionary *item,
                      NSString *streamURL,
                      NSString *msId,
                      NSString *sessionId,
                      unsigned int resumeSecs);

@interface JFPlaybackManager : NSObject
+ (JFPlaybackManager *)sharedManager;
- (void)playAsset:(id)asset;
@end
