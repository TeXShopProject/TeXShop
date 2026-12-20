#!/usr/bin/env python3
"""The two settings of When a Document Opens added for Issue #117 are wired end to end.

- General: Show full path in window titles is a switch (settings.full-path-titles) that writes ShowFullPathEnabled,
  and is shown from it; the FullPath item of a document no longer writes it.
- Preview: Appearance is a menu (settings.preview-appearance) of System, Light and Dark that writes
  TSPreviewAppearanceMode, and is shown from it; the Appearance items of documents no longer write it.
- Both rows are in the catalog layout and found by Search Settings, and their words are in all 12 languages.

--mutation NAME breaks one link, and the check must fail.
"""
import argparse, re, sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
FILES = {
    'layout': 'Sources/Settings/TSSettingsCatalogLayout.inc',
    'search': 'Sources/Settings/TSSettingsSearchCatalog.inc',
    'make': 'Sources/Settings/TSSettingsPaneClassification.inc',
    'refresh': 'Sources/Settings/TSSettingsPaneRefresh.inc',
    'prefs': 'Sources/Settings/TSPreferences.m',
    'doc': 'Sources/Document/TSDocument.m',
    'theme': 'Sources/Editor/TSDocument-WindowTheme.m',
}
MUTATIONS = {
    'switch-writes-nothing': ('prefs', '    [SUD setBool:sender.state == NSControlStateValueOn forKey:ShowFullPathEnabledKey];\n', ''),
    'menu-writes-nothing': ('prefs', '        [SUD setInteger:mode forKey:TSPreviewAppearanceModeKey];\n', ''),
    'switch-not-shown': ('refresh', '    self.fullPathTitlesButton.state = [defaults boolForKey:ShowFullPathEnabledKey]', '    self.fullPathTitlesButton.state = NO'),
    'row-not-searched': ('search', '@"row.catalog.general.7.0", @"SettingsCategories", @"catalog.general.7.0.title"', '@"row.catalog.general.7.0", @"SettingsCategories", @"catalog.general.1.2.title"'),
    'document-writes-full-path': ('doc', '    showFullPath = ! showFullPath;\n', '    showFullPath = ! showFullPath;\n\t[SUD setBool:showFullPath forKey:ShowFullPathEnabledKey];\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
texts = {k: (root / v).read_text(encoding='utf-8') for k, v in FILES.items()}
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    assert texts[which].count(old) == 1, args.mutation
    texts[which] = texts[which].replace(old, new)

problems = []
def need(which, snippet, why):
    if snippet not in texts[which]:
        problems.append(f'{FILES[which]}: {why}')

need('layout', '@{@"id": @"group.general.7", @"title": @"group.general.7.title", @"rows": @[@{@"id": @"catalog.general.7.0", @"kind": @"switch", @"title": @"catalog.general.7.0.title", @"note": @"", @"unit": @"", @"indent": @0, @"controls": @[@"settings.full-path-titles"]',
     'General has the group When a Document Opens with the switch')
need('layout', '@{@"id": @"catalog.preview.0.9", @"kind": @"popup", @"title": @"catalog.preview.0.9.title", @"note": @"", @"unit": @"", @"indent": @0, @"controls": @[@"settings.preview-appearance"]',
     'Preview has the Appearance menu under When a Document Opens')
group_general = texts['layout'].index('@"id": @"general"')
group7 = texts['layout'].index('@"group.general.7"')
if not (texts['layout'].index('@"group.general.1"', group_general) < group7 < texts['layout'].index('@"group.general.2"', group_general)):
    problems.append('the group comes after Windows in General')
need('search', 'add(TSSettingsCategoryGeneral, @"heading.group.general.7", @"SettingsCategories", @"group.general.7.title", TSSettingsSearchWeightHeading);', 'the group is found')
need('search', 'add(TSSettingsCategoryGeneral, @"row.catalog.general.7.0", @"SettingsCategories", @"catalog.general.7.0.title", TSSettingsSearchWeightLabel);', 'the switch is found')
need('search', 'add(TSSettingsCategoryPreview, @"row.catalog.preview.0.9", @"SettingsCategories", @"catalog.preview.0.9.title", TSSettingsSearchWeightLabel);', 'the menu is found')
for choice in ('system', 'light', 'dark'):
    need('search', f'@"row.catalog.preview.0.9", @"SettingsCategories", @"catalog.preview.0.9.{choice}", TSSettingsSearchWeightChoice);', f'the choice {choice} is found')
need('make', 'fullPathTitles.identifier=@"settings.full-path-titles";preferences.fullPathTitlesButton=fullPathTitles;views[@"settings.full-path-titles"]=fullPathTitles;', 'the switch is made')
need('make', '@selector(fullPathTitlesChanged:)', 'the switch has its action')
need('make', 'previewAppearance.identifier=@"settings.preview-appearance";previewAppearance.target=preferences;previewAppearance.action=@selector(previewAppearanceChosen:);preferences.previewAppearancePopup=previewAppearance;', 'the menu is made with its action')
need('prefs', '- (IBAction)fullPathTitlesChanged:(NSButton *)sender\n{\n    [SUD setBool:sender.state == NSControlStateValueOn forKey:ShowFullPathEnabledKey];\n}', 'the switch writes ShowFullPathEnabled')
need('prefs', '    if (mode >= TSPreviewAppearanceSystem && mode <= TSPreviewAppearanceDark)\n        [SUD setInteger:mode forKey:TSPreviewAppearanceModeKey];\n', 'the menu writes TSPreviewAppearanceMode')
need('refresh', '    self.fullPathTitlesButton.state = [defaults boolForKey:ShowFullPathEnabledKey] ? NSControlStateValueOn : NSControlStateValueOff;', 'the switch shows ShowFullPathEnabled')
need('refresh', '    NSInteger appearance = [defaults integerForKey:TSPreviewAppearanceModeKey];\n    [appearancePopup selectItemWithTag:', 'the menu shows TSPreviewAppearanceMode')
need('refresh', '@[@"catalog.preview.0.9.system", @"catalog.preview.0.9.light", @"catalog.preview.0.9.dark"]', 'the menu lists System, Light and Dark in the order of the tags')
need('doc', '\tshowFullPath = [SUD boolForKey:ShowFullPathEnabledKey];', 'a document opens with ShowFullPathEnabled')
# Only Settings writes the two settings.
for which in ('doc', 'theme'):
    if re.search(r'\[SUD setBool: ?[^\]]*ShowFullPathEnabledKey\]', texts[which]):
        problems.append(f'{FILES[which]}: a document writes ShowFullPathEnabled')
    if re.search(r'\[SUD setInteger: ?[^\]]*TSPreviewAppearanceModeKey\]', texts[which]):
        problems.append(f'{FILES[which]}: a document writes TSPreviewAppearanceMode')
# The words, in every language.
keys = ['group.general.7.title', 'catalog.general.7.0.title', 'catalog.preview.0.9.title',
        'catalog.preview.0.9.system', 'catalog.preview.0.9.light', 'catalog.preview.0.9.dark']
languages = sorted(p.parent.name for p in (root / 'Resources/Interfaces').glob('*.lproj/SettingsCategories.strings'))
if len(languages) != 12:
    problems.append(f'12 languages expected, found {len(languages)}')
for path in sorted((root / 'Resources/Interfaces').glob('*.lproj/SettingsCategories.strings')):
    strings = path.read_text(encoding='utf-8')
    for key in keys:
        m = re.search(r'^"' + re.escape(key) + r'" = "(.+)";$', strings, re.M)
        if not m:
            problems.append(f'{path.parent.name}: missing {key}')
    general = re.search(r'^"group\.general\.7\.title" = "(.+)";$', strings, re.M)
    preview = re.search(r'^"group\.preview\.6\.title" = "(.+)";$', strings, re.M)
    if general and preview and general.group(1) != preview.group(1):
        problems.append(f'{path.parent.name}: the group of General is named as the group of Preview')

for p in problems:
    print('FAIL:', p)
if args.mutation:
    print(f'mutation {args.mutation}: ' + ('detected' if problems else 'NOT detected'))
    sys.exit(0 if problems else 1)
if problems:
    sys.exit(1)
print('PASS: Show full path in window titles and Appearance under When a Document Opens are wired, found and translated')
