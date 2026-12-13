// The Matrix and LaTeX panels, loaded offscreen with their own controllers as the application loads them,
// in every language given: what their buttons insert, and how they are laid out.
//   * Matrix panel: Insert, Clear, Identity and Zero insert and set what they did before; the columns
//     inserted follow the order shown; the rows are numbered in a column that cannot be edited or moved,
//     with no ruler; the first row is below the header; Insert is the default button, and Return in the
//     size and delimiter fields or in a cell being edited does not insert; the table, its cells and the
//     pictures of the border and grid buttons follow the light or dark appearance.
//   * LaTeX panel: each group has a segmented control above it that shows its pages; every kind of button
//     posts the same text as before; the custom buttons have their names whatever LPanelOutlines says;
//     the environment, typeface and bundled custom buttons show the environment or command they insert;
//     every button shows a rounded frame under the pointer (always when LPanelOutlines is NO) and its
//     words in the color of text; the symbols are drawn in the color of text in light and dark appearance.
//   * Neither panel shows a placeholder title left in its compiled nibs ("Box", "Radio", "Switch", ...).
// Usage: MatrixLaTeXPanels <language>|<matrixpanel nib>|<completionpanel nib> ...
#import <Cocoa/Cocoa.h>
#import <objc/message.h>
#import "TestAppKitIsolation.h"
#import "TSMatrixPanelController.h"
#import "TSMatrixTableView.h"
#import "TSLaTeXPanelController.h"
#import "PanelEnvironment.h"
#import "TSOwnTextFileOpening.h"
#import <objc/runtime.h>

// Where the pointer is, for the LaTeX panel when its window is made to say so (CheckLaTeXPanel).
static NSPoint gPointer;
// The table's data source and delegate.
@interface TSMatrixPanelController (Table)
- (BOOL)tableView:(NSTableView *)tableView shouldReorderColumn:(NSInteger)columnIndex toColumn:(NSInteger)newColumnIndex;
- (void)tableView:(NSTableView *)tv setObjectValue:(id)objectValue forTableColumn:(NSTableColumn *)tc row:(NSInteger)row;
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (BOOL)tableView:(NSTableView *)tv writeRowsWithIndexes:(NSIndexSet *)rows toPasteboard:(NSPasteboard *)pboard;
- (BOOL)tableView:(NSTableView *)tv acceptDrop:(id)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)op;
@end
@interface TSMatrixPanelController (Undo)
- (NSUndoManager *)windowWillReturnUndoManager:(NSWindow *)window;
@end
@interface TSMatrixTableView (Edit)
- (void)copy:(id)sender;
- (void)cut:(id)sender;
- (void)paste:(id)sender;
- (void)delete:(id)sender;
@end

static int failures;
static void Expect(BOOL ok, NSString *what) {
    if (!ok) { printf("FAIL %s\n", what.UTF8String); failures++; }
}

// A row dragged within the table, as AppKit hands it to the data source.
@interface RowDrag : NSObject
@property (strong) NSPasteboard *draggingPasteboard;
@property (strong) id draggingSource;
@end
@implementation RowDrag
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationEvery; }
@end

@interface Listener : NSObject
@property (strong) NSMutableArray<NSString *> *posted;
@end
@implementation Listener
- (instancetype)init { if ((self = [super init])) _posted = [NSMutableArray array]; return self; }
- (void)got:(NSNotification *)n { [self.posted addObject:[n.object description]]; }
@end

// A key as the application gets it: taken from the queue, so that it is the current event while the window
// handles it.
static void SendKey(NSWindow *w, NSEvent *key) {
    [NSApp postEvent:key atStart:YES];
    NSEvent *got = [NSApp nextEventMatchingMask:NSEventMaskKeyDown untilDate:[NSDate distantPast] inMode:NSDefaultRunLoopMode dequeue:YES];
    [w sendEvent:got ?: key];
}
static void Key(NSWindow *w, NSString *chars, unsigned short code) {
    SendKey(w, [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:w.windowNumber
                                 context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code]);
}

static id Load(Class controllerClass, NSString *path, NSWindow **window) {
    NSWindowController *controller = [[controllerClass alloc] initWithWindow:nil];
    NSArray *objects = nil;
    if (![[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:path] bundle:nil] instantiateWithOwner:controller topLevelObjects:&objects]) return nil;
    [controller windowDidLoad];
    *window = controller.window;
    [*window layoutIfNeeded]; [*window displayIfNeeded];
    return controller;
}

// The color a view draws at a point, in the given appearance.
static NSColor *ColorAt(NSView *view, NSPoint point) {
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    CGFloat scale = rep.pixelsWide / NSWidth(view.bounds);
    NSInteger y = view.isFlipped ? point.y * scale : (NSHeight(view.bounds) - point.y) * scale;
    return [[rep colorAtX:(NSInteger)(point.x * scale) y:MIN(MAX(0, y), rep.pixelsHigh - 1)] colorUsingColorSpace:NSColorSpace.genericGrayColorSpace];
}

// The placeholder titles that Interface Builder gives new parts ("Box", "Radio", "Switch", "Button", and
// "Sy" and "Löschen" in these panels) are left in the compiled panels on prototype cells and an untitled
// line. None of them is ever on screen: every text the panel shows, on every page.
static NSArray<NSString *> *ShownTexts(NSView *view) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    if (view.isHiddenOrHasHiddenAncestor) return texts;
    if ([view isKindOfClass:NSBox.class] && ((NSBox *)view).titlePosition != NSNoTitle) [texts addObject:((NSBox *)view).title];
    if ([view isKindOfClass:NSTextField.class]) [texts addObject:((NSTextField *)view).stringValue];
    if ([view isKindOfClass:NSButton.class]) [texts addObject:((NSButton *)view).title];
    if ([view isKindOfClass:NSSegmentedControl.class])
        for (NSInteger i = 0; i < ((NSSegmentedControl *)view).segmentCount; i++) [texts addObject:[(NSSegmentedControl *)view labelForSegment:i] ?: @""];
    if ([view isKindOfClass:NSMatrix.class]) {
        for (NSCell *cell in ((NSMatrix *)view).cells) [texts addObject:cell.title ?: @""];
        return texts;
    }
    if ([view isKindOfClass:NSTabView.class]) {
        for (NSTabViewItem *item in ((NSTabView *)view).tabViewItems) if (item.view) [texts addObjectsFromArray:ShownTexts(item.view)];
        return texts;
    }
    for (NSView *sub in view.subviews) [texts addObjectsFromArray:ShownTexts(sub)];
    return texts;
}
static void CheckNoPlaceholders(NSWindow *w, NSString *language, NSString *what) {
    // In German, Löschen is also the real title of Clear.
    NSMutableSet *placeholders = [NSMutableSet setWithArray:@[@"Box", @"Radio", @"Switch", @"Button", @"Sy"]];
    if (![language isEqual:@"de"]) [placeholders addObject:@"Löschen"];
    NSMutableSet *shown = [NSMutableSet setWithArray:ShownTexts(w.contentView)];
    [shown intersectSet:placeholders];
    Expect(shown.count == 0, [NSString stringWithFormat:@"%@: no placeholder title is shown (%@)", what, [shown.allObjects componentsJoinedByString:@", "]]);
}

static void CheckMatrixPanel(NSString *language, NSString *path, Listener *listener) {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"MatrixPanelColumns"];
    NSWindow *w = nil;
    TSMatrixPanelController *panel = Load(TSMatrixPanelController.class, path, &w);
    if (!panel) { Expect(NO, [NSString stringWithFormat:@"%@ matrix panel loads", language]); return; }
    NSString *(^name)(NSString *) = ^(NSString *what) { return [NSString stringWithFormat:@"%@ matrix panel: %@", language, what]; };
    TSMatrixTableView *table = [panel valueForKey:@"matrixtable"];
    NSScrollView *scroll = table.enclosingScrollView;
    NSMatrix *modify = [panel valueForKey:@"matmod"];
    NSButton *insert = nil;
    for (NSView *v in w.contentView.subviews) if ([v isKindOfClass:NSButton.class] && ((NSButton *)v).action == @selector(insertMatrix:)) insert = (NSButton *)v;

    // The row numbers.
    Expect(!scroll.hasVerticalRuler && !scroll.rulersVisible, name(@"no ruler"));
    CheckNoPlaceholders(w, language, name(@"as it opens"));
    NSTableColumn *numbers = table.tableColumns.firstObject;
    Expect([numbers.identifier isEqual:TSMatrixRowNumberColumn] && !numbers.isEditable && numbers.resizingMask == NSTableColumnNoResizing, name(@"the first column numbers the rows and cannot be edited or resized"));
    Expect([[panel tableView:table objectValueForTableColumn:numbers row:4] isEqual:@5], name(@"the fifth row is numbered 5"));
    Expect(table.matrixColumns.count == 12 && ![table.matrixColumns containsObject:numbers], name(@"12 matrix columns, without the row numbers"));
    Expect([panel respondsToSelector:@selector(tableView:shouldReorderColumn:toColumn:)] && ![panel tableView:table shouldReorderColumn:0 toColumn:3] && ![panel tableView:table shouldReorderColumn:3 toColumn:0] && [panel tableView:table shouldReorderColumn:2 toColumn:3],
           name(@"the row numbers stay first; the matrix columns can be moved"));
    Expect([[numbers.dataCell font] isEqual:[table.matrixColumns[0].headerCell font]], name(@"the row numbers use the font of the column numbers"));
    // The first row below the header, as the panel opens.
    NSRect row = [w.contentView convertRect:[table rectOfRow:0] fromView:table];
    NSRect header = [w.contentView convertRect:table.headerView.visibleRect fromView:table.headerView];
    Expect(NSMaxY(row) <= NSMinY(header) + 0.5, name(@"the first row is below the header"));

    // Insert, with the defaults: a 3 by 3 matrix of zeros in parentheses.
    [listener.posted removeAllObjects];
    [panel insertMatrix:insert];
    Expect([listener.posted.lastObject isEqual:@"\\left(\\begin{array}{ccc}0 & 0 & 0 \\\\0 & 0 & 0 \\\\0 & 0 & 0\\end{array}\\right)"], name([@"Insert gives a 3 by 3 zero matrix: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    // Identity, then Insert.
    [modify selectCellWithTag:1]; [panel resetMatrix:modify];
    [panel insertMatrix:insert];
    Expect([listener.posted.lastObject isEqual:@"\\left(\\begin{array}{ccc}1 & 0 & 0 \\\\0 & 1 & 0 \\\\0 & 0 & 1\\end{array}\\right)"], name([@"Identity: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    // A value typed in the second column of the first row, then the first two matrix columns swapped: the
    // columns are inserted in the order shown.
    [panel tableView:table setObjectValue:@"a" forTableColumn:table.matrixColumns[1] row:0];
    [table moveColumn:[table.tableColumns indexOfObject:table.matrixColumns[1]] toColumn:[table.tableColumns indexOfObject:table.matrixColumns[0]]];
    [panel insertMatrix:insert];
    Expect([listener.posted.lastObject isEqual:@"\\left(\\begin{array}{ccc}a & 1 & 0 \\\\1 & 0 & 0 \\\\0 & 0 & 1\\end{array}\\right)"], name([@"moved columns: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    // Identity follows the order shown too; Clear, then Zero.
    [panel resetMatrix:modify];
    [panel insertMatrix:insert];
    Expect([listener.posted.lastObject isEqual:@"\\left(\\begin{array}{ccc}1 & 0 & 0 \\\\0 & 1 & 0 \\\\0 & 0 & 1\\end{array}\\right)"], name([@"Identity after moving: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    [modify selectCellWithTag:0]; [panel resetMatrix:modify];
    [panel insertMatrix:insert];
    Expect([listener.posted.lastObject isEqual:@"\\left(\\begin{array}{ccc}  &   &   \\\\  &   &   \\\\  &   &  \\end{array}\\right)"], name([@"Clear: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    [modify selectCellWithTag:2]; [panel resetMatrix:modify];
    // A row dragged below another moves its values; the row numbers stay 1, 2, 3 (they number the places).
    [panel tableView:table setObjectValue:@"x" forTableColumn:table.matrixColumns[0] row:0];
    RowDrag *drag = [RowDrag new];
    drag.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    drag.draggingSource = table;
    [panel tableView:table writeRowsWithIndexes:[NSIndexSet indexSetWithIndex:0] toPasteboard:drag.draggingPasteboard];
    [panel tableView:table acceptDrop:drag row:2 dropOperation:NSTableViewDropAbove];
    [panel insertMatrix:insert];
    Expect([listener.posted.lastObject isEqual:@"\\left(\\begin{array}{ccc}0 & 0 & 0 \\\\x & 0 & 0 \\\\0 & 0 & 0\\end{array}\\right)"], name([@"a dragged row moves its values: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    Expect([[panel tableView:table objectValueForTableColumn:numbers row:0] isEqual:@1] && [[panel tableView:table objectValueForTableColumn:numbers row:1] isEqual:@2], name(@"the row numbers stay in order after a drag"));
    // The blue of the cells inserted starts at the first column of the matrix, not under the row numbers.
    w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua]; [w displayIfNeeded];
    NSRect numberCell = [table frameOfCellAtColumn:0 row:1], firstCell = [table frameOfCellAtColumn:1 row:1];
    NSColor *(^rgb)(NSRect) = ^NSColor *(NSRect cell) {
        NSBitmapImageRep *rep = [table bitmapImageRepForCachingDisplayInRect:table.bounds];
        [table cacheDisplayInRect:table.bounds toBitmapImageRep:rep];
        CGFloat scale = rep.pixelsWide / NSWidth(table.bounds);
        return [[rep colorAtX:(NSInteger)((NSMinX(cell) + 3) * scale) y:(NSInteger)((NSMinY(cell) + 3) * scale)] colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];
    };
    NSColor *number = rgb(numberCell), *inserted = rgb(firstCell);
    Expect(inserted.blueComponent - inserted.redComponent > 0.03 && fabs(number.blueComponent - number.redComponent) < 0.02,
           name([NSString stringWithFormat:@"blue under the cells inserted (%.2f/%.2f), not under the row numbers (%.2f/%.2f)", inserted.redComponent, inserted.blueComponent, number.redComponent, number.blueComponent]));
    w.appearance = nil;
    [panel resetMatrix:modify];
    // tabular in a table with a border and a grid, 2 by 2.
    NSMatrix *environment = [panel valueForKey:@"envsel"];
    [environment selectCellWithTag:1]; [panel envselChange:environment];
    NSButton *embed = [panel valueForKey:@"chbfig"], *border = [panel valueForKey:@"borderbutton"], *grid = [panel valueForKey:@"gridbutton"];
    Expect(embed.isEnabled, name(@"tabular enables Embed in table"));
    embed.state = NSControlStateValueOn; border.state = NSControlStateValueOn; grid.state = NSControlStateValueOn;
    NSTextField *rows = [panel valueForKey:@"vtf"], *columns = [panel valueForKey:@"htf"];
    rows.integerValue = 2; [panel resizeMatrix:rows]; columns.integerValue = 2; [panel resizeMatrix:columns];
    [panel insertMatrix:insert];
    // The pieces of the Matrix panel's file (matrixpanel_1.plist): table, tabular, |, c, }, \\hline, & , \\, end.
    NSArray<NSString *> *m = [NSDictionary dictionaryWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/TeXShop/MatrixPanel/matrixpanel_1.plist"]][@"Matrix"];
    NSString *tabular = [@[m[20], m[17], m[14], m[1], m[14], m[1], m[14], m[2], m[19], @"0", m[3], @"0", m[4], m[19], @"0", m[3], @"0", m[4], m[19], m[18], m[21]] componentsJoinedByString:@""];
    Expect([listener.posted.lastObject isEqual:tabular],
           name([@"tabular with border and grid: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    [environment selectCellWithTag:0]; [panel envselChange:environment];

    // The border and grid buttons stay pressed, and their pictures follow the appearance.
    Expect(border.image.isTemplate && grid.image.isTemplate, name(@"the border and grid pictures are templates"));
    // Insert is the default button; Return inserts only when no field is being edited.
    Expect([insert.keyEquivalent isEqual:@"\r"], name(@"Insert is the default button"));
    [listener.posted removeAllObjects];
    [w makeFirstResponder:rows]; Key(w, @"4", 21); Key(w, @"\r", 36);
    Expect(listener.posted.count == 0 && rows.integerValue == 4, name(@"Return in the rows field sets the rows and does not insert"));
    [w makeFirstResponder:table]; [table editColumn:[table.tableColumns indexOfObject:table.matrixColumns[0]] row:0 withEvent:nil select:YES];
    Key(w, @"7", 26); Key(w, @"\r", 36);
    Expect(listener.posted.count == 0, name(@"Return in a cell being edited does not insert"));
    [w makeFirstResponder:nil]; Key(w, @"\r", 36);
    Expect(listener.posted.count == 1, name(@"Return with nothing being edited inserts"));

    // Light and dark: the table's background and the cells that are not inserted.
    for (NSAppearanceName mode in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
        w.appearance = [NSAppearance appearanceNamed:mode];
        [w displayIfNeeded];
        NSRect last = [table frameOfCellAtColumn:table.numberOfColumns - 1 row:table.numberOfRows - 1];
        NSPoint corner = [scroll convertPoint:NSMakePoint(NSMaxX(last) - 2, NSMaxY(last) - 2) fromView:table];
        corner = NSMakePoint(MIN(corner.x, NSWidth(scroll.bounds) - 20), MIN(MAX(corner.y, 20), NSHeight(scroll.bounds) - 20));
        CGFloat white = [ColorAt(scroll, corner) whiteComponent];
        BOOL dark = [mode isEqual:NSAppearanceNameDarkAqua];
        Expect(dark ? white < 0.3 : white > 0.8, name([NSString stringWithFormat:@"the table is %@ in %@ appearance (gray %.2f)", dark ? @"dark" : @"light", dark ? @"dark" : @"light", white]));
    }
    w.appearance = nil;
}

// A key with modifiers, as the window gets it.
static void KeyWith(NSWindow *w, NSString *chars, unsigned short code, NSEventModifierFlags flags) {
    SendKey(w, [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:w.windowNumber
                                 context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code]);
}
static NSString *Arrow(unichar key) { return [NSString stringWithCharacters:&key length:1]; }
// A click in a cell of the table: the button comes up at once.
static void Click(NSTableView *table, NSInteger tableColumn, NSInteger row, NSInteger count, NSEventModifierFlags flags) {
    NSRect cell = [table frameOfCellAtColumn:tableColumn row:row];
    NSPoint p = [table convertPoint:NSMakePoint(NSMidX(cell), NSMidY(cell)) toView:nil];
    NSWindow *w = table.window;
    NSEvent *(^mouse)(NSEventType) = ^(NSEventType type) {
        return [NSEvent mouseEventWithType:type location:p modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:count pressure:1];
    };
    [NSApp postEvent:mouse(NSEventTypeLeftMouseUp) atStart:NO];
    [table mouseDown:mouse(NSEventTypeLeftMouseDown)];
}

// Each event is one change to undo: the run loop closes the group, as after an event in the application.
static void CloseUndoGroups(NSUndoManager *undo) {
    for (int i = 0; i < 20 && undo.groupingLevel > 0; i++) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    Expect(undo.groupingLevel == 0, @"the run loop closes the group of changes to undo");
}

// The table of the Matrix panel used like a spreadsheet, the size of the panel and of the matrix, and the
// fields for other delimiters.
static void CheckMatrixSpreadsheet(NSString *language, NSString *path, Listener *listener) {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"MatrixPanelColumns"];
    NSWindow *w = nil;
    TSMatrixPanelController *panel = Load(TSMatrixPanelController.class, path, &w);
    if (!panel) { Expect(NO, [NSString stringWithFormat:@"%@ matrix panel loads", language]); return; }
    NSString *(^name)(NSString *) = ^(NSString *what) { return [NSString stringWithFormat:@"%@ matrix table: %@", language, what]; };
    TSMatrixTableView *table = [panel valueForKey:@"matrixtable"];
    table.pasteboard = [NSPasteboard pasteboardWithUniqueName];
    NSButton *insert = nil;
    for (NSView *v in w.contentView.subviews) if ([v isKindOfClass:NSButton.class] && ((NSButton *)v).action == @selector(insertMatrix:)) insert = (NSButton *)v;
    NSString *(^at)(NSInteger, NSInteger) = ^(NSInteger r, NSInteger c) { return [panel valueAtRow:r shownColumn:c]; };
    NSInteger (^tc)(NSInteger) = ^NSInteger(NSInteger c) { return (NSInteger)[table.tableColumns indexOfObject:table.matrixColumns[c]]; };

    // The panel has no largest size.
    Expect(w.contentMaxSize.width > 10000 && w.contentMaxSize.height > 10000, name([NSString stringWithFormat:@"the panel can be made as large as wanted (%@)", NSStringFromSize(w.contentMaxSize)]));
    Expect(table.columnAutoresizingStyle == NSTableViewNoColumnAutoresizing && table.enclosingScrollView.hasHorizontalScroller, name(@"the columns keep their widths and the table scrolls sideways"));
    // A larger panel shows more rows and columns.
    NSInteger rowsBefore = panel.gridRows, columnsBefore = panel.gridColumns;
    [w setContentSize:NSMakeSize(1400, 1100)]; [w.contentView layoutSubtreeIfNeeded];
    [NSNotificationCenter.defaultCenter postNotificationName:NSViewFrameDidChangeNotification object:table.enclosingScrollView.contentView];
    Expect(panel.gridRows > rowsBefore && panel.gridColumns > columnsBefore && panel.gridColumns == (NSInteger)table.matrixColumns.count,
           name([NSString stringWithFormat:@"a larger panel fills with rows and columns (%ld x %ld -> %ld x %ld)", (long)rowsBefore, (long)columnsBefore, (long)panel.gridRows, (long)panel.gridColumns]));

    // The rows and columns go up to 999, and the cells left out keep their values.
    NSTextField *rowsField = [panel valueForKey:@"vtf"], *columnsField = [panel valueForKey:@"htf"];
    NSStepper *rowsStepper = [panel valueForKey:@"vstep"], *columnsStepper = [panel valueForKey:@"hstep"];
    Expect(rowsStepper.maxValue == TSMatrixLargestSize && columnsStepper.maxValue == TSMatrixLargestSize && TSMatrixLargestSize == 999, name(@"the steppers go up to 999"));
    columnsField.integerValue = 40; [panel resizeMatrix:columnsField];
    Expect(panel.theMatrix.actCols == 40 && panel.gridColumns >= 40 && columnsStepper.integerValue == 40, name(@"40 columns"));
    rowsField.integerValue = 2; [panel resizeMatrix:rowsField];
    [panel insertMatrix:insert];
    NSString *forty = [@"" stringByPaddingToLength:40 withString:@"c" startingAtIndex:0];
    Expect([listener.posted.lastObject hasPrefix:[NSString stringWithFormat:@"\\left(\\begin{array}{%@}", forty]], name(@"40 columns are inserted"));
    NSDate *start = NSDate.date;
    columnsField.integerValue = 5000; [panel resizeMatrix:columnsField];
    rowsField.integerValue = 5000; [panel resizeMatrix:rowsField];
    Expect(panel.theMatrix.actCols == 999 && panel.theMatrix.actRows == 999 && panel.gridColumns == 999 && panel.gridRows == 999 && columnsField.integerValue == 999,
           name(@"5000 rows and columns become 999"));
    Expect(-start.timeIntervalSinceNow < 20, name([NSString stringWithFormat:@"999 by 999 takes %.1f s", -start.timeIntervalSinceNow]));
    [panel setValues:@[@[@"kept"]] atRow:998 shownColumn:998];
    columnsField.integerValue = 3; [panel resizeMatrix:columnsField];
    rowsField.integerValue = 3; [panel resizeMatrix:rowsField];
    Expect(panel.gridColumns == 999 && [at(998, 998) isEqual:@"kept"], name(@"fewer rows and columns keep the table and its values"));
    // Copy, Delete, Undo and Paste of every cell of a 999 by 999 table take little time.
    CloseUndoGroups(w.undoManager);
    [table selectAll:nil];
    start = NSDate.date; [table copy:nil];
    NSTimeInterval copying = -start.timeIntervalSinceNow;
    start = NSDate.date; [table delete:nil];
    NSTimeInterval deleting = -start.timeIntervalSinceNow;
    CloseUndoGroups(w.undoManager);
    start = NSDate.date; [w.undoManager undo];
    NSTimeInterval undoing = -start.timeIntervalSinceNow;
    start = NSDate.date; [table selectRow:0 column:0 extending:NO]; [table paste:nil];
    NSTimeInterval pasting = -start.timeIntervalSinceNow;
    CloseUndoGroups(w.undoManager);
    Expect(copying < 8 && deleting < 8 && undoing < 8 && pasting < 8 && [at(998, 998) isEqual:@"kept"],
           name([NSString stringWithFormat:@"every cell of 999 by 999: Copy %.1f s, Delete %.1f s, Undo %.1f s, Paste %.1f s", copying, deleting, undoing, pasting]));
    [panel insertMatrix:insert];
    Expect([listener.posted.lastObject isEqual:@"\\left(\\begin{array}{ccc}0 & 0 & 0 \\\\0 & 0 & 0 \\\\0 & 0 & 0\\end{array}\\right)"], name([@"3 by 3 again: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    [table scrollRowToVisible:0]; [table scrollColumnToVisible:0];

    // Typing in a cell, Return and Tab as in a spreadsheet.
    [w makeFirstResponder:table];
    [table selectRow:0 column:0 extending:NO];
    [listener.posted removeAllObjects];
    Key(w, @"5", 23);
    Expect(table.currentEditor != nil, name(@"typing starts editing the cell"));
    Key(w, @"\r", 36);
    Expect([at(0, 0) isEqual:@"5"] && table.activeRow == 1 && table.activeColumn == 0 && table.currentEditor == nil && w.firstResponder == table,
           name([NSString stringWithFormat:@"Return keeps 5 and goes down (%@ at %ld,%ld)", at(0, 0), (long)table.activeRow, (long)table.activeColumn]));
    Key(w, @"a", 0); Key(w, @"\t", 48); Key(w, @"b", 11); Key(w, @"\t", 48); Key(w, @"c", 8); Key(w, @"\r", 36);
    Expect([at(1, 0) isEqual:@"a"] && [at(1, 1) isEqual:@"b"] && [at(1, 2) isEqual:@"c"] && table.activeRow == 2 && table.activeColumn == 0,
           name([NSString stringWithFormat:@"Tab goes right and Return comes back to the first column (%ld,%ld)", (long)table.activeRow, (long)table.activeColumn]));
    Expect(listener.posted.count == 0, name(@"Return in the table does not insert"));
    // Return and Tab without editing move too.
    Key(w, @"\r", 36);
    Expect(table.activeRow == 3 && listener.posted.count == 0, name(@"Return without editing goes down and does not insert"));
    KeyWith(w, @"\r", 36, NSEventModifierFlagShift);
    Expect(table.activeRow == 2, name(@"Shift-Return goes up"));
    Key(w, @"s", 1); KeyWith(w, @"\r", 36, NSEventModifierFlagShift);
    Expect([at(2, 0) isEqual:@"s"] && table.activeRow == 1, name(@"Shift-Return in a cell being edited keeps the value and goes up"));
    Key(w, @"t", 17); KeyWith(w, @"\x19", 48, NSEventModifierFlagShift);
    Expect([at(1, 0) isEqual:@"t"] && table.activeColumn == 0 && table.currentEditor == nil, name(@"Shift-Tab in a cell being edited keeps the value"));
    [table selectRow:2 column:0 extending:NO];
    KeyWith(w, @"\r", 36, NSEventModifierFlagCommand);
    Expect(listener.posted.count == 1, name(@"Command-Return inserts from the table"));
    // What is being typed goes in when Insert is clicked, or with Command-Return.
    [table selectRow:0 column:0 extending:NO];
    Key(w, @"v", 9);
    [insert performClick:nil];
    Expect(listener.posted.count == 2 && [listener.posted.lastObject hasPrefix:@"\\left(\\begin{array}{ccc}v & "] && table.currentEditor == nil,
           name([@"Insert clicked while a cell is edited inserts what is typed: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    Key(w, @"w", 13);
    KeyWith(w, @"\r", 36, NSEventModifierFlagCommand);
    Expect(listener.posted.count == 3 && [listener.posted.lastObject hasPrefix:@"\\left(\\begin{array}{ccc}w & "] && [at(0, 0) isEqual:@"w"],
           name([@"Command-Return while a cell is edited inserts what is typed: " stringByAppendingString:listener.posted.lastObject ?: @"nothing"]));
    // Typing replaces; an arrow key keeps it and moves; Escape puts the value back.
    [table selectRow:1 column:1 extending:NO];
    Key(w, @"x", 7); Key(w, Arrow(NSRightArrowFunctionKey), 124);
    Expect([at(1, 1) isEqual:@"x"] && table.activeColumn == 2 && table.currentEditor == nil, name(@"typing replaces the value and an arrow key moves on"));
    Key(w, @"9", 25); Key(w, @"\x1b", 53);
    Expect([at(1, 2) isEqual:@"c"] && table.currentEditor == nil && w.firstResponder == table, name([@"Escape puts the value back: " stringByAppendingString:at(1, 2)]));
    // F2 and a double click edit the value: the arrow keys move in the text.
    Key(w, Arrow(NSF2FunctionKey), 120);
    Expect([table.currentEditor.string isEqual:@"c"] && table.currentEditor.selectedRange.location == 1 && table.currentEditor.selectedRange.length == 0, name(@"F2 edits the value, the caret at its end"));
    Key(w, Arrow(NSLeftArrowFunctionKey), 123); Key(w, @"d", 2); Key(w, @"\r", 36);
    Expect([at(1, 2) isEqual:@"dc"] && table.activeRow == 2, name([@"the arrow keys move in a cell being edited: " stringByAppendingString:at(1, 2)]));
    [table selectRow:1 column:2 extending:NO];
    KeyWith(w, @"u", 32, NSEventModifierFlagControl);
    Expect([table.currentEditor.string isEqual:@"dc"], name(@"Control-U edits the value"));
    Key(w, @"\x1b", 53);

    // Arrow keys, Shift, Command; going past the last column adds one.
    [table selectRow:0 column:0 extending:NO];
    KeyWith(w, Arrow(NSRightArrowFunctionKey), 124, NSEventModifierFlagShift); KeyWith(w, Arrow(NSDownArrowFunctionKey), 125, NSEventModifierFlagShift);
    Expect(NSEqualRanges(table.selectedRows, NSMakeRange(0, 2)) && NSEqualRanges(table.selectedColumns, NSMakeRange(0, 2)) && table.activeRow == 0 && table.activeColumn == 0, name(@"Shift and the arrow keys choose a range"));
    KeyWith(w, Arrow(NSRightArrowFunctionKey), 124, NSEventModifierFlagCommand);
    Expect(table.activeColumn == 2 && table.selectedColumns.length == 1, name(@"Command-Right goes to the last column inserted"));
    [table selectRow:0 column:panel.gridColumns - 1 extending:NO];
    NSInteger columns = panel.gridColumns;
    Key(w, Arrow(NSRightArrowFunctionKey), 124);
    Expect(columns == 999 ? panel.gridColumns == 999 : panel.gridColumns == columns + 1, name(@"going past the last column adds one, up to 999"));

    // What was typed in a cell is undone as a change of the table.
    CloseUndoGroups(w.undoManager);
    [table selectRow:2 column:2 extending:NO];
    Key(w, @"q", 12); Key(w, @"\r", 36);
    Expect([at(2, 2) isEqual:@"q"], name(@"q typed"));
    CloseUndoGroups(w.undoManager);
    [w.undoManager undo];
    Expect([at(2, 2) isEqual:@"0"] && w.firstResponder == table, name([@"Undo takes back what was typed in a cell: " stringByAppendingString:at(2, 2)]));
    CloseUndoGroups(w.undoManager);
    [w.undoManager redo];
    Expect([at(2, 2) isEqual:@"q"], name(@"Redo types it again"));
    // Delete empties the cells chosen; Undo and Redo.
    [table selectRows:NSMakeRange(1, 1) columns:NSMakeRange(0, 2)];
    CloseUndoGroups(w.undoManager);
    Key(w, @"\x7f", 51);
    Expect([at(1, 0) isEqual:@""] && [at(1, 1) isEqual:@""] && [at(1, 2) isEqual:@"dc"], name(@"Delete empties the cells chosen"));
    CloseUndoGroups(w.undoManager);
    [w.undoManager undo];
    Expect([at(1, 0) isEqual:@"t"] && [at(1, 1) isEqual:@"x"], name([NSString stringWithFormat:@"Undo puts them back (%@, %@)", at(1, 0), at(1, 1)]));
    CloseUndoGroups(w.undoManager);
    [w.undoManager redo];
    Expect([at(1, 0) isEqual:@""], name(@"Redo empties them again"));
    Expect(w.undoManager == [panel windowWillReturnUndoManager:w], name(@"the panel has its own undo"));

    // Emptying empty cells, or pasting the same values, adds nothing to Undo; only the cells that change are undone.
    CloseUndoGroups(w.undoManager);
    [panel setValues:@[@[@"", @"0"]] atRow:14 shownColumn:0];
    CloseUndoGroups(w.undoManager);
    [table selectRow:14 column:1 extending:NO];
    Key(w, @"V", 9); Key(w, @"\r", 36);
    CloseUndoGroups(w.undoManager);
    [table selectRows:NSMakeRange(14, 1) columns:NSMakeRange(0, 1)];
    Key(w, @"\x7f", 51);
    CloseUndoGroups(w.undoManager);
    [w.undoManager undo];
    Expect([at(14, 1) isEqual:@"0"], name([@"Delete in an empty cell adds nothing to Undo: one Undo takes V back: " stringByAppendingString:at(14, 1)]));
    CloseUndoGroups(w.undoManager);
    [w.undoManager redo];
    CloseUndoGroups(w.undoManager);
    [table.pasteboard clearContents];
    [table.pasteboard setString:@"\tV" forType:NSPasteboardTypeString];
    [table selectRow:14 column:0 extending:NO];
    [table paste:nil];
    CloseUndoGroups(w.undoManager);
    [w.undoManager undo];
    Expect([at(14, 1) isEqual:@"0"], name(@"pasting the same values adds nothing to Undo"));
    CloseUndoGroups(w.undoManager);
    [w.undoManager redo];
    [panel setValues:@[@[@"p", @"q"]] atRow:15 shownColumn:0];
    CloseUndoGroups(w.undoManager);
    [table selectRows:NSMakeRange(14, 2) columns:NSMakeRange(0, 2)];
    Key(w, @"\x7f", 51);
    CloseUndoGroups(w.undoManager);
    [w.undoManager undo];
    Expect([at(14, 0) isEqual:@""] && [at(14, 1) isEqual:@"V"] && [at(15, 0) isEqual:@"p"] && [at(15, 1) isEqual:@"q"], name(@"a range partly empty is put back by one Undo"));
    CloseUndoGroups(w.undoManager);
    [w.undoManager redo];
    Expect([at(15, 0) isEqual:@""] && [at(14, 1) isEqual:@""], name(@"and emptied again by Redo"));

    // Copy and paste tab separated text, as spreadsheets do.
    CloseUndoGroups(w.undoManager);
    [panel setValues:@[@[@"1", @"2"], @[@"3", @"a\tb"]] atRow:0 shownColumn:0];
    [table selectRows:NSMakeRange(0, 2) columns:NSMakeRange(0, 2)];
    [table copy:nil];
    Expect([[table.pasteboard stringForType:NSPasteboardTypeString] isEqual:@"1\t2\n3\t\"a\tb\""], name([@"Copy gives tab separated text: " stringByAppendingString:[table.pasteboard stringForType:NSPasteboardTypeString] ?: @"nothing"]));
    [table selectRow:4 column:1 extending:NO];
    CloseUndoGroups(w.undoManager);
    [table paste:nil];
    Expect([at(4, 1) isEqual:@"1"] && [at(4, 2) isEqual:@"2"] && [at(5, 1) isEqual:@"3"] && [at(5, 2) isEqual:@"a\tb"] && NSEqualRanges(table.selectedRows, NSMakeRange(4, 2)) && NSEqualRanges(table.selectedColumns, NSMakeRange(1, 2)),
           name(@"Paste puts the cells in place and chooses them"));
    [table.pasteboard clearContents];
    [table.pasteboard setString:@"p\t\"q\"\"r\"\r\ns\r\n" forType:NSPasteboardTypeString];
    [table selectRow:6 column:0 extending:NO];
    CloseUndoGroups(w.undoManager);
    [table paste:nil];
    Expect([at(6, 0) isEqual:@"p"] && [at(6, 1) isEqual:@"q\"r"] && [at(7, 0) isEqual:@"s"], name(@"Paste reads quotes and Windows line ends"));
    [table.pasteboard clearContents];
    [table.pasteboard setString:@"7" forType:NSPasteboardTypeString];
    [table selectRows:NSMakeRange(8, 2) columns:NSMakeRange(0, 2)];
    CloseUndoGroups(w.undoManager);
    [table paste:nil];
    Expect([at(8, 0) isEqual:@"7"] && [at(9, 1) isEqual:@"7"], name(@"one value fills the range chosen"));
    CloseUndoGroups(w.undoManager);
    [w.undoManager undo];
    Expect([at(8, 0) isEqual:@"0"] && [at(9, 1) isEqual:@"0"], name(@"Undo takes a paste back"));
    [table selectRows:NSMakeRange(4, 1) columns:NSMakeRange(1, 1)];
    CloseUndoGroups(w.undoManager);
    [table cut:nil];
    Expect([at(4, 1) isEqual:@""] && [[table.pasteboard stringForType:NSPasteboardTypeString] isEqual:@"1"], name(@"Cut copies and empties"));
    // Empty cells are copied and pasted as they are, also at the end.
    [panel setValues:@[@[@"OLD", @"OLD", @""], @[@"OLD", @"x", @""]] atRow:10 shownColumn:0];
    [table selectRows:NSMakeRange(10, 1) columns:NSMakeRange(2, 1)];
    [table copy:nil];
    [table selectRow:10 column:0 extending:NO];
    CloseUndoGroups(w.undoManager);
    [table paste:nil];
    Expect([at(10, 0) isEqual:@""], name([@"an empty cell pasted empties the cell: " stringByAppendingString:at(10, 0)]));
    [table selectRows:NSMakeRange(10, 2) columns:NSMakeRange(2, 1)];
    [table copy:nil];
    [table selectRow:10 column:1 extending:NO];
    [table paste:nil];
    Expect([at(10, 1) isEqual:@""] && [at(11, 1) isEqual:@""], name(@"a range ending with an empty cell is pasted whole"));
    [table.pasteboard clearContents];
    [table.pasteboard setString:@"t\tu" forType:NSPasteboardTypeString];
    [table selectRow:11 column:0 extending:NO];
    [table paste:nil];
    Expect([at(11, 0) isEqual:@"t"] && [at(11, 1) isEqual:@"u"], name(@"text from other applications is pasted after a copy in the panel"));
    // Clear, Identity and Zero can be undone.
    NSMatrix *modify = [panel valueForKey:@"matmod"];
    CloseUndoGroups(w.undoManager);
    [modify selectCellWithTag:2]; [panel resetMatrix:modify];
    Expect([at(0, 0) isEqual:@"0"], name(@"Zero"));
    CloseUndoGroups(w.undoManager);
    [w.undoManager undo];
    Expect([at(0, 0) isEqual:@"1"], name(@"Undo takes Zero back"));

    // Clicks: a cell, Shift, a double click; the header of a column; only the row numbers drag rows.
    [w makeFirstResponder:table];
    Click(table, tc(1), 2, 1, 0);
    Expect(table.activeRow == 2 && table.activeColumn == 1 && table.currentEditor == nil, name(@"a click chooses a cell"));
    Click(table, tc(2), 3, 1, NSEventModifierFlagShift);
    Expect(table.activeRow == 2 && table.activeColumn == 1 && NSEqualRanges(table.selectedRows, NSMakeRange(2, 2)) && NSEqualRanges(table.selectedColumns, NSMakeRange(1, 2)), name(@"Shift-click chooses a range"));
    Click(table, tc(0), 1, 2, 0);
    Expect(table.currentEditor != nil && table.activeRow == 1 && table.activeColumn == 0, name(@"a double click edits the cell"));
    Click(table, tc(1), 1, 1, 0);
    Expect(table.currentEditor == nil && table.activeColumn == 1, name(@"a click elsewhere ends editing"));
    [table.delegate tableView:table didClickTableColumn:table.matrixColumns[2]];
    Expect(NSEqualRanges(table.selectedColumns, NSMakeRange(2, 1)) && table.selectedRows.length == (NSUInteger)panel.gridRows, name(@"a click on a column header chooses the column"));
    [table.delegate tableView:table didClickTableColumn:table.tableColumns[0]];
    Expect(table.selectedColumns.length == (NSUInteger)panel.gridColumns && table.selectedRows.length == (NSUInteger)panel.gridRows, name(@"a click above the row numbers chooses every cell"));
    NSRect numberCell = [table frameOfCellAtColumn:0 row:2], valueCell = [table frameOfCellAtColumn:tc(0) row:2];
    NSIndexSet *two = [NSIndexSet indexSetWithIndex:2];
    Expect([table canDragRowsWithIndexes:two atPoint:NSMakePoint(NSMidX(numberCell), NSMidY(numberCell))] && ![table canDragRowsWithIndexes:two atPoint:NSMakePoint(NSMidX(valueCell), NSMidY(valueCell))],
           name(@"rows are dragged by their numbers only"));
    Expect(table.verticalMotionCanBeginDrag, name(@"a row number can be dragged up or down"));

    // The order and widths of the columns are kept, also of columns added later.
    {
        NSTextField *cf = [panel valueForKey:@"htf"];
        cf.integerValue = 14; [panel resizeMatrix:cf];
        NSInteger index = [table columnWithIdentifier:@"13"];
        [table moveColumn:index toColumn:[table.tableColumns indexOfObject:table.matrixColumns[0]]];
        table.matrixColumns[0].width = 137;
        NSWindow *w2 = nil;
        TSMatrixPanelController *again = Load(TSMatrixPanelController.class, path, &w2);
        TSMatrixTableView *table2 = [again valueForKey:@"matrixtable"];
        Expect([table2.matrixColumns[0].identifier isEqual:@"13"] && table2.matrixColumns[0].width == 137 && [table2.matrixColumns[1].identifier isEqual:table.matrixColumns[1].identifier],
               name([NSString stringWithFormat:@"a panel made again keeps the 14th column first, 137 wide (%@, %.0f)", table2.matrixColumns[0].identifier, table2.matrixColumns[0].width]));
        Expect([table2.tableColumns[0].identifier isEqual:TSMatrixRowNumberColumn], name(@"the row numbers stay first"));
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"MatrixPanelColumns"];
    }

    // The fields for other delimiters keep what was typed when they are turned off.
    NSMatrix *open = [panel valueForKey:@"brselop"], *environment = [panel valueForKey:@"envsel"];
    NSTextField *other = [panel valueForKey:@"brtfop"];
    [open selectCellWithTag:5]; [panel brselChange:open];
    Expect(other.isEnabled, name(@"the field for another delimiter is on with its choice"));
    [w makeFirstResponder:other]; Key(w, @"z", 6);
    [open selectCellWithTag:0]; [panel brselChange:open];
    Expect(!other.isEnabled && [other.stringValue isEqual:@"z"], name([@"another choice turns the field off and keeps what was typed: " stringByAppendingString:other.stringValue]));
    [environment selectCellWithTag:1]; [panel envselChange:environment];
    [environment selectCellWithTag:0]; [panel envselChange:environment];
    Expect(!other.isEnabled && [other.stringValue isEqual:@"z"], name(@"going to tabular and back leaves the field off while its choice is not chosen"));
    [open selectCellWithTag:5]; [panel brselChange:open];
    Expect(other.isEnabled && [other.stringValue isEqual:@"z"], name(@"choosing it again turns the field on with what was typed"));
    [w makeFirstResponder:other]; Key(w, @"y", 16);
    [environment selectCellWithTag:1]; [panel envselChange:environment];
    Expect(!other.isEnabled && [other.stringValue hasSuffix:@"y"], name([@"tabular keeps what is being typed: " stringByAppendingString:other.stringValue]));
}

static void CheckLaTeXPanel(NSString *language, NSString *path, Listener *listener, BOOL outlinesOnHover) {
    [NSUserDefaults.standardUserDefaults setObject:outlinesOnHover ? @"YES" : @"NO" forKey:@"LPanelOutlines"];
    NSWindow *w = nil;
    TSLaTeXPanelController *panel = Load(TSLaTeXPanelController.class, path, &w);
    if (!panel) { Expect(NO, [NSString stringWithFormat:@"%@ LaTeX panel loads", language]); return; }
    NSString *(^name)(NSString *) = ^(NSString *what) { return [NSString stringWithFormat:@"%@ LaTeX panel%@: %@", language, outlinesOnHover ? @"" : @" (LPanelOutlines NO)", what]; };
    NSMutableArray<NSTabView *> *pages = [NSMutableArray array];
    NSMutableArray<NSSegmentedControl *> *choosers = [NSMutableArray array];
    for (NSView *v in w.contentView.subviews) {
        if ([v isKindOfClass:NSTabView.class]) [pages addObject:(NSTabView *)v];
        if ([v isKindOfClass:NSSegmentedControl.class]) [choosers addObject:(NSSegmentedControl *)v];
    }
    Expect(pages.count == 2 && choosers.count == 2, name(@"two groups, each with a segmented control"));
    CheckNoPlaceholders(w, language, name(@"on every page"));
    [pages sortUsingComparator:^NSComparisonResult(NSView *a, NSView *b) { return NSMaxY(a.frame) > NSMaxY(b.frame) ? NSOrderedAscending : NSOrderedDescending; }];
    [choosers sortUsingComparator:^NSComparisonResult(NSView *a, NSView *b) { return NSMaxY(a.frame) > NSMaxY(b.frame) ? NSOrderedAscending : NSOrderedDescending; }];
    for (NSUInteger i = 0; i < 2 && pages.count == 2 && choosers.count == 2; i++) {
        NSTabView *page = pages[i]; NSSegmentedControl *chooser = choosers[i];
        Expect(page.tabViewType == NSNoTabsNoBorder, name(@"the groups have no tab view frame"));
        Expect(chooser.segmentCount == page.numberOfTabViewItems && chooser.selectedSegment == 0 && [page.selectedTabViewItem isEqual:page.tabViewItems[0]],
               name(@"each group opens at its first page"));
        Expect(NSMinY(chooser.frame) > NSMaxY(page.frame), name(@"the segmented control is above its group"));
        for (NSInteger s = 0; s < chooser.segmentCount; s++) {
            Expect([[chooser labelForSegment:s] isEqual:page.tabViewItems[s].label], name(@"the segments are named as the pages"));
            chooser.selectedSegment = s;
            [chooser sendAction:chooser.action to:chooser.target];
            Expect([page indexOfTabViewItem:page.selectedTabViewItem] == s, name([NSString stringWithFormat:@"segment %ld shows page %ld", (long)s, (long)s]));
        }
        chooser.selectedSegment = 0; [chooser sendAction:chooser.action to:chooser.target];
    }
    NSDictionary *completion = [NSDictionary dictionaryWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel/completion.plist"]];
    // Every kind of button posts what it did before.
    struct { const char *outlet, *action, *key; NSInteger tag, index; } buttons[] = {
        {"environbuttonmatrix", "putenvironments:", "Environments", 0, 0},
        {"typefacebuttonmatrix", "puttypeface:", "Typeface", 2, 2},
        {"functionsbuttonmatrix", "putfunctions1:", "Functions1", 5, 5},
        {"mathbuttonmatrix", "putmath:", "Math", 7, 7},
        {"symbolsbuttonmatrix", "putsymbols:", "Symbols", 12, 12},
        {"greekbuttonmatrix", "putgreek:", "Greek", 44, 30},
        {"intlbuttonmatrix", "putintl:", "International", 44, 35},
        {"custombuttonmatrix", "putcustomized:", "Customized", 1, 3},
    };
    for (size_t i = 0; i < sizeof buttons / sizeof buttons[0]; i++) {
        NSMatrix *m = [panel valueForKey:@(buttons[i].outlet)];
        [m selectCellWithTag:buttons[i].tag];
        [listener.posted removeAllObjects];
        ((void (*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(@(buttons[i].action)), m);
        NSString *expected = [completion[@(buttons[i].key)] objectAtIndex:buttons[i].index];
        Expect([listener.posted.lastObject isEqual:expected], name([NSString stringWithFormat:@"%s posts %@", buttons[i].action, expected]));
    }
    // The custom buttons are outlined and the others stay empty. The titles completion.plist came with name the
    // command in words: those buttons show the command they insert.
    NSMatrix *custom = [panel valueForKey:@"custombuttonmatrix"];
    NSArray *customized = completion[@"Customized"];
    NSArray<NSString *> *customNames = @[@"\\section", @"\\subsection", @"\\subsubsection", @"\\section*", @"\\subsection*",
                                         @"\\subsubsection*", @"\\href", @"\\footnote", @"\\author", @"\\title", @"\\date", @"\\maketitle"];
    Expect(customized.count == customNames.count * 2, name(@"completion.plist has the 12 custom commands it came with"));
    for (NSInteger tag = 0; tag < 16; tag++) {
        NSButtonCell *cell = [custom cellWithTag:tag];
        BOOL used = tag < (NSInteger)customized.count / 2;
        NSString *shown = used && tag < (NSInteger)customNames.count ? customNames[tag] : @"";
        Expect(used ? ([cell.title isEqual:shown] && cell.isBordered && cell.isEnabled) : !cell.isBordered,
               name([NSString stringWithFormat:@"custom button %ld %@ (%@)", (long)tag, used ? shown : @"stays empty", cell.title]));
    }
    // Every button shows its frame only under the pointer unless LPanelOutlines is NO, with rounded corners;
    // the words and text symbols are in the color of text, not in the gray of a title whose frame is hidden.
    for (NSString *outlet in @[@"environbuttonmatrix", @"typefacebuttonmatrix", @"functionsbuttonmatrix", @"greekbuttonmatrix", @"custombuttonmatrix", @"mathbuttonmatrix"]) {
        NSButtonCell *cell = [[panel valueForKey:outlet] cellWithTag:0];
        Expect(!cell.showsBorderOnlyWhileMouseInside && cell.isBordered && [cell isKindOfClass:NSClassFromString(@"TSLaTeXPanelButtonCell")],
               name([outlet stringByAppendingString:@" draw their own rounded frame, not AppKit's frame under the pointer"]));
        if (cell.title.length)
            Expect([[cell.attributedTitle attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] isEqual:NSColor.labelColor], name([outlet stringByAppendingString:@" are in the color of text"]));
    }
    // The panel, not AppKit, shows a button's frame under the pointer: after a page was hidden and shown again,
    // AppKit no longer said that the pointer had left a button, and the buttons the pointer had passed over stayed
    // filled. A button fills its frame only where the pointer is when it is drawn, and a matrix is drawn again as
    // the pointer enters it, moves over it and leaves it. With LPanelOutlines NO the frame is an outline all the
    // time, and the pointer changes nothing. The panel stays off screen; the window is made to say that it is
    // visible and where the pointer is.
    {
        Class original = object_getClass(w);
        NSString *fakeName = [@"TSPointerTest" stringByAppendingString:NSStringFromClass(original)];
        Class fake = NSClassFromString(fakeName);
        if (fake == Nil) {
            fake = objc_allocateClassPair(original, [fakeName cStringUsingEncoding:NSUTF8StringEncoding] ?: "TSPointerTestPanel", 0);
            class_addMethod(fake, @selector(isVisible), imp_implementationWithBlock(^BOOL(__unused id me) { return YES; }), "c@:");
            class_addMethod(fake, @selector(mouseLocationOutsideOfEventStream), imp_implementationWithBlock(^NSPoint(__unused id me) { return gPointer; }), "{CGPoint=dd}@:");
            objc_registerClassPair(fake);
        }
        object_setClass(w, fake);
        // The page of each group is chosen as the user does, with its segmented control, after the other pages of
        // the group were shown.
        for (NSString *outlet in @[@"environbuttonmatrix", @"typefacebuttonmatrix", @"functionsbuttonmatrix", @"mathbuttonmatrix", @"symbolsbuttonmatrix", @"greekbuttonmatrix", @"intlbuttonmatrix", @"custombuttonmatrix"]) {
            NSMatrix *matrix = [panel valueForKey:outlet];
            NSUInteger group = NSNotFound; NSInteger index = -1;
            for (NSUInteger g = 0; g < pages.count; g++)
                for (NSInteger i = 0; i < pages[g].numberOfTabViewItems; i++) {
                    NSView *view = [pages[g] tabViewItemAtIndex:i].view;
                    if (view && [matrix isDescendantOf:view]) { group = g; index = i; }
                }
            if (group == NSNotFound || group >= choosers.count) { Expect(NO, name([outlet stringByAppendingString:@" is on a page"])); continue; }
            NSSegmentedControl *chooser = choosers[group];
            for (NSInteger i = 0; i < chooser.segmentCount; i++) { chooser.selectedSegment = i; [chooser sendAction:chooser.action to:chooser.target]; }
            chooser.selectedSegment = index; [chooser sendAction:chooser.action to:chooser.target];
            Expect(matrix.window == w, name([outlet stringByAppendingString:@" is shown on its page"]));
            NSButtonCell *first = [matrix cellWithTag:1], *second = [matrix cellWithTag:2];
            NSInteger r1 = 0, c1 = 0, r2 = 0, c2 = 0;
            [matrix getRow:&r1 column:&c1 ofCell:first];
            [matrix getRow:&r2 column:&c2 ofCell:second];
            NSRect f1 = [matrix cellFrameAtRow:r1 column:c1], f2 = [matrix cellFrameAtRow:r2 column:c2];
            // A point inside each frame, away from the title or picture in its middle.
            NSPoint p1 = NSMakePoint(NSMinX(f1) + 4, NSMidY(f1)), p2 = NSMakePoint(NSMinX(f2) + 4, NSMidY(f2));
            NSPoint away = [matrix convertPoint:NSMakePoint(NSMaxX(matrix.bounds) + 40, NSMaxY(matrix.bounds) + 40) toView:nil];
            NSUInteger (^alphaAt)(NSPoint) = ^NSUInteger(NSPoint where) {
                NSBitmapImageRep *bitmap = [matrix bitmapImageRepForCachingDisplayInRect:matrix.bounds];
                [matrix cacheDisplayInRect:matrix.bounds toBitmapImageRep:bitmap];
                CGFloat scale = bitmap.pixelsWide / NSWidth(matrix.bounds);
                NSInteger y = (NSInteger)((matrix.isFlipped ? where.y : NSHeight(matrix.bounds) - where.y) * scale);
                NSUInteger pixel[4] = {0};
                [bitmap getPixel:pixel atX:(NSInteger)(where.x * scale) y:y];
                return pixel[3];
            };
            struct { NSPoint pointer; BOOL fill1, fill2; const char *what; } steps[] = {
                {[matrix convertPoint:p1 toView:nil], YES, NO, "the button under the pointer is filled, its neighbour is not"},
                {[matrix convertPoint:p2 toView:nil], NO, YES, "the pointer moved to the neighbour: only the neighbour is filled"},
                {away, NO, NO, "the pointer left the matrix: no button is filled"}};
            for (int s = 0; s < 3; s++) {
                gPointer = steps[s].pointer;
                NSUInteger a1 = alphaAt(p1), a2 = alphaAt(p2);
                if (outlinesOnHover)
                    Expect((a1 != 0) == steps[s].fill1 && (a2 != 0) == steps[s].fill2,
                           name([NSString stringWithFormat:@"%@: %s (%lu, %lu)", outlet, steps[s].what, (unsigned long)a1, (unsigned long)a2]));
                else
                    Expect(a1 == 0 && a2 == 0, name([NSString stringWithFormat:@"%@: with outlines all the time the pointer fills no button (%lu, %lu)", outlet, (unsigned long)a1, (unsigned long)a2]));
            }
            first.highlighted = YES;
            Expect(alphaAt(p1) != 0, name([outlet stringByAppendingString:@": a pressed button is filled"]));
            first.highlighted = NO;
            NSTrackingArea *tracking = nil;
            for (NSTrackingArea *area in matrix.trackingAreas)
                if ((area.options & NSTrackingMouseMoved) && (area.options & NSTrackingMouseEnteredAndExited) && !(area.options & NSTrackingInVisibleRect) && NSEqualRects(area.rect, matrix.bounds) && area.owner != nil && area.owner != panel && area.userInfo == nil) tracking = area;
            Expect((tracking != nil) == outlinesOnHover, name([outlet stringByAppendingString:outlinesOnHover ? @" has a tracking area for the pointer over its own bounds, owned by its own watcher" : @" follows no pointer when its outlines show all the time"]));
            NSEventType types[] = {NSEventTypeMouseEntered, NSEventTypeMouseMoved, NSEventTypeMouseExited};
            SEL selectors[] = {@selector(mouseEntered:), @selector(mouseMoved:), @selector(mouseExited:)};
            for (int t = 0; t < 3 && tracking; t++) {
                NSPoint inside = [matrix convertPoint:p1 toView:nil];
                NSEvent *event = types[t] == NSEventTypeMouseMoved
                    ? [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:inside modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:0 pressure:0]
                    : [NSEvent enterExitEventWithType:types[t] location:inside modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil eventNumber:0 trackingNumber:0 userData:NULL];
                matrix.needsDisplay = NO;
                BOOL raised = NO;
                @try { ((void (*)(id, SEL, NSEvent *))objc_msgSend)(tracking.owner, selectors[t], event); }
                @catch (NSException *e) { raised = YES; }
                Expect(!raised && matrix.needsDisplay, name([NSString stringWithFormat:@"%@ is drawn again on %@", outlet, NSStringFromSelector(selectors[t])]));
            }
            chooser.selectedSegment = 0; [chooser sendAction:chooser.action to:chooser.target];
        }
        object_setClass(w, original);
    }
    // Each environment button shows the name of the environment it begins, as completion.plist says; the one
    // that takes the name from the selection shows \begin{…}.
    {
        NSArray<NSString *> *names = @[@"itemize", @"enumerate", @"description", @"cases", @"figure", @"center", @"align", @"tabbing",
                                       @"table", @"tabular", @"array", @"pmatrix", @"equation", @"displaymath", @"eqnarray", @"\\begin{…}"];
        NSMatrix *environments = [panel valueForKey:@"environbuttonmatrix"];
        for (NSUInteger tag = 0; tag < names.count; tag++)
            Expect([[environments cellWithTag:tag].title isEqual:names[tag]] && [((NSButtonCell *)[environments cellWithTag:tag]).attributedTitle.string isEqual:names[tag]],
                   name([NSString stringWithFormat:@"environment button %lu shows %@ (%@)", (unsigned long)tag, names[tag], [environments cellWithTag:tag].title]));
    }
    // Each typeface button shows the command it inserts, as completion.plist says.
    {
        NSArray<NSString *> *names = @[@"\\emph", @"\\textrm", @"\\textbf", @"\\textit", @"\\textsc", @"\\textsl", @"\\textmd",
                                       @"\\textsf", @"\\mathbf", @"\\mathcal", @"\\mathbb", @"\\mathrm", @"\\texttt", @"\\verb"];
        NSMatrix *typefaces = [panel valueForKey:@"typefacebuttonmatrix"];
        for (NSUInteger tag = 0; tag < names.count; tag++)
            Expect([[typefaces cellWithTag:tag].title isEqual:names[tag]] && [((NSButtonCell *)[typefaces cellWithTag:tag]).attributedTitle.string isEqual:names[tag]],
                   name([NSString stringWithFormat:@"typeface button %lu shows %@ (%@)", (unsigned long)tag, names[tag], [typefaces cellWithTag:tag].title]));
    }
    // Every Math, Symbols and Greek button shows the picture of what it inserts, as TeX sets it, with no title,
    // and VoiceOver reads what it inserts: \varepsilon, \vartheta, \varrho and \varsigma are not shown as
    // other letters, and the delimiters of the Symbols page are pictures too.
    struct { const char *outlet, *key, *prefix; NSInteger firstTag, lastTag, shift; } pictures[] = {
        {"mathbuttonmatrix", "Math", "m", 0, 54, 0},
        {"symbolsbuttonmatrix", "Symbols", "s", 0, 54, 0},
        {"greekbuttonmatrix", "Greek", "g", 0, 29, 0},
        {"greekbuttonmatrix", "Greek", "g", 44, 54, 14},
    };
    for (size_t i = 0; i < sizeof pictures / sizeof pictures[0]; i++) {
        NSMatrix *m = [panel valueForKey:@(pictures[i].outlet)];
        NSArray *commands = completion[@(pictures[i].key)];
        for (NSInteger tag = pictures[i].firstTag; tag <= pictures[i].lastTag; tag++) {
            NSButtonCell *cell = [m cellWithTag:tag];
            NSInteger index = tag - pictures[i].shift;
            NSString *picture = [NSString stringWithFormat:@"%s%ld", pictures[i].prefix, (long)index + 1];
            NSString *command = [[commands[index] stringByReplacingOccurrencesOfString:@"#SEL#" withString:@""] stringByReplacingOccurrencesOfString:@"#INS#" withString:@""];
            Expect([cell.image.name isEqual:picture] && cell.title.length == 0 && cell.imagePosition == NSImageOnly && [cell.accessibilityLabel isEqual:command],
                   name([NSString stringWithFormat:@"%s button %ld shows %@ and is read as %@", pictures[i].key, (long)tag, picture, command]));
        }
    }
    // The empty set button offers \varnothing as another shape: a click inserts the shape chosen, the menu of its
    // corner (here its VoiceOver actions, which choose the same way) chooses a shape, which the button then shows
    // and LaTeXPanelShapes keeps; choosing \emptyset again forgets the choice. A saved value that is no shape
    // counts as \emptyset.
    {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSMatrix *math = [panel valueForKey:@"mathbuttonmatrix"];
        NSButtonCell *cell = [math cellWithTag:6];
        NSString *own = completion[@"Math"][6];
        void (^click)(void) = ^{ [listener.posted removeAllObjects]; [math selectCellWithTag:6]; [panel putmath:math]; };
        Expect([NSStringFromClass(cell.class) isEqual:@"TSLaTeXPanelVariantButtonCell"] && cell.accessibilityCustomActions.count == 2
               && [cell.accessibilityCustomActions[0].name isEqual:own] && [cell.accessibilityCustomActions[1].name isEqual:@"\\varnothing"],
               name(@"the empty set button offers \\emptyset and \\varnothing"));
        click();
        Expect([listener.posted.lastObject isEqual:own] && [cell.image.name isEqual:@"m7"], name(@"the empty set button inserts \\emptyset at first"));
        [listener.posted removeAllObjects];
        cell.accessibilityCustomActions[1].handler();
        Expect([listener.posted.lastObject isEqual:@"\\varnothing"] && [cell.image.name isEqual:@"m7v2"] && cell.image != nil
               && [cell.accessibilityLabel isEqual:@"\\varnothing"] && [[defaults dictionaryForKey:@"LaTeXPanelShapes"][@"emptyset"] isEqual:@1],
               name(@"choosing \\varnothing inserts it, shows it and keeps it"));
        click();
        Expect([listener.posted.lastObject isEqual:@"\\varnothing"], name(@"the empty set button then inserts \\varnothing"));
        [listener.posted removeAllObjects];
        cell.accessibilityCustomActions[0].handler();
        Expect([listener.posted.lastObject isEqual:own] && [cell.image.name isEqual:@"m7"] && [cell.accessibilityLabel isEqual:own]
               && [defaults dictionaryForKey:@"LaTeXPanelShapes"][@"emptyset"] == nil, name(@"choosing \\emptyset again forgets the choice"));
        for (id saved in @[@5, @"1", @-1]) {
            [defaults setObject:@{@"emptyset": saved} forKey:@"LaTeXPanelShapes"];
            click();
            Expect([listener.posted.lastObject isEqual:own], name([NSString stringWithFormat:@"a saved shape %@ counts as \\emptyset", saved]));
        }
        [defaults removeObjectForKey:@"LaTeXPanelShapes"];
    }
    // Every button with other shapes: 23 of them, each offering its own command first. Choosing each shape inserts
    // it, shows its picture (the button's own with v and the number of the shape) and makes a click insert it;
    // choosing the button's own again leaves nothing kept.
    {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSInteger count = 0;
        struct { const char *outlet, *action, *key, *prefix; NSInteger shift; } groups[] = {
            {"mathbuttonmatrix", "putmath:", "Math", "m", 0},
            {"symbolsbuttonmatrix", "putsymbols:", "Symbols", "s", 0},
            {"greekbuttonmatrix", "putgreek:", "Greek", "g", 14},
        };
        for (size_t g = 0; g < 3; g++) {
            NSMatrix *m = [panel valueForKey:@(groups[g].outlet)];
            for (NSButtonCell *cell in m.cells) {
                if (![NSStringFromClass(cell.class) isEqual:@"TSLaTeXPanelVariantButtonCell"]) continue;
                count++;
                NSInteger tag = cell.tag, entry = tag > 29 ? tag - groups[g].shift : tag;
                NSString *own = completion[@(groups[g].key)][entry];
                NSArray<NSAccessibilityCustomAction *> *actions = cell.accessibilityCustomActions;
                Expect(actions.count >= 2 && [actions[0].name isEqual:own], name([NSString stringWithFormat:@"%@ offers its own command first", own]));
                for (NSInteger i = (NSInteger)actions.count - 1; i >= 0; i--) {
                    NSString *picture = i == 0 ? [NSString stringWithFormat:@"%s%ld", groups[g].prefix, (long)entry + 1]
                                               : [NSString stringWithFormat:@"%s%ldv%ld", groups[g].prefix, (long)entry + 1, (long)i + 1];
                    [listener.posted removeAllObjects];
                    actions[i].handler();
                    BOOL chosen = [listener.posted.lastObject isEqual:actions[i].name] && [cell.image.name isEqual:picture] && cell.image != nil
                        && [cell.accessibilityLabel isEqual:actions[i].name];
                    [listener.posted removeAllObjects];
                    [m selectCellWithTag:tag];
                    ((void (*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(@(groups[g].action)), m);
                    Expect(chosen && [listener.posted.lastObject isEqual:actions[i].name],
                           name([NSString stringWithFormat:@"%@: choosing %@ shows %@ and a click inserts it", own, actions[i].name, picture]));
                }
            }
        }
        Expect(count == 23, name([NSString stringWithFormat:@"23 buttons offer other shapes (%ld)", (long)count]));
        Expect([defaults dictionaryForKey:@"LaTeXPanelShapes"].count == 0, name(@"choosing each button's own shape again leaves nothing kept"));
    }
    // The pictures of the symbols in the color of text: dark in light appearance, light in dark appearance,
    // whether or not the application has asked for templates (TSTextView does in dark appearance).
    for (NSString *outlet in @[@"mathbuttonmatrix", @"symbolsbuttonmatrix", @"greekbuttonmatrix"])
    for (NSNumber *template in @[@NO, @YES]) {
        NSButtonCell *symbol = [[panel valueForKey:outlet] cellWithTag:5];
        [panel setIconTemplate:template.boolValue];
        for (NSAppearanceName mode in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            NSAppearance *appearance = [NSAppearance appearanceNamed:mode];
            NSImage *image = symbol.image;
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)image.size.width * 2 pixelsHigh:(NSInteger)image.size.height * 2
                                                                         bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            [appearance performAsCurrentDrawingAppearance:^{ [image drawInRect:NSMakeRect(0, 0, rep.pixelsWide, rep.pixelsHigh)]; }];
            [NSGraphicsContext restoreGraphicsState];
            CGFloat darkest = 1, lightest = 0;
            for (NSInteger y = 0; y < rep.pixelsHigh; y++) for (NSInteger x = 0; x < rep.pixelsWide; x++) {
                NSColor *c = [rep colorAtX:x y:y];
                if (c.alphaComponent < 0.9) continue;
                CGFloat g = [[c colorUsingColorSpace:NSColorSpace.genericGrayColorSpace] whiteComponent];
                darkest = MIN(darkest, g); lightest = MAX(lightest, g);
            }
            BOOL dark = [mode isEqual:NSAppearanceNameDarkAqua];
            Expect(dark ? lightest > 0.9 : darkest < 0.1, name([NSString stringWithFormat:@"a symbol of %@ is drawn %@ in %@ appearance%@", outlet, dark ? @"white" : @"black", dark ? @"dark" : @"light", template.boolValue ? @" after setIconTemplate:YES" : @""]));
        }
    }
}

// A user who changes what an environment, typeface or custom button inserts sees the new environment or command on
// the button; a button whose text begins with neither keeps its own title, one whose environment comes from the
// selection shows \begin{…}, and a custom button keeps a title the user gave it.
// The document controller of the test: it records the own text files it is asked to open.
@interface RecordingOpener : NSDocumentController <TSOwnTextFileOpening>
@property (strong) NSMutableArray<NSURL *> *opened;
@end
@implementation RecordingOpener
- (void)openOwnTextFileAtURL:(NSURL *)url completionHandler:(void (^)(NSDocument *))completionHandler {
    if (!self.opened) self.opened = [NSMutableArray array];
    [self.opened addObject:url];
}
@end

// Waits for the panel to take a change of completion.plist, as it does by itself when the folder changes.
static BOOL WaitFor(BOOL (^done)(void)) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!done() && [until timeIntervalSinceNow] > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    return done();
}

static void CheckChangedEnvironments(NSString *path) {
    NSString *file = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel/completion.plist"];
    NSData *saved = [NSData dataWithContentsOfFile:file];
    NSMutableDictionary *completion = [[NSDictionary dictionaryWithContentsOfFile:file] mutableCopy];
    NSMutableArray *environments = [completion[@"Environments"] mutableCopy];
    environments[4] = @"\\begin{wrapfigure}{r}{3cm}\n#SEL#\n\\end{wrapfigure}";
    environments[5] = @"\\centering #SEL#";
    environments[6] = @"\\begin{#INS#}\n\\end{}";
    environments[7] = @"\\begin{}\n\\end{}";
    environments[8] = @"% a table\n#SEL#";
    environments[9] = @"  \n\t\\begin{longtable}{ll}\n#SEL#\n\\end{longtable}";
    completion[@"Environments"] = environments;
    NSMutableArray *typefaces = [completion[@"Typeface"] mutableCopy];
    typefaces[0] = @"\\underline{#SEL##INS#}";
    typefaces[1] = @"{\\rmfamily #SEL##INS#}";
    typefaces[2] = @"\\verb|\\begin{x}|";
    typefaces[3] = @"% \\begin{ghost}\n\\textbf{x}";
    typefaces[4] = @"\\section{Guide}\n\\begin{itemize}";
    typefaces[5] = @"\\café{x}";
    typefaces[6] = @"\\text_uppercase:n{x}";
    typefaces[7] = @"\\DeclareExpandableDocumentCommandWithAVeryLongName{x}";
    typefaces[9] = @"\\foo@@\u03bb{x}";
    typefaces[10] = @"\\foo*bar";
    typefaces[11] = @"\\my@macro*{x}";
    completion[@"Typeface"] = typefaces;
    NSMutableArray *customized = [completion[@"Customized"] mutableCopy];
    customized[1] = @"\\chapter{#SEL##INS#}";
    customized[2] = @"My title";
    customized[23] = @"Plain text";
    customized[4] = @"Title";
    customized[5] = @"\\subtitle{#SEL#}";
    [customized addObjectsFromArray:@[@"Title", @"\\subtitle{#SEL#}"]];
    completion[@"Customized"] = customized;
    [completion writeToFile:file atomically:YES];
    [NSUserDefaults.standardUserDefaults setObject:@"YES" forKey:@"LPanelOutlines"];
    // The application's own copy, which a file that cannot be used is compared with and replaced by.
    NSString *bundledFolder = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"TeXShop/LatexPanel"];
    [NSFileManager.defaultManager createDirectoryAtPath:bundledFolder withIntermediateDirectories:YES attributes:nil error:NULL];
    [saved writeToFile:[bundledFolder stringByAppendingPathComponent:@"completion.plist"] atomically:YES];
    NSWindow *w = nil;
    TSLaTeXPanelController *panel = Load(TSLaTeXPanelController.class, path, &w);
    NSMatrix *matrix = [panel valueForKey:@"environbuttonmatrix"];
    NSString *kept = [matrix cellWithTag:8].title;
    Expect([[matrix cellWithTag:4].title isEqual:@"wrapfigure"], @"a changed environment button shows its new environment");
    Expect([kept isEqual:@"Table"], [NSString stringWithFormat:@"a button whose text begins with no environment or command keeps the title of the Base nib (%@)", kept]);
    Expect([[matrix cellWithTag:5].title isEqual:@"\\centering"], @"an environment button whose text begins with a command shows the command");
    Expect([[matrix cellWithTag:7].title isEqual:@"\\begin{…}"], @"a button whose environment has an empty name shows \\begin{…}");
    Expect([[matrix cellWithTag:6].title isEqual:@"\\begin{…}"], @"a button whose environment has no name shows \\begin{…}");
    Expect([[matrix cellWithTag:0].title isEqual:@"itemize"], @"the other environment buttons are unchanged");
    NSMatrix *typeface = [panel valueForKey:@"typefacebuttonmatrix"], *custom = [panel valueForKey:@"custombuttonmatrix"];
    NSString *rm = [typeface cellWithTag:1].title;
    Expect([[typeface cellWithTag:0].title isEqual:@"\\underline"], @"a changed typeface button shows its new command");
    Expect(rm.length > 0 && ![rm hasPrefix:@"\\"], [NSString stringWithFormat:@"a typeface button that begins with no command keeps the title of the Base nib (%@)", rm]);
    struct { NSInteger tag; NSString *shown; const char *what; } leading[] = {
        {2, @"\\verb", "a command at the beginning counts, not an environment quoted after it"},
        {4, @"\\section", "the first command counts, not an environment on a later line"},
        {8, @"\\mathbf", "the other typeface buttons are unchanged"}};
    for (size_t i = 0; i < sizeof leading / sizeof *leading; i++)
        Expect([[typeface cellWithTag:leading[i].tag].title isEqual:leading[i].shown],
               [NSString stringWithFormat:@"typeface %ld: %s (%@)", (long)leading[i].tag, leading[i].what, [typeface cellWithTag:leading[i].tag].title]);
    Expect([[typeface cellWithTag:11].title isEqual:@"\\my@macro*"], @"a command with @ and a star shows all its name");
    for (NSNumber *tag in @[@3, @5, @6, @9, @10]) {
        NSString *title = [typeface cellWithTag:tag.integerValue].title;
        Expect(title.length > 0 && ![title hasPrefix:@"\\"] && ![title isEqual:@"ghost"],
               [NSString stringWithFormat:@"typeface %@ keeps its title: a comment, a command named in other letters or in LaTeX3 names no command (%@)", tag, title]);
    }
    Expect([[matrix cellWithTag:9].title isEqual:@"longtable"], @"an environment after spaces and new lines counts");
    Expect(typeface.cellSize.width <= 180, [NSString stringWithFormat:@"a long command does not make its buttons wider than 180 points (%.0f)", typeface.cellSize.width]);
    Expect([[custom cellWithTag:0].title isEqual:@"\\chapter"], @"a custom button with the title it came with shows its new command");
    Expect([[custom cellWithTag:1].title isEqual:@"My title"], @"a custom button keeps the title the user gave it");
    Expect([[custom cellWithTag:11].title isEqual:@"Maketitle"], @"a custom button whose text begins with no command keeps its title");
    Expect([[custom cellWithTag:2].title isEqual:@"Title"], @"a custom button renamed to another title it came with keeps that title");
    Expect([[custom cellWithTag:12].title isEqual:@"Title"] && [custom cellWithTag:12].isEnabled, @"a custom button added with a title the file came with keeps it");
    Expect([[custom cellWithTag:3].title isEqual:@"\\section*"], @"the other custom buttons are unchanged");

    // The pencil button at the right of the lower group's segmented control opens completion.plist.
    NSArray<NSSegmentedControl *> *choosers = [panel valueForKey:@"pageChoosers"];
    NSButton *edit = [panel valueForKey:@"editButton"];
    RecordingOpener *opener = (RecordingOpener *)NSDocumentController.sharedDocumentController;
    [opener.opened removeAllObjects];
    Expect(edit.superview == w.contentView && !edit.isBordered && edit.image != nil && edit.title.length == 0
           && [edit.toolTip isEqual:edit.accessibilityLabel] && [edit.toolTip hasPrefix:@"Edit LaTeX Panel Buttons"],
           [NSString stringWithFormat:@"the pencil button is in the panel, with a tip and a label for VoiceOver (%@)", edit.toolTip]);
    Expect(choosers.count == 2 && NSMinX(edit.frame) > NSMaxX(choosers[1].frame) && NSMaxX(edit.frame) <= NSWidth(w.contentView.bounds)
           && fabs(NSMidY(edit.frame) - NSMidY(choosers[1].frame)) <= 1, @"the pencil button is at the right of the lower segmented control");
    [edit performClick:nil];
    Expect(opener.opened.count == 1 && [opener.opened.firstObject.path.stringByResolvingSymlinksInPath isEqual:file.stringByResolvingSymlinksInPath],
           [NSString stringWithFormat:@"the pencil button opens completion.plist as one of TeXShop's own text files (%@)", opener.opened.firstObject.path]);

    // Saved again, completion.plist changes the panel at once: fewer custom buttons, other commands, and the
    // panel keeps its top left corner. A file that cannot be read leaves the buttons as they are.
    NSPoint corner = NSMakePoint(NSMinX(w.frame), NSMaxY(w.frame));
    NSMutableDictionary *changed = [completion mutableCopy];
    NSMutableArray *fewer = [[completion[@"Customized"] subarrayWithRange:NSMakeRange(0, 4)] mutableCopy];
    fewer[1] = @"\\paragraph{#SEL#}";
    changed[@"Customized"] = fewer;
    NSMutableArray *typefaces2 = [typefaces mutableCopy];
    typefaces2[0] = @"\\uline{#SEL#}";
    changed[@"Typeface"] = typefaces2;
    [changed writeToFile:file atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:@"\\uline"]; }), @"a saved completion.plist shows on the panel by itself");
    Expect([((NSButtonCell *)[typeface cellWithTag:0]).attributedTitle.string isEqual:@"\\uline"], @"the new title is drawn in the color of text as the others");
    Expect([[custom cellWithTag:0].title isEqual:@"\\paragraph"] && [custom cellWithTag:0].isEnabled && [custom cellWithTag:0].isBordered
           && [[custom cellWithTag:1].title isEqual:@"My title"], @"the custom buttons take their new commands and keep the titles given them");
    BOOL emptied = YES;
    for (NSInteger tag = 2; tag < 16; tag++) {
        NSButtonCell *cell = [custom cellWithTag:tag];
        emptied = emptied && !cell.isEnabled && !cell.isBordered && cell.title.length == 0;
    }
    Expect(emptied, @"the custom buttons no longer in the file are empty");
    Expect(NSEqualPoints(corner, NSMakePoint(NSMinX(w.frame), NSMaxY(w.frame))), @"the panel keeps its top left corner when it takes the file again");
    NSMutableArray *more = [NSMutableArray array];
    for (NSInteger i = 0; i < 16; i++) [more addObjectsFromArray:@[[NSString stringWithFormat:@"B%ld", (long)i], @"\\relax"]];
    more[0] = @"A much longer name of a button";
    CGFloat narrow = custom.cellSize.width;
    changed[@"Customized"] = more;
    [changed writeToFile:file atomically:YES];
    Expect(WaitFor(^{ return [[custom cellWithTag:15].title isEqual:@"B15"]; }) && [custom cellWithTag:15].isEnabled && [custom cellWithTag:15].isBordered,
           @"sixteen custom buttons from a saved file");
    Expect(custom.cellSize.width > narrow + 40 && NSMaxX([custom convertRect:custom.bounds toView:nil]) <= NSWidth(w.contentView.bounds),
           [NSString stringWithFormat:@"the buttons and the panel widen for a longer name (%.0f -> %.0f)", narrow, custom.cellSize.width]);
    BOOL followed = NO;
    for (NSTrackingArea *area in custom.trackingAreas)
        followed = followed || ((area.options & NSTrackingMouseMoved) && NSEqualRects(area.rect, custom.bounds));
    Expect(followed, @"the custom buttons follow the pointer over the matrix as it now is");
    // A text that no longer begins with a command gives the button the title of the compiled panel again.
    NSString *compiled = [typeface cellWithTag:1].title;
    typefaces2[0] = @"not a command";
    changed[@"Typeface"] = typefaces2;
    [changed writeToFile:file atomically:YES];
    Expect(WaitFor(^BOOL{ return ![[typeface cellWithTag:0].title hasPrefix:@"\\"]; }) && [typeface cellWithTag:0].title.length > 0
           && [[typeface cellWithTag:1].title isEqual:compiled], [NSString stringWithFormat:@"a text that begins with no command shows the title of the compiled panel again (%@)", [typeface cellWithTag:0].title]);
    // However the file is saved: written over in place, in a folder made again, or as the file a symbolic link points to.
    NSString *(^saveWith)(NSString *) = ^NSString *(NSString *command) {
        typefaces2[0] = [command stringByAppendingString:@"{#SEL#}"];
        changed[@"Typeface"] = typefaces2;
        return command;
    };
    NSString *inPlace = saveWith(@"\\inplace");
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:changed format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:file];
    [handle truncateFileAtOffset:0]; [handle writeData:data]; [handle closeFile];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:inPlace]; }), @"a file written over in place shows on the panel");
    NSString *folder = file.stringByDeletingLastPathComponent, *moved = [folder stringByAppendingString:@"-moved"];
    [NSFileManager.defaultManager moveItemAtPath:folder toPath:moved error:NULL];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *remade = saveWith(@"\\remade");
    [changed writeToFile:file atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:remade]; }), @"a file saved in a folder made again shows on the panel");
    NSString *again = saveWith(@"\\again");
    [changed writeToFile:file atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:again]; }), @"the folder made again is watched from then on");
    // Far from the panel's folder, so that only what leads to the file is watched there.
    NSString *elsewhere = [NSHomeDirectory() stringByAppendingPathComponent:@"Deep/A/B/Elsewhere"];
    [NSFileManager.defaultManager createDirectoryAtPath:elsewhere withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *real = [elsewhere stringByAppendingPathComponent:@"panel.plist"];
    NSString *linked = saveWith(@"\\linked");
    [changed writeToFile:real atomically:YES];
    [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:file withDestinationPath:real error:NULL];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:linked]; }), @"completion.plist made a symbolic link shows the file it points to");
    NSString *target = saveWith(@"\\target");
    [changed writeToFile:real atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:target]; }), @"the file a symbolic link points to, saved again, shows on the panel");
    // A folder the link leads into, moved away and made again; a link to a link, the second one changed.
    NSString *away = [elsewhere stringByAppendingString:@"-away"];
    [NSFileManager.defaultManager moveItemAtPath:elsewhere toPath:away error:NULL];
    WaitFor(^BOOL{ return NO; });
    [NSFileManager.defaultManager createDirectoryAtPath:elsewhere withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *back = saveWith(@"\\back");
    [changed writeToFile:real atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:back]; }), @"the folder a symbolic link leads into, made again, shows on the panel");
    NSString *middle = [NSHomeDirectory() stringByAppendingPathComponent:@"Deep/M/N/middle.plist"], *other = [elsewhere stringByAppendingPathComponent:@"other.plist"];
    [NSFileManager.defaultManager createDirectoryAtPath:middle.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:middle withDestinationPath:real error:NULL];
    [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:file withDestinationPath:middle error:NULL];
    WaitFor(^BOOL{ return NO; });
    NSString *chained = saveWith(@"\\chained");
    [changed writeToFile:other atomically:YES];
    WaitFor(^BOOL{ return NO; });
    [NSFileManager.defaultManager removeItemAtPath:middle error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:middle withDestinationPath:other error:NULL];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:chained]; }), @"a link to a link, the second one changed, shows the file it leads to");
    NSString *chainedAgain = saveWith(@"\\chainedagain");
    [changed writeToFile:other atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:chainedAgain]; }), @"the file the changed link leads to, saved, shows on the panel");
    [NSFileManager.defaultManager removeItemAtPath:away error:NULL];
    [NSFileManager.defaultManager removeItemAtPath:middle error:NULL];
    // A folder higher on the way moved away and made again; a linked folder in the middle of the way changed.
    NSString *deepA = [NSHomeDirectory() stringByAppendingPathComponent:@"Deep/A"], *gone = [deepA stringByAppendingString:@"-gone"];
    [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:file withDestinationPath:real error:NULL];
    NSString *placed = saveWith(@"\\placed");
    [changed writeToFile:real atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:placed]; }), @"the link to a file far away shows it");
    [NSFileManager.defaultManager moveItemAtPath:deepA toPath:gone error:NULL];
    WaitFor(^BOOL{ return NO; });
    [NSFileManager.defaultManager createDirectoryAtPath:elsewhere withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *restored = saveWith(@"\\restored");
    [changed writeToFile:real atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:restored]; }), @"a folder higher on the way, made again, shows the file saved in it");
    NSString *storage = [NSHomeDirectory() stringByAppendingPathComponent:@"Deep/Storage"], *router = [NSHomeDirectory() stringByAppendingPathComponent:@"Deep/Router"];
    for (NSString *f in @[[storage stringByAppendingPathComponent:@"A/Inner"], [storage stringByAppendingPathComponent:@"B/Inner"], router])
        [NSFileManager.defaultManager createDirectoryAtPath:f withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *alias = [router stringByAppendingPathComponent:@"Alias"];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:alias withDestinationPath:[storage stringByAppendingPathComponent:@"A"] error:NULL];
    NSString *alpha = saveWith(@"\\alpha");
    [changed writeToFile:[storage stringByAppendingPathComponent:@"A/Inner/panel.plist"] atomically:YES];
    NSString *beta = saveWith(@"\\beta");
    [changed writeToFile:[storage stringByAppendingPathComponent:@"B/Inner/panel.plist"] atomically:YES];
    [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:file withDestinationPath:[alias stringByAppendingPathComponent:@"Inner/panel.plist"] error:NULL];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:alpha]; }), @"a link through a linked folder shows the file");
    [NSFileManager.defaultManager removeItemAtPath:alias error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:alias withDestinationPath:[storage stringByAppendingPathComponent:@"B"] error:NULL];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:beta]; }), @"the linked folder in the middle of the way, changed, shows the file it leads to");
    NSString *betaAgain = saveWith(@"\\betaagain");
    [changed writeToFile:[storage stringByAppendingPathComponent:@"B/Inner/panel.plist"] atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:betaAgain]; }), @"the file in the folder the changed link leads to, saved, shows on the panel");
    // A .. after a linked folder goes up from where the link leads, as the system takes it.
    NSString *dotsFile = [storage stringByAppendingPathComponent:@"panel.plist"];
    NSString *dotsInitial = saveWith(@"\\dotsinitial");
    [changed writeToFile:dotsFile atomically:YES];
    saveWith(@"\\wrongfolder");
    [changed writeToFile:[router stringByAppendingPathComponent:@"panel.plist"] atomically:YES];
    [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:file withDestinationPath:[alias stringByAppendingPathComponent:@"../panel.plist"] error:NULL];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:dotsInitial]; }), @"a link through a linked folder and .. shows the file there");
    WaitFor(^BOOL{ return NO; });
    NSString *dotsSaved = saveWith(@"\\dotssaved");
    [changed writeToFile:dotsFile atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:dotsSaved]; }), @"the file reached through a linked folder and .., saved, shows on the panel");
    // A link to a relative path that begins with ~, which is a name there.
    NSString *tildeFolder = [router stringByAppendingPathComponent:@"~Storage"], *tildeFile = [tildeFolder stringByAppendingPathComponent:@"panel.plist"];
    [NSFileManager.defaultManager createDirectoryAtPath:tildeFolder withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *tildeInitial = saveWith(@"\\tildeinitial");
    [changed writeToFile:tildeFile atomically:YES];
    NSString *tildeLink = [router stringByAppendingPathComponent:@"TildeAlias"];
    symlink("~Storage/panel.plist", tildeLink.fileSystemRepresentation);
    [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:file withDestinationPath:tildeLink error:NULL];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:tildeInitial]; }), @"a link to a relative path that begins with ~ shows the file there");
    NSMutableArray *watched = [NSMutableArray array];
    for (NSArray *entry in [panel valueForKey:@"completionWatchSignature"]) [watched addObject:entry.firstObject];
    char resolved[PATH_MAX];
    NSString *realTilde = realpath(tildeFolder.fileSystemRepresentation, resolved) ? @(resolved) : tildeFolder;
    Expect([watched containsObject:[realTilde stringByAppendingPathComponent:@"panel.plist"]] && [watched containsObject:realTilde],
           @"the file a link to ~… leads to and its folder are watched");
    WaitFor(^BOOL{ return NO; });
    NSString *tildeSaved = saveWith(@"\\tildesaved");
    [changed writeToFile:tildeFile atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:tildeSaved]; }), @"the file a link to ~… leads to, saved, shows on the panel");
    NSString *unlinked = saveWith(@"\\unlinked");
    [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
    [changed writeToFile:file atomically:YES];
    Expect(WaitFor(^{ return [[typeface cellWithTag:0].title isEqual:unlinked]; }), @"the symbolic link replaced by a file shows that file");

    // A file that cannot be used leaves the buttons as they are, not the application's: not a list, or a list
    // that is not of the shape of the application's.
    for (id broken in @[@"not a list", @{@"Typeface": @"not an array"}]) {
        if ([broken isKindOfClass:NSString.class]) [broken writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        else [broken writeToFile:file atomically:YES];
        WaitFor(^{ return NO; });
        Expect([[custom cellWithTag:15].title isEqual:@"B15"] && [[typeface cellWithTag:0].title isEqual:unlinked],
               [NSString stringWithFormat:@"a file that cannot be used leaves the buttons as they are (%@)", [broken class]]);
    }
    [NSFileManager.defaultManager removeItemAtPath:moved error:NULL];
    [NSFileManager.defaultManager removeItemAtPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Deep"] error:NULL];
    [w close];
    [saved writeToFile:file atomically:YES];
    [NSFileManager.defaultManager removeItemAtPath:[bundledFolder stringByDeletingLastPathComponent] error:NULL];
}

int main(int argc, char **argv) { @autoreleasepool {
    // The first document controller made is the application's.
    (void)[RecordingOpener new];
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    TSInstallPanelEnvironment();
    Listener *listener = [Listener new];
    [NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"matrixpanel" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"completionpanel" object:nil];
    for (int i = 1; i < argc; i++) {
        NSArray<NSString *> *parts = [@(argv[i]) componentsSeparatedByString:@"|"];
        CheckMatrixPanel(parts[0], parts[1], listener);
        if ([parts[0] isEqual:@"Base"]) CheckMatrixSpreadsheet(parts[0], parts[1], listener);
        for (NSNumber *hover in @[@YES, @NO]) CheckLaTeXPanel(parts[0], parts[2], listener, hover.boolValue);
        if ([parts[0] isEqual:@"Base"]) CheckChangedEnvironments(parts[2]);
    }
    if (failures) { printf("FAIL: %d problems\n", failures); return 1; }
    printf("PASS: in %d languages the Matrix panel inserts what it did, numbers its rows without a ruler, starts its rows below the header, makes Insert the default button and its table works like a spreadsheet, and the LaTeX panel shows its groups with segmented controls, posts what it did, names its custom buttons, opens completion.plist from its pencil button and follows it when it is saved, shows on each environment, typeface and bundled custom button the environment or command it inserts and shows the Math, Symbols and Greek buttons as pictures of what they insert, in the color of text\n", argc - 1);
} return 0; }
