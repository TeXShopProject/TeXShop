#!/usr/bin/env python3
"""Switch the parts of a split preview with the production code in a window that is never
shown (#25): the parts change places with their size, place, display format, magnification,
selection, pinned link popup and focus, and switching again gives back the first arrangement.
The toolbar's page number field shows the page of the active part and moves it (#14), as the single
window toolbar's magnification shows and sets the magnification of the active part (#101), and the
outline in the drawer shows the entry for the page of the active part, also of the second part (#25).
In a window that is not split, Switch Views changes between two views, each with its own place,
display format, magnification, selection and pinned link popup (#60)."""
from pathlib import Path
from mutation_outcome import require_failed_check
import argparse
import subprocess
import sys
import tempfile
from source_tree import include_args
from production_fragments import closing_brace, method, verify_embedded

MUTATIONS = {
    # window code
    'divider-stays': ('window', '    [splitView setPosition:start + lowerExtent ofDividerAtIndex:0];\n', ''),
    'band-counted': ('window', '    CGFloat start = splitView.isVertical ? NSMinX(splitView.bounds) : NSMinY(splitView.bounds) + TSDocumentWindowHiddenTop(splitView);\n',
                     '    CGFloat start = splitView.isVertical ? NSMinX(splitView.bounds) : NSMinY(splitView.bounds);\n'),
    'magnification-stays': ('window', '            [view setMagnification:scales[i]];\n', '            ;\n'),
    'content-width-not-fitted': ('window', '    [lowerView fitContentWidth];\n', ''),
    'format-stays': ('window', '        if (view.pageStyle != styles[i]) {', '        if (NO) {'),
    'fit-lost': ('window', '        if (autoScales[i])\n', '        if (NO)\n'),
    'selection-stays': ('window', '    [upperView setCurrentSelection:lowerSelection];\n    [lowerView setCurrentSelection:upperSelection];\n', ''),
    'popup-stays-on-screen': ('window', 'TSPopupPlace lowerPopupPlace = TSPopupPlaceOnPage(lowerView, lowerPopupFrame);', 'TSPopupPlace lowerPopupPlace = {nil, NSZeroRect};'),
    # The popups keep their places on their pages, also where the parts cannot scroll as far (#66 audit).
    'popup-moved-by-window': ('window', 'TSPopupPlace upperPopupPlace = TSPopupPlaceOnPage(upperView, upperPopupFrame);', 'TSPopupPlace upperPopupPlace = {nil, NSZeroRect};'),
    'popup-dropped': ('window', '    if (upperPopup)\n        [lowerView placePinnedLinkPreview:', '    if (NO)\n        [lowerView placePinnedLinkPreview:'),
    # A popup out of view stays at its place on its page (#66 audit).
    'popups-pulled-in': ('window', '        [active becomeActiveView];\n}', '        [active becomeActiveView];\n    [self keepPinnedLinkPreviewsInView];\n}'),
    'focus-stays': ('window', '![window makeFirstResponder:active]', 'YES'),
    'active-view-only': ('window', '        [active becomeActiveView];\n', '        self.activeView = active;\n'),
    # Unsplitting keeps the part in use and closes the popup of the part that goes away (#52).
    'unsplit-keeps-first': ('window', '    if (keepsSecondPart)\n        [self switchSplitParts];\n', ''),
    'unsplit-keeps-gone-popup': ('window', '        [(MyPDFKitView *)self.myPDFKitView2 detachPinnedLinkPreviewWithWindowFrame: NULL];\n', ''),
    'unsplit-keeps-hidden-part': ('window', '        keepsSecondPart = secondSeen && (self.activeView == secondView || ! firstSeen);\n', '        keepsSecondPart = self.activeView == secondView;\n'),
    'unsplit-keeps-hidden-first': ('window', '        keepsSecondPart = secondSeen && (self.activeView == secondView || ! firstSeen);\n', '        keepsSecondPart = secondSeen && self.activeView == secondView;\n'),
    'unsplit-sizes-swapped': ('window', 'theFrame1 = keepsSecondPart ? firstFrameBefore : [self.myPDFKitView frame];\n                theFrame2 = keepsSecondPart ? secondFrameBefore : [self.myPDFKitView2 frame];\n                // The height',
                              'theFrame1 = [self.myPDFKitView frame];\n                theFrame2 = [self.myPDFKitView2 frame];\n                // The height'),
    # view code
    'search-not-followed': ('view', '\t[self resetSearchDelegate];\n\t// The drawer', '\t// The drawer'),
    'places-not-swapped': ('window', '    TSPreviewPaneRestoreAt(upperView, lower, [upperView readableTopInWindow]);\n    TSPreviewPaneRestoreAt(lowerView, upper, [lowerView readableTopInWindow]);\n', ''),
    # The place goes from below the bands to below the bands (#83 RC6).
    'swap-at-pane-edge': ('window', '    TSPreviewPaneRestoreAt(upperView, lower, [upperView readableTopInWindow]);\n', '    TSPreviewPaneRestore(upperView, lower);\n'),
    'swap-taken-at-pane-edge': ('window', 'TSPreviewPanePlace lower = TSPreviewPaneCaptureAt(lowerView, [lowerView readableTopInWindow]);', 'TSPreviewPanePlace lower = TSPreviewPaneCapture(lowerView);'),
    'readable-top-in-band': ('view', '    return NSIsEmptyRect(seen) ? edge : NSMakePoint(edge.x, NSMaxY(seen));\n', '    return edge;\n'),
    # The page number field (#14).
    'page-count-cached': ('view', '\tNSInteger pageCount = (NSInteger)[[self document] pageCount];\n', '\tNSInteger pageCount = totalPages;\n'),
    'page-field-not-followed': ('view', '\tif (activePage)\n\t\t[self displayPageChange:', '\tif (NO)\n\t\t[self displayPageChange:'),
    'single-field-not-shared': ('view', '            scurrentPage = first->scurrentPage;\n', '            ;\n'),
    # The magnification of the single window toolbar (#101).
    'single-scale-not-shared': ('view', '            smyScale = first->smyScale;\n', '            ;\n'),
    'scale-shown-by-first-part': ('view', '\tif ([self isPartInUse]) {\n', '\tif (self == [self.myDocument topView]) {\n'),
    'split-scale-truncated': ('view', '\t[self setScaleFactor: magnification];\n\t[self scaleChanged: nil];\n', '\t[self setScaleFactor: magnification];\n\t[myScale setIntegerValue:(NSInteger)(magnification * 100.0)];\n\t[smyScale setIntegerValue:(NSInteger)(magnification * 100.0)];\n'),
    'single-scale-sets-first': ('view', '\t\t\t[part changeScale: sender];\n\t\t\treturn;\n', '\t\t\t;\n'),
    'second-not-observed': ('window', '        [(MyPDFKitView *)self.myPDFKitView2 notificationSetup];\n', ''),
    # The drawer's outline (#25).
    'outline-second-not-forwarded': ('view', '        [firstView showPageInOutline: pageNumber];\n        return;\n', '        return;\n'),
    'outline-not-on-activation': ('view', '\tif (activePage)\n\t\t[self showPageInOutline:', '\tif (NO)\n\t\t[self showPageInOutline:'),
    'outline-later-entry': ('view', '\t\tif (itemPageIndex == NSNotFound || itemPageIndex > newPageIndex)\n', '\t\tif (itemPageIndex == NSNotFound || itemPageIndex > newPageIndex + 1)\n'),
    'outline-first-of-same-page': ('view', 'itemPageIndex >= newlySelectedPageIndex)', 'itemPageIndex > newlySelectedPageIndex)'),
    'outline-kept-before-first': ('view', '\t\t[_outlineView deselectAll: nil];\n', ''),
    'outline-click-not-kept': ('view', '\t\t\tnewlySelectedRow = oldRow;\n', '\t\t\t;\n'),
    # Switch Views in a window that is not split (#60).
    # Scroll bars always shown (#83): the display mode is set again with the magnification.
    'paged-scrollers-left': ('view', '        [self settlePagedScrollers];\n        // The selection shown', '        // The selection shown'),
    'split-paged-scrollers-left': ('window', '    [upperView settlePagedScrollers];\n    [lowerView settlePagedScrollers];\n', ''),
    'layout-paged-scrollers-left': ('layout', '    [self settlePagedScrollers];\n    if (page && ', '    if (page && '),
    'size-paged-scrollers-left': ('layout', '            [self settlePagedScrollers];\n            TSPreviewPaneRestore(self, place);\n', ''),
    'size-place-not-kept': ('layout', '            TSPreviewPaneRestore(self, place);\n', ''),
    'unsplit-format-shared': ('view', '        if (pageStyle != otherViewPageStyle) {', '        if (NO) {'),
    'unsplit-magnification-shared': ('view', '            [self setMagnification:otherViewScale];\n', '            ;\n'),
    'unsplit-fit-lost': ('view', '        if (otherViewAutoScales)\n', '        if (NO)\n'),
    # The resize option set again after the magnification (which sets its own) is not; the one
    # set before the magnification stays.
    'unsplit-resize-lost': ('view', '        resizeOption = otherViewResizeOption;\n        [self settlePagedScrollers];\n', '        [self settlePagedScrollers];\n'),
    'unsplit-place-lost': ('view', '        [self setCurrentSelection:TSSelectionInDocument(otherViewSelection, self.document)];\n        TSPreviewPaneRestore(self, otherViewPlace);\n', '        [self setCurrentSelection:TSSelectionInDocument(otherViewSelection, self.document)];\n'),
    'unsplit-selection-shared': ('view', '        [self setCurrentSelection:TSSelectionInDocument(otherViewSelection, self.document)];\n', ''),
    'unsplit-popup-shared': ('view', '    TSLinkPreviewView *popup = [self detachPinnedLinkPreviewWithWindowFrame:&popupFrame];\n', '    TSLinkPreviewView *popup = nil;\n'),
    'unsplit-popup-moved': ('view', 'NSOffsetRect(otherViewPinnedLinkPreviewFrame,\n                NSMinX(viewFrame), NSMaxY(viewFrame))', 'otherViewPinnedLinkPreviewFrame'),
    'unsplit-controls-stale': ('view', '    [self scaleChanged:nil];\n    [self.myDocument updatePreviewLayoutControls];\n}\n', '}\n'),
    'unsplit-content-width-not-fitted': ('view', '            [self fitContentWidth];\n            TSPreviewPaneRestore', '            TSPreviewPaneRestore'),
    'unsplit-stale-popup-kept': ('view', '    otherViewSelection = nil;\n    [self closeOtherViewPinnedLinkPreview];\n', '    otherViewSelection = nil;\n'),
    'unsplit-stale-selection-kept': ('view', 'TSSelectionInDocument(otherViewSelection, self.document)', 'otherViewSelection'),
    'unsplit-popup-after-links-off': ('view', '        [self doKillPopup];\n        // Also the popup pinned in the other view of Switch Views (#60).\n        [self closeOtherViewPinnedLinkPreview];\n', '        [self doKillPopup];\n'),
    # Turning the pages (#81).
    'rotate-page-alone-in-two-up': ('view', '        if (index >= offset) {\n', '        if (NO) {\n'),
    'rotate-page-turns-all': ('view', '    NSIndexSet *turned = onlyCurrent ? [self pagesTurnedWithCurrentPage]', '    NSIndexSet *turned = NO ? [self pagesTurnedWithCurrentPage]'),
    'rotate-place-lost': ('view', '        TSPreviewPaneRestoreToPoint(part, place, &middle);\n', ''),
    'rotate-closes-every-popup': ('view', 'TSLinkPreviewTouchesPages(part->pinnedLinkPreview, [part pinnedLinkPreviewPlacePage], turned)', 'YES'),
    'rotate-keeps-popup-on-turned-page': ('view', 'TSLinkPreviewTouchesPages(part->pinnedLinkPreview, [part pinnedLinkPreviewPlacePage], turned)', 'NO'),
    'rotate-all-drops-single': ('view', '    [self turnPagesTo:all pages:pageTurns\n', '    [self turnPagesTo:all pages:onlyCurrent ? pageTurns : @{}\n'),
    'typeset-other-part-not-laid-out': ('view', '    if (second && second != self && second.document == document) [second layoutDocumentView];\n}\n', '}\n'),
    'typeset-not-turned': ('view', '        NSInteger turn = [self userRotationOfPageAtIndex:i];\n        if (turn) {', '        NSInteger turn = [self userRotationOfPageAtIndex:i];\n        if (NO) {'),
    'rotate-not-undoable': ('view', '    [undo registerUndoWithTarget:owner handler:^(MyPDFKitView *target) {\n        [target turnPagesTo:allBefore pages:pagesBefore actionName:actionName];\n    }];\n', ''),
    'rotate-undo-per-part': ('view', '    MyPDFKitView *owner = [self rotationOwner];\n    if (!owner->rotationUndoManager) owner->rotationUndoManager = [[NSUndoManager alloc] init];\n    return owner->rotationUndoManager;',
                             '    if (!rotationUndoManager) rotationUndoManager = [[NSUndoManager alloc] init];\n    return rotationUndoManager;'),
    'rotate-content-width-sideways-lost': ('view', '        if (fitsWidth && clip && fabs(NSMinX(clip.bounds) - sideways) > 0.01)\n', '        if (NO)\n'),
    'unsplit-popup-after-rotation': ('view', '    [owner closeOtherViewPinnedLinkPreviewOnPages:turned];\n', ''),
    'unsplit-content-width-at-other-scale': ('view', '        else {\n            // Also Fit to Content Width', '        else if (otherViewResizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH)\n            [self setAutoScales:NO];\n        else {\n            // Also Fit to Content Width'),
    'unsplit-content-width-place-before-fit': ('view', '            [self fitContentWidth];\n            TSPreviewPaneRestore(self, otherViewPlace);\n', '            [self fitContentWidth];\n'),
    'unsplit-popup-pinned-while-off-lost': ('view', '        if (otherViewPinnedLinkPreview)\n', '        if (otherViewPinnedLinkPreview && !self.skipLinks)\n'),
    # Up to 6.00 RC2 closing the window closed the popup of the other view as well (#70).
    'unsplit-popup-closed-with-window': ('view', '    // shows the window again as it was closed (#70).\n',
        '    [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification object:self.window queue:nil\n'
        '        usingBlock:^(NSNotification *notification) { [self closeOtherViewPinnedLinkPreview]; }];\n'),
    'actual-size-lost': ('view', '\t\t\t\t\t\t\t\t\t// Setting the magnification made it fixed; Actual Size stays chosen.\n\t\t\t\t\t\t\t\t\tresizeOption = NEW_PDF_ACTUAL_SIZE;\n', ''),
    'outline-kept-on-other-page': ('view', '[[self document] indexForPage: oldPage] == newlySelectedPageIndex)', '[[self document] indexForPage: oldPage] <= newPageIndex)'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
window_source = (root / 'Sources/Windows/TSPreviewWindow.m').read_text(encoding='latin1')
view_source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')
divider = root / 'Sources/Preview/TSPreviewSplitDivider.m'

def last_method(source, signature):
    # TSPreviewWindow.m keeps an older copy of mainSplitPdfKitWindow in a comment.
    start = source.rindex(signature)
    return source[start:closing_brace(source, source.index('{', start))]

window_methods = [last_method(window_source, s) for s in (
    # The split places the parts by their frames (#55).
    'static void TSPreviewPlacePartByFrame(NSView *part)',
    '- (void) mainSplitPdfKitWindow', '- (void)switchViews\n', '- (void)switchSplitParts\n', '- (void) splitPdfKitWindow:',
    '- (void) goToKitPage: sender', '- (IBAction) takeDestinationFromOutline: (id) sender')]
view_methods = [last_method(view_source, s) for s in (
    '- (void)saveLocation\n', '- (void)saveLocationAt:', '- (void)restoreLocation\n',
    # The drawer's outline (#25).
    '- (void) showPageInOutline:', '- (IBAction) takeDestinationFromOutline: (id) sender',
    '- (NSInteger) outlineView: (NSOutlineView *) outlineView numberOfChildrenOfItem:',
    '- (id) outlineView: (NSOutlineView *) outlineView child:', '- (BOOL) outlineView: (NSOutlineView *) outlineView isItemExpandable:',
    '- (id) outlineView: (NSOutlineView *) outlineView objectValueForTableColumn:', '- (NSInteger)index\n', '- (void)moveSplitToCorrectSpot:',
    '- (BOOL)hasPinnedLinkPreview\n',
    # The band under the toolbar sets the top inset of each part when it is laid out (#83 RC6).
    '- (void)layout\n',
    # Switch Views in a window that is not split (#60).
    'static PDFSelection *TSSelectionInDocument(', '- (void)switchToOtherView\n', '- (void)settlePagedScrollers\n', '- (NSPoint)readableTopInWindow\n',
    '- (void)otherViewDocumentChanged:', '- (void)closeOtherViewPinnedLinkPreview\n', '- (void) linkPopupsChanged\n',
    # Turning the pages (#81).
    'static BOOL TSLinkPreviewTouchesPages(', 'static NSInteger TSQuarterTurns(', '- (MyPDFKitView *)rotationOwner\n',
    '- (NSInteger)userRotationOfPageAtIndex:', '- (void)setRotation:(NSInteger)rotation pages:', '- (NSIndexSet *)pagesTurnedWithCurrentPage\n',
    '- (void)rotatePagesClockwise:', '- (NSUndoManager *)rotationUndoManager\n', '- (void)turnPagesTo:', '- (void)undo:(id)sender', '- (void)redo:(id)sender',
    '- (BOOL)mayUndoOrRedo:', '- (void)undoOrRedo:',
    '- (void)closeOtherViewPinnedLinkPreviewOnPages:', '- (PDFPage *)pinnedLinkPreviewCornerPage\n',
    '- (PDFPage *)pinnedLinkPreviewPlacePage\n', '- (NSInteger)previewRotation\n', '- (NSDictionary<NSNumber *, NSNumber *> *)previewPageRotations\n',
    '- (BOOL)turnsPages\n', '- (void)turnPagesOfNewDocument\n',
    '- (void) rotateClockwise:sender', '- (void) rotateCounterclockwise:sender',
    '- (void) rotatePageClockwise:sender', '- (void) rotatePageCounterclockwise:sender',
    # The magnification chosen in the Preview menu (#60 audit).
    '- (void) setupMagnificationStyle\n', '- (void)changePDFViewSizeTo: (NSInteger)newResizeOption', '- (TSLinkPreviewView *)detachPinnedLinkPreviewWithWindowFrame:',
    '- (BOOL)placePinnedLinkPreview:', '- (void)attachPinnedLinkPreview:', '- (void)keepPinnedLinkPreviewInView\n', '- (void)closePinnedLinkPreview\n', '- (void)keepPinnedLinkPreviewThroughMove\n', '- (BOOL)beginKeepingPinnedLinkPreviewOnPage\n', '- (void)endKeepingPinnedLinkPreviewOnPage:',
    # What the toolbar, the menus and the search results follow (#25 audit).
    '- (void)setMagnification: (double)magnification', '- (void) scaleChanged: (NSNotification *) notification', '- (BOOL)isPartInUse\n',
    '- (void)fixMagnificationControls\n', '- (void)fixStuff\n', '- (void)resetSearchDelegate\n',
    '- (BOOL)becomeFirstResponder\n', '- (void)becomeActiveView\n',
    # The toolbar's page number field and the views' setup when the nib is loaded and the PDF is opened (#14).
    '- (void)awakeFromNib\n', '- (void) showForSecond;', '- (void) displayPageChange:', '- (void) goToKitPageNumber:',
    '- (NSInteger) getModifiedValue:', '- (void) goToKitPage: (id)sender',
    # The magnification typed in the single window toolbar (#101).
    '- (void) changeScale: sender',
    # The page number field follows the page of the active part through these notifications.
    '- (void) notificationSetup;', '- (void) pageChanged:', '- (void) makePageChanges:')]
# The content measured for Fit to Content Width is in page coordinates and holds for any turn (#81).
for text in view_methods:
    if text.startswith(('- (void)rotatePagesClockwise:', '- (void)turnPagesTo:', '- (void)setRotation:', '- (void)turnPagesOfNewDocument')):
        assert 'TSContentWidthNoteDrawingDiverged' not in text and 'contentWidthPagesChanged' not in text, text.split('\n')[0]
fragments = [('complete method: ' + text.split('\n')[0], source, text)
             for source, texts in ((window_source, window_methods), (view_source, view_methods)) for text in texts]
window_text = '\n'.join(window_methods)
view_text = '\n'.join(view_methods)
# A new display format or magnification sets the display mode again too (#83).
layout_text = '\n'.join(last_method(view_source, m) for m in ('- (void)performPreviewLayoutChange:', '- (void)changePDFViewSizeTo:'))
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    if which == 'place':
        pass  # TSPreviewPanePlace.h, changed in a copy below
    elif which == 'layout':
        assert layout_text.count(old) == 1, args.mutation
        layout_text = layout_text.replace(old, new)
    elif which == 'window':
        assert window_text.count(old) == 1, args.mutation
        window_text = window_text.replace(old, new)
    else:
        assert view_text.count(old) == 1, args.mutation
        view_text = view_text.replace(old, new)


# The display mode is set again once the magnification is set, before the place is put back (#83).
def _settled(text, before, call, after):
    # A mutation may take out any of the three; a missing one is a wrong order, not an error.
    places = [text.find(part) for part in (before, call, after)]
    return min(places) >= 0 and places[0] < places[1] < places[2]
def _static_fail(message):
    # With a mutation, a failed check of the sources detects it, as a failed check of the probe does.
    if args.mutation:
        print(f'PASS: detected mutation {args.mutation}: {message}')
        sys.exit(0)
    sys.exit(message)
if not _settled(view_text, '[self setMagnification:otherViewScale];', '[self settlePagedScrollers];', 'TSPreviewPaneRestore(self, otherViewPlace);'):
    _static_fail('FAIL: switchToOtherView sets the display mode again after the magnification, before the place')
if not _settled(window_text, '[view setMagnification:scales[i]];', '[upperView settlePagedScrollers];\n    [lowerView settlePagedScrollers];', '    [upperView fitContentWidth];'):
    _static_fail('FAIL: switchSplitParts sets the display mode again after the magnification, before the places')
if not _settled(layout_text, '        [self setupMagnificationStyle];\n    }', '    [self settlePagedScrollers];\n    if (page && ', '[super goToDestination:destination]'):
    _static_fail('FAIL: a new display format sets the display mode again after the magnification, before the place')
if not _settled(layout_text, 'TSPreviewPaneCapture(self);', '            [self settlePagedScrollers];\n            TSPreviewPaneRestore(self, place);', '        item = [menu itemWithTag: resizeOption];'):
    _static_fail('FAIL: a new magnification sets the display mode again, keeping the place')

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewPanePlace.h"
#import "TSDocumentWindowGlass.h"
#import "TSPreviewSplitDivider.h"
#import "TSZoomSteps.h"
#import "TSMagnificationFieldWatcher.h"
#import "TSContentZoom.h"
#import "TSPreviewHorizontalPosition.h"
#import "TSAnnotationGuard.h"
#import "TSAnnotationHistory.h"
#import "TSSpreadCombine.h"
// The drawer that follows the pointer has a test of its own (run-drawer-at-screen-edge.py).
static void TSDrawerGiveKeysTo(NSView *view) { (void)view; }
// Values from globals.h.
enum { PDF_SINGLE_PAGE_STYLE = 1, PDF_TWO_PAGE_STYLE = 2, PDF_MULTI_PAGE_STYLE = 3, PDF_DOUBLE_MULTI_PAGE_STYLE = 4 };
enum { NEW_PDF_ACTUAL_SIZE = 1, NEW_PDF_FIT_TO_NONE = 2, NEW_PDF_FIT_TO_WINDOW = 3, NEW_PDF_FIT_TO_WIDTH = 4, NEW_PDF_FIT_TO_HEIGHT = 5, NEW_PDF_FIT_TO_CONTENT_WIDTH = 6 };
#define PdfMagnificationKey @"PdfMagnification"
enum { NEW_MOUSE_MODE_SCROLL = 1, NEW_MOUSE_MODE_SELECT_TEXT = 2 };
enum { MOUSE_MODE_MAG_GLASS = 2 };
// The settings are in memory only (TestAppKitIsolation.h).
#define SUD NSUserDefaults.standardUserDefaults
#define PdfMouseModeKey @"PdfMouseMode"
#define PdfKitMouseModeKey @"PdfKitMouseMode"
static NSString *MagnificationChangedNotification = @"TestMagnificationChanged";
static NSString *PreviewColorChangedNotification = @"TestPreviewColorChanged";
// Whether the document was opened with its PDF: only then the second view runs showForSecond.
static BOOL openedWithPDF = YES;
#define PDF_MAX_SCALE 2000
static NSUInteger checks;
static void check(BOOL ok, NSString *message) {
    checks++;
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
static NSEventModifierFlags flags;
static NSPoint frameTop(NSView *v);
static NSEventModifierFlags currentFlags(id s, SEL c) { return flags; }
// The split toolbar buttons are checked in run-split-toggle-option.py.
static void TSSplitToggleItemsFollowSplit(void) {}
@interface TSLinkPreviewView : NSView
@property (nonatomic) BOOL pinned;
@property (copy) BOOL (^usesHandTool)(void);
@property NSUInteger keeps;
- (void)keepInView;
- (void)rememberPlaceOnPage;
- (BOOL)returnToPlaceOnPage;
- (BOOL)returnToPlaceIfAway;
- (NSArray<PDFPage *> *)shownPages;
- (PDFPage *)awayPlaceOnPage:(NSRect *)rect;
@end
@implementation TSLinkPreviewView
- (void)showBox:(PDFDisplayBox)box {} + (CGFloat)cornerRadius { return 6; }
- (NSArray<PDFPage *> *)shownPages { return @[]; }
- (PDFPage *)awayPlaceOnPage:(NSRect *)rect { return nil; }
- (void)keepInView { self.keeps++; }
- (void)rememberPlaceOnPage {}
- (BOOL)returnToPlaceOnPage { return YES; }
- (BOOL)returnToPlaceIfAway { return NO; }
@end
@class TestDocument;
@interface TestWindow : NSWindow
@property (weak) TestDocument *myDocument;
@property BOOL firstTime, windowIsSplit, horizontal;
@property PDFView *activeView, *myPDFKitView, *myPDFKitView2;
@property NSSplitView *pdfKitSplitView;
@property (strong) NSArray<NSLayoutConstraint *> *splitViewPlacement;
@property NSEdgeInsets splitViewOutsets;
@property BOOL splitViewOutsetsTaken;
- (void) placeSplitViewForToolbar;
- (void) releaseSplitViewPlacement;
- (void) fitSplitViewToContent;
@property (strong) TSPreviewSplitDivider *previewSplitDivider;
@property (weak) NSView *foldedSplitPart;
@property (strong) NSArray<NSNumber *> *splitLengthsBeforeFold;
@property TSPreviewPanePlace firstPlaceAtDragStart, secondPlaceAtDragStart;
- (void)splitPartFolded:(NSView *)part lengthsBefore:(NSArray<NSNumber *> *)lengths;
- (void)mainSplitPdfKitWindow;
- (void)splitPdfKitWindow:(id)sender;
- (void)switchViews;
- (void)goToKitPage:(id)sender;
- (IBAction)takeDestinationFromOutline:(id)sender;
@end
#define TSPreviewWindow TestWindow
@interface TestDocument : NSObject
@property (weak) TestWindow *window;
@property NSInteger numberingCorrection;
@property NSInteger layoutUpdates;
- (id)myPDFKitView;
- (id)myPDFKitView2;
- (NSWindow *)pagenumberPanel;
- (void)annotationPartWillCollapse:(id)view;
- (void)annotationPartsWillSwitch;
- (void)keepPendingAnnotationText;
- (void)annotationTextMayHaveChanged;
@end
@implementation TestDocument
- (void)annotationPartWillCollapse:(id)view {}
- (void)annotationPartsWillSwitch {}
- (void)keepPendingAnnotationText {}
- (void)annotationTextMayHaveChanged {}
- (id)topView { return self.window.myPDFKitView; }
- (id)myPDFKitView { return self.window.myPDFKitView; }
- (id)myPDFKitView2 { return self.window.myPDFKitView2; }
- (NSWindow *)pagenumberPanel { return nil; }
- (NSWindow *)magnificationPanel { return nil; }
- (void)updatePreviewLayoutControls { self.layoutUpdates++; }
@end
@interface MyPDFKitView : PDFView {
    TSPreviewPanePlace splitPlace;
    NSInteger pageStyle, firstPageStyle, resizeOption, mouseMode, scaleMag;
    TSLinkPreviewView *linkPreview;
    TSLinkPreviewView *pinnedLinkPreview;
    BOOL keepsPinnedLinkPreviewOnPage;
    __weak TSLinkPreviewView *movingPinnedLinkPreview;
    BOOL pinnedLinkPreviewMovePending;
    NSUInteger pinnedLinkPreviewMoveCount;
    // The toolbar's magnification field and stepper and the search results, shared by both parts.
    NSTextField *myScale, *smyScale, *myScale1;
    NSStepper *myStepper, *smyStepper, *myStepper1;
    NSTableView *_searchTable;
    // The toolbar's page number fields: the Preview window's and the single window's.
    NSTextField *currentPage0, *scurrentPage, *currentPage1;
    NSTextField *stotalPage;
    NSInteger totalPages, currentMouseMode;
    NSMatrix *mouseModeMatrix;
    NSMenu *mouseModeMenu;
    NSOutlineView *_outlineView;
    TSPreviewPanePlace otherViewPlace;
    NSInteger otherViewPageStyle, otherViewFirstPageStyle, otherViewResizeOption;
    BOOL otherViewAutoScales;
    CGFloat otherViewScale;
    PDFSelection *otherViewSelection;
    TSLinkPreviewView *otherViewPinnedLinkPreview;
    __weak PDFPage *otherViewPinnedLinkPreviewPage;
    NSRect otherViewPinnedLinkPreviewFrame;
    NSInteger totalRotation;
    NSMutableDictionary<NSNumber *, NSNumber *> *pageRotations;
    NSUndoManager *rotationUndoManager;
}
@property NSArray *sourceFiles;
@property PDFOutline *outline;
@property (weak) TestWindow *myPDFWindow;
@property (weak) TestDocument *myDocument;
@property BOOL locationSaved, verticalSplitSaved, horizontalSplitSaved;
@property double horizontalHeight1, horizontalHeight2, verticalWidth1, verticalWidth2;
@property NSInteger handlingLink;
@property BOOL globalLongTerm;
@property BOOL oldUsed, skipLinks;
@property (readonly) TSLinkPreviewView *preview;
@property NSInteger contentWidthFits;
// The magnification Fit to Content Width finds for the width the view has now, if set.
@property CGFloat contentWidthScale;
// The place sideways Fit to Content Width sets, if it sets one.
@property CGFloat contentWidthSideways;
@property BOOL setsContentWidthSideways;
- (void)fitContentWidth;
- (void)switchToOtherView;
- (void)settlePagedScrollers;
- (void)closeOtherViewPinnedLinkPreview;
- (void)changePDFViewSizeTo:(NSInteger)option;
- (void)linkPopupsChanged;
- (void)rotateClockwise:(id)sender;
- (void)rotateCounterclockwise:(id)sender;
- (void)rotatePageClockwise:(id)sender;
- (void)rotatePageCounterclockwise:(id)sender;
- (NSInteger)previewRotation;
- (NSDictionary<NSNumber *, NSNumber *> *)previewPageRotations;
- (NSUndoManager *)rotationUndoManager;
- (void)undo:(id)sender;
- (void)redo:(id)sender;
- (BOOL)mayUndoOrRedo:(BOOL)redo;
- (BOOL)annotationDragUnderway;
- (void)undoOrRedo:(BOOL)redo;
- (void)turnPagesOfNewDocument;
- (void)moveSplitToCorrectSpot:(NSInteger)index;
- (void)saveLocation;
- (void)saveLocationAt:(TSPreviewPanePlace)place;
- (void)restoreLocation;
@end
@implementation MyPDFKitView
// The state kept for the next launch of TeXShop has its own test, run-preview-restore-state.py.
- (void)previewStateChanged {}
// Annotations are not dragged here; Undo and Redo of the annotations have their own test, run-annotation-undo.py.
- (BOOL)annotationDragUnderway { return NO; }
- (TSLinkPreviewView *)preview { return pinnedLinkPreview ?: linkPreview; }
- (NSInteger)pageStyle { return pageStyle; }
- (NSInteger)firstPageStyle { return firstPageStyle; }
- (NSInteger)resizeOption { return resizeOption; }
- (void)setPageStyle:(NSInteger)s { pageStyle = s; }
- (void)setFirstPageStyle:(NSInteger)s { firstPageStyle = s; }
- (void)setResizeOption:(NSInteger)s { resizeOption = s; }
- (double)magnification { return self.scaleFactor; }
- (void)useScaleField:(NSTextField *)field stepper:(NSStepper *)stepper searchTable:(NSTableView *)table {
    myScale = field; myStepper = stepper; _searchTable = table;
}
// As the nib connects them: the single window's page field only to the first view.
- (void)usePageField:(NSTextField *)field singleWindowField:(NSTextField *)single {
    currentPage0 = field; scurrentPage = single;
}
// As the nib connects it: the single window's magnification only to the first view (#101).
- (void)useSingleWindowScaleField:(NSTextField *)single { smyScale = single; }
// As the nib connects it: the drawer's outline only to the first view.
- (void)useOutlineView:(NSOutlineView *)outlineView { _outlineView = outlineView; }
- (NSString *)romanStringValue:(NSInteger)n { return @"i"; }
- (void)previewZoomBoundsChanged:(NSNotification *)notification {}
- (void)previewLiveMagnify:(NSNotification *)notification {}
- (void)changeMagnification:(NSNotification *)notification {}
- (void)previewBackgroundChange:(NSNotification *)notification {}
- (void)initializeDisplay {}
// As in MyPDFKitView, cleaning up the marquee closes a popup that is not kept.
- (void)cleanupMarquee:(BOOL)terminate { [self doKillPopup]; }
- (void)setupPageStyle {
    PDFDisplayMode modes[] = {kPDFDisplaySinglePageContinuous, kPDFDisplaySinglePage, kPDFDisplayTwoUp,
                              kPDFDisplaySinglePageContinuous, kPDFDisplayTwoUpContinuous};
    [self setDisplayMode:modes[pageStyle >= 1 && pageStyle <= 4 ? pageStyle : 0]];
    [self setDisplaysPageBreaks:pageStyle != PDF_SINGLE_PAGE_STYLE];
}
// Fit to Content Width (run-fit-content-width.py): counted here, as it fits the part at its new size.
- (void)fitContentWidth {
    if (resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH) return;
    self.contentWidthFits++;
    if (self.contentWidthScale > 0) [super setScaleFactor:self.contentWidthScale];
    // The place sideways it sets, if set.
    if (self.setsContentWidthSideways) TSPreviewScrollHorizontally(self.documentView.enclosingScrollView, self.contentWidthSideways);
}
- (void)centreContentRowLater {}
// As in MyPDFKitView, setting a magnification makes it fixed, except while it only stays for
// Fit to Content Width.
- (void)setScaleFactor:(CGFloat)scale {
    BOOL keep = resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH && fabs(scale - self.scaleFactor) < 1e-6;
    [super setScaleFactor:scale];
    if (!keep) resizeOption = NEW_PDF_FIT_TO_NONE;
}
- (void)cleanupMarqueeKeepingPinnedLinkPreview {}
- (void)observeLinkPreviewEvents {}
- (void)killTransientLinkPreview { [linkPreview removeFromSuperview]; linkPreview = nil; self.handlingLink = 0; }
- (void)doKillPopup { [pinnedLinkPreview removeFromSuperview]; pinnedLinkPreview = nil; [self killTransientLinkPreview]; }
// Whether some of the pinned popup can be seen in this part, below the toolbar.
- (BOOL)pinnedLinkPreviewIsSeen {
    if (![self hasPinnedLinkPreview]) return NO;
    NSView *documentView = pinnedLinkPreview.superview;
    return NSIntersectsRect(pinnedLinkPreview.frame, TSDocumentWindowRectBelowToolbar(documentView, documentView.visibleRect));
}
- (void)pin:(NSRect)windowFrame {
    TSLinkPreviewView *p = [[TSLinkPreviewView alloc] initWithFrame:NSZeroRect];
    [self attachPinnedLinkPreview:p windowFrame:windowFrame];
}
- (BOOL)acceptsFirstResponder { return YES; }
// The copy for the bottom part of a first split (#66) is checked in run-pinned-link-preview.py.
- (void)showCopyOfPinnedLinkPreviewOfView:(MyPDFKitView *)other {}
VIEWMETHODS
@end
@implementation TestWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)keepPinnedLinkPreviewsInView {
    [(MyPDFKitView *)self.myPDFKitView keepPinnedLinkPreviewInView];
    [(MyPDFKitView *)self.myPDFKitView2 keepPinnedLinkPreviewInView];
}
WINDOWMETHODS
PLACEMENTMETHODS
@end

// The top left corner of a part, which is not the top edge of its place under the toolbar.
static NSPoint frameTop(NSView *v) { NSRect r = [v convertRect:v.bounds toView:nil]; return NSMakePoint(NSMinX(r), NSMaxY(r)); }
// The window's content runs under its toolbar, as the Preview window's on macOS 26 and later.
@interface GlassToolbar : NSObject <NSToolbarDelegate> @end
@implementation GlassToolbar
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"item"]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"item"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = @"Item"; item.image = [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
    return item;
}
@end
static GlassToolbar *glassToolbar;
static BOOL underToolbar;
static void runUnderToolbar(NSWindow *window) {
    if (!glassToolbar) glassToolbar = [GlassToolbar new];
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"glass"];
    toolbar.delegate = glassToolbar; window.toolbar = toolbar;
    window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    [window layoutIfNeeded];
}
static void settle(NSWindow *w) {
    for (int i = 0; i < 4; i++) {
        [w layoutIfNeeded];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
}
static CGFloat distanceFromTop(PDFView *v, TSPreviewPanePlace place) {
    NSScrollView *scroll = v.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    PDFPage *page = [v.document pageAtIndex:place.pageIndex];
    if (v.displayMode == kPDFDisplaySinglePage && v.currentPage != page) return 1e9;
    NSPoint point = [clip convertPoint:[v convertPoint:place.pagePoint fromPage:page] fromView:v];
    NSRect b = clip.bounds;
    CGFloat d = clip.isFlipped ? point.y - NSMinY(b) : NSMaxY(b) - point.y;
    return d * scroll.magnification;
}
static TSPreviewPanePlace topOf(PDFView *v) { return TSPreviewPaneCapture(v); }
static void scrollTo(PDFView *v, NSUInteger pageIndex, CGFloat y) {
    [v goToRect:NSMakeRect(100, y, 1, 1) onPage:[v.document pageAtIndex:pageIndex]];
}
static BOOL near(CGFloat d) { return fabs(d) < 0.01; }
static BOOL sameRect(NSRect a, NSRect b) {
    return near(NSMinX(a) - NSMinX(b)) && near(NSMinY(a) - NSMinY(b)) && near(NSWidth(a) - NSWidth(b)) && near(NSHeight(a) - NSHeight(b));
}
static NSRect inWindow(NSView *v) { return [v convertRect:v.bounds toView:nil]; }
static NSRect popupInWindow(MyPDFKitView *v) { return v.preview ? [v.preview.superview convertRect:v.preview.frame toView:nil] : NSZeroRect; }
// The popup's place relative to the top left corner of its part.
static NSPoint popupOffset(MyPDFKitView *v) {
    NSRect p = popupInWindow(v), f = inWindow(v);
    return NSMakePoint(NSMinX(p) - NSMinX(f), NSMaxY(f) - NSMaxY(p));
}
static NSString *selectionText(PDFView *v) { return v.currentSelection.string ?: @""; }

typedef struct {
    TestWindow *window; MyPDFKitView *upper, *lower;
    TestDocument *document; NSTextField *scaleField; NSTableView *searchTable; NSSearchField *searchField;
    NSTextField *pageField, *singlePageField, *singleScaleField;
} Preview;
static Preview makePreview(PDFDocument *doc, BOOL sideBySide) {
    TestWindow *w = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 900)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    if (underToolbar) runUnderToolbar(w);
    NSSplitView *sv = [[NSSplitView alloc] initWithFrame:w.contentView.bounds];
    sv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [w.contentView addSubview:sv];
    MyPDFKitView *a = [[MyPDFKitView alloc] initWithFrame:sv.bounds], *b = [[MyPDFKitView alloc] initWithFrame:sv.bounds];
    for (MyPDFKitView *v in @[a, b]) {
        v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        v.autoresizesSubviews = NO; v.wantsLayer = YES;
        [v setPageStyle:PDF_MULTI_PAGE_STYLE];
        [v setResizeOption:NEW_PDF_FIT_TO_NONE];
    }
    [sv addSubview:a];
    w.pdfKitSplitView = sv; w.myPDFKitView = a; w.myPDFKitView2 = b; w.activeView = a;
    w.firstTime = YES;
    TestDocument *document = [TestDocument new]; document.window = w;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    NSStepper *stepper = [NSStepper new]; stepper.maxValue = 1000;
    NSTableView *table = [NSTableView new];
    // The search field of the drawer, which can have the focus instead of either part.
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    [w.contentView addSubview:search];
    // The page number fields of the Preview window's and of the single window's toolbar.
    NSTextField *pageField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    NSTextField *singlePageField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    [w.contentView addSubview:pageField];
    // The magnification field of the single window's toolbar (#101).
    NSTextField *singleScaleField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    [w.contentView addSubview:singleScaleField];
    for (MyPDFKitView *v in @[a, b]) {
        v.myPDFWindow = w; v.myDocument = document;
        [v useScaleField:field stepper:stepper searchTable:table];
        [v usePageField:pageField singleWindowField:v == a ? singlePageField : nil];
        [v useSingleWindowScaleField:v == a ? singleScaleField : nil];
        [NSNotificationCenter.defaultCenter addObserver:v selector:@selector(scaleChanged:) name:PDFViewScaleChangedNotification object:v];
    }
    [a awakeFromNib]; [b awakeFromNib];
    // Opening the PDF: the second view counts the pages before it has the PDF.
    a.document = doc; [a setupPageStyle]; [a setupMagnificationStyle];
    if (openedWithPDF) [b showForSecond];
    settle(w);
    flags = sideBySide ? NSEventModifierFlagOption : 0; [w splitPdfKitWindow:nil]; flags = 0;
    settle(w);
    return (Preview){w, a, b, document, field, table, search, pageField, singlePageField, singleScaleField};
}

// The place of a part's pinned popup: the page under its upper left corner and the corner on it.
typedef struct { NSInteger page; NSPoint corner; } PopupPlace;
static PopupPlace popupOnPage(MyPDFKitView *v) {
    if (!v.preview) return (PopupPlace){-1, NSZeroPoint};
    NSRect f = [v convertRect:v.preview.frame fromView:v.preview.superview];
    NSPoint c = NSMakePoint(NSMinX(f), v.isFlipped ? NSMinY(f) : NSMaxY(f));
    PDFPage *page = [v pageForPoint:c nearest:YES];
    return (PopupPlace){(NSInteger)[v.document indexForPage:page], [v convertPoint:c toPage:page]};
}
static BOOL samePlace(PopupPlace a, PopupPlace b) {
    return a.page == b.page && fabs(a.corner.x - b.corner.x) < 0.05 && fabs(a.corner.y - b.corner.y) < 0.05;
}
typedef struct {
    PopupPlace upperPopupPlace, lowerPopupPlace;
    NSRect upperFrame, lowerFrame, upperPopup, lowerPopup;
    TSPreviewPanePlace upperPlace, lowerPlace;
    NSInteger upperStyle, lowerStyle, upperResize, lowerResize;
    BOOL upperAuto, lowerAuto;
    CGFloat upperScale, lowerScale;
    __unsafe_unretained NSString *upperSelection, *lowerSelection;
    __unsafe_unretained TSLinkPreviewView *upperPreview, *lowerPreview;
    __unsafe_unretained NSResponder *responder;
    __unsafe_unretained PDFView *active;
} State;
static State stateOf(Preview p) {
    return (State){popupOnPage(p.upper), popupOnPage(p.lower), inWindow(p.upper), inWindow(p.lower), popupInWindow(p.upper), popupInWindow(p.lower),
        topOf(p.upper), topOf(p.lower), p.upper.pageStyle, p.lower.pageStyle, p.upper.resizeOption, p.lower.resizeOption,
        p.upper.autoScales, p.lower.autoScales, p.upper.scaleFactor, p.lower.scaleFactor,
        selectionText(p.upper), selectionText(p.lower), p.upper.preview, p.lower.preview,
        p.window.firstResponder, p.window.activeView};
}
static NSString *describe(NSString *name, NSString *what) { return [NSString stringWithFormat:@"%@: %@", name, what]; }
// The toolbar's magnification and the search results work with the active part.
static void checkControls(Preview p, NSString *name) {
    PDFView *active = p.window.activeView;
    check(p.scaleField.integerValue == lround(active.scaleFactor * 100),
          describe(name, [NSString stringWithFormat:@"the magnification field shows the active part (%ld for %.0f)",
                          (long)p.scaleField.integerValue, active.scaleFactor * 100]));
    check(p.singleScaleField.integerValue == lround(active.scaleFactor * 100),
          describe(name, [NSString stringWithFormat:@"the single window's magnification shows the active part (%ld for %.0f)",
                          (long)p.singleScaleField.integerValue, active.scaleFactor * 100]));
    check(p.searchTable.delegate == (id)active, describe(name, @"the search results work with the active part"));
    NSInteger page = (NSInteger)[active.document indexForPage:active.currentPage] + 1;
    check(p.pageField.integerValue == page && p.singlePageField.integerValue == page,
          describe(name, [NSString stringWithFormat:@"the page number fields show the active part (%ld, %ld for %ld)",
                          (long)p.pageField.integerValue, (long)p.singlePageField.integerValue, (long)page]));
}
static NSInteger pageOf(PDFView *v) { return (NSInteger)[v.document indexForPage:v.currentPage] + 1; }
// Typing a page number in the toolbar and pressing Return, after clicking in the field.
static void enterPage(Preview p, NSTextField *field, NSString *text) {
    check([p.window makeFirstResponder:field], @"the page number field takes the focus");
    field.stringValue = text;
    [p.window goToKitPage:field];
    settle(p.window);
}

// After a switch each view holds what the other part had; `s` is the state before it.
static void checkSwitched(Preview p, State s, NSString *name, BOOL fixedScales) {
    BOOL side = p.window.pdfKitSplitView.isVertical;
    CGFloat (^extent)(NSRect) = ^CGFloat(NSRect r) { return side ? NSWidth(r) : NSHeight(r); };
    NSRect u = inWindow(p.upper), l = inWindow(p.lower);
    check(near(extent(u) - extent(s.lowerFrame)) && near(extent(l) - extent(s.upperFrame)),
          describe(name, [NSString stringWithFormat:@"the parts change sizes (%.1f, %.1f for %.1f, %.1f)", extent(u), extent(l), extent(s.lowerFrame), extent(s.upperFrame)]));
    check(side ? near(NSMinX(u) - NSMinX(s.upperFrame)) && near(NSMaxX(l) - NSMaxX(s.lowerFrame))
               : near(NSMaxY(u) - NSMaxY(s.upperFrame)) && near(NSMinY(l) - NSMinY(s.lowerFrame)),
          describe(name, @"the first view stays at the top (or left) and the divider moves"));
    check(p.upper.pageStyle == s.lowerStyle && p.lower.pageStyle == s.upperStyle, describe(name, @"the display formats change places"));
    check(p.upper.resizeOption == s.lowerResize && p.lower.resizeOption == s.upperResize, describe(name, @"the magnification settings change places"));
    check(p.upper.autoScales == s.lowerAuto && p.lower.autoScales == s.upperAuto, describe(name, @"fitting to the window changes places"));
    if (fixedScales)
        check(near(p.upper.scaleFactor - s.lowerScale) && near(p.lower.scaleFactor - s.upperScale),
              describe(name, [NSString stringWithFormat:@"the magnifications change places (%.3f, %.3f)", p.upper.scaleFactor, p.lower.scaleFactor]));
    else
        check(fabs(p.upper.scaleFactor - s.lowerScale) < 0.005 && fabs(p.lower.scaleFactor - s.upperScale) < 0.005,
              describe(name, [NSString stringWithFormat:@"a magnification that fits the window is the same in the other place (%.4f for %.4f, %.4f for %.4f)",
                              p.upper.scaleFactor, s.lowerScale, p.lower.scaleFactor, s.upperScale]));
    check(near(distanceFromTop(p.upper, s.lowerPlace)) && near(distanceFromTop(p.lower, s.upperPlace)),
          describe(name, [NSString stringWithFormat:@"the places at the top edges change places (%.2f, %.2f)",
                          distanceFromTop(p.upper, s.lowerPlace), distanceFromTop(p.lower, s.upperPlace)]));
    check([selectionText(p.upper) isEqualToString:s.lowerSelection] && [selectionText(p.lower) isEqualToString:s.upperSelection],
          describe(name, @"the selections change places"));
    check(p.upper.preview == s.lowerPreview && p.lower.preview == s.upperPreview, describe(name, @"the pinned popups change places"));
    check((!s.lowerPreview || (p.upper.preview.pinned && p.upper.hasPinnedLinkPreview)) &&
          (!s.upperPreview || (p.lower.preview.pinned && p.lower.hasPinnedLinkPreview)),
          describe(name, @"the moved popups stay pinned"));
    // Each popup stays at its place on its page (#66).
    if (s.lowerPreview) {
        PopupPlace q = popupOnPage(p.upper);
        check(samePlace(q, s.lowerPopupPlace) && near(NSWidth(popupInWindow(p.upper)) - NSWidth(s.lowerPopup)) &&
              near(NSHeight(popupInWindow(p.upper)) - NSHeight(s.lowerPopup)),
              describe(name, [NSString stringWithFormat:@"the popup of the second part keeps its place on its page (%ld: %.2f,%.2f for %ld: %.2f,%.2f)",
                              (long)q.page, q.corner.x, q.corner.y, (long)s.lowerPopupPlace.page, s.lowerPopupPlace.corner.x, s.lowerPopupPlace.corner.y]));
    }
    if (s.upperPreview) {
        PopupPlace q = popupOnPage(p.lower);
        check(samePlace(q, s.upperPopupPlace),
              describe(name, [NSString stringWithFormat:@"the popup of the first part keeps its place on its page (%ld: %.2f,%.2f for %ld: %.2f,%.2f)",
                              (long)q.page, q.corner.x, q.corner.y, (long)s.upperPopupPlace.page, s.upperPopupPlace.corner.x, s.upperPopupPlace.corner.y]));
    }
}
// After switching twice everything is as before.
static void checkSame(Preview p, State s, NSString *name) {
    State t = stateOf(p);
    check(sameRect(t.upperFrame, s.upperFrame) && sameRect(t.lowerFrame, s.lowerFrame), describe(name, @"the divider is back"));
    check(t.upperStyle == s.upperStyle && t.lowerStyle == s.lowerStyle && t.upperResize == s.upperResize && t.lowerResize == s.lowerResize &&
          t.upperAuto == s.upperAuto && t.lowerAuto == s.lowerAuto, describe(name, @"the display formats and magnifications are back"));
    check(fabs(t.upperScale - s.upperScale) < 0.005 && fabs(t.lowerScale - s.lowerScale) < 0.005, describe(name, @"the magnifications are back"));
    check(near(distanceFromTop(p.upper, s.upperPlace)) && near(distanceFromTop(p.lower, s.lowerPlace)), describe(name, @"the places are back"));
    check([t.upperSelection isEqualToString:s.upperSelection] && [t.lowerSelection isEqualToString:s.lowerSelection], describe(name, @"the selections are back"));
    check(t.upperPreview == s.upperPreview && t.lowerPreview == s.lowerPreview &&
          (!s.upperPreview || (samePlace(t.upperPopupPlace, s.upperPopupPlace) && near(NSWidth(t.upperPopup) - NSWidth(s.upperPopup)) && near(NSHeight(t.upperPopup) - NSHeight(s.upperPopup)))) &&
          (!s.lowerPreview || (samePlace(t.lowerPopupPlace, s.lowerPopupPlace) && near(NSWidth(t.lowerPopup) - NSWidth(s.lowerPopup)) && near(NSHeight(t.lowerPopup) - NSHeight(s.lowerPopup)))),
          describe(name, [NSString stringWithFormat:@"the popups are back at their places on their pages (%.2f,%.2f for %.2f,%.2f; %.2f,%.2f for %.2f,%.2f)",
                          t.upperPopupPlace.corner.x, t.upperPopupPlace.corner.y, s.upperPopupPlace.corner.x, s.upperPopupPlace.corner.y,
                          t.lowerPopupPlace.corner.x, t.lowerPopupPlace.corner.y, s.lowerPopupPlace.corner.x, s.lowerPopupPlace.corner.y]));
    check(t.responder == s.responder && t.active == s.active, describe(name, @"the focus is back"));
}

// The outline in the drawer (#25), with entries at these pages (zero-based); B and D have
// children on their own pages.
static NSString *selectedEntry(NSOutlineView *ov) {
    return ov.selectedRow < 0 ? @"none" : [(PDFOutline *)[ov itemAtRow:ov.selectedRow] label];
}
// The entry for a page: the first one that starts on it, or else the last one before it;
// an entry already marked stays marked if it starts on the same page as that entry.
static NSInteger entryPage(NSString *label) {
    NSDictionary *pages = @{@"A": @1, @"B": @3, @"B.1": @3, @"B.2": @4, @"C": @6, @"D": @8, @"D.1": @8};
    return pages[label] ? [pages[label] integerValue] : -1;
}
static NSString *entryFor(NSInteger pageIndex, NSString *marked) {
    NSString *entries[] = {@"none", @"A", @"A", @"B", @"B.2", @"B.2", @"C", @"C", @"D", @"D.1"};
    NSString *entry = entries[MIN(pageIndex, 9)];
    return entryPage(marked) >= 0 && entryPage(marked) == entryPage(entry) ? marked : entry;
}
static PDFOutline *entry(PDFDocument *doc, PDFOutline *parent, NSString *label, NSUInteger pageIndex) {
    PDFOutline *o = [PDFOutline new];
    o.label = label;
    PDFPage *page = [doc pageAtIndex:pageIndex];
    o.destination = [[PDFDestination alloc] initWithPage:page atPoint:NSMakePoint(0, NSMaxY([page boundsForBox:kPDFDisplayBoxMediaBox]))];
    [parent insertChild:o atIndex:parent.numberOfChildren];
    return o;
}
static NSOutlineView *attachOutline(Preview p) {
    PDFDocument *doc = p.upper.document;
    PDFOutline *root = [PDFOutline new];
    entry(doc, root, @"A", 1);
    PDFOutline *b = entry(doc, root, @"B", 3);
    entry(doc, b, @"B.1", 3); entry(doc, b, @"B.2", 4);
    entry(doc, root, @"C", 6);
    PDFOutline *d = entry(doc, root, @"D", 8);
    entry(doc, d, @"D.1", 8);
    p.upper.outline = root;
    // The first view observes its page changes once it shows the PDF, as when the document is opened.
    [p.upper notificationSetup];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
    NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:scroll.bounds];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"label"];
    [ov addTableColumn:column]; ov.outlineTableColumn = column;
    ov.dataSource = (id<NSOutlineViewDataSource>)p.upper;
    ov.target = p.window; ov.action = @selector(takeDestinationFromOutline:);
    scroll.documentView = ov;
    [p.window.contentView addSubview:scroll];
    [p.upper useOutlineView:ov];
    [ov reloadData];
    [ov expandItem:b]; [ov expandItem:d];
    check(ov.numberOfRows == 7, @"outline: all entries are shown");
    return ov;
}
static void scrollToTop(PDFView *v, NSUInteger pageIndex) { [v goToPage:[v.document pageAtIndex:pageIndex]]; }
// `marked` is the entry that was marked before the active part moved.
static void checkOutline(Preview p, NSOutlineView *ov, NSString *name, NSString *marked) {
    PDFView *active = p.window.activeView;
    NSInteger page = (NSInteger)[active.document indexForPage:active.currentPage];
    NSString *expected = entryFor(page, marked);
    check([selectedEntry(ov) isEqualToString:expected],
          describe(name, [NSString stringWithFormat:@"the outline shows the entry for the page of the active part (%@ for page %ld, %@)",
                          selectedEntry(ov), (long)page + 1, expected]));
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [SUD registerDefaults:@{PdfMagnificationKey: @1.0}];
    [NSApplication sharedApplication];
    method_setImplementation(class_getClassMethod(NSEvent.class, @selector(modifierFlags)), (IMP)currentFlags);
    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]]];
    check(doc.pageCount >= 6, @"test document has pages");
    for (NSNumber *sideBySide in @[@NO, @YES]) {
        NSString *name = sideBySide.boolValue ? @"side by side" : @"top and bottom";
        Preview p = makePreview(doc, sideBySide.boolValue);
        NSSplitView *sv = p.window.pdfKitSplitView;
        check(p.window.windowIsSplit && sv.isVertical == sideBySide.boolValue, describe(name, @"the window is split"));
        // The user moves the divider and sets up the second part differently.
        CGFloat whole = sideBySide.boolValue ? NSWidth(sv.bounds) : NSHeight(sv.bounds);
        [sv setPosition:round(whole * 0.62) ofDividerAtIndex:0]; settle(p.window);
        [p.lower setPageStyle:PDF_SINGLE_PAGE_STYLE]; [p.lower setupPageStyle];
        [p.lower setMagnification:1.5];
        [p.upper setMagnification:0.8];
        scrollTo(p.upper, 1, 500); scrollTo(p.lower, 4, 600); settle(p.window);
        p.upper.currentSelection = [[doc pageAtIndex:1] selectionForRange:NSMakeRange(0, 30)];
        p.lower.currentSelection = [[doc pageAtIndex:4] selectionForRange:NSMakeRange(40, 25)];
        NSRect u = inWindow(p.upper), l = inWindow(p.lower);
        [p.upper pin:NSMakeRect(NSMinX(u) + 30, NSMaxY(u) - 170, 180, 120)];
        [p.lower pin:NSMakeRect(NSMinX(l) + 60, NSMaxY(l) - 140, 150, 100)];
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        check(p.window.activeView == p.lower, describe(name, @"the second part is active"));
        State before = stateOf(p);
        check(!near(before.upperScale - before.lowerScale) && before.upperStyle != before.lowerStyle && before.upperPreview && before.lowerPreview &&
              before.upperSelection.length && before.lowerSelection.length && !near(NSHeight(before.upperFrame) - NSHeight(before.lowerFrame)) == !sideBySide.boolValue,
              describe(name, @"the parts differ before switching"));

        [p.window switchViews]; settle(p.window);
        checkSwitched(p, before, [name stringByAppendingString:@", first switch"], YES);
        check(p.window.firstResponder == p.upper && p.window.activeView == p.upper, describe(name, @"the active part stays active at its new place"));
        checkControls(p, [name stringByAppendingString:@", first switch"]);
        [p.window switchViews]; settle(p.window);
        checkSame(p, before, [name stringByAppendingString:@", second switch"]);
        checkControls(p, [name stringByAppendingString:@", second switch"]);
        for (int i = 0; i < 4; i++) { [p.window switchViews]; settle(p.window); }
        checkSame(p, before, [name stringByAppendingString:@", six switches"]);

        // A popup out of view, as the copy in the bottom part of a first split (#66), stays at
        // its place on its page; switching twice gives it back. No popup is brought into view.
        {
            TSLinkPreviewView *seen = p.upper.preview;
            [p.lower doKillPopup];
            NSRect r = inWindow(p.lower);
            [p.lower pin:NSMakeRect(NSMinX(r) + 60, NSMaxY(r) + 300, 150, 100)]; settle(p.window);
            TSLinkPreviewView *away = p.lower.preview;
            check(away && !p.lower.pinnedLinkPreviewIsSeen && p.upper.pinnedLinkPreviewIsSeen, describe(name, @"one popup out of view, one in view"));
            State awayBefore = stateOf(p);
            away.keeps = 0; seen.keeps = 0;
            [p.window switchViews]; settle(p.window);
            checkSwitched(p, awayBefore, [name stringByAppendingString:@", popup out of view"], YES);
            check(away.keeps == 0 && !p.upper.pinnedLinkPreviewIsSeen, describe(name, @"a popup out of view is not brought into view"));
            check(seen.keeps == 0, describe(name, @"a popup in view is not moved into view either"));
            [p.window switchViews]; settle(p.window);
            checkSame(p, awayBefore, [name stringByAppendingString:@", popup out of view, second switch"]);
            check(away.keeps == 0, describe(name, @"a popup out of view is not brought into view when switching back"));
            [p.lower doKillPopup];
            r = inWindow(p.lower);
            [p.lower pin:NSMakeRect(NSMinX(r) + 60, NSMaxY(r) - 140, 150, 100)]; settle(p.window);
            before = stateOf(p);
        }

        // With the focus in the search field, the focus stays there, and the active view, the
        // magnification field and the search results follow the part, whichever part is active.
        for (MyPDFKitView *start in @[p.lower, p.upper]) {
            MyPDFKitView *other = start == p.lower ? p.upper : p.lower;
            NSString *which = [name stringByAppendingString:start == p.lower ? @", second part active" : @", first part active"];
            [start becomeActiveView];
            check([p.window makeFirstResponder:p.searchField], describe(which, @"the search field has the focus"));
            NSResponder *focus = p.window.firstResponder;
            CGFloat startScale = start.scaleFactor;
            [p.window switchViews]; settle(p.window);
            check(p.window.firstResponder == focus && p.window.activeView == other && near(other.scaleFactor - startScale),
                  describe(which, @"the focus stays in the search field and the active view follows its part"));
            checkControls(p, which);
            [p.window switchViews]; settle(p.window);
            check(p.window.firstResponder == focus && p.window.activeView == start, describe(which, @"the active view follows its part back"));
            checkControls(p, [which stringByAppendingString:@", back"]);
        }

        // Unsplitting after a switch keeps the first view, which now shows what the second part showed.
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        State switched = stateOf(p);
        [p.window switchViews]; settle(p.window);
        TSPreviewPanePlace upper = topOf(p.upper), lower = topOf(p.lower);
        [p.window splitPdfKitWindow:nil]; settle(p.window);
        check(!p.window.windowIsSplit && p.lower.superview == nil, describe(name, @"the window is unsplit"));
        check(near(distanceFromTop(p.upper, upper)) && p.upper.pageStyle == switched.lowerStyle && near(p.upper.scaleFactor - switched.lowerScale) &&
              p.upper.preview == switched.lowerPreview, describe(name, @"unsplitting keeps the part shown at the top (or left)"));
        // The popup of the part that goes away closes, rather than float over pages of the
        // part that stays (#52).
        check(switched.upperPreview.superview == nil, describe(name, @"unsplitting closes the pinned popup of the part that goes away"));
        flags = sideBySide.boolValue ? NSEventModifierFlagOption : 0; [p.window splitPdfKitWindow:nil]; flags = 0; settle(p.window);
        // The second view takes the display format of the first again, so its place is only
        // checked by page here (run-preview-split-position.py checks it exactly).
        check(near(distanceFromTop(p.upper, upper)) && [doc indexForPage:p.lower.currentPage] == lower.pageIndex,
              describe(name, @"splitting again keeps the first part and shows the page of the second part"));

        // Unsplitting while the second part is in use keeps that part: the window shows its
        // place, display format and magnification, with its pinned popup by its link, and the
        // popup of the other part closes (#52). Splitting again gives the parts their sizes back.
        [sv setPosition:round(whole * 0.62) ofDividerAtIndex:0]; settle(p.window);
        [p.upper setPageStyle:PDF_MULTI_PAGE_STYLE]; [p.upper setupPageStyle];
        [p.lower setPageStyle:PDF_SINGLE_PAGE_STYLE]; [p.lower setupPageStyle];
        [p.lower setMagnification:1.5]; [p.upper setMagnification:0.8];
        scrollTo(p.upper, 1, 500); scrollTo(p.lower, 4, 600); settle(p.window);
        if (!p.upper.hasPinnedLinkPreview) { NSRect r = inWindow(p.upper); [p.upper pin:NSMakeRect(NSMinX(r) + 30, NSMaxY(r) - 170, 180, 120)]; }
        if (!p.lower.hasPinnedLinkPreview) { NSRect r = inWindow(p.lower); [p.lower pin:NSMakeRect(NSMinX(r) + 60, NSMaxY(r) - 140, 150, 100)]; }
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        State used = stateOf(p);
        PDFPage *linkPage = [doc pageAtIndex:used.lowerPlace.pageIndex];
        NSRect (^onPage)(MyPDFKitView *) = ^NSRect(MyPDFKitView *v) {
            return [v convertRect:[v convertRect:v.preview.frame fromView:v.documentView] toPage:linkPage];
        };
        NSRect popupOnPage = onPage(p.lower);
        check(p.window.activeView == p.lower, describe(name, @"fixture: the second part is in use"));
        check(used.upperPreview && used.lowerPreview, describe(name, @"fixture: both parts have a pinned popup"));
        check(used.upperStyle != used.lowerStyle && !near(used.upperScale - used.lowerScale), describe(name, @"fixture: the parts differ"));
        [p.window splitPdfKitWindow:nil]; settle(p.window);
        NSString *kept = [name stringByAppendingString:@", second part in use"];
        check(!p.window.windowIsSplit && p.lower.superview == nil, describe(kept, @"the window is unsplit"));
        check(near(distanceFromTop(p.upper, used.lowerPlace)) && p.upper.pageStyle == used.lowerStyle &&
              near(p.upper.scaleFactor - used.lowerScale), describe(kept, @"unsplitting keeps the part in use"));
        check(p.upper.preview == used.lowerPreview && used.lowerPreview.pinned && p.upper.hasPinnedLinkPreview,
              describe(kept, @"the popup of the part in use stays pinned"));
        NSRect q = onPage(p.upper);
        check(near(NSMinX(q) - NSMinX(popupOnPage)) && near(NSMaxY(q) - NSMaxY(popupOnPage)) &&
              near(NSWidth(q) - NSWidth(popupOnPage)) && near(NSHeight(q) - NSHeight(popupOnPage)),
              describe(kept, [NSString stringWithFormat:@"the popup of the part in use stays at its place on the page (%@ for %@)",
                              NSStringFromRect(q), NSStringFromRect(popupOnPage)]));
        check(used.upperPreview.superview == nil, describe(kept, @"unsplitting closes the pinned popup of the part that goes away"));
        check(p.window.activeView == p.upper, describe(kept, @"the view that stays is active"));
        flags = sideBySide.boolValue ? NSEventModifierFlagOption : 0; [p.window splitPdfKitWindow:nil]; flags = 0; settle(p.window);
        CGFloat (^extentOf)(NSRect) = ^CGFloat(NSRect r) { return sideBySide.boolValue ? NSWidth(r) : NSHeight(r); };
        check(near(extentOf(inWindow(p.upper)) - extentOf(used.upperFrame)) && near(extentOf(inWindow(p.lower)) - extentOf(used.lowerFrame)),
              describe(kept, [NSString stringWithFormat:@"splitting again gives the parts their sizes back (%.1f, %.1f for %.1f, %.1f)",
                              extentOf(inWindow(p.upper)), extentOf(inWindow(p.lower)), extentOf(used.upperFrame), extentOf(used.lowerFrame)]));
        check([doc indexForPage:p.lower.currentPage] == used.upperPlace.pageIndex,
              describe(kept, @"splitting again shows the page of the other part in the second part"));

        // A part in use that cannot be seen, as when the divider has been dragged to the edge of
        // the window, does not stay: the part that can be seen stays with its pinned popup, and
        // the popup of the hidden part closes (#52).
        for (int hiddenFirst = 0; hiddenFirst < 2; hiddenFirst++) {
            NSString *hid = [name stringByAppendingString:hiddenFirst ? @", first part hidden and in use" : @", second part hidden and in use"];
            if (!p.window.windowIsSplit) {
                flags = sideBySide.boolValue ? NSEventModifierFlagOption : 0; [p.window splitPdfKitWindow:nil]; flags = 0; settle(p.window);
            }
            [sv setPosition:round(whole * 0.5) ofDividerAtIndex:0]; settle(p.window);
            [p.upper setPageStyle:PDF_MULTI_PAGE_STYLE]; [p.upper setupPageStyle];
            [p.lower setPageStyle:PDF_SINGLE_PAGE_STYLE]; [p.lower setupPageStyle];
            scrollTo(p.upper, 1, 500); scrollTo(p.lower, 4, 600); settle(p.window);
            if (!p.upper.hasPinnedLinkPreview) { NSRect r = inWindow(p.upper); [p.upper pin:NSMakeRect(NSMinX(r) + 30, NSMaxY(r) - 170, 180, 120)]; }
            if (!p.lower.hasPinnedLinkPreview) { NSRect r = inWindow(p.lower); [p.lower pin:NSMakeRect(NSMinX(r) + 60, NSMaxY(r) - 140, 150, 100)]; }
            MyPDFKitView *hidden = hiddenFirst ? p.upper : p.lower, *seen = hiddenFirst ? p.lower : p.upper;
            NSInteger seenPage = pageOf(seen), seenStyle = seen.pageStyle;
            TSLinkPreviewView *seenPopup = seen.preview, *hiddenPopup = hidden.preview;
            [sv setPosition:(hiddenFirst ? (sideBySide.boolValue ? NSMinX(sv.bounds) : NSMinY(sv.bounds)) : (sideBySide.boolValue ? NSMaxX(sv.bounds) : NSMaxY(sv.bounds)))
                ofDividerAtIndex:0];
            settle(p.window);
            [hidden becomeActiveView]; settle(p.window);
            check(p.window.activeView == hidden && !topOf(hidden).valid && topOf(seen).valid && seenPopup && hiddenPopup,
                  describe(hid, @"fixture: the part in use cannot be seen, the other part can, and both have a pinned popup"));
            [p.window splitPdfKitWindow:nil]; settle(p.window);
            check(!p.window.windowIsSplit && pageOf(p.upper) == seenPage && p.upper.pageStyle == seenStyle,
                  describe(hid, [NSString stringWithFormat:@"unsplitting keeps the part that can be seen (page %ld for %ld)", (long)pageOf(p.upper), (long)seenPage]));
            check(p.upper.preview == seenPopup && p.upper.hasPinnedLinkPreview && hiddenPopup.superview == nil,
                  describe(hid, @"the popup of the part that can be seen stays and the other one closes"));
        }
        [p.window close];
    }
    {   // A part that fits the page to the window keeps fitting at its new place.
        Preview p = makePreview(doc, YES);
        NSSplitView *sv = p.window.pdfKitSplitView;
        [sv setPosition:round(NSWidth(sv.bounds) * 0.35) ofDividerAtIndex:0]; settle(p.window);
        [p.upper setResizeOption:NEW_PDF_FIT_TO_WIDTH]; [p.upper setAutoScales:YES];
        [p.lower setMagnification:1.25];
        [p.lower setPageStyle:PDF_TWO_PAGE_STYLE]; [p.lower setupPageStyle];
        scrollTo(p.upper, 2, 300); scrollTo(p.lower, 3, 400); settle(p.window);
        State before = stateOf(p);
        check(before.upperAuto && !before.lowerAuto && !near(before.upperScale - 1.25), @"fit: the first part fits its width");
        [p.window switchViews]; settle(p.window);
        checkSwitched(p, before, @"fit, first switch", NO);
        [p.window switchViews]; settle(p.window);
        checkSame(p, before, @"fit, second switch");
        [p.window close];
    }
    {   // A part that fits the content to its width is fitted again at its new place, and keeps
        // that magnification instead of taking the scale it had.
        Preview p = makePreview(doc, YES);
        NSSplitView *sv = p.window.pdfKitSplitView;
        [sv setPosition:round(NSWidth(sv.bounds) * 0.35) ofDividerAtIndex:0]; settle(p.window);
        [p.upper setAutoScales:NO]; [p.upper setMagnification:0.8]; [p.upper setResizeOption:NEW_PDF_FIT_TO_CONTENT_WIDTH];
        [p.lower setMagnification:1.25];
        settle(p.window);
        p.upper.contentWidthFits = p.lower.contentWidthFits = 0;
        [p.window switchViews]; settle(p.window);
        check(p.lower.resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH && p.lower.contentWidthFits > 0 && !p.lower.autoScales,
              @"content width: the part that takes it is fitted at its new size");
        check(near(p.upper.scaleFactor - 1.25), @"content width: the other part takes the fixed magnification");
        [p.window close];
    }
    for (NSNumber *sideBySide in @[@NO, @YES]) {
        // The page number field moves the active part, also the second one, whose page count
        // was taken before it had the PDF; the other part stays where it is (#14).
        NSString *name = sideBySide.boolValue ? @"page field, side by side" : @"page field, top and bottom";
        Preview p = makePreview(doc, sideBySide.boolValue);
        scrollTo(p.upper, 1, 500); scrollTo(p.lower, 4, 600); settle(p.window);
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        checkControls(p, [name stringByAppendingString:@", second part clicked"]);
        enterPage(p, p.pageField, @"3");
        check(pageOf(p.lower) == 3 && pageOf(p.upper) == 2,
              describe(name, [NSString stringWithFormat:@"the second part goes to the page typed (%ld, first part %ld)", (long)pageOf(p.lower), (long)pageOf(p.upper)]));
        check(p.window.activeView == p.lower && p.pageField.integerValue == 3 && p.singlePageField.integerValue == 3,
              describe(name, @"the second part stays active and the fields show its page"));
        enterPage(p, p.singlePageField, [NSString stringWithFormat:@"%lu", (unsigned long)doc.pageCount + 5]);
        check(pageOf(p.lower) == (NSInteger)doc.pageCount && pageOf(p.upper) == 2,
              describe(name, @"a number past the end goes to the last page of the second part"));
        [p.window makeFirstResponder:p.upper]; settle(p.window);
        checkControls(p, [name stringByAppendingString:@", first part clicked"]);
        enterPage(p, p.pageField, @"6");
        check(pageOf(p.upper) == 6 && pageOf(p.lower) == (NSInteger)doc.pageCount,
              describe(name, @"the first part goes to the page typed and the second part stays"));
        [p.window splitPdfKitWindow:nil]; settle(p.window);
        enterPage(p, p.pageField, @"2");
        check(!p.window.windowIsSplit && pageOf(p.upper) == 2, describe(name, @"the unsplit window goes to the page typed"));
        [p.window close];
    }
    for (NSNumber *sideBySide in @[@NO, @YES]) {
        // The single window toolbar's magnification is connected only to the first part. It shows
        // the magnification of the part clicked last and a magnification typed there sets that
        // part, also the second one; the other part keeps its magnification (#101).
        NSString *name = sideBySide.boolValue ? @"single window magnification, side by side" : @"single window magnification, top and bottom";
        Preview p = makePreview(doc, sideBySide.boolValue);
        [p.upper setMagnification:0.8]; [p.lower setMagnification:1.5]; settle(p.window);
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        checkControls(p, [name stringByAppendingString:@", second part clicked"]);
        [p.window makeFirstResponder:p.upper]; settle(p.window);
        checkControls(p, [name stringByAppendingString:@", first part clicked"]);
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        p.singleScaleField.integerValue = 120;
        [p.upper changeScale:p.singleScaleField]; settle(p.window);
        check(near(p.lower.scaleFactor - 1.2) && near(p.upper.scaleFactor - 0.8),
              describe(name, [NSString stringWithFormat:@"a magnification typed sets the second part (%.2f, first part %.2f)", p.lower.scaleFactor, p.upper.scaleFactor]));
        check(p.window.activeView == p.lower, describe(name, @"the second part stays active"));
        checkControls(p, [name stringByAppendingString:@", typed for the second part"]);
        [p.window makeFirstResponder:p.upper]; settle(p.window);
        p.singleScaleField.integerValue = 90;
        [p.upper changeScale:p.singleScaleField]; settle(p.window);
        check(near(p.upper.scaleFactor - 0.9) && near(p.lower.scaleFactor - 1.2),
              describe(name, [NSString stringWithFormat:@"a magnification typed sets the first part (%.2f, second part %.2f)", p.upper.scaleFactor, p.lower.scaleFactor]));
        checkControls(p, [name stringByAppendingString:@", typed for the first part"]);
        // A part that changes its magnification another way, as with Actual Size, shows it when it
        // is in use; the part not in use leaves the fields.
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        [p.lower setScaleFactor:1.0]; settle(p.window);
        checkControls(p, [name stringByAppendingString:@", second part zoomed while in use"]);
        [p.upper setScaleFactor:0.7]; settle(p.window);
        check(p.window.activeView == p.lower && near(p.upper.scaleFactor - 0.7), describe(name, @"fixture: the first part zoomed while not in use"));
        checkControls(p, [name stringByAppendingString:@", first part zoomed while not in use"]);
        // Splitting gives the second part the magnification of the first; the fields keep showing
        // it rounded, 115 for 115 typed (114 before).
        [p.window splitPdfKitWindow:nil]; settle(p.window);
        [p.window makeFirstResponder:p.upper]; settle(p.window);
        p.singleScaleField.integerValue = 115;
        [p.upper changeScale:p.singleScaleField]; settle(p.window);
        flags = sideBySide.boolValue ? NSEventModifierFlagOption : 0; [p.window splitPdfKitWindow:nil]; flags = 0;
        settle(p.window);
        check(p.window.windowIsSplit && near(p.lower.scaleFactor - 1.15), describe(name, @"fixture: split again at 115%"));
        check(p.singleScaleField.integerValue == 115 && p.scaleField.integerValue == 115,
              describe(name, [NSString stringWithFormat:@"after the split the fields show 115 (%ld, %ld)", (long)p.singleScaleField.integerValue, (long)p.scaleField.integerValue]));
        checkControls(p, [name stringByAppendingString:@", split at 115%"]);
        [p.window close];
    }
    for (NSNumber *withPDF in @[@YES, @NO]) {
        // The page number field follows the active second part when it scrolls, also when the
        // document was opened without a PDF and typeset before the window was split, and with
        // page numbers corrected for front matter (#14).
        NSString *name = withPDF.boolValue ? @"follow, opened with the PDF" : @"follow, typeset after opening";
        openedWithPDF = withPDF.boolValue;
        Preview p = makePreview(doc, NO);
        openedWithPDF = YES;
        p.document.numberingCorrection = 2;
        scrollTo(p.lower, 4, 600); settle(p.window);
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        check(p.pageField.integerValue == 3 && p.singlePageField.integerValue == 3,
              describe(name, [NSString stringWithFormat:@"the field shows the corrected page of the second part (%ld)", (long)p.pageField.integerValue]));
        scrollTo(p.lower, 6, 600); settle(p.window);
        check(pageOf(p.lower) == 7 && p.pageField.integerValue == 5 && p.singlePageField.integerValue == 5,
              describe(name, [NSString stringWithFormat:@"the field follows the second part as it scrolls (%ld)", (long)p.pageField.integerValue]));
        enterPage(p, p.pageField, @"4");
        check(pageOf(p.lower) == 6 && p.pageField.integerValue == 4,
              describe(name, [NSString stringWithFormat:@"a corrected page number moves the second part (page %ld, field %ld)", (long)pageOf(p.lower), (long)p.pageField.integerValue]));
        scrollTo(p.upper, 2, 600); settle(p.window);
        check(p.pageField.integerValue == 4, describe(name, @"scrolling the inactive first part leaves the field"));
        [p.window close];
    }
    for (NSNumber *sideBySide in @[@NO, @YES]) {
        // The outline in the drawer shows the entry for the page of the active part: also of the
        // second part, when it scrolls, when the other part becomes active, after an entry was
        // clicked for the second part, and after switching the parts (#25).
        NSString *name = sideBySide.boolValue ? @"outline, side by side" : @"outline, top and bottom";
        Preview p = makePreview(doc, sideBySide.boolValue);
        NSOutlineView *ov = attachOutline(p);
        scrollToTop(p.upper, 1); scrollToTop(p.lower, 4); settle(p.window);
        [p.window makeFirstResponder:p.upper]; settle(p.window);
        check(pageOf(p.upper) == 2 && pageOf(p.lower) == 5, describe(name, [NSString stringWithFormat:@"the parts show pages 2 and 5 (%ld, %ld)", (long)pageOf(p.upper), (long)pageOf(p.lower)]));
        checkOutline(p, ov, [name stringByAppendingString:@", first part clicked"], nil);
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        check([selectedEntry(ov) isEqualToString:@"B.2"], describe(name, @"clicking the second part shows its entry"));
        for (NSNumber *page in @[@5, @6, @7, @9, @8, @0, @2, @3]) {
            NSString *marked = selectedEntry(ov);
            scrollToTop(p.lower, page.unsignedIntegerValue); settle(p.window);
            check(pageOf(p.lower) == page.integerValue + 1, describe(name, @"the second part scrolls"));
            checkOutline(p, ov, [name stringByAppendingFormat:@", second part on page %ld", (long)page.integerValue + 1], marked);
        }
        check([selectedEntry(ov) isEqualToString:@"B"], describe(name, @"page 4 marks B"));
        scrollToTop(p.upper, 6); settle(p.window);
        check([selectedEntry(ov) isEqualToString:@"B"], describe(name, @"scrolling the inactive first part leaves the outline"));
        // Clicking an entry for the second part moves it there; the outline keeps following it.
        [ov selectRowIndexes:[NSIndexSet indexSetWithIndex:4] byExtendingSelection:NO];
        check([p.window makeFirstResponder:ov] && [selectedEntry(ov) isEqualToString:@"C"], describe(name, @"entry C is clicked"));
        [NSApp sendAction:ov.action to:ov.target from:ov]; settle(p.window);
        check(pageOf(p.lower) == 7 && pageOf(p.upper) == 7 && p.window.activeView == p.lower,
              describe(name, [NSString stringWithFormat:@"the entry moves the second part (%ld), which stays active", (long)pageOf(p.lower)]));
        scrollToTop(p.lower, 4); settle(p.window);
        checkOutline(p, ov, [name stringByAppendingString:@", second part scrolled after the click"], @"C");
        // A clicked section stays marked, also where its chapter starts on the same page.
        [ov selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
        check([selectedEntry(ov) isEqualToString:@"B.1"], describe(name, @"entry B.1 is clicked"));
        [NSApp sendAction:ov.action to:ov.target from:ov]; settle(p.window);
        check(pageOf(p.lower) == 4 && [selectedEntry(ov) isEqualToString:@"B.1"],
              describe(name, [NSString stringWithFormat:@"the clicked section stays marked on its page (%@, page %ld)", selectedEntry(ov), (long)pageOf(p.lower)]));
        scrollToTop(p.lower, 4); settle(p.window);
        check([selectedEntry(ov) isEqualToString:@"B.2"], describe(name, @"the next section is marked on its page"));
        scrollToTop(p.lower, 3); settle(p.window);
        check([selectedEntry(ov) isEqualToString:@"B"], describe(name, @"scrolling back to the chapter's page marks the chapter"));
        [p.window makeFirstResponder:p.upper]; settle(p.window);
        check([selectedEntry(ov) isEqualToString:@"C"], describe(name, @"the outline shows the entry of the first part"));
        NSString *marked = selectedEntry(ov);
        scrollToTop(p.upper, 2); settle(p.window);
        checkOutline(p, ov, [name stringByAppendingString:@", first part scrolled"], marked);
        marked = selectedEntry(ov);
        [p.window makeFirstResponder:p.lower]; settle(p.window);
        checkOutline(p, ov, [name stringByAppendingString:@", second part clicked again"], marked);
        marked = selectedEntry(ov);
        [p.window switchViews]; settle(p.window);
        check(p.window.activeView == p.upper, describe(name, @"the active part moves to the top (or left)"));
        checkOutline(p, ov, [name stringByAppendingString:@", switched"], marked);
        marked = selectedEntry(ov);
        [p.window switchViews]; settle(p.window);
        checkOutline(p, ov, [name stringByAppendingString:@", switched back"], marked);
        marked = selectedEntry(ov);
        [p.window splitPdfKitWindow:nil]; settle(p.window);
        checkOutline(p, ov, [name stringByAppendingString:@", unsplit"], marked);
        marked = selectedEntry(ov);
        scrollToTop(p.upper, 5); settle(p.window);
        checkOutline(p, ov, [name stringByAppendingString:@", unsplit and scrolled"], marked);
        [p.window close];
    }
    {   // Scroll bars that are always shown, as with a mouse: a view of single pages that fit the window
        // has no vertical scroll bar, and gets none back from the other view, whose larger pages had one,
        // so its pages stay where they were sideways (#60, #83). PDFKit keeps such a scroll bar only in a
        // window on screen; here the display mode set again keeps the place and the display mode.
        for (int split = 0; split < 1; split++) {
            NSString *name = @"not split, scroll bars always shown";
            Preview p = makePreview(doc, NO);
            if (!split) [p.window splitPdfKitWindow:nil];
            settle(p.window);
            MyPDFKitView *v = p.upper, *w = p.lower;
            for (MyPDFKitView *view in @[v, w]) view.documentView.enclosingScrollView.scrollerStyle = NSScrollerStyleLegacy;
            NSScrollView *scroll = v.documentView.enclosingScrollView;
            [v setPageStyle:PDF_SINGLE_PAGE_STYLE]; [v setupPageStyle];
            [v setResizeOption:NEW_PDF_FIT_TO_WINDOW]; [v setAutoScales:YES];
            [v goToPage:[doc pageAtIndex:2]]; settle(p.window);
            [v setDisplayMode:kPDFDisplaySinglePageContinuous]; [v setupPageStyle]; settle(p.window);
            BOOL bar = scroll.hasVerticalScroller && !scroll.verticalScroller.isHidden;
            CGFloat width = NSWidth(scroll.contentView.frame);
            TSPreviewPanePlace place = topOf(v);
            check(!bar, describe(name, @"fixture: single pages that fit the window have no vertical scroll bar"));
            MyPDFKitView *other = split ? w : v;
            if (split) {
                [w setPageStyle:PDF_TWO_PAGE_STYLE]; [w setupPageStyle];
                [w setResizeOption:NEW_PDF_FIT_TO_NONE]; [w setAutoScales:NO]; [w setMagnification:2.2];
                [w goToPage:[doc pageAtIndex:4]]; settle(p.window);
            } else {
                [p.window switchViews]; settle(p.window);
                [v setPageStyle:PDF_TWO_PAGE_STYLE]; [v setupPageStyle];
                [v setResizeOption:NEW_PDF_FIT_TO_NONE]; [v setAutoScales:NO]; [v setMagnification:2.2];
                [v goToPage:[doc pageAtIndex:4]]; settle(p.window);
            }
            NSScrollView *otherScroll = other.documentView.enclosingScrollView;
            check(otherScroll.hasVerticalScroller && !otherScroll.verticalScroller.isHidden,
                  describe(name, @"fixture: the other view's large pages have a vertical scroll bar"));
            for (int round = 0; round < 2; round++) {
                [p.window switchViews]; settle(p.window);
                // The view with the single pages is now the other part, or shown again.
                MyPDFKitView *shown = split ? w : v;
                NSScrollView *shownScroll = shown.documentView.enclosingScrollView;
                TSPreviewPanePlace now = topOf(shown);
                BOOL shownBar = shownScroll.hasVerticalScroller && !shownScroll.verticalScroller.isHidden;
                check(!shownBar && near(NSWidth(shownScroll.contentView.frame) - width) && now.pageIndex == place.pageIndex &&
                      fabs(now.pagePoint.x - place.pagePoint.x) < 0.5 && fabs(now.pagePoint.y - place.pagePoint.y) < 0.5,
                      describe(name, [NSString stringWithFormat:@"round %d: the single pages come back without a scroll bar, where they were (bar %d, width %.1f of %.1f, x %.1f of %.1f)",
                                      round, shownBar, NSWidth(shownScroll.contentView.frame), width, now.pagePoint.x, place.pagePoint.x]));
                [p.window switchViews]; settle(p.window);
            }
            [p.window close];
        }
    }
    {   // Switch Views in a window that is not split changes between two views, each with its own
        // place, display format, magnification, selection and pinned popup (#60).
        NSString *name = @"not split";
        Preview p = makePreview(doc, NO);
        [p.window splitPdfKitWindow:nil]; settle(p.window);
        MyPDFKitView *v = p.upper;
        // The view observes its page changes once it shows the PDF, as when the document is opened.
        [v notificationSetup];
        check(!p.window.windowIsSplit && p.window.activeView == v, describe(name, @"the window is not split"));
        [v setPageStyle:PDF_MULTI_PAGE_STYLE]; [v setupPageStyle];
        [v setResizeOption:NEW_PDF_FIT_TO_NONE]; [v setAutoScales:NO]; [v setMagnification:0.8];
        scrollTo(v, 1, 500); settle(p.window);
        v.currentSelection = [[doc pageAtIndex:1] selectionForRange:NSMakeRange(0, 30)];
        NSRect f = inWindow(v);
        [v pin:NSMakeRect(NSMinX(f) + 30, NSMaxY(f) - 170, 180, 120)];
        settle(p.window);
        TSPreviewPanePlace placeA = topOf(v);
        NSString *selectionA = selectionText(v);
        TSLinkPreviewView *popupA = v.preview;
        NSPoint offsetA = popupOffset(v);
        NSRect popupFrameA = popupInWindow(v);
        check(placeA.valid && selectionA.length && popupA && v.hasPinnedLinkPreview, describe(name, @"fixture: the first view"));

        // The first switch keeps what is shown as the other view; the view shown starts from the
        // same place without the pinned popup, which stays with the other view.
        p.document.layoutUpdates = 0;
        [p.window switchViews]; settle(p.window);
        check(near(distanceFromTop(v, placeA)) && v.pageStyle == PDF_MULTI_PAGE_STYLE && near(v.scaleFactor - 0.8),
              describe(name, @"the first switch stays at the place shown"));
        check(!v.hasPinnedLinkPreview && popupA.superview == nil, describe(name, @"the first switch leaves the pinned popup with the first view"));
        checkControls(p, [name stringByAppendingString:@", first switch"]);

        // The second view gets its own display format, magnification, place, selection and popup.
        [v setPageStyle:PDF_SINGLE_PAGE_STYLE]; [v setupPageStyle];
        [v setMagnification:1.5];
        scrollTo(v, 4, 600); settle(p.window);
        v.currentSelection = [[doc pageAtIndex:4] selectionForRange:NSMakeRange(40, 25)];
        [v pin:NSMakeRect(NSMinX(f) + 60, NSMaxY(f) - 140, 150, 100)];
        settle(p.window);
        TSPreviewPanePlace placeB = topOf(v);
        NSString *selectionB = selectionText(v);
        TSLinkPreviewView *popupB = v.preview;
        NSPoint offsetB = popupOffset(v);
        check(placeB.valid && placeB.pageIndex != placeA.pageIndex && popupB && popupB != popupA && ![selectionB isEqualToString:selectionA],
              describe(name, @"fixture: the second view differs"));

        for (int round = 0; round < 3; round++) {
            NSString *a = [name stringByAppendingFormat:@", back to the first view (%d)", round + 1];
            p.document.layoutUpdates = 0;
            [p.window switchViews]; settle(p.window);
            check(v.pageStyle == PDF_MULTI_PAGE_STYLE && v.resizeOption == NEW_PDF_FIT_TO_NONE && !v.autoScales && near(v.scaleFactor - 0.8),
                  describe(a, [NSString stringWithFormat:@"the display format and magnification of the first view come back (%ld, %.3f)", (long)v.pageStyle, v.scaleFactor]));
            check(near(distanceFromTop(v, placeA)),
                  describe(a, [NSString stringWithFormat:@"the place of the first view comes back (%.2f)", distanceFromTop(v, placeA)]));
            check([selectionText(v) isEqualToString:selectionA], describe(a, @"the selection of the first view comes back"));
            check(v.preview == popupA && popupA.pinned && v.hasPinnedLinkPreview && popupB.superview == nil,
                  describe(a, @"the pinned popup of the first view comes back and that of the second view goes"));
            check(near(popupOffset(v).x - offsetA.x) && near(popupOffset(v).y - offsetA.y) && sameRect(popupInWindow(v), popupFrameA),
                  describe(a, @"the popup of the first view comes back at its place"));
            check(p.document.layoutUpdates > 0, describe(a, @"the toolbar's display format follows"));
            checkControls(p, a);

            NSString *b = [name stringByAppendingFormat:@", back to the second view (%d)", round + 1];
            [p.window switchViews]; settle(p.window);
            check(v.pageStyle == PDF_SINGLE_PAGE_STYLE && near(v.scaleFactor - 1.5) && !v.autoScales,
                  describe(b, @"the display format and magnification of the second view come back"));
            check(near(distanceFromTop(v, placeB)),
                  describe(b, [NSString stringWithFormat:@"the place of the second view comes back (%.2f)", distanceFromTop(v, placeB)]));
            check([selectionText(v) isEqualToString:selectionB], describe(b, @"the selection of the second view comes back"));
            check(v.preview == popupB && v.hasPinnedLinkPreview && popupA.superview == nil,
                  describe(b, @"the pinned popup of the second view comes back and that of the first view goes"));
            check(near(popupOffset(v).x - offsetB.x) && near(popupOffset(v).y - offsetB.y),
                  describe(b, @"the popup of the second view comes back at its place"));
            checkControls(p, b);
        }

        // Actual Size stays the magnification setting of its view.
        // Chosen in the Preview menu's Magnification, as the menu item does.
        [v changePDFViewSizeTo:NEW_PDF_ACTUAL_SIZE]; settle(p.window);
        check(v.resizeOption == NEW_PDF_ACTUAL_SIZE && near(v.scaleFactor - 1.0), describe(name, @"actual size: the menu choice stays checked"));
        [p.window switchViews]; settle(p.window);
        check(v.resizeOption == NEW_PDF_FIT_TO_NONE && near(v.scaleFactor - 0.8), describe(name, @"actual size: the first view keeps its fixed magnification"));
        [p.window switchViews]; settle(p.window);
        check(v.resizeOption == NEW_PDF_ACTUAL_SIZE && near(v.scaleFactor - 1.0),
              describe(name, [NSString stringWithFormat:@"actual size: the second view is at actual size again (%ld)", (long)v.resizeOption]));
        // A view that fits the page to the window, or the content to its width, keeps doing so.
        [v setResizeOption:NEW_PDF_FIT_TO_WIDTH]; [v setAutoScales:YES]; settle(p.window);
        CGFloat fitted = v.scaleFactor;
        [p.window switchViews]; settle(p.window);
        check(!v.autoScales && near(v.scaleFactor - 0.8), describe(name, @"fit: the first view keeps its fixed magnification"));
        [p.window switchViews]; settle(p.window);
        check(v.autoScales && v.resizeOption == NEW_PDF_FIT_TO_WIDTH && fabs(v.scaleFactor - fitted) < 0.005,
              describe(name, [NSString stringWithFormat:@"fit: the second view fits the window again (%.4f for %.4f)", v.scaleFactor, fitted]));
        // Fit to Content Width comes back at its magnification and its place, also when the
        // other view has a much smaller one.
        [v setAutoScales:NO]; [v setMagnification:1.7]; [v setResizeOption:NEW_PDF_FIT_TO_CONTENT_WIDTH];
        scrollTo(v, 3, 350); settle(p.window);
        TSPreviewPanePlace placeW = topOf(v);
        [p.window switchViews]; settle(p.window);
        v.contentWidthFits = 0;
        [p.window switchViews]; settle(p.window);
        check(v.resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH && !v.autoScales && v.contentWidthFits > 0,
              describe(name, @"content width: the second view is fitted again"));
        // Within a pixel: the clip view is placed on whole pixels at this magnification.
        check(near(v.scaleFactor - 1.7) && fabs(distanceFromTop(v, placeW)) < 0.5,
              describe(name, [NSString stringWithFormat:@"content width: the place and magnification come back (%.3f, %.2f)", v.scaleFactor, distanceFromTop(v, placeW)]));
        // After the window was made wider, the content fits at a larger magnification; the place
        // still comes back.
        [p.window switchViews]; settle(p.window);
        v.contentWidthScale = 2.2;
        [p.window switchViews]; settle(p.window);
        v.contentWidthScale = 0;
        check(near(v.scaleFactor - 2.2) && fabs(distanceFromTop(v, placeW)) < 0.5,
              describe(name, [NSString stringWithFormat:@"content width, wider window: the place comes back at the new magnification (%.3f, %.2f)", v.scaleFactor, distanceFromTop(v, placeW)]));
        [v setMagnification:1.7]; [v setResizeOption:NEW_PDF_FIT_TO_CONTENT_WIDTH]; settle(p.window);


        // Splitting and unsplitting leave the other view as it was.
        TSPreviewPanePlace placeB2 = topOf(v);
        [p.window switchViews]; settle(p.window);
        check(v.preview == popupA && near(distanceFromTop(v, placeA)), describe(name, @"fixture: the first view is shown"));
        [p.window splitPdfKitWindow:nil]; settle(p.window);
        [p.window splitPdfKitWindow:nil]; settle(p.window);
        check(!p.window.windowIsSplit && v.preview == popupA, describe(name, @"split and unsplit again"));
        [p.window switchViews]; settle(p.window);
        check(v.pageStyle == PDF_SINGLE_PAGE_STYLE && v.preview == popupB && near(distanceFromTop(v, placeB2)) &&
              v.resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH,
              describe(name, [NSString stringWithFormat:@"after splitting and unsplitting the other view comes back (style %ld, popup %d, top %.2f, resize %ld)", (long)v.pageStyle, v.preview == popupB, distanceFromTop(v, placeB2), (long)v.resizeOption]));

        // Forgetting the other view, as when the preview is set up again, starts over.
        v.oldUsed = NO;
        TSPreviewPanePlace placeC = topOf(v);
        [p.window switchViews]; settle(p.window);
        check(!v.hasPinnedLinkPreview && near(distanceFromTop(v, placeC)) && v.pageStyle == PDF_SINGLE_PAGE_STYLE,
              describe(name, @"after forgetting, the first switch stays at the place shown"));
        [p.window switchViews]; settle(p.window);
        check(v.preview == popupB && near(distanceFromTop(v, placeC)), describe(name, @"after forgetting, the next switch goes back"));

        // After the PDF is shown again, as after typesetting, the other view keeps its place,
        // display format and magnification; its selection and pinned popup, which belong to the
        // PDF shown before, are gone, as those of the view shown.
        v.currentSelection = [[doc pageAtIndex:2] selectionForRange:NSMakeRange(0, 20)];
        [v setPageStyle:PDF_TWO_PAGE_STYLE]; [v setupPageStyle]; [v setMagnification:1.1]; settle(p.window);
        TSPreviewPanePlace placeD = topOf(v);
        [p.window switchViews]; settle(p.window);
        check(v.preview == nil && !v.hasPinnedLinkPreview, describe(name, @"fixture: the view shown has no popup"));
        v.currentSelection = [[doc pageAtIndex:5] selectionForRange:NSMakeRange(0, 19)];
        PDFDocument *again = [[PDFDocument alloc] initWithURL:doc.documentURL];
        [v doKillPopup];
        v.document = again; settle(p.window);
        // The selection shown before may stay, as it does in PDFKit, with pages of the PDF shown before.
        v.currentSelection = [[doc pageAtIndex:5] selectionForRange:NSMakeRange(0, 19)];
        [p.window switchViews]; settle(p.window);
        check(v.pageStyle == PDF_TWO_PAGE_STYLE && near(v.scaleFactor - 1.1) && [v.document indexForPage:v.currentPage] == placeD.pageIndex,
              describe(name, @"after the PDF is shown again, the other view keeps its place, display format and magnification"));
        check(!v.hasPinnedLinkPreview && popupB.superview == nil && selectionText(v).length == 0,
              describe(name, @"after the PDF is shown again, the other view has no popup or selection of the PDF shown before"));
        [p.window switchViews]; settle(p.window);
        check(selectionText(v).length == 0, describe(name, @"after the PDF is shown again, a selection of the PDF shown before does not come back"));

        // Turning Link Popups off, or turning the pages, closes the pinned popup of the other
        // view too: it does not come back, also after Link Popups is turned on again.
        for (int how = 0; how < 2; how++) {
            NSString *what = [name stringByAppendingString:how ? @", turning the pages" : @", Link Popups off and on"];
            [v pin:NSMakeRect(NSMinX(f) + 40, NSMaxY(f) - 150, 150, 100)]; settle(p.window);
            TSLinkPreviewView *kept = v.preview;
            [p.window switchViews]; settle(p.window);
            check(kept.superview == nil, describe(what, @"fixture: the other view keeps the popup"));
            if (how) {
                [v rotateClockwise:nil];
            } else {
                v.skipLinks = YES; [v linkPopupsChanged];
                v.skipLinks = NO; [v linkPopupsChanged];
            }
            [p.window switchViews]; settle(p.window);
            check(!v.hasPinnedLinkPreview && kept.superview == nil, describe(what, @"the popup of the other view does not come back"));
        }
        // A popup pinned with Control while Link Popups is off comes back with its view.
        v.skipLinks = YES;
        [v pin:NSMakeRect(NSMinX(f) + 40, NSMaxY(f) - 150, 150, 100)]; settle(p.window);
        TSLinkPreviewView *whileOff = v.preview;
        [p.window switchViews]; settle(p.window);
        [p.window switchViews]; settle(p.window);
        check(v.preview == whileOff && v.hasPinnedLinkPreview, describe(name, @"a popup pinned while Link Popups is off comes back"));
        v.skipLinks = NO;
        // Closing the Preview window keeps the popup of the other view, so that Command-1 shows the
        // window again as it was closed (#70); a new PDF still closes it, as checked above.
        [p.window switchViews]; settle(p.window);
        check(whileOff.superview == nil, describe(name, @"fixture: the other view keeps the popup before closing"));
        [p.window close];
        [v switchToOtherView];
        check(v.preview == whileOff && v.hasPinnedLinkPreview, describe(name, @"after closing the Preview window the popup of the other view comes back"));
        [p.window close];
    }
    // Under the toolbar, a popup hidden under it in the top part stays at its place on its page:
    // switching twice gives it back there, still hidden, and it is never brought into view.
    // A popup in view moves with the place at the top edge of its part (#66 audit).
    {
        underToolbar = YES;
        Preview p = makePreview(doc, NO);
        CGFloat band = TSDocumentWindowHiddenTop(p.window.pdfKitSplitView);
        check(band > 20, [NSString stringWithFormat:@"under the toolbar: a band of %.1f points", band]);
        scrollTo(p.upper, 1, 500); scrollTo(p.lower, 4, 600); settle(p.window);
        NSPoint edge = TSPreviewPaneWindowEdge(p.upper);
        check(near(frameTop(p.upper).y - edge.y - band), @"under the toolbar: the top part's place is below the band");
        [p.upper pin:NSMakeRect(edge.x + 40, edge.y + 10, 150, 60)]; settle(p.window);
        NSPoint le = TSPreviewPaneWindowEdge(p.lower);
        [p.lower pin:NSMakeRect(le.x + 60, le.y - 140, 150, 100)]; settle(p.window);
        TSLinkPreviewView *hidden = p.upper.preview, *seen = p.lower.preview;
        check(hidden && seen && !p.upper.pinnedLinkPreviewIsSeen && p.lower.pinnedLinkPreviewIsSeen,
              @"under the toolbar: one popup hidden under the band, one in view");
        NSRect (^onPage)(MyPDFKitView *) = ^NSRect(MyPDFKitView *v) {
            NSRect f = [v convertRect:v.preview.frame fromView:v.preview.superview];
            PDFPage *page = [v pageForPoint:NSMakePoint(NSMinX(f), NSMaxY(f)) nearest:YES];
            return [v convertRect:f toPage:page];
        };
        NSRect hiddenPlace = onPage(p.upper), seenPlace = onPage(p.lower);
        hidden.keeps = 0; seen.keeps = 0;
        for (int i = 1; i <= 2; i++) {
            [p.window switchViews]; settle(p.window);
            MyPDFKitView *withHidden = i == 1 ? p.lower : p.upper, *withSeen = i == 1 ? p.upper : p.lower;
            NSRect h = onPage(withHidden), v = onPage(withSeen);
            check(withHidden.preview == hidden && sameRect(h, hiddenPlace) && hidden.keeps == 0 && !withHidden.pinnedLinkPreviewIsSeen,
                  [NSString stringWithFormat:@"under the toolbar, switch %d: the hidden popup stays at its place on its page, out of view (%.1f,%.1f for %.1f,%.1f)",
                   i, NSMinX(h), NSMaxY(h), NSMinX(hiddenPlace), NSMaxY(hiddenPlace)]);
            check(withSeen.preview == seen && sameRect(v, seenPlace) && withSeen.pinnedLinkPreviewIsSeen,
                  [NSString stringWithFormat:@"under the toolbar, switch %d: the popup in view stays at its place on its page (%.1f,%.1f for %.1f,%.1f)",
                   i, NSMinX(v), NSMaxY(v), NSMinX(seenPlace), NSMaxY(seenPlace)]);
        }
        // Hidden below the bottom edge of the top part, the popup stays out of view in the bottom
        // part after one switch, which takes along the size of the top part that can be seen;
        // switching back gives it its place again, out of view.
        [p.upper doKillPopup]; [p.lower doKillPopup];
        NSSplitView *sv = p.window.pdfKitSplitView;
        [sv setPosition:round(band + (NSHeight(sv.bounds) - band) * 0.4) ofDividerAtIndex:0]; settle(p.window);
        // Each part takes along the size that can be seen: the band over the top part is not counted.
        CGFloat seenUpper = NSHeight(p.upper.frame) - band, seenLower = NSHeight(p.lower.frame);
        [p.window switchViews]; settle(p.window);
        check(near(NSHeight(p.upper.frame) - band - seenLower) && near(NSHeight(p.lower.frame) - seenUpper),
              [NSString stringWithFormat:@"under the toolbar: the parts change the sizes that can be seen (%.1f, %.1f for %.1f, %.1f)",
               NSHeight(p.upper.frame) - band, NSHeight(p.lower.frame), seenLower, seenUpper]);
        [p.window switchViews]; settle(p.window);
        check(near(NSHeight(p.upper.frame) - band - seenUpper) && near(NSHeight(p.lower.frame) - seenLower),
              @"under the toolbar: switching again gives back the sizes");
        scrollTo(p.upper, 1, 500); settle(p.window);
        NSRect u = inWindow(p.upper);
        [p.upper pin:NSMakeRect(NSMinX(u) + 40, NSMinY(u) - 5 - 80, 150, 80)]; settle(p.window);
        TSLinkPreviewView *below = p.upper.preview;
        check(below && !p.upper.pinnedLinkPreviewIsSeen, @"under the toolbar: a popup hidden below the top part");
        NSRect belowPlace = onPage(p.upper);
        below.keeps = 0;
        for (int i = 1; i <= 2; i++) {
            [p.window switchViews]; settle(p.window);
            MyPDFKitView *with = i == 1 ? p.lower : p.upper;
            NSRect b = onPage(with);
            check(with.preview == below && sameRect(b, belowPlace) && below.keeps == 0 && !with.pinnedLinkPreviewIsSeen,
                  [NSString stringWithFormat:@"under the toolbar, switch %d: the popup hidden below stays at its place on its page, %@ (%.1f,%.1f for %.1f,%.1f)",
                   i, i == 1 ? @"out of view in a part of the same size" : @"out of view again", NSMinX(b), NSMaxY(b), NSMinX(belowPlace), NSMaxY(belowPlace)]);
        }
        // At the end of the document the parts cannot scroll as far as their places: the popups
        // still keep their places on their pages, also when a magnification that fits the page
        // to the part changes with it.
        for (int fit = 0; fit < 2; fit++) {
            [p.upper doKillPopup]; [p.lower doKillPopup];
            for (MyPDFKitView *v in @[p.upper, p.lower]) {
                [v setResizeOption:fit ? NEW_PDF_FIT_TO_WINDOW : NEW_PDF_FIT_TO_NONE];
                if (fit) [v setAutoScales:YES]; else { [v setAutoScales:NO]; [v setMagnification:1.0]; }
            }
            settle(p.window);
            NSUInteger last = doc.pageCount - 1;
            scrollTo(p.upper, last, 0); scrollTo(p.lower, 2, 400); settle(p.window);
            NSRect u = inWindow(p.upper);
            NSPoint e = TSPreviewPaneWindowEdge(p.upper);
            [p.upper pin:NSMakeRect(e.x + 40, NSMinY(u) + 20, 150, 80)]; settle(p.window);
            [p.lower pin:NSMakeRect(TSPreviewPaneWindowEdge(p.lower).x + 60, TSPreviewPaneWindowEdge(p.lower).y - 140, 150, 100)]; settle(p.window);
            TSLinkPreviewView *atEnd = p.upper.preview, *other = p.lower.preview;
            NSRect endPlace = onPage(p.upper), otherPlace = onPage(p.lower);
            NSString *what = fit ? @"at the end, fitted to the window" : @"at the end";
            check(atEnd && p.upper.pinnedLinkPreviewIsSeen, [NSString stringWithFormat:@"under the toolbar %@: a popup in view on the last page", what]);
            BOOL (^close)(NSRect, NSRect) = ^BOOL(NSRect a, NSRect b) {
                CGFloat t = fit ? 0.5 : 0.01;
                return fabs(NSMinX(a) - NSMinX(b)) < t && fabs(NSMaxY(a) - NSMaxY(b)) < t;
            };
            // What can be read at the top of a part, measured in the window: the top of the part or, over
            // the top part, the bottom of the toolbar, as a place on its page.
            NSPoint (^seenTop)(MyPDFKitView *) = ^NSPoint(MyPDFKitView *v) {
                NSRect r = inWindow(v);
                NSPoint w = NSMakePoint(NSMidX(r), fmin(NSMaxY(r), NSMaxY(p.window.contentLayoutRect)) - 0.5);
                NSPoint inView = [v convertPoint:w fromView:nil];
                PDFPage *page = [v pageForPoint:inView nearest:YES];
                NSPoint onIt = [v convertPoint:inView toPage:page];
                return NSMakePoint([v.document indexForPage:page], onIt.y);
            };
            NSPoint upperTop = seenTop(p.upper), lowerTop = seenTop(p.lower);
            CGFloat scale = p.upper.scaleFactor;
            for (int i = 1; i <= 2; i++) {
                [p.window switchViews]; settle(p.window);
                if (i == 2) {
                    NSPoint u2 = seenTop(p.upper), l2 = seenTop(p.lower);
                    check(u2.x == upperTop.x && fabs(u2.y - upperTop.y) * scale < 1 && l2.x == lowerTop.x && fabs(l2.y - lowerTop.y) * scale < 1,
                          [NSString stringWithFormat:@"under the toolbar %@ at %.0f%%, switched twice: each part shows again what it showed at its top (%.0f/%.2f for %.0f/%.2f; %.0f/%.2f for %.0f/%.2f)",
                           what, scale * 100, u2.x, u2.y, upperTop.x, upperTop.y, l2.x, l2.y, lowerTop.x, lowerTop.y]);
                }
                MyPDFKitView *withEnd = i == 1 ? p.lower : p.upper, *withOther = i == 1 ? p.upper : p.lower;
                NSRect a = onPage(withEnd), b = onPage(withOther);
                check(withEnd.preview == atEnd && close(a, endPlace) && withOther.preview == other && close(b, otherPlace),
                      [NSString stringWithFormat:@"under the toolbar %@, switch %d: the popups keep their places on their pages (%.2f,%.2f for %.2f,%.2f; %.2f,%.2f for %.2f,%.2f)",
                       what, i, NSMinX(a), NSMaxY(a), NSMinX(endPlace), NSMaxY(endPlace), NSMinX(b), NSMaxY(b), NSMinX(otherPlace), NSMaxY(otherPlace)]);
            }
        }
        [p.upper doKillPopup]; [p.lower doKillPopup];
        [p.window close];
        // What can be read at the top of each part, right below the toolbar, a bar under it (the
        // annotation toolbar) and the band of a pane, goes to the top of what can be read in the
        // other part, at different magnifications, so that nothing is hidden under the band and
        // nothing hidden under it comes out (#83 RC6).
        for (int side = 0; side < 2; side++) for (int bar = 0; bar < 3; bar++) for (int mags = 0; mags < 3; mags++) {
            Preview q = makePreview(doc, side == 1);
            for (MyPDFKitView *v in @[q.upper, q.lower]) [TSPreviewScrollerKeeper installInView:v];
            NSTitlebarAccessoryViewController *accessory = nil;
            if (bar == 1) {
                accessory = [NSTitlebarAccessoryViewController new];
                accessory.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 34)];
                accessory.layoutAttribute = NSLayoutAttributeBottom;
                [q.window addTitlebarAccessoryViewController:accessory];
            } else if (bar == 2)
                TSDocumentWindowSetPaneBand(q.window.pdfKitSplitView, 34);
            settle(q.window);
            CGFloat pairs[3][2] = {{0.64, 2.5}, {2.5, 0.64}, {1.0, 1.0}};
            for (MyPDFKitView *v in @[q.upper, q.lower]) {
                [v setResizeOption:NEW_PDF_FIT_TO_NONE]; [v setAutoScales:NO];
                [v setMagnification:pairs[mags][v == q.upper ? 0 : 1]];
            }
            settle(q.window);
            scrollTo(q.upper, 3, 400); scrollTo(q.lower, 6, 300); settle(q.window);
            NSString *what = [NSString stringWithFormat:@"%@%@, %.0f%% over %.0f%%", side ? @"side by side" : @"top and bottom",
                              bar == 1 ? @", with a bar under the toolbar" : bar == 2 ? @", with a band over the pane" : @"",
                              pairs[mags][0] * 100, pairs[mags][1] * 100];
            // The page and the place on it at the top of what can be read, near the left edge.
            NSPoint (^readTop)(MyPDFKitView *) = ^NSPoint(MyPDFKitView *v) {
                NSRect r = [v convertRect:TSDocumentWindowRectBelowToolbar(v, v.bounds) toView:nil];
                NSPoint inView = [v convertPoint:NSMakePoint(NSMinX(r) + 30, NSMaxY(r) - 0.25) fromView:nil];
                PDFPage *page = [v pageForPoint:inView nearest:YES];
                return NSMakePoint([v.document indexForPage:page], [v convertPoint:inView toPage:page].y);
            };
            CGFloat hidden = NSHeight(q.upper.bounds) - NSHeight(TSDocumentWindowRectBelowToolbar(q.upper, q.upper.bounds));
            if (!side) check(hidden > (bar ? 50 : 20), describe(what, [NSString stringWithFormat:@"fixture: %.1f points of the top part are under the bands", hidden]));
            NSPoint upperTop = readTop(q.upper), lowerTop = readTop(q.lower);
            for (int i = 1; i <= 2; i++) {
                [q.window switchViews]; settle(q.window);
                NSPoint u = readTop(q.upper), l = readTop(q.lower);
                NSPoint wantU = i == 1 ? lowerTop : upperTop, wantL = i == 1 ? upperTop : lowerTop;
                check(u.x == wantU.x && fabs(u.y - wantU.y) * q.upper.scaleFactor < 1 && l.x == wantL.x && fabs(l.y - wantL.y) * q.lower.scaleFactor < 1,
                      describe(what, [NSString stringWithFormat:@"switch %d: the top of what can be read moves to the other part (%.0f/%.1f for %.0f/%.1f; %.0f/%.1f for %.0f/%.1f)",
                               i, u.x, u.y, wantU.x, wantU.y, l.x, l.y, wantL.x, wantL.y]));
            }
            if (accessory) [q.window removeTitlebarAccessoryViewControllerAtIndex:0];
            [q.window close];
        }
        // The same for the two views of a window that is not split.
        for (int bar = 0; bar < 3; bar++) for (int mags = 0; mags < 3; mags++) {
            Preview q = makePreview(doc, NO);
            [q.window splitPdfKitWindow:nil]; settle(q.window);
            MyPDFKitView *v = q.upper;
            [TSPreviewScrollerKeeper installInView:v];
            check(!q.window.windowIsSplit && v.window == q.window, @"not split: fixture");
            NSTitlebarAccessoryViewController *accessory = nil;
            if (bar == 1) {
                accessory = [NSTitlebarAccessoryViewController new];
                accessory.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 900, 34)];
                accessory.layoutAttribute = NSLayoutAttributeBottom;
                [q.window addTitlebarAccessoryViewController:accessory];
            } else if (bar == 2)
                TSDocumentWindowSetPaneBand(q.window.pdfKitSplitView, 34);
            settle(q.window);
            CGFloat pairs[3][2] = {{0.64, 2.5}, {2.5, 0.64}, {1.0, 1.0}};
            NSPoint (^readTop)(void) = ^NSPoint(void) {
                NSRect r = [v convertRect:TSDocumentWindowRectBelowToolbar(v, v.bounds) toView:nil];
                NSPoint inView = [v convertPoint:NSMakePoint(NSMinX(r) + 30, NSMaxY(r) - 0.25) fromView:nil];
                PDFPage *page = [v pageForPoint:inView nearest:YES];
                return NSMakePoint([v.document indexForPage:page], [v convertPoint:inView toPage:page].y);
            };
            [v setResizeOption:NEW_PDF_FIT_TO_NONE]; [v setAutoScales:NO];
            [v setMagnification:pairs[mags][1]]; settle(q.window);
            scrollTo(v, 6, 300); settle(q.window);
            NSPoint hiddenTop = readTop();
            [q.window switchViews]; settle(q.window);
            [v setResizeOption:NEW_PDF_FIT_TO_NONE]; [v setAutoScales:NO];
            [v setMagnification:pairs[mags][0]]; settle(q.window);
            scrollTo(v, 3, 400); settle(q.window);
            NSPoint shownTop = readTop();
            NSString *what = [NSString stringWithFormat:@"not split%@, %.0f%% and %.0f%%",
                              bar == 1 ? @", with a bar under the toolbar" : bar == 2 ? @", with a band over the pane" : @"",
                              pairs[mags][0] * 100, pairs[mags][1] * 100];
            for (int i = 1; i <= 2; i++) {
                [q.window switchViews]; settle(q.window);
                NSPoint t = readTop(), want = i == 1 ? hiddenTop : shownTop;
                check(t.x == want.x && fabs(t.y - want.y) * v.scaleFactor < 1,
                      describe(what, [NSString stringWithFormat:@"switch %d: the view comes back with the same top below the bands (%.0f/%.1f for %.0f/%.1f)", i, t.x, t.y, want.x, want.y]));
            }
            if (accessory) [q.window removeTitlebarAccessoryViewControllerAtIndex:0];
            [q.window close];
        }
        underToolbar = NO;
    }
    {   // Rotate Page turns the page shown, with the page beside it in two-page display; Rotate All
        // Pages turns every page, on top of the turns of single pages. Both parts show the same turns,
        // each keeps its page in view, and a typeset turns the new PDF again (#81).
        NSString *name = @"page rotation";
        PDFDocument *turning = [[PDFDocument alloc] initWithURL:doc.documentURL];
        NSUInteger count = turning.pageCount;
        NSMutableArray<NSNumber *> *base = [NSMutableArray array];
        for (NSUInteger i = 0; i < count && i < 64; i++) [base addObject:@([turning pageAtIndex:i].rotation)];
        NSString *(^turns)(PDFDocument *) = ^NSString *(PDFDocument *d) {
            NSMutableArray *list = [NSMutableArray array];
            for (NSUInteger i = 0; i < d.pageCount && i < 64; i++)
                [list addObject:@((([d pageAtIndex:i].rotation - base[i].integerValue) % 360 + 360) % 360)];
            return [list componentsJoinedByString:@","];
        };
        NSString *(^expect)(NSDictionary *, NSInteger) = ^NSString *(NSDictionary *single, NSInteger all) {
            NSMutableArray *list = [NSMutableArray array];
            for (NSUInteger i = 0; i < count && i < 64; i++)
                [list addObject:@(((all + [single[@(i)] integerValue]) % 360 + 360) % 360)];
            return [list componentsJoinedByString:@","];
        };
        BOOL (^seen)(MyPDFKitView *, NSUInteger) = ^BOOL(MyPDFKitView *v, NSUInteger index) {
            NSClipView *clip = v.documentView.enclosingScrollView.contentView;
            NSRect page = [clip convertRect:[v convertRect:[[v.document pageAtIndex:index] boundsForBox:v.displayBox]
                                                    fromPage:[v.document pageAtIndex:index]] fromView:v];
            return NSIntersectsRect(page, clip.bounds);
        };
        Preview p = makePreview(turning, NO);
        MyPDFKitView *a = p.upper, *b = p.lower;
        check(p.window.windowIsSplit && count >= 6, describe(name, @"fixture: a split window"));
        for (MyPDFKitView *v in @[a, b]) {
            [v setPageStyle:PDF_MULTI_PAGE_STYLE]; [v setupPageStyle];
            [v setResizeOption:NEW_PDF_FIT_TO_NONE]; [v setAutoScales:NO]; [v setMagnification:0.5];
        }
        scrollTo(a, 3, 500); scrollTo(b, 1, 500); settle(p.window);
        NSUInteger current = [turning indexForPage:a.currentPage], other = [turning indexForPage:b.currentPage];
        [a rotatePageClockwise:nil]; settle(p.window);
        check([turns(turning) isEqualToString:expect(@{@(current): @90}, 0)] && [[a previewPageRotations] isEqual:(@{@(current): @90})],
              describe(name, [NSString stringWithFormat:@"Rotate Page View Clockwise turns the page shown alone (%@)", turns(turning)]));
        check([turning indexForPage:a.currentPage] == current && seen(a, current), describe(name, @"the turned page stays in view"));
        check([turning indexForPage:b.currentPage] == other && seen(b, other), describe(name, @"the other part keeps its page in view"));
        check([[b previewPageRotations] isEqual:[a previewPageRotations]], describe(name, @"both parts know the same turns"));
        [b rotatePageCounterclockwise:nil]; settle(p.window);
        check([turns(turning) isEqualToString:expect(@{@(current): @90, @(other): @270}, 0)],
              describe(name, @"the other part turns its own page shown"));
        [b rotatePageClockwise:nil]; [a rotatePageCounterclockwise:nil]; settle(p.window);
        check([turns(turning) isEqualToString:expect(@{}, 0)] && [a previewPageRotations].count == 0,
              describe(name, @"turning back leaves no turn"));

        // Two pages across: the page beside the one shown turns with it, by rows of the arrangement.
        for (NSNumber *book in @[@NO, @YES]) for (NSNumber *continuous in @[@NO, @YES]) {
            NSString *what = [NSString stringWithFormat:@"%@ two pages%@", continuous.boolValue ? @"continuous" : @"single",
                              book.boolValue ? @" with a cover page" : @""];
            [a setPageStyle:continuous.boolValue ? PDF_DOUBLE_MULTI_PAGE_STYLE : PDF_TWO_PAGE_STYLE]; [a setupPageStyle];
            a.displaysAsBook = book.boolValue; settle(p.window);
            for (NSUInteger index = 0; index < count; index++) {
                [a goToPage:[turning pageAtIndex:index]]; settle(p.window);
                NSUInteger shown = [turning indexForPage:a.currentPage];
                NSUInteger offset = book.boolValue ? 1 : 0;
                NSMutableDictionary *pair = [NSMutableDictionary dictionaryWithObject:@90 forKey:@(shown)];
                if (shown >= offset) {
                    NSUInteger left = offset + (shown - offset) / 2 * 2;
                    pair[@(left)] = @90;
                    if (left + 1 < count) pair[@(left + 1)] = @90;
                }
                [a rotatePageClockwise:nil]; settle(p.window);
                check([turns(turning) isEqualToString:expect(pair, 0)],
                      describe(name, [NSString stringWithFormat:@"%@: page %lu turns with the page beside it (%@)", what, (unsigned long)shown + 1, turns(turning)]));
                check(seen(a, shown), describe(name, [NSString stringWithFormat:@"%@: page %lu stays in view", what, (unsigned long)shown + 1]));
                [a rotatePageCounterclockwise:nil]; settle(p.window);
                check([turns(turning) isEqualToString:expect(@{}, 0)], describe(name, [NSString stringWithFormat:@"%@: turned back", what]));
            }
            if (book.boolValue) {
                [a goToPage:[turning pageAtIndex:0]]; settle(p.window);
                [a rotatePageClockwise:nil]; settle(p.window);
                check([turns(turning) isEqualToString:expect(@{@0: @90}, 0)], describe(name, [what stringByAppendingString:@": the cover page turns alone"]));
                [a rotatePageCounterclockwise:nil]; settle(p.window);
            }
        }
        a.displaysAsBook = NO;
        [a setPageStyle:PDF_MULTI_PAGE_STYLE]; [a setupPageStyle]; settle(p.window);

        // Rotate All Page Views turns every page on top of the turns of single pages. Far down the PDF the
        // scroll position alone would show another page: the page shown stays.
        [a setMagnification:1.0];
        scrollTo(a, count - 6, 500); settle(p.window);
        NSUInteger single = [turning indexForPage:a.currentPage];
        [a rotatePageClockwise:nil];
        [a rotateClockwise:nil]; settle(p.window);
        check([turns(turning) isEqualToString:expect(@{@(single): @90}, 90)] && [a previewRotation] == 90,
              describe(name, [NSString stringWithFormat:@"Rotate All Page Views Clockwise turns every page once more (%@)", turns(turning)]));
        check(seen(a, [turning indexForPage:a.currentPage]) && [turning indexForPage:a.currentPage] == single,
              describe(name, @"the page shown stays in view after Rotate All Page Views"));
        [b rotateCounterclockwise:nil]; [b rotateCounterclockwise:nil]; settle(p.window);
        check([turns(turning) isEqualToString:expect(@{@(single): @90}, 270)] && [b previewRotation] == 270,
              describe(name, @"Rotate All Page Views Counterclockwise from the other part"));

        // A typeset brings a new PDF: it is turned as the pages were, once.
        PDFDocument *typeset = [[PDFDocument alloc] initWithURL:doc.documentURL];
        a.document = typeset; b.document = typeset;
        settle(p.window);
        [a turnPagesOfNewDocument];
        // The other part lays the turned pages out as well, at once: laying it out again moves nothing.
        PDFPage *turnedPage = [typeset pageAtIndex:single];
        NSRect inOther = [b convertRect:[turnedPage boundsForBox:b.displayBox] fromPage:turnedPage];
        [b layoutDocumentView];
        check(sameRect(inOther, [b convertRect:[turnedPage boundsForBox:b.displayBox] fromPage:turnedPage]),
              describe(name, @"after a typeset the other part shows the turned pages laid out"));
        settle(p.window);
        check([turns(typeset) isEqualToString:expect(@{@(single): @90}, 270)], describe(name, @"the new PDF of a typeset is turned as before"));

        // A pinned popup on a page that turns closes; one on another page stays where it is on its page.
        [a rotateClockwise:nil];
        [a setPageStyle:PDF_SINGLE_PAGE_STYLE]; [a setupPageStyle]; [a goToPage:[typeset pageAtIndex:single]]; settle(p.window);
        [a rotatePageCounterclockwise:nil];
        [a setPageStyle:PDF_MULTI_PAGE_STYLE]; [a setupPageStyle];
        [a setMagnification:0.25]; scrollTo(a, 0, 700); settle(p.window);
        check([turns(typeset) isEqualToString:expect(@{}, 0)], describe(name, @"fixture: no turns"));
        NSRect f = inWindow(a);
        NSUInteger shown = [typeset indexForPage:a.currentPage];
        BOOL closedOne = NO, keptOne = NO;
        for (CGFloat down = 20; down < NSHeight(f) - 60 && !(closedOne && keptOne); down += 40) {
            [a pin:NSMakeRect(NSMinX(f) + 30, NSMaxY(f) - down - 40, 60, 40)]; settle(p.window);
            PopupPlace place = popupOnPage(a);
            check(place.page >= 0, describe(name, @"fixture: the popup lies on a page"));
            BOOL onTurned = (NSUInteger)place.page == shown;
            if ((onTurned && closedOne) || (!onTurned && keptOne)) { [a doKillPopup]; continue; }
            TSLinkPreviewView *popup = a.preview;
            [a rotatePageClockwise:nil]; settle(p.window);
            if (onTurned) {
                check(!a.hasPinnedLinkPreview && popup.superview == nil, describe(name, @"a popup on the turned page closes"));
                closedOne = YES;
            } else {
                check(a.hasPinnedLinkPreview && a.preview == popup && popupOnPage(a).page == place.page,
                      describe(name, @"a popup on another page stays on its page"));
                keptOne = YES;
                [a doKillPopup];
            }
            [a rotatePageCounterclockwise:nil]; settle(p.window);
        }
        check(closedOne && keptOne, describe(name, @"fixture: popups on the turned page and on another page"));

        // Undo and Redo bring back the turns, from either part, also after a typeset (#81).
        check([turns(typeset) isEqualToString:expect(@{}, 0)], describe(name, @"fixture: no turns before Undo"));
        [[a rotationUndoManager] removeAllActions];
        [a setMagnification:0.5]; scrollTo(a, 2, 300); settle(p.window);
        NSUInteger undone = [typeset indexForPage:a.currentPage];
        [a rotatePageClockwise:nil]; settle(p.window);
        [a rotateClockwise:nil]; settle(p.window);
        check([turns(typeset) isEqualToString:expect(@{@(undone): @90}, 90)], describe(name, @"fixture: a page turned, then all pages"));
        check([[a rotationUndoManager].undoActionName isEqualToString:@"Rotate All Page Views"] && [a rotationUndoManager] == [b rotationUndoManager],
              describe(name, [NSString stringWithFormat:@"Undo names the last turn, one history for both parts (%@)", [a rotationUndoManager].undoActionName]));
        [a undo:nil]; settle(p.window);
        check([turns(typeset) isEqualToString:expect(@{@(undone): @90}, 0)] && [a previewRotation] == 0,
              describe(name, @"Undo brings back the turn of all pages"));
        check([[a rotationUndoManager].undoActionName isEqualToString:@"Rotate Page View"], describe(name, @"then Undo names the turn of the page"));
        PDFDocument *again = [[PDFDocument alloc] initWithURL:doc.documentURL];
        a.document = again; b.document = again; settle(p.window);
        [a turnPagesOfNewDocument]; settle(p.window);
        [b undo:nil]; settle(p.window);
        check([turns(again) isEqualToString:expect(@{}, 0)] && [a previewPageRotations].count == 0 && ![a rotationUndoManager].canUndo,
              describe(name, [NSString stringWithFormat:@"after a typeset Undo from the other part brings back the page (%@)", turns(again)]));
        [a redo:nil]; settle(p.window);
        check([turns(again) isEqualToString:expect(@{@(undone): @90}, 0)], describe(name, @"Redo turns the page again"));
        [a redo:nil]; settle(p.window);
        check([turns(again) isEqualToString:expect(@{@(undone): @90}, 90)] && ![a rotationUndoManager].canRedo,
              describe(name, @"Redo turns all pages again"));
        [a undo:nil]; [a undo:nil]; settle(p.window);
        check([turns(again) isEqualToString:expect(@{}, 0)], describe(name, @"fixture: no turns after Undo"));

        // Fit to Content Width sets the place sideways for the turned pages: keeping the page shown
        // in its place down does not move it back sideways.
        [a setMagnification:2.0]; scrollTo(a, 3, 400); settle(p.window);
        [a setResizeOption:NEW_PDF_FIT_TO_CONTENT_WIDTH];
        NSClipView *aclip = a.documentView.enclosingScrollView.contentView;
        a.contentWidthSideways = 37; a.setsContentWidthSideways = YES;
        [a rotatePageClockwise:nil]; settle(p.window);
        check(fabs(NSMinX(aclip.bounds) - 37) < 0.5,
              describe(name, [NSString stringWithFormat:@"the place sideways of Fit to Content Width stays (%.1f)", NSMinX(aclip.bounds)]));
        a.setsContentWidthSideways = NO; [a setResizeOption:NEW_PDF_FIT_TO_NONE];
        [a rotatePageCounterclockwise:nil]; settle(p.window);
        [p.window close];
    }
    printf("PASS: %lu checks\n", (unsigned long)checks);
    return 0;
}}
'''
program = program.replace('VIEWMETHODS', view_text).replace('WINDOWMETHODS', window_text)
# The split view starts below the toolbar while the parts are side by side (production methods).
placement_methods = ('- (void) fitSplitViewToContent', '- (void) placeSplitViewForToolbar', '- (void) releaseSplitViewPlacement')
placement = '\n\n'.join(method(window_source, m) for m in placement_methods)
fragments += [('complete method: ' + m[9:], window_source, method(window_source, m)) for m in placement_methods]
program = program.replace('PLACEMENTMETHODS', placement)
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    tex = temp / 'doc.tex'
    tex.write_text('\\documentclass{article}\\begin{document}\n' +
                   '\n\n'.join('Paragraph %d. ' % i + 'Text of the test document. ' * 40 for i in range(120)) +
                   '\n\\end{document}\n')
    pdflatex = next((p for p in ('/Applications/TeXLive/2026/bin/universal-darwin/pdflatex', '/Library/TeX/texbin/pdflatex')
                     if Path(p).exists()), 'pdflatex')
    subprocess.run([pdflatex, '-interaction=batchmode', '-output-directory', str(temp), str(tex)],
                   check=True, stdout=subprocess.DEVNULL, cwd=temp)
    (temp / 'test.m').write_text(program, encoding='latin1')
    first = []
    if args.mutation and MUTATIONS[args.mutation][0] == 'place':
        _, old, new = MUTATIONS[args.mutation]
        header = (root / 'Sources/Preview/TSPreviewPanePlace.h').read_text(encoding='utf-8')
        assert header.count(old) == 1, args.mutation
        (temp / 'mutated').mkdir()
        (temp / 'mutated/TSPreviewPanePlace.h').write_text(header.replace(old, new), encoding='utf-8')
        first = ['-I', str(temp / 'mutated')]
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'PDFKit',
                    *first, '-I', str(root / 'Tests'), *include_args(root),
                    str(temp / 'test.m'), str(divider), str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root / 'Sources/Windows/TSDocumentWindowGlass.m'),
                    str(root / 'Sources/Preview/TSAnnotationGuard.m'), str(root / 'Sources/Preview/TSAnnotationHistory.m'), str(root / 'Sources/Preview/TSSpreadCombine.m'), '-o', str(temp / 'test')], check=True)
    result = subprocess.run([str(temp / 'test'), str(temp / 'doc.pdf')], capture_output=True, text=True)
    output = result.stdout + result.stderr
    if args.mutation:
        assert require_failed_check(args.mutation, result), 'mutation not detected: ' + args.mutation
        print('PASS: detected mutation ' + args.mutation + ': ' + output.strip().splitlines()[-1])
    else:
        print(output.strip())
        sys.exit(result.returncode)
