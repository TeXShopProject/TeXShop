#!/usr/bin/env python3
"""Window > Switch Between Source and Preview (Command-1), named in words in every language (#103).

The item was named with an arrow, Source ⇔ Preview, which looks like the sign of mathematical
equivalence. Its title now says in words what it does, in the MainMenu of all 12 languages, in the
designable and in both compiled nibs; Japanese has always named it so and keeps its title. The item
keeps its command, its identifier and Command-1. A shortcut set under a former title keeps working:
Settings > Keyboard keeps shortcuts by the identifier, which did not change, and a KeyEquivalents.plist
that names the item by a former title reaches it through the table of former titles
(TSLegacyMenuTitles.inc). The help books and the manual use only the new name, and no menu title,
help page or the manual names the item with an arrow. Nothing is shown on screen.
"""
import html, plistlib, re, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ID = 'TSShortcut.associatedWindow:.0'
# Each language: the new title and the former titles (6.00 RC2 to 6.01 beta 3, and 5.59).
TITLES = {
    'Base': ('Switch Between Source and Preview', ['Source ⇔ Preview']),
    'de': ('Zwischen Quelltext und Vorschau wechseln', ['Quelltext ⇔ Vorschau']),
    'es': ('Cambiar entre código y PDF', ['Código ⇔ PDF']),
    'fr': ('Basculer entre la source et l’aperçu', ['Source ⇔ Aperçu']),
    'it': ('Alterna tra sorgente e anteprima', ['Sorgente ⇔ Anteprima']),
    'ja': ('ソース／プレビューを切り替え', ['ソース／プレビューを切換']),
    'ko': ('소스와 미리보기 간 전환', ['소스 ⇔ 미리보기', '편집/보기 창 맞바꾸기']),
    'nl': ('Schakel tussen bron en voorvertoning', ['Bron ⇔ Voorvertoning']),
    'pt-PT': ('Alternar entre código-fonte e pré-visualização', ['Código-fonte ⇔ Pré-visualização', 'Source ⇔ Preview']),
    'pt': ('Alternar entre código-fonte e pré-visualização', ['Código-fonte ⇔ Pré-visualização', 'Código ⇔ Visualizar']),
    'ro': ('Comutați între sursă și previzualizare', ['Sursă ⇔ Previzualizare', 'Source ⇔ Preview']),
    'zh_CN': ('在源代码和预览之间切换', ['源代码 ⇔ 预览']),
}
ARROWS = '⇔⇆↔⟺'
failures = []


def fail(message):
    failures.append(message)


def keyed_strings(path):
    """Every string of keyedobjects.nib, a keyed archive."""
    data = plistlib.loads(path.read_bytes())
    return {o for o in data.get('$objects', []) if isinstance(o, str)}


nibs = sorted((ROOT / 'Resources/Interfaces').glob('*.lproj/MainMenu.nib'))
if len(nibs) != 12:
    fail(f'12 MainMenu nibs, found {len(nibs)}')
for nib in nibs:
    language = nib.parent.name[:-len('.lproj')]
    new, formers = TITLES[language]
    text = (nib / 'designable.nib').read_text(encoding='utf-8')
    items = re.findall(r'<menuItem title="([^"]*)" keyEquivalent="([^"]*)" id="[^"]*" identifier="' + re.escape(ID) + r'">\s*'
                       r'<connections>\s*<action selector="associatedWindow:" target="-1"', text)
    if items != [(new, '1')]:
        fail(f'{language}: one item {new!r} with Command-1 that sends associatedWindow:, found {items}')
    for title in re.findall(r'<menuItem title="([^"]*)"', text):
        if any(arrow in title for arrow in ARROWS):
            fail(f'{language}: no menu item is named with an arrow ({title!r})')
    strings = keyed_strings(nib / 'keyedobjects.nib')
    if new not in strings or any(old in strings for old in formers if old != new):
        fail(f'{language}: keyedobjects.nib has the new title and not the former one (compile the nib again)')
    # keyedobjects-101300.nib (a NIB archive) holds its strings as UTF-8.
    if new.encode('utf-8') not in (nib / 'keyedobjects-101300.nib').read_bytes():
        fail(f'{language}: keyedobjects-101300.nib has the new title (compile the nib again)')

# Every former title names the item in the table of former titles, which is up to date.
table = (ROOT / 'Sources/Shortcuts/TSLegacyMenuTitles.inc').read_text(encoding='utf-8')
for language, (new, formers) in TITLES.items():
    for old in formers:
        if f'@[@"{old}", @"{ID}"],' not in table:
            fail(f'{language}: the former title {old!r} names the item in TSLegacyMenuTitles.inc')
check = subprocess.run([sys.executable, str(ROOT / 'Scripts/update-legacy-menu-titles.py'), '--check'], capture_output=True, text=True)
if check.returncode:
    fail('TSLegacyMenuTitles.inc is up to date: ' + (check.stdout + check.stderr).strip()[-400:])

# The help books and the manual use the new name only. The release notes of earlier versions in
# whatisnew.htm are a record of their time and keep the names they used. Pages are compared as they
# are read: tags left out and character references such as &hArr; turned into their characters.
def shown(markup):
    return html.unescape(re.sub(r'<[^>]+>', '', markup))


# Each paragraph or list item that tells of Command-1 in these pages, and how many there are.
PLACES = {'basic_typesetting.htm': 2, 'advanced_root.htm': 1}
for language, (new, formers) in TITLES.items():
    folder = 'en' if language == 'Base' else language
    for name, count in PLACES.items():
        page = (ROOT / f'Resources/Interfaces/{folder}.lproj/TeXShopHelp/pgs/{name}').read_text(encoding='utf-8')
        body = re.sub(r'(?s)<head>.*?</head>', '', page)
        blocks = [shown(b) for b in re.findall(r'(?s)<(?:p|li)\b[^>]*>(.*?)</(?:p|li)>', body)]
        told = [b for b in blocks if '⌘1' in b]
        if len(told) != count or any(new not in b or any(arrow in b for arrow in ARROWS) for b in told):
            fail(f'{folder}: {name} names {new!r} in each of its {count} places that tell of Command-1, found {told}')
    for page in sorted((ROOT / f'Resources/Interfaces/{folder}.lproj/TeXShopHelp').rglob('*.htm*')):
        if page.name == 'whatisnew.htm':
            continue
        text = shown(page.read_text(encoding='utf-8', errors='replace'))
        for old in formers:
            if old != new and old in text:
                fail(f'{folder}: {page.name} no longer names {old!r}')
manual = (ROOT / 'DocumentSources/Manual Source/Manual.tex').read_text(encoding='utf-8')
if manual.count(r'\mnu{Switch Between Source and Preview}') != 5:
    fail('the manual names Switch Between Source and Preview in its five places')
if any(arrow in manual for arrow in ARROWS) or 'Leftrightarrow' in manual:
    fail('the manual names no menu item with an arrow')

if failures:
    for f in failures:
        print('FAIL:', f, file=sys.stderr)
    sys.exit(1)
print('PASS check-switch-source-preview-title')
