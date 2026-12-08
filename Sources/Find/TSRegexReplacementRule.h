// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One row of a multiple replacement: what to find, what to put instead, and the two settings a row has of its own.
/// Every other option comes from the set the row belongs to. Immutable.
NS_SWIFT_NAME(RegexReplacementRule)
@interface TSRegexReplacementRule : NSObject <NSCopying>

@property (nonatomic, readonly, copy) NSString *findString;
@property (nonatomic, readonly, copy) NSString *replaceString;
@property (nonatomic, readonly) BOOL usesRegularExpression;
@property (nonatomic, readonly) BOOL ignoresCase;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
/// The row's comment in the list; nil for none.
@property (nonatomic, readonly, copy, nullable) NSString *note;

- (instancetype)initWithFindString:(NSString *)findString
                     replaceString:(NSString *)replaceString
             usesRegularExpression:(BOOL)usesRegularExpression
                       ignoresCase:(BOOL)ignoresCase
                           enabled:(BOOL)enabled
                              note:(nullable NSString *)note NS_DESIGNATED_INITIALIZER;

/// Reads one entry of the `replacements` array of a `.cotrpl` file. The strings `findString` and `replacementString`
/// must be there. The booleans `usesRegularExpression` and `ignoresCase` (NO when absent or null), `isEnabled` (YES
/// when absent or null) and the string `description` (the note) may be. Nil when something required is missing or a
/// value is of another JSON type.
- (nullable instancetype)initWithJSONObject:(NSDictionary<NSString *, id> *)object;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

/// The entry for a `.cotrpl` file: the two strings always, the other keys only when they differ from their defaults.
@property (nonatomic, readonly, copy) NSDictionary<NSString *, id> *JSONObject;

@end

NS_ASSUME_NONNULL_END
