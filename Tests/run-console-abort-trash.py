#!/usr/bin/env python3
"""Abort, and Abort & Trash Aux Files of the console (Settings › Console › Trash aux files when aborting typesetting).

The production -abort:, -hasRunningJobTask and -abortTypesettingOutputOnly:announcingIdle: of TSDocument-Jobs.m and
-abortAndTrashAUXFiles: of TSDocument.m are compiled verbatim with a stand-in document. Checked: Option with the
console's Abort stops the output alone and leaves the tasks running; the menu item (its key equivalent,
Control-Option-Command-A, holds Option) stops the tasks; the one button stops the tasks of its own document first,
also with Option held and while the Experiment console is the key window, and then trashes the auxiliary files once;
with no task running it trashes without saying "Process aborted", which Abort alone still says. Nothing is shown on
screen. --mutations changes each part and the test must then fail."""
from pathlib import Path
import subprocess, sys, tempfile
from production_fragments import method, verify_embedded
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
jobs = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='utf-8')
document = (root / 'Sources/Document/TSDocument.m').read_text(encoding='utf-8')
abort_method = method(jobs, '- (void)abort:(id)sender')
running_method = method(jobs, '- (BOOL)hasRunningJobTask')
stop_method = method(jobs, '- (void)abortTypesettingOutputOnly:(BOOL)outputOnly announcingIdle:(BOOL)announcingIdle')
combined_method = method(document, '- (IBAction)abortAndTrashAUXFiles:(id)sender')
rootfile = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='utf-8')
chain_method = method(rootfile, '- (void)abortTypesettingOfRootChain')
fragments = [('complete method:abort', jobs, abort_method), ('complete method:hasRunningJobTask', jobs, running_method),
             ('complete method:abortTypesettingOutputOnly', jobs, stop_method),
             ('complete method:abortAndTrashAUXFiles', document, combined_method),
             ('complete method:abortTypesettingOfRootChain', rootfile, chain_method)]

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#define REQUIRE(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, #__VA_ARGS__); exit(1); } } while (0)
static NSMutableArray<NSString *> *events;
static void Record(NSString *event) { [events addObject:event]; }
#define TSAppendConsoleOutput(view, text, color) Record(text)
// The event being handled: Option held or not.
static NSEventModifierFlags heldFlags;
@interface TestApp : NSObject
- (NSEvent *)currentEvent;
@end
@implementation TestApp
- (NSEvent *)currentEvent
{
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:heldFlags timestamp:0 windowNumber:0
                             context:nil characters:@"a" charactersIgnoringModifiers:@"a" isARepeat:NO keyCode:0];
}
@end
static TestApp *testApp;
#define NSApp testApp
@interface Experiment : NSObject
@end
@implementation Experiment
- (void)abort:(id)sender { Record(@"experiment aborted"); }
@end
@class Probe;
// The document class of the production code is the stand-in.
#define TSDocument Probe
@interface Probe : NSObject {
@public
    BOOL fileIsTex, doAbort, taskDone, experimentKey;
    NSUInteger typesetRequest, abortedTypesetRequest;
    id outputText;
}
@property id readHandle, inputPipe, experimentConsole, texTask, bibTask, indexTask, metaFontTask;
@property Probe *rootDocument;
@end
@implementation Probe
- (BOOL)experimentHasKeyWindow { return experimentKey; }
- (void)killRunningTasks { Record(@"jobs stopped"); self.texTask = nil; }
- (void)endConsoleRun { Record(@"console run ended"); }
- (void)trashAUXFiles:(id)sender
{
    // The files are trashed with no typesetting running along the chain of roots.
    for (Probe *d = self.rootDocument; d != nil && d != self; d = d.rootDocument)
        if (d.texTask != nil) { Record(@"aux files trashed, a root running on"); return; }
    Record(@"aux files trashed");
}
- (Probe *)openRootDocument { return self.rootDocument; }
ABORT
COMBINED
@end
static Probe *NewProbe(BOOL running)
{
    Probe *p = [Probe new];
    p->fileIsTex = YES;
    p.experimentConsole = [Experiment new];
    if (running) p.texTask = @"tex";
    events = [NSMutableArray array];
    return p;
}
int main(void) { @autoreleasepool {
    testApp = [TestApp new];
    NSButton *button = [NSButton new];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Abort Typesetting" action:@selector(abort:) keyEquivalent:@"a"];
    // Abort of the console with Option: the output stops, the tasks go on.
    heldFlags = NSEventModifierFlagOption;
    Probe *p = NewProbe(YES);
    [p abort:button];
    REQUIRE([events containsObject:@"console run ended"] && ![events containsObject:@"jobs stopped"] && p.texTask != nil);
    // Abort Typesetting of the menu, by its key equivalent with Option: the tasks stop.
    p = NewProbe(YES);
    [p abort:item];
    REQUIRE([events isEqual:(@[@"\nProcess aborted\n", @"jobs stopped"])] && p.texTask == nil && p->doAbort);
    // Abort without Option: the tasks stop.
    heldFlags = 0;
    p = NewProbe(YES);
    [p abort:button];
    REQUIRE([events isEqual:(@[@"\nProcess aborted\n", @"jobs stopped"])]);
    // The one button, with Option and without: the tasks stop first, then the files are trashed, once.
    NSEventModifierFlags held[] = {0, NSEventModifierFlagOption};
    for (int i = 0; i < 2; i++) {
        heldFlags = held[i];
        p = NewProbe(YES);
        [p abortAndTrashAUXFiles:button];
        REQUIRE([events isEqual:(@[@"\nProcess aborted\n", @"jobs stopped", @"aux files trashed"])] && p->doAbort);
    }
    // The one button while the Experiment console is the key window: this document's tasks stop.
    heldFlags = 0;
    p = NewProbe(YES);
    p->experimentKey = YES;
    [p abortAndTrashAUXFiles:button];
    REQUIRE([events isEqual:(@[@"\nProcess aborted\n", @"jobs stopped", @"aux files trashed"])]);
    // Abort while the Experiment console is the key window still goes to it.
    p = NewProbe(YES);
    p->experimentKey = YES;
    [p abort:button];
    REQUIRE([events isEqual:(@[@"experiment aborted"])]);
    // No task running: the one button trashes without "Process aborted"; Abort alone says it as before.
    p = NewProbe(NO);
    [p abortAndTrashAUXFiles:button];
    REQUIRE([events isEqual:(@[@"jobs stopped", @"aux files trashed"])] && p->doAbort);
    p = NewProbe(NO);
    [p abort:button];
    REQUIRE([events isEqual:(@[@"\nProcess aborted\n", @"jobs stopped"])]);
    // A chapter whose root typesets in a further root, and a chain that comes back to the chapter: every open root
    // along the chain stops, each once, before the files are trashed.
    Probe *chapter = NewProbe(NO), *middle = NewProbe(NO), *top = NewProbe(YES);
    chapter.rootDocument = middle; middle.rootDocument = top; top.rootDocument = chapter;
    events = [NSMutableArray array];
    [chapter abortAndTrashAUXFiles:button];
    REQUIRE([events isEqual:(@[@"jobs stopped", @"jobs stopped", @"\nProcess aborted\n", @"jobs stopped", @"aux files trashed"])]
            && chapter->doAbort && middle->doAbort && top->doAbort && top.texTask == nil);
    printf("PASS: the one button stops the tasks and then trashes; Option stops the output only with the console's Abort\n");
} return 0; }
'''


def run(parts, label):
    program = PROGRAM.replace('ABORT', parts['abort'] + '\n' + parts['running'] + '\n' + parts['stop']).replace('COMBINED', parts['combined'] + '\n' + parts['chain'])
    with tempfile.TemporaryDirectory(prefix='texshop-console-abort-trash-') as folder:
        folder = Path(folder)
        (folder / 'test.m').write_text(program, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'),
                        *include_args(root), str(folder / 'test.m'), '-o', str(folder / 'test')], check=True)
        if label == 'production':
            verify_embedded(program, fragments)
        return subprocess.run([str(folder / 'test')], capture_output=True, text=True, timeout=60)


# The console's buttons are set before its saved frame comes back, so the smallest width of the row as it is shown
# (one button or two) is the one the saved frame meets; set afterwards, the frame would widen to two buttons first.
setup = method(document, '- (void)setupConsole')
finder, combine = setup.index('[self addConsoleFinderButton];'), setup.index('[self updateConsoleAbortTrash:nil];')
assert finder < combine < setup.index('[outputWindow setFrameFromString:') and combine < setup.index('[outputWindow setFrameAutosaveName:'), \
    'FAIL: the console\'s Finder button, then the one button or two, then its saved frame'
print('PASS: the console\'s buttons are set before its saved frame comes back')

parts = {'abort': abort_method, 'running': running_method, 'stop': stop_method, 'combined': combined_method, 'chain': chain_method}
result = run(parts, 'production')
print(result.stdout, end='')
if result.returncode:
    print(result.stderr, end='')
    raise SystemExit('FAIL: Abort or Abort & Trash Aux Files of the console')
if '--mutations' in sys.argv:
    mutations = {
        'the one button goes through Abort': ('combined', '[self abortTypesettingOfRootChain];', '[self abort:sender];'),
        'trashed before the tasks stop': ('combined', '    [self abortTypesettingOfRootChain];\n    [self trashAUXFiles:sender];',
                                          '    [self trashAUXFiles:sender];\n    [self abortTypesettingOfRootChain];'),
        'the roots not followed': ('chain', 'document = [document openRootDocument]', 'document = nil'),
        'the chapter itself not stopped': ('chain', 'document = self;', 'document = [self openRootDocument];'),
        'the menu key stops the output only': ('abort', 'BOOL outputOnly = ! [sender isKindOfClass:[NSMenuItem class]]\n        && ', 'BOOL outputOnly = '),
        'idle announced by the one button': ('stop', 'if (running || announcingIdle)', 'if (YES)'),
    }
    for name, (where, before, after) in mutations.items():
        changed = dict(parts)
        assert changed[where].count(before) == 1, name
        changed[where] = changed[where].replace(before, after)
        r = run(changed, name)
        assert r.returncode and 'FAIL' in r.stderr, (name, r.stdout, r.stderr)
        print('DETECTED', name, r.stderr.strip().splitlines()[-1])
print('PASS: Abort and Abort & Trash Aux Files of the console')
