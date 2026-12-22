#import "JFAPIClient.h"
#import "JFConfig.h"
#import "JFRuntime.h"

static NSString *JFURLEncode(NSString *str) {
    if (!str) return @"";
    CFStringRef escaped = CFURLCreateStringByAddingPercentEscapes(
        kCFAllocatorDefault,
        (CFStringRef)str,
        NULL,
        (CFStringRef)@"!*'();:@&=+$,/?%#[] ",
        kCFStringEncodingUTF8
    );
    return [(NSString *)escaped autorelease];
}

@implementation JFAPIClient

+ (JFAPIClient *)sharedClient {
    static JFAPIClient *client = nil;
    if (!client) {
        client = [[JFAPIClient alloc] init];
    }
    return client;
}

- (NSString *)authHeaderValue {
    JFConfig *cfg = [JFConfig sharedConfig];
    NSString *device = [cfg deviceModelName] ?: @"AppleTV";
    NSString *deviceId = cfg.deviceId ?: @"atv-unknown";
    if (cfg.accessToken && [cfg.accessToken length] > 0) {
        return [NSString stringWithFormat:
                @"MediaBrowser Client=\"ATV-Jellyfin\", Device=\"%@\", DeviceId=\"%@\", Version=\"1.0\", Token=\"%@\"",
                device, deviceId, cfg.accessToken];
    }
    return [NSString stringWithFormat:
            @"MediaBrowser Client=\"ATV-Jellyfin\", Device=\"%@\", DeviceId=\"%@\", Version=\"1.0\"",
            device, deviceId];
}

- (void)requestMethod:(NSString *)method path:(NSString *)path body:(NSDictionary *)body completion:(JFJSONCallback)completion {
    JFConfig *cfg = [JFConfig sharedConfig];
    if (![cfg isServerConfigured]) {
        if (completion) {
            NSError *err = [NSError errorWithDomain:@"JFAPI" code:-1 userInfo:[NSDictionary dictionaryWithObject:@"Jellyfin ServerURL not configured in /etc/jellyfin-atv.plist" forKey:NSLocalizedDescriptionKey]];
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, err); });
        }
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@%@", cfg.serverURL, path];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        if (completion) {
            NSError *err = [NSError errorWithDomain:@"JFAPI" code:-2 userInfo:[NSDictionary dictionaryWithObject:@"Invalid URL" forKey:NSLocalizedDescriptionKey]];
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, err); });
        }
        return;
    }

    NSMutableURLRequest *req = [BRCLS(NSMutableURLRequest) requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12.0];
    [req setHTTPMethod:method];
    NSString *authHdr = [self authHeaderValue];
    [req setValue:authHdr forHTTPHeaderField:@"Authorization"];
    [req setValue:authHdr forHTTPHeaderField:@"X-Emby-Authorization"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    if (body) {
        NSData *jsonData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
        [req setHTTPBody:jsonData];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    } else if ([method isEqualToString:@"POST"]) {
        [req setHTTPBody:[NSData data]];
        [req setValue:@"0" forHTTPHeaderField:@"Content-Length"];
    }

    JFJSONCallback cb = [completion copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSURLResponse *resp = nil;
        NSError *netErr = nil;
        NSData *data = [BRCLS(NSURLConnection) sendSynchronousRequest:req returningResponse:&resp error:&netErr];
        id parsed = nil;
        NSError *finalErr = netErr;

        Class httpRespCls = objc_getClass("NSHTTPURLResponse");
        if (!finalErr && httpRespCls && [resp isKindOfClass:httpRespCls]) {
            NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
            if (code < 200 || code >= 300) {
                NSString *msg = [NSString stringWithFormat:@"HTTP %ld", (long)code];
                finalErr = [NSError errorWithDomain:@"JFAPI" code:code userInfo:[NSDictionary dictionaryWithObject:msg forKey:NSLocalizedDescriptionKey]];
            }
        }
        if (!finalErr && data && [data length] > 0) {
            NSError *parseErr = nil;
            parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseErr];
            if (parseErr) {
                finalErr = parseErr;
            }
        }

        [parsed retain];
        [finalErr retain];
        if (cb) {
            dispatch_async(dispatch_get_main_queue(), ^{
                cb(parsed, finalErr);
                [parsed release];
                [finalErr release];
                [cb release];
            });
        } else {
            [parsed release];
            [finalErr release];
        }
        [pool drain];
    });
}

#pragma mark - Auth

- (void)initiateQuickConnectWithCompletion:(JFJSONCallback)completion {
    [self requestMethod:@"POST" path:@"/QuickConnect/Initiate" body:nil completion:completion];
}

- (void)checkQuickConnectSecret:(NSString *)secret completion:(JFJSONCallback)completion {
    NSString *path = [NSString stringWithFormat:@"/QuickConnect/Connect?secret=%@", JFURLEncode(secret)];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)authenticateWithQuickConnectSecret:(NSString *)secret completion:(JFJSONCallback)completion {
    NSDictionary *body = [NSDictionary dictionaryWithObject:(secret ?: @"") forKey:@"Secret"];
    [self requestMethod:@"POST" path:@"/Users/AuthenticateWithQuickConnect" body:body completion:completion];
}

- (void)fetchPublicUsersWithCompletion:(JFJSONCallback)completion {
    [self requestMethod:@"GET" path:@"/Users/Public" body:nil completion:completion];
}

- (void)authenticateUsername:(NSString *)username password:(NSString *)password completion:(JFJSONCallback)completion {
    NSDictionary *body = [NSDictionary dictionaryWithObjectsAndKeys:
                          (username ?: @""), @"Username",
                          (password ?: @""), @"Pw",
                          nil];
    [self requestMethod:@"POST" path:@"/Users/AuthenticateByName" body:body completion:completion];
}

#pragma mark - Browsing

- (void)fetchUserViewsWithCompletion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    NSString *path = [NSString stringWithFormat:@"/Users/%@/Views", JFURLEncode(uid)];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchResumeItemsWithCompletion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    NSString *path = [NSString stringWithFormat:@"/Users/%@/Items/Resume?Limit=24&Recursive=true&MediaTypes=Video&Fields=Overview,MediaSources,RunTimeTicks,UserData,OfficialRating,CommunityRating,Genres", JFURLEncode(uid)];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchNextUpWithCompletion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    NSString *path = [NSString stringWithFormat:@"/Shows/NextUp?UserId=%@&Limit=24&Fields=Overview,MediaSources,RunTimeTicks,UserData,OfficialRating,CommunityRating,Genres", JFURLEncode(uid)];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchItemsInParent:(NSString *)parentId includeTypes:(NSString *)types completion:(JFJSONCallback)completion {
    [self fetchItemsInParent:parentId includeTypes:types sortBy:@"SortName" sortOrder:@"Ascending" extraQuery:nil startIndex:0 limit:200 completion:completion];
}

- (void)fetchItemsInParent:(NSString *)parentId
              includeTypes:(NSString *)types
                    sortBy:(NSString *)sortBy
                 sortOrder:(NSString *)sortOrder
                extraQuery:(NSString *)extraQuery
                startIndex:(NSInteger)startIndex
                     limit:(NSInteger)limit
                completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    NSString *sb = (sortBy && [sortBy length] > 0) ? sortBy : @"SortName";
    NSString *so = (sortOrder && [sortOrder length] > 0) ? sortOrder : @"Ascending";
    if (startIndex < 0) startIndex = 0;
    if (limit <= 0) limit = 200;
    NSMutableString *path = [NSMutableString stringWithFormat:@"/Users/%@/Items?ParentId=%@&SortBy=%@&SortOrder=%@&Fields=Overview,MediaSources,RunTimeTicks,UserData,OfficialRating,CommunityRating,Genres,AlbumArtist,Artists,Album,AlbumId,ImageTags&StartIndex=%ld&Limit=%ld",
                             JFURLEncode(uid), JFURLEncode(parentId), JFURLEncode(sb), JFURLEncode(so), (long)startIndex, (long)limit];
    if (types && [types length] > 0) {
        [path appendFormat:@"&IncludeItemTypes=%@&Recursive=true", JFURLEncode(types)];
    }
    if (extraQuery && [extraQuery length] > 0) {
        [path appendString:extraQuery];
    }
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchGenresInParent:(NSString *)parentId includeTypes:(NSString *)types isMusic:(BOOL)isMusic startIndex:(NSInteger)startIndex limit:(NSInteger)limit completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    if (startIndex < 0) startIndex = 0;
    if (limit <= 0) limit = 200;
    NSString *endpoint = isMusic ? @"/MusicGenres" : @"/Genres";
    NSMutableString *path = [NSMutableString stringWithFormat:@"%@?ParentId=%@&UserId=%@&SortBy=SortName&SortOrder=Ascending&Fields=ImageTags&StartIndex=%ld&Limit=%ld",
                             endpoint, JFURLEncode(parentId), JFURLEncode(uid), (long)startIndex, (long)limit];
    if (!isMusic && types && [types length] > 0) {
        [path appendFormat:@"&IncludeItemTypes=%@&Recursive=true", JFURLEncode(types)];
    }
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchArtistsInParent:(NSString *)parentId albumArtistsOnly:(BOOL)albumOnly startIndex:(NSInteger)startIndex limit:(NSInteger)limit completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    if (startIndex < 0) startIndex = 0;
    if (limit <= 0) limit = 200;
    NSString *endpoint = albumOnly ? @"/Artists/AlbumArtists" : @"/Artists";
    NSString *path = [NSString stringWithFormat:@"%@?ParentId=%@&UserId=%@&SortBy=SortName&SortOrder=Ascending&Fields=Overview,Genres,ImageTags&StartIndex=%ld&Limit=%ld",
                      endpoint, JFURLEncode(parentId), JFURLEncode(uid), (long)startIndex, (long)limit];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchRandomAudioInParent:(NSString *)parentId limit:(int)limit completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    if (limit <= 0) limit = 100;
    NSString *path = [NSString stringWithFormat:@"/Users/%@/Items?ParentId=%@&IncludeItemTypes=Audio&Recursive=true&SortBy=Random&Fields=Overview,MediaSources,RunTimeTicks,UserData,Genres,AlbumArtist,Artists,Album,AlbumId,ImageTags&Limit=%d",
                      JFURLEncode(uid), JFURLEncode(parentId), limit];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchTracksInAlbum:(NSString *)albumId startIndex:(NSInteger)startIndex limit:(NSInteger)limit completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    if (startIndex < 0) startIndex = 0;
    if (limit <= 0) limit = 200;
    NSString *path = [NSString stringWithFormat:@"/Users/%@/Items?ParentId=%@&SortBy=ParentIndexNumber,IndexNumber,SortName&SortOrder=Ascending&Fields=Overview,MediaSources,RunTimeTicks,UserData,Genres,AlbumArtist,Artists,Album,AlbumId,ImageTags&StartIndex=%ld&Limit=%ld",
                      JFURLEncode(uid), JFURLEncode(albumId), (long)startIndex, (long)limit];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchSeasonsForSeries:(NSString *)seriesId completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    NSString *path = [NSString stringWithFormat:@"/Shows/%@/Seasons?UserId=%@&Fields=Overview,UserData,OfficialRating,Genres", JFURLEncode(seriesId), JFURLEncode(uid)];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchEpisodesForSeries:(NSString *)seriesId seasonId:(NSString *)seasonId completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    NSString *path = [NSString stringWithFormat:@"/Shows/%@/Episodes?UserId=%@&SeasonId=%@&Fields=Overview,MediaSources,RunTimeTicks,UserData,OfficialRating,CommunityRating,Genres",
                      JFURLEncode(seriesId), JFURLEncode(uid), JFURLEncode(seasonId)];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)fetchItemDetails:(NSString *)itemId completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    NSString *path = [NSString stringWithFormat:@"/Users/%@/Items/%@", JFURLEncode(uid), JFURLEncode(itemId)];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

- (void)searchItems:(NSString *)query completion:(JFJSONCallback)completion {
    NSString *uid = [JFConfig sharedConfig].userId;
    NSString *path = [NSString stringWithFormat:@"/Users/%@/Items?SearchTerm=%@&Recursive=true&IncludeItemTypes=Movie,Series,Episode,MusicAlbum,Audio,MusicVideo&Limit=40&Fields=Overview,MediaSources,RunTimeTicks,UserData,OfficialRating,CommunityRating,Genres,AlbumArtist,Artists,Album,AlbumId,ImageTags",
                      JFURLEncode(uid), JFURLEncode(query)];
    [self requestMethod:@"GET" path:path body:nil completion:completion];
}

#pragma mark - Playback & Transcoding

- (BOOL)canDirectPlayMediaSource:(NSDictionary *)mediaSource subtitleStreamIndex:(NSInteger)subIndex {
    if (![mediaSource isKindOfClass:[NSDictionary class]]) return NO;
    // Burn-in subtitles require HLS transcode on ATV2/ATV3
    if (subIndex >= 0) return NO;

    NSString *container = [JFStr(mediaSource, @"Container") lowercaseString] ?: @"";
    BOOL okContainer = ([container rangeOfString:@"mp4"].location != NSNotFound ||
                        [container rangeOfString:@"m4v"].location != NSNotFound ||
                        [container rangeOfString:@"mov"].location != NSNotFound);
    if (!okContainer) return NO;

    JFConfig *cfg = [JFConfig sharedConfig];
    NSArray *streams = JFArr(mediaSource, @"MediaStreams");
    BOOL hasVideo = NO;
    BOOL okVideo = NO;
    BOOL okAudio = YES;

    for (NSDictionary *s in streams) {
        if (![s isKindOfClass:[NSDictionary class]]) continue;
        NSString *type = JFStr(s, @"Type");
        NSString *codec = [JFStr(s, @"Codec") lowercaseString] ?: @"";
        if ([type isEqualToString:@"Video"]) {
            hasVideo = YES;
            int h = [JFNum(s, @"Height") intValue];
            int w = [JFNum(s, @"Width") intValue];
            int bitDepth = [JFNum(s, @"BitDepth") intValue];
            if ([codec isEqualToString:@"h264"] && h > 0 && h <= [cfg maxVideoHeight] && w <= [cfg maxVideoWidth] && (bitDepth == 0 || bitDepth <= 8)) {
                okVideo = YES;
            }
        } else if ([type isEqualToString:@"Audio"] && [JFNum(s, @"IsDefault") boolValue]) {
            if (!([codec isEqualToString:@"aac"] || [codec isEqualToString:@"ac3"] || [codec isEqualToString:@"mp3"])) {
                okAudio = NO;
            }
        }
    }
    return (hasVideo && okVideo && okAudio);
}

- (NSString *)playbackURLForItem:(NSDictionary *)item
                     mediaSource:(NSDictionary *)mediaSource
                audioStreamIndex:(NSInteger)audioIndex
             subtitleStreamIndex:(NSInteger)subIndex
                   playSessionId:(NSString *)sessionId
                    isDirectPlay:(BOOL *)outDirectPlay {
    JFConfig *cfg = [JFConfig sharedConfig];
    NSString *itemId = JFStr(item, @"Id") ?: @"";
    NSString *itemType = JFStr(item, @"Type") ?: @"";
    NSString *msId = JFStr(mediaSource, @"Id") ?: itemId;
    NSString *token = JFURLEncode(cfg.accessToken);

    if ([itemType isEqualToString:@"Audio"]) {
        NSString *container = [JFStr(mediaSource, @"Container") lowercaseString] ?: @"";
        BOOL directAudio = ([container isEqualToString:@"mp3"] ||
                            [container isEqualToString:@"m4a"] ||
                            [container isEqualToString:@"aac"]);
        if (outDirectPlay) *outDirectPlay = directAudio;
        if (directAudio) {
            return [NSString stringWithFormat:@"%@/Audio/%@/stream.%@?Static=true&MediaSourceId=%@&DeviceId=%@&ApiKey=%@",
                    cfg.serverURL, JFURLEncode(itemId), container, JFURLEncode(msId), JFURLEncode(cfg.deviceId), token];
        }
        return [NSString stringWithFormat:@"%@/Audio/%@/stream.mp3?Static=false&AudioCodec=mp3&AudioBitrate=256000&AudioSampleRate=44100&MaxAudioChannels=2&MediaSourceId=%@&DeviceId=%@&PlaySessionId=%@&ApiKey=%@",
                cfg.serverURL, JFURLEncode(itemId), JFURLEncode(msId), JFURLEncode(cfg.deviceId), JFURLEncode(sessionId), token];
    }

    BOOL direct = [self canDirectPlayMediaSource:mediaSource subtitleStreamIndex:subIndex];
    if (outDirectPlay) *outDirectPlay = direct;

    if (direct) {
        return [NSString stringWithFormat:@"%@/Videos/%@/stream.mp4?Static=true&MediaSourceId=%@&DeviceId=%@&ApiKey=%@",
                cfg.serverURL, JFURLEncode(itemId), JFURLEncode(msId), JFURLEncode(cfg.deviceId), token];
    }

    int h264Level = ([cfg maxVideoHeight] >= 1080) ? 40 : 31;
    // Use main.m3u8 (pure HLS v3) directly so iOS 6.1.4 AVPlayer doesn't choke on modern master.m3u8 tags.
    // BreakOnNonKeyFrames=false + AllowAudioStreamCopy=false + 48kHz AAC eliminates 3s segment audio clicks.
    NSMutableString *url = [NSMutableString stringWithFormat:
        @"%@/Videos/%@/main.m3u8?MediaSourceId=%@&DeviceId=%@&VideoCodec=h264&AudioCodec=aac&AllowAudioStreamCopy=false&AudioSampleRate=48000&MaxWidth=%d&MaxHeight=%d&VideoBitrate=%d&AudioBitrate=192000&MaxAudioChannels=2&TranscodingMaxAudioChannels=2&SegmentContainer=ts&MinSegments=2&SegmentLength=6&BreakOnNonKeyFrames=false&h264-profile=high&h264-level=%d&h264-videobitdepth=8&PlaySessionId=%@&ApiKey=%@",
        cfg.serverURL, JFURLEncode(itemId), JFURLEncode(msId), JFURLEncode(cfg.deviceId),
        [cfg maxVideoWidth], [cfg maxVideoHeight], [cfg maxVideoBitrate], h264Level,
        JFURLEncode(sessionId), token];

    if (audioIndex >= 0) {
        [url appendFormat:@"&AudioStreamIndex=%ld", (long)audioIndex];
    }
    if (subIndex >= 0) {
        [url appendFormat:@"&SubtitleStreamIndex=%ld&SubtitleMethod=Encode", (long)subIndex];
    }
    return url;
}

- (NSString *)primaryImageURLForItemId:(NSString *)itemId maxWidth:(int)maxWidth {
    JFConfig *cfg = [JFConfig sharedConfig];
    if (!itemId || ![cfg isServerConfigured]) return nil;
    return [NSString stringWithFormat:@"%@/Items/%@/Images/Primary?maxWidth=%d&quality=80",
            cfg.serverURL, JFURLEncode(itemId), maxWidth];
}

#pragma mark - Playback Reporting

- (void)reportPlaybackStart:(NSString *)itemId mediaSourceId:(NSString *)msId playSessionId:(NSString *)sessionId positionTicks:(long long)ticks {
    NSDictionary *body = [NSDictionary dictionaryWithObjectsAndKeys:
                          (itemId ?: @""), @"ItemId",
                          (msId ?: @""), @"MediaSourceId",
                          (sessionId ?: @""), @"PlaySessionId",
                          [NSNumber numberWithLongLong:ticks], @"PositionTicks",
                          [NSNumber numberWithBool:YES], @"CanSeek",
                          nil];
    [self requestMethod:@"POST" path:@"/Sessions/Playing" body:body completion:nil];
}

- (void)reportPlaybackProgress:(NSString *)itemId mediaSourceId:(NSString *)msId playSessionId:(NSString *)sessionId positionTicks:(long long)ticks isPaused:(BOOL)paused {
    NSDictionary *body = [NSDictionary dictionaryWithObjectsAndKeys:
                          (itemId ?: @""), @"ItemId",
                          (msId ?: @""), @"MediaSourceId",
                          (sessionId ?: @""), @"PlaySessionId",
                          [NSNumber numberWithLongLong:ticks], @"PositionTicks",
                          [NSNumber numberWithBool:paused], @"IsPaused",
                          [NSNumber numberWithBool:YES], @"CanSeek",
                          nil];
    [self requestMethod:@"POST" path:@"/Sessions/Playing/Progress" body:body completion:nil];
}

- (void)reportPlaybackStopped:(NSString *)itemId mediaSourceId:(NSString *)msId playSessionId:(NSString *)sessionId positionTicks:(long long)ticks {
    NSDictionary *body = [NSDictionary dictionaryWithObjectsAndKeys:
                          (itemId ?: @""), @"ItemId",
                          (msId ?: @""), @"MediaSourceId",
                          (sessionId ?: @""), @"PlaySessionId",
                          [NSNumber numberWithLongLong:ticks], @"PositionTicks",
                          nil];
    [self requestMethod:@"POST" path:@"/Sessions/Playing/Stopped" body:body completion:nil];
}

@end
