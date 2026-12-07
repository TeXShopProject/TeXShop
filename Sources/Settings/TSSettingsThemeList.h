// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
@class TSThemeFileStore, TSSettingsThemePreview, TSAdvancedFindFieldStyle;
NS_ASSUME_NONNULL_BEGIN

/// What the theme list asks of Settings, which keeps the colors being edited and the themes of Light and Dark Mode.
@protocol TSSettingsThemeListOwner <NSObject>
/// The window for the list's sheets and panels.
@property (readonly, nullable) NSWindow *themeListWindow;
/// The theme whose colors the wells show.
@property (readonly, copy, nullable) NSString *editingThemeTitle;
/// The themes chosen for Light and Dark Mode.
@property (readonly, copy, nullable) NSString *lightThemeTitle;
@property (readonly, copy, nullable) NSString *darkThemeTitle;
/// The colors a new theme starts with.
@property (readonly, copy, nullable) NSDictionary<NSString *, id> *newThemeColors;
/// The list chose a theme: its colors are edited.
- (void)themeListDidChooseTitle:(nullable NSString *)title;
/// A theme was added (oldTitle nil), renamed, or moved to the Trash (newTitle nil), or its colors were restored
/// (both the same).
- (void)themeListDidChangeTitle:(nullable NSString *)oldTitle to:(nullable NSString *)newTitle;
- (void)themeListShowError:(NSString *)message;
@optional
/// Whether a file being imported holds colors TeXShop can read as a theme.
- (BOOL)themeListAcceptsData:(NSData *)data;
/// How a source window shows text with a theme's colors (a dictionary of Themes/*.plist): the source font, the text,
/// background, insertion point and selection colors, and the syntax colors with the settings of the moment. With it,
/// each row has a Quick Look button.
- (TSAdvancedFindFieldStyle *)themeListStyleForColors:(NSDictionary<NSString *, id> *)colors;
/// Whether a source window colors the line with the insertion point.
@property (readonly) BOOL themeListHighlightsCurrentLine;
/// Whether a source window colors the brace the insertion point moves past and the one it matches, and whether it
/// also colors what they enclose.
@property (readonly) BOOL themeListHighlightsMatchedBraces;
@property (readonly) BOOL themeListHighlightsEnclosedContent;
@end

/// Settings › Themes › Edit Themes: the themes in ~/Library/TeXShop/Themes, with ＋, − and the actions menu under them
/// and the same actions in each row's contextual menu. A theme that comes with TeXShop cannot be renamed or deleted;
/// one whose colors differ from TeXShop's can be restored. The eye at the end of a row, or the Space bar for the
/// selected row, shows a sample of the theme beside the row (TSSettingsThemePreview) and closes it again; Escape closes
/// it too. (A space in a name being typed to select its row is part of the name.) The sample shows what the theme's
/// file holds when it is opened; a theme whose file has another name now, or cannot be read, shows none. While the
/// sample is shown it follows the selection, brought into view by the keys that move it. When the list, or the pane
/// around it, scrolls, the sample moves with its row as it is, and closes when the row has left the view. It closes
/// when TeXShop is left and when the window closes or is minimized, when a name is edited, and when the list is read
/// again.
@interface TSSettingsThemeList : NSObject
- (instancetype)initWithStore:(TSThemeFileStore *)store bundledDirectory:(nullable NSURL *)bundledDirectory
                        owner:(id<TSSettingsThemeListOwner>)owner text:(NSString *(^)(NSString *key))text NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@property (readonly) NSView *view;
@property (readonly) NSTableView *tableView;
@property (readonly) NSButton *addButton;
@property (readonly) NSButton *removeButton;
@property (readonly) NSPopUpButton *actionsButton;
@property (readonly, copy) NSArray<NSString *> *titles;
/// The sample of a theme shown beside its row.
@property (readonly) TSSettingsThemePreview *preview;
/// Whether a name of one of TeXShop's themes stands for a theme of the user's own: such a theme is listed as the
/// user's. Nil: the names that the record in the store's folder keeps for this (TSBundledThemeNameIsUsersOwn).
@property (copy, nullable) BOOL (^titleIsUsersOwn)(NSString *title);

/// Shows the marks of a theme again, after its colors were saved.
- (void)refreshTitle:(NSString *)title;
/// The theme being edited is no longer in the folder (renamed or deleted elsewhere): says so, and edits another.
- (void)themeWentMissing:(NSString *)title;
/// The theme chosen cannot be read as a theme: says so, and edits one that can be read.
- (void)themeCannotBeRead:(NSString *)title;
/// Reads the folder again and selects the owner's editing theme.
- (void)reload;
/// The theme comes with TeXShop / has colors that differ from TeXShop's copy.
- (BOOL)isBundledTitle:(NSString *)title;
- (BOOL)isChangedTitle:(NSString *)title;

- (IBAction)addTheme:(nullable id)sender;
- (IBAction)duplicateTheme:(nullable id)sender;
- (IBAction)renameTheme:(nullable id)sender;
- (IBAction)restoreTheme:(nullable id)sender;
- (IBAction)deleteTheme:(nullable id)sender;
- (IBAction)exportTheme:(nullable id)sender;
- (IBAction)importThemes:(nullable id)sender;
- (IBAction)showThemeInFinder:(nullable id)sender;
/// Shows the sample of the selected theme, or closes it when it is the one shown.
- (IBAction)toggleQuickLook:(nullable id)sender;
/// The eye of a row: selects the row, and shows its sample or closes it.
- (IBAction)quickLookRow:(NSButton *)sender;
/// Adds the theme files; returns the titles given to them.
- (NSArray<NSString *> *)importURLs:(NSArray<NSURL *> *)urls;
@end

NS_ASSUME_NONNULL_END
