#!/usr/bin/env python3
"""The list of Settings › Editor › Dropping Files (#108): the rows of FactoryDefaults.plist, extensions tidied and in
one row only, the row of other files last and never deleted, moved or renamed, Insert with the slots of the dropped
file first, tokens, saving at once and nothing saved while the rows are the default, Undo, striped rows in light and
dark. No window is ordered, beeps are counted, and defaults stay in memory.

  --mutations   also check that the test finds the deliberate faults"""
from pathlib import Path
import subprocess, sys, tempfile
from source_tree import include_args
root = Path(__file__).resolve().parents[1]
controller = root / 'Sources/Settings/TSDroppedFileListController.m'
model = root / 'Sources/Editor/TSDroppedFileInsertions.m'
tokens = root / 'Sources/Editor/TSPlaceholderToken.m'
mutations = {
    'dropped-below-other-row': (controller, '    NSInteger above = MIN(MAX(row, 0), [self otherRow]);', '    NSInteger above = MAX(row, 0);', 'goes above the row of other files'),
    'other-row-first': (model, '    [rows addObject:other ?: [TSDroppedFileInsertion otherWithInsertion:TSDroppedFileFallbackOtherInsertion()]];', '    [rows insertObject:other ?: [TSDroppedFileInsertion otherWithInsertion:TSDroppedFileFallbackOtherInsertion()] atIndex:0];', 'row of other files last'),
    'default-saved': (model, '        [defaults removeObjectForKey:TSDroppedFileInsertionsKey];', '        [defaults setObject:TSDroppedFileInsertionsPropertyList(rows) forKey:TSDroppedFileInsertionsKey];', 'leave nothing saved'),
    'extensions-in-two-rows': (model, 'if (![named containsObject:extension]) { [own addObject:extension]; [named addObject:extension]; }', '{ [own addObject:extension]; [named addObject:extension]; }', 'an extension in its first row only'),
    'slots-after-key-bindings': (tokens, '    TSAddPlaceholderInsertItems(menu, target, action);\n}', '}', 'Insert lists the slots'),
    'rows-not-striped': (controller, '    table.usesAlternatingRowBackgroundColors = YES;', '    table.usesAlternatingRowBackgroundColors = NO;', 'Neighboring rows'),
    'moved-without-asking': (controller, '    if (taken.count == 0) { apply(); return; }', '    apply(); return;', 'Cancel keeps'),
}

def run(replace=None):
    with tempfile.TemporaryDirectory(prefix='texshop-dropped-files-') as tmp:
        tmp = Path(tmp)
        sources = []
        for path in (controller, model, tokens):
            text = path.read_text(encoding='utf-8')
            if replace and replace[0] == path:
                assert text.count(replace[1]) >= 1, replace
                text = text.replace(replace[1], replace[2])
            copy = tmp / path.name; copy.write_text(text, encoding='utf-8'); sources.append(str(copy))
        binary = tmp / 'test'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Werror', '-Wno-deprecated-declarations', '-mmacosx-version-min=14.6', '-DNSBeep=TSTestBeep',
                        '-include', str(root / 'Tests/KeyBindingsBeep.h'), '-framework', 'Cocoa', '-I', str(root / 'Tests'), *include_args(root),
                        str(root / 'Tests/DroppedFileList.m'), *sources, str(root / 'Sources/Settings/TSKeyBindingsController.m'),
                        str(root / 'Sources/App/GlobalData.m'), str(root / 'Sources/App/globals.m'), str(root / 'Sources/Windows/TSListBottomBar.m'), '-o', str(binary)], check=True)
        env = {'HOME': str(tmp), 'CFFIXED_USER_HOME': str(tmp), 'TMPDIR': str(tmp) + '/', 'PATH': '/usr/bin:/bin'}
        return subprocess.run([str(binary), str(root / 'Resources/Defaults/FactoryDefaults.plist')], capture_output=True, text=True, timeout=120, env=env)

result = run(); print(result.stdout, end=''); print(result.stderr, end='', file=sys.stderr)
assert result.returncode == 0, 'dropped file list test failed'
if '--mutations' in sys.argv:
    for name, (path, before, after, expected) in mutations.items():
        result = run((path, before, after))
        assert result.returncode != 0 and expected in result.stderr, (name, result.stdout[-2000:], result.stderr[-2000:])
        print('DETECTED', name)
