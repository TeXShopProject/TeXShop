#!/usr/bin/env python3
"""A document in the single window of the source and the Preview closes by every path.

-[NSDocument close] closes the window controllers of the document one at a time, from the last. In the
single window the last one is that of the single window, whose -close used to close the source window
as well: both controllers went away in one step, and AppKit then read index 0 of an empty array and
threw. Closing the document (AppleScript's close, NSDocumentController's closeAllDocumentsWithDelegate:)
threw, and the document stayed in the list of documents with no window, so opening its file again showed
nothing. The close button, Window > Close All and Quit close the windows first and never threw. A document that is closing now closes the source window itself, after the single window.
Closing the single window closes the document, so it asks first, as closing the source window does (Issue #92):
AppKit asks only when the last window controller closes, and the hidden source window kept its own, so the
single window closed with no question about unsaved annotations or text. The close button and Close
(performClose:) now ask once; Cancel keeps the window and the document open. The production
-[TSDocument shouldCloseWindowController:delegate:shouldCloseSelector:contextInfo:] runs with a scripted
answer in place of -canCloseDocumentWithDelegate:..., which asks about the annotations and then the text.
The production -[TSDocument close] and -[TSFullSplitWindow close] run unchanged with a real NSDocument,
NSDocumentController and NSWindowControllers, and stand-ins for everything else. Nothing is shown on
screen and no user settings are read.
"""
import argparse, os, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

MUTATIONS = {
    'source-closed-anyway': ('window', '    if (! self.myDocument.closingDocument)\n        [[self.myDocument textWindow] close];\n',
                             '    [[self.myDocument textWindow] close];\n'),
    'never-marked': ('document', '    _closingDocument = YES;\n', ''),
    'single-window-not-asked': ('should', '        [self canCloseDocumentWithDelegate:delegate shouldCloseSelector:shouldCloseSelector contextInfo:contextInfo];\n        return;\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
window_source = source_file(root, 'TSFullSplitWindow.m').read_text(encoding='latin1')
document_source = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')

def fail(message):
    print('FAIL:', message, file=sys.stderr)
    sys.exit(1)

window_close = production_method(window_source, '- (void)close\n{\n    self.wasClosed = YES;')
document_close = production_method(document_source, '- (void)close\n{')
should_close = production_method(document_source, '- (void)shouldCloseWindowController:(NSWindowController *)windowController delegate:(id)delegate')
fragments = [('complete method:close (single window)', window_source, window_close),
             ('complete method:close (document)', document_source, document_close),
             ('complete method:shouldCloseWindowController:delegate:shouldCloseSelector:contextInfo:', document_source, should_close)]
if '@property (readonly) BOOL                closingDocument;' not in source_file(root, 'TSDocument.h').read_text(encoding='utf-8'):
    fail('TSDocument declares closingDocument')
# The document is marked once it really closes: not when a Replace All refuses the close.
guard, mark, ends = (document_close.index('[self isBeingReplacedIn]'), document_close.index('_closingDocument = YES;'),
                     document_close.index('[super close];'))
if not guard < mark < ends:
    fail('the document is marked closing after the Replace All guard and before AppKit closes its windows')

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import <objc/message.h>
typedef NS_ENUM(NSInteger, TSOwnTextFile) { TSOwnTextFileNone, TSOwnTextFileCommandCompletion };
static int bodies, checks;
static void check(BOOL ok, NSString *message) { checks++; if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); } }
@interface Stub : NSObject
- (void)stop; - (void)close; - (void)breakConnections;
@end
@implementation Stub
- (void)stop {} - (void)close {} - (void)breakConnections {}
@end
@interface TSToolbar : NSToolbar
- (void)turnVisibleOff:(BOOL)off;
@end
@implementation TSToolbar
- (void)turnVisibleOff:(BOOL)off {}
@end
@interface TSWindowManager : NSObject
+ (instancetype)sharedInstance; - (void)notifyActiveTextWindowClosed;
@end
@implementation TSWindowManager
+ (instancetype)sharedInstance { return [self new]; } - (void)notifyActiveTextWindowClosed {}
@end
@interface TSAppDelegate : NSObject
- (void)reReadCommandCompletionData;
@end
@implementation TSAppDelegate
- (void)reReadCommandCompletionData {}
@end
// Preview > Open Combined Spreads (#81): no combined PDFs in this test.
static inline BOOL TSSpreadCombineURLIsTemporary(NSURL *url) { (void)url; return NO; }
static inline void TSSpreadCombineRemoveWorkFolderOfURL(NSURL *url) { (void)url; }
@interface TSDocumentController : NSDocumentController
@end
@implementation TSDocumentController
@end
@interface TSTextEditorWindow : NSWindow
@property BOOL wasClosed;
@end
@implementation TSTextEditorWindow
- (void)close { self.wasClosed = YES; [super close]; }
@end
// The dividers of the document, which -[TSDocument close] tears down (#107).
@interface DividerStub : NSObject
@property NSInteger tearDowns;
- (void)tearDown;
@end
@implementation DividerStub
- (void)tearDown { self.tearDowns++; }
@end
@interface TSPreviewWindow : NSWindow
@property DividerStub *previewSplitDivider;
@end
@implementation TSPreviewWindow
@end
@class TSDocument;
@interface TSFullSplitWindow : NSWindow
@property (weak) TSDocument *myDocument;
@property BOOL wasClosed;
@end
@interface TSDocument : NSDocument {
    NSWindow *pdfWindow, *_htmlWindow, *outputWindow, *scrapPDFWindow, *scrapWindow;
    TSOwnTextFile _ownTextFile;
}
@property (strong) id rootDocument, shownConsoleDocument;
+ (NSArray *)consoleDocuments;
- (void)takeRestoredConsoleDocument;
@property (readonly) BOOL closingDocument;
@property BOOL annotationsExist;
@property Stub *sourceStatusBar, *textStatistics, *myPDFKitView, *myPDFKitView2;
@property NSTimer *tagTimer, *pdfRefreshTimer;
@property id pdfActivity;
@property TSPreviewWindow *pdfKitWindow;
@property NSWindow *logWindow;
@property DividerStub *fullSplitDivider, *sourceSplitDivider;
@property TSTextEditorWindow *textWindow;
@property TSFullSplitWindow *fullSplitWindow;
@property NSWindowController *standardController, *splitController;
// The scripted answers to the question asked before the document closes (YES: close), and how often it was asked.
@property NSMutableArray<NSNumber *> *answers;
@property NSInteger asks;
@end
@interface TSDocument (SpreadCombineStubs)
@property (nonatomic, readonly) BOOL isSpreadCombineResult;
@property (nonatomic, copy) NSArray<NSURL *> *spreadCombineOriginFiles;
- (NSURL *)spreadCombineSaveFolder;
- (BOOL)spreadCombineRefusesURL:(NSURL *)url;
- (BOOL)annotationRefusesURL:(NSURL *)url;
- (void)cancelSpreadCombineJob;
@end

@implementation TSDocument
+ (NSArray *)consoleDocuments { return @[]; }
- (void)takeRestoredConsoleDocument {}
- (BOOL)isSpreadCombineResult { return NO; }
- (NSArray<NSURL *> *)spreadCombineOriginFiles { return @[]; }
- (void)setSpreadCombineOriginFiles:(NSArray<NSURL *> *)files { (void)files; }
- (NSURL *)spreadCombineSaveFolder { return nil; }
- (BOOL)spreadCombineRefusesURL:(NSURL *)url { (void)url; return NO; }
- (void)cancelSpreadCombineJob {}
- (BOOL)isBeingReplacedIn { return NO; }
- (void)killRunningTasks { bodies++; }
- (void)closeExperiment {} - (void)cancelWatchFile {} - (void)stopExternalPDFObservation {} - (void)callSaveAnnotations {}
- (void)annotationWindowWillClose:(id)sender {}
+ (void)applySpellingDefaultUnlessDocumentIsMain {}
- (id)pdfView { return nil; }
- (id)getCallingWindow { return nil; }
- (void)setCallingWindow:(id)window {}
- (BOOL)readFromData:(NSData *)data ofType:(NSString *)type error:(NSError **)error { return YES; }
DOCUMENT_CLOSE
// Stands in for the production question (annotations, then text): answers as scripted, YES when nothing is.
- (void)canCloseDocumentWithDelegate:(id)delegate shouldCloseSelector:(SEL)shouldCloseSelector contextInfo:(void *)contextInfo
{
    self.asks++;
    BOOL answer = self.answers.count ? self.answers.firstObject.boolValue : YES;
    if (self.answers.count) [self.answers removeObjectAtIndex:0];
    if (answer) {
        [super canCloseDocumentWithDelegate:delegate shouldCloseSelector:shouldCloseSelector contextInfo:contextInfo];
        return;
    }
    if (delegate && shouldCloseSelector)
        ((void (*)(id, SEL, NSDocument *, BOOL, void *))objc_msgSend)(delegate, shouldCloseSelector, self, NO, contextInfo);
}
SHOULD_CLOSE
@end
@implementation TSFullSplitWindow
WINDOW_CLOSE
@end

static NSWindow *makeWindow(Class c) {
    NSWindow *w = [[c alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    return w;
}
// As makeWindowControllers, then Use One Window (doMove:) when one is YES.
static TSDocument *openDocument(BOOL one) {
    TSDocument *d = [TSDocument new];
    d.answers = [NSMutableArray array];
    [NSDocumentController.sharedDocumentController addDocument:d];
    d.textWindow = (TSTextEditorWindow *)makeWindow(TSTextEditorWindow.class);
    d.fullSplitWindow = (TSFullSplitWindow *)makeWindow(TSFullSplitWindow.class);
    d.fullSplitWindow.myDocument = d;
    d.standardController = [[NSWindowController alloc] initWithWindow:d.textWindow];
    [d addWindowController:d.standardController];
    d.splitController = [[NSWindowController alloc] initWithWindow:d.fullSplitWindow];
    d.pdfKitWindow = (TSPreviewWindow *)makeWindow(TSPreviewWindow.class);
    d.pdfKitWindow.previewSplitDivider = [DividerStub new];
    d.fullSplitDivider = [DividerStub new];
    d.sourceSplitDivider = [DividerStub new];
    if (one)
        [d addWindowController:d.splitController];
    return d;
}
// What the close button sends: not performClose: (Issue #92).
static void pressCloseButton(NSWindow *window) {
    NSButton *button = [window standardWindowButton:NSWindowCloseButton];
    [NSApp sendAction:button.action to:button.target from:button];
}
static void expectClosed(TSDocument *d, BOOL one, NSString *path, void (^close)(void)) {
    int before = bodies;
    NSString *thrown = nil;
    @try { close(); } @catch (NSException *x) { thrown = x.reason; }
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    check(thrown == nil, [NSString stringWithFormat:@"%@: nothing is thrown (%@)", path, thrown]);
    check(![NSDocumentController.sharedDocumentController.documents containsObject:d], [path stringByAppendingString:@": the document leaves the list of documents"]);
    check(d.windowControllers.count == 0, [path stringByAppendingString:@": no window controller is left"]);
    check(d.textWindow.wasClosed, [path stringByAppendingString:@": the source window is closed"]);
    if (one)
        check(d.fullSplitWindow.wasClosed, [path stringByAppendingString:@": the single window is closed"]);
    check(d.closingDocument && bodies > before, [path stringByAppendingString:@": the document closed as -[TSDocument close] does"]);
    // A direct close runs the body twice, the second time from the single window's close; a teardown is idempotent.
    check(d.fullSplitDivider.tearDowns >= 1 && d.sourceSplitDivider.tearDowns >= 1 && d.pdfKitWindow.previewSplitDivider.tearDowns >= 1,
          [NSString stringWithFormat:@"%@: the dividers are torn down (#107) (%ld %ld %ld)", path, (long)d.fullSplitDivider.tearDowns,
           (long)d.sourceSplitDivider.tearDowns, (long)d.pdfKitWindow.previewSplitDivider.tearDowns]);
}
int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        [TSDocumentController new];
        check([NSDocumentController.sharedDocumentController isKindOfClass:TSDocumentController.class], @"TSDocumentController is shared");

        TSDocument *d = openDocument(YES);
        expectClosed(d, YES, @"close", ^{ [d close]; });
        d = openDocument(YES);
        expectClosed(d, YES, @"Close in the single window", ^{ [d.fullSplitWindow performClose:nil]; });
        check(d.asks == 1, [NSString stringWithFormat:@"Close in the single window asks once before the document closes (%ld)", (long)d.asks]);
        d = openDocument(YES);
        expectClosed(d, YES, @"the close button of the single window", ^{ pressCloseButton(d.fullSplitWindow); });
        check(d.asks == 1, [NSString stringWithFormat:@"the close button of the single window asks once (%ld)", (long)d.asks]);
        // Cancel: the single window, its source window and the document stay.
        for (NSString *path in @[@"Close", @"the close button"]) {
            d = openDocument(YES);
            [d.answers addObject:@NO];
            if ([path isEqual:@"Close"]) [d.fullSplitWindow performClose:nil]; else pressCloseButton(d.fullSplitWindow);
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            check(d.asks == 1, [path stringByAppendingString:@" in the single window asks before closing"]);
            check(d.fullSplitDivider.tearDowns == 0 && d.sourceSplitDivider.tearDowns == 0 && d.pdfKitWindow.previewSplitDivider.tearDowns == 0,
                  [path stringByAppendingString:@" cancelled keeps the dividers"]);
            check(!d.fullSplitWindow.wasClosed && !d.textWindow.wasClosed && !d.closingDocument && d.windowControllers.count == 2
                  && [NSDocumentController.sharedDocumentController.documents containsObject:d],
                  [path stringByAppendingString:@" cancelled keeps the single window and the document open"]);
            expectClosed(d, YES, [path stringByAppendingString:@" again after Cancel"], ^{ pressCloseButton(d.fullSplitWindow); });
        }
        d = openDocument(YES);
        TSDocument *other = openDocument(NO);
        expectClosed(d, YES, @"closeAllDocumentsWithDelegate:", ^{
            [NSDocumentController.sharedDocumentController closeAllDocumentsWithDelegate:nil didCloseAllSelector:NULL contextInfo:NULL]; });
        check(NSDocumentController.sharedDocumentController.documents.count == 0 && other.windowControllers.count == 0,
              @"closeAllDocumentsWithDelegate: closes the other documents too");
        d = openDocument(YES);
        expectClosed(d, YES, @"AppleScript close", ^{
            NSScriptCommandDescription *description = [[NSScriptSuiteRegistry sharedScriptSuiteRegistry] commandDescriptionWithAppleEventClass:'core' andAppleEventCode:'clos'];
            NSCloseCommand *command = [[NSCloseCommand alloc] initWithCommandDescription:description];
            [d handleCloseScriptCommand:command];
            check(command.scriptErrorNumber == 0, @"AppleScript close reports no error"); });
        // Separate windows, and the single window again after Use Separate Windows.
        d = openDocument(NO);
        expectClosed(d, NO, @"close in separate windows", ^{ [d close]; });
        // The source window asks as before, once.
        d = openDocument(NO);
        expectClosed(d, NO, @"the close button of the source window", ^{ pressCloseButton(d.textWindow); });
        check(d.asks == 1, [NSString stringWithFormat:@"the source window asks once (%ld)", (long)d.asks]);
        d = openDocument(YES);
        [d removeWindowController:d.splitController];
        [d addWindowController:d.splitController];
        expectClosed(d, YES, @"close in the single window chosen again", ^{ [d close]; });
        printf("%d checks\n", checks);
    }
    return 0;
}
'''
texts = {'window': window_close, 'document': document_close, 'should': should_close}
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    assert texts[which].count(old) == 1, args.mutation
    texts[which] = texts[which].replace(old, new)
program = program.replace('WINDOW_CLOSE', texts['window']).replace('DOCUMENT_CLOSE', texts['document']).replace('SHOULD_CLOSE', texts['should'])
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory(prefix='texshop-one-window-close-') as directory:
    source = Path(directory) / 'test.m'
    source.write_text(program)
    binary = Path(directory) / 'test'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-w', '-I' + str(root / 'Tests'),
                    '-framework', 'Cocoa', str(source), '-o', str(binary)], check=True)
    home = Path(directory) / 'home'; (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(binary)], timeout=60, env={**os.environ, 'CFFIXED_USER_HOME': str(home)})
    if result.returncode:
        sys.exit(1)
print('PASS run-one-window-document-close')
