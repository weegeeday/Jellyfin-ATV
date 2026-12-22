#import "BackRowHeaders.h"

typedef enum {
    JFListModeLibrary = 0,
    JFListModeResume,
    JFListModeNextUp,
    JFListModeSeasons,
    JFListModeEpisodes,
    JFListModeSearch,
    JFListModeAlbumTracks,
    JFListModeGenres,
    JFListModeArtists
} JFListMode;

void JFRegisterControllerClasses(void);

id JFCreateHomeController(void);
id JFCreateLibraryHubController(NSString *title, NSString *parentId, NSString *collectionType);
id JFCreateVPNController(void);
id JFCreateQuickConnectController(void);
id JFCreateUserPickerController(void);
id JFCreateItemListController(NSString *title, JFListMode mode, NSString *parentId, NSString *seriesId, NSString *types, NSString *query);
id JFCreateSortedListController(NSString *title, JFListMode mode, NSString *parentId, NSString *seriesId, NSString *types, NSString *sortBy, NSString *sortOrder, NSString *extraQuery);
id JFCreateItemDetailController(NSDictionary *item);
id JFCreateLiveSearchController(void);
