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
- (void)playAudioTrackList:(NSArray *)assets startIndex:(long)startIndex;
- (id)activeAudioPlayer;
- (NSDictionary *)nowPlayingItem;
- (NSString *)nowPlayingSummary;
- (BOOL)presentNowPlaying;
@end
