// SPDX-License-Identifier: GPL-2.0-or-later
// The production memory of the looks of the annotation tools, over settings that are kept nowhere.
#import "../Sources/Preview/TSAnnotationToolMemory.m"
@interface TSVolatileDefaults : NSUserDefaults
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *values;
@end
@implementation TSVolatileDefaults
- (id)objectForKey:(NSString *)key { return self.values[key]; }
- (NSDictionary *)dictionaryForKey:(NSString *)key { id value = self.values[key]; return [value isKindOfClass:NSDictionary.class] ? value : nil; }
- (void)setObject:(id)value forKey:(NSString *)key { if (self.values == nil) self.values = [NSMutableDictionary dictionary]; self.values[key] = value; }
@end
static NSUserDefaults *TSVolatileSettings(void) {
    static TSVolatileDefaults *settings;
    if (settings == nil) settings = [[TSVolatileDefaults alloc] initWithSuiteName:nil];
    return settings;
}
#define SUD TSVolatileSettings()
