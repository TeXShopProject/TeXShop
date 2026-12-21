#!/usr/bin/env python3
"""Settings > Editor > Typing: ⌘← Moves To (LineStartMove).

⌘← (moveToLeftEndOfLine:, and moveToBeginningOfLine:) on the first line as shown of a line moves, as LineStartMove
chooses: 0 (Start of Line), to the start of the line as AppKit does; 1 (End of Indent, Then Start of Line), to the
end of the spaces and tabs that begin the line when the cursor is after them, and to the start of the line
otherwise; 2 (End of Indent and Start of Line in Turn), to the start of the line when the cursor is just after the
spaces and tabs, and to their end otherwise. On the following lines as shown of a wrapped line it moves to the
start of that line as shown, as AppKit does. A fullwidth space is not part of the indent; a line of spaces and tabs
only moves to its start. Shift-⌘← extends the selection the same way. A value that is not one of the three is 0.

The checks:
- the production code of TSTextView.m, run in a real NSTextView of a window that is never shown, with wrapped
  lines, selections, and the setting off and on;
- the Experiment source (ScrapTextView.m) overrides the same four moves the same way;
- the Settings row: its popup button, the action that writes the setting, the refresh, the catalog layout, Search
  Settings, the factory default (0) and its words in all 12 languages.
Mutations of the production source must be noticed."""
from pathlib import Path
import argparse, json, plistlib, re, subprocess, sys, tempfile
from source_tree import source_file

R = Path(__file__).resolve().parents[1]
LANGS = ['Base', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pt-PT', 'pt', 'ro', 'zh_CN']
BEGIN = '#pragma mark ========Start of Line==========\n'
END = '#pragma mark ========Copy with Style==========\n'
MUTATIONS = {
    'stops-inside-indent': ('return (origin > indentEnd) ? indentEnd : NSNotFound;', 'return (origin >= indentEnd) ? indentEnd : NSNotFound;'),
    'fullwidth-space-indents': ("if (c != ' ' && c != '\\t')", "if (c != ' ' && c != '\\t' && c != 0x3000)"),
    'setting-ignored': ('TSLineStartMove move = TSLineStartMoveInDefaults(SUD);', 'TSLineStartMove move = TSLineStartMoveIndentFirst;'),
    'other-values-move': ('    return (move == TSLineStartMoveIndentFirst || move == TSLineStartMoveIndentToggle) ? (TSLineStartMove)move : TSLineStartMoveLineStart;',
                          '    return (move == TSLineStartMoveLineStart) ? TSLineStartMoveLineStart : TSLineStartMoveIndentFirst;'),
    'toggle-as-indent-first': ('    if (move == TSLineStartMoveIndentToggle)\n        return (indentEnd < contentsEnd && origin != indentEnd) ? indentEnd : NSNotFound;\n', ''),
    'toggle-blank-line-stops': ('(indentEnd < contentsEnd && origin != indentEnd)', '(origin != indentEnd)'),
    'toggle-never-returns': ('(indentEnd < contentsEnd && origin != indentEnd)', '(indentEnd < contentsEnd)'),
    'toggle-extend-inside-indent': ('(end >= indentEnd) ? NSMakeRange(indentEnd, end - indentEnd) : NSMakeRange(end, indentEnd - end)', 'NSMakeRange(indentEnd, end - indentEnd)'),
    'wrapped-lines-stop': ('    if (!NSEqualRanges(after, expected))\n        return NSNotFound;\n', ''),
    'blank-line-stops': ('return (origin > indentEnd) ? indentEnd : NSNotFound;', 'return (origin > indentEnd || indentEnd == contentsEnd) ? indentEnd : NSNotFound;'),
    'extend-resets-anchor': ('        for (NSUInteger i = after.location + 1; i < indentEnd; i++)\n            [textView moveForwardAndModifySelection:nil];\n', ''),
    'several-selections-move': ('|| beforeRanges.count != 1)', '|| beforeRanges.count == 0)'),
    'fractions-move': ('|| CFNumberIsFloatType(number))', ')'),
    'booleans-move': ('CFGetTypeID(number) != CFNumberGetTypeID() || ', ''),
    'probe-ignored': ('    if (NSMaxRange(textView.selectedRange) == end) {', '    if (YES) {'),
    'inside-forward-set': ('    } else if (end < indentEnd) {', '    } else if (NO) {'),
    'no-indent-corrected': ('    if (indentEnd == lineStart)\n        return NSNotFound;\n', ''),
    'extend-not-corrected': ('    if (!NSEqualRanges(textView.selectedRange, wanted))\n        [textView setSelectedRange:wanted];\n', ''),
}
failures = []


def check(ok, message):
    print(('PASS: ' if ok else 'FAIL: ') + message)
    if not ok:
        failures.append(message)


def read(path):
    return Path(path).read_text(encoding='utf-8')


def strings(path):
    out = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(path)], capture_output=True, text=True, check=True).stdout
    return json.loads(out)


HARNESS = r'''
#import <Cocoa/Cocoa.h>
// Defaults kept in memory: nothing is read from or written to a defaults domain.
@interface THDefaults : NSUserDefaults
@property (nullable) id value;
@end
@implementation THDefaults
- (id)objectForKey:(NSString *)key { return [key isEqualToString:@"LineStartMove"] ? self.value : nil; }
@end
static THDefaults *THSettings;
#define SUD THSettings
NSString *LineStartMoveKey = @"LineStartMove";
%HEADER%

@interface THTextView : NSTextView
@end
@implementation THTextView
%BLOCK%
@end

static int failed = 0;
static void Check(BOOL ok, NSString *message)
{
    printf("%s: %s\n", ok ? "PASS" : "FAIL", message.UTF8String);
    if (!ok) failed++;
}

static THTextView *View(NSString *text, CGFloat width)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, 400) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    THTextView *view = [[THTextView alloc] initWithFrame:NSMakeRect(0, 0, width, 400)];
    view.font = [NSFont userFixedPitchFontOfSize:12];
    view.textContainer.widthTracksTextView = YES;
    view.textContainerInset = NSZeroSize;
    view.textContainer.lineFragmentPadding = 0;
    view.string = text;
    window.contentView = view;
    [window makeFirstResponder:view];
    [view.layoutManager ensureLayoutForTextContainer:view.textContainer];
    return view;
}

static NSString *Sel(THTextView *view)
{
    NSRange r = view.selectedRange;
    return r.length ? [NSString stringWithFormat:@"%lu-%lu", (unsigned long)r.location, (unsigned long)NSMaxRange(r)]
                    : [NSString stringWithFormat:@"%lu", (unsigned long)r.location];
}

static void Expect(THTextView *view, NSString *expected, NSString *what)
{
    NSString *got = Sel(view);
    Check([got isEqualToString:expected], [NSString stringWithFormat:@"%@: %@ (got %@)", what, expected, got]);
}

// The start of the line as shown that contains index.
static NSUInteger FragmentStart(THTextView *view, NSUInteger index)
{
    NSUInteger glyph = [view.layoutManager glyphIndexForCharacterAtIndex:index];
    NSRange fragment;
    [view.layoutManager lineFragmentRectForGlyphAtIndex:glyph effectiveRange:&fragment];
    return [view.layoutManager characterIndexForGlyphAtIndex:fragment.location];
}

int main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        THSettings = [[THDefaults alloc] initWithSuiteName:@"TeXShop.LineStartMoveHarness.never-written"];
        NSString *line = @"\t  A  B  C";      // indent 0..3, A at 3, end 10
        THTextView *view = View([NSString stringWithFormat:@"%@\nxyz", line], 800);

        // Start of Line (0), no value and other values: AppKit's move.
        THSettings.value = nil;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"no value: ⌘← from the end goes to the start of the line");
        THSettings.value = @3;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"3: ⌘← from the end goes to the start of the line");
        THSettings.value = @"1";
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"a string: ⌘← from the end goes to the start of the line");
        for (id odd in @[@1.7, @2.1, @YES, @1.0]) {
            THSettings.value = odd;
            view.selectedRange = NSMakeRange(10, 0);
            [view moveToLeftEndOfLine:nil];
            Expect(view, @"0", [NSString stringWithFormat:@"%@ (%@): ⌘← from the end goes to the start of the line", odd, [odd class]]);
        }

        // Several selections: AppKit's move for every value.
        NSArray<NSValue *> *several = @[[NSValue valueWithRange:NSMakeRange(5, 1)], [NSValue valueWithRange:NSMakeRange(12, 1)]];
        NSMutableArray<NSString *> *results = [NSMutableArray array];
        for (NSNumber *move in @[@0, @1, @2]) {
            THSettings.value = move;
            for (NSNumber *extend in @[@NO, @YES]) {
                view.selectedRanges = several;
                if (extend.boolValue) [view moveToLeftEndOfLineAndModifySelection:nil]; else [view moveToLeftEndOfLine:nil];
                [results addObject:[NSString stringWithFormat:@"%@ %@", extend, view.selectedRanges]];
            }
        }
        Check([results[0] isEqual:results[2]] && [results[0] isEqual:results[4]] && [results[1] isEqual:results[3]] && [results[1] isEqual:results[5]],
              [NSString stringWithFormat:@"several selections move as AppKit moves them for every value: %@", results]);
        THSettings.value = @0;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"start: ⌘← from the end goes to the start of the line");

        THSettings.value = @1;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"first: ⌘← from the end stops before A");
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"first: ⌘← again goes to the start of the line");
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"first: ⌘← at the start of the line stays");
        view.selectedRange = NSMakeRange(4, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"first: ⌘← just after A stops before A");
        view.selectedRange = NSMakeRange(2, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"first: ⌘← inside the indent goes to the start of the line");
        view.selectedRange = NSMakeRange(3, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"first: ⌘← right before A goes to the start of the line");
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToBeginningOfLine:nil];
        Expect(view, @"3", @"first: moveToBeginningOfLine: stops before A too");
        view.selectedRange = NSMakeRange(5, 3);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"first: ⌘← with a selection after A stops before A");

        // ⌘→ is AppKit's.
        view.selectedRange = NSMakeRange(4, 0);
        [view moveToRightEndOfLine:nil];
        Expect(view, @"10", @"first: ⌘→ goes to the end of the line");

        // The second line, without an indent.
        view.selectedRange = NSMakeRange(13, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"11", @"first: ⌘← on a line without indent goes to its start");

        // Spaces and tabs only; a fullwidth space; an empty line.
        THTextView *blank = View(@"x\n  \t \n\u3000\u3000A\n\nend", 800);
        blank.selectedRange = NSMakeRange(6, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"2", @"first: a line of spaces and tabs only goes to its start");
        blank.selectedRange = NSMakeRange(10, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"7", @"first: a fullwidth space is not an indent");
        blank.selectedRange = NSMakeRange(11, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"11", @"first: an empty line stays");

        // A wrapped line: the first line as shown stops after the indent, the following lines go to their own start.
        NSMutableString *longLine = [NSMutableString stringWithString:@"    "];
        for (int i = 0; i < 40; i++) [longLine appendString:@"word "];
        THTextView *wrapped = View(longLine, 200);
        NSUInteger end = longLine.length;
        NSUInteger lastStart = FragmentStart(wrapped, end - 1);
        NSUInteger secondStart = FragmentStart(wrapped, FragmentStart(wrapped, 0) == 0 ? 40 : 0);
        Check(lastStart > 20 && secondStart > 4, @"the long line wraps into several lines as shown");
        wrapped.selectedRange = NSMakeRange(end - 2, 0);
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu", (unsigned long)lastStart], @"first: ⌘← on the last line as shown goes to its start");
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu", (unsigned long)lastStart], @"first: ⌘← again there stays");
        wrapped.selectedRange = NSMakeRange(secondStart + 3, 0);
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu", (unsigned long)secondStart], @"first: ⌘← on the second line as shown goes to its start");
        wrapped.selectedRange = NSMakeRange(10, 0);
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, @"4", @"first: ⌘← on the first line as shown stops after the indent");

        // Shift-⌘← extends the same way.
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"3-10", @"first: Shift-⌘← from the end selects from A");
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"0-10", @"first: Shift-⌘← again selects from the start of the line");
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"0-10", @"first: Shift-⌘← again keeps the selection");
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        [view moveForwardAndModifySelection:nil];
        Expect(view, @"4-10", @"first: after Shift-⌘←, Shift-→ moves the same end");
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToBeginningOfLineAndModifySelection:nil];
        Expect(view, @"3-10", @"first: moveToBeginningOfLineAndModifySelection: selects from A too");

        // A selection made forward on the line: AppKit moves its start, then keeps moving its end with Shift-→.
        THTextView *forward = View(@"  abc def\nxyz", 800);
        forward.selectedRange = NSMakeRange(6, 0);
        [forward moveRightAndModifySelection:nil];
        [forward moveRightAndModifySelection:nil];
        Expect(forward, @"6-8", @"setup: a selection made forward");
        [forward moveToLeftEndOfLineAndModifySelection:nil];
        Expect(forward, @"2-8", @"first: Shift-⌘← moves its start to the end of the indent");

        // A wrapped line: Shift-⌘← from a following line as shown selects from its start.
        wrapped.selectedRange = NSMakeRange(secondStart + 3, 0);
        [wrapped moveToLeftEndOfLineAndModifySelection:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu-%lu", (unsigned long)secondStart, (unsigned long)secondStart + 3],
               @"first: Shift-⌘← on the second line as shown selects from its start");

        // A selection over two lines: AppKit moves its left end, which is after the indent of the first line.
        THTextView *two = View(@"  abc def\nxyz", 800);
        two.selectedRange = NSMakeRange(6, 0);
        [two moveToEndOfDocumentAndModifySelection:nil];
        Expect(two, @"6-13", @"setup: the selection reaches the end of the second line");
        [two moveToLeftEndOfLineAndModifySelection:nil];
        Expect(two, @"2-13", @"first: Shift-⌘← moves the left end to the end of its indent and keeps the right end");
        [two moveToLeftEndOfLineAndModifySelection:nil];
        Expect(two, @"0-13", @"first: Shift-⌘← again goes to the start of the line");

        THSettings.value = @0;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"0-10", @"start: Shift-⌘← selects from the start of the line");

        // End of Indent and Start of Line in Turn (2).
        THSettings.value = @2;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"turn: ⌘← from the end stops before A");
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"turn: ⌘← again goes to the start of the line");
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"turn: ⌘← at the start of the line goes before A");
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"turn: ⌘← again goes to the start of the line");
        view.selectedRange = NSMakeRange(2, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"turn: ⌘← inside the indent goes before A");
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToBeginningOfLine:nil];
        Expect(view, @"3", @"turn: moveToBeginningOfLine: stops before A too");
        view.selectedRange = NSMakeRange(4, 0);
        [view moveToRightEndOfLine:nil];
        Expect(view, @"10", @"turn: ⌘→ goes to the end of the line");
        view.selectedRange = NSMakeRange(13, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"11", @"turn: ⌘← on a line without indent goes to its start");
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"11", @"turn: ⌘← again there stays");
        blank.selectedRange = NSMakeRange(6, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"2", @"turn: a line of spaces and tabs only goes to its start");
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"2", @"turn: ⌘← again there stays");
        blank.selectedRange = NSMakeRange(10, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"7", @"turn: a fullwidth space is not an indent");
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"7", @"turn: ⌘← again there stays");
        blank.selectedRange = NSMakeRange(11, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"11", @"turn: an empty line stays");
        wrapped.selectedRange = NSMakeRange(end - 2, 0);
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu", (unsigned long)lastStart], @"turn: ⌘← on the last line as shown goes to its start");
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu", (unsigned long)lastStart], @"turn: ⌘← again there stays");
        wrapped.selectedRange = NSMakeRange(10, 0);
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, @"4", @"turn: ⌘← on the first line as shown stops after the indent");
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, @"0", @"turn: ⌘← again goes to the start of the line");
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, @"4", @"turn: ⌘← again goes after the indent");
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"3-10", @"turn: Shift-⌘← from the end selects from A");
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"0-10", @"turn: Shift-⌘← again selects from the start of the line");
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"3-10", @"turn: Shift-⌘← again selects from A");
        view.selectedRange = NSMakeRange(1, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"1-3", @"turn: Shift-⌘← inside the indent selects to A");
        [view moveLeftAndModifySelection:nil];
        Expect(view, @"1-2", @"turn: then Shift-← moves the end that Shift-⌘← moved");
        view.selectedRange = NSMakeRange(1, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        [view moveRightAndModifySelection:nil];
        Expect(view, @"1-4", @"turn: or Shift-→ moves it on");

        // Shift-← after Shift-⌘← moves the end that Shift-⌘← moved, as after AppKit's own Shift-⌘←.
        THTextView *plain = View(@"ABCD\nxyz", 800);
        plain.selectedRange = NSMakeRange(2, 0);
        [plain moveRightAndModifySelection:nil];
        [plain moveRightAndModifySelection:nil];
        [plain moveToLeftEndOfLineAndModifySelection:nil];
        Expect(plain, @"0-4", @"turn: Shift-⌘← on a line without indent selects from its start");
        [plain moveLeftAndModifySelection:nil];
        Expect(plain, @"0-3", @"turn: then Shift-← moves the end, as AppKit does");
        THTextView *four = View(@"    ABCD\nxyz", 800);
        four.selectedRange = NSMakeRange(0, 0);
        [four moveToLeftEndOfLineAndModifySelection:nil];
        Expect(four, @"0-4", @"turn: Shift-⌘← at the start of the line selects the indent");
        [four moveLeftAndModifySelection:nil];
        Expect(four, @"0-3", @"turn: then Shift-← moves the end of the indent back");
        THTextView *forty = View([[@"" stringByPaddingToLength:40 withString:@" " startingAtIndex:0] stringByAppendingString:@"ABCD\nxyz"], 800);
        forty.selectedRange = NSMakeRange(37, 0);
        [forty moveRightAndModifySelection:nil];
        [forty moveRightAndModifySelection:nil];
        [forty moveToLeftEndOfLineAndModifySelection:nil];
        Expect(forty, @"39-40", @"turn: Shift-⌘← from a selection made forward inside the indent selects to its end");
        [forty moveLeftAndModifySelection:nil];
        Expect(forty, @"39", @"turn: then Shift-← moves the end of the indent back");
        forty.selectedRange = NSMakeRange(37, 0);
        [forty moveRightAndModifySelection:nil];
        [forty moveRightAndModifySelection:nil];
        [forty moveToLeftEndOfLineAndModifySelection:nil];
        [forty moveRightAndModifySelection:nil];
        Expect(forty, @"39-41", @"turn: or Shift-→ moves it on");
        two.selectedRange = NSMakeRange(0, 0);
        [two moveToEndOfDocumentAndModifySelection:nil];
        Expect(two, @"0-13", @"setup: the selection runs from the start of the first line");
        [two moveToLeftEndOfLineAndModifySelection:nil];
        Expect(two, @"2-13", @"turn: Shift-⌘← moves the left end after the indent and keeps the right end");

        // A selection made forward in a scroll view: the selection stays in view, and Shift-→ then moves its end.
        // From after the indent with 1 and 2, and inside a long indent with 2.
        NSArray *cases = @[@[@1, @24, @26, @"24-28", @"24-29"], @[@2, @24, @26, @"24-28", @"24-29"], @[@2, @40, @37, @"39-40", @"39-41"]];
        for (NSArray *c in cases) {
            NSNumber *move = c[0];
            THSettings.value = move;
            NSUInteger spaces = [c[1] unsignedIntegerValue], from = [c[2] unsignedIntegerValue];
            NSMutableString *tall = [NSMutableString string];
            for (NSUInteger i = 0; i < spaces; i++) [tall appendString:@" "];
            [tall appendString:@"ABCD"];
            for (int i = 0; i < 600; i++) [tall appendString:@"\n"];
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 640, 300) styleMask:NSWindowStyleMaskBorderless
                                                             backing:NSBackingStoreBuffered defer:YES];
            window.releasedWhenClosed = NO;
            NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 640, 300)];
            THTextView *text = [[THTextView alloc] initWithFrame:NSMakeRect(0, 0, 640, 300)];
            text.font = [NSFont userFixedPitchFontOfSize:12];
            text.verticallyResizable = YES;
            text.autoresizingMask = NSViewWidthSizable;
            text.textContainer.widthTracksTextView = YES;
            scroll.documentView = text;
            scroll.hasVerticalScroller = YES;
            window.contentView = scroll;
            text.string = tall;
            [window makeFirstResponder:text];
            text.maxSize = NSMakeSize(640, 100000);
            [text setFrameSize:NSMakeSize(640, 4600)];
            [text.layoutManager ensureLayoutForTextContainer:text.textContainer];
            text.selectedRange = NSMakeRange(from, 0);
            [text moveRightAndModifySelection:nil];
            [text moveRightAndModifySelection:nil];
            [text scrollPoint:NSZeroPoint];
            Expect(text, [NSString stringWithFormat:@"%lu-%lu", (unsigned long)from, (unsigned long)from + 2], @"setup: two characters selected forward");
            [text moveToLeftEndOfLineAndModifySelection:nil];
            Expect(text, c[3], [NSString stringWithFormat:@"%@, %lu spaces: Shift-⌘← from %lu", move, (unsigned long)spaces, (unsigned long)from]);
            NSRect glyphs = [text.layoutManager boundingRectForGlyphRange:[text.layoutManager glyphRangeForCharacterRange:text.selectedRange actualCharacterRange:NULL]
                                                          inTextContainer:text.textContainer];
            Check(NSHeight(text.frame) > 1000 && NSIntersectsRect(scroll.contentView.documentVisibleRect, glyphs),
                  [NSString stringWithFormat:@"%@ from %lu: the selection stays in view (visible %@, selection %@)", move, (unsigned long)from,
                   NSStringFromRect(scroll.contentView.documentVisibleRect), NSStringFromRect(glyphs)]);
            [text moveRightAndModifySelection:nil];
            Expect(text, c[4], [NSString stringWithFormat:@"%@, %lu spaces: then Shift-→ moves the end", move, (unsigned long)spaces]);
        }
    }
    return failed ? 1 : 0;
}
'''


def run_harness(block, header_code, label):
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / 'harness.m'
        exe = Path(tmp) / 'harness'
        src.write_text(HARNESS.replace('%HEADER%', header_code).replace('%BLOCK%', block), encoding='utf-8')
        built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', str(src), '-o', str(exe)],
                               capture_output=True, text=True)
        if built.returncode:
            print(built.stderr)
            return None, ''
        ran = subprocess.run([str(exe)], capture_output=True, text=True, timeout=120)
        return ran.returncode, ran.stdout + ran.stderr


def production_block(text):
    i = text.find(BEGIN)
    j = text.find(END)
    return text[i + len(BEGIN):j] if 0 <= i < j else None


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--no-mutations', action='store_true')
args = parser.parse_args()

text_view = read(source_file(R, 'TSTextView.m'))
block = production_block(text_view)
check(block is not None, 'TSTextView.m has the Start of Line section')
move_header = read(source_file(R, 'TSLineStartMove.h'))
header_code = (move_header.replace('#import <Foundation/Foundation.h>\n', '').replace('extern NSString *LineStartMoveKey;\n', '')
               .replace('@class NSTextView;\n', ''))
if block is not None:
    code, out = run_harness(block, header_code, 'production')
    print(out, end='')
    check(code == 0, 'the production code moves as described')
    if not args.no_mutations:
        for name, (old, new) in MUTATIONS.items():
            if block.count(old) + header_code.count(old) != 1:
                check(False, f'mutation {name}: the production text is found once')
                continue
            code, out = run_harness(block.replace(old, new), header_code.replace(old, new), name)
            check(code not in (0, None), f'mutation {name} is noticed')

# The four moves of the source and of the Experiment source.
MOVES = [('moveToLeftEndOfLine', 'NO'), ('moveToLeftEndOfLineAndModifySelection', 'YES'),
         ('moveToBeginningOfLine', 'NO'), ('moveToBeginningOfLineAndModifySelection', 'YES')]
scrap = read(source_file(R, 'ScrapTextView.m'))
for name, extending in MOVES:
    method = (f'- (void){name}:(id)sender\n{{\n    TSMoveToStartOfLine(self, {extending}, ^{{ [super {name}:sender]; }});\n}}\n')
    check(text_view.count(method) == 1, f'TSTextView: {name}: goes through TSMoveToStartOfLine')
    check(scrap.count(method) == 1, f'ScrapTextView: {name}: goes through TSMoveToStartOfLine')
header = read(source_file(R, 'TSTextView.h'))
check('void TSMoveToStartOfLine(NSTextView *textView, BOOL extending, void (NS_NOESCAPE ^moveAsAppKit)(void));' in move_header,
      'TSLineStartMove.h declares TSMoveToStartOfLine for the Experiment source')
check('NS_ASSUME_NONNULL_BEGIN' not in header, 'TSTextView.h is not made nonnull in part')
check('#import "TSLineStartMove.h"' in header and '#import "TSLineStartMove.h"' in read(source_file(R, 'TSPreferences.m')),
      'the source and Settings read the setting through TSLineStartMove.h')

# The setting.
globals_m = read(source_file(R, 'globals.m'))
check('NSString *LineStartMoveKey = @"LineStartMove";' in globals_m, 'the key is LineStartMove')
factory = plistlib.loads((R / 'Resources/Defaults/FactoryDefaults.plist').read_bytes())
check(factory.get('LineStartMove') == 0 and type(factory.get('LineStartMove')) is int, 'the factory default is 0 (Start of Line)')
check('LineStartStopsAtIndent' not in factory, 'the factory defaults no longer have LineStartStopsAtIndent')
prefs = read(source_file(R, 'TSPreferences.m'))
check('- (IBAction)lineStartMoveChosen:(NSPopUpButton *)sender\n{\n    [SUD setInteger:sender.selectedTag forKey:LineStartMoveKey];\n}' in prefs,
      'the popup button writes the setting')
show = prefs[prefs.find('- (void)showLineStartMoveFromDefaults:'):]
show = show[:show.find('\n}\n')]
check('NSArray<NSString *> *keys = @[@"catalog.editor.2.3.start", @"catalog.editor.2.3.indent", @"catalog.editor.2.3.toggle"];' in show
      and 'for (NSUInteger i = 0; i < keys.count; i++) {' in show
      and '[popup.menu addItemWithTitle:title action:NULL keyEquivalent:@""].tag = (NSInteger)i;' in show
      and '[popup selectItemWithTag:TSLineStartMoveInDefaults(defaults)];' in show,
      'the popup button lists Start of Line, End of Indent first and In Turn with the tags 0, 1 and 2')
check('TSLineStartMoveLineStart = 0,' in move_header and 'TSLineStartMoveIndentFirst = 1,' in move_header and 'TSLineStartMoveIndentToggle = 2,' in move_header,
      'the tags are the stored values')
make = read(R / 'Sources/Settings/TSSettingsPaneClassification.inc')
check('NSPopUpButton *lineStartMove=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];lineStartMove.identifier=@"settings.line-start-move";'
      'lineStartMove.target=preferences;lineStartMove.action=@selector(lineStartMoveChosen:);preferences.lineStartMovePopup=lineStartMove;'
      'views[@"settings.line-start-move"]=lineStartMove;' in make, 'the popup button is made')
refresh = read(R / 'Sources/Settings/TSSettingsPaneRefresh.inc')
check('    [self showLineStartMoveFromDefaults:defaults];' in refresh, 'the popup button shows the setting')
layout = read(R / 'Sources/Settings/TSSettingsCatalogLayout.inc')
row = ('@{@"id": @"catalog.editor.2.3", @"kind": @"popup", @"title": @"catalog.editor.2.3.title", @"note": @"", '
       '@"unit": @"", @"indent": @0, @"controls": @[@"settings.line-start-move"], @"items": @[]}')
start, stop = layout.find('@{@"id": @"group.editor.2", '), layout.find('@{@"id": @"group.editor.10", ')
typing = layout[start:stop] if 0 <= start < stop else ''
check(row in typing and typing.find('catalog.editor.2.1"') < typing.find(row),
      'the row is in Typing of Editor, after Enclose selected text when typing a bracket')
search = read(R / 'Sources/Settings/TSSettingsSearchCatalog.inc')
for key, weight in (('title', 'Label'), ('start', 'Choice'), ('indent', 'Choice'), ('toggle', 'Choice')):
    check(f'add(TSSettingsCategoryEditor, @"row.catalog.editor.2.3", @"SettingsCategories", @"catalog.editor.2.3.{key}", TSSettingsSearchWeight{weight});' in search,
          f'Search Settings finds the {key}')
for lang in LANGS:
    table = strings(R / f'Resources/Interfaces/{lang}.lproj/SettingsCategories.strings')
    words = [table.get(f'catalog.editor.2.3.{key}', '') for key in ('title', 'start', 'indent', 'toggle')]
    check('⌘←' in words[0] and all(words[1:]) and len(set(words[1:])) == 3 and 'catalog.editor.2.3.note' not in table,
          f'{lang}: the title names ⌘←, and the three choices are there and differ')

print('FAILURES: %d' % len(failures))
sys.exit(1 if failures else 0)
