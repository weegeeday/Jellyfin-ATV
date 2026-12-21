#ifndef BACKROW_HEADERS_H
#define BACKROW_HEADERS_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@interface BRControl : NSObject
- (void)layoutSubcontrols;
- (void)controlWasActivated;
- (void)controlWasDeactivated;
- (CGRect)frame;
- (void)setFrame:(CGRect)frame;
@end

@interface BRControllerStack : BRControl
- (void)pushController:(id)controller;
- (void)popController;
- (void)swapController:(id)controller;
- (id)peekController;
@end

@interface BRController : BRControl
- (BRControllerStack *)stack;
- (void)wasPushed;
- (void)wasPopped;
- (void)wasExhumed;
- (BOOL)brEventAction:(id)event;
@end

@interface BRListView : BRControl
- (void)setDataSource:(id)ds;
- (void)setDelegate:(id)del;
- (void)reload;
@end

@interface BRMenuItem : BRControl
- (void)setText:(NSString *)text withAttributes:(NSDictionary *)attrs;
- (void)setText:(NSString *)text;
- (void)setDetailedText:(NSString *)text withAttributes:(NSDictionary *)attrs;
- (void)setRightJustifiedText:(NSString *)text withAttributes:(NSDictionary *)attrs;
- (void)setRightJustifiedText:(NSString *)text;
- (void)setImageProxy:(id)proxy;
- (void)addAccessoryOfType:(int)type;
- (void)setDimmed:(BOOL)dimmed;
@end

@interface BRMenuController : BRController
- (id)list;
- (void)setListTitle:(NSString *)title withAttributes:(NSDictionary *)attrs;
- (void)setListTitle:(NSString *)title;
- (void)setTitle:(NSString *)title;
- (void)setPrimaryInfoText:(NSString *)text;
- (void)setSecondaryInfoText:(NSString *)text;
- (void)itemSelected:(long)selected;
- (long)itemCount;
- (long)selectedItem;
- (void)setSelectedItem:(long)item;
@end

@interface BRMediaMenuController : BRMenuController
- (void)setNoContentMessage:(NSString *)msg;
- (void)refreshControllerForModelUpdate;
- (void)updatePreviewController;
- (void)resetPreviewController;
@end

@interface BRMetadataControl : BRControl
- (void)setTitle:(NSString *)title;
- (void)setRightJustifiedTitle:(NSString *)title;
- (void)setRating:(NSString *)rating;
- (void)setSummary:(NSString *)summary;
- (void)setMetadata:(NSArray *)values withLabels:(NSArray *)labels;
- (void)setCopyright:(NSString *)copyright;
@end

@interface BRMetadataPreviewControl : BRControl
- (void)setImageProxy:(id)proxy;
- (void)setMetadataProvider:(id)provider;
- (void)setAsset:(id)asset;
- (void)setShowsMetadataImmediately:(BOOL)flag;
- (void)setShowsDefaultCoverArt:(BOOL)flag;
- (BRMetadataControl *)metadataControl;
@end

@interface BRAlertController : BRController
+ (id)alertOfType:(int)type titled:(NSString *)title primaryText:(NSString *)primary secondaryText:(NSString *)secondary;
- (void)setPrimaryText:(NSString *)text;
- (void)setSecondaryText:(NSString *)text;
- (void)setFooterText:(NSString *)text;
@end

@interface BRTextEntryController : BRController
- (id)initWithTextEntryStyle:(int)style;
- (void)setTitle:(NSString *)title;
- (void)setPrimaryInfoText:(NSString *)text withAttributes:(NSDictionary *)attrs;
- (void)setSecondaryInfoText:(NSString *)text withAttributes:(NSDictionary *)attrs;
- (void)setTextEntryTextFieldLabel:(NSString *)label;
- (void)setInitialTextEntryText:(NSString *)text;
- (void)setShowUserEnteredText:(BOOL)show;
- (void)setTextFieldDelegate:(id)delegate;
- (id)editor;
@end

@interface BRTextEntryControl : BRControl
- (void)setTextEntryCompleteDelegate:(id)delegate;
- (NSString *)stringValue;
@end

@interface BRThemeInfo : NSObject
+ (id)sharedTheme;
- (NSDictionary *)menuItemTextAttributes;
- (NSDictionary *)menuItemSmallTextAttributes;
- (NSDictionary *)menuItemRightTextAttributes;
- (NSDictionary *)menuTitleTextAttributes;
- (NSDictionary *)metadataSummaryFieldAttributes;
@end

@interface BRURLImageProxy : NSObject
+ (id)proxyWithURL:(NSURL *)url;
@end

@interface BRImage : NSObject
+ (id)imageWithPath:(NSString *)path;
+ (id)imageWithURL:(NSURL *)url;
@end

@interface BRMediaType : NSObject
+ (id)movie;
+ (id)TVShow;
+ (id)streamingVideo;
@end

@interface BRBaseMediaAsset : NSObject
- (id)initWithMediaProvider:(id)provider;
- (NSString *)assetID;
- (NSString *)title;
- (NSString *)mediaSummary;
- (NSString *)mediaDescription;
- (long)duration;
- (NSString *)mediaURL;
- (id)mediaType;
- (BOOL)hasVideoContent;
- (BOOL)isHD;
- (BOOL)playable;
- (BOOL)hasCoverArt;
- (id)imageProxy;
- (unsigned int)bookmarkTimeInSeconds;
- (void)setBookmarkTimeInSeconds:(unsigned int)secs;
- (unsigned int)startTimeInSeconds;
- (NSString *)seriesName;
- (unsigned int)season;
- (unsigned int)episode;
@end

@interface BRMediaPlayer : NSObject
- (int)playerState;
- (double)elapsedTime;
- (double)duration;
- (id)media;
- (void)stop;
@end

@interface BRMediaPlayerManager : NSObject
+ (id)singleton;
- (id)playerForMediaAsset:(id)asset error:(NSError **)err;
- (void)presentPlayer:(id)player options:(NSDictionary *)options;
- (void)presentMediaAsset:(id)asset options:(NSDictionary *)options;
- (BRMediaPlayer *)activePlayer;
- (void)endPresentation;
@end

@interface BRApplianceInfo : NSObject
- (NSString *)key;
- (NSString *)name;
@end

@interface BRApplianceCategory : NSObject
+ (id)categoryWithName:(NSString *)name identifier:(id)identifier preferredOrder:(float)order;
- (id)identifier;
- (NSString *)name;
@end

@interface BRBaseAppliance : NSObject
- (id)initWithApplianceInfo:(id)info;
- (BRApplianceInfo *)applianceInfo;
- (NSArray *)applianceCategories;
- (id)controllerForIdentifier:(id)identifier args:(id)args;
- (id)applianceController;
- (id)topShelfController;
@end

@interface BRMainMenuImageControl : BRControl
- (void)setImageProxy:(id)proxy;
@end

@interface BRTopShelfView : BRControl
- (void)setState:(int)state;
- (id)productImage;
@end

#endif
