#!/usr/bin/env python3
"""The annotation toolbar of the Preview (Issue #49), with production code and nothing on screen.

Builds the production TSAnnotationBar, TSAnnotationTextPopover and TSDocument's AnnotationBar
category (with stand-ins for TSDocument, MyPDFKitView and TSPreviewWindow) and checks:
- the bar in every language: both layouts, their widths (the narrow one at most 480 points, or 560 with the glass pieces of macOS 26),
  labels that fit, names for VoiceOver, the order of the » menu;
- edit mode: one way in and out for each part of the Preview, on its own; the bar shown while in edit mode, More and Remove Image Streams only in edit mode;
- the part the tools act on, the Preview menu item, moving between the Preview window and the
  window that shows both, closing a window;
- in the window that shows both, the bar over the Preview side only (#82): as wide as that side,
  not in the title bar, its band in that side's safe area (and gone with the bar), the toolbar's
  hit area and the area below it, the minimum size of the window kept, the side changed with
  Switch Sides, and groups of tools moved into » where the side is narrow;
- the window of the text: what commits and what discards, the question before changes are discarded (#123),
  that it stays open while the Preview is used, its size and place, the binding to the annotation,
  that a commit is an edit of the PDF, and that closing the bar's window keeps the text (Issue #92):
  also Close (Command-W) typed in it, which closes the window the annotation is in,
  and the Preview moving to another window; the window closing with the bar
  leaves no band under the toolbar when it is shown again;
- the text of the Preview, which stays where it is in the window when the bar is shown and hidden (#123), except at the
  beginning of the PDF, which goes below the bar, and in a split into a top and a bottom part;
- the color and font panels: closed by the bar only while they still serve its document (§3.7);
- on macOS 26 and later, the controls on pieces of glass grouped as in the toolbar, over the soft
  scroll edge, so pages behind the bar show blurred around them and do not hide its icons.

--images DIR also writes pictures of the bar (both layouts, light and dark, en and ja).
--widths prints the width of both layouts in every language.
--mutation NAME checks that the checks catch a broken production line.
"""
import argparse, re, subprocess, sys, tempfile
from pathlib import Path
from mutation_outcome import broken, replace_counted, require_failed_check
from source_tree import source_file

MUTATIONS = {
    'drag-not-ended-before-saving': ('TSDocument-AnnotationBar.m', '    [self.myPDFKitView annotationWillChange];\n    [self keepPending', '    [self keepPending'),
    'fonts-for-notes': ('TSAnnotationBar.m', '    _fontButton.enabled = edit && [self selectionTakesFont];', '    _fontButton.enabled = edit;'),
    'text-button-pale': ('TSAnnotationBar.m', '    for (NSButton *button in @[_colorButton, _fontButton, _textButton])\n', '    for (NSButton *button in @[_colorButton, _fontButton])\n'),
    'discards-without-asking': ('TSAnnotationTextPopover.m', '    if (![self changed] || ![self bindingIsValid]) {\n', '    if (YES) {\n'),
    'always-asks': ('TSAnnotationTextPopover.m', '    if (![self changed] || ![self bindingIsValid]) {\n', '    if (NO) {\n'),
    'late-answer-used': ('TSAnnotationTextPopover.m', ' || popover->_opening != opening)', ')'),
    'close-button-discards': ('TSAnnotationTextPopover.m', '    [self cancel:window];\n    return NO;\n', '    [self finishWithReason:TSAnnotationTextFinishCancel];\n    return NO;\n'),
    'place-forgotten': ('TSAnnotationTextPopover.m', '        _wasMoved = YES;\n', ''),
    'both-parts-edit': ('TSDocument-AnnotationBar.m', '    [(MyPDFKitView *)part applyAnnotationEditMode:on];\n',
                        '    for (PDFView *each in [self annotationBarParts])\n        [(MyPDFKitView *)each applyAnnotationEditMode:on];\n'),
    'switch-keeps-modes': ('TSDocument-AnnotationBar.m', '    if (firstEdits == secondEdits)\n        return;\n', '    if (YES)\n        return;\n'),
    'split-again-edits': ('TSDocument-AnnotationBar.m', '    [_annotationReader discardIfBoundToView:view];\n    // It is out of edit mode when the Preview is split again.\n    [self setAnnotationEditMode:NO ofPart:view];\n', '    [_annotationReader discardIfBoundToView:view];\n'),
    'saving-closes-unchanged': ('TSDocument-AnnotationBar.m', '    if ([self annotationTextPending])\n        [_annotationBar', '    if (YES)\n        [_annotationBar'),
    'drawer-not-told': ('TSDocument-AnnotationBar.m', '    [self annotationBarShownChanged];\n', ''),
    'any-active-view': ('TSDocument-AnnotationBar.m',
        '    if (active != nil && active == self.myPDFKitView2 && window.windowIsSplit)\n', '    if (active != nil)\n'),
    'panels-never-change-hands': ('TSAnnotationBar.m',
        '    if (window == _attachedWindow || TSIsSharedPanel(window) || window == _textPopover.view.window)\n        return;\n    _ownsColorPanel = _ownsFontPanel = NO;\n',
        '    return;\n'),
    'no-binding-check': ('TSAnnotationTextPopover.m',
        '                 && [self changed] && [self bindingIsValid] && TSAnnotationEditingAllowed(_boundDocument);\n',
        '                 && [self changed] && TSAnnotationEditingAllowed(_boundDocument);\n'),
    'hide-keeps-edit-mode': ('TSDocument-AnnotationBar.m',
        '    if (window == nil)\n        return;\n    [self endAnnotationEditing];\n', '    if (window == nil)\n        return;\n'),
    'no-minimum-width': ('TSAnnotationBar.m', '    minSize.width = MAX(minSize.width, _compactWidth);\n', ''),
    'no-glass': ('TSAnnotationBar.m',
        '    if (@available(macOS 26.0, *))\n        return YES;\n    return NO;\n', '    return NO;\n'),
    'one-glass': ('TSAnnotationBar.m',
        '        for (NSArray<NSView *> *group in toolGroups) {\n            NSView *piece = TSAnnotationGroup(group, 2);\n            [views addObject:piece];\n            [groupViews addObject:@[piece]];\n        }\n',
        '        NSMutableArray *all = [NSMutableArray array];\n        for (NSArray<NSView *> *group in toolGroups)\n            [all addObjectsFromArray:group];\n        NSView *piece = TSAnnotationGroup(all, 2);\n        [views addObject:piece];\n        for (NSUInteger i = 0; i < toolGroups.count; i++)\n            [groupViews addObject:i == 0 ? @[piece] : @[]];\n'),
    'more-always-on': ('TSAnnotationBar.m', '    _moreButton.enabled = edit;\n', ''),
    'streams-in-run-mode': ('TSAnnotationBar.m',
        '    if (item.action == @selector(removeStreams:))\n        return _host.annotationEditMode;\n', ''),
    'streams-sent-in-run-mode': ('TSAnnotationBar.m',
        '- (void)removeStreams:(id)sender\n{\n    if (!_host.annotationEditMode)\n        return;\n', '- (void)removeStreams:(id)sender\n{\n'),
    'no-update-after-tool': ('TSAnnotationBar.m', '    // The new annotation is selected: Edit Text follows at once.\n    [self updateControls];\n', ''),
    # The one window takes the annotation toolbar off before the document asks to save the annotations.
    'close-discards-first': ('TSFullSplitWindow.m',
        '    if (! self.myDocument.closingDocument)\n        [[self.myDocument textWindow] close];\n    [self.myDocument annotationWindowWillClose: self];\n',
        '    [self.myDocument annotationWindowWillClose: self];\n    if (! self.myDocument.closingDocument)\n        [[self.myDocument textWindow] close];\n'),
    'popover-while-locked': ('TSAnnotationTextPopover.m', '    if (!TSAnnotationEditingAllowed(view.document)) {\n', '    if (NO) {\n'),
    'write-while-locked': ('TSAnnotationTextPopover.m', '    if (write && !TSAnnotationEditingAllowed(_boundDocument)) {\n', '    if (NO) {\n'),
    'undo-not-shown': ('TSAnnotationTextPopover.m', '    [self readAnnotation:_boundAnnotation];\n', ''),
    'window-never-released': ('TSAnnotationBar.m', '    [_textPopover letGoOfPanel];\n', ''),
    'button-in-the-other-part': ('TSAnnotationBar.m', '_textButton.enabled = edit && (_textPopover.shown || ', '_textButton.enabled = _textPopover.shown || (edit && '),
    'pending-text-unseen': ('TSAnnotationTextPopover.m', '    return self.shown && document != nil && _boundDocument == document && [self changed];', '    return NO;'),
    'commit-is-no-edit': ('TSAnnotationTextPopover.m', '        TSAnnotationNoteChange(_boundDocument, annotation);\n', ''),
    'command-w-closes-popover-only': ('TSAnnotationTextPopover.m', '    if (window != nil)\n        [window performClose:sender];\n', ''),
    'command-w-discards': ('TSAnnotationTextPopover.m', '    NSWindow *window = _boundView.window;\n    [self commitBeforeSaving];\n',
                           '    NSWindow *window = _boundView.window;\n    [self finishWithReason:TSAnnotationTextFinishDiscard];\n'),
    'move-discards-text': ('TSDocument-AnnotationBar.m', '    [bar.textPopover commitBeforeSaving];\n    [self placeAnnotationBarInWindow:nil pane:nil];\n',
                           '    [bar.textPopover finishWithReason:TSAnnotationTextFinishDiscard];\n    [self placeAnnotationBarInWindow:nil pane:nil];\n'),
    'note-stays-with-old-pdf': ('TSDocument-AnnotationBar.m', '        [_annotationReader discardIfBoundToView:(PDFView *)view];\n', ''),
    'note-stays-without-bar': ('TSDocument-AnnotationBar.m', '    if (window == nil || _annotationReader.boundView.window == window)\n        [self closeAnnotationNote];\n', ''),
    'mode-off-discards-text': ('TSDocument-AnnotationBar.m', '        // The text being written is kept: only Cancel drops it.\n        [_annotationBar.textPopover commitBeforeSaving];\n', '        [_annotationBar.textPopover finishWithReason:TSAnnotationTextFinishDiscard];\n'),
    'split-end-discards-text': ('TSDocument-AnnotationBar.m', '    if (_annotationBar.textPopover.boundView == view)\n        [_annotationBar.textPopover commitBeforeSaving];\n', '    [_annotationBar.textPopover discardIfBoundToView:view];\n'),
    'close-discards-text': ('TSDocument-AnnotationBar.m', '    [_annotationBar.textPopover commitBeforeSaving];\n    [self endAnnotationEditing];\n', '    [_annotationBar.textPopover finishWithReason:TSAnnotationTextFinishDiscard];\n    [self endAnnotationEditing];\n'),
    'bar-spans-one-window': ('TSDocument-AnnotationBar.m',
        '    return side.window == [self fullSplitWindow] ? side : nil;\n', '    return nil;\n'),
    'place-of-the-pane-kept': ('TSAnnotationBar.m', '    self.view.frame = NSMakeRect(0, 0, NSWidth(place ? place.bounds : window.frame), TSAnnotationBarHeight);\n', ''),
    'width-set-before-title-bar': ('TSAnnotationBar.m',
        '    [window addTitlebarAccessoryViewController:self];\n    // The title bar changes the width the view comes with by as much as the window was resized since\n    // the bar was last in it, so the view gets the width of its place only now that it is there.\n    NSView *place = self.view.superview;\n    self.view.frame = NSMakeRect(0, 0, NSWidth(place ? place.bounds : window.frame), TSAnnotationBarHeight);\n',
        '    self.view.frame = NSMakeRect(0, 0, NSWidth(window.frame), TSAnnotationBarHeight);\n    [window addTitlebarAccessoryViewController:self];\n'),
    'no-pane-band': ('TSAnnotationBar.m', '    TSDocumentWindowSetPaneBand(pane, TSAnnotationBarHeight);\n', ''),
    'band-stays': ('TSAnnotationBar.m', '        TSDocumentWindowSetPaneBand(pane, 0);\n', ''),
    'narrow-pane-clips': ('TSAnnotationBar.m',
        '    if (compact)\n        while (count > 0 && _widthsWithGroups[count].doubleValue > width)\n            count--;\n', ''),
    'hidden-tools-not-in-menu': ('TSAnnotationBar.m',
        '    for (NSUInteger i = _shownToolGroups; i < _toolGroupButtons.count; i++) {\n',
        '    for (NSUInteger i = _toolGroupButtons.count; i < _toolGroupButtons.count; i++) {\n'),
    'bar-clicks-reach-pages': ('TSDocumentWindowGlass.m',
        '        if (NSPointInRect(local, pane.bounds) && !NSPointInRect(local, TSPaneRectBelowBand(pane)))\n            return YES;\n', ''),
    'rect-under-bar': ('TSDocumentWindowGlass.m',
        '    if (pane != nil)\n        rect = NSIntersectionRect(rect, [view convertRect:TSPaneRectBelowBand(pane) fromView:pane]);\n', ''),
    'parts-not-placed': ('TSDocument-AnnotationBar.m', '    [self.pdfKitWindow placeSplitViewForToolbar];\n', ''),
    'edit-switch-clipped': ('TSAnnotationBar.m', '    if (editInMenu != _editModeInMenu)\n        [self setEditModeInMenu:editInMenu];\n', ''),
    'bar-draws-outside': ('TSAnnotationBar.m', '    view.clipsToBounds = YES;\n', ''),
    # Taking the bar off or putting it back leaves the Preview's top inset and scroller at the old band (#85).
    'band-change-not-placed': ('TSDocument-AnnotationBar.m', '            TSPreviewViewDidLayout(part);\n', '            ;\n'),
    # The window closing takes the bar off without placing the Preview again: a band stays under the toolbar (Issue #92).
    'close-band-not-placed': ('TSDocument-AnnotationBar.m',
        '    [self keepPreviewPlaceInWindow:attached changed:NO while:^{\n        [self placeAnnotationBarInWindow:nil pane:nil];\n    }];\n}\n',
        '    [self placeAnnotationBarInWindow:nil pane:nil];\n}\n'),
    # Issue #123: the text stays where it is in the window, but for the beginning and a top and a bottom part.
    'text-moves-with-bar': ('TSDocument-AnnotationBar.m', '? TSAnnotationBarKeepsPartTop : TSAnnotationBarKeepsText;', '? TSAnnotationBarKeepsPartTop : TSAnnotationBarKeepsPartTop;'),
    'beginning-covered': ('TSDocument-AnnotationBar.m', ' [part.visiblePages containsObject:firstPage] && TSPreviewPaneIsAtTop(part);', ' NO;'),
    'beginning-partly-covered': ('TSDocument-AnnotationBar.m', '            if (kept.atTop)\n                TSPreviewPaneScrollToTop(part);\n', ''),
    'switch-moves-text': ('TSDocument-AnnotationBar.m', 'windowChanged ? TSAnnotationBarKeepsSeenTop', 'windowChanged ? TSAnnotationBarKeepsText'),
    'switch-moves-text-magnified': ('TSDocument-AnnotationBar.m', 'windowChanged ? TSAnnotationBarKeepsSeenTop', 'windowChanged ? TSAnnotationBarKeepsPartTop'),
    'any-page-top-moves': ('TSDocument-AnnotationBar.m', ' [part.visiblePages containsObject:firstPage] &&', ''),
    'top-part-to-the-limit': ('TSDocument-AnnotationBar.m', '            TSPreviewPaneRestore(part, kept.place);\n', '            TSPreviewPaneRestore(part, kept.place);\n            if (kept.atTop)\n                TSPreviewPaneScrollToTop(part);\n'),
    'top-part-covered': ('TSDocument-AnnotationBar.m', 'keepShares ? TSAnnotationBarKeepsPartTop :', 'keepShares ? TSAnnotationBarKeepsText :'),
    'second-part-moves': ('TSDocument-AnnotationBar.m', '(second, keeping)', '(second, TSAnnotationBarKeepsPartTop)'),
    'window-in-the-way': ('TSAnnotationTextPopover.m', '    [_panel setFrameOrigin:best.origin];\n', ''),
    'window-moved-for-nothing': ('TSAnnotationTextPopover.m', '|| !NSIntersectsRect(frame, rect))', '|| NO)'),
    'window-moved-far': ('TSAnnotationTextPopover.m', 'if (way < least &&', 'if (least == CGFLOAT_MAX &&'),
    'window-counted-as-moved': ('TSAnnotationTextPopover.m', '    [_panel setFrameOrigin:best.origin];\n    _placed = [self cornerInWindow:window];\n', '    [_panel setFrameOrigin:best.origin];\n'),
    'window-place-of-user-lost': ('TSAnnotationTextPopover.m', '    [self noteMovedByUserInWindow:window];\n    [_panel setFrameOrigin', '    [_panel setFrameOrigin'),
    'window-needs-all-the-room': ('TSAnnotationTextPopover.m', 'fmax(bottom, fmin(origin.y, NSMaxY(free) - NSHeight(frame)))', 'origin.y'),
    'window-stays-partly-off': ('TSAnnotationTextPopover.m', 'fmax(left, fmin(origin.x, right))', 'origin.x'),
    'window-title-off-the-screen': ('TSAnnotationTextPopover.m', 'NSMinY(free) + 28 - NSHeight(frame)', '-CGFLOAT_MAX'),
    'high-window-pushed-up': ('TSAnnotationTextPopover.m', 'high ? NSMinY(free) + 28 - NSHeight(frame) : NSMinY(free)', 'NSMinY(free)'),
    'wide-window-off-the-right': ('TSAnnotationTextPopover.m', 'wide ? NSMaxX(free) - 100 : ', 'wide ? CGFLOAT_MAX : '),
    'wide-window-pushed-aside': ('TSAnnotationTextPopover.m', 'wide ? NSMinX(free) + 100 - NSWidth(frame) : NSMinX(free)', 'NSMinX(free)'),
    'window-still-in-the-way': ('TSAnnotationTextPopover.m', ' && !NSIntersectsRect(moved, rect)) {', ') {'),
    'keeper-ignores-pane-band': ('TSPreviewScrollerKeeper.m', '        band += fmax(0, up.additionalSafeAreaInsets.top);\n', ''),
}

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
parser.add_argument('--images', type=Path)
parser.add_argument('--widths', action='store_true')
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ['TSAnnotationBar.h', 'TSAnnotationBar.m', 'TSAnnotationTextPopover.h', 'TSAnnotationTextPopover.m',
         'TSDocument-AnnotationBar.m', 'TSDocumentWindowGlass.h', 'TSDocumentWindowGlass.m', 'TSDrawerPlace.h', 'TSPreviewPanePlace.h',
         'TSPreviewScrollerKeeper.h', 'TSPreviewScrollerKeeper.m', 'TSPageBoxGeometry.h', 'TSAnnotationGuard.h', 'TSAnnotationGuard.m',
         'TSAnnotationHistory.h', 'TSAnnotationHistory.m', 'TSExternalPDFReload.h']
text = {n: source_file(root, n).read_text(encoding='utf-8') for n in names}
# The sources whose order of calls is read below.
order_text = {n: source_file(root, n).read_text(encoding='utf-8')
              for n in ('TSDocument.m', 'TSPreviewWindow.m', 'TSHTMLWindow.m', 'TSFullSplitWindow.m')}
if args.mutation:
    n, old, new = MUTATIONS[args.mutation]
    where = text if n in text else order_text
    where[n] = replace_counted(where[n], old, new, args.mutation)

# Unsaved annotations are asked about before a document or a PDF opened by itself closes, not
# while it closes (Issue #92): -close and the Preview window's -close save nothing, and closing the
# window keeps the text being edited. The shared color and font panels are closed by the toolbar
# only (spec §3.7).
def method_body(name, start):
    t = order_text[name]
    a = t.index(start)
    return t[a:t.index('\n}\n', a)]
order_problems = []
document_close = method_body('TSDocument.m', '- (void)close\n{')
if 'callSaveAnnotations' in document_close or 'annotationsExist' in document_close:
    order_problems.append('TSDocument close still saves the annotations itself')
if 'sharedColorPanel] close' in document_close or 'sharedFontPanel] close' in document_close:
    order_problems.append('TSDocument close closes the shared color or font panel itself')
can_close = method_body('TSDocument.m', '- (void)canCloseDocumentWithDelegate:')
if not can_close.index('annotationGuardedCloseWithDelegate') < can_close.index('[super canCloseDocumentWithDelegate:'):
    order_problems.append('closing a document does not ask about the annotations before the text')
preview_close = method_body('TSPreviewWindow.m', '- (void)close\n{')
if 'callSaveAnnotations' in preview_close or 'annotationsExist' in preview_close:
    order_problems.append('the Preview window still saves the annotations while it closes')
for window in ('TSPreviewWindow.m', 'TSHTMLWindow.m'):
    # Asked where the close button and Close both ask (run-pdf-window-close-asks.py runs it).
    should = method_body(window, '- (BOOL)windowShouldClose:(NSWindow *)sender\n{')
    if 'guardAnnotationsWithToken:TSAnnotationTokenClose' not in should:
        order_problems.append(window + ' closes a PDF opened by itself before asking about its annotations')
split_close = method_body('TSFullSplitWindow.m', '- (void)close\n{\n')
if not split_close.index('[[self.myDocument textWindow] close]') < split_close.index('annotationWindowWillClose: self]'):
    order_problems.append('the one window takes the toolbar off before the document asks to save')
# The category's interface comes from the production header.
header = source_file(root, 'TSDocument.h').read_text(encoding='utf-8')
a = header.index('@interface TSDocument (AnnotationBar) <TSAnnotationBarHost>')
category = header[a:header.index('@end', a) + 4]

stub_document = r'''#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TSAnnotationBar.h"
@class TSAnnotationTextPopover, MyPDFKitView;
@interface TSPreviewWindow : NSWindow
@property (nonatomic) BOOL windowIsSplit;
@property (nonatomic, strong) PDFView *activeView;
@property (weak) NSSplitView *pdfKitSplitView;
@property NSInteger placements;
@property NSInteger closeRequests;
- (void)placeSplitViewForToolbar;
@end
@interface TSDocument : NSObject {
@public
    TSAnnotationBar *_annotationBar;
    TSAnnotationTextPopover *_annotationReader;
    BOOL _annotationSaveAllPages;
}
@property (strong) MyPDFKitView *myPDFKitView;
@property (strong) PDFView *myPDFKitView2;
@property (strong) TSPreviewWindow *pdfKitWindow;
@property (strong) NSWindow *oneWindow;
@property BOOL oneWindowShown;
- (BOOL)useFullSplitWindow;
- (id)fullSplitWindow;
@end
''' + category + '\n'

stub_view = r'''#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TSAnnotationBar.h"
#import "TSPreviewDrawerPanes.h"
@interface MyPDFKitView : PDFView <TSAnnotationSelecting>
@property (strong) TSPreviewDrawerPanes *drawerPanes;
@property (strong) PDFAnnotation *gone;   // where the button of the window of the text went
@property (strong) NSWindow *goneFrom;
@property NSRect goneRect;
- (BOOL)annotationEditMode;
@property NSInteger dragsEnded;
@property BOOL editModeValue;
@property NSInteger applied;
@property (strong) PDFAnnotation *selected;
@property (strong) PDFAnnotation *selectOnCommand;   // what a tool selects, as the production tools select what they make
@property (strong) NSMutableArray<NSString *> *commands;
- (void)applyAnnotationEditMode:(BOOL)edit;
- (PDFAnnotation *)selectedAnnotationForEditing;
- (NSPoint)readableTopInWindow;
@end
'''

program = r'''
#import "TestAppKitIsolation.h"
#import "TSAnnotationGuard.h"
#import "TSDocument.h"
#import "MyPDFKitView.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationTextPopover.h"
#import "TSDocumentWindowGlass.h"
#import "TSPreviewScrollerKeeper.h"
#import "TSPreviewPanePlace.h"

static int failures;
static void Check(BOOL ok, NSString *name) { if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }
// The event loop back in the default mode, after what a click started.
static void RunLoop(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
// The same, until a condition holds or two seconds have passed (a loaded machine may be slow).
static void RunLoopUntil(BOOL (^done)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!done() && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

// Localizable.strings of the language under test.
static NSDictionary *Strings;
static IMP OriginalLocalized;
// Only the program's own strings (the main bundle) come from the language under test.
static NSString *TSTestLocalized(NSBundle *self, SEL _cmd, NSString *key, NSString *value, NSString *table) {
    if (self == NSBundle.mainBundle && (table == nil || [table isEqual:@"Localizable"]))
        return Strings[key] ?: value ?: key;
    return ((NSString *(*)(id, SEL, NSString *, NSString *, NSString *))OriginalLocalized)(self, _cmd, key, value, table);
}
static NSWindow *KeyWindow;
static NSWindow *TSTestKeyWindow(id self, SEL _cmd) { return KeyWindow; }

@implementation TSPreviewWindow
- (void)placeSplitViewForToolbar { self.placements++; }
// Close is recorded, not done.
- (void)performClose:(id)sender { self.closeRequests++; }
@end
@implementation TSPreviewDrawerPanes
@end
@implementation TSDocument
- (BOOL)useFullSplitWindow { return self.oneWindowShown; }
- (id)fullSplitWindow { return self.oneWindow; }
@end

@implementation MyPDFKitView
- (void)annotationWillChange { self.dragsEnded++; }
- (instancetype)initWithFrame:(NSRect)frame { if ((self = [super initWithFrame:frame])) _commands = [NSMutableArray array]; return self; }
- (void)applyAnnotationEditMode:(BOOL)edit { self.applied++; self.editModeValue = edit; }
- (BOOL)annotationEditMode { return self.editModeValue; }
- (NSRect)showEditedAnnotation:(PDFAnnotation *)annotation clearOfWindow:(NSWindow *)window { self.gone = annotation; self.goneFrom = window; return self.goneRect; }
- (PDFAnnotation *)selectedAnnotationForEditing { return self.selected; }
// As in MyPDFKitView.m.
- (NSPoint)readableTopInWindow {
    NSClipView *clip = self.documentView.enclosingScrollView.contentView;
    NSPoint edge = TSPreviewPaneWindowEdge(self);
    if (!clip) return edge;
    NSRect seen = [clip convertRect:TSDocumentWindowRectBelowToolbar(clip, clip.bounds) toView:nil];
    return NSIsEmptyRect(seen) ? edge : NSMakePoint(edge.x, NSMaxY(seen));
}
- (void)record:(SEL)s { [self.commands addObject:NSStringFromSelector(s)]; if (self.selectOnCommand) self.selected = self.selectOnCommand; }
- (void)strikeoutAnnotation:(id)s { [self record:_cmd]; }   - (void)highlightAnnotation:(id)s { [self record:_cmd]; }
- (void)underlineAnnotation:(id)s { [self record:_cmd]; }   - (void)squareAnnotation:(id)s { [self record:_cmd]; }
- (void)bsquareAnnotation:(id)s { [self record:_cmd]; }     - (void)circleAnnotation:(id)s { [self record:_cmd]; }
- (void)bcircleAnnotation:(id)s { [self record:_cmd]; }     - (void)arrowAnnotation:(id)s { [self record:_cmd]; }
- (void)textAnnotation:(id)s { [self record:_cmd]; }        - (void)btextAnnotation:(id)s { [self record:_cmd]; }
- (void)popupAnnotation:(id)s { [self record:_cmd]; }       - (void)showColorPanel:(id)s { [self record:_cmd]; }
- (void)showFontPanel:(id)s { [self record:_cmd]; }         - (void)removeStreams:(id)s { [self record:_cmd]; }
- (void)saveAnnotations:(id)s { [self record:_cmd]; }
@end

static PDFDocument *MakeDocument(void) {
    PDFDocument *document = [PDFDocument new];
    for (int i = 0; i < 4; i++) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, 800)];
        [image lockFocus]; [NSColor.whiteColor set]; NSRectFill(NSMakeRect(0, 0, 600, 800)); [image unlockFocus];
        [document insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    }
    return document;
}
static PDFAnnotation *AddText(PDFPage *page, NSString *contents) {
    PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, 100, 120, 30) forType:PDFAnnotationSubtypeFreeText withProperties:nil];
    a.contents = contents; a.alignment = NSTextAlignmentCenter;
    [page addAnnotation:a];
    return a;
}
static NSWindow *MakeWindow(NSRect frame) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    w.toolbar = [[NSToolbar alloc] initWithIdentifier:@"test"];
    return w;
}

static void WriteImage(NSView *view, NSString *path, NSAppearanceName appearance) {
    view.appearance = [NSAppearance appearanceNamed:appearance];
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState]; NSGraphicsContext.currentContext = context;
    [(appearance == NSAppearanceNameDarkAqua ? [NSColor colorWithWhite:0.17 alpha:1] : [NSColor colorWithWhite:0.95 alpha:1]) setFill];
    NSRectFill(view.bounds);
    [NSGraphicsContext restoreGraphicsState];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

// The views that draw a title in the bar fit it.
static void CheckLabels(TSAnnotationBar *bar, NSString *lang, NSString *layout) {
    for (NSView *view in @[bar.editModeButton, bar.saveButton, bar.saveAllCheckBox]) {
        if (view.hiddenOrHasHiddenAncestor || view.superview == nil) continue;
        NSButton *b = (NSButton *)view;
        if (b.imagePosition == NSImageOnly) continue;
        Check(NSWidth(b.frame) + 0.5 >= b.intrinsicContentSize.width,
              [NSString stringWithFormat:@"%@ %@: \"%@\" fits (%.1f < %.1f)", lang, layout, b.title, NSWidth(b.frame), b.intrinsicContentSize.width]);
    }
}

static void TestBar(NSString *lang, NSString *stringsPath, NSString *images, BOOL widths) {
    Strings = [NSDictionary dictionaryWithContentsOfFile:stringsPath];
    Check(Strings.count > 0, [lang stringByAppendingString:@": strings read"]);
    TSDocument *document = [TSDocument new];
    document->_annotationSaveAllPages = YES;   // as a document starts
    MyPDFKitView *first = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    document.myPDFKitView = first;
    TSAnnotationBar *bar = [[TSAnnotationBar alloc] initWithHost:document];
    Check(bar.saveAllCheckBox.state == NSControlStateValueOn, [lang stringByAppendingString:@": All Pages starts on"]);
    NSView *view = bar.view;
    CGFloat narrowLimit = 480;
    if (@available(macOS 26.0, *))
        narrowLimit = 560; // the glass pieces add their insets and gaps
    Check(bar.compactWidth <= narrowLimit, [NSString stringWithFormat:@"%@: the narrow bar is at most %.0f points (%.0f)", lang, narrowLimit, bar.compactWidth]);
    Check(bar.compactWidth < bar.fullWidth, [lang stringByAppendingString:@": the narrow bar is narrower"]);
    if (widths) printf("%-6s full %4.0f  narrow %4.0f\n", lang.UTF8String, bar.fullWidth, bar.compactWidth);
    NSWindow *holder = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, bar.fullWidth, 36) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    holder.releasedWhenClosed = NO;
    [holder.contentView addSubview:view];
    for (int layout = 0; layout < 2; layout++) {
        CGFloat width = layout == 0 ? bar.fullWidth : bar.compactWidth;
        view.frame = NSMakeRect(0, 0, width, 36);
        [view layoutSubtreeIfNeeded];
        [view layoutSubtreeIfNeeded];
        Check(bar.compact == (layout == 1), [NSString stringWithFormat:@"%@: layout %d chosen for its width", lang, layout]);
        Check(bar.colorButton.hiddenOrHasHiddenAncestor == (layout == 1) && bar.saveButton.hiddenOrHasHiddenAncestor == (layout == 1) && bar.overflowButton.hiddenOrHasHiddenAncestor == (layout == 0),
              [NSString stringWithFormat:@"%@: layout %d shows its controls", lang, layout]);
        for (NSButton *tool in bar.toolButtons)
            Check(!tool.isHidden && NSMaxX([tool convertRect:tool.bounds toView:view]) <= width,
                  [NSString stringWithFormat:@"%@: tool %@ shown inside the bar in layout %d", lang, tool.toolTip, layout]);
        Check(!bar.closeButton.isHidden && NSMaxX([bar.closeButton convertRect:bar.closeButton.bounds toView:view]) <= width + 0.5,
              [NSString stringWithFormat:@"%@: close button inside the bar in layout %d", lang, layout]);
        CheckLabels(bar, lang, layout ? @"narrow" : @"full");
        if (images && ([lang isEqual:@"en"] || [lang isEqual:@"ja"])) {
            for (int edit = 0; edit < 2; edit++) {
                first.editModeValue = edit;
                [bar updateControls];
                for (NSAppearanceName a in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua])
                    WriteImage(view, [images stringByAppendingPathComponent:[NSString stringWithFormat:@"bar-%@-%@-%@-%@.png", lang, layout ? @"narrow" : @"full",
                                                                              edit ? @"edit" : @"run", a == NSAppearanceNameAqua ? @"light" : @"dark"]], a);
            }
            first.editModeValue = NO;
            [bar updateControls];
        }
    }
    // Names: every tool has its own, from the annotation menu, also for VoiceOver.
    NSMutableSet *seen = [NSMutableSet set];
    for (NSButton *tool in bar.toolButtons) {
        Check(tool.toolTip.length && [tool.accessibilityLabel isEqual:tool.toolTip], [NSString stringWithFormat:@"%@: tool %ld named", lang, (long)tool.tag]);
        [seen addObject:tool.toolTip ?: @""];
    }
    Check(seen.count == 11, [lang stringByAppendingString:@": the 11 tools have 11 names"]);
    for (NSView *c in @[bar.editModeButton, bar.colorButton, bar.fontButton, bar.textButton, bar.moreButton, bar.overflowButton, bar.closeButton])
        Check(c.accessibilityLabel.length > 0, [NSString stringWithFormat:@"%@: %@ has a name", lang, c.className]);
    // The window of the text: the alignments and the buttons fit side by side.
    TSAnnotationTextPopover *popover = bar.textPopover;
    NSView *content = popover.view;
    content.frame = (NSRect){NSZeroPoint, content.fittingSize};
    [content layoutSubtreeIfNeeded];
    NSSegmentedControl *alignment = popover.alignmentControl;
    Check(alignment.segmentCount == 3, [lang stringByAppendingString:@": three alignments"]);
    Check(NSWidth(alignment.frame) + 0.5 >= alignment.intrinsicContentSize.width
          && NSMaxX([popover.showButton convertRect:popover.showButton.bounds toView:content]) + 12 <= NSMinX(popover.cancelButton.frame) + 0.5
          && NSWidth(popover.showButton.frame) + 0.5 >= popover.showButton.intrinsicContentSize.width
          && NSWidth(popover.cancelButton.frame) + 0.5 >= popover.cancelButton.intrinsicContentSize.width
          && NSMaxX(popover.cancelButton.frame) <= NSMinX(popover.okButton.frame)
          && NSMaxX(popover.okButton.frame) <= NSWidth(content.bounds),
          [NSString stringWithFormat:@"%@: the alignments (%@ / %@ / %@) and the buttons fit", lang,
           [alignment labelForSegment:0], [alignment labelForSegment:1], [alignment labelForSegment:2]]);
    if (widths) printf("%-6s text %4.0f\n", lang.UTF8String, NSWidth(content.frame));
    Check(NSWidth(content.frame) <= 620, [NSString stringWithFormat:@"%@: the window of the text can be 620 points narrow (%.0f)", lang, NSWidth(content.frame)]);
    [holder close];
}

static void TestEditModeAndTargets(void) {
    TSDocument *document = [TSDocument new];
    document->_annotationSaveAllPages = YES;
    MyPDFKitView *first = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    MyPDFKitView *second = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    first.document = MakeDocument(); second.document = first.document;
    document.myPDFKitView = first; document.myPDFKitView2 = second;
    TSPreviewWindow *preview = [[TSPreviewWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 500)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    preview.releasedWhenClosed = NO;
    preview.toolbar = [[NSToolbar alloc] initWithIdentifier:@"preview"];
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:[preview.contentView bounds]];
    [split addSubview:first]; [split addSubview:second];
    [preview.contentView addSubview:split];
    preview.pdfKitSplitView = split;
    document.pdfKitWindow = preview;
    NSSize originalMin = preview.minSize;

    // Into edit mode: the part in use alone (#123); the bar is shown.
    first.drawerPanes = [TSPreviewDrawerPanes new];
    [document setAnnotationEditMode:YES];
    Check(document.annotationEditMode && first.editModeValue && !second.editModeValue, @"edit mode is that of the part in use");
    Check(first.applied == 1 && second.applied == 0, @"the part is told once, the other not");
    Check(!TSAnnotationIsDirty(first.document), @"the PDF is not changed by edit mode");
    Check(first.drawerPanes.annotationBarShown, @"the drawer is told that the bar is shown");
    TSAnnotationBar *bar = document.annotationBar;
    Check(bar.attachedWindow == preview && [preview.titlebarAccessoryViewControllers containsObject:bar], @"edit mode shows the bar in the Preview window");
    Check(preview.minSize.width >= bar.compactWidth && preview.contentMinSize.width >= bar.compactWidth && NSWidth(preview.frame) >= bar.compactWidth,
          @"the window is at least as wide as the narrow bar");
    if (@available(macOS 26.1, *))
        Check(bar.preferredScrollEdgeEffectStyle != NSScrollEdgeEffectStyle.hardStyle,
              @"the pages under the bar get the soft edge of the toolbar, blurred around the glass");
    if (@available(macOS 26.0, *)) {
        // Each group of the toolbar's kind is one piece of glass: markup, shapes, arrow, text,
        // and format. Save Annotations, » and close stand on no piece of glass.
        NSView *(^glassOf)(NSView *) = ^NSView *(NSView *v) {
            for (NSView *up = v.superview; up; up = up.superview)
                if ([up isKindOfClass:NSGlassEffectView.class]) return up;
            return nil;
        };
        NSArray<NSArray<NSNumber *> *> *groups = @[@[@0, @1, @2], @[@3, @4, @5, @6], @[@7], @[@8, @9, @10]];
        NSMutableSet *pieces = [NSMutableSet set];
        for (NSArray<NSNumber *> *group in groups) {
            NSView *piece = glassOf(bar.toolButtons[group.firstObject.unsignedIntegerValue]);
            Check(piece != nil, @"the tools sit on glass");
            for (NSNumber *i in group)
                Check(glassOf(bar.toolButtons[i.unsignedIntegerValue]) == piece, @"a group of tools shares one piece of glass");
            if (piece) [pieces addObject:piece];
        }
        Check(pieces.count == groups.count, @"each group of tools has its own piece of glass");
        NSView *format = glassOf(bar.colorButton);
        Check(format && format == glassOf(bar.fontButton) && format == glassOf(bar.textButton) && format == glassOf(bar.moreButton)
              && ![pieces containsObject:format], @"color, font, text and more share their own piece of glass");
        Check(glassOf(bar.saveButton) == nil && glassOf(bar.saveAllCheckBox) == nil && bar.saveButton.bezelStyle == NSBezelStyleGlass,
              @"Save Annotations is a glass button with All Pages beside it, on no piece of glass");
        Check(glassOf(bar.closeButton) == nil && glassOf(bar.overflowButton) == nil, @"» and close stand on no piece of glass");
        Check(glassOf(bar.editModeButton) == nil, @"the edit mode switch stands on its own");
        for (NSView *v in bar.view.subviews.firstObject.subviews)
            Check(![v isKindOfClass:NSBox.class], @"no separators between pieces of glass");
    }
    [document setAnnotationEditMode:YES];
    Check(first.applied == 1 && second.applied == 0, @"no change, no calls");
    Check(bar.editModeButton.state == NSControlStateValueOn, @"the switch shows edit mode");
    // The other part has a mode of its own, and the bar shows and switches that of the part in use.
    preview.windowIsSplit = YES; preview.activeView = second; [bar updateControls];
    Check(!document.annotationEditMode && bar.editModeButton.state == NSControlStateValueOff && !bar.toolButtons[0].enabled, @"in the other part, the bar shows run mode");
    [bar.editModeButton performClick:nil];
    Check(first.editModeValue && second.editModeValue && document.annotationEditMode, @"the switch turns it on in the part in use");
    preview.activeView = first; [bar.editModeButton performClick:nil];
    Check(!first.editModeValue && second.editModeValue, @"and off in the part in use, not in the other");
    // Switch Views and the end of a split take the modes along; split again, the new part is out of edit mode.
    [document annotationPartsWillSwitch];
    Check(first.editModeValue && !second.editModeValue, @"the modes change places with the parts");
    [document setAnnotationEditMode:YES ofPart:second];
    [document annotationPartWillCollapse:second];
    Check(first.editModeValue && !second.editModeValue && bar.attachedWindow == preview, @"the part that goes leaves edit mode, the other stays in it");
    preview.windowIsSplit = NO; preview.activeView = nil; [bar updateControls];
    // Out of edit mode: the bar stays.
    [document setAnnotationEditMode:NO];
    Check(!first.editModeValue && !second.editModeValue, @"out of edit mode");
    Check(bar.attachedWindow == preview && bar.editModeButton.state == NSControlStateValueOff, @"the bar stays, showing run mode");
    for (NSButton *tool in bar.toolButtons) Check(!tool.enabled, @"tools are off in run mode");
    Check(!bar.textButton.enabled && !bar.colorButton.enabled, @"color, font and text are off in run mode");
    Check(!bar.moreButton.enabled, @"More is off in run mode");
    {
        // Remove Image Streams, from the » menu or sent directly, does nothing in run mode.
        NSMenu *menu = bar.overflowButton.menu;
        [(id<NSMenuDelegate>)bar menuNeedsUpdate:menu];
        NSMenuItem *streams = nil;
        for (NSMenuItem *it in menu.itemArray) if (it.action == @selector(removeStreams:)) streams = it;
        Check(streams && ![(id<NSMenuItemValidation>)bar validateMenuItem:streams], @"Remove Image Streams in the » menu is off in run mode");
        NSUInteger sent = first.commands.count + second.commands.count;
        [NSApp sendAction:@selector(removeStreams:) to:bar from:nil];
        Check(first.commands.count + second.commands.count == sent, @"Remove Image Streams does nothing in run mode");
    }

    // The part the tools act on.
    preview.activeView = nil; Check([document annotationTargetView] == first, @"no active part: the first part");
    preview.windowIsSplit = NO; preview.activeView = second; Check([document annotationTargetView] == first, @"the second part while not split: the first part");
    preview.windowIsSplit = YES; Check([document annotationTargetView] == second, @"the active second part of a split Preview");
    preview.activeView = [[PDFView alloc] initWithFrame:NSZeroRect]; Check([document annotationTargetView] == first, @"another document's view: the first part");
    preview.activeView = second;
    [document setAnnotationEditMode:YES];
    for (NSUInteger i = 0; i < TSAnnotationToolCount(); i++) [bar.toolButtons[i] performClick:nil];
    NSMutableArray *expected = [NSMutableArray array];
    for (NSUInteger i = 0; i < TSAnnotationToolCount(); i++) [expected addObject:NSStringFromSelector(TSAnnotationToolAtIndex(i).action)];
    Check([second.commands isEqual:expected] && first.commands.count == 0, @"the 11 tools reach the active part, in order");
    Check(preview.firstResponder == second, @"the part acted on becomes the first responder");

    // Text button: only for a selected text annotation.
    [bar updateControls]; Check(!bar.textButton.enabled, @"no selection: no text editing");
    Check(bar.moreButton.enabled, @"More is on in edit mode");
    {
        NSMenu *menu = bar.overflowButton.menu;
        [(id<NSMenuDelegate>)bar menuNeedsUpdate:menu];
        NSMenuItem *streams = nil;
        for (NSMenuItem *it in menu.itemArray) if (it.action == @selector(removeStreams:)) streams = it;
        Check(streams && [(id<NSMenuItemValidation>)bar validateMenuItem:streams], @"Remove Image Streams in the » menu is on in edit mode");
        [NSApp sendAction:@selector(removeStreams:) to:bar from:nil];
        Check([second.commands.lastObject isEqual:@"removeStreams:"], @"Remove Image Streams reaches the active part in edit mode");
    }
    PDFPage *page = [second.document pageAtIndex:0];
    PDFAnnotation *square = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(10, 10, 50, 50) forType:PDFAnnotationSubtypeSquare withProperties:nil];
    [page addAnnotation:square];
    second.selected = square; [bar updateControls]; Check(!bar.textButton.enabled, @"a square is not text");
    PDFAnnotation *text = AddText(page, @"Hello");
    second.selected = text; [bar updateControls]; Check(bar.textButton.enabled, @"a text annotation can be edited");
    // Available, the three are drawn in the color of a label (#123).
    for (NSButton *button in @[bar.colorButton, bar.fontButton, bar.textButton])
        Check(button.enabled && [button.contentTintColor isEqual:NSColor.labelColor], [NSString stringWithFormat:@"%@ does not look turned off", button.toolTip]);
    // The Text tool selects what it makes: Edit Text is on right after the click, before any other event.
    second.selected = nil; [bar updateControls]; Check(!bar.textButton.enabled, @"no selection again");
    second.selectOnCommand = text; [bar.toolButtons[8] performClick:nil]; second.selectOnCommand = nil;
    Check(bar.textButton.enabled, @"Edit Text is on right after the Text tool");

    // Menu item.
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"x" action:@selector(displayChoicesPanel:) keyEquivalent:@""];
    NSWindow *source = MakeWindow(NSMakeRect(0, 0, 300, 300));
    KeyWindow = source;
    Check(![document validateAnnotationBarItem:item], @"the menu item is off in the source window");
    KeyWindow = preview;
    Check([document validateAnnotationBarItem:item], @"the menu item is on in the Preview window");
    KeyWindow = nil;
    [source close];
    [document validateAnnotationBarItem:item];
    Check([item.title isEqual:@"Hide Annotation Toolbar"], @"the menu item hides the shown bar");
    // Hiding: run mode, the bar goes, the minimum size comes back.
    [document displayChoicesPanel:item];
    Check(!document.annotationEditMode && !first.editModeValue && !second.editModeValue, @"hiding the bar leaves edit mode");
    Check(bar.attachedWindow == nil && ![preview.titlebarAccessoryViewControllers containsObject:bar], @"hiding takes the bar off the window");
    Check(!first.drawerPanes.annotationBarShown, @"the drawer is told that the bar is gone");
    Check(preview.minSize.width == originalMin.width, @"hiding gives the window its minimum width back");
    [document validateAnnotationBarItem:item];
    Check([item.title isEqual:@"Show Annotation Toolbar"], @"the menu item shows the hidden bar");
    [document displayChoicesPanel:item];
    Check(bar.attachedWindow == preview && !document.annotationEditMode, @"showing the bar does not enter edit mode");

    // The window that shows both: the bar is over the Preview side only (#82), and back.
    NSWindow *one = MakeWindow(NSMakeRect(0, 0, 900, 600));
    NSSize oneMin = one.contentMinSize;
    NSSplitView *sides = [[NSSplitView alloc] initWithFrame:[one.contentView bounds]];
    sides.vertical = YES;
    sides.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSView *left = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 450, 600)];
    NSView *right = [[NSView alloc] initWithFrame:NSMakeRect(451, 0, 449, 600)];
    [sides addSubview:left]; [sides addSubview:right];
    [one.contentView addSubview:sides];
    [sides adjustSubviews];
    document.oneWindow = one;
    [document setAnnotationEditMode:YES];
    [split removeFromSuperview];
    split.frame = right.bounds; split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [right addSubview:split];
    NSInteger placed = preview.placements;
    document.oneWindowShown = YES; [document annotationBarFollowWindowChange];
    [one.contentView layoutSubtreeIfNeeded];
    Check(bar.attachedWindow == one && bar.attachedPane == right && bar.view.superview == right,
          @"the bar moves to the Preview side of the window that shows both");
    Check(![one.titlebarAccessoryViewControllers containsObject:bar] && ![preview.titlebarAccessoryViewControllers containsObject:bar],
          @"the bar is not in the title bar of the window that shows both: it does not span the source");
    NSRect barFrame = [bar.view convertRect:bar.view.bounds toView:nil];
    NSRect rightFrame = [right convertRect:right.bounds toView:nil];
    Check(fabs(NSMinX(barFrame) - NSMinX(rightFrame)) < 0.5 && fabs(NSWidth(barFrame) - NSWidth(rightFrame)) < 0.5,
          [NSString stringWithFormat:@"the bar is as wide as the Preview side (%.0f, side %.0f)", NSWidth(barFrame), NSWidth(rightFrame)]);
    Check(fabs(NSMaxY(barFrame) - NSMaxY(one.contentLayoutRect)) < 0.5, @"the bar is right below the toolbar");
    Check(right.additionalSafeAreaInsets.top == NSHeight(barFrame) && left.additionalSafeAreaInsets.top == 0
          && TSDocumentWindowPaneBand(first) == NSHeight(barFrame) && TSDocumentWindowPaneBand(left) == 0,
          @"the Preview side, not the source, counts the bar as a band under the toolbar");
    Check(preview.placements > placed, @"the parts of the Preview are placed again for the band");
    Check(NSEqualSizes(one.contentMinSize, oneMin), @"the window that shows both keeps its minimum size");
    Check(document.annotationEditMode && first.editModeValue + second.editModeValue == 1, @"edit mode survives the move, in its part");
    Check(preview.minSize.width == originalMin.width, @"the Preview window gets its minimum width back");
    // Where the bar is, points belong to it, not to the pages; the area below the band is below it.
    NSPoint onBar = NSMakePoint(NSMidX(barFrame), NSMidY(barFrame));
    NSPoint onSource = NSMakePoint(NSMidX([left convertRect:left.bounds toView:nil]), NSMidY(barFrame));
    Check(TSDocumentWindowPointIsUnderToolbar(one, onBar), @"a point on the bar is under the toolbar");
    Check(!TSDocumentWindowPointIsUnderToolbar(one, onSource), @"the same height over the source is not");
    NSRect below = TSDocumentWindowRectBelowToolbar(first, first.bounds);
    NSRect belowInWindow = [first convertRect:below toView:nil];
    Check(NSMaxY(belowInWindow) <= NSMinY(barFrame) + 0.5 && NSHeight(below) > 0, @"the area of the pages below the toolbar ends at the bar");
    // Switch Sides: the bar goes with the Preview.
    [split removeFromSuperview]; split.frame = left.bounds; [left addSubview:split];
    [document annotationBarFollowWindowChange];
    Check(bar.attachedPane == left && bar.view.superview == left && right.additionalSafeAreaInsets.top == 0 && left.additionalSafeAreaInsets.top > 0,
          @"Switch Sides takes the bar and its band to the other side");
    // A narrow Preview side: groups of tools go into », the switch, » and close stay inside.
    [sides setPosition:300 ofDividerAtIndex:0];
    [sides adjustSubviews];
    [one.contentView layoutSubtreeIfNeeded];
    [one.contentView layoutSubtreeIfNeeded];
    CGFloat narrow = NSWidth(bar.view.bounds);
    Check(fabs(narrow - NSWidth(left.bounds)) < 0.5 && narrow < bar.compactWidth, [NSString stringWithFormat:@"the bar follows a narrow Preview side (%.0f)", narrow]);
    Check(bar.compact && bar.shownToolGroups < 4, [NSString stringWithFormat:@"a narrow side shows fewer groups of tools (%lu)", (unsigned long)bar.shownToolGroups]);
    for (NSView *c in @[bar.editModeButton, bar.overflowButton, bar.closeButton])
        Check(!c.hiddenOrHasHiddenAncestor && NSMaxX([c convertRect:c.bounds toView:bar.view]) <= narrow + 0.5, @"the switch, » and close stay inside a narrow bar");
    for (NSButton *tool in bar.toolButtons)
        if (!tool.hiddenOrHasHiddenAncestor)
            Check(NSMaxX([tool convertRect:tool.bounds toView:bar.view]) <= narrow + 0.5, @"a tool shown in a narrow bar is inside it");
    NSMenu *overflow = bar.overflowButton.menu;
    [overflow.delegate menuNeedsUpdate:overflow];
    NSMutableArray *hiddenNames = [NSMutableArray array], *menuNames = [NSMutableArray array];
    for (NSButton *tool in bar.toolButtons) if (tool.hiddenOrHasHiddenAncestor) [hiddenNames addObject:tool.toolTip];
    for (NSMenuItem *mi in overflow.itemArray) if (mi.action == @selector(useTool:)) [menuNames addObject:mi.title];
    Check(hiddenNames.count > 0 && [hiddenNames isEqual:menuNames], @"the tools left out are in the menu of », in order");
    NSUInteger before = second.commands.count + first.commands.count;
    for (NSMenuItem *mi in overflow.itemArray)
        if (mi.action == @selector(useTool:)) { [NSApp sendAction:mi.action to:mi.target from:mi]; break; }
    Check(second.commands.count + first.commands.count == before + 1, @"a tool in the menu of » acts on the Preview");
    // Narrower than the switch, » and close: the switch goes into », » and close stay inside, nothing is drawn outside.
    [sides setPosition:90 ofDividerAtIndex:0];
    [sides adjustSubviews];
    [one.contentView layoutSubtreeIfNeeded];
    [one.contentView layoutSubtreeIfNeeded];
    CGFloat tiny = NSWidth(bar.view.bounds);
    Check(tiny < 100 && bar.shownToolGroups == 0 && bar.editModeInMenu && bar.editModeButton.hiddenOrHasHiddenAncestor,
          [NSString stringWithFormat:@"a very narrow side (%.0f) moves the edit mode switch into »", tiny]);
    for (NSView *c in @[bar.overflowButton, bar.closeButton])
        Check(!c.hiddenOrHasHiddenAncestor && NSMinX([c convertRect:c.bounds toView:bar.view]) >= -0.5 && NSMaxX([c convertRect:c.bounds toView:bar.view]) <= tiny + 0.5,
              [NSString stringWithFormat:@"» and close stay inside a very narrow bar (%@)", NSStringFromRect([c convertRect:c.bounds toView:bar.view])]);
    Check(bar.view.clipsToBounds, @"the bar never draws beyond its place");
    [overflow.delegate menuNeedsUpdate:overflow];
    NSMenuItem *editItem = nil;
    for (NSMenuItem *mi in overflow.itemArray) if ([mi.title isEqual:bar.editModeButton.title]) { editItem = mi; break; }
    Check(editItem != nil && editItem.state == (document.annotationEditMode ? NSControlStateValueOn : NSControlStateValueOff), @"» holds the edit mode switch, showing the mode");
    BOOL modeBefore = document.annotationEditMode;
    if (editItem) [NSApp sendAction:editItem.action to:editItem.target from:editItem];
    Check(document.annotationEditMode != modeBefore, @"the edit mode item of » switches edit mode");
    if (document.annotationEditMode != modeBefore) [document setAnnotationEditMode:modeBefore];
    [bar layoutForWidth:300];
    Check(!bar.editModeInMenu && !bar.editModeButton.isHidden, @"the switch comes back where it fits");
    [bar layoutForWidth:bar.compactWidth];
    Check(bar.shownToolGroups == 4, @"the narrow bar shows every group again where it fits");
    [bar layoutForWidth:bar.fullWidth];
    Check(!bar.compact && bar.shownToolGroups == 4, @"the full bar where it fits");
    // In a window whose content runs under the toolbar, the Preview's top inset counts the bar with the toolbar.
    if (@available(macOS 26.0, *)) {
        [sides setPosition:450 ofDividerAtIndex:0];
        [sides adjustSubviews];
        one.styleMask |= NSWindowStyleMaskFullSizeContentView;
        [one.contentView layoutSubtreeIfNeeded];
        [one.contentView layoutSubtreeIfNeeded];
        NSScrollView *scroll = nil;
        NSMutableArray *queue = [NSMutableArray arrayWithObject:first];
        while (queue.count && !scroll) { NSView *v = queue.firstObject; [queue removeObjectAtIndex:0]; if ([v isKindOfClass:NSScrollView.class]) scroll = (NSScrollView *)v; else [queue addObjectsFromArray:v.subviews]; }
        [TSPreviewScrollerKeeper installInView:first];
        TSPreviewViewDidLayout(first);
        CGFloat toolbar = MAX(0, NSHeight([one.contentView frame]) - NSMaxY(one.contentLayoutRect));
        Check(scroll != nil && fabs(scroll.contentInsets.top - (toolbar + NSHeight(barFrame))) < 1,
              [NSString stringWithFormat:@"the Preview's top inset is the toolbar and the bar (%.1f, toolbar %.1f)", scroll.contentInsets.top, toolbar]);
        // #85: taking the bar off and putting it back changes the band but not the size of the
        // Preview, which is not laid out again. Its top inset and its vertical scroller follow
        // the band, also above unit scale.
        // An unsplit Preview fills its place and keeps its size when the band changes.
        BOOL wasSplit = preview.windowIsSplit;
        preview.windowIsSplit = NO;
        first.autoScales = NO;
        first.scaleFactor = 2;
        TSPreviewViewDidLayout(first);
        for (NSNumber *shown in @[@NO, @YES]) {
            if (shown.boolValue) [document showAnnotationBar]; else [document hideAnnotationBar];
            CGFloat band = toolbar + (shown.boolValue ? NSHeight(barFrame) : 0);
            CGFloat mag = scroll.magnification > 1 ? scroll.magnification : 1;
            NSScroller *scroller = scroll.verticalScroller;
            NSRect bar = [scroller convertRect:scroller.bounds toView:nil];
            CGFloat line = NSHeight([one.contentView frame]) - band;
            Check(fabs(scroll.contentInsets.top * mag - band) < 1 && fabs(NSMaxY(bar) - line) < 1.5,
                  [NSString stringWithFormat:@"%@ the bar, the Preview's top inset and scroller follow the band (%.1f, scroller %.1f, line %.1f)",
                   shown.boolValue ? @"after putting back" : @"after taking off", scroll.contentInsets.top * mag, NSMaxY(bar), line]);
        }
        // The window closing takes the bar off too: shown again at the same size, the window is not
        // laid out again, and the Preview under the toolbar must already follow the band (Issue #92).
        [document annotationWindowWillClose:nil];
        {
            CGFloat mag = scroll.magnification > 1 ? scroll.magnification : 1;
            NSScroller *scroller = scroll.verticalScroller;
            NSRect bar = [scroller convertRect:scroller.bounds toView:nil];
            CGFloat line = NSHeight([one.contentView frame]) - toolbar;
            Check(fabs(scroll.contentInsets.top * mag - toolbar) < 1 && fabs(NSMaxY(bar) - line) < 1.5,
                  [NSString stringWithFormat:@"after its window closes with the bar, the Preview's top inset and scroller follow the band (%.1f, scroller %.1f, line %.1f)",
                   scroll.contentInsets.top * mag, NSMaxY(bar), line]);
        }
        [document showAnnotationBar];
        [document setAnnotationEditMode:YES];
        preview.windowIsSplit = wasSplit;
        first.scaleFactor = 1;
        TSPreviewViewDidLayout(first);
        one.styleMask &= ~NSWindowStyleMaskFullSizeContentView;
    }
    document.oneWindowShown = NO;
    [split removeFromSuperview]; [preview.contentView addSubview:split];
    [document annotationBarFollowWindowChange];
    Check(bar.attachedWindow == preview && bar.attachedPane == nil && [preview.titlebarAccessoryViewControllers containsObject:bar],
          @"the bar moves back to the Preview window, under its toolbar");
    // The buttons are in its band again: over the side the bar was elsewhere, and narrower.
    [preview layoutIfNeeded];
    NSRect bandFrame = [bar.view.superview convertRect:bar.view.superview.bounds toView:nil], closeFrame = [bar.closeButton convertRect:bar.closeButton.bounds toView:nil];
    Check(NSContainsRect(bandFrame, closeFrame) && NSMaxX(bandFrame) - NSMaxX(closeFrame) < 20, @"back in the Preview window, the buttons are in the bar, as wide as the window");
    Check(left.additionalSafeAreaInsets.top == 0 && right.additionalSafeAreaInsets.top == 0 && TSDocumentWindowPaneBand(first) == 0,
          @"the band goes with the bar");

    // Closing another window does nothing; closing the bar's window leaves edit mode and takes the bar off.
    [document annotationWindowWillClose:one];
    Check(bar.attachedWindow == preview && (first.editModeValue || second.editModeValue), @"another window closing changes nothing");
    // The Preview window with the bar under its toolbar, its content under the toolbar: closing it
    // places the Preview again for the band without the bar, as it is shown again at the same size (Issue #92).
    NSScrollView *previewScroll = nil;
    CGFloat previewInsetWithBar = 0;
    if (@available(macOS 26.0, *)) {
        preview.styleMask |= NSWindowStyleMaskFullSizeContentView;
        [preview.contentView layoutSubtreeIfNeeded];
        NSMutableArray *queue = [NSMutableArray arrayWithObject:first];
        while (queue.count && !previewScroll) { NSView *v = queue.firstObject; [queue removeObjectAtIndex:0]; if ([v isKindOfClass:NSScrollView.class]) previewScroll = (NSScrollView *)v; else [queue addObjectsFromArray:v.subviews]; }
        [TSPreviewScrollerKeeper installInView:first];
        TSPreviewViewDidLayout(first);
        previewInsetWithBar = previewScroll.contentInsets.top * (previewScroll.magnification > 1 ? previewScroll.magnification : 1);
        Check(previewScroll != nil && first.window == preview && previewInsetWithBar >= NSHeight(barFrame), @"the Preview window's part counts the bar in its top inset");
    }
    [document annotationWindowWillClose:preview];
    Check(bar.attachedWindow == nil && !document.annotationEditMode, @"the bar's window closing ends edit mode");
    if (@available(macOS 26.0, *)) {
        CGFloat mag = previewScroll.magnification > 1 ? previewScroll.magnification : 1;
        CGFloat after = previewScroll.contentInsets.top * mag;
        Check(previewScroll != nil && fabs(previewInsetWithBar - after - NSHeight(barFrame)) < 1,
              [NSString stringWithFormat:@"after the Preview window closes with the bar, its top inset loses the bar (%.1f before, %.1f after, bar %.1f)",
               previewInsetWithBar, after, NSHeight(barFrame)]);
        preview.styleMask &= ~NSWindowStyleMaskFullSizeContentView;
        TSPreviewViewDidLayout(first);
    }

    // The window resized while the bar is hidden: shown again, the bar is as wide as the window,
    // and stays so when the window is resized with it.
    for (NSNumber *shown in @[@600, @1400, @1000]) {
        for (NSNumber *later in @[shown, @(shown.doubleValue + 150)]) {
            NSRect sized = preview.frame; sized.size.width = later.doubleValue;
            [preview setFrame:sized display:NO];
            if (bar.attachedWindow == nil) [document showAnnotationBar];
            [preview layoutIfNeeded];
            CGFloat width = NSWidth(bar.view.frame), window = NSWidth(preview.frame);
            Check(fabs(width - window) < 0.5 && fabs(NSMinX(bar.view.frame)) < 0.5 && bar.compact == (window < bar.fullWidth),
                  [NSString stringWithFormat:@"shown again after a resize, the bar is as wide as the window (%.0f, window %.0f)", width, window]);
        }
        [document hideAnnotationBar];
    }

    // A narrow window gets wider when the bar is shown.
    NSRect frame = preview.frame; frame.size.width = 250; [preview setFrame:frame display:NO];
    [document showAnnotationBar];
    Check(NSWidth(preview.frame) >= bar.compactWidth, @"a narrow window is widened for the bar");
    [document hideAnnotationBar];
    [preview close]; [one close];
}

// The height in the window of a point of the second page.
static CGFloat HeightOf(PDFView *view, CGFloat y) {
    PDFPage *page = [view.document pageAtIndex:1];
    return [view convertPoint:[view convertPoint:NSMakePoint(300, y) fromPage:page] toView:nil].y;
}
static void ScrollTo(PDFView *view, CGFloat y) {
    TSPreviewPanePlace place = { YES, 1, NSMakePoint(0, y) };
    TSPreviewPaneRestore(view, place);
    RunLoop();
}
static void ScrollToBeginning(PDFView *view) {
    TSPreviewPanePlace place = { YES, 0, NSMakePoint(0, 5000) };
    TSPreviewPaneRestore(view, place);
    RunLoop();
}

// The text stays where it is in the window when the bar is shown and hidden (Issue #123), but
// for the beginning of the PDF and a split into a top and a bottom part.
static void TestKeepsPlace(void) {
    if (@available(macOS 26.0, *)) {} else return;   // the pages run under the bar in the test's window
    for (NSNumber *kind in @[@0, @1, @2]) {          // one part, side by side, one above the other
        BOOL split = kind.intValue > 0, stacked = kind.intValue == 2;
        NSString *name = @[@"one part", @"side by side", @"one above the other"][kind.intValue];
        TSDocument *document = [TSDocument new];
        MyPDFKitView *first = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        MyPDFKitView *second = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        first.document = MakeDocument(); second.document = first.document;
        document.myPDFKitView = first; document.myPDFKitView2 = second;
        TSPreviewWindow *preview = [[TSPreviewWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 700)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
            backing:NSBackingStoreBuffered defer:NO];
        preview.releasedWhenClosed = NO;
        preview.toolbar = [[NSToolbar alloc] initWithIdentifier:@"place"];
        NSSplitView *parts = [[NSSplitView alloc] initWithFrame:[preview.contentView bounds]];
        parts.vertical = !stacked;
        parts.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [parts addSubview:first];
        if (split) [parts addSubview:second];
        [preview.contentView addSubview:parts];
        [parts adjustSubviews];
        if (split) [parts setPosition:stacked ? 380 : 500 ofDividerAtIndex:0];
        preview.pdfKitSplitView = parts;
        preview.windowIsSplit = split;
        document.pdfKitWindow = preview;
        NSArray<MyPDFKitView *> *views = split ? @[first, second] : @[first];
        for (MyPDFKitView *view in views) {
            view.autoScales = NO; view.scaleFactor = 1.5;
            [TSPreviewScrollerKeeper installInView:view];
        }
        [preview.contentView layoutSubtreeIfNeeded];
        for (MyPDFKitView *view in views) { TSPreviewViewDidLayout(view); ScrollTo(view, view == first ? 600 : 500); }
        RunLoop();

        CGFloat firstBefore = HeightOf(first, 550), secondBefore = split ? HeightOf(second, 450) : 0;
        CGFloat scaleBefore = first.scaleFactor;
        [document showAnnotationBar];
        RunLoop();
        CGFloat covered = NSHeight(document.annotationBar.view.frame);
        Check(covered > 30 && first.scaleFactor == scaleBefore, [NSString stringWithFormat:@"%@: the bar covers its height (%.1f)", name, covered]);
        if (stacked)
            Check(firstBefore - HeightOf(first, 550) > covered / 2, [NSString stringWithFormat:@"%@: the top part goes below the bar (%.1f, bar %.1f)", name, firstBefore - HeightOf(first, 550), covered]);
        else
            Check(fabs(HeightOf(first, 550) - firstBefore) < 1.5, [NSString stringWithFormat:@"%@: the text stays when the bar is shown (%.1f)", name, HeightOf(first, 550) - firstBefore]);
        if (split && !stacked)
            Check(fabs(HeightOf(second, 450) - secondBefore) < 1.5, [NSString stringWithFormat:@"%@: the text of the second part stays when the bar is shown (%.1f)", name, HeightOf(second, 450) - secondBefore]);
        [document hideAnnotationBar];
        RunLoop();
        Check(fabs(HeightOf(first, 550) - firstBefore) < 1.5, [NSString stringWithFormat:@"%@: the text is where it was after the bar is hidden (%.1f)", name, HeightOf(first, 550) - firstBefore]);
        if (split)
            Check(fabs(HeightOf(second, 450) - secondBefore) < 1.5, [NSString stringWithFormat:@"%@: the text of the second part is where it was after the bar is hidden (%.1f)", name, HeightOf(second, 450) - secondBefore]);

        // The beginning of the PDF is not covered, and comes back when the bar is hidden.
        ScrollToBeginning(first);
        Check(TSPreviewPaneIsAtTop(first), [name stringByAppendingString:@": at the beginning"]);
        CGFloat beginning = HeightOf(first, 550);
        [document showAnnotationBar];
        RunLoop();
        CGFloat moved = beginning - HeightOf(first, 550);
        // A top part keeps to the rule of the split: its insets are taken at the scale of the pages.
        Check(stacked ? fabs(moved - covered / first.scaleFactor) < 1.5 : fabs(moved - covered) < 1.5 && TSPreviewPaneIsAtTop(first),
              [NSString stringWithFormat:@"%@: the beginning goes below the bar (%.1f, bar %.1f)", name, moved, covered]);
        [document hideAnnotationBar];
        RunLoop();
        Check(fabs(HeightOf(first, 550) - beginning) < 1.5, [NSString stringWithFormat:@"%@: the beginning comes back (%.1f)", name, HeightOf(first, 550) - beginning]);

        // The Preview goes to another window and back with the bar: the text does not go up a little each time.
        for (NSNumber *scale in split ? @[] : @[@1, @1.5]) {
            NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 700) styleMask:preview.styleMask backing:NSBackingStoreBuffered defer:NO];
            other.releasedWhenClosed = NO;
            other.toolbar = [[NSToolbar alloc] initWithIdentifier:@"other"];
            document.oneWindow = other;
            first.scaleFactor = scale.doubleValue;
            ScrollTo(first, 600);
            [document showAnnotationBar];
            RunLoop();
            CGFloat start = HeightOf(first, 400);
            for (int times = 0; times < 4; times++) {
                document.oneWindowShown = times % 2 == 0;
                NSWindow *to = document.oneWindowShown ? other : preview;
                [parts removeFromSuperview];
                parts.frame = to.contentView.bounds;
                [to.contentView addSubview:parts];
                [to.contentView layoutSubtreeIfNeeded];
                TSPreviewViewDidLayout(first);
                // As the text goes up where the band is not there.
                TSPreviewPanePlace moved = { YES, 1, NSMakePoint(0, 400) };
                TSPreviewPaneRestoreAt(first, moved, NSMakePoint(0, start + covered));
                [document annotationBarFollowWindowChange];
                RunLoop();
                Check(document.annotationBar.attachedWindow == to && fabs(HeightOf(first, 400) - start) < 1.5,
                      [NSString stringWithFormat:@"the text stays when the Preview changes its window with the bar at %@, %d (%.1f)", scale, times, HeightOf(first, 400) - start]);
            }
            [document hideAnnotationBar];
            [other close];
        }

        // The top of a page further on stays, also where the pages are shown one by one.
        if (!split)
            for (NSNumber *mode in @[@(kPDFDisplaySinglePageContinuous), @(kPDFDisplaySinglePage), @(kPDFDisplayTwoUp)]) {
                first.displayMode = mode.integerValue;
                first.scaleFactor = 1.5;
                [first goToPage:[first.document pageAtIndex:2]];
                RunLoop();
                if (mode.integerValue != kPDFDisplaySinglePageContinuous) TSPreviewPaneScrollToTop(first);
                RunLoop();
                PDFPage *page = [first.document pageAtIndex:2];
                CGFloat (^height)(void) = ^CGFloat { return [first convertPoint:[first convertPoint:NSMakePoint(300, 700) fromPage:page] toView:nil].y; };
                CGFloat before = height();
                [document showAnnotationBar];
                RunLoop();
                Check(fabs(height() - before) < 1.5, [NSString stringWithFormat:@"display mode %@: the top of the third page stays when the bar is shown (%.1f)", mode, height() - before]);
                [document hideAnnotationBar];
                RunLoop();
                Check(fabs(height() - before) < 1.5, [NSString stringWithFormat:@"display mode %@: the top of the third page is where it was after the bar is hidden (%.1f)", mode, height() - before]);
            }
        [preview close];
    }
}

static void TestPopover(void) {
    TSDocument *document = [TSDocument new];
    MyPDFKitView *first = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    MyPDFKitView *second = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    first.document = MakeDocument(); second.document = first.document;
    document.myPDFKitView = first; document.myPDFKitView2 = second;
    TSPreviewWindow *preview = [[TSPreviewWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 500)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    preview.releasedWhenClosed = NO; preview.toolbar = [[NSToolbar alloc] initWithIdentifier:@"p"];
    [preview.contentView addSubview:first];
    document.pdfKitWindow = preview;
    [document setAnnotationEditMode:YES];
    TSAnnotationBar *bar = document.annotationBar;
    TSAnnotationTextPopover *popover = bar.textPopover;
    PDFPage *page = [first.document pageAtIndex:1];
    PDFAnnotation *a = AddText(page, @"Old text");
    NSView *detached = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    void (^open)(PDFAnnotation *, PDFView *) = ^(PDFAnnotation *annotation, PDFView *view) {
        [popover showForAnnotation:annotation inView:view relativeToView:detached];
    };

    open(a, first);
    Check(popover.shown && [popover.textView.string isEqual:@"Old text"] && popover.alignmentControl.selectedSegment == 1, @"the popover shows the text and its alignment");
    popover.textView.string = @"New text"; popover.alignmentControl.selectedSegment = 0;
    NSUInteger generation = TSAnnotationEditGeneration(first.document);
    [popover.okButton performClick:nil];
    Check(!popover.shown && [a.contents isEqual:@"New text"] && a.alignment == NSTextAlignmentLeft, @"OK writes the text and the alignment");
    Check(TSAnnotationEditGeneration(first.document) == generation + 1 && TSAnnotationIsDirty(first.document), @"the text written is an unsaved edit of the PDF");
    open(a, first);
    [popover.okButton performClick:nil];
    Check(TSAnnotationEditGeneration(first.document) == generation + 1, @"OK with nothing changed is no edit");

    // Text typed and not yet put in counts as unsaved (Issue #92).
    open(a, first);
    Check(![popover hasUncommittedTextForDocument:first.document], @"an unchanged popover holds no text");
    popover.textView.string = @"Typed";
    Check([popover hasUncommittedTextForDocument:first.document] && ![popover hasUncommittedTextForDocument:MakeDocument()],
          @"changed text in the popover is unsaved, for its own PDF only");
    // While typesetting may replace the PDF, the text is not put in, and the popover does not open.
    TSAnnotationLockEditing(first.document, 16);
    [popover.okButton performClick:nil];
    Check(popover.shown && [popover.textView.string isEqual:@"Typed"] && [a.contents isEqual:@"New text"] && TSAnnotationEditGeneration(first.document) == generation + 1,
          @"OK while typesetting writes nothing and keeps the text in its window");
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    open(a, first);
    Check(!popover.shown, @"the popover does not open while typesetting");
    TSAnnotationUnlockEditing(first.document, 16);

    open(a, first); popover.textView.string = @"Escaped";
    [popover finishWithReason:TSAnnotationTextFinishCancel];
    Check(!popover.shown && [a.contents isEqual:@"New text"], @"Escape writes nothing");

    // Escape, Cancel and the close button (#123): nothing changed, they close; changed, they ask first.
    __block int asked = 0;
    __block void (^answer)(BOOL) = nil;
    void (^question)(void (^)(BOOL)) = popover.askToDiscard;
    popover.askToDiscard = ^(void (^reply)(BOOL)) { asked++; answer = reply; };
    void (^escape)(void) = ^{ [(id<NSTextViewDelegate>)popover textView:popover.textView doCommandBySelector:@selector(cancelOperation:)]; };
    void (^cancel)(void) = ^{ [popover.cancelButton performClick:nil]; };
    void (^closeButton)(void) = ^{ Check(![popover.panel.delegate windowShouldClose:popover.panel], @"the close button leaves the closing to the window of the text"); };
    for (void (^way)(void) in @[escape, cancel, closeButton]) {
        asked = 0;
        open(a, first); way();
        Check(!popover.shown && asked == 0, @"nothing changed: closed without a question");
        open(a, first); popover.textView.string = @"Half a comment"; way();
        Check(popover.shown && asked == 1, @"changed: asked first");
        if (answer) answer(NO);
        Check(popover.shown && [popover.textView.string isEqual:@"Half a comment"], @"Continue Editing keeps the text");
        way(); if (answer) answer(YES);
        Check(!popover.shown && asked == 2 && [a.contents isEqual:@"New text"], @"Discard Changes writes nothing");
    }
    open(a, first); popover.alignmentControl.selectedSegment = 2; cancel();
    Check(popover.shown && asked == 3, @"another alignment is a change, too");
    // An answer that comes after the window was closed and opened for another text does nothing.
    void (^late)(BOOL) = answer;
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    open(a, first); popover.textView.string = @"Later text"; if (late) late(YES);
    Check(popover.shown, @"an answer to an earlier question closes nothing");
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    Check(popover.cancelButton.keyEquivalent.length == 0, @"Escape stays with the input method: it is not the key of Cancel");
    Check([popover.okButton.keyEquivalent isEqual:@"\r"] && popover.okButton.keyEquivalentModifierMask == NSEventModifierFlagCommand, @"Return alone writes a new line");
    popover.askToDiscard = question;

    // The window stays open while the Preview is clicked, scrolled and searched (#123).
    open(a, first); popover.textView.string = @"Still open";
    NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(50, 50) modifierFlags:0 timestamp:0
                                    windowNumber:preview.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    [NSApp postEvent:click atStart:NO];
    NSEvent *taken = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown untilDate:[NSDate dateWithTimeIntervalSinceNow:0.2] inMode:NSDefaultRunLoopMode dequeue:YES];
    if (taken) [NSApp sendEvent:taken];
    [first goToPage:[first.document pageAtIndex:3]]; RunLoop();
    Check(popover.shown && [popover.textView.string isEqual:@"Still open"] && [a.contents isEqual:@"New text"], @"clicks and scrolling leave the text open");
    [popover.showButton performClick:nil];
    Check(first.gone == a && first.goneFrom == popover.panel && popover.shown, @"the button goes back to the annotation");
    // Opened again for the same annotation: the text being written stays.
    first.selected = a; [document editAnnotationText:nil];
    Check(popover.shown && popover.boundAnnotation == a && [popover.textView.string isEqual:@"Still open"], @"a double click on the annotation leaves its text open");
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    // For another one: the text goes into the first.
    PDFAnnotation *another = AddText(page, @"Another");
    [document editAnnotationText:nil]; popover.textView.string = @"New text";
    first.selected = another; [bar editText:nil];
    Check(popover.shown && popover.boundAnnotation == another && [a.contents isEqual:@"New text"], @"the text of another annotation takes the place of the first");
    popover.textView.string = @"Another one";
    [bar editText:nil];
    Check(popover.shown && [popover.textView.string isEqual:@"Another one"] && [another.contents isEqual:@"Another"], @"the text button leaves the open text open");
    first.selected = nil; [bar editText:nil];
    Check(popover.shown && [popover.textView.string isEqual:@"Another one"], @"also with nothing selected");
    // The part in use is out of edit mode: the button is off there, and the text stays.
    [document setAnnotationEditMode:NO ofPart:second];
    id inUse = preview.activeView; BOOL wasSplit = preview.windowIsSplit; preview.windowIsSplit = YES; preview.activeView = second; [bar updateControls];
    Check([document annotationTargetView] == second, @"the second part is in use");
    Check(!bar.textButton.enabled, @"the text button is off in the part out of edit mode");
    [bar editText:nil];
    Check(popover.shown && [another.contents isEqual:@"Another"], @"and does nothing there");
    preview.activeView = inUse; preview.windowIsSplit = wasSplit; [document setAnnotationEditMode:YES ofPart:second]; [bar updateControls];
    // Undo changed the annotation: an unchanged window shows it, a changed one is left alone.
    another.contents = @"Undone"; [document annotationTextMayHaveChanged];
    Check([popover.textView.string isEqual:@"Another one"], @"typed text is not replaced");
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    open(another, first); another.contents = @"Before"; another.alignment = NSTextAlignmentRight; [document annotationTextMayHaveChanged];
    Check([popover.textView.string isEqual:@"Before"] && popover.alignmentControl.selectedSegment == 2 && ![popover hasUncommittedTextForDocument:first.document],
          @"an unchanged window shows the text and the alignment Undo brought back");
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    // A bar that goes away takes its window with it.
    __weak TSAnnotationTextPopover *gone = nil; __weak NSPanel *gonePanel = nil;
    @autoreleasepool {
        TSAnnotationBar *other = [[TSAnnotationBar alloc] initWithHost:document];
        [other view]; first.selected = another; [other editText:nil];
        gone = other.textPopover; gonePanel = other.textPopover.panel;
        Check(gone.shown && gonePanel != nil, @"another bar opens a window of its own");
        [other.textPopover finishWithReason:TSAnnotationTextFinishDiscard];
    }
    for (int i = 0; i < 20 && gone != nil; i++) @autoreleasepool { RunLoop(); }
    Check(gone == nil, @"the window for the text is released with its bar");
    // Its size, and the place it is moved to, are kept.
    [preview setFrameOrigin:NSMakePoint(200, 200)];
    first.selected = a; [document editAnnotationText:nil];
    NSPanel *panel = popover.panel;
    Check(panel.parentWindow == preview && (panel.styleMask & NSWindowStyleMaskResizable) && !panel.hidesOnDeactivate, @"a window of its own over the Preview, that can be resized");
    Check([panel.title isEqual:@"Text"], [@"named after the annotation: " stringByAppendingString:panel.title]);
    // An annotation that could not be scrolled out from behind the window: the window makes way, as little as it can.
    {
        NSRect screen = preview.screen.visibleFrame;
        NSRect opened = panel.frame;
        // Having made way, it opens at its usual place the next time: it was not moved by the user.
        first.goneRect = NSMakeRect(NSMidX(opened), NSMinY(opened) + 10, 20, 20);
        [popover.showButton performClick:nil];
        Check(!NSEqualRects(panel.frame, opened), @"the window makes way where it was opened");
        first.goneRect = NSZeroRect;
        [popover finishWithReason:TSAnnotationTextFinishDiscard];
        [document editAnnotationText:nil];
        Check(NSEqualRects(panel.frame, opened), [NSString stringWithFormat:@"having made way, it opens at its usual place (%@, %@)", NSStringFromRect(panel.frame), NSStringFromRect(opened)]);
        [panel setFrameOrigin:NSMakePoint(NSMidX(screen) - 200, NSMidY(screen) - 100)];
        NSRect start = panel.frame;
        struct { NSString *name; NSRect rect; int dx, dy; } cases[] = {
            {@"near its bottom", NSMakeRect(NSMidX(start), NSMinY(start) + 10, 20, 20), 0, 1},
            {@"near its top", NSMakeRect(NSMidX(start), NSMaxY(start) - 30, 20, 20), 0, -1},
            {@"near its left side", NSMakeRect(NSMinX(start) + 5, NSMidY(start), 10, 10), 1, 0},
            {@"near its right side", NSMakeRect(NSMaxX(start) - 15, NSMidY(start), 10, 10), -1, 0},
            {@"beside it", NSMakeRect(NSMaxX(start) + 5, NSMidY(start), 10, 10), 0, 0},
        };
        for (int i = 0; i < 5; i++) {
            [panel setFrameOrigin:start.origin];
            first.goneRect = cases[i].rect;
            [popover.showButton performClick:nil];
            CGFloat dx = NSMinX(panel.frame) - NSMinX(start), dy = NSMinY(panel.frame) - NSMinY(start);
            Check(!NSIntersectsRect(panel.frame, cases[i].rect) && (dx > 0) - (dx < 0) == cases[i].dx && (dy > 0) - (dy < 0) == cases[i].dy
                  && NSEqualSizes(panel.frame.size, start.size), [NSString stringWithFormat:@"the window makes way for an annotation %@ (%g, %g)", cases[i].name, dx, dy]);
        }
        // Not off the screen.
        [panel setFrameOrigin:NSMakePoint(NSMidX(screen) - 200, NSMaxY(screen) - NSHeight(start))];
        first.goneRect = NSMakeRect(NSMidX(panel.frame), NSMinY(panel.frame) + 10, 20, 20);
        [popover.showButton performClick:nil];
        Check(NSContainsRect(screen, panel.frame) && !NSIntersectsRect(panel.frame, first.goneRect), @"the window makes way on the screen");
        // A window over most of the screen, with less room than usual above the annotation, and one partly off a corner.
        struct { NSString *name; NSRect frame, rect; } tight[] = {
            {@"with little room", NSMakeRect(NSMinX(screen) + 60, NSMinY(screen) + 20, NSWidth(screen) - 120, NSHeight(screen) - 40), NSMakeRect(NSMidX(screen), NSMinY(screen) + 24, 10, 10)},
            {@"partly off the screen", NSMakeRect(NSMinX(screen) - 20, NSMinY(screen) - 20, NSWidth(start), NSHeight(start)), NSMakeRect(NSMinX(screen) + 100, NSMinY(screen) + 60, 20, 20)},
        };
        for (int i = 0; i < 2; i++) {
            [panel setFrame:tight[i].frame display:NO];
            first.goneRect = tight[i].rect;
            [popover.showButton performClick:nil];
            Check(!NSIntersectsRect(panel.frame, tight[i].rect) && NSContainsRect(screen, panel.frame),
                  [NSString stringWithFormat:@"the window makes way %@ (%@)", tight[i].name, NSStringFromRect(panel.frame)]);
        }
        // One higher than the screen goes aside with its title bar on the screen; one wider, too.
        for (int i = 0; i < 2; i++) {
            NSRect large = i ? NSMakeRect(NSMinX(screen) - 50, NSMidY(screen) - 100, NSWidth(screen) + 100, NSHeight(start))
                             : NSMakeRect(NSMidX(screen) - 200, NSMinY(screen) - 100, NSWidth(start), NSHeight(screen) + 100);
            [panel setFrame:large display:NO];
            first.goneRect = NSMakeRect(NSMidX(screen), NSMidY(screen), 20, 20);
            [popover.showButton performClick:nil];
            NSRect title = NSIntersectionRect(screen, NSMakeRect(NSMinX(panel.frame), NSMaxY(panel.frame) - 28, NSWidth(panel.frame), 28));
            Check(!NSIntersectsRect(panel.frame, first.goneRect) && NSHeight(title) == 28 && NSWidth(title) >= 100,
                  [NSString stringWithFormat:@"a window larger than the screen makes way with its title bar on it (%@)", NSStringFromRect(panel.frame)]);
        }
        // Near the bottom of the screen: below the annotation with less room than usual, the title bar still on the screen.
        struct { NSRect frame, rect; } low[] = {
            {NSMakeRect(NSMinX(screen) + 60, NSMinY(screen) - 100, NSWidth(screen) - 120, NSHeight(screen) + 100), NSMakeRect(NSMidX(screen) - 10, NSMinY(screen) + 35, 20, 20)},
            {NSMakeRect(NSMinX(screen) - 50, NSMinY(screen) + 100 - NSHeight(screen), NSWidth(screen) + 100, NSHeight(screen) + 100), NSMakeRect(NSMidX(screen), NSMinY(screen) + 30, 20, 20)},
            // No room for the title bar below it: aside.
            {NSMakeRect(NSMinX(screen) - 50, NSMinY(screen) + 100 - NSHeight(screen), NSWidth(screen) + 100, NSHeight(screen) + 100), NSMakeRect(NSMidX(screen), NSMinY(screen) + 15, 20, 20)},
        };
        for (int i = 0; i < 3; i++) {
            [panel setFrame:low[i].frame display:NO];
            first.goneRect = low[i].rect;
            [popover.showButton performClick:nil];
            Check(!NSIntersectsRect(panel.frame, first.goneRect) && NSMaxY(panel.frame) >= NSMinY(screen) + 28 && NSMaxY(panel.frame) <= NSMaxY(screen),
                  [NSString stringWithFormat:@"a large window makes way near the bottom of the screen (%d, %@)", i, NSStringFromRect(panel.frame)]);
        }
        // Over the whole screen, near its right side: to the left, as little as it can.
        [panel setFrame:NSMakeRect(NSMinX(screen) - 50, NSMinY(screen) - 100, NSWidth(screen) + 100, NSHeight(screen) + 100) display:NO];
        first.goneRect = NSMakeRect(NSMaxX(screen) - 200, NSMidY(screen), 20, 20);
        [popover.showButton performClick:nil];
        Check(fabs(NSMaxX(panel.frame) - (NSMaxX(screen) - 212)) < 1 && NSMinY(panel.frame) == NSMinY(screen) - 100,
              [NSString stringWithFormat:@"a window wider than the screen goes aside (%@)", NSStringFromRect(panel.frame)]);
        // Most of it off the right side already: enough of the title bar stays.
        [panel setFrame:NSMakeRect(NSMaxX(screen) - 110, NSMinY(screen) - 100, NSWidth(screen) + 100, NSHeight(screen) + 100) display:NO];
        first.goneRect = NSMakeRect(NSMaxX(screen) - 125, NSMidY(screen), 20, 20);
        [popover.showButton performClick:nil];
        Check(NSMinX(panel.frame) == NSMaxX(screen) - 100, [NSString stringWithFormat:@"a window off the right side keeps its title bar there (%@)", NSStringFromRect(panel.frame)]);
        // Moved by the user, and then out of the way: it opens where the user moved it.
        [panel setFrame:NSOffsetRect(opened, 50, -60) display:NO];
        first.goneRect = NSMakeRect(NSMidX(panel.frame), NSMinY(panel.frame) + 10, 20, 20);
        [popover.showButton performClick:nil];
        Check(NSMinY(panel.frame) > NSMinY(opened) - 50, @"a window the user moved makes way, too");
        first.goneRect = NSZeroRect;
        [popover finishWithReason:TSAnnotationTextFinishDiscard];
        [document editAnnotationText:nil];
        Check(NSEqualRects(panel.frame, NSOffsetRect(opened, 50, -60)), [NSString stringWithFormat:@"it opens where the user moved it (%@, %@)", NSStringFromRect(panel.frame), NSStringFromRect(opened)]);
        first.goneRect = NSZeroRect;
        [panel setFrameOrigin:opened.origin];
    }
    NSRect frame = panel.frame;
    [panel setFrame:NSMakeRect(NSMinX(frame) + 30, NSMinY(frame) - 40, NSWidth(frame) + 50, NSHeight(frame) + 60) display:NO];
    NSRect moved = panel.frame;
    CGFloat field = NSHeight(popover.textView.enclosingScrollView.frame);
    [panel layoutIfNeeded];
    Check(NSHeight(popover.textView.enclosingScrollView.frame) >= field, @"the text field grows with the window");
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    Check(panel.parentWindow == nil, @"closed, it is no longer with the Preview");
    [preview setFrameOrigin:NSMakePoint(210, 190)];
    [document editAnnotationText:nil];
    Check(NSEqualRects(panel.frame, NSOffsetRect(moved, 10, -10)),
          [NSString stringWithFormat:@"opened again with the size and at the place it was left at (%@, %@)", NSStringFromRect(panel.frame), NSStringFromRect(moved)]);
    [popover finishWithReason:TSAnnotationTextFinishDiscard];
    first.selected = nil;

    // Saving with nothing typed leaves the window open.
    open(a, first); first.dragsEnded = 0; [document annotationsWillBeSaved];
    Check(popover.shown, @"saving leaves an unchanged text open");
    Check(first.dragsEnded > 0, @"a drag going on ends before saving");
    [popover finishWithReason:TSAnnotationTextFinishDiscard];

    // What ends the editing of the annotation (the bar's close button, the end of the split) keeps the text.
    open(a, first); popover.textView.string = @"Bar closed";
    [document hideAnnotationBar];
    RunLoop();
    Check(!popover.shown && [a.contents isEqual:@"Bar closed"], @"closing the bar keeps the text");
    [document setAnnotationEditMode:YES];
    open(a, second); popover.textView.string = @"Split ended";
    [document annotationPartWillCollapse:second];
    RunLoop();
    Check([a.contents isEqual:@"Split ended"], @"ending the split keeps the second part's text");
    [document setAnnotationEditMode:YES ofPart:second];
    open(a, first); popover.textView.string = @"Mode left";
    [document setAnnotationEditMode:NO ofPart:second];
    Check(popover.shown, @"the other part leaving edit mode leaves the text open");
    [document setAnnotationEditMode:NO];
    RunLoop();
    Check([a.contents isEqual:@"Mode left"], @"leaving edit mode keeps the text");
    [document setAnnotationEditMode:YES];

    // Saving commits first.
    open(a, first); popover.textView.string = @"Saved";
    [document annotationsWillBeSaved];
    Check(!popover.shown && [a.contents isEqual:@"Saved"], @"saving commits the text first");
    RunLoop();

    // Closing a window with the text being edited: the guard rails save first (the text goes in),
    // then the toolbar is taken off. The saved PDF holds the text.
    PDFAnnotation *closing = AddText(page, @"Before closing");
    open(closing, first); popover.textView.string = @"Pending saved text"; popover.alignmentControl.selectedSegment = 2;
    [document annotationsWillBeSaved];
    [document annotationWindowWillClose:nil];
    NSURL *saved = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString]];
    saved = [saved URLByAppendingPathExtension:@"pdf"];
    Check([first.document writeToURL:saved], @"the annotated PDF is written");
    PDFDocument *reread = [[PDFDocument alloc] initWithURL:saved];
    BOOL found = NO;
    for (PDFAnnotation *x in [reread pageAtIndex:1].annotations)
        if ([TSAnnotationTextPopover canEditAnnotation:x] && [x.contents isEqual:@"Pending saved text"] && x.alignment == NSTextAlignmentRight) found = YES;
    Check(found, @"closing after saving keeps the text being edited in the saved PDF");
    [NSFileManager.defaultManager removeItemAtURL:saved error:nil];
    [document showAnnotationBar]; [document setAnnotationEditMode:YES];

    // Closing the bar's window while the PDF stays open keeps the text being edited in it.
    PDFAnnotation *kept = AddText(page, @"Before");
    open(kept, first); popover.textView.string = @"Kept when the window closes";
    [document annotationWindowWillClose:nil];
    Check(!popover.shown && [kept.contents isEqual:@"Kept when the window closes"], @"closing the window keeps the text being edited");
    [document showAnnotationBar]; [document setAnnotationEditMode:YES];

    // Close (Command-W) typed in the text goes to its controller first (it is in the responder chain
    // before the window of the text): the text goes in, and
    // the window the annotation is in is asked to close (Issue #92).
    PDFAnnotation *commandW = AddText(page, @"Before Command-W");
    open(commandW, first); popover.textView.string = @"Kept by Command-W";
    NSInteger requests = preview.closeRequests;
    // Sent up the responder chain from the field typed in, as the menu item sends it.
    Check([popover.textView tryToPerform:@selector(performClose:) with:nil], @"Close typed in the popover reaches the popover");
    Check(!popover.shown && [commandW.contents isEqual:@"Kept by Command-W"], @"Close typed in the popover keeps the text");
    Check(preview.closeRequests == requests + 1, @"Close typed in the popover closes the window the annotation is in");

    // The Preview moving to the window that shows the source too, and back: the text is kept.
    PDFAnnotation *moving = AddText(page, @"Before moving");
    open(moving, first); popover.textView.string = @"Kept when the Preview moves";
    document.oneWindow = MakeWindow(NSMakeRect(0, 0, 900, 600));
    document.oneWindowShown = YES;
    [document annotationBarFollowWindowChange];
    Check(!popover.shown && [moving.contents isEqual:@"Kept when the Preview moves"] && bar.attachedWindow == document.oneWindow,
          @"the Preview moving to another window keeps the text being edited");
    document.oneWindowShown = NO;
    [document annotationBarFollowWindowChange];
    [document.oneWindow close]; document.oneWindow = nil;

    // The binding: a removed annotation, a replaced PDF.
    open(a, first); popover.textView.string = @"Removed";
    [document annotationWillBeRemoved:a];
    Check(!popover.shown && [a.contents isEqual:@"Saved"], @"removing the annotation discards");
    open(a, first); popover.textView.string = @"Gone";
    [page removeAnnotation:a];
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    Check([a.contents isEqual:@"Saved"], @"an annotation no longer on its page is not written");
    a = AddText(page, @"Fresh");
    open(a, first); popover.textView.string = @"Replaced";
    first.document = MakeDocument();
    [document annotationViewDocumentChanged:[NSNotification notificationWithName:PDFViewDocumentChangedNotification object:first]];
    Check(!popover.shown && [a.contents isEqual:@"Fresh"], @"a new PDF in the part discards");
    second.document = first.document;
    PDFAnnotation *b = AddText([first.document pageAtIndex:0], @"B");
    open(b, first); popover.textView.string = @"B2";
    first.document = MakeDocument();
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    Check([b.contents isEqual:@"B"], @"a replaced PDF is never written into");
    // Nothing changed: nothing written.
    first.document = b.page.document;
    open(b, first);
    NSString *before = b.contents;
    [popover finishWithReason:TSAnnotationTextFinishCommit];
    Check(b.contents == before, @"an unchanged popover writes nothing");

    // A note being read goes with its PDF, with itself and with its window, also without the annotation toolbar.
    [document setAnnotationEditMode:NO];
    PDFAnnotation *note = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(60, 60, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
    note.contents = @"Read";
    PDFPage *shown = [first.document pageAtIndex:0];
    [first layoutDocumentView];
    [first goToPage:shown];
    // In the middle of what is shown.
    NSPoint middle = [first convertPoint:NSMakePoint(NSMidX(first.bounds), NSMidY(first.bounds)) toPage:shown];
    note.bounds = NSMakeRect(middle.x - 12, middle.y - 12, 24, 24);
    [shown addAnnotation:note];
    void (^read)(void) = ^{
        [document showAnnotationNote:note inView:first];
        Check([document annotationNoteIsOpen:note], @"the note is open for reading");
    };
    read(); [document annotationViewDocumentChanged:[NSNotification notificationWithName:PDFViewDocumentChangedNotification object:first]];
    Check(![document annotationNoteIsOpen:note], @"a new PDF closes the note being read");
    read(); [document annotationWillBeRemoved:note];
    Check(![document annotationNoteIsOpen:note], @"removing the note closes it");
    [document hideAnnotationBar];
    read(); [document annotationWindowWillClose:nil];
    Check(![document annotationNoteIsOpen:note], @"closing the window closes the note, also without the toolbar");
    [preview close];
}

static void TestSharedPanels(void) {
    TSDocument *document = [TSDocument new];
    MyPDFKitView *first = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    first.document = MakeDocument();
    document.myPDFKitView = first;
    TSPreviewWindow *preview = [[TSPreviewWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 500)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    preview.releasedWhenClosed = NO; preview.toolbar = [[NSToolbar alloc] initWithIdentifier:@"p"];
    NSTextView *source = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 300, 400, 100)];
    [preview.contentView addSubview:first]; [preview.contentView addSubview:source];
    document.pdfKitWindow = preview;
    [document setAnnotationEditMode:YES];
    TSAnnotationBar *bar = document.annotationBar;
    NSWindow *other = MakeWindow(NSMakeRect(0, 0, 300, 300));
    KeyWindow = preview;

    [bar.colorButton performClick:nil];
    Check(bar.ownsColorPanel && [first.commands containsObject:@"showColorPanel:"], @"the color button opens the color panel for this document");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:[NSColorPanel sharedColorPanel]];
    Check(bar.ownsColorPanel, @"the color panel itself becoming key keeps it with the bar");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:other];
    Check(!bar.ownsColorPanel, @"another window becoming key moves the color panel to it");
    // The Font panel is for the text drawn on the page: not for a note, nor with nothing selected.
    first.selected = nil; [bar updateControls];
    Check(!bar.fontButton.enabled && bar.colorButton.enabled, @"Fonts waits for a text annotation, Colors does not");
    first.selected = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(0, 0, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil]; [bar updateControls];
    Check(!bar.fontButton.enabled && bar.textButton.enabled, @"a note has text but no font of its own");
    first.selected = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(0, 0, 80, 24) forType:PDFAnnotationSubtypeFreeText withProperties:nil]; [bar updateControls];
    Check(bar.fontButton.enabled && bar.textButton.enabled, @"a text annotation has both");
    [bar.colorButton performClick:nil]; [bar.fontButton performClick:nil];
    Check(bar.ownsColorPanel && bar.ownsFontPanel, @"both panels opened from the bar");
    [preview makeFirstResponder:source];
    Check(!bar.ownsColorPanel && !bar.ownsFontPanel, @"the source taking the focus moves the panels to it");
    [preview makeFirstResponder:first];
    [bar.fontButton performClick:nil];
    Check(bar.ownsFontPanel && !bar.ownsColorPanel, @"color and font are kept apart");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:[NSFontPanel sharedFontPanel]];
    Check(!bar.ownsFontPanel, @"a closed font panel is no longer the bar's");
    // Closing: only panels still serving the document.
    [bar.colorButton performClick:nil];
    KeyWindow = other;
    [bar closeSharedPanelsIfOwned];
    Check(!bar.ownsColorPanel, @"closing forgets the panels");
    [preview close]; [other close];
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        // After NSApplication, which installs a handler of its own.
        NSSetUncaughtExceptionHandler(FailOnException);
        OriginalLocalized = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(localizedStringForKey:value:table:)), (IMP)TSTestLocalized);
        method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(keyWindow)), (IMP)TSTestKeyWindow);
        NSString *interfaces = @(argv[1]);
        NSString *images = argc > 2 && strlen(argv[2]) ? @(argv[2]) : nil;
        BOOL widths = argc > 3 && !strcmp(argv[3], "widths");
        for (NSString *lang in @[@"en", @"de", @"es", @"fr", @"it", @"ja", @"ko", @"nl", @"pt", @"pt-PT", @"ro", @"zh_CN"])
            TestBar(lang, [interfaces stringByAppendingFormat:@"/%@.lproj/Localizable.strings", lang], images, widths);
        Strings = [NSDictionary dictionaryWithContentsOfFile:[interfaces stringByAppendingString:@"/en.lproj/Localizable.strings"]];
        TestEditModeAndTargets();
        TestKeepsPlace();
        TestPopover();
        TestSharedPanels();
        if (failures == 0) printf("PASS: annotation toolbar (12 languages, edit mode, targets, windows, text popover, shared panels)\n");
        return failures ? 1 : 0;
    }
}
'''

with tempfile.TemporaryDirectory(prefix='texshop-annotation-toolbar-') as tmp:
    tmp = Path(tmp)
    for n, t in text.items():
        (tmp / n).write_text(t, encoding='utf-8')
    (tmp / 'TSDocument.h').write_text(stub_document, encoding='utf-8')
    (tmp / 'MyPDFKitView.h').write_text(stub_view, encoding='utf-8')
    (tmp / 'probe.m').write_text(program, encoding='utf-8')
    (tmp / 'TSPreviewDrawerPanes.h').write_text('#import <Cocoa/Cocoa.h>\n@interface TSPreviewDrawerPanes : NSObject\n@property BOOL annotationBarShown;\n@end\n', encoding='utf-8')
    sources = [tmp / n for n in ('probe.m', 'TSAnnotationBar.m', 'TSAnnotationTextPopover.m', 'TSDocument-AnnotationBar.m', 'TSDocumentWindowGlass.m',
                                 'TSPreviewScrollerKeeper.m', 'TSAnnotationGuard.m', 'TSAnnotationHistory.m')]
    build = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-mmacosx-version-min=14.0', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz',
                            '-I', str(tmp), '-I', str(root / 'Tests'), *map(str, sources), '-o', str(tmp / 'probe')],
                           capture_output=True, text=True)
    if build.returncode:
        broken('the probe did not compile: ' + build.stderr[-2000:])
    if args.images:
        args.images.mkdir(parents=True, exist_ok=True)
    if order_problems:
        print('\n'.join('FAIL: ' + p for p in order_problems))
    result = subprocess.run([str(tmp / 'probe'), str(root / 'Resources/Interfaces'), str(args.images or ''), 'widths' if args.widths else ''],
                            capture_output=True, text=True, timeout=300)
    print(result.stdout, end='')
    if result.returncode and not args.mutation:
        print(result.stderr[-3000:], end='')
    if args.mutation:
        # The order of the calls is checked here, the rest by the probe.
        if not require_failed_check(args.mutation, result) and not order_problems:
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in ['FAIL: ' + p for p in order_problems] + (result.stdout + result.stderr).splitlines()
                     if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode or order_problems:
        sys.exit(1)
