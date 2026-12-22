/*
 * ATVRemoteBridge.m
 *
 * MobileSubstrate dylib loaded into AppleTV.app:
 *  1. Advertises _companion-link._tcp. via native NSNetService (mDNSResponder)
 *     so iOS Control Center Apple TV Remote discovers this Apple TV.
 *  2. Listens on /var/run/atv-remote.sock for JSON commands from atv-remote
 *     daemon and injects native BREvent remote actions, 4-digit PIN overlay,
 *     and Remote Text Input (iPhone keyboard typing into BRTextEntryControl).
 *  3. Hooks BRTextEntryControl activate/deactivate to notify atv-remote on
 *     /var/run/atv-remote-events.sock so the iPhone keyboard pops up automatically.
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>
#import <sys/socket.h>
#import <sys/un.h>
#import <sys/stat.h>
#import <unistd.h>
#import <string.h>

#define REMOTE_SOCK_PATH   "/var/run/atv-remote.sock"
#define EVENTS_SOCK_PATH   "/var/run/atv-remote-events.sock"
#define REMOTE_TCP_PORT    49152

static id gNetService = nil;
static id gPinAlert = nil;
static id gNetDelegate = nil;
static id gActiveTextEntry = nil;

static void rlog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[ATVRemoteBridge] %@", msg);
    [msg release];
}

// --- Outbound Event IPC to atv-remote daemon ---

static void sendDaemonEvent(NSDictionary *dict) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!json) return;
    NSMutableData *payload = [NSMutableData dataWithData:json];
    [payload appendBytes:"\n" length:1];
    [payload retain];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        int fd = socket(AF_UNIX, SOCK_STREAM, 0);
        if (fd >= 0) {
            struct sockaddr_un addr;
            memset(&addr, 0, sizeof(addr));
            addr.sun_family = AF_UNIX;
            strncpy(addr.sun_path, EVENTS_SOCK_PATH, sizeof(addr.sun_path) - 1);
            if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
                write(fd, [payload bytes], [payload length]);
            }
            close(fd);
        }
        [payload release];
    });
}

// --- BRTextEntryControl Hooks for iPhone Keyboard (RTI) ---

static void (*orig_BRTextEntry_controlWasActivated)(id, SEL);
static void (*orig_BRTextEntry_controlWasDeactivated)(id, SEL);

static void hook_BRTextEntry_controlWasActivated(id self, SEL _cmd) {
    if (orig_BRTextEntry_controlWasActivated) {
        orig_BRTextEntry_controlWasActivated(self, _cmd);
    }
    gActiveTextEntry = self;

    NSString *curText = @"";
    BOOL isSecure = NO;
    id tf = [self respondsToSelector:sel_registerName("textField")]
        ? ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("textField"))
        : nil;
    if (tf) {
        if ([tf respondsToSelector:sel_registerName("stringValue")]) {
            NSString *s = ((id (*)(id, SEL))objc_msgSend)(tf, sel_registerName("stringValue"));
            if ([s isKindOfClass:[NSString class]]) curText = s;
        }
        if ([tf respondsToSelector:sel_registerName("useSecureText")]) {
            isSecure = ((BOOL (*)(id, SEL))objc_msgSend)(tf, sel_registerName("useSecureText"));
        }
    }

    rlog(@"TextEntry activated (secure=%d, len=%lu)", (int)isSecure, (unsigned long)[curText length]);
    sendDaemonEvent([NSDictionary dictionaryWithObjectsAndKeys:
        @"text_start", @"event",
        curText, @"text",
        [NSNumber numberWithBool:isSecure], @"secure",
        nil]);
}

static void hook_BRTextEntry_controlWasDeactivated(id self, SEL _cmd) {
    if (gActiveTextEntry == self) {
        gActiveTextEntry = nil;
        rlog(@"TextEntry deactivated");
        sendDaemonEvent([NSDictionary dictionaryWithObject:@"text_stop" forKey:@"event"]);
    }
    if (orig_BRTextEntry_controlWasDeactivated) {
        orig_BRTextEntry_controlWasDeactivated(self, _cmd);
    }
}

static void installTextEntryHooks(void) {
    Class cls = objc_getClass("BRTextEntryControl");
    if (!cls) {
        rlog(@"BRTextEntryControl class not found");
        return;
    }
    MSHookMessageEx(cls, sel_registerName("controlWasActivated"),
                    (IMP)hook_BRTextEntry_controlWasActivated,
                    (IMP *)&orig_BRTextEntry_controlWasActivated);
    MSHookMessageEx(cls, sel_registerName("controlWasDeactivated"),
                    (IMP)hook_BRTextEntry_controlWasDeactivated,
                    (IMP *)&orig_BRTextEntry_controlWasDeactivated);
    rlog(@"Installed BRTextEntryControl RTI hooks");
}

static void applyTextChangeOnMain(NSString *newText) {
    if (!gActiveTextEntry) return;
    id tf = ((id (*)(id, SEL))objc_msgSend)(gActiveTextEntry, sel_registerName("textField"));
    if (!tf) return;

    ((void (*)(id, SEL, id))objc_msgSend)(tf, sel_registerName("setString:"), newText);
    id del = ((id (*)(id, SEL))objc_msgSend)(gActiveTextEntry, sel_registerName("textFieldDelegate"));
    if (del && [del respondsToSelector:sel_registerName("textDidChange:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(del, sel_registerName("textDidChange:"), tf);
    }
}

static void handleTextInsertOnMain(NSString *text) {
    if (!gActiveTextEntry || !text) return;
    id tf = ((id (*)(id, SEL))objc_msgSend)(gActiveTextEntry, sel_registerName("textField"));
    if (!tf) return;
    NSString *cur = ((id (*)(id, SEL))objc_msgSend)(tf, sel_registerName("stringValue"));
    if (![cur isKindOfClass:[NSString class]]) cur = @"";
    applyTextChangeOnMain([cur stringByAppendingString:text]);
}

static void handleTextDeleteOnMain(int count) {
    if (!gActiveTextEntry || count <= 0) return;
    id tf = ((id (*)(id, SEL))objc_msgSend)(gActiveTextEntry, sel_registerName("textField"));
    if (!tf) return;
    NSString *cur = ((id (*)(id, SEL))objc_msgSend)(tf, sel_registerName("stringValue"));
    if (![cur isKindOfClass:[NSString class]] || [cur length] == 0) return;
    NSUInteger del = (NSUInteger)count;
    if (del >= [cur length]) {
        applyTextChangeOnMain(@"");
    } else {
        applyTextChangeOnMain([cur substringToIndex:([cur length] - del)]);
    }
}

static void handleTextSubmitOnMain(void) {
    if (!gActiveTextEntry) return;
    if ([gActiveTextEntry respondsToSelector:sel_registerName("completeTextEntry")]) {
        ((void (*)(id, SEL))objc_msgSend)(gActiveTextEntry, sel_registerName("completeTextEntry"));
    }
}

// --- Bonjour Service Advertising ---

@interface ATVRemoteNetDelegate : NSObject <NSNetServiceDelegate>
@end

@implementation ATVRemoteNetDelegate
- (void)netServiceDidPublish:(NSNetService *)sender {
    rlog(@"Published Bonjour service: %@.%@ on port %ld", [sender name], [sender type], (long)[sender port]);
}
- (void)netService:(NSNetService *)sender didNotPublish:(NSDictionary *)errorDict {
    rlog(@"Failed to publish Bonjour service: %@ (retrying in 5s)", errorDict);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gNetService == sender) {
            ((void (*)(id, SEL))objc_msgSend)(gNetService, sel_registerName("publish"));
        }
    });
}
@end

static NSString *formatMACFromHex(NSString *hex) {
    if (!hex || [hex length] < 12) return @"AA:BB:CC:DD:EE:FF";
    NSMutableArray *parts = [NSMutableArray arrayWithCapacity:6];
    for (int i = 0; i < 12; i += 2) {
        [parts addObject:[[hex substringWithRange:NSMakeRange(i, 2)] uppercaseString]];
    }
    return [parts componentsJoinedByString:@":"];
}

static void startBonjourAdvertisement(void) {
    NSString *deviceName = @"Apple TV";
    NSString *macHex = @"aabbccddeeff";
    NSString *serverID = @"5D797FD33538";

    NSData *idData = [NSData dataWithContentsOfFile:@"/etc/atv-remote/identity.json"];
    if (idData) {
        NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:idData options:0 error:nil];
        if ([dict isKindOfClass:[NSDictionary class]]) {
            NSString *n = [dict objectForKey:@"device_name"];
            if ([n isKindOfClass:[NSString class]] && [n length] > 0) deviceName = n;
            NSString *m = [dict objectForKey:@"mac"];
            if ([m isKindOfClass:[NSString class]] && [m length] >= 12) macHex = m;
            NSString *sid = [dict objectForKey:@"server_id"];
            if ([sid isKindOfClass:[NSString class]] && [sid length] >= 12) {
                serverID = [[sid stringByReplacingOccurrencesOfString:@"-" withString:@""] lowercaseString];
            }
        }
    }

    NSString *tag12 = ([serverID length] >= 12) ? [serverID substringToIndex:12] : @"a1b2c3d4e5f6";
    NSString *rpBA = formatMACFromHex(macHex);

    NSDictionary *txt = [NSDictionary dictionaryWithObjectsAndKeys:
        [@"0x36782" dataUsingEncoding:NSUTF8StringEncoding], @"rpFl",
        [@"AppleTV6,2" dataUsingEncoding:NSUTF8StringEncoding], @"rpMd",
        [@"300.66" dataUsingEncoding:NSUTF8StringEncoding], @"rpVr",
        [@"0" dataUsingEncoding:NSUTF8StringEncoding], @"rpMac",
        [rpBA dataUsingEncoding:NSUTF8StringEncoding], @"rpBA",
        [tag12 dataUsingEncoding:NSUTF8StringEncoding], @"rpHA",
        [tag12 dataUsingEncoding:NSUTF8StringEncoding], @"rpHN",
        [tag12 dataUsingEncoding:NSUTF8StringEncoding], @"rpAD",
        [tag12 dataUsingEncoding:NSUTF8StringEncoding], @"rpHI",
        nil];

    Class netSvcCls = objc_getClass("NSNetService");
    if (!netSvcCls) {
        rlog(@"NSNetService class not found!");
        return;
    }

    NSData *txtData = ((id (*)(id, SEL, id))objc_msgSend)(
        netSvcCls, sel_registerName("dataFromTXTRecordDictionary:"), txt);

    gNetDelegate = [[ATVRemoteNetDelegate alloc] init];
    gNetService = [((id (*)(id, SEL, id, id, id, int))objc_msgSend)(
        [netSvcCls alloc],
        sel_registerName("initWithDomain:type:name:port:"),
        @"local.",
        @"_companion-link._tcp.",
        deviceName,
        REMOTE_TCP_PORT) retain];
    ((void (*)(id, SEL, id))objc_msgSend)(gNetService, sel_registerName("setDelegate:"), gNetDelegate);
    ((void (*)(id, SEL, id))objc_msgSend)(gNetService, sel_registerName("setTXTRecordData:"), txtData);
    ((void (*)(id, SEL, id, id))objc_msgSend)(
        gNetService,
        sel_registerName("scheduleInRunLoop:forMode:"),
        [NSRunLoop mainRunLoop],
        NSRunLoopCommonModes);
    ((void (*)(id, SEL))objc_msgSend)(gNetService, sel_registerName("publish"));
}

// --- BREvent & PIN Overlay Dispatch ---

static void dispatchKeyOnMain(int action, int value) {
    Class brEventCls = objc_getClass("BREvent");
    Class brAppCls = objc_getClass("BRApplication");
    if (!brEventCls || !brAppCls) return;

    id ev = nil;
    SEL sel6 = sel_registerName("eventWithAction:value:atTime:originator:eventDictionary:allowRetrigger:");
    SEL sel5 = sel_registerName("eventWithAction:value:atTime:originator:eventDictionary:");
    SEL sel2 = sel_registerName("eventWithAction:value:");

    if ([brEventCls respondsToSelector:sel6]) {
        ev = ((id (*)(id, SEL, int, int, double, unsigned int, id, BOOL))objc_msgSend)(
            brEventCls, sel6, action, value, 0.0, 0, nil, NO);
    } else if ([brEventCls respondsToSelector:sel5]) {
        ev = ((id (*)(id, SEL, int, int, double, unsigned int, id))objc_msgSend)(
            brEventCls, sel5, action, value, 0.0, 0, nil);
    }
    if (!ev && [brEventCls respondsToSelector:sel2]) {
        ev = ((id (*)(id, SEL, int, int))objc_msgSend)(brEventCls, sel2, action, value);
    }
    if (!ev) return;

    id app = ((id (*)(id, SEL))objc_msgSend)(brAppCls, sel_registerName("sharedApplication"));
    if (app && [app respondsToSelector:sel_registerName("postEvent:")]) {
        ((void (*)(id, SEL, id))objc_msgSend)(app, sel_registerName("postEvent:"), ev);
    }
}

static void showPinOnMain(NSString *pin) {
    Class stackMgrCls = objc_getClass("BRApplicationStackManager");
    Class alertCls = objc_getClass("BRAlertController");
    if (!stackMgrCls || !alertCls) return;

    id mgr = ((id (*)(id, SEL))objc_msgSend)(stackMgrCls, sel_registerName("singleton"));
    id stack = mgr ? ((id (*)(id, SEL))objc_msgSend)(mgr, sel_registerName("stack")) : nil;
    if (!stack) return;

    if (gPinAlert) {
        id top = ((id (*)(id, SEL))objc_msgSend)(stack, sel_registerName("peekController"));
        if (top == gPinAlert) {
            ((void (*)(id, SEL))objc_msgSend)(stack, sel_registerName("popController"));
        }
        [gPinAlert release];
        gPinAlert = nil;
    }

    NSMutableString *spaced = [NSMutableString string];
    for (NSUInteger i = 0; i < [pin length]; i++) {
        if (i > 0) [spaced appendString:@"   "];
        [spaced appendFormat:@"%C", [pin characterAtIndex:i]];
    }

    id alert = ((id (*)(id, SEL, int, id, id, id))objc_msgSend)(
        alertCls,
        sel_registerName("alertOfType:titled:primaryText:secondaryText:"),
        0,
        @"Apple TV Remote Pairing",
        @"Enter this code on your iPhone:",
        spaced);

    if (alert) {
        gPinAlert = [alert retain];
        ((void (*)(id, SEL, id))objc_msgSend)(stack, sel_registerName("pushController:"), alert);
        rlog(@"Displayed pairing PIN overlay");
    }
}

static void hidePinOnMain(void) {
    if (!gPinAlert) return;
    Class stackMgrCls = objc_getClass("BRApplicationStackManager");
    if (stackMgrCls) {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(stackMgrCls, sel_registerName("singleton"));
        id stack = mgr ? ((id (*)(id, SEL))objc_msgSend)(mgr, sel_registerName("stack")) : nil;
        if (stack) {
            id top = ((id (*)(id, SEL))objc_msgSend)(stack, sel_registerName("peekController"));
            if (top == gPinAlert) {
                ((void (*)(id, SEL))objc_msgSend)(stack, sel_registerName("popController"));
            }
        }
    }
    [gPinAlert release];
    gPinAlert = nil;
    rlog(@"Dismissed pairing PIN overlay");
}

static void handleCommandLine(NSData *lineData) {
    if (!lineData || [lineData length] == 0) return;
    NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:lineData options:0 error:nil];
    if (![dict isKindOfClass:[NSDictionary class]]) return;

    NSString *cmd = [dict objectForKey:@"cmd"];
    if ([cmd isEqualToString:@"key"]) {
        int action = [[dict objectForKey:@"action"] intValue];
        int value = [[dict objectForKey:@"value"] intValue];
        dispatch_async(dispatch_get_main_queue(), ^{
            dispatchKeyOnMain(action, value);
        });
    } else if ([cmd isEqualToString:@"show_pin"]) {
        NSString *pin = [[dict objectForKey:@"pin"] copy];
        if (pin) {
            dispatch_async(dispatch_get_main_queue(), ^{
                showPinOnMain(pin);
                [pin release];
            });
        }
    } else if ([cmd isEqualToString:@"hide_pin"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            hidePinOnMain();
        });
    } else if ([cmd isEqualToString:@"text_insert"]) {
        NSString *txt = [[dict objectForKey:@"text"] copy];
        if (txt) {
            dispatch_async(dispatch_get_main_queue(), ^{
                handleTextInsertOnMain(txt);
                [txt release];
            });
        }
    } else if ([cmd isEqualToString:@"text_delete"]) {
        int count = [[dict objectForKey:@"count"] intValue];
        dispatch_async(dispatch_get_main_queue(), ^{
            handleTextDeleteOnMain(count);
        });
    } else if ([cmd isEqualToString:@"text_set"]) {
        NSString *txt = [[dict objectForKey:@"text"] copy];
        if (txt) {
            dispatch_async(dispatch_get_main_queue(), ^{
                applyTextChangeOnMain(txt);
                [txt release];
            });
        }
    } else if ([cmd isEqualToString:@"text_submit"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            handleTextSubmitOnMain();
        });
    }
}

static void socketServerLoop(void) {
    unlink(REMOTE_SOCK_PATH);

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        rlog(@"Failed to create UNIX socket");
        return;
    }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, REMOTE_SOCK_PATH, sizeof(addr.sun_path) - 1);

    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        rlog(@"Failed to bind UNIX socket %s", REMOTE_SOCK_PATH);
        close(fd);
        return;
    }
    chmod(REMOTE_SOCK_PATH, 0666);

    if (listen(fd, 8) < 0) {
        rlog(@"Failed to listen on UNIX socket");
        close(fd);
        return;
    }
    rlog(@"Listening on %s", REMOTE_SOCK_PATH);

    for (;;) {
        int cfd = accept(fd, NULL, NULL);
        if (cfd < 0) {
            usleep(100000);
            continue;
        }
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSMutableData *buf = [NSMutableData data];
        char tmp[1024];
        ssize_t n;
        while ((n = read(cfd, tmp, sizeof(tmp))) > 0) {
            [buf appendBytes:tmp length:(NSUInteger)n];
            int foundNL = 0;
            for (ssize_t i = 0; i < n; i++) {
                if (tmp[i] == '\n') { foundNL = 1; break; }
            }
            if (foundNL) break;
        }
        close(cfd);

        if ([buf length] > 0) {
            handleCommandLine(buf);
        }
        [pool drain];
    }
}

__attribute__((constructor))
static void ATVRemoteBridgeInit(void) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    if (![bid isEqualToString:@"com.apple.lowtide"] && ![bid isEqualToString:@"com.apple.frontrow"]) {
        [pool drain];
        return;
    }

    rlog(@"Loaded into %@", bid);
    installTextEntryHooks();

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        startBonjourAdvertisement();
    });

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        socketServerLoop();
    });

    [pool drain];
}
