#!/usr/bin/env python3
"""Multiple replacement (Tests/MultipleReplace.m): the library of sets in its folder, applying a set as one undo,
the rule table, the window, the Find menu's items, and the window in all 12 languages. Nothing is displayed; the
defaults stay in memory, the pasteboards are unique and the sets go into temporary folders.

--image DIR writes the window, a set without rules, a window without sets, the window with the bundled samples and
a set's options, light and dark, in English, German and Japanese (--image-all-languages: in all 12).
--mutations breaks one rule at a time in a copy of the sources and checks that the test notices."""
from pathlib import Path
import argparse
import shutil
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from source_tree import include_args, advanced_find_syntax_sources

root = Path(__file__).resolve().parents[1]
LANGUAGES = ['en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN']

MUTATIONS = {
    'rules run on the original text': ('TSRegexMultipleReplace.m', '        text = (NSString *)edited;\n', '        (void)edited;\n'),
    'the whole text is replaced': ('TSAdvancedFindController+MultipleReplace.m',
        '    TSChangedRange(old, result.string, &oldRange, &newRange);\n',
        '    oldRange = NSMakeRange(0, old.length); newRange = NSMakeRange(0, result.string.length);\n'),
    'a replacement is not registered for undo': ('TSAdvancedFindController+MultipleReplace.m',
        '    if (![textView shouldChangeTextInRange:oldRange replacementString:replacement])\n        return;\n', ''),
    'a read-only text view is replaced': ('TSAdvancedFindController+MultipleReplace.m',
        '    if (![self validateAction:TSAdvancedFindActionReplaceAll forTextView:textView]) {', '    if (NO) {'),
    'a rename overwrites another set': ('TSMultipleReplaceLibrary.m', '    if (!sameFile && [NSFileManager', '    if (NO && [NSFileManager'),
    'bad names are saved': ('TSMultipleReplaceLibrary.m', '    if (![TSMultipleReplaceLibrary isValidName:name]) {\n        if (error)\n            *error = TSLibraryError(@"MultipleReplace.BadName"',
        '    if (NO) {\n        if (error)\n            *error = TSLibraryError(@"MultipleReplace.BadName"'),
    'decomposed file names are listed as they are': ('TSMultipleReplaceLibrary.m', 'lastPathComponent.precomposedStringWithCanonicalMapping ?: @""]', 'lastPathComponent ?: @""]'),
    'other files are listed as sets': ('TSMultipleReplaceLibrary.m', '        if ([file.pathExtension isEqualToString:TSMultipleReplaceLibrary.fileExtension])\n            // The file system', '            // The file system'),
    'a dropped row is not moved back by the rows above it': ('TSMultipleReplaceRuleTable.m',
        '(NSUInteger)row - [indexes countOfIndexesInRange:NSMakeRange(0, (NSUInteger)row)];', 'MIN((NSUInteger)row, rules.count - indexes.count);'),
    'no selection from the start points to ⚠︎': ('TSMultipleReplaceWindowController.m', '&& error.code == TSRegexFindErrorEmptySelection)\n            noSelection', '&& NO)\n            noSelection'),
    'problems are not marked': ('TSMultipleReplaceRuleTable.m', 'problem:self.problems[@(row)]];', 'problem:nil];'),
    'the problem mark is not in the find cell': ('TSMultipleReplaceRuleTable.m', '    [cell addSubview:mark];\n', ''),
    'OgreKit\'s Find submenu is not found': ('TSMultipleReplaceMenu.m', '            || item.action == NSSelectorFromString(@"showFindPanel:"))', ')'),
    'the fallback name is not localized': ('TSMultipleReplaceLibrary.m', 'localizedStringForKey:@"MultipleReplace.Imported" value:@"Imported"', 'localizedStringForKey:@"MultipleReplace.Imported.Missing" value:@"MultipleReplace.Imported"'),
    'sets are saved as .cotrpl': ('TSMultipleReplaceLibrary.m', 'TSMultipleReplaceFileExtension = @"json";', 'TSMultipleReplaceFileExtension = @"cotrpl";'),
    '.cotrpl is read as tab-separated text': ('TSMultipleReplaceLibrary.m', ' || [extension isEqualToString:TSCotEditorFileExtension])', ')'),
    'the menu is added twice': ('TSMultipleReplaceMenu.m', '        if ([item.identifier isEqualToString:TSShowMultipleReplaceIdentifier])\n            return;\n', ''),
    'the sets menu ignores a read-only target': ('TSMultipleReplaceMenu.m',
        '        return [self.findController validateAction:TSAdvancedFindActionReplaceAll forTextView:textView];',
        '        return YES;'),
    'Replace All ignores a read-only target': ('TSMultipleReplaceWindowController.m',
        '        BOOL enabled = target ? [controller validateAction:actions[index] forTextView:target] : controller.runningTask == nil;', '        BOOL enabled = YES;'),
    'the set options can be opened without a set': ('TSMultipleReplaceWindowController.m', '    self.optionsButton.enabled = set;', '    self.optionsButton.enabled = YES;'),
    'the set options need a rule': ('TSMultipleReplaceWindowController.m', '    self.optionsButton.enabled = set;', '    self.optionsButton.enabled = set && self.ruleTable.set.rules.count > 0;'),
    'minus of the rules ignores the selection': ('TSMultipleReplaceWindowController.m',
        '[self.ruleButtons setEnabled:set && self.ruleTable.tableView.selectedRowIndexes.count > 0 forSegment:1];', '[self.ruleButtons setEnabled:set forSegment:1];'),
    'the case column is not Aa': ('TSMultipleReplaceRuleTable.m', 'title:TSSearchOptionBadgeMatchCase', 'title:@"IC"'),
    'the case mark shows ignoring case': ('TSMultipleReplaceRuleTable.m', 'on:!(options & TSRegexFindIgnoreCase)', 'on:(options & TSRegexFindIgnoreCase)'),
    'the case mark ignores the set': ('TSMultipleReplaceRuleTable.m', 'on:!(options & TSRegexFindIgnoreCase)', 'on:!rule.ignoresCase'),
    'Aa against the set changes only the rule': ('TSMultipleReplaceRuleTable.m', 'isOn && [self setIgnoresCaseForRule:rule]) {', 'NO) {'),
    'Aa against the set drops the other rules\' case': ('TSMultipleReplaceRuleTable.m', 'TSRuleWith(rule, nil, nil, nil, @(i != index), nil, nil)', 'TSRuleWith(rule, nil, nil, nil, @NO, nil, nil)'),
    'a gray selected row keeps the accent color': ('TSMultipleReplaceRuleTable.m', 'NSColor *onColor = self.inSelectedRow ? NSColor.labelColor : NSColor.controlAccentColor;', 'NSColor *onColor = NSColor.controlAccentColor;'),
    'an option that is off is faint in the table': ('TSMultipleReplaceRuleTable.m', ': (on ? onColor : NSColor.secondaryLabelColor);', ': (on ? onColor : NSColor.tertiaryLabelColor);'),
    'the marks are not named': ('TSMultipleReplaceRuleTable.m', '        self.title = name;\n', '        self.title = @"";\n'),
    'a selected row draws the marks in the accent color': ('TSMultipleReplaceRuleTable.m',
        'BOOL emphasized = self.cell.backgroundStyle == NSBackgroundStyleEmphasized;', 'BOOL emphasized = NO;'),
    'the case mark sets ignoring case to its state': ('TSMultipleReplaceRuleTable.m', '? @(!isOn) : nil,', '? on : nil,'),
    'the set names fill their rows': ('TSMultipleReplaceWindowController.m',
        '    NSTableCellView *cell = [TSMultipleReplaceRuleTable cellWithControl:field];\n    cell.textField = nil;', '    NSView *cell = field;'),
    'the cells sit at the top of the row': ('TSMultipleReplaceRuleTable.m',
        '[control.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]', '[control.topAnchor constraintEqualToAnchor:cell.topAnchor]'),
    'the sidebar starts narrower than the samples\' names': ('TSMultipleReplaceWindowController.m', 'static const CGFloat TSSidebarWidth = 240;', 'static const CGFloat TSSidebarWidth = 180;'),
    'a name being renamed runs past the selection': ('TSMultipleReplaceWindowController.m',
        'visible - MAX(self.setTable.intercellSpacing.width, 2 * leading)', 'visible - self.setTable.intercellSpacing.width'),
    'the names take a fixed width': ('TSMultipleReplaceWindowController.m', '    if (fabs(column.width - width) > 0.5)\n        column.width = width;\n', ''),
    'the list is not fitted when the table changes its size': ('TSMultipleReplaceWindowController.m',
        '    self.setTable.postsFrameChangedNotifications = YES;\n', '    self.setTable.postsFrameChangedNotifications = NO;\n'),
    'the list scrolls sideways': ('TSListBottomBar.m', '    list.horizontalScrollElasticity = NSScrollElasticityNone;\n', ''),
    'a help button comes back': ('TSMultipleReplaceWindowController.m',
        '    NSView *actions = [self stackOf:@[self.inSelectionBox, highlight, replace] spacing:12];',
        '    NSButton *help = [NSButton buttonWithTitle:@"" target:nil action:NULL];\n    help.bezelStyle = NSBezelStyleHelpButton;\n'
        '    NSView *actions = [self stackOf:@[help, self.inSelectionBox, highlight, replace] spacing:12];'),
    'the actions leave the right edge': ('TSMultipleReplaceWindowController.m',
        '        [actions.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],', '        [actions.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],'),
    'the set options take the panel\'s rule': ('TSMultipleReplaceWindowController.m',
        'initWithStyle:TSAdvancedFindOptionsFormStyleSet', 'initWithStyle:TSAdvancedFindOptionsFormStylePanel'),
}


def build(tmp, sources):
    """A small application bundle, so the strings tables are found as in TeXShop.app."""
    app = tmp / 'Probe.app'
    resources = app / 'Contents/Resources'
    (app / 'Contents/MacOS').mkdir(parents=True)
    for language in LANGUAGES:
        (resources / f'{language}.lproj').mkdir(parents=True)
        for table in ['AdvancedFind.strings', 'AdvancedFindEngine.strings', 'MultipleReplaceSamples.strings']:
            shutil.copy(root / 'Resources/Interfaces' / f'{language}.lproj' / table, resources / f'{language}.lproj' / table)
    shutil.copytree(root / 'Resources/MultipleReplaceSamples', resources / 'MultipleReplaceSamples')
    localizations = ''.join(f'<string>{l}</string>' for l in LANGUAGES)
    (app / 'Contents/Info.plist').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.texshop.test.MultipleReplace</string>
<key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array>{localizations}</array></dict></plist>''')
    probe = app / 'Contents/MacOS/probe'
    compile_probe(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-mmacosx-version-min=14.6', '-Wall', '-Wno-unused-parameter',
                   '-Wno-deprecated-declarations', '-I', str(sources), *include_args(root), '-I', str(root / 'Tests'),
                   '-framework', 'Cocoa', str(root / 'Tests/MultipleReplace.m'), *map(str, sorted(sources.glob('*.m'))),
                   *(str(path) for path in advanced_find_syntax_sources(root) if not (sources / path.name).exists()),
                   '-o', str(probe)])
    return probe


def compile_probe(argv):
    """Compiles a probe; one that does not compile stops the test as broken, not failed."""
    result = subprocess.run(argv, capture_output=True, text=True)
    if result.returncode:
        broken('the probe did not compile: ' + result.stderr[-2000:])


def first_failure(results):
    """The first FAIL line of the probes' output."""
    return next(line.strip() for r in results for line in (r.stdout + r.stderr).splitlines() if line.lstrip().startswith('FAIL'))


def detected(name, results):
    """Whether a check failed in one of the runs with the mutation `name`. When none did, a run that stopped
    without a failed check (a signal, an error) ends the test as broken: a crash is not a detection."""
    if any(probe_check_failed(r) for r in results):
        return True
    return any([require_failed_check(name, r) for r in results])


def run(probe, mode, language='en', images=None):
    command = [str(probe), mode, *([str(images)] if images else []), '-AppleLanguages', f'({language})']
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        broken(f'the probe ({mode}, {language}) did not end within 120 seconds')


def copy_sources(tmp):
    """The window's sources and the sidebar and bar it shares with the macro editor, which the mutations may change."""
    sources = tmp / 'sources'
    sources.mkdir()
    for path in [*(root / 'Sources/Find').glob('*.[mh]'), *(root / 'Sources/Windows').glob('TSListBottomBar.[mh]')]:
        shutil.copy(path, sources / path.name)
    return sources


def check_launch_order(delegate, shortcuts):
    """The items join the Find submenu on the main queue after the launch notification, where OgreKit replaces the
    submenu, and before the shortcuts are read from the menu, which is queued after them."""
    start = delegate.index('- (void)applicationDidFinishLaunching:')
    body = delegate[start:delegate.index('\n}\n', start)]
    install = body.find('[TSMultipleReplaceMenu installInMainMenu:')
    queued = body.rfind('dispatch_async(dispatch_get_main_queue()', 0, install) if install >= 0 else -1
    reading = body.find('startAfterLaunchWithConfiguration:')
    method = shortcuts[shortcuts.index('- (void)startAfterLaunchWithConfiguration:'):]
    method = method[:method.index('\n}\n')]
    return 0 <= queued < install < reading and 'dispatch_async(dispatch_get_main_queue()' in method


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--image', type=Path)
    parser.add_argument('--image-all-languages', action='store_true')
    parser.add_argument('--mutations', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='texshop-multiple-replace-') as tmp:
        tmp = Path(tmp)
        delegate = (root / 'Sources/App/TSAppDelegate.m').read_text(encoding='latin1')
        shortcuts = (root / 'Sources/Shortcuts/TSKeyboardShortcuts.m').read_text(encoding='latin1')
        if not check_launch_order(delegate, shortcuts):
            sys.exit('FAIL: the Multiple Replace items join the Find submenu after OgreKit and before the shortcuts are read')
        moved = replace_counted(delegate, '    dispatch_async(dispatch_get_main_queue(), ^{\n        NSString *directory', '    if (1) {\n        NSString *directory',
                                'the install is not queued')
        if check_launch_order(moved, shortcuts):
            sys.exit('FAIL: the launch order check does not notice an install that is not queued')
        print('PASS: launch order (after OgreKit, before the shortcuts are read)')
        probe = build(tmp, copy_sources(tmp))
        result = run(probe, 'behavior')
        print(result.stdout + result.stderr, end='')
        if result.returncode:
            sys.exit('FAIL: multiple replacement')
        for language in LANGUAGES:
            images = args.image if args.image and (args.image_all_languages or language in ('en', 'de', 'ja')) else None
            result = run(probe, 'layout', language, images)
            print(result.stdout + result.stderr, end='')
            if result.returncode:
                sys.exit(f'FAIL: the window in {language}')
        if args.image:
            print(f'images in {args.image}')
        if args.mutations:
            for name, (file, old, new) in MUTATIONS.items():
                with tempfile.TemporaryDirectory(prefix='texshop-multiple-replace-mutation-') as mtmp:
                    mtmp = Path(mtmp)
                    sources = copy_sources(mtmp)
                    (sources / file).write_text(replace_counted((sources / file).read_text(), old, new, name))
                    mprobe = build(mtmp, sources)
                    results = [run(mprobe, 'behavior'), run(mprobe, 'layout')]
                    if not detected(name, results):
                        sys.exit(f'FAIL: mutation {name!r} was not detected')
                    print(f'PASS: detected mutation {name!r}: {first_failure(results)}')
    print('PASS: multiple replacement')


if __name__ == '__main__':
    main()
