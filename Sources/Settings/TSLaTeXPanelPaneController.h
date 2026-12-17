// SPDX-License-Identifier: GPL-2.0-or-later
// Settings › LaTeX Panel: on the left the pages of the panel and their buttons, found by a search of their contents and
// titles; on the right the shapes of the button chosen, and for the shape chosen what it inserts, whether the button
// shows its title or its icon, and its description; below, a test document the shape can be tried on. Every change
// is saved at once and shown on the panel.
#import <Cocoa/Cocoa.h>
#import "TSLaTeXPanelStore.h"
#import "TSSettingsSearch.h"

NS_ASSUME_NONNULL_BEGIN

@class TSLaTeXPanelButtonGrid, TSLaTeXPanelIconPicker, TSTestDocumentView;

@interface TSLaTeXPanelPaneController : NSViewController
/// The height of the pane in a window no taller than it needs; a taller Settings window makes the pane taller.
@property (class, readonly) CGFloat leastPaneHeight;

/// `defaults` keeps the page and button chosen; nil `store` shows an empty pane.
- (instancetype)initWithStore:(nullable TSLaTeXPanelStore *)store defaults:(NSUserDefaults *)defaults NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (readonly, nullable) TSLaTeXPanelStore *store;
/// The language of the names of the pages and buttons (an .lproj name; nil for Base): the panel's, unless set (for
/// checks) before the view is loaded.
@property (copy, nullable) NSString *language;
@property (readonly, copy, nonatomic) NSString *group;
@property (readonly, copy, nullable, nonatomic) NSString *buttonIdentifier;
/// The shape chosen in the list of shapes.
@property (readonly, copy, nullable) NSString *shapeIdentifier;

/// Shows a page and chooses a button in it (Edit Button… of the panel, the entries of the settings search), the search
/// of the pane cleared. A button that is not shown (gone) shows its page with no button chosen. Returns whether the
/// button was chosen; with no button, whether the page was shown.
- (BOOL)showGroup:(nullable NSString *)group button:(nullable NSString *)button;
/// Shows a page and adds a custom button in an empty place of it (Add Button… of the panel), the button chosen:
/// whether it was added.
- (BOOL)showGroup:(NSString *)group emptyTag:(NSInteger)tag;
/// What the settings search finds here, from the catalog and never from the user's buttons: each page by its name
/// (target latexpanel.group.<group>), and each button TeXShop comes with by its title and what its shapes insert
/// (target latexpanel.button.<ID>).
- (NSArray<TSSettingsSearchEntry *> *)settingsSearchEntries;
/// The target of the settings search: a page shown, or a button chosen.
- (BOOL)showSearchTarget:(NSString *)target;
/// Everything typed is saved as it is typed: ends the editing of a field, so that nothing waits.
- (void)commitPendingEdit;
/// The test document starts again from the sample, with nothing to undo (Settings closing).
- (void)resetTestDocument;

#pragma mark Actions

- (void)selectGroup:(NSString *)group;
/// Chooses a button of the page shown; nil for none.
- (void)selectButton:(nullable NSString *)identifier;
/// Chooses a shape in the list (no change).
- (void)selectShape:(nullable NSString *)shapeIdentifier;
/// The radio button of a shape in Front: the shape the button shows.
- (void)chooseShape:(NSString *)shapeIdentifier;
/// Adds an empty shape after the one chosen, and chooses it.
- (IBAction)addShape:(nullable id)sender;
/// Removes the shape chosen, unless it is the button's only shape.
- (IBAction)removeShape:(nullable id)sender;
/// Puts a shape TeXShop comes with that was removed from the button chosen back, after the shape it came after.
- (void)restoreShape:(NSString *)shapeIdentifier;
/// The shapes TeXShop comes with that were removed from the button chosen, in the catalog's order.
- (NSArray<TSLaTeXPanelShape *> *)removedDefaultShapes;
/// The menu of + for a button TeXShop comes with: New Shape, then the shapes removed.
- (NSMenu *)addShapeMenu;
- (void)moveShapeAtIndex:(NSUInteger)from toIndex:(NSUInteger)to;
/// Puts a new custom button, of one empty shape, in an empty place of the page shown, and chooses it.
- (BOOL)addButtonAtTag:(NSInteger)tag;
/// Moves a custom button to an empty place of its page.
- (void)moveButton:(NSString *)identifier toTag:(NSInteger)tag;
/// Puts two custom buttons of the page in each other's places.
- (void)swapButton:(NSString *)identifier withButton:(NSString *)other;
/// Restore Default… for a button TeXShop comes with, Delete Button… for a custom button: asked first, unless a custom
/// button has nothing written in it.
- (IBAction)resetOrDeleteButton:(nullable id)sender;
/// Title or Icon: the radio buttons of Display.
- (IBAction)showTitle:(nullable id)sender;
- (IBAction)showIcon:(nullable id)sender;
/// Opens the sheet of icons for the shape chosen.
- (IBAction)chooseIcon:(nullable id)sender;
/// Test: inserts the shape chosen into the test document.
- (IBAction)testShape:(nullable id)sender;
/// Show LaTeX Panel or Hide LaTeX Panel.
- (IBAction)togglePanel:(nullable id)sender;
/// Keep the LaTeX Panel and the Matrix Panel on top: sets PanelsFloat as the switch says.
- (IBAction)toggleFloating:(nullable id)sender;
- (IBAction)showHelp:(nullable id)sender;
- (void)setSearchText:(NSString *)text;

#pragma mark What shows what was not asked for

/// Shows an alert or sheet; the response is the button chosen. Replaceable for checks.
@property (copy) void (^alertPresenter)(NSAlert *alert, void (^completion)(NSModalResponse response));
/// Shows the sheet of icons; replaceable for checks (the picker's completion closes it).
@property (copy) void (^iconSheetPresenter)(TSLaTeXPanelIconPicker *picker);

#pragma mark For checks

@property (readonly) TSLaTeXPanelButtonGrid *grid;
@property (readonly) NSTableView *shapeTable;
@property (readonly) NSTextField *commandField, *titleField, *usageField;
@property (readonly) NSButton *titleRadio, *iconRadio, *iconButton, *bottomButton, *testButton, *panelButton, *helpButton;
/// The switch of Keep the LaTeX Panel and the Matrix Panel on top.
@property (readonly, nullable) NSSwitch *floatingSwitch;
@property (readonly) NSSegmentedControl *addRemoveControl;
@property (readonly) NSPopUpButton *insertButton;
@property (readonly) NSSearchField *searchField;
@property (readonly) NSTextField *emptyLabel;
@property (readonly) NSView *editorView;
@property (readonly) TSTestDocumentView *testDocument;
@property (readonly) TSLaTeXPanelIconPicker *iconPicker;
@property (readonly) NSArray<NSSegmentedControl *> *groupChoosers;
/// The groups each segmented control chooses, in the order of its segments.
@property (readonly) NSArray<NSArray<NSString *> *> *groupsOfChoosers;
/// The text of the content field as it is saved (its tokens written out).
@property (readonly) NSString *commandText;
/// What typing does in a field: its text set and saved as on each keystroke.
- (void)typeCommand:(NSString *)command;
- (void)typeTitle:(NSString *)title;
- (void)typeUsage:(NSString *)usage;
/// The VoiceOver actions of a button of the grid, as its cell gives them.
- (NSArray<NSAccessibilityCustomAction *> *)accessibilityActionsOfButton:(NSString *)identifier;

@end

NS_ASSUME_NONNULL_END
