#!/usr/bin/env python3
"""Experiment typesetting finds the document's files and references (#8).

The Experiment folder holds copy-on-write clones of the files next to the
document, in folders made anew there (cloning whole folders is slow in a Dropbox
folder), so \\includegraphics{./Norms.pdf} and \\graphicspath{{./figs/}}, which
TeX does not look up in TEXINPUTS, work as in the document, while whatever TeX,
Lua or shell commands write there leaves the document's folder alone. Symbolic
links that could lead out of the Experiment folder are left out, also when a
file turns into such a link, or into a folder holding one, after it is looked
at; nothing is downloaded for the clones. A copy of the
document's .aux, up to its last complete line, is read with @ as a letter at the
start of every run, also when latexmk typesets more than once.

The folder preparation is compiled from TSExperimentJob.m, and the line that
reads the .aux is taken from TSDocument-Scrap.m. With TeX Live, the document is
typeset first to produce a real .aux (hyperref, \\include, a bibliography); then
pdflatex, lualatex and latexmk typeset fragments from the Experiment folder, as
the Experiment does, and every item of the document's folder is compared before
and after.
"""
from pathlib import Path
import argparse, contextlib, hashlib, os, re, shutil, subprocess, sys, tempfile
from source_tree import include_args
from mutation_outcome import broken, not_made, probe_check_failed, replace_counted, require_failed_check

MUTATIONS = {
    'no-clone': ('                fclonefileat(file, AT_FDCWD, to.fileSystemRepresentation, CLONE_NOOWNERCOPY) == 0)\n',
                 '                NO)\n'),
    'clones-by-path': ('O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC', 'O_RDONLY | O_NONBLOCK | O_CLOEXEC',
                       'S_ISREG(opened.st_mode) && ', '',
                       'fclonefileat(file, AT_FDCWD, to.fileSystemRepresentation, CLONE_NOOWNERCOPY)',
                       'clonefile(from.fileSystemRepresentation, to.fileSystemRepresentation, CLONE_NOFOLLOW | CLONE_NOOWNERCOPY)'),
    'any-opened-type': ('S_ISREG(opened.st_mode) && ', ''),
    'clones-dataless': ('            if (info.st_flags & SF_DATALESS) continue;\n', '',
                        ' && !(opened.st_flags & SF_DATALESS)', ''),
    'downloads': ('    BOOL restore = materialize >= 0', '    BOOL restore = NO && materialize >= 0'),
    'keeps-policy': ('    if (restore) setiopolicy_np(', '    if (NO) setiopolicy_np('),
    'clones-folders': ('            if (mkdir(to.fileSystemRepresentation, 0700) != 0) continue;\n',
                       '            if (clonefile(from.fileSystemRepresentation, to.fileSystemRepresentation, CLONE_NOFOLLOW) != 0) continue;\n'),
    'keeps-outward-links': ('            if (TSExperimentLinkLeadsDown(target) && symlink(', '            if (symlink('),
    'links-with-dotdot': ('''    return target.length && !target.isAbsolutePath && ![target.pathComponents containsObject:@".."];\n''',
                          '''    return target.length && !target.isAbsolutePath;\n'''),
    'no-owner-access': ('            chmod(to.fileSystemRepresentation, (info.st_mode & 0777) | 0700);\n',
                        '            chmod(to.fileSystemRepresentation, info.st_mode & 0777);\n'),
    'clones-experiment-files': ('''        if (!parent.length && ([excluded containsObject:lower] || [lower hasPrefix:@"file."])) continue;\n''', ''),
    'case-sensitive': ('''        NSString *lower = item.lowercaseString;\n''', '''        NSString *lower = item;\n'''),
    'no-limit': ('        if (items.count == TSExperimentMaximumClonedItems) return 0;\n', ''),
    'whole-aux': ("    while (end > 0 && bytes[end - 1] != '\\n') end--;\n", ''),
    'aux-catcode': None,
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
job = (root / 'Sources/Typesetting/TSExperimentJob.m').read_text()
if args.mutation and MUTATIONS[args.mutation]:
    pairs = MUTATIONS[args.mutation]
    for old, new in zip(pairs[::2], pairs[1::2]):
        job = replace_counted(job, old, new, args.mutation)
scrap = (root / 'Sources/Document/TSDocument-Scrap.m').read_text(encoding='latin1')
match = re.search(r'readAux = \[NSString stringWithFormat:@"((?:[^"\\]|\\.)*)",', scrap)
assert match, 'the line that reads the .aux is found in TSDocument-Scrap.m'
read_aux = match.group(1).replace('\\\\', '\\')
assert read_aux.count('%@') == 1
if args.mutation == 'aux-catcode':
    read_aux = replace_counted(replace_counted(read_aux, '\\begingroup\\makeatletter', '', 'aux-catcode'), '\\endgroup', '', 'aux-catcode')

program = r'''
#import <Foundation/Foundation.h>
#import "TSExperimentJob.h"
static void check(BOOL ok, const char *message) { if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); } }
// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}
int main(int argc, char **argv) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *doc = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES], *exp = [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    NSString *e = exp.path;
    NSUInteger count = [TSExperimentJob cloneItemsOfDirectory:doc intoDirectory:exp exceptNames:@[@"file", @"TeXShop-document.aux"]];
    NSDictionary *norms = [fm attributesOfItemAtPath:[e stringByAppendingPathComponent:@"Norms.pdf"] error:NULL];
    check([norms[NSFileType] isEqual:NSFileTypeRegular], "a file next to the document is cloned, not linked");
    check([[fm attributesOfItemAtPath:[e stringByAppendingPathComponent:@"figs"] error:NULL][NSFileType] isEqual:NSFileTypeDirectory] &&
          [fm fileExistsAtPath:[e stringByAppendingPathComponent:@"figs/Plot.pdf"]], "a subfolder is cloned with its contents");
    check(![fm fileExistsAtPath:[e stringByAppendingPathComponent:@"file.tex"]] && ![fm fileExistsAtPath:[e stringByAppendingPathComponent:@"file.aux"]] &&
          ![fm fileExistsAtPath:[e stringByAppendingPathComponent:@"TeXShop-document.aux"]], "the Experiment's own names are left out");
    check(![[fm contentsOfDirectoryAtPath:e error:NULL] containsObject:@"File.Log"], "names are compared ignoring case");
    check(![fm attributesOfItemAtPath:[e stringByAppendingPathComponent:@"outward"] error:NULL] &&
          ![fm attributesOfItemAtPath:[e stringByAppendingPathComponent:@"figs/outward"] error:NULL] &&
          ![fm attributesOfItemAtPath:[e stringByAppendingPathComponent:@"figs/updir"] error:NULL] &&
          ![fm attributesOfItemAtPath:[e stringByAppendingPathComponent:@"escape"] error:NULL], "links that could lead out of the folder are removed");
    check([[fm destinationOfSymbolicLinkAtPath:[e stringByAppendingPathComponent:@"figs/inward"] error:NULL] isEqualToString:@"Plot.pdf"],
          "a link further down the clones stays");
    check([fm fileExistsAtPath:[e stringByAppendingPathComponent:@"readonly/note.txt"]] &&
          ![fm attributesOfItemAtPath:[e stringByAppendingPathComponent:@"readonly/out"] error:NULL],
          "a read-only folder is cloned without its outward link");
    check([fm isWritableFileAtPath:[e stringByAppendingPathComponent:@"readonly"]], "the clone of a read-only folder can be written");
    // A folder that cannot be opened cannot be cloned; if it is, its clone can be opened.
    check(![fm attributesOfItemAtPath:[e stringByAppendingPathComponent:@"closed"] error:NULL] ||
          [fm contentsOfDirectoryAtPath:[e stringByAppendingPathComponent:@"closed"] error:NULL] != nil,
          "a folder that cannot be opened is skipped or opened in its clone");
    [@"written in the Experiment\n" writeToFile:[e stringByAppendingPathComponent:@"figs/cache.dat"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    check([[NSString stringWithContentsOfURL:[doc URLByAppendingPathComponent:@"figs/cache.dat"] encoding:NSUTF8StringEncoding error:NULL]
              isEqualToString:@"the document's cache\n"], "writing a clone leaves the document's file alone");
    [@"the document's cache\n" writeToFile:[e stringByAppendingPathComponent:@"figs/cache.dat"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    check(count >= 6, "the other items are cloned");
    check([TSExperimentJob copyAuxiliaryFile:[doc URLByAppendingPathComponent:@"half.aux"]
                                       toURL:[exp URLByAppendingPathComponent:@"half-copy.aux"]], "an .aux is copied");
    NSString *aux = [NSString stringWithContentsOfURL:[exp URLByAppendingPathComponent:@"half-copy.aux"] encoding:NSUTF8StringEncoding error:NULL];
    check([aux hasSuffix:@"{{3}{7}}\n"] && ![aux containsString:@"half"], "the copy ends with the last complete line");
    [fm removeItemAtURL:[exp URLByAppendingPathComponent:@"half-copy.aux"] error:NULL];
    check(![TSExperimentJob copyAuxiliaryFile:[doc URLByAppendingPathComponent:@"missing.aux"] toURL:[exp URLByAppendingPathComponent:@"x.aux"]],
          "a missing .aux is not copied");
    NSURL *crowded = [NSURL fileURLWithPath:@(argv[3]) isDirectory:YES], *other = [NSURL fileURLWithPath:@(argv[4]) isDirectory:YES];
    check([TSExperimentJob cloneItemsOfDirectory:crowded intoDirectory:other exceptNames:@[@"file"]] == 0 &&
          [fm contentsOfDirectoryAtPath:other.path error:NULL].count == 0, "a folder of too many items is not cloned");
    return 0;
}}
'''

# Items that change after they are looked at (#8): a file that becomes a link to a file outside,
# or a folder holding such a link, right after lstat. A file reported online-only is not opened,
# and nothing is downloaded while the clones are made; the thread's policy is restored after.
race_program = r"""
#import <Foundation/Foundation.h>
#import "TSExperimentJob.h"
#include <sys/stat.h>
#include <sys/resource.h>
#include <unistd.h>
static void check(BOOL ok, const char *message) { if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); } }
static NSString *victim, *outside;
static int mode, policyDuringClone = -2;
int TSRaceLstat(const char *path, struct stat *info) {
    int result = lstat(path, info);
    if (result || ![@(path) isEqual:victim]) return result;
    policyDuringClone = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD);
    if (mode == 3) { info->st_flags |= SF_DATALESS; return result; }
    unlink(path);
    if (mode == 1) symlink(outside.fileSystemRepresentation, path);
    else { mkdir(path, 0700); symlink(outside.fileSystemRepresentation, [[victim stringByAppendingPathComponent:@"outward"] fileSystemRepresentation]); }
    return result;
}
// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}
int main(int argc, char **argv) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = @(argv[1]);
    for (mode = 1; mode <= 3; mode++) {
        NSString *base = [root stringByAppendingPathComponent:[NSString stringWithFormat:@"race%d", mode]];
        NSString *doc = [base stringByAppendingPathComponent:@"doc"], *exp = [base stringByAppendingPathComponent:@"exp"];
        for (NSString *d in @[doc, exp]) [fm createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:NULL];
        outside = [base stringByAppendingPathComponent:@"outside.txt"];
        victim = [doc stringByAppendingPathComponent:@"victim"];
        [@"outside" writeToFile:outside atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        [@"ordinary file" writeToFile:victim atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        [@"other file" writeToFile:[doc stringByAppendingPathComponent:@"other.tex"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        int before = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD);
        policyDuringClone = -2;
        [TSExperimentJob cloneItemsOfDirectory:[NSURL fileURLWithPath:doc isDirectory:YES]
                                 intoDirectory:[NSURL fileURLWithPath:exp isDirectory:YES] exceptNames:@[@"file"]];
        check(policyDuringClone == IOPOL_MATERIALIZE_DATALESS_FILES_OFF, "nothing is downloaded while the clones are made");
        check(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD) == before,
              "the thread downloads as before once the clones are made");
        check([fm fileExistsAtPath:[exp stringByAppendingPathComponent:@"other.tex"]], "the other files are cloned");
        for (NSString *name in @[@"victim", @"victim/outward"]) {
            NSString *path = [exp stringByAppendingPathComponent:name];
            struct stat info;
            if (lstat(path.fileSystemRepresentation, &info) == 0) {
                check(!S_ISLNK(info.st_mode) && !S_ISDIR(info.st_mode), "an item changed since it was looked at is not cloned as a link or folder");
                [@"written in the Experiment" writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
            }
        }
        check([[NSString stringWithContentsOfFile:outside encoding:NSUTF8StringEncoding error:NULL] isEqualToString:@"outside"],
              "an item changed since it was looked at leaves the file outside alone");
        if (mode == 3)
            check(![fm fileExistsAtPath:[exp stringByAppendingPathComponent:@"victim"]], "a file whose contents are not on this Mac is not cloned");
    }
    return 0;
}}
"""

def digest(folder):
    """Mode and content of every file, and the mode or target of every other item under `folder`,
    following no link; a folder that cannot be opened is listed with its mode only."""
    result = {}
    def visit(path):
        info = os.lstat(path)
        key = str(path.relative_to(folder))
        if path.is_symlink():
            result[key] = 'link:' + os.readlink(path)
        elif path.is_dir():
            result[key] = f'dir:{info.st_mode & 0o7777:o}'
            if info.st_mode & 0o500 == 0o500:
                for child in sorted(path.iterdir()):
                    visit(child)
        else:
            result[key] = f'{info.st_mode & 0o7777:o}:' + hashlib.sha256(path.read_bytes()).hexdigest()
    for child in sorted(folder.iterdir()):
        visit(child)
    return result

@contextlib.contextmanager
def owner_access(directory):
    """Gives every folder back to its owner before the temporary folder is removed."""
    try:
        yield
    finally:
        for folder, subfolders, _ in os.walk(directory):
            for name in subfolders:
                path = os.path.join(folder, name)
                if not os.path.islink(path):
                    os.chmod(path, 0o755)
        for folder, subfolders, _ in os.walk(directory):
            for name in subfolders:
                path = os.path.join(folder, name)
                if not os.path.islink(path):
                    os.chmod(path, 0o755)

with tempfile.TemporaryDirectory(prefix='texshop-experiment-files-') as directory, owner_access(directory):
    t = Path(directory)
    (t / 'TSExperimentJob.m').write_text(job)
    (t / 'probe.m').write_text(program)
    exe = t / 'probe'
    def compile(what, argv):
        built = subprocess.run(argv, capture_output=True, text=True)
        if built.returncode:
            broken(f'{what} did not compile: ' + built.stderr[-1500:])

    def detected(result):
        """With a mutation: ends the test as detected when a check of the probe failed."""
        if args.mutation and require_failed_check(args.mutation, result):
            first = next(line for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
            print(f'PASS: detected mutation {args.mutation}: {first.strip()}')
            raise SystemExit(0)

    compile('the probe', ['xcrun', 'clang', '-fobjc-arc', '-framework', 'Foundation', *include_args(root),
                          str(t / 'probe.m'), str(t / 'TSExperimentJob.m'), '-o', str(exe)])
    (t / 'race.m').write_text(race_program)
    compile('TSExperimentJob.m for the race probe', ['xcrun', 'clang', '-fobjc-arc', '-c', *include_args(root), '-Dlstat=TSRaceLstat',
                                                     str(t / 'TSExperimentJob.m'), '-o', str(t / 'race-job.o')])
    compile('the race probe', ['xcrun', 'clang', '-fobjc-arc', '-framework', 'Foundation', *include_args(root),
                               str(t / 'race.m'), str(t / 'race-job.o'), '-o', str(t / 'race')])
    (t / 'races').mkdir()
    race = subprocess.run([str(t / 'race'), str(t / 'races')], capture_output=True, text=True)
    detected(race)
    if race.returncode:
        raise SystemExit(race.stderr)
    doc, exp, crowded, other, outside = t / 'doc', t / 'exp', t / 'crowded', t / 'other', t / 'outside'
    for d in (doc / 'figs', doc / 'chapters', exp, crowded, other, outside):
        d.mkdir(parents=True)
    pdf = (b'%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj 2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj '
           b'3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 100 50]>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n')
    (doc / 'Norms.pdf').write_bytes(pdf)
    (doc / 'figs' / 'Plot.pdf').write_bytes(pdf)
    (doc / 'figs' / 'cache.dat').write_text('the document\'s cache\n')
    (doc / 'cache.dat').write_text('the document\'s cache\n')
    (doc / 'File.Log').write_text('the document\'s File.Log\n')
    (doc / 'file.tex').write_text('the document\'s own file.tex\n')
    (doc / 'file.aux').write_text('\\relax\n\\newlabel{own}{{99}{99}}\n')
    (doc / 'TeXShop-document.aux').write_text('not to be cloned\n')
    (outside / 'target.txt').write_text('outside\n')
    os.symlink('../outside', doc / 'outward')
    os.symlink('../../outside/target.txt', doc / 'figs' / 'outward')
    os.symlink('Plot.pdf', doc / 'figs' / 'inward')
    os.symlink('../Norms.pdf', doc / 'figs' / 'updir')
    os.symlink('.', doc / 'relay')
    os.symlink('relay/../../outside/target.txt', doc / 'escape')
    (doc / 'readonly').mkdir()
    (doc / 'readonly' / 'note.txt').write_text('note\n')
    os.symlink(str(outside / 'target.txt'), doc / 'readonly' / 'out')
    os.chmod(doc / 'readonly', 0o555)
    (doc / 'closed').mkdir()
    (doc / 'closed' / 'secret.txt').write_text('secret\n')
    os.chmod(doc / 'closed', 0o000)
    # Written while the document is typeset: the last line is not finished yet.
    (doc / 'half.aux').write_text('\\relax\n\\newlabel{shared}{{3}{7}}\n\\newlabel{half}{{')
    for k in range(5001):
        (crowded / f'item{k}').write_text('')
    run = subprocess.run([str(exe), str(doc), str(exp), str(crowded), str(other)], capture_output=True, text=True)
    detected(run)
    if args.mutation and args.mutation != 'aux-catcode':
        raise SystemExit(f'FAIL: mutation {args.mutation} was not detected')
    if run.returncode:
        raise SystemExit(run.stderr)
    texbin = '/Applications/TeXLive/2026/bin/universal-darwin'
    tex = shutil.which('pdflatex', path=texbin + ':' + os.environ.get('PATH', ''))
    if not tex:
        if args.mutation:
            broken('no pdflatex for the typesetting checks')
        print('SKIP: no pdflatex for the typesetting checks')
        raise SystemExit(0)
    texdir = str(Path(tex).parent)
    # Long lines unbroken, so that the file of an error is whole in TeX's output.
    env = dict(os.environ, PATH=texdir + ':' + os.environ.get('PATH', ''), TEXINPUTS=f'.:{doc}:', max_print_line='100000')
    # The document, typeset twice, writes a real .aux with hyperref, \include and a bibliography.
    (doc / 'chapters' / 'a.tex').write_text('Chapter text.\\label{inchapter}\n')
    (doc / 'main.tex').write_text('\\documentclass{article}\\usepackage{hyperref}\\begin{document}\n'
                                  '\\section{Introduction}\\label{shared}See \\cite{key}.\n\\include{chapters/a}\n'
                                  '\\begin{thebibliography}{9}\\bibitem{key} A. Author.\\end{thebibliography}\n\\end{document}\n')
    for _ in range(2):
        subprocess.run([tex, '-interaction=batchmode', 'main.tex'], cwd=doc, env=env, capture_output=True, timeout=120)
    if not (doc / 'main.aux').exists() or '\\@input{chapters/a.aux}' not in (doc / 'main.aux').read_text():
        broken('the document did not produce a real .aux')
    shutil.rmtree(exp); exp.mkdir()
    again = subprocess.run([str(exe), str(doc), str(exp), str(crowded), str(other)], capture_output=True, text=True)
    if again.returncode:
        if not probe_check_failed(again):
            broken(f'the probe stopped without a failed check (status {again.returncode}): {again.stderr[-500:]}')
        raise SystemExit(again.stderr)
    shutil.copy(doc / 'main.aux', exp / 'TeXShop-document.aux')
    before, outside_before = digest(doc), digest(outside)

    def fragment(body, preamble='\\usepackage{graphicx}\\usepackage{hyperref}', read=True):
        # As typesetScrap writes it: the .aux copy is read on the line of \begin{document}.
        line = read_aux.replace('%@', str(exp / 'TeXShop-document.aux')) if read else ''
        (exp / 'file.tex').write_text('\\documentclass{article}' + preamble + '\n' + line + '\\begin{document}\n' + body + '\n\\end{document}\n')
        for name in ('file.aux', 'file.log', 'file.pdf', 'file.fls', 'file.fdb_latexmk', 'file.out'):
            (exp / name).unlink(missing_ok=True)

    def first_error(output):
        """The error TeX stopped at in `output`: with -file-line-error it starts the line with the file TeX was
        reading and the line, as `<file>:<line>: <message>`; other errors start with `!`. Lines of files read
        start with a parenthesis."""
        return next((line for line in output.splitlines()
                     if line.startswith('!') or not line.startswith(('(', ')')) and re.search(r':\d+: ', line)), None)

    first_runs = []

    def typeset(program, *options):
        result = subprocess.run([shutil.which(program, path=texdir), '-interaction=nonstopmode', '-halt-on-error', '-file-line-error', *options, 'file.tex'],
                                cwd=exp, env=env, capture_output=True, text=True, timeout=240)
        # A TeX error is a failed check; TeX killed by a signal has not typeset at all.
        if result.returncode < 0:
            broken(f'{program} stopped with status {result.returncode}')
        first_runs.append(result)
        return result

    # The TeX programs typeset a fragment that does not read the document's .aux: a missing class,
    # package or cache is a broken setup, not a failed check.
    for program, preamble in (('pdflatex', '\\usepackage{graphicx}\\usepackage{hyperref}'), ('lualatex', '')):
        if program == 'lualatex' and not shutil.which('lualatex', path=texdir):
            continue
        fragment('Plain.', preamble=preamble, read=False)
        plain = typeset(program)
        if plain.returncode:
            broken(f'{program} cannot typeset a fragment without the .aux: {first_error(plain.stdout) or plain.stdout[-500:]}')
    first_runs.clear()

    def log():
        return (exp / 'file.log').read_text(errors='replace')

    def typesetting_checks():
        fragment('\\includegraphics[width=1cm]{./Norms.pdf}\n{\\graphicspath{{./figs/}}\\includegraphics[width=1cm]{Plot.pdf}}\n'
                 'See \\ref{shared} on page \\pageref{inchapter} and \\cite{key}.\n\\include{chapters/a}\n'
                 '\\newwrite\\w\\immediate\\openout\\w=figs/cache.dat \\immediate\\write\\w{TeX}\\immediate\\closeout\\w\n'
                 '\\immediate\\write18{printf shell > cache.dat}\n')
        result = typeset('pdflatex', '-shell-escape')
        assert result.returncode == 0, 'pdflatex typesets the fragment:\n' + result.stdout[-1500:]
        assert 'not found' not in log(), 'images next to the document, also with ./, are found'
        assert 'undefined' not in log().lower(), 'references, page references and citations of the document resolve'
        assert (exp / 'figs' / 'cache.dat').read_text() == 'TeX\n' and (exp / 'cache.dat').read_text() == 'shell', \
            'what TeX and shell commands write goes to the Experiment folder'
        assert digest(doc) == before, 'pdflatex leaves every item of the document\'s folder unchanged'
        if shutil.which('lualatex', path=texdir):
            fragment('\\directlua{local f=assert(io.open("cache.dat","w")); f:write("lua"); f:close()'
                     ' local g=assert(io.open("readonly/out","w")); g:write("lua"); g:close()}See \\ref{shared}.', preamble='')
            result = typeset('lualatex')
            assert result.returncode == 0 and (exp / 'cache.dat').read_text() == 'lua', 'lualatex writes into the Experiment folder'
            assert digest(outside) == outside_before, 'Lua writing to a link of a read-only folder leaves the file elsewhere alone'
            assert digest(doc) == before, 'Lua leaves every item of the document\'s folder unchanged'
        # The Experiment's own file.aux, not the document's of the same name, is read.
        fragment('\\section{A}\\label{own}Own: \\ref{own}.', preamble='')
        for _ in range(2):
            result = typeset('pdflatex')
        assert result.returncode == 0 and '{own}{{1}' in (exp / 'file.aux').read_text(), 'the Experiment reads its own file.aux'
        # latexmk typesets more than once; every run reads the copy of the document's .aux.
        if shutil.which('latexmk', path=texdir):
            fragment('See \\ref{shared}, \\pageref{inchapter} and \\cite{key}. \\section{B}\\label{mine}\\ref{mine}')
            result = subprocess.run([shutil.which('latexmk', path=texdir), '-pdf', '-g', '-interaction=nonstopmode', 'file.tex'],
                                    cwd=exp, env=env, capture_output=True, text=True, timeout=240)
            if result.returncode < 0:
                broken(f'latexmk stopped with status {result.returncode}')
            runs = (result.stdout + result.stderr).count('Run number')
            assert result.returncode == 0 and runs >= 2, f'latexmk typesets more than once ({runs} runs):\n' + result.stdout[-1500:]
            assert 'undefined' not in log().lower(), 'references of the document resolve in the last latexmk run'
        assert digest(doc) == before, 'every item of the document\'s folder is unchanged'

    # A check of the typesetting that fails is a FAIL line.
    try:
        typesetting_checks()
    except AssertionError as failure:
        line = 'FAIL: ' + str(failure).splitlines()[0]
        print(line)
        if args.mutation == 'aux-catcode':
            # The mistake shows where TeX reads the copy of the document's .aux, not anywhere else.
            # TeX stops at its first error, which is a line that starts with the whole path of the .aux copy.
            error = first_error(first_runs[0].stdout) if first_runs else None
            stopped = first_runs and first_runs[0].returncode and re.search(
                '^' + re.escape(str(exp / 'TeXShop-document.aux')) + r':\d+: ', first_runs[0].stdout, re.M)
            if not stopped:
                broken(f'with the mutation aux-catcode TeX did not stop in the copy of the document\'s .aux: {error}')
            print(f'PASS: detected mutation aux-catcode: {line} ({first_runs[0].stdout[stopped.start():].splitlines()[0]})')
            raise SystemExit(0)
        raise SystemExit(1)
    if args.mutation == 'aux-catcode':
        raise SystemExit('FAIL: mutation aux-catcode was not detected')
    # A fragment with an error fails, so that a passing typesetting check means a clean run.
    fragment('\\errmessage{intentional error}', preamble='')
    if typeset('pdflatex').returncode == 0:
        raise SystemExit('FAIL: a TeX error makes the typesetting check fail')
    if digest(doc) != before or digest(outside) != outside_before:
        raise SystemExit('FAIL: modes, links and contents are unchanged')
    print('PASS: Experiment clones the document\'s folder, finds ./ and \\graphicspath files, resolves references of a real .aux '
          'with pdflatex and latexmk, and TeX, Lua and shell writes leave the document\'s folder unchanged')
