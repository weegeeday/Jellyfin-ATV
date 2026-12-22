#import "JFMediaAsset.h"
#import "JFAPIClient.h"
#import "JFRuntime.h"

@interface JFMediaAssetImpl : NSObject
@end

@implementation JFMediaAssetImpl

- (NSString *)assetID {
    return JFStr(JFDict(JFState(self), @"item"), @"Id") ?: @"jf-asset";
}

- (NSString *)title {
    return JFStr(JFDict(JFState(self), @"item"), @"Name") ?: @"Untitled";
}

- (NSString *)mediaSummary {
    return JFStr(JFDict(JFState(self), @"item"), @"Overview") ?: @"";
}

- (NSString *)mediaDescription {
    return [self mediaSummary];
}

- (NSString *)mediaURL {
    return JFStr(JFState(self), @"streamURL");
}

- (long)duration {
    NSNumber *ticks = JFNum(JFDict(JFState(self), @"item"), @"RunTimeTicks");
    if (ticks) return (long)([ticks longLongValue] / 10000000LL);
    return 0;
}

- (id)mediaType {
    NSString *type = JFStr(JFDict(JFState(self), @"item"), @"Type");
    if ([type isEqualToString:@"Audio"]) {
        Class mt = BRCLS(BRMediaType);
        if ([mt respondsToSelector:@selector(song)]) return [mt performSelector:@selector(song)];
    }
    if ([type isEqualToString:@"MusicVideo"]) {
        Class mt = BRCLS(BRMediaType);
        if ([mt respondsToSelector:sel_registerName("musicVideo")]) return [mt performSelector:sel_registerName("musicVideo")];
        return [mt movie];
    }
    if ([type isEqualToString:@"Episode"]) return [BRCLS(BRMediaType) TVShow];
    return [BRCLS(BRMediaType) movie];
}

- (BOOL)hasVideoContent {
    NSString *type = JFStr(JFDict(JFState(self), @"item"), @"Type");
    return ![type isEqualToString:@"Audio"];
}
- (BOOL)isHD { return [self hasVideoContent]; }
- (NSString *)artist {
    NSDictionary *it = JFDict(JFState(self), @"item");
    NSString *aa = JFStr(it, @"AlbumArtist");
    if (aa && [aa length] > 0) return aa;
    NSArray *artists = JFArr(it, @"Artists");
    if (artists && [artists count] > 0 && [[artists objectAtIndex:0] isKindOfClass:[NSString class]]) {
        return [artists objectAtIndex:0];
    }
    return nil;
}
- (NSString *)collectionName {
    return JFStr(JFDict(JFState(self), @"item"), @"Album");
}
- (BOOL)playable { return YES; }
- (BOOL)isValid { return (JFStr(JFState(self), @"streamURL") != nil); }
- (BOOL)isScrubbable { return YES; }
- (BOOL)isAvailable { return YES; }
- (BOOL)isLocal { return NO; }

- (unsigned int)bookmarkTimeInSeconds {
    return [JFNum(JFState(self), @"resumeSeconds") unsignedIntValue];
}

- (void)setBookmarkTimeInSeconds:(unsigned int)secs {
    [JFState(self) setObject:[NSNumber numberWithUnsignedInt:secs] forKey:@"resumeSeconds"];
}

- (unsigned int)startTimeInSeconds {
    return [JFNum(JFState(self), @"resumeSeconds") unsignedIntValue];
}

- (NSString *)seriesName {
    return JFStr(JFDict(JFState(self), @"item"), @"SeriesName");
}

- (unsigned int)season {
    return [JFNum(JFDict(JFState(self), @"item"), @"ParentIndexNumber") unsignedIntValue];
}

- (unsigned int)episode {
    return [JFNum(JFDict(JFState(self), @"item"), @"IndexNumber") unsignedIntValue];
}

- (BOOL)hasCoverArt {
    return (JFStr(JFDict(JFState(self), @"item"), @"Id") != nil);
}

- (id)imageProxy {
    NSDictionary *it = JFDict(JFState(self), @"item");
    NSString *itemId = JFStr(it, @"Id");
    NSDictionary *tags = JFDict(it, @"ImageTags");
    if (!JFStr(tags, @"Primary")) {
        NSString *albId = JFStr(it, @"AlbumId");
        if (albId && [albId length] > 0) itemId = albId;
    }
    NSString *urlStr = [[JFAPIClient sharedClient] primaryImageURLForItemId:itemId maxWidth:400];
    if (!urlStr) return nil;
    return [BRCLS(BRURLImageProxy) proxyWithURL:[NSURL URLWithString:urlStr]];
}

@end

void JFRegisterMediaAssetClass(void) {
    if (!JFRegisterSubclass("JFMediaAsset", "BRXMLMediaAsset", [JFMediaAssetImpl class])) {
        JFRegisterSubclass("JFMediaAsset", "BRBaseMediaAsset", [JFMediaAssetImpl class]);
    }
}

id JFCreateMediaAsset(NSDictionary *item,
                      NSString *streamURL,
                      NSString *msId,
                      NSString *sessionId,
                      unsigned int resumeSecs) {
    JFRegisterMediaAssetClass();
    Class cls = objc_getClass("JFMediaAsset");
    id asset = [[[cls alloc] initWithMediaProvider:nil] autorelease];
    NSMutableDictionary *st = JFState(asset);
    if (item)      [st setObject:item forKey:@"item"];
    if (streamURL) [st setObject:streamURL forKey:@"streamURL"];
    if (msId)      [st setObject:msId forKey:@"mediaSourceId"];
    if (sessionId) [st setObject:sessionId forKey:@"playSessionId"];
    [st setObject:[NSNumber numberWithUnsignedInt:resumeSecs] forKey:@"resumeSeconds"];

    if ([asset respondsToSelector:@selector(setDictionary:)]) {
        NSMutableDictionary *xmlDict = [NSMutableDictionary dictionary];
        NSString *itemId = JFStr(item, @"Id");
        NSString *name   = JFStr(item, @"Name");
        NSString *ov     = JFStr(item, @"Overview");
        NSNumber *ticks  = JFNum(item, @"RunTimeTicks");
        if (itemId) [xmlDict setObject:itemId forKey:@"id"];
        if (name)   [xmlDict setObject:name forKey:@"title"];
        if (ov)     [xmlDict setObject:ov forKey:@"description"];
        if (ticks && [ticks longLongValue] > 0) {
            [xmlDict setObject:[NSNumber numberWithLong:(long)([ticks longLongValue] / 10000000LL)] forKey:@"duration"];
        }
        if (streamURL) [xmlDict setObject:streamURL forKey:@"mediaURL"];
        NSString *imgUrl = [[JFAPIClient sharedClient] primaryImageURLForItemId:itemId maxWidth:400];
        if (imgUrl) [xmlDict setObject:imgUrl forKey:@"imageURL"];
        [asset performSelector:@selector(setDictionary:) withObject:xmlDict];
    }
    return asset;
}

@interface JFPlaybackManager ()
@property (nonatomic, retain) id currentAsset;
@property (nonatomic, retain) NSTimer *progressTimer;
@end

@implementation JFPlaybackManager

@synthesize currentAsset = _currentAsset;
@synthesize progressTimer = _progressTimer;

+ (JFPlaybackManager *)sharedManager {
    static JFPlaybackManager *mgr = nil;
    if (!mgr) mgr = [[JFPlaybackManager alloc] init];
    return mgr;
}

- (void)dealloc {
    [_progressTimer invalidate];
    [_progressTimer release];
    [_currentAsset release];
    [super dealloc];
}

- (void)playAsset:(id)asset {
    if (!asset) return;
    [self stopTracking];
    self.currentAsset = asset;

    NSMutableDictionary *st = JFState(asset);
    unsigned int resumeSecs = [JFNum(st, @"resumeSeconds") unsignedIntValue];
    long long startTicks = (long long)resumeSecs * 10000000LL;

    [[JFAPIClient sharedClient] reportPlaybackStart:[asset performSelector:@selector(assetID)]
                                      mediaSourceId:JFStr(st, @"mediaSourceId")
                                      playSessionId:JFStr(st, @"playSessionId")
                                      positionTicks:startTicks];

    NSMutableDictionary *opts = [NSMutableDictionary dictionary];
    if (resumeSecs > 0) {
        [opts setObject:[NSNumber numberWithUnsignedInt:resumeSecs] forKey:@"BRMediaPlayerStartTime"];
    }

    id pm = [BRCLS(BRMediaPlayerManager) singleton];
    NSError *err = nil;
    id player = nil;
    if ([pm respondsToSelector:@selector(playerForMediaAsset:error:)]) {
        player = [pm playerForMediaAsset:asset error:&err];
    }

    if (player) {
        [pm presentPlayer:player options:([opts count] > 0 ? opts : nil)];
    } else {
        [pm presentMediaAsset:asset options:([opts count] > 0 ? opts : nil)];
    }

    self.progressTimer = [NSTimer scheduledTimerWithTimeInterval:10.0
                                                          target:self
                                                        selector:@selector(pollPlaybackProgress:)
                                                        userInfo:nil
                                                         repeats:YES];
}

- (void)playAudioTrackList:(NSArray *)assets startIndex:(long)startIndex {
    if (!assets || [assets count] == 0) return;
    if (startIndex < 0 || startIndex >= (long)[assets count]) startIndex = 0;

    id firstAsset = [assets objectAtIndex:(NSUInteger)startIndex];
    [self stopTracking];
    self.currentAsset = firstAsset;

    NSMutableDictionary *st = JFState(firstAsset);
    [[JFAPIClient sharedClient] reportPlaybackStart:[firstAsset performSelector:@selector(assetID)]
                                      mediaSourceId:JFStr(st, @"mediaSourceId")
                                      playSessionId:JFStr(st, @"playSessionId")
                                      positionTicks:0];

    id pm = [BRCLS(BRMediaPlayerManager) singleton];
    NSError *err = nil;
    id player = nil;
    SEL listPlayerSel = sel_registerName("playerForMediaAssetAtIndex:inTrackList:error:");
    if ([pm respondsToSelector:listPlayerSel]) {
        player = ((id (*)(id, SEL, long, id, NSError **))objc_msgSend)(pm, listPlayerSel, startIndex, assets, &err);
    }

    if (player) {
        [pm presentPlayer:player options:nil];
    } else {
        SEL presentListSel = sel_registerName("presentMediaAssetAtIndex:inTrackList:options:");
        if ([pm respondsToSelector:presentListSel]) {
            ((void (*)(id, SEL, long, id, id))objc_msgSend)(pm, presentListSel, startIndex, assets, nil);
        } else {
            [self playAsset:firstAsset];
            return;
        }
    }

    self.progressTimer = [NSTimer scheduledTimerWithTimeInterval:10.0
                                                          target:self
                                                        selector:@selector(pollPlaybackProgress:)
                                                        userInfo:nil
                                                         repeats:YES];
}

- (id)activeAudioPlayer {
    id pm = [BRCLS(BRMediaPlayerManager) singleton];
    if (!pm) return nil;
    id player = nil;
    SEL audioSel = sel_registerName("activeAudioPlayer");
    if ([pm respondsToSelector:audioSel]) {
        player = ((id (*)(id, SEL))objc_msgSend)(pm, audioSel);
    }
    if (!player && [pm respondsToSelector:@selector(activePlayer)]) {
        id ap = [pm activePlayer];
        id media = (ap && [ap respondsToSelector:@selector(media)]) ? [ap media] : nil;
        if (media && [media respondsToSelector:@selector(hasVideoContent)]) {
            BOOL hasVideo = ((BOOL (*)(id, SEL))objc_msgSend)(media, @selector(hasVideoContent));
            if (!hasVideo) player = ap;
        }
    }
    if (!player) return nil;
    if ([player respondsToSelector:@selector(playerState)] && [player playerState] == 0) {
        return nil;
    }
    id media = [player respondsToSelector:@selector(media)] ? [player media] : nil;
    if (!media) return nil;
    return player;
}

- (NSDictionary *)nowPlayingItem {
    id player = [self activeAudioPlayer];
    if (!player) return nil;
    id media = [player media];
    return media ? JFDict(JFState(media), @"item") : nil;
}

- (NSString *)nowPlayingSummary {
    id player = [self activeAudioPlayer];
    if (!player) return nil;
    id media = [player media];
    if (!media) return nil;
    NSString *title = [media respondsToSelector:@selector(title)] ? [media performSelector:@selector(title)] : nil;
    NSString *artist = [media respondsToSelector:@selector(artist)] ? [media performSelector:@selector(artist)] : nil;
    if (!title || [title length] == 0) title = @"Music";
    NSString *text = (artist && [artist length] > 0)
        ? [NSString stringWithFormat:@"%@ - %@", artist, title]
        : title;
    if ([text length] > 38) {
        text = [[text substringToIndex:35] stringByAppendingString:@"..."];
    }
    BOOL paused = ([player respondsToSelector:@selector(playerState)] && [player playerState] == 2);
    return paused ? [NSString stringWithFormat:@"Paused: %@", text] : text;
}

- (BOOL)presentNowPlaying {
    id player = [self activeAudioPlayer];
    if (!player) return NO;
    id pm = [BRCLS(BRMediaPlayerManager) singleton];
    if (!pm) return NO;
    [pm presentPlayer:player options:nil];
    return YES;
}

- (void)pollPlaybackProgress:(NSTimer *)timer {
    (void)timer;
    if (!self.currentAsset) {
        [self stopTracking];
        return;
    }
    id pm = [BRCLS(BRMediaPlayerManager) singleton];
    id player = [pm activePlayer];
    if (!player) player = [self activeAudioPlayer];
    NSMutableDictionary *st = JFState(self.currentAsset);

    id curMedia = (player && [player respondsToSelector:@selector(media)]) ? [player media] : nil;
    if (!player || !curMedia || ([player respondsToSelector:@selector(playerState)] && [player playerState] == 0)) {
        unsigned int lastSecs = [JFNum(st, @"resumeSeconds") unsignedIntValue];
        [[JFAPIClient sharedClient] reportPlaybackStopped:[self.currentAsset performSelector:@selector(assetID)]
                                            mediaSourceId:JFStr(st, @"mediaSourceId")
                                            playSessionId:JFStr(st, @"playSessionId")
                                            positionTicks:(long long)lastSecs * 10000000LL];
        [self stopTracking];
        return;
    }

    if (curMedia != self.currentAsset) {
        // Track advanced in a music playlist/album queue
        unsigned int lastSecs = [JFNum(st, @"resumeSeconds") unsignedIntValue];
        [[JFAPIClient sharedClient] reportPlaybackStopped:[self.currentAsset performSelector:@selector(assetID)]
                                            mediaSourceId:JFStr(st, @"mediaSourceId")
                                            playSessionId:JFStr(st, @"playSessionId")
                                            positionTicks:(long long)lastSecs * 10000000LL];
        if (JFDict(JFState(curMedia), @"item")) {
            self.currentAsset = curMedia;
            st = JFState(self.currentAsset);
            [[JFAPIClient sharedClient] reportPlaybackStart:[self.currentAsset performSelector:@selector(assetID)]
                                              mediaSourceId:JFStr(st, @"mediaSourceId")
                                              playSessionId:JFStr(st, @"playSessionId")
                                              positionTicks:0];
        } else {
            [self stopTracking];
            return;
        }
    }

    double elapsed = [player elapsedTime];
    if (elapsed >= 0) {
        [st setObject:[NSNumber numberWithUnsignedInt:(unsigned int)elapsed] forKey:@"resumeSeconds"];
        long long ticks = (long long)(elapsed * 10000000.0);
        BOOL paused = ([player playerState] == 2);
        [[JFAPIClient sharedClient] reportPlaybackProgress:[self.currentAsset performSelector:@selector(assetID)]
                                             mediaSourceId:JFStr(st, @"mediaSourceId")
                                             playSessionId:JFStr(st, @"playSessionId")
                                             positionTicks:ticks
                                                  isPaused:paused];
    }
}

- (void)stopTracking {
    [self.progressTimer invalidate];
    self.progressTimer = nil;
    self.currentAsset = nil;
}

@end
