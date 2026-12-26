#!/usr/bin/env python3
"""The pictures PDFKit lays over the page for the annotations have the resolution of the view.

A window outside the screens shows a PDF with annotations in a plain PDFView. Checked are the
annotations of the page shown at several magnifications, a rotated page, an annotation changed
or added later, a page scrolled to, the way back to a small magnification, the bound on the
memory, and that nothing is left when the view goes away. --mutation NAME checks that a fault
put into the source is found."""
import argparse
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
MUTATIONS = {
    'left-coarse': ('        picture.contentsScale = scale;\n', ''),
    'fitted-to-its-size': ('        picture.contentsGravity = kCAGravityBottomLeft;\n', ''),
    'between-two-pixels': ('TSAnnotationNudge = 0.1234567', 'TSAnnotationNudge = 0'),
    'not-drawn-again': ('        [picture setNeedsDisplay];\n', ''),
    'retina-ignored': ('view.scaleFactor * view.window.backingScaleFactor', 'view.scaleFactor'),
    'magnification-ignored': ('view.scaleFactor * view.window.backingScaleFactor', 'view.window.backingScaleFactor'),
    'no-memory-bound': ('    while (scale > 1 && area * scale * scale > TSAnnotationMaximumPixels)\n        scale /= 2;\n', ''),
    'never-smaller-again': ('        if (picture.contentsScale == scale)\n', '        if (picture.contentsScale >= scale)\n'),
    'finer-than-the-display': ('MIN(pixels, 64)', 'exp2(ceil(log2(MIN(pixels, 64))))'),
    'below-one-pixel': ('    return MAX(scale, 1);\n', '    return scale;\n'),
    'page-tiles-too': (' && !TSIsPieceOfPage(sublayer)', ''),
    'form-fields-too': ('coarse && sublayer.contentsScale == 1 &&', 'coarse &&'),
    'observer-stays': ('    CFRunLoopObserverInvalidate(_observer);\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()

PROBE = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <QuartzCore/QuartzCore.h>
#import "TSAnnotationSharpness.h"
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static void Spin(double seconds) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static NSInteger draws;

// A layer as PDFKit's: it draws itself, and has no delegate.
@interface Drawing : CALayer @end
@implementation Drawing
- (void)drawInContext:(CGContextRef)context { draws++; CGContextFillRect(context, self.bounds); }
@end

// PDFKit's pictures of annotations; the name of its class is used in this test only.
static void Pictures(CALayer *layer, NSMutableArray<CALayer *> *found) {
    for (CALayer *l in layer.sublayers) {
        if ([NSStringFromClass(l.class) isEqual:@"PDFPageLayerAnnotationEffect"] && !NSIsEmptyRect(l.bounds)) [found addObject:l];
        Pictures(l, found);
    }
}
static NSArray<CALayer *> *Shown(PDFView *view) {
    NSMutableArray *found = [NSMutableArray array]; Pictures(view.documentView.layer, found); return found;
}
static PDFAnnotation *Add(PDFPage *page, NSRect bounds, PDFAnnotationSubtype type) {
    PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:bounds forType:type withProperties:nil];
    a.color = NSColor.greenColor; a.contents = @"text"; [page addAnnotation:a]; return a;
}
static CGFloat Expected(PDFView *view) {
    CGFloat want = view.scaleFactor * view.window.backingScaleFactor, scale = MAX(want, 1); return scale;
}
static void CheckSharp(PDFView *view, NSUInteger atLeast, NSString *when) {
    NSArray<CALayer *> *layers = Shown(view);
    Check(layers.count >= atLeast, [NSString stringWithFormat:@"%@: %lu pictures of annotations", when, (unsigned long)layers.count]);
    for (CALayer *l in layers)
        Check([l.contentsGravity isEqual:kCAGravityBottomLeft], [NSString stringWithFormat:@"%@: a picture is shown pixel by pixel, not fitted to its size", when]);
    // Moved by a part of a pixel, less than half of one, so that none lies between two pixels.
    for (CALayer *l in layers) {
        CGFloat x = l.contentsRect.origin.x * NSWidth(l.bounds) * l.contentsScale, y = l.contentsRect.origin.y * NSHeight(l.bounds) * l.contentsScale;
        Check(x > 0.05 && x < 0.2 && y > 0.05 && y < 0.2 && NSEqualSizes(l.contentsRect.size, NSMakeSize(1, 1)),
              [NSString stringWithFormat:@"%@: a picture lies between two pixels of the display (%.3f, %.3f)", when, x, y]);
    }
    for (CALayer *l in layers)
        Check(fabs(l.contentsScale - Expected(view)) < 0.001, [NSString stringWithFormat:@"%@: a picture has the resolution of the view (%.2f, expected %.2f)", when, l.contentsScale, Expected(view)]);
}
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 600, 400); CGContextRef pdf = CGPDFContextCreate(consumer, &box, NULL);
    for (int i = 0; i < 12; i++) { CGPDFContextBeginPage(pdf, NULL); CGPDFContextEndPage(pdf); }
    CGPDFContextClose(pdf);
    PDFDocument *document = [[PDFDocument alloc] initWithData:data];
    for (NSUInteger i = 0; i < document.pageCount; i++) {
        PDFPage *page = [document pageAtIndex:i];
        Add(page, NSMakeRect(60, 300, 150, 30), PDFAnnotationSubtypeFreeText);
        Add(page, NSMakeRect(300, 300, 24, 24), PDFAnnotationSubtypeText);
        // PDFKit makes the picture of a shape or an arrow larger than the annotation, by its line.
        PDFAnnotation *circle = Add(page, NSMakeRect(60, 200, 90, 50), PDFAnnotationSubtypeCircle);
        circle.border = [PDFBorder new]; circle.border.lineWidth = 6;
        PDFAnnotation *arrow = Add(page, NSMakeRect(300, 100, 120, 80), PDFAnnotationSubtypeLine);
        arrow.startPoint = NSMakePoint(30, 30); arrow.endPoint = NSMakePoint(80, 60); arrow.endLineStyle = kPDFLineStyleClosedArrow;
    }
    [document pageAtIndex:5].rotation = 90;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, 1300, 900) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    PDFView *view = [[PDFView alloc] initWithFrame:window.contentView.bounds];
    [window.contentView addSubview:view];
    [TSAnnotationSharpness installInView:view]; [TSAnnotationSharpness installInView:view];
    view.document = document;
    [window orderBack:nil];
    // Layers of PDFKit's kind that are no annotations keep their resolution.
    for (NSNumber *scale in @[@1, @1.7, @3, @1]) {
        view.scaleFactor = scale.doubleValue; [view goToPage:[document pageAtIndex:0]]; Spin(0.4);
        CheckSharp(view, 4, [NSString stringWithFormat:@"at %@", scale]);
    }
    Drawing *tile = [Drawing layer]; tile.frame = NSMakeRect(0, 0, 1024, 1024); tile.contentsScale = 1;
    [view.documentView.layer addSublayer:tile]; [tile setNeedsDisplay];
    Drawing *picture = [Drawing layer]; picture.frame = NSMakeRect(0, 0, 90, 50); picture.contentsScale = 1;
    [view.documentView.layer addSublayer:picture]; [picture setNeedsDisplay];
    // PDFKit gives the fields of a form four pixels per point.
    Drawing *field = [Drawing layer]; field.frame = NSMakeRect(0, 0, 100, 20); field.contentsScale = 4;
    [view.documentView.layer addSublayer:field]; [field setNeedsDisplay];
    Spin(0.2);
    draws = 0; view.scaleFactor = 5; Spin(0.3);
    Check(tile.contentsScale == 1, @"a layer that is no annotation is left alone");
    Check(field.contentsScale == 4, @"a field of a form is left alone");
    Check(picture.contentsScale == Expected(view) && draws == 1, [NSString stringWithFormat:@"a picture is drawn again once in its new resolution (%.1f, %ld)", picture.contentsScale, (long)draws]);
    Spin(0.2);
    Check(draws == 1, @"it is not drawn again while the magnification stays");
    view.scaleFactor = 5.2; Spin(0.2);
    Check(fabs(picture.contentsScale - Expected(view)) < 0.001 && draws == 2, @"a small change of the magnification draws it again, exactly in the resolution of the display");
    [tile removeFromSuperlayer]; [picture removeFromSuperlayer]; [field removeFromSuperlayer];
    view.scaleFactor = 2;
    [view goToPage:[document pageAtIndex:0]]; Spin(0.3);
    PDFAnnotation *moved = document.pageCount ? [document pageAtIndex:0].annotations.firstObject : nil;
    moved.bounds = NSMakeRect(80, 320, 170, 40); moved.contents = @"changed"; Spin(0.3);
    CheckSharp(view, 4, @"after a change");
    Add([document pageAtIndex:0], NSMakeRect(200, 210, 70, 44), PDFAnnotationSubtypeSquare); Spin(0.3);
    CheckSharp(view, 5, @"after a new annotation");
    [view goToPage:[document pageAtIndex:9]]; Spin(0.4); CheckSharp(view, 4, @"a page scrolled to");
    view.displayMode = kPDFDisplaySinglePage; view.scaleFactor = 1.5; [view goToPage:[document pageAtIndex:5]]; Spin(0.4); CheckSharp(view, 4, @"a rotated page");

    // The memory: no more than the bound, and never less than PDFKit's own resolution.
    Check([TSAnnotationSharpness scaleForPixelsPerPoint:0.4 area:100] == 1, @"never below one pixel per point");
    Check([TSAnnotationSharpness scaleForPixelsPerPoint:2.48 area:100] == 2.48, @"2.48 pixels per point");
    Check([TSAnnotationSharpness scaleForPixelsPerPoint:5 area:100] == 5, @"no finer than the display");
    CGFloat bounded = [TSAnnotationSharpness scaleForPixelsPerPoint:16 area:600 * 800];
    Check(bounded == 4 && bounded * bounded * 600 * 800 <= 16 * 1024 * 1024, [NSString stringWithFormat:@"a picture of a whole page stays within the bound (%.0f)", bounded]);
    Check([TSAnnotationSharpness scaleForPixelsPerPoint:4 area:1e9] == 1, @"very many pictures keep PDFKit's resolution");

    __weak TSAnnotationSharpness *gone; CFRunLoopObserverRef observer;
    @autoreleasepool {
        PDFView *other = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        [TSAnnotationSharpness installInView:other];
        TSAnnotationSharpness *own = nil;
        extern id objc_getAssociatedObject(id, const void *);
        own = objc_getAssociatedObject(other, SharpnessKey());
        gone = own; observer = (CFRunLoopObserverRef)CFRetain([[own valueForKey:@"observer"] pointerValue] ?: (void *)kCFNull);
        other = nil; own = nil;
    }
    Spin(0.1);
    Check(gone == nil, @"nothing is left of a view that is gone");
    Check(!CFRunLoopObserverIsValid(observer), @"its observer is gone too");
    [window close];
    printf(failures ? "%d checks failed\n" : "PASS: annotations have the resolution of the view\n", failures);
    return failures != 0;
} }
'''
# The test looks at the keeper of a view and its observer.
PROBE = PROBE.replace('static int failures;', 'const void *SharpnessKey(void);\nstatic int failures;', 1) \
    .replace('[[own valueForKey:@"observer"] pointerValue] ?: (void *)kCFNull', 'SharpnessObserver(own)') \
    .replace('const void *SharpnessKey(void);', 'const void *SharpnessKey(void); CFRunLoopObserverRef SharpnessObserver(id);')
EXTRA = '''
const void *SharpnessKey(void) { return TSAnnotationSharpnessKey; }
@interface TSAnnotationSharpness (Test) @end
@implementation TSAnnotationSharpness (Test)
- (CFRunLoopObserverRef)testObserver { return _observer; }
@end
CFRunLoopObserverRef SharpnessObserver(TSAnnotationSharpness *s) { return [s testObserver]; }
'''

source = (root / 'Sources/Preview/TSAnnotationSharpness.m').read_text()
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    if source.count(old) != 1:
        sys.exit(f'mutation {args.mutation}: {source.count(old)} places')
    source = source.replace(old, new)
with tempfile.TemporaryDirectory() as name:
    tmp = pathlib.Path(name)
    (tmp / 'TSAnnotationSharpness.m').write_text(source + EXTRA)
    (tmp / 'probe.m').write_text(PROBE)
    subprocess.run(['clang', '-fobjc-arc', '-Wall', *([] if args.mutation else ['-Werror']), '-I', str(root / 'Sources/Preview'), str(tmp / 'TSAnnotationSharpness.m'), str(tmp / 'probe.m'),
                    '-framework', 'Cocoa', '-framework', 'PDFKit', '-framework', 'QuartzCore', '-o', str(tmp / 'probe')], check=True)
    result = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=120)
print(result.stdout, end='')
if args.mutation:
    if 'FAIL:' not in result.stdout:
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}')
elif result.returncode:
    print(result.stderr[-2000:]); sys.exit(1)
