// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSettingsStateStore.h"
@interface TSSettingsStateStore ()
@property (strong) NSUserDefaults *defaults;
@end
@implementation TSSettingsStateStore
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults
{
    self = [super init];
    if (self == nil) { return nil; }
    _defaults = defaults;
    return self;
}
- (TSSettingsCategoryID)selectedCategoryInIdentifiers:(NSArray<TSSettingsCategoryID> *)identifiers
{
    NSString *identifier = [self.defaults stringForKey:TSSettingsSelectedCategoryKey];
    if (identifier == nil || ![identifiers containsObject:identifier]) { return identifiers.firstObject ?: TSSettingsCategoryGeneral; }
    return identifier;
}
- (void)saveSelectedCategory:(TSSettingsCategoryID)identifier
{
    [self.defaults setObject:identifier forKey:TSSettingsSelectedCategoryKey];
}
// The states of the panes, by category, under one key.
static NSString *const TSSettingsPaneStatesKey = @"TSSettingsPaneStates";
- (NSDictionary<NSString *, id> *)paneStateOfCategory:(TSSettingsCategoryID)identifier
{
    NSDictionary *states = [self.defaults dictionaryForKey:TSSettingsPaneStatesKey];
    id state = states[identifier];
    return [state isKindOfClass:NSDictionary.class] ? state : @{};
}
- (void)savePaneState:(NSDictionary<NSString *, id> *)state ofCategory:(TSSettingsCategoryID)identifier
{
    NSMutableDictionary *states = [[self.defaults dictionaryForKey:TSSettingsPaneStatesKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    if ([states[identifier] isEqual:state]) return;
    states[identifier] = [state copy];
    [self.defaults setObject:states forKey:TSSettingsPaneStatesKey];
}
@end
