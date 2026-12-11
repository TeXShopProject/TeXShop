// Stand-ins for the drawing of the page box outlines (TSPreviewPageBox.m), for probes that build
// OverView.m without the rest of the Preview. The outlines are tested by run-preview-page-box.py;
// here the magnifying glass draws none, and no PDF view shows outlines.
#import "TSPreviewPageBox.h"

BOOL TSPageBoxDarkGround(PDFView *view, NSColor *paper)
{
    (void)view; (void)paper;
    return NO;
}

void TSPageBoxStrokeOutlines(PDFView *view, PDFPage *page, NSView *target, NSUInteger mask, BOOL defined,
                             BOOL darkGround, CGAffineTransform magnify, NSRect lens)
{
    (void)view; (void)page; (void)target; (void)mask; (void)defined; (void)darkGround; (void)magnify; (void)lens;
}

void TSPageBoxLabelsNeedDisplay(NSView *view)
{
    (void)view;
}

// No outlines are shown: the view of a PDF view is never made.
@implementation TSPageBoxOutlineView
+ (void)showOutlines:(NSUInteger)mask defined:(BOOL)defined inView:(PDFView *)view { (void)mask; (void)defined; (void)view; }
+ (void)redrawInView:(PDFView *)view { (void)view; }
+ (nullable TSPageBoxOutlineView *)outlineViewOfView:(PDFView *)view { (void)view; return nil; }
- (void)takePlaceInDocumentView {}
+ (void)hideInView:(PDFView *)view during:(void (NS_NOESCAPE ^)(void))block { (void)view; block(); }
@end
