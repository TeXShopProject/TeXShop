#!/usr/bin/env python3
"""The Theme menus preview the theme they highlight, with production code and nothing on screen.

Builds the production TSWindowTheme.m (the delegate of the Theme menus) and TSDocument (WindowTheme) on a stand-in
document, opens nothing, and drives the delegate as AppKit does while a Theme menu (the toolbar item, or Source › Theme)
is open, and checks:
- highlighting a theme shows it in the document's windows at once (source colors, Experiment, the Appearance of the
  Preview as choosing it would give), without choosing it: the checked item stays the theme in use;
- Default Theme previews the themes of Settings; a separator, Edit Themes…, nothing highlighted, a disabled item and a
  theme that cannot be read show what the document had;
- closing the menu without a choice gives the document back exactly what it had (theme, colors, own Appearance);
- choosing an item after the menu closed (as AppKit sends it) commits it as before, whether the menu's restoring comes
  before or after the choice, with the Appearance that choosing it without a preview gives;
- nothing is written to the defaults while previewing.

--mutation NAME breaks a production line, and the checks must fail.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
color = (root / 'Sources/Editor/TSDocument-Color.m').read_text(encoding='utf-8')
window = (root / 'Sources/Editor/TSDocument-WindowTheme.m').read_text(encoding='utf-8')
theme_m = (root / 'Sources/Editor/TSWindowTheme.m').read_text(encoding='utf-8')

MUTATIONS = {
    # The menu closes without giving back what the document had.
    'close-keeps-preview': ('theme', '            [target endWindowThemePreview];\n        });\n', '        });\n'),
    # Choosing does not end the preview: the restoring after the menu closed takes the chosen theme away again.
    'choice-reverted': ('window', '    [self endWindowThemePreview];\n    NSDictionary *colors = title != nil', '    NSDictionary *colors = title != nil'),
    # A separator or Edit Themes… previews Default Theme instead of what the document had.
    'separator-previews-default': ('theme', '    else\n        [target endWindowThemePreview];\n', '    else\n        [target previewWindowTheme:nil];\n'),
    # The own Appearance of the Preview is not given back.
    'appearance-not-restored': ('window', '    [self showWindowTheme: before[TSWindowThemeBeforeTitle] colors: before[TSWindowThemeBeforeColors] previewAppearance: before[TSWindowThemeBeforeAppearance]];',
                                '    [self showWindowTheme: before[TSWindowThemeBeforeTitle] colors: before[TSWindowThemeBeforeColors] previewAppearance: self.ownPreviewAppearance];'),
    # Previewing writes the Appearance of Settings.
    'preview-writes-defaults': ('window', '    [self showWindowTheme: title colors: colors previewAppearance: appearance];\n}',
                                '    [SUD setInteger: appearance.integerValue forKey: TSPreviewAppearanceModeKey];\n    [self showWindowTheme: title colors: colors previewAppearance: appearance];\n}'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    texts = {'window': window, 'theme': theme_m}
    assert texts[which].count(old) == 1, args.mutation
    texts[which] = texts[which].replace(old, new)
    window, theme_m = texts['window'], texts['theme']

methods = window[window.index('- (NSDictionary *) themeColorsForDark: (BOOL)dark'):window.rindex('@end')]
before_preview = window[window.index('static char TSWindowThemeBeforePreviewKey'):window.index('@implementation TSDocument (WindowTheme)')]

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
@interface TSColorSupport : NSObject
+ (instancetype)sharedInstance;
- (void)initializeColors;
@end
@implementation TSColorSupport
+ (instancetype)sharedInstance { static id shared; if (!shared) shared = [self new]; return shared; }
- (void)initializeColors {}
@end
BOOL atLeastMojave = YES;
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static NSWindow *KeyWindow;
static NSWindow *TSTestKeyWindow(id self, SEL _cmd) { return KeyWindow; }
// The document of the window with the keyboard gets the action of the Theme menus.
static id Target;
static id TSTestTarget(id self, SEL _cmd, SEL action, id to, id from) { return action == @selector(chooseWindowTheme:) ? Target : nil; }
// Every write of the defaults is counted.
static NSInteger Writes;
static IMP SetObject, RemoveObject;
static void TSTestSetObject(id self, SEL _cmd, id value, NSString *key) { Writes++; ((void (*)(id, SEL, id, NSString *))SetObject)(self, _cmd, value, key); }
static void TSTestRemoveObject(id self, SEL _cmd, NSString *key) { Writes++; ((void (*)(id, SEL, NSString *))RemoveObject)(self, _cmd, key); }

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
// The image view of the window of a picture.
@interface MyPDFView : Experiment
- (void)updateImageAppearance;
@end
@implementation MyPDFView
- (void)updateImageAppearance { self.appearances++; }
@end

''' + before_preview + r'''
@interface Document : NSObject <TSWindowThemePreviewing> {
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
- (NSDictionary *)themeColorsForDark:(BOOL)dark;
- (void)updateExperimentThemeColors;
- (NSInteger)previewAppearanceMode;
- (void)choosePreviewAppearance:(NSInteger)mode;
@end
@implementation Document
- (void)changeColorsUsingDictionary:(NSDictionary *)d { self.applied = d; self.applications++; }
- (id)pdfView { return self.imageView; }
''' + methods + r'''
@end

static NSDictionary *Theme(NSString *title) { return @{@"Title": title, @"EditorBackground": @[@0.1, @0.2, @0.3, @1]}; }
static void Write(NSString *dir, NSString *title, NSDictionary *colors) {
    [colors writeToFile:[[dir stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"] atomically:YES];
}
static NSMenuItem *Find(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) if ([item.title isEqual:title]) return item;
    return nil;
}
// What AppKit leaves for later in the main run loop, as the restoring after the menu closed.
static void Drain(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
static NSString *Shown(Document *doc) { return doc.applied[@"Title"]; }

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(keyWindow)), (IMP)TSTestKeyWindow);
    method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(targetForAction:to:from:)), (IMP)TSTestTarget);
    SetObject = method_setImplementation(class_getInstanceMethod(TSMemoryDefaults.class, @selector(setObject:forKey:)), (IMP)TSTestSetObject);
    RemoveObject = method_setImplementation(class_getInstanceMethod(TSMemoryDefaults.class, @selector(removeObjectForKey:)), (IMP)TSTestRemoveObject);
    NSString *dir = [NSString stringWithUTF8String:argv[1]];
    ColorPath = dir;
    liteColors = @{@"Title": @"LiteTheme"};
    darkColors = @{@"Title": @"DarkTheme"};
    Write(dir, @"LiteTheme", liteColors); Write(dir, @"DarkTheme", darkColors);
    Write(dir, @"Dracula", Theme(@"Dracula")); Write(dir, @"Solarized", Theme(@"Solarized")); Write(dir, @"Gone", Theme(@"Gone"));

    Document *doc = [Document new];
    doc->textView1 = [[NSTextView alloc] initWithFrame:NSZeroRect];
    doc->textWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    doc->scrapTextView = [Experiment new]; doc->scrapPDFKitView = [Experiment new];
    doc.experimentConsole = [Experiment new]; doc.experimentConsole.isWindowLoaded = YES;
    doc.myPDFKitView = [Experiment new]; doc.myPDFKitView2 = [Experiment new]; doc.imageView = [MyPDFView new];
    [SUD setInteger:TSPreviewAppearanceLight forKey:TSPreviewAppearanceModeKey];
    KeyWindow = doc->textWindow;
    Target = doc;

    // The toolbar item's menu, as it is when it opens.
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenu *sourceMenu = [[NSMenu alloc] initWithTitle:@"Source"];
    [mainMenu addItemWithTitle:@"Source" action:NULL keyEquivalent:@""].submenu = sourceMenu;
    NSMenu *themeMenu = [[NSMenu alloc] initWithTitle:@"Theme"];
    [sourceMenu addItemWithTitle:@"Theme" action:NULL keyEquivalent:@""].submenu = themeMenu;
    [themeMenu addItemWithTitle:@"Default Theme" action:@selector(useDefaultTheme:) keyEquivalent:@""];
    [themeMenu addItem:NSMenuItem.separatorItem]; [themeMenu addItem:NSMenuItem.separatorItem];
    [themeMenu addItemWithTitle:@"Edit Themes…" action:NSSelectorFromString(@"editThemes:") keyEquivalent:@""];
    TSWindowThemeInstallInMainMenu(mainMenu);
    NSApp.mainMenu = mainMenu;
    NSMenu *menu = TSWindowThemeToolbarItem().menu;
    id<NSMenuDelegate> delegate = menu.delegate;
    [delegate menuNeedsUpdate:menu];
    NSMenuItem *standard = Find(menu, @"Default Theme"), *dracula = Find(menu, @"Dracula"), *solarized = Find(menu, @"Solarized"), *gone = Find(menu, @"Gone");
    NSMenuItem *separator = [menu itemAtIndex:1], *edit = Find(menu, @"Edit Themes…");
    Check(standard && dracula && solarized && gone && separator.isSeparatorItem && edit, @"the toolbar menu lists Default Theme, the themes and Edit Themes…");
    Check(delegate == themeMenu.delegate && [delegate respondsToSelector:@selector(menu:willHighlightItem:)] && [delegate respondsToSelector:@selector(menuDidClose:)],
          @"both Theme menus have the delegate that previews");
    void (^highlight)(NSMenuItem *) = ^(NSMenuItem *item) { [delegate menu:menu willHighlightItem:item]; };
    void (^close)(void) = ^{ [delegate menuDidClose:menu]; };

    // A document with a theme of its own and its own Appearance of the Preview.
    [doc chooseWindowTheme:dracula];
    [doc choosePreviewAppearance:TSPreviewAppearanceDark];
    NSDictionary *chosenColors = doc.windowThemeColors;
    Check([doc.windowThemeTitle isEqual:@"Dracula"] && [Shown(doc) isEqual:@"Dracula"] && [doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceDark)], @"the document starts with Dracula, Preview Dark");
    NSInteger writes = Writes;

    // Highlighting shows the theme at once.
    highlight(nil);
    Check([Shown(doc) isEqual:@"Dracula"], @"the menu opening with nothing highlighted changes nothing");
    NSInteger experiment = doc->scrapTextView.updates;
    highlight(solarized);
    Check([Shown(doc) isEqual:@"Solarized"] && [[doc themeColorsForDark:YES][@"Title"] isEqual:@"Solarized"], @"highlighting Solarized shows it in the source at once");
    Check(doc->scrapTextView.updates > experiment, @"Experiment shows it too");
    Check([doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceDark)], @"another theme keeps the own Appearance, as choosing it would");
    [doc validateWindowThemeItem:dracula]; [doc validateWindowThemeItem:solarized];
    Check(dracula.state == NSControlStateValueOn && solarized.state == NSControlStateValueOff, @"the theme in use stays checked while another is previewed");
    NSInteger appearances = doc.myPDFKitView.appearances;
    highlight(standard);
    Check([Shown(doc) isEqual:@"LiteTheme"] && doc.windowThemeColors == nil, @"highlighting Default Theme shows the theme of Settings");
    Check(doc.ownPreviewAppearance == nil && doc.previewAppearanceMode == TSPreviewAppearanceLight && doc.myPDFKitView.appearances > appearances,
          @"Default Theme shows the Preview with the Appearance of Settings");
    highlight(solarized);
    Check([Shown(doc) isEqual:@"Solarized"] && [doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceDark)], @"back on Solarized after Default Theme: the Appearance it had, not that of Settings");
    highlight(separator);
    Check([Shown(doc) isEqual:@"Dracula"] && [doc.windowThemeTitle isEqual:@"Dracula"], @"a separator shows what the document had");
    highlight(solarized); highlight(edit);
    Check([Shown(doc) isEqual:@"Dracula"], @"Edit Themes… shows what the document had");
    highlight(solarized); highlight(nil);
    Check([Shown(doc) isEqual:@"Dracula"], @"nothing highlighted (the pointer outside) shows what the document had");
    [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"Gone.plist"] error:NULL];
    highlight(solarized); highlight(gone);
    Check([Shown(doc) isEqual:@"Dracula"], @"a theme that cannot be read shows what the document had");
    solarized.enabled = NO;
    highlight(solarized);
    Check([Shown(doc) isEqual:@"Dracula"], @"a disabled item is not previewed");
    solarized.enabled = YES;
    highlight(standard);
    Check(Writes == writes, [NSString stringWithFormat:@"no defaults are written while previewing (%ld)", (long)(Writes - writes)]);

    // Closing without a choice gives back exactly what the document had.
    appearances = doc.myPDFKitView.appearances;
    close();
    Drain();
    Check([doc.windowThemeTitle isEqual:@"Dracula"] && doc.windowThemeColors == chosenColors && [Shown(doc) isEqual:@"Dracula"], @"closing without a choice gives back the theme");
    Check([doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceDark)] && doc.myPDFKitView.appearances > appearances, @"and the own Appearance of the Preview, shown again");
    Check(Writes == writes, @"no defaults are written by closing either");
    NSInteger applications = doc.applications;
    highlight(nil); close(); Drain();
    Check(doc.applications == applications, @"opening and closing the menu without highlighting a theme leaves the document alone");

    // Choosing: AppKit sends the action after the menu closed.
    highlight(standard); highlight(solarized);
    close();
    [doc chooseWindowTheme:solarized];
    Drain();
    Check([doc.windowThemeTitle isEqual:@"Solarized"] && [Shown(doc) isEqual:@"Solarized"], @"a theme chosen is kept after the menu closed");
    Check([doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceDark)], @"with the own Appearance that choosing it without a preview gives");
    [doc validateWindowThemeItem:solarized];
    Check(solarized.state == NSControlStateValueOn, @"the chosen theme is checked");
    // The restoring may also come before the choice.
    highlight(dracula); close(); Drain();
    Check([Shown(doc) isEqual:@"Solarized"], @"closed without a choice: Solarized again");
    highlight(standard); close(); Drain(); [doc useDefaultTheme:standard];
    Check(doc.windowThemeTitle == nil && [Shown(doc) isEqual:@"LiteTheme"] && doc.ownPreviewAppearance == nil, @"Default Theme chosen after the restoring is kept");

    // A document that follows Settings: previewing a theme starts its own Appearance from Settings, and closing gives it up.
    writes = Writes;
    highlight(dracula);
    Check([Shown(doc) isEqual:@"Dracula"] && [doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceLight)], @"a document without its own theme previews Dracula with the Appearance of Settings");
    close(); Drain();
    Check(doc.windowThemeTitle == nil && doc.windowThemeColors == nil && doc.ownPreviewAppearance == nil && [Shown(doc) isEqual:@"LiteTheme"], @"and goes back to the themes of Settings");
    highlight(dracula); close(); [doc chooseWindowTheme:dracula]; Drain();
    Check([doc.windowThemeTitle isEqual:@"Dracula"] && [Shown(doc) isEqual:@"Dracula"] && [doc.ownPreviewAppearance isEqual:@(TSPreviewAppearanceLight)], @"choosing the previewed theme commits it");
    Check(Writes == writes, @"no defaults are written by previewing or choosing a theme");

    if (failures) { printf("%d failures\n", failures); return 1; }
    puts("PASS: window theme preview (highlight shows, close restores, choice commits, separators and Default Theme, no defaults written)");
} return 0; }
'''

with tempfile.TemporaryDirectory(prefix='texshop-window-theme-preview-') as tmp:
    p = Path(tmp)
    (p / 'main.m').write_text(source, encoding='utf-8')
    (p / 'TSWindowTheme.m').write_text(theme_m, encoding='utf-8')
    (p / 'user-themes').mkdir()
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'), *include_args(root),
                    str(p / 'main.m'), str(p / 'TSWindowTheme.m'), str(root / 'Sources/Settings/TSThemeFileStore.m'),
                    str(root / 'Sources/App/TSLibraryRepair.m'), '-o', str(p / 'probe')], check=True)
    rc = subprocess.run([str(p / 'probe'), str(p / 'user-themes')], timeout=60, env={'TMPDIR': tmp, 'HOME': tmp, 'CFFIXED_USER_HOME': tmp, 'PATH': '/usr/bin:/bin'}).returncode
if args.mutation:
    print(f'mutation {args.mutation}: ' + ('detected' if rc else 'NOT detected'))
    sys.exit(0 if rc else 1)
sys.exit(rc)
