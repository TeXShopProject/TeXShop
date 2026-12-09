#pragma once
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>

NS_ASSUME_NONNULL_BEGIN

// Bigger and Smaller in the Font menu make the text bigger and smaller in the source and zoom
// the PDF in a preview that has the keyboard, with whatever keys they have. They reach a
// preview as -changeFont: from the font manager, which tells which of them it was.
// 1 for Bigger, -1 for Smaller, 0 for any other change of font.
static inline NSInteger TSFontKeyZoomStep(id _Nullable sender)
{
    if (![sender isKindOfClass:[NSFontManager class]])
        return 0;
    switch (((NSFontManager *)sender).currentFontAction) {
        case NSSizeUpFontAction: return 1;
        case NSSizeDownFontAction: return -1;
        default: return 0;
    }
}

// Zooms the PDF view for Bigger and Smaller; says whether it did.
static inline BOOL TSFontKeyZoom(PDFView *view, id _Nullable sender)
{
    NSInteger step = TSFontKeyZoomStep(sender);
    if (step > 0)
        [view zoomIn:sender];
    else if (step < 0)
        [view zoomOut:sender];
    return step != 0;
}

NS_ASSUME_NONNULL_END
