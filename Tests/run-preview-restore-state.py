#!/usr/bin/env python3
"""Check that the Preview comes back as it was on the next launch of TeXShop (#71).

Up to 6.00 RC2, a source restored only the frame and the page of its Preview, and a PDF opened by
itself was not reopened at all. Now the display of the Preview is restored as faithfully as
possible: the display format, magnification (also Actual Size and Fit to Content Width) and the
place at the top edge of each part, its pinned link popup at its place on its page, showing the
same part of its pages, the other view of Switch Views with its own display and popup, whether
the window is split, top and bottom or side by side, where the divider is (also pushed to an end),
which part is in use, the rotation given to the pages and the Two-Page Arrangement chosen. The
Preview window of a PDF opened by itself keeps its file and frame as well.

The production code that encodes and restores this state runs unchanged in stand-in classes: a
window with a real NSSplitView and two real PDFView parts, never shown, the real popup class, and
the product's own setScaleFactor:, setMagnification: and placePinnedLinkPreview:windowFrame:. The
state goes through a keyed archive that requires secure coding, as AppKit's restorable state does.
macOS's own part, which reopens the document and calls these methods on the next launch, was
checked on macOS 26 and 15 with the real application.
--mutation NAME leaves out one part of the restoration (see MUTATIONS); the harness must then fail.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from mutation_outcome import broken, replace_counted, require_failed_check
from production_fragments import closing_brace, method, verify_embedded
from source_tree import include_args

MUTATIONS = {
    'split-not-restored': ('window', '    if ([coder decodeBoolForKey:@"TSPreviewSplit"] && second) {', '    if (NO) {'),
    'share-ignored': ('window', '            if ([coder containsValueForKey:@"TSPreviewSplitShare"] && share >= 0 && share <= 1) {', '            if (NO) {'),
    # The first audit: a divider pushed to an end came back in the middle.
    'ends-ignored': ('window', '            if ([coder containsValueForKey:@"TSPreviewSplitShare"] && share >= 0 && share <= 1) {', '            if (share > 0 && share < 1) {'),
    'places-not-restored': ('window', '        [one finishRestoringPreview];\n', ''),
    'arrangement-lost': ('window', '    if ([coder containsValueForKey:@"TSPreviewDirection"]) {', '    if (NO) {'),
    # #71 follow-up: a PDF opened by itself did not remember whether the drawer was out.
    'drawer-not-kept': ('window', '    NSInteger drawerState = [[(MyPDFKitView *)self.myPDFKitView drawer] state];', '    NSInteger drawerState = NSDrawerClosedState;'),
    'drawer-not-restored': ('window', '    if ([coder containsValueForKey:TSPreviewRestorationDrawerKey]) {', '    if (NO) {'),
    # #122: the drawer came back as wide as at first, and with the outline instead of the annotations.
    'drawer-width-not-kept': ('window', '    if (drawerWidth > 0)\n', '    if (NO)\n'),
    'drawer-width-unbounded': ('window', 'MAX([first drawer].minContentSize.width, MIN(width, [first drawer].maxContentSize.width))', 'width'),
    # The drawer came back on the side AppKit prefers, and off the screen when the window left full screen.
    'drawer-side-not-kept': ('window', '    if (chosen == NSDrawerOpenState || chosen == NSDrawerOpeningState)\n', '    if (NO)\n'),
    'drawer-side-not-restored': ('window', '        TSDrawerKeepRestoredEdge([first drawer], (NSRectEdge)edge);\n', '        ;\n'),
    'side-of-closed-drawer-kept': ('window', '    if (chosen == NSDrawerOpenState || chosen == NSDrawerOpeningState)\n', '    if (YES)\n'),
    # At the top of a page the page before it became the current one on macOS 14 and 15.
    'current-page-not-kept': ('view', '    if (place.hasCurrentPage)\n        [coder encodeInteger', '    if (NO)\n        [coder encodeInteger'),
    'current-page-not-restored': ('view', '    if ([coder containsValueForKey:TSPreviewStateKey(prefix, @"CurrentPageIndex")]) {', '    if (NO) {'),
    'current-page-lost-at-the-end': ('view', '        TSPreviewPaneRestore(self, place);\n    PDFPage *home', '        { place.hasCurrentPage = NO; TSPreviewPaneRestore(self, place); }\n    PDFPage *home'),
    'pdf-alone-opened-anywhere': ('window', '            TSDrawerOpenRestored(drawer);\n', '            [drawer open];\n'),
    'current-page-unbounded': ('view', 'current >= 0 && (NSUInteger)current < pageCount', 'YES'),
    'drawer-pane-not-kept': ('window', 'encodeBool:first.drawerPanes.showsAnnotations', 'encodeBool:NO'),
    'drawer-set-after-opening': ('window',
        ['    [self restoreDrawerContentsWithCoder:coder];\n', '    [self restorePreviewStateWithCoder:coder];\n}'],
        ['', '    [self restoreDrawerContentsWithCoder:coder];\n    [self restorePreviewStateWithCoder:coder];\n}']),
    'annotation-list-not-kept': ('window', '    if (annotationList.count)\n', '    if (NO)\n'),
    'annotation-list-not-restored': ('window', '        [first.drawerPanes.list restoreState:annotationList];\n', '        ;\n'),
    'annotation-list-before-turning': ('window',
        ['        [first.drawerPanes.list restoreState:annotationList];\n', '    // The pages turned as they were, before any place on them is put back.\n'],
        ['        ;\n', '    [first.drawerPanes.list restoreState:[coder decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], [NSNumber class], nil] forKey:TSPreviewAnnotationListKey]];\n']),
    # The searches of the drawer.
    'annotation-search-not-kept': ('window', 'if (first.drawerPanes.list.search.length)', 'if (NO)'),
    'annotation-search-after-place': ('window',
        ['        first.drawerPanes.list.search = annotationSearch;\n', '    [first restorePreviewDisplayWithCoder:coder prefix:@"TSPreviewFirst"];\n'],
        ['        ;\n', '    first.drawerPanes.list.search = [coder decodeObjectOfClass:[NSString class] forKey:TSPreviewAnnotationSearchKey];\n    [first restorePreviewDisplayWithCoder:coder prefix:@"TSPreviewFirst"];\n']),
    'searches-need-pdf': ('window', '    // The two searches of the drawer, also', '    if (![[first document] pageCount]) return;\n    // The two searches of the drawer, also'),
    'drawer-search-not-kept': ('window', 'if ([first drawerSearch].length)', 'if (NO)'),
    'drawer-search-not-restored': ('window', '        first.drawerSearch = drawerSearch;\n', '        ;\n'),
    'drawer-not-searched-again': ('window', '    [first searchDrawerAgain];\n', ''),
    'annotation-bar-not-kept': ('window', 'encodeBool:self.myDocument.annotationBar.attachedWindow != nil', 'encodeBool:NO'),
    'annotation-bar-not-restored': ('window', '        [document showAnnotationBar];\n', '        ;\n'),
    # #71 follow-up: what the drawer shows of the outline after the next launch.
    'drawer-layout-not-kept': ('window', '    if (drawerState.count)\n', '    if (NO)\n'),
    'drawer-layout-not-restored': ('window', '        [one.outlineExpansion restoreState:drawerState];\n', ''),
    # The audit: restored before the page and the part in use scrolled the outline, the position was lost.
    'drawer-layout-restored-first': ('window',
        ['        [one finishRestoringPreview];\n        if (window.windowIsSplit) {', '        [one.outlineExpansion restoreState:drawerState];\n    });'],
        ['        [one.outlineExpansion restoreState:drawerState];\n        [one finishRestoringPreview];\n        if (window.windowIsSplit) {', '    });']),
    'frame-not-restored': ('window', '    if (frame.length)\n', '    if (NO)\n'),
    'old-state-taken': ('window', " || ![coder containsValueForKey:@\"TSPreviewFirstPageStyle\"]) return NO;", ') return NO;'),
    # The first audit: the pages came back unturned.
    'mouse-tool-not-kept': ('window', '    if ([first mouseTool] > 0)\n', '    if (NO)\n'),
    'mouse-tool-not-restored': ('window', '    if ([coder containsValueForKey:@"TSPreviewMouseTool"]) {', '    if (NO) {'),
    'mouse-tool-toolbars-not-shown': ('window', '            [document showMouseToolInToolbars:tool];\n', ''),
    'rotation-lost': ('window', '    if ([coder containsValueForKey:@"TSPreviewRotation"] || [coder containsValueForKey:@"TSPreviewPageRotations"]) {\n', '    if (NO) {\n'),
    # The pages turned one by one (#81).
    'page-rotations-not-kept': ('window', '    if (pageRotations.count)\n        [coder encodeObject:pageRotations forKey:@"TSPreviewPageRotations"];\n', ''),
    'page-rotations-twice': ('view', '        NSInteger change = [owner userRotationOfPageAtIndex:i] - before[i].integerValue;\n', '        NSInteger change = [owner userRotationOfPageAtIndex:i];\n'),
    'page-unbounded': ('view', 'MIN((NSUInteger)index, pageCount - 1)', '(NSUInteger)index'),
    'content-width-not-fitted': ('view', '    if (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH)\n        [self fitContentWidth];\n', ''),
    # The first audit: the magnification set afterwards made Actual Size and Fit to Content Width fixed.
    'option-before-magnification': ('view',
        '    if (autoScales)\n        [self setAutoScales:YES];\n    else if (scale > 0) {\n        [self setAutoScales:NO];\n        [self setMagnification:scale];\n    }\n'
        '    // After the magnification, which makes it fixed: Actual Size and Fit to Content Width stay\n    // chosen; the latter is fitted again once the window is laid out.\n'
        '    if (resize >= NEW_PDF_ACTUAL_SIZE && resize <= NEW_PDF_FIT_TO_CONTENT_WIDTH)\n        resizeOption = resize;\n',
        '    if (resize >= NEW_PDF_ACTUAL_SIZE && resize <= NEW_PDF_FIT_TO_CONTENT_WIDTH)\n        resizeOption = resize;\n'
        '    if (autoScales)\n        [self setAutoScales:YES];\n    else if (scale > 0) {\n        [self setAutoScales:NO];\n        [self setMagnification:scale];\n    }\n'),
    'popup-lost': ('view', '    if (popup && popupPage.document == [self document]) {', '    if (NO) {'),
    # The second audit: a popup away from its place no longer went back to it.
    'away-place-lost': ('view', '    [coder encodeInteger:(NSInteger)index forKey:TSPreviewStateKey(prefix, @"PopupHomePage")];\n', ''),
    # The third audit: with the page it was brought to gone, an away popup was lost.
    'host-gone-loses-popup': ('view', '        if (current || home) {', '        if (current) {'),
    # The third audit: the other view's popup away from its place forgot it.
    'other-home-lost': ('view', '            [otherViewPinnedLinkPreview setAwayPlaceOnPage:otherHomePage rect:otherHome];', '            ;'),
    # The third audit: a narrower linked page above a wider next one showed the gray margin.
    # The fourth audit: a popup scrolled onto its next page was moved back onto the linked page.
    'linked-page-only': ('popup', '            anchor = i;\n', '            anchor = 0;\n'),
    'same-pages-fitted': ('popup', '    if (same)\n', '    if (NO)\n'),
    # The fifth audit: one page narrower, the whole image as wide as before, went unnoticed.
    'image-size-only': ('popup', '        same = [coder containsValueForKey:key] && NSEqualSizes([coder decodeSizeForKey:key], rects[i].size);', '        same = YES;'),
    # The fifth audit: a part within a lower next page went on onto the linked page.
    # A part across the gap kept from the bottom of its page left the gap when the next page got lower.
    'gap-ignored': ('popup', '            acrossGap = YES;\n            fromGap = [coder decodeDoubleForKey:gap];\n            source.origin.y = NSMaxY(rects[1]) + fromGap;\n', '            fromGap = 0;\n'),
    # The sixth audit: made smaller, a part across the gap left it.
    'gap-not-scaled': ('popup', '        CGFloat y = (below + above > 0 && room > 0) ? top - room * below / (below + above)\n                                                    : top + fromGap * NSHeight(source) / height;',
                       '        CGFloat y = top + fromGap;'),
    # The seventh audit: shrunk with its distance from the gap, a thin side fell into the gap.
    'gap-height-shrunk': ('popup', '        CGFloat y = (below + above > 0 && room > 0) ? top - room * below / (below + above)\n                                                    : top + fromGap * NSHeight(source) / height;',
                          '        CGFloat y = top + fromGap * NSHeight(source) / height;'),
    'strip-height': ('popup', '        bounds = rects[anchor];\n', '        bounds = NSMakeRect(NSMinX(rects[anchor]), 0, NSWidth(rects[anchor]), size.height);\n'),
    # The fourth audit: away from a page turned a quarter, the popup came back upright.
    'away-turn-ignored': ('view', '            if (((home.rotation % 180) + 180) % 180 == 90)', '            if (NO)'),
    'strip-margin': ('popup', '        bounds = rects[anchor];\n', '        bounds = NSMakeRect(0, 0, size.width, size.height);\n'),
    # The second audit: pages of another size stretched the popup or lost it; a missing next page lost it.
    'source-cut': ('popup', '    source = TSLinkPreviewFitSource(source, bounds);', '    source = NSIntersectionRect(source, NSMakeRect(0, 0, size.width, size.height));'),
    'next-page-required': ('popup', '        if (!there) {\n            if (pages.count == 0) return nil;\n            break;\n        }', '        if (!there) return nil;'),
    'other-view-lost': ('view', '    if ([coder containsValueForKey:TSPreviewStateKey(other, @"PageStyle")]) {', '    if (NO) {'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
view_source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')
window_source = (root / 'Sources/Windows/TSPreviewWindow.m').read_text(encoding='latin1')

def region(source, start_marker, end_marker):
    assert source.count(start_marker) == 1
    start = source.index(start_marker)
    end_start = source.index(end_marker, start)
    return source[start:closing_brace(source, source.index('{', end_start))]

# A source sets the width before it opens the drawer, too.
document_source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin1')
restoring = method(document_source, '- (void)restoreStateWithCoder:(NSCoder *)coder')
if not 0 < restoring.find('[self.pdfKitWindow restoreDrawerContentsWithCoder: coder];') < restoring.find('[self restoreDrawerOpen:'):
    sys.exit('FAIL: a source does not restore the width of the drawer before it opens it')

# The part: its state, place, popup, other view and rotation (MyPDFKitView.m).
view_text = region(view_source, '// Restoring the Preview on the next launch of TeXShop, as macOS does', '- (void)previewStateChanged')
# The product's own magnification and pinning, which the restoration goes through.
view_methods = [method(view_source, s) for s in ('- (void)setScaleFactor:(CGFloat)scale',
                                                 '- (void)setMagnification: (double)magnification',
                                                 '- (BOOL)placePinnedLinkPreview:(TSLinkPreviewView *)preview windowFrame:(NSRect)frame')]
# The window: split, part in use, rotation, arrangement, and the restorable state of a PDF opened by
# itself (TSPreviewWindow.m); the class method that asks NSDocumentController to reopen the file is left out.
window_text = region(window_source, '#pragma mark - The Preview on the next launch (#71)', '- (void)restoreStateWithCoder:(NSCoder *)coder\n{\n    [super')
fragments = [('statements: the state of a part', view_source, view_text),
             ('statements: the state of the window', window_source, window_text)] + \
            [('complete method: ' + m.split('\n')[0], view_source, m) for m in view_methods]
popup_source = (root / 'Sources/Preview/TSLinkPreviewView.m').read_text(encoding='latin1')
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    if which == 'popup':
        popup_source = replace_counted(popup_source, old, new, args.mutation)
    elif which == 'window':
        for o, n in (zip(old, new) if isinstance(old, list) else [(old, new)]):
            window_text = replace_counted(window_text, o, n, args.mutation)
    else:
        view_text = replace_counted(view_text, old, new, args.mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewPanePlace.h"
#import "TSPreviewScrollerKeeper.h"
#import "TSLinkPreviewView.h"
#import "TSOutlineExpansion.h"
#import "TSLinkPreviewGeometry.h"
#import "globals.h"
#import "TSDrawerPlace.h"

@interface TestBar : NSObject
@property (strong) NSWindow *attachedWindow;
@end
@implementation TestBar
@end
@interface TestDocument : NSObject
@property (strong) NSNumber *previewBookOverride, *previewDirectionOverride;
@property (strong) NSURL *fileURL;
@property NSInteger invalidations, layoutUpdates, toolbarTool;
@property BOOL useFullSplitWindow;
@property (strong) TestBar *annotationBar;
@property (weak) PDFView *shownPart;
@property CGFloat scaleWhenBarShown;
- (void)showAnnotationBar;
- (void)invalidateRestorableState;
- (void)updatePreviewLayoutControls;
- (void)showMouseToolInToolbars:(NSInteger)tool;
// The console has its own test, run-console-restore.py.
- (void)encodeConsoleWithCoder:(NSCoder *)coder;
- (void)restoreConsoleWithCoder:(NSCoder *)coder;
@end
@implementation TestDocument
- (void)showMouseToolInToolbars:(NSInteger)tool { self.toolbarTool = tool; }
- (void)showAnnotationBar { self.annotationBar = [TestBar new]; self.annotationBar.attachedWindow = [NSWindow new]; self.scaleWhenBarShown = self.shownPart.scaleFactor; }
- (void)invalidateRestorableState { self.invalidations++; }
- (void)updatePreviewLayoutControls { self.layoutUpdates++; }
- (void)encodeConsoleWithCoder:(NSCoder *)coder { }
- (void)restoreConsoleWithCoder:(NSCoder *)coder { }
@end
#define TSDocument TestDocument

// The panes of the drawer: only which one is shown matters here.
@interface TestList : NSObject
@property (copy) NSDictionary *restorableState;
@property (copy) void (^restored)(void);
@property (nonatomic, copy) NSString *search;
- (void)restoreState:(NSDictionary *)state;
@end
@implementation TestList
// As the list does: a search gives up the place that is waited for.
- (void)setSearch:(NSString *)search { _search = [search copy]; self.restorableState = nil; }
- (void)restoreState:(NSDictionary *)state { self.restorableState = state; if (self.restored) self.restored(); }
@end
@interface TestPanes : NSObject
@property BOOL showsAnnotations;
@property (strong) TestList *list;
@end
@implementation TestPanes
- (instancetype)init { self = [super init]; _list = [TestList new]; return self; }
@end

@interface MyPDFKitView : PDFView {
@public
    NSInteger pageStyle, firstPageStyle, resizeOption, totalRotation, scaleMag, mouseMode;
    BOOL _fittingContentWidth;
    id myScale, smyScale, myScale1, myStepper, smyStepper, myStepper1;
    TSLinkPreviewView *pinnedLinkPreview;
    TSPreviewPanePlace otherViewPlace;
    NSInteger otherViewPageStyle, otherViewFirstPageStyle, otherViewResizeOption;
    BOOL otherViewAutoScales;
    CGFloat otherViewScale;
    PDFSelection *otherViewSelection;
    TSLinkPreviewView *otherViewPinnedLinkPreview;
    NSRect otherViewPinnedLinkPreviewFrame;
    __weak PDFPage *otherViewPinnedLinkPreviewPage;
    NSMutableDictionary<NSNumber *, NSNumber *> *pageRotations;
    TSPreviewPanePlace restoringPlace;
    TSLinkPreviewView *restoringPopup;
    PDFPage *restoringPopupPage, *restoringPopupHome;
    NSRect restoringPopupOnPage, restoringPopupHomeOnPage;
}
@property (weak) TestDocument *myDocument;
@property (weak) id myPDFWindow;
@property BOOL oldUsed;
@property (strong) TSOutlineExpansion *outlineExpansion;
@property (strong) NSOutlineView *outlineToScroll;
@property (strong) TestPanes *drawerPanes;
@property (copy) NSString *drawerSearch, *searchedFor;
@property (strong) NSMutableArray<NSNumber *> *pagesGoneTo;
- (void)searchDrawerAgain;
@property NSInteger handlingLink, arrangements, contentWidthFits, activations, otherViewObserved;
- (void)applyPreviewArrangement;
- (void)becomeActiveView;
- (BOOL)hasPinnedLinkPreview;
- (void)encodePreviewStateWithCoder:(NSCoder *)coder prefix:(NSString *)prefix;
- (BOOL)restorePreviewDisplayWithCoder:(NSCoder *)coder prefix:(NSString *)prefix;
- (void)finishRestoringPreview;
- (NSInteger)mouseTool;
- (void)changeMouseMode:(id)sender;
- (NSInteger)previewRotation;
- (NSDictionary<NSNumber *, NSNumber *> *)previewPageRotations;
- (void)restorePreviewRotation:(NSInteger)rotation pages:(NSDictionary<NSNumber *, NSNumber *> *)pages;
- (BOOL)placePinnedLinkPreview:(TSLinkPreviewView *)preview windowFrame:(NSRect)frame;
- (void)setMagnification:(double)magnification;
@end

// AppKit's own part of a window's restorable state needs AppKit's coder; it is left out here.
@interface AppKitStateWindow : NSWindow
@end
@implementation AppKitStateWindow
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder {}
- (void)restoreStateWithCoder:(NSCoder *)coder {}
@end

@interface TestWindow : AppKitStateWindow <NSWindowRestoration>
@property BOOL windowIsSplit, horizontal;
@property (strong) PDFView *myPDFKitView, *myPDFKitView2, *activeView;
@property (strong) NSSplitView *pdfKitSplitView;
@property (strong) TestDocument *myDocument;
@property NSInteger splits;
- (void)changeMouseMode:(id)sender;
- (void)encodePreviewStateWithCoder:(NSCoder *)coder;
- (BOOL)restorePreviewStateWithCoder:(NSCoder *)coder;
@end
#define TSPreviewWindow TestWindow
static void TSSplitToggleItemsFollowSplit(void) {}

// The outline drawer: whether it is out and how wide it is, with the limits of the nib.
@interface TestDrawer : NSObject
@property NSInteger state;
@property NSSize contentSize, minContentSize, maxContentSize;
@property CGFloat widthWhenOpened;
@property NSRectEdge edge;
@property NSInteger restoredEdge, openedRestored;
- (void)open;
- (void)close;
@end
@implementation TestDrawer
- (instancetype)init { self = [super init]; _contentSize = NSMakeSize(200, 200); _minContentSize = NSMakeSize(50, 50); _maxContentSize = NSMakeSize(600, 400); _restoredEdge = -1; return self; }
- (void)open { self.state = NSDrawerOpenState; self.widthWhenOpened = self.contentSize.width; }
- (void)close { self.state = NSDrawerClosedState; }
@end
// The side is chosen in TSDrawerSide.m, which run-drawer-side.py checks.
static void TSDrawerKeepRestoredEdge(id drawer, NSRectEdge edge) { [(TestDrawer *)drawer setRestoredEdge:(NSInteger)edge]; }
static void TSDrawerOpenRestored(id drawer) { ((TestDrawer *)drawer).openedRestored++; [(TestDrawer *)drawer open]; }
static TestDrawer *drawerOf(MyPDFKitView *v) {
    static const void *key = &key;
    TestDrawer *d = objc_getAssociatedObject(v, key);
    if (!d) { d = [TestDrawer new]; objc_setAssociatedObject(v, key, d, OBJC_ASSOCIATION_RETAIN); }
    return d;
}

// Fit to Content Width's measuring (#62) is not under test here.
void TSContentWidthNoteDrawingDiverged(PDFDocument *document) {}

@implementation MyPDFKitView
- (void)measureContentLater {}
- (void)searchDrawerAgain { self.searchedFor = self.drawerSearch; }
// As the production methods: the tool of the mouse, and the choice of one by a menu item's tag.
- (NSInteger)mouseTool { return mouseMode; }
- (void)changeMouseMode:(id)sender { mouseMode = [sender tag]; }
- (NSDrawer *)drawer { return (NSDrawer *)drawerOf(self); }
- (void)goToPage:(PDFPage *)page { [self.pagesGoneTo addObject:@([self.document indexForPage:page])]; [super goToPage:page]; }
- (void)setupPageStyle {
    switch (pageStyle) {
        case PDF_SINGLE_PAGE_STYLE: self.displayMode = kPDFDisplaySinglePage; break;
        case PDF_TWO_PAGE_STYLE: self.displayMode = kPDFDisplayTwoUp; break;
        case PDF_MULTI_PAGE_STYLE: self.displayMode = kPDFDisplaySinglePageContinuous; break;
        case PDF_DOUBLE_MULTI_PAGE_STYLE: self.displayMode = kPDFDisplayTwoUpContinuous; break;
    }
}
- (void)scaleChanged:(NSNotification *)notification {}
- (void)cleanupMarqueeKeepingPinnedLinkPreview {}
- (void)killTransientLinkPreview {}
- (void)observeLinkPreviewEvents {}
- (void)fitContentWidth { self.contentWidthFits++; }
- (void)becomeActiveView {
    ((TestWindow *)self.window).activeView = self; self.activations++;
    // As showPageInOutline: does for the part in use: the outline is scrolled to the entry of the page.
    [self.outlineToScroll scrollRowToVisible:0];
}
- (void)applyPreviewArrangement { self.arrangements++; }
- (void)otherViewDocumentChanged:(NSNotification *)notification { self.otherViewObserved++; }
- (BOOL)hasPinnedLinkPreview { return pinnedLinkPreview.superview != nil; }
PRODUCTIONVIEWMETHODS
VIEWMETHODS
@end

@implementation TestWindow
- (void)mainSplitPdfKitWindow {
    self.windowIsSplit = YES;
    self.splits++;
    NSSplitView *s = self.pdfKitSplitView;
    CGFloat whole = (s.isVertical ? NSWidth(s.bounds) : NSHeight(s.bounds)) - s.dividerThickness;
    [s setPosition:round(whole / 2) ofDividerAtIndex:0];
    [s adjustSubviews];
}
- (void)showActivePart {}
- (void)changeMouseMode:(id)sender {
    [(MyPDFKitView *)self.myPDFKitView changeMouseMode:sender];
    [(MyPDFKitView *)self.myPDFKitView2 changeMouseMode:sender];
}
+ (void)restoreWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state
                  completionHandler:(void (^)(NSWindow *, NSError *))completionHandler { completionHandler(nil, nil); }
WINDOWMETHODS
@end

static void check(BOOL ok, NSString *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
static BOOL near(CGFloat a, CGFloat b, CGFloat d) { return fabs(a - b) <= d; }
static void pump(void) {
    for (int i = 0; i < 5; i++) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}
// Pages of the given sizes.
static PDFDocument *pagesOfSizes(NSArray<NSValue *> *sizes) {
    PDFDocument *document = [[PDFDocument alloc] init];
    for (NSUInteger i = 0; i < sizes.count; i++) {
        NSSize size = sizes[i].sizeValue;
        NSImage *image = [[NSImage alloc] initWithSize:size];
        [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, size.width, size.height)); [image unlockFocus];
        [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    }
    return [[PDFDocument alloc] initWithData:document.dataRepresentation];
}
// Pages of the given widths, 792 points high.
static PDFDocument *pagesOfWidths(NSArray<NSNumber *> *widths) {
    PDFDocument *document = [[PDFDocument alloc] init];
    for (NSUInteger i = 0; i < widths.count; i++) {
        NSSize size = NSMakeSize(widths[i].doubleValue, 792);
        NSImage *image = [[NSImage alloc] initWithSize:size];
        [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, size.width, size.height)); [image unlockFocus];
        [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    }
    return [[PDFDocument alloc] initWithData:document.dataRepresentation];
}
static PDFDocument *book(NSInteger pages) {
    PDFDocument *document = [[PDFDocument alloc] init];
    for (NSInteger i = 0; i < pages; i++) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(612, 792)];
        [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, 612, 792)); [image unlockFocus];
        [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    }
    return [[PDFDocument alloc] initWithData:document.dataRepresentation];
}

// A Preview window as TeXShop opens it: not split, MultiPage, Fit to Window.

// The drawer's outline in a split view above the search results, with an outline of 30 entries
// that have a child each when open; never shown.
@interface TestOutlineSource : NSObject <NSOutlineViewDataSource>
@property (strong) PDFOutline *root;
@end
@implementation TestOutlineSource
- (instancetype)init {
    self = [super init];
    self.root = [[PDFOutline alloc] init];
    for (int i = 0; i < 30; i++) {
        PDFOutline *chapter = [[PDFOutline alloc] init];
        chapter.label = [NSString stringWithFormat:@"Chapter %d", i];
        PDFOutline *section = [[PDFOutline alloc] init];
        section.label = [NSString stringWithFormat:@"Section %d", i];
        [chapter insertChild:section atIndex:0];
        [self.root insertChild:chapter atIndex:(NSUInteger)i];
    }
    return self;
}
- (NSInteger)outlineView:(NSOutlineView *)v numberOfChildrenOfItem:(id)item { return item ? [(PDFOutline *)item numberOfChildren] : [self.root numberOfChildren]; }
- (id)outlineView:(NSOutlineView *)v child:(NSInteger)i ofItem:(id)item { return item ? [(PDFOutline *)item childAtIndex:i] : [self.root childAtIndex:i]; }
- (BOOL)outlineView:(NSOutlineView *)v isItemExpandable:(id)item { return [(PDFOutline *)item numberOfChildren] > 0; }
- (id)outlineView:(NSOutlineView *)v objectValueForTableColumn:(NSTableColumn *)c byItem:(id)item { return [(PDFOutline *)item label]; }
@end
static NSOutlineView *drawerOutline(TestOutlineSource *source, NSScrollView **scrollOut) {
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 240, 400)];
    split.vertical = NO; split.dividerStyle = NSSplitViewDividerStyleThin;
    NSView *top = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 200)];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:top.bounds];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:scroll.bounds];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"label"];
    [outline addTableColumn:column]; outline.outlineTableColumn = column; outline.headerView = nil;
    outline.dataSource = source;
    scroll.documentView = outline;
    [top addSubview:scroll];
    [split addSubview:top];
    [split addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 200)]];
    // A window that is never ordered front.
    NSWindow *window = [[NSWindow alloc] initWithContentRect:split.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView = split;
    objc_setAssociatedObject(split, "keep", window, OBJC_ASSOCIATION_RETAIN);
    *scrollOut = scroll;
    return outline;
}

static TestWindow *preview(PDFDocument *document) {
    TestWindow *w = [[TestWindow alloc] initWithContentRect:NSMakeRect(100, 100, 700, 760)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    w.myDocument = [TestDocument new];
    w.myDocument.fileURL = [NSURL fileURLWithPath:@"/tmp/issue71-paper.pdf"];
    NSSplitView *s = [[NSSplitView alloc] initWithFrame:w.contentView.bounds];
    s.dividerStyle = NSSplitViewDividerStyleThin;
    w.pdfKitSplitView = s;
    MyPDFKitView *parts[2];
    for (int i = 0; i < 2; i++) {
        MyPDFKitView *v = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 700, 380)];
        v.myDocument = w.myDocument;
        v.myPDFWindow = w;
        v->pageStyle = PDF_MULTI_PAGE_STYLE; v->firstPageStyle = PDF_FIRST_LEFT; v->resizeOption = NEW_PDF_FIT_TO_WINDOW;
        [v setupPageStyle];
        v.document = document;
        v.autoScales = YES;
        [s addSubview:v];
        parts[i] = v;
    }
    w.contentView = s;
    w.myPDFKitView = parts[0]; w.myPDFKitView2 = parts[1]; w.activeView = parts[0];
    [s setPosition:NSHeight(s.bounds) ofDividerAtIndex:0];
    [s adjustSubviews];
    [w layoutIfNeeded];
    return w;
}
static void scrollTo(PDFView *v, NSInteger index, CGFloat y) {
    [v goToDestination:[[PDFDestination alloc] initWithPage:[v.document pageAtIndex:index] atPoint:NSMakePoint(0, y)]];
    [v layoutDocumentView];
}
static NSData *archive(void (^encode)(NSKeyedArchiver *)) {
    NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
    encode(a);
    [a finishEncoding];
    return a.encodedData;
}
static NSKeyedUnarchiver *unarchiver(NSData *data) {
    NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL];
    u.requiresSecureCoding = YES;
    return u;
}
static CGFloat share(TestWindow *w) {
    NSSplitView *s = w.pdfKitSplitView;
    NSRect a = s.subviews[0].frame, b = s.subviews[1].frame;
    CGFloat one = s.isVertical ? NSWidth(a) : NSHeight(a), two = s.isVertical ? NSWidth(b) : NSHeight(b);
    return one / (one + two);
}
static void setShare(TestWindow *w, CGFloat value) {
    NSSplitView *s = w.pdfKitSplitView;
    [s setPosition:round(((s.isVertical ? NSWidth(s.bounds) : NSHeight(s.bounds)) - s.dividerThickness) * value) ofDividerAtIndex:0];
    [s adjustSubviews];
}
static void samePlace(PDFView *a, PDFView *b, NSString *what) {
    TSPreviewPanePlace p = TSPreviewPaneCapture(a), q = TSPreviewPaneCapture(b);
    check(p.valid && q.valid && p.pageIndex == q.pageIndex && near(p.pagePoint.y, q.pagePoint.y, 2) && near(p.pagePoint.x, q.pagePoint.x, 2),
          [NSString stringWithFormat:@"%@: the same place (page %lu at %@, not page %lu at %@)", what, (unsigned long)p.pageIndex + 1,
           NSStringFromPoint(p.pagePoint), (unsigned long)q.pageIndex + 1, NSStringFromPoint(q.pagePoint)]);
}
// A popup of the link to page `index`, going on with the next page, pinned in the part.
static TSLinkPreviewView *pin(MyPDFKitView *v, NSUInteger index, NSRect windowFrame, NSRect source) {
    NSArray *pages = @[[v.document pageAtIndex:index], [v.document pageAtIndex:index + 1]];
    NSSize a, b; CGAffineTransform t;
    TSLinkPreviewPageGeometry(pages[0], &a, &t); TSLinkPreviewPageGeometry(pages[1], &b, &t);
    NSRect rects[2];
    NSSize size = TSLinkPreviewStrip(a, b, &rects[0], &rects[1]);
    TSLinkPreviewView *popup = [[TSLinkPreviewView alloc] initWithFrame:NSZeroRect image:TSLinkPreviewStripImage(pages, rects, size)
                                                                  source:source pageSize:size pages:pages pageRects:rects];
    popup.pageLabel = [NSString stringWithFormat:@"Page %lu", (unsigned long)index + 1];
    check([v placePinnedLinkPreview:popup windowFrame:windowFrame], @"fixture: the popup is pinned");
    return popup;
}
static NSArray *popupPages(TSLinkPreviewView *popup) {
    NSData *data = archive(^(NSKeyedArchiver *a) { [popup encodeContentWithCoder:a prefix:@"P"]; });
    return [unarchiver(data) decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"PPages"];
}
// The popup's frame on the page under its upper left corner, as TeXShop keeps it on its page.
static NSString *popupPlace(MyPDFKitView *v, TSLinkPreviewView *popup) {
    NSRect frame = [v convertRect:popup.frame fromView:popup.superview];
    PDFPage *page = [v pageForPoint:NSMakePoint(NSMinX(frame), v.isFlipped ? NSMinY(frame) : NSMaxY(frame)) nearest:YES];
    NSRect r = [v convertRect:frame toPage:page];
    return [NSString stringWithFormat:@"page %lu %.0f %.0f %.0f %.0f", (unsigned long)[v.document indexForPage:page] + 1,
            NSMinX(r), NSMinY(r), NSWidth(r), NSHeight(r)];
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    PDFDocument *pdf = book(7);

    for (NSNumber *sideBySide in @[@NO, @YES]) {
        NSString *name = sideBySide.boolValue ? @"side by side" : @"top and bottom";
        // The Preview as the user left it: split, each part with its own display format, place and popup.
        TestWindow *before = preview(pdf);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView, *two = (MyPDFKitView *)before.myPDFKitView2;
        one->pageStyle = PDF_DOUBLE_MULTI_PAGE_STYLE; [one setupPageStyle];
        one.autoScales = NO; [one setMagnification:1.4];
        [before.pdfKitSplitView setVertical:sideBySide.boolValue];
        before.horizontal = !sideBySide.boolValue;
        [before mainSplitPdfKitWindow];
        setShare(before, 0.35);
        two->pageStyle = PDF_SINGLE_PAGE_STYLE; [two setupPageStyle];
        two.autoScales = NO; [two setMagnification:0.9];
        [before layoutIfNeeded];
        scrollTo(one, 1, 400); scrollTo(two, 4, 300);
        NSRect oneFrame = [one convertRect:one.bounds toView:nil], twoFrame = [two convertRect:two.bounds toView:nil];
        TSLinkPreviewView *p1 = pin(one, 2, NSMakeRect(NSMinX(oneFrame) + 30, NSMinY(oneFrame) + 40, 180, 90), NSMakeRect(40, 700, 360, 180));
        TSLinkPreviewView *p2 = pin(two, 5, NSMakeRect(NSMinX(twoFrame) + 20, NSMinY(twoFrame) + 30, 150, 80), NSMakeRect(10, 900, 300, 160));
        before.activeView = two;
        before.myDocument.previewDirectionOverride = @YES;
        before.myDocument.previewBookOverride = @NO;
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });

        // The next launch: the PDF is opened again in a Preview as TeXShop opens it.
        TestWindow *after = preview(pdf);
        MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView, *a2 = (MyPDFKitView *)after.myPDFKitView2;
        check([after restorePreviewStateWithCoder:unarchiver(state)], [name stringByAppendingString:@": the state is restored"]);
        pump();
        check(after.windowIsSplit && after.splits == 1 && after.horizontal == !sideBySide.boolValue
              && after.pdfKitSplitView.isVertical == sideBySide.boolValue, [name stringByAppendingString:@": the window is split the same way"]);
        check(near(share(after), share(before), 0.01), [NSString stringWithFormat:@"%@: the divider is where it was (%.3f, not %.3f)",
                                                       name, share(before), share(after)]);
        check(after.activeView == a2 && a2.activations == 1, [name stringByAppendingString:@": the second part is in use again"]);
        check(a1->pageStyle == PDF_DOUBLE_MULTI_PAGE_STYLE && a1.displayMode == kPDFDisplayTwoUpContinuous
              && a2->pageStyle == PDF_SINGLE_PAGE_STYLE && a2.displayMode == kPDFDisplaySinglePage,
              [name stringByAppendingString:@": each part has its display format"]);
        check(!a1.autoScales && near(a1.scaleFactor, 1.4, 0.001) && !a2.autoScales && near(a2.scaleFactor, 0.9, 0.001)
              && a1->resizeOption == NEW_PDF_FIT_TO_NONE, [name stringByAppendingString:@": each part has its magnification"]);
        samePlace(one, a1, [name stringByAppendingString:@", first part"]);
        samePlace(two, a2, [name stringByAppendingString:@", second part"]);
        TSLinkPreviewView *r1 = a1->pinnedLinkPreview, *r2 = a2->pinnedLinkPreview;
        check(r1.pinned && r2.pinned && [a1 hasPinnedLinkPreview] && [a2 hasPinnedLinkPreview], [name stringByAppendingString:@": each part has its pinned popup"]);
        check([popupPages(r1) isEqual:popupPages(p1)] && [popupPages(r2) isEqual:popupPages(p2)] && [r1.pageLabel isEqual:@"Page 3"]
              && NSEqualRects(r1.source, p1.source) && NSEqualRects(r2.source, p2.source),
              [name stringByAppendingString:@": each popup shows the same part of the same pages, with its label"]);
        check([popupPlace(a1, r1) isEqual:popupPlace(one, p1)] && [popupPlace(a2, r2) isEqual:popupPlace(two, p2)],
              [NSString stringWithFormat:@"%@: each popup is at its place on its page (%@, not %@)", name, popupPlace(one, p1), popupPlace(a1, r1)]);
        check([after.myDocument.previewDirectionOverride isEqual:@YES] && [after.myDocument.previewBookOverride isEqual:@NO]
              && a1.arrangements == 1 && a2.arrangements == 1, [name stringByAppendingString:@": the Two-Page Arrangement chosen comes back"]);
        check(after.myDocument.layoutUpdates >= 1, [name stringByAppendingString:@": the toolbar follows"]);
        [before close]; [after close];
    }

    // A divider pushed to an end stays there.
    for (NSNumber *end in @[@0, @1]) for (NSNumber *sideBySide in @[@NO, @YES]) {
        TestWindow *before = preview(pdf);
        [before.pdfKitSplitView setVertical:sideBySide.boolValue];
        before.horizontal = !sideBySide.boolValue;
        [before mainSplitPdfKitWindow];
        setShare(before, end.doubleValue);
        CGFloat saved = share(before);
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        TestWindow *after = preview(pdf);
        [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
        check(near(share(after), saved, 0.01), [NSString stringWithFormat:@"a divider pushed to %@ (%@) stays there (%.3f, not %.3f)",
                                                end.boolValue ? @"the end" : @"the start", sideBySide.boolValue ? @"side by side" : @"top and bottom",
                                                saved, share(after)]);
    }

    {   // Not split, Fit to Width (the magnification fits the window again), the document's own arrangement,
        // and the other view of Switch Views with its own display, place and popup.
        TestWindow *before = preview(pdf);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        one->pageStyle = PDF_SINGLE_PAGE_STYLE; [one setupPageStyle];
        one->resizeOption = NEW_PDF_FIT_TO_WIDTH; one.autoScales = YES;
        scrollTo(one, 2, 500);
        TSLinkPreviewView *other = pin(one, 4, NSMakeRect(130, 140, 160, 100), NSMakeRect(20, 800, 320, 200));
        // Switch Views as TeXShop does it: the popup goes with the view put aside.
        [other removeFromSuperview]; one->pinnedLinkPreview = nil;
        one.oldUsed = YES;
        one->otherViewPlace = (TSPreviewPanePlace){YES, 5, NSMakePoint(12, 345)};
        one->otherViewPageStyle = PDF_TWO_PAGE_STYLE; one->otherViewFirstPageStyle = PDF_FIRST_RIGHT;
        one->otherViewResizeOption = NEW_PDF_FIT_TO_NONE; one->otherViewAutoScales = NO; one->otherViewScale = 1.7;
        one->otherViewPinnedLinkPreview = other; one->otherViewPinnedLinkPreviewFrame = NSMakeRect(30, -200, 160, 100);
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        TestWindow *after = preview(pdf);
        after.myDocument.previewDirectionOverride = @YES;
        MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
        check([after restorePreviewStateWithCoder:unarchiver(state)], @"not split: the state is restored");
        pump();
        check(!after.windowIsSplit && after.splits == 0 && after.activeView == a1, @"not split: the window stays unsplit");
        check(a1->pageStyle == PDF_SINGLE_PAGE_STYLE && a1.autoScales && a1->resizeOption == NEW_PDF_FIT_TO_WIDTH, @"not split: Single Page, Fit to Width");
        samePlace(one, a1, @"not split");
        check(after.myDocument.previewDirectionOverride == nil, @"not split: the document's own arrangement is used again");
        check(![a1 hasPinnedLinkPreview], @"not split: no popup was pinned in the view shown");
        check(a1.oldUsed && a1->otherViewPlace.valid && a1->otherViewPlace.pageIndex == 5 && NSEqualPoints(a1->otherViewPlace.pagePoint, NSMakePoint(12, 345))
              && a1->otherViewPageStyle == PDF_TWO_PAGE_STYLE && a1->otherViewFirstPageStyle == PDF_FIRST_RIGHT
              && a1->otherViewResizeOption == NEW_PDF_FIT_TO_NONE && !a1->otherViewAutoScales && near(a1->otherViewScale, 1.7, 0.001),
              @"the other view of Switch Views comes back with its place, display format and magnification");
        check(a1->otherViewPinnedLinkPreview && [popupPages(a1->otherViewPinnedLinkPreview) isEqual:popupPages(other)]
              && NSEqualRects(a1->otherViewPinnedLinkPreview.source, other.source)
              && NSEqualRects(a1->otherViewPinnedLinkPreviewFrame, NSMakeRect(30, -200, 160, 100)),
              @"the other view comes back with its popup at its place");
        [[NSNotificationCenter defaultCenter] postNotificationName:PDFViewDocumentChangedNotification object:a1];
        check(a1.otherViewObserved == 1, @"a new PDF still closes the popup of the other view");

        // Actual Size and Fit to Content Width stay chosen; the latter is fitted again in the window shown.
        for (NSNumber *option in @[@(NEW_PDF_ACTUAL_SIZE), @(NEW_PDF_FIT_TO_CONTENT_WIDTH)]) {
            one.autoScales = NO; [one setMagnification:option.integerValue == NEW_PDF_ACTUAL_SIZE ? 1.0 : 1.2];
            one->resizeOption = option.integerValue;
            state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
            after = preview(pdf); a1 = (MyPDFKitView *)after.myPDFKitView;
            [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
            check(a1->resizeOption == option.integerValue, [NSString stringWithFormat:@"%@ stays chosen (%ld, not %ld)",
                  option.integerValue == NEW_PDF_ACTUAL_SIZE ? @"Actual Size" : @"Fit to Content Width", (long)option.integerValue, (long)a1->resizeOption]);
            check(a1.contentWidthFits == (option.integerValue == NEW_PDF_FIT_TO_CONTENT_WIDTH ? 1 : 0), @"Fit to Content Width is fitted again");
        }

        // The PDF has fewer pages since: its last page is shown, and a popup of pages no longer there is left out.
        one->resizeOption = NEW_PDF_FIT_TO_WIDTH; one.autoScales = YES;
        scrollTo(one, 6, 300);
        state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        after = preview(book(3)); a1 = (MyPDFKitView *)after.myPDFKitView;
        [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
        TSPreviewPanePlace shown = TSPreviewPaneCapture(a1);
        check(shown.valid && shown.pageIndex == 2, @"a shorter PDF shows its last page");
        check(a1->otherViewPinnedLinkPreview == nil, @"a popup of pages no longer there is left out");

        // A state saved by an earlier version has only the page: nothing here is restored.
        NSData *old = archive(^(NSKeyedArchiver *a) { [a encodeInteger:3 forKey:@"VisiblePDFPage"]; });
        after = preview(pdf); a1 = (MyPDFKitView *)after.myPDFKitView;
        check(![after restorePreviewStateWithCoder:unarchiver(old)] && a1->pageStyle == PDF_MULTI_PAGE_STYLE && a1.autoScales,
              @"an earlier version's state is left to the source's page restoration");
        // A Preview without a PDF keeps nothing.
        TestWindow *empty = preview(nil);
        NSData *none = archive(^(NSKeyedArchiver *a) { [empty encodePreviewStateWithCoder:a]; });
        check(![unarchiver(none) containsValueForKey:@"TSPreviewFirstPageStyle"], @"a Preview without a PDF keeps nothing");
        // Only the searches of the drawer, which wait there for a PDF (#122).
        MyPDFKitView *waiting = (MyPDFKitView *)empty.myPDFKitView;
        waiting.drawerPanes = [TestPanes new]; waiting.drawerPanes.list.search = @"remark"; waiting.drawerSearch = @"theorem";
        none = archive(^(NSKeyedArchiver *a) { [empty encodePreviewStateWithCoder:a]; });
        TestWindow *later = preview(pdf);
        MyPDFKitView *found = (MyPDFKitView *)later.myPDFKitView; found.drawerPanes = [TestPanes new];
        [later restoreDrawerContentsWithCoder:unarchiver(none)]; [later restorePreviewStateWithCoder:unarchiver(none)]; pump();
        check([found.drawerPanes.list.search isEqual:@"remark"] && [found.searchedFor isEqual:@"theorem"], @"but the searches of the drawer, for when the PDF is back");
    }

    {   // The pages turned by the user come back turned, and the place on them with them. With all pages
        // turned and none by itself, the state holds only the turn of all pages, as in 6.00 RC5 and earlier.
        PDFDocument *turned = book(7), *again = book(7);
        TestWindow *before = preview(turned);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        [one restorePreviewRotation:90 pages:nil];
        check([one previewRotation] == 90 && [turned pageAtIndex:3].rotation == 90, @"fixture: the pages are turned");
        scrollTo(one, 3, 200);
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        TestWindow *after = preview(again);
        MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
        [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
        check([a1 previewRotation] == 90 && [again pageAtIndex:0].rotation == 90 && [again pageAtIndex:6].rotation == 90,
              @"the pages come back turned, once");
        samePlace(one, a1, @"turned pages");
    }

    {   // Pages turned one by one come back as they were, on top of a turn of all pages (#81).
        PDFDocument *turned = book(7), *again = book(7);
        TestWindow *before = preview(turned);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        [one restorePreviewRotation:270 pages:@{@2: @90, @5: @180, @40: @90}];
        check([turned pageAtIndex:0].rotation == 270 && [turned pageAtIndex:2].rotation == 0 && [turned pageAtIndex:5].rotation == 90,
              @"fixture: single pages are turned on top of all pages");
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        TestWindow *after = preview(again);
        MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
        [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
        check([again pageAtIndex:0].rotation == 270 && [again pageAtIndex:2].rotation == 0 && [again pageAtIndex:5].rotation == 90
              && [again pageAtIndex:6].rotation == 270, @"the pages turned one by one come back turned, once");
        // A page beyond the end of the PDF keeps its turn for when it comes back after a typeset.
        check([[a1 previewPageRotations] isEqual:(@{@2: @90, @5: @180, @40: @90})], @"the turns of single pages come back, also beyond the last page");
        // Setting them again turns each page only by what changes for it.
        [a1 restorePreviewRotation:270 pages:@{@2: @90}];
        check([again pageAtIndex:2].rotation == 0 && [again pageAtIndex:5].rotation == 270, @"a page no longer turned by itself goes back to the turn of all pages");
    }

    {   // The tool of the mouse comes back, for both parts and the toolbars (#71).
        for (NSNumber *tool in @[@(NEW_MOUSE_MODE_SCROLL), @(NEW_MOUSE_MODE_SELECT_TEXT), @(NEW_MOUSE_MODE_MAG_GLASS_L), @(NEW_MOUSE_MODE_SELECT_PDF)]) {
            TestWindow *before = preview(pdf);
            [(MyPDFKitView *)before.myPDFKitView changeMouseMode:({ NSMenuItem *m = [NSMenuItem new]; m.tag = tool.integerValue; m; })];
            NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
            TestWindow *after = preview(pdf);
            MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
            a1->mouseMode = (tool.integerValue % 5) + 1;
            [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
            check(a1->mouseMode == tool.integerValue, [NSString stringWithFormat:@"the tool %@ comes back (not %ld)", tool, (long)a1->mouseMode]);
            check(((MyPDFKitView *)after.myPDFKitView2)->mouseMode == tool.integerValue, @"the second part follows the tool");
            check(after.myDocument.toolbarTool == tool.integerValue, @"the toolbars show the tool");
        }
        // A state without a tool leaves the one in use.
        TestWindow *plain = preview(pdf);
        MyPDFKitView *p1 = (MyPDFKitView *)plain.myPDFKitView;
        p1->mouseMode = 0;
        NSData *state = archive(^(NSKeyedArchiver *a) { [plain encodePreviewStateWithCoder:a]; });
        check(![unarchiver(state) containsValueForKey:@"TSPreviewMouseTool"], @"no tool is saved while none is chosen");
        TestWindow *after = preview(pdf);
        ((MyPDFKitView *)after.myPDFKitView)->mouseMode = NEW_MOUSE_MODE_SELECT_TEXT;
        [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
        check(((MyPDFKitView *)after.myPDFKitView)->mouseMode == NEW_MOUSE_MODE_SELECT_TEXT, @"a state without a tool keeps the tool in use");
    }

    {   // The drawer's outline: open sections, scroll position and the divider come back with the Preview (#71).
        TestWindow *before = preview(pdf);
        TestOutlineSource *sourceA = [TestOutlineSource new], *sourceB = [TestOutlineSource new];
        NSScrollView *scrollA = nil, *scrollB = nil;
        NSOutlineView *outlineA = drawerOutline(sourceA, &scrollA), *outlineB = drawerOutline(sourceB, &scrollB);
        MyPDFKitView *p1 = (MyPDFKitView *)before.myPDFKitView;
        p1.outlineExpansion = [[TSOutlineExpansion alloc] initWithOutlineView:outlineA];
        [p1.outlineExpansion reloadOutline];
        [outlineA expandItem:[outlineA child:7 ofItem:nil]];
        [outlineA expandItem:[outlineA child:2 ofItem:nil]];
        NSSplitView *splitA = (NSSplitView *)scrollA.superview.superview;
        [splitA setPosition:280 ofDividerAtIndex:0];
        // Scrolled down; a split window makes a part the one in use when it comes back, which scrolls the
        // outline to the entry of its page (the audit's finding).
        NSClipView *clipA = scrollA.contentView;
        [clipA scrollToPoint:NSMakePoint(0, 300)]; [scrollA reflectScrolledClipView:clipA];
        [before mainSplitPdfKitWindow];
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        TestWindow *after = preview(pdf);
        MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
        a1.outlineExpansion = [[TSOutlineExpansion alloc] initWithOutlineView:outlineB];
        a1.outlineToScroll = outlineB;
        [a1.outlineExpansion reloadOutline];
        check(outlineB.numberOfRows == 30, @"fixture: the outline is closed");
        [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
        check([outlineB isItemExpanded:[outlineB child:7 ofItem:nil]] && [outlineB isItemExpanded:[outlineB child:2 ofItem:nil]] && ![outlineB isItemExpanded:[outlineB child:3 ofItem:nil]],
              @"the open sections of the drawer's outline come back");
        check(clipA.bounds.origin.y > 200 && fabs(scrollB.contentView.bounds.origin.y - clipA.bounds.origin.y) < 0.5,
              [NSString stringWithFormat:@"the scroll position of the outline comes back, also after the part in use scrolled it (%.1f, was %.1f)",
               scrollB.contentView.bounds.origin.y, clipA.bounds.origin.y]);
        NSSplitView *splitB = (NSSplitView *)scrollB.superview.superview;
        check(fabs(NSHeight(splitB.subviews[0].frame) - NSHeight(splitA.subviews[0].frame)) < 1.5 && NSHeight(splitA.subviews[0].frame) > 250,
              [NSString stringWithFormat:@"the divider of the drawer comes back (%.1f, was %.1f)", NSHeight(splitB.subviews[0].frame), NSHeight(splitA.subviews[0].frame)]);
    }

    {   // At the top of a page, the top edge lies halfway between two pages: the place may be on the page
        // before. The page in use comes back all the same.
        TestWindow *before = preview(pdf);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        [one goToPage:[pdf pageAtIndex:4]]; pump();
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        check([unarchiver(state) decodeIntegerForKey:@"TSPreviewFirstCurrentPageIndex"] == 4, @"the page in use is kept");
        TSPreviewPanePlace gap = {YES, 3, NSMakePoint(0, -4.7), YES, 4}, plain = {YES, 3, NSMakePoint(0, -4.7)};
        TestWindow *after = preview(pdf), *old = preview(pdf);
        MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView, *o1 = (MyPDFKitView *)old.myPDFKitView;
        a1.pagesGoneTo = [NSMutableArray array];
        TSPreviewPaneRestore(a1, gap); TSPreviewPaneRestore(o1, plain);
        check([a1.pagesGoneTo isEqual:@[@4]], [NSString stringWithFormat:@"it is gone to before the place is put back (%@)", a1.pagesGoneTo]);
        samePlace(a1, o1, @"and the place is the one that was kept");
        // One page at a time, the page of the place is the one shown.
        a1->pageStyle = PDF_SINGLE_PAGE_STYLE; [a1 setupPageStyle]; [a1 goToPage:[pdf pageAtIndex:0]]; [a1.pagesGoneTo removeAllObjects];
        TSPreviewPaneRestore(a1, gap);
        check([a1.pagesGoneTo isEqual:@[@3]], [NSString stringWithFormat:@"Single Page goes to the page of the place (%@)", a1.pagesGoneTo]);
        // The whole way: the page before is only just in view, and the next one is in use.
        TestWindow *left = preview(pdf), *again = preview(pdf);
        MyPDFKitView *l1 = (MyPDFKitView *)left.myPDFKitView, *g1 = (MyPDFKitView *)again.myPDFKitView;
        TSPreviewPanePlace near3 = {YES, 3, NSMakePoint(0, 12), YES, 4};
        TSPreviewPaneRestore(l1, near3); pump();
        check(TSPreviewPaneCapture(l1).pageIndex == 3 && [pdf indexForPage:l1.currentPage] == 4, [NSString stringWithFormat:@"fixture: the top edge is on the page before (%lu, %lu)", (unsigned long)TSPreviewPaneCapture(l1).pageIndex, (unsigned long)[pdf indexForPage:l1.currentPage]]);
        NSData *whole = archive(^(NSKeyedArchiver *a) { [left encodePreviewStateWithCoder:a]; });
        g1.pagesGoneTo = [NSMutableArray array];
        [again restorePreviewStateWithCoder:unarchiver(whole)]; pump();
        check([g1.pagesGoneTo.lastObject isEqual:@4], [NSString stringWithFormat:@"the page in use is gone to at the next launch (%@)", g1.pagesGoneTo]);
        samePlace(g1, l1, @"with the page before just in view");
        // Through the saved state.
        NSData *kept = archive(^(NSKeyedArchiver *a) { TSPreviewEncodePlace(a, @"X", gap); });
        TSPreviewPanePlace back = TSPreviewDecodePlace(unarchiver(kept), @"X", pdf.pageCount);
        check(back.hasCurrentPage && back.currentPageIndex == 4 && back.pageIndex == 3, @"the state keeps both pages");
        back = TSPreviewDecodePlace(unarchiver(kept), @"X", 4);
        check(!back.hasCurrentPage && back.pageIndex == 3, @"a page no longer there is left out");
    }

    {   // The Preview window of a PDF opened by itself keeps its file and frame; a source's does not.
        TestWindow *before = preview(pdf);
        // Inside the visible part of the screen, which setFrameFromString: keeps windows in.
        NSRect visible = NSScreen.mainScreen.visibleFrame;
        [before setFrame:NSMakeRect(NSMinX(visible) + 60, NSMinY(visible) + 40, 600, MIN(600, NSHeight(visible) - 80)) display:NO];
        NSData *own = archive(^(NSKeyedArchiver *a) { [before encodeRestorableStateWithCoder:a]; });
        check(![unarchiver(own) containsValueForKey:@"TSPreviewDocumentURL"], @"a source's Preview keeps no file of its own");
        before.restorationClass = [TestWindow class]; before.identifier = TSPreviewWindowRestorationIdentifier;
        own = archive(^(NSKeyedArchiver *a) { [before encodeRestorableStateWithCoder:a]; });
        NSKeyedUnarchiver *u = unarchiver(own);
        check([[u decodeObjectOfClass:[NSURL class] forKey:@"TSPreviewDocumentURL"] isEqual:before.myDocument.fileURL],
              @"a PDF opened by itself keeps its file");
        TestWindow *after = preview(pdf);
        after.restorationClass = [TestWindow class]; after.identifier = TSPreviewWindowRestorationIdentifier;
        [after restoreStateWithCoder:unarchiver(own)]; pump();
        check(NSEqualRects(after.frame, before.frame), [NSString stringWithFormat:@"the window comes back at its frame (%@, not %@)",
                                                        NSStringFromRect(before.frame), NSStringFromRect(after.frame)]);
        check([unarchiver(own) containsValueForKey:@"TSPreviewFirstPageStyle"], @"a PDF opened by itself keeps the state of its Preview");
        // Whether the outline drawer was out comes back too, in both directions.
        for (NSNumber *out in @[@YES, @NO]) {
            TestWindow *source = preview(pdf);
            source.restorationClass = [TestWindow class]; source.identifier = TSPreviewWindowRestorationIdentifier;
            if (out.boolValue) [drawerOf((MyPDFKitView *)source.myPDFKitView) open]; else [drawerOf((MyPDFKitView *)source.myPDFKitView) close];
            NSData *kept = archive(^(NSKeyedArchiver *a) { [source encodeRestorableStateWithCoder:a]; });
            TestWindow *target = preview(pdf);
            target.restorationClass = [TestWindow class]; target.identifier = TSPreviewWindowRestorationIdentifier;
            // The state it starts in, which the settings may have chosen, is the opposite one.
            if (out.boolValue) [drawerOf((MyPDFKitView *)target.myPDFKitView) close]; else [drawerOf((MyPDFKitView *)target.myPDFKitView) open];
            [target restoreStateWithCoder:unarchiver(kept)]; pump();
            check((drawerOf((MyPDFKitView *)target.myPDFKitView).state == NSDrawerOpenState) == out.boolValue,
                  [NSString stringWithFormat:@"the drawer comes back %@", out.boolValue ? @"out" : @"in"]);
        }
        // Its width and its pane come back as well, both ways, whether it was out or not (#122).
        for (NSArray<NSNumber *> *kind in @[@[@330, @YES, @YES, @330], @[@120, @NO, @YES, @120], @[@330, @YES, @NO, @330], @[@5000, @NO, @YES, @600], @[@10, @NO, @YES, @50]]) {
            TestWindow *source = preview(pdf), *target = preview(pdf);
            for (TestWindow *w in @[source, target]) {
                w.restorationClass = [TestWindow class]; w.identifier = TSPreviewWindowRestorationIdentifier;
                ((MyPDFKitView *)w.myPDFKitView).drawerPanes = [TestPanes new];
            }
            MyPDFKitView *from = (MyPDFKitView *)source.myPDFKitView, *to = (MyPDFKitView *)target.myPDFKitView;
            drawerOf(from).contentSize = NSMakeSize(kind[0].doubleValue, 321);
            from.drawerPanes.showsAnnotations = kind[1].boolValue; to.drawerPanes.showsAnnotations = !kind[1].boolValue;
            if (kind[2].boolValue) [drawerOf(from) open];
            NSData *kept = archive(^(NSKeyedArchiver *a) { [source encodeRestorableStateWithCoder:a]; });
            [target restoreStateWithCoder:unarchiver(kept)]; pump();
            check(NSEqualSizes(drawerOf(to).contentSize, NSMakeSize(kind[3].doubleValue, 200)),
                  [NSString stringWithFormat:@"the drawer %@ wide comes back %@ wide (%@)", kind[0], kind[3], NSStringFromSize(drawerOf(to).contentSize)]);
            check(!kind[2].boolValue || drawerOf(to).widthWhenOpened == kind[3].doubleValue, @"the drawer has its width before it opens");
            check(to.drawerPanes.showsAnnotations == kind[1].boolValue, @"the drawer comes back with the same pane");
        }
        // An open drawer comes back on its side; for a closed one AppKit chooses.
        for (NSNumber *edge in @[@(NSMinXEdge), @(NSMaxXEdge)]) for (NSNumber *out in @[@YES, @NO]) {
            TestWindow *source = preview(pdf), *target = preview(pdf);
            for (TestWindow *w in @[source, target]) { w.restorationClass = [TestWindow class]; w.identifier = TSPreviewWindowRestorationIdentifier; }
            TestDrawer *from = drawerOf((MyPDFKitView *)source.myPDFKitView), *to = drawerOf((MyPDFKitView *)target.myPDFKitView);
            from.edge = edge.unsignedIntegerValue;
            if (out.boolValue) [from open];
            NSData *kept = archive(^(NSKeyedArchiver *a) { [source encodeRestorableStateWithCoder:a]; });
            [target restoreStateWithCoder:unarchiver(kept)]; pump();
            check(to.restoredEdge == (out.boolValue ? edge.integerValue : -1) && to.openedRestored == (out.boolValue ? 1 : 0), [NSString stringWithFormat:@"the %@ drawer on side %@ comes back there (%ld)", out.boolValue ? @"open" : @"closed", edge, (long)to.restoredEdge]);
        }
        // The order and the place of the list of the annotations, and the annotation toolbar (#122).
        for (NSNumber *shown in @[@YES, @NO]) {
            TestWindow *source = preview(pdf), *target = preview(pdf);
            for (TestWindow *w in @[source, target]) {
                w.restorationClass = [TestWindow class]; w.identifier = TSPreviewWindowRestorationIdentifier;
                ((MyPDFKitView *)w.myPDFKitView).drawerPanes = [TestPanes new];
            }
            NSDictionary *list = @{@"order": @1, @"page": @3, @"number": @2, @"place": @-7.5};
            ((MyPDFKitView *)source.myPDFKitView).drawerPanes.list.search = @"remark";
            ((MyPDFKitView *)source.myPDFKitView).drawerPanes.list.restorableState = list;
            ((MyPDFKitView *)source.myPDFKitView).drawerSearch = @"theorem";
            [(MyPDFKitView *)source.myPDFKitView setMagnification:173];
            if (shown.boolValue) [source.myDocument showAnnotationBar];
            target.myDocument.shownPart = target.myPDFKitView;
            [(MyPDFKitView *)source.myPDFKitView restorePreviewRotation:90 pages:nil];
            __block NSInteger rotationThen = -1;
            __weak MyPDFKitView *part = (MyPDFKitView *)target.myPDFKitView;
            part.drawerPanes.list.restored = ^{ rotationThen = [part previewRotation]; };
            CGFloat before = target.myPDFKitView.scaleFactor;
            NSData *kept = archive(^(NSKeyedArchiver *a) { [source encodeRestorableStateWithCoder:a]; });
            [target restoreStateWithCoder:unarchiver(kept)]; pump();
            check([((MyPDFKitView *)target.myPDFKitView).drawerPanes.list.restorableState isEqual:list], @"the list of the annotations gets its state back");
            check([part.drawerPanes.list.search isEqual:@"remark"] && [part.drawerSearch isEqual:@"theorem"] && [part.searchedFor isEqual:@"theorem"], @"both searches of the drawer come back");
            check(rotationThen == 90, [NSString stringWithFormat:@"after the pages are turned (%ld)", (long)rotationThen]);
            check((target.myDocument.annotationBar.attachedWindow != nil) == shown.boolValue, @"the annotation toolbar comes back as it was");
            check(!shown.boolValue || (target.myDocument.scaleWhenBarShown == before && target.myPDFKitView.scaleFactor != before), @"the toolbar is there before the magnification");
        }
        {   // A state saved by an earlier version leaves the drawer as it is.
            TestWindow *target = preview(pdf);
            MyPDFKitView *to = (MyPDFKitView *)target.myPDFKitView;
            to.drawerPanes = [TestPanes new]; to.drawerPanes.showsAnnotations = YES;
            [target restoreDrawerContentsWithCoder:unarchiver(archive(^(NSKeyedArchiver *a) { [a encodeBool:YES forKey:@"other"]; }))];
            check(drawerOf(to).contentSize.width == 200 && to.drawerPanes.showsAnnotations, @"a state without the drawer changes nothing");
        }
    }
    {   // A popup away from its place, because its page is not shown in Single Page display, goes back to
        // its place on its page after the next launch too (#35).
        TestWindow *before = preview(pdf);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        one->pageStyle = PDF_SINGLE_PAGE_STYLE; [one setupPageStyle];
        scrollTo(one, 5, 600);
        NSRect frame = [one convertRect:one.bounds toView:nil];
        TSLinkPreviewView *popup = pin(one, 2, NSMakeRect(NSMinX(frame) + 50, NSMinY(frame) + 60, 170, 90), NSMakeRect(30, 900, 300, 160));
        NSRect home = NSMakeRect(72, 500, 170, 90);
        [popup setAwayPlaceOnPage:[pdf pageAtIndex:1] rect:home];
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        TestWindow *after = preview(pdf);
        MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
        [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
        TSLinkPreviewView *back = a1->pinnedLinkPreview;
        NSRect kept = NSZeroRect;
        check(back && [back awayPlaceOnPage:&kept] == [pdf pageAtIndex:1] && NSEqualRects(kept, home),
              @"an away popup keeps the place it goes back to");
        check([popupPlace(a1, back) isEqual:popupPlace(one, popup)], @"an away popup stays where it was meanwhile");
        scrollTo(a1, 1, 700);
        check([back returnToPlaceIfAway], @"going back to its page brings the popup back to its place");
        NSRect onPage = [a1 convertRect:[a1 convertRect:back.frame fromView:back.superview] toPage:[pdf pageAtIndex:1]];
        check(near(NSMinX(onPage), 72, 1) && near(NSMinY(onPage), 500, 1) && near(NSWidth(onPage), 170, 1),
              [NSString stringWithFormat:@"the popup is at its place on its page (%@)", NSStringFromRect(onPage)]);
    }

    {   // The PDF typeset again: the pages of a popup changed size, or its next page is gone.
        TestWindow *before = preview(pdf);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        TSLinkPreviewView *wide = pin(one, 1, NSMakeRect(100, 120, 180, 100), NSMakeRect(245, 900, 180, 100));
        NSData *content = archive(^(NSKeyedArchiver *a) { [wide encodeContentWithCoder:a prefix:@"C"]; });
        [wide removeFromSuperview]; one->pinnedLinkPreview = nil;
        // Pages 300 points wide instead of 612.
        PDFDocument *narrow = [[PDFDocument alloc] init];
        for (NSInteger i = 0; i < 7; i++) {
            NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(300, 792)];
            [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, 300, 792)); [image unlockFocus];
            [narrow insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
        }
        narrow = [[PDFDocument alloc] initWithData:narrow.dataRepresentation];
        TSLinkPreviewView *fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:narrow frame:NSMakeRect(0, 0, 180, 100)];
        check(fitted && near(NSWidth(fitted.source), 180, 0.5) && near(NSHeight(fitted.source), 100, 0.5) && NSMaxX(fitted.source) <= 300.5,
              [NSString stringWithFormat:@"narrower pages: the part in view keeps its size and lies on the page (%@)", NSStringFromRect(fitted.source)]);
        // A part larger than the page shrinks, keeping its proportions.
        TSLinkPreviewView *big = pin(one, 1, NSMakeRect(100, 120, 200, 100), NSMakeRect(100, 900, 400, 200));
        content = archive(^(NSKeyedArchiver *a) { [big encodeContentWithCoder:a prefix:@"C"]; });
        [big removeFromSuperview]; one->pinnedLinkPreview = nil;
        fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:narrow frame:NSMakeRect(0, 0, 200, 100)];
        check(fitted && NSWidth(fitted.source) <= 300.5 && near(NSWidth(fitted.source) / NSHeight(fitted.source), 2, 0.01),
              [NSString stringWithFormat:@"narrower pages: a larger part keeps its proportions (%@)", NSStringFromRect(fitted.source)]);
        // The popup of the last page but one, going on with the last page, in a PDF one page shorter.
        TSLinkPreviewView *strip = pin(one, 5, NSMakeRect(100, 120, 180, 100), NSMakeRect(40, 1000, 300, 160));
        // In the strip the linked page lies above the next one and the gap.
        NSRect onLinked = NSMakeRect(NSMinX(strip.source), NSMinY(strip.source) - (792 + TSLinkPreviewPageGap), 300, 160);
        content = archive(^(NSKeyedArchiver *a) { [strip encodeContentWithCoder:a prefix:@"C"]; });
        PDFDocument *shorter = book(6);
        fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:shorter frame:NSMakeRect(0, 0, 180, 100)];
        NSArray *pages = popupPages(fitted);
        check(fitted && [pages isEqual:@[@5]], [NSString stringWithFormat:@"without its next page the popup shows the linked page alone (%@, pages %@)", fitted, pages]);
        check(fitted && NSEqualRects(fitted.source, onLinked),
              [NSString stringWithFormat:@"the part in view stays at its place on the linked page (%@, not %@)",
               NSStringFromRect(fitted.source), NSStringFromRect(onLinked)]);
    }
    {   // The page an away popup was brought to is gone: it goes to its own place, or stays away from it
        // while its page is not shown (third audit).
        for (NSNumber *continuous in @[@NO, @YES]) {
            TestWindow *before = preview(pdf);
            MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
            one->pageStyle = continuous.boolValue ? PDF_MULTI_PAGE_STYLE : PDF_SINGLE_PAGE_STYLE; [one setupPageStyle];
            scrollTo(one, 5, 600);
            NSRect frame = [one convertRect:one.bounds toView:nil];
            TSLinkPreviewView *popup = pin(one, 2, NSMakeRect(NSMinX(frame) + 50, NSMinY(frame) + 60, 170, 90), NSMakeRect(30, 900, 300, 160));
            NSRect home = NSMakeRect(72, 500, 170, 90);
            [popup setAwayPlaceOnPage:[pdf pageAtIndex:1] rect:home];
            NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
            PDFDocument *shorter = book(4);
            TestWindow *after = preview(shorter);
            MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
            [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
            TSLinkPreviewView *back = a1->pinnedLinkPreview;
            NSString *name = continuous.boolValue ? @"MultiPage" : @"Single Page";
            check(back && [a1 hasPinnedLinkPreview], [name stringByAppendingString:@": with the page it was brought to gone, the popup comes back"]);
            if (continuous.boolValue) {
                NSRect onPage = [a1 convertRect:[a1 convertRect:back.frame fromView:back.superview] toPage:[shorter pageAtIndex:1]];
                check(near(NSMinX(onPage), 72, 1) && near(NSMinY(onPage), 500, 1) && [back awayPlaceOnPage:NULL] == nil,
                      [NSString stringWithFormat:@"MultiPage: it is at its own place (%@)", NSStringFromRect(onPage)]);
            } else {
                NSRect kept = NSZeroRect;
                check([back awayPlaceOnPage:&kept] == [shorter pageAtIndex:1] && NSEqualRects(kept, home),
                      @"Single Page: it stays away from its place, which it keeps");
                scrollTo(a1, 1, 700);
                check([back returnToPlaceIfAway], @"Single Page: going to its page brings it back to its place");
            }
        }
    }

    {   // A narrower linked page above a wider next one: the part in view stays on the linked page, not in
        // the gray margin beside it (third audit).
        TestWindow *before = preview(pdf);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        TSLinkPreviewView *popup = pin(one, 1, NSMakeRect(100, 120, 170, 100), NSMakeRect(245, 900, 170, 100));
        NSData *content = archive(^(NSKeyedArchiver *a) { [popup encodeContentWithCoder:a prefix:@"C"]; });
        PDFDocument *mixed = pagesOfWidths(@[@612, @300, @800, @612]);
        TSLinkPreviewView *fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:mixed frame:NSMakeRect(0, 0, 170, 100)];
        NSRect first, second;
        TSLinkPreviewStrip(NSMakeSize(300, 792), NSMakeSize(800, 792), &first, &second);
        check(fitted && NSMinX(fitted.source) >= NSMinX(first) - 0.5 && NSMaxX(fitted.source) <= NSMaxX(first) + 0.5
              && near(NSWidth(fitted.source), 170, 0.5),
              [NSString stringWithFormat:@"the part in view lies on the linked page (%@ within %@)", NSStringFromRect(fitted.source), NSStringFromRect(first)]);
    }

    {   // A popup scrolled onto the wider next page shows the same part after the next launch; with the
        // next page narrower since, the part lies on that page (fourth audit).
        PDFDocument *wideNext = pagesOfWidths(@[@612, @300, @800, @612]);
        TestWindow *before = preview(wideNext);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        TSLinkPreviewView *popup = pin(one, 1, NSMakeRect(100, 120, 170, 100), NSMakeRect(630, 300, 170, 100));
        NSData *content = archive(^(NSKeyedArchiver *a) { [popup encodeContentWithCoder:a prefix:@"C"]; });
        TSLinkPreviewView *same = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:wideNext frame:NSMakeRect(0, 0, 170, 100)];
        check(same && NSEqualRects(same.source, popup.source),
              [NSString stringWithFormat:@"the same PDF: the popup shows the same part (%@, not %@)", NSStringFromRect(popup.source), NSStringFromRect(same.source)]);
        // A part partly beside the linked page, over the gray margin, stays as it was in the same PDF.
        [popup removeFromSuperview]; one->pinnedLinkPreview = nil;
        TSLinkPreviewView *margin = pin(one, 1, NSMakeRect(100, 120, 170, 100), NSMakeRect(500, 1000, 170, 100));
        NSData *marginContent = archive(^(NSKeyedArchiver *a) { [margin encodeContentWithCoder:a prefix:@"C"]; });
        TSLinkPreviewView *kept = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(marginContent) prefix:@"C" document:wideNext frame:NSMakeRect(0, 0, 170, 100)];
        check(kept && NSEqualRects(kept.source, margin.source),
              [NSString stringWithFormat:@"the same PDF: a part over the margin stays as it was (%@, not %@)", NSStringFromRect(margin.source), NSStringFromRect(kept.source)]);
        PDFDocument *narrowNext = pagesOfWidths(@[@612, @300, @612, @612]);
        TSLinkPreviewView *moved = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:narrowNext frame:NSMakeRect(0, 0, 170, 100)];
        NSRect first, second;
        TSLinkPreviewStrip(NSMakeSize(300, 792), NSMakeSize(612, 792), &first, &second);
        // It showed the right end of the next page; it does so on the narrower page too.
        check(moved && near(NSMinX(moved.source), NSMaxX(second) - 170, 0.5) && near(NSMinY(moved.source), 300, 0.5)
              && near(NSWidth(moved.source), 170, 0.5),
              [NSString stringWithFormat:@"a narrower next page: the part lies on it (%@ within %@)", NSStringFromRect(moved.source), NSStringFromRect(second)]);
    }

    {   // Only one page of a popup changed size, the whole image keeping its size; or the next page is
        // lower: the part in view stays on the page it showed (fifth audit).
        PDFDocument *wide = pagesOfWidths(@[@612, @612, @800, @612]);
        TestWindow *before = preview(wide);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        TSLinkPreviewView *onLinked = pin(one, 1, NSMakeRect(100, 120, 170, 100), NSMakeRect(500, 1000, 170, 100));
        NSData *content = archive(^(NSKeyedArchiver *a) { [onLinked encodeContentWithCoder:a prefix:@"C"]; });
        [onLinked removeFromSuperview]; one->pinnedLinkPreview = nil;
        PDFDocument *narrowLinked = pagesOfWidths(@[@612, @300, @800, @612]);
        TSLinkPreviewView *fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:narrowLinked frame:NSMakeRect(0, 0, 170, 100)];
        NSRect first, second;
        TSLinkPreviewStrip(NSMakeSize(300, 792), NSMakeSize(800, 792), &first, &second);
        check(fitted && NSContainsRect(NSInsetRect(first, -0.5, -0.5), fitted.source),
              [NSString stringWithFormat:@"only the linked page narrower: the part lies on it (%@ within %@)", NSStringFromRect(fitted.source), NSStringFromRect(first)]);

        PDFDocument *tall = pagesOfWidths(@[@612, @612, @612, @612]);
        before = preview(tall); one = (MyPDFKitView *)before.myPDFKitView;
        TSLinkPreviewView *onNext = pin(one, 1, NSMakeRect(100, 120, 170, 100), NSMakeRect(100, 600, 170, 100));
        content = archive(^(NSKeyedArchiver *a) { [onNext encodeContentWithCoder:a prefix:@"C"]; });
        [onNext removeFromSuperview]; one->pinnedLinkPreview = nil;
        PDFDocument *lowNext = pagesOfSizes(@[[NSValue valueWithSize:NSMakeSize(612, 792)], [NSValue valueWithSize:NSMakeSize(612, 792)],
                                              [NSValue valueWithSize:NSMakeSize(612, 340)], [NSValue valueWithSize:NSMakeSize(612, 792)]]);
        fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:lowNext frame:NSMakeRect(0, 0, 170, 100)];
        TSLinkPreviewStrip(NSMakeSize(612, 792), NSMakeSize(612, 340), &first, &second);
        check(fitted && NSContainsRect(NSInsetRect(second, -0.5, -0.5), fitted.source) && near(NSHeight(fitted.source), 100, 0.5),
              [NSString stringWithFormat:@"a lower next page: the part stays on it (%@ within %@)", NSStringFromRect(fitted.source), NSStringFromRect(second)]);

        // A part that went on across the gap still may, down the whole strip.
        TSLinkPreviewView *across = pin(one, 1, NSMakeRect(100, 120, 170, 100), NSMakeRect(100, 740, 170, 100));
        content = archive(^(NSKeyedArchiver *a) { [across encodeContentWithCoder:a prefix:@"C"]; });
        fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:lowNext frame:NSMakeRect(0, 0, 170, 100)];
        // It went from 52 points below the top of the next page across the gap; it still does.
        check(fitted && near(NSHeight(fitted.source), 100, 0.5) && near(NSMinY(fitted.source), NSMaxY(second) - 52, 0.5)
              && NSMaxY(fitted.source) > NSMinY(first),
              [NSString stringWithFormat:@"a part across the gap stays across it (%@)", NSStringFromRect(fitted.source)]);
    }

    {   // A part across the gap, made smaller for narrower pages, still shows both sides of the gap (sixth audit).
        PDFDocument *twoWide = pagesOfWidths(@[@612, @612, @612, @612]);
        TestWindow *before = preview(twoWide);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        // 82 points of the next page, the gap of 6 and 12 points of the linked page.
        TSLinkPreviewView *across = pin(one, 1, NSMakeRect(100, 120, 200, 50), NSMakeRect(100, 710, 400, 100));
        NSData *content = archive(^(NSKeyedArchiver *a) { [across encodeContentWithCoder:a prefix:@"C"]; });
        PDFDocument *narrow = pagesOfWidths(@[@612, @300, @300, @612]);
        TSLinkPreviewView *fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:narrow frame:NSMakeRect(0, 0, 200, 50)];
        NSRect first, second;
        TSLinkPreviewStrip(NSMakeSize(300, 792), NSMakeSize(300, 792), &first, &second);
        check(fitted && NSWidth(fitted.source) <= 300.5 && near(NSWidth(fitted.source) / NSHeight(fitted.source), 4, 0.01)
              && NSMinY(fitted.source) < NSMaxY(second) - 1 && NSMaxY(fitted.source) > NSMinY(first) + 1
              && near((NSMaxY(second) - NSMinY(fitted.source)) / (NSMaxY(fitted.source) - NSMinY(first)), 82.0 / 12, 0.05),
              [NSString stringWithFormat:@"made smaller, a part across the gap still shows both sides in the same share (%@)", NSStringFromRect(fitted.source)]);
    }

    {   // Just across the gap: 88 points of the next page, the gap and 6 points of the linked page. Made much
        // smaller for a narrow next page, both sides stay in view, in the same share (seventh audit).
        PDFDocument *twoWide = pagesOfWidths(@[@612, @612, @612, @612]);
        TestWindow *before = preview(twoWide);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        TSLinkPreviewView *thin = pin(one, 1, NSMakeRect(100, 120, 250, 50), NSMakeRect(50, 704, 500, 100));
        NSData *content = archive(^(NSKeyedArchiver *a) { [thin encodeContentWithCoder:a prefix:@"C"]; });
        PDFDocument *narrowNext = pagesOfWidths(@[@612, @612, @200, @612]);
        TSLinkPreviewView *fitted = [TSLinkPreviewView linkPreviewWithCoder:unarchiver(content) prefix:@"C" document:narrowNext frame:NSMakeRect(0, 0, 250, 50)];
        NSRect first, second;
        TSLinkPreviewStrip(NSMakeSize(612, 792), NSMakeSize(200, 792), &first, &second);
        CGFloat next = NSMaxY(second) - NSMinY(fitted.source), linked = NSMaxY(fitted.source) - NSMinY(first);
        check(fitted && near(NSHeight(fitted.source), 40, 0.5) && next > 1 && linked > 1 && near(next / linked, 88.0 / 6, 0.2),
              [NSString stringWithFormat:@"just across the gap, made smaller: both sides stay in view (%@: %.1f below, %.1f above)",
               NSStringFromRect(fitted.source), next, linked]);
    }

    {   // Away from its place on a page turned a quarter, with the page it was brought to gone, the popup
        // keeps the shape it has on the screen (fourth audit).
        for (NSNumber *turn in @[@90, @270]) {
            PDFDocument *turned = book(7), *shorter = book(4);
            [turned pageAtIndex:1].rotation = turn.integerValue; [shorter pageAtIndex:1].rotation = turn.integerValue;
            TestWindow *before = preview(turned);
            MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
            one->pageStyle = PDF_SINGLE_PAGE_STYLE; [one setupPageStyle];
            scrollTo(one, 5, 600);
            NSRect frame = [one convertRect:one.bounds toView:nil];
            TSLinkPreviewView *popup = pin(one, 2, NSMakeRect(NSMinX(frame) + 50, NSMinY(frame) + 60, 170, 90), NSMakeRect(30, 900, 300, 160));
            // On the turned page a popup 170 wide and 90 high on the screen is 90 wide and 170 high.
            [popup setAwayPlaceOnPage:[turned pageAtIndex:1] rect:NSMakeRect(100, 200, 90, 170)];
            NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
            TestWindow *after = preview(shorter);
            MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
            a1->pageStyle = PDF_SINGLE_PAGE_STYLE; [a1 setupPageStyle];
            [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
            TSLinkPreviewView *back = a1->pinnedLinkPreview;
            check(back && NSWidth(back.frame) > NSHeight(back.frame) && near(NSWidth(back.frame) / NSHeight(back.frame), 170.0 / 90, 0.05),
                  [NSString stringWithFormat:@"turned %@: the popup keeps its shape on the screen (%@)", turn, NSStringFromRect(back.frame)]);
        }
    }

    {   // The other view's popup away from its place keeps it too (third audit).
        TestWindow *before = preview(pdf);
        MyPDFKitView *one = (MyPDFKitView *)before.myPDFKitView;
        TSLinkPreviewView *other = pin(one, 4, NSMakeRect(130, 140, 160, 100), NSMakeRect(20, 800, 320, 200));
        [other setAwayPlaceOnPage:[pdf pageAtIndex:2] rect:NSMakeRect(15, 450, 160, 100)];
        [other removeFromSuperview]; one->pinnedLinkPreview = nil;
        one.oldUsed = YES;
        one->otherViewPlace = (TSPreviewPanePlace){YES, 5, NSMakePoint(12, 345)};
        one->otherViewPageStyle = PDF_SINGLE_PAGE_STYLE; one->otherViewFirstPageStyle = PDF_FIRST_LEFT;
        one->otherViewResizeOption = NEW_PDF_FIT_TO_NONE; one->otherViewScale = 1.0;
        one->otherViewPinnedLinkPreview = other; one->otherViewPinnedLinkPreviewFrame = NSMakeRect(30, -200, 160, 100);
        NSData *state = archive(^(NSKeyedArchiver *a) { [before encodePreviewStateWithCoder:a]; });
        TestWindow *after = preview(pdf);
        MyPDFKitView *a1 = (MyPDFKitView *)after.myPDFKitView;
        [after restorePreviewStateWithCoder:unarchiver(state)]; pump();
        NSRect kept = NSZeroRect;
        check(a1->otherViewPinnedLinkPreview && [a1->otherViewPinnedLinkPreview awayPlaceOnPage:&kept] == [pdf pageAtIndex:2]
              && NSEqualRects(kept, NSMakeRect(15, 450, 160, 100)), @"the other view's popup keeps the place it goes back to");
    }
    puts("PASS: the Preview comes back as it was: split and divider, display format, magnification, place and popup of each part, the other view of Switch Views, rotation, the Two-Page Arrangement chosen and its frame");
} return 0; }
'''
program = program.replace('PRODUCTIONVIEWMETHODS', '\n'.join(view_methods)).replace('VIEWMETHODS', view_text).replace('WINDOWMETHODS', window_text)
verify_embedded(program, fragments if not args.mutation else [])
with tempfile.TemporaryDirectory(prefix='texshop-restore-state-') as directory:
    temp = Path(directory)
    (temp / 'test.m').write_text(program, encoding='latin1')
    # The popup class compiles from the source tree's include paths; a mutation changes this copy only.
    (temp / 'TSLinkPreviewView.m').write_text(popup_source, encoding='latin1')
    build = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz', '-framework', 'PDFKit',
                            '-I', str(root / 'Tests'), *include_args(root), str(temp / 'test.m'),
                            str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root / 'Sources/Preview/TSOutlineExpansion.m'), str(temp / 'TSLinkPreviewView.m'),
                            str(root / 'Sources/Windows/TSDocumentWindowGlass.m'), '-o', str(temp / 'test')], capture_output=True, text=True)
    if build.returncode:
        broken('the probe did not compile: ' + build.stderr[-2000:])
    home = temp / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    environment = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    result = subprocess.run([str(temp / 'test')], timeout=120, env=environment, capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        print(f'PASS: detected mutation {args.mutation}: ' + next(line.strip() for line in output.splitlines() if line.lstrip().startswith('FAIL')))
    else:
        print(output)
        result.check_returncode()
