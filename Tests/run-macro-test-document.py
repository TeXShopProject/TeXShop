#!/usr/bin/env python3
"""The macro editor's test document (TSTestDocumentView): the sample, the source window's font, theme colors and syntax
coloring for the light and the dark appearance, and Test, which inserts a text macro there as a source does (undone there
with ⌘Z) and runs an AppleScript macro on the front document as before. Off screen, with the defaults in memory.
--mutations checks that changes to those behaviours are caught."""
from pathlib import Path
import subprocess, sys, tempfile
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
editor = (root / 'Sources/Macros/TSMacroEditor.m').read_text()
delegate = (root / 'Sources/App/TSAppDelegate.m').read_text()
component = (root / 'Sources/Editor/TSTestDocumentView.m').read_text()
document = (root / 'Sources/Document/TSDocument.m').read_text()
effects = (root / 'Sources/Settings/TSPreferenceEffects.h').read_text()
preferences = (root / 'Sources/Settings/TSPreferences.m').read_text()


def method(text, signature):
    body = text[text.index(signature):]
    return body[:body.index('\n}\n') + 3]


def test_method(text):
    return method(text, '- (IBAction)doMacroTest:(id)sender')


def style_block(text):
    # The field style that the test document builds on, and the test document's own style.
    return (text[text.index('// BEGIN Advanced Find field style'):text.index('// END Advanced Find field style')] +
            text[text.index('// BEGIN test document style'):text.index('// END test document style')])


# A source window inserts macros and the commands of the LaTeX Panel with the same function as the test document.
special = method(document, '- (BOOL)insertSpecialTemplate:(TSSpecialInsertionTemplate *)insertion undoKey:(NSString *)key')
assert 'TSInsertSpecialIntoTextView(textView, insertion, key, ' in special and '[self filterBackslashes:text]' in special, 'a source inserts with TSInsertSpecialIntoTextView'
assert 'TSInsertSpecialIntoTextView(textView, [TSSpecialInsertionTemplate templateWithString:string], undoActionName, filter)' in component, 'the test document inserts as a source does'
# The application gives the test document the style of a source window, and the editor puts one below Insert when it
# lays out its window, and lets go of it when the window closes.
assert 'TSTestDocumentView.styleProvider = ^' in style_block(delegate), 'the application gives the test document its style'
assert '[self installTestDocument];' in method(editor, '- (void)installSidebar'), 'the editor installs the test document'
assert 'self.testDocument = nil;' in method(editor, '- (void)releaseWindowControls'), 'closing the window lets go of the test document'
assert 'Test Document' in method(editor, '- (void)installTestDocument'), 'the test document has its title'
# Test is Run Script while the macro is an AppleScript one: choosing a macro and editing one decide it alike
# (run-macro-shortcut-layout checks the title and its layout).
assert '[self syncTestButtonTitle];' in method(editor, '- (void)reflectChangesInEditor: (BOOL)forceUpdate'), 'choosing a macro sets the title of Test'
assert '[self syncTestButtonTitle];' in method(editor, '- (IBAction)textDidChange:(id)sender'), 'editing a macro sets the title of Test'
# The older spelling exclusions color the text again as they change, as the other settings of the table do.
for action, key in [('spellCheckCommandPressed', 'TurnOffCommandSpellCheckKey'), ('spellCheckParameterPressed', 'TurnOffParameterSpellCheckKey'),
                    ('spellCheckCommentPressed', 'TurnOffCommentSpellCheckKey')]:
    assert f'[self applyEffectsForPreferenceKeys:[NSSet setWithObject:{key}]];' in method(preferences, f'- (IBAction){action}:sender'), action

SOURCES = ['TSSpecialInsertion.m', 'TSAdvancedFindFieldStyle.m', 'TSColorSupport.m', 'TSLibraryRepair.m', 'TSThemeFileStore.m', 'globals.m', 'TSMacroContentKind.m',
           'NSMutableString-Extras.m', 'NSText-Extras.m']


def run(editor_text, delegate_text, component_text, effects_text=effects):
    with tempfile.TemporaryDirectory(prefix='texshop-macro-test-document-') as tmp:
        tmp = Path(tmp)
        (tmp / 'MacroTestDocumentTest.inc').write_text(test_method(editor_text))
        (tmp / 'MacroTestDocumentStyle.inc').write_text(style_block(delegate_text))
        (tmp / 'TSTestDocumentView.m').write_text(component_text)
        (tmp / 'TSPreferenceEffects.h').write_text(effects_text)
        binary = tmp / 'test'
        built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(tmp), '-I', str(root / 'Tests'), *include_args(root),
                                str(root / 'Tests/MacroTestDocument.m'), str(tmp / 'TSTestDocumentView.m'),
                                *(str(source_file(root, name)) for name in SOURCES),
                                *map(str, sorted((root / 'Sources/Syntax').glob('*.m'))), '-o', str(binary)], capture_output=True, text=True)
        if built.returncode:
            return built
        themes = root / 'Resources/TeXShop/Themes'
        return subprocess.run([str(binary), str(themes / 'SolarizedLite.plist'), str(themes / 'Dracula.plist')], capture_output=True, text=True, timeout=60)


result = run(editor, delegate, component)
print(result.stdout, end='')
assert result.returncode == 0, result.stderr

if '--mutations' in sys.argv:
    cases = {
        # Test sends text macros to the front document, as it used to.
        'a text macro goes to the front document': ('editor', 'if (self.testDocument != nil && TSMacroContentKindForString(macro) == TSMacroContentKindTeX) {', 'if (NO) {'),
        # An AppleScript macro is inserted into the test document as text.
        'an AppleScript macro goes into the test document': ('editor', ' && TSMacroContentKindForString(macro) == TSMacroContentKindTeX) {', ') {'),
        # The dark appearance gets the light theme.
        'the test document is always light': ('delegate', 'return TSTestDocumentStyleForTheme(dark ? darkColors : liteColors, dark);', 'return TSTestDocumentStyleForTheme(liteColors, NO);'),
        # Undo is the window's: ⌘Z in the test document undoes typing elsewhere.
        'the window\'s undo manager': ('component', '    return self.textUndoManager;\n', '    return nil;\n'),
        # No syntax coloring after edits.
        'the coloring does not follow edits': ('component', '        [self.highlighter followEdits];\n', ''),
        # #SEL# is not replaced by the selection.
        '#SEL# left as it is': ('component', '[buffer replaceOccurrencesOfString:@"#SEL#" withString:oldString options:0 range:NSMakeRange(0, buffer.length)];', ''),
        # #INS# does not place the insertion point.
        '#INS# ignored': ('component', '        textView.selectedRange = NSMakeRange(oldRange.location + insertion.location, 0);\n', ''),
        # The application's appearance changing does not restyle the view.
        'the appearance is not followed': ('component', '    if (context == TSTestDocumentAppearanceContext)\n        [self updateStyle];', '    if (context == TSTestDocumentAppearanceContext)\n        ;'),
        # Another encoding: the text keeps the sample of the old character for commands, uncolored.
        'the text does not start again in another encoding': ('component', '    if (reset)\n        [self resetText];\n', ''),
        # The test document starts again whenever the encoding is set, losing what was typed.
        'the text starts again for the same character': ('component', '    BOOL reset = self.shownTeXCharacter != self.texCharacter;\n', '    BOOL reset = YES;\n'),
        # Started again, the selection is left out of sight where the text was scrolled to.
        'the selection out of sight after starting again': ('component', '    if (reset)\n        [self scrollSelectionToVisible];\n', ''),
        # The test document does not hear of another encoding.
        'the encoding is not followed': ('delegate', '    [NSNotificationCenter.defaultCenter addObserverForName:TSPreferenceEncodingChangedNotification', '    if (0) [NSNotificationCenter.defaultCenter addObserverForName:TSPreferenceEncodingChangedNotification'),
        # The spelling exclusions do not color the text again.
        'the spelling exclusions do not recolor': ('effects', 'TSPreferenceNeedsRecolorNotification: @[TSTeXAwareSpellCheckingKey, TurnOffCommandSpellCheckKey, TurnOffParameterSpellCheckKey, TurnOffCommentSpellCheckKey, ExceptionListExcludesParametersKey, ', 'TSPreferenceNeedsRecolorNotification: @['),
    }
    texts = {'editor': editor, 'delegate': delegate, 'component': component, 'effects': effects}
    for name, (which, before, after) in cases.items():
        assert texts[which].count(before) == 1, name
        changed = dict(texts)
        changed[which] = texts[which].replace(before, after)
        result = run(changed['editor'], changed['delegate'], changed['component'], changed['effects'])
        assert result.returncode and 'FAIL' in result.stderr, (name, result.stdout, result.stderr)
        print('DETECTED', name, result.stderr.strip().splitlines()[-1])
