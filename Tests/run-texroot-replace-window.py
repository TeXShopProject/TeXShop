#!/usr/bin/env python3
"""Replace All of the window "Find in TeX Sources with the Same Root File" (Tests/TeXRootReplaceWindow.m, Issue #45 spec §2.5, §2.9): check 1
and the confirmation sheet, check 2, the backup, the files on the disk, the open documents a part at a time with one
Undo, stopping, the report and its buttons, the controls while it runs, the guard TSDocument asks, and Show All Lines
(the whole lines of an item as Replace All leaves them in the file). Nothing is displayed; the defaults stay in memory.

The main thread: Replace All in a 10 MB open document with about 78,000 matches, stopping it half way, and a 2 MB
insertion, without the main thread stopping for 100 ms or more (spec §2.9).
Every language: the strings of the sheets and the status are found, with the numbers put in (plurals by .stringsdict).
--mutations breaks one rule at a time in a copy of the sources and checks that the test notices (in parallel);
--mutation NAME does only that one."""
from pathlib import Path
import argparse
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, str(Path(__file__).resolve().parent))
from source_tree import include_args, advanced_find_syntax_sources

root = Path(__file__).resolve().parents[1]
LANGUAGES = ['en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN']
DOCUMENT = ['TSTeXRootProject.m', 'TSRootFileResolver.m', 'TSSourceMagicComments.m']


MUTATIONS = {
    'Cancel is the default button': ('TSTeXRootSearchWindowController+Replace.m', '    replace.keyEquivalent = @"\\r";\n    NSButton *cancel = [alert addButtonWithTitle:TSLocalized(@"AdvancedFind.Cancel", @"Cancel")];\n    cancel.keyEquivalent = @"\\e";\n', '    replace.keyEquivalent = @"";\n    NSButton *cancel = [alert addButtonWithTitle:TSLocalized(@"AdvancedFind.Cancel", @"Cancel")];\n    cancel.keyEquivalent = @"\\r";\n'),
    # Removing the line alone changes nothing: AppKit gives Escape to a button with its own (localized) title of Cancel.
    'Escape does not press Cancel': ('TSTeXRootSearchWindowController+Replace.m', '    cancel.keyEquivalent = @"\\e";\n', '    cancel.keyEquivalent = @"";\n'),
    'Replace is red': ('TSTeXRootSearchWindowController+Replace.m', '    replace.keyEquivalent = @"\\r";\n', '    replace.keyEquivalent = @"\\r";\n    replace.hasDestructiveAction = YES;\n'),
    'Cancel comes first as before': ('TSTeXRootSearchWindowController+Replace.m', '    NSButton *replace = [alert addButtonWithTitle:TSLocalized(@"TeXRootSearch.Confirm.Replace", @"Replace")];\n    replace.keyEquivalent = @"\\r";\n    NSButton *cancel = [alert addButtonWithTitle:TSLocalized(@"AdvancedFind.Cancel", @"Cancel")];\n    cancel.keyEquivalent = @"\\e";\n', '    NSButton *cancel = [alert addButtonWithTitle:TSLocalized(@"AdvancedFind.Cancel", @"Cancel")];\n    cancel.keyEquivalent = @"\\e";\n    NSButton *replace = [alert addButtonWithTitle:TSLocalized(@"TeXRootSearch.Confirm.Replace", @"Replace")];\n    replace.keyEquivalent = @"\\r";\n'),
    'the second button replaces': ('TSTeXRootSearchWindowController+Replace.m', '        if (response != NSAlertFirstButtonReturn || approval.request', '        if (response != NSAlertSecondButtonReturn || approval.request'),
    'any answer but Cancel replaces': ('TSTeXRootSearchWindowController+Replace.m', '        if (response != NSAlertFirstButtonReturn || approval.request', '        if (response == NSAlertSecondButtonReturn || approval.request'),
    'check 1 is skipped': ('TSTeXRootSearchWindowController+Replace.m', '            if (changed.count) {\n                [controller showChangedFiles:changed];', '            if (NO) {\n                [controller showChangedFiles:changed];'),
    'check 2 is skipped': ('TSTeXRootReplaceRun.m', '            if (changed.count) {\n                self.report.changedFiles = changed;', '            if (NO) {\n                self.report.changedFiles = changed;'),
    'a file added is not seen': ('TSTeXRootReplaceRun.m', '            [changed addObject:file.relativePath];\n    return changed.array;', '            ;\n    return changed.array;'),
    'an edited open document is not seen': ('TSTeXRootReplaceRun.m', 'same = file.isOpen && [file.text isEqualToString:then.text];', 'same = file.isOpen;'),
    'the open documents stay editable': ('TSTeXRootReplaceRun.m', '                    view.editable = NO;\n                    [self.lockedViews addObject:view];', '                    [self.lockedViews addObject:view];'),
    'Stop does not take back': ('TSTeXRootDocumentApplier.m', '    if (self.stopRequested && !self.takingBack) {', '    if (NO) {'),
    'no Undo is registered': ('TSTeXRootDocumentApplier.m', '    TSRegisterChanges(undo, view, back, self.replacements, self.actionName);\n', ''),
    'a change by something else is not seen': ('TSTeXRootDocumentApplier.m', '    if (self.changedUnexpectedly || !view || !storage || view.textStorage != storage) {', '    if (!view || !storage || view.textStorage != storage) {'),
    'the guard is not told': ('TSTeXRootDocumentApplier.m', '    [TSTeXRootReplaceGuard addApplier:self];\n', ''),
    'the report is not shown': ('TSTeXRootSearchWindowController+Replace.m', '                [controller showReport:report title:report.allApplied ? message : nil];\n', '                ;\n'),
    'no backup': ('TSTeXRootSearchWindowController+Replace.m', '    if (self.backupBox.state == NSControlStateValueOn)\n        run.backupFolder', '    if (NO)\n        run.backupFolder'),
    'the items off are forgotten': ('TSTeXRootSearchWindowController+Replace.m', '            rangesOff[path] = [TSTeXRootReplaceMapping ranges:off afterReplacements:record.file.replacements];\n', ''),
    'Escape in check 1 is ignored': ('TSTeXRootSearchWindowController+Replace.m', '    TSReplaceRequest++;\n    self.replacing = NO;', '    self.replacing = NO;'),
    'the controls stay enabled': ('TSTeXRootSearchWindowController+Replace.m', '    BOOL free = !self.replacing && self.model != nil;', '    BOOL free = self.model != nil;'),
    'the window closes meanwhile': ('TSTeXRootSearchWindowController.m', '    if (!self.replacing)\n        return YES;\n    NSBeep();', '    return YES;\n    NSBeep();'),
    'a failed file does not stop the rest': ('TSTeXRootReplaceRun.m', '                failed = YES;\n                break;\n            }\n            if (written)', '                failed = YES;\n            }\n            if (written)'),
    'the original text is not offered': ('TSTeXRootSearchWindowController+Replace.m', '    if (partlyFiles.count && self.openTextHandler) {', '    if (NO) {'),
    'parts of any size': ('TSTeXRootDocumentApplier.m', '    _maximumReplacements = 1000;\n    _maximumCharacters = 50000;', '    _maximumReplacements = 100000000;\n    _maximumCharacters = 100000000;', 'main-thread'),
    'a long string in one insert': ('TSTeXRootDocumentApplier.m', '        if (take > self.maximumCharacters) {', '        if (NO) {', 'main-thread'),
    'Quit is answered between two documents': ('TSTeXRootDocumentApplier.m', '+ (void)runWaitingBlocks\n{\n    if (TSAppliers.count || TSRunning || !TSWaitingForNotApplying.count)\n        return;\n    dispatch_async(dispatch_get_main_queue(), ^{\n        if (TSAppliers.count || TSRunning)\n            return; // waits for the next end\n        NSArray<dispatch_block_t> *waiting = TSWaitingForNotApplying;\n        TSWaitingForNotApplying = nil;\n        for (dispatch_block_t block in waiting)\n            block();\n    });\n}\n\n', '+ (void)runWaitingBlocks\n{\n    if (TSAppliers.count || !TSWaitingForNotApplying.count)\n        return;\n    NSArray<dispatch_block_t> *waiting = TSWaitingForNotApplying;\n    TSWaitingForNotApplying = nil;\n    dispatch_async(dispatch_get_main_queue(), ^{\n        for (dispatch_block_t block in waiting)\n            block();\n    });\n}\n\n'),
    'Stop in check 2 does not cancel the collection': ('TSTeXRootReplaceRun.m', '        [collector cancel];\n        [self markRestFrom:0 reason:TSTeXRootReplaceReasonStopped];', '        [self markRestFrom:0 reason:TSTeXRootReplaceReasonStopped];'),
    'Stop in check 1 does not cancel the collection': ('TSTeXRootSearchWindowController+Replace.m', '    [self.checkCollector cancel];\n', ''),
    'Stop in check 2 waits for it': ('TSTeXRootReplaceRun.m', '    TSTeXRootProjectCollector *collector = self.checkCollector;\n    if (collector) {', '    TSTeXRootProjectCollector *collector = self.checkCollector;\n    if (NO) {'),
    'a backup in UTF-8 is not told when all is replaced': ('TSTeXRootSearchWindowController+Replace.m', '            if (!report.allApplied || report.backupNotes.count)', '            if (!report.allApplied)'),
    # "the confirmation says the panel's Replace" is gone: since each command has one name in each language (11-24),
    # TeXRootSearch.Confirm.Replace and AdvancedFind.Replace are the same text everywhere, so the mutation changed nothing.
    'every file is guarded from typesetting': ('TSTeXRootDocumentApplier.m', '    return [TSProjectPaths containsObject:path];', '    return YES;'),
    'the backup is made on the main thread': ('TSTeXRootReplaceRun.m', '    dispatch_async(self.queue, ^{\n        NSError *error = nil;', '    ((void (^)(dispatch_queue_t, dispatch_block_t))^(dispatch_queue_t q, dispatch_block_t b) { b(); })(self.queue, ^{\n        NSError *error = nil;'),
    'a document opened again is replaced in': ('TSTeXRootReplaceRun.m', '    if (!approved || view.textStorage != approved)\n        view = nil;\n', ''),
    'the text storage approved is not kept': ('TSTeXRootSearchWindowController+Replace.m', '    run.approvedTextStorages = approval.storages;\n', ''),
    'the whole change shows the item alone': ('TSTeXRootSearchResultsList.m', '    if (isIncluded && mode == TSTeXRootSearchModeReplace && index != NSNotFound) {', '    if (NO) {'),
    'the whole change replaces the matches off': ('TSTeXRootSearchResultsList.m', '            return isIncluded(each, file);', '            return YES;'),
    'the whole change leaves out a joined line': ('TSTeXRootSearch.m', '        if (NSMaxRange(items[last].range) == end && end > contentsEnd && end < text.length)', '        if (NO)'),
    'the whole change starts inside a CRLF': ('TSTeXRootSearch.m', "        if (before == '\\r' && firstCharacter == '\\n') {", '        if (NO) {'),
    'the whole change leaves out the empty match at the end': ('TSTeXRootSearch.m', ' || (end == text.length && NSMaxRange(items[last].range) == end)', ''),
    'a document whose file was locked meanwhile is replaced in': ('TSTeXRootReplaceRun.m', '    if (saveURL && ![TSTeXRootProjectCollector canWriteFileAtURL:(NSURL *)saveURL]) {', '    if (NO) {'),
    'the URL the document saves to is not asked': ('TSTeXRootReplaceRun.m', '(self.documentURLForFile(file) ?: file.file.url)', 'file.file.url'),
    'a saved open document gets the identity of its new file': ('TSTeXRootProject.m', '        if (given && identifier && ![given isEqual:identifier]) {', '        if (NO) {'),
    'a kept identity that a file on the disk has is kept': ('TSTeXRootProject.m', '    [self dropKeptIdentitiesOfOtherFilesIn:project.files];\n', ''),
    'the identities found are not told': ('TSTeXRootProject.m', '            TSOpenTextsTaken = serial;\n            handler();\n', '            TSOpenTextsTaken = serial;\n'),
    'a document of a name not listed keeps the identity of that name': ('TSTeXRootProject.m', '        while (file && ![listed containsObject:file])\n            file = [_listedInstead objectForKey:file];\n', ''),
    'another name of the same file is listed for the document': ('TSTeXRootProject.m', '            BOOL first = file.isOpen != same.isOpen ? file.isOpen\n', '            BOOL first = NO ? file.isOpen\n'),
    'a root saved while collecting is not collected again': ('TSTeXRootProject.m', '        if (now == nil || [now isEqual:rootIdentifier])\n            return project;\n', '        return project;\n'),
    'a file on the disk is not asked again whether it belongs': ('TSTeXRootReplaceRun.m', '            if (checked && ![checked stillHasFile:file.file text:file.originalText]) {', '            if (NO) {'),
    'an open document is not asked again whether it belongs': ('TSTeXRootReplaceRun.m', '    if (checked && ![checked stillHasFile:file.file specifier:[self.specifiers objectForKey:file]]) {\n        NSError', '    if (NO) {\n        NSError'),
    'the root an open document names is read on the main thread': ('TSTeXRootReplaceRun.m', '    if (checked && ![checked stillHasFile:file.file specifier:[self.specifiers objectForKey:file]]) {', '    if (checked && ![checked stillHasFile:file.file text:file.originalText]) {'),
    'a root moved away is not noticed': ('TSTeXRootProject.m', '    if (root == nil)\n        return NO;   // the root is no longer at its path\n', '    if (root == nil)\n        root = (id<NSObject, NSCopying>)NSNull.null;\n'),
    'the file the root is now is not asked': ('TSTeXRootProject.m', '    return specifier != nil && TSTeXRootSpecifierNamesRoot(specifier, file.url, self.rootURL, root, self.jobNameToken);', '    return YES;'),
    'an older collection takes its identities': ('TSTeXRootProject.m', '            if (serial < TSOpenTextsTaken)\n                return;', '            if (NO)\n                return;'),
    'a cancelled collection takes its identities': ('TSTeXRootProject.m', '    if (handler && project && !self.cancelled) {', '    if (handler) {'),
    'a document made read-only is replaced in': ('TSTeXRootReplaceRun.m', '        if (!main.isEditable)\n            [self.notEditable addObject:', '        if (NO)\n            [self.notEditable addObject:'),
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
        for table in ['AdvancedFind.strings', 'AdvancedFindEngine.strings', 'MultipleReplaceSamples.strings', 'AdvancedFind.stringsdict']:
            if (root / 'Resources/Interfaces' / f'{language}.lproj' / table).exists():
                shutil.copy(root / 'Resources/Interfaces' / f'{language}.lproj' / table, resources / f'{language}.lproj' / table)
    localizations = ''.join(f'<string>{l}</string>' for l in LANGUAGES)
    (app / 'Contents/Info.plist').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.texshop.test.TeXRootReplaceWindow</string>
<key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array>{localizations}</array></dict></plist>''')
    probe = app / 'Contents/MacOS/probe'
    compiled = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-mmacosx-version-min=14.6', '-Wall', '-Wno-unused-parameter',
                               '-Wno-deprecated-declarations', '-I', str(sources), *include_args(root), '-I', str(root / 'Tests'),
                               '-framework', 'Cocoa', str(root / 'Tests/TeXRootReplaceWindow.m'), *map(str, sorted(sources.glob('*.m'))),
                               *(str(path) for path in advanced_find_syntax_sources(root) if not (sources / path.name).exists()),
                               '-o', str(probe)], capture_output=True, text=True)
    if compiled.returncode:
        return None, compiled.stderr
    return probe, ''


def run(probe, mode, language='en', images=None, timeout=600):
    command = [str(probe), mode, *([str(images)] if images else []), '-AppleLanguages', f'({language})']
    return subprocess.run(command, capture_output=True, text=True, timeout=timeout)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mutations', action='store_true')
    parser.add_argument('--mutation', action='append', help='only this mutation (may be repeated)')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='texshop-texroot-replace-window-') as tmp:
        tmp = Path(tmp)
        probe, errors = build(tmp, copy_sources(tmp))
        if not probe:
            print(errors)
            return 1
        failed = False
        for mode, languages in [('behavior', ['en']), ('main-thread', ['en']), ('language', LANGUAGES)]:
            for language in languages:
                result = run(probe, mode, language)
                out = '\n'.join(line for line in (result.stdout + result.stderr).splitlines() if 'sandbox_extension' not in line)
                print(out)
                if result.returncode != 0:
                    print(f'FAIL {mode} ({language}): exit {result.returncode}')
                failed |= result.returncode != 0
        if failed:
            print('FAIL: Replace All in the TeX sources of a root')
            return 1
        if args.mutations or args.mutation:
            def check(name):
                file, old, new, *modes = MUTATIONS[name]
                with tempfile.TemporaryDirectory(prefix='texshop-texroot-replace-window-mutation-') as mtmp:
                    mtmp = Path(mtmp)
                    sources = copy_sources(mtmp)
                    text = (sources / file).read_text(encoding='utf-8')
                    if text.count(old) != 1:
                        return name, f'the text to break is found {text.count(old)} times'
                    (sources / file).write_text(text.replace(old, new), encoding='utf-8')
                    mprobe, errors = build(mtmp, sources)
                    if not mprobe:
                        return name, f'does not compile:\n{errors}'
                    caught = False
                    for mode in (modes or ['behavior']):
                        try:
                            caught |= run(mprobe, mode, 'ja' if mode == 'language' else 'en', timeout=300).returncode != 0
                        except subprocess.TimeoutExpired:
                            caught = True  # a sheet answered wrongly leaves the test waiting: noticed too
                    return name, 'caught' if caught else 'SURVIVED'
            names = args.mutation or list(MUTATIONS)
            unknown = [name for name in names if name not in MUTATIONS]
            if unknown:
                print(f'no such mutation: {unknown}')
                return 1
            # In parallel; the main-thread ones alone afterwards, as they measure pauses.
            timed = [name for name in names if 'main-thread' in MUTATIONS[name][3:]]
            with ThreadPoolExecutor(max_workers=8) as pool:
                outcomes = list(pool.map(check, [name for name in names if name not in timed]))
            outcomes += [check(name) for name in timed]
            survived = []
            for name, outcome in outcomes:
                print(f'{outcome}: {name}' if outcome in ('caught', 'SURVIVED') else f'mutation {name!r}: {outcome}')
                if outcome != 'caught':
                    survived.append(name)
            if survived:
                print(f'{len(survived)} mutations survived or could not be made')
                return 1
            print(f'PASS: all {len(names)} mutations caught')
        print('PASS: Replace All in the TeX sources of a root')
    return 0


if __name__ == '__main__':
    sys.exit(main())
