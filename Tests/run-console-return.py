#!/usr/bin/env python3
"""Show Console in the console returns to the window it was shown from, or, when the console was
clicked or made key by a wait, to the window that was key last among those it returns to. Either way
only to a window of the console's document, or of an open file that names it as root: never to a
window of an unrelated document."""
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check
import subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin-1')
console_source = (root / 'Sources/Typesetting/TSDocument-Console.m').read_text(encoding='latin-1')
detector_source = (root / 'Sources/Typesetting/TSConsoleWaitDetector.m').read_text(encoding='latin-1')
tail = (root / 'Sources/Windows/TSConsoleWindow.m').read_text(encoding='latin-1')

def method(text, signature):
    start = text.index(signature)
    end = text.index('\n}\n', start) + 3
    return text[start:end]

methods = ''.join(method(source, s) for s in
                  ['- (void)displayConsole: (id)sender', '- (void)displayConsoleReturningTo: (NSWindow *)origin', '- (void)returnFromConsole', '- (void)consoleDidResignKey'])
methods += ''.join(method(console_source, s) for s in
                   ['- (BOOL)isConsoleReturnWindow:', '- (BOOL)isConsoleReturnCandidate:', '- (BOOL)namesRootDocumentLeadingToConsole:',
                    '- (void)makeConsoleKeyReturningTo:', '- (void)consoleDidBecomeKey\n'])
methods = methods.replace('[NSApp keyWindow]', 'KeyWindow()')
tracker = ''.join(method(detector_source, s) for s in
                  ['- (instancetype)init\n', '- (void)windowResignedKey:', '- (nullable NSWindow *)lastWindowPassingTest:',
                   '- (nullable NSWindow *)lastWindow\n'])
function = method(detector_source, 'NSWindow *TSConsoleReturnWindow(')
limit = detector_source[detector_source.index('static const NSUInteger TSConsoleReturnTrackerLimit'):]
limit = limit[:limit.index('\n') + 1]

if mutation := (sys.argv[1] if len(sys.argv) > 1 else ''):
    if mutation == 'no-return':
        methods = replace_counted(methods, 'if ([outputWindow isKeyWindow]) {', 'if (NO) {', mutation)
    elif mutation == 'no-tracker':
        function = replace_counted(function, 'return [[TSConsoleReturnTracker sharedTracker] lastWindowPassingTest:accepts];',
                                   'return nil;', mutation)
    elif mutation == 'any-document':
        # The bug of build 3435: a window of any document is returned to.
        methods = replace_counted(methods, 'return [document namesRootDocumentLeadingToConsole:self];', 'return YES;', mutation)
    elif mutation == 'no-children':
        methods = replace_counted(methods, 'return [document namesRootDocumentLeadingToConsole:self];', 'return NO;', mutation)
    elif mutation == 'origin-unchecked':
        function = replace_counted(function, 'origin != nil && accepts(origin)', 'origin != nil', mutation)
    elif mutation == 'last-only':
        # Only the window key last is looked at, as before: a window of another document hides the rest.
        tracker = replace_counted(tracker, 'if (test(window))\n            return window;', 'return test(window) ? window : nil;', mutation)
    elif mutation == 'oldest-first':
        tracker = replace_counted(tracker, 'for (NSWindow *window in self.windows.allObjects)',
                                  'for (NSWindow *window in self.windows.allObjects.reverseObjectEnumerator)', mutation)
    elif mutation == 'pending-kept':
        # The window to return to is kept after it was used: in both places that clear it.
        methods = replace_counted(methods, 'self.consolePendingReturnWindow = nil;\n}', '}', mutation, 2)
    elif mutation == 'no-scrap':
        methods = replace_counted(methods, ' || window == scrapWindow', '', mutation)
    else:
        raise SystemExit('unknown mutation ' + mutation)
# The model's windows are not NSWindow; everything else is as in the app.
tracker, function = tracker.replace('NSWindow', 'Win'), function.replace('NSWindow', 'Win')
methods = methods.replace('NSWindow', 'Win').replace('TSDocument', 'Doc')
resign = method(tail, '- (void)resignKeyWindow')
assert '[self.myDocument consoleDidResignKey]' in resign
become = method(tail, '- (void)becomeKeyWindow')
assert '[self.myDocument consoleDidBecomeKey]' in become

program = r'''
#import <Cocoa/Cocoa.h>
@class Doc;
@interface Win : NSObject
@property (copy) NSString *name;
@property BOOL isVisible, isMiniaturized;
@property (weak) Doc *myDocument;   // set for consoles only
- (BOOL)isKeyWindow;
- (void)makeKeyAndOrderFront:(id)sender;
@end
static Win *gKey;
static Win *KeyWindow(void) { return gKey; }
@interface TSConsoleReturnTracker : NSObject
+ (TSConsoleReturnTracker *)sharedTracker;
@property (strong) NSPointerArray *windows;
@property (readonly, weak) Win *lastWindow;
@property (copy) BOOL (^isReturnWindow)(Win *window);
- (void)windowResignedKey:(Win *)window;
- (Win *)lastWindowPassingTest:(BOOL (NS_NOESCAPE ^)(Win *window))test;
@end
LIMIT
@implementation TSConsoleReturnTracker
+ (TSConsoleReturnTracker *)sharedTracker { static TSConsoleReturnTracker *t; if (!t) t = [TSConsoleReturnTracker new]; return t; }
TRACKER
@end
FUNCTION
@interface Doc : NSObject {
@public
    Win *outputWindow, *textWindow, *fullSplitWindow, *scrapWindow, *scrapPDFWindow;
    BOOL useFullSplitWindow;
    NSTextStorage *_textStorage;
}
@property (weak) Win *consoleReturnWindow;
@property (weak) Win *consolePendingReturnWindow;
@property BOOL consoleShownByTypesetting;
@property BOOL experimentContext;
// The document this one names as root with "% !TEX root" or a .texshop file.
@property (weak) Doc *namedRoot;
+ (NSArray<Doc *> *)consoleDocuments;
- (BOOL)namesRootDocument:(Doc *)root;
- (BOOL)namesRootDocumentLeadingToConsole:(Doc *)root;
@property NSUInteger experimentConsoleCalls;
- (BOOL)experimentHasKeyWindow;
- (void)showExperimentConsole;
@property (strong) Win *pdfKitWindow, *logWindow;
- (BOOL)checkMasterFile:(NSString *)s forTask:(int)t;
- (BOOL)checkRootFile_forTask:(int)t;
- (void)displayConsoleReturningTo:(Win *)origin;
- (void)showLogInConsole;
- (BOOL)rootDocumentDoesTask:(int)t;
@property Doc *rootDocument;
- (void)recordShownConsoleDocument:(Doc *)document;
@property BOOL askingRootDocument;
- (void)returnFromConsole;
- (void)consoleDidResignKey;
- (void)consoleDidBecomeKey;
- (BOOL)isConsoleReturnWindow:(Win *)window;
- (BOOL)isConsoleReturnCandidate:(Win *)window;
@end
enum { RootForConsole = 1 };
static NSMutableArray<Doc *> *gDocuments;
@implementation Win
- (BOOL)isKeyWindow { return gKey == self; }
- (void)makeKeyAndOrderFront:(id)sender {
    Win *old = gKey; self.isVisible = YES; self.isMiniaturized = NO;
    if (old == self) return;
    gKey = self;
    // As AppKit: the old window resigns (TSConsoleWindow, then the notification), then this one becomes key.
    if (old.myDocument) [old.myDocument consoleDidResignKey];
    if (old) [[TSConsoleReturnTracker sharedTracker] windowResignedKey:old];
    if (self.myDocument) [self.myDocument consoleDidBecomeKey];
}
@end
@implementation Doc
- (BOOL)experimentHasKeyWindow { return self.experimentContext; }
- (void)showExperimentConsole { self.experimentConsoleCalls++; }
- (void)showLogInConsole {}
- (void)recordShownConsoleDocument:(Doc *)document {}
- (BOOL)rootDocumentDoesTask:(int)t { return NO; }
- (BOOL)checkMasterFile:(NSString *)s forTask:(int)t { return NO; }
- (BOOL)checkRootFile_forTask:(int)t { return NO; }
+ (NSArray<Doc *> *)consoleDocuments { return gDocuments; }
// As TSDocument-RootFile.m; run-console-return-root.py checks how the root is read.
- (BOOL)namesRootDocument:(Doc *)root { return root != self && self.namedRoot == root; }
METHODS
@end
static Win *W(NSString *n) { Win *w = [Win new]; w.name = n; w.isVisible = YES; return w; }
static Doc *D(NSString *n) {
    Doc *d = [Doc new];
    d->outputWindow = W([n stringByAppendingString:@" console"]); d->outputWindow.myDocument = d;
    d->textWindow = W([n stringByAppendingString:@" source"]);
    d->fullSplitWindow = W([n stringByAppendingString:@" combined"]); d->fullSplitWindow.isVisible = NO;
    d.pdfKitWindow = W([n stringByAppendingString:@" preview"]);
    d.logWindow = W([n stringByAppendingString:@" log"]);
    d->scrapWindow = W([n stringByAppendingString:@" experiment"]);
    d->scrapPDFWindow = W([n stringByAppendingString:@" experiment preview"]);
    d->_textStorage = [[NSTextStorage alloc] initWithString:@"x"];
    [gDocuments addObject:d];
    return d;
}
static int failures;
static void Expect(NSString *label, Win *w) {
    if (gKey != w) { printf("FAIL %s: key=%s expected=%s\n", label.UTF8String, gKey.name.UTF8String, w.name.UTF8String); failures++; }
}
int main(void) { @autoreleasepool {
    gDocuments = [NSMutableArray array];
    // As TSDocument installs it: any window a document returns to.
    [TSConsoleReturnTracker sharedTracker].isReturnWindow = ^BOOL(Win *window) {
        for (Doc *doc in gDocuments) if ([doc isConsoleReturnWindow:window]) return YES;
        return NO;
    };
    Doc *d = D(@"A");
    #define CMD0(doc) [(id)(doc) displayConsole:nil]
    [d->textWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"source -> console", d->outputWindow);
    CMD0(d); Expect(@"console -> source", d->textWindow);
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"preview -> console", d->outputWindow);
    CMD0(d); Expect(@"console -> preview", d.pdfKitWindow);
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"clicked console -> the window key before it", d.pdfKitWindow);
    [d->textWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"clicked console from source -> source", d->textWindow);
    [d.logWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"clicked console from log -> log", d.logWindow);
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; CMD0(d);
    [d->textWindow makeKeyAndOrderFront:nil]; [d->outputWindow makeKeyAndOrderFront:nil];
    CMD0(d); Expect(@"left and clicked back -> source", d->textWindow);
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; CMD0(d); d.pdfKitWindow.isVisible = NO;
    CMD0(d); Expect(@"closed caller -> source", d->textWindow);
    d.pdfKitWindow.isVisible = YES;
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; CMD0(d); d.pdfKitWindow.isVisible = NO; d.pdfKitWindow.isMiniaturized = YES;
    CMD0(d); Expect(@"minimized caller is restored", d.pdfKitWindow);

    // Another document's window is never returned to (build 3435: A's console returned to 4-loop.tex).
    Doc *b = D(@"B");
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; [b->textWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"A preview, B source, click A console -> A preview", d.pdfKitWindow);
    [d->textWindow makeKeyAndOrderFront:nil]; [d.pdfKitWindow makeKeyAndOrderFront:nil]; [b->textWindow makeKeyAndOrderFront:nil];
    [b.pdfKitWindow makeKeyAndOrderFront:nil]; [b.logWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"three windows of B since -> A preview, the last of A", d.pdfKitWindow);
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; [d->textWindow makeKeyAndOrderFront:nil]; [b->textWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"the last of A, not the first -> A source", d->textWindow);
    // A wait brings A's console forward while B is key: Show Console does not go to B.
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; [b->textWindow makeKeyAndOrderFront:nil];
    [d makeConsoleKeyReturningTo:KeyWindow()]; Expect(@"wait makes A console key from B", d->outputWindow);
    CMD0(d); Expect(@"wait from B -> A preview", d.pdfKitWindow);
    if (d.consolePendingReturnWindow != nil) { printf("FAIL explicit record is kept after use\n"); failures++; }
    // The record of Show Console is used once, and a window of A is returned to.
    [d.logWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"Show Console of A from A log -> A console", d->outputWindow);
    [d->textWindow makeKeyAndOrderFront:nil]; [b->textWindow makeKeyAndOrderFront:nil];
    [d makeConsoleKeyReturningTo:d.logWindow]; CMD0(d); Expect(@"explicit record -> A log", d.logWindow);
    [b->textWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"clicked again -> tracked A log", d.logWindow);
    // A file that names A as root: its windows are A's, also when typesetting or Show Console began there.
    Doc *c = D(@"C"); c.namedRoot = d;
    [c->textWindow makeKeyAndOrderFront:nil]; [d makeConsoleKeyReturningTo:KeyWindow()];
    Expect(@"Show Console in child C opens A console", d->outputWindow);
    CMD0(d); Expect(@"Show Console from child C -> C source", c->textWindow);
    [c->textWindow makeKeyAndOrderFront:nil]; [b->textWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"C source, B source, click A console -> C source", c->textWindow);
    [d->textWindow makeKeyAndOrderFront:nil]; [c.pdfKitWindow makeKeyAndOrderFront:nil]; [b->textWindow makeKeyAndOrderFront:nil];
    [d makeConsoleKeyReturningTo:KeyWindow()]; CMD0(d); Expect(@"wait from B after child C preview -> C preview", c.pdfKitWindow);
    [c->scrapWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"clicked from C's Experiment panel -> that panel", c->scrapWindow);
    // The console of the child is not the root's: A's windows are not its own.
    [c->textWindow makeKeyAndOrderFront:nil]; [d->textWindow makeKeyAndOrderFront:nil]; [c->outputWindow makeKeyAndOrderFront:nil];
    CMD0(c); Expect(@"C console clicked after A source -> C source, not the root", c->textWindow);
    // A file that no longer names A is unrelated.
    c.namedRoot = nil;
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; [c->textWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"former child -> A preview", d.pdfKitWindow);
    [c->textWindow makeKeyAndOrderFront:nil]; [d makeConsoleKeyReturningTo:KeyWindow()];
    CMD0(d); Expect(@"Show Console record of a former child -> A preview", d.pdfKitWindow);
    // Windows that are not returned to: consoles, settings, panels; and B's Experiment panel.
    Win *settings = W(@"settings"), *panel = W(@"find panel");
    [d->textWindow makeKeyAndOrderFront:nil]; [settings makeKeyAndOrderFront:nil]; [panel makeKeyAndOrderFront:nil];
    [b->outputWindow makeKeyAndOrderFront:nil]; [d->outputWindow makeKeyAndOrderFront:nil];
    CMD0(d); Expect(@"settings, panel and the other console are skipped -> A source", d->textWindow);
    [settings makeKeyAndOrderFront:nil]; [d makeConsoleKeyReturningTo:KeyWindow()];
    CMD0(d); Expect(@"made key from Settings -> A source", d->textWindow);
    [b->scrapWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"B's Experiment panel is skipped -> A source", d->textWindow);
    [d->scrapWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"A's Experiment panel -> that panel", d->scrapWindow);
    // A window that is gone is not returned to.
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; [d->outputWindow makeKeyAndOrderFront:nil];
    d.pdfKitWindow.isVisible = NO;
    CMD0(d); Expect(@"tracked window closed -> source", d->textWindow);
    d.pdfKitWindow.isVisible = YES;

    d->useFullSplitWindow = YES; d->fullSplitWindow.isVisible = YES; d->textWindow.isVisible = NO;
    [settings makeKeyAndOrderFront:nil];
    // Only B's windows were used: none of A's to return to.
    [TSConsoleReturnTracker sharedTracker].windows = [NSPointerArray weakObjectsPointerArray];
    [b->textWindow makeKeyAndOrderFront:nil]; [settings makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"combined window mode -> combined", d->fullSplitWindow);
    d->useFullSplitWindow = NO; d->fullSplitWindow.isVisible = NO; d->textWindow.isVisible = NO;
    [settings makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"no source window -> preview", d.pdfKitWindow);
    d.experimentContext = YES;
    Win *before = gKey; CMD0(d);
    Expect(@"Experiment routing leaves ordinary console unchanged", before);
    if (d.experimentConsoleCalls != 1) failures++;
    return failures ? 1 : 0;
} }
'''.replace('METHODS', methods).replace('TRACKER', tracker).replace('LIMIT', limit).replace('FUNCTION', function)

with tempfile.TemporaryDirectory(prefix='texshop-console-return-') as tmp:
    src, exe = Path(tmp) / 'test.m', Path(tmp) / 'test'
    src.write_text(program)
    subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', str(src), '-o', str(exe)], check=True)
    r = subprocess.run([str(exe)], capture_output=True, text=True)
    if mutation:
        if not require_failed_check(mutation, r): raise SystemExit('FAIL: mutation %s was not detected' % mutation)
        print('detected mutation', mutation)
    else:
        if r.returncode: raise SystemExit(r.stdout + r.stderr)
        print('PASS: return to source/preview/log, clicked console, never to another document (click, wait), '
              'child files of the root (Show Console, click, wait, Experiment), former child, one-shot explicit record, '
              'skipped windows, closed/minimized caller, combined window, no source window')
