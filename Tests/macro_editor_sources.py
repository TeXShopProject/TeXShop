"""The macro editor's own layout code, copied from its source, and the production units it needs, for the
offscreen checks of its window (run-macro-shortcut-layout.py, run-interface-label-fit.py)."""
from pathlib import Path
from shortcut_sources import production_source, companion_sources
from source_tree import source_file

FRAMEWORKS = ['-framework', 'Cocoa', '-framework', 'Carbon']


def layout_body(root):
    """From the status band to the message below the contents: the layout, the recording of a shortcut in the list,
    the shortcuts of the list (collectShortcutCandidates:) and the message (the block "shortcut status")."""
    editor = (Path(root) / 'Sources/Macros/TSMacroEditor.m').read_text()
    return editor[editor.index('- (void)installShortcutStatus'):editor.index('- (void)updatePendingShortcutStatus')]


def write_sources(root, directory, inc_name):
    """Writes the layout code as inc_name and returns the sources to compile with it."""
    root, directory = Path(root), Path(directory)
    (directory / inc_name).write_text(layout_body(root))
    menu = (root / 'Sources/Macros/TSMacroMenuController.m').read_text()
    (directory / 'MacroKeyFunctions.m').write_text('#import "TSMacroMenuController.h"\n#import "TSKeyboardShortcuts.h"\n'
                                                   + menu[menu.index('NSString *getKeyEquivalentFromString('):])
    (directory / 'ShortcutProduction.m').write_text(production_source(root))
    return [str(directory / 'MacroKeyFunctions.m'), str(directory / 'ShortcutProduction.m'), *companion_sources(root),
            *(str(source_file(root, name)) for name in ('TSDialogButtonLayout.m', 'TSOlderPanelLayout.m', 'TSMarkMenu.m', 'TSHelpAnchor.m', 'TSListBottomBar.m', 'TSDividerHandle.m',
                                                        'TSMacroTreeNode.m', 'TSPlaceholderToken.m',
                                                        'TSMacroContentKind.m', *PLACEHOLDER_RULES, *TEST_DOCUMENT))]


# The test document below the contents (TSTestDocumentView) and what it is colored and filled with.
TEST_DOCUMENT = ('TSTestDocumentView.m', 'TSSpecialInsertion.m', 'TSAdvancedFindFieldStyle.m', 'TSSyntaxHighlighter.m', 'TSSyntaxColorScheme.m',
                 'NSMutableString-Extras.m', 'NSText-Extras.m', 'TSColorSupport.m', 'TSLibraryRepair.m', 'TSThemeFileStore.m', 'globals.m')


# The rules of what a macro replaces (Insert and the help list the placeholders of each kind of macro).
PLACEHOLDER_RULES = ('TSSyntaxMacroContentScanner.m', 'TSSyntaxTeXScanner.m', 'TSSyntaxAppleScriptScanner.m', 'TSSyntaxScanner.m',
                     'TSSyntaxTeXOptions.m', 'TSSyntaxXMLScanning.m')
