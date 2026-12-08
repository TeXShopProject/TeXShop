// SPDX-License-Identifier: GPL-2.0-or-later
// The theme of a window (Issue #84). Settings › Themes chooses the default themes of Light Mode and Dark Mode; Source ›
// Theme, or the Theme item of the toolbar, gives one document's windows another theme until they close. It colors the
// source, the console, the log and Experiment of the document, and the paper of its pages shown light.
#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The Theme item of the source toolbar and of the window that shows the source and the Preview.
static NSToolbarItemIdentifier const TSWindowThemeToolbarID = @"TSWindowTheme";

/// Posted by Settings when a theme is renamed (old and new title), deleted (no new title) or given back its colors
/// (both the same), with the keys below.
static NSNotificationName const TSThemeTitleChangedNotification = @"TSThemeTitleChangedNotification";
static NSString * const TSThemeOldTitleKey = @"old";
static NSString * const TSThemeNewTitleKey = @"new";

/// The themes in ~/Library/TeXShop/Themes, in the order of Settings.
NSArray<NSString *> *TSWindowThemeTitles(void);
/// The colors of a theme, or nil when it cannot be read.
NSDictionary *_Nullable TSWindowThemeColors(NSString *title);
/// The colors of a theme of Settings as -[TSColorSupport initializeColors] reads them: those of its file, or, for a file
/// that is not a usable theme, those of TeXShop's own copy of `reserve` (LiteTheme or DarkTheme); nil without a file.
NSDictionary *_Nullable TSWindowThemeUsableColors(NSString *title, NSString *reserve);
/// Puts back a theme that comes with TeXShop when its file is missing, from TeXShop's own copy, as TeXShop does with the
/// themes it comes with; YES when the theme can be read again.
BOOL TSWindowThemeRestoreBundled(NSString *title);

/// Coming back to TeXShop: themes changed or deleted outside it are read again or put back, and the documents recolored
/// (TSDocument-WindowTheme.m).
void TSWindowThemesAfterActivation(NSArray *documents);

/// A document whose windows a Theme menu previews themes in while it highlights them (TSDocument (WindowTheme)).
@protocol TSWindowThemePreviewing <NSObject>
/// Shows the theme (nil: Default Theme) in the document's windows without choosing it or writing anything.
- (void)previewWindowTheme:(nullable NSString *)title;
/// Puts back what the windows showed before the first preview; nothing when none was previewed.
- (void)endWindowThemePreview;
@end

/// Fills the themes into a Theme menu: they go between its first and its last separator, each with the action
/// chooseWindowTheme: and its title as represented object.
void TSWindowThemeFillMenu(NSMenu *menu);
/// The delegate of every Theme menu: it fills in the themes each time the menu opens, and previews the theme highlighted
/// in the document that would get it, until the menu closes; a theme chosen then is kept.
id<NSMenuDelegate> TSWindowThemeMenuDelegate(void);
/// Connects the Theme submenu of the Source menu to the delegate.
void TSWindowThemeInstallInMainMenu(NSMenu *mainMenu);

/// The Theme item of a toolbar: the menu of Source › Theme.
NSMenuToolbarItem *TSWindowThemeToolbarItem(void);

NS_ASSUME_NONNULL_END
