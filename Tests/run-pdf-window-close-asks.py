#!/usr/bin/env python3
"""Closing the window of a PDF opened by itself asks about its unsaved annotations, by every path (Issue #92).

The window's close button does not send performClose: (it sends a private action that asks the window
whether it should close and then sends -close), and only performClose: asked: the close button closed
a PDF with unsaved annotations with no question. The question is now asked from -windowShouldClose:,
which both the close button and Close (performClose:) ask; the Preview and HTML windows have no delegate,
so AppKit asks the window itself. It is asked once, Cancel keeps the window and the document open, and
the Preview of a source only closes, with no question (the document stays open, and its toolbar is
taken off with the text being edited kept).

The production -windowShouldClose:, -performClose: and -close of TSPreviewWindow and TSHTMLWindow run
unchanged in real windows, with a stand-in document whose question answers as scripted. Nothing is
shown on screen and no user settings are read.
"""
import argparse, os, subprocess, sys, tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import source_file

MUTATIONS = {
    'close-button-not-asked': ('TSPreviewWindow', '    return TSAnnotationGuardGoesOn([document guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES]);\n',
                               '    return YES;\n'),
    'cancel-closes': ('TSHTMLWindow', '    return TSAnnotationGuardGoesOn([document guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES]);\n',
                      '    [document guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES];\n    return YES;\n'),
    'asked-twice': ('TSPreviewWindow', '    [super performClose:sender];\n    if ([document skipTextWindow] && self.isVisible)\n',
                    '    [document guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES];\n    [super performClose:sender];\n    if ([document skipTextWindow] && self.isVisible)\n'),
    'source-preview-asks': ('TSPreviewWindow', '    if (![document skipTextWindow])\n        return YES;\n', ''),
    'toolbar-stays': ('TSPreviewWindow', '    [theDocument annotationWindowWillClose: self];\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]

texts, fragments = {}, []
for name in ('TSPreviewWindow', 'TSHTMLWindow'):
    source = source_file(root, name + '.m').read_text(encoding='utf-8')
    parts = [production_method(source, signature) for signature in
             ('- (BOOL)windowShouldClose:(NSWindow *)sender\n{', '- (void)performClose:(id)sender\n{', '- (void)close\n{')]
    fragments += [('complete method:%s %s' % (name, part.split('\n')[0]), source, part) for part in parts]
    texts[name] = '\n'.join(parts)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSAnnotationGuard.h"
static int checks, failures;
static void check(BOOL ok, NSString *message) { checks++; if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); failures++; } }

// The document, reduced to what the windows use: its question answers as scripted.
@interface TSDocument : NSObject
@property BOOL skipTextWindow;
@property NSMutableArray<NSNumber *> *answers;
@property NSInteger asks, closes, revokes, boxResets;
@property (weak) NSWindow *toolbarTakenOffFrom;
- (TSAnnotationGuardResult)guardAnnotationsWithToken:(TSAnnotationToken)token interactive:(BOOL)interactive;
- (void)revokeAnnotationDiscardWithToken:(TSAnnotationToken)token;
- (void)annotationWindowWillClose:(NSWindow *)window;
- (void)resetPreviewPageBox;
- (void)close;
@end
@implementation TSDocument
- (instancetype)init { if ((self = [super init])) _answers = [NSMutableArray array]; return self; }
- (TSAnnotationGuardResult)guardAnnotationsWithToken:(TSAnnotationToken)token interactive:(BOOL)interactive
{
    self.asks++;
    check(token == TSAnnotationTokenClose && interactive, @"the question is asked for closing, with the user");
    NSNumber *answer = self.answers.firstObject;
    if (answer) [self.answers removeObjectAtIndex:0];
    return answer ? (TSAnnotationGuardResult)answer.integerValue : TSAnnotationGuardContinue;
}
- (void)revokeAnnotationDiscardWithToken:(TSAnnotationToken)token { self.revokes++; }
- (void)annotationWindowWillClose:(NSWindow *)window { self.toolbarTakenOffFrom = window; }
- (void)resetPreviewPageBox { self.boxResets++; }
- (void)close { self.closes++; }
@end

@interface TSPreviewWindow : NSWindow
@property (weak) TSDocument *myDocument;
@property BOOL willClose, previewClosed, closed;
@end
@implementation TSPreviewWindow
PREVIEW_METHODS
@end
@interface TSHTMLWindow : NSWindow
@property (weak) TSDocument *myDocument;
@property BOOL willClose;
@end
@implementation TSHTMLWindow
HTML_METHODS
@end

static NSWindow *makeWindow(Class c, TSDocument *document) {
    NSWindow *w = [[c alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    [(id)w setMyDocument:document];
    return w;
}
// What the close button sends: not performClose:.
static void pressCloseButton(NSWindow *window) {
    NSButton *button = [window standardWindowButton:NSWindowCloseButton];
    [NSApp sendAction:button.action to:button.target from:button];
}
static void closeBy(NSString *path, NSWindow *window) {
    if ([path isEqual:@"Close"]) [window performClose:nil]; else pressCloseButton(window);
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        // After NSApplication, which installs a handler of its own.
        NSSetUncaughtExceptionHandler(FailOnException);
        for (Class windowClass in @[TSPreviewWindow.class, TSHTMLWindow.class]) {
            NSString *kind = NSStringFromClass(windowClass);
            NSButton *button = [makeWindow(windowClass, nil) standardWindowButton:NSWindowCloseButton];
            check(button.action != @selector(performClose:), @"the close button does not send performClose: (what this test is about)");
            for (NSString *path in @[@"Close", @"the close button"]) {
                NSString *where = [NSString stringWithFormat:@"%@, %@", kind, path];
                // Cancelled, or not asked because the PDF is busy: nothing closes.
                for (NSNumber *answer in @[@(TSAnnotationGuardCancelled), @(TSAnnotationGuardRefused)]) {
                    TSDocument *document = [TSDocument new];
                    document.skipTextWindow = YES;
                    [document.answers addObject:answer];
                    NSWindow *window = makeWindow(windowClass, document);
                    closeBy(path, window);
                    check(document.asks == 1, [where stringByAppendingString:@": a PDF opened by itself asks about its annotations"]);
                    check(document.closes == 0 && ![(id)window willClose] && [(id)window myDocument] == document,
                          [where stringByAppendingString:@": Cancel keeps the window and the PDF open"]);
                }
                // Saved, or Don't Save: the PDF closes with its window, after one question.
                for (NSNumber *answer in @[@(TSAnnotationGuardContinue), @(TSAnnotationGuardDiscardApproved)]) {
                    TSDocument *document = [TSDocument new];
                    document.skipTextWindow = YES;
                    [document.answers addObject:answer];
                    NSWindow *window = makeWindow(windowClass, document);
                    closeBy(path, window);
                    check(document.asks == 1, [NSString stringWithFormat:@"%@: asked once (%ld)", where, (long)document.asks]);
                    check(document.closes == 1 && [(id)window willClose], [where stringByAppendingString:@": the PDF closes with its window"]);
                }
            }
        }
        // The Preview of a source only closes: no question, the document stays, the toolbar is taken off.
        for (NSString *path in @[@"Close", @"the close button"]) {
            TSDocument *document = [TSDocument new];
            TSPreviewWindow *window = (TSPreviewWindow *)makeWindow(TSPreviewWindow.class, document);
            closeBy(path, window);
            check(document.asks == 0 && document.closes == 0 && window.previewClosed,
                  [path stringByAppendingString:@": the Preview of a source closes with no question, and the source stays open"]);
            check(document.toolbarTakenOffFrom == window,
                  [path stringByAppendingString:@": the Preview of a source takes its annotation toolbar off (the text being edited is kept)"]);
        }
        printf("%d checks\n", checks);
    }
    return failures ? 1 : 0;
}
'''
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    texts[which] = replace_counted(texts[which], old, new, args.mutation)
program = program.replace('PREVIEW_METHODS', texts['TSPreviewWindow']).replace('HTML_METHODS', texts['TSHTMLWindow'])
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory(prefix='texshop-pdf-window-close-') as directory:
    source = Path(directory) / 'test.m'
    source.write_text(program)
    binary = Path(directory) / 'test'
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-w', '-I' + str(root / 'Tests'),
                            '-I' + str(root / 'Sources/Preview'), '-framework', 'Cocoa', '-framework', 'Quartz',
                            str(source), str(source_file(root, 'TSAnnotationGuard.m')), '-o', str(binary)], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    home = Path(directory) / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(binary)], timeout=60, env={**os.environ, 'CFFIXED_USER_HOME': str(home)}, capture_output=True, text=True)
    print(result.stdout, end='')
    print(result.stderr, end='', file=sys.stderr)
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
        sys.exit(0)
    if result.returncode:
        if not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit(1)
print('PASS run-pdf-window-close-asks')
