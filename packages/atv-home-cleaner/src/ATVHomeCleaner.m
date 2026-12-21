#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>

static void (*orig_setInternetMerchants)(id, SEL, NSArray *) = NULL;
static void (*orig_setAppliances)(id, SEL, NSArray *) = NULL;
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

static NSArray *hooked_arrangedAppliances(id self, SEL _cmd) {
    return filterAppliances(orig_arrangedAppliances(self, _cmd));
}

#pragma mark - Settings Cleanup (Remove iTunes Store & Computers, Promote Wi-Fi)

static NSString *const kCustomWiFiCategoryID = @"com.custom.settings.wifi";

static NSArray *hooked_settingsLoadCategories(id self, SEL _cmd) {
    NSArray *cats = orig_settingsLoadCategories(self, _cmd);
    if (!cats) return nil;
    NSMutableArray *kept = [NSMutableArray array];

    // Add top-level Wi-Fi shortcut first on the Settings main page
    Class catCls = objc_getClass("BRApplianceCategory");
    if (catCls && [catCls respondsToSelector:@selector(categoryWithName:identifier:preferredOrder:)]) {
        id wifiCat = ((id (*)(id, SEL, id, id, float))objc_msgSend)(
            catCls,
            @selector(categoryWithName:identifier:preferredOrder:),
            @"Wi-Fi",
            kCustomWiFiCategoryID,
            -1.0f);
        if (wifiCat) {
            [kept addObject:wifiCat];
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
    if ([identifier isKindOfClass:[NSString class]] &&
        [(NSString *)identifier isEqualToString:kCustomWiFiCategoryID]) {
        Class netCls = objc_getClass("SettingsNetworkViewController");
        if (netCls) {
            return [[[netCls alloc] init] autorelease];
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
        MSHookMessageEx(mainMenuCls, @selector(setInternetMerchants:), (IMP)hooked_setInternetMerchants, (IMP *)&orig_setInternetMerchants);
        MSHookMessageEx(mainMenuCls, @selector(setAppliances:), (IMP)hooked_setAppliances, (IMP *)&orig_setAppliances);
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
