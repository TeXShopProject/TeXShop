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

typedef NS_ENUM(NSInteger, TSFullSplitFold) {
    TSFullSplitFoldNone = 0,
    TSFullSplitFoldSource = 1,
    TSFullSplitFoldPreview = 2
};

@class TSFullSplitDivider;

// Over the divider at the leading edge of the window, while the side there is folded away.
// NSSplitView does not track a divider whose leading side is folded, so the divider is
// dragged out from here.
@interface TSFullSplitEdgeHandle : NSView
@property (weak) TSFullSplitDivider *divider;
@end

@interface TSFullSplitDivider ()
@property (weak) NSSplitView *splitView;
@property (weak) NSView *sourceView;
@property BOOL restoring;
@property (strong) TSFullSplitEdgeHandle *edgeHandle;
@property TSFullSplitFold lastFold;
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
        if (splitView.delegate == nil)
            splitView.delegate = self;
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
    if (_splitView.delegate == self)
        _splitView.delegate = nil;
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

#pragma mark The split view's delegate

- (CGFloat)splitView:(NSSplitView *)splitView constrainMinCoordinate:(CGFloat)proposedMinimumPosition ofSubviewAt:(NSInteger)dividerIndex
{
    return proposedMinimumPosition + [self minimumWidth];
}

- (CGFloat)splitView:(NSSplitView *)splitView constrainMaxCoordinate:(CGFloat)proposedMaximumPosition ofSubviewAt:(NSInteger)dividerIndex
{
    return proposedMaximumPosition - [self minimumWidth];
}

- (BOOL)splitView:(NSSplitView *)splitView canCollapseSubview:(NSView *)subview
{
    return splitView.isVertical && splitView.subviews.count == 2;
}

// On macOS 26 and later the toolbar item that follows the divider (NSTrackingSeparatorToolbarItem)
// takes a delegate of the split view to be an NSSplitViewController, and asks it for the items next
// to the divider without checking that it answers: creating the item raised an exception. The sides
// here are no split view items.
- (nullable id)_leadingItemAtDividerIndex:(NSInteger)dividerIndex
{
    return nil;
}

- (nullable id)_trailingItemAtDividerIndex:(NSInteger)dividerIndex
{
    return nil;
}

#pragma mark Dragging

- (void)splitViewWillResizeSubviews:(NSNotification *)notification
{
    if (self.restoring || self.dragging || ![TSPreviewSplitDivider isDividerDrag:notification])
        return;
    // A drag starts: what it may have to give back if it ends with a side folded away.
    self.dragging = YES;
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
        // NSSplitView keeps the side at its minimum width, or folds it away close to the edge.
        self.restoring = YES;
        [splitView setPosition:round(x) ofDividerAtIndex:0];
        self.restoring = NO;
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
    [splitView setPosition:left ofDividerAtIndex:0];
    self.restoring = NO;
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
    CGFloat position = side == splitView.subviews.firstObject ? [splitView minPossiblePositionOfDividerAtIndex:0]
                                                               : [splitView maxPossiblePositionOfDividerAtIndex:0];
    self.restoring = YES;
    [splitView setPosition:position ofDividerAtIndex:0];
    self.restoring = NO;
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
    [splitView setPosition:round(left * width) ofDividerAtIndex:0];
    self.restoring = NO;
}

@end
