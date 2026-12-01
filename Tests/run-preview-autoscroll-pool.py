#!/usr/bin/env python3
"""A long text selection drag past the edge of a preview does not keep every page it scrolls past.

PDFKit follows a text selection drag in a loop of its own and scrolls with -autoscroll: of the clip
view while the pointer is outside the view. Nothing in that loop empties the autorelease pool, so the
pages drawn for each scroll stayed until the mouse button went up: a drag held below a preview made
the app gigabytes larger and slow. The clip view of the document preview and of the Experiment preview
is now marked, and -autoscroll: of NSClipView runs a marked clip view's scroll in an autorelease pool of
its own. PDFKit observes its clip view, so the clip view has the class key-value observing makes.

Checked here:
- the clip view of a preview is marked, also one that is observed, and -autoscroll: is hooked once;
- what -autoscroll: autoreleases for a marked clip view is released as it returns, and its answer is
  passed on; an unmarked clip view keeps the usual pool;
- the document preview and the Experiment preview change their clip view before PDFKit gets a mouse down;
- PDFKit's own selection loop, fed a drag held below a PDF view at 200% for some seconds, does not grow
  the process by more than a bound that the same drag without the mark goes far past.
No window is shown: the window is never ordered in, and the mouse events are posted to the application.
"""
from pathlib import Path
import argparse
import os
import re
import subprocess
import tempfile
from source_tree import include_args

HEADER = 'Sources/Preview/TSPreviewAutoscroll.h'
PREVIEW = 'Sources/Preview/MyPDFKitView.m'
EXPERIMENT = 'Sources/Preview/ScrapPDFKitView.m'
CALL = '    TSPreviewPoolAutoscroll(self.documentView.enclosingScrollView.contentView);\n'
MUTATIONS = {
    'no-pool': (HEADER, '            @autoreleasepool {\n                return ((BOOL (*)(__unsafe_unretained id, SEL, NSEvent *))original)(clip, sel, event);\n            }\n',
                '            return ((BOOL (*)(__unsafe_unretained id, SEL, NSEvent *))original)(clip, sel, event);\n'),
    'not-marked': (HEADER, '        objc_setAssociatedObject(clip, TSPreviewAutoscrollPoolKey(), @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);\n', '        ;\n'),
    'every-clip-view': (HEADER, '            if (!objc_getAssociatedObject(clip, key))\n', '            if (NO)\n'),
    'hooked-twice': (HEADER, '        if (objc_getAssociatedObject(NSClipView.class, key)) return;\n', ''),
    'preview-not-called': (PREVIEW, ' - (void) mouseDown: (NSEvent *) theEvent\n{\n' + CALL, ' - (void) mouseDown: (NSEvent *) theEvent\n{\n'),
    'experiment-not-called': (EXPERIMENT, '- (void)mouseDown:(NSEvent *)event\n{\n' + CALL, '- (void)mouseDown:(NSEvent *)event\n{\n'),
}
EXPECTED = {
    'no-pool': 'what -autoscroll: autoreleases is released as it returns',
    'not-marked': 'the clip view of a preview is marked',
    'every-clip-view': 'a clip view that is not marked keeps the usual pool',
    'hooked-twice': '-autoscroll: is hooked once',
    'preview-not-called': 'the document preview marks its clip view first on a mouse down',
    'experiment-not-called': 'the Experiment preview marks its clip view first on a mouse down',
}

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
parser.add_argument('--seconds', type=float, default=6)
parser.add_argument('--bound', type=float, default=400, help='MB the drag may grow the process by')
parser.add_argument('--unmarked', action='store_true', help='drag without marking the clip view, to see the growth the bound is for')
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
sources = {name: (root / name).read_text() for name in (HEADER, PREVIEW, EXPERIMENT)}
if args.mutation:
    name, old, new = MUTATIONS[args.mutation]
    assert sources[name].count(old) == 1, args.mutation
    sources[name] = sources[name].replace(old, new)


def fail(message):
    if args.mutation and message == EXPECTED[args.mutation]:
        print('PASS: detected mutation ' + args.mutation)
        raise SystemExit(0)
    raise SystemExit('FAIL: ' + message)


# The first thing each mouse down does, before anything can hand the event to PDFKit.
for name, signature, message in ((PREVIEW, ' - (void) mouseDown: (NSEvent *) theEvent\n{\n', 'the document preview'),
                                 (EXPERIMENT, '- (void)mouseDown:(NSEvent *)event\n{\n', 'the Experiment preview')):
    text = sources[name]
    if text.count(signature) != 1 or not text.split(signature, 1)[1].startswith(CALL):
        fail(message + ' marks its clip view first on a mouse down')
    if '#import "TSPreviewAutoscroll.h"' not in text:
        fail(message + ' includes the header')

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <mach/mach.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewAutoscroll.h"
static void check(BOOL ok, const char *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}
static uint64_t footprint(void) {
    task_vm_info_data_t info; mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS ? info.phys_footprint : 0;
}
static long released;
@interface Probe : NSObject @end
@implementation Probe
- (void)dealloc { released++; }
@end
@interface Observer : NSObject @end
@implementation Observer
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {}
@end
// A PDF view that, like the previews, overrides the mouse methods (so PDFKit follows the drag in its
// own loop instead of gesture recognizers) and marks its clip view first.
@interface DragView : PDFView @end
@implementation DragView
- (void)mouseDown:(NSEvent *)event {
    if (!getenv("TS_UNMARKED")) TSPreviewPoolAutoscroll(self.documentView.enclosingScrollView.contentView);
    [super mouseDown:event];
}
- (void)mouseDragged:(NSEvent *)event { [super mouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { [super mouseUp:event]; }
@end
static NSPoint pointer;
static NSPoint testMouseLocation(id self, SEL sel) { return pointer; }
// NSClipView's own -autoscroll:, which the hook calls, also autoreleases two objects while `probing`.
static IMP realAutoscroll;
static BOOL probing, autoscrollAnswer;
static BOOL testAutoscroll(NSClipView *clip, SEL sel, NSEvent *event) {
    if (!probing) return ((BOOL (*)(id, SEL, NSEvent *))realAutoscroll)(clip, sel, event);
    CFAutorelease(CFBridgingRetain([Probe new]));
    CFAutorelease(CFBridgingRetain([Probe new]));
    return autoscrollAnswer;
}

static void checkMark(void) {
    Method method = class_getInstanceMethod(NSClipView.class, @selector(autoscroll:));
    realAutoscroll = method_setImplementation(method, (IMP)testAutoscroll);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    NSClipView *clip = scroll.contentView;
    // Observed, as PDFKit observes the clip view of a PDF view.
    Observer *observer = [Observer new];
    [clip addObserver:observer forKeyPath:@"copiesOnScroll" options:0 context:NULL];
    Class observedClass = object_getClass(clip);
    check(observedClass != NSClipView.class, "the observed clip view has a class of its own");
    TSPreviewPoolAutoscroll(clip);
    IMP hook = method_getImplementation(method);
    check(hook != (IMP)testAutoscroll, "-autoscroll: is hooked");
    check(objc_getAssociatedObject(clip, sel_getUid("tsPreviewAutoscrollPool")) != nil, "the clip view of a preview is marked");
    check(object_getClass(clip) == observedClass, "the clip view keeps its class");
    TSPreviewPoolAutoscroll(clip);
    NSClipView *second = [[NSClipView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    TSPreviewPoolAutoscroll(second);
    check(method_getImplementation(method) == hook, "-autoscroll: is hooked once");
    TSPreviewPoolAutoscroll(nil);

    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSZeroPoint modifierFlags:0
        timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1];
    probing = YES;
    @autoreleasepool {
        released = 0; autoscrollAnswer = YES;
        BOOL answer = [clip autoscroll:event];
        check(released == 2, "what -autoscroll: autoreleases is released as it returns");
        check(answer == YES, "the answer of -autoscroll: is passed on");
        autoscrollAnswer = NO;
        check([clip autoscroll:event] == NO, "the answer of -autoscroll: is passed on");
        released = 0;
        NSClipView *plain = [[NSClipView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        autoscrollAnswer = YES;
        check([plain autoscroll:event] == YES, "the answer of -autoscroll: is passed on");
        check(released == 0, "a clip view that is not marked keeps the usual pool");
    }
    check(released == 2, "a clip view that is not marked keeps the usual pool");
    probing = NO;
    [clip removeObserver:observer forKeyPath:@"copiesOnScroll"];
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    checkMark();
    if (argc < 3) { printf("PASS: the clip view mark\n"); return 0; }

    // The drag. The window is never ordered in; the events are posted to the application, and
    // PDFKit takes them in its own loop, which a timer starts as a mouse down from the run loop would.
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyProhibited;
    [app finishLaunching];
    double seconds = atof(argv[2]), bound = atof(argv[3]);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 800, 800) styleMask:NSWindowStyleMaskTitled
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    DragView *view = [[DragView alloc] initWithFrame:window.contentView.bounds];
    [window.contentView addSubview:view];
    view.document = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:@(argv[1])]];
    check(view.document.pageCount > 100, "the manual opens");
    [window makeFirstResponder:view];
    method_setImplementation(class_getClassMethod(NSEvent.class, @selector(mouseLocation)), (IMP)testMouseLocation);
    view.autoScales = NO; view.scaleFactor = 2; [view layoutDocumentView];
    [view goToPage:[view.document pageAtIndex:20]]; [window displayIfNeeded];
    NSInteger number = window.windowNumber;
    [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:NO block:^(NSTimer *timer) {
        // A point on text near the top of the view, where a drag starts a text selection.
        NSPoint start = NSZeroPoint;
        for (int y = 700; y > 100 && NSEqualPoints(start, NSZeroPoint); y -= 10) for (int x = 100; x < 700; x += 10) {
            NSEvent *probe = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(x, y) modifierFlags:0
                timestamp:0 windowNumber:number context:nil eventNumber:0 clickCount:1 pressure:1];
            if ([view areaOfInterestForMouse:probe] & kPDFTextArea) { start = NSMakePoint(x, y); break; }
        }
        check(!NSEqualPoints(start, NSZeroPoint), "text to start the selection on");
        __block uint64_t peak = 0;
        uint64_t before = footprint();
        NSRect visible = [view convertRect:view.bounds toView:nil];
        // Held below the view and moving sideways, 120 times a second, then let go.
        [NSThread detachNewThreadWithBlock:^{
            CFAbsoluteTime begin = CFAbsoluteTimeGetCurrent();
            for (long i = 0; CFAbsoluteTimeGetCurrent() - begin < seconds; i++) {
                NSPoint point = NSMakePoint(NSMinX(visible) + 60 + (NSWidth(visible) - 120) * (0.5 + 0.5 * sin(i * 0.04)), NSMinY(visible) - 30);
                pointer = [window convertPointToScreen:point];
                [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:point modifierFlags:0
                    timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:number context:nil eventNumber:0 clickCount:1 pressure:1] atStart:NO];
                uint64_t now = footprint(); if (now > peak) peak = now;
                usleep(8333);
            }
            [NSApp postEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:start modifierFlags:0
                timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:number context:nil eventNumber:0 clickCount:1 pressure:0] atStart:NO];
        }];
        pointer = [window convertPointToScreen:start];
        NSRect top = view.documentView.visibleRect;
        [view mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:start modifierFlags:0
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:number context:nil eventNumber:0 clickCount:1 pressure:1]];
        double grown = ((double)peak - (double)before) / 1048576.0;
        double scrolled = fabs(NSMinY(view.documentView.visibleRect) - NSMinY(top));
        fprintf(stderr, "drag of %.0f s: scrolled %.0f points, %lu characters selected, grew at most %.0f MB\n",
            seconds, scrolled, (unsigned long)view.currentSelection.string.length, grown);
        check(scrolled > 3000 && view.currentSelection.string.length > 1000, "the drag scrolled and selected through many pages");
        check(grown < bound, "the drag below the view stays within the bound");
        printf("PASS: the clip view mark, and a drag held below a PDF view at 200%% for %.0f s grew %.0f MB (bound %.0f)\n", seconds, grown, bound);
        exit(0);
    }];
    [app run];
    return 1;
}}
'''
with tempfile.TemporaryDirectory(prefix='texshop-autoscroll-pool-') as directory:
    temporary = Path(directory)
    (temporary / 'probe.m').write_text(program)
    (temporary / Path(HEADER).name).write_text(sources[HEADER])
    exe = temporary / 'probe'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'PDFKit',
                    '-I' + str(temporary), *include_args(root), '-I' + str(root / 'Tests'), str(temporary / 'probe.m'),
                    '-o', str(exe)], check=True, stderr=subprocess.DEVNULL if args.mutation else None)
    home = temporary / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temporary) + '/')
    if args.unmarked: env['TS_UNMARKED'] = '1'
    manual = root / 'Resources/Interfaces/Base.lproj/Manual.pdf'
    result = subprocess.run([str(exe), str(manual), str(args.seconds), str(args.bound)], env=env, capture_output=True, text=True, timeout=120)
    print(result.stdout, end='')
    message = re.search(r'FAIL: (.*)', result.stderr)
    if result.returncode:
        print(result.stderr, end='')
        fail(message.group(1) if message else 'the probe ended with %d' % result.returncode)
    print(result.stderr, end='')
    if args.mutation:
        raise SystemExit('FAIL: mutation %s was not detected' % args.mutation)
