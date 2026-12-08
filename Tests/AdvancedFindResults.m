// SPDX-License-Identifier: GPL-2.0-or-later
// The Find All list of the Advanced Find panel: the matches, their lines and text, the edits, Highlight All with
// the colors of the groups, live update, a large document, the list in the panel, and its layout and images in every language.
// Built by Tests/run-advanced-find-results.py; no window is ever shown and the defaults stay in memory.
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "AdvancedFindTaskWait.h"
#import "TSLayoutManager.h"
#import "TSAdvancedFindPanelController+Private.h"
#import "TSAdvancedFindTextView.h"
#import "TSAdvancedFindHighlights.h"
#import "TSAdvancedFindMatchCache.h"
#import "TSAdvancedFindController+Private.h"

static int failures;
static void Check(BOOL ok, NSString *what)
{
    if (!ok) {
        fprintf(stderr, "FAIL: %s\n", what.UTF8String);
        failures++;
    }
}

#pragma mark Documents

/// One text storage, two TSLayoutManagers and text views (the split window), in a window that is never shown.
/// A text view whose find menu goes to the panel, as the source, the console and the log are in TeXShop.
@interface FindTargetTextView : NSTextView <TSAdvancedFindTarget>
@end

@implementation FindTargetTextView
@end

@interface TestDocument : NSObject
@property NSTextStorage *storage;
@property NSTextView *upper;
@property NSTextView *lower;
@property NSWindow *window;
@end

@implementation TestDocument
- (instancetype)initWithText:(NSString *)text
{
    if (!(self = [super init]))
        return nil;
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineSpacing = 1; // a paragraph attribute, as TeXShop's text has: fixing it widens the edited range
    _storage = [[NSTextStorage alloc] initWithString:text attributes:@{NSFontAttributeName: [NSFont userFixedPitchFontOfSize:14] ?: [NSFont systemFontOfSize:14],
                                                                       NSParagraphStyleAttributeName: paragraph}];
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 400) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                            backing:NSBackingStoreBuffered defer:YES];
    _window.releasedWhenClosed = NO;
    _window.title = @"sample.tex";
    NSMutableArray<NSTextView *> *views = [NSMutableArray array];
    for (NSInteger i = 0; i < 2; i++) {
        TSLayoutManager *layout = [TSLayoutManager new];
        [_storage addLayoutManager:layout];
        NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(400, 1e7)];
        container.widthTracksTextView = YES;
        [layout addTextContainer:container];
        NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 200 - 200 * i, 400, 200) textContainer:container];
        view.allowsUndo = YES;
        view.richText = NO;
        [_window.contentView addSubview:view];
        [views addObject:view];
    }
    _upper = views[0];
    _lower = views[1];
    return self;
}
@end

/// A window that, as the single window of the source and the Preview, gives the focus to its other side while the
/// side of a view is folded away.
@interface FoldingWindow : NSWindow <TSRevealsSideOfView>
@property BOOL folded;
@property NSView *otherSide;
@end

@implementation FoldingWindow
- (BOOL)makeFirstResponder:(NSResponder *)responder
{
    return [super makeFirstResponder:self.folded && [responder isKindOfClass:[NSTextView class]] ? self.otherSide : responder];
}
- (void)revealSideOfView:(NSView *)view { self.folded = NO; }
@end

static NSTextView *MakeTextView(NSString *string)
{
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    view.allowsUndo = YES;
    view.richText = NO;
    view.string = string;
    return view;
}

static void Edit(NSTextView *view, NSRange range, NSString *string)
{
    [view.textStorage replaceCharactersInRange:range withString:string];
}

/// Runs the run loop until `done` or a second has passed (a live update searches on a background queue).
static void RunLoopUntil(BOOL (^done)(void))
{
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:1];
    while (!done() && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

static NSString *Lines(TSAdvancedFindResults *results)
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (TSAdvancedFindResultItem *item in results.items)
        [lines addObject:[NSString stringWithFormat:@"%lu%@", (unsigned long)[results lineNumberOfItem:item], item.isStale ? @"x" : @""]];
    return [lines componentsJoinedByString:@" "];
}

static TSAdvancedFindResults *FindAll(NSTextView *view, NSString *findString, TSRegexFindOptions options, BOOL inSelection)
{
    NSError *error = nil;
    TSRegexFindPattern *pattern = [[TSRegexFindPattern alloc] initWithFindString:findString options:options error:&error];
    TSRegexSearch *find = pattern ? [[TSRegexSearch alloc] initWithString:view.string pattern:pattern lineEnding:nil
                                                               selectedRanges:view.selectedRanges inSelection:inSelection error:&error] : nil;
    if (!find) { // the tests below cannot go on
        fprintf(stderr, "FAIL: find all of %s: %s\n", findString.UTF8String, error.localizedDescription.UTF8String);
        exit(1);
    }
    return [[TSAdvancedFindResults alloc] initWithTextStorage:view.textStorage find:find findString:findString];
}

static NSDictionary *Attributes(void)
{
    return @{NSFontAttributeName: [NSFont systemFontOfSize:12]};
}

static NSColor *BackgroundAt(NSAttributedString *text, NSUInteger index)
{
    return index < text.length ? [text attribute:NSBackgroundColorAttributeName atIndex:index effectiveRange:NULL] : nil;
}

static TSAdvancedFindController *MakeController(NSUInteger *beeps)
{
    TSAdvancedFindSettings *settings = [[TSAdvancedFindSettings alloc] initWithDefaults:[TSMemoryDefaults new] findPasteboard:[NSPasteboard pasteboardWithUniqueName]];
    TSAdvancedFindController *controller = [[TSAdvancedFindController alloc] initWithSettings:settings];
    controller.beepHandler = ^{ (*beeps)++; };
    controller.lineEndingHandler = ^NSString *(NSTextView *view) { return @"\n"; };
    return controller;
}

#pragma mark Highlight All with groups

/// The color drawn at the middle of `range`, under the glyphs, in the never shown window.
static NSColor *ColorAt(NSTextView *view, NSRange range)
{
    __block NSColor *color = nil;
    [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [view.layoutManager ensureLayoutForTextContainer:view.textContainer];
        NSRect rect = [view.layoutManager boundingRectForGlyphRange:[view.layoutManager glyphRangeForCharacterRange:range actualCharacterRange:NULL]
                                                    inTextContainer:view.textContainer];
        rect = NSOffsetRect(rect, view.textContainerOrigin.x, view.textContainerOrigin.y);
        [view setNeedsDisplay:YES];
        NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
        CGFloat scale = rep.pixelsWide / NSWidth(view.bounds);
        color = [[rep colorAtX:(NSInteger)(NSMidX(rect) * scale) y:(NSInteger)((NSMaxY(rect) - 1) * scale)] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    return color;
}

/// The color drawn at the middle of `range` when the layout manager draws the background of the line of `range` only,
/// as when a part of the text is drawn again.
static NSColor *ColorDrawingLineOnly(NSTextView *view, NSRange range)
{
    __block NSColor *color = nil;
    [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
        NSLayoutManager *layout = view.layoutManager;
        [layout ensureLayoutForTextContainer:view.textContainer];
        NSRange glyphs = [layout glyphRangeForCharacterRange:range actualCharacterRange:NULL];
        NSRange lineGlyphs;
        NSRect line = [layout lineFragmentRectForGlyphAtIndex:glyphs.location effectiveRange:&lineGlyphs];
        NSRect rect = [layout boundingRectForGlyphRange:glyphs inTextContainer:view.textContainer];
        NSPoint origin = view.textContainerOrigin;
        NSColor *background = view.backgroundColor;
        NSImage *image = [NSImage imageWithSize:view.bounds.size flipped:YES drawingHandler:^BOOL(NSRect bounds) {
            [background setFill];
            NSRectFill(bounds);
            [layout drawBackgroundForGlyphRange:lineGlyphs atPoint:origin];
            return YES;
        }];
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:(CGImageRef _Nonnull)[image CGImageForProposedRect:NULL context:nil hints:nil]];
        CGFloat scale = rep.pixelsWide / NSWidth(view.bounds);
        color = [[rep colorAtX:(NSInteger)((NSMidX(rect) + origin.x) * scale) y:(NSInteger)((NSMaxY(line) + origin.y - 1) * scale)]
                 colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    return color;
}

/// `colors`, translucent, painted in turn over `background` in a bitmap like the one the view is drawn into.
static NSColor *Over(NSTextView *view, NSColor *background, NSArray<NSColor *> *colors)
{
    NSRect square = NSMakeRect(0, 0, 4, 4);
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:square];
    [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [background setFill];
        NSRectFill(square);
        for (NSColor *color in colors) {
            [color setFill];
            NSRectFillUsingOperation(square, NSCompositingOperationSourceOver);
        }
        [NSGraphicsContext restoreGraphicsState];
    }];
    return [[rep colorAtX:1 y:1] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
}

/// Within 0.06: the system colors lie partly outside sRGB, and the text view blends them a little differently from
/// a plain bitmap; a group color mixed with the highlight color is more than 0.2 away.
static BOOL SameColor(NSColor *_Nullable a, NSColor *_Nullable b)
{
    return a && b && fabs(a.redComponent - b.redComponent) < 0.06 && fabs(a.greenComponent - b.greenComponent) < 0.06
        && fabs(a.blueComponent - b.blueComponent) < 0.06;
}

static NSRange Of(NSString *part, NSString *string, NSUInteger occurrence)
{
    NSRange found = NSMakeRange(0, 0);
    for (NSUInteger i = 0; i <= occurrence; i++)
        found = [string rangeOfString:part options:0 range:NSMakeRange(NSMaxRange(found), string.length - NSMaxRange(found))];
    return found;
}

/// A TSLayoutManager that notes the character ranges whose display it invalidates.
@interface RecordingLayoutManager : TSLayoutManager
@property NSMutableArray<NSValue *> *invalidated;
@end

@implementation RecordingLayoutManager
- (void)invalidateDisplayForCharacterRange:(NSRange)range
{
    [self.invalidated addObject:[NSValue valueWithRange:range]];
    [super invalidateDisplayForCharacterRange:range];
}
@end

/// Whether the display of `range` was invalidated, in the edited text.
static BOOL Invalidated(RecordingLayoutManager *layout, NSRange range)
{
    NSMutableIndexSet *all = [NSMutableIndexSet indexSet];
    for (NSValue *value in layout.invalidated)
        if (value.rangeValue.location != NSNotFound)
            [all addIndexesInRange:value.rangeValue];
    return [all containsIndexesInRange:range];
}

/// An edit that takes a highlight away redraws all of it, also where it lies beyond the edited line: the first line
/// of a match over lines, or the match of a group on another line. Two views of the text (a split window). The text is
/// never drawn in full by the test: what the layout managers are asked to draw again is noted.
static void TestHighlightRedisplay(void)
{
    NSUInteger beeps = 0;
    TSAdvancedFindController *controller = MakeController(&beeps);
    controller.settings.options = TSRegexFindDefaultOptions | TSRegexFindRegularExpression;
    for (NSString *pattern in @[@"(abc)(?=[\\s\\S]*(zzz))", @"abc[\\s\\S]*zzz"]) {
        NSString *text = @"abc first line\nsecond line\nthird line zzz\n";
        NSTextStorage *storage = [[NSTextStorage alloc] initWithString:text attributes:@{NSFontAttributeName: [NSFont userFixedPitchFontOfSize:14] ?: [NSFont systemFontOfSize:14]}];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 400) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        NSMutableArray<RecordingLayoutManager *> *layouts = [NSMutableArray array];
        NSMutableArray<NSTextView *> *views = [NSMutableArray array];
        for (NSInteger i = 0; i < 2; i++) {
            RecordingLayoutManager *layout = [RecordingLayoutManager new];
            [storage addLayoutManager:layout];
            NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(400, 1e7)];
            [layout addTextContainer:container];
            NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 200 - 200 * i, 400, 200) textContainer:container];
            view.allowsUndo = YES;
            [window.contentView addSubview:view];
            [layout ensureLayoutForTextContainer:container];
            [layouts addObject:layout];
            [views addObject:view];
        }
        controller.settings.findString = pattern;
        Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, views[0])
              && [TSAdvancedFindHighlights existingHighlightsForTextStorage:storage].ranges.count == 1, [NSString stringWithFormat:@"%@: one highlight", pattern]);
        for (RecordingLayoutManager *layout in layouts)
            layout.invalidated = [NSMutableArray array];
        NSRange z = [text rangeOfString:@"zzz"];
        Edit(views[1], NSMakeRange(z.location + 2, 1), @"X");
        Check([TSAdvancedFindHighlights existingHighlightsForTextStorage:storage].ranges.count == 0, [NSString stringWithFormat:@"%@: the edit takes it away", pattern]);
        // Once the edit is done, before the window is drawn: one pass of the run loop
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        for (NSUInteger i = 0; i < 2; i++)
            Check(Invalidated(layouts[i], NSMakeRange(0, 3)) && Invalidated(layouts[i], NSMakeRange(z.location, 3)),
                  [NSString stringWithFormat:@"%@: view %lu draws again the first line as well as the edited one (%@)", pattern, (unsigned long)i, layouts[i].invalidated]);
        // An edit that takes nothing away redraws no more than the layout manager does itself.
        Edit(views[1], NSMakeRange(z.location + 2, 1), @"z");
        Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, views[0]), [NSString stringWithFormat:@"%@: highlighted again", pattern]);
        for (RecordingLayoutManager *layout in layouts)
            layout.invalidated = [NSMutableArray array];
        Edit(views[0], NSMakeRange(storage.length, 0), @"x");
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        Check([TSAdvancedFindHighlights existingHighlightsForTextStorage:storage].ranges.count == 1 && !Invalidated(layouts[0], NSMakeRange(0, 3)),
              [NSString stringWithFormat:@"%@: an edit after the highlight keeps it and does not redraw it", pattern]);
        [window close];
    }
}

/// Multiple Replace may highlight a match that contains another (a rule for the whole of three lines and one for "b"):
/// the matches are sorted by their start, not by their end. The long one shows on every line, moves with an edit
/// before it and goes, all of it, when an edit touches it, while the short one stays.
static void TestOverlappingHighlights(void)
{
    NSTextStorage *storage = [[NSTextStorage alloc] initWithString:@"abc\ndef\nghi" attributes:@{NSFontAttributeName: [NSFont userFixedPitchFontOfSize:14] ?: [NSFont systemFontOfSize:14]}];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 400) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    NSMutableArray<RecordingLayoutManager *> *layouts = [NSMutableArray array];
    NSMutableArray<NSTextView *> *views = [NSMutableArray array];
    for (NSInteger i = 0; i < 2; i++) {
        RecordingLayoutManager *layout = [RecordingLayoutManager new];
        [storage addLayoutManager:layout];
        NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(400, 1e7)];
        [layout addTextContainer:container];
        NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 200 - 200 * i, 400, 200) textContainer:container];
        [window.contentView addSubview:view];
        [layout ensureLayoutForTextContainer:container];
        layout.invalidated = [NSMutableArray array];
        [layouts addObject:layout];
        [views addObject:view];
    }
    NSTextView *view = views[0];
    NSColor *plain = ColorDrawingLineOnly(view, NSMakeRange(9, 1));
    NSColor *lit = Over(view, plain, @[TSAdvancedFindHighlights.color]);
    TSAdvancedFindHighlights *highlights = [TSAdvancedFindHighlights highlightsForTextStorage:storage];
    highlights.ranges = @[[NSValue valueWithRange:NSMakeRange(0, 11)], [NSValue valueWithRange:NSMakeRange(1, 1)]]; // as Multiple Replace sorts them
    Check(Invalidated(layouts[0], NSMakeRange(0, 11)) && Invalidated(layouts[1], NSMakeRange(0, 11)), @"overlapping: setting them redraws the long one");
    Check(SameColor(ColorDrawingLineOnly(view, NSMakeRange(5, 1)), lit) && SameColor(ColorDrawingLineOnly(view, NSMakeRange(9, 1)), lit),
          @"overlapping: the long one shows when its second or third line is drawn alone");
    // An edit before both moves them; the long one still shows on its last line
    Edit(view, NSMakeRange(0, 0), @"xy ");
    Check(highlights.ranges.count == 2 && NSEqualRanges(highlights.ranges[0].rangeValue, NSMakeRange(3, 11)) && NSEqualRanges(highlights.ranges[1].rangeValue, NSMakeRange(4, 1))
          && SameColor(ColorDrawingLineOnly(view, NSMakeRange(12, 1)), lit), @"overlapping: an edit before them moves both, and the long one shows on its last line");
    // An edit inside the long one, away from the short one, takes the long one away, all of it
    for (RecordingLayoutManager *layout in layouts)
        layout.invalidated = [NSMutableArray array];
    Edit(view, NSMakeRange(8, 1), @"X"); // the e of def
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    Check(highlights.ranges.count == 1 && NSEqualRanges(highlights.ranges[0].rangeValue, NSMakeRange(4, 1)),
          [NSString stringWithFormat:@"overlapping: an edit in the long one drops it and keeps the short one (%@)", highlights.ranges]);
    Check(Invalidated(layouts[0], NSMakeRange(3, 11)) && Invalidated(layouts[1], NSMakeRange(3, 11)), @"overlapping: all of the long one is drawn again");
    Check(SameColor(ColorDrawingLineOnly(view, NSMakeRange(12, 1)), plain) && SameColor(ColorDrawingLineOnly(view, NSMakeRange(4, 1)), lit),
          @"overlapping: its lines are plain again, the short one is still highlighted");
    [window close];
}

#pragma mark The text of the matches

/// The pixels of the glyphs of `range` (in the middle of the line): how many are near `color`, of all that are not
/// the background colors `backgrounds`.
static NSUInteger PixelsNear(NSTextView *view, NSRange range, NSColor *color, NSUInteger *_Nullable glyphPixels, NSArray<NSColor *> *backgrounds)
{
    __block NSUInteger near = 0, all = 0;
    [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [view.layoutManager ensureLayoutForTextContainer:view.textContainer];
        NSRect rect = [view.layoutManager boundingRectForGlyphRange:[view.layoutManager glyphRangeForCharacterRange:range actualCharacterRange:NULL]
                                                    inTextContainer:view.textContainer];
        rect = NSInsetRect(NSOffsetRect(rect, view.textContainerOrigin.x, view.textContainerOrigin.y), 1, 2);
        [view setNeedsDisplay:YES];
        NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
        CGFloat scale = rep.pixelsWide / NSWidth(view.bounds);
        NSColor *target = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        for (NSInteger y = (NSInteger)(NSMinY(rect) * scale); y < (NSInteger)(NSMaxY(rect) * scale); y++)
            for (NSInteger x = (NSInteger)(NSMinX(rect) * scale); x < (NSInteger)(NSMaxX(rect) * scale); x++) {
                NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                BOOL background = NO;
                for (NSColor *b in backgrounds)
                    background = background || SameColor(c, [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace]);
                if (background)
                    continue;
                all++;
                if (fabs(c.redComponent - target.redComponent) < 0.2 && fabs(c.greenComponent - target.greenComponent) < 0.2
                    && fabs(c.blueComponent - target.blueComponent) < 0.2)
                    near++;
            }
    }];
    if (glyphPixels)
        *glyphPixels = all;
    return near;
}

/// A match of Highlight All is opaque, its text in matchTextColor whatever the theme, light or dark, as the system shows
/// the match found; a group keeps the text's own color; the selection shows over a match.
static void TestMatchText(void)
{
    NSUInteger beeps = 0;
    TSAdvancedFindController *controller = MakeController(&beeps);
    controller.settings.options = TSRegexFindDefaultOptions | TSRegexFindRegularExpression;
    Check([TSAdvancedFindHighlights.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace].alphaComponent == 1, @"the match color is opaque");
    Check([TSAdvancedFindHighlights.listColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace].alphaComponent < 1, @"the list keeps its see-through color");
    NSColor *red = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    for (NSColor *background in @[NSColor.whiteColor, [NSColor colorWithSRGBRed:0.1 green:0.1 blue:0.12 alpha:1]]) {
        NSString *name = background == NSColor.whiteColor ? @"light" : @"dark";
        NSString *text = @"WWW MMM WWW plain";
        TestDocument *document = [[TestDocument alloc] initWithText:text];
        [document.storage addAttribute:NSForegroundColorAttributeName value:red range:NSMakeRange(0, text.length)];
        NSTextView *view = document.upper;
        for (NSTextView *part in @[document.upper, document.lower])
            part.backgroundColor = background;
        NSColor *yellow = Over(view, background, @[TSAdvancedFindHighlights.color]);
        controller.settings.findString = @"WWW";
        Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, view), @"Highlight All");
        NSUInteger glyphs = 0;
        NSUInteger black = PixelsNear(view, Of(@"WWW", text, 0), TSAdvancedFindHighlights.matchTextColor, &glyphs, @[yellow]);
        NSUInteger redInMatch = PixelsNear(view, Of(@"WWW", text, 0), red, NULL, @[yellow]);
        Check(glyphs > 20 && black * 2 > glyphs && redInMatch == 0,
              [NSString stringWithFormat:@"%@: the text of a match is drawn in the match text color, not its own (%lu of %lu glyph pixels, %lu red)",
               name, (unsigned long)black, (unsigned long)glyphs, (unsigned long)redInMatch]);
        Check(SameColor(ColorAt(view, Of(@"WWW", text, 1)), yellow) && SameColor(ColorAt(document.lower, Of(@"WWW", text, 0)), yellow),
              [NSString stringWithFormat:@"%@: the match is painted opaque in both parts (%@, expected %@)", name, ColorAt(view, Of(@"WWW", text, 1)), yellow]);
        Check(PixelsNear(view, Of(@"MMM", text, 0), red, NULL, @[background]) > 20 && PixelsNear(view, Of(@"plain", text, 0), red, NULL, @[background]) > 20,
              [NSString stringWithFormat:@"%@: the text outside the matches keeps its color", name]);
        // A drawing of part of the text, from inside a match, still draws its text in the match text color
        __block NSUInteger partBlack = 0;
        [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
            NSLayoutManager *layout = view.layoutManager;
            NSRange glyphRange = [layout glyphRangeForCharacterRange:NSMakeRange(1, 1) actualCharacterRange:NULL];
            NSRect rect = [layout boundingRectForGlyphRange:glyphRange inTextContainer:view.textContainer];
            NSImage *image = [NSImage imageWithSize:view.bounds.size flipped:YES drawingHandler:^BOOL(NSRect bounds) {
                [background setFill];
                NSRectFill(bounds);
                [layout drawBackgroundForGlyphRange:glyphRange atPoint:view.textContainerOrigin];
                [layout drawGlyphsForGlyphRange:glyphRange atPoint:view.textContainerOrigin];
                return YES;
            }];
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:(CGImageRef _Nonnull)[image CGImageForProposedRect:NULL context:nil hints:nil]];
            CGFloat scale = rep.pixelsWide / NSWidth(view.bounds);
            rect = NSInsetRect(NSOffsetRect(rect, view.textContainerOrigin.x, view.textContainerOrigin.y), 0, 2);
            for (NSInteger y = (NSInteger)(NSMinY(rect) * scale); y < (NSInteger)(NSMaxY(rect) * scale); y++)
                for (NSInteger x = (NSInteger)(NSMinX(rect) * scale); x < (NSInteger)(NSMaxX(rect) * scale); x++) {
                    NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                    if (c.redComponent < 0.2 && c.greenComponent < 0.2 && c.blueComponent < 0.2)
                        partBlack++;
                }
        }];
        Check(partBlack > 10, [NSString stringWithFormat:@"%@: one glyph of a match drawn alone is in the match text color (%lu)", name, (unsigned long)partBlack]);

        // In a PDF (and so in print) the text of a match is in the match text color, once, on the yellow
        NSData *pdf = [view dataWithPDFInsideRect:view.bounds];
        NSString *pdfText = [[PDFDocument alloc] initWithData:pdf].string ?: @"";
        NSUInteger copies = [pdfText componentsSeparatedByString:@"WWW"].count - 1;
        Check(copies == 2, [NSString stringWithFormat:@"%@: the PDF has the text of each match once (%@)", name, pdfText]);
        __block NSUInteger pdfBlack = 0, pdfYellow = 0, pdfRed = 0, pdfAll = 0;
        NSPDFImageRep *pdfRep = [NSPDFImageRep imageRepWithData:pdf];
        NSBitmapImageRep *page = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)NSWidth(view.bounds) * 2 pixelsHigh:(NSInteger)NSHeight(view.bounds) * 2
                                                                    bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        page.size = view.bounds.size;
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:page];
        [NSColor.whiteColor setFill];
        NSRectFill(view.bounds);
        [pdfRep drawInRect:view.bounds];
        [NSGraphicsContext restoreGraphicsState];
        NSRect first = [view.layoutManager boundingRectForGlyphRange:[view.layoutManager glyphRangeForCharacterRange:Of(@"WWW", text, 0) actualCharacterRange:NULL]
                                                     inTextContainer:view.textContainer];
        first = NSInsetRect(NSOffsetRect(first, view.textContainerOrigin.x, view.textContainerOrigin.y), 1, 2);
        for (NSInteger y = (NSInteger)(NSMinY(first) * 2); y < (NSInteger)(NSMaxY(first) * 2); y++)
            for (NSInteger x = (NSInteger)(NSMinX(first) * 2); x < (NSInteger)(NSMaxX(first) * 2); x++) {
                NSColor *c = [[page colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                pdfAll++;
                if (c.redComponent < 0.2 && c.greenComponent < 0.2 && c.blueComponent < 0.2) pdfBlack++;
                else if (c.redComponent > 0.8 && c.greenComponent > 0.8 && c.blueComponent < 0.6) pdfYellow++;
                else if (c.redComponent > 0.7 && c.greenComponent < 0.4) pdfRed++;
            }
        Check(pdfBlack > 20 && pdfYellow > pdfAll / 3 && pdfRed == 0,
              [NSString stringWithFormat:@"%@: in a PDF a match is black letters on yellow (%lu black, %lu yellow, %lu red of %lu)", name,
               (unsigned long)pdfBlack, (unsigned long)pdfYellow, (unsigned long)pdfRed, (unsigned long)pdfAll]);

        // The selection shows over a match, with the text in its own color
        view.selectedRange = Of(@"WWW", text, 1);
        Check(!SameColor(ColorAt(view, Of(@"WWW", text, 1)), yellow) && PixelsNear(view, Of(@"WWW", text, 1), red, NULL, @[]) > 20,
              [NSString stringWithFormat:@"%@: the selection shows over a selected match, its text in its own color", name]);
        Check(SameColor(ColorAt(document.lower, Of(@"WWW", text, 1)), yellow),
              [NSString stringWithFormat:@"%@: the selection of one part does not uncover the match in the other", name]);
        // A PDF or print shows no selection: a selected match is highlighted there
        NSPDFImageRep *selectedPDF = [NSPDFImageRep imageRepWithData:[view dataWithPDFInsideRect:view.bounds]];
        NSBitmapImageRep *selectedPage = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)NSWidth(view.bounds) pixelsHigh:(NSInteger)NSHeight(view.bounds)
                                                                            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:selectedPage];
        [selectedPDF drawInRect:view.bounds];
        [NSGraphicsContext restoreGraphicsState];
        NSRect second = [view.layoutManager boundingRectForGlyphRange:[view.layoutManager glyphRangeForCharacterRange:Of(@"WWW", text, 1) actualCharacterRange:NULL]
                                                      inTextContainer:view.textContainer];
        second = NSOffsetRect(second, view.textContainerOrigin.x, view.textContainerOrigin.y);
        NSColor *underSelected = [[selectedPage colorAtX:(NSInteger)NSMidX(second) y:(NSInteger)NSMaxY(second) - 1] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        Check(underSelected.redComponent > 0.9 && underSelected.greenComponent > 0.9 && underSelected.blueComponent < 0.6, [NSString stringWithFormat:@"%@: in a PDF a selected match is highlighted (%@)", name, underSelected]);
        view.selectedRange = NSMakeRange(1, 0);

        // A group keeps the text's own color over its see-through color
        controller.settings.findString = @"(MMM)";
        Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, view), @"Highlight All with a group");
        Check(PixelsNear(view, Of(@"MMM", text, 0), red, NULL, @[]) > 20 && PixelsNear(view, Of(@"WWW", text, 0), red, NULL, @[background]) > 20,
              [NSString stringWithFormat:@"%@: a group keeps the color of its text, and the old matches are gone", name]);
        [document.window close];
    }
}

/// The marker of an invisible or control character inside a match is in the match text color too.
static void TestMatchMarkers(void)
{
    NSColor *red = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    NSString *text = [NSString stringWithFormat:@"ab%Ccd%Cef", (unichar)1, (unichar)1];
    TestDocument *document = [[TestDocument alloc] initWithText:text];
    NSTextView *view = document.upper;
    // The color of the marks, which the document hands to its layout managers with its theme's colors.
    ((TSLayoutManager *)view.layoutManager).invisibleCharacterColor = red;
    view.selectedRange = NSMakeRange(text.length, 0);
    NSUInteger before = PixelsNear(view, NSMakeRange(2, 1), red, NULL, @[view.backgroundColor]);
    [TSAdvancedFindHighlights highlightsForTextStorage:document.storage].ranges = @[[NSValue valueWithRange:NSMakeRange(1, 3)]];
    NSColor *yellow = Over(view, view.backgroundColor, @[TSAdvancedFindHighlights.color]);
    NSUInteger inMatch = PixelsNear(view, NSMakeRange(2, 1), red, NULL, @[yellow]);
    NSUInteger black = PixelsNear(view, NSMakeRange(2, 1), TSAdvancedFindHighlights.matchTextColor, NULL, @[yellow]);
    NSUInteger outside = PixelsNear(view, NSMakeRange(5, 1), red, NULL, @[view.backgroundColor]);
    Check(before > 10 && inMatch == 0 && black > 10 && outside > 10,
          [NSString stringWithFormat:@"the marker of a control character in a match is in the match text color (red before %lu, in the match %lu red and %lu black, outside %lu red)",
           (unsigned long)before, (unsigned long)inMatch, (unsigned long)black, (unsigned long)outside]);
    [document.window close];
}

/// Drawing a part of the text visits only the matches that may show there: with 100 times as many matches, the first
/// and the last lines take about as long to draw (before, every match and its groups were visited on every drawing).
static void TestHighlightScale(void)
{
    double (^drawTime)(NSUInteger, NSString *, BOOL) = ^double(NSUInteger lines, NSString *pattern, BOOL atEnd) {
        NSMutableString *text = [NSMutableString stringWithCapacity:lines * 12];
        for (NSUInteger i = 0; i < lines; i++)
            [text appendString:@"foo123 bar\n"];
        TestDocument *document = [[TestDocument alloc] initWithText:text];
        NSUInteger beeps = 0;
        TSAdvancedFindController *controller = MakeController(&beeps);
        controller.settings.options = TSRegexFindDefaultOptions | TSRegexFindRegularExpression;
        controller.settings.findString = pattern;
        TSTestPerform(controller, TSAdvancedFindActionHighlight, document.upper);
        NSLayoutManager *layout = document.upper.layoutManager;
        layout.allowsNonContiguousLayout = YES;
        NSUInteger length = text.length;
        NSRange characters = atEnd ? NSMakeRange(length - 256, 256) : NSMakeRange(0, 256);
        NSRange glyphs = [layout glyphRangeForCharacterRange:characters actualCharacterRange:NULL];
        [layout ensureLayoutForGlyphRange:glyphs];
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(400, 400)];
        double best = INFINITY;
        [image lockFocus];
        for (int run = 0; run < 30; run++) {
            NSDate *start = NSDate.date;
            [layout drawBackgroundForGlyphRange:glyphs atPoint:NSZeroPoint];
            best = MIN(best, -start.timeIntervalSinceNow);
        }
        [image unlockFocus];
        return best;
    };
    for (NSString *pattern in @[@"(foo)(\\d+)", @"foo\\d+"])
        for (NSNumber *end in @[@NO, @YES]) {
            double few = drawTime(2000, pattern, end.boolValue), many = drawTime(200000, pattern, end.boolValue);
            Check(many < few * 8 + 0.0005, [NSString stringWithFormat:@"%@: drawing the %@ lines with 200000 matches takes %.3f ms, with 2000 %.3f ms",
                                             pattern, end.boolValue ? @"last" : @"first", many * 1000, few * 1000]);
        }
}

static void TestHighlightGroups(void)
{
    NSUInteger beeps = 0;
    TSAdvancedFindController *controller = MakeController(&beeps);
    TSAdvancedFindSettings *settings = controller.settings;
    settings.options = TSRegexFindDefaultOptions | TSRegexFindRegularExpression;
    NSString *text = @"\\subsection{Intro} \\section{Body} plain";
    TestDocument *document = [[TestDocument alloc] initWithText:text];
    NSTextView *view = document.upper;
    NSColor *plain = ColorAt(view, Of(@"plain", text, 0));
    NSColor *match = TSAdvancedFindHighlights.color;
    NSArray<NSColor *> *groupColors = TSAdvancedFindHighlights.groupColors;
    Check([TSAdvancedFindResultsView.groupColors isEqual:groupColors], @"the list and the text have the same group colors");

    settings.findString = @"\\\\(sub)?section\\{(.*?)\\}";
    Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, view), @"Highlight All with groups");
    TSAdvancedFindHighlights *highlights = [TSAdvancedFindHighlights existingHighlightsForTextStorage:document.storage];
    Check(highlights.ranges.count == 2 && highlights.groups.count == 2 && highlights.groups[0].count == 2
          && NSEqualRanges(highlights.groups[0][0].rangeValue, Of(@"sub", text, 0)) && NSEqualRanges(highlights.groups[0][1].rangeValue, Of(@"Intro", text, 0))
          && highlights.groups[1][0].rangeValue.location == NSNotFound && NSEqualRanges(highlights.groups[1][1].rangeValue, Of(@"Body", text, 0)),
          @"the groups of each match are kept, one that did not take part as {NSNotFound, 0}");
    NSColor *expectedMatch = Over(view, plain, @[match]);
    NSColor *expectedFirst = Over(view, plain, @[groupColors[0]]), *expectedSecond = Over(view, plain, @[groupColors[1]]);
    for (NSTextView *part in @[document.upper, document.lower]) {
        NSString *name = part == document.upper ? @"upper" : @"lower";
        Check(SameColor(ColorAt(part, Of(@"section", text, 0)), expectedMatch),
              [NSString stringWithFormat:@"%@: the match outside its groups has the highlight color (%@, expected %@ over %@)", name, ColorAt(part, Of(@"section", text, 0)), expectedMatch, plain]);
        Check(SameColor(ColorAt(part, Of(@"sub", text, 0)), expectedFirst),
              [NSString stringWithFormat:@"%@: group 1 has its own color, not mixed with the highlight color (%@, expected %@; mixed %@)", name, ColorAt(part, Of(@"sub", text, 0)), expectedFirst, Over(part, plain, @[match, groupColors[0]])]);
        Check(SameColor(ColorAt(part, Of(@"Intro", text, 0)), expectedSecond),
              [NSString stringWithFormat:@"%@: group 2 has the next color (%@)", name, ColorAt(part, Of(@"Intro", text, 0))]);
        Check(SameColor(ColorAt(part, Of(@"section", text, 1)), expectedMatch) && SameColor(ColorAt(part, Of(@"Body", text, 0)), expectedSecond),
              [NSString stringWithFormat:@"%@: a group that did not take part leaves the highlight color", name]);
        Check(SameColor(ColorAt(part, Of(@"plain", text, 0)), plain), [NSString stringWithFormat:@"%@: the text after the matches is not highlighted", name]);
    }

    // Edits move a match with its groups, and drop it when they touch one of its groups
    Edit(view, NSMakeRange(0, 0), @"xx ");
    text = view.string;
    Check(highlights.ranges.count == 2 && NSEqualRanges(highlights.groups[0][1].rangeValue, Of(@"Intro", text, 0))
          && SameColor(ColorAt(view, Of(@"Intro", text, 0)), expectedSecond), @"an edit before the matches moves their groups");
    Edit(view, NSMakeRange(Of(@"Body", text, 0).location + 1, 1), @"O");
    text = view.string;
    Check(highlights.ranges.count == 1 && highlights.groups.count == 1 && NSEqualRanges(highlights.groups[0][0].rangeValue, Of(@"sub", text, 0))
          && SameColor(ColorAt(view, Of(@"BOdy", text, 0)), plain) && SameColor(ColorAt(view, Of(@"section", text, 1)), plain),
          @"an edit inside a group drops its match with all its groups");

    // A group inside another shows its own color
    document = [[TestDocument alloc] initWithText:@"abc abc"];
    view = document.upper;
    settings.findString = @"((a)b)c";
    Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, view), @"Highlight All with nested groups");
    Check(SameColor(ColorAt(view, NSMakeRange(0, 1)), Over(view, plain, @[groupColors[1]])) && SameColor(ColorAt(view, NSMakeRange(1, 1)), expectedFirst)
          && SameColor(ColorAt(view, NSMakeRange(2, 1)), expectedMatch), @"the inner group, the outer group, then the match");

    // A group outside the match (a lookahead) is colored too, and an edit there drops the match
    document = [[TestDocument alloc] initWithText:@"xyy x"];
    view = document.upper;
    highlights = [TSAdvancedFindHighlights highlightsForTextStorage:document.storage];
    settings.findString = @"x(?=(yy))";
    Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, view) && highlights.ranges.count == 1
          && SameColor(ColorAt(view, NSMakeRange(0, 1)), expectedMatch) && SameColor(ColorAt(view, NSMakeRange(2, 1)), expectedFirst),
          @"a group after the match has its color");
    Edit(view, NSMakeRange(2, 1), @"z");
    Check(highlights.ranges.count == 0 && SameColor(ColorAt(view, NSMakeRange(0, 1)), plain), @"an edit in that group drops the match");

    // A group on another line than its match shows when only its line is drawn: before its match (lookbehind) and
    // after it (lookahead)
    document = [[TestDocument alloc] initWithText:@"ab\ncd\nzz\n"];
    view = document.upper;
    NSColor *linePlain = ColorDrawingLineOnly(view, NSMakeRange(6, 1));
    settings.findString = @"(?<=(ab)\n)cd";
    Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, view)
          && SameColor(ColorDrawingLineOnly(view, NSMakeRange(0, 1)), Over(view, linePlain, @[groupColors[0]])),
          [NSString stringWithFormat:@"a group on the line before its match is drawn with that line alone (%@)", ColorDrawingLineOnly(view, NSMakeRange(0, 1))]);
    settings.findString = @"ab(?=\n(cd))";
    Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, view)
          && SameColor(ColorDrawingLineOnly(view, NSMakeRange(3, 1)), Over(view, linePlain, @[groupColors[0]])),
          [NSString stringWithFormat:@"a group on the line after its match is drawn with that line alone (%@)", ColorDrawingLineOnly(view, NSMakeRange(3, 1))]);
    Check(SameColor(ColorDrawingLineOnly(view, NSMakeRange(6, 1)), linePlain), @"the line after them is not highlighted");

    // Without groups, and when the ranges are set alone, the matches have the highlight color only
    document = [[TestDocument alloc] initWithText:@"cat cat"];
    view = document.upper;
    settings.findString = @"cat";
    settings.options = TSRegexFindDefaultOptions;
    Check(TSTestPerform(controller, TSAdvancedFindActionHighlight, view), @"Highlight All without groups");
    highlights = [TSAdvancedFindHighlights existingHighlightsForTextStorage:document.storage];
    Check(highlights.ranges.count == 2 && highlights.groups.count == 0 && SameColor(ColorAt(view, NSMakeRange(1, 1)), expectedMatch),
          @"plain text: the highlight color, no groups");
    [highlights setRanges:@[[NSValue valueWithRange:NSMakeRange(0, 3)]] groups:@[@[[NSValue valueWithRange:NSMakeRange(1, 1)]]]];
    highlights.ranges = @[[NSValue valueWithRange:NSMakeRange(0, 3)]];
    Check(highlights.groups.count == 0 && SameColor(ColorAt(view, NSMakeRange(1, 1)), expectedMatch), @"setting the ranges alone removes the groups");
    [highlights removeAll];
    Check(SameColor(ColorAt(view, NSMakeRange(1, 1)), plain), @"Remove Highlights removes the groups too");
}

#pragma mark The list's contents

static void TestLinesAndText(void)
{
    TSRegexFindOptions plain = TSRegexFindDefaultOptions, regex = TSRegexFindDefaultOptions | TSRegexFindRegularExpression;
    // Every kind of line break counts once: CRLF, CR, LF, and the Unicode line separator.
    NSTextView *view = MakeTextView(@"a\r\nb\rc\nab\u2028b");
    TSAdvancedFindResults *results = FindAll(view, @"b", plain, NO);
    Check([Lines(results) isEqualToString:@"2 4 5"], [NSString stringWithFormat:@"line numbers over CRLF, CR, LF and U+2028: %@", Lines(results)]);

    // The text: a little before the match ("…" when cut), the rest of the line, the match and its groups colored.
    NSString *longLine = [NSString stringWithFormat:@"%@\\textbf{x} and more", [@"" stringByPaddingToLength:40 withString:@"ab" startingAtIndex:0]];
    view = MakeTextView([NSString stringWithFormat:@"first\n%@\nlast", longLine]);
    results = FindAll(view, @"\\\\(text)(bf)\\{(x)\\}", regex, NO);
    NSArray<NSColor *> *groups = TSAdvancedFindResultsView.groupColors;
    NSColor *matchColor = NSColor.yellowColor;
    NSAttributedString *text = [results lineTextOfItem:results.items.firstObject attributes:Attributes() matchColor:matchColor groupColors:groups];
    Check([text.string hasPrefix:@"…"] && [text.string hasSuffix:@"\\textbf{x} and more"] && text.string.length == 1 + 30 + 19,
          [NSString stringWithFormat:@"the line is cut 30 characters before the match, as in OgreKit: [%@]", text.string]);
    Check([text attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] == NSColor.secondaryLabelColor, @"the cut mark is gray");
    NSUInteger backslash = [text.string rangeOfString:@"\\text"].location;
    Check(BackgroundAt(text, backslash) == matchColor, @"the match outside its groups has the match color");
    Check(BackgroundAt(text, backslash + 1) == groups[0] && BackgroundAt(text, backslash + 5) == groups[1] && BackgroundAt(text, backslash + 8) == groups[2],
          @"each group has its own color");
    Check(BackgroundAt(text, backslash - 1) == nil && BackgroundAt(text, text.length - 1) == nil, @"the text around the match is not colored");
    Check([results lineNumberOfItem:results.items.firstObject] == 2, @"the match is on line 2");

    // 250 characters at most, cut with a gray "…"; a cut never splits a surrogate pair.
    NSString *emoji = [@"" stringByPaddingToLength:600 withString:@"😀" startingAtIndex:0];
    view = MakeTextView([NSString stringWithFormat:@"x%@", emoji]);
    results = FindAll(view, @"x", plain, NO);
    text = [results lineTextOfItem:results.items.firstObject attributes:Attributes() matchColor:matchColor groupColors:groups];
    NSString *shown = [text.string substringToIndex:text.length - 1];
    Check(text.length <= 251 && [text.string hasSuffix:@"…"] && [shown canBeConvertedToEncoding:NSUTF8StringEncoding]
          && [text attribute:NSForegroundColorAttributeName atIndex:text.length - 1 effectiveRange:NULL] == NSColor.secondaryLabelColor,
          [NSString stringWithFormat:@"a long line is cut at 250 characters, between characters (%lu)", (unsigned long)text.length]);

    // A match over line breaks: one "⏎" for each, CRLF included; tabs are spaces.
    view = MakeTextView(@"x\tx a\r\nb tail");
    results = FindAll(view, @"a\\R+b", regex, NO);
    text = [results lineTextOfItem:results.items.firstObject attributes:Attributes() matchColor:matchColor groupColors:groups];
    Check([text.string isEqualToString:@"x x a⏎b tail"], [NSString stringWithFormat:@"line breaks in a match: [%@]", text.string]);
    Check(BackgroundAt(text, 5) == matchColor && BackgroundAt(text, 6) == matchColor && BackgroundAt(text, 7) == nil, @"the ⏎ of the match is colored");
}

/// The match "345" of "0123456789" after replacing `range` with `string`: "location,length" and "x" when stale.
static NSString *AfterEdit(NSRange range, NSString *string)
{
    NSTextView *view = MakeTextView(@"0123456789");
    TSAdvancedFindResults *results = FindAll(view, @"345", TSRegexFindDefaultOptions, NO);
    Edit(view, range, string);
    TSAdvancedFindResultItem *item = results.items.firstObject;
    return [NSString stringWithFormat:@"%lu,%lu%@", (unsigned long)item.currentRange.location, (unsigned long)item.currentRange.length, item.isStale ? @"x" : @""];
}

/// OgreKit's six cases of an edit and a match (OgreTextViewFindResult -updateOldRange:newRange:).
static void TestEditCases(void)
{
    NSDictionary<NSString *, NSString *> *got = @{
        @"before": AfterEdit(NSMakeRange(0, 2), @"abc"), @"after": AfterEdit(NSMakeRange(7, 2), @""),
        @"inside": AfterEdit(NSMakeRange(4, 1), @"XY"), @"over all": AfterEdit(NSMakeRange(2, 6), @"Q"),
        @"over the start": AfterEdit(NSMakeRange(2, 2), @"Q"), @"over the end": AfterEdit(NSMakeRange(5, 3), @"Q"),
        @"typed at the start": AfterEdit(NSMakeRange(3, 0), @"Q"), @"typed at the end": AfterEdit(NSMakeRange(6, 0), @"Q"),
    };
    NSDictionary<NSString *, NSString *> *want = @{
        @"before": @"4,3", @"after": @"3,3", @"inside": @"3,4x", @"over all": @"3,0x",
        @"over the start": @"3,2x", @"over the end": @"3,2x", @"typed at the start": @"4,3", @"typed at the end": @"3,3",
    };
    for (NSString *name in want)
        Check([got[name] isEqualToString:want[name]], [NSString stringWithFormat:@"an edit %@ the match: expected %@, got %@", name, want[name], got[name]]);
}

static void TestEdits(void)
{
    TSRegexFindOptions plain = TSRegexFindDefaultOptions;
    NSTextView *view = MakeTextView(@"ab\ncab\nxx ab");
    TSAdvancedFindResults *results = FindAll(view, @"ab", plain, NO);
    __block NSUInteger changes = 0;
    results.changeHandler = ^(TSAdvancedFindResults *changed) { changes++; };
    Check([Lines(results) isEqualToString:@"1 2 3"], [NSString stringWithFormat:@"three matches: %@", Lines(results)]);
    Edit(view, NSMakeRange(0, 0), @"new\n");
    Check([Lines(results) isEqualToString:@"2 3 4"] && changes == 1, [NSString stringWithFormat:@"a line added above moves every match down: %@", Lines(results)]);
    TSAdvancedFindResultItem *second = results.items[1];
    Check([[view.string substringWithRange:second.currentRange] isEqualToString:@"ab"], @"the moved range is the match");
    Edit(view, NSMakeRange(second.currentRange.location + 1, 0), @"Z"); // "aZb"
    Check([Lines(results) isEqualToString:@"2 3x 4"] && results.staleCount == 1, [NSString stringWithFormat:@"an edit inside a match makes it stale: %@", Lines(results)]);
    NSAttributedString *stale = [results lineTextOfItem:second attributes:Attributes() matchColor:NSColor.yellowColor groupColors:@[]];
    Check([stale.string isEqualToString:@"caZb"] && [stale attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] == NSColor.tertiaryLabelColor
          && BackgroundAt(stale, 1) == nil && [[view.string substringWithRange:second.currentRange] isEqualToString:@"aZb"],
          [NSString stringWithFormat:@"a stale row shows the text now, grayed, and its match grew with the edit: [%@]", stale.string]);
    Check(results.currentRanges.count == 2, @"a stale match is not in the current ranges");
    NSUInteger before = changes;
    [view.textStorage addAttribute:NSForegroundColorAttributeName value:NSColor.redColor range:NSMakeRange(0, 3)];
    Check(changes == before && results.staleCount == 1, @"a change of attributes only (syntax coloring) moves nothing");
    Edit(view, NSMakeRange(view.string.length, 0), @" ab");
    Check(results.items.count == 3, @"without live update, a new match is not listed");

    // Live update: the search runs again after the edit, with the same pattern.
    results.liveUpdateDelay = 0;
    results.updatesLive = YES;
    RunLoopUntil(^{ return [Lines(results) isEqualToString:@"2 4 4"]; });
    Check([Lines(results) isEqualToString:@"2 4 4"], [NSString stringWithFormat:@"turning live update on searches again: %@", Lines(results)]);
    Edit(view, NSMakeRange(0, 0), @"ab ");
    Check(results.items.count == 3, @"live update waits for the delay");
    RunLoopUntil(^{ return (BOOL)(results.items.count == 4); });
    Check([Lines(results) isEqualToString:@"1 2 4 4"], [NSString stringWithFormat:@"live update after the edit: %@", Lines(results)]);

    // Turning live update on right after the search does not search again.
    NSTextView *fresh = MakeTextView(@"ab ab");
    TSAdvancedFindResults *untouched = FindAll(fresh, @"ab", plain, NO);
    __block NSUInteger searches = 0;
    untouched.changeHandler = ^(TSAdvancedFindResults *changed) { searches++; };
    untouched.liveUpdateDelay = 0;
    untouched.updatesLive = YES;
    RunLoopUntil(^{ return (BOOL)(searches > 0); });
    Check(searches == 0, @"live update turned on with no edit since the search does not search again");
    // A search overtaken by an edit is dropped, and the newer one counts.
    Edit(fresh, NSMakeRange(5, 0), @" ab");
    Edit(fresh, NSMakeRange(8, 0), @" ab");
    RunLoopUntil(^{ return (BOOL)(untouched.items.count == 4); });
    Check(untouched.items.count == 4 && untouched.staleCount == 0, [NSString stringWithFormat:@"the last of quick edits wins: %lu", (unsigned long)untouched.items.count]);

    // Turning live update off keeps the list as it is: a search waiting for its delay, or one already running, does
    // not change it. Turned on again, it searches the text as it is now.
    NSTextView *paused = MakeTextView(@"ab ab");
    TSAdvancedFindResults *pausing = FindAll(paused, @"ab", plain, NO);
    pausing.liveUpdateDelay = 0.3;
    pausing.updatesLive = YES;
    Edit(paused, NSMakeRange(0, 2), @"zz");
    pausing.updatesLive = NO; // before the delay
    RunLoopUntil(^{ return NO; });
    Check(pausing.items.count == 2 && pausing.staleCount == 1, [NSString stringWithFormat:@"live update turned off before its delay: the list stays (%lu, %lu stale)",
                                                                (unsigned long)pausing.items.count, (unsigned long)pausing.staleCount]);
    pausing.updatesLive = YES;
    [pausing update]; // a search on the way
    pausing.updatesLive = NO;
    RunLoopUntil(^{ return NO; });
    Check(pausing.items.count == 2 && pausing.staleCount == 1, [NSString stringWithFormat:@"live update turned off while it searches: the list stays (%lu, %lu stale)",
                                                                (unsigned long)pausing.items.count, (unsigned long)pausing.staleCount]);
    pausing.liveUpdateDelay = 0;
    pausing.updatesLive = YES;
    RunLoopUntil(^{ return (BOOL)(pausing.items.count == 1); });
    Check(pausing.items.count == 1 && pausing.staleCount == 0, @"turned on again, the list is searched again");

    // A search the text was edited under is dropped: its matches are those of the older text.
    NSTextView *raced = MakeTextView(@"ab ab");
    TSAdvancedFindResults *racing = FindAll(raced, @"ab", plain, NO);
    __block NSUInteger raceChanges = 0;
    racing.changeHandler = ^(TSAdvancedFindResults *changed) { raceChanges++; };
    [racing update]; // searches a copy of "ab ab" on a background queue; its result waits for the main queue
    Edit(raced, NSMakeRange(0, 0), @"xx");
    RunLoopUntil(^{ return NO; }); // let the search finish and its result reach the main thread
    Check(raceChanges == 1 && NSEqualRanges(racing.items[0].currentRange, NSMakeRange(2, 2)) && NSEqualRanges(racing.items[1].currentRange, NSMakeRange(5, 2)),
          [NSString stringWithFormat:@"a search overtaken by an edit is dropped (%lu changes, first match at %@)", (unsigned long)raceChanges,
           NSStringFromRange(racing.items[0].currentRange)]);

    // In a selection: the scope follows the edits inside it, and matches outside it stay out.
    view = MakeTextView(@"ab ab | ab");
    view.selectedRange = NSMakeRange(0, 5);
    results = FindAll(view, @"ab", plain, YES);
    results.liveUpdateDelay = 0;
    results.updatesLive = YES;
    Check(results.items.count == 2, @"two matches in the selection");
    Edit(view, NSMakeRange(2, 0), @" ab");
    RunLoopUntil(^{ return (BOOL)(results.items.count == 3); });
    Check(results.items.count == 3, [NSString stringWithFormat:@"the scope grows with a match typed inside it: %lu", (unsigned long)results.items.count]);
    __block NSUInteger updates = 0;
    results.changeHandler = ^(TSAdvancedFindResults *changed) { updates++; };
    Edit(view, NSMakeRange(view.string.length, 0), @" ab");
    RunLoopUntil(^{ return (BOOL)(updates >= 2); }); // moved, then searched again
    Check(updates >= 2 && results.items.count == 3, @"a match typed after the scope is not listed");
    // An edit over the first characters of the scope stays inside it (OgreKit's rule would cut them off).
    view = MakeTextView(@"ab ab | ab");
    view.selectedRange = NSMakeRange(0, 5);
    results = FindAll(view, @"ab", TSRegexFindDefaultOptions, YES);
    results.liveUpdateDelay = 0;
    results.updatesLive = YES;
    Edit(view, NSMakeRange(0, 2), @"ab ab");
    RunLoopUntil(^{ return (BOOL)(results.items.count == 3); });
    Check(results.items.count == 3 && NSEqualRanges(results.scopeRanges.firstObject.rangeValue, NSMakeRange(0, 8)),
          [NSString stringWithFormat:@"an edit at the start of the scope stays in it: %lu", (unsigned long)results.items.count]);
}

/// Typing in TeXShop's text (TSLayoutManager, paragraph attributes, both views of a split window): the text storage
/// widens the edited range to the paragraph while it processes the edit; the list must use the edit itself.
static void TestTypingInDocument(void)
{
    TestDocument *document = [[TestDocument alloc] initWithText:@"ab cd ab\nab\n"];
    TSAdvancedFindResults *results = FindAll(document.upper, @"ab", TSRegexFindDefaultOptions, NO);
    document.lower.selectedRange = NSMakeRange(0, 0);
    [document.lower insertText:@"x" replacementRange:NSMakeRange(0, 0)];
    Check(results.staleCount == 0 && [Lines(results) isEqualToString:@"1 1 2"] && NSEqualRanges(results.items[1].currentRange, NSMakeRange(7, 2)),
          [NSString stringWithFormat:@"typing at the start of a line in the other view moves its matches without making them stale: %@", Lines(results)]);
    [document.upper insertText:@"y" replacementRange:NSMakeRange(5, 0)];
    Check(results.staleCount == 0 && NSEqualRanges(results.items[1].currentRange, NSMakeRange(8, 2)), @"typing between two matches of a line leaves both");
    [document.upper.undoManager undo];
    [document.upper.undoManager undo];
    Check(results.staleCount == 0 && NSEqualRanges(results.items[1].currentRange, NSMakeRange(6, 2)) && NSEqualRanges(results.items[2].currentRange, NSMakeRange(9, 2)),
          @"undo moves the matches back");
}

/// A large document: Find All, its line numbers and the rows the table shows stay quick.
static void TestLargeDocument(void)
{
    NSMutableString *string = [NSMutableString string];
    for (int i = 0; i < 20000; i++)
        [string appendString:@"\\section{ab} some text on the line\n"];
    NSTextView *view = MakeTextView(string);
    NSDate *start = NSDate.date;
    TSAdvancedFindResults *results = FindAll(view, @"ab", TSRegexFindDefaultOptions, NO);
    NSUInteger last = [results lineNumberOfItem:results.items.lastObject];
    NSTimeInterval elapsed = -start.timeIntervalSinceNow;
    Check(results.items.count == 20000 && last == 20000, @"20000 matches on their lines");
    Check(elapsed < 2, [NSString stringWithFormat:@"20000 matches listed in %.2f s", elapsed]);

    // A row of the list selects its match for Replace, as Find Next does: an empty match, and OgreKit's \- after the
    // match before it.
    {
        NSUInteger rowBeeps = 0;
        TSAdvancedFindController *finder = MakeController(&rowBeeps);
        TSAdvancedFindPanelController *rowPanel = [[TSAdvancedFindPanelController alloc] initWithFindController:finder];
        rowPanel.showsResults = NO;
        NSArray *rows = @[@[@" ab ab", @"(?=ab)", @"X", @(TSRegexReplacementSyntaxICU), @" ab Xab"],
                          @[@"a b", @"[ab]", @"<\\->", @(TSRegexReplacementSyntaxOgreKit), @"a < >"]];
        for (NSArray *row in rows) {
            TestDocument *rowDocument = [[TestDocument alloc] initWithText:row[0]];
            finder.settings.options = (TSRegexFindDefaultOptions | TSRegexFindRegularExpression) & ~TSRegexFindIgnoreEmptyMatches;
            finder.settings.findString = row[1];
            finder.settings.replaceString = row[2];
            finder.settings.replacementSyntax = (TSRegexReplacementSyntax)[row[3] integerValue];
            BOOL listed = TSTestPerform(finder, TSAdvancedFindActionFindAll, rowDocument.upper) && rowPanel.resultsView.results.items.count == 2;
            BOOL shown = [rowPanel.resultsView showItemAtRow:1];
            BOOL replaced = [finder performAction:TSAdvancedFindActionReplace inTextView:rowDocument.upper];
            Check(listed && shown && replaced && [rowDocument.storage.string isEqualToString:row[4]],
                  [NSString stringWithFormat:@"Replace after choosing the second row of %@: %@", row[1], rowDocument.storage.string]);
        }
        // A row of Find All in a selection: its match with the groups it was listed with, \- from the start of the
        // selection; the matches of the whole text are not searched for.
        NSArray *inSelection = @[@[@"\\G(b)|(b)", @"<$1:$2>", @(TSRegexReplacementSyntaxICU), @"a <b:>"],
                                 @[@"\\G(?=b)", @"X", @(TSRegexReplacementSyntaxICU), @"a Xb"],
                                 @[@"[ab]", @"<\\->", @(TSRegexReplacementSyntaxOgreKit), @"a <>"]];
        for (NSArray *row in inSelection) {
            TestDocument *rowDocument = [[TestDocument alloc] initWithText:@"a b"];
            finder.settings.options = (TSRegexFindDefaultOptions | TSRegexFindRegularExpression) & ~TSRegexFindIgnoreEmptyMatches;
            finder.settings.findString = row[0];
            finder.settings.replaceString = row[1];
            finder.settings.replacementSyntax = (TSRegexReplacementSyntax)[row[2] integerValue];
            finder.settings.inSelection = YES;
            rowDocument.upper.selectedRange = NSMakeRange(2, 1);
            BOOL listed = TSTestPerform(finder, TSAdvancedFindActionFindAll, rowDocument.upper) && rowPanel.resultsView.results.items.count == 1;
            finder.settings.inSelection = NO;
            BOOL shown = [rowPanel.resultsView showItemAtRow:0];
            TSRegexSearch *whole = [[TSRegexSearch alloc] initWithString:rowDocument.storage.string pattern:rowPanel.resultsView.results.pattern
                                                              lineEnding:nil selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:NO error:NULL];
            BOOL unsearched = [[TSAdvancedFindMatchCache cacheForTextStorage:rowDocument.storage] matchesForKey:TSMatchCacheKey(whole)] == nil;
            BOOL replaced = [finder performAction:TSAdvancedFindActionReplace inTextView:rowDocument.upper];
            Check(listed && shown && unsearched && replaced && [rowDocument.storage.string isEqualToString:row[3]],
                  [NSString stringWithFormat:@"Replace after choosing the row of %@ found in a selection: %@ (whole text searched: %d)", row[0], rowDocument.storage.string, !unsearched]);
        }
        // A row of a search the panel no longer holds is a selection made by hand.
        TestDocument *older = [[TestDocument alloc] initWithText:@"a b"];
        finder.settings.findString = @"(?=a)|(?=b)";
        finder.settings.replaceString = @"X";
        finder.settings.replacementSyntax = TSRegexReplacementSyntaxICU;
        BOOL listedOlder = TSTestPerform(finder, TSAdvancedFindActionFindAll, older.upper) && rowPanel.resultsView.results.items.count == 2;
        finder.settings.findString = @"\\b";
        [rowPanel.resultsView showItemAtRow:1];
        BOOL replacedOlder = [finder performAction:TSAdvancedFindActionReplace inTextView:older.upper];
        Check(listedOlder && !replacedOlder && [older.storage.string isEqualToString:@"a b"],
              [NSString stringWithFormat:@"a row of an older search is not replaced as a match (%@)", older.storage.string]);
        // A row makes its text view the one the panel acts on: the focus of its window, and the last target (not the
        // other part of the split, nor the document used last).
        TestDocument *split = [[TestDocument alloc] initWithText:@"dog dog"];
        TestDocument *other = [[TestDocument alloc] initWithText:@"B dog"];
        finder.settings.findString = @"dog";
        finder.settings.replaceString = @"cat";
        BOOL listedSplit = TSTestPerform(finder, TSAdvancedFindActionFindAll, split.upper) && rowPanel.resultsView.results.items.count == 2;
        [split.window makeFirstResponder:split.lower];
        split.lower.selectedRange = NSMakeRange(4, 3);
        [other.window makeFirstResponder:other.upper];
        [TSAdvancedFindController noteKeyWindowChange:other.window];
        [rowPanel.resultsView showItemAtRow:0];
        Check(listedSplit && split.window.firstResponder == split.upper && TSAdvancedFindController.targetTextView == split.upper && TSAdvancedFindController.lastTargetTextView != split.upper,
              @"a row makes its own text view the target of the panel");
        // The part of the split the list was made in is closed: a row goes to the part still shown; with no part
        // shown, it does nothing (Replace does not go on to another document).
        TestDocument *closed = [[TestDocument alloc] initWithText:@"dog dog"];
        BOOL listedClosed = TSTestPerform(finder, TSAdvancedFindActionFindAll, closed.lower) && rowPanel.resultsView.results.items.count == 2;
        closed.upper.selectedRange = NSMakeRange(4, 3);
        [closed.lower removeFromSuperview];
        BOOL shownClosed = [rowPanel.resultsView showItemAtRow:0];
        BOOL replacedClosed = [finder performAction:TSAdvancedFindActionReplace inTextView:TSAdvancedFindController.targetTextView ?: other.upper];
        Check(listedClosed && shownClosed && TSAdvancedFindController.targetTextView == closed.upper && replacedClosed
              && [closed.storage.string isEqualToString:@"cat dog"] && [other.storage.string isEqualToString:@"B dog"],
              [NSString stringWithFormat:@"a row of a part closed since goes to the part still shown (%@, %@)", closed.storage.string, other.storage.string]);
        Check(TSAdvancedFindController.testTargetTextView == nil && TSAdvancedFindController.targetTextView == closed.upper,
              @"after a row, the panel acts on its text view");
        [closed.upper removeFromSuperview];
        Check(TSAdvancedFindController.targetTextView == nil, @"after a row whose text view left its window, the panel acts on no other one");
        Check(![rowPanel.resultsView showItemAtRow:1] && [closed.storage.string isEqualToString:@"cat dog"], @"a row of a document no longer shown does nothing");
        [TSAdvancedFindController noteKeyWindowChange:other.window];
        // The list made in a part of a split closed since goes with the window its text is shown in now.
        TestDocument *moved = [[TestDocument alloc] initWithText:@"dog dog"];
        BOOL listedMoved = TSTestPerform(finder, TSAdvancedFindActionFindAll, moved.lower) && rowPanel.resultsView.results.items.count == 2;
        [moved.lower removeFromSuperview];
        NSWindow *alone = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 400) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:YES];
        alone.releasedWhenClosed = NO;
        [alone.contentView addSubview:moved.upper];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:alone];
        Check(listedMoved && rowPanel.resultsView.results == nil, @"the list goes when the window now showing its text closes");
        // Closing the window of the text while Find All runs stops it: no list comes afterwards.
        NSMutableString *long_ = [NSMutableString string];
        for (int i = 0; i < 60000; i++)
            [long_ appendString:@"dog abc1 xyz2 lorem ipsum\n"];
        TestDocument *closing = [[TestDocument alloc] initWithText:long_];
        finder.settings.findString = @"dog|[a-z]+[0-9]";
        [finder performAction:TSAdvancedFindActionFindAll inTextView:closing.upper];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:closing.window];
        TSTestWaitForTask(finder, 60);
        Check(rowPanel.resultsView.results == nil || rowPanel.resultsView.results.textStorage != closing.storage,
              @"Find All in a window closed meanwhile lists nothing");
        // Closing the window of the text view of a row ends the hold on it: the panel goes back to the usual target.
        [TSAdvancedFindController trackTargetTextViews]; // as the Find menu does in TeXShop
        finder.settings.findString = @"dog";
        NSWindow *beforeWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 400) styleMask:NSWindowStyleMaskTitled
                                                                backing:NSBackingStoreBuffered defer:YES];
        beforeWindow.releasedWhenClosed = NO;
        FindTargetTextView *beforeView = [[FindTargetTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
        [beforeWindow.contentView addSubview:beforeView];
        [beforeWindow makeFirstResponder:beforeView];
        [TSAdvancedFindController noteKeyWindowChange:beforeWindow];
        NSTextView *lastBeforeRow = TSAdvancedFindController.lastTargetTextView;
        TestDocument *chosenThenClosed = [[TestDocument alloc] initWithText:@"A dog"];
        BOOL shownChosen = TSTestPerform(finder, TSAdvancedFindActionFindAll, chosenThenClosed.upper) && [rowPanel.resultsView showItemAtRow:0];
        BOOL heldChosen = TSAdvancedFindController.targetTextView == chosenThenClosed.upper;
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:chosenThenClosed.window];
        Check(shownChosen && heldChosen && TSAdvancedFindController.targetTextView != chosenThenClosed.upper
              && lastBeforeRow == beforeView && TSAdvancedFindController.lastTargetTextView == lastBeforeRow,
              @"after the window of a row closes, the panel goes back to the target it had before the row");
        // The source folded away in the single window: the row opens it before giving it the focus.
        TestDocument *folded = [[TestDocument alloc] initWithText:@"dog dog"];
        FoldingWindow *single = [[FoldingWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 400) styleMask:NSWindowStyleMaskTitled
                                                                     backing:NSBackingStoreBuffered defer:YES];
        single.releasedWhenClosed = NO;
        NSView *preview = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [single.contentView addSubview:folded.upper];
        [single.contentView addSubview:preview];
        single.otherSide = preview;
        BOOL listedFolded = TSTestPerform(finder, TSAdvancedFindActionFindAll, folded.upper) && rowPanel.resultsView.results.items.count == 2;
        single.folded = YES;
        [single makeFirstResponder:preview];
        [rowPanel.resultsView showItemAtRow:1];
        Check(listedFolded && single.firstResponder == folded.upper && NSEqualRanges(folded.upper.selectedRange, NSMakeRange(4, 3)),
              @"a row opens the folded source before giving it the focus");
    }

    // About 8 MB with 200000 matches, through the controller and the panel's list: the search, the list and its
    // first screen of rows; only the rows on screen are made.
    NSMutableString *big = [NSMutableString stringWithCapacity:8200000];
    NSString *line = [@"\\item{ab} " stringByPaddingToLength:40 withString:@"lorem ipsum " startingAtIndex:0];
    for (int i = 0; i < 200000; i++)
        [big appendFormat:@"%@%d\n", line, i];
    TestDocument *document = [[TestDocument alloc] initWithText:big];
    NSUInteger beeps = 0;
    TSAdvancedFindController *controller = MakeController(&beeps);
    TSAdvancedFindPanelController *panel = [[TSAdvancedFindPanelController alloc] initWithFindController:controller];
    panel.showsResults = NO;
    controller.settings.findString = @"ab";
    start = NSDate.date;
    BOOL found = TSTestPerform(controller, TSAdvancedFindActionFindAll, document.upper);
    TSAdvancedFindResultsView *list = panel.resultsView;
    [panel.window.contentView layoutSubtreeIfNeeded];
    [list.tableView scrollRowToVisible:199999];
    [panel.window.contentView displayIfNeeded];
    NSString *lastLine = [list.tableView.dataSource tableView:list.tableView objectValueForTableColumn:list.tableView.tableColumns[0] row:199999];
    elapsed = -start.timeIntervalSinceNow;
    Check(found && list.results.items.count == 200000 && [lastLine isEqual:@"200000"],
          [NSString stringWithFormat:@"200000 matches of 8 MB listed, the last on line %@", lastLine]);
    Check(elapsed < 5, [NSString stringWithFormat:@"8 MB, 200000 matches: found and listed in %.2f s", elapsed]);
    start = NSDate.date;
    [document.upper insertText:@"new line\n" replacementRange:NSMakeRange(0, 0)];
    lastLine = [list.tableView.dataSource tableView:list.tableView objectValueForTableColumn:list.tableView.tableColumns[0] row:199999];
    elapsed = -start.timeIntervalSinceNow;
    Check([lastLine isEqual:@"200001"] && elapsed < 1, [NSString stringWithFormat:@"an edit moves 200000 matches in %.2f s", elapsed]);
    [list clear];
}

#pragma mark The controller and the panel

static void TestFindAllAction(void)
{
    NSUInteger beeps = 0;
    TSAdvancedFindController *controller = MakeController(&beeps);
    TSAdvancedFindSettings *settings = controller.settings;
    __block NSString *status = @"";
    __block BOOL isError = NO;
    controller.statusHandler = ^(NSString *message, BOOL error) { status = message; isError = error; };
    __block TSAdvancedFindResults *listed = nil;
    __block NSTextView *listedView = nil;
    controller.findAllHandler = ^(TSAdvancedFindResults *results, NSTextView *textView) { listed = results; listedView = textView; };
    TestDocument *document = [[TestDocument alloc] initWithText:@"one two\r\none"];
    settings.findString = @"zz";
    Check(TSTestPerform(controller, TSAdvancedFindActionFindAll, document.upper) && beeps == 1 && !listed,
          @"nothing found: the search starts, then a beep, a message and no list");
    settings.findString = @"one";
    Check(TSTestPerform(controller, TSAdvancedFindActionFindAll, document.upper) && beeps == 1 && listed.items.count == 2 && listedView == document.upper,
          @"Find All hands its list to the panel");
    Check([status isEqualToString:[NSString stringWithFormat:TSAdvancedFindLocalized(@"AdvancedFind.Found", @"%lu found"), 2UL]] && !isError, @"and reports the count");
    Check([TSAdvancedFindHighlights existingHighlightsForTextStorage:document.storage].ranges.count == 0, @"Find All does not highlight, as in OgreKit");
    Check([settings.recentSearches.firstObject.findString isEqualToString:@"one"] && !settings.recentSearches.firstObject.isReplacement, @"Find All notes the search in the recent searches");
    // In the selection, and the line ending of the document in a pattern over lines
    settings.options = TSRegexFindDefaultOptions | TSRegexFindRegularExpression;
    controller.lineEndingHandler = ^NSString *(NSTextView *view) { return @"\r\n"; };
    settings.findString = @"two\none";
    Check(TSTestPerform(controller, TSAdvancedFindActionFindAll, document.upper) && listed.items.count == 1
          && [listed.findString isEqualToString:@"two\none"], @"the find string is put into the document's line ending; the list shows it as typed");
    controller.lineEndingHandler = ^NSString *(NSTextView *view) { return @"\n"; };
    settings.findString = @"o";
    settings.inSelection = YES;
    document.upper.selectedRange = NSMakeRange(0, 7);
    Check(TSTestPerform(controller, TSAdvancedFindActionFindAll, document.upper) && listed.items.count == 2 && listed.scopeRanges.count == 1,
          @"with In selection, only the matches in the selection");
    settings.inSelection = NO;
    // An invalid pattern is an error, with no list
    listed = nil;
    settings.findString = @"(";
    Check(!TSTestPerform(controller, TSAdvancedFindActionFindAll, document.upper) && beeps == 2 && isError && !listed, @"an invalid pattern: an error and no list");
    // A read-only text view (the console, the log) may be listed
    document.upper.editable = NO;
    settings.findString = @"one";
    Check([controller validateAction:TSAdvancedFindActionFindAll forTextView:document.upper]
          && TSTestPerform(controller, TSAdvancedFindActionFindAll, document.upper) && listed, @"Find All works in a read-only text view");
    document.upper.selectable = NO;
    Check(![controller validateAction:TSAdvancedFindActionFindAll forTextView:document.upper], @"but not in one that cannot be selected");
}

/// Counts -orderOut: of one window (the panel's "close after finding").
static NSWindow *watchedWindow;
static NSUInteger watchedOrderOuts;
static IMP originalOrderOut;
static void CountOrderOut(NSWindow *self, SEL _cmd, id sender)
{
    if (self == watchedWindow)
        watchedOrderOuts++;
    ((void (*)(id, SEL, id))originalOrderOut)(self, _cmd, sender);
}

static NSView *FieldBox(TSAdvancedFindPanelController *panel)
{
    return panel.findBox;
}

static void TestPanelList(void)
{
    NSUInteger beeps = 0;
    TSAdvancedFindController *controller = MakeController(&beeps);
    TSAdvancedFindSettings *settings = controller.settings;
    TSAdvancedFindPanelController *panel = [[TSAdvancedFindPanelController alloc] initWithFindController:controller];
    panel.showsResults = NO;
    TSAdvancedFindResultsView *list = panel.resultsView;
    NSUInteger *beepCount = &beeps;
    list.beepHandler = ^{ (*beepCount)++; };
    TestDocument *document = [[TestDocument alloc] initWithText:@"ab\ncab\nxx ab"];
    NSTextView *view = document.upper;
    TSAdvancedFindController.testTargetTextView = view;
    NSView *content = panel.window.contentView;
    [content layoutSubtreeIfNeeded];
    NSRect panelFrame = panel.window.frame;
    CGFloat fieldHeight = NSHeight(FieldBox(panel).frame);

    // The buttons, as in CotEditor: Find All ▾ (Highlight All, Select All, Remove Highlights), Replace All,
    // Replace & Find ▾ (Replace), ‹ ›.
    NSArray<NSControl *> *buttons = panel.buttons;
    NSComboButton *findAll = buttons.count == 4 && [buttons[0] isKindOfClass:[NSComboButton class]] ? (NSComboButton *)buttons[0] : nil;
    NSArray<NSMenuItem *> *items = findAll.menu.itemArray;
    Check(findAll.action == @selector(advancedFindAll:) && items.count == 6 && items[0].action == @selector(advancedHighlight:)
          && items[1].action == @selector(advancedSelectAll:) && items[2].isSeparatorItem && items[3].action == @selector(advancedUnhighlight:)
          && items[4].isSeparatorItem && items[5].action == NSSelectorFromString(@"showTeXRootSearch:")
          && [findAll.title isEqualToString:TSAdvancedFindLocalized(@"AdvancedFind.FindAll", @"Find All")],
          [NSString stringWithFormat:@"Find All, with Highlight All, Select All, Remove Highlights and the TeX sources of the root under ▾ (%lu items)", (unsigned long)items.count]);
    Check(list.hidden, @"no list before Find All");

    settings.findString = @"zz";
    [panel advancedFindAll:nil];
    TSTestWaitForTask(controller, 60);
    Check(beeps == 1 && list.hidden && NSEqualRects(panel.window.frame, panelFrame), @"nothing found: a beep and no list");

    // Find All: the panel grows at its bottom, the list takes the new room, the fields keep theirs.
    settings.findString = @"ab";
    settings.closesWhenDone = YES;
    watchedWindow = panel.window;
    originalOrderOut = method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(orderOut:)), (IMP)CountOrderOut);
    [panel advancedFindAll:nil];
    TSTestWaitForTask(controller, 60);
    Check(watchedOrderOuts == 0, @"Find All keeps the panel open, with \"close after finding\" on: its list is in the panel");
    method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(orderOut:)), originalOrderOut);
    [content layoutSubtreeIfNeeded];
    NSRect grown = panel.window.frame;
    Check(!list.hidden && NSHeight(grown) > NSHeight(panelFrame) + 150 && fabs(NSMaxY(grown) - NSMaxY(panelFrame)) < 0.5,
          [NSString stringWithFormat:@"the panel grows downward for the list: %@ -> %@", NSStringFromRect(panelFrame), NSStringFromRect(grown)]);
    Check(fabs(NSHeight(FieldBox(panel).frame) - fieldHeight) < 1 && NSHeight(list.frame) > 150,
          [NSString stringWithFormat:@"the list, not the fields, takes the room: fields %.0f -> %.0f, list %.0f", fieldHeight, NSHeight(FieldBox(panel).frame), NSHeight(list.frame)]);
    Check(list.tableView.numberOfRows == 3 && [list.countField.stringValue containsString:@"3"] && [list.countField.stringValue containsString:@"sample.tex"],
          [NSString stringWithFormat:@"the list has the three matches and says where: %@", list.countField.stringValue]);
    NSView *buttonRow = ((NSStackView *)content).arrangedSubviews.lastObject;
    NSRect buttonFrame = [buttonRow convertRect:buttonRow.bounds toView:content];
    Check(fabs((content.isFlipped ? NSHeight(content.bounds) - NSMaxY(buttonFrame) : NSMinY(buttonFrame)) - 20) <= 1, @"the buttons stay 20 points from the bottom");
    settings.closesWhenDone = NO;
    Check([list showItemAtRow:2] && NSEqualRanges(view.selectedRange, NSMakeRange(10, 2)), @"choosing a row selects its match");
    Check(list.tableView.action == @selector(rowClicked:) && list.tableView.target == list && list.tableView.doubleAction == @selector(goToDocument:),
          @"a click and a double click on a row jump to the match");
    view.selectedRange = NSMakeRange(0, 0);
    [list.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    Check(NSEqualRanges(view.selectedRange, NSMakeRange(4, 2)), @"selecting a row with the keys jumps to its match");
    NSString *count = list.countField.stringValue;
    Edit(view, NSMakeRange(4, 1), @"");
    Check([list showItemAtRow:1] && NSEqualRanges(view.selectedRange, NSMakeRange(4, 1)) && beeps == 1, @"a stale row jumps to what is left of its match");
    Check(list.results.staleCount == 1 && ![list.countField.stringValue isEqualToString:count] && [list.countField.stringValue hasPrefix:count],
          [NSString stringWithFormat:@"the count adds that one row is stale: %@", list.countField.stringValue]);
    id staleLine = [list.tableView.dataSource tableView:list.tableView objectValueForTableColumn:list.tableView.tableColumns[0] row:1];
    Check([staleLine isKindOfClass:[NSAttributedString class]] && [[staleLine attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] isEqual:NSColor.tertiaryLabelColor],
          @"the stale row's line number is gray too");
    id freshText = [list.tableView.dataSource tableView:list.tableView objectValueForTableColumn:list.tableView.tableColumns.lastObject row:0];
    __block NSColor *listMatch = nil;
    if ([freshText isKindOfClass:[NSAttributedString class]])
        [freshText enumerateAttribute:NSBackgroundColorAttributeName inRange:NSMakeRange(0, [freshText length]) options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
            if (value) { listMatch = value; *stop = YES; }
        }];
    Check(listMatch && [listMatch isEqual:TSAdvancedFindHighlights.listColor] && listMatch.alphaComponent < 1,
          [NSString stringWithFormat:@"a row shows its match in the see-through list color, under the text in its own color (%@)", listMatch]);
    // Live Update is a setting
    Check(list.liveUpdateBox.state == NSControlStateValueOff && !list.results.updatesLive, @"Live Update is off by default");
    [list.liveUpdateBox performClick:nil];
    Check(settings.updatesResultsLive && list.results.updatesLive, @"turning Live Update on is kept in the settings and updates the list");
    RunLoopUntil(^{ return (BOOL)(list.results.staleCount == 0); });
    Check(list.results.staleCount == 0 && list.tableView.numberOfRows == 2, @"and searches again after the edit");
    [list.liveUpdateBox performClick:nil];
    Check(!settings.updatesResultsLive && !list.results.updatesLive, @"and off again");

    settings.findString = @"x";
    [panel advancedFindAll:nil];
    TSTestWaitForTask(controller, 60);
    Check(list.tableView.numberOfRows == 2 && fabs(NSHeight(panel.window.frame) - NSHeight(grown)) < 0.5, @"a new Find All replaces the list without growing again");
    // The buttons follow the target: Find All stays in a read-only text view
    view.editable = NO;
    [panel updateButtons];
    Check(buttons[0].enabled && !buttons[1].enabled, @"in a read-only target Find All stays, Replace All is gray");
    view.editable = YES;
    [panel updateButtons];

    // Each step of the window's resize animation, run here one by one: everything above the list keeps its place
    // (distance from the window's top) and size, the list takes what is left.
    CGFloat listHeight = NSHeight(list.frame), windowHeight = NSHeight(panel.window.frame);
    NSRect (^placeFromTop)(NSView *) = ^NSRect(NSView *v) {
        NSRect r = [v convertRect:v.bounds toView:nil];
        return NSMakeRect(NSMinX(r), NSHeight(panel.window.contentView.bounds) - NSMaxY(r), NSWidth(r), NSHeight(r));
    };
    NSRect fieldPlace = placeFromTop(FieldBox(panel)), replacePlace = placeFromTop(panel.replaceBox);
    TSAdvancedFindResults *kept = list.results;
    NSTextView *keptView = list.textView;
    [list clear]; // as the close button does first
    CGFloat closed = [panel prepareResultsTransition:NO];
    Check(fabs(closed - (windowHeight - listHeight)) < 1 && !list.hidden && fabs(NSHeight(list.frame) - listHeight) < 1, @"closing starts with the list as it is");
    BOOL steady = YES;
    for (int step = 1; step <= 8; step++) {
        [panel setWindowHeight:windowHeight - listHeight * step / 8 animate:NO];
        BOOL same = NSEqualRects(placeFromTop(FieldBox(panel)), fieldPlace) && NSEqualRects(placeFromTop(panel.replaceBox), replacePlace)
            && fabs(NSHeight(list.frame) - listHeight * (8 - step) / 8) < 1 && (step == 8 || !list.hidden);
        if (!same)
            printf("  step %d of closing: field %s (was %s), list %.0f\n", step, NSStringFromRect(placeFromTop(FieldBox(panel))).UTF8String,
                   NSStringFromRect(fieldPlace).UTF8String, NSHeight(list.frame));
        steady = steady && same;
    }
    [panel endResultsTransition:NO];
    Check(steady, @"at every step of closing, the fields keep their place and size and the list takes the rest");
    Check(list.hidden && NSEqualRects(panel.window.frame, panelFrame) && NSEqualRects(placeFromTop(FieldBox(panel)), fieldPlace), @"closed step by step: the panel as before");
    CGFloat opened = [panel prepareResultsTransition:YES];
    steady = !list.hidden && NSHeight(list.frame) < 1;
    for (int step = 1; step <= 8; step++) {
        [panel setWindowHeight:NSHeight(panelFrame) + (opened - NSHeight(panelFrame)) * step / 8 animate:NO];
        steady = steady && NSEqualRects(placeFromTop(FieldBox(panel)), fieldPlace) && NSEqualRects(placeFromTop(panel.replaceBox), replacePlace);
    }
    [panel endResultsTransition:YES];
    Check(steady, @"at every step of opening, the fields keep their place and size");
    if (kept && keptView)
        [list setResults:kept textView:keptView];
    Check(fabs(NSHeight(panel.window.frame) - NSHeight(grown)) < 1, [NSString stringWithFormat:@"opened again to the same height: %@ vs %@", NSStringFromRect(panel.window.frame), NSStringFromRect(grown)]);

    // Closing the list gives the room back; the next list opens at the height it had.
    [list.closeButton performClick:nil];
    [content layoutSubtreeIfNeeded];
    Check(list.hidden && !list.results && NSEqualRects(panel.window.frame, panelFrame) && fabs(NSHeight(FieldBox(panel).frame) - fieldHeight) < 1,
          [NSString stringWithFormat:@"closing the list restores the panel: %@", NSStringFromRect(panel.window.frame)]);
    Check(panel.window.contentMinSize.height == 250, @"and its smallest size");

    // Quitting with the list open closes it at once, so the panel's saved size is that without the list.
    settings.findString = @"ab";
    [panel advancedFindAll:nil];
    TSTestWaitForTask(controller, 60);
    [panel applicationWillTerminate:[NSNotification notificationWithName:NSApplicationWillTerminateNotification object:nil]];
    Check(list.hidden && NSEqualRects(panel.window.frame, panelFrame), @"quitting with the list open closes it first");

    // Closing another window leaves the list; closing the document's window closes it.
    [panel advancedFindAll:nil];
    TSTestWaitForTask(controller, 60);
    TestDocument *other = [[TestDocument alloc] initWithText:@"ab"];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:other.window];
    Check(!list.hidden && list.results, @"closing another window leaves the list");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:document.window];
    Check(list.hidden && !list.results && list.tableView.numberOfRows == 0 && NSEqualRects(panel.window.frame, panelFrame), @"the list goes with its document");
    // A list whose text view is gone beeps instead of jumping.
    [panel advancedFindAll:nil];
    TSTestWaitForTask(controller, 60);
    @autoreleasepool {
        TestDocument *gone = [[TestDocument alloc] initWithText:@"ab ab"];
        TSAdvancedFindController.testTargetTextView = gone.upper;
        [panel advancedFindAll:nil];
    TSTestWaitForTask(controller, 60);
        [gone.upper removeFromSuperview];
        [gone.storage removeLayoutManager:gone.upper.layoutManager];
        gone = nil;
    }
    NSUInteger beepsBefore = beeps;
    Check(![list showItemAtRow:0] && beeps == beepsBefore + (list.textView ? 1 : 0), @"a row whose text view is gone does not jump");
    TSAdvancedFindController.testTargetTextView = nil;
    [list.closeButton performClick:nil];
    Check(!panel.window.isVisible && !document.window.isVisible, @"no window is shown");
}

#pragma mark Layout and images

/// Windows that are never shown do not draw buttons; each button's own cell is drawn at its measured frame
/// (the method of the plan audit's render-probe.m, as in Tests/AdvancedFindPanel.m).
static BOOL WritePNG(NSView *view, NSAppearance *appearance, NSString *path)
{
    __block BOOL written = NO;
    [appearance performAsCurrentDrawingAppearance:^{
        [view layoutSubtreeIfNeeded];
        [view displayIfNeeded];
        NSBitmapImageRep *raw = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        if (!raw)
            return;
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:raw];
        NSImage *image = [[NSImage alloc] initWithSize:view.bounds.size];
        [image lockFocus];
        [NSColor.windowBackgroundColor setFill];
        NSRectFill(view.bounds);
        NSImage *cached = [[NSImage alloc] initWithSize:view.bounds.size];
        [cached addRepresentation:raw];
        [cached drawInRect:view.bounds fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        NSMutableArray<NSView *> *pending = [view.subviews mutableCopy];
        while (pending.count) {
            NSView *v = pending.lastObject;
            [pending removeLastObject];
            [pending addObjectsFromArray:v.subviews];
            if (!([v isKindOfClass:[NSButton class]] || [v isKindOfClass:[NSSegmentedControl class]]) || v.isHiddenOrHasHiddenAncestor)
                continue;
            NSRect frame = [v convertRect:v.bounds toView:view];
            [NSGraphicsContext saveGraphicsState];
            NSAffineTransform *transform = [NSAffineTransform transform];
            [transform translateXBy:frame.origin.x yBy:view.isFlipped ? NSHeight(view.bounds) - NSMaxY(frame) : frame.origin.y];
            if (v.isFlipped) {
                [transform translateXBy:0 yBy:frame.size.height];
                [transform scaleXBy:1 yBy:-1];
            }
            [transform concat];
            [[(NSControl *)v cell] drawWithFrame:v.bounds inView:v];
            [NSGraphicsContext restoreGraphicsState];
        }
        [image unlockFocus];
        NSBitmapImageRep *painted = [[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
        written = [[painted representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    }];
    return written;
}

/// A label shows all of its text: one line wide enough, or lines that wrap within its height.
static int CheckLabelFits(NSTextField *label, NSString *name)
{
    NSString *text = label.stringValue;
    if (text.length == 0)
        return 0;
    NSSize frame = label.frame.size;
    NSCell *cell = label.cell;
    BOOL wraps = !cell.usesSingleLineMode && (cell.lineBreakMode == NSLineBreakByWordWrapping || cell.lineBreakMode == NSLineBreakByCharWrapping);
    BOOL cut = wraps ? [cell cellSizeForBounds:NSMakeRect(0, 0, frame.width, CGFLOAT_MAX)].height > frame.height + 0.5
                     : cell.cellSize.width > frame.width + 0.5;
    if (cut)
        printf("FAIL %s: label cut: %s (%.0f wide, needs %.0f)\n", name.UTF8String, text.UTF8String, frame.width, cell.cellSize.width);
    return cut ? 1 : 0;
}

/// Every control inside the view, with a title that fits; the table's column titles fit their columns.
static int CheckLayout(NSView *root, NSString *name)
{
    int count = 0;
    NSMutableArray<NSView *> *pending = [root.subviews mutableCopy];
    while (pending.count) {
        NSView *v = pending.lastObject;
        [pending removeLastObject];
        if (![v isKindOfClass:[NSScrollView class]])
            [pending addObjectsFromArray:v.subviews];
        if (!([v isKindOfClass:[NSControl class]] || [v isKindOfClass:[NSScrollView class]]) || v.isHiddenOrHasHiddenAncestor)
            continue;
        NSRect frame = [v convertRect:v.bounds toView:root];
        NSString *title = [v isKindOfClass:[NSButton class]] ? [(NSButton *)v title]
                        : [v isKindOfClass:[NSTextField class]] ? [NSString stringWithFormat:@"%@ “%@”", NSStringFromClass(v.class), ((NSTextField *)v).stringValue]
                        : NSStringFromClass(v.class);
        if (!NSContainsRect(NSInsetRect(root.bounds, -0.5, -0.5), frame)) {
            printf("FAIL %s: outside: %s\n", name.UTF8String, title.UTF8String);
            count++;
        }
        if ([v isKindOfClass:[NSButton class]] && title.length > 0 && v.frame.size.width + 0.5 < v.fittingSize.width) {
            printf("FAIL %s: title cut: %s\n", name.UTF8String, title.UTF8String);
            count++;
        }
        if ([v isKindOfClass:[NSComboButton class]] && v.frame.size.width + 0.5 < v.fittingSize.width) {
            printf("FAIL %s: title cut: %s\n", name.UTF8String, [(NSComboButton *)v title].UTF8String);
            count++;
        }
        if ([v isKindOfClass:[NSTextField class]] && !((NSTextField *)v).isEditable)
            count += CheckLabelFits((NSTextField *)v, name);
        if ([v isKindOfClass:[NSScrollView class]] && [((NSScrollView *)v).documentView isKindOfClass:[NSTableView class]])
            for (NSTableColumn *column in ((NSTableView *)((NSScrollView *)v).documentView).tableColumns)
                if (column.headerCell.cellSize.width > column.width + 0.5) {
                    printf("FAIL %s: column title cut: %s (%.0f wide, needs %.0f)\n", name.UTF8String, column.title.UTF8String, column.width, column.headerCell.cellSize.width);
                    count++;
                }
    }
    return count;
}

/// The panel with its list in the current language: everything fits at the normal and the smallest size, with the
/// longest count line; images on request (light and dark).
static void TestListLayout(NSString *_Nullable imageDirectory)
{
    NSUInteger beeps = 0;
    TSAdvancedFindController *controller = MakeController(&beeps);
    TSAdvancedFindSettings *settings = controller.settings;
    TSAdvancedFindPanelController *panel = [[TSAdvancedFindPanelController alloc] initWithFindController:controller];
    panel.showsResults = NO;
    NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
    // A short LaTeX document with Japanese text.
    TestDocument *document = [[TestDocument alloc] initWithText:@"\\documentclass{jlreq}\n\\usepackage{amsmath}\n\\begin{document}\n\\section{はじめに}\n"
                              "関数 $f(x) = x^2 + 2x + 1$ を考える。①②③ と \\ajMaru{4} は同じ丸数字。\n値は 3.14、2.718、1.414 など。全角の　空白と半角の 空白。\n"
                              "\\begin{align}\n  a_1 &= b_1 + c_1 \\\\\n  a_2 &= b_2 + c_2\n\\end{align}\n"
                              "{\\bf 太字} と \\textbf{太字}、{\\it 斜体} と \\textit{斜体}。\n日付：2026-11-13、2026/11/13。メール：someone@example.com\n\\end{document}\n"];
    settings.options = TSRegexFindDefaultOptions | TSRegexFindRegularExpression;
    settings.findString = @"\\\\(begin|end)\\{(\\w+)\\}|\\\\text(bf|it)";
    settings.replaceString = @"\\\\text$1{$2}$3\\n";
    [panel reloadFromSettings];
    Check(TSTestPerform(controller, TSAdvancedFindActionFindAll, document.upper) && panel.resultsView.results.items.count == 6, @"six matches for the images");
    // One match made stale by an edit
    NSRange align = [document.storage.string rangeOfString:@"\\end{align}"];
    [document.storage replaceCharactersInRange:NSMakeRange(align.location + 6, 0) withString:@"ed"];
    NSView *content = panel.window.contentView;
    [content layoutSubtreeIfNeeded];
    TSAdvancedFindResultsView *list = panel.resultsView;
    failures += CheckLayout(content, [NSString stringWithFormat:@"%@ panel with its list", language]);

    // The longest count line, in the smallest panel
    NSRect old = panel.window.frame;
    [panel.window setContentSize:panel.window.contentMinSize];
    [content layoutSubtreeIfNeeded];
    NSString *countLine = [NSString stringWithFormat:TSAdvancedFindLocalized(@"AdvancedFind.Results.CountStale", @"%2$lu found in “%1$@” (%3$lu changed since)"),
                           @"sample.tex", 123456UL, 123456UL];
    list.countField.stringValue = countLine;
    [content layoutSubtreeIfNeeded];
    failures += CheckLayout(content, [NSString stringWithFormat:@"%@ smallest panel with its list", language]);
    NSScrollView *scroll = list.tableView.enclosingScrollView;
    NSRect scrollFrame = [scroll convertRect:scroll.bounds toView:list];
    Check(NSContainsRect(NSInsetRect(list.bounds, -0.5, -0.5), scrollFrame) && NSHeight(scrollFrame) >= 99,
          [NSString stringWithFormat:@"%@: in the smallest panel the list's table is whole, not cut off under the buttons (%@ in %@)", language,
           NSStringFromRect(scrollFrame), NSStringFromRect(list.bounds)]);
    Check(list.countField.frame.size.height > 20 || [list.countField.cell cellSizeForBounds:NSMakeRect(0, 0, CGFLOAT_MAX, CGFLOAT_MAX)].width <= NSWidth(list.countField.frame),
          [NSString stringWithFormat:@"%@: a long count line wraps", language]);
    [panel.window setFrame:old display:NO];
    if (list.results.changeHandler)
        list.results.changeHandler(list.results); // the list's own count line again
    [content layoutSubtreeIfNeeded];
    Check([list.countField.stringValue containsString:@"sample.tex"], @"the count line is back");
    failures += CheckLayout(content, [NSString stringWithFormat:@"%@ panel with its list, after the smallest size", language]);
    NSRect countFrame = [list.countField convertRect:list.countField.bounds toView:list];
    NSRect liveFrame = [list.liveUpdateBox convertRect:list.liveUpdateBox.bounds toView:list];
    Check(NSMaxX(liveFrame) > NSWidth(list.bounds) - 21 && NSMinX(liveFrame) - NSMaxX(countFrame) < 13 && NSWidth(countFrame) > 250,
          [NSString stringWithFormat:@"%@: the count takes the room up to Live Update (%@, Live Update %@)", language,
           NSStringFromRect(countFrame), NSStringFromRect(liveFrame)]);

    if (!imageDirectory)
        return;
    [NSFileManager.defaultManager createDirectoryAtPath:imageDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
        NSAppearance *appearance = [NSAppearance appearanceNamed:name];
        NSString *tag = [name isEqualToString:NSAppearanceNameAqua] ? @"light" : @"dark";
        panel.window.appearance = appearance;
        [list.tableView reloadData];
        NSString *base = [imageDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@", language, tag]];
        Check(WritePNG(content, appearance, [base stringByAppendingString:@"-find-all.png"]), @"image written");
    }
}

#pragma mark Main

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        // After NSApplication, which installs a handler of its own.
        NSSetUncaughtExceptionHandler(FailOnException);
        NSString *mode = argc > 1 ? @(argv[1]) : @"all";
        NSString *images = argc > 2 && argv[2][0] != '-' ? @(argv[2]) : nil; // not the -AppleLanguages that follows
        if ([mode isEqualToString:@"all"] || [mode isEqualToString:@"behavior"]) {
            TestLinesAndText();
            TestEditCases();
            TestEdits();
            TestTypingInDocument();
            TestFindAllAction();
            TestHighlightGroups();
            TestMatchText();
            TestMatchMarkers();
            TestHighlightRedisplay();
            TestOverlappingHighlights();
            TestPanelList();
        }
        if ([mode isEqualToString:@"all"] || [mode isEqualToString:@"large"]) {
            TestLargeDocument();
            TestHighlightScale();
        }
        if ([mode isEqualToString:@"all"] || [mode isEqualToString:@"layout"])
            TestListLayout(images);
        if (failures)
            return 1;
        printf("PASS %s (%s)\n", mode.UTF8String, (NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en").UTF8String);
    }
    return 0;
}
