// SPDX-License-Identifier: GPL-2.0-or-later
// The list of Settings › Editor › Dropping Files, in an unordered window, and the rows it saves
// (TSDroppedFileInsertions.m). Defaults are in memory and hold FactoryDefaults.plist (argv[1]); beeps are counted,
// not sounded.
#import "TestAppKitIsolation.h"
#import "StripedRows.h"
#import "TSDroppedFileListController.h"
#import "TSKeyBindingsController.h"

@interface TSMarkMenu : NSObject @end
@implementation TSMarkMenu
+ (instancetype)sharedInstance { static TSMarkMenu *shared; if (shared == nil) shared = [self new]; return shared; }
- (void)showMarkHelp:(id)sender {}
@end

static NSUInteger beeps;
void TSTestBeep(void) { beeps++; }

static int failures;
static void Check(BOOL ok, NSString *what)
{
    if (ok) printf("PASS: %s\n", what.UTF8String);
    else { fprintf(stderr, "FAIL: %s\n", what.UTF8String); failures++; }
}

// Answers the question about moving extensions as told, and remembers what it was asked.
@interface TestList : TSDroppedFileListController
@property BOOL answer;
@property BOOL answerLater;
@property (copy, nullable) void (^pendingAnswer)(BOOL);
@property (copy, nullable) NSArray<NSString *> *asked;
@end
@implementation TestList
- (void)askToMoveExtensions:(NSArray<NSString *> *)extensions completion:(void (^)(BOOL))completion
{
    self.asked = extensions;
    if (self.answerLater) self.pendingAnswer = completion; else completion(self.answer);
}
@end

@interface TestDrop : NSObject
@property (strong) NSPasteboard *draggingPasteboard;
@property (weak) id draggingSource;
@end
@implementation TestDrop
@end

static void Spin(void) { for (int i = 0; i < 3; i++) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; }
static void EndEditing(NSWindow *window, NSTableView *table) { [window makeFirstResponder:table]; Spin(); }
static NSUInteger Tokens(NSAttributedString *text)
{
    __block NSUInteger count = 0;
    [text enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(id value, NSRange range, BOOL *stop) { if (value) count += range.length; }];
    return count;
}
static NSArray *Saved(NSUserDefaults *defaults) { return [defaults.dictionaryRepresentation objectForKey:TSDroppedFileInsertionsKey]; }
static NSArray *Stored(TSMemoryDefaults *defaults) { return defaults.values[TSDroppedFileInsertionsKey]; }
static NSString *Text(NSTableView *table, NSInteger column, NSInteger row) { return [[table viewAtColumn:column row:row makeIfNecessary:YES] textField].stringValue; }
static NSString *ExtensionsOf(NSArray<TSDroppedFileInsertion *> *rows)
{
    NSMutableArray *parts = [NSMutableArray array];
    for (TSDroppedFileInsertion *row in rows) [parts addObject:row.isOther ? @"*" : row.extensionsText];
    return [parts componentsJoinedByString:@"|"];
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    TSMemoryDefaults *defaults = TSIsolatedAppKitDefaults;
    NSDictionary *factory = [NSDictionary dictionaryWithContentsOfFile:@(argv[1])];
    [defaults registerDefaults:factory];

    // The model: extensions as typed, rows as saved, and what a file inserts.
    Check([TSDroppedFileExtensionsFromText(@" .PNG,jpg  png、.Tif *") isEqual:(@[@"png", @"jpg", @"tif"])], @"Extensions are taken apart at spaces and commas, without dots, in lower case, each once");
    NSArray<TSDroppedFileInsertion *> *factoryRows = TSDroppedFileInsertionsInDefaults(defaults);
    Check([ExtensionsOf(factoryRows) isEqual:@"pdf png jpg jpeg tif tiff eps ps|cls|sty|bib|bst|*"], @"FactoryDefaults has the rows of earlier versions, the row of other files last");
    Check([TSDroppedFileInsertionForExtension(factoryRows, @"EPS") isEqual:@"\\includegraphics[]{%r}\n"] && [TSDroppedFileOtherInsertion(factoryRows) isEqual:@"\\input{%r}\n"], @"A picture gives \\includegraphics, other files \\input, as before");
    NSArray *odd = TSDroppedFileInsertionsFromPropertyList(@[@{@"Extensions": @"*", @"Insertion": @"A"}, @"x", @{@"Extensions": @"png", @"Insertion": @1}, @{@"Extensions": @"png PDF", @"Insertion": @"B"}, @{@"Extensions": @"pdf", @"Insertion": @"C"}, @{@"Extensions": @" ", @"Insertion": @"D"}, @{@"Extensions": @"*", @"Insertion": @"E"}]);
    Check([ExtensionsOf(odd) isEqual:@"png pdf|*"] && [TSDroppedFileOtherInsertion(odd) isEqual:@"A"], @"Odd values: broken rows left out, an extension in its first row only, one row of other files, last");
    Check([TSDroppedFileOtherInsertion(TSDroppedFileInsertionsFromPropertyList(nil)) isEqual:@"\\input{%r}\n"] && TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsFromPropertyList(@"x"), @"pdf") == nil, @"Without a value, other files give \\input");
    Check(TSDroppedFileInsertionForExtension(factoryRows, @"") == nil, @"A file without an extension takes the row of other files");
    {
        TSMemoryDefaults *company = [TSMemoryDefaults new];
        [company registerDefaults:@{TSDroppedFileInsertionsKey: @[@{@"Extensions": @"pdf png", @"Insertion": @"\\img*[c]{%r}\n"}, @{@"Extensions": @"*", @"Insertion": @"%!TEX root = %r\n"}]}];
        [company setObject:@"broken" forKey:TSDroppedFileInsertionsKey];
        NSArray *rows = TSDroppedFileInsertionsInDefaults(company);
        Check([TSDroppedFileInsertionForExtension(rows, @"png") isEqual:@"\\img*[c]{%r}\n"] && [TSDroppedFileOtherInsertion(rows) isEqual:@"%!TEX root = %r\n"], @"A saved value that cannot be read gives the registered rows");
        [company setObject:@[@{@"Extensions": @"tex", @"Insertion": @"T"}] forKey:TSDroppedFileInsertionsKey];
        rows = TSDroppedFileInsertionsInDefaults(company);
        Check([ExtensionsOf(rows) isEqual:@"tex|*"] && [TSDroppedFileOtherInsertion(rows) isEqual:@"%!TEX root = %r\n"], @"A saved value without the row of other files takes the registered one, and no deleted row comes back");
        [company setObject:@[@{@"Extensions": @" . 、 * ", @"Insertion": @"U"}] forKey:TSDroppedFileInsertionsKey];
        rows = TSDroppedFileInsertionsInDefaults(company);
        Check([TSDroppedFileInsertionForExtension(rows, @"png") isEqual:@"\\img*[c]{%r}\n"] && [TSDroppedFileOtherInsertion(rows) isEqual:@"%!TEX root = %r\n"], @"A saved value whose rows name no extension gives the registered rows");
    }

    // The Drag & Drop submenu of the Macros menu, moved once into the rows: a drop inserts what it did.
    {
        NSDictionary *(^macros)(NSArray *) = ^NSDictionary *(NSArray *items) {
            return @{@"submenu": @[@{@"name": @"Other", @"submenu": @[@{@"name": @".png", @"content": @"no"}]}, @{@"name": @"Drag & Drop", @"submenu": items}, @{@"name": @"Drag & Drop", @"submenu": @[@{@"name": @".pdf", @"content": @"late"}, @{@"name": @".bib", @"content": @"B"}]}]};
        };
        Check(TSDroppedFileInsertionsTakingMacros(factoryRows, nil) == factoryRows && TSDroppedFileInsertionsTakingMacros(factoryRows, @{@"submenu": @[@{@"name": @"Drag & Drop", @"submenu": @[@{@"name": @"pdf", @"content": @"x"}, @{@"name": @".PDF", @"content": @"x"}, @{@"name": @".tar.gz", @"content": @"x"}, @{@"name": @".a b", @"content": @"x"}, @{@"name": @".foo、bar", @"content": @"x"}, @{@"name": @".foo\u3000bar", @"content": @"x"}, @{@"name": @".a,b", @"content": @"x"}, @{@"name": @"..pdf", @"content": @"x"}, @{@"name": @".", @"content": @"x"}, @{@"name": @".png", @"submenu": @[]}]}]}) == factoryRows,
              @"Without an item a drop could use, the rows stay as they are");
        NSArray *moved = TSDroppedFileInsertionsTakingMacros(factoryRows, macros(@[@{@"name": @".pdf", @"content": @"\\includegraphics[#INS#]{%r}\n"}, @{@"name": @".sty", @"content": @"S"}, @{@"name": @".pdf", @"content": @"second"}, @{@"name": @".txt", @"content": @"S"}, @{@"name": @".*", @"content": @"%f"}, @{@"name": @".*", @"content": @"second"}]));
        Check([ExtensionsOf(moved) isEqual:@"png jpg jpeg tif tiff eps ps|cls|bst|pdf|sty txt|bib|*"] && [TSDroppedFileInsertionForExtension(moved, @"pdf") isEqual:@"\\includegraphics[#INS#]{%r}\n"] && [TSDroppedFileInsertionForExtension(moved, @"txt") isEqual:@"S"] && [TSDroppedFileInsertionForExtension(moved, @"bib") isEqual:@"B"] && [TSDroppedFileInsertionForExtension(moved, @"png") isEqual:@"\\includegraphics[]{%r}\n"] && [TSDroppedFileOtherInsertion(moved) isEqual:@"%f"],
              [@"The items take their extensions out of the rows, the first of a name counting, those of one text in one row, .* the row of other files: " stringByAppendingString:ExtensionsOf(moved)]);
        NSArray *otherOnly = TSDroppedFileInsertionsTakingMacros(factoryRows, @{@"submenu": @[@{@"name": @"Drag & Drop", @"submenu": @[@{@"name": @".*", @"content": @"O"}]}]});
        Check([ExtensionsOf(otherOnly) isEqual:ExtensionsOf(factoryRows)] && [TSDroppedFileOtherInsertion(otherOnly) isEqual:@"O"], @"The item .* alone changes only the row of other files");
        TSMemoryDefaults *mover = [TSMemoryDefaults new];
        [mover registerDefaults:factory];
        TSMoveDragAndDropMacros(mover, nil);
        Check(![mover boolForKey:TSDragAndDropMacrosMovedKey], @"Macros that could not be read are moved at a later launch");
        TSMoveDragAndDropMacros(mover, @[@{@"submenu": @[]}]);
        Check([mover boolForKey:TSDragAndDropMacrosMovedKey] && mover.values[TSDroppedFileInsertionsKey] == nil, @"Without a Drag & Drop submenu nothing is saved, and it is done");
        [mover removeObjectForKey:TSDragAndDropMacrosMovedKey];
        TSMoveDragAndDropMacros(mover, @[macros(@[@{@"name": @".tex", @"content": @"T"}])]);
        Check([mover boolForKey:TSDragAndDropMacrosMovedKey] && [ExtensionsOf(TSDroppedFileInsertionsInDefaults(mover)) isEqual:@"png jpg jpeg tif tiff eps ps|cls|sty|bst|tex|pdf|bib|*"], @"The items are saved in the rows, those of a later Drag & Drop submenu after");
        TSMoveDragAndDropMacros(mover, @[macros(@[@{@"name": @".log", @"content": @"L"}])]);
        Check(TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(mover), @"log") == nil, @"They are moved once only");

        // The macros of every engine: LaTeX first, then plain TeX and the others; the first text of an extension counts.
        TSMemoryDefaults *engines = [TSMemoryDefaults new];
        [engines registerDefaults:factory];
        NSDictionary *(^dragAndDrop)(NSArray *) = ^NSDictionary *(NSArray *items) { return @{@"submenu": @[@{@"name": @"Drag & Drop", @"submenu": items}]}; };
        TSMoveDragAndDropMacros(engines, @[dragAndDrop(@[@{@"name": @".pdf", @"content": @"L"}]), @{@"submenu": @[]}, dragAndDrop(@[@{@"name": @".pdf", @"content": @"T"}, @{@"name": @".xyz", @"content": @"TeX=%f"}, @{@"name": @".*", @"content": @"O"}])]);
        NSArray *engineRows = TSDroppedFileInsertionsInDefaults(engines);
        Check([TSDroppedFileInsertionForExtension(engineRows, @"pdf") isEqual:@"L"] && [TSDroppedFileInsertionForExtension(engineRows, @"xyz") isEqual:@"TeX=%f"] && [TSDroppedFileOtherInsertion(engineRows) isEqual:@"O"],
              [@"The items of every engine are moved, those of LaTeX first: " stringByAppendingString:ExtensionsOf(engineRows)]);

        // The files: missing ones are left out, and one that cannot be read now leaves the move to a later launch.
        NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        BOOL (^readable)(NSData *) = ^BOOL(NSData *data) { return [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] != nil; };
        // As TSLibraryPathIsMissing: nothing at the path itself (a link counts), in a folder that is reached.
        BOOL (^missing)(NSString *) = ^BOOL(NSString *path) {
            return [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL] == nil && [NSFileManager.defaultManager fileExistsAtPath:path.stringByDeletingLastPathComponent];
        };
        NSString *away = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
        Check(TSDragAndDropMacroSets(away, readable, missing) == nil, @"A folder that is not reached waits for a later launch");
        NSArray *noSets = TSDragAndDropMacroSets(folder, readable, missing);
        Check(noSets != nil && noSets.count == 0, @"Without macro files there is nothing to move, and it is done");
        [dragAndDrop(@[@{@"name": @".tex", @"content": @"LaTeX"}]) writeToFile:[folder stringByAppendingPathComponent:@"Macros_Latex.plist"] atomically:YES];
        [dragAndDrop(@[@{@"name": @".tex", @"content": @"plain"}]) writeToFile:[folder stringByAppendingPathComponent:@"Macros_Tex.plist"] atomically:YES];
        [dragAndDrop(@[@{@"name": @".mp", @"content": @"MP"}]) writeToFile:[folder stringByAppendingPathComponent:@"Macros_Metapost.plist"] atomically:YES];
        NSArray *sets = TSDragAndDropMacroSets(folder, readable, missing);
        Check(sets.count == 3 && [[sets[0][@"submenu"][0][@"submenu"][0] objectForKey:@"content"] isEqual:@"LaTeX"] && [[sets[1][@"submenu"][0][@"submenu"][0] objectForKey:@"content"] isEqual:@"plain"] && [[sets[2][@"submenu"][0][@"submenu"][0] objectForKey:@"content"] isEqual:@"MP"],
              @"The macros of every engine are read, those of LaTeX first");
        [@"<?xml version=\"1.0\"?><plist><dict><key>submenu</key>" writeToFile:[folder stringByAppendingPathComponent:@"Macros_Bibtex.plist"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        Check(TSDragAndDropMacroSets(folder, readable, missing) == nil, @"A macro file being saved leaves the move to a later launch");
        [NSFileManager.defaultManager removeItemAtPath:[folder stringByAppendingPathComponent:@"Macros_Bibtex.plist"] error:NULL];
        Check(TSDragAndDropMacroSets(folder, readable, missing).count == 3, @"The file being saved is read when it is there again");
        NSString *elsewhere = [folder stringByAppendingPathComponent:@"elsewhere.plist"];
        [dragAndDrop(@[@{@"name": @".xyz", @"content": @"X"}]) writeToFile:elsewhere atomically:YES];
        [NSFileManager.defaultManager createSymbolicLinkAtPath:[folder stringByAppendingPathComponent:@"Macros_Index.plist"] withDestinationPath:@"elsewhere.plist" error:NULL];
        Check(TSDragAndDropMacroSets(folder, readable, missing).count == 4, @"A link to macros is read");
        [NSFileManager.defaultManager removeItemAtPath:elsewhere error:NULL];
        Check(TSDragAndDropMacroSets(folder, readable, missing) == nil, @"A link whose file is away leaves the move to a later launch");
        Check(TSDragAndDropMacroSets(folder, ^BOOL(NSData *data) { return NO; }, missing) == nil, @"Macros that do not pass the check are not moved");
        [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
    }

    // The list: the rows of FactoryDefaults, tokens, the row of other files.
    TestList *list = [[TestList alloc] initWithDefaults:defaults];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 400) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    NSView *view = list.view;
    [window.contentView addSubview:view];
    [NSLayoutConstraint activateConstraints:@[[view.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor constant:10], [view.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor constant:-10], [view.topAnchor constraintEqualToAnchor:window.contentView.topAnchor constant:10]]];
    [window.contentView layoutSubtreeIfNeeded];
    NSTableView *table = list.tableView;
    Check(table.numberOfRows == 6 && NSHeight(table.enclosingScrollView.frame) >= 7 * table.rowHeight + 28, @"The list shows the six rows and room for one more");
    Check([[table.tableColumns valueForKey:@"title"] isEqual:(@[@"Extensions", @"Inserted Text"])], @"The columns are Extensions and Inserted Text");
    for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
        NSString *detail = nil;
        BOOL striped = table.selectedRowIndexes.count == 0 && TSTestRowsStriped(table, name, &detail);
        printf("STRIPES %s\n", detail.UTF8String);
        Check(striped, @"Neighboring rows have different backgrounds, light and dark, as the key bindings");
    }
    Check([Text(table, 0, 0) isEqual:@"pdf png jpg jpeg tif tiff eps ps"] && [Text(table, 0, 5) isEqual:@"Other Files"], @"Extensions are shown with spaces; the last row is Other Files");
    NSTextField *firstField = [[table viewAtColumn:0 row:0 makeIfNecessary:YES] textField];
    Check(ceil(firstField.attributedStringValue.size.width) <= NSWidth(firstField.frame) + 0.5 && [firstField.toolTip isEqual:@"pdf png jpg jpeg tif tiff eps ps"], @"The extensions of every default row fit their column, and show in full in the tool tip");
    NSTextField *otherField = [[table viewAtColumn:0 row:5 makeIfNecessary:YES] textField];
    Check(!otherField.isEditable, @"The extensions of the row of other files cannot be edited");
    Check(Tokens([[table viewAtColumn:1 row:0 makeIfNecessary:YES] textField].attributedStringValue) == 2 && Tokens([[table viewAtColumn:1 row:1 makeIfNecessary:YES] textField].attributedStringValue) == 2, @"%r, %n and the line break are shown as tokens");
    Check(Saved(defaults) != nil && Stored(defaults) == nil, @"Opening the list writes nothing");

    // Insert: the slots of the dropped file first, then the items of the key bindings.
    NSMutableArray *inserted = [NSMutableArray array];
    NSMutableArray *titles = [NSMutableArray array];
    for (NSMenuItem *item in list.insertButton.menu.itemArray) {
        if (item.isSeparatorItem) [inserted addObject:@"-"];
        else if (item.representedObject) { [inserted addObject:item.representedObject]; [titles addObject:item.title]; }
    }
    Check([inserted isEqual:(@[@"%r", @"%F", @"%f", @"%n", @"%e", @"-", @"#INS#", @"#PASTE#", @"-", @"\n", @"\t", @"-", @"•", @"•‹›"])], @"Insert lists the slots of the dropped file, a separator, then the items of the key bindings but Selection, which a drop never has");
    Check([[titles subarrayWithRange:NSMakeRange(0, 5)] isEqual:(@[@"Relative Path", @"Full Path", @"File Name", @"Name Without Extension", @"Extension"])], @"The slots are named Relative Path, Full Path, File Name, Name Without Extension and Extension");
    NSStackView *symbols = (NSStackView *)[list makeSymbolListView];
    NSGridView *grid = (NSGridView *)symbols.arrangedSubviews.firstObject;
    Check([grid isKindOfClass:NSGridView.class] && grid.numberOfRows == 1 + 5 + 5 + 1 && [((NSTextField *)[grid cellAtColumnIndex:1 rowIndex:1].contentView).stringValue isEqual:@"%r"], @"The help button lists the slots first, how each is shown and typed");

    // Editing a text saves it at once and can be undone.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [table editColumn:1 row:0 withEvent:nil select:NO];
    NSTextView *editor = (NSTextView *)window.firstResponder;
    Check([editor isKindOfClass:TSKeyBindingFieldEditor.class], @"Texts are edited in place with the key binding field editor");
    editor.selectedRange = NSMakeRange(0, editor.string.length);
    [editor insertText:@"\\img*[c]{%r}" replacementRange:editor.selectedRange];
    [editor doCommandBySelector:@selector(insertNewlineIgnoringFieldEditor:)];
    EndEditing(window, table);
    NSArray<TSDroppedFileInsertion *> *rows = TSDroppedFileInsertionsInDefaults(defaults);
    Check([TSDroppedFileInsertionForExtension(rows, @"png") isEqual:@"\\img*[c]{%r}\n"], @"A changed text is saved at once, a typed %r and Option-Return as they are");
    Check(Tokens([[table viewAtColumn:1 row:0 makeIfNecessary:YES] textField].attributedStringValue) == 2, @"A typed %r becomes a token");
    [window.undoManager undo];
    Check([TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(defaults), @"png") isEqual:@"\\includegraphics[]{%r}\n"] && Stored(defaults) == nil, @"Undo restores the rows; rows equal to the default leave nothing saved");
    [window.undoManager redo];
    Check([TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(defaults), @"png") isEqual:@"\\img*[c]{%r}\n"], @"Redo saves the change again");
    [window.undoManager undo];

    // The text of the row of other files can be changed.
    [table editColumn:1 row:5 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"%!TEX root = %r" replacementRange:editor.selectedRange];
    EndEditing(window, table);
    Check([TSDroppedFileOtherInsertion(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:@"%!TEX root = %r"], @"The text of the row of other files is saved");
    [window.undoManager undo];

    // Insert adds a slot at the end of the selected row's text.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    NSMenuItem *fullPath = nil;
    for (NSMenuItem *item in list.insertButton.menu.itemArray) if ([item.representedObject isEqual:@"%F"]) fullPath = item;
    [list insertSymbol:fullPath];
    EndEditing(window, table);
    Check([TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(defaults), @"sty") isEqual:@"\\usepackage{%n}\n%F"], @"Insert › Full Path adds %F to the selected row");
    [window.undoManager undo];

    // Adding a row: above the row of other files; no extension, no row.
    beeps = 0;
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:5] byExtendingSelection:NO];
    [list add:nil];
    Check(table.numberOfRows == 7 && table.selectedRow == 5 && [list.rows[6] isOther], @"A new row goes above the row of other files");
    EndEditing(window, table);
    Spin();
    Check(table.numberOfRows == 6 && Stored(defaults) == nil, @"A new row left without an extension goes and is never saved");
    [list add:nil];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@".TEX, ltx" replacementRange:editor.selectedRange];
    EndEditing(window, table);
    rows = TSDroppedFileInsertionsInDefaults(defaults);
    Check([ExtensionsOf(rows) isEqual:@"pdf png jpg jpeg tif tiff eps ps|cls|sty|bib|bst|tex ltx|*"] && [TSDroppedFileInsertionForExtension(rows, @"tex") isEqual:@""], @"A new row is saved with its extensions, tidied");
    [table editColumn:1 row:5 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"\\include{%n}" replacementRange:editor.selectedRange];
    EndEditing(window, table);
    Check([TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(defaults), @"ltx") isEqual:@"\\include{%n}"], @"Its text is saved");

    // An extension that another row has: moved here after asking, or kept where it was.
    list.answer = NO;
    [table editColumn:0 row:5 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"tex png" replacementRange:editor.selectedRange];
    EndEditing(window, table);
    Check([list.asked isEqual:@[@"png"]] && [ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) hasPrefix:@"pdf png jpg"] && [Text(table, 0, 5) isEqual:@"tex ltx"], @"Cancel keeps an extension in its row and this row as it was");
    list.answer = YES; list.asked = nil;
    [table editColumn:0 row:5 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"tex png" replacementRange:editor.selectedRange];
    EndEditing(window, table);
    rows = TSDroppedFileInsertionsInDefaults(defaults);
    Check([list.asked isEqual:@[@"png"]] && [ExtensionsOf(rows) isEqual:@"pdf jpg jpeg tif tiff eps ps|cls|sty|bib|bst|tex png|*"] && [TSDroppedFileInsertionForExtension(rows, @"png") isEqual:@"\\include{%n}"], @"Move takes the extension out of its row into this one");
    [table editColumn:0 row:1 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"cls sty" replacementRange:editor.selectedRange];
    EndEditing(window, table);
    Check([ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:@"pdf jpg jpeg tif tiff eps ps|cls sty|bib|bst|tex png|*"], @"A row left without an extension goes");
    [window.undoManager undo];
    Check([ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:@"pdf jpg jpeg tif tiff eps ps|cls|sty|bib|bst|tex png|*"], @"Undo brings the row back");

    // An empty extension cell keeps the row's extensions.
    beeps = 0;
    [table editColumn:0 row:1 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@" . " replacementRange:editor.selectedRange];
    EndEditing(window, table);
    Check(beeps == 1 && [Text(table, 0, 1) isEqual:@"cls"], @"Emptying the extensions beeps and keeps them");

    // Escape: a new row goes; a changed cell gets back what it had.
    [list add:nil];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"zz" replacementRange:editor.selectedRange];
    [editor doCommandBySelector:@selector(cancelOperation:)];
    Spin();
    Check(table.numberOfRows == 7 && [ExtensionsOf(list.rows) isEqual:ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults))], @"Escape on a new row takes the row away");

    // A text still being edited is saved when Settings asks (leaving the window, closing, quitting).
    [table editColumn:1 row:1 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"EDIT-%r" replacementRange:editor.selectedRange];
    [list commitPendingEdit];
    Check([TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(defaults), @"cls") isEqual:@"EDIT-%r"] && [list.tableView.window.firstResponder isKindOfClass:NSTextView.class], @"A text still being edited is saved when Settings asks, and stays in editing");
    [list abortEditing];
    Spin();
    [window.undoManager undo];
    Check([TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(defaults), @"cls") isEqual:@"\\documentclass{%n}\n"], @"Undo takes it back");

    // Closing Settings asks nothing: extensions another row has stay where they are, and a new row goes.
    list.asked = nil;
    NSString *kept = ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults));
    [table editColumn:0 row:1 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"cls bib" replacementRange:editor.selectedRange];
    [list commitPendingEdit];
    [list abortEditing];
    [window makeFirstResponder:nil];
    Spin();
    [list add:nil];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"bib" replacementRange:editor.selectedRange];
    [list commitPendingEdit];
    [list abortEditing];
    [window makeFirstResponder:nil];
    Spin();
    Check(list.asked == nil && [ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:kept] && table.numberOfRows == 7, @"Closing Settings asks nothing, moves no extension and takes the new row away");

    // With Settings open (another category, the font), the editing ends as when another cell is clicked: the question
    // stops what was asked for, and Cancel keeps the rows.
    list.answerLater = YES; list.asked = nil;
    [table editColumn:0 row:1 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"cls bib" replacementRange:editor.selectedRange];
    BOOL ended = [list endEditing];
    Check(!ended && list.pendingAnswer != nil && [list.asked isEqual:@[@"bib"]], @"Ending the editing with Settings open asks about the extensions and stops what was asked for");
    list.pendingAnswer(NO); list.pendingAnswer = nil; list.answerLater = NO;
    Spin();
    Check([list endEditing] && [ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:kept], @"After Cancel the rows are as they were and the editing can end");
    [table editColumn:1 row:1 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"X" replacementRange:editor.selectedRange];
    Check([list endEditing] && [TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(defaults), @"cls") isEqual:@"X"], @"A text ends its editing and is saved");
    [window.undoManager undo];

    // Insert that ends the editing of extensions another row has inserts nothing while the question waits.
    list.answerLater = YES; list.asked = nil;
    [table editColumn:0 row:1 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"cls bib" replacementRange:editor.selectedRange];
    NSMenuItem *slot = [NSMenuItem new]; slot.representedObject = @"%r";
    [list insertSymbol:slot];
    BOOL insertedWhileAsking = [[list.tableView.window.firstResponder isKindOfClass:NSTextView.class] ? ((NSTextView *)list.tableView.window.firstResponder).string : @"" containsString:@"%r"];
    Check(list.pendingAnswer != nil && !insertedWhileAsking, @"Insert that asks about moving extensions inserts nothing");
    list.pendingAnswer(NO); list.pendingAnswer = nil; list.answerLater = NO;
    [window makeFirstResponder:nil];
    Spin();
    Check([ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:kept] && [TSDroppedFileInsertionForExtension(TSDroppedFileInsertionsInDefaults(defaults), @"cls") isEqual:@"\\documentclass{%n}\n"], @"Cancel then leaves the rows and the text as they were");

    // While the question about moving extensions waits, nothing else changes the rows; the answer goes to the row edited.
    list.answerLater = YES; list.asked = nil;
    NSString *before = ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults));
    [table editColumn:0 row:4 withEvent:nil select:YES];
    editor = (NSTextView *)window.firstResponder;
    [editor insertText:@"bst cls" replacementRange:editor.selectedRange];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:4] byExtendingSelection:NO];
    [list delete:nil];
    [list add:nil];
    Check(list.pendingAnswer != nil && [ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:before] && table.numberOfRows == 7 && !list.addButton.isEnabled && !list.removeButton.isEnabled, @"While the question waits, Delete and Add change nothing else");
    list.pendingAnswer(YES); list.pendingAnswer = nil; list.answerLater = NO;
    Spin();
    rows = TSDroppedFileInsertionsInDefaults(defaults);
    Check([ExtensionsOf(rows) isEqual:@"pdf jpg jpeg tif tiff eps ps|sty|bib|bst cls|tex png|*"] && [TSDroppedFileOtherInsertion(rows) isEqual:@"\\input{%r}\n"] && list.addButton.isEnabled, @"Move then changes only the row edited, and the row of other files stays");
    [window.undoManager undo];
    Check([ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:before], @"One Undo puts the rows back");

    // Deleting: the selected rows, never the row of other files.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(4, 3)] byExtendingSelection:NO];
    [list delete:nil];
    Check([ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:@"pdf jpg jpeg tif tiff eps ps|cls|sty|bib|*"], @"Delete removes the selected rows but the row of other files");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:4] byExtendingSelection:NO];
    Check(!list.removeButton.isEnabled, @"− is off with only the row of other files selected");
    beeps = 0;
    [list delete:nil];
    Check(beeps == 1 && table.numberOfRows == 5, @"Delete with only the row of other files beeps");
    [window.undoManager undo];
    Check([ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) hasSuffix:@"|bst|tex png|*"], @"Undo brings deleted rows back");

    // Moving rows: never below the row of other files, which stays.
    Check([(id<NSTableViewDataSource>)list tableView:table pasteboardWriterForRow:6] == nil, @"The row of other files cannot be dragged");
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    NSPasteboardItem *item = [NSPasteboardItem new];
    [item setString:@"0" forType:@"org.texshop.dropped-file-row"];
    [board writeObjects:@[item]];
    TestDrop *drop = [TestDrop new]; drop.draggingPasteboard = board; drop.draggingSource = table;
    [(id<NSTableViewDataSource>)list tableView:table validateDrop:(id)drop proposedRow:7 proposedDropOperation:NSTableViewDropAbove];
    BOOL moved = [(id<NSTableViewDataSource>)list tableView:table acceptDrop:(id)drop row:7 dropOperation:NSTableViewDropAbove];
    Check(moved && [ExtensionsOf(list.rows) isEqual:@"cls|sty|bib|bst|tex png|pdf jpg jpeg tif tiff eps ps|*"] && [ExtensionsOf(TSDroppedFileInsertionsInDefaults(defaults)) isEqual:ExtensionsOf(list.rows)], @"A row dropped below the last goes above the row of other files");

    // Rows equal to the default leave nothing saved; a changed value is kept.
    TSSaveDroppedFileInsertions(factoryRows, defaults);
    Check(Stored(defaults) == nil, @"Saving the default rows removes the saved value");
    [list reloadFromDefaults];
    Check(table.numberOfRows == 6, @"The list reloads from defaults");

    if (failures) { fprintf(stderr, "%d failures\n", failures); return 1; }
    printf("All dropped file list checks passed\n");
    return 0;
}}
