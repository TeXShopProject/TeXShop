// SPDX-License-Identifier: GPL-2.0-or-later
// Settings › Themes: the Quick Look of a theme (TSSettingsThemeList.m, TSSettingsThemePreview.m), with what Settings
// gives it (-themeListStyleForColors: and -themeListHighlightsCurrentLine of TSPreferences-Color.m, and the style of a
// theme of TSAppDelegate.m, "Advanced Find field style"), all compiled unchanged. Built by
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
#import "globals.h"
#include <fcntl.h>
#include <sys/param.h>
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
- (void)themeListShowError:(NSString *)message {}
#include "ThemeQuickLookOwner.inc"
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
    CHECK(sample != nil && sample.superview == content && content.subviews.count == 1 && NSEqualRects(sample.frame, content.bounds)
          && [sample.string isEqual:TSSettingsThemePreview.sampleText] && NSEqualSizes(preview.popover.contentSize, sample.frame.size)
          && preview.popover.behavior == NSPopoverBehaviorTransient && preview.popover.delegate == preview && !preview.popover.shown,
          @"%@: the popover holds the sample at its size and closes at a click elsewhere", when);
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
    [defaults setBool:NO forKey:expl3SyntaxColoringKey];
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

static NSTextView *Sample(Owner *owner, NSDictionary *theme)
{
    return [TSSettingsThemePreview sampleViewWithColors:theme style:[owner themeListStyleForColors:theme]
                                  highlightsCurrentLine:owner.themeListHighlightsCurrentLine];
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
    CHECK(lines.count == 12 && fragments == lines.count, @"%@: each of the 12 lines is one line of the view (%lu)", title, (unsigned long)fragments);
    CGFloat width = NSWidth(view.frame) - 2 * 12, height = NSHeight(view.frame) - 2 * 10;
    CHECK(width >= right && width < right + 8 && height >= bottom && height < bottom + 2,
          @"%@: the view is as large as the sample and its margins: %@ for %g by %g", title, NSStringFromSize(view.frame.size), right, bottom);

    // The colors of the theme, opaque whatever opacity it stores.
    CHECK(view.drawsBackground && Same(view.backgroundColor, Opaque(theme, @"EditorBackground"), .002) && view.backgroundColor.alphaComponent > .999,
          @"%@: the background of the theme, opaque", title);
    CHECK(Same([view.textStorage attribute:NSForegroundColorAttributeName atIndex:At(@"The roots") effectiveRange:NULL], Opaque(theme, @"EditorText"), .002),
          @"%@: the text color of the theme", title);
    CHECK([view.appearance.name isEqual:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua], @"%@: the appearance of a %@ background, not %@", title,
          dark ? @"dark" : @"light", view.appearance.name);

    // Syntax colors as the source: commands, comments, $, the brackets, and the arguments of \index and \footnote.
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:theme dark:dark];
    CHECK(Same(Foreground(view, At(@"\\documentclass")), Opaque(theme, @"SyntaxCommand"), .002) && Same(Foreground(view, At(@"\\frac") + 2), Opaque(theme, @"SyntaxCommand"), .002),
          @"%@: commands in the theme's color", title);
    CHECK(Same(Foreground(view, 0), Opaque(theme, @"SyntaxComment"), .002) && Same(Foreground(view, At(@"% a comment") + 3), Opaque(theme, @"SyntaxComment"), .002),
          @"%@: comments in the theme's color", title);
    CHECK(Same(Foreground(view, At(@"$ax^2")), Opaque(theme, @"SyntaxMarker"), .002), @"%@: $ in the theme's color", title);
    NSColor *curly = [scheme attributesForRole:TSSyntaxRoleBracketCurly][NSForegroundColorAttributeName];
    NSColor *square = [scheme attributesForRole:TSSyntaxRoleBracketSquare][NSForegroundColorAttributeName];
    CHECK(curly != nil && Same(Foreground(view, At(@"{article}")), curly, .002) && Same(Foreground(view, At(@"}\n\\usepackage")), curly, .002)
          && (theme[@"SyntaxMarkerCurly"] == nil || Same(curly, Opaque(theme, @"SyntaxMarkerCurly"), .002)), @"%@: braces in the theme's color", title);
    CHECK(square != nil && Same(Foreground(view, At(@"[11pt]")), square, .002) && (theme[@"SyntaxMarkerSquare"] == nil || Same(square, Opaque(theme, @"SyntaxMarkerSquare"), .002)),
          @"%@: square brackets in the theme's color", title);
    CHECK(Foreground(view, At(@"The roots")) == nil && Foreground(view, At(@"article")) == nil, @"%@: other text keeps the text color", title);
    NSColor *index = [scheme attributesForRole:TSSyntaxRoleIndex][NSForegroundColorAttributeName];
    NSColor *footnote = [scheme attributesForRole:TSSyntaxRoleFootnote][NSForegroundColorAttributeName];
    CHECK(index != nil && Same(Foreground(view, At(@"quadratic formula}") + 3), index, .002), @"%@: the argument of \\index in its color", title);
    CHECK(footnote != nil && Same(Foreground(view, At(@"See ")), footnote, .002), @"%@: the argument of \\footnote in its color", title);
    [defaults setBool:NO forKey:IndexColorStartKey];
    [defaults setBool:NO forKey:SyntaxColorFootnoteKey];
    NSTextView *plainArguments = Sample(owner, theme);
    CHECK(Foreground(plainArguments, At(@"quadratic formula}") + 3) == nil && Foreground(plainArguments, At(@"See ")) == nil,
          @"%@: with their settings off, the arguments of \\index and \\footnote are plain", title);
    SetDefaults();

    // The selected word has the selection color of the theme, or the system's with the system's text color.
    NSRange selected = TSSettingsThemePreview.sampleSelectedRange;
    CHECK(selected.location == At(@"real when") && selected.length == 4, @"the word shown as selected");
    NSColor *selection = [colors selectionColorFromDictionary:theme isWindowDark:dark];
    BOOL system = TSThemeUsesSystemColor(theme, TSThemeSelectionUsesSystemColorKey);
    NSRange effective;
    NSColor *shownSelection = [layout temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:selected.location longestEffectiveRange:&effective
                                                 inRange:NSMakeRange(0, sample.length)];
    CHECK(shownSelection != nil && NSEqualRanges(effective, selected), @"%@: the selected word, and only it, has a background: %@", title, NSStringFromRange(effective));
    if (system)
        CHECK([shownSelection isEqual:NSColor.selectedTextBackgroundColor] && [Foreground(view, selected.location) isEqual:NSColor.selectedTextColor],
              @"%@: the system's selection colors", title);
    else
        CHECK(Same(shownSelection, Opaque(theme, @"EditorSelection"), .002) && Same(shownSelection, selection, .002) && Foreground(view, selected.location) == nil,
              @"%@: the selection color of the theme, under the theme's text color", title);
    CHECK(view.selectedRange.length == 0, @"%@: nothing is selected in the view itself", title);

    // The line with the insertion point: its background only while the setting is on, and not with the block cursor.
    NSRange line = TSSettingsThemePreview.sampleCurrentLineRange;
    CHECK(line.location == At(@"The roots of") && NSMaxRange(line) == At(@"\n\\begin{equation}"), @"the line shown as the one with the insertion point");
    NSColor *lineColor = [layout temporaryAttribute:NSBackgroundColorAttributeName atCharacterIndex:line.location longestEffectiveRange:&effective
                                            inRange:NSMakeRange(0, sample.length)];
    CHECK(lineColor != nil && NSEqualRanges(effective, line) && Same(lineColor, [colors opaqueColorForKey:@"EntryColor" fromDictionary:theme isWindowDark:dark], .002)
          && (theme[@"EntryColor"] == nil || Same(lineColor, Opaque(theme, @"EntryColor"), .002)), @"%@: the line with the insertion point in the theme's color", title);
    [defaults setBool:NO forKey:SyntaxColorEntryLineKey];
    CHECK(Background(Sample(owner, theme), line.location) == nil, @"%@: no such line with the setting off", title);
    [defaults setBool:YES forKey:SyntaxColorEntryLineKey];
    [defaults setBool:YES forKey:BlockCursorKey];
    CHECK(Background(Sample(owner, theme), line.location) == nil, @"%@: no such line with the block cursor", title);
    SetDefaults();

    // Syntax coloring off: the text, background, line and selection of the theme, and no syntax colors.
    [defaults setBool:NO forKey:SyntaxColoringEnabledKey];
    NSTextView *plain = Sample(owner, theme);
    for (NSString *part in @[@"% The", @"\\documentclass", @"$ax^2", @"{article}", @"[11pt]", @"quadratic formula}", @"See "])
        CHECK(Foreground(plain, At(part)) == nil, @"%@: syntax coloring off leaves %@ plain", title, part);
    CHECK(Same(plain.backgroundColor, Opaque(theme, @"EditorBackground"), .002) && Same(Background(plain, line.location), lineColor, .002)
          && Background(plain, selected.location) != nil && [plain.appearance.name isEqual:view.appearance.name],
          @"%@: syntax coloring off keeps the background, the line and the selection", title);
    SetDefaults();

    // Drawn: the background at the corners, the line and the selection where their text is.
    NSBitmapImageRep *bitmap = Bitmap(view, 2);
    NSColor *background = Opaque(theme, @"EditorBackground");
    CHECK(Same(Pixel(bitmap, view, NSMakePoint(2, 2), 2), background, .02) && Same(Pixel(bitmap, view, NSMakePoint(NSWidth(view.bounds) - 2, NSHeight(view.bounds) - 2), 2), background, .02),
          @"%@: the view draws the background of the theme: %@", title, Pixel(bitmap, view, NSMakePoint(2, 2), 2));
    NSPoint origin = view.textContainerOrigin;
    NSRect space = [layout boundingRectForGlyphRange:[layout glyphRangeForCharacterRange:NSMakeRange(At(@" roots of"), 1) actualCharacterRange:NULL] inTextContainer:container];
    NSColor *drawnLine = Pixel(bitmap, view, NSMakePoint(origin.x + NSMidX(space), origin.y + NSMidY(space)), 2);
    CHECK(Same(drawnLine, [lineColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace], .02), @"%@: the line is drawn in its color: %@", title, drawnLine);
    NSRect word = [layout boundingRectForGlyphRange:[layout glyphRangeForCharacterRange:selected actualCharacterRange:NULL] inTextContainer:container];
    if (!system) {
        NSColor *drawnSelection = Pixel(bitmap, view, NSMakePoint(origin.x + NSMinX(word) + 0.5, origin.y + NSMinY(word) + 1), 2);
        CHECK(Same(drawnSelection, selection, .02), @"%@: the selected word is drawn on the selection color: %@", title, drawnSelection);
    }
}

static void CheckFont(Owner *owner, NSString *folder)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *theme = Theme(folder, @"LiteTheme");
    SetDefaults();
    for (NSArray *sizes in @[@[@8, @10], @[@10, @10], @[@12, @12], @[@14, @14], @[@18, @14], @[@36, @14]]) {
        [defaults setObject:[NSArchiver archivedDataWithRootObject:[NSFont fontWithName:@"Courier" size:[sizes[0] doubleValue]]] forKey:DocumentFontKey];
        NSFont *font = [Sample(owner, theme).textStorage attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
        CHECK([font.fontName isEqual:@"Courier"] && font.pointSize == [sizes[1] doubleValue], @"the source font of %@ points at %@: %@", sizes[0], sizes[1], font);
    }
    [defaults removeObjectForKey:DocumentFontKey];
    NSFont *font = [Sample(owner, theme).textStorage attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    CHECK([font isEqual:[NSFont userFontOfSize:12]], @"without a source font, the user font of 12 points: %@", font);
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
    NSUInteger roots = At(@"The roots");
    for (NSString *title in @[@"DarkTheme", @"LiteTheme"]) {
        BOOL dark = [title isEqual:@"DarkTheme"];
        NSAppearanceName name = dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
        NSMutableDictionary *noBrackets = [Theme(folder, title) mutableCopy];
        [noBrackets removeObjectsForKeys:@[@"SyntaxMarker", @"SyntaxMarkerParen", @"SyntaxMarkerCurly", @"SyntaxMarkerSquare"]];
        NSTextView *view = Sample(owner, noBrackets);
        NSColor *builtIn = [[[TSSyntaxColorScheme alloc] initWithTheme:noBrackets dark:dark] attributesForRole:TSSyntaxRoleBracketCurly][NSForegroundColorAttributeName];
        NSColor *other = [[[TSSyntaxColorScheme alloc] initWithTheme:noBrackets dark:!dark] attributesForRole:TSSyntaxRoleBracketCurly][NSForegroundColorAttributeName];
        CHECK(builtIn != nil && other != nil && !Same(builtIn, other, .01), @"the built-in colors of braces differ: %@ %@", builtIn, other);
        CHECK([view.appearance.name isEqual:name] && Same(Foreground(view, At(@"{article}")), builtIn, .002) && Foreground(view, At(@"$ax^2")) == nil,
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

// The sample has the syntax colors of a source that was just made, with the settings of the moment: the same text
// colored by a scanner with the options of the source.
static void CheckAsSource(NSTextView *view, NSDictionary *theme, BOOL dark, NSString *when)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:theme dark:dark];
    BOOL texAware = [defaults boolForKey:TSTeXAwareSpellCheckingKey] && g_texChar == '\\';
    TSSyntaxTeXOptions *options = TSSourceScannerOptions(scheme, [defaults boolForKey:expl3SyntaxColoringKey], [defaults boolForKey:IndexColorStartKey], NO, texAware);
    NSTextView *source = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 600, 300)];
    source.string = view.string;
    [[[TSSyntaxHighlighter alloc] initWithTextView:source scanner:[[TSSyntaxTeXScanner alloc] initWithOptions:options] scheme:scheme] highlightWholeText];
    NSRange selected = TSSettingsThemePreview.sampleSelectedRange;
    NSUInteger colored = 0;
    for (NSUInteger i = 0; i < view.string.length; i++) {
        if (NSLocationInRange(i, selected)) continue;
        NSColor *expected = Foreground(source, i), *shown = Foreground(view, i);
        if (expected != nil) colored++;
        CHECK((expected == nil && shown == nil) || (expected != nil && shown != nil && Same(expected, shown, .002)),
              @"%@: character %lu (%@) is colored as in a source: %@, not %@", when, (unsigned long)i, [view.string substringWithRange:NSMakeRange(i, 1)], expected, shown);
    }
    CHECK(colored > 40, @"%@: the source has syntax colors (%lu characters)", when, (unsigned long)colored);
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
    NSUInteger documentclass = [shown rangeOfString:[yen stringByAppendingString:@"documentclass"]].location, frac = [shown rangeOfString:[yen stringByAppendingString:@"frac"]].location;
    CHECK(documentclass == At(@"\\documentclass") && frac == At(@"\\frac"), @"the commands are where they were");
    CHECK(Same(Foreground(view, documentclass), Opaque(theme, @"SyntaxCommand"), .002) && Same(Foreground(view, documentclass + 5), Opaque(theme, @"SyntaxCommand"), .002)
          && Same(Foreground(view, frac), Opaque(theme, @"SyntaxCommand"), .002) && Same(Foreground(view, frac + 2), Opaque(theme, @"SyntaxCommand"), .002),
          @"with the yen sign, commands in the theme's color: %@ %@", Foreground(view, documentclass), Foreground(view, frac));
    CHECK(Foreground(view, At(@"The roots")) == nil && Same(Foreground(view, 0), Opaque(theme, @"SyntaxComment"), .002), @"with the yen sign, text and comments as before");
    CHECK(Background(view, TSSettingsThemePreview.sampleCurrentLineRange.location) != nil
          && [[shown substringWithRange:TSSettingsThemePreview.sampleSelectedRange] isEqual:@"real"] && Background(view, TSSettingsThemePreview.sampleSelectedRange.location) != nil,
          @"with the yen sign, the line and the selected word are the same");
    CheckAsSource(view, theme, YES, @"with the yen sign");
    __block NSUInteger fragments = 0;
    [view.layoutManager enumerateLineFragmentsForGlyphRange:[view.layoutManager glyphRangeForTextContainer:view.textContainer]
                                                 usingBlock:^(NSRect rect, NSRect used, NSTextContainer *c, NSRange glyphs, BOOL *stop) { fragments++; }];
    CHECK(fragments == 12, @"with the yen sign, twelve lines (%lu)", (unsigned long)fragments);
    SetDefaults();
    view = Sample(owner, theme);
    CHECK([view.string isEqual:sample] && Same(Foreground(view, At(@"\\documentclass")), Opaque(theme, @"SyntaxCommand"), .002)
          && [[TSSettingsThemePreview sampleTextWithTeXCharacter:'\\'] isEqual:sample], @"with the backslash, the sample as written");
    CheckAsSource(view, theme, YES, @"with the backslash");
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
}

// The content of a popover as the preview makes it, for a theme.
static NSView *PopoverContent(Owner *owner, NSDictionary *theme, NSView *anchor)
{
    TSSettingsThemePreview *preview = [TSSettingsThemePreview new];
    [preview showTitle:@"A theme" colors:theme style:[owner themeListStyleForColors:theme] highlightsCurrentLine:owner.themeListHighlightsCurrentLine
        relativeToRect:anchor.bounds ofView:anchor];
    NSView *content = preview.popover.contentViewController.view;
    CHECK(content != nil && preview.shownSample.superview == content, @"the popover has the sample");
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
        NSTextView *sample = content.subviews.firstObject;
        CHECK([sample isKindOfClass:NSTextView.class] && content.wantsLayer, @"the content of the popover has layers and holds the sample");
        NSBitmapImageRep *bitmap = BitmapOver(content, red, aqua);
        [corners addObject:Pixel(bitmap, sample, NSMakePoint(2, 2), 2)];
        NSLayoutManager *layout = sample.layoutManager;
        NSRect space = [layout boundingRectForGlyphRange:[layout glyphRangeForCharacterRange:NSMakeRange(At(@" roots of"), 1) actualCharacterRange:NULL] inTextContainer:sample.textContainer];
        [lines addObject:Pixel(bitmap, sample, NSMakePoint(sample.textContainerOrigin.x + NSMidX(space), sample.textContainerOrigin.y + NSMidY(space)), 2)];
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
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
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
    CHECK([window makeFirstResponder:table] && window.firstResponder == table, @"the table has the keyboard");
    Click(Eye(list, @"Dracula"));
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Dracula"] && [owner.chosen isEqual:@[@"Dracula"]] && table.numberOfSelectedRows == 1,
          @"the click selects the row and chooses its theme: %@", owner.chosen);
    CheckShown(list, @"Dracula", @"after a click on the eye");
    CHECK(presented == 1 && window.firstResponder == table, @"asked for once, and the table keeps the keyboard");
    NSTextView *content = list.preview.shownSample;
    NSDictionary *dracula = Theme(folder, @"Dracula");
    CHECK(Same(content.backgroundColor, Opaque(dracula, @"EditorBackground"), .002) && Same(Foreground(content, At(@"\\documentclass")), Opaque(dracula, @"SyntaxCommand"), .002),
          @"the sample has the colors of the theme's file");
    CHECK([list.preview.popover.appearance.name isEqual:NSAppearanceNameDarkAqua], @"a dark theme has a dark popover: %@", list.preview.popover.appearance.name);
    // A second click closes it, and the row stays selected.
    Click(Eye(list, @"Dracula"));
    CheckClosed(list, @"after a second click");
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
    TypeName(table, window, @"extra 5");
    CHECK([list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 5"] && presented == before, @"after the name has ended, \"extra 5\" selects Extra 5");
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
    // The file of the theme shown is written again by something else, with other colors: the sample is not kept at the
    // next key. With the same colors it is.
    NSString *lastPath = [[folder stringByAppendingPathComponent:titles.lastObject] stringByAppendingPathExtension:@"plist"];
    NSData *lastData = [NSData dataWithContentsOfFile:lastPath];
    NSMutableDictionary *rewritten = [Theme(folder, titles.lastObject) mutableCopy];
    rewritten[@"EditorBackground"] = @[@0.25, @0.5, @0.75, @1];
    NSTextView *kept = list.preview.shownSample;
    [table keyDown:Arrow(window, YES)];
    CheckShown(list, titles.lastObject, @"after the down arrow on the last row");
    CHECK(list.preview.shownSample == kept && list.preview.popover == following, @"the sample is kept while the file has the same colors");
    CHECK([rewritten writeToFile:lastPath atomically:YES], @"the file of the theme shown is written again");
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    [table keyDown:Arrow(window, YES)];
    CheckShown(list, titles.lastObject, @"after the down arrow with the file written again");
    CHECK(list.preview.popover == following && list.preview.shownSample != kept
          && Same(list.preview.shownSample.backgroundColor, [NSColor colorWithRed:0.25 green:0.5 blue:0.75 alpha:1], .002),
          @"the sample has the colors the file has now: %@", list.preview.shownSample.backgroundColor);
    CHECK([lastData writeToFile:lastPath atomically:YES], @"the file is as it was");
    [table keyDown:Arrow(window, YES)];
    CHECK(Same(list.preview.shownSample.backgroundColor, Opaque(Theme(folder, titles.lastObject), @"EditorBackground"), .002), @"and the sample again");
    [table keyDown:Arrow(window, NO)];
    CheckShown(list, titles[titles.count - 2], @"after the up arrow");
    // Without a sample shown, the arrow keys show none.
    [table keyDown:Escape(window)];
    [table keyDown:Arrow(window, NO)];
    CheckClosed(list, @"after an arrow key with nothing shown");
    CHECK(table.selectedRow == (NSInteger)titles.count - 3, @"the arrow key still selects");

    // Scrolling the list closes the sample.
    [table keyDown:Space(window)];
    CheckShown(list, titles[titles.count - 3], @"before scrolling");
    NSClipView *clip = table.enclosingScrollView.contentView;
    [clip scrollToPoint:NSMakePoint(0, 0)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    CheckClosed(list, @"after the list scrolled");
    // The Space bar brings the selected row back into view for its sample.
    [table keyDown:Space(window)];
    CheckShown(list, titles[titles.count - 3], @"after the Space bar on a row out of view");
    // A selection made for a row out of view shows nothing in the air.
    [clip scrollToPoint:NSMakePoint(0, 0)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    CheckClosed(list, @"after scrolling away again");

    // A key that scrolls the list and leaves the selection where it is (End) closes the sample, also when the selected
    // row stays in view.
    [clip scrollToPoint:NSMakePoint(0, 60)];
    [table.enclosingScrollView reflectScrolledClipView:clip];
    CGFloat end = NSHeight(table.bounds) - NSHeight(clip.bounds);
    NSInteger staying = [table rowAtPoint:NSMakePoint(NSMidX(table.bounds), end + 40)];
    CHECK(staying >= 0 && NSContainsRect(table.visibleRect, [table rectOfRow:staying]) && end > 100, @"a row in view now and at the end of the list: %ld, %g", (long)staying, end);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)staying] byExtendingSelection:NO];
    [table keyDown:Space(window)];
    CheckShown(list, titles[(NSUInteger)staying], @"before End");
    CHECK(clip.bounds.origin.y == 60, @"the row was in view: the list has not scrolled for its sample");
    [table keyDown:FunctionKey(window, NSEndFunctionKey, 119)];
    CHECK(clip.bounds.origin.y > 100 && table.selectedRow == staying && NSHeight(RowRect(list, titles[(NSUInteger)staying])) == 24,
          @"End scrolls the list, keeps the selection and leaves its row in view: %@ %@", NSStringFromPoint(clip.bounds.origin), NSStringFromRect(RowRect(list, titles[(NSUInteger)staying])));
    CheckClosed(list, @"after End");
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    CheckClosed(list, @"a moment after End");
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
    // also where the new name moves the row. A name that cannot be taken leaves the theme its own.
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
    Click(Eye(list, @"ZZZ Renamed"));
    CHECK([list.titles containsObject:@"ZZZ Renamed"] && [list.titles[(NSUInteger)table.selectedRow] isEqual:@"ZZZ Renamed"], @"a name in use is not taken");
    CheckShown(list, @"ZZZ Renamed", @"after a click on the eye of a row whose new name was not taken");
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

#pragma mark Changes of the theme's file

// The watch of the theme shown, and what it tells the list: called here as a change that comes late would be.
@interface TSSettingsThemeWatch : NSObject
@property (readonly, copy) NSString *title;
@end
@interface TSSettingsThemeList (FileChanges)
- (void)themeWatch:(TSSettingsThemeWatch *)watch sawChangeOfFolder:(BOOL)folder;
@end

static TSSettingsThemeWatch *_Nullable CurrentWatch(TSSettingsThemeList *list)
{
    return [list valueForKey:@"themeWatch"];
}

// A store of theme files that, once, after it has read a theme given, does what the test asks: something else changes
// the file at that moment, between steps of the list.
@interface HookedStore : TSThemeFileStore
@property (copy, nullable) NSString *hookedTitle;
@property (copy, nullable) void (^afterRead)(NSDictionary *_Nullable read);
/// Called once, before or after the name of the hooked theme is next looked up on disk.
@property (copy, nullable) void (^beforeLookUp)(void), (^afterLookUp)(void);
@end
@implementation HookedStore
- (nullable NSString *)existingTitleForTitle:(NSString *)title
{
    BOOL hooked = [title isEqual:self.hookedTitle];
    void (^before)(void) = hooked ? self.beforeLookUp : nil;
    if (before != nil) {
        self.beforeLookUp = nil;
        before();
    }
    NSString *existing = [super existingTitleForTitle:title];
    void (^after)(void) = hooked ? self.afterLookUp : nil;
    if (after != nil) {
        self.afterLookUp = nil;
        after();
    }
    return existing;
}
- (nullable NSDictionary<NSString *, id> *)readTitle:(NSString *)title
{
    NSDictionary *read = [super readTitle:title];
    void (^hook)(NSDictionary *) = self.afterRead;
    if (hook != nil && [title isEqual:self.hookedTitle]) {
        self.afterRead = nil;
        hook(read);
    }
    return read;
}
@end

// The names of the files in `folder` that this process has open, "." for the folder itself.
static NSArray<NSString *> *OpenFilesIn(NSString *folder)
{
    char resolved[PATH_MAX];
    CHECK(realpath(folder.fileSystemRepresentation, resolved) != NULL, @"the folder %@", folder);
    NSString *prefix = [@(resolved) stringByAppendingString:@"/"];
    NSMutableArray<NSString *> *open = [NSMutableArray array];
    for (int descriptor = 0; descriptor < getdtablesize(); descriptor++) {
        char path[MAXPATHLEN];
        if (fcntl(descriptor, F_GETPATH, path) == -1) continue;
        NSString *name = @(path);
        if ([name isEqual:@(resolved)]) [open addObject:@"."];
        else if ([name hasPrefix:prefix]) [open addObject:name.lastPathComponent];
    }
    return [open sortedArrayUsingSelector:@selector(compare:)];
}

static void Spin(NSTimeInterval seconds)
{
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

// Lets the run loop go until `done`, for at most five seconds.
static BOOL SpinUntil(BOOL (^done)(void))
{
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!done() && limit.timeIntervalSinceNow > 0) Spin(0.02);
    return done();
}

static NSData *ThemeData(NSDictionary *theme)
{
    return [NSPropertyListSerialization dataWithPropertyList:theme format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}

// While a sample is shown, something else writes into its theme's file, replaces it, renames it or deletes it, with no
// key pressed in the list: the sample follows the file. Other files of the folder change nothing.
// `scratch`: the folder of this run, where the folder of themes is made.
static void CheckFileChanges(NSString *bundled, NSString *scratch)
{
    SetDefaults();
    // TeXShop's themes and six more, in a folder of its own, in a folder that holds it as TeXShop's folder in the
    // Library holds the Themes folder.
    NSString *parent = [scratch stringByAppendingPathComponent:@"TeXShop-watched"];
    NSString *folder = [parent stringByAppendingPathComponent:@"Themes"];
    [NSFileManager.defaultManager removeItemAtPath:parent error:NULL];
    CHECK([NSFileManager.defaultManager createDirectoryAtPath:parent withIntermediateDirectories:NO attributes:nil error:NULL]
          && [NSFileManager.defaultManager copyItemAtPath:bundled toPath:folder error:NULL], @"a folder of themes of its own");
    for (int n = 1; n <= 6; n++) {
        NSMutableDictionary *more = [Theme(folder, @"LiteTheme") mutableCopy];
        more[@"Title"] = [NSString stringWithFormat:@"Extra %d", n];
        CHECK([more writeToFile:[[folder stringByAppendingPathComponent:more[@"Title"]] stringByAppendingPathExtension:@"plist"] atomically:YES], @"Extra %d", n);
    }
    Owner *owner = [Owner new];
    owner.chosen = [NSMutableArray array];
    owner.changes = [NSMutableArray array];
    owner.lightThemeTitle = @"LiteTheme";
    owner.darkThemeTitle = @"DarkTheme";
    owner.editingThemeTitle = @"LiteTheme";
    HookedStore *store = [[HookedStore alloc] initWithDirectory:[NSURL fileURLWithPath:folder isDirectory:YES]];
    TSSettingsThemeList *list = [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:bundled isDirectory:YES] owner:owner
                                                                      text:^NSString *(NSString *key) { return Text(key); }];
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

    CHECK(OpenFilesIn(parent).count == 0, @"no file of the folders is open before a sample is shown: %@", OpenFilesIn(parent));
    Click(Eye(list, @"Extra 6"));
    CheckShown(list, @"Extra 6", @"before the file changes");
    CHECK([OpenFilesIn(folder) isEqual:(@[@".", @"Extra 6.plist"])] && [OpenFilesIn(parent) isEqual:(@[@".", @"Extra 6.plist", @"Themes"])],
          @"while the sample is shown, its theme's file, the folder and the folder that holds it are watched: %@ %@", OpenFilesIn(folder), OpenFilesIn(parent));
    NSUInteger before = presented;
    NSTextView *kept = preview.shownSample;
    NSPopover *popover = preview.popover;

    // Other files of the folder are written, added and removed, and the file is written again as it is: nothing.
    CHECK([ThemeData(withBackground(Theme(folder, @"Extra 5"), 0.1)) writeToFile:path(@"Extra 5") atomically:YES]
          && [ThemeData(extra) writeToFile:path(@"Unrelated") atomically:NO] && [NSFileManager.defaultManager removeItemAtPath:path(@"Unrelated") error:NULL]
          && [NSFileManager.defaultManager moveItemAtPath:path(@"Extra 4") toPath:path(@"Extra 4 moved") error:NULL]
          && [[NSData dataWithContentsOfFile:path(@"Extra 6")] writeToFile:path(@"Extra 6") atomically:NO], @"other files change");
    Spin(0.5);
    CHECK(presented == before && preview.shownSample == kept && preview.popover == popover && [preview.shownTitle isEqual:@"Extra 6"],
          @"changes of other files, and the same colors written again, leave the sample as it is (%lu requests)", (unsigned long)(presented - before));
    CHECK([OpenFilesIn(folder) isEqual:(@[@".", @"Extra 6.plist"])], @"and the file is still watched: %@", OpenFilesIn(folder));
    // Nor do files and folders written, added, renamed and removed beside the folder of themes, as TeXShop's other
    // settings are.
    NSString *beside = [parent stringByAppendingPathComponent:@"Other settings.plist"];
    NSString *besideFolder = [parent stringByAppendingPathComponent:@"Other folder"];
    CHECK([ThemeData(extra) writeToFile:beside atomically:YES] && [ThemeData(extra) writeToFile:beside atomically:NO]
          && [NSFileManager.defaultManager createDirectoryAtPath:besideFolder withIntermediateDirectories:NO attributes:nil error:NULL]
          && [NSFileManager.defaultManager moveItemAtPath:besideFolder toPath:[besideFolder stringByAppendingString:@" moved"] error:NULL]
          && [NSFileManager.defaultManager removeItemAtPath:[besideFolder stringByAppendingString:@" moved"] error:NULL]
          && [NSFileManager.defaultManager removeItemAtPath:beside error:NULL], @"the files beside the folder of themes change");
    Spin(0.5);
    CHECK(presented == before && preview.shownSample == kept && preview.popover == popover && [preview.shownTitle isEqual:@"Extra 6"],
          @"changes beside the folder of themes leave the sample as it is (%lu requests)", (unsigned long)(presented - before));
    CHECK([OpenFilesIn(parent) isEqual:(@[@".", @"Extra 6.plist", @"Themes"])], @"and the folders are still watched: %@", OpenFilesIn(parent));

    // The file is replaced with other colors, as an atomic save does: the sample has them, in the same popover.
    CHECK([ThemeData(withBackground(extra, 0.25)) writeToFile:path(@"Extra 6") atomically:YES], @"the file is replaced");
    CHECK(SpinUntil(^BOOL { return shows(0.25); }), @"the sample has the colors of the file that replaced the theme's: %@", preview.shownSample.backgroundColor);
    CheckShown(list, @"Extra 6", @"after the file was replaced");
    CHECK(presented == before + 1 && preview.popover == popover && preview.shownSample != kept, @"made anew once, in the same popover");
    // The file that replaced it is the one watched now: replaced again with the same colors (nothing), then written
    // into with other colors.
    Spin(0.2);
    before = presented;
    kept = preview.shownSample;
    CHECK([ThemeData(withBackground(extra, 0.25)) writeToFile:path(@"Extra 6") atomically:YES], @"the file is replaced with the same colors");
    Spin(0.5);
    CHECK(presented == before && preview.shownSample == kept, @"the same colors leave the sample as it is");
    CHECK([ThemeData(withBackground(extra, 0.5)) writeToFile:path(@"Extra 6") atomically:NO], @"the file is written into");
    CHECK(SpinUntil(^BOOL { return shows(0.5); }), @"the sample has the colors written into the file that replaced the theme's: %@", preview.shownSample.backgroundColor);
    Spin(0.2);
    CHECK([OpenFilesIn(folder) isEqual:(@[@".", @"Extra 6.plist"])], @"one file is watched: %@", OpenFilesIn(folder));

    // A file that cannot be read as a theme for a moment (being written) leaves the sample until it can.
    before = presented;
    kept = preview.shownSample;
    CHECK([[@"<plist" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path(@"Extra 6") atomically:NO], @"the file is cut short");
    Spin(0.5);
    CHECK([preview.shownTitle isEqual:@"Extra 6"] && preview.shownSample == kept && presented == before, @"a file being written leaves the sample");
    CHECK([ThemeData(withBackground(extra, 0.75)) writeToFile:path(@"Extra 6") atomically:NO], @"the file is written to the end");
    CHECK(SpinUntil(^BOOL { return shows(0.75); }), @"then the sample has its colors: %@", preview.shownSample.backgroundColor);

    // A change heard after another sample was shown is not that sample's.
    TSSettingsThemeWatch *late = CurrentWatch(list);
    CHECK(late != nil && [late.title isEqual:@"Extra 6"], @"the watch of Extra 6");
    Click(Eye(list, @"Dracula"));
    CheckShown(list, @"Dracula", @"after a click on another eye");
    Spin(0.2);
    CHECK([OpenFilesIn(folder) isEqual:(@[@".", @"Dracula.plist"])], @"only the file of the theme shown and the folder are watched: %@", OpenFilesIn(folder));
    before = presented;
    kept = preview.shownSample;
    CHECK([ThemeData(withBackground(extra, 0.9)) writeToFile:path(@"Extra 6") atomically:YES], @"the file of the theme shown before changes");
    [list themeWatch:late sawChangeOfFolder:NO];
    [list themeWatch:late sawChangeOfFolder:YES];
    Spin(0.3);
    CHECK([preview.shownTitle isEqual:@"Dracula"] && preview.shownSample == kept && presented == before, @"a late change of another theme leaves the sample: %@", preview.shownTitle);
    // Nor is a change heard by an earlier watch of the same theme, shown again since.
    Click(Eye(list, @"Extra 6"));
    CheckShown(list, @"Extra 6", @"shown again");
    CHECK(CurrentWatch(list) != late, @"a new watch for the sample shown again");
    kept = preview.shownSample;
    [list themeWatch:late sawChangeOfFolder:NO];
    [list themeWatch:late sawChangeOfFolder:YES];
    Spin(0.3);
    CHECK([preview.shownTitle isEqual:@"Extra 6"] && preview.shownSample == kept, @"a late change heard by an earlier watch of the same theme leaves the sample: %@", preview.shownTitle);
    [preview close];

    // The file is renamed or deleted elsewhere: the sample closes, and the file is no longer watched.
    Click(Eye(list, @"Extra 6"));
    CheckShown(list, @"Extra 6", @"before the file is renamed");
    CHECK([NSFileManager.defaultManager moveItemAtPath:path(@"Extra 6") toPath:path(@"Renamed elsewhere") error:NULL], @"the file is renamed");
    CHECK(SpinUntil(^BOOL { return preview.shownTitle == nil; }), @"a theme renamed elsewhere closes its sample: %@", preview.shownTitle);
    CheckClosed(list, @"after the file was renamed");
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"and no file is watched: %@", OpenFilesIn(folder));
    Click(Eye(list, @"Extra 5"));
    CheckShown(list, @"Extra 5", @"before the file is deleted");
    CHECK([NSFileManager.defaultManager removeItemAtPath:path(@"Extra 5") error:NULL], @"the file is deleted");
    CHECK(SpinUntil(^BOOL { return preview.shownTitle == nil; }), @"a theme deleted elsewhere closes its sample: %@", preview.shownTitle);
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"and no file is watched: %@", OpenFilesIn(folder));

    // A sample closed in the list, or by the popover itself, no longer watches its file.
    Click(Eye(list, @"Extra 2"));
    CheckShown(list, @"Extra 2", @"before it is closed");
    CHECK([OpenFilesIn(folder) isEqual:(@[@".", @"Extra 2.plist"])], @"its file is watched: %@", OpenFilesIn(folder));
    [preview close];
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"a sample closed no longer watches its file: %@", OpenFilesIn(folder));
    before = presented;
    CHECK([ThemeData(withBackground(Theme(folder, @"Extra 2"), 0.3)) writeToFile:path(@"Extra 2") atomically:NO], @"the file changes after");
    Spin(0.3);
    CheckClosed(list, @"after the file of a sample closed changed");
    CHECK(presented == before, @"nothing is asked for");
    Click(Eye(list, @"Extra 1"));
    CheckShown(list, @"Extra 1", @"before the popover closes by itself");
    [preview popoverWillClose:[NSNotification notificationWithName:NSPopoverWillCloseNotification object:preview.popover]];
    CheckClosed(list, @"after the popover closed by itself");
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"a popover closed by itself no longer watches the file: %@", OpenFilesIn(folder));

    // The sample of the same theme placed again keeps its watch.
    NSDictionary *extra3 = Theme(folder, @"Extra 3");
    Click(Eye(list, @"Extra 3"));
    CheckShown(list, @"Extra 3", @"before it is placed again");
    TSSettingsThemeWatch *watch = CurrentWatch(list);
    before = presented;
    [NSNotificationCenter.defaultCenter postNotificationName:NSTableViewSelectionDidChangeNotification object:table];
    CheckShown(list, @"Extra 3", @"placed again");
    CHECK(presented == before + 1 && watch != nil && CurrentWatch(list) == watch, @"the same theme placed again keeps its watch");
    [preview close];

    // The file is replaced right after the list has read it to show the sample, before the sample is shown: the watch
    // came first, and the sample comes to have the colors of the file that replaced it, with no key and no other change.
    store.hookedTitle = @"Extra 3";
    store.afterRead = ^(NSDictionary *read) {
        CHECK(Same(Opaque(read, @"EditorBackground"), Opaque(extra3, @"EditorBackground"), .002), @"the list read the colors before the file was replaced");
        CHECK([ThemeData(withBackground(extra3, 0.125)) writeToFile:path(@"Extra 3") atomically:YES], @"the file is replaced right after it was read");
    };
    before = presented;
    Click(Eye(list, @"Extra 3"));
    CHECK(store.afterRead == nil, @"the list read the file");
    CheckShown(list, @"Extra 3", @"shown with the colors read");
    popover = preview.popover;
    CHECK(SpinUntil(^BOOL { return shows(0.125); }), @"a file replaced right after it was read: the sample comes to have the new colors: %@", preview.shownSample.backgroundColor);
    CHECK(presented == before + 2 && preview.popover == popover, @"made anew once, in the same popover");

    // A change is shown with the colors read for it: the file is not read again for the sample. Here the next save
    // begins right after the list has read a whole file: the sample has the colors read, stays while the file is
    // being written, then has the last colors.
    Spin(0.2);
    NSData *last = ThemeData(withBackground(extra3, 0.65));
    store.hookedTitle = @"Extra 3";
    store.afterRead = ^(NSDictionary *read) {
        CHECK(read != nil && Same(Opaque(read, @"EditorBackground"), [NSColor colorWithRed:0.4 green:0.5 blue:0.75 alpha:1], .002), @"the list read the whole file");
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path(@"Extra 3")];
        [handle truncateFileAtOffset:0];
        [handle writeData:[last subdataWithRange:NSMakeRange(0, 16)]];
        [handle closeFile];
    };
    CHECK([ThemeData(withBackground(extra3, 0.4)) writeToFile:path(@"Extra 3") atomically:YES], @"a whole file is saved");
    CHECK(SpinUntil(^BOOL { return store.afterRead == nil; }), @"the list read it");
    Spin(0.3);
    CHECK(shows(0.4) && preview.popover == popover && [preview.shownTitle isEqual:@"Extra 3"], @"the sample has the colors read, while the next save is being written: %@", preview.shownSample.backgroundColor);
    CHECK([OpenFilesIn(folder) isEqual:(@[@".", @"Extra 3.plist"])], @"and the file is watched: %@", OpenFilesIn(folder));
    // The sample of the theme placed again while its file cannot be read stays as it is, with its watch.
    TSSettingsThemeWatch *writing = CurrentWatch(list);
    [NSNotificationCenter.defaultCenter postNotificationName:NSTableViewSelectionDidChangeNotification object:table];
    CHECK(shows(0.4) && preview.popover == popover && [preview.shownTitle isEqual:@"Extra 3"] && CurrentWatch(list) == writing,
          @"placed again while the file is being written, the sample stays with its watch: %@ %@", preview.shownTitle, preview.shownSample.backgroundColor);
    NSFileHandle *rest = [NSFileHandle fileHandleForWritingAtPath:path(@"Extra 3")];
    [rest seekToEndOfFile];
    [rest writeData:[last subdataWithRange:NSMakeRange(16, last.length - 16)]];
    [rest closeFile];
    CHECK(SpinUntil(^BOOL { return shows(0.65); }), @"the save written to its end: the sample has its colors: %@", preview.shownSample.backgroundColor);
    CHECK(preview.popover == popover, @"in the same popover");

    // The file is renamed elsewhere in case only: the sample closes. The list, not read again, still has the old name,
    // and it is the theme Settings has for Light Mode: the Space bar and the eye show no sample under the old name, and
    // the list, its marks, its selection and what Settings was told stay as they were (the list shows the new name
    // when it is read again, as when Settings comes to the front again).
    [preview close];
    owner.lightThemeTitle = @"Extra 3";
    [list reload];
    SelectTitle(list, @"Extra 3");
    [table keyDown:Space(window)];
    CheckShown(list, @"Extra 3", @"the theme for Light Mode");
    CHECK([Marks(list, @"Extra 3") containsObject:Text(@"catalog.appearance.0.0.title")], @"its row has the mark of Light Mode: %@", Marks(list, @"Extra 3"));
    NSArray<NSString *> *titlesBefore = list.titles;
    NSUInteger chosenBefore = owner.chosen.count, changesBefore = owner.changes.count;
    NSString *editingBefore = owner.editingThemeTitle;
    CHECK(rename(path(@"Extra 3").fileSystemRepresentation, path(@"EXTRA 3").fileSystemRepresentation) == 0, @"the file is renamed in case only");
    CHECK(SpinUntil(^BOOL { return preview.shownTitle == nil; }), @"a theme renamed in case only closes its sample: %@", preview.shownTitle);
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"and nothing is watched: %@", OpenFilesIn(parent));
    void (^asBefore)(NSString *) = ^(NSString *when) {
        CheckClosed(list, when);
        CHECK([list.titles isEqual:titlesBefore] && [list.titles[(NSUInteger)table.selectedRow] isEqual:@"Extra 3"],
              @"%@: the list is not read again and keeps its selection: %@", when, list.titles);
        CHECK(owner.chosen.count == chosenBefore && owner.changes.count == changesBefore && [owner.editingThemeTitle isEqual:editingBefore]
              && [owner.lightThemeTitle isEqual:@"Extra 3"], @"%@: Settings is told nothing: %@ %@", when, owner.chosen, owner.changes);
        CHECK([Marks(list, @"Extra 3") containsObject:Text(@"catalog.appearance.0.0.title")], @"%@: the row keeps its mark: %@", when, Marks(list, @"Extra 3"));
        Spin(0.1);
        CHECK(OpenFilesIn(parent).count == 0, @"%@: nothing is watched: %@", when, OpenFilesIn(parent));
    };
    before = presented;
    [table keyDown:Space(window)];
    asBefore(@"the Space bar on the old name");
    Click(Eye(list, @"Extra 3"));
    asBefore(@"a click on the eye of the old name");
    CHECK(presented == before, @"no sample is asked for under the old name");
    [list reload];
    CHECK([list.titles containsObject:@"EXTRA 3"] && ![list.titles containsObject:@"Extra 3"], @"the list read again has the new name: %@", list.titles);
    Click(Eye(list, @"EXTRA 3"));
    CheckShown(list, @"EXTRA 3", @"under the new name");
    CHECK([OpenFilesIn(folder) isEqual:(@[@".", @"EXTRA 3.plist"])], @"the file is watched under its name: %@", OpenFilesIn(folder));
    CHECK([ThemeData(withBackground(extra3, 0.33)) writeToFile:path(@"EXTRA 3") atomically:YES], @"the file is saved");
    CHECK(SpinUntil(^BOOL { return shows(0.33); }) && [preview.shownTitle isEqual:@"EXTRA 3"], @"the save shows its colors: %@ %@", preview.shownTitle, preview.shownSample.backgroundColor);
    [preview close];
    owner.lightThemeTitle = @"LiteTheme";
    [list reload];

    // The file is renamed in case only right as the sample opens. After the watch has begun and before the name is
    // looked up: no sample. Right after the name was looked up: the watch hears it, and the sample closes.
    store.hookedTitle = @"Extra 2";
    store.beforeLookUp = ^{
        CHECK(rename(path(@"Extra 2").fileSystemRepresentation, path(@"EXTRA 2").fileSystemRepresentation) == 0, @"the file is renamed before the name is looked up");
    };
    SelectTitle(list, @"Extra 2");
    before = presented;
    [table keyDown:Space(window)];
    CHECK(store.beforeLookUp == nil, @"the list looked up the name");
    CheckClosed(list, @"after a rename before the name was looked up");
    CHECK(presented == before && SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"nothing is shown or watched: %@", OpenFilesIn(parent));
    CHECK(rename(path(@"EXTRA 2").fileSystemRepresentation, path(@"Extra 2").fileSystemRepresentation) == 0, @"the name is given back");
    Spin(0.1);
    store.afterLookUp = ^{
        CHECK(rename(path(@"Extra 2").fileSystemRepresentation, path(@"EXTRA 2").fileSystemRepresentation) == 0, @"the file is renamed after the name was looked up");
    };
    [table keyDown:Space(window)];
    CHECK(store.afterLookUp == nil, @"the list looked up the name");
    CHECK(SpinUntil(^BOOL { return preview.shownTitle == nil; }), @"a rename right after the name was looked up closes the sample: %@", preview.shownTitle);
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"and nothing is watched: %@", OpenFilesIn(parent));
    CHECK([list.titles containsObject:@"Extra 2"] && ![list.titles containsObject:@"EXTRA 2"], @"the list is not read again: %@", list.titles);

    // While the name of a theme is being edited, the file of another one is renamed elsewhere in case only (it is
    // EXTRA 2 now). A click on the eye of that row takes the name typed; the list read again for it has the new name
    // only, and the click does no more. The eye of the row under the new name shows its sample.
    SelectTitle(list, @"Extra 4 moved");
    [list renameTheme:nil];
    NSTextView *editor = [window.firstResponder isKindOfClass:NSTextView.class] ? (NSTextView *)window.firstResponder : nil;
    CHECK(editor != nil && editor.fieldEditor, @"the name of Extra 4 moved is being edited: %@", window.firstResponder);
    editor.string = @"Edited";
    before = presented;
    Click(Eye(list, @"Extra 2"));
    CHECK(window.firstResponder == table && [list.titles containsObject:@"Edited"] && [list.titles containsObject:@"EXTRA 2"] && ![list.titles containsObject:@"Extra 2"],
          @"the click takes the name typed, and the list has the new name of the other theme: %@", list.titles);
    CheckClosed(list, @"after a click on the eye of a name gone");
    CHECK(presented == before && [list.titles[(NSUInteger)table.selectedRow] isEqual:@"Edited"], @"the click does no more: %@", list.titles[(NSUInteger)table.selectedRow]);
    Click(Eye(list, @"EXTRA 2"));
    CheckShown(list, @"EXTRA 2", @"after a click on the eye of the new name");
    [preview close];

    // The folder of themes is moved away and a copy put in its place (a backup brought back): the sample closes and no
    // file of either folder is open. The next sample follows the file of the folder in place.
    Click(Eye(list, @"Extra 1"));
    CheckShown(list, @"Extra 1", @"before the folder is moved");
    NSString *moved = [folder stringByAppendingString:@" moved"];
    CHECK([NSFileManager.defaultManager moveItemAtPath:folder toPath:moved error:NULL] && [NSFileManager.defaultManager copyItemAtPath:moved toPath:folder error:NULL],
          @"the folder is moved and a copy put in its place");
    CHECK(SpinUntil(^BOOL { return preview.shownTitle == nil; }), @"the folder moved away closes the sample: %@", preview.shownTitle);
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0 && OpenFilesIn(moved).count == 0; }), @"no file of either folder is open: %@ %@", OpenFilesIn(folder), OpenFilesIn(moved));
    Click(Eye(list, @"Extra 1"));
    CheckShown(list, @"Extra 1", @"in the folder put in place");
    CHECK([OpenFilesIn(folder) isEqual:(@[@".", @"Extra 1.plist"])] && OpenFilesIn(moved).count == 0, @"the files in place are watched: %@ %@", OpenFilesIn(folder), OpenFilesIn(moved));
    CHECK([ThemeData(withBackground(Theme(folder, @"Extra 1"), 0.6)) writeToFile:path(@"Extra 1") atomically:YES], @"the file in place is saved");
    CHECK(SpinUntil(^BOOL { return shows(0.6); }), @"the sample follows the file in place: %@", preview.shownSample.backgroundColor);
    [preview close];
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"closed, no file is open: %@", OpenFilesIn(folder));
    [NSFileManager.defaultManager removeItemAtPath:moved error:NULL];

    // The folder is moved away again, and a new one made in its place with the same file in it (a hard link). Before
    // the watch has told of the move, the sample is placed again: the folder is not the one watched, so the watch is
    // made anew, and the sample stays, watching the folder in place.
    Click(Eye(list, @"Extra 1"));
    CheckShown(list, @"Extra 1", @"before the folder is moved again");
    TSSettingsThemeWatch *inMoved = CurrentWatch(list);
    CHECK([NSFileManager.defaultManager moveItemAtPath:folder toPath:moved error:NULL]
          && [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:NO attributes:nil error:NULL]
          && link([moved stringByAppendingPathComponent:@"Extra 1.plist"].fileSystemRepresentation, path(@"Extra 1").fileSystemRepresentation) == 0,
          @"the folder is moved and another made with the same file");
    [NSNotificationCenter.defaultCenter postNotificationName:NSTableViewSelectionDidChangeNotification object:table];
    CheckShown(list, @"Extra 1", @"placed again in the new folder");
    CHECK(CurrentWatch(list) != nil && CurrentWatch(list) != inMoved, @"the watch is made anew for the folder in place");
    Spin(0.3);
    CheckShown(list, @"Extra 1", @"after the move was heard");
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(moved).count == 0; }) && [OpenFilesIn(folder) isEqual:(@[@".", @"Extra 1.plist"])],
          @"the folder in place is watched, not the one moved away: %@ %@", OpenFilesIn(folder), OpenFilesIn(moved));
    [preview close];
    CHECK([NSFileManager.defaultManager removeItemAtPath:folder error:NULL] && [NSFileManager.defaultManager moveItemAtPath:moved toPath:folder error:NULL],
          @"the folder is put back");

    // The folder that holds the folder of themes is moved away and a copy put in its place (TeXShop's folder brought
    // back from a backup): with no key, the sample closes and no file of either is open. The next sample follows the
    // file of the copy.
    Click(Eye(list, @"Extra 1"));
    CheckShown(list, @"Extra 1", @"before the folder that holds the folder of themes is moved");
    NSString *movedParent = [parent stringByAppendingString:@" moved"];
    [NSFileManager.defaultManager removeItemAtPath:movedParent error:NULL];
    CHECK([NSFileManager.defaultManager moveItemAtPath:parent toPath:movedParent error:NULL] && [NSFileManager.defaultManager copyItemAtPath:movedParent toPath:parent error:NULL],
          @"the folder that holds the folder of themes is moved and a copy put in its place");
    CHECK(SpinUntil(^BOOL { return preview.shownTitle == nil; }), @"the folder that holds the folder of themes moved away closes the sample: %@", preview.shownTitle);
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0 && OpenFilesIn(movedParent).count == 0; }), @"no file of either is open: %@ %@", OpenFilesIn(parent), OpenFilesIn(movedParent));
    Click(Eye(list, @"Extra 1"));
    CheckShown(list, @"Extra 1", @"in the copy put in place");
    CHECK([OpenFilesIn(parent) isEqual:(@[@".", @"Extra 1.plist", @"Themes"])] && OpenFilesIn(movedParent).count == 0, @"the folders in place are watched: %@ %@", OpenFilesIn(parent), OpenFilesIn(movedParent));
    CHECK([ThemeData(withBackground(Theme(folder, @"Extra 1"), 0.7)) writeToFile:path(@"Extra 1") atomically:YES], @"the file in the copy is saved");
    CHECK(SpinUntil(^BOOL { return shows(0.7); }), @"the sample follows the file in the copy: %@", preview.shownSample.backgroundColor);
    [preview close];
    CHECK(SpinUntil(^BOOL { return OpenFilesIn(parent).count == 0; }), @"closed, no file is open: %@", OpenFilesIn(parent));
    [NSFileManager.defaultManager removeItemAtPath:movedParent error:NULL];
    [list.view removeFromSuperview];
}

// Settings scrolls its pane around the list: the sample closes when the pane scrolls, as when the list does, and stays
// when it does not.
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
    // A change of the pane's bounds that does not scroll it leaves the sample.
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:clip];
    CheckShown(list, first, @"after the pane told of its bounds without scrolling");
    [clip scrollToPoint:NSMakePoint(0, placed.y - 8)];
    [pane reflectScrolledClipView:clip];
    CheckClosed(list, @"after the pane scrolled");
    // Shown again where the pane is now, it stays until the pane scrolls again.
    Click(Eye(list, first));
    CheckShown(list, first, @"shown again in the pane");
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:clip];
    CheckShown(list, first, @"after the pane told of its bounds again");
    [clip scrollToPoint:NSMakePoint(0, placed.y)];
    [pane reflectScrolledClipView:clip];
    CheckClosed(list, @"after the pane scrolled back");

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
        CHECK(fabs((listBefore.y - inner.bounds.origin.y) - listScroll) < 0.5 && fabs((clip.bounds.origin.y - paneBefore.y) - paneScroll) < 0.5,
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
    // Then the pane moved by hand still closes the sample.
    [clip scrollToPoint:NSMakePoint(0, clip.bounds.origin.y - 8)];
    [pane reflectScrolledClipView:clip];
    CheckClosed(list, @"after the pane was scrolled by hand");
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
        NSBitmapImageRep *bitmap = BitmapOver(content, nil, content.subviews.firstObject.appearance);
        WritePNG(bitmap, [out stringByAppendingPathComponent:[NSString stringWithFormat:@"sample-%@.png", path.lastPathComponent.stringByDeletingPathExtension]]);
    }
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
    keysLeft = [NSMutableArray array];
    if ([command isEqualToString:@"pictures"]) {
        NSMutableArray<NSString *> *themes = [NSMutableArray array];
        for (int i = 6; i < argc; i++) [themes addObject:@(argv[i])];
        Pictures(folder, bundled, @(argv[5]), themes);
        return 0;
    }
    Owner *owner = [Owner new];
    NSString *sample = @"% The quadratic formula\n"
                       @"\\documentclass[11pt]{article}\n"
                       @"\\usepackage{amsmath}\n"
                       @"\\begin{document}\n"
                       @"\\section{Roots}\\label{sec:roots}\n"
                       @"The roots of $ax^2 + bx + c = 0$ are\n"
                       @"\\begin{equation}\n"
                       @"  x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}.\n"
                       @"\\end{equation}\n"
                       @"They are real when $b^2 \\geq 4ac$.\\footnote{See \\cite{knuth}.}\n"
                       @"The formula\\index{quadratic formula} is old. % a comment\n"
                       @"\\end{document}";
    CHECK([TSSettingsThemePreview.sampleText isEqualToString:sample], @"the source shown: %@", TSSettingsThemePreview.sampleText);
    CHECK([[sample substringWithRange:TSSettingsThemePreview.sampleCurrentLineRange] isEqualToString:@"The roots of $ax^2 + bx + c = 0$ are"], @"the line shown with the insertion point");
    CHECK([[sample substringWithRange:TSSettingsThemePreview.sampleSelectedRange] isEqualToString:@"real"]
          && TSSettingsThemePreview.sampleSelectedRange.location == [sample rangeOfString:@"They are real"].location + 9, @"the word shown selected");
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
    CheckSpellingSettings(owner, folder);
    CheckOpacity(owner, folder);
    puts("PASS: the sample of a theme has the theme's text, background, syntax, line and selection colors, the source font at 10 to 14 points, the appearance of its background and the opacity of its source windows, with commands that begin as the source's and brackets colored with the source's spelling settings");
    CheckList(folder, bundled);
    CheckFileChanges(bundled, folder.stringByDeletingLastPathComponent);
    CheckOuterScrolling(bundled, folder.stringByDeletingLastPathComponent);
    puts("PASS: each row has the eye; a click selects the row and shows the sample, a second click closes it, also on the row whose name was being edited; the Space bar pressed alone and Escape; the sample follows the selection, has the colors its file has now, and closes when the list or the pane around it scrolls, when a name is edited, and when the list is read again or leaves its window; while it is shown it follows its theme's file as something else writes, replaces, renames or deletes it");
} return 0; }
