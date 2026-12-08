// Character Info (TSGlyphPopoverController), as the application builds it, in
// each language given:
//   * one character: the name, and the table of code point, block, category and
//     version, from ICU, for letters, kana, CJK ideographs, emoji, variation
//     sequences, surrogate pairs, combining sequences, control characters,
//     private use, unassigned and deprecated code points; each code point of a
//     character made of several, with its block and category when opened;
//   * several characters: their number, words and lines and their code points;
//   * the colors: every text is in a system label color, readable in light and
//     dark appearance (contrast against the popover background);
//   * the whole text of every label shows (LayoutChecks.inc), also with long
//     names, long translations, opened code points and the block name of Unicode;
//   * the popover takes the size of what it shows.
// Nothing is shown on screen; AppKit defaults stay in memory.
// Usage: GlyphPopover [--images DIR] [--mutation NAME] <language>|<Localizable.strings> ...
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSGlyphPopoverController.h"
#import "TSStatusBarCounting.h"
#import "TSUnicodeBlockNames.h"
#import <unicode/uchar.h>
#include "LayoutChecks.inc"

// The view of the glyph, made here with boxes of other sizes.
@interface NSView (TSGlyphBoxTest)
- (instancetype)initWithCharacter:(NSString *)character pointSize:(CGFloat)pointSize minimumBox:(CGFloat)minimum maximumBox:(CGFloat)maximum;
@end

@interface TSGlyphPopoverController (Test)
- (void)toggleCodePoint:(NSButton *)sender;
- (void)toggleBlockName:(NSClickGestureRecognizer *)sender;
@end

// The code points of a text as U+XXXX, to tell apart what looks alike in a message.
static NSArray<NSString *> *TSCodePointList(NSString *text) {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *part, NSRange r, NSRange e, BOOL *stop) {
        for (NSUInteger k = 0; k < part.length; k++) {
            UTF32Char c = [part characterAtIndex:k];
            if (CFStringIsSurrogateHighCharacter((UniChar)c) && k + 1 < part.length) c = CFStringGetLongCharacterForSurrogatePair((UniChar)c, [part characterAtIndex:++k]);
            [list addObject:[NSString stringWithFormat:@"U+%04X", (unsigned)c]];
        }
    }];
    return list;
}

static int failures;
static void Fail(NSString *line) { printf("FAIL %s\n", line.UTF8String); failures++; }

static NSView *Find(NSView *view, NSString *identifier) {
    if ([view.identifier isEqualToString:identifier]) return view;
    for (NSView *subview in view.subviews) { NSView *found = Find(subview, identifier); if (found) return found; }
    return nil;
}
static NSString *Text(NSView *root, NSString *identifier) {
    NSView *view = Find(root, identifier);
    if ([view isKindOfClass:NSTextField.class]) return ((NSTextField *)view).stringValue;
    if ([view isKindOfClass:NSTextView.class]) return ((NSTextView *)view).string;
    return nil;
}
static void Expect(NSView *root, NSString *where, NSString *identifier, NSString *expected) {
    NSString *text = Text(root, identifier);
    if (!(expected ? [text isEqualToString:expected] : text == nil))
        Fail([NSString stringWithFormat:@"%@ %@ is \"%@\", not \"%@\"", where, identifier, text ?: @"(none)", expected ?: @"(none)"]);
}

// The fields whose text can be selected and copied, and those that cannot (headings; a block name that switches on a click).
static void ExpectSelectable(NSView *root, NSString *where, NSString *identifier, BOOL selectable) {
    NSTextField *field = (NSTextField *)Find(root, identifier);
    if (!field) return;
    if (![field isKindOfClass:NSTextField.class] || field.isSelectable != selectable)
        Fail([NSString stringWithFormat:@"%@ %@ is %@selectable", where, identifier, field.isSelectable ? @"" : @"not "]);
}

// A selectable field really gives its whole text to the field editor, as a click and Command-A would, in a window that
// is never shown.
static void ExpectCopies(NSView *root, NSString *where, NSString *identifier) {
    NSTextField *field = (NSTextField *)Find(root, identifier);
    if (!field) return;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 600) styleMask:NSWindowStyleMaskBorderless
                                                      backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    NSView *superview = root.superview;
    window.contentView = root;
    [field selectText:nil];
    NSText *editor = [window fieldEditor:NO forObject:field];
    NSString *selected = (editor && window.firstResponder == editor) ? [editor.string substringWithRange:editor.selectedRange] : nil;
    if (![selected isEqualToString:field.stringValue])
        Fail([NSString stringWithFormat:@"%@ %@ cannot be selected and copied (selected \"%@\")", where, identifier, selected ?: @"(nothing)"]);
    [window makeFirstResponder:nil];
    window.contentView = nil;
    if (superview) [superview addSubview:root];
}

// The relative luminance and contrast ratio of WCAG 2.
static CGFloat Luminance(NSColor *color) {
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    CGFloat c[3] = {rgb.redComponent, rgb.greenComponent, rgb.blueComponent};
    for (int i = 0; i < 3; i++) c[i] = c[i] <= 0.04045 ? c[i] / 12.92 : pow((c[i] + 0.055) / 1.055, 2.4);
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}
static NSColor *Over(NSColor *top, NSColor *bottom) {
    NSColor *t = [top colorUsingColorSpace:NSColorSpace.sRGBColorSpace], *b = [bottom colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    CGFloat a = t.alphaComponent;
    return [NSColor colorWithSRGBRed:t.redComponent * a + b.redComponent * (1 - a) green:t.greenComponent * a + b.greenComponent * (1 - a)
                                blue:t.blueComponent * a + b.blueComponent * (1 - a) alpha:1];
}
static CGFloat Contrast(NSColor *a, NSColor *b) {
    CGFloat la = Luminance(a), lb = Luminance(b);
    return (MAX(la, lb) + 0.05) / (MIN(la, lb) + 0.05);
}

// The background drawn behind the popover in the images and used for contrast:
// a light or dark popover over an editor, as close as drawing offscreen allows
// (the Liquid Glass material needs a window on screen).
static NSColor *PopoverBackground(BOOL dark) {
    return dark ? [NSColor colorWithSRGBRed:0.16 green:0.16 blue:0.17 alpha:1] : [NSColor colorWithSRGBRed:0.965 green:0.965 blue:0.97 alpha:1];
}

static void CollectFields(NSView *view, NSMutableArray<NSView *> *out) {
    if (view.isHidden) return;
    if ([view isKindOfClass:NSTextField.class] || [view isKindOfClass:NSTextView.class]) [out addObject:view];
    for (NSView *subview in view.subviews) CollectFields(subview, out);
}

static void CheckColors(NSView *root, NSString *where) {
    NSMutableArray<NSView *> *fields = [NSMutableArray array];
    CollectFields(root, fields);
    for (NSView *field in fields) {
        NSColor *color = [field isKindOfClass:NSTextField.class] ? ((NSTextField *)field).textColor
                                                                  : [((NSTextView *)field).textStorage attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
        if (color != NSColor.labelColor && color != NSColor.secondaryLabelColor) {
            Fail([NSString stringWithFormat:@"%@ %@ is drawn in %@, not a label color", where, field.identifier, color]);
            continue;
        }
        for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            __block NSColor *resolved;
            [[NSAppearance appearanceNamed:name] performAsCurrentDrawingAppearance:^{ resolved = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; }];
            NSColor *background = PopoverBackground(name == NSAppearanceNameDarkAqua);
            CGFloat contrast = Contrast(Over(resolved, background), background);
            // The secondary color is that of the headings: lighter than the values but far from the disabled
            // text the details used to have (about 2).
            CGFloat needed = color == NSColor.labelColor ? 7 : 3.5;
            if (contrast < needed)
                Fail([NSString stringWithFormat:@"%@ %@ has contrast %.1f in %@, needs %.1f", where, field.identifier, contrast, name, needed]);
        }
    }
}

static void SavePopoverImage(NSView *view, NSString *name, BOOL dark) {
    if (!imagesDirectory) return;
    CGFloat margin = 28, arrow = 9;
    NSSize size = NSMakeSize(NSWidth(view.bounds) + 2 * margin, NSHeight(view.bounds) + 2 * margin + arrow);
    NSBitmapImageRep *content = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:content];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)size.width * 2 pixelsHigh:(NSInteger)size.height * 2
                                                                 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = size;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    // The editor behind: its background and a few lines of source.
    [(dark ? [NSColor colorWithSRGBRed:0.12 green:0.12 blue:0.13 alpha:1] : NSColor.whiteColor) setFill];
    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    [[NSColor colorWithWhite:dark ? 1 : 0 alpha:0.12] setFill];
    for (CGFloat y = size.height - 12; y > 0; y -= 17)
        NSRectFillUsingOperation(NSMakeRect(10, y - 6, fmod(y * 7.3, size.width - 40) + 30, 6), NSCompositingOperationSourceOver);
    // The popover: shadow, body with its arrow at the top, hairline border.
    NSRect body = NSMakeRect(margin, margin, NSWidth(view.bounds), NSHeight(view.bounds));
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:body xRadius:12 yRadius:12];
    NSBezierPath *tip = [NSBezierPath bezierPath];
    [tip moveToPoint:NSMakePoint(NSMidX(body) - arrow, NSMaxY(body) - 1)];
    [tip lineToPoint:NSMakePoint(NSMidX(body), NSMaxY(body) + arrow)];
    [tip lineToPoint:NSMakePoint(NSMidX(body) + arrow, NSMaxY(body) - 1)];
    [tip closePath];
    [shape appendBezierPath:tip];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:dark ? 0.6 : 0.25];
    shadow.shadowBlurRadius = 14; shadow.shadowOffset = NSMakeSize(0, -4);
    [NSGraphicsContext saveGraphicsState];
    [shadow set];
    [[PopoverBackground(dark) colorWithAlphaComponent:0.94] setFill];
    [shape fill];
    [NSGraphicsContext restoreGraphicsState];
    [[NSColor colorWithWhite:dark ? 1 : 0 alpha:0.12] setStroke];
    shape.lineWidth = 1;
    [shape stroke];
    [content drawInRect:body fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    [NSGraphicsContext restoreGraphicsState];
    NSString *file = [[name stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByAppendingPathExtension:@"png"];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[imagesDirectory stringByAppendingPathComponent:file] atomically:YES];
}

// The view as it is shown, in an appearance; laid out again in it, as fonts and colors resolve there.
static NSView *Shown(TSGlyphPopoverController *controller, BOOL dark) {
    NSView *view = controller.view;
    view.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    [view layoutSubtreeIfNeeded];
    return view;
}

static void CheckSize(TSGlyphPopoverController *controller, NSString *where) {
    NSView *view = controller.view;
    NSSize fitting = view.fittingSize;
    if (fabs(NSWidth(view.frame) - ceil(fitting.width)) > 0.5 || fabs(NSHeight(view.frame) - ceil(fitting.height)) > 0.5
        || !NSEqualSizes(controller.preferredContentSize, view.frame.size))
        Fail([NSString stringWithFormat:@"%@ the popover is %@ (preferred %@), not its contents' %@", where,
              NSStringFromSize(view.frame.size), NSStringFromSize(controller.preferredContentSize), NSStringFromSize(fitting)]);
    // Every view lies inside the popover, with the inset around the contents (15 points).
    NSView *content = view.subviews.firstObject;
    if (NSMinX(content.frame) < 14.5 || NSMinY(content.frame) < 14.5 || NSMaxX(content.frame) > NSWidth(view.bounds) - 14.5 || NSMaxY(content.frame) > NSHeight(view.bounds) - 14.5)
        Fail([NSString stringWithFormat:@"%@ the contents %@ are not inset in %@", where, NSStringFromRect(content.frame), NSStringFromRect(view.bounds)]);
}

// Every glyph keeps a margin free of ink on all sides: nothing of it is cut off by its box (spaces, stacked
// combining marks, tall and wide glyphs).
static void CollectGlyphs(NSView *view, NSMutableArray<NSView *> *out) {
    if ([view.identifier isEqualToString:@"glyph"] || [view.identifier hasSuffix:@".glyph"]) [out addObject:view];
    for (NSView *subview in view.subviews) CollectGlyphs(subview, out);
}
static void CheckGlyphMargins(NSView *root, NSString *where) {
    NSMutableArray<NSView *> *glyphs = [NSMutableArray array];
    CollectGlyphs(root, glyphs);
    for (NSView *glyph in glyphs) {
        // At 1 and 2 pixels a point, as on a screen of each kind.
        for (NSInteger scale = 1; scale <= 2; scale++) {
            NSSize size = glyph.bounds.size;
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)ceil(size.width * scale)
                pixelsHigh:(NSInteger)ceil(size.height * scale) bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            rep.size = size;
            [glyph cacheDisplayInRect:glyph.bounds toBitmapImageRep:rep];
            NSInteger w = rep.pixelsWide, h = rep.pixelsHigh, ring = scale;
            NSUInteger inked = 0, inside = 0;
            NSInteger left = w, right = -1, top = h, bottom = -1;
            for (NSInteger y = 0; y < h; y++) for (NSInteger x = 0; x < w; x++) {
                NSUInteger pixel[4] = {0};
                [rep getPixel:pixel atX:x y:y];
                if (pixel[3] <= 40) continue;
                if (x < ring || y < ring || x >= w - ring || y >= h - ring) inked++;
                else inside++;
                left = MIN(left, x); right = MAX(right, x); top = MIN(top, y); bottom = MAX(bottom, y);
            }
            NSString *at = [NSString stringWithFormat:@"%@ %@ at %ldx", where, glyph.identifier, (long)scale];
            if (inked) Fail([NSString stringWithFormat:@"%@ draws %lu pixels on the edge of its box %@: it is cut off", at, (unsigned long)inked, NSStringFromSize(size)]);
            // Every glyph shows something: what has no ink of its own is drawn as a dotted square, and what would
            // be too small to read is drawn shorter. The ink is no line of a pixel or two either way.
            if (inside < 20 * (NSUInteger)scale || right - left + 1 < 3 * scale || bottom - top + 1 < 3 * scale)
                Fail([NSString stringWithFormat:@"%@ draws %lu pixels in %ld x %ld: \"%@\" is not seen", at, (unsigned long)inside,
                      (long)MAX(0, right - left + 1), (long)MAX(0, bottom - top + 1), [[glyph valueForKey:@"glyph"] string]]);
        }
    }
}

static void CheckEverything(TSGlyphPopoverController *controller, NSString *where, NSString *imageName) {
    for (int dark = 0; dark < 2; dark++) {
        NSView *view = Shown(controller, dark);
        NSString *in = [where stringByAppendingString:dark ? @" (dark)" : @""];
        CheckRoot(view, in);
        CheckSize(controller, in);
        CheckGlyphMargins(view, in);
        if (imageName) SavePopoverImage(view, [imageName stringByAppendingString:dark ? @"-dark" : @"-light"], dark);
    }
    CheckColors(controller.view, where);
}

// The table starts below the name, at its leading edge: its widest heading there.
static void CheckTableEdge(NSView *view, NSString *where) {
    CGFloat headings = CGFLOAT_MAX;
    for (NSString *key in @[@"codePoint", @"block", @"category", @"version"]) {
        NSView *label = Find(view, [key stringByAppendingString:@".label"]);
        if (label) headings = MIN(headings, NSMinX([view convertRect:label.bounds fromView:label]));
    }
    NSView *name = Find(view, @"name");
    CGFloat nameX = NSMinX([view convertRect:name.bounds fromView:name]);
    if (fabs(headings - nameX) > 1)
        Fail([NSString stringWithFormat:@"%@ the table starts at %.1f, the name at %.1f", where, headings, nameX]);
}

// The height of the list of the code points of one character, as tall as its rows, whether it scrolls or not.
static CGFloat ListHeight(NSView *view) {
    return NSHeight(Find(view, @"scalars").frame);
}

// The list of code points keeps to 260 points and scrolls beyond them; its last row can be scrolled to.
static void CheckListScrolls(NSView *view, NSString *where) {
    NSScrollView *scroll = (NSScrollView *)Find(view, @"scalarsScroll");
    if (!scroll) return;
    CGFloat list = ListHeight(view);
    if (NSHeight(scroll.frame) > 260.5 || (list > 260.5) != scroll.hasVerticalScroller || NSHeight(scroll.frame) + 0.5 < MIN(list, 260))
        Fail([NSString stringWithFormat:@"%@ the list of code points is %.0f high in %.0f, %@scrolling", where, list, NSHeight(scroll.frame), scroll.hasVerticalScroller ? @"" : @"not "]);
    NSView *document = scroll.documentView;
    [document scrollPoint:NSMakePoint(0, NSHeight(document.bounds))];
    NSStackView *rows = (NSStackView *)Find(view, @"scalars");
    NSView *last = rows.arrangedSubviews.lastObject;
    NSRect lastRect = [scroll.contentView convertRect:last.bounds fromView:last];
    if (!NSContainsRect(NSInsetRect(scroll.contentView.bounds, 0, -0.5), lastRect))
        Fail([NSString stringWithFormat:@"%@ the last code point %@ cannot be scrolled to in %@", where, NSStringFromRect(lastRect), NSStringFromRect(scroll.contentView.bounds)]);
    [document scrollPoint:NSZeroPoint];
}

typedef struct { NSString *name, *text; } Case;

// --dump-blocks TABLE LANGUAGE: the name Character Info shows for every block of ICU, read from TABLE (the
// Character Viewer's table, a copy of it, or a missing or broken file) in LANGUAGE, as JSON {English name: shown}.
static int DumpBlocks(NSString *table, NSString *language) {
    TSUseUnicodeBlockTable(table, language);
    NSMutableDictionary<NSString *, NSString *> *shown = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *seen = [NSMutableSet set];
    for (UChar32 c = 0; c <= 0x10FFFF; c++) {
        UBlockCode block = ublock_getCode(c);
        if (block == UBLOCK_NO_BLOCK || [seen containsObject:@(block)]) continue;
        [seen addObject:@(block)];
        NSString *name = TSUnicodeBlockName((UInt32)c);
        shown[name] = TSLocalizedUnicodeBlockName(name);
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:shown options:NSJSONWritingSortedKeys error:NULL];
    fwrite(json.bytes, 1, json.length, stdout);
    return 0;
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    if (argc == 4 && !strcmp(argv[1], "--dump-blocks")) return DumpBlocks(@(argv[2]), @(argv[3]));
    if (argc == 3 && !strcmp(argv[1], "--read-once")) {
        // A copy of the table, removed after the first name: the second name still comes from it.
        TSUseUnicodeBlockTable(@(argv[2]), @"ja");
        NSString *first = TSLocalizedUnicodeBlockName(@"Basic Latin");
        [NSFileManager.defaultManager removeItemAtPath:@(argv[2]) error:NULL];
        NSString *second = TSLocalizedUnicodeBlockName(@"Hiragana");
        printf("%s\n", [first isEqual:@"Basic Latin"] || [second isEqual:@"Hiragana"] ? "read again or not at all" : "read once");
        return 0;
    }
    TSInstallAppKitIsolation();
    InstallLocalizedStrings();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSMutableArray<NSString *> *entries = [NSMutableArray array];
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--images") && i + 1 < argc) { imagesDirectory = @(argv[++i]); continue; }
        [entries addObject:@(argv[i])];
    }
    NSString *variation = @"葛\U000E0100";
    NSString *longName = @"ﯹ";
    for (NSString *entry in entries) {
        NSArray<NSString *> *parts = [entry componentsSeparatedByString:@"|"];
        NSString *language = parts[0];
        UseLocalizedStrings(parts[1]);
        // The block names of the Character Viewer of this Mac, in the language; the runner gives the names it expects.
        TSUseUnicodeBlockTable(nil, language);
        NSDictionary<NSString *, NSString *> *expectedBlocks = parts.count > 2 ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:parts[2]] options:0 error:NULL] : @{};
        BOOL english = [language isEqual:@"en"], japanese = [language isEqual:@"ja"];
        BOOL images = imagesDirectory && (english || japanese);

        // One code point: the name and the whole table.
        struct { NSString *name, *text, *title, *codePoint, *block, *category, *version; } singles[] = {
            {@"latin", @"a", @"LATIN SMALL LETTER A", @"U+0061", @"Basic Latin", @"Lowercase Letter (Ll)", @"Unicode 1.1"},
            {@"kana", @"\u3046", @"HIRAGANA LETTER U", @"U+3046", @"Hiragana", @"Other Letter (Lo)", @"Unicode 1.1"},
            {@"kanji", @"蛙", @"CJK UNIFIED IDEOGRAPH-86D9", @"U+86D9", @"CJK Unified Ideographs", @"Other Letter (Lo)", @"Unicode 1.1"},
            {@"emoji", @"\U0001F427", @"PENGUIN", @"U+1F427 (U+D83D U+DC27)", @"Miscellaneous Symbols and Pictographs", @"Other Symbol (So)", @"Unicode 6.0"},
            {@"surrogate", @"\U00020BB7", @"CJK UNIFIED IDEOGRAPH-20BB7", @"U+20BB7 (U+D842 U+DFB7)", @"CJK Unified Ideographs Extension B", @"Other Letter (Lo)", @"Unicode 3.1"},
            {@"control", @"\t", @"HORIZONTAL TABULATION", @"U+0009", @"Basic Latin", @"Control (Cc)", @"Unicode 1.1"},
            {@"space", @" ", @"SPACE", @"U+0020", @"Basic Latin", @"Space Separator (Zs)", @"Unicode 1.1"},
            {@"private", @"", nil, @"U+E000", @"Private Use Area", @"Private Use (Co)", @"Unicode 1.1"},
            {@"unassigned", @"͸", nil, @"U+0378", @"Greek and Coptic", @"Unassigned (Cn)", nil},
            {@"noblock", @"⿠", nil, @"U+2FE0", nil, @"Unassigned (Cn)", nil},
            {@"corrected", @"︘", @"PRESENTATION FORM FOR VERTICAL RIGHT WHITE LENTICULAR BRACKET", @"U+FE18", @"Vertical Forms", @"Close Punctuation (Pe)", @"Unicode 4.1"},
            {@"longname", longName, @"ARABIC LIGATURE UIGHUR KIRGHIZ YEH WITH HAMZA ABOVE WITH ALEF MAKSURA ISOLATED FORM", @"U+FBF9", @"Arabic Presentation Forms-A", @"Other Letter (Lo)", @"Unicode 1.1"},
            {@"longblock", @"ᢰ", @"CANADIAN SYLLABICS OY", @"U+18B0", @"Unified Canadian Aboriginal Syllabics Extended", @"Other Letter (Lo)", @"Unicode 5.2"},
            {@"deprecated", @"\u2329", @"LEFT-POINTING ANGLE BRACKET", @"U+2329", @"Miscellaneous Technical", @"Open Punctuation (Ps)", @"Unicode 1.1"},
        };
        NSString *unknown = LocalizedStrings[@"Unknown"] ?: @"Unknown", *noBlock = LocalizedStrings[@"No Block"] ?: @"No Block";
        for (size_t i = 0; i < sizeof singles / sizeof singles[0]; i++) {
            NSString *where = [NSString stringWithFormat:@"%@ %@", language, singles[i].name];
            TSGlyphPopoverController *controller = [[TSGlyphPopoverController alloc] initWithCharacter:singles[i].text];
            NSView *view = controller.view;
            Expect(view, where, @"name", singles[i].title ?: unknown);
            Expect(view, where, @"codePoint", singles[i].codePoint);
            NSString *block = singles[i].block ? (expectedBlocks[singles[i].block] ?: singles[i].block) : noBlock;
            Expect(view, where, @"block", block);
            Expect(view, where, @"category", singles[i].category);
            Expect(view, where, @"version", singles[i].version);
            for (NSString *key in @[@"codePoint", @"block", @"category", @"version"]) {
                NSString *heading = [key isEqual:@"codePoint"] ? @"Code Point:" : [[key capitalizedString] stringByAppendingString:@":"];
                if (Find(view, key)) Expect(view, where, [key stringByAppendingString:@".label"], LocalizedStrings[heading] ?: heading);
            }
            if (Find(view, @"scalars")) Fail([where stringByAppendingString:@" lists code points for a single one"]);
            for (NSString *key in @[@"name", @"codePoint", @"category", @"version"]) {
                ExpectSelectable(view, where, key, YES);
                ExpectSelectable(view, where, [key stringByAppendingString:@".label"], NO);
            }
            if ((Find(view, @"deprecated") != nil) != [singles[i].name isEqual:@"deprecated"])
                Fail([where stringByAppendingString:@" shows the deprecated badge wrongly"]);
            NSTextField *nameField = (NSTextField *)Find(view, @"name");
            if ((nameField.textColor == NSColor.secondaryLabelColor) != (singles[i].title == nil))
                Fail([where stringByAppendingString:@" the name is not in the label color, or Unknown not in the secondary color"]);
            if (singles[i].title && nameField.font.fontDescriptor.symbolicTraits & NSFontDescriptorTraitBold) {} else if (singles[i].title) {
                CGFloat weight = [[nameField.font.fontDescriptor objectForKey:NSFontTraitsAttribute][NSFontWeightTrait] doubleValue];
                if (weight < NSFontWeightSemibold - 0.01) Fail([where stringByAppendingString:@" the name is not semibold"]);
            }
            // The picture of an invisible control character or space, in the tertiary color.
            NSView *glyph = Find(view, @"glyph");
            NSAttributedString *drawn = [glyph valueForKey:@"glyph"];
            BOOL invisible = [singles[i].name isEqual:@"control"] || [singles[i].name isEqual:@"space"];
            // Code points no font draws (unassigned ones) are drawn as a dotted square.
            BOOL undrawn = [singles[i].name isEqual:@"unassigned"] || [singles[i].name isEqual:@"noblock"];
            NSString *glyphText = invisible ? ([singles[i].name isEqual:@"control"] ? @"␉" : @"␠") : undrawn ? @"\u2B1A" : singles[i].text;
            if (![drawn.string isEqualToString:glyphText] || ([drawn attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] == NSColor.secondaryLabelColor) != (invisible || undrawn))
                Fail([NSString stringWithFormat:@"%@ the glyph is \"%@\"", where, drawn.string]);
            // A long name wraps instead of widening the popover beyond its limit: the largest glyph box (168), the
            // gap (14), the column (320) and the insets (15).
            if (NSWidth(view.frame) > 168 + 14 + 320 + 2 * 15 + 1)
                Fail([NSString stringWithFormat:@"%@ the popover is %.0f wide", where, NSWidth(view.frame)]);
            if ([singles[i].name isEqual:@"longname"] && NSHeight(nameField.frame) < 2 * nameField.font.pointSize)
                Fail([where stringByAppendingString:@" the long name does not wrap"]);
            NSString *image = nil;
            if (images && ([@[@"latin", @"kana", @"kanji", @"emoji", @"surrogate", @"control", @"longname", @"deprecated"] containsObject:singles[i].name]))
                image = [NSString stringWithFormat:@"%@-single-%@", language, singles[i].name];
            CheckEverything(controller, where, image);
            CheckTableEdge(view, where);
            // The block name of Unicode, as a click shows it, also fits; another click brings the translation back.
            NSTextField *blockField = (NSTextField *)Find(view, @"block");
            NSClickGestureRecognizer *click = nil;
            for (NSGestureRecognizer *recognizer in blockField.gestureRecognizers)
                if ([recognizer isKindOfClass:NSClickGestureRecognizer.class]) click = (NSClickGestureRecognizer *)recognizer;
            BOOL translated = singles[i].block && ![block isEqualToString:singles[i].block];
            ExpectSelectable(view, where, @"block", !translated);
            if ((click != nil) != translated) Fail([where stringByAppendingString:@" the block name toggles where it has no translation, or not where it has"]);
            if (click) {
                if (![blockField.toolTip isEqualToString:singles[i].block]) Fail([where stringByAppendingString:@" the tooltip of the block is not the name of Unicode"]);
                [controller toggleBlockName:click];
                Expect(view, [where stringByAppendingString:@" clicked"], @"block", singles[i].block);
                CheckEverything(controller, [where stringByAppendingString:@" with the block name of Unicode"], nil);
                [controller toggleBlockName:click];
                Expect(view, [where stringByAppendingString:@" clicked twice"], @"block", block);
            }
        }

        // One character of several code points: a variation sequence, an emoji with a skin tone, a combining
        // sequence, a ZWJ sequence, CR LF. A variation sequence keeps the table of its base, with what the selector does.
        NSString *style = LocalizedStrings[@"Emoji Style"] ?: @"Emoji Style", *variant = LocalizedStrings[@"Variant"] ?: @"Variant", *tone = [NSString stringWithFormat:LocalizedStrings[@"Fitzpatrick Type %@"] ?: @"Fitzpatrick Type %@", @"4"];
        NSString *(^consisting)(int) = ^(int n) {
            NSString *format = LocalizedStrings[@"A character consisting of %1$@ code points"] ?: @"A character consisting of %1$@ code points";
            return [NSString stringWithFormat:format, TSStatusBarFormattedNumber((NSUInteger)n), n];
        };
        struct { NSString *name, *text, *title, *codePoint; NSArray<NSString *> *rows; } multiples[] = {
            {@"variation", variation, [NSString stringWithFormat:@"CJK UNIFIED IDEOGRAPH-845B (%@)", variant], @"U+845B",
             @[@"U+845B|CJK UNIFIED IDEOGRAPH-845B", @"U+E0100|(U+DB40 U+DD00)|VARIATION SELECTOR-17"]},
            {@"emojistyle", @"☺️", [NSString stringWithFormat:@"WHITE SMILING FACE (%@)", style], @"U+263A",
             @[@"U+263A|WHITE SMILING FACE", @"U+FE0F|VARIATION SELECTOR-16"]},
            {@"skintone", @"\U0001F44D\U0001F3FD", [NSString stringWithFormat:@"THUMBS UP SIGN (%@)", tone], @"U+1F44D (U+D83D U+DC4D)",
             @[@"U+1F44D|(U+D83D U+DC4D)|THUMBS UP SIGN", @"U+1F3FD|(U+D83C U+DFFD)|EMOJI MODIFIER FITZPATRICK TYPE-4"]},
            {@"combining", @"é", consisting(2), nil, @[@"U+0065|LATIN SMALL LETTER E", @"U+0301|COMBINING ACUTE ACCENT"]},
            // The same skin tone after a letter, which takes none: a character of two code points, not a letter with a tone.
            {@"toneafterletter", @"A\U0001F3FD", consisting(2), nil,
             @[@"U+0041|LATIN CAPITAL LETTER A", @"U+1F3FD|(U+D83C U+DFFD)|EMOJI MODIFIER FITZPATRICK TYPE-4"]},
            {@"zwj", @"\U0001F468‍\U0001F469‍\U0001F467", consisting(5), nil,
             @[@"U+1F468|(U+D83D U+DC68)|MAN", @"U+200D|ZERO WIDTH JOINER", @"U+1F469|(U+D83D U+DC69)|WOMAN", @"U+200D|ZERO WIDTH JOINER", @"U+1F467|(U+D83D U+DC67)|GIRL"]},
            {@"family", @"\U0001F9D1\u200D\U0001F9D1\u200D\U0001F9D2\u200D\U0001F9D2", consisting(7), nil,
             @[@"U+1F9D1|(U+D83E U+DDD1)|ADULT", @"U+200D|ZERO WIDTH JOINER", @"U+1F9D1|(U+D83E U+DDD1)|ADULT", @"U+200D|ZERO WIDTH JOINER",
               @"U+1F9D2|(U+D83E U+DDD2)|CHILD", @"U+200D|ZERO WIDTH JOINER", @"U+1F9D2|(U+D83E U+DDD2)|CHILD"]},
            {@"flag", @"\U0001F1EF\U0001F1F5", consisting(2), nil,
             @[@"U+1F1EF|(U+D83C U+DDEF)|REGIONAL INDICATOR SYMBOL LETTER J", @"U+1F1F5|(U+D83C U+DDF5)|REGIONAL INDICATOR SYMBOL LETTER P"]},
        };
        for (size_t i = 0; i < sizeof multiples / sizeof multiples[0]; i++) {
            NSString *where = [NSString stringWithFormat:@"%@ %@", language, multiples[i].name];
            TSGlyphPopoverController *controller = [[TSGlyphPopoverController alloc] initWithCharacter:multiples[i].text];
            NSView *view = controller.view;
            Expect(view, where, @"name", multiples[i].title);
            Expect(view, where, @"codePoint", multiples[i].codePoint);
            if (!multiples[i].codePoint && Find(view, @"block")) Fail([where stringByAppendingString:@" shows a table for a character of several code points"]);
            NSTextField *nameField = (NSTextField *)Find(view, @"name");
            CGFloat weight = [[nameField.font.fontDescriptor objectForKey:NSFontTraitsAttribute][NSFontWeightTrait] doubleValue];
            if ((weight > NSFontWeightRegular + 0.01) != (multiples[i].codePoint != nil)) Fail([where stringByAppendingString:@" the name has the wrong weight"]);
            // A character of several code points says so in a gray label, not as a name: without angle brackets, inside
            // the label; a named one stands alone.
            BOOL tagged = [nameField.superview.identifier isEqual:@"name.tag"];
            if (tagged != (multiples[i].codePoint == nil)) Fail([where stringByAppendingString:@" the name is in the gray label wrongly"]);
            if ([nameField.stringValue hasPrefix:@"<"] || [nameField.stringValue hasSuffix:@">"]) Fail([where stringByAppendingString:@" the label keeps angle brackets"]);
            NSArray *rows = multiples[i].rows;
            for (NSUInteger r = 0; r < rows.count; r++) {
                NSArray<NSString *> *row = [rows[r] componentsSeparatedByString:@"|"];
                NSString *prefix = [NSString stringWithFormat:@"scalar.%lu.", (unsigned long)r];
                Expect(view, where, [prefix stringByAppendingString:@"codePoint"], row[0]);
                Expect(view, where, [prefix stringByAppendingString:@"surrogates"], row.count == 3 ? row[1] : nil);
                Expect(view, where, [prefix stringByAppendingString:@"name"], row.lastObject);
                ExpectSelectable(view, where, [prefix stringByAppendingString:@"name"], YES);
                ExpectSelectable(view, where, [prefix stringByAppendingString:@"codePoint"], YES);
                ExpectSelectable(view, where, [prefix stringByAppendingString:@"surrogates"], YES);
                if (r == 1 && row.count == 3) ExpectCopies(view, where, [prefix stringByAppendingString:@"surrogates"]);
                if (Find(view, [prefix stringByAppendingString:@"detail"])) Fail([where stringByAppendingString:@" a code point is open before it is clicked"]);
            }
            if (Find(view, [NSString stringWithFormat:@"scalar.%lu.codePoint", (unsigned long)rows.count])) Fail([where stringByAppendingString:@" lists too many code points"]);
            NSString *image = images ? [NSString stringWithFormat:@"%@-single-%@", language, multiples[i].name] : nil;
            CheckEverything(controller, where, image);
            if (multiples[i].codePoint) CheckTableEdge(view, where);
            // Opened, each code point shows its glyph, block and category, and the list grows to show them (the
            // popover too, up to the height from which the list scrolls).
            CGFloat closedHeight = NSHeight(view.frame), closedList = ListHeight(view);
            for (NSUInteger r = 0; r < rows.count; r++) {
                NSButton *disclosure = (NSButton *)Find(view, [NSString stringWithFormat:@"scalar.%lu.disclosure", (unsigned long)r]);
                disclosure.state = NSControlStateValueOn;
                [controller toggleCodePoint:disclosure];
            }
            if (ListHeight(view) < closedList + 20 * rows.count || NSHeight(view.frame) < closedHeight + 20)
                Fail([where stringByAppendingString:@" the popover does not grow when the code points are opened"]);
            CheckListScrolls(view, where);
            Expect(view, where, @"scalar.0.category", [rows[0] hasPrefix:@"U+0065"] ? @"Lowercase Letter (Ll)" : [rows[0] hasPrefix:@"U+0041"] ? @"Uppercase Letter (Lu)" : [rows[0] hasPrefix:@"U+000D"] ? @"Control (Cc)"
                   : [rows[0] hasPrefix:@"U+263A"] || [rows[0] hasPrefix:@"U+1F"] ? @"Other Symbol (So)" : @"Other Letter (Lo)");
            if (Find(view, @"scalar.0.version")) Fail([where stringByAppendingString:@" an opened code point shows its version"]);
            BOOL drawn = [@[@"family", @"variation", @"flag", @"combining"] containsObject:multiples[i].name];
            CheckEverything(controller, [where stringByAppendingString:@" opened"], nil);
            // A block name switched to the name of Unicode stays switched when its code point is closed and opened
            // again, and the tooltip always tells the other name.
            NSTextField *rowBlock = (NSTextField *)Find(view, @"scalar.0.block");
            NSClickGestureRecognizer *rowClick = nil;
            for (NSGestureRecognizer *recognizer in rowBlock.gestureRecognizers)
                if ([recognizer isKindOfClass:NSClickGestureRecognizer.class]) rowClick = (NSClickGestureRecognizer *)recognizer;
            if (rowClick) {
                NSString *translated = rowBlock.stringValue, *unicode = rowBlock.toolTip;
                if (unicode.length == 0 || [unicode isEqualToString:translated])
                    Fail([where stringByAppendingString:@" the tooltip of a translated block name is not the other name"]);
                [controller toggleBlockName:rowClick];
                if (![rowBlock.stringValue isEqualToString:unicode] || ![rowBlock.toolTip isEqualToString:translated])
                    Fail([NSString stringWithFormat:@"%@ a clicked block name is \"%@\" with the tooltip \"%@\"", where, rowBlock.stringValue, rowBlock.toolTip]);
                NSButton *first = (NSButton *)Find(view, @"scalar.0.disclosure");
                first.state = NSControlStateValueOff;
                [controller toggleCodePoint:first];
                first = (NSButton *)Find(view, @"scalar.0.disclosure");
                first.state = NSControlStateValueOn;
                [controller toggleCodePoint:first];
                rowBlock = (NSTextField *)Find(view, @"scalar.0.block");
                if (![rowBlock.stringValue isEqualToString:unicode] || ![rowBlock.toolTip isEqualToString:translated])
                    Fail([NSString stringWithFormat:@"%@ after closing and opening the code point the block name is \"%@\" with the tooltip \"%@\"", where, rowBlock.stringValue, rowBlock.toolTip]);
                for (NSGestureRecognizer *recognizer in rowBlock.gestureRecognizers)
                    if ([recognizer isKindOfClass:NSClickGestureRecognizer.class]) rowClick = (NSClickGestureRecognizer *)recognizer;
                [controller toggleBlockName:rowClick];
                if (![rowBlock.stringValue isEqualToString:translated] || ![rowBlock.toolTip isEqualToString:unicode])
                    Fail([where stringByAppendingString:@" a block name clicked twice is not translated again"]);
            } else if ([language isEqualToString:@"ja"] && [@[@"variation", @"flag"] containsObject:multiples[i].name])
                Fail([where stringByAppendingString:@" the block name of an opened code point does not switch"]);
            CGFloat openList = ListHeight(view);
            // Each code point opens and closes by itself: close one in the middle (the fourth of the family, or the
            // last), and only its details go.
            NSUInteger closed = rows.count > 3 ? 3 : rows.count - 1;
            NSButton *one = (NSButton *)Find(view, [NSString stringWithFormat:@"scalar.%lu.disclosure", (unsigned long)closed]);
            one.state = NSControlStateValueOff;
            [controller toggleCodePoint:one];
            for (NSUInteger r = 0; r < rows.count; r++) {
                BOOL open = (r != closed);
                NSButton *disclosure = (NSButton *)Find(view, [NSString stringWithFormat:@"scalar.%lu.disclosure", (unsigned long)r]);
                if ((Find(view, [NSString stringWithFormat:@"scalar.%lu.detail", (unsigned long)r]) != nil) != open || (disclosure.state == NSControlStateValueOn) != open)
                    Fail([NSString stringWithFormat:@"%@ code point %lu is %@ after closing only code point %lu", where, (unsigned long)r, open ? @"closed" : @"open", (unsigned long)closed]);
            }
            if (!(ListHeight(view) < openList - 10 && ListHeight(view) > closedList + 10))
                Fail([NSString stringWithFormat:@"%@ with one code point closed the list is %.0f high (closed %.0f, open %.0f)", where, ListHeight(view), closedList, openList]);
            // Drawn as it first opens (all closed, above) and with some code points open and one closed.
            CheckEverything(controller, [where stringByAppendingString:@" one closed"], images && drawn ? [NSString stringWithFormat:@"%@-single-%@-mixed", language, multiples[i].name] : nil);
            for (NSUInteger r = 0; r < rows.count; r++) {
                NSButton *disclosure = (NSButton *)Find(view, [NSString stringWithFormat:@"scalar.%lu.disclosure", (unsigned long)r]);
                disclosure.state = NSControlStateValueOff;
                [controller toggleCodePoint:disclosure];
            }
            if (fabs(NSHeight(view.frame) - closedHeight) > 0.5) Fail([where stringByAppendingString:@" the popover does not shrink when the code points are closed"]);
        }

        // Glyphs of every shape stay whole in their box (CheckGlyphMargins), also opened: stacked combining marks above
        // and below, a Tibetan stack, a wide ligature, a sign whose ink goes past its advance, a tall cuneiform sign,
        // an emoji, a space of another width.
        NSString *cats800 = [@"\U0001F431" stringByPaddingToLength:2 + 3 * 799 withString:@"\u200D\U0001F431" startingAtIndex:0];
        NSString *signs = [@"\u093E" stringByPaddingToLength:40 withString:@"\u093E" startingAtIndex:0];
        struct { NSString *name, *text; } shapes[] = {
            {@"stacked", @"a\u0301\u0302\u0303\u0304\u0306\u0307\u0308\u030A\u0316\u0317\u0318\u0319\u031C\u031D"},
            {@"tibetan", @"\u0F67\u0F90\u0FB5\u0FA8\u0FB3\u0FBA\u0FBC\u0FBB\u0F82"},
            {@"wide", @"\uFDFA"},
            {@"overhang", @"\uA9C5"},
            {@"cuneiform", @"\U00012031"},
            {@"emspace", @"\u2003"},
            {@"zwj", @"\u200D"},
            {@"cats", [@"\U0001F431" stringByPaddingToLength:2 + 3 * 199 withString:@"\u200D\U0001F431" startingAtIndex:0]},
            {@"cats400", [@"\U0001F431" stringByPaddingToLength:2 + 3 * 399 withString:@"\u200D\U0001F431" startingAtIndex:0]},
            {@"cats800", cats800},
            // Copyright and 11 hearts fit the box at 9 points (151 points wide) and are drawn whole, 12 cats do not
            // (156 points wide).
            {@"hearts", [@"\u00A9" stringByPaddingToLength:1 + 2 * 11 withString:@"\u200D\u2764" startingAtIndex:0]},
            {@"cats12", [@"\U0001F431" stringByPaddingToLength:2 + 3 * 11 withString:@"\u200D\U0001F431" startingAtIndex:0]},
            // A thumb with 800 or 100 skin tones before the first joiner: too long a beginning, a shorter one is shown.
            {@"tones800", [[@"\U0001F44D" stringByPaddingToLength:2 + 2 * 800 withString:@"\U0001F3FD" startingAtIndex:0] stringByAppendingString:@"\u200D\U0001F431"]},
            {@"tones100", [[@"\U0001F44D" stringByPaddingToLength:2 + 2 * 100 withString:@"\U0001F3FD" startingAtIndex:0] stringByAppendingString:@"\u200D\U0001F431"]},
            // 40 vowel signs AA of Devanagari, which begin with a mark: the first of them stays, after a dotted circle.
            {@"signs", signs},
            // A first code point with what says how it is drawn, before 40 vowel signs: it is kept whole.
            {@"keycap", [@"1\uFE0F\u20E3" stringByAppendingString:signs]},
            {@"emojiheart", [@"\u2764\uFE0F" stringByAppendingString:signs]},
            {@"kudzu", [@"\u845B\U000E0100" stringByAppendingString:signs]},
            {@"womantone", [@"\U0001F469\U0001F3FD" stringByAppendingString:signs]},
            {@"england", [@"\U0001F3F4\U000E0067\U000E0062\U000E0065\U000E006E\U000E0067\U000E007F" stringByAppendingString:signs]},
            // A joiner, SPACE and the symbol for space typed as such, before 40 vowel signs: drawn as each would be
            // by itself, a dotted square and the symbol for space in the lighter color, the symbol typed in the color
            // of text.
            {@"zwjsigns", [@"\u200D" stringByAppendingString:signs]},
            {@"spacesigns", [@" " stringByAppendingString:signs]},
            {@"symbolsigns", [@"\u2420" stringByAppendingString:signs]},
            // A woman with a skin tone before the first joiner: she keeps it.
            {@"toned", [@"\U0001F469\U0001F3FD" stringByPaddingToLength:4 + 3 * 16 withString:@"\u200D\U0001F431" startingAtIndex:0]},
            // The same with a circle and slash over her: all that comes before the first joiner is kept, which only
            // a literal search finds.
            {@"prohibited", [@"\U0001F469\U0001F3FD\u20E0" stringByPaddingToLength:5 + 3 * 16 withString:@"\u200D\U0001F431" startingAtIndex:0]},
            {@"marks", [@"a" stringByPaddingToLength:60 withString:@"\u0301" startingAtIndex:0]},
        };
        // The shapes do not depend on the language: checked in English and Japanese.
        for (size_t i = 0; (english || japanese) && i < sizeof shapes / sizeof shapes[0]; i++) {
            NSString *where = [NSString stringWithFormat:@"%@ shape %@", language, shapes[i].name];
            TSGlyphPopoverController *controller = [[TSGlyphPopoverController alloc] initWithCharacter:shapes[i].text];
            NSView *view = controller.view;
            NSView *glyph = Find(view, @"glyph");
            if (!glyph) { Fail([where stringByAppendingString:@" has no glyph"]); continue; }
            // What has no ink of its own (a joiner, a space other than SPACE) is drawn as a dotted square.
            NSString *drawnText = [[glyph valueForKey:@"glyph"] string];
            if ([@[@"emspace", @"zwj"] containsObject:shapes[i].name] != [drawnText isEqualToString:@"\u2B1A"])
                Fail([NSString stringWithFormat:@"%@ the glyph is \"%@\"", where, drawnText]);
            // A sequence too long to be drawn readably whole shows how it begins: the first cat and an ellipsis.
            NSDictionary<NSString *, NSString *> *beginnings = @{
                @"toned": @"\U0001F469\U0001F3FD\u2026", @"prohibited": @"\U0001F469\U0001F3FD\u20E0\u2026", @"signs": @"\u25CC\u093E\u2026", @"keycap": @"1\uFE0F\u20E3\u2026",
                @"emojiheart": @"\u2764\uFE0F\u2026", @"kudzu": @"\u845B\U000E0100\u2026", @"womantone": @"\U0001F469\U0001F3FD\u2026",
                @"england": @"\U0001F3F4\U000E0067\U000E0062\U000E0065\U000E006E\U000E0067\U000E007F\u2026",
                @"zwjsigns": @"\u2B1A\u2026", @"spacesigns": @"\u2420\u2026", @"symbolsigns": @"\u2420\u2026",
            };
            NSColor *lighter = NSColor.secondaryLabelColor, *text = NSColor.labelColor;
            NSColor *expectedColor = @{@"zwjsigns": lighter, @"spacesigns": lighter, @"symbolsigns": text}[shapes[i].name];
            NSColor *drawnColor = [[glyph valueForKey:@"glyph"] attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
            if (expectedColor && drawnColor != expectedColor)
                Fail([NSString stringWithFormat:@"%@ the glyph is drawn in %@", where, drawnColor]);
            NSString *beginning = beginnings[shapes[i].name] ?: ([shapes[i].name hasPrefix:@"cats"] && ![shapes[i].name isEqual:@"cats12"] ? @"\U0001F431\u2026" : nil);
            BOOL tones = [shapes[i].name hasPrefix:@"tones"];
            if (tones ? !([drawnText hasPrefix:@"\U0001F44D"] && [drawnText hasSuffix:@"\u2026"] && drawnText.length < 12)
                : beginning ? ![drawnText isEqualToString:beginning] : [drawnText hasSuffix:@"\u2026"] != [shapes[i].name isEqual:@"cats12"])
                Fail([NSString stringWithFormat:@"%@ the glyph is \"%@\" (%@)", where, drawnText.length > 8 ? [drawnText substringToIndex:8] : drawnText,
                      [TSCodePointList(drawnText.length > 16 ? [drawnText substringToIndex:16] : drawnText) componentsJoinedByString:@" "]]);
            // Nothing is drawn under the readable size (9 points).
            CGFloat drawnSize = [[[glyph valueForKey:@"glyph"] attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] pointSize];
            if (drawnSize < 9 - 0.001) Fail([NSString stringWithFormat:@"%@ the glyph is drawn at %.2f points", where, drawnSize]);
            // A glyph larger than the largest box (168 points) is drawn smaller in it.
            if (NSWidth(glyph.frame) > 168 || NSHeight(glyph.frame) > 168)
                Fail([NSString stringWithFormat:@"%@ the glyph box is %@", where, NSStringFromSize(glyph.frame.size)]);
            CheckEverything(controller, where, images && english ? [NSString stringWithFormat:@"%@-shape-%@", language, shapes[i].name] : nil);
            // Opened, when the list is short enough to check one by one.
            for (NSUInteger r = 0; r < 20 && Find(view, [NSString stringWithFormat:@"scalar.%lu.disclosure", (unsigned long)r]); r++) {
                NSButton *disclosure = (NSButton *)Find(view, [NSString stringWithFormat:@"scalar.%lu.disclosure", (unsigned long)r]);
                disclosure.state = NSControlStateValueOn;
                [controller toggleCodePoint:disclosure];
            }
            if (Find(view, @"scalar.0.disclosure") && !Find(view, @"scalar.20.disclosure"))
                CheckEverything(controller, [where stringByAppendingString:@" opened"], images && english ? [NSString stringWithFormat:@"%@-shape-%@-opened", language, shapes[i].name] : nil);
        }
        // A glyph too large for the largest box even at the readable size (9 points) is drawn at that size, cut off by
        // its box, and the box keeps within the largest also where the size, rounded up, would come out larger:
        // boxes from 15 to 18 points, by quarters, as small as that only to reach those glyphs. Nothing is drawn
        // outside the box, which is checked in a larger view around it.
        Class glyphViewClass = NSClassFromString(@"TSCharacterGlyphView");
        NSArray<NSString *> *tooLarge = @[@"W", @"\U0001F431", @"\uFDFA", @"\U00012031", @"\uA9C5", cats800];
        for (CGFloat maximum = 15; english && maximum <= 18; maximum += 0.25) {
            for (NSString *text in tooLarge) {
                NSView *box = [[glyphViewClass alloc] initWithCharacter:text pointSize:54 minimumBox:10 maximumBox:maximum];
                NSSize size = box.intrinsicContentSize;
                NSAttributedString *drawn = [box valueForKey:@"glyph"];
                CGFloat pointSize = [[drawn attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] pointSize];
                NSString *what = [NSString stringWithFormat:@"%@ the box of U+%04X where at most %.2f points", language, [text characterAtIndex:0], maximum];
                if (size.width > maximum || size.height > maximum)
                    Fail([NSString stringWithFormat:@"%@ is %@", what, NSStringFromSize(size)]);
                if (pointSize < 9 - 0.001) Fail([NSString stringWithFormat:@"%@ has its glyph at %.2f points", what, pointSize]);
                NSView *around = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 80, 80)];
                box.frame = NSMakeRect(20, 20, size.width, size.height);
                [around addSubview:box];
                NSBitmapImageRep *rep = [around bitmapImageRepForCachingDisplayInRect:around.bounds];
                [around cacheDisplayInRect:around.bounds toBitmapImageRep:rep];
                CGFloat ratio = rep.pixelsWide / NSWidth(around.bounds);
                NSUInteger outside = 0;
                for (NSInteger y = 0; y < rep.pixelsHigh; y++) for (NSInteger x = 0; x < rep.pixelsWide; x++) {
                    NSUInteger pixel[4] = {0};
                    [rep getPixel:pixel atX:x y:y];
                    // The bitmap starts at the top; the frame at the bottom.
                    NSPoint point = NSMakePoint((x + 0.5) / ratio, NSHeight(around.bounds) - (y + 0.5) / ratio);
                    if (pixel[3] > 40 && !NSPointInRect(point, NSInsetRect(box.frame, -1, -1))) outside++;
                }
                if (outside) Fail([NSString stringWithFormat:@"%@ draws %lu pixels outside it", what, (unsigned long)outside]);
            }
        }
        // Control characters have names from ICU or, for C0 and DELETE, from their symbols in Control Pictures;
        // a corrected name (U+FE18 above) wins over the original one.
        struct { unichar c; NSString *name; } controls[] = {
            {0x0000, @"NULL"}, {0x001B, @"ESCAPE"}, {0x007F, @"DELETE"}, {0x0085, @"<control-0085>"}, {0x0008, @"BACKSPACE"},
        };
        for (size_t i = 0; i < sizeof controls / sizeof controls[0]; i++) {
            NSString *where = [NSString stringWithFormat:@"%@ control U+%04X", language, controls[i].c];
            TSGlyphPopoverController *controller = [[TSGlyphPopoverController alloc] initWithCharacter:[NSString stringWithCharacters:&controls[i].c length:1]];
            Expect(controller.view, where, @"name", controls[i].name);
            Expect(controller.view, where, @"category", @"Control (Cc)");
        }

        // Several characters: the counts and the code points; a long selection scrolls.
        NSString *lettersFormat = LocalizedStrings[@"%1$@ characters, %2$@ words, %3$@ lines"] ?: @"%1$@ characters, %2$@ words, %3$@ lines";
        NSString *(^Counts)(NSUInteger, NSUInteger, NSUInteger) = ^(NSUInteger c, NSUInteger w, NSUInteger l) {
            return [NSString stringWithFormat:lettersFormat, TSStatusBarFormattedNumber(c), TSStatusBarFormattedNumber(w), TSStatusBarFormattedNumber(l), (int)c, (int)w, (int)l];
        };
        // The numbers the status bar shows for a selection (TSStatusBarCount, as TSSourceStatusBar calls it),
        // and, for the plain cases, the numbers themselves: "ううう" is one word, not none.
        NSString *(^statusBar)(NSString *, NSRange) = ^(NSString *text, NSRange range) {
            TSStatusBarCounts counts = TSStatusBarCountsUnknown();
            TSStatusBarCount(text, @[[NSValue valueWithRange:range]], YES, YES, &counts, nil);
            return Counts(counts.selectedCharacters, counts.selectedWords, counts.selectedLines);
        };
        NSString *(^whole)(NSString *) = ^(NSString *text) { return statusBar(text, NSMakeRange(0, text.length)); };
        NSString *kana = @"\u3046\u3046\u3046", *mixed = @"TeX \U0001F427\n\u845B\U000E0100", *crlf = @"a\r\nb";
        NSString *japaneseText = @"\u543E\u8F29\u306F\u732B\u3067\u3042\u308B\u3002", *englishText = @"The quick brown fox.";
        NSString *emoji = @"\U0001F427\U0001F44D\U0001F3FD \U0001F1EF\U0001F1F5", *combining = @"e\u0301te\u0301", *lines = @"one\ntwo\n\nthree\n";
        struct { NSString *name, *text, *counts, *codePoints; } several[] = {
            {@"kana", kana, Counts(3, 1, 1), @"U+3046  U+3046  U+3046"},
            {@"mixed", mixed, Counts(7, 3, 2), @"U+0054  U+0065  U+0058  U+0020  U+1F427 (U+D83D U+DC27)  U+000A  U+845B  U+E0100 (U+DB40 U+DD00)"},
            {@"crlf", crlf, Counts(3, 2, 2), @"U+0061  U+000D  U+000A  U+0062"},
            {@"japanese", japaneseText, whole(japaneseText), nil},
            {@"english", englishText, Counts(20, 4, 1), nil},
            {@"emoji", emoji, whole(emoji), nil},
            {@"combining", combining, Counts(3, 1, 1), nil},
            {@"lines", lines, Counts(15, 3, 4), nil},
        };
        for (size_t i = 0; i < sizeof several / sizeof several[0]; i++) {
            NSString *where = [NSString stringWithFormat:@"%@ several %@", language, several[i].name];
            TSGlyphPopoverController *controller = [[TSGlyphPopoverController alloc] initWithCharacter:several[i].text];
            NSView *view = controller.view;
            Expect(view, where, @"counts", several[i].counts);
            Expect(view, where, @"counts", whole(several[i].text));
            ExpectSelectable(view, where, @"counts", YES);
            if (!((NSTextView *)Find(view, @"codePoints")).isSelectable) Fail([where stringByAppendingString:@" the code points are not selectable"]);
            if (several[i].codePoints) Expect(view, where, @"codePoints", several[i].codePoints);
            NSScrollView *scroll = (NSScrollView *)Find(view, @"codePointsScroll");
            NSTextView *textView = (NSTextView *)Find(view, @"codePoints");
            [textView.layoutManager ensureLayoutForTextContainer:textView.textContainer];
            CGFloat used = NSHeight([textView.layoutManager usedRectForTextContainer:textView.textContainer]);
            if (NSHeight(scroll.frame) + 0.5 < used) Fail([NSString stringWithFormat:@"%@ the code points need %.0f, have %.0f", where, used, NSHeight(scroll.frame)]);
            // No line breaks inside a code point.
            NSUInteger glyphs = textView.layoutManager.numberOfGlyphs;
            for (NSUInteger g = 0; g < glyphs;) {
                NSRange line;
                [textView.layoutManager lineFragmentRectForGlyphAtIndex:g effectiveRange:&line];
                NSRange chars = [textView.layoutManager characterRangeForGlyphRange:line actualGlyphRange:NULL];
                NSString *text = [textView.string substringWithRange:chars];
                NSUInteger opening = [text componentsSeparatedByString:@"("].count, closing = [text componentsSeparatedByString:@")"].count;
                if (![text hasPrefix:@"U+"] || opening != closing)
                    Fail([NSString stringWithFormat:@"%@ a line starts \"%@\"", where, [text substringToIndex:MIN(10u, text.length)]]);
                g = NSMaxRange(line);
            }
            CheckEverything(controller, where, images && i < 2 ? [NSString stringWithFormat:@"%@-several-%@", language, several[i].name] : nil);
        }
        // A selection inside a document, as Character Info gets it: the same numbers as the status bar for that
        // selection, also where it starts or ends inside a word or a cluster.
        NSString *document = [NSString stringWithFormat:@"%@\r\n%@ %@\n%@ %@", japaneseText, englishText, emoji, combining, kana];
        NSRange selections[] = {[document rangeOfString:englishText], [document rangeOfString:@"quick brown"], NSMakeRange(2, 12),
                                NSMakeRange(0, document.length), [document rangeOfString:@"\r\n"], NSMakeRange(document.length - 5, 5)};
        for (size_t s = 0; s < sizeof selections / sizeof selections[0]; s++) {
            NSString *where = [NSString stringWithFormat:@"%@ selection %@", language, NSStringFromRange(selections[s])];
            TSGlyphPopoverController *controller = [[TSGlyphPopoverController alloc] initWithText:document range:selections[s]];
            TSStatusBarCounts counts = TSStatusBarCountsUnknown();
            TSStatusBarCount(document, @[[NSValue valueWithRange:selections[s]]], YES, YES, &counts, nil);
            if (counts.selectedCharacters == 1) {
                if (!Find(controller.view, @"name") || Find(controller.view, @"counts"))
                    Fail([where stringByAppendingString:@" one character for the status bar is not shown as one character"]);
            } else {
                Expect(controller.view, where, @"counts", statusBar(document, selections[s]));
            }
        }
        // Several selected ranges of a text view, as Character Info gets them: the numbers of the status bar for all of
        // them (TSSourceStatusBar counts selectedRanges), and the code points of every range, in order.
        NSTextView *textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
        textView.string = @"one\ntwo\nthree \u3046\u3046 \U0001F427 e\u0301\nfour";
        NSString *shown = textView.string;
        NSArray<NSArray<NSValue *> *> *selections2 = @[
            @[[NSValue valueWithRange:NSMakeRange(0, 3)], [NSValue valueWithRange:NSMakeRange(8, 5)]],   // two lines apart
            @[[NSValue valueWithRange:NSMakeRange(8, 2)], [NSValue valueWithRange:NSMakeRange(11, 2)]],  // the same line
            @[[NSValue valueWithRange:NSMakeRange(2, 7)], [NSValue valueWithRange:NSMakeRange(14, 6)], [NSValue valueWithRange:NSMakeRange(shown.length - 4, 4)]],  // over lines
            @[[NSValue valueWithRange:NSMakeRange(0, 1)], [NSValue valueWithRange:NSMakeRange(4, 1)]],   // one character each
        ];
        for (NSArray<NSValue *> *ranges in selections2) {
            textView.selectedRanges = ranges;
            NSArray<NSValue *> *selected = textView.selectedRanges;
            NSString *where = [NSString stringWithFormat:@"%@ ranges %@", language, [[selected valueForKey:@"description"] componentsJoinedByString:@" "]];
            TSGlyphPopoverController *controller = [[TSGlyphPopoverController alloc] initWithText:shown ranges:selected];
            TSStatusBarCounts counts = TSStatusBarCountsUnknown();
            TSStatusBarCount(shown, selected, YES, YES, &counts, nil);
            Expect(controller.view, where, @"counts", Counts(counts.selectedCharacters, counts.selectedWords, counts.selectedLines));
            NSMutableString *every = [NSMutableString string];
            for (NSValue *value in selected) [every appendString:[shown substringWithRange:value.rangeValue]];
            TSGlyphPopoverController *together = [[TSGlyphPopoverController alloc] initWithCharacter:every];
            Expect(controller.view, where, @"codePoints", Text(together.view, @"codePoints"));
        }
        if (![Text([[TSGlyphPopoverController alloc] initWithText:shown ranges:selections2[0]].view, @"counts") isEqualToString:Counts(8, 2, 2)])
            Fail([language stringByAppendingString:@" two ranges are not counted as 8 characters, 2 words and 2 lines"]);
        // CR LF is one character, as in the status bar.
        TSGlyphPopoverController *crlfController = [[TSGlyphPopoverController alloc] initWithCharacter:@"\r\n"];
        Expect(crlfController.view, [language stringByAppendingString:@" CR LF"], @"name", consisting(2));
        // A long combining sequence is one character; its number of code points is written as the status bar writes numbers.
        NSString *longCombining = [@"a" stringByPaddingToLength:1234 withString:@"\u0301" startingAtIndex:0];
        TSGlyphPopoverController *longController = [[TSGlyphPopoverController alloc] initWithCharacter:longCombining];
        Expect(longController.view, [language stringByAppendingString:@" long combining sequence"], @"name", consisting(1234));
        // A long character keeps the popover to the screen, closed and opened: its list scrolls to its last row.
        NSString *fifty = [@"a" stringByPaddingToLength:60 withString:@"\u0301" startingAtIndex:0];
        TSGlyphPopoverController *fiftyController = [[TSGlyphPopoverController alloc] initWithCharacter:fifty];
        NSString *fiftyWhere = [language stringByAppendingString:@" a with 59 accents"];
        for (int opened = 0; opened < 2; opened++) {
            NSView *view = fiftyController.view;
            if (opened)
                for (NSUInteger r = 0; r < 60; r++) {
                    NSButton *disclosure = (NSButton *)Find(view, [NSString stringWithFormat:@"scalar.%lu.disclosure", (unsigned long)r]);
                    disclosure.state = NSControlStateValueOn;
                    [fiftyController toggleCodePoint:disclosure];
                }
            NSString *where = [fiftyWhere stringByAppendingString:opened ? @" opened" : @""];
            if (NSHeight(view.frame) > 500) Fail([NSString stringWithFormat:@"%@ the popover is %.0f high", where, NSHeight(view.frame)]);
            if (!((NSScrollView *)Find(view, @"scalarsScroll")).hasVerticalScroller) Fail([where stringByAppendingString:@" the code points do not scroll"]);
            CheckListScrolls(view, where);
            CheckSize(fiftyController, where);
        }
        // Its list stops after 64 code points with the number of the others, which can be copied; at 65 code points
        // that is 1, at 64 there is no such row.
        NSString *(^more)(NSUInteger) = ^(NSUInteger n) {
            NSString *format = LocalizedStrings[@"… and %1$@ more code points"] ?: @"… and %1$@ more code points";
            return [NSString stringWithFormat:format, TSStatusBarFormattedNumber(n), (int)n];
        };
        if (!Find(longController.view, @"scalar.63.codePoint") || Find(longController.view, @"scalar.64.codePoint"))
            Fail([language stringByAppendingString:@" the long combining sequence does not list 64 code points"]);
        Expect(longController.view, [language stringByAppendingString:@" long combining sequence"], @"scalars.more", more(1234 - 64));
        ExpectSelectable(longController.view, [language stringByAppendingString:@" long combining sequence"], @"scalars.more", YES);
        for (NSUInteger count = 64; count <= 65; count++) {
            TSGlyphPopoverController *limit = [[TSGlyphPopoverController alloc] initWithCharacter:[@"a" stringByPaddingToLength:count withString:@"\u0301" startingAtIndex:0]];
            Expect(limit.view, [NSString stringWithFormat:@"%@ a character of %lu code points", language, (unsigned long)count], @"scalars.more", count == 65 ? more(1) : nil);
        }
        Expect(crlfController.view, [language stringByAppendingString:@" CR LF"], @"scalar.1.name", @"LINE FEED");
        if ([[TSGlyphPopoverController alloc] initWithText:document range:NSMakeRange(3, 0)]) Fail(@"an empty selection in a document makes a popover");
        // Several characters list their first 64 code points, then an ellipsis when there are more: at 64 and 65
        // code points, with characters outside the BMP, over separate ranges, and in a long selection.
        NSString *(^ListOf)(NSString *, NSUInteger, BOOL) = ^(NSString *item, NSUInteger count, BOOL more) {
            NSMutableArray<NSString *> *items = [NSMutableArray array];
            for (NSUInteger i = 0; i < count; i++) [items addObject:item];
            if (more) [items addObject:@"\u2026"];
            return [items componentsJoinedByString:@"  "];
        };
        NSString *(^Repeated)(NSString *, NSUInteger) = ^(NSString *unit, NSUInteger count) {
            return [@"" stringByPaddingToLength:unit.length * count withString:unit startingAtIndex:0];
        };
        NSString *cuneiform = @"\U00012345", *cuneiformItem = @"U+12345 (U+D808 U+DF45)";
        struct { NSString *name, *text, *item; NSUInteger listed; BOOL more; } limits[] = {
            {@"64 letters", Repeated(@"b", 64), @"U+0062", 64, NO},
            {@"65 letters", Repeated(@"b", 65), @"U+0062", 64, YES},
            {@"64 supplementary", Repeated(cuneiform, 64), cuneiformItem, 64, NO},
            {@"65 supplementary", Repeated(cuneiform, 65), cuneiformItem, 64, YES},
            {@"200000 letters", Repeated(@"\u3044", 200000), @"U+3044", 64, YES},
        };
        for (size_t i = 0; i < sizeof limits / sizeof limits[0]; i++) {
            NSString *where = [NSString stringWithFormat:@"%@ %@", language, limits[i].name];
            TSGlyphPopoverController *controller = [[TSGlyphPopoverController alloc] initWithCharacter:limits[i].text];
            Expect(controller.view, where, @"codePoints", ListOf(limits[i].item, limits[i].listed, limits[i].more));
            Expect(controller.view, where, @"counts", whole(limits[i].text));
            NSScrollView *scroll = (NSScrollView *)Find(controller.view, @"codePointsScroll");
            if (NSHeight(scroll.frame) > 220.5)
                Fail([NSString stringWithFormat:@"%@ the code points are %.0f high", where, NSHeight(scroll.frame)]);
            // 64 code points outside the BMP take more lines than the list's height: it scrolls.
            if ([limits[i].item isEqual:cuneiformItem] && !scroll.hasVerticalScroller) Fail([where stringByAppendingString:@" the code points do not scroll"]);
            CheckSize(controller, where);
        }
        // Separate ranges: 40 + 25 code points list 64 and an ellipsis, in the order of the ranges; 40 + 24 list all.
        NSString *apart = [NSString stringWithFormat:@"%@\n%@\n%@", Repeated(@"c", 40), Repeated(@"x", 10), Repeated(cuneiform, 25)];
        NSRange second = NSMakeRange(apart.length - 2 * 25, 2 * 25);
        NSString *firstPart = ListOf(@"U+0063", 40, NO);
        TSGlyphPopoverController *apartController = [[TSGlyphPopoverController alloc] initWithText:apart ranges:@[[NSValue valueWithRange:NSMakeRange(0, 40)], [NSValue valueWithRange:second]]];
        Expect(apartController.view, [language stringByAppendingString:@" 40 + 25 apart"], @"codePoints",
               [NSString stringWithFormat:@"%@  %@", firstPart, ListOf(cuneiformItem, 24, YES)]);
        apartController = [[TSGlyphPopoverController alloc] initWithText:apart ranges:@[[NSValue valueWithRange:NSMakeRange(0, 40)], [NSValue valueWithRange:NSMakeRange(second.location, 2 * 24)]]];
        Expect(apartController.view, [language stringByAppendingString:@" 40 + 24 apart"], @"codePoints",
               [NSString stringWithFormat:@"%@  %@", firstPart, ListOf(cuneiformItem, 24, NO)]);
        // The numbers of the selection alone (TSStatusBarCountSelection, which reads only around the selection) are
        // those of the status bar, for random texts of line ends and letters and random, overlapping ranges.
        if (english) {
            srandom(20261207);
            NSArray<NSString *> *pieces = @[@"a", @"\r", @"\n", @"\r\n", @"\u2028", [NSString stringWithFormat:@"%C", (unichar)0x85], @"e\u0301", @"\U0001F431", @" "];
            for (int round = 0; round < 3000; round++) {
                NSMutableString *text = [NSMutableString string];
                for (long n = random() % 14; n >= 0; n--) [text appendString:pieces[(NSUInteger)random() % pieces.count]];
                NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
                for (long n = random() % 3; n >= 0; n--) {
                    NSUInteger location = (NSUInteger)random() % (text.length + 1);
                    [ranges addObject:[NSValue valueWithRange:NSMakeRange(location, (NSUInteger)random() % (text.length - location + 1))]];
                }
                TSStatusBarCounts expected = TSStatusBarCountsUnknown(), got = TSStatusBarCountsUnknown();
                TSStatusBarCount(text, ranges, NO, YES, &expected, nil);
                TSStatusBarCountSelection(text, ranges, &got);
                if (expected.selectedCharacters != got.selectedCharacters || expected.selectedWords != got.selectedWords || expected.selectedLines != got.selectedLines) {
                    Fail([NSString stringWithFormat:@"selection counts of %@ in %@: %lu %lu %lu, the status bar %lu %lu %lu", ranges,
                          [text stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet],
                          (unsigned long)got.selectedCharacters, (unsigned long)got.selectedWords, (unsigned long)got.selectedLines,
                          (unsigned long)expected.selectedCharacters, (unsigned long)expected.selectedWords, (unsigned long)expected.selectedLines]);
                    break;
                }
            }
        }
        if ([[TSGlyphPopoverController alloc] initWithCharacter:@""]) Fail(@"an empty selection makes a popover");
    }
    printf("%s: %lu languages, %d layout problems, %d failures\n", problems || failures ? "FAIL" : "PASS", (unsigned long)entries.count, problems, failures);
    return problems || failures ? 1 : 0;
}}
