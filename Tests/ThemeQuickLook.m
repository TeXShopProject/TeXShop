// SPDX-License-Identifier: GPL-2.0-or-later
// Settings › Themes: the Quick Look of a theme (TSSettingsThemeList.m, TSSettingsThemePreview.m), with what Settings
// gives it (-themeListStyleForColors: and -themeListHighlightsCurrentLine of TSPreferences-Color.m, and the style of a
// theme of TSAppDelegate.m, "Advanced Find field style"), all compiled unchanged. Built by
// Tests/run-theme-quick-look.py. The list stands in a window that is never put on screen, the popover is never
// shown (the preview's presenter notes what was asked), views are drawn into bitmaps, and the defaults stay in
// memory.
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSFontSupport.h"
#import "TSColorSupport.h"
#import "TSSyntaxColorScheme.h"
#import "TSSyntaxTeXOptions.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSPreferenceEffects.h"
#import "TSSettingsThemeList.h"
#import "TSSettingsThemePreview.h"
#import "TSThemeFileStore.h"
#import "TSThemeSystemColor.h"
#import "globals.h"

#define CHECK(condition, ...) do { if (!(condition)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, [NSString stringWithFormat:__VA_ARGS__].UTF8String); exit(1); } } while (0)

#include "ThemeQuickLookStyle.inc"

@interface Owner : NSObject <TSSettingsThemeListOwner>
@property (copy) NSString *editingThemeTitle, *lightThemeTitle, *darkThemeTitle;
@property NSWindow *window;
@property NSMutableArray<NSString *> *chosen;
@end
@implementation Owner
- (NSWindow *)themeListWindow { return self.window; }
- (NSDictionary *)newThemeColors { return nil; }
- (void)themeListDidChooseTitle:(NSString *)title { self.editingThemeTitle = title; [self.chosen addObject:title ?: @"(none)"]; }
- (void)themeListDidChangeTitle:(NSString *)oldTitle to:(NSString *)newTitle
{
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

// A view that fills itself with the window's background, under the list in the pictures.
@interface Backdrop : NSView
@end
@implementation Backdrop
- (void)drawRect:(NSRect)rect { [NSColor.windowBackgroundColor setFill]; NSRectFill(rect); }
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

// What the presenter was last asked.
static NSUInteger presented;
static NSPopover *presentedPopover;
static NSRect presentedRect;
static NSView *presentedView;
static NSRectEdge presentedEdge;

static void Record(TSSettingsThemePreview *preview)
{
    preview.presenter = ^(NSPopover *popover, NSRect rect, NSView *view, NSRectEdge edge) {
        presented++;
        presentedPopover = popover;
        presentedRect = rect;
        presentedView = view;
        presentedEdge = edge;
    };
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
    CHECK([content isKindOfClass:NSTextView.class] && [((NSTextView *)content).string isEqual:TSSettingsThemePreview.sampleText]
          && NSEqualSizes(preview.popover.contentSize, content.frame.size) && preview.popover.behavior == NSPopoverBehaviorTransient
          && preview.popover.delegate == preview, @"%@: the popover holds the sample at its size and closes at a click elsewhere", when);
}

static void CheckClosed(TSSettingsThemeList *list, NSString *when)
{
    CHECK(list.preview.shownTitle == nil && list.preview.popover == nil, @"%@: no sample is shown (%@)", when, list.preview.shownTitle);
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

static void CheckList(NSString *folder, NSString *bundled)
{
    SetDefaults();
    Owner *owner = [Owner new];
    owner.chosen = [NSMutableArray array];
    owner.lightThemeTitle = @"LiteTheme";
    owner.darkThemeTitle = @"DarkTheme";
    owner.editingThemeTitle = @"LiteTheme";
    TSSettingsThemeList *list = List(folder, bundled, owner);
    NSTableView *table = list.tableView;
    NSWindow *window = Host(list.view, 320, [NSAppearance appearanceNamed:NSAppearanceNameAqua]);
    owner.window = window;
    Record(list.preview);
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
    NSTextView *content = (NSTextView *)list.preview.popover.contentViewController.view;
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
        NSTextView *shown = (NSTextView *)following.contentViewController.view;
        CHECK(Same(shown.backgroundColor, Opaque(Theme(folder, titles[row]), @"EditorBackground"), .002), @"the sample is that of %@", titles[row]);
    }
    CHECK(!NSEqualRects(firstVisible, table.visibleRect), @"the list has scrolled to the last row");
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    CheckShown(list, titles.lastObject, @"a moment after the arrow keys");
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

    // While a name is being edited the keys are the name's, the Space bar too, and a click on an eye takes the name first.
    [list reload];
    [window.contentView layoutSubtreeIfNeeded];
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

    // Without a presenter of the test's, NSPopover would be asked: the preview has none of its own.
    TSSettingsThemePreview *fresh = [TSSettingsThemePreview new];
    CHECK(fresh.presenter == nil && fresh.shownTitle == nil && fresh.popover == nil, @"a new preview shows nothing");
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
    Owner *owner = [Owner new];
    for (NSString *path in themes) {
        NSDictionary *theme = [NSDictionary dictionaryWithContentsOfFile:path];
        CHECK(theme != nil, @"theme %@", path);
        NSTextView *view = Sample(owner, theme);
        WritePNG(Bitmap(view, 2), [out stringByAppendingPathComponent:[NSString stringWithFormat:@"sample-%@.png", path.lastPathComponent.stringByDeletingPathExtension]]);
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
    puts("PASS: the sample of a theme has the theme's text, background, syntax, line and selection colors, the source font at 10 to 14 points, and the appearance of its background");
    CheckList(folder, bundled);
    puts("PASS: each row has the eye; a click selects the row and shows the sample, a second click closes it; the Space bar and Escape; the sample follows the selection and closes when the list scrolls, is read again or leaves its window");
} return 0; }
