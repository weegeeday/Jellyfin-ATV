#ifndef JF_RUNTIME_H
#define JF_RUNTIME_H

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

#define BRCLS(name) ((id)objc_getClass(#name))

Class JFRegisterSubclass(const char *newName, const char *superName, Class implClass);
NSMutableDictionary *JFState(id obj);
id JFCallSuper0(id self, SEL _cmd);
id JFCallSuper1(id self, SEL _cmd, id arg1);
void JFCallSuperVoid0(id self, SEL _cmd);

// NSNull-safe JSON accessors
NSString *JFStr(NSDictionary *d, NSString *key);
NSNumber *JFNum(NSDictionary *d, NSString *key);
NSArray *JFArr(NSDictionary *d, NSString *key);
NSDictionary *JFDict(NSDictionary *d, NSString *key);

#endif
