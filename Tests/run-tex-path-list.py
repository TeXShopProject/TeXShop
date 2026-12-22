#!/usr/bin/env python3
"""The TeX and Ghostscript settings may list several folders separated by ':' (#119).

1. The scripts that macros run (Resources/TeXShop/bin: altpdflatexc, csv2latex, pdfselectc) read the
   settings with the same setting_folders function: split at ':', "~" and "~/..." expanded, empty and
   relative folders left out, in the order written. The function is run with a stand-in for
   `defaults read`, so that no defaults domain is read or written.
2. The ConTeXt sync (Sources/Sync/TSDocument-SyncConTeXt.m) passes the first TeX folder that has mtxrun,
   and leaves the PATH of the document as it is; with "% !TEX useAlternatePath" the Second TeX Engines
   folder is passed and put in front of the PATH. The production method is compiled with stand-ins.
3. The sync scripts run mtxrun from the folder they are given and keep the PATH TeXShop gives them; the
   three places that start them pass that folder and environment. altpdflatex and altpdftex run TeX and
   dvips by name from that PATH, each from the first folder that has it, add no folder of their own
   before the distiller unless --distiller-path is given, and make the PDF (folders with a space too).
4. Opening a style file runs kpsewhich with the TeX folders, quoted, in front of the PATH, and gives the
   path it finds to open as one argument, also with a space in it.
5. The macro scripts put the folders of the settings, in the order written, in front of the PATH, read
   from a temporary property list (the scripts are copied with that file in place of the TeXShop domain).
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
    'altpdf-echo-n': (SCRIPTS / 'altpdftex', "nosuffixbasename=`printf '%s' \"${basename}\"|", 'nosuffixbasename=`echo -n ${basename}|'),
    'kpsewhich-split': (ROOT / 'Sources/App/HelpDocuments.m', '@"%@ %@open \\"$(%@ \\"%@\\")\\""', '@"%@ %@open $(%@ \\"%@\\")"'),
    'external-sync-no-folder': (ROOT / 'Sources/Preview/MyPDFKitView-ExternalEditor.m', '    [args addObject: syncFolder];\n', '    [args addObject: @""];\n'),
    'external-sync-folder-second': (ROOT / 'Sources/Preview/MyPDFKitView-ExternalEditor.m',
                                    '    [args addObject: syncFolder];\n    [args addObject: [[[myFileName  stringByStandardizingPath] stringByDeletingPathExtension] stringByAppendingPathExtension:@"synctex"]];',
                                    '    [args addObject: [[[myFileName  stringByStandardizingPath] stringByDeletingPathExtension] stringByAppendingPathExtension:@"synctex"]];\n    [args addObject: syncFolder];'),
    'altpdf-missing-dvi': (SCRIPTS / 'altpdftex', '-o "${psfile}" "${dvifile}"', '-o "${psfile}" "missing.dvi"'),
    'macro-path-reset': (BIN / 'pdfselectc', 'exec texlua', 'PATH=/usr/bin:/bin exec texlua'),
    'macro-setting-after-path': (BIN / 'csv2latex', 'PATH="${bin:+$bin:}$PATH:', 'PATH="$PATH:${bin:+$bin:}'),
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
        # The three places that start the sync scripts pass the folder and the environment of the sync method.
        sync_text = read(SYNC, mutation)
        external = read(ROOT / 'Sources/Preview/MyPDFKitView-ExternalEditor.m', mutation)
        def first_argument(text):
            # The folder is the first object added to each new argument list that the sync scripts get.
            return len(re.findall(r'args = \[NSMutableArray array\];\n\s*\[args addObject: syncFolder\];', text))
        expect(sync_text.count('[self conTeXtSyncFolderWithEnvironment:&syncEnvironment];') == 2
               and sync_text.count('setEnvironment: syncEnvironment];') == 2 and sync_text.count('[args addObject: syncFolder];') == 2
               and first_argument(sync_text) == 2,
               'ConTeXt sync, both directions: the folder is the first argument, the environment that of the method')
        expect('[self.myDocument conTeXtSyncFolderWithEnvironment:&syncEnvironment];' in external
               and 'setEnvironment: syncEnvironment];' in external and external.count('[args addObject: syncFolder];') == 1 and first_argument(external) == 1,
               'ConTeXt sync to an external editor: the same folder, as the first argument, and environment')

        # altpdflatex and altpdftex, with stand-ins that make their files, in folders with a space.
        texa, texb, distiller = temp / 'tex a', temp / 'tex b', temp / 'distiller dir'
        for folder in (texa, texb, distiller):
            folder.mkdir()
        last = 'for a; do f=$a; done; '
        program(texa, 'latex', f'echo "latex $0" >> "{log}"; {last}: > "${{f%.tex}}.dvi"')
        program(texa, 'tex', f'echo "tex $0" >> "{log}"; {last}: > "${{f%.tex}}.dvi"')
        program(texb, 'latex', f'echo "latex $0" >> "{log}"')
        program(texb, 'dvips', f'echo "dvips $0" >> "{log}"; while [ $# -gt 0 ]; do case $1 in -o) shift; echo "output $1" >> "{log}"; echo ps > "$1";; *.dvi) [ -f "$1" ] && echo "input $1" >> "{log}";; esac; shift; done')
        program(texb, 'ps2pdf13', f'echo "ps2pdf13 $0" >> "{log}"; cp "$1" "$2"')
        program(distiller, 'ps2pdf13', f'echo "ps2pdf13 $0" >> "{log}"; cp "$1" "$2"')
        tex_path = f'{texa}:{texb}:/usr/bin:/bin'
        private = temp / 'tmp'
        private.mkdir()
        for name, tex in (('altpdflatex', 'latex'), ('altpdftex', 'tex')):
            for extra, used in (([], texb), (['--distiller-path', str(distiller)], distiller)):
                work = temp / f'work {name} {len(extra)}'
                work.mkdir()
                (work / 'a.tex').write_text('x\n')
                log.unlink(missing_ok=True)
                ran = subprocess.run(['/bin/sh', str(scripts / name), '--maxpfb', *extra, 'a.tex'], cwd=work, capture_output=True, text=True,
                                     env={'PATH': tex_path, 'HOME': str(home), 'TMPDIR': str(private)}, timeout=60)
                lines = log.read_text().splitlines() if log.exists() else []
                outputs = [l[len('output '):] for l in lines if l.startswith('output ')]
                good = (ran.returncode == 0 and (work / 'a.pdf').exists()
                        and [l for l in lines if not l.startswith(('output ', 'input '))][:3] == [f'{tex} {texa}/{tex}', f'dvips {texb}/dvips', f'ps2pdf13 {used}/ps2pdf13']
                        and 'input a.dvi' in lines and len(outputs) == 1 and outputs[0].startswith(str(private) + '/'))
                expect(good, f'{name} {" ".join(extra)}: TeX, dvips (given the DVI file TeX made, writing in $TMPDIR) and the distiller each from the first folder of the PATH that has it, and the PDF made'
                       + ('' if good else f': {ran.returncode} {lines} {ran.stdout[-400:]}{ran.stderr[-300:]}'))
        expect(not any(private.iterdir()), 'altpdflatex and altpdftex work in $TMPDIR and leave nothing there')

        # 4. Opening a style file: the command of both places, run with stand-ins for kpsewhich and open.
        found = temp / 'TeX Live' / 'texmf' / 'audit119.sty'
        found.parent.mkdir(parents=True)
        found.write_text('')
        program(texa, 'kpsewhich', f'printf "%s\\n" "{found}"')
        program(texa, 'open', f'printf "[%s]" "$@" > "{log}"')
        for relative in ('Sources/App/HelpDocuments.m', 'Sources/Document/TSDocument.m'):
            text = read(ROOT / relative, mutation)
            match = re.search(r'NSString\* cmdLine = \[NSString stringWithFormat:@"((?:[^"\\]|\\.)*)", cd, TSShellPathAssignment\(TSTeXFolders\(\)\), kpsetool, target\];', text)
            expect(match is not None, relative + ': the command for a style file')
            if match is None:
                continue
            form = match.group(1).replace('\\"', '"')
            assignment = "PATH='" + str(texa) + "':$PATH; "
            parts = form.split('%@')
            command = parts[0] + f'cd "{temp}";' + parts[1] + assignment + parts[2] + 'kpsewhich -progname=latex' + parts[3] + 'audit119.sty' + parts[4]
            log.unlink(missing_ok=True)
            subprocess.run(['/bin/sh', '-c', command + ' >/dev/null 2>&1'], env={'PATH': '/usr/bin:/bin', 'HOME': str(home)}, timeout=30)
            got = log.read_text() if log.exists() else ''
            expect(got == f'[{found}]', f'{relative}: kpsewhich of the TeX folders, and its answer with a space given to open as one argument ({got})')

        # 5. The macro scripts, reading a temporary property list in place of the TeXShop domain.
        plist = temp / 'settings.plist'
        import plistlib
        plist.write_bytes(plistlib.dumps({'TetexBinPath': '~/a::rel:~/b/', 'GSBinPath': '/gs1:~/gs2'}))
        # The scripts run to the end, with stand-ins in the folders of the settings that record the PATH they get.
        for folder in ('a', 'b', 'gs2'):
            (home / folder).mkdir()
        macro_log = temp / 'macro-log'
        record = f'echo "$(basename "$0") $PATH" >> "{macro_log}"; '
        program(home / 'a', 'texlua', record + 'echo "row"')
        program(home / 'a', 'pbpaste', 'echo "a,b"')
        program(home / 'a', 'pbcopy', record + 'cat > /dev/null')
        program(home / 'a', 'latex', record + 'for f; do :; done; echo dvi > "${f%.tex}.dvi"')
        program(home / 'b', 'dvips', record + 'while [ $# -gt 0 ]; do [ "$1" = -o ] && { shift; echo ps > "$1"; }; shift; done')
        program(home / 'gs2', 'ps2pdf', record + 'echo pdf > "$2"')
        program(home / 'gs2', 'gs', 'exit 0')
        # The PATH given to the scripts has only the plain tools they and the stand-ins use, not /usr/bin, so that the
        # clipboard programs of the system (pbpaste, pbcopy) can never run, also when a mutation puts the settings last.
        tools = temp / 'tools'
        tools.mkdir()
        for tool in ('dirname', 'basename', 'cat', 'tail', 'sed'):
            (tools / tool).symlink_to(next(folder + '/' + tool for folder in ('/bin', '/usr/bin') if os.path.exists(folder + '/' + tool)))
        settings_prefix = f'{home}/a:{home}/b/:'
        for name, arguments, programs, prefix in (('csv2latex', [], ['texlua', 'pbcopy'], settings_prefix + f'{tools}:'),
                                                  ('pdfselectc', ['a.pdf', '1'], ['texlua'], settings_prefix + f'{tools}:'),
                                                  ('altpdflatexc', ['a.tex'], ['latex', 'dvips', 'ps2pdf'], settings_prefix + f'/gs1:{home}/gs2:{tools}:')):
            text = read(BIN / name, mutation)
            assert '/usr/bin/pbcopy' not in text and '/usr/bin/pbpaste' not in text, name + ': the clipboard programs are found in the PATH'
            copy = scripts / name
            copy.write_text(text.replace('/usr/bin/defaults read TeXShop', f'/usr/bin/defaults read "{plist.with_suffix("")}"'), encoding='utf-8')
            copy.chmod(0o755)
            expect(copy.read_text(encoding='utf-8') != text, name + ': the copy reads the temporary property list')
            work = temp / f'macro {name}'
            work.mkdir()
            (work / 'a.tex').write_text('x\n')
            macro_log.unlink(missing_ok=True)
            ran = subprocess.run(['/bin/sh', str(copy), *arguments], cwd=work, capture_output=True, text=True,
                                 env={'PATH': str(tools), 'HOME': str(home), 'TMPDIR': str(private)}, timeout=60)
            lines = macro_log.read_text().splitlines() if macro_log.exists() else []
            seen = [line.split(' ', 1)[0] for line in lines]
            good = ran.returncode == 0 and seen == programs and all(line.split(' ', 1)[1].startswith(prefix) for line in lines)
            expect(good, f'{name}: run to the end, its commands get the folders of the settings in front of the PATH, in the order written'
                   + ('' if good else f': {ran.returncode} {lines} {ran.stderr[-300:]}'))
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
