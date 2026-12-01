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

        // Scrolling with a trackpad: the scroll moves the view, then past the end of the page it turns once.
        TSImageScrollTurn s = {0};
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseBegan, NSEventPhaseNone, YES, 0, -10, YES) == 0, "A scroll inside the page turns none");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseChanged, NSEventPhaseNone, YES, 0, -10, NO) == 0, "A short scroll past the end turns none");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseChanged, NSEventPhaseNone, YES, 0, -20, NO) == 1, "Scrolling down past the end turns to the next page");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseChanged, NSEventPhaseNone, YES, 0, -40, NO) == 0, "One turn for each gesture");
        TSImageScrollTurn m = {0};
        TSImageScrollTurnStep(&m, NSEventPhaseBegan, NSEventPhaseNone, YES, 0, -10, YES);
        TSImageScrollTurnStep(&m, NSEventPhaseEnded, NSEventPhaseNone, YES, 0, 0, YES);
        CHECK(TSImageScrollTurnStep(&m, NSEventPhaseNone, NSEventPhaseBegan, YES, 0, -40, NO) == 0 &&
              TSImageScrollTurnStep(&m, NSEventPhaseNone, NSEventPhaseChanged, YES, 0, -40, NO) == 0, "The momentum turns none");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseBegan, NSEventPhaseNone, YES, 0, 30, NO) == -1, "A new gesture scrolling up turns to the previous page");
        s = (TSImageScrollTurn){0};
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseBegan, NSEventPhaseNone, YES, -30, 2, NO) == 1, "Scrolling left past the edge turns to the next page");
        s = (TSImageScrollTurn){0};
        TSImageScrollTurnStep(&s, NSEventPhaseBegan, NSEventPhaseNone, YES, 0, -20, NO);
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseChanged, NSEventPhaseNone, YES, 0, 20, NO) == 0, "Turning back the way cancels the distance");
        // A mouse wheel: each notch past the end turns a page.
        s = (TSImageScrollTurn){0};
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, 0, -3, YES) == 0, "A notch that scrolls turns none");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, 0, -3, NO) == 1, "A notch past the end turns a page");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, 0, -3, NO) == 1, "Each notch past the end turns a page");
        CHECK(TSImageScrollTurnStep(&s, NSEventPhaseNone, NSEventPhaseNone, NO, 0, 0, NO) == 0, "No distance turns none");
        printf("image page navigation: %d failures\n", failures);
    }
    return failures ? 1 : 0;
}
