// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN

/// Turning the pages of a TIFF of several pages in the window of an image file (MyPDFView), as in the Preview window.

/// Whether a document of `documentType` (TSDocument's isPDF, isTIFF, ...) showing `rep` turns pages: a PDF, or a TIFF
/// of several pages shown as a PDF (TSImagePages).
FOUNDATION_EXPORT BOOL TSImagePagesTurnable(NSInteger documentType, id _Nullable rep);

/// The magnification after a pinch of `pinch` (NSEvent.magnification) from `current`, kept between 20% and the largest.
FOUNDATION_EXPORT double TSImagePinchMagnification(double current, double pinch);

/// Turning pages by scrolling past the end of a page in Single Page and Two Pages. One turn per gesture; the momentum
/// after the fingers leave turns none.
typedef struct { BOOL turned; CGFloat pending; } TSImageScrollTurn;
/// Returns +1 (next page), -1 (previous page) or 0. `moved` says whether the scroll moved the view.
FOUNDATION_EXPORT NSInteger TSImageScrollTurnStep(TSImageScrollTurn *state, NSEventPhase phase, NSEventPhase momentumPhase,
    BOOL precise, CGFloat deltaX, CGFloat deltaY, BOOL moved);

NS_ASSUME_NONNULL_END
