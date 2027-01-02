#!/usr/bin/env python3
"""The list of the annotations in the drawer of the Preview (Issue #123), with nothing on screen.

TSAnnotationListViewController.m, TSPreviewDrawerPanes.m and MyPDFKitView-AnnotationList.m run unchanged in windows that
are never shown, with a drawer made by the test and connected as in the nib; that the TSDocument nib of every
localization connects it so is checked in its source. MyPDFKitView and TSDocument are stand-ins. Checked: the outline is shown first and
keeps its views; the control that switches to the annotations is there while the PDF has any or the annotation toolbar
is shown; the list is read only while it is in view; rows, order and search; the selected annotation stays
selected through a change without the Preview moving; choosing a row, also one already selected, brings the annotation
into view, in the part in use, and leaves the PDF, its selection and its unsaved state as they are; an annotation in
view does not move the page; the rows of another PDF replace those of the one before.
--png DIR writes the list in Light and Dark Mode. --mutation NAME breaks a production line, and the checks must fail.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from xml.etree import ElementTree
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check
from source_tree import include_args, source_file

MUTATIONS = {
    'read-while-hidden': ('TSAnnotationListViewController.m', '        if (list.shown)\n', '        if (YES)\n'),
    'reload-navigates': ('TSAnnotationListViewController.m', '    if (_isPlacingRows)\n        return;\n', ''),
    'selection-lost': ('TSAnnotationListViewController.m', '    if (row < 0)\n        [_tableView deselectAll:nil];', '    if (YES)\n        [_tableView deselectAll:nil];'),
    'old-rows-stay': ('TSAnnotationListViewController.m', 'name:PDFViewDocumentChangedNotification object:pdfView]', 'name:@"never" object:pdfView]'),
    'always-first-part': ('MyPDFKitView-AnnotationList.m', 'PDFView *active = [self.myDocument annotationTargetView];', 'PDFView *active = self;'),
    'always-moves': ('MyPDFKitView-AnnotationList.m', 'if (![self showsWholeArea:annotation.bounds onPage:page])', 'if (YES)'),
    'never-moves': ('MyPDFKitView-AnnotationList.m', 'if (![self showsWholeArea:annotation.bounds onPage:page])', 'if (NO)'),
    'page-not-told': ('MyPDFKitView-AnnotationList.m', '        [self goToPage:page];\n', ''),
    'place-lost': ('TSAnnotationListViewController.m', 'if (row < 0 || clip == nil)', 'if (YES)'),
    'unlock-not-seen': ('TSAnnotationListViewController.m', 'name:PDFDocumentDidUnlockNotification', 'name:@"never"'),
    'other-pdf-reloads': ('TSAnnotationListViewController.m', '    if (notification.object != self.pdfView.document)\n        return;\n', ''),
    'gone-annotation-shown': ('TSAnnotationListViewController.m', 'annotation == nil || annotation.page.document == nil || annotation.page.document != self.pdfView.document', 'annotation == nil'),
    'window-ignored': ('MyPDFKitView-AnnotationList.m', 'if (window == nil || self.window == nil)', 'if (YES)'),
    'window-above-first': ('MyPDFKitView-AnnotationList.m', '@[@(below), @(above)]', '@[@(above), @(below)]'),
    'window-only-below': ('MyPDFKitView-AnnotationList.m', '@[@(below), @(above)]', '@[@(below)]'),
    'window-in-vain': ('MyPDFKitView-AnnotationList.m', '            return;\n        [clip scrollToPoint:place];\n', '            return;\n'),
    'text-deselected': ('MyPDFKitView-AnnotationList.m', '    if (![self showsWholeArea:annotation.bounds onPage:page])', '    [self setCurrentSelection:nil];\n    if (![self showsWholeArea:annotation.bounds onPage:page])'),
    'always-reloads': ('TSAnnotationListViewController.m', 'if (![items isEqualToArray:self.items] || items.count == 0)', 'if (YES)'),
    'date-not-compared': ('TSAnnotationList.m', 'TSSameObject(self.dateModified, other.dateModified)', 'YES'),
    'creation-not-compared': ('TSAnnotationList.m', 'TSSameObject(self.dateCreated, other.dateCreated)', 'YES'),
    'creation-not-shown': ('TSAnnotationListViewController.m', 'byCreation ? item.dateCreated : item.dateModified', 'item.dateModified'),
    'creation-always-shown': ('TSAnnotationListViewController.m', 'byCreation ? item.dateCreated : item.dateModified', 'item.dateCreated'),
    'new-orders-not-restored': ('TSAnnotationListViewController.m', '<= TSAnnotationOrderCreatedOldest;', '<= TSAnnotationOrderAuthor;'),
    'click-shows-twice': ('TSAnnotationListViewController.m', '    if (_clickHasShown)\n        return;\n', ''),
    'return-ignored': ('TSAnnotationListViewController.m', 'self.showSelected != nil && self.selectedRow >= 0', 'NO'),
    'words-not-read': ('TSAnnotationListViewController.m', '        (void)item.markedText;\n', ''),
    'room-too-large': ('MyPDFKitView-AnnotationList.m', 'fmax(0, fmin(60, spare / 2))', '60'),
    'editing-stays': ('MyPDFKitView-AnnotationList.m', '    if (_activeAnnotation != nil && _activeAnnotation != annotation)\n        [self deSelectAll];\n', ''),
    'both-parts-set-up': ('MyPDFKitView-AnnotationList.m', ' || _searchField == nil', ''),
    'pane-choice-not-noted': ('TSPreviewDrawerPanes.m', '    if (changed && self.shownPaneChanged != nil)', '    if (NO)'),
    'width-not-noted': ('MyPDFKitView-AnnotationList.m', 'name:NSViewFrameDidChangeNotification', 'name:@"never"'),
    'height-noted': ('MyPDFKitView-AnnotationList.m', '    if (width == self.drawerPanes.notedWidth)\n        return;\n', ''),
    'control-always': ('TSPreviewDrawerPanes.m', '    BOOL shown = _hasAnnotations || self.annotationBarShown;\n', '    BOOL shown = YES;\n'),
    'bar-ignored': ('TSPreviewDrawerPanes.m', '    BOOL shown = _hasAnnotations || self.annotationBarShown;\n', '    BOOL shown = _hasAnnotations;\n'),
    'links-count': ('TSPreviewDrawerPanes.m', 'if (TSAnnotationIsListed(annotation) && TSAnnotationIsShown(annotation)) {', 'if (YES) {'),
    'first-pages-only': ('TSPreviewDrawerPanes.m', '            [panes goOnLookingLater];\n', '            ;\n'),
    'closed-goes-on': ('TSPreviewDrawerPanes.m', '        if (!panes.open) {\n', '        if (NO) {\n'),
    'choice-lost': ('TSPreviewDrawerPanes.m', '    return _showsAnnotations && !_control.hidden;\n', '    if (_control.hidden) _showsAnnotations = NO;\n    return _showsAnnotations;\n'),
    # The next launch (#122).
    'scrolling-not-noted': ('TSAnnotationListViewController.m', 'name:NSViewBoundsDidChangeNotification', 'name:@"never"'),
    'rows-not-noted': ('TSAnnotationListViewController.m', '    // Other rows can be in view without scrolling.\n    [self noteStateChanged];\n', ''),
    'place-lost-with-pdf': ('TSAnnotationListViewController.m', '    _placeToRestore = _placeToRestore ?: [self placeInView];\n', ''),
    'waiting-place-replaced': ('TSAnnotationListViewController.m', '    _placeToRestore = _placeToRestore ?: [self placeInView];\n', '    _placeToRestore = [self placeInView] ?: _placeToRestore;\n'),
    'wheel-not-heeded': ('TSAnnotationListViewController.m', 'NSScrollViewDidLiveScrollNotification', 'NSScrollViewWillStartLiveScrollNotification'),
    'before-layout': ('TSAnnotationListViewController.m', '    [self.view layoutSubtreeIfNeeded];\n    if (NSHeight(_tableView.enclosingScrollView.contentView.bounds) < 1)\n        return;\n', ''),
    'without-size-given-up': ('TSAnnotationListViewController.m', '    if (_placeToRestore == nil || !self.shown)\n        return;\n    __weak', '    if (YES)\n        return;\n    __weak'),
    'words-not-awaited': ('TSAnnotationListViewController.m', '    if (self.search.length == 0 || ![self hasUnreadTitles])\n        _placeToRestore = nil;\n', '    _placeToRestore = nil;\n'),
    'some-words-enough': ('TSAnnotationListViewController.m', '    if (self.search.length == 0 || ![self hasUnreadTitles])\n', '    if (row >= 0 || ![self hasUnreadTitles])\n'),
    'scrolling-not-heeded': ('TSAnnotationListViewController.m', '- (void)userScrolls:(NSNotification *)notification\n{\n    _placeToRestore = nil;\n', '- (void)userScrolls:(NSNotification *)notification\n{\n'),
    'selecting-not-heeded': ('TSAnnotationListViewController.m', '    if (_isPlacingRows)\n        return;\n    _placeToRestore = nil;\n', '    if (_isPlacingRows)\n        return;\n'),
    'place-after-words-not-restored': ('TSAnnotationListViewController.m', '        [self updateEmptyLabel];\n    [self restorePlace];\n', '        [self updateEmptyLabel];\n'),
    'number-as-shown': ('TSAnnotationListViewController.m', '    return listed;\n', '    return page.rotation == 180 ? listed.reverseObjectEnumerator.allObjects : listed;\n'),
    'place-not-restored': ('TSAnnotationListViewController.m', '    }\n    [self restorePlace];\n    [self readTitlesSoon];\n', '    }\n    [self readTitlesSoon];\n'),
    'place-given-up-early': ('TSAnnotationListViewController.m', '_placeToRestore == nil || self.items.count == 0 ||', '_placeToRestore == nil ||'),
    'waiting-place-not-kept': ('TSAnnotationListViewController.m', '_placeToRestore ?: [self placeInView]', '[self placeInView]'),
    'earlier-order-not-restored': ('TSAnnotationListViewController.m', 'TSIsOrder(earlier) ? (TSAnnotationOrder)earlier.integerValue : TSAnnotationOrderPage]', 'TSAnnotationOrderPage]'),
    'order-not-restored': ('TSAnnotationListViewController.m', '        [self setOrder:(TSAnnotationOrder)state[TSListOrderKey].integerValue\n', '        [self setOrder:TSAnnotationOrderPage\n'),
    'place-after-search': ('TSAnnotationListViewController.m', '- (void)setSearch:(NSString *)search\n{\n    _placeToRestore = nil;\n', '- (void)setSearch:(NSString *)search\n{\n'),
    'keys-stay-in-the-drawer': ('MyPDFKitView-AnnotationList.m', '    TSDrawerGiveKeysTo(self);\n', ''),
    'outline-stays': ('TSPreviewDrawerPanes.m', '        view.hidden = shows;\n', '        view.hidden = NO;\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
parser.add_argument('--png')
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ['TSAnnotationList.m', 'TSAnnotationListViewController.m', 'TSPreviewDrawerPanes.m', 'MyPDFKitView-AnnotationList.m', 'TSAnnotationGuard.m']
code = {n: source_file(root, n).read_text(encoding='utf-8') for n in names}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    code[name] = replace_counted(code[name], old, new, args.mutation)

# Both parts of a split Preview know the drawer, and only one its search field, in every localization.
for nib in sorted((root / 'Resources/Interfaces').glob('*.lproj/TSDocument.nib/designable.nib')):
    parts = [e for e in ElementTree.parse(nib).iter() if e.get('customClass') == 'MyPDFKitView']
    ends = [{o.get('property'): o.get('destination') for o in e.findall('connections/outlet')} for e in parts]
    drawers = {e.get('id'): e for e in ElementTree.parse(nib).iter('drawer')}
    drawer = drawers.get(ends[0].get('_drawer')) if len(ends) == 2 else None
    content = None if drawer is None else next((o.get('destination') for o in drawer.findall('connections/outlet') if o.get('property') == 'contentView'), None)
    panel = next((e for e in ElementTree.parse(nib).iter() if content and e.get('id') == content), None)
    fields = [e['_searchField'] for e in ends if '_searchField' in e]
    if panel is None or ends[0]['_drawer'] != ends[1].get('_drawer') or len(fields) != 1 \
            or fields[0] not in {e.get('id') for e in panel.iter('searchField')}:
        sys.exit(f'FAIL: the drawer in {nib.parts[-3]} is connected in another way: {ends}')
NIBS = len(list((root / 'Resources/Interfaces').glob('*.lproj/TSDocument.nib/designable.nib')))
if NIBS != 12:
    sys.exit(f'FAIL: {NIBS} localizations of the TSDocument nib')

STAND_IN = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
@class TSPreviewDrawerPanes, MyPDFKitView;
NS_ASSUME_NONNULL_BEGIN
@interface TSDocument : NSObject
@property (strong, nullable) PDFView *active;
- (nullable PDFView *)annotationTargetView;
@end
@interface MyPDFKitView : PDFView { @public NSDrawer *_drawer; NSSearchField *_searchField; PDFAnnotation *_activeAnnotation; }
@property (weak, nullable) TSDocument *myDocument;
@property (strong, nullable) TSPreviewDrawerPanes *drawerPanes;
@property NSInteger moves, stateChanges;
- (void)previewStateChanged;
- (void)keepPinnedLinkPreviewThroughMove;
- (void)deSelectAll;
- (void)showSyncResult:(NSRect)rect onPage:(PDFPage *)page;
@end
@interface MyPDFKitView (AnnotationList)
- (void)setupAnnotationList;
- (void)goToListedAnnotation:(PDFAnnotation *)annotation clearOfWindow:(nullable NSWindow *)window;
- (NSRect)showEditedAnnotation:(PDFAnnotation *)annotation clearOfWindow:(NSWindow *)window;
@end
@interface TSFullSplitWindow : NSWindow
- (void)revealSideOfView:(NSView *)view;
@end
NS_ASSUME_NONNULL_END
'''
MAIN = r'''
#import "MyPDFKitView.h"
#import "TestAppKitIsolation.h"
#import "TSPreviewDrawerPanes.h"
#import "TSAnnotationGuard.h"
@implementation TSDocument
- (PDFView *)annotationTargetView { return self.active; }
@end
@implementation TSFullSplitWindow
- (void)revealSideOfView:(NSView *)view {}
@end
@implementation MyPDFKitView
- (void)keepPinnedLinkPreviewThroughMove {}
- (void)previewStateChanged { self.stateChanges++; }
- (void)deSelectAll { _activeAnnotation = nil; }
- (void)showSyncResult:(NSRect)rect onPage:(PDFPage *)page {
    self.moves++;
    // As in the app, only scrolls: PDFKit is not told of the page.
    NSView *pages = self.documentView;
    NSClipView *clip = pages.enclosingScrollView.contentView;
    NSRect place = [pages convertRect:[self convertRect:rect fromPage:page] fromView:self];
    [clip scrollToPoint:NSMakePoint(NSMinX(clip.bounds), pages.flipped ? NSMinY(place) : NSMaxY(place) - NSHeight(clip.bounds))];
    [pages.enclosingScrollView reflectScrolledClipView:clip];
}
@end
// A page that takes longer than one turn of the search, and the last page asked for.
@interface SlowPDF : PDFDocument @property NSUInteger slowPage, furthest; @end
@implementation SlowPDF
- (PDFPage *)pageAtIndex:(NSUInteger)index {
    if (index == self.slowPage) usleep(8000);
    self.furthest = MAX(self.furthest, index);
    return [super pageAtIndex:index];
}
@end
// The view that takes the keys after a click in the drawer.
static NSView *keysTo;
void TSDrawerGiveKeysTo(NSView *view) { keysTo = view; }
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static void Pump(double s) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static PDFAnnotation *Note(PDFPage *page, CGFloat y, NSString *text, NSString *author, double date) {
    PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, y, 20, 20) forType:PDFAnnotationSubtypeText withProperties:nil];
    a.contents = text; a.userName = author; a.color = NSColor.systemYellowColor;
    a.modificationDate = [NSDate dateWithTimeIntervalSinceReferenceDate:date];
    [page addAnnotation:a];
    return a;
}
static PDFDocument *Make(void) {
    PDFDocument *d = [PDFDocument new];
    NSImage *image = [NSImage imageWithSize:NSMakeSize(600, 800) flipped:NO drawingHandler:^BOOL(NSRect r) { [NSColor.whiteColor set]; NSRectFill(r); return YES; }];
    for (int i = 0; i < 4; i++) [d insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    return d;
}
static NSString *Titles(TSAnnotationListViewController *l) { return [[l.rows valueForKey:@"title"] componentsJoinedByString:@"|"]; }
static BOOL Seen(PDFView *v, PDFAnnotation *a) { return [v.visiblePages containsObject:a.page] && NSContainsRect(v.bounds, [v convertRect:a.bounds fromPage:a.page]); }

static NSEvent *Mouse(NSWindow *w, NSEventType type, NSPoint at) {
    return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
}
static void Click(NSTableView *t, NSInteger row) {
    NSPoint at = [t convertPoint:NSMakePoint(60, NSMinY([t rectOfRow:row]) + 10) toView:nil];
    [NSApp postEvent:Mouse(t.window, NSEventTypeLeftMouseUp, at) atStart:NO];
    [t mouseDown:Mouse(t.window, NSEventTypeLeftMouseDown, at)];
}
static double Place(NSTableView *t, NSInteger row) { return NSMinY([t rectOfRow:row]) - NSMinY(t.visibleRect); }

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 900) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    MyPDFKitView *first = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 450, 600, 450)], *second = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 600, 450)];
    TSDocument *owner = [TSDocument new];
    first.myDocument = owner; second.myDocument = owner; owner.active = first;
    [window.contentView addSubview:first]; [window.contentView addSubview:second];
    PDFDocument *pdf = Make();
    first.document = pdf; second.document = pdf;
    first.autoScales = NO; second.autoScales = NO; first.scaleFactor = 1; second.scaleFactor = 1;
    [first goToPage:[pdf pageAtIndex:0]]; [second goToPage:[pdf pageAtIndex:0]];

    // An annotation behind the window of its text is scrolled out below it, or above it where there is no room (#123).
    {
        NSPanel *cover = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 300, 120) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        cover.releasedWhenClosed = NO;
        PDFPage *page = [pdf pageAtIndex:1];
        PDFAnnotation *note = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200, 400, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
        [page addAnnotation:note];
        NSRect part = [window convertRectToScreen:[first convertRect:first.bounds toView:nil]];
        NSRect (^place)(PDFAnnotation *) = ^(PDFAnnotation *n) { return [window convertRectToScreen:[first convertRect:[first convertRect:n.bounds fromPage:n.page] toView:nil]]; };
        void (^open)(PDFAnnotation *) = ^(PDFAnnotation *n) { [first goToListedAnnotation:n clearOfWindow:nil]; };
        open(note);
        NSRect was = place(note);
        // With room both below and above.
        [cover setFrame:NSMakeRect(NSMinX(was) - 100, NSMinY(was) - 10, 300, 40) display:NO];
        NSRect told = [first showEditedAnnotation:note clearOfWindow:cover], now = place(note);
        Check(fabs(NSMaxY(now) - (NSMinY(cover.frame) - 12)) < 1 && NSContainsRect(part, now) && fabs(NSMinX(now) - NSMinX(was)) < 1,
              [NSString stringWithFormat:@"an annotation behind the window is scrolled below it (%@, window %@)", NSStringFromRect(now), NSStringFromRect(cover.frame)]);
        Check(fabs(NSMidX(told) - NSMidX(now)) < 1 && fabs(NSMidY(told) - NSMidY(now)) < 1, @"the place of the annotation is told");
        // No room below.
        [cover setFrame:NSMakeRect(NSMinX(was) - 100, NSMinY(part) + 5, 300, 120) display:NO];
        [first goToListedAnnotation:note clearOfWindow:nil];
        NSRect low = place(note);
        NSClipView *clip = first.documentView.enclosingScrollView.contentView;
        NSPoint shift = [clip convertPoint:[first convertPoint:[window convertPointFromScreen:NSMakePoint(0, NSMidY(cover.frame))] fromView:nil] fromView:first];
        NSPoint at = [clip convertPoint:[first convertPoint:[window convertPointFromScreen:NSMakePoint(0, NSMidY(low))] fromView:nil] fromView:first];
        [clip scrollToPoint:NSMakePoint(NSMinX(clip.bounds), NSMinY(clip.bounds) + at.y - shift.y)];
        Check(NSIntersectsRect(place(note), cover.frame), @"the annotation is behind the window");
        [first showEditedAnnotation:note clearOfWindow:cover]; now = place(note);
        Check(fabs(NSMinY(now) - (NSMaxY(cover.frame) + 12)) < 1, [NSString stringWithFormat:@"without room below, it is scrolled above the window (%@, window %@)", NSStringFromRect(now), NSStringFromRect(cover.frame)]);
        // Already clear of the window: nothing moves.
        NSPoint origin = clip.bounds.origin;
        [first showEditedAnnotation:note clearOfWindow:cover];
        Check(NSEqualPoints(clip.bounds.origin, origin), @"an annotation in view is left where it is");
        // The window covers the whole part: the annotation stays in view behind it.
        [cover setFrame:NSInsetRect(part, -10, -10) display:NO];
        [first showEditedAnnotation:note clearOfWindow:cover];
        Check(NSEqualPoints(clip.bounds.origin, origin), @"without any room nothing moves");
        // At the top of the first page, the PDF cannot be scrolled down: nothing moves for it.
        PDFAnnotation *top = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200, 760, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
        [[pdf pageAtIndex:0] addAnnotation:top];
        open(top);
        origin = clip.bounds.origin; was = place(top);
        [cover setFrame:NSMakeRect(NSMinX(was) - 100, NSMinY(was) - 60, 300, NSMaxY(part) - NSMinY(was) + 80) display:NO];
        [first showEditedAnnotation:top clearOfWindow:cover];
        Check(NSEqualPoints(clip.bounds.origin, origin) && NSContainsRect(part, place(top)), @"at the top of the PDF, the page goes back to where it was");
        [page removeAnnotation:note]; [[pdf pageAtIndex:0] removeAnnotation:top];
        [cover close];
        [first goToPage:[pdf pageAtIndex:0]]; first.moves = 0;
    }

    // The content view of the drawer, as the nib has it.
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 216, 560)];
    NSView *outline = [[NSView alloc] initWithFrame:content.bounds];
    outline.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [content addSubview:outline];
    NSWindow *side = [[NSWindow alloc] initWithContentRect:content.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    side.releasedWhenClosed = NO;
    NSDrawer *drawer = [[NSDrawer alloc] initWithContentSize:content.frame.size preferredEdge:NSRectEdgeMaxX];
    drawer.contentView = content;
    // As in the nib, both parts know the drawer, and the first one also its search field.
    first->_drawer = drawer; second->_drawer = drawer;
    first->_searchField = [NSSearchField new];
    [first setupAnnotationList]; [first setupAnnotationList]; [second setupAnnotationList];
    TSPreviewDrawerPanes *panes = first.drawerPanes;
    Check(panes != nil && second.drawerPanes == nil && content.subviews.count == 3, @"one list, in the drawer of the first part");
    if (!panes) return 1;
    TSAnnotationListViewController *list = panes.list;
    Check(!panes.showsAnnotations && !outline.hidden && list.view.hidden, @"the outline is shown first");
    // A PDF without annotations, only links: the outline alone, as high as the drawer (#123).
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    [[pdf pageAtIndex:0] addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(10, 10, 50, 10) forType:PDFAnnotationSubtypeLink withProperties:nil]];
    TSAnnotationNoteEdit(pdf); Pump(0.3);
    Check(panes.control.hidden && NSEqualRects(outline.frame, content.bounds), @"without annotations there is the outline alone");
    // The toolbar brings the control, and takes it away.
    panes.annotationBarShown = YES;
    Check(!panes.control.hidden && NSMaxY(outline.frame) <= NSMinY(panes.control.frame), @"with the toolbar, the outline is below the control");
    panes.showsAnnotations = YES;
    Check(outline.hidden && !list.view.hidden, @"the list can be chosen before the first annotation is made");
    panes.annotationBarShown = NO;
    Check(panes.control.hidden && !outline.hidden && list.view.hidden && panes.showsAnnotations && NSEqualRects(outline.frame, content.bounds),
          @"without the toolbar the outline comes back; the choice is kept for a PDF with annotations");
    panes.showsAnnotations = NO;
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidCloseNotification object:drawer];

    PDFAnnotation *a = Note([pdf pageAtIndex:0], 700, @"First remark", @"Uwe", 3000);
    PDFAnnotation *b = Note([pdf pageAtIndex:2], 200, @"Is Theorem 4 needed here? The bound also follows from the estimate in the section before, which does not need it.", @"Student", 9000);
    Note([pdf pageAtIndex:1], 400, @"Third", @"Uwe", 6000);
    TSAnnotationNoteFullSave(pdf, 0);
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check(!panes.control.hidden && NSMaxY(outline.frame) <= NSMinY(panes.control.frame), @"with annotations, the outline is below the control");
    Check(list.rows.count == 0, @"nothing is read while the outline is shown");
    // The pane and the width are kept for the next launch (#122).
    NSInteger changes = first.stateChanges;
    [content setFrameSize:NSMakeSize(260, 560)]; [content setFrameSize:NSMakeSize(216, 560)];
    Check(first.stateChanges > changes, @"another width of the drawer renews the state kept");
    changes = first.stateChanges;
    [content setFrameSize:NSMakeSize(216, 500)]; [content setFrameSize:NSMakeSize(216, 560)];
    Check(first.stateChanges == changes, @"another height does not");
    panes.control.selectedSegment = 1; [panes.control sendAction:panes.control.action to:panes.control.target];
    Check(first.stateChanges > changes, @"another pane renews the state kept");
    Check(outline.hidden && !list.view.hidden && list.shown, @"the annotations take the place of the outline");
    [content layoutSubtreeIfNeeded];
    Check([Titles(list) hasPrefix:@"First remark|Third|Is Theorem"], [@"page order: " stringByAppendingString:Titles(list)]);
    list.order = TSAnnotationOrderModifiedNewest;
    Check([Titles(list) hasPrefix:@"Is Theorem"] && [Titles(list) hasSuffix:@"First remark"], [@"newest first: " stringByAppendingString:Titles(list)]);
    list.search = @"uwe";
    Check([Titles(list) isEqualToString:@"Third|First remark"], [@"search: " stringByAppendingString:Titles(list)]);
    // Typed, and chosen in the menu, as by the user.
    list.search = @""; list.order = TSAnnotationOrderPage;
    [side.contentView addSubview:content];
    NSSearchField *field = nil; NSPopUpButton *order = nil;
    for (NSView *v in list.view.subviews) { if ([v isKindOfClass:NSSearchField.class]) field = (id)v; if ([v isKindOfClass:NSPopUpButton.class]) order = (id)v; }
    [side makeFirstResponder:field];
    [(NSTextView *)field.currentEditor insertText:@"stud" replacementRange:NSMakeRange(NSNotFound, 0)]; Pump(0.8);
    Check(list.rows.count == 1 && [list.rows[0].author isEqualToString:@"Student"], [@"typing searches: " stringByAppendingString:Titles(list)]);
    [side makeFirstResponder:nil]; list.search = @"";
    [order.menu performActionForItemAtIndex:5];
    Check(list.order == TSAnnotationOrderAuthor && [list.rows.firstObject.author isEqualToString:@"Student"], @"the menu sorts by author");
    // By date and then by author, those of each author stay by date; page order ends it (#123).
    Check([Titles(list) hasSuffix:@"First remark|Third"], [@"by author, each in page order: " stringByAppendingString:Titles(list)]);
    [order.menu performActionForItemAtIndex:1]; [order.menu performActionForItemAtIndex:5];
    Check([Titles(list) hasSuffix:@"Third|First remark"], [@"by date, then by author: " stringByAppendingString:Titles(list)]);
    [order.menu performActionForItemAtIndex:5];
    Check([Titles(list) hasSuffix:@"Third|First remark"], @"the same order chosen again changes nothing");
    list.search = @"uwe";
    Check([Titles(list) isEqualToString:@"Third|First remark"], @"also in a search");
    list.search = @"";
    NSDictionary *byDateAndAuthor = [list restorableState];
    TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check([Titles(list) hasSuffix:@"Third|First remark"], @"and once the annotations are read again");
    [order.menu performActionForItemAtIndex:1];
    Check(list.order == TSAnnotationOrderModifiedNewest && list.earlierOrder == TSAnnotationOrderAuthor, @"by author, then by date");
    [order.menu performActionForItemAtIndex:0]; [order.menu performActionForItemAtIndex:5];
    Check([Titles(list) hasSuffix:@"First remark|Third"], [@"page order ends it: " stringByAppendingString:Titles(list)]);
    [list restoreState:byDateAndAuthor]; Pump(0.1);
    Check(list.order == TSAnnotationOrderAuthor && [Titles(list) hasSuffix:@"Third|First remark"], [@"the next launch has both orders: " stringByAppendingString:Titles(list)]);
    // The date a row shows is the one the rows are sorted by.
    NSString *(^texts)(void) = ^NSString *{
        [list.view layoutSubtreeIfNeeded];
        NSMutableArray<NSString *> *found = [NSMutableArray array]; NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:list.view];
        while (views.count) { NSView *v = views.firstObject; [views removeObjectAtIndex:0]; [views addObjectsFromArray:v.subviews]; if ([v isKindOfClass:NSTextField.class] && ![v isKindOfClass:NSSearchField.class]) [found addObject:((NSTextField *)v).stringValue]; }
        return [found componentsJoinedByString:@"|"];
    };
    // In the calendar of this Mac, as the rows have it.
    NSString *(^shown)(NSDate *) = ^NSString *(NSDate *date) {
        NSDateFormatter *f = [[NSDateFormatter alloc] init]; f.dateStyle = f.timeStyle = NSDateFormatterShortStyle;
        return [[f stringFromDate:date] stringByReplacingOccurrencesOfString:@" " withString:@"\u00a0"];
    };
    NSString *madeThen = shown([NSDate dateWithTimeIntervalSince1970:549892800]), *changedThen = shown(a.modificationDate);
    [a setValue:@"D:19870605120000Z" forAnnotationKey:@"/CreationDate"];
    TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check([texts() containsString:changedThen] && ![texts() containsString:madeThen], [@"by author, the last change is shown: " stringByAppendingString:texts()]);
    [order.menu performActionForItemAtIndex:4]; Pump(0.1);
    Check(list.order == TSAnnotationOrderCreatedOldest && list.rows.firstObject.annotation == a && [texts() containsString:madeThen] && ![texts() containsString:changedThen], [@"from the first made, with that date: " stringByAppendingString:texts()]);
    NSDictionary *byCreation = [list restorableState];
    [order.menu performActionForItemAtIndex:3];
    Check(list.order == TSAnnotationOrderCreatedNewest && list.rows.lastObject.annotation == a, [@"from the last made: " stringByAppendingString:Titles(list)]);
    [order.menu performActionForItemAtIndex:2];
    Check(list.order == TSAnnotationOrderModifiedOldest && list.rows.firstObject.annotation == a && [texts() containsString:changedThen] && ![texts() containsString:madeThen], [@"from the first changed: " stringByAppendingString:texts()]);
    [list restoreState:byCreation]; Pump(0.1);
    Check(list.order == TSAnnotationOrderCreatedOldest, @"the next launch has the order by creation");
    [a setValue:nil forAnnotationKey:@"/CreationDate"]; TSAnnotationNoteEdit(pdf); Pump(0.4);
    [list restoreState:@{@"order": @2}];
    Check([Titles(list) hasSuffix:@"First remark|Third"], @"a state of an earlier version has one");
    [list restoreState:@{@"order": @2, @"earlierOrder": @7}];
    Check(list.order == TSAnnotationOrderAuthor && list.earlierOrder == TSAnnotationOrderPage, @"an order that is not one is left");
    list.search = @"zzz";
    Check(list.rows.count == 0 && !list.emptyLabel.hidden && list.emptyLabel.stringValue.length, @"nothing found is told");
    list.search = @""; list.order = TSAnnotationOrderPage;
    Check(list.emptyLabel.hidden, @"with rows nothing more is told");

    // Choosing rows.
    NSUInteger state = TSAnnotationContent(pdf);
    NSDate *date = b.modificationDate;
    NSArray<PDFAnnotation *> *onPage = [pdf pageAtIndex:2].annotations;
    first.moves = 0;
    [list.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO]; Pump(0.05);
    Check(first.moves == 0 && Seen(first, a), @"an annotation in view does not move the page");
    [list.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO]; Pump(0.05);
    Check(first.moves == 1 && Seen(first, b), @"the annotation comes into view");
    Check(second.moves == 0, @"the other part stays");
    Check(first.canGoBack && [pdf indexForPage:first.currentPage] == 2, @"PDFKit knows the page, and Back returns");
    Check(TSAnnotationContent(pdf) == state && [b.modificationDate isEqual:date] && first.currentSelection == nil && [[pdf pageAtIndex:2].annotations isEqual:onPage], @"the PDF is as it was");
    // A change keeps the row and the place.
    [first goToPage:[pdf pageAtIndex:0]]; first.moves = 0;
    Note([pdf pageAtIndex:0], 750, @"New", @"Uwe", 9999);
    TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check(list.rows.count == 4 && list.tableView.selectedRow == 3, @"the selected annotation stays selected in its new row");
    Check(first.moves == 0, @"a change does not move the Preview");
    // One other annotation selected for editing is not any more; the one chosen is.
    first->_activeAnnotation = a;
    list.showAnnotation(b);
    Check(first->_activeAnnotation == nil, @"an annotation out of view is not edited on");
    first->_activeAnnotation = b;
    list.showAnnotation(b);
    Check(first->_activeAnnotation == b, @"the annotation chosen stays selected for editing");
    first->_activeAnnotation = nil; first.moves = 0;
    // The part in use.
    owner.active = second;
    list.showAnnotation(b); Pump(0.05);
    Check(second.moves == 1 && first.moves == 0 && Seen(second, b), @"the part in use goes to the annotation");
    Check(keysTo == second, @"and takes the keys");
    owner.active = first;
    // Closed, then open again.
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidCloseNotification object:drawer];
    Note([pdf pageAtIndex:3], 750, @"While closed", @"Uwe", 9999); TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check(list.rows.count == 4, @"a closed drawer reads nothing");
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    Check(list.rows.count == 5, @"open again, the list is up to date");
    if (argc > 1) {
        PDFAnnotation *mark = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, 300, 200, 14) forType:PDFAnnotationSubtypeHighlight withProperties:nil];
        mark.color = NSColor.systemOrangeColor; mark.userName = @"寺田"; [[pdf pageAtIndex:1] addAnnotation:mark];
        [list reloadNow];
        [content removeFromSuperview]; side.contentView = content;
        for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            side.appearance = [NSAppearance appearanceNamed:name];
            [content layoutSubtreeIfNeeded]; Pump(0.2); [content layoutSubtreeIfNeeded];
            NSBitmapImageRep *rep = [content bitmapImageRepForCachingDisplayInRect:content.bounds];
            [side.appearance performAsCurrentDrawingAppearance:^{
                NSGraphicsContext *c = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
                [NSGraphicsContext saveGraphicsState]; NSGraphicsContext.currentContext = c;
                [NSColor.windowBackgroundColor set]; NSRectFill(content.bounds);
                [NSGraphicsContext restoreGraphicsState];
            }];
            [content cacheDisplayInRect:content.bounds toBitmapImageRep:rep];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[NSString stringWithFormat:@"%s/annotation-list-%@.png", argv[1], name] atomically:YES];
        }
    }
    // A long list: rows of different heights, with the panel of the drawer shown.
    NSMutableArray<PDFAnnotation *> *many = [NSMutableArray array];
    PDFDocument *longPDF = Make();
    for (int i = 0; i < 300; i++)
        [many addObject:Note([longPDF pageAtIndex:i / 75], 780 - 10 * (i % 75), i % 3 ? @"A remark that needs more than one line in the drawer of the Preview" : @"Short", i % 2 ? @"Uwe Schmock" : nil, 1000 + i)];
    first.document = longPDF; Pump(0.4);
    NSTableView *table = list.tableView;
    if (content.window != side) { [content removeFromSuperview]; side.contentView = content; }
    [content layoutSubtreeIfNeeded];
    Check(table.numberOfRows == 300, @"the rows of a long PDF");
    for (int i = 0; i < 40; i++) { NSRect to = table.visibleRect; to.origin.y += 150; [table scrollRectToVisible:to]; [table layoutSubtreeIfNeeded]; }
    NSInteger chosen = (NSInteger)[table rowsInRect:table.visibleRect].location + 3;
    __block int shows = 0;
    void (^show)(PDFAnnotation *) = list.showAnnotation;
    list.showAnnotation = ^(PDFAnnotation *annotation) { shows++; };
    Click(table, chosen);
    Check(table.selectedRow == chosen && shows == 1, [NSString stringWithFormat:@"a click shows once (row %ld of %ld, %d)", (long)table.selectedRow, (long)chosen, shows]);
    Click(table, chosen);
    Check(shows == 2, [NSString stringWithFormat:@"a click on the selected row shows again (%d)", shows]);
    [table keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:side.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36]];
    Check(shows == 3, @"Return shows the selected annotation");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)chosen + 1] byExtendingSelection:NO];
    Check(shows == 4, @"a row selected without a click, as with VoiceOver, is shown");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)chosen] byExtendingSelection:NO];
    double place = Place(table, chosen);
    many[(NSUInteger)chosen].color = NSColor.redColor;
    [many[(NSUInteger)chosen] setValue:@"D:20200102030405Z" forAnnotationKey:@"/CreationDate"];
    TSAnnotationNoteEdit(longPDF); Pump(0.4); [table layoutSubtreeIfNeeded];
    Check(table.selectedRow == chosen && fabs(Place(table, chosen) - place) < 2, [NSString stringWithFormat:@"a change leaves the rows where they are (%.0f, before %.0f)", Place(table, chosen), place]);
    Note([longPDF pageAtIndex:0], 790, @"Above all", nil, 5000);
    TSAnnotationNoteEdit(longPDF); Pump(0.4); [table layoutSubtreeIfNeeded];
    Check(table.selectedRow == chosen + 1 && fabs(Place(table, chosen + 1) - place) < 2, [NSString stringWithFormat:@"so does one added above (%.0f, before %.0f)", Place(table, chosen + 1), place]);
    // Only the date changes, as at the end of a drag; and nothing at all.
    many[(NSUInteger)chosen].modificationDate = [NSDate dateWithTimeIntervalSinceReferenceDate:99999];
    TSAnnotationNoteEdit(longPDF); Pump(0.4);
    Check([list.rows[(NSUInteger)chosen + 1].dateModified isEqualToDate:[NSDate dateWithTimeIntervalSinceReferenceDate:99999]], @"a new date alone is shown");
    [many[(NSUInteger)chosen] setValue:@"D:20100101000000Z" forAnnotationKey:@"/CreationDate"];
    TSAnnotationNoteEdit(longPDF); Pump(0.4);
    Check([list.rows[(NSUInteger)chosen + 1].dateCreated isEqualToDate:[NSDate dateWithTimeIntervalSince1970:1262304000]], @"another date it was made alone is read");
    NSView *cell = [table viewAtColumn:0 row:chosen + 1 makeIfNecessary:YES];
    TSAnnotationNoteEdit(longPDF); Pump(0.4);
    Check(cell != nil && [table viewAtColumn:0 row:chosen + 1 makeIfNecessary:NO] == cell, @"with no change the rows are not made again");
    // The change of another PDF, and an annotation taken off before the list knows.
    NSArray<TSAnnotationListItem *> *rowsBefore = list.rows;
    Note([longPDF pageAtIndex:0], 795, @"Not told", nil, 5000);
    TSAnnotationNoteEdit(pdf); Pump(0.4);
    Check(list.rows.count == rowsBefore.count, @"the change of another PDF is not this list's");
    shows = 0;
    PDFAnnotation *gone = list.rows[(NSUInteger)chosen + 2].annotation;
    [gone.page removeAnnotation:gone];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)chosen + 2] byExtendingSelection:NO];
    Check(shows == 0, @"an annotation taken off the page is not gone to");
    // The next launch: the order and the place, also of a list that is not in view, but not the search (#122).
    TSAnnotationNoteEdit(longPDF); Pump(0.4);
    [table deselectAll:nil]; [table scrollRowToVisible:0]; [table layoutSubtreeIfNeeded]; Pump(0.1);
    // At its top, the list does not scroll in another order.
    NSInteger changesBefore = first.stateChanges;
    list.order = TSAnnotationOrderModifiedNewest;
    Check(first.stateChanges > changesBefore, @"another order renews the state kept");
    NSClipView *clip = table.enclosingScrollView.contentView;
    // The heights of the rows on the way are known only once they were in view.
    for (NSInteger row = 0; row < 120; row++) [table scrollRowToVisible:row];
    [table layoutSubtreeIfNeeded];
    changesBefore = first.stateChanges;
    [clip scrollToPoint:NSMakePoint(0, NSMinY([table rectOfRow:100]) + 7)]; [table.enclosingScrollView reflectScrolledClipView:clip];
    Check(first.stateChanges > changesBefore, @"scrolling the list renews the state kept");
    TSAnnotationListItem *top = list.rows[100];
    NSDictionary *kept = [list restorableState];
    Check(fabs([kept[@"place"] doubleValue] + 7) < 1, [@"the place of the first row in view is kept: " stringByAppendingString:kept.description]);
    panes.showsAnnotations = NO;
    Check([[list restorableState] isEqual:kept], @"also while the outline is shown");
    panes.showsAnnotations = YES;
    PDFView *later = [[PDFView alloc] initWithFrame:first.frame];
    TSAnnotationListViewController *(^launch)(NSDictionary *) = ^(NSDictionary *state) {
        TSAnnotationListViewController *next = [[TSAnnotationListViewController alloc] initWithPDFView:later];
        next.view.frame = list.view.frame; [side.contentView addSubview:next.view];
        [next restoreState:state];
        return next;
    };
    BOOL (^atTop)(TSAnnotationListViewController *) = ^BOOL(TSAnnotationListViewController *next) { return next.tableView.enclosingScrollView.documentVisibleRect.origin.y < 1; };
    TSAnnotationListViewController *next = launch(kept);
    Check(next.order == TSAnnotationOrderModifiedNewest && [[next restorableState] isEqual:kept], @"a list not shown yet keeps the state for another launch");
    next.shown = YES;
    Check([[next restorableState] isEqual:kept], @"so does one without a PDF yet");
    later.document = longPDF; Pump(0.5);
    NSRect seen = next.tableView.enclosingScrollView.documentVisibleRect;
    NSInteger topRow = (NSInteger)[next.tableView rowsInRect:seen].location;
    Check(next.rows[(NSUInteger)topRow].annotation == top.annotation && fabs(NSMinY([next.tableView rectOfRow:topRow]) - NSMinY(seen) + 7) < 1,
          [NSString stringWithFormat:@"the list comes back at its place (row %ld)", (long)topRow]);
    [next.view removeFromSuperview];
    // Shown before it has a size, as in a drawer that is still closed.
    next = launch(kept); next.view.frame = NSZeroRect; next.shown = YES; Pump(0.1);
    Check([[next restorableState] isEqual:kept], @"without a size the list waits");
    next.view.frame = list.view.frame; Pump(0.3);
    seen = next.tableView.enclosingScrollView.documentVisibleRect;
    Check(next.rows[[next.tableView rowsInRect:seen].location].annotation == top.annotation, @"and goes to the place once it has one");
    [next.view removeFromSuperview];
    // A list in view goes there at once, without the top in view first.
    next = launch(@{}); next.shown = YES; Pump(0.3);
    [next restoreState:kept];
    seen = next.tableView.enclosingScrollView.documentVisibleRect;
    Check(next.rows[[next.tableView rowsInRect:seen].location].annotation == top.annotation, @"a list in view goes to the place at once");
    [next.view removeFromSuperview];
    // The place is that of the annotation, also once its page is turned.
    PDFPage *turned = top.annotation.page;
    turned.rotation = 180;
    next = launch(kept); next.shown = YES; Pump(0.1);
    seen = next.tableView.enclosingScrollView.documentVisibleRect;
    Check(next.rows[[next.tableView rowsInRect:seen].location].annotation == top.annotation, [NSString stringWithFormat:@"the page turned, the list comes back to the same annotation (row %ld, it is row %lu of %lu)", (long)[next.tableView rowsInRect:seen].location, (unsigned long)[[next.rows valueForKey:@"annotation"] indexOfObjectIdenticalTo:top.annotation], (unsigned long)next.rows.count]);
    [next.view removeFromSuperview];
    turned.rotation = 0;
    // The PDF read again while the outline is shown, as after typesetting.
    PDFDocument *again = [[PDFDocument alloc] initWithData:longPDF.dataRepresentation];
    panes.showsAnnotations = NO; first.document = again; Pump(0.4);
    Check([[list restorableState] isEqual:kept], [@"the PDF read again, the place is kept: " stringByAppendingString:[list restorableState].description]);
    panes.showsAnnotations = YES; Pump(0.4);
    Check([[list restorableState] isEqual:kept], [@"and gone to when the list is shown: " stringByAppendingString:[list restorableState].description]);
    first.document = longPDF; Pump(0.4);
    // A search brings other rows into view without scrolling.
    list.order = TSAnnotationOrderPage; [table scrollRowToVisible:0]; Pump(0.1);
    changesBefore = first.stateChanges;
    list.search = list.rows[150].title;
    Check(first.stateChanges > changesBefore, @"a search renews the state kept");
    list.search = @"";
    // The user searches first; an annotation that is gone; a state that is not one.
    next = launch(kept); next.search = @"o"; next.search = @""; next.shown = YES; Pump(0.1);
    Check(atTop(next), @"after a search the place kept before is not gone to"); [next.view removeFromSuperview];
    NSMutableDictionary *gonePlace = [kept mutableCopy]; gonePlace[@"page"] = @0; gonePlace[@"number"] = @((NSInteger)list.rows.count - 1);
    next = launch(gonePlace); next.shown = YES; Pump(0.1);
    Check(atTop(next) && next.order == TSAnnotationOrderModifiedNewest, @"without the annotation the list begins at the top"); [next.view removeFromSuperview];
    next = launch(@{@"order": @99, @"page": @"x", @"number": @1, @"place": @0}); next.shown = YES; Pump(0.1);
    Check(atTop(next) && next.order == TSAnnotationOrderPage, @"a state that is not one is left"); [next.view removeFromSuperview];
    list.order = TSAnnotationOrderPage;
    list.showAnnotation = show;
    // A small part, magnified: the whole annotation comes into view.
    first.scaleFactor = 3; first.frame = NSMakeRect(0, 800, 600, 100); [first layoutDocumentView];
    PDFAnnotation *small = many[200];
    list.showAnnotation(small); Pump(0.05);
    NSRect smallShown = [first convertRect:small.bounds fromPage:small.page];
    // The stand-in scrolls up and down only.
    Check(NSMinY(smallShown) >= 0 && NSMaxY(smallShown) <= NSMaxY(NSIntersectionRect(first.bounds, first.safeAreaRect)), [@"in a small part: " stringByAppendingString:NSStringFromRect([first convertRect:small.bounds fromPage:small.page])]);
    // The words of marks are read a little at a time, and then found.
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 600, 800);
    CGContextRef drawn = CGPDFContextCreate(consumer, &box, NULL);
    CGContextBeginPage(drawn, NULL);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:drawn flipped:NO];
    [@"marked words" drawAtPoint:NSMakePoint(100, 600) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12]}];
    [NSGraphicsContext restoreGraphicsState];
    CGContextEndPage(drawn); CGPDFContextClose(drawn);
    PDFDocument *words = [[PDFDocument alloc] initWithData:data];
    PDFAnnotation *mark = [[PDFAnnotation alloc] initWithBounds:[[words findString:@"marked words" withOptions:0].firstObject boundsForPage:[words pageAtIndex:0]] forType:PDFAnnotationSubtypeHighlight withProperties:nil];
    mark.userName = @"Uwe"; [[words pageAtIndex:0] addAnnotation:mark];
    [content setHidden:YES]; // No row is drawn, which would read the words too.
    list.search = @"marked"; first.document = words; Pump(0.6);
    Check(list.rows.count == 1, @"the words of a mark are found");
    first.currentSelection = [words findString:@"marked" withOptions:0].firstObject;
    list.showAnnotation(mark);
    Check([first.currentSelection.string isEqualToString:@"marked"], @"the text selected stays selected");
    list.search = @""; [content setHidden:NO];
    // A search for marked words goes on in the PDF read again, at the same place: they are not read at once.
    PDFDocument *(^marks)(void) = ^PDFDocument *{
        PDFDocument *d = [PDFDocument new];
        for (int p = 0; p < 4; p++) {
            [d insertPage:[[[PDFDocument alloc] initWithData:data] pageAtIndex:0] atIndex:(NSUInteger)p];
            PDFPage *page = [d pageAtIndex:(NSUInteger)p];
            for (int i = 0; i < 40; i++) {
                PDFAnnotation *m = [[PDFAnnotation alloc] initWithBounds:mark.bounds forType:PDFAnnotationSubtypeHighlight withProperties:nil];
                m.modificationDate = [NSDate dateWithTimeIntervalSinceReferenceDate:p * 40 + i];
                [page addAnnotation:m];
            }
        }
        return d;
    };
    [content setHidden:NO]; first.document = marks(); list.order = TSAnnotationOrderModifiedNewest; list.search = @"marked";
    for (int i = 0; i < 40 && list.rows.count < 160; i++) Pump(0.1);
    Check(list.rows.count == 160, [NSString stringWithFormat:@"all marks are found (%lu)", (unsigned long)list.rows.count]);
    [table layoutSubtreeIfNeeded];
    [table.enclosingScrollView.contentView scrollToPoint:NSMakePoint(0, NSMinY([table rectOfRow:90]) + 7)]; [table.enclosingScrollView reflectScrolledClipView:table.enclosingScrollView.contentView];
    NSDictionary *found = [list restorableState];
    first.document = marks();
    for (int i = 0; i < 40 && list.rows.count < 160; i++) Pump(0.1);
    Pump(0.2);
    Check([found[@"page"] isEqual:@1] && [[list restorableState] isEqual:found], [NSString stringWithFormat:@"the search goes on at its place (%@, before %@)", [list restorableState], found]);
    Check(fabs(Place(table, 90) + 7) < 1, [NSString stringWithFormat:@"which is in view (%.0f)", Place(table, 90)]);
    // The first rows found leave no room to scroll until the others are read.
    PDFDocument *(^slow)(int) = ^PDFDocument *(int firstRows) {
        PDFDocument *d = [PDFDocument new];
        for (int p = 0; p < 3; p++) {
            [d insertPage:[[[PDFDocument alloc] initWithData:data] pageAtIndex:0] atIndex:(NSUInteger)p];
            PDFPage *page = [d pageAtIndex:(NSUInteger)p];
            for (int i = 0; i < (p == 0 ? firstRows : p == 1 ? 600 : 80); i++) {
                PDFAnnotation *m = [[PDFAnnotation alloc] initWithBounds:p == 1 ? NSMakeRect(5, 5, 4, 4) : mark.bounds forType:PDFAnnotationSubtypeHighlight withProperties:nil];
                if (p == 1) {
                    NSMutableArray<NSValue *> *corners = [NSMutableArray array];
                    for (int q = 0; q < 64 * 4; q++) [corners addObject:[NSValue valueWithPoint:NSMakePoint(q % 2 * 4, q % 4 < 2 ? 4 : 0)]];
                    m.quadrilateralPoints = corners;
                }
                m.modificationDate = [NSDate dateWithTimeIntervalSinceReferenceDate:(3 - p) * 1000 + i];
                [page addAnnotation:m];
            }
        }
        return d;
    };
    NSClipView *seenPart = table.enclosingScrollView.contentView;
    // 0: the user waits; 1: scrolls meanwhile; 2: selects a row meanwhile; 3: the PDF is read again meanwhile.
    for (int turn = 0; turn < 4; turn++) {
        // Room for the wheel to scroll.
        int firstRows = turn == 1 ? 24 : 2, all = firstRows + 80;
        first.document = slow(firstRows);
        for (int i = 0; i < 100 && (int)list.rows.count < all; i++) Pump(0.1);
        [table deselectAll:nil]; [table layoutSubtreeIfNeeded];
        [seenPart scrollToPoint:NSMakePoint(0, NSMinY([table rectOfRow:1]) + 7)]; [table.enclosingScrollView reflectScrolledClipView:seenPart];
        first.document = slow(firstRows);
        for (int i = 0; i < 1000 && (int)list.rows.count != firstRows; i++) Pump(0.002);
        Check((int)list.rows.count == firstRows, [NSString stringWithFormat:@"some rows are found first (%lu)", (unsigned long)list.rows.count]);
        if (turn == 1) {
            // A wheel without phases.
            CGEventRef wheel = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 1, -20);
            [table.enclosingScrollView scrollWheel:[NSEvent eventWithCGEvent:wheel]];
            CFRelease(wheel);
        }
        if (turn == 3) first.document = slow(firstRows);
        if (turn == 2) [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        for (int i = 0; i < 100 && (int)list.rows.count < all; i++) Pump(0.1);
        Pump(0.3);
        double at = Place(table, 1);
        Check((int)list.rows.count == all && (turn == 0 || turn == 3 ? fabs(at + 7) < 1 : turn == 1 ? at < -60 : at > 0), [NSString stringWithFormat:@"%@ (%.0f, %lu rows)", @[@"the place is gone to once there is room", @"not after the user scrolled", @"nor after the user selected a row", @"also when the PDF is read again before that"][(NSUInteger)turn], at, (unsigned long)list.rows.count]);
    }
    list.order = TSAnnotationOrderPage; list.search = @"";
    // A PDF with a password, unlocked while it is shown.
    NSString *path = [NSProcessInfo.processInfo.environment[@"TEST_FOLDER"] stringByAppendingPathComponent:@"locked.pdf"];
    [words writeToFile:path withOptions:@{PDFDocumentUserPasswordOption: @"secret", PDFDocumentOwnerPasswordOption: @"owner"}];
    PDFDocument *locked = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
    first.document = locked; Pump(0.4);
    Check(locked.isLocked && list.rows.count == 0 && list.emptyLabel.hidden, @"nothing is claimed of a locked PDF");
    [locked unlockWithPassword:@"secret"]; Pump(0.5);
    Check(list.rows.count == 1 && !panes.control.hidden, @"unlocked, its annotations are listed");
    // Another PDF.
    first.document = Make(); Pump(0.05);
    Check(list.rows.count == 0, @"the rows of the PDF before are gone");
    Pump(1.6);
    Check(panes.control.hidden && !outline.hidden && panes.showsAnnotations, @"a PDF without annotations shows its outline");
    // One annotation on the last page of a long PDF is found, a little at a time.
    SlowPDF *far = [[SlowPDF alloc] initWithData:Make().dataRepresentation];
    for (int i = 0; i < 40000; i++) [far insertPage:[PDFPage new] atIndex:far.pageCount];
    far.slowPage = 501;
    Note([far pageAtIndex:far.pageCount - 1], 100, @"Far", nil, 1);
    first.document = far;
    for (int i = 0; i < 100 && panes.control.hidden; i++) Pump(0.05);
    Check(!panes.control.hidden && !list.view.hidden && outline.hidden, @"an annotation far into the PDF brings the list chosen before");
    // The drawer closed in the middle of the search: it stops, and is begun again when the drawer opens.
    first.document = Make(); Pump(0.3);
    Check(panes.control.hidden, @"the PDF without annotations is shown first");
    far.furthest = 0;
    first.document = far;
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidCloseNotification object:drawer];
    far.furthest = 0; Pump(1);
    Check(far.furthest < 1000 && panes.control.hidden, [NSString stringWithFormat:@"closed, the drawer goes through no more pages (%lu)", (unsigned long)far.furthest]);
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer];
    for (int i = 0; i < 100 && panes.control.hidden; i++) Pump(0.05);
    Check(!panes.control.hidden, @"open again, the search goes to its end");
    // Closed while the PDF is replaced: looked for when it opens again.
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerDidCloseNotification object:drawer];
    first.document = Make(); Pump(0.3);
    Check(!panes.control.hidden, @"nothing is looked for while the drawer is closed");
    [NSNotificationCenter.defaultCenter postNotificationName:NSDrawerWillOpenNotification object:drawer]; Pump(0.3);
    Check(panes.control.hidden, @"open again, the control is up to date");
    if (failures == 0) puts("PASS: the list of the annotations in the drawer");
} return failures ? 1 : 0; }
'''
with tempfile.TemporaryDirectory(prefix='texshop-annotation-list-view-') as directory:
    temp = Path(directory)
    (temp / 'home/Library/Preferences').mkdir(parents=True)
    for name, text in code.items():
        (temp / name).write_text(text, encoding='utf-8')
    for name in ('MyPDFKitView.h', 'TSDocument.h', 'TSFullSplitWindow.h'):
        (temp / name).write_text('#pragma once\n' + (STAND_IN if name == 'MyPDFKitView.h' else '#import "MyPDFKitView.h"\n'), encoding='utf-8')
    (temp / 'main.m').write_text(MAIN, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-Wall', '-Wno-deprecated-declarations', '-Wno-nonnull', '-fobjc-arc',
                    '-I', str(temp), '-I', str(root / 'Tests'), *include_args(root), str(temp / 'main.m'), *[str(temp / n) for n in names],
                    '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit', '-o', str(temp / 'test')], check=True)
    done = subprocess.run([str(temp / 'test'), *([args.png] if args.png else [])], timeout=120, capture_output=True, text=True,
                          env=dict(os.environ, TEST_FOLDER=str(temp), HOME=str(temp / 'home'), CFFIXED_USER_HOME=str(temp / 'home')))
print(done.stdout, end='')
if args.mutation:
    sys.exit(1 if require_failed_check(args.mutation, done) else 0)
if done.returncode:
    print(done.stderr, file=sys.stderr)
sys.exit(1 if done.returncode else 0)
