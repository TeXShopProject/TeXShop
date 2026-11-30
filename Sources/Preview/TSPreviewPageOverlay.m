// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSPreviewPageOverlay.m
 *
 * A view over each page of a dark preview, given to PDFKit as its page overlay
 * (TSPreviewAppearance.h). PDFKit shows a page it has just added on white paper, with a
 * small light picture of the page, until its tiles are drawn, and the pages of a dark
 * preview are inverted only as the tiles are drawn: the view covers a new page with the
 * inverted paper until then. PDFKit multiplies a selection over the page, which leaves it
 * dark on a dark page: the view screens the inverted selection color over the page, as a
 * selection on a light page looks once the page is inverted.
 */
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <CoreImage/CoreImage.h>
#import "TSPreviewAppearance.h"

@interface TSPreviewPageOverlay : NSView
@property (weak) PDFView *pdfView;
@property (weak) PDFPage *page;
// Covers the page with the inverted paper until PDFKit has drawn it.
@property (nonatomic) BOOL covers;
@property NSUInteger drawnCount;
@end

// The gutter around the pages of a preview whose look is not the window's (see
// TSPreviewPlaceGutter): a layer of one color in the clip view, under the document view. It
// reaches far beyond the document view and the visible area, so it needs no place of its own
// while the view scrolls; it follows the document view when that changes its size.
@interface TSPreviewGutter : NSView <TSPreviewGutter>
@property (nonatomic, strong) NSColor *color;
@property (weak) NSView *followed;
@end

@implementation TSPreviewGutter
- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        [self setAccessibilityElement:NO];
    }
    return self;
}
- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (BOOL)wantsUpdateLayer { return YES; }
- (BOOL)isOpaque { return YES; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (void)updateLayer
{
    self.layer.backgroundColor = self.color.CGColor;
    self.layer.zPosition = -1;
}
- (void)setColor:(NSColor *)color
{
    if ([_color isEqual:color])
        return;
    _color = color;
    self.layer.backgroundColor = color.CGColor;
    self.needsDisplay = YES;
}
- (void)follow
{
    NSClipView *clip = (NSClipView *)self.superview;
    if (![clip isKindOfClass:NSClipView.class])
        return;
    NSView *documentView = clip.documentView;
    if (documentView != self.followed) {
        [NSNotificationCenter.defaultCenter removeObserver:self name:NSViewFrameDidChangeNotification object:nil];
        self.followed = documentView;
        if (documentView) {
            documentView.postsFrameChangedNotifications = YES;
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(followedChanged:)
                                                       name:NSViewFrameDidChangeNotification object:documentView];
        }
    }
    NSRect around = NSUnionRect(documentView ? documentView.frame : NSZeroRect, clip.bounds);
    CGFloat margin = 100000;
    NSRect frame = NSInsetRect(around, -margin, -margin);
    if (!NSEqualRects(frame, self.frame))
        self.frame = frame;
}
- (void)followedChanged:(NSNotification *)note
{
    (void)note;
    [self follow];
}
- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    [self follow];
}
@end

@interface TSPreviewPageOverlayProvider : NSObject <TSPreviewPageOverlays>
@property (weak) PDFView *pdfView;
@property BOOL inverted;
@property (strong) NSMapTable<PDFPage *, TSPreviewPageOverlay *> *overlays;
@end

// How long a page stays covered after PDFKit last drew a part of it, so that the parts drawn
// together appear together; and how often a page that PDFKit has not drawn is looked at again.
static const NSTimeInterval TSPreviewUncoverDelay = 0.04;
static const NSTimeInterval TSPreviewCoverCheck = 0.5;

@implementation TSPreviewPageOverlay

- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;
    }
    return self;
}

- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (BOOL)acceptsFirstResponder { return NO; }

// The paper is drawn plainly; a selection is screened over the page.
- (void)setCovers:(BOOL)covers
{
    _covers = covers;
    self.layer.compositingFilter = covers ? nil : [CIFilter filterWithName:@"CIScreenBlendMode"];
    self.needsDisplay = YES;
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    self.layer.compositingFilter = self.covers ? nil : [CIFilter filterWithName:@"CIScreenBlendMode"];
}

// The selection color of a light page, as PDFKit shows it there.
- (NSColor *)selectionColor
{
    return NSColor.selectedTextBackgroundColor;
}

- (void)fillSelection:(PDFSelection *)selection color:(NSColor *)color
{
    PDFView *view = self.pdfView;
    PDFPage *page = self.page;
    if (!selection || !page || ![selection.pages containsObject:page])
        return;
    [TSPreviewInvertedColor(color) setFill];
    for (PDFSelection *line in selection.selectionsByLine) {
        if (![line.pages containsObject:page])
            continue;
        NSRect onPage = [line boundsForPage:page];
        if (NSIsEmptyRect(onPage))
            continue;
        NSRect rect = [self convertRect:[view convertRect:onPage fromPage:page] fromView:view];
        NSRectFill(NSIntersectionRect(rect, self.bounds));
    }
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    PDFView *view = self.pdfView;
    // Only the screen shows the overlay: a PDF made of the view, as for the magnifying glass,
    // has the pages light and is inverted as a whole afterwards.
    if (!view || !TSPreviewPagesInverted(view) || !NSGraphicsContext.currentContext.drawingToScreen)
        return;
    if (self.covers) {
        [TSPreviewInvertedColor(NSColor.whiteColor) setFill];
        NSRectFill(self.bounds);
        return;
    }
    for (PDFSelection *found in view.highlightedSelections)
        [self fillSelection:found color:found.color ?: NSColor.findHighlightColor];
    [self fillSelection:view.currentSelection color:[self selectionColor]];
}

@end

@implementation TSPreviewPageOverlayProvider

- (instancetype)initWithView:(PDFView *)view
{
    self = [super init];
    if (self) {
        _pdfView = view;
        _overlays = [NSMapTable weakToWeakObjectsMapTable];
    }
    return self;
}

- (NSView *)pdfView:(PDFView *)view overlayViewForPage:(PDFPage *)page
{
    TSPreviewPageOverlay *overlay = [[TSPreviewPageOverlay alloc] initWithFrame:NSZeroRect];
    overlay.pdfView = view;
    overlay.page = page;
    overlay.covers = TSPreviewPagesInverted(view);
    [self.overlays setObject:overlay forKey:page];
    if (overlay.covers)
        [self checkCover:overlay drawn:0 times:0];
    return overlay;
}

- (void)pdfView:(PDFView *)pdfView willEndDisplayingOverlayView:(NSView *)overlayView forPage:(PDFPage *)page
{
    (void)pdfView;
    if ([self.overlays objectForKey:page] == overlayView)
        [self.overlays removeObjectForKey:page];
}

// A page that PDFKit drew before its overlay came, or that it does not draw while it lies
// outside the visible area, is not kept covered: once it is in view and PDFKit has drawn
// nothing more of it for a while, it is uncovered.
- (void)checkCover:(TSPreviewPageOverlay *)overlay drawn:(NSUInteger)drawn times:(NSUInteger)times
{
    __weak TSPreviewPageOverlay *weakOverlay = overlay;
    __weak TSPreviewPageOverlayProvider *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TSPreviewCoverCheck * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSPreviewPageOverlay *view = weakOverlay;
        if (!view.covers)
            return;
        if ((view.drawnCount == drawn && !NSIsEmptyRect(view.visibleRect)) || times >= 20)
            view.covers = NO;
        else
            [weakSelf checkCover:view drawn:view.drawnCount times:times + 1];
    });
}

- (void)tsPageDrawn:(PDFPage *)page
{
    TSPreviewPageOverlay *overlay = [self.overlays objectForKey:page];
    if (!overlay.covers)
        return;
    NSUInteger drawn = ++overlay.drawnCount;
    __weak TSPreviewPageOverlay *weakOverlay = overlay;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TSPreviewUncoverDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSPreviewPageOverlay *view = weakOverlay;
        if (view.drawnCount == drawn)
            view.covers = NO;
    });
}

- (void)tsShowSelections
{
    for (TSPreviewPageOverlay *overlay in self.overlays.objectEnumerator)
        overlay.needsDisplay = YES;
}

- (void)tsSetInverted:(BOOL)inverted
{
    if (self.inverted == inverted)
        return;
    self.inverted = inverted;
    // Pages already shown keep their tiles until PDFKit draws them again; they are not covered.
    for (TSPreviewPageOverlay *overlay in self.overlays.objectEnumerator) {
        if (overlay.covers)
            overlay.covers = NO;
        overlay.needsDisplay = YES;
    }
}

@end
