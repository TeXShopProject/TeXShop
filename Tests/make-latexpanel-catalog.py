#!/usr/bin/env python3
"""Makes Resources/LaTeXPanel/DefaultButtons.plist, the catalog of the LaTeX Panel's buttons as TeXShop comes with
them, from the layout file (the JSON of the ideal layout the catalog is made from):

- the groups in the order of the panel's pages, the row of the panel each is in (Upper, Lower), the columns and rows
  of each page, its empty places (the tags without a button TeXShop comes with; none on the custom page, whose places
  are its list);
- each button: its identifier (group.tag), its tag, its Mode; each of its shapes: its identifier (button/name), its
  command, its picture (the Stem of its Image; none for a shape of Kind none, the shape it shares for Kind shared),
  TitleBase, Titles (12 languages), Usage, NeedsSelection, Aliases and Legacy (the button of the former catalog with
  the same command);
- ModeUsage, MarkUsage, and LegacyShapes (the shapes the numbers of LaTeXPanelShapes meant, by former key: the new
  shape of each number; a number whose shape is null in the layout file is left out, as one out of range).

What else it reads:
- Tests/Fixtures/LaTeXPanelBundledCompletion.plist, the completion.plist TeXShop came with up to 6.00 (the same in
  TeXShop 3.92, 4.25, 5.58, 6.00 and the in-house 4.41.1, compared byte for byte as property lists): the titles and
  commands the twelve custom buttons came with (LegacyTitle, LegacyCommand), the only entries migration compares.
- The compiled panels, Resources/Interfaces/*.lproj/completionpanel1.2.nib, as the application loads them: the titles
  of their pages and the sizes of their cells (the least width of a button of words), which the layout file has not.
  A page they do not have yet takes its title from PAGE_TITLES and the cell size of the page of symbols.

The layout file is the one --layout names, else the one the environment variable LATEX_PANEL_LAYOUT names, else
LAYOUT_NAME in the TeXShop-audit folder next to the repository (as Artwork/LaTeXPanel/generate-latex-panel-images.py).

With --check, the catalog is made in memory and compared with the one in the source tree; any difference fails
(run-latexpanel-catalog.py). With --output PATH, it is written there instead of into the source tree."""
from pathlib import Path
import argparse, json, os, plistlib, subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
CATALOG = root / 'Resources/LaTeXPanel/DefaultButtons.plist'
BUNDLED = root / 'Tests/Fixtures/LaTeXPanelBundledCompletion.plist'
SURVEY = ['TeXShop 3.92', 'TeXShop 4.25', 'TeXShop 4.41.1 (in-house)', 'TeXShop 5.58', 'TeXShop 6.00']
LAYOUT_NAME = 'LaTeXパネル理想配置-字形一覧-第10版.json'
DEFAULT_LAYOUT = root.parent / 'TeXShop-audit' / LAYOUT_NAME

# The pages of the lower row of the panel begin with this group; those before it are in the upper row.
FIRST_LOWER = 'Functions'
# The pages of symbols, shown by pictures; their cells keep their size.
SYMBOL_PAGES = ('Math', 'Greek', 'Symbols', 'ArrowsLogic')
# The key of the custom buttons in completion.plist of the former versions: the only group migration takes.
LEGACY_CUSTOM_KEY = 'Customized'
# The titles of a page the compiled panels do not have yet, by language (the names chosen for it). Once a compiled
# panel has the page, its title there must be this one.
PAGE_TITLES = {
    'ArrowsLogic': {'Base': 'Arrows & Logic', 'ja': '矢印・論理', 'de': 'Pfeile & Logik', 'fr': 'Flèches et logique',
                    'es': 'Flechas y lógica', 'it': 'Frecce e logica', 'nl': 'Pijlen en logica', 'pt': 'Setas e lógica',
                    'pt-PT': 'Setas e lógica', 'ro': 'Săgeți și logică', 'ko': '화살표·논리', 'zh_CN': '箭头与逻辑'},
}
# The page whose cell size a page the compiled panels do not have yet takes.
CELL_SIZE_OF = {'ArrowsLogic': 'Math', 'Customized': 'Functions'}


def arguments(argv):
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument('--layout', default=os.environ.get('LATEX_PANEL_LAYOUT', str(DEFAULT_LAYOUT)))
    parser.add_argument('--output', default=str(CATALOG))
    known, _ = parser.parse_known_args(argv)
    return Path(known.layout), Path(known.output)


def nib_facts():
    interfaces = root / 'Resources/Interfaces'
    entries = []
    for lproj in sorted(interfaces.glob('*.lproj')):
        folder = lproj / 'completionpanel1.2.nib'
        if not folder.exists():
            continue
        newer = folder / 'keyedobjects-101300.nib'
        entries.append('%s|%s' % (lproj.stem, newer if newer.exists() else folder / 'keyedobjects.nib'))
    with tempfile.TemporaryDirectory(prefix='latexpanel-catalog-') as tmp:
        binary = Path(tmp) / 'LaTeXPanelNibFacts'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', str(root / 'Tests/LaTeXPanelNibFacts.m'),
                        '-o', str(binary)], check=True)
        env = dict(os.environ, TMPDIR=tmp + '/')
        out = subprocess.run([str(binary), *entries], check=True, capture_output=True, env=env).stdout
    return json.loads(out)


def shape_entry(group, shape):
    """A shape of the layout file as the catalog has it."""
    entry = {'ID': shape['ID'], 'Command': shape['Command']}
    image = shape['Image']
    kind = image['Kind']
    assert kind in ('existing', 'redraw', 'new', 'shared', 'none'), (shape['ID'], kind)
    if kind != 'none':
        assert image.get('Stem'), shape['ID']
        entry['Picture'] = image['Stem']
    else:
        assert 'Stem' not in image, shape['ID']
    # The pages of symbols show pictures; the others their titles.
    assert (kind != 'none') == (group in SYMBOL_PAGES), (shape['ID'], kind)
    for key in ('TitleBase', 'Titles', 'Usage', 'Aliases'):
        if key in shape:
            entry[key] = shape[key]
    if shape.get('NeedsSelection'):
        entry['NeedsSelection'] = True
    if 'Legacy' in shape:
        entry['Legacy'] = {'ID': shape['Legacy']['ID'], 'Tag': shape['Legacy']['Tag']}
    return entry


def make(layout):
    bundled = plistlib.loads(BUNDLED.read_bytes())
    facts = nib_facts()
    languages = sorted(facts)
    names = [g['Name'] for g in layout['Groups']]
    assert FIRST_LOWER in names and names[-1] == 'Customized', names
    lower = names[names.index(FIRST_LOWER):]
    groups = []
    shape_ids, button_ids = {}, {}
    for group in layout['Groups']:
        name, columns, rows = group['Name'], group['Columns'], group['Rows']
        places = columns * rows
        buttons, tags = [], set()
        for button in group['Buttons']:
            tag = button['Tag']
            assert button['ID'] == '%s.%d' % (name, tag) and 0 <= tag < places and tag not in tags, button['ID']
            tags.add(tag)
            shapes = [shape_entry(name, s) for s in button['Shapes']]
            assert shapes, button['ID']
            for s in shapes:
                assert s['ID'].startswith(button['ID'] + '/') and s['ID'] not in shape_ids, s['ID']
                shape_ids[s['ID']] = button['ID']
            entry = {'ID': button['ID'], 'Tag': tag, 'Mode': button['Mode'], 'Shapes': shapes}
            buttons.append(entry)
            button_ids[button['ID']] = entry
        entry = {'Name': name, 'Tier': 'Lower' if name in lower else 'Upper', 'Columns': columns, 'Rows': rows,
                 'Buttons': sorted(buttons, key=lambda b: b['Tag'])}
        # The empty places of a page: its tags without a button TeXShop comes with. The custom page has none: its
        # places are the list of its buttons.
        if name != 'Customized':
            entry['EmptyTags'] = sorted(set(range(places)) - tags)
        else:
            assert sorted(tags) == list(range(len(tags))), 'the custom buttons are not the first places of their page'
            entry['LegacyKey'] = LEGACY_CUSTOM_KEY
        groups.append(entry)
    # The twelve custom buttons as the former versions came with them, at their places.
    custom = next(g for g in groups if g['Name'] == 'Customized')['Buttons']
    pairs = bundled[LEGACY_CUSTOM_KEY]
    assert len(pairs) == 2 * len(custom), 'the custom buttons are not the twelve TeXShop came with'
    legacy = {}
    for i, button in enumerate(custom):
        button['LegacyTitle'], button['LegacyCommand'] = pairs[2 * i], pairs[2 * i + 1]
        # The shape that took the place of the entry: the one whose former button is this one.
        former = [s['ID'] for s in button['Shapes'] if s.get('Legacy', {}).get('ID') == button['ID']]
        assert len(former) == 1, button['ID']
        legacy[button['ID']] = {'Shapes': former}
    # The shapes the numbers of LaTeXPanelShapes meant, by former key.
    legacy_shapes = {}
    for item in layout['LegacyShapes']:
        key, values = item['LegacyKey'], {}
        for number, value in item['Values'].items():
            assert int(number) >= 0, (key, number)
            target = value['NewShape']
            if target is None:
                # Not written (the shapes it moved to are the first of keys of one shape); the move is checked.
                moved = value['Moved']
                assert shape_ids.get(moved['NewShape']) == moved['NewButton'], (key, number)
                continue
            assert shape_ids.get(target) == value['NewButton'], (key, number, target)
            values[number] = target
        legacy_shapes[key] = {'Button': item['OldButton'], 'Shapes': values}
    # The titles of the pages, from the compiled panels; a page they have not, from PAGE_TITLES.
    pages = {}
    for language in languages:
        pages[language] = {}
        for name in names:
            compiled = facts[language].get(name, {}).get('PageTitle')
            if name in PAGE_TITLES:
                assert compiled is None or compiled == PAGE_TITLES[name][language], (language, name, compiled)
                compiled = PAGE_TITLES[name][language]
            assert compiled, (language, name)
            pages[language][name] = compiled
    # The least sizes of the cells in each language: those of the compiled panels.
    sizes = {}
    for language in languages:
        sizes[language] = {}
        for name in names:
            matrix = facts[language].get(name) if name not in CELL_SIZE_OF else None
            if matrix is None:
                matrix = facts[language][CELL_SIZE_OF[name]]
            sizes[language][name] = [matrix['CellWidth'], matrix['CellHeight']]
    # Every shape with titles has them in every language.
    for button in button_ids.values():
        for s in button['Shapes']:
            assert 'Titles' not in s or sorted(s['Titles']) == languages, s['ID']
    catalog = {'Version': 2, 'Survey': SURVEY, 'Source': {'Layout': layout['Version'], 'BaseCommit': layout['BaseCommit']},
               'Groups': groups, 'GroupTitles': pages, 'CellSizes': sizes, 'ModeUsage': layout['ModeUsage'],
               'MarkUsage': layout['MarkUsage'], 'Legacy': legacy, 'LegacyShapes': legacy_shapes}
    return catalog


def serialize(catalog):
    return plistlib.dumps(catalog, fmt=plistlib.FMT_XML, sort_keys=True)


if __name__ == '__main__':
    path, output = arguments(sys.argv[1:])
    if not path.exists():
        print('FAIL: no layout file at %s: pass --layout or set LATEX_PANEL_LAYOUT' % path, file=sys.stderr)
        sys.exit(2)
    data = serialize(make(json.loads(path.read_text(encoding='utf-8'))))
    if '--check' in sys.argv:
        if CATALOG.read_bytes() != data:
            print('FAIL: Resources/LaTeXPanel/DefaultButtons.plist is not what make-latexpanel-catalog.py makes', file=sys.stderr)
            sys.exit(1)
        print('PASS: the catalog of the LaTeX Panel\'s buttons is what the layout file, the bundled completion.plist and the compiled panels make')
    else:
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(data)
        print('wrote', output)
