#!/usr/bin/env python3
"""The console of a document when typesetting begins and when TeX waits: Show Console 0, 1 and 2
(Show Without Changing Focus), putting the console back 0.7 seconds later, and the keyboard.

The methods of TSDocument (Console) and the start of a typesetting in -completeSaveFinished are taken
from the sources and compiled with the real TSConsoleWaitDetector.m. No window is ordered: AppKit's
ordering methods are replaced by a model of the window list."""
from pathlib import Path
import argparse, os, subprocess, sys, tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--mutation')
args = parser.parse_args()

console_source = (root / 'Sources/Typesetting/TSDocument-Console.m').read_text(encoding='latin-1')
jobs = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='latin-1')

def method(text, signature):
    start = text.index(signature)
    end = text.index('\n}\n', start) + 3
    return text[start:end]

methods = ''.join(method(console_source, s) for s in [
    '- (void)makeConsoleKeyReturningTo:', '- (void)consoleDidBecomeKey\n', '- (void)beginConsoleRun\n',
    '- (void)consoleRunStartedTask:', '- (void)consoleRunTaskEnded:', '- (void)endConsoleRun\n',
    '- (void)consoleRun:(TSConsoleWaitDetector *)detector waits:', '- (void)showConsoleKeepingFocus\n',
    '- (void)putConsoleBackInRun:', '- (void)consoleRunFailedToLaunch\n'])
start = jobs.index('\t\tif (self.consoleRunBehavior == TSConsoleShowOnError) {')
end = jobs.index('            }\n', start) + len('            }\n')
typeset_start = jobs[start:end]
assert '[self showConsoleKeepingFocus]' in typeset_start and 'KeepConsoleClosed' in typeset_start

mutations = {
    'no-lower': ('            TSConsoleLower(console, ', '            if (NO) TSConsoleLower(console, '),
    'full-screen-not-closed': ('            [console orderOut: nil];\n', '            ;\n'),
    'full-screen-closes-opened': ('else if (document.consoleShownByTypesetting)', 'else'),
    'full-screen-key-forgotten': ('{\n    self.consoleShownByTypesetting = NO;\n', '{\n'),
    'closes-everywhere': ('[console isOnActiveSpace] ? TSConsoleCoversFullScreen(console, candidates) : covered;', 'YES;'),
    'full-screen-not-judged-again': ('[console isOnActiveSpace] ? TSConsoleCoversFullScreen(console, candidates) : covered;', 'covered;'),
    'other-space-judged': ('[console isOnActiveSpace] ? TSConsoleCoversFullScreen(console, candidates) : covered;', 'TSConsoleCoversFullScreen(console, candidates);'),
    'prompt-not-awaited': ('TSConsoleLineMayAsk(detector.lastLine)', 'NO'),
    'only-tex-prompts': ('TSConsoleLineMayAsk(detector.lastLine)', 'TSConsoleLineIsPrompt(detector.lastLine, YES)'),
    'wait-ends-watch': ('else if (waits || (', 'else if (waits) return; else if (('),
    'shown-again-kept': ('            [self showConsoleKeepingFocus];\n', '            [outputWindow orderFront: self];\n'),
    'any-unfinished-line': ('TSConsoleLineMayAsk(detector.lastLine)', 'detector.lastLine.length'),
    'ended-prompt-awaited': (' && ! detector.stopped', ''),
    'shown-by-kept': ('    if (self.consoleRunBehavior != TSConsoleShowKeepingFocus)\n        self.consoleShownByTypesetting = NO;\n', ''),
    'failure-not-shown': ('    if (self.consoleRunBehavior == TSConsoleShowOnError)\n        [outputWindow orderFront: self];\n', ''),
    'failure-only-closed': ('if (self.consoleRunBehavior == TSConsoleShowOnError)\n', 'if (self.consoleRunBehavior == TSConsoleShowOnError && ! [outputWindow isVisible])\n'),
    'failure-hidden': ('        return;\n    self.consoleRunGeneration++;\n', '        return;\n'),
    'lower-ignores-wait': ('            if (! waits)\n', ''),
    'lower-ignores-key': ('console.keyCount != keyCount || ', ''),
    'lower-ignores-hide': ('console.hideCount != hideCount || ', ''),
    'lower-ignores-generation': ('document.consoleRunGeneration != generation ||', ''),
    'wait-stale': ('if (detector != self.consoleWaitDetector || ', 'if ('),
    'behavior-live': ('TSConsoleShowingForWait(NO, (TSConsoleBehavior)self.consoleRunBehavior, wait)',
                      'TSConsoleShowingForWait(NO, TSConsoleBehaviorFromValue([SUD integerForKey: ConsoleBehaviorKey]), wait)'),
    'no-explicit-record': ('TSConsoleReturnWindow(self.consolePendingReturnWindow, ', 'TSConsoleReturnWindow(nil, '),
    'any-window-returned-to': ('        return [self isConsoleReturnCandidate:window];\n', '        return YES;\n'),
    'end-keeps-detector': ('    self.consoleWaitDetector = nil;\n', ''),
    'second-task-restarts': ('    if (self.consoleWaitTask != nil)\n        return;\n', ''),
}
typeset_mutations = {
    'full-screen-put-behind': (' && ! TSConsoleCoversFullScreen(outputWindow, [TSDocument consoleLowerCandidates])', ''),
    'no-console-closed': ('\t\t\tif (! KeepConsoleClosed)\n\t\t\t\t[self showConsoleKeepingFocus];', '\t\t\t[self showConsoleKeepingFocus];'),
    'keep-focus-as-always': ('} else if (self.consoleRunBehavior == TSConsoleShowKeepingFocus) {', '} else if (NO) {'),
}
if args.mutation in mutations:
    old, new = mutations[args.mutation]
    methods = replace_counted(methods, old, new, args.mutation)
elif args.mutation in typeset_mutations:
    old, new = typeset_mutations[args.mutation]
    typeset_start = replace_counted(typeset_start, old, new, args.mutation)
elif args.mutation:
    raise SystemExit('unknown mutation ' + args.mutation)

program = r'''
#import "TestAppKitIsolation.h"
#import "TSConsoleWaitDetector.h"
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *ConsoleBehaviorKey = @"ConsoleBehavior", *BringPdfFrontOnTypesetKey = @"BringPdfFrontOnTypeset";
@class TSDocument;
@interface TSConsoleWindow : NSWindow
@property (weak) TSDocument *myDocument;
@property NSUInteger keyCount, hideCount;
@end
@interface TSDocument : NSObject {
@public
    NSWindow *outputWindow;
}
@property (weak) NSWindow *consoleReturnWindow, *consolePendingReturnWindow;
@property (strong) TSConsoleWaitDetector *consoleWaitDetector;
@property (weak) NSTask *consoleWaitTask;
@property NSInteger consoleRunBehavior;
@property NSUInteger consoleRunGeneration;
@property BOOL consoleShownByTypesetting;
+ (NSArray<NSWindow *> *)consoleLowerCandidates;
// The windows of this document and of files naming it as root (TSDocument-Console.m; run-console-return.py).
@property (copy) BOOL (^ownWindow)(NSWindow *window);
- (BOOL)isConsoleReturnCandidate:(NSWindow *)window;
- (void)consoleDidBecomeKey;
- (void)endConsoleRun;
- (void)showConsoleKeepingFocus;
- (void)putConsoleBackInRun:(NSUInteger)generation keyCount:(NSUInteger)keyCount hideCount:(NSUInteger)hideCount covered:(BOOL)covered;
- (void)consoleRunFailedToLaunch;
- (void)consoleRun:(TSConsoleWaitDetector *)detector waits:(TSConsoleWait)wait;
@end

// The window list from back to front; levels as AppKit keeps them.
static NSMutableArray<NSWindow *> *stack;
static NSWindow *modelKey;
static NSUInteger relativeOrders;
static NSMutableSet<NSWindow *> *offSpace, *fullScreen;
static NSWindowStyleMask ModelStyleMask(NSWindow *self, SEL _cmd) {
    return NSWindowStyleMaskTitled | ([fullScreen containsObject:self] ? NSWindowStyleMaskFullScreen : 0);
}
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
    if (old) [[TSConsoleReturnTracker sharedTracker] windowResignedKey:old];
    [window becomeKeyWindow];
}
static void ModelMakeKeyAndOrderFront(NSWindow *self, SEL _cmd, id sender) { ModelOrder(self, YES); ModelKey(self); }
static void ModelOrderFront(NSWindow *self, SEL _cmd, id sender) { ModelOrder(self, YES); }
static void ModelOrderBack(NSWindow *self, SEL _cmd, id sender) { ModelOrder(self, NO); }
static void ModelOrderOut(NSWindow *self, SEL _cmd, id sender) { [stack removeObject:self]; if (modelKey == self) ModelKey(nil); }
static BOOL ModelIsVisible(NSWindow *self, SEL _cmd) { return [stack containsObject:self]; }
static BOOL ModelIsKey(NSWindow *self, SEL _cmd) { return modelKey == self; }
static NSWindow *ModelAppKey(NSApplication *self, SEL _cmd) { return modelKey; }
static NSInteger ModelOrderedIndex(NSWindow *self, SEL _cmd) {
    NSUInteger i = [stack indexOfObject:self];
    return i == NSNotFound ? -1 : (NSInteger)(stack.count - 1 - i);
}
static BOOL ModelOnActiveSpace(NSWindow *self, SEL _cmd) { return [stack containsObject:self] && ![offSpace containsObject:self]; }
static NSInteger ModelWindowNumber(NSWindow *self, SEL _cmd) { return (NSInteger)((uintptr_t)(__bridge void *)self >> 4); }
static void ModelOrderRelative(NSWindow *self, SEL _cmd, NSWindowOrderingMode mode, NSInteger number) {
    relativeOrders++;
    [stack removeObject:self];
    for (NSUInteger i = 0; i < stack.count; i++)
        if (ModelWindowNumber(stack[i], _cmd) == number) { [stack insertObject:self atIndex:mode == NSWindowBelow ? i : i + 1]; return; }
    fprintf(stderr, "FAIL: ordered relative to a window that is not ordered\n"); exit(1);
}
static void Replace(Class c, SEL s, IMP i) { method_setImplementation(class_getInstanceMethod(c, s), i); }

@implementation TSConsoleWindow
// As Sources/Windows/TSConsoleWindow.m.
- (void)becomeKeyWindow { self.keyCount++; [self.myDocument consoleDidBecomeKey]; }
- (void)orderOut:(id)sender { self.hideCount++; [super orderOut:sender]; }
@end

static NSArray<NSWindow *> *candidates;
@implementation TSDocument
+ (NSArray<NSWindow *> *)consoleLowerCandidates { return candidates; }
- (BOOL)isConsoleReturnCandidate:(NSWindow *)window { return self.ownWindow != nil && self.ownWindow(window); }
METHODS
- (void)startTypesettingKeepingConsoleClosed:(BOOL)KeepConsoleClosed
{
    [self beginConsoleRun];
TYPESET
}
@end

static int failures;
static void check(BOOL ok, NSString *label) { if (!ok) { fprintf(stderr, "FAIL: %s\n", label.UTF8String); failures++; } }
static void waitSeconds(double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}
static BOOL waitFor(double seconds, BOOL (^test)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!test() && end.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return test();
}
static NSWindow *W(Class c, NSString *title, NSInteger level) {
    NSWindow *w = [[c alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO; w.title = title; w.level = level;
    return w;
}
static BOOL justBelow(NSWindow *lower, NSWindow *upper) {
    NSUInteger a = [stack indexOfObject:lower], b = [stack indexOfObject:upper];
    return a != NSNotFound && b != NSNotFound && a + 1 == b;
}
static NSTask *Sleeper(void) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sleep"]; task.arguments = @[@"30"];
    [task launchAndReturnError:nil];
    return task;
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(void) { @autoreleasepool {
    // Settings stay in memory.
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    stack = [NSMutableArray array]; offSpace = [NSMutableSet set]; fullScreen = [NSMutableSet set];
    Replace(NSWindow.class, @selector(makeKeyAndOrderFront:), (IMP)ModelMakeKeyAndOrderFront);
    Replace(NSWindow.class, @selector(orderFront:), (IMP)ModelOrderFront);
    Replace(NSWindow.class, @selector(orderBack:), (IMP)ModelOrderBack);
    Replace(NSWindow.class, @selector(orderOut:), (IMP)ModelOrderOut);
    Replace(NSWindow.class, @selector(isVisible), (IMP)ModelIsVisible);
    Replace(NSWindow.class, @selector(isKeyWindow), (IMP)ModelIsKey);
    Replace(NSApplication.class, @selector(keyWindow), (IMP)ModelAppKey);
    Replace(NSWindow.class, @selector(orderedIndex), (IMP)ModelOrderedIndex);
    Replace(NSWindow.class, @selector(isOnActiveSpace), (IMP)ModelOnActiveSpace);
    Replace(NSWindow.class, @selector(windowNumber), (IMP)ModelWindowNumber);
    Replace(NSWindow.class, @selector(styleMask), (IMP)ModelStyleMask);
    Replace(NSWindow.class, @selector(orderWindow:relativeTo:), (IMP)ModelOrderRelative);

    TSDocument *a = [TSDocument new], *b = [TSDocument new];
    TSConsoleWindow *console = (TSConsoleWindow *)W(TSConsoleWindow.class, @"A console", NSNormalWindowLevel);
    TSConsoleWindow *consoleB = (TSConsoleWindow *)W(TSConsoleWindow.class, @"B console", NSNormalWindowLevel);
    console.myDocument = a; a->outputWindow = console;
    consoleB.myDocument = b; b->outputWindow = consoleB;
    NSWindow *source = W(NSWindow.class, @"A source", NSNormalWindowLevel), *preview = W(NSWindow.class, @"A preview", NSNormalWindowLevel);
    NSWindow *sourceB = W(NSWindow.class, @"B source", NSNormalWindowLevel);
    NSWindow *panel = W(NSPanel.class, @"Experiment", NSFloatingWindowLevel);
    candidates = @[source, preview, sourceB];
    // A's own windows, to which its console returns; B is another document.
    a.ownWindow = ^BOOL(NSWindow *window) { return window == source || window == preview || window == panel; };
    [TSConsoleReturnTracker sharedTracker].isReturnWindow = ^BOOL(NSWindow *window) {
        return window == source || window == preview || window == sourceB || window == panel;
    };
    NSUserDefaults *defaults = SUD;
    #define BEHAVIOR(v) [defaults setInteger:(v) forKey:ConsoleBehaviorKey]
    #define RESET() do { [a endConsoleRun]; [console orderOut:nil]; [preview orderFront:nil]; [source makeKeyAndOrderFront:nil]; } while (0)

    // 2: the console comes in front without the keyboard, and goes just below the source 0.7 seconds later.
    BEHAVIOR(2); RESET();
    NSUInteger orders = relativeOrders;
    [a startTypesettingKeepingConsoleClosed:NO];
    check(stack.lastObject == console && source.isKeyWindow, @"2: console in front, the source keeps the keyboard");
    waitSeconds(0.6);
    check(stack.lastObject == console && relativeOrders == orders, @"2: still in front before 0.7 seconds");
    waitSeconds(0.25);
    check(relativeOrders == orders + 1 && justBelow(console, source) && source.isKeyWindow, @"2: just below the source after 0.7 seconds");
    check([stack indexOfObject:console] > [stack indexOfObject:preview], @"2: still above the windows behind the source");
    // From the Preview, it goes below the Preview.
    RESET(); [preview makeKeyAndOrderFront:nil]; orders = relativeOrders;
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(justBelow(console, preview) && preview.isKeyWindow, @"2: just below the Preview it started from");
    // Started from the console: nothing moves.
    RESET(); [console makeKeyAndOrderFront:nil]; orders = relativeOrders;
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(relativeOrders == orders && console.isKeyWindow && stack.lastObject == console, @"2: started from the console, nothing moves");
    // !TEX-noConsole: nothing at the start with 2; 1 still puts the console behind.
    RESET(); orders = relativeOrders;
    [a startTypesettingKeepingConsoleClosed:YES];
    waitSeconds(0.85);
    check(!console.isVisible && relativeOrders == orders, @"2 with !TEX-noConsole: nothing shown");
    BEHAVIOR(1); RESET();
    [a startTypesettingKeepingConsoleClosed:YES];
    check(console.isVisible && stack.firstObject == console && source.isKeyWindow, @"1 with !TEX-noConsole: console put behind as before");
    // 0 keeps its two ways.
    BEHAVIOR(0); RESET(); [defaults setBool:YES forKey:BringPdfFrontOnTypesetKey];
    [a startTypesettingKeepingConsoleClosed:NO];
    check(console.isKeyWindow, @"0: console key when the Preview is brought front after typesetting");
    [a displayConsoleReturn];
    RESET(); [defaults setBool:NO forKey:BringPdfFrontOnTypesetKey];
    [a startTypesettingKeepingConsoleClosed:NO];
    check(stack.lastObject == console && source.isKeyWindow, @"0: console in front only");
    waitSeconds(0.85);
    check(stack.lastObject == console, @"0: not put back");

    // What stops putting the console back.
    BEHAVIOR(2);
    RESET(); orders = relativeOrders; [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.3); [console makeKeyAndOrderFront:nil]; [source makeKeyAndOrderFront:nil]; [console orderFront:nil];
    waitSeconds(0.55);
    check(relativeOrders == orders && stack.lastObject == console, @"2: key meanwhile, not put back");
    RESET(); orders = relativeOrders; [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.3); [console orderOut:nil]; [console orderFront:nil];
    waitSeconds(0.55);
    check(relativeOrders == orders && stack.lastObject == console, @"2: closed and shown again meanwhile, not put back");
    RESET(); orders = relativeOrders; [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.3); [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.55);
    check(relativeOrders == orders && stack.lastObject == console, @"2: typeset again, the first run does not put it back");
    waitSeconds(0.25);
    check(relativeOrders == orders + 1 && justBelow(console, source), @"2: the new run puts it back");
    RESET(); orders = relativeOrders; [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.3); [a endConsoleRun];
    waitSeconds(0.55);
    check(relativeOrders == orders, @"2: aborted, not put back");
    // TeX waits before 0.7 seconds: it stays in front, without the keyboard. The run is begun as
    // -completeSaveFinished does, with the console shown a little later, so that the wait is found first.
    RESET(); orders = relativeOrders; [a beginConsoleRun];
    NSTask *sleeper = Sleeper();
    [a consoleRunStartedTask:sleeper];
    [a.consoleWaitDetector receiveOutput:@"! Undefined control sequence.\nl.3 \\foo\n? "];
    waitSeconds(0.3);
    [a showConsoleKeepingFocus];
    check(waitFor(3, ^BOOL{ return a.consoleWaitDetector.state == TSConsoleCertainWait; }), @"2: the wait is found");
    waitSeconds(0.85);
    check(relativeOrders == orders && stack.lastObject == console && source.isKeyWindow,
          @"2: waiting at 0.7 seconds, the console stays in front without the keyboard");
    [sleeper terminate]; [sleeper waitUntilExit];

    // Candidates: none, another level, another space, minimized: the order stays.
    RESET(); candidates = @[panel]; [panel orderFront:nil]; orders = relativeOrders;
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(relativeOrders == orders, @"2: only a window of another level, the order stays");
    [panel orderOut:nil];
    RESET(); candidates = @[source]; [offSpace addObject:source]; orders = relativeOrders;
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(relativeOrders == orders, @"2: the source on another space, the order stays");
    [offSpace removeAllObjects];
    RESET(); candidates = @[]; orders = relativeOrders;
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(relativeOrders == orders && stack.lastObject == console, @"2: no candidate, the order stays");
    candidates = @[source, preview, sourceB];

    // Over a window in full screen, which nothing goes behind (#128).
    [fullScreen addObject:source];
    BEHAVIOR(1); RESET();
    [a startTypesettingKeepingConsoleClosed:NO];
    check(!console.isVisible && source.isKeyWindow, @"1 in full screen: the console is not shown");
    [a consoleRun:a.consoleWaitDetector waits:TSConsoleCertainWait];
    check(console.isKeyWindow && stack.lastObject == console, @"1 in full screen: shown when TeX waits");
    RESET(); [console orderFront:nil];
    [a startTypesettingKeepingConsoleClosed:NO];
    check(console.isVisible, @"1 in full screen: an open console stays open");
    RESET(); [fullScreen removeAllObjects]; [fullScreen addObject:preview]; [offSpace addObject:preview];
    [a startTypesettingKeepingConsoleClosed:NO];
    check(stack.firstObject == console, @"1 with a window in full screen on another space: put behind");
    [offSpace removeAllObjects]; RESET(); [preview setFrameOrigin:NSMakePoint(5000, 0)];
    [a startTypesettingKeepingConsoleClosed:NO];
    check(stack.firstObject == console, @"1 with a window in full screen on another display: put behind");
    [preview setFrameOrigin:source.frame.origin]; [fullScreen removeAllObjects]; [fullScreen addObject:source];
    BEHAVIOR(2); RESET(); orders = relativeOrders;
    [a startTypesettingKeepingConsoleClosed:NO];
    check(stack.lastObject == console && source.isKeyWindow, @"2 in full screen: in front, without the keyboard");
    waitSeconds(0.85);
    check(!console.isVisible && source.isKeyWindow && relativeOrders == orders, @"2 in full screen: closed after 0.7 seconds");
    [a consoleRun:a.consoleWaitDetector waits:TSConsoleCertainWait];
    check(console.isVisible && !console.isKeyWindow, @"2 in full screen: shown again when TeX waits");
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(!console.isVisible, @"2 in full screen: left by the run before, closed");
    RESET(); [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.3); [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(!console.isVisible, @"2 in full screen: typeset again at once, closed");
    RESET(); [console makeKeyAndOrderFront:nil]; [source makeKeyAndOrderFront:nil]; [console orderFront:nil];
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(console.isVisible, @"2 in full screen: a console opened with Command-0 stays open");
    RESET(); [a startTypesettingKeepingConsoleClosed:NO];
    [console makeKeyAndOrderFront:nil]; [source makeKeyAndOrderFront:nil]; [console orderFront:nil];
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(console.isVisible, @"2 in full screen: a console that was used stays open");
    // TeX stops at a prompt at once: the wait is certain only after 0.7 seconds, and the console stays meanwhile.
    RESET(); [a startTypesettingKeepingConsoleClosed:NO];
    NSUInteger hides = console.hideCount;
    NSTask *stopped = Sleeper(); [a consoleRunStartedTask:stopped];
    waitSeconds(0.2); [a.consoleWaitDetector receiveOutput:@"! Undefined control sequence.\nl.3 \\foo\n? "];
    check(waitFor(3, ^BOOL{ return a.consoleWaitDetector.state == TSConsoleCertainWait; }), @"2 in full screen: the wait is found");
    waitSeconds(0.85);
    check(console.isVisible && console.hideCount == hides, @"2 in full screen: not hidden while a prompt is being judged");
    [stopped terminate]; [stopped waitUntilExit];
    // The question of another engine, while a process of it still computes, cannot be judged as a wait.
    RESET(); [a startTypesettingKeepingConsoleClosed:NO]; hides = console.hideCount;
    [a.consoleWaitDetector receiveOutput:@"Reading\nContinue? "];
    waitSeconds(1.6);
    check(console.isVisible && console.hideCount == hides, @"2 in full screen: not hidden at the question of another engine");
    [a.consoleWaitDetector receiveOutput:@"y\n(./a.aux) [1"];
    waitSeconds(0.85);
    check(!console.isVisible, @"2 in full screen: closed when the output goes on");
    // A quiet engine is taken to wait after 2 seconds, and then goes on: with the console still shown, and shown again.
    for (NSString *quiet in @[@"Loading: ", @"Loading"]) {
        RESET(); [a startTypesettingKeepingConsoleClosed:NO];
        NSTask *busy = Sleeper(); [a consoleRunStartedTask:busy];
        [a.consoleWaitDetector receiveOutput:quiet];
        check(waitFor(5, ^BOOL{ return a.consoleWaitDetector.state == TSConsolePresumedWait; }), [quiet stringByAppendingString:@"- the wait is presumed"]);
        waitSeconds(0.85);
        check(console.isVisible && !console.isKeyWindow, [quiet stringByAppendingString:@"- in full screen, shown while it seems to wait"]);
        [a.consoleWaitDetector receiveOutput:@" done\nmore\n"];
        waitSeconds(0.85);
        check(!console.isVisible, [quiet stringByAppendingString:@"- in full screen, closed when the output goes on"]);
        [busy terminate]; [busy waitUntilExit];
    }
    // A run that ended at a prompt does not wait.
    RESET(); [a startTypesettingKeepingConsoleClosed:NO];
    [a.consoleWaitDetector receiveOutput:@"\n? "]; [a.consoleWaitDetector stop];
    waitSeconds(0.85);
    check(!console.isVisible, @"2 in full screen: ended at a prompt, closed");
    // Full screen begins, ends, or goes to another space meanwhile.
    RESET(); [a startTypesettingKeepingConsoleClosed:NO]; [fullScreen removeAllObjects];
    waitSeconds(0.85);
    check(console.isVisible && justBelow(console, source), @"2: full screen ended meanwhile, put back below the source");
    RESET(); [a startTypesettingKeepingConsoleClosed:NO]; [fullScreen addObject:source];
    waitSeconds(0.85);
    check(!console.isVisible, @"2: full screen began meanwhile, closed");
    RESET(); [a startTypesettingKeepingConsoleClosed:NO]; [offSpace addObject:source]; [offSpace addObject:console];
    waitSeconds(0.85);
    check(!console.isVisible, @"2 in full screen: another space shown meanwhile, closed");
    [offSpace removeAllObjects];
    // Shown by another choice since: open like any other console.
    RESET(); [a startTypesettingKeepingConsoleClosed:NO]; waitSeconds(0.85);
    BEHAVIOR(0); [a startTypesettingKeepingConsoleClosed:NO]; BEHAVIOR(2);
    [a startTypesettingKeepingConsoleClosed:NO];
    waitSeconds(0.85);
    check(console.isVisible, @"2 in full screen: shown by Always before, stays open");
    // An engine that cannot be started leaves its reason in the console.
    RESET(); [a startTypesettingKeepingConsoleClosed:NO]; [a consoleRunFailedToLaunch];
    waitSeconds(0.85);
    check(console.isVisible, @"2 in full screen: not started, stays open");
    BEHAVIOR(1); RESET(); [a startTypesettingKeepingConsoleClosed:NO]; [a consoleRunFailedToLaunch];
    check(console.isVisible && !console.isKeyWindow, @"1 in full screen: not started, shown");
    RESET(); [console orderBack:nil]; [a startTypesettingKeepingConsoleClosed:NO]; [a consoleRunFailedToLaunch];
    check(stack.lastObject == console, @"1 in full screen: not started, a console that was open comes to the front");
    [fullScreen removeAllObjects];

    // Waits for each choice (the table A.2): certain and presumed.
    struct { NSInteger behavior; TSConsoleWait wait; BOOL front, key; } table[] = {
        {0, TSConsoleCertainWait, YES, YES}, {0, TSConsolePresumedWait, YES, NO},
        {1, TSConsoleCertainWait, YES, YES}, {1, TSConsolePresumedWait, YES, NO},
        {2, TSConsoleCertainWait, YES, NO}, {2, TSConsolePresumedWait, YES, NO},
    };
    for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
        BEHAVIOR(table[i].behavior); [defaults setBool:NO forKey:BringPdfFrontOnTypesetKey];
        RESET(); [a beginConsoleRun]; [console orderBack:nil];
        [a consoleRun:a.consoleWaitDetector waits:table[i].wait];
        NSString *label = [NSString stringWithFormat:@"wait %ld/%ld", (long)table[i].behavior, (long)table[i].wait];
        check((stack.lastObject == console) == table[i].front, [label stringByAppendingString:@": in front"]);
        check(console.isKeyWindow == table[i].key, [label stringByAppendingString:@": key"]);
        if (table[i].key) {
            check(a.consoleReturnWindow == source, [label stringByAppendingString:@": Command-0 returns to the source"]);
            [a displayConsoleReturn];
            check(source.isKeyWindow, [label stringByAppendingString:@": Command-0 went back"]);
        }
    }
    // A wait while the console is key changes nothing; a stale report is ignored.
    BEHAVIOR(1); RESET(); [a beginConsoleRun]; [console makeKeyAndOrderFront:nil]; [a startTypesettingKeepingConsoleClosed:NO];
    NSUInteger keys = console.keyCount; NSWindow *returning = a.consoleReturnWindow;
    [a consoleRun:a.consoleWaitDetector waits:TSConsoleCertainWait];
    check(console.keyCount == keys && a.consoleReturnWindow == returning, @"wait in the key console: nothing changes");
    RESET(); [a beginConsoleRun]; TSConsoleWaitDetector *old = a.consoleWaitDetector; [a beginConsoleRun]; [console orderBack:nil];
    [a consoleRun:old waits:TSConsoleCertainWait];
    check(!console.isKeyWindow && stack.firstObject == console, @"stale wait report: ignored");
    // The choice is read when the run begins: changing it meanwhile does not change this run.
    BEHAVIOR(2); RESET(); [a startTypesettingKeepingConsoleClosed:NO]; BEHAVIOR(1);
    [a consoleRun:a.consoleWaitDetector waits:TSConsoleCertainWait];
    check(!console.isKeyWindow && source.isKeyWindow, @"choice changed during the run: the run keeps 2");
    waitSeconds(0.85);
    // Only the first task of a run is watched; another task of the run, and its end, do not restart it.
    BEHAVIOR(1); RESET(); [a beginConsoleRun];
    NSTask *first = Sleeper(), *second = Sleeper();
    [a consoleRunStartedTask:first]; [a consoleRunStartedTask:second];
    check(a.consoleWaitDetector.process == first.processIdentifier, @"the first task of a run is watched");
    [a consoleRunTaskEnded:second];
    check(!a.consoleWaitDetector.isStopped, @"the end of another task leaves the watch");
    [a consoleRunTaskEnded:first];
    check(a.consoleWaitDetector.isStopped, @"the end of the first task stops the watch");
    TSConsoleWaitDetector *ended = a.consoleWaitDetector; [a endConsoleRun];
    check(a.consoleWaitDetector == nil && ended.isStopped, @"end of the run drops the detector");
    for (NSTask *t in @[first, second]) { [t terminate]; [t waitUntilExit]; }

    // Command-0: a click into the console returns to the window of A key last, not to B's.
    RESET(); [preview makeKeyAndOrderFront:nil]; [sourceB makeKeyAndOrderFront:nil];
    [console makeKeyAndOrderFront:nil];
    check(a.consoleReturnWindow == preview, @"A preview, B source, click A console: returns to A preview");
    [panel makeKeyAndOrderFront:nil]; [consoleB makeKeyAndOrderFront:nil]; [console makeKeyAndOrderFront:nil];
    check(a.consoleReturnWindow == panel, @"another console is not returned to; the Experiment panel is");
    // The record of Show Console is used once.
    [source makeKeyAndOrderFront:nil]; [a makeConsoleKeyReturningTo:preview];
    check(a.consoleReturnWindow == preview && a.consolePendingReturnWindow == nil, @"explicit record used once");
    [source makeKeyAndOrderFront:nil]; [console makeKeyAndOrderFront:nil];
    check(a.consoleReturnWindow == source, @"the next click takes the tracked window");
    return failures ? 1 : 0;
} }
'''
program = program.replace('METHODS', methods + '''
- (void)displayConsoleReturn { NSWindow *w = self.consoleReturnWindow; self.consoleReturnWindow = nil; [w makeKeyAndOrderFront:nil]; }
''').replace('TYPESET', typeset_start)

with tempfile.TemporaryDirectory(prefix='texshop-console-keep-focus-') as tmp:
    tmp = Path(tmp)
    home = tmp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    src, exe = tmp / 'test.m', tmp / 'test'
    src.write_text(program)
    built = subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', '-I', str(root / 'Sources/Typesetting'), '-I', str(root / 'Tests'),
                            str(src), str(root / 'Sources/Typesetting/TSConsoleWaitDetector.m'), '-o', str(exe)], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
    r = subprocess.run([str(exe)], env=env, capture_output=True, text=True, timeout=120)
    if args.mutation:
        if not require_failed_check(args.mutation, r):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (r.stdout + r.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    else:
        if r.returncode:
            if not probe_check_failed(r):
                broken(f'the probe stopped without a failed check (status {r.returncode}): {(r.stdout + r.stderr)[-500:]}')
            raise SystemExit(r.stdout + r.stderr)
        print('PASS: console at the start for 0, 1 and 2 with and without !TEX-noConsole, putting it back after 0.7 seconds '
              'and what stops it, candidates, waits for each choice, choice fixed per run, the first task watched, Command-0 after clicks')
