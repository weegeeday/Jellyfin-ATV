#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>

static void (*orig_startManualUpdateCheck)(id, SEL, BOOL) = NULL;
static void (*orig_startAutomaticUpdateCheck)(id, SEL) = NULL;
static void (*orig_startDownloadAndApply)(id, SEL) = NULL;
static void (*orig_showDownloadDialog)(id, SEL, BOOL) = NULL;
static void (*orig_swUpdateSelected)(id, SEL) = NULL;
static void (*orig_swUpdateBool)(id, SEL, BOOL) = NULL;
static void (*orig_retailSwUpdateSelected)(id, SEL) = NULL;
static id (*orig_menuItemForRow)(id, SEL, id, id) = NULL;

static void noop_void(id self, SEL _cmd) {
    NSLog(@"[ATVOtaBlock] Blocked %@::%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd));
}

static void noop_void_bool(id self, SEL _cmd, BOOL arg) {
    (void)arg;
    NSLog(@"[ATVOtaBlock] Blocked %@::%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd));
}

static void noop_void_bool3(id self, SEL _cmd, BOOL a, BOOL b, BOOL c) {
    (void)a; (void)b; (void)c;
    NSLog(@"[ATVOtaBlock] Blocked %@::%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd));
}

static void noop_void_obj(id self, SEL _cmd, id arg) {
    (void)arg;
    NSLog(@"[ATVOtaBlock] Blocked %@::%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd));
}

static BOOL ret_no_obj(id self, SEL _cmd, id arg) {
    (void)arg;
    NSLog(@"[ATVOtaBlock] Blocked %@::%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd));
    return NO;
}

static BOOL ret_no_cls(id self, SEL _cmd) {
    NSLog(@"[ATVOtaBlock] Blocked +%@::%@", NSStringFromClass(self), NSStringFromSelector(_cmd));
    return NO;
}

static id hooked_menuItemForRow(id self, SEL _cmd, id list, id indexPath) {
    id item = orig_menuItemForRow(self, _cmd, list, indexPath);
    if (!item) return nil;

    NSString *label = nil;
    if ([item respondsToSelector:@selector(text)]) {
        id t = [item performSelector:@selector(text)];
        if ([t isKindOfClass:[NSString class]]) {
            label = (NSString *)t;
        } else if ([t respondsToSelector:@selector(string)]) {
            label = [t performSelector:@selector(string)];
        }
    }

    if (label && [label rangeOfString:@"Update Software" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        if ([item respondsToSelector:@selector(setText:withAttributes:)]) {
            NSMethodSignature *sig = [item methodSignatureForSelector:@selector(setText:withAttributes:)];
            if (sig) {
                NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                NSString *newText = @"Software Updates (Blocked)";
                id nilAttr = nil;
                [inv setSelector:@selector(setText:withAttributes:)];
                [inv setTarget:item];
                [inv setArgument:&newText atIndex:2];
                [inv setArgument:&nilAttr atIndex:3];
                [inv invoke];
            }
        }
        if ([item respondsToSelector:@selector(setDimmed:)]) {
            NSMethodSignature *sig = [item methodSignatureForSelector:@selector(setDimmed:)];
            if (sig) {
                NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                BOOL yesVal = YES;
                [inv setSelector:@selector(setDimmed:)];
                [inv setTarget:item];
                [inv setArgument:&yesVal atIndex:2];
                [inv invoke];
            }
        }
    }
    return item;
}

__attribute__((constructor))
static void ATVOtaBlockInit(void) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSLog(@"[ATVOtaBlock] Initializing OTA software update blocker");

        Class directorCls = objc_getClass("ATVSWUpdateDirector");
        if (directorCls) {
            MSHookMessageEx(directorCls, @selector(startManualUpdateCheck:), (IMP)noop_void_bool, (IMP *)&orig_startManualUpdateCheck);
            MSHookMessageEx(directorCls, @selector(startAutomaticUpdateCheck), (IMP)noop_void, (IMP *)&orig_startAutomaticUpdateCheck);
            MSHookMessageEx(directorCls, @selector(startBackgroundUpdateCheck), (IMP)noop_void, NULL);
            MSHookMessageEx(directorCls, @selector(startUpdateCheckForAutoApply), (IMP)noop_void, NULL);
            MSHookMessageEx(directorCls, @selector(startDownloadAndApply), (IMP)noop_void, (IMP *)&orig_startDownloadAndApply);
            MSHookMessageEx(directorCls, @selector(_showDownloadAndApplyConfirmationDialog:), (IMP)noop_void_bool, (IMP *)&orig_showDownloadDialog);
            SEL autoApplyDlgSel = sel_registerName("_showApplyConfirmationDialogAutoTriggered:redownloading:forLargeUpdate:");
            if (class_getInstanceMethod(directorCls, autoApplyDlgSel)) {
                MSHookMessageEx(directorCls, autoApplyDlgSel, (IMP)noop_void_bool3, NULL);
            }
        }

        // ATV3 (iOS 8.4.4) update state-machine engine
        Class engineCls = objc_getClass("ATVSWUpdateEngine");
        if (engineCls) {
            const char *voidSels[] = {
                "_performCheck",
                "_recheckForNewerUpdate",
                "_downloadAsset",
                "_downloadBrain",
                "_verifyAndUnarchiveUpdate",
                "_prepareAndApplyUpdate",
                "_prepareAndApplyUpdateThreaded",
                NULL
            };
            for (int i = 0; voidSels[i]; i++) {
                SEL s = sel_registerName(voidSels[i]);
                if (class_getInstanceMethod(engineCls, s)) {
                    MSHookMessageEx(engineCls, s, (IMP)noop_void, NULL);
                }
            }
            SEL detSel = sel_registerName("_determineAssetToApplyAsync:");
            if (class_getInstanceMethod(engineCls, detSel)) {
                MSHookMessageEx(engineCls, detSel, (IMP)noop_void_obj, NULL);
            }
            SEL goodSel = sel_registerName("_goodTimeToDownloadUpdate");
            if (class_getInstanceMethod(engineCls, goodSel)) {
                MSHookMessageEx(engineCls, goodSel, (IMP)ret_no_cls, NULL);
            }
        }

        Class taskCls = objc_getClass("ATVSWUpdateCheckTask");
        if (taskCls) {
            MSHookMessageEx(taskCls, @selector(perform:), (IMP)ret_no_obj, NULL);
            Class taskMeta = object_getClass((id)taskCls);
            if (taskMeta) {
                MSHookMessageEx(taskMeta, @selector(_shouldPerformCheck), (IMP)ret_no_cls, NULL);
                MSHookMessageEx(taskMeta, @selector(scheduleNormalCheckTask), (IMP)noop_void, NULL);
                MSHookMessageEx(taskMeta, @selector(scheduleCheckAgainSoonTask), (IMP)noop_void, NULL);
            }
        }

        Class settingsCls = objc_getClass("SettingsGeneralViewController");
        if (settingsCls) {
            MSHookMessageEx(settingsCls, @selector(_softwareUpdateSettingSelected), (IMP)noop_void, (IMP *)&orig_swUpdateSelected);
            MSHookMessageEx(settingsCls, @selector(_softwareUpdate:), (IMP)noop_void_bool, (IMP *)&orig_swUpdateBool);
            MSHookMessageEx(settingsCls, @selector(_retailSoftwareUpdateSettingSelected), (IMP)noop_void, (IMP *)&orig_retailSwUpdateSelected);
            MSHookMessageEx(settingsCls, @selector(list:menuItemForRowAtIndexPath:), (IMP)hooked_menuItemForRow, (IMP *)&orig_menuItemForRow);
        }
    [pool drain];
}
