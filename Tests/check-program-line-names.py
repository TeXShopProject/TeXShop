#!/usr/bin/env python3
"""The info about the % !TEX TS-program line in Settings tells what typesetting reads.

TSProgramLineInfoItems() in TSPreferences.m lists the built-in names. They must be
exactly the names that -saveFinished:didSave:contextInfo: in TSDocument-Jobs.m
compares the line with (outside comments), and the info must give the number of
lines that typesetting reads and the form of the line it looks for.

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
start = jobs.index('rangeOfString:@"%!TEX TS-program ="')
end = jobs.index('if ((!done) && (fromAlternateTemp))', start)
block = jobs[start:end]
known = re.findall(r'\[programString isEqualToString:@"([^"]+)"\]', block)
if args.mutation:
    known.append(args.mutation)
for form in ['%!TEX TS-program =', '% !TEX TS-program =', '% !TEX program =', '%!TEX program =']:
    assert f'rangeOfString:@"{form}"' in block, f'typesetting reads {form}'
assert 'lowercaseString' in block, 'typesetting compares the name in lower case'
loop = jobs[jobs.rindex('while', 0, start):start]
lines = re.search(r'linesTested < (\d+)', loop)
assert lines, 'typesetting reads a limited number of lines'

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
