#!/usr/bin/env python3
"""Show Console in a console returns also to the windows of a file that names the console's document
as root: by "% !TEX root" (or the old "%SourceDoc " while UseOldHeadingCommands is on), or else by a
.texshop file, read now from the text as it is, and found as Typeset finds an open root. The methods
of TSDocument-RootFile.m run here with the real TSRootFileResolver on files in a private folder; no
window is made.

--mutation=NAME undoes one part, and the test must then fail."""
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check, broken
import os, subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
rootfile = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='latin-1')


def method(text, signature):
    start = text.index(signature)
    end = text.index('\n}\n', start) + 3
    return text[start:end]


methods = ''.join(method(rootfile, s) for s in [
    '- (NSString *) decodeFile:', '- (NSString *)projectRootPath\n', '- (NSString *)namedRootPath\n',
    '- (BOOL)isFileAtRootPath:', '- (BOOL)namesRootDocument:'])

MUTATIONS = {
    # The .texshop file is not read.
    'no-project': ('\treturn [self projectRootPath];\n}', '\treturn nil;\n}'),
    # The .texshop file wins over "% !TEX root", unlike Typeset.
    'project-first': ('\tif (specifier != nil && specifier.value.length > 0) {', '\tif (specifier != nil && specifier.value.length > 0 && [self projectRootPath] == nil) {'),
    # Names are compared without the NFC setting of Typeset.
    'no-nfc': ('\tif ([SUD boolForKey:AutomaticUTF8MACtoUTF8ConversionKey])', '\tif (NO)'),
    # A file that names itself is its own child.
    'self-root': ('\tif (root == self)\n\t\treturn NO;\n', ''),
    # "%SourceDoc " is read also when UseOldHeadingCommands is off.
    'sourcedoc-always': ('allowingSourceDoc:[SUD boolForKey:UseOldHeadingCommandsKey]]', 'allowingSourceDoc:YES]'),
    # "% !TEX root" naming this file itself ends the search, unlike Show Console, which reads .texshop next.
    'self-no-fallback': ('\t\tif (![self isFileAtRootPath:path])\n\t\t\treturn path;', '\t\treturn path;'),
    # The root is not compared at all: any file naming a root is a child.
    'any-root': ('return path != nil && [root isFileAtRootPath:path];', 'return path != nil;'),
}
mutation = sys.argv[1] if len(sys.argv) > 1 else ''
if mutation:
    if mutation not in MUTATIONS:
        raise SystemExit('unknown mutation ' + mutation)
    methods = replace_counted(methods, *MUTATIONS[mutation], mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TSRootFileResolver.h"
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *UseOldHeadingCommandsKey = @"UseOldHeadingCommands";
static NSString *AutomaticUTF8MACtoUTF8ConversionKey = @"AutomaticUTF8MACtoUTF8Conversion";
// NSString-Extras.m: the composed form, as TeXShop compares file names with the setting on.
@interface NSString (Probe)
- (NSString *)normalizedStringWithModifiedNFC;
@end
@implementation NSString (Probe)
- (NSString *)normalizedStringWithModifiedNFC { return self.precomposedStringWithCanonicalMapping; }
@end
@interface TSDocument : NSObject
@property (strong) NSURL *fileURL;
@property (strong) NSTextStorage *textStorage;
- (NSString *)filterBackslashes:(NSString *)text;
- (NSString *)decodeFile:(NSString *)relFile homePath:(NSString *)home job:(NSString *)jobname;
- (NSString *)projectRootPath;
- (NSString *)namedRootPath;
- (BOOL)isFileAtRootPath:(NSString *)path;
- (BOOL)namesRootDocument:(TSDocument *)root;
@end
@implementation TSDocument
- (NSString *)filterBackslashes:(NSString *)text { return text; }
METHODS
@end
static int failures;
static NSString *folder;
static TSDocument *Doc(NSString *name, NSString *text) {
    NSString *path = [folder stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    TSDocument *document = [TSDocument new];
    document.fileURL = [NSURL fileURLWithPath:path];
    document.textStorage = [[NSTextStorage alloc] initWithString:text];
    return document;
}
static void Project(NSString *name, NSString *text) {
    [text writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}
static void Expect(NSString *label, TSDocument *child, TSDocument *root, BOOL expected) {
    BOOL names;
    @try { names = [child namesRootDocument:root]; }
    @catch (NSException *exception) { printf("FAIL %s: %s\n", label.UTF8String, exception.reason.UTF8String); failures++; return; }
    if (names != expected) { printf("FAIL %s: %d, expected %d\n", label.UTF8String, names, expected); failures++; }
}
int main(void) { @autoreleasepool {
    folder = [[NSProcessInfo processInfo].environment[@"PROBE_FOLDER"] stringByResolvingSymlinksInPath];
    [SUD setBool:NO forKey:UseOldHeadingCommandsKey];
    [SUD setBool:YES forKey:AutomaticUTF8MACtoUTF8ConversionKey];
    TSDocument *main = Doc(@"main.tex", @"\\documentclass{article}\n\\begin{document}\n\\input{child}\n\\end{document}\n");
    TSDocument *loop = Doc(@"4-loop.tex", @"\\read16 to \\x\n\\bye\n");
    TSDocument *child = Doc(@"child.tex", @"% !TEX root = main.tex\nSome text.\n");
    TSDocument *deep = Doc(@"chapters/deep.tex", @"%!TEX root = ../main.tex\n");
    TSDocument *project = Doc(@"projected.tex", @"No comment.\n"); Project(@"projected.texshop", @"main.tex\n");
    TSDocument *both = Doc(@"both.tex", @"% !TEX root = 4-loop.tex\n"); Project(@"both.texshop", @"main.tex\n");
    TSDocument *selfNamed = Doc(@"self.tex", @"% !TEX root = self.tex\n");
    TSDocument *selfProject = Doc(@"selfp.tex", @"% !TEX root = selfp.tex\n"); Project(@"selfp.texshop", @"main.tex\n");
    TSDocument *selfBoth = Doc(@"selfb.tex", @"% !TEX root = selfb.tex\n"); Project(@"selfb.texshop", @"selfb.tex\n");
    TSDocument *selfSidecar = Doc(@"selfs.tex", @"No comment.\n"); Project(@"selfs.texshop", @"selfs.tex\n");
    TSDocument *old = Doc(@"old.tex", @"%SourceDoc main.tex\nx\n");
    TSDocument *empty = Doc(@"empty.tex", @"%SourceDoc \n");
    TSDocument *untitled = [TSDocument new]; untitled.textStorage = [[NSTextStorage alloc] initWithString:@"% !TEX root = main.tex\n"];

    Expect(@"child names main", child, main, YES);
    Expect(@"main does not name its child", main, child, NO);
    Expect(@"an unrelated file names nothing", loop, main, NO);
    Expect(@"main is not its own child", main, main, NO);
    Expect(@"child names main, not 4-loop", child, loop, NO);
    Expect(@"a file in a subfolder names ../main.tex", deep, main, YES);
    Expect(@".texshop names main", project, main, YES);
    Expect(@"% !TEX root wins over .texshop: 4-loop", both, loop, YES);
    Expect(@"% !TEX root wins over .texshop: not main", both, main, NO);
    Expect(@"a file naming itself is not its own child", selfNamed, selfNamed, NO);
    Expect(@"a file naming itself names nothing else", selfNamed, main, NO);
    // Show Console finds this file itself open for "% !TEX root" and goes on to .texshop.
    Expect(@"naming itself, .texshop names main", selfProject, main, YES);
    Expect(@"naming itself with .texshop is still not its own child", selfProject, selfProject, NO);
    Expect(@"naming itself in the text and in .texshop: not its own child", selfBoth, selfBoth, NO);
    Expect(@"naming itself in .texshop: not its own child", selfSidecar, selfSidecar, NO);
    Expect(@"%SourceDoc ignored while UseOldHeadingCommands is off", old, main, NO);
    [SUD setBool:YES forKey:UseOldHeadingCommandsKey];
    Expect(@"%SourceDoc read while UseOldHeadingCommands is on", old, main, YES);
    Expect(@"an empty %SourceDoc names nothing", empty, main, NO);
    [SUD setBool:NO forKey:UseOldHeadingCommandsKey];
    Expect(@"an untitled document names nothing", untitled, main, NO);
    Expect(@"nothing names an untitled document", child, untitled, NO);
    // The text as it is now, saved or not.
    child.textStorage = [[NSTextStorage alloc] initWithString:@"Some text.\n"];
    Expect(@"child after the line is deleted (unsaved)", child, main, NO);
    child.textStorage = [[NSTextStorage alloc] initWithString:@"% !TEX root = 4-loop.tex\n"];
    Expect(@"child after naming another root", child, main, NO);
    // A root named in another normalization: as Typeset, equal while AutomaticUTF8MACtoUTF8Conversion is on.
    NSString *composed = @"\u304c\u304f.tex", *decomposed = composed.decomposedStringWithCanonicalMapping;
    // Not on disk, so that resolving the path cannot bring the two forms together.
    TSDocument *kana = [TSDocument new]; kana.textStorage = [[NSTextStorage alloc] initWithString:@"x\n"];
    kana.fileURL = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:decomposed]];
    TSDocument *kanaChild = Doc(@"kana-child.tex", [NSString stringWithFormat:@"%% !TEX root = %@\n", composed]);
    Expect(@"composed name for a decomposed root, NFC on", kanaChild, kana, YES);
    [SUD setBool:NO forKey:AutomaticUTF8MACtoUTF8ConversionKey];
    Expect(@"composed name for a decomposed root, NFC off", kanaChild, kana, NO);
    return failures ? 1 : 0;
} }
'''.replace('METHODS', methods)

with tempfile.TemporaryDirectory(prefix='texshop-console-return-root-') as tmp:
    tmp = Path(tmp)
    src, exe = tmp / 'test.m', tmp / 'test'
    src.write_text(program, encoding='utf-8')
    build = subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', '-I', str(root / 'Sources/Document'),
                            str(src), str(root / 'Sources/Document/TSRootFileResolver.m'), '-o', str(exe)],
                           capture_output=True, text=True)
    if build.returncode:
        broken('probe build failed\n' + build.stdout + build.stderr)
    home, files, temp = tmp / 'home', tmp / 'files', tmp / 'tmp'
    for d in (home / 'Library/Preferences', files, temp):
        d.mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp) + '/', PROBE_FOLDER=str(files))
    r = subprocess.run([str(exe)], capture_output=True, text=True, env=env, timeout=60)
    if mutation:
        if not require_failed_check(mutation, r):
            raise SystemExit('FAIL: mutation %s was not detected' % mutation)
        print('detected mutation', mutation)
    else:
        if r.returncode:
            raise SystemExit(r.stdout + r.stderr)
        print('PASS: files naming the root by % !TEX root, ../ path, .texshop and %SourceDoc (setting), % !TEX root before '
              '.texshop, .texshop after a % !TEX root naming the file itself, unrelated and self-naming files, untitled documents, the unsaved text, NFC names as Typeset compares them')
