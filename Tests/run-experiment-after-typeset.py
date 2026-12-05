#!/usr/bin/env python3
"""After Typesetting in the Experiment: which window is key and which is in front when its typesetting ends,
for each choice of After Typesetting (0 Activate Preview, 1 Continue Editing, 2 Show Preview and return)
and each choice of Show Console, as when a document is typeset in separate windows.

The end of -typesetScrap: (from where the window typesetting began in is kept to the completion) and
-showExperimentPreviewAfterTypesetReturningTo: are taken from TSDocument-Scrap.m and run with the production
TSExperimentConsoleController, real child processes that write or do not write the PDF, and the Experiment
panels and a document window of the shipped TSDocument nib. No window is ordered: AppKit's ordering
methods are replaced by a model of the window list. No TeXShop setting is read.
--mutation=NAME undoes one part, and the test must then fail."""
from pathlib import Path
import argparse, os, subprocess, tempfile
from source_tree import include_args
from experiment_console_source import prefix as console_prefix, controller_source, advanced_find_sources

MUTATIONS = {
    # The behavior of 6.00 betas and RCs: the Preview always comes to the front with the keyboard.
    'always-preview-key': ('    if ([SUD integerForKey:BringFrontOnTypesetKey] != 2 || origin == nil)\n        return;\n',
                           '    return;\n'),
    'no-return': ('        [origin makeKeyAndOrderFront:nil];\n', '        ;\n'),
    'return-always': ('[SUD integerForKey:BringFrontOnTypesetKey] != 2 || ', ''),
    'front-always': ('if ([SUD boolForKey:BringPdfFrontOnTypesetKey] || ![scrapPDFWindow isVisible])',
                     'if (YES)'),
    'hidden-stays-hidden': (' || ![scrapPDFWindow isVisible])', ')'),
    'origin-at-end': ('[document showExperimentPreviewAfterTypesetReturningTo:origin];',
                      '[document showExperimentPreviewAfterTypesetReturningTo:NSApp.keyWindow];'),
    'return-to-any-window': ('    if (origin == scrapWindow || console)\n', '    if (YES)\n'),
    'reopen-closed-console': (' && [origin isVisible];', ';'),
    'not-hidden-on-deactivate': ('    [scrapPDFWindow setHidesOnDeactivate:YES];\n', ''),
    'hidden-source-skipped': ('    if (origin == scrapWindow || console)\n', '    if ((origin == scrapWindow && [origin isVisible]) || console)\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]

scrap = (root / 'Sources/Document/TSDocument-Scrap.m').read_text(encoding='latin-1')
start = scrap.index('    __weak TSDocument *weakSelf = self;\n    // The Experiment window typesetting began in')
end = scrap.index('    }];\n}\n', start) + len('    }];\n')
typeset_end = scrap[start:end]
method_start = scrap.index('- (void)showExperimentPreviewAfterTypesetReturningTo:(NSWindow *)origin\n')
method = scrap[method_start:scrap.index('\n}\n', method_start) + 3]
assert '[console startExecutable:enginePath' in typeset_end and 'completion:^(NSURL *pdfURL)' in typeset_end
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    if old in typeset_end:
        assert typeset_end.count(old) == 1
        typeset_end = typeset_end.replace(old, new)
    else:
        assert method.count(old) == 1, args.mutation
        method = method.replace(old, new)

prefix = console_prefix(root)
# After Typesetting as the Settings pane writes it: BringPdfFrontOnTypeset is NO only for Continue Editing.
defaults_bool = '    return [key isEqualToString:@"ConsoleBehavior"] ? [self integerForKey:key] != 0 : YES;'
defaults_integer = '    if ([key isEqualToString:@"ConsoleBehavior"]) return consoleBehavior >= 0 ? consoleBehavior : behind;'
assert prefix.count(defaults_bool) == 1 and prefix.count(defaults_integer) == 1
prefix = prefix.replace('static NSInteger consoleBehavior = -1;', 'static NSInteger consoleBehavior = -1, afterTypeset = 0;')
prefix = prefix.replace(defaults_bool, '    if ([key isEqualToString:@"BringPdfFront"]) return afterTypeset != 1;\n' + defaults_bool)
prefix = prefix.replace(defaults_integer, defaults_integer + '\n    if ([key isEqualToString:@"BringFrontOnTypeset"]) return afterTypeset;')
prefix += '#define BringFrontOnTypesetKey @"BringFrontOnTypeset"\n'

probe = r'''
@implementation TSExperimentConsoleWindow (HeadlessFrame)
- (BOOL)setFrameAutosaveName:(NSString *)name { return NO; }
@end
// No window is ordered. The window list from back to front, by level, as in run-experiment-console.py.
static NSMutableArray<NSWindow *> *stack;
static NSWindow *modelKey;
static IMP originalClose;
static void ModelOrder(NSWindow *window, BOOL front) {
    [stack removeObject:window];
    NSUInteger i = 0;
    if (front) { i = stack.count; while (i > 0 && stack[i - 1].level > window.level) i--; }
    else { while (i < stack.count && stack[i].level < window.level) i++; }
    [stack insertObject:window atIndex:i];
}
static void ModelKey(NSWindow *window) {
    if (modelKey == window) return;
    NSWindow *old = modelKey; modelKey = window;
    [old resignKeyWindow];
    [window becomeKeyWindow];
}
static void ModelMakeKeyAndOrderFront(NSWindow *self, SEL _cmd, id sender) { ModelOrder(self, YES); ModelKey(self); }
static void ModelOrderFront(NSWindow *self, SEL _cmd, id sender) { ModelOrder(self, YES); }
static void ModelOrderBack(NSWindow *self, SEL _cmd, id sender) { ModelOrder(self, NO); }
static void ModelOrderOut(NSWindow *self, SEL _cmd, id sender) { [stack removeObject:self]; if (modelKey == self) ModelKey(nil); }
static void ModelClose(NSWindow *self, SEL _cmd) { ModelOrderOut(self, _cmd, nil); ((void (*)(id, SEL))originalClose)(self, _cmd); }
static BOOL ModelIsVisible(NSWindow *self, SEL _cmd) { return [stack containsObject:self]; }
static BOOL ModelIsKey(NSWindow *self, SEL _cmd) { return modelKey == self; }
static NSWindow *ModelAppKey(NSApplication *self, SEL _cmd) { return modelKey; }
static NSInteger ModelOrderedIndex(NSWindow *self, SEL _cmd) {
    NSUInteger i = [stack indexOfObject:self];
    return i == NSNotFound ? -1 : (NSInteger)(stack.count - 1 - i);
}
static BOOL ModelOnActiveSpace(NSWindow *self, SEL _cmd) { return [stack containsObject:self]; }
static NSInteger ModelWindowNumber(NSWindow *self, SEL _cmd) { return (NSInteger)((uintptr_t)(__bridge void *)self >> 4); }
static void ModelOrderRelative(NSWindow *self, SEL _cmd, NSWindowOrderingMode mode, NSInteger number) {
    [stack removeObject:self];
    for (NSUInteger i = 0; i < stack.count; i++)
        if (ModelWindowNumber(stack[i], _cmd) == number) { [stack insertObject:self atIndex:mode == NSWindowBelow ? i : i + 1]; return; }
    fprintf(stderr, "FAIL: ordered relative to a window that is not ordered\n"); exit(1);
}
static void InstallWindowModel(void) {
    stack = [NSMutableArray array];
    struct { Class c; SEL s; IMP i; } replacements[] = {
        {NSWindow.class, @selector(makeKeyAndOrderFront:), (IMP)ModelMakeKeyAndOrderFront},
        {NSWindow.class, @selector(orderFront:), (IMP)ModelOrderFront},
        {NSWindow.class, @selector(orderBack:), (IMP)ModelOrderBack},
        {NSWindow.class, @selector(orderOut:), (IMP)ModelOrderOut},
        {NSWindow.class, @selector(isVisible), (IMP)ModelIsVisible},
        {NSWindow.class, @selector(isKeyWindow), (IMP)ModelIsKey},
        {NSApplication.class, @selector(keyWindow), (IMP)ModelAppKey},
        {NSWindow.class, @selector(orderedIndex), (IMP)ModelOrderedIndex},
        {NSWindow.class, @selector(isOnActiveSpace), (IMP)ModelOnActiveSpace},
        {NSWindow.class, @selector(windowNumber), (IMP)ModelWindowNumber},
        {NSWindow.class, @selector(orderWindow:relativeTo:), (IMP)ModelOrderRelative},
    };
    for (size_t i = 0; i < sizeof replacements / sizeof replacements[0]; i++)
        TSReplaceTestMethod(class_getInstanceMethod(replacements[i].c, replacements[i].s), replacements[i].i);
    Method close = class_getInstanceMethod(NSWindow.class, @selector(close));
    originalClose = method_getImplementation(close);
    method_setImplementation(close, (IMP)ModelClose);
}

// The Experiment Preview view: the PDF read and the top shown are counted.
@interface ProbePDFView : NSObject
@property NSUInteger shown, tops;
@end
@implementation ProbePDFView
- (void)reShowWithPath:(NSString *)path { self.shown++; }
- (void)didShowOutputWindow { self.tops++; }
@end

// The parts of TSDocument the end of -typesetScrap: uses.
@interface TSDocument : NSObject {
@public
    NSPanel *scrapWindow, *scrapPDFWindow;
    ProbePDFView *scrapPDFKitView;
}
@property (strong) TSExperimentConsoleController *experimentConsole;
@property NSStringEncoding scrapEffectiveEncoding;
@end
@implementation TSDocument
- (TSExperimentConsoleController *)ensureExperimentConsole
{
    if (!self.experimentConsole) {
        self.experimentConsole = [TSExperimentConsoleController new];
        __weak TSDocument *weakSelf = self;
        self.experimentConsole.acceptsReturnWindow = ^BOOL(NSWindow *window) {
            TSDocument *document = weakSelf;
            return window == document->scrapWindow || window == document->scrapPDFWindow;
        };
        self.experimentConsole.returnHandler = ^{ TSDocument *document = weakSelf; [document->scrapWindow makeKeyAndOrderFront:nil]; };
    }
    return self.experimentConsole;
}
// Typesets with a shell script for the engine, from the end of -typesetScrap:.
- (void)typesetScript:(NSString *)script
{
    NSString *enginePath = @"/bin/sh";
    NSMutableArray *args = [NSMutableArray arrayWithObjects:@"-c", script, nil];
    NSDictionary *env = @{@"PATH":@"/usr/bin:/bin"};
    NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL];
    NSURL *fileURL = [directory URLByAppendingPathComponent:@"file.tex"];
    BOOL keepsClosed = NO;
TYPESET_END
}
METHOD
@end

static int failures;
static void check(BOOL ok, NSString *label) { if (!ok) { fprintf(stderr, "FAIL: %s\n", label.UTF8String); failures++; } }
static BOOL waitFor(BOOL (^test)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!test() && end.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return test();
}
static void waitSeconds(double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}
static NSWindow *documentWindow(NSArray *objects, NSString *title) {
    for (id object in objects)
        if ([object isKindOfClass:NSWindow.class] && [[object title] isEqualToString:title]) return object;
    fprintf(stderr, "FAIL: TSDocument nib window %s\n", title.UTF8String); exit(1);
}
static NSTextView *textViewIn(NSView *view) {
    if ([view isKindOfClass:NSTextView.class]) return (NSTextView *)view;
    for (NSView *sub in view.subviews) { NSTextView *found = textViewIn(sub); if (found) return found; }
    return nil;
}
static BOOL above(NSWindow *upper, NSWindow *lower) {
    NSUInteger a = [stack indexOfObject:upper], b = [stack indexOfObject:lower];
    return a != NSNotFound && b != NSNotFound && a > b;
}
static NSString *Name(NSWindow *w, TSDocument *d, NSWindow *text) {
    if (w == nil) return @"none";
    if (w == d->scrapWindow) return @"source";
    if (w == d->scrapPDFWindow) return @"preview";
    if (w == d.experimentConsole.window) return @"console";
    if (w == text) return @"document";
    return @"other";
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication]; InstallWindowModel();
    liteColors = @{@"ConsoleBackground":NSColor.whiteColor, @"ConsoleText":NSColor.blackColor};
    darkColors = liteColors;
    NSNib *nib = [[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:NSProcessInfo.processInfo.environment[@"TSDOCUMENT_NIB"]] bundle:nil];
    NSArray *objects = nil;
    check([nib instantiateWithOwner:nil topLevelObjects:&objects], @"TSDocument nib");
    TSDocument *d = [TSDocument new];
    d->scrapWindow = (NSPanel *)documentWindow(objects, @"Try This");
    d->scrapPDFWindow = (NSPanel *)documentWindow(objects, @"Try This Output");
    d->scrapPDFKitView = [ProbePDFView new];
    d.scrapEffectiveEncoding = NSUTF8StringEncoding;
    NSWindow *text = documentWindow(objects, @"Tex");
    NSTextView *scrapText = textViewIn(d->scrapWindow.contentView);
    check(scrapText != nil, @"the Experiment source has its text view");
    scrapText.string = @"\\section{Try}\nThis is the experiment.\n";
    TSExperimentConsoleController *console = [d ensureExperimentConsole];
    NSWindow *consoleWindow = console.window;
    NSString *writes = @"printf 'Output written on file.pdf\\n'; printf pdf > file.pdf";
    #define NAME(w) Name((w), d, text)

    // Begins as after ⌘T in the Experiment source: the document window behind, the source key with its selection.
    void (^begin)(BOOL, BOOL) = ^(BOOL previewShown, BOOL consoleShown) {
        [stack removeAllObjects]; modelKey = nil;
        [text makeKeyAndOrderFront:nil];
        if (previewShown) [d->scrapPDFWindow orderFront:nil];
        if (consoleShown) [consoleWindow orderFront:nil];
        [d->scrapWindow makeKeyAndOrderFront:nil];
        // The nib panel hides with TeXShop already; the end of typesetting sets it as before.
        d->scrapPDFWindow.hidesOnDeactivate = NO;
        [d->scrapWindow makeFirstResponder:scrapText];
        scrapText.selectedRange = NSMakeRange(15, 4);
    };
    BOOL (^typeset)(NSString *) = ^BOOL(NSString *script) {
        NSUInteger shown = d->scrapPDFKitView.shown;
        [d typesetScript:script];
        BOOL ended = waitFor(^BOOL{ return !console.job.active; });
        waitSeconds(0.15);
        return ended && d->scrapPDFKitView.shown > shown;
    };
    BOOL (^selectionKept)(void) = ^BOOL{
        return d->scrapWindow.firstResponder == scrapText && NSEqualRanges(scrapText.selectedRange, NSMakeRange(15, 4));
    };

    // Each After Typesetting with each Show Console, the Preview shown before or not: the window that is key.
    // Show Console 1 (when an error occurs) and 2 (without changing the keyboard) do not take the keyboard.
    struct { NSInteger after; BOOL previewShown; NSString *key; } table[] = {
        {0, NO, @"preview"}, {0, YES, @"preview"},
        {1, NO, @"preview"}, {1, YES, @"source"},
        {2, NO, @"source"}, {2, YES, @"source"},
    };
    for (NSInteger behavior = 0; behavior <= 2; behavior++)
        for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
            afterTypeset = table[i].after; consoleBehavior = behavior;
            begin(table[i].previewShown, NO);
            NSString *label = [NSString stringWithFormat:@"after %ld, console %ld, Preview %@", (long)table[i].after,
                               (long)behavior, table[i].previewShown ? @"shown" : @"not shown yet"];
            check(typeset(writes), [label stringByAppendingString:@": the PDF is shown"]);
            check([NAME(modelKey) isEqualToString:table[i].key],
                  [NSString stringWithFormat:@"%@: key is %@, not %@", label, table[i].key, NAME(modelKey)]);
            check(d->scrapPDFWindow.isVisible && above(d->scrapPDFWindow, text), [label stringByAppendingString:@": the Preview is shown above the document"]);
            check(d->scrapPDFWindow.hidesOnDeactivate, [label stringByAppendingString:@": the Preview hides with TeXShop"]);
            if (table[i].after == 0 || (table[i].after == 1 && !table[i].previewShown))
                check(stack.lastObject == d->scrapPDFWindow, [label stringByAppendingString:@": the Preview is in front"]);
            if (table[i].after == 1 && table[i].previewShown)
                check(above(d->scrapWindow, d->scrapPDFWindow), [label stringByAppendingString:@": the Preview stays behind the source"]);
            if (table[i].after == 2) {
                check(stack.lastObject == d->scrapWindow && [stack indexOfObject:d->scrapPDFWindow] + 1 == [stack indexOfObject:d->scrapWindow],
                      [label stringByAppendingString:@": the source in front, the Preview brought up just under it"]);
                check(selectionKept(), [label stringByAppendingString:@": the source keeps its text view and selection"]);
            }
            check(d->scrapPDFKitView.tops > 0, [label stringByAppendingString:@": the top of the first page is shown"]);
        }

    // Show Console 0 with Show Preview and return: the console takes the keyboard at the start and returns it
    // to the source, which has it at the end; Command-0 then goes from the source to the console and back.
    afterTypeset = 2; consoleBehavior = 0;
    begin(YES, NO);
    [d typesetScript:@"sleep 0.4; printf pdf > file.pdf"];
    check(consoleWindow.isKeyWindow && console.returnWindow == d->scrapWindow, @"2/0: the console is key while typesetting, returning to the source");
    check(waitFor(^BOOL{ return !console.job.active; }), @"2/0: the job ends");
    waitSeconds(0.15);
    check(d->scrapWindow.isKeyWindow && selectionKept(), @"2/0: back in the source with its selection");
    check(console.returnWindow == nil, @"2/0: the console no longer returns anywhere");
    [console toggleFromWindow:d->scrapWindow];
    check(consoleWindow.isKeyWindow && console.returnWindow == d->scrapWindow, @"2/0: Command-0 from the source goes to the console");
    [console toggleFromWindow:consoleWindow];
    check(d->scrapWindow.isKeyWindow, @"2/0: Command-0 in the console goes back to the source");

    // TeX waits at ?: the console takes the keyboard (Show Console 1, an error); answered there, the keyboard
    // returns to the source where typesetting began, and Command-0 works as before.
    for (NSInteger after = 0; after <= 2; after++) {
        afterTypeset = after; consoleBehavior = 1;
        begin(YES, NO);
        NSString *label = [NSString stringWithFormat:@"after %ld with a wait", (long)after];
        [d typesetScript:@"printf '! Undefined control sequence.\\nl.3 \\\\foo\\n? '; read line; printf pdf > file.pdf"];
        check(waitFor(^BOOL{ return consoleWindow.isKeyWindow; }), [label stringByAppendingString:@": the console takes the keyboard at ?"]);
        check(console.returnWindow == d->scrapWindow, [label stringByAppendingString:@": Command-0 would return to the source"]);
        [console sendLine:@""];
        check(waitFor(^BOOL{ return !console.job.active; }), [label stringByAppendingString:@": the job ends"]);
        waitSeconds(0.15);
        NSString *key = after == 0 ? @"preview" : after == 1 ? @"console" : @"source";
        check([NAME(modelKey) isEqualToString:key], [NSString stringWithFormat:@"%@: key is %@, not %@", label, key, NAME(modelKey)]);
        if (after == 1) {
            check(above(consoleWindow, d->scrapPDFWindow), [label stringByAppendingString:@": the shown Preview stays behind the console"]);
            [console toggleFromWindow:consoleWindow];
            check(d->scrapWindow.isKeyWindow, [label stringByAppendingString:@": Command-0 goes back to the source"]);
        }
        if (after == 2) check(selectionKept(), [label stringByAppendingString:@": the source keeps its selection"]);
    }

    // Typeset from the console (its Typeset button or ⌘T there): Show Preview and return goes back to it.
    afterTypeset = 2; consoleBehavior = 1;
    begin(YES, YES); [consoleWindow makeKeyAndOrderFront:nil];
    check(typeset(writes), @"from the console: the PDF is shown");
    check(consoleWindow.isKeyWindow && above(d->scrapPDFWindow, d->scrapWindow), @"from the console: back in the console, the Preview brought up");
    // The console closed meanwhile is not opened again; the Preview keeps the keyboard.
    begin(YES, YES); [consoleWindow makeKeyAndOrderFront:nil];
    [d typesetScript:@"sleep 0.3; printf pdf > file.pdf"];
    [consoleWindow orderOut:nil]; [d->scrapWindow makeKeyAndOrderFront:nil];
    check(waitFor(^BOOL{ return !console.job.active; }), @"console closed: the job ends");
    waitSeconds(0.15);
    check(!consoleWindow.isVisible && d->scrapPDFWindow.isKeyWindow, @"console closed: not opened again, the Preview is key");
    // The panels hidden while typesetting (TeXShop no longer active): the source still gets the keyboard back.
    afterTypeset = 2; consoleBehavior = 1;
    begin(YES, NO);
    [d typesetScript:@"sleep 0.3; printf pdf > file.pdf"];
    [d->scrapWindow orderOut:nil]; [d->scrapPDFWindow orderOut:nil];
    check(waitFor(^BOOL{ return !console.job.active; }), @"hidden panels: the job ends");
    waitSeconds(0.15);
    check(d->scrapWindow.isKeyWindow && selectionKept(), @"hidden panels: the source gets the keyboard back");
    // Typeset from the Preview: it stays key.
    begin(YES, NO); [d->scrapPDFWindow makeKeyAndOrderFront:nil];
    check(typeset(writes) && d->scrapPDFWindow.isKeyWindow, @"from the Preview: the Preview stays key");
    // Begun in a window that is not of the Experiment: the keyboard is not given to it.
    begin(YES, NO); [text makeKeyAndOrderFront:nil];
    check(typeset(writes) && d->scrapPDFWindow.isKeyWindow, @"from another window: the Preview is key");

    // No PDF: nothing moves, for each choice; the Preview not shown yet stays closed.
    for (NSInteger after = 0; after <= 2; after++)
        for (NSString *script in @[@"printf 'No pages of output.\\n'", @"printf '! Emergency stop.\\n'; exit 1", @"exit 2"]) {
            afterTypeset = after; consoleBehavior = 1;
            begin(NO, NO);
            NSUInteger shown = d->scrapPDFKitView.shown;
            [d typesetScript:script];
            waitFor(^BOOL{ return !console.job.active; }); waitSeconds(0.15);
            NSString *label = [NSString stringWithFormat:@"after %ld, no PDF (%@)", (long)after, script];
            check(d->scrapPDFKitView.shown == shown && !d->scrapPDFWindow.isVisible, [label stringByAppendingString:@": the Preview is not shown"]);
            check(d->scrapWindow.isKeyWindow || consoleWindow.isKeyWindow, [label stringByAppendingString:@": the keyboard stays in the Experiment"]);
        }

    if (failures) return 1;
    puts("PASS: Experiment typesetting follows After Typesetting (Activate Preview, Continue Editing, Show Preview and return) "
         "with each Show Console, first typeset and no PDF; returns to the source with its selection or to the console, "
         "not to a closed console or another window, also to a hidden source; Command-0 and the wait at ? unchanged (production console, nib panels, no displayed windows)");
} return 0; }
'''.replace('TYPESET_END', typeset_end).replace('METHOD', method)

with tempfile.TemporaryDirectory(prefix='texshop-experiment-after-typeset-') as tmp:
    src, exe = Path(tmp) / 'test.m', Path(tmp) / 'test'
    src.write_text(prefix + controller_source(root) + probe)
    subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-w', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'PDFKit',
                    '-framework', 'WebKit', '-framework', 'Quartz', *include_args(root), str(src),
                    str(root / 'Sources/Typesetting/TSExperimentJob.m'), str(root / 'Sources/Typesetting/TSConsoleWaitDetector.m'),
                    str(root / 'Sources/Typesetting/TSConsoleOutput.m'), *advanced_find_sources(root, tmp), '-o', str(exe)], check=True)
    home = Path(tmp) / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    work = Path(tmp) / 'work'
    work.mkdir()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(work) + '/',
               TSDOCUMENT_NIB=str(root / 'Resources/Interfaces/Base.lproj/TSDocument.nib/keyedobjects.nib'))
    result = subprocess.run([str(exe)], env=env, capture_output=True, text=True, timeout=120)
    if args.mutation:
        assert result.returncode != 0 and 'FAIL:' in result.stdout + result.stderr, result.stdout + result.stderr
        print('PASS: detected', args.mutation)
    else:
        if result.returncode:
            raise SystemExit(result.stdout + result.stderr)
        print(result.stdout.strip())
