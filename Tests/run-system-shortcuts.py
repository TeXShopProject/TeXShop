#!/usr/bin/env python3
"""Shortcuts of macOS that take a TeXShop command's key: read from macOS (fixtures here, never the Mac's own),
left out of the menu while Settings › Keyboard keeps the key and says which shortcut of macOS has it.

No TeXShop launch, real preference writes or input-source selection changes; nothing is shown on screen."""
from pathlib import Path
from shortcut_sources import production_source
from source_tree import include_args
import argparse, json, re, subprocess, tempfile

p = argparse.ArgumentParser(); p.add_argument('--mutations', action='store_true'); args = p.parse_args()
root = Path(__file__).resolve().parents[1]
read = lambda path: (root / path).read_text(encoding='utf-8', errors='replace')
pane, store, delegate, keyboard = read('Sources/Shortcuts/TSShortcutPaneController.m'), read('Sources/Shortcuts/TSShortcutStore.m'), read('Sources/App/TSAppDelegate.m'), read('Sources/Shortcuts/TSKeyboardShortcuts.m')

def method(text, head):
    start = text.index(head); return text[start:text.index('\n}\n', start)]

# Only the application reads the shortcuts of macOS, at launch; tests and other tools see none.
launch = method(delegate, '- (void)applicationDidFinishLaunching:')
assert launch.index('[TSSystemShortcuts useSystemShortcuts];') < launch.index('startAfterLaunchWithConfiguration:')
# Back from System Settings, and when Settings opens, the shortcuts are read again and the menus follow.
assert 'selector:@selector(refreshForSystemShortcuts) name:NSApplicationDidBecomeActiveNotification' in keyboard
assert 'if ([TSSystemShortcuts reload] && self.store != nil) [self refreshMenuAndMacros];' in keyboard
assert '- (void)viewWillAppear { [super viewWillAppear]; [self.shortcuts refreshForSystemShortcuts]; }' in pane
# Settings › Keyboard: the warning line under the command, in the list and in key search, and the status line with
# the link to System Settings and the group to choose there.
assert 'return reason != nil ? [self cellWithLabel:label warning:reason] : label;' in pane
assert 'return [self inactiveReasonForMatch:match] ?: [self systemReasonForCommand:match.command];' in pane
status = method(pane, '- (void)updateStatus')
assert 'if (system != nil) error = [self systemReasonForCommand:command];' in status
assert 'system != nil || (error == nil && self.editingCommand == nil && [self selectedRowCannotChange])' in status
assert 'NSLocalizedString(@"Choose “%@” in the sidebar.", @""), system.category' in status
# The warning has its line; the guide, the arrow and the link the next (run-shortcut-pane.py measures them).
assert '[self placeSystemSettingsLinkAfterGuide:system != nil && showGuide];' in status
assert 'self.recorder.removeButton.hidden = shown.key.length == 0;' in pane
for text in ['This shortcut does not reach TeXShop because macOS uses it for “%@”.', 'This shortcut does not reach TeXShop because macOS uses it.']:
    assert f'NSLocalizedString(@"{text}", @"")' in pane

# The three strings in every language, with the placeholder kept.
keys = ['This shortcut does not reach TeXShop because macOS uses it for “%@”.', 'This shortcut does not reach TeXShop because macOS uses it.',
        'Choose “%@” in the sidebar.']
languages = sorted(l.parent.name for l in (root / 'Resources/Interfaces').glob('*.lproj/Localizable.strings') if 'To change it in System Settings, choose “App Shortcuts” in the sidebar.' in l.read_text())
assert len(languages) == 12, languages
for language in languages:
    strings = json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(root / 'Resources/Interfaces' / language / 'Localizable.strings')], check=True, capture_output=True).stdout)
    for key in keys:
        assert key in strings and strings[key].count('%@') == key.count('%@'), (language, key)
    assert 'TeXShop' in strings[keys[0]] and 'macOS' in strings[keys[0]], language
ja = json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(root / 'Resources/Interfaces/ja.lproj/Localizable.strings')], check=True, capture_output=True).stdout)
assert ja[keys[0]] == 'macOSの「%@」と重なるため、TeXShopに届きません。'
assert ja[keys[2]] == 'サイドバーで「%@」を選びます。'
assert not any('To change it in System Settings, choose “%@” in the sidebar.' in (root / 'Resources/Interfaces' / l / 'Localizable.strings').read_text() for l in languages)

with tempfile.TemporaryDirectory(prefix='texshop-system-shortcuts-') as td:
    d = Path(td); production = production_source(root)

    def run(text):
        (d / 'TSKeyboardShortcuts.m').write_text(text)
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'Carbon', '-I', td, *include_args(root), '-I', str(root / 'Tests'),
                        str(root / 'Tests/SystemShortcuts.m'), str(root / 'Sources/Settings/TSPrefPaneLayout.m'), '-o', str(d / 'probe')], check=True)
        return subprocess.run([str(d / 'probe')], capture_output=True, text=True, timeout=120)

    result = run(production); print(result.stdout.strip(), result.stderr.strip()); assert result.returncode == 0
    if args.mutations:
        for name, old, new, failure in [
            ('control-as-command', '((modifiers & controlKey) ? NSEventModifierFlagControl : 0)', '((modifiers & controlKey) ? NSEventModifierFlagCommand : 0)', 'Control-2 of macOS is the key ⌃2 of a menu item'),
            ('no-layout-spellings', '    return TSEventBindings(event, plain);', '    return @[TSBinding(ignoring, flags)];', 'Shift-Command-/ is also ⌘? on a US layout'),
            ('globe-character-counts', '    if (carbonModifiers & TSCarbonGlobe) return @[];', '', 'A character key with the Globe key takes no key of TeXShop'),
            ('saved-ignored', '            if (found || saved[number.stringValue] || [item[@"enabled"] isEqual:@NO]) return;', '            if (found || [item[@"enabled"] isEqual:@NO]) return;', 'A shortcut given another key no longer has its default'),
            ('windows-counted', '        if ([english[1] isEqual:@"Windows"]) continue;', '', 'Only turned-on shortcuts that System Settings names count'),
            ('disabled-counted', "        if (![hotKey isKindOfClass:NSDictionary.class] || ![hotKey[(__bridge NSString *)kHISymbolicHotKeyEnabled] boolValue]) continue;", "        if (![hotKey isKindOfClass:NSDictionary.class]) continue;", 'Only turned-on shortcuts that System Settings names count'),
            ('menu-keeps-key', '        [takenKeys setObject:command.item.keyEquivalent forKey:command.item];\n        command.item.keyEquivalent = @"";\n', '        [takenKeys setObject:command.item.keyEquivalent forKey:command.item];\n', 'The menu does not show a key macOS takes'),
            ('settings-loses-key', '    if (held != nil) return held;', '', 'Settings keeps the key as the command\'s'),
            ('key-not-reserved', '        if (item.keyEquivalent.length == 0 && ![self.systemTaken objectForKey:item]) { return; }', '        if (item.keyEquivalent.length == 0) { return; }', 'Another command cannot take the key the command keeps'),
            ('change-unseen', '    return ![previous.entries isEqual:entries] || ![previous.layout isEqual:current.layout];', '    return ![previous.layout isEqual:current.layout];', 'Turning the shortcut of macOS off is a change'),
            ('layout-unseen', '    return ![previous.entries isEqual:entries] || ![previous.layout isEqual:current.layout];', '    return ![previous.entries isEqual:entries];', 'Another keyboard layout is a change'),
            ('layout-cached', '    else if (![TSCurrentSystemShortcuts.layout isEqual:layout]) TSCurrentSystemShortcuts = [self shortcutsFromEntries:TSCurrentSystemShortcuts.entries];', '', 'Back on the US layout without reading macOS again'),
            ('alternate-shown', '            partner.keyEquivalent = @"";\n', '', 'The alternate stays one line with the item whose key macOS takes'),
            ('item-before-alternate', '        while (first > 0 && [menu itemAtIndex:first].isAlternate) first--;\n', '', 'When macOS takes the alternate\'s key, the item gives up showing its key too'),
            ('held-key-dead', '        if (held != nil && held.shortcut == nil && !item.keyEquivalent.length && [pressed containsObject:held.binding]) return item;', '', 'The alternate\'s key still finds it'),
            ('held-warns', 'initWithBinding:[self shownBindingForCommand:command] shortcut:nil]', 'initWithBinding:[self shownBindingForCommand:command] shortcut:[taken objectForKey:item].shortcut]', 'The alternate keeps its key in Settings, with no warning'),
            ('monitor-skips', '    return [NSApp sendAction:item.action to:item.target from:item];', '    return NO;', 'The alternate\'s key still does its command'),
            ('help-by-place', '        NSArray *bindings = character.length && !(modifiers & TSCarbonGlobe) ? TSSystemShortcutCharacterBindings(character, modifiers, data, type)', '        NSArray *bindings = NO ? TSSystemShortcutCharacterBindings(character, modifiers, data, type)', 'On a French layout Zoom In keeps ⇧⌘='),
            ('help-no-character', '            if (character.length) entry[@"character"] = character;', '', 'Show Help menu has the character of its default key'),
            ('help-saved-character-ignored', '        return c > 0x20 && c < 0x7f ? [NSString stringWithCharacters:&c length:1].lowercaseString : nil;', '        return c > 0x20 && c < 0x7f ? @"/" : nil;', 'Show Help menu given another key has that key'),
            ('help-function-key-character', '        return c > 0x20 && c < 0x7f ? [NSString stringWithCharacters:&c length:1].lowercaseString : nil;', '        return [NSString stringWithCharacters:&c length:1];', 'Show Help menu on a key without a character'),
            ('help-unshifted-only', "        for (NSNumber *needed in @[@0, @(shift), @(option), @(shift | option)]) {", "        for (NSNumber *needed in @[@0]) {", 'On a French layout Show Help menu is ⇧⌘:'),
            ('help-shifted-only', "        for (NSNumber *needed in @[@0, @(shift), @(option), @(shift | option)]) {", "        for (NSNumber *needed in @[@(shift)]) {", 'On a US layout Show Help menu is ⇧⌘/'),
            ('help-any-key', "            if (smaller || ![TSRestorationCharacters(layout, code, flags, keyboardType) isEqual:character]) continue;", "            if (smaller) continue;", 'On a French layout Show Help menu is not ⇧⌘='),
            ('next-window-no-option', "        for (NSNumber *needed in @[@0, @(shift), @(option), @(shift | option)]) {", "        for (NSNumber *needed in @[@0, @(shift)]) {", 'On a German layout Move focus to next window given @ is ⌥⌘L'),
            ('next-window-needed-modifiers-dropped', "TSSystemShortcutBindings(code, carbonModifiers | TSCarbonFromFlags(flags), layout, keyboardType)", "TSSystemShortcutBindings(code, carbonModifiers, layout, keyboardType)", 'On a US layout Move focus to next window given @ is ⇧⌘2'),
            ('next-window-by-place', "        if (number != nil && [TSCharacterShortcuts() containsObject:number]) {", "        if ([number isEqual:@98]) {", 'Move focus to next window has the character of its key'),
            ('next-window-extra-modifiers', "            for (NSNumber *found in typing) if ((found.unsignedIntegerValue & flags) == found.unsignedIntegerValue) smaller = YES;", "", 'On a US layout Move focus to next window is ⌘` alone'),
            ('help-control-key-counted', '        if (first < 0x20 || first == 0x7f) continue;', '', 'On a US layout ⌘/ without Shift is not Show Help menu'),
            ('help-dead-key-dropped', "        unichar first = plain.length == 1 ? [plain characterAtIndex:0] : 0x20;", "        unichar first = plain.length == 1 ? [plain characterAtIndex:0] : 0;", 'A dead key that types the character of Show Help menu with Shift is its key'),
            ('macro-misses-taken', '        if (item.submenu || item.action == TSMacroAction() || (!item.keyEquivalent.length && !taken)) return;', '        if (item.submenu || item.action == TSMacroAction() || !item.keyEquivalent.length) return;', 'A macro meets the key macOS takes as the command\'s'),
        ]:
            assert production.count(old) == 1, (name, production.count(old))
            result = run(production.replace(old, new))
            assert result.returncode and 'FAIL: ' + failure in result.stderr, (name, result.stdout, result.stderr)
            print('DETECTED', name, flush=True)
        assert run(production).returncode == 0; print('NORMAL CONTROL')
print('system shortcuts: OK')
