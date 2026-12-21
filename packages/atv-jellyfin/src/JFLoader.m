#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>
#import "BackRowHeaders.h"
#import "JFAppliance.h"
#import "JFControllers.h"
#import "JFRuntime.h"

static void (*orig_loadAppliances)(id, SEL) = NULL;
static void (*orig_privLoadAppliances)(id, SEL) = NULL;
static id (*orig_imageForAppliance)(id, SEL, id) = NULL;
static id (*orig_iconForAppliance)(id, SEL, id) = NULL;
static id (*orig_menuIconForAppliance)(id, SEL, id) = NULL;
static id (*orig_arrangedAppliances)(id, SEL) = NULL;
static void (*orig_pushForAppOrMerch)(id, SEL, id) = NULL;
static void (*orig_pushForApp)(id, SEL, id) = NULL;

static NSString *const kJFBundlePath = @"/Applications/AppleTV.app/Appliances/Jellyfin.frappliance";
static id gJFAppliance = nil;

static id loadJFIconImage(void) {
    id imgCls = BRCLS(BRImage);
    if (!imgCls) imgCls = BRCLS(ATVImage);
    if (!imgCls) return nil;
    return [imgCls imageWithPath:[kJFBundlePath stringByAppendingPathComponent:@"AppIcon@720.png"]];
}

static id ensureJFAppliance(id mgr) {
    if (gJFAppliance) return gJFAppliance;

    id info = nil;
    Class infoCls = objc_getClass("BRApplianceInfo");
    if (infoCls && [infoCls respondsToSelector:@selector(infoForApplianceDescription:)]) {
        NSMutableDictionary *desc = [NSMutableDictionary dictionaryWithObjectsAndKeys:
            @"com.custom.atv.jellyfin", @"FRApplianceIdentifier",
            @"Jellyfin", @"FRApplianceName",
            [NSNumber numberWithFloat:0.0f], @"FRAppliancePreferedOrderValue",
            [NSNumber numberWithBool:YES], @"FRAppliancePrimaryAppliance",
            @"JFAppliance", @"NSPrincipalClass",
            nil];
        info = [infoCls performSelector:@selector(infoForApplianceDescription:) withObject:desc];
    }

    id app = JFCreateApplianceWithInfo(info);
    if (app) {
        gJFAppliance = app;
        if (mgr && [mgr respondsToSelector:@selector(applianceIdentifierToApplianceDictionary)]) {
            NSDictionary *dict = [mgr performSelector:@selector(applianceIdentifierToApplianceDictionary)];
            NSMutableDictionary *md = dict ? [NSMutableDictionary dictionaryWithDictionary:dict] : [NSMutableDictionary dictionary];
            [md setObject:app forKey:@"com.custom.atv.jellyfin"];
            if ([mgr respondsToSelector:@selector(setApplianceIdentifierToApplianceDictionary:)]) {
                [mgr performSelector:@selector(setApplianceIdentifierToApplianceDictionary:) withObject:md];
            }
        }
        if (mgr && [mgr respondsToSelector:@selector(appliances)]) {
            NSArray *existing = [mgr performSelector:@selector(appliances)];
            NSMutableArray *arr = existing ? [NSMutableArray arrayWithArray:existing] : [NSMutableArray array];
            if (![arr containsObject:app]) {
                [arr insertObject:app atIndex:0];
                if ([mgr respondsToSelector:@selector(setAppliances:)]) {
                    [mgr performSelector:@selector(setAppliances:) withObject:arr];
                }
            }
        }
    }
    return gJFAppliance;
}

static void hooked_loadAppliances(id self, SEL _cmd) {
    orig_loadAppliances(self, _cmd);
    ensureJFAppliance(self);
}

static void hooked_privLoadAppliances(id self, SEL _cmd) {
    orig_privLoadAppliances(self, _cmd);
    ensureJFAppliance(self);
}

static NSArray *hooked_arrangedAppliances(id self, SEL _cmd) {
    NSArray *orig = orig_arrangedAppliances(self, _cmd);
    id app = ensureJFAppliance(self);
    if (app && orig && ![orig containsObject:app]) {
        NSMutableArray *arr = [NSMutableArray arrayWithObject:app];
        [arr addObjectsFromArray:orig];
        return arr;
    }
    return orig;
}

static id hooked_imageForAppliance(id self, SEL _cmd, id appliance) {
    if (appliance && [appliance respondsToSelector:@selector(applianceInfo)]) {
        id info = [appliance performSelector:@selector(applianceInfo)];
        if (info && [info respondsToSelector:@selector(key)]) {
            NSString *key = [info performSelector:@selector(key)];
            if ([key isEqualToString:@"com.custom.atv.jellyfin"]) {
                id img = loadJFIconImage();
                if (img) return img;
            }
        }
    }
    return orig_imageForAppliance(self, _cmd, appliance);
}

static void hooked_pushForAppOrMerch(id self, SEL _cmd, id appOrMerch) {
    if (appOrMerch && [appOrMerch respondsToSelector:@selector(applianceInfo)]) {
        id info = [appOrMerch performSelector:@selector(applianceInfo)];
        if (info && [info respondsToSelector:@selector(key)]) {
            NSString *key = [info performSelector:@selector(key)];
            if ([key isEqualToString:@"com.custom.atv.jellyfin"]) {
                id vc = JFCreateHomeController();
                id stack = [self performSelector:@selector(stack)];
                if (vc && stack) {
                    [stack performSelector:@selector(pushController:) withObject:vc];
                    return;
                }
            }
        }
    }
    orig_pushForAppOrMerch(self, _cmd, appOrMerch);
}

static id hooked_iconForAppliance(id self, SEL _cmd, id appliance) {
    if (appliance && [appliance respondsToSelector:@selector(applianceInfo)]) {
        id info = [appliance performSelector:@selector(applianceInfo)];
        if (info && [info respondsToSelector:@selector(key)]) {
            NSString *key = [info performSelector:@selector(key)];
            if ([key isEqualToString:@"com.custom.atv.jellyfin"]) {
                id img = loadJFIconImage();
                if (img) return img;
            }
        }
    }
    return orig_iconForAppliance ? orig_iconForAppliance(self, _cmd, appliance) : nil;
}

static id hooked_menuIconForAppliance(id self, SEL _cmd, id appliance) {
    if (appliance && [appliance respondsToSelector:@selector(applianceInfo)]) {
        id info = [appliance performSelector:@selector(applianceInfo)];
        if (info && [info respondsToSelector:@selector(key)]) {
            NSString *key = [info performSelector:@selector(key)];
            if ([key isEqualToString:@"com.custom.atv.jellyfin"]) {
                id img = loadJFIconImage();
                if (img) return img;
            }
        }
    }
    return orig_menuIconForAppliance ? orig_menuIconForAppliance(self, _cmd, appliance) : nil;
}

static void hooked_pushForApp(id self, SEL _cmd, id appOrMerch) {
    if (appOrMerch && [appOrMerch respondsToSelector:@selector(applianceInfo)]) {
        id info = [appOrMerch performSelector:@selector(applianceInfo)];
        if (info && [info respondsToSelector:@selector(key)]) {
            NSString *key = [info performSelector:@selector(key)];
            if ([key isEqualToString:@"com.custom.atv.jellyfin"]) {
                id vc = JFCreateHomeController();
                id stack = [self performSelector:@selector(stack)];
                if (vc && stack) {
                    [stack performSelector:@selector(pushController:) withObject:vc];
                    return;
                }
            }
        }
    }
    if (orig_pushForApp) orig_pushForApp(self, _cmd, appOrMerch);
}

__attribute__((constructor))
static void ATVJellyfinLoaderInit(void) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    Class mgrCls = objc_getClass("BRApplianceManager");
    if (mgrCls) {
        MSHookMessageEx(mgrCls, @selector(loadAppliances), (IMP)hooked_loadAppliances, (IMP *)&orig_loadAppliances);
        MSHookMessageEx(mgrCls, @selector(_loadAppliances), (IMP)hooked_privLoadAppliances, (IMP *)&orig_privLoadAppliances);
        MSHookMessageEx(mgrCls, @selector(arrangedAppliances), (IMP)hooked_arrangedAppliances, (IMP *)&orig_arrangedAppliances);
    }
    Class mmCls = objc_getClass("ATVMainMenuController");
    if (mmCls) {
        if (class_getInstanceMethod(mmCls, @selector(_imageForAppliance:))) {
            MSHookMessageEx(mmCls, @selector(_imageForAppliance:), (IMP)hooked_imageForAppliance, (IMP *)&orig_imageForAppliance);
        }
        if (class_getInstanceMethod(mmCls, @selector(_iconForAppliance:))) {
            MSHookMessageEx(mmCls, @selector(_iconForAppliance:), (IMP)hooked_iconForAppliance, (IMP *)&orig_iconForAppliance);
        }
        if (class_getInstanceMethod(mmCls, @selector(_pushControllerForApplianceOrMerchant:))) {
            MSHookMessageEx(mmCls, @selector(_pushControllerForApplianceOrMerchant:), (IMP)hooked_pushForAppOrMerch, (IMP *)&orig_pushForAppOrMerch);
        }
        if (class_getInstanceMethod(mmCls, @selector(_pushControllerForAppliance:))) {
            MSHookMessageEx(mmCls, @selector(_pushControllerForAppliance:), (IMP)hooked_pushForApp, (IMP *)&orig_pushForApp);
        }
    }
    Class iconMgrCls = objc_getClass("BRApplianceIconManager");
    if (iconMgrCls && class_getInstanceMethod(iconMgrCls, @selector(menuIconForAppliance:))) {
        MSHookMessageEx(iconMgrCls, @selector(menuIconForAppliance:), (IMP)hooked_menuIconForAppliance, (IMP *)&orig_menuIconForAppliance);
    }
    [pool drain];
}
