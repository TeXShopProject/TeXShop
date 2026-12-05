#!/usr/bin/env python3
"""The alert shown when typesetting finds no TeX says what to do, in all twelve languages.

A command named without a folder is looked for in the TeX folder of Settings. When that folder
has no TeX (no kpsewhich), the alert asks for the latest TeX Live or MacTeX, then names
Settings > Typesetting, the Engine Profile menu and Detect Paths, in that order, with the names
the Settings window shows in each language. When TeX is there, or the command has a path (a
Personal Script, say), the alert shows the program looked for and asks to correct the command
in Settings > Typesetting. The older texts (the /Library/TeX/texbin link, TeX
Wiki, MacTeX 2015) are gone from the code and from every strings file.

Compiles Sources/Typesetting/TSMissingProgram.inc into a small command-line probe and runs
it; nothing else is launched and no alert is shown.

  --mutation NAME   check that the test fails with a known mistake
"""
from pathlib import Path
import argparse
import json
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = ('en', 'ja', 'de', 'es', 'fr', 'it', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN')
KEY = ('Install the latest TeX Live or MacTeX. Then, in Settings > Typesetting, '
       'choose a profile from Engine Profile, and then choose Detect Paths.')
PATH_KEY = '%@ was not found. Correct the command in Settings > Typesetting.'
OLD_KEYS = ('The link /Library/TeX/texbin does not exist.', 'TeXShop is a front end for TeX')
OLD_WORDS = re.compile(r'texbin|tug\.org|texwiki|TeX Wiki|BasicTeX|Basic TeX|2015|%@|https?:', re.I)
# Engines and tools are never listed in the text.
ENGINES = re.compile(r'pdf(?:la)?tex|lua(?:la)?tex|xe(?:la)?tex|u?p(?:la)?tex|latexmk|ghostscript', re.I)
# The word for "latest" in each language.
LATEST = {'en': 'latest', 'ja': '最新版', 'de': 'neueste', 'es': 'más reciente', 'fr': 'dernière',
          'it': 'più recente', 'ko': '최신', 'nl': 'nieuwste', 'pt': 'mais recente',
          'pt-PT': 'mais recente', 'ro': 'cea mai recentă', 'zh_CN': '最新'}

MUTATIONS = {
    'old-key-kept': 'the old texbin key stays in ja',
    'language-missing': 'ro has no new key',
    'order-swapped': 'ja names Detect Paths before the profile menu',
    'stale-profile-name': 'de names the profile menu by another name',
    'code-old-key': 'the code still asks for the old key',
    'url-left': 'fr keeps the MacTeX web address',
    'path-as-tex': 'a command given with its path gets the TeX text',
    'tex-as-path': 'a command without a folder gets the path text',
    'relative-path-as-name': 'a relative path like scripts/mylatex counts as a bare name',
    'tex-folder-ignored': 'a missing bare name gets the TeX text although TeX is in the folder',
    'dead-alert': 'the alert is never shown',
    'always-executable': 'the executable check is overridden before the alert',
    'path-key-missing': 'ko has no text for a command given with its path',
}
parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()


def strings(path):
    return json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(path)]))


def lproj(language):
    return ROOT / 'Resources/Interfaces' / f'{language}.lproj'


tables = {language: strings(lproj(language) / 'Localizable.strings') for language in LANGUAGES}
categories = {language: strings(lproj('Base' if language == 'en' else language) / 'SettingsCategories.strings')
              for language in LANGUAGES}
code = (ROOT / 'Sources/Typesetting/TSDocument-Jobs.m').read_text()
advice = (ROOT / 'Sources/Typesetting/TSMissingProgram.inc').read_text()
raw = {language: (lproj(language) / 'Localizable.strings').read_text() for language in LANGUAGES}

if args.mutation == 'old-key-kept':
    tables['ja'][OLD_KEYS[0] + ' To fix this, …'] = '/Library/TeX/texbinが見つかりません。'
    raw['ja'] += '\n"The link /Library/TeX/texbin does not exist. …" = "…";\n'
elif args.mutation == 'language-missing':
    del tables['ro'][KEY]
elif args.mutation == 'order-swapped':
    tables['ja'][KEY] = 'TeX LiveかMacTeXの最新版をインストールしてください。そのあと、設定の「タイプセット」で「パスの自動検出」を選び、「エンジンのプロファイル」からプロファイルを選んでください。'
elif args.mutation == 'stale-profile-name':
    tables['de'][KEY] = tables['de'][KEY].replace('Engine-Profil', 'Profil')
elif args.mutation == 'code-old-key':
    advice = advice.replace(f'NSLocalizedString(@"{KEY}"', 'NSLocalizedString(@"The link /Library/TeX/texbin does not exist. To fix this, go to https://tug.org/mactex and install MacTeX or Basic TeX (2015 or later)."', 1)
elif args.mutation == 'url-left':
    tables['fr'][KEY] += ' https://tug.org/mactex'
elif args.mutation == 'path-as-tex':
    advice = advice.replace('[command hasPrefix:@"~"] || [command containsString:@"/"]', 'NO', 1)
elif args.mutation == 'tex-as-path':
    advice = advice.replace('BOOL givenWithPath = ', 'BOOL givenWithPath = command.length > 0 || ', 1)
elif args.mutation == 'relative-path-as-name':
    advice = advice.replace('[command containsString:@"/"]', '[command hasPrefix:@"/"]', 1)
elif args.mutation == 'tex-folder-ignored':
    advice = advice.replace('BOOL texInFolder = ', 'BOOL texInFolder = NO && ', 1)
elif args.mutation == 'always-executable':
    code = code.replace('\n\tif (filename == nil || [filename length] == 0 || isExecutable == FALSE) {', '\n\tisExecutable = TRUE;\n\tif (filename == nil || [filename length] == 0 || isExecutable == FALSE) {', 1)
elif args.mutation == 'dead-alert':
    code = code.replace('isExecutable == FALSE) {\n        NSBeginAlertSheet', 'isExecutable == FALSE) {\n        if (NO) NSBeginAlertSheet', 1)
elif args.mutation == 'path-key-missing':
    del tables['ko'][PATH_KEY]

failures = []

def check(ok, message):
    if not ok:
        failures.append(message)

# The code: the alert after the executable check asks TSMissingProgramAdvice, and no old key is left.
check('#include "TSMissingProgram.inc"' in code, 'TSDocument-Jobs.m includes TSMissingProgram.inc')
check(advice.count(f'NSLocalizedString(@"{KEY}"') == 1 and advice.count(f'NSLocalizedString(@"{PATH_KEY}"') == 1,
      'TSMissingProgram.inc asks for both keys once')
for old in OLD_KEYS:
    check(old not in code and old not in advice, f'the code still holds “{old}”')
branch = re.search(r'\n\telse\n\t\tisExecutable = \[\[NSFileManager defaultManager\] isExecutableFileAtPath: filename\];\n'
                   r'\tif \(filename == nil \|\| \[filename length\] == 0 \|\| isExecutable == FALSE\) \{\n'
                   r'        NSBeginAlertSheet\(NSLocalizedString\(@"Can\'t find required tool\.", @"Can\'t find required tool\."\),\n'
                   r'\s+nil, nil, nil, \[textView window\], nil, nil, nil, nil, @"%@",\n'
                   r'\s+TSMissingProgramAdvice\(leafname, filename, \[SUD stringForKey:TetexBinPath\]\)\);\n\s+return FALSE;\n\s+\}', code)
check(branch is not None, 'the failed executable check shows TSMissingProgramAdvice(leafname, filename, TeX folder) and stops')

# The choice itself, compiled and run outside the app: NSLocalizedString gives back the key.
PROBE = r"""
#import <Foundation/Foundation.h>
#include "TSMissingProgram.inc"
int main(int argc, char **argv) { @autoreleasepool {
    for (int i = 1; i + 2 < argc; i += 3) {
        NSString *command = @(argv[i]), *program = @(argv[i + 1]), *folder = @(argv[i + 2]);
        printf("%s\n", TSMissingProgramAdvice([command isEqual:@"(nil)"] ? nil : command, program, folder).UTF8String);
    }
}}
"""
def path_text(program):
    return PATH_KEY.replace('%@', program)
with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    folders = {'tex': temp / 'tex', 'none': temp / 'none', 'noexec': temp / 'noexec', 'missing': temp / 'missing'}
    for name in ('tex', 'none', 'noexec'):
        folders[name].mkdir()
    (folders['tex'] / 'kpsewhich').write_text('#!/bin/sh\n'); (folders['tex'] / 'kpsewhich').chmod(0o755)
    (folders['noexec'] / 'kpsewhich').write_text('#!/bin/sh\n'); (folders['noexec'] / 'kpsewhich').chmod(0o644)
    F = {name: str(folder) for name, folder in folders.items()}
    F[''] = ''
    CASES = [
        # No TeX in the folder of Settings: install TeX, choose a profile, Detect Paths.
        ('pdflatex', F['none'] + '/pdflatex', F['none'], KEY),
        ('ptex2pdf', F['missing'] + '/ptex2pdf', F['missing'], KEY),
        ('latexmk', '/latexmk', F[''], KEY),
        ('pdflatex', F['noexec'] + '/pdflatex', F['noexec'], KEY),
        # No command at all: a profile fills the commands in.
        ('', '', F['tex'], KEY), ('(nil)', '', F['tex'], KEY),
        # TeX is there: the command itself is wrong (a misspelled name, a Personal Script given by name).
        ('pdflatexx', F['tex'] + '/pdflatexx', F['tex'], path_text(F['tex'] + '/pdflatexx')),
        ('mylatex', F['tex'] + '/mylatex', F['tex'], path_text(F['tex'] + '/mylatex')),
        # A command with a path is the user's own, with or without TeX in the folder.
        ('scripts/mylatex', F['none'] + '/scripts/mylatex', F['none'], path_text(F['none'] + '/scripts/mylatex')),
        ('../scripts/mylatex', F['tex'] + '/../scripts/mylatex', F['tex'], path_text(F['tex'] + '/../scripts/mylatex')),
        ('/Users/x/bin/mylatex', '/Users/x/bin/mylatex', F['none'], path_text('/Users/x/bin/mylatex')),
        ('~/Library/TeXShop/bin/mine', '/Users/x/Library/TeXShop/bin/mine', F['missing'], path_text('/Users/x/Library/TeXShop/bin/mine')),
    ]
    (temp / 'TSMissingProgram.inc').write_text(advice)
    (temp / 'probe.m').write_text(PROBE)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-I', str(temp), '-framework', 'Foundation',
                    '-o', str(temp / 'probe'), str(temp / 'probe.m')], check=True)
    lines = subprocess.run([str(temp / 'probe')] + [part for case in CASES for part in case[:3]],
                           check=True, capture_output=True, text=True).stdout.splitlines()
for (command, program, folder, expected), line in zip(CASES, lines):
    check(line == expected, f'“{command}” in “{folder}” gives “{line}”, not “{expected}”')
check(len(lines) == len(CASES), 'the probe answers every case')

for language in LANGUAGES:
    table, names = tables[language], categories[language]
    for key in table:
        check(not key.startswith(OLD_KEYS[0]) and OLD_KEYS[1] not in key, f'{language}: old key left: {key[:60]}')
    for old in OLD_KEYS:
        check(old not in raw[language], f'{language}: old key left in the file')
    value = table.get(KEY)
    check(value is not None, f'{language}: new key missing')
    if value is None:
        continue
    check(language == 'en' and value == KEY or language != 'en' and value != KEY, f'{language}: not translated')
    check(not OLD_WORDS.search(value), f'{language}: old web address, version or path in “{value}”')
    check(not ENGINES.search(value), f'{language}: engine or tool names in “{value}”')
    check('TeX Live' in value and 'MacTeX' in value and LATEST[language] in value, f'{language}: no latest TeX Live or MacTeX in “{value}”')
    places = [value.find(name) for name in (table['Settings'], names['typesetting'],
                                            names['catalog.typesetting.0.4.title'], table['Detect Paths'])]
    check(-1 not in places and places == sorted(places),
          f'{language}: Settings, Typesetting, Engine Profile and Detect Paths not named in order: {places} in “{value}”')
    path_value = table.get(PATH_KEY)
    check(path_value is not None, f'{language}: no text for a command given with its path')
    if path_value is not None:
        check(path_value.count('%@') == 1 and '%' not in path_value.replace('%@', ''), f'{language}: the path text needs one %@: “{path_value}”')
        check(language == 'en' and path_value == PATH_KEY or language != 'en' and path_value != PATH_KEY, f'{language}: path text not translated')
        places = [path_value.find(name) for name in (table['Settings'], names['typesetting'])]
        check(-1 not in places and places == sorted(places), f'{language}: the path text does not name Settings > Typesetting: “{path_value}”')
        check(table['Detect Paths'] not in path_value and not ENGINES.search(path_value), f'{language}: the path text names Detect Paths or an engine')
    # Uses the wording of the other Detect Paths messages of the language for the route.
    route = table['Install TeX Live or MacTeX, then choose Detect Paths in Settings > Typesetting.']
    check(names['typesetting'] in route and table['Detect Paths'] in route, f'{language}: the earlier message uses other names')

if args.mutation:
    assert failures, f'mutation not detected: {args.mutation}'
    print(f'PASS: detected mutation {args.mutation}: {failures[0]}')
else:
    assert not failures, '\n'.join(failures)
    print(f'PASS: the missing-TeX alert in {len(LANGUAGES)} languages')
