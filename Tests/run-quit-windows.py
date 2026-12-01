#!/usr/bin/env python3
"""Windows When Quitting (Settings > General): NSQuitAlwaysKeepsWindows, the description, 12 languages.

Memory-only: no real settings domain is written and no window is shown."""
from pathlib import Path
import argparse, json, plistlib, re, shutil, subprocess, tempfile
from source_tree import include_args

p = argparse.ArgumentParser(); p.add_argument('--mutations', action='store_true'); args = p.parse_args()
r = Path(__file__).resolve().parents[1]
settings = r / 'Sources/Settings'
interfaces = r / 'Resources/Interfaces'
languages = sorted(l.stem for l in interfaces.glob('*.lproj') if (l / 'SettingsCategories.strings').exists())
assert len(languages) == 12, languages


def strings(language):
    path = interfaces / f'{language}.lproj/SettingsCategories.strings'
    return json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(path)], check=True, capture_output=True).stdout)


# The row heads the renamed Startup and Quit group; search finds its name, choices and descriptions.
layout = (settings / 'TSSettingsCatalogLayout.inc').read_text()
general = layout[layout.index('@"id": @"group.general.0"'):layout.index('@"id": @"group.general.1"')]
rows = re.findall(r'@"id": @"(catalog\.general\.[0-9.]+)"', general)
assert rows == ['catalog.general.0.0', 'catalog.general.0.2'], rows
assert '@"controls": @[@"settings.quit-windows"]' in general and '@"kind": @"popup"' in general
search = (settings / 'TSSettingsSearchCatalog.inc').read_text()
for value in ['system.close', 'system.keep']:
    assert f'addFormat(TSSettingsCategoryGeneral, @"row.catalog.general.0.2", @"SettingsCategories", @"catalog.general.0.2.system", @"catalog.general.0.2.{value}"' in search, value
for key in ['title', 'keep', 'close', 'note.system-closes', 'note.system-keeps', 'note.closes', 'note.keeps', 'note.restore-off']:
    assert f'@"row.catalog.general.0.2", @"SettingsCategories", @"catalog.general.0.2.{key}"' in search, key
expected_group = {'Base': 'Startup and Quit', 'ja': '起動と終了'}
expected_title = {'Base': 'Windows When Quitting', 'ja': '終了するときのウインドウ'}
expected_items = {'Base': ('Use System Setting (%@)', 'Close', 'Keep', 'Keep and Reopen at Next Launch', 'Close'),
                  'ja': ('システム設定に従う（%@）', '閉じる', '残す', '残して次の起動で開き直す', '閉じる')}
for language, value in expected_group.items(): assert strings(language)['group.general.0.title'] == value, language
for language, value in expected_title.items(): assert strings(language)['catalog.general.0.2.title'] == value, language
for language, items in expected_items.items():
    s = strings(language)
    assert tuple(s['catalog.general.0.2.' + k] for k in ('system', 'system.close', 'system.keep', 'keep', 'close')) == items, language

# The descriptions use the words of macOS itself: the Option menu item of Quit (AppKit) and the item of
# Desktop & Dock in System Settings, as localized on this Mac.
appkit = Path('/System/Library/Frameworks/AppKit.framework/Resources/MenuCommands.loctable')
desktop = Path('/System/Library/ExtensionKit/Extensions/DesktopSettings.appex/Contents/Resources/Localizable.loctable')
system_language = {'Base': 'en', 'pt': 'pt_BR', 'pt-PT': 'pt_PT'}
if appkit.exists() and desktop.exists():
    menus = plistlib.loads(appkit.read_bytes()); panes = plistlib.loads(desktop.read_bytes())
    for language in languages:
        s = strings(language); apple = panes[system_language.get(language, language)]
        item = apple['Close windows when quitting an application']
        for key in ('note.system-closes', 'note.system-keeps'):
            assert item in s['catalog.general.0.2.' + key], (language, key, item)
        dock = apple.get('Desktop & Dock') or plistlib.loads(desktop.with_name('InfoPlist.loctable').read_bytes())[system_language.get(language, language)]['CFBundleDisplayName']
        assert dock in s['catalog.general.0.2.note.system-closes'], (language, dock)
    english = strings('Base'); japanese = strings('ja')
    assert 'closes all windows' in english['catalog.general.0.2.note.closes'] and 'Close All Windows' in menus['en']['Quit and Close All Windows']
    assert 'keeps the windows' in english['catalog.general.0.2.note.keeps'] and 'Keep Windows' in menus['en']['Quit and Keep Windows']
    assert 'ウインドウをすべて閉じ' in japanese['catalog.general.0.2.note.closes'] and 'ウインドウをすべて閉じる' in menus['ja']['Quit and Close All Windows']
    assert '保持' in japanese['catalog.general.0.2.note.keeps'] and '保持' in menus['ja']['Quit and Keep Windows']
else:
    print('SKIP: macOS localizations not found')

# AppKit keeps the value it read first (when the TeXShop menu is shown, for instance) until TeXShop quits; measured
# on macOS 27.2 with a probe application. A choice therefore counts from the next launch, and the row has the
# "after you restart" note of Settings (its conditions: run-settings-change-notes.py).
notes = (settings / 'TSSettingsChangeNote.m').read_text()
assert '@"general":@[rule(@"general",TSQuitAlwaysKeepsWindowsKey,@"row.catalog.general.0.2",restart,TSSettingsNoteQuitWindows,YES,' in notes
assert 'TSSettingsRememberLaunchValue(TSQuitAlwaysKeepsWindowsKey,' in (r / 'Sources/App/TSAppDelegate.m').read_text()
# TeXShop's own value is read from its domain alone: -objectForKey: would also see the one for every application.
preferences = (settings / 'TSPreferences.m').read_text()
refresh = preferences[preferences.index('- (void)refreshQuitWindows'):preferences.index('- (IBAction)checkForUpdatesFromSettings')]
chosen = preferences[preferences.index('- (IBAction)quitWindowsChosen:'):preferences.index('- (void)refreshQuitWindows')]
assert 'recordUserChangeForKey:TSQuitAlwaysKeepsWindowsKey previousValue:previous' in chosen and '[self.settingsChangeNotes refreshRestartNotes];' in refresh
assert 'persistentDomainForName:TSPreferencesDomainName()' in refresh and 'persistentDomainForName:NSGlobalDomain' in refresh
assert 'TSSettingsLaunchValues()[RestoreWindowsKey]' in refresh and 'objectForKey' not in refresh
assert 'TSSettingsRememberLaunchValue(RestoreWindowsKey, @(TSRestoresWindows()));' in (r / 'Sources/App/TSAppDelegate.m').read_text()
# Not registered as a default: a registered value would hide the system one.
assert 'NSQuitAlwaysKeepsWindows' not in (r / 'Resources/Defaults/FactoryDefaults.plist').read_text()

with tempfile.TemporaryDirectory(prefix='texshop-quit-windows-') as directory:
    d = Path(directory)
    original = settings / 'TSSettingsQuitWindows.m'
    command = ['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter', '-mmacosx-version-min=14.6',
               *include_args(r), '-framework', 'Cocoa', str(r / 'Tests/QuitWindows.m'), str(original), '-o', str(d / 'probe')]

    def bundle_for(language):
        name = 'en' if language == 'Base' else language
        bundle = d / f'{language}.bundle'
        if not bundle.exists():
            resources = bundle / 'Contents/Resources' / f'{name}.lproj'; resources.mkdir(parents=True)
            (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'org.texshop.tests.quit-windows.' + name,
                'CFBundlePackageType': 'BNDL', 'CFBundleDevelopmentRegion': name, 'CFBundleLocalizations': [name]}))
            shutil.copy2(interfaces / f'{language}.lproj/SettingsCategories.strings', resources / 'SettingsCategories.strings')
        return bundle

    def run(source=None, language='Base'):
        subprocess.run([str(source) if x == str(original) and source else x for x in command], check=True)
        return subprocess.run([str(d / 'probe'), str(bundle_for(language))], capture_output=True, text=True, timeout=60)

    subprocess.run(command, check=True)
    for language in languages:
        result = subprocess.run([str(d / 'probe'), str(bundle_for(language))], capture_output=True, text=True, timeout=60)
        print(language, result.stdout.strip(), result.stderr.strip(), flush=True)
        assert result.returncode == 0, language

    # Search Settings, with the strings of each language.
    search = ['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wextra', '-Werror', '-mmacosx-version-min=14.6', *include_args(r), '-framework', 'Cocoa',
              str(r / 'Tests/QuitWindowsSearch.m'), str(settings / 'TSSettingsSearch.m'), str(settings / 'TSSettingsCategory.m'), str(r / 'Sources/App/globals.m'), '-o', str(d / 'search')]
    subprocess.run(search, check=True)
    for language in languages:
        result = subprocess.run([str(d / 'search'), str(bundle_for(language))], capture_output=True, text=True, timeout=60)
        print(language, result.stdout.strip(), result.stderr.strip(), flush=True)
        assert result.returncode == 0, language

    if args.mutations:
        text = original.read_text()
        mutations = [
            ('keep-writes-no', '[defaults setBool:YES forKey:TSQuitAlwaysKeepsWindowsKey]', '[defaults setBool:NO forKey:TSQuitAlwaysKeepsWindowsKey]', 'Keep writes YES'),
            ('system-writes-no', 'default: [defaults removeObjectForKey:TSQuitAlwaysKeepsWindowsKey]', 'default: [defaults setBool:NO forKey:TSQuitAlwaysKeepsWindowsKey]', 'The system choice removes the value'),
            ('system-default-keeps', 'return [TSQuitWindowsValue(globalDomain) boolValue];', 'return TSQuitWindowsValue(globalDomain) ? [TSQuitWindowsValue(globalDomain) boolValue] : YES;', 'Without a system value macOS closes windows'),
            ('same-note', 'case TSQuitWindowsClose: return @"catalog.general.0.2.note.keeps";', 'case TSQuitWindowsClose: return @"catalog.general.0.2.note.closes";', 'Close: Option-Command-Q keeps'),
            ('restore-ignored', 'if (!restoresWindows) return @"catalog.general.0.2.note.restore-off";', '', 'RestoreWindows off replaces every description'),
            ('never-dimmed', 'popup.enabled = restoresWindows;', 'popup.enabled = YES;', 'RestoreWindows off dims the menu'),
            ('note-dimmed', 'note.enabled = YES;', 'note.enabled = popup.enabled;', 'The description of the dimmed menu stays readable'),
            ('titles-stale', 'for (NSUInteger i = 0; i < titles.count; i++) [popup itemAtIndex:(NSInteger)i].title = titles[i];', ';', 'The system item follows a change in System Settings'),
        ]
        for name, old, new, failure in mutations:
            assert text.count(old) == 1, (name, text.count(old))
            changed = d / 'TSSettingsQuitWindows.m'; changed.write_text(text.replace(old, new)); result = run(changed)
            assert result.returncode and 'FAIL: ' + failure in result.stderr, (name, result.returncode, result.stderr)
            print('DETECTED', name, flush=True)
        result = run(); assert result.returncode == 0; print('NORMAL CONTROL', result.stdout.strip(), flush=True)
print('quit windows: OK')
