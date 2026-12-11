#!/usr/bin/env python3
"""Preview › Page Box: the outlines of the boxes and the pages printed in the box shown.

A probe compiles the drawing and printing functions of TSPreviewPageBox.m with
TSPageBoxGeometry.h, shows a PDF whose five boxes differ in a PDFView of a window that is
never put on screen, and checks:
- the effective box: the box on the MediaBox, and PDFKit's stand-in for a box not defined;
- the outlines drawn by TSPageBoxStrokeOutlines into a bitmap of the view: each box in its
  color, one line inside the box, cut to the box shown (the MediaBox line is gone when the
  CropBox is shown), CropBox white on dark ground;
- TSPageBoxPrepareForPrinting: each page's CropBox becomes its effective box, taken from that
  page. (For a box PDFKit does not define, or one off the MediaBox, PDFKit's own bounds are already
  the effective box, so no mutation can tell TSPageBoxEffectiveBounds from boundsForBox: there.)
Each mutation must make the probe fail.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
preview = root / 'Sources/Preview'
source = (preview / 'TSPreviewPageBox.m').read_text(encoding='utf-8')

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
    function(source, 'NSString *TSPageBoxLetter('),
    function(source, 'NSString *TSPageBoxLettersOf('),
    # The boxes a page writes, the layout of the outlines and letters, and their drawing.
    source[source.index('// Rounds a rectangle of the current context'):source.index('// Whether the ground around the pages is dark')],
    function(source, 'static CGRect TSPageBoxSight('),
    function(source, 'void TSPageBoxStrokeOutlines('),
    function(source, 'void TSPageBoxPrepareForPrinting('),
]
code = '\n\n'.join(parts)

MUTATIONS = {
    'no-clip': ('    CGContextClipToRect(cg, shown);\n', ''),
    'line-outside': ('CGRectInset(outline, point / 2, point / 2)', 'CGRectInset(outline, -point / 2, -point / 2)'),
    'trim-red': ('case kPDFDisplayBoxTrimBox: return TSPageBoxColor(0x00, 0xA0, 0x00);', 'case kPDFDisplayBoxTrimBox: return TSPageBoxColor(0xE0, 0x00, 0x00);'),
    'crop-black-on-dark': ('darkGround ? TSPageBoxColor(0xFF, 0xFF, 0xFF) : TSPageBoxColor(0, 0, 0)', 'TSPageBoxColor(0, 0, 0)'),
    'print-skips-pages': ('for (NSUInteger i = 0; i < document.pageCount; i++)', 'for (NSUInteger i = 0; i < MIN(document.pageCount, 1); i++)'),
}

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import "TSPageBoxGeometry.h"
static inline NSUInteger TSPageBoxOutlineBit(PDFDisplayBox box) { return (NSUInteger)1 << (NSUInteger)box; }
CODE
static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

// The pixel of the view's bitmap at a point of the page, read after the outlines are drawn.
@interface Probe : NSView
@property (strong) PDFView *pdf;
@property NSUInteger mask;
@property BOOL dark;
@end
@implementation Probe
- (BOOL)isFlipped { return NO; }
- (void)drawRect:(NSRect)rect
{
    [NSColor.grayColor set];
    NSRectFill(self.bounds);
    PDFPage *page = [self.pdf.document pageAtIndex:0];
    TSPageBoxStrokeOutlines(self.pdf, page, self, self.mask, self.dark, CGAffineTransformIdentity, self.bounds);
}
@end

static NSColor *PixelAt(NSBitmapImageRep *rep, NSView *view, NSPoint point)
{
    CGFloat scale = rep.pixelsWide / NSWidth(view.bounds);
    NSInteger x = (NSInteger)floor(point.x * scale), y = (NSInteger)floor((NSHeight(view.bounds) - point.y) * scale);
    if (x < 0 || y < 0 || x >= rep.pixelsWide || y >= rep.pixelsHigh) return nil;
    return [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
}

// Whether the color is nearer to r g b than to any other color that can be seen there: the five
// outline colors, white and black, and the gray around the page (the bitmap's color space and
// a line on a pixel boundary shift the components a little).
static BOOL Near(NSColor *color, CGFloat r, CGFloat g, CGFloat b)
{
    if (!color) return NO;
    static const CGFloat palette[][3] = {
        {0xE0 / 255.0, 0, 0xE0 / 255.0}, {0, 0, 0}, {0, 0, 0xE0 / 255.0}, {0, 0xA0 / 255.0, 0}, {0xE0 / 255.0, 0, 0},
        {1, 1, 1}, {0.5, 0.5, 0.5},
    };
    CGFloat c[3] = {color.redComponent, color.greenComponent, color.blueComponent};
    CGFloat best = INFINITY, mine = 0;
    for (size_t i = 0; i < sizeof palette / sizeof palette[0]; i++) {
        CGFloat d = 0;
        for (int k = 0; k < 3; k++) d += (c[k] - palette[i][k]) * (c[k] - palette[i][k]);
        if (d < best) best = d;
    }
    CGFloat t[3] = {r, g, b};
    for (int k = 0; k < 3; k++) mine += (c[k] - t[k]) * (c[k] - t[k]);
    return mine <= best + 1e-9 && mine < 0.15;
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        PDFDocument *document = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:@(argv[1])]];
        PDFPage *page = [document pageAtIndex:0];
        // MediaBox 0 0 400 500, CropBox 10 10 390 490, BleedBox 30 30 370 470, TrimBox 40 40 360 460,
        // ArtBox 80 120 320 380; page 2: TrimBox 60 50 300 450, no ArtBox; BleedBox of page 3 off the MediaBox.
        CHECK(NSEqualRects(TSPageBoxEffectiveBounds(page, kPDFDisplayBoxTrimBox), NSMakeRect(40, 40, 320, 420)), "TrimBox of page 1");
        PDFPage *second = [document pageAtIndex:1];
        CHECK(NSEqualRects(TSPageBoxEffectiveBounds(second, kPDFDisplayBoxArtBox), [second boundsForBox:kPDFDisplayBoxCropBox]),
              "an ArtBox not defined is the CropBox");
        PDFPage *third = [document pageAtIndex:2];
        CHECK(NSEqualRects(TSPageBoxEffectiveBounds(third, kPDFDisplayBoxBleedBox), NSMakeRect(0, 0, 400, 500)),
              "a BleedBox larger than the MediaBox is cut to it: %s", NSStringFromRect(TSPageBoxEffectiveBounds(third, kPDFDisplayBoxBleedBox)).UTF8String);

        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 700) styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered defer:NO];
        PDFView *pdf = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 600, 700)];
        pdf.displayMode = kPDFDisplaySinglePage;
        pdf.autoScales = NO;
        [window.contentView addSubview:pdf];
        pdf.document = document;
        pdf.scaleFactor = 1;
        Probe *probe = [[Probe alloc] initWithFrame:pdf.bounds];
        probe.pdf = pdf;
        [window.contentView addSubview:probe positioned:NSWindowAbove relativeTo:pdf];
        NSBitmapImageRep *(^render)(PDFDisplayBox, NSUInteger, BOOL) = ^NSBitmapImageRep *(PDFDisplayBox box, NSUInteger mask, BOOL dark) {
            pdf.displayBox = box;
            [pdf layoutDocumentView];
            [pdf goToPage:page];
            probe.mask = mask;
            probe.dark = dark;
            NSBitmapImageRep *rep = [probe bitmapImageRepForCachingDisplayInRect:probe.bounds];
            [probe cacheDisplayInRect:probe.bounds toBitmapImageRep:rep];
            return rep;
        };
        // A point just inside the left edge of a box, half way up, in the probe.
        NSPoint (^inside)(PDFDisplayBox, CGFloat) = ^NSPoint(PDFDisplayBox box, CGFloat offset) {
            NSRect shown = [pdf convertRect:TSPageBoxEffectiveBounds(page, box) fromPage:page];
            return [probe convertPoint:NSMakePoint(NSMinX(shown) + offset, NSMidY(shown)) fromView:pdf];
        };
        NSUInteger all = 0x1F;
        NSBitmapImageRep *media = render(kPDFDisplayBoxMediaBox, all, NO);
        struct { PDFDisplayBox box; CGFloat r, g, b; const char *name; } colors[] = {
            {kPDFDisplayBoxMediaBox, 0xE0 / 255.0, 0, 0xE0 / 255.0, "MediaBox magenta"},
            {kPDFDisplayBoxCropBox, 0, 0, 0, "CropBox black"},
            {kPDFDisplayBoxBleedBox, 0, 0, 0xE0 / 255.0, "BleedBox blue"},
            {kPDFDisplayBoxTrimBox, 0, 0xA0 / 255.0, 0, "TrimBox green"},
            {kPDFDisplayBoxArtBox, 0xE0 / 255.0, 0, 0, "ArtBox red"},
        };
        for (int i = 0; i < 5; i++) {
            NSColor *on = PixelAt(media, probe, inside(colors[i].box, 0.5));
            CHECK(Near(on, colors[i].r, colors[i].g, colors[i].b), "%s just inside its box, MediaBox shown: %s", colors[i].name, on.description.UTF8String);
            NSColor *before = PixelAt(media, probe, inside(colors[i].box, -0.5));
            CHECK(!Near(before, colors[i].r, colors[i].g, colors[i].b), "%s does not run outside its box", colors[i].name);
        }
        NSBitmapImageRep *one = render(kPDFDisplayBoxMediaBox, TSPageBoxOutlineBit(kPDFDisplayBoxTrimBox), NO);
        CHECK(Near(PixelAt(one, probe, inside(kPDFDisplayBoxTrimBox, 0.5)), 0, 0xA0 / 255.0, 0), "TrimBox alone");
        CHECK(!Near(PixelAt(one, probe, inside(kPDFDisplayBoxArtBox, 0.5)), 0xE0 / 255.0, 0, 0), "ArtBox off is not drawn");
        NSBitmapImageRep *crop = render(kPDFDisplayBoxCropBox, all, NO);
        NSRect cropShown = [probe convertRect:[pdf convertRect:TSPageBoxEffectiveBounds(page, kPDFDisplayBoxCropBox) fromPage:page] fromView:pdf];
        // The MediaBox lies 10 points (at scale 1) outside the CropBox; its line would be just inside it.
        NSColor *outside = PixelAt(crop, probe, NSMakePoint(NSMinX(cropShown) - 9.5, NSMidY(cropShown)));
        CHECK(!Near(outside, 0xE0 / 255.0, 0, 0xE0 / 255.0), "the MediaBox line is cut off when the CropBox is shown");
        CHECK(Near(PixelAt(crop, probe, inside(kPDFDisplayBoxCropBox, 0.5)), 0, 0, 0), "the CropBox line at the edge of the CropBox shown");
        NSBitmapImageRep *dark = render(kPDFDisplayBoxMediaBox, TSPageBoxOutlineBit(kPDFDisplayBoxCropBox), YES);
        CHECK(Near(PixelAt(dark, probe, inside(kPDFDisplayBoxCropBox, 0.5)), 1, 1, 1), "CropBox white on dark ground");

        // Printing: a copy of the document, as printing opens one.
        PDFDocument *print = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:@(argv[1])]];
        TSPageBoxPrepareForPrinting(print, kPDFDisplayBoxTrimBox);
        for (NSUInteger i = 0; i < print.pageCount; i++) {
            PDFPage *p = [print pageAtIndex:i];
            CHECK(NSEqualRects([p boundsForBox:kPDFDisplayBoxCropBox], TSPageBoxEffectiveBounds([document pageAtIndex:i], kPDFDisplayBoxTrimBox)),
                  "page %lu prints its own TrimBox: %s", (unsigned long)i + 1, NSStringFromRect([p boundsForBox:kPDFDisplayBoxCropBox]).UTF8String);
        }
        PDFDocument *bleed = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:@(argv[1])]];
        TSPageBoxPrepareForPrinting(bleed, kPDFDisplayBoxBleedBox);
        CHECK(NSEqualRects([[bleed pageAtIndex:2] boundsForBox:kPDFDisplayBoxCropBox], NSMakeRect(0, 0, 400, 500)),
              "a BleedBox off the MediaBox prints on the MediaBox");
        if (failures) return 1;
        printf("PASS: outlines in five colors inside their boxes, cut to the box shown, white CropBox on dark ground; printing in the box shown\n");
    }
    return 0;
}
'''

PDF = r'''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R 5 0 R 6 0 R] /Count 3 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /CropBox [10 10 390 490] /BleedBox [30 30 370 470] /TrimBox [40 40 360 460] /ArtBox [80 120 320 380] /Contents 4 0 R >> endobj
4 0 obj << /Length 0 >> stream
endstream endobj
5 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /CropBox [10 10 390 490] /TrimBox [60 50 300 450] /Contents 4 0 R >> endobj
6 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /BleedBox [-20 -20 420 520] /Contents 4 0 R >> endobj
trailer << /Root 1 0 R /Size 7 >>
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
                                str(temp / 'probe.m'), '-o', str(temp / 'probe')], capture_output=True, text=True)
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
