#!/usr/bin/env python3
"""The TeX and Ghostscript settings may list several folders separated by ':' (#119).

1. The scripts that macros run (Resources/TeXShop/bin: altpdflatexc, csv2latex, pdfselectc) read the
   settings with the same setting_folders function: split at ':', "~" and "~/..." expanded, empty and
   relative folders left out, in the order written. The function is run with a stand-in for
   `defaults read`, so that no defaults domain is read or written.
2. The ConTeXt sync (Sources/Sync/TSDocument-SyncConTeXt.m) passes the first TeX folder that has mtxrun,
   and leaves the PATH of the document as it is; with "% !TEX useAlternatePath" the Second TeX Engines
   folder is passed and put in front of the PATH. The production method is compiled with stand-ins.
3. The sync scripts run mtxrun from the folder they are given and keep the PATH TeXShop gives them;
   altpdflatex and altpdftex run TeX and dvips by name from that PATH, each from the first folder that
   has it, and add no folder of their own before the distiller.
No window is shown. With a mutation name as the argument the harness must fail; --mutations runs them all.
"""
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile

from production_fragments import method as production_method, verify_embedded
from source_tree import include_args

ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / 'Resources/TeXShop/bin'
SCRIPTS = ROOT / 'Resources/Shellscripts'
SYNC = ROOT / 'Sources/Sync/TSDocument-SyncConTeXt.m'

MUTATIONS = {
    'relative-kept': (BIN / 'csv2latex', '        /*) result=${result:+$result:}$folder ;;', '        *?) result=${result:+$result:}$folder ;;'),
    'tilde-unexpanded': (BIN / 'csv2latex', '        "~/"*) folder=$HOME/${folder#"~/"} ;;\n', ''),
    'sync-first-folder': (SYNC, 'TSFolderWithProgram(folders, @"mtxrun")', 'folders.firstObject'),
    'sync-alternate-not-in-path': (SYNC, "            env[@\"PATH\"] = [NSString stringWithFormat:@\"%@:%@\", folder, env[@\"PATH\"] ?: @\"\"];\n", ''),
    'sync-script-prepends': (SCRIPTS / 'contextforwardsyncwrap', 'set enginepath = "$argv[1]"\n', 'set enginepath = "$argv[1]"\nsetenv PATH "${enginepath}:${PATH}"\n'),
    'altpdf-by-folder': (SCRIPTS / 'altpdflatex', '"${dvips}" -R', '"/nonexistent/${dvips}" -R'),
}

SYNC_PROBE = r'''
#import <Foundation/Foundation.h>
#import "TSSearchPath.h"
@interface ProbeDefaults : NSObject
@property NSMutableDictionary *values;
- (NSString *)stringForKey:(NSString *)key;
@end
@implementation ProbeDefaults
- (NSString *)stringForKey:(NSString *)key { id v = self.values[key]; return [v isKindOfClass:NSString.class] ? v : nil; }
- (void)setObject:(id)value forKeyedSubscript:(NSString *)key { self.values[key] = value; }
@end
static ProbeDefaults *settings;
#define SUD settings
static NSString *TetexBinPath = @"TetexBinPath", *AltPathKey = @"AltPath";
static int failures;
static void check(BOOL ok, NSString *message) { printf("%s: %s\n", ok ? "PASS" : "FAIL", message.UTF8String); if (!ok) failures++; }
@interface Doc : NSObject
@property BOOL useAlternatePath;
@end
@implementation Doc
- (NSDictionary *)environmentForSubTask { return @{@"PATH": @"/inherited:/tex-a:/tex-b", @"OTHER": @"kept"}; }
METHOD
@end
int main(int argc, char **argv) { @autoreleasepool {
    NSString *base = @(argv[1]);
    // The folders of a setting are standardized (/private/tmp is /tmp).
    NSString *a = [[base stringByAppendingPathComponent:@"tex-a"] stringByStandardizingPath], *b = [[base stringByAppendingPathComponent:@"tex-b"] stringByStandardizingPath];
    settings = [ProbeDefaults new];
    settings.values = [NSMutableDictionary dictionary];
    Doc *doc = [Doc new];
    NSDictionary *env = nil;
    settings[TetexBinPath] = [NSString stringWithFormat:@"%@:%@", a, b];
    NSString *folder = [doc conTeXtSyncFolderWithEnvironment:&env];
    check([folder isEqualToString:b], [NSString stringWithFormat:@"the first TeX folder that has mtxrun: %@", folder]);
    check([env[@"PATH"] isEqualToString:@"/inherited:/tex-a:/tex-b"] && [env[@"OTHER"] isEqualToString:@"kept"], @"the PATH of the document as it is");
    settings[TetexBinPath] = a;
    check([[doc conTeXtSyncFolderWithEnvironment:&env] isEqualToString:a], @"one folder without mtxrun: that folder, as before");
    settings[TetexBinPath] = @"tools";
    check([[doc conTeXtSyncFolderWithEnvironment:&env] isEqualToString:@"tools"], @"a setting with no usable folder is passed on as before");
    doc.useAlternatePath = YES;
    settings[AltPathKey] = @"~/alternate";
    folder = [doc conTeXtSyncFolderWithEnvironment:&env];
    NSString *alternate = [@"~/alternate" stringByExpandingTildeInPath];
    check([folder isEqualToString:alternate] && [env[@"PATH"] isEqualToString:[alternate stringByAppendingString:@":/inherited:/tex-a:/tex-b"]],
          @"useAlternatePath: the Second TeX Engines folder, also in front of the PATH");
    settings[AltPathKey] = @"";
    folder = [doc conTeXtSyncFolderWithEnvironment:&env];
    check([folder isEqualToString:@""] && [env[@"PATH"] isEqualToString:@"/inherited:/tex-a:/tex-b"], @"useAlternatePath without a folder: no empty element in the PATH");
    return failures != 0;
}}
'''


def read(path, mutation):
    text = path.read_text(encoding='utf-8')
    if mutation and MUTATIONS[mutation][0] == path:
        _, old, new = MUTATIONS[mutation]
        assert text.count(old) == 1, (mutation, text.count(old))
        text = text.replace(old, new)
    return text


def run(mutation=None):
    ok = True

    def expect(condition, message):
        nonlocal ok
        print(('PASS: ' if condition else 'FAIL: ') + message)
        ok = ok and condition

    with tempfile.TemporaryDirectory(prefix='texshop-tex-path-list-') as temp:
        temp = Path(temp)
        home = temp / 'home'
        home.mkdir()

        # 1. setting_folders of the three scripts.
        functions = {}
        for name in ('altpdflatexc', 'csv2latex', 'pdfselectc'):
            text = read(BIN / name, mutation)
            found = re.search(r'^setting_folders\(\) \{\n.*?^\}\n', text, re.S | re.M)
            expect(found is not None, name + ': has setting_folders')
            if found:
                functions[name] = found.group(0)
        expect(len(set(functions.values())) == 1, 'the three scripts read the settings with the same function')
        expect('bin=$(setting_folders TetexBinPath)' in read(BIN / 'csv2latex', mutation) and 'bin=$(setting_folders TetexBinPath)' in read(BIN / 'pdfselectc', mutation)
               and 'texbin=$(setting_folders TetexBinPath)\ngsbin=$(setting_folders GSBinPath)' in read(BIN / 'altpdflatexc', mutation),
               'csv2latex and pdfselectc read the TeX setting, altpdflatexc the TeX and Ghostscript settings')
        cases = {'': '', ':': '', '~/a::rel:~/b/': f'{home}/a:{home}/b/', '/x y/bin:~:/z': f'/x y/bin:{home}:/z', '~root/q:/ok': '/ok',
                 '/Library/TeX/texbin': '/Library/TeX/texbin', '*:/a': '/a'}
        for name, function in functions.items():
            stand_in = function.replace('$(/usr/bin/defaults read TeXShop "$1" 2>/dev/null)', '$VALUE')
            expect(stand_in != function, name + ': the stand-in replaces the defaults read')
            for value, wanted in cases.items():
                got = subprocess.run(['/bin/sh', '-c', stand_in + 'setting_folders TetexBinPath'], capture_output=True, text=True,
                                     env={'PATH': '/usr/bin:/bin', 'HOME': str(home), 'VALUE': value}).stdout
                expect(got == wanted, f'{name}: {value!r} gives {wanted!r} (got {got!r})')

        # 2. The ConTeXt sync method.
        sync = read(SYNC, mutation)
        signature = '- (NSString *)conTeXtSyncFolderWithEnvironment:(NSDictionary **)environment'
        fragment = production_method(sync, signature)
        program = SYNC_PROBE.replace('METHOD', fragment)
        if not mutation:
            verify_embedded(program, [('complete method:' + signature, SYNC.read_text(encoding='utf-8'), fragment)])
        build = temp / 'build'
        build.mkdir()
        (build / 'probe.m').write_text(program, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', *include_args(ROOT), '-framework', 'Foundation',
                        str(build / 'probe.m'), str(ROOT / 'Sources/Typesetting/TSSearchPath.m'), '-o', str(build / 'probe')], check=True)
        for folder in ('tex-a', 'tex-b'):
            (temp / folder).mkdir()
        (temp / 'tex-b/mtxrun').write_text('#!/bin/sh\n'); (temp / 'tex-b/mtxrun').chmod(0o755)
        ran = subprocess.run([str(build / 'probe'), str(temp)], capture_output=True, text=True, env=dict(os.environ, HOME=str(home)))
        print(ran.stdout, end='')
        expect(ran.returncode == 0, 'ConTeXt sync: the folder and the environment')

        # 3. The sync scripts and the continuous TeX and Ghostscript scripts with the PATH TeXShop gives them.
        log = temp / 'log'
        first, second = temp / 'first', temp / 'second'
        for folder in (first, second):
            folder.mkdir()

        def program(folder, name, line):
            (folder / name).write_text('#!/bin/sh\n' + line + '\n')
            (folder / name).chmod(0o755)
        program(first, 'helper', f'echo first-helper >> "{log}"')
        program(second, 'helper', f'echo second-helper >> "{log}"')
        program(second, 'mtxrun', f'echo "mtxrun $0" >> "{log}"; helper')
        scripts = temp / 'scripts'
        scripts.mkdir()
        for name in ('contextforwardsyncwrap', 'contextbackwardsyncwrap', 'altpdflatex', 'altpdftex'):
            (scripts / name).write_text(read(SCRIPTS / name, mutation), encoding='utf-8')
            (scripts / name).chmod(0o755)
        path = f'{first}:{second}:/usr/bin:/bin'
        for name, arguments in (('contextforwardsyncwrap', ['file.tex', '3', 'root.tex']), ('contextbackwardsyncwrap', ['a.synctex', '1', '2', '3', '4'])):
            log.unlink(missing_ok=True)
            subprocess.run(['/bin/tcsh', '-f', str(scripts / name), str(second), *arguments], cwd=temp, capture_output=True, text=True,
                           env={'PATH': path, 'HOME': str(home)}, timeout=30)
            lines = log.read_text().splitlines() if log.exists() else []
            expect(lines == [f'mtxrun {second}/mtxrun', 'first-helper'], f'{name}: mtxrun of the folder given, its helpers from the PATH as given: {lines}')
        # altpdflatex: latex from the first folder, dvips only in the second; ps2pdf13 in the second.
        program(first, 'latex', f'echo "latex $0" >> "{log}"; : > "${{1%.tex}}.dvi"')
        program(second, 'latex', f'echo "latex $0" >> "{log}"')
        program(second, 'dvips', f'echo "dvips $0" >> "{log}"; : > a.ps')
        program(second, 'ps2pdf13', f'echo "ps2pdf13 $0" >> "{log}"; : > a.pdf')
        program(first, 'tex', f'echo "tex $0" >> "{log}"; : > "${{1%.tex}}.dvi"')
        work = temp / 'work'
        work.mkdir()
        (work / 'a.tex').write_text('x\n')
        for name, tex in (('altpdflatex', 'latex'), ('altpdftex', 'tex')):
            log.unlink(missing_ok=True)
            ran = subprocess.run(['/bin/sh', str(scripts / name), '--maxpfb', 'a.tex'], cwd=work, capture_output=True, text=True,
                                 env={'PATH': path, 'HOME': str(home)}, timeout=60)
            lines = log.read_text().splitlines() if log.exists() else []
            good = lines[:3] == [f'{tex} {first}/{tex}', f'dvips {second}/dvips', f'ps2pdf13 {second}/ps2pdf13']
            expect(good, f'{name}: TeX, dvips and the distiller each from the first folder of the PATH that has it'
                   + ('' if good else f': {lines} {ran.stdout[-300:]}{ran.stderr[-300:]}'))
    return ok


def main():
    if sys.argv[1:] == ['--mutations']:
        missed = []
        for name in MUTATIONS:
            result = subprocess.run([sys.executable, __file__, name], capture_output=True, text=True)
            print(('PASS: detected mutation ' if result.returncode != 0 else 'FAIL: missed mutation ') + name)
            if result.returncode == 0:
                missed.append(name)
        sys.exit(1 if missed else 0)
    ok = run(sys.argv[1] if len(sys.argv) > 1 else None)
    if ok:
        print('PASS: TeX and Ghostscript settings listing several folders')
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
