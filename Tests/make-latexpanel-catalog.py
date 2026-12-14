#!/usr/bin/env python3
"""Makes Resources/LaTeXPanel/DefaultButtons.plist, the catalog of the LaTeX Panel's buttons as TeXShop comes with
them: the identifier of each button and of each of its shapes, the tag of its cell, the commands and pictures of its
shapes, the titles of the compiled panels in each language and the sizes of their matrices.

What it is made from:
- Tests/Fixtures/LaTeXPanelBundledCompletion.plist, the completion.plist TeXShop came with up to 6.00. The same file
  came with TeXShop 3.92, 4.25, 5.58, 6.00 and the in-house 4.41.1 (compared byte for byte as property lists), so the
  catalog's commands are the only ones a former release put there (SURVEY).
- SHAPES below, the other shapes of 23 symbols, formerly in the panel's code.
- The compiled panels, Resources/Interfaces/*.lproj/completionpanel1.2.nib, as the application loads them.
- LEGACY_SHAPES below, the numbers the former versions kept the shape chosen under (LaTeXPanelShapes), fixed once and
  for all: the catalog's table of them (Legacy, LegacyShapesKeys) never follows the order of the catalog's shapes.
- BRACKETS below: the eight bracket keys of the first row of the Symbols page, which took the place of the first ten
  entries of Symbols.

With --check, the catalog is made in a temporary folder and compared with the one in the source tree; any difference
fails (run-latexpanel-catalog.py)."""
from pathlib import Path
import json, os, plistlib, re, subprocess, sys, tempfile

root = Path(__file__).resolve().parents[1]
CATALOG = root / 'Resources/LaTeXPanel/DefaultButtons.plist'
BUNDLED = root / 'Tests/Fixtures/LaTeXPanelBundledCompletion.plist'
SURVEY = ['TeXShop 3.92', 'TeXShop 4.25', 'TeXShop 4.41.1 (in-house)', 'TeXShop 5.58', 'TeXShop 6.00']

# The groups in the order of the panel's pages, the key of each in completion.plist, and where the tag of a cell
# leads in the key's list: the capitals of the Greek page have tags 44-54 for the entries 30-40, the accents of the
# International page tags 44-54 for the entries 35-45. Typeface tags 14 and 15 have no entry.
GROUPS = [('Math', 'Math'), ('Greek', 'Greek'), ('Symbols', 'Symbols'), ('Functions', 'Functions1'),
          ('International', 'International'), ('Environments', 'Environments'), ('Typeface', 'Typeface'),
          ('Customized', 'Customized')]
PICTURES = {'Math': 'm', 'Symbols': 's', 'Greek': 'g'}


def position_of_tag(group, tag):
    if group == 'Greek':
        return tag if tag < 30 else tag - 14 if tag >= 44 else None
    if group == 'International':
        return tag if tag < 35 else tag - 9 if tag >= 44 else None
    return tag


# The other shapes of the symbols: the key the former versions kept the choice under (LaTeXPanelShapes), the group
# and position of the button, and the commands and pictures of the shapes after the button's own.
SHAPES = [
    ('emptyset', 'Math', 6, ['\\varnothing'], ['m7v2']),
    ('leqslant', 'Symbols', 44, ['\\leq', '\\leqq'], ['s45v2', 's45v3']),
    ('geqslant', 'Symbols', 45, ['\\geq', '\\geqq'], ['s46v2', 's46v3']),
    ('nleqslant', 'Symbols', 54, ['\\nleq', '\\nleqq'], ['s55v2', 's55v3']),
    ('ngeqslant', 'Symbols', 43, ['\\ngeq', '\\ngeqq'], ['s44v2', 's44v3']),
    ('hbar', 'Math', 0, ['\\hslash'], ['m1v2']),
    ('triangle', 'Math', 10, ['\\vartriangle'], ['m11v2']),
    ('cdots', 'Symbols', 10, ['\\ldots'], ['s11v2']),
    ('subseteq', 'Symbols', 13, ['\\subseteqq'], ['s14v2']),
    ('supseteq', 'Symbols', 14, ['\\supseteqq'], ['s15v2']),
    ('propto', 'Symbols', 22, ['\\varpropto'], ['s23v2']),
    ('kappa', 'Greek', 11, ['\\varkappa'], ['g12v2']),
    ('Gamma', 'Greek', 30, ['\\varGamma'], ['g31v2']),
    ('Delta', 'Greek', 31, ['\\varDelta'], ['g32v2']),
    ('Theta', 'Greek', 32, ['\\varTheta'], ['g33v2']),
    ('Lambda', 'Greek', 33, ['\\varLambda'], ['g34v2']),
    ('Xi', 'Greek', 34, ['\\varXi'], ['g35v2']),
    ('Pi', 'Greek', 35, ['\\varPi'], ['g36v2']),
    ('Sigma', 'Greek', 36, ['\\varSigma'], ['g37v2']),
    ('Upsilon', 'Greek', 37, ['\\varUpsilon'], ['g38v2']),
    ('Phi', 'Greek', 38, ['\\varPhi'], ['g39v2']),
    ('Psi', 'Greek', 39, ['\\varPsi'], ['g40v2']),
    ('Omega', 'Greek', 40, ['\\varOmega'], ['g41v2']),
]


# The bracket keys of the first row of the Symbols page, tags 0-7, with new identifiers (Symbols.55 to Symbols.62, after
# the entries of completion.plist): the name of each and its two halves. Each has six shapes, the pair as it is, with
# \big, \Big, \bigg and \Bigg, and with \left and \right, all putting the selection or the insertion point between
# them (after a space where the opening ends in a letter); their pictures are s56 to s63 and v2 to v6 after them (PAIRS in Artwork/LaTeXPanel/generate-latex-panel-images.py).
BRACKETS = [
    ('parentheses', '(', ')'),
    ('braces', '\\{', '\\}'),
    ('brackets', '[', ']'),
    ('angles', '\\langle', '\\rangle'),
    ('bars', '|', '|'),
    ('doublebars', '\\|', '\\|'),
    ('floor', '\\lfloor', '\\rfloor'),
    ('ceiling', '\\lceil', '\\rceil'),
]
FIRST_BRACKET = 55
BRACKET_SIZES = [('plain', '', ''), ('big', '\\bigl', '\\bigr'), ('Big', '\\Bigl', '\\Bigr'),
                 ('bigg', '\\biggl', '\\biggr'), ('Bigg', '\\Biggl', '\\Biggr'), ('left', '\\left', '\\right')]

# The first ten entries of Symbols are no longer buttons; tags 8 and 9 stay empty.
RETIRED = {('Symbols', p) for p in range(10)}


def bracket_buttons():
    buttons = []
    for tag, (name, left, right) in enumerate(BRACKETS):
        identifier = 'Symbols.%d' % (FIRST_BRACKET + tag)
        picture = 's%d' % (FIRST_BRACKET + tag + 1)
        shapes = []
        for number, (size, opening, closing) in enumerate(BRACKET_SIZES):
            # A space after an opening that ends in a letter (\\langle, \\lfloor, \\lceil), so that a selection that
            # begins with a letter does not join the command's name.
            space = ' ' if left[-1].isalpha() else ''
            shapes.append({'ID': '%s/%s' % (identifier, size), 'Command': opening + left + space + '#SEL##INS#' + closing + right,
                           'Picture': picture if number == 0 else '%sv%d' % (picture, number + 1)})
        buttons.append({'ID': identifier, 'Tag': tag, 'Shapes': shapes})
    return buttons


# The shapes of the former versions by their numbers in LaTeXPanelShapes (0 the button's own), as the former panel's
# code had them: the key, the button and the identifier of each number. Fixed: a later catalog may put its shapes in
# another order, add or drop some, and these numbers still mean what they meant.
LEGACY_SHAPES = [
    ('emptyset', 'Math.6', ['Math.6/emptyset', 'Math.6/varnothing']),
    ('leqslant', 'Symbols.44', ['Symbols.44/leqslant', 'Symbols.44/leq', 'Symbols.44/leqq']),
    ('geqslant', 'Symbols.45', ['Symbols.45/geqslant', 'Symbols.45/geq', 'Symbols.45/geqq']),
    ('nleqslant', 'Symbols.54', ['Symbols.54/nleqslant', 'Symbols.54/nleq', 'Symbols.54/nleqq']),
    ('ngeqslant', 'Symbols.43', ['Symbols.43/ngeqslant', 'Symbols.43/ngeq', 'Symbols.43/ngeqq']),
    ('hbar', 'Math.0', ['Math.0/hbar', 'Math.0/hslash']),
    ('triangle', 'Math.10', ['Math.10/triangle', 'Math.10/vartriangle']),
    ('cdots', 'Symbols.10', ['Symbols.10/cdots', 'Symbols.10/ldots']),
    ('subseteq', 'Symbols.13', ['Symbols.13/subseteq', 'Symbols.13/subseteqq']),
    ('supseteq', 'Symbols.14', ['Symbols.14/supseteq', 'Symbols.14/supseteqq']),
    ('propto', 'Symbols.22', ['Symbols.22/propto', 'Symbols.22/varpropto']),
    ('kappa', 'Greek.11', ['Greek.11/kappa', 'Greek.11/varkappa']),
    ('Gamma', 'Greek.30', ['Greek.30/Gamma', 'Greek.30/varGamma']),
    ('Delta', 'Greek.31', ['Greek.31/Delta', 'Greek.31/varDelta']),
    ('Theta', 'Greek.32', ['Greek.32/Theta', 'Greek.32/varTheta']),
    ('Lambda', 'Greek.33', ['Greek.33/Lambda', 'Greek.33/varLambda']),
    ('Xi', 'Greek.34', ['Greek.34/Xi', 'Greek.34/varXi']),
    ('Pi', 'Greek.35', ['Greek.35/Pi', 'Greek.35/varPi']),
    ('Sigma', 'Greek.36', ['Greek.36/Sigma', 'Greek.36/varSigma']),
    ('Upsilon', 'Greek.37', ['Greek.37/Upsilon', 'Greek.37/varUpsilon']),
    ('Phi', 'Greek.38', ['Greek.38/Phi', 'Greek.38/varPhi']),
    ('Psi', 'Greek.39', ['Greek.39/Psi', 'Greek.39/varPsi']),
    ('Omega', 'Greek.40', ['Greek.40/Omega', 'Greek.40/varOmega']),
]


def legacy_table(bundled):
    """What the former versions had under the buttons the migration still reads: the twelve custom buttons, whose
    entries of completion.plist are taken, and the buttons whose shapes LaTeXPanelShapes chose, by the numbers of the
    shapes (number 0 is the one an entry of completion.plist filled). From the bundled completion.plist and
    LEGACY_SHAPES only, never from the catalog. The entries of the other groups are not taken."""
    table = {}
    entries = bundled['Customized']
    for i in range(len(entries) // 2):
        table['Customized.%d' % i] = {'Shapes': ['Customized.%d/0' % i]}
    keys = {}
    for key, button, shapes in LEGACY_SHAPES:
        group, position = button.split('.')
        legacy = dict(GROUPS)[group]
        assert shapes[0] == '%s/%s' % (button, key) == '%s/%s' % (button, shape_name(bundled[legacy][int(position)])), button
        table[button] = {'Shapes': shapes}
        keys[key] = button
    return table, keys


def shape_name(command):
    """The name of a shape in its identifier: the environment or command it begins with, else 0."""
    found = re.match(r'\\begin\{([A-Za-z]+)\}', command) or re.match(r'\\([A-Za-z]+)', command)
    return found.group(1) if found else '0'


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


def make():
    bundled = plistlib.loads(BUNDLED.read_bytes())
    facts = nib_facts()
    base = facts['Base']
    extra = {(g, p): (key, commands, images) for key, g, p, commands, images in SHAPES}
    groups = []
    for name, legacy in GROUPS:
        entries = bundled[legacy]
        buttons = []
        if name == 'Customized':
            for i in range(len(entries) // 2):
                title, command = entries[2 * i], entries[2 * i + 1]
                buttons.append({'ID': 'Customized.%d' % i, 'Tag': i, 'LegacyTitle': title,
                                'Shapes': [{'ID': 'Customized.%d/0' % i, 'Command': command}]})
        else:
            tags = sorted(t for t in base[name]['Tags'] if position_of_tag(name, t) is not None
                          and position_of_tag(name, t) < len(entries) and (name, position_of_tag(name, t)) not in RETIRED)
            if name == 'Symbols':
                buttons.extend(bracket_buttons())
            for tag in tags:
                position = position_of_tag(name, tag)
                command = entries[position]
                identifier = '%s.%d' % (name, position)
                key, commands, images = extra.get((name, position), (None, [], []))
                first = {'ID': '%s/%s' % (identifier, key or shape_name(command)), 'Command': command}
                if name in PICTURES:
                    first['Picture'] = '%s%d' % (PICTURES[name], position + 1)
                shapes = [first] + [{'ID': '%s/%s' % (identifier, shape_name(c)), 'Command': c, 'Picture': p}
                                    for c, p in zip(commands, images)]
                assert len({s['ID'] for s in shapes}) == len(shapes), identifier
                button = {'ID': identifier, 'Tag': tag, 'Shapes': shapes}
                buttons.append(button)
        groups.append({'Name': name, 'LegacyKey': legacy, 'Buttons': buttons})
    # The titles of the compiled panels for the buttons of words, by language and button.
    titles = {}
    for language, matrices in facts.items():
        titles[language] = {}
        for group in groups:
            if group['Name'] not in ('Functions', 'International', 'Environments', 'Typeface'):
                continue
            for button in group['Buttons']:
                titles[language][button['ID']] = matrices[group['Name']]['Titles'][str(button['Tag'])]
    # The matrices: rows, columns and tags from the top left, the same in every language; the cell sizes by language.
    # The custom buttons are 5 rows of 6, as large as the Functions buttons (the compiled panels have 4 of 4).
    layout = {}
    for name, _ in GROUPS:
        if name == 'Customized':
            layout[name] = {'Rows': 5, 'Columns': 6, 'Tags': list(range(30))}
            continue
        shapes = {(m[name]['Rows'], m[name]['Columns'], tuple(m[name]['Tags'])) for m in facts.values()}
        assert len(shapes) == 1, name
        layout[name] = {'Rows': base[name]['Rows'], 'Columns': base[name]['Columns'], 'Tags': base[name]['Tags']}
    sizes = {language: {name: [m[name]['CellWidth'], m[name]['CellHeight']] for name, _ in GROUPS if name != 'Customized'}
             for language, m in facts.items()}
    for language in sizes:
        sizes[language]['Customized'] = sizes[language]['Functions']
    # The titles of the groups: those of the pages of the compiled panels, by language.
    pages = {language: {name: m[name]['PageTitle'] for name, _ in GROUPS} for language, m in facts.items()}
    for language, names in pages.items():
        assert all(names.values()), (language, names)
    # The shapes of the former versions by their numbers. This version's catalog has every one of them; a later one
    # may not, and the store then takes nothing for them.
    legacy, legacy_keys = legacy_table(bundled)
    shapes_now = {s['ID'] for g in groups for b in g['Buttons'] for s in b['Shapes']}
    buttons_now = {b['ID'] for g in groups for b in g['Buttons']}
    assert all(i in shapes_now for b, entry in legacy.items() if b in buttons_now for i in entry['Shapes']), 'a former shape is not in the catalog'
    # A button identifier is never used again: the bracket keys are not former entries.
    assert not any('%s.%d' % (g, p) == b['ID'] for g, p in RETIRED for b in bracket_buttons()), 'a bracket key has the identifier of a former entry'
    return {'Version': 1, 'Survey': SURVEY, 'Groups': groups, 'Titles': titles, 'GroupTitles': pages, 'Layout': layout,
            'CellSizes': sizes, 'Legacy': legacy, 'LegacyShapesKeys': legacy_keys}


def serialize(catalog):
    return plistlib.dumps(catalog, fmt=plistlib.FMT_XML, sort_keys=True)


if __name__ == '__main__':
    data = serialize(make())
    if '--check' in sys.argv:
        if CATALOG.read_bytes() != data:
            print('FAIL: Resources/LaTeXPanel/DefaultButtons.plist is not what make-latexpanel-catalog.py makes', file=sys.stderr)
            sys.exit(1)
        print('PASS: the catalog of the LaTeX Panel\'s buttons is what the bundled completion.plist, the other shapes and the compiled panels make')
    else:
        CATALOG.parent.mkdir(parents=True, exist_ok=True)
        CATALOG.write_bytes(data)
        print('wrote', CATALOG)
