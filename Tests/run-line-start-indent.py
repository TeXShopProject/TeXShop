#!/usr/bin/env python3
"""Settings > Editor > Typing: ⌘← moves to the end of the indent first (LineStartStopsAtIndent).

With the setting on, ⌘← (moveToLeftEndOfLine:, and moveToBeginningOfLine:) on the first line as shown of a line
moves to the end of the spaces and tabs that begin the line when the cursor is after them, and to the start of the
line otherwise. On the following lines as shown of a wrapped line it moves to the start of that line as shown, as
AppKit does. A fullwidth space is not part of the indent; a line of spaces and tabs only moves to its start.
Shift-⌘← extends the selection the same way and keeps its anchor. With the setting off, nothing changes.

The checks:
- the production code of TSTextView.m, run in a real NSTextView of a window that is never shown, with wrapped
  lines, selections, and the setting off and on;
- the Experiment source (ScrapTextView.m) overrides the same four moves the same way;
- the Settings row: its switch, the action that writes the setting, the refresh, the catalog layout, Search
  Settings, the factory default (off) and its words in all 12 languages.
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
    'setting-ignored': ('if (![SUD boolForKey:LineStartStopsAtIndentKey] || beforeRanges.count != 1)', 'if (beforeRanges.count != 1)'),
    'wrapped-lines-stop': ('    if (!NSEqualRanges(after, expected))\n        return NSNotFound;\n', ''),
    'blank-line-stops': ('return (origin > indentEnd) ? indentEnd : NSNotFound;', 'return (origin > indentEnd || indentEnd == contentsEnd) ? indentEnd : NSNotFound;'),
    'extend-resets-anchor': ('    for (NSUInteger i = after.location; i < indentEnd; i++)\n        [textView moveForwardAndModifySelection:nil];\n', ''),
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
@interface THDefaults : NSObject
@property BOOL on;
- (BOOL)boolForKey:(NSString *)key;
@end
@implementation THDefaults
- (BOOL)boolForKey:(NSString *)key { return [key isEqualToString:@"LineStartStopsAtIndent"] && self.on; }
@end
static THDefaults *THSettings;
#define SUD THSettings
static NSString *LineStartStopsAtIndentKey = @"LineStartStopsAtIndent";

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
        THSettings = [THDefaults new];
        NSString *line = @"\t  A  B  C";      // indent 0..3, A at 3, end 10
        THTextView *view = View([NSString stringWithFormat:@"%@\nxyz", line], 800);

        // Off: AppKit's move.
        THSettings.on = NO;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"off: ⌘← from the end goes to the start of the line");

        THSettings.on = YES;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"on: ⌘← from the end stops before A");
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"on: ⌘← again goes to the start of the line");
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"on: ⌘← at the start of the line stays");
        view.selectedRange = NSMakeRange(4, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"on: ⌘← just after A stops before A");
        view.selectedRange = NSMakeRange(2, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"on: ⌘← inside the indent goes to the start of the line");
        view.selectedRange = NSMakeRange(3, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"0", @"on: ⌘← right before A goes to the start of the line");
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToBeginningOfLine:nil];
        Expect(view, @"3", @"on: moveToBeginningOfLine: stops before A too");
        view.selectedRange = NSMakeRange(5, 3);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"3", @"on: ⌘← with a selection after A stops before A");

        // ⌘→ is AppKit's.
        view.selectedRange = NSMakeRange(4, 0);
        [view moveToRightEndOfLine:nil];
        Expect(view, @"10", @"on: ⌘→ goes to the end of the line");

        // The second line, without an indent.
        view.selectedRange = NSMakeRange(13, 0);
        [view moveToLeftEndOfLine:nil];
        Expect(view, @"11", @"on: ⌘← on a line without indent goes to its start");

        // Spaces and tabs only; a fullwidth space; an empty line.
        THTextView *blank = View(@"x\n  \t \n\u3000\u3000A\n\nend", 800);
        blank.selectedRange = NSMakeRange(6, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"2", @"on: a line of spaces and tabs only goes to its start");
        blank.selectedRange = NSMakeRange(10, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"7", @"on: a fullwidth space is not an indent");
        blank.selectedRange = NSMakeRange(11, 0);
        [blank moveToLeftEndOfLine:nil];
        Expect(blank, @"11", @"on: an empty line stays");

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
        Expect(wrapped, [NSString stringWithFormat:@"%lu", (unsigned long)lastStart], @"on: ⌘← on the last line as shown goes to its start");
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu", (unsigned long)lastStart], @"on: ⌘← again there stays");
        wrapped.selectedRange = NSMakeRange(secondStart + 3, 0);
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu", (unsigned long)secondStart], @"on: ⌘← on the second line as shown goes to its start");
        wrapped.selectedRange = NSMakeRange(10, 0);
        [wrapped moveToLeftEndOfLine:nil];
        Expect(wrapped, @"4", @"on: ⌘← on the first line as shown stops after the indent");

        // Shift-⌘← extends and keeps the anchor.
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"3-10", @"on: Shift-⌘← from the end selects from A");
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"0-10", @"on: Shift-⌘← again selects from the start of the line");
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"0-10", @"on: Shift-⌘← again keeps the selection");
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        [view moveForwardAndModifySelection:nil];
        Expect(view, @"4-10", @"on: after Shift-⌘←, Shift-→ moves the same end");
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToBeginningOfLineAndModifySelection:nil];
        Expect(view, @"3-10", @"on: moveToBeginningOfLineAndModifySelection: selects from A too");

        // A selection made forward on the line: AppKit moves its start, then keeps moving its end with Shift-→.
        THTextView *forward = View(@"  abc def\nxyz", 800);
        forward.selectedRange = NSMakeRange(6, 0);
        [forward moveRightAndModifySelection:nil];
        [forward moveRightAndModifySelection:nil];
        Expect(forward, @"6-8", @"setup: a selection made forward");
        [forward moveToLeftEndOfLineAndModifySelection:nil];
        Expect(forward, @"2-8", @"on: Shift-⌘← moves its start to the end of the indent");

        // A wrapped line: Shift-⌘← from a following line as shown selects from its start.
        wrapped.selectedRange = NSMakeRange(secondStart + 3, 0);
        [wrapped moveToLeftEndOfLineAndModifySelection:nil];
        Expect(wrapped, [NSString stringWithFormat:@"%lu-%lu", (unsigned long)secondStart, (unsigned long)secondStart + 3],
               @"on: Shift-⌘← on the second line as shown selects from its start");

        // A selection over two lines: AppKit moves its left end, which is after the indent of the first line.
        THTextView *two = View(@"  abc def\nxyz", 800);
        two.selectedRange = NSMakeRange(6, 0);
        [two moveToEndOfDocumentAndModifySelection:nil];
        Expect(two, @"6-13", @"setup: the selection reaches the end of the second line");
        [two moveToLeftEndOfLineAndModifySelection:nil];
        Expect(two, @"2-13", @"on: Shift-⌘← moves the left end to the end of its indent and keeps the right end");
        [two moveToLeftEndOfLineAndModifySelection:nil];
        Expect(two, @"0-13", @"on: Shift-⌘← again goes to the start of the line");

        THSettings.on = NO;
        view.selectedRange = NSMakeRange(10, 0);
        [view moveToLeftEndOfLineAndModifySelection:nil];
        Expect(view, @"0-10", @"off: Shift-⌘← selects from the start of the line");
    }
    return failed ? 1 : 0;
}
'''


def run_harness(block, label):
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / 'harness.m'
        exe = Path(tmp) / 'harness'
        src.write_text(HARNESS.replace('%BLOCK%', block), encoding='utf-8')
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
if block is not None:
    code, out = run_harness(block, 'production')
    print(out, end='')
    check(code == 0, 'the production code moves as described')
    if not args.no_mutations:
        for name, (old, new) in MUTATIONS.items():
            if block.count(old) != 1:
                check(False, f'mutation {name}: the production text is found once')
                continue
            code, out = run_harness(block.replace(old, new), name)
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
check('void TSMoveToStartOfLine(NSTextView *textView, BOOL extending, void (NS_NOESCAPE ^moveAsAppKit)(void));' in header,
      'TSTextView.h declares TSMoveToStartOfLine for the Experiment source')

# The setting.
globals_m = read(source_file(R, 'globals.m'))
check('NSString *LineStartStopsAtIndentKey = @"LineStartStopsAtIndent";' in globals_m, 'the key is LineStartStopsAtIndent')
factory = plistlib.loads((R / 'Resources/Defaults/FactoryDefaults.plist').read_bytes())
check(factory.get('LineStartStopsAtIndent') is False, 'the factory default is off')
prefs = read(source_file(R, 'TSPreferences.m'))
check('- (IBAction)lineStartStopsAtIndentChanged:(NSButton *)sender\n{\n    [SUD setBool:sender.state == NSControlStateValueOn forKey:LineStartStopsAtIndentKey];\n}' in prefs,
      'the switch writes the setting')
make = read(R / 'Sources/Settings/TSSettingsPaneClassification.inc')
check('NSButton *lineStartIndent=[NSButton checkboxWithTitle:@"" target:preferences action:@selector(lineStartStopsAtIndentChanged:)];'
      'lineStartIndent.identifier=@"settings.line-start-indent";preferences.lineStartStopsAtIndentButton=lineStartIndent;'
      'views[@"settings.line-start-indent"]=lineStartIndent;' in make, 'the switch is made')
refresh = read(R / 'Sources/Settings/TSSettingsPaneRefresh.inc')
check('self.lineStartStopsAtIndentButton.state = [defaults boolForKey:LineStartStopsAtIndentKey] ? NSControlStateValueOn : NSControlStateValueOff;' in refresh,
      'the switch shows the setting')
layout = read(R / 'Sources/Settings/TSSettingsCatalogLayout.inc')
row = ('@{@"id": @"catalog.editor.2.3", @"kind": @"switch", @"title": @"catalog.editor.2.3.title", @"note": @"catalog.editor.2.3.note", '
       '@"unit": @"", @"indent": @0, @"controls": @[@"settings.line-start-indent"], @"items": @[]}')
start, stop = layout.find('@{@"id": @"group.editor.2", '), layout.find('@{@"id": @"group.editor.10", ')
typing = layout[start:stop] if 0 <= start < stop else ''
check(row in typing and typing.find('catalog.editor.2.1"') < typing.find(row),
      'the row is in Typing of Editor, after Enclose selected text when typing a bracket')
search = read(R / 'Sources/Settings/TSSettingsSearchCatalog.inc')
for key, weight in (('title', 'Label'), ('note', 'Description')):
    check(f'add(TSSettingsCategoryEditor, @"row.catalog.editor.2.3", @"SettingsCategories", @"catalog.editor.2.3.{key}", TSSettingsSearchWeight{weight});' in search,
          f'Search Settings finds the {key}')
for lang in LANGS:
    table = strings(R / f'Resources/Interfaces/{lang}.lproj/SettingsCategories.strings')
    title, note = table.get('catalog.editor.2.3.title', ''), table.get('catalog.editor.2.3.note', '')
    check('⌘←' in title and '⌘←' in note, f'{lang}: the title and the note name ⌘←')

print('FAILURES: %d' % len(failures))
sys.exit(1 if failures else 0)
