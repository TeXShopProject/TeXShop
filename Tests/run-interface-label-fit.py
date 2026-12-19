#!/usr/bin/env python3
"""Every window, panel and view in every localized nib shows its whole text.

Loads each compiled interface without ordering a window, applies the layout and
the text the application gives it after loading (for example the key binding
editor's guide, written in the language of the nib), and checks with
InterfaceLabelFit.m that

  * each label is as wide as its text, or, when it wraps, as tall;
  * each button title fits its cell, also with the automatic bezel that toolbar
    buttons use on macOS 26 and later; each matrix cell and each pop-up choice
    fits too;
  * the title of a pull-down button (its first item, which the menu hides) fits
    the room its arrow leaves;
  * each custom view of the toolbars, which TSDocument.nib keeps in views of
    their own, shows its whole text on its own (where the parts lie in those
    views does not matter), the Tags and Labels pull-downs with the titles and
    widths the toolbar gives them;
  * nothing a control draws reaches past its window, box, tab or other
    enclosing view, so a label wider than its window is found even when its
    frame is wide enough for its text;
  * no two controls draw over each other;
  * each input field has 3 points of room for its focus ring inside the
    window and beside the controls and scroll views next to it;
  * an input field that wraps its text has as much room above two lines of
    text as below them, and one between a scroll view and the window edge
    (the console's) is as far from both;
  * no two controls side by side or one above the other, and no two cells of a
    matrix (radio buttons, push buttons), are closer than 4 points, even where
    macOS 26 fills a bezel so thinly that it hardly shows; the title of a radio
    button or check box is 8 points from the next control;
  * no word of a wrapping label is wider than its lines;
  * the column headers of tables are whole, and the first row of a table starts
    below its header (tables without rows get sample rows);
  * no view draws outside the view that holds it where nothing clips it (since
    macOS 14 views do not clip their subviews);
  * a resizable window still does all this at its smallest size.

The Matrix and LaTeX panels are loaded with their own controllers, which lay
them out after loading, with the application's factory defaults and the files
the panels read from ~/Library/TeXShop in an isolated home.

Problems in windows that are not fixed yet are listed in
Fixtures/InterfaceLayoutKnownProblems.json: they are printed but do not fail
the check. A new problem fails it, and so does a listed one that is no longer
found. A group marked "before_macos" counts only on earlier systems.

Both compiled variants of a nib are checked where both exist; the application
loads keyedobjects-101300.nib. Placeholder titles replaced at run time
("Button", "Item 1") are skipped. The Settings window is composed from its own
labels and is checked by run-settings-product-shell.py.

  --images DIR   also write each window as drawn, as PNG files
  --focus-rings  draw the focus ring of each input field in those images
  --only NAME    check only the interfaces whose file name contains NAME"""
from pathlib import Path
import argparse, json, platform, re, subprocess, sys, tempfile
from macro_editor_sources import write_sources
from source_tree import include_args
from panel_sources import DEFINE, panel_controller_sources, panel_environment
root = Path(__file__).resolve().parents[1]
interfaces = root / 'Resources/Interfaces'
parser = argparse.ArgumentParser()
parser.add_argument('--images')
parser.add_argument('--only')
parser.add_argument('--focus-rings', action='store_true')
args = parser.parse_args()
macro_source = root / 'Sources/Macros/TSMacroEditor.m'
assert '[self installShortcutStatus];\n        [self hideNibShortcutRows];\n        [self installPlaceholderControls];\n        [self layoutDialogButtons];\n        [self installSidebar];' in macro_source.read_text(), \
    'The application lays out the macro editor as the check does'

def strings_for(lproj):
    own = lproj / 'Localizable.strings'
    return own if own.exists() else interfaces / 'en.lproj/Localizable.strings'

with tempfile.TemporaryDirectory(prefix='texshop-label-fit-') as tmp:
    tmp = Path(tmp)
    macro = macro_source.read_text()
    macro_sources = write_sources(root, tmp, 'MacroEditorLayout.inc')
    entries = []
    for lproj in sorted(interfaces.glob('*.lproj')):
        strings = strings_for(lproj)
        for item in sorted(lproj.iterdir()):
            # Settings*.xib
            # only supply controls: the Settings window builds its own labels from
            # SettingsCategories.strings (run-settings-product-shell.py covers them).
            if item.name.startswith('Settings'):
                continue
            if args.only and args.only not in item.name:
                continue
            label = f'{lproj.name}/{item.name}'
            if item.suffix == '.xib':
                out = tmp / f'{lproj.name}-{item.stem}.nib'
                subprocess.run(['xcrun', 'ibtool', '--compile', str(out), str(item)], check=True, stdout=subprocess.DEVNULL)
                compiled = sorted(out.glob('keyedobjects*.nib')) if out.is_dir() else [out]
            elif item.suffix == '.nib' and item.is_dir():
                compiled = sorted(item.glob('keyedobjects*.nib'))
            elif item.suffix == '.nib':
                compiled = [item]
            else:
                continue
            for nib in compiled:
                entries.append(f'{label}/{nib.name}|{nib}|{strings}')
    binary = tmp / 'InterfaceLabelFit'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-Wno-incomplete-implementation', '-framework', 'Carbon', '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'AVKit', '-framework', 'WebKit',
                    DEFINE, '-I', str(tmp), '-I', str(root / 'Tests'), *include_args(root),
                    str(root / 'Tests/InterfaceLabelFit.m'),
                    # Each unit once: the macro editor's test document and the panels both need globals.m and the theme files.
                    *dict.fromkeys(str(Path(x).resolve()) for x in [*macro_sources, *panel_controller_sources(root)]),
                    '-o', str(binary)], check=True)
    extra = (['--images', str(Path(args.images).resolve())] + (['--focus-rings'] if args.focus_rings else [])) if args.images else []
    if args.images:
        Path(args.images).mkdir(parents=True, exist_ok=True)
    # The Matrix and LaTeX panels read their files from ~/Library/TeXShop: an isolated home has them.
    env = panel_environment(root, tmp / 'home')
    result = subprocess.run([str(binary), *extra, *entries], capture_output=True, text=True, timeout=1800, env=env)
    if result.returncode not in (0, 1) or not result.stdout.strip():
        print(result.stdout, end='')
        print(result.stderr[-3000:], file=sys.stderr)
        sys.exit(result.returncode or 2)

# Problems already known in windows that are not fixed yet (Fixtures/InterfaceLayoutKnownProblems.json) are
# printed but do not fail the check.
def normalized(line):
    line = re.sub(r'keyedobjects(-101300|-110000)?\.nib', '*', line.strip())
    return re.sub(r' at its smallest size \d+x\d+', ' (smallest size)', line)
groups = json.loads((root / 'Tests/Fixtures/InterfaceLayoutKnownProblems.json').read_text())['known']
# A group with "before_macos" is known only on earlier systems, where the application lays the window out
# differently (the console keeps its square bars before macOS 26).
macos = int(platform.mac_ver()[0].split('.')[0] or 0)
groups = [group for group in groups if macos < group.get('before_macos', 1000)]
known = {line for group in groups for line in group['problems']}
intermittent = {line for group in groups if group.get('intermittent') for line in group['problems']}
found, summary = set(), ''
for line in result.stdout.splitlines():
    if line.startswith(('PASS', 'FAIL')):
        summary = line
        continue
    found.add(normalized(line))
    print(('known: ' if normalized(line) in known else '') + line)
new = sorted(found - known)
gone = sorted(known - found - intermittent) if not args.only else []
for line in gone:
    print(f'NO LONGER FOUND (remove it from the known problems): {line}')
if new or gone:
    print(f'FAIL: {len(new)} new problems, {len(gone)} known problems no longer found')
    sys.exit(1)
print(summary if summary.startswith('PASS') else f'PASS: no problems apart from the {len(found)} known ones listed above (Fixtures/InterfaceLayoutKnownProblems.json)')
