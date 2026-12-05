#!/usr/bin/env python3
"""The alert shown when typesetting finds no TeX says what to do, in all twelve languages.

It asks for the latest TeX Live or MacTeX, then names Settings > Typesetting, the Engine
Profile menu and Detect Paths, in that order, with the names the Settings window shows in
each language. The older texts (the /Library/TeX/texbin link, TeX Wiki, MacTeX 2015) are
gone from the code and from every strings file. Reads files only: nothing is launched.

  --mutation NAME   check that the test fails with a known mistake
"""
from pathlib import Path
import argparse
import json
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = ('en', 'ja', 'de', 'es', 'fr', 'it', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN')
KEY = ('Install the latest TeX Live or MacTeX. Then, in Settings > Typesetting, '
       'choose a profile from Engine Profile, and then choose Detect Paths.')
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
    code = code.replace(f'NSLocalizedString(@"{KEY}"', 'NSLocalizedString(@"The link /Library/TeX/texbin does not exist. To fix this, go to https://tug.org/mactex and install MacTeX or Basic TeX (2015 or later)."', 1)
elif args.mutation == 'url-left':
    tables['fr'][KEY] += ' https://tug.org/mactex'

failures = []

def check(ok, message):
    if not ok:
        failures.append(message)

# The code: the one alert for a missing TeX program uses the new key, and no old key is left.
check(code.count(f'NSLocalizedString(@"{KEY}"') == 1, 'TSDocument-Jobs.m asks for the new key once')
for old in OLD_KEYS:
    check(old not in code, f'TSDocument-Jobs.m still holds “{old}”')
alert = code[code.find('Can\'t find required tool.', code.find('isExecutable == FALSE) {')):]
check(alert[:alert.find('return FALSE;')].count(KEY) == 1, 'the alert after the executable check shows the new text')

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
    # Uses the wording of the other Detect Paths messages of the language for the route.
    route = table['Install TeX Live or MacTeX, then choose Detect Paths in Settings > Typesetting.']
    check(names['typesetting'] in route and table['Detect Paths'] in route, f'{language}: the earlier message uses other names')

if args.mutation:
    assert failures, f'mutation not detected: {args.mutation}'
    print(f'PASS: detected mutation {args.mutation}: {failures[0]}')
else:
    assert not failures, '\n'.join(failures)
    print(f'PASS: the missing-TeX alert in {len(LANGUAGES)} languages')
