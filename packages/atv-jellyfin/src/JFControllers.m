#import "JFControllers.h"
#import "JFConfig.h"
#import "JFAPIClient.h"
#import "JFMediaAsset.h"
#import "JFRuntime.h"

static NSString *JFFormatSeconds(unsigned int secs) {
    unsigned int h = secs / 3600;
    unsigned int m = (secs % 3600) / 60;
    unsigned int s = secs % 60;
    if (h > 0) return [NSString stringWithFormat:@"%u:%02u:%02u", h, m, s];
    return [NSString stringWithFormat:@"%u:%02u", m, s];
}

static NSString *JFFormatBytes(long long bytes) {
    if (bytes >= 1073741824LL) return [NSString stringWithFormat:@"%.2f GB", bytes / 1073741824.0];
    if (bytes >= 1048576LL)    return [NSString stringWithFormat:@"%.1f MB", bytes / 1048576.0];
    if (bytes >= 1024LL)       return [NSString stringWithFormat:@"%.1f KB", bytes / 1024.0];
    return [NSString stringWithFormat:@"%lld B", bytes];
}

static NSString *JFFormatRuntime(long long ticks) {
    if (ticks <= 0) return nil;
    unsigned int totalMins = (unsigned int)(ticks / 600000000LL);
    unsigned int h = totalMins / 60;
    unsigned int m = totalMins % 60;
    if (h > 0) return [NSString stringWithFormat:@"%uh %um", h, m];
    return [NSString stringWithFormat:@"%u min", m];
}

@interface JFItemMetadataProvider : NSObject {
    NSDictionary *_item;
}
+ (id)providerWithItem:(NSDictionary *)item;
- (void)populateMetadataForControl:(id)control;
@end

@implementation JFItemMetadataProvider
+ (id)providerWithItem:(NSDictionary *)item {
    JFItemMetadataProvider *p = [[[JFItemMetadataProvider alloc] init] autorelease];
    p->_item = [item retain];
    return p;
}
- (void)dealloc {
    [_item release];
    [super dealloc];
}
- (void)populateMetadataForControl:(id)control {
    if (!control || !_item) return;
    NSString *title = JFStr(_item, @"Name") ?: @"Untitled";
    NSString *type  = JFStr(_item, @"Type") ?: @"";
    if ([type isEqualToString:@"Episode"]) {
        NSString *series = JFStr(_item, @"SeriesName");
        if (series && [series length] > 0) {
            title = [NSString stringWithFormat:@"%@ - %@", series, title];
        }
    }
    [control setTitle:title];

    NSString *rating = JFStr(_item, @"OfficialRating");
    BOOL hasRating = (rating && [rating length] > 0);
    if (hasRating) {
        [control setRating:rating];
    } else if ([type isEqualToString:@"Episode"]) {
        NSNumber *s = JFNum(_item, @"ParentIndexNumber");
        NSNumber *e = JFNum(_item, @"IndexNumber");
        if (s && e) {
            [control setRightJustifiedTitle:[NSString stringWithFormat:@"S%02dE%02d", [s intValue], [e intValue]]];
        }
    }

    NSString *overview = JFStr(_item, @"Overview");
    if (overview && [overview length] > 0) {
        [control setSummary:overview];
    }

    NSMutableArray *labels = [NSMutableArray array];
    NSMutableArray *values = [NSMutableArray array];

    NSString *artist = JFStr(_item, @"AlbumArtist");
    if (!artist || [artist length] == 0) {
        NSArray *artists = JFArr(_item, @"Artists");
        if (artists && [artists count] > 0 && [[artists objectAtIndex:0] isKindOfClass:[NSString class]]) {
            artist = [artists objectAtIndex:0];
        }
    }
    if (artist && [artist length] > 0) {
        [labels addObject:@"Artist"];
        [values addObject:artist];
    }
    NSString *album = JFStr(_item, @"Album");
    if (album && [album length] > 0 && [type isEqualToString:@"Audio"]) {
        [labels addObject:@"Album"];
        [values addObject:album];
    }

    NSNumber *year = JFNum(_item, @"ProductionYear");
    if (year && [year intValue] > 0) {
        [labels addObject:@"Released"];
        [values addObject:[NSString stringWithFormat:@"%d", [year intValue]]];
    }
    if ([type isEqualToString:@"Episode"] && hasRating) {
        NSNumber *s = JFNum(_item, @"ParentIndexNumber");
        NSNumber *e = JFNum(_item, @"IndexNumber");
        if (s && e) {
            [labels addObject:@"Episode"];
            [values addObject:[NSString stringWithFormat:@"S%02dE%02d", [s intValue], [e intValue]]];
        }
    }

    long long ticksVal = [JFNum(_item, @"RunTimeTicks") longLongValue];
    NSString *runtime = ([type isEqualToString:@"Audio"] || [type isEqualToString:@"MusicVideo"])
        ? (ticksVal > 0 ? JFFormatSeconds((unsigned int)(ticksVal / 10000000LL)) : nil)
        : JFFormatRuntime(ticksVal);
    if (runtime) {
        [labels addObject:@"Length"];
        [values addObject:runtime];
    }
    NSNumber *comm = JFNum(_item, @"CommunityRating");
    if (comm && [comm floatValue] > 0.0f) {
        [labels addObject:@"Rating"];
        [values addObject:[NSString stringWithFormat:@"%.1f / 10", [comm floatValue]]];
    }
    NSArray *genres = JFArr(_item, @"Genres");
    if (genres && [genres count] > 0) {
        NSUInteger maxG = ([genres count] > 3) ? 3 : [genres count];
        NSMutableArray *gClean = [NSMutableArray array];
        for (NSUInteger i = 0; i < maxG; i++) {
            id g = [genres objectAtIndex:i];
            if ([g isKindOfClass:[NSString class]]) [gClean addObject:g];
        }
        if ([gClean count] > 0) {
            [labels addObject:@"Genre"];
            [values addObject:[gClean componentsJoinedByString:@", "]];
        }
    }
    NSDictionary *ud = JFDict(_item, @"UserData");
    long long posTicks = [JFNum(ud, @"PlaybackPositionTicks") longLongValue];
    if (posTicks > 100000000LL) {
        [labels addObject:@"Progress"];
        [values addObject:[NSString stringWithFormat:@"Resume at %@", JFFormatSeconds((unsigned int)(posTicks / 10000000LL))]];
    } else if ([JFNum(ud, @"Played") boolValue]) {
        [labels addObject:@"Status"];
        [values addObject:@"Watched"];
    }
    if ([labels count] > 0) {
        [control setMetadata:values withLabels:labels];
    }
}
@end

static id JFCreateItemPreview(NSDictionary *item) {
    if (!item) return nil;
    id preview = [[[BRCLS(BRMetadataPreviewControl) alloc] init] autorelease];
    [preview setShowsMetadataImmediately:YES];
    [preview setShowsDefaultCoverArt:YES];
    [preview setMetadataProvider:[JFItemMetadataProvider providerWithItem:item]];

    NSString *itemId = JFStr(item, @"Id");
    NSDictionary *tags = JFDict(item, @"ImageTags");
    if (!JFStr(tags, @"Primary")) {
        NSString *albId = JFStr(item, @"AlbumId");
        if (albId && [albId length] > 0) itemId = albId;
    }
    if (!itemId || [itemId length] == 0) itemId = JFStr(item, @"SeriesId");
    NSString *imgUrl = [[JFAPIClient sharedClient] primaryImageURLForItemId:itemId maxWidth:500];
    if (imgUrl) {
        [preview setImageProxy:[BRCLS(BRURLImageProxy) proxyWithURL:[NSURL URLWithString:imgUrl]]];
    }
    return preview;
}

@interface JFHomeMetadataProvider : NSObject
- (void)populateMetadataForControl:(id)control;
@end

@implementation JFHomeMetadataProvider
- (void)populateMetadataForControl:(id)control {
    if (!control) return;
    JFConfig *cfg = [JFConfig sharedConfig];
    [control setTitle:@"Jellyfin"];
    [control setRightJustifiedTitle:[cfg deviceModelName]];
    [control setSummary:@"Stream your Jellyfin movies, TV shows, and music anywhere in the world over WireGuard VPN."];

    NSMutableArray *labels = [NSMutableArray array];
    NSMutableArray *values = [NSMutableArray array];
    [labels addObject:@"VPN"];
    [values addObject:[cfg vpnStatusSummary]];
    [labels addObject:@"Server"];
    [values addObject:([cfg isServerConfigured] ? cfg.serverURL : @"Not Configured")];
    if ([cfg isLoggedIn]) {
        [labels addObject:@"User"];
        [values addObject:(cfg.userName ?: @"Signed In")];
    }
    [labels addObject:@"Quality"];
    [values addObject:[NSString stringWithFormat:@"Up to %dp H.264", [cfg maxVideoHeight]]];
    [control setMetadata:values withLabels:labels];
}
@end

static id JFCreateHomePreview(void) {
    id preview = [[[BRCLS(BRMetadataPreviewControl) alloc] init] autorelease];
    [preview setShowsMetadataImmediately:YES];
    [preview setMetadataProvider:[[[JFHomeMetadataProvider alloc] init] autorelease]];
    NSString *iconPath = @"/Applications/AppleTV.app/Appliances/Jellyfin.frappliance/TopShelf.png";
    NSURL *iconURL = [NSURL fileURLWithPath:iconPath];
    if (iconURL) {
        [preview setImageProxy:[BRCLS(BRURLImageProxy) proxyWithURL:iconURL]];
    }
    return preview;
}

static id JFMakeMenuItem(NSString *title, NSString *rightText, BOOL folderArrow) {
    id item = [[[BRCLS(BRMenuItem) alloc] init] autorelease];
    id theme = [BRCLS(BRThemeInfo) sharedTheme];
    [item setText:(title ?: @"") withAttributes:[theme menuItemTextAttributes]];
    if (rightText && [rightText length] > 0) {
        [item setRightJustifiedText:rightText withAttributes:[theme menuItemSmallTextAttributes]];
    }
    if (folderArrow) {
        [item addAccessoryOfType:1];
    }
    return item;
}

static void JFShowAlert(id host, NSString *title, NSString *primary, NSString *secondary) {
    id alert = [BRCLS(BRAlertController) alertOfType:0 titled:title primaryText:primary secondaryText:secondary];
    [[host stack] pushController:alert];
}

@interface JFTextEntryDelegate : NSObject {
    void (^_onComplete)(NSString *text);
}
+ (id)delegateWithBlock:(void (^)(NSString *text))block;
@end

@implementation JFTextEntryDelegate
+ (id)delegateWithBlock:(void (^)(NSString *text))block {
    JFTextEntryDelegate *d = [[[JFTextEntryDelegate alloc] init] autorelease];
    d->_onComplete = [block copy];
    return d;
}
- (void)dealloc {
    [_onComplete release];
    [super dealloc];
}
- (void)textDidChange:(id)sender { (void)sender; }
- (void)textDidEndEditing:(id)sender {
    NSString *val = [sender respondsToSelector:@selector(stringValue)] ? [sender stringValue] : @"";
    if (_onComplete) _onComplete(val ?: @"");
}
@end

static id JFCreateTextEntry(NSString *title, NSString *label, NSString *initial, BOOL secure, id host, void (^onComplete)(NSString *text)) {
    // Style 2 = BRKeyboardRomanLogIn (full QWERTY keyboard + submit button on ATV2/ATV3)
    id te = [[[BRCLS(BRTextEntryController) alloc] initWithTextEntryStyle:2] autorelease];
    id theme = [BRCLS(BRThemeInfo) sharedTheme];
    if ([te respondsToSelector:@selector(setPrimaryInfoText:withAttributes:)]) {
        [te setPrimaryInfoText:(title ?: @"") withAttributes:[theme menuTitleTextAttributes]];
    }
    if (label && [te respondsToSelector:@selector(setTextEntryTextFieldLabel:)]) {
        [te setTextEntryTextFieldLabel:label];
    }
    if (initial && [te respondsToSelector:@selector(setInitialTextEntryText:)]) {
        [te setInitialTextEntryText:initial];
    }
    if (secure && [te respondsToSelector:@selector(setShowUserEnteredText:)]) {
        [te setShowUserEnteredText:NO];
    }
    JFTextEntryDelegate *del = [JFTextEntryDelegate delegateWithBlock:onComplete];
    [JFState(host) setObject:del forKey:@"teDel"];
    if ([te respondsToSelector:@selector(setTextFieldDelegate:)]) {
        [te performSelector:@selector(setTextFieldDelegate:) withObject:del];
    }
    return te;
}

#pragma mark - JFVPNController

@interface JFVPNControllerImpl : NSObject
@end

@implementation JFVPNControllerImpl

- (void)controlWasActivated {
    JFCallSuperVoid0(self, _cmd);
    [self performSelector:@selector(refreshStatus)];
    [[JFState(self) objectForKey:@"timer"] invalidate];
    NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(refreshStatus) userInfo:nil repeats:YES];
    [JFState(self) setObject:t forKey:@"timer"];
}

- (void)controlWasDeactivated {
    NSTimer *t = [JFState(self) objectForKey:@"timer"];
    [t invalidate];
    [JFState(self) removeObjectForKey:@"timer"];
    JFCallSuperVoid0(self, _cmd);
}

- (void)refreshStatus {
    NSDictionary *st = [[JFConfig sharedConfig] readVPNStatus];
    if (st) [JFState(self) setObject:st forKey:@"status"];
    [[self performSelector:@selector(list)] performSelector:@selector(reload)];
}

- (long)itemCount { return 7; }

- (id)previewControlForItem:(long)row {
    NSArray *rows = [JFState(self) objectForKey:@"rows"];
    if (rows && row >= 0 && row < (long)[rows count]) {
        NSDictionary *r = [rows objectAtIndex:(NSUInteger)row];
        if ([[r objectForKey:@"type"] isEqualToString:@"nowplaying"]) {
            NSDictionary *npItem = [[JFPlaybackManager sharedManager] nowPlayingItem];
            if (npItem) return JFCreateItemPreview(npItem);
        }
    }
    return JFCreateHomePreview();
}

- (id)itemForRow:(long)row {
    NSDictionary *status = [JFState(self) objectForKey:@"status"];
    NSString *state = [status objectForKey:@"state"] ?: @"unknown";
    NSString *iface = [status objectForKey:@"interface"] ?: @"-";
    NSString *addr  = [status objectForKey:@"address"] ?: @"-";
    NSString *ep    = [status objectForKey:@"endpoint"] ?: @"-";
    long long rx    = [[status objectForKey:@"rx_bytes"] longLongValue];
    long long tx    = [[status objectForKey:@"tx_bytes"] longLongValue];
    NSString *err   = [status objectForKey:@"error"] ?: @"";

    switch (row) {
        case 0: return JFMakeMenuItem(@"Reconnect VPN", nil, NO);
        case 1: return JFMakeMenuItem(@"Disconnect VPN", nil, NO);
        case 2: return JFMakeMenuItem(@"Status", [state capitalizedString], NO);
        case 3: return JFMakeMenuItem(@"Interface / IP", [NSString stringWithFormat:@"%@ (%@)", iface, addr], NO);
        case 4: return JFMakeMenuItem(@"Endpoint", ep, NO);
        case 5: return JFMakeMenuItem(@"Traffic (RX / TX)", [NSString stringWithFormat:@"%@ / %@", JFFormatBytes(rx), JFFormatBytes(tx)], NO);
        case 6: return JFMakeMenuItem(@"Last Error", ([err length] > 0 ? err : @"None"), NO);
        default: return nil;
    }
}

- (void)itemSelected:(long)row {
    if (row == 0) {
        [[JFConfig sharedConfig] sendVPNCommand:@"reconnect"];
        [self performSelector:@selector(refreshStatus) withObject:nil afterDelay:1.0];
    } else if (row == 1) {
        [[JFConfig sharedConfig] sendVPNCommand:@"disconnect"];
        [self performSelector:@selector(refreshStatus) withObject:nil afterDelay:1.0];
    } else {
        [self performSelector:@selector(refreshStatus)];
    }
}

- (float)heightForRow:(long)row { (void)row; return 0.0f; }
- (BOOL)rowSelectable:(long)row { return (row <= 2); }
- (id)titleForRow:(long)row { (void)row; return nil; }

@end

#pragma mark - JFQuickConnectController

@interface JFQuickConnectControllerImpl : NSObject
@end

@implementation JFQuickConnectControllerImpl

- (void)controlWasActivated {
    JFCallSuperVoid0(self, _cmd);
    if (![JFState(self) objectForKey:@"secret"]) {
        [self performSelector:@selector(startQuickConnect)];
    }
}

- (void)controlWasDeactivated {
    NSTimer *t = [JFState(self) objectForKey:@"timer"];
    [t invalidate];
    [JFState(self) removeObjectForKey:@"timer"];
    JFCallSuperVoid0(self, _cmd);
}

- (void)startQuickConnect {
    [JFState(self) setObject:@"Connecting to Jellyfin..." forKey:@"statusText"];
    [[self performSelector:@selector(list)] performSelector:@selector(reload)];

    [[JFAPIClient sharedClient] initiateQuickConnectWithCompletion:^(id json, NSError *error) {
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            [JFState(self) setObject:[NSString stringWithFormat:@"Error: %@", [error localizedDescription] ?: @"Failed"] forKey:@"statusText"];
            [[self performSelector:@selector(list)] performSelector:@selector(reload)];
            return;
        }
        NSString *code = [json objectForKey:@"Code"];
        NSString *secret = [json objectForKey:@"Secret"];
        if (code)   [JFState(self) setObject:code forKey:@"code"];
        if (secret) [JFState(self) setObject:secret forKey:@"secret"];
        [JFState(self) setObject:@"Enter this code in Jellyfin -> Quick Connect" forKey:@"statusText"];
        [[self performSelector:@selector(list)] performSelector:@selector(reload)];

        NSTimer *oldT = [JFState(self) objectForKey:@"timer"];
        [oldT invalidate];
        NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:3.0 target:self selector:@selector(pollQuickConnect) userInfo:nil repeats:YES];
        [JFState(self) setObject:t forKey:@"timer"];
    }];
}

- (void)pollQuickConnect {
    NSString *secret = [JFState(self) objectForKey:@"secret"];
    if (!secret) return;
    [[JFAPIClient sharedClient] checkQuickConnectSecret:secret completion:^(id json, NSError *error) {
        if (error || ![json isKindOfClass:[NSDictionary class]]) return;
        if (![[json objectForKey:@"Authenticated"] boolValue]) return;

        NSTimer *t = [JFState(self) objectForKey:@"timer"];
        [t invalidate];
        [JFState(self) removeObjectForKey:@"timer"];

        [JFState(self) setObject:@"Authorized! Signing in..." forKey:@"statusText"];
        [[self performSelector:@selector(list)] performSelector:@selector(reload)];

        [[JFAPIClient sharedClient] authenticateWithQuickConnectSecret:secret completion:^(id authJson, NSError *authErr) {
            if (authErr || ![authJson isKindOfClass:[NSDictionary class]]) {
                [JFState(self) setObject:[NSString stringWithFormat:@"Auth failed: %@", [authErr localizedDescription] ?: @"Error"] forKey:@"statusText"];
                [[self performSelector:@selector(list)] performSelector:@selector(reload)];
                return;
            }
            JFConfig *cfg = [JFConfig sharedConfig];
            cfg.accessToken = [authJson objectForKey:@"AccessToken"] ?: @"";
            NSDictionary *user = [authJson objectForKey:@"User"];
            cfg.userId = [user objectForKey:@"Id"] ?: @"";
            cfg.userName = [user objectForKey:@"Name"] ?: @"User";
            [cfg save];
            [[self performSelector:@selector(stack)] performSelector:@selector(popController)];
        }];
    }];
}

- (long)itemCount { return 3; }

- (id)itemForRow:(long)row {
    NSString *code = [JFState(self) objectForKey:@"code"];
    NSString *st   = [JFState(self) objectForKey:@"statusText"] ?: @"";
    if (row == 0) return JFMakeMenuItem(code ? [NSString stringWithFormat:@"Code:  %@", code] : @"Code:  ------", nil, NO);
    if (row == 1) return JFMakeMenuItem(st, nil, NO);
    return JFMakeMenuItem(@"Request New Code", nil, NO);
}

- (void)itemSelected:(long)row {
    if (row == 2) [self performSelector:@selector(startQuickConnect)];
}

- (float)heightForRow:(long)row { (void)row; return 0.0f; }
- (BOOL)rowSelectable:(long)row { return (row == 2); }
- (id)titleForRow:(long)row { (void)row; return nil; }

@end

#pragma mark - JFUserPickerController

@interface JFUserPickerControllerImpl : NSObject
@end

@implementation JFUserPickerControllerImpl

- (void)controlWasActivated {
    JFCallSuperVoid0(self, _cmd);
    if (![JFState(self) objectForKey:@"users"]) {
        [[JFAPIClient sharedClient] fetchPublicUsersWithCompletion:^(id json, NSError *error) {
            [JFState(self) setObject:[NSNumber numberWithBool:NO] forKey:@"loading"];
            if (!error && [json isKindOfClass:[NSArray class]]) {
                [JFState(self) setObject:json forKey:@"users"];
            }
            [[self performSelector:@selector(list)] performSelector:@selector(reload)];
        }];
    }
}

- (void)promptPasswordForUser:(NSString *)username {
    [JFState(self) setObject:(username ?: @"") forKey:@"pendingUser"];
    id te = JFCreateTextEntry([NSString stringWithFormat:@"Password for %@", username], @"Password", nil, YES, self, ^(NSString *pw) {
        [[self performSelector:@selector(stack)] performSelector:@selector(popController)];
        NSString *uName = [JFState(self) objectForKey:@"pendingUser"];
        [[JFAPIClient sharedClient] authenticateUsername:uName password:pw completion:^(id json, NSError *err) {
            if (err || ![json isKindOfClass:[NSDictionary class]]) {
                JFShowAlert(self, @"Sign In Failed", [err localizedDescription] ?: @"Invalid credentials", @"Check your username and password.");
                return;
            }
            JFConfig *cfg = [JFConfig sharedConfig];
            cfg.accessToken = [json objectForKey:@"AccessToken"] ?: @"";
            NSDictionary *u = [json objectForKey:@"User"];
            cfg.userId = [u objectForKey:@"Id"] ?: @"";
            cfg.userName = [u objectForKey:@"Name"] ?: uName;
            [cfg save];
            [[self performSelector:@selector(stack)] performSelector:@selector(popController)];
        }];
    });
    [[self performSelector:@selector(stack)] pushController:te];
}

- (long)itemCount {
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return 1;
    NSArray *users = [JFState(self) objectForKey:@"users"];
    return (long)[users count] + 1;
}

- (id)itemForRow:(long)row {
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return JFMakeMenuItem(@"Loading users...", nil, NO);
    NSArray *users = [JFState(self) objectForKey:@"users"];
    if (row >= 0 && row < (long)[users count]) {
        NSDictionary *u = [users objectAtIndex:(NSUInteger)row];
        return JFMakeMenuItem(JFStr(u, @"Name") ?: @"User", nil, YES);
    }
    return JFMakeMenuItem(@"Enter Username Manually...", nil, YES);
}

- (void)itemSelected:(long)row {
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return;
    NSArray *users = [JFState(self) objectForKey:@"users"];
    if (row >= 0 && row < (long)[users count]) {
        NSDictionary *u = [users objectAtIndex:(NSUInteger)row];
        [self performSelector:@selector(promptPasswordForUser:) withObject:(JFStr(u, @"Name") ?: @"")];
    } else {
        id te = JFCreateTextEntry(@"Jellyfin Username", @"Username", nil, NO, self, ^(NSString *uname) {
            [[self performSelector:@selector(stack)] performSelector:@selector(popController)];
            if ([uname length] > 0) {
                [self performSelector:@selector(promptPasswordForUser:) withObject:uname];
            }
        });
        [[self performSelector:@selector(stack)] pushController:te];
    }
}

- (float)heightForRow:(long)row { (void)row; return 0.0f; }
- (BOOL)rowSelectable:(long)row { (void)row; return ![[JFState(self) objectForKey:@"loading"] boolValue]; }
- (id)titleForRow:(long)row { (void)row; return nil; }

@end

static NSString *JFFormatStreamLabel(NSDictionary *s, NSString *fallback) {
    NSString *lang = JFStr(s, @"Language");
    NSString *codec = [JFStr(s, @"Codec") uppercaseString];
    NSString *layout = JFStr(s, @"ChannelLayout");
    NSString *disp = JFStr(s, @"DisplayTitle");
    if (disp && [disp length] > 0 && [disp length] <= 28 && [[disp componentsSeparatedByString:@"."] count] <= 2) {
        return disp;
    }
    NSMutableArray *parts = [NSMutableArray array];
    if (lang && [lang length] > 0) [parts addObject:[lang capitalizedString]];
    if (codec && [codec length] > 0) [parts addObject:codec];
    if (layout && [layout length] > 0) [parts addObject:layout];
    if ([parts count] > 0) return [parts componentsJoinedByString:@" "];
    return fallback ?: @"Default";
}

static BOOL JFItemNeedsPlayMenu(NSDictionary *item) {
    NSString *type = JFStr(item, @"Type") ?: @"";
    if ([type isEqualToString:@"Audio"]) return NO;

    NSDictionary *ud = [item objectForKey:@"UserData"];
    long long posTicks = [[ud objectForKey:@"PlaybackPositionTicks"] longLongValue];
    if ((posTicks / 10000000LL) > 10) return YES;

    NSArray *sources = [item objectForKey:@"MediaSources"];
    if (![sources isKindOfClass:[NSArray class]] || [sources count] == 0) return NO;
    NSDictionary *ms = [sources objectAtIndex:0];
    int audCount = 0;
    int subCount = 0;
    for (NSDictionary *s in [ms objectForKey:@"MediaStreams"]) {
        NSString *t = [s objectForKey:@"Type"];
        if ([t isEqualToString:@"Audio"]) audCount++;
        else if ([t isEqualToString:@"Subtitle"]) subCount++;
    }
    return (audCount > 1 || subCount > 0);
}

static id JFBuildAssetForItem(NSDictionary *item, unsigned int startSecs) {
    NSDictionary *ms = nil;
    NSArray *sources = [item objectForKey:@"MediaSources"];
    if ([sources isKindOfClass:[NSArray class]] && [sources count] > 0) {
        ms = [sources objectAtIndex:0];
    }
    NSInteger defaultAudio = -1;
    for (NSDictionary *s in [ms objectForKey:@"MediaStreams"]) {
        if ([[s objectForKey:@"Type"] isEqualToString:@"Audio"]) {
            if (defaultAudio < 0 || [[s objectForKey:@"IsDefault"] boolValue]) {
                defaultAudio = [[s objectForKey:@"Index"] integerValue];
            }
        }
    }
    CFUUIDRef uuid = CFUUIDCreate(NULL);
    NSString *sessionId = [(NSString *)CFUUIDCreateString(NULL, uuid) autorelease];
    CFRelease(uuid);

    BOOL isDirect = NO;
    NSString *url = [[JFAPIClient sharedClient] playbackURLForItem:item
                                                       mediaSource:ms
                                                  audioStreamIndex:defaultAudio
                                               subtitleStreamIndex:-1
                                                     playSessionId:sessionId
                                                      isDirectPlay:&isDirect];
    NSString *msId = [ms objectForKey:@"Id"] ?: [item objectForKey:@"Id"];
    return JFCreateMediaAsset(item, url, msId, sessionId, startSecs);
}

static void JFPlayItemDirectly(NSDictionary *item, unsigned int startSecs) {
    id asset = JFBuildAssetForItem(item, startSecs);
    [[JFPlaybackManager sharedManager] playAsset:asset];
}

static void JFPlayAudioList(NSArray *items, long selectedRow) {
    NSMutableArray *assets = [NSMutableArray array];
    long startIndex = 0;
    for (long i = 0; i < (long)[items count]; i++) {
        NSDictionary *it = [items objectAtIndex:(NSUInteger)i];
        if (![[it objectForKey:@"Type"] isEqualToString:@"Audio"]) continue;
        if (i == selectedRow) startIndex = (long)[assets count];
        id asset = JFBuildAssetForItem(it, 0);
        if (asset) [assets addObject:asset];
    }
    if ([assets count] > 1) {
        [[JFPlaybackManager sharedManager] playAudioTrackList:assets startIndex:startIndex];
    } else if ([assets count] == 1) {
        [[JFPlaybackManager sharedManager] playAsset:[assets objectAtIndex:0]];
    }
}

static void JFPlayShuffledAudioList(NSArray *items) {
    NSMutableArray *audioItems = [NSMutableArray array];
    for (NSDictionary *it in items) {
        if ([[it objectForKey:@"Type"] isEqualToString:@"Audio"]) {
            [audioItems addObject:it];
        }
    }
    NSUInteger count = [audioItems count];
    if (count == 0) return;
    for (NSUInteger i = count - 1; i > 0; i--) {
        NSUInteger j = arc4random_uniform((u_int32_t)(i + 1));
        [audioItems exchangeObjectAtIndex:i withObjectAtIndex:j];
    }
    JFPlayAudioList(audioItems, 0);
}

#pragma mark - JFItemDetailController

@interface JFItemDetailControllerImpl : NSObject
@end

@implementation JFItemDetailControllerImpl

- (unsigned int)jfResumeSeconds {
    NSDictionary *item = [JFState(self) objectForKey:@"item"];
    NSDictionary *ud = [item objectForKey:@"UserData"];
    long long ticks = [[ud objectForKey:@"PlaybackPositionTicks"] longLongValue];
    return (unsigned int)(ticks / 10000000LL);
}

- (NSInteger)jfSelectedAudioStreamIndex {
    NSArray *aud = [JFState(self) objectForKey:@"audioStreams"];
    NSInteger pos = [[JFState(self) objectForKey:@"audioPos"] integerValue];
    if (pos >= 0 && pos < (NSInteger)[aud count]) {
        return [[[aud objectAtIndex:pos] objectForKey:@"Index"] integerValue];
    }
    return -1;
}

- (NSInteger)jfSelectedSubStreamIndex {
    NSArray *sub = [JFState(self) objectForKey:@"subStreams"];
    NSInteger pos = [[JFState(self) objectForKey:@"subPos"] integerValue];
    if (pos >= 0 && pos < (NSInteger)[sub count]) {
        return [[[sub objectAtIndex:pos] objectForKey:@"Index"] integerValue];
    }
    return -1;
}

- (void)jfStartPlayback:(NSNumber *)startSecsNum {
    unsigned int startSecs = [startSecsNum unsignedIntValue];
    NSDictionary *item = [JFState(self) objectForKey:@"item"];
    NSDictionary *ms = [JFState(self) objectForKey:@"mediaSource"];

    CFUUIDRef uuid = CFUUIDCreate(NULL);
    NSString *sessionId = [(NSString *)CFUUIDCreateString(NULL, uuid) autorelease];
    CFRelease(uuid);

    BOOL isDirect = NO;
    NSString *url = [[JFAPIClient sharedClient] playbackURLForItem:item
                                                       mediaSource:ms
                                                  audioStreamIndex:[self jfSelectedAudioStreamIndex]
                                               subtitleStreamIndex:[self jfSelectedSubStreamIndex]
                                                     playSessionId:sessionId
                                                      isDirectPlay:&isDirect];
    NSString *msId = [ms objectForKey:@"Id"] ?: [item objectForKey:@"Id"];
    id asset = JFCreateMediaAsset(item, url, msId, sessionId, startSecs);
    [[JFPlaybackManager sharedManager] playAsset:asset];
}

- (long)itemCount {
    return ([self jfResumeSeconds] > 10) ? 5 : 4;
}

- (id)previewControlForItem:(long)row {
    (void)row;
    return JFCreateItemPreview([JFState(self) objectForKey:@"item"]);
}

- (id)itemForRow:(long)row {
    unsigned int res = [self jfResumeSeconds];
    BOOL hasResume = (res > 10);
    long idx = hasResume ? row : (row + 1);

    if (idx == 0) return JFMakeMenuItem([NSString stringWithFormat:@"Resume (%@)", JFFormatSeconds(res)], nil, NO);
    if (idx == 1) return JFMakeMenuItem(hasResume ? @"Play from Beginning" : @"Play", nil, NO);
    if (idx == 2) {
        NSArray *aud = [JFState(self) objectForKey:@"audioStreams"];
        NSInteger pos = [[JFState(self) objectForKey:@"audioPos"] integerValue];
        NSString *lbl = @"Default";
        if (pos >= 0 && pos < (NSInteger)[aud count]) {
            lbl = JFFormatStreamLabel([aud objectAtIndex:pos], @"Audio");
        }
        return JFMakeMenuItem(@"Audio Track", lbl, NO);
    }
    if (idx == 3) {
        NSArray *sub = [JFState(self) objectForKey:@"subStreams"];
        NSInteger pos = [[JFState(self) objectForKey:@"subPos"] integerValue];
        NSString *lbl = @"Off";
        if (pos >= 0 && pos < (NSInteger)[sub count]) {
            lbl = JFFormatStreamLabel([sub objectAtIndex:pos], @"Subtitle");
        }
        return JFMakeMenuItem(@"Subtitles", lbl, NO);
    }
    NSDictionary *ms = [JFState(self) objectForKey:@"mediaSource"];
    BOOL direct = [[JFAPIClient sharedClient] canDirectPlayMediaSource:ms subtitleStreamIndex:[self jfSelectedSubStreamIndex]];
    NSString *mode = direct ? @"Direct Play" : [NSString stringWithFormat:@"HLS Transcode (%dp)", [[JFConfig sharedConfig] maxVideoHeight]];
    return JFMakeMenuItem(@"Playback Mode", mode, NO);
}

- (void)itemSelected:(long)row {
    unsigned int res = [self jfResumeSeconds];
    BOOL hasResume = (res > 10);
    long idx = hasResume ? row : (row + 1);

    if (idx == 0) {
        [self jfStartPlayback:[NSNumber numberWithUnsignedInt:res]];
    } else if (idx == 1) {
        [self jfStartPlayback:[NSNumber numberWithUnsignedInt:0]];
    } else if (idx == 2) {
        NSArray *aud = [JFState(self) objectForKey:@"audioStreams"];
        if ([aud count] > 1) {
            NSInteger pos = ([[JFState(self) objectForKey:@"audioPos"] integerValue] + 1) % (NSInteger)[aud count];
            [JFState(self) setObject:[NSNumber numberWithInteger:pos] forKey:@"audioPos"];
            [[self performSelector:@selector(list)] performSelector:@selector(reload)];
        }
    } else if (idx == 3) {
        NSArray *sub = [JFState(self) objectForKey:@"subStreams"];
        if ([sub count] > 0) {
            NSInteger pos = [[JFState(self) objectForKey:@"subPos"] integerValue] + 1;
            if (pos >= (NSInteger)[sub count]) pos = -1;
            [JFState(self) setObject:[NSNumber numberWithInteger:pos] forKey:@"subPos"];
            [[self performSelector:@selector(list)] performSelector:@selector(reload)];
        }
    }
}

- (float)heightForRow:(long)row { (void)row; return 0.0f; }
- (BOOL)rowSelectable:(long)row {
    BOOL hasResume = ([self jfResumeSeconds] > 10);
    long idx = hasResume ? row : (row + 1);
    return (idx <= 3);
}
- (id)titleForRow:(long)row { (void)row; return nil; }

@end

#pragma mark - JFItemListController

static NSMutableDictionary *gJFListCache = nil;

static NSString *JFListCacheKey(NSDictionary *st) {
    JFListMode mode = (JFListMode)[[st objectForKey:@"mode"] intValue];
    if (mode == JFListModeResume || mode == JFListModeNextUp) return nil; // always fresh on new open
    return [NSString stringWithFormat:@"%d|%@|%@|%@|%@|%@|%@|%@",
            (int)mode,
            [st objectForKey:@"parentId"] ?: @"",
            [st objectForKey:@"seriesId"] ?: @"",
            [st objectForKey:@"includeTypes"] ?: @"",
            [st objectForKey:@"sortBy"] ?: @"",
            [st objectForKey:@"sortOrder"] ?: @"",
            [st objectForKey:@"extraQuery"] ?: @"",
            [st objectForKey:@"searchQuery"] ?: @""];
}

@interface JFItemListControllerImpl : NSObject
@end

@implementation JFItemListControllerImpl

- (void)controlWasActivated {
    JFCallSuperVoid0(self, _cmd);
    NSMutableDictionary *st = JFState(self);
    // Do not refetch when returning from play menu / video player
    if ([st objectForKey:@"items"] != nil) {
        return;
    }
    NSString *ckey = JFListCacheKey(st);
    if (ckey && gJFListCache) {
        id cached = [gJFListCache objectForKey:ckey];
        if ([cached isKindOfClass:[NSDictionary class]]) {
            NSArray *cItems = [cached objectForKey:@"items"];
            NSNumber *cTotal = [cached objectForKey:@"totalCount"];
            if ([cItems isKindOfClass:[NSArray class]]) {
                [st setObject:[NSMutableArray arrayWithArray:cItems] forKey:@"items"];
                if (cTotal) [st setObject:cTotal forKey:@"totalCount"];
                [st setObject:[NSNumber numberWithBool:NO] forKey:@"loading"];
                [[self performSelector:@selector(list)] performSelector:@selector(reload)];
                if ([self respondsToSelector:@selector(updatePreviewController)]) {
                    [self performSelector:@selector(updatePreviewController)];
                }
                return;
            }
        }
    }
    [self performSelector:@selector(loadItems)];
}

- (BOOL)jfSupportsPagination {
    JFListMode mode = (JFListMode)[[JFState(self) objectForKey:@"mode"] intValue];
    return (mode == JFListModeLibrary || mode == JFListModeGenres || mode == JFListModeArtists || mode == JFListModeAlbumTracks);
}

- (BOOL)jfCanLoadMore {
    if (![self jfSupportsPagination]) return NO;
    NSMutableDictionary *st = JFState(self);
    NSArray *items = [st objectForKey:@"items"];
    long total = [[st objectForKey:@"totalCount"] longValue];
    return (items && total > (long)[items count]);
}

- (void)jfFetchPageAtStartIndex:(NSInteger)startIndex isAppend:(BOOL)isAppend {
    NSMutableDictionary *st = JFState(self);
    if (isAppend) {
        if ([[st objectForKey:@"loadingMore"] boolValue]) return;
        [st setObject:[NSNumber numberWithBool:YES] forKey:@"loadingMore"];
    } else {
        [st setObject:[NSNumber numberWithBool:YES] forKey:@"loading"];
        [st setObject:[NSNumber numberWithBool:NO] forKey:@"loadingMore"];
        [[self performSelector:@selector(list)] performSelector:@selector(reload)];
    }

    NSString *ckey = [JFListCacheKey(st) copy];
    JFJSONCallback done = ^(id json, NSError *error) {
        NSMutableDictionary *curSt = JFState(self);
        [curSt setObject:[NSNumber numberWithBool:NO] forKey:@"loading"];
        [curSt setObject:[NSNumber numberWithBool:NO] forKey:@"loadingMore"];

        id listObj = [self performSelector:@selector(list)];
        long prevSel = (isAppend && [listObj respondsToSelector:@selector(selection)])
            ? ((long (*)(id, SEL))objc_msgSend)(listObj, @selector(selection))
            : -1;

        if (!error && [json isKindOfClass:[NSDictionary class]]) {
            NSArray *arr = [json objectForKey:@"Items"];
            NSNumber *tot = JFNum(json, @"TotalRecordCount");
            if ([arr isKindOfClass:[NSArray class]]) {
                NSMutableArray *merged = nil;
                if (isAppend) {
                    NSArray *existing = [curSt objectForKey:@"items"];
                    merged = existing ? [NSMutableArray arrayWithArray:existing] : [NSMutableArray array];
                    if ([arr count] > 0) {
                        [merged addObjectsFromArray:arr];
                    } else {
                        // Server returned empty page; stop paginating
                        tot = [NSNumber numberWithUnsignedInteger:[merged count]];
                    }
                } else {
                    merged = [NSMutableArray arrayWithArray:arr];
                }
                [curSt setObject:merged forKey:@"items"];
                long totalVal = tot ? [tot longValue] : (long)[merged count];
                [curSt setObject:[NSNumber numberWithLong:totalVal] forKey:@"totalCount"];
                if (ckey) {
                    if (!gJFListCache) gJFListCache = [[NSMutableDictionary alloc] init];
                    [gJFListCache setObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                             [NSArray arrayWithArray:merged], @"items",
                                             [NSNumber numberWithLong:totalVal], @"totalCount",
                                             nil]
                                     forKey:ckey];
                }
            }
        }
        [ckey release];
        [listObj performSelector:@selector(reload)];
        if (isAppend && prevSel >= 0 && [listObj respondsToSelector:@selector(setSelection:)]) {
            ((void (*)(id, SEL, long))objc_msgSend)(listObj, @selector(setSelection:), prevSel);
        }
        if ([self respondsToSelector:@selector(updatePreviewController)]) {
            [self performSelector:@selector(updatePreviewController)];
        }
    };

    JFListMode mode = (JFListMode)[[st objectForKey:@"mode"] intValue];
    JFAPIClient *api = [JFAPIClient sharedClient];
    switch (mode) {
        case JFListModeResume:
            [api fetchResumeItemsWithCompletion:done];
            break;
        case JFListModeNextUp:
            [api fetchNextUpWithCompletion:done];
            break;
        case JFListModeSeasons:
            [api fetchSeasonsForSeries:[st objectForKey:@"seriesId"] completion:done];
            break;
        case JFListModeEpisodes:
            [api fetchEpisodesForSeries:[st objectForKey:@"seriesId"] seasonId:[st objectForKey:@"parentId"] completion:done];
            break;
        case JFListModeSearch:
            [api searchItems:[st objectForKey:@"searchQuery"] completion:done];
            break;
        case JFListModeAlbumTracks:
            [api fetchTracksInAlbum:[st objectForKey:@"parentId"] startIndex:startIndex limit:200 completion:done];
            break;
        case JFListModeGenres: {
            BOOL isMusic = [[st objectForKey:@"isMusic"] boolValue];
            [api fetchGenresInParent:[st objectForKey:@"parentId"] includeTypes:[st objectForKey:@"includeTypes"] isMusic:isMusic startIndex:startIndex limit:200 completion:done];
            break;
        }
        case JFListModeArtists: {
            BOOL albumOnly = ![[st objectForKey:@"includeTypes"] isEqualToString:@"MusicVideo"];
            [api fetchArtistsInParent:[st objectForKey:@"parentId"] albumArtistsOnly:albumOnly startIndex:startIndex limit:200 completion:done];
            break;
        }
        case JFListModeLibrary:
        default:
            [api fetchItemsInParent:[st objectForKey:@"parentId"]
                       includeTypes:[st objectForKey:@"includeTypes"]
                             sortBy:[st objectForKey:@"sortBy"]
                          sortOrder:[st objectForKey:@"sortOrder"]
                         extraQuery:[st objectForKey:@"extraQuery"]
                         startIndex:startIndex
                              limit:200
                         completion:done];
            break;
    }
}

- (void)loadItems {
    [self jfFetchPageAtStartIndex:0 isAppend:NO];
}

- (void)loadMoreItems {
    NSArray *items = [JFState(self) objectForKey:@"items"];
    if (!items || ![self jfCanLoadMore]) return;
    [self jfFetchPageAtStartIndex:(NSInteger)[items count] isAppend:YES];
}

- (BOOL)jfHasShuffleRow {
    JFListMode mode = (JFListMode)[[JFState(self) objectForKey:@"mode"] intValue];
    if (mode != JFListModeAlbumTracks) return NO;
    NSArray *items = [JFState(self) objectForKey:@"items"];
    if (!items || [items count] < 2) return NO;
    int audioCount = 0;
    for (NSDictionary *it in items) {
        if ([[it objectForKey:@"Type"] isEqualToString:@"Audio"]) {
            audioCount++;
            if (audioCount >= 2) return YES;
        }
    }
    return NO;
}

- (long)itemCount {
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return 1;
    NSArray *items = [JFState(self) objectForKey:@"items"];
    if ([items count] == 0) return 1;
    return (long)[items count] + ([self jfHasShuffleRow] ? 1 : 0) + ([self jfCanLoadMore] ? 1 : 0);
}

- (id)itemForRow:(long)row {
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return JFMakeMenuItem(@"Loading...", nil, NO);
    NSArray *items = [JFState(self) objectForKey:@"items"];
    BOOL hasShuffle = [self jfHasShuffleRow];
    if (hasShuffle && row == 0) {
        return JFMakeMenuItem(@"Shuffle", [NSString stringWithFormat:@"%lu tracks", (unsigned long)[items count]], NO);
    }
    long idx = hasShuffle ? (row - 1) : row;
    if ([self jfCanLoadMore] && idx >= (long)[items count] - 35) {
        [self performSelector:@selector(loadMoreItems)];
    }
    if ([self jfCanLoadMore] && idx == (long)[items count]) {
        long total = [[JFState(self) objectForKey:@"totalCount"] longValue];
        BOOL busy = [[JFState(self) objectForKey:@"loadingMore"] boolValue];
        NSString *lbl = busy ? @"Loading more..." : @"Load More";
        NSString *sub = [NSString stringWithFormat:@"%lu / %ld", (unsigned long)[items count], total];
        return JFMakeMenuItem(lbl, sub, NO);
    }
    if ([items count] == 0 || idx < 0 || idx >= (long)[items count]) return JFMakeMenuItem(@"No items found", nil, NO);

    NSDictionary *it = [items objectAtIndex:(NSUInteger)idx];
    NSString *name = [it objectForKey:@"Name"] ?: @"Untitled";
    NSString *type = [it objectForKey:@"Type"] ?: @"";
    NSString *right = @"";
    JFListMode mode = (JFListMode)[[JFState(self) objectForKey:@"mode"] intValue];
    NSString *sortBy = [JFState(self) objectForKey:@"sortBy"] ?: @"";

    if ([type isEqualToString:@"Episode"]) {
        NSNumber *s = [it objectForKey:@"ParentIndexNumber"];
        NSNumber *e = [it objectForKey:@"IndexNumber"];
        NSString *series = [it objectForKey:@"SeriesName"];
        if ((mode == JFListModeResume || mode == JFListModeNextUp || mode == JFListModeSearch) && series) {
            name = [NSString stringWithFormat:@"%@ - %@", series, name];
        }
        if (s && e) right = [NSString stringWithFormat:@"S%02dE%02d", [s intValue], [e intValue]];
    } else if ([type isEqualToString:@"Movie"] || [type isEqualToString:@"Series"] || [type isEqualToString:@"MusicAlbum"]) {
        NSNumber *year = JFNum(it, @"ProductionYear");
        NSNumber *rating = JFNum(it, @"CommunityRating");
        if ([type isEqualToString:@"MusicAlbum"]) {
            NSString *aa = JFStr(it, @"AlbumArtist");
            if (aa && [aa length] > 0) right = aa;
            else if (year && [year intValue] > 0) right = [NSString stringWithFormat:@"%d", [year intValue]];
        } else if ([sortBy rangeOfString:@"CommunityRating"].location != NSNotFound && rating && [rating floatValue] > 0) {
            right = [NSString stringWithFormat:@"%.1f", [rating floatValue]];
        } else if (year && [year intValue] > 0) {
            right = [NSString stringWithFormat:@"%d", [year intValue]];
        }
    } else if ([type isEqualToString:@"MusicVideo"]) {
        NSArray *artists = JFArr(it, @"Artists");
        NSString *art = (artists && [artists count] > 0 && [[artists objectAtIndex:0] isKindOfClass:[NSString class]])
            ? [artists objectAtIndex:0]
            : JFStr(it, @"AlbumArtist");
        if (art && [art length] > 0) {
            right = art;
        } else {
            long long ticks = [JFNum(it, @"RunTimeTicks") longLongValue];
            if (ticks > 0) right = JFFormatSeconds((unsigned int)(ticks / 10000000LL));
        }
    } else if ([type isEqualToString:@"Audio"]) {
        NSNumber *tr = JFNum(it, @"IndexNumber");
        if (tr && [tr intValue] > 0 && mode == JFListModeAlbumTracks) {
            name = [NSString stringWithFormat:@"%02d. %@", [tr intValue], name];
        }
        long long ticks = [JFNum(it, @"RunTimeTicks") longLongValue];
        if (ticks > 0) right = JFFormatSeconds((unsigned int)(ticks / 10000000LL));
    }

    NSDictionary *ud = JFDict(it, @"UserData");
    long long posTicks = [JFNum(ud, @"PlaybackPositionTicks") longLongValue];
    if (![type isEqualToString:@"Audio"] && mode != JFListModeGenres && mode != JFListModeArtists) {
        if (posTicks > 100000000LL) {
            NSString *ts = JFFormatSeconds((unsigned int)(posTicks / 10000000LL));
            right = ([right length] > 0) ? [NSString stringWithFormat:@"%@ (%@)", right, ts] : ts;
        } else if ([JFNum(ud, @"Played") boolValue]) {
            right = ([right length] > 0) ? [NSString stringWithFormat:@"%@ ✓", right] : @"✓";
        }
    }

    BOOL isFolder = (mode == JFListModeGenres || mode == JFListModeArtists ||
                     [type isEqualToString:@"Series"] || [type isEqualToString:@"Season"] ||
                     [type isEqualToString:@"Folder"] || [type isEqualToString:@"BoxSet"] ||
                     [type isEqualToString:@"MusicAlbum"] || [type isEqualToString:@"MusicArtist"] ||
                     [type isEqualToString:@"Playlist"] || [type isEqualToString:@"Genre"] ||
                     [type isEqualToString:@"MusicGenre"]);
    return JFMakeMenuItem(name, right, isFolder);
}

- (id)previewControlForItem:(long)row {
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return nil;
    NSArray *items = [JFState(self) objectForKey:@"items"];
    BOOL hasShuffle = [self jfHasShuffleRow];
    long idx = hasShuffle ? (row - 1) : row;
    if (hasShuffle && row == 0) idx = 0;
    if (!items || idx < 0 || idx >= (long)[items count]) return nil;
    return JFCreateItemPreview([items objectAtIndex:(NSUInteger)idx]);
}

- (void)itemSelected:(long)row {
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return;
    NSArray *items = [JFState(self) objectForKey:@"items"];
    BOOL hasShuffle = [self jfHasShuffleRow];
    if (hasShuffle && row == 0) {
        JFPlayShuffledAudioList(items);
        return;
    }
    long idx = hasShuffle ? (row - 1) : row;
    if ([self jfCanLoadMore] && idx == (long)[items count]) {
        [self performSelector:@selector(loadMoreItems)];
        return;
    }
    if ([items count] == 0 || idx < 0 || idx >= (long)[items count]) return;

    NSDictionary *it = [items objectAtIndex:(NSUInteger)idx];
    NSString *type = [it objectForKey:@"Type"] ?: @"";
    NSString *itemId = [it objectForKey:@"Id"];
    NSString *name = [it objectForKey:@"Name"] ?: @"";
    JFListMode mode = (JFListMode)[[JFState(self) objectForKey:@"mode"] intValue];

    if (mode == JFListModeGenres || [type isEqualToString:@"Genre"] || [type isEqualToString:@"MusicGenre"]) {
        NSString *libId = [JFState(self) objectForKey:@"parentId"];
        NSString *inc = [JFState(self) objectForKey:@"includeTypes"];
        NSString *extra = [NSString stringWithFormat:@"&GenreIds=%@", itemId ?: @""];
        [[self performSelector:@selector(stack)] pushController:JFCreateSortedListController(name, JFListModeLibrary, libId, nil, inc, @"SortName", @"Ascending", extra)];
    } else if (mode == JFListModeArtists || [type isEqualToString:@"MusicArtist"]) {
        NSString *libId = [JFState(self) objectForKey:@"parentId"];
        NSString *inc = [JFState(self) objectForKey:@"includeTypes"];
        if ([inc isEqualToString:@"MusicVideo"]) {
            NSString *extra = [NSString stringWithFormat:@"&ArtistIds=%@", itemId ?: @""];
            [[self performSelector:@selector(stack)] pushController:JFCreateSortedListController(name, JFListModeLibrary, libId, nil, @"MusicVideo", @"SortName", @"Ascending", extra)];
        } else {
            NSString *extra = [NSString stringWithFormat:@"&AlbumArtistIds=%@", itemId ?: @""];
            [[self performSelector:@selector(stack)] pushController:JFCreateSortedListController(name, JFListModeLibrary, libId, nil, @"MusicAlbum", @"ProductionYear,SortName", @"Descending", extra)];
        }
    } else if ([type isEqualToString:@"Series"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(name, JFListModeSeasons, nil, itemId, nil, nil)];
    } else if ([type isEqualToString:@"Season"]) {
        NSString *sid = [it objectForKey:@"SeriesId"] ?: [JFState(self) objectForKey:@"seriesId"];
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(name, JFListModeEpisodes, itemId, sid, nil, nil)];
    } else if ([type isEqualToString:@"MusicAlbum"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(name, JFListModeAlbumTracks, itemId, nil, nil, nil)];
    } else if ([type isEqualToString:@"Playlist"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(name, JFListModeAlbumTracks, itemId, nil, nil, nil)];
    } else if ([type isEqualToString:@"Folder"] || [type isEqualToString:@"BoxSet"] || [type isEqualToString:@"CollectionFolder"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(name, JFListModeLibrary, itemId, nil, nil, nil)];
    } else if ([type isEqualToString:@"Audio"]) {
        JFPlayAudioList(items, idx);
    } else if (JFItemNeedsPlayMenu(it)) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemDetailController(it)];
    } else {
        JFPlayItemDirectly(it, 0);
    }
}

- (float)heightForRow:(long)row { (void)row; return 0.0f; }
- (BOOL)rowSelectable:(long)row {
    (void)row;
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return NO;
    return ([[JFState(self) objectForKey:@"items"] count] > 0);
}
- (id)titleForRow:(long)row { (void)row; return nil; }

@end

#pragma mark - JFLiveSearchController (ATVSearchViewController)

@interface JFLiveSearchControllerImpl : NSObject
@end

@implementation JFLiveSearchControllerImpl

- (BOOL)_search:(NSString *)query {
    @try {
        NSString *trimmed = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSMutableDictionary *st = JFState(self);
        [st setObject:(trimmed ?: @"") forKey:@"query"];

        id sv = [self performSelector:@selector(searchView)];
        id list = [sv respondsToSelector:@selector(list)] ? [sv performSelector:@selector(list)] : nil;

        if (!trimmed || [trimmed length] == 0) {
            [st setObject:[NSArray array] forKey:@"items"];
            [list performSelector:@selector(reload)];
            return YES;
        }

        NSString *reqQuery = [trimmed copy];
        [[JFAPIClient sharedClient] searchItems:reqQuery completion:^(id json, NSError *error) {
            NSString *cur = [JFState(self) objectForKey:@"query"];
            if (![reqQuery isEqualToString:cur]) {
                [reqQuery release];
                return;
            }
            [reqQuery release];

            NSArray *arr = [NSArray array];
            if (!error && [json isKindOfClass:[NSDictionary class]]) {
                NSArray *got = JFArr(json, @"Items");
                if (got) arr = got;
            }
            [JFState(self) setObject:arr forKey:@"items"];
            id sv2 = [self performSelector:@selector(searchView)];
            id list2 = [sv2 respondsToSelector:@selector(list)] ? [sv2 performSelector:@selector(list)] : nil;
            [list2 performSelector:@selector(reload)];
            if ([sv2 respondsToSelector:@selector(setShowListSpinner:)]) {
                NSMethodSignature *sig = [sv2 methodSignatureForSelector:@selector(setShowListSpinner:)];
                if (sig) {
                    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                    BOOL noVal = NO;
                    [inv setSelector:@selector(setShowListSpinner:)];
                    [inv setTarget:sv2];
                    [inv setArgument:&noVal atIndex:2];
                    [inv invoke];
                }
            }
        }];
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

- (void)searchWithString:(NSString *)query {
    [self _search:query];
}

- (void)_startSearchWithSearchString:(NSString *)query {
    [self _search:query];
}

- (long)numberOfSectionsInList:(id)list {
    (void)list;
    return 1;
}

- (long)list:(id)list numberOfRowsInSection:(long)section {
    (void)list; (void)section;
    NSArray *items = [JFState(self) objectForKey:@"items"];
    return (long)[items count];
}

- (id)list:(id)list sectionHeaderForSection:(long)section {
    (void)list; (void)section;
    return nil;
}

- (float)list:(id)list heightForSectionHeader:(long)section {
    (void)list; (void)section;
    return 0.0f;
}

- (float)list:(id)list heightForItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)list; (void)indexPath;
    return 48.0f;
}

- (id)list:(id)list menuItemForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)list;
    NSArray *items = [JFState(self) objectForKey:@"items"];
    NSUInteger row = [indexPath indexAtPosition:1];
    if (row >= [items count]) return nil;

    NSDictionary *it = [items objectAtIndex:row];
    NSString *name = [it objectForKey:@"Name"] ?: @"Untitled";
    NSString *type = [it objectForKey:@"Type"] ?: @"";
    NSString *right = @"";

    if ([type isEqualToString:@"Episode"]) {
        NSString *series = [it objectForKey:@"SeriesName"];
        if (series) name = [NSString stringWithFormat:@"%@ - %@", series, name];
        NSNumber *s = [it objectForKey:@"ParentIndexNumber"];
        NSNumber *e = [it objectForKey:@"IndexNumber"];
        if (s && e) right = [NSString stringWithFormat:@"S%02dE%02d", [s intValue], [e intValue]];
    } else if ([type isEqualToString:@"Movie"] || [type isEqualToString:@"Series"]) {
        NSNumber *year = JFNum(it, @"ProductionYear");
        if (year && [year intValue] > 0) right = [NSString stringWithFormat:@"%d", [year intValue]];
    } else if ([type isEqualToString:@"MusicAlbum"]) {
        NSString *aa = JFStr(it, @"AlbumArtist");
        right = (aa && [aa length] > 0) ? aa : @"Album";
    } else if ([type isEqualToString:@"MusicVideo"]) {
        NSArray *artists = JFArr(it, @"Artists");
        NSString *art = (artists && [artists count] > 0 && [[artists objectAtIndex:0] isKindOfClass:[NSString class]])
            ? [artists objectAtIndex:0]
            : JFStr(it, @"AlbumArtist");
        right = (art && [art length] > 0) ? art : @"Music Video";
    } else if ([type isEqualToString:@"Audio"]) {
        NSString *aa = JFStr(it, @"AlbumArtist");
        if (aa && [aa length] > 0) right = aa;
        else {
            long long ticks = [JFNum(it, @"RunTimeTicks") longLongValue];
            if (ticks > 0) right = JFFormatSeconds((unsigned int)(ticks / 10000000LL));
        }
    }
    BOOL isFolder = ([type isEqualToString:@"Series"] || [type isEqualToString:@"Season"] || [type isEqualToString:@"MusicAlbum"]);
    return JFMakeMenuItem(name, right, isFolder);
}

- (void)list:(id)list didFocusItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)list;
    NSArray *items = [JFState(self) objectForKey:@"items"];
    NSUInteger row = [indexPath indexAtPosition:1];
    if (row >= [items count]) return;
    id sv = [self performSelector:@selector(searchView)];
    if ([sv respondsToSelector:@selector(setPreview:)]) {
        [sv performSelector:@selector(setPreview:) withObject:JFCreateItemPreview([items objectAtIndex:row])];
    }
}

- (void)list:(id)list didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)list;
    NSArray *items = [JFState(self) objectForKey:@"items"];
    NSUInteger row = [indexPath indexAtPosition:1];
    if (row >= [items count]) return;

    NSDictionary *it = [items objectAtIndex:row];
    NSString *type = [it objectForKey:@"Type"] ?: @"";
    NSString *itemId = [it objectForKey:@"Id"];
    NSString *name = [it objectForKey:@"Name"] ?: @"";

    if ([type isEqualToString:@"Series"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(name, JFListModeSeasons, nil, itemId, nil, nil)];
    } else if ([type isEqualToString:@"Season"]) {
        NSString *sid = [it objectForKey:@"SeriesId"];
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(name, JFListModeEpisodes, itemId, sid, nil, nil)];
    } else if ([type isEqualToString:@"MusicAlbum"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(name, JFListModeAlbumTracks, itemId, nil, nil, nil)];
    } else if ([type isEqualToString:@"Audio"]) {
        JFPlayAudioList(items, row);
    } else if (JFItemNeedsPlayMenu(it)) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemDetailController(it)];
    } else {
        JFPlayItemDirectly(it, 0);
    }
}

@end

#pragma mark - JFHomeController

@interface JFHomeControllerImpl : NSObject
@end

@implementation JFHomeControllerImpl

- (void)controlWasActivated {
    JFCallSuperVoid0(self, _cmd);
    [self performSelector:@selector(rebuildRows)];
    if ([[JFConfig sharedConfig] isLoggedIn]) {
        [self performSelector:@selector(loadViews)];
    }
    [[JFState(self) objectForKey:@"vpnTimer"] invalidate];
    NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:5.0 target:self selector:@selector(pollVPNBadge) userInfo:nil repeats:YES];
    [JFState(self) setObject:t forKey:@"vpnTimer"];
}

- (void)pollVPNBadge {
    NSString *cur = [[JFConfig sharedConfig] vpnStatusSummary];
    NSString *prev = [JFState(self) objectForKey:@"lastVPNSummary"];
    NSString *curNP = [[JFPlaybackManager sharedManager] nowPlayingSummary] ?: @"";
    NSString *prevNP = [JFState(self) objectForKey:@"lastNPSummary"] ?: @"";
    if (![cur isEqualToString:prev] || ![curNP isEqualToString:prevNP]) {
        [self performSelector:@selector(rebuildRows)];
    }
}

- (void)controlWasDeactivated {
    NSTimer *t = [JFState(self) objectForKey:@"vpnTimer"];
    [t invalidate];
    [JFState(self) removeObjectForKey:@"vpnTimer"];
    JFCallSuperVoid0(self, _cmd);
}

- (void)loadViews {
    if ([[JFState(self) objectForKey:@"loading"] boolValue]) return;
    [JFState(self) setObject:[NSNumber numberWithBool:YES] forKey:@"loading"];
    [[JFAPIClient sharedClient] fetchUserViewsWithCompletion:^(id json, NSError *error) {
        [JFState(self) setObject:[NSNumber numberWithBool:NO] forKey:@"loading"];
        if (!error && [json isKindOfClass:[NSDictionary class]]) {
            NSArray *items = [json objectForKey:@"Items"];
            if ([items isKindOfClass:[NSArray class]]) {
                NSMutableArray *filtered = [NSMutableArray array];
                for (NSDictionary *v in items) {
                    NSString *ctype = [[v objectForKey:@"CollectionType"] lowercaseString] ?: @"";
                    if ([ctype isEqualToString:@"livetv"]) continue;
                    if ([ctype isEqualToString:@"movies"] ||
                        [ctype isEqualToString:@"tvshows"] ||
                        [ctype isEqualToString:@"music"] ||
                        [ctype isEqualToString:@"musicvideos"] ||
                        [ctype isEqualToString:@"playlists"] ||
                        [ctype length] == 0) {
                        [filtered addObject:v];
                    }
                }
                [JFState(self) setObject:filtered forKey:@"views"];
            }
        }
        [self performSelector:@selector(rebuildRows)];
    }];
}

- (void)rebuildRows {
    NSMutableArray *rows = [NSMutableArray array];
    JFConfig *cfg = [JFConfig sharedConfig];

    if ([cfg isLoggedIn]) {
        NSString *npSummary = [[JFPlaybackManager sharedManager] nowPlayingSummary];
        if (npSummary && [npSummary length] > 0) {
            [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                             @"nowplaying", @"type",
                             @"Now Playing", @"title",
                             npSummary, @"right",
                             nil]];
        }
        [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"resume", @"type", @"Continue Watching", @"title", nil]];
        [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"nextup", @"type", @"Next Up", @"title", nil]];
        NSArray *views = [JFState(self) objectForKey:@"views"];
        for (NSDictionary *v in views) {
            [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"view", @"type", ([v objectForKey:@"Name"] ?: @"Library"), @"title", v, @"view", nil]];
        }
        [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"search", @"type", @"Search", @"title", nil]];
        [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"vpn", @"type", @"VPN Status", @"title", [cfg vpnStatusSummary], @"right", nil]];
        [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"signout", @"type", [NSString stringWithFormat:@"Sign Out (%@)", cfg.userName ?: @"User"], @"title", nil]];
    } else {
        [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"vpn", @"type", @"VPN Status", @"title", [cfg vpnStatusSummary], @"right", nil]];
        if (![cfg isServerConfigured]) {
            [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"server", @"type", @"Set Jellyfin Server URL...", @"title", @"Not Set", @"right", nil]];
        } else {
            [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"quickconnect", @"type", @"Sign In with Quick Connect", @"title", nil]];
            [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"userpicker", @"type", @"Sign In with Username / Password", @"title", nil]];
            [rows addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"server", @"type", @"Server URL", @"title", cfg.serverURL, @"right", nil]];
        }
    }
    [JFState(self) setObject:([cfg vpnStatusSummary] ?: @"") forKey:@"lastVPNSummary"];
    [JFState(self) setObject:([[JFPlaybackManager sharedManager] nowPlayingSummary] ?: @"") forKey:@"lastNPSummary"];
    [JFState(self) setObject:rows forKey:@"rows"];
    [[self performSelector:@selector(list)] performSelector:@selector(reload)];
}

- (long)itemCount {
    return (long)[[JFState(self) objectForKey:@"rows"] count];
}

- (id)previewControlForItem:(long)row {
    NSArray *rows = [JFState(self) objectForKey:@"rows"];
    if (rows && row >= 0 && row < (long)[rows count]) {
        NSDictionary *r = [rows objectAtIndex:(NSUInteger)row];
        if ([[r objectForKey:@"type"] isEqualToString:@"nowplaying"]) {
            NSDictionary *npItem = [[JFPlaybackManager sharedManager] nowPlayingItem];
            if (npItem) return JFCreateItemPreview(npItem);
        }
    }
    return JFCreateHomePreview();
}

- (id)itemForRow:(long)row {
    NSArray *rows = [JFState(self) objectForKey:@"rows"];
    if (!rows || row < 0 || row >= (long)[rows count]) return JFMakeMenuItem(@"", nil, NO);
    NSDictionary *r = [rows objectAtIndex:(NSUInteger)row];
    NSString *type = [r objectForKey:@"type"];
    BOOL arrow = !([type isEqualToString:@"signout"]);
    return JFMakeMenuItem([r objectForKey:@"title"], [r objectForKey:@"right"], arrow);
}

- (void)itemSelected:(long)row {
    NSArray *rows = [JFState(self) objectForKey:@"rows"];
    if (!rows || row < 0 || row >= (long)[rows count]) return;
    NSDictionary *r = [rows objectAtIndex:(NSUInteger)row];
    NSString *type = [r objectForKey:@"type"];

    if ([type isEqualToString:@"nowplaying"]) {
        if (![[JFPlaybackManager sharedManager] presentNowPlaying]) {
            [self performSelector:@selector(rebuildRows)];
        }
    } else if ([type isEqualToString:@"vpn"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateVPNController()];
    } else if ([type isEqualToString:@"quickconnect"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateQuickConnectController()];
    } else if ([type isEqualToString:@"userpicker"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateUserPickerController()];
    } else if ([type isEqualToString:@"server"]) {
        id te = JFCreateTextEntry(@"Jellyfin Server URL", @"http://ip:8096", [JFConfig sharedConfig].serverURL ?: @"http://", NO, self, ^(NSString *url) {
            [[self performSelector:@selector(stack)] performSelector:@selector(popController)];
            if ([url length] > 0) {
                while ([url hasSuffix:@"/"]) url = [url substringToIndex:[url length] - 1];
                [JFConfig sharedConfig].serverURL = url;
                [[JFConfig sharedConfig] save];
                [self performSelector:@selector(rebuildRows)];
            }
        });
        [[self performSelector:@selector(stack)] pushController:te];
    } else if ([type isEqualToString:@"resume"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(@"Continue Watching", JFListModeResume, nil, nil, nil, nil)];
    } else if ([type isEqualToString:@"nextup"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(@"Next Up", JFListModeNextUp, nil, nil, nil, nil)];
    } else if ([type isEqualToString:@"view"]) {
        NSDictionary *v = [r objectForKey:@"view"];
        NSString *vName = [v objectForKey:@"Name"] ?: @"Library";
        NSString *vId = [v objectForKey:@"Id"];
        NSString *ctype = [[v objectForKey:@"CollectionType"] lowercaseString] ?: @"";
        if ([ctype isEqualToString:@"movies"] || [ctype isEqualToString:@"tvshows"] ||
            [ctype isEqualToString:@"music"] || [ctype isEqualToString:@"musicvideos"]) {
            [[self performSelector:@selector(stack)] pushController:JFCreateLibraryHubController(vName, vId, ctype)];
        } else {
            [[self performSelector:@selector(stack)] pushController:JFCreateItemListController(vName, JFListModeLibrary, vId, nil, nil, nil)];
        }
    } else if ([type isEqualToString:@"search"]) {
        [[self performSelector:@selector(stack)] pushController:JFCreateLiveSearchController()];
    } else if ([type isEqualToString:@"signout"]) {
        [[JFConfig sharedConfig] clearSession];
        [JFState(self) removeObjectForKey:@"views"];
        [gJFListCache removeAllObjects];
        [self performSelector:@selector(rebuildRows)];
    }
}

- (float)heightForRow:(long)row { (void)row; return 0.0f; }
- (BOOL)rowSelectable:(long)row { (void)row; return YES; }
- (id)titleForRow:(long)row { (void)row; return nil; }

@end

#pragma mark - JFLibraryHubController (Movies / TV Shows / Music Sort & Browse Hub)

@interface JFLibraryHubControllerImpl : NSObject
@end

@implementation JFLibraryHubControllerImpl

- (NSArray *)jfHubRows {
    NSString *ctype = [JFState(self) objectForKey:@"collectionType"] ?: @"";
    if ([ctype isEqualToString:@"music"]) {
        return [NSArray arrayWithObjects:
                [NSDictionary dictionaryWithObjectsAndKeys:@"shuffle_all", @"action", @"Shuffle All", @"title", @"Play random songs", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"albums_az", @"action", @"Albums", @"title", @"A–Z", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"artists", @"action", @"Artists", @"title", @"A–Z", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"songs_az", @"action", @"Songs", @"title", @"A–Z", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"music_recent", @"action", @"Recently Added", @"title", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"music_genres", @"action", @"Genres", @"title", nil],
                nil];
    } else if ([ctype isEqualToString:@"musicvideos"]) {
        return [NSArray arrayWithObjects:
                [NSDictionary dictionaryWithObjectsAndKeys:@"all_az", @"action", @"All Music Videos", @"title", @"A–Z", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"recent", @"action", @"Recently Added", @"title", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"by_year", @"action", @"By Year", @"title", @"Newest", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"mv_artists", @"action", @"Artists", @"title", @"A–Z", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"genres", @"action", @"Genres", @"title", nil],
                nil];
    } else if ([ctype isEqualToString:@"tvshows"]) {
        return [NSArray arrayWithObjects:
                [NSDictionary dictionaryWithObjectsAndKeys:@"all_az", @"action", @"All TV Shows", @"title", @"A–Z", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"recent", @"action", @"Recently Added", @"title", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"by_year", @"action", @"By Year", @"title", @"Newest", @"right", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"genres", @"action", @"Genres", @"title", nil],
                [NSDictionary dictionaryWithObjectsAndKeys:@"unwatched", @"action", @"Unwatched", @"title", nil],
                nil];
    }
    return [NSArray arrayWithObjects:
            [NSDictionary dictionaryWithObjectsAndKeys:@"all_az", @"action", @"All Movies", @"title", @"A–Z", @"right", nil],
            [NSDictionary dictionaryWithObjectsAndKeys:@"recent", @"action", @"Recently Added", @"title", nil],
            [NSDictionary dictionaryWithObjectsAndKeys:@"by_year", @"action", @"By Year", @"title", @"Newest", @"right", nil],
            [NSDictionary dictionaryWithObjectsAndKeys:@"by_rating", @"action", @"Top Rated", @"title", @"Rating", @"right", nil],
            [NSDictionary dictionaryWithObjectsAndKeys:@"genres", @"action", @"Genres", @"title", nil],
            [NSDictionary dictionaryWithObjectsAndKeys:@"unwatched", @"action", @"Unwatched", @"title", nil],
            nil];
}

- (long)itemCount {
    return (long)[[self jfHubRows] count];
}

- (id)previewControlForItem:(long)row {
    (void)row;
    return JFCreateHomePreview();
}

- (id)itemForRow:(long)row {
    NSArray *rows = [self jfHubRows];
    if (row < 0 || row >= (long)[rows count]) return JFMakeMenuItem(@"", nil, NO);
    NSDictionary *r = [rows objectAtIndex:(NSUInteger)row];
    BOOL isShuffle = [[r objectForKey:@"action"] isEqualToString:@"shuffle_all"];
    NSString *right = [r objectForKey:@"right"];
    if (isShuffle && [[JFState(self) objectForKey:@"shuffling"] boolValue]) {
        right = @"Loading...";
    }
    return JFMakeMenuItem([r objectForKey:@"title"], right, !isShuffle);
}

- (void)itemSelected:(long)row {
    NSArray *rows = [self jfHubRows];
    if (row < 0 || row >= (long)[rows count]) return;
    NSDictionary *r = [rows objectAtIndex:(NSUInteger)row];
    NSString *action = [r objectForKey:@"action"];
    NSString *libId = [JFState(self) objectForKey:@"parentId"];
    NSString *ctype = [JFState(self) objectForKey:@"collectionType"] ?: @"";
    NSString *itemType = @"Movie";
    if ([ctype isEqualToString:@"tvshows"]) itemType = @"Series";
    else if ([ctype isEqualToString:@"musicvideos"]) itemType = @"MusicVideo";

    if ([action isEqualToString:@"shuffle_all"]) {
        if ([[JFState(self) objectForKey:@"shuffling"] boolValue]) return;
        [JFState(self) setObject:[NSNumber numberWithBool:YES] forKey:@"shuffling"];
        [[self performSelector:@selector(list)] performSelector:@selector(reload)];
        [[JFAPIClient sharedClient] fetchRandomAudioInParent:libId limit:100 completion:^(id json, NSError *error) {
            [JFState(self) setObject:[NSNumber numberWithBool:NO] forKey:@"shuffling"];
            [[self performSelector:@selector(list)] performSelector:@selector(reload)];
            if (!error && [json isKindOfClass:[NSDictionary class]]) {
                NSArray *items = [json objectForKey:@"Items"];
                if ([items isKindOfClass:[NSArray class]] && [items count] > 0) {
                    JFPlayAudioList(items, 0);
                    return;
                }
            }
            JFShowAlert(self, @"Shuffle All", @"No songs found", @"Could not load tracks from this music library.");
        }];
        return;
    }

    id vc = nil;
    if ([action isEqualToString:@"all_az"]) {
        vc = JFCreateSortedListController([r objectForKey:@"title"], JFListModeLibrary, libId, nil, itemType, @"SortName", @"Ascending", nil);
    } else if ([action isEqualToString:@"recent"]) {
        vc = JFCreateSortedListController(@"Recently Added", JFListModeLibrary, libId, nil, itemType, @"DateCreated", @"Descending", nil);
    } else if ([action isEqualToString:@"by_year"]) {
        vc = JFCreateSortedListController(@"By Year", JFListModeLibrary, libId, nil, itemType, @"ProductionYear,SortName", @"Descending", nil);
    } else if ([action isEqualToString:@"by_rating"]) {
        vc = JFCreateSortedListController(@"Top Rated", JFListModeLibrary, libId, nil, itemType, @"CommunityRating,SortName", @"Descending", nil);
    } else if ([action isEqualToString:@"genres"]) {
        vc = JFCreateSortedListController(@"Genres", JFListModeGenres, libId, nil, itemType, @"SortName", @"Ascending", nil);
    } else if ([action isEqualToString:@"unwatched"]) {
        vc = JFCreateSortedListController(@"Unwatched", JFListModeLibrary, libId, nil, itemType, @"SortName", @"Ascending", @"&IsPlayed=false");
    } else if ([action isEqualToString:@"albums_az"]) {
        vc = JFCreateSortedListController(@"Albums", JFListModeLibrary, libId, nil, @"MusicAlbum", @"SortName", @"Ascending", nil);
    } else if ([action isEqualToString:@"artists"]) {
        vc = JFCreateSortedListController(@"Artists", JFListModeArtists, libId, nil, @"MusicAlbum", @"SortName", @"Ascending", nil);
    } else if ([action isEqualToString:@"mv_artists"]) {
        vc = JFCreateSortedListController(@"Artists", JFListModeArtists, libId, nil, @"MusicVideo", @"SortName", @"Ascending", nil);
    } else if ([action isEqualToString:@"songs_az"]) {
        vc = JFCreateSortedListController(@"Songs", JFListModeLibrary, libId, nil, @"Audio", @"SortName", @"Ascending", nil);
    } else if ([action isEqualToString:@"music_recent"]) {
        vc = JFCreateSortedListController(@"Recently Added", JFListModeLibrary, libId, nil, @"MusicAlbum", @"DateCreated", @"Descending", nil);
    } else if ([action isEqualToString:@"music_genres"]) {
        vc = JFCreateSortedListController(@"Genres", JFListModeGenres, libId, nil, @"MusicAlbum", @"SortName", @"Ascending", nil);
        [JFState(vc) setObject:[NSNumber numberWithBool:YES] forKey:@"isMusic"];
    }
    if (vc) {
        [[self performSelector:@selector(stack)] pushController:vc];
    }
}

- (float)heightForRow:(long)row { (void)row; return 0.0f; }
- (BOOL)rowSelectable:(long)row { (void)row; return YES; }
- (id)titleForRow:(long)row { (void)row; return nil; }

@end

#pragma mark - Registration & Factories

void JFRegisterControllerClasses(void) {
    JFRegisterSubclass("JFHomeController", "BRMediaMenuController", [JFHomeControllerImpl class]);
    JFRegisterSubclass("JFLibraryHubController", "BRMediaMenuController", [JFLibraryHubControllerImpl class]);
    JFRegisterSubclass("JFVPNController", "BRMediaMenuController", [JFVPNControllerImpl class]);
    JFRegisterSubclass("JFQuickConnectController", "BRMenuController", [JFQuickConnectControllerImpl class]);
    JFRegisterSubclass("JFUserPickerController", "BRMenuController", [JFUserPickerControllerImpl class]);
    JFRegisterSubclass("JFItemListController", "BRMediaMenuController", [JFItemListControllerImpl class]);
    JFRegisterSubclass("JFItemDetailController", "BRMediaMenuController", [JFItemDetailControllerImpl class]);
    JFRegisterSubclass("JFLiveSearchController", "ATVSearchViewController", [JFLiveSearchControllerImpl class]);
}

static id JFInitMenuController(const char *clsName, NSString *title) {
    JFRegisterControllerClasses();
    Class cls = objc_getClass(clsName);
    id vc = [[[cls alloc] init] autorelease];
    id theme = [BRCLS(BRThemeInfo) sharedTheme];
    [vc setListTitle:(title ?: @"Jellyfin") withAttributes:[theme menuTitleTextAttributes]];
    id list = [vc performSelector:@selector(list)];
    if ([list respondsToSelector:@selector(setDatasource:)]) {
        [list performSelector:@selector(setDatasource:) withObject:vc];
    } else if ([list respondsToSelector:@selector(setDataSource:)]) {
        [list performSelector:@selector(setDataSource:) withObject:vc];
    }
    return vc;
}

id JFCreateHomeController(void) {
    id vc = JFInitMenuController("JFHomeController", @"Jellyfin");
    [vc performSelector:@selector(rebuildRows)];
    return vc;
}

id JFCreateLibraryHubController(NSString *title, NSString *parentId, NSString *collectionType) {
    id vc = JFInitMenuController("JFLibraryHubController", title ?: @"Library");
    NSMutableDictionary *st = JFState(vc);
    if (parentId) [st setObject:parentId forKey:@"parentId"];
    if (collectionType) [st setObject:collectionType forKey:@"collectionType"];
    return vc;
}

id JFCreateVPNController(void) {
    id vc = JFInitMenuController("JFVPNController", @"WireGuard VPN");
    [vc performSelector:@selector(refreshStatus)];
    return vc;
}

id JFCreateQuickConnectController(void) {
    id vc = JFInitMenuController("JFQuickConnectController", @"Quick Connect");
    [JFState(vc) setObject:@"Requesting code from Jellyfin..." forKey:@"statusText"];
    return vc;
}

id JFCreateUserPickerController(void) {
    id vc = JFInitMenuController("JFUserPickerController", @"Sign In");
    [JFState(vc) setObject:[NSNumber numberWithBool:YES] forKey:@"loading"];
    return vc;
}

id JFCreateItemListController(NSString *title, JFListMode mode, NSString *parentId, NSString *seriesId, NSString *types, NSString *query) {
    id vc = JFInitMenuController("JFItemListController", title);
    NSMutableDictionary *st = JFState(vc);
    [st setObject:[NSNumber numberWithInt:(int)mode] forKey:@"mode"];
    [st setObject:[NSNumber numberWithBool:YES] forKey:@"loading"];
    if (parentId) [st setObject:parentId forKey:@"parentId"];
    if (seriesId) [st setObject:seriesId forKey:@"seriesId"];
    if (types)    [st setObject:types forKey:@"includeTypes"];
    if (query)    [st setObject:query forKey:@"searchQuery"];
    return vc;
}

id JFCreateSortedListController(NSString *title, JFListMode mode, NSString *parentId, NSString *seriesId, NSString *types, NSString *sortBy, NSString *sortOrder, NSString *extraQuery) {
    id vc = JFCreateItemListController(title, mode, parentId, seriesId, types, nil);
    NSMutableDictionary *st = JFState(vc);
    if (sortBy)     [st setObject:sortBy forKey:@"sortBy"];
    if (sortOrder)  [st setObject:sortOrder forKey:@"sortOrder"];
    if (extraQuery) [st setObject:extraQuery forKey:@"extraQuery"];
    return vc;
}

id JFCreateItemDetailController(NSDictionary *item) {
    id vc = JFInitMenuController("JFItemDetailController", [item objectForKey:@"Name"] ?: @"Details");
    NSMutableDictionary *st = JFState(vc);
    if (item) [st setObject:item forKey:@"item"];

    NSDictionary *ms = nil;
    NSArray *sources = [item objectForKey:@"MediaSources"];
    if ([sources isKindOfClass:[NSArray class]] && [sources count] > 0) {
        ms = [sources objectAtIndex:0];
        [st setObject:ms forKey:@"mediaSource"];
    }

    NSMutableArray *aud = [NSMutableArray array];
    NSMutableArray *sub = [NSMutableArray array];
    NSInteger audPos = 0;
    for (NSDictionary *s in [ms objectForKey:@"MediaStreams"]) {
        NSString *t = [s objectForKey:@"Type"];
        if ([t isEqualToString:@"Audio"]) {
            if ([[s objectForKey:@"IsDefault"] boolValue]) audPos = (NSInteger)[aud count];
            [aud addObject:s];
        } else if ([t isEqualToString:@"Subtitle"]) {
            [sub addObject:s];
        }
    }
    [st setObject:aud forKey:@"audioStreams"];
    [st setObject:sub forKey:@"subStreams"];
    [st setObject:[NSNumber numberWithInteger:audPos] forKey:@"audioPos"];
    [st setObject:[NSNumber numberWithInteger:-1] forKey:@"subPos"];
    return vc;
}

id JFCreateLiveSearchController(void) {
    JFRegisterControllerClasses();
    Class cls = objc_getClass("JFLiveSearchController");
    id vc = [[[cls alloc] init] autorelease];
    id sv = [vc performSelector:@selector(searchView)];
    if ([sv respondsToSelector:@selector(setPreviewEnabled:)]) {
        NSMethodSignature *sig = [sv methodSignatureForSelector:@selector(setPreviewEnabled:)];
        if (sig) {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            BOOL yesVal = YES;
            [inv setSelector:@selector(setPreviewEnabled:)];
            [inv setTarget:sv];
            [inv setArgument:&yesVal atIndex:2];
            [inv invoke];
        }
    }
    id list = [sv respondsToSelector:@selector(list)] ? [sv performSelector:@selector(list)] : nil;
    if ([list respondsToSelector:@selector(setDataSource:)]) {
        [list performSelector:@selector(setDataSource:) withObject:vc];
    }
    if ([list respondsToSelector:@selector(setDelegate:)]) {
        [list performSelector:@selector(setDelegate:) withObject:vc];
    }
    return vc;
}
