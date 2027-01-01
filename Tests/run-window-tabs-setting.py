#!/usr/bin/env python3
"""Open New Windows as Tabs (Settings > General): the item that follows macOS names its setting, and the
description says what happens with what is selected, in 12 languages.

Memory-only: no real settings domain is read or written and no window is shown. --mutations undoes single parts,
and the test must then fail."""
from pathlib import Path
import argparse, json, plistlib, shutil, subprocess, tempfile
from source_tree import include_args

p = argparse.ArgumentParser(); p.add_argument('--mutations', action='store_true'); args = p.parse_args()
r = Path(__file__).resolve().parents[1]
settings, interfaces = r / 'Sources/Settings', r / 'Resources/Interfaces'
languages = sorted(l.stem for l in interfaces.glob('*.lproj') if (l / 'SettingsCategories.strings').exists())
assert len(languages) == 12, languages
KEY = 'catalog.general.1.2.'


def strings(language):
    path = interfaces / f'{language}.lproj/SettingsCategories.strings'
    return json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(path)], check=True, capture_output=True).stdout)


# The words are those of macOS itself: the item of Desktop & Dock in System Settings and its values.
desktop = Path('/System/Library/ExtensionKit/Extensions/DesktopSettings.appex/Contents/Resources/Localizable.loctable')
system_language = {'Base': 'en', 'pt': 'pt_BR', 'pt-PT': 'pt_PT'}
if desktop.exists():
    panes = plistlib.loads(desktop.read_bytes())
    names = plistlib.loads(desktop.with_name('InfoPlist.loctable').read_bytes())
    for language in languages:
        s = strings(language); code = system_language.get(language, language); apple = panes[code]
        for key, name in (('never', 'Never'), ('full-screen', 'In Full Screen'), ('always', 'Always')):
            assert s[KEY + 'system.' + key] == apple[name], (language, key, apple[name])
            assert apple['Prefer tabs when opening documents'] in s[KEY + 'note.system-' + key], (language, key)
            assert names[code]['CFBundleDisplayName'] in s[KEY + 'note.system-' + key], (language, key, names[code]['CFBundleDisplayName'])
else:
    print('SKIP: macOS localizations not found')

# The description is refreshed by a choice, when the menu opens, and when TeXShop becomes active after System Settings.
preferences = (settings / 'TSPreferences.m').read_text()
chosen = preferences[preferences.index('- (IBAction)openAsTabsChanged:'):preferences.index('- (void)refreshWindowTabs')]
assert '[self refreshWindowTabs];' in chosen
refresh = preferences[preferences.index('- (void)refreshWindowTabs'):preferences.index('- (nullable NSTextField *)noteInRowOfControl:')]
assert 'NSWindow.userTabbingPreference' in refresh and 'noteInRowOfControl:_openAsTabsMatrix' in refresh
assert 'if (menu == _openAsTabsMatrix.menu) [self refreshWindowTabs];' in preferences
assert '_openAsTabsMatrix.menu.delegate = self;' in (settings / 'TSPreferences+Panes.m').read_text()
active = [l for l in (settings / 'TSSettingsPaneClassification.inc').read_text().split('\n') if 'NSApplicationDidBecomeActiveNotification' in l]
assert len(active) == 1 and '[weakPreferences refreshWindowTabs];' in active[0]

with tempfile.TemporaryDirectory(prefix='texshop-window-tabs-') as directory:
    d = Path(directory)
    original = settings / 'TSSettingsWindowTabs.m'
    command = ['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wextra', '-Werror', '-mmacosx-version-min=14.6', *include_args(r), '-framework', 'Cocoa',
               str(r / 'Tests/WindowTabsSetting.m'), str(original), str(settings / 'TSSettingsSearch.m'), str(settings / 'TSSettingsCategory.m'),
               str(r / 'Sources/App/globals.m'), '-o', str(d / 'probe')]

    def bundle_for(language):
        name = 'en' if language == 'Base' else language
        bundle = d / f'{language}.bundle'
        if not bundle.exists():
            resources = bundle / 'Contents/Resources' / f'{name}.lproj'; resources.mkdir(parents=True)
            (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'org.texshop.tests.window-tabs.' + name,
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

    if args.mutations:
        text = original.read_text()
        for name, old, new, failure in [
            ('system-name-fixed', 'case NSWindowUserTabbingPreferenceAlways: return @"catalog.general.1.2.system.always";', '', 'The system item names the setting of macOS'),
            ('system-note-fixed', 'case NSWindowUserTabbingPreferenceManual: return @"catalog.general.1.2.note.system-never";', '', 'The system description follows macOS'),
            ('choices-swapped', 'case TSWindowTabsNever: return @"catalog.general.1.2.note.never";', 'case TSWindowTabsNever: return @"catalog.general.1.2.note.always";', 'Never is described whatever macOS says'),
            ('unknown-kept', 'value == TSWindowTabsAlways || value == TSWindowTabsNever ? value : TSWindowTabsSystem', 'value', 'Another value counts as the system choice'),
            ('note-stale', 'if (note != nil) note.stringValue = text(TSWindowTabsNoteKey(choice, system));', 'if (note.stringValue.length == 0) note.stringValue = text(TSWindowTabsNoteKey(choice, system));', 'The system description follows macOS'),
        ]:
            assert text.count(old) == 1, (name, text.count(old))
            changed = d / 'TSSettingsWindowTabs.m'; changed.write_text(text.replace(old, new)); result = run(changed)
            assert result.returncode and 'FAIL: ' + failure in result.stderr, (name, result.returncode, result.stderr)
            print('DETECTED', name, flush=True)
        result = run(); assert result.returncode == 0; print('NORMAL CONTROL', result.stdout.strip(), flush=True)
print('window tabs setting: OK')
