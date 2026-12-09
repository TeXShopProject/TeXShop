#!/usr/bin/env python3
"""Window > Swap Views (Option-2), formerly Switch Views and for a while Swap Preview Views, in every language.

The item has its new title in the MainMenu of all 12 languages, in the designable and in both compiled
nibs, and keeps its command, its identifier and Option-2. A shortcut set under a former title keeps
working: Settings > Keyboard keeps shortcuts by the identifier, which did not change, and a
KeyEquivalents.plist that names the item by its title of 6.00 RC5 or 5.59 reaches it through the table of
former titles (TSLegacyMenuTitles.inc), and by the title it had after RC5 through the hand list of former
titles (TSLegacyFormerTitleIdentifier). The help of the Preview and of the source and the manual use only
the new name. Nothing is shown on screen.
"""
import plistlib, re, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ID = 'TSShortcut.switchSplitViews:.0'
# Each language: the new title, the title of 6.00 RC5 (and 5.59), the title on the way to RC6.
TITLES = {
    'Base': ('Swap Views', 'Switch Views', 'Swap Preview Views'),
    'de': ('Ansichten vertauschen', 'Ansichten vertauschen', 'Vorschauansichten vertauschen'),
    'es': ('Intercambiar vistas', 'Intercambiar vistas', 'Intercambiar vistas del PDF'),
    'fr': ('Permuter les vues', 'Changer de vue', 'Permuter les vues de la page'),
    'it': ('Scambia viste', 'Cambia visualizzazione', 'Scambia viste dell’anteprima'),
    'ja': ('ビューを入れ替え', 'ビューを切り替え', 'プレビューの表示を入れ替え'),
    'ko': ('보기 맞바꾸기', '보기 전환', '미리보기 보기 맞바꾸기'),
    'nl': ('Wissel weergaven om', 'Wissel weergaven', 'Wissel voorvertoningsweergaven'),
    'pt-PT': ('Trocar vistas', 'Trocar vistas', 'Trocar vistas da pré-visualização'),
    'pt': ('Trocar visualizações', 'Alternar visualizações', 'Trocar visualizações da pré-visualização'),
    'ro': ('Inversați vizualizările', 'Comutați vizualizările', 'Inversați vizualizările previzualizării'),
    'zh_CN': ('交换视图', '切换视图', '交换预览视图'),
}

def formers(new, rc5, rc6):
    return [t for t in (rc5, rc6) if t != new]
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
    new, rc5, rc6 = TITLES[language]
    text = (nib / 'designable.nib').read_text(encoding='utf-8')
    items = re.findall(r'<menuItem title="([^"]*)" keyEquivalent="([^"]*)" id="[^"]*" identifier="' + re.escape(ID) + r'">\s*'
                       r'<modifierMask key="keyEquivalentModifierMask" option="YES"/>\s*<connections>\s*'
                       r'<action selector="switchSplitViews:" target="-1"', text)
    if items != [(new, '2')]:
        fail(f'{language}: one item {new!r} with Option-2 that sends switchSplitViews:, found {items}')
    for old in formers(new, rc5, rc6):
        if f'title="{old}"' in text:
            fail(f'{language}: the former title {old!r} is gone from the menu')
    strings = keyed_strings(nib / 'keyedobjects.nib')
    if new not in strings or any(old in strings for old in formers(new, rc5, rc6)):
        fail(f'{language}: keyedobjects.nib has the new title and not the former one (compile the nib again)')
    # keyedobjects-101300.nib (a NIB archive) holds its strings as UTF-8.
    if new.encode('utf-8') not in (nib / 'keyedobjects-101300.nib').read_bytes():
        fail(f'{language}: keyedobjects-101300.nib has the new title (compile the nib again)')

# The former titles of 6.00 RC5 (and Switch Views of 5.59) name the item in the table, and the titles on
# the way to RC6 in the hand list, which maps them to the identifier.
table = (ROOT / 'Sources/Shortcuts/TSLegacyMenuTitles.inc').read_text(encoding='utf-8')
hand = (ROOT / 'Sources/Shortcuts/TSLegacyMenuKeyEquivalents.inc').read_text(encoding='utf-8')
block = re.search(r'for \(NSString \*former in @\[([^\]]*)\]\)\s*map\[TSLegacyComparableTitle\(former\)\] = @"' + re.escape(ID) + '";', hand)
listed = set(re.findall(r'@"([^"]*)"', block.group(1))) if block else set()
for language, (new, rc5, rc6) in TITLES.items():
    if rc5 != new and f'@[@"{rc5}", @"{ID}"],' not in table:
        fail(f'{language}: the former title {rc5!r} names the item in TSLegacyMenuTitles.inc')
    if rc6 not in listed:
        fail(f'{language}: the former title {rc6!r} names the item in TSLegacyFormerTitleIdentifier')
    if new in listed:
        fail(f'{language}: the new title {new!r} is not a former title')
check = subprocess.run([sys.executable, str(ROOT / 'Scripts/update-legacy-menu-titles.py'), '--check'], capture_output=True, text=True)
if check.returncode:
    fail('TSLegacyMenuTitles.inc is up to date: ' + (check.stdout + check.stderr).strip()[-400:])
# Settings > Keyboard keeps shortcuts by the identifier, which the rename leaves as it was.
shortcuts = '\n'.join(p.read_text(encoding='utf-8', errors='replace') for p in (ROOT / 'Sources/Shortcuts').glob('*.[mh]'))
if 'Switch Views' in shortcuts.replace('@[@"Switch Views", @"' + ID + '"],', ''):
    fail('no code keeps a shortcut by the title Switch Views')

# The help of the Preview and of the source and the manual use the new name only.
for language, (new, rc5, rc6) in TITLES.items():
    folder = 'en' if language == 'Base' else language
    for name in ('basic_preview.htm', 'basic_edittricks.htm'):
        page = (ROOT / f'Resources/Interfaces/{folder}.lproj/TeXShopHelp/pgs/{name}').read_text(encoding='utf-8')
        if f'{new}' not in page or '<kbd>⌥2</kbd>' not in page:
            fail(f'{folder}: {name} names {new!r} with Option-2')
        for old in formers(new, rc5, rc6):
            # A former title that holds the new one (Intercambiar vistas del PDF) is looked for as it is.
            if re.search(r'(?<![\w／])' + re.escape(old) + r'(?![\w ])', page if new in old else page.replace(new, '')):
                fail(f'{folder}: {name} no longer names {old!r}')
manual = (ROOT / 'DocumentSources/Manual Source/Manual.tex').read_text(encoding='utf-8')
if 'Switch Views' in manual or 'Swap Preview Views' in manual or 'In a split source window, it exchanges the two parts' not in manual:
    fail('the manual names Swap Views only and tells what it does in a split source')
for notes in ('Documentation/Releases/6.00.md', 'Documentation/Releases/6.00-ja.md',
              'Resources/Interfaces/en.lproj/TeXShopHelp/pgs/whatisnew.htm'):
    text = (ROOT / notes).read_text(encoding='utf-8')
    line = next((l for l in text.splitlines() if 'issues/83' in l), '')
    # The notes need not name the item, but where they do, they use its new name only.
    if not line or 'Switch Views' in line or 'Swap Preview Views' in line or '「ビューを切り替え」' in line or \
            '「プレビューの表示を入れ替え」' in line:
        fail(f'{notes}: the line of #83 does not name the item by a former name')

if failures:
    for f in failures:
        print('FAIL:', f, file=sys.stderr)
    sys.exit(1)
print('PASS check-swap-views-title')
