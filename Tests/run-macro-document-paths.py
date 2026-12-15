#!/usr/bin/env python3
"""The document an AppleScript macro works on (Tests/MacroDocumentPaths.m): the main window's, or, when Run Script runs
it in the Macro Editor, whose window has no document, that of the window in front of the others; and the paths put in
its placeholders, or none without a document. No window is shown. --mutations checks that changes are caught."""
from pathlib import Path
import re, subprocess, sys, tempfile
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
paths = source_file(root, 'TSMacroDocumentPaths.m').read_text()
menu = (root / 'Sources/Macros/TSMacroMenuController.m').read_text()
# The Macros menu and Run Script take the document and the paths from these functions.
assert 'TSMacroDocumentForWindows([NSApp mainWindow], [NSApp orderedWindows])' in menu, 'the Macros menu finds the document'
assert 'TSMacroExpandDocumentPlaceholders(macroString, document.fileURL.path, document.displayName)' in menu, 'the Macros menu expands the paths'
assert '#FILEPATH#' not in menu, 'the placeholders are expanded in one place'
# The kinds of window named in TSMacroDocumentPaths.m are the application's, which answer -document.
for kind in ('TSTextEditorWindow', 'TSFullSplitWindow', 'TSPreviewWindow'):
    header = (root / 'Sources/Windows' / (kind + '.h')).read_text()
    assert re.search(rf'@interface {kind}\s*:\s*NSWindow\b', header) and '- (TSDocument *)document;' in header, kind


def run(text):
    with tempfile.TemporaryDirectory(prefix='texshop-macro-document-paths-') as tmp:
        tmp = Path(tmp)
        (tmp / 'TSMacroDocumentPaths.m').write_text(text)
        binary = tmp / 'test'
        built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'), *include_args(root),
                                str(root / 'Tests/MacroDocumentPaths.m'), str(tmp / 'TSMacroDocumentPaths.m'), '-o', str(binary)], capture_output=True, text=True)
        if built.returncode:
            sys.exit('FAIL: did not compile\n' + built.stderr[-2000:])
        return subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)


result = run(paths)
print(result.stdout, end='')
assert result.returncode == 0, result.stderr

if '--mutations' in sys.argv:
    cases = {
        'only the main window': ('    for (NSWindow *window in orderedWindows) {', '    for (NSWindow *window in @[]) {'),
        'the window behind first': ('    NSDocument *document = TSMacroDocumentOfWindow(mainWindow);\n    if (document != nil)\n        return document;\n', '    NSDocument *document = nil;\n'),
        'the PDF path keeps the extension': ('    NSString *base = path.stringByDeletingPathExtension;', '    NSString *base = path;'),
        'the name unquoted': ('    replace(@"#DOCUMENTNAME#", displayName ?: @"(null)");', '    [string replaceOccurrencesOfString:@"#DOCUMENTNAME#" withString:displayName ?: @"(null)" options:0 range:NSMakeRange(0, string.length)];'),
        'any window with a document': ('    if (!documentWindow || ![window respondsToSelector:@selector(document)])', '    if (![window respondsToSelector:@selector(document)])'),
        'no Preview window': ('@"TSTextEditorWindow", @"TSFullSplitWindow", @"TSPreviewWindow"', '@"TSTextEditorWindow", @"TSFullSplitWindow"'),
        'no single window': ('@"TSTextEditorWindow", @"TSFullSplitWindow", @"TSPreviewWindow"', '@"TSTextEditorWindow", @"TSPreviewWindow"'),
        'no folder': ('    replace(@"#FOLDERPATH#", folder);', ''),
    }
    for name, (before, after) in cases.items():
        assert paths.count(before) == 1, name
        result = run(paths.replace(before, after))
        assert result.returncode and 'FAIL' in result.stderr, (name, result.stdout)
        print('DETECTED', name, result.stderr.strip().splitlines()[-1])
