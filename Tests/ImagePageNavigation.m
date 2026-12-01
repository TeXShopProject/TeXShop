// SPDX-License-Identifier: GPL-2.0-or-later
// Turning the pages of a TIFF of several pages: which documents turn pages, pinching, scrolling past a page.
#import <Cocoa/Cocoa.h>
#import "TSImagePageNavigation.h"
#import "TSDocument.h"

static int failures;
#define CHECK(cond, name) do { if (!(cond)) { fprintf(stderr, "FAIL: %s\n", name); failures++; } } while (0)

int main(void)
{
    @autoreleasepool {
        NSMutableData *pdf = [NSMutableData data];
        CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)pdf);
        CGRect box = CGRectMake(0, 0, 100, 100);
        CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
        for (int i = 0; i < 3; i++) { CGPDFContextBeginPage(context, NULL); CGPDFContextEndPage(context); }
        CGPDFContextClose(context); CGContextRelease(context); CGDataConsumerRelease(consumer);
        NSPDFImageRep *pages = [NSPDFImageRep imageRepWithData:pdf];
        NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:4 pixelsHigh:4 bitsPerSample:8
            samplesPerPixel:3 hasAlpha:NO isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];

        // The page items of the toolbar: a PDF and a TIFF shown as pages; a picture of one page does not.
        CHECK(pages.pageCount == 3, "The probe has a PDF of three pages");
        CHECK(TSImagePagesTurnable(isPDF, nil), "A PDF turns pages");
        CHECK(TSImagePagesTurnable(isTIFF, pages), "A TIFF of several pages turns pages");
        CHECK(!TSImagePagesTurnable(isTIFF, picture), "A TIFF of one page does not turn pages");
        CHECK(!TSImagePagesTurnable(isJPG, pages) && !TSImagePagesTurnable(isTeX, pages), "Only PDFs and TIFFs turn pages here");

        // Pinching.
        CHECK(fabs(TSImagePinchMagnification(1.0, 0.25) - 1.25) < 1e-9, "Pinching out magnifies by the gesture");
        CHECK(fabs(TSImagePinchMagnification(2.0, -0.5) - 1.0) < 1e-9, "Pinching in reduces by the gesture");
        CHECK(TSImagePinchMagnification(0.21, -0.5) == 0.2, "Pinching stops at 20%");
        CHECK(TSImagePinchMagnification(19.9, 0.5) == 20.0, "Pinching stops at the largest magnification");

        // The end of the page on the screen, in the clip view's coordinates, measured before the scroll.
        NSRect document = NSMakeRect(0, 0, 600, 800);
        NSRect high = NSMakeRect(0, 400, 500, 400), low = NSMakeRect(0, 0, 500, 400), middle = NSMakeRect(0, 200, 500, 400);
        // A flipped clip view (as the window of an image file has): the bottom of the screen is the largest y.
        CHECK(TSImageAtEnd(high, document, YES, YES) && !TSImageAtEnd(high, document, YES, NO), "Flipped: the largest y is the bottom");
        CHECK(TSImageAtEnd(low, document, YES, NO) && !TSImageAtEnd(low, document, YES, YES), "Flipped: the smallest y is the top");
        CHECK(TSImageAtEnd(low, document, NO, YES) && TSImageAtEnd(high, document, NO, NO) && !TSImageAtEnd(high, document, NO, YES), "Unflipped: the smallest y is the bottom");
        CHECK(!TSImageAtEnd(middle, document, YES, YES) && !TSImageAtEnd(middle, document, YES, NO), "The middle of the page is no end");
        CHECK(TSImageAtEnd(NSMakeRect(0, 0, 500, 900), document, YES, YES) && TSImageAtEnd(NSMakeRect(0, 0, 500, 900), document, YES, NO), "A page that fits is at both ends");
        // A step of Page Up or Page Down: a screen less the overlap, at least half a screen, whatever the magnification.
        CHECK(TSImageScreenStep(400, 60) == 340, "A step is a screen less the overlap");
        CHECK(TSImageScreenStep(40, 60) == 20 && TSImageScreenStep(100, 60) == 50, "A step is never backward nor less than half a screen");
        // Where a turned page is shown: its top going forward, its bottom going back.
        CHECK(TSImageEndY(document, 400, YES, YES) == 0 && TSImageEndY(document, 400, YES, NO) == 400, "Flipped: the top is the smallest y");
        CHECK(TSImageEndY(document, 400, NO, YES) == 400 && TSImageEndY(document, 400, NO, NO) == 0, "Unflipped: the top is the largest y");

        // Two Pages: the spread after or before, with the first page on the left or alone on the right.
        CHECK(TSImageSpreadTarget(0, 6, NO, 1) == 2 && TSImageSpreadTarget(1, 6, NO, 1) == 2 && TSImageSpreadTarget(3, 6, NO, -1) == 0, "Spreads of two from the first page");
        CHECK(TSImageSpreadTarget(4, 6, NO, 1) == -1 && TSImageSpreadTarget(1, 6, NO, -1) == -1, "No spread after the last or before the first");
        CHECK(TSImageSpreadTarget(0, 6, YES, 1) == 1 && TSImageSpreadTarget(2, 6, YES, 1) == 3 && TSImageSpreadTarget(1, 6, YES, -1) == 0, "The first page alone on the right");
        CHECK(TSImageSpreadTarget(4, 6, YES, -1) == 1 && TSImageSpreadTarget(0, 6, YES, -1) == -1 && TSImageSpreadTarget(5, 6, YES, 1) == -1, "Spreads after the first page alone");

        // Scrolling with a trackpad: inside the page the view scrolls; at the end it turns once a distance is passed.
        TSImageScrollTurn s = {0};
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseBegan, NSEventPhaseNone, YES, 0, -10, NO) == 0, "A scroll inside the page turns none");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseChanged, NSEventPhaseNone, YES, 0, -10, YES) == 0, "A short scroll past the end turns none");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseChanged, NSEventPhaseNone, YES, 0, -20, YES) == 1, "Scrolling down past the end turns to the next page");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseChanged, NSEventPhaseNone, YES, 0, -40, YES) == 0, "One turn for each gesture");
        TSImageScrollTurn m = {0};
        TSImageScrollTurnStep(&m, NSEventPhaseBegan, NSEventPhaseNone, YES, 0, -10, NO);
        TSImageScrollTurnStep(&m, NSEventPhaseEnded, NSEventPhaseNone, YES, 0, 0, NO);
        CHECK(TSImageScrollTurnStep(&m, NSEventPhaseNone, NSEventPhaseBegan, YES, 0, -40, YES) == 0 &&
              TSImageScrollTurnStep(&m, NSEventPhaseNone, NSEventPhaseChanged, YES, 0, -40, YES) == 0, "The momentum turns none");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseBegan, NSEventPhaseNone, YES, 0, 30, YES) == -1, "A new gesture scrolling up turns to the previous page");
        s = (TSImageScrollTurn){0};
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseBegan, NSEventPhaseNone, YES, -60, 30, YES) == 0 &&
              TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, -3, 1, YES) == 0, "Scrolling sideways turns none");
        s = (TSImageScrollTurn){0};
        TSImageScrollTurnStep(&s, NSEventPhaseBegan, NSEventPhaseNone, YES, 0, -20, YES);
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseChanged, NSEventPhaseNone, YES, 0, 20, YES) == 0, "Turning back the way cancels the distance");
        // A mouse wheel: each notch at the end turns a page; a notch inside the page scrolls.
        s = (TSImageScrollTurn){0};
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, 0, -3, NO) == 0, "A notch inside the page turns none");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, 0, -3, YES) == 1, "A notch at the end turns a page");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, 0, -3, YES) == 1, "Each notch at the end turns a page");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, 0, 0, YES) == 0, "No distance turns none");
        printf("image page navigation: %d failures\n", failures);
    }
    return failures ? 1 : 0;
}
