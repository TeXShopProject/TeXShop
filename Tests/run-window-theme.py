#!/usr/bin/env python3
"""The theme of a window (Issue #84), with production code and nothing on screen.

Builds the production TSWindowTheme.m and TSThemeFileStore.m, and TSDocument (WindowTheme) and
-changeColorsFromNotification: of TSDocument-Color.m on a stand-in document, and checks:
- without a theme of its own a document uses the theme of Settings for Light or Dark Mode;
- Source › Theme gives it a theme of its own for both modes, recolors it (source, console, log, Preview paper)
  and Experiment; Default Theme goes back; a theme that cannot be read is not taken;
- a change of colors in Settings is read again, a theme that has gone gives way to the themes of Settings;
- a theme renamed in Settings is followed, a deleted one gives way, other themes leave it alone;
- the menu items show the theme in use and work only in the window that shows the source;
- the Theme menus (Source › Theme and the toolbar item) list the themes between their separators, each time anew;
- the 12 MainMenu nibs have Source › Theme after Font, and the toolbar label is in every language;
- the Appearance of the Preview: a document with a theme of its own keeps its own, starting from that of Settings and
  never writing Settings; another theme keeps it; Default Theme, or a theme that goes, gives it up; without an own theme
  the choice goes to Settings, which the document follows.

--mutation NAME breaks a production line, and the checks must fail.
"""
import argparse, re, subprocess, sys, tempfile
from pathlib import Path
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
color = (root / 'Sources/Editor/TSDocument-Color.m').read_text(encoding='utf-8')
window = (root / 'Sources/Editor/TSDocument-WindowTheme.m').read_text(encoding='utf-8')
theme_m = (root / 'Sources/Editor/TSWindowTheme.m').read_text(encoding='utf-8')

MUTATIONS = {
    'notification-ignores-own': ('color', '    if (ownTheme != nil)\n        colorDictionary = ownTheme;\n', ''),
    'own-theme-ignored': ('window', '    if (self.windowThemeColors != nil)\n        return self.windowThemeColors;\n', ''),
    'unreadable-taken': ('window', '    self.windowThemeTitle = colors != nil ? title : nil;\n', '    self.windowThemeTitle = title;\n'),
    'no-reread': ('window', '    self.windowThemeColors = TSWindowThemeColors(self.windowThemeTitle);\n', ''),
    'no-experiment': ('window', '    self.windowThemeColors = colors;\n    [self changeColorsUsingDictionary: [self themeColorsForDark: [self sourceIsDark]]];\n    [self updateExperimentThemeColors];\n',
                      '    self.windowThemeColors = colors;\n    [self changeColorsUsingDictionary: [self themeColorsForDark: [self sourceIsDark]]];\n'),
    'rename-ignored': ('window', '    [self setWindowTheme: [new isKindOfClass: NSString.class] ? new : nil];\n', ''),
    'any-window': ('window', '    return window != nil && (window == textWindow || window == fullSplitWindow);\n', '    return YES;\n'),
    'reload-no-experiment': ('window', '    [self updateExperimentThemeColors];\n    [self followThemeWithPreviewAppearance];\n    return self.windowThemeColors;\n', '    [self followThemeWithPreviewAppearance];\n    return self.windowThemeColors;\n'),
    'no-activation-reread': ('window', '        if (!(colors == shown || [colors isEqual: shown]))\n            changed = YES;\n', ''),
    'no-bundled-restore': ('window', '            TSWindowThemeRestoreBundled(title);\n', ''),
    'defaults-not-checked': ('window', '    [used addObject: lite];\n    [used addObject: dark];\n', ''),
    'default-edit-ignored': ('window', '    if ((fileLite != nil && ![fileLite isEqual: liteColors]) || (fileDark != nil && ![fileDark isEqual: darkColors]))\n        changed = YES;\n', ''),
    'unusable-compared': ('window', '    NSDictionary *fileLite = TSWindowThemeUsableColors(lite, @"LiteTheme");', '    NSDictionary *fileLite = [NSDictionary dictionaryWithContentsOfFile: [[[ColorPath stringByExpandingTildeInPath] stringByAppendingPathComponent: lite] stringByAppendingPathExtension: @"plist"]];'),
    'unusable-not-replaced': ('theme', '        return reservePath ? [NSDictionary dictionaryWithContentsOfFile:reservePath] : nil;', '        return nil;'),
    'deleted-keeps-defaults': ('window', '    [[TSColorSupport sharedInstance] initializeColors];\n    [[NSNotificationCenter defaultCenter] postNotificationName: SourceColorChangedNotification', '    [[NSNotificationCenter defaultCenter] postNotificationName: SourceColorChangedNotification'),
    'fill-always': ('theme', '    if (listed)\n        return;\n', ''),
    'fill-keeps-old': ('theme', '    for (NSInteger i = last - 1; i > first; i--)\n        [menu removeItemAtIndex:i];\n', ''),
    'no-menu-delegate': ('theme', '    standard.menu.delegate = TSWindowThemeMenuDelegate();\n', ''),
    'appearance-not-own': ('window', '        self.ownPreviewAppearance = @([SUD integerForKey: TSPreviewAppearanceModeKey]);\n', ''),
    'appearance-own-ignored': ('window', '    if (self.ownPreviewAppearance != nil)\n        return self.ownPreviewAppearance.integerValue;\n', ''),
    'appearance-kept-at-default': ('window', '    if (self.windowThemeTitle == nil)\n        self.ownPreviewAppearance = nil;\n    else if', '    if'),
    'appearance-reset-on-theme': ('window', '    else if (own == nil)\n        self.ownPreviewAppearance', '    else\n        self.ownPreviewAppearance'),
    'appearance-writes-settings': ('window', '    self.ownPreviewAppearance = @(mode);\n    [self updatePreviewAppearance];\n', '    [SUD setInteger: mode forKey: TSPreviewAppearanceModeKey];\n    self.ownPreviewAppearance = @(mode);\n    [self updatePreviewAppearance];\n'),
    'appearance-own-without-theme': ('window', '    if (self.windowThemeTitle == nil) {\n        [SUD setInteger: mode forKey: TSPreviewAppearanceModeKey];\n        return;\n    }\n', ''),
    'appearance-no-redraw': ('window', '    self.ownPreviewAppearance = @(mode);\n    [self updatePreviewAppearance];\n', '    self.ownPreviewAppearance = @(mode);\n'),
    'appearance-no-redraw-on-theme': ('window', '    if (!(own == self.ownPreviewAppearance || [own isEqual: self.ownPreviewAppearance]))\n        [self updatePreviewAppearance];\n', ''),
    'appearance-split-part': ('window', '    [self.myPDFKitView2 updateDarkModeInversion];\n', ''),
    'appearance-image-window': ('window', '    [(MyPDFView *)[self pdfView] updateImageAppearance];\n', ''),
    'appearance-experiment': ('window', '    [scrapPDFKitView updateExperimentAppearance: nil];\n', ''),
    'appearance-kept-when-gone': ('window', '    [self updateExperimentThemeColors];\n    [self followThemeWithPreviewAppearance];\n    return self.windowThemeColors;', '    [self updateExperimentThemeColors];\n    return self.windowThemeColors;'),
    'appearance-any-mode': ('window', '    if (mode < TSPreviewAppearanceSystem || mode > TSPreviewAppearanceDark)\n        return;\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    texts = {'color': color, 'window': window, 'theme': theme_m}
    assert texts[which].count(old) == 1, args.mutation
    texts[which] = texts[which].replace(old, new)
    color, window, theme_m = texts['color'], texts['window'], texts['theme']

methods = window[window.index('- (NSDictionary *) themeColorsForDark: (BOOL)dark'):window.rindex('@end')]
# What the document showed before a Theme menu previewed themes in it (TSDocument-WindowTheme.m).
before_preview = window[window.index('static char TSWindowThemeBeforePreviewKey'):window.index('@implementation TSDocument (WindowTheme)')]
notified = color[color.index('- (void) changeColorsFromNotification:(NSNotification *)notification'):color.rindex('@end')]

source = r'''#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSWindowTheme.h"
#import "TSPreviewAppearance.h"
#define MOJAVEORHIGHER 1
#define SUD [NSUserDefaults standardUserDefaults]
NSString *ColorPath;
NSDictionary *liteColors, *darkColors;
NSString *SourceColorChangedNotification = @"SourceColorChangedNotification";
NSString *DefaultLiteThemeKey = @"DefaultLiteTheme", *DefaultDarkThemeKey = @"DefaultDarkTheme";
// The themes of Settings, read as -[TSColorSupport initializeColors] reads them: one that comes with TeXShop is put back,
// a missing one of the user's own gives way to TeXShop's.
#define DefaultLite [NSUserDefaults.standardUserDefaults stringForKey:DefaultLiteThemeKey]
#define DefaultDark [NSUserDefaults.standardUserDefaults stringForKey:DefaultDarkThemeKey]
static void SetDefaults(NSString *lite, NSString *dark) {
    [NSUserDefaults.standardUserDefaults setObject:lite forKey:DefaultLiteThemeKey];
    [NSUserDefaults.standardUserDefaults setObject:dark forKey:DefaultDarkThemeKey];
}
static NSInteger Initializations;
@interface TSColorSupport : NSObject
+ (instancetype)sharedInstance;
- (void)initializeColors;
@end
@implementation TSColorSupport
+ (instancetype)sharedInstance { static id shared; if (!shared) shared = [self new]; return shared; }
- (void)initializeColors {
    Initializations++;
    if (!TSWindowThemeColors(DefaultLite) && !TSWindowThemeRestoreBundled(DefaultLite)) [NSUserDefaults.standardUserDefaults setObject:@"LiteTheme" forKey:DefaultLiteThemeKey];
    if (!TSWindowThemeColors(DefaultDark) && !TSWindowThemeRestoreBundled(DefaultDark)) [NSUserDefaults.standardUserDefaults setObject:@"DarkTheme" forKey:DefaultDarkThemeKey];
    // A file that is not a usable theme is not read: TeXShop's own copy is.
    liteColors = TSWindowThemeUsableColors(DefaultLite, @"LiteTheme");
    darkColors = TSWindowThemeUsableColors(DefaultDark, @"DarkTheme");
}
@end
BOOL atLeastMojave = YES;
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static NSWindow *KeyWindow;
static NSWindow *TSTestKeyWindow(id self, SEL _cmd) { return KeyWindow; }

@interface Experiment : NSObject
@property NSInteger updates, appearances;
@property BOOL isWindowLoaded;
- (void)updateExperimentColors:(id)n;
- (void)updateConsoleColors:(id)n;
- (void)updateExperimentAppearance:(id)n;
- (void)updateDarkModeInversion;
@end
@implementation Experiment
- (void)updateExperimentColors:(id)n { self.updates++; }
- (void)updateConsoleColors:(id)n { self.updates++; }
- (void)updateExperimentAppearance:(id)n { self.appearances++; }
- (void)updateDarkModeInversion { self.appearances++; }
@end
// The image view of the window of a picture (MyPDFView).
@interface MyPDFView : Experiment
- (void)updateImageAppearance;
@end
@implementation MyPDFView
- (void)updateImageAppearance { self.appearances++; }
@end

@interface Document : NSObject {
@public
    NSTextView *textView1;
    NSWindow *textWindow, *fullSplitWindow;
    Experiment *scrapTextView, *scrapPDFKitView;
}
@property (copy) NSString *windowThemeTitle;
@property (strong) NSDictionary *windowThemeColors;
@property (strong) Experiment *experimentConsole;
@property (strong) Experiment *myPDFKitView, *myPDFKitView2;
@property (strong) MyPDFView *imageView;
- (id)pdfView;
@property (strong) NSNumber *ownPreviewAppearance;
@property (strong) NSDictionary *applied;
@property NSInteger applications;
- (void)changeColorsUsingDictionary:(NSDictionary *)d;
- (void)useDefaultTheme:(id)sender;
- (void)chooseWindowTheme:(id)sender;
- (BOOL)validateWindowThemeItem:(NSMenuItem *)item;
- (void)themeTitleChanged:(NSNotification *)n;
- (void)changeColorsFromNotification:(NSNotification *)n;
- (NSDictionary *)themeColorsForDark:(BOOL)dark;
- (void)updateExperimentThemeColors;
- (NSDictionary *)reloadWindowTheme;
- (NSInteger)previewAppearanceMode;
- (void)choosePreviewAppearance:(NSInteger)mode;
@end
''' + before_preview + r'''
@implementation Document
- (void)changeColorsUsingDictionary:(NSDictionary *)d { self.applied = d; self.applications++; }
- (id)pdfView { return self.imageView; }
''' + methods + notified + r'''
@end

static NSDictionary *Theme(NSString *background) { return @{@"Title": background, @"EditorBackground": @[@0.1, @0.2, @0.3, @1]}; }
static void Write(NSString *dir, NSString *title, NSDictionary *colors) {
    [colors writeToFile:[[dir stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"] atomically:YES];
}
static NSMenuItem *Item(NSString *title) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:@selector(chooseWindowTheme:) keyEquivalent:@""];
    item.representedObject = title;
    return item;
}
static NSArray<NSString *> *Titles(NSMenu *menu) {
    NSMutableArray *titles = [NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray) [titles addObject:item.isSeparatorItem ? @"-" : item.title];
    return titles;
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(keyWindow)), (IMP)TSTestKeyWindow);
    NSString *dir = [NSString stringWithUTF8String:argv[1]];
    ColorPath = dir;
    liteColors = @{@"Title": @"LiteTheme"};
    darkColors = @{@"Title": @"DarkTheme"};
    Write(dir, @"LiteTheme", liteColors); Write(dir, @"DarkTheme", darkColors);
    Write(dir, @"Dracula", Theme(@"Dracula")); Write(dir, @"Solarized", Theme(@"Solarized"));

    Document *doc = [Document new];
    doc->textView1 = [[NSTextView alloc] initWithFrame:NSZeroRect];
    doc->textWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    doc->fullSplitWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    NSWindow *preview = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    doc->scrapTextView = [Experiment new]; doc->scrapPDFKitView = [Experiment new];
    doc.experimentConsole = [Experiment new]; doc.experimentConsole.isWindowLoaded = YES;
    doc.myPDFKitView = [Experiment new]; doc.myPDFKitView2 = [Experiment new]; doc.imageView = [MyPDFView new];
    [SUD setInteger:TSPreviewAppearanceSystem forKey:TSPreviewAppearanceModeKey];

    // The themes of Settings.
    Check([doc themeColorsForDark:NO] == liteColors && [doc themeColorsForDark:YES] == darkColors, @"without its own theme: Light and Dark Mode themes of Settings");

    // Source › Theme.
    [doc chooseWindowTheme:Item(@"Dracula")];
    Check([doc.windowThemeTitle isEqual:@"Dracula"] && [doc.windowThemeColors[@"Title"] isEqual:@"Dracula"], @"choosing Dracula gives the document Dracula");
    Check([[doc themeColorsForDark:NO][@"Title"] isEqual:@"Dracula"] && [[doc themeColorsForDark:YES][@"Title"] isEqual:@"Dracula"], @"its own theme in both modes");
    Check([doc.applied[@"Title"] isEqual:@"Dracula"], @"the document is recolored with it");
    Check(doc->scrapTextView.updates == 1 && doc->scrapPDFKitView.updates == 1 && doc.experimentConsole.updates == 1, @"Experiment is recolored too");
    [doc chooseWindowTheme:Item(@"Missing")];
    Check(doc.windowThemeTitle == nil && doc.applied == liteColors, @"a theme that cannot be read is not taken");
    [doc chooseWindowTheme:Item(@"Dracula")];
    [doc useDefaultTheme:nil];
    Check(doc.windowThemeTitle == nil && doc.windowThemeColors == nil && doc.applied == liteColors, @"Default Theme goes back to Settings");

    // Settings changes the colors, or the theme goes.
    [doc chooseWindowTheme:Item(@"Dracula")];
    Write(dir, @"Dracula", @{@"Title": @"Dracula2"});
    [doc changeColorsFromNotification:[NSNotification notificationWithName:@"SourceColorChangedNotification" object:nil]];
    Check([doc.applied[@"Title"] isEqual:@"Dracula2"], @"colors changed in Settings are read again");
    NSInteger before = doc->scrapTextView.updates;
    [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Dracula.plist"] error:NULL];
    [doc changeColorsFromNotification:[NSNotification notificationWithName:@"SourceColorChangedNotification" object:nil]];
    Check(doc.windowThemeTitle == nil && doc.applied == liteColors, @"a theme that has gone gives way to Settings");
    Check(doc->scrapTextView.updates == before + 1, @"Experiment follows when the own theme goes");
    Write(dir, @"Dracula", Theme(@"Dracula"));

    // Rename and delete in Settings.
    [doc chooseWindowTheme:Item(@"Dracula")];
    Write(dir, @"Night", Theme(@"Night"));
    [doc themeTitleChanged:[NSNotification notificationWithName:TSThemeTitleChangedNotification object:nil userInfo:@{TSThemeOldTitleKey: @"Solarized", TSThemeNewTitleKey: @"Day"}]];
    Check([doc.windowThemeTitle isEqual:@"Dracula"], @"another theme renamed leaves it alone");
    [doc themeTitleChanged:[NSNotification notificationWithName:TSThemeTitleChangedNotification object:nil userInfo:@{TSThemeOldTitleKey: @"Dracula", TSThemeNewTitleKey: @"Night"}]];
    Check([doc.windowThemeTitle isEqual:@"Night"] && [doc.applied[@"Title"] isEqual:@"Night"], @"a renamed theme is followed");
    [doc changeColorsFromNotification:[NSNotification notificationWithName:@"SourceColorChangedNotification" object:nil]];
    Check([doc.windowThemeTitle isEqual:@"Night"] && [doc.applied[@"Title"] isEqual:@"Night"], @"the recoloring that follows a rename keeps the new name");
    [doc themeTitleChanged:[NSNotification notificationWithName:TSThemeTitleChangedNotification object:nil userInfo:@{TSThemeOldTitleKey: @"Night"}]];
    Check(doc.windowThemeTitle == nil && doc.applied == liteColors, @"a deleted theme gives way to Settings");

    // Back in TeXShop after theme files were changed or deleted outside it (the Finder): one pass for all documents. The
    // documents hear the recoloring of all documents, as they do in TeXShop.
    SetDefaults(@"LiteTheme", @"DarkTheme");
    Document *other = [Document new];
    other->textView1 = [[NSTextView alloc] initWithFrame:NSZeroRect];
    other->scrapTextView = [Experiment new]; other->scrapPDFKitView = [Experiment new];
    NSArray *documents = @[other, doc];
    for (Document *d in documents)
        [NSNotificationCenter.defaultCenter addObserver:d selector:@selector(changeColorsFromNotification:) name:SourceColorChangedNotification object:nil];
    Write(dir, @"Outside", Theme(@"Outside"));
    [doc chooseWindowTheme:Item(@"Outside")];
    Write(dir, @"Outside", @{@"Title": @"Outside2"});
    TSWindowThemesAfterActivation(documents);
    Check([doc.applied[@"Title"] isEqual:@"Outside2"], @"a theme changed outside TeXShop is read again when TeXShop is active again");
    NSInteger applied = doc.applications, initialized = Initializations;
    TSWindowThemesAfterActivation(documents);
    Check(doc.applications == applied && Initializations == initialized, @"nothing is done again while nothing changed");
    [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Outside.plist"] error:NULL];
    TSWindowThemesAfterActivation(documents);
    Check(doc.windowThemeTitle == nil && [doc.applied[@"Title"] isEqual:@"LiteTheme"], @"a theme deleted outside TeXShop gives way to Settings when TeXShop is active again");

    // A theme of Settings changed outside while no document has it as its own: read again, and the documents recolored.
    Write(dir, @"LiteTheme", @{@"Title": @"LiteTheme (changed outside)"});
    initialized = Initializations;
    TSWindowThemesAfterActivation(documents);
    Check(Initializations == initialized + 1 && [liteColors[@"Title"] isEqual:@"LiteTheme (changed outside)"] && [doc.applied[@"Title"] isEqual:@"LiteTheme (changed outside)"],
          @"a theme of Settings changed outside TeXShop is read again and the documents recolored");
    Write(dir, @"LiteTheme", @{@"Title": @"LiteTheme"});
    TSWindowThemesAfterActivation(documents);
    // A theme of Settings whose file is not a usable theme (TeXShop reads its own copy for it) is not seen as changed
    // each time TeXShop is active again.
    // Made unusable after it was read: TeXShop's own copy takes its place once.
    Write(dir, @"LiteTheme", @{@"Title": @"LiteTheme", @"EditorBackground": @[@0.1, @0.2, @0.3]});
    initialized = Initializations;
    TSWindowThemesAfterActivation(documents);
    Check(Initializations == initialized + 1 && [liteColors[@"Title"] isEqual:@"LiteTheme (TeXShop's copy)"] && [doc.applied[@"Title"] isEqual:@"LiteTheme (TeXShop's copy)"],
          @"a theme of Settings made unusable outside gives way to TeXShop's own copy");
    initialized = Initializations; applied = doc.applications;
    TSWindowThemesAfterActivation(documents); TSWindowThemesAfterActivation(documents);
    Check(Initializations == initialized && doc.applications == applied, @"a theme of Settings that is not usable is not read again each time");
    Write(dir, @"LiteTheme", @{@"Title": @"LiteTheme"});
    liteColors = @{@"Title": @"LiteTheme"};

    // Deleted outside while it is also a theme of Settings: Settings' themes are read again, not kept from the file.
    Write(dir, @"Mine", Theme(@"Mine"));
    SetDefaults(@"Mine", @"Mine");
    liteColors = TSWindowThemeColors(@"Mine"); darkColors = liteColors;
    [doc chooseWindowTheme:Item(@"Mine")];
    [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Mine.plist"] error:NULL];
    initialized = Initializations;
    TSWindowThemesAfterActivation(documents);
    Check(Initializations == initialized + 1 && [liteColors[@"Title"] isEqual:@"LiteTheme"] && [darkColors[@"Title"] isEqual:@"DarkTheme"],
          @"a deleted theme that Settings also used gives way to TeXShop's own themes there");
    Check(doc.windowThemeTitle == nil && [doc.applied[@"Title"] isEqual:@"LiteTheme"], @"the document is recolored with them, not with the deleted theme");

    // A theme that comes with TeXShop, deleted outside: put back from TeXShop's copy and kept, whether or not it is also
    // a theme of Settings, and whatever the order of the documents and their other themes.
    for (int asDefault = 0; asDefault < 2; asDefault++) {
        Write(dir, @"Bundled", Theme(@"Bundled (changed)")); Write(dir, @"Gone", Theme(@"Gone"));
        SetDefaults(@"LiteTheme", asDefault ? @"Bundled" : @"DarkTheme"); darkColors = TSWindowThemeColors(DefaultDark);
        [other chooseWindowTheme:Item(@"Gone")];
        [doc chooseWindowTheme:Item(@"Bundled")];
        [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Gone.plist"] error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Bundled.plist"] error:NULL];
        TSWindowThemesAfterActivation(documents);
        NSString *how = asDefault ? @"also a theme of Settings" : @"not one of Settings";
        Check([doc.windowThemeTitle isEqual:@"Bundled"] && [doc.applied[@"Title"] isEqual:@"Bundled (TeXShop)"]
              && [NSFileManager.defaultManager fileExistsAtPath:[dir stringByAppendingPathComponent:@"Bundled.plist"]],
              [NSString stringWithFormat:@"a theme that comes with TeXShop is put back and kept (%@), after another document's theme that is gone", how]);
        Check(other.windowThemeTitle == nil, [NSString stringWithFormat:@"the other document gives up its theme that is gone (%@)", how]);
        Check([DefaultDark isEqual:asDefault ? @"Bundled" : @"DarkTheme"] && [darkColors[@"Title"] isEqual:asDefault ? @"Bundled (TeXShop)" : @"DarkTheme"],
              [NSString stringWithFormat:@"the theme of Settings is the one put back (%@)", how]);
    }
    [doc useDefaultTheme:nil];

    // A theme of Settings that comes with TeXShop, deleted outside while no document has it as its own: put back too.
    Write(dir, @"Bundled", Theme(@"Bundled (changed)"));
    SetDefaults(@"LiteTheme", @"Bundled"); darkColors = TSWindowThemeColors(@"Bundled");
    [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Bundled.plist"] error:NULL];
    TSWindowThemesAfterActivation(documents);
    Check([DefaultDark isEqual:@"Bundled"] && [darkColors[@"Title"] isEqual:@"Bundled (TeXShop)"]
          && [NSFileManager.defaultManager fileExistsAtPath:[dir stringByAppendingPathComponent:@"Bundled.plist"]],
          @"a theme of Settings that comes with TeXShop is put back when no document has it as its own");
    [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Bundled.plist"] error:NULL];
    SetDefaults(@"LiteTheme", @"DarkTheme");
    for (Document *d in documents)
        [NSNotificationCenter.defaultCenter removeObserver:d name:SourceColorChangedNotification object:nil];
    liteColors = @{@"Title": @"LiteTheme"}; darkColors = @{@"Title": @"DarkTheme"};

    // The menu items.
    [doc chooseWindowTheme:Item(@"Solarized")];
    NSMenuItem *standard = [[NSMenuItem alloc] initWithTitle:@"Default Theme" action:@selector(useDefaultTheme:) keyEquivalent:@""];
    NSMenuItem *solarized = Item(@"Solarized"), *dracula = Item(@"Dracula");
    KeyWindow = doc->textWindow;
    Check([doc validateWindowThemeItem:standard] && [doc validateWindowThemeItem:solarized] && [doc validateWindowThemeItem:dracula], @"on in the source window");
    Check(standard.state == NSControlStateValueOff && solarized.state == NSControlStateValueOn && dracula.state == NSControlStateValueOff, @"the theme in use is checked");
    KeyWindow = doc->fullSplitWindow;
    Check([doc validateWindowThemeItem:solarized], @"on in the window that shows both");
    KeyWindow = preview;
    Check(![doc validateWindowThemeItem:solarized], @"off in the Preview window");
    KeyWindow = doc->textWindow;
    [doc useDefaultTheme:nil];
    [doc validateWindowThemeItem:standard]; [doc validateWindowThemeItem:solarized];
    Check(standard.state == NSControlStateValueOn && solarized.state == NSControlStateValueOff, @"Default Theme is checked without an own theme");

    // The Appearance of the Preview (Issue #84): a document with a theme of its own keeps its own.
    Experiment *preview1 = doc.myPDFKitView, *preview2 = doc.myPDFKitView2, *experiment = doc->scrapPDFKitView;
    NSInteger (^redrawn)(void) = ^NSInteger { return preview1.appearances + preview2.appearances + experiment.appearances; };
    [doc useDefaultTheme:nil];
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    Check(doc.ownPreviewAppearance == nil && doc.previewAppearanceMode == TSPreviewAppearanceLight, @"without a theme of its own the document follows the Appearance of Settings");
    [doc choosePreviewAppearance:TSPreviewAppearanceDark];
    Check([SUD integerForKey:TSPreviewAppearanceModeKey] == TSPreviewAppearanceDark && doc.ownPreviewAppearance == nil && doc.previewAppearanceMode == TSPreviewAppearanceDark,
          @"without a theme of its own the choice goes to Settings, shared by the other documents");
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    NSInteger shown = redrawn();
    [doc chooseWindowTheme:Item(@"Dracula")];
    Check([doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceLight)] && doc.previewAppearanceMode == TSPreviewAppearanceLight,
          @"a theme of its own starts its own Appearance from that of Settings");
    shown = redrawn();
    [doc choosePreviewAppearance:TSPreviewAppearanceDark];
    Check(doc.previewAppearanceMode == TSPreviewAppearanceDark && [SUD integerForKey:TSPreviewAppearanceModeKey] == TSPreviewAppearanceLight,
          @"with a theme of its own the choice is the document's only; Settings is not written");
    Check(preview1.appearances > 0 && preview2.appearances > 0 && experiment.appearances > 0 && redrawn() >= shown + 3,
          @"its Preview, the other part of a split Preview and Experiment are shown with it");
    Check(doc.imageView.appearances > 0, @"the window of a picture of the document is shown with it");
    [SUD setInteger:TSPreviewAppearanceSystem forKey:TSPreviewAppearanceModeKey];
    Check(doc.previewAppearanceMode == TSPreviewAppearanceDark, @"a change of Settings leaves the document's own Appearance alone");
    [doc choosePreviewAppearance:7];
    Check(doc.previewAppearanceMode == TSPreviewAppearanceDark, @"a choice that is not one of the three is ignored");
    [doc chooseWindowTheme:Item(@"Solarized")];
    Check(doc.previewAppearanceMode == TSPreviewAppearanceDark, @"another theme of its own keeps its Appearance");
    shown = redrawn();
    [doc useDefaultTheme:nil];
    Check(doc.ownPreviewAppearance == nil && doc.previewAppearanceMode == TSPreviewAppearanceSystem, @"Default Theme gives the Appearance back to Settings");
    Check(redrawn() >= shown + 3, @"the Preview and Experiment are shown again with the Appearance of Settings");
    [doc chooseWindowTheme:Item(@"Solarized")];
    Check([doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceSystem)], @"choosing a theme again starts from Settings again");
    [doc choosePreviewAppearance:TSPreviewAppearanceLight];
    Write(dir, @"Gone2", Theme(@"Gone2"));
    [doc chooseWindowTheme:Item(@"Gone2")];
    [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Gone2.plist"] error:NULL];
    shown = redrawn();
    [doc reloadWindowTheme];
    Check(doc.windowThemeTitle == nil && doc.ownPreviewAppearance == nil && doc.previewAppearanceMode == TSPreviewAppearanceSystem && redrawn() >= shown + 3,
          @"a theme of its own that has gone gives the Appearance back to Settings");
    [doc chooseWindowTheme:Item(@"Solarized")];
    [doc choosePreviewAppearance:TSPreviewAppearanceDark];
    [doc themeTitleChanged:[NSNotification notificationWithName:TSThemeTitleChangedNotification object:nil userInfo:@{TSThemeOldTitleKey: @"Solarized"}]];
    Check(doc.ownPreviewAppearance == nil && doc.previewAppearanceMode == TSPreviewAppearanceSystem, @"a theme deleted in Settings gives the Appearance back too");
    [doc useDefaultTheme:nil];

    // The Theme menus.
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *sourceMenu = [[NSMenu alloc] initWithTitle:@"Source"];
    [mainMenu addItemWithTitle:@"Source" action:NULL keyEquivalent:@""].submenu = sourceMenu;
    NSMenu *themeMenu = [[NSMenu alloc] initWithTitle:@"Theme"];
    [sourceMenu addItemWithTitle:@"Theme" action:NULL keyEquivalent:@""].submenu = themeMenu;
    [themeMenu addItemWithTitle:@"Standardthema" action:@selector(useDefaultTheme:) keyEquivalent:@""];
    [themeMenu addItem:NSMenuItem.separatorItem]; [themeMenu addItem:NSMenuItem.separatorItem];
    [themeMenu addItemWithTitle:@"Themen bearbeiten …" action:NSSelectorFromString(@"editThemes:") keyEquivalent:@""];
    TSWindowThemeInstallInMainMenu(mainMenu);
    Check(themeMenu.delegate != nil, @"Source › Theme gets the menu delegate");
    [themeMenu.delegate menuNeedsUpdate:themeMenu];
    NSArray *expected = @[@"Standardthema", @"-", @"DarkTheme", @"Dracula", @"LiteTheme", @"Night", @"Solarized", @"-", @"Themen bearbeiten …"];
    Check([Titles(themeMenu) isEqual:expected], [NSString stringWithFormat:@"the themes between the separators: %@", Titles(themeMenu)]);
    Check([themeMenu itemAtIndex:3].action == @selector(chooseWindowTheme:) && [[themeMenu itemAtIndex:3].representedObject isEqual:@"Dracula"], @"each theme chooses itself");
    [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Night.plist"] error:NULL];
    [themeMenu.delegate menuNeedsUpdate:themeMenu];
    NSMutableArray *without = [expected mutableCopy]; [without removeObject:@"Night"];
    Check([Titles(themeMenu) isEqual:without], [NSString stringWithFormat:@"filled anew each time: %@", Titles(themeMenu)]);
    // The same themes: the menu is not changed, so the main menu is not looked at again.
    __block NSInteger changes = 0;
    id adds = [NSNotificationCenter.defaultCenter addObserverForName:NSMenuDidAddItemNotification object:themeMenu queue:nil usingBlock:^(NSNotification *n) { changes++; }];
    id removes = [NSNotificationCenter.defaultCenter addObserverForName:NSMenuDidRemoveItemNotification object:themeMenu queue:nil usingBlock:^(NSNotification *n) { changes++; }];
    NSMenuItem *kept = [themeMenu itemAtIndex:3];
    [themeMenu.delegate menuNeedsUpdate:themeMenu];
    Check(changes == 0 && [themeMenu itemAtIndex:3] == kept, @"opening the menu again with the same themes changes nothing");
    [NSNotificationCenter.defaultCenter removeObserver:adds]; [NSNotificationCenter.defaultCenter removeObserver:removes];
    NSApp.mainMenu = mainMenu;
    NSMenuToolbarItem *toolbarItem = TSWindowThemeToolbarItem();
    Check([toolbarItem.itemIdentifier isEqual:TSWindowThemeToolbarID] && toolbarItem.image != nil && toolbarItem.label.length, @"the toolbar item");
    [toolbarItem.menu.delegate menuNeedsUpdate:toolbarItem.menu];
    Check([Titles(toolbarItem.menu) isEqual:without], [NSString stringWithFormat:@"the toolbar menu is Source › Theme: %@", Titles(toolbarItem.menu)]);

    if (failures) { printf("%d failures\n", failures); return 1; }
    puts("PASS: window theme (own theme, Settings, rename and delete, menu items, own Appearance of the Preview, Theme menus)");
} return 0; }
'''

def check_resources():
    problems = []
    for nib in sorted((root / 'Resources/Interfaces').glob('*.lproj/MainMenu.nib/designable.nib')):
        s = nib.read_text(encoding='utf-8')
        font = s.find('identifier="TSShortcut.modifyFont:.4"')
        theme = s.find('identifier="TSShortcut.useDefaultTheme:.0"')
        edit = s.find('identifier="TSShortcut.editThemes:.0"')
        save = s.find('identifier="TSShortcut.saveSourcePosition:.0"')
        if not (0 <= font < theme < edit < save):
            problems.append(f'{nib.parent.parent.name}: Source › Theme after Font')
        part = s[theme:edit]
        if part.count('isSeparatorItem="YES"') != 2:
            problems.append(f'{nib.parent.parent.name}: two separators between Default Theme and Edit Themes')
        for compiled in nib.parent.glob('keyedobjects*.nib'):
            if b'useDefaultTheme:' not in compiled.read_bytes():
                problems.append(f'{compiled}: not compiled')
    # Edit Themes… opens the category of the sidebar that holds the themes.
    prefs = (root / 'Sources/Settings/TSPreferences.m').read_text(encoding='utf-8')
    body = prefs[prefs.index('- (void)showThemeSettings:(id)sender'):]
    body = body[:body.index('\n}\n')]
    chosen = re.search(r'selectCategoryIdentifier:(\w+)\]', body).group(1)
    sidebar = (root / 'Sources/Settings/TSSettingsCategoryList.m').read_text(encoding='utf-8')
    if chosen not in sidebar or 'catalog.appearance' not in (root / 'Sources/Settings/TSSettingsCatalogLayout.inc').read_text(encoding='utf-8') or chosen != 'TSSettingsCategoryAppearance':
        problems.append(f'Edit Themes… selects {chosen}, not the sidebar category of the themes')
    for strings in sorted((root / 'Resources/Interfaces').glob('*.lproj/ToolbarItems.strings')):
        if '"tiLabelTSWindowTheme"' not in strings.read_text(encoding='utf-8'):
            problems.append(f'{strings}: toolbar label')
    return problems

if not args.mutation:
    problems = check_resources()
    for p in problems: print('FAIL:', p)
    if problems: sys.exit(1)

with tempfile.TemporaryDirectory(prefix='texshop-window-theme-') as tmp:
    p = Path(tmp)
    (p / 'main.m').write_text(source, encoding='utf-8')
    (p / 'TSWindowTheme.m').write_text(theme_m, encoding='utf-8')
    (p / 'user-themes').mkdir()
    # The themes that come with TeXShop, where TSLibraryBundledPath looks beside a tool that is not an application.
    (p / 'TeXShop/Themes').mkdir(parents=True)
    # TeXShop's own copies that a theme of Settings that is not usable gives way to.
    (p / 'Themes').mkdir()
    for name in ('LiteTheme', 'DarkTheme'):
        subprocess.run(['plutil', '-convert', 'xml1', '-o', str(p / 'Themes' / f'{name}.plist'), '-'], check=True,
                       input=('{"Title": "%s (TeXShop\'s copy)", "EditorBackground": [0.5, 0.5, 0.5, 1]}' % name).encode())
    subprocess.run(['plutil', '-convert', 'xml1', '-o', str(p / 'TeXShop/Themes/Bundled.plist'), '-'], check=True,
                   input=b'{"Title": "Bundled (TeXShop)", "EditorBackground": [0.1, 0.2, 0.3, 1]}')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'), *include_args(root),
                    str(p / 'main.m'), str(p / 'TSWindowTheme.m'), str(root / 'Sources/Settings/TSThemeFileStore.m'),
                    str(root / 'Sources/App/TSLibraryRepair.m'), '-o', str(p / 'probe')], check=True)
    rc = subprocess.run([str(p / 'probe'), str(p / 'user-themes')], timeout=60, env={'TMPDIR': tmp, 'HOME': tmp, 'CFFIXED_USER_HOME': tmp, 'PATH': '/usr/bin:/bin'}).returncode
if args.mutation:
    print(f'mutation {args.mutation}: ' + ('detected' if rc else 'NOT detected'))
    sys.exit(0 if rc else 1)
sys.exit(rc)
