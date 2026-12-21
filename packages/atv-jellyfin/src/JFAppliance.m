#import "JFAppliance.h"
#import "JFControllers.h"
#import "JFMediaAsset.h"
#import "JFRuntime.h"

static NSString *const kJFBundleDir = @"/Applications/AppleTV.app/Appliances/Jellyfin.frappliance";

@interface JFTopShelfController : NSObject
- (id)topShelfView;
- (void)refresh;
- (void)selectCategoryWithIdentifier:(id)identifier;
@end

@implementation JFTopShelfController

- (id)topShelfView {
    id view = [[[BRCLS(BRTopShelfView) alloc] init] autorelease];
    [view setState:0];
    NSString *imgPath = [kJFBundleDir stringByAppendingPathComponent:@"TopShelf.png"];
    if ([view respondsToSelector:@selector(productImage)]) {
        id prodImg = [view productImage];
        if (prodImg && [prodImg respondsToSelector:@selector(setImage:)]) {
            id imgCls = BRCLS(BRImage);
            if (!imgCls) imgCls = BRCLS(ATVImage);
            id img = imgCls ? [imgCls imageWithPath:imgPath] : nil;
            if (img) [prodImg performSelector:@selector(setImage:) withObject:img];
        }
    }
    return view;
}

- (void)refresh {}
- (void)selectCategoryWithIdentifier:(id)identifier { (void)identifier; }

@end

@interface JFApplianceImpl : NSObject
@end

@implementation JFApplianceImpl

- (id)initWithApplianceInfo:(id)info {
    self = JFCallSuper1(self, _cmd, info);
    if (self) {
        JFTopShelfController *ts = [[[JFTopShelfController alloc] init] autorelease];
        id homeCat = [BRCLS(BRApplianceCategory) categoryWithName:@"Jellyfin"
                                                       identifier:@"jellyfin-home"
                                                   preferredOrder:0.0f];
        NSMutableDictionary *st = JFState(self);
        [st setObject:ts forKey:@"topShelf"];
        if (homeCat) [st setObject:[NSArray arrayWithObject:homeCat] forKey:@"categories"];
    }
    return self;
}

- (NSArray *)applianceCategories {
    return [JFState(self) objectForKey:@"categories"];
}

- (id)topShelfController {
    return nil;
}

- (id)applianceController {
    return JFCreateHomeController();
}

- (id)controllerForIdentifier:(id)identifier args:(id)args {
    (void)identifier;
    (void)args;
    return JFCreateHomeController();
}

@end

void JFRegisterApplianceClasses(void) {
    JFRegisterControllerClasses();
    JFRegisterMediaAssetClass();
    JFRegisterSubclass("JFAppliance", "BRBaseAppliance", [JFApplianceImpl class]);
}

id JFCreateApplianceWithInfo(id info) {
    JFRegisterApplianceClasses();
    Class cls = objc_getClass("JFAppliance");
    if (!cls) return nil;
    return [[cls alloc] initWithApplianceInfo:info];
}
