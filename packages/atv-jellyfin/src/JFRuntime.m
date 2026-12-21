#import "JFRuntime.h"

static char kJFStateAssocKey;

NSMutableDictionary *JFState(id obj) {
    if (!obj) return nil;
    NSMutableDictionary *d = objc_getAssociatedObject(obj, &kJFStateAssocKey);
    if (!d) {
        d = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(obj, &kJFStateAssocKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return d;
}

Class JFRegisterSubclass(const char *newName, const char *superName, Class implClass) {
    Class existing = objc_getClass(newName);
    if (existing) return existing;

    Class superCls = objc_getClass(superName);
    if (!superCls || !implClass) return Nil;

    Class newCls = objc_allocateClassPair(superCls, newName, 0);
    if (!newCls) return Nil;

    unsigned int count = 0;
    Method *methods = class_copyMethodList(implClass, &count);
    for (unsigned int i = 0; i < count; i++) {
        SEL sel = method_getName(methods[i]);
        IMP imp = method_getImplementation(methods[i]);
        const char *types = method_getTypeEncoding(methods[i]);
        class_addMethod(newCls, sel, imp, types);
    }
    if (methods) free(methods);

    objc_registerClassPair(newCls);
    return newCls;
}

id JFCallSuper0(id self, SEL _cmd) {
    struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
    return ((id (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
}

id JFCallSuper1(id self, SEL _cmd, id arg1) {
    struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
    return ((id (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&sup, _cmd, arg1);
}

void JFCallSuperVoid0(id self, SEL _cmd) {
    struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
}

NSString *JFStr(NSDictionary *d, NSString *key) {
    if (![d isKindOfClass:[NSDictionary class]] || !key) return nil;
    id v = [d objectForKey:key];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
}

NSNumber *JFNum(NSDictionary *d, NSString *key) {
    if (![d isKindOfClass:[NSDictionary class]] || !key) return nil;
    id v = [d objectForKey:key];
    return [v isKindOfClass:[NSNumber class]] ? (NSNumber *)v : nil;
}

NSArray *JFArr(NSDictionary *d, NSString *key) {
    if (![d isKindOfClass:[NSDictionary class]] || !key) return nil;
    id v = [d objectForKey:key];
    return [v isKindOfClass:[NSArray class]] ? (NSArray *)v : nil;
}

NSDictionary *JFDict(NSDictionary *d, NSString *key) {
    if (![d isKindOfClass:[NSDictionary class]] || !key) return nil;
    id v = [d objectForKey:key];
    return [v isKindOfClass:[NSDictionary class]] ? (NSDictionary *)v : nil;
}
