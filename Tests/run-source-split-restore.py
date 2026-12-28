#!/usr/bin/env python3
"""The split of the source on the next launch (#71).

Up to 6.00 RC6 a source split with Split Window came back as one part the next time TeXShop started,
in a window of its own and in the single window. Now the state of a source keeps whether it is split,
side by side or one part above the other, after Swap Views which part comes first, where the divider is,
the text at the top of each part, how far it is scrolled sideways, its selection, and which part had the
keyboard; in the single window also whether the keyboard was on the side of the Preview. A source that is
not split keeps the place and the selection of its one part.

TeXShop puts the colors on all sources a moment after a source opens; that lays the text out again, and
AppKit then scrolls a part to its selection. The places are put back once more after that.

The single window keeps its state with its document, as the Preview window does: what renews the state of
the window renews the document's as well.

The production methods of TSDocument run unchanged in a stand-in document, on two scrolling text views
over one text in a window that is never ordered on screen, with the production TSPreviewSplitDivider,
TSSourceOtherView.h and TSDocumentWindowGlass. macOS's own part, which keeps the state and calls
restoreStateWithCoder:, was checked with the real application on macOS 27.
--mutation NAME leaves out one part (see MUTATIONS); the harness must then fail.
"""
import argparse, os, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

METHODS = [
    '- (void) splitSourceSideBySide: (BOOL)vertical',
    '- (void) sourceStateChanged: (NSNotification *)notification',
    '- (void) encodeSourcePart: (NSTextView *)part withCoder: (NSCoder *)coder prefix: (NSString *)prefix',
    '- (void) encodeSourceStateWithCoder: (NSCoder *)coder',
    '- (NSDictionary *) decodeSourcePartWithCoder: (NSCoder *)coder prefix: (NSString *)prefix',
    '- (void) restoreSourcePart: (NSTextView *)part place: (NSDictionary *)place',
    '- (void) restoreSourceStateWithCoder: (NSCoder *)coder',
    '- (void) finishRestoringSourceSplit: (BOOL)split share: (double)share first: (NSDictionary *)first second: (NSDictionary *)second',
    '- (void) callNotification: (NSNotification *) notification',
    '- (void) setTextView: (id)aView',
    '\n- (void)textViewDidChangeSelection:(NSNotification *)inNotification',
]
FORWARD = '- (void)invalidateRestorableState'
MUTATIONS = {
    'split-not-kept': ('encodeSourceStateWithCoder:', '[coder encodeBool: split forKey: @"TSSourceSplit"];', '[coder encodeBool: NO forKey: @"TSSourceSplit"];'),
    'orientation-lost': ('restoreSourceStateWithCoder:', '[self splitSourceSideBySide: [coder decodeBoolForKey: @"TSSourceSplitSideBySide"]];', '[self splitSourceSideBySide: NO];'),
    'swap-lost': ('restoreSourceStateWithCoder:', '        [splitView setSubviews: @[scrollView2, scrollView]];\n', '        ;\n'),
    'swapped-parts-not-sized': ('restoreSourceStateWithCoder:', '        [splitView setSubviews: @[scrollView2, scrollView]];\n        [splitView adjustSubviews];\n', '        [splitView setSubviews: @[scrollView2, scrollView]];\n'),
    'divider-lost': ('finishRestoringSourceSplit:', '            TSDocumentWindowSplitInShares(splitView, share, 1 - share);\n', '            ;\n'),
    'band-counted': ('encodeSourceStateWithCoder:', 'NSHeight(parts[0].frame) - TSDocumentWindowHiddenTop(splitView)', 'NSHeight(parts[0].frame)'),
    'second-place-lost': ('finishRestoringSourceSplit:', '    if (split && windowIsSplit)\n        [self restoreSourcePart: textView2 place: second];\n    if (window != nil) {', '    if (window != nil) {'),
    'first-place-lost': ('finishRestoringSourceSplit:', '    [self restoreSourcePart: textView1 place: first];\n    if (split && windowIsSplit)\n        [self restoreSourcePart: textView2 place: second];\n    if (window != nil) {', '    if (split && windowIsSplit)\n        [self restoreSourcePart: textView2 place: second];\n    if (window != nil) {'),
    'top-offset-lost': ('restoreSourcePart:', 'offset: isfinite(offset) ? offset : 0];', 'offset: 0];'),
    'left-lost': ('restoreSourcePart:', '        TSSourcePartScrollToSeenLeft(scroll, MAX(0, left.doubleValue));\n', '        ;\n'),
    'left-end-skipped': ('restoreSourcePart:', 'if (left != nil && isfinite(left.doubleValue))', 'if (left != nil && isfinite(left.doubleValue) && left.doubleValue > 0)'),
    'colors-taken-after-posting': ('callNotification:', '''    void (^places)(void) = self.sourcePlacesAfterColors;
    self.sourcePlacesAfterColors = nil;
    self.sourceColorsPutOn = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName: SourceColorChangedNotification object: self userInfo: nil];
''', '''    [[NSNotificationCenter defaultCenter] postNotificationName: SourceColorChangedNotification object: self userInfo: nil];
    void (^places)(void) = self.sourcePlacesAfterColors;
    self.sourcePlacesAfterColors = nil;
    self.sourceColorsPutOn = YES;
'''),
    'colors-kept-when-colored': ('finishRestoringSourceSplit:', '    if (! self.sourceColorsPutOn) {', '    if (YES) {'),
    'colors-over-typing': ('finishRestoringSourceSplit:', 'if (document == nil || ! [document->textView1.string isEqualToString: restoredText]', 'if (document == nil'),
    'colors-length-only': ('finishRestoringSourceSplit:', '! [document->textView1.string isEqualToString: restoredText]', 'document->textView1.string.length != restoredText.length'),
    'colors-after-new-selection': ('textViewDidChangeSelection:', '\t\tself.sourcePlacesAfterColors = nil;\n', ''),
    'source-part-under-preview-lost': ('finishRestoringSourceSplit:', '        [self setTextView: secondPart ? textView2 : textView1];\n', '        ;\n'),
    'skip-text-window-restored': ('restoreSourceStateWithCoder:', 'if (skipTextWindow || textView1 == nil', 'if (textView1 == nil'),
    'selection-lost': ('restoreSourcePart:', '        [part setSelectedRange: NSMakeRange(start, end - start)];\n', '        ;\n'),
    'keyboard-part-lost': ('finishRestoringSourceSplit:', '(secondInUse && windowIsSplit) ? textView2 : textView1', 'textView1'),
    'preview-keyboard-lost': ('finishRestoringSourceSplit:', '    if (keyboardInPreview && useFullSplitWindow && window == fullSplitWindow) {', '    if (NO) {'),
    'keyboard-taken-from-elsewhere': ('finishRestoringSourceSplit:', '    } else if (inSource || (useFullSplitWindow && window == fullSplitWindow)) {', '    } else {'),
    'old-state-split': ('restoreSourceStateWithCoder:', ' || ! [coder containsValueForKey: @"TSSourceSplit"])', ')'),
    'colors-not-followed': ('callNotification:', '    if (places != nil)\n        places();\n', ''),
    'colors-followed-twice': ('callNotification:', '    self.sourcePlacesAfterColors = nil;\n', ''),
    'split-not-renewed': ('splitSourceSideBySide:', '    TSSplitToggleItemsFollowSplit();\n    [self invalidateRestorableState];\n}', '    TSSplitToggleItemsFollowSplit();\n}'),
    'one-window-not-forwarded': ('forward', '    [self.myDocument invalidateRestorableState];\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
document = source_file(root, 'TSDocument.m').read_text(encoding='latin1')
divider = source_file(root, 'TSPreviewSplitDivider.m').read_text(encoding='latin1')
header = source_file(root, 'TSSourceOtherView.h').read_text(encoding='utf-8')
one_window = source_file(root, 'TSFullSplitWindow.m').read_text(encoding='latin1')
methods = {m: production_method(document, m) for m in METHODS}
forward = production_method(one_window, FORWARD)
fragments = [('complete method: ' + m, document, text) for m, text in methods.items()]
fragments.append(('complete method: TSFullSplitWindow ' + FORWARD, one_window, forward))

failures = []
def check(ok, message):
    if not ok:
        failures.append(message)
        print('FAIL:', message)

# Where the production code calls these parts.
restore = production_method(document, '- (void)restoreStateWithCoder:(NSCoder *)coder')
check(restore.rstrip().endswith('    [self restoreSourceStateWithCoder: coder];\n}'),
      'restoreStateWithCoder: restores the source last, after the move into one window')
encode = production_method(document, '- (void)encodeRestorableStateWithCoder:(NSCoder *)coder')
check('    [self encodeSourceStateWithCoder: coder];\n}' in encode, 'encodeRestorableStateWithCoder: keeps the source')
check("    [coder encodeBool: self.fullSplitKeyboardInPreview forKey:@\"TSFullSplitKeyboardInPreview\"];" in encode,
      'the single window keeps the side that had the keyboard')
split_window = production_method(document, '- (void) splitWindow: sender')
check('    [self splitSourceSideBySide: vertical];\n}' in split_window, 'Split Window splits through splitSourceSideBySide:')
for name, signature in [('Swap Views', '- (void) switchSplitViews: (id)sender'),
                        ('a part dragged away', '- (void) sourceSplitPartFolded: (NSView *)part lengthsBefore: (NSArray<NSNumber *> *)lengths'),
                        ('the keyboard in the other part', '- (void) setTextView: (id)aView'),
                        ('the keyboard between the sides of the single window', '- (void) fullSplitKeyboardMovedTo: (NSResponder *)responder')]:
    check('[self invalidateRestorableState];' in production_method(document, signature), name + ' renews the state of the source')
selection = production_method(document, '\n- (void)textViewDidChangeSelection:(NSNotification *)inNotification')
check('\tif ([inNotification object] == textView1 || [inNotification object] == textView2) {\n\t\t[self invalidateRestorableState];' in selection,
      'a new selection in the source renews its state')
for observed in ['[scrollView contentView]', '[scrollView2 contentView]']:
    check('selector:@selector(sourceStateChanged:)\n\t\t\t\t\t\t\t\t\t\t\t\t name:NSViewBoundsDidChangeNotification\n\t\t\t\t\t\t\t\t\t\t\t   object:' + observed + ']' in document,
          'scrolling a part renews the state: ' + observed)
check('selector:@selector(sourceStateChanged:)\n\t\t\t\t\t\t\t\t\t\t\t\t name:NSSplitViewDidResizeSubviewsNotification\n\t\t\t\t\t\t\t\t\t\t\t   object:splitView]' in document,
      'moving the divider renews the state')

if args.mutation:
    where, old, new = MUTATIONS[args.mutation]
    if where == 'forward':
        assert forward.count(old) == 1, args.mutation
        forward = forward.replace(old, new, 1)
    else:
        key = next(m for m in METHODS if where in m)
        assert methods[key].count(old) == 1, args.mutation
        methods[key] = methods[key].replace(old, new, 1)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewSplitDivider.h"
#import "TSDocumentWindowGlass.h"
#import "TSSourceOtherView.h"
static int failures, checks;
static void Check(BOOL ok, NSString *name) { checks++; if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }
static NSString *SourceColorChangedNotification = @"TestSourceColorChanged";
static int toggles;
static void TSSplitToggleItemsFollowSplit(void) { toggles++; }

@interface FakeStatusBar : NSObject
@end
@implementation FakeStatusBar
- (void)selectionDidChange {}
@end

@interface TSDocument : NSObject
{
@public
    BOOL windowIsSplit, useFullSplitWindow, skipTextWindow;
    NSUInteger lastCursorLocation;
    NSScrollView *scrollView, *scrollView2;
    NSTextView *textView1, *textView2, *textView;
    NSSplitView *splitView;
    NSWindow *textWindow, *fullSplitWindow;
}
@property (strong) FakeStatusBar *sourceStatusBar;
@property (copy) NSArray<NSNumber *> *sourceSplitLengthsBeforeFold;
@property BOOL sourceSplitFoldedSideBySide;
@property BOOL fullSplitKeyboardInPreview;
@property (copy) void (^sourcePlacesAfterColors)(void);
@property BOOL sourceColorsPutOn;
@property (strong) NSView *previewPart;
@property int invalidations;
@end
@implementation TSDocument
- (void)removeCurrentLineColor:(NSTextView *)view {}
- (void)showActivePart {}
- (void)invalidateRestorableState { self.invalidations++; }
- (NSView *)fullSplitPreviewPart { return self.previewPart; }
- (void)matchBracesForSelectionInTextView:(NSTextView *)view {}
- (void)colorAfterMarkedTextEnds {}
- (void)reverseSyncSelectionDidChangeIn:(NSTextView *)aTextView {}
- (NSTextView *)textView { return textView; }
METHODS
@end

@interface TSFullSplitWindow : NSWindow
@property (weak) TSDocument *myDocument;
@end
@implementation TSFullSplitWindow
FORWARD
@end

// A window that tells the document which part of the source has the keyboard, as the real ones do.
@interface TestSourceWindow : NSWindow
@property (weak) TSDocument *myDocument;
@end
@implementation TestSourceWindow
- (BOOL)makeFirstResponder:(NSResponder *)responder {
    BOOL result = [super makeFirstResponder:responder];
    if (result && [responder isKindOfClass:[NSTextView class]]) [self.myDocument setTextView:(NSTextView *)responder];
    return result;
}
@end

static NSString *Text(void) {
    NSMutableString *string = [NSMutableString string];
    for (int i = 0; i < 600; i++) [string appendFormat:@"Line %d of the source, long enough to be read; some lines run on %@.\n", i, i % 7 == 0 ? @"much longer than the others, so that they wrap in a narrow part and are scrolled sideways in a wide one" : @"no further"];
    return string;
}

// A source in a window, never ordered on screen: one text in two scrolling text views, as the source's.
static TSDocument *Source(BOOL underToolbar, BOOL oneWindow, NSString *text) {
    TSDocument *doc = [TSDocument new];
    NSWindowStyleMask mask = NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | (underToolbar ? NSWindowStyleMaskFullSizeContentView : 0);
    Class windowClass = oneWindow ? [TSFullSplitWindow class] : [TestSourceWindow class];
    NSWindow *window = [[windowClass alloc] initWithContentRect:NSMakeRect(0, 0, 900, 700) styleMask:mask backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    [(id)window setMyDocument:doc];
    if (underToolbar) window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"SourceSplitRestore"];
    NSView *side = window.contentView;
    if (oneWindow) {
        // The source on its side of the single window, the Preview on the other.
        NSSplitView *sides = [[NSSplitView alloc] initWithFrame:window.contentView.bounds];
        sides.vertical = YES;
        side = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 450, 700)];
        // A part of the Preview, which takes the keyboard.
        NSTextView *preview = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 450, 700)];
        [sides addSubview:side]; [sides addSubview:preview];
        [window.contentView addSubview:sides];
        doc.previewPart = preview;
        doc->fullSplitWindow = window; doc->useFullSplitWindow = YES;
    } else
        doc->textWindow = window;
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:side.bounds];
    split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [side addSubview:split];
    NSTextStorage *storage = [[NSTextStorage alloc] initWithString:text];
    NSScrollView *scrolls[2]; NSTextView *texts[2];
    for (int i = 0; i < 2; i++) {
        NSScrollView *scroll = [NSTextView scrollableTextView];
        scroll.frame = split.bounds;
        scroll.hasHorizontalScroller = YES;
        NSTextView *view = scroll.documentView;
        [view.layoutManager replaceTextStorage:storage];
        view.layoutManager.allowsNonContiguousLayout = NO;
        // Lines not wrapped, so that a part is scrolled sideways.
        view.horizontallyResizable = YES;
        view.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
        view.textContainer.widthTracksTextView = NO;
        view.textContainer.containerSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
        scrolls[i] = scroll; texts[i] = view;
    }
    [split addSubview:scrolls[0]];
    [split adjustSubviews];
    [window layoutIfNeeded];
    doc->scrollView = scrolls[0]; doc->scrollView2 = scrolls[1];
    doc->textView1 = texts[0]; doc->textView2 = texts[1]; doc->textView = texts[0];
    doc->splitView = split;
    // As setupTextView: makes the document the delegate of both parts.
    texts[0].delegate = (id)doc; texts[1].delegate = (id)doc;
    doc.sourceStatusBar = [FakeStatusBar new];
    [window makeFirstResponder:texts[0]];
    for (int i = 0; i < 2; i++) {
        [texts[i].layoutManager ensureLayoutForTextContainer:texts[i].textContainer];
        [texts[i] sizeToFit];
    }
    return doc;
}

static NSData *Encoded(TSDocument *doc, void (^more)(NSCoder *)) {
    NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
    [doc encodeSourceStateWithCoder:archiver];
    if (more) more(archiver);
    [archiver finishEncoding];
    return archiver.encodedData;
}
static void Restore(TSDocument *doc, NSData *data) {
    NSKeyedUnarchiver *coder = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL];
    coder.requiresSecureCoding = YES;
    [doc restoreSourceStateWithCoder:coder];
    [coder finishDecoding];
    // The rest is put back on the main queue: wait until a block queued after it has run.
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ done = YES; });
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:30];
    while (! done && [limit timeIntervalSinceNow] > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
}
static NSUInteger Top(NSTextView *view, CGFloat *offset) { return [TSPreviewSplitDivider topCharacterOfTextView:view offset:offset]; }
static CGFloat Left(NSTextView *view) { NSClipView *clip = view.enclosingScrollView.contentView; return NSMinX(clip.bounds) + clip.contentInsets.left; }
static CGFloat Share(NSSplitView *split) {
    NSArray<NSView *> *parts = split.arrangedSubviews;
    CGFloat one = split.isVertical ? NSWidth(parts[0].frame) : NSHeight(parts[0].frame) - TSDocumentWindowHiddenTop(split);
    CGFloat two = split.isVertical ? NSWidth(parts[1].frame) : NSHeight(parts[1].frame);
    return one / (one + two);
}
static NSUInteger LineStart(NSTextView *view, NSUInteger line) {
    NSString *s = view.string; NSUInteger n = 0, k = 0;
    for (; k < s.length && n < line; k++) if ([s characterAtIndex:k] == '\n') n++;
    return k;
}
// The place of a part: the character at its top, how far below the top of its line, sideways, the selection.
// The line at the top: the character found there depends on how far the part is scrolled sideways,
// to a fraction of a point.
typedef struct { NSUInteger top; CGFloat offset, left; NSRange selection; } Place;
static Place PlaceOf(NSTextView *view) {
    Place p; NSUInteger top = Top(view, &p.offset);
    p.top = top == NSNotFound ? NSNotFound : [view.string lineRangeForRange:NSMakeRange(top, 0)].location;
    p.left = Left(view); p.selection = view.selectedRange; return p;
}
static BOOL Same(Place a, Place b) { return a.top == b.top && fabs(a.offset - b.offset) < 1 && fabs(a.left - b.left) < 1 && NSEqualRanges(a.selection, b.selection); }
static NSString *Describe(Place p) { return [NSString stringWithFormat:@"top %lu+%.1f left %.1f selection %@", (unsigned long)p.top, p.offset, p.left, NSStringFromRange(p.selection)]; }

int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        NSString *text = Text();
        for (int variant = 0; variant < 5; variant++) {
            // One above the other, side by side, one above the other under the toolbar, side by side after
            // Swap Views, and in the single window with the keyboard on the side of the Preview.
            BOOL sideBySide = variant == 1 || variant == 3, underToolbar = variant == 2, swapped = variant == 3, oneWindow = variant == 4;
            NSString *kind = @[@"one above the other", @"side by side", @"one above the other under the toolbar", @"side by side, swapped", @"single window, keyboard in the Preview"][variant];
            TSDocument *before = Source(underToolbar, oneWindow, text);
            // Counted without the selections, which renew the state too.
            before->textView1.delegate = nil; before->textView2.delegate = nil;
            int unsplit = before.invalidations;
            [before splitSourceSideBySide:sideBySide];
            before->textView1.delegate = (id)before; before->textView2.delegate = (id)before;
            Check(before->windowIsSplit && before->splitView.isVertical == sideBySide, [kind stringByAppendingString:@": split"]);
            Check(before.invalidations > unsplit, [kind stringByAppendingString:@": Split Window renews the state"]);
            NSSplitView *split = before->splitView;
            CGFloat whole = (sideBySide ? NSWidth(split.bounds) : NSHeight(split.bounds) - TSDocumentWindowHiddenTop(split)) - split.dividerThickness;
            [split setPosition:(sideBySide ? 0 : TSDocumentWindowHiddenTop(split)) + round(whole * 0.3) ofDividerAtIndex:0];
            [split layoutSubtreeIfNeeded];
            if (swapped) [split setSubviews:@[before->scrollView2, before->scrollView]];
            [split layoutSubtreeIfNeeded];
            NSTextView *one = before->textView1, *two = before->textView2;
            [one setSelectedRange:NSMakeRange(LineStart(one, 40) + 3, 9)];
            [one scrollPoint:NSMakePoint(0, 400.5)];
            [two setSelectedRange:NSMakeRange(LineStart(two, 300) + 2, 5)];
            [two scrollPoint:NSMakePoint(70, 4100.25)];
            if (oneWindow) {
                // Typed in the second part of the source, then in the Preview.
                [before setTextView:two];
                [two setSelectedRange:NSMakeRange(LineStart(two, 300) + 2, 5)];
                [before->fullSplitWindow makeFirstResponder:before.previewPart];
                before.fullSplitKeyboardInPreview = YES;
            } else
                [one.window makeFirstResponder:two];
            Place first = PlaceOf(one), second = PlaceOf(two);
            CGFloat share = Share(split);
            Check(first.offset > 0.1 && second.left > 10 && fabs(share - 0.5) > 0.1, [kind stringByAppendingString:@": the parts show places of their own"]);
            NSData *state = Encoded(before, ^(NSCoder *coder) {
                // As encodeRestorableStateWithCoder: of the single window.
                if (oneWindow) [coder encodeBool:before.fullSplitKeyboardInPreview forKey:@"TSFullSplitKeyboardInPreview"];
            });

            TSDocument *after = Source(underToolbar, oneWindow, text);
            Restore(after, state);
            NSSplitView *again = after->splitView;
            Check(after->windowIsSplit && again.isVertical == sideBySide && again.arrangedSubviews.count == 2,
                  [kind stringByAppendingString:@": split again, the same way"]);
            if (again.arrangedSubviews.count != 2) continue;
            Check((again.arrangedSubviews[0] == after->scrollView2) == swapped, [kind stringByAppendingString:@": the parts in the same order"]);
            Check(fabs(Share(again) - share) < 0.01, [NSString stringWithFormat:@"%@: the divider where it was (%.3f, was %.3f)", kind, Share(again), share]);
            Place firstAgain = PlaceOf(after->textView1), secondAgain = PlaceOf(after->textView2);
            Check(Same(firstAgain, first), [NSString stringWithFormat:@"%@: the first part as it was (%@, was %@)", kind, Describe(firstAgain), Describe(first)]);
            Check(Same(secondAgain, second), [NSString stringWithFormat:@"%@: the second part as it was (%@, was %@)", kind, Describe(secondAgain), Describe(second)]);
            NSWindow *window = after->textView1.window;
            if (oneWindow) {
                Check(window.firstResponder == after.previewPart, [kind stringByAppendingString:@": the keyboard on the side of the Preview again"]);
                // Back in the source, as when the side of the Preview is folded: the part used last.
                Check(after->textView == after->textView2, [kind stringByAppendingString:@": the source keeps the part used last"]);
            }
            else
                Check(window.firstResponder == after->textView2 && after->textView == after->textView2, [kind stringByAppendingString:@": the keyboard in the part that had it"]);

            // TeXShop puts the colors on a moment after the source opens, and AppKit scrolls the parts:
            // they come back to their places, once.
            [after->textView1 scrollPoint:NSMakePoint(0, 900)];
            [after->textView2 scrollPoint:NSMakePoint(0, 2000)];
            // While the colors are put on, what they do to the selections does not drop the places.
            __block BOOL takenFirst = NO;
            id observer = [[NSNotificationCenter defaultCenter] addObserverForName:SourceColorChangedNotification object:after queue:nil usingBlock:^(NSNotification *note) {
                takenFirst = after.sourcePlacesAfterColors == nil && after.sourceColorsPutOn;
                [after->textView1 setSelectedRange:after->textView1.selectedRange];
                [[NSNotificationCenter defaultCenter] postNotificationName:NSTextViewDidChangeSelectionNotification object:after->textView1];
            }];
            [after callNotification:nil];
            [[NSNotificationCenter defaultCenter] removeObserver:observer];
            Check(takenFirst, [kind stringByAppendingString:@": the places are taken before the colors are put on"]);
            Check(Same(PlaceOf(after->textView1), first) && Same(PlaceOf(after->textView2), second),
                  [kind stringByAppendingString:@": after the colors, the parts are back at their places"]);
            [after->textView2 scrollPoint:NSMakePoint(0, 2000)];
            [after callNotification:nil];
            Check(! Same(PlaceOf(after->textView2), second), [kind stringByAppendingString:@": later colors leave the parts where the user put them"]);
            [before->textView1.window close]; [window close];
        }
        {   // Not split: the one part keeps its place; the keyboard in it stays.
            TSDocument *before = Source(NO, NO, text);
            [before->textView1 setSelectedRange:NSMakeRange(5000, 20)];
            [before->textView1 scrollPoint:NSMakePoint(40, 3000.5)];
            Place first = PlaceOf(before->textView1);
            NSData *state = Encoded(before, nil);
            TSDocument *after = Source(NO, NO, text);
            Restore(after, state);
            Check(! after->windowIsSplit && after->splitView.arrangedSubviews.count == 1, @"not split: stays one part");
            Check(Same(PlaceOf(after->textView1), first), [NSString stringWithFormat:@"not split: the part as it was (%@, was %@)", Describe(PlaceOf(after->textView1)), Describe(first)]);
            Check(after->textView1.window.firstResponder == after->textView1, @"not split: the keyboard stays in the source");

            // The file was made shorter since: the places come within the text.
            TSDocument *shorter = Source(NO, NO, [text substringToIndex:2000]);
            Restore(shorter, state);
            Check(NSMaxRange(shorter->textView1.selectedRange) <= 2000, @"a shorter text: the selection within it");

            // A state kept by an earlier version: nothing changes.
            NSKeyedArchiver *old = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
            [old encodeObject:@"{10, 0}" forKey:@"TextSelection"];
            [old finishEncoding];
            TSDocument *earlier = Source(NO, NO, text);
            [earlier->textView1 setSelectedRange:NSMakeRange(7, 0)];
            Restore(earlier, old.encodedData);
            Check(! earlier->windowIsSplit && NSEqualRanges(earlier->textView1.selectedRange, NSMakeRange(7, 0)) && earlier.sourcePlacesAfterColors == nil,
                  @"a state of an earlier version: the source is left as it opened");
        }
        {   // Typed in before the colors: what was typed and selected stays, and the part is not moved.
            TSDocument *before = Source(NO, NO, text);
            [before->textView1 setSelectedRange:NSMakeRange(5000, 20)];
            [before->textView1 scrollPoint:NSMakePoint(0, 3000.5)];
            NSData *state = Encoded(before, nil);
            TSDocument *after = Source(NO, NO, text);
            Restore(after, state);
            [after->textView1 setSelectedRange:NSMakeRange(9000, 0)];
            [after->textView1 insertText:@"x" replacementRange:NSMakeRange(9000, 0)];
            [after->textView1 scrollRangeToVisible:after->textView1.selectedRange];
            Place typed = PlaceOf(after->textView1);
            [after callNotification:nil];
            Check(NSEqualRanges(after->textView1.selectedRange, NSMakeRange(9001, 0)), [NSString stringWithFormat:@"typed before the colors: the insertion point stays (%@)", NSStringFromRange(after->textView1.selectedRange)]);
            Check(Same(PlaceOf(after->textView1), typed), @"typed before the colors: the part stays where it is");
            Check(after.sourcePlacesAfterColors == nil, @"typed before the colors: nothing is left waiting");

            // Only selected, nothing typed: the selection stays too.
            TSDocument *selected = Source(NO, NO, text);
            Restore(selected, state);
            [selected->textView1 setSelectedRange:NSMakeRange(100, 3)];
            [selected->textView1 scrollRangeToVisible:NSMakeRange(100, 3)];
            Place chosen = PlaceOf(selected->textView1);
            [selected callNotification:nil];
            Check(Same(PlaceOf(selected->textView1), chosen), @"selected before the colors: the new selection and the part stay");

            // A character deleted and another typed in its place: the text is as long as it was, the
            // insertion point where it was, and the part stays where the typing put it.
            TSDocument *retyped = Source(NO, NO, text);
            Restore(retyped, state);
            [retyped->textView1 setSelectedRange:NSMakeRange(9000, 0)];
            // Scrolled elsewhere, the insertion point kept.
            [retyped->textView1 scrollPoint:NSMakePoint(0, 20000.5)];
            NSData *atInsertion = Encoded(retyped, nil);
            TSDocument *again = Source(NO, NO, text);
            Restore(again, atInsertion);
            [again->textView1 scrollPoint:NSMakePoint(0, 100)];
            [again->textView1 deleteBackward:nil];
            [again->textView1 insertText:@"X" replacementRange:again->textView1.selectedRange];
            Place edited = PlaceOf(again->textView1);
            [again callNotification:nil];
            Check(again->textView1.string.length == text.length && Same(PlaceOf(again->textView1), edited),
                  [NSString stringWithFormat:@"retyped before the colors: the part stays where it is (%@, was %@)", Describe(PlaceOf(again->textView1)), Describe(edited)]);

            // A character typed and taken back with Backspace, and a character deleted and typed again:
            // the text and the insertion point are as they were, and the part stays where the typing put it.
            for (int undo = 0; undo < 2; undo++) {
                TSDocument *back = Source(NO, NO, text);
                Restore(back, atInsertion);
                [back->textView1 scrollPoint:NSMakePoint(0, 100)];
                if (undo == 0) {
                    [back->textView1 insertText:@"x" replacementRange:back->textView1.selectedRange];
                    [back->textView1 deleteBackward:nil];
                } else {
                    NSString *gone = [back->textView1.string substringWithRange:NSMakeRange(8999, 1)];
                    [back->textView1 deleteBackward:nil];
                    [back->textView1 insertText:gone replacementRange:back->textView1.selectedRange];
                }
                Place typed = PlaceOf(back->textView1);
                Check([back->textView1.string isEqualToString:text] && NSEqualRanges(back->textView1.selectedRange, NSMakeRange(9000, 0)),
                      undo == 0 ? @"typed and taken back: the text as it was" : @"deleted and typed again: the text as it was");
                [back callNotification:nil];
                Check(Same(PlaceOf(back->textView1), typed), [NSString stringWithFormat:@"%@ before the colors: the part stays where it is (%@, was %@)",
                      undo == 0 ? @"typed and taken back" : @"deleted and typed again", Describe(PlaceOf(back->textView1)), Describe(typed)]);
            }

            // The text changed after the selection, as by Replace All, to a text as long: the part stays
            // where it is.
            TSDocument *replaced = Source(NO, NO, text);
            Restore(replaced, state);
            NSRange word = [replaced->textView1.string rangeOfString:@"Line" options:0 range:NSMakeRange(8000, 200)];
            [replaced->textView1.textStorage replaceCharactersInRange:word withString:@"LINE"];
            Check(NSEqualRanges(replaced->textView1.selectedRange, NSMakeRange(5000, 20)) && replaced.sourcePlacesAfterColors != nil, @"changed before the colors: no selection changed");
            [replaced->textView1 scrollPoint:NSMakePoint(0, 100)];
            Place moved = PlaceOf(replaced->textView1);
            [replaced callNotification:nil];
            Check(Same(PlaceOf(replaced->textView1), moved), @"changed before the colors: the part stays where it is");
        }
        {   // Scrolled back to the left end with the insertion point far to the right: the left end comes
            // back, though the selection scrolled the part sideways before.
            NSMutableString *wide = [NSMutableString stringWithString:text];
            NSMutableString *line = [NSMutableString string];
            for (int i = 0; i < 1000; i++) [line appendString:@"w"];
            [wide insertString:[line stringByAppendingString:@"\n"] atIndex:0];
            TSDocument *before = Source(NO, YES, wide);
            [before->textView1 setSelectedRange:NSMakeRange(900, 0)];
            [before->textView1 scrollRangeToVisible:NSMakeRange(900, 0)];
            TSSourcePartScrollToSeenLeft(before->scrollView, 0);
            CGFloat leftEnd = Left(before->textView1);
            NSData *state = Encoded(before, nil);
            TSDocument *after = Source(NO, YES, wide);
            // As the single window puts back its selection first.
            [after->textView1 setSelectedRange:NSMakeRange(900, 0)];
            [after->textView1 scrollRangeToVisible:NSMakeRange(900, 0)];
            Check(Left(after->textView1) > leftEnd + 100, @"left end: the selection scrolled the part sideways");
            Restore(after, state);
            Check(fabs(Left(after->textView1) - leftEnd) < 1, [NSString stringWithFormat:@"left end: back at the left end (%.1f, was %.1f)", Left(after->textView1), leftEnd]);
        }
        {   // Split: a new selection in the second part only, before the colors: the parts stay.
            TSDocument *before = Source(NO, NO, text);
            [before splitSourceSideBySide:NO];
            [before->textView2 setSelectedRange:NSMakeRange(3000, 2)];
            [before->textView2 scrollRangeToVisible:NSMakeRange(3000, 2)];
            NSData *state = Encoded(before, nil);
            TSDocument *after = Source(NO, NO, text);
            Restore(after, state);
            [after->textView2 setSelectedRange:NSMakeRange(20000, 4)];
            [after->textView2 scrollRangeToVisible:NSMakeRange(20000, 4)];
            Place chosen = PlaceOf(after->textView2);
            [after callNotification:nil];
            Check(Same(PlaceOf(after->textView2), chosen), @"selected in the second part before the colors: the part stays");
        }
        {   // Restored after the colors are on, as a source opened later: nothing waits for them.
            TSDocument *before = Source(NO, NO, text);
            [before->textView1 setSelectedRange:NSMakeRange(5000, 20)];
            [before->textView1 scrollPoint:NSMakePoint(0, 3000.5)];
            NSData *state = Encoded(before, nil);
            TSDocument *after = Source(NO, NO, text);
            after.sourceColorsPutOn = YES;
            Restore(after, state);
            [after->textView1 scrollPoint:NSMakePoint(0, 100)];
            Place scrolled = PlaceOf(after->textView1);
            [after callNotification:nil];
            Check(after.sourcePlacesAfterColors == nil && Same(PlaceOf(after->textView1), scrolled), @"restored after the colors: later colors leave the part where it is");
        }
        {   // A window without a source: nothing of the source is restored.
            TSDocument *before = Source(NO, NO, text);
            [before splitSourceSideBySide:NO];
            NSData *state = Encoded(before, nil);
            TSDocument *after = Source(NO, NO, text);
            after->skipTextWindow = YES;
            Restore(after, state);
            Check(! after->windowIsSplit && after.sourcePlacesAfterColors == nil, @"no source window: nothing restored");
        }
        {   // The keyboard elsewhere in the source window, as in the find field of the status bar: it stays there.
            TSDocument *before = Source(NO, NO, text);
            [before splitSourceSideBySide:NO];
            [before->textView1.window makeFirstResponder:before->textView2];
            NSData *state = Encoded(before, nil);
            TSDocument *after = Source(NO, NO, text);
            NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
            [after->textView1.window.contentView addSubview:field];
            [after->textView1.window makeFirstResponder:field];
            NSResponder *elsewhere = after->textView1.window.firstResponder;
            Restore(after, state);
            Check(after->textView1.window.firstResponder == elsewhere, @"the keyboard outside the source stays where it is");
        }
        {   // What renews the state of the single window renews the document's as well.
            TSDocument *doc = Source(NO, YES, text);
            int before = doc.invalidations;
            [doc->fullSplitWindow invalidateRestorableState];
            Check(doc.invalidations == before + 1, @"the single window renews its document's state");
        }
        if (failures) return 1;
        printf("PASS: %d checks\n", checks);
    }
    return 0;
}
'''
program = program.replace('METHODS', '\n'.join(methods.values())).replace('FORWARD', forward)
if not args.mutation:
    verify_embedded(program, fragments)

with tempfile.TemporaryDirectory(prefix='texshop-source-split-restore-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program, encoding='latin1')
    (tmp / 'TSPreviewSplitDivider.m').write_text(divider, encoding='latin1')
    (tmp / 'TSSourceOtherView.h').write_text(header, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'QuartzCore', '-framework', 'Quartz', '-I', str(tmp), *include_args(root),
                    '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'TSPreviewSplitDivider.m'),
                    str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root / 'Sources/Windows/TSDocumentWindowGlass.m'),
                    '-o', str(tmp / 'probe')], check=True)
    home = tmp / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=300,
                            env={**os.environ, 'HOME': str(home), 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp) + '/'})
    print(result.stdout, end='')
    if result.returncode:
        print(result.stderr[-2000:], end='')
        failures.append('probe')

if args.mutation:
    if not failures:
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}')
elif failures:
    sys.exit('FAIL')
else:
    print('PASS run-source-split-restore')
