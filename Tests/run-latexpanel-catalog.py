#!/usr/bin/env python3
"""The catalog of the LaTeX Panel's buttons (Resources/LaTeXPanel/DefaultButtons.plist): that it is what
make-latexpanel-catalog.py makes from the layout file, that it has what the layout file has (groups, rows of the panel,
matrices, buttons, shapes, commands, pictures, Mode, titles, descriptions, NeedsSelection, aliases, the former keys),
the empty places of its pages, the marks of its commands (after the first #INS#, never in the argument of #SEL#, the same
number and places in the shapes of a button; the numbers each version of the layout file has are in EXPECTED), and, with TSLaTeXPanelCatalog
(LaTeXPanelCatalogChecks.m), the titles of the buttons and the names and descriptions of their shapes.

The layout file is the one --layout names, else LATEX_PANEL_LAYOUT, else the one in the TeXShop-audit folder next to the
repository (make-latexpanel-catalog.py).

The default shapes (Default, §2.2 of the specification) are checked with layout files made from that one (the Default of
every button taken away but those of a few) and with a layout file whose buttons all have one (--default-layout, else the
layout file itself), made into catalogs in a temporary folder only (the catalog of the source tree stays as it is): Default copied only where the
layout file has it, the generator stopping at a Default that is not one of the button's own shapes with a command and
at a MeaningOrder that is not the order of Shapes, the first shape of Typeface.20 Huge and its implicit one small, and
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
                         'Typeface': [], 'Customized': []}},
    '第22版': {'Buttons': 358, 'Shapes': 713, 'LegacyKeys': 23, 'MarkedShapes': 23, 'Marks': 35, 'Aliased': 33,
               'NeedsSelection': ['Environments.25/begin', 'Environments.26/hspace', 'Environments.26/hspace*'],
               'Matrices': dict(MATRICES, Typeface=[4, 6]),
               'Empty': {'Math': [], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': [39, 40, 41], 'Functions': [34, 35], 'Environments': [27],
                         'Typeface': [21, 22, 23], 'Customized': []}},
}
if layout.get('Version') not in EXPECTED:
    sys.exit('FAIL: the layout file is %s: add what it has to EXPECTED in %s' % (layout.get('Version'), Path(__file__).name))
EXPECT = EXPECTED[layout['Version']]
EMPTY = {group: tags for group, tags in EXPECT['Empty'].items() if group != 'Customized'}
UPPER = ['Math', 'Greek', 'Symbols', 'ArrowsLogic', 'International']
LOWER = ['Functions', 'Environments', 'Typeface', 'Customized']
TOKEN = re.compile(r'#(?:SEL|INS|PASTE)#|•')
MARK = '•'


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


def check_plist(catalog):
    """The catalog against the layout file. A list of failures."""
    failures = []

    def check(ok, what):
        if not ok:
            failures.append(what)

    groups = catalog['Groups']
    check([g['Name'] for g in groups] == UPPER + LOWER, 'groups: in the order of the pages')
    check([g['Name'] for g in groups if g['Tier'] == 'Upper'] == UPPER and [g['Name'] for g in groups if g['Tier'] == 'Lower'] == LOWER,
          'groups: the rows of the panel')
    by_name = {g['Name']: g for g in groups}
    buttons = shapes = 0
    for group in layout['Groups']:
        mine = by_name.get(group['Name'], {})
        check((mine.get('Columns'), mine.get('Rows')) == (group['Columns'], group['Rows']), '%s: columns and rows' % group['Name'])
        check([group['Columns'], group['Rows']] == EXPECT['Matrices'][group['Name']], '%s: %s columns and rows in the layout file' % (group['Name'], EXPECT['Matrices'][group['Name']]))
        if group['Name'] != 'Customized':
            check(mine.get('EmptyTags') == EMPTY[group['Name']], '%s: the empty places are %s, not %s' % (group['Name'], EMPTY[group['Name']], mine.get('EmptyTags')))
            check(sorted(set(range(group['Columns'] * group['Rows'])) - {b['Tag'] for b in group['Buttons']}) == EMPTY[group['Name']],
                  '%s: the layout file has the empty places expected' % group['Name'])
        else:
            check('EmptyTags' not in mine, 'Customized: no empty places')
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
                check(s.get('Picture') == (image.get('Stem') if image['Kind'] != 'none' else None), '%s: picture' % s['ID'])
                for key in ('TitleBase', 'Titles', 'Usage', 'Aliases'):
                    check(s.get(key) == theirs.get(key), '%s: %s' % (s['ID'], key))
                check(bool(s.get('NeedsSelection')) == bool(theirs.get('NeedsSelection')), '%s: NeedsSelection' % s['ID'])
                check(s.get('Legacy') == theirs.get('Legacy'), '%s: Legacy' % s['ID'])
            check(b.get('Default') == button.get('Default'), '%s: Default' % button['ID'])
    check(buttons == EXPECT['Buttons'] and shapes == EXPECT['Shapes'], 'catalog: %d buttons and %d shapes, not %d and %d' % (EXPECT['Buttons'], EXPECT['Shapes'], buttons, shapes))
    check(catalog.get('ModeUsage') == layout['ModeUsage'] and catalog.get('MarkUsage') == layout['MarkUsage'], 'catalog: ModeUsage and MarkUsage')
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
                   TS_LATEXPANEL_EXPECTED=json.dumps(EXPECT))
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
    given = {'Symbols.52': 'Symbols.52/varnothing', 'Typeface.2': 'Typeface.2/textsl', 'Customized.0': 'Customized.0/section'}
    for identifier, shape in given.items():
        button_of(probe, identifier)['Default'] = shape
    made = generator.make(probe)
    written = {b['ID']: b['Default'] for g in made['Groups'] for b in g['Buttons'] if 'Default' in b}
    check(written == given, 'only the buttons the layout file gives it to have it, as given: %s' % written)
    read, objc = defaults_read(made, catalog_source, button_source)
    failures += objc
    check(all(read.get(b, {}).get('Default') == s and read.get(b, {}).get('Implicit') == s for b, s in given.items())
          and read.get('Symbols.52', {}).get('First') == 'Symbols.52/emptyset' and read.get('Typeface.2', {}).get('First') == 'Typeface.2/textit',
          'the catalog reads Default and shows it, the order kept: %s' % {b: read.get(b) for b in given})
    check(all(v['Default'] is None and v['Implicit'] == v['First'] for b, v in read.items() if b not in given),
          'a button without Default shows its first shape')
    # Where the generator stops: a Default of another button, of no shape, of a shape that inserts nothing, not text;
    # a MeaningOrder that is not the order of Shapes. The same order is no stop.
    wrong = {
        'a shape of another button': lambda p: button_of(p, 'Symbols.52').__setitem__('Default', button_of(p, 'Symbols.51')['Shapes'][0]['ID']),
        'a shape that is not there': lambda p: button_of(p, 'Symbols.52').__setitem__('Default', 'Symbols.52/nothing'),
        'a shape that inserts nothing': lambda p: (button_of(p, 'Symbols.52').__setitem__('Default', 'Symbols.52/varnothing'),
                                                   button_of(p, 'Symbols.52')['Shapes'][1].__setitem__('Command', '')),
        'not text': lambda p: button_of(p, 'Symbols.52').__setitem__('Default', 1),
        'MeaningOrder in another order': lambda p: button_of(p, 'Symbols.52').__setitem__('MeaningOrder', ['Symbols.52/varnothing', 'Symbols.52/emptyset']),
    }
    for name, change in wrong.items():
        probe = copy.deepcopy(layout)
        change(probe)
        stopped = stops(probe)
        check(stopped is True, 'the generator stops at %s (%s)' % (name, stopped))
    probe = copy.deepcopy(layout)
    button_of(probe, 'Symbols.52')['MeaningOrder'] = ['Symbols.52/emptyset', 'Symbols.52/varnothing']
    check(stops(probe) is False, 'a MeaningOrder in the order of Shapes is no stop')
    # The layout file whose buttons all have Default: each copied, read, and shown; Typeface.20 in the order of meaning,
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
    typeface = read.get('Typeface.20', {})
    check(typeface.get('First') == 'Typeface.20/Huge' and typeface.get('Displayed') == 'Typeface.20/small',
          '%s: Typeface.20 has Huge first and shows small (%s)' % (full['Version'], typeface))
    return failures


def checks_of(catalog_path, catalog_source=None, button_source=None):
    """The failures of every check of a catalog, with the sources given."""
    failures = check_plist(plistlib.loads(Path(catalog_path).read_bytes()))
    result = run_objc(catalog_path, catalog_source, button_source)
    failures += [l for l in result.stderr.splitlines() if l.startswith('FAIL')]
    if result.returncode != 0 and not failures:
        failures.append('FAIL: LaTeXPanelCatalogChecks ended with %d' % result.returncode)
    return failures, result


GENERATOR_MUTATIONS = {
    'empty places counted short': ("entry['EmptyTags'] = sorted(set(range(places)) - tags)", "entry['EmptyTags'] = sorted(set(range(places - columns)) - tags)"),
    'a page of the lower row above': ("'Tier': 'Lower' if name in lower else 'Upper'", "'Tier': 'Lower' if name in lower[1:] else 'Upper'"),
    'a moved shape written for a former number': ("                moved = value['Moved']\n", "                moved = value['Moved']\n                values[number] = moved['NewShape']\n"),
    'a shared picture named by its own shape': ("        entry['Picture'] = image['Stem']\n", "        entry['Picture'] = image['Stem'] if kind != 'shared' else shape['ID'].split('/')[1]\n"),
    'Default: not written': ("                entry['Default'] = default\n", "                pass\n"),
    'Default: a shape of another button taken': ("    if not isinstance(default, str) or default not in own:", "    if not isinstance(default, str):"),
    'Default: a shape that inserts nothing taken': ("    if not own[default]['Command']:\n        raise", "    if False:\n        raise"),
    'Default: MeaningOrder not checked': ("    if 'MeaningOrder' in button and button['MeaningOrder'] != order:", "    if False:"),
}
# The generator mutations of Default, checked by what Default needs (check_defaults); the others by the catalog made.
DEFAULT_GENERATOR_MUTATIONS = {name for name in GENERATOR_MUTATIONS if name.startswith('Default:')}
CATALOG_MUTATIONS = {
    'the description of the marks first': ('	NSMutableArray<NSString *> *parts = [NSMutableArray array];\n	NSString *mode',
                                           '	NSMutableArray<NSString *> *parts = [NSMutableArray array];\n	if ([shape.command containsString:@"\\u2022"]) [parts addObject:[self markUsageInLanguage:language]];\n	NSString *mode'),
    'the marks told of for every shape': ('	if ([shape.command containsString:@"\u2022"]) {\n		NSString *marks', '	if (YES) {\n		NSString *marks'),
    'the translated title on the main button of Typeface': ('	if ([group isEqualToString:TSLaTeXPanelGroupInternational])\n		title = [self titleOfShapeIdentifier:shape.identifier language:language];',
                                                            '	if ([group isEqualToString:TSLaTeXPanelGroupInternational] || [group isEqualToString:TSLaTeXPanelGroupTypeface])\n		title = [self titleOfShapeIdentifier:shape.identifier language:language];'),
    'a changed shape keeps its catalog titles': ('	return defaultCommand != nil && [shape.command isEqualToString:defaultCommand] && self.shapeEntries[shape.identifier] != nil;',
                                                 '	return defaultCommand != nil && self.shapeEntries[shape.identifier] != nil;'),
    'the descriptions of a mode for every mode': ('	NSString *modeUsage = mode != nil ? [self usageOfMode:mode language:language] : nil;',
                                                  '	NSString *modeUsage = mode != nil ? [self usageOfMode:@"md" language:language] : nil;'),
    'Default: not read': ('shapes:shapeModels chosenShapeIdentifier:nil defaultShapeIdentifier:defaultShape];', 'shapes:shapeModels chosenShapeIdentifier:nil defaultShapeIdentifier:nil];'),
    'Default: a shape of another button read': ('					own = own || ([shape.identifier isEqualToString:defaultShape ?: @""] && [shape isUsable]);',
                                                '					own = own || defaultShape != nil;'),
    'Default: a button of drafts only titled by its first shape': ('		TSLaTeXPanelShape *first = original.defaultShape ?: [original.shapes firstObject];',
                                                                    '		TSLaTeXPanelShape *first = [original.shapes firstObject];'),
}
BUTTON_MUTATIONS = {
    'the note of a mark left in the title': ('#(?:SEL|INS|PASTE)#|\\\\x{2022}\\\\x{2039}[^\\\\x{203A}]*\\\\x{203A}|\\\\x{2022}', '#(?:SEL|INS|PASTE)#|\\\\x{2022}'),
    'the name taken with its marks': ('	NSString *text = [TSLaTeXPanelCommandWithoutMarks(command) stringByTrimmingCharactersInSet:',
                                      '	NSString *text = [command stringByTrimmingCharactersInSet:'),
    'Default: the implicit shape is the first usable one': ('	TSLaTeXPanelShape *preferred = [self defaultShape];\n	if ([preferred isUsable])',
                                                             '	TSLaTeXPanelShape *preferred = [self defaultShape];\n	if (NO && [preferred isUsable])'),
}


if __name__ == '__main__':
    made = subprocess.run([sys.executable, str(generator), '--check', '--layout', str(layout_file)], capture_output=True, text=True)
    print(made.stdout, end=''); print(made.stderr, end='', file=sys.stderr)
    assert made.returncode == 0, 'the catalog is not what make-latexpanel-catalog.py makes'
    catalog_path = root / 'Resources/LaTeXPanel/DefaultButtons.plist'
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
          'and every Default of %s read and shown by the catalog, Typeface.20 with Huge first and small shown' % default_layout_file.name)
    if '--mutations' in sys.argv:
        only = [o for a in sys.argv if a.startswith('--only=') for o in a[len('--only='):].split(',')]
        wanted = lambda name: not only or any(o in name for o in only)
        detected = 0
        source = generator.read_text(encoding='utf-8')
        for name, (before, after) in GENERATOR_MUTATIONS.items():
            if not wanted(name):
                continue
            assert source.count(before) == 1, name
            with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-catalog-mutant-') as tmp:
                mutant = Path(tmp) / 'make-latexpanel-catalog.py'
                mutant.write_text(source.replace(before, after).replace("root = Path(__file__).resolve().parents[1]", "root = Path(%r)" % str(root)), encoding='utf-8')
                if name in DEFAULT_GENERATOR_MUTATIONS:
                    mutant_spec = importlib.util.spec_from_file_location('mutant_generator', mutant)
                    module = importlib.util.module_from_spec(mutant_spec)
                    mutant_spec.loader.exec_module(module)
                    module.nib_facts = make_catalog.nib_facts
                    try:
                        found = check_defaults(module)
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
                assert found, 'mutation went unnoticed: ' + name
                detected += 1
                print('DETECTED %s: %s' % (name, found[0]))
        print('PASS: %d mutations detected' % detected)
