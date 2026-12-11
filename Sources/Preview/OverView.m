//
//  OverView.m
//  TeXShop
//
//  Created by Richard Koch on 6/8/13.
//  Copyright (c) 2013 Richard Koch. All rights reserved.
//


#import "OverView.h"
#import "TSMagnifyingGlass.h"
#import "TSPreviewAppearance.h"
#import "TSPreviewPageBox.h"
#import "TSLinkPreviewView.h"

// In a dark preview the glass and the rubber band invert what they draw, as the pages are
// inverted, and carry no filters: a filter rendered the glass at the page's unmagnified size.
@interface OverView () <TSPreviewInvertsItself>
@end

@implementation OverView
// added by Terada (from this line)
- (BOOL)isFlipped
{
    return self.superview ? self.superview.isFlipped : NO;
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    if (self.superview) {
        self.frame = self.superview.bounds;
        self.bounds = self.superview.bounds;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    }
}
// added by Terada (until this line)

/*
- (void) dealloc
{
    if (MagnifiedImage) {
        [MagnifiedImage release];
        MagnifiedImage = nil;
    }
    [super dealloc];
}
*/

- (void) setSelectionRect: (NSRect) theRect
{
    theSelectionRect = theRect;
}

- (void) setMagnifiedRect: (NSRect) theRect
{
    magnifiedRect = theRect;
}

- (void) setDrawRubberBand: (BOOL)value
{
    drawRubberBand = value;
}

- (void) setDrawMagnifiedRect: (BOOL)value
{
    drawMagnifiedRect = value;
}

- (void) setDrawMagnifiedImage: (BOOL)value
{
    drawMagnifiedImage = value;
}


- (NSRect)lensRect
{
    return drawMagnifiedImage ? theSelectionRect : NSZeroRect;
}

- (void)drawRect:(NSRect) theRect
{
    // Everything is drawn in or along the selection rectangle.
    if (TSPreviewViewIsInverted(self))
        TSPreviewDrawInverted(NSIntersectionRect(theRect, NSInsetRect(theSelectionRect, -2, -2)), ^{ [self drawOverlayInRect: theRect]; });
    else
        [self drawOverlayInRect: theRect];
    [self drawMagnifiedOutlines];
}

// The outlines of the page boxes in the lens, drawn after a dark lens is inverted so that they keep
// their colors. A link popup in the lens lies over them, as on screen: its frame is left out.
- (void)drawMagnifiedOutlines
{
    PDFView *view = self.outlinedView;
    NSRect source = self.magnifiedViewRect, lens = theSelectionRect;
    if (!drawMagnifiedImage || !self.magnifiedPage || (!self.magnifiedOutlines && !self.magnifiedDefinedBoxes) || !view ||
        NSIsEmptyRect(source) || NSIsEmptyRect(lens)) return;
    CGContextRef cg = NSGraphicsContext.currentContext.CGContext;
    if (!cg) return;
    CGAffineTransform magnify = CGAffineTransformMakeTranslation(NSMinX(lens), NSMinY(lens));
    magnify = CGAffineTransformScale(magnify, NSWidth(lens) / NSWidth(source), NSHeight(lens) / NSHeight(source));
    magnify = CGAffineTransformTranslate(magnify, -NSMinX(source), -NSMinY(source));
    // Inside the frame of the lens, which is drawn on its edge.
    CGFloat pixel = fabs([self convertSize:NSMakeSize(1, 1) fromView:nil].width) / MAX(1.0, self.window.backingScaleFactor);
    CGRect inside = CGRectInset(NSRectToCGRect(lens), pixel, pixel);
    CGContextSaveGState(cg);
    CGContextClipToRect(cg, inside);
    CGContextBeginPath(cg);
    CGContextAddRect(cg, inside);
    CGFloat scale = NSWidth(lens) / NSWidth(source);
    for (NSView *sibling in self.superview.subviews) {
        if (![sibling isKindOfClass:TSLinkPreviewView.class] || sibling.isHiddenOrHasHiddenAncestor) continue;
        NSRect frame = [self convertRect:sibling.bounds fromView:sibling];
        if (!NSIntersectsRect(frame, source)) continue;
        // Its rounded shape as magnified, grown by a pixel for the pixels its rounded corners and edge
        // partly cover; the page beside the corners keeps its lines.
        CGRect covered = CGRectInset(CGRectApplyAffineTransform(NSRectToCGRect(frame), magnify), -pixel, -pixel);
        CGFloat radius = fmin([TSLinkPreviewView cornerRadius] * scale + pixel, fmin(CGRectGetWidth(covered), CGRectGetHeight(covered)) / 2);
        CGPathRef shape = CGPathCreateWithRoundedRect(covered, radius, radius, NULL);
        CGContextAddPath(cg, shape);
        CGPathRelease(shape);
    }
    CGContextEOClip(cg);
    BOOL dark = TSPageBoxDarkGround(view, self.magnifiedPaperColor);
    TSPageBoxStrokeOutlines(view, self.magnifiedPage, self, self.magnifiedOutlines, self.magnifiedDefinedBoxes,
                            dark, magnify, NSRectFromCGRect(inside));
    CGContextRestoreGState(cg);
}

- (void)drawOverlayInRect:(NSRect) theRect
{
    
    if (drawRubberBand) {
        NSBezierPath    *path;
        path = [NSBezierPath bezierPath];
        [path setLineWidth: 0.51];
        theSelectionRect.origin.y = theSelectionRect.origin.y;
        [path appendBezierPathWithRect: theSelectionRect];
    
      //  [self lockFocus];
        [[NSGraphicsContext currentContext] setShouldAntialias: NO];
        [[NSColor blackColor] set];
        [path stroke];
      //  [self unlockFocus];
    }
    else if (drawMagnifiedRect) {
        NSBezierPath    *path;
        path = [NSBezierPath bezierPath];
        [path setLineWidth: 0.01];
        theSelectionRect.origin.y = theSelectionRect.origin.y;
        [path appendBezierPathWithRect: theSelectionRect];
        
      //  [self lockFocus];
        [[NSGraphicsContext currentContext] setShouldAntialias: NO];
        [[NSColor redColor] set];
        [path fill];
        NSRectFill(theSelectionRect);
      //  [self unlockFocus];
    }
    else if (drawMagnifiedImage) {
      //  [self lockFocus];
        [[NSGraphicsContext currentContext] setShouldAntialias: NO];
        [(self.magnifiedPaperColor ?: [NSColor whiteColor]) set];
        NSRectFill(theSelectionRect);
        if (self.magnifiedPage) {
            TSMagnifyingGlassDrawPage(self.magnifiedPage, self.magnifiedBox, magnifiedRect, theSelectionRect);
            TSMagnifyingGlassDrawViews(self, self.magnifiedViewRect, theSelectionRect);
        }
        else {
// changed by Terada (from this line)
        [self.magnifiedImage drawInRect: theSelectionRect fromRect: magnifiedRect operation: NSCompositingOperationSourceOver fraction: 1.0 respectFlipped: YES hints: nil ]; //NSCompositeCopy NSCompositingOperationSourceOver
// changed by Terada (until this line)
        }
        [[NSColor blackColor] set];
        NSFrameRect(theSelectionRect);
     //   [self unlockFocus];
    }
}


@end





