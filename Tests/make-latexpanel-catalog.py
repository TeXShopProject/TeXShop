#!/usr/bin/env python3
"""Makes Resources/LaTeXPanel/DefaultButtons.plist, the catalog of the LaTeX Panel's buttons as TeXShop comes with
them, from the layout file (the JSON of the ideal layout the catalog is made from):

- the groups in the order of the panel's pages, the row of the panel each is in (Upper, Lower), the columns and rows
  of each page, its empty places (the tags without a button TeXShop comes with, the Document page's too);
- each button: its identifier (group.tag), its tag, its Mode, its Default (the shape it inserts when none is chosen,
  when the layout file gives one: one of its own shapes, with a command, or the catalog is not made); its shapes in
  the order of Shapes (MeaningOrder, when the layout file has it, only checks that order: another order stops it);
  each of its shapes: its identifier (button/name), its command, its picture (the Stem of its Image, whatever its Kind:
  the picture of its own, the one it shares (shared) or the one of another shape it uses again (reuse); none for Kind
  none and for a new picture not drawn yet, without a Stem, which shows its title instead), TitleBase, Titles (the
  languages the layout file has; the others show Base), Usage, NeedsSelection, Aliases and Legacy (the button of the
  former catalog with the same command; optional);
- LegacyShapes (the shapes the numbers of LaTeXPanelShapes meant, by former key: the new
  shape of each number; a number whose shape is null in the layout file is left out, as one out of range).

What else it reads:
- Tests/LaTeXPanelUsageTranslations.json (TRANSLATIONS), the descriptions of the shapes (Usage) in the languages
  the layout file has not, each with the Base text it was translated from. A language the layout file has is taken from
  it; a translation is taken only while its Base is the Base of the layout file (run-latexpanel-catalog.py fails on one
  that is not, so that it is translated again). It is not in Resources/LaTeXPanel, whose files all go into the
  application.
- Tests/Fixtures/LaTeXPanelBundledCompletion.plist, the completion.plist TeXShop came with up to 6.00 (the same in
  TeXShop 3.92, 4.25, 5.58, 6.00 and the in-house 4.41.1, compared byte for byte as property lists): the titles and
  commands of the twelve custom buttons the former versions came with, in their order (LegacyCustom), the only
  entries migration compares: an entry of completion.plist that is not one of them at its place becomes a button of
  the user's in an empty place.
- Tests/Fixtures/LaTeXPanelFormerDocumentButtons.plist, the twelve buttons of the Document page of the catalog before
  the page was laid out again (Customized.0 to Customized.11 of Resources/LaTeXPanel/DefaultButtons.plist at the parent
  of c16c34cbe): their shapes, commands, Default and former title, as FormerCustom of the international catalog, by
  which migration reads an element of Custom of that layout by its very identifier (the same identifiers mean other
  buttons now).
- The compiled panels, Resources/Interfaces/*.lproj/completionpanel1.2.nib, as the application loads them: the titles
  of their pages and the sizes of their cells (the least width of a button of words), which the layout file has not.
  A page they do not have yet takes its title from PAGE_TITLES and the cell size of the page of symbols.

The layout file is the one --layout names, else the one the environment variable LATEX_PANEL_LAYOUT names, else
LAYOUT_NAME in the TeXShop-audit folder next to the repository (as Artwork/LaTeXPanel/generate-latex-panel-images.py):
the layout file TeXShop ships, the latest whose audit has converged. The numbers the specification fixes are those of
the catalog made from REFERENCE_LAYOUT_NAME (the layout file checked against, which does not move); the checks of the
catalog shipped take what they expect from its own layout file.

--edition international (the default) or inhouse names the kind of layout file, never guessed from what it has. The
international one must have what migration needs: LegacyShapes and the twelve titles and commands of the bundled
completion.plist; it stops without them. The
in-house one (TetsuTeXShop's) has none of them, and the catalog made from it has no former keys, titles or commands
either; its empty places may be written as null among the buttons, and its pages the compiled panels have not
(Chemistry, Numbering) take their titles from the Titles of their groups (Base for a language without) and the cells of
Functions.

With --check, the catalog is made in memory and compared with the one in the source tree; any difference fails
(run-latexpanel-catalog.py). With --output PATH, it is written there instead of into the source tree."""
from pathlib import Path
import argparse, json, os, plistlib, re, subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
CATALOG = root / 'Resources/LaTeXPanel/DefaultButtons.plist'
BUNDLED = root / 'Tests/Fixtures/LaTeXPanelBundledCompletion.plist'
FORMER_DOCUMENT = root / 'Tests/Fixtures/LaTeXPanelFormerDocumentButtons.plist'
SURVEY = ['TeXShop 3.92', 'TeXShop 4.25', 'TeXShop 4.41.1 (in-house)', 'TeXShop 5.58', 'TeXShop 6.00']
LAYOUT_NAME = 'LaTeXパネル理想配置-字形一覧-第28版.json'
DEFAULT_LAYOUT = root.parent / 'TeXShop-audit' / LAYOUT_NAME
# The layout file the fixed numbers of the specification are of (the catalog checked against): not the one shipped.
REFERENCE_LAYOUT_NAME = 'LaTeXパネル理想配置-字形一覧-第21版.json'
REFERENCE_LAYOUT = root.parent / 'TeXShop-audit' / REFERENCE_LAYOUT_NAME
# The kinds of layout file (--edition).
EDITIONS = ('international', 'inhouse')
# The descriptions in the languages the layout file has not.
TRANSLATIONS = root / 'Tests/LaTeXPanelUsageTranslations.json'
# The pictures TeXShop comes with, each in a light and a dark form.
IMAGES = root / 'Resources/Images.xcassets'
# The kinds of Image of a shape.
IMAGE_KINDS = ('existing', 'redraw', 'new', 'shared', 'reuse', 'none')

# The pages of the lower row of the panel begin with this group; those before it are in the upper row.
FIRST_LOWER = 'Functions'
# The pages of symbols, shown by pictures; their cells keep their size.
SYMBOL_PAGES = ('Math', 'Greek', 'Symbols', 'ArrowsLogic', 'International')
# The key of the custom buttons in completion.plist of the former versions: the only group migration takes.
LEGACY_CUSTOM_KEY = 'Customized'
# The custom buttons the former versions came with (completion.plist, up to 6.00).
LEGACY_CUSTOM_COUNT = 12
# The titles of a page the compiled panels do not have yet, by language (the names chosen for it). Once a compiled
# panel has the page, its title there must be this one.
PAGE_TITLES = {
    'ArrowsLogic': {'Base': 'Arrows & Logic', 'ja': '矢印・論理', 'de': 'Pfeile & Logik', 'fr': 'Flèches et logique',
                    'es': 'Flechas y lógica', 'it': 'Frecce e logica', 'nl': 'Pijlen en logica', 'pt': 'Setas e lógica',
                    'pt-PT': 'Setas e lógica', 'ro': 'Săgeți și logică', 'ko': '화살표·논리', 'zh_CN': '箭头与逻辑'},
}
# Pages renamed since the compiled panels: Math holds what a formula is built of, Symbols the symbols of relations and
# operations, so neither title says "symbols" alone.
RENAMED_PAGE_TITLES = {
    'Math': {'Base': 'Formulas', 'ja': '数式', 'de': 'Formeln', 'fr': 'Formules', 'es': 'Fórmulas', 'it': 'Formule',
             'nl': 'Formules', 'pt': 'Fórmulas', 'pt-PT': 'Fórmulas', 'ro': 'Formule', 'ko': '수식', 'zh_CN': '公式'},
    'Symbols': {'Base': 'Relations & Operators', 'ja': '関係・演算', 'de': 'Relationen & Operatoren',
                'fr': 'Relations et opérateurs', 'es': 'Relaciones y operadores', 'it': 'Relazioni e operatori',
                'nl': 'Relaties en operatoren', 'pt': 'Relações e operadores', 'pt-PT': 'Relações e operadores',
                'ro': 'Relații și operatori', 'ko': '관계·연산', 'zh_CN': '关系与运算'},
}
# The user's own page (international edition): it has no button TeXShop comes with, so the layout file has not it. It is
# the last of the lower row, laid out as the Document page.
USER_PAGE = {'Name': 'User', 'Tier': 'Lower', 'Columns': 6, 'Rows': 6}
USER_PAGE_TITLES = {'Base': 'Custom', 'ja': 'カスタム', 'de': 'Eigene', 'fr': 'Personnalisé', 'es': 'Personalizado',
                    'it': 'Personalizzato', 'nl': 'Aangepast', 'pt': 'Personalizado', 'pt-PT': 'Personalizado',
                    'ro': 'Personalizat', 'ko': '사용자 설정', 'zh_CN': '自定义'}
# The page whose cell size a page the compiled panels do not have yet takes.
CELL_SIZE_OF = {'ArrowsLogic': 'Math', 'Customized': 'Functions', 'Chemistry': 'Functions', 'Numbering': 'Functions'}
# The pages the compiled panels have.
KNOWN_PAGES = ('Math', 'Greek', 'Symbols', 'International', 'Functions', 'Environments', 'Typeface', 'Customized')


def arguments(argv):
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument('--layout', default=os.environ.get('LATEX_PANEL_LAYOUT', str(DEFAULT_LAYOUT)))
    parser.add_argument('--output', default=str(CATALOG))
    known, _ = parser.parse_known_args(argv)
    return Path(known.layout), Path(known.output)


def edition_of(argv):
    """The kind of layout file --edition names: international unless it says inhouse."""
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument('--edition', default='international', choices=EDITIONS)
    return parser.parse_known_args(argv)[0].edition


def picture_of(shape):
    """The picture a shape of the layout file shows, by its Image: its Stem, whatever its Kind (its own picture, the one
    it shares, the one of another shape it uses again); none for Kind none and for a new picture without a Stem."""
    return shape.get('Image', {}).get('Stem') or None


def has_picture(stem):
    """Whether TeXShop comes with a picture, light and dark."""
    contents = IMAGES / ('%s.imageset' % stem) / 'Contents.json'
    if not contents.exists():
        return False
    images = json.loads(contents.read_text(encoding='utf-8')).get('images', [])
    dark = lambda i: any(a.get('value') == 'dark' for a in i.get('appearances', []))
    return any(i.get('filename') and not dark(i) for i in images) and any(i.get('filename') and dark(i) for i in images)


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


class LayoutError(Exception):
    """A layout file the catalog is not made from: what is wrong with it."""


def default_of(button):
    """The Default of a button of the layout file, None for none. It must name one of the button's own shapes, whose
    command is not empty; MeaningOrder, when there is one, must be the order of Shapes (the order of the chevron is that
    of Shapes, and the layout file gives Shapes in the order of meaning)."""
    order = [s['ID'] for s in button['Shapes']]
    if 'MeaningOrder' in button and button['MeaningOrder'] != order:
        raise LayoutError('%s: MeaningOrder %s is not the order of Shapes %s' % (button['ID'], button['MeaningOrder'], order))
    if 'Default' not in button:
        return None
    default = button['Default']
    own = {s['ID']: s for s in button['Shapes']}
    if not isinstance(default, str) or default not in own:
        raise LayoutError('%s: Default %r is not one of its own shapes' % (button['ID'], default))
    if not own[default]['Command']:
        raise LayoutError('%s: Default %s inserts nothing' % (button['ID'], default))
    return default


def buttons_of(group):
    """The buttons of a group of the layout file; an empty place may be written as null among them (the in-house
    layout file)."""
    return [b for b in group['Buttons'] if b is not None]


def unreadable(layout, languages, edition='international'):
    """What in a layout file this generator cannot make a catalog of, one line for each kind of difference, with a few
    places as examples: none for a layout file of the edition given."""
    problems = {}

    def problem(kind, where):
        problems.setdefault(kind, []).append(where)

    for group in layout['Groups']:
        name = group['Name']
        if name not in PAGE_TITLES and name not in CELL_SIZE_OF and name not in KNOWN_PAGES:
            problem('a page neither the compiled panels nor PAGE_TITLES and CELL_SIZE_OF have', name)
        elif name not in KNOWN_PAGES and name not in PAGE_TITLES and not (group.get('Titles') or {}).get('Base'):
            problem('a page the compiled panels have not, without a Base title of its group', name)
        for button in buttons_of(group):
            for shape in button['Shapes']:
                image = shape.get('Image', {})
                kind = image.get('Kind')
                if kind not in IMAGE_KINDS:
                    problem('an Image of a Kind the generator does not know', '%s (%s)' % (shape['ID'], kind))
                elif kind == 'none' and image.get('Stem'):
                    problem('an Image of Kind none with a Stem', shape['ID'])
                elif kind in ('existing', 'redraw', 'shared') and not image.get('Stem'):
                    problem('an Image without a Stem', shape['ID'])
                elif kind == 'reuse' and not image.get('Stem'):
                    problem('an Image of Kind reuse without the Stem of the picture it uses again', shape['ID'])
                elif kind == 'reuse' and not has_picture(image['Stem']):
                    problem('an Image of Kind reuse whose picture TeXShop does not come with, light and dark', '%s (%s)' % (shape['ID'], image['Stem']))
                if kind is not None and kind != 'none' and picture_of(shape) and name not in SYMBOL_PAGES and edition == 'international':
                    problem('a picture on a page of titles', shape['ID'])
                if 'Titles' in shape and (not isinstance(shape['Titles'], dict) or not set(shape['Titles']) <= set(languages) | {'Base'}):
                    problem('Titles in languages the compiled panels have not', shape['ID'])
                if not isinstance(shape.get('Usage', {}), dict):
                    problem('a Usage that is not a dictionary of languages', shape['ID'])
    if edition == 'international' and 'LegacyShapes' not in layout:
        problem('no LegacyShapes (the shapes the numbers of LaTeXPanelShapes meant)', '(top level)')
    return ['%s: %s%s' % (kind, ', '.join(where[:5]), ' and %d more' % (len(where) - 5) if len(where) > 5 else '')
            for kind, where in problems.items()]


def usage_translations():
    """The translations of the descriptions: Usage by shape; none without the file."""
    if not TRANSLATIONS.exists():
        return {'Usage': {}}
    return json.loads(TRANSLATIONS.read_text(encoding='utf-8'))


def translated(value, translation):
    """A description of the layout file (a dictionary of languages) with the languages of its translation it has not,
    when the translation was made from its Base; else as it is."""
    if not isinstance(value, dict) or not isinstance(translation, dict) or translation.get('Base') != value.get('Base'):
        return value
    merged = {language: text for language, text in translation.items() if language != 'Base'}
    merged.update(value)
    return merged


def shape_entry(group, shape, edition='international', translations=None):
    """A shape of the layout file as the catalog has it."""
    entry = {'ID': shape['ID'], 'Command': shape['Command']}
    assert shape['Image']['Kind'] in IMAGE_KINDS, (shape['ID'], shape['Image'])
    picture = picture_of(shape)
    if picture is not None:
        entry['Picture'] = picture
    for key in ('TitleBase', 'Titles', 'Usage', 'Aliases'):
        if key in shape:
            entry[key] = shape[key]
    if 'Usage' in shape and translations is not None:
        entry['Usage'] = translated(shape['Usage'], translations['Usage'].get(shape['ID']))
    if shape.get('NeedsSelection'):
        entry['NeedsSelection'] = True
    if edition == 'international' and 'Legacy' in shape:
        entry['Legacy'] = {'ID': shape['Legacy']['ID'], 'Tag': shape['Legacy']['Tag']}
    return entry


def make(layout, edition='international'):
    assert edition in EDITIONS, edition
    international = edition == 'international'
    bundled = plistlib.loads(BUNDLED.read_bytes())
    facts = nib_facts()
    languages = sorted(facts)
    translations = usage_translations()
    problems = unreadable(layout, languages, edition)
    if problems:
        raise LayoutError('it is not of the form of the %s layout file:\n  ' % edition + '\n  '.join(problems))
    names = [g['Name'] for g in layout['Groups']]
    assert FIRST_LOWER in names and names[-1] == 'Customized', names
    lower = names[names.index(FIRST_LOWER):]
    groups = []
    shape_ids, button_ids = {}, {}
    for group in layout['Groups']:
        name, columns, rows = group['Name'], group['Columns'], group['Rows']
        places = columns * rows
        buttons, tags = [], set()
        for button in buttons_of(group):
            tag = button['Tag']
            assert button['ID'] == '%s.%d' % (name, tag) and 0 <= tag < places and tag not in tags, button['ID']
            tags.add(tag)
            shapes = [shape_entry(name, s, edition, translations) for s in button['Shapes']]
            assert shapes, button['ID']
            for s in shapes:
                assert s['ID'].startswith(button['ID'] + '/') and s['ID'] not in shape_ids, s['ID']
                shape_ids[s['ID']] = button['ID']
            entry = {'ID': button['ID'], 'Tag': tag, 'Mode': button['Mode'], 'Shapes': shapes}
            default = default_of(button)
            if default is not None:
                entry['Default'] = default
            buttons.append(entry)
            button_ids[button['ID']] = entry
        entry = {'Name': name, 'Tier': 'Lower' if name in lower else 'Upper', 'Columns': columns, 'Rows': rows,
                 'Buttons': sorted(buttons, key=lambda b: b['Tag'])}
        # The empty places of a page: its tags without a button TeXShop comes with, the Document page's too.
        entry['EmptyTags'] = sorted(set(range(places)) - tags)
        if name == 'Customized' and international:
            entry['LegacyKey'] = LEGACY_CUSTOM_KEY
        groups.append(entry)
    legacy, legacy_shapes = [], {}
    if international:
        legacy, legacy_shapes = legacy_of(layout, groups, bundled, shape_ids)
    # The titles of the pages, from the compiled panels; a page they have not, from PAGE_TITLES.
    pages = {}
    for language in languages:
        pages[language] = {}
        for name in names:
            compiled = facts[language].get(name, {}).get('PageTitle')
            if name in PAGE_TITLES:
                assert compiled is None or compiled == PAGE_TITLES[name][language], (language, name, compiled)
                compiled = PAGE_TITLES[name][language]
            elif name in RENAMED_PAGE_TITLES:
                compiled = RENAMED_PAGE_TITLES[name][language]
            elif compiled is None and name not in KNOWN_PAGES:
                # A page of the in-house layout file: the title of its group in the language, else Base.
                titles = next(g for g in layout['Groups'] if g['Name'] == name).get('Titles') or {}
                compiled = titles.get(language) or titles.get('Base')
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
    catalog = {'Version': 2, 'Survey': SURVEY, 'Source': {'Layout': layout['Version'], 'BaseCommit': layout['BaseCommit']},
               'Groups': groups, 'GroupTitles': pages, 'CellSizes': sizes}
    if international:
        groups.append(dict(USER_PAGE, Buttons=[], EmptyTags=list(range(USER_PAGE['Columns'] * USER_PAGE['Rows']))))
        for language in languages:
            pages[language][USER_PAGE['Name']] = USER_PAGE_TITLES[language]
            sizes[language][USER_PAGE['Name']] = sizes[language]['Customized']
        catalog['LegacyCustom'], catalog['LegacyShapes'] = legacy, legacy_shapes
        catalog['FormerCustom'] = former_custom()
    return catalog


def former_custom():
    """The buttons of the Document page before it was laid out again, by their identifiers then."""
    former = plistlib.loads(FORMER_DOCUMENT.read_bytes())
    buttons = {}
    for button in former['Buttons']:
        shapes = [{'ID': s['ID'], 'Command': s['Command']} for s in button['Shapes']]
        assert button['ID'].startswith('Customized.') and button['Default'] in [s['ID'] for s in shapes], button['ID']
        assert all(s['ID'].startswith(button['ID'] + '/') and s['Command'] for s in shapes), button['ID']
        buttons[button['ID']] = {'Default': button['Default'], 'Title': button['Title'], 'Shapes': shapes}
    assert len(buttons) == LEGACY_CUSTOM_COUNT, len(buttons)
    return buttons


def legacy_of(layout, groups, bundled, shape_ids):
    """What migration takes from the international layout file: the titles and commands of the twelve custom buttons
    the former versions came with, in their order (from the bundled completion.plist), each a command of a shape of the
    Document page; the shapes the numbers of LaTeXPanelShapes meant. Stops (LayoutError) where one of them is missing."""
    pairs = bundled.get(LEGACY_CUSTOM_KEY)
    if not isinstance(pairs, list) or len(pairs) != 2 * LEGACY_CUSTOM_COUNT or not all(isinstance(p, str) for p in pairs):
        raise LayoutError('the bundled completion.plist has not the titles and commands of the %d custom buttons' % LEGACY_CUSTOM_COUNT)
    name = lambda command: re.match(r'\\[A-Za-z]+\*?', command).group(0)
    document = {name(s['Command']) for b in next(g for g in groups if g['Name'] == 'Customized')['Buttons'] for s in b['Shapes']}
    legacy = []
    for i in range(LEGACY_CUSTOM_COUNT):
        title, command = pairs[2 * i], pairs[2 * i + 1]
        # The command each inserts is on the Document page (with the marks of this version there).
        if name(command) not in document:
            raise LayoutError('the former custom button %d (%s) is not on the Document page' % (i, command))
        legacy.append({'Title': title, 'Command': command})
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
    return legacy, legacy_shapes


def serialize(catalog):
    return plistlib.dumps(catalog, fmt=plistlib.FMT_XML, sort_keys=True)


if __name__ == '__main__':
    path, output = arguments(sys.argv[1:])
    edition = edition_of(sys.argv[1:])
    if not path.exists():
        print('FAIL: no layout file at %s: pass --layout or set LATEX_PANEL_LAYOUT' % path, file=sys.stderr)
        sys.exit(2)
    try:
        data = serialize(make(json.loads(path.read_text(encoding='utf-8')), edition))
    except LayoutError as error:
        print('FAIL: the catalog is not made from %s: %s' % (path.name, error), file=sys.stderr)
        sys.exit(2)
    if '--check' in sys.argv:
        if CATALOG.read_bytes() != data:
            print('FAIL: Resources/LaTeXPanel/DefaultButtons.plist is not what make-latexpanel-catalog.py makes', file=sys.stderr)
            sys.exit(1)
        print('PASS: the catalog of the LaTeX Panel\'s buttons is what the layout file, the bundled completion.plist and the compiled panels make')
    else:
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(data)
        print('wrote', output)
