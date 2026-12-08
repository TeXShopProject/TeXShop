// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
#import "TSRegexFindReplacement.h"

NS_ASSUME_NONNULL_BEGIN

/// One match whose replacement has a different length, in the original text. Matches that keep their length are left
/// out. In ascending order and without overlaps, so a location can be followed through the whole replacement.
typedef struct {
    NSUInteger location;
    NSUInteger length;
    NSInteger delta;
} TSRegexMatchEdit;

/// Gets the memory for a text that an edit list builds, NULL when there is none: `malloc`, unless a test puts in
/// one that fails.
extern void *_Nullable (*_Nonnull TSRegexEditListAllocate)(size_t size);
/// Gives back such memory when the text is not finished because the work was cancelled: `free`, unless a test puts in
/// one that also looks at it.
extern void (*_Nonnull TSRegexEditListFree)(void *pointer);

/// What Replace All does to a text: for every match, in the order of the text, the range it had and the text that
/// takes its place. Everything else about the outcome is read from this list: the changes handed to the text view as
/// one undo step, the text that the next rule of a multiple replacement works on, and where the selection goes.
///
/// It is filled while the search runs, one search range after another, and only read afterwards.
NS_SWIFT_NAME(RegexEditList)
@interface TSRegexEditList : NSObject

/// The text before any edit.
@property (nonatomic, readonly, copy) NSString *originalString;
@property (nonatomic, readonly) NSUInteger numberOfEdits;

- (instancetype)initWithString:(NSString *)string NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

/// Records that `text` replaces `range`. Ranges come in the order of the text and do not overlap.
- (void)addEditOfRange:(NSRange)range text:(NSString *)text;
/// Closes `searchRange`: the edits recorded since the previous one was closed lie in it.
- (void)closeSearchRange:(NSRange)searchRange;

// What follows reads the whole list, asking `isCancelled` before taking memory for a new text and now and then on
// the way; each gives nil, leaving `error` alone, once it is cancelled. A closed search range whose edits, all
// together, give back its very characters (compared unit by unit) counts as unchanged.

/// The whole text with every edit made: the original text itself when no search range changes. Nil, with the error,
/// when there was no memory for the new text.
- (nullable NSString *)editedStringAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled error:(NSError **)error;
/// For each closed search range whose characters change, that range and its new text, in ascending order. Nil, with
/// the error, when there was no memory for a new text.
- (nullable NSArray<TSRegexFindReplacement *> *)changedSearchRangesAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                                                 error:(NSError **)error;
/// Each closed search range as it is in the edited text.
- (nullable NSArray<NSValue *> *)searchRangesAfterEditsAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled;
/// `TSRegexMatchEdit` records, packed, for the edits that change the length.
- (nullable NSData *)lengthChangesAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled;

@end

/// The outcome of replacing every match in the scope, made in full where the search ran: the text view only applies it.
NS_SWIFT_NAME(RegexReplaceAllResult)
@interface TSRegexReplaceAllResult : NSObject

/// One replacement per scope range that changed, in ascending order. Applying them all at once gives the new text.
@property (nonatomic, readonly, copy) NSArray<TSRegexFindReplacement *> *replacements;
/// The scope ranges after the replacement, when the search was limited to the selection; otherwise nil.
@property (nonatomic, readonly, copy, nullable) NSArray<NSValue *> *selectedRanges;
@property (nonatomic, readonly) NSUInteger numberOfMatches;
/// `TSRegexMatchEdit` records, packed. Empty when every match kept its length.
@property (nonatomic, readonly, copy) NSData *matchEdits;

/// The result of the edits in `edits`, one per match. `inSelection` says whether the selection follows the scope.
/// Nil when `isCancelled` says so on the way (`error` is left alone), and nil with the error when there was no memory
/// for the new text of a range.
- (nullable instancetype)initWithEdits:(TSRegexEditList *)edits inSelection:(BOOL)inSelection
                          cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled error:(NSError **)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

/// Where `location` is after the length changes. A location on the first character of a match stays at the start of
/// what replaced it; one further inside the match goes to the end of that replacement, since the matched text is gone.
- (NSUInteger)locationByFollowingEdits:(NSUInteger)location;

@end

NS_ASSUME_NONNULL_END
