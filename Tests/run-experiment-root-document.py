#!/usr/bin/env python3
"""An Experiment finds the root file each time, as typesetting finds it.

-experimentRootDocument of TSDocument-RootFile.m, compiled verbatim with stand-ins for the open documents,
the document controller and the root named now (-namedRootPath): no root named gives the document itself,
also when an earlier root is remembered; a root that is open is used; one that is not open, or whose window
was closed, is opened; a root that does not exist is reported and nothing is typeset; a document naming
itself is used itself. The document remembers the root it found. Nothing is shown on screen. --mutations
removes each part and the test must then fail."""
from pathlib import Path
import subprocess, sys, tempfile
from production_fragments import method, verify_embedded

root = Path(__file__).resolve().parents[1]
rootfile = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='utf-8')
SIGNATURE = '- (TSDocument *)experimentRootDocument'
production = method(rootfile, SIGNATURE)

PROGRAM = r'''
#import <Foundation/Foundation.h>
#define REQUIRE(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, #__VA_ARGS__); exit(1); } } while (0)
enum { RootForTexing = 5 };
static NSString *MiniaturizeRootFileKey = @"MiniaturizeRootFile";
#define SUD [NSUserDefaults standardUserDefaults]
@interface TSTextEditorWindow : NSObject
@property BOOL wasClosed;
@end
@implementation TSTextEditorWindow
@end
@class TSDocument;
static NSMutableArray<TSDocument *> *openDocuments;
static NSMutableArray<NSString *> *opened, *reported;
@interface FakeApp : NSObject
@end
@implementation FakeApp
+ (NSArray *)orderedDocuments { return openDocuments; }
@end
#define NSApp FakeApp
@interface TSDocument : NSObject
@property (copy) NSString *path, *named;
@property (strong) TSDocument *rootDocument;
@property (strong) TSTextEditorWindow *textWindow;
@end
@interface FakeController : NSObject
@end
@implementation FakeController
+ (instancetype)sharedDocumentController { return [self new]; }
- (id)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)display error:(NSError **)error
{
    [opened addObject:url.path];
    for (TSDocument *d in openDocuments)
        if ([d.path isEqualToString:url.path]) { d.textWindow.wasClosed = NO; return d; }
    TSDocument *d = [TSDocument new]; d.path = url.path; d.textWindow = [TSTextEditorWindow new];
    [openDocuments addObject:d];
    return d;
}
@end
#define NSDocumentController FakeController
@implementation TSDocument
- (NSString *)windowNibName { return @"TSDocument"; }
- (NSString *)namedRootPath { return self.named; }
- (BOOL)isFileAtRootPath:(NSString *)path { return [self.path isEqualToString:path]; }
- (void)reportMissingRootFile:(NSString *)name forTask:(NSInteger)task { [reported addObject:name]; }
METHOD
@end
static TSDocument *Doc(NSString *path)
{
    TSDocument *d = [TSDocument new]; d.path = path; d.textWindow = [TSTextEditorWindow new];
    [openDocuments addObject:d];
    return d;
}
int main(int argc, char **argv) { @autoreleasepool {
    NSString *folder = [NSString stringWithUTF8String:argv[1]];
    NSString *mainPath = [folder stringByAppendingPathComponent:@"main.tex"], *otherPath = [folder stringByAppendingPathComponent:@"other.tex"];
    [@"" writeToFile:mainPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [@"" writeToFile:otherPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    openDocuments = [NSMutableArray array]; opened = [NSMutableArray array]; reported = [NSMutableArray array];
    TSDocument *child = Doc([folder stringByAppendingPathComponent:@"child.tex"]);
    // No root named: the document itself, also when an earlier root is remembered.
    child.rootDocument = Doc(otherPath);
    REQUIRE([child experimentRootDocument] == child && opened.count == 0 && reported.count == 0);
    // A root that is open.
    TSDocument *main = Doc(mainPath);
    child.named = mainPath; child.rootDocument = nil;
    REQUIRE([child experimentRootDocument] == main && child.rootDocument == main && opened.count == 0);
    // Its window was closed: it is opened again.
    main.textWindow.wasClosed = YES;
    REQUIRE([child experimentRootDocument] == main && opened.count == 1 && !main.textWindow.wasClosed);
    // Not open: it is opened, and remembered.
    [openDocuments removeObject:main]; [opened removeAllObjects];
    TSDocument *found = [child experimentRootDocument];
    REQUIRE(found != nil && found != child && [found.path isEqualToString:mainPath] && child.rootDocument == found && opened.count == 1);
    // A root that does not exist: told, nothing typeset.
    child.named = [folder stringByAppendingPathComponent:@"missing.tex"]; [opened removeAllObjects];
    REQUIRE([child experimentRootDocument] == nil && reported.count == 1 && opened.count == 0);
    // A document naming itself.
    child.named = child.path;
    REQUIRE([child experimentRootDocument] == child);
    printf("PASS: an Experiment finds the root file named now, opens it when it is not open, and stops for a missing one\n");
} return 0; }
'''


def run(text, label):
    program = PROGRAM.replace('METHOD', text)
    with tempfile.TemporaryDirectory(prefix='texshop-experiment-root-') as folder:
        folder = Path(folder)
        (folder / 'test.m').write_text(program, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Foundation', str(folder / 'test.m'), '-o', str(folder / 'test')], check=True)
        if label == 'production':
            verify_embedded(program, [('complete method:experimentRootDocument', rootfile, text)])
        files = folder / 'files'
        files.mkdir()
        return subprocess.run([str(folder / 'test'), str(files)], capture_output=True, text=True, timeout=60)


result = run(production, 'production')
print(result.stdout, end='')
if result.returncode:
    print(result.stderr, end='')
    raise SystemExit('FAIL: an Experiment does not find the root file as typesetting does')
if '--mutations' in sys.argv:
    mutations = {
        'a remembered root is used': ('\tif (path == nil)\n\t\treturn self;', '\tif (path == nil)\n\t\treturn self.rootDocument ?: self;'),
        'a closed window counts as open': ('\t\tif ([window isMemberOfClass:[TSTextEditorWindow class]] && [(TSTextEditorWindow *)window wasClosed])\n\t\t\tcontinue;\n', ''),
        'a missing root is not reported': ('\t\t[self reportMissingRootFile:path forTask:RootForTexing];\n\t\treturn nil;\n\t}\n\tid opened', '\t\treturn nil;\n\t}\n\tid opened'),
        'the opened root is not remembered': ('\tself.rootDocument = opened;\n', ''),
    }
    for name, (before, after) in mutations.items():
        assert production.count(before) == 1, name
        r = run(production.replace(before, after), name)
        assert r.returncode and 'FAIL' in r.stderr, (name, r.stdout, r.stderr)
        print('DETECTED', name, r.stderr.strip().splitlines()[-1])
print('PASS: an Experiment finds the root file as typesetting does')
