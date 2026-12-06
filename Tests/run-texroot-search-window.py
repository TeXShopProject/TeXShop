#!/usr/bin/env python3
"""The window of the TeX sources of a root (Tests/TeXRootSearchWindow.m, Issue #45 spec §2.7): the model of the
window (collecting, generations and the pause, results dropped when late, stopping, files and items on and off, open
documents and their edits, the limit, a multiple replacement set), the window itself (modes, the strings shared with
the panel, the status, Replace All, the question mark, the files not read, Escape), the tree and the list (three
states, checks, highlights, Space and Return, what VoiceOver reads), the entry rules and the items of the panel and of
the Multiple Replace window, and the key kept on the list while a file chosen there with a click opens, its windows put just behind the list. Nothing is displayed; the defaults stay in memory.

Every language: the strings are found and the line that says what is searched is never cut.
The main thread: a 10 MB open document with 100,000 matches is listed, searched again and an item turned off without
the main thread stopping for 100 ms or more (spec §2.9).

--image DIR writes the window in its three modes and the question mark's popover, light and dark, in English and
Japanese. --mutations breaks one rule at a time in a copy of the sources and checks that the test notices (--mutation NAME,
which can be given more than once, breaks only those)."""
from pathlib import Path
import argparse
import shutil
import subprocess
import sys
import tempfile
sys.path.insert(0, str(Path(__file__).resolve().parent))
from source_tree import include_args, advanced_find_syntax_sources

root = Path(__file__).resolve().parents[1]
LANGUAGES = ['en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN']
DOCUMENT = ['TSTeXRootProject.m', 'TSRootFileResolver.m', 'TSSourceMagicComments.m']

MUTATIONS = {
    'a change does not move the generation': ('TSTeXRootSearchModel.m', '    [self userChanged];\n    self.generation++;\n    [self.excludedItems removeAllObjects];',
                                              '    [self userChanged];\n    [self.excludedItems removeAllObjects];'),
    'a late result is taken': ('TSTeXRootSearchModel.m', 'return model && model.token == token && !token.cancelled;', 'return model != nil;'),
    'the pause is skipped': ('TSTeXRootSearchModel.m', '    self.environment.performAfterDelay(self.pause, ^{', '    ((void (^)(NSTimeInterval, dispatch_block_t))^(NSTimeInterval d, dispatch_block_t b) { b(); })(self.pause, ^{'),
    'a file turned on searches every file': ('TSTeXRootSearchModel.m', '    if (included) {\n        [self computeFiles:changedFiles];', '    if (included) {\n        [self computeFiles:nil];'),
    'items stay off after new conditions': ('TSTeXRootSearchModel.m', '    self.generation++;\n    [self.excludedItems removeAllObjects];', '    self.generation++;'),
    'an edit searches every file': ('TSTeXRootSearchModel.m', '        BOOL full = model.fullSearchPending || model.reachedLimit;', '        BOOL full = YES;'),
    'stopping keeps the list': ('TSTeXRootSearchModel.m', '    self.requestNumber++;\n    [self.fileResults removeAllObjects];\n    self.reachedLimit = NO;\n    self.stopped = YES;',
                                '    self.requestNumber++;\n    self.reachedLimit = NO;\n    self.stopped = YES;'),
    'Replace All with the limit reached': ('TSTeXRootSearchModel.m', '        && !self.reachedLimit && !self.stopped', '        && !self.stopped'),
    'search-only items can be replaced': ('TSTeXRootSearchModel.m', '    if (self.mode == TSTeXRootSearchModeFind || file.searchOnlyReason != TSTeXRootSearchOnlyReasonNone)\n        return NO;',
                                          '    if (self.mode == TSTeXRootSearchModeFind)\n        return NO;'),
    'the panel\'s strings do not reach the window': ('TSTeXRootSearchWindowController.m', 'setMode:mode findString:settings.findString replaceString:', 'setMode:mode findString:@"" replaceString:'),
    'a mixed folder turns off': ('TSTeXRootSearchFileTree.m', '    [self setNodes:@[node] on:[self stateOfNode:node] != NSControlStateValueOn];\n}\n\n- (NSControlStateValue)stateOfRow',
                                 '    [self setNodes:@[node] on:[self stateOfNode:node] == NSControlStateValueOff];\n}\n\n- (NSControlStateValue)stateOfRow'),
    'the match is not marked': ('TSTeXRootSearchResultsList.m', '[shown addAttribute:NSBackgroundColorAttributeName value:background range:highlight];',
                                '[shown addAttribute:NSBackgroundColorAttributeName value:background range:NSMakeRange(0, 0)];'),
    'Escape does not stop': ('TSTeXRootSearchWindowController.m', '    else if (self.model.activity != TSTeXRootSearchActivityIdle)\n        [self.model stop];\n}', '}'),
    'the %SourceDoc sentence always': ('TSTeXRootSearchWindowController.m', '    if (self.mentionsSourceDoc)\n        rule =', '    if (YES)\n        rule ='),
    'Return does not press Replace All ▾': ('TSMultipleReplaceWindowController.m', '        [self sendAction:self.action to:self.target];\n        return YES;', '        return NO;'),
    'a document closed since collecting is kept': ('TSTeXRootSearchModel.m', '    if (self.project && ![self collectedDocumentsStand]) {', '    if (NO) {'),
    'choosing an item reads on the main thread': ('TSTeXRootEntryRules.m', '    dispatch_async(self.queue, ^{\n        NSURL *root = nil;', '    dispatch_async(dispatch_get_main_queue(), ^{\n        NSURL *root = nil;'),
    'a long item hides how many lines it has more': ('TSTeXRootSearchResultsList.m', 'NSString *rest = [NSString stringWithFormat:TSLocalized(@"TeXRootSearch.MoreLines", @"⋯ %lu more lines"), (unsigned long)more];', 'NSString *rest = @"⋯";'),
    'the whole change is cut too': ('TSTeXRootSearchResultsList.m', 'NSMutableAttributedString *whole = [[NSMutableAttributedString alloc] initWithString:text attributes:base];',
                                    'NSMutableAttributedString *whole = [[NSMutableAttributedString alloc] initWithString:[text substringToIndex:MIN(text.length, (NSUInteger)60)] attributes:base];'),
    '21 lines are cut': ('TSTeXRootSearchResultsList.m', '    if (more >= 2) {', '    if (more >= 1) {'),
    'the collector is prepared on the main thread': ('TSTeXRootSearchModel.m', '    dispatch_async(self.queue, ^{\n        if (prepare)\n            prepare(collector);', '    if (prepare)\n        prepare(collector);\n    dispatch_async(self.queue, ^{', 'main-thread'),
    'the whole change is laid out all at once': ('TSTeXRootSearchResultsList.m', 'view.layoutManager.allowsNonContiguousLayout = YES;', 'view.layoutManager.allowsNonContiguousLayout = NO;', 'main-thread'),
    'a whole change of the list before is shown': ('TSTeXRootSearchResultsList.m', 'if (!list || list.wholeRequest != request || list.model.generation != generation || [list objectAtRow:row] != item)', 'if (!list)'),
    'a double click does not end the keeping of the key': ('TSTeXRootSearchKeyKeeper.m', '    if (front)\n        [self stopKeeping];\n', ''),
    'the key is kept for good': ('TSTeXRootSearchKeyKeeper.m', 'return [kept.deadline compare:now] != NSOrderedDescending;', 'return NO;'),
    'a click in another window does not end the keeping': ('TSTeXRootSearchKeyKeeper.m', '    if (window && window == self.listWindow)\n        return;', '    return;'),
    'an overtaken choice is kept': ('TSTeXRootSearchKeyKeeper.m', '    if (choice <= self.endedChoice)\n        return;\n', ''),
    'a menu command that leaves the key elsewhere is undone': ('TSTeXRootSearchKeyKeeper.m', '    if (key && key != self.listWindow)\n        [self stopKeeping];', '    (void)key;'),
    'Command-` is undone': ('TSTeXRootSearchKeyKeeper.m', '    if (keyCode == 50 && (flags & NSEventModifierFlagCommand))\n        [self stopKeeping];', '    (void)keyCode;'),
    'the window is judged before AppKit has finished': ('TSTeXRootSearchKeyKeeper.m', '    if (!self.keeping)\n        return;\n    // Decided', '    if (![self keepsWindow:window])\n        return;\n    // Decided'),
    'the opened windows are left in front of the list': ('TSTeXRootSearchKeyKeeper.m', '        [self windowDidBecomeKey:key];\n    [self keepWindowsBehindList];\n', '        [self windowDidBecomeKey:key];\n'),
    'the opened windows change their order behind the list': ('TSTeXRootSearchKeyKeeper.m', 'for (NSWindow *window in inFront.reverseObjectEnumerator)', 'for (NSWindow *window in inFront)'),
    'the windows behind the list are moved too': ('TSTeXRootSearchKeyKeeper.m', '            listFound = YES;\n            break;', '            listFound = YES;\n            continue;'),
    'the windows go behind a list not on screen': ('TSTeXRootSearchKeyKeeper.m', '    if (!list || !self.keeping || !self.listWindowIsShown(list))', '    if (!list || !self.keeping)'),
    'a window given the key back stays in front': ('TSTeXRootSearchKeyKeeper.m', '        keeper.giveKeyBack(list);\n        [keeper keepWindowsBehindList];', '        keeper.giveKeyBack(list);'),
    'a window ordered front with no notification stays in front': ('TSTeXRootSearchKeyKeeper.m', '    [self keepWindowsBehindList];\n    [self startOrderTimer];\n', '    [self keepWindowsBehindList];\n'),
    'a document opened later into the tabs is not the file\'s': ('TSTeXRootSearchKeyKeeper.m', '                    tabbed = YES;', '                    tabbed = NO;'),
    'every document opened later is the file\'s': ('TSTeXRootSearchKeyKeeper.m', '            if (tabbed || root) {', '            if (YES) {'),
    'the root a later document opened is not the file\'s': ('TSTeXRootSearchKeyKeeper.m', '                    root = YES;', '                    root = NO;'),
    'the documents opened later are looked at once': ('TSTeXRootSearchKeyKeeper.m', '                [rest removeObject:document];\n                added = YES;', '                [rest removeObject:document];'),
    'Edit… does nothing with no set': ('TSTeXRootSearchWindowController.m', '    if (self.editSetHandler)\n        self.editSetHandler(self.setName);',
                                        '    if (self.setName && self.editSetHandler)\n        self.editSetHandler(self.setName);'),
    'Edit… is gray with no set': ('TSTeXRootSearchWindowController+Replace.m', '    self.editSetButton.enabled = free;', '    self.editSetButton.enabled = free && self.setName != nil;'),
    'the empty set pop-up can be pressed': ('TSTeXRootSearchWindowController+Replace.m', 'self.setPopUp.enabled = free && self.setPopUp.numberOfItems > 0;', 'self.setPopUp.enabled = free;'),
    'the fields ignore the appearance': ('TSTeXRootSearchWindowController.m', '    if (context == TSTeXRootFieldAppearanceContext)\n        [self applyFieldStyle];',
                                         '    if (context == TSTeXRootFieldAppearanceContext)\n        ;'),
    'the boxes keep a dark appearance': ('TSTeXRootSearchWindowController.m', '    self.findBox.appearance = self.replaceBox.appearance = style.fieldAppearance;',
                                         '    if (style.fieldAppearance)\n        self.findBox.appearance = self.replaceBox.appearance = style.fieldAppearance;'),
    'the window\'s own appearance is not followed': ('TSTeXRootSearchWindowController.m',
                                                    '    [window addObserver:self forKeyPath:@"effectiveAppearance" options:0 context:TSTeXRootFieldAppearanceContext];\n', ''),
    'the rows chosen are lost when the list is made anew': ('TSTeXRootSearchResultsList.m', '    [self.tableView selectRowIndexes:[self itemRowsIn:rows] byExtendingSelection:NO];', '    [self.tableView deselectAll:nil];'),
    'the row chosen last is not chosen last again': ('TSTeXRootSearchResultsList.m',
                                                     '    if (lastRow >= 0 && [rows containsIndex:(NSUInteger)lastRow])\n        [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)lastRow] byExtendingSelection:YES];\n', ''),
    'the rows chosen are chosen again by their numbers': ('TSTeXRootSearchResultsList.m', '    TSTeXRootChosenRows *choice = self.pendingChoice ?: [self chosenRowsNow];\n    self.pendingChoice = nil;',
                                                          '    TSTeXRootChosenRows *choice = [[TSTeXRootChosenRows alloc] initWithFiles:@{} places:@{} lastFile:nil lastPlace:0 allChosen:NO];\n    self.pendingChoice = nil;\n    NSIndexSet *byNumbers = [self.tableView.selectedRowIndexes copy];\n    dispatch_async(dispatch_get_main_queue(), ^{ [self.tableView selectRowIndexes:byNumbers byExtendingSelection:NO]; });'),
    'every row chosen is lost when all were chosen': ('TSTeXRootSearchResultsList.m', '    if (allChosen && self.rowCount > 0)\n', '    if (NO)\n'),
    'the row chosen last is lost when all were chosen': ('TSTeXRootSearchResultsList.m', '            keep([self fileIndexOfRow:last], NSMakeRange(lastPlace, 1));', '            ;'),
    'items are taken for the same whatever they are': ('TSTeXRootSearchModel.m', '    if (item == other)\n        return YES;', '    if (YES)\n        return YES;'),
    'the same text keeps the rows chosen whatever the replacement': ('TSTeXRootSearchResultsList.m', ' && [replacement isEqualToString:otherReplacement];\n                *stop', ';\n                *stop'),
    'a match and a hunk of the same range are taken for the same': ('TSTeXRootSearchResultsList.m', 'same = NSEqualRanges(item.range, other.range) && item.lineNumber == other.lineNumber\n                       && NSEqualRanges(item.beforeHighlight, other.beforeHighlight) && ',
                                                                    'same = NSEqualRanges(item.range, other.range) && '),
    'the rows looked for later are not chosen': ('TSTeXRootSearchResultsList.m', '                if (found.count > 0)\n                    [table selectRowIndexes:found byExtendingSelection:YES];\n', '', 'main-thread'),
    'rows looked for later are chosen over rows chosen since': ('TSTeXRootSearchResultsList.m', ' || list.selectionChanges != changes)', ')', 'main-thread'),
    'every item chosen again is looked for on the main thread': ('TSTeXRootSearchResultsList.m', '    BOOL later = searched > TSChoosingAgainAtOnce;', '    BOOL later = NO;', 'main-thread'),
    'a single item chosen is taken for all the items': ('TSTeXRootSearchResultsList.m', '    BOOL allChosen = chosen.count > 1 && ', '    BOOL allChosen = chosen.count > 0 && '),
    'rows looked for later are chosen in a list made anew': ('TSTeXRootSearchResultsList.m', '                if (!list || list.listNumber != listNumber || list.selectionChanges != changes)', '                if (!list || list.selectionChanges != changes)', 'main-thread'),
    'rows still looked for are forgotten when the list is made anew': ('TSTeXRootSearchResultsList.m', '    TSTeXRootChosenRows *choice = self.pendingChoice ?: [self chosenRowsNow];', '    TSTeXRootChosenRows *choice = [self chosenRowsNow];', 'main-thread'),
    'a press on the row chosen is no choice': ('TSTeXRootSearchResultsList.m', '    if (row < 0 || [[self objectAtRow:row] isKindOfClass:[TSTeXRootSearchItem class]])\n        [self rowsChosenChanged];', '    (void)row;', 'main-thread'),
    'the table does not tell of a press': ('TSTeXRootSearchResultsList.m', '        self.pressHandler([self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]]);', '        ;', 'main-thread'),
    'a press below the rows is no choice': ('TSTeXRootSearchResultsList.m', '    if (row < 0 || [[self objectAtRow:row]', '    if ([[self objectAtRow:row]', 'main-thread'),
    'a drag held is no choice': ('TSTeXRootSearchResultsList.m', '- (void)tableViewSelectionIsChanging:(NSNotification *)notification\n{\n    [self rowsChosenChanged];', '- (void)tableViewSelectionIsChanging:(NSNotification *)notification\n{', 'main-thread'),
    'a press on a heading is a choice': ('TSTeXRootSearchResultsList.m', '    if (row < 0 || [[self objectAtRow:row] isKindOfClass:[TSTeXRootSearchItem class]])\n        [self rowsChosenChanged];', '    [self rowsChosenChanged];', 'main-thread'),
    'a heading can be chosen': ('TSTeXRootSearchResultsList.m', '    return items.count == 0 && proposed.count > 0 ? tableView.selectedRowIndexes : items;', '    return proposed;'),
    'a click on a heading chooses nothing': ('TSTeXRootSearchResultsList.m', '    return items.count == 0 && proposed.count > 0 ? tableView.selectedRowIndexes : items;', '    return items;'),
    'an item chosen is not found again in a changed file': ('TSTeXRootSearchResultsList.m', '            if ([TSTeXRootSearchModel isItem:item sameAsItem:after[candidate]]) {', '            if (NO) {'),
    'an open document of a file that cannot be written is replaced in': ('TSTeXRootEntryRules.m', '    if (![TSTeXRootProjectCollector canWriteFileAtURL:url])\n        return TSTeXRootSearchOnlyReasonNotWritable;\n', ''),
    'a file removed since it was opened cannot be written': ('TSTeXRootProject.m', '        return errno == ENOENT;', '        return NO;'),
    'a folder that cannot be entered is taken for a file removed': ('TSTeXRootProject.m', '        return errno == ENOENT;', '        return YES;'),
    'the path is tidied before it is asked': ('TSTeXRootProject.m', '    const char *name = path.fileSystemRepresentation;', '    const char *name = [NSURL fileURLWithPath:path].URLByResolvingSymlinksInPath.path.fileSystemRepresentation;'),
    'the permissions are not asked': ('TSTeXRootProject.m', '    return access(name, W_OK) == 0;', '    return YES;'),
    '.TEX counts as .tex': ('TSTeXRootEntryRules.m', 'return [url.pathExtension isEqualToString:@"tex"];', 'return [url.pathExtension.lowercaseString isEqualToString:@"tex"];'),
}


def copy_sources(tmp):
    sources = tmp / 'sources'
    sources.mkdir()
    for path in [*(root / 'Sources/Find').glob('*.[mh]'), *(root / 'Sources/Find/TeXRoot').glob('*.[mh]'),
                 *(root / 'Sources/Windows').glob('TSListBottomBar.[mh]')]:
        if path.name.startswith('TSTeXRootSearchEntry'):
            continue  # needs TSDocument; its rules are TSTeXRootEntryRules
        shutil.copy(path, sources / path.name)
    for name in DOCUMENT:
        shutil.copy(root / 'Sources/Document' / name, sources / name)
    return sources


def build(tmp, sources):
    app = tmp / 'Probe.app'
    resources = app / 'Contents/Resources'
    (app / 'Contents/MacOS').mkdir(parents=True)
    for language in LANGUAGES:
        (resources / f'{language}.lproj').mkdir(parents=True)
        for table in ['AdvancedFind.strings', 'AdvancedFindEngine.strings', 'MultipleReplaceSamples.strings']:
            shutil.copy(root / 'Resources/Interfaces' / f'{language}.lproj' / table, resources / f'{language}.lproj' / table)
    localizations = ''.join(f'<string>{l}</string>' for l in LANGUAGES)
    (app / 'Contents/Info.plist').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.texshop.test.TeXRootSearchWindow</string>
<key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array>{localizations}</array></dict></plist>''')
    probe = app / 'Contents/MacOS/probe'
    compiled = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-mmacosx-version-min=14.6', '-Wall', '-Wno-unused-parameter',
                               '-Wno-deprecated-declarations', '-I', str(sources), *include_args(root), '-I', str(root / 'Tests'),
                               '-framework', 'Cocoa', str(root / 'Tests/TeXRootSearchWindow.m'), *map(str, sorted(sources.glob('*.m'))),
                               *(str(path) for path in advanced_find_syntax_sources(root) if not (sources / path.name).exists()),
                               '-o', str(probe)], capture_output=True, text=True)
    if compiled.returncode:
        return None, compiled.stderr
    return probe, ''


def run(probe, mode, language='en', images=None):
    command = [str(probe), mode, *([str(images)] if images else []), '-AppleLanguages', f'({language})']
    return subprocess.run(command, capture_output=True, text=True, timeout=600)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--image', type=Path)
    parser.add_argument('--mutations', action='store_true')
    parser.add_argument('--mutation', action='append', default=[])
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='texshop-texroot-window-') as tmp:
        tmp = Path(tmp)
        probe, errors = build(tmp, copy_sources(tmp))
        if not probe:
            print(errors)
            return 1
        failed = False
        for mode, languages in [('behavior', ['en']), ('main-thread', ['en']), ('language', LANGUAGES)]:
            for language in languages:
                images = args.image if args.image and mode == 'behavior' else None
                result = run(probe, mode, language, images)
                out = '\n'.join(line for line in (result.stdout + result.stderr).splitlines() if 'sandbox_extension' not in line)
                print(out)
                failed |= result.returncode != 0
        if args.image:
            for language in ['ja']:
                result = run(probe, 'behavior', language, args.image)
                print('\n'.join(line for line in (result.stdout + result.stderr).splitlines() if 'sandbox_extension' not in line and 'FAIL' not in line))
            print(f'images in {args.image}')
        if failed:
            print('FAIL: the window of the TeX sources of a root')
            return 1
        if args.mutations or args.mutation:
            unknown = [name for name in args.mutation if name not in MUTATIONS]
            if unknown:
                print(f'unknown mutations: {unknown}')
                return 1
            chosen = {name: MUTATIONS[name] for name in (args.mutation or MUTATIONS)}
            survived = []
            for name, (file, old, new, *modes) in chosen.items():
                with tempfile.TemporaryDirectory(prefix='texshop-texroot-window-mutation-') as mtmp:
                    mtmp = Path(mtmp)
                    sources = copy_sources(mtmp)
                    text = (sources / file).read_text(encoding='utf-8')
                    if text.count(old) != 1:
                        print(f'mutation {name!r}: the text to break is found {text.count(old)} times')
                        return 1
                    (sources / file).write_text(text.replace(old, new), encoding='utf-8')
                    mprobe, errors = build(mtmp, sources)
                    if not mprobe:
                        print(f'mutation {name!r} does not compile:\n{errors}')
                        return 1
                    caught = any(run(mprobe, mode).returncode != 0 for mode in (modes or ['behavior']))
                    print(f"{'caught' if caught else 'SURVIVED'}: {name}")
                    if not caught:
                        survived.append(name)
            if survived:
                print(f'{len(survived)} mutations survived')
                return 1
            print(f'PASS: all {len(chosen)} mutations caught')
        print('PASS: the window of the TeX sources of a root')
    return 0


if __name__ == '__main__':
    sys.exit(main())
