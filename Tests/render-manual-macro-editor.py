#!/usr/bin/env python3
"""Draws the picture of the Macro Editor in the manual (DocumentSources/Manual Source/Graphics/manual-macro-editor.png)
offscreen, from the English nib and the application's own layout code (MacroShortcutLayout.m with MacroManualFigure.inc):
the macros TeXShop comes with, Figures › figure selected, its contents and the test document in the default light theme.
With a path, writes the picture there instead. No window is shown and the defaults stay in memory."""
from pathlib import Path
import os, subprocess, sys, tempfile
from source_tree import include_args, source_file
from macro_editor_sources import write_sources, FRAMEWORKS

root = Path(__file__).resolve().parents[1]
output = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else root / 'DocumentSources/Manual Source/Graphics/manual-macro-editor.png'
delegate = (root / 'Sources/App/TSAppDelegate.m').read_text()


def block(name):
    return delegate[delegate.index(f'// BEGIN {name}'):delegate.index(f'// END {name}')]


with tempfile.TemporaryDirectory(prefix='texshop-manual-macro-editor-') as td:
    extra = write_sources(root, td, 'MacroStatusLayout.inc')
    # The editor's layout and double click, as run-macro-shortcut-layout.py gives them to the harness.
    editor = (root / 'Sources/Macros/TSMacroEditor.m').read_text()
    outline = (root / 'Sources/Macros/TSMacroOutlineController.m').read_text()

    def method(text, signature):
        body = text[text.index(signature):]
        return body[:body.index('\n}\n')]
    (Path(td) / 'MacroListDoubleClick.inc').write_text(method(editor, '- (void)listDoubleClicked:(id)sender') + '\n}\n')
    start = '// The name typed when an item is renamed in the list.'
    (Path(td) / 'MacroOutlineEditing.inc').write_text(outline[outline.index(start):outline.index('// A name typed in the list is filtered')])
    cells = outline[outline.index('- (id)outlineView:(NSOutlineView *)olv objectValueForTableColumn:'):outline.index('// Optional method: needed to allow editing.')]
    display = outline[outline.index('- (void)outlineView: (NSOutlineView *)olv willDisplayCell:'):outline.index('// ================================================================\n//  NSOutlineView data source methods. (dragging related)')]
    (Path(td) / 'MacroOutlineCells.inc').write_text(cells + display)
    (Path(td) / 'MacroOutlineView.inc').write_text(outline[outline.index('@implementation NSOutlineView (MyExtensions)'):])
    (Path(td) / 'MacroOutlineAdding.inc').write_text(outline[outline.index('- (NSArray *)selectedNodes'):outline.index('- (void)addNewDataArrayToSelection')])
    (Path(td) / 'MacroManualStyle.inc').write_text(block('Advanced Find field style') + block('test document style'))
    # The tokens of the contents and the syntax coloring of the application.
    have = {Path(x).name for x in extra}
    more = [str(source_file(root, name)) for name in ('TSMacroContentTokens.m', 'TSAdvancedFindTextView.m', 'TSAdvancedFindHighlights.m') if name not in have]
    more += [str(p) for p in sorted((root / 'Sources/Syntax').glob('*.m')) if p.name not in have]
    more += [str(p) for p in sorted((root / 'Sources/Find').glob('TSRegex*.m')) if p.name not in have]
    binary = Path(td) / 'figure'
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-DTS_MANUAL_FIGURE', *FRAMEWORKS, '-I', td, '-I', str(root / 'Tests'), *include_args(root),
                            str(root / 'Tests/MacroShortcutLayout.m'), *extra, *more, '-o', str(binary)], capture_output=True, text=True)
    if built.returncode:
        sys.exit(built.stderr[-3000:])
    nib = root / 'Resources/Interfaces/Base.lproj/MacroEditor.nib/keyedobjects.nib'
    themes = root / 'Resources/TeXShop/Themes'
    env = dict(os.environ, TS_STRINGS=str(root / 'Resources/Interfaces/en.lproj/Localizable.strings'))
    subprocess.run([str(binary), str(nib), str(root / 'Resources/TeXShop/Macros/Macros_Latex.plist'), str(themes / 'LiteTheme.plist'),
                    str(themes / 'DarkTheme.plist'), str(output)], check=True, env=env)
    print('wrote', output)
