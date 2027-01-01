// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN

/// Open New Windows as Tabs in Settings > General: the values of the setting OpenAsTabs.
typedef NS_ENUM(NSInteger, TSWindowTabsChoice) {
    TSWindowTabsSystem = 0,  // As “Prefer tabs when opening documents” in System Settings > Desktop & Dock says.
    TSWindowTabsAlways = 1,
    TSWindowTabsNever = 2,
};

/// The SettingsCategories key of the description under the menu, which says what happens with this choice and, for the
/// system choice, with this setting of macOS.
FOUNDATION_EXPORT NSString *TSWindowTabsNoteKey(TSWindowTabsChoice choice, NSWindowUserTabbingPreference system);
/// Selects the choice, names the setting of macOS in the item of the system choice, and fills the description.
/// Another value than the three counts as the system choice, as for the windows of documents.
FOUNDATION_EXPORT void TSWindowTabsShow(NSPopUpButton *popup, NSTextField *_Nullable note, NSInteger value,
    NSWindowUserTabbingPreference system, NSBundle *bundle);

NS_ASSUME_NONNULL_END
