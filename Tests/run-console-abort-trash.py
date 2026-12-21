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
asked_method = method(jobs, '- (void)abortTypesettingAskedForHere')
continue_method = method(jobs, '- (void) continueTypesetRequestOf:(TSDocument *)document')
fragments = [('complete method:abort', jobs, abort_method), ('complete method:hasRunningJobTask', jobs, running_method),
             ('complete method:abortTypesettingOutputOnly', jobs, stop_method),
             ('complete method:abortAndTrashAUXFiles', document, combined_method),
             ('complete method:abortTypesettingAskedForHere', jobs, asked_method),
             ('complete method:continueTypesetRequestOf', jobs, continue_method)]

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
// The open documents.
static NSMutableArray *openDocuments;
@interface Documents : NSObject
+ (instancetype)sharedDocumentController;
- (NSArray *)documents;
@end
@implementation Documents
+ (instancetype)sharedDocumentController { return [self new]; }
- (NSArray *)documents { return [openDocuments copy]; }
@end
#define NSDocumentController Documents
enum { UserEngine = 100 };
static const NSInteger TSEngineNotListed = NSIntegerMax;
@interface Probe : NSObject {
@public
    BOOL fileIsTex, doAbort, taskDone, experimentKey, fromAlternate, typesetRequestFromAlternate, _typesetRequestNamed, makeError, typesetContinuously;
    NSUInteger typesetRequest, abortedTypesetRequest;
    NSInteger _typesetRequestEngine;
    NSString *_typesetRequestEngineTitle, *_typesetContinuedEngineTitle;
    id outputText;
}
@property id readHandle, inputPipe, experimentConsole, texTask, bibTask, indexTask, metaFontTask;
@property (weak) Probe *typesetRequester, *typesetRequesterNext;
@property BOOL abortsRootBeforeTrash;
// The document whose files are trashed: a root found by TSDocument-RootFile.m, which stops it first when asked.
@property Probe *trashTarget;
@property NSString *name;
@property Probe *furtherRoot;
@end
@implementation Probe
- (BOOL)experimentHasKeyWindow { return experimentKey; }
- (void)killRunningTasks { Record(self.texTask && self.name ? [@"jobs stopped: " stringByAppendingString:self.name] : @"jobs stopped"); self.texTask = nil; }
- (void)endConsoleRun { Record(@"console run ended"); }
- (NSInteger)engineNumberForProgramName:(NSString *)name { return 0; }
// A request starts here as in the production code (checked in the source): it takes the requester handed to it, and
// a save that ends at once hands it on to a further root before this returns.
- (void)doTemporaryJob:(NSInteger)type named:(BOOL)named withError:(BOOL)error runContinuously:(BOOL)continuous
{
    self.typesetRequester = self.typesetRequesterNext;
    self.typesetRequesterNext = nil;
    self.texTask = @"tex";
    if (self.furtherRoot) {
        self.texTask = nil;
        [self.furtherRoot continueTypesetRequestOf:self];
    }
}
- (void)trashAUXFiles:(id)sender
{
    if (self.trashTarget && self.abortsRootBeforeTrash)
        [self.trashTarget abortTypesettingOutputOnly:NO announcingIdle:NO];
    // The files are trashed with no typesetting asked for here, nor of the document they belong to, running on.
    for (Probe *d in openDocuments)
        if (d.texTask != nil && (d == self || d == self.trashTarget || d.typesetRequester == self)) { Record(@"aux files trashed, typesetting running on"); return; }
    Record(@"aux files trashed");
}
ABORT
COMBINED
@end
static Probe *NewProbe(BOOL running)
{
    Probe *p = [Probe new];
    p->fileIsTex = YES;
    p.experimentConsole = [Experiment new];
    if (running) p.texTask = @"tex";
    openDocuments = [NSMutableArray arrayWithObject:p];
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
    // A chapter typesets in a root, which typesets in a further root: the further root keeps the chapter as the
    // document the request was made in, also after the root between them closes. The one button of the chapter stops
    // it, and not a document that typesets for a request of its own.
    Probe *chapter = NewProbe(NO), *middle = NewProbe(NO), *top = NewProbe(NO), *other = NewProbe(YES);
    chapter.name = @"chapter"; middle.name = @"middle"; top.name = @"top"; other.name = @"other";
    middle.furtherRoot = top;
    [middle continueTypesetRequestOf:chapter];
    REQUIRE(middle.typesetRequester == chapter && top.typesetRequester == chapter && other.typesetRequester == nil && top.texTask != nil);
    openDocuments = [NSMutableArray arrayWithObjects:chapter, top, other, nil];
    events = [NSMutableArray array];
    [chapter abortAndTrashAUXFiles:button];
    REQUIRE([events isEqual:(@[@"jobs stopped", @"\nProcess aborted\n", @"jobs stopped: top", @"aux files trashed"])]
            && top->doAbort && top.texTask == nil && other.texTask != nil && !chapter.abortsRootBeforeTrash);
    // The files are trashed for a root typesetting for a request of its own: that root stops first.
    top.texTask = @"tex";
    chapter.trashTarget = other;
    events = [NSMutableArray array];
    [chapter abortAndTrashAUXFiles:button];
    REQUIRE([events containsObject:@"jobs stopped: other"] && [events.lastObject isEqual:@"aux files trashed"] && other.texTask == nil);
    printf("PASS: the one button stops the tasks and then trashes; Option stops the output only with the console's Abort\n");
} return 0; }
'''


def run(parts, label):
    program = PROGRAM.replace('ABORT', parts['abort'] + '\n' + parts['running'] + '\n' + parts['stop']).replace('COMBINED', parts['combined'] + '\n' + parts['asked'] + '\n' + parts['continue'])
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
# The files trashed for a root: it stops its typesetting first when the one button asks, in both places where the
# root is found open (the stand-in trashAUXFiles: above does the same).
rootfile = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='utf-8')
check_root = method(rootfile, '- (BOOL) checkRootFile: (NSString *)nameString forTask:(NSInteger)task')
live = check_root.split('/*')[0] + ''.join(part.split('*/', 1)[1] for part in check_root.split('/*')[1:] if '*/' in part)
branches = live.split('task == RootForTrashAUX) {')[1:]
assert len(branches) == 2 and all(0 <= b.find('if (self.abortsRootBeforeTrash)\n') < b.find('[obj abortTypesettingOutputOnly:NO announcingIdle:NO];')
                                  < b.find('[obj trashAUXWithAggressiveness:aggressiveTrash];') for b in branches), \
    'FAIL: a root trashes its files without stopping its typesetting first'
# Each request made in a document forgets the requester of an earlier one carried on from another file.
assert jobs.count('\tself.typesetRequester = self.typesetRequesterNext;\n\tself.typesetRequesterNext = nil;\n\tvoid *request = (void *)(uintptr_t)(++typesetRequest);') \
    == jobs.count('(++typesetRequest)') == 2, 'FAIL: a request made here keeps the requester of an earlier one'
print('PASS: the console\'s buttons are set before its saved frame comes back')
print('PASS: a root stops before its files are trashed; a request made here forgets the requester of an earlier one')

parts = {'abort': abort_method, 'running': running_method, 'stop': stop_method, 'combined': combined_method, 'asked': asked_method, 'continue': continue_method}
result = run(parts, 'production')
print(result.stdout, end='')
if result.returncode:
    print(result.stderr, end='')
    raise SystemExit('FAIL: Abort or Abort & Trash Aux Files of the console')
if '--mutations' in sys.argv:
    mutations = {
        'the one button goes through Abort': ('combined', '[self abortTypesettingAskedForHere];', '[self abort:sender];'),
        'trashed before the tasks stop': ('combined', '    [self abortTypesettingAskedForHere];\n    self.abortsRootBeforeTrash = YES;\n    [self trashAUXFiles:sender];',
                                          '    self.abortsRootBeforeTrash = YES;\n    [self trashAUXFiles:sender];\n    [self abortTypesettingAskedForHere];'),
        'the roots typesetting for it not stopped': ('asked', '((TSDocument *)document).typesetRequester == self', 'NO'),
        'the requester of the first root only': ('continue', 'document.typesetRequester ?: document', 'document'),
        'the requester taken after the request': ('continue', '\tself.typesetRequesterNext = document.typesetRequester ?: document;\n', ''),
        'the root of the files not asked to stop': ('combined', '    self.abortsRootBeforeTrash = YES;\n', ''),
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
