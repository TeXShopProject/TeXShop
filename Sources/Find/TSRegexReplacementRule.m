// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSRegexReplacementRule.h"

// The keys of an entry, and the defaults of the optional ones, are those of the `.cotrpl` file format.
static NSString *const TSEntryFindKey = @"findString";
static NSString *const TSEntryReplaceKey = @"replacementString";
static NSString *const TSEntryRegexKey = @"usesRegularExpression";
static NSString *const TSEntryIgnoreCaseKey = @"ignoresCase";
static NSString *const TSEntryEnabledKey = @"isEnabled";
static NSString *const TSEntryNoteKey = @"description";

/// Reads an optional JSON boolean into `value`: an absent key or a null keeps `value` as it is. NO for a number, a
/// string or anything else; only true and false are booleans.
static BOOL TSReadOptionalBoolean(id _Nullable entryValue, BOOL *value)
{
    if (entryValue == nil || [entryValue isKindOfClass:[NSNull class]])
        return YES;
    if (CFGetTypeID((__bridge CFTypeRef)entryValue) != CFBooleanGetTypeID())
        return NO;
    *value = CFBooleanGetValue((__bridge CFBooleanRef)entryValue);
    return YES;
}

/// Two optional strings with the same UTF-16 units: canonically equivalent strings can find different things.
static BOOL TSSameUnits(NSString *_Nullable first, NSString *_Nullable second)
{
    if (first == nil || second == nil)
        return first == second;
    return [first compare:(NSString *)second options:NSLiteralSearch] == NSOrderedSame;
}

@implementation TSRegexReplacementRule

- (instancetype)initWithFindString:(NSString *)findString
                     replaceString:(NSString *)replaceString
             usesRegularExpression:(BOOL)usesRegularExpression
                       ignoresCase:(BOOL)ignoresCase
                           enabled:(BOOL)enabled
                              note:(nullable NSString *)note
{
    if ((self = [super init])) {
        _findString = [findString copy];
        _replaceString = [replaceString copy];
        _usesRegularExpression = usesRegularExpression;
        _ignoresCase = ignoresCase;
        _enabled = enabled;
        _note = [note copy];
    }
    return self;
}

- (nullable instancetype)initWithJSONObject:(NSDictionary<NSString *, id> *)object
{
    if (![object isKindOfClass:[NSDictionary class]])
        return nil;
    id findString = object[TSEntryFindKey], replaceString = object[TSEntryReplaceKey], note = object[TSEntryNoteKey];
    if (![findString isKindOfClass:[NSString class]] || ![replaceString isKindOfClass:[NSString class]])
        return nil;
    if ([note isKindOfClass:[NSNull class]])
        note = nil;
    if (note != nil && ![note isKindOfClass:[NSString class]])
        return nil;
    BOOL regex = NO, ignoreCase = NO, enabled = YES;
    if (!TSReadOptionalBoolean(object[TSEntryRegexKey], &regex) || !TSReadOptionalBoolean(object[TSEntryIgnoreCaseKey], &ignoreCase)
        || !TSReadOptionalBoolean(object[TSEntryEnabledKey], &enabled))
        return nil;
    return [self initWithFindString:findString replaceString:replaceString usesRegularExpression:regex ignoresCase:ignoreCase enabled:enabled note:note];
}

- (NSDictionary<NSString *, id> *)JSONObject
{
    NSMutableDictionary<NSString *, id> *entry = [NSMutableDictionary dictionaryWithCapacity:6];
    entry[TSEntryFindKey] = self.findString;
    entry[TSEntryReplaceKey] = self.replaceString;
    if (self.usesRegularExpression)
        entry[TSEntryRegexKey] = @YES;
    if (self.ignoresCase)
        entry[TSEntryIgnoreCaseKey] = @YES;
    if (!self.enabled)
        entry[TSEntryEnabledKey] = @NO;
    if (self.note)
        entry[TSEntryNoteKey] = self.note;
    return entry;
}

- (id)copyWithZone:(nullable NSZone *)zone
{
    return self; // immutable
}

- (BOOL)isEqual:(id)object
{
    if (object == self)
        return YES;
    if (![object isKindOfClass:[TSRegexReplacementRule class]])
        return NO;
    TSRegexReplacementRule *rule = object;
    return rule.usesRegularExpression == self.usesRegularExpression && rule.ignoresCase == self.ignoresCase && rule.enabled == self.enabled
        && TSSameUnits(rule.findString, self.findString) && TSSameUnits(rule.replaceString, self.replaceString) && TSSameUnits(rule.note, self.note);
}

- (NSUInteger)hash
{
    return self.findString.hash * 31 + self.replaceString.hash;
}

@end
