#!/usr/bin/env python3
"""Window > Swap Views in a split source (#83).

The two parts of a split source change places: each part goes to the other place as it is, with the
text at its top, its selection, how far it is scrolled sideways and the size that can be seen of it, so
the divider moves to the other side, one above the other and side by side. The keyboard stays in the part
that has it, so typing goes on where it was, and the part keeps its width along the text, so nothing is
laid out again: a long text laid out only where it is shown comes back to the very same place. Swapping
again gives back the first arrangement. An unsplit source stays as it is, and the document enables the
item only while the source is split.

TSDocument's switchSplitViews: runs unchanged on two scrolling text views over one text in a window
that is never ordered on screen, with the production TSPreviewSplitDivider, which finds and puts back
the text at the top of a part, and TSDocumentWindowGlass, which tells how much of the first part is under
the toolbar of a window whose content runs under it. The combined window's side is checked in run-one-window-switch-views.py.
Nothing is shown on screen and no user settings are read.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

METHOD = '- (void) switchSplitViews: (id)sender'
MUTATIONS = {
    'unsplit-swaps': ('    if (! windowIsSplit || scrollView.superview != splitView || scrollView2.superview != splitView ||\n        splitView.subviews.count != 2)\n        return;\n', ''),
    'parts-stay': ('    [splitView setSubviews: @[second, first]];\n', ''),
    'divider-stays': ('    [splitView setPosition: start + secondSeen + (firstFrame - firstSeen) ofDividerAtIndex: 0];\n', ''),
    'band-counted': ('start + secondSeen + (firstFrame - firstSeen)', 'start + secondSeen'),
    'frames-swapped': ('start + secondSeen + (firstFrame - firstSeen)', 'start + (sideBySide ? NSWidth(second.frame) : NSHeight(second.frame))'),
    'tops-left': ('    [TSPreviewSplitDivider scrollTextView: firstText toCharacter: firstTop offset: firstOffset];\n    [TSPreviewSplitDivider scrollTextView: secondText toCharacter: secondTop offset: secondOffset];\n', ''),
    'left-forgotten': ('    TSSourcePartScrollToSeenLeft(first, firstLeft);\n    TSSourcePartScrollToSeenLeft(second, secondLeft);\n', ''),
    'status-bar-left': ('    [self.sourceStatusBar selectionDidChange];\n}', '}'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
document = source_file(root, 'TSDocument.m').read_text(encoding='latin1')
divider = source_file(root, 'TSPreviewSplitDivider.m').read_text(encoding='latin1')
method = production_method(document, METHOD)
seen = '\n\n'.join(production_method(document, f) for f in (
    'static CGFloat TSSourcePartSeenLength(NSScrollView *part, BOOL sideBySide)',
    'static CGFloat TSSourcePartSeenLeft(NSScrollView *part)',
    'static void TSSourcePartScrollToSeenLeft(NSScrollView *part, CGFloat left)'))
fragments = [('complete method: ' + METHOD, document, method)] + [('complete function: ' + name, document, production_method(document, f)) for name, f in (
    ('TSSourcePartSeenLength', 'static CGFloat TSSourcePartSeenLength(NSScrollView *part, BOOL sideBySide)'),
    ('TSSourcePartSeenLeft', 'static CGFloat TSSourcePartSeenLeft(NSScrollView *part)'),
    ('TSSourcePartScrollToSeenLeft', 'static void TSSourcePartScrollToSeenLeft(NSScrollView *part, CGFloat left)'))]
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    assert method.count(old) == 1, args.mutation
    method = method.replace(old, new, 1)

failures = []
def check(ok, message):
    if not ok:
        failures.append(message)
        print('FAIL:', message)

# The document enables Swap Views only while the source is split, and declares it for the combined window.
validate = production_method(document, '- (BOOL)validateMenuItem:(NSMenuItem *)anItem')
check('\tif ([anItem action] == @selector(switchSplitViews:)) {\n\t\tNSWindow *key = [NSApp keyWindow];\n'
      '\t\treturn windowIsSplit && key != nil && (key == textWindow || key == fullSplitWindow);\n\t}\n' in validate,
      'the document enables Swap Views while the source is split and its window is in front, not the console')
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
@property (strong) NSMutableArray *uncolored;
@end
@implementation TSDocument
- (void)removeCurrentLineColor:(NSTextView *)view { [self.uncolored addObject:view]; }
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

int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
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

            // An unsplit source stays as it is.
            [scrolls[1] removeFromSuperview];
            doc->windowIsSplit = NO; doc->textView = texts[0];
            [window makeFirstResponder:texts[0]];
            int changes = doc.sourceStatusBar.changes;
            NSRange selection = texts[0].selectedRange;
            [doc switchSplitViews:nil];
            Check(doc.sourceStatusBar.changes == changes && window.firstResponder == texts[0] && doc->textView == texts[0] &&
                  NSEqualRanges(texts[0].selectedRange, selection), [kind stringByAppendingString:@": an unsplit source stays as it is"]);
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
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz', *include_args(root),
                    '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'TSPreviewSplitDivider.m'),
                    str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root / 'Sources/Windows/TSDocumentWindowGlass.m'),
                    '-o', str(tmp / 'probe')], check=True)
    home = tmp / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=300,
                            env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp) + '/'})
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
    print('PASS run-source-swap-views')
