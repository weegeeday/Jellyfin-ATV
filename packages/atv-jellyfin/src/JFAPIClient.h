#import <Foundation/Foundation.h>

typedef void (^JFJSONCallback)(id json, NSError *error);

@interface JFAPIClient : NSObject

+ (JFAPIClient *)sharedClient;

// Authentication
- (void)initiateQuickConnectWithCompletion:(JFJSONCallback)completion;
- (void)checkQuickConnectSecret:(NSString *)secret completion:(JFJSONCallback)completion;
- (void)authenticateWithQuickConnectSecret:(NSString *)secret completion:(JFJSONCallback)completion;
- (void)fetchPublicUsersWithCompletion:(JFJSONCallback)completion;
- (void)authenticateUsername:(NSString *)username password:(NSString *)password completion:(JFJSONCallback)completion;

// Libraries & Browsing
- (void)fetchUserViewsWithCompletion:(JFJSONCallback)completion;
- (void)fetchResumeItemsWithCompletion:(JFJSONCallback)completion;
- (void)fetchNextUpWithCompletion:(JFJSONCallback)completion;
- (void)fetchItemsInParent:(NSString *)parentId includeTypes:(NSString *)types completion:(JFJSONCallback)completion;
- (void)fetchItemsInParent:(NSString *)parentId
              includeTypes:(NSString *)types
                    sortBy:(NSString *)sortBy
                 sortOrder:(NSString *)sortOrder
                extraQuery:(NSString *)extraQuery
                startIndex:(NSInteger)startIndex
                     limit:(NSInteger)limit
                completion:(JFJSONCallback)completion;
- (void)fetchGenresInParent:(NSString *)parentId includeTypes:(NSString *)types isMusic:(BOOL)isMusic startIndex:(NSInteger)startIndex limit:(NSInteger)limit completion:(JFJSONCallback)completion;
- (void)fetchArtistsInParent:(NSString *)parentId albumArtistsOnly:(BOOL)albumOnly startIndex:(NSInteger)startIndex limit:(NSInteger)limit completion:(JFJSONCallback)completion;
- (void)fetchRandomAudioInParent:(NSString *)parentId limit:(int)limit completion:(JFJSONCallback)completion;
- (void)fetchTracksInAlbum:(NSString *)albumId startIndex:(NSInteger)startIndex limit:(NSInteger)limit completion:(JFJSONCallback)completion;
- (void)fetchSeasonsForSeries:(NSString *)seriesId completion:(JFJSONCallback)completion;
- (void)fetchEpisodesForSeries:(NSString *)seriesId seasonId:(NSString *)seasonId completion:(JFJSONCallback)completion;
- (void)fetchItemDetails:(NSString *)itemId completion:(JFJSONCallback)completion;
- (void)searchItems:(NSString *)query completion:(JFJSONCallback)completion;

// Playback URL & Progress Reporting
- (BOOL)canDirectPlayMediaSource:(NSDictionary *)mediaSource subtitleStreamIndex:(NSInteger)subIndex;
- (NSString *)playbackURLForItem:(NSDictionary *)item
                     mediaSource:(NSDictionary *)mediaSource
                audioStreamIndex:(NSInteger)audioIndex
             subtitleStreamIndex:(NSInteger)subIndex
                   playSessionId:(NSString *)sessionId
                    isDirectPlay:(BOOL *)outDirectPlay;
- (NSString *)primaryImageURLForItemId:(NSString *)itemId maxWidth:(int)maxWidth;

- (void)reportPlaybackStart:(NSString *)itemId mediaSourceId:(NSString *)msId playSessionId:(NSString *)sessionId positionTicks:(long long)ticks;
- (void)reportPlaybackProgress:(NSString *)itemId mediaSourceId:(NSString *)msId playSessionId:(NSString *)sessionId positionTicks:(long long)ticks isPaused:(BOOL)paused;
- (void)reportPlaybackStopped:(NSString *)itemId mediaSourceId:(NSString *)msId playSessionId:(NSString *)sessionId positionTicks:(long long)ticks;

@end
