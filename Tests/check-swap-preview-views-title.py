#!/usr/bin/env python3
"""Window > Swap Preview Views (Option-2), formerly Switch Views, in every language.

The item has its new title in the MainMenu of all 12 languages, in the designable and in both compiled
nibs, and keeps its command, its identifier and Option-2. A shortcut set under the former title keeps
working: Settings > Keyboard keeps shortcuts by the identifier, which did not change, and a
KeyEquivalents.plist that names the item by its title of 6.00 RC5 or 5.59 reaches it through the table of
former titles (TSLegacyMenuTitles.inc). The help and the manual use only the new name. Nothing is shown
on screen.
"""
import plistlib, re, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ID = 'TSShortcut.switchSplitViews:.0'
TITLES = {
    'Base': ('Swap Preview Views', 'Switch Views'),
    'de': ('Vorschauansichten vertauschen', 'Ansichten vertauschen'),
    'es': ('Intercambiar vistas del PDF', 'Intercambiar vistas'),
    'fr': ('Permuter les vues de la page', 'Changer de vue'),
    'it': ('Scambia viste dell’anteprima', 'Cambia visualizzazione'),
    'ja': ('プレビューの表示を入れ替え', 'ビューを切り替え'),
    'ko': ('미리보기 보기 맞바꾸기', '보기 전환'),
    'nl': ('Wissel voorvertoningsweergaven', 'Wissel weergaven'),
    'pt-PT': ('Trocar vistas da pré-visualização', 'Trocar vistas'),
    'pt': ('Trocar visualizações da pré-visualização', 'Alternar visualizações'),
    'ro': ('Inversați vizualizările previzualizării', 'Comutați vizualizările'),
    'zh_CN': ('交换预览视图', '切换视图'),
}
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
    new, old = TITLES[language]
    text = (nib / 'designable.nib').read_text(encoding='utf-8')
    items = re.findall(r'<menuItem title="([^"]*)" keyEquivalent="([^"]*)" id="[^"]*" identifier="' + re.escape(ID) + r'">\s*'
                       r'<modifierMask key="keyEquivalentModifierMask" option="YES"/>\s*<connections>\s*'
                       r'<action selector="switchSplitViews:" target="-1"', text)
    if items != [(new, '2')]:
        fail(f'{language}: one item {new!r} with Option-2 that sends switchSplitViews:, found {items}')
    if f'title="{old}"' in text:
        fail(f'{language}: the former title {old!r} is gone from the menu')
    strings = keyed_strings(nib / 'keyedobjects.nib')
    if new not in strings or old in strings:
        fail(f'{language}: keyedobjects.nib has the new title and not the former one (compile the nib again)')
    # keyedobjects-101300.nib (a NIB archive) holds its strings as UTF-8.
    if new.encode('utf-8') not in (nib / 'keyedobjects-101300.nib').read_bytes():
        fail(f'{language}: keyedobjects-101300.nib has the new title (compile the nib again)')

# The former titles of 6.00 RC5 (and Switch Views of 5.59) name the item.
table = (ROOT / 'Sources/Shortcuts/TSLegacyMenuTitles.inc').read_text(encoding='utf-8')
for language, (new, old) in TITLES.items():
    if f'@[@"{old}", @"{ID}"],' not in table:
        fail(f'{language}: the former title {old!r} names the item in TSLegacyMenuTitles.inc')
check = subprocess.run([sys.executable, str(ROOT / 'Scripts/update-legacy-menu-titles.py'), '--check'], capture_output=True, text=True)
if check.returncode:
    fail('TSLegacyMenuTitles.inc is up to date: ' + (check.stdout + check.stderr).strip()[-400:])
# Settings > Keyboard keeps shortcuts by the identifier, which the rename leaves as it was.
shortcuts = '\n'.join(p.read_text(encoding='utf-8', errors='replace') for p in (ROOT / 'Sources/Shortcuts').glob('*.[mh]'))
if 'Switch Views' in shortcuts.replace('@[@"Switch Views", @"' + ID + '"],', ''):
    fail('no code keeps a shortcut by the title Switch Views')

# The help and the manual use the new name only.
for language, (new, old) in TITLES.items():
    folder = 'en' if language == 'Base' else language
    page = (ROOT / f'Resources/Interfaces/{folder}.lproj/TeXShopHelp/pgs/basic_preview.htm').read_text(encoding='utf-8')
    if new not in page:
        fail(f'{folder}: the help of the Preview names {new!r}')
    if re.search(r'(?<![\w／])' + re.escape(old) + r'(?![\w ])', page.replace(new, '')):
        fail(f'{folder}: the help of the Preview no longer names {old!r}')
manual = (ROOT / 'DocumentSources/Manual Source/Manual.tex').read_text(encoding='utf-8')
if 'Switch Views' in manual or 'also while you type in the source' in manual:
    fail('the manual names Swap Preview Views only, which is dimmed while you type in the source')
for notes in ('Documentation/Releases/6.00.md', 'Documentation/Releases/6.00-ja.md',
              'Resources/Interfaces/en.lproj/TeXShopHelp/pgs/whatisnew.htm'):
    text = (ROOT / notes).read_text(encoding='utf-8')
    line = next((l for l in text.splitlines() if 'issues/83' in l), '')
    if not line or 'Switch Views' in line or '「ビューを切り替え」' in line:
        fail(f'{notes}: the line of #83 names the item by its new name')

if failures:
    for f in failures:
        print('FAIL:', f, file=sys.stderr)
    sys.exit(1)
print('PASS check-swap-preview-views-title')
