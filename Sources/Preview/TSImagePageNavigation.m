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

NSInteger TSImageScrollTurnStep(TSImageScrollTurn *state, NSEventPhase phase, NSEventPhase momentumPhase,
    BOOL precise, CGFloat deltaX, CGFloat deltaY, BOOL moved)
{
    if (phase & NSEventPhaseBegan) { state->turned = NO; state->pending = 0; }
    if (momentumPhase != NSEventPhaseNone) return 0;
    // A mouse wheel has no gesture: each notch counts by itself.
    if (!precise && phase == NSEventPhaseNone) { state->turned = NO; state->pending = 0; }
    if (state->turned) return 0;
    if (moved) { state->pending = 0; return 0; }
    // Down or left turns to the next page (as content moves up or left), up or right to the previous one.
    CGFloat delta = fabs(deltaX) > fabs(deltaY) ? deltaX : deltaY;
    if (delta == 0) return 0;
    if ((delta > 0) != (state->pending > 0)) state->pending = 0;
    state->pending += delta;
    if (precise && fabs(state->pending) < TSImageScrollTurnDistance) return 0;
    state->turned = YES; state->pending = 0;
    return delta < 0 ? 1 : -1;
}
