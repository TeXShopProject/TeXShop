#!/usr/bin/env python3
"""Check that the console comes back on the next launch: its last output, its errors and its window (#71),
and that a console without output of typesetting shows the log file (#129).

TSConsoleContents runs as it is. The methods of TSDocument (Console) that keep and restore the console, and those of
TSConsoleWindow that macOS calls for the window, run unchanged in stand-ins. The output is changed in every way
TeXShop changes it, and what is kept is compared at each point, also while TeX still runs or waits for an answer.
Nothing is shown on screen, no settings are read or written, and nothing is printed. macOS's own part (keeping the
windows and their order) was checked with an application of its own.
--mutation NAME undoes one part (see MUTATIONS); the harness must then fail.
"""
import argparse
import os
import subprocess
import tempfile
from pathlib import Path
from production_fragments import method, verify_embedded

MUTATIONS = {
    'change-not-noticed': ('changed', '    self.keptConsoleContents = nil;\n', ''),
    'state-not-renewed': ('state', '        [self invalidateRestorableState];', '        ;'),
    'external-editor-not-renewed': ('state', '        [self.pdfKitWindow invalidateRestorableState];', '        ;'),
    'colors-taken-for-change': ('changed', '& NSTextStorageEditedCharacters', '& (NSTextStorageEditedCharacters | NSTextStorageEditedAttributes)'),
    'converted-each-time': ('encode', '    if (self.keptConsoleContents == nil) {', '    if (YES) {'),
    'errors-not-kept': ('encode', 'errors: errors]', 'errors: @[]]'),
    'new-run-overwritten': ('restore', ' || self.consoleHasRun', ''),
    'no-title': ('restore', '    [self showConsoleTitleForPath:', '    if (NO) [self showConsoleTitleForPath:'),
    'too-many-errors': ('restore', '        if (errorNumber >= NUMBEROFERRORS)\n            break;\n', ''),
    'output-not-restored': ('restore', '    [self replaceConsoleOutputWith: contents.output];\n', ''),
    'window-without-identifier': ('keep', '    outputWindow.identifier = TSConsoleWindowRestorationIdentifier;\n', ''),
    'document-not-waited-for': ('wait', '    if (triesLeft <= 0) {', '    if (YES) {'),
    'any-identifier': ('class', ' && [identifier isEqualToString:TSConsoleWindowRestorationIdentifier]', ''),
    'width-not-kept': ('winencode', '    [coder encodeDouble:NSWidth(self.frame) forKey:TSConsoleRestorationWidthKey];\n', ''),
    'width-left-to-macos': ('winrestore', '    [self setFrame:frame display:NO];', '        ;'),
    'wider-than-screen': ('winrestore', 'MIN(NSWidth(frame), NSWidth(self.screen.visibleFrame))', 'NSWidth(frame)'),
    'copy-gets-output': ('restore', ' || self.fileURL == nil', ''),
    'temporary-pdf-kept': ('keep', '    outputWindow.restorable = ! TSSpreadCombineURLIsTemporary(self.fileURL);\n', ''),
    'without-window-kept': ('encode', '    if (outputText == nil || ! self.consoleHasRun)\n        return;\n', '    if (outputText == nil) self.keptConsoleContents = [[TSConsoleContents alloc] initWithOutput:@"lost" errors:@[]];\n'),
    'line-zero-kept': ('contents', ' && line.integerValue > 0', ''),
    'url-not-kept': ('contents', '    [coder encodeObject:url forKey:URLKey];\n', ''),
    'file-not-kept': ('winencode', '    TSEncodeRestorationFileURL(self.myDocument.fileURL, coder);\n', ''),
    'not-shortened': ('contents', 'if (output.length > TSConsoleContentsLimit) {', 'if (NO) {'),
    'character-cut': ('contents', 'character.location < start ? NSMaxRange(character) : start', 'start'),
    'log-kept': ('encode', ' || ! self.consoleHasRun', ''),
    'log-stays-before-output': ('replace', '    [outputText replaceCharactersInRange: NSMakeRange(0, outputText.string.length) withString: @""];\n', ''),
    'restored-output-replaced': ('restore', '    self.consoleHasRun = YES;\n', ''),
    'run-replaced-by-log': ('log', ' || self.consoleHasRun', ''),
    'log-scrolled-again': ('log', '    if (! [outputText.string isEqualToString: log])\n', ''),
    'log-title-without-extension': ('log', 'data != nil ? logPath : [base', 'NO ? logPath : [base'),
    'empty-log-named': ('log', 'data != nil ? logPath : [base', 'YES ? logPath : [base'),
    'log-not-shortened': ('log', 'TSEndOfConsoleOutput([TSEncodingSupport displayStringForData: data encoding: _encoding])', '[TSEncodingSupport displayStringForData: data encoding: _encoding]'),
    'root-not-kept': ('encode', '        [coder encodeObject: shownPath forKey: TSShownConsolePathKey];\n', '        ;\n'),
    'root-not-restored': ('restore', 'forKey: TSShownConsolePathKey]', 'forKey: @""]'),
    'root-stays': ('record', '    self.restoredConsolePath = nil;\n', ''),
    'record-not-told': ('record', '    [self consoleStateChanged];\n', ''),
    'other-file-taken': ('errors', '    if (self.restoredConsolePath != nil)\n        return nil;\n', ''),
    'renamed': ('encode', 'self.shownConsoleDocument == self ? TSShownConsoleIsOwn : ', ''),
    'root-not-held': ('take', '            self.shownConsoleDocument = document;\n', ''),
    'console-first': ('given', '    if (self.shownConsoleDocument == nil)\n', ''),
    'restored-not-shown': ('given', '    self.shownConsoleDocument = self;\n', ''),
    'log-not-read-with-window': ('given', '    [self showLogInConsole];\n', ''),
    'goto-error-of-log': ('can', '    return ! TSConsolePathIsLog([self errorDocument].consoleTitlePath);', '    return YES;'),
    'goto-error-of-chapter': ('can', '[self errorDocument]', 'self'),
    'abort-of-log': ('abortbutton', '@selector(abort:), ! TSConsolePathIsLog(self.consoleTitlePath)', '@selector(abort:), YES'),
    'abort-not-told': ('title', '\t[self updateConsoleAbortEnabled];\n', ''),
    'abort-stays-after-setting': ('combine', '    [self updateConsoleAbortEnabled];\n', ''),
    'trash-disabled': ('abortbutton', '@selector(abortAndTrashAUXFiles:), YES', '@selector(abortAndTrashAUXFiles:), NO'),
    'menu-abort-of-log': ('canabort', '! TSConsolePathIsLog(self.consoleTitlePath)', 'YES'),
    'menu-abort-waiting': ('canabort', 'typesetRequest != savedTypesetRequest || ', ''),
    'menu-abort-asking': ('canabort', ' || typesetRequest == askingTypesetRequest', ''),
    'menu-abort-stopped': ('canabort', 'typesetRequest != abortedTypesetRequest &&', 'YES &&'),
    'menu-abort-ended': ('canabort', '(typesetRequest != savedTypesetRequest || typesetRequest == askingTypesetRequest)', 'YES'),
    'asking-not-ended': ('sheet', '\t\taskingTypesetRequest = 0;\n', '\t\t;\n'),
    'menu-abort-experiment': ('canabort', ' || [self experimentHasKeyWindow]', ''),
    'button-of-log': ('title', '! TSConsolePathIsLog(path)', 'YES'),
    'whole-log-read': ('contents', 'length > limit ? length - limit : 0', '0'),
    'pipe-opened': ('contents', ' || !regular.boolValue', ''),
    'moved-file-lost': ('contents', '    if (bookmark)\n        url =', '    if (NO)\n        url ='),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
console = (root / 'Sources/Typesetting/TSDocument-Console.m').read_text(encoding='latin1')
window = (root / 'Sources/Windows/TSConsoleWindow.m').read_text(encoding='latin1')
document = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin1')
preview = (root / 'Sources/Windows/TSPreviewWindow.m').read_text(encoding='latin1')

# Where the parts are called from.
state = method(document, '- (void)encodeRestorableStateWithCoder:(NSCoder *)coder')
assert '[self encodeConsoleWithCoder: coder];' in state, 'the console is kept with its document'
assert '[self restoreConsoleWithCoder: coder];' in method(document, '- (void)restoreStateWithCoder:(NSCoder *)coder')
assert document.count('[self keepConsoleForNextLaunch];') == 1
assert document.index('[self keepConsoleForNextLaunch];') < document.index('TSApplyRestoreWindows(outputWindow);'), 'RestoreWindows NO comes after'
assert '[outputWindow invalidateRestorableState];' in method(document, '- (void)setFileURL:(NSURL *)url')
for signature, call in (('- (void)encodeRestorableStateWithCoder:(NSCoder *)coder', '[self.myDocument encodeConsoleWithCoder:coder];'),
                        ('- (void)restoreStateWithCoder:(NSCoder *)coder', '[self.myDocument restoreConsoleWithCoder:coder];')):
    body = method(preview, signature)
    assert body.index(call) > body.index('isEqualToString:TSPreviewWindowRestorationIdentifier]'), 'with an external editor only: ' + call

jobs = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='latin1')
assert jobs.count('errorNumber = 0;') == jobs.count('errorNumber = 0;\n\twhichError = 0;\n\tself.keptConsoleContents = nil;') == 2, 'errors cleared: not kept'

run = method(jobs, '- (void) completeSaveFinished')
saved = method(jobs, '- (void) saveFinished: (NSDocument *)doc didSave:(BOOL)didSave contextInfo:(void *)contextInfo')
assert 'askingTypesetRequest = 0;' in saved[saved.index('@catch'):], 'an exception ends the question about -shell-escape too'
asked = jobs.index('askingTypesetRequest = request;')
assert jobs.count('askingTypesetRequest = request;') == 1 and '@selector(sheetDidEnd:returnCode:contextInfo:)' in jobs[asked:asked + 600], 'Abort Typesetting is enabled while -shell-escape is asked about'
assert jobs.count('self.consoleHasRun = YES;') == 1 and run.index('annotationsLetTypesetStart') < run.index('self.consoleHasRun = YES;') < run.index('[outputText selectAll:self];'), 'a run that does not begin leaves the log file'
shown = method(document, '- (void)displayConsoleReturningTo: (NSWindow *)origin')
assert shown.index('if (shownByRoot)') < shown.index('[self showLogInConsole];') < shown.index('[self makeConsoleKeyReturningTo: origin];')
html, split = ((root / 'Sources/Windows' / name).read_text(encoding='latin1') for name in ('TSHTMLWindow.m', 'TSFullSplitWindow.m'))
for text in (document, preview, html, split, window):
    assert 'canGotoError]' in method(text, '- (BOOL)validateMenuItem:(NSMenuItem *)'), 'Goto Error is the same in every window'
editor = (root / 'Sources/Windows/TSTextEditorWindow.m').read_text(encoding='latin1')
for text in (document, preview, html, split, window, editor):
    assert '@selector(abort:)' in method(text, '- (BOOL)validateMenuItem:(NSMenuItem *)') and 'canAbort]' in method(text, '- (BOOL)validateMenuItem:(NSMenuItem *)'), 'Abort Typesetting is the same in every window'

parts = {
    'replace': method(console, '- (void)replaceConsoleOutputWith:(NSString *)output'),
    'log': method(console, '- (void)showLogInConsole'),
    'can': method(console, '- (BOOL)canGotoError'),
    'sheet': method(jobs, '-(void)sheetDidEnd:(NSWindow *)sheet returnCode:(NSInteger)returnCode contextInfo:(void *)contextInfo'),
    'canabort': method(console, '- (BOOL)canAbort'),
    'abortbutton': method(console, '- (void)updateConsoleAbortEnabled'),
    'combine': method(document, '- (void)updateConsoleAbortTrash:(NSNotification *)notification'),
    'errors': method(console, '- (TSDocument *)errorDocument'),
    'take': method(console, '- (void)takeRestoredConsoleDocument'),
    'state': method(console, '- (void)consoleStateChanged'),
    'record': method(console, '- (void)recordShownConsoleDocument:(TSDocument *)document'),
    'title': method(document, '- (void) showConsoleTitleForPath: (NSString *)path'),
    'refresh': method(document, '- (void) refreshConsoleTitle'),
    'keep': method(console, '- (void)keepConsoleForNextLaunch'),
    'changed': method(console, '- (void)consoleContentsChanged:(NSNotification *)notification'),
    'encode': method(console, '- (void)encodeConsoleWithCoder:(NSCoder *)coder'),
    'restore': method(console, '- (void)restoreConsoleWithCoder:(NSCoder *)coder'),
    'given': method(document, '- (NSWindow *)consoleWindowForRestoration'),
    'wait': method(window, 'static void TSRestoreConsole(NSURL *url, NSInteger triesLeft, void (^completionHandler)(NSWindow *, NSError *))'),
    'class': method(window, '+ (void)restoreWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state'),
    'winrestore': method(window, '- (void)restoreStateWithCoder:(NSCoder *)coder'),
    'winencode': method(window, '- (void)encodeRestorableStateWithCoder:(NSCoder *)coder'),
}
sources = {'sheet': jobs, 'given': document, 'combine': document, 'title': document, 'refresh': document, 'wait': window, 'class': window, 'winencode': window, 'winrestore': window}
fragments = [('complete method: ' + key, sources.get(key, console), text) for key, text in parts.items()]
contents = (root / 'Sources/Typesetting/TSConsoleContents.m').read_text()
encodings = (root / 'Sources/App/TSEncodingSupport.m').read_text(encoding='latin1')
helpers = encodings.index('// UTF-8 in which each byte that does not start or continue a valid character is replaced')
helpers = encodings[helpers:encodings.index('// The byte order mark that starts data', helpers)]
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    text = contents if which == 'contents' else parts[which]
    assert text.count(old) == 1, args.mutation
    if which == 'contents':
        contents = text.replace(old, new)
    else:
        parts[which] = text.replace(old, new)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSConsoleContents.h"
#import "TSConsoleOutput.h"
#import "TSWindowTitles.h"
#import "TSConsoleButtonRow.h"
@interface TSEncodingSupport : NSObject
+ (NSString *)displayStringForData:(NSData *)data encoding:(NSStringEncoding)encoding;
@end
@implementation TSEncodingSupport
HELPERS
@end
#include <sys/stat.h>
#define NUMBEROFERRORS 20
static int failures;
static void check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }
static NSUserInterfaceItemIdentifier const TSConsoleWindowRestorationIdentifier = @"TSConsoleWindow";
@class TSDocument;
static BOOL TSSpreadCombineURLIsTemporary(NSURL *url) { return [url.lastPathComponent isEqual:@"combined.pdf"]; }
@interface TestWindow : NSObject
@property NSUInteger renewed;
- (void)invalidateRestorableState;
@end
@implementation TestWindow
- (void)invalidateRestorableState { self.renewed++; }
@end
@interface TestConsoleBase : NSWindow @end
@implementation TestConsoleBase
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder { }
- (void)restoreStateWithCoder:(NSCoder *)coder { }
@end
static NSString *const TSConsoleRestorationWidthKey = @"TSConsoleWindowWidth";
@interface TSConsoleWindow : TestConsoleBase <NSWindowRestoration>
@property (weak) TSDocument *myDocument;
@end
@interface TSDocument : NSDocument {
@public
    TSConsoleWindow *outputWindow; NSTextView *outputText; BOOL skipTextWindow;
    NSInteger errorLine[NUMBEROFERRORS]; NSString *errorLinePath[NUMBEROFERRORS]; NSString *errorText[NUMBEROFERRORS];
    NSInteger errorNumber, whichError; long guard; NSStringEncoding _encoding; BOOL showFullPath, experimentKey;
    NSUInteger typesetRequest, savedTypesetRequest, abortedTypesetRequest, askingTypesetRequest; BOOL warningGiven, omitShellEscape, taskDone; int starts;
}
@property TSConsoleContents *keptConsoleContents;
@property (copy) NSString *consoleTitlePath;
@property BOOL consoleHasRun;
@property TSDocument *rootDocument;
@property (strong) TSDocument *shownConsoleDocument;
@property NSButton *button, *abortButton, *trashButton;
- (void)updateConsoleAbortEnabled;
- (void)updateConsoleAbortTrash:(NSNotification *)notification;
- (BOOL)canAbort;
- (BOOL)experimentHasKeyWindow;
- (void)showLogInConsole;
- (TSDocument *)errorDocument;
+ (NSArray *)consoleDocuments;
- (void)recordShownConsoleDocument:(TSDocument *)document;
- (void)takeRestoredConsoleDocument;
- (void)consoleStateChanged;
@property (copy) NSString *restoredConsolePath;
- (void)showConsoleTitleForPath:(NSString *)path;
- (void)refreshConsoleTitle;
- (void)replaceConsoleOutputWith:(NSString *)output;
@property TestWindow *pdfKitWindow;
@property NSUInteger renewed, loads;
@property BOOL loadingRestoredWindows, loadedAsRestored;
@property NSWindowController *standardController;
- (NSWindow *)consoleWindowForRestoration;
@end
// Settings › Console: Abort and Trash Aux Files as one button.
static BOOL gCombined;
@interface TestSettings : NSObject @end
@implementation TestSettings
- (BOOL)boolForKey:(NSString *)key { return gCombined; }
@end
#define SUD ((TestSettings *)[TestSettings new])
#define ConsoleAbortTrashesAuxFilesKey @"combined"
WAIT
@implementation TSConsoleWindow
CLASSMETHOD
WINENCODE
WINRESTORE
@end
static NSArray *gConsoles;
static NSString *const TSShownConsolePathKey = @"TSShownConsolePath", *const TSShownConsoleIsOwn = @".";
@implementation TSDocument
+ (NSArray *)consoleDocuments { return gConsoles; }
- (void)load {
    outputWindow = [[TSConsoleWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    outputWindow.releasedWhenClosed = NO; outputWindow.myDocument = self;
    outputText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    self.button = [NSButton buttonWithTitle:@"Goto Error" target:nil action:@selector(doError:)];
    [outputWindow.contentView addSubview:self.button];
    self.abortButton = [NSButton buttonWithTitle:@"Abort" target:nil action:@selector(abort:)]; self.trashButton = [NSButton buttonWithTitle:@"Trash Aux Files" target:nil action:@selector(trashAUXFiles:)];
    [outputWindow.contentView addSubview:self.abortButton]; [outputWindow.contentView addSubview:self.trashButton]; _encoding = NSUTF8StringEncoding;
    self.pdfKitWindow = [TestWindow new];
    [self keepConsoleForNextLaunch];
}
- (void)makeWindowControllers { self.loads++; self.loadedAsRestored = self.loadingRestoredWindows; [self load]; }
- (void)invalidateRestorableState { self.renewed++; }
TITLE
REFRESH
REPLACE
LOG
STATE
TAKE
ERRORDOCUMENT
RECORD
CAN
COMBINE
ABORTBUTTON
CANABORT
SHEET
- (void)completeSaveFinished { starts++; }
- (void)endScriptTypesetRunRefusedForAnnotations:(BOOL)refused { }
- (BOOL)experimentHasKeyWindow { return experimentKey; }
KEEP
CHANGED
ENCODE
RESTORE
GIVEN
@end

static TSDocument *make(NSString *path) { TSDocument *d = [TSDocument new]; d.fileURL = [NSURL fileURLWithPath:path]; [d load]; return d; }
static TSDocument *typeset(NSString *path) { TSDocument *d = make(path); d.consoleHasRun = YES; return d; }
static NSKeyedUnarchiver *reader(NSData *data) {
    NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL]; u.requiresSecureCoding = YES; return u; }
static NSData *written(void (^write)(NSCoder *)) {
    NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES]; write(a); [a finishEncoding]; return a.encodedData; }
static NSData *kept(TSDocument *d) { return written(^(NSCoder *c) { [d encodeConsoleWithCoder:c]; }); }
static NSString *output(NSData *state) { return [TSConsoleContents contentsWithStateCoder:reader(state)].output; }
static void pump(double seconds) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static NSWindow *restored(NSString *identifier, NSData *state, double seconds, BOOL *answered) {
    __block NSWindow *window = nil; __block BOOL done = NO;
    [TSConsoleWindow restoreWindowWithIdentifier:identifier state:reader(state) completionHandler:^(NSWindow *w, NSError *e) { window = w; done = YES; }];
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!done && until.timeIntervalSinceNow > 0) pump(0.02);
    *answered = done; return window;
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSString *folder = @(argv[1]), *path = [folder stringByAppendingPathComponent:@"a.tex"];
    [@"x" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // What is kept follows the output, whatever changes it.
    TSDocument *d = typeset(path);
    check(output(kept(d)) == nil, @"an empty console: nothing comes back");
    NSUInteger first = d.renewed;
    TSAppendConsoleOutput(d->outputText, @"This is TeX\n! Undefined\n? ", nil);
    check([output(kept(d)) isEqual:@"This is TeX\n! Undefined\n? "] && d.renewed > first, @"TeX waits for an answer: its output so far is kept");
    TSAppendConsoleOutput(d->outputText, @"s\n", NSColor.redColor);
    check([output(kept(d)) hasSuffix:@"? s\n"], @"what is typed in the console is kept");
    TSAppendConsoleOutput(d->outputText, @"\nProcess aborted\n", nil);
    check([output(kept(d)) hasSuffix:@"Process aborted\n"], @"the output after Abort is kept");
    TSConsoleContents *before = d.keptConsoleContents; NSUInteger renewed = d.renewed;
    kept(d); kept(d);
    check(d.keptConsoleContents == before, @"kept again without a change: not converted again");
    d->outputText.textColor = NSColor.blueColor;
    check(d.keptConsoleContents == before && d.renewed == renewed, @"other colors are no change");
    [d->outputText selectAll:nil];
    [d->outputText replaceCharactersInRange:d->outputText.selectedRange withString:@""];
    check(output(kept(d)) == nil, @"a run has begun: the output of the one before is no longer kept");

    // On the next launch, and on the one after it without typesetting.
    TSAppendConsoleOutput(d->outputText, @"l.12 \\foo\n日本語 é 😀\n", nil);
    for (int i = 0; i < NUMBEROFERRORS; i++) { d->errorLine[i] = 12 + i; d->errorLinePath[i] = i ? nil : @"./b.tex"; d->errorText[i] = i == 1 ? @"\\foo" : nil; }
    d->errorNumber = NUMBEROFERRORS; d.keptConsoleContents = nil;
    NSData *state = kept(d);
    for (int launch = 1; launch <= 2; launch++) {
        TSDocument *next = make(path); next->guard = 4711; next->whichError = 3;
        [next restoreConsoleWithCoder:reader(state)];
        NSUInteger end = next->outputText.string.length;
        check([next->outputText.string isEqual:d->outputText.string] && end > 0 && next->outputText.selectedRange.location == end,
              [NSString stringWithFormat:@"launch %d: the last output is back, at its end", launch]);
        check([next.consoleTitlePath isEqual:[folder stringByAppendingPathComponent:@"a.pdf"]], [NSString stringWithFormat:@"launch %d: the title is that of a run", launch]);
        check(next->errorNumber == NUMBEROFERRORS && next->whichError == 0 && next->errorLine[0] == 12 && next->errorLine[19] == 31
              && [next->errorLinePath[0] isEqual:@"./b.tex"] && next->errorLinePath[1] == nil && [next->errorText[1] isEqual:@"\\foo"] && next->errorText[0] == nil,
              [NSString stringWithFormat:@"launch %d: Goto Error has its errors, from the first", launch]);
        state = kept(next);
    }
    {   // More errors than there is room for.
        NSMutableArray *many = [NSMutableArray array];
        for (int i = 0; i < NUMBEROFERRORS + 1; i++) [many addObject:[[TSConsoleError alloc] initWithLine:i + 1 path:nil text:nil]];
        TSConsoleContents *c = [[TSConsoleContents alloc] initWithOutput:@"x" errors:many];
        TSDocument *next = make(path);
        [next restoreConsoleWithCoder:reader(written(^(NSCoder *coder) { [c encodeWithStateCoder:coder]; }))];
        check(next->errorNumber == NUMBEROFERRORS, @"no more errors than there is room for");
    }
    {   // Typesetting has begun before macOS gives the state.
        TSDocument *next = make(path); next.consoleHasRun = YES; next.consoleTitlePath = @"/run.pdf"; TSAppendConsoleOutput(next->outputText, @"new", nil);
        [next restoreConsoleWithCoder:reader(state)];
        check([next->outputText.string isEqual:@"new"] && [next.consoleTitlePath isEqual:@"/run.pdf"], @"a run that has begun already keeps its output");
        next = make(path); [next restoreConsoleWithCoder:reader(written(^(NSCoder *c) { }))];
        check(next->outputText.string.length == 0 && next.consoleTitlePath == nil, @"the state of an earlier version: an empty console");
        next = make(path); [next restoreConsoleWithCoder:reader(written(^(NSCoder *c) { [c encodeObject:[@"text" dataUsingEncoding:NSUTF8StringEncoding] forKey:@"TSConsoleOutput"]; [c encodeObject:@[@"no", @{@"line": @"x"}, @{@"line": @0}, @{@"line": @7, @"path": @3}] forKey:@"TSConsoleErrors"]; }))];
        check([next->outputText.string isEqual:@"text"] && next->errorNumber == 1 && next->errorLine[0] == 7 && next->errorLinePath[0] == nil, @"errors of another kind are left out");
        unsigned char bytes[] = {0xff, 0xfe, 0x80};
        NSData *bad = [NSData dataWithBytes:bytes length:3];
        next = make(path); [next restoreConsoleWithCoder:reader(written(^(NSCoder *c) { [c encodeObject:bad forKey:@"TSConsoleOutput"]; }))];
        check(next->outputText.string.length == 0, @"output that cannot be read: an empty console");
    }
    {   // With an external editor the document is kept with its Preview.
        TSDocument *next = make(path); next->skipTextWindow = YES; NSUInteger own = next.renewed; TSAppendConsoleOutput(next->outputText, @"x", nil);
        check(next.pdfKitWindow.renewed >= 1 && next.renewed == own, @"with an external editor: the state of the Preview is renewed");
    }

    {   TSDocument *next = make(path); next.fileURL = nil; [next restoreConsoleWithCoder:reader(state)];
        check(next->outputText.string.length == 0 && next.consoleTitlePath == nil, @"a copy without a file has an empty console");
        check(!make([folder stringByAppendingPathComponent:@"combined.pdf"])->outputWindow.restorable, @"the console of a temporary PDF is not kept");
        TSDocument *unloaded = [TSDocument new];
        check(output(kept(unloaded)) == nil, @"a document whose windows are not loaded keeps nothing");
        NSURL *gone = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"gone.tex"]];
        check([TSDecodeRestorationFileURL(reader(written(^(NSCoder *c) { TSEncodeRestorationFileURL(gone, c); }))) isEqual:gone], @"a file without a bookmark is kept by its URL");
    }

    {   // The log file, while the console has no output of typesetting (#129).
        NSString *logPath = [folder stringByAppendingPathComponent:@"a.log"];
        void (^writeLog)(NSString *) = ^(NSString *text) { [text writeToFile:logPath atomically:YES encoding:NSUTF8StringEncoding error:NULL]; };
        TSDocument *next = make(path);
        [next showLogInConsole];
        check(next->outputText.string.length == 0 && [next->outputWindow.title isEqual:@"a console"] && next.button.enabled && [next canGotoError], @"no log file: an empty console, named after the document");
        writeLog(@""); [next showLogInConsole];
        check([next->outputWindow.title isEqual:@"a console"] && next.button.enabled, @"an empty log file is none");
        writeLog(@"This is TeX\n日本語\n"); [next showLogInConsole];
        check([next->outputText.string isEqual:@"This is TeX\n日本語\n"] && [next->outputWindow.title isEqual:@"a.log console"], @"a log file written meanwhile is shown, and the title says so");
        check(!next.button.enabled && ![next canGotoError], @"Goto Error is disabled, the button and the menu item");
        check(!next.abortButton.enabled && next.trashButton.enabled && ![next canAbort], @"Abort is disabled, the button and the menu item, and Trash Aux Files is not");
        next->experimentKey = YES; check([next canAbort], @"Abort Typesetting stays enabled in the Experiment panels"); next->experimentKey = NO;
        next->typesetRequest = 1; check([next canAbort], @"and while a Typeset waits for the save");
        next->abortedTypesetRequest = 1; check(![next canAbort], @"until it is stopped");
        next->typesetRequest = 2; next->savedTypesetRequest = 2; check(![next canAbort], @"a request that ended without starting, as when the save failed, leaves nothing to stop");
        next->askingTypesetRequest = 2; check([next canAbort], @"the question about -shell-escape is up: it can be stopped");
        [next sheetDidEnd:nil returnCode:NSAlertOtherReturn contextInfo:(void *)2]; check(![next canAbort] && next->starts == 0, @"the question was cancelled: nothing to stop");
        next->askingTypesetRequest = 2; next->abortedTypesetRequest = 2; check(![next canAbort], @"nor once it is stopped with the question up");
        gCombined = YES; [next updateConsoleAbortTrash:nil];
        check(next.abortButton.action == @selector(abortAndTrashAUXFiles:) && next.abortButton.enabled, @"the one button that also trashes the files is enabled");
        [next showLogInConsole]; check(next.abortButton.enabled, @"also when the log file is shown again");
        gCombined = NO; [next updateConsoleAbortTrash:nil];
        check(next.abortButton.action == @selector(abort:) && !next.abortButton.enabled, @"as two buttons again, Abort is disabled");
        [next showConsoleTitleForPath:[folder stringByAppendingPathComponent:@"a.pdf"]];
        check(next.abortButton.enabled && [next canAbort], @"typesetting begins: Abort is enabled"); [next showLogInConsole];
        next->showFullPath = YES; [next refreshConsoleTitle];
        check([next->outputWindow.title isEqual:[logPath stringByAppendingString:@" console"]], @"the title says so also with the full path");
        next->showFullPath = NO; [next refreshConsoleTitle];
        TSDocument *chapter = make([folder stringByAppendingPathComponent:@"c.tex"]); chapter.rootDocument = next;
        check(![chapter canGotoError], @"Goto Error is disabled in a chapter whose root shows its log file");
        // chapter.tex shows the console of book.tex, the root of its root; both are open on the next launch, with the console of middle.tex.
        for (int order = 0; order < 2; order++) for (int twice = 0; twice < 2; twice++) {
            [chapter recordShownConsoleDocument:next];
            NSData *chapterState = kept(chapter);
            TSDocument *c = make(chapter.fileURL.path), *middle = make([folder stringByAppendingPathComponent:@"m.tex"]), *book = make(path);
            gConsoles = order ? @[middle, book, c] : @[c, book, middle];
            [c restoreConsoleWithCoder:reader(chapterState)];
            NSArray *all = gConsoles; gConsoles = @[c, middle]; c.rootDocument = middle;
            check([c errorDocument] == nil, @"after a relaunch without the root, no other file is taken for it");
            gConsoles = all;
            if (twice) { chapterState = kept(c); c = make(chapter.fileURL.path); [c restoreConsoleWithCoder:reader(chapterState)]; }
            [book consoleWindowForRestoration]; [middle consoleWindowForRestoration]; if (order) [c errorDocument]; [c consoleWindowForRestoration]; c.rootDocument = middle;
            check([c errorDocument] == book && ![c canGotoError] && [middle errorDocument] == middle, @"after a relaunch, Goto Error is about the console shown for the chapter before");
            check([book errorDocument] == book, @"and about its own for the root");
            gConsoles = @[c, middle];
            check([c errorDocument] == book, @"also once it is closed");
            NSUInteger told = c.renewed; [c recordShownConsoleDocument:middle];
            check(c.renewed == told + 1, @"what is kept for the next launch is renewed");
            check([c errorDocument] == middle, @"until another console is shown for it");
            gConsoles = @[c, middle, book]; [c restoreConsoleWithCoder:reader(chapterState)];
            check([c errorDocument] == middle, @"what was shown since stays");
        }
        // Its own console was shown for a file that has got a root since.
        [chapter recordShownConsoleDocument:chapter];
        TSDocument *own = make(chapter.fileURL.path); gConsoles = @[next, own];
        [own restoreConsoleWithCoder:reader(kept(chapter))]; [own recordShownConsoleDocument:next];
        check([own errorDocument] == next, @"a console shown before anything else is asked is the one");
        own = make(chapter.fileURL.path); gConsoles = @[next, own]; [own restoreConsoleWithCoder:reader(kept(chapter))]; own.rootDocument = next;
        check([own errorDocument] == own, @"after a relaunch, its own console is not taken for that of its root");
        own = make([folder stringByAppendingPathComponent:@"renamed.tex"]); gConsoles = @[next, own]; [own restoreConsoleWithCoder:reader(kept(chapter))]; own.rootDocument = next;
        check([own errorDocument] == own, @"nor when the file has been renamed");
        gConsoles = @[];
        NSUInteger end = next->outputText.string.length;
        check(next->outputText.selectedRange.location == end, @"the end is shown");
        [next->outputText setSelectedRange:NSMakeRange(2, 3)]; [next showLogInConsole];
        check(NSEqualRanges(next->outputText.selectedRange, NSMakeRange(2, 3)), @"the same log file stays as it is");
        writeLog(@"later\n"); [next showLogInConsole];
        check([next->outputText.string isEqual:@"later\n"] && next->outputText.selectedRange.location == 6, @"a later log file replaces it, also while text is selected");
        TSAppendConsoleOutput(next->outputText, @"\nProcess aborted\n", nil);
        check(output(kept(next)) == nil, @"a log file is not kept for the next launch");
        [next showLogInConsole];
        check([next->outputText.string isEqual:@"later\n"], @"only the log file is shown");
        [next restoreConsoleWithCoder:reader(written(^(NSCoder *c) { }))]; [next showLogInConsole];
        check([next->outputText.string isEqual:@"later\n"] && !next.button.enabled, @"nothing was kept: the log file stays");
        // The console and the document come back in either order.
        for (int first = 0; first < 2; first++) {
            TSDocument *back = make(path);
            if (first) [back consoleWindowForRestoration];
            check(!first || [back->outputText.string isEqual:@"later\n"], @"the console comes back first: the log file");
            [back restoreConsoleWithCoder:reader(state)];
            if (!first) [back consoleWindowForRestoration];
            check(back.shownConsoleDocument == back, @"Goto Error is about the console restored");
            [back showLogInConsole];
            check([back->outputText.string isEqual:d->outputText.string] && [back->outputWindow.title isEqual:@"a console"] && back.button.enabled && [back canGotoError] && back->errorNumber == NUMBEROFERRORS,
                  [NSString stringWithFormat:@"order %d: the output that was kept wins, with its title and errors", first]);
            check([output(kept(back)) isEqual:d->outputText.string], @"and is kept again");
        }
        // A long log file: its end, also when the bytes read begin inside a character.
        NSString *line = [[@"" stringByPaddingToLength:78 withString:@"漢" startingAtIndex:0] stringByAppendingString:@"\n"];
        NSString *text = [[@"x" stringByPaddingToLength:1 withString:@"x" startingAtIndex:0] stringByAppendingString:[@"" stringByPaddingToLength:79 * 12000 withString:line startingAtIndex:0]];
        writeLog(text); check(TSEndOfLogFile(logPath).length == 4 * TSConsoleContentsLimit, @"only the end of a long log file is read");
        NSDate *begin = NSDate.date; [next showLogInConsole]; double seconds = -begin.timeIntervalSinceNow;
        check([next->outputText.string isEqual:[text substringFromIndex:text.length - TSConsoleContentsLimit]], @"the end of a long log file, as long as kept output, without a broken character");
        printf("a long log file: %.3f s\n", seconds);
        // Other encodings are read as the console reads them.
        [[@"é\n" dataUsingEncoding:NSISOLatin1StringEncoding] writeToFile:logPath atomically:YES];
        next->_encoding = NSISOLatin1StringEncoding; [next showLogInConsole];
        check([next->outputText.string isEqual:@"é\n"], @"the encoding of the document is used");
        [NSFileManager.defaultManager removeItemAtPath:logPath error:NULL]; [next showLogInConsole];
        check(next->outputText.string.length == 0 && [next->outputWindow.title isEqual:@"a console"] && next.button.enabled, @"the log file has gone: an empty console again");
        [NSFileManager.defaultManager createDirectoryAtPath:logPath withIntermediateDirectories:NO attributes:nil error:NULL];
        check(TSEndOfLogFile(logPath) == nil, @"a folder is no log file");
        [NSFileManager.defaultManager removeItemAtPath:logPath error:NULL];
        mkfifo(logPath.fileSystemRepresentation, 0600); alarm(20);
        check(TSEndOfLogFile(logPath) == nil, @"a pipe is not waited for"); alarm(0);
        [NSFileManager.defaultManager removeItemAtPath:logPath error:NULL];
        writeLog(@"log\n"); TSDocument *busy = typeset(path); [busy showConsoleTitleForPath:[folder stringByAppendingPathComponent:@"a.pdf"]]; [busy showLogInConsole];
        check(busy->outputText.string.length == 0 && [busy->outputWindow.title isEqual:@"a console"], @"a run that has written nothing yet: no log file");
        TSDocument *copy = make(path); copy.fileURL = nil; [copy showLogInConsole];
        check(copy->outputText.string.length == 0 && copy.consoleTitlePath == nil, @"a document without a file: as before");
        [NSFileManager.defaultManager removeItemAtPath:logPath error:NULL];
    }

    // The end of a long output.
    NSString *full = [@"" stringByPaddingToLength:TSConsoleContentsLimit withString:@"0123456789" startingAtIndex:0];
    check([[[TSConsoleContents alloc] initWithOutput:full errors:@[]].output isEqual:full], @"output as long as the limit is kept whole");
    check([[[TSConsoleContents alloc] initWithOutput:[@"ab" stringByAppendingString:full] errors:@[]].output isEqual:full], @"of a longer one the end is kept");
    NSString *rest = [full substringFromIndex:1];
    for (NSString *character in @[@"😀", @"e\u0301"]) {
        TSConsoleContents *c = [[TSConsoleContents alloc] initWithOutput:[character stringByAppendingString:rest] errors:@[]];
        check([c.output isEqual:rest], [NSString stringWithFormat:@"%@ is not cut in two", character]);
        check([output(written(^(NSCoder *coder) { [c encodeWithStateCoder:coder]; })) isEqual:rest], @"and what is left can be read");
    }

    // The window.
    d = make(path);
    check(d->outputWindow.restorationClass == TSConsoleWindow.class && [d->outputWindow.identifier isEqual:TSConsoleWindowRestorationIdentifier] && d->outputWindow.restorable,
          @"macOS keeps the console while it is open");
    NSData *place = written(^(NSCoder *c) { [d->outputWindow encodeRestorableStateWithCoder:c]; });
    {   // The console gives macOS back its own width, which windowWillResize:toSize: keeps from it.
        TSDocument *other = make(path); NSRect frame = NSMakeRect(60, 70, 640, 380);
        [d->outputWindow setFrame:frame display:NO];
        NSData *sized = written(^(NSCoder *c) { [d->outputWindow encodeRestorableStateWithCoder:c]; });
        [other->outputWindow restoreStateWithCoder:reader(sized)];
        check(NSWidth(other->outputWindow.frame) == 640, @"the console has the width it had");
        NSData *wide = written(^(NSCoder *c) { [c encodeDouble:90000 forKey:TSConsoleRestorationWidthKey]; });
        TSDocument *narrow = make(path);
        [narrow->outputWindow restoreStateWithCoder:reader(wide)];
        check(narrow->outputWindow.screen && NSWidth(narrow->outputWindow.frame) <= NSWidth(narrow->outputWindow.screen.visibleFrame), @"no wider than the screen");
        [other->outputWindow restoreStateWithCoder:reader(written(^(NSCoder *c) { }))];
        check(NSWidth(other->outputWindow.frame) == 640, @"no width kept: the window stays as it is");
    }
    NSDocumentController *controller = NSDocumentController.sharedDocumentController;
    BOOL answered = NO;
    [controller addDocument:d];
    check(restored(TSConsoleWindowRestorationIdentifier, place, 1, &answered) == d->outputWindow && answered, @"its document open: macOS gets the console");
    check(restored(@"other", place, 1, &answered) == nil && answered, @"another identifier: no window");
    [controller removeDocument:d];
    TSDocument *late = [TSDocument new]; late.fileURL = [NSURL fileURLWithPath:path];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [controller addDocument:late]; });
    NSWindow *w = restored(TSConsoleWindowRestorationIdentifier, place, 3, &answered);
    check(answered && w != nil && w == late->outputWindow && late.loads == 1 && late.loadedAsRestored && !late.loadingRestoredWindows,
          @"its document opened a moment later: the console waits, and the document is loaded once, as one macOS brings back");
    [controller removeDocument:late];
    NSString *moved = [folder stringByAppendingPathComponent:@"moved.tex"];
    [NSFileManager.defaultManager moveItemAtPath:path toPath:moved error:NULL];
    TSDocument *renamed = make(moved); [controller addDocument:renamed];
    check(restored(TSConsoleWindowRestorationIdentifier, place, 1, &answered) == renamed->outputWindow && answered, @"its file renamed meanwhile: found");
    [controller removeDocument:renamed];
    w = restored(TSConsoleWindowRestorationIdentifier, place, 8, &answered);
    check(answered && w == nil && controller.documents.count == 0, @"its document never opened: no console, and it opens no document itself");
    if (failures) return 1;
    puts("PASS: the console comes back with its last output, its errors and its window, and shows the log file while it has no output");
} return 0; }
'''
for placeholder, key in {'WAIT': 'wait', 'CLASSMETHOD': 'class', 'WINENCODE': 'winencode', 'WINRESTORE': 'winrestore', 'KEEP': 'keep', 'CHANGED': 'changed',
                         'ENCODE': 'encode', 'RESTORE': 'restore', 'GIVEN': 'given', 'TITLE': 'title', 'REFRESH': 'refresh',
                         'REPLACE': 'replace', 'LOG': 'log', 'CAN': 'can', 'COMBINE': 'combine', 'ABORTBUTTON': 'abortbutton', 'CANABORT': 'canabort', 'SHEET': 'sheet', 'ERRORDOCUMENT': 'errors', 'RECORD': 'record', 'TAKE': 'take', 'STATE': 'state'}.items():
    assert program.count('\n' + placeholder + '\n') == 1, placeholder
    program = program.replace('\n' + placeholder + '\n', '\n' + parts[key] + '\n')
program = program.replace('\nHELPERS\n', '\n' + helpers + '\n')
verify_embedded(program, fragments if not args.mutation else [])
with tempfile.TemporaryDirectory(prefix='texshop-console-restore-') as directory:
    temp = Path(directory)
    (temp / 'test.m').write_text(program, encoding='utf-8')
    (temp / 'TSConsoleContents.m').write_text(contents)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'), '-I', str(root / 'Sources/Typesetting'), '-I', str(root / 'Sources/Windows'),
                    str(temp / 'test.m'), str(temp / 'TSConsoleContents.m'), '-o', str(temp / 'test')], check=True)
    home = temp / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    environment = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    result = subprocess.run([str(temp / 'test'), str(temp)], timeout=60, env=environment, capture_output=True, text=True)
    lines = (result.stdout + result.stderr).strip()
    if args.mutation:
        assert result.returncode != 0, 'mutation not detected: ' + args.mutation
        failed = [line for line in lines.splitlines() if line.startswith('FAIL')]
        print('PASS: detected mutation ' + args.mutation + ': ' + (failed[0] if failed else 'stopped'))
    else:
        print(lines)
        result.check_returncode()
