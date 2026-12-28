#!/usr/bin/env python3
"""Link popups show the box of the pages the Preview shows (Preview › Page Box).

A probe compiles TSLinkPreviewView.m with a PDF whose pages are red with a green TrimBox
(page 1: CropBox 10 10 390 490, TrimBox 40 40 360 460; page 2: TrimBox 60 50 300 450), and checks:
- TSLinkPreviewPageGeometryInBox gives the box's size and maps its top left corner to the top
  left corner of the image;
- a popup made in TrimBox draws only the TrimBox (all green), also in the magnifying glass;
- showBox: keeps the point of the page at the top left corner of the part in view, and the
  size of that part; a point outside the new box goes to the nearest point inside it;
- a popup of two pages made in TrimBox keeps that point when it switches box, with both pages;
- a popup kept for the next launch in TrimBox comes back, as popups always do, in CropBox at
  the same point of the page; above a page whose CropBox is a strip 5 points high, where the
  corners leave no place with a pixel of the strip, it goes where most of the strip shows.
Each mutation must make the probe fail.
"""
import argparse, re, subprocess, sys, tempfile
from pathlib import Path
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
view_source = (root / 'Sources/Preview/TSLinkPreviewView.m').read_text(encoding='utf-8')

MUTATIONS = {
    'image-crop': ('TSLinkPreviewImageInBox(_pages[0], box, size)', 'TSLinkPreviewImageInBox(_pages[0], kPDFDisplayBoxCropBox, size)'),
    'magnifier-crop': ('CGContextConcatCTM(cg, CGPDFPageGetDrawingTransform(reference, (CGPDFBox)_box, rect, 0, true));',
                       'CGContextConcatCTM(cg, CGPDFPageGetDrawingTransform(reference, kCGPDFCropBox, rect, 0, true));'),
    'init-crop': ('_transforms[_pageCount] = CGPDFPageGetDrawingTransform(reference, (CGPDFBox)_box, NSRectToCGRect(rect), 0, true);',
                  '_transforms[_pageCount] = CGPDFPageGetDrawingTransform(reference, kCGPDFCropBox, NSRectToCGRect(rect), 0, true);'),
    'no-clamp': ('    moved.x = TSLinkPreviewClamp(moved.x, NSMinX(rects[anchor]), NSMaxX(rects[anchor]));\n'
                 '    moved.y = TSLinkPreviewClamp(moved.y, NSMinY(rects[anchor]), NSMaxY(rects[anchor]));\n', ''),
    'no-stretch': ('for (NSInteger way = 0; way < 2; way++)', 'for (NSInteger way = 0; way < 0; way++)'),
    'coarse-area': ('return straight + over(NSMinX(drawn), straightFrom, 2048) + over(straightTo, NSMaxX(drawn), 2048);', 'return over(NSMinX(drawn), NSMaxX(drawn), 64);'),
    'no-middle': ('                @(TSLinkPreviewClamp(NSMidX(page) - NSWidth(part) / 2, 0, maxX)), nil];', '                nil];'),
    'edge-only': ('        CGFloat inset = TSLinkPreviewCornerRadius * perUnit + edge;', '        CGFloat inset = edge;'),
    'encode-as-shown': ('    if (_box != kPDFDisplayBoxCropBox) {\n        CGAffineTransform transforms', '    if (NO) {\n        CGAffineTransform transforms'),
}

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TestAppKitIsolation.h"
#import "TSLinkPreviewGeometry.h"
#import "TSLinkPreviewView.h"
#import "TSMagnifyingGlass.h"
static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

// The share of the popup's pixels, inside its rounded edge, that are red (outside the TrimBox).
static double RedShare(NSView *view, BOOL glass)
{
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)NSWidth(view.bounds)
        pixelsHigh:(NSInteger)NSHeight(view.bounds) bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (glass) [(id<TSMagnifyingGlassContent>)view drawForMagnifyingGlass]; else [view drawRect:view.bounds];
    [NSGraphicsContext restoreGraphicsState];
    NSInteger red = 0, all = 0;
    for (NSInteger y = 10; y < rep.pixelsHigh - 10; y++)
        for (NSInteger x = 10; x < rep.pixelsWide - 10; x++) {
            NSColor *c = [rep colorAtX:x y:y];
            all++;
            if (c.redComponent > 0.6 && c.greenComponent < 0.4) red++;
        }
    return all ? (double)red / all : 1;
}

// The point of the page at the top left corner of the part in view, for a popup of one page.
static NSPoint CornerOnPage(TSLinkPreviewView *popup, PDFPage *page)
{
    NSSize size; CGAffineTransform transform;
    TSLinkPreviewPageGeometryInBox(page, popup.displayBox, &size, &transform);
    return NSPointFromCGPoint(CGPointApplyAffineTransform(CGPointMake(NSMinX(popup.source), NSMaxY(popup.source)),
                                                          CGAffineTransformInvert(transform)));
}

static TSLinkPreviewView *Popup(PDFPage *page, PDFDisplayBox box, NSRect source, NSView *superview)
{
    NSSize size; CGAffineTransform transform;
    TSLinkPreviewPageGeometryInBox(page, box, &size, &transform);
    TSLinkPreviewView *popup = [[TSLinkPreviewView alloc] initWithFrame:NSMakeRect(20, 20, 200, 150)
        image:TSLinkPreviewImageInBox(page, box, size) source:source pageSize:size page:page transform:transform box:box];
    [superview addSubview:popup];
    return popup;
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        PDFDocument *document = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:@(argv[1])]];
        PDFPage *page = [document pageAtIndex:0], *second = [document pageAtIndex:1];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 400) styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered defer:NO];
        NSView *superview = window.contentView;

        NSSize size; CGAffineTransform transform;
        CHECK(TSLinkPreviewPageGeometryInBox(page, kPDFDisplayBoxTrimBox, &size, &transform) && NSEqualSizes(size, NSMakeSize(320, 420)),
              "the TrimBox of page 1 is 320 by 420: %s", NSStringFromSize(size).UTF8String);
        CGPoint corner = CGPointApplyAffineTransform(CGPointMake(40, 460), transform);
        CHECK(fabs(corner.x) < 0.01 && fabs(corner.y - 420) < 0.01, "the top left of the TrimBox is the top left of the image");

        // In TrimBox the popup shows no red, in its picture and in the glass; in CropBox it does.
        TSLinkPreviewView *trim = Popup(page, kPDFDisplayBoxTrimBox, NSMakeRect(0, 270, 200, 150), superview);
        CHECK(RedShare(trim, NO) < 0.01, "a popup in TrimBox shows only the TrimBox: red %.3f", RedShare(trim, NO));
        CHECK(RedShare(trim, YES) < 0.01, "the glass shows a popup in TrimBox in TrimBox: red %.3f", RedShare(trim, YES));
        TSLinkPreviewView *crop = Popup(page, kPDFDisplayBoxCropBox, NSMakeRect(0, 280, 200, 200), superview);
        CHECK(RedShare(crop, NO) > 0.02, "Fixture: a popup in CropBox at its corner shows red");

        // Switching box keeps the point at the top left of the part in view and the part's size.
        TSLinkPreviewView *inside = Popup(page, kPDFDisplayBoxCropBox, NSMakeRect(80, 200, 200, 150), superview);
        NSPoint before = CornerOnPage(inside, page);
        NSSize part = inside.source.size;
        [inside showBox:kPDFDisplayBoxTrimBox];
        NSPoint after = CornerOnPage(inside, page);
        CHECK(inside.displayBox == kPDFDisplayBoxTrimBox, "showBox: changes the box");
        CHECK(hypot(after.x - before.x, after.y - before.y) < 0.01, "the corner stays at the same point of the page: %s -> %s",
              NSStringFromPoint(before).UTF8String, NSStringFromPoint(after).UTF8String);
        CHECK(NSEqualSizes(inside.source.size, part), "the part in view keeps its size");
        CHECK(RedShare(inside, NO) < 0.01, "after showBox: the popup shows only the TrimBox: red %.3f", RedShare(inside, NO));
        [inside showBox:kPDFDisplayBoxCropBox];
        after = CornerOnPage(inside, page);
        CHECK(hypot(after.x - before.x, after.y - before.y) < 0.01, "and back in CropBox");

        // A corner outside the TrimBox goes to the nearest point inside it.
        TSLinkPreviewView *outside = Popup(page, kPDFDisplayBoxCropBox, NSMakeRect(0, 330, 200, 150), superview);
        before = CornerOnPage(outside, page);
        CHECK(before.x < 40 && before.y > 460, "Fixture: the corner is outside the TrimBox: %s", NSStringFromPoint(before).UTF8String);
        [outside showBox:kPDFDisplayBoxTrimBox];
        after = CornerOnPage(outside, page);
        CHECK(hypot(after.x - 40, after.y - 460) < 0.01, "the corner goes to the corner of the TrimBox: %s", NSStringFromPoint(after).UTF8String);
        CHECK(RedShare(outside, NO) < 0.01, "and the popup shows only the TrimBox: red %.3f", RedShare(outside, NO));

        // A popup made in TrimBox goes to CropBox from the same point.
        TSLinkPreviewView *made = Popup(page, kPDFDisplayBoxTrimBox, NSMakeRect(60, 150, 200, 150), superview);
        before = CornerOnPage(made, page);
        [made showBox:kPDFDisplayBoxCropBox];
        after = CornerOnPage(made, page);
        CHECK(hypot(after.x - before.x, after.y - before.y) < 0.01, "a popup made in TrimBox keeps its corner in CropBox: %s -> %s",
              NSStringFromPoint(before).UTF8String, NSStringFromPoint(after).UTF8String);

        // Two pages, made in TrimBox: both in the new box, and the point of the first page at the corner kept.
        NSRect (^strip)(PDFDisplayBox, NSRect *) = ^NSRect(PDFDisplayBox box, NSRect *rects) {
            NSSize first, next; CGAffineTransform t1, t2;
            TSLinkPreviewPageGeometryInBox(page, box, &first, &t1);
            TSLinkPreviewPageGeometryInBox(second, box, &next, &t2);
            return (NSRect){NSZeroPoint, TSLinkPreviewStrip(first, next, &rects[0], &rects[1])};
        };
        NSPoint (^stripCorner)(TSLinkPreviewView *) = ^NSPoint(TSLinkPreviewView *popup) {
            NSRect rects[2];
            strip(popup.displayBox, rects);
            CGAffineTransform t = CGPDFPageGetDrawingTransform(page.pageRef, (CGPDFBox)popup.displayBox, NSRectToCGRect(rects[0]), 0, true);
            return NSPointFromCGPoint(CGPointApplyAffineTransform(CGPointMake(NSMinX(popup.source), NSMaxY(popup.source)), CGAffineTransformInvert(t)));
        };
        NSRect rects[2];
        NSRect whole = strip(kPDFDisplayBoxTrimBox, rects);
        TSLinkPreviewView *two = [[TSLinkPreviewView alloc] initWithFrame:NSMakeRect(20, 20, 200, 150)
            image:TSLinkPreviewStripImageInBox(@[page, second], rects, whole.size, kPDFDisplayBoxTrimBox)
            source:NSMakeRect(60, NSMaxY(rects[0]) - 200, 200, 150) pageSize:whole.size pages:@[page, second] pageRects:rects box:kPDFDisplayBoxTrimBox];
        [superview addSubview:two];
        CHECK(RedShare(two, NO) < 0.01, "a popup of two pages in TrimBox shows only the TrimBox: red %.3f", RedShare(two, NO));
        before = stripCorner(two);
        [two showBox:kPDFDisplayBoxCropBox];
        after = stripCorner(two);
        CHECK(two.displayBox == kPDFDisplayBoxCropBox && two.shownPages.count == 2, "a popup of two pages keeps both");
        CHECK(hypot(after.x - before.x, after.y - before.y) < 0.01, "a popup of two pages keeps its corner: %s -> %s",
              NSStringFromPoint(before).UTF8String, NSStringFromPoint(after).UTF8String);
        [two showBox:kPDFDisplayBoxTrimBox];
        CHECK(RedShare(two, NO) < 0.01, "and back in TrimBox both pages show only it: red %.3f", RedShare(two, NO));

        // In a strip the narrower page lies between gray margins: a corner left of its TrimBox goes to
        // the edge of the TrimBox, not into the margin.
        NSRect cropRects[2];
        NSRect cropWhole = strip(kPDFDisplayBoxCropBox, cropRects);
        TSLinkPreviewView *margin = [[TSLinkPreviewView alloc] initWithFrame:NSMakeRect(20, 20, 200, 150)
            image:TSLinkPreviewStripImageInBox(@[page, second], cropRects, cropWhole.size, kPDFDisplayBoxCropBox)
            source:NSMakeRect(NSMinX(cropRects[1]) + 20, NSMaxY(cropRects[1]) - 200, 200, 150) pageSize:cropWhole.size
            pages:@[page, second] pageRects:cropRects box:kPDFDisplayBoxCropBox];
        [superview addSubview:margin];
        [margin showBox:kPDFDisplayBoxTrimBox];
        NSRect trimRects[2];
        strip(kPDFDisplayBoxTrimBox, trimRects);
        CGAffineTransform t = CGPDFPageGetDrawingTransform(second.pageRef, kCGPDFTrimBox, NSRectToCGRect(trimRects[1]), 0, true);
        NSPoint onSecond = NSPointFromCGPoint(CGPointApplyAffineTransform(CGPointMake(NSMinX(margin.source), NSMaxY(margin.source)), CGAffineTransformInvert(t)));
        CHECK(fabs(onSecond.x - 60) < 0.01, "a corner left of the TrimBox of the narrower page goes to its edge, not into the margin: %s",
              NSStringFromPoint(onSecond).UTF8String);

        // Kept for the next launch in TrimBox, back in CropBox at the same point.
        TSLinkPreviewView *kept = Popup(page, kPDFDisplayBoxCropBox, NSMakeRect(80, 200, 200, 150), superview);
        [kept showBox:kPDFDisplayBoxTrimBox];
        before = CornerOnPage(kept, page);
        NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
        [kept encodeContentWithCoder:archiver prefix:@"Popup"];
        [archiver finishEncoding];
        NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:NULL];
        unarchiver.requiresSecureCoding = NO;
        TSLinkPreviewView *back = [TSLinkPreviewView linkPreviewWithCoder:unarchiver prefix:@"Popup" document:document frame:NSMakeRect(20, 20, 200, 150)];
        CHECK(back && back.displayBox == kPDFDisplayBoxCropBox, "the popup comes back in CropBox");
        after = back ? CornerOnPage(back, page) : NSZeroPoint;
        CHECK(hypot(after.x - before.x, after.y - before.y) < 0.01 && NSEqualSizes(back.source.size, kept.source.size),
              "it comes back at the same point of the page: %s -> %s", NSStringFromPoint(before).UTF8String, NSStringFromPoint(after).UTF8String);
        // A page whose CropBox is a strip 5 points high above the next page, kept from TrimBox: the
        // popup back in CropBox, from the place where its left top corner was.
        TSLinkPreviewView *(^keptStrip)(NSUInteger, NSRect *) = ^TSLinkPreviewView *(NSUInteger first, NSRect *cropRect) {
            PDFPage *strip3 = [document pageAtIndex:first], *strip4 = [document pageAtIndex:first + 1];
            NSRect tRects[2];
            NSSize ts1, ts2; CGAffineTransform tt1, tt2;
            TSLinkPreviewPageGeometryInBox(strip3, kPDFDisplayBoxTrimBox, &ts1, &tt1);
            TSLinkPreviewPageGeometryInBox(strip4, kPDFDisplayBoxTrimBox, &ts2, &tt2);
            NSSize tSize = TSLinkPreviewStrip(ts1, ts2, &tRects[0], &tRects[1]);
            TSLinkPreviewView *thin = [[TSLinkPreviewView alloc] initWithFrame:NSMakeRect(20, 20, 200, 150)
                image:TSLinkPreviewStripImageInBox(@[strip3, strip4], tRects, tSize, kPDFDisplayBoxTrimBox)
                source:NSMakeRect(40, NSMaxY(tRects[0]) - 150, 200, 150) pageSize:tSize pages:@[strip3, strip4] pageRects:tRects box:kPDFDisplayBoxTrimBox];
            [superview addSubview:thin];
            NSKeyedArchiver *thinArchiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
            [thin encodeContentWithCoder:thinArchiver prefix:@"Popup"];
            [thinArchiver finishEncoding];
            NSKeyedUnarchiver *thinUnarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:thinArchiver.encodedData error:NULL];
            thinUnarchiver.requiresSecureCoding = NO;
            NSRect cRects[2];
            NSSize cs1, cs2; CGAffineTransform ct1, ct2;
            TSLinkPreviewPageGeometryInBox(strip3, kPDFDisplayBoxCropBox, &cs1, &ct1);
            TSLinkPreviewPageGeometryInBox(strip4, kPDFDisplayBoxCropBox, &cs2, &ct2);
            TSLinkPreviewStrip(cs1, cs2, &cRects[0], &cRects[1]);
            *cropRect = cRects[0];
            return [TSLinkPreviewView linkPreviewWithCoder:thinUnarchiver prefix:@"Popup" document:document frame:NSMakeRect(20, 20, 200, 150)];
        };
        NSRect cropStrip;
        TSLinkPreviewView *thinBack = keptStrip(2, &cropStrip);
        CHECK(fabs(NSHeight(cropStrip) - 5) < 0.01, "Fixture: the CropBox of page 3 is 5 points high");
        // The corners keep the cropStrip from the part they leave whole, so the popup goes where most of it
        // shows inside the edge: all but the edge (0.75 points) at the top of the image.
        CGFloat edge = 0.75 * NSWidth(thinBack.source) / 200;
        NSRect seenStrip = NSIntersectionRect(NSInsetRect(thinBack.source, edge, edge), cropStrip);
        CHECK(thinBack && NSHeight(seenStrip) >= 4.2, "most of the 5 point strip is seen inside the edge: %.2f points of %s in %s",
              NSHeight(seenStrip), NSStringFromRect(cropStrip).UTF8String, NSStringFromRect(thinBack.source).UTF8String);
        // A cropStrip 194 points wide, narrower than the popup: most of it shows with the cropStrip in the middle,
        // the rounded corners cutting off as little at each end.
        TSLinkPreviewView *narrowBack = keptStrip(4, &cropStrip);
        CHECK(fabs(NSWidth(cropStrip) - 194) < 0.01 && fabs(NSHeight(cropStrip) - 5) < 0.01, "Fixture: the CropBox of page 5 is 194 by 5 points");
        CHECK(narrowBack && fabs(NSMidX(narrowBack.source) - NSMidX(cropStrip)) < 0.5 && NSMaxY(narrowBack.source) >= NSMaxY(cropStrip) - 0.01,
              "a strip narrower than the popup shows in its middle, at its top: %s in %s",
              NSStringFromRect(cropStrip).UTF8String, NSStringFromRect(narrowBack.source).UTF8String);
        // A strip 194 by 1 points, where the corners cut most of it: by the area measured finely enough
        // to tell the places apart, the most shows from x 98.6 to 101.4 at the top; the popup goes to
        // the end of that stretch nearest to where it was put (x 103).
        TSLinkPreviewView *hairBack = keptStrip(6, &cropStrip);
        CHECK(fabs(NSWidth(cropStrip) - 194) < 0.01 && fabs(NSHeight(cropStrip) - 1) < 0.01, "Fixture: the CropBox of page 7 is 194 by 1 points");
        CHECK(hairBack && fabs(NSMinX(hairBack.source) - 101.399) < 0.05 && fabs(NSMinY(hairBack.source) - 357) < 0.01,
              "a strip 1 point high shows the most at the place nearest to where it was put: %s in %s",
              NSStringFromRect(cropStrip).UTF8String, NSStringFromRect(hairBack.source).UTF8String);
        if (failures) return 1;
        printf("PASS: link popups show and switch the box shown, keep their place on the page, and are kept in CropBox\n");
    }
    return 0;
}
'''

PDF = '''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R 5 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R 12 0 R] /Count 8 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /CropBox [10 10 390 490] /TrimBox [40 40 360 460] /Contents 4 0 R >> endobj
4 0 obj << /Length 64 >> stream
1 0 0 rg 0 0 400 500 re f 0 1 0 rg 40 40 320 420 re f
endstream endobj
5 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /TrimBox [60 50 300 450] /Contents 6 0 R >> endobj
6 0 obj << /Length 64 >> stream
1 0 0 rg 0 0 400 500 re f 0 1 0 rg 60 50 240 400 re f
endstream endobj
7 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /CropBox [0 495 400 500] /TrimBox [40 40 360 460] /Contents 4 0 R >> endobj
8 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /Contents 4 0 R >> endobj
9 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /CropBox [103 495 297 500] /TrimBox [40 40 360 460] /Contents 4 0 R >> endobj
10 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /Contents 4 0 R >> endobj
11 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /CropBox [103 499 297 500] /TrimBox [40 40 360 460] /Contents 4 0 R >> endobj
12 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /Contents 4 0 R >> endobj
'''

def with_xref(body):
    # Each stream's /Length is the length of what lies between stream and endstream.
    body = re.sub(r'/Length \d+ >> stream\n(.*?)\nendstream', lambda m: '/Length %d >> stream\n%s\nendstream' % (len(m.group(1)), m.group(1)), body, flags=re.S)
    body = body.encode('latin1')
    offsets = {int(m.group(1)): m.start() for m in re.finditer(rb'(?m)^(\d+) 0 obj', body)}
    count = max(offsets) + 1
    xref = b'xref\n0 %d\n0000000000 65535 f \n' % count + b''.join(b'%010d 00000 n \n' % offsets[n] for n in range(1, count))
    return body + xref + b'trailer << /Root 1 0 R /Size %d >>\nstartxref\n%d\n%%%%EOF\n' % (count, len(body))

def run(mutation=None):
    source = view_source
    if mutation:
        old, new = MUTATIONS[mutation]
        assert source.count(old) == 1, (mutation, source.count(old))
        source = source.replace(old, new)
    with tempfile.TemporaryDirectory(prefix='texshop-popup-box-') as temp:
        temp = Path(temp)
        (temp / 'home').mkdir()
        (temp / 'probe.m').write_text(PROGRAM, encoding='utf-8')
        (temp / 'TSLinkPreviewView.m').write_text(source, encoding='utf-8')
        (temp / 'pages.pdf').write_bytes(with_xref(PDF))
        built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz', '-framework', 'PDFKit',
                                *include_args(root), '-I' + str(root / 'Tests'), str(temp / 'probe.m'), str(temp / 'TSLinkPreviewView.m'),
                                str(root / 'Sources/Windows/TSDocumentWindowGlass.m'), '-o', str(temp / 'probe')], capture_output=True, text=True)
        if built.returncode:
            sys.exit('ERROR: the probe did not compile:\n' + built.stderr)
        result = subprocess.run([str(temp / 'probe'), str(temp / 'pages.pdf')], capture_output=True, text=True, timeout=120,
                                env={'HOME': str(temp / 'home'), 'CFFIXED_USER_HOME': str(temp / 'home'), 'TMPDIR': str(temp), 'PATH': '/usr/bin:/bin'})
        return result.returncode, result.stdout + result.stderr

parser = argparse.ArgumentParser()
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
if args.mutation:
    status, out = run(args.mutation)
    print(out.strip())
    sys.exit(status)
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
