#!/usr/bin/env python3
"""The info about the % !TEX TS-program line in Settings tells what typesetting reads.

TSProgramLineInfoItems() in TSPreferences.m lists the built-in names. They must be
exactly the names that +knownProgramLineNameInSource:engineTitles: in TSDocument-Jobs.m
accepts (outside comments), which -saveFinished:didSave:contextInfo: handles and with
which Experiment reads the line too, and the info must give the number of lines that
typesetting reads and the form of the line it looks for.

  --mutation NAME   check a copy of TSDocument-Jobs.m that knows NAME as well,
                    which must fail"""
from pathlib import Path
import argparse, re, sys

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--mutation')
args = parser.parse_args()


def without_comments(text):
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    return re.sub(r'//[^\n]*', '', text)


jobs = without_comments((root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text())
# The names a line may give, which +knownProgramLineNameInSource:engineTitles: accepts besides engine names.
names = jobs[jobs.index('static NSArray<NSString *> *TSProgramLineBuiltInNames(void)'):]
names = names[:names.index('\n}\n')]
known = re.findall(r'@"([^"]+)"', names)
if args.mutation:
    known.append(args.mutation)
scan = jobs[jobs.index('+ (NSString *) knownProgramLineNameInSource:'):]
scan = scan[:scan.index('\n}\n')]
for form in ['%!TEX TS-program =', '% !TEX TS-program =', '% !TEX program =', '%!TEX program =']:
    assert f'@"{form}"' in scan, f'typesetting reads {form}'
assert 'lowercaseString' in scan, 'typesetting compares the name in lower case'
assert 'TSProgramLineBuiltInNames()' in scan, 'the scan accepts the built-in names'
lines = re.search(r'linesTested < (\d+)', scan)
assert lines, 'typesetting reads a limited number of lines'
# Typesetting does something with each name the scan accepts.
start = jobs.index('programString = [TSDocument knownProgramLineNameInSource:theSource')
block = jobs[start:jobs.index('if ((!done) && (fromAlternateTemp))', start)]
handled = re.findall(r'\[programString isEqualToString:@"([^"]+)"\]', block)
assert sorted(handled) == sorted(set(known) - {args.mutation}), f'typesetting handles {sorted(handled)}, the scan accepts {sorted(known)}'
# Experiment reads the line with the same scan.
scrap = without_comments((root / 'Sources/Document/TSDocument-Scrap.m').read_text())
assert 'knownProgramLineNameInSource:' in scrap and 'TS-program =' not in scrap, 'Experiment reads the line as typesetting does'

# An engine file that the root's window does not list is reported where typesetting starts, after the line
# and the Alternate Engine had their say, and before anything is asked or started.
complete = jobs[jobs.index('- (void) completeSaveFinished'):]
guard = complete.find('if (whichEngineLocal > [programButton numberOfItems]) {')
assert 0 <= guard < complete.index('annotationsLetTypesetStart'), 'an engine file not listed stops before typesetting starts'
assert complete.index('whichEngineLocal = useTempEngine ? tempEngine : whichEngine;') < guard, 'the guard reads the final engine'

preferences = (root / 'Sources/Settings/TSPreferences.m').read_text()
items = preferences[preferences.index('NSArray<NSArray<NSString *> *> *TSProgramLineInfoItems(void)\n{'):]
items = items[:items.index('\n}\n')]
listed = re.findall(r'@\[@"([a-z]+)", @"catalog\.typesetting\.', items)
assert len(listed) == len(set(listed)), f'each name once: {listed}'
if sorted(listed) != sorted(set(known)):
    sys.exit(f'FAIL: the info lists {sorted(listed)}, typesetting knows {sorted(set(known))}')
english = (root / 'Resources/Interfaces/en.lproj/Localizable.strings').read_text()
assert f'one of the first {lines.group(1)} lines' in items and f'one of the first {lines.group(1)} lines' in english, \
    f'the info says that typesetting reads the first {lines.group(1)} lines'
examples = re.findall(r'for \(NSString \*engine in @\[([^\]]*)\]\)', items)
assert len(examples) == 1, 'the info gives examples of engine files'
for engine in re.findall(r'@"([^"]+)"', examples[0]):
    assert (root / 'Resources/TeXShop/Engines' / f'{engine}.engine').is_file(), f'{engine}.engine comes with TeXShop'
print(f'PASS: the info lists the {len(listed)} names that typesetting knows, the first {lines.group(1)} lines, and engine files that come with TeXShop')
