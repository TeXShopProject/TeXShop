// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSPreferenceLaunch.h"
#import "TSFindInterface.h"
#import "TSAdvancedFindSettings.h"
#import "globals.h"

BOOL TSPreferencesNeedFactoryReset(NSUserDefaults *defaults)
{
    return [defaults boolForKey:TSHasBeenUsedKey] == NO || [defaults objectForKey:TetexBinPath] == nil;
}

/// A hidden setting of 5.60 beta 1–7 that was removed; see TSPreferencesReplaceRetiredValues.
static NSString *const OldAutoReloadExternalPDFKey = @"AutoReloadExternalPDF";

/// A stored number or string as NSUserDefaults reads it (integerForKey:, boolForKey:); anything else is missing.
static id TSSavedScalar(NSDictionary<NSString *, id> *savedSettings, NSString *key)
{
    id value = savedSettings[key];
    return [value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class] ? value : nil;
}

void TSPreferencesKeepDocumentFont(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings)
{
    id font = savedSettings[DocumentFontKey];
    if (![font isKindOfClass:NSData.class]) return;
    [defaults setObject:font forKey:DocumentFontKey];
    id attributes = savedSettings[DocumentFontAttributesKey];
    if ([attributes isKindOfClass:NSData.class]) [defaults setObject:attributes forKey:DocumentFontAttributesKey];
    id save = TSSavedScalar(savedSettings, SaveDocumentFontKey);
    if (save != nil) [defaults setObject:save forKey:SaveDocumentFontKey];
}

/// Values an earlier version could save that no longer apply, replaced at every launch. /usr/texbin cannot exist on the
/// macOS versions TeXShop runs on; MacTeX's link is /Library/TeX/texbin. The TeX path is set, not removed: a missing
/// TetexBinPath makes the next launch reset every setting. An empty kpsewhich command or HTML home page is removed, so
/// that the default applies, as when the field is emptied in Settings. The hidden setting AutoReloadExternalPDF of
/// 5.60 beta 1–7, gone since, is removed. Set to NO, it had kept the preview from watching for PDFs changed by other
/// apps, so PdfRefresh is turned off in its place, unless a later version, which paid no heed to the hidden setting,
/// has been used, so that PdfRefresh is as chosen there. A later version shows in the mark of the move to the Advanced
/// Find panel (6.00) or in the saved divider of the single window (5.60 beta 8 on).
static void TSPreferencesReplaceRetiredValues(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings)
{
    id autoReload = TSSavedScalar(savedSettings, OldAutoReloadExternalPDFKey);
    BOOL usedLater = savedSettings[FindMethodSwitchedToAdvancedFindKey] != nil || savedSettings[FullSplitSourceFractionKey] != nil;
    if (autoReload != nil && ![autoReload boolValue] && !usedLater)
        [defaults setBool:NO forKey:PdfRefreshKey];
    if (savedSettings[OldAutoReloadExternalPDFKey] != nil)
        [defaults removeObjectForKey:OldAutoReloadExternalPDFKey];
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    id binPath = savedSettings[TetexBinPath];
    // A value that lists several folders (#119) is left as it is.
    if ([binPath isKindOfClass:NSString.class] && ![binPath containsString:@":"] &&
        [[binPath stringByTrimmingCharactersInSet:spaces].stringByStandardizingPath isEqualToString:@"/usr/texbin"])
        [defaults setObject:@"/Library/TeX/texbin" forKey:TetexBinPath];
    for (NSString *key in @[KpsetoolKey, HtmlHomeKey]) {
        id value = savedSettings[key];
        if ([value isKindOfClass:NSString.class] && [value stringByTrimmingCharactersInSet:spaces].length == 0)
            [defaults removeObjectForKey:key];
    }
}

/// What matched braces enclose is highlighted for new users since 6.00 (FactoryDefaults.plist); before, it was off. An
/// earlier user's settings hold the value, written with the factory defaults at the first launch, unless they were
/// first written before the setting existed: then it is written off, as such a user has always had it, unless the
/// settings of every application have a value for it, which keeps counting.
static void TSPreferencesKeepEnclosedContentAsBefore(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings)
{
    if (savedSettings[HighlightContentEnabledKey] == nil && ([defaults persistentDomainForName:NSGlobalDomain] ?: @{})[HighlightContentEnabledKey] == nil)
        [defaults setBool:NO forKey:HighlightContentEnabledKey];
}

/// Once, at the first launch of 6.00, the Advanced Find panel; see TSPreferencesMigrateEarlierUser.
static void TSPreferencesSwitchToAdvancedFind(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings)
{
    if ([TSSavedScalar(savedSettings, FindMethodSwitchedToAdvancedFindKey) boolValue])
        return;
    BOOL fromOgreKit = [TSSavedScalar(savedSettings, FindMethodKey) integerValue] == TSFindMethodOgreKit;
    if (fromOgreKit && savedSettings[TSAdvancedFindReplacementSyntaxKey] == nil)
        [defaults setInteger:TSRegexReplacementSyntaxOgreKit forKey:TSAdvancedFindReplacementSyntaxKey];
    [defaults setInteger:TSFindMethodAdvancedPanel forKey:FindMethodKey];
    [defaults setBool:YES forKey:FindMethodSwitchedToAdvancedFindKey];
}

void TSPreferencesMoveApplePersistence(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings)
{
    if ([TSSavedScalar(savedSettings, ApplePersistenceMovedToRestoreWindowsKey) boolValue])
        return;
    id old = TSSavedScalar(savedSettings, OldApplePersistenceKey);
    if (old == nil)
        old = TSSavedScalar([defaults persistentDomainForName:NSGlobalDomain] ?: @{}, OldApplePersistenceKey);
    if (old != nil && savedSettings[RestoreWindowsKey] == nil)
        [defaults setBool:[old boolValue] forKey:RestoreWindowsKey];
    // AppKit itself reads ApplePersistence NO in TeXShop's settings and keeps no window, whatever RestoreWindows says.
    // YES stays: it hides a NO written for every application, as it did before.
    id own = TSSavedScalar(savedSettings, OldApplePersistenceKey);
    if (own != nil && ![own boolValue])
        [defaults removeObjectForKey:OldApplePersistenceKey];
    [defaults setBool:YES forKey:ApplePersistenceMovedToRestoreWindowsKey];
}

void TSPreferencesMigrateEarlierUser(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings)
{
    TSPreferencesReplaceRetiredValues(defaults, savedSettings);
    TSPreferencesKeepEnclosedContentAsBefore(defaults, savedSettings);
    TSPreferencesSwitchToAdvancedFind(defaults, savedSettings);
    TSPreferencesMoveApplePersistence(defaults, savedSettings);
}
