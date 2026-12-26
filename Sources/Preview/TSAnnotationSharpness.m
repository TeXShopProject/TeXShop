// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSAnnotationSharpness.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static void *TSAnnotationSharpnessKey = &TSAnnotationSharpnessKey;
static NSString *const TSAnnotationSharpnessMark = @"TSAnnotationSharpness";

// All the pictures of a view together: up to 128 MB, with 8 bytes a pixel.
static const CGFloat TSAnnotationMaximumPixels = 16 * 1024 * 1024;

// In pixels of the display.
static const CGFloat TSAnnotationNudge = 0.1234567;

// Just before Core Animation draws what changed (its own observer has the order 2000000), so
// that a new picture is never seen in the coarse resolution.
static const CFIndex TSAnnotationBeforeDrawing = 1999000;

@implementation TSAnnotationSharpness {
    __weak PDFView *_view;
    CFRunLoopObserverRef _observer;
}

+ (void)installInView:(PDFView *)view
{
    if (objc_getAssociatedObject(view, TSAnnotationSharpnessKey) != nil)
        return;
    TSAnnotationSharpness *sharpness = [[self alloc] initWithView:view];
    objc_setAssociatedObject(view, TSAnnotationSharpnessKey, sharpness, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (instancetype)initWithView:(PDFView *)view
{
    if (!(self = [super init]))
        return nil;
    _view = view;
    __weak TSAnnotationSharpness *weakSelf = self;
    _observer = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, TSAnnotationBeforeDrawing,
                                                   ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
        [weakSelf sharpen];
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), _observer, kCFRunLoopCommonModes);
    return self;
}

- (void)dealloc
{
    CFRunLoopObserverInvalidate(_observer);
    CFRelease(_observer);
}

+ (CGFloat)scaleForPixelsPerPoint:(CGFloat)pixels area:(CGFloat)area
{
    // Exactly the resolution of the display: Core Animation makes a finer picture smaller
    // without averaging its pixels, which leaves steps in the edges of letters and lines.
    CGFloat scale = MIN(pixels, 64);
    while (scale > 1 && area * scale * scale > TSAnnotationMaximumPixels)
        scale /= 2;
    return MAX(scale, 1);
}

// The pieces PDFKit draws a page in: squares of 1024 pixels, whatever the magnification.
static BOOL TSIsPieceOfPage(CALayer *layer)
{
    NSSize size = layer.bounds.size;
    return fabs(size.width - size.height) < 0.01 && fabs(size.width * layer.contentsScale - 1024) < 0.5;
}

// The layers that hold a picture of an annotation: they draw it themselves, one pixel per
// point, or have been given a resolution here before. The fields of a form have four pixels
// per point from PDFKit, and are left as they are. Where one pixel per point is enough (coarse
// is NO), only those given a resolution before.
static void TSCollectPictures(CALayer *layer, IMP plainDrawing, BOOL coarse, NSMutableArray<CALayer *> *pictures)
{
    for (CALayer *sublayer in layer.sublayers) {
        if ([sublayer valueForKey:TSAnnotationSharpnessMark] != nil
            || (coarse && sublayer.contentsScale == 1 && sublayer.delegate == nil && !NSIsEmptyRect(sublayer.bounds)
                && (sublayer.contents != nil || sublayer.needsDisplay) && !TSIsPieceOfPage(sublayer)
                && [sublayer methodForSelector:@selector(drawInContext:)] != plainDrawing))
            [pictures addObject:sublayer];
        TSCollectPictures(sublayer, plainDrawing, coarse, pictures);
    }
}

- (void)sharpen
{
    PDFView *view = _view;
    CALayer *root = view.documentView.layer;
    if (root == nil || view.window == nil || view.hiddenOrHasHiddenAncestor)
        return;
    CGFloat pixels = view.scaleFactor * view.window.backingScaleFactor;
    if (!isfinite(pixels) || pixels <= 0)
        return;
    static IMP plainDrawing;
    if (plainDrawing == NULL)
        plainDrawing = [CALayer instanceMethodForSelector:@selector(drawInContext:)];
    NSMutableArray<CALayer *> *pictures = [NSMutableArray array];
    TSCollectPictures(root, plainDrawing, pixels > 1, pictures);
    CGFloat area = 0;
    for (CALayer *picture in pictures)
        area += NSWidth(picture.bounds) * NSHeight(picture.bounds);
    CGFloat scale = [TSAnnotationSharpness scaleForPixelsPerPoint:pixels area:area];
    for (CALayer *picture in pictures) {
        if (picture.contentsScale == scale)
            continue;
        [picture setValue:@YES forKey:TSAnnotationSharpnessMark];
        picture.contentsScale = scale;
        // PDFKit has the picture shown without smoothing. Fitted to a size with a fraction of a
        // pixel, it would lose a row or a column, a step in a slanted line: it is shown pixel by
        // pixel instead. Between two pixels of the display, half of it would go to either side,
        // with the same step: it is moved by a part of a pixel no position has.
        picture.contentsGravity = kCAGravityBottomLeft;
        picture.contentsRect = CGRectMake(TSAnnotationNudge / ceil(NSWidth(picture.bounds) * scale),
                                          TSAnnotationNudge / ceil(NSHeight(picture.bounds) * scale), 1, 1);
        [picture setNeedsDisplay];
    }
}

@end
