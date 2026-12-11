#!/usr/bin/env python3
"""Preview › Page Box: the boxes a PDF writes (solid lines, dotted stand-ins), the letters of the
outlines and the samples of the menus.

A probe compiles the drawing code of TSPreviewPageBox.m with TSPageBoxGeometry.h, shows PDFs
in a PDFView of a window that is never put on screen, and checks:
- which boxes a page writes: BleedBox, TrimBox and ArtBox in the page's dictionary as four
  numbers (not three, not five); CropBox also from a Pages node above (a broken CropBox of the page is passed over);
  MediaBox always; a page whose dictionary cannot be read is asked again later;
- a box written is drawn solid, a stand-in dotted (a point on, two off), MediaBox always solid;
- every outline on has its letter at the middle of its top edge, the line cut under it; the letters
  of boxes stood in for are in parentheses, one pair for those one after another (M·(C·B·T·A),
  C·(B)); MediaBox has M, never in parentheses; boxes at one place share one label in the color of
  the first (T·A green), settled again on the pixels of a lens; a box whose top edge
  is out of sight gets no letter; the letter of a box whose top is the top of the box shown goes
  just above it, on the ground, when there is room, and inside otherwise;
- the samples of the menu: solid, dotted or both on the pages given, with the box standing in only
  when it is the same on all of them (a CropBox off the MediaBox still counts); unknown while a page
  cannot be read, told apart from a solid one in what is spoken.
Each mutation must make the probe fail.
"""
import argparse, re, subprocess, sys, tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
preview = root / 'Sources/Preview'
source = (preview / 'TSPreviewPageBox.m').read_text(encoding='utf-8')
header = (preview / 'TSPreviewPageBox.h').read_text(encoding='utf-8')

def function(text, start):
    i = text.index(start)
    j = text.index('\n{', i)
    depth = 0
    for k in range(j + 1, len(text)):
        if text[k] == '{': depth += 1
        elif text[k] == '}':
            depth -= 1
            if depth == 0: return text[i:k + 1]
    raise ValueError(start)

parts = [
    re.search(r'static const PDFDisplayBox TSPageBoxes\[\] = \{[^}]*\};', source).group(0),
    function(source, 'static NSColor *TSPageBoxColor('),
    function(source, 'NSColor *TSPageBoxOutlineColor('),
    function(source, 'NSString *TSPageBoxName('),
    function(source, 'NSString *TSPageBoxLetter('),
    function(source, 'NSString *TSPageBoxLettersOf('),
    source[source.index('static const CGFloat TSPageBoxSwatchWidth'):source.index('static NSString * const TSPageBoxHeadingPrefix')],
    function(source, 'void TSPageBoxUpdateSwatches('),
    source[source.index('// Rounds a rectangle of the current context'):source.index('// Whether the ground around the pages is dark')],
    function(source, 'static CGRect TSPageBoxSight('),
    function(source, 'void TSPageBoxStrokeOutlines('),
    function(source, 'static NSArray<PDFPage *> *TSPageBoxPagesNear('),
    function(source, 'static NSArray<NSValue *> *TSPageBoxShownOf('),
    # The view of the letters above the pages, as the Preview has it.
    header[header.index('@interface TSPageBoxLabelView : NSView'):header.index('@end', header.index('@interface TSPageBoxLabelView : NSView')) + 4],
    '@interface TSPageBoxLabelView ()\n- (void)takePlaceInClipView;\n@end\nstatic void *TSPageBoxLabelViewKey = &TSPageBoxLabelViewKey;',
    source[source.index('@implementation TSPageBoxLabelView'):source.index('@end', source.index('@implementation TSPageBoxLabelView')) + 4],
]
code = '\n\n'.join(parts)

MUTATIONS = {
    'no-inherited-crop': ('node = CGPDFDictionaryGetDictionary(node, "Parent", &parent) ? parent : NULL;', 'node = NULL; (void)parent;'),
    'three-numbers-count': ('    if (CGPDFArrayGetCount(array) != 4) return NO;\n', ''),
    'kept-without-dictionary': ('    if (!dictionary) return written;',
                                '    if (!dictionary) { objc_setAssociatedObject(page, TSPageBoxWrittenKey, @(written), OBJC_ASSOCIATION_RETAIN_NONATOMIC); return written; }'),
    'all-solid': ('stroke.solid = isWritten;', 'stroke.solid = YES;'),
    'never-above': ('    if (TSPageBoxAboveTop(onLine, region, flipped)) {', '    if (NO) {'),
    'no-cut': ('        [layout.cuts addObject:[NSValue valueWithRect:CGRectInset(cut, -2 * point, 0)]];\n', '        (void)cut;\n'),
    'letter-for-hidden-edge': ('    if (top < CGRectGetMinY(region) - TSPageBoxSlack || top > CGRectGetMaxY(region) + TSPageBoxSlack) return;\n', ''),
    'pages-not-shown': ('    if (view.displayMode == kPDFDisplaySinglePage || view.displayMode == kPDFDisplayTwoUp) return visible;\n', ''),
    'near-only-visible': ('    if (view.displayMode == kPDFDisplaySinglePage || view.displayMode == kPDFDisplayTwoUp) return visible;',
                          '    return visible;'),
    'cuts-even-odd': ('    for (NSValue *cut in layout.cuts) TSPageBoxClipOutRect(cg, cut.rectValue);',
                      '    if (layout.cuts.count) { CGContextBeginPath(cg); CGContextAddRect(cg, shown);\n        for (NSValue *cut in layout.cuts) CGContextAddRect(cg, cut.rectValue);\n        CGContextEOClip(cg); }'),
    'no-shared-label': ('            if (CGRectEqualToRect(mark.outline, outline)) { same = mark; break; }', '            (void)mark;'),
    'no-parentheses': ('[parts addObject:[NSString stringWithFormat:@"(%@)", [stoodIn componentsJoinedByString:@"·"]]];',
                       '[parts addObject:[stoodIn componentsJoinedByString:@"·"]];'),
    'one-pair-each': ('        } else [stoodIn addObject:TSPageBoxLetter(box)];', '        } else { [stoodIn addObject:TSPageBoxLetter(box)]; close(); }'),
    'media-in-parentheses': ('BOOL isWritten = box == kPDFDisplayBoxMediaBox || (written & TSPageBoxOutlineBit(box));',
                             'BOOL isWritten = (written & TSPageBoxOutlineBit(box)) != 0;'),
    'no-media-letter': ('        // Boxes at the same place, on the pixels drawn in, share their letters.\n',
                        '        if (box == kPDFDisplayBoxMediaBox) continue;\n'),
    'letters-for-written-only': ('        // Boxes at the same place, on the pixels drawn in, share their letters.\n',
                                 '        if (!isWritten) continue;\n'),
    'arrow-when-sources-differ': ('        if (anyNot && from != found) sameSource = NO;\n', ''),
    'unknown-as-read': ('        if (!read) return TSPageBoxSwatchUnknown;', '        if (!read) continue;'),
    'unknown-shares-image': ('    if (box == kPDFDisplayBoxMediaBox) style = TSPageBoxSwatchSolid;',
                             '    if (box == kPDFDisplayBoxMediaBox || style == TSPageBoxSwatchUnknown) style = TSPageBoxSwatchSolid;'),
    'second-sample-at-first': ('            sample(x, NO);', '            sample(0, NO);'),
    'row-not-spoken': ('        if (object_getClass(item) == NSMenuItem.class) object_setClass(item, TSPageBoxOutlineMenuItem.class);', ''),
    'row-says-title': ('        return said.length && ![said isEqualToString:self.title] ? said : nil;', '        return self.title;'),
    'media-alone-reads-page': ('    NSUInteger written = mask == TSPageBoxOutlineBit(kPDFDisplayBoxMediaBox) ? mask : TSPageBoxWrittenBoxes(page);',
                               '    NSUInteger written = TSPageBoxWrittenBoxes(page);'),
    'letters-bracketed-otherwise': ('    CTLineRef line = TSPageBoxCreateLine(mark.text, layout.point, color);',
                            '    CTLineRef line = TSPageBoxCreateLine([mark.text stringByReplacingOccurrencesOfString:@"(" withString:@"["], layout.point, color);'),
    'lens-letters-rejoined': ('    CTLineRef line = TSPageBoxCreateLine(mark.text, layout.point, color);',
                              '    CTLineRef line = TSPageBoxCreateLine(layout.marks.count > 1 ? [[layout.marks valueForKey:@"text"] componentsJoinedByString:@"·"] : mark.text, layout.point, color);'),
    'above-view-no-parentheses': ('            TSPageBoxDrawMark(cg, layout, mark, dark);',
                                  '            mark.text = [[mark.text stringByReplacingOccurrencesOfString:@"(" withString:@""] stringByReplacingOccurrencesOfString:@")" withString:@""];\n            TSPageBoxDrawMark(cg, layout, mark, dark);'),
    'source-needs-area': ("        PDFDisplayBox from = box != kPDFDisplayBoxCropBox && (written & TSPageBoxOutlineBit(kPDFDisplayBoxCropBox))",
                          "        PDFDisplayBox from = box != kPDFDisplayBoxCropBox && (written & TSPageBoxOutlineBit(kPDFDisplayBoxCropBox)) && !NSIsEmptyRect(NSIntersectionRect([page boundsForBox:kPDFDisplayBoxCropBox], [page boundsForBox:kPDFDisplayBoxMediaBox]))"),
}

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import "TSPageBoxGeometry.h"
static inline NSUInteger TSPageBoxOutlineBit(PDFDisplayBox box) { return (NSUInteger)1 << (NSUInteger)box; }
static inline BOOL TSPageBoxTagIsValid(NSInteger tag) { return tag >= 1 && tag <= 5; }
static inline PDFDisplayBox TSPageBoxForTag(NSInteger tag) { return (PDFDisplayBox)(tag - 1); }
NSString *TSPageBoxLetter(PDFDisplayBox box);
NSString *TSPageBoxName(PDFDisplayBox box);
NSUInteger TSPageBoxWrittenBoxes(PDFPage *page);
NSUInteger TSPageBoxWrittenBoxesRead(PDFPage *page, BOOL *read);
typedef NS_ENUM(NSInteger, TSPageBoxSwatchStyle) { TSPageBoxSwatchUnknown, TSPageBoxSwatchSolid, TSPageBoxSwatchDotted, TSPageBoxSwatchBoth };
// Stand-ins for what the view of the letters above the pages looks at: link popups, the magnifying glass, the ground.
@interface TSLinkPreviewView : NSView
+ (CGFloat)cornerRadius;
@end
@implementation TSLinkPreviewView
+ (CGFloat)cornerRadius { return 8; }
@end
@interface OverView : NSView
@property BOOL marksSelection;
@property NSRect lensRect;
@end
@implementation OverView
@end
static NSString *const TSLinkPreviewViewPlaceDidChangeNotification = @"TSLinkPreviewViewPlaceDidChange";
static BOOL TSPageBoxGroundAroundIsDark(PDFView *view) { (void)view; return NO; }
CODE
static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

@interface Probe : NSView
@property (strong) PDFView *pdf;
@property (strong) PDFPage *page;
@property NSUInteger mask;
@property NSRect lens;
@property CGAffineTransform magnify;
@end
@implementation Probe
- (BOOL)isFlipped { return NO; }
- (void)drawRect:(NSRect)rect
{
    [NSColor.grayColor set];
    NSRectFill(self.bounds);
    TSPageBoxStrokeOutlines(self.pdf, self.page, self, self.mask, NO, self.magnify, self.lens);
}
@end

static CGFloat Scale;
static NSColor *PixelAt(NSBitmapImageRep *rep, NSView *view, NSPoint point)
{
    NSInteger x = (NSInteger)floor(point.x * Scale), y = (NSInteger)floor((NSHeight(view.bounds) - point.y) * Scale);
    if (x < 0 || y < 0 || x >= rep.pixelsWide || y >= rep.pixelsHigh) return nil;
    return [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
}
static BOOL Red(NSColor *c) { return c && c.redComponent > 0.55 && c.greenComponent < 0.35 && c.blueComponent < 0.35; }
static BOOL Green(NSColor *c) { return c && c.greenComponent > 0.4 && c.redComponent < 0.35 && c.blueComponent < 0.35; }
static BOOL Blue(NSColor *c) { return c && c.blueComponent > 0.55 && c.redComponent < 0.35 && c.greenComponent < 0.35; }
static BOOL Black(NSColor *c) { return c && c.redComponent < 0.3 && c.greenComponent < 0.3 && c.blueComponent < 0.3; }
static BOOL Magenta(NSColor *c) { return c && c.redComponent > 0.55 && c.blueComponent > 0.55 && c.greenComponent < 0.35; }

static CGPDFDictionaryRef NoDictionary(PDFPage *page) { (void)page; return NULL; }
static NSUInteger DictionaryReads;
static CGPDFDictionaryRef CountedDictionary(PDFPage *page) { DictionaryReads++; return page.pageRef ? CGPDFPageGetDictionary(page.pageRef) : NULL; }

int main(int argc, char **argv)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSURL *url = [NSURL fileURLWithPath:@(argv[1])];
        PDFDocument *document = [[PDFDocument alloc] initWithURL:url];
        CHECK(document.pageCount == 13, "thirteen pages: %lu", (unsigned long)document.pageCount);
        NSUInteger M = TSPageBoxOutlineBit(kPDFDisplayBoxMediaBox), C = TSPageBoxOutlineBit(kPDFDisplayBoxCropBox),
            B = TSPageBoxOutlineBit(kPDFDisplayBoxBleedBox), T = TSPageBoxOutlineBit(kPDFDisplayBoxTrimBox), A = TSPageBoxOutlineBit(kPDFDisplayBoxArtBox);
        struct { NSUInteger index, written; const char *name; } written[] = {
            {0, M, "MediaBox only"}, {1, M | T, "a TrimBox"}, {2, M | C, "a CropBox from the Pages node, not its BleedBox"},
            {3, M | C, "a broken CropBox passed over for the node's"}, {4, M | C, "a CropBox equal to the MediaBox"},
            {5, M, "a TrimBox of five numbers"}, {6, M | T, "a TrimBox off the MediaBox"}, {7, M | C | T | A, "CropBox, TrimBox and ArtBox"},
            {8, M | A, "an ArtBox"}, {9, M | C | B, "CropBox and BleedBox"}, {10, M | T | A, "TrimBox and ArtBox of one top"},
            {11, M | C | T, "a TrimBox a fraction of a point wider than the CropBox"}, {12, M | C, "a CropBox off the MediaBox"},
        };
        for (size_t i = 0; i < sizeof written / sizeof written[0]; i++) {
            NSUInteger found = TSPageBoxWrittenBoxes([document pageAtIndex:written[i].index]);
            CHECK(found == written[i].written, "page %lu (%s) writes %lx, not %lx", (unsigned long)written[i].index + 1,
                  written[i].name, (unsigned long)found, (unsigned long)written[i].written);
        }
        // A page whose dictionary cannot be read: MediaBox only, asked again once it can be.
        PDFDocument *again = [[PDFDocument alloc] initWithURL:url];
        TSPageBoxPageDictionary = NoDictionary;
        CHECK(TSPageBoxWrittenBoxes([again pageAtIndex:2]) == M, "MediaBox only without the dictionary");
        BOOL read = YES;
        TSPageBoxWrittenBoxesRead([again pageAtIndex:2], &read);
        CHECK(!read, "and it tells that the dictionary was not read");
        // The sample stays unknown, then solid for the same picture; what is spoken changes.
        PDFDisplayBox from = kPDFDisplayBoxMediaBox;
        BOOL hasFrom = NO;
        TSPageBoxSwatchStyle before = TSPageBoxStyleOnPages(kPDFDisplayBoxCropBox, @[[again pageAtIndex:4]], &from, &hasFrom);
        NSString *unknownSaid = TSPageBoxStyledSwatch(kPDFDisplayBoxCropBox, NO, before, from, hasFrom, 0).accessibilityDescription;
        TSPageBoxPageDictionary = TSPageBoxDictionaryOfPage;
        CHECK(TSPageBoxWrittenBoxes([again pageAtIndex:2]) == (M | C), "the CropBox once the dictionary can be read");
        TSPageBoxWrittenBoxesRead([again pageAtIndex:2], &read);
        CHECK(read, "read once it can be");
        TSPageBoxSwatchStyle after = TSPageBoxStyleOnPages(kPDFDisplayBoxCropBox, @[[again pageAtIndex:4]], &from, &hasFrom);
        NSString *solidSaid = TSPageBoxStyledSwatch(kPDFDisplayBoxCropBox, NO, after, from, hasFrom, 0).accessibilityDescription;
        CHECK(before == TSPageBoxSwatchUnknown && after == TSPageBoxSwatchSolid, "unknown, then solid: %ld, %ld", (long)before, (long)after);
        CHECK([unknownSaid containsString:@"not known yet"] && [solidSaid containsString:@"written in the PDF"] &&
              ![solidSaid isEqualToString:unknownSaid], "spoken: \"%s\", then \"%s\"", unknownSaid.UTF8String, solidSaid.UTF8String);

        // The letters of boxes at one place.
        struct { NSArray<NSNumber *> *boxes; NSUInteger written; const char *text; } letters[] = {
            {@[@0, @1, @2, @3, @4], M | C, "M·C·(B·T·A)"}, {@[@0, @1, @2, @3, @4], 0, "M·(C·B·T·A)"},
            {@[@1, @2, @3, @4], B | T, "(C)·B·T·(A)"}, {@[@3], 0, "(T)"}, {@[@0], 0, "M"}, {@[@0, @1], 0, "M·(C)"},
            {@[@0, @1, @3, @4], A, "M·(C·T)·A"}, {@[@3, @4], T | A, "T·A"},
        };
        for (size_t i = 0; i < sizeof letters / sizeof letters[0]; i++) {
            NSString *text = TSPageBoxLettersOf(letters[i].boxes, letters[i].written);
            CHECK([text isEqualToString:@(letters[i].text)], "letters %s, not %s", text.UTF8String, letters[i].text);
        }

        // The samples of the menu, on the pages given.
        struct { PDFDisplayBox box; NSUInteger pages[2]; TSPageBoxSwatchStyle style; int source; const char *name; } samples[] = {
            {kPDFDisplayBoxTrimBox, {1, 1}, TSPageBoxSwatchDotted, 0, "a TrimBox stood in for by the MediaBox"},
            {kPDFDisplayBoxTrimBox, {2, 2}, TSPageBoxSwatchSolid, -1, "a TrimBox written"},
            {kPDFDisplayBoxBleedBox, {8, 8}, TSPageBoxSwatchDotted, 1, "a BleedBox stood in for by the CropBox"},
            {kPDFDisplayBoxTrimBox, {1, 2}, TSPageBoxSwatchBoth, 0, "written on one page, MediaBox on the other"},
            {kPDFDisplayBoxTrimBox, {2, 10}, TSPageBoxSwatchBoth, 1, "written on one page, CropBox on the other"},
            {kPDFDisplayBoxBleedBox, {1, 8}, TSPageBoxSwatchDotted, -1, "stood in for by the MediaBox on one, the CropBox on the other: no arrow"},
            {kPDFDisplayBoxCropBox, {1, 1}, TSPageBoxSwatchDotted, 0, "a CropBox stood in for by the MediaBox"},
            {kPDFDisplayBoxArtBox, {3, 3}, TSPageBoxSwatchDotted, 1, "an ArtBox, CropBox inherited from a Pages node"},
            {kPDFDisplayBoxArtBox, {5, 5}, TSPageBoxSwatchDotted, 1, "an ArtBox, CropBox equal to the MediaBox"},
            {kPDFDisplayBoxArtBox, {13, 13}, TSPageBoxSwatchDotted, 1, "an ArtBox, CropBox off the MediaBox"},
            {kPDFDisplayBoxMediaBox, {1, 1}, TSPageBoxSwatchSolid, -1, "MediaBox"},
        };
        for (size_t i = 0; i < sizeof samples / sizeof samples[0]; i++) {
            NSArray<PDFPage *> *pages = samples[i].pages[0] == samples[i].pages[1]
                ? @[[document pageAtIndex:samples[i].pages[0] - 1]]
                : @[[document pageAtIndex:samples[i].pages[0] - 1], [document pageAtIndex:samples[i].pages[1] - 1]];
            TSPageBoxSwatchStyle style = TSPageBoxStyleOnPages(samples[i].box, pages, &from, &hasFrom);
            int source = hasFrom ? (from == kPDFDisplayBoxCropBox ? 1 : 0) : -1;
            CHECK(style == samples[i].style && source == samples[i].source, "sample of %s: style %ld source %d", samples[i].name, (long)style, source);
        }
        CHECK(TSPageBoxStyleOnPages(kPDFDisplayBoxTrimBox, nil, &from, &hasFrom) == TSPageBoxSwatchUnknown && !hasFrom, "no pages: unknown");
        NSImage *dottedSample = TSPageBoxStyledSwatch(kPDFDisplayBoxTrimBox, NO, TSPageBoxSwatchDotted, kPDFDisplayBoxCropBox, YES, 0);
        NSImage *bothSample = TSPageBoxStyledSwatch(kPDFDisplayBoxTrimBox, NO, TSPageBoxSwatchBoth, kPDFDisplayBoxCropBox, YES, 0);
        CHECK(dottedSample.size.width > 16 && bothSample.size.width > dottedSample.size.width, "the arrow and the second sample widen the image: %.0f, %.0f",
              dottedSample.size.width, bothSample.size.width);
        CHECK([dottedSample.accessibilityDescription containsString:@"CropBox"], "the box standing in is spoken by its name: %s",
              dottedSample.accessibilityDescription.UTF8String);
        // Solid and dotted side by side: the dotted one to the right of the solid one, not over it.
        {
            NSImage *pair = TSPageBoxStyledSwatch(kPDFDisplayBoxTrimBox, NO, TSPageBoxSwatchBoth, kPDFDisplayBoxMediaBox, NO, 0);
            NSInteger w = (NSInteger)pair.size.width, h = (NSInteger)pair.size.height;
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
                samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            [pair drawInRect:NSMakeRect(0, 0, w, h)];
            [NSGraphicsContext restoreGraphicsState];
            NSInteger left = 0, right = 0;
            for (NSInteger y = 0; y < h; y++)
                for (NSInteger x = 0; x < w; x++)
                    if ([rep colorAtX:x y:y].alphaComponent > 0.1) { if (x < 16) left++; else right++; }
            CHECK(w >= 30 && left > 20 && right > 10, "both samples drawn, side by side: %ld pixels left, %ld right of %ld", (long)left, (long)right, (long)w);
        }
        // The rows of the menu say what their samples show.
        {
            NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
            for (NSInteger tag = 1; tag <= 5; tag++) {
                NSMenuItem *row = [[NSMenuItem alloc] initWithTitle:TSPageBoxName(TSPageBoxForTag(tag)) action:NSSelectorFromString(@"togglePreviewBoxOutline:") keyEquivalent:@""];
                row.tag = tag;
                [menu addItem:row];
            }
            TSPageBoxUpdateSwatches(menu, NO, @[[document pageAtIndex:0], [document pageAtIndex:1]]);
            NSMenuItem *trimRow = [menu itemWithTag:4], *mediaRow = [menu itemWithTag:1];
            // What accessibility asks of the rows (AppKit gives it the title, and leaves out a label set on the row).
            NSString *(^said)(NSMenuItem *, NSString *) = ^NSString *(NSMenuItem *row, NSString *attribute) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                return [row.accessibilityAttributeNames containsObject:attribute] ? [row accessibilityAttributeValue:attribute] : nil;
#pragma clang diagnostic pop
            };
            NSString *trimSaid = said(trimRow, NSAccessibilityDescriptionAttribute);
            CHECK([trimSaid isEqualToString:trimRow.image.accessibilityDescription] && [trimSaid containsString:@"some pages"],
                  "the TrimBox row says it is written on some pages: %s", trimSaid.UTF8String);
            CHECK([said(trimRow, NSAccessibilityTitleAttribute) isEqualToString:@"TrimBox"] && [trimRow.title isEqualToString:@"TrimBox"] &&
                  [menu itemWithTitle:@"TrimBox"] == trimRow, "the TrimBox row keeps its title: %s", said(trimRow, NSAccessibilityTitleAttribute).UTF8String);
            CHECK(!said(mediaRow, NSAccessibilityDescriptionAttribute) && [said(mediaRow, NSAccessibilityTitleAttribute) isEqualToString:@"MediaBox"],
                  "the MediaBox row says its name alone: %s", said(mediaRow, NSAccessibilityDescriptionAttribute).UTF8String);
            TSPageBoxUpdateSwatches(menu, NO, @[[document pageAtIndex:1]]);
            trimSaid = said(trimRow, NSAccessibilityDescriptionAttribute);
            CHECK([trimSaid isEqualToString:trimRow.image.accessibilityDescription] && ![trimSaid containsString:@"some pages"],
                  "the TrimBox row follows the pages: %s", trimSaid.UTF8String);
            NSMenuItem *copied = [trimRow copy];
            CHECK([said(copied, NSAccessibilityDescriptionAttribute) isEqualToString:trimSaid], "a copy of the row says the same");
        }

        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 800) styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered defer:NO];
        PDFView *pdf = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 700, 800)];
        pdf.displayMode = kPDFDisplaySinglePage;
        pdf.autoScales = NO;
        [window.contentView addSubview:pdf];
        pdf.document = document;
        pdf.scaleFactor = 1;
        Probe *probe = [[Probe alloc] initWithFrame:pdf.bounds];
        probe.pdf = pdf;
        probe.magnify = CGAffineTransformIdentity;
        [window.contentView addSubview:probe positioned:NSWindowAbove relativeTo:pdf];
        __block NSRect shown = NSZeroRect;
        // lensShown: letters may lie in the box shown only, as in a lens that ends there.
        NSBitmapImageRep *(^render)(NSUInteger, PDFDisplayBox, NSUInteger, BOOL) =
            ^NSBitmapImageRep *(NSUInteger index, PDFDisplayBox box, NSUInteger mask, BOOL lensShown) {
            PDFPage *page = [document pageAtIndex:index];
            pdf.displayBox = box;
            [pdf layoutDocumentView];
            [pdf goToPage:page];
            shown = [probe convertRect:[pdf convertRect:TSPageBoxEffectiveBounds(page, box) fromPage:page] fromView:pdf];
            probe.page = page;
            probe.mask = mask;
            probe.lens = lensShown ? shown : probe.bounds;
            NSBitmapImageRep *rep = [probe bitmapImageRepForCachingDisplayInRect:probe.bounds];
            [probe cacheDisplayInRect:probe.bounds toBitmapImageRep:rep];
            Scale = rep.pixelsWide / NSWidth(probe.bounds);
            return rep;
        };
        NSRect (^boxOf)(NSUInteger, PDFDisplayBox) = ^NSRect(NSUInteger index, PDFDisplayBox box) {
            PDFPage *page = [document pageAtIndex:index];
            return [probe convertRect:[pdf convertRect:TSPageBoxEffectiveBounds(page, box) fromPage:page] fromView:pdf];
        };
        // The share of pixels of a color along 60 points of the left line of a box.
        CGFloat (^share)(NSBitmapImageRep *, NSRect, BOOL (*)(NSColor *)) = ^CGFloat(NSBitmapImageRep *rep, NSRect box, BOOL (*is)(NSColor *)) {
            NSInteger on = 0, all = 0;
            for (CGFloat y = NSMidY(box) - 30; y < NSMidY(box) + 30; y += 1.0 / Scale) {
                all++;
                if (is(PixelAt(rep, probe, NSMakePoint(NSMinX(box) + 0.5, y)))) on++;
            }
            return all ? (CGFloat)on / all : 0;
        };
        // Solid and dotted.
        NSBitmapImageRep *dotted = render(0, kPDFDisplayBoxMediaBox, T, NO);
        CGFloat part = share(dotted, boxOf(0, kPDFDisplayBoxTrimBox), Green);
        CHECK(part > 0.2 && part < 0.5, "a TrimBox the page does not write is dotted: %.2f of its line", part);
        NSBitmapImageRep *solid = render(1, kPDFDisplayBoxMediaBox, T, NO);
        part = share(solid, boxOf(1, kPDFDisplayBoxTrimBox), Green);
        CHECK(part > 0.9, "a TrimBox the page writes is solid: %.2f", part);
        NSBitmapImageRep *media = render(0, kPDFDisplayBoxMediaBox, M, NO);
        part = share(media, boxOf(0, kPDFDisplayBoxMediaBox), Magenta);
        CHECK(part > 0.9, "MediaBox is always solid: %.2f", part);
        NSBitmapImageRep *none = render(1, kPDFDisplayBoxMediaBox, 0, NO);
        CHECK(!Green(PixelAt(none, probe, NSMakePoint(NSMinX(boxOf(1, kPDFDisplayBoxTrimBox)) + 0.5, NSMidY(boxOf(1, kPDFDisplayBoxTrimBox))))),
              "nothing without outlines");
        NSBitmapImageRep *off = render(6, kPDFDisplayBoxMediaBox, T, NO);
        BOOL anyGreen = NO;
        for (CGFloat x = NSMinX(shown); x < NSMaxX(shown) && !anyGreen; x += 2)
            for (CGFloat y = NSMinY(shown); y < NSMaxY(shown) + 15 && !anyGreen; y += 2)
                anyGreen = Green(PixelAt(off, probe, NSMakePoint(x, y)));
        CHECK(!anyGreen, "a TrimBox off the MediaBox is not drawn, nor its letter");

        // The letter of a box at the top of the box shown, above it on the ground.
        NSBitmapImageRep *above = render(8, kPDFDisplayBoxArtBox, A, NO);
        CGFloat mid = NSMidX(shown), top = NSMaxY(shown);
        BOOL letterAbove = NO, letterInside = NO;
        for (CGFloat y = top + 1; y < top + 12; y += 0.5)
            for (CGFloat x = mid - 4; x <= mid + 4; x += 0.5) letterAbove |= Red(PixelAt(above, probe, NSMakePoint(x, y)));
        for (CGFloat y = top - 10; y < top - 2; y += 0.5)
            for (CGFloat x = mid - 4; x <= mid + 4; x += 0.5) letterInside |= Red(PixelAt(above, probe, NSMakePoint(x, y)));
        CHECK(letterAbove, "the A of an ArtBox shown goes above the page");
        CHECK(!letterInside, "and not inside it");
        CHECK(Red(PixelAt(above, probe, NSMakePoint(mid, top - 0.5))), "the line under a letter above is not cut");
        CHECK(Red(PixelAt(above, probe, NSMakePoint(mid - 40, top - 0.5))), "the ArtBox line, solid");
        // No room above (as in a lens ending at the page): inside, the line cut under it.
        NSBitmapImageRep *inside = render(8, kPDFDisplayBoxArtBox, A, YES);
        letterAbove = NO; letterInside = NO;
        for (CGFloat y = top + 1; y < top + 12; y += 0.5)
            for (CGFloat x = mid - 4; x <= mid + 4; x += 0.5) letterAbove |= Red(PixelAt(inside, probe, NSMakePoint(x, y)));
        for (CGFloat y = top - 10; y < top - 2; y += 0.5)
            for (CGFloat x = mid - 4; x <= mid + 4; x += 0.5) letterInside |= Red(PixelAt(inside, probe, NSMakePoint(x, y)));
        CHECK(!letterAbove && letterInside, "without room above, the A goes inside");
        CGFloat (^gap)(NSBitmapImageRep *, CGFloat, BOOL (*)(NSColor *)) = ^CGFloat(NSBitmapImageRep *rep, CGFloat y, BOOL (*is)(NSColor *)) {
            // From far on each side, where the line stops (the letters may touch the line's row).
            CGFloat left = mid - 40, right = mid + 40;
            while (left < mid && is(PixelAt(rep, probe, NSMakePoint(left, y)))) left += 0.25;
            while (right > mid && is(PixelAt(rep, probe, NSMakePoint(right, y)))) right -= 0.25;
            return right - left;
        };
        CGFloat oneLetter = gap(inside, top - 0.5, Red);
        CHECK(oneLetter > 6 && oneLetter < 20, "the line is cut under the A and 2 points beside it: %.1f", oneLetter);
        CHECK(Red(PixelAt(inside, probe, NSMakePoint(mid - 30, top - 0.5))), "and drawn further on");

        // Boxes at one place share a label: T·A in green, on a TrimBox below the top of the box shown.
        NSBitmapImageRep *shared = render(7, kPDFDisplayBoxMediaBox, C | T | A, NO);
        NSRect trim = boxOf(7, kPDFDisplayBoxTrimBox);
        mid = NSMidX(trim);
        CGFloat trimTop = NSMaxY(trim) - 0.5;
        BOOL green = NO, red = NO;
        for (CGFloat y = trimTop - 5; y <= trimTop + 5; y += 0.25)
            for (CGFloat x = mid - 6; x <= mid + 6; x += 0.25) {
                NSColor *c = PixelAt(shared, probe, NSMakePoint(x, y));
                green |= Green(c);
                red |= Red(c);
            }
        CHECK(green && !red, "one label T·A in the color of the TrimBox (green %d, red %d)", green, red);
        CGFloat twoLetters = gap(shared, trimTop, Red);
        CHECK(twoLetters > oneLetter + 4, "its cut is wider than that of one letter: %.1f, %.1f", twoLetters, oneLetter);
        CHECK(Black(PixelAt(shared, probe, NSMakePoint(NSMidX(boxOf(7, kPDFDisplayBoxCropBox)), NSMaxY(boxOf(7, kPDFDisplayBoxCropBox)) - 3))) ||
              Black(PixelAt(shared, probe, NSMakePoint(NSMidX(boxOf(7, kPDFDisplayBoxCropBox)) - 1, NSMaxY(boxOf(7, kPDFDisplayBoxCropBox)) - 2))),
              "the C of the CropBox");

        // A BleedBox all outside the CropBox shown: no B, no blue; the C goes above.
        NSBitmapImageRep *hidden = render(9, kPDFDisplayBoxCropBox, C | B, NO);
        BOOL blue = NO, black = NO;
        for (CGFloat x = NSMinX(shown) - 20; x < NSMaxX(shown) + 20; x += 0.5)
            for (CGFloat y = NSMinY(shown) - 20; y < NSMaxY(shown) + 20; y += 0.5) {
                NSColor *c = PixelAt(hidden, probe, NSMakePoint(x, y));
                blue |= Blue(c);
                if (y > NSMaxY(shown) + 1) black |= Black(c);
            }
        CHECK(!blue, "no B nor blue line for a BleedBox out of sight");
        CHECK(black, "the C above the CropBox shown");
        // Two labels side by side (T and A, boxes of one top and middle, of different widths): the line is
        // left out all the way between them, also where the cuts around the two overlap.
        NSBitmapImageRep *pair = render(10, kPDFDisplayBoxMediaBox, T | A, NO);
        NSRect art = boxOf(10, kPDFDisplayBoxArtBox);
        CGFloat row = NSMaxY(art) - 0.5;
        NSGraphicsContext *bitmap = [NSGraphicsContext graphicsContextWithBitmapImageRep:pair];
        TSPageBoxLayout *layout = TSPageBoxLayoutPage(pdf, [document pageAtIndex:10], probe, bitmap.CGContext, T | A,
                                                      CGAffineTransformIdentity, NSRectToCGRect(probe.bounds), NSRectToCGRect(probe.bounds), @[]);
        NSMutableArray<TSPageBoxMark *> *pairMarks = [NSMutableArray array];
        for (TSPageBoxMark *mark in layout.marks) if (mark.placed) [pairMarks addObject:mark];
        CHECK(pairMarks.count == 2, "two labels, T and A: %lu", (unsigned long)pairMarks.count);
        if (pairMarks.count == 2) {
            CGRect one = pairMarks[0].glyphs, two = pairMarks[1].glyphs;
            if (CGRectGetMinX(two) < CGRectGetMinX(one)) { CGRect t = one; one = two; two = t; }
            CGFloat between = (CGRectGetMaxX(one) + CGRectGetMinX(two)) / 2;
            CHECK(CGRectGetMinX(two) - CGRectGetMaxX(one) < 4, "the two labels lie close (%.1f apart)", CGRectGetMinX(two) - CGRectGetMaxX(one));
            NSColor *c = PixelAt(pair, probe, NSMakePoint(between, row));
            CHECK(!Red(c) && !Green(c), "no line between two labels side by side: %s", c.description.UTF8String);
        }

        // The letters of all the outlines on a page, in parentheses for the boxes stood in for.
        NSArray<NSString *> *(^textsOf)(NSUInteger, NSUInteger, CGAffineTransform) = ^NSArray<NSString *> *(NSUInteger index, NSUInteger mask, CGAffineTransform magnify) {
            render(index, kPDFDisplayBoxMediaBox, 0, NO);
            NSBitmapImageRep *rep = [probe bitmapImageRepForCachingDisplayInRect:probe.bounds];
            NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            CGRect all = CGRectApplyAffineTransform(NSRectToCGRect(probe.bounds), magnify);
            TSPageBoxLayout *found = TSPageBoxLayoutPage(pdf, [document pageAtIndex:index], probe, context.CGContext, mask, magnify, all, all, @[]);
            NSMutableArray<NSString *> *texts = [NSMutableArray array];
            for (TSPageBoxMark *mark in found.marks) [texts addObject:mark.text];
            return texts;
        };
        NSUInteger all = M | C | B | T | A;
        struct { NSUInteger index, mask; NSArray<NSString *> *texts; const char *name; } labelled[] = {
            {0, all, @[@"M·(C·B·T·A)"], "nothing written but the MediaBox"},
            {7, all, @[@"M", @"C·(B)", @"T·A"], "CropBox, TrimBox and ArtBox written, BleedBox at the CropBox"},
            {1, all, @[@"M·(C·B·A)", @"T"], "a TrimBox written, the others at the MediaBox"},
            {0, M, @[@"M"], "MediaBox alone"},
            {0, T, @[@"(T)"], "a TrimBox stood in for, alone"},
            {1, T, @[@"T"], "a TrimBox written, alone"},
            {0, M | C, @[@"M·(C)"], "MediaBox and a CropBox stood in for"},
        };
        for (size_t i = 0; i < sizeof labelled / sizeof labelled[0]; i++) {
            NSArray<NSString *> *texts = textsOf(labelled[i].index, labelled[i].mask, CGAffineTransformIdentity);
            CHECK([texts isEqualToArray:labelled[i].texts], "letters of %s: %s", labelled[i].name, [texts componentsJoinedByString:@" | "].UTF8String);
        }
        // A TrimBox a fifth of a point wider than the CropBox: one label on screen, two in a lens four times as large.
        NSArray<NSString *> *screen = textsOf(11, C | T, CGAffineTransformIdentity);
        NSArray<NSString *> *lensTexts = textsOf(11, C | T, CGAffineTransformMakeScale(4, 4));
        CHECK([screen isEqualToArray:@[@"C·T"]], "one label on screen: %s", [screen componentsJoinedByString:@" | "].UTF8String);
        CHECK([lensTexts isEqualToArray:(@[@"C", @"T"])], "two in the lens: %s", [lensTexts componentsJoinedByString:@" | "].UTF8String);
        // What is drawn, against the letters expected drawn apart: on screen, and in a lens four times as large.
        void (^glyphsMatch)(NSUInteger, NSUInteger, CGAffineTransform, NSArray<NSString *> *, const char *) =
            ^(NSUInteger index, NSUInteger mask, CGAffineTransform magnify, NSArray<NSString *> *expected, const char *name) {
            PDFPage *page = [document pageAtIndex:index];
            pdf.displayBox = kPDFDisplayBoxMediaBox;
            [pdf layoutDocumentView];
            [pdf goToPage:page];
            probe.page = page;
            probe.mask = mask;
            probe.lens = probe.bounds;
            probe.magnify = magnify;
            NSBitmapImageRep *drawn = [probe bitmapImageRepForCachingDisplayInRect:probe.bounds];
            [probe cacheDisplayInRect:probe.bounds toBitmapImageRep:drawn];
            probe.magnify = CGAffineTransformIdentity;
            Scale = drawn.pixelsWide / NSWidth(probe.bounds);
            NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:drawn];
            TSPageBoxLayout *found = TSPageBoxLayoutPage(pdf, page, probe, context.CGContext, mask, magnify,
                                                         NSRectToCGRect(probe.bounds), NSRectToCGRect(probe.bounds), @[]);
            NSMutableArray<TSPageBoxMark *> *placed = [NSMutableArray array];
            for (TSPageBoxMark *mark in found.marks) if (mark.placed) [placed addObject:mark];
            [placed sortUsingComparator:^NSComparisonResult(TSPageBoxMark *a, TSPageBoxMark *b) {
                return CGRectGetMinX(a.glyphs) < CGRectGetMinX(b.glyphs) ? NSOrderedAscending : NSOrderedDescending;
            }];
            CHECK(placed.count == expected.count, "%s: %lu labels drawn, not %lu", name, (unsigned long)placed.count, (unsigned long)expected.count);
            for (NSUInteger i = 0; i < MIN(placed.count, expected.count); i++) {
                TSPageBoxMark *mark = placed[i];
                // The expected letters, black on white, at the place of the glyphs drawn.
                NSBitmapImageRep *want = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:drawn.pixelsWide pixelsHigh:drawn.pixelsHigh
                    bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                CGContextRef cg = [NSGraphicsContext graphicsContextWithBitmapImageRep:want].CGContext;
                CGContextSetRGBFillColor(cg, 1, 1, 1, 1);
                CGContextFillRect(cg, CGRectMake(0, 0, want.pixelsWide, want.pixelsHigh));
                CGContextScaleCTM(cg, Scale, Scale);
                NSAttributedString *text = [[NSAttributedString alloc] initWithString:expected[i] attributes:@{
                    (id)kCTFontAttributeName: [NSFont systemFontOfSize:9 * found.point weight:NSFontWeightMedium],
                    (id)kCTForegroundColorAttributeName: (id)NSColor.blackColor.CGColor}];
                CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
                CGRect bounds = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
                CGContextSetTextPosition(cg, CGRectGetMinX(mark.glyphs) - CGRectGetMinX(bounds), CGRectGetMinY(mark.glyphs) - CGRectGetMinY(bounds));
                CTLineDraw(line, cg);
                CFRelease(line);
                BOOL (*ink)(NSColor *) = mark.firstBox == kPDFDisplayBoxTrimBox ? Green : mark.firstBox == kPDFDisplayBoxMediaBox ? Magenta : Black;
                NSInteger both = 0, either = 0;
                CGRect around = CGRectInset(mark.glyphs, -2 * found.point, -2 * found.point);
                for (CGFloat y = CGRectGetMinY(around); y < CGRectGetMaxY(around); y += 1 / Scale)
                    for (CGFloat x = CGRectGetMinX(around); x < CGRectGetMaxX(around); x += 1 / Scale) {
                        BOOL is = ink(PixelAt(drawn, probe, NSMakePoint(x, y))), should = Black(PixelAt(want, probe, NSMakePoint(x, y)));
                        if (is && should) both++;
                        if (is || should) either++;
                    }
                CGFloat overlap = either ? (CGFloat)both / either : 0;
                CHECK(either > 10 && overlap > 0.6, "%s: the label %lu drawn is not %s (%.2f of %ld pixels agree)", name, (unsigned long)i,
                      expected[i].UTF8String, overlap, (long)either);
            }
        };
        // The MediaBox alone: its M, without a look at the page dictionary.
        {
            PDFDocument *fresh = [[PDFDocument alloc] initWithURL:url];
            PDFDocument *before = pdf.document;
            pdf.document = fresh;
            NSBitmapImageRep *rep = [probe bitmapImageRepForCachingDisplayInRect:probe.bounds];
            NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            DictionaryReads = 0;
            TSPageBoxPageDictionary = CountedDictionary;
            TSPageBoxLayout *alone = TSPageBoxLayoutPage(pdf, [fresh pageAtIndex:7], probe, context.CGContext, M, CGAffineTransformIdentity,
                                                         NSRectToCGRect(probe.bounds), NSRectToCGRect(probe.bounds), @[]);
            TSPageBoxPageDictionary = TSPageBoxDictionaryOfPage;
            CHECK(DictionaryReads == 0 && alone.marks.count == 1 && [alone.marks.firstObject.text isEqualToString:@"M"],
                  "MediaBox alone: %lu reads of the dictionary, %lu labels", (unsigned long)DictionaryReads, (unsigned long)alone.marks.count);
            pdf.document = before;
        }
        // The view of the letters above the pages, in the clip view of the PDF view, against the letters expected.
        {
            TSPageBoxLabelView *labels = [[TSPageBoxLabelView alloc] initWithFrame:NSZeroRect];
            labels.pdfView = pdf;
            [labels takePlaceInClipView];
            NSClipView *clip = (NSClipView *)labels.superview;
            CHECK(clip && clip == pdf.documentView.enclosingScrollView.contentView, "the view of the letters lies in the clip view");
            struct { NSUInteger index, mask; NSString *text; BOOL (*ink)(NSColor *); } above[] = {
                {0, M | C | B | T | A, @"M·(C·B·T·A)", Magenta},
                {0, T, @"(T)", Green},
            };
            for (size_t k = 0; clip && k < sizeof above / sizeof above[0]; k++) {
                PDFPage *page = [document pageAtIndex:above[k].index];
                pdf.displayBox = kPDFDisplayBoxMediaBox;
                [pdf layoutDocumentView];
                [pdf goToPage:page];
                labels.outlines = above[k].mask;
                [labels followClip];
                NSRect area = clip.bounds;
                NSBitmapImageRep *drawn = [clip bitmapImageRepForCachingDisplayInRect:area];
                [clip cacheDisplayInRect:area toBitmapImageRep:drawn];
                CGFloat scale = drawn.pixelsWide / NSWidth(area);
                NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:drawn];
                CGRect sight = TSPageBoxSight(pdf, labels);
                NSArray<NSValue *> *obstacles = TSPageBoxShownOf(pdf, TSPageBoxPagesNear(pdf), labels, context.CGContext);
                TSPageBoxLayout *found = TSPageBoxLayoutPage(pdf, page, labels, context.CGContext, above[k].mask, CGAffineTransformIdentity,
                                                             CGRectNull, sight, obstacles);
                NSMutableArray<TSPageBoxMark *> *marks = [NSMutableArray array];
                for (TSPageBoxMark *mark in found.marks) if (mark.placed && mark.above) [marks addObject:mark];
                CHECK(marks.count == 1 && [marks.firstObject.text isEqualToString:above[k].text], "page %lu: one label above, %s: %s",
                      (unsigned long)above[k].index + 1, above[k].text.UTF8String, [[marks valueForKey:@"text"] componentsJoinedByString:@" | "].UTF8String);
                if (marks.count != 1) continue;
                NSRect glyphs = [clip convertRect:NSRectFromCGRect(marks.firstObject.glyphs) fromView:labels];
                // A pixel of the clip view's picture, rows from the top, on white where the picture is clear.
                NSColor *(^pixel)(NSBitmapImageRep *, NSPoint) = ^NSColor *(NSBitmapImageRep *rep, NSPoint p) {
                    NSInteger x = (NSInteger)floor((p.x - NSMinX(area)) * scale);
                    NSInteger y = (NSInteger)floor((clip.isFlipped ? p.y - NSMinY(area) : NSMaxY(area) - p.y) * scale);
                    if (x < 0 || y < 0 || x >= rep.pixelsWide || y >= rep.pixelsHigh) return nil;
                    NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                    CGFloat a = c.alphaComponent;
                    return [NSColor colorWithSRGBRed:c.redComponent * a + 1 - a green:c.greenComponent * a + 1 - a blue:c.blueComponent * a + 1 - a alpha:1];
                };
                NSBitmapImageRep *want = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:drawn.pixelsWide pixelsHigh:drawn.pixelsHigh
                    bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                CGContextRef cg = [NSGraphicsContext graphicsContextWithBitmapImageRep:want].CGContext;
                CGContextSetRGBFillColor(cg, 1, 1, 1, 1);
                CGContextFillRect(cg, CGRectMake(0, 0, want.pixelsWide, want.pixelsHigh));
                CGContextScaleCTM(cg, scale, scale);
                NSAttributedString *text = [[NSAttributedString alloc] initWithString:above[k].text attributes:@{
                    (id)kCTFontAttributeName: [NSFont systemFontOfSize:9 * found.point weight:NSFontWeightMedium],
                    (id)kCTForegroundColorAttributeName: (id)NSColor.blackColor.CGColor}];
                CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
                CGRect bounds = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
                // The bitmap counts from its bottom: the bottom of the glyphs, measured from the bottom of the area.
                CGFloat bottom = clip.isFlipped ? NSMaxY(area) - NSMaxY(glyphs) : NSMinY(glyphs) - NSMinY(area);
                CGContextSetTextPosition(cg, NSMinX(glyphs) - NSMinX(area) - CGRectGetMinX(bounds), bottom - CGRectGetMinY(bounds));
                CTLineDraw(line, cg);
                CFRelease(line);
                NSInteger both = 0, either = 0;
                NSRect around = NSInsetRect(glyphs, -2, -2);
                for (CGFloat y = NSMinY(around); y < NSMaxY(around); y += 1 / scale)
                    for (CGFloat x = NSMinX(around); x < NSMaxX(around); x += 1 / scale) {
                        BOOL is = above[k].ink(pixel(drawn, NSMakePoint(x, y))), should = Black(pixel(want, NSMakePoint(x, y)));
                        if (is && should) both++;
                        if (is || should) either++;
                    }
                CGFloat overlap = either ? (CGFloat)both / either : 0;
                CHECK(either > 10 && overlap > 0.6, "the view above the pages: %s drawn as expected (%.2f of %ld pixels agree)",
                      above[k].text.UTF8String, overlap, (long)either);
            }
            [labels removeFromSuperview];
        }
        glyphsMatch(11, C | T, CGAffineTransformIdentity, @[@"C·T"], "screen, CropBox and TrimBox together");
        glyphsMatch(0, T, CGAffineTransformIdentity, @[@"(T)"], "screen, a TrimBox stood in for");
        {
            NSRect crop = boxOf(11, kPDFDisplayBoxCropBox);
            NSPoint top = NSMakePoint(NSMidX(crop), NSMaxY(crop));
            CGAffineTransform four = CGAffineTransformMake(4, 0, 0, 4, NSMidX(probe.bounds) - 4 * top.x, NSMidY(probe.bounds) - 4 * top.y);
            glyphsMatch(11, C | T, four, @[@"C", @"T"], "lens four times as large");
        }
        // The M of the MediaBox shown, above the page in magenta.
        NSBitmapImageRep *mediaLetter = render(0, kPDFDisplayBoxMediaBox, M, NO);
        BOOL magentaAbove = NO;
        for (CGFloat y = NSMaxY(shown) + 1; y < NSMaxY(shown) + 12; y += 0.5)
            for (CGFloat x = NSMidX(shown) - 4; x <= NSMidX(shown) + 4; x += 0.5) magentaAbove |= Magenta(PixelAt(mediaLetter, probe, NSMakePoint(x, y)));
        CHECK(magentaAbove, "the M of the MediaBox above the page");
        // The letters of a TrimBox stood in for, in parentheses: wider than the T alone.
        NSBitmapImageRep *standIn = render(0, kPDFDisplayBoxMediaBox, T, YES);
        CGFloat bracketed = 0;
        {
            CGFloat y = NSMaxY(shown) - 0.5, middle = NSMidX(shown), left = middle - 30, right = middle + 30;
            BOOL (^lineAt)(CGFloat) = ^BOOL(CGFloat x) {
                // A dotted line: green somewhere within three points.
                for (CGFloat d = 0; d < 3; d += 0.25) if (Green(PixelAt(standIn, probe, NSMakePoint(x + d, y)))) return YES;
                return NO;
            };
            while (left < middle && lineAt(left)) left += 0.25;
            while (right > middle && lineAt(right - 3)) right -= 0.25;
            bracketed = right - left;
        }
        CHECK(bracketed > 14, "the cut under (T) is wider than under a letter: %.1f", bracketed);

        // One page at a time: the pages not shown add no letters (PDFKit places them where the page shown is).
        pdf.displayMode = kPDFDisplaySinglePage;
        [pdf layoutDocumentView];
        [pdf goToPage:[document pageAtIndex:0]];
        NSArray<PDFPage *> *near = TSPageBoxPagesNear(pdf);
        CHECK(near.count == 1 && near.firstObject == [document pageAtIndex:0], "single page: only the page shown (%lu pages)", (unsigned long)near.count);
        pdf.displayMode = kPDFDisplaySinglePageContinuous;
        [pdf layoutDocumentView];
        [pdf goToPage:[document pageAtIndex:4]];
        [pdf.documentView layoutSubtreeIfNeeded];
        [probe cacheDisplayInRect:probe.bounds toBitmapImageRep:[probe bitmapImageRepForCachingDisplayInRect:probe.bounds]];
        // Continuous pages: the pages in sight and two before and after them, within the document.
        NSInteger first = NSIntegerMax, last = -1;
        for (PDFPage *page in pdf.visiblePages) {
            NSInteger index = (NSInteger)[document indexForPage:page];
            first = MIN(first, index);
            last = MAX(last, index);
        }
        NSMutableArray<PDFPage *> *expected = [NSMutableArray array];
        for (NSInteger i = MAX(0, first - 2); last >= 0 && i <= MIN((NSInteger)document.pageCount - 1, last + 2); i++)
            [expected addObject:[document pageAtIndex:(NSUInteger)i]];
        NSArray<PDFPage *> *continuous = TSPageBoxPagesNear(pdf);
        CHECK(last >= 0 && expected.count > pdf.visiblePages.count && [continuous isEqualToArray:expected],
              "continuous pages: pages %ld to %ld in sight, %lu near, not %lu", (long)first + 1, (long)last + 1,
              (unsigned long)continuous.count, (unsigned long)expected.count);
        if (failures) return 1;
        printf("PASS: written boxes (inherited CropBox, broken values, asked again), solid and dotted lines, letters of every outline with parentheses and M, settled again in a lens, above and inside, cuts, shared labels, edges out of sight, menu samples\n");
    }
    return 0;
}
'''

PDF = r'''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R 5 0 R 6 0 R 9 0 R 10 0 R 11 0 R 12 0 R 13 0 R 16 0 R 17 0 R 18 0 R] /Count 13 /MediaBox [0 0 400 500] >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /Contents 4 0 R >> endobj
4 0 obj << /Length 0 >> stream
endstream endobj
5 0 obj << /Type /Page /Parent 2 0 R /TrimBox [40 40 360 460] /Contents 4 0 R >> endobj
6 0 obj << /Type /Pages /Parent 2 0 R /Kids [7 0 R 8 0 R] /Count 2 /CropBox [10 10 390 490] /BleedBox [5 5 395 495] >> endobj
7 0 obj << /Type /Page /Parent 6 0 R /Contents 4 0 R >> endobj
8 0 obj << /Type /Page /Parent 6 0 R /CropBox [1 2 3] /Contents 4 0 R >> endobj
9 0 obj << /Type /Page /Parent 2 0 R /CropBox [0 0 400 500] /Contents 4 0 R >> endobj
10 0 obj << /Type /Page /Parent 2 0 R /TrimBox [40 40 360 460 0] /Contents 4 0 R >> endobj
11 0 obj << /Type /Page /Parent 2 0 R /TrimBox [500 600 700 800] /Contents 4 0 R >> endobj
12 0 obj << /Type /Page /Parent 2 0 R /CropBox [10 10 390 490] /TrimBox [40 40 360 460] /ArtBox [40 40 360 460] /Contents 4 0 R >> endobj
13 0 obj << /Type /Pages /Parent 2 0 R /Kids [14 0 R 15 0 R] /Count 2 >> endobj
14 0 obj << /Type /Page /Parent 13 0 R /ArtBox [80 120 320 380] /Contents 4 0 R >> endobj
15 0 obj << /Type /Page /Parent 13 0 R /MediaBox [0 0 200 300] /CropBox [20 30 180 270] /BleedBox [10 20 190 280] /Contents 4 0 R >> endobj
16 0 obj << /Type /Page /Parent 2 0 R /TrimBox [40 40 360 460] /ArtBox [60 100 340 460] /Contents 4 0 R >> endobj
17 0 obj << /Type /Page /Parent 2 0 R /CropBox [10 10 390 490] /TrimBox [10 10 390.2 490] /Contents 4 0 R >> endobj
18 0 obj << /Type /Page /Parent 2 0 R /CropBox [500 600 700 800] /Contents 4 0 R >> endobj
trailer << /Root 1 0 R /Size 19 >>
%%EOF
'''

def with_xref(text):
    """The PDF with its cross-reference table, so that no reader has to repair it."""
    body = text.split('trailer')[0].encode('latin1')
    offsets = {}
    for m in re.finditer(rb'(?m)^(\d+) 0 obj', body):
        offsets[int(m.group(1))] = m.start()
    count = max(offsets) + 1
    xref = b'xref\n0 %d\n0000000000 65535 f \n' % count
    for n in range(1, count):
        xref += b'%010d 00000 n \n' % offsets[n]
    return body + xref + b'trailer << /Root 1 0 R /Size %d >>\nstartxref\n%d\n%%%%EOF\n' % (count, len(body))

def run(mutation=None):
    text = code
    if mutation:
        old, new = MUTATIONS[mutation]
        assert text.count(old) == 1, (mutation, text.count(old))
        text = text.replace(old, new)
    with tempfile.TemporaryDirectory() as temp:
        temp = Path(temp)
        (temp / 'probe.m').write_text(PROGRAM.replace('CODE', text), encoding='utf-8')
        (temp / 'boxes.pdf').write_bytes(with_xref(PDF))
        built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-I', str(preview), '-framework', 'Cocoa', '-framework', 'Quartz',
                                '-framework', 'CoreText', str(temp / 'probe.m'), '-o', str(temp / 'probe')], capture_output=True, text=True)
        if built.returncode:
            sys.exit('ERROR: the probe did not compile:\n' + built.stderr)
        result = subprocess.run([str(temp / 'probe'), str(temp / 'boxes.pdf')], capture_output=True, text=True, timeout=120)
        return result.returncode, result.stdout + result.stderr

parser = argparse.ArgumentParser()
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
if args.mutation:
    code_, out = run(args.mutation)
    print(out.strip())
    sys.exit(code_)
status, out = run()
print(out.strip())
if status:
    sys.exit(1)
missed = []
for name in MUTATIONS:
    status, out = run(name)
    if status == 0:
        missed.append(name)
    else:
        print('PASS: detected mutation %s: %s' % (name, next((l for l in out.splitlines() if l.startswith('FAIL')), out.strip()[:120])))
if missed:
    sys.exit('FAIL: mutations not detected: ' + ', '.join(missed))
