#!/usr/bin/env python3
"""The macro editor's contents use the source font and the theme colors."""
from pathlib import Path
import subprocess, sys, tempfile
from source_tree import include_args
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Macros/TSMacroEditor.m').read_text()
# The appearance ends by updating the coloring of the contents, which comes with it.
body = source[source.index('// BEGIN content appearance'):source.index('// END content highlighting')]
mutations = {
    'always-light': ('NSDictionary *theme = dark ? darkColors : liteColors;', 'NSDictionary *theme = liteColors; dark = NO;'),
    'no-background': ('contentTextView.backgroundColor = ', '(void)'),
    'theme-alpha': ('return [colors colorFromDictionary:theme andKey:key] ?:', 'return [colors colorForKey:key fromDictionary:theme isWindowDark:dark] ?:'),
    'ignore-console-font': ('if ([SUD boolForKey:SameFontForMacroKey])', 'if (NO)'),
    'follow-every-change': ('    BOOL changed = !(', '    BOOL changed = YES || !('),
    'follow-console-font-rows': (' && ![SUD boolForKey:SameFontForMacroKey])\n        [contentTextView setFontSafely:font];', ')\n        [contentTextView setFontSafely:font];'),
    'forget-while-console': ('    seenSourceFont = font;\n', ''),
    'not-following': ('    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sourceFontChanged:) name:DocumentFontChangedNotification object:nil];\n', ''),
}
def run(text):
    with tempfile.TemporaryDirectory(prefix='texshop-macro-contents-') as tmp:
        tmp = Path(tmp)
        (tmp / 'MacroContentAppearance.inc').write_text(text)
        binary = tmp / 'test'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(tmp), '-I', str(root / 'Tests'), *include_args(root),
                        str(root / 'Tests/MacroContentAppearance.m'), str(root / 'Sources/Editor/TSColorSupport.m'), str(root/'Sources/App/TSLibraryRepair.m'), str(root / 'Sources/Settings/TSThemeFileStore.m'), str(root / 'Sources/App/globals.m'),
                        *map(str, sorted((root / 'Sources/Syntax').glob('*.m'))), str(root / 'Sources/Macros/TSMacroContentKind.m'),
                        str(root / 'Sources/Find/TSAdvancedFindTextView.m'), str(root / 'Sources/Find/TSAdvancedFindHighlights.m'),
                        str(root / 'Sources/Macros/TSMacroContentTokens.m'), str(root / 'Sources/Editor/TSPlaceholderToken.m'), str(root / 'Sources/Utilities/NSText-Extras.m'), '-o', str(binary)], check=True)
        themes = root / 'Resources/TeXShop/Themes'
        return subprocess.run([str(binary), str(themes / 'SolarizedLite.plist'), str(themes / 'Dracula.plist')], capture_output=True, text=True, timeout=60)
# The editor follows the source font from when it is first opened.
opening = source[source.index('- (IBAction)openMacroEditor:'):source.index('// BEGIN content appearance')]
assert opening.count('[self followSourceFont];') == 1 and opening.index('[self followSourceFont];') < opening.index('[self refreshShortcutConflicts];'), 'openMacroEditor: follows the source font'
result = run(body); print(result.stdout, end=''); assert result.returncode == 0, result.stderr
if '--mutations' in sys.argv:
    for name, (before, after) in mutations.items():
        assert body.count(before) == 1, name
        result = run(body.replace(before, after))
        assert result.returncode and 'FAIL' in result.stderr, (name, result.stderr)
        print('DETECTED', name, result.stderr.strip().splitlines()[-1])
