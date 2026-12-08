// SPDX-License-Identifier: GPL-2.0-or-later
// The theme of a document's windows chosen in Source › Theme (Issue #84); see TSWindowTheme.h.
#import "TSDocument.h"
#import "globals.h"
#import "TSWindowTheme.h"
#import "TSColorSupport.h"
#import "ScrapTextView.h"
#import "ScrapPDFKitView.h"
#import "TSExperimentConsoleController.h"
#import "TSPreviewAppearance.h"
#import "MyPDFKitView.h"
#import "MyPDFView.h"
#import <objc/runtime.h>

// What a document showed before a Theme menu began to preview themes in it (see TSWindowThemePreviewing): the keys hold
// its theme, the colors of it and its own Appearance of the Preview, each left out when it had none.
static char TSWindowThemeBeforePreviewKey;
static NSString * const TSWindowThemeBeforeTitle = @"title";
static NSString * const TSWindowThemeBeforeColors = @"colors";
static NSString * const TSWindowThemeBeforeAppearance = @"appearance";

@implementation TSDocument (WindowTheme)

- (NSDictionary *) themeColorsForDark: (BOOL)dark
{
    if (self.windowThemeColors != nil)
        return self.windowThemeColors;
    return dark ? darkColors : liteColors;
}

- (BOOL) sourceIsDark
{
#ifdef MOJAVEORHIGHER
    if ((atLeastMojave) && (textView1.effectiveAppearance.name == NSAppearanceNameDarkAqua))
        return YES;
#endif
    return NO;
}

// Gives this document's windows a theme of their own, or (nil) the themes of Settings again.
- (void) setWindowTheme: (NSString *)title
{
    [self endWindowThemePreview];
    NSDictionary *colors = title != nil ? TSWindowThemeColors(title) : nil;
    self.windowThemeTitle = colors != nil ? title : nil;
    self.windowThemeColors = colors;
    [self changeColorsUsingDictionary: [self themeColorsForDark: [self sourceIsDark]]];
    [self updateExperimentThemeColors];
    [self followThemeWithPreviewAppearance];
}

// A Theme menu shows the theme it highlights (nil: Default Theme) in this document's windows, as choosing it would, but
// only for the eye: what the document had is put back by -endWindowThemePreview, and nothing is written.
- (void) previewWindowTheme: (nullable NSString *)title
{
    NSDictionary *colors = title != nil ? TSWindowThemeColors(title) : nil;
    if (title != nil && colors == nil) {
        [self endWindowThemePreview];
        return;
    }
    NSDictionary<NSString *, id> *before = objc_getAssociatedObject(self, &TSWindowThemeBeforePreviewKey);
    if (before == nil) {
        NSMutableDictionary<NSString *, id> *shown = [NSMutableDictionary dictionary];
        shown[TSWindowThemeBeforeTitle] = self.windowThemeTitle;
        shown[TSWindowThemeBeforeColors] = self.windowThemeColors;
        shown[TSWindowThemeBeforeAppearance] = self.ownPreviewAppearance;
        before = [shown copy];
        objc_setAssociatedObject(self, &TSWindowThemeBeforePreviewKey, before, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSString *shownTitle = self.windowThemeTitle;
    if ((title == shownTitle || [title isEqualToString: shownTitle]) && (colors == self.windowThemeColors || [colors isEqual: self.windowThemeColors]))
        return;
    // The Appearance of the Preview that choosing the theme would give: what the document had, or that of Settings.
    NSNumber *appearance = nil;
    if (title != nil)
        appearance = before[TSWindowThemeBeforeTitle] != nil ? before[TSWindowThemeBeforeAppearance] : nil;
    if (title != nil && appearance == nil)
        appearance = @([SUD integerForKey: TSPreviewAppearanceModeKey]);
    [self showWindowTheme: title colors: colors previewAppearance: appearance];
}

// Puts back what the document showed before a Theme menu previewed themes in it; nothing when none was previewed.
- (void) endWindowThemePreview
{
    NSDictionary<NSString *, id> *before = objc_getAssociatedObject(self, &TSWindowThemeBeforePreviewKey);
    if (before == nil)
        return;
    objc_setAssociatedObject(self, &TSWindowThemeBeforePreviewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self showWindowTheme: before[TSWindowThemeBeforeTitle] colors: before[TSWindowThemeBeforeColors] previewAppearance: before[TSWindowThemeBeforeAppearance]];
}

// The theme in use, which the menu items check: not one only previewed.
- (nullable NSString *) chosenWindowThemeTitle
{
    NSDictionary<NSString *, id> *before = objc_getAssociatedObject(self, &TSWindowThemeBeforePreviewKey);
    return before != nil ? before[TSWindowThemeBeforeTitle] : self.windowThemeTitle;
}

- (void) showWindowTheme: (nullable NSString *)title colors: (nullable NSDictionary *)colors previewAppearance: (nullable NSNumber *)appearance
{
    NSNumber *shown = self.ownPreviewAppearance;
    self.windowThemeTitle = title;
    self.windowThemeColors = colors;
    self.ownPreviewAppearance = appearance;
    [self changeColorsUsingDictionary: [self themeColorsForDark: [self sourceIsDark]]];
    [self updateExperimentThemeColors];
    if (!(shown == appearance || [shown isEqual: appearance]))
        [self updatePreviewAppearance];
}

// A document with a theme of its own keeps the Appearance of its Preview for itself, starting from that of Settings, so
// that a theme hard to read light or dark is shown as it reads best without changing the other documents. Without it the
// document follows Settings again.
- (void) followThemeWithPreviewAppearance
{
    NSNumber *own = self.ownPreviewAppearance;
    if (self.windowThemeTitle == nil)
        self.ownPreviewAppearance = nil;
    else if (own == nil)
        self.ownPreviewAppearance = @([SUD integerForKey: TSPreviewAppearanceModeKey]);
    if (!(own == self.ownPreviewAppearance || [own isEqual: self.ownPreviewAppearance]))
        [self updatePreviewAppearance];
}

- (NSInteger) previewAppearanceMode
{
    if (self.ownPreviewAppearance != nil)
        return self.ownPreviewAppearance.integerValue;
    return [SUD integerForKey: TSPreviewAppearanceModeKey];
}

// The Appearance item of the Preview or Experiment of this document: its own choice while it has a theme of its own,
// otherwise the choice of Settings, which the Previews of all such documents follow.
- (void) choosePreviewAppearance: (NSInteger)mode
{
    if (mode < TSPreviewAppearanceSystem || mode > TSPreviewAppearanceDark)
        return;
    if (self.windowThemeTitle == nil) {
        [SUD setInteger: mode forKey: TSPreviewAppearanceModeKey];
        return;
    }
    self.ownPreviewAppearance = @(mode);
    [self updatePreviewAppearance];
}

- (void) updatePreviewAppearance
{
    [self.myPDFKitView updateDarkModeInversion];
    [self.myPDFKitView2 updateDarkModeInversion];
    [(MyPDFView *)[self pdfView] updateImageAppearance];
    [scrapPDFKitView updateExperimentAppearance: nil];
}

// Experiment of this document follows its theme too.
- (void) updateExperimentThemeColors
{
    [scrapTextView updateExperimentColors: nil];
    [scrapPDFKitView updateExperimentColors: nil];
    if (self.experimentConsole.isWindowLoaded)
        [self.experimentConsole updateConsoleColors: nil];
}

- (IBAction) useDefaultTheme: (id)sender
{
    [self setWindowTheme: nil];
}

- (IBAction) chooseWindowTheme: (id)sender
{
    id title = [sender respondsToSelector: @selector(representedObject)] ? [sender representedObject] : nil;
    if ([title isKindOfClass: NSString.class])
        [self setWindowTheme: title];
}

// The theme is chosen in the window that shows the source, alone or with the Preview.
- (BOOL) validateWindowThemeItem: (NSMenuItem *)item
{
    NSString *chosen = [self chosenWindowThemeTitle];
    if (item.action == @selector(useDefaultTheme:))
        item.state = chosen == nil ? NSControlStateValueOn : NSControlStateValueOff;
    else
        item.state = [item.representedObject isEqual: chosen] ? NSControlStateValueOn : NSControlStateValueOff;
    NSWindow *window = NSApp.keyWindow ?: NSApp.mainWindow;
    return window != nil && (window == textWindow || window == fullSplitWindow);
}

// A theme renamed, deleted or given back its colors in Settings.
- (void) themeTitleChanged: (NSNotification *)notification
{
    NSString *old = notification.userInfo[TSThemeOldTitleKey];
    if (self.windowThemeTitle == nil || ![old isKindOfClass: NSString.class] || ![old isEqualToString: self.windowThemeTitle])
        return;
    NSString *new = notification.userInfo[TSThemeNewTitleKey];
    [self setWindowTheme: [new isKindOfClass: NSString.class] ? new : nil];
}


// Reads the document's own theme again (Settings may have changed its colors) and gives Experiment its colors, which
// hears the same notification maybe before this document. A theme that has gone gives way to the themes of Settings.
// The colors of the document's own theme, or nil.
- (NSDictionary *) reloadWindowTheme
{
    if (self.windowThemeTitle == nil)
        return nil;
    self.windowThemeColors = TSWindowThemeColors(self.windowThemeTitle);
    if (self.windowThemeColors == nil)
        self.windowThemeTitle = nil;
    [self updateExperimentThemeColors];
    [self followThemeWithPreviewAppearance];
    return self.windowThemeColors;
}

// Coming back to TeXShop: theme files may have been changed or deleted meanwhile, as in the Finder. One pass for all
// documents, so that none depends on the order of the others. A missing theme that comes with TeXShop and is in use (as a
// document's own theme or as a theme of Settings) is put back from TeXShop's copy, as TeXShop always puts back the themes
// it comes with; a theme of Settings whose file changed is noticed. When anything is different, the themes of Settings
// are read again (a missing one of the user's own gives way to TeXShop's, as when Settings opens) and every document is
// recolored: each reads its own theme again, and gives up one that is still gone.
void TSWindowThemesAfterActivation(NSArray *documents)
{
    BOOL changed = NO;
    NSMutableOrderedSet<NSString *> *used = [NSMutableOrderedSet orderedSet];
    for (id document in documents) {
        if (![document respondsToSelector: @selector(windowThemeTitle)] || [document windowThemeTitle] == nil)
            continue;
        NSString *title = [document windowThemeTitle];
        [used addObject: title];
        NSDictionary *colors = TSWindowThemeColors(title), *shown = [document windowThemeColors];
        if (!(colors == shown || [colors isEqual: shown]))
            changed = YES;
    }
    NSString *lite = [SUD stringForKey: DefaultLiteThemeKey], *dark = [SUD stringForKey: DefaultDarkThemeKey];
    lite = lite.length ? lite : @"LiteTheme";
    dark = dark.length ? dark : @"DarkTheme";
    [used addObject: lite];
    [used addObject: dark];
    // A theme of Settings changed outside: its colors were read from the file before. For a file that is not a usable
    // theme, TeXShop reads its own copy (-[TSColorSupport initializeColors]): that is what the colors are compared with.
    NSDictionary *fileLite = TSWindowThemeUsableColors(lite, @"LiteTheme");
    NSDictionary *fileDark = TSWindowThemeUsableColors(dark, @"DarkTheme");
    if ((fileLite != nil && ![fileLite isEqual: liteColors]) || (fileDark != nil && ![fileDark isEqual: darkColors]))
        changed = YES;
    for (NSString *title in used)
        if (TSWindowThemeColors(title) == nil) {
            TSWindowThemeRestoreBundled(title);
            changed = YES;
        }
    if (!changed)
        return;
    [[TSColorSupport sharedInstance] initializeColors];
    [[NSNotificationCenter defaultCenter] postNotificationName: SourceColorChangedNotification object: nil userInfo: nil];
}

@end
