// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
#import "TSRegexFindPattern.h"
#import "TSRegexReplacementTemplate.h"
#import "TSRegexFindReplacement.h"
#import "TSRegexReplaceAllResult.h"

NS_ASSUME_NONNULL_BEGIN

/// `string` with each line break in it (CR LF, CR, LF, NEL, U+2028 and U+2029) written as `lineEnding`.
/// TeXShop puts the find string and the text it inserts into the line ending of the document this way.
FOUNDATION_EXPORT NSString *TSRegexStringWithLineEnding(NSString *string, NSString *lineEnding)
    NS_SWIFT_NAME(regexString(_:withLineEnding:));

/// One search of a pattern in a fixed copy of a text, for Find Next and Previous, Replace, Replace All and the actions
/// on all matches. It only computes ranges and strings and never touches a view, so any thread may use it.
NS_SWIFT_NAME(RegexSearch)
@interface TSRegexSearch : NSObject

@property (nonatomic, readonly, copy) NSString *string;
@property (nonatomic, readonly) TSRegexFindPattern *pattern;
/// The selection as the text view gave it.
@property (nonatomic, readonly, copy) NSArray<NSValue *> *selectedRanges;
/// Whether the search is limited to the selection ("In selection").
@property (nonatomic, readonly, getter=isInSelection) BOOL inSelection;
/// The parts of the text that are searched, in ascending order: the selected ranges that are not empty when the
/// search is limited to the selection, otherwise the whole text.
@property (nonatomic, readonly, copy) NSArray<NSValue *> *searchRanges;
/// The document's line ending, given to the text that replaces a match; nil leaves that text as it is.
@property (nonatomic, readonly, copy, nullable) NSString *lineEnding;

/// Fails with TSRegexFindErrorEmptySelection when the search is limited to a selection that has no characters.
- (nullable instancetype)initWithString:(NSString *)string
                                pattern:(TSRegexFindPattern *)pattern
                             lineEnding:(nullable NSString *)lineEnding
                         selectedRanges:(NSArray<NSValue *> *)selectedRanges
                            inSelection:(BOOL)inSelection
                                  error:(NSError **)error NS_DESIGNATED_INITIALIZER;
/// Without a line ending: replacements keep the line breaks they have.
- (nullable instancetype)initWithString:(NSString *)string
                                pattern:(TSRegexFindPattern *)pattern
                         selectedRanges:(NSArray<NSValue *> *)selectedRanges
                            inSelection:(BOOL)inSelection
                                  error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

/// Every match in the search ranges, in ascending order. Nil when `isCancelled` has said YES (it is asked from time to
/// time; one YES is enough).
- (nullable NSArray<NSValue *> *)findAllWithCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
    NS_SWIFT_NAME(findAll(isCancelled:));

/// The same, and in `groupRanges` the ranges of the pattern's capture groups 1…n of each match, one NSRange after
/// another ({NSNotFound, 0} for a group that took no part). Nil when cancelled.
- (nullable NSArray<NSValue *> *)findAllWithGroupRanges:(NSData *_Nullable *_Nonnull)groupRanges
                                           cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
    NS_SWIFT_NAME(findAll(groupRanges:isCancelled:));

/// Calls `block` for each match with the match at index 0 and capture group k at index k ({NSNotFound, 0} when the
/// group took no part).
- (void)enumerateMatchesWithCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                              usingBlock:(void (NS_NOESCAPE ^)(NSArray<NSValue *> *ranges, BOOL *stop))block
    NS_SWIFT_NAME(enumerateMatches(isCancelled:using:));

/// Find Next (`forward`) or Find Previous: the match of `matches` (ascending) to select. It is the first match after the
/// first selected range, or the last one before it; the selection itself is passed over unless `acceptsSelection`, for
/// a search that is being typed, lets a match that starts with the selection (ends with it, going backwards) count.
/// Past the last match the search goes round to the other end when `wrapAround` is set, and `didWrap` says so. Limited
/// to the selection, it is simply the first or the last match. {NSNotFound, 0} when no match fits.
- (NSRange)rangeToSelectAmongMatches:(NSArray<NSValue *> *)matches
                             forward:(BOOL)forward
                    acceptsSelection:(BOOL)acceptsSelection
                          wrapAround:(BOOL)wrapAround
                             didWrap:(nullable BOOL *)didWrap
    NS_SWIFT_NAME(rangeToSelect(among:forward:acceptsSelection:wrapAround:didWrap:));

/// Replace: what to put in place of the first selected range when it is a match of a search of the whole text, as
/// `-replacementOfMatchAtIndex:of:withTemplate:` gives it; else as `-replacementInSelectionWithTemplate:` gives it.
/// It searches the whole text: the panel, which knows the match it selected, uses the other two.
- (nullable TSRegexFindReplacement *)replacementOfSelectedMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
    NS_SWIFT_NAME(replacementOfSelectedMatch(template:));

/// Replace of `matches[index]`, one of the matches of a search of the whole text (as Find All gives them, in order),
/// with the groups and the text since the match before (OgreKit's \-) that it has there. Nil when the text does not
/// have that match.
- (nullable TSRegexFindReplacement *)replacementOfMatchAtIndex:(NSUInteger)index of:(NSArray<NSValue *> *)matches
                                                  withTemplate:(TSRegexReplacementTemplate *)replacementTemplate
    NS_SWIFT_NAME(replacementOfMatch(at:of:template:));

/// Replace of a match whose groups are known, as Find All listed them: `ranges[0]` is the match, `ranges[k]` group k
/// ({NSNotFound, 0} when it did not take part). `previousMatchEnd` is where OgreKit's \- starts.
- (TSRegexFindReplacement *)replacementOfMatchWithRanges:(NSArray<NSValue *> *)ranges previousMatchEnd:(NSUInteger)previousMatchEnd
                                            withTemplate:(TSRegexReplacementTemplate *)replacementTemplate
    NS_SWIFT_NAME(replacementOfMatch(ranges:previousMatchEnd:template:));

/// Replace of a selection made by hand: the first match inside the first selected range, as a search of that range
/// finds it (OgreKit's \- is the text since the start of the range). Nil when there is none, and for a caret.
- (nullable TSRegexFindReplacement *)replacementInSelectionWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
    NS_SWIFT_NAME(replacementInSelection(template:));

/// Replace All: every match of the search ranges replaced at once. Nil when `isCancelled` has said YES.
- (nullable TSRegexReplaceAllResult *)replaceEveryMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                                       cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
    NS_SWIFT_NAME(replaceEveryMatch(template:isCancelled:));

/// The same, telling `progress`, on the calling thread, the share of the search ranges already searched (0 to 1) and
/// the number of matches found so far. It is told after each 256th match, when a search range other than the last is
/// done, and at the end with 1. The share only grows, and nothing is told after a cancellation.
- (nullable TSRegexReplaceAllResult *)replaceEveryMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                                       cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                           progress:(nullable void (NS_NOESCAPE ^)(double fractionCompleted, NSUInteger numberOfMatches))progress
    NS_SWIFT_NAME(replaceEveryMatch(template:isCancelled:progress:));

/// The same, also nil when there was no memory for the new text; `error` then says so, and nothing is to be changed.
- (nullable TSRegexReplaceAllResult *)replaceEveryMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                                       cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                           progress:(nullable void (NS_NOESCAPE ^)(double fractionCompleted, NSUInteger numberOfMatches))progress
                                                              error:(NSError **)error;

/// The edits of Replace All, one per match, before anything is built from them; progress and cancellation as above.
/// A multiple replacement takes only the text and the selection from them.
- (nullable TSRegexEditList *)editsOfEveryMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                               cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                   progress:(nullable void (NS_NOESCAPE ^)(double fractionCompleted, NSUInteger numberOfMatches))progress
    NS_SWIFT_NAME(editsOfEveryMatch(template:isCancelled:progress:));

@end

NS_ASSUME_NONNULL_END
