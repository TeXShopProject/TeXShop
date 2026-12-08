#!/usr/bin/env python3
"""The Find All list of the Advanced Find panel (Tests/AdvancedFindResults.m): the matches with their lines,
text and group colors, Highlight All with the colors of the groups in the text, OgreKit's six edit cases and stale
rows, typing in TeXShop's text, live update and its scope, an 8 MB document, the list in the panel (growing, closing, jumping, quitting, closing the document), and the panel
with its list in all 12 languages. Nothing is displayed; the defaults stay in memory and the pasteboards are unique.

--image DIR writes the panel with its list, light and dark, in English and Japanese (--image-all-languages: in all 12).
--mutations breaks one rule at a time in a copy of the sources and checks that the test notices."""
from pathlib import Path
import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from source_tree import include_args, source_file, advanced_find_syntax_sources

root = Path(__file__).resolve().parents[1]
LANGUAGES = ['en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN']
NEW_FILES = ['TSAdvancedFindResults.h', 'TSAdvancedFindResults.m', 'TSAdvancedFindResultsView.h', 'TSAdvancedFindResultsView.m',
             'TSAdvancedFindPanelController+Results.m']
KEYS = ['FindAll', 'FindAllTip', 'Results.Close', 'Results.Count', 'Results.FindString', 'Results.Line', 'Results.LiveUpdate',
        'Results.CountStale', 'Results.Text']

MUTATIONS = {
    'a row takes the place of the last target': ('TSAdvancedFindTextView.m', '    TSChosenTextView = textView; // the last', '    TSLastTargetTextView = textView;\n    TSChosenTextView = textView; // the last'),
    'a row holds the panel after its window closes': ('TSAdvancedFindTextView.m', '    if (chosen && chosen.window == window)\n        TSChosenTextView = nil;\n', ''),
    'after a row, the panel goes to the main window': ('TSAdvancedFindTextView.m', '    if (chosen)\n        return chosen.window ? chosen : nil;\n', ''),
    'a task goes on when the window of its text closes': ('TSAdvancedFindTask.m', '- (void)targetWindowWillClose:(NSNotification *)notification\n{\n    [self cancel];\n}', '- (void)targetWindowWillClose:(NSNotification *)notification\n{\n}'),
    'the list stays with the window it was made in': ('TSAdvancedFindResultsView.m', "    if (!closing || closing != ([self shownTextView].window ?: self.documentWindow))", "    if (!closing || closing != (self.textView.window ?: self.documentWindow))"),
    'a row goes to a part of a split closed since': ('TSAdvancedFindResultsView.m', '    if (textView.window)\n        return textView;\n', '    if (textView)\n        return textView;\n'),
    'a row does not open the folded source': ('TSAdvancedFindResultsView.m', '        [revealing revealSideOfView:textView];\n', ''),
    'a row is replaced without the groups it was listed with': ('TSAdvancedFindController.m', '[self keepMatch:item.foundRanges previousEnd:', '[self keepMatch:[item.foundRanges subarrayWithRange:NSMakeRange(0, 1)] previousEnd:'),
    'a row leaves the target of the panel as it was': ('TSAdvancedFindPanelController.m', '        [TSAdvancedFindController noteChosenTextView:textView];\n', ''),
    'a row of an older search is taken as a match': ('TSAdvancedFindController.m', '|| !find || ![TSMatchKey(results.pattern, results.lineEnding) isEqualToString:TSMatchCacheKey(find)]', '|| !find'),
    'a row does not select its match for Replace': ('TSAdvancedFindResultsView.m', '    if (results && self.matchShownHandler)\n', '    if (NO)\n'),
    'Find All notes nothing in the recent searches (#94)': ('TSAdvancedFindController+Tasks.m', '    [self.settings noteFindString];\n    NSString *findString', '    NSString *findString'),

    'the list does not follow edits': ('TSAdvancedFindResults.m',
        '    [self followEditFrom:edited.location to:(NSUInteger)((NSInteger)b2 - storage.changeInLength) newEnd:b2];\n', ''),
    'edits are taken after processing (the widened range)': ('TSAdvancedFindResults.m',
        'name:NSTextStorageWillProcessEditingNotification object:storage];', 'name:NSTextStorageDidProcessEditingNotification object:storage];'),
    'an edit inside a match leaves it fresh': ('TSAdvancedFindResults.m', '            item.stale = YES;\n', ''),
    'stale rows keep their colors': ('TSAdvancedFindResults.m', '    if (item.isStale) {\n        // An edit touched', '    if (NO) {\n        // An edit touched'),
    'groups are not colored': ('TSAdvancedFindResults.m', 'for (NSUInteger k = 1; k < item.foundRanges.count && groupColors.count > 0; k++)',
                               'for (NSUInteger k = 1; k < 1 && groupColors.count > 0; k++)'),
    'more text before the match': ('TSAdvancedFindResults.m', 'TSBeforeLength = 30,', 'TSBeforeLength = 40,'),
    'line numbers from zero': ('TSAdvancedFindResults.m', '    return low;\n}', '    return low - 1;\n}'),
    'CRLF counts as two lines': ('TSAdvancedFindResults.m', '[string getLineStart:NULL end:&end contentsEnd:&contentsEnd forRange:NSMakeRange(index, 0)];',
                                 '[string getLineStart:NULL end:&end contentsEnd:&contentsEnd forRange:NSMakeRange(index, 0)]; if (end > index + 1 && [string characterAtIndex:end - 1] == 10 && [string characterAtIndex:end - 2] == 13) end--;'),
    'the scope loses an edit at its start': ('TSAdvancedFindResults.m', 'if (!TSAdjustRange(&range, a, b, b2) && c <= a && b <= d)', 'if (NO && !TSAdjustRange(&range, a, b, b2))'),
    'live update searches without an edit': ('TSAdvancedFindResults.m', '    if (self.editedSinceSearch)\n        [self update];', '    if (YES)\n        [self update];'),
    'turning live update off leaves a waiting search': ('TSAdvancedFindResults.m',
        '    if (!updatesLive) {\n        // Turned off, the list stays as it is: no search waiting for its delay, nor one already running, changes it.\n        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(update) object:nil];\n',
        '    if (!updatesLive) {\n        // Turned off, the list stays as it is: no search waiting for its delay, nor one already running, changes it.\n'),
    'turning live update off leaves a running search': ('TSAdvancedFindResults.m', '        self.searchGeneration++;\n        return;\n', '        return;\n'),
    'an overtaken search is kept': ('TSAdvancedFindResults.m', '|| results.editCount != edits)', ')'),
    'Find All is not allowed in a read-only text view': ('TSAdvancedFindController.m',
        '        case TSAdvancedFindActionHighlight:\n        case TSAdvancedFindActionFindAll:\n', '        case TSAdvancedFindActionHighlight:\n'),
    'Find All highlights': ('TSAdvancedFindController+Tasks.m', '        if (self.findAllHandler)\n            self.findAllHandler(results, textView);',
                            '        [TSAdvancedFindHighlights highlightsForTextStorage:storage].ranges = results.currentRanges;\n        if (self.findAllHandler)\n            self.findAllHandler(results, textView);'),
    'Find All lists nothing found': ('TSAdvancedFindController+Tasks.m', '        if (items.count == 0) {\n            self.beepHandler();', '        if (NO) {\n            self.beepHandler();'),
    'Find All closes the panel when it is done': ('TSAdvancedFindPanelController+Actions.m', ' && action != TSAdvancedFindActionFindAll)', ')'),
    'the Find All button greys with Highlight All': ('TSAdvancedFindPanelController+Actions.m',
        'actions[] = {TSAdvancedFindActionFindAll,', 'actions[] = {TSAdvancedFindActionReplaceAll,'),
    'the fields take the list\'s room': ('TSAdvancedFindPanelController+Results.m', '        self.fieldHeightWhileListing.active = YES;\n', ''),
    'quitting keeps the list': ('TSAdvancedFindPanelController+Results.m', '    if (self.resultsView.hidden)\n        return;\n    [self.resultsView clear];',
                                '    return;\n    [self.resultsView clear];'),
    'closing any window closes the list': ('TSAdvancedFindResultsView.m', 'if (!closing || closing != ([self shownTextView].window ?: self.documentWindow))', 'if (!closing)'),
    'closing the document leaves the list': ('TSAdvancedFindResultsView.m', 'if (!closing || closing != ([self shownTextView].window ?: self.documentWindow))', 'if (YES)'),
    'a click on the selected row does not jump': ('TSAdvancedFindResultsView.m', '    table.action = @selector(rowClicked:);\n', ''),
    'Live Update is not kept': ('TSAdvancedFindResultsView.m', '    self.settings.updatesResultsLive = on;\n', ''),
    'the stale rows are not counted': ('TSAdvancedFindResultsView.m', '    NSString *message = stale > 0\n', '    NSString *message = NO\n'),
    'the count is as wide as its text': ('TSAdvancedFindResultsView.m', '        [self.liveUpdateBox.leadingAnchor constraintEqualToAnchor:self.countField.trailingAnchor constant:12],',
                                         '        [self.liveUpdateBox.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.countField.trailingAnchor constant:12],'),
    'the count line does not wrap': ('TSAdvancedFindResultsView.m', '    self.countField.maximumNumberOfLines = 2;\n', '    self.countField.maximumNumberOfLines = 1;\n'),
    'Highlight All keeps no groups': ('TSAdvancedFindController.m', '    if (groupCount > 0) {\n        // The groups show', '    if (NO) {\n        // The groups show'),
    'the groups are not drawn': ('TSAdvancedFindHighlights.m', '        if (groupCount == 0) {\n            piece(match, matchColor, YES);', '        if (YES) {\n            piece(match, matchColor, YES);'),
    'the groups are mixed with the highlight color': ('TSAdvancedFindHighlights.m',
        '        if (groupCount == 0) {\n            piece(match, matchColor, YES);\n            continue;\n        }', '        piece(match, matchColor, YES);\n        if (groupCount == 0)\n            continue;'),
    'the outer group wins': ('TSAdvancedFindHighlights.m', '                    color = groupColors[k % groupColors.count];',
                             '                    color = color && color != matchColor ? color : groupColors[k % groupColors.count];'),
    'an edit in a group outside the match keeps it': ('TSAdvancedFindHighlights.m',
        '        NSRange extent = TSHighlightExtent(match, own, groupCount);', '        NSRange extent = match;'),
    'the groups stay where they were': ('TSAdvancedFindHighlights.m', '                        target[k] = TSShiftedRange(target[k], delta);', '                        ;'),
    'a dropped highlight is not drawn again': ('TSAdvancedFindHighlights.m', '    if (!scheduled)\n        [self redisplayDroppedLater];', '    if (!scheduled)\n        ;'),
    'drawing visits every match': ('TSAdvancedFindHighlights.m', 'for (NSUInteger i = [self firstMatchReaching:characters.location]; i < ranges.count; i++) {',
                                   'for (NSUInteger i = 0; i < ranges.count; i++) {'),
    'drawing goes on past the drawn text': ('TSAdvancedFindHighlights.m', '        if (match.location >= last)\n            break;', '        if (NO)\n            break;'),
    'drawing forgets groups before their match': ('TSAdvancedFindHighlights.m', '    NSUInteger last = NSMaxRange(characters) + _reachBefore;',
                                                  '    NSUInteger last = NSMaxRange(characters);'),
    'drawing forgets groups after their match': ('TSAdvancedFindHighlights.m',
        '        NSRange extent = TSHighlightExtent(match, groups ? groups + i * groupCount : NULL, groupCount);\n        _reachBefore',
        '        NSRange extent = match;\n        _reachBefore'),
    'a long match before is forgotten': ('TSAdvancedFindHighlights.m', '        furthest = MAX(furthest, NSMaxRange(extent));\n        ends[i++] = furthest;',
                                         '        furthest = NSMaxRange(extent);\n        ends[i++] = furthest;'),
    'the ends do not move with an edit': ('TSAdvancedFindHighlights.m', '            furthest = MAX(furthest, NSMaxRange(after ? TSShiftedRange(extent, delta) : extent));',
                                          '            furthest = MAX(furthest, NSMaxRange(extent));'),
    'the match is see-through': ('TSAdvancedFindHighlights.m', '    return NSColor.findHighlightColor;\n', '    return [NSColor.findHighlightColor colorWithAlphaComponent:0.45];\n'),
    'the selection is covered by a match': ('TSAdvancedFindHighlights.m', '            TSOutsideSelection(container, range, ^(NSRange piece) { fill(piece, color); });', '            fill(range, color);'),
    'the text of a match keeps its own color': ('TSLayoutManager.m', '    if (drawingMatchText)\n        CGContextSetFillColorWithColor', '    if (NO)\n        CGContextSetFillColorWithColor'),
    'the markers of a match keep their color': ('TSLayoutManager.m', 'NSForegroundColorAttributeName: drawingMatchText ? TSAdvancedFindHighlights.matchTextColor', 'NSForegroundColorAttributeName: NO ? TSAdvancedFindHighlights.matchTextColor'),
    'the text of a match is drawn over its own (twice in a PDF)': ('TSLayoutManager.m', '        self->drawingMatchText = matchText;\n        if (selectedText == nil)\n            [self drawGlyphsAndMarkersForGlyphRange:glyphs atPoint:inContainerOrigin];',
        '        self->drawingMatchText = NO;\n        if (selectedText == nil) {\n            [self drawGlyphsAndMarkersForGlyphRange:glyphs atPoint:inContainerOrigin];\n            if (matchText) { self->drawingMatchText = YES; [self drawGlyphsAndMarkersForGlyphRange:glyphs atPoint:inContainerOrigin]; }\n        }'),
    'the glyphs after a match are not drawn': ('TSAdvancedFindHighlights.m', '    if (start < NSMaxRange(glyphRange) || glyphRange.length == 0)\n        drawGlyphs(', '    if (NO)\n        drawGlyphs('),
    'the text of a selected match is in the match text color': ('TSAdvancedFindHighlights.m', '        TSOutsideSelection(container, NSIntersectionRange(range, characters), ^(NSRange piece) {\n            [glyphs',
        '        TSOutsideSelection((NSTextContainer *_Nonnull)nil, NSIntersectionRange(range, characters), ^(NSRange piece) {\n            [glyphs'),
    'a group takes the match text color': ('TSAdvancedFindHighlights.m', '        if (!isMatch)\n            return;\n        TSOutsideSelection(container, NSIntersectionRange', '        TSOutsideSelection(container, NSIntersectionRange'),
    'a selected match is not highlighted in print': ('TSAdvancedFindHighlights.m', 'NSGraphicsContext.currentContextDrawingToScreen ? container.textView.selectedRanges : @[]', 'container.textView.selectedRanges'),
    'the list shows the opaque color': ('TSAdvancedFindResultsView.m', 'matchColor:TSAdvancedFindHighlights.listColor', 'matchColor:TSAdvancedFindHighlights.color'),
    'Remove Highlights is left out': ('TSAdvancedFindPanelController.m',
        '    [allMenu addItem:NSMenuItem.separatorItem];\n    [allMenu addItemWithTitle:TSLocalized(@"AdvancedFind.Unhighlight"', '    [allMenu addItemWithTitle:TSLocalized(@"AdvancedFind.Unhighlight"'),
}


def build(tmp, sources):
    """A small application bundle, so the strings tables are found as in TeXShop.app."""
    app = tmp / 'Probe.app'
    resources = app / 'Contents/Resources'
    (app / 'Contents/MacOS').mkdir(parents=True)
    for language in LANGUAGES:
        (resources / f'{language}.lproj').mkdir(parents=True)
        for table in ['AdvancedFind.strings', 'AdvancedFindEngine.strings']:
            shutil.copy(root / 'Resources/Interfaces' / f'{language}.lproj' / table, resources / f'{language}.lproj' / table)
    localizations = ''.join(f'<string>{l}</string>' for l in LANGUAGES)
    (app / 'Contents/Info.plist').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.texshop.test.AdvancedFindResults</string>
<key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array>{localizations}</array></dict></plist>''')
    globals_m = source_file(root, 'globals.m').read_text(encoding='latin1')
    keys = dict(re.findall(r'^NSString \*(\w+Key)\s*=\s*(@"[^"]*");', globals_m, re.M))
    marker_keys = '\n'.join(f'NSString *{k} = {keys[k]};' for k in [
        'showSpaceCharacterKey', 'showFullwidthSpaceCharacterKey', 'showTabCharacterKey', 'showNewLineCharacterKey',
        'SpaceCharacterKindKey', 'FullwidthSpaceCharacterKindKey', 'TabCharacterKindKey', 'NewLineCharacterKindKey'])
    (tmp / 'keys.m').write_text('#import <Cocoa/Cocoa.h>\n' + marker_keys + '\nBOOL atLeastMonterey = YES, atLeastSonoma = YES;\n')
    probe = app / 'Contents/MacOS/probe'
    compile_probe(['xcrun', 'clang', '-fobjc-arc', '-fmodules', '-mmacosx-version-min=14.6', '-Wall', '-Wno-unused-parameter',
                   '-Wno-deprecated-declarations', '-Wno-deprecated-implementations', '-Wnullability-completeness', '-Werror=nullability-completeness',
                   '-I', str(sources), *include_args(root), '-I', str(root / 'Tests'), '-framework', 'Cocoa',
                   str(root / 'Tests/AdvancedFindResults.m'), str(tmp / 'keys.m'), *map(str, sorted(sources.glob('*.m'))), *map(str, advanced_find_syntax_sources(root)),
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
        return subprocess.run(command, capture_output=True, text=True, timeout=300)
    except subprocess.TimeoutExpired:
        broken(f'the probe ({mode}, {language}) did not end within 300 seconds')


def copy_sources(tmp):
    sources = tmp / 'sources'
    sources.mkdir()
    for path in [*(root / 'Sources/Find').glob('*.[mh]'), source_file(root, 'TSLayoutManager.m'), source_file(root, 'TSLayoutManager.h')]:
        shutil.copy(path, sources / path.name)
    return sources


def check_project():
    project = (root / 'TeXShop.xcodeproj/project.pbxproj').read_text()
    for name in NEW_FILES:
        quoted = f'"{name}"' if '+' in name else name
        if f'path = {quoted};' not in project or (name.endswith('.m') and f'/* {name} in Sources */,' not in project):
            sys.exit(f'FAIL: {name} is not in the application')
    for language in LANGUAGES:
        table = (root / 'Resources/Interfaces' / f'{language}.lproj/AdvancedFind.strings').read_text()
        missing = [k for k in KEYS if f'"AdvancedFind.{k}" = ' not in table]
        if missing:
            sys.exit(f'FAIL: {language} AdvancedFind.strings lacks {missing}')
    print('PASS: the list\'s files and its strings in all 12 languages are in the application')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--image', type=Path)
    parser.add_argument('--image-all-languages', action='store_true', help='images in all 12 languages, not only English and Japanese')
    parser.add_argument('--mutations', action='store_true')
    args = parser.parse_args()
    check_project()
    with tempfile.TemporaryDirectory(prefix='texshop-advanced-find-results-') as tmp:
        tmp = Path(tmp)
        probe = build(tmp, copy_sources(tmp))
        for mode in ['behavior', 'large']:
            result = run(probe, mode)
            print(result.stdout + result.stderr, end='')
            if result.returncode:
                sys.exit(f'FAIL: {mode}')
        for language in LANGUAGES:
            images = args.image if args.image and (args.image_all_languages or language in ('en', 'ja')) else None
            result = run(probe, 'layout', language, images)
            print(result.stdout + result.stderr, end='')
            if result.returncode:
                sys.exit(f'FAIL: the list in {language}')
        if args.image:
            print(f'images in {args.image}')
        if args.mutations:
            survivors = []
            for name, (file, old, new) in MUTATIONS.items():
                with tempfile.TemporaryDirectory(prefix='texshop-advanced-find-results-mutation-') as mtmp:
                    mtmp = Path(mtmp)
                    sources = copy_sources(mtmp)
                    (sources / file).write_text(replace_counted((sources / file).read_text(), old, new, name))
                    mprobe = build(mtmp, sources)
                    results = [run(mprobe, 'behavior'), run(mprobe, 'large'), run(mprobe, 'layout'), run(mprobe, 'layout', 'de'), run(mprobe, 'layout', 'ja')]
                    if not detected(name, results):
                        print(f'FAIL: mutation {name!r} was not detected')
                        survivors.append(name)
                    else:
                        print(f'PASS: detected mutation {name!r}: {first_failure(results)}')
            if survivors:
                sys.exit(f'FAIL: {len(survivors)} of {len(MUTATIONS)} mutations were not detected')
            print(f'PASS: all {len(MUTATIONS)} mutations detected')
    print('PASS: the Find All list of the Advanced Find panel')


if __name__ == '__main__':
    main()
