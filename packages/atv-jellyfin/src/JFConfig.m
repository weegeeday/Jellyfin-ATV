#import "JFConfig.h"
#include <sys/sysctl.h>

static NSString *const kJFUserPrefsPath   = @"/var/mobile/Library/Preferences/com.custom.atv.jellyfin.plist";
static NSString *const kJFSystemPrefsPath = @"/etc/jellyfin-atv.plist";
static NSString *const kJFVPNStatusPath   = @"/var/run/atv-wg.status";
static NSString *const kJFVPNCmdPath      = @"/tmp/atv-wg.cmd";

@implementation JFConfig

@synthesize serverURL = _serverURL;
@synthesize accessToken = _accessToken;
@synthesize userId = _userId;
@synthesize userName = _userName;
@synthesize deviceId = _deviceId;

+ (JFConfig *)sharedConfig {
    static JFConfig *instance = nil;
    if (!instance) {
        instance = [[JFConfig alloc] init];
    }
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        [self load];
    }
    return self;
}

- (void)dealloc {
    [_serverURL release];
    [_accessToken release];
    [_userId release];
    [_userName release];
    [_deviceId release];
    [super dealloc];
}

- (void)load {
    NSDictionary *sysDict  = [NSDictionary dictionaryWithContentsOfFile:kJFSystemPrefsPath];
    NSDictionary *userDict = [NSDictionary dictionaryWithContentsOfFile:kJFUserPrefsPath];

    NSString *url = [userDict objectForKey:@"ServerURL"];
    if (!url || [url length] == 0) {
        url = [sysDict objectForKey:@"ServerURL"];
    }
    if (url) {
        while ([url hasSuffix:@"/"]) {
            url = [url substringToIndex:[url length] - 1];
        }
    }
    self.serverURL   = url ?: @"";
    self.accessToken = [userDict objectForKey:@"AccessToken"] ?: ([sysDict objectForKey:@"AccessToken"] ?: @"");
    self.userId      = [userDict objectForKey:@"UserId"] ?: ([sysDict objectForKey:@"UserId"] ?: @"");
    self.userName    = [userDict objectForKey:@"UserName"] ?: ([sysDict objectForKey:@"UserName"] ?: @"");
    self.deviceId    = [userDict objectForKey:@"DeviceId"];
    if (!self.deviceId || [self.deviceId length] == 0) {
        CFUUIDRef uuid = CFUUIDCreate(NULL);
        NSString *uuidStr = [(NSString *)CFUUIDCreateString(NULL, uuid) autorelease];
        CFRelease(uuid);
        self.deviceId = [NSString stringWithFormat:@"atv-%@", uuidStr];
        [self save];
    }
}

- (void)save {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (self.serverURL)   [d setObject:self.serverURL forKey:@"ServerURL"];
    if (self.accessToken) [d setObject:self.accessToken forKey:@"AccessToken"];
    if (self.userId)      [d setObject:self.userId forKey:@"UserId"];
    if (self.userName)    [d setObject:self.userName forKey:@"UserName"];
    if (self.deviceId)    [d setObject:self.deviceId forKey:@"DeviceId"];
    [d writeToFile:kJFUserPrefsPath atomically:YES];
}

- (void)clearSession {
    self.accessToken = @"";
    self.userId = @"";
    self.userName = @"";
    [self save];
}

- (BOOL)isServerConfigured {
    return (self.serverURL && [self.serverURL length] > 0 && [self.serverURL rangeOfString:@"REPLACE_WITH_"].location == NSNotFound);
}

- (BOOL)isLoggedIn {
    return ([self isServerConfigured] && self.accessToken && [self.accessToken length] > 0 && self.userId && [self.userId length] > 0);
}

- (NSString *)deviceModelName {
    size_t size = 0;
    sysctlbyname("hw.machine", NULL, &size, NULL, 0);
    if (size == 0 || size > 64) return @"AppleTV";
    char buf[65];
    memset(buf, 0, sizeof(buf));
    sysctlbyname("hw.machine", buf, &size, NULL, 0);
    return [NSString stringWithUTF8String:buf];
}

- (BOOL)isATV3OrNewer {
    NSString *m = [self deviceModelName];
    return [m hasPrefix:@"AppleTV3"];
}

- (int)maxVideoWidth {
    return [self isATV3OrNewer] ? 1920 : 1280;
}

- (int)maxVideoHeight {
    return [self isATV3OrNewer] ? 1080 : 720;
}

- (int)maxVideoBitrate {
    return [self isATV3OrNewer] ? 15000000 : 8000000;
}

- (NSDictionary *)readVPNStatus {
    NSData *data = [NSData dataWithContentsOfFile:kJFVPNStatusPath];
    if (!data) {
        return [NSDictionary dictionaryWithObjectsAndKeys:
                @"stopped", @"state",
                @"VPN daemon not running", @"error",
                nil];
    }
    NSError *err = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if ([obj isKindOfClass:[NSDictionary class]]) {
        return (NSDictionary *)obj;
    }
    return [NSDictionary dictionaryWithObjectsAndKeys:@"unknown", @"state", nil];
}

- (NSString *)vpnStatusSummary {
    NSDictionary *st = [self readVPNStatus];
    NSString *state = [st objectForKey:@"state"] ?: @"unknown";
    if ([state isEqualToString:@"connected"]) {
        NSString *iface = [st objectForKey:@"interface"] ?: @"utun0";
        return [NSString stringWithFormat:@"Connected (%@)", iface];
    } else if ([state isEqualToString:@"connecting"]) {
        return @"Connecting...";
    } else if ([state isEqualToString:@"unconfigured"]) {
        return @"Not Configured";
    } else if ([state isEqualToString:@"disconnected"]) {
        return @"Disconnected";
    } else if ([state isEqualToString:@"error"]) {
        return @"Error";
    }
    return @"Stopped";
}

- (void)sendVPNCommand:(NSString *)cmd {
    if (!cmd) return;
    [cmd writeToFile:kJFVPNCmdPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

@end
