#!/usr/bin/env python3
"""Which engine a typesetting request runs: the % !TEX TS-program line, a name, or the toolbar.

One rule for every way of typesetting. The file typeset is the root file when one is named, else the
document. plain TeX, LaTeX, MetaPost, BibTeX and MakeIndex chosen by name (the Typeset menu, a toolbar
button, a script command, and Typeset while the toolbar has BibTeX or MakeIndex) run that engine,
whatever a line or an old-style first line says. Anything else follows the line of the file typeset,
else the toolbar choice of the document where typesetting began (the Alternate engine for Typeset ›
Alternate), and an old-style first line only when neither found an engine. Each request keeps its own
choice: a request of another document, a root file that is open or not, and a change of the toolbar
while the document is saved change nothing; a root file typesets with the request of the file that
asked, Alternate and the interaction of a script included, and keeps its own toolbar choice.

The production methods of TSDocument-Jobs.m that make a request and pick its engine are compiled
verbatim in a probe document: the Typeset menu items, the toolbar buttons, Typeset and Typeset ›
Alternate, the script commands, the request itself, -saveFinished:didSave:contextInfo: (whose root
check hands the request to the root probe as -checkRootFile:forTask: does), the answer to the
confirmation of -shell-escape, the continuation in a root file and the scan of the line. Saves end at
once, or when the test says so. Nothing is shown on screen. --mutations removes each part and the test
must then fail."""
from pathlib import Path
import subprocess, sys, tempfile
from production_fragments import method, verify_embedded
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
jobs = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='utf-8')
SIGNATURES = [
    '- (void) doJob:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous',
    '- (void) doJobForScript:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous',
    '- (void) doTemporaryJob:(NSInteger)type named:(BOOL)named withError:(BOOL)error runContinuously:(BOOL)continuous',
    '- (void) saveFinished: (NSDocument *)doc didSave:(BOOL)didSave contextInfo:(void *)contextInfo',
    '-(void)sheetDidEnd:(NSWindow *)sheet returnCode:(NSInteger)returnCode contextInfo:(void *)contextInfo',
    '- (void) doTex: sender', '- (void) doTex1: sender', '- (void) doLatex: sender', '- (void) doLatex1: sender',
    '- (void) doMetapost: sender', '- (void) doMetapost1: sender', '- (void) doBibtex: sender',
    '- (void) doTexTemp: sender', '- (void) doLatexTemp: sender', '- (void) doBibtexTemp: sender',
    '- (void) doTypeset: sender;', '- (void)doAlternateTypeset: sender',
    '- (void) doTypesetForScriptContinuously:(BOOL)method',
    '- (void) continueTypesetRequestOf:(TSDocument *)document',
    '+ (NSString *) knownProgramLineNameInSource:(NSString *)source engineTitles:(NSArray<NSString *> *)engineTitles',
    '- (NSInteger) engineNumberForProgramName:(NSString *)name',
    '- (NSString *) titleOfUserEngine:(NSInteger)engine',
]
methods = {sig: method(jobs, sig) for sig in SIGNATURES}
builtin = jobs[jobs.index('static NSArray<NSString *> *TSProgramLineBuiltInNames(void)'):]
builtin = builtin[:builtin.index('\n}\n') + 3]
fragments = [('complete method:' + sig, jobs, text) for sig, text in methods.items()] + [('statement span:built-in names', jobs, builtin)]

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <objc/message.h>
#import "TestAppKitIsolation.h"
#import "TSTeXOptions.h"
static const NSInteger TSEngineNotListed = NSIntegerMax;
#define REQUIRE(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, #__VA_ARGS__); exit(1); } } while (0)
enum { TexEngine = 1, LatexEngine = 2, BibtexEngine = 3, IndexEngine = 4, MetapostEngine = 5, UserEngine = 6 };
enum { kTypesetViaPDFTeX = 100, kTypesetViaGhostScript = 101, kTypesetViaPersonalScript = 102 };
enum { RootForTexing = 5 };
#define SUD TSIsolatedAppKitDefaults
static NSString *WarnForShellEscapeKey = @"WarnForShellEscape", *LatexCommandKey = @"LatexCommand", *TexCommandKey = @"TexCommand",
    *AlternateEngineKey = @"AlternateEngine", *UseOldHeadingCommandsKey = @"UseOldHeadingCommands", *BringFrontOnTypesetKey = @"BringFrontOnTypeset";
static NSMutableArray *sheets;
static void RecordSheet(id delegate, SEL selector, void *info)
{
    [sheets addObject:^(NSInteger answer) { ((void (*)(id, SEL, id, NSInteger, void *))objc_msgSend)(delegate, selector, nil, answer, info); }];
}
#define NSBeginCriticalAlertSheet(title, defaultButton, alternateButton, otherButton, window, delegate, selector, didDismiss, info, ...) RecordSheet(delegate, selector, info)
static NSMutableArray<NSString *> *runs;
#define NSISOLatin9StringEncoding NSISOLatin1StringEncoding
@class TSScriptTypesetRequest;
@interface TSTeXRootReplaceGuard : NSObject
@end
@implementation TSTeXRootReplaceGuard
+ (BOOL)isApplyingInProjectOfURL:(NSURL *)url { return NO; }
@end
@interface TSWindowManager : NSObject
@end
@implementation TSWindowManager
+ (instancetype)sharedInstance { return [self new]; }
- (void)checkProgramMenuItem:(NSInteger)engine checked:(BOOL)checked {}
@end
@interface Text : NSObject
@property (copy) NSString *string;
@end
@implementation Text
@end
@interface TSDocument : NSObject {
@public
    BOOL fileIsTex, useTempEngine, typesetContinuously, makeError, doAutoSave, _externalEditor, doAbort, taskDone, fromAlternate;
    BOOL _typesetNamedNext, _typesetRequestNamed;
    NSInteger _typesetRequestEngine;
    NSString *_typesetRequestEngineTitle;
    NSString *_typesetContinuedEngineTitle;
    NSInteger tempEngine, whichEngine, whichScript, errorNumber, whichError, theScript;
    NSUInteger typesetRequest, savedTypesetRequest, abortedTypesetRequest, askingTypesetRequest;
    BOOL typesetRequestFromAlternate, warningGiven, omitShellEscape, withLatex, parameterExists;
    NSString *parameterString;
    NSPopUpButton *programButton, *sprogramButton, *programButtonEE;
    id textWindow, WindowAfterTypeset;
    BOOL _typesetMayAskNext, _typesetMayAsk, _trashAUXForNextRequest, _trashAUXNextPDF, _trashAUXPDF;
    NSUInteger _trashAUXRequest;
}
@property (strong) id keptConsoleContents;
@property (copy) NSString *name;
@property (strong) TSDocument *root;
@property (strong) Text *textView;
@property id texTask;
@property (weak) TSDocument *typesetRequester, *typesetRequesterNext;
@property BOOL replacing;
@property NSMutableArray *pendingSaves;
@property BOOL edited, untitled, automaticCorrection, directRootCommand;
@property NSInteger numberingCorrection;
- (void)continueTypesetRequestOf:(TSDocument *)document;
+ (NSString *)knownProgramLineNameInSource:(NSString *)source engineTitles:(NSArray<NSString *> *)engineTitles;
- (NSInteger)engineNumberForProgramName:(NSString *)name;
- (NSString *)titleOfUserEngine:(NSInteger)engine;
- (void)doTemporaryJob:(NSInteger)type named:(BOOL)named withError:(BOOL)error runContinuously:(BOOL)continuous;
@end
BUILTIN
@implementation TSDocument
- (BOOL)isBeingReplacedIn { return self.replacing; }
- (NSURL *)fileURL { return self.untitled ? nil : [NSURL fileURLWithPath:[@"/tmp/" stringByAppendingString:self.name]]; }
- (BOOL)isDocumentEdited { return self.edited; }
- (BOOL)experimentHasKeyWindow { return NO; }
- (void)typesetScrap:(id)sender {}
- (void)killRunningTasks {}
- (void)fixMacroMenu {}
- (void)recordTypesetReturn {}
- (void)checkFileLinksA {}
- (void)RescanMagicComments:(id)sender {}
- (NSWindow *)windowForSheet { return nil; }
- (id)takeNextScriptTypesetRequest { return nil; }
- (void)beginScriptTypesetRun:(id)request {}
- (void)endScriptTypesetRequest:(id)request {}
- (void)endScriptTypesetRunRefusedForAnnotations:(BOOL)refused {}
- (void)endTypesetAnnotationLock {}
// A root file named by this one typesets instead, as -checkRootFile:forTask: has it do.
- (BOOL)checkMasterFile:(NSString *)source forTask:(NSInteger)task
{
    if (self.root == nil)
        return NO;
    [self.root continueTypesetRequestOf:self];
    return YES;
}
- (BOOL)checkRootFile_forTask:(NSInteger)task { return NO; }
// A save that ends when the test says so, while the document is edited.
- (void)autosaveDocumentWithDelegate:(id)delegate didAutosaveSelector:(SEL)selector contextInfo:(void *)info
{
    [self saveDocumentWithDelegate:delegate didSaveSelector:selector contextInfo:info];
}
- (void)autosaveFinished:(id)doc didSave:(BOOL)didSave contextInfo:(void *)info {}
- (void)saveDocumentWithDelegate:(id)delegate didSaveSelector:(SEL)selector contextInfo:(void *)info
{
    if (!self.pendingSaves) self.pendingSaves = [NSMutableArray array];
    __weak TSDocument *weak = self;
    [self.pendingSaves addObject:^(BOOL didSave) { ((void (*)(id, SEL, id, BOOL, void *))objc_msgSend)(delegate, selector, weak, didSave, info); }];
}
// What starts: the file, the engine, plain TeX or LaTeX, the method, the interaction, a TS-parameter.
- (void)completeSaveFinished
{
    NSInteger engine = useTempEngine ? tempEngine : whichEngine;
    [runs addObject:[NSString stringWithFormat:@"%@ %ld%@ %ld%@%@", self.name, (long)engine,
                     (engine == TexEngine || engine == LatexEngine) ? (withLatex ? @" latex" : @" tex") : @"", (long)theScript,
                     typesetContinuously ? @" continuous" : @"", parameterExists ? @" parameter" : @""]];
    useTempEngine = NO;
}
METHODS
@end

static NSArray *Titles(void) { return @[@"plain TeX", @"LaTeX", @"BibTeX", @"MakeIndex", @"MetaPost", @"LuaLaTeX", @"XeLaTeX"]; }
enum { LuaLaTeX = 6, XeLaTeX = 7 };
static TSDocument *Doc(NSString *name, NSString *source, NSInteger engine)
{
    TSDocument *d = [TSDocument new];
    d.name = name; d.textView = [Text new]; d.textView.string = source;
    d->fileIsTex = YES; d->whichEngine = engine; d->whichScript = kTypesetViaPDFTeX; d->warningGiven = YES;
    d->programButton = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [d->programButton addItemsWithTitles:Titles()];
    [d->programButton selectItemAtIndex:engine - 1];
    return d;
}
static NSString *Run(void (^action)(void))
{
    [runs removeAllObjects];
    action();
    return runs.count == 1 ? runs[0] : [runs componentsJoinedByString:@" | "];
}
static void Finish(TSDocument *d, BOOL didSave)
{
    REQUIRE(d.pendingSaves.count > 0);
    void (^save)(BOOL) = d.pendingSaves[0];
    [d.pendingSaves removeObjectAtIndex:0];
    save(didSave);
}
#define EXPECT(result, expected) do { NSString *r_ = (result); if (![r_ isEqualToString:(expected)]) { fprintf(stderr, "FAIL %d: got \"%s\", expected \"%s\"\n", __LINE__, r_.UTF8String, (expected).UTF8String); exit(1); } } while (0)

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    runs = [NSMutableArray array]; sheets = [NSMutableArray array];
    NSString *lua = @"% !TEX TS-program = lualatex\n\\documentclass{article}\n";
    __block TSDocument *d, *child, *main;

    // A document of its own. Typeset follows the line; a name runs that engine.
    d = Doc(@"single.tex", lua, LatexEngine);
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 6 100");
    EXPECT(Run(^{ [d doLatex:nil]; }), @"single.tex 2 latex 100");
    EXPECT(Run(^{ [d doTex:nil]; }), @"single.tex 1 tex 100");
    EXPECT(Run(^{ [d doMetapost:nil]; }), @"single.tex 5 100");
    EXPECT(Run(^{ [d doBibtex:nil]; }), @"single.tex 3 100");
    // The menu items choose their engine in the toolbar too; Typeset then follows the line again.
    REQUIRE(d->whichEngine == MetapostEngine);
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 6 100");
    // The toolbar buttons and the script commands run their engine and leave the toolbar's choice.
    d = Doc(@"single.tex", lua, LatexEngine);
    EXPECT(Run(^{ [d doLatexTemp:nil]; }), @"single.tex 2 latex 100");
    EXPECT(Run(^{ [d doTexTemp:nil]; }), @"single.tex 1 tex 100");
    EXPECT(Run(^{ [d doBibtexTemp:nil]; }), @"single.tex 3 100");
    REQUIRE(d->whichEngine == LatexEngine && [d->programButton indexOfSelectedItem] == LatexEngine - 1);
    EXPECT(Run(^{ [d doJobForScript:LatexEngine withError:YES runContinuously:YES]; }), @"single.tex 2 latex 100 continuous");
    EXPECT(Run(^{ [d doJobForScript:MetapostEngine withError:YES runContinuously:NO]; }), @"single.tex 5 100");
    // The script command typeset follows the line.
    EXPECT(Run(^{ [d doTypesetForScriptContinuously:YES]; }), @"single.tex 6 100 continuous");
    // Typeset while the toolbar has BibTeX runs BibTeX.
    d = Doc(@"single.tex", lua, BibtexEngine);
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 3 100");
    // Without a line, the toolbar; a line with an unknown name is skipped for the next one.
    d = Doc(@"single.tex", @"\\documentclass{article}\n", XeLaTeX);
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 7 100");
    d = Doc(@"single.tex", @"% !TEX program = nothing\n%!TEX TS-program = LuaLaTeX\n", LatexEngine);
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 6 100");
    // A TS-parameter line counts for its own request only.
    d = Doc(@"single.tex", @"% !TEX TS-parameter = --x\n% !TEX program = lualatex\n", LatexEngine);
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 6 100 parameter");
    EXPECT(Run(^{ [d doLatex:nil]; }), @"single.tex 2 latex 100");

    // Typeset › Alternate: without a line, the Alternate engine of Settings.
    [SUD setObject:@"XeLaTeX" forKey:AlternateEngineKey];
    d = Doc(@"single.tex", @"\\documentclass{article}\n", LatexEngine);
    EXPECT(Run(^{ [d doAlternateTypeset:nil]; }), @"single.tex 7 100");
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 2 latex 100");
    d = Doc(@"single.tex", lua, LatexEngine);
    EXPECT(Run(^{ [d doAlternateTypeset:nil]; }), @"single.tex 6 100");

    // Old-style first lines: only when nothing was chosen by name and no line or Alternate gave an engine.
    [SUD setBool:YES forKey:UseOldHeadingCommandsKey];
    d = Doc(@"single.tex", @"%&pdftex\n", LatexEngine);
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 2 tex 100");
    EXPECT(Run(^{ [d doLatexTemp:nil]; }), @"single.tex 2 latex 100");
    EXPECT(Run(^{ [d doJobForScript:LatexEngine withError:YES runContinuously:YES]; }), @"single.tex 2 latex 100 continuous");
    EXPECT(Run(^{ [d doLatex:nil]; }), @"single.tex 2 latex 100");
    d = Doc(@"single.tex", @"%&program=metapost\n", LatexEngine);
    EXPECT(Run(^{ [d doTypeset:nil]; }), @"single.tex 5 100");
    [SUD setBool:NO forKey:UseOldHeadingCommandsKey];

    // A file with a root file: the root is typeset. Its line, unless the engine was chosen by name.
    main = Doc(@"main.tex", @"% !TEX TS-program = pdftex\n", LatexEngine);
    child = Doc(@"child.tex", lua, LuaLaTeX);
    child.root = main;
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"main.tex 1 tex 100");
    EXPECT(Run(^{ [child doLatex:nil]; }), @"main.tex 2 latex 100");
    EXPECT(Run(^{ [child doTex:nil]; }), @"main.tex 1 tex 100");
    // A child whose toolbar has an engine of its own: the name still reaches the root.
    child = Doc(@"child.tex", lua, LuaLaTeX); child.root = main;
    EXPECT(Run(^{ [child doBibtex:nil]; }), @"main.tex 3 100");
    EXPECT(Run(^{ [child doBibtexTemp:nil]; }), @"main.tex 3 100");
    EXPECT(Run(^{ [child doLatexTemp:nil]; }), @"main.tex 2 latex 100");
    EXPECT(Run(^{ [child doJobForScript:LatexEngine withError:YES runContinuously:YES]; }), @"main.tex 2 latex 100 continuous");
    EXPECT(Run(^{ [child doJobForScript:MetapostEngine withError:YES runContinuously:NO]; }), @"main.tex 5 100");
    // The root keeps its own toolbar choice.
    REQUIRE(main->whichEngine == LatexEngine && [main->programButton indexOfSelectedItem] == LatexEngine - 1);
    // A root without a line: the toolbar choice of the child, with the method of the root.
    main = Doc(@"main.tex", @"\\documentclass{book}\n", LatexEngine); main->whichScript = kTypesetViaGhostScript;
    child = Doc(@"child.tex", lua, LuaLaTeX); child.root = main;
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"main.tex 6 101");
    child->whichEngine = LatexEngine;
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"main.tex 2 latex 101");
    REQUIRE(main->whichEngine == LatexEngine);
    // The script command typeset keeps its interaction in the root.
    EXPECT(Run(^{ [child doTypesetForScriptContinuously:YES]; }), @"main.tex 2 latex 101 continuous");
    // Typeset › Alternate from the child: the Alternate engine in the root without a line.
    EXPECT(Run(^{ [child doAlternateTypeset:nil]; }), @"main.tex 7 101");
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"main.tex 2 latex 101");
    // A root whose line says metapost.
    main = Doc(@"main.tex", @"% !TEX program = metapost\n", LatexEngine);
    child = Doc(@"child.tex", @"", LatexEngine); child.root = main;
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"main.tex 5 100");
    // A root of a root: the request goes on unchanged.
    TSDocument *top = Doc(@"top.tex", @"% !TEX program = pdftex\n", LatexEngine);
    main = Doc(@"main.tex", @"", LatexEngine); main.root = top;
    child = Doc(@"child.tex", lua, LuaLaTeX); child.root = main;
    EXPECT(Run(^{ [child doLatex:nil]; }), @"top.tex 2 latex 100");
    // Each root keeps the document the request was made in, also when the save of the root between ends at once
    // and hands the request on before the root between returns (Abort & Trash Aux Files of the console).
    REQUIRE(main.typesetRequester == child && top.typesetRequester == child && child.typesetRequester == nil);
    // A request made in the root itself forgets it; a request the root refuses (a Replace All in it) leaves it.
    EXPECT(Run(^{ [top doTypeset:nil]; }), @"top.tex 1 tex 100");
    REQUIRE(top.typesetRequester == nil);
    top.replacing = YES;
    [top continueTypesetRequestOf:main];
    REQUIRE(top.typesetRequester == nil && top.typesetRequesterNext == nil);
    top.replacing = NO;
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"top.tex 1 tex 100");

    // Each document keeps its own request: LaTeX asked for in one while the other typesets.
    TSDocument *a = Doc(@"a.tex", lua, LatexEngine), *b = Doc(@"b.tex", lua, LatexEngine);
    a.edited = YES;
    [runs removeAllObjects];
    [a doLatex:nil];
    [b doTypeset:nil];
    Finish(a, YES);
    EXPECT([runs componentsJoinedByString:@" | "], @"b.tex 6 100 | a.tex 2 latex 100");
    // The toolbar changed while the document is saved: the request keeps the engine it was asked with.
    a = Doc(@"a.tex", @"", LatexEngine); a.edited = YES;
    [runs removeAllObjects];
    [a doTypeset:nil];
    a->whichEngine = MetapostEngine;
    Finish(a, YES);
    EXPECT([runs componentsJoinedByString:@" | "], @"a.tex 2 latex 100");

    // The confirmation of -shell-escape: the answer runs the engine of the request, the line's included.
    [SUD setBool:YES forKey:WarnForShellEscapeKey];
    [SUD setObject:@"pdftex --shell-escape" forKey:TexCommandKey];
    d = Doc(@"single.tex", @"% !TEX program = pdftex\n", LatexEngine); d->warningGiven = NO;
    [runs removeAllObjects];
    [d doTypeset:nil];
    REQUIRE(runs.count == 0 && sheets.count == 1);
    void (^answer)(NSInteger) = sheets[0];
    [sheets removeObjectAtIndex:0];
    answer(NSAlertDefaultReturn);
    EXPECT([runs componentsJoinedByString:@" | "], @"single.tex 1 tex 100");
    [SUD setBool:NO forKey:WarnForShellEscapeKey];

    // An engine of the Engines folder goes to the root by its title: the root's window, opened after an engine
    // was added to the folder, lists it at another place.
    main = Doc(@"main.tex", @"", LatexEngine);
    [main->programButton removeAllItems];
    [main->programButton addItemsWithTitles:@[@"plain TeX", @"LaTeX", @"BibTeX", @"MakeIndex", @"MetaPost", @"AAA", @"LuaLaTeX", @"XeLaTeX"]];
    child = Doc(@"child.tex", @"", LuaLaTeX); child.root = main;
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"main.tex 7 100");
    EXPECT(Run(^{ [child doJobForScript:XeLaTeX withError:NO runContinuously:NO]; }), @"main.tex 8 100");
    // A root that does not list it: its own line still counts; without a line, the engine is looked at
    // where typesetting starts (completeSaveFinished reports it there).
    NSArray *older = @[@"plain TeX", @"LaTeX", @"BibTeX", @"MakeIndex", @"MetaPost", @"XeLaTeX"];
    main = Doc(@"main.tex", @"% !TEX program = pdftex\n", LatexEngine);
    [main->programButton removeAllItems]; [main->programButton addItemsWithTitles:older];
    child = Doc(@"child.tex", @"", LuaLaTeX); child.root = main;
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"main.tex 1 tex 100");
    main.textView.string = @"";
    EXPECT(Run(^{ [child doTypeset:nil]; }), ([NSString stringWithFormat:@"main.tex %ld 100", (long)NSIntegerMax]));
    // A root in the middle that does not list it passes it on by its title.
    top = Doc(@"top.tex", @"", LatexEngine);
    [top->programButton removeAllItems];
    [top->programButton addItemsWithTitles:@[@"plain TeX", @"LaTeX", @"BibTeX", @"MakeIndex", @"MetaPost", @"AAA", @"LuaLaTeX"]];
    main.root = top;
    EXPECT(Run(^{ [child doTypeset:nil]; }), @"top.tex 7 100");

    // A new document that was never saved nor edited: the plain TeX button asks to save it first.
    d = Doc(@"untitled.tex", @"", LatexEngine); d.untitled = YES;
    EXPECT(Run(^{ [d doTexTemp:nil]; }), @"");
    REQUIRE(d.pendingSaves.count == 1);

    printf("PASS: each request runs the engine of the line, its name or the toolbar, also in a root file and while another document typesets\n");
} return 0; }
'''


def build(parts):
    return PROGRAM.replace('BUILTIN', parts['builtin']).replace('METHODS', '\n'.join(parts[sig] for sig in SIGNATURES))


def run(parts, label):
    program = build(parts)
    with tempfile.TemporaryDirectory(prefix='texshop-program-line-requests-') as folder:
        folder = Path(folder)
        (folder / 'test.m').write_text(program, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'), *include_args(root),
                        str(folder / 'test.m'), '-o', str(folder / 'test')], check=True)
        if label == 'production':
            verify_embedded(program, fragments)
        return subprocess.run([str(folder / 'test')], capture_output=True, text=True, timeout=60)


parts = dict(methods, builtin=builtin)
result = run(parts, 'production')
print(result.stdout, end='')
if result.returncode:
    print(result.stderr, end='')
    raise SystemExit('FAIL: a typesetting request does not run the engine of the rule')
SAVE = '- (void) saveFinished: (NSDocument *)doc didSave:(BOOL)didSave contextInfo:(void *)contextInfo'
CONTINUE = '- (void) continueTypesetRequestOf:(TSDocument *)document'
SCAN = '+ (NSString *) knownProgramLineNameInSource:(NSString *)source engineTitles:(NSArray<NSString *> *)engineTitles'
if '--mutations' in sys.argv:
    mutations = {
        'a name does not count': (SAVE, 'if (! named) {', 'if (YES) {'),
        'BibTeX in the toolbar reads the line': ('- (void) doJob:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous',
                                                 'BOOL named = _typesetNamedNext || type == BibtexEngine || type == IndexEngine;',
                                                 'BOOL named = _typesetNamedNext;'),
        'menu items are not named': ('- (void) doLatex: sender', '\t_typesetNamedNext = YES;\n', ''),
        'buttons and script commands are not named': ('- (void) doJobForScript:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous',
                                                      'named:YES withError', 'named:NO withError'),
        'the plain TeX button changes the toolbar': ('- (void) doTexTemp: sender', 'doJobForScript:TexEngine', 'doJob:TexEngine'),
        'the requester taken after a save that ends at once': (CONTINUE, '\tself.typesetRequesterNext = document.typesetRequester ?: document;\n\t[self doTemporaryJob:engine named:document->_typesetRequestNamed withError:document->makeError\n\t\t runContinuously:document->typesetContinuously];\n\tself.typesetRequesterNext = nil;',
                                                                '\t[self doTemporaryJob:engine named:document->_typesetRequestNamed withError:document->makeError\n\t\t runContinuously:document->typesetContinuously];\n\tself.typesetRequester = document.typesetRequester ?: document;'),
        'the requester of a refused request taken': (CONTINUE, '\tself.typesetRequesterNext = nil;\n}', '\tif (self.typesetRequesterNext) self.typesetRequester = self.typesetRequesterNext;\n\tself.typesetRequesterNext = nil;\n}'),
        'the root decides the name again': (CONTINUE, 'named:document->_typesetRequestNamed', 'named:NO'),
        'the root takes no Alternate': (CONTINUE, 'fromAlternate = document->typesetRequestFromAlternate;', 'fromAlternate = NO;'),
        'the root loses the interaction': (CONTINUE, 'runContinuously:document->typesetContinuously', 'runContinuously:NO'),
        'an unlisted engine stops before the line': (CONTINUE, '\t\t\tengine = TSEngineNotListed;\n', '\t\t\treturn;\n'),
        'a root in the middle loses the title': (CONTINUE, '\t_typesetContinuedEngineTitle = title;\n', ''),
        'the root finds an engine by its number': (CONTINUE, 'engine = [self engineNumberForProgramName:(title ?: @"")];', 'engine = document->_typesetRequestEngine;'),
        'an untitled document is not saved first': ('- (void) doTemporaryJob:(NSInteger)type named:(BOOL)named withError:(BOOL)error runContinuously:(BOOL)continuous',
                                                    '([self fileURL] && (! [self isDocumentEdited]))', '(! [self isDocumentEdited])'),
        'the root takes its own toolbar': (CONTINUE, 'NSInteger engine = document->_typesetRequestEngine;', 'NSInteger engine = whichEngine;'),
        'the toolbar is read after the save': (SAVE, '\ttempEngine = _typesetRequestEngine;\n', '\ttempEngine = whichEngine;\n'),
        'a TS-parameter of an earlier request counts': (SAVE, '\tparameterExists = NO;\n', ''),
        'the answer to -shell-escape loses the engine': (SAVE, '\t\t\t// The engine of this request stays for the answer (completeSaveFinished).\n', '\t\t\tuseTempEngine = NO;\n'),
        'a metapost line of a root is lost': (SAVE, '\t\t\t\t\t[self fixMacroMenu];\n\t\t\t\t\tuseTempEngine = YES;\n\t\t\t\t\ttempEngine = MetapostEngine;\n\t\t\t\t} else {\n',
                                              '\t\t\t\t\t[self fixMacroMenu];\n\t\t\t\t} else {\n'),
        'an unknown name stops the scan': (SCAN, '\t\t\t\treturn name;\n\t}\n\treturn nil;', '\t\t\t\treturn name;\n\t\treturn nil;\n\t}\n\treturn nil;'),
        'the request of another document counts': ('- (void) doJob:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous',
                                                    '\t_typesetRequestNamed = named;\n', '\t_typesetRequestNamed = named; for (TSDocument *o in @[]) (void)o;\n\tstatic BOOL lastNamed; if (! named) named = lastNamed; lastNamed = named; _typesetRequestNamed = named;\n'),
    }
    for name, (where, before, after) in mutations.items():
        changed = dict(parts)
        assert changed[where].count(before) == 1, name
        changed[where] = changed[where].replace(before, after)
        r = run(changed, name)
        assert r.returncode and 'FAIL' in r.stderr, (name, r.stdout, r.stderr)
        print('DETECTED', name, r.stderr.strip().splitlines()[-1])
print('PASS: a typesetting request runs the engine of the line, its name or the toolbar choice')
