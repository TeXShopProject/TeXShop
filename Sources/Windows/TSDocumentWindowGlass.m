// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSDocumentWindowGlass.m
 */

#import "TSDocumentWindowGlass.h"
#import <objc/runtime.h>

static const void *TSDrawerBaseOffsetKey = &TSDrawerBaseOffsetKey;
static const void *TSPreparedWindowKey = &TSPreparedWindowKey;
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
    if (@available(macOS 14.0, *)) {
        NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:window.contentView];
        for (NSUInteger index = 0; index < views.count; index++) {
            NSView *view = views[index];
            for (NSView *subview in view.subviews)
                [views addObject:subview];
            if ([view isKindOfClass:NSClipView.class])
                view.clipsToBounds = YES;
        }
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

static void TSDrawerWillOpen(NSNotification *notification)
{
    NSDrawer *drawer = notification.object;
    NSWindow *window = drawer.parentWindow;
    if (![drawer isKindOfClass:NSDrawer.class] || !window || !objc_getAssociatedObject(window, TSPreparedWindowKey))
        return;
    TSPlaceDrawer(drawer, window);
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
        if (drawer.state == NSDrawerOpenState || drawer.state == NSDrawerOpeningState)
            TSPlaceDrawer(drawer, window);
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
        [NSNotificationCenter.defaultCenter addObserverForName:NSDrawerWillOpenNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *notification) { TSDrawerWillOpen(notification); }];
        // A drawer left open while the window goes into or out of full screen keeps its place
        // otherwise: out of full screen it would stay at the top, beside the rounded corner (#67).
        for (NSNotificationName name in @[NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                        usingBlock:^(NSNotification *notification) { TSDocumentWindowPlaceDrawers(notification.object); }];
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
