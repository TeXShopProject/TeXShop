#!/usr/bin/env python3
"""Themes added to TeXShop reach the Themes folder of earlier users, and a theme of the user's own is never replaced.

1. TSDeliverBundledThemes, compiled unchanged with TSLibraryRepair and TSThemeFileStore, on folders in a temporary
   folder:
   - a folder made with all of TeXShop's themes: every theme counts as copied, nothing is written, nothing is the user's;
   - a folder of an earlier version (the themes of 6.00, some changed by the user, one removed): the new themes are
     copied byte for byte, the old ones count as copied and the removed one is not brought back;
   - themes of the user's own named as new ones (in another case, too): kept as they are, and their names are the
     user's; the other new themes are copied;
   - a second run changes nothing; a copied theme the user removed is not brought back; when the user's theme with a
     name of TeXShop's is gone, TeXShop's theme is copied and the name is TeXShop's again;
   - a folder that cannot be written: nothing counts as copied, and the next run copies the themes; a folder that is
     not there is not made.
   The lists are kept in the folder itself (a hidden record), so they go with it: at launch the record is read and
   written there, and a folder copied elsewhere with its record keeps an edited copy of a new theme as TeXShop's.
2. The names of the user's own: TSBundledThemeNameIsUsersOwnInDirectory reads them from the record, in any case; the
   color updates of TeXShop's themes leave such a theme alone; the theme list (TSSettingsThemeList) lists it as the
   user's, and does not list the record.
3. The places that take a theme of TeXShop's by its name go through TSBundledThemePath, and the copy runs at launch
   before the repair of the settings files and before the color updates.
4. The fourteen themes based on CotEditor's are bundled, say so in a comment, and their license is in the application
   (Resources/Licenses, a folder of the Xcode project) and in the credits of every language.

No window is opened, and no setting is read or written.

  --mutations  break one rule at a time and check that the test notices
"""
from pathlib import Path
import argparse, json, os, plistlib, re, shutil, subprocess, sys, tempfile
sys.path.insert(0, str(Path(__file__).resolve().parent))
from source_tree import include_args

ROOT = Path(__file__).resolve().parents[1]
THEMES = ROOT / 'Resources/TeXShop/Themes'
SUPPORT = 'Sources/Editor/TSColorSupport.m'
REPAIR = 'Sources/App/TSLibraryRepair.m'
LIST = 'Sources/Settings/TSSettingsThemeList.m'
DELEGATE = 'Sources/App/TSAppDelegate.m'
WINDOWTHEME = 'Sources/Editor/TSWindowTheme.m'
PREFCOLOR = 'Sources/Settings/TSPreferences-Color.m'
SOURCES = (SUPPORT, REPAIR, LIST, DELEGATE, WINDOWTHEME, PREFCOLOR)
OLD = ['DarkTheme', 'Dracula', 'GLG-Lite', 'LiteTheme', 'Manteuffel', 'PreTeXt-Dark', 'SolarizedDark', 'SolarizedLite',
       'TransparentTheme']
COTEDITOR = ['Anura', 'Anura (Dark)', 'Classic', 'Classic (Dark)', 'Dendrobates', 'Dendrobates (Dark)', 'Kawazu', 'Lakritz',
             'Mono', 'Note', 'Printen', 'Pulse', 'Resinifictrix', 'Resinifictrix (Dark)']
LANGUAGES = ['de', 'en', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN']

MUTATIONS = {
    "a theme of the user's own counts as TeXShop's": (SUPPORT, '        if ([theirs isEqualToData:data])\n', '        if (YES)\n'),
    'the themes of earlier versions are looked at again': (SUPPORT, 'TSThemeNames(delivered ?: TSThemesBeforeDelivery())', 'TSThemeNames(delivered ?: @[])'),
    "a name the user's theme left stays the user's": (SUPPORT, '            [own filterUsingPredicate:', '            if (NO) [own filterUsingPredicate:'),
    'names are compared in their case': (REPAIR, '    return name.precomposedStringWithCanonicalMapping.lowercaseString;', '    return name.precomposedStringWithCanonicalMapping;'),
    "the color update changes a theme of the user's own": (SUPPORT, '        if (TSLibraryThemeNamesContain(usersOwn, theme))\n            continue;\n', ''),
    "the theme list takes the user's theme for TeXShop's": (LIST, '    if (title.length > 0 && (self.titleIsUsersOwn != nil ? self.titleIsUsersOwn(title) : TSSettingsThemeTitleIsUsersOwn(self.store.directory, title))) return NO;\n', ''),
    'a theme that was not written counts as copied': (SUPPORT, '            if ([data writeToURL:target options:NSDataWritingWithoutOverwriting error:NULL])\n                [sent addObject:name];',
                                                     '            [data writeToURL:target options:NSDataWritingWithoutOverwriting error:NULL];\n                [sent addObject:name];'),
    'the copy runs after the repair': (DELEGATE, '\tTSDeliverBundledThemesAtLaunch();\n\t// Each settings file TeXShop needs', '\t// Each settings file TeXShop needs'),
    'the repair of a theme in use takes its name for TeXShop\'s': (REPAIR, '        NSString *bundled = TSBundledThemePath(name);', '        NSString *bundled = TSLibraryBundledPath(relative);'),
    'the names of the user\'s own are not read from the record': (REPAIR, '    return title.length > 0 && TSLibraryThemeNamesContain(TSBundledThemesRecord(directory)[TSBundledThemesUsersOwnKey], title);',
                                                                '    return NO;'),
    'the theme list lists the record': (LIST, '    NSData *data = [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@".BundledThemes.plist"]];',
                                        '    NSData *data = [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"BundledThemes.plist"]];'),
}

PROBE = r'''
#import <Cocoa/Cocoa.h>
#import "TSColorSupport.h"
#import "TSLibraryRepair.h"
#import "TSSettingsThemeList.h"
#import "TSThemeFileStore.h"
@interface Owner : NSObject <TSSettingsThemeListOwner>
@end
@implementation Owner
- (NSWindow *)themeListWindow { return nil; }
- (NSString *)editingThemeTitle { return nil; }
- (NSString *)lightThemeTitle { return nil; }
- (NSString *)darkThemeTitle { return nil; }
- (NSDictionary *)newThemeColors { return nil; }
- (void)themeListDidChooseTitle:(NSString *)title {}
- (void)themeListDidChangeTitle:(NSString *)oldTitle to:(NSString *)newTitle {}
- (void)themeListShowError:(NSString *)message {}
@end
static id list(const char *json) { return strcmp(json, "-") ? [NSJSONSerialization JSONObjectWithData:[@(json) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil; }
int main(int argc, const char **argv) {
    @autoreleasepool {
        NSString *command = @(argv[1]);
        if ([command isEqualToString:@"deliver"]) {
            NSDictionary *result = TSDeliverBundledThemes([NSURL fileURLWithPath:@(argv[2])], [NSURL fileURLWithPath:@(argv[3])], list(argv[4]), list(argv[5]));
            printf("%s\n", [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:result options:0 error:NULL] encoding:NSUTF8StringEncoding].UTF8String);
        } else if ([command isEqualToString:@"owns"]) {
            printf("%d\n", TSBundledThemeNameIsUsersOwnInDirectory(@(argv[3]), [NSURL fileURLWithPath:@(argv[2])]));
        } else if ([command isEqualToString:@"update"]) {
            NSInteger done = [[TSColorSupport sharedInstance] updateBundledThemeColorsInDirectory:[NSURL fileURLWithPath:@(argv[2])] after:atol(argv[3]) skipping:list(argv[4])];
            printf("%ld\n", (long)done);
        } else if ([command isEqualToString:@"listed"]) {
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[3])]];
            TSSettingsThemeList *themes = [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:@(argv[2])] owner:[Owner new] text:^NSString *(NSString *key) { return key; }];
            printf("%d %d\n", [themes isBundledTitle:@(argv[4])], (int)store.titles.count);
        }
    }
    return 0;
}
'''

RECORD = '.BundledThemes.plist'


def build(text, tmp):
    src = tmp / 'src'
    for path, source in text.items():
        target = src / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(source, encoding='utf-8')
    (tmp / 'probe.m').write_text(PROBE)
    files = [src / SUPPORT, src / REPAIR, src / LIST, ROOT / 'Sources/Settings/TSThemeFileStore.m',
             ROOT / 'Sources/Windows/TSListBottomBar.m', ROOT / 'Sources/App/globals.m']
    includes = ['-I', str(src / 'Sources/Editor'), '-I', str(src / 'Sources/App'), '-I', str(src / 'Sources/Settings'), *include_args(ROOT)]
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', *includes, str(tmp / 'probe.m'), *map(str, files),
                    '-o', str(tmp / 'probe')], check=True)
    return tmp / 'probe'


def call(probe, *args):
    return subprocess.run([str(probe), *map(str, args)], capture_output=True, text=True, check=True).stdout.strip()


def record(folder, delivered, own):
    (folder / RECORD).write_bytes(plistlib.dumps({'Delivered': delivered, 'UsersOwn': own}))


def deliver(probe, bundled, folder, delivered, own):
    j = lambda v: '-' if v is None else json.dumps(v)
    result = json.loads(call(probe, 'deliver', bundled, folder, j(delivered), j(own)))
    return result['Delivered'], result['UsersOwn']


def files(folder):
    return {p.name: (p.read_bytes(), p.stat().st_mtime_ns) for p in sorted(folder.glob('*'))}


def delivery_problems(probe, tmp):
    problems = []
    bundled = tmp / 'bundled'
    shutil.copytree(THEMES, bundled)
    names = sorted(p.stem for p in bundled.glob('*.plist'))
    same = lambda a, b: sorted(a, key=str.lower) == sorted(b, key=str.lower)

    # A folder made with all of TeXShop's themes.
    folder = tmp / 'new'; shutil.copytree(THEMES, folder); before = files(folder)
    sent, own = deliver(probe, bundled, folder, None, None)
    if not same(sent, names) or own or files(folder) != before:
        problems.append(f'a folder with all themes: {sent} {own}')

    # A folder of an earlier version: changed and removed themes stay so; the new ones are copied.
    folder = tmp / 'earlier'; folder.mkdir()
    for n in OLD:
        if n != 'Dracula':
            shutil.copy(THEMES / f'{n}.plist', folder)
    lite = plistlib.loads((folder / 'LiteTheme.plist').read_bytes()); lite['EditorText'] = [0.1, 0.2, 0.3, 1]
    (folder / 'LiteTheme.plist').write_bytes(plistlib.dumps(lite)); changed = (folder / 'LiteTheme.plist').read_bytes()
    sent, own = deliver(probe, bundled, folder, None, None)
    if not same(sent, names) or own:
        problems.append(f'an earlier folder: lists {sent} {own}')
    if (folder / 'Dracula.plist').exists():
        problems.append('an earlier folder: a removed theme is brought back')
    if (folder / 'LiteTheme.plist').read_bytes() != changed:
        problems.append('an earlier folder: a changed theme is replaced')
    for n in COTEDITOR:
        if not (folder / f'{n}.plist').exists() or (folder / f'{n}.plist').read_bytes() != (THEMES / f'{n}.plist').read_bytes():
            problems.append(f'an earlier folder: {n} is not copied as it is')

    # Themes of the user's own with names of new ones.
    folder = tmp / 'own'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    mine = plistlib.dumps({'Title': 'mine', 'EditorText': [0, 0, 0, 1]})
    (folder / 'dendrobates.plist').write_bytes(mine); (folder / 'Note.plist').write_bytes(mine)
    sent, own = deliver(probe, bundled, folder, None, None)
    if not same(own, ['Dendrobates', 'Note']) or 'Dendrobates' in sent or 'Note' in sent:
        problems.append(f"themes of the user's own: lists {sent} {own}")
    if (folder / 'dendrobates.plist').read_bytes() != mine or (folder / 'Note.plist').read_bytes() != mine:
        problems.append("themes of the user's own are replaced")
    if len(list(folder.glob('*.plist'))) != len(names):
        problems.append(f"themes of the user's own: {len(list(folder.glob('*.plist')))} files for {len(names)} themes")

    # A second run changes nothing.
    before = files(folder)
    again = deliver(probe, bundled, folder, sent, own)
    if again != (sent, own) or files(folder) != before:
        problems.append(f'a second run changes something: {again}')
    # A copied theme the user removed stays removed; a name the user's theme left is TeXShop's again.
    (folder / 'Kawazu.plist').unlink(); (folder / 'Note.plist').unlink()
    sent2, own2 = deliver(probe, bundled, folder, sent, own)
    if (folder / 'Kawazu.plist').exists():
        problems.append('a removed copy is brought back')
    if not (folder / 'Note.plist').exists() or (folder / 'Note.plist').read_bytes() != (THEMES / 'Note.plist').read_bytes():
        problems.append("TeXShop's theme is not copied when the user's theme of that name is gone")
    if not same(own2, ['Dendrobates']) or 'Note' not in sent2:
        problems.append(f"a name the user's theme left: lists {sent2} {own2}")

    # A folder that cannot be written, then can.
    folder = tmp / 'locked'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    os.chmod(folder, 0o555)
    try:
        sent, own = deliver(probe, bundled, folder, None, None)
    finally:
        os.chmod(folder, 0o755)
    if any(n in sent for n in COTEDITOR) or own:
        problems.append(f'a folder that cannot be written: lists {sent} {own}')
    sent, own = deliver(probe, bundled, folder, sent, own)
    if not same(sent, names) or not all((folder / f'{n}.plist').exists() for n in COTEDITOR):
        problems.append('the themes are not copied once the folder can be written')

    # A folder that is not there is not made.
    deliver(probe, bundled, tmp / 'missing', None, None)
    if (tmp / 'missing').exists():
        problems.append('a missing folder is made')
    return problems


def names_problems(probe, tmp):
    problems = []
    folder = tmp / 'owns'; folder.mkdir()
    if call(probe, 'owns', folder, 'Dendrobates') != '0':
        problems.append("a folder without a record has names of the user's own")
    record(folder, [], ['Dendrobates'])
    if call(probe, 'owns', folder, 'DENDROBATES') != '1' or call(probe, 'owns', folder, 'Note') != '0':
        problems.append("TSBundledThemeNameIsUsersOwnInDirectory does not read the names of the user's own from the record")
    # The color updates leave a theme of the user's own alone.
    old = subprocess.run(['git', 'show', '8b9db011:Resources/TeXShop/Themes/LiteTheme.plist'], cwd=ROOT, capture_output=True, check=True).stdout
    for skip, expect in ((['litetheme'], True), ([], False)):
        folder = tmp / f'update-{len(skip)}'; folder.mkdir()
        (folder / 'LiteTheme.plist').write_bytes(old)
        call(probe, 'update', folder, 1, json.dumps(skip))
        if ((folder / 'LiteTheme.plist').read_bytes() == old) != expect:
            problems.append(f'the color update with {skip} skipped: kept {not expect}')
    # The theme list.
    bundled = tmp / 'list-bundled'; bundled.mkdir(); shutil.copy(THEMES / 'Dendrobates.plist', bundled)
    folder = tmp / 'list'; folder.mkdir(); (folder / 'Dendrobates.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': [0, 0, 0, 1]}))
    if call(probe, 'listed', bundled, folder, 'Dendrobates') != '1 1':
        problems.append("the theme list does not take TeXShop's theme as TeXShop's")
    record(folder, [], ['dendrobates'])
    if call(probe, 'listed', bundled, folder, 'Dendrobates') != '0 1':
        problems.append("the theme list takes the user's theme for TeXShop's, or lists the record")
    return problems


def record_problems(probe, tmp):
    """The record goes with the folder: settings reset or a folder moved keep an edited copy of a new theme TeXShop's."""
    problems = []
    bundled = tmp / 'record-bundled'; shutil.copytree(THEMES, bundled)
    folder = tmp / 'record'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    sent, own = deliver(probe, bundled, folder, None, None)
    record(folder, sent, own)
    anura = plistlib.loads((folder / 'Anura.plist').read_bytes()); anura['EditorBackground'] = [0.2, 0.2, 0.2, 1]
    (folder / 'Anura.plist').write_bytes(plistlib.dumps(anura))
    moved = tmp / 'record-moved'; shutil.copytree(folder, moved)
    saved = plistlib.loads((moved / RECORD).read_bytes())
    sent2, own2 = deliver(probe, bundled, moved, saved['Delivered'], saved['UsersOwn'])
    if own2 or 'Anura' not in sent2:
        problems.append(f'an edited copy of a new theme in a moved folder with its record: {own2}')
    return problems


def source_problems(text):
    problems = []
    delegate = text[DELEGATE]
    deliver_at, repair_at, update_at = (delegate.find(s) for s in ('TSDeliverBundledThemesAtLaunch();', 'TSLibraryRepairAll();', 'updateBundledThemeColors];'))
    if deliver_at < 0 or repair_at < 0 or not deliver_at < repair_at < update_at:
        problems.append('the themes are not copied at launch before the repair and the color updates')
    launch = text[SUPPORT][text[SUPPORT].find('void TSDeliverBundledThemesAtLaunch(void)'):]
    launch = launch[:launch.find('\n}\n')]
    if 'TSBundledThemesRecord(directory)' not in launch or 'TSBundledThemesRecordName' not in launch or 'NSUserDefaults' in launch:
        problems.append('the lists are not kept in the record of the Themes folder at launch')
    for path, needle in ((REPAIR, 'NSString *bundled = TSBundledThemePath(name);'), (SUPPORT, 'NSString *bundledLite = TSBundledThemePath(lite);'),
                         (WINDOWTHEME, 'NSString *bundled = TSBundledThemePath(title);'), (PREFCOLOR, 'TSBundledThemePath((NSString *_Nonnull)title)')):
        if needle not in text[path]:
            problems.append(f'{path} does not take the theme of TeXShop through TSBundledThemePath')
    # No other place looks a theme up by its name inside TeXShop, except the Lite and Dark themes (a new theme starts
    # with the colors of one of them: newThemeColors).
    lite_or_dark = 'NSString *name = [self settingsWindowIsDark] ? @"DarkTheme" : @"LiteTheme";\n    NSString *path = TSLibraryBundledPath('
    for path in SOURCES:
        for m in re.finditer(r'TSLibraryBundledPath\(([^;]*)\)', text[path]):
            if text[path].rfind(lite_or_dark, 0, m.start() + len('TSLibraryBundledPath(')) == m.start() + len('TSLibraryBundledPath(') - len(lite_or_dark):
                continue
            if 'Themes' in m.group(1) and 'LiteTheme' not in m.group(1) and 'DarkTheme' not in m.group(1) and path != REPAIR:
                problems.append(f'{path} looks up a theme by name: {m.group(0)}')
    return problems


def bundle_problems():
    problems = []
    for n in COTEDITOR:
        p = THEMES / f'{n}.plist'
        if not p.exists():
            problems.append(f'{n} is not bundled'); continue
        head = p.read_text(encoding='utf-8')[:600]
        if f'Based on the theme "{n}" of CotEditor by 1024jp' not in head or 'Apache License' not in head:
            problems.append(f'{n} does not say what it is based on')
        if plistlib.loads(p.read_bytes()).get('Title') != n:
            problems.append(f'{n}: Title is not the file name')
    license = ROOT / 'Resources/Licenses/CotEditor Themes.txt'
    text = license.read_text(encoding='utf-8') if license.exists() else ''
    if 'Apache License' not in text or 'END OF TERMS AND CONDITIONS' not in text or not all(n.split(' (')[0] in text for n in COTEDITOR):
        problems.append('the license of the CotEditor themes is not in Resources/Licenses')
    project = (ROOT / 'TeXShop.xcodeproj/project.pbxproj').read_text()
    if not re.search(r'/\* Licenses in Resources \*/,', project) or 'path = Resources/Licenses;' not in project:
        problems.append('Resources/Licenses is not a resource of the application')
    for lang in LANGUAGES:
        page = (ROOT / f'Resources/Interfaces/{lang}.lproj/TeXShopHelp/pgs/credits.htm').read_text(encoding='utf-8')
        rtf = (ROOT / f'Resources/Interfaces/{lang}.lproj/Credits.rtf').read_text(encoding='latin-1')
        if 'CotEditor' not in page or '1024jp' not in page or 'Apache' not in page:
            problems.append(f'{lang}: the help credits do not name the CotEditor themes')
        if 'CotEditor by 1024jp' not in rtf or 'Apache License 2.0' not in rtf:
            problems.append(f'{lang}: Credits.rtf does not name the CotEditor themes')
    return problems


def check(text, tmp):
    tmp.mkdir(parents=True)
    probe = build(text, tmp)
    return delivery_problems(probe, tmp) + names_problems(probe, tmp) + record_problems(probe, tmp) + source_problems(text)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--mutations', action='store_true')
    args = parser.parse_args()
    text = {path: (ROOT / path).read_text(encoding='utf-8') for path in SOURCES}
    with tempfile.TemporaryDirectory(prefix='texshop-theme-delivery-') as name:
        problems = bundle_problems() + check(text, Path(name) / 'base')
    if problems:
        sys.exit('FAIL: ' + '\n      '.join(problems))
    print("PASS: themes added to TeXShop reach earlier users' folders, and themes of the user's own with their names are kept")
    if args.mutations:
        for label, (path, old, new) in MUTATIONS.items():
            assert text[path].count(old) == 1, label
            mutated = dict(text, **{path: text[path].replace(old, new)})
            with tempfile.TemporaryDirectory(prefix='texshop-theme-delivery-') as name:
                if not check(mutated, Path(name) / 'm'):
                    sys.exit(f'FAIL: mutation not detected: {label}')
            print(f'PASS: mutation detected: {label}')


if __name__ == '__main__':
    main()
