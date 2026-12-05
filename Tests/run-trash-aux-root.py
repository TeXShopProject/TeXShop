#!/usr/bin/env python3
"""Trash Aux Files from a chapter file trashes the root's files, Option or not. Trash Aux & Typeset
(Option-Command-T, or Option-clicking Typeset) trashes the files of the document alone although
Option is held; only AggressiveTrashAUX makes it sweep the folder tree."""
from pathlib import Path
import re, subprocess, sys, tempfile
from mutation_outcome import broken, not_made, probe_check_failed, replace_counted, require_failed_check

root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin-1')
jobs = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='latin-1')
rootfile = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='latin-1')
guardsrc = (root / 'Sources/Document/TSDocument-AnnotationGuard.m').read_text(encoding='utf-8')

def method(text, signature):
    start = text.index(signature)
    end = text.index('\n}\n', start) + 3
    return text[start:end]

methods = (method(source, '- (void)trashAUXFiles: sender') + method(source, '- (BOOL)trashAUXFilesAggressively:(BOOL)aggressive')
           + method(source, '- (BOOL)trashAUXWithAggressiveness:(BOOL)aggressive'))
mutation = sys.argv[1] if len(sys.argv) > 1 else ''
if mutation == 'setting-only-root':
    methods = replace_counted(methods, '\ttheSource = [[self textView] string];\n\tif ([self checkMasterFile',
                              '\ttheSource = [[self textView] string];\n\tif (! [SUD boolForKey:AggressiveTrashAUXKey]) return [self trashAUX];\n\tif ([self checkMasterFile', mutation)
elif mutation == 'stale-flag':
    # The root document trashes with the flag of its last own Trash Aux, not the one handed over to it.
    methods = replace_counted(methods, '\taggressiveTrash = aggressive;\n\treturn [self trashAUX];', '\treturn [self trashAUX];', mutation)
elif mutation == 'plain-forward':
    # The first of the three branches that hand the task to the root (the one indented five tabs) forwards a plain Trash Aux.
    rootfile = replace_counted(rootfile, '\t\t\t\t\t[obj trashAUXWithAggressiveness:aggressiveTrash];', '\t\t\t\t\t[obj trashAUX];', mutation)
elif mutation == 'typeset-reads-option':
    # Trash Aux & Typeset goes back to the menu command, which reads the Option key.
    guardsrc = replace_counted(guardsrc, '[self trashAUXFilesAggressively:NO];', '[self trashAUXFiles:self];', mutation)
elif mutation == 'setting-ignored':
    methods = replace_counted(methods, '\tif ([SUD boolForKey:AggressiveTrashAUXKey])\n\t\taggressiveTrash = YES;\n', '', mutation)
elif mutation:
    not_made(mutation, 'no such mutation')

# Trash Aux & Typeset (tag -2, or Option held when typesetting) asks for the document's files alone;
# the files are trashed when typesetting starts, after unsaved annotations were asked about.
typeset = jobs[jobs.index('(modifiers == NSEventModifierFlagOption)'):][:300]
start = guardsrc[guardsrc.index('- (BOOL)annotationsLetTypesetStart'):]
start = start[:start.index('\n}\n')]
typesetPlain = '_trashAUXForNextRequest = YES;' in typeset and '[self trashAUXFilesAggressively:NO];' in start

# Every branch of the root lookup that hands the task to the root document forwards the flag.
forwards = rootfile.count('[obj trashAUXWithAggressiveness:aggressiveTrash];')
plain = rootfile.count('[obj trashAUX];')

methods = methods.replace('GetCurrentKeyModifiers()', 'gModifiers')
program = r'''
#import <Cocoa/Cocoa.h>
enum { optionKey = 0x0800, shiftKey = 0x0200 };
enum { RootForTrashAUX = 6 };
static NSUInteger gModifiers;
static BOOL gAggressiveSetting;
#define SUD Defaults()
#define AggressiveTrashAUXKey @"AggressiveTrashAUX"
@interface FakeDefaults : NSObject
- (BOOL)boolForKey:(NSString *)key;
@end
@implementation FakeDefaults
- (BOOL)boolForKey:(NSString *)key { return [key isEqualToString:AggressiveTrashAUXKey] && gAggressiveSetting; }
@end
static FakeDefaults *Defaults(void) { static FakeDefaults *d; if (!d) d = [FakeDefaults new]; return d; }
@interface Doc : NSObject {
@public
    BOOL aggressiveTrash, fileIsTex;
}
@property (copy) NSString *name;
@property (strong) Doc *rootDocument;
@property (strong) NSURL *url;
@property (copy) NSString *text;
@property (strong) NSMutableArray *log;
- (NSURL *)fileURL;
- (NSTextView *)textView;
- (BOOL)trashAUX;
- (BOOL)trashAUXWithAggressiveness:(BOOL)aggressive;
- (BOOL)trashAUXFilesAggressively:(BOOL)aggressive;
@end
@implementation Doc
- (NSURL *)fileURL { return self.url; }
- (NSTextView *)textView { NSTextView *v = [NSTextView new]; v.string = self.text ?: @""; return v; }
- (BOOL)checkMasterFile:(NSString *)source forTask:(int)task { return NO; }
- (BOOL)checkRootFile_forTask:(int)task
{
    if (!self.rootDocument || task != RootForTrashAUX) return NO;
    Doc *obj = self.rootDocument;
    if (FORWARDS) [obj trashAUXWithAggressiveness:aggressiveTrash]; else [obj trashAUX];
    return YES;
}
- (BOOL)trashAUX { [self.log addObject:[NSString stringWithFormat:@"%@:%@", self.name, aggressiveTrash ? @"tree" : @"folder"]]; return YES; }
METHODS
@end
static int failures;
static void Expect(NSString *label, NSArray *log, NSArray *want)
{
    if (![log isEqualToArray:want]) { failures++; printf("FAIL %s: %s\n", label.UTF8String, [log description].UTF8String); }
}
// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(void) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    NSMutableArray *log = [NSMutableArray array];
    Doc *rootDoc = [Doc new]; rootDoc.name = @"root"; rootDoc.log = log; rootDoc->fileIsTex = YES; rootDoc.url = [NSURL fileURLWithPath:@"/tmp/book/book.tex"];
    Doc *chapter = [Doc new]; chapter.name = @"chapter"; chapter.log = log; chapter->fileIsTex = YES; chapter.url = [NSURL fileURLWithPath:@"/tmp/book/ch/ch1.tex"];
    chapter.rootDocument = rootDoc;
    Doc *single = [Doc new]; single.name = @"single"; single.log = log; single->fileIsTex = YES; single.url = [NSURL fileURLWithPath:@"/tmp/single.tex"];
    Doc *untitled = [Doc new]; untitled.name = @"untitled"; untitled.log = log; untitled->fileIsTex = YES;
    Doc *other = [Doc new]; other.name = @"other"; other.log = log; other->fileIsTex = NO; other.url = [NSURL fileURLWithPath:@"/tmp/x.txt"];

    struct { NSUInteger modifiers; BOOL setting; NSString *want; } cases[] = {
        {0, NO, @"folder"}, {optionKey, NO, @"tree"}, {0, YES, @"tree"}, {optionKey | shiftKey, NO, @"tree"}};
    for (int i = 0; i < 4; i++) {
        gModifiers = cases[i].modifiers; gAggressiveSetting = cases[i].setting;
        rootDoc->aggressiveTrash = !([cases[i].want isEqualToString:@"tree"]);
        [log removeAllObjects]; [chapter trashAUXFiles:nil];
        Expect([NSString stringWithFormat:@"chapter case %d goes to the root", i], log, @[[@"root:" stringByAppendingString:cases[i].want]]);
        [log removeAllObjects]; [single trashAUXFiles:nil];
        Expect([NSString stringWithFormat:@"single file case %d", i], log, @[[@"single:" stringByAppendingString:cases[i].want]]);
        [log removeAllObjects]; [untitled trashAUXFiles:nil];
        Expect(@"untitled document trashes nothing", log, @[]);
        [log removeAllObjects]; [other trashAUXFiles:nil];
        Expect(@"non-TeX document trashes nothing", log, @[]);
    }
    // Trash Aux & Typeset with Option held: the document's files, unless AggressiveTrashAUX is set.
    for (int setting = 0; setting < 2; setting++) {
        gModifiers = optionKey; gAggressiveSetting = setting;
        NSString *want = setting ? @"tree" : @"folder";
        [log removeAllObjects];
        if (TYPESET_PLAIN) [single trashAUXFilesAggressively:NO]; else [single trashAUXFiles:nil];
        Expect([NSString stringWithFormat:@"Trash Aux & Typeset with Option, setting %d", setting], log, @[[@"single:" stringByAppendingString:want]]);
        [log removeAllObjects];
        if (TYPESET_PLAIN) [chapter trashAUXFilesAggressively:NO]; else [chapter trashAUXFiles:nil];
        Expect([NSString stringWithFormat:@"Trash Aux & Typeset from a chapter, setting %d", setting], log, @[[@"root:" stringByAppendingString:want]]);
    }
    return failures ? 1 : 0;
} }
'''.replace('METHODS', methods).replace('FORWARDS', '1' if (forwards == 3 and plain == 0) else '0').replace('TYPESET_PLAIN', '1' if typesetPlain else '0')

with tempfile.TemporaryDirectory(prefix='texshop-trash-aux-root-') as tmp:
    src, exe = Path(tmp) / 'test.m', Path(tmp) / 'test'
    src.write_text(program)
    built = subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', str(src), '-o', str(exe)], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    r = subprocess.run([str(exe)], capture_output=True, text=True)
    if mutation:
        if not require_failed_check(mutation, r): raise SystemExit('FAIL: mutation %s was not detected' % mutation)
        first = next(line.strip() for line in (r.stdout + r.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {mutation}: {first}')
    else:
        if r.returncode and not probe_check_failed(r):
            broken(f'the probe stopped without a failed check (status {r.returncode}): {(r.stdout + r.stderr)[-500:]}')
        if r.returncode: raise SystemExit(r.stdout + r.stderr)
        print('PASS: chapter files go to the root with and without Option or AggressiveTrashAUX; the Option tree sweep reaches the root; single, untitled and non-TeX documents; Trash Aux & Typeset trashes the document\'s files with Option held, the tree only with AggressiveTrashAUX')
