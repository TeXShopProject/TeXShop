#!/usr/bin/env python3
"""Settings › Typesetting › After Typesetting › "Return to the original window" in the single window.

When the Preview is updated after typesetting, the single window comes forward and the keyboard goes
back to where it was when the job began: the source, in the part of a split source it was in, the
Preview, or a field of the window. A job begun in the console or the log returns to that window, as
with separate windows. A file typeset as the root of another one returns to the window of that other
file, also through a root of that root. Where the keyboard was is no longer there (the window was
closed, the part is hidden or was taken out of the window when the source was unsplit, or it was a
window of no document, such as Settings), the Preview takes the keyboard as before, or the source when
the Preview is folded away. With "Activate Preview" the Preview takes the keyboard as before.

In separate windows a root typeset for another file returns, after its Preview window was updated, to
the source window of that other file and the part of it the keyboard was in, whether the root was open
or was opened to be typeset; it no longer goes to the source window of the root. A file typeset from
its own windows returns as before (WindowAfterTypeset).

The production methods -recordTypesetReturn, -setTypesetReturnWindow:responder:,
-takeTypesetReturnFrom:, -holdsTypesetReturnWindow: and -returnAfterTypeset of
TSDocument-Jobs.m, the statements of the place that shows the new PDF in the single window and in
separate windows, and the
statements that hand the place over to the root in TSDocument-RootFile.m run on probe documents with
real windows and views, which are never ordered on screen. The calls from -doJob: and
-doJobForScript:, from both root branches, and the unchanged separate-window code are checked in the
sources. --mutation=NAME undoes one part, and the
test must then fail.
"""
import argparse, os, re, subprocess, sys, tempfile
from mutation_outcome import broken, replace_counted, require_failed_check
from pathlib import Path
from production_fragments import closing_brace, method as production_method, verify_embedded
from source_tree import include_args

MUTATIONS = {
    'no-record': ('jobs', '\t[self recordTypesetReturn];\n\n\ttypesetContinuously = continuous;', '\n\ttypesetContinuously = continuous;'),
    'script-no-record': ('jobs', '\t[self recordTypesetReturn];\n\n\tuseTempEngine = YES;', '\n\tuseTempEngine = YES;'),
    'handed-over-overwritten': ('jobs', '    if (self.typesetReturnHandedOver) {\n        self.typesetReturnHandedOver = NO;\n        return;\n    }\n', ''),
    'hand-over-stays': ('root', '[obj setTypesetReturnHandedOver: NO];', ';'),
    'pref-ignored': ('jobs', '    if ([SUD integerForKey: BringFrontOnTypesetKey] != 2)\n        return NO;\n', ''),
    'no-return-call': ('jobs', '! [self returnAfterTypeset] && ', ''),
    'any-window': ('jobs', '    if (owner == nil)\n        return NO;\n', ''),
    'closed-window': ('jobs', '    if (window == nil || ! [window isVisible])\n', '    if (window == nil)\n'),
    'console-not-front': ('jobs', '    if (window != fullSplitWindow)\n        [window makeKeyAndOrderFront: self];\n', ''),
    'no-responder': ('jobs', ' && [window makeFirstResponder: responder])\n        return YES;\n', ')\n        return YES;\n'),
    'hidden-responder': ('jobs', '\n        && ! [(NSView *)responder isHiddenOrHasHiddenAncestor] && ', '\n        && '),
    'detached-part': ('jobs', ' && [(NSView *)responder window] == window\n', '\n'),
    'folded-no-source': ('jobs', '[owner.fullSplitDivider isFolded: NO] ? [owner textView] : [owner fullSplitPreviewPart]', '[owner fullSplitPreviewPart]'),
    'no-fallback': ('jobs', '    if (window == [owner fullSplitWindow])\n        [window makeFirstResponder: ', '    if (NO)\n        [window makeFirstResponder: '),
    'fallback-own-window-only': ('jobs', '    if (window == [owner fullSplitWindow])\n', '    if (window == fullSplitWindow)\n'),
    'fallback-own-parts': ('jobs', '[owner.fullSplitDivider isFolded: NO] ? [owner textView] : [owner fullSplitPreviewPart]', '[self.fullSplitDivider isFolded: NO] ? textView : [self fullSplitPreviewPart]'),
    'field-editor': ('jobs', '        responder = (NSResponder *)[(NSTextView *)responder delegate];\n', '        ;\n'),
    'only-own-windows': ('jobs', '            owner = document;\n', '            ;\n'),
    'root-not-handed': ('root', '[obj takeTypesetReturnFrom: self];', ';'),
    'separate-no-return': ('jobs', '                            if (self.typesetReturnFromOtherFile)\n                                [self returnAfterTypeset];\n\n                            else if (WindowAfterTypeset == textWindow)', '                            if (WindowAfterTypeset == textWindow)'),
    'separate-not-marked': ('jobs', '    self.typesetReturnFromOtherFile = self.typesetReturnHandedOver;\n', ''),
    'separate-mark-sticks': ('jobs', '    self.typesetReturnFromOtherFile = self.typesetReturnHandedOver;\n', '    if (self.typesetReturnHandedOver)\n        self.typesetReturnFromOtherFile = YES;\n'),
}
# Mutations made in more than one place: both root branches, and the place that shows the new PDF
# together with its older copy, commented out, which the checks keep the same.
PLACES = {'hand-over-stays': 2, 'root-not-handed': 2, 'no-return-call': 2}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
original = {'jobs': (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='latin1'),
            'root': (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='latin1')}
text = dict(original)
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    text[name] = replace_counted(text[name], old, new, args.mutation, PLACES.get(args.mutation, 1))
jobs, rootfile = text['jobs'], text['root']

failures = []
def check(ok, message):
    if not ok:
        failures.append(message)
        print('FAIL:', message, file=sys.stderr)

def compiled(source):
    return re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), source, flags=re.S)

# The sources: every job records where the keyboard is, before it saves or starts anything.
do_job = production_method(compiled(jobs), '- (void) doJob:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous\n')
record = do_job.find('[self recordTypesetReturn];')
check(record >= 0 and record < do_job.index('[self killRunningTasks];') and record < do_job.index('saveDocumentWithDelegate'),
      'each typesetting job records where the keyboard is, before it saves the document')
script_job = production_method(compiled(jobs), '- (void) doJobForScript:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous\n')
check('[self doTemporaryJob:type named:YES withError:error runContinuously:continuous];' in script_job,
      'a job of a script or of a toolbar button is a job with its own engine')
script_job = production_method(compiled(jobs), '- (void) doTemporaryJob:(NSInteger)type named:(BOOL)named withError:(BOOL)error runContinuously:(BOOL)continuous\n')
record = script_job.find('[self recordTypesetReturn];')
check(record >= 0 and record < script_job.index('[self killRunningTasks];') and record < script_job.index('saveDocumentWithDelegate'),
      'each job of a script or of the LaTeX toolbar button records where the keyboard is, before it saves the document')
# Both places that show the new PDF in the single window return the keyboard.
finish = ('                        if (front) {\n'
          '                            [fullSplitWindow makeKeyAndOrderFront: self];\n'
          '                            // A Preview folded away stays folded and does not take the keyboard.\n'
          '                            if (! [self returnAfterTypeset] && ! [self.fullSplitDivider isFolded: NO])\n'
          '                                [fullSplitWindow makeFirstResponder:[self fullSplitPreviewPart]];\n'
          '                        }\n')
mutated_finish = finish if args.mutation != 'no-return-call' else finish.replace(MUTATIONS['no-return-call'][1], '')
# The second, older copy is commented out; it is kept the same.
check(jobs.count(mutated_finish) == 2 and compiled(jobs).count(mutated_finish) == 1,
      'the place that shows the new PDF in the single window returns the keyboard')
# Separate windows: a file typeset from its own windows still records its window with Command-T.
check('        WindowAfterTypeset = [NSApplication.sharedApplication keyWindow];\n'
      in production_method(compiled(original['jobs']), '- (void) doTypeset: sender;\n'),
      'separate windows record the window of their own typesetting as before')
# The place that shows the new PDF in separate windows: the Preview window comes forward, then the
# keyboard returns. It runs as written in the probe.
separate_start = jobs.index('                        front = [SUD boolForKey: BringPdfFrontOnTypesetKey];\n                        if (front || (! [self.pdfKitWindow isVisible]))\n')
separate_if = jobs.index('                        if (myFrontOnTypeset == 2)\n', separate_start)
separate_finish = jobs[separate_start:closing_brace(jobs, jobs.index('{', separate_if))] + '\n'
# Both root branches hand the place over before the root is asked to typeset, and end the hand-over after.
hand_over, hand_over_end = '[obj takeTypesetReturnFrom: self];', '[obj setTypesetReturnHandedOver: NO];'
branches = re.findall(r'task == RootForTexing\) \{(.*?)\} else if \(task == RootForOpening\)', compiled(rootfile), re.S)
check(len(branches) == 2 and all(hand_over in b and b.index(hand_over) < b.index('[obj continueTypesetRequestOf: self];')
                                 and hand_over_end in b and b.index(hand_over_end) > b.rindex('[obj continueTypesetRequestOf: self];') for b in branches),
      'a file typeset as the root of another returns to the other file, in both root branches')

fragments = [('complete method: ' + sig, jobs, production_method(jobs, sig)) for sig in (
    '- (void) recordTypesetReturn\n', '- (void) setTypesetReturnWindow:(NSWindow *)window responder:(NSResponder *)responder\n',
    '- (void) takeTypesetReturnFrom:(TSDocument *)document\n',
    '- (BOOL) holdsTypesetReturnWindow:(NSWindow *)window\n', '- (BOOL) returnAfterTypeset\n')]
methods = '\n'.join(f for _, _, f in fragments)
fragments.append(('separate windows: the new PDF is shown', jobs, separate_finish))
# The root hand-over runs as written; without it (mutation) the probe does nothing.
handed = hand_over if hand_over in rootfile else ';'
handed_end = hand_over_end if hand_over_end in rootfile else ';'

program = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *BringFrontOnTypesetKey = @"BringFrontOnTypeset";
static NSString *BringPdfFrontOnTypesetKey = @"BringPdfFrontOnTypeset";
static int failures;
#define CHECK(c, m) do { if (!(c)) { fprintf(stderr, "FAIL: %s\n", m); failures++; } } while (0)

static NSWindow *gKey;
static NSWindow *TestKeyWindow(id s, SEL c) { return gKey; }
static NSArray *gDocuments;
static NSArray *TestDocuments(id s, SEL c) { return gDocuments; }
static NSMutableArray<NSWindow *> *gFronted;

@interface TestWindow : NSWindow
@property BOOL shown;
@end
@implementation TestWindow
- (BOOL)isVisible { return self.shown; }
- (void)makeKeyAndOrderFront:(id)sender { [gFronted addObject:self]; gKey = self; }
@end
@interface TestPDFView : NSView
@end
@implementation TestPDFView
- (BOOL)acceptsFirstResponder { return YES; }
@end
@interface TestDivider : NSObject
@property BOOL sourceFolded, previewFolded;
- (BOOL)isFolded:(BOOL)source;
@end
@implementation TestDivider
- (BOOL)isFolded:(BOOL)source { return source ? self.sourceFolded : self.previewFolded; }
@end

@interface TSDocument : NSObject {
@public
    NSWindow *textWindow, *fullSplitWindow, *outputWindow;
    NSTextView *textView;
    NSWindow *WindowAfterTypeset;
}
@property BOOL typesetReturnHandedOver, typesetReturnFromOtherFile, fileIsTex;
@property BOOL useOldSyncParser, useConTeXtSyncParser;
@property NSWindow *pdfKitWindow;
@property TSDocument *root;
- (id)fullSplitWindow;
- (id)textView;
@property NSWindow *logWindow;
@property (weak) NSWindow *typesetReturnWindow;
@property (weak) NSResponder *typesetReturnResponder;
@property TestDivider *fullSplitDivider;
@property TestPDFView *myPDFKitView;
@property NSTextView *textView1, *textView2;
@property NSTextField *consoleField;
@end
@implementation TSDocument
- (id)fullSplitWindow { return fullSplitWindow; }
- (id)textView { return textView; }
- (NSWindow *)textWindow { return textWindow; }
- (void)allocateSyncScanner { }
- (void)allocateSyncScannerOld { }
// The Preview here is not split: its one part takes the keyboard (the parts of a split Preview are
// checked in run-full-split-fold.py).
- (NSView *)fullSplitPreviewPart { return self.myPDFKitView; }
METHODS
// One of the two places that show the new PDF in the single window.
- (void)previewUpdated
{
    BOOL front = [SUD boolForKey: BringPdfFrontOnTypesetKey];
FINISH}
// The place that shows the new PDF in separate windows.
- (void)previewUpdatedInSeparateWindows
{
    BOOL front;
    NSInteger myFrontOnTypeset;
SEPARATE}
// The branch of -checkRootFile:forTask: that has the root obj typeset.
- (void)typesetRoot:(TSDocument *)obj
{
    HANDED
    [obj doJob];
    HANDED_END
}
// -doJob: as far as it matters here: it records, and when the file has a root, its save (finished at
// once for a saved document) has the root typeset.
- (void)doJob
{
    if (! self.fileIsTex)
        return;
    [self recordTypesetReturn];
    if (self.root)
        [self typesetRoot:self.root];
}
@end

static TestWindow *window(void) {
    TestWindow *w = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400) styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    w.shown = YES;
    return w;
}
static TSDocument *document(void) {
    TSDocument *d = [TSDocument new];
    TestWindow *full = window();
    d->fullSplitWindow = full;
    d->textWindow = window(); ((TestWindow *)d->textWindow).shown = NO;   // hidden in the single window
    d->outputWindow = window();
    d.logWindow = window();
    d.fullSplitDivider = [TestDivider new];
    NSView *source = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 400)];
    d.textView1 = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 200, 300, 200)];
    d.textView2 = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    // The lower part of a split source, in its own scroll view as -splitWindow: makes it.
    NSScrollView *lower = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    lower.documentView = d.textView2;
    [source addSubview:d.textView1]; [source addSubview:lower];
    d->textView = d.textView1;
    d.fileIsTex = YES;
    d.myPDFKitView = [[TestPDFView alloc] initWithFrame:NSMakeRect(300, 0, 300, 400)];
    [full.contentView addSubview:source]; [full.contentView addSubview:d.myPDFKitView];
    d.consoleField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 22)];
    [d->outputWindow.contentView addSubview:d.consoleField];
    return d;
}
// A document in separate windows: a source window with a split source, a Preview window, the console
// and the log.
static TSDocument *separateDocument(void) {
    TSDocument *d = document();
    ((TestWindow *)d->fullSplitWindow).shown = NO;
    d->fullSplitWindow = nil;
    ((TestWindow *)d->textWindow).shown = YES;
    NSView *source = d.textView1.superview;
    [source removeFromSuperview];
    [d->textWindow.contentView addSubview:source];
    d.pdfKitWindow = window();
    [d.myPDFKitView removeFromSuperview];
    [d.pdfKitWindow.contentView addSubview:d.myPDFKitView];
    return d;
}
static void setting(NSInteger value) {
    [SUD setInteger:value forKey:BringFrontOnTypesetKey];
    [SUD setBool:value != 1 forKey:BringPdfFrontOnTypesetKey];   // as -afterTypesettingChanged:
}
// The job begins with the keyboard in this window and part, then the keyboard moves on while TeX runs.
static void begin(TSDocument *d, NSWindow *w, NSResponder *r) {
    gKey = w;
    if (r) [w makeFirstResponder:r];
    [d recordTypesetReturn];
    [w makeFirstResponder:nil];
    [d->fullSplitWindow makeFirstResponder:nil];
    gKey = nil;
    [gFronted removeAllObjects];
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(keyWindow)), (IMP)TestKeyWindow);
    method_setImplementation(class_getInstanceMethod(NSDocumentController.class, @selector(documents)), (IMP)TestDocuments);
    gFronted = [NSMutableArray new];
    TSDocument *d = document();
    gDocuments = @[d];
    NSWindow *full = d->fullSplitWindow;

    setting(2);
    begin(d, full, d.textView1);
    [d previewUpdated];
    CHECK(gFronted.firstObject == full && gKey == full, "the single window comes forward");
    CHECK(full.firstResponder == d.textView1, "the keyboard returns to the source");

    begin(d, full, d.textView2);
    [d previewUpdated];
    CHECK(full.firstResponder == d.textView2, "the keyboard returns to the part of a split source it was in");

    begin(d, full, d.myPDFKitView);
    [d previewUpdated];
    CHECK(full.firstResponder == d.myPDFKitView, "a job begun in the Preview returns to the Preview");

    d.fullSplitDivider.previewFolded = YES;
    begin(d, full, d.textView1);
    [d previewUpdated];
    CHECK(full.firstResponder == d.textView1, "with the Preview folded away the keyboard returns to the source");
    d.fullSplitDivider.previewFolded = NO;

    begin(d, d->outputWindow, d.consoleField);
    [d previewUpdated];
    CHECK(gFronted.count == 2 && gFronted[0] == full && gFronted[1] == d->outputWindow && gKey == d->outputWindow,
          "a job begun in the console brings the single window forward and returns to the console");
    NSResponder *f = d->outputWindow.firstResponder;
    CHECK([f isKindOfClass:NSTextView.class] && [(NSTextView *)f isFieldEditor] && [(NSTextView *)f delegate] == (id)d.consoleField,
          "the keyboard returns to the input field of the console");

    begin(d, d.logWindow, nil);
    [d previewUpdated];
    CHECK(gFronted.lastObject == d.logWindow && gKey == d.logWindow, "a job begun in the log returns to the log");

    // A window of no document, such as Settings: the Preview takes the keyboard as before.
    TestWindow *settings = window();
    NSTextView *settingsField = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [settings.contentView addSubview:settingsField];
    begin(d, settings, settingsField);
    [d previewUpdated];
    CHECK(gFronted.count == 1 && gKey == full && full.firstResponder == d.myPDFKitView,
          "a job begun in a window of no document gives the keyboard to the Preview");

    // Closed while TeX ran.
    begin(d, d.logWindow, nil);
    ((TestWindow *)d.logWindow).shown = NO;
    [d previewUpdated];
    CHECK(gFronted.count == 1 && full.firstResponder == d.myPDFKitView, "a window closed while TeX ran is not brought back");
    ((TestWindow *)d.logWindow).shown = YES;

    // The part was hidden while TeX ran.
    begin(d, full, d.textView2);
    d.textView2.hidden = YES;
    [d previewUpdated];
    CHECK(full.firstResponder == d.myPDFKitView, "a hidden part does not take the keyboard; the Preview takes it");
    d.textView2.hidden = NO;

    // The source was unsplit while TeX ran: the lower part is taken out of the window, as -splitWindow:
    // takes out its scroll view, and is kept.
    NSScrollView *lower = d.textView2.enclosingScrollView;
    NSView *source = lower.superview;
    begin(d, full, d.textView2);
    [lower removeFromSuperview];
    [full makeFirstResponder:d.textView1];
    [full makeFirstResponder:nil];
    [d previewUpdated];
    CHECK(full.firstResponder == d.myPDFKitView, "after the source was unsplit the Preview takes the keyboard");
    d.fullSplitDivider.previewFolded = YES;
    begin(d, full, d.textView2);
    [d previewUpdated];
    CHECK(full.firstResponder == d.textView1, "after the source was unsplit, with the Preview folded away, the source takes the keyboard");
    d.fullSplitDivider.previewFolded = NO;
    [source addSubview:lower];

    // "Activate Preview": the Preview takes the keyboard as before, also with the Preview folded it stays out.
    setting(0);
    begin(d, full, d.textView1);
    [d previewUpdated];
    CHECK(full.firstResponder == d.myPDFKitView, "Activate Preview gives the keyboard to the Preview");
    d.fullSplitDivider.previewFolded = YES;
    begin(d, full, d.textView1);
    [d previewUpdated];
    CHECK(full.firstResponder != d.myPDFKitView, "Activate Preview leaves a folded Preview without the keyboard");
    d.fullSplitDivider.previewFolded = NO;

    // A file typeset as the root of another file, both in the single window: the root window comes
    // forward, and the keyboard returns to the other file, although the root window is key while the
    // root starts, as when TeXShop opens the root to typeset it.
    setting(2);
    TSDocument *child = document();
    gDocuments = @[d, child];
    child.root = d;
    gKey = child->fullSplitWindow;
    [child->fullSplitWindow makeFirstResponder:child.textView2];
    [child recordTypesetReturn];
    gKey = full;
    [full makeFirstResponder:d.textView1];
    [child typesetRoot:d];
    [full makeFirstResponder:nil];
    [child->fullSplitWindow makeFirstResponder:nil];
    gKey = nil; [gFronted removeAllObjects];
    [d previewUpdated];
    CHECK(gFronted.count == 2 && gFronted[0] == full && gFronted[1] == child->fullSplitWindow && gKey == child->fullSplitWindow,
          "the root comes forward and the window of the file typeset from takes the keyboard back");
    CHECK(child->fullSplitWindow.firstResponder == child.textView2, "the keyboard returns to the part of the file typeset from");
    CHECK(full.firstResponder != d.textView1, "the root does not take the keyboard into its own source");
    CHECK(! d.typesetReturnHandedOver, "the hand-over ends when the root has been asked to typeset");

    // The file typeset from was unsplit while its root was typeset: its Preview takes the keyboard, or its
    // source when its Preview is folded away.
    for (int folded = 0; folded < 2; folded++) {
        child.fullSplitDivider.previewFolded = folded;
        NSScrollView *childLower = child.textView2.enclosingScrollView;
        NSView *childSource = childLower.superview;
        gKey = child->fullSplitWindow;
        [child->fullSplitWindow makeFirstResponder:child.textView2];
        [child recordTypesetReturn];
        [child typesetRoot:d];
        [childLower removeFromSuperview];
        [child->fullSplitWindow makeFirstResponder:nil];
        gKey = nil; [gFronted removeAllObjects];
        [d previewUpdated];
        CHECK(gKey == child->fullSplitWindow
              && child->fullSplitWindow.firstResponder == (folded ? (NSResponder *)child.textView1 : (NSResponder *)child.myPDFKitView),
              folded ? "the file typeset from, unsplit, with its Preview folded away gives the keyboard to its source"
                     : "the file typeset from, unsplit, gives the keyboard to its Preview");
        CHECK(full.firstResponder != d.myPDFKitView && full.firstResponder != d.textView1, "the root keeps out of it");
        [childSource addSubview:childLower];
    }
    child.fullSplitDivider.previewFolded = NO;

    // Later the root is typeset from its own source: it returns to its own source.
    begin(d, full, d.textView1);
    [d previewUpdated];
    CHECK(full.firstResponder == d.textView1, "a root typeset from its own source afterwards returns to its own source");

    // A root that does not start (not a TeX file) does not keep the hand-over for its next own typesetting.
    d.fileIsTex = NO;
    gKey = child->fullSplitWindow;
    [child->fullSplitWindow makeFirstResponder:child.textView2];
    [child recordTypesetReturn];
    [child typesetRoot:d];
    d.fileIsTex = YES;
    gKey = full;
    [full makeFirstResponder:d.textView1];
    [d doJob];
    [full makeFirstResponder:nil];
    gKey = nil; [gFronted removeAllObjects];
    [d previewUpdated];
    CHECK(gKey == full && full.firstResponder == d.textView1, "a root that did not start records its own next typesetting");

    // A root of a root: A has B as root, B has C. B is typeset for A and has C typeset for itself at
    // once; C returns to A.
    TSDocument *a = document(), *b = document(), *c = document();
    a.root = b; b.root = c;
    gDocuments = @[a, b, c];
    gKey = a->fullSplitWindow;
    [a->fullSplitWindow makeFirstResponder:a.textView2];
    [a recordTypesetReturn];
    gKey = b->fullSplitWindow;    // B was opened to be typeset
    [b->fullSplitWindow makeFirstResponder:b.textView1];
    [a typesetRoot:b];
    [a->fullSplitWindow makeFirstResponder:nil];
    gKey = nil; [gFronted removeAllObjects];
    [c previewUpdated];
    CHECK(gKey == a->fullSplitWindow && a->fullSplitWindow.firstResponder == a.textView2,
          "the root of a root returns to the file typesetting began in");
    CHECK(! b.typesetReturnHandedOver && ! c.typesetReturnHandedOver, "the hand-overs end on the way back");

    // The same from a file in separate windows.
    TSDocument *separate = document();
    ((TestWindow *)separate->textWindow).shown = YES;
    ((TestWindow *)separate->fullSplitWindow).shown = NO;
    NSTextView *separateText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [separate->textWindow.contentView addSubview:separateText];
    separate.root = d;
    gDocuments = @[d, separate];
    gKey = separate->textWindow;
    [separate->textWindow makeFirstResponder:separateText];
    [separate recordTypesetReturn];
    [separate typesetRoot:d];
    [separate->textWindow makeFirstResponder:nil];
    gKey = nil; [gFronted removeAllObjects];
    [d previewUpdated];
    CHECK(gKey == separate->textWindow && separate->textWindow.firstResponder == separateText,
          "a root in the single window returns to the source window of a file in separate windows");

    // Separate windows. The child chap has the root main, both in separate windows, and Command-T is
    // pressed in the lower part of the split source of chap. main was typeset before from its own source
    // window, so its WindowAfterTypeset is that window.
    setting(2);
    TSDocument *main = separateDocument(), *chap = separateDocument();
    chap.root = main;
    gDocuments = @[main, chap];
    main->WindowAfterTypeset = main->textWindow;
    gKey = chap->textWindow;
    [chap->textWindow makeFirstResponder:chap.textView2];
    [chap doJob];
    [chap->textWindow makeFirstResponder:nil];
    gKey = main.pdfKitWindow; [gFronted removeAllObjects];
    [main previewUpdatedInSeparateWindows];
    CHECK(gFronted.count == 2 && gFronted[0] == main.pdfKitWindow && gFronted[1] == chap->textWindow && gKey == chap->textWindow,
          "separate windows: the Preview of the root comes forward, then the source window of the child takes the keyboard");
    CHECK(chap->textWindow.firstResponder == chap.textView2, "separate windows: the keyboard returns to the part of the child it was in");
    CHECK(! [gFronted containsObject:main->textWindow], "separate windows: the source window of the root is not brought forward");

    // The root was closed and is opened to be typeset: it has no WindowAfterTypeset, and its source window
    // is key while it starts. The upper part of chap takes the keyboard back.
    TSDocument *reopened = separateDocument();
    chap.root = reopened;
    gDocuments = @[reopened, chap];
    gKey = chap->textWindow;
    [chap->textWindow makeFirstResponder:chap.textView1];
    [chap recordTypesetReturn];
    gKey = reopened->textWindow;
    [reopened->textWindow makeFirstResponder:reopened.textView1];
    [chap typesetRoot:reopened];
    [chap->textWindow makeFirstResponder:nil];
    gKey = reopened.pdfKitWindow; [gFronted removeAllObjects];
    [reopened previewUpdatedInSeparateWindows];
    CHECK(gKey == chap->textWindow && chap->textWindow.firstResponder == chap.textView1,
          "separate windows: a root opened to be typeset returns to the child, not leaving the keyboard in its Preview");

    // The source window of chap was closed while TeX ran: the Preview of the root keeps the keyboard,
    // the source window of the root does not take it.
    chap.root = main;
    gDocuments = @[main, chap];
    gKey = chap->textWindow;
    [chap->textWindow makeFirstResponder:chap.textView2];
    [chap doJob];
    ((TestWindow *)chap->textWindow).shown = NO;
    gKey = main.pdfKitWindow; [gFronted removeAllObjects];
    [main previewUpdatedInSeparateWindows];
    CHECK(gFronted.count == 1 && gKey == main.pdfKitWindow, "separate windows: with the child closed the Preview of the root keeps the keyboard");
    ((TestWindow *)chap->textWindow).shown = YES;

    // main typeset from the lower part of its own source window afterwards, and the upper part clicked
    // while TeX ran: as before, its own source window comes back as it is.
    begin(main, main->textWindow, main.textView2);
    [main->textWindow makeFirstResponder:main.textView1];
    gKey = main.pdfKitWindow;
    [main previewUpdatedInSeparateWindows];
    CHECK(gFronted.count == 2 && gFronted[1] == main->textWindow && gKey == main->textWindow
          && main->textWindow.firstResponder == main.textView1,
          "separate windows: a root typeset from its own source window afterwards returns to that window as before");
    // From its console, as before.
    main->WindowAfterTypeset = main->outputWindow;
    begin(main, main->outputWindow, main.consoleField);
    gKey = main.pdfKitWindow;
    [main previewUpdatedInSeparateWindows];
    CHECK(gFronted.count == 2 && gFronted[1] == main->outputWindow, "separate windows: a job begun in the console returns to the console as before");
    // From its Preview window, as before: the Preview keeps the keyboard.
    main->WindowAfterTypeset = main.pdfKitWindow;
    begin(main, main.pdfKitWindow, main.myPDFKitView);
    gKey = main.pdfKitWindow;
    [main previewUpdatedInSeparateWindows];
    CHECK(gFronted.count == 1 && gKey == main.pdfKitWindow, "separate windows: a job begun in the Preview stays in the Preview as before");
    main->WindowAfterTypeset = main->textWindow;

    // "Activate Preview" and "Continue editing" are unchanged for a child: the Preview comes forward and
    // keeps the keyboard, or nothing comes forward.
    for (NSInteger value = 0; value < 2; value++) {
        setting(value);
        gKey = chap->textWindow;
        [chap->textWindow makeFirstResponder:chap.textView2];
        [chap doJob];
        gKey = chap->textWindow; [gFronted removeAllObjects];
        [main previewUpdatedInSeparateWindows];
        CHECK(value == 0 ? (gFronted.count == 1 && gFronted[0] == main.pdfKitWindow && gKey == main.pdfKitWindow)
                         : (gFronted.count == 0 && gKey == chap->textWindow),
              value == 0 ? "separate windows: Activate Preview leaves the keyboard in the Preview of the root"
                         : "separate windows: Continue editing brings nothing forward");
    }
    setting(2);

    if (failures) return 1;
    puts("PASS: Return to the original window brings the keyboard back in the single window and in separate windows");
} return 0; }
'''
program = program.replace('METHODS', methods).replace('SEPARATE', separate_finish).replace('FINISH', mutated_finish).replace('HANDED_END', handed_end).replace('HANDED', handed)
verify_embedded(program, fragments)

with tempfile.TemporaryDirectory(prefix='texshop-typeset-return-') as tmp:
    src, exe = Path(tmp) / 'test.m', Path(tmp) / 'test'
    src.write_text(program)
    built = subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-w', '-fobjc-arc', '-framework', 'Cocoa',
                            str(src), '-o', str(exe)], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    home = Path(tmp) / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=tmp + '/')
    result = subprocess.run([str(exe)], env=env, capture_output=True, text=True, timeout=120)
    out = result.stdout + result.stderr
    if args.mutation:
        # The checks of the sources print their FAIL lines here; the probe's own must end it with a failed check.
        probe_failed = require_failed_check(args.mutation, result)
        if not probe_failed and not failures:
            print(out, end='')
            raise SystemExit(f'FAIL: mutation {args.mutation} was not detected')
        lines = ['FAIL: ' + f for f in failures] + [l for l in out.splitlines() if l.startswith('FAIL')]
        print(f'PASS: detected mutation {args.mutation}: {lines[0]}')
    else:
        if result.returncode or failures:
            raise SystemExit(f'exit {result.returncode}\n' + out)
        print(out.strip().splitlines()[-1])
