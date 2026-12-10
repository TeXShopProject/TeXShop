#!/usr/bin/env python3
"""Document windows and the Preview window's toolbar edge.

The windows of the compiled TSDocument nibs of every language get an Expanded
toolbar and then the production preparation setupToolbar uses. They are not
ordered on screen. On macOS 26 and later the source window, the Preview
window and the combined window use a full-size content view and are not given
a toolbar line. The glass then takes on the page color and ends in a hard
edge, as Preview.app does. Earlier systems keep the nib's separator. A clip
view clips to its bounds, so a scrolled page cannot paint into the toolbar.
The test checks:

- the three document windows use a full-size content view on macOS 26 and
  later, and none is given a toolbar line; the text and the first page start
  at the toolbar. Earlier systems keep the nib's separator, and the Preview
  clip view clips. At twice the scale the first page stays within one PDF
  margin of the toolbar (under 16 points): the top inset times the
  magnification is the toolbar band, and a view over that band draws the
  window color. Offscreen drawing has no glass; those pixels are the ones
  behind it. The clip view has the same top inset there, and AppKit's own stop
  (the one a scroll with two fingers uses) lets the top of the document reach the
  band (#80); below unit scale the clip view has AppKit's inset again. The
  vertical scroller starts at the bottom of the band at every scale, where the
  window color under the band ends, also after the toolbar is hidden or shown
  without a change of the Preview's size; that color paints the scroller's
  column as the rest of the width (#85, RC6 real-device check), and stops at
  the bottom of the band, so the margin above the first page shows PDFKit's
  gutter as in 5.59 (RC6 real-device check), also with the PDF loaded again at
  the top, as after a typesetting. A band that changes with the size,
  as when the combined window leaves full screen, keeps the top of the
  document at the band (RC6 real-device check). The
  stand-in preview is a PDFView, so the test installs
  TSPreviewScrollerKeeper itself; the production preview installs it when
  the document is set and when the view moves to a window;
- splitting the source (the production splitWindow:) puts the divider in the
  middle of the area that can be seen, in the source window and in the combined
  window, with and without a full-size content view (the combined window used to
  leave the lower part far smaller);
- a drawer at the side of the Preview window, on macOS 26 and later, starts
  where the rounding of the window's top corner ends; the same drawer beside the
  combined window starts where
  the rounding of the window's top corner ends, beside the title bar and the toolbar
  (#67), and not higher than the area below the toolbar where that area starts higher,
  as in full screen, also when it is left open into and out of full screen; on macOS 27
  and later the window's corner radius that AppKit reports still gives that place; the
  drawer's frame takes the window's colors in Dark Mode, on every system.

--images DIR draws the windows of the Base and Japanese nibs offscreen, before
and after TSDocumentWindowPrepare, in Light and Dark Mode. Offscreen drawing has
no glass: the toolbar and the band under it are drawn flat.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from source_tree import include_args, source_file
from production_fragments import method, verify_embedded
from mutation_outcome import broken, replace_counted, require_failed_check

MUTATIONS = {
    # The windows keep their content below the toolbar.
    'not-full-size': ('TSDocumentWindowGlass.m', '            window.styleMask |= NSWindowStyleMaskFullSizeContentView;\n', ''),
    # The window keeps its content size and gets lower by the height of the toolbar.
    'frame-not-kept': ('TSDocumentWindowGlass.m', '        [window setFrame:frame display:NO];\n', ''),
    # Splitting the source leaves the parts where AppKit puts them.
    'source-split-not-even': ('TSDocument.m', '\t\tTSDocumentWindowSplitEvenly(splitView);\n', ''),
    # The band under the toolbar counts as part of the top part.
    'band-counted': ('TSDocumentWindowGlass.m', '    CGFloat hidden = TSDocumentWindowHiddenTop(splitView);\n', '    CGFloat hidden = 0;\n'),
    # The drawer starts at the top of the window, beside the rounded corner.
    'drawer-at-top': ('TSDocumentWindowGlass.m', '    CGFloat offset = base.doubleValue + (side ? MIN(TSWindowCornerHeight, TSHiddenTopBand(window)) : 0);\n',
        '    CGFloat offset = base.doubleValue;\n'),
    # The drawer starts right below the title bar, as in 6.00 beta 8.
    'drawer-below-title': ('TSDocumentWindowGlass.m', '    CGFloat offset = base.doubleValue + (side ? MIN(TSWindowCornerHeight, TSHiddenTopBand(window)) : 0);\n',
        '    CGFloat offset = base.doubleValue + (side ? MIN(NSHeight([NSWindow frameRectForContentRect:NSMakeRect(0, 0, 100, 100) styleMask:window.styleMask & ~NSWindowStyleMaskFullSizeContentView]) - 100, TSHiddenTopBand(window)) : 0);\n'),
    # The drawer starts below the toolbar and the bars under it, as in 6.00 beta 1 to 7.
    'drawer-below-toolbar': ('TSDocumentWindowGlass.m', '    CGFloat offset = base.doubleValue + (side ? MIN(TSWindowCornerHeight, TSHiddenTopBand(window)) : 0);\n',
        '    CGFloat offset = base.doubleValue + (side ? TSHiddenTopBand(window) : 0);\n'),
    # The drawer keeps clear of the rounded corner also where the band is shorter, as in full screen.
    'drawer-corner-always': ('TSDocumentWindowGlass.m', '    CGFloat offset = base.doubleValue + (side ? MIN(TSWindowCornerHeight, TSHiddenTopBand(window)) : 0);\n',
        '    CGFloat offset = base.doubleValue + (side ? TSWindowCornerHeight : 0);\n'),
    # The rounding is taken to end at the radius, not at 1.5 times the radius.
    'drawer-at-radius': ('TSDocumentWindowGlass.m', 'static const CGFloat TSWindowCornerHeight = 24;\n',
        'static const CGFloat TSWindowCornerHeight = 16;\n'),
    # A drawer left open out of full screen stays at the top, beside the rounded corner.
    'drawer-not-placed-after-full-screen': ('TSDocumentWindowGlass.m', '        for (NSNotificationName name in @[NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification])\n',
        '        for (NSNotificationName name in @[])\n'),
    # The drawer's frame keeps AppKit's light gray bezel.
    'drawer-frame-light': ('TSDocumentWindowGlass.m', '    [content addSubview:backing positioned:NSWindowBelow relativeTo:nil];\n', ''),
    # The backing stays inside the drawer's content, and the frame around it keeps AppKit's light gray bezel.
    'drawer-backing-inside': ('TSDocumentWindowGlass.m', '    NSRect frame = NSUnionRect(content.bounds, whole);\n', '    NSRect frame = content.bounds;\n'),
    # The drawer's content clips the backing to itself.
    'drawer-content-clips': ('TSDocumentWindowGlass.m', '    content.clipsToBounds = NO;\n', '    content.clipsToBounds = YES;\n'),
    # The source window and the combined window are given the Preview window's line.
    'separator-on-source': ('TSDocumentWindowGlass.m',
        'void TSDocumentWindowPrepare(NSWindow *window)\n{\n    TSDocumentWindowPrepareChrome(window, TSDocumentWindowsUseFullSizeContent());\n}\n',
        'void TSDocumentWindowPrepare(NSWindow *window)\n{\n    TSDocumentWindowPrepareChrome(window, TSDocumentWindowsUseFullSizeContent());\n    if (window)\n        window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleLine;\n}\n'),
    # The Preview clip view draws a scrolled page into the toolbar.
    'preview-clip-open': ('TSDocumentWindowGlass.m',
        '            view.clipsToBounds = YES;\n',
        '            view.clipsToBounds = NO;\n'),
    # A magnified scroll view keeps the toolbar band in unmagnified bounds, so the
    # gap under the toolbar grows by the band times (magnification - 1).
    'toolbar-inset-unscaled': ('TSPreviewScrollerKeeper.m',
        '    CGFloat wanted = band / magnification;\n',
        '    CGFloat wanted = band;\n'),
    # Below unit scale the band is divided again, so Fit to Window leaves a gap.
    'toolbar-inset-divided-when-small': ('TSPreviewScrollerKeeper.m',
        '    if (magnification <= 1)\n        wanted = band;\n',
        ''),
    # Nothing paints the window color over the light gutter in the toolbar band.
    'toolbar-shield-missing': ('TSPreviewScrollerKeeper.m',
        '    if (shield.superview != scroll)\n        [scroll addSubview:shield positioned:NSWindowAbove relativeTo:clip];\n',
        ''),
    # Since #80 the clip view has the scroll view's top inset, so AppKit's own stop and
    # PDFKit's place for a link target are already below the band. TSPreviewConstrainBounds
    # and TSPreviewRevealBelowToolbar stay as a safety net, and their former mutations
    # (toolbar-top-clamped, destination-under-toolbar) are no longer seen here.
    # A scroll with two fingers stops where AppKit's clip view divides the top inset by
    # the magnification: the first page under the middle of the band (#80).
    'clip-inset-not-matched': ('TSPreviewScrollerKeeper.m',
        '    TSPreviewMatchClipTopInset(scroll, underToolbar);\n',
        ''),
    # Back below unit scale the clip view keeps the inset given above unit scale (#80).
    'clip-inset-stale-below-unit-scale': ('TSPreviewScrollerKeeper.m',
        '        clip.contentInsets = wanted;\n        clip.automaticallyAdjustsContentInsets = YES;\n',
        '        clip.automaticallyAdjustsContentInsets = YES;\n'),
    # Above unit scale the vertical scroller runs up into the toolbar band (#85).
    'scroller-into-band': ('TSPreviewScrollerKeeper.m',
        '    TSPreviewPlaceScrollers(scroll, underToolbar ? band : 0);\n',
        ''),
    # The scrollers keep the room above them after going back to unit scale (#85).
    'scroller-inset-kept': ('TSPreviewScrollerKeeper.m',
        '    if (fabs(insets.top - wanted) >= 0.25) {\n',
        '    if (insets.top < wanted - 0.25) {\n'),
    # The scroller starts a few points up in the band, where the window color covers the
    # top of the knob (#85).
    'shield-over-knob': ('TSPreviewScrollerKeeper.m',
        '    CGFloat wanted = band >= 1 ? fmax(0, band - scroll.contentInsets.top) : 0;\n',
        '    CGFloat wanted = band >= 1 ? fmax(0, band - 6 - scroll.contentInsets.top) : 0;\n'),
    # The window color reaches below the band down to the first page, and the margin above
    # the page looks like part of the band: the page seems to touch the toolbar (RC6 real-device
    # check, macOS 27.2).
    'margin-painted': ('TSPreviewScrollerKeeper.m',
        '    CGFloat limit = band;\n',
        '    CGFloat limit = band + 24;\n'),
    # The scroller's column is left out of the window color below the band, which then
    # looks shorter there (RC6 real-device check).
    'scroller-column-left-out': ('TSPreviewScrollerKeeper.m',
        '        shield.frame = flipped ? NSMakeRect(NSMinX(scroll.bounds), viewEdge, NSWidth(scroll.bounds), height)\n',
        '        shield.frame = flipped ? NSMakeRect(NSMinX(scroll.bounds), viewEdge, NSWidth(scroll.bounds) - 17, height)\n'),
    # A band that changed with the size is read at the new band before the view follows it:
    # after full screen the first page lay under the toolbar (RC6 real-device check).
    # The text noted below the old band is kept there, under the new band.
    'band-change-kept-at-old-band': ('TSPreviewScrollerKeeper.m',
        '    } else if (oldBand && samples[1].valid && samplePages[1].document == view.document) {\n',
        '    } else if (NO) {\n'),
    'band-change-read-at-new-band': ('TSPreviewScrollerKeeper.m',
        '        offsets[1] = keeper.readableBelow;\n',
        '        (void)0;\n'),
    # The band is not placed again once AppKit has laid out the scrollers and the pages (#85).
    'not-placed-again': ('TSPreviewScrollerKeeper.m',
        '    [keeper placeToolbarGroundAgainSoon];\n',
        ''),
    # Showing or hiding the toolbar does not place the band once more when the frames are final (#85).
    'toolbar-not-placed-again': ('TSPreviewScrollerKeeper.m',
        '            TSPreviewViewDidLayout(view);\n            [self placeToolbarGroundAgainSoon];\n',
        '            TSPreviewViewDidLayout(view);\n'),
    # Hiding or showing the toolbar leaves the top inset and the scroller at the old band (#85).
    'toolbar-visibility-not-followed': ('TSPreviewScrollerKeeper.m',
        '    [window addObserver:self forKeyPath:@"contentLayoutRect" options:0 context:TSPreviewWindowLayoutContext];\n',
        ''),
    # Back comes back lower by the top inset (#78).
    'history-place-lower': ('TSPreviewScrollerKeeper.m',
        '    TSMoveTextUp(scroll, inset);\n}',
        '}'),
    # Back to the top of the document hides the top of the first page under the band (#78).
    'history-top-of-document': ('TSPreviewScrollerKeeper.m',
        '        if (noted.point.y >= pageTop - 1) {\n',
        '        if (NO) {\n'),
    # A change of the layout puts the place it kept below the band, lower by the band (#78).
    'layout-place-lower': ('TSPreviewScrollerKeeper.m',
        '    if (isfinite(distance))\n        TSMoveTextUp(scroll, distance);\n',
        ''),
    # setupToolbar's trio skips the Preview window, so it is never prepared.
    'preview-not-prepared': ('TSDocumentWindowGlass.m',
        '        TSDocumentWindowPrepare(window);\n',
        '        if (window != previewWindow)\n            TSDocumentWindowPrepare(window);\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
parser.add_argument('--images', type=Path, help='write offscreen pictures of the windows here')
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ('TSDocumentWindowGlass.m', 'TSDocument.m', 'TSPreviewScrollerKeeper.m')
text = {name: source_file(root, name).read_text(encoding='latin1') for name in names}
preview = source_file(root, 'MyPDFKitView.m').read_text(encoding='latin1')
assert preview.count('[TSPreviewScrollerKeeper installInView:self];') >= 2, 'the preview installs the scroller keeper'
# Links, outline entries, page jumps and SyncTeX or search results show below the toolbar (#78).
for signature, call in (('- (void) goBack:sender', 'TSPreviewHistoryPlaceToTop(self);'),
                        ('- (void) goForward: sender', 'TSPreviewHistoryPlaceToTop(self);'),
                        ('- (void)goToNextPage:(id)sender', '[self turnPageDuring:^{ [super goToNextPage:sender]; }];'),
                        ('- (void)goToPreviousPage:(id)sender', '[self turnPageDuring:^{ [super goToPreviousPage:sender]; }];'),
                        ('- (void)goToFirstPage:(id)sender', '[self turnPageDuring:^{ [super goToFirstPage:sender]; }];'),
                        ('- (void)goToLastPage:(id)sender', '[self turnPageDuring:^{ [super goToLastPage:sender]; }];'),
                        ('- (void)revealCurrentPageBelowToolbar', 'TSPreviewRevealBelowToolbar(self, page, [self shownTopOfPage:page]);'),
                        ('- (void)turnPageDuring:(void (NS_NOESCAPE ^)(void))turn', '[self revealCurrentPageBelowToolbar];'),
                        ('- (void)performPreviewLayoutChange:(void (^)(void))change', 'TSPreviewPutAtTop(self, destination.page, destination.point);'),
                        ('- (void)goToDestination:(PDFDestination *)destination', 'TSPreviewRevealBelowToolbar(self, page, point);'),
                        ('- (void)goToPage:(PDFPage *)page', 'TSPreviewRevealBelowToolbar(self, page, [self shownTopOfPage:page]);'),
                        ('- (void)revealSelectionBelowToolbar', 'TSPreviewRevealBelowToolbar(self, page, '),
                        ('- (void)scrollSelectionToVisible:(id)sender', '[self revealSelectionBelowToolbar];')):
    assert call in method(preview, signature), signature
assert method(preview, '- (void)scrollSelectionToVisible:(id)sender').count('[self revealSelectionBelowToolbar];') == 2, 'both ways of showing a result'
split_method = method(text['TSDocument.m'], '- (void) splitWindow: sender')
side_method = method(text['TSDocument.m'], '- (void) splitSourceSideBySide: (BOOL)vertical')
fragments = [('complete method: splitWindow:', text['TSDocument.m'], split_method), ('complete method: splitSourceSideBySide:', text['TSDocument.m'], side_method)]
split_method = split_method + '\n' + side_method
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    if name == 'TSDocument.m':
        split_method = replace_counted(split_method, old, new, args.mutation)
    else:
        text[name] = replace_counted(text[name], old, new, args.mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSDocumentWindowGlass.h"
#import "TSPreviewScrollerKeeper.h"
static int failures, checks;
static void Check(BOOL ok, NSString *name) { checks++; if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }
static void TSSplitToggleItemsFollowSplit(void) {}

// The status bar under the source: only its messages, sent to nil here.
@interface NSObject (TSSourceStatusBarMessages)
- (void)selectionDidChange;
- (void)placeBelowView:(id)view;
@end
// The nib's File's Owner, with the instance variables splitWindow: uses.
@interface TSDocument : NSObject
{
@public
    NSSplitView *splitView;
    NSScrollView *scrollView, *scrollView2;
    NSTextView *textView, *textView1, *textView2;
    NSView *leftView, *rightView;
    NSWindow *textWindow, *fullSplitWindow;
    NSDrawer *myDrawer;
    BOOL windowIsSplit, useFullSplitWindow;
}
@property (strong) NSWindow *pdfKitWindow;
@property (strong) id sourceStatusBar; // the status bar under the source; nil here
@property (strong) PDFView *myPDFKitView, *myPDFKitView2;
@property (strong) NSArray<NSNumber *> *sourceSplitLengthsBeforeFold;
@property BOOL sourceSplitFoldedSideBySide;
@end
@interface TSDocument (ActivePartStandIn)
- (void)showActivePart;
@end
@implementation TSDocument (ActivePartStandIn)
// The line along the part with the keyboard is checked in run-active-part-frame.py (#89).
- (void)showActivePart {}
@end
@implementation TSDocument
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {}
- (void)removeCurrentLineColor:(id)view {}
- (void)invalidateRestorableState {}
SPLITMETHOD
@end
static void Register(NSString *name, Class base) {
    if (NSClassFromString(name)) return;
    objc_registerClassPair(objc_allocateClassPair(base, name.UTF8String, 0));
}

// An Expanded toolbar with a few items, as the document windows have.
@interface GlassToolbar : NSObject <NSToolbarDelegate> @end
@implementation GlassToolbar
- (NSArray *)items { return @[@"a", @"b", @"c", @"d", @"e"]; }
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return self.items; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return self.items; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = identifier; item.image = [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
    return item;
}
@end
static GlassToolbar *toolbarDelegate;

static void Settle(NSWindow *window) {
    for (int i = 0; i < 4; i++) {
        [window layoutIfNeeded];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
}
// A view at the top left corner of a window that asks for corners concentric with the window's:
// macOS 27 and later tell the radius they get.
@interface CornerProbe : NSView @end
@implementation CornerProbe
- (NSViewCornerConfiguration *)cornerConfiguration API_AVAILABLE(macos(27.0)) {
    return [NSViewCornerConfiguration configurationWithRadius:NSViewCornerRadius.containerConcentricRadius];
}
@end
// A drawer opens only beside a window on the screen; this one tells that it is open.
static NSDrawer *drawerLooksOpen; static IMP originalDrawerState;
static NSDrawerState DrawerState(NSDrawer *self, SEL _cmd) {
    return self == drawerLooksOpen ? NSDrawerOpenState : ((NSDrawerState (*)(id, SEL))originalDrawerState)(self, _cmd);
}
static CGFloat Band(NSWindow *window) { return NSHeight(window.contentView.frame) - NSMaxY(window.contentLayoutRect); }
// A window whose band under the toolbar is shorter than the rounding of its corners, as in full screen.
static NSWindow *shortBandWindow; static CGFloat shortBand; static IMP originalLayoutRect;
static NSRect ShortLayoutRect(NSWindow *self, SEL _cmd) {
    NSRect rect = ((NSRect (*)(id, SEL))originalLayoutRect)(self, _cmd);
    if (self == shortBandWindow)
        rect.size.height = NSHeight(self.contentView.frame) - shortBand - NSMinY(rect);
    return rect;
}
// The height of the title bar alone, without the toolbar.
static CGFloat TitleBar(NSWindow *window) {
    NSRect content = NSMakeRect(0, 0, 100, 100);
    return NSHeight([NSWindow frameRectForContentRect:content styleMask:window.styleMask & ~NSWindowStyleMaskFullSizeContentView]) - 100;
}
static NSString *SampleText(void) {
    NSMutableString *s = [NSMutableString stringWithString:@"\\documentclass{article}\n\\begin{document}\n"];
    for (int i = 1; i <= 120; i++) [s appendFormat:@"Line %d of the sample: the text runs under the toolbar when it is scrolled.\n", i];
    [s appendString:@"\\end{document}\n"];
    return s;
}

static NSData *nibData;
static PDFDocument *pdf;
// A fresh document from the nib, with toolbars, text and pages; prepared as setupToolbar does it.
static TSDocument *Open(BOOL prepare) {
    TSDocument *doc = [TSDocument new];
    NSNib *nib = [[NSNib alloc] initWithNibData:nibData bundle:nil];
    NSArray *objects;
    if (![nib instantiateWithOwner:doc topLevelObjects:&objects]) return nil;
    for (NSWindow *w in objects) if ([w isKindOfClass:NSWindow.class]) w.releasedWhenClosed = NO;
    doc->textView = doc->textView1;
    [doc->scrollView2 removeFromSuperview];
    [doc.myPDFKitView2 removeFromSuperview];
    [doc->textView1.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:SampleText()
        attributes:@{NSFontAttributeName: [NSFont userFixedPitchFontOfSize:13]}]];
    [doc->textView2.layoutManager replaceTextStorage:doc->textView1.textStorage];
    doc->textView1.selectedRange = NSMakeRange(0, 0);
    doc.myPDFKitView.document = pdf;
    for (NSWindow *w in @[doc->textWindow, doc.pdfKitWindow, doc->fullSplitWindow]) {
        w.toolbarStyle = NSWindowToolbarStyleExpanded;
        NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:[@"glass-" stringByAppendingString:NSStringFromClass(w.class)]];
        toolbar.delegate = toolbarDelegate; w.toolbar = toolbar;
    }
    [doc->textWindow setFrame:NSMakeRect(40, 40, 600, 640) display:NO];
    [doc.pdfKitWindow setFrame:NSMakeRect(700, 40, 640, 760) display:NO];
    if (prepare) {
        NSRect textFrame = doc->textWindow.frame;
        NSRect previewFrame = doc.pdfKitWindow.frame;
        NSRect combinedFrame = doc->fullSplitWindow.frame;
        // The same call setupToolbar makes. All three windows go through it.
        TSDocumentWindowPrepareTrio(doc->textWindow, doc.pdfKitWindow, doc->fullSplitWindow);
        Check(NSEqualRects(textFrame, doc->textWindow.frame) && NSEqualRects(previewFrame, doc.pdfKitWindow.frame)
              && NSEqualRects(combinedFrame, doc->fullSplitWindow.frame),
              @"the three document windows keep their frames");
    }
    for (NSWindow *w in @[doc->textWindow, doc.pdfKitWindow, doc->fullSplitWindow]) Settle(w);
    return doc;
}
// As doMove does: the source and the Preview go into the two sides of the combined window.
static void Combine(TSDocument *doc) {
    [doc->splitView removeFromSuperview];
    [doc->leftView addSubview:doc->splitView];
    doc->splitView.frame = doc->leftView.bounds;
    NSView *pdfSplit = doc.myPDFKitView.superview;
    [pdfSplit removeFromSuperview];
    [doc->rightView addSubview:pdfSplit];
    pdfSplit.frame = doc->rightView.bounds;
    [doc->fullSplitWindow setFrame:NSMakeRect(40, 40, 1120, 640) display:NO];
    doc->useFullSplitWindow = YES;
    Settle(doc->fullSplitWindow);
}
// The heights of the two source parts that can be seen.
static void SourceParts(TSDocument *doc, CGFloat *upper, CGFloat *lower) {
    *upper = NSHeight(doc->scrollView.frame) - TSDocumentWindowHiddenTop(doc->splitView);
    *lower = NSHeight(doc->scrollView2.frame);
}
static NSRect FirstLine(NSTextView *view) {
    NSRect line = [view.layoutManager lineFragmentRectForGlyphAtIndex:0 effectiveRange:NULL];
    line = NSOffsetRect(line, view.textContainerOrigin.x, view.textContainerOrigin.y);
    return [view convertRect:line toView:nil];
}
static void ScrollTop(NSScrollView *scroll) {
    NSClipView *clip = scroll.contentView;
    NSRect b = clip.bounds; b.origin.y = scroll.documentView.isFlipped ? -1e6 : 1e6;
    [clip scrollToPoint:[clip constrainBoundsRect:b].origin]; [scroll reflectScrolledClipView:clip];
}
static NSBitmapImageRep *Draw(NSWindow *window) {
    NSView *frame = window.contentView.superview;
    [window layoutIfNeeded]; [frame layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
    return rep;
}
static void Save(NSWindow *window, NSString *dir, NSString *name) {
    if (!dir) return;
    [[Draw(window) representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
}
static NSDrawer *OpenDrawer(TSDocument *doc) {
    NSDrawer *drawer = doc->myDrawer;
    // A drawer opens only beside a window on the screen; the window is told it opens.
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    return drawer;
}
static NSView *DrawerFrame(NSDrawer *drawer) { return drawer.contentView.superview; }
static NSView *ToolbarShield(NSView *scroll) {
    for (NSView *subview in scroll.subviews)
        if ([NSStringFromClass(subview.class) containsString:@"TSPreviewToolbarShield"])
            return subview;
    return nil;
}
static NSColor *DrawerEdge(NSDrawer *drawer) {
    NSView *frame = DrawerFrame(drawer);
    frame.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSBitmapImageRep *rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
    return [[rep colorAtX:3 y:rep.pixelsHigh / 2] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    toolbarDelegate = [GlassToolbar new];
    for (NSString *name in @[@"TSConsoleWindow", @"TSFullSplitWindow", @"TSHTMLWindow", @"TSLogWindow",
                             @"TSPreviewWindow", @"TSTextEditorWindow"]) Register(name, NSWindow.class);
    Register(@"MyPDFView", NSView.class);
    Register(@"MyPDFKitView", PDFView.class); Register(@"ScrapPDFKitView", PDFView.class);
    Register(@"TSTextView", NSTextView.class); Register(@"ScrapTextView", NSTextView.class);
    Register(@"TSAdvancedFindTextView", NSTextView.class);
    pdf = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:@(argv[1])]];
    Check(pdf.pageCount >= 3, @"the test document has pages");
    NSString *images = getenv("IMAGES") ? @(getenv("IMAGES")) : nil;
    BOOL glass = NO;
    if (@available(macOS 26.0, *)) glass = YES;
    printf("full-size content view on this system: %s\n", glass ? "yes" : "no");

    for (int i = 2; i < argc; i++) {
        NSString *path = @(argv[i]);
        NSString *lang = path.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.lastPathComponent.stringByDeletingPathExtension;
        NSString *nibName = [NSString stringWithFormat:@" (%@)", lang];
        nibData = [NSData dataWithContentsOfFile:path];
        BOOL pictures = images && ([lang isEqual:@"Base"] || [lang isEqual:@"ja"]);

        TSDocument *doc = Open(YES);
        Check(doc && doc->textWindow && doc.pdfKitWindow && doc->fullSplitWindow && doc->myDrawer, [@"the nib has the document windows" stringByAppendingString:nibName]);
        for (NSWindow *w in @[doc->textWindow, doc.pdfKitWindow, doc->fullSplitWindow])
            Check(((w.styleMask & NSWindowStyleMaskFullSizeContentView) != 0) == glass
                  && w.titlebarSeparatorStyle != NSTitlebarSeparatorStyleLine,
                  [NSString stringWithFormat:@"%@ uses a full-size content view on macOS 26 and later and keeps the nib's toolbar separator%@", NSStringFromClass(w.class), nibName]);
        NSClipView *previewClip = doc.myPDFKitView.documentView.enclosingScrollView.contentView;
        Check(previewClip.clipsToBounds, [@"a scrolled page cannot paint the Preview toolbar" stringByAppendingString:nibName]);
        if (!glass) continue;

        // The source window: the first line starts below the toolbar.
        CGFloat band = Band(doc->textWindow);
        ScrollTop(doc->scrollView); Settle(doc->textWindow);
        NSRect first = FirstLine(doc->textView1);
        Check(band > 20 && fabs(doc->scrollView.contentInsets.top - band) < 0.5,
              [NSString stringWithFormat:@"the source's top inset is the band under the toolbar (%.1f, %.1f)%@", doc->scrollView.contentInsets.top, band, nibName]);
        Check(fabs(NSMaxY(first) - NSMaxY(doc->textWindow.contentLayoutRect)) <= 1.5,
              [NSString stringWithFormat:@"the first line starts below the toolbar (%.1f, %.1f)%@", NSMaxY(first), NSMaxY(doc->textWindow.contentLayoutRect), nibName]);
        // The Preview window runs under the toolbar. The keeper is installed here:
        // this stand-in is a PDFView, and the production view installs it itself.
        NSWindow *pw = doc.pdfKitWindow; PDFView *pv = doc.myPDFKitView;
        [pv goToFirstPage:nil];
        [TSPreviewScrollerKeeper installInView:pv];
        ScrollTop(pv.documentView.enclosingScrollView); Settle(pw);
        TSPreviewViewDidLayout(pv);
        PDFPage *page = [pdf pageAtIndex:0];
        NSRect pageRect = [pv convertRect:[pv convertRect:[page boundsForBox:kPDFDisplayBoxCropBox] fromPage:page] toView:nil];
        CGFloat previewBand = Band(pw);
        Check(previewBand > 20
              && NSMaxY(pageRect) <= NSMaxY(pw.contentLayoutRect) + 0.5
              && NSMaxY(pageRect) > NSMaxY(pw.contentLayoutRect) - 20,
              [NSString stringWithFormat:@"the first page starts at the toolbar (%.1f, %.1f, band %.1f)%@",
               NSMaxY(pageRect), NSMaxY(pw.contentLayoutRect), previewBand, nibName]);
        {
            NSScroller *scroller = pv.documentView.enclosingScrollView.verticalScroller;
            NSRect bar = [scroller convertRect:scroller.bounds toView:nil];
            Check(scroller && fabs(NSMaxY(bar) - NSMaxY(pw.contentLayoutRect)) < 1.5,
                  [NSString stringWithFormat:@"the vertical scroller starts at the bottom of the toolbar band (%.1f, %.1f)%@",
                   NSMaxY(bar), NSMaxY(pw.contentLayoutRect), nibName]);
        }
        if (pictures) {
            for (NSString *look in @[@"light", @"dark"]) {
                NSAppearance *a = [NSAppearance appearanceNamed:[look isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
                doc->textWindow.appearance = a; pw.appearance = a;
                Save(doc->textWindow, images, [NSString stringWithFormat:@"%@-after-01-source-top-%@", lang, look]);
                Save(pw, images, [NSString stringWithFormat:@"%@-after-05-preview-top-%@", lang, look]);
            }
        }

        // At unit scale the magnified inset and the old unscaled inset are the same
        // size on screen. Twice the scale separates them: an unscaled inset leaves a
        // gap of about the whole band.
        pv.autoScales = NO;
        [pv setScaleFactor:2];
        ScrollTop(pv.documentView.enclosingScrollView);
        Settle(pw);
        TSPreviewViewDidLayout(pv);
        NSScrollView *previewScroll = pv.documentView.enclosingScrollView;
        CGFloat magnification = previewScroll.magnification;
        pageRect = [pv convertRect:[pv convertRect:[page boundsForBox:kPDFDisplayBoxCropBox] fromPage:page] toView:nil];
        CGFloat gap = NSMaxY(pw.contentLayoutRect) - NSMaxY(pageRect);
        Check(fabs(pv.scaleFactor - 2) < 0.05 && fabs(magnification - 2) < 0.05,
              [NSString stringWithFormat:@"the preview is at twice the scale (%.2f, %.2f)%@", pv.scaleFactor, magnification, nibName]);
        Check(gap > 0 && gap < 16,
              [NSString stringWithFormat:@"at twice the scale the page stays within one margin of the toolbar (%.1f)%@", gap, nibName]);
        Check(fabs(previewScroll.contentInsets.top * magnification - previewBand) < 1.5,
              [NSString stringWithFormat:@"the top inset times the magnification is the toolbar band (%.1f, %.1f)%@",
               previewScroll.contentInsets.top * magnification, previewBand, nibName]);
        // #80: a scroll with two fingers is placed by AppKit's concurrent scrolling, which
        // stops at the clip view's own top inset and its own constraint, not at
        // constrainBoundsRect:. Both let the top of the document reach the band.
        {
            NSClipView *clip = previewScroll.contentView;
            Check(fabs(clip.contentInsets.top - previewScroll.contentInsets.top) < 0.5,
                  [NSString stringWithFormat:@"at twice the scale the clip view's top inset is the scroll view's (%.1f, %.1f)%@",
                   clip.contentInsets.top, previewScroll.contentInsets.top, nibName]);
            // The stop that AppKit's public constrainBoundsRect: gives, which TeXShop no longer
            // replaces: it follows the clip view's own top inset.
            {
                NSRect past = clip.bounds;
                past.origin.y = clip.isFlipped ? NSMinY(clip.documentRect) - 1000 : NSMaxY(clip.documentRect) + 1000;
                NSRect stop = [clip constrainBoundsRect:past];
                CGFloat top = clip.isFlipped ? NSMinY(clip.documentRect) - NSMinY(stop) : NSMaxY(stop) - NSMaxY(clip.documentRect);
                Check(fabs(top * magnification - previewBand) < 1.5,
                      [NSString stringWithFormat:@"at twice the scale constrainBoundsRect: puts the top of the document at the band (%.1f, %.1f)%@",
                       top * magnification, previewBand, nibName]);
            }
            SEL appKitStop = NSSelectorFromString(@"_constrainBoundsRect:");
            if ([clip respondsToSelector:appKitStop]) {
                NSRect past = clip.bounds;
                past.origin.y = clip.isFlipped ? NSMinY(clip.documentRect) - 1000 : NSMaxY(clip.documentRect) + 1000;
                NSRect stop = ((NSRect (*)(id, SEL, NSRect))objc_msgSend)(clip, appKitStop, past);
                CGFloat top = clip.isFlipped ? NSMinY(clip.documentRect) - NSMinY(stop) : NSMaxY(stop) - NSMaxY(clip.documentRect);
                Check(fabs(top * magnification - previewBand) < 1.5,
                      [NSString stringWithFormat:@"at twice the scale AppKit's own stop puts the top of the document at the band (%.1f, %.1f)%@",
                       top * magnification, previewBand, nibName]);
            }
        }
        // #85: AppKit puts the vertical scroller below the scroll view's top inset taken as
        // screen points. Above unit scale that inset is the band divided by the magnification,
        // and the scroller ran up into the toolbar band. It starts below the band, where the
        // first page starts at the top of the document.
        {
            NSScroller *scroller = previewScroll.verticalScroller;
            NSRect bar = [scroller convertRect:scroller.bounds toView:nil];
            Check(scroller && !scroller.hidden && fabs(NSMaxY(bar) - NSMaxY(pw.contentLayoutRect)) < 1.5,
                  [NSString stringWithFormat:@"at twice the scale the vertical scroller starts at the bottom of the toolbar band (%.1f, line %.1f, page %.1f)%@",
                   NSMaxY(bar), NSMaxY(pw.contentLayoutRect), NSMaxY(pw.contentLayoutRect) - gap, nibName]);
        }
        // #85: the window color under the band covered the top of the knob although the
        // scroller lies above it (119%, RC6 real-device check). The scroller starts where that
        // color ends, at the bottom of the band, and the color paints the scroller's column as
        // the rest of the width: a column left out of it showed the band shorter there. Below
        // the band, the margin above the first page keeps PDFKit's gutter: painted in the window
        // color it ran into the band, and the page seemed to touch the toolbar (RC6 real-device
        // checks). Scales change as in the app
        // (TSPreviewChangeScale, at the top, no further layout), and the toolbar is hidden and
        // shown again at 119%, without a further layout either.
        {
            NSView *(^Cover)(void) = ^NSView *{ return ToolbarShield(previewScroll); };
            // The alpha the cover draws at a point of the window, or -1 outside it.
            CGFloat (^AlphaAt)(NSView *, NSPoint) = ^CGFloat(NSView *cover, NSPoint inWindow) {
                if (!cover || cover.hidden) return -1;
                NSPoint q = [cover convertPoint:inWindow fromView:nil];
                NSRect b = cover.bounds;
                if (!NSPointInRect(q, b)) return -1;
                NSBitmapImageRep *rep = [cover bitmapImageRepForCachingDisplayInRect:b];
                [cover cacheDisplayInRect:b toBitmapImageRep:rep];
                NSInteger x = (NSInteger)((q.x - NSMinX(b)) / NSWidth(b) * rep.pixelsWide);
                CGFloat f = (q.y - NSMinY(b)) / NSHeight(b);
                NSInteger y = (NSInteger)((cover.isFlipped ? f : 1 - f) * rep.pixelsHigh);
                x = MAX(0, MIN(x, rep.pixelsWide - 1)); y = MAX(0, MIN(y, rep.pixelsHigh - 1));
                return [rep colorAtX:x y:y].alphaComponent;
            };
            __block int reached = 0;
            void (^Look)(NSString *) = ^(NSString *when) {
                NSScroller *scroller = previewScroll.verticalScroller;
                if (!scroller || scroller.hidden) return;
                NSRect bar = [scroller convertRect:scroller.bounds toView:nil];
                CGFloat line = NSMaxY(pw.contentLayoutRect);
                NSView *cover = Cover();
                CGFloat inBand = AlphaAt(cover, NSMakePoint(NSMidX(bar), line + 4));
                CGFloat besideInBand = AlphaAt(cover, NSMakePoint(NSMinX(bar) - 24, line + 4));
                CGFloat column = AlphaAt(cover, NSMakePoint(NSMidX(bar), line - 2));
                CGFloat beside = AlphaAt(cover, NSMakePoint(NSMinX(bar) - 24, line - 2));
                // No cover: the first page is up under the band.
                if (!cover || cover.hidden)
                    return;
                NSRect painted = [cover convertRect:cover.bounds toView:nil];
                if (inBand >= 0) reached++;
                Check(inBand > 0.9 && besideInBand > 0.9,
                      [NSString stringWithFormat:@"%@ the window color paints the scroller's column in the band as the rest of the width (%.2f, %.2f beside)%@",
                       when, inBand, besideInBand, nibName]);
                Check(column < 0 && beside < 0 && NSMinY(painted) >= line - 0.5,
                      [NSString stringWithFormat:@"%@ the window color stops at the bottom of the band and leaves the margin above the first page to PDFKit (%.2f, %.2f beside, color down to %.1f, line %.1f)%@",
                       when, column, beside, NSMinY(painted), line, nibName]);
                Check(NSMaxY(bar) <= NSMinY(painted) + 0.5 && fabs(NSMaxY(bar) - line) < 1.5,
                      [NSString stringWithFormat:@"%@ the scroller starts at the bottom of the band, where the window color ends (scroller %.1f, color down to %.1f, line %.1f)%@",
                       when, NSMaxY(bar), NSMinY(painted), line, nibName]);
            };
            for (NSNumber *scale in @[@1.19, @1.0, @1.5, @2.0, @3.0, @1.19]) {
                ScrollTop(previewScroll); Settle(pw);
                TSPreviewChangeScale(pv, ^{ [pv setScaleFactor:scale.doubleValue]; });
                Settle(pw);
                Look([NSString stringWithFormat:@"at %.2f", scale.doubleValue]);
            }
            Check(reached >= 2, [NSString stringWithFormat:@"the window color paints the band over the scroller's column after changes of scale (%d)%@", reached, nibName]);
            // A change of scale places the band once more on the next turn of the event loop,
            // when AppKit has moved the scroller and the pages (measured with the app's nib).
            {
                id keeper = ((id (*)(id, SEL, id))objc_msgSend)(NSClassFromString(@"TSPreviewScrollerKeeper"), NSSelectorFromString(@"keeperForView:"), pv);
                TSPreviewChangeScale(pv, ^{ [pv setScaleFactor:1.27]; });
                BOOL scheduled = [[keeper valueForKey:@"placeAgainScheduled"] boolValue];
                Settle(pw);
                Check(keeper && scheduled && ![[keeper valueForKey:@"placeAgainScheduled"] boolValue],
                      [@"a change of scale places the band once more when the frames are final" stringByAppendingString:nibName]);
                pw.toolbar.visible = NO;
                scheduled = [[keeper valueForKey:@"placeAgainScheduled"] boolValue];
                Settle(pw);
                pw.toolbar.visible = YES;
                BOOL scheduledAgain = [[keeper valueForKey:@"placeAgainScheduled"] boolValue];
                Settle(pw);
                Check(scheduled && scheduledAgain,
                      [@"hiding and showing the toolbar places the band once more when the frames are final" stringByAppendingString:nibName]);
            }
            ScrollTop(previewScroll); Settle(pw);
            reached = 0;
            for (NSNumber *visible in @[@NO, @YES]) {
                pw.toolbar.visible = visible.boolValue;
                Settle(pw);
            }
            // Back at the top: the first page right below the band again.
            ScrollTop(previewScroll); Settle(pw);
            Look(@"at 1.19 with the toolbar shown again");
            Check(reached == 1, [@"with the toolbar shown again the window color paints the band over the scroller's column" stringByAppendingString:nibName]);
            [pv setScaleFactor:2];
            ScrollTop(previewScroll); Settle(pw); TSPreviewViewDidLayout(pv); Settle(pw); ScrollTop(previewScroll); Settle(pw);
            // The PDF loaded again at the top, as after a typesetting: the first page stays below
            // the band with PDFKit's margin above it, and the window color stops at the band.
            {
                PDFDocument *again = [[PDFDocument alloc] initWithURL:pv.document.documentURL];
                pv.document = again;
                [pv setScaleFactor:2];
                Settle(pw); TSPreviewViewDidLayout(pv); Settle(pw); ScrollTop(previewScroll); Settle(pw);
                PDFPage *first = [again pageAtIndex:0];
                NSRect firstRect = [pv convertRect:[pv convertRect:[first boundsForBox:pv.displayBox] fromPage:first] toView:nil];
                CGFloat margin = NSMaxY(pw.contentLayoutRect) - NSMaxY(firstRect);
                Check(again && margin > 0.5 && margin < 16,
                      [NSString stringWithFormat:@"at twice the scale the PDF loaded again starts below the band, one PDF margin down (%.1f)%@", margin, nibName]);
                reached = 0;
                Look(@"at 2.00 with the PDF loaded again");
                Check(reached == 1, [@"with the PDF loaded again the window color paints the band over the scroller's column" stringByAppendingString:nibName]);
                // The checks below use the pages of the first PDF.
                pv.document = pdf;
                [pv setScaleFactor:2];
                Settle(pw); TSPreviewViewDidLayout(pv); Settle(pw); ScrollTop(previewScroll); Settle(pw);
            }
        }
        // #85: hiding the toolbar, as full screen does, changes the band but not the size of
        // the Preview, which is not laid out again. Its top inset and vertical scroller follow
        // the band, and again when the toolbar comes back.
        for (NSNumber *visible in @[@NO, @YES]) {
            pw.toolbar.visible = visible.boolValue;
            Settle(pw);
            NSScroller *scroller = previewScroll.verticalScroller;
            NSRect bar = [scroller convertRect:scroller.bounds toView:nil];
            CGFloat band = NSHeight([pw.contentView frame]) - NSMaxY(pw.contentLayoutRect);
            Check(fabs(previewScroll.contentInsets.top * magnification - band) < 1.5
                  && fabs(NSMaxY(bar) - NSMaxY(pw.contentLayoutRect)) < 1.5,
                  [NSString stringWithFormat:@"at twice the scale with the toolbar %@ the top inset and the scroller follow the band (%.1f, scroller %.1f, line %.1f)%@",
                   visible.boolValue ? @"shown again" : @"hidden", previewScroll.contentInsets.top * magnification, NSMaxY(bar), NSMaxY(pw.contentLayoutRect), nibName]);
        }
        // RC6 real-device check: the combined window leaving full screen gets a higher toolbar
        // band while the Preview changes its size, and the view is still placed for the old band
        // when the change starts. The top of the document stays at the band. The band is made
        // 16 points higher through the Preview's additional safe area, as the toolbar band of
        // full screen is 16 points lower than the window's.
        {
            ScrollTop(previewScroll); Settle(pw); TSPreviewViewDidLayout(pv); Settle(pw);
            NSEdgeInsets extra = pv.additionalSafeAreaInsets;
            CGFloat (^PageBelowBand)(void) = ^CGFloat{
                NSRect r = [pv convertRect:[pv convertRect:[page boundsForBox:kPDFDisplayBoxCropBox] fromPage:page] toView:nil];
                return NSMaxY(pw.contentLayoutRect) - (pv.additionalSafeAreaInsets.top) - NSMaxY(r);
            };
            CGFloat before = PageBelowBand();
            for (NSNumber *step in @[@16, @0]) {
                NSEdgeInsets now = extra; now.top = extra.top + step.doubleValue;
                pv.additionalSafeAreaInsets = now;
                NSSize size = pv.frame.size;
                TSPreviewChangeSize(pv, ^{ [pv setFrameSize:NSMakeSize(size.width, size.height - 1)]; });
                // Right after the change, before the event loop runs again: the window is drawn so.
                CGFloat atOnce = PageBelowBand();
                Check(fabs(atOnce - before) < 1.5,
                      [NSString stringWithFormat:@"at twice the scale a band %@ with the size keeps the first page right below it at once (%.1f, before %.1f)%@",
                       step.doubleValue > 0 ? @"made higher" : @"made lower again", atOnce, before, nibName]);
                Settle(pw);
                CGFloat below = PageBelowBand();
                Check(fabs(below - before) < 1.5,
                      [NSString stringWithFormat:@"at twice the scale a band %@ with the size keeps the first page right below it (%.1f, before %.1f)%@",
                       step.doubleValue > 0 ? @"made higher" : @"made lower again", below, before, nibName]);
            }
            pv.additionalSafeAreaInsets = extra;
            TSPreviewViewDidLayout(pv); ScrollTop(previewScroll); Settle(pw);
        }
        // #78: above unit scale PDFKit puts a link target at the top inset taken as screen
        // points, which is the band divided by the magnification: under the toolbar. The
        // target goes right below the band.
        {
            PDFPage *target = [pdf pageAtIndex:pdf.pageCount > 1 ? 1 : 0];
            NSPoint point = NSMakePoint(100, NSMidY([target boundsForBox:kPDFDisplayBoxCropBox]));
            CGFloat (^UnderBar)(void) = ^CGFloat{
                NSPoint w = [pv convertPoint:[pv convertPoint:point fromPage:target] toView:nil];
                return w.y - NSMaxY(pw.contentLayoutRect);
            };
            [pv goToDestination:[[PDFDestination alloc] initWithPage:target atPoint:point]];
            Settle(pw);
            CGFloat byPDFKit = UnderBar();
            TSPreviewRevealBelowToolbar(pv, target, point);
            Settle(pw);
            CGFloat shown = UnderBar();
            printf("  link target above the bottom of the toolbar: %.1f by PDFKit, %.1f shown\n", byPDFKit, shown);
            Check(shown <= 0.6 && shown > -2,
                  [NSString stringWithFormat:@"at twice the scale a link target shows right below the toolbar (%.1f)%@", shown, nibName]);
            TSPreviewRevealBelowToolbar(pv, target, point);
            Check(fabs(UnderBar() - shown) < 0.1,
                  [NSString stringWithFormat:@"a target already below the toolbar stays where it is%@", nibName]);
            // Back: PDFKit puts the place noted before the move, the point at the top edge of the
            // clip view, at its top inset; it goes back to the top edge.
            {
                PDFPage *first = [pdf pageAtIndex:0];
                [pv goToPage:first];
                ScrollTop(previewScroll); Settle(pw);
                NSClipView *clip = previewScroll.contentView;
                NSPoint o = clip.bounds.origin; o.y += (clip.isFlipped ? 1 : -1) * 150; [clip scrollToPoint:o]; [previewScroll reflectScrolledClipView:clip]; Settle(pw);
                NSPoint probe = [pv convertPoint:NSMakePoint(NSMidX(clip.bounds), NSMidY(clip.bounds)) fromView:clip];
                PDFPage *probePage = [pv pageForPoint:probe nearest:YES];
                NSPoint probePoint = [pv convertPoint:probe toPage:probePage];
                CGFloat (^Probe)(void) = ^CGFloat{ return [pv convertPoint:[pv convertPoint:probePoint fromPage:probePage] toView:nil].y; };
                CGFloat seen = Probe();
                PDFDestination *noted = pv.currentDestination;
                [pv goToDestination:[[PDFDestination alloc] initWithPage:target atPoint:point]];
                Settle(pw);
                [pv goBack:nil];
                Settle(pw);
                CGFloat byPDFKit = Probe() - seen;
                TSPreviewHistoryPlaceToTop(pv);
                Settle(pw);
                printf("  Back moved the view by %.1f with PDFKit alone, %.1f after\n", byPDFKit, Probe() - seen);
                Check(fabs(Probe() - seen) < 1,
                      [NSString stringWithFormat:@"Back at twice the scale shows the place where it was (%.1f)%@", Probe() - seen, nibName]);
                // Back to the top of the document: the noted point is the top of the first page.
                {
                    ScrollTop(previewScroll); Settle(pw);
                    NSPoint top = NSMakePoint(0, NSMaxY([first boundsForBox:kPDFDisplayBoxCropBox]));
                    CGFloat (^Top)(void) = ^CGFloat{ return [pv convertPoint:[pv convertPoint:top fromPage:first] toView:nil].y; };
                    CGFloat atTop = Top();
                    [pv goToDestination:[[PDFDestination alloc] initWithPage:target atPoint:point]];
                    Settle(pw);
                    [pv goBack:nil];
                    Settle(pw);
                    TSPreviewHistoryPlaceToTop(pv);
                    Settle(pw);
                    Check(fabs(Top() - atTop) < 1,
                          [NSString stringWithFormat:@"Back to the top of the document shows the first page where it was (%.1f)%@", Top() - atTop, nibName]);
                    [pv goToDestination:noted];
                    Settle(pw);
                }
                // A change of the layout goes to the current destination noted before it.
                [pv goToDestination:noted];
                Settle(pw);
                TSPreviewPutAtTop(pv, noted.page, noted.point);
                Settle(pw);
                Check(fabs(Probe() - seen) < 1,
                      [NSString stringWithFormat:@"the current destination goes back to the top edge, where it was (%.1f)%@", Probe() - seen, nibName]);
            }
            [pv setScaleFactor:2];
            ScrollTop(previewScroll);
            Settle(pw);
        }

        NSView *shield = ToolbarShield(previewScroll);
        BOOL shieldOK = shield && !shield.hidden && shield.clipsToBounds
            && fabs(NSHeight(shield.bounds) - previewBand) < 0.5;
        Check(shieldOK, [NSString stringWithFormat:@"the window color covers the band above the first page and stops at its bottom (%.1f, band %.1f)%@",
                         shield ? NSHeight(shield.bounds) : 0, previewBand, nibName]);
        NSColor *bandColor = nil;
        if (shieldOK) {
            pw.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            NSBitmapImageRep *rep = [shield bitmapImageRepForCachingDisplayInRect:shield.bounds];
            [shield cacheDisplayInRect:shield.bounds toBitmapImageRep:rep];
            bandColor = [[rep colorAtX:MIN(2, (NSInteger)rep.pixelsWide - 1) y:MIN(2, (NSInteger)rep.pixelsHigh - 1)]
                colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            pw.appearance = nil;
        }
        Check(bandColor && bandColor.redComponent < 0.3 && bandColor.greenComponent < 0.3 && bandColor.blueComponent < 0.3,
              [NSString stringWithFormat:@"in Dark Mode the band behind the toolbar is the window color (%.2f, %.2f, %.2f)%@",
               bandColor.redComponent, bandColor.greenComponent, bandColor.blueComponent, nibName]);
        [pv setScaleFactor:1];
        TSPreviewViewDidLayout(pv);

        // #80: from twice the scale straight to below unit scale, as with the Scale field.
        // The clip view gets AppKit's top inset back; otherwise the first page lay under
        // the band.
        [pv setScaleFactor:2];
        Settle(pw);
        TSPreviewViewDidLayout(pv);
        [pv setScaleFactor:0.8];
        TSPreviewViewDidLayout(pv);
        // Before AppKit lays the window out again, which may set the insets itself.
        Check(fabs(previewScroll.contentView.contentInsets.top - previewScroll.contentInsets.top / previewScroll.magnification) < 0.5,
              [NSString stringWithFormat:@"from twice the scale to 0.8 the clip view has AppKit's top inset again at once (%.1f, %.1f)%@",
               previewScroll.contentView.contentInsets.top, previewScroll.contentInsets.top / previewScroll.magnification, nibName]);
        Settle(pw);
        TSPreviewViewDidLayout(pv);
        Check(fabs(previewScroll.contentView.contentInsets.top - previewScroll.contentInsets.top / previewScroll.magnification) < 0.5,
              [NSString stringWithFormat:@"from twice the scale to 0.8 the clip view has AppKit's top inset again (%.1f, %.1f)%@",
               previewScroll.contentView.contentInsets.top, previewScroll.contentInsets.top / previewScroll.magnification, nibName]);
        {
            NSScroller *scroller = previewScroll.verticalScroller;
            NSRect bar = [scroller convertRect:scroller.bounds toView:nil];
            Check(scroller && !scroller.hidden && fabs(NSMaxY(bar) - NSMaxY(pw.contentLayoutRect)) < 1.5,
                  [NSString stringWithFormat:@"from twice the scale to 0.8 the vertical scroller starts at the bottom of the toolbar band (%.1f, %.1f)%@",
                   NSMaxY(bar), NSMaxY(pw.contentLayoutRect), nibName]);
        }
        [pv setScaleFactor:1];
        TSPreviewViewDidLayout(pv);

        // Fit to Window in a short window is below unit scale. The top inset stays
        // the band in screen points, and the page stays up against the toolbar.
        NSRect fittedFrame = pw.frame;
        PDFDisplayMode fittedMode = pv.displayMode;
        [pw setFrame:NSMakeRect(NSMinX(fittedFrame), NSMinY(fittedFrame), 800, 520) display:NO];
        pv.displayMode = kPDFDisplaySinglePage;
        pv.autoScales = YES;
        Settle(pw);
        TSPreviewViewDidLayout(pv);
        previewScroll = pv.documentView.enclosingScrollView;
        magnification = previewScroll.magnification;
        previewBand = Band(pw);
        pageRect = [pv convertRect:[pv convertRect:[page boundsForBox:kPDFDisplayBoxCropBox] fromPage:page] toView:nil];
        gap = NSMaxY(pw.contentLayoutRect) - NSMaxY(pageRect);
        Check(magnification > 0.2 && magnification < 0.98,
              [NSString stringWithFormat:@"fit to window in a short window is below unit scale (%.2f)%@", magnification, nibName]);
        Check(fabs(previewScroll.contentInsets.top - previewBand) < 1.5,
              [NSString stringWithFormat:@"below unit scale the top inset is the band (%.1f, %.1f)%@",
               previewScroll.contentInsets.top, previewBand, nibName]);
        Check(gap > -1 && gap < 16,
              [NSString stringWithFormat:@"fit to window keeps the page within one margin of the toolbar (%.1f)%@", gap, nibName]);
        Check(fabs(previewScroll.contentView.contentInsets.top - previewScroll.contentInsets.top / magnification) < 0.5,
              [NSString stringWithFormat:@"below unit scale the clip view has AppKit's top inset again (%.1f, %.1f)%@",
               previewScroll.contentView.contentInsets.top, previewScroll.contentInsets.top / magnification, nibName]);
        pv.autoScales = NO;
        pv.displayMode = fittedMode;
        [pw setFrame:fittedFrame display:NO];
        [pv setScaleFactor:1];
        TSPreviewViewDidLayout(pv);

        // Splitting the source window: the parts share the area below the toolbar.
        [doc splitWindow:nil]; Settle(doc->textWindow);
        CGFloat upper, lower; SourceParts(doc, &upper, &lower);
        Check(fabs(upper - lower) <= 1, [NSString stringWithFormat:@"the source window splits in the middle of the area below the toolbar (%.1f, %.1f)%@", upper, lower, nibName]);
        if (pictures)
            for (NSString *look in @[@"light", @"dark"]) {
                doc->textWindow.appearance = [NSAppearance appearanceNamed:[look isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
                Save(doc->textWindow, images, [NSString stringWithFormat:@"%@-after-03-source-split-%@", lang, look]);
            }
        [doc splitWindow:nil]; Settle(doc->textWindow);
        Check(doc->scrollView2.superview == nil, [@"the source window is unsplit again" stringByAppendingString:nibName]);

        // The Preview window runs under the toolbar, so its drawer starts where the
        // rounding of the top corner ends, beside the title bar and the toolbar.
        CGFloat previewBase = doc->myDrawer.leadingOffset;
        NSDrawer *previewDrawer = OpenDrawer(doc);
        Check(fabs(previewDrawer.leadingOffset - (previewBase + 24)) < 0.5,
              [NSString stringWithFormat:@"the Preview window's drawer starts where the rounding of the corner ends (%.1f)%@",
               previewDrawer.leadingOffset, nibName]);
        // The same drawer beside the combined window, whose content still runs under the toolbar,
        // starts where the rounding of that window's top corner ends (24 points below the top),
        // beside the title bar and the toolbar (#67).
        NSWindow *host = doc->fullSplitWindow;
        [doc->myDrawer setParentWindow:host];
        // Opening the drawer on the Preview window did not add the corner height.
        // Later checks use the offset from before that.
        CGFloat base = previewBase;
        NSDrawer *drawer = OpenDrawer(doc);
        Check(TitleBar(host) > 24 && TitleBar(host) < Band(host) - 20 &&
              fabs(drawer.leadingOffset - (base + 24)) < 0.5,
              [NSString stringWithFormat:@"the drawer starts where the rounding of the corner ends (%.1f, title bar %.1f, band %.1f)%@",
               drawer.leadingOffset, TitleBar(host), Band(host), nibName]);
        // macOS 27 and later tell the corner radius: the rounding (a continuous curve) ends at
        // 1.5 times it, where the drawer starts.
        if (@available(macOS 27.0, *)) {
            CornerProbe *probe = [[CornerProbe alloc] initWithFrame:NSMakeRect(0, NSHeight(host.contentView.bounds) - 80, 80, 80)];
            [host.contentView addSubview:probe];
            [probe invalidateCornerConfiguration];
            CGFloat radius = probe.effectiveCornerRadii.topLeft;
            [probe removeFromSuperview];
            Check(radius > 0 && fabs(1.5 * radius - (drawer.leadingOffset - base)) < 0.5,
                  [NSString stringWithFormat:@"the window's corner radius %.1f ends its rounding where the drawer starts (%.1f)%@",
                   radius, drawer.leadingOffset - base, nibName]);
        }
        // A band shorter than the rounding, as in full screen: the drawer does not go higher than it.
        if (!originalLayoutRect) {
            Method m = class_getInstanceMethod(NSWindow.class, @selector(contentLayoutRect));
            originalLayoutRect = method_setImplementation(m, (IMP)ShortLayoutRect);
            originalDrawerState = method_setImplementation(class_getInstanceMethod(NSDrawer.class, @selector(state)), (IMP)DrawerState);
        }
        for (NSNumber *band in @[@9, @21]) {
            shortBandWindow = host; shortBand = band.doubleValue;
            OpenDrawer(doc);
            Check(fabs(Band(host) - shortBand) < 0.5 && fabs(drawer.leadingOffset - (base + shortBand)) < 0.5,
                  [NSString stringWithFormat:@"with a band of %.0f the drawer starts below the band (%.1f)%@",
                   shortBand, drawer.leadingOffset, nibName]);
        }
        // A drawer left open into and out of full screen (where the band is 0) is placed again
        // when the window has gone in or out, without being opened again.
        drawerLooksOpen = drawer;
        shortBandWindow = host; shortBand = 0;
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidEnterFullScreenNotification object:host];
        Check(fabs(drawer.leadingOffset - base) < 0.5,
              [NSString stringWithFormat:@"an open drawer goes to the top in full screen (%.1f)%@", drawer.leadingOffset, nibName]);
        shortBandWindow = nil;
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidExitFullScreenNotification object:host];
        Check(fabs(drawer.leadingOffset - (base + 24)) < 0.5,
              [NSString stringWithFormat:@"out of full screen an open drawer goes back below the rounded corner (%.1f)%@", drawer.leadingOffset, nibName]);
        drawerLooksOpen = nil;
        OpenDrawer(doc);
        NSColor *edge = DrawerEdge(drawer);
        Check(edge.brightnessComponent < 0.4, [NSString stringWithFormat:@"in Dark Mode the drawer's frame is dark (%.2f)%@", edge.brightnessComponent, nibName]);
        OpenDrawer(doc);
        NSUInteger backings = 0;
        for (NSView *v in drawer.contentView.subviews) if ([NSStringFromClass(v.class) isEqual:@"TSDrawerBacking"]) backings++;
        Check(DrawerFrame(drawer).subviews.count == 1 && DrawerFrame(drawer).subviews.firstObject == drawer.contentView,
              [@"nothing is put into the drawer's own frame" stringByAppendingString:nibName]);
        Check(backings == 1, [@"opening the drawer again adds nothing more" stringByAppendingString:nibName]);

        // The combined window: both parts of the source share the area below the toolbar.
        Combine(doc);
        [doc splitWindow:nil]; Settle(doc->fullSplitWindow);
        SourceParts(doc, &upper, &lower);
        Check(fabs(upper - lower) <= 1, [NSString stringWithFormat:@"the combined window splits the source in the middle of the area below the toolbar (%.1f, %.1f)%@", upper, lower, nibName]);
        if (pictures)
            for (NSString *look in @[@"light", @"dark"]) {
                doc->fullSplitWindow.appearance = [NSAppearance appearanceNamed:[look isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
                Save(doc->fullSplitWindow, images, [NSString stringWithFormat:@"%@-after-11-one-window-split-%@", lang, look]);
            }

        // As on macOS 14 and 15: windows without a full-size content view.
        TSDocument *old = Open(YES);
        for (NSWindow *w in @[old->textWindow, old.pdfKitWindow, old->fullSplitWindow]) { w.styleMask &= ~NSWindowStyleMaskFullSizeContentView; Settle(w); }
        [old splitWindow:nil]; Settle(old->textWindow);
        SourceParts(old, &upper, &lower);
        Check(fabs(upper - lower) <= 1, [NSString stringWithFormat:@"without a full-size content view the source window splits in the middle (%.1f, %.1f)%@", upper, lower, nibName]);
        [old splitWindow:nil];
        Combine(old);
        [old splitWindow:nil]; Settle(old->fullSplitWindow);
        SourceParts(old, &upper, &lower);
        Check(fabs(upper - lower) <= 1, [NSString stringWithFormat:@"without a full-size content view the combined window splits the source in the middle (%.1f, %.1f)%@", upper, lower, nibName]);
        CGFloat oldBase = old->myDrawer.leadingOffset;
        NSDrawer *oldDrawer = OpenDrawer(old);
        Check(fabs(oldDrawer.leadingOffset - oldBase) < 0.5, [@"without a full-size content view the drawer stays where it was" stringByAppendingString:nibName]);
        Check(DrawerEdge(oldDrawer).brightnessComponent < 0.4, [@"without a full-size content view the drawer's frame is dark in Dark Mode too" stringByAppendingString:nibName]);

        // Before: the windows as they were, for the pictures.
        if (pictures) {
            TSDocument *before = Open(NO);
            NSWindow *bw = before.pdfKitWindow;
            ScrollTop(before->scrollView); [before.myPDFKitView goToFirstPage:nil]; ScrollTop(before.myPDFKitView.documentView.enclosingScrollView);
            for (NSString *look in @[@"light", @"dark"]) {
                NSAppearance *a = [NSAppearance appearanceNamed:[look isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
                before->textWindow.appearance = a; bw.appearance = a;
                Save(before->textWindow, images, [NSString stringWithFormat:@"%@-before-01-source-top-%@", lang, look]);
                Save(bw, images, [NSString stringWithFormat:@"%@-before-05-preview-top-%@", lang, look]);
            }
            [before splitWindow:nil]; Settle(before->textWindow);
            for (NSString *look in @[@"light", @"dark"]) {
                before->textWindow.appearance = [NSAppearance appearanceNamed:[look isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
                Save(before->textWindow, images, [NSString stringWithFormat:@"%@-before-03-source-split-%@", lang, look]);
            }
            [before splitWindow:nil];
            Combine(before);
            [before splitWindow:nil]; Settle(before->fullSplitWindow);
            for (NSString *look in @[@"light", @"dark"]) {
                before->fullSplitWindow.appearance = [NSAppearance appearanceNamed:[look isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
                Save(before->fullSplitWindow, images, [NSString stringWithFormat:@"%@-before-11-one-window-split-%@", lang, look]);
            }
        }
    }
    if (failures) return 1;
    printf("PASS: %d checks: document windows run under the toolbar on macOS 26 and later\n", checks);
} return 0; }
'''.replace('SPLITMETHOD', split_method)
if not args.mutation:
    verify_embedded(program, fragments)

nibs = sorted((str(p) for p in (root / 'Resources/Interfaces').glob('*.lproj/TSDocument.nib/keyedobjects*.nib')),
              key=lambda p: '/Base.lproj/' not in p)
if len(nibs) < 12:
    sys.exit(f'FAIL: only {len(nibs)} compiled TSDocument nibs')
with tempfile.TemporaryDirectory(prefix='texshop-full-size-') as tmp:
    tmp = Path(tmp)
    tex = tmp / 'doc.tex'
    tex.write_text('\\documentclass{article}\\begin{document}\\section{One}' + ' '.join(['Text of the page.'] * 400)
                   + '\\section{Two}' + ' '.join(['More text.'] * 600) + '\\end{document}\n')
    pdflatex = next((p for p in ('/Applications/TeXLive/2026/bin/universal-darwin/pdflatex', '/Library/TeX/texbin/pdflatex')
                     if Path(p).exists()), 'pdflatex')
    if subprocess.run([pdflatex, '-interaction=batchmode', '-output-directory', str(tmp), str(tex)],
                      stdout=subprocess.DEVNULL, cwd=tmp).returncode:
        broken('pdflatex could not typeset the test document')
    (tmp / 'probe.m').write_text(program, encoding='latin1')
    (tmp / 'TSDocumentWindowGlass.m').write_text(text['TSDocumentWindowGlass.m'], encoding='latin1')
    (tmp / 'TSPreviewScrollerKeeper.m').write_text(text['TSPreviewScrollerKeeper.m'], encoding='latin1')
    build = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit', *include_args(root),
                            '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'TSDocumentWindowGlass.m'),
                            str(tmp / 'TSPreviewScrollerKeeper.m'),
                            '-o', str(tmp / 'probe')], capture_output=True, text=True)
    if build.returncode:
        broken('the probe did not compile: ' + build.stderr[-2000:])
    env = None
    if args.images:
        import os
        args.images.mkdir(parents=True, exist_ok=True)
        env = dict(os.environ, IMAGES=str(args.images.resolve()))
    result = subprocess.run([str(tmp / 'probe'), str(tmp / 'doc.pdf'), *nibs], capture_output=True, text=True, timeout=600, env=env)
    print(result.stdout, end='')
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode:
        print(result.stderr[-3000:])
        sys.exit('FAIL')
