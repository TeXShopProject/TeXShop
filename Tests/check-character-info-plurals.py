#!/usr/bin/env python3
"""Character Info's counts and the name line of a character made of several code points, in the twelve languages:
"1 character, 1 word, 1 line" and "2 characters, 1 word, 3 lines" with the singular and plural of each language
(Localizable.stringsdict, read by a small probe application as TeXShop reads it), the words of the status bar
("Characters", "Words", "Lines"), the plural forms of the language chosen also when the region is another
(Portuguese of Portugal with the region United States: "0 palavras"), the numbers of the region otherwise, and the
keys of Sources/Panels/TSGlyphPopoverController.m found in every language; also the last row of a long character
listed in part ("… and 20 more code points").
Nothing is shown on screen.

  --mutation NAME   check that the test fails with a known mistake"""
from pathlib import Path
import argparse
import re
import shutil
import subprocess
import sys
import tempfile
sys.path.insert(0, str(Path(__file__).resolve().parent))
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
interfaces = root / 'Resources/Interfaces'
COUNTS = '%1$@ characters, %2$@ words, %3$@ lines'
COMPLEX = '<a character consisting of %1$@ code points>'
MORE = '… and %1$@ more code points'

# (1, 1, 1), (2, 1, 3), then a character of 2 and of 20 code points.
EXPECTED = {
    'en': ['1 character, 1 word, 1 line', '2 characters, 1 word, 3 lines', '<a character consisting of 2 code points>', '<a character consisting of 20 code points>'],
    'de': ['1 Zeichen, 1 Wort, 1 Zeile', '2 Zeichen, 1 Wort, 3 Zeilen', '<ein Zeichen aus 2 Codepunkten>', '<ein Zeichen aus 20 Codepunkten>'],
    'es': ['1 carácter, 1 palabra, 1 línea', '2 caracteres, 1 palabra, 3 líneas', '<un carácter compuesto por 2 puntos de código>', '<un carácter compuesto por 20 puntos de código>'],
    'fr': ['1 caractère, 1 mot, 1 ligne', '2 caractères, 1 mot, 3 lignes', '<un caractère composé de 2 points de code>', '<un caractère composé de 20 points de code>'],
    'it': ['1 carattere, 1 parola, 1 riga', '2 caratteri, 1 parola, 3 righe', '<un carattere composto da 2 punti di codice>', '<un carattere composto da 20 punti di codice>'],
    'ja': ['1文字，1単語，1行', '2文字，1単語，3行', '<2個のコードポイントからなる文字>', '<20個のコードポイントからなる文字>'],
    'ko': ['문자 1개, 단어 1개, 줄 1개', '문자 2개, 단어 1개, 줄 3개', '<코드 포인트 2개로 이루어진 문자>', '<코드 포인트 20개로 이루어진 문자>'],
    'nl': ['1 teken, 1 woord, 1 regel', '2 tekens, 1 woord, 3 regels', '<een teken bestaande uit 2 codepunten>', '<een teken bestaande uit 20 codepunten>'],
    'pt': ['1 caractere, 1 palavra, 1 linha', '2 caracteres, 1 palavra, 3 linhas', '<um caractere formado por 2 pontos de código>', '<um caractere formado por 20 pontos de código>'],
    'pt-PT': ['1 carácter, 1 palavra, 1 linha', '2 caracteres, 1 palavra, 3 linhas', '<um carácter composto por 2 pontos de código>', '<um carácter composto por 20 pontos de código>'],
    'ro': ['Caractere: 1, cuvinte: 1, linii: 1', 'Caractere: 2, cuvinte: 1, linii: 3', '<un caracter format din 2 puncte de cod>', '<un caracter format din 20 de puncte de cod>'],
    'zh_CN': ['1个字符，1个单词，共1行', '2个字符，1个单词，共3行', '<由2个码位组成的字符>', '<由20个码位组成的字符>'],
}

# The last row of a long character listed in part, with 1 and 20 code points more.
MORE_EXPECTED = {
    'en': ['… and 1 more code point', '… and 20 more code points'],
    'de': ['… und 1 weiterer Codepunkt', '… und 20 weitere Codepunkte'],
    'es': ['… y 1 punto de código más', '… y 20 puntos de código más'],
    'fr': ['… et 1 autre point de code', '… et 20 autres points de code'],
    'it': ['… e 1 punto di codice in più', '… e 20 punti di codice in più'],
    'ja': ['…ほか1個のコードポイント', '…ほか20個のコードポイント'],
    'ko': ['… 외 코드 포인트 1개', '… 외 코드 포인트 20개'],
    'nl': ['… en nog 1 codepunt', '… en nog 20 codepunten'],
    'pt': ['… e mais 1 ponto de código', '… e mais 20 pontos de código'],
    'pt-PT': ['… e mais 1 ponto de código', '… e mais 20 pontos de código'],
    'ro': ['… și încă 1 punct de cod', '… și încă 20 de puncte de cod'],
    'zh_CN': ['…另有1个码位', '…另有20个码位'],
}

# The status bar's words for characters, words and lines, which the counts use too.
STATUS = {
    'en': ('Characters', 'Words', 'Lines'), 'de': ('Zeichen', 'Wörter', 'Zeilen'), 'es': ('Caracteres', 'Palabras', 'Líneas'),
    'fr': ('Caractères', 'Mots', 'Lignes'), 'it': ('Caratteri', 'Parole', 'Righe'), 'ja': ('文字', '単語', '行'),
    'ko': ('문자', '단어', '줄'), 'nl': ('Tekens', 'Woorden', 'Regels'), 'pt': ('Caracteres', 'Palavras', 'Linhas'),
    'pt-PT': ('Caracteres', 'Palavras', 'Linhas'), 'ro': ('Caractere', 'Cuvinte', 'Linii'), 'zh_CN': ('字符', '单词', '行'),
}

MUTATIONS = {
    # The plural rules are not in the application: "1 characters, 1 words, 1 lines".
    'no-stringsdict': None,
    # The plural forms follow the region: Portuguese of Portugal in the United States says "0 palavra".
    'current-locale': ('    return [NSLocale localeWithLocaleIdentifier:language];', '    return NSLocale.currentLocale;'),
    # The numbers are written in the locale of the plural forms, not as the status bar writes them: "12 345".
    'language-numbers': ('TSStatusBarFormattedNumber(counts.selectedCharacters)', '[[NSString alloc] initWithFormat:@"%ld" locale:CountsLocale(), (long)counts.selectedCharacters]'),
    # The code points of one character are written without the status bar's grouping: "1234".
    'plain-code-points': ('consistingFormat locale:CountsLocale(), TSStatusBarFormattedNumber(count), (int)count];', 'consistingFormat locale:CountsLocale(), @(count).stringValue, (int)count];'),
    # The controller asks for the old key, which no language has.
    'old-key': ('@"%1$@ characters, %2$@ words, %3$@ lines"', '@"%d letters, %d words, %d lines"'),
    # The counts are formatted without the plural rules of the language.
    'plain-format': ('[[NSString alloc] initWithFormat:countsFormat locale:CountsLocale(),', '[NSString stringWithFormat:countsFormat,'),
    # The number of the code points not listed is written without the status bar's grouping: "1234".
    'plain-more': ('TSStatusBarFormattedNumber(count), (int)count];\n}\n\n#pragma mark - Views', '@(count).stringValue, (int)count];\n}\n\n#pragma mark - Views'),
    # The last row is not translated: the controller asks for a key no language has.
    'more-old-key': ('NSLocalizedString(@"… and %1$@ more code points"', 'NSLocalizedString(@"… %1$@ more"'),
}

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()

languages = [p.stem for p in sorted(interfaces.glob('*.lproj')) if (p / 'Localizable.strings').exists()]
assert sorted(languages) == sorted(EXPECTED), languages
failures = []

controller = source_file(root, 'TSGlyphPopoverController.m').read_text()
if args.mutation and MUTATIONS[args.mutation]:
    old, new = MUTATIONS[args.mutation]
    assert controller.count(old) == 1, args.mutation
    controller = controller.replace(old, new)


def function(source, signature):
    # A C function of the controller, from its signature line to the closing brace at the start of a line.
    found = re.search(re.escape(signature) + r'\n\{.*?\n\}\n', source, re.S)
    return found.group(0) if found else None


locale_function = function(controller, 'static NSLocale *CountsLocale(void)')
counts_function = function(controller, 'static NSString *CountsText(TSStatusBarCounts counts)')
complex_function = function(controller, 'static NSString *ConsistingText(NSUInteger count)')
more_function = function(controller, 'static NSString *MoreCodePointsText(NSUInteger count)')
# The keys the controller asks for, and how it formats them.
if not counts_function or f'NSLocalizedString(@"{COUNTS}"' not in counts_function \
        or 'initWithFormat:countsFormat locale:CountsLocale(),' not in counts_function:
    failures.append(f'the controller does not format "{COUNTS}" with the locale of the counts')
if not complex_function or f'NSLocalizedString(@"{COMPLEX}"' not in complex_function \
        or 'initWithFormat:consistingFormat locale:CountsLocale(),' not in complex_function:
    failures.append(f'the controller does not format "{COMPLEX}" with the locale of the counts')
if not more_function or f'NSLocalizedString(@"{MORE}"' not in more_function \
        or 'initWithFormat:moreFormat locale:CountsLocale(),' not in more_function:
    failures.append(f'the controller does not format "{MORE}" with the locale of the counts')
for language in languages:
    strings = (interfaces / f'{language}.lproj/Localizable.strings').read_text(encoding='utf-8')
    for key in (COUNTS, COMPLEX, MORE):
        if not re.search(r'^\s*"' + re.escape(key) + '" = ', strings, re.M):
            failures.append(f'{language}: Localizable.strings has no "{key}"')
    for old in ('%d letters, %d words, %d lines', '%d characters, %d words, %d lines', '<a letter consisting of %d characters>', '<a character consisting of %d code points>'):
        if f'"{old}"' in strings:
            failures.append(f'{language}: Localizable.strings still has "{old}"')

with tempfile.TemporaryDirectory(prefix='texshop-character-info-plurals-') as tmp:
    tmp = Path(tmp)
    app = tmp / 'Probe.app'
    resources = app / 'Contents/Resources'
    (app / 'Contents/MacOS').mkdir(parents=True)
    for language in languages:
        (resources / f'{language}.lproj').mkdir(parents=True)
        for table in ('Localizable.strings', 'Localizable.stringsdict'):
            source = interfaces / f'{language}.lproj' / table
            if source.exists() and not (args.mutation == 'no-stringsdict' and table.endswith('dict')):
                shutil.copy(source, resources / f'{language}.lproj' / table)
    (app / 'Contents/Info.plist').write_text('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.texshop.test.CharacterInfoPlurals</string>
<key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string></dict></plist>''')
    # The functions of the controller that format the counts and the name line, compiled with the status bar's numbers.
    if not locale_function or not counts_function or not complex_function or not more_function:
        failures.append('the functions of the controller are not found')
    else:
        (tmp / 'probe.m').write_text(f'''#import <Foundation/Foundation.h>
#import "TSStatusBarCounting.h"
{locale_function}
{counts_function}
{complex_function}
{more_function}
static NSString *Counts(NSUInteger c, NSUInteger w, NSUInteger l) {{
    TSStatusBarCounts counts = TSStatusBarCountsUnknown();
    counts.selectedCharacters = c; counts.selectedWords = w; counts.selectedLines = l;
    return CountsText(counts);
}}
int main(int argc, char **argv) {{ @autoreleasepool {{
    int counts[6][3] = {{{{1, 1, 1}}, {{2, 1, 3}}, {{3, 2, 2}}, {{2, 0, 1}}, {{1234, 5, 6}}, {{12345, 0, 1}}}};
    for (int i = 0; i < 6; i++)
        printf("%s\\n", Counts(counts[i][0], counts[i][1], counts[i][2]).UTF8String);
    int consisting[3] = {{2, 20, 1234}};
    for (int i = 0; i < 3; i++)
        printf("%s\\n", ConsistingText(consisting[i]).UTF8String);
    int more[3] = {{1, 20, 1234}};
    for (int i = 0; i < 3; i++)
        printf("%s\\n", MoreCodePointsText(more[i]).UTF8String);
}} }}
''')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Foundation', '-licucore', *include_args(root), str(tmp / 'probe.m'),
                        str(source_file(root, 'TSStatusBarCounting.m')), '-o', str(app / 'Contents/MacOS/probe')], check=True)
        def run(language, locale):
            out = subprocess.run([str(app / 'Contents/MacOS/probe'), '-AppleLanguages', f'({language})', '-AppleLocale', locale],
                                 capture_output=True, text=True, timeout=60)
            return out.stdout.splitlines()
        for language in languages:
            shown = run(language, {'pt': 'pt_BR', 'zh_CN': 'zh_CN'}.get(language, language.replace('-', '_') if '-' in language else f'{language}_{ {"en": "US", "ja": "JP", "ko": "KR"}.get(language, language.upper())}'))
            got = shown[:2] + shown[6:8] if len(shown) == 12 else shown
            if got != EXPECTED[language]:
                failures.append(f'{language}: {got} instead of {EXPECTED[language]}')
            if shown[9:11] != MORE_EXPECTED[language]:
                failures.append(f'{language}: {shown[9:11]} instead of {MORE_EXPECTED[language]}')
            # The counts use the status bar's words for characters, words and lines.
            strings = (interfaces / f'{language}.lproj/Localizable.strings').read_text(encoding='utf-8')
            plural = shown[2].lower() if len(shown) == 12 else ''
            for key, word in zip(('Characters', 'Words', 'Lines'), STATUS[language]):
                status = re.search(r'^"' + key + '" = "(.*)";', strings, re.M).group(1)
                if status != word:
                    failures.append(f'{language}: the status bar says "{status}" for {key}, not "{word}"')
                if word.lower() not in plural:
                    failures.append(f'{language}: "{plural}" does not use the status bar\'s "{word}" for {key}')
        # The language gives the plural forms, the region the numbers.
        for language, locale, line, want in (('pt-PT', 'en_US', 3, '2 caracteres, 0 palavras, 1 linha'),
                                             ('pt-PT', 'pt_PT', 3, '2 caracteres, 0 palavras, 1 linha'),
                                             ('pt', 'en_US', 3, '2 caracteres, 0 palavra, 1 linha'),
                                             ('en', 'de_DE', 4, '1.234 characters, 5 words, 6 lines'),
                                             ('en', 'en_US', 4, '1,234 characters, 5 words, 6 lines'),
                                             ('fr', 'fr_FR', 3, '2 caractères, 0 mot, 1 ligne'),
                                             ('pt-PT', 'en_US', 5, '12,345 caracteres, 0 palavras, 1 linha'),
                                             ('pt-PT', 'en_US', 4, '1,234 caracteres, 5 palavras, 6 linhas'),
                                             ('pt-PT', 'en_US', 8, '<um carácter composto por 1,234 pontos de código>'),
                                             ('ro', 'ro_RO', 7, '<un caracter format din 20 de puncte de cod>'),
                                             ('en', 'de_DE', 8, '<a character consisting of 1.234 code points>'),
                                             ('en', 'en_US', 11, '… and 1,234 more code points'),
                                             ('ro', 'ro_RO', 10, '… și încă 20 de puncte de cod')):
            shown = run(language, locale)
            if len(shown) < 5 or shown[line] != want:
                failures.append(f'{language} with {locale}: "{shown[line] if len(shown) > line else shown}" instead of "{want}"')

for failure in failures:
    print('FAIL:', failure)
if failures:
    sys.exit(1)
print(f'PASS: Character Info counts and code points in {len(languages)} languages, with singulars and plurals')
