// SPDX-License-Identifier: GPL-2.0-or-later
// Settings › LaTeX Panel: the buttons of the panel, group by group as the panel has them, and for the button chosen
// its shapes, the one it shows, and what each inserts. Every change is saved at once and shown on the panel; what is
// typed is saved after a pause, when the field is left, and before anything else is done. Undo and Redo take back the
// changes made here, as long as nothing else changed the buttons meanwhile.
#import <Cocoa/Cocoa.h>
#import "TSLaTeXPanelStore.h"
#import "TSSettingsSearch.h"

NS_ASSUME_NONNULL_BEGIN

@class TSLaTeXPanelButtonGrid;

/// The fields of the pane: what a shape inserts, and the name of a custom button.
typedef NS_ENUM(NSInteger, TSLaTeXPanelPaneField) {
	TSLaTeXPanelPaneFieldCommand = 0,
	TSLaTeXPanelPaneFieldTitle,
};

@interface TSLaTeXPanelPaneController : NSViewController

/// `defaults` keeps the group and button chosen, and LPanelOutlines; nil `store` shows an empty pane.
- (instancetype)initWithStore:(nullable TSLaTeXPanelStore *)store defaults:(NSUserDefaults *)defaults NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (readonly, nullable) TSLaTeXPanelStore *store;
/// The language of the names of the groups and buttons (an .lproj name; nil for Base): the panel's, unless set (for
/// checks) before the view is loaded.
@property (copy, nullable) NSString *language;
@property (readonly, copy, nonatomic) NSString *group;
@property (readonly, copy, nullable, nonatomic) NSString *buttonIdentifier;
@property (readonly, copy, nullable) NSString *shapeIdentifier;

/// Shows a group and chooses a button in it (the entries of Settings › LaTeX Panel), the search of the pane cleared:
/// the button asked for, or else the one last chosen in the group, or else the group's first. A button that is not
/// shown (gone) shows its group with no button chosen. Returns whether what was
/// asked for was chosen.
- (BOOL)showGroup:(nullable NSString *)group button:(nullable NSString *)button;
/// Shows a page with an empty place of it chosen (Add Button… of the panel), the search cleared and no button chosen:
/// whether the place is an empty place of the page with no button in it.
- (BOOL)showGroup:(NSString *)group emptyTag:(NSInteger)tag;
/// The empty place chosen by showGroup:emptyTag:, until a button is chosen or another page shown; NSNotFound for none.
@property (readonly) NSInteger emptyTag;
/// The group and button last chosen, as when the pane opens.
- (void)showSavedChoice;
/// What the settings search finds here, from the catalog and never from the user's buttons: each group by its name
/// (target latexpanel.group.<group>), and each button TeXShop comes with by its title and what its shapes insert
/// (target latexpanel.button.<ID>), hidden or deleted ones too.
- (NSArray<TSSettingsSearchEntry *> *)settingsSearchEntries;
/// The target of the settings search: a group shown, or a button chosen (only its group shown when it is not shown).
- (BOOL)showSearchTarget:(NSString *)target;

/// Saves what is typed and not yet saved (once, with any text being composed committed first), unless the stored
/// value of the field changed meanwhile, or the button or shape is gone.
- (void)commitPendingEdit;

#pragma mark Actions

- (IBAction)showLaTeXPanel:(nullable id)sender;
- (IBAction)addShape:(nullable id)sender;
- (IBAction)removeShape:(nullable id)sender;
- (IBAction)duplicateShape:(nullable id)sender;
- (IBAction)moveShapeUp:(nullable id)sender;
- (IBAction)moveShapeDown:(nullable id)sender;
- (IBAction)addButton:(nullable id)sender;
/// Deletes the button chosen: a custom button, or a button of the user's in an empty place (Delete Button, where Reset
/// Button to Default is for the buttons TeXShop comes with). What the button does not show and goes with it is asked
/// for first and kept in the backups.
- (IBAction)removeButton:(nullable id)sender;
/// Puts a new button of the user's, of one empty shape, in an empty place of the page shown, and chooses it.
- (void)addButtonAtTag:(NSInteger)tag;
/// Moves a button of the user's to another empty place of its page.
- (void)moveButton:(NSString *)identifier toTag:(NSInteger)tag;
- (IBAction)duplicateButton:(nullable id)sender;
- (IBAction)resetButton:(nullable id)sender;
- (IBAction)resetAllButtons:(nullable id)sender;
- (IBAction)exportButtons:(nullable id)sender;
- (IBAction)importButtons:(nullable id)sender;
- (IBAction)toggleOutlines:(nullable id)sender;
- (IBAction)undo:(nullable id)sender;
- (IBAction)redo:(nullable id)sender;
/// The radio button of a shape: the shape the button shows. Nothing is inserted.
- (void)chooseShape:(NSString *)shapeIdentifier;
/// Chooses a shape in the list (no change).
- (void)selectShape:(nullable NSString *)shapeIdentifier;
- (void)selectGroup:(NSString *)group;
- (void)selectButton:(NSString *)identifier;
- (void)moveShapeAtIndex:(NSUInteger)from toIndex:(NSUInteger)to;
- (void)moveCustomButtonAtIndex:(NSUInteger)from toIndex:(NSUInteger)to;
- (void)setSearchText:(NSString *)text;

#pragma mark What shows what was not asked for

/// Shows an alert or sheet; the response is the button chosen. Replaceable for checks.
@property (copy) void (^alertPresenter)(NSAlert *alert, void (^completion)(NSModalResponse response));
/// Shows the panel of Export or Import; nil for Cancel. Replaceable for checks.
@property (copy) void (^savePanelPresenter)(NSSavePanel *panel, void (^completion)(NSURL *_Nullable url));
@property (copy) void (^openPanelPresenter)(NSOpenPanel *panel, void (^completion)(NSURL *_Nullable url));
/// The list of the marks, shown by the help button beside Insert.
@property (copy, nullable) NSView *_Nullable (^symbolListProvider)(void);
/// Colors a field of text to insert as the source is colored; set by TeXShop.
@property (class, copy, nullable) void (^commandTextDecorator)(NSTextView *textView);

#pragma mark For checks

@property (readonly) TSLaTeXPanelButtonGrid *grid;
@property (readonly) NSTableView *shapeTable;
@property (readonly) NSTableView *resultTable;
@property (readonly) NSTextView *commandView;
@property (readonly) NSTextView *titleView;
@property (readonly) NSSearchField *searchField;
@property (readonly) NSTextField *noteField;
@property (readonly) NSButton *outlinesButton, *resetButtonButton, *exportButton, *importButton, *resetAllButton,
	*addShapeButton, *removeShapeButton, *addButtonButton, *removeButtonButton;
@property (readonly) NSPopUpButton *insertButton;
@property (readonly) NSArray<NSSegmentedControl *> *groupChoosers;
/// The groups each segmented control chooses, in the order of its segments.
@property (readonly) NSArray<NSArray<NSString *> *> *groupsOfChoosers;
/// Whether the search field is beside the lower row of groups, or on a row of its own below it (§4.5).
@property (readonly) BOOL searchBesideGroups;
/// What the help button beside Insert shows.
- (nullable NSView *)symbolList;
/// The VoiceOver actions of a button of the grid, as its cell gives them.
- (NSArray<NSAccessibilityCustomAction *> *)accessibilityActionsOfButton:(NSString *)identifier;
/// The text of a field as it is saved (the marks of its tokens written out).
- (NSString *)textOfField:(TSLaTeXPanelPaneField)field;
@property (readonly) BOOL canUndo, canRedo;
/// Whether a save after a pause in typing is waiting, and doing it now.
@property (readonly) BOOL hasSaveTimer;
- (void)saveAfterPause;

@end

NS_ASSUME_NONNULL_END
