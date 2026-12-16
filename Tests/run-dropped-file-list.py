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
    'other-row-first': (model, '    [rows addObject:other ?: [TSDroppedFileInsertion otherWithInsertion:otherInsertion]];', '    [rows insertObject:other ?: [TSDroppedFileInsertion otherWithInsertion:otherInsertion] atIndex:0];', 'row of other files last'),
    'default-saved': (model, '        [defaults removeObjectForKey:TSDroppedFileInsertionsKey];', '        [defaults setObject:TSDroppedFileInsertionsPropertyList(rows) forKey:TSDroppedFileInsertionsKey];', 'leave nothing saved'),
    'extensions-in-two-rows': (model, 'if (![named containsObject:extension]) { [own addObject:extension]; [named addObject:extension]; }', '{ [own addObject:extension]; [named addObject:extension]; }', 'an extension in its first row only'),
    'slots-without-key-bindings': (tokens, '    TSAddPlaceholderInsertItems(menu, target, action);\n    for (NSMenuItem', '    for (NSMenuItem', 'Insert lists the slots'),
    'selection-offered': (tokens, "        if ([item.representedObject isEqual:@\"#SEL#\"]) [menu removeItem:item];", '        (void)item;', 'Insert lists the slots'),
    'changed-while-asking': (controller, '    [table.window makeFirstResponder:table];\n    if (self.asking) return;\n    NSIndexSet *rows', '    [table.window makeFirstResponder:table];\n    NSIndexSet *rows', 'change nothing else'),
    'escape-keeps-new-row': (controller, '    [control abortEditing];\n    [self reloadRow:row];\n    [self.tableView.window makeFirstResponder:self.tableView];\n    [self dropUnfinishedRowLater];', '    [control abortEditing];\n    [self reloadRow:row];\n    [self.tableView.window makeFirstResponder:self.tableView];', 'Escape'),
    'insert-while-asking': (controller, '        // Ending the editing of the extensions may ask about moving them: then nothing is inserted.\n        if (self.asking) return;\n', '', 'Cancel then leaves'),
    'empty-rows-readable': (model, '![insertion isKindOfClass:NSString.class]) continue;\n', '![insertion isKindOfClass:NSString.class]) continue;\n        readable = YES;\n', 'name no extension'),
    'end-editing-ignores-question': (controller, '    return !self.asking;\n}\n\n- (void)abortEditing', '    return YES;\n}\n\n- (void)abortEditing', 'stops what was asked'),
    'pending-edit-lost': (controller, '        if ([insertion isEqualToString:old.insertion]) return;\n        [self changeWithActionName', '        if (YES) return;\n        [self changeWithActionName', 'still being edited'),
    'broken-value-gives-international': (model, '    return TSDroppedFileInsertionsReadFrom([defaults objectForKey:TSDroppedFileInsertionsKey], TSDroppedFileOtherInsertion(registered)) ?: registered;', '    return TSDroppedFileInsertionsFromPropertyList([defaults objectForKey:TSDroppedFileInsertionsKey]);', 'registered rows'),
    'rows-not-striped': (controller, '    table.usesAlternatingRowBackgroundColors = YES;', '    table.usesAlternatingRowBackgroundColors = NO;', 'Neighboring rows'),
    'macros-moved-each-launch': (model, '    if (macroSets == nil || [defaults boolForKey:TSDragAndDropMacrosMovedKey])\n        return;', '    if (macroSets == nil)\n        return;', 'moved once only'),
    'macros-moved-while-unread': (model, '    if (macroSets == nil || [defaults boolForKey:TSDragAndDropMacrosMovedKey])', '    if ([defaults boolForKey:TSDragAndDropMacrosMovedKey])', 'could not be read'),
    'engine-macros-left': (model, '@[@"Macros_Latex", @"Macros_Tex", @"Macros_Bibtex", @"Macros_Index", @"Macros_Metapost"]', '@[@"Macros_Latex"]', 'every engine are read'),
    'away-link-skipped': (model, '        if (isMissing(path))', '        if (isMissing(path) || ![NSFileManager.defaultManager fileExistsAtPath:path.stringByResolvingSymlinksInPath])', 'whose file is away'),
    'damaged-macros-moved': (model, '        if (![macros isKindOfClass:NSDictionary.class])\n            return nil;', '        if (![macros isKindOfClass:NSDictionary.class])\n            continue;', 'being saved'),
    'macro-extension-kept-in-row': (model, '            if (insertions[extension] == nil) [kept addObject:extension];', '            [kept addObject:extension];', 'take their extensions out'),
    'last-macro-item-counts': (model, '|| insertions[extension] != nil)\n                continue;', ')\n                continue;', 'first of a name'),
    'macro-separators-taken': (model, ' || ![TSDroppedFileExtensionsFromText(extension) isEqualToArray:@[extension]]', '', 'rows stay as they are'),
    'macro-items-one-row-each': (model, '        if (extensionsOfText[text] == nil) {', '        if (YES) {', 'one text in one row'),
    'macro-other-ignored': (model, '    [result addObject:[TSDroppedFileInsertion otherWithInsertion:otherInsertion ?: TSDroppedFileOtherInsertion(rows)]];', '    [result addObject:[TSDroppedFileInsertion otherWithInsertion:TSDroppedFileOtherInsertion(rows)]];', 'row of other files'),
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

# The rows are registered only: the first launch does not write them (TSPreferences.m, registerFactoryDefaults).
preferences = (root / 'Sources/Settings/TSPreferences.m').read_text(encoding='utf-8')
first = preferences.split('- (void)registerFactoryDefaults', 1)[1].split('\n}\n', 1)[0]
assert '[firstSettings removeObjectForKey:@"DroppedFileInsertions"];' in first and 'TSDroppedFileInsertionsKey = @"DroppedFileInsertions";' in (root / 'Sources/Editor/TSDroppedFileInsertions.m').read_text(encoding='utf-8') and 'setPersistentDomain:firstSettings' in first, 'first launch writes the rows of dropped files'
# Closing Settings saves the text being typed in the list, then ends its editing without asking (TSPreferences.m).
finish = preferences.split('- (BOOL)finishPreferenceEditing:(BOOL)showError', 1)[1].split('\n}\n', 1)[0]
close = preferences.split('- (BOOL)windowShouldClose:(NSWindow *)window', 1)[1].split('\n}\n', 1)[0]
assert close.index('[self.droppedFiles commitPendingEdit];') < close.index('[self.droppedFiles abortEditing];') < close.index('finishPreferenceEditing:YES'), 'closing Settings ends the editing of the list by asking'
print('PASS: closing Settings saves the list and ends its editing without asking')
assert 'if (![self.droppedFiles endEditing]) return NO;' in finish.split('} else {')[0] and finish.index('[self.droppedFiles abortEditing];') < finish.index('makeFirstResponder:nil'), 'Settings left open drops the list editing'
print('PASS: other steps with Settings open end the list editing as another cell does, and stop at its question; quitting asks nothing')
print('PASS: the first launch registers the rows of dropped files and does not save them')
# The Drag & Drop submenu of the Macros menu is moved once at launch, after the macros are read; a drop reads the rows only.
delegate = (root / 'Sources/App/TSAppDelegate.m').read_text(encoding='utf-8')
assert delegate.index('[macroMenu loadMacros];') < delegate.index('TSMoveDragAndDropMacros(SUD, TSDragAndDropMacroSets([MacrosPath stringByStandardizingPath], ^BOOL(NSData *data) { return macrosCheck(data, nil); },\n\t\t^BOOL(NSString *path) { return TSLibraryPathIsMissing(path); }));') < delegate.index('[[TSMacroMenuController sharedInstance] setupMainMacroMenu];'), 'the Drag & Drop macros moved at launch'
text_view = (root / 'Sources/Editor/TSTextView.m').read_text(encoding='latin-1')
assert 'getDragnDropMacroString' not in text_view and 'Drag & Drop"' not in text_view, 'a drop reads the macros'
print('PASS: the Drag & Drop macros are moved once at launch, and a drop reads the rows only')
result = run(); print(result.stdout, end=''); print(result.stderr, end='', file=sys.stderr)
assert result.returncode == 0, 'dropped file list test failed'
if '--mutations' in sys.argv:
    for name, (path, before, after, expected) in mutations.items():
        result = run((path, before, after))
        assert result.returncode != 0 and expected in result.stderr, (name, result.stdout[-2000:], result.stderr[-2000:])
        print('DETECTED', name)
