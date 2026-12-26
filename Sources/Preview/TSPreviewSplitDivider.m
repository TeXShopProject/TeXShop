// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSPreviewSplitDivider.h"
#import "TSPreviewScrollerKeeper.h"

// No part can be dragged lower than this, or narrower than the next, beside the other; dragged
// to less than half of it, the part shrinks away and folds into the other when let go.
static const CGFloat TSSplitPartMinimumHeight = 100;
static const CGFloat TSSplitPartMinimumWidth = 150;

// The text at the top edge of a part, as a point on a page, and where the part was left.
@interface TSPreviewSplitAnchor : NSObject
@property (strong) PDFPage *page;
@property NSPoint point;
@property CGFloat scale;
// The scroll position the part was left at. While it is unchanged, the part still
// shows the same text, so the same point is kept, even while the part has no height.
@property NSPoint origin;
// The size of the part before the current resize.
@property NSSize size;
// PDFKit is not told about the size of the part until the resize is over.
@property BOOL quiet;
@end

@implementation TSPreviewSplitAnchor
@end

// The text at the top of a part that shows the source: a character, and how far below the top of
// its line the top of the part is.
@interface TSTextSplitAnchor : NSObject
@property NSUInteger index;
@property CGFloat offset;
@end

@implementation TSTextSplitAnchor
@end

@interface TSPreviewSplitDivider () <NSSplitViewDelegate>
@property (weak) NSSplitView *splitView;
@property (strong) NSMapTable<PDFView *, TSPreviewSplitAnchor *> *anchors;
// The parts of the divider drag going on.
@property (strong, nullable) NSArray<PDFView *> *dragParts;
// A drag of the divider going on, and the lengths of the parts when it started.
@property BOOL dragging;
@property (strong, nullable) NSArray<NSNumber *> *lengthsAtDragStart;
// The text at the top of each part that shows the source, from the start of the drag on.
@property (strong) NSMapTable<NSTextView *, TSTextSplitAnchor *> *textAnchors;
// After the drag, a part left shorter than its minimum length closes or opens to it.
@property (strong, nullable) NSTimer *settleTimer;
@property BOOL settling;
// The divider is being put in place by the closing or opening of a part.
@property BOOL placingPart;
@property BOOL keepingTextTops;
@property (strong, nullable) TSSplitDividerMark *mark;
// Whether the divider has been taken out of its window (tearDown).
@property BOOL tornDown;
@end

static NSClipView *TSPartClip(PDFView *view)
{
    NSClipView *clip = view.documentView.enclosingScrollView.contentView;
    return [clip isKindOfClass:[NSClipView class]] ? clip : nil;
}

// The top edge of a part, in clip view coordinates. The content insets are left out:
// up to macOS 26, AppKit gives the top part a content inset as large as the change of
// the window's height for a moment while the window is resized, and a place noted then
// was put back that much too low once the inset was gone.
static CGFloat TSPartTop(NSClipView *clip)
{
    return clip.isFlipped ? NSMinY(clip.bounds) : NSMaxY(clip.bounds);
}

// Whether the scroll position of a part is still where it was left. A move of less than a
// point is not a scroll by the user: AppKit aligns the position to the pixels of the
// screen, for instance when the top part gets a content inset for a moment while the
// window is resized, and reading the text at the top again then let it creep.
static BOOL TSPartStillAt(NSClipView *clip, NSPoint origin)
{
    CGFloat unit = NSHeight(clip.frame) > 0 ? NSHeight(clip.bounds) / NSHeight(clip.frame) : 1;
    return fabs(clip.bounds.origin.x - origin.x) < unit && fabs(clip.bounds.origin.y - origin.y) < unit;
}

// The text view a part of the split shows the source in, if it does.
static NSTextView *TSPartTextView(NSView *part)
{
    if ([part isKindOfClass:[NSScrollView class]] && [((NSScrollView *)part).documentView isKindOfClass:[NSTextView class]])
        return (NSTextView *)((NSScrollView *)part).documentView;
    return nil;
}

// How long a part is while the divider is dragged on beyond its minimum length, when the pointer
// would make it that long: half as fast as the pointer at first, then faster, but never more than
// one and a half times as fast, so that a small move of the pointer near the edge moves the divider
// only a little. The part is gone when the pointer reaches the edge.
static CGFloat TSSplitStretchedLength(CGFloat length, CGFloat minimum)
{
    if (length >= minimum)
        return length;
    if (length <= 0 || minimum <= 0)
        return 0;
    return round(1.5 * length - 0.5 * length * length / minimum);
}

// Whether a part can follow a change of its height without PDFKit.
//
// PDFKit answers every size change of a PDFView by scrolling to the top of its
// current page, and only then could the top be put back. During a drag that
// happened at every step, and the parts jumped away and back all the time. A
// part whose scale does not depend on its height only needs its scroll view to
// follow the new size, and then PDFKit is told once the resize is over.
static BOOL TSPartCanResizeQuietly(PDFView *view)
{
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    if (scroll.superview != view || TSPartClip(view) == nil)
        return NO;
    if (!view.autoScales)
        return YES;
    // Automatic scaling of continuous pages only fits the width.
    return view.displayMode == kPDFDisplaySinglePageContinuous || view.displayMode == kPDFDisplayTwoUpContinuous;
}

// Whether the parts fill the split view: they line up with its edges, with the dividers between them.
static BOOL TSSplitViewPartsFill(NSSplitView *splitView, NSArray<NSView *> *parts)
{
    BOOL vertical = splitView.isVertical;
    NSRect bounds = splitView.bounds;
    CGFloat position = vertical ? NSMinX(bounds) : NSMinY(bounds);
    for (NSView *part in parts) {
        NSRect frame = part.frame;
        if (vertical ? (NSMinX(frame) != position || NSMinY(frame) != NSMinY(bounds) || NSHeight(frame) != NSHeight(bounds))
                     : (NSMinY(frame) != position || NSMinX(frame) != NSMinX(bounds) || NSWidth(frame) != NSWidth(bounds)))
            return NO;
        position = (vertical ? NSMaxX(frame) : NSMaxY(frame)) + splitView.dividerThickness;
    }
    return position - splitView.dividerThickness == (vertical ? NSMaxX(bounds) : NSMaxY(bounds));
}

// Gives the parts the new size of the split view. NSSplitView sizes them as it does without
// a delegate. But once a view in the window uses Auto Layout, as the line along the active
// part does, NSSplitView leaves the sizing to a delegate that implements
// splitView:resizeSubviewsWithOldSize:, and its own sizing leaves the parts as they were
// (#47). Then each part keeps its share of the length along the split, and takes the whole
// size across it.
static void TSSplitViewSizeParts(NSSplitView *splitView, NSSize oldSize)
{
    NSMutableArray<NSView *> *parts = [NSMutableArray array];
    for (NSView *subview in splitView.subviews)
        if (!subview.isHidden)
            [parts addObject:subview];
    if (parts.count == 0)
        return;
    id<NSSplitViewDelegate> delegate = splitView.delegate;
    splitView.delegate = nil;
    [splitView resizeSubviewsWithOldSize:oldSize];
    splitView.delegate = delegate;
    if (TSSplitViewPartsFill(splitView, parts))
        return;
    BOOL vertical = splitView.isVertical;
    NSRect bounds = splitView.bounds;
    CGFloat thickness = splitView.dividerThickness;
    CGFloat oldTotal = 0;
    for (NSView *part in parts)
        oldTotal += vertical ? NSWidth(part.frame) : NSHeight(part.frame);
    CGFloat newTotal = MAX(0, (vertical ? NSWidth(bounds) : NSHeight(bounds)) - thickness * (parts.count - 1));
    CGFloat position = vertical ? NSMinX(bounds) : NSMinY(bounds);
    CGFloat used = 0;
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSView *part = parts[i];
        CGFloat length;
        if (i + 1 == parts.count)
            length = newTotal - used;
        else if (oldTotal > 0)
            length = round((vertical ? NSWidth(part.frame) : NSHeight(part.frame)) * newTotal / oldTotal);
        else
            length = round(newTotal / parts.count);
        length = MAX(0, MIN(length, newTotal - used));
        part.frame = vertical ? NSMakeRect(position, NSMinY(bounds), length, NSHeight(bounds))
                              : NSMakeRect(NSMinX(bounds), position, NSWidth(bounds), length);
        position += length + thickness;
        used += length;
    }
}

// The band under the toolbar that the first of parts one above the other runs under, in a window
// whose content runs under the toolbar.
static CGFloat TSSplitHiddenTop(NSSplitView *splitView)
{
    if (splitView.isVertical || !(splitView.window.styleMask & NSWindowStyleMaskFullSizeContentView))
        return 0;
    return MAX(0, splitView.safeAreaInsets.top);
}

// Where the length the parts share starts along the split, and how long it is, without the divider.
static CGFloat TSSplitStart(NSSplitView *splitView)
{
    return (splitView.isVertical ? NSMinX(splitView.bounds) : NSMinY(splitView.bounds)) + TSSplitHiddenTop(splitView);
}

static CGFloat TSSplitSharedLength(NSSplitView *splitView)
{
    CGFloat whole = splitView.isVertical ? NSWidth(splitView.bounds) : NSHeight(splitView.bounds);
    return MAX(0, whole - TSSplitHiddenTop(splitView) - splitView.dividerThickness);
}

// The length of a part along the split, the band under the toolbar left out.
static CGFloat TSSplitPartLength(NSSplitView *splitView, NSView *part)
{
    if (part.isHidden || [splitView isSubviewCollapsed:part])
        return 0;
    CGFloat length = splitView.isVertical ? NSWidth(part.frame) : NSHeight(part.frame);
    if (part == splitView.subviews.firstObject)
        length -= TSSplitHiddenTop(splitView);
    return MAX(0, length);
}

@implementation TSPreviewSplitDivider

+ (CGFloat)minimumLengthInSplitView:(NSSplitView *)splitView
{
    CGFloat minimum = splitView.isVertical ? TSSplitPartMinimumWidth : TSSplitPartMinimumHeight;
    return MAX(0, MIN(minimum, floor(TSSplitSharedLength(splitView) / 3)));
}

- (instancetype)initWithSplitView:(NSSplitView *)splitView
{
    self = [super init];
    if (self) {
        _splitView = splitView;
        _anchors = [NSMapTable weakToStrongObjectsMapTable];
        _textAnchors = [NSMapTable weakToStrongObjectsMapTable];
        // The split view tells its delegate when it changes its size.
        if (splitView.delegate == nil)
            splitView.delegate = self;
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(splitViewWillResizeSubviews:)
                       name:NSSplitViewWillResizeSubviewsNotification object:splitView];
        [center addObserver:self selector:@selector(splitViewDidResizeSubviews:)
                       name:NSSplitViewDidResizeSubviewsNotification object:splitView];
        _mark = [[TSSplitDividerMark alloc] initWithSplitView:splitView];
    }
    return self;
}

void TSLetGoOnMainThread(void *context, dispatch_function_t work)
{
    if (NSThread.isMainThread)
        work(context);
    else
        dispatch_async_f(dispatch_get_main_queue(), context, work);
}

void TSRunHandedBlock(void *context)
{
    dispatch_block_t block = (__bridge_transfer dispatch_block_t)context;
    block();
}

- (void)tearDown
{
    if (self.tornDown)
        return;
    self.tornDown = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self takeOutOfWindow];
    self.settling = NO;
}

// The mark out of the window, a part closing or opening stopped, and the parts quiet during a drag
// telling their frames again, on the main thread. The divider lets go here of the mark, the timer, the
// parts of a drag going on and what it noted of the parts.
- (void)takeOutOfWindow
{
    TSLetGoOnMainThread([self handOver], TSRunHandedBlock);
}

// What -takeOutOfWindow does, as a retained block that holds the only references to the mark, the timer,
// the parts of a drag and the tables of the parts: once it is handed over, nothing on this thread keeps
// them. The parts are looked up in the tables on the main thread: an array of them made here would hold
// them in this thread's pool. Nothing here is autoreleased either.
- (void *)handOver
{
    NSMapTable<PDFView *, TSPreviewSplitAnchor *> *anchors = _anchors;
    NSMapTable<NSTextView *, TSTextSplitAnchor *> *textAnchors = _textAnchors;
    NSArray<PDFView *> *dragParts = _dragParts;
    TSSplitDividerMark *mark = _mark;
    NSTimer *timer = _settleTimer;
    _anchors = [[NSMapTable alloc] initWithKeyOptions:NSPointerFunctionsWeakMemory valueOptions:NSPointerFunctionsStrongMemory capacity:0];
    _textAnchors = [[NSMapTable alloc] initWithKeyOptions:NSPointerFunctionsWeakMemory valueOptions:NSPointerFunctionsStrongMemory capacity:0];
    _dragParts = nil;
    _mark = nil;
    _settleTimer = nil;
    dispatch_block_t block = ^{
        [timer invalidate];
        for (PDFView *view in anchors.keyEnumerator.allObjects)
            if ([anchors objectForKey:view].quiet)
                view.postsFrameChangedNotifications = YES;
        // Let go of here, with the block.
        (void)textAnchors.count;
        (void)dragParts.count;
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

// The split view whose divider the last press of the mouse button was on, if any.
static __weak NSSplitView *TSPressedSplitView;

+ (void)load
{
    // Every press of the mouse button passes through -[NSApplication sendEvent:], also the one that
    // starts a divider drag, before NSSplitView tracks the drag itself.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown handler:^NSEvent *(NSEvent *event) {
            [TSPreviewSplitDivider noteMouseDown:event];
            return event;
        }];
    });
}


+ (void)noteMouseDown:(NSEvent *)event
{
    // A window that is not on screen is found by its number. A press whose window is not found at all
    // is on no divider of TeXShop's.
    NSWindow *window = event.window;
    if (window == nil && event.windowNumber > 0)
        for (NSWindow *candidate in NSApp.windows)
            if (candidate.windowNumber == event.windowNumber)
                window = candidate;
    [self notePressAt:event.locationInWindow inWindow:window];
}

+ (void)notePressAt:(NSPoint)point inWindow:(nullable NSWindow *)window
{
    // The view the press goes to, as the window finds it: a split view itself only when the press is on
    // one of its dividers (with the room AppKit gives a thin divider), and the outer one where two meet.
    // It is looked for where the divider is at the press: a drag moves it away from that place.
    NSView *content = window.contentView;
    NSView *hit = nil;
    if (content != nil) {
        // Where the content runs under the title bar and the toolbar, a press there goes to them, not to the
        // content: only the content's safe area counts. Its edges count as inside: a press on its top line
        // lands on the content.
        NSPoint inContent = [content convertPoint:point fromView:nil];
        NSRect safe = content.safeAreaRect;
        BOOL inSafeArea = inContent.x >= NSMinX(safe) && inContent.x <= NSMaxX(safe) &&
                          inContent.y >= NSMinY(safe) && inContent.y <= NSMaxY(safe);
        if (inSafeArea)
            hit = [content hitTest:content.superview ? [content convertPoint:inContent toView:content.superview] : inContent];
    }
    TSPressedSplitView = [hit isKindOfClass:[NSSplitView class]] ? (NSSplitView *)hit : nil;
}
// While the mouse button is held on a divider, NSSplitView follows the pointer on every event it gets,
// not only when the mouse moves: a trackpad that senses pressure sends a pressure event between the
// moves, and each of them places the divider too.
+ (BOOL)isDragEvent:(nullable NSEvent *)event
{
    return event.type == NSEventTypeLeftMouseDragged || event.type == NSEventTypePressure;
}

+ (BOOL)isDividerDrag:(NSNotification *)notification
{
    // A resize is a divider drag when it happens during a mouse drag that started on a divider of
    // this split view, and is not a resize of the window itself. A split view that the program
    // resizes while the user drags something else is not dragged.
    NSSplitView *splitView = notification.object;
    if (![splitView isKindOfClass:[NSSplitView class]] || splitView.window == nil || splitView.window.inLiveResize ||
        ![TSPreviewSplitDivider isDragEvent:NSApp.currentEvent])
        return NO;
    return TSPressedSplitView == splitView;
}

+ (NSUInteger)topCharacterOfTextView:(NSTextView *)textView offset:(CGFloat *)offset
{
    NSClipView *clip = textView.enclosingScrollView.contentView;
    NSLayoutManager *layout = textView.layoutManager;
    NSTextContainer *container = textView.textContainer;
    if (clip == nil || layout == nil || container == nil || textView.string.length == 0 || NSHeight(clip.bounds) <= 0)
        return NSNotFound;
    // Below the content inset: under the toolbar the text is not read.
    CGFloat top = clip.isFlipped ? NSMinY(clip.bounds) + clip.contentInsets.top : NSMaxY(clip.bounds) - clip.contentInsets.top;
    NSPoint inText = [textView convertPoint:NSMakePoint(NSMinX(clip.bounds), top) fromView:clip];
    NSPoint origin = textView.textContainerOrigin;
    NSUInteger glyph = [layout glyphIndexForPoint:NSMakePoint(inText.x - origin.x, inText.y - origin.y) inTextContainer:container];
    NSRect line = [layout lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL];
    if (offset != NULL)
        *offset = inText.y - (NSMinY(line) + origin.y);
    return [layout characterIndexForGlyphAtIndex:glyph];
}

+ (void)scrollTextView:(NSTextView *)textView toCharacter:(NSUInteger)index offset:(CGFloat)offset
{
    NSScrollView *scroll = textView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    NSLayoutManager *layout = textView.layoutManager;
    NSUInteger length = textView.string.length;
    if (index == NSNotFound || clip == nil || layout == nil || textView.textContainer == nil || length == 0 ||
        NSHeight(clip.bounds) <= 0 || !clip.isFlipped)
        return;
    NSUInteger glyph = [layout glyphIndexForCharacterAtIndex:MIN(index, length - 1)];
    NSRect line = [layout lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL];
    CGFloat y = NSMinY(line) + textView.textContainerOrigin.y + offset;
    NSRect bounds = clip.bounds;
    bounds.origin.y = [clip convertPoint:NSMakePoint(0, y) fromView:textView].y - clip.contentInsets.top;
    NSPoint target = [clip constrainBoundsRect:bounds].origin;
    target.x = NSMinX(clip.bounds);
    if (fabs(target.y - NSMinY(clip.bounds)) < 0.5)
        return;
    [clip scrollToPoint:target];
    [scroll reflectScrolledClipView:clip];
}

// Notes the text at the top of each part that shows the source.
- (void)noteTextTops
{
    [self forgetTextTops];
    for (NSView *part in self.splitView.subviews) {
        NSTextView *textView = TSPartTextView(part);
        if (textView == nil || part.isHidden)
            continue;
        CGFloat offset = 0;
        NSUInteger index = [TSPreviewSplitDivider topCharacterOfTextView:textView offset:&offset];
        if (index == NSNotFound)
            continue;
        TSTextSplitAnchor *anchor = [TSTextSplitAnchor new];
        anchor.index = index;
        anchor.offset = offset;
        [self.textAnchors setObject:anchor forKey:textView];
        // AppKit scrolls the text when the drag ends, before the drag is seen to be over: it is put
        // back at once, so that it is not drawn where AppKit put it.
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(textClipMoved:)
                                                   name:NSViewBoundsDidChangeNotification object:textView.enclosingScrollView.contentView];
    }
}

- (void)forgetTextTops
{
    for (NSTextView *textView in self.textAnchors.keyEnumerator.allObjects)
        [NSNotificationCenter.defaultCenter removeObserver:self name:NSViewBoundsDidChangeNotification
                                                    object:textView.enclosingScrollView.contentView];
    [self.textAnchors removeAllObjects];
}

- (void)textClipMoved:(NSNotification *)notification
{
    if (self.dragging && !self.keepingTextTops && NSApp.currentEvent.type == NSEventTypeLeftMouseUp)
        [self keepTextTops];
}

// Puts the text noted at the start of the drag back at the top of each part that shows the source.
// AppKit moves it: at the end of the drag, and while it lays out more of the text.
- (void)keepTextTops
{
    if (self.keepingTextTops)
        return;
    self.keepingTextTops = YES;
    for (NSTextView *textView in self.textAnchors.keyEnumerator.allObjects) {
        NSScrollView *scroll = textView.enclosingScrollView;
        if (scroll.superview != self.splitView || scroll.isHidden)
            continue;
        TSTextSplitAnchor *anchor = [self.textAnchors objectForKey:textView];
        [TSPreviewSplitDivider scrollTextView:textView toCharacter:anchor.index offset:anchor.offset];
    }
    self.keepingTextTops = NO;
}

// The parts of the split that show a document.
- (NSArray<PDFView *> *)parts
{
    NSMutableArray<PDFView *> *parts = [NSMutableArray array];
    for (NSView *subview in self.splitView.subviews)
        if ([subview isKindOfClass:[PDFView class]] && !subview.isHidden && ((PDFView *)subview).document != nil)
            [parts addObject:(PDFView *)subview];
    return parts;
}

- (TSPreviewSplitAnchor *)anchorForView:(PDFView *)view
{
    NSClipView *clip = TSPartClip(view);
    BOOL empty = clip == nil || NSIsEmptyRect(clip.bounds);
    TSPreviewSplitAnchor *anchor = [self.anchors objectForKey:view];
    // The part still shows the text it was left with: keep the same point, instead of
    // reading it back from the scroll position, which may have been limited by the end
    // of the document or by a part without height.
    if (anchor != nil && anchor.page.document == view.document && anchor.scale == view.scaleFactor &&
        (empty || TSPartStillAt(clip, anchor.origin)))
        return anchor;
    BOOL wasQuiet = anchor.quiet;
    anchor = nil;
    if (!empty) {
        NSPoint top = [view convertPoint:NSMakePoint(NSMidX(clip.bounds), TSPartTop(clip)) fromView:clip];
        PDFPage *page = [view pageForPoint:top nearest:YES];
        if (page != nil) {
            anchor = [TSPreviewSplitAnchor new];
            anchor.page = page;
            anchor.point = [view convertPoint:top toPage:page];
            anchor.origin = clip.bounds.origin;
            anchor.scale = view.scaleFactor;
            anchor.quiet = wasQuiet;
        }
    }
    if (anchor != nil)
        [self.anchors setObject:anchor forKey:view];
    else {
        if (wasQuiet)
            view.postsFrameChangedNotifications = YES;
        [self.anchors removeObjectForKey:view];
    }
    return anchor;
}

// Scrolls the part so that the point of the anchor is at its top edge, as far as the document allows.
- (void)restore:(TSPreviewSplitAnchor *)anchor inView:(PDFView *)view
{
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    NSClipView *clip = TSPartClip(view);
    if (clip == nil)
        return;
    if (!NSIsEmptyRect(clip.bounds) && anchor.page.document == view.document) {
        NSPoint point = [clip convertPoint:[view convertPoint:anchor.point fromPage:anchor.page] fromView:view];
        NSRect bounds = clip.bounds;
        bounds.origin.y += point.y - TSPartTop(clip);
        NSPoint target = TSPreviewConstrainedOrigin(clip, bounds);
        if (!NSEqualPoints(target, clip.bounds.origin)) {
            [clip scrollToPoint:target];
            [scroll reflectScrolledClipView:clip];
        }
    }
    anchor.origin = clip.bounds.origin;
    TSPreviewPlaceSetByProgram(view);
}

// Gets each part ready to keep its top through a resize.
- (void)prepareParts:(NSArray<PDFView *> *)parts quietly:(BOOL)quietly
{
    for (PDFView *view in parts) {
        TSPreviewSplitAnchor *anchor = [self anchorForView:view];
        if (anchor == nil)
            continue;
        anchor.size = view.bounds.size;
        if (quietly && !anchor.quiet && view.postsFrameChangedNotifications && TSPartCanResizeQuietly(view)) {
            view.postsFrameChangedNotifications = NO;
            anchor.quiet = YES;
        }
    }
}

// Puts the text back at the top of each part after a resize.
- (void)followParts:(NSArray<PDFView *> *)parts
{
    BOOL quiet = NO;
    for (PDFView *view in parts) {
        TSPreviewSplitAnchor *anchor = [self.anchors objectForKey:view];
        if (anchor == nil)
            continue;
        if (anchor.quiet) {
            // The scroll view follows the part as with autoresizing; a flipped clip view
            // keeps its top by itself.
            NSScrollView *scroll = view.documentView.enclosingScrollView;
            NSRect frame = scroll.frame;
            frame.size.width = MAX(0, NSWidth(frame) + NSWidth(view.bounds) - anchor.size.width);
            frame.size.height = MAX(0, NSHeight(frame) + NSHeight(view.bounds) - anchor.size.height);
            scroll.frame = frame;
            quiet = YES;
        } else
            [view layoutDocumentView];
        // A new magnification, as with Fit to Window when the width changes too: the part
        // kept the text at the top of the area where it can be read while it changed its
        // size, below the toolbar for the upper part. The top edge of the part is under the
        // toolbar, and putting the text there back would move what can be read (#53).
        if (!anchor.quiet && view.scaleFactor != anchor.scale && TSPreviewSizeChangeKeptText(view)) {
            [self.anchors removeObjectForKey:view];
            continue;
        }
        [self restore:anchor inView:view];
    }
    // PDFKit catches up once the drag or the live resize is over: the event loop is
    // back in the default mode only then.
    if (quiet) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(finishQuietResize) object:nil];
        [self performSelector:@selector(finishQuietResize) withObject:nil afterDelay:0 inModes:@[NSDefaultRunLoopMode]];
    }
}

- (void)splitViewWillResizeSubviews:(NSNotification *)notification
{
    self.dragParts = nil;
    NSSplitView *splitView = self.splitView;
    if (splitView == nil)
        return;
    // Anything else that resizes the parts while a part is closing or opening, as unsplitting or
    // splitting again, ends it there: it does not go on with parts that are no longer the same.
    if (self.settling && !self.placingPart)
        [self stopSettling];
    BOOL drag = [TSPreviewSplitDivider isDividerDrag:notification];
    if (drag && !self.dragging && splitView.subviews.count == 2) {
        // A drag starts: how long the parts were, and a look at them once it is over. A part still
        // closing or opening after the last drag stays where it is.
        [self stopSettling];
        self.dragging = YES;
        [self noteTextTops];
        self.lengthsAtDragStart = @[@(TSSplitPartLength(splitView, splitView.subviews.firstObject)),
                                    @(TSSplitPartLength(splitView, splitView.subviews.lastObject))];
        if (self.dragStarted)
            self.dragStarted();
        [self performSelector:@selector(dragEnded) withObject:nil afterDelay:0 inModes:@[NSDefaultRunLoopMode]];
    }
    if (!drag && !self.settling) {
        // The program moves the divider and puts the parts in place itself. A live resize of the
        // window is finished when it ends.
        if (!splitView.window.inLiveResize)
            [self finishQuietResize];
        return;
    }
    // Only a split into a top and a bottom part.
    NSArray<PDFView *> *parts = [self parts];
    if (splitView.isVertical || parts.count < 2)
        return;
    [self prepareParts:parts quietly:YES];
    self.dragParts = parts;
}

- (void)splitViewDidResizeSubviews:(NSNotification *)notification
{
    NSArray<PDFView *> *parts = self.dragParts;
    self.dragParts = nil;
    [self followParts:parts];
    if (self.dragging || self.settling)
        [self keepTextTops];
}

// The split view changed its size, as when the window is resized. NSSplitView sizes
// the parts before it posts its notifications in this case, so the top of each part
// is taken here, before the parts are resized.
- (void)splitView:(NSSplitView *)splitView resizeSubviewsWithOldSize:(NSSize)oldSize
{
    NSArray<PDFView *> *parts = [self parts];
    BOOL keep = splitView == self.splitView && !splitView.isVertical && parts.count >= 2 &&
        NSHeight(splitView.bounds) != oldSize.height;
    // A change of width can change the scale, which PDFKit has to see at once.
    BOOL quietly = NSWidth(splitView.bounds) == oldSize.width;
    if (!keep || !quietly)
        [self finishQuietResize];
    if (keep)
        [self prepareParts:parts quietly:quietly];
    TSSplitViewSizeParts(splitView, oldSize);
    if (keep)
        [self followParts:parts];
}

#pragma mark The minimum length and folding a part

// Dragged on beyond the minimum length of a part, the divider goes on more slowly than the pointer
// at first and faster towards the edge, where the part is gone: the edge of the window, or of the
// toolbar's band.
- (CGFloat)splitView:(NSSplitView *)splitView constrainSplitPosition:(CGFloat)proposedPosition ofSubviewAt:(NSInteger)dividerIndex
{
    // Every event of the drag, also the release, places the divider the same way: otherwise it jumps
    // between where the pointer is and where it should be.
    NSEvent *event = NSApp.currentEvent;
    BOOL release = event.type == NSEventTypeLeftMouseUp && self.dragging;
    if (self.partFolded == nil || splitView != self.splitView || splitView.subviews.count != 2 || dividerIndex != 0 ||
        TSPressedSplitView != splitView || !([TSPreviewSplitDivider isDragEvent:event] || release))
        return proposedPosition;
    CGFloat start = TSSplitStart(splitView), shared = TSSplitSharedLength(splitView);
    CGFloat minimum = [TSPreviewSplitDivider minimumLengthInSplitView:splitView];
    CGFloat first = proposedPosition - start, second = shared - first;
    if (first < minimum) {
        // A part that is gone still keeps the band under the toolbar until it folds: the other part
        // does not run under the toolbar and back as the pointer moves at the edge.
        return start + TSSplitStretchedLength(first, minimum);
    }
    if (second < minimum)
        return start + shared - TSSplitStretchedLength(second, minimum);
    return proposedPosition;
}

// A double click on the divider does nothing, as before.
- (BOOL)splitView:(NSSplitView *)splitView shouldCollapseSubview:(NSView *)subview forDoubleClickOnDividerAtIndex:(NSInteger)dividerIndex
{
    return NO;
}

// The drag is over. A part let go shorter than its minimum length closes and folds into the other
// when it is shorter than half of it, and opens to it otherwise.
- (void)dragEnded
{
    self.dragging = NO;
    // The press is over. A trackpad that senses pressure sends a last pressure event after the button is
    // let go: the part closing or opening, or the parts split again, are not a drag of the divider.
    if (TSPressedSplitView == self.splitView)
        TSPressedSplitView = nil;
    // AppKit has moved the text of the parts that show the source at the end of the drag.
    [self keepTextTops];
    NSSplitView *splitView = self.splitView;
    if (self.partFolded == nil || splitView == nil || splitView.subviews.count != 2 || self.lengthsAtDragStart == nil) {
        [self endDrag];
        return;
    }
    CGFloat minimum = [TSPreviewSplitDivider minimumLengthInSplitView:splitView];
    NSView *first = splitView.subviews.firstObject;
    CGFloat firstLength = TSSplitPartLength(splitView, first), secondLength = TSSplitPartLength(splitView, splitView.subviews.lastObject);
    BOOL isFirst = firstLength < minimum && firstLength <= secondLength;
    CGFloat length = isFirst ? firstLength : secondLength;
    if (length >= minimum) {
        [self endDrag];
        return;
    }
    CGFloat target = length < minimum / 2 ? 0 : minimum;
    if (fabs(length - target) < 1) {
        [self settleAt:isFirst target:target];
        return;
    }
    // The part closes or opens in a moment, easing out.
    self.settling = YES;
    NSDate *start = [NSDate date];
    NSTimeInterval duration = 0.15;
    __weak TSPreviewSplitDivider *weakSelf = self;
    self.settleTimer = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer) {
        TSPreviewSplitDivider *divider = weakSelf;
        if (divider == nil) {
            [timer invalidate];
            return;
        }
        double t = MIN(1, -start.timeIntervalSinceNow / duration);
        double eased = 1 - (1 - t) * (1 - t);
        [divider placePart:isFirst length:length + (target - length) * eased];
        if (t >= 1)
            [divider settleAt:isFirst target:target];
    }];
    [NSRunLoop.currentRunLoop addTimer:self.settleTimer forMode:NSRunLoopCommonModes];
}

// Puts the divider where the first part, or the second, has a length along the split.
- (void)placePart:(BOOL)isFirst length:(CGFloat)length
{
    NSSplitView *splitView = self.splitView;
    CGFloat start = TSSplitStart(splitView), shared = TSSplitSharedLength(splitView);
    length = round(MAX(0, length));
    CGFloat position;
    if (isFirst)
        position = start + length;
    else
        position = start + shared - length;
    self.placingPart = YES;
    [splitView setPosition:position ofDividerAtIndex:0];
    self.placingPart = NO;
}

// The part has closed, and folds into the other, or has opened to its minimum length.
- (void)settleAt:(BOOL)isFirst target:(CGFloat)target
{
    [self.settleTimer invalidate];
    self.settleTimer = nil;
    NSSplitView *splitView = self.splitView;
    if (splitView.subviews.count == 2) {
        self.settling = YES;
        [self placePart:isFirst length:target];
    }
    self.settling = NO;
    NSArray<NSNumber *> *before = self.lengthsAtDragStart;
    void (^folded)(NSView *, NSArray<NSNumber *> *) = self.partFolded;
    [self keepTextTops];
    [self finishQuietResize];
    [self endDrag];
    if (target == 0 && folded != nil && before != nil && splitView.subviews.count == 2)
        folded(isFirst ? splitView.subviews.firstObject : splitView.subviews.lastObject, before);
}

// A part still closing or opening when the next drag starts, or when the parts change otherwise,
// stays where it is.
- (void)stopSettling
{
    if (self.settleTimer == nil)
        return;
    [self.settleTimer invalidate];
    self.settleTimer = nil;
    self.settling = NO;
    self.lengthsAtDragStart = nil;
    [self forgetTextTops];
}

- (void)endDrag
{
    self.lengthsAtDragStart = nil;
    [self forgetTextTops];
}

- (void)finishQuietResize
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(finishQuietResize) object:nil];
    for (PDFView *view in self.anchors.keyEnumerator.allObjects) {
        TSPreviewSplitAnchor *anchor = [self.anchors objectForKey:view];
        if (!anchor.quiet)
            continue;
        anchor.quiet = NO;
        // Turning the notifications on again posts the size change to PDFKit, which
        // scrolls the part to the top of its current page; the text is put back after it.
        view.postsFrameChangedNotifications = YES;
        if (view.superview != self.splitView || view.document == nil)
            continue;
        [view layoutDocumentView];
        [self restore:anchor inView:view];
    }
}

@end

// The size of the grip of the mark.
static const CGFloat TSSplitDividerMarkGripLength = 44;
static const CGFloat TSSplitDividerMarkGripWidth = 5;
// The radius of the rounded corners of the parts at the ends of the divider.
static const CGFloat TSSplitDividerMarkCorner = 10;

@interface TSSplitDividerMark ()
@property (weak) NSSplitView *splitView;
// The parts watched for a change of frame or of being hidden: NSSplitView tells nothing when it lays
// out its parts again for a turn of the split or for a part hidden or shown.
@property (strong) NSArray<NSView *> *watchedParts;
// The split view watched for a move to another view: when the sides of the single window are switched,
// the split view of the Preview moves to another view at the same size, and no part changes its frame.
@property (strong, nullable) NSSplitView *watchedSplitView;
// Whether the mark watches the content layout rectangle of its window: when the toolbar is shown or
// hidden, the band under it changes with no change of any frame (#93).
@property BOOL watchesWindow;
// Whether the mark has been taken away with its divider (takeAway).
@property BOOL takenAway;
@end

static void *TSSplitDividerMarkHiddenContext = &TSSplitDividerMarkHiddenContext;
static void *TSSplitDividerMarkSuperviewContext = &TSSplitDividerMarkSuperviewContext;
static void *TSSplitDividerMarkLayoutContext = &TSSplitDividerMarkLayoutContext;


// The colors a part shows: those of the first view in it that tells them, or else the background of
// its first text view. Hidden views are passed over.
static NSArray<NSColor *> *TSPartColors(NSView *part)
{
    NSMutableArray<NSView *> *queue = [NSMutableArray arrayWithObject:part];
    while (queue.count) {
        NSView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (view.isHidden)
            continue;
        if ([view conformsToProtocol:@protocol(TSSplitDividerColors)]) {
            id<TSSplitDividerColors> colored = (id<TSSplitDividerColors>)view; // Swift: view as? TSSplitDividerColors
            return [colored splitDividerBackgroundColors];
        }
        if ([view isKindOfClass:[NSTextView class]]) {
            NSTextView *textView = (NSTextView *)view; // Swift: view as? NSTextView
            if (textView.drawsBackground && textView.backgroundColor)
                return @[textView.backgroundColor];
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return @[];
}

// The parts of a window's split whose colors set the band of every divider in it, so that all of them are
// of one gray (#114): those of the outermost split view around the split, as the source and the Preview
// of the single window, or else the split's own. A side folded away is hidden, and TSPartColors passes it over.
static NSArray<NSView *> *TSBandPartsOfSplitView(NSSplitView *splitView)
{
    NSSplitView *outer = splitView;
    for (NSView *view = splitView.superview; view != nil; view = view.superview)
        if ([view isKindOfClass:[NSSplitView class]])
            outer = (NSSplitView *)view; // Swift: view as? NSSplitView
    return outer.subviews;
}

// The relative luminance of a color, as in WCAG.
static double TSLuminance(NSColor *color)
{
    NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!c)
        return 1;
    double v[3] = { c.redComponent, c.greenComponent, c.blueComponent }, l[3];
    for (int i = 0; i < 3; i++)
        l[i] = v[i] <= 0.04045 ? v[i] / 12.92 : pow((v[i] + 0.055) / 1.055, 2.4);
    return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2];
}

static NSColor *TSGrayOfLuminance(double l)
{
    l = MAX(0, MIN(1, l));
    double v = l <= 0.0031308 ? 12.92 * l : 1.055 * pow(l, 1 / 2.4) - 0.055;
    return [NSColor colorWithSRGBRed:v green:v blue:v alpha:1];
}

// How far the band is from every color the parts show, and the grip from the band, as contrast ratios.
static const double TSSplitBandContrast = 1.5;
static const double TSSplitGripContrast = 3;

@implementation TSSplitDividerMark

// Darker than every color, as the dark band between the windows of Split View; where no gray is dark
// enough, lighter than all; else as far as can be from the nearest color: black, white, or between the
// two colors farthest apart.
+ (NSColor *)bandColorBesideColors:(NSArray<NSColor *> *)colors
{
    NSMutableArray<NSNumber *> *levels = [NSMutableArray array];
    for (NSColor *color in colors)
        [levels addObject:@(TSLuminance(color) + 0.05)];
    if (levels.count == 0)
        [levels addObject:@(TSLuminance(NSColor.windowBackgroundColor) + 0.05)];
    [levels sortUsingSelector:@selector(compare:)];
    double t = TSSplitBandContrast, low = levels.firstObject.doubleValue, high = levels.lastObject.doubleValue;
    if (low / t >= 0.05)
        return TSGrayOfLuminance(low / t - 0.05);
    if (high * t <= 1.05)
        return TSGrayOfLuminance(high * t - 0.05);
    // Else the gray farthest from the nearest color.
    double best = 0, between = 0;
    for (NSUInteger i = 0; i + 1 < levels.count; i++) {
        double a = levels[i].doubleValue, b = levels[i + 1].doubleValue;
        if (b / a > best) {
            best = b / a;
            between = sqrt(a * b);
        }
    }
    double darkest = low, lightest = 1.05 / high;
    if (darkest / 0.05 >= MAX(lightest, sqrt(best)))
        return TSGrayOfLuminance(0);
    if (lightest >= sqrt(best))
        return TSGrayOfLuminance(1);
    return TSGrayOfLuminance(between - 0.05);
}

// In a dark window whose parts are all light, the color of the window, so that the band goes on from the
// toolbar above it instead of standing out below it as a light strip (#124); else as above.
+ (NSColor *)bandColorBesideColors:(NSArray<NSColor *> *)colors inAppearance:(NSAppearance *)appearance
{
    NSColor *band = [self bandColorBesideColors:colors];
    if (colors.count == 0)
        return band;
    __block NSColor *window = nil;
    [appearance performAsCurrentDrawingAppearance:^{
        window = [NSColor.windowBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    if (window == nil)
        return band;
    // No color is that much lighter than a light window, whose band thus stays gray.
    double farEnough = (TSLuminance(window) + 0.05) * TSSplitBandContrast;
    for (NSColor *color in colors)
        if (TSLuminance(color) + 0.05 < farEnough)
            return band;
    return window;
}

// Lighter than the band where a gray far enough exists, as the light grip on the dark band of Split View
// (#114); else darker.
+ (NSColor *)gripColorOnBand:(NSColor *)band
{
    double l = TSLuminance(band) + 0.05;
    return TSGrayOfLuminance(l * TSSplitGripContrast <= 1.05 ? l * TSSplitGripContrast - 0.05 : l / TSSplitGripContrast - 0.05);
}

- (instancetype)initWithSplitView:(NSSplitView *)splitView
{
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _splitView = splitView;
        self.hidden = YES;
        // A resize of the window also moves the divider while the Preview's parts post no frame
        // changes (a quiet resize).
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(partDidChange:)
                                                   name:NSSplitViewDidResizeSubviewsNotification object:splitView];
        _watchedSplitView = splitView;
        [splitView addObserver:self forKeyPath:@"superview" options:0 context:TSSplitDividerMarkSuperviewContext];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(colorsDidChange:)
                                                   name:TSSplitDividerColorsDidChangeNotification object:nil];
        [self place];
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (NSView *part in _watchedParts)
        [part removeObserver:self forKeyPath:@"hidden" context:TSSplitDividerMarkHiddenContext];
    [_watchedSplitView removeObserver:self forKeyPath:@"superview" context:TSSplitDividerMarkSuperviewContext];
}

- (void)takeAway
{
    self.takenAway = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    for (NSView *part in self.watchedParts)
        [part removeObserver:self forKeyPath:@"hidden" context:TSSplitDividerMarkHiddenContext];
    self.watchedParts = @[];
    [self.watchedSplitView removeObserver:self forKeyPath:@"superview" context:TSSplitDividerMarkSuperviewContext];
    self.watchedSplitView = nil;
    [self removeFromSuperview];
}

- (void)watchParts:(NSArray<NSView *> *)parts
{
    if ([parts isEqualToArray:self.watchedParts ?: @[]])
        return;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSView *part in self.watchedParts) {
        [center removeObserver:self name:NSViewFrameDidChangeNotification object:part];
        [part removeObserver:self forKeyPath:@"hidden" context:TSSplitDividerMarkHiddenContext];
    }
    self.watchedParts = [parts copy];
    for (NSView *part in parts) {
        [center addObserver:self selector:@selector(partDidChange:) name:NSViewFrameDidChangeNotification object:part];
        [part addObserver:self forKeyPath:@"hidden" options:0 context:TSSplitDividerMarkHiddenContext];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context == TSSplitDividerMarkHiddenContext || context == TSSplitDividerMarkSuperviewContext)
        [self place];
    else if (context == TSSplitDividerMarkLayoutContext) {
        // The window tells of the new content layout rectangle before its views take the new safe area:
        // the mark is placed again once the window has been laid out.
        [self place];
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(placeAfterWindowLayout) object:nil];
        [self performSelector:@selector(placeAfterWindowLayout) withObject:nil afterDelay:0 inModes:@[NSRunLoopCommonModes]];
    } else
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

// The window is watched while the mark is in it. A window that goes away takes its views out first,
// while it still is their window.
- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow
{
    if (self.watchesWindow && self.window) {
        [self.window removeObserver:self forKeyPath:@"contentLayoutRect" context:TSSplitDividerMarkLayoutContext];
        self.watchesWindow = NO;
    }
    [super viewWillMoveToWindow:newWindow];
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    NSWindow *window = self.window;
    if (window && !self.watchesWindow) {
        [window addObserver:self forKeyPath:@"contentLayoutRect" options:0 context:TSSplitDividerMarkLayoutContext];
        self.watchesWindow = YES;
    }
}

- (void)placeAfterWindowLayout
{
    // A mark taken away with its divider is not put back.
    if (self.superview == nil)
        return;
    [self.window layoutIfNeeded];
    [self place];
}

- (void)partDidChange:(NSNotification *)notification
{
    [self place];
}

- (BOOL)isFlipped
{
    return YES;
}

- (NSView *)hitTest:(NSPoint)point
{
    return nil;
}

- (BOOL)isAccessibilityElement
{
    return NO;
}

- (void)colorsDidChange:(NSNotification *)notification
{
    self.needsDisplay = YES;
}

+ (NSArray<NSColor *> *)bandColorsBesideSplitView:(NSSplitView *)splitView
{
    NSMutableArray<NSColor *> *colors = [NSMutableArray array];
    for (NSView *part in TSBandPartsOfSplitView(splitView))
        for (NSColor *color in TSPartColors(part)) {
            NSColor *resolved = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (resolved)
                [colors addObject:resolved];
        }
    return colors;
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (void)place
{
    if (self.takenAway)
        return;
    NSSplitView *splitView = self.splitView;
    NSView *superview = splitView.superview;
    NSArray<NSView *> *parts = splitView.subviews;
    [self watchParts:parts];
    BOOL show = superview != nil && !splitView.isHidden && parts.count == 2;
    for (NSView *part in parts)
        if (part.isHidden || [splitView isSubviewCollapsed:part])
            show = NO;
    if (!show) {
        self.hidden = YES;
        return;
    }
    if (self.superview != superview)
        [superview addSubview:self positioned:NSWindowAbove relativeTo:splitView];
    NSRect first = parts.firstObject.frame, second = parts.lastObject.frame, band;
    if (splitView.isVertical)
        band = NSMakeRect(NSMaxX(first), NSMinY(splitView.bounds), NSMinX(second) - NSMaxX(first), NSHeight(splitView.bounds));
    else if (splitView.isFlipped)
        band = NSMakeRect(NSMinX(splitView.bounds), NSMaxY(first), NSWidth(splitView.bounds), NSMinY(second) - NSMaxY(first));
    else
        band = NSMakeRect(NSMinX(splitView.bounds), NSMaxY(second), NSWidth(splitView.bounds), NSMinY(first) - NSMaxY(second));
    if (NSWidth(band) <= 0 || NSHeight(band) <= 0) {
        self.hidden = YES;
        return;
    }
    // Parts side by side in a window whose content runs under the toolbar: the band starts below the
    // toolbar, so that its rounded corners do not show through the title bar and the toolbar (#93).
    CGFloat top = 0;
    if (splitView.isVertical && (splitView.window.styleMask & NSWindowStyleMaskFullSizeContentView))
        top = MIN(MAX(0, splitView.safeAreaInsets.top), NSHeight(band));
    if (top > 0) {
        if (splitView.isFlipped)
            band.origin.y += top;
        band.size.height -= top;
        if (NSHeight(band) <= 0) {
            self.hidden = YES;
            return;
        }
    }
    // The mark reaches into the parts by the radius of their corners, for the rounded corners at the ends.
    band = splitView.isVertical ? NSInsetRect(band, -TSSplitDividerMarkCorner, 0) : NSInsetRect(band, 0, -TSSplitDividerMarkCorner);
    NSRect frame = [superview convertRect:band fromView:splitView];
    if (!NSEqualRects(frame, self.frame))
        self.frame = frame;
    self.hidden = NO;
    self.needsDisplay = YES;
}

// A rectangle of the mark given along and across the divider.
static NSRect TSSplitDividerMarkRect(BOOL vertical, CGFloat a, CGFloat c, CGFloat la, CGFloat lc)
{
    return vertical ? NSMakeRect(c, a, lc, la) : NSMakeRect(a, c, la, lc);
}

// The corners of the parts that the mark rounds off at each end of the divider, in its own coordinates:
// the square at the corner, which the mark paints but for the circle around `center`.
- (void)enumerateCornerSquares:(void (NS_NOESCAPE ^)(NSRect square, NSPoint center, CGFloat radius))block
{
    BOOL vertical = self.splitView.isVertical;
    NSRect bounds = self.bounds;
    CGFloat r = TSSplitDividerMarkCorner;
    CGFloat along = vertical ? NSHeight(bounds) : NSWidth(bounds);
    CGFloat across = vertical ? NSWidth(bounds) : NSHeight(bounds);
    CGFloat thickness = across - 2 * r;
    if (thickness <= 0)
        return;
    CGFloat radius = MIN(r, along / 2);
    for (int end = 0; end < 2; end++)
        for (int side = 0; side < 2; side++) {
            NSRect square = TSSplitDividerMarkRect(vertical, end ? along - radius : 0, side ? r + thickness : r - radius, radius, radius);
            CGFloat ca = end ? along - radius : radius, cc = side ? r + thickness + radius : r - radius;
            block(square, vertical ? NSMakePoint(cc, ca) : NSMakePoint(ca, cc), radius);
        }
}

- (void)enumerateRoundedCornersInWindow:(void (NS_NOESCAPE ^)(NSPoint corner, NSPoint center))block
{
    if (self.isHiddenOrHasHiddenAncestor || self.window == nil)
        return;
    [self enumerateCornerSquares:^(NSRect square, NSPoint center, CGFloat radius) {
        // The corner of the part is the corner of the square away from the circle.
        NSPoint corner = NSMakePoint(center.x < NSMidX(square) ? NSMaxX(square) : NSMinX(square),
                                     center.y < NSMidY(square) ? NSMaxY(square) : NSMinY(square));
        block([self convertPoint:corner toView:nil], [self convertPoint:center toView:nil]);
    }];
}

- (void)drawRect:(NSRect)dirtyRect
{
    BOOL vertical = self.splitView.isVertical;
    NSRect bounds = self.bounds;
    CGFloat r = TSSplitDividerMarkCorner;
    CGFloat along = vertical ? NSHeight(bounds) : NSWidth(bounds);
    CGFloat across = vertical ? NSWidth(bounds) : NSHeight(bounds);
    CGFloat thickness = across - 2 * r;
    if (thickness <= 0)
        return;
    // The band, apart from every color the parts of the window's split show: one gray for every divider in it.
    __block NSArray<NSColor *> *colors = @[];
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        colors = [TSSplitDividerMark bandColorsBesideSplitView:self.splitView];
    }];
    NSColor *bandColor = [TSSplitDividerMark bandColorBesideColors:colors inAppearance:self.effectiveAppearance];
    // The mark is a sibling of the split view: while a part is folded away and thinner than the
    // corners, nothing is drawn outside the split view, such as on the status bar below the source.
    NSRectClip([self convertRect:self.splitView.bounds fromView:self.splitView]);
    [bandColor setFill];
    NSRectFill(TSSplitDividerMarkRect(vertical, 0, r, along, thickness));
    // At each end of the divider, the corners of the parts beside it are rounded off in the band's color.
    [self enumerateCornerSquares:^(NSRect square, NSPoint center, CGFloat radius) {
        NSBezierPath *path = [NSBezierPath bezierPathWithRect:square];
        [path appendBezierPathWithOvalInRect:NSMakeRect(center.x - radius, center.y - radius, 2 * radius, 2 * radius)];
        path.windingRule = NSWindingRuleEvenOdd;
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(square);
        [path fill];
        [NSGraphicsContext restoreGraphicsState];
    }];
    NSRect grip = vertical ?
        NSMakeRect(NSMidX(bounds) - TSSplitDividerMarkGripWidth / 2, NSMidY(bounds) - TSSplitDividerMarkGripLength / 2, TSSplitDividerMarkGripWidth, TSSplitDividerMarkGripLength) :
        NSMakeRect(NSMidX(bounds) - TSSplitDividerMarkGripLength / 2, NSMidY(bounds) - TSSplitDividerMarkGripWidth / 2, TSSplitDividerMarkGripLength, TSSplitDividerMarkGripWidth);
    if (thickness >= TSSplitDividerMarkGripWidth + 2) {
        [[TSSplitDividerMark gripColorOnBand:bandColor] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:grip xRadius:TSSplitDividerMarkGripWidth / 2 yRadius:TSSplitDividerMarkGripWidth / 2] fill];
    }
}

@end
