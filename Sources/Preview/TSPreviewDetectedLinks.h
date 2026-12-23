// SPDX-License-Identifier: GPL-2.0-or-later
#import <Quartz/Quartz.h>
#import "globals.h"
NS_ASSUME_NONNULL_BEGIN
// PDFKit makes links of the URLs, mail addresses, phone numbers and so on that it finds in the text of a page, unless
// it is told not to (Settings › Preview, Issue #120). Links that are in the PDF stay. A PDFDocument keeps this, not
// its view, and a new one starts with the choice of PDFKit: applied again after each -setDocument:.
static inline void TSPreviewApplyDetectedLinks(PDFView *view)
{
    if (view.document == nil) return;
    BOOL detects = [SUD boolForKey:PreviewDetectedLinksKey];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    // The property of PDFDocument that replaces it is not public.
    if (view.enableDataDetectors != detects)
        view.enableDataDetectors = detects;
#pragma clang diagnostic pop
}
NS_ASSUME_NONNULL_END
