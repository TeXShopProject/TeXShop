//
//  TSColorSupport.h
//  
//
//  Created by Richard Koch on 7/26/2018.
//  Copyright 2018 University of Oregon. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import "TSThemeSystemColor.h"

// The text of a note of a PDF, and what it is on, where it is read and written (Issue #123). A theme without
// them, as those made before, has the colors of its source for them.
static NSString * const TSThemeNoteTextKey = @"NoteText";
static NSString * const TSThemeNoteBackgroundKey = @"NoteBackground";

// The names of the themes that TeXShop 6.00 and earlier copied into a folder when it was made: the names a folder
// without a record has had.
FOUNDATION_EXPORT NSArray<NSString *> *TSThemesBeforeDelivery(void);
// The themes that come with TeXShop (Resources/TeXShop/Themes) are copied into ~/Library/TeXShop/Themes. A theme added
// to TeXShop later is copied there at the next launch; a theme of the user's own with the same name (in any case) is
// never replaced, and that name then stands for the user's theme, not TeXShop's, until the user's theme is gone. So
// does the name of a theme of TeXShop's that the user removed and then made a theme of their own under, in Settings,
// until that theme is renamed or moved to the Trash there (TSThemeFileStore); a file put into the folder elsewhere
// under a name the folder has had is taken as TeXShop's theme, changed. LiteTheme and DarkTheme are always TeXShop's.
// Copies the bundled themes that the folder has not had yet, never replacing a file, and returns the two lists of its
// record as they are now (TSBundledThemesDeliveredKey, TSBundledThemesUsersOwnKey, TSLibraryRepair.h). Lists that are
// nil are those of a folder without a record, where the themes of TeXShop 6.00 and earlier were copied when it was made.
// Nil when the folder is there but its themes cannot be listed: nothing is copied or decided. Before a theme is copied,
// beforeCopying (when there is one) is given the lists as they are once the themes are copied, and the themes are copied
// only when it returns YES (else nil is returned too); a theme that could not be copied then is not in the lists returned.
FOUNDATION_EXPORT NSDictionary<NSString *, NSArray<NSString *> *> *TSDeliverBundledThemes(NSURL *bundledDirectory, NSURL *directory, NSArray<NSString *> *delivered, NSArray<NSString *> *usersOwn, BOOL (^beforeCopying)(NSDictionary<NSString *, NSArray<NSString *> *> *lists));
// The same for a folder and its record, read and written in one coordinated write. A record that is there but cannot
// be read is left alone, and nothing is copied. The record is written before a theme is copied, and no theme is copied
// when it cannot be: a theme in the folder that TeXShop copied always has its name in the record as copied.
FOUNDATION_EXPORT void TSDeliverBundledThemesIntoDirectory(NSURL *bundledDirectory, NSURL *directory);
// The same for ~/Library/TeXShop/Themes, at launch.
FOUNDATION_EXPORT void TSDeliverBundledThemesAtLaunch(void);

@interface TSColorSupport : NSObject {
    
}

+ (id)sharedInstance;

- (void)checkAndRestoreDefaults;
// Gives the bundled themes in ~/Library/TeXShop/Themes the colors that later versions changed, once.
- (void)updateBundledThemeColors;
- (NSInteger)updateBundledThemeColorsInDirectory: (NSURL *)directory after: (NSInteger)update;
// The same, leaving alone the themes whose names stand for themes of the user's own.
- (NSInteger)updateBundledThemeColorsInDirectory: (NSURL *)directory after: (NSInteger)update skipping: (NSArray<NSString *> *)usersOwn;
- (void)initializeColors;
- (NSMutableDictionary *) dictionaryForColorFile: (NSString *) fileTitle;
- (NSColor *)colorFromDictionary:(NSDictionary *)theDictionary andKey: (NSString *)theKey;
- (NSColor *)colorAndAlphaFromDictionary:(NSDictionary *)theDictionary andKey: (NSString *)theKey;


- (NSColor *)liteColorWithKey: (NSString *)theKey;
- (NSColor *)darkColorWithKey: (NSString *)theKey;
- (NSColor *)liteColorAndAlphaWithKey: (NSString *)theKey;
- (NSColor *)darkColorAndAlphaWithKey: (NSString *)theKey;

- (NSColor *)colorForKey: (NSString *)theKey fromDictionary: (NSDictionary *)theDictionary isWindowDark: (BOOL)mode;
- (NSColor *)colorForKey: (NSString *)theKey isWindowDark: (BOOL)mode;
// A theme color drawn opaque, as the document's source, console and preview draw it;
// the opacity stored with the color is not used. Without the key, the built-in color.
- (NSColor *)opaqueColorForKey: (NSString *)theKey fromDictionary: (NSDictionary *)theDictionary isWindowDark: (BOOL)mode;
// The cursor and the selection of the source: the system's color while the theme's switch is on (TSThemeSystemColor.h),
// left dynamic so that each view draws it as its appearance and the system's settings have it; the theme's otherwise,
// opaque, and without it the built-in one.
- (NSColor *)insertionPointColorFromDictionary: (NSDictionary *)theDictionary isWindowDark: (BOOL)mode;
- (NSColor *)selectionColorFromDictionary: (NSDictionary *)theDictionary isWindowDark: (BOOL)mode;

// - (NSColor *)colorForKey: (NSString *)theKey  whiledark: (BOOL)mode;

- (void)changeColorValueInDictionary: (NSMutableDictionary *)theDictionary forKey: (NSString *)theKey fromColorWell: (id)theWell;
@end
