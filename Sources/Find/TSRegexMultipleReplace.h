// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
#import "TSRegexFindOptions.h"
#import "TSRegexReplacementRule.h"
#import "TSRegexReplacementTemplate.h"

NS_ASSUME_NONNULL_BEGIN

/// The outcome of applying a multiple replacement.
NS_SWIFT_NAME(RegexMultipleReplaceResult)
@interface TSRegexMultipleReplaceResult : NSObject
@property (nonatomic, readonly, copy) NSString *string;
/// The scope after all rules, when they were applied to the selection; otherwise nil.
@property (nonatomic, readonly, copy, nullable) NSArray<NSValue *> *selectedRanges;
/// Matches replaced by each rule, in the order of the rules; 0 for a disabled or skipped rule.
@property (nonatomic, readonly, copy) NSArray<NSNumber *> *counts;
/// Why enabled rules were skipped (an empty or invalid find string, or an empty selection), keyed by the rule's index.
@property (nonatomic, readonly, copy) NSDictionary<NSNumber *, NSError *> *errors;
@property (nonatomic, readonly) NSUInteger totalCount;
- (instancetype)initWithString:(NSString *)string selectedRanges:(nullable NSArray<NSValue *> *)selectedRanges
                        counts:(NSArray<NSNumber *> *)counts errors:(NSDictionary<NSNumber *, NSError *> *)errors NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

/// A set of rules applied one after another, each to the result of the previous one, with the options of the whole
/// set. It reads and writes replacement definitions in `.cotrpl` files;
/// TeXShop's own options are kept in keys that CotEditor ignores. Immutable.
NS_SWIFT_NAME(RegexMultipleReplace)
@interface TSRegexMultipleReplace : NSObject <NSCopying>

@property (nonatomic, readonly, copy) NSArray<TSRegexReplacementRule *> *rules;
/// Options of the rules that are not regular expressions: case, literal, diacritics, width, whole word,
/// and TeXShop's words separated by whitespace and yen sign.
@property (nonatomic, readonly) TSRegexFindOptions textualOptions;
/// Options of the regular expression rules: every NSRegularExpression option (case, comments, literal pattern, dot,
/// anchors, Unix line separators, Unicode word boundaries), unescaping the replacement string, and TeXShop's empty
/// matches and yen sign.
@property (nonatomic, readonly) TSRegexFindOptions regularExpressionOptions;
@property (nonatomic, readonly) TSRegexReplacementSyntax replacementSyntax;

/// CotEditor's defaults for a new set: anchors match lines and the replacement string is unescaped. A new set made
/// in TeXShop also reads a yen sign as a backslash, as the panel does.
+ (TSRegexFindOptions)defaultTextualOptions;
+ (TSRegexFindOptions)defaultRegularExpressionOptions;

/// Options outside each kind's list are dropped; a rule's own regular expression and case options always win.
- (instancetype)initWithRules:(NSArray<TSRegexReplacementRule *> *)rules
               textualOptions:(TSRegexFindOptions)textualOptions
     regularExpressionOptions:(TSRegexFindOptions)regularExpressionOptions
            replacementSyntax:(TSRegexReplacementSyntax)replacementSyntax NS_DESIGNATED_INITIALIZER;

/// Reads a replacement definition written by CotEditor or by TeXShop. Fails, as CotEditor does, when the
/// structure or a required value is missing or has the wrong type. Comparison options that the panel does not show
/// are ignored, and are not written again.
- (nullable instancetype)initWithJSONData:(NSData *)data error:(NSError **)error;
/// Reads a table of lines `find<TAB>replacement`: a third column and more are ignored, and a line with no tab or with
/// nothing before its first tab gives no rule. The rules are plain text, case sensitive and on; anchors match lines,
/// the replacement string is unescaped, and the yen sign is a yen sign.
- (instancetype)initWithTabSeparatedText:(NSString *)text;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

/// The definition as CotEditor writes it (pretty printed, sorted keys, slashes not escaped).
@property (nonatomic, readonly, copy) NSData *JSONData;

/// The pattern options of a rule: the set's options of its kind, with the rule's own regular expression and case.
- (TSRegexFindOptions)optionsForRule:(TSRegexReplacementRule *)rule;

/// Runs the rules that are on, from the first to the last, each on the text the one before it left; within the
/// selection, the selection grows and shrinks with each rule. A rule that cannot be used is passed over and its reason
/// kept. With a line ending, the find strings and the inserted text take it. `isCancelled` is asked before each rule
/// and during its search; after a YES the result is nil.
- (nullable TSRegexMultipleReplaceResult *)applyToString:(NSString *)string
                                          selectedRanges:(NSArray<NSValue *> *)selectedRanges
                                             inSelection:(BOOL)inSelection
                                              lineEnding:(nullable NSString *)lineEnding
                                            cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
    NS_SWIFT_NAME(apply(to:selectedRanges:inSelection:lineEnding:isCancelled:));

/// The same, telling `progress`, on the calling thread, the index of the rule at work, the number of rules, and the
/// share of its search done (0 to 1). Each rule, whether it ran or not, ends at 1, and the reports never go back.
/// Nothing is told after a cancellation.
- (nullable TSRegexMultipleReplaceResult *)applyToString:(NSString *)string
                                          selectedRanges:(NSArray<NSValue *> *)selectedRanges
                                             inSelection:(BOOL)inSelection
                                              lineEnding:(nullable NSString *)lineEnding
                                            cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                progress:(nullable void (NS_NOESCAPE ^)(NSUInteger ruleIndex, NSUInteger ruleCount, double fractionCompleted))progress
    NS_SWIFT_NAME(apply(to:selectedRanges:inSelection:lineEnding:isCancelled:progress:));

/// The same, also nil when there was no memory for the text a rule makes; `error` then says so.
- (nullable TSRegexMultipleReplaceResult *)applyToString:(NSString *)string
                                          selectedRanges:(NSArray<NSValue *> *)selectedRanges
                                             inSelection:(BOOL)inSelection
                                              lineEnding:(nullable NSString *)lineEnding
                                            cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                progress:(nullable void (NS_NOESCAPE ^)(NSUInteger ruleIndex, NSUInteger ruleCount, double fractionCompleted))progress
                                                   error:(NSError **)error;

/// For Highlight: what each rule that is on finds in `string` as it is, nothing replaced, the matches of the first rule
/// first. Nil after a cancellation.
- (nullable NSArray<NSValue *> *)matchesOfEveryRuleInString:(NSString *)string
                                             selectedRanges:(NSArray<NSValue *> *)selectedRanges
                                                inSelection:(BOOL)inSelection
                                                 lineEnding:(nullable NSString *)lineEnding
                                               cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
    NS_SWIFT_NAME(matchesOfEveryRule(in:selectedRanges:inSelection:lineEnding:isCancelled:));

@end

NS_ASSUME_NONNULL_END
