#!/usr/bin/env python3
"""The alert shown when typesetting finds no TeX says what to do, in all twelve languages.

A standard command (named without a folder) is looked for in the TeX folder of Settings: the
alert asks for the latest TeX Live or MacTeX, then names Settings > Typesetting, the Engine
Profile menu and Detect Paths, in that order, with the names the Settings window shows in each
language. The command of a Personal Script in use, or a command given with its path, is the
user's own: the alert shows the program looked for and asks to correct the command in
Settings > Typesetting or to install the latest TeX Live or MacTeX. Which of the two the
typesetting asks for is checked in the code that chooses the command. The older texts (the /Library/TeX/texbin link, TeX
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
PATH_KEY = '%@ was not found. Correct the command in Settings > Typesetting, or install the latest TeX Live or MacTeX.'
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
    'personal-ignored': 'a Personal Script named without a folder gets the TeX text',
    'personal-flag-not-set': 'typesetting with a Personal Script does not say so',
    'fallback-as-personal': 'a blank Personal Script, which runs the standard command, counts as one',
    'flag-not-passed': 'the typesetting does not pass where the command came from',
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

# Only a Personal Script in use says so: a blank one runs the standard command.
PERSONAL = """						// The factory Personal Script is a single space: that is no script either.
						if ([myEngine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) {
							if (withLatex)
								myEngine = [[SUD stringForKey:LatexCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
							else
								myEngine = [[SUD stringForKey:TexCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
						} else
							personalScriptCommand = YES;
"""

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
    advice = advice.replace('BOOL givenWithPath = [command hasPrefix:@"~"] || [command containsString:@"/"];', 'BOOL givenWithPath = NO;', 1)
elif args.mutation == 'tex-as-path':
    advice = advice.replace('!(usersOwnCommand || givenWithPath)', '!(YES || usersOwnCommand || givenWithPath)', 1)
elif args.mutation == 'relative-path-as-name':
    advice = advice.replace('[command containsString:@"/"]', '[command hasPrefix:@"/"]', 1)
elif args.mutation == 'personal-ignored':
    advice = advice.replace('!(usersOwnCommand || givenWithPath)', '!givenWithPath', 1)
elif args.mutation == 'personal-flag-not-set':
    code = code.replace(PERSONAL, PERSONAL.replace('} else\n\t\t\t\t\t\t\tpersonalScriptCommand = YES;\n', '}\n'), 1)
elif args.mutation == 'fallback-as-personal':
    code = code.replace(PERSONAL, PERSONAL.replace('length == 0) {\n', 'length == 0) {\n\t\t\t\t\t\t\tpersonalScriptCommand = YES;\n'), 1)
elif args.mutation == 'flag-not-passed':
    code = code.replace('withEngine:whichEngineLocal usersOwnCommand:personalScriptCommand]', 'withEngine:whichEngineLocal]', 1)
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
ALERT = """
	else
		isExecutable = [[NSFileManager defaultManager] isExecutableFileAtPath: filename];
	if (filename == nil || [filename length] == 0 || isExecutable == FALSE) {
        NSBeginAlertSheet(NSLocalizedString(@"Can't find required tool.", @"Can't find required tool."),
                          nil, nil, nil, [textView window], nil, nil, nil, nil, @"%@",
                          TSMissingProgramAdvice(leafname, filename, usersOwnCommand));
        return FALSE;
    }
"""
check(code.count(ALERT) == 1, 'the failed executable check shows TSMissingProgramAdvice with where the command came from, and stops')
# Where the command came from: the typesetting sets it for a Personal Script in use and passes it on.
check(code.count('BOOL personalScriptCommand = NO;') == 1 and code.count(PERSONAL) == 1
      and code.count('personalScriptCommand = YES;') == 1, 'only a Personal Script in use is marked as the user\'s own command')
check(code.count('withEngine:whichEngineLocal usersOwnCommand:personalScriptCommand environment: typesetEnvironment] == FALSE') == 1,
      'the typesetting passes whether it runs a Personal Script')
check(code.count('withEngine:theEngine usersOwnCommand:NO];') == 1, 'the other tasks run standard commands')

# The choice itself, compiled and run outside the app: NSLocalizedString gives back the key.
PROBE = r"""
#import <Foundation/Foundation.h>
#include "TSMissingProgram.inc"
int main(int argc, char **argv) { @autoreleasepool {
    for (int i = 1; i + 2 < argc; i += 3) {
        NSString *command = @(argv[i]), *program = @(argv[i + 1]);
        printf("%s\n", TSMissingProgramAdvice([command isEqual:@"(nil)"] ? nil : command, program, strcmp(argv[i + 2], "own") == 0).UTF8String);
    }
}}
"""
def path_text(program):
    return PATH_KEY.replace('%@', program)
TEX = '/Library/TeX/texbin'
CASES = [
    # A standard command: no TeX, an old TeX folder, a smaller TeX without the program, a misspelled
    # command. The latest TeX Live or MacTeX, a profile and Detect Paths set each one right.
    ('pdflatex', TEX + '/pdflatex', 'standard', KEY),
    ('latexmk', TEX + '/latexmk', 'standard', KEY),
    ('ptex2pdf', '/usr/local/texlive/2023/bin/universal-darwin/ptex2pdf', 'standard', KEY),
    ('upmendex', TEX + '/upmendex', 'standard', KEY),
    ('pdflatexx', TEX + '/pdflatexx', 'standard', KEY),
    # No command at all: a profile fills the commands in.
    ('', '', 'standard', KEY), ('(nil)', '', 'own', KEY),
    # The command of a Personal Script in use: moved, or a TeX program that is missing.
    ('mylatex', TEX + '/mylatex', 'own', path_text(TEX + '/mylatex')),
    ('pdflatex', TEX + '/pdflatex', 'own', path_text(TEX + '/pdflatex')),
    # A command with a path is the user's own.
    ('scripts/mylatex', TEX + '/scripts/mylatex', 'standard', path_text(TEX + '/scripts/mylatex')),
    ('../scripts/mylatex', TEX + '/../scripts/mylatex', 'standard', path_text(TEX + '/../scripts/mylatex')),
    ('/Users/x/bin/mylatex', '/Users/x/bin/mylatex', 'standard', path_text('/Users/x/bin/mylatex')),
    ('~/Library/TeXShop/bin/mine', '/Users/x/Library/TeXShop/bin/mine', 'own', path_text('/Users/x/Library/TeXShop/bin/mine')),
]
with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    (temp / 'TSMissingProgram.inc').write_text(advice)
    (temp / 'probe.m').write_text(PROBE)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-I', str(temp), '-framework', 'Foundation',
                    '-o', str(temp / 'probe'), str(temp / 'probe.m')], check=True)
    lines = subprocess.run([str(temp / 'probe')] + [part for case in CASES for part in case[:3]],
                           check=True, capture_output=True, text=True).stdout.splitlines()
for (command, program, personal, expected), line in zip(CASES, lines):
    check(line == expected, f'“{command}” ({personal} command) gives “{line}”, not “{expected}”')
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
        check('TeX Live' in path_value and 'MacTeX' in path_value and LATEST[language] in path_value, f'{language}: the path text does not offer the latest TeX Live or MacTeX')
    # Uses the wording of the other Detect Paths messages of the language for the route.
    route = table['Install TeX Live or MacTeX, then choose Detect Paths in Settings > Typesetting.']
    check(names['typesetting'] in route and table['Detect Paths'] in route, f'{language}: the earlier message uses other names')

if args.mutation:
    assert failures, f'mutation not detected: {args.mutation}'
    print(f'PASS: detected mutation {args.mutation}: {failures[0]}')
else:
    assert not failures, '\n'.join(failures)
    print(f'PASS: the missing-TeX alert in {len(LANGUAGES)} languages')
