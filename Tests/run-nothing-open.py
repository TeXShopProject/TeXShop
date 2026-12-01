#!/usr/bin/env python3
"""When Nothing Else Is Open (Settings > General): NoDocumentAction, carried over from MakeEmptyDocument, 12 languages.

Memory-only: no real settings domain is written and no window or dialog is shown."""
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


# The row heads Startup and Quit as a menu; the switch of earlier versions is gone with its action and outlet.
layout = (settings / 'TSSettingsCatalogLayout.inc').read_text()
general = layout[layout.index('@"id": @"group.general.0"'):layout.index('@"id": @"group.general.1"')]
assert '@{@"id": @"catalog.general.0.0", @"kind": @"popup", @"title": @"catalog.general.0.0.title", @"note": @"", @"unit": @"", @"indent": @0, @"controls": @[@"settings.nothing-open"]' in general
for path in [*sorted((r / 'Sources').rglob('*.[mh]')), *sorted((r / 'Sources').rglob('*.inc')), interfaces / 'Base.lproj/SettingsSource.xib']:
    text = path.read_text(errors='replace')
    for old in ['settings.238"', 'openEmptyButton', 'emptyButtonPressed']:
        assert old not in text, (path, old)
classification = (settings / 'TSSettingsPaneClassification.inc').read_text()
assert 'nothingOpen.identifier=@"settings.nothing-open";nothingOpen.target=preferences;nothingOpen.action=@selector(nothingOpenChosen:)' in classification
assert 'TSNothingOpenShow(self.nothingOpenPopup, TSNothingOpenActionInDefaults(defaults), NSBundle.mainBundle);' in (settings / 'TSSettingsPaneRefresh.inc').read_text()
preferences = (settings / 'TSPreferences.m').read_text()
assert 'TSNothingOpenWrite(SUD, (TSNothingOpenAction)sender.selectedTag);' in preferences
delegate = (r / 'Sources/App/TSAppDelegate.m').read_text()
untitled = delegate[delegate.index('- (BOOL)applicationShouldOpenUntitledFile:'):]
untitled = untitled[:untitled.index('\n}\n')]
assert 'TSNothingOpenShouldOpenUntitled(TSNothingOpenActionInDefaults(SUD)' in untitled
assert 'if (NSApp.modalWindow == nil)' in untitled and 'openDocument:nil' in untitled
# Not registered as a default: a registered value would hide MakeEmptyDocument of earlier versions.
factory = (r / 'Resources/Defaults/FactoryDefaults.plist').read_text()
assert 'NoDocumentAction' not in factory and re.search(r'<key>MakeEmptyDocument</key>\s*<string>YES</string>', factory)
search = (settings / 'TSSettingsSearchCatalog.inc').read_text()
for value in ['title', 'new', 'open', 'none']:
    assert f'@"row.catalog.general.0.0", @"SettingsCategories", @"catalog.general.0.0.{value}"' in search, value
project = (r / 'TeXShop.xcodeproj/project.pbxproj').read_text()
reference = re.search(r'(\w+) = \{isa = PBXFileReference; lastKnownFileType = sourcecode.c.objc; path = TSSettingsNothingOpen.m;', project).group(1)
build = re.search(r'(\w+) = \{isa = PBXBuildFile; fileRef = ' + reference + ';', project).group(1)
assert project.count(build) == 2, 'TSSettingsNothingOpen.m is compiled'

expected = {'Base': ('When Nothing Else Is Open', 'Create New Document', 'Show Open Dialog', 'Do Nothing'),
            'ja': ('何も開かれていなければ', '新規書類を作成', '“開く”ダイアログを表示', '何もしない')}
for language, values in expected.items():
    s = strings(language)
    assert tuple(s['catalog.general.0.0.' + k] for k in ('title', 'new', 'open', 'none')) == values, language
for language in languages:
    s = strings(language)
    values = [s['catalog.general.0.0.' + k] for k in ('title', 'new', 'open', 'none')]
    assert len(set(values)) == 4 and all(values), language
    if language != 'Base':
        assert values != list(expected['Base']), language

with tempfile.TemporaryDirectory(prefix='texshop-nothing-open-') as directory:
    d = Path(directory)
    original = settings / 'TSSettingsNothingOpen.m'
    command = ['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter', '-mmacosx-version-min=14.6',
               *include_args(r), '-framework', 'Cocoa', str(r / 'Tests/NothingOpen.m'), str(original), str(settings / 'TSSettingsSearch.m'),
               str(settings / 'TSSettingsCategory.m'), str(r / 'Sources/App/globals.m'), '-o', str(d / 'probe')]

    def bundle_for(language):
        name = 'en' if language == 'Base' else language
        bundle = d / f'{language}.bundle'
        if not bundle.exists():
            resources = bundle / 'Contents/Resources' / f'{name}.lproj'; resources.mkdir(parents=True)
            (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'org.texshop.tests.nothing-open.' + name,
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
        mutations = [
            ('carry-over-lost', 'return [defaults boolForKey:MakeEmptyDocumentKey] ? TSNothingOpenNewDocument : TSNothingOpenDoNothing;', 'return TSNothingOpenNewDocument;', 'MakeEmptyDocument NO does nothing'),
            ('range-unchecked', 'if (action >= TSNothingOpenNewDocument && action <= TSNothingOpenDoNothing) return action;', 'return action;', 'A value out of range falls back to MakeEmptyDocument'),
            ('old-key-unwritten', '[defaults setBool:action == TSNothingOpenNewDocument forKey:MakeEmptyDocumentKey];', ';', 'A new document writes 0 and YES'),
            ('panel-writes-yes', '[defaults setBool:action == TSNothingOpenNewDocument forKey:MakeEmptyDocumentKey];', '[defaults setBool:action != TSNothingOpenDoNothing forKey:MakeEmptyDocumentKey];', 'The Open dialog writes 1, and NO for earlier versions'),
            ('panel-inside', 'dispatch_async(dispatch_get_main_queue(), showOpenPanel);', 'showOpenPanel();', 'The Open dialog is not shown inside AppKit'),
            ('panel-never', 'dispatch_async(dispatch_get_main_queue(), showOpenPanel);', ';', 'The Open dialog is shown once AppKit'),
            ('panel-untitled', 'dispatch_async(dispatch_get_main_queue(), showOpenPanel);\n            return NO;', 'dispatch_async(dispatch_get_main_queue(), showOpenPanel);\n            return YES;', 'The Open dialog: no untitled document'),
            ('menu-order', '@[@"catalog.general.0.0.new", @"catalog.general.0.0.open", @"catalog.general.0.0.none"]', '@[@"catalog.general.0.0.open", @"catalog.general.0.0.new", @"catalog.general.0.0.none"]', 'The choices in order, tagged by value'),
            ('menu-grows', 'if (popup.numberOfItems != (NSInteger)keys.count) {\n        [popup removeAllItems];', 'if (YES) {', 'Showing again selects without adding items'),
        ]
        for name, old, new, failure in mutations:
            assert text.count(old) == 1, (name, text.count(old))
            changed = d / 'TSSettingsNothingOpen.m'; changed.write_text(text.replace(old, new)); result = run(changed)
            assert result.returncode and 'FAIL: ' + failure in result.stderr, (name, result.returncode, result.stderr)
            print('DETECTED', name, flush=True)
        result = run(); assert result.returncode == 0; print('NORMAL CONTROL', result.stdout.strip(), flush=True)
print('nothing open: OK')
