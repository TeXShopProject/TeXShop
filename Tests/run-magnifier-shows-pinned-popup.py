#!/usr/bin/env python3
"""The magnifying glass shows a pinned link popup magnified with the page under it.

The glass drew only the page, so over a pinned popup the lens showed the page the popup
covers. It now draws the views on the pages that show in it (TSMagnifyingGlassContent, which
the link popup adopts) after the page, at the magnification of the glass, clipped to the lens,
in the order of the subviews, leaving out hidden views; a dark preview inverts the whole lens.
In the lens the popup draws its pages themselves: its image would be made again for the whole
page at the magnification of the glass, hundreds of megabytes for a small lens.

The real OverView and TSLinkPreviewView are drawn into bitmaps as AppKit draws them for the
screen, at 1 and 2 pixels per point. No window is shown.
"""
from pathlib import Path
import argparse
import os
import subprocess
import tempfile
from source_tree import include_args

GLASS = 'Sources/Preview/TSMagnifyingGlass.h'
MUTATIONS = {
    'no-views': ('Sources/Preview/OverView.m',
                 '            TSMagnifyingGlassDrawViews(self, self.magnifiedViewRect, theSelectionRect);\n', ''),
    'popup-not-content': ('Sources/Preview/TSLinkPreviewView.m',
                          '@interface TSLinkPreviewView () <TSPreviewInvertsItself, TSMagnifyingGlassContent>',
                          '@interface TSLinkPreviewView () <TSPreviewInvertsItself>'),
    'unmagnified': (GLASS, '        magnify = CGAffineTransformScale(magnify, NSWidth(lens) / NSWidth(source), NSHeight(lens) / NSHeight(source));\n', ''),
    'upside-down': (GLASS, 'graphicsContextWithCGContext:cg flipped:view.isFlipped]', 'graphicsContextWithCGContext:cg flipped:!view.isFlipped]'),
    'no-clip': (GLASS, '        CGContextClipToRect(cg, NSRectToCGRect(lens));\n        CGContextConcatCTM(cg, CGAffineTransformConcat(toOverlay, magnify));\n',
                '        CGContextConcatCTM(cg, CGAffineTransformConcat(toOverlay, magnify));\n'),
    'any-view': (GLASS, '\n            || ![view conformsToProtocol:@protocol(TSMagnifyingGlassContent)]) continue;',
                 ') continue;'),
    'hidden-drawn': (GLASS, '        if (view == overlay || view.isHiddenOrHasHiddenAncestor\n', '        if (view == overlay\n'),
    'image-in-lens': ('Sources/Preview/TSLinkPreviewView.m', '''- (void)drawForMagnifyingGlass
{
    [self drawContentWithPages:YES];''', '''- (void)drawForMagnifyingGlass
{
    [self drawContentWithPages:NO];'''),
    'no-strip-gap': ('Sources/Preview/TSLinkPreviewView.m', '        CGContextSetGrayFillColor(cg, 0.6, 1);\n', '        CGContextSetGrayFillColor(cg, 1, 1);\n'),
    'aliased-pages': ('Sources/Preview/TSLinkPreviewView.m', '    CGContextSetShouldAntialias(cg, true);\n', ''),
    'reversed': (GLASS, '    for (NSView *view in overlay.superview.subviews) {', '    for (NSView *view in overlay.superview.subviews.reverseObjectEnumerator) {'),
}
EXPECTED = {
    'no-views': 'the lens shows the upper half of the popup dark',
    'popup-not-content': 'the lens shows the upper half of the popup dark',
    'unmagnified': ('the edge of the popup is at the middle of the lens', 'the lens shows the upper half of the popup dark'),
    'upside-down': 'the lens shows the popup upright',
    'no-clip': 'nothing is drawn outside the lens',
    # The page views of PDFKit do not draw for the glass, and stop the program.
    'any-view': ('a view that does not show in the glass is left out', 'unrecognized selector sent to instance'),
    'hidden-drawn': 'a hidden popup is left out',
    'reversed': 'a later popup covers an earlier one in the lens',
    'image-in-lens': 'the lens draws the pages of the popup, not its image again',
    'no-strip-gap': 'the lens shows the gap between the two pages of a popup',
    'aliased-pages': 'the lens draws the pages of the popup smooth',
}

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
sources = {name: (root / name).read_text() for name in
           (GLASS, 'Sources/Preview/TSLinkPreviewView.m', 'Sources/Preview/OverView.m')}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    assert sources[name].count(old) == 1, args.mutation
    sources[name] = sources[name].replace(old, new)

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewAppearance.h"
#import "TSMagnifyingGlass.h"
#import "TSLinkPreviewView.h"
#import "TSLinkPreviewGeometry.h"
#import "OverView.h"
static CGFloat backing = 1;
static CGFloat testBacking(id self, SEL sel) { return backing; }
static void check(BOOL ok, const char *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
// A PDF page of `size` whose upper half (as it is shown, upright) is black, or all white.
static PDFPage *halfPage(NSSize size, BOOL black) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, size.width, size.height);
    CGContextRef c = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(c, NULL);
    if (black) { CGContextSetGrayFillColor(c, 0, 1); CGContextFillRect(c, CGRectMake(0, size.height / 2, size.width, size.height / 2)); }
    CGPDFContextEndPage(c); CGPDFContextClose(c); CGContextRelease(c); CGDataConsumerRelease(consumer);
    return [[[PDFDocument alloc] initWithData:data] pageAtIndex:0];
}
// A PDF page of `size` with a black triangle over its lower right half: a slanted edge.
static PDFPage *slantedPage(NSSize size) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, size.width, size.height);
    CGContextRef c = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(c, NULL);
    CGContextSetGrayFillColor(c, 0, 1);
    CGContextMoveToPoint(c, 0, 0); CGContextAddLineToPoint(c, size.width, 0); CGContextAddLineToPoint(c, size.width, size.height);
    CGContextClosePath(c); CGContextFillPath(c);
    CGPDFContextEndPage(c); CGPDFContextClose(c); CGContextRelease(c); CGDataConsumerRelease(consumer);
    return [[[PDFDocument alloc] initWithData:data] pageAtIndex:0];
}
// How often the image of a popup was drawn, as AppKit makes it for a resolution.
static NSUInteger imageDrawings;
static NSImage *countingImage(NSImage *image) {
    return [NSImage imageWithSize:image.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        imageDrawings++;
        [image drawInRect:rect];
        return YES;
    }];
}
// A popup showing `pages` as the preview makes one: one page, or a page and the next below it.
static TSLinkPreviewView *popupOf(NSArray<PDFPage *> *pages, NSRect frame) {
    NSSize one = [pages[0] boundsForBox:kPDFDisplayBoxCropBox].size;
    NSRect rects[2] = {NSMakeRect(0, 0, one.width, one.height), NSZeroRect};
    NSSize size = one;
    NSImage *image;
    if (pages.count > 1) {
        size = TSLinkPreviewStrip(one, [pages[1] boundsForBox:kPDFDisplayBoxCropBox].size, &rects[0], &rects[1]);
        image = TSLinkPreviewStripImage(pages, rects, size);
    } else
        image = TSLinkPreviewImage(pages[0], size);
    // The first page in view, as the preview shows the linked page.
    NSRect source = NSMakeRect(0, size.height - one.height, size.width, one.height);
    return [[TSLinkPreviewView alloc] initWithFrame:frame image:countingImage(image) source:source pageSize:size
                                              pages:pages pageRects:rects];
}
// A view on the pages that is not a popup.
@interface BlackView : NSView
@end
@implementation BlackView
- (void)drawRect:(NSRect)rect { [NSColor.blackColor setFill]; NSRectFill(self.bounds); }
@end
// The view drawn at `pixels` pixels per point as AppKit draws it for the screen: upright, with a
// flipped view's y going down.
static NSBitmapImageRep *render(NSView *view, NSRect rect, CGFloat pixels) {
    size_t w = (size_t)ceil(NSWidth(rect) * pixels), h = (size_t)ceil(NSHeight(rect) * pixels);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
        samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    CGContextRef c = g.CGContext;
    CGContextClearRect(c, CGRectMake(0, 0, w, h));
    CGContextScaleCTM(c, pixels, pixels);
    if (view.isFlipped) { CGContextTranslateCTM(c, 0, NSHeight(rect)); CGContextScaleCTM(c, 1, -1); }
    CGContextTranslateCTM(c, -NSMinX(rect), -NSMinY(rect));
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:view.isFlipped];
    [view drawRect:rect];
    [NSGraphicsContext restoreGraphicsState];
    return rep;
}
// Brightness 0 to 1 of the rendering at a point of `view` coordinates; 1 where nothing was drawn.
static CGFloat brightness(NSBitmapImageRep *rep, NSView *view, NSRect rect, NSPoint point, CGFloat pixels) {
    NSInteger x = (NSInteger)floor((point.x - NSMinX(rect)) * pixels);
    NSInteger y = (NSInteger)floor((view.isFlipped ? point.y - NSMinY(rect) : NSMaxY(rect) - point.y) * pixels);
    if (x < 0 || y < 0 || x >= rep.pixelsWide || y >= rep.pixelsHigh) return -1;
    NSColor *color = [rep colorAtX:x y:y];
    if (color.alphaComponent < 0.5) return 1;
    return [color colorUsingColorSpace:NSColorSpace.genericRGBColorSpace].brightnessComponent;
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
    method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(backingScaleFactor)), (IMP)testBacking);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 700) styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    PDFView *view = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 900, 700)];
    window.contentView = view;
    NSImage *white = [[NSImage alloc] initWithSize:NSMakeSize(600, 800)];
    [white lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, 600, 800)); [white unlockFocus];
    PDFDocument *document = [PDFDocument new];
    PDFPage *page = [[PDFPage alloc] initWithImage:white];
    [document insertPage:page atIndex:0];
    view.document = document; view.autoScales = NO; view.scaleFactor = 1;
    [view layoutDocumentView];
    NSView *documentView = view.documentView;
    NSScrollView *scroll = documentView.enclosingScrollView;
    // A pinned popup 200x100 on the page; its upper half shows black.
    NSRect popupInView = NSMakeRect(250, 300, 200, 100);
    PDFPage *shown = [view pageForPoint:NSMakePoint(NSMidX(popupInView), NSMidY(popupInView)) nearest:YES];
    check(shown == page, "fixture: the popup lies on the page");
    NSSize size = popupInView.size;
    TSLinkPreviewView *popup = popupOf(@[halfPage(size, YES)], [documentView convertRect:popupInView fromView:view]);
    [documentView addSubview:popup];
    popup.pinned = YES;
    OverView *glass = [[OverView alloc] initWithFrame:documentView.bounds];
    [documentView addSubview:glass];
    [glass setDrawMagnifiedImage:YES];
    glass.magnifiedPage = page;
    glass.magnifiedBox = view.displayBox;
    NSSize lensSize = NSMakeSize(150, 100);
    CGFloat scale = 2;
    // The glass as doMagnifyingGlassElCapitanNew sets it up for the pointer at `point`.
    void (^place)(NSPoint) = ^(NSPoint point) {
        NSRect lensInView, imageSource;
        TSMagnifyingGlassLayout(view, page, view.displayBox, point, lensSize, scale, &lensInView, &imageSource);
        [glass setSelectionRect:[documentView convertRect:lensInView fromView:view]];
        [glass setMagnifiedRect:imageSource];
        glass.magnifiedViewRect = [documentView convertRect:TSMagnifyingGlassSourceInView(point, lensSize, scale) fromView:view];
    };
    // Brightness in the lens at a point given in preview coordinates, the lens around `point`.
    CGFloat (^at)(NSPoint, NSPoint, CGFloat) = ^CGFloat(NSPoint point, NSPoint sample, CGFloat pixels) {
        place(point);
        NSRect lens = [documentView convertRect:NSMakeRect(point.x - lensSize.width / 2, point.y - lensSize.height / 2,
                                                          lensSize.width, lensSize.height) fromView:view];
        NSRect area = NSInsetRect(lens, -20, -20);
        NSBitmapImageRep *rep = render(glass, area, pixels);
        return brightness(rep, glass, area, [documentView convertPoint:sample fromView:view], pixels);
    };
    NSPoint centre = NSMakePoint(NSMidX(popupInView), NSMidY(popupInView));
    NSPoint upper = NSMakePoint(centre.x, centre.y + 20), lower = NSMakePoint(centre.x, centre.y - 20);
    if (view.isFlipped) { NSPoint t = upper; upper = lower; lower = t; }
    // The popup itself: its upper half on screen is black.
    {
        NSBitmapImageRep *rep = render(popup, popup.bounds, 2);
        NSPoint top = [popup convertPoint:upper fromView:view], bottom = [popup convertPoint:lower fromView:view];
        check(brightness(rep, popup, popup.bounds, top, 2) < .2 && brightness(rep, popup, popup.bounds, bottom, 2) > .8,
              "fixture: the popup shows its upper half black");
    }
    // The image of the popup, made once for the screen, is not made again at the magnification of
    // the glass: the lens draws the pages themselves.
    {
        NSUInteger before = imageDrawings;
        check(before > 0, "fixture: the popup draws its image on screen");
        backing = 2; at(centre, upper, 2);
        check(imageDrawings == before, "the lens draws the pages of the popup, not its image again");
    }
    for (CGFloat pixels = 1; pixels <= 2; pixels++) {
        backing = pixels;
        // Over the middle of the popup, the lens shows it upright: black above, white below.
        CGFloat above = at(centre, upper, pixels), below = at(centre, lower, pixels);
        check(above >= 0 && below >= 0, "fixture: the samples lie in the rendering");
        check(above < .2 || below < .2, "the lens shows the upper half of the popup dark");
        check(above < .2 && below > .8, "the lens shows the popup upright");
        // Over the left edge of the popup, in its black half: page on the left, popup on the right,
        // the edge at the middle of the lens, as the glass magnifies the page.
        NSPoint edge = NSMakePoint(NSMinX(popupInView), view.isFlipped ? NSMinY(popupInView) + 25 : NSMaxY(popupInView) - 25);
        CGFloat left = at(edge, NSMakePoint(edge.x - 8, edge.y), pixels), right = at(edge, NSMakePoint(edge.x + 8, edge.y), pixels);
        CGFloat farLeft = at(edge, NSMakePoint(edge.x - 30, edge.y), pixels);
        check(left > .8 && farLeft > .8 && right < .2, "the edge of the popup is at the middle of the lens");
        // The popup goes on to the right of the lens: nothing of it is drawn outside the lens.
        NSPoint outside = NSMakePoint(edge.x + lensSize.width / 2 + 10, edge.y);
        check(at(edge, outside, pixels) > .8, "nothing is drawn outside the lens");
    }
    backing = 2;
    // A glass with nothing in magnifiedViewRect shows the page alone, as the Experiment glass does.
    place(centre);
    {
        glass.magnifiedViewRect = NSZeroRect;
        NSRect lens = [documentView convertRect:NSMakeRect(centre.x - 75, centre.y - 50, 150, 100) fromView:view];
        NSBitmapImageRep *rep = render(glass, lens, 2);
        check(brightness(rep, glass, lens, [documentView convertPoint:upper fromView:view], 2) > .8,
              "a glass without a part of the view shows the page alone");
    }
    // Hidden popups and views that do not show in the glass are left out.
    popup.hidden = YES;
    check(at(centre, upper, 2) > .8, "a hidden popup is left out");
    popup.hidden = NO;
    BlackView *other = [[BlackView alloc] initWithFrame:[documentView convertRect:NSMakeRect(0, 0, 900, 700) fromView:view]];
    [documentView addSubview:other positioned:NSWindowBelow relativeTo:popup];
    check(at(centre, lower, 2) > .8, "a view that does not show in the glass is left out");
    [other removeFromSuperview];
    // A later popup, all white, over the first: the lens shows the later one, as the screen does.
    TSLinkPreviewView *later = popupOf(@[halfPage(size, NO)], popup.frame);
    [documentView addSubview:later positioned:NSWindowAbove relativeTo:popup];
    check(at(centre, upper, 2) > .8, "a later popup covers an earlier one in the lens");
    [later removeFromSuperview];
    // The pages are drawn smooth, as in the image on screen: a slanted edge has gray pixels.
    {
        TSLinkPreviewView *slanted = popupOf(@[slantedPage(size)], popup.frame);
        [documentView addSubview:slanted positioned:NSWindowAbove relativeTo:popup];
        place(centre);
        NSRect lens = [documentView convertRect:NSMakeRect(centre.x - 60, centre.y - 40, 120, 80) fromView:view];
        NSBitmapImageRep *rep = render(glass, lens, 2);
        NSUInteger gray = 0, all = 0;
        for (NSInteger y = 0; y < rep.pixelsHigh; y += 1) for (NSInteger x = 0; x < rep.pixelsWide; x += 1) {
            CGFloat b = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.genericRGBColorSpace].brightnessComponent;
            all++; if (b > .15 && b < .85) gray++;
        }
        check(gray > rep.pixelsHigh / 2, "the lens draws the pages of the popup smooth");
        (void)all;
        [slanted removeFromSuperview];
    }
    // A popup of a page and the next one below it: the lens shows the gray gap between them, as
    // the popup does.
    {
        // The part in view is the gap, as when the popup is scrolled down.
        NSRect frame = popup.frame;
        NSSize one = size; NSRect rects[2];
        NSSize stripSize = TSLinkPreviewStrip(one, one, &rects[0], &rects[1]);
        CGFloat gapMiddle = (NSMinY(rects[0]) + NSMaxY(rects[1])) / 2;
        NSImage *image = countingImage(TSLinkPreviewStripImage(@[halfPage(size, NO), halfPage(size, NO)], rects, stripSize));
        TSLinkPreviewView *strip = [[TSLinkPreviewView alloc] initWithFrame:frame image:image
            source:NSMakeRect(0, gapMiddle - one.height / 2, stripSize.width, one.height) pageSize:stripSize
            pages:@[halfPage(size, NO), halfPage(size, NO)] pageRects:rects];
        [documentView addSubview:strip positioned:NSWindowAbove relativeTo:popup];
        NSBitmapImageRep *rep = render(strip, strip.bounds, 2);
        CGFloat onScreen = brightness(rep, strip, strip.bounds, NSMakePoint(NSMidX(strip.bounds), NSMidY(strip.bounds)), 2);
        CGFloat inLens = at(centre, centre, 2);
        check(onScreen > .4 && onScreen < .8, "fixture: the strip shows its gap in the middle");
        check(fabs(inLens - onScreen) < .1, "the lens shows the gap between the two pages of a popup");
        [strip removeFromSuperview];
    }
    // Dark: the whole lens, the popup with it, is the light lens inverted.
    TSApplyPreviewInversion(scroll, YES);
    check(at(centre, upper, 2) > .8 && at(centre, lower, 2) < .2, "in a dark preview the popup in the lens is inverted with the page");
    TSApplyPreviewInversion(scroll, NO);
    printf("PASS: the magnifying glass shows a pinned popup magnified with the page under it\n");
    return 0;
}}
'''
with tempfile.TemporaryDirectory(prefix='texshop-magnifier-popup-') as directory:
    temporary = Path(directory)
    (temporary / 'probe.m').write_text(program)
    for name, text in sources.items():
        (temporary / Path(name).name).write_text(text)
    exe = temporary / 'probe'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wno-deprecated-declarations', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz', '-framework', 'PDFKit',
                    '-I' + str(temporary), *include_args(root), '-I' + str(root / 'Tests'), str(temporary / 'probe.m'),
                    str(temporary / 'TSLinkPreviewView.m'), str(temporary / 'OverView.m'), str(root / 'Tests/PageBoxOutlineStubs.m'),
                    str(root / 'Sources/Windows/TSDocumentWindowGlass.m'), '-o', str(exe)], check=True,
                   stderr=subprocess.DEVNULL if args.mutation else None)
    home = temporary / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temporary) + '/')
    result = subprocess.run([str(exe)], env=env, capture_output=True, text=True, timeout=60)
    print(result.stdout, end='')
    if args.mutation:
        expected = EXPECTED[args.mutation]
        if isinstance(expected, str): expected = (expected,)
        assert result.returncode != 0 and any(message in result.stderr for message in expected), (result.returncode, result.stderr)
        print('PASS: detected mutation ' + args.mutation)
    else:
        if result.returncode:
            print(result.stderr)
        raise SystemExit(result.returncode)
