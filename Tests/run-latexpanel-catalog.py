#!/usr/bin/env python3
"""The catalog of the LaTeX Panel's buttons (Resources/LaTeXPanel/DefaultButtons.plist): that it is what
make-latexpanel-catalog.py makes from the layout file, that it has what the layout file has (groups, rows of the panel,
matrices, buttons, shapes, commands, pictures, Mode, titles, descriptions, NeedsSelection, aliases, the former keys),
the empty places of its pages, the descriptions in the twelve languages (those the layout file has not from
Tests/LaTeXPanelUsageTranslations.json, each translated from the Base the layout file has now), the marks of its commands (after the first #INS#, never in the argument of #SEL#, the same
number and places in the shapes of a button; the numbers each version of the layout file has are in EXPECTED), and, with TSLaTeXPanelCatalog
(LaTeXPanelCatalogChecks.m), the titles of the buttons and the names and descriptions of their shapes.

The layout file is the one --layout names, else LATEX_PANEL_LAYOUT, else the one in the TeXShop-audit folder next to the
repository (make-latexpanel-catalog.py).

The default shapes (Default, §2.2 of the specification) are checked with layout files made from that one (the Default of
every button taken away but those of a few) and with a layout file whose buttons all have one (--default-layout, else the
layout file itself), made into catalogs in a temporary folder only (the catalog of the source tree stays as it is): Default copied only where the
layout file has it, the generator stopping at a Default that is not one of the button's own shapes with a command and
at a MeaningOrder that is not the order of Shapes, the first shape of Typeface.10 Huge and its implicit one small, and
TSLaTeXPanelCatalog reading each Default (LaTeXPanelCatalogChecks.m --defaults).

  --mutations   also check that the checks find deliberate faults in make-latexpanel-catalog.py, TSLaTeXPanelCatalog.m
                and TSLaTeXPanelButton.m
  --only=A,B    with --mutations, only those whose names contain A or B"""
from pathlib import Path
import argparse, copy, functools, importlib.util, json, os, plistlib, re, subprocess, sys, tempfile
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
generator = root / 'Tests/make-latexpanel-catalog.py'
spec = importlib.util.spec_from_file_location('make_latexpanel_catalog', generator)
make_catalog = importlib.util.module_from_spec(spec)
spec.loader.exec_module(make_catalog)
layout_file, _ = make_catalog.arguments(sys.argv[1:])
if not layout_file.exists():
    sys.exit('FAIL: no layout file at %s: pass --layout or set LATEX_PANEL_LAYOUT' % layout_file)
layout = json.loads(layout_file.read_text(encoding='utf-8'))
# The compiled panels are read once for every catalog made here.
make_catalog.nib_facts = functools.lru_cache(maxsize=None)(make_catalog.nib_facts)
_parser = argparse.ArgumentParser(add_help=False)
_parser.add_argument('--default-layout', default=str(layout_file))
default_layout_file = Path(_parser.parse_known_args(sys.argv[1:])[0].default_layout)

# What each version of the layout file has, stated here once (the checks below and LaTeXPanelCatalogChecks.m compare the
# catalog with it). A new version of the layout file is taken in by adding its row: the version is the file's Version.
# The columns and rows of the pages, the same in every version but where a version says otherwise.
MATRICES = {'Math': [11, 5], 'Greek': [11, 5], 'Symbols': [11, 5], 'ArrowsLogic': [11, 5], 'International': [11, 5],
            'Functions': [6, 6], 'Environments': [4, 7], 'Customized': [6, 5]}
EXPECTED = {
    '第10版': {'Buttons': 350, 'Shapes': 440, 'LegacyKeys': 23, 'MarkedShapes': 15, 'Marks': 27, 'Aliased': 5,
               'NeedsSelection': ['Environments.25/begin'],
               'Matrices': dict(MATRICES, Typeface=[4, 5]),
               'Empty': {'Math': [], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': list(range(35, 44)), 'Functions': [34, 35], 'Environments': [26, 27],
                         'Typeface': [], 'Customized': list(range(12, 30))}},
    # The layout file the specification's numbers are of (§0: the one checked against, fixed).
    '第21版': {'Buttons': 358, 'Shapes': 711, 'LegacyKeys': 23, 'MarkedShapes': 23, 'Marks': 35, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 6]),
               'Empty': {'Math': [], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': [21, 22, 23], 'Customized': list(range(12, 30))},
               'Usage': 156, 'Titles': 96, 'WithoutLegacy': 401, 'OneShape': 225, 'OnPictures': 498, 'PicturelessOnPictures': 0,
               'FirstIsNotDefault': ['Math.39', 'Math.44', 'Typeface.10', 'Customized.0', 'Customized.3']},
    '第22版': {'Buttons': 358, 'Shapes': 713, 'LegacyKeys': 23, 'MarkedShapes': 23, 'Marks': 35, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 6]),
               'Empty': {'Math': [], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': [21, 22, 23], 'Customized': list(range(12, 30))}},
    # The Document page with 18 buttons and 12 empty places.
    '第23版': {'Buttons': 364, 'Shapes': 713, 'LegacyKeys': 23, 'MarkedShapes': 23, 'Marks': 35, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 6]),
               'Empty': {'Math': [], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': [21, 22, 23], 'Customized': list(range(18, 30))}},
    # The descriptions as short names of what each shape is for (fewer shapes described: those their title or picture
    # names were left without).
    # The pages of the lower row as many rows as fit in the tallest of them (the user's, 2026-12-17).
    # \\ldots beside \\cdots, \\ddag a shape of \\dag (the user's, 2026-12-17).
    '第24版': {'Buttons': 363, 'Shapes': 726, 'LegacyKeys': 23, 'MarkedShapes': 27, 'Marks': 39, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 7], Customized=[6, 6]),
               'Empty': {'Math': [54], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': list(range(21, 28)), 'Customized': list(range(18, 36))},
               'Usage': 131},
    # Every letter of International a picture (the user's, 2026-12-17).
    '第25版': {'Buttons': 363, 'Shapes': 726, 'LegacyKeys': 23, 'MarkedShapes': 27, 'Marks': 39, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 7], Customized=[6, 6]),
               'Empty': {'Math': [54], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': list(range(21, 28)), 'Customized': list(range(18, 36))},
               'Usage': 131},
    # eqnarray, eqnarray* and displaymath again, at the end of the menus of align, align* and \\[ \\] (the user's, 2026-12-17).
    '第26版': {'Buttons': 363, 'Shapes': 729, 'LegacyKeys': 23, 'MarkedShapes': 27, 'Marks': 39, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 7], Customized=[6, 6]),
               'Empty': {'Math': [54], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': list(range(21, 28)), 'Customized': list(range(18, 36))},
               'Usage': 134},
    # Every shape of more commands than one described, and the shapes of a button all described or none (the user's, 2026-12-18).
    '第27版': {'Buttons': 363, 'Shapes': 729, 'LegacyKeys': 23, 'MarkedShapes': 27, 'Marks': 39, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 7], Customized=[6, 6]),
               'Empty': {'Math': [54], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': list(range(21, 28)), 'Customized': list(range(18, 36))},
               'Usage': 277},
    # The titles of \\varlimsup and \\varliminf with one line over or under the whole of lim instead of one over or under each letter (#100, 2026-12-19).
    '第28版': {'Buttons': 363, 'Shapes': 729, 'LegacyKeys': 23, 'MarkedShapes': 27, 'Marks': 39, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 7], Customized=[6, 6]),
               'Empty': {'Math': [54], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': list(range(21, 28)), 'Customized': list(range(18, 36))},
               'Usage': 277},
}
if layout.get('Version') not in EXPECTED:
    sys.exit('FAIL: the layout file is %s: add what it has to EXPECTED in %s' % (layout.get('Version'), Path(__file__).name))
EXPECT = EXPECTED[layout['Version']]
EMPTY = EXPECT['Empty']
UPPER = ['Math', 'Symbols', 'ArrowsLogic', 'Greek', 'International']
LOWER = ['Functions', 'Environments', 'Typeface', 'Customized', 'User']
# The user's own page, which the layout file has not: every place is empty.
USER = {'Matrix': [6, 6], 'Empty': list(range(36))}
TOKEN = re.compile(r'#(?:SEL|INS|PASTE)#|•')
MARK = '•'


# The catalog of the source tree is made from this layout file (the one shipped): its descriptions must be in every
# language, from translations of its present Base texts. The layout file checked against (§0) is not held to that.
SHIPPED = plistlib.loads((root / 'Resources/LaTeXPanel/DefaultButtons.plist').read_bytes())['Source']['Layout'] == layout['Version']
TRANSLATIONS = make_catalog.TRANSLATIONS
# The commands of LaTeX in a description, which a translation keeps as they are (and \\, \%, \#).
LATEX_COMMAND = re.compile(r'\\[A-Za-z]+\*?|\\\\|\\[%#]')
# The tokens and the mark that never are in a description.
DESCRIPTION_TOKEN = re.compile(r'#(?:SEL|INS|PASTE)#')
# The descriptions of the shapes (Usage) are short names of what each shape is for, as menu items are: not sentences
# nor notes on where the selection goes, what package is needed or when it does not typeset (Settings shows the command).
# The longest a Japanese and a Base description may be, in characters.
USAGE_MAX = {'ja': 20, 'Base': 40}
# The words a description never has, in Japanese and in Base (case ignored).
USAGE_FORBIDDEN = {'ja': ['選択', 'カーソル', '組めない', 'パッケージ', '範囲'],
                   'Base': ['selection', 'selected', 'cursor', 'package', 'typeset']}
def check_languages(catalog):
    """The descriptions of the shapes of the catalog (Usage) in every language it has, and nothing else described (no
    ModeUsage, no MarkUsage: a description is the shape's short name alone). A list of failures."""
    languages = set(catalog['GroupTitles'])
    failures = []
    for s in (s for g in catalog['Groups'] for b in g['Buttons'] for s in b['Shapes'] if 'Usage' in s):
        if set(s['Usage']) != languages:
            failures.append('translations: %s has Usage in %d languages, not %d (lacks %s)' % (s['ID'], len(s['Usage']), len(languages), sorted(languages - set(s['Usage']))))
    for key in ('ModeUsage', 'MarkUsage'):
        if key in catalog:
            failures.append('descriptions: the catalog has %s: a description is the short name of its shape alone' % key)
    return failures


def check_brevity(catalog):
    """The descriptions of the shapes (Usage) as short names, in every language: none ending with a full stop, none of
    two sentences; Japanese within USAGE_MAX['ja'] characters without 。, Base within USAGE_MAX['Base']; neither with a
    word of USAGE_FORBIDDEN. A list of failures."""
    failures = []
    for s in (s for g in catalog['Groups'] for b in g['Buttons'] for s in b['Shapes'] if 'Usage' in s):
        for language, text in s['Usage'].items():
            where = 'descriptions: Usage of %s in %s (%r)' % (s['ID'], language, text)
            if not isinstance(text, str) or not text.strip():
                failures.append(where + ' is empty')
                continue
            if text.rstrip().endswith(('.', '\u3002', '\uff0e')) or re.search(r'[.:;]\s|\u3002|[;\uff1b]', text):
                failures.append(where + ' is a sentence, not a short name')
            if language in USAGE_MAX and len(text) > USAGE_MAX[language]:
                failures.append(where + ' is longer than %d characters' % USAGE_MAX[language])
            for word in USAGE_FORBIDDEN.get(language, []):
                if word.lower() in text.lower():
                    failures.append(where + ' says %r: Settings shows the command' % word)
    return failures


def check_described(catalog):
    """The descriptions given by button (the user's, 2026-12-18): a shape of more commands than one (\\bigl(…\\bigr),
    \\left\\{…\\right.: title rule iii does not name it by its first) has one, and the shapes of a button all have one or
    none have, so that a menu does not show some by their pictures and descriptions and others by their names. A list
    of failures."""
    failures = []
    for b in (b for g in catalog['Groups'] for b in g['Buttons'] if b):
        described = ['Usage' in s for s in b['Shapes']]
        if any(described) and not all(described):
            failures.append('descriptions: %s describes %s but not %s' % (b['ID'], [s['ID'] for s in b['Shapes'] if 'Usage' in s],
                                                                         [s['ID'] for s in b['Shapes'] if 'Usage' not in s]))
        for s in b['Shapes']:
            text = re.sub('#(?:SEL|INS|PASTE)#|\u2022\u2039[^\u203a]*\u203a|\u2022', '', s['Command']).strip()
            if 'Usage' not in s and re.match(r'\\[A-Za-z@]', text) and rule_iii(s['Command']) is None:
                failures.append('descriptions: %s inserts more commands than one (%r) without a description' % (s['ID'], s['Command']))
    return failures


def check_translations(translations, languages):
    """The translations of the descriptions against the layout file: each made from the Base it has now (else translate
    it again), for its shapes only, in the languages the catalog has, without tokens or marks, with the commands of its
    Base, without a full stop; none of a Mode or of the marks. A list of failures."""
    failures = []

    def check(ok, what):
        if not ok:
            failures.append('translations: ' + what)

    usage = {s['ID']: s['Usage'] for g in layout['Groups'] for b in g['Buttons'] if b for s in b['Shapes'] if 'Usage' in s}
    entries = [('Usage of %s' % i, t, usage.get(i)) for i, t in translations.get('Usage', {}).items()]
    check(not set(translations) - {'Note', 'Usage'}, 'descriptions other than those of the shapes: %s' % sorted(set(translations) - {'Note', 'Usage'}))
    for i in usage:
        check(i in translations.get('Usage', {}) or set(usage[i]) >= languages, 'Usage of %s: not translated' % i)
    for name, translation, theirs in entries:
        if theirs is None:
            check(False, '%s: the layout file has no such description' % name)
            continue
        check(translation.get('Base') == theirs.get('Base'), '%s: translated from %r, but the Base of the layout file is now %r: translate it again'
              % (name, translation.get('Base'), theirs.get('Base')))
        check(set(translation) - {'Base'} <= languages, '%s: languages the catalog has not: %s' % (name, sorted(set(translation) - {'Base'} - languages)))
        base = translation.get('Base', '')
        for language, text in translation.items():
            if language == 'Base':
                continue
            check(isinstance(text, str) and text.strip(), '%s in %s: empty' % (name, language))
            text = text if isinstance(text, str) else ''
            check(not DESCRIPTION_TOKEN.search(text) and '\u2022' not in text and '\u2039' not in text,
                  '%s in %s: a token or a mark (%r)' % (name, language, text))
            check(sorted(LATEX_COMMAND.findall(text)) == sorted(LATEX_COMMAND.findall(base)),
                  '%s in %s: the commands of its Base, not %s' % (name, language, sorted(LATEX_COMMAND.findall(text))))
            check(not text.rstrip().endswith(('.', '\u3002')), '%s in %s: a short name, without a full stop' % (name, language))
    return failures


def sel_argument(command, at):
    """The text of the argument #SEL# at `at` is in: the innermost {…} or […] around it (not \\{ or \\[), else the cell
    of a table, the part of a pair of delimiters or the line around it (between &, \\\\, \\middle, \\mid, \\bigm and its
    larger sizes, and line ends)."""
    escaped = lambda i: i > 0 and command[i - 1] == '\\'
    depth, start = 0, None
    for i in range(at - 1, -1, -1):
        c = command[i]
        if escaped(i):
            continue
        if c in '}]':
            depth += 1
        elif c in '{[':
            if depth == 0:
                start = i
                break
            depth -= 1
    if start is not None:
        close = {'{': '}', '[': ']'}[command[start]]
        depth = 0
        for j in range(start + 1, len(command)):
            c = command[j]
            if escaped(j):
                continue
            if c in '{[':
                depth += 1
            elif c in '}]':
                if depth == 0 and c == close:
                    return command[start + 1:j]
                depth -= 1
        return command[start + 1:]
    separators = ('&', '\\\\', '\n', '\\middle', '\\mid', '\\bigm', '\\Bigm', '\\biggm', '\\Biggm')
    before = max(command.rfind(s, 0, at) for s in separators)
    after = [k for k in (command.find(s, at) for s in separators) if k >= 0]
    return command[before + 1:min(after) if after else len(command)]


def lower_pages_not_full(catalog):
    """The pages of the lower row with fewer rows than fit in the tallest of them, in some language (the panel is as tall
    as its tallest page, so the others have room for more empty places)."""
    lower = [g for g in catalog['Groups'] if g['Tier'] == 'Lower']
    short = []
    for language, sizes in catalog['CellSizes'].items():
        tall = max(g['Rows'] * sizes[g['Name']][1] + (g['Rows'] - 1) * 4 for g in lower)
        short += ['%s (%s)' % (g['Name'], language) for g in lower if (g['Rows'] + 1) * sizes[g['Name']][1] + g['Rows'] * 4 <= tall]
    return short


def check_plist(catalog):
    """The catalog against the layout file. A list of failures."""
    failures = []

    def check(ok, what):
        if not ok:
            failures.append(what)
    short = lower_pages_not_full(catalog)
    check(not short, 'the pages of the lower row as many rows as fit in the tallest: ' + ', '.join(short))

    groups = catalog['Groups']
    check([g['Name'] for g in groups] == UPPER + LOWER, 'groups: in the order of the pages')
    check([g['Name'] for g in groups if g['Tier'] == 'Upper'] == UPPER and [g['Name'] for g in groups if g['Tier'] == 'Lower'] == LOWER,
          'groups: the rows of the panel')
    by_name = {g['Name']: g for g in groups}
    user = by_name.get('User', {})
    check(user.get('Buttons') == [] and [user.get('Columns'), user.get('Rows')] == USER['Matrix'] and user.get('EmptyTags') == USER['Empty'],
          'User: 6 columns by 6 rows, with no button TeXShop comes with')
    check(all(titles.get('User') for titles in catalog['GroupTitles'].values()) and catalog['GroupTitles']['Base']['User'] == 'Custom'
          and catalog['GroupTitles']['ja']['User'] == 'カスタム', 'User: a title in every language')
    check(all(sizes.get('User') == sizes['Customized'] for sizes in catalog['CellSizes'].values()), 'User: the cells of the Document page')
    buttons = shapes = 0
    for group in layout['Groups']:
        mine = by_name.get(group['Name'], {})
        check((mine.get('Columns'), mine.get('Rows')) == (group['Columns'], group['Rows']), '%s: columns and rows' % group['Name'])
        check([group['Columns'], group['Rows']] == EXPECT['Matrices'][group['Name']], '%s: %s columns and rows in the layout file' % (group['Name'], EXPECT['Matrices'][group['Name']]))
        check(mine.get('EmptyTags') == EMPTY[group['Name']], '%s: the empty places are %s, not %s' % (group['Name'], EMPTY[group['Name']], mine.get('EmptyTags')))
        check(sorted(set(range(group['Columns'] * group['Rows'])) - {b['Tag'] for b in group['Buttons']}) == EMPTY[group['Name']],
              '%s: the layout file has the empty places expected' % group['Name'])
        ours = {b['ID']: b for b in mine.get('Buttons', [])}
        check(len(ours) == len(group['Buttons']), '%s: as many buttons as the layout file' % group['Name'])
        for button in group['Buttons']:
            buttons += 1
            b = ours.get(button['ID'], {})
            check(b.get('Tag') == button['Tag'] and b.get('Mode') == button['Mode'], '%s: tag and Mode' % button['ID'])
            check([s['ID'] for s in b.get('Shapes', [])] == [s['ID'] for s in button['Shapes']], '%s: the shapes in order' % button['ID'])
            for s, theirs in zip(b.get('Shapes', []), button['Shapes']):
                shapes += 1
                image = theirs['Image']
                check(s['Command'] == theirs['Command'], '%s: command' % s['ID'])
                check(s.get('Picture') == (image.get('Stem') or None), '%s: picture (its Stem, none without)' % s['ID'])
                for key in ('TitleBase', 'Titles', 'Aliases'):
                    check(s.get(key) == theirs.get(key), '%s: %s' % (s['ID'], key))
                # The languages of the layout file as it has them; the others are translations.
                check(('Usage' in s) == ('Usage' in theirs) and all(s['Usage'].get(l) == t for l, t in theirs.get('Usage', {}).items()),
                      '%s: Usage' % s['ID'])
                check(bool(s.get('NeedsSelection')) == bool(theirs.get('NeedsSelection')), '%s: NeedsSelection' % s['ID'])
                check(s.get('Legacy') == theirs.get('Legacy'), '%s: Legacy' % s['ID'])
            check(b.get('Default') == button.get('Default'), '%s: Default' % button['ID'])
    check(buttons == EXPECT['Buttons'] and shapes == EXPECT['Shapes'], 'catalog: %d buttons and %d shapes, not %d and %d' % (EXPECT['Buttons'], EXPECT['Shapes'], buttons, shapes))
    check('ModeUsage' not in catalog and 'MarkUsage' not in catalog, 'catalog: no ModeUsage and no MarkUsage (a description is the short name of its shape alone)')
    if SHIPPED:
        failures += check_languages(catalog) + check_brevity(catalog) + check_described(catalog)
    # The numbers the specification fixes for the layout file checked against (§0, §3.4, §3.6, §6).
    every = [s for g in groups for b in g['Buttons'] for s in b['Shapes']]
    on_pictures = [s for g in groups if g['Name'] in make_catalog.SYMBOL_PAGES for b in g['Buttons'] for s in b['Shapes']]
    counted = {'Usage': sum('Usage' in s for s in every), 'Titles': sum('Titles' in s for s in every),
               'WithoutLegacy': sum('Legacy' not in s for s in every),
               'OneShape': sum(len(b['Shapes']) == 1 for g in groups for b in g['Buttons']),
               'OnPictures': len(on_pictures), 'PicturelessOnPictures': sum('Picture' not in s for s in on_pictures),
               'FirstIsNotDefault': [b['ID'] for g in groups for b in g['Buttons'] if b['Shapes'][0]['ID'] != b.get('Default')]}
    for key, value in counted.items():
        if key in EXPECT:
            check(value == EXPECT[key], '%s: %s, not %s' % (key, EXPECT[key], value))
    needing = [s['ID'] for g in groups for b in g['Buttons'] for s in b['Shapes'] if s.get('NeedsSelection')]
    check(needing == EXPECT['NeedsSelection'], 'NeedsSelection: only %s, not %s' % (EXPECT['NeedsSelection'], needing))
    # The former keys of LaTeXPanelShapes: the new shape of each number the layout file writes, none for null.
    legacy = catalog.get('LegacyShapes', {})
    check(len(legacy) == EXPECT['LegacyKeys'] and len(layout['LegacyShapes']) == EXPECT['LegacyKeys'], 'LegacyShapes: %d keys, not %d' % (EXPECT['LegacyKeys'], len(legacy)))
    for item in layout['LegacyShapes']:
        mine = legacy.get(item['LegacyKey'], {})
        expected = {n: v['NewShape'] for n, v in item['Values'].items() if v['NewShape'] is not None}
        check(mine.get('Shapes') == expected and mine.get('Button') == item['OldButton'], 'LegacyShapes: %s' % item['LegacyKey'])
    # The marks: after the first #INS#, never in the argument of #SEL#, the same number and places in every shape of a
    # button (counted by the tokens before each).
    marked = marks = 0
    for g in groups:
        for b in g['Buttons']:
            patterns = set()
            for s in b['Shapes']:
                command = s['Command']
                found = [(m.start(), m.group()) for m in TOKEN.finditer(command)]
                places = tuple(i for i, (_, t) in enumerate(found) if t == MARK)
                patterns.add(places)
                if not places:
                    continue
                marked += 1
                marks += len(places)
                first = command.find('#INS#')
                check(first >= 0 and all(at > first for at, t in found if t == MARK), '%s: the marks are after the first #INS#' % s['ID'])
                for at, t in found:
                    if t == '#SEL#':
                        check(MARK not in sel_argument(command, at), '%s: no mark in the argument of #SEL#' % s['ID'])
            check(len(patterns) == 1, '%s: its shapes have marks in the same number and places' % b['ID'])
    check(marked == EXPECT['MarkedShapes'] and marks == EXPECT['Marks'], 'marks: %d shapes and %d marks, not %d and %d' % (EXPECT['MarkedShapes'], EXPECT['Marks'], marked, marks))
    return failures


def run_objc(catalog_path, catalog_source=None, button_source=None):
    with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-catalog-') as tmp:
        tmp = Path(tmp)
        sources = []
        for name, text in (('TSLaTeXPanelCatalog.m', catalog_source), ('TSLaTeXPanelButton.m', button_source)):
            if text is None:
                sources.append(str(source_file(root, name)))
            else:
                (tmp / name).write_text(text, encoding='utf-8')
                sources.append(str(tmp / name))
        binary = tmp / 'LaTeXPanelCatalogChecks'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-framework', 'Cocoa', *include_args(root),
                        str(root / 'Tests/LaTeXPanelCatalogChecks.m'), *sources, '-o', str(binary)], check=True)
        home = tmp / 'home'; home.mkdir()
        private = tmp / 'tmp'; private.mkdir()
        env = dict(os.environ, CFFIXED_USER_HOME=str(home), HOME=str(home), TMPDIR=str(private) + '/',
                   TS_LATEXPANEL_EXPECTED=json.dumps(dict(EXPECT, Matrices=dict(EXPECT['Matrices'], User=USER['Matrix']), Empty=dict(EMPTY, User=USER['Empty']))))
        return subprocess.run([str(binary), str(catalog_path)], capture_output=True, text=True, timeout=120, env=env)


def defaults_read(catalog, catalog_source=None, button_source=None):
    """The default shapes of a catalog (a property list) as TSLaTeXPanelCatalog reads them, by button; and the failures
    of LaTeXPanelCatalogChecks.m --defaults."""
    with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-defaults-') as tmp:
        path = Path(tmp) / 'DefaultButtons.plist'
        path.write_bytes(make_catalog.serialize(catalog))
        sources = []
        for name, text in (('TSLaTeXPanelCatalog.m', catalog_source), ('TSLaTeXPanelButton.m', button_source)):
            if text is None:
                sources.append(str(source_file(root, name)))
            else:
                (Path(tmp) / name).write_text(text, encoding='utf-8')
                sources.append(str(Path(tmp) / name))
        binary = Path(tmp) / 'LaTeXPanelCatalogChecks'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-framework', 'Cocoa', *include_args(root),
                        str(root / 'Tests/LaTeXPanelCatalogChecks.m'), *sources, '-o', str(binary)], check=True)
        home = Path(tmp) / 'home'; home.mkdir()
        private = Path(tmp) / 'tmp'; private.mkdir()
        env = dict(os.environ, CFFIXED_USER_HOME=str(home), HOME=str(home), TMPDIR=str(private) + '/')
        r = subprocess.run([str(binary), str(path), '--defaults'], capture_output=True, text=True, timeout=120, env=env)
        failures = [l for l in r.stderr.splitlines() if l.startswith('FAIL')]
        try:
            read = json.loads(r.stdout)
        except ValueError:
            read = {}
            failures.append('FAIL: Default: the catalog read gives no default shapes (%d)' % r.returncode)
        return read, failures


def check_defaults(generator=make_catalog, catalog_source=None, button_source=None):
    """The default shapes (§2.2, §4.1, §6): what the generator writes and where it stops, and what the catalog reads.
    A list of failures."""
    failures = []

    def check(ok, what):
        if not ok:
            failures.append('Default: ' + what)

    def buttons_of(group):
        return [b for b in group['Buttons'] if b]

    def button_of(probe, identifier):
        return next(b for g in probe['Groups'] for b in g['Buttons'] if b and b['ID'] == identifier)

    def stops(probe):
        try:
            generator.make(probe)
        except generator.LayoutError:
            return True
        except Exception as error:  # Stopped, but not as a layout file the catalog is not made from.
            return 'stopped otherwise: %r' % error
        return False

    # Copied only where the layout file gives it, wherever the shape is in the order: the Default of every other button
    # taken away.
    probe = copy.deepcopy(layout)
    for group in probe['Groups']:
        for button in buttons_of(group):
            button.pop('Default', None)
    given = {'Symbols.42': 'Symbols.42/varnothing', 'Typeface.2': 'Typeface.2/textsl', 'Customized.5': 'Customized.5/subparagraph'}
    for identifier, shape in given.items():
        button_of(probe, identifier)['Default'] = shape
    made = generator.make(probe)
    written = {b['ID']: b['Default'] for g in made['Groups'] for b in g['Buttons'] if 'Default' in b}
    check(written == given, 'only the buttons the layout file gives it to have it, as given: %s' % written)
    read, objc = defaults_read(made, catalog_source, button_source)
    failures += objc
    check(all(read.get(b, {}).get('Default') == s and read.get(b, {}).get('Implicit') == s for b, s in given.items())
          and read.get('Symbols.42', {}).get('First') == 'Symbols.42/emptyset' and read.get('Typeface.2', {}).get('First') == 'Typeface.2/textit' and read.get('Customized.5', {}).get('First') == 'Customized.5/paragraph',
          'the catalog reads Default and shows it, the order kept: %s' % {b: read.get(b) for b in given})
    check(all(v['Default'] is None and v['Implicit'] == v['First'] for b, v in read.items() if b not in given),
          'a button without Default shows its first shape')
    # Where the generator stops: a Default of another button, of no shape, of a shape that inserts nothing, not text;
    # a MeaningOrder that is not the order of Shapes. The same order is no stop.
    wrong = {
        'a shape of another button': lambda p: button_of(p, 'Symbols.42').__setitem__('Default', button_of(p, 'Symbols.41')['Shapes'][0]['ID']),
        'a shape that is not there': lambda p: button_of(p, 'Symbols.42').__setitem__('Default', 'Symbols.42/nothing'),
        'a shape that inserts nothing': lambda p: (button_of(p, 'Symbols.42').__setitem__('Default', 'Symbols.42/varnothing'),
                                                   button_of(p, 'Symbols.42')['Shapes'][1].__setitem__('Command', '')),
        'not text': lambda p: button_of(p, 'Symbols.42').__setitem__('Default', 1),
        'MeaningOrder in another order': lambda p: button_of(p, 'Symbols.42').__setitem__('MeaningOrder', ['Symbols.42/varnothing', 'Symbols.42/emptyset']),
    }
    for name, change in wrong.items():
        probe = copy.deepcopy(layout)
        change(probe)
        stopped = stops(probe)
        check(stopped is True, 'the generator stops at %s (%s)' % (name, stopped))
    probe = copy.deepcopy(layout)
    button_of(probe, 'Symbols.42')['MeaningOrder'] = ['Symbols.42/emptyset', 'Symbols.42/varnothing']
    check(stops(probe) is False, 'a MeaningOrder in the order of Shapes is no stop')
    # The layout file whose buttons all have Default: each copied, read, and shown; Typeface.10 in the order of meaning,
    # Huge first in the chevron and small inserted (the two told apart).
    if not default_layout_file.exists():
        failures.append('Default: no layout file with Default at %s: pass --default-layout' % default_layout_file)
        return failures
    full = json.loads(default_layout_file.read_text(encoding='utf-8'))
    made = generator.make(full)
    theirs = {b['ID']: b['Default'] for g in full['Groups'] for b in g['Buttons'] if b and 'Default' in b}
    written = {b['ID']: b.get('Default') for g in made['Groups'] for b in g['Buttons']}
    check(written == theirs, '%s: every Default copied (%d of %d)' % (full['Version'], sum(written[b] == s for b, s in theirs.items() if b in written), len(theirs)))
    read, objc = defaults_read(made, catalog_source, button_source)
    failures += objc
    check(len(read) == len(theirs) and all(read.get(b, {}).get('Default') == s and read.get(b, {}).get('Displayed') == s for b, s in theirs.items()),
          '%s: each button reads its Default and shows it' % full['Version'])
    typeface = read.get('Typeface.10', {})
    check(typeface.get('First') == 'Typeface.10/Huge' and typeface.get('Displayed') == 'Typeface.10/small',
          '%s: Typeface.10 has Huge first and shows small (%s)' % (full['Version'], typeface))
    return failures


def checks_of(catalog_path, catalog_source=None, button_source=None):
    """The failures of every check of a catalog, with the sources given."""
    failures = check_plist(plistlib.loads(Path(catalog_path).read_bytes()))
    result = run_objc(catalog_path, catalog_source, button_source)
    failures += [l for l in result.stderr.splitlines() if l.startswith('FAIL')]
    if result.returncode != 0 and not failures:
        failures.append('FAIL: LaTeXPanelCatalogChecks ended with %d' % result.returncode)
    return failures, result


INHOUSE_LAYOUT_NAME = 'LaTeXパネル社内版配置-字形一覧-第24版.json'
# The pages of pictures of that layout file: International was a page of titles then.
INHOUSE_PICTURE_PAGES = tuple(p for p in make_catalog.SYMBOL_PAGES if p != 'International')


def inhouse_layout():
    """The in-house layout file checked against (§0: the 24th, fixed): LATEX_PANEL_INHOUSE_LAYOUT, else the one beside
    the international layout file; None when there is none."""
    path = Path(os.environ.get('LATEX_PANEL_INHOUSE_LAYOUT', str(layout_file.parent / INHOUSE_LAYOUT_NAME)))
    return json.loads(path.read_text(encoding='utf-8')) if path.exists() else None


def rule_iii(command):
    """The name of what a command inserts (title rule iii), else None: as TSLaTeXPanelInsertedName, made here apart."""
    text = re.sub('#(?:SEL|INS|PASTE)#|\u2022\u2039[^\u203a]*\u203a|\u2022', '', command).strip()
    found = re.match(r'\\begin\s*\{([^{}]*)\}', text)
    if found:
        return found.group(1) if found.group(1) and '#' not in found.group(1) else '\\begin{…}'
    found = re.match(r'(\\[A-Za-z@]+\*?)(?![\w:@*])', text)
    return found.group(1) if found and (found.group(1) in ('\\verb', '\\verb*') or one_command(text[found.end():])) else None


def one_command(rest):
    """Whether what follows the command a text begins with is only its arguments (as TSIsOneCommand): no other command
    outside the groups in braces and an optional argument in brackets that a group in braces follows."""
    i, depth = 0, 0
    while i < len(rest):
        c = rest[i]
        if c == '\\':
            if depth == 0:
                return False
            i += 2
            continue
        if c == '{':
            depth += 1
        elif c == '}':
            depth = max(0, depth - 1)
        elif c == '[' and depth == 0:
            j, inner = i + 1, 0
            while j < len(rest):
                d = rest[j]
                if d == '\\':
                    j += 2
                    continue
                if d == '{':
                    inner += 1
                elif d == '}' and inner:
                    inner -= 1
                elif d == ']' and not inner:
                    break
                j += 1
            k = j + 1
            while k < len(rest) and rest[k] in ' \t':
                k += 1
            if j < len(rest) and k < len(rest) and rest[k] == '{':
                i = j + 1
                continue
        i += 1
    return True


def faces_expected(source, languages):
    """For every shape without a picture on the pages of pictures of a layout file: its cell (TitleBase, else rule iii;
    None for rule iv), its name in each language (Titles in it, else Base, else TitleBase, else rule iii; None for rule
    iv) and whether its
    button has the chevron (two shapes or more), from the layout file and §3.4 alone."""
    expected = []
    for group in source['Groups']:
        if group['Name'] not in INHOUSE_PICTURE_PAGES:
            continue
        for button in (b for b in group['Buttons'] if b):
            for shape in button['Shapes']:
                if make_catalog.picture_of(shape):
                    continue
                titles = shape.get('Titles') or {}
                cell = shape.get('TitleBase') or rule_iii(shape['Command'])
                names = {language: titles.get(language) or titles.get('Base') or shape.get('TitleBase') or rule_iii(shape['Command'])
                         for language in languages}
                expected.append({'ID': shape['ID'], 'Cell': cell, 'Names': names, 'Chevron': len(button['Shapes']) >= 2})
    return expected


def run_faces(catalog, expected, catalog_source=None, button_source=None):
    """LaTeXPanelCatalogChecks --faces on a catalog (a property list): its failures."""
    with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-faces-') as tmp:
        tmp = Path(tmp)
        path = tmp / 'DefaultButtons.plist'
        path.write_bytes(make_catalog.serialize(catalog))
        (tmp / 'expected.json').write_text(json.dumps(expected, ensure_ascii=False), encoding='utf-8')
        sources = []
        for name, text in (('TSLaTeXPanelCatalog.m', catalog_source), ('TSLaTeXPanelButton.m', button_source)):
            if text is None:
                sources.append(str(source_file(root, name)))
            else:
                (tmp / name).write_text(text, encoding='utf-8')
                sources.append(str(tmp / name))
        binary = tmp / 'LaTeXPanelCatalogChecks'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-framework', 'Cocoa', *include_args(root),
                        str(root / 'Tests/LaTeXPanelCatalogChecks.m'), *sources, '-o', str(binary)], check=True)
        home = tmp / 'home'; home.mkdir()
        private = tmp / 'tmp'; private.mkdir()
        env = dict(os.environ, CFFIXED_USER_HOME=str(home), HOME=str(home), TMPDIR=str(private) + '/')
        r = subprocess.run([str(binary), str(path), '--faces', str(tmp / 'expected.json')], capture_output=True, text=True, timeout=300, env=env)
        failures = [l for l in r.stderr.splitlines() if l.startswith('FAIL')]
        if r.returncode != 0 and not failures:
            failures.append('FAIL: faces: LaTeXPanelCatalogChecks ended with %d' % r.returncode)
        return failures


def check_editions(generator=make_catalog, catalog_source=None, button_source=None):
    """The two kinds of layout file (§0, §3.4, §4.1, §6): what the international one must have and the in-house one has
    not, the Kinds of Image, Titles of some languages, and the faces and names of the shapes without a picture (the
    in-house layout file checked against has 124 on the pages of pictures). A list of failures."""
    failures = []

    def check(ok, what):
        if not ok:
            failures.append('editions: ' + what)

    def stops(probe, edition='international'):
        try:
            generator.make(probe, edition)
        except generator.LayoutError:
            return True
        except Exception as error:
            return 'stopped otherwise: %r' % error
        return False

    def shape_of(probe, identifier):
        return next(s for g in probe['Groups'] for b in g['Buttons'] if b for s in b['Shapes'] if s['ID'] == identifier)

    # The international layout file: stopped without LegacyShapes, with a command of the twelve former custom buttons
    # not on the Document page, without the twelve pairs of the bundled completion.plist; not without the Legacy of an
    # ordinary shape.
    probe = copy.deepcopy(layout); probe.pop('LegacyShapes')
    check(stops(probe) is True, 'the international layout file without LegacyShapes stops the generator')
    probe = copy.deepcopy(layout)
    document = next(g for g in probe['Groups'] if g['Name'] == 'Customized')
    document['Buttons'] = [b for b in document['Buttons'] if b and b['ID'] != 'Customized.17']
    check(stops(probe) is True, 'a former custom button (\\maketitle) not on the Document page stops the generator')
    probe = copy.deepcopy(layout); shape_of(probe, 'Math.2/prime').pop('Legacy', None)
    check(stops(probe) is False, 'an ordinary shape without Legacy does not stop the generator')
    bundled = generator.BUNDLED
    with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-bundled-') as tmp:
        generator.BUNDLED = Path(tmp) / 'completion.plist'
        generator.BUNDLED.write_bytes(plistlib.dumps({'Customized': ['Section', '\\section{}']}))
        try:
            check(stops(copy.deepcopy(layout)) is True, 'a bundled completion.plist without the twelve pairs stops the generator')
        finally:
            generator.BUNDLED = bundled
    # The Kinds of Image on a page of pictures: none, and new without a Stem, have no picture; reuse takes its Stem, which
    # TeXShop must come with, light and dark. Titles of a few languages are taken as they are.
    probe = copy.deepcopy(layout)
    shape_of(probe, 'Math.3/frac')['Image'] = {'Kind': 'none'}
    shape_of(probe, 'Math.4/sqrt')['Image'] = {'Kind': 'new'}
    shape_of(probe, 'Math.2/prime')['Image'] = {'Kind': 'reuse', 'Stem': 'mn3'}
    shape_of(probe, 'Math.3/frac')['Titles'] = {'Base': 'Fraction', 'ja': '分数'}
    try:
        made = generator.make(probe)
    except Exception as error:
        made = None
        check(False, 'a picture page with Kind none, new without a Stem and reuse, and Titles of two languages, made (%r)' % error)
    if made is not None:
        shapes = {s['ID']: s for g in made['Groups'] for b in g['Buttons'] for s in b['Shapes']}
        check('Picture' not in shapes['Math.3/frac'] and 'Picture' not in shapes['Math.4/sqrt'] and shapes['Math.2/prime'].get('Picture') == 'mn3'
              and shapes['Math.3/frac'].get('Titles') == {'Base': 'Fraction', 'ja': '分数'},
              'none and new without a Stem have no picture, reuse its Stem, Titles as given')
    for name, image in (('reuse without a Stem', {'Kind': 'reuse'}), ('reuse of a picture TeXShop has not', {'Kind': 'reuse', 'Stem': 'no-such-picture'}),
                        ('none with a Stem', {'Kind': 'none', 'Stem': 'mn3'})):
        probe = copy.deepcopy(layout)
        shape_of(probe, 'Math.2/prime')['Image'] = image
        check(stops(probe) is True, 'the generator stops at %s' % name)
    # The in-house layout file checked against.
    inhouse = inhouse_layout()
    if inhouse is None:
        check(False, 'no in-house layout file %s: set LATEX_PANEL_INHOUSE_LAYOUT' % INHOUSE_LAYOUT_NAME)
        return failures
    check(stops(copy.deepcopy(inhouse)) is True, 'the in-house layout file as the international one stops the generator')
    try:
        made = generator.make(copy.deepcopy(inhouse), 'inhouse')
    except Exception as error:
        check(False, 'the in-house layout file made (%r)' % error)
        return failures
    groups = {g['Name']: g for g in made['Groups']}
    shapes = {s['ID']: s for g in made['Groups'] for b in g['Buttons'] for s in b['Shapes']}
    buttons = {b['ID']: b for g in made['Groups'] for b in g['Buttons']}
    check(not {'Legacy', 'LegacyCustom', 'LegacyShapes', 'FormerCustom'} & set(made) and 'LegacyKey' not in groups['Customized']
          and not any(k in b for b in buttons.values() for k in ('LegacyTitle', 'LegacyCommand'))
          and not any('Legacy' in s for s in shapes.values()), 'the in-house catalog has nothing of the former versions')
    for group in inhouse['Groups']:
        tags = {b['Tag'] for b in group['Buttons'] if b}
        expected = sorted(set(range(group['Columns'] * group['Rows'])) - tags)
        check(groups[group['Name']].get('EmptyTags') == expected, '%s: the empty places from the tags of its buttons' % group['Name'])
        for button in (b for b in group['Buttons'] if b):
            mine = buttons.get(button['ID'], {})
            check([s['ID'] for s in mine.get('Shapes', [])] == [s['ID'] for s in button['Shapes']] and mine.get('Default') == button.get('Default'),
                  '%s: the shapes in order and Default' % button['ID'])
    check(sum(len(b['Shapes']) == 1 for b in buttons.values()) == 362, 'the in-house catalog: 362 buttons of one shape')
    for language, titles in made['GroupTitles'].items():
        for name in ('Chemistry', 'Numbering'):
            theirs = next(g for g in inhouse['Groups'] if g['Name'] == name)['Titles']
            check(titles.get(name) == theirs.get(language, theirs['Base']), '%s: the title of %s in %s' % (name, name, language))
            check(made['CellSizes'][language][name] == made['CellSizes'][language]['Functions'], '%s: the cells of %s are those of Functions' % (language, name))
    pictureless = [s for g in made['Groups'] if g['Name'] in INHOUSE_PICTURE_PAGES for b in g['Buttons'] for s in b['Shapes'] if 'Picture' not in s]
    check(len(pictureless) == 124, 'the in-house catalog: 124 shapes without a picture on the pages of pictures, not %d' % len(pictureless))
    check(all(shapes[i].get('Picture') == p for i, p in (('Math.0/bun', 'mn3'), ('Math.10/Deg', 'mn29'), ('Math.23/bs', 'mn32'))),
          'reuse: Math.0/bun, Math.10/Deg and Math.23/bs show mn3, mn29 and mn32')
    languages = sorted(made['CellSizes'])
    expected = faces_expected(inhouse, languages)
    by_id = {e['ID']: e for e in expected}
    check(len(expected) == 124 and sum(not e['Chevron'] for e in expected) == 18, 'the faces expected: 124 shapes, 18 on buttons of one shape (%d, %d)'
          % (len(expected), sum(not e['Chevron'] for e in expected)))
    check(by_id.get('Symbols.0/bigggl', {}).get('Cell') == '(5' and by_id['Symbols.0/bigggl']['Names']['ja'] == '5 · 20.5pt · \\bigggl( \\bigggr)'
          and by_id.get('Math.0/slashbun', {}).get('Cell') == 'a/b' and by_id.get('Math.0/Bun', {}).get('Cell') == '\\Bun'
          and by_id.get('Math.9/conj', {}).get('Chevron') is False, 'the examples of §3.4 among the faces expected')
    failures += run_faces(made, expected, catalog_source, button_source)
    return failures


GENERATOR_MUTATIONS = {
    'empty places counted short': ("entry['EmptyTags'] = sorted(set(range(places)) - tags)", "entry['EmptyTags'] = sorted(set(range(places - columns)) - tags)"),
    'a page of the lower row above': ("'Tier': 'Lower' if name in lower else 'Upper'", "'Tier': 'Lower' if name in lower[1:] else 'Upper'"),
    'a moved shape written for a former number': ("                moved = value['Moved']\n", "                moved = value['Moved']\n                values[number] = moved['NewShape']\n"),
    'a shared picture named by its own shape': ("    return shape.get('Image', {}).get('Stem') or None",
                                                "    return (shape['ID'].split('/')[1] if shape.get('Image', {}).get('Kind') == 'shared' else shape.get('Image', {}).get('Stem')) or None"),
    'editions: a reuse of a picture TeXShop has not taken': ("                elif kind == 'reuse' and not has_picture(image['Stem']):", "                elif False:"),
    'editions: a page of pictures takes no shape without a picture': ("                elif kind == 'none' and image.get('Stem'):", "                elif kind == 'none' and name in SYMBOL_PAGES:"),
    'editions: the in-house layout file asked for LegacyShapes': ("    if edition == 'international' and 'LegacyShapes' not in layout:", "    if 'LegacyShapes' not in layout:"),
    'editions: the bundled pairs not asked for': ("    if not isinstance(pairs, list) or len(pairs) != 2 * LEGACY_CUSTOM_COUNT or not all(isinstance(p, str) for p in pairs):", "    if not isinstance(pairs, list):"),
    'editions: a former custom button not on the Document page taken': ("        if name(command) not in document:", "        if False:"),
    'the Document page without empty places': ("entry['EmptyTags'] = sorted(set(range(places)) - tags)", "entry['EmptyTags'] = sorted(set(range(places)) - tags) if name != 'Customized' else []"),
    'editions: Titles in every language asked for': ("    for key in ('TitleBase', 'Titles', 'Usage', 'Aliases'):\n        if key in shape:",
                                                     "    assert 'Titles' not in shape or len(shape['Titles']) == 12, shape['ID']\n    for key in ('TitleBase', 'Titles', 'Usage', 'Aliases'):\n        if key in shape:"),
    "editions: a group's title in Base in every language": ("                compiled = titles.get(language) or titles.get('Base')", "                compiled = titles.get('Base')"),
    'Default: not written': ("                entry['Default'] = default\n", "                pass\n"),
    'Default: a shape of another button taken': ("    if not isinstance(default, str) or default not in own:", "    if not isinstance(default, str):"),
    'Default: a shape that inserts nothing taken': ("    if not own[default]['Command']:\n        raise", "    if False:\n        raise"),
    'Default: MeaningOrder not checked': ("    if 'MeaningOrder' in button and button['MeaningOrder'] != order:", "    if False:"),
}
GENERATOR_MUTATIONS['translations: not taken into the catalog'] = (
    "        entry['Usage'] = translated(shape['Usage'], translations['Usage'].get(shape['ID']))", "        pass")


def _retranslated(t):
    t['Usage']['Environments.12/cases']['Base'] = 'Each row has two columns.'


def _token(t):
    t['Usage']['Math.3/cfrac']['de'] += ' #INS#'


def _command(t):
    t['Usage']['Math.3/cfrac']['fr'] += ' \\cfrac'


def _full_stop(t):
    t['Usage']['Math.3/cfrac']['de'] += '.'


# Faults in the translations, each made in a copy of the file read (check_translations).
TRANSLATION_MUTATIONS = {'translations: the Base translated from is not the present one': _retranslated,
                         'translations: a token in a translation': _token,
                         'translations: a command not in its Base': _command,
                         'translations: a full stop after a short name': _full_stop}


def _usage(catalog, identifier):
    return next(s for g in catalog['Groups'] for b in g['Buttons'] for s in b['Shapes'] if s['ID'] == identifier)['Usage']


def _shape(catalog, identifier):
    return next(s for g in catalog['Groups'] for b in g['Buttons'] if b for s in b['Shapes'] if s['ID'] == identifier)


# Descriptions written as notes instead of short names, each made in a copy of the catalog (check_brevity).
BREVITY_MUTATIONS = {
    'descriptions: a Japanese sentence': lambda c: _usage(c, 'Environments.26/hspace').__setitem__('ja', '水平の空き。'),
    'descriptions: a long Japanese description': lambda c: _usage(c, 'Environments.26/hspace').__setitem__('ja', '水平の空き（行頭でも残し、伸び縮みしない長さ）'),
    'descriptions: where the selection goes (ja)': lambda c: _usage(c, 'Environments.26/hspace').__setitem__('ja', '選択は長さ'),
    'descriptions: a package named (ja)': lambda c: _usage(c, 'Symbols.24/coloneqq').__setitem__('ja', '定義（mathtools パッケージ）'),
    'descriptions: a Base sentence': lambda c: _usage(c, 'Environments.26/hspace').__setitem__('Base', 'Horizontal space.'),
    'descriptions: a long Base description': lambda c: _usage(c, 'Environments.8/flalign').__setitem__('Base', 'Numbered, with the columns spread over the full line'),
    'descriptions: a package named (Base)': lambda c: _usage(c, 'Symbols.24/coloneqq').__setitem__('Base', 'Defined as (needs Package mathtools)'),
    'descriptions: the cursor named (Base)': lambda c: _usage(c, 'Math.3/cfrac').__setitem__('Base', 'Cursor in the denominator'),
    'descriptions: two sentences in French': lambda c: _usage(c, 'Math.3/cfrac').__setitem__('fr', 'Fraction continue. Placez le suivant'),
}
# Descriptions taken away, each in a copy of the catalog (check_described).
DESCRIBED_MUTATIONS = {
    'descriptions: a pair of commands without one': lambda c: _shape(c, 'Symbols.0/bigl').pop('Usage'),
    'descriptions: one shape of a button without one': lambda c: _shape(c, 'Typeface.1/textbf').pop('Usage'),
}
# The generator mutations of Default, checked by what Default needs (check_defaults); the others by the catalog made.
DEFAULT_GENERATOR_MUTATIONS = {name for name in GENERATOR_MUTATIONS if name.startswith('Default:')}
EDITION_GENERATOR_MUTATIONS = {name for name in GENERATOR_MUTATIONS if name.startswith('editions:')}
CATALOG_MUTATIONS = {
    'a sentence joined to the description': ('	return [usage length] ? usage : nil;', '	return [usage length] ? [usage stringByAppendingString:@" Use inside math."] : nil;'),
    'the description in Base whatever the language': ('	NSString *usage = [self usageOfShapeIdentifier:shape.identifier language:language];',
                                                      '	NSString *usage = [self usageOfShapeIdentifier:shape.identifier language:nil];'),
    'the translated title on the main button of Typeface': ('	if ([group isEqualToString:TSLaTeXPanelGroupInternational])\n		title = [self titleOfShapeIdentifier:shape.identifier language:language];',
                                                            '	if ([group isEqualToString:TSLaTeXPanelGroupInternational] || [group isEqualToString:TSLaTeXPanelGroupTypeface])\n		title = [self titleOfShapeIdentifier:shape.identifier language:language];'),
    # A shape whose command changed keeps the titles it came with (defaultTitleOfShape:, rule ii, not by the command).
    'a changed shape loses its catalog titles': ('	if (shape.defaultCommand == nil || self.shapeEntries[shape.identifier] == nil)\n		return nil;\n	NSString *title = nil;',
                                                 '	if (shape.defaultCommand == nil || self.shapeEntries[shape.identifier] == nil || ![shape.command isEqualToString:shape.defaultCommand])\n		return nil;\n	NSString *title = nil;'),
    'Default: not read': ('shapes:shapeModels chosenShapeIdentifier:nil defaultShapeIdentifier:defaultShape];', 'shapes:shapeModels chosenShapeIdentifier:nil defaultShapeIdentifier:nil];'),
    'Default: a shape of another button read': ('					own = own || ([shape.identifier isEqualToString:defaultShape ?: @""] && [shape isUsable]);',
                                                '					own = own || defaultShape != nil;'),
    'editions: a shape without a picture titled by what it inserts': ('	else if (![group isEqualToString:TSLaTeXPanelGroupCustomized])\n		title = [self titleBaseOfShapeIdentifier:shape.identifier];',
        '	else if ([@[TSLaTeXPanelGroupFunctions, TSLaTeXPanelGroupEnvironments, TSLaTeXPanelGroupTypeface] containsObject:group])\n		title = [self titleBaseOfShapeIdentifier:shape.identifier];'),
    'former custom buttons: one left out': ('		[legacyTitles addObject:title];', '		if ([legacyTitles count] == 6) { [legacyCommands addObject:command]; continue; }\n		[legacyTitles addObject:title];'),
    'former custom buttons: titles for commands': ('		[legacyCommands addObject:command];', '		[legacyCommands addObject:title];'),
    'Default: a button of drafts only titled by its first shape': ('		TSLaTeXPanelShape *first = original.defaultShape ?: [original.shapes firstObject];',
                                                                    '		TSLaTeXPanelShape *first = [original.shapes firstObject];'),
}
BUTTON_MUTATIONS = {
    'a text of more commands than one named by its first': ('![name isEqualToString:@"\\\\verb*"] && !TSIsOneCommand(', '![name isEqualToString:@"\\\\verb*"] && NO && !TSIsOneCommand('),
    'the note of a mark left in the title': ('#(?:SEL|INS|PASTE)#|\\\\x{2022}\\\\x{2039}[^\\\\x{203A}]*\\\\x{203A}|\\\\x{2022}', '#(?:SEL|INS|PASTE)#|\\\\x{2022}'),
    'the name taken with its marks': ('	NSString *text = [TSLaTeXPanelCommandWithoutMarks(command) stringByTrimmingCharactersInSet:',
                                      '	NSString *text = [command stringByTrimmingCharactersInSet:'),
    'Default: the implicit shape is the first usable one': ('	TSLaTeXPanelShape *preferred = [self defaultShape];\n	if ([preferred isUsable])',
                                                             '	TSLaTeXPanelShape *preferred = [self defaultShape];\n	if (NO && [preferred isUsable])'),
}


if __name__ == '__main__':
    catalog_path = root / 'Resources/LaTeXPanel/DefaultButtons.plist'
    if plistlib.loads(catalog_path.read_bytes())['Source']['Layout'] == layout['Version']:
        # The layout file shipped: the catalog of the source tree is what it makes.
        made = subprocess.run([sys.executable, str(generator), '--check', '--layout', str(layout_file)], capture_output=True, text=True)
    else:
        # Another one (the layout file checked against, §0): its catalog made in a temporary folder and checked there.
        import atexit, shutil
        folder = tempfile.mkdtemp(prefix='texshop-latexpanel-reference-')
        atexit.register(shutil.rmtree, folder, True)
        catalog_path = Path(folder) / 'DefaultButtons.plist'
        made = subprocess.run([sys.executable, str(generator), '--layout', str(layout_file), '--output', str(catalog_path)], capture_output=True, text=True)
    print(made.stdout, end=''); print(made.stderr, end='', file=sys.stderr)
    assert made.returncode == 0, 'the catalog is not what make-latexpanel-catalog.py makes'
    failures, result = checks_of(catalog_path)
    print(result.stdout, end='')
    for failure in failures:
        print(failure if failure.startswith('FAIL') else 'FAIL: ' + failure, file=sys.stderr)
    assert not failures, 'the catalog checks failed'
    print('PASS: the catalog has what the layout file (%s) has: 9 groups in 2 rows, %d buttons, %d shapes, the empty places, '
          'NeedsSelection, %d former keys, and %d marks in %d shapes after the first #INS#, none in the argument of #SEL#'
          % (layout['Version'], EXPECT['Buttons'], EXPECT['Shapes'], EXPECT['LegacyKeys'], EXPECT['Marks'], EXPECT['MarkedShapes']))
    failures = check_defaults()
    for failure in failures:
        print(failure if failure.startswith('FAIL') else 'FAIL: ' + failure, file=sys.stderr)
    assert not failures, 'the checks of Default failed'
    print('PASS: Default copied only where the layout file gives it, the generator stopping at 5 wrong layout files, '
          'and every Default of %s read and shown by the catalog, Typeface.10 with Huge first and small shown' % default_layout_file.name)
    failures = check_editions()
    for failure in failures:
        print(failure if failure.startswith('FAIL') else 'FAIL: ' + failure, file=sys.stderr)
    assert not failures, 'the checks of the two kinds of layout file failed'
    print('PASS: the international layout file stops without what migration needs and not without the Legacy of an ordinary '
          'shape; Kinds none, new without a Stem and reuse on the pages of pictures; the in-house layout file (%s) made '
          'without the former versions, its empty places, its pages and their cells, and the cells, names and chevrons of '
          'its 124 shapes without a picture in every language' % INHOUSE_LAYOUT_NAME)
    translations = json.loads(TRANSLATIONS.read_text(encoding='utf-8'))
    catalog = plistlib.loads(catalog_path.read_bytes())
    if SHIPPED:
        failures = check_languages(catalog) + check_translations(translations, set(catalog['GroupTitles']))
        for failure in failures:
            print('FAIL: ' + failure, file=sys.stderr)
        assert not failures, 'the checks of the translations failed'
        print('PASS: the descriptions in all %d languages (Usage of %d shapes; no ModeUsage or MarkUsage), the translations '
              'made from the present Base texts, without tokens or marks, with the commands of their Base; every Usage a short name without a full stop, Japanese within %d characters and Base within %d, '
              'without the words of notes' % (len(catalog['GroupTitles']), sum('Usage' in s for g in catalog['Groups'] for b in g['Buttons'] for s in b['Shapes']),
                                              USAGE_MAX['ja'], USAGE_MAX['Base']))
    else:
        print('SKIP: the translations of the descriptions are checked with the layout file shipped, not %s' % layout['Version'])
    if '--mutations' in sys.argv:
        only = [o for a in sys.argv if a.startswith('--only=') for o in a[len('--only='):].split(',')]
        wanted = lambda name: not only or any(o in name for o in only)
        detected = 0
        if SHIPPED:
            for name, mutate in TRANSLATION_MUTATIONS.items():
                if not wanted(name):
                    continue
                probe = copy.deepcopy(translations)
                mutate(probe)
                assert probe != translations, name
                found = check_translations(probe, set(catalog['GroupTitles']))
                assert found, 'mutation went unnoticed: ' + name
                detected += 1
                print('DETECTED %s: %s' % (name, found[0]))
            if wanted('translations: a language missing'):
                probe = copy.deepcopy(catalog)
                next(s for g in probe['Groups'] for b in g['Buttons'] for s in b['Shapes'] if s['ID'] == 'Environments.12/cases')['Usage'].pop('ko')
                found = check_plist(probe)
                assert found, 'mutation went unnoticed: translations: a language missing'
                detected += 1
                print('DETECTED translations: a language missing: %s' % found[0])
            for name, mutate in BREVITY_MUTATIONS.items():
                if not wanted(name):
                    continue
                probe = copy.deepcopy(catalog)
                mutate(probe)
                assert probe != catalog, name
                found = check_brevity(probe)
                assert found, 'mutation went unnoticed: ' + name
                detected += 1
                print('DETECTED %s: %s' % (name, found[0]))
            for name, mutate in DESCRIBED_MUTATIONS.items():
                if not wanted(name):
                    continue
                probe = copy.deepcopy(catalog)
                mutate(probe)
                found = check_described(probe)
                assert found, 'mutation went unnoticed: ' + name
                detected += 1
                print('DETECTED %s: %s' % (name, found[0]))
        source = generator.read_text(encoding='utf-8')
        for name, (before, after) in GENERATOR_MUTATIONS.items():
            if not wanted(name):
                continue
            assert source.count(before) == 1, name
            with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-catalog-mutant-') as tmp:
                mutant = Path(tmp) / 'make-latexpanel-catalog.py'
                mutant.write_text(source.replace(before, after).replace("root = Path(__file__).resolve().parents[1]", "root = Path(%r)" % str(root)), encoding='utf-8')
                if name in DEFAULT_GENERATOR_MUTATIONS or name in EDITION_GENERATOR_MUTATIONS:
                    mutant_spec = importlib.util.spec_from_file_location('mutant_generator', mutant)
                    module = importlib.util.module_from_spec(mutant_spec)
                    mutant_spec.loader.exec_module(module)
                    module.nib_facts = make_catalog.nib_facts
                    try:
                        found = (check_defaults if name in DEFAULT_GENERATOR_MUTATIONS else check_editions)(module)
                    except Exception as error:
                        found = ['the mutated generator stops: %r' % error]
                else:
                    output = Path(tmp) / 'DefaultButtons.plist'
                    r = subprocess.run([sys.executable, str(mutant), '--layout', str(layout_file), '--output', str(output)], capture_output=True, text=True)
                    found = ['FAIL: the mutated generator stops: ' + (r.stderr.strip().splitlines() or ['?'])[-1]] if r.returncode != 0 else checks_of(output)[0]
            assert found, 'mutation went unnoticed: ' + name
            detected += 1
            print('DETECTED %s: %s' % (name, found[0]))
        for sources, kind in ((CATALOG_MUTATIONS, 'TSLaTeXPanelCatalog.m'), (BUTTON_MUTATIONS, 'TSLaTeXPanelButton.m')):
            original = source_file(root, kind).read_text(encoding='utf-8')
            for name, (before, after) in sources.items():
                if not wanted(name):
                    continue
                assert original.count(before) == 1, name
                text = original.replace(before, after)
                sources_given = dict(catalog_source=text if kind.startswith('TSLaTeXPanelCatalog') else None,
                                     button_source=text if kind.startswith('TSLaTeXPanelButton') else None)
                found = checks_of(catalog_path, **sources_given)[0]
                if name.startswith('Default:'):
                    found = found + check_defaults(**sources_given)
                if name.startswith('editions:'):
                    found = found + check_editions(**sources_given)
                assert found, 'mutation went unnoticed: ' + name
                detected += 1
                print('DETECTED %s: %s' % (name, found[0]))
        print('PASS: %d mutations detected' % detected)
