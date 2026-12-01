// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN

/// Turning the pages of a TIFF of several pages in the window of an image file (MyPDFView), as in the Preview window.

/// Whether a document of `documentType` (TSDocument's isPDF, isTIFF, ...) showing `rep` turns pages: a PDF, or a TIFF
/// of several pages shown as a PDF (TSImagePages).
FOUNDATION_EXPORT BOOL TSImagePagesTurnable(NSInteger documentType, id _Nullable rep);

/// The magnification after a pinch of `pinch` (NSEvent.magnification) from `current`, kept between 20% and the largest.
FOUNDATION_EXPORT double TSImagePinchMagnification(double current, double pinch);

/// Whether `visible` already shows the bottom (`downward`) or the top of `bounds` (unflipped coordinates), so that a
/// further step that way goes to another page. Measured before the scroll: AppKit may move the view later.
FOUNDATION_EXPORT BOOL TSImageAtEnd(NSRect visible, NSRect bounds, BOOL downward);

/// The first page (from 0) of the spread after (`direction` +1) or before (-1) the spread of `page`, in Two Pages
/// with the first page on the left or alone on the right; -1 at the first or last spread.
FOUNDATION_EXPORT NSInteger TSImageSpreadTarget(NSInteger page, NSInteger count, BOOL firstRight, NSInteger direction);

/// Turning pages by scrolling up or down past the end of a page in Single Page and Two Pages. One turn per gesture;
/// the momentum after the fingers leave turns none; sideways scrolling turns none.
typedef struct { BOOL turned; CGFloat pending; } TSImageScrollTurn;
/// Returns +1 (next page), -1 (previous page) or 0. `atEnd` says whether the view already shows the end of the page
/// in the direction of `deltaY` (TSImageAtEnd, before the scroll).
FOUNDATION_EXPORT NSInteger TSImageScrollTurnStep(TSImageScrollTurn *state, NSEventPhase phase, NSEventPhase momentumPhase,
    BOOL precise, CGFloat deltaX, CGFloat deltaY, BOOL atEnd);

NS_ASSUME_NONNULL_END
