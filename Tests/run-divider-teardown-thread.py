#!/usr/bin/env python3
"""The dividers of a closed document leave its windows on the main thread (#107).

The last reference to a closed TSDocument can go away on another thread, such as the queue of
NSDocument's file presenting. The divider of the single window (TSFullSplitDivider) and the
dividers of parts one above the other or side by side (TSPreviewSplitDivider) then go with it.
AppKit throws when constraints are deactivated off the main thread, and wants views taken out
of their window and event monitors removed there too.

A document that closes tears its dividers down on the main thread (-[TSDocument close]): the
minimum widths, the tab of a side folded away and the marks over the dividers leave the window
at once. A divider that goes away on another thread without that leaves the window on the main
thread afterwards, and raises nothing.

The document itself, gone on another thread, hands the objects its instance variables hold
strongly (its windows, their views, controllers and dividers) to the main thread, where its windows
are closed and those objects go away; its weak properties are not read.

The production TSFullSplitDivider.m and TSPreviewSplitDivider.m run unchanged on split views in
a window that is never ordered on screen, and so does TSStrongObjectIvars of TSDocument.m on a
class that holds views as TSDocument does.
"""
import argparse, os, re, subprocess, sys, tempfile
from mutation_outcome import broken, require_failed_check, replace_counted
from pathlib import Path
from source_tree import include_args, source_file

MUTATIONS = {
    # Everything the divider put into the window leaves it on the thread where it goes away.
    'any-thread': ('TSPreviewSplitDivider.m',
        '    if (NSThread.isMainThread)\n        work(context);\n    else\n        dispatch_async_f(dispatch_get_main_queue(), context, work);\n',
        '    work(context);\n'),
    # A divider torn down still has its minimum widths in the window.
    'teardown-keeps-widths': ('TSFullSplitDivider.m',
        '    NSMutableArray<NSLayoutConstraint *> *constraints = [[NSMutableArray alloc] initWithArray:_minimumWidths ?: @[]];\n',
        '    NSMutableArray<NSLayoutConstraint *> *constraints = [[NSMutableArray alloc] init];\n'),
    # A divider that goes away without being torn down leaves its mark in the window.
    'dealloc-leaves-mark': ('TSPreviewSplitDivider.m',
        '    if (!_tornDown)\n        [self takeOutOfWindow];\n', ''),
    # Closing a document does not tear its dividers down.
    'close-keeps-full-split': ('TSDocument.m', '    [self.fullSplitDivider tearDown];\n', ''),
    'close-keeps-source-split': ('TSDocument.m', '    [self.sourceSplitDivider tearDown];\n', ''),
    'close-keeps-preview-split': ('TSDocument.m', '    [self.pdfKitWindow.previewSplitDivider tearDown];\n', ''),
    # A document gone on another thread lets its windows and views go there too.
    'document-releases-anywhere': ('TSDocument.m',
        '    TSLetGoOnMainThread(TSDocumentHandOver(self, ! NSThread.isMainThread), TSDocumentLetGo);\n',
        '    TSLetGoOnMainThread(TSDocumentHandOver(self, NO), TSDocumentLetGo);\n'),
    'windows-closed-anywhere': ('TSDocument.m',
        '    [objects[@"_pdfKitWindow"] close];\n    [objects[@"_htmlWindow"] close];\n', ''),
    # The weak properties are read and held as well.
    'weak-held': ('TSDocument.m',
        "        if (type == NULL || type[0] != '@' || name == nil || [weak containsObject:name])\n",
        "        if (type == NULL || type[0] != '@' || name == nil)\n"),
    # What is handed over to the main thread is still held here, and can go away here last (#107, second audit).
    'ivars-kept': ('TSDocument.m',
        '        if (clear)\n            object_setIvarWithStrongDefault(object, ivars[i], nil);\n', ''),
    # The parts of a drag going on are held on the other thread.
    'drag-parts-kept': ('TSPreviewSplitDivider.m', '    _dragParts = nil;\n    _mark = nil;\n', '    _mark = nil;\n'),
    'divider-keeps-widths': ('TSFullSplitDivider.m', '    _minimumWidths = @[];\n    _revealTabPlacement = nil;\n', '    _revealTabPlacement = nil;\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
names = ('TSFullSplitDivider.m', 'TSPreviewSplitDivider.m', 'TSDocument.m')
text = {name: source_file(root, name).read_text(encoding='utf-8') for name in names}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    text[name] = replace_counted(text[name], old, new, args.mutation)

failures = []
def check(ok, what):
    print(('PASS: ' if ok else 'FAIL: ') + what)
    if not ok:
        failures.append(what)

# -[TSDocument close] tears down every divider of the document, before NSDocument closes it.
document = text['TSDocument.m']
start = document.index('\n- (void)close\n') + 1
close = document[start:document.index('\n}\n', start) + 3]
super_close = close.find('[super close];')
for call in ('[self.fullSplitDivider tearDown];', '[self.sourceSplitDivider tearDown];',
             '[self.pdfKitWindow.previewSplitDivider tearDown];'):
    at = close.find(call)
    check(0 <= at < super_close, f'closing a document calls {call}')

# -[TSDocument dealloc] closes the windows and lets the objects it holds go on the main thread.
start = document.index('\n- (void)dealloc\n') + 1
dealloc = document[start:document.index('\n}\n', start) + 3]
def function(head):
    start = document.index(head)
    return document[start:document.index('\n}\n', start) + 3]
hand_over = function('static void *TSDocumentHandOver(TSDocument *document, BOOL everything)\n')
let_go = function('static void TSDocumentLetGo(void *context)\n')
check('    TSLetGoOnMainThread(TSDocumentHandOver(self, ! NSThread.isMainThread), TSDocumentLetGo);\n' in dealloc
      and 'TSStrongObjectIvars(document, [TSDocument class], YES, held);' in hand_over and 'objects[@"held"] = held;' in hand_over,
      'a document gone on another thread hands what it holds over to the main thread')
check('[objects[@"_pdfKitWindow"] close];' in let_go and '[objects[@"_htmlWindow"] close];' in let_go
      and 'close]' not in dealloc and 'invalidate]' not in dealloc,
      'a document stops its timers and closes its Preview and HTML windows on the main thread when it goes away')
# The variables it stops are those of properties of TSDocument.h, made by the compiler.
header = source_file(root, 'TSDocument.h').read_text(encoding='utf-8')
start = document.index('static const char *const TSDocumentStoppedVariables[] = {')
stopped = re.findall(r'"(_\w+)"', document[start:document.index('};', start)])
check(len(stopped) == 5 and all(re.search(r'@property \([^)]*\)[\w\s]*\*\s*' + name[1:] + r'\b', header) for name in stopped)
      and '@synthesize' not in document and all(name in let_go for name in stopped),
      'the variables a document stops are those of its properties')
strong_ivars = function('static void TSStrongObjectIvars(id object, Class cls, BOOL clear, NSMutableArray *held)\n')

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSFullSplitDivider.h"
#import "TSPreviewSplitDivider.h"
#import <objc/runtime.h>

STRONG_IVARS

static int failed;
static void Check(BOOL ok, NSString *what) {
    printf("%s: %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    fflush(stdout);
    if (!ok) failed = 1;
}

static NSWindow *window;
static NSSplitView *NewSplitView(BOOL vertical) {
    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 700)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:window.contentView.bounds];
    split.vertical = vertical;
    split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [split addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 700)]];
    [split addSubview:[[NSView alloc] initWithFrame:NSMakeRect(500, 0, 500, 700)]];
    [window.contentView addSubview:split];
    [split adjustSubviews];
    [window.contentView layoutSubtreeIfNeeded];
    return split;
}

static NSArray<NSLayoutConstraint *> *MinimumWidths(NSSplitView *split) {
    NSMutableArray *found = [NSMutableArray array];
    for (NSView *side in split.subviews)
        for (NSLayoutConstraint *constraint in side.constraints)
            if ([constraint.identifier isEqualToString:@"TSFullSplitMinimumWidth"] && constraint.active)
                [found addObject:constraint];
    return found;
}

// The views the dividers put over a split view: beside it, in its superview.
static NSArray<NSView *> *Over(NSSplitView *split) {
    NSMutableArray *found = [NSMutableArray array];
    for (NSView *view in split.superview.subviews)
        if (view != split)
            [found addObject:view];
    return found;
}

static void RunMainQueue(void) {
    for (int i = 0; i < 5; i++)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

// Lets go of the last reference to an object on another thread, and tells whether it went away
// there and what was raised.
static NSString *ReleaseOffMain(id __strong *object, BOOL *gone) {
    __block id held = *object;
    *object = nil;
    __weak id weak = held;
    __block NSString *raised = nil;
    __block BOOL offMain = NO;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        offMain = !NSThread.isMainThread;
        @try {
            held = nil;
        } @catch (NSException *exception) {
            raised = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
        }
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    *gone = offMain && weak == nil;
    return raised;
}

// An object that tells on which thread it went away. Not a view: AppKit can keep a view a moment longer on the
// main thread, whichever thread let go of it last.
static BOOL watchedGone, watchedOnMain;
@interface Watched : NSObject
@end
@implementation Watched
- (void)dealloc { watchedGone = YES; watchedOnMain = NSThread.isMainThread; }
@end
// Holds views as TSDocument does, in an instance variable and in a strong property, and an object in a
// weak property; gone, it hands what it holds to the main thread as -[TSDocument dealloc] does.
@interface Holder : NSObject {
@public
    NSObject *_outlet;
}
@property (strong) NSView *strongView;
@property (weak) NSObject *weakOne;
@end
static void ReleaseHeld(void *context) { (void)(__bridge_transfer NSArray *)context; }

// On another thread, waits until the main thread has run what was handed over to it: the order in which
// what is held here would go away here last (#107, second audit).
static void WaitForMainQueue(void) {
    if (NSThread.isMainThread)
        return;
    dispatch_semaphore_t ran = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{ dispatch_semaphore_signal(ran); });
    dispatch_semaphore_wait(ran, DISPATCH_TIME_FOREVER);
}

@implementation Holder
- (void)dealloc
{
    if (!NSThread.isMainThread) {
        NSMutableArray *held = [[NSMutableArray alloc] init];
        TSStrongObjectIvars(self, [Holder class], YES, held);
        void *context = (__bridge_retained void *)held;
        held = nil;
        TSLetGoOnMainThread(context, ReleaseHeld);
    }
    WaitForMainQueue();
}
@end

@interface TSFullSplitDivider (Handover)
- (void)takeOutOfWindow;
@end
@interface TSPreviewSplitDivider (Handover)
- (void)takeOutOfWindow;
@end
@interface OrderedFullSplitDivider : TSFullSplitDivider
@end
@implementation OrderedFullSplitDivider
- (void)takeOutOfWindow { [super takeOutOfWindow]; WaitForMainQueue(); }
@end
// What keeps a part of the Preview, as its window does: let go of on the main thread right after the divider
// has handed over what it holds.
static NSMutableArray *partKeeper;
@interface OrderedPreviewSplitDivider : TSPreviewSplitDivider
@end
@implementation OrderedPreviewSplitDivider
- (void)takeOutOfWindow
{
    [super takeOutOfWindow];
    if (!NSThread.isMainThread)
        dispatch_async(dispatch_get_main_queue(), ^{ partKeeper = nil; });
    WaitForMainQueue();
}
@end

// Goes away with the object it is attached to, and tells on which thread.
static int sentinelsOffMain, sentinelsGone;
@interface Sentinel : NSObject
@end
@implementation Sentinel
- (void)dealloc { sentinelsGone++; if (!NSThread.isMainThread) sentinelsOffMain++; }
@end
static char SentinelKey;
static void Attach(NSArray *objects) {
    for (id object in objects)
        objc_setAssociatedObject(object, &SentinelKey, [Sentinel new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Stands in for a part of the Preview: tells whether it was told to post its frame changes again, and on which
// thread it went away. Not a view, for the same reason as Watched.
static int partsOffMain, partsGone, partsPosting;
@interface FakePart : NSObject
@property (nonatomic) BOOL postsFrameChangedNotifications;
@end
@implementation FakePart
- (void)setPostsFrameChangedNotifications:(BOOL)posts { _postsFrameChangedNotifications = posts; if (posts) partsPosting++; }
- (void)dealloc { partsGone++; if (!NSThread.isMainThread) partsOffMain++; }
@end

// Lets go of the last reference on another thread while the main thread runs its queue, so that what the
// object hands over can run there before the object is gone.
static void ReleaseOffMainFirst(id __strong *object) {
    __block id held = *object;
    *object = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        held = nil;
        dispatch_semaphore_signal(done);
    });
    while (dispatch_semaphore_wait(done, DISPATCH_TIME_NOW) != 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    RunMainQueue();
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];

    // The divider of the single window, gone on another thread without a teardown.
    NSSplitView *split = NewSplitView(YES);
    id divider = nil;
    @autoreleasepool {
        divider = [[TSFullSplitDivider alloc] initWithSplitView:split sourceView:split.subviews.firstObject];
        [divider fold:YES];
    }
    NSArray *widths = MinimumWidths(split);
    Check(widths.count == 2, @"the single window has a minimum width on each side");
    Check(Over(split).count >= 2, @"the single window has the mark and the tab of the folded source over its divider");
    BOOL gone = NO;
    NSString *raised = ReleaseOffMain(&divider, &gone);
    Check(gone, @"the divider of the single window goes away on another thread");
    Check(raised == nil, raised ? [@"nothing is raised when it goes there: " stringByAppendingString:raised]
                                : @"nothing is raised when it goes there");
    RunMainQueue();
    Check(MinimumWidths(split).count == 0, @"its minimum widths leave the window afterwards, on the main thread");
    Check(Over(split).count == 0, @"its mark and tab leave the window afterwards");

    // Torn down on the main thread when the document closes: everything leaves the window at once.
    split = NewSplitView(YES);
    @autoreleasepool {
        divider = [[TSFullSplitDivider alloc] initWithSplitView:split sourceView:split.subviews.firstObject];
        [divider fold:NO];
    }
    Check(MinimumWidths(split).count == 2 && Over(split).count >= 2, @"a second single window has its widths, mark and tab");
    [divider tearDown];
    Check(MinimumWidths(split).count == 0, @"a teardown takes the minimum widths out of the window at once");
    Check(Over(split).count == 0, @"a teardown takes the mark and the tab out of the window at once");
    [divider tearDown];
    [divider restore];
    [divider fold:YES];
    Check(Over(split).count == 0, [NSString stringWithFormat:@"a divider torn down puts nothing back into the window%@", Over(split).count ? Over(split).description : @""]);
    raised = ReleaseOffMain(&divider, &gone);
    Check(gone && raised == nil, @"a divider torn down goes away on another thread without raising");

    // The divider of parts of the source or of the Preview, one above the other.
    for (int torn = 0; torn < 2; torn++) {
        split = NewSplitView(NO);
        @autoreleasepool {
            divider = [[TSPreviewSplitDivider alloc] initWithSplitView:split];
        }
        Check(Over(split).count == 1, @"the parts have the mark over their divider");
        if (torn) {
            [divider tearDown];
            Check(Over(split).count == 0, @"a teardown takes the mark of the parts out of the window at once");
        }
        raised = ReleaseOffMain(&divider, &gone);
        Check(gone && raised == nil, @"the divider of the parts goes away on another thread without raising");
        RunMainQueue();
        Check(Over(split).count == 0, @"the mark of the parts leaves the window, on the main thread");
    }
    // What a document holds goes away on the main thread, also when the main thread is done with it first.
    NSObject *target = [NSObject new];
    id holder = nil;
    @autoreleasepool {
        Holder *h = [Holder new];
        h->_outlet = [Watched new];
        h.strongView = [[NSView alloc] initWithFrame:NSZeroRect];
        h.weakOne = target;
        NSMutableArray *strong = [NSMutableArray array];
        TSStrongObjectIvars(h, [Holder class], NO, strong);
        Check(strong.count == 2 && [strong containsObject:h->_outlet] && [strong containsObject:h.strongView],
              @"the objects held strongly are found, in instance variables and strong properties");
        Check(![strong containsObject:target], @"an object in a weak property is not held");
        holder = h;
    }
    ReleaseOffMainFirst(&holder);
    Check(watchedGone && watchedOnMain, @"what a document holds goes away on the main thread, even when the main thread runs first");

    // The dividers hand what they put into the window over: nothing of it goes away on the other thread,
    // even when the main thread is done with it before the divider is gone.
    split = NewSplitView(YES);
    @autoreleasepool {
        divider = [[OrderedFullSplitDivider alloc] initWithSplitView:split sourceView:split.subviews.firstObject];
        [divider fold:YES];
    }
    // The minimum widths: once deactivated, only the divider holds them.
    @autoreleasepool {
        Attach(MinimumWidths(split));
    }
    sentinelsGone = sentinelsOffMain = 0;
    ReleaseOffMainFirst(&divider);
    Check(sentinelsGone == 2 && sentinelsOffMain == 0,
          [NSString stringWithFormat:@"the minimum widths of the single window go away on the main thread (%d of 2, %d on another thread)",
           sentinelsGone, sentinelsOffMain]);
    Check(Over(split).count == 0, @"its mark and tab leave the window");
    split = NewSplitView(NO);
    @autoreleasepool {
        divider = [[OrderedPreviewSplitDivider alloc] initWithSplitView:split];
    }
    ReleaseOffMainFirst(&divider);
    Check(Over(split).count == 0, @"the mark of the parts leaves the window when the main thread runs first");

    // The parts of the Preview, quiet during a drag and held by the drag going on, go away on the main thread.
    split = NewSplitView(NO);
    FakePart *quiet = [FakePart new], *dragged = [FakePart new];
    @autoreleasepool {
        divider = [[OrderedPreviewSplitDivider alloc] initWithSplitView:split];
        id anchor = [NSClassFromString(@"TSPreviewSplitAnchor") new];
        [anchor setValue:@YES forKey:@"quiet"];
        [(NSMapTable *)[divider valueForKey:@"anchors"] setObject:anchor forKey:quiet];
        [divider setValue:@[dragged] forKey:@"dragParts"];
    }
    partsGone = partsOffMain = partsPosting = 0;
    partKeeper = [NSMutableArray arrayWithObject:quiet];
    quiet = nil;
    dragged = nil;
    ReleaseOffMainFirst(&divider);
    Check(partsPosting == 1, @"a part quiet during a drag posts its frame changes again");
    Check(partsGone == 2 && partsOffMain == 0,
          [NSString stringWithFormat:@"the parts of the Preview go away on the main thread (%d of 2, %d on another thread)", partsGone, partsOffMain]);
    return failed;
} }
'''

with tempfile.TemporaryDirectory(prefix='texshop-divider-teardown-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program.replace('STRONG_IVARS', strong_ivars), encoding='utf-8')
    for name in ('TSFullSplitDivider.m', 'TSPreviewSplitDivider.m'):
        (tmp / name).write_text(text[name], encoding='utf-8')
    build = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz',
                            *include_args(root), '-I', str(root / 'Tests'), str(tmp / 'probe.m'),
                            str(tmp / 'TSFullSplitDivider.m'), str(tmp / 'TSPreviewSplitDivider.m'),
                            str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'),
                            str(source_file(root, 'globals.m')), '-o', str(tmp / 'probe')],
                           capture_output=True, text=True)
    if build.returncode:
        print(build.stderr, file=sys.stderr)
        broken('the probe could not be built')
    home = tmp / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=120,
                            env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp) + '/'})
    print(result.stdout, end='')
    if result.returncode and 'FAIL:' not in result.stdout:
        # A crash (an exception thrown out of a block on another thread) is a failed check too.
        reason = [line for line in result.stderr.splitlines() if 'reason' in line or 'terminating' in line]
        print('FAIL: the probe stopped (status %d): %s' % (result.returncode, ' / '.join(reason[-2:]) or 'no output'))
        failures.append('probe stopped')
    elif result.returncode:
        failures.append('probe')

if args.mutation:
    if not failures:
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}')
elif failures:
    sys.exit('FAIL')
