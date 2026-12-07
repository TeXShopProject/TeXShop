#!/usr/bin/env python3
"""Themes added to TeXShop reach the Themes folder of earlier users, and a theme of the user's own is never replaced.

1. TSDeliverBundledThemes, compiled unchanged with TSLibraryRepair and TSThemeFileStore, on folders in a temporary
   folder, with TeXShop's themes and three made-up themes standing for themes a new version adds:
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
4. A theme of TeXShop's that was copied and then removed leaves its name free. A theme made in Settings under that
   name (imported through the theme list, added, or renamed to it; in another case, too) is the user's own: the record
   has the name as the user's and as copied, the list offers Rename and Move to Trash for it and no Restore, Restore
   does nothing to it, and launches after that leave it and the record as they are. When that theme is gone, the name
   is TeXShop's again and TeXShop's theme is not brought back. The Lite and Dark themes stay TeXShop's. A name TeXShop
   never had changes no record, and a folder without a record gets none. A file put into the folder elsewhere (in
   Finder) under a name that was copied is taken as TeXShop's theme: changed when its colors differ, and Restore gives
   it TeXShop's colors.

No window is opened, and no setting is read or written.

  --mutations  break one rule at a time and check that the test notices
"""
from pathlib import Path
import argparse, json, os, plistlib, re, shutil, subprocess, sys, tempfile
sys.path.insert(0, str(Path(__file__).resolve().parent))
from source_tree import include_args, theme_preview_sources

ROOT = Path(__file__).resolve().parents[1]
THEMES = ROOT / 'Resources/TeXShop/Themes'
SUPPORT = 'Sources/Editor/TSColorSupport.m'
REPAIR = 'Sources/App/TSLibraryRepair.m'
LIST = 'Sources/Settings/TSSettingsThemeList.m'
STORE = 'Sources/Settings/TSThemeFileStore.m'
DELEGATE = 'Sources/App/TSAppDelegate.m'
WINDOWTHEME = 'Sources/Editor/TSWindowTheme.m'
PREFCOLOR = 'Sources/Settings/TSPreferences-Color.m'
SOURCES = (SUPPORT, REPAIR, LIST, DELEGATE, WINDOWTHEME, PREFCOLOR, STORE)
OLD = ['DarkTheme', 'Dracula', 'GLG-Lite', 'LiteTheme', 'Manteuffel', 'PreTeXt-Dark', 'SolarizedDark', 'SolarizedLite',
       'TransparentTheme']
# Themes that a new version adds, made up from the Lite and Dark themes.
NEW = {'Added': 'LiteTheme', 'Added (Dark)': 'DarkTheme', 'Extra': 'LiteTheme'}

MUTATIONS = {
    "a theme of the user's own counts as TeXShop's": (SUPPORT, '        if ([theirs isEqualToData:data])\n', '        if (YES)\n'),
    'the themes of earlier versions are looked at again': (SUPPORT, 'TSThemeNames(delivered ?: TSThemesBeforeDelivery())', 'TSThemeNames(delivered ?: @[])'),
    "a name the user's theme left stays the user's": (SUPPORT, '                continue;\n            TSThemeNamesRemove(own, name);\n', '                continue;\n'),
    'names are compared in their case': (REPAIR, '    return name.precomposedStringWithCanonicalMapping.lowercaseString;', '    return name.precomposedStringWithCanonicalMapping;'),
    "the color update changes a theme of the user's own": (SUPPORT, '        if (TSLibraryThemeNamesContain(usersOwn, theme))\n            continue;\n', ''),
    "the theme list takes the user's theme for TeXShop's": (LIST, '    if (title.length > 0 && (self.titleIsUsersOwn != nil ? self.titleIsUsersOwn(title) : TSSettingsThemeTitleIsUsersOwn(self.store.directory, title))) return NO;\n', ''),
    'a theme that was not written counts as copied': (SUPPORT, '            if ([data writeToURL:target options:NSDataWritingWithoutOverwriting error:NULL])\n                [sent addObject:name];',
                                                     '            [data writeToURL:target options:NSDataWritingWithoutOverwriting error:NULL];\n                [sent addObject:name];'),
    'the copy runs after the repair': (DELEGATE, '\tTSDeliverBundledThemesAtLaunch();\n\t// Each settings file TeXShop needs', '\t// Each settings file TeXShop needs'),
    'the repair of a theme in use takes its name for TeXShop\'s': (REPAIR, '        NSString *bundled = TSBundledThemePath(name);', '        NSString *bundled = TSLibraryBundledPath(relative);'),
    'the names of the user\'s own are not read from the record': (REPAIR, '    return title.length > 0 && TSLibraryThemeNamesContain(TSBundledThemesRecord(directory)[TSBundledThemesUsersOwnKey], title);',
                                                                '    return NO;'),
    'the theme list lists the record': (LIST, '    NSURL *recordURL = [directory URLByAppendingPathComponent:@".BundledThemes.plist"];',
                                        '    NSURL *recordURL = [directory URLByAppendingPathComponent:@"BundledThemes.plist"];'),
    "a theme added under a name TeXShop's theme left stays TeXShop's": (STORE, '            [self recordUsersOwnTitle:candidate];\n', ''),
    "a theme renamed to a name TeXShop's theme left stays TeXShop's": (STORE, '    if (renamed) [self recordUsersOwnTitle:newTitle];\n', ''),
    "a name TeXShop's theme left is compared in its case": (STORE, '    NSString *key = title.precomposedStringWithCanonicalMapping.lowercaseString;\n    for (NSString *name in names)',
                                                           '    NSString *key = title.precomposedStringWithCanonicalMapping;\n    for (NSString *name in names)'),
    "a theme made under the name of the Lite theme is the user's": (STORE, '    if (TSThemeRecordNamesContain(@[@"LiteTheme", @"DarkTheme"], title)) return;\n', ''),
    "a name the user's theme made later left stays the user's": (SUPPORT, '                TSThemeNamesRemove(own, name);\n            continue;\n', '            continue;\n'),
    'a folder without a record gets one': (STORE, '    if (data == nil) return;\n    NSData *recorded = data;', '    NSData *recorded = data ?: [NSPropertyListSerialization dataWithPropertyList:@{@"Delivered": @[title]} format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];'),
}

PROBE = r'''
#import <Cocoa/Cocoa.h>
#import "TSColorSupport.h"
#import "TSLibraryRepair.h"
#import "TSSettingsThemeList.h"
#import "TSThemeFileStore.h"
@interface Owner : NSObject <TSSettingsThemeListOwner>
@property (copy) NSString *editing;
@end
@implementation Owner
- (NSWindow *)themeListWindow { return nil; }
- (NSString *)editingThemeTitle { return self.editing; }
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
        } else if ([command isEqualToString:@"import"]) {
            // As Settings › Themes imports a file: through the theme list.
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[3])]];
            TSSettingsThemeList *themes = [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:@(argv[2])] owner:[Owner new] text:^NSString *(NSString *key) { return key; }];
            printf("%s\n", [[themes importURLs:@[[NSURL fileURLWithPath:@(argv[4])]]] componentsJoinedByString:@"/"].UTF8String);
        } else if ([command isEqualToString:@"add"]) {
            // As New Theme and Duplicate add a theme under a name.
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[2])]];
            printf("%s\n", ([store addColors:@{@"EditorText": @[@0.5, @0.25, @0.125, @1]} title:@(argv[3]) error:NULL] ?: @"").UTF8String);
        } else if ([command isEqualToString:@"rename"]) {
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[2])]];
            printf("%d\n", [store renameTitle:@(argv[3]) to:@(argv[4]) error:NULL]);
        } else if ([command isEqualToString:@"actions"]) {
            // The selected theme in the list: TeXShop's, changed, what the actions menu offers (Rename, Move to
            // Trash, Restore) and the − button. With "restore", Restore is chosen first.
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[3])]];
            Owner *owner = [Owner new];
            owner.editing = @(argv[4]);
            TSSettingsThemeList *themes = [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:@(argv[2])] owner:owner text:^NSString *(NSString *key) { return key; }];
            [themes reload];
            if (themes.tableView.selectedRow < 0 || ![themes.titles[(NSUInteger)themes.tableView.selectedRow] isEqualToString:@(argv[4])]) return 1;
            if (argc > 5 && !strcmp(argv[5], "restore")) [themes restoreTheme:nil];
            BOOL (^offers)(SEL) = ^BOOL(SEL action) { return [(id<NSMenuItemValidation>)themes validateMenuItem:[[NSMenuItem alloc] initWithTitle:@"" action:action keyEquivalent:@""]]; };
            printf("%d %d %d %d %d %d\n", [themes isBundledTitle:@(argv[4])], [themes isChangedTitle:@(argv[4])], offers(@selector(renameTheme:)), offers(@selector(deleteTheme:)),
                   offers(@selector(restoreTheme:)), themes.removeButton.enabled);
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
             ROOT / 'Sources/Windows/TSListBottomBar.m', ROOT / 'Sources/App/globals.m',
             ROOT / 'Sources/Settings/TSSettingsThemePreview.m', *theme_preview_sources(ROOT)]
    files = [src / STORE if f == ROOT / STORE else f for f in files]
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


def make_bundle(folder, names=None):
    """TeXShop's themes and the made-up new ones (or only the new ones named) in folder."""
    if names is None:
        shutil.copytree(THEMES, folder)
    else:
        folder.mkdir()
    for name, base in NEW.items():
        if names is None or name in names:
            theme = plistlib.loads((THEMES / f'{base}.plist').read_bytes()); theme['Title'] = name
            (folder / f'{name}.plist').write_bytes(plistlib.dumps(theme))
    return folder


def delivery_problems(probe, tmp):
    problems = []
    bundled = make_bundle(tmp / 'bundled')
    names = sorted(p.stem for p in bundled.glob('*.plist'))
    same = lambda a, b: sorted(a, key=str.lower) == sorted(b, key=str.lower)

    # A folder made with all of TeXShop's themes.
    folder = tmp / 'new'; shutil.copytree(bundled, folder); before = files(folder)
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
    for n in NEW:
        if not (folder / f'{n}.plist').exists() or (folder / f'{n}.plist').read_bytes() != (bundled / f'{n}.plist').read_bytes():
            problems.append(f'an earlier folder: {n} is not copied as it is')

    # Themes of the user's own with names of new ones.
    folder = tmp / 'own'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    mine = plistlib.dumps({'Title': 'mine', 'EditorText': [0, 0, 0, 1]})
    (folder / 'added.plist').write_bytes(mine); (folder / 'Extra.plist').write_bytes(mine)
    sent, own = deliver(probe, bundled, folder, None, None)
    if not same(own, ['Added', 'Extra']) or 'Added' in sent or 'Extra' in sent:
        problems.append(f"themes of the user's own: lists {sent} {own}")
    if (folder / 'added.plist').read_bytes() != mine or (folder / 'Extra.plist').read_bytes() != mine:
        problems.append("themes of the user's own are replaced")
    if len(list(folder.glob('*.plist'))) != len(names):
        problems.append(f"themes of the user's own: {len(list(folder.glob('*.plist')))} files for {len(names)} themes")

    # A second run changes nothing.
    before = files(folder)
    again = deliver(probe, bundled, folder, sent, own)
    if again != (sent, own) or files(folder) != before:
        problems.append(f'a second run changes something: {again}')
    # A copied theme the user removed stays removed; a name the user's theme left is TeXShop's again.
    (folder / 'Added (Dark).plist').unlink(); (folder / 'Extra.plist').unlink()
    sent2, own2 = deliver(probe, bundled, folder, sent, own)
    if (folder / 'Added (Dark).plist').exists():
        problems.append('a removed copy is brought back')
    if not (folder / 'Extra.plist').exists() or (folder / 'Extra.plist').read_bytes() != (bundled / 'Extra.plist').read_bytes():
        problems.append("TeXShop's theme is not copied when the user's theme of that name is gone")
    if not same(own2, ['Added']) or 'Extra' not in sent2:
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
    if any(n in sent for n in NEW) or own:
        problems.append(f'a folder that cannot be written: lists {sent} {own}')
    sent, own = deliver(probe, bundled, folder, sent, own)
    if not same(sent, names) or not all((folder / f'{n}.plist').exists() for n in NEW):
        problems.append('the themes are not copied once the folder can be written')

    # A folder that is not there is not made.
    deliver(probe, bundled, tmp / 'missing', None, None)
    if (tmp / 'missing').exists():
        problems.append('a missing folder is made')
    return problems


def names_problems(probe, tmp):
    problems = []
    folder = tmp / 'owns'; folder.mkdir()
    if call(probe, 'owns', folder, 'Added') != '0':
        problems.append("a folder without a record has names of the user's own")
    record(folder, [], ['Added'])
    if call(probe, 'owns', folder, 'ADDED') != '1' or call(probe, 'owns', folder, 'Extra') != '0':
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
    bundled = make_bundle(tmp / 'list-bundled', ['Added'])
    folder = tmp / 'list'; folder.mkdir(); (folder / 'Added.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': [0, 0, 0, 1]}))
    if call(probe, 'listed', bundled, folder, 'Added') != '1 1':
        problems.append("the theme list does not take TeXShop's theme as TeXShop's")
    record(folder, [], ['added'])
    if call(probe, 'listed', bundled, folder, 'Added') != '0 1':
        problems.append("the theme list takes the user's theme for TeXShop's, or lists the record")
    return problems


def record_problems(probe, tmp):
    """The record goes with the folder: settings reset or a folder moved keep an edited copy of a new theme TeXShop's."""
    problems = []
    bundled = make_bundle(tmp / 'record-bundled')
    folder = tmp / 'record'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    sent, own = deliver(probe, bundled, folder, None, None)
    record(folder, sent, own)
    added = plistlib.loads((folder / 'Added.plist').read_bytes()); added['EditorBackground'] = [0.2, 0.2, 0.2, 1]
    (folder / 'Added.plist').write_bytes(plistlib.dumps(added))
    moved = tmp / 'record-moved'; shutil.copytree(folder, moved)
    saved = plistlib.loads((moved / RECORD).read_bytes())
    sent2, own2 = deliver(probe, bundled, moved, saved['Delivered'], saved['UsersOwn'])
    if own2 or 'Added' not in sent2:
        problems.append(f'an edited copy of a new theme in a moved folder with its record: {own2}')
    return problems


def launch(probe, bundled, folder):
    """As a launch: the themes are copied with the lists of the folder's record, and the record is written when they change."""
    saved = plistlib.loads((folder / RECORD).read_bytes()) if (folder / RECORD).exists() else {}
    sent, own = deliver(probe, bundled, folder, saved.get('Delivered'), saved.get('UsersOwn'))
    if {'Delivered': sent, 'UsersOwn': own} != saved:
        record(folder, sent, own)
    return sent, own


def reuse_problems(probe, tmp):
    """A theme made in Settings under the name of one of TeXShop's themes that was removed is the user's own."""
    problems = []
    bundled = make_bundle(tmp / 'reuse-bundled')
    folder = tmp / 'reuse'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    launch(probe, bundled, folder)
    removed = ['Dracula', 'Added', 'Extra', 'Added (Dark)', 'LiteTheme', 'GLG-Lite', 'Manteuffel']
    for n in removed:
        (folder / f'{n}.plist').unlink()
    sent, own = launch(probe, bundled, folder)
    if own or any((folder / f'{n}.plist').exists() for n in removed) or not all(n in sent for n in removed):
        problems.append(f'removed copies: brought back, or lists {sent} {own}')
    saved = lambda: plistlib.loads((folder / RECORD).read_bytes())
    has = lambda names, n: n.lower() in [o.lower() for o in names]
    colors = [0.25, 0.5, 0.75, 1]
    incoming = tmp / 'reuse-incoming'; incoming.mkdir()
    for n in ('Added', 'DRACULA', 'LiteTheme', 'Mine'):
        (incoming / f'{n}.plist').write_bytes(plistlib.dumps({'Title': 'elsewhere', 'EditorText': colors}))
    TEXSHOPS, CHANGED, USERS = '1 0 0 0 0 0', '1 1 0 0 1 0', '0 0 1 1 0 1'

    def state(name, *more):
        """What the list has for the theme, or 'not listed'."""
        done = subprocess.run([str(probe), 'actions', str(bundled), str(folder), name, *more], capture_output=True, text=True)
        return done.stdout.strip() if done.returncode == 0 else 'not listed'

    # Imported through the theme list, added (New Theme, Duplicate) and renamed, in another case too.
    made = {'Added': call(probe, 'import', bundled, folder, incoming / 'Added.plist'),
            'DRACULA': call(probe, 'import', bundled, folder, incoming / 'DRACULA.plist'),
            'Extra': call(probe, 'add', folder, 'Extra'),
            'Mine': call(probe, 'import', bundled, folder, incoming / 'Mine.plist')}
    if any(title != n for n, title in made.items()):
        problems.append(f'a free name is not given as it is: {made}')
    if call(probe, 'rename', folder, 'Mine', 'ADDED (dark)') != '1':
        problems.append("a theme is not renamed to a name TeXShop's theme left")
    mine = ['Added', 'DRACULA', 'Extra', 'ADDED (dark)']
    if plistlib.loads((folder / 'Added.plist').read_bytes()).get('EditorText') != colors:
        problems.append('an imported theme does not keep its colors')

    def users_problems(when):
        found = []
        lists = saved()
        for n in mine:
            if not has(lists['UsersOwn'], n) or not has(lists['Delivered'], n):
                found.append(f"{when}: the record has {n} not as the user's and as copied: {lists['UsersOwn']}")
            if state(n) != USERS:
                found.append(f"{when}: {n} is not listed as the user's own (Rename and Move to Trash, no Restore): {state(n)}")
        return found
    problems += users_problems('made under a name left')
    before = files(folder)
    if state('Added', 'restore') != USERS or files(folder) != before:
        problems.append("Restore changes a theme of the user's own")
    # The launches after that.
    for when in ('at the next launch', 'at the launch after it'):
        lists = launch(probe, bundled, folder)
        if files(folder) != before or lists != (saved()['Delivered'], saved()['UsersOwn']):
            problems.append(f"{when}: the themes or the record change")
        problems += users_problems(when)
    if state('SolarizedDark') != TEXSHOPS:
        problems.append(f"a theme of TeXShop's is not listed as TeXShop's: {state('SolarizedDark')}")

    # A name TeXShop never had changes no record.
    if call(probe, 'import', bundled, folder, incoming / 'Mine.plist') != 'Mine' or (folder / RECORD).read_bytes() != before[RECORD][0] or state('Mine') != USERS:
        problems.append("a theme under a name of its own changes the record, or is not the user's")
    # The Lite and Dark themes stay TeXShop's.
    if call(probe, 'import', bundled, folder, incoming / 'LiteTheme.plist') != 'LiteTheme' or has(saved()['UsersOwn'], 'LiteTheme') or state('LiteTheme') != CHANGED:
        problems.append(f"a theme made under the name of the Lite theme is not TeXShop's: {state('LiteTheme')}")

    # Files put into the folder elsewhere under names that were copied are TeXShop's themes.
    (folder / 'GLG-Lite.plist').write_bytes(plistlib.dumps({'Title': 'GLG-Lite', 'EditorText': colors}))
    shutil.copy(bundled / 'Manteuffel.plist', folder)
    sent, own = launch(probe, bundled, folder)
    if has(own, 'GLG-Lite') or has(own, 'Manteuffel') or state('GLG-Lite') != CHANGED or state('Manteuffel') != TEXSHOPS:
        problems.append(f"a file put into the folder under a name that was copied: {state('GLG-Lite')}, {state('Manteuffel')}, {own}")
    if state('GLG-Lite', 'restore') != TEXSHOPS:
        problems.append("Restore does not give a file put into the folder TeXShop's colors")

    # When the user's theme is gone, the name is TeXShop's again; TeXShop's theme, removed before, is not brought back.
    (folder / 'Added.plist').unlink()
    sent, own = launch(probe, bundled, folder)
    if has(own, 'Added') or not has(sent, 'Added') or (folder / 'Added.plist').exists() or has(saved()['UsersOwn'], 'Added'):
        problems.append(f"the user's theme under a name left is gone: lists {sent} {own}, or TeXShop's theme is brought back")
    if not all(has(own, n) for n in mine if n != 'Added'):
        problems.append(f"the user's themes that are still there lose their names: {own}")

    # A folder without a record gets none.
    folder = tmp / 'reuse-no-record'; folder.mkdir()
    if call(probe, 'add', folder, 'Dracula') != 'Dracula' or (folder / RECORD).exists():
        problems.append('a folder without a record gets one')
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
                         (WINDOWTHEME, 'NSString *bundled = TSBundledThemePath(title);'), (PREFCOLOR, 'TSBundledThemePath(themeTitle)')):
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


def check(text, tmp):
    tmp.mkdir(parents=True)
    probe = build(text, tmp)
    return delivery_problems(probe, tmp) + names_problems(probe, tmp) + record_problems(probe, tmp) + reuse_problems(probe, tmp) + source_problems(text)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--mutations', action='store_true')
    args = parser.parse_args()
    text = {path: (ROOT / path).read_text(encoding='utf-8') for path in SOURCES}
    with tempfile.TemporaryDirectory(prefix='texshop-theme-delivery-') as name:
        problems = check(text, Path(name) / 'base')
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
