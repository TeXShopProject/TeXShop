#!/usr/bin/env python3
"""The catalog of the LaTeX Panel's buttons (Resources/LaTeXPanel/DefaultButtons.plist): that it is what
make-latexpanel-catalog.py makes from the layout file, that it has what the layout file has (groups, rows of the panel,
matrices, buttons, shapes, commands, pictures, Mode, titles, descriptions, NeedsSelection, aliases, the former keys),
the empty places of its pages, the marks of its commands (after the first #INS#, never in the argument of #SEL#, the same
number and places in the shapes of a button; the numbers each version of the layout file has are in EXPECTED), and, with TSLaTeXPanelCatalog
(LaTeXPanelCatalogChecks.m), the titles of the buttons and the names and descriptions of their shapes.

The layout file is the one --layout names, else LATEX_PANEL_LAYOUT, else the one in the TeXShop-audit folder next to the
repository (make-latexpanel-catalog.py).

  --mutations   also check that the checks find deliberate faults in make-latexpanel-catalog.py, TSLaTeXPanelCatalog.m
                and TSLaTeXPanelButton.m
  --only=A,B    with --mutations, only those whose names contain A or B"""
from pathlib import Path
import importlib.util, json, os, plistlib, re, subprocess, sys, tempfile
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

# What each version of the layout file has, stated here once (the checks below and LaTeXPanelCatalogChecks.m compare the
# catalog with it). A new version of the layout file is taken in by adding its row: the version is the file's Version.
EXPECTED = {
    '第10版': {'Buttons': 350, 'Shapes': 440, 'LegacyKeys': 23, 'MarkedShapes': 15, 'Marks': 27,
               'NeedsSelection': ['Environments.25/begin'],
               'Empty': {'Math': [], 'Greek': [30, 31, 32, 52, 53, 54], 'Symbols': [], 'ArrowsLogic': [53, 54],
                         'International': list(range(35, 44)), 'Functions': [34, 35], 'Environments': [26, 27],
                         'Typeface': [], 'Customized': []}},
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
    of a table, the part of a pair of delimiters or the line around it (between &, \\\\, \\middle and line ends)."""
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
    separators = ('&', '\\\\', '\n', '\\middle')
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
}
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
}
BUTTON_MUTATIONS = {
    'the note of a mark left in the title': ('#(?:SEL|INS|PASTE)#|\\\\x{2022}\\\\x{2039}[^\\\\x{203A}]*\\\\x{203A}|\\\\x{2022}', '#(?:SEL|INS|PASTE)#|\\\\x{2022}'),
    'the name taken with its marks': ('	NSString *text = [TSLaTeXPanelCommandWithoutMarks(command) stringByTrimmingCharactersInSet:',
                                      '	NSString *text = [command stringByTrimmingCharactersInSet:'),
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
                found = checks_of(catalog_path, catalog_source=text if kind.startswith('TSLaTeXPanelCatalog') else None,
                                  button_source=text if kind.startswith('TSLaTeXPanelButton') else None)[0]
                assert found, 'mutation went unnoticed: ' + name
                detected += 1
                print('DETECTED %s: %s' % (name, found[0]))
        print('PASS: %d mutations detected' % detected)
