// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
#import "TSRegexMultipleReplace.h"

NS_ASSUME_NONNULL_BEGIN

/// Why each enabled rule of a set cannot be used (an empty or invalid find string), keyed by the rule's index.
/// The engine skips these rules; the table marks them before anything is applied.
FOUNDATION_EXPORT NSDictionary<NSNumber *, NSError *> *TSMultipleReplaceProblems(TSRegexMultipleReplace *set);

/// The find or the replacement column of a rule.
typedef NS_ENUM(NSInteger, TSMultipleReplaceRuleField) {
    TSMultipleReplaceRuleFieldFind,
    TSMultipleReplaceRuleFieldReplace,
} NS_SWIFT_NAME(MultipleReplaceRuleField);

/// The table of rules of one set: editing, adding, removing and reordering by dragging.
/// Every change makes a new set and calls `setChangedHandler`, which saves it and says whether it could.
NS_SWIFT_NAME(MultipleReplaceRuleTable)
@interface TSMultipleReplaceRuleTable : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate>

@property (nonatomic, readonly) NSTableView *tableView;
@property (nonatomic, strong, nullable) TSRegexMultipleReplace *set;
@property (nonatomic, copy, nullable) BOOL (^setChangedHandler)(TSRegexMultipleReplace *set);
/// Asked before a change that could not be saved is saved again: NO gives the change up (it is not saved again, and
/// what is done next goes on as if it had been saved). Without it, the change is always saved again.
@property (nonatomic, copy, nullable) BOOL (^saveAgainHandler)(void);
/// Colors the text of a find or replacement cell (the rule, its column, its pattern options and the plain
/// attributes are given); nil, or a nil result, shows it plain.
@property (nonatomic, copy, nullable) NSAttributedString *_Nullable (^fieldStyler)(NSString *string, TSRegexReplacementRule *rule,
    TSMultipleReplaceRuleField field, TSRegexFindOptions options, NSDictionary<NSAttributedStringKey, id> *attributes);

/// Makes the find and replacement cells again, as `fieldStyler` colors them now; not the cell being typed in, which takes
/// the look of now when the typing ends.
- (void)reloadFieldCells;

/// A cell holding one control, centered in the row's height (and in the column's width for a check box).
+ (NSTableCellView *)cellWithControl:(NSControl *)control;

/// Makes the table and its columns.
- (instancetype)init NS_DESIGNATED_INITIALIZER;

/// Ends the typing in a cell of the table, putting what was typed in its rule, and saves a change not saved yet; NO if
/// the typing cannot end or the change cannot be saved. Whatever makes the table again or reads its set calls this
/// first, so that nothing typed is lost.
- (BOOL)commitEditing;
/// Shows a set changed outside the table (its options) and saves it as a change made in the table.
- (void)changeSet:(TSRegexMultipleReplace *)set;
- (void)addRule;
- (void)removeSelectedRules;
/// Moves the rules to the row (indexes of the rows before the move), as a drop does.
- (void)moveRulesAtIndexes:(NSIndexSet *)indexes toRow:(NSInteger)row;
/// Replaces one rule (editing in the table does this).
- (void)replaceRuleAtIndex:(NSUInteger)index withRule:(TSRegexReplacementRule *)rule;

@end

NS_ASSUME_NONNULL_END
