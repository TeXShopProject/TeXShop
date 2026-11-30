// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN

/// Windows When Quitting in Settings > General. AppKit reads NSQuitAlwaysKeepsWindows when the application quits,
/// first in the application's own settings, then in those for every application, where System Settings > Desktop &
/// Dock writes it. Option-Command-Q quits the other way.
typedef NS_ENUM(NSInteger, TSQuitWindowsChoice) {
    TSQuitWindowsSystem = 0,  // No value in TeXShop's settings.
    TSQuitWindowsKeep = 1,    // YES: windows are kept and reopened at the next launch.
    TSQuitWindowsClose = 2,   // NO: windows are closed.
};

FOUNDATION_EXPORT NSString *const TSQuitAlwaysKeepsWindowsKey;

/// The choice that the value in `domain` (TeXShop's own settings) stands for.
FOUNDATION_EXPORT TSQuitWindowsChoice TSQuitWindowsChoiceInDomain(NSDictionary<NSString *, id> *_Nullable domain);
/// Whether the setting for every application keeps windows; without a value, macOS closes them.
FOUNDATION_EXPORT BOOL TSQuitWindowsSystemKeeps(NSDictionary<NSString *, id> *_Nullable globalDomain);
/// Writes the choice in `defaults`, whose application domain is TeXShop's; the system choice removes the value.
FOUNDATION_EXPORT void TSQuitWindowsWrite(NSUserDefaults *defaults, TSQuitWindowsChoice choice);
/// The SettingsCategories key of the description under the menu.
FOUNDATION_EXPORT NSString *TSQuitWindowsNoteKey(TSQuitWindowsChoice choice, BOOL systemKeeps, BOOL restoresWindows);
/// Fills the menu and the description. With the hidden setting RestoreWindows off, the menu is dimmed and the
/// description, which says why, is not.
FOUNDATION_EXPORT void TSQuitWindowsShow(NSPopUpButton *popup, NSTextField *_Nullable note, TSQuitWindowsChoice choice,
    BOOL systemKeeps, BOOL restoresWindows, NSBundle *bundle);

NS_ASSUME_NONNULL_END
