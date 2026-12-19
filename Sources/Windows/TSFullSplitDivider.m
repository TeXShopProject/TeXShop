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

// The tab at the edge of a side folded away: the width it stands out from the edge, the height
// of its body, and how far its ends spread along the edge.
static const CGFloat TSFullSplitTabWidth = 22;
static const CGFloat TSFullSplitTabHeight = 64;
static const CGFloat TSFullSplitTabFlare = 8;
static const CGFloat TSFullSplitTabRadius = 11;
// A press on the tab that moves less than this is a click; farther, it drags the side out.
static const CGFloat TSFullSplitTabDragDistance = 3;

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

// The tab at the edge of the window where a side is folded away, as the tab of a Slide Over
// app on iPad: a click opens the side as wide as it was, a drag pulls it out.
@interface TSFullSplitRevealTab : NSButton
@property (weak) TSFullSplitDivider *divider;
// The folded side is the source (YES) or the Preview (NO); it is at the leading edge (YES).
@property BOOL source;
@property (nonatomic) BOOL leading;
@property (strong) NSView *material;
@property (strong) NSView *shade;
@property (strong) NSImageView *chevron;
@property (strong, nullable) NSTrackingArea *hoverArea;
@property (nonatomic) BOOL hovered;
@end

@interface TSFullSplitDivider ()
@property (weak) NSSplitView *splitView;
@property (weak) NSView *sourceView;
@property BOOL restoring;
@property (strong, nullable) TSFullSplitEdgeHandle *edgeHandle;
@property (strong, nullable) TSSplitDividerMark *mark;
@property (strong, nullable) TSFullSplitRevealTab *revealTab;
@property (strong, nullable) NSArray<NSLayoutConstraint *> *revealTabPlacement;
@property TSFullSplitFold lastFold;
// The minimum widths of the two sides, as constraints the divider stops at.
@property (strong) NSArray<NSLayoutConstraint *> *minimumWidths;
// Where in the divider the pointer took it, during a drag.
@property CGFloat grabOffset;
// The last press of the mouse in the window: where it was, from the divider (NAN when none).
@property CGFloat pressOffset;
@property (strong, nullable) id pressMonitor;
@property BOOL folding;
// Whether the divider has been taken out of its window (tearDown).
@property BOOL tornDown;
// A drag of the divider going on, and what was remembered when it started.
@property BOOL dragging;
@property (strong, nullable) id rememberedAtDragStart;
@property double shareAtDragStart;
- (void)dragOutFromLeadingEdge;
- (void)dragOutFromEdge:(BOOL)leading;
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


// The outline of the tab with its edge side at x = width: a body with rounded corners away
// from the edge, whose top and bottom spread out into the edge in a curve.
static CGPathRef TSFullSplitTabPath(CGFloat width, CGFloat height, BOOL leading) CF_RETURNS_RETAINED
{
    CGFloat w = width, f = TSFullSplitTabFlare, r = MIN(TSFullSplitTabRadius, w - f), top = height - f;
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, w, 0);
    CGPathAddQuadCurveToPoint(path, NULL, w, f, w - f, f);
    CGPathAddLineToPoint(path, NULL, r, f);
    CGPathAddArcToPoint(path, NULL, 0, f, 0, f + r, r);
    CGPathAddLineToPoint(path, NULL, 0, top - r);
    CGPathAddArcToPoint(path, NULL, 0, top, r, top, r);
    CGPathAddLineToPoint(path, NULL, w - f, top);
    CGPathAddQuadCurveToPoint(path, NULL, w, top, w, height);
    CGPathCloseSubpath(path);
    if (!leading)
        return path;
    // At the leading edge, the tab is the mirror image.
    CGAffineTransform mirror = CGAffineTransformMake(-1, 0, 0, 1, w, 0);
    CGPathRef mirrored = CGPathCreateCopyByTransformingPath(path, &mirror);
    CGPathRelease(path);
    return mirrored;
}

@implementation TSFullSplitRevealTab

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        self.bordered = NO;
        self.title = @"";
        self.buttonType = NSButtonTypeMomentaryChange;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.wantsLayer = YES;
        self.focusRingType = NSFocusRingTypeNone;
        NSView *material = nil;
        if (@available(macOS 26.0, *)) {
            NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:self.bounds];
            material = glass;
        } else {
            NSVisualEffectView *effect = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
            effect.material = NSVisualEffectMaterialHUDWindow;
            effect.blendingMode = NSVisualEffectBlendingModeWithinWindow;
            effect.state = NSVisualEffectStateActive;
            material = effect;
        }
        material.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:material];
        _material = material;
        NSView *shade = [[NSView alloc] initWithFrame:self.bounds];
        shade.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        shade.wantsLayer = YES;
        [self addSubview:shade];
        _shade = shade;
        NSImageView *chevron = [[NSImageView alloc] initWithFrame:NSZeroRect];
        chevron.imageScaling = NSImageScaleNone;
        chevron.contentTintColor = NSColor.secondaryLabelColor;
        [self addSubview:chevron];
        _chevron = chevron;
        self.layer.mask = [CAShapeLayer layer];
        // To VoiceOver, one button; what it is made of says nothing.
        self.accessibilityRole = NSAccessibilityButtonRole;
        for (NSView *part in @[material, shade, chevron])
            part.accessibilityElement = NO;
    }
    return self;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (BOOL)mouseDownCanMoveWindow
{
    return NO;
}

- (void)setLeading:(BOOL)leading
{
    _leading = leading;
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightSemibold];
    // The arrow points the way the side opens.
    NSString *name = leading ? @"chevron.right" : @"chevron.left";
    self.chevron.image = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil] imageWithSymbolConfiguration:config];
    self.needsLayout = YES;
}

- (void)updateLook
{
    // A little darker under the pointer.
    BOOL dark = [self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] == NSAppearanceNameDarkAqua;
    CGFloat alpha = self.hovered ? (dark ? 0.34 : 0.30) : (dark ? 0.20 : 0.16);
    CGFloat white = dark ? 0.62 : 0.42;
    self.shade.layer.backgroundColor = [NSColor colorWithWhite:white alpha:alpha].CGColor;
    self.chevron.contentTintColor = self.hovered ? NSColor.labelColor : NSColor.secondaryLabelColor;
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self updateLook];
}

- (void)layout
{
    [super layout];
    NSRect bounds = self.bounds;
    CAShapeLayer *mask = (CAShapeLayer *)self.layer.mask;
    mask.frame = bounds;
    CGPathRef path = TSFullSplitTabPath(NSWidth(bounds), NSHeight(bounds), self.leading);
    mask.path = path;
    CGPathRelease(path);
    NSSize size = self.chevron.image.size;
    // In the middle of the body, a little away from the edge.
    CGFloat body = NSWidth(bounds) - TSFullSplitTabFlare / 2;
    CGFloat x = self.leading ? NSWidth(bounds) - body + (body - size.width) / 2 : (body - size.width) / 2;
    self.chevron.frame = NSMakeRect(round(x), round(NSMidY(bounds) - size.height / 2), size.width, size.height);
    [self updateLook];
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    if (self.hoverArea != nil)
        [self removeTrackingArea:self.hoverArea];
    self.hoverArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:self.hoverArea];
    NSPoint pointer = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
    self.hovered = self.window != nil && NSPointInRect(pointer, self.bounds);
}

- (void)setHovered:(BOOL)hovered
{
    if (_hovered == hovered)
        return;
    _hovered = hovered;
    [self updateLook];
}

- (void)mouseEntered:(NSEvent *)event
{
    self.hovered = YES;
}

- (void)mouseExited:(NSEvent *)event
{
    self.hovered = NO;
}

- (void)resetCursorRects
{
    [self addCursorRect:self.bounds cursor:NSCursor.arrowCursor];
}

// Only the outline of the tab takes the mouse.
- (NSView *)hitTest:(NSPoint)point
{
    NSView *hit = [super hitTest:point];
    if (hit == nil)
        return nil;
    NSPoint local = [self convertPoint:point fromView:self.superview];
    CGPathRef path = TSFullSplitTabPath(NSWidth(self.bounds), NSHeight(self.bounds), self.leading);
    BOOL inside = CGPathContainsPoint(path, NULL, local, false);
    CGPathRelease(path);
    return inside ? self : nil;
}

- (void)mouseDown:(NSEvent *)event
{
    NSWindow *window = self.window;
    NSPoint start = event.locationInWindow;
    while (YES) {
        NSEvent *next = [window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
        if (next == nil)
            return;
        if (next.type == NSEventTypeLeftMouseUp) {
            [self performClick:nil];
            return;
        }
        NSPoint at = next.locationInWindow;
        if (hypot(at.x - start.x, at.y - start.y) >= TSFullSplitTabDragDistance) {
            [self.divider dragOutFromEdge:self.leading];
            return;
        }
    }
}

@end

static NSLayoutConstraint *TSFullSplitLowPriority(NSLayoutConstraint *constraint)
{
    constraint.priority = NSLayoutPriorityDefaultLow;
    return constraint;
}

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
        _mark = [[TSSplitDividerMark alloc] initWithSplitView:splitView];
        [self placeEdgeHandle];
    }
    return self;
}

- (void)tearDown
{
    if (self.tornDown)
        return;
    self.tornDown = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self takeOutOfWindow];
}

// The minimum widths, the watch on presses of the mouse button, and the views over the divider out of
// the window, on the main thread. The divider lets go of them here.
- (void)takeOutOfWindow
{
    TSLetGoOnMainThread([self handOver], TSRunHandedBlock);
}

// What -takeOutOfWindow does, as a retained block that holds the only references to what the divider
// put into the window: once it is handed over, nothing on this thread keeps them. Nothing here is
// autoreleased, which would keep it in this thread's pool.
- (void *)handOver
{
    NSMutableArray<NSLayoutConstraint *> *constraints = [[NSMutableArray alloc] initWithArray:_minimumWidths ?: @[]];
    [constraints addObjectsFromArray:_revealTabPlacement ?: @[]];
    id monitor = _pressMonitor;
    NSMutableArray<NSView *> *views = [[NSMutableArray alloc] init];
    TSFullSplitEdgeHandle *handle = _edgeHandle;
    if (handle != nil)
        [views addObject:handle];
    TSFullSplitRevealTab *tab = _revealTab;
    if (tab != nil)
        [views addObject:tab];
    TSSplitDividerMark *mark = _mark;
    _minimumWidths = @[];
    _revealTabPlacement = nil;
    _pressMonitor = nil;
    _edgeHandle = nil;
    _revealTab = nil;
    _mark = nil;
    dispatch_block_t block = ^{
        [NSLayoutConstraint deactivateConstraints:constraints];
        if (monitor != nil)
            [NSEvent removeMonitor:monitor];
        for (NSView *view in views)
            [view removeFromSuperview];
        [mark takeAway];
    };
    return (__bridge_retained void *)[block copy];
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (!_tornDown)
        [self takeOutOfWindow];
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

// The side that folds away with the divider at a position: one less than half its minimum width
// wide; none between.
- (NSView *)sideFoldedAtPosition:(CGFloat)position
{
    NSSplitView *splitView = self.splitView;
    CGFloat half = [self minimumWidth] / 2;
    if (position < half)
        return splitView.subviews.firstObject;
    if (position > [self sharedWidth] - half)
        return splitView.subviews.lastObject;
    return nil;
}

// During a drag of the divider: a side dragged to less than half its minimum width folds
// away, as the sidebar of a Finder window does; short of that it stays at its minimum width
// (the constraints). Dragged back in the same drag, NSSplitView opens it again.
- (void)foldByDrag
{
    NSSplitView *splitView = self.splitView;
    if (self.folding || ![TSPreviewSplitDivider isDragEvent:NSApp.currentEvent] || splitView.subviews.count != 2)
        return;
    // While the divider follows the pointer freely, it shows where in the divider the pointer holds it.
    CGFloat position = [self dividerPosition], minimum = [self minimumWidth], pointer = [self proposedPosition] + self.grabOffset;
    if (position > minimum && position < [self sharedWidth] - minimum)
        self.grabOffset = pointer - position;
    NSView *side = [self sideFoldedAtPosition:pointer - self.grabOffset];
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
    [self dragOutFromEdge:YES];
}

// Drags the divider out of the leading (YES) or the trailing edge, with the mouse button down
// on the edge handle or on the tab of the folded side, and on to the opposite edge if the
// pointer goes there.
- (void)dragOutFromEdge:(BOOL)leading
{
    NSSplitView *splitView = self.splitView;
    NSWindow *window = splitView.window;
    if (window == nil || splitView.subviews.count != 2)
        return;
    while (YES) {
        NSEvent *event = [window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
        if (event == nil)
            break;
        CGFloat x = [splitView convertPoint:event.locationInWindow fromView:nil].x - splitView.dividerThickness / 2;
        // As in a drag of the divider itself: less than half the minimum width from an edge, the
        // side there is folded, the folded side itself near its own edge, the other side near the
        // opposite one; between, both are open, each at least at its minimum width.
        NSView *folded = [self sideFoldedAtPosition:x];
        self.restoring = YES;
        BOOL changed = NO;
        for (NSView *part in splitView.subviews)
            if (part.isHidden != (part == folded)) {
                part.hidden = part == folded;
                changed = YES;
            }
        if (changed)
            [splitView adjustSubviews];
        // The constraints keep each side at least at its minimum width.
        if (folded == nil)
            [splitView setPosition:round(x) ofDividerAtIndex:0];
        self.restoring = NO;
        [self followFold];
        if (event.type == NSEventTypeLeftMouseUp)
            break;
    }
    // As with a drag of the divider itself, the source's share is remembered once both sides are
    // open; nothing is remembered when the side stays folded, which opens again as wide as before.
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
    if (splitView == nil || superview == nil || self.tornDown)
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

// The tab at the edge where a side is folded away: in the middle of the height that can be
// seen of the other side, below the toolbar and the annotation toolbar.
- (void)placeRevealTab
{
    NSSplitView *splitView = self.splitView;
    NSView *superview = splitView.superview;
    TSFullSplitFold fold = [self fold];
    NSView *folded = fold == TSFullSplitFoldSource ? [self sourceSide] : fold == TSFullSplitFoldPreview ? [self previewSide] : nil;
    NSView *shown = fold == TSFullSplitFoldSource ? [self previewSide] : [self sourceSide];
    NSArray<NSLayoutConstraint *> *placement = self.revealTabPlacement;
    if (folded == nil || shown == nil || superview == nil || self.tornDown) {
        if (placement != nil)
            [NSLayoutConstraint deactivateConstraints:placement];
        self.revealTabPlacement = nil;
        [self.revealTab removeFromSuperview];
        return;
    }
    BOOL source = fold == TSFullSplitFoldSource;
    BOOL leading = folded == splitView.subviews.firstObject;
    TSFullSplitRevealTab *tab = self.revealTab;
    if (tab == nil) {
        tab = [[TSFullSplitRevealTab alloc] initWithFrame:NSMakeRect(0, 0, TSFullSplitTabWidth, TSFullSplitTabHeight + 2 * TSFullSplitTabFlare)];
        tab.divider = self;
        tab.target = self;
        tab.action = @selector(revealTabClicked:);
        self.revealTab = tab;
    }
    BOOL moved = tab.superview != superview || tab.source != source || tab.leading != leading || placement == nil;
    tab.source = source;
    tab.leading = leading;
    NSString *name = source ? NSLocalizedString(@"Show Source", @"Tab at the edge of the single window, over the source folded away")
                            : NSLocalizedString(@"Show Preview", @"Tab at the edge of the single window, over the Preview folded away");
    tab.toolTip = name;
    tab.accessibilityLabel = name;
    if (!moved)
        return;
    if (placement != nil)
        [NSLayoutConstraint deactivateConstraints:placement];
    if (tab.superview != superview)
        [superview addSubview:tab positioned:NSWindowAbove relativeTo:nil];
    NSLayoutConstraint *edge = leading ? [tab.leadingAnchor constraintEqualToAnchor:splitView.leadingAnchor]
                                       : [tab.trailingAnchor constraintEqualToAnchor:splitView.trailingAnchor];
    placement = @[
        edge,
        [tab.widthAnchor constraintEqualToConstant:TSFullSplitTabWidth],
        [tab.heightAnchor constraintEqualToConstant:TSFullSplitTabHeight + 2 * TSFullSplitTabFlare],
        // Over the dimple of the divider, in the middle of its height, as long as the tab stays
        // below the toolbar and the annotation toolbar; otherwise just below them.
        TSFullSplitLowPriority([tab.centerYAnchor constraintEqualToAnchor:splitView.centerYAnchor]),
        [tab.topAnchor constraintGreaterThanOrEqualToAnchor:shown.safeAreaLayoutGuide.topAnchor],
        [tab.bottomAnchor constraintLessThanOrEqualToAnchor:shown.safeAreaLayoutGuide.bottomAnchor],
    ];
    self.revealTabPlacement = placement;
    [NSLayoutConstraint activateConstraints:placement];
}

- (void)revealTabClicked:(TSFullSplitRevealTab *)tab
{
    // As Command-1 does: the side opens as wide as it was, and takes the keyboard.
    BOOL source = tab.source;
    [self reveal:source];
    if (self.focusSide)
        self.focusSide(source);
}

// A side folded away or opened again: the keyboard leaves a folded side.
- (void)followFold
{
    [self placeEdgeHandle];
    [self placeRevealTab];
    TSFullSplitFold fold = [self fold];
    if (fold == self.lastFold)
        return;
    self.lastFold = fold;
    // The bands of the source's divider take the colors of the side that is shown (#114).
    [NSNotificationCenter.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:self.splitView];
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
