// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSettingsSearch.h"
#import "TSDockIcon.h"
@implementation TSSettingsSearchEntry
@synthesize category = _category, targetIdentifier = _targetIdentifier, text = _text, normalizedText = _normalizedText, weight = _weight, command = _command, context = _context;
- (instancetype)initWithCategory:(TSSettingsCategoryID)category target:(NSString *)target text:(NSString *)text weight:(TSSettingsSearchWeight)weight command:(BOOL)command
{
    return [self initWithCategory:category target:target text:text weight:weight command:command context:nil];
}
- (instancetype)initWithCategory:(TSSettingsCategoryID)category target:(NSString *)target text:(NSString *)text weight:(TSSettingsSearchWeight)weight command:(BOOL)command context:(NSString *)context
{
    self = [super init];
    if (self == nil) return nil;
    _category = [category copy]; _targetIdentifier = [target copy]; _text = [text copy];
    _normalizedText = TSSettingsNormalizedText(text); _weight = weight; _command = command; _context = [context copy];
    return self;
}
@end
@implementation TSSettingsSearchResult
@synthesize category = _category, entries = _entries, score = _score;
- (instancetype)initWithCategory:(TSSettingsCategoryID)category entries:(NSArray<TSSettingsSearchEntry *> *)entries score:(NSInteger)score
{
    self = [super init];
    if (self == nil) return nil;
    _category = [category copy]; _entries = [entries copy]; _score = score;
    return self;
}
- (NSString *)title
{
    for (TSSettingsSearchEntry *entry in self.entries)
        if (entry.command || entry.weight == TSSettingsSearchWeightLabel || entry.weight == TSSettingsSearchWeightCategory) return entry.text;
    // Descriptions and choices qualify a named setting; they are never its title.
    return @"";
}
- (NSString *)targetIdentifier { return self.entries.firstObject.targetIdentifier ?: @""; }
- (NSString *)context
{
    for (TSSettingsSearchEntry *entry in self.entries)
        if (entry.context.length) return entry.context;
    return nil;
}
@end
@implementation TSSettingsSearch
@synthesize entries = _entries, categoryOrder = _categoryOrder;
- (instancetype)initWithBundle:(NSBundle *)bundle categoryOrder:(NSArray<TSSettingsCategoryID> *)order commandNames:(NSArray<NSString *> *)names
{
    return [self initWithBundle:bundle categoryOrder:order commandNames:names entries:@[]];
}
- (instancetype)initWithBundle:(NSBundle *)bundle categoryOrder:(NSArray<TSSettingsCategoryID> *)order commandNames:(NSArray<NSString *> *)names entries:(NSArray<TSSettingsSearchEntry *> *)more
{
    self = [super init];
    if (self == nil) return nil;
    _categoryOrder = [order copy];
    NSMutableArray<TSSettingsSearchEntry *> *entries = [NSMutableArray array];
    void (^add)(TSSettingsCategoryID, NSString *, NSString *, NSString *, TSSettingsSearchWeight) = ^(TSSettingsCategoryID category, NSString *target, NSString *table, NSString *key, TSSettingsSearchWeight weight) {
        NSString *text = [bundle localizedStringForKey:key value:key table:table];
        if (text.length) [entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:category target:target text:text weight:weight command:NO]];
    };
    // A switch whose title another setting's switch shares is found and named as "<setting> — <switch>" (its title
    // alone would name two results alike).
    void (^addSwitch)(TSSettingsCategoryID, NSString *, NSString *, NSString *, NSString *) = ^(TSSettingsCategoryID category, NSString *target, NSString *table, NSString *settingKey, NSString *switchKey) {
        NSString *setting = [bundle localizedStringForKey:settingKey value:settingKey table:table];
        NSString *title = [bundle localizedStringForKey:switchKey value:switchKey table:table];
        if (setting.length && title.length) [entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:category target:target text:[NSString stringWithFormat:@"%@ — %@", setting, title] weight:TSSettingsSearchWeightLabel command:NO]];
    };
    // A choice whose title fills a value into a format, such as Use System Setting (Close), is found by each title.
    void (^addFormat)(TSSettingsCategoryID, NSString *, NSString *, NSString *, NSString *, TSSettingsSearchWeight) = ^(TSSettingsCategoryID category, NSString *target, NSString *table, NSString *formatKey, NSString *valueKey, TSSettingsSearchWeight weight) {
        NSString *format = [bundle localizedStringForKey:formatKey value:formatKey table:table];
        NSString *value = [bundle localizedStringForKey:valueKey value:valueKey table:table];
        if ([format componentsSeparatedByString:@"%@"].count == 2 && value.length)
            [entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:category target:target text:[NSString stringWithFormat:format, value] weight:weight command:NO]];
    };
    // Only resource keys and category/control identifiers live in the map. The
    // localized text is read from the same tables used by the interface.
#include "TSSettingsSearchCatalog.inc"
    // Group headings qualify their own settings, rather than creating a result
    // that has no setting row. The catalog lists each heading before its rows.
    NSMutableDictionary<TSSettingsCategoryID, TSSettingsSearchEntry *> *headingsByCategory = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *seenRows = [NSMutableSet set];
    NSMutableArray<TSSettingsSearchEntry *> *rowEntries = [NSMutableArray array];
    for (TSSettingsSearchEntry *entry in entries) {
        if (entry.weight == TSSettingsSearchWeightHeading) { headingsByCategory[entry.category] = entry; continue; }
        [rowEntries addObject:entry];
        if (![seenRows containsObject:entry.targetIdentifier]) {
            [seenRows addObject:entry.targetIdentifier];
            TSSettingsSearchEntry *heading = headingsByCategory[entry.category];
            if (heading) [rowEntries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:entry.category target:entry.targetIdentifier text:heading.text weight:TSSettingsSearchWeightHeading command:NO]];
        }
    }
    [entries setArray:rowEntries];
    NSArray<NSString *> *dockTitles = TSDockIconTitles();
    NSArray<NSString *> *dockPeriods = TSDockIconVersions();
    NSString *(^dockText)(NSString *) = ^(NSString *key) { return [bundle localizedStringForKey:key value:key table:@"SettingsDock"]; };
    for (NSUInteger i = 0; i < dockTitles.count; i++) {
        NSString *tip = [NSString stringWithFormat:@"%@ — %@", dockText(dockTitles[i]), dockText(dockPeriods[i])];
        [entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryGeneral target:@"DockIconChoices" text:tip weight:TSSettingsSearchWeightDescription command:NO]];
        [entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryGeneral target:@"DockIconChoices" text:TSDockIconYears()[i] weight:TSSettingsSearchWeightChoice command:NO]];
    }
    if (TSDockIconColorPath(bundle, TSDockIconColors().lastObject) != nil)
        for (NSString *color in [@[@"Icon Color"] arrayByAddingObjectsFromArray:TSDockIconColorTitles()])
            [entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryGeneral target:@"DockIconChoices" text:dockText(color) weight:TSSettingsSearchWeightChoice command:NO]];
    for (NSString *category in order) add(category, @"", @"SettingsCategories", category, TSSettingsSearchWeightCategory);
    for (NSString *category in order) {
        add(category, @"category.description", @"SettingsCategories", [category stringByAppendingString:@".summary"], TSSettingsSearchWeightDescription);
    }
    for (NSString *name in names) if (name.length) {
        [entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryKeyboard target:@"shortcut.commands" text:name weight:TSSettingsSearchWeightCommand command:YES]];
    }
    for (TSSettingsSearchEntry *entry in more) if ([order containsObject:entry.category]) [entries addObject:entry];
    _entries = [entries copy];
    return self;
}
- (NSString *)categoryDescription:(TSSettingsCategoryID)category
{
    for (TSSettingsSearchEntry *entry in self.entries) if ([entry.category isEqual:category] && [entry.targetIdentifier isEqual:@"category.description"]) return entry.text;
    return @"";
}
- (NSArray<TSSettingsSearchResult *> *)resultsForQuery:(NSString *)query
{
    NSArray<NSString *> *tokens = TSSettingsQueryTokens(query);
    if (!tokens.count) return @[];
    NSMutableArray<TSSettingsSearchResult *> *results = [NSMutableArray array];
    // Multiple color wells in these rows represent one named visual setting.
    NSDictionary<NSString *, NSString *> *visualRows = @{
        @"settings.0fE-JX-Dl8":@"settings.L8Q-Ov-EVr", @"settings.2U5-cN-QJw":@"settings.L8Q-Ov-EVr",
        @"settings.ooP-O9-ggT":@"settings.Kx3-n3-dsv", @"settings.c9R-58-ggg":@"settings.Kx3-n3-dsv",
        @"settings.GBU-aF-4Dc":@"settings.FoL-zy-obh", @"settings.cnt-Xt-iQF":@"settings.hCM-4U-XkM",
        @"settings.note-background-color":@"settings.note-text-color"
    };
    for (TSSettingsCategoryID category in self.categoryOrder) {
        NSMutableDictionary<NSString *, NSMutableArray<TSSettingsSearchEntry *> *> *items = [NSMutableDictionary dictionary];
        NSMutableOrderedSet<NSString *> *order = [NSMutableOrderedSet orderedSet];
        NSMutableArray<TSSettingsSearchEntry *> *categoryText = [NSMutableArray array];
        for (TSSettingsSearchEntry *entry in self.entries) {
            if (![entry.category isEqualToString:category]) continue;
            if (!entry.targetIdentifier.length || [entry.targetIdentifier isEqualToString:@"category.description"]) { [categoryText addObject:entry]; continue; }
            // Commands share the table target but remain individually named results.
            NSString *key = entry.command ? [@"command:" stringByAppendingString:entry.text] : (visualRows[entry.targetIdentifier] ?: entry.targetIdentifier);
            if (items[key] == nil) { items[key] = [NSMutableArray array]; [order addObject:key]; }
            [items[key] addObject:entry];
        }
        NSInteger categoryScore = 0;
        for (NSString *token in tokens) {
            NSInteger best = 0;
            for (TSSettingsSearchEntry *entry in categoryText) {
                NSRange range = [entry.normalizedText rangeOfString:token options:NSLiteralSearch];
                if (range.location != NSNotFound) best = MAX(best, entry.weight + (entry.normalizedText.length == token.length ? TSSettingsSearchBonusExact : (range.location == 0 ? TSSettingsSearchBonusPrefix : TSSettingsSearchBonusSubstring)));
            }
            if (!best) { categoryScore = 0; break; }
            categoryScore += best;
        }
        if (categoryScore) [results addObject:[[TSSettingsSearchResult alloc] initWithCategory:category entries:categoryText score:categoryScore]];
        for (NSString *key in order) {
            NSArray<TSSettingsSearchEntry *> *entries = items[key];
            NSInteger score = 0; BOOL ownMatch = NO;
            for (NSString *token in tokens) {
                NSInteger best = 0;
                for (TSSettingsSearchEntry *entry in entries) {
                    NSRange range = [entry.normalizedText rangeOfString:token options:NSLiteralSearch];
                    if (range.location == NSNotFound) continue;
                    NSInteger bonus = entry.normalizedText.length == token.length ? TSSettingsSearchBonusExact : (range.location == 0 ? TSSettingsSearchBonusPrefix : TSSettingsSearchBonusSubstring);
                    best = MAX(best, entry.weight + bonus);
                }
                ownMatch |= best > 0;
                // Category words can qualify an item match, but cannot turn
                // every unrelated setting into a result on their own.
                for (TSSettingsSearchEntry *entry in categoryText) {
                    NSRange range = [entry.normalizedText rangeOfString:token options:NSLiteralSearch];
                    if (range.location == NSNotFound) continue;
                    NSInteger bonus = entry.normalizedText.length == token.length ? TSSettingsSearchBonusExact : (range.location == 0 ? TSSettingsSearchBonusPrefix : TSSettingsSearchBonusSubstring);
                    best = MAX(best, entry.weight + bonus);
                }
                if (!best) { score = 0; break; }
                score += best;
            }
            if (score && ownMatch) {
                // A target may represent two labelled controls. Name the one
                // whose label best matches this query, retaining stable ties.
                TSSettingsSearchEntry *preferred = nil; NSInteger labelScore = 0;
                for (TSSettingsSearchEntry *entry in entries) {
                    if (!entry.command && entry.weight != TSSettingsSearchWeightLabel) continue;
                    NSInteger candidate = [entry.normalizedText isEqual:TSSettingsNormalizedText(query)] ? 1000 : 0;
                    for (NSString *token in tokens) {
                        NSRange match = [entry.normalizedText rangeOfString:token options:NSLiteralSearch];
                        if (match.location != NSNotFound) candidate += entry.normalizedText.length == token.length ? 3 : (match.location == 0 ? 2 : 1);
                    }
                    if (candidate > labelScore) { preferred = entry; labelScore = candidate; }
                }
                NSMutableArray *namedEntries = [entries mutableCopy];
                if (preferred != nil) { [namedEntries removeObjectIdenticalTo:preferred]; [namedEntries insertObject:preferred atIndex:0]; }
                [results addObject:[[TSSettingsSearchResult alloc] initWithCategory:category entries:namedEntries score:score]];
            }
        }
    }
    [results sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(TSSettingsSearchResult *a, TSSettingsSearchResult *b) {
        if (a.score == b.score) return NSOrderedSame;
        return a.score > b.score ? NSOrderedAscending : NSOrderedDescending;
    }];
    return [results copy];
}
@end
