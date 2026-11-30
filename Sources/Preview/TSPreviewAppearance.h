// added by Terada (from this line)
#pragma once
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <objc/runtime.h>

static NSString * const TSPreviewAppearanceModeKey = @"TSPreviewAppearanceMode";
static NSString * const TSPreviewAppearanceToolbarID = @"TSPreviewAppearance";

typedef NS_ENUM(NSInteger, TSPreviewAppearanceMode) {
    TSPreviewAppearanceSystem = 0,
    TSPreviewAppearanceLight = 1,
    TSPreviewAppearanceDark = 2
};

static inline BOOL TSPreviewShouldInvert(NSInteger mode, NSAppearance *systemAppearance) {
    if (mode == TSPreviewAppearanceLight) return NO;
    if (mode == TSPreviewAppearanceDark) return YES;
    NSString *match = [systemAppearance bestMatchFromAppearancesWithNames:
                      @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    return [match isEqualToString:NSAppearanceNameDarkAqua];
}

// The Preview color of a theme is the paper of pages shown light. Pages shown dark are
// drawn on white paper, which the luminosity filter turns deep black.
static inline NSColor *TSPreviewPaperColor(NSInteger mode, NSAppearance *systemAppearance, NSColor *themeColor) {
    return TSPreviewShouldInvert(mode, systemAppearance) ? nil : themeColor;
}

// Fills the box of page that -[PDFPage drawWithBox:toContext:] draws; nothing for nil.
static inline void TSFillPreviewPaper(CGContextRef context, PDFPage *page, PDFDisplayBox box, NSColor *color) {
    if (!context || !page || !color) return;
    CGContextSaveGState(context);
    CGContextConcatCTM(context, [page transformForBox:box]);
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextFillRect(context, NSRectToCGRect([page boundsForBox:box]));
    CGContextRestoreGState(context);
}

// PDFKit keeps drawn pages; have it draw them again after the paper has changed.
// Marking the PDF view redraws the pages shown, and PDFKit draws the others again
// when they are scrolled back; -annotationsChangedOnPage: draws nothing again.
static inline void TSRedrawPreviewPages(PDFView *view) {
    [view setNeedsDisplay:YES];
}

static inline NSMenuToolbarItem *TSPreviewAppearanceItem(id target) {
    NSMenuToolbarItem *item = [[NSMenuToolbarItem alloc] initWithItemIdentifier:TSPreviewAppearanceToolbarID];
    NSString *label = NSLocalizedStringFromTable(@"tiLabelTSPreviewAppearance", @"ToolbarItems", @"Appearance");
    if ([label isEqualToString:@"tiLabelTSPreviewAppearance"]) label = @"Appearance";
    item.label = label;
    item.paletteLabel = label;
    item.toolTip = label;
    item.image = [NSImage imageWithSystemSymbolName:@"circle.righthalf.filled" accessibilityDescription:label];
    item.showsIndicator = YES;
    item.visibilityPriority = NSToolbarItemVisibilityPriorityHigh;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:label];
    NSArray *keys = @[@"PreviewAppearanceSystem", @"PreviewAppearanceLight", @"PreviewAppearanceDark"];
    NSArray *fallback = @[@"System", @"Light", @"Dark"];
    for (NSInteger i = 0; i < 3; i++) {
        NSString *title = NSLocalizedStringFromTable(keys[i], @"ToolbarItems", @"");
        if ([title isEqualToString:keys[i]]) title = fallback[i];
        NSMenuItem *choice = [[NSMenuItem alloc] initWithTitle:title
            action:NSSelectorFromString(@"changePreviewAppearance:") keyEquivalent:@""];
        choice.target = target;
        choice.tag = i;
        [menu addItem:choice];
    }
    item.menu = menu;
    return item;
}

// Checks the choice in use: that of Settings, or that of a document with a theme of its own (Issue #84).
static inline BOOL TSValidatePreviewAppearanceChoice(NSMenuItem *item, NSInteger mode) {
    item.state = item.tag == mode ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}
// added by Terada (until this line)

// The luminosity filter turns light pages dark. PDFKit has to draw those pages
// light first, so the same three filters are shared by the document preview and
// the Experiment preview.
static inline NSArray *TSPreviewInversionFilters(void) {
    NSMutableArray *filters = [NSMutableArray array];
    CIFilter *filter;

    // Step 1: Linearise (gamma pre-correction)
    filter = [CIFilter filterWithName:@"CIGammaAdjust"
        keysAndValues:@"inputPower",
        [NSNumber numberWithDouble:0.625], nil];
    if (filter) [filters addObject:filter];

    // Step 2: Luminosity inversion via colour matrix
    // Tuning factor: white -> ~#1E1E1E
    CGFloat f = [[NSWorkspace sharedWorkspace]
        accessibilityDisplayShouldIncreaseContrast]
        ? 1.9337 : 1.8972;

    filter = [CIFilter filterWithName:@"CIColorMatrix"
        keysAndValues:
        @"inputRVector",
            [CIVector vectorWithX:1.0-0.2126*f Y:-0.7152*f Z:-0.0722*f W:0.0],
        @"inputGVector",
            [CIVector vectorWithX:-0.2126*f Y:1.0-0.7152*f Z:-0.0722*f W:0.0],
        @"inputBVector",
            [CIVector vectorWithX:-0.2126*f Y:-0.7152*f Z:1.0-0.0722*f W:0.0],
        @"inputAVector",
            [CIVector vectorWithX:0.0 Y:0.0 Z:0.0 W:1.0],
        @"inputBiasVector",
            [CIVector vectorWithX:1.0 Y:1.0 Z:1.0 W:0.0],
        nil];
    if (filter) [filters addObject:filter];

    // Step 3: Re-apply gamma
    filter = [CIFilter filterWithName:@"CIGammaAdjust"
        keysAndValues:@"inputPower",
        [NSNumber numberWithDouble:1.6], nil];
    if (filter) [filters addObject:filter];
    return filters;
}

// The choice made for a scroll view. Selectors are the same in every file that includes
// this header, so a view put over the pages in another file finds the state stored here.
#define TSPreviewInversionStateKey sel_getUid("tsPreviewInversionState")
// Set on the preview window while it is in full screen. The window's own appearance
// is dark then, like Preview.app, even when the system is light.
#define TSPreviewFullScreenDarkKey sel_getUid("tsPreviewFullScreenDark")

// Whether the pages of a PDF view are drawn inverted. PDFKit draws pages on its own
// threads, so the choice is kept on the PDF view itself, where those threads read it.
#define TSPreviewPagesInvertedKey sel_getUid("tsPreviewPagesInverted")
static inline BOOL TSPreviewPagesInverted(NSView *pdfView) {
    return [objc_getAssociatedObject(pdfView, TSPreviewPagesInvertedKey) boolValue];
}

// A dark preview inverts the pages as PDFKit draws them, in the bitmaps that hold the page
// at the resolution of the screen. A filter on a view would not do: PDFKit magnifies
// through the clip view's own layer transform, so a filter on the clip view, the document
// view or a page view is rendered at the page's unmagnified size, and the pages blurred
// when zoomed in (6.00 beta 4). The same three filters run in the same color space as a
// filter on a view, so the colors do not change. The page is drawn on white first, as on
// PDFKit's paper. The returned image is owned by the caller; NULL if it cannot be made.
static inline CGImageRef TSPreviewCreateInvertedImage(CGImageRef image) CF_RETURNS_RETAINED {
    static CIContext *context;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ context = [CIContext contextWithOptions:@{kCIContextCacheIntermediates: @NO}]; });
    if (!image) return NULL;
    CGColorSpaceRef sRGB = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CIImage *result = [CIImage imageWithCGImage:image options:@{kCIImageColorSpace: (__bridge id)sRGB}];
    CGRect extent = result.extent;
    for (CIFilter *filter in TSPreviewInversionFilters()) {
        [filter setValue:result forKey:kCIInputImageKey];
        result = filter.outputImage;
    }
    CGImageRef inverted = result ? [context createCGImage:result fromRect:extent format:kCIFormatRGBA8 colorSpace:sRGB] : NULL;
    CGColorSpaceRelease(sRGB);
    return inverted;
}

// The views TeXShop puts over the pages of a preview (link popups, the magnifying glass, the
// rubber band) are drawn light and carry the filters of a dark preview, as the pages are
// inverted as they are drawn. They are kept on the PDF view, so a change of the choice reaches
// them too.
#define TSPreviewOverlaysKey sel_getUid("tsPreviewOverlays")
static inline void TSLightenPreviewOverlay(NSView *overlay, BOOL invert) {
    NSAppearance *light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    if (overlay.appearance != light) overlay.appearance = light;
    NSArray *wanted = invert ? TSPreviewInversionFilters() : @[];
    if (overlay.contentFilters.count != wanted.count) overlay.contentFilters = wanted;
}
static inline void TSLightenPreviewOverlays(PDFView *pdfView, BOOL invert) {
    NSHashTable *overlays = objc_getAssociatedObject(pdfView, TSPreviewOverlaysKey);
    for (NSView *overlay in overlays.allObjects)
        if (overlay.superview == pdfView.documentView) TSLightenPreviewOverlay(overlay, invert);
}

// The page overlays of a preview (TSPreviewPageOverlay.m): over a dark preview they cover a
// page PDFKit has just added until its tiles are drawn, and show the selection.
@protocol TSPreviewPageOverlays <PDFPageOverlayViewProvider>
- (instancetype)initWithView:(PDFView *)view;
- (void)tsPageDrawn:(PDFPage *)page;
- (void)tsShowSelections;
- (void)tsSetInverted:(BOOL)inverted;
@end
#define TSPreviewPageOverlaysKey sel_getUid("tsPreviewPageOverlays")
static inline id<TSPreviewPageOverlays> TSPreviewPageOverlaysOf(PDFView *view) {
    return objc_getAssociatedObject(view, TSPreviewPageOverlaysKey);
}
// Told by -drawPage:toContext: of a dark preview, on PDFKit's drawing threads.
static inline void TSPreviewPageDrawn(PDFView *view, PDFPage *page) {
    __weak PDFView *weakView = view;
    __weak PDFPage *weakPage = page;
    dispatch_async(dispatch_get_main_queue(), ^{
        PDFView *strongView = weakView;
        PDFPage *strongPage = weakPage;
        if (strongView && strongPage) [TSPreviewPageOverlaysOf(strongView) tsPageDrawn:strongPage];
    });
}
static inline void TSPreviewShowSelections(PDFView *view) {
    [TSPreviewPageOverlaysOf(view) tsShowSelections];
}

// The selection effect layers are made with the page view and prepared when it is added.
// As a safeguard, should PDFKit make one later, a PDF view of a preview prepares its page
// views again when its selection changes, at once and once more after PDFKit has updated
// its layers. The method is added to PDFView once; the
// observer is removed when the PDF view is released.
static void TSPreviewSelectionChanged(__unsafe_unretained PDFView *self, SEL _cmd, NSNotification *note) {
    (void)_cmd; (void)note;
    __weak PDFView *weakView = self;
    void (^prepare)(void) = ^{
        PDFView *view = weakView;
        if (!view) return;
        // The page overlays of a dark preview show the selection (TSPreviewShowSelections).
        TSPreviewShowSelections(view);
    };
    prepare();
    dispatch_async(dispatch_get_main_queue(), prepare);
}
static inline void TSWatchPreviewSelection(PDFView *pdfView) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        class_addMethod(PDFView.class, sel_getUid("tsPreviewSelectionChanged:"), (IMP)TSPreviewSelectionChanged, "v@:@");
    });
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center removeObserver:pdfView name:PDFViewSelectionChangedNotification object:pdfView];
    [center addObserver:pdfView selector:sel_getUid("tsPreviewSelectionChanged:") name:PDFViewSelectionChangedNotification object:pdfView];
}

// A knob takes its color from the system. In Dark Mode that knob is light, and on a light
// page it is white on white. Preview.app draws a gray knob on a light page (macOS 27 Dark,
// the knob about 155,155,155). The same light knob on a legacy track is nearly the color of
// the light gutter beside the page (measured on macOS 26 Dark: knob 244 on track 230). The
// knob follows the pages, overlay or legacy: dark while they are light, light while they
// are inverted.
static inline BOOL TSPreviewFullScreenChromeIsDark(NSView *view) {
    return view.window != nil && objc_getAssociatedObject(view.window, TSPreviewFullScreenDarkKey) != nil;
}

static inline void TSPreviewMatchScrollerKnob(NSScrollView *scrollView, BOOL invert) {
    NSScrollerKnobStyle style = invert ? NSScrollerKnobStyleLight : NSScrollerKnobStyleDark;
    scrollView.scrollerKnobStyle = style;
    scrollView.verticalScroller.knobStyle = style;
    scrollView.horizontalScroller.knobStyle = style;
}

// A color of a light page as it shows on a dark one: the same filters as the pages, in the
// same color space. A color with alpha is taken over white paper. The results are kept.
static inline NSColor *TSPreviewInvertedColor(NSColor *color) {
    static NSMutableDictionary<NSString *, NSColor *> *known;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ known = [NSMutableDictionary dictionary]; });
    __block NSColor *light = nil;
    [[NSAppearance appearanceNamed:NSAppearanceNameAqua] performAsCurrentDrawingAppearance:^{
        light = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    if (!light) return color;
    CGFloat alpha = light.alphaComponent;
    unsigned char pixel[4] = {
        (unsigned char)lround(255 * fmin(1, fmax(0, light.redComponent * alpha + 1 - alpha))),
        (unsigned char)lround(255 * fmin(1, fmax(0, light.greenComponent * alpha + 1 - alpha))),
        (unsigned char)lround(255 * fmin(1, fmax(0, light.blueComponent * alpha + 1 - alpha))), 255};
    NSString *name = [NSString stringWithFormat:@"%d %d %d", pixel[0], pixel[1], pixel[2]];
    @synchronized (known) {
        NSColor *found = known[name];
        if (found) return found;
    }
    CGColorSpaceRef sRGB = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef in = CGBitmapContextCreate(pixel, 1, 1, 8, 4, sRGB, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGImageRef image = in ? CGBitmapContextCreateImage(in) : NULL;
    CGImageRef inverted = TSPreviewCreateInvertedImage(image);
    unsigned char out[4] = {0, 0, 0, 255};
    CGContextRef read = CGBitmapContextCreate(out, 1, 1, 8, 4, sRGB, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (read && inverted) CGContextDrawImage(read, CGRectMake(0, 0, 1, 1), inverted);
    NSColor *result = [NSColor colorWithSRGBRed:out[0] / 255.0 green:out[1] / 255.0 blue:out[2] / 255.0 alpha:1];
    if (read) CGContextRelease(read);
    if (inverted) CGImageRelease(inverted);
    if (image) CGImageRelease(image);
    if (in) CGContextRelease(in);
    CGColorSpaceRelease(sRGB);
    @synchronized (known) { known[name] = result; }
    return result;
}

// The gutter around the pages of a preview whose look is not the window's, as a dark preview in
// a light window or a light one in a dark window, takes the gutter color of the preview's look
// (TSPreviewGutter in TSPreviewPageOverlay.m): PDFKit's color for it in the light appearance,
// inverted for a dark preview. It lies in the clip view under the document view; one color does
// not blur when PDFKit magnifies the clip view. The scroll view keeps PDFKit's background color,
// which the blur under the toolbar takes, so the toolbar keeps the window's look. Full screen
// keeps the gutter of a light preview on the dark window.
@protocol TSPreviewGutter
- (void)setColor:(NSColor *)color;
// Covers the document view and the visible area of the clip view it is in.
- (void)follow;
@end
#define TSPreviewGutterKey sel_getUid("tsPreviewGutter")
static inline void TSPreviewPlaceGutter(NSScrollView *scrollView, BOOL invert) {
    NSView<TSPreviewGutter> *gutter = objc_getAssociatedObject(scrollView, TSPreviewGutterKey);
    NSClipView *clip = scrollView.contentView;
    NSString *window = [scrollView.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    BOOL darkWindow = [window isEqualToString:NSAppearanceNameDarkAqua];
    BOOL wanted = clip && (invert || (darkWindow && !TSPreviewFullScreenChromeIsDark(scrollView)));
    if (!wanted) {
        gutter.hidden = YES;
        return;
    }
    if (!gutter) {
        Class gutterClass = NSClassFromString(@"TSPreviewGutter");
        if (!gutterClass) return;
        gutter = [[gutterClass alloc] initWithFrame:NSZeroRect];
        objc_setAssociatedObject(scrollView, TSPreviewGutterKey, gutter, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (gutter.superview != clip || clip.subviews.firstObject != gutter)
        [clip addSubview:gutter positioned:NSWindowBelow relativeTo:nil];
    NSColor *light = NSColor.underPageBackgroundColor;
    __block NSColor *color = nil;
    [[NSAppearance appearanceNamed:NSAppearanceNameAqua] performAsCurrentDrawingAppearance:^{
        color = [light colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    if (invert) color = TSPreviewInvertedColor(color);
    [gutter setColor:color];
    [gutter follow];
    gutter.hidden = NO;
}

// Share the same PDF page treatment between the document and Experiment previews.
// Scroll bars take no explicit appearance and no filters. Their knob is chosen by
// TSPreviewMatchScrollerKnob. On macOS 27 an overlay scroller's effective appearance
// copies the clip view and the document view, so those two take no appearance and no
// filters. The pages are inverted as they are drawn; no view PDFKit magnifies carries a
// filter, which would blur them. The gutter follows the pages (TSPreviewPlaceGutter). The
// views of the scroll view, and so the band under the toolbar, keep the window's look, and
// TeXShop leaves PDFKit's own views and layers as PDFKit made them.
static inline void TSApplyPreviewInversion(NSScrollView *scrollView, BOOL invert) {
    if (!scrollView) return;
    scrollView.appearance = nil;
    scrollView.contentFilters = @[];
    NSView *documentView = scrollView.documentView;
    documentView.appearance = nil;
    documentView.contentFilters = @[];
    TSPreviewPlaceGutter(scrollView, invert);
    TSPreviewMatchScrollerKnob(scrollView, invert);
    objc_setAssociatedObject(scrollView, TSPreviewInversionStateKey, @(invert),
        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // The PDF view the scroll view belongs to draws its pages inverted or not; when that
    // changes, its pages are drawn again.
    NSView *pdfView = scrollView.superview;
    while (pdfView && ![pdfView isKindOfClass:PDFView.class]) pdfView = pdfView.superview;
    if (!pdfView) return;
    PDFView *preview = (PDFView *)pdfView;
    TSLightenPreviewOverlays(preview, invert);
    [TSPreviewPageOverlaysOf(preview) tsSetInverted:invert];
    TSWatchPreviewSelection(preview);
    if (TSPreviewPagesInverted(preview) != invert) {
        objc_setAssociatedObject(preview, TSPreviewPagesInvertedKey, @(invert), OBJC_ASSOCIATION_RETAIN);
        TSRedrawPreviewPages(preview);
    }
    TSPreviewShowSelections(preview);
}

// Applies the choice again, as after -setDocument:, which puts a new document view in.
static inline void TSReapplyPreviewInversion(NSScrollView *scrollView) {
    NSNumber *invert = objc_getAssociatedObject(scrollView, TSPreviewInversionStateKey);
    if (!invert) return;
    TSApplyPreviewInversion(scrollView, invert.boolValue);
}

// While a preview window is in full screen its appearance is dark, including when the
// system is light. Scroll views that already follow the preview choice are told again,
// so the area around a light page follows that dark window. Pages are not inverted by
// this. Leaving full screen clears the appearance and tells those scroll views again.
static void TSPreviewReapplyFullScreenInView(NSView *view) {
    if ([view isKindOfClass:NSScrollView.class]) {
        NSNumber *invert = objc_getAssociatedObject(view, TSPreviewInversionStateKey);
        if (invert)
            TSApplyPreviewInversion((NSScrollView *)view, invert.boolValue);
    }
    NSArray<NSView *> *subviews = [view.subviews copy];
    for (NSView *subview in subviews)
        TSPreviewReapplyFullScreenInView(subview);
}

static inline void TSPreviewUseDarkFullScreenChrome(NSWindow *window, BOOL dark) {
    if (!window) return;
    objc_setAssociatedObject(window, TSPreviewFullScreenDarkKey, dark ? @YES : nil,
        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    window.appearance = dark ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : nil;
    if (window.contentView)
        TSPreviewReapplyFullScreenInView(window.contentView);
}

// Puts a view of TeXShop over the pages of a preview (see TSLightenPreviewOverlay).
static inline void TSPreviewAddOverlay(PDFView *pdfView, NSView *overlay) {
    NSView *documentView = pdfView.documentView;
    if (!overlay || !documentView) return;
    if (overlay.superview != documentView) [documentView addSubview:overlay];
    NSHashTable *overlays = objc_getAssociatedObject(pdfView, TSPreviewOverlaysKey);
    if (!overlays) {
        overlays = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(pdfView, TSPreviewOverlaysKey, overlays, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [overlays addObject:overlay];
    NSNumber *invert = objc_getAssociatedObject(documentView.enclosingScrollView, TSPreviewInversionStateKey);
    if (invert) TSLightenPreviewOverlay(overlay, invert.boolValue);
}

// -setDocument: puts a new document view in. The choice is applied to it at once. PDFKit asks
// for the page overlays only when it lays out a document, so they are given before. The
// document preview and the Experiment preview set their documents through this.
static inline void TSPreviewSetDocument(PDFView *view, void (NS_NOESCAPE ^set)(void)) {
    if (!view.pageOverlayViewProvider) {
        Class provider = NSClassFromString(@"TSPreviewPageOverlayProvider");
        id<TSPreviewPageOverlays> overlays = provider ? [(id<TSPreviewPageOverlays>)[provider alloc] initWithView:view] : nil;
        if (overlays) {
            objc_setAssociatedObject(view, TSPreviewPageOverlaysKey, overlays, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.pageOverlayViewProvider = overlays;
        }
    }
    set();
    // With page overlays, AppKit lays out a window that does not use Auto Layout again before it
    // tells where its content lies; until then it reported a content layout rect below the
    // window, which the band under the toolbar and the link popups read.
    if (view.pageOverlayViewProvider && view.window) [view.window layoutIfNeeded];
    TSReapplyPreviewInversion(view.documentView.enclosingScrollView);
}
