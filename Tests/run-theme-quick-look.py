#!/usr/bin/env python3
"""Settings › Themes: the Quick Look of a theme (see ThemeQuickLook.m).

Compiled unchanged: the theme list (TSSettingsThemeList.m) and the preview (TSSettingsThemePreview.m), what Settings
gives them (-themeListStyleForColors: and -themeListHighlightsCurrentLine of TSPreferences-Color.m), the style of a
theme (TSAppDelegate.m, "Advanced Find field style") with the scanner options of a source
(TSSourceScannerOptions.h), TSAdvancedFindFieldStyle, TSColorSupport, the theme files' store and Sources/Syntax.
Checked:
- the sample view: the text and background of the theme, opaque; the colors of commands, comments, $, braces, square
  brackets and the arguments of \\index and \\footnote as temporary attributes, none with syntax coloring off, the same
  as a scanner with the options of a source gives, also with the older spelling settings that color some square
  brackets as braces; with the yen sign for the character that begins commands, the sample written and colored so;
  the word shown as selected on the selection color (the theme's, or the system's with the system's text color); the
  line with the insertion point in the theme's color only while that setting is on and the block cursor is off; the
  source font at 10 to 14 points; the view as large as its twelve lines and margins; the light or dark appearance of
  the theme's background; the opacity the theme gives source windows, drawn over a color: of two themes that differ
  in nothing else, the one of half opacity lets half of that color through;
- the list: each row has the eye, named Quick Look, after its marks, and it never takes the keyboard; it is drawn on
  selected and other rows in a light and a dark window; a click selects the row and shows the sample beside it, a
  second click closes it, and the click whose press closed the popover leaves it closed; a click on the eye of the
  row whose name is being edited takes the name and shows the sample under it, where the new name moves the row too;
  the Space bar shows and closes the sample of the selected row, and is part of a name typed to select its row while
  one is being typed (AppKit's own pause ends the name, and a shorter one does not); Escape closes the sample; with the
  arrow keys the sample follows the selection, also while the list scrolls for them, and a row the key selected that
  the list or the pane around it hides is brought into view as far as needed, in the list and in the pane, for the
  sample in the same popover; a key that only scrolls the list (End) closes it, and so does scrolling the pane around
  the list by hand (not news from it that it did not scroll); Return and Rename, which begin the editing of a name,
  close it; scrolling the list, reading it again, saving, renaming or losing the theme shown, hiding the list and
  taking it out of its window close it;
- the watch: while a sample is shown, the file of its theme, the folder of themes and the folder that holds it are
  watched and nothing else (the open files of the folders are counted; files beside the folder of themes change
  without closing it), one watch for the same theme shown again;
  written into or replaced with other colors, the sample has them, also when the file is replaced right after it was
  read for the sample (the watch is in place before the read); with the same colors, or while it cannot be read (a
  save in progress, begun right after the colors before it were read, also when the sample is placed again then), it
  stays until the file can be read; renamed or deleted elsewhere, or either folder moved away (and a copy put in its
  place), it closes and nothing stays open; placed again before such a move is heard, it watches the folder in place;
  a theme whose file was renamed elsewhere in case only shows no sample under the old name (also when the rename
  comes right before or right after the name is looked up as the sample opens, or while another name is edited), and
  the list, its marks and selection and what Settings was told stay as they were until the list is read again; a
  change heard after another sample was shown, or by an earlier watch of the same theme, is not taken for it; a
  sample closed, also by the popover itself, no longer watches anything.

The list stands in a window that is never put on screen, the popover is never shown (the preview asks NSPopover, whose
method that shows it is replaced in the test by one that notes what was asked), and the settings stay in memory.

  --mutations          break one rule at a time and check that the test notices
  --pictures FOLDER    draw the list (light and dark) and the samples of the themes given into PNG files, and stop
  THEME.plist ...      with --pictures: the theme files to draw (default: four of TeXShop's)
"""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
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
    'the click on the row whose name was edited looks for the old name': (LIST, '        if (newName != nil && TSThemeListSameTitle(self.renamedFrom, title)) title = newName;\n', ''),
    'the eye takes the keyboard': (LIST, '    button.refusesFirstResponder = YES;\n', ''),
    'the Space bar shows nothing': (LIST, '        if (!event.isARepeat) [self toggleQuickLook:self.tableView];\n', ''),
    'the Space bar toggles while held': (LIST, '        if (!event.isARepeat) [self toggleQuickLook:self.tableView];', '        [self toggleQuickLook:self.tableView];'),
    'the Space bar in a typed name shows the sample': (LIST, '    self.typedNameTookSpace = YES;\n', ''),
    'the Space bar is kept from a typed name': (LIST, '    if (typed.length == 0) return NO;\n    self.typedNameTookSpace = YES;\n    return YES;', '    return NO;'),
    'the Space bar pressed alone goes on to the views around the list': (LIST, '    if (list != nil && list.spaceBeingHandled == event) return;\n', ''),
    'Escape leaves the sample': (LIST, '        [list.preview close];\n        return;\n    }\n    // The Space bar goes', '        return;\n    }\n    // The Space bar goes'),
    'the sample stays with the row left': (LIST, '    BOOL moved = self.tableView.selectedRow != self.rowBeforeKey;\n    [self previewFollowsSelectionBringingRowIntoView:moved];\n', ''),
    'the sample follows a key without bringing its row into view': (LIST, '    [self previewFollowsSelectionBringingRowIntoView:moved];', '    [self previewFollowsSelectionBringingRowIntoView:NO];'),
    'the pane is not scrolled for a row a key selected': (LIST, '        [document scrollRectToVisible:[document convertRect:rect fromView:table]];\n', ''),
    'the list is not scrolled for a row a key selected': (LIST, '    [table scrollRowToVisible:row];\n    NSRect rect = [table rectOfRow:row];', '    NSRect rect = [table rectOfRow:row];'),
    'bringing a row into view in the pane closes the sample': (LIST, '    if (self.preview.shownTitle == nil || self.handlingKey || self.placingSample) return;', '    if (self.preview.shownTitle == nil || self.handlingKey) return;'),
    'scrolling leaves the sample': (LIST, '    if (!NSEqualPoints(origin, self.previewScrollOrigin)) [self.preview close];', '    (void)origin;'),
    'the arrow keys\' scrolling closes the sample': (LIST, '    if (self.handlingKey || self.placingSample || self.preview.shownTitle == nil) return;', '    if (self.placingSample || self.preview.shownTitle == nil) return;'),
    'a key that only scrolls the list leaves the sample': (LIST, '    if (self.tableView.selectedRow == self.rowBeforeKey && !NSEqualPoints(origin, self.scrollOriginBeforeKey)) {', '    if (NO) {'),
    'the sample stays when Return begins the editing of a name': (LIST, '    if (title == nil || [self isEditingName]) {', '    if (title == nil) {'),
    'the sample stays when Rename begins the editing of a name': (LIST, '    // The sample is of a theme under its name: it does not stay while the name is typed.\n    [self.preview close];\n', ''),
    'reading the list again leaves the sample': (LIST, '- (void)reload\n{\n    [self.preview close];\n', '- (void)reload\n{\n'),
    'a rename leaves the sample': (LIST, '    [self.owner themeListDidChangeTitle:oldTitle to:newTitle];\n    [self.preview close];\n', '    [self.owner themeListDidChangeTitle:oldTitle to:newTitle];\n'),
    'saved colors leave the sample': (LIST, '    if (TSThemeListSameTitle(self.preview.shownTitle, title)) [self.preview close];\n    [self.tableView reloadDataForRowIndexes:', '    [self.tableView reloadDataForRowIndexes:'),
    'the sample stays when the list leaves its window': (LIST, '    if (newWindow == nil) [self.list.preview close];', '    (void)newWindow;'),
    'the file of the theme shown is not watched': (LIST, '    TSSettingsThemeWatch *_Nullable watch = [self watchForTitle:title];\n    if (watch == nil ||', '    TSSettingsThemeWatch *_Nullable watch = nil;\n    if ('),
    'the file is read before it is watched': (LIST, '    TSSettingsThemeWatch *_Nullable watch = [self watchForTitle:title];\n    if (watch == nil || !TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) {\n        [self closeSample];\n        return;\n    }\n    NSDictionary<NSString *, id> *_Nullable read = [self.store readTitle:title];\n',
                                              '    NSDictionary<NSString *, id> *_Nullable read = [self.store readTitle:title];\n    TSSettingsThemeWatch *_Nullable watch = [self watchForTitle:title];\n    if (watch == nil || !TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) {\n        [self closeSample];\n        return;\n    }\n'),
    'the name is looked up before the watch begins': (LIST, '    TSSettingsThemeWatch *_Nullable watch = [self watchForTitle:title];\n    if (watch == nil || !TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) {',
                                                      '    NSString *_Nullable checked = [self.store existingTitleForTitle:title];\n    TSSettingsThemeWatch *_Nullable watch = [self watchForTitle:title];\n    if (watch == nil || !TSThemeListSameTitle(checked, title)) {'),
    'a theme renamed elsewhere in case only shows under its old name': (LIST, '    if (watch == nil || !TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) {', '    if (watch == nil) {'),
    'a theme renamed elsewhere in case only is chosen under its new name': (LIST, '    if (watch == nil || !TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) {\n        [self closeSample];\n        return;\n    }',
                                                                            '    NSString *_Nullable onDisk = [self.store existingTitleForTitle:title];\n    if (watch == nil || !TSThemeListSameTitle(onDisk, title)) {\n        [self closeSample];\n        if (onDisk != nil && watch != nil) {\n            [self reload];\n            [self selectTitle:onDisk];\n            [self showPreviewOfTitle:onDisk bringingRowIntoView:scrolls];\n        }\n        return;\n    }'),
    'the eye of a name gone looks the theme up on disk': (LIST, '        if (found == NSNotFound) return;\n        row = (NSInteger)found;',
                                                          '        if (found == NSNotFound) {\n            NSString *_Nullable onDisk = [self.store existingTitleForTitle:title];\n            if (onDisk == nil) return;\n            title = onDisk;\n            found = [self.titles indexOfObject:title];\n            if (found == NSNotFound) return;\n        }\n        row = (NSInteger)found;'),
    'the watch is made anew for the same theme': (LIST, '    if (current != nil && TSThemeListSameTitle(current.title, title) && current.foldersAreCurrent && current.fileIsCurrent) return current;\n', ''),
    'the watch of a moved folder is kept': (LIST, ' && current.foldersAreCurrent && current.fileIsCurrent) return current;', ' && current.fileIsCurrent) return current;'),
    'a change of the folders keeps the sample': (LIST, '    if (folder || !watch.foldersAreCurrent) {', '    if (NO) {'),
    'the folder that holds the folder of themes is not watched': (LIST, '    if (aboveOrNil != nil) {', '    if (NO) {'),
    'the folders are heard for any change in them': (LIST, 'DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE, &descriptor, ^{', 'DISPATCH_VNODE_WRITE | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE, &descriptor, ^{'),
    'a file being written closes the sample of its theme shown again': (LIST, '        if (!TSThemeListSameTitle(self.preview.shownTitle, title)) [self closeSample];', '        [self closeSample];'),
    'the folder of themes is not heard': (LIST, '        [weakSelf sawChangeOfFolder:YES];', '        (void)weakSelf;'),
    'the watch hears no replacement, rename or deletion': (LIST, 'DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE', 'DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND'),
    'the watch stays on the file replaced': (LIST, '    if (!watch.fileIsCurrent && ![watch watchFileAgain]) {', '    if (NO) {'),
    'a theme renamed or deleted elsewhere keeps its sample': (LIST, '    if (!TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) {\n        [self closeSample];\n        return;\n    }\n', ''),
    'a late change of another theme is taken for the sample shown': (LIST, '    if (watch != self.themeWatch || !TSThemeListSameTitle(self.preview.shownTitle, watch.title)) return;', '    if (!TSThemeListSameTitle(self.preview.shownTitle, watch.title)) return;'),
    'the file is read again for the sample of a change': (LIST, '    [self placePreviewOfTitle:title colors:colors bringingRowIntoView:NO];', '    [self showPreviewOfTitle:title bringingRowIntoView:NO];'),
    'the same colors make the sample anew': (LIST, '    if (read == nil || [read isEqualToDictionary:shown ?: @{}]) return;', '    if (read == nil) return;'),
    'a file being written closes the sample': (LIST, '    if (read == nil || [read isEqualToDictionary:shown ?: @{}]) return;', '    if (read == nil) {\n        [self closeSample];\n        return;\n    }\n    if ([read isEqualToDictionary:shown ?: @{}]) return;'),
    'the watch stays after the sample closes': (LIST, '        [weakSelf stopWatching];\n    };', '    };'),
    'the popover closing by itself is not told': (PREVIEW, '    if (shown && didClose != nil) didClose();\n', ''),
    'the views around the list are not heard': (LIST, '    [self observeOuterScrolling];\n', ''),
    'any news from the pane closes the sample': (LIST, '    if (![[self outerScrollOrigins] isEqualToArray:self.outerOriginsAtPreview]) [self.preview close];', '    [self.preview close];'),
    'the popover is not shown': (PREVIEW, '    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxX];\n', ''),
    'the popover is at another side': (PREVIEW, '    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxX];', '    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxY];'),
    'the popover stays at a click elsewhere': (PREVIEW, '        popover.behavior = NSPopoverBehaviorTransient;\n', ''),
    'the sample keeps its colors when the file is written again': (PREVIEW, ' && shownColors != nil && [shownColors isEqualToDictionary:colors];', ';'),
    'the sample always begins commands with a backslash': (PREVIEW, '    NSString *text = [self sampleTextWithTeXCharacter:style.texOptions.texCharacter];', '    NSString *text = TSThemePreviewSample;'),
    'the sample is opaque whatever the theme': (PREVIEW, '    view.alphaValue = TSThemeWindowAlpha(colors, TSThemeSourceAlphaKey);\n', ''),
    'the sample has the opacity of Preview windows': (PREVIEW, 'TSThemeWindowAlpha(colors, TSThemeSourceAlphaKey)', 'TSThemeWindowAlpha(colors, TSThemePreviewAlphaKey)'),
    'the content of the popover has no layers': (PREVIEW, '        content.wantsLayer = YES;\n', ''),
    'the line with the insertion point whatever the setting': (PREVIEW, '    if (highlightsCurrentLine) {', '    if (YES) {'),
    'the selected word is not shown': (PREVIEW, '        [layout addTemporaryAttributes:selection forCharacterRange:selected];\n', ''),
    'no syntax colors': (PREVIEW, '        [[[TSSyntaxHighlighter alloc] initWithTextView:view scanner:scanner scheme:scheme] highlightWholeText];\n', ''),
    'the source font at any size': (PREVIEW, '[source fontWithSize:MIN(MAX(source.pointSize, TSThemePreviewSmallestFontSize), TSThemePreviewLargestFontSize)]', 'source'),
    'the sample can be selected': (PREVIEW, '    view.selectable = NO;\n', ''),
    'every theme as a light window shows it': (SETTINGS, '        if (TSAdvancedFindAppearanceIsDark(known)) style = [TSAdvancedFindFieldStyle styleForTheme:colors dark:YES];\n', ''),
    'the line is colored with the block cursor': (SETTINGS, ' && ![SUD boolForKey:BlockCursorKey];', ';'),
    'syntax colors whatever the setting': (DELEGATE, '[SUD boolForKey:SyntaxColoringEnabledKey] ?', 'YES ?'),
    'the application gives the style of the window\'s theme for every theme': (DELEGATE, '        return TSSourceSampleStyleForTheme(theme, dark);', '        return TSSourceSampleStyleForTheme(dark ? darkColors : liteColors, dark);'),
    'the sample has the scanner options of the Advanced Find fields': (DELEGATE, 'texOptions:sourceOptions font:', 'texOptions:style.texOptions font:'),
    'TeX-aware spelling is taken for off': (DELEGATE, "    BOOL texAwareSpelling = [SUD boolForKey:TSTeXAwareSpellCheckingKey] && g_texChar == '\\\\';", '    BOOL texAwareSpelling = NO;'),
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
        def mutate(item):
            label, (path, old, new) = item
            assert text[path].count(old) == 1, f'mutation cannot be made: {label}'
            with tempfile.TemporaryDirectory(prefix='texshop-theme-quick-look-') as name:
                tmp = Path(name)
                probe, _, _ = build(dict(text, **{path: text[path].replace(old, new)}), tmp)
                result = run(probe, tmp, 'test')
            failed = [line for line in result.stderr.splitlines() if line.startswith('FAIL')]
            return label, result, failed
        missed = []
        # Each mutation has its own folder, home and temporary files: four are built and run at a time.
        with ThreadPoolExecutor(max_workers=4) as pool:
            for label, result, failed in pool.map(mutate, MUTATIONS.items()):
                if result.returncode == 1 and failed:
                    print(f'PASS: mutation detected: {label}: {failed[0]}', flush=True)
                else:
                    missed.append(label)
                    print(f'FAIL: mutation not detected: {label} (status {result.returncode}) {result.stderr.strip()[-200:]}', flush=True)
        if missed:
            sys.exit('FAIL: mutations not detected: ' + ', '.join(missed))

if __name__ == '__main__':
    main()
