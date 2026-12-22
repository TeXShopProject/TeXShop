#!/usr/bin/env python3
"""Values an earlier version could save that no longer apply, after launch. The production launch branch of
TSAppDelegate and -[TSPreferences registerFactoryDefaults] are taken verbatim, as in run-find-method-migration.py, and
run on in-memory defaults with the shipped FactoryDefaults.plist. A TeX path of /usr/texbin becomes /Library/TeX/texbin
(set, never removed, so that the next launch does not reset every setting); an empty kpsewhich command or HTML home page
is removed, so that the default applies; the retired AutoReloadExternalPDF is removed, and set to NO it turns PdfRefresh
off unless a later version had been used; the highlight of what matched braces enclose, on for new users since 6.00,
is written off for an earlier user whose settings have no value for it, unless the settings of every application
have one, and a value saved stays; other values are left
alone. The factory defaults are registered at every
launch, also the first, so that a setting removed later in Settings falls back to its default. Nothing is displayed.

--mutations breaks one rule at a time and checks that the test notices."""
from pathlib import Path
import argparse
import importlib.util
import sys
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check

root = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('find_method_migration', Path(__file__).with_name('run-find-method-migration.py'))
harness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(harness)

MUTATIONS = {
    'a list read as one folder': ('TSPreferenceLaunch.m', '![binPath containsString:@":"] &&', 'YES &&'),
    '/usr/texbin is kept': ('TSPreferenceLaunch.m', 'isEqualToString:@"/usr/texbin"]', 'isEqualToString:@"/usr/texbin-none"]'),
    '/usr/texbin is removed instead of replaced': ('TSPreferenceLaunch.m',
        '        [defaults setObject:@"/Library/TeX/texbin" forKey:TetexBinPath];\n', '        [defaults removeObjectForKey:TetexBinPath];\n'),
    'an empty kpsewhich command is kept': ('TSPreferenceLaunch.m', '@[KpsetoolKey, HtmlHomeKey]', '@[HtmlHomeKey]'),
    'any HTML home page is removed': ('TSPreferenceLaunch.m',
        '[value stringByTrimmingCharactersInSet:spaces].length == 0', '[value stringByTrimmingCharactersInSet:spaces].length >= 0'),
    'AutoReloadExternalPDF NO is not carried over': ('TSPreferenceLaunch.m',
        '        [defaults setBool:NO forKey:PdfRefreshKey];\n', '        ;\n'),
    'AutoReloadExternalPDF stays': ('TSPreferenceLaunch.m',
        '        [defaults removeObjectForKey:OldAutoReloadExternalPDFKey];\n', '        ;\n'),
    'AutoReloadExternalPDF YES turns PdfRefresh off': ('TSPreferenceLaunch.m',
        'if (autoReload != nil && ![autoReload boolValue] && !usedLater)', 'if (autoReload != nil && !usedLater)'),
    'a PdfRefresh chosen in 6.00 is overridden': ('TSPreferenceLaunch.m',
        'savedSettings[FindMethodSwitchedToAdvancedFindKey] != nil || ', ''),
    'a PdfRefresh chosen in 5.60 beta 8 is overridden': ('TSPreferenceLaunch.m',
        ' || savedSettings[FullSplitSourceFractionKey] != nil', ''),
    'enclosed content is off for new users': ('FactoryDefaults.plist', '<key>HighlightContentEnabled</key>\n\t<string>YES</string>', '<key>HighlightContentEnabled</key>\n\t<string>NO</string>'),
    'enclosed content is not kept off for earlier users': ('TSPreferenceLaunch.m', '    TSPreferencesKeepEnclosedContentAsBefore(defaults, savedSettings);\n', ''),
    'enclosed content of every application is hidden': ('TSPreferenceLaunch.m', ' && ([defaults persistentDomainForName:NSGlobalDomain] ?: @{})[HighlightContentEnabledKey] == nil)', ')'),
    'enclosed content saved on is turned off': ('TSPreferenceLaunch.m', '    if (savedSettings[HighlightContentEnabledKey] == nil && ', '    if (YES && '),
    'the first launch registers no defaults': ('TSAppDelegate.m',
        '\t[SUD registerDefaults:factoryDefaults];\n', '\tif (savedSettings.count) [SUD registerDefaults:factoryDefaults];\n'),
}

MAIN = r"""
int main(int argc, const char *argv[])
{
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        // After NSApplication, which installs a handler of its own (FailOnException comes with the harness).
        NSSetUncaughtExceptionHandler(FailOnException);
        NSString *library = @"/Library/TeX/texbin";
        NSDictionary *earlier = @{@"TSHasBeenUsed": @"YES", @"TetexBinPath": library, @"FindMethodSwitchedToAdvancedFind": @YES, @"Mine": @"kept"};
        NSMutableDictionary *(^with)(NSDictionary *) = ^NSMutableDictionary *(NSDictionary *b) {
            NSMutableDictionary *m = [earlier mutableCopy]; [m addEntriesFromDictionary:b]; return m; };
        NSString *factoryKpsetool = @"kpsewhich -progname=latex", *factoryHome = @"https://texshop.app";

        for (NSString *path in @[@"/usr/texbin", @"/usr/texbin/", @" /usr/texbin ", @"/usr//texbin"]) {
            Launch(with(@{@"TetexBinPath": path}));
            Check([Saved()[@"TetexBinPath"] isEqual:library], [NSString stringWithFormat:@"%@ becomes /Library/TeX/texbin, stored", path]);
            Relaunch();
            Check([Saved()[@"TetexBinPath"] isEqual:library] && [[SUD stringForKey:@"Mine"] isEqual:@"kept"], @"and the next launch keeps the settings");
        }
        // A value that lists several folders (#119) stays, also one that would read /usr/texbin as one path.
        for (NSString *path in @[library, @"/usr/local/texlive/2026/bin/universal-darwin", @"/usr/texbin2", @"~/texbin", @"/opt:/../usr/texbin", @"~/bin:/usr/texbin"]) {
            Launch(with(@{@"TetexBinPath": path}));
            Check([Saved()[@"TetexBinPath"] isEqual:path], [NSString stringWithFormat:@"%@ stays", path]);
        }
        Launch(with(@{@"Kpsetool": @"", @"HtmlHome": @"  ", @"Mine": @"kept"}));
        Check(Saved()[@"Kpsetool"] == nil && Saved()[@"HtmlHome"] == nil, @"an empty kpsewhich command and home page are removed");
        Check([[SUD stringForKey:@"Kpsetool"] isEqual:factoryKpsetool] && [[SUD stringForKey:@"HtmlHome"] isEqual:factoryHome], @"and their defaults apply");
        Check([[SUD stringForKey:@"Mine"] isEqual:@"kept"], @"other settings stay");
        Launch(with(@{@"Kpsetool": @"kpsewhich -format=tex", @"HtmlHome": @"https://tug.org"}));
        Check([Saved()[@"Kpsetool"] isEqual:@"kpsewhich -format=tex"] && [Saved()[@"HtmlHome"] isEqual:@"https://tug.org"], @"values set stay");
        Launch(with(@{@"AlternateEngine": @"", @"AltPath": @""}));
        Check([Saved()[@"AlternateEngine"] isEqual:@""] && [Saved()[@"AltPath"] isEqual:@""], @"other empty values stay");

        // AutoReloadExternalPDF of 5.60 beta 1-7: NO kept the preview from watching for PDFs changed by other apps.
        // From those betas straight: no mark of 6.00 yet.
        NSMutableDictionary *(^from560)(NSDictionary *) = ^NSMutableDictionary *(NSDictionary *b) {
            NSMutableDictionary *m = with(b); [m removeObjectForKey:@"FindMethodSwitchedToAdvancedFind"]; return m; };
        for (id no in @[@NO, @"NO", @"0", @0]) {
            Launch(from560(@{@"AutoReloadExternalPDF": no, @"PdfRefresh": @YES}));
            Check(Saved()[@"AutoReloadExternalPDF"] == nil && [Saved()[@"PdfRefresh"] isEqual:@NO] && ![SUD boolForKey:@"PdfRefresh"],
                [NSString stringWithFormat:@"from 5.60 beta, AutoReloadExternalPDF %@ (%@) turns PdfRefresh off and is removed", no, [no class]]);
            Relaunch();
            Check(Saved()[@"AutoReloadExternalPDF"] == nil && ![SUD boolForKey:@"PdfRefresh"], @"and the next launch keeps it so");
            [SUD setBool:YES forKey:@"PdfRefresh"];
            Relaunch();
            Check([SUD boolForKey:@"PdfRefresh"], @"and PdfRefresh turned on afterwards stays on");
        }
        Launch(from560(@{@"AutoReloadExternalPDF": @NO}));
        Check(Saved()[@"AutoReloadExternalPDF"] == nil && [Saved()[@"PdfRefresh"] isEqual:@NO], @"from 5.60 beta, AutoReloadExternalPDF NO turns off a PdfRefresh never set");
        for (id yes in @[@YES, @"YES"]) {
            Launch(from560(@{@"AutoReloadExternalPDF": yes, @"PdfRefresh": @YES}));
            Check(Saved()[@"AutoReloadExternalPDF"] == nil && [Saved()[@"PdfRefresh"] isEqual:@YES],
                [NSString stringWithFormat:@"from 5.60 beta, AutoReloadExternalPDF %@ is removed, PdfRefresh stays on", yes]);
        }
        Launch(from560(@{@"AutoReloadExternalPDF": @YES, @"PdfRefresh": @NO}));
        Check(Saved()[@"AutoReloadExternalPDF"] == nil && [Saved()[@"PdfRefresh"] isEqual:@NO], @"AutoReloadExternalPDF YES does not turn PdfRefresh on");
        Launch(from560(@{@"AutoReloadExternalPDF": @YES}));
        Check(Saved()[@"AutoReloadExternalPDF"] == nil && Saved()[@"PdfRefresh"] == nil, @"AutoReloadExternalPDF YES writes no PdfRefresh");
        // After 6.00 had been used, which paid no heed to AutoReloadExternalPDF: PdfRefresh is as chosen there.
        for (id refresh in @[@YES, @NO]) {
            Launch(with(@{@"AutoReloadExternalPDF": @NO, @"PdfRefresh": refresh}));
            Check(Saved()[@"AutoReloadExternalPDF"] == nil && [Saved()[@"PdfRefresh"] isEqual:refresh],
                [NSString stringWithFormat:@"after 6.00, AutoReloadExternalPDF NO is removed and PdfRefresh %@ stays", refresh]);
        }
        Launch(with(@{@"AutoReloadExternalPDF": @NO}));
        Check(Saved()[@"AutoReloadExternalPDF"] == nil && Saved()[@"PdfRefresh"] == nil, @"after 6.00, nothing writes PdfRefresh");
        // 5.60 beta 8-10 paid no heed to it either; they leave the divider of the single window once it is dragged.
        for (id refresh in @[@YES, @NO]) {
            Launch(from560(@{@"AutoReloadExternalPDF": @NO, @"PdfRefresh": refresh, @"FullSplitSourceFraction": @0.379}));
            Check(Saved()[@"AutoReloadExternalPDF"] == nil && [Saved()[@"PdfRefresh"] isEqual:refresh] && [Saved()[@"FullSplitSourceFraction"] isEqual:@0.379],
                [NSString stringWithFormat:@"after 5.60 beta 8, AutoReloadExternalPDF NO is removed and PdfRefresh %@ stays", refresh]);
        }
        Launch(with(@{@"PdfRefresh": @YES}));
        Check([Saved()[@"PdfRefresh"] isEqual:@YES], @"without AutoReloadExternalPDF, PdfRefresh stays");
        Launch(from560(@{}));
        Check(Saved()[@"PdfRefresh"] == nil, @"and nothing writes PdfRefresh");

        // What matched braces enclose: highlighted for new users since 6.00, off as before for an earlier user whose
        // settings have no value for it, as saved otherwise.
        Launch(with(@{}));
        Check([Saved()[@"HighlightContentEnabled"] isEqual:@NO] && ![SUD boolForKey:@"HighlightContentEnabled"], @"an earlier user without the setting keeps enclosed content off, stored");
        Relaunch();
        Check(![SUD boolForKey:@"HighlightContentEnabled"], @"and the next launch keeps it so");
        [SUD setBool:YES forKey:@"HighlightContentEnabled"];
        Relaunch();
        Check([SUD boolForKey:@"HighlightContentEnabled"], @"and turned on afterwards it stays on");
        // Set for every application (in memory): it keeps counting, so nothing is written for TeXShop.
        for (id value in @[@YES, @NO]) {
            Reset(with(@{}));
            [SUD setPersistentDomain:@{@"HighlightContentEnabled": value} forName:NSGlobalDomain];
            [[LaunchProbe new] launch];
            Check(Saved()[@"HighlightContentEnabled"] == nil && [[SUD persistentDomainForName:NSGlobalDomain][@"HighlightContentEnabled"] isEqual:value],
                  [NSString stringWithFormat:@"an earlier user's enclosed content %@ for every application is not hidden by one for TeXShop", value]);
        }
        for (id value in @[@YES, @"YES", @NO, @"NO"]) {
            Launch(with(@{@"HighlightContentEnabled": value}));
            Check([Saved()[@"HighlightContentEnabled"] isEqual:value], [NSString stringWithFormat:@"an earlier user's enclosed content %@ (%@) stays", value, [value class]]);
        }

        // A new user: everything from the factory defaults, which are also registered.
        Launch(@{});
        Check([SUD boolForKey:@"HighlightContentEnabled"] && [Saved()[@"HighlightContentEnabled"] boolValue], @"a new user has enclosed content highlighted");
        Check([Saved()[@"TetexBinPath"] isEqual:library], @"a new user starts with /Library/TeX/texbin");
        [SUD removeObjectForKey:@"Kpsetool"];
        Check([[SUD stringForKey:@"Kpsetool"] isEqual:factoryKpsetool], @"at the first launch, a setting removed falls back to its registered default");
        Launch(with(@{}));
        [SUD removeObjectForKey:@"HtmlHome"];
        Check([[SUD stringForKey:@"HtmlHome"] isEqual:factoryHome], @"at a later launch too");
        Launch(@{});
        Relaunch();
        Check([SUD boolForKey:@"HighlightContentEnabled"] && [Saved()[@"HighlightContentEnabled"] boolValue], @"a new user's enclosed content stays on at the next launch");
        if (failures)
            return 1;
        puts("PASS: /usr/texbin becomes /Library/TeX/texbin, empty kpsewhich and home page fall back to their defaults, AutoReloadExternalPDF NO becomes PdfRefresh NO, enclosed content on for new users only, defaults registered at every launch");
    }
    return 0;
}
"""


def run(texts):
    program = harness.PROGRAM[:harness.PROGRAM.index('int main(')] + MAIN
    saved = harness.PROGRAM
    harness.PROGRAM = program
    try:
        return harness.run(texts)
    finally:
        harness.PROGRAM = saved


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mutations', action='store_true')
    args = parser.parse_args()
    texts = {name: path.read_text(encoding='utf-8', errors='surrogateescape') for name, path in harness.FILES.items()}
    result = run(texts)
    print(result.stdout + result.stderr, end='')
    if result.returncode:
        if not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit('FAIL: retired setting values after launch')
    if args.mutations:
        missed = []
        for name, (file, *pairs) in MUTATIONS.items():
            mutated = dict(texts)
            for old, new in zip(pairs[::2], pairs[1::2]):
                mutated[file] = replace_counted(mutated[file], old, new, name)
            result = run(mutated)
            if not require_failed_check(name, result):
                print(f'FAIL: mutation {name!r} was not detected')
                missed.append(name)
                continue
            first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
            print(f'PASS: detected mutation {name!r}: {first}')
        if missed:
            sys.exit(1)


if __name__ == '__main__':
    main()
