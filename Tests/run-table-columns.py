#!/usr/bin/env python3
"""The columns of the lists with a header: they cannot be moved, their widths can be dragged, and the widths
are kept. No window is ordered, and the user defaults are in memory only.

  --mutations   also check that the test finds three deliberate faults"""
from pathlib import Path
import subprocess, sys, tempfile
from source_tree import include_args
root = Path(__file__).resolve().parents[1]
original = (root / 'Sources/Windows/TSTableColumns.h').read_text()
mutations = {
    'columns-movable': ('    table.allowsColumnReordering = NO;\n', '', 'does not move the column'),
    'widths-not-kept': ('    table.autosaveTableColumns = YES;\n', '', 'has the width dragged before'),
    'too-wide': ('            [shown sizeToFit];', '            (void)shown;', 'In a narrower window'),
}
# Every list with a header has its own name.
names = {'Settings/TSDroppedFileListController.m': 'SettingsDroppedFiles', 'Settings/TSKeyBindingsController.m': 'SettingsKeyBindings',
         'Settings/TSLaTeXPanelPaneController.m': 'SettingsLaTeXPanelShapes', 'Shortcuts/TSShortcutPaneController.m': 'SettingsMenuShortcuts',
         'Find/TSAdvancedFindResultsView.m': 'AdvancedFindResults', 'Find/TSMultipleReplaceWindowController.m': 'MultipleReplaceRules',
         'App/TSStationery.m': 'Stationery'}
for file, name in names.items():
    text = (root / 'Sources' / file).read_text()
    assert text.count('TSKeepTableColumns(') == 1 and f'@"{name}");' in text, file
print('PASS: the lists with a header keep their columns, each under its own name')

def run(header):
    with tempfile.TemporaryDirectory(prefix='texshop-table-columns-') as tmp:
        tmp = Path(tmp); (tmp / 'TSTableColumns.h').write_text(header)
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-mmacosx-version-min=14.6', '-framework', 'Cocoa', '-I', str(tmp),
                        '-I', str(root / 'Tests'), *include_args(root), str(root / 'Tests/TableColumns.m'), '-o', str(tmp / 'test')], check=True)
        return subprocess.run([str(tmp / 'test')], capture_output=True, text=True, timeout=60)
result = run(original); print(result.stdout, end=''); print(result.stderr, end='', file=sys.stderr)
assert result.returncode == 0, 'table column test failed'
if '--mutations' in sys.argv:
    for name, (before, after, expected) in mutations.items():
        assert original.count(before) == 1, name
        result = run(original.replace(before, after))
        assert result.returncode != 0 and expected in result.stderr, (name, result.stderr)
        print('DETECTED', name)
