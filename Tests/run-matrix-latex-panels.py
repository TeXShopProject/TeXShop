#!/usr/bin/env python3
"""The Matrix and LaTeX panels in every language, loaded offscreen with their own controllers and the
application's factory defaults (MatrixLaTeXPanels.m): what their buttons insert is unchanged, the Matrix
panel numbers its rows without a ruler, starts them below the header and makes Insert the default button,
and the LaTeX panel shows its groups with segmented controls, draws its buttons from LaTeXPanelButtons
and draws its symbols in the color of text.
The pages are checked as the catalog has them: the segments of the two rows, the cells and the buttons of their
places, the sizes of the cells and pages and the widths of the rows and of the panel (printed as WIDTHS lines).
Their layout in every language is checked by run-interface-label-fit.py.

  --mutations   also check that the checks find deliberate faults (in Base and ja, one process at a time)
  --only=A,B    with --mutations, only those whose names contain A or B"""
from pathlib import Path
import subprocess, sys, tempfile
from source_tree import include_args, source_file
from panel_sources import DEFINE, panel_controller_sources, panel_environment
root = Path(__file__).resolve().parents[1]
interfaces = root / 'Resources/Interfaces'
panel_source = source_file(root, 'TSLaTeXPanelController.m')
layout_source = source_file(root, 'TSLaTeXPanelLayout.m')
matrix_source = source_file(root, 'TSMatrixPanelController.m')
MUTATIONS = {
    # PanelsFloat: both panels float or are ordinary windows as it says, and follow it at once.
    'the LaTeX Panel floats whatever PanelsFloat says': (panel_source, '	BOOL floats = setting && !self.settingsKey;', '	BOOL floats = !self.settingsKey;'),
    'the LaTeX Panel hides while inactive whatever PanelsFloat says': (panel_source, '		[panel setHidesOnDeactivate:setting];', '		[panel setHidesOnDeactivate:YES];'),
    'the ordinary LaTeX Panel counts as hidden while inactive': (panel_source, '(!self.applicationInactive || !self.hidesWhileInactive)', '!self.applicationInactive'),
    'a panel made while Settings is key floats over it': (panel_source, '	self.settingsKey = settings != Nil && [[NSApp keyWindow] isKindOfClass:settings];\n', ''),
    'the Matrix Panel floats whatever PanelsFloat says': (matrix_source, '	BOOL floats = [[NSUserDefaults standardUserDefaults] boolForKey:PanelsFloatKey];', '	BOOL floats = YES;'),
    'the Matrix Panel does not follow PanelsFloat': (matrix_source, '	[[NSUserDefaults standardUserDefaults] addObserver:self forKeyPath:PanelsFloatKey options:0 context:(void *)TSMatrixFloatingContext];\n	self.observesFloating = YES;\n', ''),
    # The pages as the catalog has them.
    'the pages stay as the nib has them': (panel_source, '	[self arrangePagesAsTheCatalog];\n', ''),
    'a row of pages in the wrong order': (panel_source, '		for (NSString *group in [catalog groupsOfTier:tier])\n',
                                          '		for (NSString *group in [[catalog groupsOfTier:tier] reverseObjectEnumerator])\n'),
    'the upper row given the lower groups': (panel_source, '		TSLaTeXPanelTier tier = i == 0 ? TSLaTeXPanelTierUpper : TSLaTeXPanelTierLower;',
                                             '		TSLaTeXPanelTier tier = i == 1 ? TSLaTeXPanelTierUpper : TSLaTeXPanelTierLower;'),
    'Arrows & Logic named in English in every language': (panel_source, '[catalog titleOfGroup:TSLaTeXPanelGroupArrowsLogic language:language]',
                                                          '[catalog titleOfGroup:TSLaTeXPanelGroupArrowsLogic language:nil]'),
    'an empty place is read by VoiceOver': (panel_source, '	[cell setAccessibilityElement:NO];\n', ''),
    # The sizes.
    'a button in an empty place widens its page': (panel_source, '			if (TSIsPlacedButton(cell))\n				continue;\n', ''),
    'the custom buttons are not as large as Functions': (panel_source, '	[custombuttonmatrix setCellSize:[functionsbuttonmatrix cellSize]];\n', ''),
    'the margins added twice': (layout_source, '	NSSize content = NSMakeSize(ceil(width + 2 * margin), ceil(height));', '	NSSize content = NSMakeSize(ceil(width + 4 * margin), ceil(height));'),
    # The widths of the pages of words (§4.6): the floor of all the shapes' short titles, the chevron's corner by button.
    'the floor left out': (layout_source, '	CGFloat width = MAX(leastWidth, floorWidth);', '	CGFloat width = leastWidth;'),
    'the panel without the floor': (panel_source, '			floorWidth:[TSLaTeXPanelLayout floorWidthOfGroup:[self groupOfMatrix:matrix] catalog:catalog]', '			floorWidth:0'),
    'the floor without the chevron\'s corner': (layout_source, '			width = MAX(width, [self candidateWidthOfTitle:title font:font hasVariant:variant]);',
                                                '			width = MAX(width, [self candidateWidthOfTitle:title font:font hasVariant:NO]);'),
    'the floor of the shapes shown only': (layout_source, '		for (TSLaTeXPanelShape *shape in button.shapes) {\n			NSString *title = [catalog titleBaseOfShapeIdentifier:',
                                           '		for (TSLaTeXPanelShape *shape in @[button.displayedShape]) {\n			NSString *title = [catalog titleBaseOfShapeIdentifier:'),
    'the chevron\'s corner on every title of a page': (panel_source, '				hasVariant:[cell isKindOfClass:[TSLaTeXPanelVariantButtonCell class]]])];', '				hasVariant:YES])];'),
    # The frame of the window (§4.6, the table of rows A to D) and its place.
    'the height not enough at its equality': (layout_source, 'content.height + frame.height <= visible.height', 'content.height + frame.height < visible.height'),
    'K0h as K1h with the scrollers': (layout_source, '	NSSize document = NSMakeSize(ceil(naturalWidth + 2 * margin), ceil(naturalHeight));', '	NSSize document = NSMakeSize(ceil(naturalWidth + 2 * margin), ceil(height));'),
    'the window put on a screen as large as its frame': (layout_source, '	return visible.width > frame.width && visible.height > frame.height;', '	return visible.width >= frame.width && visible.height >= frame.height;'),
    # The pictures of the menus of a button's shapes.
    'every menu picture as large as a symbol\'s': (layout_source, '	NSSize size = [self menuSizeOfPictureOfSize:[picture size]];', '	NSSize size = NSMakeSize(20, 24.7);'),
    'a wide menu picture not made narrower': (layout_source, '	CGFloat scale = MIN(highest / 37, MIN(highest / size.height, widest / size.width));', '	CGFloat scale = MIN(highest / 37, highest / size.height);'),
    'every menu picture made 24.7 high': (layout_source, '	CGFloat scale = MIN(highest / 37, MIN(highest / size.height, widest / size.width));', '	CGFloat scale = MIN(highest / size.height, widest / size.width);'),
    'a high menu picture not made lower': (layout_source, '	CGFloat scale = MIN(highest / 37, MIN(highest / size.height, widest / size.width));', '	CGFloat scale = MIN(highest / 37, widest / size.width);'),
    'the menu picture changed itself': (layout_source, '	NSImage *picture = [[self pictureNamed:name] copy];\n	if (picture == nil)\n		return;\n	NSFont *font', '	NSImage *picture = [self pictureNamed:name];\n	if (picture == nil)\n		return;\n	NSFont *font'),
    # Every button (§6).
    'a click inserts the first usable shape': (panel_source, '	TSLaTeXPanelShape *shape = button.displayedShape;\n	if ([shape isUsable])\n		[self insert:shape.command ofButton:identifier];',
                                               '	TSLaTeXPanelShape *shape = button.usableShapes.firstObject;\n	if ([shape isUsable])\n		[self insert:shape.command ofButton:identifier];'),
    'the chevron on every button': (panel_source, '			if ([shapes count] >= 2)\n				object_setClass(cell, [TSLaTeXPanelVariantButtonCell class]);', '			if ([shapes count] >= 1)\n				object_setClass(cell, [TSLaTeXPanelVariantButtonCell class]);'),
    # The marks of the buttons.
    'no triangle on the buttons of the user\'s': (panel_source, '	if (TSIsUserButton(self)) {', '	if (NO) {'),
    'the triangle on every button in use of the custom page and in empty places': (panel_source,
        '			objc_setAssociatedObject(cell, TSUserButtonKey, TSLaTeXPanelIsUserIdentifier(button.identifier) && ![group isEqualToString:TSLaTeXPanelGroupUser] ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);',
        '			objc_setAssociatedObject(cell, TSUserButtonKey, button != nil ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);'),
    'the triangle on the Custom page': (panel_source, 'TSLaTeXPanelIsUserIdentifier(button.identifier) && ![group isEqualToString:TSLaTeXPanelGroupUser] ? @YES', 'TSLaTeXPanelIsUserIdentifier(button.identifier) ? @YES'),
    # The titles.
    'a button of the user\'s not told as Custom': (panel_source, '	if (TSLaTeXPanelIsUserIdentifier(button.identifier) && ![button.group isEqualToString:TSLaTeXPanelGroupUser])\n		[lines addObject:', '	if (NO)\n		[lines addObject:'),
}


def loaded(folder):
    # The application loads keyedobjects-101300.nib where it exists.
    newer = folder / 'keyedobjects-101300.nib'
    return newer if newer.exists() else folder / 'keyedobjects.nib'


entries = [f'{lproj.stem}|{loaded(lproj / "matrixpanel.nib")}|{loaded(lproj / "completionpanel1.2.nib")}'
           for lproj in sorted(interfaces.glob('*.lproj')) if (lproj / 'matrixpanel.nib').exists()]
assert len(entries) == 12, entries
def run(entries, replaced=None, quiet=False):
    """The checks in the languages given, one process to a language, one after another; the problems by language."""
    with tempfile.TemporaryDirectory(prefix='texshop-panels-') as tmp:
        tmp = Path(tmp)
        binary = tmp / 'MatrixLaTeXPanels'
        sources = panel_controller_sources(root)
        if replaced:
            path, text = replaced
            copy = tmp / path.name
            copy.write_text(text, encoding='utf-8')
            sources = [str(copy) if str(s) == str(path) else s for s in sources]
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', DEFINE, '-I', str(root / 'Tests'), *include_args(root),
                        str(root / 'Tests/MatrixLaTeXPanels.m'), *sources, '-o', str(binary)], check=True)
        # One language to a process, one after another: all of them in one process grew to many gigabytes.
        failed, alone = {}, ''
        for entry in entries:
            language = entry.split('|')[0]
            result = subprocess.run([str(binary), entry], capture_output=True, text=True, timeout=600, env=dict(panel_environment(root, tmp / 'home'), TS_BUNDLED_COMPLETION=str(root / 'Tests/Fixtures/LaTeXPanelBundledCompletion.plist'), TMPDIR=str(tmp) + '/'))
            # The widths of the rows and of the panel in each language, for the record.
            for line in result.stdout.splitlines():
                if line.startswith(('WIDTHS', 'FIT')):
                    if not quiet:
                        print(line)
                    alone += line
            if result.returncode:
                problems = [line for line in result.stdout.splitlines() if line.startswith('FAIL')]
                failed[language] = problems or ['(no check failed) ' + result.stderr[-3000:]]
        return failed, alone


if '--mutations' not in sys.argv:
    failed, alone = run(entries)
    for language, problems in failed.items():
        print(f'FAIL in {language}:')
        for line in problems:
            print('  ' + line)
    # The panel scrolls one row alone in some language (in the others, a screen too narrow for the symbols is too
    # narrow for the control above them): that way is checked somewhere.
    if not failed and 'scrolls alone' not in alone:
        failed['no language where a row scrolls alone'] = []
    if failed:
        print('FAIL: ' + ', '.join(failed))
        sys.exit(1)
    print(f'PASS: in {len(entries)} languages, one process each, the Matrix panel inserts what it did, numbers its rows without a ruler, '
          'starts its rows below the header, makes Insert the default button and its table works like a spreadsheet, the menus of a button\'s '
          'shapes keep their pictures\' width to their height, and the LaTeX panel '
          'shows its groups with segmented controls, posts what it did, names its custom buttons, draws its buttons from LaTeXPanelButtons '
          'as it changes with 30 custom buttons in 5 rows, shows on each environment, typeface and bundled custom button the environment or '
          'command it inserts and shows the Math, Symbols and Greek buttons as pictures of what they insert, in the color of text')
else:
    # Base and ja: the English names and a language of its own, its Typeface page taller.
    chosen = [e for e in entries if e.split('|')[0] in ('Base', 'ja')]
    failed, _ = run(chosen, quiet=True)
    assert not failed, failed
    only = [o for a in sys.argv if a.startswith('--only=') for o in a[len('--only='):].split(',')]
    for name, (path, before, after) in MUTATIONS.items():
        if only and not any(o in name for o in only):
            continue
        original = path.read_text(encoding='utf-8')
        assert original.count(before) == 1, name
        failed, _ = run(chosen, (path, original.replace(before, after)), quiet=True)
        assert failed, 'mutation went unnoticed: ' + name
        first = next(iter(failed.items()))
        print('DETECTED %s: %s %s' % (name, first[0], first[1][0].strip()))
    print('PASS: all %d mutations chosen detected' % sum(1 for n in MUTATIONS if not only or any(o in n for o in only)))
