// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSDroppedFileListController.h"
#import "TSTableColumns.h"
#import "TSKeyBindingsController.h"
#import "TSListBottomBar.h"
#import "TSPlaceholderToken.h"

static NSPasteboardType const TSDroppedFileRowType = @"org.texshop.dropped-file-row";
static NSString *const TSDroppedFileExtensionsColumn = @"extensions";
static NSString *const TSDroppedFileInsertionColumn = @"insertion";
// Rows the list shows: those that come with TeXShop and one more.
static const NSInteger TSDroppedFileVisibleRows = 7;

@interface TSDroppedFileTableView : NSTableView
@property (weak) TSDroppedFileListController *list;
@end

@interface TSDroppedFileListController () <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate, NSMenuItemValidation>
@property (strong) NSUserDefaults *defaults;
// The rows as shown; a new row has no extension until one is typed, and is not saved before.
@property (strong) NSMutableArray<TSDroppedFileInsertion *> *mutableRows;
@property (strong, readwrite) NSTableView *tableView;
@property (strong, readwrite) NSPopUpButton *insertButton;
@property (strong, readwrite) NSButton *symbolsButton;
@property (strong) TSListBottomBar *listBar;
@property (strong, nullable) NSPopover *symbolsPopover;
// While the question about moving extensions waits for an answer, nothing else changes the rows.
@property BOOL asking;
@end

@implementation TSDroppedFileTableView
- (void)keyDown:(NSEvent *)event
{
    NSString *characters = event.charactersIgnoringModifiers;
    unichar c = characters.length ? [characters characterAtIndex:0] : 0;
    BOOL plain = (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl)) == 0;
    if (plain && (c == NSDeleteCharacter || c == NSBackspaceCharacter || c == NSDeleteFunctionKey) && self.selectedRowIndexes.count) {
        [self.list delete:self];
        return;
    }
    if (plain && (c == NSCarriageReturnCharacter || c == NSEnterCharacter) && self.selectedRowIndexes.count == 1) {
        // The row of other files has only its text to edit.
        BOOL other = self.list.rows[(NSUInteger)self.selectedRow].isOther;
        [self editColumn:other ? 1 : 0 row:self.selectedRow withEvent:nil select:YES];
        return;
    }
    [super keyDown:event];
}
@end

static NSFont *TSDroppedFileExtensionsFont(void) { return [NSFont systemFontOfSize:NSFont.systemFontSize]; }

@implementation TSDroppedFileListController

+ (NSArray<NSString *> *)symbols
{
    return [TSDroppedFileSlotSymbols() arrayByAddingObjectsFromArray:TSDroppedFilePlaceholderSymbols()];
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults
{
    self = [super initWithNibName:nil bundle:nil];
    if (self == nil) return nil;
    _defaults = defaults;
    _mutableRows = [TSDroppedFileInsertionsInDefaults(defaults) mutableCopy];
    return self;
}

- (NSArray<TSDroppedFileInsertion *> *)rows { return [self.mutableRows copy]; }
- (NSButton *)addButton { [self view]; return self.listBar.addButton; }
- (NSButton *)removeButton { [self view]; return self.listBar.removeButton; }

- (void)loadView
{
    // Settings takes the outer view without its constraints and pins the body again; the body keeps its own layout.
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 220)];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *body = [[NSView alloc] initWithFrame:view.bounds];
    body.translatesAutoresizingMaskIntoConstraints = NO;
    body.identifier = @"droppedfiles.body";
    [view addSubview:body];

    TSDroppedFileTableView *table = [TSDroppedFileTableView new];
    table.list = self;
    // The same list as the key bindings: no border, rows inset in the card, and striped rows.
    table.style = NSTableViewStyleInset;
    table.usesAlternatingRowBackgroundColors = YES;
    table.rowHeight = 24;
    table.intercellSpacing = NSMakeSize(0, 0);
    table.gridStyleMask = NSTableViewGridNone;
    table.allowsMultipleSelection = YES;
    // Only the column of the text follows the width of the list.
    table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    table.accessibilityLabel = NSLocalizedString(@"Dropping Files", @"Dropped file list");
    table.identifier = @"droppedfiles.table";
    NSTableColumn *extensions = [[NSTableColumn alloc] initWithIdentifier:TSDroppedFileExtensionsColumn];
    extensions.title = NSLocalizedString(@"Extensions", @"Dropped file column: the extensions of the files a row is for");
    // Wide enough for the extensions of every default row, so that none is cut at first.
    CGFloat widest = ceil(extensions.headerCell.cellSize.width) + 16;
    id registered = [self.defaults volatileDomainForName:NSRegistrationDomain][TSDroppedFileInsertionsKey];
    for (TSDroppedFileInsertion *row in TSDroppedFileInsertionsFromPropertyList(registered))
        if (!row.isOther) widest = MAX(widest, ceil([row.extensionsText sizeWithAttributes:@{NSFontAttributeName: TSDroppedFileExtensionsFont()}].width) + 2 * 6 + 8);
    extensions.width = MIN(MAX(170, widest), 320); extensions.minWidth = 80; extensions.maxWidth = 320;
    extensions.resizingMask = NSTableColumnUserResizingMask;
    NSTableColumn *insertion = [[NSTableColumn alloc] initWithIdentifier:TSDroppedFileInsertionColumn];
    insertion.title = NSLocalizedString(@"Inserted Text", @"Dropped file column: what a dropped file inserts");
    // The inset rows take 16 points on each side; the list starts narrow enough for the narrowest Settings window,
    // and this column grows with the list.
    insertion.width = 180; insertion.minWidth = 120;
    [table addTableColumn:extensions];
    [table addTableColumn:insertion];
    table.dataSource = self;
    table.delegate = self;
    [table registerForDraggedTypes:@[TSDroppedFileRowType]];
    [table setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
    self.tableView = table;

    NSScrollView *scroll = [NSScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.documentView = table;
    TSKeepTableColumns(table, @"SettingsDroppedFiles");
    scroll.identifier = @"droppedfiles.list";

    // +, -, Insert and the symbols help in the bar at the bottom of the list, in a rounded frame, as the key bindings.
    TSListBottomBar *bar = [[TSListBottomBar alloc] initWithTarget:self
        addAction:@selector(add:) addToolTip:NSLocalizedString(@"Add", @"Add a row of the dropped file list")
        removeAction:@selector(delete:) removeToolTip:NSLocalizedString(@"Delete", @"Delete the selected rows of the dropped file list")
        actionsToolTip:@""];
    [bar.actionsButton removeFromSuperview];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.addButton.identifier = @"droppedfiles.add";
    bar.removeButton.identifier = @"droppedfiles.remove";
    self.listBar = bar;

    NSPopUpButton *insert = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    insert.translatesAutoresizingMaskIntoConstraints = NO;
    insert.bordered = NO;
    insert.identifier = @"droppedfiles.insert";
    [insert addItemWithTitle:NSLocalizedString(@"Insert", @"Key binding Insert menu")];
    // The slots of the dropped file first, then the items of Insert of the key bindings.
    TSAddDroppedFileInsertItems(insert.menu, self, @selector(insertSymbol:));
    insert.menu.delegate = self;
    self.insertButton = insert;

    NSButton *help = [NSButton buttonWithTitle:@"" target:self action:@selector(showSymbols:)];
    help.translatesAutoresizingMaskIntoConstraints = NO;
    help.bezelStyle = NSBezelStyleHelpButton;
    help.controlSize = NSControlSizeSmall;
    help.identifier = @"droppedfiles.symbols";
    help.accessibilityLabel = NSLocalizedString(@"Symbols", @"Key binding symbols help button");
    help.toolTip = help.accessibilityLabel;
    self.symbolsButton = help;

    table.backgroundColor = NSColor.clearColor;
    TSListFrameView *frame = [TSListFrameView new];
    frame.translatesAutoresizingMaskIntoConstraints = NO;
    frame.identifier = @"droppedfiles.frame";
    for (NSView *child in @[scroll, bar]) [frame addSubview:child];
    for (NSView *child in @[insert, help]) [bar addSubview:child];
    [body addSubview:frame];
    CGFloat height = TSDroppedFileVisibleRows * table.rowHeight + 28 + 2;
    [NSLayoutConstraint activateConstraints:@[
        [body.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [body.topAnchor constraintEqualToAnchor:view.topAnchor],
        [body.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
        [frame.topAnchor constraintEqualToAnchor:body.topAnchor],
        [frame.leadingAnchor constraintEqualToAnchor:body.leadingAnchor],
        [frame.trailingAnchor constraintEqualToAnchor:body.trailingAnchor],
        [frame.bottomAnchor constraintEqualToAnchor:body.bottomAnchor],
        [scroll.topAnchor constraintEqualToAnchor:frame.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:frame.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:frame.trailingAnchor],
        [scroll.heightAnchor constraintEqualToConstant:height],
        [bar.topAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:frame.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:frame.trailingAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:frame.bottomAnchor],
        [insert.leadingAnchor constraintEqualToAnchor:bar.removeButton.trailingAnchor constant:12],
        [insert.centerYAnchor constraintEqualToAnchor:bar.addButton.centerYAnchor],
        [help.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-12],
        [help.centerYAnchor constraintEqualToAnchor:bar.addButton.centerYAnchor],
        [help.leadingAnchor constraintGreaterThanOrEqualToAnchor:insert.trailingAnchor constant:12]]];
    self.view = view;
    [self reloadFromDefaults];
}

#pragma mark Model

- (void)reloadFromDefaults
{
    self.mutableRows = [TSDroppedFileInsertionsInDefaults(self.defaults) mutableCopy];
    [self.tableView reloadData];
    [self updateControls];
}

// The rows as saved: a new row without an extension is left out.
- (NSArray<TSDroppedFileInsertion *> *)savedRows
{
    NSMutableArray *rows = [NSMutableArray array];
    for (TSDroppedFileInsertion *row in self.mutableRows) if (row.isOther || row.extensions.count) [rows addObject:row];
    return rows;
}

- (NSInteger)otherRow
{
    return (NSInteger)self.mutableRows.count - 1;
}

- (void)save
{
    TSSaveDroppedFileInsertions([self savedRows], self.defaults);
}

- (void)restoreRows:(NSArray<TSDroppedFileInsertion *> *)rows actionName:(NSString *)name
{
    NSArray *current = [self savedRows];
    self.mutableRows = [rows mutableCopy];
    [self.tableView reloadData];
    [self updateControls];
    [self save];
    [self registerUndoToRows:current actionName:name];
}

- (void)registerUndoToRows:(NSArray<TSDroppedFileInsertion *> *)rows actionName:(NSString *)name
{
    NSUndoManager *undo = self.viewIfLoaded.window.undoManager;
    if (undo == nil) return;
    [undo registerUndoWithTarget:self handler:^(TSDroppedFileListController *target) {
        [target restoreRows:rows actionName:name];
    }];
    [undo setActionName:name];
}

- (void)changeWithActionName:(NSString *)name change:(void (^)(void))change
{
    NSArray *rows = [self savedRows];
    change();
    [self updateControls];
    [self save];
    [self registerUndoToRows:rows actionName:name];
}

#pragma mark Actions

- (IBAction)add:(id)sender
{
    NSTableView *table = self.tableView;
    [table.window makeFirstResponder:table];
    if (self.asking) return;
    NSUInteger pending = NSNotFound;
    for (NSUInteger i = 0; i < self.mutableRows.count; i++)
        if (!self.mutableRows[i].isOther && self.mutableRows[i].extensions.count == 0) { pending = i; break; }
    // A new row goes below the selection, and always above the row of other files.
    NSInteger row = pending != NSNotFound ? (NSInteger)pending : MIN(table.selectedRowIndexes.count ? (NSInteger)table.selectedRowIndexes.lastIndex + 1 : [self otherRow], [self otherRow]);
    if (pending == NSNotFound) {
        [self.mutableRows insertObject:[[TSDroppedFileInsertion alloc] initWithExtensions:@[] insertion:@""] atIndex:(NSUInteger)row];
        [table insertRowsAtIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] withAnimation:NSTableViewAnimationEffectNone];
    }
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [table scrollRowToVisible:row];
    [table editColumn:0 row:row withEvent:nil select:YES];
}

// The selected rows that can be deleted: all but the row of other files.
- (NSIndexSet *)deletableSelection
{
    NSMutableIndexSet *rows = [self.tableView.selectedRowIndexes mutableCopy];
    [rows removeIndex:(NSUInteger)[self otherRow]];
    return rows;
}

- (IBAction)delete:(id)sender
{
    NSTableView *table = self.tableView;
    [table.window makeFirstResponder:table];
    if (self.asking) return;
    NSIndexSet *rows = [self deletableSelection];
    if (rows.count == 0) { NSBeep(); return; }
    NSUInteger next = rows.firstIndex;
    [self changeWithActionName:NSLocalizedString(@"Delete Rows", @"Undo action name: rows deleted from the dropped file list") change:^{
        [self.mutableRows removeObjectsAtIndexes:rows];
        [table removeRowsAtIndexes:rows withAnimation:NSTableViewAnimationEffectNone];
    }];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:MIN(next, self.mutableRows.count - 1)] byExtendingSelection:NO];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(delete:)) return [self deletableSelection].count > 0;
    if (item.action == @selector(insertSymbol:)) return [self rowForInsertion] >= 0;
    return YES;
}

- (void)menuNeedsUpdate:(NSMenu *)menu
{
    for (NSMenuItem *item in menu.itemArray) if (item.action == @selector(insertSymbol:)) item.enabled = [self rowForInsertion] >= 0;
}

// The row whose text Insert changes: the text being edited, or the only selected row.
- (NSInteger)rowForInsertion
{
    NSTextField *field = [self editedField];
    if (field) return [self.tableView rowForView:field];
    return self.tableView.selectedRowIndexes.count == 1 ? self.tableView.selectedRow : -1;
}

- (nullable NSTextField *)editedField
{
    NSResponder *responder = self.tableView.window.firstResponder;
    if (![responder isKindOfClass:NSTextView.class] || !((NSTextView *)responder).isFieldEditor) return nil;
    id delegate = ((NSTextView *)responder).delegate;
    if (![delegate isKindOfClass:NSTextField.class] || ![delegate isDescendantOf:self.tableView]) return nil;
    return delegate;
}

- (IBAction)insertSymbol:(id)sender
{
    NSString *symbol = [sender respondsToSelector:@selector(representedObject)] ? [sender representedObject] : nil;
    if (![symbol isKindOfClass:NSString.class]) symbol = [sender isKindOfClass:NSString.class] ? sender : nil;
    NSInteger row = [self rowForInsertion];
    if (self.asking) return;
    if (symbol == nil || row < 0) { NSBeep(); return; }
    NSInteger column = [self.tableView columnWithIdentifier:TSDroppedFileInsertionColumn];
    NSTextField *field = [self editedField];
    NSTextView *editor = nil;
    if (field && [self.tableView columnForView:field] == column) {
        editor = (NSTextView *)field.currentEditor;
    } else {
        [self.tableView scrollRowToVisible:row];
        [self.tableView editColumn:column row:row withEvent:nil select:NO];
        // Ending the editing of the extensions may ask about moving them: then nothing is inserted.
        if (self.asking) return;
        editor = (NSTextView *)[self editedField].currentEditor;
        editor.selectedRange = NSMakeRange(editor.string.length, 0);
    }
    if (![editor isKindOfClass:TSKeyBindingFieldEditor.class]) { NSBeep(); return; }
    [(TSKeyBindingFieldEditor *)editor insertOutput:symbol];
    // A mark with a note leaves the insertion point in the note.
    if ([symbol hasSuffix:@"›"]) editor.selectedRange = NSMakeRange(editor.selectedRange.location - 1, 0);
}

- (IBAction)showSymbols:(id)sender
{
    if (self.symbolsPopover.shown) { [self.symbolsPopover close]; return; }
    NSPopover *popover = [NSPopover new];
    popover.behavior = NSPopoverBehaviorTransient;
    NSViewController *content = [[NSViewController alloc] initWithNibName:nil bundle:nil];
    NSView *list = [self makeSymbolListView];
    list.frame = (NSRect){NSZeroPoint, list.fittingSize};
    content.view = list;
    content.preferredContentSize = list.frame.size;
    popover.contentViewController = content;
    self.symbolsPopover = popover;
    NSView *anchor = self.symbolsButton;
    [popover showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMaxY];
}

- (NSView *)makeSymbolListView
{
    return [TSKeyBindingsController symbolListViewForSymbols:TSDroppedFileListController.symbols identifier:@"droppedfiles.symbol-list"];
}

- (void)updateControls
{
    self.listBar.addButton.enabled = !self.asking;
    self.listBar.removeButton.enabled = !self.asking && [self deletableSelection].count > 0;
    self.insertButton.enabled = !self.asking && [self rowForInsertion] >= 0;
}

#pragma mark Editing

- (void)controlTextDidBeginEditing:(NSNotification *)notification { [self updateControls]; }

// Escape puts back what the cell had; a new row left without an extension goes.
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command
{
    if (command != @selector(cancelOperation:)) return NO;
    NSInteger row = [self.tableView rowForView:control];
    [control abortEditing];
    [self reloadRow:row];
    [self.tableView.window makeFirstResponder:self.tableView];
    [self dropUnfinishedRowLater];
    [self updateControls];
    return YES;
}

- (BOOL)endEditing
{
    if (!self.asking && [self editedField] != nil) [self.tableView.window makeFirstResponder:self.tableView];
    return !self.asking;
}

- (void)abortEditing
{
    NSTextField *field = [self editedField];
    if (field == nil) return;
    NSInteger row = [self.tableView rowForView:field];
    [field abortEditing];
    [self reloadRow:row];
    // A new row left without an extension goes at once: Settings is closing.
    if (row >= 0 && (NSUInteger)row < self.mutableRows.count && !self.mutableRows[(NSUInteger)row].isOther && self.mutableRows[(NSUInteger)row].extensions.count == 0) {
        [self.mutableRows removeObjectAtIndex:(NSUInteger)row];
        [self.tableView removeRowsAtIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] withAnimation:NSTableViewAnimationEffectNone];
    }
    [self updateControls];
}

- (void)commitPendingEdit
{
    // What is typed is saved as it is, without the question about moving extensions: a cell whose extensions another
    // row has stays as typed until its editing ends.
    NSTextField *field = [self editedField];
    if (field == nil || self.asking) return;
    NSInteger row = [self.tableView rowForView:field];
    if (row < 0 || (NSUInteger)row >= self.mutableRows.count) return;
    TSDroppedFileInsertion *old = self.mutableRows[(NSUInteger)row];
    if ([self.tableView columnForView:field] == [self.tableView columnWithIdentifier:TSDroppedFileInsertionColumn]) {
        NSString *insertion = [TSKeyBindingsController outputForDisplayString:field.attributedStringValue];
        if (old.extensions.count == 0 && !old.isOther) return;
        if ([insertion isEqualToString:old.insertion]) return;
        [self changeWithActionName:NSLocalizedString(@"Change Row", @"Undo action name: a row of the dropped file list changed") change:^{
            self.mutableRows[(NSUInteger)row] = old.isOther ? [TSDroppedFileInsertion otherWithInsertion:insertion] : [[TSDroppedFileInsertion alloc] initWithExtensions:old.extensions insertion:insertion];
        }];
        return;
    }
    if (old.isOther) return;
    NSArray<NSString *> *extensions = TSDroppedFileExtensionsFromText(field.stringValue);
    if (extensions.count == 0 || [extensions isEqualToArray:old.extensions]) return;
    for (TSDroppedFileInsertion *other in self.mutableRows)
        if (other != old && [other.extensions firstObjectCommonWithArray:extensions] != nil) return;
    [self changeWithActionName:old.extensions.count ? NSLocalizedString(@"Change Row", @"Undo action name: a row of the dropped file list changed") : NSLocalizedString(@"Add Row", @"Undo action name: a row added to the dropped file list") change:^{
        self.mutableRows[(NSUInteger)row] = [[TSDroppedFileInsertion alloc] initWithExtensions:extensions insertion:old.insertion];
    }];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    NSTextField *field = notification.object;
    NSInteger row = [self.tableView rowForView:field];
    if (row < 0 || (NSUInteger)row >= self.mutableRows.count) return;
    if (self.asking) { [self reloadRow:row]; return; }
    if ([self.tableView columnForView:field] == [self.tableView columnWithIdentifier:TSDroppedFileExtensionsColumn])
        [self commitExtensions:field.stringValue row:row];
    else
        [self commitInsertion:[TSKeyBindingsController outputForDisplayString:field.attributedStringValue] row:row];
    [self updateControls];
}

- (void)reloadRow:(NSInteger)row
{
    if (row < 0 || row >= self.tableView.numberOfRows) return;
    [self.tableView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)self.tableView.numberOfColumns)]];
}

// A new row without an extension is dropped when nothing in it is being edited any more; it is never saved.
- (void)dropUnfinishedRowLater
{
    dispatch_async(dispatch_get_main_queue(), ^{
        NSUInteger row = NSNotFound;
        for (NSUInteger i = 0; i < self.mutableRows.count; i++)
            if (!self.mutableRows[i].isOther && self.mutableRows[i].extensions.count == 0) { row = i; break; }
        if (row == NSNotFound) return;
        NSTextField *field = [self editedField];
        if (field && [self.tableView rowForView:field] == (NSInteger)row) return;
        [self.mutableRows removeObjectAtIndex:row];
        [self.tableView removeRowsAtIndexes:[NSIndexSet indexSetWithIndex:row] withAnimation:NSTableViewAnimationEffectNone];
        [self updateControls];
    });
}

- (void)commitExtensions:(NSString *)typed row:(NSInteger)row
{
    TSDroppedFileInsertion *old = self.mutableRows[(NSUInteger)row];
    if (old.isOther) { [self reloadRow:row]; return; }
    NSArray<NSString *> *extensions = TSDroppedFileExtensionsFromText(typed);
    if ([extensions isEqualToArray:old.extensions]) { if (extensions.count == 0) [self dropUnfinishedRowLater]; [self reloadRow:row]; return; }
    if (extensions.count == 0) {
        // A row keeps at least one extension; Delete removes it.
        NSBeep();
        [self reloadRow:row];
        return;
    }
    NSMutableArray<NSString *> *taken = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.mutableRows.count; i++) {
        if ((NSInteger)i == row) continue;
        for (NSString *extension in self.mutableRows[i].extensions) if ([extensions containsObject:extension]) [taken addObject:extension];
    }
    NSString *name = old.extensions.count ? NSLocalizedString(@"Change Row", @"Undo action name: a row of the dropped file list changed") : NSLocalizedString(@"Add Row", @"Undo action name: a row added to the dropped file list");
    void (^apply)(void) = ^{
        // The row is found again by itself: the rows may have moved since the question was asked.
        NSUInteger place = [self.mutableRows indexOfObjectIdenticalTo:old];
        if (place == NSNotFound) return;
        [self changeWithActionName:name change:^{
            self.mutableRows[place] = [[TSDroppedFileInsertion alloc] initWithExtensions:extensions insertion:old.insertion];
            // Extensions moved here leave their rows; a row left without one goes.
            for (NSInteger i = (NSInteger)self.mutableRows.count - 1; i >= 0; i--) {
                TSDroppedFileInsertion *other = self.mutableRows[(NSUInteger)i];
                if (i == (NSInteger)place || other.isOther) continue;
                NSMutableArray *kept = [other.extensions mutableCopy];
                [kept removeObjectsInArray:taken];
                if (kept.count == other.extensions.count) continue;
                if (kept.count) self.mutableRows[(NSUInteger)i] = [[TSDroppedFileInsertion alloc] initWithExtensions:kept insertion:other.insertion];
                else [self.mutableRows removeObjectAtIndex:(NSUInteger)i];
            }
        }];
        TSDroppedFileInsertion *edited = nil;
        for (TSDroppedFileInsertion *candidate in self.mutableRows) if ([candidate.extensions isEqualToArray:extensions]) { edited = candidate; break; }
        [self.tableView reloadData];
        NSUInteger index = edited ? [self.mutableRows indexOfObjectIdenticalTo:edited] : NSNotFound;
        if (index != NSNotFound) [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
    };
    if (taken.count == 0) { apply(); return; }
    self.asking = YES;
    [self updateControls];
    [self askToMoveExtensions:taken completion:^(BOOL move) {
        self.asking = NO;
        if (move) apply();
        else {
            if (old.extensions.count == 0) [self dropUnfinishedRowLater];
            [self reloadRow:(NSInteger)[self.mutableRows indexOfObjectIdenticalTo:old]];
        }
        [self updateControls];
    }];
}

- (void)askToMoveExtensions:(NSArray<NSString *> *)extensions completion:(void (^)(BOOL move))completion
{
    NSWindow *window = self.tableView.window;
    if (window == nil) { completion(NO); return; }
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"“%@” is in another row. Move it to this row?", @"Dropped file list: extensions typed that another row has"), [extensions componentsJoinedByString:@" "]];
    [alert addButtonWithTitle:NSLocalizedString(@"Move", @"Dropped file list: move the extensions to the edited row")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"Cancel")];
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) { completion(response == NSAlertFirstButtonReturn); }];
}

- (void)commitInsertion:(NSString *)insertion row:(NSInteger)row
{
    TSDroppedFileInsertion *old = self.mutableRows[(NSUInteger)row];
    TSDroppedFileInsertion *changed = old.isOther ? [TSDroppedFileInsertion otherWithInsertion:insertion] : [[TSDroppedFileInsertion alloc] initWithExtensions:old.extensions insertion:insertion];
    if ([insertion isEqualToString:old.insertion] || (!old.isOther && old.extensions.count == 0)) {
        self.mutableRows[(NSUInteger)row] = changed;
        // Symbols typed as text become tokens.
        [self reloadRow:row];
        if (!old.isOther && old.extensions.count == 0) [self dropUnfinishedRowLater];
        return;
    }
    [self changeWithActionName:NSLocalizedString(@"Change Row", @"Undo action name: a row of the dropped file list changed") change:^{
        self.mutableRows[(NSUInteger)row] = changed;
    }];
    [self reloadRow:row];
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return (NSInteger)self.mutableRows.count; }

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSString *identifier = column.identifier;
    BOOL insertion = [identifier isEqualToString:TSDroppedFileInsertionColumn];
    NSTableCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (cell == nil) {
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, column.width, tableView.rowHeight)];
        cell.identifier = identifier;
        NSTextField *field = [NSTextField new];
        if (insertion) {
            TSKeyBindingOutputCell *output = [[TSKeyBindingOutputCell alloc] initTextCell:@""];
            output.symbols = TSDroppedFileListController.symbols;
            field.cell = output;
        }
        field.translatesAutoresizingMaskIntoConstraints = NO;
        field.bordered = NO; field.drawsBackground = NO;
        field.selectable = YES;
        field.usesSingleLineMode = YES;
        field.cell.scrollable = YES;
        field.cell.wraps = NO;
        field.lineBreakMode = NSLineBreakByTruncatingTail;
        field.font = insertion ? [TSKeyBindingsController outputFont] : TSDroppedFileExtensionsFont();
        field.allowsEditingTextAttributes = insertion;
        field.importsGraphics = NO;
        field.delegate = self;
        field.accessibilityIdentifier = @"settings.user-data";
        field.identifier = insertion ? @"droppedfiles.insertion" : @"droppedfiles.extensions";
        [cell addSubview:field];
        cell.textField = field;
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6],
            [field.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-6],
            [field.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
    }
    TSDroppedFileInsertion *model = self.mutableRows[(NSUInteger)row];
    NSTextField *field = cell.textField;
    if (insertion) {
        field.editable = YES;
        field.attributedStringValue = [TSKeyBindingsController displayStringForOutput:model.insertion font:[TSKeyBindingsController outputFont] symbols:TSDroppedFileListController.symbols];
    } else if (model.isOther) {
        field.editable = NO;
        field.textColor = NSColor.secondaryLabelColor;
        field.toolTip = nil;
        field.stringValue = NSLocalizedString(@"Other Files", @"Dropped file list: the row for files that no other row names");
    } else {
        field.editable = YES;
        field.textColor = NSColor.labelColor;
        field.stringValue = model.extensionsText;
        // A row with more extensions than the column shows has them all in its tool tip.
        field.toolTip = model.extensionsText;
    }
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification { [self updateControls]; }

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row
{
    if (self.asking) return nil;
    TSDroppedFileInsertion *model = self.mutableRows[(NSUInteger)row];
    // The row of other files stays the last.
    if (model.isOther || model.extensions.count == 0) return nil;
    NSPasteboardItem *item = [NSPasteboardItem new];
    [item setString:[NSString stringWithFormat:@"%ld", (long)row] forType:TSDroppedFileRowType];
    return item;
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)operation
{
    if (info.draggingSource != tableView) return NSDragOperationNone;
    [tableView setDropRow:MIN(row, [self otherRow]) dropOperation:NSTableViewDropAbove];
    return NSDragOperationMove;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation
{
    if (self.asking) return NO;
    NSMutableIndexSet *moved = [NSMutableIndexSet indexSet];
    for (NSPasteboardItem *item in info.draggingPasteboard.pasteboardItems) {
        NSString *string = [item stringForType:TSDroppedFileRowType];
        if (string && string.integerValue >= 0 && string.integerValue < [self otherRow]) [moved addIndex:(NSUInteger)string.integerValue];
    }
    if (moved.count == 0) return NO;
    NSInteger above = MIN(MAX(row, 0), [self otherRow]);
    NSUInteger target = (NSUInteger)above - [moved countOfIndexesInRange:NSMakeRange(0, (NSUInteger)above)];
    NSIndexSet *destination = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(target, moved.count)];
    [self changeWithActionName:NSLocalizedString(@"Move Rows", @"Undo action name: rows of the dropped file list moved") change:^{
        NSArray *rows = [self.mutableRows objectsAtIndexes:moved];
        [self.mutableRows removeObjectsAtIndexes:moved];
        [self.mutableRows insertObjects:rows atIndexes:destination];
    }];
    [tableView reloadData];
    [tableView selectRowIndexes:destination byExtendingSelection:NO];
    return YES;
}

@end
