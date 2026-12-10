// The box a preview shows (Preview › Page Box) on a page: PDFKit draws the part of the box on the
// MediaBox. Header only, so that the code that places the pages needs nothing else.
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>

NS_ASSUME_NONNULL_BEGIN

// The box as it is shown: the box chosen on the MediaBox, in the coordinates of the page. A box the
// page does not define is PDFKit's stand-in (BleedBox, TrimBox and ArtBox become the CropBox).
static inline NSRect TSPageBoxEffectiveBounds(PDFPage *page, PDFDisplayBox box)
{
    NSRect media = [page boundsForBox:kPDFDisplayBoxMediaBox];
    NSRect bounds = [page boundsForBox:box];
    if (box == kPDFDisplayBoxMediaBox) return media;
    NSRect cut = NSIntersectionRect(bounds, media);
    return NSIsEmptyRect(cut) ? bounds : cut;
}

// A point moved into a box, to the nearest point of it.
static inline NSPoint TSPageBoxPointInBox(NSPoint point, NSRect box)
{
    if (NSIsEmptyRect(box)) return point;
    point.x = fmin(fmax(point.x, NSMinX(box)), NSMaxX(box));
    point.y = fmin(fmax(point.y, NSMinY(box)), NSMaxY(box));
    return point;
}

NS_ASSUME_NONNULL_END
