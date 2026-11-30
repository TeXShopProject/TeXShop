// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSFullSplitDivider.h"
#import "TSPreviewSplitDivider.h"
#import "globals.h"

// Neither side opens narrower than this share of the window.
static const CGFloat TSFullSplitMinimumFraction = 0.1;
// Neither side can be dragged narrower than this; dragged to less than half of it, the side folds away.
static const CGFloat TSFullSplitMinimumWidth = 150;
// The narrowest the handle over a divider at the leading edge is.
static const CGFloat TSFullSplitEdgeHandleWidth = 5;
// Above a drag of the divider, below the size of the window (NSLayoutPriorityWindowSizeStayPut).
static const NSLayoutPriority TSFullSplitMinimumWidthPriority = 495;

typedef NS_ENUM(NSInteger, TSFullSplitFold) {
    TSFullSplitFoldNone = 0,
    TSFullSplitFoldSource = 1,
    TSFullSplitFoldPreview = 2
};

@class TSFullSplitDivider;

// Over the divider at the leading edge of the window, while the side there is folded away.
// NSSplitView of macOS 27 does not track a divider whose leading side is hidden, so the divider
// is dragged out from here.
@interface TSFullSplitEdgeHandle : NSView
@property (weak) TSFullSplitDivider *divider;
@end

@interface TSFullSplitDivider ()
@property (weak) NSSplitView *splitView;
@property (weak) NSView *sourceView;
@property BOOL restoring;
@property (strong) TSFullSplitEdgeHandle *edgeHandle;
@property TSFullSplitFold lastFold;
// The minimum widths of the two sides, as constraints the divider stops at.
@property (strong) NSArray<NSLayoutConstraint *> *minimumWidths;
// Where in the divider the pointer took it, during a drag.
@property CGFloat grabOffset;
// The last press of the mouse in the window: where it was, from the divider (NAN when none).
@property CGFloat pressOffset;
@property (strong, nullable) id pressMonitor;
@property BOOL folding;
// A drag of the divider going on, and what was remembered when it started.
@property BOOL dragging;
@property (strong, nullable) id rememberedAtDragStart;
@property double shareAtDragStart;
- (void)dragOutFromLeadingEdge;
@end

@implementation TSFullSplitEdgeHandle

- (void)resetCursorRects
{
    [self addCursorRect:self.bounds cursor:NSCursor.resizeLeftRightCursor];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    [self.divider dragOutFromLeadingEdge];
}

@end

@implementation TSFullSplitDivider

- (instancetype)initWithSplitView:(NSSplitView *)splitView sourceView:(NSView *)sourceView
{
    self = [super init];
    if (self) {
        _splitView = splitView;
        _sourceView = sourceView;
        // No delegate: on macOS 27 the toolbar item that follows the divider
        // (NSTrackingSeparatorToolbarItem) takes any delegate of the split view for an
        // NSSplitViewController. The divider stops at the minimum widths by constraints,
        // weaker than the size of the window, which they never hold back.
        NSMutableArray *widths = [NSMutableArray array];
        if (splitView.isVertical && splitView.subviews.count == 2)
            for (NSView *side in splitView.subviews) {
                NSLayoutConstraint *width = [side.widthAnchor constraintGreaterThanOrEqualToConstant:[self minimumWidth]];
                width.priority = TSFullSplitMinimumWidthPriority;
                width.identifier = @"TSFullSplitMinimumWidth";
                [widths addObject:width];
            }
        _minimumWidths = widths;
        [NSLayoutConstraint activateConstraints:widths];
        // Where the pointer takes the divider: a drag can start where the divider does not follow
        // the pointer (at a minimum width, or folded at the edge), and folding goes by where the
        // pointer puts the divider.
        _pressOffset = NAN;
        __weak TSFullSplitDivider *weakSelf = self;
        _pressMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown handler:^NSEvent *(NSEvent *event) {
            [weakSelf notePress:event];
            return event;
        }];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(splitViewWillResizeSubviews:)
                       name:NSSplitViewWillResizeSubviewsNotification object:splitView];
        [center addObserver:self selector:@selector(splitViewDidResizeSubviews:)
                       name:NSSplitViewDidResizeSubviewsNotification object:splitView];
        _lastFold = [self fold];
        [self placeEdgeHandle];
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [NSLayoutConstraint deactivateConstraints:_minimumWidths ?: @[]];
    if (_pressMonitor != nil)
        [NSEvent removeMonitor:_pressMonitor];
    [_edgeHandle removeFromSuperview];
}

+ (CGFloat)usableFraction:(double)fraction
{
    if (!isfinite(fraction) || fraction <= 0 || fraction >= 1)
        return 0;
    return MIN(MAX(fraction, TSFullSplitMinimumFraction), 1 - TSFullSplitMinimumFraction);
}

// The side that holds the source, when the split view has its two sides.
- (nullable NSView *)sourceSide
{
    NSSplitView *splitView = self.splitView;
    NSView *sourceView = self.sourceView;
    if (splitView == nil || sourceView == nil || splitView.subviews.count != 2)
        return nil;
    for (NSView *side in splitView.subviews)
        if ([sourceView isDescendantOf:side])
            return side;
    return nil;
}

// The side that holds the Preview.
- (nullable NSView *)previewSide
{
    NSView *source = [self sourceSide];
    if (source == nil)
        return nil;
    return source == self.splitView.subviews.firstObject ? self.splitView.subviews.lastObject : self.splitView.subviews.firstObject;
}

// The width the two sides share, without the divider.
- (CGFloat)sharedWidth
{
    NSSplitView *splitView = self.splitView;
    return NSWidth(splitView.bounds) - splitView.dividerThickness;
}

// The narrowest a side can be dragged, less in a very narrow window.
- (CGFloat)minimumWidth
{
    return MAX(0, MIN(TSFullSplitMinimumWidth, floor([self sharedWidth] / 3)));
}

- (TSFullSplitFold)fold
{
    NSSplitView *splitView = self.splitView;
    NSView *source = [self sourceSide], *preview = [self previewSide];
    if (source == nil || preview == nil || !splitView.isVertical)
        return TSFullSplitFoldNone;
    if ([splitView isSubviewCollapsed:source])
        return TSFullSplitFoldSource;
    if ([splitView isSubviewCollapsed:preview])
        return TSFullSplitFoldPreview;
    return TSFullSplitFoldNone;
}

- (BOOL)isFolded:(BOOL)source
{
    return [self fold] == (source ? TSFullSplitFoldSource : TSFullSplitFoldPreview);
}

// The source's share of the window, while both sides are open; otherwise 0.
- (double)sourceShare
{
    NSView *source = [self sourceSide];
    CGFloat width = [self sharedWidth];
    if (source == nil || width <= 0 || [self fold] != TSFullSplitFoldNone)
        return 0;
    return NSWidth(source.frame) / width;
}

#pragma mark Folding by dragging

// Where the divider is: the width of the leading side, 0 or the whole width with a side hidden.
- (CGFloat)dividerPosition
{
    NSSplitView *splitView = self.splitView;
    NSView *leading = splitView.subviews.firstObject, *trailing = splitView.subviews.lastObject;
    if ([splitView isSubviewCollapsed:leading])
        return 0;
    if ([splitView isSubviewCollapsed:trailing])
        return [self sharedWidth];
    return NSWidth(leading.frame);
}

// A press of the mouse in the window of the split view: where it is from the divider.
- (void)notePress:(NSEvent *)event
{
    NSSplitView *splitView = self.splitView;
    NSWindow *window = splitView.window;
    if (window == nil || event.windowNumber != window.windowNumber)
        return;
    self.pressOffset = [splitView convertPoint:event.locationInWindow fromView:nil].x - [self dividerPosition];
}

// Where the pointer would put the divider, during a drag.
- (CGFloat)proposedPosition
{
    NSSplitView *splitView = self.splitView;
    return [splitView convertPoint:NSApp.currentEvent.locationInWindow fromView:nil].x - self.grabOffset;
}

// The minimum widths follow a very narrow window: no more than a third of it each.
- (void)followMinimumWidth
{
    CGFloat minimum = [self minimumWidth];
    for (NSLayoutConstraint *width in self.minimumWidths)
        if (width.constant != minimum)
            width.constant = minimum;
}

// During a drag of the divider: a side dragged to less than half its minimum width folds
// away, as the sidebar of a Finder window does; short of that it stays at its minimum width
// (the constraints). Dragged back in the same drag, NSSplitView opens it again.
- (void)foldByDrag
{
    NSSplitView *splitView = self.splitView;
    if (self.folding || NSApp.currentEvent.type != NSEventTypeLeftMouseDragged || splitView.subviews.count != 2)
        return;
    // While the divider follows the pointer freely, it shows where in the divider the pointer holds it.
    CGFloat position = [self dividerPosition], minimum = [self minimumWidth], pointer = [self proposedPosition] + self.grabOffset;
    if (position > minimum && position < [self sharedWidth] - minimum)
        self.grabOffset = pointer - position;
    CGFloat proposed = pointer - self.grabOffset, half = minimum / 2;
    NSView *side = nil;
    if (proposed < half)
        side = splitView.subviews.firstObject;
    else if (proposed > [self sharedWidth] - half)
        side = splitView.subviews.lastObject;
    if (side == nil || [splitView isSubviewCollapsed:side])
        return;
    self.folding = YES;
    side.hidden = YES;
    [splitView adjustSubviews];
    self.folding = NO;
}

#pragma mark Dragging

- (void)splitViewWillResizeSubviews:(NSNotification *)notification
{
    if (self.restoring || self.dragging || ![TSPreviewSplitDivider isDividerDrag:notification])
        return;
    // A drag starts: what it may have to give back if it ends with a side folded away.
    self.dragging = YES;
    // Where in the divider the pointer holds it: where the mouse was pressed, near the divider
    // (NSSplitView takes a press a little beside a thin divider too); otherwise the middle.
    CGFloat offset = self.pressOffset, thickness = self.splitView.dividerThickness;
    self.grabOffset = isfinite(offset) && offset > -TSFullSplitEdgeHandleWidth && offset < thickness + TSFullSplitEdgeHandleWidth
        ? offset : thickness / 2;
    self.pressOffset = NAN;
    self.rememberedAtDragStart = [NSUserDefaults.standardUserDefaults objectForKey:FullSplitSourceFractionKey];
    self.shareAtDragStart = [self sourceShare];
    // The drag is over when the event loop is back in its default mode.
    [self performSelector:@selector(dragEnded) withObject:nil afterDelay:0 inModes:@[NSDefaultRunLoopMode]];
}

- (void)dragEnded
{
    self.dragging = NO;
    self.rememberedAtDragStart = nil;
}

- (void)splitViewDidResizeSubviews:(NSNotification *)notification
{
    if (!self.folding)
        [self followMinimumWidth];
    if (!self.restoring && self.dragging && [TSPreviewSplitDivider isDividerDrag:notification])
        [self foldByDrag];
    [self followFold];
    if (self.restoring || ![TSPreviewSplitDivider isDividerDrag:notification])
        return;
    NSSplitView *splitView = self.splitView;
    NSView *source = [self sourceSide];
    CGFloat width = [self sharedWidth];
    if (source == nil || !splitView.isVertical || width <= 0)
        return;
    // A folded side says nothing about how wide the user wants the source: what the drag
    // remembered on its way to the edge is given back, and the side opens again as wide
    // as it was before the drag.
    for (NSView *side in splitView.subviews)
        if ([splitView isSubviewCollapsed:side] || side.isHidden) {
            if (self.dragging) {
                [self putBackRememberedShare];
                if (self.shareAtDragStart > 0)
                    self.openSourceFraction = self.shareAtDragStart;
            }
            return;
        }
    CGFloat fraction = MIN(MAX(NSWidth(source.frame) / width, TSFullSplitMinimumFraction), 1 - TSFullSplitMinimumFraction);
    [NSUserDefaults.standardUserDefaults setDouble:fraction forKey:FullSplitSourceFractionKey];
}

- (void)putBackRememberedShare
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id remembered = self.rememberedAtDragStart;
    if (remembered == nil)
        [defaults removeObjectForKey:FullSplitSourceFractionKey];
    else
        [defaults setObject:remembered forKey:FullSplitSourceFractionKey];
}

// Drags the divider out of the leading edge, with the mouse button down on the edge handle.
- (void)dragOutFromLeadingEdge
{
    NSSplitView *splitView = self.splitView;
    NSWindow *window = splitView.window;
    if (window == nil)
        return;
    while (YES) {
        NSEvent *event = [window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
        if (event == nil)
            break;
        CGFloat x = [splitView convertPoint:event.locationInWindow fromView:nil].x - splitView.dividerThickness / 2;
        // Less than half the minimum width from the edge, the side stays folded; beyond, it opens,
        // at least at its minimum width.
        CGFloat minimum = [self minimumWidth];
        NSView *leading = splitView.subviews.firstObject;
        self.restoring = YES;
        if (x < minimum / 2) {
            if (!leading.isHidden) {
                leading.hidden = YES;
                [splitView adjustSubviews];
            }
        } else {
            if (leading.isHidden) {
                leading.hidden = NO;
                [splitView adjustSubviews];
            }
            // The constraints keep it at least at its minimum width.
            [splitView setPosition:round(x) ofDividerAtIndex:0];
        }
        self.restoring = NO;
        [self followFold];
        if (event.type == NSEventTypeLeftMouseUp)
            break;
    }
    // As with a drag of the divider itself, the source's share is remembered once both sides are
    // open; nothing is remembered when the side stays folded.
    double share = [self sourceShare];
    if (share > 0)
        [NSUserDefaults.standardUserDefaults setDouble:MIN(MAX(share, TSFullSplitMinimumFraction), 1 - TSFullSplitMinimumFraction)
                                                forKey:FullSplitSourceFractionKey];
}

#pragma mark Folding

// The handle over the divider at the leading edge, shown while the side there is folded away.
- (void)placeEdgeHandle
{
    NSSplitView *splitView = self.splitView;
    NSView *superview = splitView.superview;
    if (splitView == nil || superview == nil)
        return;
    BOOL show = splitView.isVertical && splitView.subviews.count == 2 && [splitView isSubviewCollapsed:splitView.subviews.firstObject];
    if (!show) {
        self.edgeHandle.hidden = YES;
        return;
    }
    if (self.edgeHandle == nil) {
        self.edgeHandle = [[TSFullSplitEdgeHandle alloc] initWithFrame:NSZeroRect];
        self.edgeHandle.divider = self;
    }
    TSFullSplitEdgeHandle *handle = self.edgeHandle;
    if (handle.superview != superview)
        [superview addSubview:handle positioned:NSWindowAbove relativeTo:splitView];
    // At least as easy to hit as a thin divider that NSSplitView tracks itself.
    NSRect frame = splitView.frame;
    frame.size.width = MAX(splitView.dividerThickness, TSFullSplitEdgeHandleWidth);
    handle.frame = frame;
    handle.hidden = NO;
    [splitView.window invalidateCursorRectsForView:handle];
}

// A side folded away or opened again: the keyboard leaves a folded side.
- (void)followFold
{
    [self placeEdgeHandle];
    TSFullSplitFold fold = [self fold];
    if (fold == self.lastFold)
        return;
    self.lastFold = fold;
    if (fold != TSFullSplitFoldNone) {
        NSWindow *window = self.splitView.window;
        NSResponder *responder = window.firstResponder;
        NSView *folded = fold == TSFullSplitFoldSource ? [self sourceSide] : [self previewSide];
        if (responder == nil || responder == window ||
            ([responder isKindOfClass:[NSView class]] && [(NSView *)responder isDescendantOf:folded]))
            if (self.focusSide)
                self.focusSide(fold == TSFullSplitFoldPreview);
    }
    if (self.foldChanged)
        self.foldChanged();
}

- (void)reveal:(BOOL)source
{
    if (![self isFolded:source])
        return;
    NSSplitView *splitView = self.splitView;
    NSView *sourceSide = [self sourceSide];
    CGFloat width = [self sharedWidth];
    // As wide as before, even narrower than a tenth of a wide window; the minimum width still holds.
    double fraction = self.openSourceFraction;
    if (!isfinite(fraction) || fraction <= 0 || fraction >= 1)
        fraction = 0;
    if (fraction == 0)
        fraction = [TSFullSplitDivider usableFraction:[NSUserDefaults.standardUserDefaults doubleForKey:FullSplitSourceFractionKey]];
    if (fraction == 0)
        fraction = 0.5;
    CGFloat minimum = [self minimumWidth];
    CGFloat sourceWidth = MIN(MAX(round(fraction * width), minimum), width - minimum);
    CGFloat left = sourceSide == splitView.subviews.firstObject ? sourceWidth : width - sourceWidth;
    self.restoring = YES;
    [self showSides];
    [splitView setPosition:left ofDividerAtIndex:0];
    self.restoring = NO;
    [self followFold];
}

// Both sides shown again.
- (void)showSides
{
    NSSplitView *splitView = self.splitView;
    BOOL hidden = NO;
    for (NSView *side in splitView.subviews)
        if (side.isHidden) {
            side.hidden = NO;
            hidden = YES;
        }
    if (hidden)
        [splitView adjustSubviews];
}

- (void)fold:(BOOL)source
{
    NSSplitView *splitView = self.splitView;
    NSView *side = source ? [self sourceSide] : [self previewSide];
    if (side == nil || !splitView.isVertical)
        return;
    double share = [self sourceShare];
    if (share > 0)
        self.openSourceFraction = share;
    self.restoring = YES;
    // The other side shows again first: only one side is folded at a time.
    [self showSides];
    side.hidden = YES;
    [splitView adjustSubviews];
    self.restoring = NO;
    [self followFold];
}

- (void)restore
{
    CGFloat fraction = [TSFullSplitDivider usableFraction:
                        [NSUserDefaults.standardUserDefaults doubleForKey:FullSplitSourceFractionKey]];
    NSSplitView *splitView = self.splitView;
    NSView *source = [self sourceSide];
    CGFloat width = [self sharedWidth];
    // A side folded away before the window was taken apart opens again with it.
    TSFullSplitFold fold = [self fold];
    if (fraction == 0 && fold != TSFullSplitFoldNone) {
        [self reveal:fold == TSFullSplitFoldSource];
        return;
    }
    if (fraction == 0 || source == nil || !splitView.isVertical || width <= 0)
        return;
    CGFloat left = source == splitView.subviews.firstObject ? fraction : 1 - fraction;
    self.restoring = YES;
    [self showSides];
    [splitView setPosition:round(left * width) ofDividerAtIndex:0];
    self.restoring = NO;
    [self followFold];
}

@end
