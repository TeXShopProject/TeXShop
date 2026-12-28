#!/usr/bin/env python3
"""A link popup and the magnifying glass stay sharp in a dark preview.

A dark preview inverts the pages as they are drawn. The views over the pages took the filters of
a dark preview instead, and a filter on a view inside the document view is rendered at the page's
unmagnified size: a link popup was blurred at 200% and above, and so was the magnifying glass. The
popup and the glass now invert what they draw themselves, in a bitmap with the pixels of the context
they are drawn into, and carry no filters. Other views over the pages keep the filters.

The popup and the glass are drawn into bitmaps at 1, 2, 4 and 8 pixels per page point, light and
dark: the dark drawing is the light drawing inverted pixel for pixel by the same filters as the pages,
at the same resolution. No window is shown.
"""
from pathlib import Path
import argparse
import os
import subprocess
import tempfile
from source_tree import include_args

MUTATIONS = {
    'popup-filtered': ('Sources/Preview/TSPreviewAppearance.h',
                       '    NSArray *wanted = page || [child conformsToProtocol:@protocol(TSPreviewInvertsItself)] ? @[] : filters;\n',
                       '    NSArray *wanted = page ? @[] : filters;\n'),
    'popup-not-inverted': ('Sources/Preview/TSLinkPreviewView.m', '    if (TSPreviewViewIsInverted(self))\n        TSPreviewDrawInverted(self.bounds',
                           '    if (NO)\n        TSPreviewDrawInverted(self.bounds'),
    'glass-not-inverted': ('Sources/Preview/OverView.m', '    if (TSPreviewViewIsInverted(self))\n', '    if (NO)\n'),
    'unmagnified': ('Sources/Preview/TSPreviewAppearance.h',
                    '    CGAffineTransform toDevice = CGContextGetUserSpaceToDeviceSpaceTransform(context);\n',
                    '    CGAffineTransform toDevice = CGAffineTransformIdentity;\n'),
    'light-everywhere': ('Sources/Preview/TSPreviewAppearance.h',
                         '        if ([ancestor isKindOfClass:PDFView.class]) return TSPreviewPagesInverted(ancestor);\n',
                         '        if ([ancestor isKindOfClass:PDFView.class]) return YES;\n'),
}
EXPECTED = {
    'popup-filtered': 'a popup in a dark preview carries no filters',
    'popup-not-inverted': 'the dark popup is the light popup inverted at the same resolution',
    'glass-not-inverted': 'the dark glass is the light glass inverted at the same resolution',
    'unmagnified': 'the dark popup is the light popup inverted at the same resolution',
    'light-everywhere': 'a light preview draws the popup light',
}

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
sources = {name: (root / name).read_text() for name in
           ('Sources/Preview/TSPreviewAppearance.h', 'Sources/Preview/TSLinkPreviewView.m', 'Sources/Preview/OverView.m')}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    assert sources[name].count(old) == 1, args.mutation
    sources[name] = sources[name].replace(old, new)

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewAppearance.h"
#import "TSLinkPreviewView.h"
#import "OverView.h"
#import <objc/runtime.h>
// The pixels per point of the window, as the screen the popup is drawn for would have.
static CGFloat backing = 1;
static CGFloat testBacking(id self, SEL sel) { return backing; }
static void check(BOOL ok, const char *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
// A page of thin lines and small text, which a blur would spread.
static NSImage *pageImage(NSSize size) {
    NSImage *image = [[NSImage alloc] initWithSize:size];
    [image lockFocus];
    [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    [NSColor.blackColor setFill];
    for (CGFloat x = 10; x < size.width - 10; x += 7) NSRectFill(NSMakeRect(x, 10, 0.5, 30));
    [@"Lemma 2. Every bounded sequence" drawAtPoint:NSMakePoint(10, 50)
        withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:9], NSForegroundColorAttributeName: NSColor.blueColor}];
    [image unlockFocus];
    return image;
}
// The view drawn at `pixels` pixels per point, as -drawRect: draws it for the screen.
static CGImageRef render(NSView *view, NSRect rect, CGFloat pixels) CF_RETURNS_RETAINED {
    size_t w = (size_t)ceil(NSWidth(rect) * pixels), h = (size_t)ceil(NSHeight(rect) * pixels);
    CGColorSpaceRef sRGB = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap = CGBitmapContextCreate(NULL, w, h, 8, 0, sRGB, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(sRGB);
    CGContextScaleCTM(bitmap, pixels, pixels);
    CGContextTranslateCTM(bitmap, -NSMinX(rect), -NSMinY(rect));
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:bitmap flipped:view.isFlipped];
    [view drawRect:rect];
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    CGContextRelease(bitmap);
    return image;
}
// The largest difference of one channel between two images of one size, in 1/255; -1 for another
// size. With `mean`, the mean difference of a channel, in 1/255.
static double meanDifference;
static NSInteger difference(CGImageRef a, CGImageRef b) {
    if (CGImageGetWidth(a) != CGImageGetWidth(b) || CGImageGetHeight(a) != CGImageGetHeight(b)) return -1;
    size_t w = CGImageGetWidth(a), h = CGImageGetHeight(a);
    NSMutableData *da = [NSMutableData dataWithLength:w * h * 4], *db = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef sRGB = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    for (int i = 0; i < 2; i++) {
        CGContextRef c = CGBitmapContextCreate((i ? db : da).mutableBytes, w, h, 8, w * 4, sRGB, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGContextDrawImage(c, CGRectMake(0, 0, w, h), i ? b : a);
        CGContextRelease(c);
    }
    CGColorSpaceRelease(sRGB);
    const uint8_t *pa = da.bytes, *pb = db.bytes;
    NSInteger most = 0; double sum = 0;
    for (size_t i = 0; i < w * h * 4; i++) { long d = labs((long)pa[i] - (long)pb[i]); most = MAX(most, d); sum += d; }
    meanDifference = sum / (w * h * 4);
    return most;
}
// Whether an image has dark and light pixels side by side: a sharp line.
static BOOL hasContrast(CGImageRef image) {
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    NSMutableData *data = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef sRGB = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(data.mutableBytes, w, h, 8, w * 4, sRGB, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
    CGContextRelease(c); CGColorSpaceRelease(sRGB);
    const uint8_t *p = data.bytes;
    NSInteger dark = 0, light = 0;
    for (size_t i = 0; i < w * h; i++) { if (p[i * 4 + 3] < 250) continue; if (p[i * 4] < 70) dark++; else if (p[i * 4] > 200) light++; }
    return dark > 0 && light > 0;
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
    method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(backingScaleFactor)), (IMP)testBacking);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 700) styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    PDFView *view = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 900, 700)];
    window.contentView = view;
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, 800)];
    [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, 600, 800)); [image unlockFocus];
    PDFDocument *document = [PDFDocument new];
    PDFPage *page = [[PDFPage alloc] initWithImage:image];
    [document insertPage:page atIndex:0];
    view.document = document; view.autoScales = NO; view.scaleFactor = 1;
    [view layoutDocumentView];
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    check(scroll != nil, "the preview has a scroll view");

    NSSize size = NSMakeSize(300, 80);
    TSLinkPreviewView *popup = [[TSLinkPreviewView alloc] initWithFrame:NSMakeRect(40, 400, size.width, size.height)
        image:pageImage(size) source:NSMakeRect(0, 0, size.width, size.height) pageSize:size page:page transform:CGAffineTransformIdentity];
    OverView *glass = [[OverView alloc] initWithFrame:view.documentView.bounds];

    // Dark: the popup and the glass carry no filters; any other view over the pages does.
    TSApplyPreviewInversion(scroll, YES);
    NSView *other = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [view.documentView addSubview:popup];
    [view.documentView addSubview:glass];
    [view.documentView addSubview:other];
    check(popup.contentFilters.count == 0, "a popup in a dark preview carries no filters");
    check(glass.contentFilters.count == 0, "the glass in a dark preview carries no filters");
    check(other.contentFilters.count == 3, "another view over the pages of a dark preview carries the filters");
    TSApplyPreviewInversion(scroll, YES);
    check(popup.contentFilters.count == 0 && glass.contentFilters.count == 0,
          "a popup in a dark preview carries no filters");
    check(TSPreviewViewIsInverted(popup) && TSPreviewViewIsInverted(glass), "the popup and the glass know the preview is dark");

    // The glass shows a part of the page, magnified, with its black frame.
    NSRect lens = NSMakeRect(300, 200, 120, 60);
    [glass setDrawMagnifiedImage:YES];
    [glass setSelectionRect:lens];
    [glass setMagnifiedRect:NSMakeRect(0, 0, 60, 30)];
    glass.magnifiedImage = pageImage(NSMakeSize(60, 30));
    NSRect glassArea = NSInsetRect(lens, -4, -4);

    for (CGFloat pixels = 1; pixels <= 8; pixels *= 2) {
        backing = pixels;
        TSApplyPreviewInversion(scroll, NO);
        check(!TSPreviewViewIsInverted(popup), "a light preview draws the popup light");
        CGImageRef light = render(popup, popup.bounds, pixels);
        CGImageRef lightGlass = render(glass, glassArea, pixels);
        TSApplyPreviewInversion(scroll, YES);
        CGImageRef dark = render(popup, popup.bounds, pixels);
        CGImageRef darkGlass = render(glass, glassArea, pixels);
        CGImageRef expected = TSPreviewCreateInvertedImage(light);
        CGImageRef expectedGlass = TSPreviewCreateInvertedImage(lightGlass);
        NSInteger popupDifference = difference(dark, expected), glassDifference = difference(darkGlass, expectedGlass);
        if (popupDifference < 0 || popupDifference > 3 || glassDifference < 0 || glassDifference > 3)
            fprintf(stderr, "at %.0f pixels per point: popup %ld, glass %ld\n", pixels, (long)popupDifference, (long)glassDifference);
        check(popupDifference >= 0 && popupDifference <= 3, "the dark popup is the light popup inverted at the same resolution");
        check(glassDifference >= 0 && glassDifference <= 3, "the dark glass is the light glass inverted at the same resolution");
        check(difference(dark, light) > 100, "the dark popup is dark");
        check(hasContrast(dark) && hasContrast(darkGlass), "the dark popup and glass keep sharp lines");
        CGImageRelease(light); CGImageRelease(lightGlass); CGImageRelease(dark); CGImageRelease(darkGlass);
        CGImageRelease(expected); CGImageRelease(expectedGlass);
        // The page label too. Text is drawn a little differently in a bitmap of its own than in
        // the bitmap of this test, so the label is compared by its mean.
        popup.pageLabel = @"Page 3";
        TSApplyPreviewInversion(scroll, NO);
        light = render(popup, popup.bounds, pixels);
        TSApplyPreviewInversion(scroll, YES);
        dark = render(popup, popup.bounds, pixels);
        expected = TSPreviewCreateInvertedImage(light);
        NSInteger labelDifference = difference(dark, expected);
        fprintf(stderr, "at %.0f pixels per point: with the label %ld, mean %.3f\n", pixels, (long)labelDifference, meanDifference);
        check(labelDifference >= 0 && meanDifference < 0.5, "the dark popup with its page label is the light one inverted");
        CGImageRelease(light); CGImageRelease(dark); CGImageRelease(expected);
        popup.pageLabel = nil;
    }

    // Light again: the popup draws as it always did.
    TSApplyPreviewInversion(scroll, NO);
    check(popup.contentFilters.count == 0 && other.contentFilters.count == 0, "a light preview puts no filters on the views over the pages");
    printf("PASS: link popups and the magnifying glass are inverted at the resolution they are drawn at, without filters\n");
    return 0;
}}
'''
with tempfile.TemporaryDirectory(prefix='texshop-link-dark-sharp-') as directory:
    temporary = Path(directory)
    (temporary / 'probe.m').write_text(program)
    for name, text in sources.items():
        (temporary / Path(name).name).write_text(text)
    exe = temporary / 'probe'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz', '-framework', 'PDFKit',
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
        assert result.returncode == 1 and any(message in result.stderr for message in expected), (result.returncode, result.stderr)
        print('PASS: detected mutation ' + args.mutation)
    else:
        if result.returncode:
            print(result.stderr)
        result.check_returncode()
