// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * MyPDFKitView-AnnotationList.m
 *
 * The list of the annotations in the drawer (Issue #123), and the place of an annotation chosen
 * there: the active part of the Preview goes to it and frames it for a moment. The PDF and its
 * selection stay as they are; another annotation selected for editing no longer is.
 */

#import "MyPDFKitView.h"
#import "TSDrawerAtScreenEdge.h"
#import "TSDocument.h"
#import "TSAnnotationListViewController.h"
#import "TSPreviewDrawerPanes.h"
#import "TSFullSplitWindow.h"

NS_ASSUME_NONNULL_BEGIN

/// A frame around the annotation that fades away by itself.
@interface TSAnnotationFlashView : NSView
@end

@implementation TSAnnotationFlashView

- (nullable NSView *)hitTest:(NSPoint)point
{
    return nil;
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1.5, 1.5) xRadius:4 yRadius:4];
    frame.lineWidth = 3;
    [NSColor.controlAccentColor setStroke];
    [frame stroke];
}

@end

@implementation MyPDFKitView (AnnotationList)

- (void)setupAnnotationList
{
    // Both parts of a split Preview know the drawer; the first one, with the search field in it, runs it.
    NSView *content = _drawer.contentView;
    if (content == nil || _searchField == nil || self.drawerPanes != nil)
        return;
    TSAnnotationListViewController *list = [[TSAnnotationListViewController alloc] initWithPDFView:self];
    __weak MyPDFKitView *weakSelf = self;
    list.showAnnotation = ^(PDFAnnotation *annotation) {
        [weakSelf showAnnotationFromList:annotation];
    };
    // Its order and place are kept for the next launch, as the pane shown and the width of the drawer (#122).
    list.stateChanged = ^{
        [weakSelf previewStateChanged];
    };
    TSPreviewDrawerPanes *panes = [[TSPreviewDrawerPanes alloc] initWithContentView:content list:list];
    panes.open = _drawer.state == NSDrawerOpenState || _drawer.state == NSDrawerOpeningState;
    panes.shownPaneChanged = ^{
        [weakSelf previewStateChanged];
    };
    panes.notedWidth = NSWidth(content.frame);
    self.drawerPanes = panes;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    content.postsFrameChangedNotifications = YES;
    [center addObserver:self selector:@selector(annotationListDrawerDidResize:) name:NSViewFrameDidChangeNotification object:content];
    [center addObserver:self selector:@selector(annotationListDrawerWillOpen:) name:NSDrawerWillOpenNotification object:_drawer];
    [center addObserver:self selector:@selector(annotationListDrawerDidClose:) name:NSDrawerDidCloseNotification object:_drawer];
}

- (void)annotationListDrawerWillOpen:(NSNotification *)notification
{
    self.drawerPanes.open = YES;
}

// The height follows the window and is not kept.
- (void)annotationListDrawerDidResize:(NSNotification *)notification
{
    CGFloat width = NSWidth(_drawer.contentView.frame);
    if (width == self.drawerPanes.notedWidth)
        return;
    self.drawerPanes.notedWidth = width;
    [self previewStateChanged];
}

- (void)annotationListDrawerDidClose:(NSNotification *)notification
{
    self.drawerPanes.open = NO;
}

// The drawer belongs to the first part; the part in use goes to the annotation.
- (void)showAnnotationFromList:(PDFAnnotation *)annotation
{
    PDFView *active = [self.myDocument annotationTargetView];
    MyPDFKitView *target = [active isKindOfClass:MyPDFKitView.class] ? (MyPDFKitView *)active : self;
    [target goToListedAnnotation:annotation clearOfWindow:nil];
}

- (NSRect)showEditedAnnotation:(PDFAnnotation *)annotation clearOfWindow:(NSWindow *)window
{
    [self goToListedAnnotation:annotation clearOfWindow:window];
    PDFPage *page = annotation.page;
    if (page == nil || page.document != self.document || self.window == nil)
        return NSZeroRect;
    NSRect seen = NSIntersectionRect([self partInView], [self convertRect:annotation.bounds fromPage:page]);
    return NSIsEmptyRect(seen) ? NSZeroRect : [self.window convertRectToScreen:[self convertRect:seen toView:nil]];
}

- (void)goToListedAnnotation:(PDFAnnotation *)annotation clearOfWindow:(nullable NSWindow *)window
{
    PDFPage *page = annotation.page;
    if (page == nil || page.document != self.document)
        return;
    // The single window opens a Preview folded away (TSFullSplitWindow).
    if ([self.window isKindOfClass:TSFullSplitWindow.class])
        [(TSFullSplitWindow *)self.window revealSideOfView:self];
    // The tools and the Colors panel would go on changing an annotation that is no longer in view.
    if (_activeAnnotation != nil && _activeAnnotation != annotation)
        [self deSelectAll];
    if (![self showsWholeArea:annotation.bounds onPage:page]) {
        [self keepPinnedLinkPreviewThroughMove];
        // PDFKit learns the page, so that the toolbar shows its number and Back returns from here.
        [self goToPage:page];
        // Some of the page above it stays in view, as far as there is room.
        CGFloat spare = NSHeight([self partInView]) - NSHeight([self convertRect:annotation.bounds fromPage:page]);
        CGFloat room = fmax(0, fmin(60, spare / 2));
        [self showSyncResult:[self area:annotation.bounds onPage:page withRoomAbove:room] onPage:page];
    }
    [self scrollArea:annotation.bounds onPage:page clearOfWindow:window];
    [self flashArea:annotation.bounds onPage:page];
    TSDrawerGiveKeysTo(self);
}

static const CGFloat TSRoomBesideWindow = 12;

// Scrolls the area out from behind a window over the Preview: below it, or above it where there is no
// room or the PDF ends. The area stays where it was when neither will do.
- (void)scrollArea:(NSRect)area onPage:(PDFPage *)page clearOfWindow:(nullable NSWindow *)window
{
    if (window == nil || self.window == nil)
        return;
    NSRect part = [self partInView];
    NSRect covered = NSIntersectionRect(part, [self convertRect:[self.window convertRectFromScreen:window.frame] fromView:nil]);
    NSRect shown = [self convertRect:area fromPage:page];
    if (NSIsEmptyRect(covered) || !NSIntersectsRect(covered, shown))
        return;
    CGFloat height = NSHeight(shown);
    CGFloat below = self.isFlipped ? NSMaxY(covered) + TSRoomBesideWindow : NSMinY(covered) - TSRoomBesideWindow - height;
    CGFloat above = self.isFlipped ? NSMinY(covered) - TSRoomBesideWindow - height : NSMaxY(covered) + TSRoomBesideWindow;
    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    NSPoint place = clip.bounds.origin;
    for (NSNumber *y in @[@(below), @(above)]) {
        if (y.doubleValue < NSMinY(part) || y.doubleValue + height > NSMaxY(part))
            continue;
        [self keepPinnedLinkPreviewThroughMove];
        NSPoint from = [clip convertPoint:shown.origin fromView:self];
        NSPoint to = [clip convertPoint:NSMakePoint(NSMinX(shown), y.doubleValue) fromView:self];
        NSRect bounds = clip.bounds;
        bounds.origin.y = place.y + from.y - to.y;
        [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
        [scroll reflectScrolledClipView:clip];
        NSRect now = [self convertRect:area fromPage:page];
        if (NSMinY(now) >= NSMinY(part) && NSMaxY(now) <= NSMaxY(part) && !NSIntersectsRect(covered, now))
            return;
        [clip scrollToPoint:place];
        [scroll reflectScrolledClipView:clip];
    }
}

// The area grown upward on the screen by so many points, also on a turned page.
- (NSRect)area:(NSRect)area onPage:(PDFPage *)page withRoomAbove:(CGFloat)room
{
    NSRect shown = [self convertRect:area fromPage:page];
    shown.size.height += room;
    return [self convertRect:shown toPage:page];
}

// The part of the view that no toolbar covers.
- (NSRect)partInView
{
    return NSIntersectionRect(self.bounds, self.safeAreaRect);
}

- (BOOL)showsWholeArea:(NSRect)area onPage:(PDFPage *)page
{
    // Without continuous scrolling, the other pages have places too, but are not shown.
    if (![self.visiblePages containsObject:page])
        return NO;
    return NSContainsRect([self partInView], [self convertRect:area fromPage:page]);
}

- (void)flashArea:(NSRect)area onPage:(PDFPage *)page
{
    NSView *pages = self.documentView;
    if (pages == nil)
        return;
    for (NSView *view in [pages.subviews copy])
        if ([view isKindOfClass:TSAnnotationFlashView.class])
            [view removeFromSuperview];
    [self layoutSubtreeIfNeeded];
    NSRect shown = NSInsetRect([self convertRect:area fromPage:page], -5, -5);
    TSAnnotationFlashView *flash = [[TSAnnotationFlashView alloc] initWithFrame:[pages convertRect:shown fromView:self]];
    // The pages can be drawn enlarged by their scroll view: the frame keeps its width on the screen.
    flash.bounds = NSMakeRect(0, 0, NSWidth(shown), NSHeight(shown));
    flash.wantsLayer = YES;
    [pages addSubview:flash];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0.4;
            flash.animator.alphaValue = 0;
        } completionHandler:^{
            [flash removeFromSuperview];
        }];
    });
}

@end

NS_ASSUME_NONNULL_END
