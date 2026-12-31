#!/usr/bin/env python3
"""A root file opened together with the files that name it, as after a relaunch, is opened once.

The methods of TSDocumentController run unchanged in a real NSDocumentController, and the part of
-checkRootFile:forTask: that opens a root which is not open runs as each file is opened. No window is made.

--mutation=NAME undoes one part, and the test must then fail."""
from pathlib import Path
from production_fragments import method as fragment
from mutation_outcome import replace_counted, require_failed_check
import subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
controller = (root / 'Sources/Document/TSDocumentController.m').read_text(encoding='latin-1')
rootfile = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='latin-1')
code = '\n'.join(fragment(controller, signature) for signature in (
    '- (void)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)displayDocument completionHandler:',
    '- (void)reopenDocumentForURL:(NSURL *)urlOrNil', '- (TSFileOpening *)beginOpeningURL:', '- (TSFileOpening *)openingOfFileNamed:',
    '- (void)endOpening:', '- (BOOL)isOpeningDocumentAtURL:'))
names = controller[controller.index('static NSSet<NSString *> *TSNamesOfFile('):controller.index('@implementation TSDocumentController')]
start = rootfile.index('\t// The root is on its way, opened together with this file')
end = 'display:YES error:NULL] : nil;'
opening = rootfile[start:rootfile.index(end, start) + len(end)]

MUTATIONS = {
    'opened-twice': ('opening', 'if (task == RootForOpening) {', 'if (NO) {'),
    'relaunch-not-known': ('code', '[self beginOpeningURL: urlOrNil]', 'nil'),
    'opening-not-known': ('code', '[self beginOpeningURL: url]', 'nil'),
    'root-not-known': ('opening', 'strongSelf.rootDocument = (TSDocument *)document;', ';'),
    'closed-file': ('opening', ' && [[TSDocumentController sharedTeXShopController].documents containsObject:strongSelf]', ''),
    'never-ends': ('code', '\t[_openings removeObjectIdenticalTo: opening];\n', ''),
    'waits-for-itself': ('opening', '[controller documentForURL:rootURL] != self && ', ''),
    'read-one-not-told': ('code', '\t\thandler(document); // read', '\t\t; // read'),
    'read-one-waited-for': ('code', '\tif (document != nil)\n', '\tif (NO)\n'),
    'failed-one-told': ('code', '\tif (document == nil)\n', '\tif (NO)\n'),
    'handed-on': ('code', '\tif (document == nil)\n\t\treturn;\n', '\tif (document == nil) {\n\t\t[[self openingOfFileNamed: opening.names].handlers addObjectsFromArray: opening.handlers];\n\t\treturn;\n\t}\n'),
    'path-only': ('names', 'volume == nil || number == nil', 'YES'),
    'number-only': ('names', 'setWithObjects: path, ', 'setWithObjects: '),
    'link-not-followed': ('names', 'url.path.stringByResolvingSymlinksInPath', 'url.path'),
}
name = sys.argv[1].replace('--mutation=', '') if len(sys.argv) > 1 else ''
if name:
    if name not in MUTATIONS:
        raise SystemExit('unknown mutation ' + name)
    part, old, new = MUTATIONS[name]
    if part == 'code':
        code = replace_counted(code, old, new, name)
    elif part == 'names':
        names = replace_counted(names, old, new, name)
    else:
        opening = replace_counted(opening, old, new, name)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
enum { RootForOpening = 1 };
NAMES
@interface TSDocumentController : NSDocumentController { NSMutableSet *_chosenEncodingURLs; NSMutableArray<TSFileOpening *> *_openings; }
+ (TSDocumentController *)sharedTeXShopController;
- (TSFileOpening *)beginOpeningURL:(NSURL *)url; - (void)endOpening:(TSFileOpening *)opening document:(NSDocument *)document;
- (BOOL)isOpeningDocumentAtURL:(NSURL *)url whenOpen:(void (^)(NSDocument *document))handler;
@end
@interface TSDocument : NSDocument
@property (strong) TSDocument *rootDocument; @property (copy) NSString *text; @property BOOL waited;
@end
@implementation TSDocument
- (BOOL)readFromURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    self.text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL];
    if (![self.text isEqualToString:@"unreadable"]) return YES;
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
    return NO;
}
// The file is loaded: it opens the root it names, if any.
- (void)makeWindowControllers {
    if (self.text.length == 0) return;
    NSString *path = self.text.isAbsolutePath ? self.text : [self.fileURL.path.stringByDeletingLastPathComponent stringByAppendingPathComponent:self.text];
    self.waited = [self opensRoot:path forTask:RootForOpening];
}
- (BOOL)opensRoot:(NSString *)nameString forTask:(NSInteger)task {
    NSDocumentController *dc; id obj;
OPENING
    (void)obj; return NO;
}
@end
@implementation TSDocumentController
+ (TSDocumentController *)sharedTeXShopController { return (TSDocumentController *)NSDocumentController.sharedDocumentController; }
- (NSString *)typeForContentsOfURL:(NSURL *)url error:(NSError **)error { return @"public.plain-text"; }
- (Class)documentClassForType:(NSString *)type { return [TSDocument class]; }
- (BOOL)presentError:(NSError *)error { return NO; }
CODE
@end
static int failures; static void check(BOOL v, NSString *m) { if (!v) { printf("FAIL: %s\n", m.UTF8String); failures++; } }
static TSDocumentController *c; static NSString *folder;
static NSURL *file(NSString *name, NSString *text) {
    NSString *path = [folder stringByAppendingPathComponent:name];
    if (text) [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return [NSURL fileURLWithPath:path];
}
static void until(BOOL (^done)(void), NSString *m) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!done() && limit.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    check(done(), m);
}
// All are asked for before the first is opened, as macOS does. With relaunch, as macOS opens those of the last launch.
static void openAll(NSArray<NSURL *> *urls, BOOL relaunch) {
    __block NSUInteger left = urls.count;
    for (NSURL *url in urls) {
        void (^done)(NSDocument *, BOOL, NSError *) = ^(NSDocument *d, BOOL was, NSError *e) { left--; };
        if (relaunch) [c reopenDocumentForURL:url withContentsOfURL:url display:YES completionHandler:done];
        else [c openDocumentWithContentsOfURL:url display:YES completionHandler:done];
    }
    until(^{ return (BOOL)(left == 0); }, @"every file is opened");
}
static TSDocument *open1(NSString *name) {
    TSDocument *found = nil; NSUInteger count = 0;
    for (TSDocument *d in c.documents) if ([d.fileURL.lastPathComponent caseInsensitiveCompare:name] == NSOrderedSame) { found = d; count++; }
    check(count == 1, [NSString stringWithFormat:@"%@ is opened %lu times", name, count]);
    return found;
}
static void closeAll(void) { for (NSDocument *d in c.documents.copy) { ((TSDocument *)d).rootDocument = nil; [d close]; } }
int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
    c = [TSDocumentController new]; folder = @(argv[1]);
    check(NSDocumentController.sharedDocumentController == c, @"the shared controller");
    NSURL *chapter = file(@"chapter.tex", @"middle.tex"), *middle = file(@"middle.tex", @"book.tex"), *book = file(@"book.tex", @"");
    for (int relaunch = 0; relaunch < 2; relaunch++) {
        for (NSArray *order in @[@[chapter, middle, book], @[book, middle, chapter], @[middle, book, chapter], @[middle, chapter, book]]) {
            openAll(order, relaunch);
            TSDocument *a = open1(@"chapter.tex"), *b = open1(@"middle.tex"), *r = open1(@"book.tex");
            check(c.documents.count == 3, @"nothing else is opened");
            check((!a.waited || a.rootDocument == b) && (!b.waited || b.rootDocument == r), @"each file that waited knows its root");
            closeAll();
        }
        // Alone, a file opens its root and the root of it.
        openAll(@[chapter], relaunch); open1(@"middle.tex"); open1(@"book.tex"); closeAll();
        // Files that name themselves or each other.
        openAll(@[file(@"own.tex", @"own.tex")], relaunch); check(!open1(@"own.tex").waited, @"a file does not wait for itself"); closeAll();
        openAll(@[file(@"one.tex", @"two.tex"), file(@"two.tex", @"one.tex")], relaunch); open1(@"one.tex"); open1(@"two.tex"); closeAll();
    }
    // Named through a link to the file, a hard link, and a link to its folder.
    [NSFileManager.defaultManager createSymbolicLinkAtPath:[folder stringByAppendingPathComponent:@"soft.tex"] withDestinationPath:@"book.tex" error:NULL];
    [NSFileManager.defaultManager linkItemAtPath:book.path toPath:[folder stringByAppendingPathComponent:@"hard.tex"] error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:[folder stringByAppendingPathComponent:@"link"] withDestinationPath:folder error:NULL];
    for (NSString *link in @[@"soft.tex", @"hard.tex", @"link/book.tex"]) {
        TSDocument *far = [TSDocument new], *there = [TSDocument new]; far.fileURL = chapter; [c addDocument:far];
        TSFileOpening *linked = [c beginOpeningURL:book];
        check([far opensRoot:[folder stringByAppendingPathComponent:link] forTask:RootForOpening], [NSString stringWithFormat:@"the root named %@ is on its way", link]);
        [c endOpening:linked document:there]; check(far.rootDocument == there, [NSString stringWithFormat:@"the root named %@ is known", link]); closeAll();
    }
    // A root that has been read, while its windows are still to come.
    TSDocument *read = [TSDocument new], *asks = [TSDocument new]; read.fileURL = book; asks.fileURL = chapter; [c addDocument:read]; [c addDocument:asks];
    TSFileOpening *reading = [c beginOpeningURL:book];
    check([asks opensRoot:book.path forTask:RootForOpening] && asks.rootDocument == read, @"a root that has been read is known at once");
    check(![read opensRoot:book.path forTask:RootForOpening] && read.rootDocument == nil, @"a file that names itself has no root");
    [c endOpening:reading document:read]; check(![asks opensRoot:book.path forTask:RootForOpening], @"the opening is over"); closeAll();
    // A root that cannot be read.
    openAll(@[file(@"sad.tex", @"broken.tex"), file(@"broken.tex", @"unreadable")], NO);
    check(c.documents.count == 1 && open1(@"sad.tex").rootDocument == nil, @"a root that cannot be read is not opened");
    __block NSUInteger told = 0;
    check(![c isOpeningDocumentAtURL:file(@"broken.tex", nil) whenOpen:^(NSDocument *d) { told++; }], @"nor is it still on its way"); closeAll();
    // The handlers themselves: called once the opening succeeds; not when it fails, nor for another file opened.
    NSURL *url = file(@"handlers.tex", @""); NSDocument *some = [TSDocument new];
    TSFileOpening *path = [c beginOpeningURL:url], *second = [c beginOpeningURL:url];
    check([c isOpeningDocumentAtURL:url whenOpen:^(NSDocument *d) { told += d == some ? 1 : 100; }], @"on its way");
    [c endOpening:path document:some]; check(told == 1, @"told once it is open");
    [c endOpening:second document:some]; check(told == 1, @"told once only");
    path = [c beginOpeningURL:url]; [c isOpeningDocumentAtURL:url whenOpen:^(NSDocument *d) { told += 100; }];
    [c endOpening:path document:nil]; check(told == 1, @"not told when it fails");
    // The root is saved anew, as another editor does, between the asking and its opening: another file at the same path.
    TSDocument *waits = [TSDocument new]; waits.fileURL = chapter; [c addDocument:waits]; path = [c beginOpeningURL:book]; file(@"book.tex", @"");
    check([waits opensRoot:book.path forTask:RootForOpening], @"a root saved anew is still on its way"); [c endOpening:path document:[TSDocument new]];
    check(waits.rootDocument != nil, @"and is known once it is open"); closeAll();
    // The opening waited for fails, and another of the same file succeeds: that may be another file by now.
    path = [c beginOpeningURL:url]; second = [c beginOpeningURL:url]; [c isOpeningDocumentAtURL:url whenOpen:^(NSDocument *d) { told += 100; }];
    [c endOpening:path document:nil]; [c endOpening:second document:some]; check(told == 1, @"another opening does not answer for one that fails");
    // A file closed while its root is on its way does not keep the root.
    TSDocument *gone = [TSDocument new]; gone.fileURL = chapter; path = [c beginOpeningURL:book];
    check([gone opensRoot:book.path forTask:RootForOpening], @"waits"); [c endOpening:path document:some];
    check(gone.rootDocument == nil, @"a closed file gets no root");
    if (failures == 0) puts("PASS: a root file opened together with the files that name it is opened once, and they know it");
    return failures ? 1 : 0;
}}
'''.replace('NAMES', names).replace('OPENING', opening).replace('CODE', code)
with tempfile.TemporaryDirectory(prefix='texshop-root-together-') as folder:
    p = Path(folder); (p / 'test.m').write_text(program, encoding='latin-1'); (p / 'files').mkdir()
    subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-fobjc-arc', '-Wno-deprecated-declarations', '-framework', 'Cocoa',
                    str(p / 'test.m'), '-o', str(p / 'test')], check=True)
    result = subprocess.run([str(p / 'test'), str((p / 'files').resolve())], capture_output=True, text=True, timeout=120)
    if name:
        if not require_failed_check(name, result):
            raise SystemExit('FAIL: mutation not detected: ' + name)
        print('PASS: detected mutation ' + name + ': ' + result.stdout.splitlines()[0])
    else:
        print(result.stdout, end='')
        if result.returncode:
            raise SystemExit(result.stderr[-2000:] or 1)
