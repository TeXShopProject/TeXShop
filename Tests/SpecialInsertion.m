// What the LaTeX Panel, the TeX macros, the Matrix panel and a drop of a file insert (TSSpecialInsertion.m): the
// template read once from the left for #SEL#, #PASTE#, #INS# and the slots of a drop, code unit by code unit; the
// data (the selection, the clipboard, the cells, the names of a file, the source in a PDF) put in as it is; the first
// #INS# as the insertion point (UTF-16); the yen mode on all the text; one change to undo; YES when inserted.
// The drop's template and slots are TSTextView.m's insertionOfDroppedFile:relativePath:, compiled as it is, with the
// rows of Settings › Editor › Dropping Files read from defaults in memory that hold FactoryDefaults.plist (argv[1]).
// No window is shown; the clipboard is the test's own (the real one is never read or written).
#import <Cocoa/Cocoa.h>
#import "TSSpecialInsertion.h"
#import "TSDroppedFileInsertions.h"
#import "MemoryDefaults.h"

static TSMemoryDefaults *TestDefaults;
#define SUD TestDefaults

static int failures = 0, checks = 0;
static void Expect(BOOL ok, NSString *what) {
    checks++;
    if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); }
}

static NSString *Shown(NSString *s) {
    NSMutableString *shown = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c >= 0x20 && c < 0x7f) [shown appendFormat:@"%C", c];
        else if (c == '\n') [shown appendString:@"⏎"];
        else [shown appendFormat:@"\\u%04X", c];
    }
    return shown;
}

static TSSpecialInsertionResult *Expand(TSSpecialInsertionTemplate *t, NSString *selection, NSString *clipboard, NSString *(^filter)(NSString *)) {
    return TSExpandSpecialInsertion(t, selection, clipboard ? ^NSString * { return clipboard; } : nil, filter);
}

static void Case(NSString *what, TSSpecialInsertionTemplate *t, NSString *selection, NSString *clipboard, NSString *text, NSUInteger point) {
    TSSpecialInsertionResult *r = Expand(t, selection, clipboard, nil);
    Expect([r.text isEqual:text] && r.insertionPoint == point,
           [NSString stringWithFormat:@"%@: %@ at %lu, not %@ at %lu", what, Shown(text), (unsigned long)point, Shown(r.text), (unsigned long)r.insertionPoint]);
}

static TSSpecialInsertionTemplate *T(NSString *s) { return [TSSpecialInsertionTemplate templateWithString:s]; }

// A drop: TSTextView.m's own method on a stand-in. Its macros are the items of a Drag & Drop submenu, moved into the
// rows as at launch (TSMoveDragAndDropMacros), so the cases of the macros before keep what they inserted.
@interface DropStub : NSObject
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *macros;
- (TSSpecialInsertionTemplate *)insertionOfDroppedFile:(NSString *)filePath relativePath:(NSString *)relPath;
@end
@implementation DropStub
- (void)setMacros:(NSDictionary<NSString *, NSString *> *)macros
{
    _macros = [macros copy];
    [TestDefaults removeObjectForKey:TSDroppedFileInsertionsKey];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *extension in macros) [items addObject:@{@"name": [@"." stringByAppendingString:extension], @"content": macros[extension]}];
    TSSaveDroppedFileInsertions(TSDroppedFileInsertionsTakingMacros(TSDroppedFileInsertionsInDefaults(TestDefaults), @{@"submenu": @[@{@"name": @"Drag & Drop", @"submenu": items}]}), TestDefaults);
}
@@DROP_SOURCE@@
@end

// A text view with its own undo manager, never in a window.
// Tells whether the target of the last action registered with a handler is still there.
@interface TargetWatchingUndoManager : NSUndoManager
@property (weak) id target;
@property NSUInteger registered;
@end
@implementation TargetWatchingUndoManager
- (void)registerUndoWithTarget:(id)target handler:(void (^)(id))handler {
    self.target = target;
    self.registered++;
    [super registerUndoWithTarget:target handler:handler];
}
@end

@interface UndoTextView : NSTextView
@property (strong) NSUndoManager *ownUndo;
@property BOOL refuse;
@end
@implementation UndoTextView
- (NSUndoManager *)undoManager { return self.ownUndo; }
- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)string { return !self.refuse && [super shouldChangeTextInRange:range replacementString:string]; }
@end

int main(int argc, char **argv) { @autoreleasepool {
    TestDefaults = [TSMemoryDefaults new];
    if (argc > 1) [TestDefaults registerDefaults:[NSDictionary dictionaryWithContentsOfFile:@(argv[1])]];
    // §3.2: the LaTeX Panel and the macros; the marks the template makes, never what the data makes.
    Case(@"A#SEL##INS#Z, x#INS#y selected", T(@"A#SEL##INS#Z"), @"x#INS#y", nil, @"Ax#INS#yZ", 8);
    Case(@"#INS#SEL#, x selected", T(@"#INS#SEL#"), @"x", nil, @"SEL#", 0);
    Case(@"A#IN#SEL#S#Z, nothing selected", T(@"A#IN#SEL#S#Z"), @"", nil, @"A#INS#Z", 7);
    Case(@"A#SEL#\\u0301#INS#Z, x selected", T(@"A#SEL#\u0301#INS#Z"), @"x", nil, @"Ax\u0301Z", 3);
    Case(@"A#INS#B#SEL#C#INS#D#PASTE#", T(@"A#INS#B#SEL#C#INS#D#PASTE#"), @"x#INS#y", @"p#SEL#q", @"ABx#INS#yC#INS#Dp#SEL#q", 1);
    Case(@"no #INS#: the end", T(@"\\alpha"), @"", nil, @"\\alpha", 6);
    Case(@"#SEL# twice", T(@"#SEL#+#SEL#"), @"ab", nil, @"ab+ab", 5);
    Case(@"#SELECTION#-like text is not a mark", T(@"#SEL#S#SEL"), @"x", nil, @"xS#SEL", 6);
    // #PASTE#.
    Case(@"#PASTE#, the clipboard empty", T(@"#PASTE#"), @"", @"", @"", 0);
    Case(@"[#PASTE#], the clipboard empty", T(@"[#PASTE#]"), @"", @"", @"[]", 2);
    Case(@"\\frac{#PASTE#}{#INS#}, a#INS#b", T(@"\\frac{#PASTE#}{#INS#}"), @"", @"a#INS#b", @"\\frac{a#INS#b}{}", 15);
    Case(@"[#PASTE#], #SEL##PASTE# pasted, x selected", T(@"[#PASTE#]"), @"x", @"#SEL##PASTE#", @"[#SEL##PASTE#]", 14);
    Case(@"(#PASTE#), \u2022\u2039a\u203A pasted", T(@"(#PASTE#)"), @"", @"\u2022\u2039a\u203A", @"(\u2022\u2039a\u203A)", 6);
    __block int asked = 0;
    TSSpecialInsertionResult *twice = TSExpandSpecialInsertion(T(@"#PASTE#-#PASTE#"), @"", ^NSString * { asked++; return @"c"; }, nil);
    Expect([twice.text isEqual:@"c-c"] && asked == 1, @"the clipboard is asked once for two #PASTE#");
    asked = 0;
    (void)TSExpandSpecialInsertion(T(@"#SEL#"), @"", ^NSString * { asked++; return @"c"; }, nil);
    Expect(asked == 0, @"the clipboard is not asked without #PASTE#");
    // Marks.
    Case(@"\u2022\u2039A#INS#B\u203A#INS#", T(@"\u2022\u2039A#INS#B\u203A#INS#"), @"", nil, @"\u2022\u2039AB\u203A#INS#", 3);
    Case(@"\\href{#SEL##INS#}{\u2022}, u\u2022v selected", T(@"\\href{#SEL##INS#}{\u2022}"), @"u\u2022v", nil, @"\\href{u\u2022v}{\u2022}", 9);
    Case(@"\\frac{#SEL##INS#}{\u2022\u2039den\u203A}", T(@"\\frac{#SEL##INS#}{\u2022\u2039den\u203A}"), @"", nil, @"\\frac{}{\u2022\u2039den\u203A}", 6);
    // Template pieces next to each other are read as one; data between them, even empty, keeps them apart.
    TSSpecialInsertionTemplate *joined = [[TSSpecialInsertionTemplate alloc] initWithPieces:@[[TSSpecialInsertionPiece templatePiece:@"A#IN"], [TSSpecialInsertionPiece templatePiece:@"S#B"]] slots:nil];
    Case(@"two pieces next to each other", joined, @"", nil, @"AB", 1);
    TSSpecialInsertionTemplate *apart = [[TSSpecialInsertionTemplate alloc] initWithPieces:@[[TSSpecialInsertionPiece templatePiece:@"A#IN"], [TSSpecialInsertionPiece dataPiece:@""], [TSSpecialInsertionPiece templatePiece:@"S#B"]] slots:nil];
    Case(@"empty data between two pieces", apart, @"", nil, @"A#INS#B", 7);
    Expect([apart.description isEqual:@"A#INS#B"], @"the pieces joined as they were posted before");
    Case(@"data alone (a PDF's source)", [TSSpecialInsertionTemplate templateWithData:@"$a#INS#b$"], @"x", nil, @"$a#INS#b$", 9);

    // Drops: TeXShop's own templates and the Drag & Drop macros, the slots read in the same pass.
    DropStub *drop = [DropStub new];
    drop.macros = @{};
    Case(@"a picture #INS#SEL#.png", [drop insertionOfDroppedFile:@"/p/#INS#SEL#.png" relativePath:@"#INS#SEL#.png"], @"", nil, @"\\includegraphics[]{#INS#SEL#.png}\n", 34);
    Case(@"a style file", [drop insertionOfDroppedFile:@"/p/my.sty" relativePath:@"my.sty"], @"", nil, @"\\usepackage{my}\n", 16);
    Case(@"any other file", [drop insertionOfDroppedFile:@"/p/a.tex" relativePath:@"a.tex"], @"", nil, @"\\input{a.tex}\n", 14);
    drop.macros = @{@"png": @"\\includegraphics[#INS#SEL#]{%r}\n"};
    Case(@"\\includegraphics[#INS#SEL#]{%r}, foo.png", [drop insertionOfDroppedFile:@"/p/foo.png" relativePath:@"foo.png"], @"", nil, @"\\includegraphics[SEL#]{foo.png}\n", 17);
    drop.macros = @{@"png": @"\\includegraphics[#INS#]{%r}\n"};
    Case(@"\\includegraphics[#INS#]{%r}", [drop insertionOfDroppedFile:@"/p/foo.png" relativePath:@"foo.png"], @"", nil, @"\\includegraphics[]{foo.png}\n", 17);
    drop.macros = @{@"png": @"\\includegraphics[#%n#]{%r}\n"};
    Case(@"\\includegraphics[#%n#]{%r}, INS.png", [drop insertionOfDroppedFile:@"/p/INS.png" relativePath:@"INS.png"], @"", nil, @"\\includegraphics[#INS#]{INS.png}\n", 33);
    drop.macros = @{@"png": @"A%n\u0301#INS#Z"};
    Case(@"A%n\\u0301#INS#Z, foo.png", [drop insertionOfDroppedFile:@"/p/foo.png" relativePath:@"foo.png"], @"", nil, @"Afoo\u0301Z", 5);
    drop.macros = @{@"png": @"A#SEL#%r#INS#Z"};
    Case(@"A#SEL#%r#INS#Z, x selected, \\u0301a.png", [drop insertionOfDroppedFile:@"/p/\u0301a.png" relativePath:@"\u0301a.png"], @"x", nil, @"Ax\u0301a.pngZ", 8);
    drop.macros = @{@"png": @"%F|%f|%n|%e|%r"};
    Case(@"the five slots, a value with %n in it", [drop insertionOfDroppedFile:@"/p/%n%e.png" relativePath:@"r/%n%e.png"], @"", nil, @"/p/%n%e.png|%n%e.png|%n%e|png|r/%n%e.png", 40);
    drop.macros = @{@"png": @"%n#SEL#"};
    Case(@"a selection with %n in it", [drop insertionOfDroppedFile:@"/p/foo.png" relativePath:@"foo.png"], @"%n", nil, @"foo%n", 5);

    // The rows of Settings › Editor › Dropping Files: a row by its extension, in any case; the Drag & Drop macro of
    // an extension before the row; the macro for any file before the row of other files; a row changed in Settings.
    drop.macros = @{};
    Case(@"FactoryDefaults: a picture in capitals", [drop insertionOfDroppedFile:@"/p/A.PDF" relativePath:@"A.PDF"], @"", nil, @"\\includegraphics[]{A.PDF}\n", 26);
    Case(@"FactoryDefaults: a class", [drop insertionOfDroppedFile:@"/p/my.cls" relativePath:@"my.cls"], @"", nil, @"\\documentclass{my}\n", 19);
    Case(@"FactoryDefaults: a file without an extension", [drop insertionOfDroppedFile:@"/p/README" relativePath:@"README"], @"", nil, @"\\input{README}\n", 15);
    drop.macros = @{@"*": @"%f"};
    Case(@"the macro for any file before the row of other files", [drop insertionOfDroppedFile:@"/p/a.tex" relativePath:@"a.tex"], @"", nil, @"a.tex", 5);
    Case(@"a row before the macro for any file", [drop insertionOfDroppedFile:@"/p/a.bib" relativePath:@"a.bib"], @"", nil, @"\\bibliography{a}\n", 17);
    drop.macros = @{@"bib": @"%e"};
    Case(@"the macro of an extension before its row", [drop insertionOfDroppedFile:@"/p/a.bib" relativePath:@"a.bib"], @"", nil, @"bib", 3);
    drop.macros = @{};
    [TestDefaults setObject:@[@{@"Extensions": @"png JPG", @"Insertion": @"\\img*[c]{%r}\n"}, @{@"Extensions": @"*", @"Insertion": @"%!TEX root = %r\n"}] forKey:TSDroppedFileInsertionsKey];
    Case(@"a row changed in Settings", [drop insertionOfDroppedFile:@"/p/a.jpg" relativePath:@"f/a.jpg"], @"", nil, @"\\img*[c]{f/a.jpg}\n", 18);
    Case(@"a row of other files changed in Settings", [drop insertionOfDroppedFile:@"/p/a.pdf" relativePath:@"a.pdf"], @"", nil, @"%!TEX root = a.pdf\n", 19);
    [TestDefaults removeObjectForKey:TSDroppedFileInsertionsKey];

    // Several files dropped at once: each as it would be alone, one after another, the insertion point at the first #INS#.
    NSString *(^noClipboard)(void) = ^NSString * { return @"never"; };
    TSSpecialInsertionTemplate *one = [drop insertionOfDroppedFile:@"/p/a.sty" relativePath:@"a.sty"];
    Expect(TSJoinedSpecialInsertion(@[one], @"", noClipboard) == one, @"one file dropped: its own insertion");
    Case(@"two style files", TSJoinedSpecialInsertion(@[one, [drop insertionOfDroppedFile:@"/p/b.sty" relativePath:@"b.sty"]], @"", noClipboard), @"", nil, @"\\usepackage{a}\n\\usepackage{b}\n", 30);
    Case(@"a picture, a class and another file", TSJoinedSpecialInsertion(@[[drop insertionOfDroppedFile:@"/p/a.png" relativePath:@"f/a.png"], [drop insertionOfDroppedFile:@"/p/c.cls" relativePath:@"c.cls"], [drop insertionOfDroppedFile:@"/p/d.tex" relativePath:@"d.tex"]], @"", noClipboard), @"", nil, @"\\includegraphics[]{f/a.png}\n\\documentclass{c}\n\\input{d.tex}\n", 60);
    drop.macros = @{@"png": @"\\includegraphics[#INS#]{%r}\n"};
    Case(@"the insertion point at the first file's #INS#", TSJoinedSpecialInsertion(@[[drop insertionOfDroppedFile:@"/p/a.png" relativePath:@"a.png"], [drop insertionOfDroppedFile:@"/p/b.png" relativePath:@"b.png"]], @"", noClipboard), @"", nil, @"\\includegraphics[]{a.png}\n\\includegraphics[]{b.png}\n", 17);
    Case(@"the insertion point at a later file's #INS#", TSJoinedSpecialInsertion(@[[drop insertionOfDroppedFile:@"/p/a.sty" relativePath:@"a.sty"], [drop insertionOfDroppedFile:@"/p/b.png" relativePath:@"b.png"]], @"", noClipboard), @"", nil, @"\\usepackage{a}\n\\includegraphics[]{b.png}\n", 32);
    drop.macros = @{@"png": @"%f#INS#"};
    Case(@"an #INS# last in the first file", TSJoinedSpecialInsertion(@[[drop insertionOfDroppedFile:@"/p/a.png" relativePath:@"a.png"], [drop insertionOfDroppedFile:@"/p/b.sty" relativePath:@"b.sty"]], @"", noClipboard), @"", nil, @"a.png\n\\usepackage{b}\n", 5);
    drop.macros = @{@"*": @"%f"};
    Case(@"a line break between files whose text has none", TSJoinedSpecialInsertion(@[[drop insertionOfDroppedFile:@"/p/a#INS#%n.tex" relativePath:@"a#INS#%n.tex"], [drop insertionOfDroppedFile:@"/p/b.tex" relativePath:@"b.tex"]], @"", noClipboard), @"", nil, @"a#INS#%n.tex\nb.tex", 18);
    drop.macros = @{};
    Case(@"a PDF's source and a file", TSJoinedSpecialInsertion(@[[TSSpecialInsertionTemplate templateWithData:@"$a#INS#b$\n"], [drop insertionOfDroppedFile:@"/p/c.bib" relativePath:@"c.bib"]], @"", noClipboard), @"", nil, @"$a#INS#b$\n\\bibliography{c}\n", 27);
    __block NSUInteger clipboardAsked = 0;
    TSSpecialInsertionTemplate *pastes = TSJoinedSpecialInsertion(@[T(@"#PASTE#"), T(@"[#PASTE#|#SEL#]")], @"s", ^NSString * { clipboardAsked++; return @"p#INS#"; });
    Case(@"the clipboard asked once for all the files", pastes, @"x", @"never", @"p#INS#\n[p#INS#|s]", 17);
    Expect(clipboardAsked == 1, [NSString stringWithFormat:@"the clipboard asked %lu times", (unsigned long)clipboardAsked]);
    TSSpecialInsertionResult *joinedYen = Expand(TSJoinedSpecialInsertion(@[T(@"\\a#INS#"), T(@"\\b")], @"", noClipboard), @"", nil,
                                                 ^NSString *(NSString *s) { return [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\u00A5"]; });
    Expect([joinedYen.text isEqual:@"\u00A5a\n\u00A5b"] && joinedYen.insertionPoint == 2, [@"the yen mode on the files joined: " stringByAppendingString:Shown(joinedYen.text)]);

    // The yen mode: all the text, the insertion point where #INS# is in the text filtered.
    NSString *(^yen)(NSString *) = ^NSString *(NSString *s) { return [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\u00A5"]; };
    TSSpecialInsertionResult *y = Expand(T(@"\\frac{#SEL#}{#INS#}"), @"\\a", nil, yen);
    Expect([y.text isEqual:@"\u00A5frac{\u00A5a}{}"] && y.insertionPoint == 10, [@"the yen mode on all the text: " stringByAppendingString:Shown(y.text)]);
    NSString *(^longer)(NSString *) = ^NSString *(NSString *s) { return [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]; };
    y = Expand(T(@"\\a#INS#\\b"), @"", nil, longer);
    Expect([y.text isEqual:@"\\\\a\\\\b"] && y.insertionPoint == 3, @"the insertion point is placed in the text filtered");

    // What is registered for Undo is there when Undo calls it, and is freed with the action.
    {
        TargetWatchingUndoManager *watching = [TargetWatchingUndoManager new];
        watching.groupsByEvent = NO;
        @autoreleasepool {
            UndoTextView *watched = [[UndoTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
            watched.ownUndo = watching;
            watched.allowsUndo = YES;
            [watching beginUndoGrouping];
            TSInsertSpecialIntoTextView(watched, T(@"x"), nil, nil);
            [watching endUndoGrouping];
        }
        @autoreleasepool {
            Expect(watching.registered == 1 && watching.target != nil, @"the target registered for Undo is still there after the insertion");
            [watching removeAllActions];
        }
        Expect(watching.target == nil, @"the target is freed with the action");
    }

    // Into a text view: one change to undo, the selection replaced, YES when inserted (even nothing).
    UndoTextView *view = [[UndoTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    view.ownUndo = [NSUndoManager new];
    view.ownUndo.groupsByEvent = NO;
    view.allowsUndo = YES;
    view.string = @"0123";
    view.selectedRange = NSMakeRange(1, 2);
    [view.ownUndo beginUndoGrouping];
    BOOL ok = TSInsertSpecialIntoTextView(view, T(@"[#SEL#|#INS#]"), @"LaTeX Panel", nil);
    [view.ownUndo endUndoGrouping];
    Expect(ok && [view.string isEqual:@"0[12|]3"] && view.selectedRange.location == 5 && view.selectedRange.length == 0,
           [NSString stringWithFormat:@"inserted in place of the selection: %@ at %lu", view.string, (unsigned long)view.selectedRange.location]);
    Expect([view.ownUndo.undoActionName isEqual:@"LaTeX Panel"], @"the action is named");
    [view.ownUndo undo];
    Expect([view.string isEqual:@"0123"] && NSEqualRanges(view.selectedRange, NSMakeRange(1, 2)), [NSString stringWithFormat:@"one undo puts it all back: %@ %@", view.string, NSStringFromRange(view.selectedRange)]);
    view.selectedRange = NSMakeRange(4, 0);
    [view.ownUndo beginUndoGrouping];
    Expect(TSInsertSpecialIntoTextView(view, T(@"#SEL#"), nil, nil) && [view.string isEqual:@"0123"], @"nothing inserted is a success");
    [view.ownUndo endUndoGrouping];
    view.refuse = YES;
    [view.ownUndo removeAllActions];
    [view.ownUndo beginUndoGrouping];
    Expect(!TSInsertSpecialIntoTextView(view, T(@"x"), nil, nil) && [view.string isEqual:@"0123"], @"a text view that refuses the change: not inserted");
    [view.ownUndo endUndoGrouping];
    view.selectedRange = NSMakeRange(0, 0);
    if (view.ownUndo.canUndo) [view.ownUndo undo];
    Expect(NSEqualRanges(view.selectedRange, NSMakeRange(0, 0)), @"a change refused leaves nothing to undo");
    view.refuse = NO;
    view.editable = NO;
    [view.ownUndo beginUndoGrouping];
    Expect(!TSInsertSpecialIntoTextView(view, T(@"x"), nil, nil) && [view.string isEqual:@"0123"], @"a text view not editable: not inserted");
    [view.ownUndo endUndoGrouping];

    if (failures) { printf("FAIL: %d of %d checks\n", failures, checks); return 1; }
    printf("PASS: %d checks of the template and its data, the drop slots, the yen mode, undo and success\n", checks);
} return 0; }
