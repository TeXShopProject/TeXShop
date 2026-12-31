#!/usr/bin/env python3
"""Show Console and Open Log File in a chapter whose root is not open open the root and show its console
or its log. The console then returns to the chapter. checkRootFile:forTask: runs unchanged, with a stand-in
for the document controller; no window is made.

--mutation=NAME undoes one part, and the test must then fail."""
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check, broken
import subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='latin-1')
start = source.index('- (BOOL) checkRootFile: (NSString *)nameString forTask:(NSInteger)task')
method = source[start:source.index('\n}\n', start) + 3]
header = (root / 'Sources/Document/TSDocument.h').read_text(encoding='latin-1')
tasks = header[header.index('enum RootCommand'):]
tasks = tasks[:tasks.index('};') + 2]

MUTATIONS = {
    'console-not-shown': ('                [obj displayConsoleReturningTo:origin];', '                ;'),
    'log-not-shown': ('            else\n                [obj displayLog:nil];', '            else\n                ;'),
    'returns-to-root': ('[obj displayConsoleReturningTo:origin]', '[obj displayConsoleReturningTo:[NSApp keyWindow]]'),
    'root-not-known': ('            self.rootDocument = obj;\n            if([SUD', '            if([SUD'),
}
mutation = sys.argv[1].replace('--mutation=', '') if len(sys.argv) > 1 else ''
if mutation:
    if mutation not in MUTATIONS:
        raise SystemExit('unknown mutation ' + mutation)
    method = replace_counted(method, *MUTATIONS[mutation], mutation)
for old, new in (('[NSApp orderedDocuments]', 'gOpen'), ('[NSApp keyWindow]', 'gKey'), ('[NSApp delegate]', '(id)nil'),
                 ('[NSDocumentController sharedDocumentController]', '(id)[Controller new]'), ('NSWindow', 'NSObject')):
    method = method.replace(old, new)

program = r'''
#import <Cocoa/Cocoa.h>
TASKS
@interface Settings : NSObject @end
static BOOL gMiniaturize;
@implementation Settings - (BOOL)boolForKey:(NSString *)key { return [key isEqual:@"MiniaturizeRootFile"] && gMiniaturize; } @end
static Settings *SUD;
static NSString *AutomaticUTF8MACtoUTF8ConversionKey = @"NFC", *MiniaturizeRootFileKey = @"MiniaturizeRootFile";
@interface NSString (Probe) - (NSString *)normalizedStringWithModifiedNFC; @end
@implementation NSString (Probe) - (NSString *)normalizedStringWithModifiedNFC { return self; } @end
@interface TSTextEditorWindow : NSObject
@property BOOL wasClosed; @property NSUInteger miniaturized;
@end
@implementation TSTextEditorWindow - (void)miniaturize:(id)sender { self.miniaturized++; } @end
@interface TSAppDelegate : NSObject - (void)nextTeXWindow:(id)sender; @end
@interface Controller : NSObject @end
static NSMutableArray *gOpen; static NSObject *gKey;
@interface TSDocument : NSObject { @public TSTextEditorWindow *textWindow; BOOL taskDone, aggressiveTrash, useFullSplitWindow; NSInteger pdfSyncLine; NSUInteger pdfCharacterIndex; id textView; }
@property (strong) NSURL *fileURL; @property (strong) TSDocument *rootDocument; @property BOOL abortsRootBeforeTrash;
@property NSUInteger consoles, logs, missing; @property (strong) NSObject *origin;
- (TSTextEditorWindow *)textWindow; - (id)fullSplitWindow; - (BOOL)useFullSplitWindow; - (BOOL)isIllustratorPreview;
- (void)displayConsole:(id)s; - (void)displayConsoleReturningTo:(NSObject *)o; - (void)displayLog:(id)s; - (void)reDisplayLog; - (void)printDocument:(id)s;
- (void)doPreviewSyncWithFilename:(NSString *)f andLine:(NSInteger)l andCharacterIndex:(NSUInteger)c andTextView:(id)v;
- (void)setCallingWindow:(id)w; - (void)readPendingAnnotatedPDF; - (void)bringPdfWindowFront; - (void)takeTypesetRequestOptionsFrom:(id)d;
- (void)takeTypesetReturnFrom:(id)d; - (void)continueTypesetRequestOf:(id)d; - (void)setTypesetReturnHandedOver:(BOOL)b;
- (void)abortTypesettingOutputOnly:(BOOL)o announcingIdle:(BOOL)a; - (void)trashAUXWithAggressiveness:(BOOL)a;
- (void)endScriptTypesetRunRefusedForAnnotations:(BOOL)b; - (void)reportMissingRootFile:(NSString *)n forTask:(NSInteger)t;
- (BOOL)checkRootFile:(NSString *)nameString forTask:(NSInteger)task;
@end
@implementation TSDocument
- (instancetype)init { if ((self = [super init])) textWindow = [TSTextEditorWindow new]; return self; }
- (NSString *)windowNibName { return @"TSDocument"; }
- (TSTextEditorWindow *)textWindow { return textWindow; } - (id)fullSplitWindow { return nil; } - (BOOL)useFullSplitWindow { return NO; }
- (BOOL)isIllustratorPreview { return NO; }
- (void)displayConsole:(id)s { [self displayConsoleReturningTo:gKey]; }
- (void)displayConsoleReturningTo:(NSObject *)o { self.consoles++; self.origin = o; }
- (void)displayLog:(id)s { self.logs++; }
- (void)reportMissingRootFile:(NSString *)n forTask:(NSInteger)t { self.missing++; }
METHOD
@end
@implementation Controller
// The root comes to the front as it opens.
- (id)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)display error:(NSError **)error {
    TSDocument *d = [TSDocument new]; d.fileURL = url; [gOpen addObject:d]; gKey = d->textWindow; return d; }
@end
static int failures;
static void check(BOOL ok, NSString *what) { if (!ok) { printf("FAIL: %s\n", what.UTF8String); failures++; } }
static void pump(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
int main(int argc, char **argv) { @autoreleasepool {
    SUD = [Settings new];
    NSString *path = @(argv[1]);
    for (NSNumber *task in @[@(RootForConsole), @(RootForLogFile)]) for (int small = 0; small < 2; small++) {
        BOOL console = task.integerValue == RootForConsole; gMiniaturize = small;
        NSString *name = [NSString stringWithFormat:@"%@, minimized %d", console ? @"console" : @"log", small];
        TSDocument *chapter = [TSDocument new]; chapter.fileURL = [NSURL fileURLWithPath:@"/chapter.tex"];
        gOpen = [NSMutableArray arrayWithObject:chapter]; gKey = chapter->textWindow;
        check([chapter checkRootFile:path forTask:task.integerValue], [name stringByAppendingString:@": handled by the root"]); pump();
        TSDocument *opened = gOpen.lastObject;
        check(opened != chapter && opened.consoles == console && opened.logs == !console, [name stringByAppendingString:@": the root just opened shows it once"]);
        check(!console || opened.origin == chapter->textWindow, [name stringByAppendingString:@": it returns to the chapter"]);
        check(opened->textWindow.miniaturized == small, [name stringByAppendingString:@": the setting for the root is followed"]);
        check(chapter.rootDocument == opened, [name stringByAppendingString:@": the chapter knows its root"]);
        gKey = chapter->textWindow;
        [chapter checkRootFile:path forTask:task.integerValue]; pump();
        check(gOpen.count == 2 && opened.consoles + opened.logs == 2, [name stringByAppendingString:@": the root is open now, and shows it again"]);
        check([chapter checkRootFile:@"/none/no.tex" forTask:task.integerValue] && chapter.missing == 1, [name stringByAppendingString:@": a missing root is reported"]);
    }
    return failures ? 1 : 0;
} }
'''.replace('TASKS', tasks).replace('METHOD\n', method + '\n')

with tempfile.TemporaryDirectory(prefix='texshop-closed-root-') as tmp:
    tmp = Path(tmp)
    src, exe, tex = tmp / 'test.m', tmp / 'test', tmp / 'main.tex'
    src.write_text(program)
    tex.write_text('x')
    build = subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', str(src), '-o', str(exe)], capture_output=True, text=True)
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
        print('PASS: the console and the log of a root that was not open are shown, and the console returns to the chapter')
