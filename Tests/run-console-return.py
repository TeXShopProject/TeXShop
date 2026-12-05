#!/usr/bin/env python3
"""Show Console in the console returns to the window it was shown from, or, when the console was
clicked or made key by a wait, to the window that was key last among those it returns to."""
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
                  ['- (void)displayConsole: (id)sender', '- (void)returnFromConsole', '- (void)consoleDidResignKey'])
methods += ''.join(method(console_source, s) for s in
                   ['- (BOOL)isConsoleReturnWindow:', '- (void)makeConsoleKeyReturningTo:', '- (void)consoleDidBecomeKey\n'])
methods = methods.replace('[NSApp keyWindow]', 'KeyWindow()')
tracker = method(detector_source, '- (void)windowResignedKey:')
# The model's windows are not NSWindow; everything else is as in the app.
assert '[window isKindOfClass:[NSWindow class]] && ' in tracker
tracker = tracker.replace('[window isKindOfClass:[NSWindow class]] && ', '')

if mutation := (sys.argv[1] if len(sys.argv) > 1 else ''):
    if mutation == 'no-return':
        methods = replace_counted(methods, 'if ([outputWindow isKeyWindow]) {', 'if (NO) {', mutation)
    elif mutation == 'no-tracker':
        methods = replace_counted(methods, '?: [TSConsoleReturnTracker sharedTracker].lastWindow', '', mutation)
    elif mutation == 'pending-kept':
        # The window to return to is kept after it was used: in both places that clear it.
        methods = replace_counted(methods, 'self.consolePendingReturnWindow = nil;\n}', '}', mutation, 2)
    elif mutation == 'track-everything':
        tracker = replace_counted(tracker, 'self.isReturnWindow(window)', 'YES', mutation)
    elif mutation == 'no-scrap':
        methods = replace_counted(methods, ' || window == scrapWindow', '', mutation)
    else:
        raise SystemExit('unknown mutation ' + mutation)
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
@property (weak) Win *lastWindow;
@property (copy) BOOL (^isReturnWindow)(Win *window);
- (void)windowResignedKey:(Win *)window;
@end
@implementation TSConsoleReturnTracker
+ (TSConsoleReturnTracker *)sharedTracker { static TSConsoleReturnTracker *t; if (!t) t = [TSConsoleReturnTracker new]; return t; }
TRACKER
@end
@interface Doc : NSObject {
@public
    Win *outputWindow, *textWindow, *fullSplitWindow, *scrapWindow, *scrapPDFWindow;
    BOOL useFullSplitWindow;
    NSTextStorage *_textStorage;
}
@property (weak) Win *consoleReturnWindow;
@property (weak) Win *consolePendingReturnWindow;
@property BOOL experimentContext;
@property NSUInteger experimentConsoleCalls;
- (BOOL)experimentHasKeyWindow;
- (void)showExperimentConsole;
@property (strong) Win *pdfKitWindow, *logWindow;
- (BOOL)checkMasterFile:(NSString *)s forTask:(int)t;
- (BOOL)checkRootFile_forTask:(int)t;
- (void)returnFromConsole;
- (void)consoleDidResignKey;
- (void)consoleDidBecomeKey;
- (BOOL)isConsoleReturnWindow:(Win *)window;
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
- (BOOL)checkMasterFile:(NSString *)s forTask:(int)t { return NO; }
- (BOOL)checkRootFile_forTask:(int)t { return NO; }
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

    // Another document's window, and a child file clicking into the console of its root.
    Doc *b = D(@"B");
    [d.pdfKitWindow makeKeyAndOrderFront:nil]; [b->textWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"A preview, B source, click A console -> B source", b->textWindow);
    // The explicit record of Show Console wins over the tracker, and only once.
    [b->textWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"Show Console of A from B -> A console", d->outputWindow);
    CMD0(d); Expect(@"explicit record -> B source", b->textWindow);
    if (d.consolePendingReturnWindow != nil) { printf("FAIL explicit record is kept after use\n"); failures++; }
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"clicked again -> tracked B source", b->textWindow);
    // Windows that are not returned to leave the tracker alone: consoles, settings, panels.
    Win *settings = W(@"settings"), *panel = W(@"find panel");
    [d->textWindow makeKeyAndOrderFront:nil]; [settings makeKeyAndOrderFront:nil]; [panel makeKeyAndOrderFront:nil];
    [b->outputWindow makeKeyAndOrderFront:nil]; [d->outputWindow makeKeyAndOrderFront:nil];
    CMD0(d); Expect(@"settings, panel and the other console are skipped -> A source", d->textWindow);
    // The Experiment panels are returned to as well.
    [b->scrapWindow makeKeyAndOrderFront:nil];
    [d->outputWindow makeKeyAndOrderFront:nil]; CMD0(d); Expect(@"clicked from an Experiment panel -> that panel", b->scrapWindow);
    // A window that is gone is not returned to.
    [b.pdfKitWindow makeKeyAndOrderFront:nil]; [d->outputWindow makeKeyAndOrderFront:nil];
    b.pdfKitWindow.isVisible = NO;
    CMD0(d); Expect(@"tracked window closed -> source", d->textWindow);

    d->useFullSplitWindow = YES; d->fullSplitWindow.isVisible = YES; d->textWindow.isVisible = NO;
    [settings makeKeyAndOrderFront:nil];
    [TSConsoleReturnTracker sharedTracker].lastWindow = nil;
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
'''.replace('METHODS', methods).replace('TRACKER', tracker)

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
        print('PASS: return to source/preview/log, clicked console, other documents and Experiment panels, '
              'one-shot explicit record, skipped windows, closed/minimized caller, combined window, no source window')
