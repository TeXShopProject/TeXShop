#!/usr/bin/env python3
"""Show Console and Open Log File in a chapter whose root is not open open the root and show its console
or its log. The console then returns to the chapter, also through a root that has a root itself; files that
name each other show the console of the first; and Goto Error is about the console that was shown. The methods
run unchanged, with stand-ins for the documents and their controller; no window is made.

--mutation=NAME undoes one part, and the test must then fail."""
from pathlib import Path
from production_fragments import method as fragment
from mutation_outcome import replace_counted, require_failed_check, broken
import subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='latin-1')
start = source.index('- (BOOL) checkRootFile: (NSString *)nameString forTask:(NSInteger)task')
method = source[start:source.index('\n}\n', start) + 3]
document = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin-1')
console = (root / 'Sources/Typesetting/TSDocument-Console.m').read_text(encoding='latin-1')
method += ''.join(fragment(text, signature) for text, signature in (
    (source, '- (BOOL)rootDocumentDoesTask:(NSInteger)task'),
    (document, '- (void)displayConsoleReturningTo: (NSWindow *)origin'),
    (console, '- (BOOL)namesRootDocumentLeadingToConsole:(TSDocument *)root'),
    (console, '- (BOOL)isConsoleReturnCandidate:(NSWindow *)window'),
    (console, '- (void)recordShownConsoleDocument:(TSDocument *)document'), (console, '- (void)takeRestoredConsoleDocument'), (console, '- (TSDocument *)errorDocument'), (console, '- (BOOL)canGotoError'),
    (document, '- (void) doError: sender'), (document, '- (void)gotoNextError')))
assert '[self rootDocumentDoesTask: RootForLogFile]' in fragment(document, '- (void)displayLog: (id)sender')
closing = fragment(document, '- (void)close\n')
assert 0 < closing.find('[document takeRestoredConsoleDocument];') < closing.index('[super close]'), 'files keep the root restored for them once it closes'
assert all('self.%s = nil;' % name in closing[closing.index('[super close]'):] for name in ('rootDocument', 'shownConsoleDocument')), 'files that name each other are let go when closed'
jobs = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='latin-1')
began = jobs[jobs.index('\t\tself.consoleHasRun = YES;\n'):]
method += '\n- (void)runBegins\n{\n' + began[:began.index('\t\t[outputText')].split('\n', 1)[1] + '}\n'
header = (root / 'Sources/Document/TSDocument.h').read_text(encoding='latin-1')
tasks = header[header.index('enum RootCommand'):]
tasks = tasks[:tasks.index('};') + 2]

MUTATIONS = {
    'console-not-shown': ('            if (task == RootForConsole)\n                [obj displayConsoleReturningTo:self.consolePendingReturnWindow];', '            if (task == RootForConsole)\n                ;'),
    'log-not-shown': ('            else\n                [obj displayLog:nil];', '            else\n                ;'),
    'returns-to-root': ('self.consolePendingReturnWindow = origin;', 'self.consolePendingReturnWindow = [NSApp keyWindow];'),
    'root-not-known': ('            self.rootDocument = obj;\n            if([SUD', '            if([SUD'),
    'endless': ('if (self.askingRootDocument)', 'if (NO)'),
    'root-named-before': ('\t[self recordShownConsoleDocument: self];\n\tfor', '\tfor'),
    'chapter-not-told': ('if (document.askingRootDocument)', 'if (NO)'),
    'console-by-root': ('if ([outputWindow isKeyWindow])', 'if (NO)'),
    'run-not-told': ('\t[self.typesetRequester recordShownConsoleDocument: self];\n', ''),
    'own-errors': ('[[self errorDocument] gotoNextError]', '[self gotoNextError]'),
    'own-line': ('! [path isEqualToString: ownPath]', 'NO'),
    'absolute-path': ('if (! [path isAbsolutePath])', 'if (YES)'),
    'closed-window': ('_closingDocument || !', '!'),
    'folded-source': ('\t[document revealFullSplitSide: YES];\n', ''),
    'root-let-go': ('return self.shownConsoleDocument ?: (self.rootDocument ?: self);', 'return self.rootDocument ? (self.shownConsoleDocument ?: self.rootDocument) : self;'),
    'chapter-refused': ('[document namesRootDocumentLeadingToConsole:self]', '[document namesRootDocument:self]'),
}
mutation = sys.argv[1].replace('--mutation=', '') if len(sys.argv) > 1 else ''
if mutation:
    if mutation not in MUTATIONS:
        raise SystemExit('unknown mutation ' + mutation)
    method = replace_counted(method, *MUTATIONS[mutation][:2], mutation, *MUTATIONS[mutation][2:])
for old, new in (('[NSApp orderedDocuments]', 'gOpen'), ('[NSApp keyWindow]', 'gKey'), ('[NSApp delegate]', '(id)nil'),
                 ('[NSDocumentController sharedDocumentController]', '(id)[Controller new]'), ('NSWindow', 'NSObject'), ('[[self textStorage] string]', '@""')):
    method = method.replace(old, new)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TSWindowTitles.h"
TASKS
@interface Settings : NSObject @end
static BOOL gMiniaturize;
@implementation Settings - (BOOL)boolForKey:(NSString *)key { return [key isEqual:@"MiniaturizeRootFile"] && gMiniaturize; } @end
static Settings *SUD;
static NSString *AutomaticUTF8MACtoUTF8ConversionKey = @"NFC", *MiniaturizeRootFileKey = @"MiniaturizeRootFile";
@interface NSString (Probe) - (NSString *)normalizedStringWithModifiedNFC; @end
@implementation NSString (Probe) - (NSString *)normalizedStringWithModifiedNFC { return self; } @end
static BOOL IsKey(id window);
@interface TSTextEditorWindow : NSObject
- (BOOL)isKeyWindow;
- (void)makeKeyAndOrderFront:(id)s;
@property BOOL wasClosed; @property NSUInteger miniaturized;
@end
@implementation TSTextEditorWindow - (void)makeKeyAndOrderFront:(id)s {} - (void)miniaturize:(id)sender { self.miniaturized++; } - (BOOL)isKeyWindow { return IsKey(self); } @end
@interface TSAppDelegate : NSObject - (void)nextTeXWindow:(id)sender; @end
@interface Controller : NSObject @end
// The root is opened with its file only when the file opens (run-root-opened-together.py).
@interface TSDocumentController : NSDocumentController + (instancetype)sharedTeXShopController; - (BOOL)isOpeningDocumentAtURL:(NSURL *)url whenOpen:(void (^)(NSDocument *))handler; @end
@implementation TSDocumentController + (instancetype)sharedTeXShopController { return nil; } - (BOOL)isOpeningDocumentAtURL:(NSURL *)url whenOpen:(void (^)(NSDocument *))handler { return NO; } @end
static NSDictionary *gRoots; static NSMutableArray *gOpen; static NSObject *gKey; static BOOL gCancel;
static BOOL IsKey(id window) { return window == gKey; }
@interface TSDocument : NSObject { @public TSTextEditorWindow *textWindow, *outputWindow; id fullSplitWindow; BOOL _externalEditor, fileIsTex, _closingDocument; NSInteger errorNumber, whichError, errorLine[2]; NSString *errorLinePath[2], *errorText[2]; BOOL taskDone, aggressiveTrash, useFullSplitWindow; NSInteger pdfSyncLine; NSUInteger pdfCharacterIndex; id textView; }
@property (strong) NSURL *fileURL; @property (strong) TSDocument *rootDocument; @property BOOL abortsRootBeforeTrash;
@property BOOL askingRootDocument; @property (copy) NSString *restoredConsolePath; - (void)consoleStateChanged; - (void)takeRestoredConsoleDocument; - (void)recordShownConsoleDocument:(TSDocument *)d;
 @property (strong) TSDocument *shownConsoleDocument; @property (copy) NSString *named, *consoleTitlePath; @property (strong) NSObject *consolePendingReturnWindow;
@property NSInteger line, revealed; @property (weak) TSDocument *typesetRequester; - (void)runBegins;
@property (strong) id myPDFKitView;
- (TSDocument *)errorDocument; - (void)doError:(id)s; - (void)gotoNextError; - (void)toLine:(NSInteger)l; - (void)toLine:(NSInteger)l andSubstring:(id)t; - (void)revealFullSplitSide:(BOOL)b;
@property NSUInteger consoles, logs, missing; @property (strong) NSObject *origin;
- (TSTextEditorWindow *)textWindow; - (id)fullSplitWindow; - (BOOL)useFullSplitWindow; - (BOOL)isIllustratorPreview;
- (void)displayConsole:(id)s; - (void)displayConsoleReturningTo:(NSObject *)o; - (void)displayLog:(id)s; - (void)reDisplayLog; - (void)printDocument:(id)s;
- (void)doPreviewSyncWithFilename:(NSString *)f andLine:(NSInteger)l andCharacterIndex:(NSUInteger)c andTextView:(id)v;
- (void)setCallingWindow:(id)w; - (void)doErrorWithLine:(NSInteger)l andPath:(NSString *)p; - (void)readPendingAnnotatedPDF; - (void)bringPdfWindowFront; - (void)takeTypesetRequestOptionsFrom:(id)d;
- (void)takeTypesetReturnFrom:(id)d; - (void)continueTypesetRequestOf:(id)d; - (void)setTypesetReturnHandedOver:(BOOL)b;
- (void)abortTypesettingOutputOnly:(BOOL)o announcingIdle:(BOOL)a; - (void)trashAUXWithAggressiveness:(BOOL)a;
- (void)endScriptTypesetRunRefusedForAnnotations:(BOOL)b; - (void)reportMissingRootFile:(NSString *)n forTask:(NSInteger)t;
- (BOOL)checkRootFile:(NSString *)nameString forTask:(NSInteger)task;
- (BOOL)rootDocumentDoesTask:(NSInteger)task; - (BOOL)canGotoError; + (NSArray<TSDocument *> *)consoleDocuments;
- (BOOL)namesRootDocument:(TSDocument *)root; - (BOOL)namesRootDocumentLeadingToConsole:(TSDocument *)root; - (BOOL)isConsoleReturnCandidate:(NSObject *)window;
@end
static NSString *const TSShownConsoleIsOwn = @".";
@implementation TSDocument
- (instancetype)init { if ((self = [super init])) fileIsTex = YES, textWindow = [TSTextEditorWindow new], outputWindow = [TSTextEditorWindow new]; return self; }
- (NSString *)windowNibName { return @"TSDocument"; }
- (TSTextEditorWindow *)textWindow { return textWindow; } - (id)fullSplitWindow { return nil; } - (BOOL)useFullSplitWindow { return NO; }
- (BOOL)isIllustratorPreview { return NO; }
- (void)consoleStateChanged {}
- (void)toLine:(NSInteger)l { self.line = l; } - (void)toLine:(NSInteger)l andSubstring:(id)t { self.line = l; } - (void)revealFullSplitSide:(BOOL)b { if (useFullSplitWindow) self.revealed++; }
- (void)setCallingWindow:(id)w {} - (void)takeTypesetRequestOptionsFrom:(id)d {} - (void)takeTypesetReturnFrom:(id)d {} - (void)setTypesetReturnHandedOver:(BOOL)b {}
// Typesetting is handed on to the next root; the last one starts it, or it is cancelled there.
- (void)continueTypesetRequestOf:(TSDocument *)d { self.typesetRequester = d.typesetRequester ?: d; if (![self checkMasterFile:@"" forTask:RootForTexing] && !gCancel) [self runBegins]; }
- (void)displayConsole:(id)s { [self displayConsoleReturningTo:gKey]; }
// The root file as -checkMasterFile:forTask: reads it, and the console and the log as they are shown.
- (BOOL)checkMasterFile:(NSString *)text forTask:(NSInteger)task {
    static int asked; if (++asked > 200) { puts("FAIL: files that name each other are asked without end"); exit(1); }
    return self.named != nil && [self checkRootFile:self.named forTask:task]; }
- (BOOL)checkRootFile_forTask:(NSInteger)task { return NO; }
- (void)showLogInConsole { self.consoleTitlePath = [self.fileURL.path.stringByDeletingPathExtension stringByAppendingPathExtension:@"log"]; }
- (void)makeConsoleKeyReturningTo:(NSObject *)o { self.consoles++; self.origin = o; }
- (void)displayLog:(id)s { if ([self rootDocumentDoesTask:RootForLogFile]) return; self.logs++; }
+ (NSArray<TSDocument *> *)consoleDocuments { return gOpen; }
- (BOOL)namesRootDocument:(TSDocument *)root { return root != self && [self.named.stringByStandardizingPath isEqual:root.fileURL.path.stringByStandardizingPath]; }
- (BOOL)isConsoleReturnWindow:(NSObject *)window { return window == textWindow; }
- (void)reportMissingRootFile:(NSString *)n forTask:(NSInteger)t { self.missing++; }
METHOD
@end
@implementation Controller
// The root comes to the front as it opens.
- (id)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)display error:(NSError **)error {
    for (TSDocument *open in gOpen) if ([open.fileURL.path.stringByStandardizingPath isEqual:url.path.stringByStandardizingPath]) return open;
    TSDocument *d = [TSDocument new]; d.fileURL = url; d.named = gRoots[url.path]; [gOpen addObject:d]; gKey = d->textWindow; return d; }
@end
static int failures;
static void check(BOOL ok, NSString *what) { if (!ok) { printf("FAIL: %s\n", what.UTF8String); failures++; } }
static void show(TSDocument *d, NSInteger task) { if (task == RootForConsole) [d displayConsole:nil]; else [d displayLog:nil]; }
static void pump(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
int main(int argc, char **argv) { @autoreleasepool {
    SUD = [Settings new];
    NSString *path = @(argv[1]);
    for (NSNumber *task in @[@(RootForConsole), @(RootForLogFile)]) for (int small = 0; small < 2; small++) {
        BOOL console = task.integerValue == RootForConsole; gMiniaturize = small;
        NSString *name = [NSString stringWithFormat:@"%@, minimized %d", console ? @"console" : @"log", small];
        TSDocument *chapter = [TSDocument new]; chapter.fileURL = [NSURL fileURLWithPath:@"/chapter.tex"];
        gOpen = [NSMutableArray arrayWithObject:chapter]; gKey = chapter->textWindow;
        chapter.named = path; show(chapter, task.integerValue); pump();
        check(chapter.consoles + chapter.logs == 0, [name stringByAppendingString:@": handled by the root"]);
        TSDocument *opened = gOpen.lastObject;
        check(opened != chapter && opened.consoles == console && opened.logs == !console, [name stringByAppendingString:@": the root just opened shows it once"]);
        check(!console || opened.origin == chapter->textWindow, [name stringByAppendingString:@": it returns to the chapter"]);
        check(opened->textWindow.miniaturized == small, [name stringByAppendingString:@": the setting for the root is followed"]);
        check(chapter.rootDocument == opened, [name stringByAppendingString:@": the chapter knows its root"]);
        gKey = chapter->textWindow;
        show(chapter, task.integerValue); pump();
        check(gOpen.count == 2 && opened.consoles + opened.logs == 2, [name stringByAppendingString:@": the root is open now, and shows it again"]);
        chapter.named = @"/none/no.tex"; show(chapter, task.integerValue);
        check(chapter.consoles + chapter.logs == 0 && chapter.missing == 1, [name stringByAppendingString:@": a missing root is reported"]);
    }
    gMiniaturize = NO;
    NSString *folder = path.stringByDeletingLastPathComponent;
    NSString *(^file)(NSString *) = ^(NSString *name) { return [folder stringByAppendingPathComponent:name]; };
    alarm(20);
    // Files that name each other, the other one open or not.
    for (NSNumber *task in @[@(RootForConsole), @(RootForLogFile)]) for (int open = 0; open < 2; open++) {
        gRoots = @{file(@"b.tex"): file(@"a.tex")};
        TSDocument *a = [TSDocument new], *b = [TSDocument new]; a.fileURL = [NSURL fileURLWithPath:file(@"a.tex")]; a.named = file(@"b.tex");
        b.fileURL = [NSURL fileURLWithPath:file(@"b.tex")]; b.named = file(@"a.tex");
        gOpen = [NSMutableArray arrayWithObject:a]; if (open) [gOpen addObject:b]; gKey = a->textWindow;
        for (int again = 1; again < 3; again++) {
            show(a, task.integerValue); b = gOpen.lastObject;
            check(gOpen.count == 2 && a.consoles + a.logs == again && b.consoles + b.logs == 0, @"files that name each other: the first shows its own, once");
        }
        check(task.integerValue != RootForConsole || (a.shownConsoleDocument == a && ![a canGotoError]), @"and Goto Error is about it");
        // Opening the log in its own window, or the root becoming the one of another use, changes nothing for the console.
        if (task.integerValue == RootForConsole) {
            a.rootDocument = b; b.consoleTitlePath = nil; [a displayLog:nil];
            check(![a canGotoError], @"Goto Error stays disabled after the log is opened");
            check(a.rootDocument == b, @"the root shared with other commands is left alone");
        }
    }
    // A file that has shown its own console is then given a root, open or not, and typeset.
    for (int open = 0; open < 2; open++) {
        gRoots = @{}; TSDocument *a = [TSDocument new]; a.fileURL = [NSURL fileURLWithPath:file(@"a.tex")];
        gOpen = [NSMutableArray arrayWithObject:a]; gKey = a->textWindow; [a displayConsole:nil];
        if (open) [[Controller new] openDocumentWithContentsOfURL:[NSURL fileURLWithPath:file(@"b.tex")] display:YES error:NULL];
        a.named = file(@"b.tex"); gCancel = YES; [a checkMasterFile:@"" forTask:RootForTexing];
        check([a errorDocument] == a && ![a canGotoError], @"typesetting cancelled: Goto Error is still about the log file shown");
        gCancel = NO; [a checkMasterFile:@"" forTask:RootForTexing];
        check(gOpen.count == 2 && [a errorDocument] == gOpen.lastObject, @"after typesetting, Goto Error is about the root");
        // The root is closed, and nothing else keeps it.
        @autoreleasepool { TSDocument *b = gOpen.lastObject; b->errorNumber = 1; b->errorLine[0] = 17; b.consoleTitlePath = file(@"b.pdf"); b.shownConsoleDocument = nil; b->_closingDocument = YES; [gOpen removeObject:b]; }
        a.rootDocument = nil; [a doError:nil];
        check(gOpen.count == 2 && [gOpen.lastObject line] == 17, @"the errors of a root opened to typeset, and closed since, are gone to");
    }
    // A root that has a root: none, one or both of them open.
    for (int open = 0; open < 3; open++) {
        gRoots = @{file(@"b.tex"): file(@"c.tex")};
        TSDocument *a = [TSDocument new]; a.fileURL = [NSURL fileURLWithPath:file(@"a.tex")]; a.named = file(@"b.tex");
        gOpen = [NSMutableArray arrayWithObject:a];
        for (NSString *name in [@[@"b.tex", @"c.tex"] subarrayWithRange:NSMakeRange(0, open)]) [[Controller new] openDocumentWithContentsOfURL:[NSURL fileURLWithPath:file(name)] display:YES error:NULL];
        gKey = a->textWindow; [a displayConsole:nil];
        if (gOpen.count < 3) { check(NO, @"a root of a root is opened"); return 1; }
        TSDocument *b = gOpen[1], *c = gOpen[2];
        NSString *name = [NSString stringWithFormat:@"a root of a root, %d open", open];
        check(a.consoles == 0 && b.consoles == 0 && c.consoles == 1, name);
        check(c.origin == a->textWindow && [c isConsoleReturnCandidate:a->textWindow], [name stringByAppendingString:@": the console returns to the file it was shown from"]);
        check(![a canGotoError] && a.shownConsoleDocument == c, [name stringByAppendingString:@": Goto Error is about the console shown"]);
        // An older error of the root between them is not gone to, also after typesetting is cancelled in the last root.
        b->errorNumber = 1; b->errorLine[0] = 17; b.consoleTitlePath = file(@"b.pdf");
        gCancel = YES; [a checkMasterFile:@"" forTask:RootForTexing]; gCancel = NO;
        check(![a canGotoError] && [a errorDocument] == c, [name stringByAppendingString:@": typesetting cancelled, the log file still shown"]);
        // Goto Error goes to the errors of the console shown, in the file they are in.
        c.consoleTitlePath = file(@"c.pdf"); c->errorNumber = 2; c->errorLine[0] = 27; c->errorLine[1] = 5; c->errorLinePath[1] = @"a.tex";
        for (int one = 0; one < 2; one++) {
            c->useFullSplitWindow = one; a.line = b.line = c.line = 0;
            [a doError:nil]; check([a canGotoError] && c.line == 27 && a.line == 0 && b.line == 0, [name stringByAppendingFormat:@": an error of the root, one window %d", one]);
            [a doError:nil]; check(a.line == 5 && c.line == 27 && b.line == 0, [name stringByAppendingFormat:@": an error of the file, one window %d", one]);
        }
        a->errorNumber = 1; a->errorLine[0] = 37;
        // An absolute path, in a file whose source is folded away; and an error without a file, once the root is closed.
        c->errorNumber = 1; c->errorLinePath[0] = a.fileURL.path; c->useFullSplitWindow = a->useFullSplitWindow = YES; a.line = a.revealed = 0;
        [a doError:nil]; check(a.line == 27 && a.revealed == 1 && gOpen.count == 3, [name stringByAppendingString:@": an absolute path, the source opens"]);
        c->errorLinePath[0] = nil; c->_closingDocument = YES; [gOpen removeObject:c]; c.line = 0;
        [a doError:nil]; TSDocument *again = gOpen.lastObject;
        check(gOpen.count == 3 && again != c && again.line == 27 && c.line == 0, [name stringByAppendingString:@": the root closed since is opened for its error"]);
        if (failures) return 1;
        [gOpen replaceObjectAtIndex:2 withObject:c]; c->_closingDocument = NO; c->useFullSplitWindow = a->useFullSplitWindow = NO;
        // The console of a root is shown for this file; what that root shows later is not.
        gKey = b->textWindow; b.named = nil; a.named = file(@"b.tex"); [a displayConsole:nil]; b.consoleTitlePath = file(@"b.log"); b.named = file(@"c.tex"); [b displayConsole:nil]; c.consoleTitlePath = file(@"c.pdf");
        check([a errorDocument] == b && ![a canGotoError] && [b errorDocument] == c && [b canGotoError], [name stringByAppendingString:@": each file goes by the console shown for it"]);
        // The root line is deleted: the file shows its own console, and Goto Error is about that.
        a.named = nil; gKey = a->textWindow; c.consoleTitlePath = file(@"c.pdf"); [a displayConsole:nil];
        check(a.consoles == 1 && ![a canGotoError] && a.shownConsoleDocument == a && a.rootDocument == b && ([a doError:nil], a.line == 37 && b.line == 0), [name stringByAppendingString:@": the root line deleted"]);
        // The console in front is judged by itself, whatever was shown for its file since.
        a.shownConsoleDocument = c; gKey = a->outputWindow; check(![a canGotoError], [name stringByAppendingString:@": the console in front has the log file"]);
        gKey = a->textWindow; check([a canGotoError], [name stringByAppendingString:@": the console of the root has output"]);
        check(![c isConsoleReturnCandidate:a->textWindow], [name stringByAppendingString:@": no longer returned to"]);
    }
    return failures ? 1 : 0;
} }
'''.replace('TASKS', tasks).replace('METHOD\n', method + '\n')

with tempfile.TemporaryDirectory(prefix='texshop-closed-root-') as tmp:
    tmp = Path(tmp)
    src, exe, tex = tmp / 'test.m', tmp / 'test', tmp / 'main.tex'
    src.write_text(program)
    tex.write_text('x')
    for name in ('a.tex', 'b.tex', 'c.tex'):
        (tmp / name).write_text('x')
    build = subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', '-I', str(root / 'Sources/Windows'), str(src), '-o', str(exe)], capture_output=True, text=True)
    if build.returncode:
        broken('probe build failed\n' + build.stdout + build.stderr)
    r = subprocess.run([str(exe), str(tex)], capture_output=True, text=True, timeout=60)
    if mutation:
        if not require_failed_check(mutation, r):
            raise SystemExit('FAIL: mutation %s was not detected' % mutation)
        print('detected mutation', mutation)
    else:
        if r.returncode:
            raise SystemExit(r.stdout + r.stderr)
        print('PASS: the console and the log of a root that was not open are shown, and the console returns to the chapter; '
              'also through a root of a root; files naming each other; Goto Error is about the console shown')
