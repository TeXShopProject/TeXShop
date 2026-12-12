// SPDX-License-Identifier: GPL-2.0-or-later
// Settings › Themes: the Quick Look of a theme (TSSettingsThemeList.m, TSSettingsThemePreview.m), with what Settings
// gives it (-themeListStyleForColors: of TSPreferences-Color.m, and the style of a theme of TSAppDelegate.m,
// "Advanced Find field style") and what Settings does with the list's choices and renames
// and on coming back to TeXShop (the class Settings), all compiled unchanged. Built by
// Tests/run-theme-quick-look.py. The list stands in a window that is never put on screen, the popover is never
// shown (NSPopover's own method that shows it is replaced by one that notes what was asked), views are drawn into
// bitmaps, and the defaults stay in memory.
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSFontSupport.h"
#import "TSColorSupport.h"
#import "TSSyntaxColorScheme.h"
#import "TSSyntaxTeXOptions.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSPreferenceEffects.h"
#import "TSPreferenceKey.h"
#import "TSSourceScannerOptions.h"
#import "TSSyntaxTeXScanner.h"
#import "TSSyntaxHighlighter.h"
#import "TSThemeAlpha.h"
#import "TSSettingsThemeList.h"
#import "TSSettingsThemePreview.h"
#import "TSThemeFileStore.h"
#import "TSThemeSystemColor.h"
#import "TSWindowTheme.h"
#import "TSLayoutManager.h"
#import "TSInvisibleCharacters.h"
#import "globals.h"
#include <stdlib.h>
#include <stdio.h>

#define CHECK(condition, ...) do { if (!(condition)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, [NSString stringWithFormat:__VA_ARGS__].UTF8String); exit(1); } } while (0)

#include "ThemeQuickLookStyle.inc"

@interface Owner : NSObject <TSSettingsThemeListOwner>
@property (copy) NSString *editingThemeTitle, *lightThemeTitle, *darkThemeTitle;
@property NSWindow *window;
@property NSMutableArray<NSString *> *chosen;
/// The changes of names Settings was told of, "old -> new".
@property NSMutableArray<NSString *> *changes;
/// How many errors the list asked Settings to show.
@property NSUInteger errors;
@end
@implementation Owner
- (NSWindow *)themeListWindow { return self.window; }
- (NSDictionary *)newThemeColors { return nil; }
- (void)themeListDidChooseTitle:(NSString *)title { self.editingThemeTitle = title; [self.chosen addObject:title ?: @"(none)"]; }
- (void)themeListDidChangeTitle:(NSString *)oldTitle to:(NSString *)newTitle
{
    [self.changes addObject:[NSString stringWithFormat:@"%@ -> %@", oldTitle, newTitle]];
    if (oldTitle != nil && [self.editingThemeTitle isEqual:oldTitle]) self.editingThemeTitle = newTitle;
}
- (void)themeListShowError:(NSString *)message { self.errors++; }
#include "ThemeQuickLookOwner.inc"
@end

// Settings as TSPreferences-Color.m has it for the list, compiled unchanged: the theme chosen in the list is read to be
// edited (one gone or that cannot be read is handed back to the list, which says so and edits another), renames
// follow into the themes of Light and Dark Mode (kept in the defaults, in memory), and coming back to TeXShop reads the
// folder again. The color wells, the documents and the window of Settings are left out.
@interface SettingsWindowState : NSObject
@property BOOL visible, miniaturized;
@end
@implementation SettingsWindowState
@end

@interface Settings : NSObject <TSSettingsThemeListOwner> {
@public
    NSMutableDictionary *EditingColors;
    NSPopUpButton *LiteStyle, *DarkStyle;
    SettingsWindowState *_prefsWindow;
}
@property (copy) NSString *editingThemeTitle;
@property (copy) NSDictionary *lastSavedEditingColors;
@property (weak) TSSettingsThemeList *themeList;
@property TSThemeFileStore *store;
@property NSWindow *window;
/// What the list told Settings, in order: "choose X", "rename X -> Y" and "error".
@property NSMutableArray<NSString *> *told;
@property NSUInteger errors;
@end
@implementation Settings
- (instancetype)init
{
    if ((self = [super init])) {
        LiteStyle = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        DarkStyle = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        _prefsWindow = [SettingsWindowState new];
        _told = [NSMutableArray array];
    }
    return self;
}
- (NSWindow *)themeListWindow { return self.window; }
- (NSDictionary *)newThemeColors { return nil; }
- (TSThemeFileStore *)themeStore { return self.store; }
- (BOOL)settingsWindowIsDark { return NO; }
- (void)deactivatePreferenceColorWells {}
- (void)FillInColorWells {}
- (void)applyEffectsForPreferenceKeys:(NSSet<NSString *> *)keys {}
- (void)themeListShowError:(NSString *)message { self.errors++; [self.told addObject:@"error"]; }
#include "ThemeQuickLookOwner.inc"
#include "ThemeQuickLookSettings.inc"
@end

// Settings that notes what the list tells it.
@interface ToldSettings : Settings
@end
@implementation ToldSettings
- (void)themeListDidChooseTitle:(NSString *)title
{
    [self.told addObject:[@"choose " stringByAppendingString:title ?: @"(none)"]];
    [super themeListDidChooseTitle:title];
}
- (void)themeListDidChangeTitle:(NSString *)oldTitle to:(NSString *)newTitle
{
    [self.told addObject:[NSString stringWithFormat:@"rename %@ -> %@", oldTitle, newTitle]];
    [super themeListDidChangeTitle:oldTitle to:newTitle];
}
@end

// An owner as before Quick Look: it gives no style.
@interface PlainOwner : NSObject <TSSettingsThemeListOwner>
@end
@implementation PlainOwner
- (NSWindow *)themeListWindow { return nil; }
- (NSString *)editingThemeTitle { return nil; }
- (NSString *)lightThemeTitle { return nil; }
- (NSString *)darkThemeTitle { return nil; }
- (NSDictionary *)newThemeColors { return nil; }
- (void)themeListDidChooseTitle:(NSString *)title {}
- (void)themeListDidChangeTitle:(NSString *)oldTitle to:(NSString *)newTitle {}
- (void)themeListShowError:(NSString *)message {}
@end

// A view that fills itself with the window's background, or with a color given, under the list and the samples. It
// notes the keys that the list left to the next responder, and they end here.
static NSMutableArray<NSString *> *keysLeft;
@interface Backdrop : NSView
@property NSColor *fill;
@end
@implementation Backdrop
- (void)drawRect:(NSRect)rect { [self.fill ?: NSColor.windowBackgroundColor setFill]; NSRectFill(rect); }
- (void)keyDown:(NSEvent *)event { [keysLeft addObject:event.characters ?: @""]; }
@end

static NSDictionary<NSString *, NSString *> *strings;
static NSString *Text(NSString *key) { return strings[key] ?: key; }

static BOOL Same(NSColor *a, NSColor *b, CGFloat tolerance)
{
    NSColor *x = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace], *y = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return x && y && fabs(x.redComponent - y.redComponent) < tolerance && fabs(x.greenComponent - y.greenComponent) < tolerance
        && fabs(x.blueComponent - y.blueComponent) < tolerance && fabs(x.alphaComponent - y.alphaComponent) < tolerance;
}

// A color of a theme file, opaque.
static NSColor *Opaque(NSDictionary *theme, NSString *key)
{
    NSArray<NSNumber *> *rgb = theme[key];
    return rgb.count >= 3 ? [NSColor colorWithRed:rgb[0].doubleValue green:rgb[1].doubleValue blue:rgb[2].doubleValue alpha:1] : nil;
}

static NSDictionary *Theme(NSString *folder, NSString *title)
{
    NSDictionary *theme = [NSDictionary dictionaryWithContentsOfFile:[[folder stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"]];
    CHECK(theme != nil, @"theme %@ in %@", title, folder);
    return theme;
}

static NSUInteger At(NSString *part)
{
    NSRange range = [TSSettingsThemePreview.sampleText rangeOfString:part];
    CHECK(range.location != NSNotFound, @"the sample has %@", part);
    return range.location;
}

static NSColor *Foreground(NSTextView *view, NSUInteger index)
{
    return [view.layoutManager temporaryAttribute:NSForegroundColorAttributeName atCharacterIndex:index effectiveRange:NULL];
}

static NSColor *Background(NSTextView *view, NSUInteger index)
{
    return [view.layoutManager temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:index effectiveRange:NULL];
}

// A view drawn into an sRGB bitmap of `scale` pixels a point, in the appearance it has or is given. Nothing is put on
// screen.
static NSBitmapImageRep *Bitmap(NSView *view, CGFloat scale)
{
    NSRect bounds = view.bounds;
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)ceil(NSWidth(bounds) * scale)
                                                                       pixelsHigh:(NSInteger)ceil(NSHeight(bounds) * scale) bitsPerSample:8 samplesPerPixel:4
                                                                         hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    bitmap = [bitmap bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
    CHECK(bitmap != nil && bitmap.colorSpace == NSColorSpace.sRGBColorSpace, @"an sRGB bitmap");
    bitmap.size = bounds.size;
    [view cacheDisplayInRect:bounds toBitmapImageRep:bitmap];
    return bitmap;
}

// The content of a window that is not on screen, drawn into a bitmap: the window draws itself first, into its own
// store, so that what its layers draw (the selection of a row) is there.
static NSBitmapImageRep *WindowBitmap(NSWindow *window, CGFloat scale)
{
    [window.contentView layoutSubtreeIfNeeded];
    [window display];
    CHECK(!window.visible, @"the window of the test is not on screen");
    return Bitmap(window.contentView, scale);
}

static void WritePNG(NSBitmapImageRep *bitmap, NSString *path)
{
    NSData *data = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CHECK([data writeToFile:path atomically:YES], @"write %@", path);
}

// The color at a point of a view (its own coordinates) in a bitmap of the view.
static NSColor *Pixel(NSBitmapImageRep *bitmap, NSView *view, NSPoint point, CGFloat scale)
{
    CGFloat y = view.isFlipped ? point.y : NSHeight(view.bounds) - point.y;
    NSUInteger pixel[4] = {0, 0, 0, 0};
    [bitmap getPixel:pixel atX:(NSInteger)floor(point.x * scale) y:(NSInteger)floor(y * scale)];
    return [NSColor colorWithSRGBRed:pixel[0] / 255.0 green:pixel[1] / 255.0 blue:pixel[2] / 255.0 alpha:1];
}

static NSButton *Eye(TSSettingsThemeList *list, NSString *title)
{
    NSUInteger row = [list.titles indexOfObject:title];
    if (row == NSNotFound) return nil;
    NSTableCellView *cell = [list.tableView viewAtColumn:0 row:(NSInteger)row makeIfNecessary:YES];
    NSString *identifier = [@"settings.theme-list.quicklook." stringByAppendingString:title];
    for (NSView *child in cell.subviews)
        if ([child isKindOfClass:NSButton.class] && [child.identifier isEqual:identifier]) return (NSButton *)child;
    return nil;
}

static NSArray<NSString *> *Marks(TSSettingsThemeList *list, NSString *title)
{
    NSTableCellView *cell = [list.tableView viewAtColumn:0 row:(NSInteger)[list.titles indexOfObject:title] makeIfNecessary:YES];
    NSMutableArray<NSString *> *marks = [NSMutableArray array];
    for (NSView *child in cell.subviews)
        if ([child isKindOfClass:NSStackView.class])
            for (NSView *mark in ((NSStackView *)child).arrangedSubviews) [marks addObject:mark.toolTip ?: @""];
    return marks;
}

static void Click(NSButton *eye)
{
    CHECK(eye != nil && eye.target != nil && eye.action != NULL, @"the eye has its action");
    [NSApp sendAction:eye.action to:eye.target from:eye];
}

static NSEvent *Key(NSWindow *window, NSString *characters, unsigned short code, NSEventModifierFlags flags, BOOL repeat)
{
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime
                        windowNumber:window.windowNumber context:nil characters:characters charactersIgnoringModifiers:characters isARepeat:repeat keyCode:code];
}

static NSEvent *Space(NSWindow *window) { return Key(window, @" ", 49, 0, NO); }
static NSEvent *Escape(NSWindow *window) { return Key(window, @"\e", 53, 0, NO); }
static NSEvent *FunctionKey(NSWindow *window, unichar c, unsigned short code)
{
    return Key(window, [NSString stringWithCharacters:&c length:1], code, NSEventModifierFlagFunction, NO);
}
static NSEvent *Arrow(NSWindow *window, BOOL down)
{
    unichar c = down ? NSDownArrowFunctionKey : NSUpArrowFunctionKey;
    return Key(window, [NSString stringWithCharacters:&c length:1], down ? 125 : 126, NSEventModifierFlagNumericPad | NSEventModifierFlagFunction, NO);
}

// NSTableView's own scrollRowToVisible:, counted while it is replaced: the theme list must not go back to it.
static NSUInteger systemRowScrolls;
static IMP systemScrollRowToVisible;
static void CountedScrollRowToVisible(NSTableView *table, SEL selector, NSInteger row)
{
    systemRowScrolls++;
    ((void (*)(id, SEL, NSInteger))systemScrollRowToVisible)(table, selector, row);
}

static void CountSystemRowScrolls(BOOL count)
{
    Method method = class_getInstanceMethod(NSTableView.class, @selector(scrollRowToVisible:));
    CHECK(method != NULL, @"NSTableView scrolls to a row");
    if (count) {
        systemRowScrolls = 0;
        systemScrollRowToVisible = method_setImplementation(method, (IMP)CountedScrollRowToVisible);
    } else {
        method_setImplementation(method, systemScrollRowToVisible);
    }
}

static NSEvent *HeldArrow(NSWindow *window, BOOL down)
{
    unichar c = down ? NSDownArrowFunctionKey : NSUpArrowFunctionKey;
    return Key(window, [NSString stringWithCharacters:&c length:1], down ? 125 : 126, NSEventModifierFlagNumericPad | NSEventModifierFlagFunction, YES);
}

// Makes a press or a release of the mouse button the application's current event, without sending it anywhere.
static NSEvent *Mouse(NSEventType type, NSInteger number)
{
    NSEvent *event = [NSEvent mouseEventWithType:type location:NSZeroPoint modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:0
                                         context:nil eventNumber:number clickCount:1 pressure:type == NSEventTypeLeftMouseDown ? 1 : 0];
    [NSApp postEvent:event atStart:YES];
    NSEvent *current = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp untilDate:[NSDate dateWithTimeIntervalSinceNow:5]
                                             inMode:NSDefaultRunLoopMode dequeue:YES];
    CHECK(current != nil && NSApp.currentEvent == current && current.type == type && current.eventNumber == number, @"the harness makes a mouse event current");
    return current;
}

static NSWindow *Host(NSView *view, CGFloat width, NSAppearance *appearance)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width + 40, 320) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    window.appearance = appearance;
    Backdrop *backdrop = [[Backdrop alloc] initWithFrame:NSMakeRect(0, 0, width + 40, 320)];
    // Layer-backed, as on screen: the selection of a row is drawn so.
    backdrop.wantsLayer = YES;
    window.contentView = backdrop;
    [backdrop addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:backdrop.leadingAnchor constant:20],
        [view.trailingAnchor constraintEqualToAnchor:backdrop.trailingAnchor constant:-20],
        [view.topAnchor constraintEqualToAnchor:backdrop.topAnchor constant:20],
    ]];
    [backdrop layoutSubtreeIfNeeded];
    return window;
}

static TSSettingsThemeList *List(NSString *folder, NSString *bundled, id<TSSettingsThemeListOwner> owner)
{
    TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:folder isDirectory:YES]];
    return [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:bundled isDirectory:YES] owner:owner
                                                 text:^NSString *(NSString *key) { return Text(key); }];
}

// What NSPopover was last asked to show. The preview asks NSPopover itself, whose method is replaced here by one that
// notes the request and puts nothing on screen.
static NSUInteger presented;
static NSPopover *presentedPopover;
static NSRect presentedRect;
static NSView *presentedView;
static NSRectEdge presentedEdge;

static void NotePopover(NSPopover *popover, SEL selector, NSRect rect, NSView *view, NSRectEdge edge)
{
    presented++;
    presentedPopover = popover;
    presentedRect = rect;
    presentedView = view;
    presentedEdge = edge;
}

static void RecordPopovers(void)
{
    Method show = class_getInstanceMethod(NSPopover.class, @selector(showRelativeToRect:ofView:preferredEdge:));
    CHECK(show != NULL, @"NSPopover has the method that shows it");
    method_setImplementation(show, (IMP)NotePopover);
}

// Selects the row of `title`, as a click on its name does.
static void SelectTitle(TSSettingsThemeList *list, NSString *title)
{
    NSUInteger row = [list.titles indexOfObject:title];
    CHECK(row != NSNotFound, @"%@ is in the list: %@", title, list.titles);
    [list.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [list.tableView scrollRowToVisible:(NSInteger)row];
}

static NSRect RowRect(TSSettingsThemeList *list, NSString *title)
{
    NSTableView *table = list.tableView;
    NSRect row = [table rectOfRow:(NSInteger)[list.titles indexOfObject:title]];
    CGFloat inset = table.effectiveStyle == NSTableViewStyleInset ? 10 : 0;
    return NSIntersectionRect(NSInsetRect(row, inset, 0), table.visibleRect);
}

// The sample in the content of a popover: directly in it, or in the scroll view that holds it when it is larger than
// the room beside its row.
static NSTextView *_Nullable SampleIn(NSView *content)
{
    NSView *_Nullable view = content.subviews.firstObject;
    if ([view isKindOfClass:NSScrollView.class]) view = ((NSScrollView *)view).documentView;
    return [view isKindOfClass:NSTextView.class] ? (NSTextView *)view : nil;
}

// The sample shown is that of `title`, beside its row.
static void CheckShown(TSSettingsThemeList *list, NSString *title, NSString *when)
{
    TSSettingsThemePreview *preview = list.preview;
    CHECK([preview.shownTitle isEqual:title], @"%@: the sample of %@ is shown, not of %@", when, title, preview.shownTitle);
    CHECK(preview.popover != nil && presentedPopover == preview.popover && presentedView == list.tableView && presentedEdge == NSRectEdgeMaxX,
          @"%@: the popover is asked for at the trailing side of the table", when);
    CHECK(NSEqualRects(presentedRect, RowRect(list, title)) && NSHeight(presentedRect) > 0 && NSContainsRect(list.tableView.visibleRect, presentedRect),
          @"%@: beside the row of %@ where it is in view: %@, row %@, in view %@", when, title, NSStringFromRect(presentedRect),
          NSStringFromRect(RowRect(list, title)), NSStringFromRect(list.tableView.visibleRect));
    NSView *content = preview.popover.contentViewController.view;
    NSTextView *sample = preview.shownSample;
    // The sample fills the popover, or, larger than the room, it scrolls in a scroll view that fills it.
    NSScrollView *_Nullable scroll = [content.subviews.firstObject isKindOfClass:NSScrollView.class] ? content.subviews.firstObject : nil;
    NSView *holder = scroll ?: sample;
    [scroll tile];
    NSSize clip = scroll.contentView.bounds.size;
    CHECK(sample != nil && SampleIn(content) == sample && content.subviews.count == 1 && NSEqualRects(holder.frame, content.bounds)
          && (scroll == nil || (scroll.documentView == sample && NSWidth(sample.frame) >= clip.width - 1 && NSHeight(sample.frame) >= clip.height - 1
                                && (NSWidth(sample.frame) > clip.width || NSHeight(sample.frame) > clip.height)))
          && [sample.string isEqual:TSSettingsThemePreview.sampleText] && NSEqualSizes(preview.popover.contentSize, content.bounds.size)
          && preview.popover.behavior == NSPopoverBehaviorTransient && preview.popover.delegate == preview && !preview.popover.shown,
          @"%@: the popover holds the sample at its size, or scrolling where it is larger, and closes at a click elsewhere: %@ in %@ (%@ in view)", when,
          NSStringFromSize(sample.frame.size), NSStringFromSize(content.bounds.size), NSStringFromSize(clip));
}

static void CheckClosed(TSSettingsThemeList *list, NSString *when)
{
    CHECK(list.preview.shownTitle == nil && list.preview.popover == nil && list.preview.shownSample == nil, @"%@: no sample is shown (%@)", when, list.preview.shownTitle);
}

#pragma mark The sample

static void SetDefaults(void)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:YES forKey:SyntaxColoringEnabledKey];
    [defaults setBool:YES forKey:SyntaxColorEntryLineKey];
    [defaults setBool:NO forKey:BlockCursorKey];
    [defaults setBool:YES forKey:IndexColorStartKey];
    [defaults setBool:YES forKey:SyntaxColorFootnoteKey];
    [defaults setBool:YES forKey:CheckBraceEnabledKey];
    [defaults setBool:YES forKey:HighlightContentEnabledKey];
    [defaults setBool:NO forKey:expl3SyntaxColoringKey];
    [defaults setBool:NO forKey:HighlightFullwidthSymbolsKey];
    [defaults setBool:NO forKey:MakeatletterEnabledKey];
    [defaults setObject:[NSArchiver archivedDataWithRootObject:[NSFont fontWithName:@"Menlo-Regular" size:12]] forKey:DocumentFontKey];
    [defaults setBool:NO forKey:TSTeXAwareSpellCheckingKey];
    [defaults setBool:NO forKey:TurnOffParameterSpellCheckKey];
    [defaults setBool:NO forKey:TurnOffCommandSpellCheckKey];
    [defaults setBool:NO forKey:TurnOffCommentSpellCheckKey];
    [defaults setBool:NO forKey:ExceptionListExcludesParametersKey];
    // The commands whose arguments the older spelling settings check or leave out, some of the application's.
    commandsToSpellCheck = @[@"\\emph", @"\\verbatim"];
    commandsNotToSpellCheck = @[@"\\label", @"\\documentclass", @"\\usepackage", @"\\begin", @"\\end", @"\\cite"];
    userCommandsToSpellCheck = nil;
    userCommandsNotToSpellCheck = nil;
    g_texChar = '\\';
}

// The fullwidth letters of the sample have the foreground and the background the theme gives such characters, whatever
// the setting for them; with neither, they are as other text.
static void CheckFullwidth(NSTextView *view, NSDictionary *theme, BOOL dark, NSString *when)
{
    NSDictionary *attributes = [[[TSSyntaxColorScheme alloc] initWithTheme:theme dark:dark] attributesForRole:TSSyntaxRoleFullwidthSymbol];
    NSUInteger letters = At(@"\uFF21\uFF22\uFF23");
    NSColor *foreground = attributes[NSForegroundColorAttributeName], *background = attributes[NSBackgroundColorAttributeName];
    for (NSUInteger letter = letters; letter < letters + 3; letter++) {
        CHECK(foreground == nil ? Foreground(view, letter) == nil : Same(Foreground(view, letter), foreground, .002),
              @"%@: the fullwidth letter %lu in the theme's color for it (%@): %@", when, (unsigned long)(letter - letters), foreground, Foreground(view, letter));
        CHECK(background == nil ? Background(view, letter) == nil : Same(Background(view, letter), background, .002),
              @"%@: the fullwidth letter %lu on the theme's background for it (%@): %@", when, (unsigned long)(letter - letters), background, Background(view, letter));
    }
    CHECK(Foreground(view, letters + 3) == nil && Background(view, letters + 3) == nil && Foreground(view, letters - 1) == nil && Background(view, letters - 1) == nil,
          @"%@: the text around them as other text", when);
}

static CGFloat Contrast(NSColor *a, NSColor *b);

@interface NSDictionary (ThemeQuickLook)
- (NSDictionary *)dictionaryByAddingEntries:(NSDictionary *)entries;
@end
@implementation NSDictionary (ThemeQuickLook)
- (NSDictionary *)dictionaryByAddingEntries:(NSDictionary *)entries
{
    NSMutableDictionary *all = [self mutableCopy];
    [all addEntriesFromDictionary:entries];
    return all;
}
@end

// The text on the mark of a reverse sync, as the source gives it: black or white, whichever reads on the mark (contrast
// 4.5); when both do, the one farther from the theme's text.
static NSColor *MarkText(NSColor *mark, NSColor *text)
{
    NSColor *black = [NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:1], *white = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
    if (Contrast(mark, black) >= 4.5 && Contrast(mark, white) >= 4.5)
        return Contrast(text, black) >= Contrast(text, white) ? black : white;
    return Contrast(mark, black) >= Contrast(mark, white) ? black : white;
}

// The words where the reverse sync went, and only they, are marked as the source marks them: on the theme's color for
// the mark (the built-in one without it), in black or white, underlined in that color or not as `underlined` says.
static void CheckSyncMark(NSTextView *view, NSDictionary *theme, BOOL dark, NSString *when, BOOL underlined)
{
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    NSRange synced = TSSettingsThemePreview.sampleSyncRange, effective;
    CHECK(synced.location == At(@"SyncTeX target") && synced.length == 14, @"the words shown as where the reverse sync went");
    NSColor *mark = [colors opaqueColorForKey:@"EditorReverseSync" fromDictionary:theme isWindowDark:dark];
    NSLayoutManager *layout = view.layoutManager;
    NSColor *shown = [layout temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:synced.location longestEffectiveRange:&effective inRange:NSMakeRange(0, view.string.length)];
    CHECK(mark != nil && Same(shown, mark, .002) && NSEqualRanges(effective, synced) && (theme[@"EditorReverseSync"] == nil || Same(mark, Opaque(theme, @"EditorReverseSync"), .002)),
          @"%@: the mark of the reverse sync on its words only, in the theme's color (%@): %@ on %@", when, mark, shown, NSStringFromRange(effective));
    NSColor *text = MarkText(mark, [colors opaqueColorForKey:@"EditorText" fromDictionary:theme isWindowDark:dark]);
    NSColor *shownText = [layout temporaryAttribute:NSForegroundColorAttributeName atCharacterIndex:synced.location longestEffectiveRange:&effective inRange:NSMakeRange(0, view.string.length)];
    CHECK(Same(shownText, text, .002) && NSEqualRanges(effective, synced), @"%@: the text on the mark in %@: %@", when, text, shownText);
    NSNumber *style = [layout temporaryAttribute:NSUnderlineStyleAttributeName atCharacterIndex:synced.location effectiveRange:NULL];
    NSColor *line = [layout temporaryAttribute:NSUnderlineColorAttributeName atCharacterIndex:synced.location effectiveRange:NULL];
    if (underlined)
        CHECK(style.integerValue == NSUnderlineStyleThick && Same(line, text, .002) && [layout temporaryAttribute:NSUnderlineStyleAttributeName atCharacterIndex:NSMaxRange(synced) - 1 effectiveRange:NULL] != nil,
              @"%@: the mark underlined in the color of its text: %@ %@", when, style, line);
    else
        CHECK(style == nil && line == nil, @"%@: the mark not underlined: %@", when, style);
    CHECK([layout temporaryAttribute:NSUnderlineStyleAttributeName atCharacterIndex:synced.location - 1 effectiveRange:NULL] == nil
          && Background(view, synced.location - 1) == nil && Background(view, NSMaxRange(synced)) == nil, @"%@: the text around the mark as other text", when);
    // Drawn where its words are.
    NSBitmapImageRep *bitmap = Bitmap(view, 2);
    NSRect word = [layout boundingRectForGlyphRange:[layout glyphRangeForCharacterRange:synced actualCharacterRange:NULL] inTextContainer:view.textContainer];
    NSPoint origin = view.textContainerOrigin;
    NSColor *drawn = Pixel(bitmap, view, NSMakePoint(origin.x + NSMinX(word) + 0.5, origin.y + NSMinY(word) + 1), 2);
    CHECK(Same(drawn, [mark colorUsingColorSpace:NSColorSpace.sRGBColorSpace], .02), @"%@: the mark is drawn in its color: %@", when, drawn);
}

// The rect of the tab of the sample, in the view's coordinates.
static NSRect TabRect(NSTextView *view)
{
    NSLayoutManager *layout = view.layoutManager;
    NSRect rect = [layout boundingRectForGlyphRange:[layout glyphRangeForCharacterRange:TSSettingsThemePreview.sampleTabRange actualCharacterRange:NULL] inTextContainer:view.textContainer];
    return NSOffsetRect(rect, view.textContainerOrigin.x, view.textContainerOrigin.y);
}

// How near the color nearest to `color` in a rect of a bitmap of the view is (the largest difference of a component).
static CGFloat Nearest(NSBitmapImageRep *bitmap, NSView *view, NSRect rect, NSColor *color)
{
    NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    CGFloat best = 1;
    for (CGFloat y = NSMinY(rect); y < NSMaxY(rect); y += 0.5)
        for (CGFloat x = NSMinX(rect); x < NSMaxX(rect); x += 0.5) {
            NSColor *p = Pixel(bitmap, view, NSMakePoint(x, y), 2);
            best = MIN(best, MAX(fabs(p.redComponent - c.redComponent), MAX(fabs(p.greenComponent - c.greenComponent), fabs(p.blueComponent - c.blueComponent))));
        }
    return best;
}

// The tab has the marker of the kind the settings choose in the theme's color for invisible characters, whatever the
// settings for showing them (SetDefaults leaves them off).
static void CheckTabMarker(NSTextView *view, NSDictionary *theme, BOOL dark, NSString *when)
{
    NSColor *color = [[TSColorSupport sharedInstance] opaqueColorForKey:@"EditorInvisibleChar" fromDictionary:theme isWindowDark:dark];
    TSLayoutManager *layout = (TSLayoutManager *)view.layoutManager;
    CHECK([layout isKindOfClass:TSLayoutManager.class] && Same(layout.invisibleCharacterColor, color, .002)
          && (theme[@"EditorInvisibleChar"] == nil || Same(color, Opaque(theme, @"EditorInvisibleChar"), .002)),
          @"%@: the source's layout manager (%@), with the theme's color for invisible characters (%@)", when, view.layoutManager.className, color);
    NSRange tab = TSSettingsThemePreview.sampleTabRange;
    CHECK(tab.length == 1 && [[view.string substringWithRange:tab] isEqual:@"\t"] && Background(view, tab.location) == nil, @"%@: the tab of the sample", when);
    NSRect rect = TabRect(view);
    CHECK(NSWidth(rect) > 4, @"%@: the tab takes room: %@", when, NSStringFromRect(rect));
    NSBitmapImageRep *bitmap = Bitmap(view, 2);
    CGFloat nearest = Nearest(bitmap, view, rect, color);
    CHECK(nearest < .08, @"%@: the marker of the tab is drawn in %@ (nearest %.3f)", when, color, nearest);
}

// The sample as the list asks for it: the line with the insertion point, the matched braces and what they enclose.
static NSTextView *Sample(Owner *owner, NSDictionary *theme)
{
    return [TSSettingsThemePreview sampleViewWithColors:theme style:[owner themeListStyleForColors:theme]];
}

static void CheckSample(Owner *owner, NSString *folder, NSString *title, BOOL dark)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *theme = Theme(folder, title);
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    NSString *sample = TSSettingsThemePreview.sampleText;
    SetDefaults();
    NSTextView *view = Sample(owner, theme);

    // The view: TextKit 1, the whole sample without wrapping or scrolling, not to be edited or selected.
    CHECK([view.string isEqual:sample] && view.textLayoutManager == nil && view.layoutManager != nil, @"%@: the sample in a TextKit 1 view", title);
    CHECK(!view.editable && !view.selectable && !view.acceptsFirstResponder && view.enclosingScrollView == nil, @"%@: the sample is only shown", title);
    CHECK(NSEqualSizes(view.textContainerInset, NSMakeSize(12, 10)), @"%@: the margins of the sample", title);
    NSLayoutManager *layout = view.layoutManager;
    NSTextContainer *container = view.textContainer;
    NSArray<NSString *> *lines = [sample componentsSeparatedByString:@"\n"];
    __block NSUInteger fragments = 0;
    __block CGFloat right = 0, bottom = 0;
    [layout enumerateLineFragmentsForGlyphRange:[layout glyphRangeForTextContainer:container]
                                     usingBlock:^(NSRect rect, NSRect used, NSTextContainer *c, NSRange glyphs, BOOL *stop) {
        fragments++;
        right = MAX(right, NSMaxX(used));
        bottom = MAX(bottom, NSMaxY(used));
    }];
    CHECK(lines.count == 10 && fragments == lines.count, @"%@: each of the 10 lines is one line of the view (%lu)", title, (unsigned long)fragments);
    CGFloat width = NSWidth(view.frame) - 2 * 12, height = NSHeight(view.frame) - 2 * 10;
    CHECK(width >= right && width < right + 8 && height >= bottom && height < bottom + 2,
          @"%@: the view is as large as the sample and its margins: %@ for %g by %g", title, NSStringFromSize(view.frame.size), right, bottom);

    // The colors of the theme, opaque whatever opacity it stores.
    CHECK(view.drawsBackground && Same(view.backgroundColor, Opaque(theme, @"EditorBackground"), .002) && view.backgroundColor.alphaComponent > .999,
          @"%@: the background of the theme, opaque", title);
    CHECK(Same([view.textStorage attribute:NSForegroundColorAttributeName atIndex:At(@"Math") effectiveRange:NULL], Opaque(theme, @"EditorText"), .002),
          @"%@: the text color of the theme", title);
    CHECK([view.appearance.name isEqual:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua], @"%@: the appearance of a %@ background, not %@", title,
          dark ? @"dark" : @"light", view.appearance.name);

    // Syntax colors as the source: commands, comments, $, the brackets, and the arguments of \index and \footnote.
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:theme dark:dark];
    CHECK(Same(Foreground(view, At(@"\\documentclass")), Opaque(theme, @"SyntaxCommand"), .002) && Same(Foreground(view, At(@"\\section") + 2), Opaque(theme, @"SyntaxCommand"), .002),
          @"%@: commands in the theme's color", title);
    CHECK(Same(Foreground(view, 0), Opaque(theme, @"SyntaxComment"), .002) && Same(Foreground(view, At(@"A comment") + 4), Opaque(theme, @"SyntaxComment"), .002),
          @"%@: comments in the theme's color", title);
    CHECK(Same(Foreground(view, At(@"$(a")), Opaque(theme, @"SyntaxMarker"), .002), @"%@: $ in the theme's color", title);
    NSColor *paren = [scheme attributesForRole:TSSyntaxRoleBracketParen][NSForegroundColorAttributeName];
    CHECK(paren != nil && Same(Foreground(view, At(@"(a")), paren, .002) && Same(Foreground(view, At(@")^2")), paren, .002)
          && (theme[@"SyntaxMarkerParen"] == nil || Same(paren, Opaque(theme, @"SyntaxMarkerParen"), .002)), @"%@: parentheses in the theme's color", title);
    NSColor *curly = [scheme attributesForRole:TSSyntaxRoleBracketCurly][NSForegroundColorAttributeName];
    NSColor *square = [scheme attributesForRole:TSSyntaxRoleBracketSquare][NSForegroundColorAttributeName];
    CHECK(curly != nil && Same(Foreground(view, At(@"{article}")), curly, .002) && Same(Foreground(view, At(@"}\n\\ExplSyntaxOn")), curly, .002)
          && (theme[@"SyntaxMarkerCurly"] == nil || Same(curly, Opaque(theme, @"SyntaxMarkerCurly"), .002)), @"%@: braces in the theme's color", title);
    CHECK(square != nil && Same(Foreground(view, At(@"[11pt]")), square, .002) && (theme[@"SyntaxMarkerSquare"] == nil || Same(square, Opaque(theme, @"SyntaxMarkerSquare"), .002)),
          @"%@: square brackets in the theme's color", title);
    CHECK(Foreground(view, At(@"Math")) == nil && Foreground(view, At(@"article")) == nil && Foreground(view, At(@"b)^2")) == nil, @"%@: other text keeps the text color", title);
    NSColor *index = [scheme attributesForRole:TSSyntaxRoleIndex][NSForegroundColorAttributeName];
    NSColor *footnote = [scheme attributesForRole:TSSyntaxRoleFootnote][NSForegroundColorAttributeName];
    CHECK(index != nil && Same(Foreground(view, At(@"entry}") + 2), index, .002), @"%@: the argument of \\index in its color", title);
    CHECK(footnote != nil && Same(Foreground(view, At(@"Text.}")), footnote, .002), @"%@: the argument of \\footnote in its color", title);
    // expl3 names and a fullwidth character, with the settings for them off (SetDefaults).
    NSColor *explFunction = [scheme attributesForRole:TSSyntaxRoleExplFunction][NSForegroundColorAttributeName];
    NSColor *explVariable = [scheme attributesForRole:TSSyntaxRoleExplVariable][NSForegroundColorAttributeName];
    CHECK(explFunction != nil && Same(Foreground(view, At(@"\\tl_new:N")), explFunction, .002) && Same(Foreground(view, At(@"\\tl_new:N") + 8), explFunction, .002)
          && (theme[@"explFunction"] == nil || Same(explFunction, Opaque(theme, @"explFunction"), .002)), @"%@: an expl3 function in its color", title);
    CHECK(explVariable != nil && Same(Foreground(view, At(@"\\l_my_tl")), explVariable, .002) && Same(Foreground(view, At(@"\\l_my_tl") + 7), explVariable, .002)
          && (theme[@"explVariable"] == nil || Same(explVariable, Opaque(theme, @"explVariable"), .002)), @"%@: an expl3 variable in its color", title);
    CheckFullwidth(view, theme, dark, title);
    [defaults setBool:NO forKey:IndexColorStartKey];
    [defaults setBool:NO forKey:SyntaxColorFootnoteKey];
    NSTextView *argumentsOff = Sample(owner, theme);
    CHECK(Same(Foreground(argumentsOff, At(@"entry}") + 2), index, .002) && Same(Foreground(argumentsOff, At(@"Text.}")), footnote, .002),
          @"%@: with their settings off, the arguments of \\index and \\footnote still in their colors", title);
    SetDefaults();

    // The selected word has the selection color of the theme, or the system's with the system's text color.
    NSRange selected = TSSettingsThemePreview.sampleSelectedRange;
    CHECK(selected.location == At(@"selection and") && selected.length == 9, @"the word shown as selected");
    NSColor *selection = [colors selectionColorFromDictionary:theme isWindowDark:dark];
    BOOL system = TSThemeUsesSystemColor(theme, TSThemeSelectionUsesSystemColorKey);
    NSRange effective;
    NSColor *shownSelection = [layout temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:selected.location longestEffectiveRange:&effective
                                                 inRange:NSMakeRange(0, sample.length)];
    CHECK(shownSelection != nil && NSEqualRanges(effective, selected), @"%@: the selected word, and only it, has a background: %@", title, NSStringFromRange(effective));
    CHECK(Background(view, selected.location - 1) == nil && Background(view, NSMaxRange(selected)) == nil, @"%@: the text around the selected word on the background", title);
    if (system)
        CHECK([shownSelection isEqual:NSColor.selectedTextBackgroundColor] && [Foreground(view, selected.location) isEqual:NSColor.selectedTextColor],
              @"%@: the system's selection colors", title);
    else
        CHECK(Same(shownSelection, Opaque(theme, @"EditorSelection"), .002) && Same(shownSelection, selection, .002) && Foreground(view, selected.location) == nil,
              @"%@: the selection color of the theme, under the theme's text color", title);
    CHECK(view.selectedRange.length == 0, @"%@: nothing is selected in the view itself", title);

    // The line with the insertion point: its background whatever the settings, the block cursor's too.
    NSRange line = TSSettingsThemePreview.sampleCurrentLineRange;
    CHECK(line.location == At(@"The current line") && NSMaxRange(line) == At(@"\nThe selection"), @"the line shown as the one with the insertion point");
    NSColor *lineColor = [layout temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:line.location longestEffectiveRange:&effective
                                            inRange:NSMakeRange(0, sample.length)];
    // Up to the braces matched on it, which have a color of their own (checked below).
    NSRange beforeBraces = NSMakeRange(line.location, TSSettingsThemePreview.sampleEnclosedRange.location - line.location);
    CHECK(lineColor != nil && NSEqualRanges(effective, beforeBraces) && Same(lineColor, [colors opaqueColorForKey:@"EntryColor" fromDictionary:theme isWindowDark:dark], .002)
          && (theme[@"EntryColor"] == nil || Same(lineColor, Opaque(theme, @"EntryColor"), .002)), @"%@: the line with the insertion point in the theme's color", title);
    [defaults setBool:NO forKey:SyntaxColorEntryLineKey];
    CHECK(Same(Background(Sample(owner, theme), line.location), lineColor, .002), @"%@: the line also with the setting off", title);
    [defaults setBool:YES forKey:SyntaxColorEntryLineKey];
    [defaults setBool:YES forKey:BlockCursorKey];
    CHECK(Same(Background(Sample(owner, theme), line.location), lineColor, .002), @"%@: the line also with the block cursor", title);
    SetDefaults();

    // The insertion point has just moved past the brace that closes the argument of \emph: that brace and the one it
    // matches in the theme's color, and what they enclose, braces included, on the theme's background for it, over the
    // line, whatever the settings for them.
    NSRange enclosed = TSSettingsThemePreview.sampleEnclosedRange;
    CHECK(enclosed.location == At(@"{enclosed in braces}") && NSMaxRange(enclosed) == At(@"}.\nThe selection") + 1 && NSMaxRange(enclosed) <= NSMaxRange(line),
          @"the braces of the argument of \\emph and what they enclose, on the line with the insertion point");
    NSColor *braceColor = scheme.braceHighlightAttributes[NSForegroundColorAttributeName];
    NSColor *contentColor = scheme.contentHighlightAttributes[NSBackgroundColorAttributeName];
    CHECK(braceColor != nil && contentColor != nil && (theme[@"EditorHighlightBraces"] == nil || Same(braceColor, Opaque(theme, @"EditorHighlightBraces"), .002))
          && (theme[@"EditorHighlightContent"] == nil || Same(contentColor, Opaque(theme, @"EditorHighlightContent"), .002)), @"%@: the theme's colors for matched braces", title);
    CHECK(Same(Foreground(view, enclosed.location), braceColor, .002) && Same(Foreground(view, NSMaxRange(enclosed) - 1), braceColor, .002)
          && Foreground(view, NSMaxRange(enclosed)) == nil && Same(Foreground(view, At(@"{Theme")), curly, .002) && Same(Foreground(view, At(@"{document}")), curly, .002),
          @"%@: the matched braces in their color, the others as braces", title);
    CHECK(Same(Background(view, enclosed.location), contentColor, .002) && Same(Background(view, enclosed.location + 4), contentColor, .002)
          && Same(Background(view, NSMaxRange(enclosed) - 1), contentColor, .002) && Same(Background(view, NSMaxRange(enclosed)), lineColor, .002)
          && Same(Background(view, enclosed.location - 1), lineColor, .002), @"%@: what the braces enclose on its color, the rest of the line on the line's", title);
    [defaults setBool:NO forKey:HighlightContentEnabledKey];
    [defaults setBool:NO forKey:CheckBraceEnabledKey];
    NSTextView *settingsOff = Sample(owner, theme);
    CHECK(Same(Foreground(settingsOff, enclosed.location), braceColor, .002) && Same(Foreground(settingsOff, NSMaxRange(enclosed) - 1), braceColor, .002)
          && Same(Background(settingsOff, enclosed.location + 4), contentColor, .002), @"%@: with brace matching and what they enclose off, both still", title);
    SetDefaults();

    // Syntax coloring off: the sample is the same, all its colors.
    [defaults setBool:NO forKey:SyntaxColoringEnabledKey];
    NSTextView *coloringOff = Sample(owner, theme);
    for (NSString *part in @[@"% A", @"\\documentclass", @"$(a", @"(a", @"{article}", @"[11pt]", @"entry}", @"Text.}", @"\\tl_new:N", @"\\l_my_tl"])
        CHECK(Foreground(view, At(part)) != nil && Same(Foreground(coloringOff, At(part)), Foreground(view, At(part)), .002),
              @"%@: syntax coloring off leaves %@ in its color", title, part);
    CHECK(Same(coloringOff.backgroundColor, Opaque(theme, @"EditorBackground"), .002) && Same(Background(coloringOff, line.location), lineColor, .002)
          && Background(coloringOff, selected.location) != nil && Background(coloringOff, TSSettingsThemePreview.sampleSyncRange.location) != nil
          && [coloringOff.appearance.name isEqual:view.appearance.name],
          @"%@: syntax coloring off keeps the background, the line, the selection and the mark of the reverse sync", title);
    SetDefaults();

    // Drawn: the background at the corners, the line and the selection where their text is.
    NSBitmapImageRep *bitmap = Bitmap(view, 2);
    NSColor *background = Opaque(theme, @"EditorBackground");
    CHECK(Same(Pixel(bitmap, view, NSMakePoint(2, 2), 2), background, .02) && Same(Pixel(bitmap, view, NSMakePoint(NSWidth(view.bounds) - 2, NSHeight(view.bounds) - 2), 2), background, .02),
          @"%@: the view draws the background of the theme: %@", title, Pixel(bitmap, view, NSMakePoint(2, 2), 2));
    NSPoint origin = view.textContainerOrigin;
    NSRect space = [layout boundingRectForGlyphRange:[layout glyphRangeForCharacterRange:NSMakeRange(At(@" current"), 1) actualCharacterRange:NULL] inTextContainer:container];
    NSColor *drawnLine = Pixel(bitmap, view, NSMakePoint(origin.x + NSMidX(space), origin.y + NSMidY(space)), 2);
    CHECK(Same(drawnLine, [lineColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace], .02), @"%@: the line is drawn in its color: %@", title, drawnLine);
    NSRect word = [layout boundingRectForGlyphRange:[layout glyphRangeForCharacterRange:selected actualCharacterRange:NULL] inTextContainer:container];
    if (!system) {
        NSColor *drawnSelection = Pixel(bitmap, view, NSMakePoint(origin.x + NSMinX(word) + 0.5, origin.y + NSMinY(word) + 1), 2);
        CHECK(Same(drawnSelection, selection, .02), @"%@: the selected word is drawn on the selection color: %@", title, drawnSelection);
    }
    CheckSyncMark(view, theme, dark, title, NO);
    CheckTabMarker(view, theme, dark, title);
}

static NSView *PopoverContent(Owner *owner, NSDictionary *theme, NSView *anchor);
// The screen of the test, when it is pinned (below).
static NSRect pinnedVisibleFrame;

static void CheckFont(Owner *owner, NSString *folder)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *theme = Theme(folder, @"LiteTheme");
    SetDefaults();
    // Up to the largest size of the sample: a larger source font is shown at it.
    CHECK(TSSettingsThemePreview.largestFontSize == 24, @"the largest size of the sample's font: %g", TSSettingsThemePreview.largestFontSize);
    for (NSArray *sizes in @[@[@8, @8], @[@10, @10], @[@12, @12], @[@14, @14], @[@18, @18], @[@24, @24], @[@24.5, @24], @[@36, @24], @[@72, @24]]) {
        [defaults setObject:[NSArchiver archivedDataWithRootObject:[NSFont fontWithName:@"Menlo-Regular" size:[sizes[0] doubleValue]]] forKey:DocumentFontKey];
        NSFont *font = [Sample(owner, theme).textStorage attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
        CHECK([font.fontName isEqual:@"Menlo-Regular"] && font.pointSize == [sizes[1] doubleValue], @"the source font of %@ points at %@: %@", sizes[0], sizes[1], font);
    }
    // The popover is as large as the sample, or as much of it as there is room for beside the row and in the height of
    // the screen; the sample keeps its size and scrolls in the directions it is larger.
    NSRect screen = NSMakeRect(0, 0, 1280, 800), anchor = NSMakeRect(300, 400, 200, 24);
    CHECK(NSEqualSizes([TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(500, 200) besideRect:anchor inScreenFrame:screen], NSMakeSize(500, 200)),
          @"a sample with room for it at its size");
    NSSize limited = [TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(3000, 1400) besideRect:anchor inScreenFrame:screen];
    CHECK(limited.width == 1280 - 500 - 32 && limited.height == 800 - 32, @"a sample larger than the screen, as large as the wider side: %@", NSStringFromSize(limited));
    limited = [TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(3000, 100) besideRect:NSMakeRect(1000, 400, 200, 24) inScreenFrame:screen];
    CHECK(limited.width == 1000 - 32 && limited.height == 100, @"the room on the left side when it is wider: %@", NSStringFromSize(limited));
    // Scrollers that take room from what they show make the popover larger by their size where there is room; where
    // there is none, the other direction scrolls too. Overlay scrollers take none.
    BOOL across = NO, down = NO;
    NSSize legacy = [TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(508, 188) room:NSMakeSize(438, 700) scrollerStyle:NSScrollerStyleLegacy
                                                  horizontalScroller:&across verticalScroller:&down];
    NSSize bar = [NSScrollView frameSizeForContentSize:NSMakeSize(438, 188) horizontalScrollerClass:NSScroller.class verticalScrollerClass:nil
                                            borderType:NSNoBorder controlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy];
    CHECK(across && !down && bar.height > 188 && NSEqualSizes(legacy, NSMakeSize(438, bar.height)),
          @"a legacy horizontal scroller with room below: the popover is higher by it: %@", NSStringFromSize(legacy));
    NSSize overlay = [TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(508, 188) room:NSMakeSize(438, 700) scrollerStyle:NSScrollerStyleOverlay
                                                   horizontalScroller:&across verticalScroller:&down];
    CHECK(across && !down && NSEqualSizes(overlay, NSMakeSize(438, 188)), @"an overlay scroller takes no room: %@", NSStringFromSize(overlay));
    NSSize tight = [TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(508, 188) room:NSMakeSize(438, 190) scrollerStyle:NSScrollerStyleLegacy
                                                 horizontalScroller:&across verticalScroller:&down];
    CHECK(across && down && NSEqualSizes(tight, NSMakeSize(438, 190)), @"without room for the scroller, the sample scrolls down too: %@", NSStringFromSize(tight));
    NSSize fits = [TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(400, 188) room:NSMakeSize(438, 700) scrollerStyle:NSScrollerStyleLegacy
                                                horizontalScroller:&across verticalScroller:&down];
    CHECK(!across && !down && NSEqualSizes(fits, NSMakeSize(400, 188)), @"a sample with room needs no scroller");

    // In a popover: at 12 points, and at a size whose sample is wider than the room beside the anchor on this screen.
    NSScreen *main = NSScreen.mainScreen;
    if (main != nil) {
        NSWindow *anchorWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
        anchorWindow.releasedWhenClosed = NO;
        NSView *anchorView = anchorWindow.contentView;
        NSRect anchorOnScreen = [anchorWindow convertRectToScreen:[anchorView convertRect:anchorView.bounds toView:nil]];
        NSSize room = [TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX) besideRect:anchorOnScreen inScreenFrame:(anchorWindow.screen ?: main).visibleFrame];
        [defaults setObject:[NSArchiver archivedDataWithRootObject:[NSFont fontWithName:@"Menlo-Regular" size:12]] forKey:DocumentFontKey];
        CGFloat wide = MIN(ceil(12 * 1.3 * room.width / Sample(owner, theme).frame.size.width), TSSettingsThemePreview.largestFontSize);
        for (NSNumber *points in @[@12, @(wide)]) {
            [defaults setObject:[NSArchiver archivedDataWithRootObject:[NSFont fontWithName:@"Menlo-Regular" size:points.doubleValue]] forKey:DocumentFontKey];
            NSSize full = Sample(owner, theme).frame.size;
            NSSize expected = [TSSettingsThemePreview popoverSizeForSampleSize:full room:room scrollerStyle:NSScroller.preferredScrollerStyle
                                                            horizontalScroller:&across verticalScroller:&down];
            NSView *content = PopoverContent(owner, theme, anchorView);
            NSScrollView *scroll = [content.subviews.firstObject isKindOfClass:NSScrollView.class] ? content.subviews.firstObject : nil;
            NSTextView *sample = scroll ? scroll.documentView : content.subviews.firstObject;
            CHECK(NSEqualSizes(content.bounds.size, expected) && expected.width <= room.width && expected.height <= room.height,
                  @"at %@ points, the popover fits the room: %@ of %@ in %@", points, NSStringFromSize(content.bounds.size), NSStringFromSize(full), NSStringFromSize(room));
            CHECK([sample isKindOfClass:NSTextView.class] && NSEqualSizes(sample.frame.size, full) && (scroll != nil) == (across || down),
                  @"at %@ points, the whole sample, in a scroll view when it is larger than the room", points);
            if (scroll != nil) {
                [scroll tile];
                NSSize shown = scroll.contentView.bounds.size;
                CHECK(scroll.hasHorizontalScroller == across && scroll.hasVerticalScroller == down && !scroll.drawsBackground
                      && scroll.scrollerStyle == NSScroller.preferredScrollerStyle && (down || shown.height >= full.height) && (across || shown.width >= full.width),
                      @"at %@ points, the sample shows whole in each direction it does not scroll: %@ of %@", points, NSStringFromSize(shown), NSStringFromSize(full));
            }
        }
        // On a large screen, the sample at the largest size may have room; on the narrow screens of the test it has none.
        BOOL wider = Sample(owner, theme).frame.size.width > room.width;
        CHECK(across == wider && (wider || NSIsEmptyRect(pinnedVisibleFrame)),
              @"the larger font (%g points) makes the sample wider than the room beside the anchor: %@ in %@", wide, NSStringFromSize(Sample(owner, theme).frame.size), NSStringFromSize(room));
        [anchorWindow close];
    }

    [defaults removeObjectForKey:DocumentFontKey];
    NSFont *font = [Sample(owner, theme).textStorage attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    CHECK([font isEqual:[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular]], @"without a source font, the default source font (the monospaced system font) of 12 points: %@", font);
    SetDefaults();
}

// How far apart two colors are in lightness, as the contrast of text on a background (WCAG).
static CGFloat Contrast(NSColor *a, NSColor *b)
{
    CGFloat (^luminance)(NSColor *) = ^CGFloat(NSColor *color) {
        NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        CGFloat (^linear)(CGFloat) = ^CGFloat(CGFloat v) { return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4); };
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent);
    };
    CGFloat x = luminance(a), y = luminance(b);
    return (MAX(x, y) + 0.05) / (MIN(x, y) + 0.05);
}

// A theme that lacks a color is shown with the built-in one of a light or a dark window, as its background is light
// or dark.
static void CheckPartialThemes(Owner *owner, NSString *folder)
{
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    SetDefaults();
    NSUInteger roots = At(@"Math");
    for (NSString *title in @[@"DarkTheme", @"LiteTheme"]) {
        BOOL dark = [title isEqual:@"DarkTheme"];
        NSAppearanceName name = dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
        NSMutableDictionary *noBrackets = [Theme(folder, title) mutableCopy];
        [noBrackets removeObjectsForKeys:@[@"SyntaxMarker", @"SyntaxMarkerParen", @"SyntaxMarkerCurly", @"SyntaxMarkerSquare"]];
        NSTextView *view = Sample(owner, noBrackets);
        NSColor *builtIn = [[[TSSyntaxColorScheme alloc] initWithTheme:noBrackets dark:dark] attributesForRole:TSSyntaxRoleBracketCurly][NSForegroundColorAttributeName];
        NSColor *other = [[[TSSyntaxColorScheme alloc] initWithTheme:noBrackets dark:!dark] attributesForRole:TSSyntaxRoleBracketCurly][NSForegroundColorAttributeName];
        CHECK(builtIn != nil && other != nil && !Same(builtIn, other, .01), @"the built-in colors of braces differ: %@ %@", builtIn, other);
        CHECK([view.appearance.name isEqual:name] && Same(Foreground(view, At(@"{article}")), builtIn, .002) && Foreground(view, At(@"$(a")) == nil,
              @"%@ without colors for $ and brackets has the built-in braces of a %@ window: %@", title, dark ? @"dark" : @"light", Foreground(view, At(@"{article}")));
        NSMutableDictionary *noText = [Theme(folder, title) mutableCopy];
        [noText removeObjectForKey:@"EditorText"];
        view = Sample(owner, noText);
        NSColor *text = [view.textStorage attribute:NSForegroundColorAttributeName atIndex:roots effectiveRange:NULL];
        CHECK([view.appearance.name isEqual:name] && Same(text, [[colors colorForKey:@"EditorText" fromDictionary:noText isWindowDark:dark] colorWithAlphaComponent:1], .002)
              && Contrast(text, view.backgroundColor) >= 4.5, @"%@ without a text color has a built-in one that reads on its background: %@", title, text);
        // Without a background, the one TeXShop gives the theme decides.
        NSMutableDictionary *noBackground = [Theme(folder, title) mutableCopy];
        [noBackground removeObjectForKey:@"EditorBackground"];
        view = Sample(owner, noBackground);
        BOOL shownDark = [view.appearance.name isEqual:NSAppearanceNameDarkAqua];
        text = [view.textStorage attribute:NSForegroundColorAttributeName atIndex:roots effectiveRange:NULL];
        CHECK(Same(view.backgroundColor, [[colors colorForKey:@"EditorBackground" fromDictionary:noBackground isWindowDark:shownDark] colorWithAlphaComponent:1], .002)
              && view.backgroundColor.alphaComponent > .999 && Contrast(text, view.backgroundColor) >= 4.5 && Same(text, Opaque(noBackground, @"EditorText"), .002),
              @"%@ without a background has a built-in one that its text reads on: %@", title, view.backgroundColor);
    }
}

// The sample has the syntax colors of a source that was just made, every coloring on whatever the settings, the
// spelling settings of the moment: the same text colored by a scanner with those options.
static void CheckAsSource(NSTextView *view, NSDictionary *theme, BOOL dark, NSString *when)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:theme dark:dark];
    BOOL texAware = [defaults boolForKey:TSTeXAwareSpellCheckingKey] && g_texChar == '\\';
    TSMutableSyntaxTeXOptions *options = TSSourceScannerOptions(scheme, YES, YES, NO, texAware);
    options.colorsFootnote = YES;
    options.marksFullwidthSymbols = [scheme attributesForRole:TSSyntaxRoleFullwidthSymbol].count > 0;
    NSTextView *source = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 600, 300)];
    source.string = view.string;
    [[[TSSyntaxHighlighter alloc] initWithTextView:source scanner:[[TSSyntaxTeXScanner alloc] initWithOptions:options] scheme:scheme] highlightWholeText];
    // The selected word and the matched braces have colors of their own (CheckSample).
    NSRange selected = TSSettingsThemePreview.sampleSelectedRange, enclosed = TSSettingsThemePreview.sampleEnclosedRange;
    NSRange synced = TSSettingsThemePreview.sampleSyncRange;
    NSUInteger colored = 0;
    for (NSUInteger i = 0; i < view.string.length; i++) {
        if (NSLocationInRange(i, selected) || NSLocationInRange(i, synced) || i == enclosed.location || i == NSMaxRange(enclosed) - 1) continue;
        NSColor *expected = Foreground(source, i), *shown = Foreground(view, i);
        if (expected != nil) colored++;
        CHECK((expected == nil && shown == nil) || (expected != nil && shown != nil && Same(expected, shown, .002)),
              @"%@: character %lu (%@) is colored as in a source: %@, not %@", when, (unsigned long)i, [view.string substringWithRange:NSMakeRange(i, 1)], expected, shown);
    }
    CHECK(colored > 30, @"%@: the source has syntax colors (%lu characters)", when, (unsigned long)colored);
}

// With a Japanese encoding whose commands begin with a yen sign, the sample is written and colored as such a source.
static void CheckYenSign(Owner *owner, NSString *folder)
{
    NSDictionary *theme = Theme(folder, @"Dracula");
    NSString *sample = TSSettingsThemePreview.sampleText, *yen = @"\u00A5";
    SetDefaults();
    g_texChar = 0x00A5;
    NSTextView *view = Sample(owner, theme);
    NSString *shown = view.string;
    CHECK(![shown containsString:@"\\"] && [shown isEqual:[sample stringByReplacingOccurrencesOfString:@"\\" withString:yen]]
          && [shown isEqual:[TSSettingsThemePreview sampleTextWithTeXCharacter:0x00A5]] && shown.length == sample.length, @"the sample with yen signs: %@", shown);
    NSUInteger documentclass = [shown rangeOfString:[yen stringByAppendingString:@"documentclass"]].location, frac = [shown rangeOfString:[yen stringByAppendingString:@"section"]].location;
    CHECK(documentclass == At(@"\\documentclass") && frac == At(@"\\section"), @"the commands are where they were");
    CHECK(Same(Foreground(view, documentclass), Opaque(theme, @"SyntaxCommand"), .002) && Same(Foreground(view, documentclass + 5), Opaque(theme, @"SyntaxCommand"), .002)
          && Same(Foreground(view, frac), Opaque(theme, @"SyntaxCommand"), .002) && Same(Foreground(view, frac + 2), Opaque(theme, @"SyntaxCommand"), .002),
          @"with the yen sign, commands in the theme's color: %@ %@", Foreground(view, documentclass), Foreground(view, frac));
    CHECK(Foreground(view, At(@"Math")) == nil && Same(Foreground(view, 0), Opaque(theme, @"SyntaxComment"), .002), @"with the yen sign, text and comments as before");
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:theme dark:YES];
    NSColor *index = [scheme attributesForRole:TSSyntaxRoleIndex][NSForegroundColorAttributeName];
    NSColor *footnote = [scheme attributesForRole:TSSyntaxRoleFootnote][NSForegroundColorAttributeName];
    CHECK(index != nil && Same(Foreground(view, At(@"entry}") + 2), index, .002) && footnote != nil && Same(Foreground(view, At(@"Text.}")), footnote, .002)
          && Same(Foreground(view, At(@"Text.}") + 3), footnote, .002),
          @"with the yen sign, the arguments of the index entry and the footnote in their colors: %@ %@", Foreground(view, At(@"entry}") + 2), Foreground(view, At(@"Text.}")));
    CHECK(Background(view, TSSettingsThemePreview.sampleCurrentLineRange.location) != nil
          && [[shown substringWithRange:TSSettingsThemePreview.sampleSelectedRange] isEqual:@"selection"] && Background(view, TSSettingsThemePreview.sampleSelectedRange.location) != nil
          && [[shown substringWithRange:TSSettingsThemePreview.sampleSyncRange] isEqual:@"SyncTeX target"] && Background(view, TSSettingsThemePreview.sampleSyncRange.location) != nil
          && [[shown substringWithRange:TSSettingsThemePreview.sampleTabRange] isEqual:@"\t"],
          @"with the yen sign, the line, the selected word, the mark of the reverse sync and the tab are the same");
    CheckAsSource(view, theme, YES, @"with the yen sign");
    __block NSUInteger fragments = 0;
    [view.layoutManager enumerateLineFragmentsForGlyphRange:[view.layoutManager glyphRangeForTextContainer:view.textContainer]
                                                 usingBlock:^(NSRect rect, NSRect used, NSTextContainer *c, NSRange glyphs, BOOL *stop) { fragments++; }];
    CHECK(fragments == 10, @"with the yen sign, ten lines (%lu)", (unsigned long)fragments);
    SetDefaults();
    view = Sample(owner, theme);
    CHECK([view.string isEqual:sample] && Same(Foreground(view, At(@"\\documentclass")), Opaque(theme, @"SyntaxCommand"), .002)
          && [[TSSettingsThemePreview sampleTextWithTeXCharacter:'\\'] isEqual:sample], @"with the backslash, the sample as written");
    CheckAsSource(view, theme, YES, @"with the backslash");
}

// A theme with a foreground only, a background only, both and neither for fullwidth characters.
static void CheckFullwidthThemes(Owner *owner, NSString *folder)
{
    SetDefaults();
    NSDictionary *red = @{@"EditorHighlightZenkakuSymbol": @[@1, @0, @0, @1]}, *blue = @{@"EditorHighlightZenkakuSymbolBackground": @[@0, @0, @1, @1]};
    NSArray<NSDictionary *> *cases = @[red, blue, [red mutableCopy], @{}];
    ((NSMutableDictionary *)cases[2])[@"EditorHighlightZenkakuSymbolBackground"] = blue[@"EditorHighlightZenkakuSymbolBackground"];
    for (NSString *title in @[@"LiteTheme", @"DarkTheme"])
        for (NSDictionary *colors in cases) {
            NSMutableDictionary *theme = [Theme(folder, title) mutableCopy];
            [theme removeObjectsForKeys:@[@"EditorHighlightZenkakuSymbol", @"EditorHighlightZenkakuSymbolBackground"]];
            [theme addEntriesFromDictionary:colors];
            BOOL dark = [title isEqual:@"DarkTheme"];
            NSTextView *view = Sample(owner, theme);
            NSString *when = [NSString stringWithFormat:@"%@ with %@", title, colors.count ? [colors.allKeys componentsJoinedByString:@" and "] : @"no color for fullwidth characters"];
            CheckFullwidth(view, theme, dark, when);
            NSUInteger plus = At(@"\uFF22");
            if (colors[@"EditorHighlightZenkakuSymbol"] != nil)
                CHECK(Same(Foreground(view, plus), [NSColor colorWithRed:1 green:0 blue:0 alpha:1], .002), @"%@: red", when);
            if (colors[@"EditorHighlightZenkakuSymbolBackground"] != nil)
                CHECK(Same(Background(view, plus), [NSColor colorWithRed:0 green:0 blue:1 alpha:1], .002), @"%@: on blue", when);
            if (colors.count == 0)
                CHECK(Foreground(view, plus) == nil && Background(view, plus) == nil, @"%@: as other text", when);
        }
}

// The mark of the reverse sync with themes of their own: missing (the built-in mark), dark and light marks, a mark on
// which black and white both read, under light text, and marks of the color of the background and of the highlight of
// the active line, which are underlined.
static void CheckSyncMarkThemes(Owner *owner, NSString *folder)
{
    SetDefaults();
    NSDictionary *lite = Theme(folder, @"LiteTheme"), *dark = Theme(folder, @"DarkTheme");
    NSMutableDictionary *noMark = [lite mutableCopy], *darkNoMark = [dark mutableCopy];
    [noMark removeObjectForKey:@"EditorReverseSync"];
    [darkNoMark removeObjectForKey:@"EditorReverseSync"];
    NSArray *cases = @[@[@"LiteTheme", lite, @NO, @NO], @[@"DarkTheme", dark, @YES, @NO], @[@"no mark", noMark, @NO, @NO], @[@"dark, no mark", darkNoMark, @YES, @NO],
                       @[@"a dark mark", [lite dictionaryByAddingEntries:@{@"EditorReverseSync": @[@0.1, @0.1, @0.4, @1]}], @NO, @NO],
                       @[@"a light mark", [dark dictionaryByAddingEntries:@{@"EditorReverseSync": @[@1, @0.95, @0.6, @1]}], @YES, @NO],
                       @[@"both read, light text", [lite dictionaryByAddingEntries:@{@"EditorBackground": @[@1, @1, @1, @1], @"EditorText": @[@0.9, @0.9, @0.9, @1],
                                                                                     @"EditorReverseSync": @[@0.459, @0.459, @0.459, @1]}], @NO, @NO],
                       @[@"the color of the background", [dark dictionaryByAddingEntries:@{@"EditorBackground": @[@0.581, @0.067, @0, @1], @"EditorReverseSync": @[@0.581, @0.067, @0, @1],
                                                                                          @"EditorText": @[@0, @1, @0, @1]}], @YES, @YES],
                       @[@"the color of the active line", [lite dictionaryByAddingEntries:@{@"EditorBackground": @[@1, @1, @1, @1], @"EntryColor": @[@0.467, @0.467, @0.467, @1],
                                                                                          @"EditorReverseSync": @[@0.467, @0.467, @0.467, @1]}], @NO, @YES]];
    NSMutableSet<NSString *> *texts = [NSMutableSet set];
    for (NSArray *c in cases) {
        NSDictionary *theme = c[1];
        BOOL isDark = [c[2] boolValue];
        NSTextView *view = Sample(owner, theme);
        CHECK([view.appearance.name isEqual:isDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua], @"%@: a %@ window", c[0], isDark ? @"dark" : @"light");
        CheckSyncMark(view, theme, isDark, c[0], [c[3] boolValue]);
        NSColor *text = [[view.layoutManager temporaryAttribute:NSForegroundColorAttributeName atCharacterIndex:TSSettingsThemePreview.sampleSyncRange.location effectiveRange:NULL]
                         colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        [texts addObject:text.redComponent > .5 ? @"white" : @"black"];
    }
    CHECK(texts.count == 2, @"the text on the marks is black on some and white on others: %@", texts);
}

// The marker of the tab with the settings for invisible characters off and on, and in the kinds they choose.
static void CheckTabMarkerSettings(Owner *owner, NSString *folder)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *theme = [Theme(folder, @"LiteTheme") mutableCopy];
    theme[@"EditorInvisibleChar"] = @[@1, @0, @0, @1];
    NSMutableArray<NSData *> *drawn = [NSMutableArray array];
    for (NSNumber *kind in @[@0, @1, @2]) {
        // Hidden, then shown with the marks of spaces, fullwidth spaces and line ends too: the sample has the tab's only.
        for (NSNumber *shown in @[@NO, @YES]) {
            SetDefaults();
            [defaults setBool:shown.boolValue forKey:ShowInvisibleCharactersEnabledKey];
            [defaults setBool:shown.boolValue forKey:showTabCharacterKey];
            [defaults setBool:shown.boolValue forKey:showSpaceCharacterKey];
            [defaults setBool:shown.boolValue forKey:showFullwidthSpaceCharacterKey];
            [defaults setBool:shown.boolValue forKey:showNewLineCharacterKey];
            TSSetInvisibleIndex(defaults, TabCharacterKindKey, kind.integerValue);
            NSTextView *view = Sample(owner, theme);
            NSString *when = [NSString stringWithFormat:@"the tab marker %@ with invisible characters %@", TSInvisibleMarkers(TabCharacterKindKey)[kind.unsignedIntegerValue], shown.boolValue ? @"shown" : @"hidden"];
            CheckTabMarker(view, theme, NO, when);
            // Only the tab has a marker: none on the spaces or at the ends of the lines. Another color for invisible
            // characters changes nothing but the tab.
            NSBitmapImageRep *bitmap = Bitmap(view, 2);
            NSTextView *blue = Sample(owner, [theme dictionaryByAddingEntries:@{@"EditorInvisibleChar": @[@0, @0, @1, @1]}]);
            NSBitmapImageRep *blueBitmap = Bitmap(blue, 2);
            NSRect tabPixels = NSInsetRect(TabRect(view), -1, -1);
            NSUInteger differ = 0, differOutside = 0;
            for (NSInteger y = 0; y < bitmap.pixelsHigh; y++)
                for (NSInteger x = 0; x < bitmap.pixelsWide; x++) {
                    NSUInteger a[4], b[4];
                    [bitmap getPixel:a atX:x y:y];
                    [blueBitmap getPixel:b atX:x y:y];
                    if (a[0] == b[0] && a[1] == b[1] && a[2] == b[2]) continue;
                    differ++;
                    if (!NSPointInRect(NSMakePoint(x / 2.0 + .25, y / 2.0 + .25), tabPixels)) differOutside++;
                }
            CHECK(differ > 0 && differOutside == 0, @"%@: no other marker (%lu pixels differ, %lu outside the tab)", when, (unsigned long)differ, (unsigned long)differOutside);
            NSRect tab = TabRect(view);
            NSBitmapImageRep *part = [bitmap bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
            NSMutableData *pixels = [NSMutableData data];
            for (CGFloat y = NSMinY(tab); y < NSMaxY(tab); y += 0.5)
                for (CGFloat x = NSMinX(tab); x < NSMaxX(tab); x += 0.5) {
                    NSColor *p = Pixel(part, view, NSMakePoint(x, y), 2);
                    unsigned char v = (unsigned char)lround(p.redComponent * 255) ^ (unsigned char)lround(p.greenComponent * 255);
                    [pixels appendBytes:&v length:1];
                }
            if (shown.boolValue) CHECK([pixels isEqual:drawn.lastObject], @"%@: the same as with them hidden", when);
            else [drawn addObject:pixels];
        }
    }
    CHECK(![drawn[0] isEqual:drawn[1]] && ![drawn[1] isEqual:drawn[2]] && ![drawn[0] isEqual:drawn[2]], @"each kind of marker of the tab is drawn as itself");
    SetDefaults();
    TSSetInvisibleIndex(defaults, TabCharacterKindKey, 0);
}

// The older spelling settings change how the source colors some brackets (the square brackets of an argument left out
// of spell checking are colored as its braces): the sample is given the same.
static void CheckSpellingSettings(Owner *owner, NSString *folder)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *theme = [Theme(folder, @"LiteTheme") mutableCopy];
    theme[@"SyntaxMarkerCurly"] = @[@1, @0, @0, @1];
    theme[@"SyntaxMarkerSquare"] = @[@0, @0, @1, @1];
    NSColor *red = [NSColor colorWithRed:1 green:0 blue:0 alpha:1], *blue = [NSColor colorWithRed:0 green:0 blue:1 alpha:1];
    NSUInteger square = At(@"[11pt]"), curly = At(@"{article}");
    SetDefaults();
    NSTextView *view = Sample(owner, theme);
    CHECK(Same(Foreground(view, square), blue, .002) && Same(Foreground(view, curly), red, .002), @"square brackets and braces in their colors: %@ %@", Foreground(view, square), Foreground(view, curly));
    CheckAsSource(view, theme, NO, @"with no spelling exclusions");
    // The arguments of the listed commands are left out of spell checking: \documentclass is one of them.
    [defaults setBool:YES forKey:TurnOffParameterSpellCheckKey];
    view = Sample(owner, theme);
    CHECK(Same(Foreground(view, square), red, .002) && Same(Foreground(view, curly), red, .002),
          @"with the arguments of commands left out of spell checking, the square bracket after \\documentclass as the source colors it: %@", Foreground(view, square));
    CheckAsSource(view, theme, NO, @"with the arguments of commands left out of spell checking");
    // Every command but the listed ones.
    [defaults setBool:YES forKey:ExceptionListExcludesParametersKey];
    CheckAsSource(Sample(owner, theme), theme, NO, @"with the arguments of all but the listed commands left out");
    [defaults setBool:NO forKey:ExceptionListExcludesParametersKey];
    // TeX-aware spelling is the alternative: the older exclusions then change nothing.
    [defaults setBool:YES forKey:TSTeXAwareSpellCheckingKey];
    view = Sample(owner, theme);
    CHECK(Same(Foreground(view, square), blue, .002), @"with TeX-aware spelling, the square bracket in its own color: %@", Foreground(view, square));
    CheckAsSource(view, theme, NO, @"with TeX-aware spelling");
    SetDefaults();
    // With every setting of coloring off, the sample is colored as with them on.
    for (NSString *key in @[SyntaxColoringEnabledKey, expl3SyntaxColoringKey, IndexColorStartKey, SyntaxColorFootnoteKey, HighlightFullwidthSymbolsKey])
        [defaults setBool:NO forKey:key];
    CheckAsSource(Sample(owner, theme), theme, NO, @"with every setting of coloring off");
    SetDefaults();
}

// The content of a popover as the preview makes it, for a theme.
static NSView *PopoverContent(Owner *owner, NSDictionary *theme, NSView *anchor)
{
    TSSettingsThemePreview *preview = [TSSettingsThemePreview new];
    [preview showTitle:@"A theme" colors:theme style:[owner themeListStyleForColors:theme] relativeToRect:anchor.bounds ofView:anchor];
    NSView *content = preview.popover.contentViewController.view;
    CHECK(content != nil && [preview.shownSample isDescendantOf:content], @"the popover has the sample");
    preview.popover.contentViewController = [NSViewController new];
    [preview close];
    return content;
}

// A view (the content of a popover) drawn over `fill` in a window that is not on screen.
static NSBitmapImageRep *BitmapOver(NSView *content, NSColor *fill, NSAppearance *appearance)
{
    NSRect frame = NSMakeRect(0, 0, NSWidth(content.frame), NSHeight(content.frame));
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    window.appearance = appearance;
    Backdrop *backdrop = [[Backdrop alloc] initWithFrame:frame];
    backdrop.fill = fill;
    backdrop.wantsLayer = YES;
    window.contentView = backdrop;
    [content removeFromSuperview];
    content.frame = frame;
    [backdrop addSubview:content];
    return WindowBitmap(window, 2);
}

static NSColor *Mix(NSColor *over, NSColor *under, CGFloat alpha)
{
    NSColor *a = [over colorUsingColorSpace:NSColorSpace.sRGBColorSpace], *b = [under colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return [NSColor colorWithSRGBRed:alpha * a.redComponent + (1 - alpha) * b.redComponent green:alpha * a.greenComponent + (1 - alpha) * b.greenComponent
                                blue:alpha * a.blueComponent + (1 - alpha) * b.blueComponent alpha:1];
}

// A theme gives the windows of sources an opacity (SourceAlpha): the sample has it too.
static void CheckOpacity(Owner *owner, NSString *folder)
{
    SetDefaults();
    NSDictionary *transparent = Theme(folder, @"TransparentTheme");
    CGFloat stored = TSThemeWindowAlpha(transparent, TSThemeSourceAlphaKey);
    CHECK(stored > 0.5 && stored < 0.95, @"TransparentTheme gives source windows an opacity: %g", stored);
    CHECK(fabs(Sample(owner, transparent).alphaValue - stored) < 1e-9, @"the sample of TransparentTheme has the opacity of its source windows: %g", Sample(owner, transparent).alphaValue);
    CHECK(Sample(owner, transparent).backgroundColor.alphaComponent > .999, @"its background color itself is opaque, as the source's");
    NSMutableDictionary *opaque = [Theme(folder, @"LiteTheme") mutableCopy], *half = [opaque mutableCopy], *none = [opaque mutableCopy], *wrong = [opaque mutableCopy];
    opaque[@"SourceAlpha"] = @[@1, @1, @1, @1];
    half[@"SourceAlpha"] = @[@1, @1, @1, @0.5];
    [none removeObjectForKey:@"SourceAlpha"];
    wrong[@"SourceAlpha"] = @[@1, @1, @1, @7];
    CHECK(Sample(owner, opaque).alphaValue == 1 && fabs(Sample(owner, half).alphaValue - 0.5) < 1e-9 && Sample(owner, none).alphaValue == 1 && Sample(owner, wrong).alphaValue == 1,
          @"the opacity of the theme's source windows, 1 without a usable one");
    // Two themes that differ in nothing else, drawn over red: the background and the line with the insertion point.
    NSWindow *anchorWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    anchorWindow.releasedWhenClosed = NO;
    NSColor *red = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    NSColor *background = Opaque(opaque, @"EditorBackground");
    NSAppearance *aqua = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSMutableArray<NSColor *> *corners = [NSMutableArray array], *lines = [NSMutableArray array];
    NSColor *lineColor = nil;
    for (NSDictionary *theme in @[opaque, half]) {
        NSView *content = PopoverContent(owner, theme, anchorWindow.contentView);
        NSTextView *sample = SampleIn(content);
        CHECK(sample != nil && content.wantsLayer, @"the content of the popover has layers and holds the sample");
        // Points of the sample are read where the window shows them: the sample may scroll in a popover narrower than it.
        NSBitmapImageRep *bitmap = BitmapOver(content, red, aqua);
        NSView *backdrop = content.superview;
        NSPoint corner = [sample convertPoint:NSMakePoint(NSMinX(sample.visibleRect) + 2, 2) toView:backdrop];
        CHECK(NSPointInRect(corner, backdrop.bounds), @"the corner of the sample is in view: %@", NSStringFromPoint(corner));
        [corners addObject:Pixel(bitmap, backdrop, corner, 2)];
        NSLayoutManager *layout = sample.layoutManager;
        NSRect space = [layout boundingRectForGlyphRange:[layout glyphRangeForCharacterRange:NSMakeRange(At(@" current"), 1) actualCharacterRange:NULL] inTextContainer:sample.textContainer];
        space = NSOffsetRect(space, sample.textContainerOrigin.x, sample.textContainerOrigin.y);
        if (!NSContainsRect(sample.visibleRect, space)) {
            [sample scrollRectToVisible:NSInsetRect(space, -4, -4)];
            bitmap = BitmapOver(content, red, aqua);
        }
        NSPoint line = [sample convertPoint:NSMakePoint(NSMidX(space), NSMidY(space)) toView:backdrop];
        CHECK(NSPointInRect(line, backdrop.bounds), @"the line with the insertion point is in view: %@", NSStringFromPoint(line));
        [lines addObject:Pixel(bitmap, backdrop, line, 2)];
        lineColor = Background(sample, TSSettingsThemePreview.sampleCurrentLineRange.location);
    }
    CHECK(lineColor != nil && Same(corners[0], background, .02) && Same(lines[0], lineColor, .02), @"an opaque theme hides what is behind the sample: %@ %@", corners[0], lines[0]);
    CHECK(Same(corners[1], Mix(background, red, 0.5), .03) && Same(lines[1], Mix(lineColor, red, 0.5), .03) && !Same(corners[1], corners[0], .1),
          @"a theme of half opacity lets half of what is behind the sample through: %@ for %@, %@ for %@", corners[1], Mix(background, red, 0.5), lines[1], Mix(lineColor, red, 0.5));
}

#pragma mark The list

// The eye of a row drawn on the row: how far its darkest or lightest part is from the row's own color.
static CGFloat EyeContrast(TSSettingsThemeList *list, NSString *title, NSView *backdrop)
{
    NSButton *eye = Eye(list, title);
    NSBitmapImageRep *bitmap = WindowBitmap(backdrop.window, 2);
    NSRect frame = [eye convertRect:eye.bounds toView:backdrop];
    NSColor *row = [Pixel(bitmap, backdrop, NSMakePoint(NSMinX(frame) - 3, NSMidY(frame)), 2) colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    CGFloat most = 0;
    for (CGFloat x = NSMinX(frame); x < NSMaxX(frame); x += 0.5)
        for (CGFloat y = NSMinY(frame); y < NSMaxY(frame); y += 0.5) {
            NSColor *color = [Pixel(bitmap, backdrop, NSMakePoint(x, y), 2) colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            most = MAX(most, MAX(fabs(color.redComponent - row.redComponent), MAX(fabs(color.greenComponent - row.greenComponent), fabs(color.blueComponent - row.blueComponent))));
        }
    return most;
}

// Types a name into the table, one key after the other without a pause, as for selecting its row.
static void TypeName(NSTableView *table, NSWindow *window, NSString *name)
{
    for (NSUInteger i = 0; i < name.length; i++) {
        NSString *character = [name substringWithRange:NSMakeRange(i, 1)];
        [table keyDown:Key(window, character, [character isEqual:@" "] ? 49 : 0, 0, NO)];
    }
}

// Lets the pause pass that ends a name being typed: AppKit ends it 0.625 seconds after the last key.
static void EndTypedName(void)
{
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.5]];
}

static void CheckList(NSString *folder, NSString *bundled)
{
    SetDefaults();
    presented = 0;
    [keysLeft removeAllObjects];
    Owner *owner = [Owner new];
    owner.chosen = [NSMutableArray array];
    owner.lightThemeTitle = @"LiteTheme";
    owner.darkThemeTitle = @"DarkTheme";
    owner.editingThemeTitle = @"LiteTheme";
    TSSettingsThemeList *list = List(folder, bundled, owner);
    NSTableView *table = list.tableView;
    NSWindow *window = Host(list.view, 320, [NSAppearance appearanceNamed:NSAppearanceNameAqua]);
    owner.window = window;
    [list reload];
    [window.contentView layoutSubtreeIfNeeded];
    NSArray<NSString *> *titles = list.titles;
    CHECK(titles.count >= 14 && [titles containsObject:@"Dracula"] && [titles containsObject:@"Extra 1"], @"the themes of the folder: %@", titles);
    CHECK(NSHeight(table.visibleRect) < NSHeight(table.bounds) && table.rowHeight == 24, @"the list shows part of its rows, each 24 points high");

    // Every row has the eye after its marks: named Quick Look, without a border, never taking the keyboard.
    NSString *label = Text(@"theme.list.quickLook");
    CHECK([label isEqual:@"Quick Look"], @"the name of the eye in the base language: %@", label);
    for (NSString *title in titles) {
        NSButton *eye = Eye(list, title);
        CHECK(eye != nil, @"the row of %@ has the eye", title);
        CHECK([eye.toolTip isEqual:label] && [eye.accessibilityLabel isEqual:label] && [eye.image.accessibilityDescription isEqual:label], @"%@: the eye is named %@", title, label);
        CHECK(!eye.bordered && eye.imagePosition == NSImageOnly && eye.image.isTemplate && eye.title.length == 0 && eye.target == list,
              @"%@: a symbol without a border: %d %ld %d %@ %@", title, eye.bordered, (long)eye.imagePosition, eye.image.isTemplate, eye.title, eye.target);
        CHECK(eye.refusesFirstResponder && !eye.acceptsFirstResponder && !eye.canBecomeKeyView, @"%@: the eye never takes the keyboard", title);
        NSTableCellView *cell = [table viewAtColumn:0 row:(NSInteger)[titles indexOfObject:title] makeIfNecessary:YES];
        [cell layoutSubtreeIfNeeded];
        CGFloat last = 0;
        for (NSView *child in cell.subviews)
            if (child != eye) last = MAX(last, NSMaxX(child.frame));
        CHECK(NSMinX(eye.frame) >= last && fabs(NSMaxX(eye.frame) - (NSMaxX(cell.bounds) - 2)) < 0.6 && NSHeight(eye.frame) <= 24 && NSWidth(eye.frame) >= 12,
              @"%@: the eye is at the end of the row, after the name and the marks: %@ in %@", title, NSStringFromRect(eye.frame), NSStringFromRect(cell.bounds));
    }
    CHECK([Marks(list, @"LiteTheme") isEqual:@[Text(@"catalog.appearance.0.0.title")]] && [Marks(list, @"DarkTheme") isEqual:@[Text(@"catalog.appearance.0.1.title")]]
          && Marks(list, @"Dracula").count == 0, @"the marks are as before: %@ %@", Marks(list, @"LiteTheme"), Marks(list, @"DarkTheme"));
    // An owner that gives no style has the list as it was.
    PlainOwner *plainOwner = [PlainOwner new];
    TSSettingsThemeList *plainList = List(folder, bundled, plainOwner);
    [plainList reload];
    CHECK(Eye(plainList, @"Dracula") == nil, @"no eye without a style to show");

    // The eye is drawn on its row, selected or not, with or without the keyboard, in a light and a dark window.
    for (NSString *name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
        window.appearance = [NSAppearance appearanceNamed:name];
        for (NSNumber *emphasized in @[@YES, @NO]) {
            [table rowViewAtRow:table.selectedRow makeIfNecessary:YES].emphasized = emphasized.boolValue;
            [window.contentView layoutSubtreeIfNeeded];
            CGFloat selectedRow = EyeContrast(list, list.titles[(NSUInteger)table.selectedRow], window.contentView);
            CGFloat other = EyeContrast(list, list.titles[(NSUInteger)table.selectedRow - 1], window.contentView);
            CHECK(selectedRow > 0.25 && other > 0.25, @"%@, selection %@: the eye shows on the selected row (%.2f) and on another (%.2f)", name,
                  emphasized.boolValue ? @"with the keyboard" : @"without", selectedRow, other);
        }
    }
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];

    // A click on the eye of another row selects that row, which makes its theme the one edited, and shows its sample.
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"LiteTheme"] && owner.chosen.count == 0, @"the theme being edited is selected");
    // Another view has the keyboard, as the sidebar of Settings has it after a click on the pane: the click on the eye
    // gives it to the table, so that the arrow keys then choose themes.
    NSTextView *elsewhere = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
    [window.contentView addSubview:elsewhere];
    CHECK([window makeFirstResponder:elsewhere] && window.firstResponder == elsewhere, @"another view has the keyboard");
    Click(Eye(list, @"Dracula"));
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Dracula"] && [owner.chosen isEqual:@[@"Dracula"]] && table.numberOfSelectedRows == 1,
          @"the click selects the row and chooses its theme: %@", owner.chosen);
    CheckShown(list, @"Dracula", @"after a click on the eye");
    CHECK(presented == 1 && window.firstResponder == table, @"asked for once, and the table has the keyboard: %@", window.firstResponder);
    NSTextView *content = list.preview.shownSample;
    NSDictionary *dracula = Theme(folder, @"Dracula");
    CHECK(Same(content.backgroundColor, Opaque(dracula, @"EditorBackground"), .002) && Same(Foreground(content, At(@"\\documentclass")), Opaque(dracula, @"SyntaxCommand"), .002),
          @"the sample has the colors of the theme's file");
    CHECK([list.preview.popover.appearance.name isEqual:NSAppearanceNameDarkAqua], @"a dark theme has a dark popover: %@", list.preview.popover.appearance.name);
    // A second click closes it, and the row stays selected; it too gives the table the keyboard.
    CHECK([window makeFirstResponder:elsewhere], @"another view has the keyboard again");
    Click(Eye(list, @"Dracula"));
    CheckClosed(list, @"after a second click");
    CHECK(window.firstResponder == table, @"the click that closes the sample gives the table the keyboard: %@", window.firstResponder);
    [elsewhere removeFromSuperview];
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Dracula"] && owner.chosen.count == 1 && presented == 1, @"the second click only closes");
    // On the selected row the click shows at once; the eye of another row moves the sample there.
    Click(Eye(list, @"Dracula"));
    CheckShown(list, @"Dracula", @"after a click on the selected row");
    Click(Eye(list, @"LiteTheme"));
    CheckShown(list, @"LiteTheme", @"after a click on another eye");
    CHECK([list.preview.popover.appearance.name isEqual:NSAppearanceNameAqua] && [owner.chosen.lastObject isEqual:@"LiteTheme"]
          && [list.titles[(NSUInteger)table.selectedRow] isEqual:@"LiteTheme"], @"the sample is the other theme's, light, and its row is selected");
    Click(Eye(list, @"LiteTheme"));
    CheckClosed(list, @"after a click on the eye of the theme shown");

    // A press outside the popover closes it before the click arrives: the click on the eye of that theme leaves it
    // closed, and the next one shows it.
    Click(Eye(list, @"LiteTheme"));
    CheckShown(list, @"LiteTheme", @"before a press outside the popover");
    Mouse(NSEventTypeLeftMouseDown, 41);
    [list.preview popoverWillClose:[NSNotification notificationWithName:NSPopoverWillCloseNotification object:list.preview.popover]];
    CheckClosed(list, @"after the popover closed by itself");
    NSUInteger before = presented;
    Mouse(NSEventTypeLeftMouseUp, 41);
    Click(Eye(list, @"LiteTheme"));
    CheckClosed(list, @"after the click whose press closed the popover");
    CHECK(presented == before, @"that click asks for nothing");
    Mouse(NSEventTypeLeftMouseDown, 42);
    Mouse(NSEventTypeLeftMouseUp, 42);
    Click(Eye(list, @"LiteTheme"));
    CheckShown(list, @"LiteTheme", @"after the next click");
    // The press that closed the sample of one theme does not keep the eye of another from showing its own.
    Mouse(NSEventTypeLeftMouseDown, 43);
    [list.preview popoverWillClose:[NSNotification notificationWithName:NSPopoverWillCloseNotification object:list.preview.popover]];
    Mouse(NSEventTypeLeftMouseUp, 43);
    Click(Eye(list, @"Dracula"));
    CheckShown(list, @"Dracula", @"after a click on another eye whose press closed the popover");
    // A popover that is no longer the one shown says nothing.
    NSPopover *old = [NSPopover new];
    [list.preview popoverWillClose:[NSNotification notificationWithName:NSPopoverWillCloseNotification object:old]];
    CheckShown(list, @"Dracula", @"after another popover closed");
    [list.preview close];

    // The Space bar shows the sample of the selected row and closes it; not with a modifier key, and not while held.
    NSString *selectedTitle = list.titles[(NSUInteger)table.selectedRow];
    before = presented;
    [table keyDown:Space(window)];
    CheckShown(list, selectedTitle, @"after the Space bar");
    CHECK(presented == before + 1 && owner.chosen.count == 3, @"the Space bar chooses no theme");
    [table keyDown:Key(window, @" ", 49, 0, YES)];
    CheckShown(list, selectedTitle, @"while the Space bar is held");
    [table keyDown:Space(window)];
    CheckClosed(list, @"after the Space bar again");
    for (NSNumber *flags in @[@(NSEventModifierFlagShift), @(NSEventModifierFlagOption), @(NSEventModifierFlagControl), @(NSEventModifierFlagCommand)]) {
        [table keyDown:Key(window, @" ", 49, flags.unsignedIntegerValue, NO)];
        CheckClosed(list, @"after the Space bar with a modifier key");
    }
    // Escape closes it, and is the table's own key while nothing is shown.
    [table keyDown:Space(window)];
    CheckShown(list, selectedTitle, @"before Escape");
    [table keyDown:Escape(window)];
    CheckClosed(list, @"after Escape");
    [table keyDown:Escape(window)];
    CheckClosed(list, @"after Escape with nothing shown");
    // The sample the list shows has all the theme's colors whatever the settings: syntax coloring, the line with the
    // insertion point (the block cursor's too), the matched braces and what they enclose.
    NSRange enclosedRange = TSSettingsThemePreview.sampleEnclosedRange;
    NSRange lineRange = TSSettingsThemePreview.sampleCurrentLineRange;
    NSDictionary *selectedTheme = Theme(folder, selectedTitle);
    NSUserDefaults *highlightDefaults = NSUserDefaults.standardUserDefaults;
    SetDefaults();
    NSTextView *expected = Sample(owner, selectedTheme);
    NSArray<NSString *> *keys = @[SyntaxColoringEnabledKey, SyntaxColorEntryLineKey, BlockCursorKey, CheckBraceEnabledKey, HighlightContentEnabledKey];
    for (NSArray<NSNumber *> *setting in @[@[@YES, @YES, @NO, @YES, @YES], @[@YES, @YES, @NO, @YES, @NO], @[@YES, @YES, @NO, @NO, @YES], @[@NO, @NO, @NO, @NO, @NO],
                                           @[@YES, @NO, @NO, @YES, @YES], @[@YES, @YES, @YES, @YES, @YES], @[@NO, @YES, @NO, @YES, @YES]]) {
        for (NSUInteger n = 0; n < keys.count; n++) [highlightDefaults setBool:setting[n].boolValue forKey:keys[n]];
        [table keyDown:Space(window)];
        NSTextView *shownSample = list.preview.shownSample;
        BOOL same = shownSample != nil;
        for (NSNumber *index in @[@(lineRange.location), @(enclosedRange.location), @(enclosedRange.location + 4), @(NSMaxRange(enclosedRange) - 1),
                                  @(NSMaxRange(enclosedRange)), @(TSSettingsThemePreview.sampleSelectedRange.location), @0]) {
            NSColor *f = Foreground(shownSample, index.unsignedIntegerValue), *g = Foreground(expected, index.unsignedIntegerValue);
            NSColor *b = Background(shownSample, index.unsignedIntegerValue), *c = Background(expected, index.unsignedIntegerValue);
            same = same && ((f == nil && g == nil) || Same(f, g, .002)) && ((b == nil && c == nil) || Same(b, c, .002));
        }
        same = same && Background(shownSample, lineRange.location) != nil
                    && !Same(Foreground(shownSample, enclosedRange.location), Foreground(shownSample, NSMaxRange(enclosedRange)), .002)
                    && !Same(Background(shownSample, enclosedRange.location + 4), Background(shownSample, NSMaxRange(enclosedRange)), .002);
        CHECK(same, @"the list shows all the theme's colors (coloring %@, line %@, block cursor %@, braces %@, enclosed %@)",
              setting[0], setting[1], setting[2], setting[3], setting[4]);
        [table keyDown:Space(window)];
        CheckClosed(list, @"after the sample with the settings of highlights");
    }
    SetDefaults();
    // Of these presses of the Space bar, only the four with a modifier key went on to the views around the list.
    NSArray<NSString *> *modified = @[@" ", @" ", @" ", @" "];
    CHECK([keysLeft isEqual:modified], @"the keys left to the next responder: %@", keysLeft);
    [keysLeft removeAllObjects];

    // A name typed to select its row may have a space: the Space bar inside the name is part of it, and shows nothing.
    // (A machine that stalls between two keys ends the name by itself: the typing is then tried again.)
    CHECK([titles containsObject:@"Extra 5"] && [titles containsObject:@"Extra 4"] && [titles indexOfObject:@"Extra 1"] < [titles indexOfObject:@"Extra 5"], @"themes with a space in their names");
    for (int attempt = 0; ; attempt++) {
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        before = presented;
        NSDate *start = [NSDate date];
        TypeName(table, window, @"extra 5");
        if (-start.timeIntervalSinceNow > 0.3 && attempt < 5 && ![list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 5"]) {
            [list.preview close];
            EndTypedName();
            continue;
        }
        break;
    }
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 5"], @"typing \"extra 5\" selects Extra 5, not %@", list.titles[(NSUInteger)table.selectedRow]);
    CheckClosed(list, @"after a name with a space was typed");
    CHECK(presented == before && keysLeft.count == 0, @"the Space bar in a typed name asks for nothing and stays in the table: %@", keysLeft);
    // A shorter pause than AppKit's (0.625 seconds) leaves the name going on: the Space bar after it is still part of it.
    EndTypedName();
    for (int attempt = 0; ; attempt++) {
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        before = presented;
        NSDate *start = [NSDate date];
        TypeName(table, window, @"extra");
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        TypeName(table, window, @" 6");
        if (-start.timeIntervalSinceNow > 0.55 && attempt < 5 && ![list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 6"]) {
            [list.preview close];
            EndTypedName();
            continue;
        }
        break;
    }
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 6"] && presented == before, @"after a short pause, \"extra 6\" selects Extra 6, not %@", list.titles[(NSUInteger)table.selectedRow]);
    CheckClosed(list, @"after a name with a space was typed with a short pause");
    EndTypedName();
    for (int attempt = 0; ; attempt++) {
        // From the top of the list, as the names before: whether AppKit looks for a name above the selected row too
        // is not what is tested here.
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        NSDate *start = [NSDate date];
        TypeName(table, window, @"extra 5");
        // A machine too busy to type the name within AppKit's pause ends it early: typed again after the pause.
        if (-start.timeIntervalSinceNow > 0.3 && attempt < 5 && ![list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 5"]) {
            [list.preview close];
            EndTypedName();
            continue;
        }
        break;
    }
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 5"] && presented == before, @"after the name has ended, \"extra 5\" selects Extra 5, not %@ (%lu requests)",
          list.titles[(NSUInteger)table.selectedRow], (unsigned long)(presented - before));
    // After the pause that ends the name, the Space bar is the sample's again.
    EndTypedName();
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 5", @"after the Space bar once the typed name has ended");
    CHECK(keysLeft.count == 0, @"that Space bar ends in the list: %@", keysLeft);
    // With a sample shown, a typed name moves it to the row selected, and its space does not close it.
    EndTypedName();
    for (int attempt = 0; ; attempt++) {
        NSDate *start = [NSDate date];
        TypeName(table, window, @"extra 4");
        if (-start.timeIntervalSinceNow > 0.3 && attempt < 5 && ![list.preview.shownTitle isEqual:@"Extra 4"]) {
            EndTypedName();
            [table selectRowIndexes:[NSIndexSet indexSetWithIndex:[titles indexOfObject:@"Extra 5"]] byExtendingSelection:NO];
            if (list.preview.shownTitle == nil) [table keyDown:Space(window)];
            EndTypedName();
            continue;
        }
        break;
    }
    CheckShown(list, @"Extra 4", @"after another name was typed with a sample shown");
    EndTypedName();
    [table keyDown:Space(window)];
    CheckClosed(list, @"after the Space bar once that name has ended");
    CHECK(keysLeft.count == 0, @"no key was left to the next responder: %@", keysLeft);

    // The arrow keys go on choosing themes, and the sample follows: the next theme, beside its row, in the same
    // popover, also when the list scrolls to keep the row in view.
    [table scrollRowToVisible:0];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [table keyDown:Space(window)];
    CheckShown(list, titles[0], @"on the first row");
    NSPopover *following = list.preview.popover;
    NSRect firstVisible = table.visibleRect;
    for (NSUInteger row = 1; row < titles.count; row++) {
        [table keyDown:Arrow(window, YES)];
        CHECK(table.selectedRow == (NSInteger)row, @"the down arrow selects row %lu (%ld)", (unsigned long)row, (long)table.selectedRow);
        CheckShown(list, titles[row], [NSString stringWithFormat:@"after the down arrow to row %lu", (unsigned long)row]);
        CHECK(list.preview.popover == following && [owner.chosen.lastObject isEqual:titles[row]], @"the same popover follows to %@", titles[row]);
        NSTextView *shown = list.preview.shownSample;
        CHECK(Same(shown.backgroundColor, Opaque(Theme(folder, titles[row]), @"EditorBackground"), .002), @"the sample is that of %@", titles[row]);
    }
    CHECK(!NSEqualRects(firstVisible, table.visibleRect), @"the list has scrolled to the last row");
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    CheckShown(list, titles.lastObject, @"a moment after the arrow keys");
    // The down arrow on the last row leaves the same row selected at the same place: the sample stays as it is, not
    // asked for again and not read again, also after its file was written with other colors. Moving to another row and
    // back reads the file again.
    NSString *lastPath = [[folder stringByAppendingPathComponent:titles.lastObject] stringByAppendingPathExtension:@"plist"];
    NSData *lastData = [NSData dataWithContentsOfFile:lastPath];
    NSColor *lastBackground = Opaque(Theme(folder, titles.lastObject), @"EditorBackground");
    NSMutableDictionary *rewritten = [Theme(folder, titles.lastObject) mutableCopy];
    rewritten[@"EditorBackground"] = @[@0.25, @0.5, @0.75, @1];
    NSTextView *kept = list.preview.shownSample;
    NSUInteger asked = presented;
    NSPoint lastOrigin = table.enclosingScrollView.contentView.bounds.origin;
    [table keyDown:Arrow(window, YES)];
    CheckShown(list, titles.lastObject, @"after the down arrow on the last row");
    CHECK(list.preview.shownSample == kept && list.preview.popover == following && presented == asked
          && NSEqualPoints(lastOrigin, table.enclosingScrollView.contentView.bounds.origin), @"the sample stays as it is (%lu requests)", (unsigned long)(presented - asked));
    CHECK([rewritten writeToFile:lastPath atomically:YES], @"the file of the theme shown is written again");
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    [table keyDown:Arrow(window, YES)];
    CheckShown(list, titles.lastObject, @"after the down arrow with the file written again");
    CHECK(list.preview.shownSample == kept && presented == asked && Same(kept.backgroundColor, lastBackground, .002),
          @"the sample keeps the colors it was opened with (%lu requests): %@", (unsigned long)(presented - asked), kept.backgroundColor);
    [table keyDown:Arrow(window, NO)];
    CheckShown(list, titles[titles.count - 2], @"after the up arrow from the last row");
    [table keyDown:Arrow(window, YES)];
    CheckShown(list, titles.lastObject, @"back on the last row");
    CHECK(list.preview.popover == following && list.preview.shownSample != kept
          && Same(list.preview.shownSample.backgroundColor, [NSColor colorWithRed:0.25 green:0.5 blue:0.75 alpha:1], .002),
          @"back on its row, the sample has the colors the file has now: %@", list.preview.shownSample.backgroundColor);
    CHECK([lastData writeToFile:lastPath atomically:YES], @"the file is as it was");
    [table keyDown:Arrow(window, NO)];
    CheckShown(list, titles[titles.count - 2], @"after the up arrow");
    // Without a sample shown, the arrow keys show none.
    [table keyDown:Escape(window)];
    [table keyDown:Arrow(window, NO)];
    CheckClosed(list, @"after an arrow key with nothing shown");
    CHECK(table.selectedRow == (NSInteger)titles.count - 3, @"the arrow key still selects");
    // An arrow key held down: the list scrolls to the selected row at once, as Finder's list view does, so the row is
    // in sight after every repeat of the key before the run loop runs again. With the system's scroll animation the
    // selection outran the scroll and the list stopped with the selected row out of sight.
    // A window kept off screen does not animate scrolling, so the list's own way of scrolling is checked too: the
    // table puts a row in sight itself, as the menu shortcut list does, and not with NSTableView's animated scroll.
    CHECK(class_getMethodImplementation(table.class, @selector(scrollRowToVisible:)) != class_getMethodImplementation(NSTableView.class, @selector(scrollRowToVisible:)),
          @"the theme list scrolls to a row at once, without the system's scroll animation");
    CHECK(!NSEqualRects(table.visibleRect, table.bounds), @"the list is longer than its view");
    CountSystemRowScrolls(YES);
    for (NSInteger row = table.selectedRow - 1; row >= 0; row--) {
        [table keyDown:HeldArrow(window, NO)];
        CHECK(table.selectedRow == row && NSContainsRect(NSInsetRect(table.visibleRect, 0, -0.5), [table rectOfRow:row]),
              @"the up arrow held: row %ld selected and in sight at once (%ld, %@ in %@)", (long)row, (long)table.selectedRow,
              NSStringFromRect([table rectOfRow:row]), NSStringFromRect(table.visibleRect));
    }
    for (NSInteger row = 1; row < (NSInteger)titles.count; row++) {
        [table keyDown:HeldArrow(window, YES)];
        CHECK(table.selectedRow == row && NSContainsRect(NSInsetRect(table.visibleRect, 0, -0.5), [table rectOfRow:row]),
              @"the down arrow held: row %ld selected and in sight at once (%ld, %@ in %@)", (long)row, (long)table.selectedRow,
              NSStringFromRect([table rectOfRow:row]), NSStringFromRect(table.visibleRect));
    }
    CountSystemRowScrolls(NO);
    CHECK(systemRowScrolls == 0, @"the held arrow keys never scrolled with NSTableView's own animated scroll (%lu times)", (unsigned long)systemRowScrolls);
    CheckClosed(list, @"after arrow keys held with nothing shown");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:titles.count - 3] byExtendingSelection:NO];
    [table scrollRowToVisible:(NSInteger)titles.count - 3];

    // Scrolling the list moves the sample with its row, as it is: the same popover and the same view, not read again
    // from the file, beside the row where it is now. The sample closes when its row has left the view.
    [table keyDown:Space(window)];
    CheckShown(list, titles[titles.count - 3], @"before scrolling");
    NSClipView *clip = table.enclosingScrollView.contentView;
    NSTextView *scrolled = list.preview.shownSample;
    NSPopover *scrolling = list.preview.popover;
    NSUInteger beforeScroll = presented;
    [clip scrollToPoint:NSMakePoint(0, clip.bounds.origin.y - 10)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    CheckShown(list, titles[titles.count - 3], @"after the list scrolled a little");
    CHECK(list.preview.shownSample == scrolled && list.preview.popover == scrolling && presented == beforeScroll + 1,
          @"the sample moved with its row as it is (%lu requests)", (unsigned long)(presented - beforeScroll));
    // A change of the list's bounds that does not scroll it leaves the sample where it is.
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:clip];
    CHECK(presented == beforeScroll + 1 && list.preview.shownSample == scrolled, @"the list told of its bounds without scrolling");
    // A key that selects a row beyond the edge of the view scrolls the list with an animation that goes on after the
    // key: the sample of the row selected moves with it while the list scrolls on.
    NSInteger edge = [table rowAtPoint:NSMakePoint(NSMidX(table.bounds), NSMaxY(table.visibleRect) - 1)];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)edge - 1] byExtendingSelection:NO];
    CheckShown(list, titles[(NSUInteger)edge - 1], @"on the row above the edge of the view");
    [table keyDown:Arrow(window, YES)];
    CheckShown(list, titles[(NSUInteger)edge], @"after the down arrow to the row at the edge");
    NSTextView *moving = list.preview.shownSample;
    [clip scrollToPoint:NSMakePoint(0, clip.bounds.origin.y + 7)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    CheckShown(list, titles[(NSUInteger)edge], @"while the list scrolls on after the key");
    [clip scrollToPoint:NSMakePoint(0, clip.bounds.origin.y + 7)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    CheckShown(list, titles[(NSUInteger)edge], @"when the list has scrolled on after the key");
    CHECK(list.preview.shownSample == moving && list.preview.popover == scrolling, @"the sample that the key showed moves as it is");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)titles.count - 3] byExtendingSelection:NO];
    CheckShown(list, titles[titles.count - 3], @"before scrolling away");
    [clip scrollToPoint:NSMakePoint(0, 0)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    CheckClosed(list, @"after the list scrolled its row out of view");
    // The Space bar brings the selected row back into view for its sample.
    [table keyDown:Space(window)];
    CheckShown(list, titles[titles.count - 3], @"after the Space bar on a row out of view");
    // A selection made for a row out of view shows nothing in the air.
    [clip scrollToPoint:NSMakePoint(0, 0)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    CheckClosed(list, @"after scrolling away again");

    // A key that scrolls the list and leaves the selection where it is (End) moves the sample with its row while the
    // row stays in view, and closes it when the row leaves the view (Home).
    // The list stands 60 points above its end, whatever the number of themes, so that a row is in view before and
    // after End.
    CGFloat end = NSHeight(table.bounds) - NSHeight(clip.bounds);
    [clip scrollToPoint:NSMakePoint(0, end - 60)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    NSInteger staying = [table rowAtPoint:NSMakePoint(NSMidX(table.bounds), end + 40)];
    CHECK(staying >= 0 && NSContainsRect(table.visibleRect, [table rectOfRow:staying]) && end > 100, @"a row in view now and at the end of the list: %ld, %g, %@ in %@", (long)staying, end,
          NSStringFromRect(table.visibleRect), NSStringFromRect(table.bounds));
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)staying] byExtendingSelection:NO];
    [table keyDown:Space(window)];
    CheckShown(list, titles[(NSUInteger)staying], @"before End");
    CHECK(clip.bounds.origin.y == end - 60, @"the row was in view: the list has not scrolled for its sample");
    NSTextView *beforeEnd = list.preview.shownSample;
    [table keyDown:FunctionKey(window, NSEndFunctionKey, 119)];
    CHECK(clip.bounds.origin.y == end && table.selectedRow == staying && NSHeight(RowRect(list, titles[(NSUInteger)staying])) == 24,
          @"End scrolls the list, keeps the selection and leaves its row in view: %@ %@", NSStringFromPoint(clip.bounds.origin), NSStringFromRect(RowRect(list, titles[(NSUInteger)staying])));
    CheckShown(list, titles[(NSUInteger)staying], @"after End");
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    CheckShown(list, titles[(NSUInteger)staying], @"a moment after End");
    CHECK(list.preview.shownSample == beforeEnd, @"End moved the sample as it is");
    [table keyDown:FunctionKey(window, NSHomeFunctionKey, 115)];
    CHECK(clip.bounds.origin.y == 0 && table.selectedRow == staying && NSIsEmptyRect(RowRect(list, titles[(NSUInteger)staying])),
          @"Home scrolls the list to its top and keeps the selection out of view: %@", NSStringFromPoint(clip.bounds.origin));
    CheckClosed(list, @"after Home");
    [keysLeft removeAllObjects];

    // Reading the list again closes it; so does the list when the colors of the theme shown were saved, when the theme
    // is renamed, and when it is gone.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:[titles indexOfObject:@"Extra 1"]] byExtendingSelection:NO];
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 1", @"before the list is read again");
    [list reload];
    CheckClosed(list, @"after the list was read again");
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 1", @"before another theme's colors are saved");
    [list refreshTitle:@"Extra 2"];
    CheckShown(list, @"Extra 1", @"after another theme's colors were saved");
    [list refreshTitle:@"Extra 1"];
    CheckClosed(list, @"after its colors were saved");
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 1", @"before the rename");
    // The new name keeps the theme's place in the list, so that nothing else (the list scrolling to it) closes the sample.
    NSTableCellView *cell = [table viewAtColumn:0 row:table.selectedRow makeIfNecessary:YES];
    cell.textField.stringValue = @"Extra 1b";
    [(id<NSTextFieldDelegate>)list controlTextDidEndEditing:[NSNotification notificationWithName:NSControlTextDidEndEditingNotification object:cell.textField]];
    CHECK([list.titles containsObject:@"Extra 1b"] && ![list.titles containsObject:@"Extra 1"], @"the theme is renamed: %@", list.titles);
    CheckClosed(list, @"after the theme shown was renamed");
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 1b", @"under the new name");
    CHECK([NSFileManager.defaultManager removeItemAtPath:[folder stringByAppendingPathComponent:@"Extra 1b.plist"] error:NULL], @"the file is removed");
    [list themeWentMissing:@"Extra 1b"];
    CheckClosed(list, @"after the theme shown went missing");
    CHECK(![list.titles containsObject:@"Extra 1b"], @"the list no longer has it");
    // A theme whose file is gone, or is no theme, shows nothing.
    NSString *unreadable = @"Extra 2";
    [@"not a theme" writeToFile:[folder stringByAppendingPathComponent:@"Extra 2.plist"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    before = presented;
    owner.editingThemeTitle = unreadable;
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:[list.titles indexOfObject:unreadable]] byExtendingSelection:NO];
    [table keyDown:Space(window)];
    CheckClosed(list, @"for a file that is no theme");
    Click(Eye(list, unreadable));
    CheckClosed(list, @"after a click on the eye of a file that is no theme");
    CHECK(presented == before, @"nothing is asked for it");

    // Return begins the editing of the name of the selected theme: the sample closes, and stays closed while the name
    // is edited. So it does when the editing begins from the menu.
    [list reload];
    [window.contentView layoutSubtreeIfNeeded];
    NSUInteger returnRow = [list.titles indexOfObject:@"Extra 4"];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:returnRow] byExtendingSelection:NO];
    [table scrollRowToVisible:(NSInteger)returnRow];
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 4", @"before Return");
    before = presented;
    [table keyDown:Key(window, @"\r", 36, 0, NO)];
    NSTextView *nameEditor = [window.firstResponder isKindOfClass:NSTextView.class] ? (NSTextView *)window.firstResponder : nil;
    CHECK(nameEditor != nil && nameEditor.fieldEditor && [nameEditor.string isEqual:@"Extra 4"], @"Return begins the editing of the name: %@", window.firstResponder);
    CheckClosed(list, @"after Return began the editing of the name");
    CHECK(presented == before, @"nothing is asked for while the name is edited");
    CHECK([window makeFirstResponder:table] && [list.titles containsObject:@"Extra 4"], @"the name is left as it was");
    CheckClosed(list, @"after the editing");
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 4", @"before Rename");
    [list renameTheme:nil];
    CHECK([window.firstResponder isKindOfClass:NSTextView.class], @"Rename begins the editing of the name");
    CheckClosed(list, @"after Rename began the editing of the name");
    CHECK([window makeFirstResponder:table], @"the editing ends");

    // A click on the eye of the row whose name is being edited takes the name and shows the sample under the new name,
    // also where the new name moves the row. A name that cannot be taken leaves the theme its own: TeXShop tells why,
    // and the click shows no sample over that.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:returnRow] byExtendingSelection:NO];
    [list renameTheme:nil];
    nameEditor = [window.firstResponder isKindOfClass:NSTextView.class] ? (NSTextView *)window.firstResponder : nil;
    CHECK(nameEditor != nil && nameEditor.fieldEditor, @"the name of Extra 4 is being edited");
    nameEditor.string = @"ZZZ Renamed";
    NSButton *sameEye = Eye(list, @"Extra 4");
    Click(sameEye);
    CHECK(window.firstResponder == table && [list.titles containsObject:@"ZZZ Renamed"] && ![list.titles containsObject:@"Extra 4"]
          && [list.titles indexOfObject:@"ZZZ Renamed"] != returnRow, @"the click takes the new name, which moves the row: %@", list.titles);
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"ZZZ Renamed"], @"the renamed theme is selected");
    CheckShown(list, @"ZZZ Renamed", @"after a click on the eye of the row whose name was edited");
    [list.preview close];
    [list renameTheme:nil];
    nameEditor = [window.firstResponder isKindOfClass:NSTextView.class] ? (NSTextView *)window.firstResponder : nil;
    CHECK(nameEditor != nil && nameEditor.fieldEditor, @"the name of the renamed theme is being edited");
    nameEditor.string = @"Dracula";
    NSUInteger errorsBefore = owner.errors, askedBefore = presented;
    Click(Eye(list, @"ZZZ Renamed"));
    CHECK([list.titles containsObject:@"ZZZ Renamed"] && [list.titles[(NSUInteger)table.selectedRow] isEqual:@"ZZZ Renamed"] && window.firstResponder == table,
          @"a name in use is not taken");
    CHECK(owner.errors == errorsBefore + 1, @"TeXShop tells why the name was not taken: %lu messages", (unsigned long)(owner.errors - errorsBefore));
    CheckClosed(list, @"after a click on the eye of a row whose new name was not taken");
    CHECK(presented == askedBefore, @"no sample is asked for over the message");
    // Once the name was left as it was, the eye shows the sample.
    Click(Eye(list, @"ZZZ Renamed"));
    CheckShown(list, @"ZZZ Renamed", @"after a click on the eye once the name was left");
    [list renameTheme:nil];
    nameEditor = [window.firstResponder isKindOfClass:NSTextView.class] ? (NSTextView *)window.firstResponder : nil;
    CHECK(nameEditor != nil && nameEditor.fieldEditor, @"the name of the renamed theme is being edited again");
    CheckClosed(list, @"while the name is edited again");
    nameEditor.string = @"Dracula";
    errorsBefore = owner.errors;
    askedBefore = presented;
    Click(Eye(list, @"Dracula"));
    CHECK(owner.errors == errorsBefore + 1 && presented == askedBefore && window.firstResponder == table, @"a click on the eye of another row shows no sample over the message either");
    CheckClosed(list, @"after a click on the eye of another row whose name was not taken");
    // A name that is taken again leaves nothing of the failure behind.
    [list renameTheme:nil];
    nameEditor = [window.firstResponder isKindOfClass:NSTextView.class] ? (NSTextView *)window.firstResponder : nil;
    CHECK(nameEditor != nil && nameEditor.fieldEditor, @"the name is edited a third time");
    nameEditor.string = @"ZZZ Renamed";
    Click(Eye(list, @"ZZZ Renamed"));
    CheckShown(list, @"ZZZ Renamed", @"after a click on the eye of a row whose name was left as it was");
    [list.preview close];

    // While a name is being edited the keys are the name's, the Space bar too, and a click on an eye takes the name first.
    NSUInteger editedRow = [list.titles indexOfObject:@"Extra 3"];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:editedRow] byExtendingSelection:NO];
    [table scrollRowToVisible:(NSInteger)editedRow];
    [list renameTheme:nil];
    NSTextView *editor = [window.firstResponder isKindOfClass:NSTextView.class] ? (NSTextView *)window.firstResponder : nil;
    CHECK(editor != nil && editor.fieldEditor, @"the name of the theme is being edited: %@", window.firstResponder);
    [editor keyDown:Space(window)];
    CheckClosed(list, @"after the Space bar in a name");
    editor.string = @"Typed";
    Click(Eye(list, @"Dracula"));
    CHECK(window.firstResponder == table && [list.titles containsObject:@"Typed"] && ![list.titles containsObject:@"Extra 3"], @"the click takes the name typed: %@", list.titles);
    CheckShown(list, @"Dracula", @"after a click on an eye while a name was edited");
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Dracula"], @"its row is selected");

    // The sample closes when the list leaves its window, and with the list hidden.
    [list.view removeFromSuperview];
    CheckClosed(list, @"after the list left its window");
    before = presented;
    [list toggleQuickLook:nil];
    CheckClosed(list, @"outside a window");
    CHECK(presented == before, @"nothing is asked for outside a window");
    window = Host(list.view, 320, [NSAppearance appearanceNamed:NSAppearanceNameAqua]);
    [list toggleQuickLook:nil];
    CheckShown(list, @"Dracula", @"in a window again");
    list.view.hidden = YES;
    CheckClosed(list, @"with the list hidden");
    list.view.hidden = NO;
}

#pragma mark Themes changed elsewhere

static void Spin(NSTimeInterval seconds)
{
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static NSData *ThemeData(NSDictionary *theme)
{
    return [NSPropertyListSerialization dataWithPropertyList:theme format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}

// The sample shows what the theme's file held when it was opened, and it closes when TeXShop or the window is left.
// A theme whose file was renamed elsewhere, or cannot be read, opens none, and a click on its eye changes nothing.
// `scratch`: the folder of this run, where the folder of themes is made.
// TeXShop's themes and six more, Extra 1 to Extra 6, in a new folder `name` of `scratch`.
static NSString *ExtraThemes(NSString *bundled, NSString *scratch, NSString *name)
{
    NSString *folder = [scratch stringByAppendingPathComponent:name];
    [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
    CHECK([NSFileManager.defaultManager copyItemAtPath:bundled toPath:folder error:NULL], @"a folder of themes of its own");
    for (int n = 1; n <= 6; n++) {
        NSMutableDictionary *more = [Theme(folder, @"LiteTheme") mutableCopy];
        more[@"Title"] = [NSString stringWithFormat:@"Extra %d", n];
        CHECK([more writeToFile:[[folder stringByAppendingPathComponent:more[@"Title"]] stringByAppendingPathExtension:@"plist"] atomically:YES], @"Extra %d", n);
    }
    return folder;
}

static NSString *ThemePath(NSString *folder, NSString *title)
{
    return [[folder stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"];
}

static void Rename(NSString *folder, NSString *from, NSString *to)
{
    CHECK(rename(ThemePath(folder, from).fileSystemRepresentation, ThemePath(folder, to).fileSystemRepresentation) == 0, @"%@ is renamed %@", from, to);
}

static NSString *SelectedTitle(TSSettingsThemeList *list)
{
    NSInteger row = list.tableView.selectedRow;
    return row >= 0 && (NSUInteger)row < list.titles.count ? list.titles[(NSUInteger)row] : @"(none)";
}

// A list in Settings, in a window that is not on screen: Light Mode has `light`, the theme edited is `editing`.
static TSSettingsThemeList *SettingsList(ToldSettings *settings, NSString *folder, NSString *bundled, NSString *light, NSString *editing)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:light forKey:DefaultLiteThemeKey];
    [defaults setObject:@"DarkTheme" forKey:DefaultDarkThemeKey];
    settings.store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:folder isDirectory:YES]];
    settings.editingThemeTitle = editing;
    TSSettingsThemeList *list = List(folder, bundled, settings);
    settings.themeList = list;
    settings.window = Host(list.view, 320, [NSAppearance appearanceNamed:NSAppearanceNameAqua]);
    settings->_prefsWindow.visible = YES;
    [settings loadEditingTheme];
    [list reload];
    [settings.window.contentView layoutSubtreeIfNeeded];
    CHECK([SelectedTitle(list) isEqual:editing], @"the row of %@ is selected: %@", editing, SelectedTitle(list));
    return list;
}

// The down arrow from Extra 2 onto Extra 3, after Extra 3 was renamed elsewhere in case only (`change` "case"), to
// another name ("name") or cannot be read ("unreadable"), with its sample shown (`open`) or not. Light Mode has Extra
// 3. What it led to: what Settings was told, the row selected, the theme edited, the themes of Light and Dark Mode, and
// the errors.
static NSString *ArrowOntoChanged(NSString *bundled, NSString *scratch, NSString *change, BOOL open)
{
    NSString *folder = ExtraThemes(bundled, scratch, [NSString stringWithFormat:@"Themes-arrow-%@-%d", change, open]);
    ToldSettings *settings = [ToldSettings new];
    TSSettingsThemeList *list = SettingsList(settings, folder, bundled, @"Extra 3", @"Extra 2");
    NSWindow *window = settings.window;
    NSTableView *table = list.tableView;
    if (open) {
        [table keyDown:Space(window)];
        CheckShown(list, @"Extra 2", @"before the down arrow");
    }
    if ([change isEqual:@"case"]) Rename(folder, @"Extra 3", @"EXTRA 3");
    else if ([change isEqual:@"name"]) Rename(folder, @"Extra 3", @"Renamed");
    else CHECK([[@"not a theme" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:ThemePath(folder, @"Extra 3") atomically:YES], @"Extra 3 cannot be read");
    [settings.told removeAllObjects];
    settings.errors = 0;
    NSUInteger asked = presented;
    [table keyDown:Arrow(window, YES)];
    Spin(0.1);
    NSString *when = [NSString stringWithFormat:@"%@, the down arrow %@", change, open ? @"with the sample shown" : @"without a sample"];
    CheckClosed(list, when);
    CHECK(presented == asked, @"%@: no sample is asked for (%lu)", when, (unsigned long)(presented - asked));
    NSString *result = [NSString stringWithFormat:@"told [%@], selected %@, edited %@, Light Mode %@, Dark Mode %@, errors %lu",
                        [settings.told componentsJoinedByString:@", "], SelectedTitle(list), settings.editingThemeTitle, settings.lightThemeTitle,
                        settings.darkThemeTitle, (unsigned long)settings.errors];
    [list.view removeFromSuperview];
    return result;
}

// The arrow keys select rows with the sample shown just as without it. Selecting a theme renamed elsewhere or that
// cannot be read is Settings' own business (it may say so, edit another and give Light Mode TeXShop's theme), the same
// either way; the sample follows only to a theme it can show and otherwise closes, with no new one asked for.
static void CheckArrowOntoChanged(NSString *bundled, NSString *scratch)
{
    SetDefaults();
    // Whether a theme renamed in case only is still read under its old name depends on the volume (not on a volume
    // whose names differ in case): Settings then edits it, or says it is gone.
    NSString *probe = [scratch stringByAppendingPathComponent:@"Case probe"];
    [NSFileManager.defaultManager removeItemAtPath:probe error:NULL];
    CHECK([NSFileManager.defaultManager createDirectoryAtPath:probe withIntermediateDirectories:YES attributes:nil error:NULL], @"a folder to try the volume");
    CHECK([NSData.data writeToFile:ThemePath(probe, @"Probe") atomically:NO], @"a file to try the volume");
    Rename(probe, @"Probe", @"PROBE");
    BOOL oldNameReads = [NSFileManager.defaultManager fileExistsAtPath:ThemePath(probe, @"Probe")];
    for (NSString *change in @[@"case", @"name", @"unreadable"]) {
        NSString *without = ArrowOntoChanged(bundled, scratch, change, NO), *with = ArrowOntoChanged(bundled, scratch, change, YES);
        CHECK([with isEqual:without], @"%@: the down arrow with the sample shown leads to what it does without:\n  with:    %@\n  without: %@", change, with, without);
        BOOL error = ![change isEqual:@"case"] || !oldNameReads;
        CHECK([without containsString:@"told [choose Extra 3"] && [without hasSuffix:error ? @"errors 1" : @"errors 0"],
              @"%@: Settings is told of the choice and handles it: %@", change, without);
    }
    [NSUserDefaults.standardUserDefaults removeObjectForKey:DefaultLiteThemeKey];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:DefaultDarkThemeKey];
}

// Back in TeXShop after the theme edited was renamed elsewhere in case only, its sample closed when TeXShop was left:
// what Settings makes of it (the theme edited, the row the list selects) is as before Quick Look. The Space bar opens
// the sample of the row selected then, whichever it is, under the name the list shows.
static void CheckComingBack(NSString *bundled, NSString *scratch)
{
    SetDefaults();
    NSString *folder = ExtraThemes(bundled, scratch, @"Themes-back");
    ToldSettings *settings = [ToldSettings new];
    TSSettingsThemeList *list = SettingsList(settings, folder, bundled, @"LiteTheme", @"Extra 2");
    NSWindow *window = settings.window;
    NSTableView *table = list.tableView;
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 2", @"the theme edited");
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp];
    CheckClosed(list, @"after TeXShop was left");
    Rename(folder, @"Extra 2", @"EXTRA 2");
    [settings themesMayHaveChangedOutside:nil];
    Spin(0.2);
    CheckClosed(list, @"back in TeXShop");
    CHECK([list.titles containsObject:@"EXTRA 2"] && ![list.titles containsObject:@"Extra 2"], @"the list read again has the new name: %@", list.titles);
    NSString *selected = SelectedTitle(list);
    NSUInteger asked = presented;
    [table keyDown:Space(window)];
    if ([selected isEqual:@"(none)"]) {
        CheckClosed(list, @"the Space bar with no row selected");
        CHECK(presented == asked, @"no sample is asked for with no row selected");
    } else {
        CheckShown(list, selected, @"the Space bar back in TeXShop");
        CHECK(presented == asked + 1 && Same(list.preview.shownSample.backgroundColor, Opaque(Theme(folder, selected), @"EditorBackground"), .002),
              @"the sample of the row selected, %@, opened once with its colors", selected);
        [table keyDown:Space(window)];
        CheckClosed(list, @"the Space bar again");
    }
    [list.view removeFromSuperview];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:DefaultLiteThemeKey];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:DefaultDarkThemeKey];
}

static void CheckOutsideChanges(NSString *bundled, NSString *scratch)
{
    SetDefaults();
    NSString *folder = ExtraThemes(bundled, scratch, @"Themes-outside");
    Owner *owner = [Owner new];
    owner.chosen = [NSMutableArray array];
    owner.changes = [NSMutableArray array];
    owner.lightThemeTitle = @"LiteTheme";
    owner.darkThemeTitle = @"DarkTheme";
    owner.editingThemeTitle = @"LiteTheme";
    TSSettingsThemeList *list = List(folder, bundled, owner);
    NSWindow *window = Host(list.view, 320, [NSAppearance appearanceNamed:NSAppearanceNameAqua]);
    owner.window = window;
    [list reload];
    [window.contentView layoutSubtreeIfNeeded];
    TSSettingsThemePreview *preview = list.preview;
    NSTableView *table = list.tableView;
    NSString *(^path)(NSString *) = ^NSString *(NSString *title) { return [[folder stringByAppendingPathComponent:title] stringByAppendingPathExtension:@"plist"]; };
    NSDictionary *extra = Theme(folder, @"Extra 6");
    NSDictionary *(^withBackground)(NSDictionary *, double) = ^NSDictionary *(NSDictionary *theme, double red) {
        NSMutableDictionary *changed = [theme mutableCopy];
        changed[@"EditorBackground"] = @[@(red), @0.5, @0.75, @1];
        return changed;
    };
    BOOL (^shows)(double) = ^BOOL(double red) {
        return Same(preview.shownSample.backgroundColor, [NSColor colorWithRed:red green:0.5 blue:0.75 alpha:1], .002);
    };
    void (^save)(NSString *, double) = ^(NSString *title, double red) {
        CHECK([ThemeData(withBackground(extra, red)) writeToFile:path(title) atomically:YES], @"%@ is saved", title);
    };

    // The sample is what the file held when it was opened: a file written while it is shown, with TeXShop in front,
    // leaves it as it is. The sample that follows the selection back to the theme reads it again.
    save(@"Extra 6", 0.2);
    Click(Eye(list, @"Extra 6"));
    CheckShown(list, @"Extra 6", @"opened");
    CHECK(shows(0.2), @"with the colors the file has: %@", preview.shownSample.backgroundColor);
    NSUInteger before = presented;
    NSTextView *kept = preview.shownSample;
    save(@"Extra 6", 0.25);
    CHECK([ThemeData(withBackground(extra, 0.3)) writeToFile:path(@"Extra 6") atomically:NO], @"the file is written into");
    Spin(0.3);
    CHECK(presented == before && preview.shownSample == kept && shows(0.2), @"a file changed while its sample is shown leaves the sample as it was opened");
    [table keyDown:Arrow(window, NO)];
    CheckShown(list, @"Extra 5", @"after the up arrow");
    [table keyDown:Arrow(window, YES)];
    CheckShown(list, @"Extra 6", @"back after the down arrow");
    CHECK(shows(0.3), @"the sample that comes back reads the file again: %@", preview.shownSample.backgroundColor);

    // TeXShop left (to change a theme in another application): the sample closes. Opened again, it reads the file.
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp];
    CheckClosed(list, @"after TeXShop was left");
    save(@"Extra 6", 0.45);
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 6", @"opened again");
    CHECK(shows(0.45), @"opened again, the sample has the colors the file has now: %@", preview.shownSample.backgroundColor);

    // The window minimized or closed: the sample closes. Another window does not close it.
    NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    other.releasedWhenClosed = NO;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillMiniaturizeNotification object:other];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:other];
    CheckShown(list, @"Extra 6", @"after another window was minimized and closed");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillMiniaturizeNotification object:window];
    CheckClosed(list, @"after the window was minimized");
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 6", @"opened after the window came back");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:window];
    CheckClosed(list, @"after the window closed");
    // The scrollers change between legacy and overlay ones: the sample, sized for the scrollers it had, closes.
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 6", @"opened again after the window closed");
    [NSNotificationCenter.defaultCenter postNotificationName:NSPreferredScrollerStyleDidChangeNotification object:nil];
    CheckClosed(list, @"after the scrollers changed");

    // The theme for Light Mode is renamed elsewhere, and the list, not read again, has the old name; another row is
    // selected. A click on the eye of the old name, renamed in case only or to another name, changes nothing: no
    // sample, the same row selected, Settings told nothing, no error, and the mark of Light Mode where it was.
    owner.lightThemeTitle = @"Extra 3";
    [list reload];
    SelectTitle(list, @"Extra 2");
    before = presented;
    NSArray<NSString *> *titles = list.titles;
    NSUInteger chosen = owner.chosen.count, changes = owner.changes.count, errors = owner.errors;
    NSString *editing = owner.editingThemeTitle;
    NSString *light = Text(@"catalog.appearance.0.0.title");
    CHECK([Marks(list, @"Extra 3") containsObject:light], @"the row of Extra 3 has the mark of Light Mode: %@", Marks(list, @"Extra 3"));
    void (^nothing)(NSString *) = ^(NSString *when) {
        CheckClosed(list, when);
        CHECK(presented == before, @"%@: no sample is asked for", when);
        CHECK([list.titles isEqual:titles] && [list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 2"], @"%@: the list and its selection stay: %@ %@",
              when, list.titles, list.titles[(NSUInteger)table.selectedRow]);
        CHECK(owner.chosen.count == chosen && owner.changes.count == changes && owner.errors == errors && [owner.editingThemeTitle isEqual:editing]
              && [owner.lightThemeTitle isEqual:@"Extra 3"], @"%@: Settings is told nothing: %@ %@ %lu", when, owner.chosen, owner.changes, (unsigned long)owner.errors);
        CHECK([Marks(list, @"Extra 3") containsObject:light], @"%@: the mark of Light Mode stays: %@", when, Marks(list, @"Extra 3"));
    };
    CHECK(rename(path(@"Extra 3").fileSystemRepresentation, path(@"EXTRA 3").fileSystemRepresentation) == 0, @"Extra 3 is renamed in case only");
    Click(Eye(list, @"Extra 3"));
    nothing(@"a click on the eye of a theme renamed in case only");
    CHECK(rename(path(@"EXTRA 3").fileSystemRepresentation, path(@"Renamed").fileSystemRepresentation) == 0, @"it is renamed again");
    Click(Eye(list, @"Extra 3"));
    nothing(@"a click on the eye of a theme renamed");
    // The Space bar on the selected row whose theme was renamed changes nothing either.
    CHECK(rename(path(@"Extra 2").fileSystemRepresentation, path(@"EXTRA 2").fileSystemRepresentation) == 0, @"Extra 2 is renamed in case only");
    [table keyDown:Space(window)];
    nothing(@"the Space bar on the selected row of a theme renamed");
    // A theme whose file cannot be read: the same.
    CHECK([[@"not a theme" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path(@"Extra 1") atomically:YES], @"Extra 1 cannot be read");
    Click(Eye(list, @"Extra 1"));
    nothing(@"a click on the eye of a theme that cannot be read");
    // The eye of another theme in the list selects its row and opens its sample.
    Click(Eye(list, @"Extra 4"));
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 4"] && owner.chosen.count == chosen + 1 && [owner.chosen.lastObject isEqual:@"Extra 4"],
          @"the eye of another theme selects its row: %@", owner.chosen);
    CheckShown(list, @"Extra 4", @"after a click on the eye of another theme");
    // From the sample of one theme to that of another by its eye: the sample is opened once, with the colors read.
    before = presented;
    Click(Eye(list, @"Extra 5"));
    CheckShown(list, @"Extra 5", @"after a click on the eye of a theme while another's sample was shown");
    CHECK(presented == before + 1 && [list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 5"], @"opened once (%lu requests)", (unsigned long)(presented - before));
    // Read again (as when Settings comes to the front), the list has the new names, and their eyes open them.
    [preview close];
    [list reload];
    CHECK([list.titles containsObject:@"Renamed"] && [list.titles containsObject:@"EXTRA 2"] && ![list.titles containsObject:@"Extra 3"], @"the list read again: %@", list.titles);
    Click(Eye(list, @"Renamed"));
    CheckShown(list, @"Renamed", @"under its new name");
    [preview close];
    owner.lightThemeTitle = @"LiteTheme";
    [list reload];

    // While the name of a theme is being edited, another theme is renamed elsewhere in case only. A click on the eye
    // of that row takes the name typed; the list read again for it has the new name only, and the click does no more.
    SelectTitle(list, @"Extra 5");
    [list renameTheme:nil];
    NSTextView *editor = [window.firstResponder isKindOfClass:NSTextView.class] ? (NSTextView *)window.firstResponder : nil;
    CHECK(editor != nil && editor.fieldEditor, @"the name of Extra 5 is being edited: %@", window.firstResponder);
    editor.string = @"Edited";
    CHECK(rename(path(@"Extra 4").fileSystemRepresentation, path(@"EXTRA 4").fileSystemRepresentation) == 0, @"Extra 4 is renamed in case only");
    before = presented;
    Click(Eye(list, @"Extra 4"));
    CHECK(window.firstResponder == table && [list.titles containsObject:@"Edited"] && [list.titles containsObject:@"EXTRA 4"] && ![list.titles containsObject:@"Extra 4"],
          @"the click takes the name typed, and the list has the new name of the other theme: %@", list.titles);
    CheckClosed(list, @"after a click on the eye of a name gone");
    CHECK(presented == before && [list.titles[(NSUInteger)table.selectedRow] isEqual:@"Edited"], @"the click does no more: %@", list.titles[(NSUInteger)table.selectedRow]);
    Click(Eye(list, @"EXTRA 4"));
    CheckShown(list, @"EXTRA 4", @"after a click on the eye of the new name");
    [preview close];
    [list.view removeFromSuperview];
}

// Settings scrolls its pane around the list: when the pane scrolls, the sample moves with its row, as when the list
// scrolls, and closes when the row has left the view.
static void CheckOuterScrolling(NSString *bundled, NSString *scratch)
{
    SetDefaults();
    Owner *owner = [Owner new];
    owner.chosen = [NSMutableArray array];
    owner.lightThemeTitle = @"LiteTheme";
    owner.darkThemeTitle = @"DarkTheme";
    owner.editingThemeTitle = @"LiteTheme";
    NSString *folder = [scratch stringByAppendingPathComponent:@"Themes-pane"];
    [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
    CHECK([NSFileManager.defaultManager copyItemAtPath:bundled toPath:folder error:NULL], @"a folder of themes of its own");
    TSSettingsThemeList *list = List(folder, bundled, owner);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 320) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    NSScrollView *pane = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 360, 320)];
    pane.hasVerticalScroller = YES;
    Backdrop *document = [[Backdrop alloc] initWithFrame:NSMakeRect(0, 0, 360, 1200)];
    pane.documentView = document;
    window.contentView = pane;
    [document addSubview:list.view];
    [NSLayoutConstraint activateConstraints:@[
        [list.view.leadingAnchor constraintEqualToAnchor:document.leadingAnchor constant:20],
        [list.view.trailingAnchor constraintEqualToAnchor:document.trailingAnchor constant:-20],
        [list.view.topAnchor constraintEqualToAnchor:document.topAnchor constant:20],
    ]];
    owner.window = window;
    [list reload];
    [document layoutSubtreeIfNeeded];
    NSClipView *clip = pane.contentView;
    [clip scrollToPoint:NSMakePoint(0, NSHeight(document.frame) - NSHeight(clip.bounds) - 10)];
    [pane reflectScrolledClipView:clip];
    NSString *first = list.titles.firstObject;
    Click(Eye(list, first));
    CheckShown(list, first, @"in a pane that scrolls");
    NSPoint placed = clip.bounds.origin;
    // A change of the pane's bounds that does not scroll it leaves the sample where it is.
    NSUInteger beforeNews = presented;
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:clip];
    CheckShown(list, first, @"after the pane told of its bounds without scrolling");
    CHECK(presented == beforeNews, @"news of bounds that did not scroll moves nothing");
    NSTextView *inPane = list.preview.shownSample;
    NSUInteger beforePane = presented;
    [clip scrollToPoint:NSMakePoint(0, placed.y - 8)];
    [pane reflectScrolledClipView:clip];
    CheckShown(list, first, @"after the pane scrolled");
    CHECK(list.preview.shownSample == inPane && presented == beforePane + 1, @"the sample moved with its row as it is");
    [clip scrollToPoint:NSMakePoint(0, placed.y)];
    [pane reflectScrolledClipView:clip];
    CheckShown(list, first, @"after the pane scrolled back");
    CHECK(list.preview.shownSample == inPane && presented == beforePane + 2, @"the sample moved back with its row as it is");
    // The pane scrolls the row out of view: the sample closes.
    [clip scrollToPoint:NSZeroPoint];
    [pane reflectScrolledClipView:clip];
    CHECK(NSIsEmptyRect(RowRect(list, first)), @"the row of %@ is out of view", first);
    CheckClosed(list, @"after the pane scrolled the row out of view");
    [clip scrollToPoint:placed];
    [pane reflectScrolledClipView:clip];

    // The pane is scrolled first, so that it hides the first rows of the list and part of the next. With the sample
    // shown on that row, the up arrow selects rows hidden by the pane: each is brought into view, as far as needed,
    // and the sample follows it.
    NSTableView *table = list.tableView;
    NSClipView *inner = table.enclosingScrollView.contentView;
    // Scrolls the pane so that its top is `cut` points below the top of a row.
    void (^cutPane)(NSInteger, CGFloat) = ^(NSInteger row, CGFloat cut) {
        NSRect rect = [document convertRect:[table rectOfRow:row] fromView:table];
        [clip scrollToPoint:NSMakePoint(0, NSMaxY(rect) - cut - NSHeight(clip.bounds))];
        [pane reflectScrolledClipView:clip];
    };
    // Presses the up arrow and checks that the sample follows to `row`, in view, with the list and the pane scrolled.
    void (^up)(NSInteger, CGFloat, CGFloat) = ^(NSInteger row, CGFloat listScroll, CGFloat paneScroll) {
        NSPopover *following = list.preview.popover;
        NSPoint listBefore = inner.bounds.origin, paneBefore = clip.bounds.origin;
        [table keyDown:Arrow(window, NO)];
        CHECK(table.selectedRow == row, @"the up arrow selects row %ld", (long)row);
        CHECK(NSHeight(RowRect(list, list.titles[(NSUInteger)row])) == 24, @"row %ld is brought into view: %@", (long)row, NSStringFromRect(RowRect(list, list.titles[(NSUInteger)row])));
        CheckShown(list, list.titles[(NSUInteger)row], [NSString stringWithFormat:@"after the up arrow to row %ld", (long)row]);
        CHECK(list.preview.popover == following, @"the same popover follows to row %ld", (long)row);
        // How far AppKit scrolls the list to bring a row into view is its own (24 or 36 points for row 1, 22 or 34 for row 0, by version):
        // the list scrolls when the row is hidden in it, and only then; the pane by what it hides.
        CGFloat listScrolled = listBefore.y - inner.bounds.origin.y;
        CHECK((listScroll > 0 ? listScrolled > 0.5 : fabs(listScrolled) < 0.5) && fabs((clip.bounds.origin.y - paneBefore.y) - paneScroll) < 0.5,
              @"to row %ld the list scrolled %g (not %g) and the pane %g (not %g)", (long)row, listBefore.y - inner.bounds.origin.y, listScroll,
              clip.bounds.origin.y - paneBefore.y, paneScroll);
        Spin(0.05);
        CheckShown(list, list.titles[(NSUInteger)row], [NSString stringWithFormat:@"a moment after the up arrow to row %ld", (long)row]);
    };
    [inner scrollToPoint:NSZeroPoint];
    [table.enclosingScrollView reflectScrolledClipView:inner];
    cutPane(3, 10);
    CHECK(NSHeight(RowRect(list, list.titles[3])) == 14 && NSIsEmptyRect(RowRect(list, list.titles[2])), @"rows 0 to 2 are hidden by the pane, and part of row 3");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:NO];
    CGFloat paneBefore = clip.bounds.origin.y;
    [table keyDown:Space(window)];
    CheckShown(list, list.titles[3], @"on the row the pane hides in part");
    CHECK(NSHeight(RowRect(list, list.titles[3])) == 24 && fabs(clip.bounds.origin.y - paneBefore - 10) < 0.5,
          @"Space brings the row into view, scrolling the pane by %g", clip.bounds.origin.y - paneBefore);
    up(2, 0, 24);
    up(1, 0, 24);
    up(0, 0, 24);
    [list.preview close];
    // The list is scrolled too: the rows above the list's top are brought into view in the list, and those the pane
    // hides in the pane.
    [inner scrollToPoint:NSMakePoint(0, NSMinY([table rectOfRow:2]))];
    [table.enclosingScrollView reflectScrolledClipView:inner];
    cutPane(4, 0);
    CHECK(NSHeight(RowRect(list, list.titles[4])) == 24 && NSIsEmptyRect(RowRect(list, list.titles[3])), @"rows 0 and 1 are hidden by the list, and rows 2 and 3 by the pane");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:4] byExtendingSelection:NO];
    paneBefore = clip.bounds.origin.y;
    [table keyDown:Space(window)];
    CheckShown(list, list.titles[4], @"on the top row the pane shows");
    CHECK(clip.bounds.origin.y == paneBefore, @"Space on a row in view does not scroll the pane");
    up(3, 0, 24);
    up(2, 0, 24);
    up(1, 36, 0);
    up(0, 22, 0);
    // Then the pane scrolled by hand moves the sample with the part of its row in view, and closes it when the row
    // has left the view.
    NSTextView *byHand = list.preview.shownSample;
    // Above row 0 is the margin of the list (AppKit's, 0 or 12 points by version): the pane goes 8 points into the row.
    [clip scrollToPoint:NSMakePoint(0, clip.bounds.origin.y - (NSMinY(RowRect(list, list.titles[0])) - NSMinY(table.visibleRect)) - 8)];
    [pane reflectScrolledClipView:clip];
    CHECK(NSHeight(RowRect(list, list.titles[0])) == 16, @"the pane hides part of row 0: %@", NSStringFromRect(RowRect(list, list.titles[0])));
    CheckShown(list, list.titles[0], @"after the pane was scrolled by hand");
    CHECK(list.preview.shownSample == byHand, @"the sample moved as it is");
    [clip scrollToPoint:NSMakePoint(0, clip.bounds.origin.y - 30)];
    [pane reflectScrolledClipView:clip];
    CheckClosed(list, @"after the pane scrolled row 0 out of view by hand");

    // Without a sample, the pane hides the first rows of the list and part of the next: an up arrow held down brings
    // each row it selects into view in the pane too, at once, and shows no sample.
    [inner scrollToPoint:NSZeroPoint];
    [table.enclosingScrollView reflectScrolledClipView:inner];
    cutPane(3, 10);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:3] byExtendingSelection:NO];
    CHECK(NSHeight(RowRect(list, list.titles[3])) == 14 && NSIsEmptyRect(RowRect(list, list.titles[2])) && list.preview.shownTitle == nil,
          @"rows 0 to 2 are hidden by the pane, and part of row 3, with no sample");
    for (NSInteger row = 2; row >= 0; row--) {
        [table keyDown:HeldArrow(window, NO)];
        CHECK(table.selectedRow == row && NSHeight(RowRect(list, list.titles[(NSUInteger)row])) == 24,
              @"the up arrow held without a sample: row %ld selected and in view in the pane at once: %@", (long)row,
              NSStringFromRect(RowRect(list, list.titles[(NSUInteger)row])));
        CheckClosed(list, [NSString stringWithFormat:@"after the up arrow held to row %ld without a sample", (long)row]);
    }
    // A key that leaves the selection where it is (the up arrow on row 0) does not scroll the pane, also when the pane
    // hides part of the row.
    cutPane(0, 10);
    CHECK(NSHeight(RowRect(list, list.titles[0])) == 14, @"the pane hides part of row 0: %@", NSStringFromRect(RowRect(list, list.titles[0])));
    NSPoint paneAtTop = clip.bounds.origin;
    [table keyDown:HeldArrow(window, NO)];
    CHECK(table.selectedRow == 0 && NSEqualPoints(clip.bounds.origin, paneAtTop) && NSHeight(RowRect(list, list.titles[0])) == 14,
          @"the up arrow on row 0 leaves the pane where it is");
    [list.view removeFromSuperview];
}

#pragma mark Pictures

static void ListPicture(NSString *folder, NSString *bundled, NSString *out, NSString *name, NSAppearanceName appearance, BOOL emphasized)
{
    Owner *owner = [Owner new];
    owner.lightThemeTitle = @"LiteTheme";
    owner.darkThemeTitle = @"DarkTheme";
    owner.editingThemeTitle = @"Dracula";
    TSSettingsThemeList *list = List(folder, bundled, owner);
    NSWindow *window = Host(list.view, 300, [NSAppearance appearanceNamed:appearance]);
    owner.window = window;
    [list reload];
    [list.tableView scrollRowToVisible:0];
    [window.contentView layoutSubtreeIfNeeded];
    [list.tableView rowViewAtRow:list.tableView.selectedRow makeIfNecessary:YES].emphasized = emphasized;
    NSView *backdrop = window.contentView;
    NSRect frame = NSInsetRect(list.view.frame, -12, -12);
    NSBitmapImageRep *whole = WindowBitmap(window, 2);
    CGImageRef cropped = CGImageCreateWithImageInRect(whole.CGImage, CGRectMake(NSMinX(frame) * 2, (NSHeight(backdrop.bounds) - NSMaxY(frame)) * 2, NSWidth(frame) * 2, NSHeight(frame) * 2));
    WritePNG([[NSBitmapImageRep alloc] initWithCGImage:cropped], [out stringByAppendingPathComponent:name]);
    CGImageRelease(cropped);
}

static void Pictures(NSString *folder, NSString *bundled, NSString *out, NSArray<NSString *> *themes)
{
    SetDefaults();
    ListPicture(folder, bundled, out, @"list-light.png", NSAppearanceNameAqua, YES);
    ListPicture(folder, bundled, out, @"list-dark.png", NSAppearanceNameDarkAqua, YES);
    ListPicture(folder, bundled, out, @"list-light-inactive.png", NSAppearanceNameAqua, NO);
    ListPicture(folder, bundled, out, @"list-dark-inactive.png", NSAppearanceNameDarkAqua, NO);
    // The samples as their popovers hold them, over the background of a window of their appearance: a theme that gives
    // its source windows an opacity lets that background through.
    Owner *owner = [Owner new];
    NSWindow *anchorWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    anchorWindow.releasedWhenClosed = NO;
    for (NSString *path in themes) {
        NSDictionary *theme = [NSDictionary dictionaryWithContentsOfFile:path];
        CHECK(theme != nil, @"theme %@", path);
        NSView *content = PopoverContent(owner, theme, anchorWindow.contentView);
        NSBitmapImageRep *bitmap = BitmapOver(content, nil, SampleIn(content).appearance);
        WritePNG(bitmap, [out stringByAppendingPathComponent:[NSString stringWithFormat:@"sample-%@.png", path.lastPathComponent.stringByDeletingPathExtension]]);
    }
}

// A screen of a given size and scrollers of a given style, whatever the Mac running the test has: on a narrow screen
// the sample scrolls in its popover.
static NSRect pinnedVisibleFrame;
static NSScrollerStyle pinnedScrollerStyle;
static NSRect PinnedVisibleFrame(NSScreen *screen, SEL selector) { return pinnedVisibleFrame; }
static NSScrollerStyle PinnedScrollerStyle(Class class, SEL selector) { return pinnedScrollerStyle; }

static void PinScreen(CGFloat width, CGFloat height, NSScrollerStyle style)
{
    pinnedVisibleFrame = NSMakeRect(0, 0, width, height);
    pinnedScrollerStyle = style;
    Method visible = class_getInstanceMethod(NSScreen.class, @selector(visibleFrame));
    Method scrollers = class_getClassMethod(NSScroller.class, @selector(preferredScrollerStyle));
    CHECK(visible != NULL && scrollers != NULL, @"NSScreen and NSScroller have the methods the test pins");
    method_setImplementation(visible, (IMP)PinnedVisibleFrame);
    method_setImplementation(scrollers, (IMP)PinnedScrollerStyle);
    CHECK(NSEqualRects(NSScreen.mainScreen.visibleFrame, pinnedVisibleFrame) && NSScroller.preferredScrollerStyle == style, @"the screen is pinned");
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSString *command = @(argv[1]), *folder = @(argv[2]), *bundled = @(argv[3]);
    strings = [NSDictionary dictionaryWithContentsOfFile:@(argv[4])];
    CHECK(strings.count > 0, @"the strings of Settings");
    // Before the application gives its own, the style of a theme is the one of other text fields.
    TSAdvancedFindFieldStyle *plain = [TSAdvancedFindFieldStyle styleForTheme:Theme(folder, @"Dracula") dark:YES];
    CHECK(plain.scheme == nil && plain.textColor == nil && plain.backgroundColor == nil && plain.fieldAppearance == nil, @"the style of a theme without the application's");
    TSInstallAdvancedFindFieldStyle();
    RecordPopovers();
    // test WIDTH HEIGHT legacy|overlay: the same test on a screen of that size.
    if ([command isEqualToString:@"test"] && argc >= 8) {
        CHECK(NSScreen.mainScreen != nil, @"a screen to pin");
        PinScreen(atof(argv[5]), atof(argv[6]), strcmp(argv[7], "legacy") == 0 ? NSScrollerStyleLegacy : NSScrollerStyleOverlay);
    }
    keysLeft = [NSMutableArray array];
    if ([command isEqualToString:@"pictures"]) {
        NSMutableArray<NSString *> *themes = [NSMutableArray array];
        for (int i = 6; i < argc; i++) [themes addObject:@(argv[i])];
        Pictures(folder, bundled, @(argv[5]), themes);
        return 0;
    }
    Owner *owner = [Owner new];
    NSString *sample = @"% A comment\n"
                       @"\\documentclass[11pt]{article}\n"
                       @"\\ExplSyntaxOn \\tl_new:N \\l_my_tl \\ExplSyntaxOff\n"
                       @"\\begin{document}\n"
                       @"\\section{Theme colors}\n"
                       @"Math $(a + b)^2$ and fullwidth \uFF21\uFF22\uFF23.\n"
                       @"The current line, \\emph{enclosed in braces}.\n"
                       @"The selection and the SyncTeX target.\n"
                       @"\tIndex\\index{entry}, footnote\\footnote{Text.}\n"
                       @"\\end{document}";
    CHECK([TSSettingsThemePreview.sampleText isEqualToString:sample], @"the source shown: %@", TSSettingsThemePreview.sampleText);
    CHECK([[sample substringWithRange:TSSettingsThemePreview.sampleCurrentLineRange] isEqualToString:@"The current line, \\emph{enclosed in braces}."], @"the line shown with the insertion point");
    CHECK([[sample substringWithRange:TSSettingsThemePreview.sampleEnclosedRange] isEqualToString:@"{enclosed in braces}"], @"the braces shown matched and what they enclose");
    CHECK([[sample substringWithRange:TSSettingsThemePreview.sampleSelectedRange] isEqualToString:@"selection"]
          && TSSettingsThemePreview.sampleSelectedRange.location == [sample rangeOfString:@"The selection"].location + 4, @"the word shown selected");
    CHECK([[sample substringWithRange:TSSettingsThemePreview.sampleSyncRange] isEqualToString:@"SyncTeX target"], @"the words shown as where a reverse sync went");
    CHECK(TSSettingsThemePreview.sampleTabRange.location == [sample rangeOfString:@"Index"].location - 1 && TSSettingsThemePreview.sampleTabRange.length == 1
          && [sample componentsSeparatedByString:@"\t"].count == 2, @"the one tab shown with its marker");
    for (NSString *line in [sample componentsSeparatedByString:@"\n"])
        CHECK(line.length <= 48, @"no line of the sample is long: %@", line);
    CheckSample(owner, folder, @"LiteTheme", NO);
    CheckSample(owner, folder, @"DarkTheme", YES);
    // A background stored transparent is shown opaque, and is a light one.
    CHECK([Theme(folder, @"SolarizedLite")[@"EditorBackground"][3] doubleValue] < 0.01, @"SolarizedLite stores a transparent background");
    CheckSample(owner, folder, @"SolarizedLite", NO);
    CheckSample(owner, folder, @"Dracula", YES);
    CheckSample(owner, folder, @"OwnSelection", YES);
    CheckFont(owner, folder);
    CheckPartialThemes(owner, folder);
    CheckYenSign(owner, folder);
    CheckFullwidthThemes(owner, folder);
    CheckSyncMarkThemes(owner, folder);
    CheckTabMarkerSettings(owner, folder);
    CheckSpellingSettings(owner, folder);
    CheckOpacity(owner, folder);
    puts("PASS: the sample of a theme has the theme's text, background, syntax, line, matched braces, enclosed content, selection, reverse sync mark and invisible character colors, the source font at its own size, the appearance of its background and the opacity of its source windows, with commands that begin as the source's and brackets colored with the source's spelling settings");
    CheckList(folder, bundled);
    CheckOutsideChanges(bundled, folder.stringByDeletingLastPathComponent);
    CheckArrowOntoChanged(bundled, folder.stringByDeletingLastPathComponent);
    CheckComingBack(bundled, folder.stringByDeletingLastPathComponent);
    CheckOuterScrolling(bundled, folder.stringByDeletingLastPathComponent);
    puts("PASS: each row has the eye; a click selects the row and shows the sample, a second click closes it, also on the row whose name was being edited, and a name that cannot be taken is told with no sample over it; the Space bar pressed alone and Escape; the sample follows the selection, moves with its row when the list or the pane around it scrolls and closes when the row leaves the view, closes when a name is edited, and when the list is read again or leaves its window; it has the colors its theme's file had when it was opened, kept while the selection stays on its row and read again when the selection moves, and it closes when TeXShop is left, when its window closes or is minimized and when the scrollers change between legacy and overlay ones; the arrow keys select rows as without it; back in TeXShop after a theme was renamed elsewhere, the Space bar opens the sample of the row selected");
} return 0; }
