#!/usr/bin/env python3
"""Settings › Typesetting › After Typesetting › "Return to the original window" in the single window.

When the Preview is updated after typesetting, the single window comes forward and the keyboard goes
back to where it was when the job began: the source, in the part of a split source it was in, the
Preview, or a field of the window. A job begun in the console or the log returns to that window, as
with separate windows. A file typeset as the root of another one returns to the window of that other
file. Where the keyboard was is no longer there (the window was closed, the part is hidden, or it was
a window of no document, such as Settings), the Preview takes the keyboard as before, unless it is
folded away. With "Activate Preview" the Preview takes the keyboard as before.

The production methods -recordTypesetReturn, -setTypesetReturnWindow:responder:,
-holdsTypesetReturnWindow: and -returnAfterTypesetInFullSplitWindow of TSDocument-Jobs.m, the
statements of the place that shows the new PDF in the single window, and the statement that hands
the place over to the root in TSDocument-RootFile.m run on a probe document with real windows and
views, which are never ordered on screen. The calls from -doJob:, from both root branches, and the
unchanged separate-window code are checked in the sources. --mutation=NAME undoes one part, and the
test must then fail.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args

MUTATIONS = {
    'no-record': ('jobs', '\t[self recordTypesetReturn];\n', ''),
    'pref-ignored': ('jobs', '    if ([SUD integerForKey: BringFrontOnTypesetKey] != 2)\n        return NO;\n', ''),
    'no-return-call': ('jobs', '! [self returnAfterTypesetInFullSplitWindow] && ', ''),
    'any-window': ('jobs', '    if (! known)\n        return NO;\n', ''),
    'closed-window': ('jobs', '    if (window == nil || ! [window isVisible])\n', '    if (window == nil)\n'),
    'console-not-front': ('jobs', '    if (window != fullSplitWindow)\n        [window makeKeyAndOrderFront: self];\n', ''),
    'no-responder': ('jobs', '        [window makeFirstResponder: responder];\n', '        ;\n'),
    'hidden-responder': ('jobs', ' && ! [(NSView *)responder isHiddenOrHasHiddenAncestor])', ')'),
    'field-editor': ('jobs', '        responder = (NSResponder *)[(NSTextView *)responder delegate];\n', '        ;\n'),
    'only-own-windows': ('jobs', '            known = [(TSDocument *)document holdsTypesetReturnWindow: window];\n', '            ;\n'),
    'root-not-handed': ('root', '[obj setTypesetReturnWindow: self.typesetReturnWindow responder: self.typesetReturnResponder];', ';'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
original = {'jobs': (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='latin1'),
            'root': (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='latin1')}
text = dict(original)
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    assert old in text[name], args.mutation
    text[name] = text[name].replace(old, new)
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
# Both places that show the new PDF in the single window return the keyboard.
finish = ('                        if (front) {\n'
          '                            [fullSplitWindow makeKeyAndOrderFront: self];\n'
          '                            // A Preview folded away stays folded and does not take the keyboard.\n'
          '                            if (! [self returnAfterTypesetInFullSplitWindow] && ! [self.fullSplitDivider isFolded: NO])\n'
          '                                [fullSplitWindow makeFirstResponder:self.myPDFKitView];\n'
          '                        }\n')
mutated_finish = finish if args.mutation != 'no-return-call' else finish.replace(MUTATIONS['no-return-call'][1], '')
# The second, older copy is commented out; it is kept the same.
check(jobs.count(mutated_finish) == 2 and compiled(jobs).count(mutated_finish) == 1,
      'the place that shows the new PDF in the single window returns the keyboard')
# Separate windows keep their own code.
check(original['jobs'].count('''                        myFrontOnTypeset = [SUD integerForKey: BringFrontOnTypesetKey];
                        if (myFrontOnTypeset == 2)
                        {
                            if (WindowAfterTypeset == textWindow)
                                [self.textWindow makeKeyAndOrderFront: self];
''') == 1 and '        WindowAfterTypeset = [NSApplication.sharedApplication keyWindow];\n' in original['jobs'],
      'separate windows return as before')
# Both root branches hand the place over after the root was asked to typeset.
hand_over = '[obj setTypesetReturnWindow: self.typesetReturnWindow responder: self.typesetReturnResponder];'
branches = re.findall(r'task == RootForTexing\) \{(.*?)\} else if \(task == RootForOpening\)', compiled(rootfile), re.S)
check(len(branches) == 2 and all(hand_over in b and b.index(hand_over) > b.rindex('[obj doLatex1:nil]') for b in branches),
      'a file typeset as the root of another returns to the other file, in both root branches')

fragments = [('complete method: ' + sig, jobs, production_method(jobs, sig)) for sig in (
    '- (void) recordTypesetReturn\n', '- (void) setTypesetReturnWindow:(NSWindow *)window responder:(NSResponder *)responder\n',
    '- (BOOL) holdsTypesetReturnWindow:(NSWindow *)window\n', '- (BOOL) returnAfterTypesetInFullSplitWindow\n')]
methods = '\n'.join(f for _, _, f in fragments)
# The root hand-over runs as written; without it (mutation) the probe does nothing.
handed = hand_over if hand_over in rootfile else ';'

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
}
@property NSWindow *logWindow;
@property (weak) NSWindow *typesetReturnWindow;
@property (weak) NSResponder *typesetReturnResponder;
@property TestDivider *fullSplitDivider;
@property TestPDFView *myPDFKitView;
@property NSTextView *textView1, *textView2;
@property NSTextField *consoleField;
@end
@implementation TSDocument
METHODS
// One of the two places that show the new PDF in the single window.
- (void)previewUpdated
{
    BOOL front = [SUD boolForKey: BringPdfFrontOnTypesetKey];
FINISH}
// The branch of -checkRootFile:forTask: that has the root obj typeset.
- (void)typesetRoot:(TSDocument *)obj
{
    [obj recordTypesetReturn];
    HANDED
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
    [source addSubview:d.textView1]; [source addSubview:d.textView2];
    d.myPDFKitView = [[TestPDFView alloc] initWithFrame:NSMakeRect(300, 0, 300, 400)];
    [full.contentView addSubview:source]; [full.contentView addSubview:d.myPDFKitView];
    d.consoleField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 22)];
    [d->outputWindow.contentView addSubview:d.consoleField];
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

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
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

    // The part was hidden while TeX ran (the source was unsplit).
    begin(d, full, d.textView2);
    d.textView2.hidden = YES;
    [d previewUpdated];
    CHECK(full.firstResponder != d.textView2, "a hidden part does not take the keyboard");
    d.textView2.hidden = NO;

    // The part moved to another window while TeX ran.
    begin(d, full, d.textView2);
    [d.textView2 removeFromSuperview];
    [settings.contentView addSubview:d.textView2];
    [d previewUpdated];
    CHECK(settings.firstResponder != d.textView2 && full.firstResponder != d.textView2, "a part now in another window does not take the keyboard");
    [d.textView2 removeFromSuperview];
    [d.textView1.superview addSubview:d.textView2];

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
    // forward, and the keyboard returns to the other file. The root records itself first, as when
    // TeXShop opens it to typeset it.
    setting(2);
    TSDocument *child = document();
    gDocuments = @[d, child];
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

    // The same from a file in separate windows.
    TSDocument *separate = document();
    ((TestWindow *)separate->textWindow).shown = YES;
    ((TestWindow *)separate->fullSplitWindow).shown = NO;
    NSTextView *separateText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [separate->textWindow.contentView addSubview:separateText];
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

    if (failures) return 1;
    puts("PASS: Return to the original window brings the keyboard back in the single window");
} return 0; }
'''
program = program.replace('METHODS', methods).replace('FINISH', mutated_finish).replace('HANDED', handed)
verify_embedded(program, fragments)

with tempfile.TemporaryDirectory(prefix='texshop-typeset-return-') as tmp:
    src, exe = Path(tmp) / 'test.m', Path(tmp) / 'test'
    src.write_text(program)
    subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-w', '-fobjc-arc', '-framework', 'Cocoa',
                    str(src), '-o', str(exe)], check=True)
    home = Path(tmp) / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=tmp + '/')
    result = subprocess.run([str(exe)], env=env, capture_output=True, text=True, timeout=120)
    out = result.stdout + result.stderr
    if args.mutation:
        if result.returncode == 0 and not failures:
            raise SystemExit(f'mutation {args.mutation} was not detected\n' + out)
        lines = [l for l in out.splitlines() if l.startswith('FAIL:')] + ['FAIL: ' + f for f in failures]
        print('PASS: detected', args.mutation, '-', lines[0] if lines else f'exit {result.returncode}')
    else:
        if result.returncode or failures:
            raise SystemExit(f'exit {result.returncode}\n' + out)
        print(out.strip().splitlines()[-1])
