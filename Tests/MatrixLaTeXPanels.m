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
#import "TSLaTeXPanelStore.h"
#import "TSLaTeXPanelLayout.h"
#import "PanelEnvironment.h"
#import "TSOwnTextFileOpening.h"
#import "TSSpecialInsertion.h"
#import <objc/runtime.h>

// Where the pointer is, for the LaTeX panel when its window is made to say so (CheckLaTeXPanel).
static NSPoint gPointer;
// The table's data source and delegate.
// The source window the LaTeX panel inserts in (it inserts in the source window last in front): one, never shown, that
// says it is visible, given as the only window of TeXShop.
@interface TSTextEditorWindow : NSWindow
@end
@implementation TSTextEditorWindow
- (BOOL)isVisible { return YES; }
@end
static NSWindow *StandInSource;
static NSArray *StandInOrderedWindows(id app, SEL selector) { return StandInSource != nil ? @[StandInSource] : @[]; }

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

// It stands in for the source in front: what is posted is taken as inserted (TSSpecialInsertionOutcome), unless it
// is to refuse it (no source, or one that does not let its text change).
@interface Listener : NSObject
@property (strong) NSMutableArray<NSString *> *posted;
@property (strong) id lastObject;
@property BOOL refuses;
@end
@implementation Listener
- (instancetype)init { if ((self = [super init])) _posted = [NSMutableArray array]; return self; }
- (void)got:(NSNotification *)n {
    if (self.refuses) return;
    [self.posted addObject:[n.object description]]; self.lastObject = n.object;
    TSSpecialInsertionOutcome *outcome = n.userInfo[TSSpecialInsertionOutcomeKey];
    if ([outcome isKindOfClass:TSSpecialInsertionOutcome.class]) outcome.inserted = YES;
}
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

// What the Matrix panel posts is its template (the pieces of matrixpanel_1.plist) and data (the cells and the
// brackets typed): the marks are read in the pieces only, and never across a cell or a bracket typed, even an empty
// one. The text and the insertion point (UTF-16) as a source gets them.
static void CheckMatrixPieces(NSString *language, NSString *path, Listener *listener) {
    NSWindow *w = nil;
    TSMatrixPanelController *panel = Load(TSMatrixPanelController.class, path, &w);
    if (!panel) { Expect(NO, [NSString stringWithFormat:@"%@ matrix panel loads", language]); return; }
    NSString *(^name)(NSString *) = ^(NSString *what) { return [NSString stringWithFormat:@"%@ matrix panel: %@", language, what]; };
    TSMatrixTableView *table = [panel valueForKey:@"matrixtable"];
    NSButton *insert = nil;
    for (NSView *v in w.contentView.subviews) if ([v isKindOfClass:NSButton.class] && ((NSButton *)v).action == @selector(insertMatrix:)) insert = (NSButton *)v;
    NSMatrix *open = [panel valueForKey:@"brselop"], *close = [panel valueForKey:@"brselcl"], *environment = [panel valueForKey:@"envsel"];
    NSTextField *other = [panel valueForKey:@"brtfop"], *rows = [panel valueForKey:@"vtf"], *columns = [panel valueForKey:@"htf"];
    [environment selectCellWithTag:0]; [panel envselChange:environment];
    rows.integerValue = 1; [panel resizeMatrix:rows]; columns.integerValue = 1; [panel resizeMatrix:columns];
    NSArray *pieces = panel.arrayMatrix;
    TSSpecialInsertionResult *(^inserted)(NSString *) = ^TSSpecialInsertionResult *(NSString *selection) {
        listener.lastObject = nil;
        [panel insertMatrix:insert];
        id object = listener.lastObject;
        if (![object isKindOfClass:TSSpecialInsertionTemplate.class]) return nil;
        return TSExpandSpecialInsertion(object, selection, ^NSString * { return @"p"; }, nil);
    };
    void (^expect)(TSSpecialInsertionResult *, NSString *, NSUInteger, NSString *) = ^(TSSpecialInsertionResult *r, NSString *text, NSUInteger point, NSString *what) {
        Expect(r && [r.text isEqual:text] && r.insertionPoint == point,
               name([NSString stringWithFormat:@"%@: %@ at %lu (%@ at %lu)", what, text, (unsigned long)point, r.text ?: @"nothing", (unsigned long)r.insertionPoint]));
    };
    // A cell a#INS#SEL#b: as it is, the insertion point at the end.
    [open selectCellWithTag:4]; [panel brselChange:open]; [close selectCellWithTag:4]; [panel brselChange:close];
    [panel tableView:table setObjectValue:@"a#INS#SEL#b" forTableColumn:table.matrixColumns[0] row:0];
    expect(inserted(@""), @"\\begin{array}{c}a#INS#SEL#b\\end{array}", 38, @"a cell is put in as it is");
    // Another opening bracket #SEL#, x selected: as it is.
    [open selectCellWithTag:5]; [panel brselChange:open];
    other.stringValue = @"#SEL#";
    [panel tableView:table setObjectValue:@"a" forTableColumn:table.matrixColumns[0] row:0];
    TSSpecialInsertionResult *bracket = inserted(@"x");
    Expect([bracket.text hasPrefix:@"\\left.#SEL#\\begin"], name([@"a bracket typed is put in as it is: " stringByAppendingString:bracket.text ?: @"nothing"]));
    // The piece 15 (the bracket .) made .#IN, another opening bracket S#x, the cell a, the closing parenthesis.
    NSMutableArray *edited = [pieces mutableCopy];
    edited[15] = @".#IN";
    panel.arrayMatrix = edited;
    other.stringValue = @"S#x";
    [close selectCellWithTag:0]; [panel brselChange:close];
    expect(inserted(@""), @"\\left.#INS#x\\begin{array}{c}a\\end{array}\\right)", 47, @"no mark across a piece and a bracket typed");
    // The pieces 2 and 5 made }#IN and S#\end{array}, no brackets, the cell empty: no mark across an empty cell.
    edited = [pieces mutableCopy];
    edited[2] = @"}#IN"; edited[5] = @"S#\\end{array}";
    panel.arrayMatrix = edited;
    [open selectCellWithTag:4]; [panel brselChange:open]; [close selectCellWithTag:4]; [panel brselChange:close];
    [panel tableView:table setObjectValue:@"" forTableColumn:table.matrixColumns[0] row:0];
    expect(inserted(@""), @"\\begin{array}{c}#INS#\\end{array}", 32, @"no mark across an empty cell");
    // The pieces next to each other are read as one: #IN in piece 2 and S# in piece 5 with no cell between them
    // would make a mark; with the bundled pieces, the marks in the pieces work as before.
    edited = [pieces mutableCopy];
    edited[0] = @"\\begin{array}{#SEL#";
    panel.arrayMatrix = edited;
    [panel tableView:table setObjectValue:@"a" forTableColumn:table.matrixColumns[0] row:0];
    expect(inserted(@"x"), @"\\begin{array}{xc}a\\end{array}", 29, @"a mark in a piece is read");
    panel.arrayMatrix = pieces;
    [w orderOut:nil];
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

// The VoiceOver actions of a button that choose its shapes: between Insert and Edit Button….
// What VoiceOver reads for a child of a matrix: AppKit hands a proxy of the cell, which answers the old attributes.
static NSString *ChildName(id child) {
    id name = [child respondsToSelector:@selector(accessibilityLabel)] ? [child accessibilityLabel] : nil;
    if ([name length] == 0)
        name = [child accessibilityAttributeValue:NSAccessibilityDescriptionAttribute];
    if ([name length] == 0)
        name = [child accessibilityAttributeValue:NSAccessibilityTitleAttribute];
    return [name isKindOfClass:[NSString class]] && [name length] ? name : [NSString stringWithFormat:@"<%@>", NSStringFromClass([child class])];
}

// The outlet of the matrix of each group's buttons.
static NSDictionary<NSString *, NSString *> *Outlets(void) {
    return @{@"Math": @"mathbuttonmatrix", @"Greek": @"greekbuttonmatrix", @"Symbols": @"symbolsbuttonmatrix", @"ArrowsLogic": @"arrowsbuttonmatrix",
             @"International": @"intlbuttonmatrix", @"Functions": @"functionsbuttonmatrix", @"Environments": @"environbuttonmatrix",
             @"Typeface": @"typefacebuttonmatrix", @"Customized": @"custombuttonmatrix", @"User": @"userMatrix"};
}

// The pages of the panel as the catalog has them (§4.6, §6 stage 1), in a language of the compiled panels: the
// segmented controls made from the tabs (the upper row five, the lower four, in the catalog's order, each named as the
// catalog names its group in the language and opening that group's page), every cell and the button of its place, the
// sizes of the cells and of the pages, and the widths of the rows, of what is above them and of the panel. The widths
// are printed (WIDTHS) for the record.
// The layout file the catalog the panel reads was made from (its Source), as the catalog's property list says.
static NSString *SourceLayoutOfCatalog(void) {
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:@(getenv("TS_LATEXPANEL_CATALOG") ?: "")];
    id source = [plist[@"Source"] isKindOfClass:NSDictionary.class] ? plist[@"Source"][@"Layout"] : nil;
    return [source isKindOfClass:NSString.class] ? source : @"";
}

// The width of a title in the system font of the panel's words, measured with Core Text (not as the panel measures).
static CGFloat CoreTextWidth(NSString *title) {
    NSAttributedString *text = [[NSAttributedString alloc] initWithString:title attributes:@{(id)kCTFontAttributeName: [NSFont systemFontOfSize:NSFont.systemFontSize]}];
    CTLineRef line = CTLineCreateWithAttributedString((CFAttributedStringRef)text);
    CGFloat width = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    return width;
}

static void CheckPanelArrangement(NSString *language, TSLaTeXPanelController *panel, NSWindow *w, NSString *(^name)(NSString *)) {
    TSLaTeXPanelCatalog *catalog = TSLaTeXPanelStore.sharedStore.catalog;
    NSString *nibLanguage = [language isEqual:@"Base"] ? nil : language, *panelLanguage = catalog.currentLanguage;
    NSArray<NSTabView *> *pages = [panel valueForKey:@"buttonPages"];
    NSArray<NSSegmentedControl *> *choosers = [panel valueForKey:@"pageChoosers"];
    NSDictionary<NSString *, NSString *> *outlets = Outlets();
    if (pages.count != 2 || choosers.count != 2) { Expect(NO, name(@"two rows of pages")); return; }
    // The segments: five above, four below, in the catalog's order, each opening its group's page. The user's page has
    // no segment while it is empty.
    for (NSUInteger row = 0; row < 2; row++) {
        NSArray<NSString *> *groups = [[catalog groupsOfTier:row == 0 ? TSLaTeXPanelTierUpper : TSLaTeXPanelTierLower]
            filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF != %@", TSLaTeXPanelGroupUser]];
        NSSegmentedControl *chooser = choosers[row];
        Expect(groups.count == (row == 0 ? 5 : 4) && chooser.segmentCount == (NSInteger)groups.count && pages[row].numberOfTabViewItems == (NSInteger)groups.count,
               name([NSString stringWithFormat:@"the %@ row has %lu segments (%ld)", row == 0 ? @"upper" : @"lower", (unsigned long)groups.count, (long)chooser.segmentCount]));
        for (NSInteger segment = 0; segment < chooser.segmentCount && segment < (NSInteger)groups.count; segment++) {
            NSString *group = groups[(NSUInteger)segment], *title = [catalog titleOfGroup:group language:nibLanguage];
            chooser.selectedSegment = segment;
            [chooser sendAction:chooser.action to:chooser.target];
            NSMatrix *matrix = [panel valueForKey:outlets[group]];
            NSView *shown = pages[row].selectedTabViewItem.view;
            Expect([[chooser labelForSegment:segment] isEqual:title] && matrix != nil && shown != nil && [matrix isDescendantOf:shown]
                   && [pages[row].selectedTabViewItem.identifier isEqual:group],
                   name([NSString stringWithFormat:@"segment %ld of the %@ row, %@, opens the page of %@ (%@)", (long)segment, row == 0 ? @"upper" : @"lower",
                         title, group, [chooser labelForSegment:segment]]));
        }
        chooser.selectedSegment = 0;
        [chooser sendAction:chooser.action to:chooser.target];
    }
    // Every cell and the button of its place: the catalog's rows, columns and tags; an empty place shows nothing and
    // is not read; a button is read by its name.
    for (NSString *group in catalog.groups) {
        NSMatrix *matrix = [panel valueForKey:outlets[group]];
        NSInteger rows = [catalog rowsOfGroup:group], columns = [catalog columnsOfGroup:group];
        BOOL same = matrix.numberOfRows == rows && matrix.numberOfColumns == columns;
        NSIndexSet *empty = [catalog emptyTagsOfGroup:group];
        for (NSInteger r = 0; same && r < rows; r++)
            for (NSInteger c = 0; same && c < columns; c++) {
                NSButtonCell *cell = [matrix cellAtRow:r column:c];
                NSInteger tag = r * columns + c;
                NSString *identifier = [catalog buttonIdentifierOfTag:tag inGroup:group];
                TSLaTeXPanelButton *button = identifier != nil ? [TSLaTeXPanelStore.sharedStore buttonWithIdentifier:identifier] : nil;
                same = cell.tag == tag && (identifier == nil) == [empty containsIndex:(NSUInteger)tag]
                    && (identifier == nil ? !cell.isAccessibilityElement && !cell.isEnabled && cell.image == nil && cell.title.length == 0
                        : cell.isAccessibilityElement && [cell.accessibilityLabel isEqual:[catalog nameOfButton:button language:panelLanguage]]
                          && [[matrix toolTipForCell:cell] hasPrefix:cell.accessibilityLabel]);
                if (!same)
                    Expect(NO, name([NSString stringWithFormat:@"%@ cell (%ld, %ld): tag %ld, button %@, read as %@", group, (long)r, (long)c, (long)cell.tag, identifier, cell.accessibilityLabel]));
            }
        Expect(same, name([NSString stringWithFormat:@"%@: %ldx%ld cells, each the button of its place or empty", group, (long)columns, (long)rows]));
    }
    // The sizes (§4.6): cells and pages. The numbers of the specification are of the catalog made from the layout file
    // checked against (the 21st); the 22nd, shipped, differs from it only by two shapes of Customized.0, which takes the
    // cells of Functions, and has the same sizes. Another catalog is checked by the rule alone (below).
    NSString *source = SourceLayoutOfCatalog();
    if ([@[@"第21版", @"第22版"] containsObject:source]) {
        BOOL tallTypeface = [@[@"de", @"it", @"ja", @"ko"] containsObject:language];
        NSDictionary<NSString *, NSValue *> *cells = @{@"Functions": [NSValue valueWithSize:NSMakeSize(71, 35)], @"Customized": [NSValue valueWithSize:NSMakeSize(71, 35)],
            @"Environments": [NSValue valueWithSize:NSMakeSize(105, 31)], @"Typeface": [NSValue valueWithSize:NSMakeSize(107, tallTypeface ? 32 : 31)]};
        NSDictionary<NSString *, NSValue *> *grids = @{@"Functions": [NSValue valueWithSize:NSMakeSize(446, 230)], @"Customized": [NSValue valueWithSize:NSMakeSize(446, 191)],
            @"Environments": [NSValue valueWithSize:NSMakeSize(432, 241)], @"Typeface": [NSValue valueWithSize:NSMakeSize(440, tallTypeface ? 212 : 206)]};
        CGFloat lowerHeight = 0;
        for (NSString *group in catalog.groups) {
            NSMatrix *matrix = [panel valueForKey:outlets[group]];
            NSSize cell = cells[group] ? cells[group].sizeValue : NSMakeSize(32, 37), grid = grids[group] ? grids[group].sizeValue : NSMakeSize(392, 201);
            Expect(NSEqualSizes(matrix.cellSize, cell) && NSEqualSizes(matrix.frame.size, grid),
                   name([NSString stringWithFormat:@"%@: cells %@ and the page %@ (%@, %@)", group, NSStringFromSize(cell), NSStringFromSize(grid),
                         NSStringFromSize(matrix.cellSize), NSStringFromSize(matrix.frame.size)]));
            if ([catalog tierOfGroup:group] == TSLaTeXPanelTierLower) lowerHeight = MAX(lowerHeight, NSHeight(matrix.frame));
        }
        Expect(lowerHeight == 241, name([NSString stringWithFormat:@"the lower row is as high as the Environments page, 241 (%.0f)", lowerHeight]));
    }
    // The rule (§4.6): a page of words is as wide as the larger of its compiled cells and its floor, the short titles
    // of every shape it comes with measured here with Core Text (the chevron's 11 points for a button of two shapes or
    // more), as no title shown asks more as the panel comes.
    for (NSString *group in @[@"Functions", @"Environments", @"Typeface"]) {
        NSMatrix *matrix = [panel valueForKey:outlets[group]];
        CGFloat floorWidth = 0;
        for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:group])
            for (TSLaTeXPanelShape *shape in button.shapes)
                floorWidth = MAX(floorWidth, ceil(CoreTextWidth([catalog titleBaseOfShapeIdentifier:shape.identifier] ?: @"")) + 16 + (button.shapes.count >= 2 ? 11 : 0));
        CGFloat least = [catalog cellSizeOfGroup:group language:[language isEqual:@"Base"] ? nil : language].width;
        Expect(matrix.cellSize.width == MAX(least, floorWidth),
               name([NSString stringWithFormat:@"%@: cells as wide as the short titles of all its shapes ask, %.0f (%.0f)", group, MAX(least, floorWidth), matrix.cellSize.width]));
    }
    // The widths: each row is as wide as its widest page or what is above it (the lower segmented control with room for
    // the gear on both sides), and the panel as wide as the wider row and its margins once. The gear is beside the
    // lower segmented control, not over it; both are inside the panel, as is the upper one.
    NSButton *gear = [panel valueForKey:@"settingsButton"];
    CGFloat margin = [TSLaTeXPanelLayout panelMargin];
    CGFloat upperControls = NSWidth(choosers[0].frame), lowerControls = NSWidth(choosers[1].frame) + 2 * (NSWidth(gear.frame) + 8);
    CGFloat upperPages = 0, lowerPages = 0;
    for (NSString *group in catalog.groups) {
        CGFloat width = NSWidth(((NSMatrix *)[panel valueForKey:outlets[group]]).frame);
        if ([catalog tierOfGroup:group] == TSLaTeXPanelTierUpper) upperPages = MAX(upperPages, width); else lowerPages = MAX(lowerPages, width);
    }
    CGFloat upper = MAX(upperPages, upperControls), lower = MAX(lowerPages, lowerControls);
    CGFloat content = NSWidth(w.contentView.bounds);
    Expect(content == ceil(MAX(upper, lower) + 2 * margin),
           name([NSString stringWithFormat:@"the panel is max(upper row %.1f, lower row %.1f) + margins 2 x %.0f wide (%.1f)", upper, lower, margin, content]));
    Expect(!NSIntersectsRect(gear.frame, choosers[1].frame) && NSContainsRect(w.contentView.bounds, gear.frame) && NSContainsRect(w.contentView.bounds, choosers[1].frame)
           && NSContainsRect(w.contentView.bounds, choosers[0].frame),
           name([NSString stringWithFormat:@"the gear (%@) is beside the lower segmented control (%@), both inside the panel, as the upper one (%@)",
                 NSStringFromRect(gear.frame), NSStringFromRect(choosers[1].frame), NSStringFromRect(choosers[0].frame)]));
    printf("WIDTHS %s upper-segments %.1f lower-segments %.1f gear %.1f upper-row %.1f lower-row %.1f content %.1f window %.1f\n", language.UTF8String,
           upperControls, NSWidth(choosers[1].frame), NSWidth(gear.frame), upper, lower, content, NSWidth(w.frame));
}

static NSDictionary *Shape(NSString *identifier, NSString *command) { return @{@"ID": identifier, @"Command": command}; }

// Every button of the layout file (§6): as the panel comes (nothing stored), its shapes in the order of the layout file
// and its Default shown; the chevron only on a button of two shapes or more, whose shapes are offered in that order; and
// a click on it inserts the command of its Default, the shape it was pressed by being that one. What is expected is read
// from the layout file (LATEX_PANEL_LAYOUT), which must be the one the catalog was made from.
static void CheckEveryButton(TSLaTeXPanelController *panel, Listener *listener, NSString *(^name)(NSString *)) {
    NSData *data = [NSData dataWithContentsOfFile:@(getenv("LATEX_PANEL_LAYOUT") ?: "")];
    NSDictionary *layout = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![layout isKindOfClass:NSDictionary.class] || ![layout[@"Version"] isEqual:SourceLayoutOfCatalog()]) {
        Expect(NO, name([NSString stringWithFormat:@"every button: LATEX_PANEL_LAYOUT is the layout file the catalog was made from (%@, %@)", layout[@"Version"], SourceLayoutOfCatalog()]));
        return;
    }
    [NSUserDefaults.standardUserDefaults removeObjectForKey:TSLaTeXPanelButtonsKey];
    NSDictionary<NSString *, NSString *> *actions = @{@"Math": @"putmath:", @"Greek": @"putgreek:", @"Symbols": @"putsymbols:", @"ArrowsLogic": @"putarrows:",
        @"International": @"putintl:", @"Functions": @"putfunctions1:", @"Environments": @"putenvironments:", @"Typeface": @"puttypeface:", @"Customized": @"putcustomized:"};
    TSLaTeXPanelStore *store = TSLaTeXPanelStore.sharedStore;
    NSUInteger buttons = 0, single = 0, wrong = 0;
    for (NSDictionary *group in layout[@"Groups"]) {
        NSString *groupName = group[@"Name"];
        NSMatrix *matrix = [panel valueForKey:Outlets()[groupName]];
        for (NSDictionary *button in group[@"Buttons"]) {
            if (![button isKindOfClass:NSDictionary.class]) continue;
            buttons++;
            NSString *identifier = button[@"ID"];
            NSMutableArray<NSString *> *order = [NSMutableArray array];
            NSString *command = nil;
            for (NSDictionary *shape in button[@"Shapes"]) {
                [order addObject:shape[@"ID"]];
                if ([shape[@"ID"] isEqual:button[@"Default"]]) command = shape[@"Command"];
            }
            if (order.count == 1) single++;
            NSButtonCell *cell = [matrix cellWithTag:[button[@"Tag"] integerValue]];
            TSLaTeXPanelButton *model = [store buttonWithIdentifier:identifier];
            NSMutableArray<NSString *> *offered = [NSMutableArray array];
            for (TSLaTeXPanelShape *shape in model.usableShapes) [offered addObject:shape.identifier];
            BOOL chevron = [NSStringFromClass(cell.class) isEqual:@"TSLaTeXPanelVariantButtonCell"];
            [matrix selectCellWithTag:[button[@"Tag"] integerValue]];
            [listener.posted removeAllObjects];
            ((void (*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(actions[groupName]), matrix);
            BOOL ok = cell != nil && [offered isEqual:order] && chevron == (order.count >= 2)
                && [model.displayedShape.identifier isEqual:button[@"Default"]] && command != nil && [listener.posted.lastObject isEqual:command]
                && [[panel valueForKey:@"lastButton"] isEqual:identifier];
            if (!ok && wrong++ < 10)
                Expect(NO, name([NSString stringWithFormat:@"every button: %@ offers %@ (%@), %@ the chevron, shows %@ and inserts %@ (%@ %@)", identifier,
                                 order, offered, chevron ? @"with" : @"without", button[@"Default"], command, model.displayedShape.identifier, listener.posted.lastObject]));
        }
    }
    BOOL counted = ![@[@"第21版", @"第22版"] containsObject:layout[@"Version"]] || (buttons == 358 && single == 225);
    Expect(wrong == 0 && buttons > 0 && counted,
           name([NSString stringWithFormat:@"every button of %@ (%lu, %lu of one shape) offers its shapes in order, has the chevron only with two or more and inserts its Default",
                 layout[@"Version"], (unsigned long)buttons, (unsigned long)single]));
}

// The widths of the pages of words (§4.6): the floor stays when every chevron is gone; a title shown asks 11 points more
// only on a button with the chevron.
static void CheckWidthRules(TSLaTeXPanelController *panel, NSWindow *w, NSString *(^name)(NSString *)) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    TSLaTeXPanelCatalog *catalog = TSLaTeXPanelStore.sharedStore.catalog;
    NSArray<NSString *> *words = @[@"Functions", @"Environments", @"Typeface"];
    NSMutableDictionary<NSString *, NSNumber *> *before = [NSMutableDictionary dictionary];
    for (NSString *group in words)
        before[group] = @(((NSMatrix *)[panel valueForKey:Outlets()[group]]).cellSize.width);
    // Every shape but the default one of every button of words removed: no chevron is left.
    NSMutableDictionary *buttons = [NSMutableDictionary dictionary];
    for (NSString *group in words)
        for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:group]) {
            NSMutableArray *removed = [NSMutableArray array];
            for (TSLaTeXPanelShape *shape in button.shapes)
                if (![shape.identifier isEqual:button.defaultShapeIdentifier]) [removed addObject:shape.identifier];
            if (removed.count) buttons[button.identifier] = @{@"Removed": removed};
        }
    [defaults setObject:@{@"Version": @1, @"Buttons": buttons} forKey:TSLaTeXPanelButtonsKey];
    BOOL chevrons = NO;
    for (NSString *group in words)
        for (NSCell *cell in ((NSMatrix *)[panel valueForKey:Outlets()[group]]).cells)
            chevrons = chevrons || [NSStringFromClass(cell.class) isEqual:@"TSLaTeXPanelVariantButtonCell"];
    for (NSString *group in words)
        Expect(!chevrons && ((NSMatrix *)[panel valueForKey:Outlets()[group]]).cellSize.width == before[group].doubleValue,
               name([NSString stringWithFormat:@"widths: with no chevron left, %@ keeps its floor %@ (%.0f)", group, before[group],
                     ((NSMatrix *)[panel valueForKey:Outlets()[group]]).cellSize.width]));
    // A long title on a button of one shape, then on one with the chevron: the title of the shape shown changed (a
    // command alone changed keeps the title the button came with).
    NSString *command = @"\\alongercommandname", *title = @"\\alongercommandname";
    CGFloat asked = ceil(CoreTextWidth(title)) + 16;
    TSLaTeXPanelButton *one = nil, *more = nil;
    for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:@"Environments"]) {
        if (button.usableShapes.count == 1 && one == nil) one = button;
        if (button.usableShapes.count >= 2 && more == nil) more = button;
    }
    NSMatrix *environments = [panel valueForKey:@"environbuttonmatrix"];
    [defaults setObject:@{@"Version": @1, @"Buttons": @{one.identifier: @{@"Shapes": @[@{@"ID": one.displayedShape.identifier, @"Command": command, @"Title": title}]}}} forKey:TSLaTeXPanelButtonsKey];
    CGFloat plain = environments.cellSize.width;
    BOOL shown = [[environments cellWithTag:[catalog tagOfButton:one.identifier]].title isEqual:title];
    [defaults setObject:@{@"Version": @1, @"Buttons": @{more.identifier: @{@"Shapes": @[@{@"ID": more.displayedShape.identifier, @"Command": command, @"Title": title}]}}} forKey:TSLaTeXPanelButtonsKey];
    CGFloat chevron = environments.cellSize.width;
    shown = shown && [[environments cellWithTag:[catalog tagOfButton:more.identifier]].title isEqual:title];
    Expect(shown && asked + 11 <= 180 && plain == MAX(before[@"Environments"].doubleValue, asked) && chevron == MAX(before[@"Environments"].doubleValue, asked + 11),
           name([NSString stringWithFormat:@"widths: a title of %.0f asks %.0f on %@ (one shape) and %.0f on %@ (the chevron): %.0f and %.0f",
                 CoreTextWidth(title), asked, one.identifier, asked + 11, more.identifier, plain, chevron]));
    [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
    // The rule alone (§6, the example of §4.6): a floor of 116 with a title of 100 without the chevron and one of 88
    // with it: 116 and 115, the cell 116.
    Expect([TSLaTeXPanelLayout cellWidthForCandidates:@[@(100 + 16), @(88 + 16 + 11)] floorWidth:116 leastWidth:57 columns:2 maximumGroupWidth:CGFLOAT_MAX] == 116
           && [TSLaTeXPanelLayout cellWidthForCandidates:@[@(100 + 16), @(88 + 16 + 11)] floorWidth:0 leastWidth:57 columns:2 maximumGroupWidth:CGFLOAT_MAX] == 116
           && [TSLaTeXPanelLayout cellWidthForCandidates:@[@300] floorWidth:116 leastWidth:57 columns:2 maximumGroupWidth:CGFLOAT_MAX] == 180
           && [TSLaTeXPanelLayout cellWidthForCandidates:@[] floorWidth:116 leastWidth:57 columns:2 maximumGroupWidth:CGFLOAT_MAX] == 116,
           name(@"widths: max(floor, candidates), at most 180"));
    // A page of words is no wider than 520 points: six cells of 116 are made (520 - 5 x 4) / 6 = 83 wide.
    Expect([TSLaTeXPanelLayout cellWidthForCandidates:@[] floorWidth:116 leastWidth:57 columns:6 maximumGroupWidth:CGFLOAT_MAX] == 83,
           name(@"widths: a page of words at most 520 points wide"));
    (void)w;
}

// The frame of the window by the table of §4.6 (rows A, B, C, D, their borders, fractions and equalities), for both
// editions with their constants only (the lower row 241 high below 4 segments, or 503 below 6), and whether the window
// is put on the screen (only on a screen larger than its frame alone).
static void CheckFitTable(void) {
    const CGFloat m = 20, s = 12, b = [TSLaTeXPanelLayout scrollerHeight];
    const NSSize F = NSMakeSize(2, 28);
    struct { const char *edition; CGFloat lowerHeight, lowerControls; } editions[] = {{"international", 241, 400}, {"in-house", 503, 470}};
    for (size_t e = 0; e < 2; e++) {
        CGFloat Gl = editions[e].lowerHeight;
        NSArray *controls = @[[NSValue valueWithSize:NSMakeSize(480, 24)], [NSValue valueWithSize:NSMakeSize(editions[e].lowerControls, 24)]];
        NSArray *groups = @[[NSValue valueWithSize:NSMakeSize(392, 201)], [NSValue valueWithSize:NSMakeSize(481.3, Gl)]];
        // K1w = K0w = ceil(max(392, 481.3, 480) + 40) = 522; K1h = K0h = ceil(20 + 24 + 12 + 201 + 20 + 24 + 12 + Gl + 20).
        CGFloat K1w = 522, K1h = ceil(m + (24 + s + 201 + m) + (24 + s + Gl + m)), H1 = K1h + F.height;
        const char *edition = editions[e].edition;
        NSString *(^say)(NSString *) = ^NSString *(NSString *what) { return [NSString stringWithFormat:@"fit table (%s): %@", edition, what]; };
        TSLaTeXPanelFit *fit;
        // A: both enough, at the equality of both.
        fit = [TSLaTeXPanelLayout fitGroups:groups controls:controls spacing:s margin:m frame:F visible:NSMakeSize(K1w + F.width, H1)];
        Expect(!fit.scrollsWhole && NSEqualSizes(fit.contentSize, NSMakeSize(K1w, K1h)) && [fit.groupScrolls isEqual:(@[@NO, @NO])], say(@"A at the equalities: rows apart, (K1w, K1h)"));
        // No screen (a size of 0): as A, no row scrolls.
        fit = [TSLaTeXPanelLayout fitGroups:groups controls:controls spacing:s margin:m frame:F visible:NSMakeSize(0, 300)];
        Expect(!fit.scrollsWhole && NSEqualSizes(fit.contentSize, NSMakeSize(K1w, K1h)) && [fit.groupScrolls isEqual:(@[@NO, @NO])], say(@"no screen: as A, unlimited"));
        // C: one point too narrow, height enough: all scrolls, the window as wide as the screen and as high as H0.
        fit = [TSLaTeXPanelLayout fitGroups:groups controls:controls spacing:s margin:m frame:F visible:NSMakeSize(K1w + F.width - 1, H1)];
        Expect(fit.scrollsWhole && NSEqualSizes(fit.contentSize, NSMakeSize(K1w - 1, K1h)) && NSEqualSizes(fit.documentSize, NSMakeSize(K1w, K1h)), say(@"C: width short by 1"));
        // B: one point too low: all scrolls.
        fit = [TSLaTeXPanelLayout fitGroups:groups controls:controls spacing:s margin:m frame:F visible:NSMakeSize(2000, H1 - 1)];
        Expect(fit.scrollsWhole && NSEqualSizes(fit.contentSize, NSMakeSize(K1w, K1h - 1)), say(@"B: height short by 1"));
        // D: both short.
        fit = [TSLaTeXPanelLayout fitGroups:groups controls:controls spacing:s margin:m frame:F visible:NSMakeSize(K1w + F.width - 1, H1 - 1)];
        Expect(fit.scrollsWhole && NSEqualSizes(fit.contentSize, NSMakeSize(K1w - 1, K1h - 1)), say(@"D: both short"));
        // A row wider than the screen leaves: it scrolls alone (A with Su), or, one point lower, all scrolls (B1) with
        // K0h found apart (not K1h less the scroller).
        NSArray *wide = @[[NSValue valueWithSize:NSMakeSize(700, 201)], groups[1]];
        CGFloat Vw = 700, inner = Vw - F.width - 2 * m, K1wWide = ceil(MAX(inner, 481.3) + 2 * m), K0wWide = ceil(700 + 2 * m);
        fit = [TSLaTeXPanelLayout fitGroups:wide controls:controls spacing:s margin:m frame:F visible:NSMakeSize(Vw, H1 + b)];
        Expect(!fit.scrollsWhole && [fit.groupScrolls isEqual:(@[@YES, @NO])] && NSEqualSizes(fit.contentSize, NSMakeSize(K1wWide, K1h + b)), say(@"A with a row scrolling alone"));
        fit = [TSLaTeXPanelLayout fitGroups:wide controls:controls spacing:s margin:m frame:F visible:NSMakeSize(Vw, H1 + b - 1)];
        Expect(fit.scrollsWhole && NSEqualSizes(fit.documentSize, NSMakeSize(K0wWide, K1h)) && NSEqualSizes(fit.contentSize, NSMakeSize(Vw - F.width, K1h)), say(@"B1: K0h apart"));
        // B1: what has to move is told by the place shown less the scrollers, for each style of scroller.
        for (NSNumber *style in @[@(NSScrollerStyleLegacy), @(NSScrollerStyleOverlay)]) {
            NSScrollView *whole = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, fit.contentSize.width, fit.contentSize.height)];
            whole.scrollerStyle = style.integerValue;
            whole.hasHorizontalScroller = YES; whole.hasVerticalScroller = YES; whole.autohidesScrollers = YES;
            whole.documentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, fit.documentSize.width, fit.documentSize.height)];
            [whole tile];
            NSSize shown = whole.contentView.bounds.size;
            BOOL sideways = shown.width < fit.documentSize.width, down = shown.height < fit.documentSize.height;
            BOOL legacy = style.integerValue == NSScrollerStyleLegacy;
            Expect(sideways && down == legacy, say([NSString stringWithFormat:@"B1 with %@ scrollers: sideways, %@ (%@ of %@)", legacy ? @"legacy" : @"overlay",
                                                    legacy ? @"and down" : @"not down", NSStringFromSize(shown), NSStringFromSize(fit.documentSize)]));
        }
        // A screen no larger than the frame: the sizes alone, nothing below 0; the window put on it only when larger.
        fit = [TSLaTeXPanelLayout fitGroups:groups controls:controls spacing:s margin:m frame:F visible:F];
        Expect(fit.scrollsWhole && NSEqualSizes(fit.contentSize, NSZeroSize), say(@"a screen as large as the frame: no content"));
        fit = [TSLaTeXPanelLayout fitGroups:groups controls:controls spacing:s margin:m frame:F visible:NSMakeSize(1, 10)];
        Expect(fit.scrollsWhole && NSEqualSizes(fit.contentSize, NSZeroSize), say(@"a screen smaller than the frame: no content, not below 0"));
    }
    Expect(![TSLaTeXPanelLayout placesWindowWithFrame:NSMakeSize(2, 30) inVisible:NSMakeSize(800, 30)]
           && [TSLaTeXPanelLayout placesWindowWithFrame:NSMakeSize(2, 30) inVisible:NSMakeSize(800, 31)]
           && ![TSLaTeXPanelLayout placesWindowWithFrame:NSMakeSize(2, 30) inVisible:NSMakeSize(2, 600)]
           && ![TSLaTeXPanelLayout placesWindowWithFrame:NSMakeSize(2, 30) inVisible:NSMakeSize(0, 0)],
           @"fit table: the window is put on a screen only when it is larger than the frame (Vh 31 over Fh 30: yes; Vh = Fh: no)");
}

// The pictures of the menus of a button's shapes keep their width to their height: the symbols' (32 or 30 by 37) as
// high as before, the in-house question numbers (57, 105 or 113 by 35) and a generic icon (54 by 37) at the same scale
// as them, a picture higher than 37 made 24.7 high, one wider than 80 points made 80 wide.
static void CheckMenuPictures(void) {
    struct { const char *name; CGFloat width, height; } pictures[] = {
        {"menu-picture-symbol", 32, 37}, {"menu-picture-narrow", 30, 37}, {"menu-picture-generic", 54, 37},
        {"menu-picture-label", 57, 35}, {"menu-picture-number", 105, 35}, {"menu-picture-labelled", 113, 35},
        {"menu-picture-tall", 20, 60}, {"menu-picture-widest", 400, 35}};
    const CGFloat symbolScale = 24.7 / 37;
    for (size_t i = 0; i < sizeof pictures / sizeof pictures[0]; i++) {
        NSString *name = @(pictures[i].name);
        NSSize size = NSMakeSize(pictures[i].width, pictures[i].height);
        NSImage *picture = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [[NSColor blackColor] setFill];
            NSRectFill(NSInsetRect(rect, 2, 2));
            return YES;
        }];
        [picture setName:name];
        for (NSString *usage in @[@"what it is for", @""]) {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
            [TSLaTeXPanelPictures setTitle:name picture:name usage:usage ofMenuItem:item];
            NSTextAttachment *attachment = item.attributedTitle.length
                ? [item.attributedTitle attribute:NSAttachmentAttributeName atIndex:0 effectiveRange:NULL] : nil;
            NSSize shown = attachment.bounds.size, drawn = attachment.image.size;
            NSString *(^say)(NSString *) = ^NSString *(NSString *what) {
                return [NSString stringWithFormat:@"menu picture %@ (%@%@): %@, shown %@", name, NSStringFromSize(size), usage.length ? @" with its use" : @"", what, NSStringFromSize(shown)];
            };
            Expect(attachment != nil && shown.height > 0, say(@"has its picture"));
            if (attachment == nil || !(shown.height > 0))
                continue;
            Expect(fabs(shown.width / shown.height - size.width / size.height) < 0.001 && NSEqualSizes(shown, drawn), say(@"its width to its height as the picture's"));
            Expect(shown.height <= 24.7 + 0.001 && shown.width <= 80 + 0.001, say(@"no higher than 24.7, no wider than 80"));
            if (size.height <= 37 && size.width * symbolScale <= 80)
                Expect(fabs(shown.height - size.height * symbolScale) < 0.001, say(@"at the symbols' scale (37 to 24.7)"));
            Expect(NSEqualSizes([NSImage imageNamed:name].size, size), say(@"the picture itself left as it was"));
        }
        [picture setName:nil];
    }
}

static NSArray<NSAccessibilityCustomAction *> *ShapeActions(NSCell *cell) {
    NSArray<NSAccessibilityCustomAction *> *all = cell.accessibilityCustomActions;
    return all.count >= 2 ? [all subarrayWithRange:NSMakeRange(1, all.count - 2)] : @[];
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
    CheckPanelArrangement(language, panel, w, name);
    if ([language isEqual:@"Base"] && outlinesOnHover) {
        CheckEveryButton(panel, listener, name);
        CheckWidthRules(panel, w, name);
    }
    // What the buttons insert as TeXShop comes with them: the completion.plist of the former versions.
    NSDictionary *completion = [NSDictionary dictionaryWithContentsOfFile:@(getenv("TS_BUNDLED_COMPLETION") ?: "")];
    Expect(completion != nil, name(@"the former completion.plist is given"));
    // Every kind of button posts the command of the shape it shows, as the catalog has it.
    TSLaTeXPanelCatalog *catalog = TSLaTeXPanelStore.sharedStore.catalog;
    struct { const char *outlet, *action, *key; NSInteger tag; const char *command; } buttons[] = {
        {"environbuttonmatrix", "putenvironments:", "Environments", 4, "\\[ #SEL##INS# %\n\\]"},
        {"typefacebuttonmatrix", "puttypeface:", "Typeface", 2, "\\textit{#SEL##INS#}"},
        {"functionsbuttonmatrix", "putfunctions1:", "Functions", 9, "\\csc "},
        {"mathbuttonmatrix", "putmath:", "Math", 35, "\\overset{#INS#}{#SEL#}"},
        {"symbolsbuttonmatrix", "putsymbols:", "Symbols", 20, "\\leq "},
        {"greekbuttonmatrix", "putgreek:", "Greek", 44, "\\ell "},
        {"intlbuttonmatrix", "putintl:", "International", 42, "\\'{#SEL##INS#}"},
        {"custombuttonmatrix", "putcustomized:", "Customized", 3, "\\subsection{#SEL##INS#}"},
        {"arrowsbuttonmatrix", "putarrows:", "ArrowsLogic", 0, "\\to "},
    };
    for (size_t i = 0; i < sizeof buttons / sizeof buttons[0]; i++) {
        NSMatrix *m = [panel valueForKey:@(buttons[i].outlet)];
        [m selectCellWithTag:buttons[i].tag];
        [listener.posted removeAllObjects];
        ((void (*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(@(buttons[i].action)), m);
        NSString *expected = @(buttons[i].command);
        NSString *identifier = [NSString stringWithFormat:@"%s.%ld", buttons[i].key, (long)buttons[i].tag];
        Expect([listener.posted.lastObject isEqual:expected] && [[catalog defaultButtonWithIdentifier:identifier].displayedShape.command isEqual:expected],
               name([NSString stringWithFormat:@"%s posts %@", buttons[i].action, expected]));
    }
    // Six columns of six rows on the Document page: the eighteen buttons TeXShop comes with are outlined and the
    // eighteen empty places stay empty. They show the command they insert.
    NSMatrix *custom = [panel valueForKey:@"custombuttonmatrix"];
    NSArray *customized = completion[@"Customized"];
    NSArray<NSString *> *customNames = @[@"\\part", @"\\chapter", @"\\section", @"\\subsection", @"\\subsubsection", @"\\paragraph",
                                         @"\\part*", @"\\chapter*", @"\\section*", @"\\subsection*", @"\\subsubsection*", @"\\paragraph*",
                                         @"\\title", @"\\author", @"\\date", @"\\maketitle", @"\\footnote", @"\\href"];
    Expect(customized.count == 24, name(@"completion.plist has the 12 custom commands it came with"));
    Expect(custom.numberOfRows == 6 && custom.numberOfColumns == 6 && NSEqualSizes(custom.cellSize, ((NSMatrix *)[panel valueForKey:@"functionsbuttonmatrix"]).cellSize),
           name([NSString stringWithFormat:@"6 rows of 6 custom buttons as large as the Functions buttons (%ldx%ld)", (long)custom.numberOfRows, (long)custom.numberOfColumns]));
    for (NSInteger tag = 0; tag < 36; tag++) {
        NSButtonCell *cell = [custom cellWithTag:tag];
        BOOL used = tag < (NSInteger)customNames.count;
        NSString *shown = used && tag < (NSInteger)customNames.count ? customNames[tag] : @"";
        Expect(used ? ([cell.title isEqual:shown] && cell.isBordered && cell.isEnabled) : !cell.isBordered,
               name([NSString stringWithFormat:@"Document page button %ld %@ (%@)", (long)tag, used ? shown : @"stays empty", cell.title]));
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
    // The titles are set again whenever the store tells of a change, though the panel is laid out again only when a
    // title or a chevron changed: they stay in the color of text, and a title longer than its cell still loses its
    // middle (\sub…tion*) instead of being cut off at its end (#100).
    [NSNotificationCenter.defaultCenter postNotificationName:@"TSLaTeXPanelButtonsDidChangeNotification" object:nil];
    for (NSString *outlet in @[@"environbuttonmatrix", @"typefacebuttonmatrix", @"functionsbuttonmatrix", @"custombuttonmatrix", @"mathbuttonmatrix"]) {
        NSMatrix *matrix = [panel valueForKey:outlet];
        BOOL colored = YES, eliding = YES;
        for (NSButtonCell *cell in matrix.cells) {
            if (!cell.title.length)
                continue;
            NSAttributedString *title = cell.attributedTitle;
            colored = colored && [[title attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] isEqual:NSColor.labelColor];
            eliding = eliding && ((NSParagraphStyle *)[title attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL]).lineBreakMode == NSLineBreakByTruncatingMiddle;
        }
        Expect(colored && eliding, name([outlet stringByAppendingString:@" keep the color of text and lose the middle of a long title after the store tells of a change"]));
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
            // A point inside each frame, away from the title or picture: 1 point inside its edge, where no picture draws
            // (fit-latex-panel-images.py keeps 2 points clear on every side).
            NSPoint p1 = NSMakePoint(NSMidX(f1), NSMinY(f1) + 1), p2 = NSMakePoint(NSMidX(f2), NSMinY(f2) + 1);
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
    // Each environment and typeface button shows its short title, as TeXShop comes with it, the same in every
    // language: the environment it begins or the command it inserts; begin…end for the one that takes the name from
    // the selection.
    {
        NSDictionary<NSString *, NSString *> *some = @{@"Environments.0": @"itemize", @"Environments.4": @"\\[ \\]", @"Environments.7": @"equation",
            @"Environments.13": @"pmatrix", @"Environments.25": @"begin…end", @"Typeface.0": @"\\emph", @"Typeface.1": @"\\textbf", @"Typeface.3": @"\\textsc",
            @"Typeface.19": @"\\mathcal", @"Typeface.9": @"\\textnormal"};
        NSUInteger seen = 0;
        for (NSString *group in @[@"Environments", @"Typeface"]) {
            NSMatrix *matrix = [panel valueForKey:[group isEqual:@"Environments"] ? @"environbuttonmatrix" : @"typefacebuttonmatrix"];
            for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:group]) {
                NSInteger tag = [catalog tagOfButton:button.identifier];
                NSString *title = [catalog titleBaseOfShapeIdentifier:button.displayedShape.identifier];
                seen += some[button.identifier] != nil && [some[button.identifier] isEqual:title];
                Expect(title.length && [[matrix cellWithTag:tag].title isEqual:title] && [((NSButtonCell *)[matrix cellWithTag:tag]).attributedTitle.string isEqual:title],
                       name([NSString stringWithFormat:@"%@ shows %@ (%@)", button.identifier, title, [matrix cellWithTag:tag].title]));
            }
        }
        Expect(seen == some.count, name([NSString stringWithFormat:@"the short titles of the environment and typeface buttons are those of the layout (%lu of %lu)", (unsigned long)seen, (unsigned long)some.count]));
    }
    // Every Math, Symbols and Greek button shows the picture of the shape it shows, as TeX sets it, with no title,
    // and VoiceOver reads the name of that shape: \varepsilon, \vartheta, \varrho and \varsigma are not shown as
    // other letters.
    NSString *panelLanguage = catalog.currentLanguage;
    {
        NSDictionary<NSString *, NSString *> *some = @{@"Math.3": @"mn3", @"Symbols.42": @"m7", @"Symbols.0": @"s56", @"Symbols.20": @"s45v2", @"Greek.6": @"g7", @"Greek.44": @"m4"};
        NSUInteger seen = 0;
        for (NSString *group in @[@"Math", @"Symbols", @"Greek", @"ArrowsLogic"]) {
            NSMatrix *m = [panel valueForKey:[group isEqual:@"ArrowsLogic"] ? @"arrowsbuttonmatrix" : [group.lowercaseString stringByAppendingString:@"buttonmatrix"]];
            for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:group]) {
                NSButtonCell *cell = [m cellWithTag:[catalog tagOfButton:button.identifier]];
                NSString *picture = button.displayedShape.pictureName, *read = [catalog nameOfShape:button.displayedShape language:panelLanguage];
                seen += [some[button.identifier] isEqual:picture];
                Expect(picture.length && [cell.image.name isEqual:picture] && cell.image != nil && cell.title.length == 0 && cell.imagePosition == NSImageOnly
                       && [cell.accessibilityLabel isEqual:read] && ![read containsString:@"#"],
                       name([NSString stringWithFormat:@"%@ shows %@ and is read as %@ (%@, %@)", button.identifier, picture, read, cell.image.name, cell.accessibilityLabel]));
            }
        }
        Expect(seen == some.count, name([NSString stringWithFormat:@"the pictures of the symbols are those of the layout (%lu of %lu)", (unsigned long)seen, (unsigned long)some.count]));
    }
    // The bracket keys, tags 0-7 of Symbols: the picture of the pair as it is, read as the pair (a text of two commands is
    // not named by the first), with a menu of six shapes; tags 50
    // and 51 are \cdots and \vdots.
    {
        NSMatrix *m = [panel valueForKey:@"symbolsbuttonmatrix"];
        NSArray<NSString *> *reads = @[@"()", @"\\{\\}", @"[]", @"\\langle \\rang…", @"\\lvert \\rvert", @"\\lVert \\rVert", @"\\lfloor \\rflo…", @"\\lceil \\rceil"];
        for (NSInteger tag = 0; tag < 8; tag++) {
            NSButtonCell *cell = [m cellWithTag:tag];
            NSString *picture = [NSString stringWithFormat:@"s%ld", (long)tag + 56];
            Expect([cell.image.name isEqual:picture] && cell.image != nil && cell.title.length == 0 && cell.imagePosition == NSImageOnly && cell.isEnabled
                   && [cell.accessibilityLabel isEqual:reads[(NSUInteger)tag]] && [NSStringFromClass(cell.class) isEqual:@"TSLaTeXPanelVariantButtonCell"] && ShapeActions(cell).count == 6,
                   name([NSString stringWithFormat:@"bracket key %ld shows %@, is read as %@ and offers six shapes (%@)", (long)tag, picture, reads[(NSUInteger)tag], cell.accessibilityLabel]));
        }
        Expect([[m cellWithTag:50].accessibilityLabel isEqual:@"\\ldots"] && [[m cellWithTag:51].accessibilityLabel isEqual:@"\\cdots"] && [[m cellWithTag:52].accessibilityLabel isEqual:@"\\vdots"] && [m cellWithTag:51].isEnabled,
               name(@"Symbols tags 50, 51 and 52 are \\ldots, \\cdots and \\vdots"));
    }
    // Every page leaves its empty places out of what VoiceOver reads, and only them.
    {
        NSDictionary<NSString *, NSString *> *outlets = Outlets();
        NSInteger emptyPlaces = 0;
        for (NSString *group in catalog.groups) {
            if (outlets[group] == nil)
                continue;
            NSMatrix *m = [panel valueForKey:outlets[group]];
            NSInteger buttons = 0, empty = 0;
            BOOL apart = YES;
            for (NSButtonCell *cell in m.cells) {
                BOOL has = [TSLaTeXPanelStore.sharedStore buttonOfTag:cell.tag inGroup:group] != nil;
                has ? buttons++ : empty++;
                apart = apart && cell.isAccessibilityElement == has;
                if (!has)
                    apart = apart && cell.image == nil && cell.title.length == 0 && !cell.isEnabled && !cell.isBordered && ShapeActions(cell).count == 0;
            }
            NSInteger blank = 0;
            for (id child in m.accessibilityChildren)
                if ([ChildName(child) hasPrefix:@"<"])
                    blank++;
            emptyPlaces += empty;
            Expect(m != nil && apart && (NSInteger)m.accessibilityChildren.count == buttons && blank == 0
                   && (NSUInteger)empty == [catalog emptyTagsOfGroup:group].count,
                   name([NSString stringWithFormat:@"%@ shows VoiceOver its %ld buttons and none of its %ld empty places (%lu children, %ld unnamed)",
                         group, (long)buttons, (long)empty, (unsigned long)m.accessibilityChildren.count, (long)blank]));
        }
        Expect(emptyPlaces > 2, name([NSString stringWithFormat:@"the pages have empty places (%ld)", (long)emptyPlaces]));
    }
    // The empty set button offers \varnothing as another shape: a click inserts the shape chosen, the menu of its
    // corner (here its VoiceOver actions, which choose the same way) chooses a shape, which the button then shows
    // and LaTeXPanelButtons keeps; choosing \emptyset again keeps that choice. A kept choice of a shape that is not
    // there shows the first shape.
    {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
        NSMatrix *symbols = [panel valueForKey:@"symbolsbuttonmatrix"];
        NSButtonCell *cell = [symbols cellWithTag:42];
        NSString *own = @"\\emptyset ";
        NSString *(^kept)(void) = ^NSString *{ return [defaults dictionaryForKey:TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"][@"Chosen"]; };
        void (^click)(void) = ^{ [listener.posted removeAllObjects]; [symbols selectCellWithTag:42]; [panel putsymbols:symbols]; };
        Expect([NSStringFromClass(cell.class) isEqual:@"TSLaTeXPanelVariantButtonCell"] && ShapeActions(cell).count == 2
               && [ShapeActions(cell)[0].name isEqual:@"\\emptyset"] && [ShapeActions(cell)[1].name isEqual:@"\\varnothing"],
               name(@"the empty set button offers \\emptyset and \\varnothing"));
        click();
        Expect([listener.posted.lastObject isEqual:own] && [cell.image.name isEqual:@"m7"], name(@"the empty set button inserts \\emptyset at first"));
        [listener.posted removeAllObjects];
        ShapeActions(cell)[1].handler();
        Expect([listener.posted.lastObject isEqual:@"\\varnothing "] && [cell.image.name isEqual:@"m7v2"] && cell.image != nil
               && [cell.accessibilityLabel isEqual:@"\\varnothing"] && [kept() isEqual:@"Symbols.42/varnothing"],
               name(@"choosing \\varnothing inserts it, shows it and keeps it"));
        click();
        Expect([listener.posted.lastObject isEqual:@"\\varnothing "], name(@"the empty set button then inserts \\varnothing"));
        [listener.posted removeAllObjects];
        ShapeActions(cell)[0].handler();
        Expect([listener.posted.lastObject isEqual:own] && [cell.image.name isEqual:@"m7"] && [cell.accessibilityLabel isEqual:@"\\emptyset"]
               && [kept() isEqual:@"Symbols.42/emptyset"], name(@"choosing \\emptyset again keeps that choice"));
        for (id saved in @[@"Symbols.42/nothing", @5]) {
            [defaults setObject:@{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Chosen": saved}}} forKey:TSLaTeXPanelButtonsKey];
            click();
            Expect([listener.posted.lastObject isEqual:own] && [cell.image.name isEqual:@"m7"], name([NSString stringWithFormat:@"a kept choice %@ shows and inserts \\emptyset", saved]));
        }
        [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
    }
    // Every button with other shapes on the Math, Symbols and Greek pages (as many as the catalog has: 69 in the 22nd
    // version of the layout file, the 8 bracket keys among them), each
    // offering its first shape first. Choosing each shape inserts it, shows its picture and makes a click insert it;
    // choosing the first again keeps it as chosen. A shape is offered under the name of its text without the
    // tokens, and read by its name.
    {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSInteger count = 0, offering = 0;
        for (NSString *group in @[@"Math", @"Symbols", @"Greek"])
            for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:group])
                if (button.shapes.count > 1)
                    offering++;
        struct { const char *outlet, *action, *key; } groups[] = {
            {"mathbuttonmatrix", "putmath:", "Math"},
            {"symbolsbuttonmatrix", "putsymbols:", "Symbols"},
            {"greekbuttonmatrix", "putgreek:", "Greek"},
        };
        for (size_t g = 0; g < 3; g++) {
            NSMatrix *m = [panel valueForKey:@(groups[g].outlet)];
            for (NSButtonCell *cell in m.cells) {
                if (![NSStringFromClass(cell.class) isEqual:@"TSLaTeXPanelVariantButtonCell"]) continue;
                count++;
                NSInteger tag = cell.tag;
                NSArray<TSLaTeXPanelShape *> *shapes = [TSLaTeXPanelStore.sharedStore buttonOfTag:tag inGroup:@(groups[g].key)].shapes;
                TSLaTeXPanelButton *original = [catalog defaultButtonWithIdentifier:[catalog buttonIdentifierOfTag:tag inGroup:@(groups[g].key)] ?: @""];
                NSString *own = original.shapes.firstObject.command;
                NSArray<NSAccessibilityCustomAction *> *actions = ShapeActions(cell);
                TSLaTeXPanelButton *stored = [TSLaTeXPanelStore.sharedStore buttonOfTag:tag inGroup:@(groups[g].key)];
                Expect(own != nil && actions.count >= 2 && actions.count == shapes.count && [shapes.firstObject.command isEqual:own]
                       && [actions[0].name isEqual:[catalog nameOfShape:shapes.firstObject inButton:stored language:panelLanguage]],
                       name([NSString stringWithFormat:@"%@ offers its first shape first", own]));
                for (NSInteger i = (NSInteger)MIN(actions.count, shapes.count) - 1; i >= 0; i--) {
                    TSLaTeXPanelShape *shape = shapes[(NSUInteger)i];
                    NSString *command = shape.command, *picture = shape.pictureName;
                    [listener.posted removeAllObjects];
                    actions[i].handler();
                    BOOL chosen = picture.length && [actions[i].name isEqual:[catalog nameOfShape:shape inButton:stored language:panelLanguage]] && [listener.posted.lastObject isEqual:command]
                        && [cell.image.name isEqual:picture] && cell.image != nil && [cell.accessibilityLabel isEqual:[catalog nameOfShape:shape language:panelLanguage]];
                    [listener.posted removeAllObjects];
                    [m selectCellWithTag:tag];
                    ((void (*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(@(groups[g].action)), m);
                    Expect(chosen && [listener.posted.lastObject isEqual:command],
                           name([NSString stringWithFormat:@"%@: choosing %@ shows %@ and a click inserts it", own, actions[i].name, picture]));
                }
            }
        }
        Expect(count == offering && offering > 8, name([NSString stringWithFormat:@"the %ld buttons of the catalog with other shapes offer them (%ld)", (long)offering, (long)count]));
        NSDictionary *stored = [defaults dictionaryForKey:TSLaTeXPanelButtonsKey][@"Buttons"];
        BOOL first = (NSInteger)stored.count == offering;
        for (NSString *identifier in stored)
            first = first && [stored[identifier][@"Chosen"] isEqual:[TSLaTeXPanelStore.sharedStore buttonWithIdentifier:identifier].shapes.firstObject.identifier]
                && [stored[identifier] count] == 1;
        Expect(first, name([NSString stringWithFormat:@"choosing each button's first shape again keeps only that choice (%@)", stored]));
        Expect([defaults objectForKey:TSLaTeXPanelLegacyShapesKey] == nil, name(@"LaTeXPanelShapes is not written"));
        [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
    }
    // The pictures of the symbols in the color of text: dark in light appearance, light in dark appearance,
    // whether or not the application has asked for templates (TSTextView does in dark appearance).
    for (NSString *outlet in @[@"mathbuttonmatrix", @"symbolsbuttonmatrix", @"greekbuttonmatrix"])
    for (NSNumber *template in @[@NO, @YES]) {
        // A symbol with strokes thick enough to have opaque pixels (\supset on Symbols, whose tag 5 is the thin \|).
        NSButtonCell *symbol = [[panel valueForKey:outlet] cellWithTag:[outlet isEqual:@"symbolsbuttonmatrix"] ? 12 : 5];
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

// The panel draws its buttons from LaTeXPanelButtons as it changes, whoever changes it: a changed environment,
// typeface or custom button shows the environment or command it now inserts, a button given a name shows it, and
// a text that begins with neither shows its first visible characters. Thirty custom buttons fill the five rows and
// the last one can be pressed; the panel keeps its top left corner, and the custom buttons stay as large as the
// Functions buttons whatever their titles. No file is watched or opened, and the button that opens the settings is
// shown in its place.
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


// A screen too narrow for a group: that group scrolls sideways, the window is inside the screen and its last
// button can be scrolled to; too small even so (in width, or only in height): everything scrolls in one scroll
// view, in a window the screen holds, and the segmented controls, the settings button and the last button of the
// lower group can be scrolled to. Back on a large screen, the panel is as it was.
static void CheckFit(NSString *language, TSLaTeXPanelController *panel, NSWindow *w) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMatrix *custom = [panel valueForKey:@"custombuttonmatrix"];
    {
        [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
        NSArray<NSTabView *> *pages = [panel valueForKey:@"buttonPages"];
        NSArray<NSSegmentedControl *> *choosers = [panel valueForKey:@"pageChoosers"];
        NSButton *gear = [panel valueForKey:@"settingsButton"];
        NSRect normal = w.frame;
        NSSize chrome = NSMakeSize(NSWidth(w.frame) - NSWidth(w.contentView.bounds), NSHeight(w.frame) - NSHeight(w.contentView.bounds));
        CGFloat groups[2] = {0, 0}, controls = NSWidth(choosers[1].frame) + 2 * (NSWidth(gear.frame) + 8);
        for (NSUInteger i = 0; i < 2; i++) {
            for (NSTabViewItem *item in pages[i].tabViewItems) {
                NSRect all = NSZeroRect;
                for (NSView *v in item.view.subviews) all = NSIsEmptyRect(all) ? v.frame : NSUnionRect(all, v.frame);
                groups[i] = MAX(groups[i], NSWidth(all));
            }
            controls = MAX(controls, NSWidth(choosers[i].frame));
        }
        // The least each row can be: a page of words narrows down to its compiled cells (Custom as Functions), a page of
        // symbols keeps its size. A row scrolls alone on a screen narrower than the least it can be, wide enough for
        // the controls and the other row.
        TSLaTeXPanelCatalog *catalog = TSLaTeXPanelStore.sharedStore.catalog;
        NSString *nibLanguage = [language isEqual:@"Base"] ? nil : language;
        CGFloat least[2] = {0, 0};
        for (NSString *group in catalog.groups) {
            NSUInteger row = [catalog tierOfGroup:group] == TSLaTeXPanelTierUpper ? 0 : 1;
            NSMatrix *matrix = [panel valueForKey:Outlets()[group]];
            CGFloat width = NSWidth(matrix.frame);
            if ([catalog groupHasVariableWidth:group]) {
                CGFloat cell = [catalog cellSizeOfGroup:[group isEqual:@"Customized"] ? @"Functions" : group language:nibLanguage].width;
                width = [TSLaTeXPanelLayout groupWidthOfCellWidth:cell columns:matrix.numberOfColumns];
            }
            least[row] = MAX(least[row], width);
        }
        NSUInteger wide = least[0] >= least[1] ? 0 : 1;
        CGFloat inner = ceil(MAX(controls, least[1 - wide]) + 10);
        BOOL alone = inner < least[wide];
        // In Base and the languages whose upper segmented control is wider than the symbols, no row can scroll alone:
        // a screen too narrow for the symbols is too narrow for the control above them, and all of the panel scrolls.
        printf("FIT %s least rows %.0f, %.0f; controls %.0f: %s\n", language.UTF8String, least[0], least[1], controls,
               alone ? (wide == 0 ? "the upper row scrolls alone" : "the lower row scrolls alone") : "no row scrolls alone");
        if (alone) {
            NSRect screen = NSMakeRect(0, 0, inner + 40 + chrome.width, 3000);
            TSLaTeXPanelLayout.visibleFrameForChecks = [NSValue valueWithRect:screen];
            [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
            NSScrollView *scroll = pages[wide].enclosingScrollView;
            Expect(scroll != nil && scroll.hasHorizontalScroller && pages[1 - wide].enclosingScrollView == nil && pages[1 - wide].superview == w.contentView
                   && NSWidth(w.frame) <= NSWidth(screen) && NSHeight(w.frame) <= NSHeight(screen) && choosers[0].superview == w.contentView && gear.superview == w.contentView,
                   [NSString stringWithFormat:@"fit: on a narrow screen only the wide group scrolls sideways (%.0f in %.0f)", NSWidth(w.frame), NSWidth(screen)]);
            Expect(NSContainsRect(w.contentView.bounds, [scroll convertRect:scroll.bounds toView:nil]) && NSMinY(choosers[wide].frame) > NSMaxY(scroll.frame),
                   @"fit: the scrolled group is inside the window, below its segmented control");
            // Its last button, at the right end, comes into view.
            NSMatrix *rightmost = nil;
            CGFloat right = 0;
            for (NSTabViewItem *item in pages[wide].tabViewItems)
                for (NSView *v in item.view.subviews)
                    if ([v isKindOfClass:NSMatrix.class] && NSMaxX(v.frame) >= right) { right = NSMaxX(v.frame); rightmost = (NSMatrix *)v; }
            for (NSTabViewItem *item in pages[wide].tabViewItems)
                if ([rightmost isDescendantOf:item.view]) [pages[wide] selectTabViewItem:item];
            NSRect last = [rightmost cellFrameAtRow:0 column:rightmost.numberOfColumns - 1];
            Expect(!NSContainsRect(scroll.documentVisibleRect, [rightmost convertRect:last toView:scroll.documentView]), @"fit: the last button is out of view at first");
            [scroll.contentView scrollToPoint:NSMakePoint(NSWidth(pages[wide].frame) - NSWidth(scroll.contentView.bounds), scroll.contentView.bounds.origin.y)];
            [scroll reflectScrolledClipView:scroll.contentView];
            Expect(NSContainsRect(scroll.documentVisibleRect, [rightmost convertRect:last toView:scroll.documentView]), @"fit: scrolled sideways, the last button is in view");
        }
        // Too small in width, then only in height: everything scrolls.
        for (NSValue *small in @[[NSValue valueWithRect:NSMakeRect(0, 0, 320, 220)], [NSValue valueWithRect:NSMakeRect(0, 0, 4000, 160)]]) {
            TSLaTeXPanelLayout.visibleFrameForChecks = small;
            [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
            NSScrollView *whole = [panel valueForKey:@"wholeScroll"];
            NSView *document = whole.documentView;
            BOOL inside = NSWidth(w.frame) <= NSWidth(small.rectValue) && NSHeight(w.frame) <= NSHeight(small.rectValue);
            BOOL reached = whole.superview == w.contentView && choosers[0].superview == document && choosers[1].superview == document && gear.superview == document
                && pages[0].superview == document && pages[1].superview == document && pages[0].enclosingScrollView == whole;
            for (NSView *v in @[choosers[0], choosers[1], gear, pages[1]])
                reached = reached && NSContainsRect(document.bounds, v.frame);
            Expect(inside && reached, [NSString stringWithFormat:@"fit: on a screen of %@ all of the panel scrolls in a window inside it (%@)", NSStringFromSize(small.rectValue.size), NSStringFromSize(w.frame.size)]);
            // The bottom right: the last custom button and the settings button can be scrolled to and used.
            for (NSUInteger g = 0; g < pages.count; g++)
                for (NSInteger i = 0; i < pages[g].numberOfTabViewItems; i++)
                    if ([custom isDescendantOf:[pages[g] tabViewItemAtIndex:i].view]) { choosers[g].selectedSegment = i; [choosers[g] sendAction:choosers[g].action to:choosers[g].target]; }
            NSRect cell = [custom convertRect:[custom cellFrameAtRow:custom.numberOfRows - 1 column:custom.numberOfColumns - 1] toView:document];
            [document scrollRectToVisible:cell];
            Expect(NSContainsRect(whole.documentVisibleRect, cell), @"fit: the last button of the lower group scrolled into view");
            [document scrollRectToVisible:gear.frame];
            Expect(NSContainsRect(whole.documentVisibleRect, gear.frame) && gear.action != NULL, @"fit: the settings button scrolled into view");
        }
        TSLaTeXPanelLayout.visibleFrameForChecks = nil;
        [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
        Expect(pages[0].superview == w.contentView && pages[1].superview == w.contentView && gear.superview == w.contentView
               && [[panel valueForKey:@"wholeScroll"] superview] == nil && NSEqualSizes(w.frame.size, normal.size),
               @"fit: back on a large screen, the panel is as it was");
        // The rule itself: a group too wide scrolls sideways; a window too large scrolls whole.
        NSArray *rows = @[[NSValue valueWithSize:NSMakeSize(640, 100)], [NSValue valueWithSize:NSMakeSize(300, 100)]];
        NSArray *bars = @[[NSValue valueWithSize:NSMakeSize(500, 20)], [NSValue valueWithSize:NSMakeSize(200, 20)]];
        TSLaTeXPanelFit *fit = [TSLaTeXPanelLayout fitGroups:rows controls:bars spacing:12 margin:20 frame:NSMakeSize(0, 28) visible:NSMakeSize(620, 900)];
        Expect(!fit.scrollsWhole && [fit.groupScrolls isEqual:(@[@YES, @NO])] && fit.contentSize.width == 620 && fit.rowWidth == 580,
               @"fit: inner width 580, controls 500, group 640: the group scrolls, the window 580 wide inside");
        bars = @[[NSValue valueWithSize:NSMakeSize(590, 20)], [NSValue valueWithSize:NSMakeSize(200, 20)]];
        fit = [TSLaTeXPanelLayout fitGroups:rows controls:bars spacing:12 margin:20 frame:NSMakeSize(0, 28) visible:NSMakeSize(620, 900)];
        Expect(fit.scrollsWhole && fit.contentSize.width == 620 && fit.documentSize.width == 680, @"fit: controls of 590: all of it scrolls");
    }

}

// The fit of the panel to a screen in a language (CheckFit).
// The panel made wider by its sides (#100): only its width can change, from the width it needs (the least) to what the
// screen leaves, its height staying; the pages of the lower row grow in one proportion, the widest as wide as the row,
// while the symbols of the upper row keep their cells. The width given is kept for the next time, and none is kept
// once it is brought back to the least.
// Whether the window of the checks is being sized by a side dragged (inLiveResize), as AppKit says while it is.
static BOOL TSChecksLiveResize = NO;

static void CheckWidening(NSString *language, NSString *path, TSLaTeXPanelController *panel, NSWindow *w) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    // The frames shown under the pointer, so that the pointer is followed over the matrices.
    [defaults setObject:@"YES" forKey:@"LPanelOutlines"];
    void (^layOut)(void) = ^{
        ((void (*)(id, SEL, BOOL))objc_msgSend)(panel, NSSelectorFromString(@"layoutPagesKeepingTop:"), YES);
    };
    void (^choose)(CGFloat) = ^(CGFloat width) {
        [panel setValue:@(width) forKey:@"chosenContentWidth"];
        layOut();
    };
    // A side dragged to a width: the window sized while it says it is in a live resize, then the end of it, as AppKit
    // tells them; the panel follows the notices of its window.
    {
        static IMP original = NULL;
        if (original == NULL) {
            Method method = class_getInstanceMethod(NSWindow.class, @selector(inLiveResize));
            original = method_getImplementation(method);
            method_setImplementation(method, imp_implementationWithBlock(^BOOL(NSWindow *window) {
                return TSChecksLiveResize || ((BOOL (*)(id, SEL))original)(window, @selector(inLiveResize));
            }));
        }
    }
    void (^drag)(CGFloat) = ^(CGFloat width) {
        TSChecksLiveResize = YES;
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillStartLiveResizeNotification object:w];
        [w setContentSize:NSMakeSize(width, NSHeight(w.contentView.bounds))];
        TSChecksLiveResize = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidEndLiveResizeNotification object:w];
    };
    NSString *(^name)(NSString *) = ^(NSString *what) { return [NSString stringWithFormat:@"%@ LaTeX panel widened: %@", language, what]; };
    NSArray<NSString *> *lower = @[@"functionsbuttonmatrix", @"environbuttonmatrix", @"typefacebuttonmatrix", @"custombuttonmatrix"];
    NSMatrix *math = [panel valueForKey:@"mathbuttonmatrix"];
    choose(0);
    NSSize natural = w.contentView.bounds.size;
    CGFloat mathCell = math.cellSize.width;
    NSMutableDictionary<NSString *, NSNumber *> *before = [NSMutableDictionary dictionary];
    CGFloat widestLower = 0;
    for (NSString *outlet in lower) {
        NSMatrix *matrix = [panel valueForKey:outlet];
        before[outlet] = @(matrix.cellSize.width);
        widestLower = MAX(widestLower, NSWidth(matrix.frame));
    }
    Expect((w.styleMask & NSWindowStyleMaskResizable) && w.contentMinSize.width == natural.width
           && w.contentMinSize.height == natural.height && w.contentMaxSize.height == natural.height && w.contentMaxSize.width > natural.width,
           name([NSString stringWithFormat:@"its sides can be dragged, from its own width %.0f, its height %.0f fixed (min %@, max %@)",
                 natural.width, natural.height, NSStringFromSize(w.contentMinSize), NSStringFromSize(w.contentMaxSize)]));
    CGFloat wider = natural.width + 240;
    drag(wider);
    // The widest page of the lower row grows by as much as the panel (not at once into room the upper row left).
    CGFloat row = wider - 2 * [TSLaTeXPanelLayout panelMargin], target = widestLower + (wider - natural.width), scale = target / widestLower, widest = 0;
    BOOL proportional = YES;
    for (NSString *outlet in lower) {
        NSMatrix *matrix = [panel valueForKey:outlet];
        NSInteger columns = matrix.numberOfColumns;
        CGFloat was = [TSLaTeXPanelLayout groupWidthOfCellWidth:before[outlet].doubleValue columns:columns];
        CGFloat now = NSWidth(matrix.frame);
        widest = MAX(widest, now);
        proportional = proportional && matrix.cellSize.width > before[outlet].doubleValue && fabs(now - was * scale) <= columns + 0.5;
    }
    Expect(NSWidth(w.contentView.bounds) == wider && NSHeight(w.contentView.bounds) == natural.height,
           name([NSString stringWithFormat:@"made %.0f wide, its height as it was (%@)", wider, NSStringFromSize(w.contentView.bounds.size)]));
    Expect(proportional && widest <= MIN(row, target) && widest > target - 8, name([NSString stringWithFormat:@"the lower row grows by %.3f, the widest page %.0f for %.0f in a row of %.0f", scale, widest, target, row]));
    // The pointer is followed over the whole of each matrix as large as it is now.
    BOOL followed = YES;
    for (NSString *outlet in lower) {
        NSMatrix *matrix = [panel valueForKey:outlet];
        BOOL found = NO;
        for (NSTrackingArea *area in matrix.trackingAreas)
            found = found || NSEqualRects(area.rect, matrix.bounds);
        followed = followed && found;
    }
    Expect(followed, name(@"the pointer is followed over the whole of each grown matrix"));
    // A change of its height alone, or one below the least, is not a width given: laid out again as it was.
    [w setContentSize:NSMakeSize(wider, natural.height - 20)];
    Expect(NSEqualSizes(w.contentView.bounds.size, NSMakeSize(wider, natural.height)) && [[panel valueForKey:@"chosenContentWidth"] doubleValue] == wider,
           name([NSString stringWithFormat:@"its height changed from outside: as it was, the width given kept (%@)", NSStringFromSize(w.contentView.bounds.size)]));
    [w setContentSize:NSMakeSize(natural.width - 100, natural.height)];
    Expect(NSWidth(w.contentView.bounds) == wider && [[panel valueForKey:@"chosenContentWidth"] doubleValue] == wider,
           name([NSString stringWithFormat:@"made narrower than it can be from outside: as it was, the width given kept (%.0f)", NSWidth(w.contentView.bounds)]));
    Expect(math.cellSize.width == mathCell, name(@"the symbols of the upper row keep their cells"));
    BOOL styled = YES;
    for (NSString *outlet in lower)
        for (NSButtonCell *cell in ((NSMatrix *)[panel valueForKey:outlet]).cells)
            if (cell.title.length)
                styled = styled && ((NSParagraphStyle *)[cell.attributedTitle attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL]).lineBreakMode == NSLineBreakByTruncatingMiddle;
    Expect(styled, name(@"a title longer than its wider cell still loses its middle"));
    Expect([defaults doubleForKey:@"LPanelWidth"] == wider, name(@"the width given is kept in LPanelWidth"));
    {   // Made again (the next launch): the width given and the lower row grown.
        NSWindow *again = nil;
        TSLaTeXPanelController *other = Load(TSLaTeXPanelController.class, path, &again);
        NSMatrix *otherFunctions = [other valueForKey:@"functionsbuttonmatrix"];
        Expect(other != nil && NSWidth(again.contentView.bounds) == wider && otherFunctions.cellSize.width > before[@"functionsbuttonmatrix"].doubleValue,
               name([NSString stringWithFormat:@"made again, it is %.0f wide with the lower row grown (%.0f)", wider, NSWidth(again.contentView.bounds)]));
        [again close];
    }
    // The screens as the panel learns of them: the screen it goes by, found again, has another size.
    void (^screenIs)(NSValue *) = ^(NSValue *frame) {
        TSLaTeXPanelLayout.visibleFrameForChecks = frame;
        [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
    };
    CGFloat (^kept)(void) = ^CGFloat { return [defaults doubleForKey:@"LPanelWidth"]; };
    CGFloat (^given)(void) = ^CGFloat { return [[panel valueForKey:@"chosenContentWidth"] doubleValue]; };
    // A screen narrower than the width given: the panel is as wide as the screen leaves, the width given kept.
    NSSize chrome = NSMakeSize(NSWidth(w.frame) - NSWidth(w.contentView.bounds), NSHeight(w.frame) - NSHeight(w.contentView.bounds));
    NSValue *narrow = [NSValue valueWithRect:NSMakeRect(0, 0, natural.width + 100 + chrome.width, 3000)];
    NSValue *wide = [NSValue valueWithRect:NSMakeRect(0, 0, wider + 400 + chrome.width, 3000)];
    screenIs(wide);
    Expect(NSWidth(w.contentView.bounds) == wider, name(@"on a wide screen, as wide as given"));
    screenIs(narrow);
    CGFloat most = natural.width + 100;
    Expect(NSWidth(w.frame) <= NSWidth(narrow.rectValue) && NSWidth(w.contentView.bounds) >= most - 1 && given() == wider,
           name([NSString stringWithFormat:@"on a narrower screen as wide as it leaves (%.0f in %.0f)", NSWidth(w.frame), NSWidth(narrow.rectValue)]));
    // On that screen: its height changed from outside, then its width made less than the screen leaves (as AppKit
    // or a tool may): followed for now, never kept; back on the wide screen, as wide as given.
    [w setContentSize:NSMakeSize(NSWidth(w.contentView.bounds), natural.height - 20)];
    Expect(NSHeight(w.contentView.bounds) == natural.height && given() == wider && kept() == wider,
           name(@"on a narrower screen, its height changed from outside: as it was, the width given kept"));
    [w setContentSize:NSMakeSize(most - 20, natural.height)];
    Expect(NSWidth(w.contentView.bounds) == most - 20 && given() == wider && kept() == wider,
           name([NSString stringWithFormat:@"on a narrower screen, made %.0f wide from outside: followed, the width given kept (%.0f)", most - 20, NSWidth(w.contentView.bounds)]));
    screenIs(wide);
    Expect(NSWidth(w.contentView.bounds) == wider && kept() == wider, name(@"back on the wide screen, as wide as given"));
    // Made as narrow as the next screen leaves before the panel learns that the screen changed: the same.
    [w setContentSize:NSMakeSize(most, natural.height)];
    screenIs(narrow);
    screenIs(wide);
    Expect(NSWidth(w.contentView.bounds) == wider && given() == wider && kept() == wider,
           name([NSString stringWithFormat:@"made narrower just before the screen changed: back on the wide screen, as wide as given (%.0f)", NSWidth(w.contentView.bounds)]));
    screenIs(nil);
    // Back to the least: as it was, and nothing kept.
    drag(natural.width);
    BOOL same = NSEqualSizes(w.contentView.bounds.size, natural);
    for (NSString *outlet in lower)
        same = same && ((NSMatrix *)[panel valueForKey:outlet]).cellSize.width == before[outlet].doubleValue;
    Expect(same && [defaults objectForKey:@"LPanelWidth"] == nil && given() == 0,
           name(@"brought back to its own width, it is as it was and no width is kept"));
    // Sized by something else than a side dragged (a tool that sizes windows): followed for now, not kept, and
    // given up when the screen changes.
    [w setContentSize:NSMakeSize(natural.width + 120, natural.height)];
    NSMatrix *functions = [panel valueForKey:@"functionsbuttonmatrix"];
    Expect(NSWidth(w.contentView.bounds) == natural.width + 120 && functions.cellSize.width > before[@"functionsbuttonmatrix"].doubleValue
           && [defaults objectForKey:@"LPanelWidth"] == nil && given() == 0,
           name([NSString stringWithFormat:@"sized to %.0f by a tool, the lower row grows, no width kept (%.0f)", natural.width + 120, NSWidth(w.contentView.bounds)]));
    screenIs(wide);
    screenIs(nil);
    Expect(NSEqualSizes(w.contentView.bounds.size, natural) && functions.cellSize.width == before[@"functionsbuttonmatrix"].doubleValue,
           name(@"the screen changed after a tool sized it: as wide as the width dragged (its own)"));
}

static void CheckLaTeXPanelFit(NSString *language, NSString *path) {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:TSLaTeXPanelButtonsKey];
    NSWindow *w = nil;
    TSLaTeXPanelController *panel = Load(TSLaTeXPanelController.class, path, &w);
    if (!panel) { Expect(NO, [NSString stringWithFormat:@"%@ LaTeX panel loads", language]); return; }
    CheckFit(language, panel, w);
    CheckWidening(language, path, panel, w);
    [w close];
}

static void CheckStoredButtons(NSString *path, Listener *listener) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
    [defaults setObject:@"YES" forKey:@"LPanelOutlines"];
    NSWindow *w = nil;
    TSLaTeXPanelController *panel = Load(TSLaTeXPanelController.class, path, &w);
    NSMatrix *environments = [panel valueForKey:@"environbuttonmatrix"], *typeface = [panel valueForKey:@"typefacebuttonmatrix"];
    NSMatrix *custom = [panel valueForKey:@"custombuttonmatrix"], *functions = [panel valueForKey:@"functionsbuttonmatrix"];
    NSString *compiledTable = [environments cellWithTag:7].title;
    NSPoint corner = NSMakePoint(NSMinX(w.frame), NSMaxY(w.frame));
    NSSize functionsCell = functions.cellSize;
    NSMutableDictionary *buttons = [NSMutableDictionary dictionary];
    NSDictionary *changes = @{
        @"Environments.4": @"\\begin{wrapfigure}{r}{3cm}\n#SEL#\n\\end{wrapfigure}",
        @"Environments.5": @"\\centering #SEL#",
        @"Environments.7": @"% a table\n#SEL#",
        @"Environments.8": @"  \n\t\\begin{longtable}{ll}\n#SEL#\n\\end{longtable}",
        @"Typeface.0": @"\\underline{#SEL##INS#}",
        @"Typeface.2": @"\\verb|\\begin{x}|",
        @"Typeface.4": @"\\section{Guide}\n\\begin{itemize}",
        @"Typeface.15": @"\\my@macro*{x}"};
    for (NSString *identifier in changes) {
        TSLaTeXPanelButton *button = [TSLaTeXPanelStore.sharedStore buttonWithIdentifier:identifier];
        // An empty title: the title made from the content (a command alone changed keeps the title it came with).
        buttons[identifier] = @{@"Shapes": @[@{@"ID": button.shapes[0].identifier, @"Command": changes[identifier], @"Title": @""}]};
    }
    buttons[@"Customized.0"] = @{@"Shapes": @[Shape(@"Customized.0/part", @"\\chapter{#SEL##INS#}")]};
    NSDictionary *named = @{
        @"Customized.18": @{@"ID": @"u:00000000-0000-0000-0002-000000000018", @"Title": @"My title",
                            @"Shapes": @[Shape(@"u:00000000-0000-0000-0003-000000000018", @"\\mine")]},
        @"Customized.19": @{@"ID": @"u:00000000-0000-0000-0002-000000000019", @"Title": @"",
                            @"Shapes": @[Shape(@"u:00000000-0000-0000-0003-000000000019", @"Plain text")]}};
    [defaults setObject:@{@"Version": @1, @"Buttons": buttons, @"Placed": named} forKey:TSLaTeXPanelButtonsKey];
    struct { NSMatrix *matrix; NSInteger tag; NSString *shown; const char *what; } titles[] = {
        {environments, 4, @"wrapfigure", "a changed environment button shows its new environment"},
        {environments, 5, @"\\centering", "an environment button whose text begins with a command shows the command"},
        {environments, 7, @"% a table", "a text that begins with neither shows its first visible characters"},
        {environments, 8, @"longtable", "an environment after spaces and new lines counts"},
        {environments, 0, @"itemize", "the other environment buttons are unchanged"},
        {typeface, 0, @"\\underline", "a changed typeface button shows its new command"},
        {typeface, 2, @"\\verb", "a command at the beginning counts, not an environment quoted after it"},
        {typeface, 4, @"\\section{Gui…", "a text of more commands than one, an environment on a later line, shows its first visible characters, not the first command"},
        {typeface, 15, @"\\my@macro*", "a command with @ and a star shows all its name"},
        {typeface, 14, @"\\mathbf", "the other typeface buttons are unchanged"},
        {custom, 0, @"\\chapter", "a changed button of the Document page shows its new command"},
        {custom, 18, @"My title", "a button of the user's on the Document page shows the name given it"},
        {custom, 19, @"Plain text", "an empty name is no name"},
        {custom, 8, @"\\section*", "the other buttons of the Document page are unchanged"}};
    for (size_t i = 0; i < sizeof titles / sizeof *titles; i++)
        Expect([[titles[i].matrix cellWithTag:titles[i].tag].title isEqual:titles[i].shown]
               && [((NSButtonCell *)[titles[i].matrix cellWithTag:titles[i].tag]).attributedTitle.string isEqual:titles[i].shown],
               [NSString stringWithFormat:@"stored buttons: %s (%@)", titles[i].what, [titles[i].matrix cellWithTag:titles[i].tag].title]);
    Expect(![compiledTable isEqual:@"% a table"], @"stored buttons: the compiled title was another");
    Expect(NSEqualPoints(corner, NSMakePoint(NSMinX(w.frame), NSMaxY(w.frame))), @"stored buttons: the panel keeps its top left corner");

    // The twelve empty places of the Document page filled with buttons of the user's, one with a long name: the cells
    // stay as large as the Functions buttons, the panel no wider, and the last one, in the fifth row, can be pressed.
    NSMutableDictionary *thirty = [NSMutableDictionary dictionary];
    for (NSInteger i = 18; i < 30; i++)
        thirty[[NSString stringWithFormat:@"Customized.%ld", (long)i]] = @{@"ID": [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012ld", (long)i + 1], @"Title": [NSString stringWithFormat:@"B%ld", (long)i + 1],
                            @"Shapes": @[Shape([NSString stringWithFormat:@"u:00000000-0000-0000-0001-%012ld", (long)i + 1], [NSString stringWithFormat:@"\\b%ld", (long)i + 1])]};
    thirty[@"Customized.18"] = @{@"ID": @"u:00000000-0000-0000-0000-000000000019", @"Title": @"A much longer name of a button than any cell holds",
                  @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-000000000019", @"\\b19")]};
    CGFloat width = NSWidth(w.frame);
    // What VoiceOver reads among the custom buttons.
    NSArray<NSString *> *(^customChildren)(void) = ^NSArray<NSString *> *{
        NSMutableArray<NSString *> *read = [NSMutableArray array];
        for (id child in custom.accessibilityChildren)
            [read addObject:ChildName(child)];
        return read;
    };
    NSButtonCell *last = [custom cellWithTag:29];
    NSArray<NSString *> *before = customChildren();
    Expect(last != nil && !last.isAccessibilityElement && ![before containsObject:@"B30"] && (NSInteger)before.count == [TSLaTeXPanelStore.sharedStore buttonsOfGroup:@"Customized"].count + [TSLaTeXPanelStore.sharedStore placedButtonsOfGroup:@"Customized"].count,
           [NSString stringWithFormat:@"the last place of the Document page, empty at first, is not read by VoiceOver (%lu children)", (unsigned long)before.count]);
    [defaults setObject:@{@"Version": @1, @"Placed": [thirty copy]} forKey:TSLaTeXPanelButtonsKey];
    Expect([last.title isEqual:@"B30"] && last.isEnabled && last.isBordered, [NSString stringWithFormat:@"the Document page full, the last button in use (%@)", last.title]);
    NSArray<NSString *> *filled = customChildren();
    Expect(last.isAccessibilityElement && filled.count == 30 && [filled.lastObject isEqual:@"B30"],
           [NSString stringWithFormat:@"the last button of the Document page, added, is read by VoiceOver by its title (%lu children, last %@)", (unsigned long)filled.count, filled.lastObject]);
    Expect(NSEqualSizes(custom.cellSize, functions.cellSize) && NSEqualSizes(functions.cellSize, functionsCell) && NSWidth(w.frame) <= width,
           [NSString stringWithFormat:@"a long name widens neither the custom buttons nor the panel (%.0f, %.0f)", custom.cellSize.width, NSWidth(w.frame) - width]);
    NSRect lastFrame = [custom convertRect:[custom cellFrameAtRow:4 column:5] toView:nil];
    Expect(NSContainsRect(w.contentView.bounds, lastFrame) && NSHeight(lastFrame) > 0, @"the last button of the Document page is inside the panel");
    // The page of the custom buttons shown: the fifth row is on it.
    NSArray<NSTabView *> *pages = [panel valueForKey:@"buttonPages"];
    NSArray<NSSegmentedControl *> *choosers = [panel valueForKey:@"pageChoosers"];
    for (NSUInteger g = 0; g < pages.count && g < choosers.count; g++)
        for (NSInteger i = 0; i < pages[g].numberOfTabViewItems; i++)
            if ([custom isDescendantOf:[pages[g] tabViewItemAtIndex:i].view]) {
                choosers[g].selectedSegment = i; [choosers[g] sendAction:choosers[g].action to:choosers[g].target];
            }
    NSRect onPage = [custom convertRect:[custom cellFrameAtRow:4 column:5] toView:custom.superview];
    Expect(custom.window == w && NSContainsRect(custom.superview.bounds, onPage), @"the fifth row of the Document page is on its page");
    [listener.posted removeAllObjects];
    [custom selectCellWithTag:29];
    [panel putcustomized:custom];
    Expect([listener.posted.lastObject isEqual:@"\\b30"], @"the last button of the Document page inserts its command");
    BOOL followed = NO;
    for (NSTrackingArea *area in custom.trackingAreas)
        followed = followed || ((area.options & NSTrackingMouseMoved) && NSEqualRects(area.rect, custom.bounds));
    Expect(followed, @"the custom buttons follow the pointer over the matrix as it now is");
    // The last button of the Document page deleted: its place is empty again and VoiceOver passes over it.
    [thirty removeObjectForKey:@"Customized.29"];
    [defaults setObject:@{@"Version": @1, @"Placed": [thirty copy]} forKey:TSLaTeXPanelButtonsKey];
    NSArray<NSString *> *deleted = customChildren();
    Expect(!last.isAccessibilityElement && deleted.count == 29 && ![deleted containsObject:@"B30"] && [deleted containsObject:@"B29"],
           [NSString stringWithFormat:@"the last button of the Document page, deleted, is no longer read by VoiceOver (%lu children)", (unsigned long)deleted.count]);

    // The VoiceOver actions of a button are made from the store as saved when asked for; used, an action has what is
    // typed in the settings saved first, and one whose command changed since inserts nothing and fails.
    {
        NSButtonCell *cell = [((NSMatrix *)[panel valueForKey:@"symbolsbuttonmatrix"]) cellWithTag:42];
        [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
        NSArray<NSAccessibilityCustomAction *> *actions = cell.accessibilityCustomActions;
        [defaults setObject:@{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Shapes": @[Shape(@"Symbols.42/varnothing", @"\\varnothing{}")]}}} forKey:TSLaTeXPanelButtonsKey];
        [listener.posted removeAllObjects];
        Expect(actions.count == 4 && !actions[2].handler() && listener.posted.count == 0, @"an action whose command changed inserts nothing and fails");
        Expect([cell.accessibilityCustomActions[1].name isEqual:@"\\varnothing"], @"the actions are made again from the store, a shape changed named by the name of what it inserts (rule iii)");
        id observer = [NSNotificationCenter.defaultCenter addObserverForName:TSLaTeXPanelWillMakeMenuNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            [defaults setObject:@{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Shapes": @[Shape(@"Symbols.42/emptyset", @"\\pending")]}}} forKey:TSLaTeXPanelButtonsKey];
        }];
        actions = cell.accessibilityCustomActions;
        Expect([actions[1].name isEqual:@"\\varnothing"], @"asking for the actions saves nothing typed");
        [listener.posted removeAllObjects];
        Expect(!actions[2].handler() && listener.posted.count == 0, @"an action whose command changed when what was typed was saved inserts nothing and fails");
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        // A shape left alone, but the button with one shape now: the action fails and nothing is kept.
        actions = cell.accessibilityCustomActions;
        NSDictionary *one = @{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Shapes": @[Shape(@"Symbols.42/emptyset", @"\\pending")], @"Removed": @[@"Symbols.42/varnothing"]}}};
        observer = [NSNotificationCenter.defaultCenter addObserverForName:TSLaTeXPanelWillMakeMenuNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            [defaults setObject:one forKey:TSLaTeXPanelButtonsKey];
        }];
        [listener.posted removeAllObjects];
        Expect(!actions[1].handler() && listener.posted.count == 0 && [[defaults objectForKey:TSLaTeXPanelButtonsKey] isEqual:one],
               @"an action of a button left with one shape inserts nothing and keeps nothing");
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        [defaults setObject:@{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Shapes": @[Shape(@"Symbols.42/emptyset", @"\\pending")]}}} forKey:TSLaTeXPanelButtonsKey];
        actions = cell.accessibilityCustomActions;
        // The varnothing shape is not removed now, so the button has its two shapes again: Insert, two shapes, Edit Button….
        Expect(actions.count == 4 && [actions[0].name containsString:@"\\pending"] && actions[0].handler() && [listener.posted.lastObject isEqual:@"\\pending"],
               @"the actions made again show what was saved");
    }

    // A broken value shows the buttons TeXShop comes with; the panel writes nothing.
    [defaults setObject:@"broken" forKey:TSLaTeXPanelButtonsKey];
    Expect([[typeface cellWithTag:0].title isEqual:@"\\emph"] && [[custom cellWithTag:0].title isEqual:@"\\part"] && [defaults objectForKey:TSLaTeXPanelButtonsKey] != nil
           && [[defaults objectForKey:TSLaTeXPanelButtonsKey] isEqual:@"broken"], @"a broken value shows the buttons TeXShop comes with and is left as it is");

    // Buttons of the user's in empty places (§3.2, §4.6): shown by their titles, never a picture (on the Greek page
    // too), with the triangle of the settings in their top left corner as the custom buttons the user added; a button
    // TeXShop comes with, changed or not, has no mark on the panel. A long title and a chevron in an empty place of
    // Functions change neither its cells nor the panel: the title loses its middle and the chevron can be pressed.
    // The empty places with nothing in them stay empty.
    {
        NSMatrix *greek = [panel valueForKey:@"greekbuttonmatrix"];
        NSString *digamma = @"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B6C", *longer = @"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B6D";
        NSString *mine = @"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B6E";
        NSString *longTitle = @"A much longer name of a button than any cell holds";
        NSDictionary *buttons = @{@"Functions.32": @{@"Removed": @[@"Functions.32/mod", @"Functions.32/pod"]},
                                  @"Greek.1": @{@"Shapes": @[Shape(@"Greek.1/beta", @"\\beta{}")]}};
        NSDictionary *mineAt = @{@"ID": mine, @"Shapes": @[Shape(@"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B70", @"\\mine")]};
        CGFloat plainWidth = NSWidth(w.frame);
        [defaults setObject:@{@"Version": @1, @"Buttons": buttons, @"Placed": @{@"Customized.20": mineAt}} forKey:TSLaTeXPanelButtonsKey];
        NSSize cellsBefore = functions.cellSize;
        CGFloat widthBefore = NSWidth(w.frame), heightBefore = NSHeight(w.frame);
        NSDictionary *placed = @{
            @"Customized.20": mineAt,
            @"User.0": @{@"ID": @"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B74", @"Shapes": @[Shape(@"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B75", @"\\custom")]},
            @"Greek.30": @{@"ID": digamma, @"Shapes": @[Shape(@"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B71", @"\\digamma ")]},
            @"Functions.34": @{@"ID": longer, @"Title": longTitle, @"Shapes": @[Shape(@"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B72", @"\\one"),
                                                                                  Shape(@"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B73", @"\\two")]}};
        [defaults setObject:@{@"Version": @1, @"Buttons": buttons, @"Placed": placed} forKey:TSLaTeXPanelButtonsKey];
        NSButtonCell *greek30 = [greek cellWithTag:30], *greek31 = [greek cellWithTag:31], *functions34 = [functions cellWithTag:34];
        Expect(greek30.image == nil && [greek30.title isEqual:@"\\digamma"] && greek30.isEnabled && greek30.isBordered && greek30.isAccessibilityElement
               && [greek30.accessibilityLabel isEqual:@"\\digamma"] && [greek30.accessibilityHelp containsString:@"Custom"]
               && [[greek toolTipForCell:greek30] hasPrefix:@"\\digamma"] && [[greek toolTipForCell:greek30] containsString:@"Custom"],
               [NSString stringWithFormat:@"a button of the user's in an empty place of Greek shows its title, no picture, and is told as Custom (%@, %@)", greek30.title, greek30.accessibilityHelp]);
        Expect(!greek31.isEnabled && !greek31.isAccessibilityElement && greek31.title.length == 0 && greek31.image == nil, @"an empty place with nothing in it stays empty");
        Expect([functions34.title isEqual:longTitle] && [NSStringFromClass(functions34.class) isEqual:@"TSLaTeXPanelVariantButtonCell"] && functions34.isEnabled
               && NSEqualSizes(functions.cellSize, cellsBefore) && NSEqualSizes(custom.cellSize, cellsBefore) && NSWidth(w.frame) == widthBefore && NSHeight(w.frame) == heightBefore,
               [NSString stringWithFormat:@"a long title and a chevron in an empty place of Functions change neither its cells (%@ to %@) nor the panel (%.0f to %.0f)",
                NSStringFromSize(cellsBefore), NSStringFromSize(functions.cellSize), widthBefore, NSWidth(w.frame)]);
        // Its chevron is pressed: the menu of its two shapes.
        NSArray<NSAccessibilityCustomAction *> *placedActions = functions34.accessibilityCustomActions;
        [listener.posted removeAllObjects];
        Expect(placedActions.count == 4 && placedActions[2].handler() && [listener.posted.lastObject isEqual:@"\\two"]
               && [[defaults dictionaryForKey:TSLaTeXPanelButtonsKey][@"Placed"][@"Functions.34"][@"Chosen"] isEqual:@"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B73"],
               @"a shape of a button in an empty place is inserted and kept as chosen there");
        [listener.posted removeAllObjects];
        [functions selectCellWithTag:34];
        [panel putfunctions1:functions];
        Expect([listener.posted.lastObject isEqual:@"\\two"], @"the button in an empty place inserts the shape chosen");
        // The marks, as drawn: the triangle of a button of the user's (in an empty place of any page, the Document page too),
        // none on a button TeXShop comes with, changed (Greek.1) or not (Greek.0, Customized.0).
        NSUInteger (^inkAt)(NSMatrix *, NSInteger) = ^NSUInteger(NSMatrix *matrix, NSInteger tag) {
            NSInteger row = 0, column = 0;
            [matrix getRow:&row column:&column ofCell:[matrix cellWithTag:tag]];
            NSRect frame = [matrix cellFrameAtRow:row column:column];
            NSBitmapImageRep *bitmap = [matrix bitmapImageRepForCachingDisplayInRect:matrix.bounds];
            [matrix cacheDisplayInRect:matrix.bounds toBitmapImageRep:bitmap];
            CGFloat scale = bitmap.pixelsWide / NSWidth(matrix.bounds);
            // Inside the triangle, near its corner: 3 points in and 1.5 more.
            NSPoint inside = NSMakePoint(NSMinX(frame) + 4.5, matrix.isFlipped ? NSMinY(frame) + 4.5 : NSMaxY(frame) - 4.5);
            NSUInteger pixel[4] = {0};
            [bitmap getPixel:pixel atX:(NSInteger)(inside.x * scale) y:(NSInteger)((matrix.isFlipped ? inside.y : NSHeight(matrix.bounds) - inside.y) * scale)];
            return pixel[3];
        };
        NSArray<NSTabView *> *rows = [panel valueForKey:@"buttonPages"];
        NSArray<NSSegmentedControl *> *segments = [panel valueForKey:@"pageChoosers"];
        void (^show)(NSMatrix *) = ^(NSMatrix *matrix) {
            for (NSUInteger g = 0; g < rows.count; g++)
                for (NSInteger i = 0; i < rows[g].numberOfTabViewItems; i++)
                    if ([matrix isDescendantOf:[rows[g] tabViewItemAtIndex:i].view]) { segments[g].selectedSegment = i; [segments[g] sendAction:segments[g].action to:segments[g].target]; }
        };
        show(greek);
        NSUInteger placedInk = inkAt(greek, 30), plainInk = inkAt(greek, 0), changedInk = inkAt(greek, 1);
        show(functions);
        NSUInteger functionsInk = inkAt(functions, 34);
        show(custom);
        NSUInteger mineInk = inkAt(custom, 20), bundledInk = inkAt(custom, 0);
        NSMatrix *userPage = [panel valueForKey:@"userMatrix"];
        show(userPage);
        Expect([[userPage cellWithTag:0].title isEqual:@"\\custom"] && inkAt(userPage, 0) == 0, @"no triangle on the Custom page, where every button is the user's");
        Expect(placedInk > 0 && functionsInk > 0 && mineInk > 0 && plainInk == 0 && changedInk == 0 && bundledInk == 0,
               [NSString stringWithFormat:@"the triangle on the buttons of the user's only, no dot on a changed one (placed %lu, %lu, on the Document page %lu; TeXShop's %lu, changed %lu, Document page %lu)",
                (unsigned long)placedInk, (unsigned long)functionsInk, (unsigned long)mineInk, (unsigned long)plainInk, (unsigned long)changedInk, (unsigned long)bundledInk]);
        [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
        Expect(!greek30.isEnabled && !greek30.isAccessibilityElement && greek30.title.length == 0 && NSWidth(w.frame) == plainWidth,
               [NSString stringWithFormat:@"the buttons in empty places gone, their places are empty again (enabled %d, read %d, %@, %.0f to %.0f)",
                greek30.isEnabled, greek30.isAccessibilityElement, greek30.title, plainWidth, NSWidth(w.frame)]);
    }

    CheckFit(@"Base", panel, w);

    // No pencil, nothing opened, no completion.plist; the settings button is shown beside the lower segmented control.
    RecordingOpener *opener = (RecordingOpener *)NSDocumentController.sharedDocumentController;
    NSButton *settings = [panel valueForKey:@"settingsButton"];
    Expect(opener.opened.count == 0 && !settings.isHidden && settings.superview == w.contentView && settings.action != NULL && settings.accessibilityLabel.length, @"no file is opened; the settings button is shown in its place");
    Expect(![NSFileManager.defaultManager fileExistsAtPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel"]], @"no LatexPanel folder is made");
    BOOL pencil = NO;
    for (NSView *v in w.contentView.subviews)
        pencil = pencil || ([v isKindOfClass:NSButton.class] && [((NSButton *)v).toolTip hasPrefix:@"Edit LaTeX Panel Buttons"]);
    Expect(!pencil, @"the panel has no pencil button");
    [defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
    [w close];
}

// Keep the LaTeX Panel and the Matrix Panel on top (PanelsFloat, YES by default): on, both panels float over the
// documents and hide while TeXShop is inactive; off, both are ordinary windows that stay in sight, and the LaTeX Panel
// counts as shown while TeXShop is inactive. The change is followed at once, both ways.
static void CheckFloating(NSString *matrixPath, NSString *latexPath) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:@"PanelsFloat"];
    NSWindow *mw = nil, *lw = nil;
    TSMatrixPanelController *matrix = Load(TSMatrixPanelController.class, matrixPath, &mw);
    TSLaTeXPanelController *latex = Load(TSLaTeXPanelController.class, latexPath, &lw);
    if (!matrix || !latex) { Expect(NO, @"PanelsFloat: both panels load"); return; }
    NSPanel *mp = (NSPanel *)mw, *lp = (NSPanel *)lw;
    void (^settle)(void) = ^{ [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]]; };
    BOOL (^floats)(NSPanel *) = ^BOOL(NSPanel *panel) { return panel.isFloatingPanel && panel.level == NSFloatingWindowLevel && panel.hidesOnDeactivate; };
    BOOL (^ordinary)(NSPanel *) = ^BOOL(NSPanel *panel) { return !panel.isFloatingPanel && panel.level == NSNormalWindowLevel && !panel.hidesOnDeactivate; };
    Expect([defaults boolForKey:@"PanelsFloat"], @"PanelsFloat: on by default");
    Expect(floats(lp), @"PanelsFloat on: the LaTeX Panel floats and hides while TeXShop is inactive");
    Expect(floats(mp), @"PanelsFloat on: the Matrix Panel floats and hides while TeXShop is inactive");
    // The panel is never on screen here: it is taken as on the active Space.
    Method onSpace = class_getInstanceMethod(NSWindow.class, @selector(isOnActiveSpace));
    IMP realOnSpace = method_setImplementation(onSpace, imp_implementationWithBlock(^BOOL(id window) { return YES; }));
    [latex setValue:@YES forKey:@"panelOpen"];
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp];
    settle();
    Expect(!TSLaTeXPanelLayout.panelShown, @"PanelsFloat on: the open LaTeX Panel is not shown while TeXShop is inactive");
    [defaults setBool:NO forKey:@"PanelsFloat"];
    settle();
    Expect(ordinary(lp), @"PanelsFloat off: the LaTeX Panel is an ordinary window that stays while TeXShop is inactive");
    Expect(ordinary(mp), @"PanelsFloat off: the Matrix Panel is an ordinary window that stays while TeXShop is inactive");
    Expect(TSLaTeXPanelLayout.panelShown, @"PanelsFloat off: the open LaTeX Panel is shown while TeXShop is inactive");
    [defaults setBool:YES forKey:@"PanelsFloat"];
    settle();
    Expect(floats(lp) && floats(mp), @"PanelsFloat on again: both panels float again");
    Expect(!TSLaTeXPanelLayout.panelShown, @"PanelsFloat on again: the LaTeX Panel is not shown while TeXShop is inactive");
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
    settle();
    [latex setValue:@NO forKey:@"panelOpen"];
    method_setImplementation(onSpace, realOnSpace);
    [defaults removeObjectForKey:@"PanelsFloat"];

    // A panel made while Settings is the key window is an ordinary window until Settings stops being it, whatever
    // order the notices came in.
    Class settingsClass = NSClassFromString(@"TSSettingsWindow");
    if (settingsClass == Nil) {
        settingsClass = objc_allocateClassPair(NSWindow.class, "TSSettingsWindow", 0);
        objc_registerClassPair(settingsClass);
    }
    NSWindow *settings = [[settingsClass alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    settings.releasedWhenClosed = NO;
    Method keyWindow = class_getInstanceMethod(NSApplication.class, @selector(keyWindow));
    IMP realKeyWindow = method_setImplementation(keyWindow, imp_implementationWithBlock(^NSWindow *(id app) { return settings; }));
    NSWindow *later = nil;
    TSLaTeXPanelController *madeLater = Load(TSLaTeXPanelController.class, latexPath, &later);
    NSPanel *laterPanel = (NSPanel *)later;
    Expect(madeLater && !laterPanel.isFloatingPanel && laterPanel.level == NSNormalWindowLevel, @"PanelsFloat on: a LaTeX Panel made while Settings is the key window does not float over it");
    [defaults setBool:NO forKey:@"PanelsFloat"];
    settle();
    [defaults setBool:YES forKey:@"PanelsFloat"];
    settle();
    Expect(!laterPanel.isFloatingPanel, @"PanelsFloat off and on again while Settings is the key window: the panel still does not float over it");
    method_setImplementation(keyWindow, realKeyWindow);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidResignKeyNotification object:settings];
    settle();
    Expect(laterPanel.isFloatingPanel && laterPanel.level == NSFloatingWindowLevel, @"Settings no longer the key window: the panel floats again");
    [defaults removeObjectForKey:@"PanelsFloat"];
}

int main(int argc, char **argv) { @autoreleasepool {
    // The first document controller made is the application's.
    (void)[RecordingOpener new];
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    TSInstallPanelEnvironment();
    StandInSource = [[TSTextEditorWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    StandInSource.releasedWhenClosed = NO;
    method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(orderedWindows)), (IMP)StandInOrderedWindows);
    Listener *listener = [Listener new];
    [NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"matrixpanel" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"completionpanel" object:nil];
    for (int i = 1; i < argc; i++) {
        NSArray<NSString *> *parts = [@(argv[i]) componentsSeparatedByString:@"|"];
        CheckMatrixPanel(parts[0], parts[1], listener);
        if ([parts[0] isEqual:@"Base"]) CheckMatrixSpreadsheet(parts[0], parts[1], listener);
        if ([parts[0] isEqual:@"Base"]) CheckMatrixPieces(parts[0], parts[1], listener);
        for (NSNumber *hover in @[@YES, @NO]) CheckLaTeXPanel(parts[0], parts[2], listener, hover.boolValue);
        if ([parts[0] isEqual:@"Base"]) CheckStoredButtons(parts[2], listener);
        if ([parts[0] isEqual:@"Base"]) CheckFitTable();
        if ([parts[0] isEqual:@"Base"]) CheckMenuPictures();
        if ([parts[0] isEqual:@"Base"]) CheckFloating(parts[1], parts[2]);
        else CheckLaTeXPanelFit(parts[0], parts[2]);
    }
    if (failures) { printf("FAIL: %d problems\n", failures); return 1; }
    printf("PASS: in %d languages the Matrix panel inserts what it did, numbers its rows without a ruler, starts its rows below the header, makes Insert the default button and its table works like a spreadsheet, and the LaTeX panel shows its groups with segmented controls, posts what it did, names its custom buttons, draws its buttons from LaTeXPanelButtons as it changes with the Document page full in 5 rows, shows on each environment, typeface and Document button the environment or command it inserts and shows the Math, Symbols and Greek buttons as pictures of what they insert, in the color of text\n", argc - 1);
} return 0; }
