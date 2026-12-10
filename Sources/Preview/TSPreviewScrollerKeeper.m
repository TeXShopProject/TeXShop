// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSPageBoxGeometry.h"
#import "TSPreviewScrollerKeeper.h"
#import <objc/runtime.h>

static void *TSPreviewScrollerKeeperKey = &TSPreviewScrollerKeeperKey;
static void *TSPreviewScrollerContext = &TSPreviewScrollerContext;
static void *TSPreviewInsetsContext = &TSPreviewInsetsContext;
static void *TSPreviewWindowLayoutContext = &TSPreviewWindowLayoutContext;

// The text shown at a place in the visible area, as a point on a page.
typedef struct {
    BOOL valid;
    __unsafe_unretained PDFPage *page;
    NSPoint point;
} TSPreviewText;

static NSScrollView *TSScroll(PDFView *view)
{
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    return [scroll.contentView isKindOfClass:[NSClipView class]] && scroll.superview == view ? scroll : nil;
}

// Places are measured in the clip view's own coordinates, from the top edge of its bounds,
// so that they do not depend on whether its frame has caught up with its bounds yet.

// The size of a point of the view in the clip view: the magnification.
static CGFloat TSUnit(NSClipView *clip)
{
    return NSHeight(clip.frame) > 0 ? NSHeight(clip.bounds) / NSHeight(clip.frame) : 1;
}

static CGFloat TSTop(NSClipView *clip)
{
    return clip.isFlipped ? NSMinY(clip.bounds) : NSMaxY(clip.bounds);
}

// Whether the scroll view has content insets. Then AppKit puts the scroller over the
// bottom inset, and a scroller that comes or goes during a resize can be seen in a state
// that PDFKit is about to change again (measured on macOS 14 and 15, and in the test with
// a document view that is not flipped): the text noted then is not the text at the top.
// The views are left to PDFKit then, as before. The Preview views have no content insets
// (measured on macOS 14, 15 and 26), except for a moment while the window's height changes,
// and except for the band under the toolbar of a window whose content runs under it (macOS 26
// and later). Such a view is left to PDFKit too. On macOS 26 its text does move when a
// scroller comes or goes (#53); that happens when the view changes its size, and then
// TSPreviewChangeSize keeps the text.
static BOOL TSHasInsets(NSScrollView *scroll)
{
    NSEdgeInsets insets = scroll.contentInsets;
    return insets.top != 0 || insets.bottom != 0;
}

// Above unit scale, PDFKit stores the top inset in the clip view's bounds and then
// magnifies it, so the property is the toolbar band divided by the magnification.
// At unit scale and below, the property is that band in screen points. Dividing
// there subtracts the band twice.
static CGFloat TSMag(NSScrollView *scroll)
{
    CGFloat magnification = scroll.magnification;
    return (isfinite(magnification) && magnification > 0.01) ? magnification : 1;
}

static CGFloat TSPDFKitTopInsetScreen(NSScrollView *scroll);

static CGFloat TSTopInsetScreen(NSScrollView *scroll)
{
    CGFloat magnification = TSMag(scroll);
    CGFloat top = scroll.contentInsets.top;
    return magnification > 1 ? top * magnification : top;
}

// The height of the area where the text can be seen, in points.
static CGFloat TSVisibleHeight(NSScrollView *scroll)
{
    return NSHeight(scroll.contentView.frame) - TSTopInsetScreen(scroll) - scroll.contentInsets.bottom;
}

// The text shown a distance below the top edge of the clip view, in the middle of its width.
static TSPreviewText TSTextAt(PDFView *view, NSScrollView *scroll, CGFloat below)
{
    TSPreviewText text = {0};
    NSClipView *clip = scroll.contentView;
    if (view.document.pageCount == 0 || NSIsEmptyRect(clip.bounds))
        return text;
    CGFloat y = TSTop(clip) + (clip.isFlipped ? below : -below) * TSUnit(clip);
    NSPoint point = [view convertPoint:NSMakePoint(NSMidX(clip.bounds), y) fromView:clip];
    PDFPage *page = [view pageForPoint:point nearest:YES];
    if (page == nil)
        return text;
    text.valid = YES;
    text.page = page;
    text.point = [view convertPoint:point toPage:page];
    return text;
}

// How far the text lies below the top edge of the clip view, in points.
static CGFloat TSTextBelowTop(PDFView *view, NSScrollView *scroll, TSPreviewText text)
{
    NSClipView *clip = scroll.contentView;
    NSPoint point = [clip convertPoint:[view convertPoint:text.point fromPage:text.page] fromView:view];
    return (clip.isFlipped ? point.y - TSTop(clip) : TSTop(clip) - point.y) / TSUnit(clip);
}

// Moves the text up by a distance, as far as the document allows.
static void TSMoveTextUp(NSScrollView *scroll, CGFloat distance)
{
    NSClipView *clip = scroll.contentView;
    if (fabs(distance) < 0.01 || NSIsEmptyRect(clip.bounds) || NSHeight(clip.frame) <= 0)
        return;
    NSRect bounds = clip.bounds;
    bounds.origin.y += (clip.isFlipped ? distance : -distance) * TSUnit(clip);
    NSPoint target = TSPreviewConstrainedOrigin(clip, bounds);
    if (!NSEqualPoints(target, clip.bounds.origin)) {
        [clip scrollToPoint:target];
        [scroll reflectScrolledClipView:clip];
    }
}

// The height of the band under the toolbar and the title bar of a window whose content runs
// under them (macOS 26 and later). The safe area of the content view of the window keeps it
// while the window changes its size; the top inset of the scroll view and the frames of the
// views can be seen in a state of the resize that AppKit is about to change again (measured
// in macOS 15.6.1 and 26.6.2). A pane of the window can add a band of its own right below
// the toolbar, as the annotation toolbar over the Preview side of the window that shows the
// source and the Preview (#82); it is in the additional safe area of that pane.
static CGFloat TSToolbarBand(NSView *view)
{
    NSWindow *window = view.window;
    if (!window || !(window.styleMask & NSWindowStyleMaskFullSizeContentView))
        return 0;
    NSView *content = window.contentView;
    CGFloat band = fmax(0, content.safeAreaInsets.top);
    for (NSView *up = view; up != nil && up != content; up = up.superview)
        band += fmax(0, up.additionalSafeAreaInsets.top);
    return band;
}

// How far below the top edge of the clip view the text can be read, in points: the part of
// the band that lies over the view. Asked when the view has its new size.
static CGFloat TSReadableBelow(NSScrollView *scroll, CGFloat band)
{
    NSClipView *clip = scroll.contentView;
    NSView *content = clip.window.contentView;
    if (band <= 0 || !content)
        return 0;
    NSRect frame = [content convertRect:clip.bounds fromView:clip];
    CGFloat distance = content.isFlipped ? NSMinY(frame) - NSMinY(content.bounds) : NSMaxY(content.bounds) - NSMaxY(frame);
    return fmin(fmax(0, band - distance), NSHeight(clip.frame));
}

// Draws the window color under the toolbar band of a magnified PDF scroll view, down to the
// first page or the bottom of the band, whichever comes first. At the top of a light page
// the glass would otherwise sample the light gutter and the toolbar would turn light. A
// scrolled page moves above this view, so the glass takes the page color. The margin above
// the first page, below the band, is left to PDFKit's gutter: painted in the window color
// it ran into the band and the page seemed to touch the toolbar (macOS 27.2). The view
// clips: on macOS 14 and later a view draws outside its bounds unless it clips, and that
// would cover the page. Clicks pass through.
// On screen it covers the vertical scroller although the scroller lies above it among the
// subviews of the scroll view (#85, 119% with Fit to Window at opening, macOS 27.2), so the
// scroller starts at the bottom of the band, where this view ends (TSPreviewPlaceScrollers).
@interface TSPreviewToolbarShield : NSView
@end

@implementation TSPreviewToolbarShield
- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    NSAppearance *appearance = self.window.effectiveAppearance;
    if (!appearance) appearance = NSApp.effectiveAppearance;
    [appearance performAsCurrentDrawingAppearance:^{
        [[NSColor.windowBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace] setFill];
        NSRectFill(self.bounds);
    }];
}
@end

static void *TSPreviewToolbarShieldKey = &TSPreviewToolbarShieldKey;

// Blurs the pages under the whole band of the single window (macOS 26 and later). There the
// toolbar follows the divider between the source and the Preview, and AppKit blurs the
// Preview's part of the band as a column of Mail: its blur fades out and stops about 8 points
// above the bottom of the band, so the pages showed sharp under the lower part of the
// toolbar (measured on macOS 27.2). This view lies under that blur and covers the band, as
// the band of the Preview window and of the source are covered. Under the toolbar of full
// screen that came down with the menu bar, TSPreviewToolbarBackdrop covers the pages.
// Clicks pass through.
@interface TSPreviewBandGround : NSVisualEffectView
@end

@implementation TSPreviewBandGround
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (BOOL)mouseDownCanMoveWindow { return YES; }
@end

static void *TSPreviewBandGroundKey = &TSPreviewBandGroundKey;
// Set on AppKit's blur under the band while TSPreviewBandGround hides it.
static void *TSPreviewHiddenPocketKey = &TSPreviewHiddenPocketKey;

// AppKit's blur under the band in a scroll view (NSScrollPocket).
static NSArray<NSView *> *TSScrollPockets(NSScrollView *scroll)
{
    NSMutableArray<NSView *> *pockets = [NSMutableArray array];
    for (NSView *subview in scroll.subviews)
        if ([NSStringFromClass(subview.class) isEqualToString:@"NSScrollPocket"])
            [pockets addObject:subview];
    return pockets;
}

// The toolbar of a window in full screen, which is then in a window of its own. When the menu
// bar comes down at the top of the screen, that window comes down with it over the pages,
// while the scroll view keeps its insets; it goes up again with the menu bar.
static NSWindow *TSFullScreenToolbarWindow(NSWindow *window)
{
    if (!window || !(window.styleMask & NSWindowStyleMaskFullScreen) || !window.toolbar.isVisible)
        return nil;
    for (NSToolbarItem *item in window.toolbar.items) {
        NSWindow *other = item.view.window;
        if (other && other != window)
            return other;
    }
    return nil;
}

// Paints the window color under the band over a Preview of the single window inside the
// window of the toolbar in full screen, as AppKit paints the color under the band over the
// source there. When the menu bar comes down, the window server moves that window down over
// the pages, and AppKit shifts the row of the toolbar in it, so this view comes down with
// the toolbar and covers the pages down to its bottom; it goes up with it. Painted from the
// Preview after each move of that window, the color came a frame late and stopped short
// near the end, since the window's frame follows the window server a frame late and settles
// some frames after the window (measured on macOS 27.2). While the toolbar is at the top, it
// ends at the bottom of the band, as TSPreviewBandGround under it. Clicks pass through.
@interface TSPreviewToolbarBackdrop : NSView
@end

@implementation TSPreviewToolbarBackdrop
- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    NSAppearance *appearance = self.window.effectiveAppearance;
    if (!appearance) appearance = NSApp.effectiveAppearance;
    [appearance performAsCurrentDrawingAppearance:^{
        [[NSColor.windowBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace] setFill];
        NSRectFill(self.bounds);
    }];
}
@end

// The row of the toolbar in the window of the toolbar in full screen, and the view of that
// row which holds the items: the subview of the window's content view that holds the items,
// and its subview that does. AppKit puts the color under the band over the source in that
// row, below the items.
static BOOL TSFullScreenToolbarRow(NSWindow *window, NSWindow *toolbarWindow, NSView **row, NSView **items)
{
    NSView *content = toolbarWindow.contentView;
    if (!content)
        return NO;
    for (NSToolbarItem *item in window.toolbar.items) {
        NSView *view = item.view, *below = nil;
        if (view.window != toolbarWindow)
            continue;
        while (view.superview && view.superview != content) {
            below = view;
            view = view.superview;
        }
        if (view.superview != content || !below)
            return NO;
        *row = view;
        *items = below;
        return YES;
    }
    return NO;
}

@interface TSPreviewScrollerKeeper ()
@property (weak) PDFView *view;
// Held so that the observation can always be removed.
@property (strong, nullable) NSScrollView *scrollView;
@property (strong, nullable) PDFPage *page;
@property NSPoint point;
@property BOOL pending;
// While the magnification changes, the text is put in place afterwards.
@property NSInteger suspended;
// The text that the last change of the size kept at the top, and where the view was then,
// at which magnification.
@property (strong, nullable) PDFPage *keptPage;
@property NSPoint keptPoint;
@property CGFloat keptBelow;
// How much of the band lay over the view after the last change of its size, and the height of
// the band then.
@property BOOL hasReadableBelow;
@property CGFloat readableBelow;
@property CGFloat readableBand;
// The part of the band over the view is checked again once the views are laid out: while this
// turn of the event loop lasts, and when the view is laid out in it.
@property BOOL checkScheduled;
@property BOOL checkPending;
@property NSPoint keptOrigin;
@property CGFloat keptScale;
// The clip whose bounds are watched so the band over the toolbar can follow scrolling.
@property (strong, nullable) NSClipView *observedClip;
// While the top inset and the band are being put in place, a bounds change from that
// scroll does not start the work again.
@property BOOL placingGround;
// The window whose area below the toolbar is watched: the toolbar can be shown or hidden, in
// full screen too, without a change of the size of the view (#85).
@property (weak, nullable) NSWindow *observedWindow;
@property CGFloat observedBand;
// The band changed while a change of the size was still being settled: the top inset and the
// scrollers are placed again once it is.
@property BOOL bandChangePending;
// The top inset and the band were placed before AppKit finished laying out the scrollers and
// the pages (a change of scale, the toolbar shown or hidden). They are placed once more on the
// next turn of the event loop, when the frames are final.
@property BOOL placeAgainScheduled;
// The window color under the band in the window of the toolbar in full screen.
@property (strong, nullable) TSPreviewToolbarBackdrop *toolbarBackdrop;
- (void)placeToolbarGround;
- (void)placeToolbarGroundAgainSoon;
@end

static void *TSSidesSeparatorShiftKey = &TSSidesSeparatorShiftKey;
static void *TSSidesSeparatorWatchKey = &TSSidesSeparatorWatchKey;

// What places the line again in a window: its split views resizing their parts, and the turns
// of the event loop after that, once AppKit has drawn the window and laid out the toolbar.
// The observations end when the window goes.
@interface TSSidesSeparatorWatch : NSObject
@property (nonatomic, strong, nullable) id observer;
@property (nonatomic) CFRunLoopObserverRef turns;
@property (nonatomic) NSInteger turnsLeft;
@end

@implementation TSSidesSeparatorWatch
- (void)dealloc
{
    if (_observer)
        [NSNotificationCenter.defaultCenter removeObserver:_observer];
    if (_turns) {
        CFRunLoopObserverInvalidate(_turns);
        CFRelease(_turns);
    }
}
@end

// In the band of the single window AppKit parts the background of the source from the one of
// the Preview at the trailing edge of the divider between them, and draws the line of the
// toolbar item that follows the divider (NSTrackingSeparatorToolbarItem) at its leading edge
// (measured on macOS 27.2). Made for a divider of a point, they are as far apart as the
// divider is wide: with the Preview on the right, its blur began some points after the line,
// with a strip of the source's color between them (#93). The line goes to the trailing
// edge, where the two backgrounds meet, with the Preview on either side, while both sides of
// the divider are shown; with a side folded away AppKit puts the line between the items, and
// it stays there. The line is found at the leading edge of the divider, in the window or in
// the window of the toolbar in full screen; a line moved before and no longer there is put
// back. It is placed again whenever the Preview places its band, whenever a split view of
// the window resizes its parts (a drag, a fold, the sides changing places), and after the
// toolbar is put together again.
void TSAlignToolbarSeparators(NSWindow *window)
{
    if (!window)
        return;
    BOOL single = NO;
    if (@available(macOS 26.0, *))
        single = [window isKindOfClass:NSClassFromString(@"TSFullSplitWindow")];
    NSMutableArray<NSValue *> *dividers = [NSMutableArray array]; // x of the leading edge on screen, shift
    if (single)
        for (NSToolbarItem *item in window.toolbar.items) {
            if (![item isKindOfClass:NSTrackingSeparatorToolbarItem.class])
                continue;
            NSTrackingSeparatorToolbarItem *tracking = (NSTrackingSeparatorToolbarItem *)item;
            NSSplitView *split = tracking.splitView;
            NSInteger index = tracking.dividerIndex;
            if (split.window != window || !split.isVertical || index < 0 || index + 1 >= (NSInteger)split.subviews.count)
                continue;
            // The divider between the source and the Preview, not one inside a side.
            BOOL inside = NO;
            for (NSView *ancestor = split.superview; ancestor; ancestor = ancestor.superview)
                if ([ancestor isKindOfClass:NSSplitView.class] && ((NSSplitView *)ancestor).isVertical)
                    inside = YES;
            if (inside)
                continue;
            NSView *before = split.subviews[index], *after = split.subviews[index + 1];
            BOOL shown = YES;
            for (NSView *side in @[before, after])
                if (side.hidden || NSWidth(side.frame) < 1 || [split isSubviewCollapsed:side])
                    shown = NO;
            if (!shown)
                continue;
            NSRect leading = [split convertRect:before.frame toView:nil];
            CGFloat x = NSMaxX([window convertRectToScreen:leading]);
            [dividers addObject:[NSValue valueWithPoint:NSMakePoint(x, split.dividerThickness)]];
        }
    if (single && !objc_getAssociatedObject(window, TSSidesSeparatorWatchKey)) {
        TSSidesSeparatorWatch *watch = [TSSidesSeparatorWatch new];
        __weak NSWindow *weakWindow = window;
        watch.observer = [NSNotificationCenter.defaultCenter addObserverForName:NSSplitViewDidResizeSubviewsNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                NSWindow *strong = weakWindow;
                if (strong && ((NSView *)note.object).window == strong)
                    TSAlignToolbarSeparatorsSoon(strong);
            }];
        __weak TSSidesSeparatorWatch *weakWatch = watch;
        // After Core Animation's commit, which ends the drawing of the turn.
        watch.turns = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, INT_MAX, ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
            TSSidesSeparatorWatch *strongWatch = weakWatch;
            if (!strongWatch || strongWatch.turnsLeft <= 0)
                return;
            strongWatch.turnsLeft--;
            TSAlignToolbarSeparators(weakWindow);
        });
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch.turns, kCFRunLoopCommonModes);
        objc_setAssociatedObject(window, TSSidesSeparatorWatchKey, watch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray<NSView *> *stack = [NSMutableArray array];
    if (window.contentView.superview)
        [stack addObject:window.contentView.superview];
    NSWindow *toolbarWindow = TSFullScreenToolbarWindow(window);
    if (toolbarWindow.contentView.superview)
        [stack addObject:toolbarWindow.contentView.superview];
    while (stack.count) {
        NSView *view = stack.lastObject;
        [stack removeLastObject];
        if (![NSStringFromClass(view.class) isEqualToString:@"NSSeparatorToolbarItemView"]) {
            if (![view isKindOfClass:NSScrollView.class])
                [stack addObjectsFromArray:view.subviews];
            continue;
        }
        NSRect onScreen = [view.window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
        CGFloat shift = 0;
        for (NSValue *divider in dividers)
            if (fabs(NSMidX(onScreen) - divider.pointValue.x) < 2)
                shift = divider.pointValue.y;
        BOOL moved = objc_getAssociatedObject(view, TSSidesSeparatorShiftKey) != nil;
        if (shift > 0) {
            view.wantsLayer = YES;
            view.layer.affineTransform = CGAffineTransformMakeTranslation(shift, 0);
            objc_setAssociatedObject(view, TSSidesSeparatorShiftKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (moved) {
            view.layer.affineTransform = CGAffineTransformIdentity;
            objc_setAssociatedObject(view, TSSidesSeparatorShiftKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

// Now, and again at the end of the next turns of the event loop, once AppKit has laid out the
// toolbar and the split views: the views of the items of a toolbar put together again come
// with the next drawing of the window.
void TSAlignToolbarSeparatorsSoon(NSWindow *window)
{
    TSAlignToolbarSeparators(window);
    TSSidesSeparatorWatch *watch = window ? objc_getAssociatedObject(window, TSSidesSeparatorWatchKey) : nil;
    watch.turnsLeft = 3;
    if (watch.turns)
        CFRunLoopWakeUp(CFRunLoopGetMain());
}

@implementation TSPreviewScrollerKeeper

+ (void)installInView:(PDFView *)view
{
    TSPreviewScrollerKeeper *keeper = objc_getAssociatedObject(view, TSPreviewScrollerKeeperKey);
    if (keeper == nil) {
        keeper = [[TSPreviewScrollerKeeper alloc] initWithView:view];
        objc_setAssociatedObject(view, TSPreviewScrollerKeeperKey, keeper, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [keeper observeScrollView:TSScroll(view)];
    [keeper observeWindow:view.window];
    // A part of a split Preview taken out of its window would leave its window color in the
    // row of the toolbar, which goes back into the window when it leaves full screen.
    if (!view.window)
        [keeper.toolbarBackdrop removeFromSuperview];
}

+ (nullable TSPreviewScrollerKeeper *)keeperForView:(PDFView *)view
{
    return objc_getAssociatedObject(view, TSPreviewScrollerKeeperKey);
}

- (instancetype)initWithView:(PDFView *)view
{
    self = [super init];
    if (self)
        _view = view;
    return self;
}

- (void)dealloc
{
    [self observeScrollView:nil];
    [self observeWindow:nil];
    [_toolbarBackdrop removeFromSuperview];
}

- (void)observeWindow:(nullable NSWindow *)window
{
    NSWindow *old = self.observedWindow;
    if (window == old)
        return;
    [old removeObserver:self forKeyPath:@"contentLayoutRect" context:TSPreviewWindowLayoutContext];
    self.observedWindow = window;
    PDFView *view = self.view;
    self.observedBand = view ? TSToolbarBand(view) : 0;
    [window addObserver:self forKeyPath:@"contentLayoutRect" options:0 context:TSPreviewWindowLayoutContext];
}

- (void)observeClip:(nullable NSClipView *)clip
{
    if (clip == self.observedClip)
        return;
    if (self.observedClip)
        [NSNotificationCenter.defaultCenter removeObserver:self name:NSViewBoundsDidChangeNotification object:self.observedClip];
    self.observedClip = clip;
    if (!clip)
        return;
    clip.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(clipBoundsChanged:)
                                               name:NSViewBoundsDidChangeNotification object:clip];
}

- (void)observeScrollView:(nullable NSScrollView *)scrollView
{
    if (scrollView == self.scrollView)
        return;
    [self.scrollView removeObserver:self forKeyPath:@"hasHorizontalScroller" context:TSPreviewScrollerContext];
    [self.scrollView removeObserver:self forKeyPath:@"contentInsets" context:TSPreviewInsetsContext];
    [self observeClip:nil];
    self.scrollView = scrollView;
    self.pending = NO;
    [scrollView addObserver:self forKeyPath:@"hasHorizontalScroller" options:NSKeyValueObservingOptionPrior
                    context:TSPreviewScrollerContext];
    [scrollView addObserver:self forKeyPath:@"contentInsets" options:0 context:TSPreviewInsetsContext];
    [self observeClip:scrollView.contentView];
    [self placeToolbarGround];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context == TSPreviewWindowLayoutContext) {
        // Showing or hiding the toolbar changes the band but not always the size of the view,
        // which is then not laid out again. A change of the size is left to the layout.
        PDFView *view = self.view;
        if (!view || view.window != object)
            return;
        CGFloat band = TSToolbarBand(view);
        if (fabs(band - self.observedBand) < 0.25)
            return;
        if (self.checkPending)
            self.bandChangePending = YES;
        else {
            TSPreviewViewDidLayout(view);
            [self placeToolbarGroundAgainSoon];
        }
        return;
    }
    if (context == TSPreviewInsetsContext) {
        // In a window laid out with Auto Layout, AppKit gives the scroll view the part of the
        // band over it as its top inset once the views are laid out, and moves the text with
        // the edge of the inset. A change of the size that is still being settled puts its
        // text back at the top of the area where it can be read.
        if (self.checkPending)
            [self checkReadableTop];
        return;
    }
    if (context != TSPreviewScrollerContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    PDFView *view = self.view;
    NSScrollView *scroll = view ? TSScroll(view) : nil;
    if ([change[NSKeyValueChangeNotificationIsPriorKey] boolValue]) {
        // PDFKit is about to add or remove the scroller: note the text at the top edge.
        TSPreviewText text = (scroll == object && self.suspended == 0 && !TSHasInsets(scroll)) ?
            TSTextAt(view, scroll, 0) : (TSPreviewText){0};
        self.pending = text.valid;
        self.page = text.page;
        self.point = text.point;
        return;
    }
    if (!self.pending)
        return;
    self.pending = NO;
    PDFPage *page = self.page;
    self.page = nil;
    if (scroll != object || page.document != view.document)
        return;
    TSMoveTextUp(scroll, TSTextBelowTop(view, scroll, (TSPreviewText){YES, page, self.point}));
}


// A split view sets the sizes and the places of its parts one after the other, and PDFKit
// and Auto Layout lay out the views after that, so while a part changes its size, the part of
// the band over it may be read from a place that is about to change, and the place it was
// given may move again. Once the views are laid out, the text kept by the last change is put
// at the top of the area where it can be read: in the same turn of the event loop, and again
// whenever the view is laid out until the window has been drawn. Only a distance up to the
// height of the band is made good: a larger move is a deliberate one of the program, as to a
// page. The part of the band over the view is noted for the next change.
- (void)checkReadableTop
{
    PDFView *view = self.view;
    NSScrollView *scroll = view ? TSScroll(view) : nil;
    if (scroll == nil)
        return;
    CGFloat band = TSToolbarBand(view);
    CGFloat below = TSReadableBelow(scroll, band);
    PDFPage *kept = self.keptPage;
    if (band > 0 && kept.document == view.document) {
        CGFloat distance = TSTextBelowTop(view, scroll, (TSPreviewText){YES, kept, self.keptPoint}) - below;
        if (fabs(distance) >= 0.5 && fabs(distance) <= band) {
            TSMoveTextUp(scroll, distance);
            self.keptOrigin = scroll.contentView.bounds.origin;
            self.keptScale = view.scaleFactor;
        }
        self.keptBelow = below;
    }
    self.hasReadableBelow = YES;
    self.readableBelow = below;
    self.readableBand = band;
}

- (void)checkReadableTopLater
{
    self.checkPending = YES;
    if (self.checkScheduled)
        return;
    self.checkScheduled = YES;
    __weak TSPreviewScrollerKeeper *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        TSPreviewScrollerKeeper *keeper = weakSelf;
        keeper.checkScheduled = NO;
        if (!keeper.checkPending)
            return;
        [keeper checkReadableTop];
        // The window is laid out and drawn before the event loop waits again; AppKit can still
        // move the text then, as when it gives the scroll view a new top inset. The last check
        // comes after all of that.
        CFRunLoopObserverRef observer = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, false, LONG_MAX,
                                                                           ^(CFRunLoopObserverRef runLoopObserver, CFRunLoopActivity activity) {
            TSPreviewScrollerKeeper *last = weakSelf;
            if (last.checkPending && !last.checkScheduled) {
                // The inset follows a band that changed meanwhile before the text is put back.
                PDFView *view = last.view;
                if (last.bandChangePending && view) {
                    last.bandChangePending = NO;
                    TSPreviewViewDidLayout(view);
                }
                [last checkReadableTop];
                last.checkPending = NO;
            }
        });
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
        CFRelease(observer);
    });
}

// AppKit gives the clip view the scroll view's insets divided by the magnification once more,
// and stops a scroll there: a scroll with two fingers on a trackpad, placed by AppKit's
// concurrent scrolling, as well as constrainBoundsRect:. PDFKit applies the scroll view's top
// inset in the clip's bounds, so above unit scale the top of the document stopped short of the
// band, in the middle of it, and the glass showed the light gutter above the first page (#80).
// The clip view gets the scroll view's top inset, and both stop with the top of the document
// at the band. At unit scale and below AppKit's stop is the right one, and AppKit sets the
// insets again. Switching its adjustment back on does not recompute them, so they are first
// given AppKit's values.
static void TSPreviewMatchClipTopInset(NSScrollView *scroll, BOOL underToolbar)
{
    NSClipView *clip = scroll.contentView;
    CGFloat magnification = TSMag(scroll);
    NSEdgeInsets outer = scroll.contentInsets;
    NSEdgeInsets wanted = NSEdgeInsetsMake(outer.top / magnification, outer.left / magnification,
                                           outer.bottom / magnification, outer.right / magnification);
    if (underToolbar && magnification > 1) {
        wanted.top = outer.top;
        if (clip.automaticallyAdjustsContentInsets)
            clip.automaticallyAdjustsContentInsets = NO;
        if (!NSEdgeInsetsEqual(clip.contentInsets, wanted))
            clip.contentInsets = wanted;
    } else if (!clip.automaticallyAdjustsContentInsets) {
        clip.contentInsets = wanted;
        clip.automaticallyAdjustsContentInsets = YES;
    }
}

// AppKit puts the scrollers below the scroll view's top inset taken as screen points. Above
// unit scale that inset is the band divided by the magnification, and the vertical scroller
// ran up into the toolbar band (#85). The scrollers are moved down by the rest of the band,
// to its bottom, where the window color under the band ends: on screen that color covers
// the scroller, and a scroller column left out of it showed the band shorter (macOS 27.2).
static void TSPreviewPlaceScrollers(NSScrollView *scroll, CGFloat band)
{
    NSEdgeInsets insets = scroll.scrollerInsets;
    CGFloat wanted = band >= 1 ? fmax(0, band - scroll.contentInsets.top) : 0;
    if (wanted < 0.25)
        wanted = 0;
    if (fabs(insets.top - wanted) >= 0.25) {
        insets.top = wanted;
        scroll.scrollerInsets = insets;
    }
}

// The part of the toolbar band that lies over this scroll view, in screen points.
- (CGFloat)bandOverScroll:(NSScrollView *)scroll
{
    return TSReadableBelow(scroll, TSToolbarBand(self.view));
}

// Keeps the magnified top inset equal to the toolbar band on screen, and paints the
// window color under the band above the first page so a light gutter cannot light the glass.
- (void)placeToolbarGround
{
    if (self.placingGround)
        return;
    PDFView *view = self.view;
    NSScrollView *scroll = view ? TSScroll(view) : nil;
    NSClipView *clip = scroll.contentView;
    if (!scroll || !clip) {
        [self.toolbarBackdrop removeFromSuperview];
        return;
    }
    self.placingGround = YES;
    NSWindow *window = view.window;
    BOOL underToolbar = window && (window.styleMask & NSWindowStyleMaskFullSizeContentView);
    CGFloat magnification = TSMag(scroll);
    CGFloat band = underToolbar ? [self bandOverScroll:scroll] : 0;
    CGFloat wanted = band / magnification;
    if (magnification <= 1)
        wanted = band;
    if (underToolbar && scroll.automaticallyAdjustsContentInsets)
        scroll.automaticallyAdjustsContentInsets = NO;
    NSEdgeInsets insets = scroll.contentInsets;
    if (underToolbar && fabs(insets.top - wanted) >= 0.25) {
        CGFloat shift = insets.top - wanted;
        insets.top = wanted;
        scroll.contentInsets = insets;
        if (magnification > 1) {
            // The document point at the bottom of the band stays where it is.
            // Below unit scale the inset is in screen points, and this shift is not.
            NSPoint origin = clip.bounds.origin;
            origin.y += clip.isFlipped ? shift : -shift;
            [clip scrollToPoint:origin];
            [scroll reflectScrolledClipView:clip];
        } else if (view.autoScales) {
            // Fit to Window measured the old inset. Measure the band again.
            view.autoScales = NO;
            view.autoScales = YES;
        }
    }
    TSPreviewMatchClipTopInset(scroll, underToolbar);
    TSPreviewPlaceScrollers(scroll, underToolbar ? band : 0);
    [self placeBandGroundInScroll:scroll band:underToolbar ? band : 0];
    TSPreviewToolbarShield *shield = objc_getAssociatedObject(scroll, TSPreviewToolbarShieldKey);
    if (!underToolbar || band < 1) {
        shield.hidden = YES;
        self.placingGround = NO;
        return;
    }
    if (!shield) {
        shield = [[TSPreviewToolbarShield alloc] initWithFrame:NSZeroRect];
        shield.autoresizingMask = NSViewNotSizable;
        shield.clipsToBounds = YES;
        objc_setAssociatedObject(scroll, TSPreviewToolbarShieldKey, shield, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (shield.superview != scroll)
        [scroll addSubview:shield positioned:NSWindowAbove relativeTo:clip];
    PDFPage *page = view.document.pageCount ? [view.document pageAtIndex:0] : nil;
    if (!page) {
        shield.hidden = YES;
        self.placingGround = NO;
        return;
    }
    NSRect pageRect = [view convertRect:[view convertRect:[page boundsForBox:view.displayBox] fromPage:page] toView:nil];
    NSRect inScroll = [scroll convertRect:pageRect fromView:nil];
    BOOL flipped = scroll.isFlipped;
    CGFloat pageEdge = flipped ? NSMinY(inScroll) : NSMaxY(inScroll);
    CGFloat viewEdge = flipped ? NSMinY(scroll.bounds) : NSMaxY(scroll.bounds);
    CGFloat height = flipped ? pageEdge - viewEdge : viewEdge - pageEdge;
    CGFloat limit = band;
    if (height > limit)
        height = limit;
    // In the single window the blur covers the whole band once the first page reaches into
    // it: painted down to the page, the color ended at the top of the page as it scrolled up,
    // in the middle of the buttons of the toolbar, and with the annotation toolbar shown, of
    // the toolbar above it (#93). The blur over the gutter is TSPreviewBandGround's, not the
    // light gutter's.
    TSPreviewBandGround *ground = objc_getAssociatedObject(scroll, TSPreviewBandGroundKey);
    if (ground && !ground.hidden && height < limit - 0.5)
        height = 0;
    if (height < 0.5) {
        shield.hidden = YES;
    } else {
        shield.hidden = NO;
        shield.frame = flipped ? NSMakeRect(NSMinX(scroll.bounds), viewEdge, NSWidth(scroll.bounds), height)
                                : NSMakeRect(NSMinX(scroll.bounds), pageEdge, NSWidth(scroll.bounds), height);
    }
    self.placingGround = NO;
}

- (void)placeToolbarGroundAgainSoon
{
    if (self.placeAgainScheduled)
        return;
    self.placeAgainScheduled = YES;
    __weak TSPreviewScrollerKeeper *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        TSPreviewScrollerKeeper *keeper = weakSelf;
        keeper.placeAgainScheduled = NO;
        [keeper placeToolbarGround];
    });
}

// Covers the part of the band over a Preview of the single window or of the Preview window
// (TSPreviewBandGround). In the Preview window AppKit's blur alone fades out toward the bottom
// of the band, and the pages showed almost sharp under the lower part of the toolbar
// (measured on macOS 27.2); the band is blurred down to its bottom edge, as in Preview.app.
// What follows only for the single window (AppKit's blur hidden in full screen, the window
// color in the toolbar's window) stays with the single window.
- (void)placeBandGroundInScroll:(NSScrollView *)scroll band:(CGFloat)band
{
    TSPreviewBandGround *ground = objc_getAssociatedObject(scroll, TSPreviewBandGroundKey);
    BOOL single = NO, ownWindow = NO;
    if (@available(macOS 26.0, *)) {
        single = [scroll.window isKindOfClass:NSClassFromString(@"TSFullSplitWindow")];
        ownWindow = [scroll.window isKindOfClass:NSClassFromString(@"TSPreviewWindow")];
    }
    BOOL wanted = band >= 1 && (single || ownWindow);
    BOOL singleWanted = wanted && single;
    // In full screen the toolbar is in a window of its own, taller than the part of it on the
    // screen by the place kept for the menu bar. AppKit gives the Preview's blur the height of
    // that window, so it hung 16 points below the band of the toolbar, while the source's blur
    // ends with the band (measured on macOS 27.2). A blur longer than the band is hidden then,
    // and the band is painted in the window's color, as the band over the source looks.
    BOOL pocketTooLong = NO;
    for (NSView *pocket in TSScrollPockets(scroll)) {
        BOOL tooLong = singleWanted && NSHeight(pocket.frame) > band + 0.5;
        BOOL hiddenHere = objc_getAssociatedObject(pocket, TSPreviewHiddenPocketKey) != nil;
        if (tooLong) {
            pocketTooLong = YES;
            if (!pocket.hidden) {
                pocket.hidden = YES;
                objc_setAssociatedObject(pocket, TSPreviewHiddenPocketKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else if (hiddenHere) {
            objc_setAssociatedObject(pocket, TSPreviewHiddenPocketKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            pocket.hidden = NO;
        }
    }
    [self placeToolbarBackdropOverScroll:scroll wanted:singleWanted];
    TSAlignToolbarSeparators(scroll.window);
    if (!wanted) {
        ground.hidden = YES;
        return;
    }
    if (!ground) {
        ground = [[TSPreviewBandGround alloc] initWithFrame:NSZeroRect];
        ground.blendingMode = NSVisualEffectBlendingModeWithinWindow;
        ground.state = NSVisualEffectStateFollowsWindowActiveState;
        ground.autoresizingMask = NSViewNotSizable;
        objc_setAssociatedObject(scroll, TSPreviewBandGroundKey, ground, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Right above the pages, so AppKit's blur, the scroll bars and the band painted above the
    // first page stay above it.
    NSClipView *clip = scroll.contentView;
    NSArray<NSView *> *subviews = scroll.subviews;
    NSUInteger clipIndex = [subviews indexOfObjectIdenticalTo:clip];
    if (clipIndex == NSNotFound || clipIndex + 1 >= subviews.count || subviews[clipIndex + 1] != ground)
        [scroll addSubview:ground positioned:NSWindowAbove relativeTo:clipIndex == NSNotFound ? nil : clip];
    ground.material = pocketTooLong ? NSVisualEffectMaterialWindowBackground : NSVisualEffectMaterialTitlebar;
    NSRect bounds = scroll.bounds;
    ground.frame = scroll.isFlipped ? NSMakeRect(NSMinX(bounds), NSMinY(bounds), NSWidth(bounds), band)
                                    : NSMakeRect(NSMinX(bounds), NSMaxY(bounds) - band, NSWidth(bounds), band);
    ground.hidden = NO;
}

// Puts TSPreviewToolbarBackdrop over the width of the scroll view in the row of the toolbar of
// full screen, right below the items, or takes it away out of full screen, with the toolbar
// hidden, or without a band over the scroll view.
- (void)placeToolbarBackdropOverScroll:(NSScrollView *)scroll wanted:(BOOL)wanted
{
    NSWindow *window = scroll.window;
    NSWindow *toolbarWindow = wanted ? TSFullScreenToolbarWindow(window) : nil;
    NSView *row = nil, *items = nil;
    if (!toolbarWindow || !TSFullScreenToolbarRow(window, toolbarWindow, &row, &items)) {
        [self.toolbarBackdrop removeFromSuperview];
        return;
    }
    TSPreviewToolbarBackdrop *backdrop = self.toolbarBackdrop;
    if (!backdrop) {
        backdrop = [[TSPreviewToolbarBackdrop alloc] initWithFrame:NSZeroRect];
        backdrop.autoresizingMask = NSViewHeightSizable;
        self.toolbarBackdrop = backdrop;
    }
    NSArray<NSView *> *subviews = row.subviews;
    NSUInteger at = [subviews indexOfObjectIdenticalTo:backdrop];
    if (at == NSNotFound || at + 1 >= subviews.count || subviews[at + 1] != items)
        [row addSubview:backdrop positioned:NSWindowBelow relativeTo:items];
    NSRect onScreen = [window convertRectToScreen:[scroll convertRect:scroll.bounds toView:nil]];
    NSRect inRow = [row convertRect:[toolbarWindow convertRectFromScreen:onScreen] fromView:nil];
    NSRect frame = NSMakeRect(NSMinX(inRow), NSMinY(row.bounds), NSWidth(inRow), NSHeight(row.bounds));
    if (!NSEqualRects(backdrop.frame, frame))
        backdrop.frame = frame;
}

- (void)clipBoundsChanged:(NSNotification *)notification
{
    (void)notification;
    [self placeToolbarGround];
}
@end

void TSPreviewChangeScale(PDFView *view, void (NS_NOESCAPE ^change)(void))
{
    TSPreviewScrollerKeeper *keeper = [TSPreviewScrollerKeeper keeperForView:view];
    NSScrollView *scroll = TSScroll(view);
    CGFloat height = scroll ? TSVisibleHeight(scroll) : 0;
    // The centre of the area where the text can be seen.
    CGFloat below = scroll ? TSTopInsetScreen(scroll) + height / 2 : 0;
    TSPreviewText text = scroll ? TSTextAt(view, scroll, below) : (TSPreviewText){0};
    PDFPage *page = text.page;
    keeper.suspended++;
    change();
    keeper.suspended--;
    // The magnified inset follows the new scale before the text is put back.
    [keeper placeToolbarGround];
    [keeper placeToolbarGroundAgainSoon];
    // Without a change of the visible height, PDFKit's own place is kept.
    if (!text.valid || TSScroll(view) != scroll || page.document != view.document ||
        fabs(TSVisibleHeight(scroll) - height) < 0.5)
        return;
    text.page = page;
    TSMoveTextUp(scroll, TSTextBelowTop(view, scroll, text) - below);
}

void TSPreviewChangeSize(PDFView *view, void (NS_NOESCAPE ^change)(void))
{
    TSPreviewScrollerKeeper *keeper = [TSPreviewScrollerKeeper keeperForView:view];
    NSScrollView *scroll = TSScroll(view);
    // How much of the band lies over the view can be asked only once the view has its new
    // size: all of it at the top of the window, none in the lower part of a split window, or a
    // part of it when the upper part is lower than the band. While the band keeps its height,
    // how much of it lay over the view before is what the last change of the size left; the
    // text read there now goes to the top of the area where it can be read afterwards, also
    // when the change moves the view under the band, as a resize at a corner of a split
    // window does. Otherwise, the first time and after the toolbar was shown or hidden, the
    // text at the top edge and the text just below the band are noted, and the one nearer to
    // the top of the area where it can be read is kept. Once the views are laid out, the text
    // kept is put at that top (checkReadableTopLater).
    CGFloat band = scroll ? TSToolbarBand(view) : 0;
    BOOL knownBefore = scroll && keeper.hasReadableBelow && fabs(keeper.readableBand - band) < 0.5;
    TSPreviewText before = knownBefore ? TSTextAt(view, scroll, keeper.readableBelow) : (TSPreviewText){0};
    PDFPage *beforePage = before.page;
    NSInteger count = band > 0 ? 2 : 1;
    CGFloat offsets[2] = {0, band};
    // A band that changed with the size, as when a window leaves full screen, where the
    // toolbar band is lower or hidden: the view is still placed for the old band, its top inset
    // is the old one, and the text just below the new band lay inside the page. The text just
    // below the old band is noted, and it goes to the top of the area where it can be read:
    // after full screen the top of a magnified first page lay under the toolbar (macOS 27.2).
    BOOL oldBand = scroll && band > 0 && !knownBefore && keeper.hasReadableBelow &&
        fabs(TSPDFKitTopInsetScreen(scroll) - keeper.readableBelow) < 0.5;
    if (oldBand)
        offsets[1] = keeper.readableBelow;
    TSPreviewText samples[2];
    __strong PDFPage *samplePages[2];
    for (NSInteger i = 0; i < count; i++) {
        samples[i] = scroll ? TSTextAt(view, scroll, offsets[i]) : (TSPreviewText){0};
        samplePages[i] = samples[i].page;
    }
    TSPreviewText atEdge = samples[0];
    // PDFKit's clip view puts its place on whole pixels up to macOS 26, so at a new
    // magnification the text comes back up to a pixel off, and it rounds the place again
    // later. While the view has not moved since the last change by more than that rounding and
    // that text is still where it was kept, it is kept again, so that the pixels do not add up
    // over the steps of a resize (measured in macOS 26.6.2). Scrolling by a point or more moves
    // the view, and the text there then is kept.
    PDFPage *kept = keeper.keptPage;
    keeper.keptPage = nil;
    CGFloat pixel = scroll ? fmax(1, 1 / TSUnit(scroll.contentView)) : 1;
    BOOL keepAgain = atEdge.valid && kept.document == view.document && view.scaleFactor == keeper.keptScale &&
        fabs(scroll.contentView.bounds.origin.y - keeper.keptOrigin.y) <= 0.5 * TSUnit(scroll.contentView) &&
        fabs(TSTextBelowTop(view, scroll, (TSPreviewText){YES, kept, keeper.keptPoint}) - keeper.keptBelow) <= 1.5 * pixel;
    CGFloat keptBelow = keeper.keptBelow;
    NSPoint keptPoint = keeper.keptPoint;
    PDFPage *edgePage = samplePages[0];
    // A scroller that comes or goes during the change is covered here.
    keeper.suspended++;
    change();
    keeper.suspended--;
    // With automatic scaling, as Fit to Window, the magnification follows the size, and the
    // text stays at the top too: PDFKit kept another place, which on macOS 26 and earlier lay
    // far from the text (#53).
    if (!atEdge.valid || TSScroll(view) != scroll || edgePage.document != view.document)
        return;
    CGFloat below = TSReadableBelow(scroll, band);
    TSPreviewText text = atEdge;
    text.page = edgePage;
    // The text noted nearer to the top of the area where it can be read, kept at the same
    // distance from the top edge.
    NSInteger nearest = 0;
    for (NSInteger i = 1; i < count; i++)
        if (fabs(offsets[i] - below) < fabs(offsets[nearest] - below))
            nearest = i;
    CGFloat target = 0;
    if (knownBefore && keepAgain) {
        text = (TSPreviewText){YES, kept, keptPoint};
        target = below;
    } else if (knownBefore && before.valid && beforePage.document == view.document) {
        text = before;
        text.page = beforePage;
        target = below;
    } else if (oldBand && samples[1].valid && samplePages[1].document == view.document) {
        text = samples[1];
        text.page = samplePages[1];
        target = below;
    } else if (keepAgain && fabs(offsets[nearest] - keptBelow) < 0.01) {
        text = (TSPreviewText){YES, kept, keptPoint};
        target = keptBelow;
    } else if (samples[nearest].valid && samplePages[nearest].document == view.document) {
        text = samples[nearest];
        text.page = samplePages[nearest];
        target = offsets[nearest];
    }
    TSMoveTextUp(scroll, TSTextBelowTop(view, scroll, text) - target);
    keeper.keptPage = text.page;
    keeper.keptPoint = text.point;
    keeper.keptBelow = target;
    [keeper checkReadableTopLater];
    keeper.keptOrigin = scroll.contentView.bounds.origin;
    keeper.keptScale = view.scaleFactor;
}

void TSPreviewPlaceSetByProgram(PDFView *view)
{
    TSPreviewScrollerKeeper *keeper = [TSPreviewScrollerKeeper keeperForView:view];
    NSScrollView *scroll = TSScroll(view);
    if (scroll && keeper.keptPage != nil) {
        keeper.keptOrigin = scroll.contentView.bounds.origin;
        keeper.keptScale = view.scaleFactor;
        // The split divider puts back the text at the top edge of the part, also once a quiet
        // resize is over; the text kept at the top of the area where it can be read goes back there.
        [keeper checkReadableTop];
    }
}

void TSPreviewViewDidLayout(PDFView *view)
{
    TSPreviewScrollerKeeper *keeper = [TSPreviewScrollerKeeper keeperForView:view];
    [keeper placeToolbarGround];
    keeper.observedBand = TSToolbarBand(view);
    if (keeper && !keeper.checkPending) {
        // Auto Layout can move the view after its last change of size: the part of the band
        // over it is noted again for the next change.
        NSScrollView *scroll = TSScroll(view);
        if (scroll) {
            CGFloat band = TSToolbarBand(view);
            keeper.hasReadableBelow = YES;
            keeper.readableBelow = TSReadableBelow(scroll, band);
            keeper.readableBand = band;
        }
    }
}

// Where PDFKit puts a place it goes to, in points below the top edge of the clip view: the
// clip view's own top inset, magnified. Before #80 the clip view had AppKit's inset, the
// scroll view's divided by the magnification once more, and above unit scale this was the
// scroll view's inset taken as screen points. Since #80 it is the band (see
// TSPreviewMatchClipTopInset).
static CGFloat TSPDFKitTopInsetScreen(NSScrollView *scroll)
{
    return fmax(0, scroll.contentView.contentInsets.top * TSMag(scroll));
}

// Above unit scale the top inset of a preview under the toolbar is the band divided by the
// magnification (see TSMag), and PDFKit puts the place it goes to at that inset taken as
// screen points: a link target or an outline entry lay under the toolbar (#78). Since the clip
// view has the scroll view's top inset (#80), PDFKit puts it right below the band, and this
// only moves a place that PDFKit put higher (TSPDFKitTopInsetScreen). The band is
// taken from the window's safe area and the place of the view in the window, not from the
// inset, so the part of a split window or of the window that shows the source and the
// Preview gets its own share of the band. A place that PDFKit put some way below its inset,
// as the top of the next page below the gap between pages, keeps that distance below the band,
// as at unit scale; one that PDFKit could not put at its inset, at an end of the document,
// goes right below the band.
void TSPreviewRevealBelowToolbar(PDFView *view, PDFPage *page, NSPoint point)
{
    NSScrollView *scroll = TSScroll(view);
    if (!scroll || !page || page.document != view.document || NSIsEmptyRect(scroll.contentView.bounds))
        return;
    CGFloat below = TSReadableBelow(scroll, TSToolbarBand(view));
    if (below < 1)
        return;
    CGFloat distance = TSTextBelowTop(view, scroll, (TSPreviewText){YES, page, point});
    if (!isfinite(distance) || distance >= below - 0.5)
        return;
    CGFloat inset = TSPDFKitTopInsetScreen(scroll);
    TSMoveTextUp(scroll, -fmax(below - inset, below - distance));
}

void TSPreviewPutBelowToolbar(PDFView *view, PDFPage *page, NSPoint point)
{
    NSScrollView *scroll = TSScroll(view);
    if (!scroll || !page || page.document != view.document || NSIsEmptyRect(scroll.contentView.bounds))
        return;
    // Where no band lies over the view (a lower part of a split window, or before macOS 26), at
    // the top of the view.
    CGFloat below = fmax(0, TSReadableBelow(scroll, TSToolbarBand(view)));
    if (below < 1)
        below = 0;
    CGFloat distance = TSTextBelowTop(view, scroll, (TSPreviewText){YES, page, point});
    if (!isfinite(distance) || fabs(distance - below) < 0.5)
        return;
    TSMoveTextUp(scroll, distance - below);
}

// Puts a point back at the top edge of the clip view, under the band, where the point that
// PDFKit names the current destination lies. PDFKit puts such a point at its top inset.
void TSPreviewPutAtTop(PDFView *view, PDFPage *page, NSPoint point)
{
    NSScrollView *scroll = TSScroll(view);
    if (!scroll || !page || page.document != view.document || NSIsEmptyRect(scroll.contentView.bounds))
        return;
    // A coordinate left out (kPDFDestinationUnspecifiedValue) gives no place.
    if (!isfinite(point.x) || !isfinite(point.y) || fabs(point.x) >= kPDFDestinationUnspecifiedValue / 2 ||
        fabs(point.y) >= kPDFDestinationUnspecifiedValue / 2)
        return;
    // The point goes into the box shown (Preview › Page Box).
    NSRect box = TSPageBoxEffectiveBounds(page, view.displayBox);
    if (!NSIsEmptyRect(box)) {
        point.x = fmin(fmax(point.x, NSMinX(box)), NSMaxX(box));
        point.y = fmin(fmax(point.y, NSMinY(box)), NSMaxY(box));
    }
    CGFloat distance = TSTextBelowTop(view, scroll, (TSPreviewText){YES, page, point});
    if (isfinite(distance))
        TSMoveTextUp(scroll, distance);
}

// Back and Forward go to the current destination noted before a move, the point at the top
// edge of the clip view, under the band. PDFKit puts it at its top inset, so the view came
// back lower by that inset (TSPDFKitTopInsetScreen), at every magnification (#78). Where the top
// edge lay above a page, the noted point is the top of that page instead, which was in view
// below the band: it goes right below the band again, or to the top of the document above the
// first page.
void TSPreviewHistoryPlaceToTop(PDFView *view)
{
    NSScrollView *scroll = TSScroll(view);
    if (!scroll || TSToolbarBand(view) <= 0 || NSIsEmptyRect(scroll.contentView.bounds))
        return;
    CGFloat inset = TSPDFKitTopInsetScreen(scroll);
    if (inset <= 0.5)
        return;
    TSPreviewText noted = TSTextAt(view, scroll, inset);
    if (noted.valid) {
        // The top of the box shown as it is on screen, on a page turned round too.
        NSRect shownBox = [view convertRect:TSPageBoxEffectiveBounds(noted.page, view.displayBox) fromPage:noted.page];
        NSPoint notedShown = [view convertPoint:noted.point fromPage:noted.page];
        if (notedShown.y >= NSMaxY(shownBox) - 1) {
            // Above the first page the view was at the top of the document.
            if ([view.document indexForPage:noted.page] == 0) {
                TSMoveTextUp(scroll, -1e7);
                return;
            }
            CGFloat below = TSReadableBelow(scroll, TSToolbarBand(view));
            noted.point = [view convertPoint:NSMakePoint(NSMidX(shownBox), NSMaxY(shownBox)) toPage:noted.page];
            TSMoveTextUp(scroll, TSTextBelowTop(view, scroll, noted) - below);
            return;
        }
    }
    TSMoveTextUp(scroll, inset);
}

void TSPreviewPlaceChosenByProgram(PDFView *view)
{
    // The text kept by the last change of the size is not put back once the views are laid out.
    [TSPreviewScrollerKeeper keeperForView:view].keptPage = nil;
}

BOOL TSPreviewSizeChangeKeptText(PDFView *view)
{
    TSPreviewScrollerKeeper *keeper = [TSPreviewScrollerKeeper keeperForView:view];
    NSScrollView *scroll = TSScroll(view);
    PDFPage *kept = keeper.keptPage;
    return scroll && kept.document == view.document && view.scaleFactor == keeper.keptScale &&
        fabs(scroll.contentView.bounds.origin.y - keeper.keptOrigin.y) <= 0.5 * TSUnit(scroll.contentView);
}
