#!/usr/bin/env python3
"""Window > Swap Views in the source (#83).

A split source: the two parts change places. Each part goes to the other place as it is, with the
text at its top, its selection, how far it is scrolled sideways and the size that can be seen of it, so
the divider moves to the other side, one above the other and side by side. The keyboard stays in the part
that has it, so typing goes on where it was, and the part keeps its width along the text, so nothing is
laid out again: a long text laid out only where it is shown comes back to the very same place. Swapping
again gives back the first arrangement.

A source that is not split changes between two views of its text (TSSourceOtherView.h), each with the
line at its top, how far it is scrolled sideways and its selection as they were just before it was
hidden. The first time, the other view starts from what is shown. Editing the text while a view is hidden
moves what it keeps along with the text. The keyboard stays in the text. The document enables the item in
the source window, split or not, and not in the console or another window in front of it.

TSDocument's switchSplitViews: runs unchanged on two scrolling text views over one text in a window
that is never ordered on screen, with the production TSPreviewSplitDivider, which finds and puts back
the text at the top of a part, TSSourceOtherView.h, and TSDocumentWindowGlass, which tells how much of the
first part is under the toolbar of a window whose content runs under it. The combined window's side is
checked in run-one-window-switch-views.py. Nothing is shown on screen and no user settings are read.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path
from mutation_outcome import require_failed_check
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

METHOD = '- (void) switchSplitViews: (id)sender'
MUTATIONS = {
    'unsplit-swaps': ('method', '    if (scrollView.superview != splitView || scrollView2.superview != splitView || splitView.subviews.count != 2)\n        return;\n', ''),
    'parts-stay': ('method', '    [splitView setSubviews: @[second, first]];\n', ''),
    'divider-stays': ('method', '    [splitView setPosition: start + secondSeen + (firstFrame - firstSeen) ofDividerAtIndex: 0];\n', ''),
    'band-counted': ('method', 'start + secondSeen + (firstFrame - firstSeen)', 'start + secondSeen'),
    'frames-swapped': ('method', 'start + secondSeen + (firstFrame - firstSeen)', 'start + (sideBySide ? NSWidth(second.frame) : NSHeight(second.frame))'),
    'tops-left': ('method', '    [TSPreviewSplitDivider scrollTextView: firstText toCharacter: firstTop offset: firstOffset];\n    [TSPreviewSplitDivider scrollTextView: secondText toCharacter: secondTop offset: secondOffset];\n', ''),
    'left-forgotten': ('method', '    TSSourcePartScrollToSeenLeft(first, firstLeft);\n    TSSourcePartScrollToSeenLeft(second, secondLeft);\n', ''),
    'status-bar-left': ('method', '    TSSourcePartScrollToSeenLeft(second, secondLeft);\n\n    [self.sourceStatusBar selectionDidChange];\n',
                        '    TSSourcePartScrollToSeenLeft(second, secondLeft);\n\n'),
    # A source that is not split (TSSourceOtherView.h).
    'unsplit-ignored': ('method', '        [self.sourceOtherView switchTextView: textView1];\n', ''),
    'unsplit-status-bar-left': ('method', '        [self.sourceOtherView switchTextView: textView1];\n        [self.sourceStatusBar selectionDidChange];\n', '        [self.sourceOtherView switchTextView: textView1];\n'),
    'other-top-lost': ('header', '        [TSPreviewSplitDivider scrollTextView: textView toCharacter: MIN(_top, length) offset: _offset];\n', ''),
    'other-offset-lost': ('header', 'toCharacter: MIN(_top, length) offset: _offset];', 'toCharacter: MIN(_top, length) offset: 0];'),
    'other-selection-lost': ('header', '        if (ranges.count > 0)\n            [textView setSelectedRanges:', '        if (NO)\n            [textView setSelectedRanges:'),
    'other-left-lost': ('header', '        TSSourcePartScrollToSeenLeft(part, _left);\n', ''),
    'edits-not-followed': ('header', '            name: NSTextStorageDidProcessEditingNotification object: storage];', '            name: @"TestNothing" object: storage];'),
    'edited-selection-not-followed': ('header', '    _selection = selection;\n    [self noteTextAround: text];\n}', '    [self noteTextAround: text];\n}'),
    'deleted-place-kept': ('header', '    return edited.location;\n}', '    return MIN(index, text.length);\n}'),
    'replaced-around-lost': ('header', '    if (index <= edited.location)\n        return index;\n', '    if (YES)\n        return index <= edited.location ? index : edited.location;\n'),
    'around-not-renewed': ('header', '    _selection = selection;\n    [self noteTextAround: text];\n', '    _selection = selection;\n'),
    'around-nearest-lost': ('header', '                if (distance < best) {', '                if (NO) {'),
    'insertion-stays': ('header', '    if (index >= oldEnd)\n        return (NSUInteger)MAX(0, (NSInteger)index + change);\n    if (index <= edited.location)\n        return index;\n', '    if (index <= edited.location)\n        return index;\n    if (index >= oldEnd)\n        return (NSUInteger)MAX(0, (NSInteger)index + change);\n'),
    'kept-for-other-text': ('header', '    if (_kept && storage == _storage && top != NSNotFound) {', '    if (_kept && top != NSNotFound) {'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
document = source_file(root, 'TSDocument.m').read_text(encoding='latin1')
divider = source_file(root, 'TSPreviewSplitDivider.m').read_text(encoding='latin1')
method = production_method(document, METHOD)
seen = production_method(document, 'static CGFloat TSSourcePartSeenLength(NSScrollView *part, BOOL sideBySide)')
fragments = [('complete method: ' + METHOD, document, method), ('complete function: TSSourcePartSeenLength', document, seen)]
header = source_file(root, 'TSSourceOtherView.h').read_text(encoding='utf-8')
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    if which == 'method':
        assert method.count(old) == 1, args.mutation
        method = method.replace(old, new, 1)
    else:
        assert header.count(old) == 1, args.mutation
        header = header.replace(old, new, 1)

failures = []
def check(ok, message):
    if not ok:
        failures.append(message)
        print('FAIL:', message)

check('#import "TSSourceOtherView.h"' in document, 'TSDocument uses the hidden view of TSSourceOtherView.h')
# The document enables Swap Views in the source window, split or not, and declares it for the combined window.
validate = production_method(document, '- (BOOL)validateMenuItem:(NSMenuItem *)anItem')
check('\tif ([anItem action] == @selector(switchSplitViews:)) {\n\t\tNSWindow *key = [NSApp keyWindow];\n'
      '\t\treturn key != nil && (key == textWindow || key == fullSplitWindow);\n\t}\n' in validate,
      'the document enables Swap Views while its source window is in front, split or not, not the console')
check(validate.index('@selector(switchSplitViews:)') < validate.index('[super validateMenuItem: anItem]'),
      'before it asks AppKit')
check('- (void) switchSplitViews: (id)sender;' in source_file(root, 'TSDocument.h').read_text(encoding='utf-8'),
      'TSDocument declares switchSplitViews:')
# The Preview window answers Swap Views itself, before the document, so its parts or views change.
preview = source_file(root, 'TSPreviewWindow.m').read_text(encoding='latin1')
check('- (void)switchSplitViews:(id)sender\n{\n    [self switchViews];\n}' in preview.replace(': (id)sender', ':(id)sender'),
      'the Preview window swaps its own parts or views')
preview_validate = production_method(preview, '- (BOOL)validateMenuItem:(NSMenuItem *)anItem')
check('    if (anItem.action == @selector(switchSplitViews:))\n        return self.isKeyWindow;\n' in preview_validate,
      'the Preview window enables Swap Views while it is in front, not the console')

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewSplitDivider.h"
#import "TSDocumentWindowGlass.h"
#import "TSSourceOtherView.h"
static int failures, checks;
static void Check(BOOL ok, NSString *name) { checks++; if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }

@interface FakeStatusBar : NSObject
@property int changes;
@end
@implementation FakeStatusBar
- (void)selectionDidChange { self.changes++; }
@end

SEEN_FUNCTION

// The source of TSDocument, with the instance variables the production method uses.
@interface TSDocument : NSObject
{
@public
    BOOL windowIsSplit;
    NSScrollView *scrollView, *scrollView2;
    NSTextView *textView1, *textView2, *textView;
    NSSplitView *splitView;
}
@property (strong) FakeStatusBar *sourceStatusBar;
@property (strong) TSSourceOtherView *sourceOtherView;
@property (strong) NSMutableArray *uncolored;
@end
@implementation TSDocument
- (void)removeCurrentLineColor:(NSTextView *)view { [self.uncolored addObject:view]; }
- (void)invalidateRestorableState {}
METHOD
@end

static NSUInteger Top(NSTextView *text) { return [TSPreviewSplitDivider topCharacterOfTextView:text offset:NULL]; }
// The length of a part that can be seen along the split: its clip view without the insets that AppKit
// and the window give it, as the band under the toolbar and the corner at the bottom of the window.
static CGFloat Length(NSSplitView *split, NSScrollView *part) {
    NSClipView *clip = part.contentView;
    NSEdgeInsets insets = clip.contentInsets;
    return split.isVertical ? NSWidth(clip.frame) - insets.left - insets.right : NSHeight(clip.frame) - insets.top - insets.bottom;
}
// How far a part is scrolled sideways, from the left of what can be seen of it.
static CGFloat Left(NSScrollView *part) { return part.contentView.bounds.origin.x + part.contentView.contentInsets.left; }
static BOOL Near(CGFloat a, CGFloat b) { return fabs(a - b) <= 1.5; }

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        // After NSApplication, which installs a handler of its own.
        NSSetUncaughtExceptionHandler(FailOnException);
        for (int variant = 0; variant < 4; variant++) {
            // One above the other, side by side, one above the other in a window whose content runs
            // under its toolbar, as the source window from macOS 26 on, and that again with parts in a
            // frame. AppKit gives the parts insets by their place: the band under the toolbar to the first,
            // and space for the rounded corners at the bottom of the window, as when the status bar is hidden.
            NSNumber *sideBySide = @(variant == 1);
            BOOL underToolbar = variant >= 2, framed = variant == 3;
            NSString *kind = sideBySide.boolValue ? @"side by side" : framed ? @"framed under the toolbar" :
                underToolbar ? @"one above the other under the toolbar" : @"one above the other";
            NSWindowStyleMask mask = NSWindowStyleMaskTitled | (underToolbar ? NSWindowStyleMaskFullSizeContentView : 0);
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 700) styleMask:mask
                                                             backing:NSBackingStoreBuffered defer:NO];
            window.releasedWhenClosed = NO;
            if (underToolbar)
                window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"SourceSwap"];
            NSSplitView *split = [[NSSplitView alloc] initWithFrame:window.contentView.bounds];
            split.vertical = sideBySide.boolValue;
            [window.contentView addSubview:split];
            NSTextStorage *storage = [NSTextStorage new];
            NSMutableString *string = [NSMutableString string];
            for (int i = 0; i < 600; i++) [string appendFormat:@"Line %d of the source, long enough to be read.\n", i];
            [storage replaceCharactersInRange:NSMakeRange(0, 0) withString:string];
            NSScrollView *scrolls[2]; NSTextView *texts[2];
            for (int i = 0; i < 2; i++) {
                // As the source's text views: scrolling text views over one text.
                NSScrollView *scroll = [NSTextView scrollableTextView];
                scroll.frame = split.bounds;
                NSTextView *text = scroll.documentView;
                [text.layoutManager replaceTextStorage:storage];
                // Laid out from the start, so that the places checked here are exact; the source lays its text
                // out where it is shown, which the long text below checks.
                text.layoutManager.allowsNonContiguousLayout = NO;
                if (framed)
                    scroll.borderType = NSLineBorder;
                [split addSubview:scroll];
                scrolls[i] = scroll; texts[i] = text;
            }
            [split adjustSubviews];
            [window layoutIfNeeded];
            CGFloat hidden = sideBySide.boolValue ? 0 : TSDocumentWindowHiddenTop(split);
            if (underToolbar && ! framed)
                Check(hidden > 20, [NSString stringWithFormat:@"%@: the first part reaches under the toolbar (%.1f)", kind, hidden]);
            CGFloat whole = sideBySide.boolValue ? NSWidth(split.bounds) : NSHeight(split.bounds) - hidden;
            [split setPosition:hidden + (sideBySide.boolValue ? 300 : 200) ofDividerAtIndex:0];
            [window layoutIfNeeded];
            TSDocument *doc = [TSDocument new];
            doc->scrollView = scrolls[0]; doc->scrollView2 = scrolls[1];
            doc->textView1 = texts[0]; doc->textView2 = texts[1]; doc->textView = texts[0];
            doc->splitView = split; doc->windowIsSplit = YES;
            doc.sourceStatusBar = [FakeStatusBar new];
            doc.uncolored = [NSMutableArray array];
            for (int i = 0; i < 2; i++) {
                [texts[i].layoutManager ensureLayoutForTextContainer:texts[i].textContainer];
                [texts[i] sizeToFit];
            }
            [texts[0] scrollPoint:NSMakePoint(0, 1000)];
            [texts[1] scrollPoint:NSMakePoint(0, 5000)];
            [texts[0] setSelectedRange:NSMakeRange(1500, 4)];
            [texts[1] setSelectedRange:NSMakeRange(9000, 11)];
            [window makeFirstResponder:texts[0]];
            [window layoutIfNeeded];
            NSUInteger top0 = Top(texts[0]), top1 = Top(texts[1]);
            CGFloat length0 = Length(split, scrolls[0]), length1 = Length(split, scrolls[1]);
            Check(top0 != NSNotFound && top1 != NSNotFound && top0 != top1 && ! Near(length0, length1),
                  [NSString stringWithFormat:@"%@: the parts show different places at different sizes (%lu %lu %.1f %.1f)", kind, (unsigned long)top0, (unsigned long)top1, length0, length1]);

            [doc switchSplitViews:nil];
            [window layoutIfNeeded];
            Check(split.subviews.count == 2 && split.subviews[0] == scrolls[1] && split.subviews[1] == scrolls[0] && doc->windowIsSplit,
                  [kind stringByAppendingString:@": the source stays split, its parts in each other's place"]);
            Check(Near(Length(split, scrolls[0]), length0) && Near(Length(split, scrolls[1]), length1),
                  [NSString stringWithFormat:@"%@: each part keeps the size that can be seen of it (%.1f, %.1f of %.1f, %.1f)", kind,
                   Length(split, scrolls[0]), Length(split, scrolls[1]), length0, length1]);
            Check(Top(texts[0]) == top0 && Top(texts[1]) == top1,
                  [NSString stringWithFormat:@"%@: each part shows the same text at its top (%lu, %lu of %lu, %lu)", kind,
                   (unsigned long)Top(texts[0]), (unsigned long)Top(texts[1]), (unsigned long)top0, (unsigned long)top1]);
            Check(NSEqualRanges(texts[0].selectedRange, NSMakeRange(1500, 4)) && NSEqualRanges(texts[1].selectedRange, NSMakeRange(9000, 11)),
                  [kind stringByAppendingString:@": each part keeps its selection"]);
            Check(window.firstResponder == texts[0] && doc->textView == texts[0] && doc.uncolored.count == 0,
                  [kind stringByAppendingString:@": the keyboard stays in its part"]);
            Check(doc.sourceStatusBar.changes == 1, [kind stringByAppendingString:@": the status bar follows"]);
            Check(Near((sideBySide.boolValue ? NSWidth(scrolls[0].frame) + NSWidth(scrolls[1].frame) : NSHeight(scrolls[0].frame) + NSHeight(scrolls[1].frame)) + split.dividerThickness, sideBySide.boolValue ? NSWidth(split.bounds) : NSHeight(split.bounds)),
                  [kind stringByAppendingString:@": the parts fill the source"]);

            // Swapping again gives back the first arrangement.
            [doc switchSplitViews:nil];
            [window layoutIfNeeded];
            Check(split.subviews[0] == scrolls[0] && Near(Length(split, scrolls[0]), length0) && Near(Length(split, scrolls[1]), length1) &&
                  Top(texts[0]) == top0 && Top(texts[1]) == top1 &&
                  NSEqualRanges(texts[0].selectedRange, NSMakeRange(1500, 4)) && window.firstResponder == texts[0] && doc->textView == texts[0],
                  [kind stringByAppendingString:@": swapping again gives back the first arrangement"]);

            // The keyboard in the second part stays there too.
            [window makeFirstResponder:texts[1]];
            [doc switchSplitViews:nil];
            Check(window.firstResponder == texts[1], [kind stringByAppendingString:@": the keyboard in the second part stays in it"]);
            [doc switchSplitViews:nil];

            // Without the keyboard in either part, it stays where it is.
            NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
            [window.contentView addSubview:field];
            [window makeFirstResponder:field];
            NSResponder *elsewhere = window.firstResponder;
            [doc switchSplitViews:nil];
            Check(window.firstResponder == elsewhere && split.subviews[0] == scrolls[1] && Top(texts[0]) == top0,
                  [kind stringByAppendingString:@": the keyboard outside the parts stays where it is"]);
            [doc switchSplitViews:nil];

            // A small first part at the end of the text: swapped there and back, it shows the same text
            // at its top, as it keeps its size.
            [split setPosition:hidden + 100 ofDividerAtIndex:0];
            [window layoutIfNeeded];
            [texts[0] scrollRangeToVisible:NSMakeRange(storage.length, 0)];
            [texts[1] scrollPoint:NSMakePoint(0, 3000)];
            [window makeFirstResponder:texts[0]];
            CGFloat endOffset = 0, movedOffset = 0, backOffset = 0;
            NSUInteger endTop = [TSPreviewSplitDivider topCharacterOfTextView:texts[0] offset:&endOffset];
            CGFloat small = Length(split, scrolls[0]), large = Length(split, scrolls[1]);
            [doc switchSplitViews:nil];
            [window layoutIfNeeded];
            NSUInteger movedTop = [TSPreviewSplitDivider topCharacterOfTextView:texts[0] offset:&movedOffset];
            Check(split.subviews[1] == scrolls[0] && Near(Length(split, scrolls[0]), small) && Near(Length(split, scrolls[1]), large),
                  [NSString stringWithFormat:@"%@: at the end, the small part goes second as it is (%.1f, %.1f of %.1f, %.1f)", kind,
                   Length(split, scrolls[0]), Length(split, scrolls[1]), small, large]);
            Check(movedTop == endTop && fabs(movedOffset - endOffset) < 1,
                  [NSString stringWithFormat:@"%@: the end of the text goes along to the other place (%lu %.1f of %lu %.1f)", kind,
                   (unsigned long)movedTop, movedOffset, (unsigned long)endTop, endOffset]);
            [doc switchSplitViews:nil];
            [window layoutIfNeeded];
            NSUInteger backTop = [TSPreviewSplitDivider topCharacterOfTextView:texts[0] offset:&backOffset];
            Check(split.subviews[0] == scrolls[0] && backTop == endTop && fabs(backOffset - endOffset) < 1 && Near(Length(split, scrolls[0]), small),
                  [NSString stringWithFormat:@"%@: and comes back (%lu %.1f of %lu %.1f)", kind, (unsigned long)backTop, backOffset,
                   (unsigned long)endTop, endOffset]);

            // Scrolled sideways (the text does not wrap), each part keeps how far it was scrolled.
            for (int i = 0; i < 2; i++) {
                texts[i].horizontallyResizable = YES;
                texts[i].textContainer.widthTracksTextView = NO;
                texts[i].textContainer.containerSize = NSMakeSize(4000, CGFLOAT_MAX);
                texts[i].maxSize = NSMakeSize(4000, CGFLOAT_MAX);
                [texts[i] setFrameSize:NSMakeSize(4000, NSHeight(texts[i].frame))];
                scrolls[i].hasHorizontalScroller = YES;
            }
            [window layoutIfNeeded];
            [scrolls[0].contentView scrollToPoint:NSMakePoint(40, scrolls[0].contentView.bounds.origin.y)];
            [scrolls[1].contentView scrollToPoint:NSMakePoint(120, scrolls[1].contentView.bounds.origin.y)];
            CGFloat left0 = Left(scrolls[0]), left1 = Left(scrolls[1]);
            [doc switchSplitViews:nil];
            [window layoutIfNeeded];
            Check(Near(Left(scrolls[0]), left0) && Near(Left(scrolls[1]), left1),
                  [NSString stringWithFormat:@"%@: each part keeps how far it was scrolled sideways (%.1f, %.1f of %.1f, %.1f)", kind,
                   Left(scrolls[0]), Left(scrolls[1]), left0, left1]);
            [doc switchSplitViews:nil];
            [window layoutIfNeeded];
            Check(NSEqualPoints(scrolls[0].contentView.bounds.origin, NSMakePoint(40, scrolls[0].contentView.bounds.origin.y)) &&
                  Near(scrolls[1].contentView.bounds.origin.x, 120),
                  [NSString stringWithFormat:@"%@: and swapped back, each part is where it was sideways (%.1f, %.1f)", kind,
                   scrolls[0].contentView.bounds.origin.x, scrolls[1].contentView.bounds.origin.x]);

            // A source that is not split changes between two views of its text, each as it was hidden.
            [scrolls[1] removeFromSuperview];
            [split adjustSubviews];
            // Still marked as split with one part, as while the split is taken apart: nothing changes.
            NSUInteger before = Top(texts[0]);
            int changesBefore = doc.sourceStatusBar.changes;
            [doc switchSplitViews:nil];
            Check(split.subviews.count == 1 && Top(texts[0]) == before && doc.sourceStatusBar.changes == changesBefore,
                  [kind stringByAppendingString:@": a source marked as split with one part stays as it is"]);
            doc->windowIsSplit = NO; doc->textView = texts[0];
            [window makeFirstResponder:texts[0]];
            [window layoutIfNeeded];
            NSTextView *t = texts[0]; NSScrollView *s0 = scrolls[0];
            // Wider than the window, as a text with long lines, so that it scrolls sideways.
            t.minSize = NSMakeSize(4000, 0);
            [t setFrameSize:NSMakeSize(4000, NSHeight(t.frame))];
            [t scrollPoint:NSMakePoint(0, 1700)];
            [s0.contentView scrollToPoint:NSMakePoint(40, s0.contentView.bounds.origin.y)];
            [t setSelectedRange:NSMakeRange(1500, 4)];
            CGFloat offA = 0, offB = 0, off = 0;
            NSUInteger topA = [TSPreviewSplitDivider topCharacterOfTextView:t offset:&offA];
            CGFloat leftA = Left(s0);
            int changes = doc.sourceStatusBar.changes;
            [doc switchSplitViews:nil];
            NSUInteger now = [TSPreviewSplitDivider topCharacterOfTextView:t offset:&off];
            Check(now == topA && fabs(off - offA) < 0.5 && Near(Left(s0), leftA) && NSEqualRanges(t.selectedRange, NSMakeRange(1500, 4)) &&
                  window.firstResponder == t && doc.sourceStatusBar.changes == changes + 1 && split.subviews.count == 1,
                  [NSString stringWithFormat:@"%@, not split: the first swap starts the other view from what is shown (%lu of %lu)", kind, (unsigned long)now, (unsigned long)topA]);
            // The other view goes elsewhere.
            [t scrollPoint:NSMakePoint(0, 6100)];
            [s0.contentView scrollToPoint:NSMakePoint(120, s0.contentView.bounds.origin.y)];
            [t setSelectedRanges:@[[NSValue valueWithRange:NSMakeRange(9000, 11)], [NSValue valueWithRange:NSMakeRange(9100, 3)]]];
            NSUInteger topB = [TSPreviewSplitDivider topCharacterOfTextView:t offset:&offB];
            CGFloat leftB = Left(s0);
            NSArray *selectionB = t.selectedRanges;
            Check(topB != topA && ! Near(leftA, leftB), [kind stringByAppendingString:@", not split: fixture: the other view shows another place"]);
            for (int round = 0; round < 3; round++) {
                [doc switchSplitViews:nil];
                now = [TSPreviewSplitDivider topCharacterOfTextView:t offset:&off];
                Check(now == topA && fabs(off - offA) < 0.5 && Near(Left(s0), leftA) && NSEqualRanges(t.selectedRange, NSMakeRange(1500, 4)) &&
                      t.selectedRanges.count == 1 && window.firstResponder == t,
                      [NSString stringWithFormat:@"%@, not split, round %d: the first view comes back as it was hidden (%lu %.1f %.1f of %lu %.1f %.1f)", kind, round,
                       (unsigned long)now, off, Left(s0), (unsigned long)topA, offA, leftA]);
                [doc switchSplitViews:nil];
                now = [TSPreviewSplitDivider topCharacterOfTextView:t offset:&off];
                Check(now == topB && fabs(off - offB) < 0.5 && Near(Left(s0), leftB) && [t.selectedRanges isEqualToArray:selectionB] && window.firstResponder == t,
                      [NSString stringWithFormat:@"%@, not split, round %d: the other view comes back as it was hidden (%lu of %lu)", kind, round, (unsigned long)now, (unsigned long)topB]);
            }
            // Lines added above the hidden view and its selection, typed in the view shown: it shows the
            // same line and selection.
            [storage replaceCharactersInRange:NSMakeRange(10, 0) withString:@"An added line.\n"];
            NSUInteger added = 15;
            NSUInteger hiddenTopB = Top(t); NSArray *hiddenSelectionB = t.selectedRanges;
            [doc switchSplitViews:nil];
            now = [TSPreviewSplitDivider topCharacterOfTextView:t offset:&off];
            Check(now == topA + added && fabs(off - offA) < 0.5 && NSEqualRanges(t.selectedRange, NSMakeRange(1500 + added, 4)),
                  [NSString stringWithFormat:@"%@, not split: lines added above move the hidden view along (%lu of %lu, %@)", kind,
                   (unsigned long)now, (unsigned long)(topA + added), NSStringFromRange(t.selectedRange)]);
            // Lines taken away after both views leave the hidden one as it was.
            [storage replaceCharactersInRange:NSMakeRange(storage.length - 200, 100) withString:@""];
            NSUInteger hiddenTopA = Top(t);
            [doc switchSplitViews:nil];
            Check(Top(t) == hiddenTopB && [t.selectedRanges isEqualToArray:hiddenSelectionB],
                  [NSString stringWithFormat:@"%@, not split: text taken away after the hidden view leaves it as it was (%lu of %lu)", kind,
                   (unsigned long)Top(t), (unsigned long)hiddenTopB]);
            // The text at the top of the hidden view taken away: it shows the line where that text was.
            NSUInteger cut = hiddenTopA > 30 ? hiddenTopA - 30 : 0;
            [storage replaceCharactersInRange:NSMakeRange(cut, 60) withString:@""];
            [doc switchSplitViews:nil];
            now = Top(t);
            NSRect cutLine = [t.layoutManager lineFragmentRectForGlyphAtIndex:[t.layoutManager glyphIndexForCharacterAtIndex:cut] effectiveRange:NULL];
            NSRect topLine = [t.layoutManager lineFragmentRectForGlyphAtIndex:[t.layoutManager glyphIndexForCharacterAtIndex:now] effectiveRange:NULL];
            Check(NSMinY(topLine) == NSMinY(cutLine) && NSMaxRange(t.selectedRange) <= storage.length,
                  [NSString stringWithFormat:@"%@, not split: text taken away at the top of the hidden view, it shows the line where it was (%lu, %.1f of %.1f)", kind,
                   (unsigned long)now, NSMinY(topLine), NSMinY(cutLine)]);
            [doc switchSplitViews:nil];
            // Replacements made together far before and far after the hidden view, as by Replace All, and the
            // whole text read again, as after Revert or a change made elsewhere: the edit reported runs from the
            // first change to the last, over the hidden view, which is found again by the text around it.
            {   // Text added where the hidden selection starts goes before it; a line end taken away just before
                // it and put back, as by Undo, leaves it as it was; text added at the end of the text where
                // the hidden insertion point is goes before it.
                NSArray *keptSelection = t.selectedRanges;
                NSUInteger start = t.selectedRange.location;
                [doc switchSplitViews:nil];
                [storage replaceCharactersInRange:NSMakeRange(start, 0) withString:@"new\n"];
                [storage replaceCharactersInRange:NSMakeRange(start - 1, 1) withString:@""];
                [storage replaceCharactersInRange:NSMakeRange(start - 1, 0) withString:@"\n"];
                [doc switchSplitViews:nil];
                NSMutableArray *expected = [NSMutableArray array];
                for (NSValue *v in keptSelection)
                    [expected addObject:[NSValue valueWithRange:NSMakeRange(v.rangeValue.location + 4, v.rangeValue.length)]];
                Check([t.selectedRanges isEqualToArray:expected],
                      [NSString stringWithFormat:@"%@, not split: text added where the hidden selection starts goes before it (%@ of %@)", kind, t.selectedRanges, expected]);
                [storage replaceCharactersInRange:NSMakeRange(start, 4) withString:@""];
                [t setSelectedRange:NSMakeRange(storage.length, 0)];
                [doc switchSplitViews:nil];
                [storage replaceCharactersInRange:NSMakeRange(storage.length, 0) withString:@"more"];
                [doc switchSplitViews:nil];
                Check(NSEqualRanges(t.selectedRange, NSMakeRange(storage.length, 0)),
                      [NSString stringWithFormat:@"%@, not split: text added at the end goes before the hidden insertion point there (%@)", kind, NSStringFromRange(t.selectedRange)]);
                [storage replaceCharactersInRange:NSMakeRange(storage.length - 4, 4) withString:@""];
            }
            {   // Of the places with the text around it, the nearest to where it was; text around it changed
                // while it was hidden is noted again.
                NSString *text = @"0123456789 the same words here | the same words here | the same words here 0123456789";
                NSUInteger second = [text rangeOfString:@"| the same"].location + 2;
                Check(TSSourceFindPlace(text, NSMakeRange(0, text.length), 0, second + 1, @"", @"the same words") == second &&
                      TSSourceFindPlace(text, NSMakeRange(0, text.length), 0, second - 1, @"", @"the same words") == second,
                      @"not split: of the places with the text around it, the nearest is taken");
                NSUInteger keptTop = Top(t);
                [doc switchSplitViews:nil];
                // Letters near it on both sides, not line ends, so the lines stay as they are.
                for (NSNumber *near in @[@(keptTop - 12), @(keptTop + 12)]) {
                    NSUInteger at = near.unsignedIntegerValue;
                    while ([storage.string characterAtIndex:at] == '\n') at++;
                    [storage replaceCharactersInRange:NSMakeRange(at, 1) withString:@"#"];
                }
                NSMutableString *read = [storage.string mutableCopy];
                [read replaceCharactersInRange:NSMakeRange(read.length - 60, 4) withString:@"wxyz"];
                [[storage mutableString] setString:read];
                [doc switchSplitViews:nil];
                Check(Top(t) == keptTop, [NSString stringWithFormat:@"%@, not split: the text around the hidden view, changed while it was hidden, is noted again (%lu of %lu)", kind,
                      (unsigned long)Top(t), (unsigned long)keptTop]);
            }
            for (int kindOfEdit = 0; kindOfEdit < 4; kindOfEdit++) {
                NSUInteger keptTop = Top(t); NSArray *keptSelection = t.selectedRanges;
                [doc switchSplitViews:nil];
                NSInteger shift = (kindOfEdit == 1 || kindOfEdit == 3) ? 3 : 0;
                if (kindOfEdit < 2) {
                    [storage beginEditing];
                    [storage replaceCharactersInRange:NSMakeRange(storage.length - 60, 4) withString:@"WXYZ"];
                    [storage replaceCharactersInRange:NSMakeRange(20, 4) withString:shift ? @"ABCDEFG" : @"ABCD"];
                    [storage endEditing];
                } else {
                    NSMutableString *read = [storage.string mutableCopy];
                    [read replaceCharactersInRange:NSMakeRange(read.length - 60, 4) withString:@"wxyz"];
                    if (shift) [read insertString:@"New" atIndex:5];
                    [[storage mutableString] setString:read];
                }
                [doc switchSplitViews:nil];
                NSMutableArray *expected = [NSMutableArray array];
                for (NSValue *v in keptSelection)
                    [expected addObject:[NSValue valueWithRange:NSMakeRange(v.rangeValue.location + shift, v.rangeValue.length)]];
                Check(Top(t) == keptTop + shift && [t.selectedRanges isEqualToArray:expected],
                      [NSString stringWithFormat:@"%@, not split: %@ keeps the hidden view at its text (%lu of %lu, %@ of %@)", kind,
                       @[@"Replace All", @"Replace All changing lengths before it", @"the text read again", @"the text read again with text added before it"][kindOfEdit],
                       (unsigned long)Top(t), (unsigned long)(keptTop + shift), t.selectedRanges, expected]);
            }
            [doc switchSplitViews:nil];
            // Another text, as after Revert: the next swap starts again from what is shown.
            NSTextStorage *other = [[NSTextStorage alloc] initWithString:storage.string];
            [t.layoutManager replaceTextStorage:other];
            [t scrollPoint:NSMakePoint(0, 300)];
            [t setSelectedRange:NSMakeRange(700, 2)];
            NSUInteger topC = [TSPreviewSplitDivider topCharacterOfTextView:t offset:NULL];
            [doc switchSplitViews:nil];
            Check([TSPreviewSplitDivider topCharacterOfTextView:t offset:NULL] == topC && NSEqualRanges(t.selectedRange, NSMakeRange(700, 2)),
                  [kind stringByAppendingString:@", not split: with another text the other view starts again from what is shown"]);
            [window close];
        }
        {   // A long text, laid out where it is shown, as TSTextView does: swapping parts far into it lays out
            // only what they show, not the text before it, and takes no time to speak of.
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 700) styleMask:NSWindowStyleMaskTitled
                                                             backing:NSBackingStoreBuffered defer:NO];
            window.releasedWhenClosed = NO;
            NSSplitView *split = [[NSSplitView alloc] initWithFrame:window.contentView.bounds];
            split.vertical = YES;
            [window.contentView addSubview:split];
            NSTextStorage *storage = [NSTextStorage new];
            NSMutableString *string = [NSMutableString string];
            for (int i = 0; i < 100000; i++) [string appendFormat:@"Line %d of a long source, with words enough to be wrapped in a narrow part.\n", i];
            [storage replaceCharactersInRange:NSMakeRange(0, 0) withString:string];
            NSScrollView *scrolls[2]; NSTextView *texts[2];
            for (int i = 0; i < 2; i++) {
                NSScrollView *scroll = [NSTextView scrollableTextView];
                scroll.frame = split.bounds;
                NSTextView *text = scroll.documentView;
                text.layoutManager.allowsNonContiguousLayout = YES;
                [text.layoutManager replaceTextStorage:storage];
                [split addSubview:scroll];
                scrolls[i] = scroll; texts[i] = text;
            }
            [split adjustSubviews];
            [split setPosition:250 ofDividerAtIndex:0];
            [window layoutIfNeeded];
            [texts[0] scrollRangeToVisible:NSMakeRange(storage.length - 10, 0)];
            [texts[1] scrollRangeToVisible:NSMakeRange(storage.length / 2, 0)];
            [window makeFirstResponder:texts[0]];
            TSDocument *doc = [TSDocument new];
            doc->scrollView = scrolls[0]; doc->scrollView2 = scrolls[1];
            doc->textView1 = texts[0]; doc->textView2 = texts[1]; doc->textView = texts[0];
            doc->splitView = split; doc->windowIsSplit = YES;
            doc.sourceStatusBar = [FakeStatusBar new];
            doc.uncolored = [NSMutableArray array];
            NSUInteger before0 = texts[0].layoutManager.firstUnlaidCharacterIndex, before1 = texts[1].layoutManager.firstUnlaidCharacterIndex;
            NSPoint origin0 = scrolls[0].contentView.bounds.origin, origin1 = scrolls[1].contentView.bounds.origin;
            NSUInteger top0 = Top(texts[0]), top1 = Top(texts[1]);
            NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
            [doc switchSplitViews:nil];
            [window layoutIfNeeded];
            Check(Top(texts[0]) == top0 && Top(texts[1]) == top1 && Near(scrolls[0].contentView.bounds.origin.y, origin0.y) &&
                  Near(scrolls[1].contentView.bounds.origin.y, origin1.y),
                  [NSString stringWithFormat:@"a long text side by side: each part shows the very same place in the other place (%lu %lu of %lu %lu)",
                   (unsigned long)Top(texts[0]), (unsigned long)Top(texts[1]), (unsigned long)top0, (unsigned long)top1]);
            [doc switchSplitViews:nil];
            [window layoutIfNeeded];
            NSTimeInterval spent = NSProcessInfo.processInfo.systemUptime - start;
            Check(Top(texts[0]) == top0 && Top(texts[1]) == top1 && NSEqualPoints(scrolls[0].contentView.bounds.origin, origin0) &&
                  NSEqualPoints(scrolls[1].contentView.bounds.origin, origin1),
                  [NSString stringWithFormat:@"a long text side by side: swapped there and back, each part shows the very same place (%lu %lu of %lu %lu)",
                   (unsigned long)Top(texts[0]), (unsigned long)Top(texts[1]), (unsigned long)top0, (unsigned long)top1]);
            NSUInteger after0 = texts[0].layoutManager.firstUnlaidCharacterIndex, after1 = texts[1].layoutManager.firstUnlaidCharacterIndex;
            Check(after0 < storage.length / 4 && after1 < storage.length / 4,
                  [NSString stringWithFormat:@"a long text: the text before what the parts show is not laid out (%lu, %lu of %lu; before %lu, %lu)",
                   (unsigned long)after0, (unsigned long)after1, (unsigned long)storage.length, (unsigned long)before0, (unsigned long)before1]);
            Check(spent < 0.5, [NSString stringWithFormat:@"a long text: swapping there and back takes %.3f seconds", spent]);
            [window close];
        }
        if (failures) return 1;
        printf("PASS: %d checks\n", checks);
    }
    return 0;
}
'''
program = program.replace('SEEN_FUNCTION', seen).replace('METHOD', method)
if not args.mutation:
    verify_embedded(program, fragments)

with tempfile.TemporaryDirectory(prefix='texshop-source-swap-views-') as tmp:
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
                            env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp) + '/'})
    print(result.stdout, end='')
    if args.mutation and require_failed_check(args.mutation, result) or not args.mutation and result.returncode:
        print(result.stderr[-2000:], end='')
        failures.append('probe')

if args.mutation:
    if not failures:
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}')
elif failures:
    sys.exit('FAIL')
else:
    print('PASS run-source-swap-views')
