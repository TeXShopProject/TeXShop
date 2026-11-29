// SPDX-License-Identifier: GPL-2.0-or-later
// The theme of a document's windows chosen in Source › Theme (Issue #84); see TSWindowTheme.h.
#import "TSDocument.h"
#import "globals.h"
#import "TSWindowTheme.h"
#import "TSColorSupport.h"
#import "ScrapTextView.h"
#import "ScrapPDFKitView.h"
#import "TSExperimentConsoleController.h"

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
    NSDictionary *colors = title != nil ? TSWindowThemeColors(title) : nil;
    self.windowThemeTitle = colors != nil ? title : nil;
    self.windowThemeColors = colors;
    [self changeColorsUsingDictionary: [self themeColorsForDark: [self sourceIsDark]]];
    [self updateExperimentThemeColors];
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
    if (item.action == @selector(useDefaultTheme:))
        item.state = self.windowThemeTitle == nil ? NSControlStateValueOn : NSControlStateValueOff;
    else
        item.state = [item.representedObject isEqual: self.windowThemeTitle] ? NSControlStateValueOn : NSControlStateValueOff;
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


// Coming back to TeXShop: the theme file may have been changed or deleted meanwhile, as in the Finder.
- (void) windowThemeAppDidBecomeActive: (NSNotification *)notification
{
    if (self.windowThemeTitle == nil)
        return;
    NSDictionary *colors = TSWindowThemeColors(self.windowThemeTitle);
    if (colors == self.windowThemeColors || [colors isEqual: self.windowThemeColors])
        return;
    if (colors != nil) {
        [self setWindowTheme: self.windowThemeTitle];
        return;
    }
    // Gone. A theme that comes with TeXShop is put back from TeXShop's copy and kept, as TeXShop always puts back the
    // themes it comes with. It may also have been a theme of Settings, whose colors are still those read from the file:
    // the themes of Settings are read again (a missing one of the user's own gives way to TeXShop's, as when Settings
    // opens), and every document is recolored; this one gives up a theme that is still gone as it reads it again.
    TSWindowThemeRestoreBundled(self.windowThemeTitle);
    [[TSColorSupport sharedInstance] initializeColors];
    [[NSNotificationCenter defaultCenter] postNotificationName: SourceColorChangedNotification object: nil userInfo: nil];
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
    return self.windowThemeColors;
}

@end
