#!/usr/bin/env python3
"""The hidden setting RestoreWindows: whether macOS keeps TeXShop's windows for the next launch.

Up to 6.00 RC5 the hidden setting was ApplePersistence, a key that AppKit itself reads and does not document; TeXShop
only read it to stop watching the source files as well. Now TeXShop has its own key and uses public means only:
  * at the first launch, the old key (in TeXShop's settings, or else in the settings of every application) is copied
    to RestoreWindows once, unless RestoreWindows is set; NO is removed from TeXShop's settings (AppKit reads it there),
    YES stays (it hides a NO for every application). A new user or a reset to the factory settings takes the key
    written for every application. TSPreferencesMigrateEarlierUser and TSPreferencesMoveApplePersistence run verbatim
    on settings kept in memory (TestAppKitIsolation.h: the domains of TeXShop and of every application are never
    the user's), with the shipped FactoryDefaults.plist, as the launch runs them;
  * with RestoreWindows NO, -[TSApplication restoreWindowWithIdentifier:state:completionHandler:], the funnel of
    every window macOS kept, brings none back (also windows kept before the setting changed), the windows of a
    document are made non-restorable (TSApplyRestoreWindows), and the source files are not watched
    (activateBauerPatch in TSAppDelegate);
  * with the default, nothing changes: the funnel hands the window to AppKit, windows stay restorable, files are watched.
The production functions and the method are taken verbatim (production_fragments); the stand-in NSApplication only
records what AppKit would do. Nothing is shown. That macOS then neither keeps nor restores the windows was checked
with the real application on macOS 26 (as with ApplePersistence NO before).

--mutations breaks one rule at a time and checks that the test notices."""
from pathlib import Path
import argparse
import json
import os
import plistlib
import subprocess
import sys
import tempfile
from production_fragments import method, verify_embedded
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
FILES = {
    'TSPreferenceLaunch.m': source_file(root, 'TSPreferenceLaunch.m'),
    'TSPreferenceProfile.m': source_file(root, 'TSPreferenceProfile.m'),
    'TSAdvancedFindSettings.m': source_file(root, 'TSAdvancedFindSettings.m'),
    'TSAdvancedFindSettings.h': source_file(root, 'TSAdvancedFindSettings.h'),
}
APP = source_file(root, 'TSApplication.m').read_text(encoding='utf-8')
DELEGATE = source_file(root, 'TSAppDelegate.m').read_text(encoding='utf-8', errors='surrogateescape')
DOCUMENT = source_file(root, 'TSDocument.m').read_text(encoding='latin1')
FACTORY = root / 'Resources/Defaults/FactoryDefaults.plist'
RESET = '        TSPreferencesMoveApplePersistence(SUD, @{});\n'
WATCH = '    activateBauerPatch = doAutoSave && [SUD boolForKey: WatchServerKey] && TSRestoresWindows();\n'
DOCUMENT_WINDOWS = ('    TSApplyRestoreWindows(textWindow);\n    TSApplyRestoreWindows(self.pdfKitWindow);\n'
                    '    TSApplyRestoreWindows(fullSplitWindow);\n')

MUTATIONS = {
    # The old key is looked for in TeXShop's settings only, not in those of every application.
    'no-global': ('TSPreferenceLaunch.m', '    if (old == nil)\n        old = TSSavedScalar([defaults persistentDomainForName:NSGlobalDomain] ?: @{}, OldApplePersistenceKey);\n', ''),
    # A RestoreWindows the user already set is overwritten by the old key.
    'overwrite': ('TSPreferenceLaunch.m', ' && savedSettings[RestoreWindowsKey] == nil)', ')'),
    # ApplePersistence YES is removed too, and a NO written for every application then counts for AppKit.
    'yes-removed': ('TSPreferenceLaunch.m', 'if (own != nil && ![own boolValue])', 'if (own != nil)'),
    # A new user or a reset does not take ApplePersistence NO written for every application.
    'reset-ignores-global': ('reset', RESET, ''),
    # The old key stays in TeXShop's settings, where AppKit would still read it.
    'old-kept': ('TSPreferenceLaunch.m', '        [defaults removeObjectForKey:OldApplePersistenceKey];\n', '        ;\n'),
    # The copy is made at every launch, also after the user removed RestoreWindows.
    'every-launch': ('TSPreferenceLaunch.m', '    if ([TSSavedScalar(savedSettings, ApplePersistenceMovedToRestoreWindowsKey) boolValue])\n        return;\n', ''),
    # The old key is not copied at all.
    'not-moved': ('TSPreferenceLaunch.m', '    TSPreferencesMoveApplePersistence(defaults, savedSettings);\n', ''),
    # Windows kept by macOS come back although RestoreWindows is NO.
    'funnel-passes': ('funnel', '    if (!TSRestoresWindows()) {', '    if (NO) {'),
    # The windows stay restorable, so macOS keeps them.
    'stay-restorable': ('apply', '        window.restorable = NO;', '        ;'),
    # The source files are watched whatever RestoreWindows says.
    'watch-ignores': ('watch', ' && TSRestoresWindows();', ';'),
}

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "globals.h"
#import "TSPreferenceLaunch.h"
#import "TestAppKitIsolation.h"
#define SUD [NSUserDefaults standardUserDefaults]

FUNCTIONS

// What AppKit's NSApplication does with a window it kept: recorded; it gives back a window.
@interface TestApplicationBase : NSApplication
@property BOOL superCalled;
@end
@implementation TestApplicationBase
- (BOOL)restoreWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state completionHandler:(void (^)(NSWindow *, NSError *))completionHandler
{
    self.superCalled = YES;
    completionHandler([[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES], nil);
    return YES;
}
@end
@interface TestApplication : TestApplicationBase
@end
@implementation TestApplication
FUNNEL
@end

int main(int argc, char **argv) { @autoreleasepool {
    // Before anything reads the settings: the domains set below, that of every application among them, stay in memory.
    TSInstallAppKitIsolation();
    NSDictionary *input = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:NULL];
    NSString *domain = NSBundle.mainBundle.bundleIdentifier;
    [SUD setPersistentDomain:input[@"app"] forName:domain];
    [SUD setPersistentDomain:input[@"global"] forName:NSGlobalDomain];
    // As TSAppDelegate: the saved settings, the migration of an earlier user, then the factory defaults registered.
    NSDictionary *savedSettings = [SUD persistentDomainForName:domain] ?: @{};
    NSString *fileName = [NSBundle.mainBundle pathForResource:@"FactoryDefaults" ofType:@"plist" inDirectory:@"Defaults"];
    NSDictionary *factory = [[NSString stringWithContentsOfFile:fileName encoding:NSUTF8StringEncoding error:NULL] propertyList];
    BOOL reset = TSPreferencesNeedFactoryReset(SUD);
    if (reset) {
        [SUD setPersistentDomain:factory forName:domain]; // -[TSPreferences registerFactoryDefaults]
RESET    } else
        TSPreferencesMigrateEarlierUser(SUD, savedSettings);
    [SUD registerDefaults:factory];

    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSDictionary *after = [SUD persistentDomainForName:domain];
    result[@"stored"] = after[RestoreWindowsKey] ? @([after[RestoreWindowsKey] boolValue]) : [NSNull null];
    result[@"mark"] = @([after[ApplePersistenceMovedToRestoreWindowsKey] boolValue]);
    result[@"oldLeft"] = @(after[OldApplePersistenceKey] != nil);
    result[@"globalLeft"] = @([SUD persistentDomainForName:NSGlobalDomain][OldApplePersistenceKey] != nil);
    result[@"restores"] = @(TSRestoresWindows());

    TestApplication *app = (TestApplication *)[TestApplication sharedApplication];
    [app setActivationPolicy:NSApplicationActivationPolicyProhibited];
    __block BOOL handled = NO;
    __block NSWindow *given = nil;
    BOOL recognized = [app restoreWindowWithIdentifier:@"w" state:[[NSKeyedUnarchiver alloc] initForReadingFromData:[NSKeyedArchiver archivedDataWithRootObject:@{} requiringSecureCoding:YES error:NULL] error:NULL]
                                     completionHandler:^(NSWindow *window, NSError *error) { handled = YES; given = window; }];
    result[@"funnel"] = @{@"recognized": @(recognized), @"handled": @(handled), @"window": @(given != nil), @"super": @(app.superCalled)};

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    window.restorable = YES;
    TSApplyRestoreWindows(window);
    result[@"restorable"] = @(window.isRestorable);

    BOOL doAutoSave = YES, activateBauerPatch = NO;
WATCH    result[@"watch"] = @(activateBauerPatch);
    NSData *json = [NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:NULL];
    fwrite(json.bytes, 1, json.length, stdout);
    return 0;
} }
'''

# (name, TeXShop's settings, settings of every application, RestoreWindows read at launch, what is stored,
#  ApplePersistence left in TeXShop's settings). An earlier user has TSHasBeenUsed and TetexBinPath; a new user not.
EARLIER = {'TSHasBeenUsed': 'YES', 'TetexBinPath': '/Library/TeX/texbin'}
CASES = [
    ('earlier user, nothing set', {**EARLIER}, {}, True, None, False),
    ('ApplePersistence NO', {**EARLIER, 'ApplePersistence': False}, {}, False, False, False),
    ('ApplePersistence "NO" as a string', {**EARLIER, 'ApplePersistence': 'NO'}, {}, False, False, False),
    ('ApplePersistence YES', {**EARLIER, 'ApplePersistence': True}, {}, True, True, True),
    ('ApplePersistence NO for every application', {**EARLIER}, {'ApplePersistence': False}, False, False, False),
    ('TeXShop YES before every application NO', {**EARLIER, 'ApplePersistence': True}, {'ApplePersistence': False}, True, True, True),
    ('RestoreWindows YES already set', {**EARLIER, 'ApplePersistence': False, 'RestoreWindows': True}, {}, True, True, False),
    ('moved before, ApplePersistence written again, RestoreWindows removed', {**EARLIER, 'ApplePersistence': False, 'ApplePersistenceMovedToRestoreWindows': True}, {}, True, None, True),
    ('RestoreWindows NO', {**EARLIER, 'RestoreWindows': False}, {}, False, False, False),
    ('new user', {}, {}, True, True, False),
    ('new user, ApplePersistence NO for every application', {}, {'ApplePersistence': False}, False, False, False),
    ('reset (no TeX path), ApplePersistence NO for TeXShop only', {'TSHasBeenUsed': 'YES', 'ApplePersistence': False}, {}, True, True, False),
]


def run(texts, funnel, apply_, watch, reset_, functions_text, tmp):
    """Builds the probe with the given production texts and runs every case; the failures."""
    app = tmp / 'Probe.app/Contents'
    (app / 'MacOS').mkdir(parents=True, exist_ok=True)
    (app / 'Resources/Defaults').mkdir(parents=True, exist_ok=True)
    (app / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'org.texshop.test.RestoreWindows', 'CFBundleExecutable': 'probe'}))
    (app / 'Resources/Defaults/FactoryDefaults.plist').write_text(FACTORY.read_text(encoding='utf-8'))
    program = PROGRAM.replace('FUNCTIONS', functions_text).replace('FUNNEL', funnel).replace('WATCH', watch).replace('RESET', reset_)
    (tmp / 'probe.m').write_text(program)
    for name, text in texts.items():
        (tmp / name).write_text(text)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wno-unused-parameter', '-Wno-deprecated-declarations', '-Wno-unused-variable',
                    '-Wno-unused-but-set-variable', '-I', str(tmp), '-I', str(root / 'Tests'), *include_args(root), '-framework', 'Cocoa', str(tmp / 'probe.m'),
                    str(tmp / 'TSPreferenceLaunch.m'), str(tmp / 'TSPreferenceProfile.m'), str(tmp / 'TSAdvancedFindSettings.m'),
                    str(source_file(root, 'TSRegexFindOptions.m')), str(source_file(root, 'globals.m')), '-o', str(app / 'MacOS/probe')], check=True)
    failures = []
    for index, (name, own, everyone, restores, stored, old_left) in enumerate(CASES):
        home = tmp / f'home{index}'
        (home / 'Library/Preferences').mkdir(parents=True)
        case = tmp / f'case{index}.json'
        case.write_text(json.dumps({'app': own, 'global': everyone}))
        env = {**os.environ, 'HOME': str(home), 'CFFIXED_USER_HOME': str(home), 'TMPDIR': str(tmp) + '/'}
        out = subprocess.run([str(app / 'MacOS/probe'), str(case)], capture_output=True, text=True, timeout=60, env=env)
        if out.returncode:
            failures.append(f'{name}: the probe failed: {out.stderr[-400:]}')
            continue
        got = json.loads(out.stdout)
        want = {'restores': restores, 'stored': stored, 'mark': True, 'restorable': restores, 'watch': restores,
                'oldLeft': old_left, 'globalLeft': 'ApplePersistence' in everyone,
                'funnel': {'recognized': True, 'handled': True, 'window': restores, 'super': restores}}
        for key in want:
            if got[key] != want[key]:
                failures.append(f'{name}: {key} is {got[key]}, not {want[key]}')
        print(('ok' if all(got[k] == want[k] for k in want) else 'FAIL') + f': {name}: restores={got["restores"]} stored={got["stored"]}')
    return failures


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mutations', action='store_true')
    args = parser.parse_args()
    texts = {name: path.read_text(encoding='utf-8') for name, path in FILES.items()}
    parts = {
        'funnel': method(APP, '- (BOOL)restoreWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state'),
        'restores': method(APP, 'BOOL TSRestoresWindows(void)'),
        'apply': method(APP, 'void TSApplyRestoreWindows(NSWindow *window)'),
        'watch': WATCH,
        'reset': RESET,
    }
    problems = []
    if DELEGATE.count('registerFactoryDefaults];\n        // ApplePersistence written for every application, as for earlier users.\n' + RESET) != 1:
        problems.append('the reset to the factory settings does not take ApplePersistence written for every application')
    if DELEGATE.count(WATCH) != 1:
        problems.append('TSAppDelegate does not decide the watching with TSRestoresWindows()')
    if '@"ApplePersistence"' in DELEGATE or '@"ApplePersistence"' in APP:
        problems.append('the launch or the application still reads ApplePersistence itself')
    if DOCUMENT.count(DOCUMENT_WINDOWS) != 1:
        problems.append('windowControllerDidLoadNib: does not make all three windows of a document follow RestoreWindows')
    if APP.count('    for (NSWindow *window in self.windows)\n        TSApplyRestoreWindows(window);\n    [super terminate:sender];\n') != 1:
        problems.append('-terminate: does not make every window follow RestoreWindows before AppKit keeps them')
    if DELEGATE.count(RESET + '        [SUD synchronize];\n') != 1:
        problems.append('the reset does not save RestoreWindows at once')
    if DELEGATE.count('    TSApplyRestoreWindowsToAllWindows();\n') != 1:
        problems.append('the launch does not make the other windows follow RestoreWindows')
    factory = plistlib.loads(FACTORY.read_bytes())
    if factory.get('RestoreWindows') != 'YES' or factory.get('ApplePersistenceMovedToRestoreWindows') != 'YES':
        problems.append('FactoryDefaults.plist must give RestoreWindows YES and carry the mark of the copy')
    for problem in problems:
        print('FAIL: ' + problem)

    def functions(parts):
        return parts['restores'] + '\n\n' + parts['apply'] + '\n'

    with tempfile.TemporaryDirectory(prefix='texshop-restore-windows-') as tmp:
        tmp = Path(tmp)
        failures = run(texts, parts['funnel'], parts['apply'], parts['watch'], parts['reset'], functions(parts), tmp / 'base')
        program = (tmp / 'base/probe.m').read_text()
        verify_embedded(program, [('complete method: funnel', APP, parts['funnel']), ('complete method: TSRestoresWindows', APP, parts['restores']),
                                  ('complete method: TSApplyRestoreWindows', APP, parts['apply']), ('statements: watch', DELEGATE, parts['watch']), ('statements: reset', DELEGATE, parts['reset'])])
        for failure in failures:
            print('FAIL: ' + failure)
        if failures or problems:
            sys.exit(1)
        print(f'PASS: {len(CASES)} cases of RestoreWindows and the old ApplePersistence')
        if not args.mutations:
            return
        missed = []
        for index, (mutation, (where, old, new)) in enumerate(sorted(MUTATIONS.items())):
            mutated_texts, mutated_parts = dict(texts), dict(parts)
            if where in mutated_texts:
                assert mutated_texts[where].count(old) == 1, mutation
                mutated_texts[where] = mutated_texts[where].replace(old, new)
            else:
                assert mutated_parts[where].count(old) == 1, mutation
                mutated_parts[where] = mutated_parts[where].replace(old, new)
            result = run(mutated_texts, mutated_parts['funnel'], mutated_parts['apply'], mutated_parts['watch'], mutated_parts['reset'], functions(mutated_parts), tmp / f'm{index}')
            print(('caught' if result else 'MISSED') + f': {mutation}' + (f' ({result[0]})' if result else ''))
            if not result:
                missed.append(mutation)
        if missed:
            sys.exit(f'FAIL: mutations not caught: {missed}')
        print(f'PASS: {len(MUTATIONS)} mutations caught')


if __name__ == '__main__':
    main()
