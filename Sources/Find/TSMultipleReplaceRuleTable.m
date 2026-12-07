// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSMultipleReplaceRuleTable.h"
#import "TSAdvancedFindOptionsForm.h"
#import "TSAdvancedFindController.h"
#import "TSSearchOptionBadge.h"

static NSPasteboardType const TSRuleRowType = @"org.texshop.advancedfind.rule-row";
static NSString *const TSColumnEnabled = @"enabled";
static NSString *const TSColumnFind = @"find";
static NSString *const TSColumnReplace = @"replace";
static NSString *const TSColumnRegex = @"regex";
static NSString *const TSColumnCase = @"case";
static NSString *const TSColumnNote = @"note";

NSDictionary<NSNumber *, NSError *> *TSMultipleReplaceProblems(TSRegexMultipleReplace *set)
{
    NSMutableDictionary<NSNumber *, NSError *> *problems = [NSMutableDictionary dictionary];
    [set.rules enumerateObjectsUsingBlock:^(TSRegexReplacementRule *rule, NSUInteger index, BOOL *stop) {
        if (!rule.enabled)
            return;
        NSError *error = nil;
        if (![[TSRegexFindPattern alloc] initWithFindString:rule.findString options:[set optionsForRule:rule] error:&error])
            problems[@(index)] = error;
    }];
    return problems;
}

static TSRegexReplacementRule *TSRuleWith(TSRegexReplacementRule *rule, NSString *_Nullable find, NSString *_Nullable replace,
                                          NSNumber *_Nullable regex, NSNumber *_Nullable ignoresCase, NSNumber *_Nullable enabled,
                                          NSString *_Nullable note)
{
    NSString *newNote = note ? (note.length > 0 ? note : nil) : rule.note;
    return [[TSRegexReplacementRule alloc] initWithFindString:find ?: rule.findString
                                                replaceString:replace ?: rule.replaceString
                                        usesRegularExpression:regex ? regex.boolValue : rule.usesRegularExpression
                                                  ignoresCase:ignoresCase ? ignoresCase.boolValue : rule.ignoresCase
                                                      enabled:enabled ? enabled.boolValue : rule.enabled
                                                         note:newNote];
}

/// A rule's case or regular expression option, as the menus of recent searches show it: "Aa" or ".*", framed while
/// on. A click turns it on or off.
@interface TSSearchOptionBadgeButton : NSButton
@property (nonatomic, copy) NSString *badge;
@end

/// Redraws its button when the row is selected or deselected, so that the mark takes the selection's text color.
@interface TSSearchOptionBadgeButtonCell : NSButtonCell
@end

@implementation TSSearchOptionBadgeButtonCell

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle
{
    BOOL changed = backgroundStyle != self.backgroundStyle;
    [super setBackgroundStyle:backgroundStyle];
    if (changed)
        self.controlView.needsDisplay = YES;
}

@end

@implementation TSSearchOptionBadgeButton

+ (Class)cellClass { return [TSSearchOptionBadgeButtonCell class]; }

- (instancetype)initWithBadge:(NSString *)badge name:(NSString *)name
{
    if ((self = [super initWithFrame:NSMakeRect(0, 0, TSSearchOptionBadgeWidth, TSSearchOptionBadgeHeight)])) {
        _badge = [badge copy];
        [self setButtonType:NSButtonTypePushOnPushOff];
        self.bordered = NO;
        // The title is not drawn (the mark is), but names the button for accessibility.
        self.title = name;
        self.toolTip = name;
        self.accessibilityLabel = name;
    }
    return self;
}

- (NSSize)intrinsicContentSize { return NSMakeSize(TSSearchOptionBadgeWidth, TSSearchOptionBadgeHeight); }

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = self.bounds;
    NSRect rect = NSMakeRect(NSMidX(bounds) - TSSearchOptionBadgeWidth / 2, NSMidY(bounds) - TSSearchOptionBadgeHeight / 2,
                             TSSearchOptionBadgeWidth, TSSearchOptionBadgeHeight);
    // In the table an option that is off stays readable, since it is a button: secondary text, or the selection's
    // text color on a row selected in the key window.
    // On a row selected while the window is not key (a gray row), the accent color is too faint: there an option
    // that is on is drawn in text color.
    BOOL on = self.state == NSControlStateValueOn;
    BOOL emphasized = self.cell.backgroundStyle == NSBackgroundStyleEmphasized;
    NSColor *onColor = self.inSelectedRow ? NSColor.labelColor : NSColor.controlAccentColor;
    NSColor *color = emphasized ? (on ? NSColor.alternateSelectedControlTextColor : [NSColor.alternateSelectedControlTextColor colorWithAlphaComponent:0.8])
                                : (on ? onColor : NSColor.secondaryLabelColor);
    TSDrawSearchOptionBadgeInColor(self.badge, on, NSIntegralRect(rect), color, emphasized ? 0.22 : 0.14);
}

- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityCheckBoxRole; }

/// Whether the row of the mark is selected.
- (BOOL)inSelectedRow
{
    for (NSView *view = self.superview; view; view = view.superview)
        if ([view isKindOfClass:[NSTableRowView class]])
            return ((NSTableRowView *)view).selected;
    return NO;
}

@end

@interface TSMultipleReplaceRuleTable ()
@property (nonatomic, readwrite) NSTableView *tableView;
@property (nonatomic, copy) NSDictionary<NSNumber *, NSError *> *problems;
/// The last change could not be saved (its folder cannot be written, say): commitEditing saves it again.
@property (nonatomic) BOOL changeUnsaved;
@end

@implementation TSMultipleReplaceRuleTable

- (instancetype)init
{
    if ((self = [super init])) {
        _problems = @{};
        _tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 600, 300)];
        _tableView.allowsMultipleSelection = YES;
        _tableView.usesAlternatingRowBackgroundColors = YES;
        _tableView.style = NSTableViewStyleFullWidth;
        _tableView.rowHeight = 24;
        _tableView.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle; // find, replace and description share the width
        [self addColumn:TSColumnEnabled title:@"" width:22 tip:@"MultipleReplace.Column.EnabledTip" english:@"Use this rule"];
        [self addColumn:TSColumnFind title:TSAdvancedFindLocalized(@"MultipleReplace.Column.Find", @"Find") width:150 tip:nil english:nil];
        [self addColumn:TSColumnReplace title:TSAdvancedFindLocalized(@"MultipleReplace.Column.Replace", @"Replace") width:150 tip:nil english:nil];
        // The marks of the menus of recent searches, in their order; the header's tooltip names the option.
        [self addColumn:TSColumnCase title:TSSearchOptionBadgeMatchCase width:32 tip:@"AdvancedFind.RecentSearch.MatchCase" english:@"Match case"];
        [self addColumn:TSColumnRegex title:TSSearchOptionBadgeRegularExpression width:32 tip:@"AdvancedFind.RegularExpression" english:@"Regular expression"];
        [self addColumn:TSColumnNote title:TSAdvancedFindLocalized(@"MultipleReplace.Column.Note", @"Description") width:160 tip:nil english:nil];
        _tableView.dataSource = self;
        _tableView.delegate = self;
        [_tableView registerForDraggedTypes:@[TSRuleRowType]];
        [_tableView setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
    }
    return self;
}

- (void)addColumn:(NSString *)identifier title:(NSString *)title width:(CGFloat)width tip:(nullable NSString *)tipKey english:(nullable NSString *)english
{
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    column.title = title;
    column.width = width;
    BOOL fixed = width < 50;
    column.minWidth = fixed ? width : 60;
    column.maxWidth = fixed ? width : 2000;
    column.resizingMask = fixed ? NSTableColumnNoResizing : NSTableColumnUserResizingMask | NSTableColumnAutoresizingMask;
    if (tipKey != nil) {
        NSString *key = tipKey;
        column.headerToolTip = TSAdvancedFindLocalized(key, english ?: @"");
    }
    if (fixed)
        column.headerCell.alignment = NSTextAlignmentCenter;
    [self.tableView addTableColumn:column];
}

#pragma mark Model

- (void)setSet:(nullable TSRegexMultipleReplace *)set
{
    _set = set;
    _changeUnsaved = NO; // another set, or the set as it is saved
    if (set != nil) {
        TSRegexMultipleReplace *shown = set;
        self.problems = TSMultipleReplaceProblems(shown);
    } else {
        self.problems = @{};
    }
    [self.tableView reloadData];
}

- (void)reloadFieldCells
{
    NSTableView *table = self.tableView;
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)table.numberOfRows)];
    NSMutableIndexSet *columns = [NSMutableIndexSet indexSet];
    for (NSString *identifier in @[TSColumnFind, TSColumnReplace]) {
        NSInteger column = [table columnWithIdentifier:identifier];
        if (column >= 0)
            [columns addIndex:(NSUInteger)column];
    }
    // The cell being typed in keeps its field editor (it takes the look of now when the typing ends). The other cells of
    // its row take the look of now in place: making a cell of that row again would end the typing.
    NSInteger editedRow = -1, editedColumn = -1;
    id responder = table.window.firstResponder;
    if ([responder isKindOfClass:[NSText class]] && [((NSText *)responder).delegate isKindOfClass:[NSView class]]) {
        NSView *edited = (NSView *)((NSText *)responder).delegate;
        editedRow = [table rowForView:edited];
        editedColumn = [table columnForView:edited];
    }
    if (editedRow >= 0)
        [rows removeIndex:(NSUInteger)editedRow];
    if (rows.count > 0 && columns.count > 0)
        [table reloadDataForRowIndexes:rows columnIndexes:columns];
    if (editedRow >= 0)
        [columns enumerateIndexesUsingBlock:^(NSUInteger column, BOOL *stop) {
            if ((NSInteger)column == editedColumn)
                return;
            NSView *cell = [table viewAtColumn:(NSInteger)column row:editedRow makeIfNecessary:NO];
            NSTextField *field = [cell isKindOfClass:[NSTableCellView class]] ? ((NSTableCellView *)cell).textField : nil;
            if (field)
                [self restyleField:field row:editedRow];
        }];
}

/// Gives a find, replacement or description cell's field the text of its rule as it is shown now.
- (void)restyleField:(NSTextField *)field row:(NSInteger)row
{
    if (row < 0 || (NSUInteger)row >= self.set.rules.count)
        return;
    TSRegexReplacementRule *rule = self.set.rules[(NSUInteger)row];
    NSString *identifier = field.identifier;
    BOOL find = [identifier isEqualToString:TSColumnFind];
    if (find || [identifier isEqualToString:TSColumnReplace])
        field.attributedStringValue = [self cellTextOfRule:rule find:find];
    else if ([identifier isEqualToString:TSColumnNote])
        field.stringValue = rule.note ?: @"";
}

- (void)changeRules:(NSArray<TSRegexReplacementRule *> *)rules
{
    TSRegexMultipleReplace *old = self.set;
    if (!old)
        return;
    TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithRules:rules textualOptions:old.textualOptions
                                                       regularExpressionOptions:old.regularExpressionOptions replacementSyntax:old.replacementSyntax];
    NSIndexSet *selection = self.tableView.selectedRowIndexes;
    self.set = set;
    [self.tableView selectRowIndexes:selection byExtendingSelection:NO];
    [self saveChange];
}

- (void)changeSet:(TSRegexMultipleReplace *)set
{
    self.set = set;
    [self saveChange];
}

/// Saves the set as it is now through setChangedHandler, and remembers whether it could.
- (void)saveChange
{
    TSRegexMultipleReplace *_Nullable shown = self.set;
    BOOL saved = YES;
    if (shown != nil && self.setChangedHandler) {
        TSRegexMultipleReplace *set = shown;
        saved = self.setChangedHandler(set);
    }
    self.changeUnsaved = !saved;
}

/// Replaces one rule typed in a cell without making the table again, so that Tab and Shift-Tab go on to the next cell:
/// the cells of its row take the change in place (a new pattern also changes what the replacement can refer to).
- (void)changeTypedRuleAtIndex:(NSUInteger)index withRule:(TSRegexReplacementRule *)rule
{
    TSRegexMultipleReplace *old = self.set;
    if (!old || index >= old.rules.count || [old.rules[index] isEqual:rule])
        return;
    NSMutableArray<TSRegexReplacementRule *> *rules = [old.rules mutableCopy];
    rules[index] = rule;
    TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithRules:rules textualOptions:old.textualOptions
                                                       regularExpressionOptions:old.regularExpressionOptions replacementSyntax:old.replacementSyntax];
    _set = set;
    self.problems = TSMultipleReplaceProblems(set);
    NSTableView *table = self.tableView;
    NSInteger row = (NSInteger)index;
    if (row < table.numberOfRows) {
        for (NSString *identifier in @[TSColumnFind, TSColumnReplace]) {
            NSInteger column = [table columnWithIdentifier:identifier];
            NSView *view = column >= 0 ? [table viewAtColumn:column row:row makeIfNecessary:NO] : nil;
            if (![view isKindOfClass:[NSTableCellView class]])
                continue;
            NSTableCellView *cell = (NSTableCellView *)view;
            NSTextField *field = cell.textField;
            if (field && !field.currentEditor)
                [self restyleField:field row:row];
            if (field && [identifier isEqualToString:TSColumnFind])
                [self showProblem:self.problems[@(row)] inFindCell:cell field:field];
        }
    }
    [self saveChange];
}

- (void)replaceRuleAtIndex:(NSUInteger)index withRule:(TSRegexReplacementRule *)rule
{
    NSMutableArray<TSRegexReplacementRule *> *rules = [self.set.rules mutableCopy];
    if (index >= rules.count || [rules[index] isEqual:rule])
        return;
    rules[index] = rule;
    [self changeRules:rules];
}

- (BOOL)commitEditing
{
    NSTableView *table = self.tableView;
    NSWindow *window = table.window;
    id responder = window.firstResponder;
    if (window && [responder isKindOfClass:[NSText class]]) {
        id delegate = ((NSText *)responder).delegate;
        if ([delegate isKindOfClass:[NSView class]] && [(NSView *)delegate isDescendantOf:table] && ![window makeFirstResponder:table])
            return NO;
    }
    // A change that could not be saved is saved again (the folder may be writable now); until it is, the set stays.
    if (self.changeUnsaved) {
        BOOL (^_Nullable saveAgain)(void) = self.saveAgainHandler;
        if (saveAgain != nil && !saveAgain())
            self.changeUnsaved = NO;
        else
            [self saveChange];
    }
    return !self.changeUnsaved;
}

- (void)addRule
{
    if (!self.set || ![self commitEditing])
        return;
    NSInteger after = self.tableView.selectedRowIndexes.lastIndex;
    NSUInteger index = after == NSNotFound ? self.set.rules.count : (NSUInteger)after + 1;
    NSMutableArray<TSRegexReplacementRule *> *rules = [self.set.rules mutableCopy];
    [rules insertObject:[[TSRegexReplacementRule alloc] initWithFindString:@"" replaceString:@"" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil] atIndex:index];
    [self changeRules:rules];
    [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    if (self.tableView.window)
        [self.tableView editColumn:[self.tableView columnWithIdentifier:TSColumnFind] row:(NSInteger)index withEvent:nil select:YES];
}

- (void)removeSelectedRules
{
    if (![self commitEditing])
        return;
    NSIndexSet *selected = self.tableView.selectedRowIndexes;
    if (selected.count == 0 || !self.set)
        return;
    NSMutableArray<TSRegexReplacementRule *> *rules = [self.set.rules mutableCopy];
    [rules removeObjectsAtIndexes:selected];
    [self.tableView deselectAll:nil];
    [self changeRules:rules];
}

- (void)moveRulesAtIndexes:(NSIndexSet *)indexes toRow:(NSInteger)row
{
    // A cell typed in keeps the rows as they are when it ends: the indexes stay those of the rules.
    if (!self.set || indexes.count == 0 || ![self commitEditing])
        return;
    NSMutableArray<TSRegexReplacementRule *> *rules = [self.set.rules mutableCopy];
    NSArray<TSRegexReplacementRule *> *moving = [rules objectsAtIndexes:indexes];
    NSUInteger destination = (NSUInteger)row - [indexes countOfIndexesInRange:NSMakeRange(0, (NSUInteger)row)];
    [rules removeObjectsAtIndexes:indexes];
    [rules insertObjects:moving atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(destination, moving.count)]];
    [self changeRules:rules];
    [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(destination, moving.count)] byExtendingSelection:NO];
}

#pragma mark Cells

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return (NSInteger)self.set.rules.count;
}

/// A cell holding one control, centered in the row's height (and in the column's width for a check box).
+ (NSTableCellView *)cellWithControl:(NSControl *)control
{
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
    control.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:control];
    NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray arrayWithObject:[control.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]];
    if ([control isKindOfClass:[NSTextField class]]) {
        cell.textField = (NSTextField *)control;
        [constraints addObjectsFromArray:@[[control.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
                                           [control.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2]]];
    } else {
        [constraints addObject:[control.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    return cell;
}

- (NSTableCellView *)checkBoxIdentifier:(NSString *)identifier on:(BOOL)on
{
    NSButton *box = [NSButton checkboxWithTitle:@"" target:self action:@selector(checkBoxChanged:)];
    box.identifier = identifier;
    box.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    return [TSMultipleReplaceRuleTable cellWithControl:box];
}

/// The mark of the case or regular expression option of a rule.
- (NSTableCellView *)badgeIdentifier:(NSString *)identifier on:(BOOL)on
{
    BOOL isCase = [identifier isEqualToString:TSColumnCase];
    NSString *name = isCase ? TSAdvancedFindLocalized(@"AdvancedFind.RecentSearch.MatchCase", @"Match case")
                            : TSAdvancedFindLocalized(@"AdvancedFind.RegularExpression", @"Regular expression");
    TSSearchOptionBadgeButton *badge = [[TSSearchOptionBadgeButton alloc] initWithBadge:isCase ? TSSearchOptionBadgeMatchCase : TSSearchOptionBadgeRegularExpression
                                                                                   name:name];
    badge.identifier = identifier;
    badge.target = self;
    badge.action = @selector(checkBoxChanged:);
    badge.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    return [TSMultipleReplaceRuleTable cellWithControl:badge];
}

- (NSTextField *)fieldIdentifier:(NSString *)identifier
{
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.identifier = identifier;
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = YES;
    field.delegate = self;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    // A cut text shows in full while the pointer rests on it.
    field.allowsExpansionToolTips = YES;
    field.font = [NSFont monospacedSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
    return field;
}

/// The text of a find or replacement cell: plain, or as `fieldStyler` colors it.
- (NSAttributedString *)styledString:(NSString *)string ofRule:(TSRegexReplacementRule *)rule field:(TSMultipleReplaceRuleField)field
                             options:(TSRegexFindOptions)options attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes
{
    NSAttributedString *_Nullable (^styler)(NSString *, TSRegexReplacementRule *, TSMultipleReplaceRuleField, TSRegexFindOptions, NSDictionary *) = self.fieldStyler;
    NSAttributedString *styled = styler ? styler(string, rule, field, options, attributes) : nil;
    return styled ?: [[NSAttributedString alloc] initWithString:string attributes:attributes];
}

/// The text of a rule's find (`find` YES) or replacement cell, as it is shown.
- (NSAttributedString *)cellTextOfRule:(TSRegexReplacementRule *)rule find:(BOOL)find
{
    NSDictionary<NSAttributedStringKey, id> *plain = @{NSFontAttributeName: [NSFont monospacedSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular],
                                                      NSForegroundColorAttributeName: rule.enabled ? NSColor.labelColor : NSColor.tertiaryLabelColor};
    return [self styledString:find ? rule.findString : rule.replaceString ofRule:rule
                        field:find ? TSMultipleReplaceRuleFieldFind : TSMultipleReplaceRuleFieldReplace options:[self.set optionsForRule:rule] attributes:plain];
}

- (nullable NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(nullable NSTableColumn *)column row:(NSInteger)row
{
    TSRegexReplacementRule *rule = self.set.rules[(NSUInteger)row];
    NSString *identifier = column.identifier;
    TSRegexFindOptions options = [self.set optionsForRule:rule];
    if ([identifier isEqualToString:TSColumnEnabled])
        return [self checkBoxIdentifier:identifier on:rule.enabled];
    if ([identifier isEqualToString:TSColumnRegex])
        return [self badgeIdentifier:identifier on:rule.usesRegularExpression];
    if ([identifier isEqualToString:TSColumnCase])
        // Aa shows whether case matters when the rule is used: a set may ignore case for all rules of a kind.
        return [self badgeIdentifier:identifier on:!(options & TSRegexFindIgnoreCase)];
    if ([identifier isEqualToString:TSColumnFind]) {
        NSTextField *field = [self fieldIdentifier:identifier];
        field.attributedStringValue = [self cellTextOfRule:rule find:YES];
        field.placeholderString = TSAdvancedFindLocalized(@"MultipleReplace.Column.Find", @"Find");
        return [self findCellWithField:field problem:self.problems[@(row)]];
    }
    if ([identifier isEqualToString:TSColumnReplace]) {
        NSTextField *field = [self fieldIdentifier:identifier];
        field.attributedStringValue = [self cellTextOfRule:rule find:NO];
        return [TSMultipleReplaceRuleTable cellWithControl:field];
    }
    if ([identifier isEqualToString:TSColumnNote]) {
        NSTextField *field = [self fieldIdentifier:identifier];
        field.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        field.stringValue = rule.note ?: @"";
        field.textColor = NSColor.secondaryLabelColor;
        return [TSMultipleReplaceRuleTable cellWithControl:field];
    }
    return nil;
}

/// The find cell; a rule that cannot be used has ⚠︎ at its right end, with the reason as the tooltip (of the
/// field too).
- (NSTableCellView *)findCellWithField:(NSTextField *)field problem:(nullable NSError *)problem
{
    NSTableCellView *cell = [TSMultipleReplaceRuleTable cellWithControl:field];
    [self showProblem:problem inFindCell:cell field:field];
    return cell;
}

/// Shows ⚠︎ at the right end of a find cell, or takes it away, as the rule's problem is now.
- (void)showProblem:(nullable NSError *)problem inFindCell:(NSTableCellView *)cell field:(NSTextField *)field
{
    for (NSView *view in [cell.subviews copy])
        if ([view.identifier isEqualToString:@"problem"])
            [view removeFromSuperview]; // with its constraints
    for (NSLayoutConstraint *constraint in [cell.constraints copy])
        if (constraint.firstItem == field && constraint.firstAttribute == NSLayoutAttributeTrailing)
            constraint.active = NO;
    field.toolTip = problem.localizedDescription;
    if (!problem) {
        [field.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2].active = YES;
        return;
    }
    NSTextField *mark = [NSTextField labelWithString:@"⚠︎"];
    mark.identifier = @"problem";
    mark.textColor = NSColor.systemRedColor;
    mark.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    mark.toolTip = problem.localizedDescription;
    mark.translatesAutoresizingMaskIntoConstraints = NO;
    [mark setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [cell addSubview:mark];
    [NSLayoutConstraint activateConstraints:@[
        [mark.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [mark.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
        [field.trailingAnchor constraintEqualToAnchor:mark.leadingAnchor constant:-2],
    ]];
}

- (void)checkBoxChanged:(NSButton *)box
{
    // What is being typed in a cell goes in first, so that the change is made to the rule as it is then.
    if (![self commitEditing]) {
        box.state = box.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
        return;
    }
    NSInteger row = [self.tableView rowForView:box];
    if (row < 0)
        return;
    BOOL isOn = box.state == NSControlStateValueOn;
    NSNumber *on = @(isOn);
    TSRegexReplacementRule *rule = self.set.rules[(NSUInteger)row];
    NSString *identifier = box.identifier;
    if ([identifier isEqualToString:TSColumnCase] && isOn && [self setIgnoresCaseForRule:rule]) {
        [self matchCaseInRuleAtIndex:(NSUInteger)row];
        return;
    }
    // The case mark is on while case matters: the rule ignores case while it is off.
    [self replaceRuleAtIndex:(NSUInteger)row withRule:TSRuleWith(rule, nil, nil,
        [identifier isEqualToString:TSColumnRegex] ? on : nil,
        [identifier isEqualToString:TSColumnCase] ? @(!isOn) : nil,
        [identifier isEqualToString:TSColumnEnabled] ? on : nil, nil)];
}

/// Whether the set ignores case for every rule of `rule`'s kind (a set read from a file may).
- (BOOL)setIgnoresCaseForRule:(TSRegexReplacementRule *)rule
{
    TSRegexFindOptions options = rule.usesRegularExpression ? self.set.regularExpressionOptions : self.set.textualOptions;
    return (options & TSRegexFindIgnoreCase) != 0;
}

/// Turns Aa on for a rule whose set ignores case for its kind: the set no longer ignores case for that kind, and
/// the other rules of the kind ignore case by themselves, so that they replace as before.
- (void)matchCaseInRuleAtIndex:(NSUInteger)index
{
    TSRegexMultipleReplace *old = self.set;
    if (!old || index >= old.rules.count)
        return;
    BOOL regex = old.rules[index].usesRegularExpression;
    NSMutableArray<TSRegexReplacementRule *> *rules = [NSMutableArray array];
    [old.rules enumerateObjectsUsingBlock:^(TSRegexReplacementRule *rule, NSUInteger i, BOOL *stop) {
        BOOL sameKind = rule.usesRegularExpression == regex;
        [rules addObject:sameKind ? TSRuleWith(rule, nil, nil, nil, @(i != index), nil, nil) : rule];
    }];
    TSRegexFindOptions textual = old.textualOptions, regular = old.regularExpressionOptions;
    if (regex)
        regular &= ~TSRegexFindIgnoreCase;
    else
        textual &= ~TSRegexFindIgnoreCase;
    TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithRules:rules textualOptions:textual
                                                       regularExpressionOptions:regular replacementSyntax:old.replacementSyntax];
    NSIndexSet *selection = self.tableView.selectedRowIndexes;
    self.set = set;
    [self.tableView selectRowIndexes:selection byExtendingSelection:NO];
    [self saveChange];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    NSTextField *field = notification.object;
    NSInteger row = [self.tableView rowForView:field];
    if (row < 0 || (NSUInteger)row >= self.set.rules.count)
        return;
    TSRegexReplacementRule *rule = self.set.rules[(NSUInteger)row];
    NSString *text = field.stringValue, *identifier = field.identifier;
    BOOL find = [identifier isEqualToString:TSColumnFind], replace = [identifier isEqualToString:TSColumnReplace];
    [self changeTypedRuleAtIndex:(NSUInteger)row withRule:TSRuleWith(rule, find ? text : nil, replace ? text : nil, nil, nil, nil,
        [identifier isEqualToString:TSColumnNote] ? text : nil)];
    // The field editor leaves the text without its colors and marks, and the theme or the appearance may have changed
    // while it was typed in: a cell that the change did not make again takes the look of now, also when its text is the same.
    if ((find || replace) && [self.tableView rowForView:field] == row)
        [self restyleField:field row:row];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector
{
    // Escape takes back what was typed: the table ends the typing without a notification of its end, and the field
    // keeps the text typed, without colors and marks. Once AppKit has done so, the cell shows its rule again. When the
    // typing goes on (Escape only took back a text being composed with an input method), the cell is left as it is.
    if (commandSelector == @selector(cancelOperation:) && [control isKindOfClass:[NSTextField class]]) {
        __weak typeof(self) weakSelf = self;
        __weak NSTextField *weakField = (NSTextField *)control;
        dispatch_async(dispatch_get_main_queue(), ^{
            TSMultipleReplaceRuleTable *table = weakSelf;
            NSTextField *field = weakField;
            if (!table || !field || field.currentEditor)
                return;
            NSInteger row = [table.tableView rowForView:field];
            if (row >= 0)
                [table restyleField:field row:row];
        });
    }
    return NO;
}

#pragma mark Dragging

- (nullable id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row
{
    NSPasteboardItem *item = [NSPasteboardItem new];
    [item setString:@(row).stringValue forType:TSRuleRowType];
    return item;
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation
{
    if (info.draggingSource != tableView)
        return NSDragOperationNone;
    [tableView setDropRow:row dropOperation:NSTableViewDropAbove];
    return NSDragOperationMove;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation
{
    NSMutableIndexSet *indexes = [NSMutableIndexSet indexSet];
    for (NSPasteboardItem *item in info.draggingPasteboard.pasteboardItems) {
        NSString *value = [item stringForType:TSRuleRowType];
        if (value)
            [indexes addIndex:(NSUInteger)value.integerValue];
    }
    [self moveRulesAtIndexes:indexes toRow:row];
    return indexes.count > 0;
}

@end
