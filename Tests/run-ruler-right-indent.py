#!/usr/bin/env python3
"""Moving the right indent marker of the ruler sets the right indent of the whole source.

The production -[TSTextView rulerView:didMoveMarker:] and the two methods it
uses are compiled unchanged onto a small text view, which is put in an off-screen
window with a horizontal ruler. A marker of the ruler is moved as a drag moves
it, and AppKit's rulerView:didMoveMarker: is sent. The text view does not tell
the markers apart by AppKit's names for them; the check finds them only to move
them. Moving the right indent marker must give every paragraph the new right
indent, in rich text (where AppKit changes only the paragraphs being edited)
and in plain text as the source is; a single Undo must bring back every
paragraph as it was, and the selection must stay. The marker is moved as a
drag moves it: AppKit is asked whether it may move and where it goes before it
is told that it has moved, within one event. Moving the left indent, the
first line indent or a tab stop must change only what AppKit changes.
--mutation applies a known defect; the check must then fail.
"""
from pathlib import Path
import argparse, os, re, subprocess, tempfile

TEXT_VIEW = 'Sources/Editor/TSTextView.m'
MUTATIONS = {
    'always-spread': ('    if (newTailIndent != tailIndent)\n', '    if (YES)\n'),
    'never-spread': ('    if (newTailIndent != tailIndent)\n', '    if (NO)\n'),
    'end-typing-default': ('        if (!style && length > 0)\n', '        if (NO)\n'),
    'no-undo-registration': ('    if (!needed || ![self shouldChangeTextInRange: all replacementString: nil])\n', '    if (!needed)\n'),
    'first-paragraph-only': ('    NSRange all = NSMakeRange(0, [storage length]);\n', '    NSRange all = [[storage string] paragraphRangeForRange: NSMakeRange(0, 0)];\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / TEXT_VIEW).read_text(encoding='latin1')
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    assert source.count(old) == 1, args.mutation
    source = source.replace(old, new)
assert '@"NSTailIndentRulerMarkerTag"' not in source, 'the text view does not use AppKit\'s name for the marker'


def method(signature):
    start = source.index('\n' + signature) + 1
    end = re.compile(r'\n\}\n').search(source, start)
    return source[start:end.end()]


methods = '\n'.join(method(s) for s in (
    '- (void)rulerView: (NSRulerView*)aRulerView didMoveMarker: (NSRulerMarker*)aMarker',
    '- (CGFloat)tailIndentOfParagraphsBeingEdited',
    '- (void)setTailIndentOfAllParagraphs: (CGFloat)tailIndent'))

program = r'''
#import <Cocoa/Cocoa.h>
static int failures;
static void Check(BOOL ok, NSString *name) { if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }
@interface TSTextView : NSTextView
- (CGFloat)tailIndentOfParagraphsBeingEdited;
- (void)setTailIndentOfAllParagraphs:(CGFloat)tailIndent;
@end
@implementation TSTextView
@@METHODS@@
@end

static NSArray<NSNumber *> *Values(NSTextView *view, SEL property) {
    NSMutableArray *values = [NSMutableArray array];
    NSString *text = view.string;
    NSParagraphStyle *fallback = view.defaultParagraphStyle ?: NSParagraphStyle.defaultParagraphStyle;
    for (NSUInteger i = 0; i < text.length; i = NSMaxRange([text paragraphRangeForRange:NSMakeRange(i, 0)])) {
        NSParagraphStyle *style = [view.textStorage attribute:NSParagraphStyleAttributeName atIndex:i effectiveRange:NULL] ?: fallback;
        [values addObject:[style valueForKey:NSStringFromSelector(property)]];
    }
    return values;
}
// The paragraph style of each character; without one, a character has the default.
static NSArray *Styles(NSTextView *view) {
    NSMutableArray *styles = [NSMutableArray array];
    NSParagraphStyle *fallback = view.defaultParagraphStyle ?: NSParagraphStyle.defaultParagraphStyle;
    for (NSUInteger i = 0; i < view.string.length; i++)
        [styles addObject:[[view.textStorage attribute:NSParagraphStyleAttributeName atIndex:i effectiveRange:NULL] ?: fallback copy]];
    return styles;
}
// The marker AppKit shows for `kind`, found only to move it.
static NSRulerMarker *FindMarker(NSRulerView *ruler, NSString *kind) {
    for (NSRulerMarker *marker in ruler.markers) {
        id object = marker.representedObject;
        if ([kind isEqual:@"tab"] ? [object isKindOfClass:NSTextTab.class] : [object isEqual:kind]) return marker;
    }
    return nil;
}
static id MakeView(Class cls, BOOL rich) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, 500, 300)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 500, 300)];
    NSTextView *view = [[cls alloc] initWithFrame:NSMakeRect(0, 0, 480, 300)];
    view.richText = rich; view.allowsUndo = YES; view.usesRuler = YES;
    scroll.documentView = view; scroll.hasHorizontalRuler = YES; window.contentView = scroll; scroll.rulersVisible = YES;
    view.string = @"first paragraph\nsecond paragraph\nthird paragraph\n";
    // In rich text the paragraphs start with different right indents.
    if (rich) {
        NSMutableParagraphStyle *narrow = [NSParagraphStyle.defaultParagraphStyle mutableCopy];
        narrow.tailIndent = -40;
        [view.textStorage addAttribute:NSParagraphStyleAttributeName value:narrow range:NSMakeRange(33, 16)];
    }
    [window makeFirstResponder:view];
    return view;
}
static void Move(NSTextView *view, NSString *kind, CGFloat by) {
    [view updateRuler];
    NSRulerView *ruler = view.enclosingScrollView.horizontalRulerView;
    NSRulerMarker *marker = FindMarker(ruler, kind);
    if (!marker) { printf("ERROR no %s marker\n", kind.UTF8String); exit(2); }
    // As a drag does: AppKit asks whether the marker may move, where it goes,
    // and tells that it has moved, all while one event is handled, which is one
    // group for Undo.
    if (![view rulerView:ruler shouldMoveMarker:marker]) { printf("ERROR %s cannot move\n", kind.UTF8String); exit(2); }
    marker.markerLocation = [view rulerView:ruler willMoveMarker:marker toLocation:marker.markerLocation + by];
    [view rulerView:ruler didMoveMarker:marker];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    for (int rich = 0; rich < 2; rich++) {
        NSString *form = rich ? @"rich text" : @"plain text";
        // The right indent marker: every paragraph, one Undo.
        TSTextView *view = MakeView(TSTextView.class, rich);
        view.selectedRange = NSMakeRange(20, 3);
        NSArray *before = Styles(view);
        NSArray *tails = Values(view, @selector(tailIndent));
        Move(view, @"NSTailIndentRulerMarkerTag", -60);
        NSArray *moved = Values(view, @selector(tailIndent));
        Check(moved.count == 3 && [moved[0] doubleValue] != [tails[0] doubleValue] &&
              [[NSSet setWithArray:moved] count] == 1,
              [NSString stringWithFormat:@"the right indent marker sets every paragraph (%@): %@", form, moved]);
        Check(NSEqualRanges(view.selectedRange, NSMakeRange(20, 3)), [NSString stringWithFormat:@"the selection stays (%@)", form]);
        Check(view.undoManager.canUndo, [NSString stringWithFormat:@"the change can be undone (%@)", form]);
        [view.undoManager undo];
        Check([Styles(view) isEqual:before], [NSString stringWithFormat:@"one Undo brings back every paragraph (%@)", form]);
        Check(!view.undoManager.canUndo, [NSString stringWithFormat:@"nothing else is left to undo (%@)", form]);
        [view.undoManager redo];
        Check([Values(view, @selector(tailIndent)) isEqual:moved], [NSString stringWithFormat:@"one Redo sets every paragraph again (%@)", form]);
        [view.undoManager undo];

        // Other markers: only what AppKit changes, the right indent unchanged,
        // also over paragraphs whose right indents differ, or are the same
        // while their left indents differ.
        for (NSString *kind in @[@"NSHeadIndentRulerMarkerTag", @"NSFirstLineHeadIndentRulerMarkerTag", @"tab"])
        for (int shape = 0; shape < (rich ? 5 : 1); shape++)
        for (int by = 30; by >= 0; by -= 30) {
            TSTextView *plain = MakeView(TSTextView.class, rich);
            NSTextView *reference = MakeView(NSTextView.class, rich);
            // 0: inside one paragraph; 1: over paragraphs whose right and left
            // indents differ; 2: whose right indents are the same and left ones
            // differ; 3: whose right indents differ and left ones are the same;
            // 4: after the end, without a paragraph style to type with.
            NSRange selection = shape == 0 ? NSMakeRange(20, 3) : shape == 4 ? NSMakeRange(64, 0) : NSMakeRange(20, 20);
            if (shape) {
                CGFloat tails[] = {-100, shape == 2 ? 200 : 410, shape == 2 ? 200 : -20, -10};
                NSUInteger starts[] = {0, 16, 33, 49};
                for (NSTextView *v in @[plain, reference]) {
                    v.string = @"first paragraph\nsecond paragraph\nthird paragraph\nlast paragraph\n";
                    for (int k = 0; k < 4; k++) {
                        NSMutableParagraphStyle *style = [NSParagraphStyle.defaultParagraphStyle mutableCopy];
                        style.headIndent = 10 + (shape >= 3 ? 0 : k); style.firstLineHeadIndent = 30 + (shape >= 3 ? 0 : k); style.tailIndent = tails[k];
                        [v.textStorage addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(starts[k], k < 3 ? starts[k + 1] - starts[k] : v.string.length - starts[k])];
                    }
                }
            }
            plain.selectedRange = reference.selectedRange = selection;
            if (shape == 4)
                for (NSTextView *v in @[plain, reference]) {
                    NSMutableDictionary *typing = [v.typingAttributes mutableCopy];
                    [typing removeObjectForKey:NSParagraphStyleAttributeName];
                    v.typingAttributes = typing;
                }
            Move(plain, kind, by);
            // AppKit alone, in a plain NSTextView.
            Move(reference, kind, by);
            Check([Values(plain, @selector(tailIndent)) isEqual:Values(reference, @selector(tailIndent))],
                  [NSString stringWithFormat:@"moving %@ by %d leaves the right indent alone (%@, case %d)", kind, by, form, shape]);
            Check([Styles(plain) isEqual:Styles(reference)],
                  [NSString stringWithFormat:@"moving %@ by %d changes only what AppKit changes (%@, case %d)", kind, by, form, shape]);
            [plain.undoManager undo];
            Check(!plain.undoManager.canUndo, [NSString stringWithFormat:@"moving %@ by %d is one Undo (%@, case %d)", kind, by, form, shape]);
        }
    }
    if (failures) return 1;
    puts("PASS: the right indent marker sets the whole text in plain and rich text with one Undo; the left, first line and tab markers change only what AppKit changes");
}}
'''.replace('@@METHODS@@', methods)
with tempfile.TemporaryDirectory(prefix='texshop-ruler-right-indent-') as td:
    t = Path(td)
    (t / 'ruler.m').write_text(program, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', str(t / 'ruler.m'), '-o', str(t / 'probe')], check=True)
    home = t / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(t / 'probe')], env=dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home)),
                            capture_output=True, text=True, timeout=60)
    print(result.stdout, end='')
    if result.returncode == 2 or (result.returncode and not args.mutation): print(result.stderr[-2000:], end='')
    if args.mutation:
        if result.returncode == 1:
            print(f'mutation {args.mutation} detected'); raise SystemExit(0)
        print(f'FAIL: mutation {args.mutation} not detected'); raise SystemExit(1)
    raise SystemExit(result.returncode)
