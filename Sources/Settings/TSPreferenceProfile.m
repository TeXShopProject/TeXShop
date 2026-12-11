// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSPreferenceProfile.h"
#import "globals.h"
#import "TSTeXOptions.h"

TSPreferenceKey const TSSettingsSelectedCategoryKey = @"TSSettingsSelectedCategory";

static NSUInteger profileApplicationDepth;
BOOL TSPreferenceProfileIsApplying(void) { return profileApplicationDepth != 0; }

// The two places for typesetting commands: DefaultScript 100 runs the commands that make PDF
// directly, 101 the commands that go through DVI.
static NSInteger const TSEngineProfileDirectPDF = 100;
static NSInteger const TSEngineProfileViaDVI = 101;

NSArray<NSArray<NSNumber *> *> *TSEngineProfileMenuSections(void)
{
    return @[@[@(TSEngineProfilePdfLaTeX), @(TSEngineProfileXeLaTeX), @(TSEngineProfileLuaLaTeX), @(TSEngineProfileLaTeXDvipdfmx)],
             @[@(TSEngineProfileLuaLaTeXJapanese), @(TSEngineProfileUpLaTeXDvipdfmx), @(TSEngineProfilePLaTeXDvipdfmx)],
             @[@(TSEngineProfileLaTeXDvipsGhostscript)]];
}

NSString *TSEngineProfileSectionTitle(NSArray<NSNumber *> *section)
{
    if ([section isEqual:TSEngineProfileMenuSections().lastObject])
        return NSLocalizedString(@"Other", @"Engine profile section");
    if (section.count > 0 && TSEngineProfileIsJapanese(section.firstObject.integerValue))
        return NSLocalizedString(@"Japanese", @"Engine profile section: engines for Japanese documents");
    return NSLocalizedString(@"General", @"Engine profile section: engines for documents in any language");
}

NSString *TSEngineProfileTitle(TSEngineProfile profile)
{
    switch (profile) {
        case TSEngineProfilePdfLaTeX: return @"pdfLaTeX";
        case TSEngineProfileXeLaTeX: return @"XeLaTeX";
        case TSEngineProfileLuaLaTeX: return @"LuaLaTeX";
        case TSEngineProfileLaTeXDvipdfmx: return @"LaTeX + dvipdfmx";
        case TSEngineProfileLuaLaTeXJapanese: return NSLocalizedString(@"LuaLaTeX (Japanese)", @"Engine profile");
        case TSEngineProfilePLaTeXDvipdfmx: return @"pLaTeX + dvipdfmx";
        case TSEngineProfileUpLaTeXDvipdfmx: return @"upLaTeX + dvipdfmx";
        case TSEngineProfileLaTeXDvipsGhostscript: return @"LaTeX + dvips + Ghostscript";
        default: return nil;
    }
}

BOOL TSEngineProfileIsJapanese(TSEngineProfile profile)
{
    return profile == TSEngineProfileLuaLaTeXJapanese || profile == TSEngineProfilePLaTeXDvipdfmx || profile == TSEngineProfileUpLaTeXDvipdfmx;
}

// One row of the table: the place, the LaTeX and TeX commands without latexmk, the LaTeX
// command with latexmk, the BibTeX engine, the index command, the MetaPost command and the
// program name with which kpsewhich finds the files of Open Style File.
static NSArray *TSEngineProfileRow(TSEngineProfile profile)
{
    // As each engine's usage writes them: one hyphen for pdfTeX and XeTeX, two for LuaTeX (TSTeXOptions.h).
    NSString *const pdfOptions = @"-file-line-error -synctex=1";
    NSString *const luaOptions = @"--file-line-error --synctex=1";
    NSString *const simpdfOptions = @"--extratexopts \"-file-line-error -synctex=1\"";
    NSString *const ptexOptions = @"-ot \"-synctex=1 -file-line-error\"";
    NSString *const dvipdfmx = @"-e \"$dvipdf=q/dvipdfmx %O -o %D %S/\"";
    switch (profile) {
        case TSEngineProfilePdfLaTeX:
            return @[@(TSEngineProfileDirectPDF), [@"pdflatex " stringByAppendingString:pdfOptions], [@"pdftex " stringByAppendingString:pdfOptions],
                     @"latexmk -pdf -e \"$pdflatex=q/pdflatex -synctex=1 -file-line-error/\" -norc", @"bibtex", @"makeindex", @"mpost", @"latex"];
        case TSEngineProfileXeLaTeX:
            return @[@(TSEngineProfileDirectPDF), [@"xelatex " stringByAppendingString:pdfOptions], [@"xetex " stringByAppendingString:pdfOptions],
                     @"latexmk -xelatex -e \"$xelatex=q/xelatex -synctex=1 -file-line-error/\" -norc", @"bibtex", @"makeindex", @"mpost", @"xelatex"];
        case TSEngineProfileLuaLaTeX:
            return @[@(TSEngineProfileDirectPDF), [@"lualatex " stringByAppendingString:luaOptions], [@"luatex " stringByAppendingString:luaOptions],
                     @"latexmk -lualatex -e \"$lualatex=q/lualatex --synctex=1 --file-line-error/\" -norc", @"bibtex", @"makeindex", @"mpost", @"lualatex"];
        case TSEngineProfileLaTeXDvipdfmx:
            return @[@(TSEngineProfileViaDVI), [@"simpdftex latex --mode dvipdfmx " stringByAppendingString:simpdfOptions],
                     [@"simpdftex etex --mode dvipdfmx " stringByAppendingString:simpdfOptions],
                     [NSString stringWithFormat:@"latexmk -pdfdvi -e \"$latex=q/latex -synctex=1 -file-line-error/\" %@ -norc", dvipdfmx], @"bibtex", @"makeindex", @"mpost", @"latex"];
        case TSEngineProfileLuaLaTeXJapanese:
            return @[@(TSEngineProfileDirectPDF), [@"lualatex " stringByAppendingString:luaOptions], [@"luatex " stringByAppendingString:luaOptions],
                     @"latexmk -lualatex -e \"$lualatex=q/lualatex --synctex=1 --file-line-error/\" -e \"$bibtex=q/upbibtex/\" -e \"$makeindex=q/upmendex/\" -norc", @"upbibtex", @"upmendex", @"mpost", @"lualatex"];
        case TSEngineProfilePLaTeXDvipdfmx:
            return @[@(TSEngineProfileViaDVI), [@"ptex2pdf -l " stringByAppendingString:ptexOptions], [@"ptex2pdf -e " stringByAppendingString:ptexOptions],
                     [NSString stringWithFormat:@"latexmk -pdfdvi -e \"$latex=q/platex -synctex=1 -file-line-error/\" -e \"$bibtex=q/pbibtex/\" -e \"$makeindex=q/mendex/\" %@ -norc", dvipdfmx], @"pbibtex", @"mendex", @"pmpost", @"platex"];
        case TSEngineProfileUpLaTeXDvipdfmx:
            return @[@(TSEngineProfileViaDVI), [@"ptex2pdf -u -l " stringByAppendingString:ptexOptions], [@"ptex2pdf -e -u " stringByAppendingString:ptexOptions],
                     [NSString stringWithFormat:@"latexmk -pdfdvi -e \"$latex=q/uplatex -synctex=1 -file-line-error/\" -e \"$bibtex=q/upbibtex/\" -e \"$makeindex=q/upmendex/\" %@ -norc", dvipdfmx], @"upbibtex", @"upmendex", @"upmpost", @"uplatex"];
        case TSEngineProfileLaTeXDvipsGhostscript:
            return @[@(TSEngineProfileViaDVI), [@"simpdftex latex --maxpfb " stringByAppendingString:simpdfOptions],
                     [@"simpdftex etex --maxpfb " stringByAppendingString:simpdfOptions],
                     @"latexmk -pdfps -e \"$latex=q/latex -synctex=1 -file-line-error/\" -norc", @"bibtex", @"makeindex", @"mpost", @"latex"];
        default: return nil;
    }
}

NSDictionary<TSPreferenceKey, id> *TSEngineProfileValues(TSEngineProfile profile, BOOL latexmk)
{
    NSArray *row = TSEngineProfileRow(profile);
    if (row == nil) return @{};
    BOOL direct = [row[0] integerValue] == TSEngineProfileDirectPDF;
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    // Only the place that becomes the default is written; the other keeps the user's commands.
    values[DefaultScriptKey] = row[0];
    values[direct ? LatexCommandKey : LatexGSCommandKey] = latexmk ? row[3] : row[1];
    values[direct ? TexCommandKey : TexGSCommandKey] = row[2];
    values[BibTeXengineKey] = row[4];
    values[MakeIndexEngineKey] = row[5];
    values[MetaPostEngineKey] = row[6];
    // Without -format, kpsewhich tells the kind of file by its extension, and finds .bst and .ist files as well.
    values[KpsetoolKey] = [@"kpsewhich -progname=" stringByAppendingString:row[7]];
    // Conversion to the \UTF and \CID of the otf package is for pLaTeX: every other engine turns it off.
    values[ptexUtfOutputEnabledKey] = profile == TSEngineProfilePLaTeXDvipdfmx ? @YES : @NO;
    if (TSEngineProfileIsJapanese(profile)) {
        // New documents in UTF-8, which the Japanese engines of today read.
        values[EncodingKey] = @"UTF-8 Unicode";
        values[AutomaticUTF8MACtoUTF8ConversionKey] = @YES;
        // macOS has no Japanese spelling dictionary: the language is identified automatically,
        // stored as the Settings choice of Automatic stores it.
        values[spellingAutomaticDefaultKey] = @YES;
        values[spellingLanguageDefaultKey] = @" ";
        // Key bindings on, so that the ¥ key of a Japanese keyboard types a backslash. Applying the profile turns
        // them on, but they do not decide which profile the settings match (TSEngineProfileKeyDecidesMatch).
        values[AutoCompleteEnabledKey] = @YES;
    }
    return values;
}

BOOL TSEngineProfileKeyDecidesMatch(TSPreferenceKey key)
{
    return ![key isEqualToString:AutoCompleteEnabledKey];
}

// Equal in meaning: a stored "NO" is the same switch as @NO, and blanks around a command and the
// number of hyphens of a TeX option do not count.
BOOL TSEngineProfileSame(id value, id expected)
{
    if ([expected isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)expected) == CFBooleanGetTypeID())
        return [value respondsToSelector:@selector(boolValue)] && [value boolValue] == [expected boolValue];
    if ([value isKindOfClass:NSNumber.class] || [expected isKindOfClass:NSNumber.class])
        return [value respondsToSelector:@selector(integerValue)] && [value integerValue] == [expected integerValue];
    if (![value isKindOfClass:NSString.class]) return NO;
    NSCharacterSet *blank = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    // Commands that differ only in one or two hyphens of a TeX option are the same: the profiles of
    // earlier versions wrote --file-line-error --synctex=1 for every engine.
    return [TSTeXCommandWithOneHyphenOptions([value stringByTrimmingCharactersInSet:blank])
            isEqualToString:TSTeXCommandWithOneHyphenOptions([expected stringByTrimmingCharactersInSet:blank])];
}

// The profile all of whose values but key bindings and the ignored key the settings have, each read with valueOf.
static TSEngineProfile TSEngineProfileMatchingValues(id _Nullable (^valueOf)(TSPreferenceKey key), TSPreferenceKey _Nullable ignored, BOOL *latexmk)
{
    for (NSArray<NSNumber *> *section in TSEngineProfileMenuSections())
        for (NSNumber *number in section)
            for (NSNumber *form in @[@NO, @YES]) {
                NSDictionary *values = TSEngineProfileValues(number.integerValue, form.boolValue);
                BOOL same = YES;
                // Every value the profile writes decides, the settings that go with the commands too,
                // except key bindings: a change to any other of them makes the settings Custom.
                for (NSString *key in values)
                    if (TSEngineProfileKeyDecidesMatch(key) && ![ignored isEqualToString:key] && !TSEngineProfileSame(valueOf(key), values[key])) { same = NO; break; }
                if (!same) continue;
                if (latexmk != NULL) *latexmk = form.boolValue;
                return number.integerValue;
            }
    if (latexmk != NULL) *latexmk = NO;
    return TSEngineProfileNone;
}

// The profile all of whose values but key bindings and the ignored key the settings have now.
static TSEngineProfile TSEngineProfileMatchingSettingsBut(NSUserDefaults *defaults, TSPreferenceKey _Nullable ignored, BOOL *latexmk)
{
    return TSEngineProfileMatchingValues(^id _Nullable (TSPreferenceKey key) { return [defaults objectForKey:key]; }, ignored, latexmk);
}

TSEngineProfile TSEngineProfileMatchingSettings(NSUserDefaults *defaults, BOOL *latexmk)
{
    return TSEngineProfileMatchingSettingsBut(defaults, nil, latexmk);
}

TSEngineProfile TSEngineProfileMatchingSettingsReplacing(NSUserDefaults *defaults, TSPreferenceKey replaced, id _Nullable value, BOOL *latexmk)
{
    return TSEngineProfileMatchingValues(^id _Nullable (TSPreferenceKey key) { return [key isEqualToString:replaced] ? value : [defaults objectForKey:key]; }, nil, latexmk);
}

BOOL TSEngineProfileSettingsUseLatexmk(NSUserDefaults *defaults)
{
    BOOL latexmk = NO;
    if (TSEngineProfileMatchingSettings(defaults, &latexmk) != TSEngineProfileNone) return latexmk;
    NSString *key = [defaults integerForKey:DefaultScriptKey] == TSEngineProfileViaDVI ? LatexGSCommandKey : LatexCommandKey;
    NSString *command = [[defaults stringForKey:key] ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [command isEqualToString:@"latexmk"] || [command hasPrefix:@"latexmk "];
}

NSArray<TSPreferenceKey> *TSEngineProfileKeys(void)
{
    NSMutableOrderedSet *keys = [NSMutableOrderedSet orderedSet];
    for (NSArray<NSNumber *> *section in TSEngineProfileMenuSections())
        for (NSNumber *profile in section)
            for (NSNumber *form in @[@NO, @YES])
                for (TSPreferenceKey key in [TSEngineProfileValues(profile.integerValue, form.boolValue).allKeys sortedArrayUsingSelector:@selector(compare:)])
                    if (TSEngineProfileKeyDecidesMatch(key)) [keys addObject:key];
    return keys.array;
}

static void *TSEngineProfileWatcherContext = &TSEngineProfileWatcherContext;

@implementation TSEngineProfileWatcher {
    NSUserDefaults *_defaults;
    NSArray<TSPreferenceKey> *_keys;
    void (^_handler)(void);
    BOOL _pending;
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults handler:(void (^)(void))handler
{
    if ((self = [super init])) {
        _defaults = defaults;
        _keys = TSEngineProfileKeys();
        _handler = [handler copy];
        for (NSString *key in _keys) [defaults addObserver:self forKeyPath:key options:0 context:TSEngineProfileWatcherContext];
    }
    return self;
}

- (void)dealloc
{
    for (NSString *key in _keys) [_defaults removeObserver:self forKeyPath:key context:TSEngineProfileWatcherContext];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context != TSEngineProfileWatcherContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    // A profile writes several keys, and a change from another process may come on another thread:
    // the handler runs once, on the main queue, after the burst.
    @synchronized (self) {
        if (_pending) return;
        _pending = YES;
    }
    __weak TSEngineProfileWatcher *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        TSEngineProfileWatcher *watcher = weakSelf;
        if (watcher == nil) return;
        @synchronized (watcher) { watcher->_pending = NO; }
        watcher->_handler();
    });
}
@end

TSEngineProfile TSEngineProfileForLanguages(NSArray<NSString *> *languages)
{
    NSString *first = languages.firstObject.lowercaseString ?: @"";
    return [first isEqualToString:@"ja"] || [first hasPrefix:@"ja-"] || [first hasPrefix:@"ja_"] ? TSEngineProfileLuaLaTeXJapanese : TSEngineProfilePdfLaTeX;
}

NSSet<TSPreferenceKey> *TSEngineProfileApply(NSUserDefaults *defaults, NSDictionary<TSPreferenceKey, id> *values)
{
    NSCAssert(NSThread.isMainThread, @"Apply an engine profile on the main thread");
    NSMutableSet *changed = [NSMutableSet set];
    profileApplicationDepth++;
    @try {
        [values enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
            if (!TSEngineProfileSame([defaults objectForKey:key], value)) [changed addObject:key];
            [defaults setObject:value forKey:key];
        }];
    } @finally {
        profileApplicationDepth--;
    }
    // Observers of individual defaults changes were deferred above.
    [NSNotificationCenter.defaultCenter postNotificationName:NSUserDefaultsDidChangeNotification object:defaults];
    return changed;
}

void TSKeepEarlierFactoryEngineFile(NSUserDefaults *defaults, NSDictionary *stored)
{
    id command = stored[DefaultCommandKey];
    if (![command respondsToSelector:@selector(integerValue)] || [command integerValue] != 2) return;
    if (stored[DefaultEngineKey] != nil) return;
    [defaults setObject:@"XeLaTeX" forKey:DefaultEngineKey];
}

void TSMoveViaDVIOptionsIntoCommands(NSUserDefaults *defaults, NSDictionary *stored)
{
    id savePS = stored[SavePSEnabledKey], transparency = stored[UseTransparencyKey];
    if (savePS == nil && transparency == nil) return;
    BOOL (^on)(id) = ^BOOL(id value) { return [value respondsToSelector:@selector(boolValue)] && [value boolValue]; };
    for (TSPreferenceKey key in @[TexGSCommandKey, LatexGSCommandKey]) {
        NSString *command = [[defaults stringForKey:key] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *program = [[command componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet].firstObject lastPathComponent];
        if (![@[@"simpdftex", @"altpdftex", @"altpdflatex"] containsObject:program ?: @""]) continue;
        NSString *moved = command;
        if (on(savePS) && ![moved containsString:@"--keep-psfile"])
            moved = [moved stringByAppendingString:@" --keep-psfile"];
        if (on(transparency) && ![moved containsString:@"--distiller"])
            moved = [moved stringByAppendingString:@" --distilleropts \"-dALLOWPSTRANSPARENCY\""];
        if (![moved isEqualToString:command]) [defaults setObject:moved forKey:key];
    }
    [defaults removeObjectForKey:SavePSEnabledKey];
    [defaults removeObjectForKey:UseTransparencyKey];
}

void TSWriteKpsewhichOfEngineProfile(NSUserDefaults *defaults, NSDictionary *stored)
{
    id done = stored[KpsewhichOfEngineProfileWrittenKey];
    if ([done respondsToSelector:@selector(boolValue)] && [done boolValue]) return;
    id command = stored[KpsetoolKey];
    NSString *trimmed = [command isKindOfClass:NSString.class] ? [command stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
    // The factory commands of TeXShop 5.58 and earlier and of the betas of 5.60.
    BOOL earlier = [@[@"kpsetool -w -n latex tex", @"kpsewhich -progname=latex -format=tex"] containsObject:trimmed ?: @""];
    BOOL factory = command == nil || trimmed.length == 0 || earlier || [trimmed isEqualToString:@"kpsewhich -progname=latex"];
    if (factory) {
        BOOL latexmk = NO;
        TSEngineProfile profile = TSEngineProfileMatchingSettingsBut(defaults, KpsetoolKey, &latexmk);
        NSString *value = TSEngineProfileValues(profile, latexmk)[KpsetoolKey];
        if (value != nil) {
            if (!TSEngineProfileSame([defaults objectForKey:KpsetoolKey], value)) [defaults setObject:value forKey:KpsetoolKey];
        } else if (earlier)
            [defaults removeObjectForKey:KpsetoolKey];
    }
    [defaults setBool:YES forKey:KpsewhichOfEngineProfileWrittenKey];
}
