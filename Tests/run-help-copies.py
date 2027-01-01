#!/usr/bin/env python3
"""The PDFs of the Help menu open from copies (Issue #130), with production code and nothing on screen.

Compiles TSHelpCopies.m, displayFile: of HelpDocuments.m, the places the annotations and the combined
spreads are saved to, and the restoration of a Preview window, into an application of its own with
stand-in PDFs in its Resources and a home folder of its own. Checks:
- a PDF opens from its copy in ~/Library/Caches; opened again, the same copy is opened, not another one;
- a copy moved away leaves the PDF inside the application, and the next one is made at the same place;
- a copy that differs (of another version, changed or cut short) is replaced; one that is the same is left alone;
- PDFs of the same name in different folders have copies of their own;
- a PDF whose copy is shown brings that window to the front, without another copy;
- without room for a copy, the PDF inside the application is opened, also at a relaunch; links at the place
  of a copy or of its folder are not followed;
- a window kept at the last quit opens the copy, made again when it is missing, also when the PDF inside
  the application was kept; other files stay as they are;
- annotations and combined spreads are saved to the document folder by default and never inside the
  application or among the copies, also through a link; elsewhere nothing changes.

--mutations breaks each rule in turn; every mutation must make the test fail."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os, subprocess, sys, tempfile
from production_fragments import method, verify_embedded
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
read = lambda p: (root / p).read_text(encoding='utf-8')
copies, helps = read('Sources/App/TSHelpCopies.m'), read('Sources/App/HelpDocuments.m')
guard, spread = read('Sources/Document/TSDocument-AnnotationGuard.m'), read('Sources/Document/TSDocument-SpreadCombine.m')
window = read('Sources/Windows/TSPreviewWindow.m')
display = method(helps, '- (void)displayFile:(NSString *)fileName')
existing = method(guard, 'static NSURL *TSAnnotationExistingFolder(NSURL *folder)')
document = [method(guard, '- (BOOL)annotationRefusesURL:(NSURL *)url'), method(guard, '- (NSURL *)annotationDefaultDirectory'),
            method(spread, '- (NSURL *)spreadCombineSaveFolder'), method(spread, '- (BOOL)spreadCombineRefusesURL:(NSURL *)url')]
restore = method(window, '+ (void)restoreWindowWithIdentifier:')

MUTATIONS = {
    'original-opened': ('myURL = TSHelpCopyOfFile(fileName) ?: [NSURL fileURLWithPath: fileName];', 'myURL = [NSURL fileURLWithPath: fileName];'),
    'no-fallback': ('myURL = TSHelpCopyOfFile(fileName) ?: [NSURL fileURLWithPath: fileName];', 'myURL = TSHelpCopyOfFile(fileName);'),
    'new-name-each-time': ('? [TSHelpCopiesFolder() URLByAppendingPathComponent:below isDirectory:NO] : nil;',
                           '? [[TSHelpCopiesFolder() URLByAppendingPathComponent:NSUUID.UUID.UUIDString] URLByAppendingPathComponent:below isDirectory:NO] : nil;'),
    'one-folder': ('? [TSHelpCopiesFolder() URLByAppendingPathComponent:below isDirectory:NO] : nil;', '? [TSHelpCopiesFolder() URLByAppendingPathComponent:below.lastPathComponent isDirectory:NO] : nil;'),
    'old-copy-kept': ('if ([files contentsEqualAtPath:path andPath:place])', 'if ([files fileExistsAtPath:place])'),
    'always-copied': ('if ([files contentsEqualAtPath:path andPath:place])', 'if (NO)'),
    'moved-into-place': ('[files copyItemAtPath:path toPath:made error:NULL]', '[files moveItemAtPath:path toPath:made error:NULL]'),
    'leftover': ('    [files removeItemAtPath:made error:NULL];\n', ''),
    'restore-as-kept': ('    url = TSHelpURLToRestore(url);\n', ''),
    'restore-only-originals': ('NSString *below = TSHelpPathBelow(TSHelpCopiesFolder(), path, NO);', 'NSString *below = nil;'),
    'annotations-beside': ('if (path && TSHelpHoldsURL([NSURL fileURLWithPath:path]))', 'if (NO)'),
    'annotations-anywhere': ('    if (TSHelpHoldsURL(url))\n        return YES;\n', ''),
    'last-folder': ('        !TSHelpHoldsURL(folder) ? folder : nil;', '        YES ? folder : nil;'),
    'spreads-beside': (' && !TSHelpHoldsURL(folder))\n        return folder;', ')\n        return folder;'),
    'spreads-anywhere': ('TSHelpHoldsURL(url) || [TSDocument', '[TSDocument'),
    'application-open': ('TSHelpPathBelow(NSBundle.mainBundle.bundleURL, path, YES) != nil || ', ''),
    'copies-open': (' || TSHelpPathBelow(TSHelpCopiesFolder(), path, YES) != nil', ''),
    'links-not-followed': ('    if (realFolder)\n', '    if (NO)\n'),
    'file-link-not-followed': ('    if (realFile)\n', '    if (NO)\n'),
    'name-prefix': ('if ([start compare:', 'if ([path.stringByStandardizingPath hasPrefix:root]) return path.lastPathComponent;\n        if ([start compare:'),
    'folder-link-followed': ('if (place == nil || TSHelpLinkLeadsToCopy(place))\n        return nil;', 'if (place == nil)\n        return nil;'),
    'dots-before-links': ('TSHelpRealPath(path.stringByDeletingLastPathComponent)', 'TSHelpRealPath(path.stringByStandardizingPath.stringByDeletingLastPathComponent)'),
    'restore-through-link': ('if (place == nil || (!isGone && TSHelpLinkLeadsToCopy(place)))', 'if (place == nil)'),
    'unreadable-taken-as-gone': (' && (errno == ENOENT || errno == ENOTDIR);', ';'),
    'file-in-the-way-not-gone': (' || errno == ENOTDIR', ''),
    'dead-link-not-restored': ('(!isGone && TSHelpLinkLeadsToCopy(place))', 'TSHelpLinkLeadsToCopy(place)'),
    'copy-shown-not-found': ('(place ? [myController documentForURL: place] : nil)', '[myController documentForURL: myURL]'),
    'restore-without-room': ('return TSHelpCopyOfFile(bundledPath) ?: bundled;', 'return TSHelpCopyOfFile(bundledPath) ?: url;'),
    'restore-link-as-copy': ('        below = resources ? TSHelpPathBelow(resources, path, NO)', '        below = resources ? TSHelpPathBelow(resources, path, YES)'),
    'restore-images': ('NSURL *bundled = [below.pathExtension.lowercaseString isEqualToString:@"pdf"] ?', 'NSURL *bundled = below ?'),
    'original-shown-not-found': (' ?: [myController documentForURL: [NSURL fileURLWithPath: fileName]]', ''),
}

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
static int failures;
#define CHECK(c, m) do { if (!(c)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, m); failures++; } } while (0)
COPIES
static BOOL TSSpreadCombineURLIsTemporary(NSURL *url) { return NO; }
static NSURL *TSExternalPDFCloneURL(id model) { return nil; }
static BOOL TSAnnotationSameFile(NSURL *a, NSURL *b) { return [a.path isEqualToString:b.path]; }
@interface Window : NSObject
@property NSUInteger fronts;
@end
@implementation Window
- (void)makeKeyAndOrderFront:(id)sender { self.fronts++; }
@end
@interface TSDocument : NSObject
@property NSURL *fileURL;
@property Window *pdfKitWindow;
@property BOOL skipTextWindow, isSpreadCombineResult;
@property (copy) NSString *previewPDFPath, *loadedPDFPath;
@property NSURL *spreadCombineOriginFolder;
@property NSArray<NSURL *> *spreadCombineOriginFiles;
@property id annotationModel;
+ (BOOL)illustratorProtectsURL:(NSURL *)url;
- (BOOL)spreadCombineRefusesURL:(NSURL *)url;
@end
EXISTING
@implementation TSDocument
+ (BOOL)illustratorProtectsURL:(NSURL *)url { return NO; }
DOCUMENT
@end
@interface TSDocumentController : NSObject
@property NSMutableArray<TSDocument *> *documents;
@property NSURL *lastOpened;
@property BOOL listed;
+ (instancetype)sharedDocumentController;
@end
@implementation TSDocumentController
+ (instancetype)sharedDocumentController { static TSDocumentController *c; if (!c) { c = [self new]; c.documents = [NSMutableArray array]; c.listed = YES; } return c; }
- (void)listDocument:(BOOL)value { self.listed = value; }
- (TSDocument *)documentForURL:(NSURL *)url
{ for (TSDocument *d in self.documents) if ([d.fileURL.path isEqualToString:url.path]) return d; return nil; }
- (id)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)display error:(NSError **)error
{
    self.lastOpened = url;
    if (!url || ![NSData dataWithContentsOfURL:url]) return nil;
    TSDocument *d = [TSDocument new]; d.fileURL = url; d.pdfKitWindow = [Window new]; d.previewPDFPath = url.path; d.skipTextWindow = YES;
    [self.documents addObject:d]; return d;
}
- (void)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)display completionHandler:(void (^)(NSDocument *, BOOL, NSError *))done
{ done((NSDocument *)[self openDocumentWithContentsOfURL:url display:display error:NULL], NO, nil); }
@end
#define NSDocumentController TSDocumentController
@interface HelpDocuments : NSObject
@end
@implementation HelpDocuments
DISPLAY
@end
static NSString *TSPreviewWindowOfSourceRestorationIdentifier = @"source", *TSPreviewWindowRestorationIdentifier = @"pdf", *TSPreviewRestorationInOneWindowKey = @"k";
static NSURL *kept;
static NSURL *TSPreviewRestorationURL(NSCoder *state) { return kept; }
static void TSRestorePreviewOfSource(NSURL *url, NSInteger tries, void (^done)(NSWindow *, NSError *)) { abort(); }
@interface TSPreviewWindow : NSObject
@end
@implementation TSPreviewWindow
RESTORE
@end

static NSFileManager *files;
static NSString *Text(NSString *path) { return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL]; }
static void Write(NSString *path, NSString *text)
{
    [files createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![text writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL]) abort();
}
static NSUInteger Count(NSString *folder)
{ NSUInteger n = 0; for (NSString *p in [files enumeratorAtPath:folder]) { BOOL d; if ([files fileExistsAtPath:[folder stringByAppendingPathComponent:p] isDirectory:&d] && !d) n++; } return n; }
static TSDocumentController *documents;
static NSString *Open(NSString *path) { documents.lastOpened = nil; [[HelpDocuments new] displayFile:path]; return documents.lastOpened.path; }
static NSString *Restore(NSString *path)
{
    kept = [NSURL fileURLWithPath:path]; documents.lastOpened = nil;
    [TSPreviewWindow restoreWindowWithIdentifier:@"pdf" state:nil completionHandler:^(NSWindow *w, NSError *e) {}];
    [documents.documents removeAllObjects];
    return documents.lastOpened.path;
}

int main(void)
{ @autoreleasepool {
    files = NSFileManager.defaultManager;
    NSString *home = @(getenv("TEST_HOME")).stringByResolvingSymlinksInPath, *resources = NSBundle.mainBundle.resourcePath.stringByResolvingSymlinksInPath;
    NSString *folder = [home stringByAppendingPathComponent:@"Library/Caches/local.test.help-copies/Help"];
    // Nothing outside the home folder of the test is touched.
    if (![TSHelpCopiesFolder().path isEqualToString:folder]) { fprintf(stderr, "not the test's folder: %s\n", TSHelpCopiesFolder().path.UTF8String); return 2; }
    documents = TSDocumentController.sharedDocumentController;
    NSString *manual = [resources stringByAppendingPathComponent:@"Base.lproj/Manual.pdf"], *copy = [folder stringByAppendingPathComponent:@"Base.lproj/Manual.pdf"];
    NSString *french = [resources stringByAppendingPathComponent:@"fr.lproj/Manual.pdf"], *course = [resources stringByAppendingPathComponent:@"Gratzer/ShortCourse.pdf"];

    // Opened, opened again, and opened after the window closed.
    CHECK([Open(manual) isEqualToString:copy] && [Text(copy) isEqualToString:@"manual 1"], "the copy is opened");
    CHECK(documents.listed, "the next document is listed among the recent ones again");
    TSDocument *shown = documents.documents.firstObject;
    CHECK(Open(manual) == nil && shown.pdfKitWindow.fronts == 1 && documents.documents.count == 1, "a PDF shown already comes to the front");
    [files removeItemAtPath:copy error:NULL];
    CHECK(Open(manual) == nil && shown.pdfKitWindow.fronts == 2 && [files fileExistsAtPath:copy], "also when its copy was deleted, which is made again");
    [documents.documents removeAllObjects];
    NSNumber *inode = [files attributesOfItemAtPath:copy error:NULL][NSFileSystemFileNumber];
    for (int i = 0; i < 5; i++) { CHECK([Open(manual) isEqualToString:copy], "the same copy each time"); [documents.documents removeAllObjects]; }
    CHECK(Count(folder) == 1, "one copy, however often it is opened");
    CHECK([[files attributesOfItemAtPath:copy error:NULL][NSFileSystemFileNumber] isEqual:inode], "a copy that is the same is left alone");

    // Moved out of the window with the icon: the document follows its file.
    Open(manual);
    NSString *moved = [home stringByAppendingPathComponent:@"Desktop/Manual.pdf"];
    [files createDirectoryAtPath:moved.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    CHECK([files moveItemAtPath:copy toPath:moved error:NULL], "the copy moves");
    documents.documents.firstObject.fileURL = [NSURL fileURLWithPath:moved];
    CHECK([Text(manual) isEqualToString:@"manual 1"], "the PDF inside the application stays");
    CHECK([Open(manual) isEqualToString:copy] && Count(folder) == 1 && [files fileExistsAtPath:moved], "the next one is made at the same place");
    [documents.documents removeAllObjects];

    // Another version of the application, or a damaged copy.
    Write(manual, @"manual 2");
    CHECK([Text(Open(manual)) isEqualToString:@"manual 2"], "a copy of another version is replaced");
    [documents.documents removeAllObjects];
    Write(copy, @"man");
    CHECK([Text(Open(manual)) isEqualToString:@"manual 2"] && Count(folder) == 1, "a damaged copy is replaced");
    [documents.documents removeAllObjects];

    CHECK([Text(Open(french)) isEqualToString:@"manuel"] && [Text(Open(course)) isEqualToString:@"course"] && [Text(copy) isEqualToString:@"manual 2"], "each PDF has its own copy");
    [documents.documents removeAllObjects];

    // A link at the place, to the PDF inside the application.
    [files removeItemAtPath:copy error:NULL]; [files createSymbolicLinkAtPath:copy withDestinationPath:manual error:NULL];
    Open(manual); [documents.documents removeAllObjects];
    CHECK([[files attributesOfItemAtPath:copy error:NULL].fileType isEqual:NSFileTypeRegular] && [Text(manual) isEqualToString:@"manual 2"], "a link is replaced by a copy");

    // Kept at the last quit.
    CHECK([Restore(copy) isEqualToString:copy], "the copy is restored");
    CHECK([Restore(manual) isEqualToString:copy], "the PDF inside the application, kept by an earlier version, is restored as its copy");
    [files removeItemAtPath:folder error:NULL];
    CHECK([Restore(copy) isEqualToString:copy] && [Text(copy) isEqualToString:@"manual 2"], "a copy that is gone is made again");
    Write(manual, @"manual 3");
    CHECK([Text(Restore(copy)) isEqualToString:@"manual 3"], "the copy of an earlier version is brought up to date");
    CHECK([Restore(moved) isEqualToString:moved], "another file is restored as it is");

    // No room for a copy.
    [files removeItemAtPath:folder error:NULL]; Write(folder, @"a file in the way");
    CHECK([Open(manual) isEqualToString:manual], "without a copy, the PDF is opened all the same");
    [files removeItemAtPath:folder error:NULL];
    CHECK(Open(manual) == nil && documents.documents.count == 1 && documents.documents.firstObject.pdfKitWindow.fronts == 1, "the PDF opened without a copy comes to the front once there is room");
    [documents.documents removeAllObjects]; [files removeItemAtPath:folder error:NULL]; Write(folder, @"a file in the way");
    CHECK([Restore(copy).stringByResolvingSymlinksInPath isEqualToString:manual] && [Restore(manual).stringByResolvingSymlinksInPath isEqualToString:manual], "nor is a window lost at a relaunch without room");
    [files removeItemAtPath:folder error:NULL];
    [files createDirectoryAtPath:[copy stringByAppendingPathComponent:@"x"] withIntermediateDirectories:YES attributes:nil error:NULL];
    CHECK([Open(manual) isEqualToString:manual] && [files contentsOfDirectoryAtPath:copy.stringByDeletingLastPathComponent error:NULL].count == 1, "nothing is left of a copy that failed");
    [documents.documents removeAllObjects]; [files removeItemAtPath:folder error:NULL];

    // A folder of the copies that is a link, to files of the user or to those inside the application.
    NSString *outside = [home stringByAppendingPathComponent:@"Outside"], *own = [outside stringByAppendingPathComponent:@"Manual.pdf"];
    Write(own, @"the user's");
    [files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *target in @[outside, manual.stringByDeletingLastPathComponent]) {
        [files createSymbolicLinkAtPath:copy.stringByDeletingLastPathComponent withDestinationPath:target error:NULL];
        CHECK([Open(manual) isEqualToString:manual] && [Text(own) isEqualToString:@"the user's"] && [Text(manual) isEqualToString:@"manual 3"], "a folder that is a link is not used");
        [documents.documents removeAllObjects]; [files removeItemAtPath:copy.stringByDeletingLastPathComponent error:NULL];
    }
    [files removeItemAtPath:folder error:NULL];
    [files createSymbolicLinkAtPath:folder withDestinationPath:outside error:NULL];
    NSString *same = [outside stringByAppendingPathComponent:@"Base.lproj/Manual.pdf"]; Write(same, @"the user's");
    CHECK([Open(french) isEqualToString:french] && ![files fileExistsAtPath:[outside stringByAppendingPathComponent:@"fr.lproj"]], "nothing is made where the link leads");
    [documents.documents removeAllObjects];
    CHECK([Restore(same) isEqualToString:same] && [Text(same) isEqualToString:@"the user's"], "a PDF of the user there is restored as it is");
    [files setAttributes:@{NSFilePosixPermissions: @0} ofItemAtPath:same.stringByDeletingLastPathComponent error:NULL];
    CHECK([Restore(copy) isEqualToString:copy], "nor is another one restored in place of one that cannot be read");
    [files setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:same.stringByDeletingLastPathComponent error:NULL];
    [files removeItemAtPath:folder error:NULL];
    for (NSString *target in @[[home stringByAppendingPathComponent:@"Gone"], own]) {
        [files createSymbolicLinkAtPath:folder withDestinationPath:target error:NULL];
        CHECK([Restore(copy).stringByResolvingSymlinksInPath isEqualToString:manual], "where the link leads nowhere, or to a file, the PDF inside the application is restored");
        [files removeItemAtPath:folder error:NULL];
    }

    // Shown already, when the copy can no longer be brought up to date.
    Open(manual); shown = documents.documents.firstObject; Write(copy, @"old");
    [files setAttributes:@{NSFilePosixPermissions: @0555} ofItemAtPath:copy.stringByDeletingLastPathComponent error:NULL];
    CHECK(Open(manual) == nil && shown.pdfKitWindow.fronts == 1, "a copy shown already comes to the front all the same");
    [files setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:copy.stringByDeletingLastPathComponent error:NULL];
    [documents.documents removeAllObjects]; [files removeItemAtPath:folder error:NULL];

    // Restored as they are: a link of the user to the PDF, and an image.
    NSString *ownLink = [home stringByAppendingPathComponent:@"Own.pdf"], *image = [resources stringByAppendingPathComponent:@"icon.png"];
    [files createSymbolicLinkAtPath:ownLink withDestinationPath:manual error:NULL]; Write(image, @"image");
    CHECK([Restore(ownLink) isEqualToString:ownLink] && [Restore(image) isEqualToString:image] && ![files fileExistsAtPath:folder], "other files are restored as they are");

    // Where annotations and combined spreads are saved.
    NSString *papers = [home stringByAppendingPathComponent:@"Documents"];
    [files createDirectoryAtPath:papers withIntermediateDirectories:YES attributes:nil error:NULL];
    Open(manual);
    TSDocument *d = documents.documents.firstObject;
    CHECK([d.annotationDefaultDirectory.path isEqualToString:papers], "the annotations of a copy go to the document folder");
    d.spreadCombineOriginFolder = [NSURL fileURLWithPath:copy.stringByDeletingLastPathComponent isDirectory:YES];
    CHECK([d.spreadCombineSaveFolder.path isEqualToString:papers], "the combined spreads of a copy too");
    d.previewPDFPath = manual;
    CHECK([d.annotationDefaultDirectory.path isEqualToString:papers], "and those of the PDF inside the application");
    d.previewPDFPath = moved; d.spreadCombineOriginFolder = [NSURL fileURLWithPath:moved.stringByDeletingLastPathComponent isDirectory:YES];
    CHECK([d.annotationDefaultDirectory.path isEqualToString:moved.stringByDeletingLastPathComponent]
          && [d.spreadCombineSaveFolder.path isEqualToString:moved.stringByDeletingLastPathComponent], "other PDFs keep their folder");
    NSString *link = [home stringByAppendingPathComponent:@"Inside"], *fileLink = [home stringByAppendingPathComponent:@"Link.pdf"];
    [files createSymbolicLinkAtPath:link withDestinationPath:resources error:NULL];
    [files createSymbolicLinkAtPath:fileLink withDestinationPath:manual error:NULL];
    NSString *deepLink = [home stringByAppendingPathComponent:@"Deep"];
    [files createSymbolicLinkAtPath:deepLink withDestinationPath:manual.stringByDeletingLastPathComponent error:NULL];
    NSString *application = NSBundle.mainBundle.bundlePath.stringByResolvingSymlinksInPath;
    NSArray<NSString *> *refused = @[manual, [resources stringByAppendingPathComponent:@"Base.lproj/New.pdf"], [application stringByAppendingPathComponent:@"New.pdf"],
        copy, [folder stringByAppendingPathComponent:@"New.pdf"], [link stringByAppendingPathComponent:@"New.pdf"], fileLink,
        [deepLink stringByAppendingPathComponent:@"../New.pdf"]];
    for (NSString *path in refused) {
        NSURL *url = [NSURL fileURLWithPath:path];
        d.isSpreadCombineResult = NO;
        if (![d annotationRefusesURL:url] || ![d spreadCombineRefusesURL:url]) { fprintf(stderr, "FAIL: saved to %s\n", path.UTF8String); failures++; }
    }
    for (NSString *path in @[[papers stringByAppendingPathComponent:@"Manual-Annotated.pdf"], moved, [application stringByAppendingString:@".pdf"],
                             [home stringByAppendingPathComponent:@"Library/Caches/local.test.help-copies/Help.pdf"]]) {
        NSURL *url = [NSURL fileURLWithPath:path];
        if ([d annotationRefusesURL:url] || [d spreadCombineRefusesURL:url]) { fprintf(stderr, "FAIL: not saved to %s\n", path.UTF8String); failures++; }
    }
    CHECK(TSAnnotationExistingFolder([NSURL fileURLWithPath:resources isDirectory:YES]) == nil && TSAnnotationExistingFolder([NSURL fileURLWithPath:application isDirectory:YES]) == nil, "the last folder is not one inside the application");
    CHECK(TSAnnotationExistingFolder([NSURL fileURLWithPath:papers isDirectory:YES]) != nil, "another last folder is kept");
    if (failures == 0) puts("PASS");
    return failures != 0;
} }
'''

def program(mutation=None):
    text = PROGRAM.replace('COPIES', copies.replace('#import "TSHelpCopies.h"\n', '#import "TSHelpCopies.h"\n')).replace('EXISTING', existing)
    text = text.replace('DOCUMENT\n', '\n'.join(document) + '\n').replace('DISPLAY\n', display + '\n').replace('RESTORE\n', restore + '\n')
    if mutation:
        old, new = MUTATIONS[mutation]
        assert text.count(old) == 1, (mutation, text.count(old))
        text = text.replace(old, new)
    return text

def run(mutation=None):
    with tempfile.TemporaryDirectory(prefix='texshop-help-copies-') as name:
        work = Path(name).resolve()
        contents, home = work / 'Test.app/Contents', work / 'home'
        (contents / 'MacOS').mkdir(parents=True); home.mkdir()
        for path, text in (('Base.lproj/Manual.pdf', 'manual 1'), ('fr.lproj/Manual.pdf', 'manuel'), ('Gratzer/ShortCourse.pdf', 'course')):
            file = contents / 'Resources' / path
            file.parent.mkdir(parents=True, exist_ok=True); file.write_text(text)
        (contents / 'Info.plist').write_text('<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key>'
            '<string>local.test.help-copies</string><key>CFBundleExecutable</key><string>test</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>')
        source = work / 'test.m'
        source.write_text(program(mutation), encoding='utf-8')
        if mutation is None:
            verify_embedded(source.read_text(encoding='utf-8'), [('TSHelpCopies.m', copies, copies), ('displayFile:', helps, display),
                ('TSAnnotationExistingFolder', guard, existing), ('restoreWindowWithIdentifier:', window, restore)]
                + [(m.split('{')[0].strip(), guard if m in guard else spread, m) for m in document])
        built = subprocess.run(['clang', '-fobjc-arc', '-Wno-deprecated-declarations', *include_args(root), '-I', str(root / 'Tests'), '-framework', 'Cocoa',
                                str(source), '-o', str(contents / 'MacOS/test')], capture_output=True, text=True)
        if built.returncode:
            return 'build', built.stderr
        done = subprocess.run([str(contents / 'MacOS/test')], capture_output=True, text=True, timeout=60,
                              env={**os.environ, 'HOME': str(home), 'CFFIXED_USER_HOME': str(home), 'TEST_HOME': str(home)})
        return ('pass' if done.returncode == 0 else 'fail' if done.returncode == 1 else 'crash'), done.stdout + done.stderr

outcome, output = run()
print(output, end='')
if outcome != 'pass':
    sys.exit(f'FAILED: {outcome}')
if '--mutations' in sys.argv:
    with ThreadPoolExecutor(3) as pool:
        results = list(pool.map(run, MUTATIONS))
    missed = [n for n, (o, _) in zip(MUTATIONS, results) if o != 'fail']
    for n, (o, text) in zip(MUTATIONS, results):
        print(f'{n}: {"detected" if o == "fail" else "NOT DETECTED (" + o + ")"}', '' if o == 'fail' else text[:400])
    sys.exit(bool(missed))
