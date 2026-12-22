#!/usr/bin/env python3
"""Help > Show Help for Package says why texdoc showed nothing.

Three cases: the folder of the TeX engines has no texdoc that can run; texdoc ran but failed (any status
other than 0 and 3, or a signal); texdoc found no documentation (status 3). In the last case the alert
names the TeX installation (kpsewhich -var-value SELFAUTOPARENT of the same folder) and the doc folders
of its TEXDOCS path, since another TeX installation on the Mac may have the documentation, and says where
the folder of the TeX engines is set. texdoc runs with the TeX folders first on its PATH, so its texlua is the
one of the same installation. A probe compiled against Sources/App/TSTexdocReport.h runs a stand-in
kpsewhich in a temporary folder; no window is shown. With --mutation NAME the harness runs mutated sources
and must fail; --mutations runs them all."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
from mutation_outcome import broken, not_made, report

root = Path(__file__).resolve().parents[1]
HEADER = 'Sources/App/TSTexdocReport.h'
SOURCE = 'Sources/App/HelpDocuments.m'
MUTATIONS = {
    # Status 3 is reported as a failure of texdoc, without the folders searched.
    'not-found-as-failure': (HEADER, 'static const int TSTexdocNothingFound = 3;', 'static const int TSTexdocNothingFound = 99;'),
    # The folders are not listed.
    'no-folders': (HEADER, '[[@[set] arrayByAddingObjectsFromArray:existing]', '[[@[set] arrayByAddingObjectsFromArray:@[]]'),
    # The kpathsea marks stay in the listed folders.
    'marks-kept': (HEADER, 'NSString *folder = marked ? [entry substringFromIndex:2] : entry;', 'NSString *folder = entry;'),
    # A folder searched only through its ls-R index is shown like the others.
    'index-unmarked': (HEADER, '    BOOL mixed = indexOnly > 0 && indexOnly < listed.count;', '    BOOL mixed = NO;'),
    # texdoc's whole output is shown again.
    'whole-output': (HEADER, '        output = TSTexdocOutputHead(output);', '        ;'),
    # The first mention of a folder decides whether it is read only through ls-R.
    'first-mention': (HEADER, '        indexOnly[folder] = @((indexOnly[folder] == nil || indexOnly[folder].boolValue) && marked);', '        if (indexOnly[folder] == nil) indexOnly[folder] = @(marked);'),
    # Folders that do not exist are listed as searched.
    'missing-listed': (HEADER, '        if (!existing || [folder[TSTexdocFolderExists] boolValue])', '        if (YES)'),
    # Without kpsewhich the installation is guessed again.
    'guessed': (HEADER, '    *installation = root.length ? root : nil;', '    *installation = root.length ? root : binPath.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;'),
    # texdoc may ask questions again (it reads EOF and ends with status 1).
    'interactive': (SOURCE, 'args = [NSMutableArray arrayWithObject:@"-I"];', 'args = [NSMutableArray array];'),
    # A texdoc that is there but not executable is reported as missing.
    'not-executable-as-missing': (HEADER, '    if (exists)\n        return @[', '    if (NO)\n        return @['),
    # texdoc stopped by signal 3 is taken for "no documentation found".
    'signal-as-not-found': (HEADER, '    if (exited && status == TSTexdocNothingFound) {', '    if (status == TSTexdocNothingFound) {'),
    # texdoc runs with the TeX folder last on its PATH again.
    'path-last': (SOURCE, 'path = TSComposeSearchPath(@[[TSPathSegment folders:TSTeXFolders()], [TSPathSegment inheritedPath:[env objectForKey:@"PATH"]],',
                  'path = TSComposeSearchPath(@[[TSPathSegment inheritedPath:[env objectForKey:@"PATH"]], [TSPathSegment folders:TSTeXFolders()],'),
    # A folder without texdoc does nothing.
    'missing-silent': (SOURCE, '		[self showTexdocAlert:TSTexdocMissingTexts(binPath, binPath.length && [[NSFileManager defaultManager] fileExistsAtPath:enginePath])];\n		return;', '		return;'),
}

PROBE = r'''
#import <Foundation/Foundation.h>
#import "TSTexdocReport.h"
static void show(NSString *name, NSArray<NSString *> *texts)
{
    printf("== %s\n%s\n--\n%s\n", name.UTF8String, texts ? texts[0].UTF8String : "(none)", texts ? texts[1].UTF8String : "");
}
int main(int argc, const char **argv)
{
    @autoreleasepool {
        NSString *bin = @(argv[1]);
        NSString *installation = nil;
        NSArray<NSDictionary *> *folders = nil;
        TSTexdocSearch(bin, NSProcessInfo.processInfo.environment, &installation, &folders);
        printf("installation=%s\n", installation.UTF8String);
        for (NSDictionary *folder in folders) printf("folder=%s index=%d exists=%d\n", [folder[TSTexdocFolderPath] UTF8String], [folder[TSTexdocFolderIndexOnly] boolValue], [folder[TSTexdocFolderExists] boolValue]);
        // No folder exists: all are listed, as not existing.
        NSArray *absent = @[@{TSTexdocFolderPath: @"/no/doc", TSTexdocFolderIndexOnly: @NO, TSTexdocFolderExists: @NO},
                            @{TSTexdocFolderPath: @"/no/dist/doc", TSTexdocFolderIndexOnly: @YES, TSTexdocFolderExists: @NO}];
        show(@"absent", TSTexdocFailureTexts(3, YES, @"nosuchpkg", [bin stringByAppendingPathComponent:@"texdoc"], @"", installation, absent));
        NSArray *allIndexed = @[@{TSTexdocFolderPath: @"/a/doc", TSTexdocFolderIndexOnly: @YES, TSTexdocFolderExists: @YES},
                                @{TSTexdocFolderPath: @"/b/doc", TSTexdocFolderIndexOnly: @YES, TSTexdocFolderExists: @YES}];
        show(@"allindexed", TSTexdocFailureTexts(3, YES, @"nosuchpkg", @"/t/texdoc", @"line one\nline two\nline three\nline four", @"/T", allIndexed));
        NSString *texdoc = [bin stringByAppendingPathComponent:@"texdoc"];
        show(@"found", TSTexdocFailureTexts(0, YES, @"amsmath", texdoc, @"", installation, folders));
        show(@"nothing", TSTexdocFailureTexts(3, YES, @"nosuchpkg", texdoc, @"Sorry, no local documentation found for \"nosuchpkg\".\nYou can try the online version of Texdoc at <https://texdoc.org>.\n", installation, folders));
        show(@"failed", TSTexdocFailureTexts(1, YES, @"amsmath", texdoc, @"module 'texdoclib' not found", nil, nil));
        show(@"signal", TSTexdocFailureTexts(9, NO, @"amsmath", texdoc, @"", nil, nil));
        show(@"signal3", TSTexdocFailureTexts(3, NO, @"amsmath", texdoc, @"", nil, nil));
        show(@"missing", TSTexdocMissingTexts(@"/nowhere/bin", NO));
        show(@"unset", TSTexdocMissingTexts(@"", NO));
        show(@"notexec", TSTexdocMissingTexts(@"/somewhere/bin", YES));
        // A folder without kpsewhich: neither the installation nor the folders are known, and the alert says so.
        NSString *other = nil; NSArray *none = nil;
        TSTexdocSearch(@"/Applications/Other/2025/bin/universal-darwin", @{}, &other, &none);
        printf("fallback=%s folders=%s\n", other ? other.UTF8String : "nil", none ? "list" : "nil");
        show(@"unknown", TSTexdocFailureTexts(3, YES, @"nosuchpkg", @"/Applications/Other/2025/bin/universal-darwin/texdoc", @"", other, none));
    }
    return 0;
}
'''

KPSEWHICH = '''#!/bin/sh
case "$1" in
  -var-value) [ "$2" = SELFAUTOPARENT ] && echo "/Applications/TeXLive/2026" && exit 0 ;;
  --expand-braces=*) echo "$DOCS/home/texmf/doc//:$DOCS/missing/doc//:!!$DOCS/dist/doc//:!!$DOCS/guides//:!!$DOCS/dist/doc//:!!$DOCS/twice//:$DOCS/twice//:$DOCS/again//:!!$DOCS/again//"; exit 0 ;;
esac
exit 1
'''

failures = []


def check(ok, message):
    if not ok:
        failures.append(message)


def run(texts):
    source = texts[SOURCE]
    start = source.index('- (IBAction)displayHelpForPackage:sender')
    body = source[start:source.index('- (void)showTexdocAlert:', start)]
    check('binPath = TSFolderWithProgram(TSTeXFolders(), @"texdoc");' in body and 'path = TSComposeSearchPath(@[[TSPathSegment folders:TSTeXFolders()], [TSPathSegment inheritedPath:[env objectForKey:@"PATH"]],\n'
          '\t                             [TSPathSegment folders:TSFallbackSearchFolders(TSSystemPathFoldersOfThisMac())]]);' in body,
          'texdoc of the first TeX folder that has it; the TeX folders first on its PATH in the order written, then the inherited PATH, then the fallback places (#119)')
    check('[self showTexdocAlert:TSTexdocMissingTexts(binPath, binPath.length && [[NSFileManager defaultManager] fileExistsAtPath:enginePath])];\n\t\treturn;' in body and 'isExecutableFileAtPath:enginePath' in body,
          'a folder without a texdoc that can run says so')
    check('args = [NSMutableArray arrayWithObject:@"-I"];' in body and 'setStandardInput:[NSFileHandle fileHandleWithNullDevice]' in body,
          'texdoc runs without interaction and without a terminal to read')
    check('TSTexdocFailureTexts(status, exited, packageString, enginePath, output, installation, folders)' in body,
          'the end of texdoc is reported')
    check('launchAndReturnError:&launchError' in body and 'launchError.localizedDescription' in body,
          'a texdoc that cannot be started says why')
    with tempfile.TemporaryDirectory(prefix='texdoc-report-') as tmp:
        tmp = Path(tmp)
        (tmp / 'Sources').mkdir()
        (tmp / 'Sources/TSTexdocReport.h').write_text(texts[HEADER])
        bin_dir = tmp / 'TeXLive/bin/universal-darwin'
        bin_dir.mkdir(parents=True)
        docs = str(tmp / 'docs')
        for folder in ('home/texmf/doc', 'dist/doc', 'guides', 'twice', 'again'):
            (tmp / 'docs' / folder).mkdir(parents=True)
        (bin_dir / 'kpsewhich').write_text(KPSEWHICH)
        os.chmod(bin_dir / 'kpsewhich', 0o755)
        (tmp / 'probe.m').write_text(PROBE)
        built = subprocess.run(['clang', '-fobjc-arc', '-framework', 'Foundation', '-I', str(tmp / 'Sources'), str(tmp / 'probe.m'), '-o', str(tmp / 'probe')],
                               capture_output=True, text=True)
        if built.returncode:
            broken('the probe did not compile: ' + built.stderr[-2000:])
        ran = subprocess.run([str(tmp / 'probe'), str(bin_dir)], capture_output=True, text=True, timeout=60,
                             env={**os.environ, 'HOME': str(tmp), 'CFFIXED_USER_HOME': str(tmp), 'TMPDIR': str(tmp) + '/', 'DOCS': docs})
        # The probe only prints what the helpers give; the checks below judge it. A probe that ends badly
        # has given nothing to check.
        if ran.returncode:
            broken(f'the probe ended with status {ran.returncode}: {ran.stderr[-500:]}')
        if not ran.stdout.startswith('installation='):
            broken(f'the probe printed nothing to check: {ran.stdout[:200]!r} {ran.stderr[-500:]!r}')
        out = ran.stdout
    sections = {}
    for chunk in out.split('== ')[1:]:
        name, rest = chunk.split('\n', 1)
        message, _, details = rest.partition('\n--\n')
        sections[name] = (message, details.strip())
    head = out.split('== ')[0]
    check('installation=/Applications/TeXLive/2026' in head, 'the installation is the SELFAUTOPARENT of kpsewhich: ' + head)
    folders = [line[7:] for line in head.splitlines() if line.startswith('folder=')]
    check(folders == [f'{docs}/home/texmf/doc index=0 exists=1', f'{docs}/missing/doc index=0 exists=0', f'{docs}/dist/doc index=1 exists=1', f'{docs}/guides index=1 exists=1',
                       f'{docs}/twice index=0 exists=1', f'{docs}/again index=0 exists=1'],
          f'the roots of TEXDOCS, without !! and //, once each, also not named doc, with their marks; a folder also named without !! (in either order) is searched normally: {folders}')
    message, details = sections.get('absent', ('', ''))
    check('None of the folders that texdoc of the TeX installation in /Applications/TeXLive/2026 is set to search exists:\n/no/doc\n/no/dist/doc *\n* In this folder, only the files listed in its ls-R index are searched.' in details,
          f'when no folder exists, the alert says so and lists them: {details!r}')
    check('fallback=nil folders=nil' in out, 'without kpsewhich neither the installation nor the folders are guessed')
    message, details = sections.get('unknown', ('', ''))
    check(message == 'No documentation was found for “nosuchpkg”.' and 'The folders that /Applications/Other/2025/bin/universal-darwin/texdoc searched could not be determined.' in details,
          f'unknown folders are said to be unknown, naming texdoc: {details!r}')
    message, details = sections.get('notexec', ('', ''))
    check(message == 'texdoc cannot be run.' and '/somewhere/bin/texdoc is not executable.' in details, f'not executable: {message!r} {details!r}')
    check(sections.get('found', ('',))[0] == '(none)', 'nothing is said when texdoc showed the documentation')
    message, details = sections.get('nothing', ('', ''))
    check(message == 'No documentation was found for “nosuchpkg”.', f'status 3: {message!r}')
    check(f'texdoc of the TeX installation in /Applications/TeXLive/2026 is set to search these folders:\n{docs}/home/texmf/doc\n{docs}/dist/doc *\n{docs}/guides *\n{docs}/twice\n{docs}/again\n* In this folder, only the files listed in its ls-R index are searched.\n\n' in details,
          f'status 3 names the installation and the folders: {details!r}')
    check('Another TeX installation on this Mac may have it.' in details and '› typesetting › group.typesetting.3.title › catalog.typesetting.3.0.title' in details,
          f'status 3 says where the TeX installation is chosen: {details!r}')
    check('https://texdoc.org' in details, 'texdoc\'s own hint is kept')
    message, details = sections.get('allindexed', ('', ''))
    check(details.startswith('texdoc of the TeX installation in /T is set to search these folders:\n/a/doc\n/b/doc\nIn these folders, only the files listed in their ls-R index are searched.') and '*' not in details,
          f'when all folders are read through ls-R, one sentence says so, without marks: {details!r}')
    check(details.endswith('line one\nline two'), f'only the first two lines of texdoc are shown when it found nothing: {details!r}')
    for name, status in (('failed', '1'), ('signal', '9'), ('signal3', '3')):
        message, details = sections.get(name, ('', ''))
        check(message == 'texdoc could not show the documentation for “amsmath”.', f'{name}: {message!r}')
        check(f'ended with status {status}.' in details and '/texdoc' in details, f'{name} names texdoc and its status: {details!r}')
    check("module 'texdoclib' not found" in sections.get('failed', ('', ''))[1], 'the output of a failing texdoc is shown')
    for name, folder in (('missing', '/nowhere/bin'), ('unset', '—')):
        message, details = sections.get(name, ('', ''))
        check(message == 'texdoc was not found.' and f'There is no texdoc in {folder}, the folder set in Settings ›' in details,
              f'{name}: {message!r} {details!r}')


def main():
    args = sys.argv[1:]
    if args == ['--mutations']:
        bad = [name for name in MUTATIONS
               if not report(name, subprocess.run([sys.executable, __file__, '--mutation', name], capture_output=True, text=True))]
        sys.exit(1 if bad else 0)
    texts = {path: (root / path).read_text(encoding='utf-8') for path in (HEADER, SOURCE)}
    if args[:1] == ['--mutation']:
        path, old, new = MUTATIONS[args[1]]
        if texts[path].count(old) != 1:
            not_made(args[1], f'{texts[path].count(old)} places for the text to change in {path}')
        texts[path] = texts[path].replace(old, new)
    run(texts)
    if failures:
        for f in failures:
            print('FAIL:', f)
        sys.exit(1)
    print('PASS: Show Help for Package says when texdoc is missing, fails, or finds nothing, naming the TeX installation and its doc folders')


if __name__ == '__main__':
    main()
