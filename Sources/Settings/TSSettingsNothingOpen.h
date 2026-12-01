// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN

/// When Nothing Else Is Open in Settings > General: what TeXShop does when it starts without a document to open or
/// restore, and when its Dock icon is clicked while no window is open (AppKit asks
/// -applicationShouldOpenUntitledFile: in both cases).
typedef NS_ENUM(NSInteger, TSNothingOpenAction) {
    TSNothingOpenNewDocument = 0,    // An empty document, as with MakeEmptyDocument YES.
    TSNothingOpenShowOpenPanel = 1,  // The Open dialog.
    TSNothingOpenDoNothing = 2,      // Nothing, as with MakeEmptyDocument NO.
};

/// The setting, NoDocumentAction. Earlier versions had only MakeEmptyDocument.
FOUNDATION_EXPORT NSString *const TSNothingOpenActionKey;

/// The choice in `defaults`. Without a NoDocumentAction, MakeEmptyDocument decides: YES (also its factory value)
/// creates a new document, NO does nothing.
FOUNDATION_EXPORT TSNothingOpenAction TSNothingOpenActionInDefaults(NSUserDefaults *defaults);
/// Writes the choice, and MakeEmptyDocument for earlier versions: YES only for a new document.
FOUNDATION_EXPORT void TSNothingOpenWrite(NSUserDefaults *defaults, TSNothingOpenAction action);
/// Fills the menu with the three choices and selects `action`.
FOUNDATION_EXPORT void TSNothingOpenShow(NSPopUpButton *popup, TSNothingOpenAction action, NSBundle *bundle);
/// The answer to -applicationShouldOpenUntitledFile:. For the Open dialog it answers NO and calls `showOpenPanel`
/// once the current event is handled.
FOUNDATION_EXPORT BOOL TSNothingOpenShouldOpenUntitled(TSNothingOpenAction action, void (^showOpenPanel)(void));

NS_ASSUME_NONNULL_END
