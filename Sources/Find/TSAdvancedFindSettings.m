// SPDX-License-Identifier: GPL-2.0-or-later
#import <AppKit/AppKit.h>
#import "TSAdvancedFindSettings.h"

static NSString *const TSAdvancedFindOptionsKey = @"AdvancedFindOptions";
static NSString *const TSAdvancedFindInSelectionKey = @"AdvancedFindInSelection";
static NSString *const TSAdvancedFindWrapsKey = @"AdvancedFindWraps";
static NSString *const TSAdvancedFindClosesWhenDoneKey = @"AdvancedFindClosesWhenDone";
static NSString *const TSAdvancedFindLiveUpdateKey = @"AdvancedFindLiveUpdate";
static NSString *const TSAdvancedFindRecentSearchesKey = @"AdvancedFindRecentSearches";
static NSString *const TSAdvancedFindReplaceHistoryKey = @"AdvancedFindReplaceHistory";

const NSUInteger TSAdvancedFindDefaultHistoryLimit = 20;
const NSUInteger TSAdvancedFindMaximumHistoryLimit = 200;
const TSRegexFindOptions TSAdvancedFindRecordedOptions = TSRegexFindRegularExpression | TSRegexFindIgnoreCase
    | TSRegexFindDotMatchesLineSeparators | TSRegexFindAnchorsMatchLines | TSRegexFindAllowCommentsAndWhitespace
    | TSRegexFindUnicodeWordBoundaries | TSRegexFindIgnoreEmptyMatches | TSRegexFindWholeWord | TSRegexFindDelimitByWhitespace
    | TSRegexFindIgnoreDiacritics | TSRegexFindIgnoreWidth | TSRegexFindLiteral | TSRegexFindYenIsBackslash
    | TSRegexFindUnescapesReplacement | TSRegexFindIgnoreMetacharacters | TSRegexFindUseUnixLineSeparators;

NSUInteger TSAdvancedFindNormalizedHistoryLimit(id _Nullable value)
{
    if (![value isKindOfClass:[NSNumber class]] && ![value isKindOfClass:[NSString class]])
        return TSAdvancedFindDefaultHistoryLimit;
    NSInteger limit = [value integerValue];
    return (NSUInteger)MAX(0, MIN(limit, (NSInteger)TSAdvancedFindMaximumHistoryLimit));
}

static NSString *const TSRecentSearchVersionKey = @"version";
static NSString *const TSRecentSearchFindKey = @"find";
static NSString *const TSRecentSearchReplaceKey = @"replace";
static NSString *const TSRecentSearchOptionsKey = @"options";
static NSString *const TSRecentSearchSyntaxKey = @"replacementSyntax";

/// A number of an integer type, as this version stores it: not a Boolean, not a floating-point number.
static BOOL TSIsInteger(id value)
{
    return [value isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        && !CFNumberIsFloatType((__bridge CFNumberRef)value);
}

/// A dictionary that a later version may have stored (a version above 1): kept as it is, not read.
static BOOL TSIsLaterRecord(id item)
{
    return [item isKindOfClass:[NSDictionary class]] && TSIsInteger(item[TSRecentSearchVersionKey]) && [item[TSRecentSearchVersionKey] integerValue] > 1;
}

@implementation TSAdvancedFindRecentSearch

- (instancetype)initWithFindString:(NSString *)findString replaceString:(nullable NSString *)replaceString
                           options:(TSRegexFindOptions)options replacementSyntax:(TSRegexReplacementSyntax)syntax
{
    if ((self = [super init])) {
        _findString = [findString copy];
        _replaceString = [replaceString copy];
        _options = options & TSAdvancedFindRecordedOptions;
        _replacementSyntax = replaceString && syntax == TSRegexReplacementSyntaxOgreKit ? TSRegexReplacementSyntaxOgreKit : TSRegexReplacementSyntaxICU;
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone { return self; }

- (BOOL)isReplacement { return self.replaceString != nil; }

+ (nullable instancetype)recentSearchWithPropertyList:(id)propertyList
{
    if (![propertyList isKindOfClass:[NSDictionary class]])
        return nil;
    NSDictionary *record = propertyList;
    id version = record[TSRecentSearchVersionKey], find = record[TSRecentSearchFindKey], options = record[TSRecentSearchOptionsKey];
    id replace = record[TSRecentSearchReplaceKey], syntax = record[TSRecentSearchSyntaxKey];
    if (!TSIsInteger(version) || [version integerValue] != 1)
        return nil;
    if (![find isKindOfClass:[NSString class]] || [find length] == 0 || !TSIsInteger(options) || [options longLongValue] < 0)
        return nil;
    // A replacement has both its string and its syntax, a search neither.
    if ((replace == nil) != (syntax == nil) || (replace && ![replace isKindOfClass:[NSString class]]))
        return nil;
    TSRegexReplacementSyntax replacementSyntax = TSRegexReplacementSyntaxICU;
    if (replace) {
        NSInteger value = TSIsInteger(syntax) ? [syntax integerValue] : -1;
        if (value != TSRegexReplacementSyntaxICU && value != TSRegexReplacementSyntaxOgreKit)
            return nil;
        replacementSyntax = (TSRegexReplacementSyntax)value;
    }
    return [[self alloc] initWithFindString:find replaceString:replace options:(TSRegexFindOptions)[options unsignedIntegerValue]
                          replacementSyntax:replacementSyntax];
}

- (NSDictionary<NSString *, id> *)propertyList
{
    NSMutableDictionary<NSString *, id> *record = [@{TSRecentSearchVersionKey: @1, TSRecentSearchFindKey: self.findString,
                                                     TSRecentSearchOptionsKey: @(self.options)} mutableCopy];
    if (self.replaceString) {
        record[TSRecentSearchReplaceKey] = self.replaceString;
        record[TSRecentSearchSyntaxKey] = @(self.replacementSyntax);
    }
    return record;
}

- (BOOL)isEqual:(id)object
{
    if (object == self)
        return YES;
    if (![object isKindOfClass:[TSAdvancedFindRecentSearch class]])
        return NO;
    TSAdvancedFindRecentSearch *other = object;
    // Optional strings compare as in Swift: equal when both are absent, or both present and equal.
    NSString *_Nullable replace = self.replaceString, *_Nullable otherReplace = other.replaceString;
    BOOL sameReplacement = replace == nil && otherReplace == nil;
    if (replace != nil && otherReplace != nil) {
        NSString *mine = replace, *theirs = otherReplace;
        sameReplacement = [mine isEqualToString:theirs];
    }
    return [self.findString isEqualToString:other.findString] && self.options == other.options
        && self.replacementSyntax == other.replacementSyntax && sameReplacement;
}

- (NSUInteger)hash { return self.findString.hash ^ self.replaceString.hash ^ self.options; }

- (NSString *)description
{
    return [NSString stringWithFormat:@"<%@ %@>", self.class, self.propertyList];
}

@end

/// A search made by currentSearchReplacing: remembers the histories it belongs to (see noteSearch:).
@interface TSAdvancedFindNotedSearch : TSAdvancedFindRecentSearch
@property (nonatomic) NSUInteger searchGeneration;
@property (nonatomic) NSUInteger replaceGeneration;
@end

@implementation TSAdvancedFindNotedSearch
@end

@interface TSAdvancedFindSettings ()
@property (nonatomic, readwrite) NSUInteger conditionVersion;
@property (nonatomic, readonly) NSUserDefaults *defaults;
@property (nonatomic, readonly, nullable) NSPasteboard *pasteboard;
/// Advanced each time a history is cleared, so that what was started before is not noted after.
@property (nonatomic) NSUInteger searchGeneration;
@property (nonatomic) NSUInteger replaceGeneration;
@end

NSNotificationName const TSAdvancedFindSettingsDidChangeNotification = @"TSAdvancedFindSettingsDidChangeNotification";

@implementation TSAdvancedFindSettings

- (void)settingsDidChange
{
    [NSNotificationCenter.defaultCenter postNotificationName:TSAdvancedFindSettingsDidChangeNotification object:self];
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults findPasteboard:(nullable NSPasteboard *)pasteboard
{
    if ((self = [super init])) {
        _defaults = defaults;
        _pasteboard = pasteboard;
        _findString = @"";
        _replaceString = @"";
        [self reloadFindStringFromPasteboard];
        [self trimHistories]; // a limit lowered with defaults write takes effect on the stored lists too
    }
    return self;
}

- (BOOL)boolForKey:(NSString *)key fallback:(BOOL)fallback
{
    id value = [self.defaults objectForKey:key];
    return value ? [self.defaults boolForKey:key] : fallback;
}

- (TSRegexFindOptions)options
{
    id value = [self.defaults objectForKey:TSAdvancedFindOptionsKey];
    return value ? (TSRegexFindOptions)[self.defaults integerForKey:TSAdvancedFindOptionsKey] : TSRegexFindDefaultOptions;
}

- (void)setOptions:(TSRegexFindOptions)options
{
    BOOL changes = options != self.options;
    if (TSRegexFindMatchingOptions(options) != TSRegexFindMatchingOptions(self.options))
        self.conditionVersion++;
    [self.defaults setInteger:(NSInteger)options forKey:TSAdvancedFindOptionsKey];
    if (changes)
        [self settingsDidChange];
}

- (TSRegexReplacementSyntax)replacementSyntax
{
    return [self.defaults integerForKey:TSAdvancedFindReplacementSyntaxKey] == TSRegexReplacementSyntaxOgreKit ? TSRegexReplacementSyntaxOgreKit : TSRegexReplacementSyntaxICU;
}

- (void)setReplacementSyntax:(TSRegexReplacementSyntax)syntax
{
    BOOL changes = syntax != self.replacementSyntax;
    [self.defaults setInteger:syntax forKey:TSAdvancedFindReplacementSyntaxKey];
    if (changes)
        [self settingsDidChange];
}
- (BOOL)inSelection { return [self boolForKey:TSAdvancedFindInSelectionKey fallback:NO]; }
- (void)setInSelection:(BOOL)inSelection { [self.defaults setBool:inSelection forKey:TSAdvancedFindInSelectionKey]; }
- (BOOL)wraps { return [self boolForKey:TSAdvancedFindWrapsKey fallback:YES]; }
- (void)setWraps:(BOOL)wraps { [self.defaults setBool:wraps forKey:TSAdvancedFindWrapsKey]; }
- (BOOL)closesWhenDone { return [self boolForKey:TSAdvancedFindClosesWhenDoneKey fallback:NO]; }
- (void)setClosesWhenDone:(BOOL)closesWhenDone { [self.defaults setBool:closesWhenDone forKey:TSAdvancedFindClosesWhenDoneKey]; }
- (BOOL)panelFloats { return [self.defaults boolForKey:TSAdvancedFindPanelFloatsKey]; }
- (BOOL)updatesResultsLive { return [self boolForKey:TSAdvancedFindLiveUpdateKey fallback:NO]; }
- (void)setUpdatesResultsLive:(BOOL)live { [self.defaults setBool:live forKey:TSAdvancedFindLiveUpdateKey]; }

- (NSUInteger)historyLimit
{
    return TSAdvancedFindNormalizedHistoryLimit([self.defaults objectForKey:TSAdvancedFindHistoryLimitKey]);
}

- (void)setHistoryLimit:(NSUInteger)limit
{
    [self.defaults setInteger:(NSInteger)MIN(limit, TSAdvancedFindMaximumHistoryLimit) forKey:TSAdvancedFindHistoryLimitKey];
    [self trimHistories];
}

- (NSArray<TSAdvancedFindRecentSearch *> *)storedRecentSearches
{
    NSMutableArray<TSAdvancedFindRecentSearch *> *searches = [NSMutableArray array];
    for (id item in [self.defaults arrayForKey:TSAdvancedFindRecentSearchesKey]) {
        TSAdvancedFindRecentSearch *search = [TSAdvancedFindRecentSearch recentSearchWithPropertyList:item];
        if (search && ![searches containsObject:search])
            [searches addObject:search];
    }
    return searches;
}

- (NSArray<NSString *> *)storedReplaceHistory
{
    NSMutableArray<NSString *> *history = [NSMutableArray array];
    for (id item in [self.defaults arrayForKey:TSAdvancedFindReplaceHistoryKey])
        if ([item isKindOfClass:[NSString class]] && [item length] > 0 && ![history containsObject:item])
            [history addObject:item];
    return history;
}

static NSArray *TSFirstItems(NSArray *items, NSUInteger count)
{
    return items.count > count ? [items subarrayWithRange:NSMakeRange(0, count)] : items;
}

- (NSArray<TSAdvancedFindRecentSearch *> *)recentSearches { return TSFirstItems(self.storedRecentSearches, self.historyLimit); }
- (NSArray<NSString *> *)replaceHistory { return TSFirstItems(self.storedReplaceHistory, self.historyLimit); }

- (void)storeRecentSearches:(NSArray<TSAdvancedFindRecentSearch *> *)searches
{
    NSMutableArray *list = [NSMutableArray array];
    for (TSAdvancedFindRecentSearch *search in TSFirstItems(searches, self.historyLimit))
        [list addObject:search.propertyList];
    // What a later version stored stays, after this version's records (Clear Recent Searches removes it too).
    for (id item in [self.defaults arrayForKey:TSAdvancedFindRecentSearchesKey])
        if (TSIsLaterRecord(item))
            [list addObject:item];
    [self.defaults setObject:list forKey:TSAdvancedFindRecentSearchesKey];
}

- (void)storeReplaceHistory:(NSArray<NSString *> *)history
{
    [self.defaults setObject:TSFirstItems(history, self.historyLimit) forKey:TSAdvancedFindReplaceHistoryKey];
}

- (void)trimHistories
{
    NSUInteger limit = self.historyLimit;
    if (limit == 0) {
        // Nothing is kept: what is running now is not noted either, even when the limit goes up before it ends.
        self.searchGeneration++;
        self.replaceGeneration++;
    }
    if (self.storedRecentSearches.count > limit)
        [self storeRecentSearches:self.storedRecentSearches];
    if ([self.defaults arrayForKey:TSAdvancedFindReplaceHistoryKey].count > limit)
        [self storeReplaceHistory:self.storedReplaceHistory];
}

- (nullable TSAdvancedFindRecentSearch *)currentSearchReplacing:(BOOL)replacing
{
    if (self.findString.length == 0)
        return nil;
    TSAdvancedFindNotedSearch *search = [[TSAdvancedFindNotedSearch alloc] initWithFindString:self.findString
                                                                               replaceString:replacing ? self.replaceString : nil
                                                                                     options:self.options
                                                                           replacementSyntax:self.replacementSyntax];
    // With nothing to keep, it never belongs to the histories.
    search.searchGeneration = self.historyLimit > 0 ? self.searchGeneration : NSUIntegerMax;
    search.replaceGeneration = self.historyLimit > 0 ? self.replaceGeneration : NSUIntegerMax;
    return search;
}

- (void)noteSearch:(nullable TSAdvancedFindRecentSearch *)search
{
    if (![search isKindOfClass:[TSAdvancedFindNotedSearch class]])
        return;
    TSAdvancedFindNotedSearch *noted = (TSAdvancedFindNotedSearch *)search;
    if (noted.searchGeneration == self.searchGeneration) {
        // Stored as a plain record, without the generations.
        TSAdvancedFindRecentSearch *record = [[TSAdvancedFindRecentSearch alloc] initWithFindString:noted.findString replaceString:noted.replaceString
                                                                                            options:noted.options replacementSyntax:noted.replacementSyntax];
        NSMutableArray<TSAdvancedFindRecentSearch *> *searches = [self.storedRecentSearches mutableCopy];
        [searches removeObject:record];
        [searches insertObject:record atIndex:0];
        [self storeRecentSearches:searches];
    }
    NSString *replaceString = noted.replaceString;
    if (replaceString.length > 0 && noted.replaceGeneration == self.replaceGeneration) {
        NSMutableArray<NSString *> *history = [self.storedReplaceHistory mutableCopy];
        [history removeObject:replaceString];
        [history insertObject:replaceString atIndex:0];
        [self storeReplaceHistory:history];
    }
}

- (void)noteFindString { [self noteSearch:[self currentSearchReplacing:NO]]; }

- (void)restoreRecentSearch:(TSAdvancedFindRecentSearch *)search
{
    BOOL changes = NO;
    if (![search.findString isEqualToString:_findString]) {
        [self storeFindString:search.findString];
        changes = YES;
    }
    NSString *replaceString = search.replaceString ?: @"";
    if (![replaceString isEqualToString:_replaceString]) {
        _replaceString = [replaceString copy];
        changes = YES;
    }
    if (search.options != self.options) {
        if (TSRegexFindMatchingOptions(search.options) != TSRegexFindMatchingOptions(self.options))
            self.conditionVersion++;
        [self.defaults setInteger:(NSInteger)search.options forKey:TSAdvancedFindOptionsKey];
        changes = YES;
    }
    if (search.isReplacement && search.replacementSyntax != self.replacementSyntax) {
        [self.defaults setInteger:search.replacementSyntax forKey:TSAdvancedFindReplacementSyntaxKey];
        changes = YES;
    }
    if (changes)
        [self settingsDidChange];
}

- (void)clearHistories
{
    [self clearFindHistory];
    [self clearReplaceHistory];
}

- (void)clearFindHistory
{
    self.searchGeneration++;
    [self.defaults removeObjectForKey:TSAdvancedFindRecentSearchesKey];
}

- (void)clearReplaceHistory
{
    self.replaceGeneration++;
    [self.defaults removeObjectForKey:TSAdvancedFindReplaceHistoryKey];
}

/// Keeps the find string and puts it on the find pasteboard, without a notification.
- (void)storeFindString:(NSString *)findString
{
    if (![findString isEqualToString:_findString])
        self.conditionVersion++;
    _findString = [findString copy];
    if (self.pasteboard && findString.length > 0) {
        [self.pasteboard clearContents];
        [self.pasteboard setString:findString forType:NSPasteboardTypeString];
    }
}

- (void)setFindString:(NSString *)findString
{
    if ([findString isEqualToString:_findString])
        return;
    [self storeFindString:findString];
    [self settingsDidChange];
}

- (void)setReplaceString:(NSString *)replaceString
{
    if ([replaceString isEqualToString:_replaceString])
        return;
    _replaceString = [replaceString copy];
    [self settingsDidChange];
}

- (void)reloadFindStringFromPasteboard
{
    NSString *string = [self.pasteboard stringForType:NSPasteboardTypeString];
    if (string.length > 0 && ![string isEqualToString:_findString]) {
        self.conditionVersion++;
        _findString = [string copy];
        [self settingsDidChange];
    }
}

@end
