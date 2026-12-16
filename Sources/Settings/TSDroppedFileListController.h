// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
#import "TSDroppedFileInsertions.h"
NS_ASSUME_NONNULL_BEGIN
// The list of Settings › Editor › Dropping Files: what a file dropped on the source inserts, by its extension, made
// like the key binding list of Settings › Keyboard. Each change is saved at once in DroppedFileInsertions
// (TSDroppedFileInsertions.h); Edit › Undo restores the previous list.
//
// A row has one or more extensions, separated by spaces, and the text it inserts; the slots of the dropped file, the
// symbols of the key bindings and marks are shown as tokens, Insert adds them and the help button lists them. The last
// row, for other files, is always there: its extensions cannot be edited and it cannot be deleted or moved. An
// extension is in one row only: typing one that another row has moves it here, after asking.
@interface TSDroppedFileListController : NSViewController
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
@property (readonly) NSTableView *tableView;
@property (readonly) NSPopUpButton *insertButton;
@property (readonly) NSButton *symbolsButton;
@property (readonly) NSButton *addButton;
@property (readonly) NSButton *removeButton;
/// The rows as shown, the row of other files last.
@property (readonly) NSArray<TSDroppedFileInsertion *> *rows;
- (void)reloadFromDefaults;
/// Saves what is typed in the cell being edited, which stays in editing (Settings leaving the window or quitting).
- (void)commitPendingEdit;
/// Ends the editing of a cell as when another cell is clicked; NO while the question about moving extensions waits,
/// which it may ask then.
- (BOOL)endEditing;
/// Ends the editing of a cell without saving it or asking anything, and takes away a new row without an extension
/// (closing Settings or quitting, after commitPendingEdit).
- (void)abortEditing;
- (IBAction)add:(nullable id)sender;
- (IBAction)delete:(nullable id)sender;
- (IBAction)insertSymbol:(nullable id)sender;
- (IBAction)showSymbols:(nullable id)sender;
/// Asks before extensions are moved here from other rows; the default shows a sheet on the Settings window.
- (void)askToMoveExtensions:(NSArray<NSString *> *)extensions completion:(void (^)(BOOL move))completion;
/// The view shown by the help button.
- (NSView *)makeSymbolListView;
/// The symbols shown as tokens: the slots of the dropped file, then those of the key bindings.
+ (NSArray<NSString *> *)symbols;
@end
NS_ASSUME_NONNULL_END
