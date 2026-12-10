// The class of the link popups, for probes that build OverView.m without TSLinkPreviewView.m: the
// magnifying glass looks for popups among the views of the pages to leave them out of the outlines
// of the page boxes. The Experiment preview has no link popups.
#import "TSLinkPreviewView.h"

@implementation TSLinkPreviewView
- (void)showBox:(PDFDisplayBox)box {} + (CGFloat)cornerRadius { return 6; }
@end
