// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSDocumentWindowGlass.m
 */

#import "TSDocumentWindowGlass.h"
#import "TSDrawerPlace.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

NSNotificationName const TSWindowDidFailToExitFullScreenNotification = @"TSWindowDidFailToExitFullScreenNotification";

static const void *TSDrawerBaseOffsetKey = &TSDrawerBaseOffsetKey;
static const void *TSDrawerWidthHandleKey = &TSDrawerWidthHandleKey;
static const void *TSPreparedWindowKey = &TSPreparedWindowKey;
static const void *TSLeavingFullScreenKey = &TSLeavingFullScreenKey;
static const void *TSPaneBandKey = &TSPaneBandKey;
static const void *TSPaneBandPanesKey = &TSPaneBandPanesKey;

// A clip view whose bounds stop at the toolbar still draws a scrolled page into the
// toolbar when it does not clip. That covers the separator on macOS 14 and 15.
// Clipping leaves the page that belongs under the glass on macOS 26 and later,
// because that page is inside the clip view.
static void TSDocumentWindowClipScrollViews(NSWindow *window)
{
    if (!window || !window.contentView)
        return;
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:window.contentView];
    for (NSUInteger index = 0; index < views.count; index++) {
        NSView *view = views[index];
        for (NSView *subview in view.subviews)
            [views addObject:subview];
        if ([view isKindOfClass:NSClipView.class])
            view.clipsToBounds = YES;
    }
}

// The height of the band of the content view that lies under the title bar and the toolbar.
static CGFloat TSHiddenTopBand(NSWindow *window)
{
    if (!(window.styleMask & NSWindowStyleMaskFullSizeContentView))
        return 0;
    NSView *content = window.contentView;
    return MAX(0, NSHeight(content.frame) - NSMaxY(window.contentLayoutRect));
}

// AppKit draws the frame of a drawer as a light gray bezel, in Dark Mode too. This
// view goes behind the drawer's content, inside it, and reaches out over the frame to the
// edges of the drawer's window, so that the frame is painted in the window's colors.
@interface TSDrawerBacking : NSView
@end

@implementation TSDrawerBacking

// The whole of the drawer's window, in the coordinates of the drawer's content view.
- (void)coverWindow
{
    NSView *content = self.superview;
    NSWindow *window = content.window;
    if (!content || !window)
        return;
    NSRect whole = [content convertRect:(NSRect){NSZeroPoint, window.frame.size} fromView:nil];
    NSRect frame = NSUnionRect(content.bounds, whole);
    if (!NSEqualRects(self.frame, frame))
        self.frame = frame;
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    [self coverWindow];
}

- (void)resizeWithOldSuperviewSize:(NSSize)oldSize
{
    [super resizeWithOldSuperviewSize:oldSize];
    [self coverWindow];
}

- (NSView *)hitTest:(NSPoint)point
{
    // Dragging the edge of the drawer still resizes it.
    return nil;
}

- (BOOL)isOpaque
{
    return NO;
}

- (void)drawRect:(NSRect)dirtyRect
{
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(self.bounds);
    NSBezierPath *edge = [NSBezierPath bezierPathWithRect:NSInsetRect(self.bounds, 0.5, 0.5)];
    [NSColor.separatorColor setStroke];
    [edge stroke];
}

@end

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
// AppKit resizes a drawer at the edge away from its window. In full screen that edge lies at the edge of
// the screen, where the drawer cannot be made wider (#122). This view, on the frame of the drawer
// beside the pages, resizes it there. It is hidden out of full screen.
@interface TSDrawerWidthHandle : NSView
@property (weak, nullable) NSDrawer *drawer;
@end

@implementation TSDrawerWidthHandle
{
    CGFloat startWidth, startX;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (BOOL)mouseDownCanMoveWindow
{
    return NO;
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy)
        [self removeTrackingArea:area];
    // The window of a drawer is seldom the key window, so cursor rectangles would not do.
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                       options:NSTrackingCursorUpdate | NSTrackingMouseMoved | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
}

- (void)cursorUpdate:(NSEvent *)event
{
    [NSCursor.resizeLeftRightCursor set];
}

// AppKit sends no cursorUpdate: after the drawer was resized.
- (void)mouseMoved:(NSEvent *)event
{
    [NSCursor.resizeLeftRightCursor set];
}

- (void)mouseDown:(NSEvent *)event
{
    startWidth = NSWidth(self.window.frame);
    startX = [self.window convertPointToScreen:event.locationInWindow].x;
}

// The edge at the side of the screen stays where it is. The limits of the drawer apply, and it takes at
// most half of its window.
- (void)mouseDragged:(NSEvent *)event
{
    NSDrawer *drawer = self.drawer;
    NSWindow *drawerWindow = self.window, *window = drawer.parentWindow;
    if (!drawerWindow || !window || self.hidden)
        return;
    [NSCursor.resizeLeftRightCursor set];
    BOOL right = TSDrawerShownEdge(drawer) == NSMaxXEdge;
    CGFloat moved = [drawerWindow convertPointToScreen:event.locationInWindow].x - startX;
    CGFloat border = NSWidth(drawerWindow.frame) - NSWidth(drawer.contentView.frame);
    CGFloat least = drawer.minContentSize.width + border;
    CGFloat most = MIN(drawer.maxContentSize.width + border, floor(NSWidth(window.frame) / 2));
    NSRect frame = drawerWindow.frame;
    // A drawer that is narrower or wider than that does not jump, but once within the limits it stays there.
    CGFloat now = NSWidth(frame);
    CGFloat width = round(MAX(MIN(least, now), MIN(startWidth + (right ? -moved : moved), MAX(most, now))));
    if (right)
        frame.origin.x = NSMaxX(frame) - width;
    frame.size.width = width;
    if (!NSEqualRects(frame, drawerWindow.frame))
        [drawerWindow setFrame:frame display:YES];
}

@end

// Puts the handle on the frame of the drawer beside the pages.
static void TSShowDrawerWidthHandle(NSDrawer *drawer)
{
    NSView *content = drawer.contentView, *around = content.superview;
    if (!around)
        return;
    TSDrawerWidthHandle *handle = objc_getAssociatedObject(drawer, TSDrawerWidthHandleKey);
    if (!handle) {
        handle = [[TSDrawerWidthHandle alloc] initWithFrame:NSZeroRect];
        handle.drawer = drawer;
        objc_setAssociatedObject(drawer, TSDrawerWidthHandleKey, handle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (handle.superview != around)
        [around addSubview:handle positioned:NSWindowAbove relativeTo:nil];
    BOOL right = TSDrawerShownEdge(drawer) == NSMaxXEdge;
    CGFloat inner = right ? NSMinX(content.frame) : NSMaxX(content.frame);
    handle.frame = NSMakeRect(right ? 0 : inner, 0, right ? inner : NSWidth(around.bounds) - inner, NSHeight(around.bounds));
    handle.autoresizingMask = NSViewHeightSizable | (right ? NSViewMaxXMargin : NSViewMinXMargin);
    handle.hidden = NO;
}

static void TSHideDrawerWidthHandle(NSDrawer *drawer)
{
    TSDrawerWidthHandle *handle = objc_getAssociatedObject(drawer, TSDrawerWidthHandleKey);
    handle.hidden = YES;
}
#pragma clang diagnostic pop

// On macOS 26 and later the top corners of a document window, with a title bar and an
// Expanded toolbar or with the toolbar hidden, have a radius of 16 points (measured on macOS 26
// and 27; macOS 27 reports the same through -[NSView effectiveCornerRadii]). They are
// continuous curves that reach the straight side 1.5 times the radius below the top.
static const CGFloat TSWindowCornerHeight = 24;

// A drawer at the side of a window whose content runs under the toolbar starts right where
// the rounding of the window's top corner ends, beside the title bar and the toolbar, so that a
// long outline has room (#67). AppKit would put it at the top of the window, beside the rounded
// corner. It does not go higher than the area below the toolbar, as in full screen, where the
// window has no rounded corners. In a window whose content stays below the toolbar AppKit puts
// the drawer right below the title bar.
static void TSPlaceDrawer(NSDrawer *drawer, NSWindow *window)
{
    NSNumber *base = objc_getAssociatedObject(drawer, TSDrawerBaseOffsetKey);
    if (!base) {
        base = @(drawer.leadingOffset);
        objc_setAssociatedObject(drawer, TSDrawerBaseOffsetKey, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSRectEdge edge = drawer.edge == 0 ? drawer.preferredEdge : drawer.edge;
    BOOL side = edge == NSMinXEdge || edge == NSMaxXEdge;
    CGFloat offset = base.doubleValue + (side ? MIN(TSWindowCornerHeight, TSHiddenTopBand(window)) : 0);
    if (drawer.leadingOffset != offset)
        drawer.leadingOffset = offset;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
// A window in full screen fills the screen, so a drawer beside it would be off the screen (#122).
// YES for a drawer that lies over the edge of its window instead. While the window leaves full
// screen the drawer already belongs beside it.
static BOOL TSDrawerLiesOverWindow(NSDrawer *drawer)
{
    NSWindow *window = drawer.parentWindow;
    if (!(window.styleMask & NSWindowStyleMaskFullScreen) || !objc_getAssociatedObject(window, TSPreparedWindowKey) ||
        objc_getAssociatedObject(window, TSLeavingFullScreenKey))
        return NO;
    NSRectEdge edge = TSDrawerShownEdge(drawer);
    return edge == NSMinXEdge || edge == NSMaxXEdge;
}

// The bottom of the toolbar in full screen, which is a child window as wide as the window. It stays above the
// screen, transparent, until the menu bar comes down. Without a toolbar the title bar comes down the same
// way. A child window that reaches into the lower half, as a wide sheet does, is not the toolbar.
static CGFloat TSFullScreenToolbarBottom(NSWindow *window, NSWindow *drawerWindow)
{
    CGFloat bottom = NSMaxY(window.frame);
    for (NSWindow *child in window.childWindows)
        if (child != drawerWindow && child.isVisible && child.alphaValue > 0 && NSWidth(child.frame) >= NSWidth(window.frame) &&
            NSMinY(child.frame) > NSMidY(window.frame))
            bottom = MIN(bottom, NSMinY(child.frame));
    return bottom;
}

// Set from the start of the opening until the drawer is at its place over the window.
static const void *TSDrawerNotShownYetKey = &TSDrawerNotShownYetKey;

static const void *TSDrawerHideTimerKey = &TSDrawerHideTimerKey;
static NSString *const TSDrawerSlideName = @"TSDrawerSlide";
static const NSTimeInterval TSDrawerSlideInTime = 0.35;
static const NSTimeInterval TSDrawerSlideOutTime = 0.3;

// Everything the window of the drawer shows. The window itself stays at its place: beside another display,
// a window that moves past the edge would be seen there.
static CALayer *_Nullable TSDrawerSlideLayer(NSDrawer *drawer)
{
    NSView *content = drawer.contentView.window.contentView;
    return (content.superview ?: content).layer;
}

static void TSSetDrawerHideTimer(NSDrawer *drawer, NSTimer *_Nullable timer)
{
    [(NSTimer *)objc_getAssociatedObject(drawer, TSDrawerHideTimerKey) invalidate];
    objc_setAssociatedObject(drawer, TSDrawerHideTimerKey, timer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Setting it at all takes the clicks through clear parts of the window from AppKit.
static void TSDrawerIgnoreClicks(NSDrawer *drawer, BOOL ignored)
{
    NSWindow *drawerWindow = drawer.contentView.window;
    if (drawerWindow.ignoresMouseEvents != ignored)
        drawerWindow.ignoresMouseEvents = ignored;
}

static void TSEndDrawerSlide(NSDrawer *drawer)
{
    TSSetDrawerHideTimer(drawer, nil);
    TSDrawerSetSlideDirection(drawer, nil);
    TSDrawerIgnoreClicks(drawer, NO);
    [TSDrawerSlideLayer(drawer) removeAnimationForKey:TSDrawerSlideName];
}

// Hides a drawer that was sent away and lets AppKit close it, which it does not do while the drawer opens.
static void TSCloseDrawerSentAway(NSDrawer *drawer, NSTimeInterval delay)
{
    __weak NSDrawer *weakDrawer = drawer;
    NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *fired) {
        NSDrawer *sent = weakDrawer;
        if (!sent)
            return;
        TSSetDrawerHideTimer(sent, nil);
        sent.contentView.window.alphaValue = 0;
        [sent close];
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    TSSetDrawerHideTimer(drawer, timer);
}

void TSDrawerSlide(NSDrawer *drawer, BOOL shown)
{
    NSWindow *drawerWindow = drawer.contentView.window;
    if (!TSDrawerLiesOverWindow(drawer)) {
        TSEndDrawerSlide(drawer);
        // AppKit does not close it while it opens: TSDrawerDidOpen does.
        if (!shown && drawer.state == NSDrawerOpeningState)
            TSDrawerSetSlideDirection(drawer, @NO);
        else if (!shown)
            [drawer close];
        drawerWindow.alphaValue = shown ? 1 : 0;
        return;
    }
    NSNumber *before = TSDrawerSlideDirection(drawer);
    if (before && before.boolValue == shown)
        return;
    TSSetDrawerHideTimer(drawer, nil);
    // Not at its place yet: it slides in from there on, or is not seen at all.
    BOOL waits = objc_getAssociatedObject(drawer, TSDrawerNotShownYetKey) != nil;
    TSDrawerSetSlideDirection(drawer, waits && shown ? nil : @(shown));
    // On its way out, clicks go to the pages.
    TSDrawerIgnoreClicks(drawer, !shown);
    if (waits)
        return;
    CALayer *layer = TSDrawerSlideLayer(drawer);
    BOOL moves = layer && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (moves) {
        static NSString *const path = @"transform.translation.x";
        CGFloat away = TSDrawerShownEdge(drawer) == NSMaxXEdge ? NSWidth(drawerWindow.frame) : -NSWidth(drawerWindow.frame);
        CGFloat start = shown ? away : 0;
        if ([layer animationForKey:TSDrawerSlideName])
            start = [[layer.presentationLayer ?: layer valueForKeyPath:path] doubleValue];
        CASpringAnimation *slide = [[CASpringAnimation alloc] initWithPerceptualDuration:shown ? TSDrawerSlideInTime : TSDrawerSlideOutTime bounce:0];
        slide.keyPath = path;
        slide.fromValue = @(start);
        slide.toValue = @(shown ? 0 : away);
        slide.duration = slide.settlingDuration;
        // Out, it stays there until its window is hidden.
        slide.fillMode = kCAFillModeBoth;
        slide.removedOnCompletion = shown;
        [layer addAnimation:slide forKey:TSDrawerSlideName];
    }
    drawerWindow.alphaValue = shown || moves ? 1 : 0;
    if (!moves)
        [layer removeAnimationForKey:TSDrawerSlideName];
    if (!shown)
        TSCloseDrawerSentAway(drawer, moves ? TSDrawerSlideOutTime : 0);
}

// A window that is a child already keeps its place in front of or behind its parent when it is added again.
static void TSOrderDrawerWindow(NSWindow *drawerWindow, NSWindow *window, NSWindowOrderingMode place)
{
    [window removeChildWindow:drawerWindow];
    [window addChildWindow:drawerWindow ordered:place];
}

// Puts an open drawer over the edge of its window in full screen, in front of the pages. It ends below the toolbar,
// which would cover the top of the outline.
static void TSPlaceDrawerOverWindow(NSDrawer *drawer)
{
    NSWindow *drawerWindow = drawer.contentView.window, *window = drawer.parentWindow;
    BOOL opening = drawer.state == NSDrawerOpeningState;
    if ((drawer.state != NSDrawerOpenState && !opening) || !drawerWindow || !TSDrawerLiesOverWindow(drawer))
        return;
    if (!opening)
        TSShowDrawerWidthHandle(drawer);
    NSRect old = drawerWindow.frame, frame = old;
    frame.origin.x = TSDrawerShownEdge(drawer) == NSMaxXEdge ? NSMaxX(window.frame) - NSWidth(old) : NSMinX(window.frame);
    frame.origin.y = NSMinY(window.frame);
    frame.size.height = TSFullScreenToolbarBottom(window, drawerWindow) - NSMinY(window.frame);
    if (!NSEqualRects(frame, old))
        [drawerWindow setFrame:frame display:!opening];
    if (opening ? objc_getAssociatedObject(drawer, TSDrawerNotShownYetKey) != nil : NSMinX(frame) != NSMinX(old))
        TSOrderDrawerWindow(drawerWindow, window, NSWindowAbove);
    if (opening && objc_getAssociatedObject(drawer, TSDrawerNotShownYetKey)) {
        objc_setAssociatedObject(drawer, TSDrawerNotShownYetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!TSDrawerIsSentAway(drawer))
            TSDrawerSlide(drawer, YES);
    }
}

// AppKit slides a drawer from behind its window to the place beside it and back, for 0.3 seconds each way. In full
// screen its window is held at its place from the first step on, and what it shows slides instead; it closes when
// it has slid out, unseen.
static void TSDrawerDidOpen(NSDrawer *drawer)
{
    objc_setAssociatedObject(drawer, TSDrawerNotShownYetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TSPlaceDrawerOverWindow(drawer);
    if (!TSDrawerIsSentAway(drawer))
        TSDrawerSlide(drawer, YES);
    else if (!objc_getAssociatedObject(drawer, TSDrawerHideTimerKey))
        TSCloseDrawerSentAway(drawer, 0);
}

static void TSDrawerWillClose(NSDrawer *drawer)
{
    TSHideDrawerWidthHandle(drawer);
    if (TSDrawerLiesOverWindow(drawer))
        drawer.contentView.window.alphaValue = 0;
}

static void TSDrawerDidClose(NSDrawer *drawer)
{
    TSEndDrawerSlide(drawer);
    drawer.contentView.window.alphaValue = 1;
}

// AppKit puts an open drawer beside its window again when its offsets or its size change, and the toolbar
// comes down and goes up.
static void TSChildWindowDidMove(NSWindow *child)
{
    NSWindow *window = child.parentWindow;
    if (!(window.styleMask & NSWindowStyleMaskFullScreen))
        return;
    for (NSDrawer *drawer in window.drawers)
        TSPlaceDrawerOverWindow(drawer);
}

// Leaving full screen, an open drawer goes behind its window again, and beside it.
static void TSWindowWillExitFullScreen(NSWindow *window)
{
    if (!objc_getAssociatedObject(window, TSPreparedWindowKey))
        return;
    objc_setAssociatedObject(window, TSLeavingFullScreenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSDrawer *drawer in window.drawers) {
        TSHideDrawerWidthHandle(drawer);
        // One on its way out still closes.
        if (TSDrawerIsSentAway(drawer))
            TSDrawerSlide(drawer, NO);
        else
            TSEndDrawerSlide(drawer);
        if (drawer.state == NSDrawerOpenState && drawer.contentView.window)
            TSOrderDrawerWindow(drawer.contentView.window, window, NSWindowBelow);
    }
}

void TSDocumentWindowDidFailToExitFullScreen(NSWindow *window)
{
    if (!window || !objc_getAssociatedObject(window, TSPreparedWindowKey))
        return;
    objc_setAssociatedObject(window, TSLeavingFullScreenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSDrawer *drawer in window.drawers)
        if (drawer.state == NSDrawerOpenState && drawer.contentView.window && TSDrawerLiesOverWindow(drawer)) {
            TSPlaceDrawerOverWindow(drawer);
            // Where it lies already, only its place behind the window changed.
            TSOrderDrawerWindow(drawer.contentView.window, window, NSWindowAbove);
        }
    [NSNotificationCenter.defaultCenter postNotificationName:TSWindowDidFailToExitFullScreenNotification object:window];
}

#pragma clang diagnostic pop

static void TSDrawerWillOpen(NSNotification *notification)
{
    NSDrawer *drawer = notification.object;
    NSWindow *window = drawer.parentWindow;
    if (![drawer isKindOfClass:NSDrawer.class] || !window || !objc_getAssociatedObject(window, TSPreparedWindowKey))
        return;
    TSPlaceDrawer(drawer, window);
    TSEndDrawerSlide(drawer);
    if (TSDrawerLiesOverWindow(drawer)) {
        drawer.contentView.window.alphaValue = 0;
        objc_setAssociatedObject(drawer, TSDrawerNotShownYetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The frame of the drawer takes the window's colors. The backing lies below the drawer's
    // content and, as the content does not clip, also covers the frame around it.
    NSView *content = drawer.contentView;
    if (!content)
        return;
    for (NSView *subview in content.subviews)
        if ([subview isKindOfClass:TSDrawerBacking.class]) {
            [(TSDrawerBacking *)subview coverWindow];
            return;
        }
    content.clipsToBounds = NO;
    TSDrawerBacking *backing = [[TSDrawerBacking alloc] initWithFrame:content.bounds];
    backing.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [content addSubview:backing positioned:NSWindowBelow relativeTo:nil];
    [backing coverWindow];
}

void TSDocumentWindowPlaceDrawers(NSWindow *window)
{
    if (!window || !objc_getAssociatedObject(window, TSPreparedWindowKey))
        return;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (NSDrawer *drawer in window.drawers)
        if (drawer.state == NSDrawerOpenState || drawer.state == NSDrawerOpeningState) {
            TSPlaceDrawer(drawer, window);
            TSPlaceDrawerOverWindow(drawer);
        }
#pragma clang diagnostic pop
}

BOOL TSDocumentWindowsUseFullSizeContent(void)
{
    if (@available(macOS 26.0, *))
        return YES;
    return NO;
}

// underToolbar is the macOS 26 full-size content view: the pages or the text scroll
// under the title bar and the toolbar. Without it the content view starts below the
// toolbar, and the nib's separator is left as it was.
static void TSDocumentWindowPrepareChrome(NSWindow *window, BOOL underToolbar)
{
    if (!window)
        return;
    objc_setAssociatedObject(window, TSPreparedWindowKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:NSDrawerWillOpenNotification object:nil queue:nil
                        usingBlock:^(NSNotification *notification) { TSDrawerWillOpen(notification); }];
        [center addObserverForName:NSDrawerDidOpenNotification object:nil queue:nil
                        usingBlock:^(NSNotification *notification) { TSDrawerDidOpen(notification.object); }];
        [center addObserverForName:NSDrawerWillCloseNotification object:nil queue:nil
                        usingBlock:^(NSNotification *notification) { TSDrawerWillClose(notification.object); }];
        [center addObserverForName:NSDrawerDidCloseNotification object:nil queue:nil
                        usingBlock:^(NSNotification *notification) { TSDrawerDidClose(notification.object); }];
        for (NSNotificationName name in @[NSWindowDidMoveNotification, NSWindowDidResizeNotification])
            [center addObserverForName:name object:nil queue:nil
                            usingBlock:^(NSNotification *notification) { TSChildWindowDidMove(notification.object); }];
        [center addObserverForName:NSWindowWillExitFullScreenNotification object:nil queue:nil
                        usingBlock:^(NSNotification *notification) { TSWindowWillExitFullScreen(notification.object); }];
        // A drawer left open while the window goes into or out of full screen keeps its place
        // otherwise: out of full screen it would stay at the top, beside the rounded corner (#67).
        for (NSNotificationName name in @[NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification])
            [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *notification) {
                NSWindow *changed = notification.object;
                if (!changed)
                    return;
                objc_setAssociatedObject(changed, TSLeavingFullScreenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                TSDocumentWindowPlaceDrawers(changed);
            }];
#pragma clang diagnostic pop
    });
    BOOL hasFullSize = (window.styleMask & NSWindowStyleMaskFullSizeContentView) != 0;
    if (hasFullSize != underToolbar) {
        // AppKit keeps the content size and makes the window lower or taller by the height
        // of the title bar and the toolbar; the window keeps the frame it was given instead.
        NSRect frame = window.frame;
        if (underToolbar) {
            window.styleMask |= NSWindowStyleMaskFullSizeContentView;
        } else {
            window.styleMask &= ~NSWindowStyleMaskFullSizeContentView;
        }
        [window setFrame:frame display:NO];
    }
    TSDocumentWindowClipScrollViews(window);
}

void TSDocumentWindowPrepare(NSWindow *window)
{
    TSDocumentWindowPrepareChrome(window, TSDocumentWindowsUseFullSizeContent());
}

void TSDocumentWindowPrepareTrio(NSWindow *textWindow, NSWindow *previewWindow, NSWindow *combinedWindow)
{
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    if (textWindow) [windows addObject:textWindow];
    if (previewWindow) [windows addObject:previewWindow];
    if (combinedWindow) [windows addObject:combinedWindow];
    for (NSWindow *window in windows)
        TSDocumentWindowPrepare(window);
}

NSNotificationName const TSDocumentWindowBandDidChangeNotification = @"TSDocumentWindowBandDidChangeNotification";

void TSDocumentWindowSetPaneBand(NSView *pane, CGFloat height)
{
    height = MAX(0, height);
    NSEdgeInsets insets = pane.additionalSafeAreaInsets;
    CGFloat old = [objc_getAssociatedObject(pane, TSPaneBandKey) doubleValue];
    insets.top = MAX(0, insets.top - old) + height;
    pane.additionalSafeAreaInsets = insets;
    objc_setAssociatedObject(pane, TSPaneBandKey, height > 0 ? @(height) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSWindow *window = pane.window;
    if (window == nil)
        return;
    NSHashTable<NSView *> *panes = objc_getAssociatedObject(window, TSPaneBandPanesKey);
    if (panes == nil && height > 0) {
        panes = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(window, TSPaneBandPanesKey, panes, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (height > 0)
        [panes addObject:pane];
    else
        [panes removeObject:pane];
    [NSNotificationCenter.defaultCenter postNotificationName:TSDocumentWindowBandDidChangeNotification object:window];
}

CGFloat TSDocumentWindowPaneBand(NSView *view)
{
    CGFloat band = 0;
    for (NSView *up = view; up != nil; up = up.superview)
        band += [objc_getAssociatedObject(up, TSPaneBandKey) doubleValue];
    return band;
}

// The innermost pane with a band that holds the view, or nil.
static NSView *TSBandPaneOf(NSView *view)
{
    for (NSView *up = view; up != nil; up = up.superview)
        if ([objc_getAssociatedObject(up, TSPaneBandKey) doubleValue] > 0)
            return up;
    return nil;
}

// The part of a pane below its safe area: below the toolbar and the band.
static NSRect TSPaneRectBelowBand(NSView *pane)
{
    NSRect rect = pane.bounds;
    CGFloat top = MIN(NSHeight(rect), MAX(0, pane.safeAreaInsets.top));
    if (pane.isFlipped)
        rect.origin.y += top;
    rect.size.height -= top;
    return rect;
}

CGFloat TSDocumentWindowHiddenTop(NSView *view)
{
    if (!(view.window.styleMask & NSWindowStyleMaskFullSizeContentView))
        return 0;
    return MAX(0, view.safeAreaInsets.top);
}

BOOL TSDocumentWindowPointIsUnderToolbar(NSWindow *window, NSPoint point)
{
    if (!window)
        return NO;
    for (NSView *pane in [objc_getAssociatedObject(window, TSPaneBandPanesKey) allObjects]) {
        if (pane.window != window || pane.isHiddenOrHasHiddenAncestor)
            continue;
        NSPoint local = [pane convertPoint:point fromView:nil];
        if (NSPointInRect(local, pane.bounds) && !NSPointInRect(local, TSPaneRectBelowBand(pane)))
            return YES;
    }
    if (!(window.styleMask & NSWindowStyleMaskFullSizeContentView))
        return NO;
    return point.y >= NSMaxY(window.contentLayoutRect);
}

CGFloat TSDocumentWindowCornerRadius(NSWindow *window)
{
    if (window == nil || (window.styleMask & NSWindowStyleMaskFullScreen))
        return 0;
    if (@available(macOS 27.0, *)) {
        NSViewCornerRadii *radii = window.contentView.superview.effectiveCornerRadii;
        return radii ? MAX(radii.bottomLeft, radii.bottomRight) : 0;
    }
    if (@available(macOS 26.0, *))
        return 16;
    return 0;
}

NSRect TSDocumentWindowRectBelowToolbar(NSView *view, NSRect rect)
{
    NSWindow *window = view.window;
    if (!window)
        return rect;
    NSView *pane = TSBandPaneOf(view);
    if (pane != nil)
        rect = NSIntersectionRect(rect, [view convertRect:TSPaneRectBelowBand(pane) fromView:pane]);
    if (!(window.styleMask & NSWindowStyleMaskFullSizeContentView))
        return rect;
    return NSIntersectionRect(rect, [view convertRect:window.contentLayoutRect fromView:nil]);
}

void TSDocumentWindowSplitInShares(NSSplitView *splitView, CGFloat first, CGFloat second)
{
    if (splitView.arrangedSubviews.count != 2 || first < 0 || second < 0 || first + second <= 0)
        return;
    CGFloat thickness = splitView.dividerThickness;
    CGFloat share = first / (first + second);
    if (splitView.isVertical) {
        [splitView setPosition:round((NSWidth(splitView.bounds) - thickness) * share) ofDividerAtIndex:0];
        return;
    }
    CGFloat hidden = TSDocumentWindowHiddenTop(splitView);
    CGFloat height = NSHeight(splitView.bounds);
    [splitView setPosition:round(hidden + MAX(0, height - hidden - thickness) * share) ofDividerAtIndex:0];
}

void TSDocumentWindowSplitEvenly(NSSplitView *splitView)
{
    TSDocumentWindowSplitInShares(splitView, 1, 1);
}
