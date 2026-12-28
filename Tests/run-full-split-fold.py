#!/usr/bin/env python3
"""Folding a side of the window that shows the source and the Preview side by side.

Neither side can be dragged narrower than 150 points. Dragged to less than half
of that from the edge, a side folds away, as the sidebar of a Finder window does,
and the divider stays at the edge. Only public API: the split view has no delegate
(macOS 27 takes any delegate for an NSSplitViewController), the minimum widths are
constraints between a drag of the divider and the size of the window, and a side
folds away by being hidden. The keyboard leaves a folded side and never goes into one. The side
opens again at the width it had before: by dragging the divider out of the edge,
with Switch Between Source and Preview (Command-1, wherever the keyboard is), and when TeXShop
shows that side itself (SyncTeX, a jump to an error, a tag, a label, the outline,
the search of the Preview, Advanced Find). Typesetting alone does not open it. The
toolbar item that follows the divider on macOS 26 and later can still be made. Folding is not remembered for other
windows; it comes back when TeXShop restores the window, and it stays with its
side when the source and the Preview change sides. In a split Preview the keyboard
goes to the part used last, unless it has been dragged out of sight (#88).

The production TSFullSplitDivider runs unchanged, with TSDocument's methods
restoreFullSplitDivider, focusFullSplitSide:, revealFullSplitSide:,
revealFullSplitSideOfView:, fullSplitResponderFor:, fullSplitPreviewPart,
doAssociatedWindow and followSourceSideInFullSplitWindow, on the window of the
compiled TSDocument nib, which is never ordered on screen. The divider is dragged
through NSSplitView's own tracking, and out of the leading edge through the
handle TSFullSplitDivider puts there. The calls from SyncTeX, from the error
jumps, from typesetting and from state restoration are checked in the sources.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path
from mutation_outcome import require_failed_check
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

MUTATIONS = {
    # The divider itself.
    'no-folding': ('TSFullSplitDivider.m',
        '    self.folding = YES;\n    side.hidden = YES;\n    [splitView adjustSubviews];\n', '    self.folding = YES;\n'),
    'no-minimum': ('TSFullSplitDivider.m',
        '        [NSLayoutConstraint activateConstraints:widths];\n', ''),
    'minimum-holds-the-window': ('TSFullSplitDivider.m',
        'static const NSLayoutPriority TSFullSplitMinimumWidthPriority = 495;\n', 'static const NSLayoutPriority TSFullSplitMinimumWidthPriority = 999;\n'),
    'minimum-too-weak': ('TSFullSplitDivider.m',
        'static const NSLayoutPriority TSFullSplitMinimumWidthPriority = 495;\n', 'static const NSLayoutPriority TSFullSplitMinimumWidthPriority = 240;\n'),
    # A drag of the divider folds a side at another width than half its minimum; a drag out of
    # the edge still uses the shared half.
    'fold-at-the-minimum': ('TSFullSplitDivider.m',
        '    NSView *side = [self sideFoldedAtPosition:pointer - self.grabOffset];\n',
        '    CGFloat proposed = pointer - self.grabOffset, half = minimum;\n'
        '    NSView *side = proposed < half ? splitView.subviews.firstObject : proposed > [self sharedWidth] - half ? splitView.subviews.lastObject : nil;\n'),
    'fold-only-at-the-edge': ('TSFullSplitDivider.m',
        '    NSView *side = [self sideFoldedAtPosition:pointer - self.grabOffset];\n',
        '    CGFloat proposed = pointer - self.grabOffset, half = 10;\n'
        '    NSView *side = proposed < half ? splitView.subviews.firstObject : proposed > [self sharedWidth] - half ? splitView.subviews.lastObject : nil;\n'),
    'narrow-window-minimum-fixed': ('TSFullSplitDivider.m',
        '            width.constant = minimum;\n', '            ;\n'),
    'delegate-again': ('TSFullSplitDivider.m',
        '        _minimumWidths = widths;\n', '        _minimumWidths = widths;\n        splitView.delegate = (id<NSSplitViewDelegate>)self;\n'),
    'private-name-again': ('TSFullSplitDivider.m',
        '#pragma mark Folding by dragging\n', '- (nullable id)_trailingItemAtDividerIndex:(NSInteger)index\n{\n    return nil;\n}\n\n#pragma mark Folding by dragging\n'),
    'grab-in-the-middle': ('TSFullSplitDivider.m',
        '        ? offset : thickness / 2;\n', '        ? thickness / 2 : thickness / 2;\n'),
    'press-not-watched': ('TSFullSplitDivider.m',
        '            [weakSelf notePress:event];\n', ''),
    # The side dragged out of its edge opens at once, however near the edge the pointer is.
    'edge-opens-at-once': ('TSFullSplitDivider.m',
        '        NSView *folded = [self sideFoldedAtPosition:x];\n',
        '        NSView *folded = [self sideFoldedAtPosition:x];\n'
        '        if (folded == (leading ? splitView.subviews.firstObject : splitView.subviews.lastObject))\n'
        '            folded = nil;\n'),

    'fold-remembered': ('TSFullSplitDivider.m',
        '                [self putBackRememberedShare];\n                if (self.shareAtDragStart > 0)\n',
        '                if (self.shareAtDragStart > 0)\n'),
    'reopens-at-drag-end': ('TSFullSplitDivider.m',
        '                if (self.shareAtDragStart > 0)\n                    self.openSourceFraction = self.shareAtDragStart;\n', ''),
    'keyboard-stays': ('TSFullSplitDivider.m',
        '                self.focusSide(fold == TSFullSplitFoldPreview);\n', '                ;\n'),
    'no-edge-handle': ('TSFullSplitDivider.m',
        '    BOOL show = splitView.isVertical && splitView.subviews.count == 2 && [splitView isSubviewCollapsed:splitView.subviews.firstObject];\n',
        '    BOOL show = NO;\n'),
    'edge-drag-forgets': ('TSFullSplitDivider.m',
        '    if (share > 0)\n        [NSUserDefaults.standardUserDefaults setDouble:MIN(MAX(share, TSFullSplitMinimumFraction), 1 - TSFullSplitMinimumFraction)\n',
        '    if (NO)\n        [NSUserDefaults.standardUserDefaults setDouble:MIN(MAX(share, TSFullSplitMinimumFraction), 1 - TSFullSplitMinimumFraction)\n'),
    'edge-drag-remembers-every-step': ('TSFullSplitDivider.m',
        '        self.restoring = NO;\n        [self followFold];\n        if (event.type == NSEventTypeLeftMouseUp)\n',
        '        self.restoring = NO;\n        [self followFold];\n'
        '        if ([self sourceShare] > 0) [NSUserDefaults.standardUserDefaults setDouble:[self sourceShare] forKey:FullSplitSourceFractionKey];\n'
        '        if (event.type == NSEventTypeLeftMouseUp)\n'),
    'reveal-at-half': ('TSFullSplitDivider.m',
        '    double fraction = self.openSourceFraction;\n', '    double fraction = 0;\n'),
    'not-noted': ('TSFullSplitDivider.m',
        '    if (self.foldChanged)\n        self.foldChanged();\n', ''),
    'stays-folded-on-move': ('TSFullSplitDivider.m',
        '    if (fraction == 0 && fold != TSFullSplitFoldNone) {\n        [self reveal:fold == TSFullSplitFoldSource];\n        return;\n    }\n', ''),
    # The tab at the edge of a folded side.
    'no-tab': ('TSFullSplitDivider.m', '    [self placeEdgeHandle];\n    [self placeRevealTab];\n', '    [self placeEdgeHandle];\n'),
    'tab-on-the-other-edge': ('TSFullSplitDivider.m', '    BOOL leading = folded == splitView.subviews.firstObject;\n', '    BOOL leading = folded != splitView.subviews.firstObject;\n'),
    'tab-click-does-nothing': ('TSFullSplitDivider.m', '    BOOL source = tab.source;\n    [self reveal:source];\n', '    BOOL source = tab.source;\n'),
    'tab-click-no-keyboard': ('TSFullSplitDivider.m', '    [self reveal:source];\n    if (self.focusSide)\n        self.focusSide(source);\n', '    [self reveal:source];\n'),
    'tab-drag-clicks': ('TSFullSplitDivider.m', '            [self.divider dragOutFromEdge:self.leading];\n', '            [self performClick:nil];\n'),
    'tab-drag-never-folds-the-other-side': ('TSFullSplitDivider.m',
        '        NSView *folded = [self sideFoldedAtPosition:x];\n',
        '        NSView *folded = [self sideFoldedAtPosition:x];\n        if (folded != (leading ? splitView.subviews.firstObject : splitView.subviews.lastObject))\n            folded = nil;\n'),
    'tab-stays': ('TSFullSplitDivider.m', '        self.revealTabPlacement = nil;\n        [self.revealTab removeFromSuperview];\n', '        self.revealTabPlacement = nil;\n'),
    'tab-whole-rectangle': ('TSFullSplitDivider.m', '    return inside ? self : nil;\n', '    return self;\n'),
    'tab-not-named': ('TSFullSplitDivider.m', '    tab.accessibilityLabel = name;\n', ''),
    'tab-not-a-button': ('TSFullSplitDivider.m', '        self.accessibilityRole = NSAccessibilityButtonRole;\n', ''),
    # TSDocument.
    'command-1-folded': ('TSDocument.m',
        '    [self revealFullSplitSide: ! toPreview];\n', ''),
    'swap-moves-fold': ('TSDocument.m',
        '    if (sourceFolded || previewFolded)\n        [self.fullSplitDivider fold: sourceFolded];\n', ''),
    'error-folded': ('TSDocument.m',
        '                [fullSplitWindow makeKeyAndOrderFront: self];\n                [self revealFullSplitSide: YES];\n',
        '                [fullSplitWindow makeKeyAndOrderFront: self];\n'),
    'not-saved': ('TSDocument.m',
        '        [coder encodeInteger: folded forKey:@"TSFullSplitFoldedSide"];\n', ''),
    'restored-open': ('TSDocument.m',
        '                [self.fullSplitDivider fold: folded == 1];\n', ''),
    'restored-width-lost': ('TSDocument.m',
        '                if (isfinite(share) && share > 0 && share < 1)\n                    self.fullSplitDivider.openSourceFraction = share;\n', ''),
    'restored-width-a-tenth': ('TSDocument.m',
        '                double share = [coder decodeDoubleForKey:@"TSFullSplitOpenSourceShare"];\n',
        '                double share = [TSFullSplitDivider usableFraction: [coder decodeDoubleForKey:@"TSFullSplitOpenSourceShare"]];\n'),
    'reveal-at-least-a-tenth': ('TSFullSplitDivider.m',
        '    double fraction = self.openSourceFraction;\n', '    double fraction = [TSFullSplitDivider usableFraction:self.openSourceFraction];\n'),
    'handle-one-point': ('TSFullSplitDivider.m',
        '    frame.size.width = MAX(splitView.dividerThickness, TSFullSplitEdgeHandleWidth);\n',
        '    frame.size.width = splitView.dividerThickness;\n'),
    'command-1-from-a-field': ('TSDocument.m',
        '    if ([self.fullSplitDivider isFolded: NO])\n        toPreview = YES;\n', '    if (NO)\n        toPreview = YES;\n'),
    'keyboard-into-folded': ('TSDocument.m',
        '    if ([self.fullSplitDivider isFolded: YES] && [view isDescendantOf: splitView])\n        return (NSResponder *)[self fullSplitPreviewPart] ?: responder;\n', ''),
    # The part of a split Preview that takes the keyboard (#88).
    'preview-first-part': ('TSDocument.m',
        '    MyPDFKitView *used = self.pdfKitWindow.activeView == second ? second : first;\n',
        '    MyPDFKitView *used = first;\n'),
    'hidden-part-kept': ('TSDocument.m',
        '    if (! TSPreviewPaneCapture(used).valid && TSPreviewPaneCapture(other).valid)\n        return other;\n', ''),
    'hidden-part-always-left': ('TSDocument.m',
        '    if (! TSPreviewPaneCapture(used).valid && TSPreviewPaneCapture(other).valid)\n',
        '    if (! TSPreviewPaneCapture(used).valid)\n'),
    'unsplit-second-part': ('TSDocument.m',
        '    if (! self.pdfKitWindow.windowIsSplit || second == nil || second.window != first.window)\n',
        '    if (second == nil || second.window != first.window)\n'),
    'command-1-first-part': ('TSDocument.m',
        '        [fullSplitWindow makeFirstResponder: [self fullSplitPreviewPart]];\n',
        '        [fullSplitWindow makeFirstResponder: self.myPDFKitView];\n'),
    'fold-focus-first-part': ('TSDocument.m',
        '(NSResponder *)textView : (NSResponder *)[self fullSplitPreviewPart]];\n',
        '(NSResponder *)textView : (NSResponder *)self.myPDFKitView];\n'),
    'window-lets-keyboard-in': ('TSFullSplitWindow.m',
        '        aResponder = [self.myDocument fullSplitResponderFor: aResponder];\n', '        ;\n'),
    'tag-folded': ('TSDocument.m',
        '            [textView scrollRangeToVisible: gotoRange];\n            [self revealFullSplitSide: YES];\n',
        '            [textView scrollRangeToVisible: gotoRange];\n'),
    'outline-folded': ('MyPDFKitView.m',
        '\t\t[self.window performSelector: @selector(revealSideOfView:) withObject: self];\n}', '\t\t;\n}'),
    'advanced-find-folded': ('TSAdvancedFindResultsView.m',
        '        [revealing revealSideOfView:textView];\n', '        ;\n'),
    'sync-to-source-folded': ('TSDocument-SyncTeX.m',
        '        else\n            [newDocument revealFullSplitSide: YES];\n', ''),
    'sync-to-preview-folded': ('TSDocument.m',
        '    [self revealFullSplitSide: NO];\n    if (! [fullSplitWindow isKeyWindow])', '    if (! [fullSplitWindow isKeyWindow])'),
    'sync-to-preview-skips-shared-step': ('TSDocument-SyncTeX.m',
        '\t[self showPreviewAfterSourceSync];\n', ''),
    'context-sync-skips-single-window': ('TSDocument-SyncConTeXt.m',
        '    [self showPreviewAfterSourceSync];\n', '    if (! useFullSplitWindow)\n        [self showPreviewAfterSourceSync];\n'),
    'typeset-keyboard-to-folded': ('TSDocument-Jobs.m',
        '                            if (! [self returnAfterTypeset] && ! [self.fullSplitDivider isFolded: NO])\n                                [fullSplitWindow makeFirstResponder:[self fullSplitPreviewPart]];\n',
        '                            if (! [self returnAfterTypeset])\n                                [fullSplitWindow makeFirstResponder:[self fullSplitPreviewPart]];\n', 1),
    'typeset-first-part': ('TSDocument-Jobs.m',
        '[fullSplitWindow makeFirstResponder:[self fullSplitPreviewPart]];', '[fullSplitWindow makeFirstResponder:self.myPDFKitView];', 1),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ('TSFullSplitDivider.m', 'TSPreviewSplitDivider.m', 'TSDocument.m', 'TSDocument-SyncTeX.m', 'TSDocument-SyncOld.m',
         'TSDocument-SyncConTeXt.m', 'MyPDFKitView.m', 'TSDocument-Jobs.m', 'TSFullSplitWindow.m', 'TSAdvancedFindResultsView.m')
original = {name: source_file(root, name).read_text(encoding='latin1') for name in names}
text = dict(original)
if args.mutation:
    name, old, new, *first = MUTATIONS[args.mutation]
    # A mutation of one of two identical places changes the first.
    assert text[name].count(old) == (2 if first else 1), args.mutation
    text[name] = text[name].replace(old, new, 1)

failures = []
def check(ok, message):
    if not ok:
        failures.append(message)
        print('FAIL:', message)

# The calls that open a folded side, or keep it folded, in the sources.
document = text['TSDocument.m']
def between(source, start, end):
    i = source.index(start)
    return source[i:source.index(end, i)]
single_error = between(document, '    else if (self.rootDocument == nil)\n    {\n        if (errorNumber > 0) {', '\n- (void)addTabbedWindows')
check(re.search(r'\[fullSplitWindow makeKeyAndOrderFront: self\];\s*\[self revealFullSplitSide: YES\];\s*if \(myErrorText == nil\)', single_error),
      'a jump to an error in the single window opens a folded source first')
# Every SyncTeX path (and the older ones) that would bring the other window forward opens the folded side
# in the single window: towards the source YES, towards the Preview NO.
sync_sites = [('TSDocument-SyncTeX.m', '- (BOOL)doSyncTeXForPage: ', 'newDocument', 'YES'),
              ('TSDocument-SyncTeX.m', '- (BOOL)doPreviewSyncTeXWithFilename:', 'self', 'NO'),
              ('TSDocument-SyncOld.m', '- (BOOL)doSyncTeXForPageOld: ', 'newDocument', 'YES'),
              ('TSDocument-SyncOld.m', '- (BOOL)doPreviewSyncTeXWithFilenameOld:', 'self', 'NO'),
              ('TSDocument-SyncConTeXt.m', '- (BOOL)finishBackwardContextSync\n', 'newDocument', 'YES'),
              ('TSDocument-SyncConTeXt.m', '- (BOOL)finishForwardContextSync\n', 'self', 'NO')]
def compiled(source):
    return re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), source, flags=re.S)
for name, signature, receiver, side in sync_sites:
    source = compiled(text[name])
    starts = [m.start() for m in re.finditer(re.escape(signature), source)]
    check(len(starts) == 1, f'{name}: one compiled {signature.split(":")[0]}')
    if len(starts) != 1:
        continue
    body = source[starts[0]:source.index('\n}\n', starts[0])]
    if side == 'NO':
        # Towards the Preview, every path ends in the shared step, which opens the folded Preview (#118).
        # The shared step is called on its own, never only for one kind of window.
        check(re.search(r'[;{}]\s*\[self showPreviewAfterSourceSync\];', body) is not None and 'makeKeyAndOrderFront' not in body,
              f'{name} {signature.split(":")[0].strip()}: the single window opens a folded Preview')
        continue
    check(re.search(r'if\s*\(\s*!\s*useFullSplitWindow\s*\)(?:(?!revealFullSplitSide|\n\s*return).)*?makeKeyAndOrderFront:self\];\s*\}?\s*else\s*\['
                    + receiver + r' revealFullSplitSide: ' + side + r'\];', body, re.S) is not None,
          f'{name} {signature.split(":")[0].strip()}: the single window opens a folded {"source" if side == "YES" else "Preview"}')
shared = production_method(document, '- (void)showPreviewAfterSourceSync')
check(re.search(r'if \(! useFullSplitWindow\) \{\s*\[self\.pdfKitWindow makeKeyAndOrderFront: self\];\s*return;\s*\}\s*'
                r'\[self revealFullSplitSide: NO\];', shared) is not None,
      'after a sync from the source, the single window opens a folded Preview; separate windows bring the Preview forward')
kit = compiled(text['MyPDFKitView.m'])
new_sync = kit[kit.index('- (BOOL)doNewSync: (NSPoint) thePoint'):]
new_sync = new_sync[:new_sync.index('\n}\n')]
check(len(re.findall(r'if \(! \[self\.myDocument useFullSplitWindow\]\)\s*\[myTextWindow makeKeyAndOrderFront:self\];\s*'
                     r'else\s*\[self\.myDocument revealFullSplitSide: YES\];', new_sync)) == 2,
      'the search sync of MyPDFKitView opens a folded source in the single window, at both of its places')
jobs = text['TSDocument-Jobs.m']
check(len(re.findall(r'\[fullSplitWindow makeKeyAndOrderFront: self\];\s*(?://[^\n]*\s*)?if \(! \[self returnAfterTypeset\] && ! \[self\.fullSplitDivider isFolded: NO\]\)\s*'
                     r'\[fullSplitWindow makeFirstResponder:\[self fullSplitPreviewPart\]\];', jobs)) == 2,
      'typesetting does not give the keyboard to a folded Preview, and gives it to the part of the Preview used last, at both of its places')
check('[self revealFullSplitSide' not in jobs, 'typesetting alone does not open a folded side')
encode = production_method(document, '- (void)encodeRestorableStateWithCoder:(NSCoder *)coder')
check(re.search(r'if \(useFullSplitWindow\) \{[^}]*\[coder encodeInteger: folded forKey:@"TSFullSplitFoldedSide"\];\s*'
                r'\[coder encodeDouble: self\.fullSplitDivider\.openSourceFraction forKey:@"TSFullSplitOpenSourceShare"\];', encode, re.S),
      'the single window saves which side is folded and how wide the source was')
restore = production_method(document, '- (void)restoreStateWithCoder:(NSCoder *)coder')
check(re.search(r'\[self restoreFullSplitDivider\];\s*NSInteger folded = \[coder decodeIntegerForKey:@"TSFullSplitFoldedSide"\];\s*'
                r'if \(folded == 1 \|\| folded == 2\) \{\s*\[self\.fullSplitDivider fold: folded == 1\];\s*'
                r'(?://[^\n]*\s*)?double share = \[coder decodeDoubleForKey:@"TSFullSplitOpenSourceShare"\];\s*'
                r'if \(isfinite\(share\) && share > 0 && share < 1\)\s*self\.fullSplitDivider\.openSourceFraction = share;', restore),
      'a restored single window folds its side after the divider is in place, then takes the width it had')

# Other jumps into a folded side open it: tags and labels into the source; the outline, the search
# results of the drawer and the toolbar search of the single window into the Preview; Advanced Find into
# the source, through the window. The single window lets the keyboard into no folded side.
for name, signature, call, label in [
        ('TSDocument.m', '- (void) doLabel: (id)sender', '[self revealFullSplitSide: YES];', 'a label opens a folded source'),
        ('TSDocument.m', '- (void) doTag: (id)sender', '[self revealFullSplitSide: YES];', 'a tag opens a folded source'),
        ('MyPDFKitView.m', '- (IBAction) takeDestinationFromOutline: (id) sender', '[self.window performSelector: @selector(revealSideOfView:) withObject: self];', 'the outline opens a folded Preview'),
        ('MyPDFKitView.m', '- (void) tableViewSelectionDidChange: (NSNotification *) notification', '[self.window performSelector: @selector(revealSideOfView:) withObject: self];', 'a search result of the drawer opens a folded Preview'),
        ('MyPDFKitView.m', '- (void) doFindOneFullWindow: (id) sender', '[self.window performSelector: @selector(revealSideOfView:) withObject: self];', 'the toolbar search of the single window opens a folded Preview'),
        ('TSAdvancedFindResultsView.m', '- (BOOL)showItemAtRow:(NSInteger)row', '[revealing revealSideOfView:textView];', 'a result of Advanced Find opens a folded source'),
        ]:
    try:
        body = production_method(text[name], signature)
    except AssertionError:
        check(False, f'{name}: one {signature}')
        continue
    check(call in body, label)
check(compiled(text['TSFullSplitWindow.m']).count('- (BOOL)makeFirstResponder:(NSResponder *)aResponder\n{\n    BOOL\tresult;\n    \n'
      '    // Not into a side folded away (a window without its document sends it where it is asked).\n'
      '    if (self.myDocument != nil)\n        aResponder = [self.myDocument fullSplitResponderFor: aResponder];\n'
      '    result = [super makeFirstResponder:aResponder];') == 1, 'the single window sends the keyboard to the open side')
check('- (void)revealSideOfView:(NSView *)view\n{\n    [self.myDocument revealFullSplitSideOfView: view];\n}' in text['TSFullSplitWindow.m'],
      'the single window opens the side of a view for Advanced Find')

# Only public API: no delegate of the split view (macOS 27 takes any delegate for an
# NSSplitViewController), and no private method names of AppKit.
divider_source = compiled(text['TSFullSplitDivider.m'])
check(re.search(r'\.delegate\s*=|setDelegate:', divider_source) is None, 'the divider is no delegate of the split view')
check(re.search(r'-\s*\([^)]*\)\s*_[A-Za-z]', divider_source) is None and '_leadingItemAtDividerIndex' not in divider_source
      and '_trailingItemAtDividerIndex' not in divider_source, 'the divider uses no private method names of AppKit')

methods = ['- (void) restoreFullSplitDivider', '- (void) focusFullSplitSide: (BOOL)source', '- (void) revealFullSplitSide: (BOOL)source',
           '- (void) doAssociatedWindow', '- (void) followSourceSideInFullSplitWindow',
           '- (void) revealFullSplitSideOfView: (NSView *)view', '- (NSResponder *) fullSplitResponderFor: (NSResponder *)responder',
           '- (NSView *) fullSplitPreviewPart']
extracted = {m: production_method(document, m) for m in methods}
fragments = [('complete method:' + m, original['TSDocument.m'], production_method(original['TSDocument.m'], m)) for m in methods]

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "TestAppKitIsolation.h"
#import "TSFullSplitDivider.h"
#import "globals.h"
#import "TSPreviewPanePlace.h"
// The drawer that follows the pointer has a test of its own (run-drawer-at-screen-edge.py).
#define TSDocumentWindowPlaceDrawers(window) ((void)0)
#define TSDrawerSideRefresh(drawer) ((void)0)
static int failures;
static void Check(BOOL ok, NSString *name) { if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }

@interface FakePreviewWindow : NSObject
@property NSView *pdfKitSplitView;
@property BOOL windowIsSplit;
@property (weak) PDFView *activeView;
@end
static FakePreviewWindow *currentPreviewWindow;
// A part of the Preview becomes the active view when it takes the keyboard, as in TeXShop.
@interface MyPDFKitView : PDFView
@end
@implementation MyPDFKitView
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)becomeFirstResponder { currentPreviewWindow.activeView = self; return [super becomeFirstResponder]; }
@end
@implementation FakePreviewWindow
- (void)releaseSplitViewPlacement {}
- (void)placeSplitViewForToolbar {}
@end
@interface FakeStatusBar : NSObject
@end
@implementation FakeStatusBar
- (void)placeBelowView:(NSView *)view {}
@end

// The nib's File's Owner, with the instance variables and properties the production methods use.
static NSMutableDictionary *outlets;
@interface TSDocument : NSObject
{
@public
    NSView *leftView, *rightView, *splitView;
    NSWindow *fullSplitWindow;
    NSTextView *textView;
    BOOL useFullSplitWindow;
}
@property (strong) TSFullSplitDivider *fullSplitDivider;
@property (strong) id myPDFKitView;
@property (strong) id myPDFKitView2;
@property (strong) FakePreviewWindow *pdfKitWindow;
@property (strong) FakeStatusBar *sourceStatusBar;
@property NSInteger invalidations;
@end
@interface TSDocument (ActivePartStandIn)
- (void)showActivePart;
@end
@implementation TSDocument (ActivePartStandIn)
// The line along the part with the keyboard is checked in run-active-part-frame.py (#89).
- (void)showActivePart {}
@end
@implementation TSDocument
- (void)setValue:(id)value forUndefinedKey:(NSString *)key { if (value) outlets[key] = value; }
- (void)invalidateRestorableState { self.invalidations++; }
- (void)keepSidesInFullSplitToolbar {}
- (void)annotationBarFollowWindowChange {}
// A PDF kept back for its unsaved annotations is read when the Preview is reached (Issue #92); checked in run-annotation-guard.py.
- (void)readPendingAnnotatedPDF {}
METHODS
@end
@interface TrackingToolbar : NSObject <NSToolbarDelegate>
@property NSSplitView *split;
@end
@implementation TrackingToolbar
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    if ([identifier isEqualToString:@"sides"])
        return [NSTrackingSeparatorToolbarItem trackingSeparatorToolbarItemWithIdentifier:identifier splitView:self.split dividerIndex:0];
    return [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
}
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"a", @"sides", @"b"]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"a", @"sides", @"b"]; }
@end
static void Register(NSString *name, Class base) {
    Class c = objc_allocateClassPair(base, name.UTF8String, 0);
    objc_registerClassPair(c);
}

static NSEvent *MouseEvent(NSWindow *window, NSEventType type, NSPoint point) {
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}
static NSSplitView *Sides(TSDocument *doc) { return (NSSplitView *)doc->leftView.superview; }
static CGFloat Shared(TSDocument *doc) { return NSWidth(Sides(doc).bounds) - Sides(doc).dividerThickness; }
static NSView *SourceSide(TSDocument *doc) { return [doc->splitView isDescendantOf:doc->leftView] ? doc->leftView : doc->rightView; }
static NSView *PreviewSide(TSDocument *doc) { return SourceSide(doc) == doc->leftView ? doc->rightView : doc->leftView; }
static BOOL SourceFolded(TSDocument *doc) { return [Sides(doc) isSubviewCollapsed:SourceSide(doc)]; }
static BOOL PreviewFolded(TSDocument *doc) { return [Sides(doc) isSubviewCollapsed:PreviewSide(doc)]; }
static CGFloat SourceWidth(TSDocument *doc) { return SourceFolded(doc) ? 0 : PreviewFolded(doc) ? Shared(doc) : NSWidth(SourceSide(doc).frame); }
static double Remembered(void) { return [NSUserDefaults.standardUserDefaults doubleForKey:FullSplitSourceFractionKey]; }
static BOOL Near(double a, double b) { return fabs(a - b) < 1.5; }
static NSView *EdgeHandle(TSDocument *doc) {
    for (NSView *view in Sides(doc).superview.subviews)
        if ([NSStringFromClass(view.class) isEqualToString:@"TSFullSplitEdgeHandle"] && !view.isHidden)
            return view;
    return nil;
}
static NSButton *Tab(TSDocument *doc) {
    for (NSView *view in Sides(doc).superview.subviews)
        if ([NSStringFromClass(view.class) isEqualToString:@"TSFullSplitRevealTab"] && !view.isHiddenOrHasHiddenAncestor)
            return (NSButton *)view;
    return nil;
}
static void Settle(void) {
    // The event loop back in its default mode ends a drag.
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.05];
    while (until.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
}
// Drags the divider of the split view to a position, as the user does: through NSSplitView's own
// tracking, or, with the leading side folded away, through the handle over the edge.
// The pointer moves in steps of 20 points, as a hand does, through a place on the way when there is one.
static void Steps(NSWindow *window, NSPoint from, NSPoint to, CGFloat stepLength) {
    NSInteger steps = MAX(1, (NSInteger)ceil(fabs(to.x - from.x) / stepLength));
    for (NSInteger i = 1; i <= steps; i++)
        [NSApp postEvent:MouseEvent(window, NSEventTypeLeftMouseDragged,
                                    NSMakePoint(from.x + (to.x - from.x) * i / steps, to.y)) atStart:NO];
}
// grab: where in the divider the pointer takes it, from its leading edge (the middle when NAN).
static void DragGrabbing(TSDocument *doc, CGFloat grab, CGFloat via, CGFloat position);
static void DragVia(TSDocument *doc, CGFloat via, CGFloat position) { DragGrabbing(doc, NAN, via, position); }
static void DragGrabbing(TSDocument *doc, CGFloat grab, CGFloat via, CGFloat position) {
    NSSplitView *split = Sides(doc);
    NSWindow *window = split.window;
    CGFloat half = isnan(grab) ? split.dividerThickness / 2 : grab, y = NSMidY(split.bounds);
    CGFloat at = [split isSubviewCollapsed:split.subviews[0]] ? 0 : [split isSubviewCollapsed:split.subviews[1]] ? NSWidth(split.bounds) - split.dividerThickness : NSMaxX(split.subviews[0].frame);
    NSPoint from = [split convertPoint:NSMakePoint(at + half, y) toView:nil];
    NSPoint to = [split convertPoint:NSMakePoint(position + half, y) toView:nil];
    if (isnan(via))
        Steps(window, from, to, 20);
    else {
        NSPoint middle = [split convertPoint:NSMakePoint(via + half, y) toView:nil];
        Steps(window, from, middle, 20);
        Steps(window, middle, to, 20);
    }
    [NSApp postEvent:MouseEvent(window, NSEventTypeLeftMouseUp, to) atStart:NO];
    NSView *handle = EdgeHandle(doc);
    // TeXShop sees the press as it passes through -sendEvent:. Here it goes to the view directly.
    ((void (*)(id, SEL, NSPoint, NSWindow *))objc_msgSend)(NSClassFromString(@"TSPreviewSplitDivider"),
                                                         @selector(notePressAt:inWindow:), from, window);
    if (at == 0 && handle != nil)
        [handle mouseDown:MouseEvent(window, NSEventTypeLeftMouseDown, from)];
    else
    {
        // Through the application, as a press of the mouse goes, so that its monitors see it. A window
        // that is never ordered on screen does not get it from there: then the split view gets it itself.
        NSEvent *down = MouseEvent(window, NSEventTypeLeftMouseDown, from);
        [NSApp sendEvent:down];
        if ([NSApp nextEventMatchingMask:NSEventMaskLeftMouseDragged untilDate:nil inMode:NSDefaultRunLoopMode dequeue:NO] != nil) {
            // The monitor found no window for the press; the split view gets it itself, so it is told again.
            ((void (*)(id, SEL, NSPoint, NSWindow *))objc_msgSend)(NSClassFromString(@"TSPreviewSplitDivider"),
                                                                 @selector(notePressAt:inWindow:), from, window);
            [split mouseDown:down];
        }
    }
    [window layoutIfNeeded];
    Settle();
    // Nothing the drag did not take is left for the next one.
    // (macOS 26 may queue an event of its own, NSEventTypeAppKitDefined, which is not one of the drag's.)
    NSEvent *left = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp untilDate:nil
                                         inMode:NSDefaultRunLoopMode dequeue:YES];
    while ([NSApp nextEventMatchingMask:NSEventMaskAny untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES])
        ;
    Check(left == nil, @"(the drag took its events)");
}
static void Drag(TSDocument *doc, CGFloat position) { DragVia(doc, NAN, position); }

static NSData *nibData;
// A document with the single window at a width, the source on one side, put together as doMove does.
static TSDocument *Open(CGFloat width, BOOL sourceOnRight) {
    outlets = [NSMutableDictionary dictionary];
    TSDocument *doc = [TSDocument new];
    NSArray *objects;
    NSNib *nib = [[NSNib alloc] initWithNibData:nibData bundle:nil];
    if (![nib instantiateWithOwner:doc topLevelObjects:&objects]) return nil;
    NSWindow *window = Sides(doc).window;
    doc->fullSplitWindow = window;
    doc->useFullSplitWindow = YES;
    [NSUserDefaults.standardUserDefaults setBool:sourceOnRight forKey:SwitchSidesKey];
    NSView *source = sourceOnRight ? doc->rightView : doc->leftView;
    NSView *preview = sourceOnRight ? doc->leftView : doc->rightView;
    [doc->splitView removeFromSuperview];
    [source addSubview:doc->splitView];
    doc->splitView.frame = source.bounds;
    // The Preview: a view that takes the keyboard.
    NSTextView *pdf = [[NSTextView alloc] initWithFrame:preview.bounds];
    pdf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [preview addSubview:pdf];
    doc.myPDFKitView = pdf;
    FakePreviewWindow *previewWindow = [FakePreviewWindow new];
    previewWindow.pdfKitSplitView = pdf;
    doc.pdfKitWindow = previewWindow;
    doc.sourceStatusBar = [FakeStatusBar new];
    [window setFrame:NSMakeRect(40, 40, width, 700) display:NO];
    [window layoutIfNeeded];
    [doc restoreFullSplitDivider];
    [window makeFirstResponder:doc->textView];
    Check(doc->textView != nil && [doc->textView isDescendantOf:doc->splitView] && window.firstResponder == doc->textView,
          @"(the source has the keyboard)");
    return doc;
}

// The Preview of a document split into two parts, one above the other or side by side, each a
// view of the PDF that takes the keyboard, as splitPdfKitWindow: leaves it.
static NSSplitView *SplitPreview(TSDocument *doc, BOOL sideBySide) {
    NSView *side = [doc.myPDFKitView superview];
    [doc.myPDFKitView removeFromSuperview];
    NSSplitView *parts = [[NSSplitView alloc] initWithFrame:side.bounds];
    parts.vertical = sideBySide;
    parts.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    PDFDocument *pdf = [PDFDocument new];
    for (NSUInteger i = 0; i < 3; i++)
        [pdf insertPage:[PDFPage new] atIndex:i];
    NSMutableArray *views = [NSMutableArray array];
    for (NSUInteger i = 0; i < 2; i++) {
        MyPDFKitView *part = [[MyPDFKitView alloc] initWithFrame:side.bounds];
        part.document = pdf;
        [parts addSubview:part];
        [views addObject:part];
    }
    [side addSubview:parts];
    [parts adjustSubviews];
    doc.myPDFKitView = views[0];
    doc.myPDFKitView2 = views[1];
    doc.pdfKitWindow.pdfKitSplitView = parts;
    doc.pdfKitWindow.windowIsSplit = YES;
    doc.pdfKitWindow.activeView = views[0];
    currentPreviewWindow = doc.pdfKitWindow;
    [parts.window layoutIfNeeded];
    Settle();
    return parts;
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
    for (NSString *name in @[@"TSConsoleWindow", @"TSFullSplitWindow", @"TSHTMLWindow", @"TSLogWindow",
                             @"TSPreviewWindow", @"TSTextEditorWindow"]) Register(name, NSWindow.class);
    Register(@"MyPDFView", NSView.class);
    Register(@"ScrapPDFKitView", PDFView.class);
    Register(@"TSTextView", NSTextView.class); Register(@"ScrapTextView", NSTextView.class);
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    nibData = [NSData dataWithContentsOfFile:@(argv[1])];

    // The narrowest a side can be dragged.
    TSDocument *doc = Open(1400, NO);
    Drag(doc, 400);
    double remembered = Remembered();
    Check(Near(SourceWidth(doc), 400) && remembered > 0, @"the divider was dragged and the source's share remembered");
    Drag(doc, 100);
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 150), @"a source dragged to 100 points stops at its minimum width of 150");
    Drag(doc, 400);
    Drag(doc, Shared(doc) - 100);
    Check(!PreviewFolded(doc) && Near(SourceWidth(doc), Shared(doc) - 150), @"a Preview dragged to 100 points stops at 150");
    Drag(doc, 400);
    remembered = Remembered();
    Check(EdgeHandle(doc) == nil, @"no handle over the edge while both sides are open");

    // Close to the edge, the source folds away; nothing is remembered, and the keyboard goes to the Preview.
    NSInteger noted = doc.invalidations;
    Drag(doc, 40);
    Check(SourceFolded(doc) && !PreviewFolded(doc), @"a source dragged close to the edge folds away");
    Check(Remembered() == remembered, @"folding the source away does not change the remembered share");
    Check(doc->fullSplitWindow.firstResponder == doc.myPDFKitView, @"the keyboard goes from the folded source to the Preview");
    Check(doc.invalidations > noted, @"folding a side is saved with the window's state");
    Check([doc.fullSplitDivider isFolded:YES] && ![doc.fullSplitDivider isFolded:NO], @"the divider says the source is folded");
    // The divider stays at the edge, with a handle over it that takes the drag.
    NSView *handle = EdgeHandle(doc);
    Check(handle != nil && NSMinX(handle.frame) == NSMinX(Sides(doc).frame) && NSWidth(handle.frame) == MAX(Sides(doc).dividerThickness, 5) &&
          NSHeight(handle.frame) == NSHeight(Sides(doc).frame), @"a handle lies over the divider at the edge");
    // Resizing the window keeps it folded.
    [doc->fullSplitWindow setFrame:NSMakeRect(40, 40, 1300, 700) display:NO];
    [doc->fullSplitWindow layoutIfNeeded];
    Check(SourceFolded(doc) && Remembered() == remembered, @"a narrower window keeps the source folded");
    [doc->fullSplitWindow setFrame:NSMakeRect(40, 40, 1400, 700) display:NO];
    [doc->fullSplitWindow layoutIfNeeded];
    // Finder's measure: short of half the minimum width the side stays at its minimum width, beyond it folds.
    Drag(doc, 400);
    Drag(doc, 76);
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 150), @"a source let go 76 points from the edge stays at 150");
    Drag(doc, 400);
    remembered = Remembered();
    Drag(doc, 74);
    Check(SourceFolded(doc) && Remembered() == remembered, @"a source let go 74 points from the edge folds away");
    Drag(doc, 400);
    Drag(doc, Shared(doc) - 76);
    Check(!PreviewFolded(doc) && Near(SourceWidth(doc), Shared(doc) - 150), @"a Preview let go 76 points from the edge stays at 150");
    Drag(doc, 400);
    Drag(doc, Shared(doc) - 74);
    Check(PreviewFolded(doc), @"a Preview let go 74 points from the edge folds away");
    // Wherever the divider is taken (its leading or trailing edge), also from a minimum width or folded
    // at the trailing edge, where the divider does not follow the pointer.
    CGFloat thick = Sides(doc).dividerThickness;
    for (NSNumber *g in @[@0, @(thick - 0.5)]) {
        CGFloat grab = g.doubleValue;
        Drag(doc, 150);
        DragGrabbing(doc, grab, NAN, 76);
        Check(!SourceFolded(doc) && Near(SourceWidth(doc), 150), [NSString stringWithFormat:@"taken %.1f into the divider at the minimum width, let go at 76: stays at 150", grab]);
        DragGrabbing(doc, grab, NAN, 74);
        Check(SourceFolded(doc), [NSString stringWithFormat:@"taken %.1f into the divider at the minimum width, let go at 74: folds", grab]);
        Drag(doc, 400);
        Drag(doc, Shared(doc) - 30);
        DragGrabbing(doc, grab, NAN, Shared(doc) - 74);
        Check(PreviewFolded(doc), [NSString stringWithFormat:@"taken %.1f into the divider folded at the trailing edge, let go 74 from it: stays folded", grab]);
        DragGrabbing(doc, grab, NAN, Shared(doc) - 76);
        Check(!PreviewFolded(doc) && Near(SourceWidth(doc), Shared(doc) - 150),
              [NSString stringWithFormat:@"taken %.1f into the divider folded at the trailing edge, let go 76 from it: opens at 150", grab]);
        Drag(doc, 400);
    }
    // In one drag the side folds once and opens again when dragged back.
    NSInteger notes = doc.invalidations;
    DragVia(doc, 30, 70);
    Check(SourceFolded(doc) && doc.invalidations == notes + 1, @"a source dragged to the edge and back short of half its minimum folds once, without flickering");
    Drag(doc, 400);
    remembered = Remembered();
    DragVia(doc, 20, 300);
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 300), @"a source dragged to the edge and back out in one drag opens again");
    Check(fabs(Remembered() - 300 / Shared(doc)) < 0.003, @"where it is let go is remembered");
    Drag(doc, 400);
    Drag(doc, 20);
    // Dragged out not far enough, it stays folded.
    Drag(doc, 30);
    Check(SourceFolded(doc) && Remembered() == remembered, @"a source dragged out a little stays folded");
    // Dragged out and back to the edge in one go, it stays folded and nothing is remembered.
    DragVia(doc, 600, 20);
    Check(SourceFolded(doc) && Remembered() == remembered, @"a source dragged out and back to the edge stays folded, not remembered");
    // Dragged out short of the minimum width, it opens at the minimum width.
    Drag(doc, 100);
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 150), @"a source dragged out of the edge to 100 points opens at 150");
    Drag(doc, 20);
    // Dragged out of the edge, it opens where it is dropped, and that is remembered.
    Drag(doc, 500);
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 500), @"dragging the divider out of the edge opens the source");
    Check(fabs(Remembered() - 500 / Shared(doc)) < 0.003, @"the width the source is dragged out to is remembered");
    Check(EdgeHandle(doc) == nil, @"the handle goes with the folding");

    // Command-1 on a folded source opens it as wide as it was before the drag that folded it, and gives
    // it the keyboard; what the drag passed on its way to the edge is not remembered.
    Drag(doc, 400);
    remembered = Remembered();
    DragVia(doc, 700, 20);
    Check(Remembered() == remembered, @"a source dragged wider and then to the edge: nothing is remembered");
    Check(SourceFolded(doc) && doc->fullSplitWindow.firstResponder == doc.myPDFKitView, @"(the source is folded again)");
    [doc doAssociatedWindow];
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 400), @"Switch Between Source and Preview opens the folded source as wide as before");
    Check(doc->fullSplitWindow.firstResponder == doc->textView, @"Switch Between Source and Preview gives the opened source the keyboard");
    Check(Remembered() == remembered, @"opening the source is not a drag");
    // With the Preview folded, Command-1 from the source opens the Preview.
    Drag(doc, Shared(doc) - 30);
    Check(PreviewFolded(doc) && Remembered() == remembered, @"a Preview dragged close to the edge folds away, not remembered");
    Check(doc->fullSplitWindow.firstResponder == doc->textView, @"the source keeps the keyboard when the Preview folds");
    Check(EdgeHandle(doc) == nil, @"NSSplitView itself tracks a divider at the trailing edge");
    [doc doAssociatedWindow];
    Check(!PreviewFolded(doc) && Near(SourceWidth(doc), 400), @"Switch Between Source and Preview opens the folded Preview as wide as before");
    Check(doc->fullSplitWindow.firstResponder == doc.myPDFKitView, @"Switch Between Source and Preview gives the opened Preview the keyboard");
    // With a side folded, Command-1 opens it wherever the keyboard is, as in a search field of the toolbar.
    Drag(doc, Shared(doc) - 30);
    [doc->fullSplitWindow makeFirstResponder:nil];
    [doc doAssociatedWindow];
    Check(!PreviewFolded(doc) && doc->fullSplitWindow.firstResponder == doc.myPDFKitView, @"Switch Between Source and Preview opens a folded Preview from outside both sides");
    Drag(doc, 20);
    [doc->fullSplitWindow makeFirstResponder:nil];
    [doc doAssociatedWindow];
    Check(!SourceFolded(doc) && doc->fullSplitWindow.firstResponder == doc->textView, @"Switch Between Source and Preview opens a folded source from outside both sides");
    // The keyboard does not go into a folded side: the window gives it to the open side.
    Drag(doc, 20);
    Check([doc fullSplitResponderFor:doc->textView] == doc.myPDFKitView, @"the keyboard meant for a folded source goes to the Preview");
    Check([doc fullSplitResponderFor:doc.myPDFKitView] == doc.myPDFKitView, @"the keyboard goes to the open Preview");
    NSTextField *outside = [NSTextField new];
    Check([doc fullSplitResponderFor:outside] == outside, @"a field outside the sides keeps the keyboard");
    [doc revealFullSplitSideOfView:doc->textView];
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 400), @"opening the side of a view in the source opens the source");
    Check([doc fullSplitResponderFor:doc->textView] == doc->textView, @"an open source takes the keyboard");
    Drag(doc, Shared(doc) - 30);
    Check([doc fullSplitResponderFor:doc.myPDFKitView] == doc->textView, @"the keyboard meant for a folded Preview goes to the source");
    [doc revealFullSplitSideOfView:doc.myPDFKitView];
    Check(!PreviewFolded(doc), @"opening the side of a view in the Preview opens the Preview");
    doc->useFullSplitWindow = NO;
    Drag(doc, 20);
    Check([doc fullSplitResponderFor:doc->textView] == doc->textView, @"(outside the single window the keyboard goes where it is sent)");
    doc->useFullSplitWindow = YES;
    [doc revealFullSplitSide:YES];
    Drag(doc, 400);
    // Command-1 between open sides only moves the keyboard.
    [doc doAssociatedWindow];
    Check(doc->fullSplitWindow.firstResponder == doc->textView && Near(SourceWidth(doc), 400), @"Switch Between Source and Preview between open sides");
    // A folded Preview opens again by dragging its divider back from the trailing edge.
    Drag(doc, Shared(doc) - 30);
    Drag(doc, 700);
    Check(!PreviewFolded(doc) && Near(SourceWidth(doc), 700), @"dragging the divider back from the trailing edge opens the Preview");

    // TeXShop opening a side itself: only a folded side, as wide as it was.
    Drag(doc, 450);
    Drag(doc, 10);
    [doc revealFullSplitSide:NO];
    Check(SourceFolded(doc), @"showing the Preview leaves a folded source alone");
    [doc revealFullSplitSide:YES];
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 450), @"showing the source opens it as wide as before");
    [doc revealFullSplitSide:YES];
    Check(Near(SourceWidth(doc), 450), @"showing an open source changes nothing");
    doc->useFullSplitWindow = NO;
    Drag(doc, 10);
    [doc revealFullSplitSide:YES];
    Check(SourceFolded(doc), @"(outside the single window nothing is opened)");
    doc->useFullSplitWindow = YES;
    [doc revealFullSplitSide:YES];

    // Changing sides: a folded side stays folded on its new side, and the handle follows the edge.
    Drag(doc, 10);
    [defaults setBool:YES forKey:SwitchSidesKey];
    [doc followSourceSideInFullSplitWindow];
    Check(SourceSide(doc) == doc->rightView && SourceFolded(doc) && !PreviewFolded(doc), @"a folded source stays folded on the right");
    Check(EdgeHandle(doc) == nil && doc->fullSplitWindow.firstResponder == doc.myPDFKitView, @"no handle at the leading edge, the Preview keeps the keyboard");
    [doc revealFullSplitSide:YES];
    Check(!SourceFolded(doc) && Near(SourceWidth(doc), 450), @"the source on the right opens as wide as before");
    [doc doAssociatedWindow];
    Drag(doc, 20);
    Check(PreviewFolded(doc) && EdgeHandle(doc) != nil, @"a Preview on the left folds away, with the handle at the edge");
    [defaults setBool:NO forKey:SwitchSidesKey];
    [doc followSourceSideInFullSplitWindow];
    Check(SourceSide(doc) == doc->leftView && PreviewFolded(doc) && !SourceFolded(doc) && EdgeHandle(doc) == nil,
          @"a folded Preview stays folded on the right");

    // Folding by the program, as when the window is restored: the width before is kept.
    TSDocument *restored = Open(1400, NO);
    [restored.fullSplitDivider fold:YES];
    Check(SourceFolded(restored) && restored->fullSplitWindow.firstResponder == restored.myPDFKitView, @"a source folded by the program gives up the keyboard");
    restored.fullSplitDivider.openSourceFraction = 0.3;
    [restored revealFullSplitSide:YES];
    Check(Near(SourceWidth(restored), round(0.3 * Shared(restored))), @"a restored folded source opens at its saved width");

    // A new window opens with both sides, at the remembered share.
    remembered = Remembered();
    TSDocument *other = Open(1000, NO);
    Check(!SourceFolded(other) && !PreviewFolded(other) && fabs(SourceWidth(other) / Shared(other) - remembered) < 0.003,
          @"a new window opens with both sides at the remembered share");
    // Putting the window together again opens a folded side, at the remembered share.
    Drag(other, 10);
    [other restoreFullSplitDivider];
    Check(!SourceFolded(other) && fabs(SourceWidth(other) / Shared(other) - remembered) < 0.003, @"a window put together again opens its folded side");
    // Nothing remembered: the side folded before opens as wide as it was.
    Drag(other, 300);
    Drag(other, 10);
    [defaults removeObjectForKey:FullSplitSourceFractionKey];
    [other restoreFullSplitDivider];
    Check(!SourceFolded(other) && Near(SourceWidth(other), 300), @"with nothing remembered, a window put together again opens its folded side");

    // A wide window: a source at its minimum width, narrower than a tenth, opens again at that width,
    // also when restored.
    TSDocument *wide = Open(2400, NO);
    Drag(wide, 150);
    Drag(wide, 20);
    [wide revealFullSplitSide:YES];
    Check(Near(SourceWidth(wide), 150), @"a source folded at its minimum width in a wide window opens at that width");

    // The toolbar item that follows the divider (macOS 26 and later) can be made while the divider is the
    // split view's delegate, as when the sides change places or the item is put back.
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"fold-test"];
    TrackingToolbar *owner = [TrackingToolbar new];
    owner.split = Sides(wide);
    toolbar.delegate = owner;
    BOOL made = YES;
    @try {
        wide->fullSplitWindow.toolbar = toolbar;
        while (toolbar.items.count > 0)
            [toolbar removeItemAtIndex:toolbar.items.count - 1];
        for (NSString *identifier in @[@"b", @"sides", @"a"])
            [toolbar insertItemWithItemIdentifier:identifier atIndex:toolbar.items.count];
        Drag(wide, 20);
        Drag(wide, 600);
        [wide->fullSplitWindow layoutIfNeeded];
    } @catch (NSException *exception) {
        made = NO;
        printf("(%s)\n", exception.reason.UTF8String);
    }
    Check(made && [toolbar.items[1] isKindOfClass:NSTrackingSeparatorToolbarItem.class],
          @"the toolbar item that follows the divider is made and put back with the divider as delegate");
    wide->fullSplitWindow.toolbar = nil;

    // With a thin divider the handle at the edge is still easy to hit.
    TSDocument *thin = Open(1000, NO);
    Sides(thin).dividerStyle = NSSplitViewDividerStyleThin;
    [Sides(thin) adjustSubviews];
    Drag(thin, 400);
    Drag(thin, 20);
    Check(Sides(thin).dividerThickness < 5 && EdgeHandle(thin) != nil && NSWidth(EdgeHandle(thin).frame) == 5,
          @"over a thin divider the handle at the edge is 5 points wide");
    Drag(thin, 400);
    Check(!SourceFolded(thin) && Near(SourceWidth(thin), 400), @"a thin divider is dragged out of the edge too");

    // The minimum widths never hold the window back.
    TSDocument *small = Open(1000, NO);
    [small->fullSplitWindow setFrame:NSMakeRect(40, 40, 250, 700) display:NO];
    [small->fullSplitWindow layoutIfNeeded];
    Check(NSWidth(small->fullSplitWindow.frame) == 250, @"the window can still be made 250 points wide");
    // The minimum widths are stronger than a drag of the divider and weaker than the size of the window.
    NSInteger minimums = 0;
    for (NSView *side in Sides(small).subviews)
        for (NSLayoutConstraint *c in side.constraints)
            if ([c.identifier isEqualToString:@"TSFullSplitMinimumWidth"] && c.active) {
                minimums++;
                Check(c.priority > NSLayoutPriorityDragThatCannotResizeWindow && c.priority < NSLayoutPriorityWindowSizeStayPut,
                      @"a minimum width lies between a drag of the divider and the size of the window");
            }
    Check(minimums == 2, @"each side has its minimum width");
    // The split view has no delegate, and the toolbar item that follows the divider is made.
    Check(Sides(small).delegate == nil, @"the split view has no delegate");

    // A very narrow window: the minimum width gives way to a third of it.
    TSDocument *narrow = Open(1000, NO);
    [narrow->fullSplitWindow setFrame:NSMakeRect(40, 40, 330, 700) display:NO];
    [narrow->fullSplitWindow layoutIfNeeded];
    Drag(narrow, 60);
    Check(!SourceFolded(narrow) && SourceWidth(narrow) >= floor(Shared(narrow) / 3) - 1 && SourceWidth(narrow) < 150,
          @"in a very narrow window a side can be as narrow as a third of it");

    // The tab at the edge of a side folded away: only while a side is folded, at that side's edge, in
    // the middle of the divider's height; a click opens the side as wide as it was and gives it the
    // keyboard, a drag pulls it out. To VoiceOver it is a button named after what it shows.
    TSDocument *tabbed = Open(1000, NO);
    Check(Tab(tabbed) == nil, @"no tab while both sides are open");
    Drag(tabbed, 300);
    Drag(tabbed, 10);
    NSButton *tab = Tab(tabbed);
    Check(SourceFolded(tabbed) && tab != nil && tab.superview == Sides(tabbed).superview, @"a folded source has a tab");
    if (tab != nil) {
        [tabbed->fullSplitWindow layoutIfNeeded];
        Check(Near(NSMinX(tab.frame), NSMinX(Sides(tabbed).frame)) && [[tab valueForKey:@"leading"] boolValue],
              @"the tab of a source on the left is at the left edge");
        Check(NSWidth(tab.frame) == 22 && NSHeight(tab.frame) == 80, @"the tab is 22 points wide, 64 high with its spread ends");
        Check(Near(NSMidY(tab.frame), NSMidY(Sides(tabbed).frame)), @"the tab is in the middle of the divider's height");
        Check([tab.toolTip isEqualToString:@"Show Source"] && [tab.accessibilityRole isEqualToString:NSAccessibilityButtonRole]
              && [tab.accessibilityLabel isEqualToString:@"Show Source"],
              [NSString stringWithFormat:@"the tab is a button, Show Source (%@, %@, %@)", tab.toolTip, tab.accessibilityRole, tab.accessibilityLabel]);
        Check([tab hitTest:[tab.superview convertPoint:NSMakePoint(NSWidth(tab.bounds) - 1, 1) fromView:tab]] == nil
              && [tab hitTest:[tab.superview convertPoint:NSMakePoint(NSWidth(tab.bounds) / 2, NSMidY(tab.bounds)) fromView:tab]] == tab,
              @"only the outline of the tab takes the mouse");
        // A click: as Command-1.
        NSPoint middle = [tab convertPoint:NSMakePoint(NSWidth(tab.bounds) / 2, NSMidY(tab.bounds)) toView:nil];
        [NSApp postEvent:MouseEvent(tabbed->fullSplitWindow, NSEventTypeLeftMouseUp, middle) atStart:NO];
        [tab mouseDown:MouseEvent(tabbed->fullSplitWindow, NSEventTypeLeftMouseDown, middle)];
        [tabbed->fullSplitWindow layoutIfNeeded];
        Check(!SourceFolded(tabbed) && Near(SourceWidth(tabbed), 300) && tabbed->fullSplitWindow.firstResponder == tabbed->textView,
              @"a click on the tab opens the source as wide as it was, with the keyboard");
        Check(Tab(tabbed) == nil, @"the tab goes when the side opens");
    }
    // The Preview folded on the right: the tab at the right edge, dragged out.
    Drag(tabbed, Shared(tabbed) - 10);
    tab = Tab(tabbed);
    Check(PreviewFolded(tabbed) && tab != nil && ![[tab valueForKey:@"leading"] boolValue] && [tab.toolTip isEqualToString:@"Show Preview"],
          @"a folded Preview on the right has a tab at the right edge, Show Preview");
    if (tab != nil) {
        [tabbed->fullSplitWindow layoutIfNeeded];
        Check(Near(NSMaxX(tab.frame), NSMaxX(Sides(tabbed).frame)), @"the tab of the Preview is at the right edge");
        NSWindow *w = tabbed->fullSplitWindow;
        NSPoint from = [tab convertPoint:NSMakePoint(NSWidth(tab.bounds) / 2, NSMidY(tab.bounds)) toView:nil];
        // Pulled less than half the minimum width: still folded, and a click then opens it as wide as before.
        Steps(w, from, NSMakePoint(from.x - 50, from.y), 10);
        [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseUp, NSMakePoint(from.x - 50, from.y)) atStart:NO];
        [tab mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, from)];
        Check(PreviewFolded(tabbed), @"a drag from the tab short of half the minimum width leaves the Preview folded");
        // Pulled out and pushed back in the same drag: still folded, and a click opens it as wide as before.
        tab = Tab(tabbed);
        NSPoint out = NSMakePoint(from.x - 500, from.y);
        Steps(w, from, out, 20);
        Steps(w, out, from, 20);
        [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseUp, from) atStart:NO];
        [tab mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, from)];
        Check(PreviewFolded(tabbed), @"pulled out and pushed back, the Preview stays folded");
        tab = Tab(tabbed);
        [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseUp, from) atStart:NO];
        [tab mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, from)];
        [w layoutIfNeeded];
        Check(!PreviewFolded(tabbed) && Near(SourceWidth(tabbed), 300), [NSString stringWithFormat:@"then a click opens it as wide as before (%.1f)", SourceWidth(tabbed)]);
        [tabbed.fullSplitDivider fold:NO];
        tab = Tab(tabbed);
        NSPoint at = [Sides(tabbed) convertPoint:NSMakePoint(Shared(tabbed) - 400, NSMidY(Sides(tabbed).bounds)) toView:nil];
        Steps(w, from, at, 20);
        [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseUp, at) atStart:NO];
        [tab mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, from)];
        [w layoutIfNeeded];
        Settle();
        Check(!PreviewFolded(tabbed) && fabs(Shared(tabbed) - SourceWidth(tabbed) - 400) < 8,
              [NSString stringWithFormat:@"a drag from the tab pulls the Preview out to the pointer (%.1f)", Shared(tabbed) - SourceWidth(tabbed)]);
        Check(Tab(tabbed) == nil, @"no tab once the Preview is out");
        // Pulled out from the tab and on to the opposite edge in the same drag: the other side folds
        // away there, as in a drag of the divider itself, and opens again when dragged back.
        double before = Remembered();
        [tabbed.fullSplitDivider fold:NO];
        tab = Tab(tabbed);
        NSPoint far = [Sides(tabbed) convertPoint:NSMakePoint(20, NSMidY(Sides(tabbed).bounds)) toView:nil];
        Steps(w, from, far, 20);
        [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseUp, far) atStart:NO];
        [tab mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, from)];
        [w layoutIfNeeded];
        Settle();
        Check(SourceFolded(tabbed) && !PreviewFolded(tabbed) && w.firstResponder == tabbed.myPDFKitView,
              @"a Preview pulled from its tab on to the opposite edge folds the source away there");
        Check(Remembered() == before, @"nothing is remembered when the drag from the tab ends with the other side folded");
        Check(Tab(tabbed) != nil && [[Tab(tabbed) valueForKey:@"leading"] boolValue], @"the folded source then has its tab at the left edge");
        [tabbed.fullSplitDivider fold:NO];
        tab = Tab(tabbed);
        NSPoint back = [Sides(tabbed) convertPoint:NSMakePoint(400, NSMidY(Sides(tabbed).bounds)) toView:nil];
        Steps(w, from, far, 20);
        Steps(w, far, back, 20);
        [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseUp, back) atStart:NO];
        [tab mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, from)];
        [w layoutIfNeeded];
        Settle();
        Check(!SourceFolded(tabbed) && !PreviewFolded(tabbed) && fabs(SourceWidth(tabbed) - 400) < 8,
              [NSString stringWithFormat:@"dragged on to the opposite edge and back, both sides are open (%.1f)", SourceWidth(tabbed)]);
    }
    // The source on the right: its tab is at the right edge.
    TSDocument *swapped = Open(1000, YES);
    [swapped.fullSplitDivider fold:YES];
    tab = Tab(swapped);
    [swapped->fullSplitWindow layoutIfNeeded];
    Check(tab != nil && ![[tab valueForKey:@"leading"] boolValue] && Near(NSMaxX(tab.frame), NSMaxX(Sides(swapped).frame)),
          @"a folded source on the right has its tab at the right edge");

    // A split Preview: Command-1 gives the keyboard back to the part used last, as in a split
    // source, one above the other and side by side (#88).
    for (NSNumber *sideBySide in @[@NO, @YES]) {
        NSString *how = sideBySide.boolValue ? @"side by side" : @"one above the other";
        TSDocument *split = Open(1400, NO);
        NSSplitView *parts = SplitPreview(split, sideBySide.boolValue);
        NSWindow *w = split->fullSplitWindow;
        MyPDFKitView *first = split.myPDFKitView, *second = split.myPDFKitView2;
        Check(TSPreviewPaneCapture(first).valid && TSPreviewPaneCapture(second).valid, @"(both parts show the PDF)");
        Check([w makeFirstResponder:second] && split.pdfKitWindow.activeView == second, @"(the second part takes the keyboard)");
        [split doAssociatedWindow];
        Check(w.firstResponder == split->textView, [NSString stringWithFormat:@"Switch Between Source and Preview from the second part goes to the source (%@)", how]);
        [split doAssociatedWindow];
        Check(w.firstResponder == second, [NSString stringWithFormat:@"Switch Between Source and Preview twice gives the keyboard back to the second part (%@)", how]);
        [w makeFirstResponder:first];
        [split doAssociatedWindow];
        [split doAssociatedWindow];
        Check(w.firstResponder == first, [NSString stringWithFormat:@"Switch Between Source and Preview twice gives the keyboard back to the first part (%@)", how]);
        // A folded Preview opens with the part used last.
        [w makeFirstResponder:second];
        [w makeFirstResponder:split->textView];
        [split.fullSplitDivider fold:NO];
        [split doAssociatedWindow];
        Check(!PreviewFolded(split) && w.firstResponder == second, [NSString stringWithFormat:@"a folded Preview opens with the part used last (%@)", how]);
        // A source folding away gives the keyboard to the part used last, and none goes into it.
        [w makeFirstResponder:split->textView];
        [split.fullSplitDivider fold:YES];
        Check(SourceFolded(split) && w.firstResponder == second, [NSString stringWithFormat:@"a source folding away gives the keyboard to the part used last (%@)", how]);
        Check([split fullSplitResponderFor:split->textView] == second, [NSString stringWithFormat:@"the keyboard meant for a folded source goes to the part used last (%@)", how]);
        [split revealFullSplitSide:YES];
        // The part used last dragged out of sight: the part in sight takes the keyboard.
        [w makeFirstResponder:second];
        [w makeFirstResponder:split->textView];
        [parts setPosition:(sideBySide.boolValue ? NSWidth(parts.bounds) : NSHeight(parts.bounds)) ofDividerAtIndex:0];
        [w layoutIfNeeded];
        Check(!TSPreviewPaneCapture(second).valid && TSPreviewPaneCapture(first).valid, @"(the second part is out of sight)");
        [split doAssociatedWindow];
        Check(w.firstResponder == first, [NSString stringWithFormat:@"with the part used last out of sight, the part in sight takes the keyboard (%@)", how]);
        // Both parts in sight again: the second, used last, takes it.
        [parts setPosition:(sideBySide.boolValue ? NSWidth(parts.bounds) : NSHeight(parts.bounds)) / 2 ofDividerAtIndex:0];
        [w layoutIfNeeded];
        [w makeFirstResponder:second];
        [w makeFirstResponder:split->textView];
        // The first part out of sight while the second was used last changes nothing.
        [parts setPosition:0 ofDividerAtIndex:0];
        [w layoutIfNeeded];
        [split doAssociatedWindow];
        Check(w.firstResponder == second, [NSString stringWithFormat:@"the part used last keeps the keyboard when the other one is out of sight (%@)", how]);
        // Neither part showing anything, as before the first typesetting: the part used last takes it.
        PDFDocument *pdf = first.document;
        first.document = nil;
        second.document = nil;
        [w makeFirstResponder:split->textView];
        [split doAssociatedWindow];
        Check(w.firstResponder == second, [NSString stringWithFormat:@"with nothing in either part, the part used last takes the keyboard (%@)", how]);
        first.document = pdf;
        second.document = pdf;
        // Not split any more: the Preview's view takes it, whatever part was used last.
        [w makeFirstResponder:split->textView];
        split.pdfKitWindow.windowIsSplit = NO;
        split.pdfKitWindow.activeView = second;
        [split doAssociatedWindow];
        Check(w.firstResponder == first, [NSString stringWithFormat:@"an unsplit Preview takes the keyboard in its view (%@)", how]);
    }

    if (failures) return 1;
    printf("PASS: the sides of the single window fold away and open again\n");
} return 0; }
'''
program = program.replace('METHODS', '\n'.join(extracted.values()))
if not args.mutation:
    verify_embedded(program, fragments)

nib = root / 'Resources/Interfaces/Base.lproj/TSDocument.nib/keyedobjects.nib'
with tempfile.TemporaryDirectory(prefix='texshop-full-split-fold-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program, encoding='latin1')
    for name in ('TSFullSplitDivider.m', 'TSPreviewSplitDivider.m'):
        (tmp / name).write_text(text[name], encoding='latin1')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz', *include_args(root),
                    '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'TSFullSplitDivider.m'),
                    str(tmp / 'TSPreviewSplitDivider.m'), str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'),
                    str(source_file(root, 'globals.m')), '-o', str(tmp / 'probe')], check=True)
    home = tmp / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(tmp / 'probe'), str(nib)], capture_output=True, text=True, timeout=300,
                            env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp) + '/'})
    print(result.stdout, end='')
    if args.mutation and require_failed_check(args.mutation, result) or not args.mutation and result.returncode:
        failures.append('probe')

if args.mutation:
    if not failures:
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}')
elif failures:
    sys.exit('FAIL')
