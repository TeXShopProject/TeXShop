#!/usr/bin/env python3
"""Settings › Themes: the Quick Look of a theme (see ThemeQuickLook.m).

Compiled unchanged: the theme list (TSSettingsThemeList.m) and the preview (TSSettingsThemePreview.m), what Settings
gives them (-themeListStyleForColors: and -themeListHighlightsCurrentLine of TSPreferences-Color.m), the style of a
theme (TSAppDelegate.m, "Advanced Find field style"), TSAdvancedFindFieldStyle, TSColorSupport, the theme files'
store and Sources/Syntax. Checked:
- the sample view: the text and background of the theme, opaque; the colors of commands, comments, $, braces, square
  brackets and the arguments of \\index and \\footnote as temporary attributes, none with syntax coloring off; the word
  shown as selected on the selection color (the theme's, or the system's with the system's text color); the line with
  the insertion point in the theme's color only while that setting is on and the block cursor is off; the source font
  at 10 to 14 points; the view as large as its twelve lines and margins; the light or dark appearance of the theme's
  background; the view drawn into a bitmap has these colors;
- the list: each row has the eye, named Quick Look, after its marks, and it never takes the keyboard; it is drawn on
  selected and other rows in a light and a dark window; a click selects the row and shows the sample beside it, a
  second click closes it, and the click whose press closed the popover leaves it closed; the Space bar shows and
  closes the sample of the selected row, Escape closes it; with the arrow keys the sample follows the selection, also
  while the list scrolls for them; scrolling the list, reading it again, saving, renaming or losing the theme shown,
  hiding the list and taking it out of its window close it.

The list stands in a window that is never put on screen, the popover is never shown (the test's presenter notes what
was asked), and the settings stay in memory.

  --mutations          break one rule at a time and check that the test notices
  --pictures FOLDER    draw the list (light and dark) and the samples of the themes given into PNG files, and stop
  THEME.plist ...      with --pictures: the theme files to draw (default: four of TeXShop's)
"""
from pathlib import Path
import argparse, os, plistlib, shutil, subprocess, sys, tempfile
sys.path.insert(0, str(Path(__file__).resolve().parent))
from production_fragments import method, verify_embedded
from source_tree import include_args

ROOT = Path(__file__).resolve().parents[1]
THEMES = ROOT / 'Resources/TeXShop/Themes'
STRINGS = ROOT / 'Resources/Interfaces/Base.lproj/SettingsCategories.strings'
LIST = 'Sources/Settings/TSSettingsThemeList.m'
PREVIEW = 'Sources/Settings/TSSettingsThemePreview.m'
SETTINGS = 'Sources/Settings/TSPreferences-Color.m'
DELEGATE = 'Sources/App/TSAppDelegate.m'
STYLE_METHOD = '- (TSAdvancedFindFieldStyle * _Nonnull)themeListStyleForColors:(NSDictionary<NSString *, id> * _Nonnull)colors\n{'
LINE_METHOD = '- (BOOL)themeListHighlightsCurrentLine\n{'
UNCHANGED = ['Sources/Settings/TSThemeFileStore.m', 'Sources/Windows/TSListBottomBar.m', 'Sources/App/globals.m', 'Sources/Editor/TSColorSupport.m',
             'Sources/App/TSLibraryRepair.m', 'Sources/Find/TSAdvancedFindFieldStyle.m', 'Sources/Syntax/TSSyntaxScanner.m',
             'Sources/Syntax/TSSyntaxHighlighter.m', 'Sources/Syntax/TSSyntaxColorScheme.m', 'Sources/Syntax/TSSyntaxTeXOptions.m',
             'Sources/Syntax/TSSyntaxTeXScanner.m', 'Sources/Syntax/TSSyntaxXMLScanning.m']

MUTATIONS = {
    'the click does not select the row': (LIST, '    if (table.selectedRow != row) [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];\n', ''),
    'a second click shows again': (LIST, '    if (shown) [self.preview close];\n    else [self showPreviewOfTitle:title bringingRowIntoView:YES];\n}\n\n- (NSButton *)',
                                   '    [self showPreviewOfTitle:title bringingRowIntoView:YES];\n}\n\n- (NSButton *)'),
    'the click after a press that closed the popover shows again': (LIST, ' || [self.preview closedTitle:title atPressOfEvent:NSApp.currentEvent];', ';'),
    'the eye takes the keyboard': (LIST, '    button.refusesFirstResponder = YES;\n', ''),
    'the Space bar is the table\'s': (LIST, '        if (!event.isARepeat) [list toggleQuickLook:self];\n        return;', '        [super keyDown:event];\n        return;'),
    'the Space bar toggles while held': (LIST, '        if (!event.isARepeat) [list toggleQuickLook:self];', '        [list toggleQuickLook:self];'),
    'Escape leaves the sample': (LIST, '        [list.preview close];\n        return;\n    }\n    list.handlingKey = YES;', '        return;\n    }\n    list.handlingKey = YES;'),
    'the sample stays with the row left': (LIST, '    list.handlingKey = NO;\n    [list previewFollowsSelection];', '    list.handlingKey = NO;'),
    'scrolling leaves the sample': (LIST, '    if (!NSEqualPoints(origin, self.previewScrollOrigin)) [self.preview close];', '    (void)origin;'),
    'the arrow keys\' scrolling closes the sample': (LIST, '    if (self.handlingKey || self.preview.shownTitle == nil) return;', '    if (self.preview.shownTitle == nil) return;'),
    'reading the list again leaves the sample': (LIST, '- (void)reload\n{\n    [self.preview close];\n', '- (void)reload\n{\n'),
    'a rename leaves the sample': (LIST, '    [self.owner themeListDidChangeTitle:oldTitle to:newTitle];\n    [self.preview close];\n', '    [self.owner themeListDidChangeTitle:oldTitle to:newTitle];\n'),
    'saved colors leave the sample': (LIST, '    if (TSThemeListSameTitle(self.preview.shownTitle, title)) [self.preview close];\n    [self.tableView reloadDataForRowIndexes:', '    [self.tableView reloadDataForRowIndexes:'),
    'the sample stays when the list leaves its window': (LIST, '    if (newWindow == nil) [self.list.preview close];', '    (void)newWindow;'),
    'the popover is at another side': (PREVIEW, '    if (presenter != nil) presenter(popover, rect, view, NSRectEdgeMaxX);', '    if (presenter != nil) presenter(popover, rect, view, NSRectEdgeMaxY);'),
    'the popover stays at a click elsewhere': (PREVIEW, '        popover.behavior = NSPopoverBehaviorTransient;\n', ''),
    'the line with the insertion point whatever the setting': (PREVIEW, '    if (highlightsCurrentLine) {', '    if (YES) {'),
    'the selected word is not shown': (PREVIEW, '        [layout addTemporaryAttributes:selection forCharacterRange:selected];\n', ''),
    'no syntax colors': (PREVIEW, '        [[[TSSyntaxHighlighter alloc] initWithTextView:view scanner:scanner scheme:scheme] highlightWholeText];\n', ''),
    'the source font at any size': (PREVIEW, '[source fontWithSize:MIN(MAX(source.pointSize, TSThemePreviewSmallestFontSize), TSThemePreviewLargestFontSize)]', 'source'),
    'the sample can be selected': (PREVIEW, '    view.selectable = NO;\n', ''),
    'every theme as a light window shows it': (SETTINGS, '        if (TSAdvancedFindAppearanceIsDark(known)) style = [TSAdvancedFindFieldStyle styleForTheme:colors dark:YES];\n', ''),
    'the line is colored with the block cursor': (SETTINGS, ' && ![SUD boolForKey:BlockCursorKey];', ';'),
    'syntax colors whatever the setting': (DELEGATE, '[SUD boolForKey:SyntaxColoringEnabledKey] ?', 'YES ?'),
    'the application gives the style of the window\'s theme for every theme': (DELEGATE, '        return TSAdvancedFindFieldStyleForTheme(theme, dark);', '        return TSAdvancedFindFieldStyleForTheme(dark ? darkColors : liteColors, dark);'),
}


def themes_folder(folder):
    """TeXShop's themes, six more so that the list scrolls, and a dark one with a selection color of its own."""
    shutil.copytree(THEMES, folder)
    lite = plistlib.loads((THEMES / 'LiteTheme.plist').read_bytes())
    for n in range(1, 7):
        (folder / f'Extra {n}.plist').write_bytes(plistlib.dumps(dict(lite, Title=f'Extra {n}')))
    dark = plistlib.loads((THEMES / 'DarkTheme.plist').read_bytes())
    own = dict(dark, Title='OwnSelection', EditorSelection=[0.5, 0.25, 0.125, 1.0], EditorSelectionUsesSystemColor=False)
    (folder / 'OwnSelection.plist').write_bytes(plistlib.dumps(own))
    return folder


def build(text, tmp):
    src = tmp / 'src'
    for path in (LIST, PREVIEW):
        target = src / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text[path], encoding='utf-8')
    delegate = text[DELEGATE]
    style = delegate[delegate.index('// BEGIN Advanced Find field style'):delegate.index('// END Advanced Find field style')]
    owner = method(text[SETTINGS], STYLE_METHOD) + '\n' + method(text[SETTINGS], LINE_METHOD) + '\n'
    include = tmp / 'include'
    include.mkdir()
    (include / 'ThemeQuickLookStyle.inc').write_text(style, encoding='utf-8')
    (include / 'ThemeQuickLookOwner.inc').write_text(owner, encoding='utf-8')
    probe = tmp / 'probe'
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(include), '-I', str(ROOT / 'Tests'), *include_args(ROOT),
                            str(ROOT / 'Tests/ThemeQuickLook.m'), str(src / LIST), str(src / PREVIEW), *(str(ROOT / path) for path in UNCHANGED),
                            '-o', str(probe)], capture_output=True, text=True)
    if built.returncode:
        sys.exit('ERROR: the probe was not built\n' + built.stderr)
    return probe, style, owner


def run(probe, tmp, command, *arguments):
    home = tmp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True, exist_ok=True)
    scratch = tmp / 'tmp'
    scratch.mkdir(exist_ok=True)
    folder = themes_folder(tmp / f'Themes-{command}')
    env = dict(os.environ, CFFIXED_USER_HOME=str(home), HOME=str(home), TMPDIR=str(scratch) + '/')
    return subprocess.run([str(probe), command, str(folder), str(THEMES), str(STRINGS), *map(str, arguments)], capture_output=True, text=True, timeout=300, env=env)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--mutations', action='store_true')
    parser.add_argument('--pictures', type=Path)
    parser.add_argument('themes', nargs='*', type=Path)
    args = parser.parse_args()
    text = {path: (ROOT / path).read_text(encoding='utf-8') for path in (LIST, PREVIEW, SETTINGS, DELEGATE)}
    with tempfile.TemporaryDirectory(prefix='texshop-theme-quick-look-') as name:
        tmp = Path(name)
        probe, style, owner = build(text, tmp)
        verify_embedded(style + owner, [('complete method:themeListStyleForColors', text[SETTINGS], method(text[SETTINGS], STYLE_METHOD)),
                                        ('complete method:themeListHighlightsCurrentLine', text[SETTINGS], method(text[SETTINGS], LINE_METHOD)),
                                        ('statement span:Advanced Find field style', text[DELEGATE], style)])
        if args.pictures:
            args.pictures.mkdir(parents=True, exist_ok=True)
            themes = args.themes or [THEMES / f'{n}.plist' for n in ('LiteTheme', 'DarkTheme', 'SolarizedLite', 'Dracula')]
            result = run(probe, tmp, 'pictures', args.pictures.resolve(), *(theme.resolve() for theme in themes))
            print(result.stdout + result.stderr, end='')
            sys.exit(result.returncode)
        result = run(probe, tmp, 'test')
    print(result.stdout, end='')
    if result.returncode:
        sys.exit('FAIL: ' + (result.stderr.strip() or f'the probe stopped with status {result.returncode}'))
    if args.mutations:
        missed = []
        for label, (path, old, new) in MUTATIONS.items():
            assert text[path].count(old) == 1, f'mutation cannot be made: {label}'
            with tempfile.TemporaryDirectory(prefix='texshop-theme-quick-look-') as name:
                tmp = Path(name)
                probe, _, _ = build(dict(text, **{path: text[path].replace(old, new)}), tmp)
                result = run(probe, tmp, 'test')
            failed = [line for line in result.stderr.splitlines() if line.startswith('FAIL')]
            if result.returncode == 1 and failed:
                print(f'PASS: mutation detected: {label}: {failed[0]}')
            else:
                missed.append(label)
                print(f'FAIL: mutation not detected: {label} (status {result.returncode}) {result.stderr.strip()[-200:]}')
        if missed:
            sys.exit('FAIL: mutations not detected: ' + ', '.join(missed))


if __name__ == '__main__':
    main()
