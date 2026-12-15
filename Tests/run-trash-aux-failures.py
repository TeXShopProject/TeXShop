#!/usr/bin/env python3
"""Trash Aux Files reports the files it could not move to the Trash, each with the reason macOS gave
(Issue #105). A file in a folder without a Trash is removed instead, one that is gone already is not
reported, and the originals of Illustrator files shown as PDFs stay without a report."""
from pathlib import Path
import subprocess, sys, tempfile
from mutation_outcome import broken, not_made, probe_check_failed, replace_counted, require_failed_check

root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='utf-8')

def function(signature):
    start = source.index(signature)
    end = source.index('\n}\n', start) + 3
    return source[start:end]

functions = (function('static BOOL TSTrashAuxItemIsGone(') + function('static NSError *TSTrashAuxUnknownError(')
             + function('static NSArray<NSDictionary *> *TSTrashAuxFiles(') + function('static NSString *TSTrashAuxShownName(')) + function('static NSAlert *TSTrashAuxFailureAlert(')
trash = function('- (BOOL)trashAUX\n{')
mutation = sys.argv[1] if len(sys.argv) > 1 else ''
if mutation == 'silent':
    # The failures are collected but nobody is told.
    trash = replace_counted(trash, '    if (failures.count) {', '    if (failures.count && NO) {', mutation)
elif mutation == 'gone-reported':
    functions = replace_counted(functions, '        if ([manager attributesOfItemAtPath: file error: &lookError] == nil && TSTrashAuxItemIsGone(lookError))\n            continue;\n', '', mutation)
elif mutation == 'link-followed':
    # Whether the item is there is asked through the link, as fileExistsAtPath: does.
    functions = replace_counted(functions, '[manager attributesOfItemAtPath: file error: &lookError] == nil && TSTrashAuxItemIsGone(lookError)', '! [manager fileExistsAtPath: file]', mutation)
elif mutation == 'unlisted-dropped':
    trash = replace_counted(trash, '    failures = [unlisted arrayByAddingObjectsFromArray: failures];\n', '', mutation)
elif mutation == 'folder-unmarked':
    functions = replace_counted(functions, '[name stringByAppendingString: @"/"], reason]', 'name, reason]', mutation)
elif mutation == 'folder-as-file':
    # A folder that could not be listed reads like a file that was not trashed.
    functions = replace_counted(functions, '        NSString *line = isFolder\n', '        NSString *line = NO\n', mutation)
elif mutation == 'links-unresolved':
    functions = replace_counted(functions, '    name = below(resolved, folder.stringByResolvingSymlinksInPath);\n', '    name = nil;\n', mutation)
elif mutation == 'own-folder-path':
    functions = replace_counted(functions, '        return folder.lastPathComponent;\n', '        return path.stringByAbbreviatingWithTildeInPath;\n', mutation)
elif mutation == 'files-heading':
    functions = replace_counted(functions, '@"Trash Aux Files could not finish."', '@"Not every auxiliary file could be moved to the Trash."', mutation)
elif mutation == 'one-line-break':
    functions = replace_counted(functions, '        line = [[line componentsSeparatedByCharactersInSet: NSCharacterSet.newlineCharacterSet] componentsJoinedByString: @" "];\n', '', mutation)
elif mutation == 'no-unknown-reason':
    functions = replace_counted(functions, '@"error": error ?: TSTrashAuxUnknownError()', '@"error": error ?: [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileWriteUnknownError userInfo: nil]', mutation)
elif mutation == 'no-remove':
    functions = replace_counted(functions, '            if ([manager removeItemAtPath: file error: &removeError])\n                continue;\n', '', mutation)
elif mutation == 'protect-once':
    functions = replace_counted(functions, '            if (protects(file))\n                continue;\n            NSError *removeError', '            NSError *removeError', mutation)
elif mutation == 'no-reason':
    functions = replace_counted(functions, ': [NSString stringWithFormat: @"%@: %@", name, reason];', ': name;', mutation)
elif mutation == 'name-twice':
    functions = replace_counted(functions, 'NSString *reason = error.localizedFailureReason ?: error.localizedDescription;', 'NSString *reason = error.localizedDescription;', mutation)
elif mutation:
    not_made(mutation, 'no such mutation')

# trashAUX hands its list to TSTrashAuxFiles and shows the alert when something is left.
wired = ('TSTrashAuxFiles(pathsToBeMoved, NSFileManager.defaultManager' in trash
         and 'if (failures.count) {' in trash and 'TSTrashAuxFailureAlert(failures, path)' in trash
         and 'trashItemAtURL' not in trash
         # Both listings of the folder tell the folders they cannot read, and those come first in the alert.
         and trash.count('errorHandler: unreadable]') == 2
         and '[unlisted addObject: @{@"path": url.path ?: url.absoluteString ?: @"", @"error": error ?: TSTrashAuxUnknownError(), @"folder": @YES}];' in trash
         and '    failures = [unlisted arrayByAddingObjectsFromArray: failures];\n    if (failures.count) {' in trash)

program = r'''
#import <Cocoa/Cocoa.h>
// A file manager that trashes from a table: the outcome of each name, and what is left afterwards.
@interface FakeManager : NSFileManager
@property (strong) NSMutableSet<NSString *> *present;
@property (strong) NSDictionary<NSString *, NSNumber *> *trashErrors; // name -> NSError code
@property (strong) NSMutableArray<NSString *> *removed;
@end
@implementation FakeManager
- (BOOL)trashItemAtURL:(NSURL *)url resultingItemURL:(NSURL **)out error:(NSError **)error
{
    NSNumber *code = self.trashErrors[url.path.lastPathComponent];
    if (!code) { [self.present removeObject:url.path]; return YES; }
    if (code.integerValue == -2) return NO; // no error at all
    if (code.integerValue == -1) { [self.present removeObject:url.path]; if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:nil]; return NO; }
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:[NSString stringWithFormat:@"%@ could not be trashed", url.path.lastPathComponent] forKey:NSLocalizedDescriptionKey];
    // A permission error carries a reason, as macOS gives one; the others only a description.
    if (code.integerValue == NSFileWriteNoPermissionError) info[NSLocalizedFailureReasonErrorKey] = @"no permission";
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code.integerValue userInfo:info];
    return NO;
}
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error
{
    [self.removed addObject:path.lastPathComponent]; [self.present removeObject:path]; return YES;
}
// A link whose target is missing is there itself, but fileExistsAtPath: follows it.
- (BOOL)fileExistsAtPath:(NSString *)path { return [self.present containsObject:path] && ![path hasSuffix:@"broken.aux"]; }
- (NSDictionary *)attributesOfItemAtPath:(NSString *)path error:(NSError **)error
{
    if ([self.present containsObject:path]) return @{NSFileType: NSFileTypeRegular};
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:@{NSUnderlyingErrorKey: [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOENT userInfo:nil]}];
    return nil;
}
@end
FUNCTIONS
static int failures;
static void Check(BOOL ok, NSString *label) { if (!ok) { failures++; printf("FAIL %s\n", label.UTF8String); } }
static void FailOnException(NSException *e) { printf("FAIL: an exception was raised: %s\n", e.reason.UTF8String); fflush(stdout); exit(1); }
int main(void) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    Check(WIRED, @"trashAUX trashes through TSTrashAuxFiles and shows the alert when files are left");
    NSString *dir = @"/tmp/doc";
    NSArray *names = @[@"a.aux", @"a.log", @"a.synctex.gz", @"a.toc", @"a.out", @"a.ai.pdf", @"sub/a.fls", @"broken.aux", @"odd\nname.aux", @"quiet.aux"];
    NSMutableArray *paths = [NSMutableArray array];
    for (NSString *n in names) [paths addObject:[dir stringByAppendingPathComponent:n]];
    FakeManager *m = [FakeManager new];
    m.present = [NSMutableSet setWithArray:paths];
    m.removed = [NSMutableArray array];
    // a.log is busy (permission), a.synctex.gz has no Trash, a.toc is gone meanwhile, sub/a.fls is busy too.
    m.trashErrors = @{@"a.log": @(NSFileWriteNoPermissionError), @"a.synctex.gz": @(NSFeatureUnsupportedError),
                      @"a.toc": @(-1), @"a.fls": @(NSFileWriteUnknownError), @"broken.aux": @(NSFileWriteNoPermissionError),
                      @"odd\nname.aux": @(NSFileWriteNoPermissionError), @"quiet.aux": @(-2)};
    __block NSInteger asked = 0;
    NSArray *left = TSTrashAuxFiles(paths, m, ^BOOL(NSString *file) {
        if ([file hasSuffix:@"a.ai.pdf"]) return YES;
        // a.synctex.gz becomes protected after the first look: it is not removed for good.
        if ([file hasSuffix:@"a.synctex.gz"]) return asked++ > 0;
        return NO; });
    NSMutableArray *leftNames = [NSMutableArray array];
    for (NSDictionary *f in left) [leftNames addObject:[f[@"path"] substringFromIndex:dir.length + 1]];
    Check([leftNames isEqualToArray:@[@"a.log", @"sub/a.fls", @"broken.aux", @"odd\nname.aux", @"quiet.aux"]], [NSString stringWithFormat:@"files left are reported, gone and protected ones are not: %@", leftNames]);
    Check(m.removed.count == 0, @"a file that became protected is not removed for good");
    Check([m.present containsObject:@"/tmp/doc/a.ai.pdf"], @"a protected file is not touched");
    // Without the late protection the file in a folder without a Trash is removed for good.
    m.present = [NSMutableSet setWithArray:paths]; m.removed = [NSMutableArray array]; asked = 0;
    left = TSTrashAuxFiles(paths, m, ^BOOL(NSString *file) { return [file hasSuffix:@"a.ai.pdf"]; });
    Check([m.removed isEqualToArray:@[@"a.synctex.gz"]], @"a file in a folder without a Trash is removed");
    Check(left.count == 5, @"the removed file is not reported");
    NSAlert *alert = TSTrashAuxFailureAlert(left, dir);
    Check([alert.informativeText isEqualToString:@"a.log: no permission\nsub/a.fls: a.fls could not be trashed\nbroken.aux: no permission\nodd name.aux: no permission\nquiet.aux: The reason is not known."], [NSString stringWithFormat:@"the alert names each file with its reason: %@", alert.informativeText]);
    // The heading speaks of the command, so that it holds for files left and for folders not looked into alike.
    Check([alert.messageText isEqualToString:@"Trash Aux Files could not finish."] && alert.buttons.count == 1, [NSString stringWithFormat:@"the alert has the heading of the command and one button: %@", alert.messageText]);
    // A folder that could not be listed is marked as a folder.
    NSAlert *folders = TSTrashAuxFailureAlert(@[@{@"path": @"/tmp/doc/sub", @"error": [NSError errorWithDomain:NSCocoaErrorDomain code:257 userInfo:@{NSLocalizedFailureReasonErrorKey: @"no permission"}], @"folder": @YES}], dir);
    Check([folders.messageText isEqualToString:alert.messageText], @"a folder alone gets the same heading");
    Check([folders.informativeText isEqualToString:@"sub/: could not look inside. no permission"], [NSString stringWithFormat:@"an unlisted folder ends with a slash and says it could not be looked into: %@", folders.informativeText]);
    // The document's folder reached through a link, and macOS giving the resolved path of a folder below it.
    NSString *top = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    NSString *real = [top stringByAppendingPathComponent:@"real"], *link = [top stringByAppendingPathComponent:@"link"];
    [[NSFileManager defaultManager] createDirectoryAtPath:[real stringByAppendingPathComponent:@"doc/first/locked"] withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSFileManager defaultManager] createDirectoryAtPath:[real stringByAppendingPathComponent:@"doc/second/locked"] withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSFileManager defaultManager] createSymbolicLinkAtPath:link withDestinationPath:real error:nil];
    NSString *docFolder = [link stringByAppendingPathComponent:@"doc"];
    NSError *denied = [NSError errorWithDomain:NSCocoaErrorDomain code:257 userInfo:@{NSLocalizedFailureReasonErrorKey: @"no permission"}];
    NSArray *twins = @[@{@"path": [real stringByAppendingPathComponent:@"doc/first/locked"], @"error": denied, @"folder": @YES},
                       @{@"path": [real stringByAppendingPathComponent:@"doc/second/locked"], @"error": denied, @"folder": @YES},
                       @{@"path": [real stringByAppendingPathComponent:@"doc"], @"error": denied, @"folder": @YES},
                       @{@"path": [real stringByAppendingPathComponent:@"doc/a.aux"], @"error": denied}];
    NSString *shown = TSTrashAuxFailureAlert(twins, docFolder).informativeText;
    Check([shown isEqualToString:@"first/locked/: could not look inside. no permission\nsecond/locked/: could not look inside. no permission\ndoc/: could not look inside. no permission\na.aux: no permission"],
          [NSString stringWithFormat:@"folders reached through a link keep their place below the document's folder: %@", shown]);
    [[NSFileManager defaultManager] removeItemAtPath:top error:nil];
    // A long list is cut after ten files.
    NSMutableArray *many = [NSMutableArray array];
    for (int i = 0; i < 13; i++) [many addObject:@{@"path": [NSString stringWithFormat:@"/tmp/doc/f%d.aux", i], @"error": [NSError errorWithDomain:NSCocoaErrorDomain code:1 userInfo:nil]}];
    NSArray *lines = [TSTrashAuxFailureAlert(many, dir).informativeText componentsSeparatedByString:@"\n"];
    Check(lines.count == 11 && [lines.lastObject isEqualToString:@"And 3 more."], [NSString stringWithFormat:@"a long list ends with how many more: %@", lines.lastObject]);
    return failures ? 1 : 0;
} }
'''.replace('FUNCTIONS', functions).replace('WIRED', '1' if wired else '0')

with tempfile.TemporaryDirectory(prefix='texshop-trash-aux-failures-') as tmp:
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
        print('PASS: Trash Aux Files reports the files left with their reasons, removes files in folders without a Trash, skips gone and protected files, and cuts long lists')
