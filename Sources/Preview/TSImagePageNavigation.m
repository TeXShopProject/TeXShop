// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSImagePageNavigation.h"
#import "TSDocument.h"
#import "globals.h"

// The distance of precise scrolling (trackpad) past the end of a page that turns it.
static const CGFloat TSImageScrollTurnDistance = 24;

BOOL TSImagePagesTurnable(NSInteger documentType, id rep)
{
    return documentType == isPDF || (documentType == isTIFF && [rep isKindOfClass:NSPDFImageRep.class]);
}

double TSImagePinchMagnification(double current, double pinch)
{
    return MAX(0.2, MIN(current * (1.0 + pinch), PDF_MAX_SCALE / 100.0));
}

BOOL TSImageAtEnd(NSRect visible, NSRect document, BOOL flipped, BOOL downward)
{
    // In flipped coordinates the bottom of the screen has the largest y.
    BOOL largest = downward == flipped;
    return largest ? NSMaxY(visible) >= NSMaxY(document) - SCROLL_TOLERANCE
                   : NSMinY(visible) <= NSMinY(document) + SCROLL_TOLERANCE;
}

CGFloat TSImageScreenStep(CGFloat height, CGFloat overlap)
{
    return MAX(height - overlap, height / 2);
}

CGFloat TSImageEndY(NSRect document, CGFloat height, BOOL flipped, BOOL top)
{
    return top == flipped ? NSMinY(document) : NSMaxY(document) - height;
}

NSInteger TSImageSpreadTarget(NSInteger page, NSInteger count, BOOL firstRight, NSInteger direction)
{
    // The first page of the spread that shows `page`.
    NSInteger first = firstRight ? (page == 0 ? 0 : page - ((page + 1) % 2)) : page - (page % 2);
    NSInteger target = direction > 0 ? (first == 0 && firstRight ? 1 : first + 2)
                                     : (first <= 1 && firstRight ? (first == 1 ? 0 : -1) : first - 2);
    return (target < 0 || target >= count) ? -1 : target;
}

NSInteger TSImageScrollTurnStep(TSImageScrollTurn *state, NSEventPhase phase, NSEventPhase momentumPhase,
    BOOL precise, CGFloat deltaX, CGFloat deltaY, BOOL atEnd)
{
    if (phase & NSEventPhaseBegan) { state->turned = NO; state->pending = 0; }
    if (momentumPhase != NSEventPhaseNone) return 0;
    // A mouse wheel has no gesture: each notch counts by itself.
    if (!precise && phase == NSEventPhaseNone) { state->turned = NO; state->pending = 0; }
    if (state->turned) return 0;
    // Only up and down turn pages; sideways scrolling moves along the page.
    if (deltaY == 0 || fabs(deltaX) > fabs(deltaY)) return 0;
    if (!atEnd) { state->pending = 0; return 0; }
    if ((deltaY > 0) != (state->pending > 0)) state->pending = 0;
    state->pending += deltaY;
    if (precise && fabs(state->pending) < TSImageScrollTurnDistance) return 0;
    state->turned = YES; state->pending = 0;
    return deltaY < 0 ? 1 : -1;
}
