#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>

static void (*orig_setInternetMerchants)(id, SEL, NSArray *) = NULL;
static void (*orig_setAppliances)(id, SEL, NSArray *) = NULL;
static void (*orig_setOtherAppliances)(id, SEL, NSArray *) = NULL;
static void (*orig_setTopShelfAppliances)(id, SEL, NSArray *) = NULL;
static NSArray *(*orig_arrangedAppliances)(id, SEL) = NULL;
static NSArray *(*orig_settingsLoadCategories)(id, SEL) = NULL;
static id (*orig_settingsControllerForId)(id, SEL, id, id) = NULL;

// SettingsGeneralViewController hooks (hide "Send Data to Apple")
static long (*orig_genNumRows)(id, SEL, id, long) = NULL;
static id (*orig_genMenuItem)(id, SEL, id, id) = NULL;
static void (*orig_genDidSelect)(id, SEL, id, id) = NULL;
static void (*orig_genDidFocus)(id, SEL, id, id) = NULL;
static void (*orig_genToggleUsage)(id, SEL) = NULL;

static BOOL isAllowedAppliance(id appliance) {
    if (!appliance) return NO;
    id info = nil;
    if ([appliance respondsToSelector:@selector(applianceInfo)]) {
        info = [appliance performSelector:@selector(applianceInfo)];
    }
    NSString *key = nil;
    if (info && [info respondsToSelector:@selector(key)]) {
        key = [info performSelector:@selector(key)];
    }
    if (!key) return NO;

    if ([key isEqualToString:@"com.apple.frontrow.appliance.settings"]) return YES;
    if ([key isEqualToString:@"com.custom.atv.jellyfin"]) return YES;
    return NO;
}

static NSArray *filterAppliances(NSArray *input) {
    if (!input) return nil;
    NSMutableArray *kept = [NSMutableArray array];
    for (id app in input) {
        if (isAllowedAppliance(app)) {
            [kept addObject:app];
        }
    }
    [kept sortUsingComparator:^NSComparisonResult(id a, id b) {
        NSString *ka = [[a performSelector:@selector(applianceInfo)] performSelector:@selector(key)];
        NSString *kb = [[b performSelector:@selector(applianceInfo)] performSelector:@selector(key)];
        BOOL aJF = [ka isEqualToString:@"com.custom.atv.jellyfin"];
        BOOL bJF = [kb isEqualToString:@"com.custom.atv.jellyfin"];
        if (aJF && !bJF) return NSOrderedAscending;
        if (!aJF && bJF) return NSOrderedDescending;
        return [ka compare:kb];
    }];
    return kept;
}

static BOOL isAllowedMerchant(id merchant) {
    if (!merchant) return NO;
    NSString *mid = nil;
    if ([merchant respondsToSelector:@selector(identifier)]) {
        mid = [merchant performSelector:@selector(identifier)];
    }
    if (!mid && [merchant respondsToSelector:@selector(merchantID)]) {
        mid = [merchant performSelector:@selector(merchantID)];
    }
    if (!mid && [merchant respondsToSelector:@selector(info)]) {
        id info = [merchant performSelector:@selector(info)];
        if ([info respondsToSelector:@selector(merchantID)]) {
            mid = [info performSelector:@selector(merchantID)];
        }
    }
    if (mid && [mid isEqualToString:@"com.custom.atv.jellyfin"]) return YES;
    return NO;
}

static void hooked_setInternetMerchants(id self, SEL _cmd, NSArray *merchants) {
    NSMutableArray *kept = [NSMutableArray array];
    for (id m in merchants) {
        if (isAllowedMerchant(m)) {
            [kept addObject:m];
        }
    }
    orig_setInternetMerchants(self, _cmd, kept);
}

static void hooked_setAppliances(id self, SEL _cmd, NSArray *appliances) {
    orig_setAppliances(self, _cmd, filterAppliances(appliances));
}

static void hooked_setOtherAppliances(id self, SEL _cmd, NSArray *appliances) {
    (void)appliances;
    // On ATV3, keep the lower grid empty so Jellyfin sits right next to Settings in the top row.
    orig_setOtherAppliances(self, _cmd, [NSArray array]);
}

static void hooked_setTopShelfAppliances(id self, SEL _cmd, NSArray *appliances) {
    NSMutableArray *combined = [NSMutableArray array];
    if (appliances) [combined addObjectsFromArray:appliances];
    if ([self respondsToSelector:@selector(appliances)]) {
        NSArray *allApps = [self performSelector:@selector(appliances)];
        for (id app in allApps) {
            if (isAllowedAppliance(app) && ![combined containsObject:app]) {
                [combined addObject:app];
            }
        }
    }
    Class mgrCls = objc_getClass("BRApplianceManager");
    if (mgrCls && [mgrCls respondsToSelector:@selector(singleton)]) {
        id mgr = [mgrCls performSelector:@selector(singleton)];
        if (mgr && [mgr respondsToSelector:@selector(appliances)]) {
            NSArray *mgrApps = [mgr performSelector:@selector(appliances)];
            for (id app in mgrApps) {
                if (isAllowedAppliance(app) && ![combined containsObject:app]) {
                    [combined addObject:app];
                }
            }
        }
    }
    orig_setTopShelfAppliances(self, _cmd, filterAppliances(combined));
}

static NSArray *hooked_arrangedAppliances(id self, SEL _cmd) {
    return filterAppliances(orig_arrangedAppliances(self, _cmd));
}

#pragma mark - Settings Cleanup (Remove iTunes Store & Computers, Promote Wi-Fi)

static NSString *const kCustomWiFiCategoryID   = @"com.custom.settings.wifi";
static NSString *const kCustomUpdateCategoryID = @"com.custom.settings.github_update";

static NSDictionary *readUpdaterStatus(void) {
    NSData *d = [NSData dataWithContentsOfFile:@"/var/run/atv-updater.status"];
    if (!d) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : nil;
}

static NSString *readInstalledUpdaterVersion(void) {
    NSString *s = [NSString stringWithContentsOfFile:@"/etc/atv-updater/version" encoding:NSUTF8StringEncoding error:nil];
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return ([s length] > 0) ? s : @"not installed";
}

@interface ATVUpdateStatusHelper : NSObject {
    id _alert;
    NSTimer *_timer;
    int _ticks;
}
- (id)initWithAlert:(id)alert;
@end

@implementation ATVUpdateStatusHelper
- (id)initWithAlert:(id)alert {
    self = [super init];
    if (self) {
        _alert = [alert retain];
        _ticks = 0;
        _timer = [[NSTimer scheduledTimerWithTimeInterval:1.0
                                                   target:self
                                                 selector:@selector(poll:)
                                                 userInfo:nil
                                                  repeats:YES] retain];
    }
    return self;
}
- (void)stop {
    [_timer invalidate];
    [_timer release];
    _timer = nil;
    [_alert release];
    _alert = nil;
}
- (void)poll:(NSTimer *)t {
    (void)t;
    _ticks++;
    if (!_alert || _ticks > 90) {
        [self stop];
        return;
    }
    Class stackMgrCls = objc_getClass("BRApplicationStackManager");
    if (stackMgrCls) {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(stackMgrCls, sel_registerName("singleton"));
        id stack = mgr ? ((id (*)(id, SEL))objc_msgSend)(mgr, sel_registerName("stack")) : nil;
        id top = stack ? ((id (*)(id, SEL))objc_msgSend)(stack, sel_registerName("peekController")) : nil;
        if (top != _alert && _ticks > 2) {
            [self stop];
            return;
        }
    }

    NSDictionary *st = readUpdaterStatus();
    if (!st) return;
    id sVal = [st objectForKey:@"state"];
    id iVal = [st objectForKey:@"installed_version"];
    id lVal = [st objectForKey:@"latest_version"];
    id eVal = [st objectForKey:@"error"];
    NSString *state = [sVal isKindOfClass:[NSString class]] ? (NSString *)sVal : @"";
    NSString *inst  = ([iVal isKindOfClass:[NSString class]] && [(NSString *)iVal length] > 0) ? (NSString *)iVal : readInstalledUpdaterVersion();
    NSString *lat   = [lVal isKindOfClass:[NSString class]] ? (NSString *)lVal : @"";
    NSString *err   = [eVal isKindOfClass:[NSString class]] ? (NSString *)eVal : @"";

    NSString *primary = nil;
    NSString *secondary = nil;
    BOOL done = NO;

    if ([state isEqualToString:@"checking"]) {
        primary = @"Checking GitHub Releases...";
        secondary = [NSString stringWithFormat:@"Installed: %@", inst];
    } else if ([state isEqualToString:@"downloading"]) {
        primary = [NSString stringWithFormat:@"Downloading %@...", lat];
        secondary = @"Please wait, do not unplug power.";
    } else if ([state isEqualToString:@"installing"]) {
        primary = [NSString stringWithFormat:@"Installing %@...", lat];
        secondary = @"Apple TV will reload automatically when done.";
    } else if ([state isEqualToString:@"up_to_date"]) {
        primary = [NSString stringWithFormat:@"Up to Date (%@)", ([lat length] > 0 ? lat : inst)];
        secondary = @"Press Menu to go back.";
        done = YES;
    } else if ([state isEqualToString:@"error"]) {
        primary = @"Update Check Failed";
        secondary = ([err length] > 0) ? err : @"Could not reach GitHub Releases.";
        done = YES;
    }

    if (primary && [_alert respondsToSelector:sel_registerName("setPrimaryText:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(_alert, sel_registerName("setPrimaryText:"), primary);
    }
    if (secondary && [_alert respondsToSelector:sel_registerName("setSecondaryText:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(_alert, sel_registerName("setSecondaryText:"), secondary);
    }
    if (done) {
        [self stop];
    }
}
- (void)dealloc {
    [self stop];
    [super dealloc];
}
@end

static ATVUpdateStatusHelper *gUpdateHelper = nil;

static NSArray *hooked_settingsLoadCategories(id self, SEL _cmd) {
    NSArray *cats = orig_settingsLoadCategories(self, _cmd);
    if (!cats) return nil;
    NSMutableArray *kept = [NSMutableArray array];

    // Add top-level Wi-Fi & Check for GitHub Release shortcuts on the Settings main page
    Class catCls = objc_getClass("BRApplianceCategory");
    if (catCls && [catCls respondsToSelector:@selector(categoryWithName:identifier:preferredOrder:)]) {
        id wifiCat = ((id (*)(id, SEL, id, id, float))objc_msgSend)(
            catCls,
            @selector(categoryWithName:identifier:preferredOrder:),
            @"Wi-Fi",
            kCustomWiFiCategoryID,
            -2.0f);
        if (wifiCat) {
            [kept addObject:wifiCat];
        }
        id updCat = ((id (*)(id, SEL, id, id, float))objc_msgSend)(
            catCls,
            @selector(categoryWithName:identifier:preferredOrder:),
            @"Check for GitHub Release",
            kCustomUpdateCategoryID,
            -1.0f);
        if (updCat) {
            [kept addObject:updCat];
        }
    }

    for (id cat in cats) {
        NSString *name = [cat respondsToSelector:@selector(name)] ? [cat performSelector:@selector(name)] : @"";
        NSString *ident = [cat respondsToSelector:@selector(identifier)] ? [NSString stringWithFormat:@"%@", [cat performSelector:@selector(identifier)]] : @"";
        NSString *nLow = [name lowercaseString];
        NSString *iLow = [ident lowercaseString];

        if ([nLow rangeOfString:@"itunes"].location != NSNotFound ||
            [iLow rangeOfString:@"store"].location != NSNotFound ||
            [nLow rangeOfString:@"computer"].location != NSNotFound ||
            [iLow rangeOfString:@"computer"].location != NSNotFound) {
            continue;
        }
        [kept addObject:cat];
    }
    return kept;
}

static id hooked_settingsControllerForId(id self, SEL _cmd, id identifier, id args) {
    if ([identifier isKindOfClass:[NSString class]]) {
        if ([(NSString *)identifier isEqualToString:kCustomWiFiCategoryID]) {
            Class netCls = objc_getClass("SettingsNetworkViewController");
            if (netCls) {
                return [[[netCls alloc] init] autorelease];
            }
        } else if ([(NSString *)identifier isEqualToString:kCustomUpdateCategoryID]) {
            // Trigger root atv-updater daemon via /tmp/atv-updater.cmd
            [@"update\n" writeToFile:@"/tmp/atv-updater.cmd" atomically:YES encoding:NSUTF8StringEncoding error:nil];

            Class alertCls = objc_getClass("BRAlertController");
            if (alertCls) {
                NSString *inst = readInstalledUpdaterVersion();
                id alert = ((id (*)(id, SEL, int, id, id, id))objc_msgSend)(
                    alertCls,
                    sel_registerName("alertOfType:titled:primaryText:secondaryText:"),
                    0,
                    @"GitHub Release Updater",
                    @"Checking GitHub Releases...",
                    [NSString stringWithFormat:@"Installed: %@", inst]);
                if (alert) {
                    [gUpdateHelper stop];
                    [gUpdateHelper release];
                    gUpdateHelper = [[ATVUpdateStatusHelper alloc] initWithAlert:alert];
                    return alert;
                }
            }
        }
    }
    return orig_settingsControllerForId(self, _cmd, identifier, args);
}

#pragma mark - SettingsGeneralViewController (Remove "Send Data to Apple" & moved "Network")

static NSIndexPath *makeIndexPath(NSUInteger sec, NSUInteger row) {
    NSUInteger idxs[2] = { sec, row };
    return [NSIndexPath indexPathWithIndexes:idxs length:2];
}

static BOOL shouldHideGeneralRow(id self, id list, long section, long row) {
    id item = orig_genMenuItem(self, @selector(list:menuItemForRowAtIndexPath:), list, makeIndexPath((NSUInteger)section, (NSUInteger)row));
    if (!item || ![item respondsToSelector:@selector(text)]) return NO;
    id t = [item performSelector:@selector(text)];
    NSString *label = [t isKindOfClass:[NSString class]] ? (NSString *)t : ([t respondsToSelector:@selector(string)] ? [t performSelector:@selector(string)] : nil);
    if (!label) return NO;
    if ([label rangeOfString:@"Send Data to Apple" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([label caseInsensitiveCompare:@"Network"] == NSOrderedSame) return YES;
    return NO;
}

static long mapVisibleRowToOrig(id self, id list, long section, long visibleRow) {
    long total = orig_genNumRows(self, @selector(list:numberOfRowsInSection:), list, section);
    long seen = 0;
    for (long r = 0; r < total; r++) {
        if (shouldHideGeneralRow(self, list, section, r)) continue;
        if (seen == visibleRow) return r;
        seen++;
    }
    return visibleRow;
}

static id remapIndexPath(id self, id list, id indexPath) {
    if (![indexPath isKindOfClass:[NSIndexPath class]] || [(NSIndexPath *)indexPath length] < 2) return indexPath;
    NSUInteger sec = [(NSIndexPath *)indexPath indexAtPosition:0];
    NSUInteger row = [(NSIndexPath *)indexPath indexAtPosition:1];
    long origRow = mapVisibleRowToOrig(self, list, (long)sec, (long)row);
    return makeIndexPath(sec, (NSUInteger)origRow);
}

static long hooked_genNumRows(id self, SEL _cmd, id list, long section) {
    long total = orig_genNumRows(self, _cmd, list, section);
    long hiddenCount = 0;
    for (long r = 0; r < total; r++) {
        if (shouldHideGeneralRow(self, list, section, r)) hiddenCount++;
    }
    return (total > hiddenCount) ? (total - hiddenCount) : 0;
}

static id hooked_genMenuItem(id self, SEL _cmd, id list, id indexPath) {
    return orig_genMenuItem(self, _cmd, list, remapIndexPath(self, list, indexPath));
}

static void hooked_genDidSelect(id self, SEL _cmd, id list, id indexPath) {
    orig_genDidSelect(self, _cmd, list, remapIndexPath(self, list, indexPath));
}

static void hooked_genDidFocus(id self, SEL _cmd, id list, id indexPath) {
    orig_genDidFocus(self, _cmd, list, remapIndexPath(self, list, indexPath));
}

static void hooked_genToggleUsage(id self, SEL _cmd) {
    (void)self; (void)_cmd;
}

__attribute__((constructor))
static void ATVHomeCleanerInit(void) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];

    Class mainMenuCls = objc_getClass("ATVMainMenuController");
    if (mainMenuCls) {
        if (class_getInstanceMethod(mainMenuCls, @selector(setInternetMerchants:))) {
            MSHookMessageEx(mainMenuCls, @selector(setInternetMerchants:), (IMP)hooked_setInternetMerchants, (IMP *)&orig_setInternetMerchants);
        }
        if (class_getInstanceMethod(mainMenuCls, @selector(setAppliances:))) {
            MSHookMessageEx(mainMenuCls, @selector(setAppliances:), (IMP)hooked_setAppliances, (IMP *)&orig_setAppliances);
        }
        if (class_getInstanceMethod(mainMenuCls, @selector(setOtherAppliances:))) {
            MSHookMessageEx(mainMenuCls, @selector(setOtherAppliances:), (IMP)hooked_setOtherAppliances, (IMP *)&orig_setOtherAppliances);
        }
        if (class_getInstanceMethod(mainMenuCls, @selector(setTopShelfAppliances:))) {
            MSHookMessageEx(mainMenuCls, @selector(setTopShelfAppliances:), (IMP)hooked_setTopShelfAppliances, (IMP *)&orig_setTopShelfAppliances);
        }
    }

    Class mgrCls = objc_getClass("BRApplianceManager");
    if (mgrCls) {
        MSHookMessageEx(mgrCls, @selector(arrangedAppliances), (IMP)hooked_arrangedAppliances, (IMP *)&orig_arrangedAppliances);
    }

    Class settingsAppCls = objc_getClass("SETTINGSAppliance");
    if (settingsAppCls) {
        MSHookMessageEx(settingsAppCls, @selector(loadCategories), (IMP)hooked_settingsLoadCategories, (IMP *)&orig_settingsLoadCategories);
        MSHookMessageEx(settingsAppCls, @selector(controllerForIdentifier:args:), (IMP)hooked_settingsControllerForId, (IMP *)&orig_settingsControllerForId);
    }

    Class genCls = objc_getClass("SettingsGeneralViewController");
    if (genCls) {
        MSHookMessageEx(genCls, @selector(list:numberOfRowsInSection:), (IMP)hooked_genNumRows, (IMP *)&orig_genNumRows);
        MSHookMessageEx(genCls, @selector(list:menuItemForRowAtIndexPath:), (IMP)hooked_genMenuItem, (IMP *)&orig_genMenuItem);
        MSHookMessageEx(genCls, @selector(list:didSelectItemAtIndexPath:), (IMP)hooked_genDidSelect, (IMP *)&orig_genDidSelect);
        MSHookMessageEx(genCls, @selector(list:didFocusItemAtIndexPath:), (IMP)hooked_genDidFocus, (IMP *)&orig_genDidFocus);
        MSHookMessageEx(genCls, @selector(_toggleUsageOptInSelected), (IMP)hooked_genToggleUsage, (IMP *)&orig_genToggleUsage);
    }

    [pool drain];
}
