#!/usr/bin/env python3
"""TeX options as the engines write them, and the Shell Escape confirmation.

The usage of pdfTeX, XeTeX and the other web2c engines writes -file-line-error, -synctex=1 and
-shell-escape with one hyphen, that of LuaTeX with two; every engine accepts both. The factory
commands and the profiles follow the usage; settings written with the other number of hyphens still
match a profile. Confirm Shell Escape notices -shell-escape and --shell-escape (not -no-shell-escape),
and Omit Shell Escape removes either; a run from a script adds -interaction=nonstopmode with the
hyphens of its engine. Commands are read as TeXShop runs them: a second program compares
TSTeXCommandArguments with -[TSDocument separate:into:] taken from TSDocument-Jobs.m. A probe
compiled against Sources/Typesetting/TSTeXOptions.h checks the helpers; static checks cover
TSDocument-Jobs.m and the factory defaults; both copies of Manual.pdf are read with PDFKit, which is
required (--without-pdf-reader shows that the harness then fails). With --mutation NAME the
harness runs mutated sources and must fail; --mutations runs them all. A probe or reader that ends
without a failed check stops the harness as broken, not failed (--silent-probe shows it)."""
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
from mutation_outcome import BROKEN, broken, not_made, probe_check_failed, report

root = Path(__file__).resolve().parents[1]
HEADER = 'Sources/Typesetting/TSTeXOptions.h'
JOBS = 'Sources/Typesetting/TSDocument-Jobs.m'
MUTATIONS = {
    # Only --shell-escape is noticed again.
    'two-hyphens-only': (HEADER, '[value isEqualToString:@"-shell-escape"] || ', ''),
    # A path, a quoted file name or a longer name that contains the option counts as the option.
    'loose-boundaries': (HEADER, '        if (TSTeXArgumentIsShellEscape(argument))\n            return YES;',
                         '        if ([argument[TSTeXArgumentValue] containsString:@"-shell-escape"])\n            return YES;'),
    # A command started through env is not seen as LuaTeX.
    'env-ignored': (HEADER, '        if (!afterEnv && [name isEqualToString:@"env"]) { afterEnv = YES; continue; }\n', ''),
    # env -u NAME: NAME is taken for the program.
    'env-values': (HEADER, '            if ([withValue containsObject:word]) { if (words.count) [words removeObjectAtIndex:0]; continue; }\n', ''),
    # Options inside paths and longer names are written with one hyphen for the comparison too.
    'normalize-anywhere': (HEADER, '@"^--(?:(?:no-)?(?:file-line-error|shell-escape)|synctex=-?\\\\d+|interaction=[a-z]+)$"',
                           '@"--(?:(?:no-)?(?:file-line-error|shell-escape)|synctex=-?\\\\d+|interaction=[a-z]+)"'),
    # The commands inside any -e option are read, not only those given to latexmk.
    'latexmk-any-program': (HEADER, '    if (![TSTeXCommandProgram(command).lowercaseString hasPrefix:@"latexmk"])\n        return arguments;\n', ''),
    # The space that joins the words inside quotes is not given a place in the command.
    'joined-offsets': (HEADER, '                [middleOffsets addObject:@(location - 1)];\n', ''),
    # Words are split at every space, quotes or not.
    'quotes-ignored': (HEADER, "            } else if ([word characterAtIndex:0] == '\"') {", "            } else if (NO) {"),
    # Every setting given with -e is read as a TeX command.
    'any-latexmk-setting': (HEADER, '\\\\$(?:pdf|lua|xe|dvilua|hi)?latex\\\\s*=', '\\\\$\\\\w+\\\\s*='),
    # Quotes inside latexmk's commands are not read as a shell reads them.
    'shell-quotes-ignored': (HEADER, "        if (quote == 0 && (c == '\"' || c == '\\''))", "        if (NO)"),
    # env -S is split at blanks with its quotes kept.
    'env-split-raw': (HEADER, '                for (NSDictionary *w in TSTeXShellWords(string, NSMakeRange(0, string.length)))\n                    [inner addObject:TSTeXWordValue(w)];',
                      '                [inner addObjectsFromArray:[string componentsSeparatedByString:@" "]];'),
    # DVI LuaTeX is not seen as LuaTeX.
    'dvilua-ignored': (HEADER, ' || [program hasPrefix:@"dvilua"]', ''),
    # The \\_ of macOS env -S is not a blank.
    'env-blank-escape': (HEADER, '                string = [string stringByReplacingOccurrencesOfString:@"\\\\_" withString:@" "];\n', ''),
    # Every engine gets two hyphens.
    'two-for-all': (HEADER, '    return TSTeXCommandRunsLuaTeX(command) ? @"--" : @"-";', '    return @"--";'),
    # The confirmation looks for --shell-escape only.
    'confirmation-old': (JOBS, '		if (! TSTeXCommandHasShellEscape(myEngine))\n			warningGiven = YES;',
                         '		if ([myEngine rangeOfString:@"--shell-escape"].location == NSNotFound)\n			warningGiven = YES;'),
    # A script run adds --interaction for every engine.
    'interaction-two': (JOBS, '[myEngine stringByAppendingFormat:@" %@interaction=nonstopmode ", TSTeXOptionDashes(myEngine)]',
                        '[myEngine stringByAppendingString:@" --interaction=nonstopmode "]'),
}

SPLIT = r'''
#import <Foundation/Foundation.h>
#import "TSTeXOptions.h"
@interface Splitter : NSObject @end
@implementation Splitter
SEPARATE
@end
int main(void) {
    int failures = 0;
    @autoreleasepool {
        Splitter *s = [Splitter new];
        for (NSString *c in @[@"pdflatex -file-line-error -synctex=1", @"  pdflatex  a   b ", @"prog \"a b\" c \"d\"", @"bibtex \"", @"bibtex \" x\"",
                              @"pdflatex -output-directory=\"Sample --file-line-error records\"", @"pdflatex \"-output-directory=Sample  --x  records\" y",
                              @"latexmk -e \"$pdflatex=q/pdflatex  -shell-escape/\"", @"a \"b \"c d\" e", @"a \"\" b", @"a \"open never closed", @"\"quoted program\" x", @""]) {
            // An exception raised while a command is read is a failed check of that command.
            @try {
            NSMutableArray *args = [NSMutableArray array];
            NSString *program = [s separate:c into:args];
            NSArray *mine = TSTeXCommandArguments(c);
            NSMutableArray *values = [NSMutableArray array];
            for (NSDictionary *a in mine) [values addObject:a[TSTeXArgumentValue]];
            NSMutableArray *theirs = [NSMutableArray array];
            if (program) { [theirs addObject:program]; [theirs addObjectsFromArray:args]; }
            if (![values isEqualToArray:theirs]) { printf("FAIL: %s: separate:into: gives %s, TSTeXCommandArguments %s\n", c.UTF8String, theirs.description.UTF8String, values.description.UTF8String); failures++; }
            for (NSDictionary *a in mine) {
                NSArray *offsets = a[TSTeXArgumentOffsets]; NSString *v = a[TSTeXArgumentValue];
                for (NSUInteger i = 0; i < v.length; i++) {
                    unichar at = [c characterAtIndex:[offsets[i] unsignedIntegerValue]];
                    if (at != [v characterAtIndex:i]) { printf("FAIL: %s: character %lu of %s is not where it is said to be\n", c.UTF8String, (unsigned long)i, v.UTF8String); failures++; break; }
                }
            }
            } @catch (NSException *e) {
                printf("FAIL: %s: reading it raised %s\n", c.UTF8String, e.reason.UTF8String); failures++;
            }
        }
    }
    return failures ? 1 : 0;
}
'''

READ_PDF = r'''
#import <PDFKit/PDFKit.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        PDFDocument *document = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:@(argv[1])]];
        if (document == nil || document.pageCount == 0) return 2;
        for (NSUInteger i = 0; i < document.pageCount; i++) printf("%s\n", ([document pageAtIndex:i].string ?: @"").UTF8String);
    }
    return 0;
}
'''

PROBE = r'''
#import <Foundation/Foundation.h>
#import "TSTeXOptions.h"
static int failures = 0;
static void check(BOOL ok, NSString *what) { if (!ok) { printf("FAIL: %s\n", what.UTF8String); failures++; } }
int main(void) {
    // An exception raised by a helper is a failed check.
    @try {
    @autoreleasepool {
        for (NSString *c in @[@"pdflatex -shell-escape -file-line-error", @"pdflatex --shell-escape", @"xelatex -file-line-error -shell-escape",
                              @"latexmk -pdf -e \"$pdflatex=q/pdflatex -shell-escape/\"", @"pdflatex \"-shell-escape\" x"])
            check(TSTeXCommandHasShellEscape(c), [NSString stringWithFormat:@"shell escape noticed in %@", c]);
        for (NSString *c in @[@"pdflatex -no-shell-escape", @"pdflatex --no-shell-escape", @"pdflatex -file-line-error -synctex=1",
                              @"pdflatex -shell-escaped", @"my-shell-escape-engine x", @""])
            check(!TSTeXCommandHasShellEscape(c), [NSString stringWithFormat:@"no shell escape in %@", c]);
        check([TSTeXCommandWithoutShellEscape(@"pdflatex -shell-escape -file-line-error") isEqualToString:@"pdflatex  -file-line-error"], @"-shell-escape removed");
        check([TSTeXCommandWithoutShellEscape(@"lualatex --shell-escape --synctex=1") isEqualToString:@"lualatex  --synctex=1"], @"--shell-escape removed");
        check([TSTeXCommandWithoutShellEscape(@"pdflatex -no-shell-escape") isEqualToString:@"pdflatex -no-shell-escape"], @"-no-shell-escape kept");
        check([TSTeXCommandWithoutShellEscape(@"pdflatex \"-shell-escape\" x") isEqualToString:@"pdflatex  x"], @"a quoted -shell-escape goes with its quotes");
        check([TSTeXCommandWithoutShellEscape(@"latexmk -e \"$pdflatex=q/pdflatex -shell-escape/\"") isEqualToString:@"latexmk -e \"$pdflatex=q/pdflatex /\""], @"inside latexmk");
        for (NSString *c in @[@"pdflatex -output-directory=/tmp/-shell-escape x", @"pdflatex -kpathsea-debug=-shell-escape", @"pdflatex x/-shell-escape/y", @"pdflatex --shell-escape-extra"])
            check(!TSTeXCommandHasShellEscape(c), [NSString stringWithFormat:@"no shell escape in a path or longer name: %@", c]);
        check([TSTeXCommandWithoutShellEscape(@"pdflatex -output-directory=/tmp/-shell-escape -shell-escape x") isEqualToString:@"pdflatex -output-directory=/tmp/-shell-escape  x"], @"only the argument is removed, not the path");
        for (NSString *c in @[@"pdflatex --file-line-error-extra", @"pdflatex -output-directory=/x/--file-line-error", @"pdflatex --synctex=abc"])
            check([TSTeXCommandWithOneHyphenOptions(c) isEqualToString:c], [NSString stringWithFormat:@"other names, values and paths unchanged: %@", c]);
        for (NSString *c in @[@"lualatex -file-line-error", @"luatex x", @"/Library/TeX/texbin/luahbtex x", @"  lualatex-dev x", @"env TEXINPUTS=. lualatex x", @"/usr/bin/env -i lualatex x"])
            check([TSTeXOptionDashes(c) isEqualToString:@"--"], [NSString stringWithFormat:@"two hyphens for %@", c]);
        for (NSString *c in @[@"pdflatex x", @"xelatex x", @"platex x", @"latexmk -lualatex", @"ptex2pdf -l", @"uplatex", @"env LUAINPUTS=x pdflatex y"])
            check([TSTeXOptionDashes(c) isEqualToString:@"-"], [NSString stringWithFormat:@"one hyphen for %@", c]);
        check([TSTeXCommandWithOneHyphenOptions(@"pdflatex --file-line-error --synctex=1") isEqualToString:@"pdflatex -file-line-error -synctex=1"], @"former profile command compared with one hyphen");
        check([TSTeXCommandWithOneHyphenOptions(@"latexmk -e \"$lualatex=q/lualatex --synctex=1 --file-line-error/\"") isEqualToString:@"latexmk -e \"$lualatex=q/lualatex -synctex=1 -file-line-error/\""], @"inside latexmk too");
        check([TSTeXCommandWithOneHyphenOptions(@"simpdftex latex --maxpfb --extratexopts \"-file-line-error\"") isEqualToString:@"simpdftex latex --maxpfb --extratexopts \"-file-line-error\""], @"options of simpdftex kept");
        // Commands are read as TeXShop runs them (separate:into:): a word that starts with a quote runs to one that ends with it.
        for (NSString *c in @[@"pdflatex \"my -shell-escape file.tex\"", @"pdflatex \"my --shell-escape\"", @"pdflatex -e \"$pdflatex=q/pdflatex -shell-escape/\"",
                              @"pdflatex -pdflatex=\"pdflatex -shell-escape\""])
            check(!TSTeXCommandHasShellEscape(c), [NSString stringWithFormat:@"no shell escape inside a quoted argument: %@", c]);
        check([TSTeXCommandWithoutShellEscape(@"pdflatex \"my -shell-escape file\" -shell-escape x") isEqualToString:@"pdflatex \"my -shell-escape file\"  x"], @"a quoted file name is kept");
        check([TSTeXCommandWithOneHyphenOptions(@"pdflatex \"-output-directory=Sample --file-line-error records\" --file-line-error") isEqualToString:@"pdflatex \"-output-directory=Sample --file-line-error records\" -file-line-error"], @"a quoted directory name is kept");
        // A quote inside a word does not open an argument for TeXShop: here --file-line-error reaches TeX as an argument of its own.
        check([TSTeXCommandWithOneHyphenOptions(@"pdflatex -output-directory=\"Sample --file-line-error records\"") isEqualToString:@"pdflatex -output-directory=\"Sample -file-line-error records\""], @"an argument TeXShop passes on its own is compared as one");
        for (NSString *c in @[@"latexmk -pdf -pdflatex=\"pdflatex -shell-escape %O %S\"", @"latexmk -e \"$pdflatex=q/pdflatex  -shell-escape/\"", @"latexmk -e \"$lualatex=q/lualatex '--shell-escape'/\""])
            check(TSTeXCommandHasShellEscape(c), [NSString stringWithFormat:@"shell escape noticed in a command latexmk runs: %@", c]);
        check([TSTeXCommandWithoutShellEscape(@"latexmk -e \"$pdflatex=q/pdflatex  -shell-escape  -synctex=1/\"") isEqualToString:@"latexmk -e \"$pdflatex=q/pdflatex    -synctex=1/\""], @"removed where the quoted words were joined");
        check([TSTeXCommandWithoutShellEscape(@"latexmk -pdflatex=\"pdflatex -shell-escape %O %S\"") isEqualToString:@"latexmk -pdflatex=\"pdflatex  %O %S\""], @"removed from -pdflatex=");
        check([TSTeXCommandWithOneHyphenOptions(@"latexmk -e \"$lualatex=q/lualatex  --synctex=1/\"") isEqualToString:@"latexmk -e \"$lualatex=q/lualatex  -synctex=1/\""], @"compared where the quoted words were joined");
        for (NSString *c in @[@"/usr/bin/env -u TEXINPUTS lualatex x", @"env -P /usr/bin lualatex", @"env -S lualatex x", @"env -i -u A -u B LUA=1 lualatex"])
            check([TSTeXOptionDashes(c) isEqualToString:@"--"], [NSString stringWithFormat:@"two hyphens past the options of env: %@", c]);
        check([TSTeXCommandProgram(@"/usr/bin/env -u TEXINPUTS pdflatex") isEqualToString:@"pdflatex"], @"env -u takes a name");
        // latexmk: only the settings that name a TeX command are TeX commands; others, like $out_dir, are kept as they are.
        for (NSString *c in @[@"latexmk -e \"$out_dir=q/build --file-line-error x/\"", @"latexmk -e \"$pdf_previewer=q/open -a Skim --synctex=1/\""])
            check([TSTeXCommandWithOneHyphenOptions(c) isEqualToString:c], [NSString stringWithFormat:@"a latexmk setting that is not a TeX command is kept: %@", c]);
        check(!TSTeXCommandHasShellEscape(@"latexmk -e \"$out_dir=q/a -shell-escape/\""), @"no shell escape in $out_dir");
        // Inside a command latexmk runs, quotes may start inside a word, as in a shell.
        check([TSTeXCommandWithOneHyphenOptions(@"latexmk -e \"$pdflatex=q/pdflatex -output-directory='a --file-line-error b' --file-line-error/\"")
               isEqualToString:@"latexmk -e \"$pdflatex=q/pdflatex -output-directory='a --file-line-error b' -file-line-error/\""], @"a quoted directory inside latexmk's command is kept");
        check(!TSTeXCommandHasShellEscape(@"latexmk -e \"$pdflatex=q/pdflatex -jobname='x -shell-escape'/\""), @"no shell escape inside a quoted value of latexmk's command");
        check([TSTeXCommandWithoutShellEscape(@"latexmk -e \"$pdflatex=q/pdflatex -shell-''escape x/\"") isEqualToString:@"latexmk -e \"$pdflatex=q/pdflatex  x/\""], @"a shell word with quotes inside is the option");
        for (NSString *c in @[@"env -S 'lualatex' x", @"env -S 'lualatex -x' y", @"env -S TEXINPUTS=.\\_lualatex x", @"dviluatex x", @"dvilualatex x", @"dvilualatex-dev x"])
            check([TSTeXOptionDashes(c) isEqualToString:@"--"], [NSString stringWithFormat:@"two hyphens (env -S read as a shell does, DVI LuaTeX): %@", c]);
    }
    } @catch (NSException *e) {
        check(NO, [NSString stringWithFormat:@"a helper raised %@", e.reason]);
    }
    return failures ? 1 : 0;
}
'''

failures = []
WITHOUT_PDF_READER = False


def check(ok, message):
    if not ok:
        failures.append(message)


def run(texts):
    jobs = texts[JOBS]
    check('if (! TSTeXCommandHasShellEscape(myEngine))\n\t\t\twarningGiven = YES;' in jobs, 'the confirmation notices both spellings')
    check('myEngine = TSTeXCommandWithoutShellEscape(myEngine);' in jobs, 'Omit Shell Escape removes either spelling')
    check('[myEngine stringByAppendingFormat:@" %@interaction=nonstopmode ", TSTeXOptionDashes(myEngine)]' in jobs, 'a script run adds -interaction with the hyphens of its engine')
    check('--shell-escape"' not in jobs, 'no search for --shell-escape alone')
    factory = plistlib.loads((root / 'Resources/Defaults/FactoryDefaults.plist').read_bytes())
    check(factory.get('LatexCommand') == 'pdflatex -file-line-error -synctex=1', f"factory LaTeX command: {factory.get('LatexCommand')!r}")
    check(factory.get('TexCommand') == 'pdftex -file-line-error -synctex=1', f"factory TeX command: {factory.get('TexCommand')!r}")
    for note in sorted((root / 'Resources/Interfaces').glob('*.lproj/SettingsCategories.strings')):
        line = [l for l in note.read_text(encoding='utf-8').splitlines() if l.startswith('"catalog.typesetting.4.2.note"')]
        check(line and '-shell-escape' in line[0] and '--shell-escape' not in line[0], f'{note.parent.name}: the note writes -shell-escape: {line}')
    with tempfile.TemporaryDirectory(prefix='tex-options-') as tmp:
        tmp = Path(tmp)
        (tmp / 'h').mkdir()
        (tmp / 'h/TSTeXOptions.h').write_text(texts[HEADER])
        (tmp / 'probe.m').write_text(texts['PROBE'])
        built = subprocess.run(['clang', '-fobjc-arc', '-framework', 'Foundation', '-I', str(tmp / 'h'), str(tmp / 'probe.m'), '-o', str(tmp / 'probe')], capture_output=True, text=True)
        if built.returncode:
            broken('the probe did not compile: ' + built.stderr[-1500:])
        # TSTeXCommandArguments reads a command as -[TSDocument separate:into:] does.
        start = texts[JOBS].index('- (NSString *) separate: (NSString *)myEngine into:(NSMutableArray *)args')
        (tmp / 'split.m').write_text(SPLIT.replace('SEPARATE', texts[JOBS][start:texts[JOBS].index('\n}\n', start) + 3]))
        built = subprocess.run(['clang', '-fobjc-arc', '-framework', 'Foundation', '-I', str(tmp / 'h'), str(tmp / 'split.m'), '-o', str(tmp / 'split')], capture_output=True, text=True)
        if built.returncode:
            broken('the comparison with separate:into: did not compile: ' + built.stderr[-1500:])
        else:
            split = subprocess.run([str(tmp / 'split')], capture_output=True, text=True, timeout=60)
            probe_failures('the comparison with separate:into:', split)
        # The manual writes LuaTeX's form with two ASCII hyphens (TeX would join -- into a dash), in both copies. PDFKit reads
        # the text, as Preview would; a reader that cannot be built or run fails the harness instead of skipping the check.
        (tmp / 'read.m').write_text(READ_PDF)
        built = subprocess.run(['clang', '-fobjc-arc', '-framework', 'PDFKit', '-framework', 'Foundation', str(tmp / 'read.m'), '-o', str(tmp / 'read')], capture_output=True, text=True)
        if WITHOUT_PDF_READER or built.returncode:
            broken('the PDF reader could not be built, so Manual.pdf was not checked: ' + ('hidden by --without-pdf-reader' if WITHOUT_PDF_READER else built.stderr[-800:]))
        else:
            for copy in ('DocumentSources/Manual Source/Manual.pdf', 'Resources/Interfaces/Base.lproj/Manual.pdf'):
                read = subprocess.run([str(tmp / 'read'), str(root / copy)], capture_output=True, text=True, timeout=120)
                if read.returncode:
                    broken(f'the PDF reader could not read {copy} (status {read.returncode}): {read.stderr[-500:]}')
                text = ' '.join(read.stdout.split())
                check('LuaTeX writes them with two (--file-line-error)' in text,
                      f'{copy}: LuaTeX writes them with two (--file-line-error), in ASCII')
        out = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=60)
        probe_failures('the probe', out)


def probe_failures(what, result):
    """Adds the FAIL lines of a probe that ended because its checks failed. A probe that ends with
    another status, or without a FAIL line, stops the harness as broken: its checks did not run."""
    lines = result.stdout.splitlines()
    if result.returncode == 0:
        if lines:
            failures.append(f'{what} printed {lines[0]!r} but ended with status 0')
        return
    if result.returncode != 1 or not probe_check_failed(result):
        broken(f'{what} ended with status {result.returncode} without a failed check: {(result.stdout + result.stderr)[-500:]}')
    failures.extend(line[6:] if line.startswith('FAIL: ') else line for line in lines)


def main():
    args = sys.argv[1:]
    if args == ['--mutations']:
        bad = [name for name in MUTATIONS
               if not report(name, subprocess.run([sys.executable, __file__, '--mutation', name], capture_output=True, text=True))]
        # Without a PDF reader the manual cannot be read, and the harness fails rather than skip it.
        r = subprocess.run([sys.executable, __file__, '--without-pdf-reader'], capture_output=True, text=True)
        print(('PASS: fails' if r.returncode == BROKEN else 'FAIL: does not stop') + ' without a PDF reader: ' + ((r.stderr or r.stdout).strip().splitlines() or [''])[-1])
        if r.returncode != BROKEN:
            bad.append('without-pdf-reader')
        # A probe that ends without a failed check stops the harness as broken; it is not a detection.
        r = subprocess.run([sys.executable, __file__, '--silent-probe'], capture_output=True, text=True)
        print(('PASS: stops as broken' if r.returncode == BROKEN else f'FAIL: does not stop as broken (status {r.returncode})')
              + ' when the probe ends silently: ' + ((r.stderr or r.stdout).strip().splitlines() or [''])[-1])
        if r.returncode != BROKEN:
            bad.append('silent-probe')
        sys.exit(1 if bad else 0)
    global WITHOUT_PDF_READER
    if args == ['--without-pdf-reader']:
        WITHOUT_PDF_READER, args = True, []
    texts = {p: (root / p).read_text(encoding='utf-8') for p in (HEADER, JOBS)}
    texts['PROBE'] = PROBE
    if args == ['--silent-probe']:
        args = []
        if PROBE.count('    return failures ? 1 : 0;') != 1:
            not_made('silent-probe', 'the end of the probe is not in one place')
        texts['PROBE'] = PROBE.replace('    return failures ? 1 : 0;', '    return 7;')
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
    print('PASS: TeX options are written as the engines write them; Confirm Shell Escape notices -shell-escape and --shell-escape')


if __name__ == '__main__':
    main()
