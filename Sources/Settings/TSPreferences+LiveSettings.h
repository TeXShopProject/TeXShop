// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSPreferences.h"
#import "TSSettingsThemeList.h"
@class TSLaTeXPanelPaneController;
@class TSThemeFileStore;

// Nullability applies only to the live-settings API, not the legacy nib outlets.
NS_ASSUME_NONNULL_BEGIN
// The engine and quit-windows pop-up menus of the settings panes are filled by -menuNeedsUpdate:.
@interface TSPreferences () <NSMenuDelegate>
- (void)finishPreferencesForTermination;
- (void)applyEffectsForPreferenceKeys:(NSSet<NSString *> *)changed;
- (void)setAllThemeEditingEnabled:(BOOL)enabled;
- (void)showPreferenceError:(NSString *)message;
- (void)showPreferenceNotice:(NSString *)message;
@property (copy, nullable) NSDictionary<NSString *, id> *lastSavedEditingColors;
// The theme whose colors the wells show, chosen in the theme list.
@property (copy, nullable) NSString *editingThemeTitle;
@property (strong, nullable) TSSettingsThemeList *themeList;
// Settings › LaTeX Panel.
@property (strong, nullable) TSLaTeXPanelPaneController *latexPanelPane;
@end
NS_ASSUME_NONNULL_END

@interface TSPreferences (ThemeEditing) <TSSettingsThemeListOwner>
- (void)setThemeEditingEnabled:(BOOL)enabled inView:(NSView * _Nonnull)view;
- (TSThemeFileStore * _Nonnull)themeStore;
@end
