#import "BackRowHeaders.h"

typedef enum {
    JFListModeLibrary = 0,
    JFListModeResume,
    JFListModeNextUp,
    JFListModeSeasons,
    JFListModeEpisodes,
    JFListModeSearch,
    JFListModeAlbumTracks
} JFListMode;

void JFRegisterControllerClasses(void);

id JFCreateHomeController(void);
id JFCreateVPNController(void);
id JFCreateQuickConnectController(void);
id JFCreateUserPickerController(void);
id JFCreateItemListController(NSString *title, JFListMode mode, NSString *parentId, NSString *seriesId, NSString *types, NSString *query);
id JFCreateItemDetailController(NSDictionary *item);
id JFCreateLiveSearchController(void);
