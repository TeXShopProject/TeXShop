// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSTeXRootSearchResultsList.h"
#import "TSAdvancedFindController.h"
#import <stdatomic.h>

#define TSLocalized TSAdvancedFindLocalized

static const NSUInteger TSShownLines = TSTeXRootSearchMaximumShownLines;
/// A wait before the whole change is built, set by the tests to change the list meanwhile.
static NSTimeInterval TSWholeChangeTestDelay;
/// Set by the tests: the rows chosen are not looked for on a background queue until it is let go of.
static atomic_bool TSChoosingAgainTestHold;
/// Up to how many items chosen are looked for in the files changed on the main thread when the list is made anew.
static const NSUInteger TSChoosingAgainAtOnce = 20000;
/// Characters kept before a match whose line starts are cut so that the match shows in its column ("…" in their place).
static const NSUInteger TSLeadKept = 8;

NSString *TSTeXRootSearchOnlyReasonText(TSTeXRootSearchOnlyReason reason)
{
    switch ((NSInteger)reason) {
        case TSTeXRootSearchOnlyReasonUndecodable:
            return TSLocalized(@"TeXRootSearch.Reason.Undecodable", @"Cannot be replaced in: the file does not read in its encoding.");
        case TSTeXRootSearchOnlyReasonRoundTrip:
            return TSLocalized(@"TeXRootSearch.Reason.RoundTrip", @"Cannot be replaced in: saving the file in its encoding would change it.");
        case TSTeXRootSearchOnlyReasonHardLink:
            return TSLocalized(@"TeXRootSearch.Reason.HardLink", @"Cannot be replaced in: the file has other names (hard links).");
        case TSTeXRootSearchOnlyReasonNotWritable:
            return TSLocalized(@"TeXRootSearch.Reason.NotWritable", @"Cannot be replaced in: the file cannot be written.");
        case 100: // TSTeXRootSearchOnlyReasonUnencodable
            return TSLocalized(@"TeXRootSearch.Reason.Unencodable", @"Cannot be replaced in: the replaced text cannot be written in the file’s encoding.");
        case 101: // TSTeXRootSearchOnlyReasonNotEditable
            return TSLocalized(@"TeXRootSearch.Reason.NotEditable", @"Cannot be replaced in: the document cannot be edited.");
        case 102: // TSTeXRootSearchOnlyReasonOpenTwice
            return TSLocalized(@"TeXRootSearch.Reason.OpenTwice", @"Cannot be replaced in: the file is open in more than one document.");
        default:
            return @"";
    }
}

/// The check box of an item's row, which knows its item.
@interface TSTeXRootSearchCheckButton : NSButton
@property (nonatomic, weak) TSTeXRootSearchFileResult *file;
@property (nonatomic, weak) TSTeXRootSearchItem *item;
@end

@implementation TSTeXRootSearchCheckButton
@end

/// Space turns the selected items on or off, Return shows the selected item.
@interface TSTeXRootSearchResultsTableView : NSTableView
@property (nonatomic, copy, nullable) void (^spaceHandler)(void);
@property (nonatomic, copy, nullable) void (^returnHandler)(void);
@property (nonatomic, copy, nullable) void (^wholeHandler)(void);
/// A press of the mouse on a row (-1: none), before the table follows it.
@property (nonatomic, copy, nullable) void (^pressHandler)(NSInteger row);
@end

@implementation TSTeXRootSearchResultsTableView

- (void)keyDown:(NSEvent *)event
{
    NSString *characters = event.charactersIgnoringModifiers;
    NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask & ~(NSEventModifierFlagNumericPad | NSEventModifierFlagFunction);
    if (modifiers == 0 && [characters isEqualToString:@" "] && self.spaceHandler) {
        self.spaceHandler();
        return;
    }
    if (modifiers == 0 && ([characters isEqualToString:@"\r"] || [characters isEqualToString:@"\x03"]) && self.returnHandler) {
        self.returnHandler();
        return;
    }
    if (modifiers == NSEventModifierFlagCommand && [characters.lowercaseString isEqualToString:@"y"] && self.wholeHandler) {
        self.wholeHandler();
        return;
    }
    [super keyDown:event];
}

- (void)mouseDown:(NSEvent *)event
{
    if (self.pressHandler)
        self.pressHandler([self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]]);
    [super mouseDown:event];
}

@end

/// The row of an item, read by VoiceOver as one line.
@interface TSTeXRootSearchRowView : NSTableRowView
@property (nonatomic, copy, nullable) NSString *spokenLabel;
@end

@implementation TSTeXRootSearchRowView
- (NSString *)accessibilityLabel { return self.spokenLabel ?: [super accessibilityLabel]; }
@end

/// A part of the text of a whole change that is marked: a match or what was put in.
@interface TSTeXRootWholeChangeMark : NSObject
@property (nonatomic, readonly) NSRange range;
/// The background; for an empty mark, the color of the thin mark at its place.
@property (nonatomic, readonly, nullable) NSColor *color;
/// A match left as it is: dimmed and underlined with dots.
@property (nonatomic, readonly) BOOL kept;
- (instancetype)initWithRange:(NSRange)range color:(nullable NSColor *)color kept:(BOOL)kept;
@end

@implementation TSTeXRootWholeChangeMark
- (instancetype)initWithRange:(NSRange)range color:(nullable NSColor *)color kept:(BOOL)kept
{
    if (!(self = [super init]))
        return nil;
    _range = range;
    _color = color;
    _kept = kept;
    return self;
}
@end

/// One side of an item's whole change: its text, marks and colors.
@interface TSTeXRootWholeChangePart : NSObject
@property (nonatomic, readonly) BOOL after;
@property (nonatomic, readonly, copy) NSString *text;
/// In the order of the text; they never overlap.
@property (nonatomic, readonly, copy) NSArray<TSTeXRootWholeChangeMark *> *marks;
@property (nonatomic, readonly) NSColor *textColor;
- (instancetype)initAfter:(BOOL)after text:(NSString *)text marks:(NSArray<TSTeXRootWholeChangeMark *> *)marks textColor:(NSColor *)textColor;
@end

@implementation TSTeXRootWholeChangePart
- (instancetype)initAfter:(BOOL)after text:(NSString *)text marks:(NSArray<TSTeXRootWholeChangeMark *> *)marks textColor:(NSColor *)textColor
{
    if (!(self = [super init]))
        return nil;
    _after = after;
    _text = [text copy];
    _marks = [marks copy];
    _textColor = textColor;
    return self;
}
@end

/// The rows chosen in a list, by what they show: by the identifier of their file, its result then and the places of
/// the items chosen in it (1 + their positions); the place of the row chosen last; whether all the items were chosen.
@interface TSTeXRootChosenRows : NSObject
@property (nonatomic, readonly, copy) NSDictionary<id, TSTeXRootSearchFileResult *> *files;
@property (nonatomic, readonly, copy) NSDictionary<id, NSIndexSet *> *places;
@property (nonatomic, readonly, nullable) id lastFile;
@property (nonatomic, readonly) NSUInteger lastPlace;
@property (nonatomic, readonly) BOOL allChosen;
- (instancetype)initWithFiles:(NSDictionary<id, TSTeXRootSearchFileResult *> *)files places:(NSDictionary<id, NSIndexSet *> *)places
                     lastFile:(nullable id)lastFile lastPlace:(NSUInteger)lastPlace allChosen:(BOOL)allChosen NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

@implementation TSTeXRootChosenRows
- (instancetype)initWithFiles:(NSDictionary<id, TSTeXRootSearchFileResult *> *)files places:(NSDictionary<id, NSIndexSet *> *)places
                     lastFile:(nullable id)lastFile lastPlace:(NSUInteger)lastPlace allChosen:(BOOL)allChosen
{
    if (!(self = [super init]))
        return nil;
    _files = [files copy];
    _places = [places copy];
    _lastFile = lastFile;
    _lastPlace = lastPlace;
    _allChosen = allChosen;
    return self;
}
@end

@interface TSTeXRootSearchResultsList ()
@property (nonatomic, readonly) TSTeXRootSearchModel *model;
@property (nonatomic, readwrite) NSScrollView *scrollView;
@property (nonatomic, readwrite) NSTableView *tableView;
@property (nonatomic, copy) NSArray<TSTeXRootSearchFileResult *> *files;
/// The row of each file's heading (NSUInteger each); its items follow it.
@property (nonatomic, strong) NSMutableData *starts;
@property (nonatomic) NSInteger rowCount;
@property (nonatomic) TSTeXRootSearchMode shownMode;
@property (nonatomic) BOOL fitting;
@property (nonatomic, strong, nullable) NSPopover *wholePopover;
@property (nonatomic) NSUInteger wholeRequest;
/// The generation the whole change shown, or being made, was asked for.
@property (nonatomic) NSUInteger wholeGeneration;
/// Counts the lists made: rows looked for on a background queue are chosen only in the list they were looked for.
@property (nonatomic) NSUInteger listNumber;
/// Rows chosen still being looked for on a background queue: looked for again if the list is made anew before.
@property (nonatomic, strong, nullable) TSTeXRootChosenRows *pendingChoice;
/// Counts the changes of the rows chosen (a click, the keys, the list choosing again): rows looked for on a background
/// queue are not chosen after one made since the list was made.
@property (nonatomic) NSUInteger selectionChanges;
@end

@implementation TSTeXRootSearchResultsList

- (instancetype)initWithModel:(TSTeXRootSearchModel *)model
{
    if (!(self = [super init]))
        return nil;
    _model = model;
    _files = @[];
    _starts = [NSMutableData data];
    _font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    TSTeXRootSearchResultsTableView *table = [[TSTeXRootSearchResultsTableView alloc] initWithFrame:NSMakeRect(0, 0, 500, 300)];
    __weak typeof(self) weakSelf = self;
    table.spaceHandler = ^{ [weakSelf toggleSelectedItems]; };
    table.returnHandler = ^{ [weakSelf showClickedItem:NO selected:YES]; };
    table.wholeHandler = ^{ [weakSelf showWholeChangeOfRow:weakSelf.tableView.selectedRow]; };
    table.pressHandler = ^(NSInteger row) { [weakSelf rowPressed:row]; };
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *whole = [menu addItemWithTitle:TSLocalized(@"TeXRootSearch.ShowAll", @"Show All Lines") action:@selector(showWholeChange:) keyEquivalent:@"y"];
    whole.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    whole.target = self;
    table.menu = menu;
    for (NSString *identifier in @[@"check", @"line", @"before", @"after"]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
        column.editable = NO;
        if ([identifier isEqualToString:@"check"]) {
            column.width = column.minWidth = column.maxWidth = 22;
            column.resizingMask = NSTableColumnNoResizing;
        } else if ([identifier isEqualToString:@"line"]) {
            column.width = column.minWidth = column.maxWidth = 44;
            column.resizingMask = NSTableColumnNoResizing;
        } else {
            // Before and after share the rest of the width.
            column.width = 200;
            column.minWidth = 80;
            column.resizingMask = NSTableColumnAutoresizingMask;
        }
        [table addTableColumn:column];
    }
    table.headerView = nil;
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    table.allowsMultipleSelection = YES;
    table.usesAlternatingRowBackgroundColors = NO;
    table.gridStyleMask = NSTableViewSolidHorizontalGridLineMask;
    table.style = NSTableViewStylePlain;
    table.floatsGroupRows = YES;
    table.dataSource = self;
    table.delegate = self;
    table.target = self;
    table.action = @selector(rowClicked:);
    table.doubleAction = @selector(rowDoubleClicked:);
    table.accessibilityLabel = TSLocalized(@"TeXRootSearch.AX.Results", @"Results");
    _tableView = table;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 500, 300)];
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    _scrollView = scroll;
    // Before and after share the visible width equally; the list never scrolls sideways.
    scroll.contentView.postsFrameChangedNotifications = YES;
    table.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(fitColumns) name:NSViewFrameDidChangeNotification object:scroll.contentView];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(fitColumns) name:NSViewFrameDidChangeNotification object:table];
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)fitColumns
{
    if (self.fitting)
        return;
    self.fitting = YES;
    NSTableView *table = self.tableView;
    CGFloat visible = NSWidth(self.scrollView.contentView.bounds);
    NSArray<NSTableColumn *> *columns = table.tableColumns;
    CGFloat fixed = 0;
    NSUInteger shown = 0;
    NSMutableArray<NSTableColumn *> *text = [NSMutableArray array];
    for (NSTableColumn *column in columns) {
        if (column.hidden)
            continue;
        shown++;
        if ([column.identifier isEqualToString:@"before"] || [column.identifier isEqualToString:@"after"])
            [text addObject:column];
        else
            fixed += column.width;
    }
    CGFloat each = text.count ? MAX(80, floor((visible - fixed - table.intercellSpacing.width * (CGFloat)shown) / (CGFloat)text.count)) : 0;
    BOOL changed = NO;
    for (NSTableColumn *column in text)
        if (fabs(column.width - each) > 0.5) {
            column.width = each;
            changed = YES;
        }
    if (fabs(NSWidth(table.frame) - visible) > 0.5)
        [table setFrameSize:NSMakeSize(visible, NSHeight(table.frame))];
    self.fitting = NO;
    // Where a long line is cut depends on the width.
    NSRange rows = [table rowsInRect:table.visibleRect];
    if (changed && rows.length > 0)
        [self refreshRows:[NSIndexSet indexSetWithIndexesInRange:rows]];
}

#pragma mark Rows

/// Whether `item` is at an earlier line or column than `other`, both of the same file.
static BOOL TSItemComesBefore(TSTeXRootSearchItem *item, TSTeXRootSearchItem *other)
{
    if (item.lineNumber != other.lineNumber)
        return item.lineNumber < other.lineNumber;
    return item.beforeHighlight.location < other.beforeHighlight.location;
}

/// The rows, in a file listed anew from `start`, of the items at `places` (1 + their positions) in the file as it was
/// listed before: each is looked for among the items after, both in the order of the text, so of their lines and
/// columns, from where the one before was found. `lastPlace` is the place of the row chosen last (0: none here); its row
/// is put in `lastRow`. Pure, for a background queue.
static NSIndexSet *TSRowsFound(NSArray<TSTeXRootSearchItem *> *before, NSArray<TSTeXRootSearchItem *> *after, NSIndexSet *places,
                               NSUInteger start, NSUInteger lastPlace, NSInteger *lastRow)
{
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    NSUInteger next = 0;
    for (NSUInteger place = places.firstIndex; place != NSNotFound; place = [places indexGreaterThanIndex:place]) {
        if (place == 0 || place - 1 >= before.count)
            continue;
        TSTeXRootSearchItem *item = before[place - 1];
        while (next < after.count && TSItemComesBefore(after[next], item))
            next++;
        for (NSUInteger candidate = next; candidate < after.count && !TSItemComesBefore(item, after[candidate]); candidate++)
            if ([TSTeXRootSearchModel isItem:item sameAsItem:after[candidate]]) {
                [rows addIndex:start + 1 + candidate];
                if (place == lastPlace)
                    *lastRow = (NSInteger)(start + 1 + candidate);
                break;
            }
    }
    return rows;
}

/// The rows chosen now, by what they show.
- (TSTeXRootChosenRows *)chosenRowsNow
{
    NSIndexSet *chosen = self.tableView.selectedRowIndexes;
    // All the items chosen (⌘A): all are chosen again. A single item is chosen again only as itself.
    BOOL allChosen = chosen.count > 1 && chosen.count == (NSUInteger)self.rowCount - self.files.count;
    NSArray<TSTeXRootSearchFileResult *> *oldFiles = self.files;
    // By the identifier of their file: its result before, and the rows chosen in it (1 + the position of an item).
    // When all the items are chosen, only the row chosen last is kept: all are chosen again.
    NSMutableDictionary<id, TSTeXRootSearchFileResult *> *chosenFiles = [NSMutableDictionary dictionary];
    NSMutableDictionary<id, NSMutableIndexSet *> *chosenRows = [NSMutableDictionary dictionary];
    id lastFile = nil;
    NSUInteger lastPlace = 0;
    NSInteger last = self.tableView.selectedRow;
    if (last >= 0 && last < self.rowCount) {
        NSUInteger index = [self fileIndexOfRow:last];
        lastFile = oldFiles[index].source.file.identifier;
        lastPlace = (NSUInteger)last - ((const NSUInteger *)self.starts.bytes)[index];
    }
    __block NSUInteger keptIndex = NSNotFound;
    __block NSMutableIndexSet *kept = nil;
    void (^keep)(NSUInteger, NSRange) = ^(NSUInteger index, NSRange places) {
        if (index != keptIndex) {
            keptIndex = index;
            id identifier = oldFiles[index].source.file.identifier;
            kept = identifier ? chosenRows[identifier] : nil;
            if (identifier && !kept) {
                kept = [NSMutableIndexSet indexSet];
                chosenRows[identifier] = kept;
                chosenFiles[identifier] = oldFiles[index];
            }
        }
        [kept addIndexesInRange:places];
    };
    if (allChosen) {
        if (lastFile)
            keep([self fileIndexOfRow:last], NSMakeRange(lastPlace, 1));
    } else {
        const NSUInteger *oldStarts = self.starts.bytes;
        __block NSUInteger index = 0;
        [chosen enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
            for (NSUInteger row = range.location; row < NSMaxRange(range);) {
                while (index + 1 < oldFiles.count && oldStarts[index + 1] <= row)
                    index++;
                NSUInteger end = MIN(NSMaxRange(range), oldStarts[index] + 1 + oldFiles[index].items.count);
                keep(index, NSMakeRange(row - oldStarts[index], end - row));
                row = end;
            }
        }];
    }
    return [[TSTeXRootChosenRows alloc] initWithFiles:chosenFiles places:chosenRows lastFile:lastFile lastPlace:lastPlace allChosen:allChosen];
}

- (void)reload
{
    NSArray<TSTeXRootSearchFileResult *> *files = self.model.results;
    BOOL sameFiles = files.count == self.files.count;
    for (NSUInteger i = 0; sameFiles && i < files.count; i++)
        sameFiles = [files[i].source.file.identifier isEqual:self.files[i].source.file.identifier];
    NSPoint origin = self.scrollView.contentView.bounds.origin;
    // The rows chosen are chosen again in the new list (reloadData forgets them), by what they show: the list is made
    // anew when a file opens or closes, as when one is chosen here (⌘Y, Return, Space and the arrows act on them).
    // Rows still being looked for (none chosen since) are looked for again in this list.
    TSTeXRootChosenRows *choice = self.pendingChoice ?: [self chosenRowsNow];
    self.pendingChoice = nil;
    NSDictionary<id, TSTeXRootSearchFileResult *> *chosenFiles = choice.files;
    NSDictionary<id, NSIndexSet *> *chosenRows = choice.places;
    id lastFile = choice.lastFile;
    NSUInteger lastPlace = choice.lastPlace;
    BOOL allChosen = choice.allChosen;
    NSArray<TSTeXRootSearchFileResult *> *oldFiles = self.files;
    self.files = files;
    self.starts.length = files.count * sizeof(NSUInteger);
    NSUInteger *starts = self.starts.mutableBytes;
    NSInteger row = 0;
    for (NSUInteger index = 0; index < files.count; index++) {
        starts[index] = (NSUInteger)row;
        row += 1 + (NSInteger)files[index].items.count;
    }
    self.rowCount = row;
    self.shownMode = self.model.mode;
    BOOL replacing = self.shownMode != TSTeXRootSearchModeFind;
    [self.tableView tableColumnWithIdentifier:@"check"].hidden = !replacing;
    [self.tableView tableColumnWithIdentifier:@"after"].hidden = !replacing;
    // A whole change shown or being made belongs to the list before.
    self.wholeRequest++;
    [self.wholePopover close];
    self.wholePopover = nil;
    [self fitColumns];
    [self.tableView reloadData];
    self.listNumber++;
    NSInteger lastRow = -1;
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    NSMutableArray<NSArray *> *searches = [NSMutableArray array];
    NSUInteger searched = 0;
    if (allChosen && self.rowCount > 0)
        [rows addIndexes:[self itemRowsIn:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)self.rowCount)]]];
    // Only the files with a row chosen are looked at, each once in the order of its items: the list may have 500,000
    // (spec §2.9).
    for (NSUInteger index = 0; chosenRows.count > 0 && index < files.count; index++) {
        id identifier = files[index].source.file.identifier;
        NSIndexSet *places = identifier ? chosenRows[identifier] : nil;
        if (!places)
            continue;
        NSArray<TSTeXRootSearchItem *> *before = chosenFiles[identifier].items, *after = files[index].items;
        BOOL lastIsHere = [identifier isEqual:lastFile];
        NSUInteger start = starts[index];
        if (before == after) {
            // The same items (the appearance changed, or the file was not searched again): the same places.
            [places enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
                [rows addIndexesInRange:NSMakeRange(start + range.location, range.length)];
            }];
            if (lastIsHere)
                lastRow = (NSInteger)(start + lastPlace);
            continue;
        }
        // The same text searched again for the same items: the same places, when the items chosen have the same
        // ranges, lines, columns, highlights and replacements (a match and a hunk of the same range are not the same).
        if (before.count == after.count && [chosenFiles[identifier].source.text isEqualToString:files[index].source.text]) {
            __block BOOL same = YES;
            [places enumerateIndexesUsingBlock:^(NSUInteger place, BOOL *stop) {
                if (place == 0)
                    return;
                TSTeXRootSearchItem *item = before[place - 1], *other = after[place - 1];
                NSString *replacement = item.replacement ?: @"", *otherReplacement = other.replacement ?: @"";
                same = NSEqualRanges(item.range, other.range) && item.lineNumber == other.lineNumber
                       && NSEqualRanges(item.beforeHighlight, other.beforeHighlight) && [replacement isEqualToString:otherReplacement];
                *stop = !same;
            }];
            if (same) {
                [places enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
                    [rows addIndexesInRange:NSMakeRange(start + range.location, range.length)];
                }];
                if (lastIsHere)
                    lastRow = (NSInteger)(start + lastPlace);
                continue;
            }
        }
        [searches addObject:@[before, after, places, @(start), @(lastIsHere ? lastPlace : 0)]];
        searched += places.count;
    }
    // Items looked for in files changed: here when they are few, otherwise on a background queue, and chosen then if
    // the list and the rows chosen are still those of now (spec §2.9: 500,000 items would stop the main thread).
    BOOL later = searched > TSChoosingAgainAtOnce;
    if (!later) {
        for (NSArray *search in searches)
            [rows addIndexes:TSRowsFound(search[0], search[1], search[2], [search[3] unsignedIntegerValue], [search[4] unsignedIntegerValue], &lastRow)];
    }
    // Set even when none is found, so that no row chosen before stays chosen.
    [self.tableView selectRowIndexes:[self itemRowsIn:rows] byExtendingSelection:NO];
    // The row chosen last is chosen last again: Return and ⌘Y act on it.
    if (lastRow >= 0 && [rows containsIndex:(NSUInteger)lastRow])
        [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)lastRow] byExtendingSelection:YES];
    if (later) {
        // Until they are found, the rows chosen are those of `choice`: a list made anew looks for them again.
        self.pendingChoice = choice;
        NSUInteger listNumber = self.listNumber, changes = self.selectionChanges;
        NSInteger lastNow = self.tableView.selectedRow;
        __weak typeof(self) weakSelf = self;
        // One after the other: rows looked for in a list are always found before those of a list made after it.
        static dispatch_queue_t queue;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            queue = dispatch_queue_create("TSTeXRootSearchResultsList.choosingAgain",
                                          dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        });
        dispatch_async(queue, ^{
            while (atomic_load(&TSChoosingAgainTestHold))
                usleep(5000);
            NSMutableIndexSet *found = [NSMutableIndexSet indexSet];
            NSInteger foundLast = -1;
            for (NSArray *search in searches)
                [found addIndexes:TSRowsFound(search[0], search[1], search[2], [search[3] unsignedIntegerValue], [search[4] unsignedIntegerValue], &foundLast)];
            dispatch_async(dispatch_get_main_queue(), ^{
                typeof(self) list = weakSelf;
                NSTableView *table = list.tableView;
                if (!list || list.listNumber != listNumber || list.selectionChanges != changes)
                    return; // listed anew (and looked for again), or other rows chosen since
                list.pendingChoice = nil;
                if (found.count > 0)
                    [table selectRowIndexes:found byExtendingSelection:YES];
                NSInteger last = foundLast >= 0 ? foundLast : lastNow;
                if (last >= 0)
                    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)last] byExtendingSelection:YES];
            });
        });
    }
    if (sameFiles)
        [self.scrollView.contentView scrollToPoint:origin];
    else
        [self.tableView scrollRowToVisible:0];
    [self.scrollView reflectScrolledClipView:self.scrollView.contentView];
    // The items listed before are let go of off the main thread, once this is done with them: there may be 500,000
    // (spec §2.9), made on a background queue too.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        (void)oldFiles.count;
        (void)chosenFiles.count;
    });
}

/// The index of the file whose heading is at or before `row`.
- (NSUInteger)fileIndexOfRow:(NSInteger)row
{
    const NSUInteger *starts = self.starts.bytes;
    NSUInteger low = 0, high = self.files.count;
    while (high - low > 1) {
        NSUInteger middle = (low + high) / 2;
        if (starts[middle] <= (NSUInteger)row)
            low = middle;
        else
            high = middle;
    }
    return low;
}

- (nullable id)objectAtRow:(NSInteger)row
{
    if (row < 0 || row >= self.rowCount || self.files.count == 0)
        return nil;
    NSUInteger index = [self fileIndexOfRow:row];
    NSUInteger start = ((const NSUInteger *)self.starts.bytes)[index];
    TSTeXRootSearchFileResult *file = self.files[index];
    return (NSUInteger)row == start ? file : file.items[(NSUInteger)row - start - 1];
}

- (nullable TSTeXRootSearchFileResult *)fileOfRow:(NSInteger)row
{
    if (row < 0 || row >= self.rowCount || self.files.count == 0)
        return nil;
    return self.files[[self fileIndexOfRow:row]];
}

- (NSInteger)rowOfItem:(TSTeXRootSearchItem *)item inFile:(TSTeXRootSearchFileResult *)file
{
    NSUInteger index = [self.files indexOfObjectIdenticalTo:file];
    if (index == NSNotFound)
        return -1;
    NSUInteger position = [file.items indexOfObjectIdenticalTo:item];
    return position == NSNotFound ? -1 : (NSInteger)(((const NSUInteger *)self.starts.bytes)[index] + 1 + position);
}

- (NSInteger)rowOfObject:(id)object
{
    NSUInteger index = [self.files indexOfObjectIdenticalTo:object];
    if (index != NSNotFound)
        return (NSInteger)((const NSUInteger *)self.starts.bytes)[index];
    for (TSTeXRootSearchFileResult *file in self.files) {
        NSInteger row = [self rowOfItem:object inFile:file];
        if (row >= 0)
            return row;
    }
    return -1;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return self.rowCount;
}

- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row
{
    return [[self objectAtRow:row] isKindOfClass:[TSTeXRootSearchFileResult class]];
}

/// The rows of the items, without the headings of the files.
- (NSIndexSet *)itemRowsIn:(NSIndexSet *)rows
{
    NSMutableIndexSet *items = [rows mutableCopy];
    const NSUInteger *starts = self.starts.bytes;
    for (NSUInteger index = 0; index < self.files.count; index++)
        [items removeIndex:starts[index]];
    return items;
}

/// Rows chosen by a click, a drag or the keys, as soon as they change: rows still being looked for are not chosen
/// after them. The list choosing rows again counts too, but before it keeps the count for the rows it looks for.
- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    [self rowsChosenChanged];
}

- (void)tableViewSelectionIsChanging:(NSNotification *)notification
{
    [self rowsChosenChanged];
}

- (void)rowsChosenChanged
{
    self.selectionChanges++;
    self.pendingChoice = nil;
}

/// A press on an item chooses it (or starts a drag from it) even when it is the row chosen already, and a press below
/// the rows chooses none even when none is chosen: nothing chosen changes, but rows still being looked for are not
/// chosen after it. A press on a heading chooses nothing.
- (void)rowPressed:(NSInteger)row
{
    if (row < 0 || [[self objectAtRow:row] isKindOfClass:[TSTeXRootSearchItem class]])
        [self rowsChosenChanged];
}

/// A file's heading is never chosen, by a click, the arrows, Shift, ⌘ or ⌘A: the arrows go from item to item, and a
/// click on a heading leaves the rows chosen as they are (a heading chosen would not show it, §341).
- (NSIndexSet *)tableView:(NSTableView *)tableView selectionIndexesForProposedSelection:(NSIndexSet *)proposed
{
    NSIndexSet *items = [self itemRowsIn:proposed];
    return items.count == 0 && proposed.count > 0 ? tableView.selectedRowIndexes : items;
}

#pragma mark Texts

/// About how many characters of the font a text column shows.
- (NSUInteger)shownColumns
{
    NSTableColumn *column = [self.tableView tableColumnWithIdentifier:@"before"];
    CGFloat advance = [@"0" sizeWithAttributes:@{NSFontAttributeName: self.font}].width;
    if (!column || advance <= 0)
        return NSUIntegerMax;
    return (NSUInteger)MAX(10, floor((column.width - 8) / advance) - 1);
}

/// The lines of an item as shown: the highlight on the match (or a thin mark for an empty one), the start of a
/// long line cut, and at most TSShownLines lines.
- (NSAttributedString *)displayText:(NSString *)text highlight:(NSRange)highlight color:(nullable NSColor *)color textColor:(NSColor *)textColor
{
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *base = @{NSFontAttributeName: self.font, NSForegroundColorAttributeName: textColor, NSParagraphStyleAttributeName: paragraph};
    NSMutableAttributedString *shown = [[NSMutableAttributedString alloc] initWithString:text attributes:base];
    if (NSMaxRange(highlight) > text.length) // never, as the items are made; kept inside the text all the same
        highlight = NSMakeRange(MIN(highlight.location, text.length), 0);
    if (color && highlight.length > 0) {
        NSColor *background = color;
        [shown addAttribute:NSBackgroundColorAttributeName value:background range:highlight];
    }
    NSUInteger lineStart = 0;
    [text getLineStart:&lineStart end:NULL contentsEnd:NULL forRange:NSMakeRange(highlight.location, 0)];
    NSUInteger mark = highlight.location;
    if (color && highlight.length == 0) {
        NSColor *markColor = color;
        NSDictionary *markAttributes = @{NSFontAttributeName: self.font, NSForegroundColorAttributeName: [markColor colorWithAlphaComponent:1],
                                         NSParagraphStyleAttributeName: paragraph};
        [shown insertAttributedString:[[NSAttributedString alloc] initWithString:@"▏" attributes:markAttributes] atIndex:mark];
    }
    // A match that would end past the column's width: the start of its line is cut, so that the match shows.
    NSUInteger columns = [self shownColumns];
    NSUInteger lineEnd = 0, contentsEnd = 0;
    [text getLineStart:NULL end:&lineEnd contentsEnd:&contentsEnd forRange:NSMakeRange(highlight.location, 0)];
    NSUInteger matchEnd = MIN(NSMaxRange(highlight) + (highlight.length == 0 ? 1 : 0), contentsEnd);
    if (matchEnd > lineStart + columns && highlight.location - lineStart > TSLeadKept + 1) {
        NSRange cut = NSMakeRange(lineStart, highlight.location - lineStart - TSLeadKept);
        cut = [text rangeOfComposedCharacterSequencesForRange:cut];
        cut.length = MIN(cut.length, highlight.location - lineStart);
        [shown replaceCharactersInRange:cut withAttributedString:[[NSAttributedString alloc] initWithString:@"…" attributes:base]];
    }
    NSString *string = shown.string;
    NSUInteger end = 0, lines = 0;
    while (end < string.length && lines < TSShownLines) {
        NSUInteger next = 0;
        [string getLineStart:NULL end:&next contentsEnd:NULL forRange:NSMakeRange(end, 0)];
        end = next;
        lines++;
    }
    // The lines past the 20th are cut, and the last line says how many more there are (the whole change: ⌘Y); one
    // line more fits where its count would go, so 21 lines are shown whole.
    NSUInteger more = 0;
    for (NSUInteger location = end; location < string.length; more++) {
        NSUInteger next = 0;
        [string getLineStart:NULL end:&next contentsEnd:NULL forRange:NSMakeRange(location, 0)];
        location = next;
    }
    if (more >= 2) {
        [shown deleteCharactersInRange:NSMakeRange(end, string.length - end)];
        NSString *rest = [NSString stringWithFormat:TSLocalized(@"TeXRootSearch.MoreLines", @"⋯ %lu more lines"), (unsigned long)more];
        NSMutableDictionary *restAttributes = [base mutableCopy];
        restAttributes[NSForegroundColorAttributeName] = NSColor.secondaryLabelColor;
        [shown appendAttributedString:[[NSAttributedString alloc] initWithString:rest attributes:restAttributes]];
    }
    return shown;
}

- (nullable NSAttributedString *)shownTextOfItem:(TSTeXRootSearchItem *)item inFile:(TSTeXRootSearchFileResult *)file after:(BOOL)after
{
    BOOL replacing = self.model.mode != TSTeXRootSearchModeFind;
    BOOL replaceable = replacing && file.searchOnlyReason == TSTeXRootSearchOnlyReasonNone;
    BOOL on = replaceable && [self.model isItemIncluded:item inFile:file];
    NSColor *muted = NSColor.secondaryLabelColor;
    if (!after) {
        NSColor *color = !replacing ? [NSColor.systemYellowColor colorWithAlphaComponent:0.45]
                       : on ? [NSColor.systemRedColor colorWithAlphaComponent:0.25] : nil;
        return [self displayText:item.beforeText highlight:item.beforeHighlight color:color textColor:replaceable && !on ? muted : NSColor.labelColor];
    }
    if (!replacing || !replaceable)
        return nil;
    if (!on) // what stays: the lines as they are
        return [self displayText:item.beforeText highlight:item.beforeHighlight color:nil textColor:muted];
    return [self displayText:item.afterText ?: @"" highlight:item.afterHighlight color:[NSColor.systemGreenColor colorWithAlphaComponent:0.3]
                   textColor:NSColor.labelColor];
}

/// The line numbers of the lines an item shows, one under the other.
- (NSString *)lineNumbersOfItem:(TSTeXRootSearchItem *)item
{
    // As many as the lines shown: all of 21, otherwise 20 at most (the 21st line then says how many more).
    NSUInteger lines = 0, location = 0, length = item.beforeText.length;
    while (location < length && lines <= TSShownLines + 1) {
        NSUInteger next = 0;
        [item.beforeText getLineStart:NULL end:&next contentsEnd:NULL forRange:NSMakeRange(location, 0)];
        location = next;
        lines++;
    }
    lines = MAX((NSUInteger)1, lines > TSShownLines + 1 ? TSShownLines : lines);
    NSMutableArray<NSString *> *numbers = [NSMutableArray array];
    for (NSUInteger k = 0; k < lines; k++)
        [numbers addObject:[NSString stringWithFormat:@"%lu", (unsigned long)(item.lineNumber + k)]];
    return [numbers componentsJoinedByString:@"\n"];
}

#pragma mark Views

- (NSTextField *)labelInView:(NSTableCellView *)cell
{
    if (!cell.textField) {
        NSTextField *label = [NSTextField labelWithString:@""];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.maximumNumberOfLines = 0;
        label.cell.wraps = NO;
        label.cell.truncatesLastVisibleLine = YES;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        [cell addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
            [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
            [label.topAnchor constraintEqualToAnchor:cell.topAnchor constant:3],
        ]];
        cell.textField = label;
    }
    return cell.textField;
}

- (NSTableCellView *)cellWithIdentifier:(NSString *)identifier
{
    NSTableCellView *cell = [self.tableView makeViewWithIdentifier:identifier owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        cell.identifier = identifier;
    }
    return cell;
}

- (nullable NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(nullable NSTableColumn *)tableColumn row:(NSInteger)row
{
    id object = [self objectAtRow:row];
    TSTeXRootSearchFileResult *file = [self fileOfRow:row];
    if (!object || !file)
        return nil;
    if (object == file) {
        if (tableColumn) // a group row is one cell, across the columns
            return nil;
        NSTableCellView *cell = [self cellWithIdentifier:@"file"];
        NSTextField *label = [self labelInView:cell];
        NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:file.source.file.relativePath
                                                                                  attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold]}];
        NSString *count = [NSString stringWithFormat:@"  %lu", (unsigned long)file.items.count];
        if (file.truncated)
            count = [count stringByAppendingString:@"+"];
        [title appendAttributedString:[[NSAttributedString alloc] initWithString:count attributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:NSFont.smallSystemFontSize], NSForegroundColorAttributeName: NSColor.secondaryLabelColor}]];
        BOOL searchOnly = self.model.mode != TSTeXRootSearchModeFind && file.searchOnlyReason != TSTeXRootSearchOnlyReasonNone;
        if (searchOnly)
            [title appendAttributedString:[[NSAttributedString alloc] initWithString:@"  ⊘" attributes:@{
                NSFontAttributeName: [NSFont systemFontOfSize:NSFont.smallSystemFontSize], NSForegroundColorAttributeName: NSColor.secondaryLabelColor}]];
        label.attributedStringValue = title;
        label.toolTip = searchOnly ? TSTeXRootSearchOnlyReasonText(file.searchOnlyReason) : file.source.file.url.path;
        return cell;
    }
    TSTeXRootSearchItem *entry = object;
    NSString *column = tableColumn.identifier;
    if ([column isEqualToString:@"check"]) {
        if (file.searchOnlyReason != TSTeXRootSearchOnlyReasonNone) {
            NSTableCellView *cell = [self cellWithIdentifier:@"searchOnly"];
            NSTextField *label = [self labelInView:cell];
            label.stringValue = @"⊘";
            label.textColor = NSColor.secondaryLabelColor;
            label.toolTip = TSTeXRootSearchOnlyReasonText(file.searchOnlyReason);
            label.accessibilityLabel = label.toolTip;
            return cell;
        }
        TSTeXRootSearchCheckButton *box = [tableView makeViewWithIdentifier:@"checkBox" owner:self];
        if (!box) {
            box = [TSTeXRootSearchCheckButton checkboxWithTitle:@"" target:self action:@selector(checkBoxClicked:)];
            box.identifier = @"checkBox";
            box.controlSize = NSControlSizeSmall;
        }
        box.file = file;
        box.item = entry;
        box.state = [self.model isItemIncluded:entry inFile:file] ? NSControlStateValueOn : NSControlStateValueOff;
        box.accessibilityLabel = TSLocalized(@"TeXRootSearch.AX.Replace", @"Replace");
        return box;
    }
    NSTableCellView *cell = [self cellWithIdentifier:column];
    NSTextField *label = [self labelInView:cell];
    label.toolTip = nil;
    if ([column isEqualToString:@"line"]) {
        label.font = [NSFont monospacedDigitSystemFontOfSize:self.font.pointSize - 1 weight:NSFontWeightRegular];
        label.textColor = NSColor.secondaryLabelColor;
        label.alignment = NSTextAlignmentRight;
        label.stringValue = [self lineNumbersOfItem:entry];
        return cell;
    }
    NSAttributedString *text = [self shownTextOfItem:entry inFile:file after:[column isEqualToString:@"after"]];
    label.attributedStringValue = text ?: [NSAttributedString new];
    return cell;
}

/// The height of an item's row comes from the lines worked out with the search: nothing is measured here.
- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row
{
    if (row < 0 || row >= self.rowCount || self.files.count == 0)
        return 20;
    NSUInteger index = [self fileIndexOfRow:row];
    NSUInteger start = ((const NSUInteger *)self.starts.bytes)[index];
    if ((NSUInteger)row == start)
        return 22;
    CGFloat line = ceil(self.font.ascender - self.font.descender + self.font.leading) + 1;
    NSUInteger lines = [self.model shownLinesOfItemAtIndex:(NSUInteger)row - start - 1 inFile:self.files[index]];
    return MAX(20, line * (CGFloat)lines + 6);
}

- (nullable NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row
{
    TSTeXRootSearchRowView *view = [TSTeXRootSearchRowView new];
    view.spokenLabel = [self accessibilityLabelOfRow:row];
    return view;
}

- (NSString *)accessibilityLabelOfRow:(NSInteger)row
{
    id object = [self objectAtRow:row];
    TSTeXRootSearchFileResult *file = [self fileOfRow:row];
    if (!object || !file)
        return @"";
    if (object == file) {
        NSString *label = [NSString stringWithFormat:TSLocalized(@"TeXRootSearch.AX.File", @"%1$@, items: %2$lu"), file.source.file.relativePath, (unsigned long)file.items.count];
        if (self.model.mode != TSTeXRootSearchModeFind && file.searchOnlyReason != TSTeXRootSearchOnlyReasonNone)
            label = [NSString stringWithFormat:@"%@, %@", label, TSTeXRootSearchOnlyReasonText(file.searchOnlyReason)];
        return label;
    }
    TSTeXRootSearchItem *entry = object;
    NSString *before = [[self shownTextOfItem:entry inFile:file after:NO].string stringByReplacingOccurrencesOfString:@"\u258F" withString:@""] ?: @"";
    if (self.model.mode == TSTeXRootSearchModeFind || file.searchOnlyReason != TSTeXRootSearchOnlyReasonNone)
        return [NSString stringWithFormat:TSLocalized(@"TeXRootSearch.AX.FindRow", @"Line %1$lu: %2$@"), (unsigned long)entry.lineNumber, before];
    NSString *after = [[self shownTextOfItem:entry inFile:file after:YES].string stringByReplacingOccurrencesOfString:@"\u258F" withString:@""] ?: @"";
    NSString *state = [self.model isItemIncluded:entry inFile:file] ? TSLocalized(@"TeXRootSearch.AX.On", @"replaced")
                                                                    : TSLocalized(@"TeXRootSearch.AX.Off", @"not replaced");
    return [NSString stringWithFormat:TSLocalized(@"TeXRootSearch.AX.ReplaceRow", @"Line %1$lu: %2$@, after: %3$@, %4$@"),
            (unsigned long)entry.lineNumber, before, after, state];
}

#pragma mark Actions

- (void)refreshRows:(NSIndexSet *)rows
{
    if (rows.count == 0)
        return;
    [self.tableView reloadDataForRowIndexes:rows columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)self.tableView.numberOfColumns)]];
    [rows enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        TSTeXRootSearchRowView *view = (TSTeXRootSearchRowView *)[self.tableView rowViewAtRow:(NSInteger)row makeIfNecessary:NO];
        if ([view isKindOfClass:[TSTeXRootSearchRowView class]])
            view.spokenLabel = [self accessibilityLabelOfRow:(NSInteger)row];
    }];
}

- (void)checkBoxClicked:(TSTeXRootSearchCheckButton *)sender
{
    TSTeXRootSearchItem *item = sender.item;
    TSTeXRootSearchFileResult *file = sender.file;
    if (!item || !file)
        return;
    [self.model setItems:@[item] inFile:file included:sender.state == NSControlStateValueOn];
    NSInteger row = [self rowOfItem:item inFile:file];
    if (row >= 0)
        [self refreshRows:[NSIndexSet indexSetWithIndex:(NSUInteger)row]];
}

/// Space: the selected items go off when all are on, on otherwise.
- (void)toggleSelectedItems
{
    if (self.model.mode == TSTeXRootSearchModeFind)
        return;
    NSMapTable<TSTeXRootSearchFileResult *, NSMutableArray<TSTeXRootSearchItem *> *> *byFile = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableIndexSet *changed = [NSMutableIndexSet indexSet];
    BOOL allOn = YES;
    NSIndexSet *rows = self.tableView.selectedRowIndexes;
    for (NSUInteger row = rows.firstIndex; row != NSNotFound; row = [rows indexGreaterThanIndex:row]) {
        id object = [self objectAtRow:(NSInteger)row];
        TSTeXRootSearchFileResult *file = [self fileOfRow:(NSInteger)row];
        if (!file || file.searchOnlyReason != TSTeXRootSearchOnlyReasonNone)
            continue;
        if (![object isKindOfClass:[TSTeXRootSearchItem class]])
            continue;
        NSMutableArray<TSTeXRootSearchItem *> *list = [byFile objectForKey:file] ?: [NSMutableArray array];
        [byFile setObject:list forKey:file];
        [list addObject:object];
        [changed addIndex:row];
        if (![self.model isItemIncluded:object inFile:file])
            allOn = NO;
    }
    for (TSTeXRootSearchFileResult *file in byFile) {
        NSArray<TSTeXRootSearchItem *> *items = [byFile objectForKey:file];
        if (items)
            [self.model setItems:items inFile:file included:!allOn];
    }
    NSRange visible = [self.tableView rowsInRect:self.tableView.visibleRect];
    NSMutableIndexSet *shown = [NSMutableIndexSet indexSet];
    [changed enumerateIndexesInRange:visible options:0 usingBlock:^(NSUInteger row, BOOL *stop) { [shown addIndex:row]; }];
    [self refreshRows:shown];
}

- (void)showClickedItem:(BOOL)front selected:(BOOL)selected
{
    NSInteger row = selected ? self.tableView.selectedRow : self.tableView.clickedRow;
    id object = [self objectAtRow:row];
    TSTeXRootSearchFileResult *file = [self fileOfRow:row];
    if (![object isKindOfClass:[TSTeXRootSearchItem class]] || !file || !self.showItemHandler)
        return;
    self.showItemHandler(file, object, front);
}

#pragma mark The whole change

/// Every line of a text with its marks (the thin mark of an empty one at its place), nothing cut. Pure: built on a
/// background queue, as the whole change of a long item can have many thousands of lines (spec §2.9).
static NSAttributedString *TSWholeText(TSTeXRootWholeChangePart *part, NSFont *font)
{
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    paragraph.lineBreakMode = NSLineBreakByClipping;
    NSString *text = part.text;
    NSDictionary *base = @{NSFontAttributeName: font, NSForegroundColorAttributeName: part.textColor, NSParagraphStyleAttributeName: paragraph};
    NSMutableAttributedString *whole = [[NSMutableAttributedString alloc] initWithString:text attributes:base];
    // From the end, so that a thin mark put in leaves the places of the marks before it as they are.
    for (TSTeXRootWholeChangeMark *mark in part.marks.reverseObjectEnumerator) {
        NSRange range = mark.range;
        if (NSMaxRange(range) > text.length)
            range = NSMakeRange(MIN(range.location, text.length), 0);
        NSColor *color = mark.color;
        if (range.length > 0) {
            if (color)
                [whole addAttribute:NSBackgroundColorAttributeName value:color range:range];
            if (mark.kept)
                [whole addAttributes:@{NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
                                       NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle | NSUnderlinePatternDot),
                                       NSUnderlineColorAttributeName: NSColor.secondaryLabelColor} range:range];
        } else if (color || mark.kept) {
            NSColor *markColor = color ? [color colorWithAlphaComponent:1] : NSColor.secondaryLabelColor;
            [whole insertAttributedString:[[NSAttributedString alloc] initWithString:@"\u258F" attributes:@{
                NSFontAttributeName: font, NSForegroundColorAttributeName: markColor, NSParagraphStyleAttributeName: paragraph}]
                                  atIndex:range.location];
        }
    }
    return whole;
}

/// Which items Replace All would replace, taken on the main thread when the whole change is asked for: those on in a
/// file that can be replaced in, in the replacing modes; nil otherwise.
typedef BOOL (^TSWholeChangeInclusion)(TSTeXRootSearchItem *item, TSTeXRootSearchFileResult *file);

/// What the whole change of an item shows. Pure: made on a background queue, as the lines of an item can hold many
/// thousands of matches. Replacing (one find string), the whole lines the item is in: before, every match in them,
/// those on marked as the rows mark them and those off dimmed; after, the lines as Replace All leaves them, what the
/// matches on put in marked and the matches off dimmed. Otherwise the item's own text and highlight, as its row shows
/// them.
static NSArray<TSTeXRootWholeChangePart *> *TSWholeChangeParts(TSTeXRootSearchItem *item, TSTeXRootSearchFileResult *file,
                                                              TSTeXRootSearchMode mode, TSWholeChangeInclusion _Nullable isIncluded)
{
    BOOL replacing = mode != TSTeXRootSearchModeFind;
    NSColor *removed = [NSColor.systemRedColor colorWithAlphaComponent:0.25], *added = [NSColor.systemGreenColor colorWithAlphaComponent:0.3];
    NSUInteger index = [file.items indexOfObjectIdenticalTo:item];
    if (isIncluded && mode == TSTeXRootSearchModeReplace && index != NSNotFound) {
        TSTeXRootSearchLines *lines = [file linesAroundItemAtIndex:index replacing:^BOOL(TSTeXRootSearchItem *each) {
            return isIncluded(each, file);
        }];
        NSMutableArray<TSTeXRootWholeChangeMark *> *beforeMarks = [NSMutableArray array], *afterMarks = [NSMutableArray array];
        for (NSUInteger k = 0; k < lines.itemIndexes.length; k++) {
            BOOL on = [lines.replacedIndexes containsIndex:lines.itemIndexes.location + k];
            [beforeMarks addObject:[[TSTeXRootWholeChangeMark alloc] initWithRange:lines.beforeRanges[k].rangeValue color:on ? removed : nil kept:!on]];
            [afterMarks addObject:[[TSTeXRootWholeChangeMark alloc] initWithRange:lines.afterRanges[k].rangeValue color:on ? added : nil kept:!on]];
        }
        return @[[[TSTeXRootWholeChangePart alloc] initAfter:NO text:lines.beforeText marks:beforeMarks textColor:NSColor.labelColor],
                 [[TSTeXRootWholeChangePart alloc] initAfter:YES text:lines.afterText marks:afterMarks textColor:NSColor.labelColor]];
    }
    BOOL replaceable = isIncluded != nil;
    BOOL on = isIncluded && isIncluded(item, file);
    NSColor *muted = NSColor.secondaryLabelColor;
    NSMutableArray<TSTeXRootWholeChangePart *> *parts = [NSMutableArray array];
    NSColor *beforeColor = !replacing ? [NSColor.systemYellowColor colorWithAlphaComponent:0.45] : on ? removed : nil;
    NSArray<TSTeXRootWholeChangeMark *> *beforeMarks = @[[[TSTeXRootWholeChangeMark alloc] initWithRange:item.beforeHighlight color:beforeColor kept:NO]];
    [parts addObject:[[TSTeXRootWholeChangePart alloc] initAfter:NO text:item.beforeText marks:beforeMarks
                                                       textColor:replaceable && !on ? muted : NSColor.labelColor]];
    if (replaceable) {
        if (on)
            [parts addObject:[[TSTeXRootWholeChangePart alloc] initAfter:YES text:item.afterText ?: @""
                                                                   marks:@[[[TSTeXRootWholeChangeMark alloc] initWithRange:item.afterHighlight color:added kept:NO]]
                                                               textColor:NSColor.labelColor]];
        else
            [parts addObject:[[TSTeXRootWholeChangePart alloc] initAfter:YES text:item.beforeText
                                                                   marks:@[[[TSTeXRootWholeChangeMark alloc] initWithRange:item.beforeHighlight color:nil kept:NO]]
                                                               textColor:muted]];
    }
    return parts;
}

/// What Replace All would replace in `file`, as it is now: nil in find mode and in a file that can only be searched.
- (nullable TSWholeChangeInclusion)wholeChangeInclusionForFile:(TSTeXRootSearchFileResult *)file
{
    if (self.model.mode == TSTeXRootSearchModeFind || file.searchOnlyReason != TSTeXRootSearchOnlyReasonNone)
        return nil;
    return [self.model inclusionSnapshot];
}

/// Two scrolling texts, laid out only where they are seen (non-contiguous layout), so that showing even a very long
/// change takes little time on the main thread.
- (NSViewController *)wholeChangeViewControllerWithTexts:(NSArray<NSArray *> *)texts
{
    NSMutableArray<NSView *> *columns = [NSMutableArray array];
    for (NSArray *pair in texts) {
        BOOL after = [pair[0] boolValue];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 320, 360)];
        scroll.hasVerticalScroller = YES;
        scroll.hasHorizontalScroller = YES;
        scroll.borderType = NSBezelBorder;
        NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 320, 360)];
        view.layoutManager.allowsNonContiguousLayout = YES;
        view.editable = NO;
        view.selectable = YES;
        view.horizontallyResizable = YES;
        view.textContainer.widthTracksTextView = NO;
        view.textContainer.containerSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
        view.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
        view.autoresizingMask = NSViewWidthSizable;
        [view.textStorage setAttributedString:pair[1]];
        view.accessibilityLabel = after ? TSLocalized(@"TeXRootSearch.After", @"After") : TSLocalized(@"TeXRootSearch.Before", @"Before");
        scroll.documentView = view;
        scroll.translatesAutoresizingMaskIntoConstraints = NO;
        [scroll.widthAnchor constraintEqualToConstant:320].active = YES;
        [scroll.heightAnchor constraintEqualToConstant:360].active = YES;
        [columns addObject:scroll];
    }
    NSStackView *stack = [NSStackView stackViewWithViews:columns];
    stack.spacing = 8;
    stack.edgeInsets = NSEdgeInsetsMake(10, 10, 10, 10);
    NSSize size = NSMakeSize(10 + 320 * (CGFloat)columns.count + 8 * (CGFloat)(MAX(columns.count, (NSUInteger)1) - 1) + 10, 10 + 360 + 10);
    NSViewController *controller = [NSViewController new];
    controller.preferredContentSize = size;
    [stack setFrameSize:size];
    controller.view = stack;
    return controller;
}

- (void)makeWholeChangeViewControllerForRow:(NSInteger)row completion:(void (^)(NSViewController *_Nullable controller))completion
{
    id object = [self objectAtRow:row];
    TSTeXRootSearchFileResult *file = [self fileOfRow:row];
    if (![object isKindOfClass:[TSTeXRootSearchItem class]] || !file) {
        completion(nil);
        return;
    }
    TSTeXRootSearchItem *item = object;
    TSTeXRootSearchMode mode = self.model.mode;
    TSWholeChangeInclusion isIncluded = [self wholeChangeInclusionForFile:file];
    NSFont *font = self.font;
    NSTimeInterval delay = TSWholeChangeTestDelay;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (delay > 0)
            usleep((useconds_t)(delay * 1000000));
        NSMutableArray<NSArray *> *texts = [NSMutableArray array];
        for (TSTeXRootWholeChangePart *part in TSWholeChangeParts(item, file, mode, isIncluded))
            [texts addObject:@[@(part.after), TSWholeText(part, font)]];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(weakSelf ? [weakSelf wholeChangeViewControllerWithTexts:texts] : nil);
        });
    });
}

- (nullable NSViewController *)wholeChangeViewControllerForRow:(NSInteger)row
{
    id object = [self objectAtRow:row];
    TSTeXRootSearchFileResult *file = [self fileOfRow:row];
    if (![object isKindOfClass:[TSTeXRootSearchItem class]] || !file)
        return nil;
    NSMutableArray<NSArray *> *texts = [NSMutableArray array];
    for (TSTeXRootWholeChangePart *part in TSWholeChangeParts(object, file, self.model.mode, [self wholeChangeInclusionForFile:file]))
        [texts addObject:@[@(part.after), TSWholeText(part, self.font)]];
    return [self wholeChangeViewControllerWithTexts:texts];
}

+ (BOOL)testHoldChoosingAgain { return atomic_load(&TSChoosingAgainTestHold); }
+ (void)setTestHoldChoosingAgain:(BOOL)hold { atomic_store(&TSChoosingAgainTestHold, hold); }
+ (NSTimeInterval)testDelayBeforeWholeChange { return TSWholeChangeTestDelay; }
+ (void)setTestDelayBeforeWholeChange:(NSTimeInterval)delay { TSWholeChangeTestDelay = delay; }

/// The whole change shown belongs to the list it was asked from: a new list, or any change of what Replace All would
/// do (the generation), closes it, and one still being made is not shown (Codex 3b F6).
- (void)modelDidChange
{
    if (self.model.generation != self.wholeGeneration) {
        self.wholeRequest++;
        [self.wholePopover close];
        self.wholePopover = nil;
    }
}

- (void)showWholeChangeOfRow:(NSInteger)row
{
    NSUInteger request = ++self.wholeRequest;
    NSUInteger generation = self.model.generation;
    id item = [self objectAtRow:row];
    self.wholeGeneration = generation;
    __weak typeof(self) weakSelf = self;
    [self makeWholeChangeViewControllerForRow:row completion:^(NSViewController *controller) {
        typeof(self) list = weakSelf;
        if (!list || list.wholeRequest != request || list.model.generation != generation || [list objectAtRow:row] != item)
            return; // asked again, or the list is no longer the one it was asked from
        if (!controller) {
            NSBeep();
            return;
        }
        if (list.wholeChangeShowHandler) {
            list.wholeChangeShowHandler(controller, row);
            return;
        }
        [list.wholePopover close];
        list.wholePopover = [NSPopover new];
        list.wholePopover.behavior = NSPopoverBehaviorTransient;
        list.wholePopover.contentViewController = controller;
        list.wholePopover.contentSize = controller.preferredContentSize;
        if (list.tableView.window.isVisible && row < list.tableView.numberOfRows)
            [list.wholePopover showRelativeToRect:[list.tableView rectOfRow:row] ofView:list.tableView preferredEdge:NSRectEdgeMaxY];
    }];
}

- (void)showWholeChange:(id)sender
{
    NSInteger row = self.tableView.clickedRow >= 0 ? self.tableView.clickedRow : self.tableView.selectedRow;
    [self showWholeChangeOfRow:row];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(showWholeChange:)) {
        NSInteger row = self.tableView.clickedRow >= 0 ? self.tableView.clickedRow : self.tableView.selectedRow;
        return [[self objectAtRow:row] isKindOfClass:[TSTeXRootSearchItem class]];
    }
    return YES;
}

- (void)rowClicked:(id)sender { [self showClickedItem:NO selected:NO]; }
- (void)rowDoubleClicked:(id)sender { [self showClickedItem:YES selected:NO]; }

@end
