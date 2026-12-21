#import <Foundation/Foundation.h>

@interface JFConfig : NSObject

+ (JFConfig *)sharedConfig;

@property (nonatomic, copy) NSString *serverURL;
@property (nonatomic, copy) NSString *accessToken;
@property (nonatomic, copy) NSString *userId;
@property (nonatomic, copy) NSString *userName;
@property (nonatomic, copy) NSString *deviceId;

- (BOOL)isLoggedIn;
- (BOOL)isServerConfigured;
- (int)maxVideoWidth;
- (int)maxVideoHeight;
- (int)maxVideoBitrate;
- (NSString *)deviceModelName;

- (void)save;
- (void)clearSession;

// VPN status helpers
- (NSDictionary *)readVPNStatus;
- (NSString *)vpnStatusSummary;
- (void)sendVPNCommand:(NSString *)cmd; // "reconnect" or "disconnect"

@end
