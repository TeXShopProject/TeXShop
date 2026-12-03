#!/usr/bin/env python3
"""Engine profiles: the table of keys each one writes, the profile the settings match, whether latexmk runs,
the language-based first-launch choice, and an apply that writes only the profile's keys. Each production rule is
then removed in turn, and the probe must notice."""
from pathlib import Path
import json, plistlib, subprocess, sys, tempfile
from source_tree import include_args, source_file

R = Path(__file__).resolve().parents[1]
FACTORY = R / 'Resources/Defaults/FactoryDefaults.plist'
PDF = '-file-line-error -synctex=1'
LUA = '--file-line-error --synctex=1'
SIMP = '--extratexopts "-file-line-error -synctex=1"'
PT = '-ot "-synctex=1 -file-line-error"'
DVIPDF = '-e "$dvipdf=q/dvipdfmx %O -o %D %S/"'
# The expected table, written out independently of the source: place, LaTeX, TeX, LaTeX with latexmk, BibTeX,
# the index command, the MetaPost command and the kpsewhich command of Open Style File.
TABLE = {
    1: (100, 'pdflatex ' + PDF, 'pdftex ' + PDF, 'latexmk -pdf -e "$pdflatex=q/pdflatex -synctex=1 -file-line-error/" -norc', 'bibtex', 'makeindex', 'mpost', 'kpsewhich -progname=latex'),
    2: (100, 'xelatex ' + PDF, 'xetex ' + PDF, 'latexmk -xelatex -e "$xelatex=q/xelatex -synctex=1 -file-line-error/" -norc', 'bibtex', 'makeindex', 'mpost', 'kpsewhich -progname=xelatex'),
    3: (100, 'lualatex ' + LUA, 'luatex ' + LUA, 'latexmk -lualatex -e "$lualatex=q/lualatex --synctex=1 --file-line-error/" -norc', 'bibtex', 'makeindex', 'mpost', 'kpsewhich -progname=lualatex'),
    4: (101, 'simpdftex latex --mode dvipdfmx ' + SIMP, 'simpdftex etex --mode dvipdfmx ' + SIMP,
        'latexmk -pdfdvi -e "$latex=q/latex -synctex=1 -file-line-error/" ' + DVIPDF + ' -norc', 'bibtex', 'makeindex', 'mpost', 'kpsewhich -progname=latex'),
    5: (100, 'lualatex ' + LUA, 'luatex ' + LUA,
        'latexmk -lualatex -e "$lualatex=q/lualatex --synctex=1 --file-line-error/" -e "$bibtex=q/upbibtex/" -e "$makeindex=q/upmendex/" -norc', 'upbibtex', 'upmendex', 'mpost', 'kpsewhich -progname=lualatex'),
    6: (101, 'ptex2pdf -l ' + PT, 'ptex2pdf -e ' + PT,
        'latexmk -pdfdvi -e "$latex=q/platex -synctex=1 -file-line-error/" -e "$bibtex=q/pbibtex/" -e "$makeindex=q/mendex/" ' + DVIPDF + ' -norc', 'pbibtex', 'mendex', 'pmpost', 'kpsewhich -progname=platex'),
    7: (101, 'ptex2pdf -u -l ' + PT, 'ptex2pdf -e -u ' + PT,
        'latexmk -pdfdvi -e "$latex=q/uplatex -synctex=1 -file-line-error/" -e "$bibtex=q/upbibtex/" -e "$makeindex=q/upmendex/" ' + DVIPDF + ' -norc', 'upbibtex', 'upmendex', 'upmpost', 'kpsewhich -progname=uplatex'),
    8: (101, 'simpdftex latex --maxpfb ' + SIMP, 'simpdftex etex --maxpfb ' + SIMP,
        'latexmk -pdfps -e "$latex=q/latex -synctex=1 -file-line-error/" -norc', 'bibtex', 'makeindex', 'mpost', 'kpsewhich -progname=latex'),
}
JAPANESE = {5, 6, 7}


def expected(profile, latexmk):
    place, latex, tex, mk, bib, index, metapost, kpsewhich = TABLE[profile]
    direct = place == 100
    values = {'DefaultScript': place, 'LatexCommand' if direct else 'LatexGSCommand': mk if latexmk else latex,
              'TexCommand' if direct else 'TexGSCommand': tex, 'BibTeXengine': bib,
              'MakeIndexEngine': index, 'MetaPostEngine': metapost, 'Kpsetool': kpsewhich, 'ptexUtfOutput': profile == 6}
    if profile in JAPANESE:
        values.update({'Encoding': 'UTF-8 Unicode', 'AutomaticUTF8MACtoUTF8Conversion': True, 'SpellingAutomaticDefault': True, 'SpellingLanguageDefault': ' ',
                       'AutoCompleteEnabled': True})
    return values


EXPECTED = {f'{p}.{int(mk)}': expected(p, mk) for p in TABLE for mk in (False, True)}

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "MemoryDefaults.h"
#import "TSPreferenceProfile.h"
static int failures;
static void check(BOOL ok, NSString *why) { if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", why.UTF8String); } }
static BOOL semantic(id stored, id value) {
    if ([value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return [stored boolValue] == [value boolValue];
    return [stored isEqual:value];
}
static BOOL same(id a, id b) {
    if ([a isKindOfClass:NSNumber.class] && [b isKindOfClass:NSNumber.class]) return [a isEqualToNumber:b];
    return [a isEqual:b];
}
int main(int argc, char **argv) { @autoreleasepool {
    NSDictionary *table = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:NULL];
    NSDictionary *factory = [NSDictionary dictionaryWithContentsOfFile:@(argv[2])];
    // 1. The table: exactly the expected keys and values for every profile and form.
    NSMutableSet *seen = [NSMutableSet set];
    for (NSArray<NSNumber *> *section in TSEngineProfileMenuSections()) for (NSNumber *p in section) {
        check(![seen containsObject:p], @"each profile appears once in the menu"); [seen addObject:p];
        check(TSEngineProfileTitle(p.integerValue).length > 0, @"each profile has a title");
        for (NSNumber *mk in @[@NO, @YES]) {
            NSDictionary *want = table[[NSString stringWithFormat:@"%@.%d", p, mk.intValue]];
            NSDictionary *got = TSEngineProfileValues(p.integerValue, mk.boolValue);
            check([[NSSet setWithArray:got.allKeys] isEqualToSet:[NSSet setWithArray:want.allKeys]],
                  [NSString stringWithFormat:@"profile %@ latexmk %@ writes exactly its keys: %@", p, mk, got.allKeys]);
            for (NSString *key in want) check(same(got[key], want[key]), [NSString stringWithFormat:@"profile %@ latexmk %@ value of %@: %@", p, mk, key, got[key]]);
        }
    }
    check(seen.count == 8, @"eight profiles");
    check([TSEngineProfileMenuSections().lastObject isEqual:@[@8]], @"the dvips profile alone is under Other");
    check([TSEngineProfileMenuSections()[1] isEqual:@[@5, @7, @6]], @"the Japanese profiles are LuaLaTeX, then upLaTeX, then pLaTeX");
    check(TSEngineProfileValues(0, NO).count == 0 && TSEngineProfileValues(9, YES).count == 0 && TSEngineProfileTitle(9) == nil, @"unknown profiles write nothing");
    // 2. Matching: each profile and form matches itself, on top of other settings.
    for (NSArray<NSNumber *> *section in TSEngineProfileMenuSections()) for (NSNumber *p in section) for (NSNumber *mk in @[@NO, @YES]) {
        TSMemoryDefaults *d = [TSMemoryDefaults new]; [d registerDefaults:factory];
        [d.values addEntriesFromDictionary:TSEngineProfileValues(p.integerValue, mk.boolValue)];
        BOOL latexmk = !mk.boolValue;
        check(TSEngineProfileMatchingSettings(d, &latexmk) == p.integerValue && latexmk == mk.boolValue,
              [NSString stringWithFormat:@"profile %@ latexmk %@ is recognized", p, mk]);
        // Every value the profile writes decides, the settings that go with the commands too: one changed
        // value is Custom, and putting it back is the profile again.
        NSDictionary *own = TSEngineProfileValues(p.integerValue, mk.boolValue);
        for (NSString *key in own) {
            id saved = d.values[key];
            // Key bindings, which the Japanese profiles turn on, do not decide: off, the settings are the profile still.
            if ([key isEqualToString:@"AutoCompleteEnabled"]) {
                check(!TSEngineProfileKeyDecidesMatch(key) && TSEngineProfileIsJapanese(p.integerValue), @"only the Japanese profiles write key bindings, which do not decide");
                d.values[key] = @NO;
                check(TSEngineProfileMatchingSettings(d, NULL) == p.integerValue, [NSString stringWithFormat:@"profile %@ with key bindings off is the profile still", p]);
                [d.values removeObjectForKey:key];
                check(TSEngineProfileMatchingSettings(d, NULL) == p.integerValue, [NSString stringWithFormat:@"profile %@ with the factory key bindings is the profile still", p]);
                d.values[key] = saved;
                continue;
            }
            check(TSEngineProfileKeyDecidesMatch(key), [NSString stringWithFormat:@"%@ decides the match", key]);
            id other = [own[key] isKindOfClass:NSString.class] ? [own[key] stringByAppendingString:@"x"] : @(![own[key] boolValue] + ([own[key] integerValue] > 1 ? 7 : 0));
            d.values[key] = other;
            check(TSEngineProfileMatchingSettings(d, NULL) == 0, [NSString stringWithFormat:@"profile %@ with another %@ is Custom", p, key]);
            d.values[key] = saved;
            check(TSEngineProfileMatchingSettings(d, NULL) == p.integerValue, [NSString stringWithFormat:@"profile %@ with %@ again", p, key]);
        }
        // Settings no profile writes do not decide.
        d.values[@"FindMethod"] = @0; d.values[@"TetexBinPath"] = @"/elsewhere";
        if (!TSEngineProfileIsJapanese(p.integerValue)) { d.values[@"Encoding"] = @"DOSJapanese"; d.values[@"SpellingAutomaticDefault"] = @NO; }
        check(TSEngineProfileMatchingSettings(d, NULL) == p.integerValue, @"settings that the profile does not write do not change the match");
        // A command typed by hand, or another BibTeX engine, is Custom.
        NSString *key = [TSEngineProfileValues(p.integerValue, mk.boolValue)[@"DefaultScript"] integerValue] == 100 ? @"LatexCommand" : @"LatexGSCommand";
        d.values[key] = [d.values[key] stringByAppendingString:@" --shell-escape"];
        check(TSEngineProfileMatchingSettings(d, NULL) == 0, [NSString stringWithFormat:@"edited command of %@ is Custom", p]);
        d.values[key] = TSEngineProfileValues(p.integerValue, mk.boolValue)[key];
        d.values[@"BibTeXengine"] = @"biber";
        check(TSEngineProfileMatchingSettings(d, NULL) == 0, [NSString stringWithFormat:@"another BibTeX engine with %@ is Custom", p]);
        d.values[@"BibTeXengine"] = TSEngineProfileValues(p.integerValue, mk.boolValue)[@"BibTeXengine"];
        d.values[@"DefaultScript"] = @102;
        check(TSEngineProfileMatchingSettings(d, NULL) == 0, @"the personal script is Custom");
        d.values[@"DefaultScript"] = TSEngineProfileValues(p.integerValue, mk.boolValue)[@"DefaultScript"];
        // The commands as earlier versions wrote them, with two hyphens for every engine (and one inside latexmk),
        // still match: the number of hyphens of a TeX option does not decide.
        for (NSString *command in @[@"LatexCommand", @"TexCommand", @"LatexGSCommand", @"TexGSCommand"]) {
            NSString *value = TSEngineProfileValues(p.integerValue, mk.boolValue)[command];
            if (value == nil) continue;
            NSString *former = [[[value stringByReplacingOccurrencesOfString:@" -file-line-error -synctex=1" withString:@" --file-line-error --synctex=1"]
                stringByReplacingOccurrencesOfString:@"q/lualatex --synctex=1 --file-line-error/" withString:@"q/lualatex -synctex=1 -file-line-error/"]
                stringByReplacingOccurrencesOfString:@"--extratexopts \"-file-line-error" withString:@"--extratexopts \"-file-line-error"];
            d.values[command] = former;
        }
        check(TSEngineProfileMatchingSettings(d, NULL) == p.integerValue, [NSString stringWithFormat:@"profile %@ as earlier versions wrote its commands still matches", p]);
        for (NSString *command in @[@"LatexCommand", @"TexCommand", @"LatexGSCommand", @"TexGSCommand"])
            if (TSEngineProfileValues(p.integerValue, mk.boolValue)[command]) d.values[command] = TSEngineProfileValues(p.integerValue, mk.boolValue)[command];
    }
    // The keys watched for the menu: every key of every profile, once.
    NSMutableSet *all = [NSMutableSet set];
    for (NSArray<NSNumber *> *section in TSEngineProfileMenuSections()) for (NSNumber *p in section) for (NSNumber *mk in @[@NO, @YES])
        [all addObjectsFromArray:TSEngineProfileValues(p.integerValue, mk.boolValue).allKeys];
    check([all containsObject:@"AutoCompleteEnabled"], @"a profile writes key bindings");
    [all removeObject:@"AutoCompleteEnabled"];
    check([[NSSet setWithArray:TSEngineProfileKeys()] isEqualToSet:all] && TSEngineProfileKeys().count == all.count, [NSString stringWithFormat:@"watched keys: %@", TSEngineProfileKeys()]);
    for (NSString *key in @[@"MakeIndexEngine", @"MetaPostEngine", @"BibTeXengine", @"Encoding", @"ptexUtfOutput", @"SpellingLanguageDefault", @"AutomaticUTF8MACtoUTF8Conversion"])
        check([TSEngineProfileKeys() containsObject:key], [NSString stringWithFormat:@"%@ is watched", key]);
    // The watcher calls its handler once on the main queue for a burst of changes, for each watched key, and not
    // for other keys or after it is released.
    {
        TSMemoryDefaults *k = [TSMemoryDefaults new]; [k registerDefaults:factory];
        __block NSUInteger calls = 0, offMain = 0;
        // Each call is counted where it runs; one off the main thread fails below.
        TSEngineProfileWatcher *watcher = [[TSEngineProfileWatcher alloc] initWithDefaults:k handler:^{ if (!NSThread.isMainThread) offMain++; calls++; }];
        check(watcher != nil, @"a watcher is made");
        void (^drain)(void) = ^{ for (int i = 0; i < 5; i++) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]]; };
        TSEngineProfileApply(k, TSEngineProfileValues(7, YES)); drain();
        check(calls == 1, [NSString stringWithFormat:@"one call for a whole profile: %lu", (unsigned long)calls]);
        for (NSString *key in TSEngineProfileKeys()) {
            NSUInteger before = calls; [k setObject:@"changed" forKey:key]; drain();
            check(calls == before + 1, [NSString stringWithFormat:@"a change of %@ is seen", key]);
        }
        NSUInteger before = calls; [k setObject:@"x" forKey:@"FindMethod"]; [k setObject:@"/x" forKey:@"TetexBinPath"]; drain();
        check(calls == before, @"other keys are not watched");
        __block BOOL fromThread = NO;
        before = calls;
        [NSThread detachNewThreadWithBlock:^{ [k setObject:@"elsewhere" forKey:@"MakeIndexEngine"]; fromThread = YES; }];
        for (int i = 0; i < 100 && (!fromThread || calls == before); i++) drain();
        check(calls == before + 1, @"a change made on another thread is handled on the main queue");
        @autoreleasepool { watcher = nil; }
        before = calls; [k setObject:@"after" forKey:@"MakeIndexEngine"]; drain();
        check(calls == before, @"a released watcher stops");
        check(offMain == 0, [NSString stringWithFormat:@"the handler runs on the main thread: %lu calls off it", (unsigned long)offMain]);
    }
    TSMemoryDefaults *fresh = [TSMemoryDefaults new]; [fresh registerDefaults:factory];
    BOOL mk = YES;
    check(TSEngineProfileMatchingSettings(fresh, &mk) == 1 && !mk, @"factory settings are pdfLaTeX");
    // Settings of the earlier upTeX (ptex2pdf) profile.
    TSMemoryDefaults *upTeX = [TSMemoryDefaults new]; [upTeX registerDefaults:factory];
    [upTeX.values addEntriesFromDictionary:@{@"DefaultScript": @101, @"LatexGSCommand": @"ptex2pdf -u -l -ot \"-synctex=1 -file-line-error\"",
        @"TexGSCommand": @"ptex2pdf -e -u -ot \"-synctex=1 -file-line-error\"", @"BibTeXengine": @"upbibtex",
        @"LatexCommand": @"lualatex --file-line-error --synctex=1", @"TexCommand": @"luatex --file-line-error --synctex=1"}];
    // They have the commands but not the settings that go with them: Custom, until those are set as well.
    check(TSEngineProfileMatchingSettings(upTeX, NULL) == 0, @"the earlier upTeX (ptex2pdf) commands alone are Custom");
    [upTeX.values addEntriesFromDictionary:@{@"MakeIndexEngine": @"upmendex", @"MetaPostEngine": @"upmpost", @"ptexUtfOutput": @"NO", @"Encoding": @"UTF-8 Unicode",
        @"AutomaticUTF8MACtoUTF8Conversion": @"YES", @"SpellingAutomaticDefault": @YES, @"SpellingLanguageDefault": @" "}];
    // The kpsewhich command decides as well: the factory one is not that of upLaTeX.
    check(TSEngineProfileMatchingSettings(upTeX, NULL) == 0, @"the earlier upTeX (ptex2pdf) settings with the factory kpsewhich command are Custom");
    upTeX.values[@"Kpsetool"] = @"kpsewhich -progname=uplatex";
    check(TSEngineProfileMatchingSettings(upTeX, NULL) == 7, @"the earlier upTeX (ptex2pdf) settings with the rest are upLaTeX + dvipdfmx");
    upTeX.values[@"LatexGSCommand"] = @"  ptex2pdf -u -l -ot \"-synctex=1 -file-line-error\"\n";
    check(TSEngineProfileMatchingSettings(upTeX, NULL) == 7, @"surrounding blanks do not decide");
    // 3. Apply: only the profile's keys, one deferred notification, and the keys that changed.
    TSMemoryDefaults *d = [TSMemoryDefaults new]; [d registerDefaults:factory];
    d.values[@"FindMethod"] = @0; d.values[@"Encoding"] = @"DOSJapanese"; d.values[@"LatexCommand"] = @"mine";
    d.values[@"ConvertLF"] = @NO; d.values[@"SpellingLanguageDefault"] = @"en";
    NSDictionary *before = [d.values copy];
    __block NSUInteger notes = 0; __block BOOL deferred = NO;
    id token = [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:d queue:nil
        usingBlock:^(NSNotification *n) { notes++; deferred = !TSPreferenceProfileIsApplying(); }];
    NSDictionary *values = TSEngineProfileValues(7, NO);
    NSMutableSet *want = [NSMutableSet set];
    for (NSString *key in values) if (!semantic([d objectForKey:key], values[key])) [want addObject:key];
    check(want.count >= 5 && ![want containsObject:@"ptexUtfOutput"], [NSString stringWithFormat:@"the factory already has some of the values: %@", want]);
    NSSet *changed = TSEngineProfileApply(d, values);
    [NSNotificationCenter.defaultCenter removeObserver:token];
    check(notes == 1 && deferred, @"one notification, after every key is stored");
    check(!TSPreferenceProfileIsApplying(), @"applying ends");
    for (NSString *key in values) check(same(d.values[key], values[key]), [NSString stringWithFormat:@"applied %@", key]);
    for (NSString *key in before) if (values[key] == nil) check([d.values[key] isEqual:before[key]], [NSString stringWithFormat:@"untouched %@", key]);
    NSMutableSet *written = [NSMutableSet setWithArray:before.allKeys]; [written addObjectsFromArray:values.allKeys];
    check(d.values.count == written.count && [d.values[@"Encoding"] isEqual:@"UTF-8 Unicode"], @"no other key is written; a Japanese profile sets UTF-8");
    check([d.values[@"LatexCommand"] isEqual:@"mine"], @"the other place keeps the user's command");
    check([changed isEqualToSet:want], [NSString stringWithFormat:@"changed keys: %@", changed]);
    check(TSEngineProfileApply(d, values).count == 0, @"applying again changes nothing");
    // 4b. Whether latexmk runs now, for a profile and for commands typed by hand.
    TSMemoryDefaults *typed = [TSMemoryDefaults new]; [typed registerDefaults:factory];
    check(!TSEngineProfileSettingsUseLatexmk(typed), @"factory settings run the engine once");
    [typed.values addEntriesFromDictionary:TSEngineProfileValues(6, YES)];
    check(TSEngineProfileSettingsUseLatexmk(typed), @"a latexmk profile runs latexmk");
    typed.values[@"LatexGSCommand"] = @" latexmk -pdfdvi mine";
    check(TSEngineProfileMatchingSettings(typed, NULL) == 0 && TSEngineProfileSettingsUseLatexmk(typed), @"a latexmk command typed by hand runs latexmk");
    typed.values[@"LatexGSCommand"] = @"latexmkfoo"; check(!TSEngineProfileSettingsUseLatexmk(typed), @"only the program latexmk counts");
    typed.values[@"DefaultScript"] = @100; typed.values[@"LatexCommand"] = @"latexmk"; check(TSEngineProfileSettingsUseLatexmk(typed), @"the command of the default method decides");
    // 5. The first-launch choice.
    check(TSEngineProfileForLanguages(@[@"ja-JP", @"en"]) == 5 && TSEngineProfileForLanguages(@[@"ja"]) == 5, @"Japanese first: LuaLaTeX (Japanese)");
    check(TSEngineProfileForLanguages(@[@"en-JP", @"ja"]) == 1 && TSEngineProfileForLanguages(@[]) == 1 && TSEngineProfileForLanguages(@[@"jv"]) == 1, @"otherwise pdfLaTeX");
    // 6. The factory engine file became LuaLaTeX in 6.00; an earlier choice of the factory one keeps XeLaTeX.
    check([factory[@"DefaultEngine"] isEqual:@"LuaLaTeX"] && [factory[@"DefaultCommand"] integerValue] == 1, @"the factory engine file is LuaLaTeX and new documents use LaTeX");
    NSArray *cases = @[@[@{@"DefaultCommand": @2}, @"XeLaTeX"], @[@{@"DefaultCommand": @"2"}, @"XeLaTeX"],
                       @[@{@"DefaultCommand": @2, @"DefaultEngine": @"pdflatexmk"}, @"pdflatexmk"],
                       @[@{@"DefaultCommand": @1}, @"LuaLaTeX"], @[@{}, @"LuaLaTeX"], @[@{@"DefaultCommand": @[]}, @"LuaLaTeX"]];
    for (NSArray *c in cases) {
        TSMemoryDefaults *d = [TSMemoryDefaults new]; [d registerDefaults:factory];
        [c[0] enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) { [d setObject:value forKey:key]; }];
        TSKeepEarlierFactoryEngineFile(d, c[0]); TSKeepEarlierFactoryEngineFile(d, c[0]);
        check([[d stringForKey:@"DefaultEngine"] isEqual:c[1]], [NSString stringWithFormat:@"stored %@ typesets with %@", c[0], c[1]]);
    }
    // 7. Save PostScript File and -dALLOWPSTRANSPARENCY move into the Via DVI commands that understand them, once.
    NSString *simp = factory[@"TexGSCommand"], *simpLatex = factory[@"LatexGSCommand"];
    NSString *ps = @" --keep-psfile", *tr = @" --distilleropts \"-dALLOWPSTRANSPARENCY\"";
    NSArray *psCases = @[
        @[@{@"SavePSEnabled": @YES}, [simp stringByAppendingString:ps], [simpLatex stringByAppendingString:ps]],
        @[@{@"SavePSEnabled": @"YES", @"TexGSCommand": @"/usr/local/bin/altpdftex  ", @"LatexGSCommand": @"altpdflatex --keep-psfile"}, @"/usr/local/bin/altpdftex --keep-psfile", @"altpdflatex --keep-psfile"],
        @[@{@"SavePSEnabled": @1, @"UseTransparency": @YES, @"TexGSCommand": @"ptex2pdf -l", @"LatexGSCommand": @"latexmk -pdfdvi"}, @"ptex2pdf -l", @"latexmk -pdfdvi"],
        @[@{@"SavePSEnabled": @NO}, simp, simpLatex],
        @[@{@"SavePSEnabled": @"0", @"LatexGSCommand": @"simpdftex latex"}, simp, @"simpdftex latex"],
        @[@{@"UseTransparency": @YES}, [simp stringByAppendingString:tr], [simpLatex stringByAppendingString:tr]],
        @[@{@"UseTransparency": @"YES", @"SavePSEnabled": @YES, @"LatexGSCommand": @"simpdftex latex --distiller /usr/bin/pstopdf"}, [[simp stringByAppendingString:ps] stringByAppendingString:tr], @"simpdftex latex --distiller /usr/bin/pstopdf --keep-psfile"],
        @[@{@"UseTransparency": @NO, @"SavePSEnabled": @NO}, simp, simpLatex],
        @[@{}, simp, simpLatex]];
    for (NSArray *c in psCases) {
        TSMemoryDefaults *d = [TSMemoryDefaults new]; [d registerDefaults:factory];
        [c[0] enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) { [d setObject:value forKey:key]; }];
        TSMoveViaDVIOptionsIntoCommands(d, c[0]);
        NSMutableDictionary *after = [c[0] mutableCopy]; [after removeObjectsForKeys:@[@"SavePSEnabled", @"UseTransparency"]];
        for (NSString *k in @[@"TexGSCommand", @"LatexGSCommand"]) if ([d objectForKey:k] != nil) after[k] = [d objectForKey:k];
        TSMoveViaDVIOptionsIntoCommands(d, after);
        check([[d stringForKey:@"TexGSCommand"] isEqual:c[1]] && [[d stringForKey:@"LatexGSCommand"] isEqual:c[2]] && [d objectForKey:@"SavePSEnabled"] == nil && [d objectForKey:@"UseTransparency"] == nil,
              [NSString stringWithFormat:@"%@ moves into the commands that understand it, once", c[0]]);
    }
    // 8. The kpsewhich command: the factory one is that of pdfLaTeX, and new users carry the mark of the move below.
    check([factory[@"Kpsetool"] isEqual:@"kpsewhich -progname=latex"], [NSString stringWithFormat:@"the factory kpsewhich command: %@", factory[@"Kpsetool"]]);
    check([factory[@"KpsewhichOfEngineProfileWritten"] boolValue], @"the factory defaults carry the mark of the kpsewhich move");
    // Once, settings that have every value of a profile but the kpsewhich command get the command of that profile, if
    // theirs is not stored or is a factory one; one typed by hand stays. An earlier factory command of settings that
    // match no profile is removed. Each case: the stored values, the profile (number and form) or nil for custom
    // settings, and the command stored afterwards (NSNull: none).
    NSString *const mark = @"KpsewhichOfEngineProfileWritten";
    NSDictionary *(^profileBut)(NSInteger, BOOL, id) = ^NSDictionary *(NSInteger profile, BOOL latexmk, id command) {
        NSMutableDictionary *values = [TSEngineProfileValues(profile, latexmk) mutableCopy];
        [values removeObjectForKey:@"Kpsetool"];
        if (command != nil) values[@"Kpsetool"] = command;
        return values;
    };
    NSDictionary *custom = @{@"LatexCommand": @"pdflatex --shell-escape"};
    NSDictionary *(^with)(NSDictionary *, NSDictionary *) = ^NSDictionary *(NSDictionary *a, NSDictionary *b) {
        NSMutableDictionary *m = [a mutableCopy]; [m addEntriesFromDictionary:b]; return m;
    };
    NSArray *moves = @[
        @[profileBut(7, NO, nil), @"kpsewhich -progname=uplatex"],
        @[profileBut(7, NO, @"kpsewhich -progname=latex -format=tex"), @"kpsewhich -progname=uplatex"],
        @[profileBut(7, YES, @"kpsetool -w -n latex tex"), @"kpsewhich -progname=uplatex"],
        @[profileBut(7, NO, @" kpsewhich -progname=latex\n"), @"kpsewhich -progname=uplatex"],
        @[profileBut(7, NO, @""), @"kpsewhich -progname=uplatex"],
        @[profileBut(6, YES, nil), @"kpsewhich -progname=platex"],
        @[profileBut(5, NO, @"kpsewhich -progname=latex -format=tex"), @"kpsewhich -progname=lualatex"],
        @[profileBut(3, YES, nil), @"kpsewhich -progname=lualatex"],
        @[profileBut(2, NO, @"kpsetool -w -n latex tex"), @"kpsewhich -progname=xelatex"],
        @[profileBut(4, NO, @"kpsewhich -progname=latex -format=tex"), @"kpsewhich -progname=latex"],
        @[profileBut(8, YES, @"kpsewhich -progname=latex -format=tex"), @"kpsewhich -progname=latex"],
        @[@{@"Kpsetool": @"kpsewhich -progname=latex -format=tex"}, @"kpsewhich -progname=latex"],
        @[@{}, NSNull.null],
        // Typed by hand: kept.
        @[profileBut(7, NO, @"kpsewhich -progname=platex -format=tex"), @"kpsewhich -progname=platex -format=tex"],
        @[profileBut(7, NO, @"kpsewhich -progname=latex -format=sty"), @"kpsewhich -progname=latex -format=sty"],
        @[profileBut(7, NO, @"/usr/local/bin/kpsetool -w -n latex tex"), @"/usr/local/bin/kpsetool -w -n latex tex"],
        @[with(profileBut(7, NO, @"kpsewhich -progname=latex"), @{@"MetaPostEngine": @"mpost"}), @"kpsewhich -progname=latex"],
        // No profile: an earlier factory command is removed, the factory command of now and one typed by hand stay.
        @[with(custom, @{@"Kpsetool": @"kpsewhich -progname=latex -format=tex"}), NSNull.null],
        @[with(custom, @{@"Kpsetool": @"kpsetool -w -n latex tex"}), NSNull.null],
        @[with(custom, @{@"Kpsetool": @"kpsewhich -progname=latex"}), @"kpsewhich -progname=latex"],
        @[with(custom, @{@"Kpsetool": @"kpsewhich -progname=uplatex"}), @"kpsewhich -progname=uplatex"],
        @[custom, NSNull.null],
        // Done already: nothing changes.
        @[with(profileBut(7, NO, nil), @{mark: @YES}), NSNull.null],
        @[with(profileBut(7, NO, @"kpsewhich -progname=latex -format=tex"), @{mark: @"YES"}), @"kpsewhich -progname=latex -format=tex"],
        @[with(custom, @{@"Kpsetool": @"kpsetool -w -n latex tex", mark: @"YES"}), @"kpsetool -w -n latex tex"]];
    for (NSArray *c in moves) {
        TSMemoryDefaults *d = [TSMemoryDefaults new]; [d registerDefaults:factory];
        [d.values addEntriesFromDictionary:c[0]];
        TSWriteKpsewhichOfEngineProfile(d, [d.values copy]);
        id want = c[1] == NSNull.null ? nil : c[1];
        id got = d.values[@"Kpsetool"];
        check((want == nil && got == nil) || [got isEqual:want], [NSString stringWithFormat:@"stored %@: the kpsewhich command is %@, expected %@", c[0], got, want]);
        check([d.values[mark] boolValue], [NSString stringWithFormat:@"stored %@: the mark is set", c[0]]);
        // Once: put back what was there, and the move is not made again.
        NSMutableDictionary *again = [c[0] mutableCopy]; again[mark] = @YES;
        d.values = again;
        TSWriteKpsewhichOfEngineProfile(d, [d.values copy]);
        check([d.values isEqual:again], [NSString stringWithFormat:@"stored %@: nothing is moved a second time", c[0]]);
    }
    // The settings of an earlier upLaTeX user match the profile again after the move.
    {
        TSMemoryDefaults *d = [TSMemoryDefaults new]; [d registerDefaults:factory];
        [d.values addEntriesFromDictionary:profileBut(7, YES, @"kpsewhich -progname=latex -format=tex")];
        check(TSEngineProfileMatchingSettings(d, NULL) == 0, @"before the move, the earlier upLaTeX user is Custom");
        TSWriteKpsewhichOfEngineProfile(d, [d.values copy]);
        BOOL mkNow = NO;
        check(TSEngineProfileMatchingSettings(d, &mkNow) == 7 && mkNow, @"after the move, the earlier upLaTeX user is upLaTeX + dvipdfmx with latexmk");
    }
    if (failures) return 1;
    puts("PASS: 8 profiles x 2 forms write exactly their keys; matching, apply, latexmk in use, first-launch language choice, key bindings that do not decide, the earlier factory engine file and the one-time kpsewhich move");
} return 0; }
'''

MUTATIONS = {
    'other place written': ('    values[direct ? TexCommandKey : TexGSCommandKey] = row[2];',
                            '    values[direct ? TexCommandKey : TexGSCommandKey] = row[2]; values[direct ? LatexGSCommandKey : LatexCommandKey] = row[1];'),
    'latexmk ignored': ('latexmk ? row[3] : row[1]', 'row[1]'),
    # The number of hyphens of a TeX option decides again, so the commands of earlier versions are Custom.
    'hyphens decide': ('    return [TSTeXCommandWithOneHyphenOptions([value stringByTrimmingCharactersInSet:blank])\n            isEqualToString:TSTeXCommandWithOneHyphenOptions([expected stringByTrimmingCharactersInSet:blank])];',
                       '    return [[value stringByTrimmingCharactersInSet:blank] isEqualToString:[expected stringByTrimmingCharactersInSet:blank]];'),
    # LuaLaTeX gets the one-hyphen options of the other engines.
    'lua one hyphen': ('    NSString *const luaOptions = @"--file-line-error --synctex=1";', '    NSString *const luaOptions = @"-file-line-error -synctex=1";'),
    'otf for every Japanese engine': ('profile == TSEngineProfilePLaTeXDvipdfmx ? @YES : @NO;', 'TSEngineProfileIsJapanese(profile) ? @YES : @NO;'),
    'no Japanese companions': ('    if (TSEngineProfileIsJapanese(profile)) {\n        // New documents', '    if (NO) {\n        // New documents'),
    'stored NO differs from @NO': ('        return [value respondsToSelector:@selector(boolValue)] && [value boolValue] == [expected boolValue];', '        return [value isEqual:expected];'),
    'no Japanese encoding': ('        values[EncodingKey] = @"UTF-8 Unicode";\n', ''),
    'no index command': ('    values[MakeIndexEngineKey] = row[5];\n', ''),
    'MetaPost command from the index column': ('    values[MetaPostEngineKey] = row[6];', '    values[MetaPostEngineKey] = row[5];'),
    'upLaTeX latexmk with mendex': ('-e \\"$bibtex=q/upbibtex/\\" -e \\"$makeindex=q/upmendex/\\" %@', '-e \\"$bibtex=q/upbibtex/\\" -e \\"$makeindex=q/mendex/\\" %@'),
    'match only the commands': ('                for (NSString *key in values)\n                    if (TSEngineProfileKeyDecidesMatch(key) && ![ignored isEqualToString:key] && !TSEngineProfileSame',
                                '                for (NSString *key in @[DefaultScriptKey, LatexCommandKey, TexCommandKey, LatexGSCommandKey, TexGSCommandKey, BibTeXengineKey])\n                    if (values[key] != nil && !TSEngineProfileSame'),
    'index command not watched': ('if (TSEngineProfileKeyDecidesMatch(key)) [keys addObject:key];', 'if (TSEngineProfileKeyDecidesMatch(key) && ![key isEqualToString:MakeIndexEngineKey]) [keys addObject:key];'),
    'key bindings watched': ('if (TSEngineProfileKeyDecidesMatch(key)) [keys addObject:key];', '[keys addObject:key];'),
    'key bindings decide': ('    return ![key isEqualToString:AutoCompleteEnabledKey];', '    return YES;'),
    'nothing decides but the commands': ('    return ![key isEqualToString:AutoCompleteEnabledKey];', '    return ![key isEqualToString:AutoCompleteEnabledKey] && ![key isEqualToString:EncodingKey];'),
    'no key bindings': ('        values[AutoCompleteEnabledKey] = @YES;\n', ''),
    'key bindings off': ('        values[AutoCompleteEnabledKey] = @YES;', '        values[AutoCompleteEnabledKey] = @NO;'),
    'match checks key bindings': ('if (TSEngineProfileKeyDecidesMatch(key) && ![ignored', 'if (![ignored'),
    'watcher calls for every key': ('        if (_pending) return;\n', ''),
    'watcher off the main queue': ('    dispatch_async(dispatch_get_main_queue(), ^{', '    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{'),
    'match only one form': ("for (NSNumber *form in @[@NO, @YES]) {", "for (NSNumber *form in @[@NO]) {"),
    'no deferral': ('    profileApplicationDepth++;\n', '\n'),
    'every key reported changed': ('if (!TSEngineProfileSame([defaults objectForKey:key], value)) [changed addObject:key];', '[changed addObject:key];'),
    'pLaTeX before upLaTeX': ('@[@(TSEngineProfileLuaLaTeXJapanese), @(TSEngineProfileUpLaTeXDvipdfmx), @(TSEngineProfilePLaTeXDvipdfmx)]',
                              '@[@(TSEngineProfileLuaLaTeXJapanese), @(TSEngineProfilePLaTeXDvipdfmx), @(TSEngineProfileUpLaTeXDvipdfmx)]'),
    'every language Japanese': ('? TSEngineProfileLuaLaTeXJapanese : TSEngineProfilePdfLaTeX', '? TSEngineProfileLuaLaTeXJapanese : TSEngineProfileLuaLaTeXJapanese'),
    'Japanese offered upLaTeX': ('? TSEngineProfileLuaLaTeXJapanese : TSEngineProfilePdfLaTeX', '? TSEngineProfileUpLaTeXDvipdfmx : TSEngineProfilePdfLaTeX'),
    'latexmk by prefix only': ('    return [command isEqualToString:@"latexmk"] || [command hasPrefix:@"latexmk "];', '    return [command hasPrefix:@"latexmk"];'),
    'latexmk of the other method': ('[defaults integerForKey:DefaultScriptKey] == TSEngineProfileViaDVI ? LatexGSCommandKey : LatexCommandKey;', 'LatexGSCommandKey;'),
    'earlier engine file lost': ('    [defaults setObject:@"XeLaTeX" forKey:DefaultEngineKey];', ''),
    'stored engine file replaced': ('    if (stored[DefaultEngineKey] != nil) return;\n', ''),
    'any command keeps XeLaTeX': ('|| [command integerValue] != 2) return;', ') return;'),
    'options for every command': ('if (![@[@"simpdftex", @"altpdftex", @"altpdflatex"] containsObject:program ?: @""]) continue;', 'if (program == nil) continue;'),
    'keep-psfile twice': ('if (on(savePS) && ![moved containsString:@"--keep-psfile"])', 'if (on(savePS))'),
    'transparency over a distiller': ('if (on(transparency) && ![moved containsString:@"--distiller"])', 'if (on(transparency))'),
    'settings kept': ('    [defaults removeObjectForKey:UseTransparencyKey];\n', ''),
    'kpsewhich not written': ('    values[KpsetoolKey] = [@"kpsewhich -progname=" stringByAppendingString:row[7]];\n', ''),
    'kpsewhich with -format=tex': ('[@"kpsewhich -progname=" stringByAppendingString:row[7]]', '[[@"kpsewhich -progname=" stringByAppendingString:row[7]] stringByAppendingString:@" -format=tex"]'),
    'upLaTeX finds files as pLaTeX': ('@"upmpost", @"uplatex"]', '@"upmpost", @"platex"]'),
    'kpsewhich does not decide': ('![ignored isEqualToString:key] && !TSEngineProfileSame', '![KpsetoolKey isEqualToString:key] && !TSEngineProfileSame'),
    'kpsewhich moved at every launch': ('    if ([done respondsToSelector:@selector(boolValue)] && [done boolValue]) return;\n', '    (void)done;\n'),
    'kpsewhich typed by hand moved': ('    if (factory) {\n', '    if (YES || factory) {\n'),
    'earlier factory kpsewhich kept': ('        } else if (earlier)\n            [defaults removeObjectForKey:KpsetoolKey];\n', '        }\n'),
    'kpsewhich of now removed': ('        } else if (earlier)\n', '        } else if (factory)\n'),
    'kpsewhich move not marked': ('    [defaults setBool:YES forKey:KpsewhichOfEngineProfileWrittenKey];\n', ''),
    'kpsetool of 5.58 typed by hand': ('@[@"kpsetool -w -n latex tex", @"kpsewhich -progname=latex -format=tex"]', '@[@"kpsewhich -progname=latex -format=tex"]'),
    'dvips offered first': ('             @[@(TSEngineProfileLaTeXDvipsGhostscript)]];', '             @[@(TSEngineProfileLaTeXDvipsGhostscript), @(TSEngineProfilePdfLaTeX)]];'),
}

# Open Style File falls back on the factory kpsewhich command when the setting is empty, in both places that run it.
for name in ('TSDocument.m', 'HelpDocuments.m'):
    text = source_file(R, name).read_text()
    assert text.count('kpsetool = @"kpsewhich -progname=latex";') == 1 and '-format=tex' not in text, f'{name}: the fallback kpsewhich command'
# The kpsewhich move runs once at launch for whoever has settings, after the Via DVI options moved into the commands,
# on the persistent domain as it is then.
delegate = source_file(R, 'TSAppDelegate.m').read_text()
move = delegate.index('TSWriteKpsewhichOfEngineProfile(SUD, [SUD persistentDomainForName:')
assert delegate.count('TSWriteKpsewhichOfEngineProfile(') == 1 and delegate.index('TSMoveViaDVIOptionsIntoCommands(SUD, storedSettings);') < move \
    and delegate.index('[SUD registerDefaults:factoryDefaults];') < move, 'the kpsewhich move at launch'
print('PASS: Open Style File falls back on kpsewhich -progname=latex; the kpsewhich move runs at launch after the other moves', flush=True)

# Via DVI commands take --keep-psfile themselves; typesetting adds it to none.
jobs = source_file(R, 'TSDocument-Jobs.m').read_text()
assert '--keep-psfile' not in jobs and 'SavePSEnabledKey' not in jobs and 'ALLOWPSTRANSPARENCY\\"' not in jobs and 'UseTransparencyKey' not in jobs, 'Typesetting adds no Via DVI option'
print('PASS: typesetting adds neither --keep-psfile nor --distilleropts', flush=True)

with tempfile.TemporaryDirectory(prefix='texshop-engine-profiles-') as temp:
    t = Path(temp)
    (t / 'probe.m').write_text(PROGRAM)
    (t / 'table.json').write_text(json.dumps(EXPECTED))
    original = source_file(R, 'TSPreferenceProfile.m').read_text()

    def run(source):
        (t / 'TSPreferenceProfile.m').write_text(source)
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter', *include_args(R), '-I', str(R / 'Tests'),
                        '-framework', 'Cocoa', str(t / 'probe.m'), str(t / 'TSPreferenceProfile.m'), str(source_file(R, 'globals.m')),
                        '-o', str(t / 'probe')], check=True)
        return subprocess.run([str(t / 'probe'), str(t / 'table.json'), str(FACTORY)], capture_output=True, text=True)

    result = run(original)
    if result.returncode:
        sys.exit(result.stderr)
    print(result.stdout.strip(), flush=True)
    for name, (old, new) in MUTATIONS.items():
        assert original.count(old) == 1, name
        result = run(original.replace(old, new))
        assert result.returncode and 'FAIL:' in result.stderr, (name, result.stdout, result.stderr)
        print('DETECTED', name, flush=True)
    # A factory default other than LaTeX for new documents is refused.
    factory = plistlib.loads(FACTORY.read_bytes()); factory['DefaultCommand'] = '0'
    (t / 'factory.plist').write_bytes(plistlib.dumps(factory))
    result = subprocess.run([str(t / 'probe'), str(t / 'table.json'), str(t / 'factory.plist')], capture_output=True, text=True)
    assert result.returncode and 'FAIL: the factory engine file is LuaLaTeX and new documents use LaTeX' in result.stderr, (result.stdout, result.stderr)
    print('DETECTED factory plain TeX for new documents', flush=True)
    # The factory kpsewhich command of the betas of 5.60, or factory defaults without the mark of the move, are refused.
    for key, value, message in [('Kpsetool', 'kpsewhich -progname=latex -format=tex', 'the factory kpsewhich command'),
                                ('KpsewhichOfEngineProfileWritten', None, 'the factory defaults carry the mark of the kpsewhich move')]:
        factory = plistlib.loads(FACTORY.read_bytes())
        if value is None: factory.pop(key)
        else: factory[key] = value
        (t / 'factory.plist').write_bytes(plistlib.dumps(factory))
        result = subprocess.run([str(t / 'probe'), str(t / 'table.json'), str(t / 'factory.plist')], capture_output=True, text=True)
        assert result.returncode and 'FAIL: ' + message in result.stderr, (key, result.stdout, result.stderr)
        print('DETECTED factory', key, 'of', value, flush=True)
    assert run(original).returncode == 0
    print('NORMAL CONTROL passes again')
