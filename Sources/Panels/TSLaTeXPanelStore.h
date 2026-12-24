// SPDX-License-Identifier: GPL-2.0-or-later
// The user's LaTeX Panel buttons: what differs from the catalog, kept in the defaults under LaTeXPanelButtons, and the
// buttons the catalog and those differences make together. The store keeps the stored value as it read it and
// writes back only what it knows, so that what a newer version wrote stays. Every write happens on the main thread,
// reads the stored value again first, and when that value is not the one last seen takes it in (a change from
// outside) before it decides what to write. completion.plist of the former versions is taken in once, at launch.
#import <Foundation/Foundation.h>
#import "TSLaTeXPanelButton.h"
#import "TSLaTeXPanelCatalog.h"
#import "TSLaTeXPanelPage.h"

NS_ASSUME_NONNULL_BEGIN

@class NSAlert;

FOUNDATION_EXPORT NSString *const TSLaTeXPanelButtonsKey;               // LaTeXPanelButtons
FOUNDATION_EXPORT NSString *const TSLaTeXPanelLegacyShapesKey;          // LaTeXPanelShapes
FOUNDATION_EXPORT const NSInteger TSLaTeXPanelButtonsVersion;           // 1

/// Posted by the store on the main thread whenever the buttons may look different; userInfo has the origin.
FOUNDATION_EXPORT NSNotificationName const TSLaTeXPanelButtonsDidChangeNotification;
/// Posted on the main thread just before the panel makes a menu of shapes from the store, and before it uses a
/// VoiceOver action of a shape: what is typed and not yet saved (in the settings) is to be saved now.
FOUNDATION_EXPORT NSNotificationName const TSLaTeXPanelWillMakeMenuNotification;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelChangeOriginKey;           // NSNumber of TSLaTeXPanelChangeOrigin

typedef NS_ENUM(NSInteger, TSLaTeXPanelChangeOrigin) {
	/// Taken in: the stored value was changed by something else (another process, or before the store saw it).
	TSLaTeXPanelChangeOriginExternal = 0,
	/// A shape chosen on the panel (its chevron, its menu, VoiceOver).
	TSLaTeXPanelChangeOriginPanel,
	/// A change made in the settings.
	TSLaTeXPanelChangeOriginSettings,
	/// completion.plist taken in at launch.
	TSLaTeXPanelChangeOriginMigration,
	/// Import, Reset All, or leaving the read-only state.
	TSLaTeXPanelChangeOriginReplacement,
	/// An undo or redo of the settings.
	TSLaTeXPanelChangeOriginUndo,
};

/// The stored value of LaTeXPanelButtons.
typedef NS_ENUM(NSInteger, TSLaTeXPanelStoredState) {
	/// No value: every button as TeXShop comes with it.
	TSLaTeXPanelStoredStateAbsent = 0,
	/// A dictionary this version can write.
	TSLaTeXPanelStoredStateCurrent,
	/// A dictionary of a newer version: shown as far as understood, read only.
	TSLaTeXPanelStoredStateNewer,
	/// Not a dictionary, or one without a sound Version: the defaults are shown, read only.
	TSLaTeXPanelStoredStateBroken,
};

/// What a file (or a value to export) is, by the order of checks for import.
typedef NS_ENUM(NSInteger, TSLaTeXPanelFileKind) {
	TSLaTeXPanelFileKindCurrent = 0,
	TSLaTeXPanelFileKindNewer,
	TSLaTeXPanelFileKindBroken,
};

/// Whether two property lists are the same, kind for kind: a truth value, a whole number and a fraction are three
/// kinds (@YES, @1 and @1.0 all differ), in dictionaries and arrays too. Every comparison of stored values uses it.
FOUNDATION_EXPORT BOOL TSLaTeXPanelPropertyListsEqual(id _Nullable one, id _Nullable other);

/// Checks a value as import and export check it. Problems name where, as Buttons, Buttons.Math.6.Shapes or
/// Placed.Greek.30.Shapes (u:…); none for a sound value of this version. Custom, the list of custom buttons of the former
/// layout of the Document page, is not read (migrateIfNeeded puts its buttons in empty places).
/// How a place that cannot be exported is put right, losing the fewest changes: the first of these that does.
typedef NS_ENUM(NSInteger, TSLaTeXPanelRepair) {
	/// Reset Button to Default: something a button TeXShop has shows.
	TSLaTeXPanelRepairResetButton,
	/// Delete the shape (all its entries of the same ID): a duplicate the button does not show, in a button with
	/// another shape.
	TSLaTeXPanelRepairDeleteShape,
	/// Delete the button (all its entries of the same ID): a custom button added, or a duplicate in a custom button.
	TSLaTeXPanelRepairDeleteButton,
	/// Reset All to Defaults: a duplicate not shown in another button with one shape, or what no button holds.
	TSLaTeXPanelRepairResetAll,
};

FOUNDATION_EXPORT TSLaTeXPanelFileKind TSLaTeXPanelCheckValue(id _Nullable value, TSLaTeXPanelCatalog *catalog,
															 NSArray<NSString *> *_Nullable *_Nullable problems);
/// The same, with how each problem is put right (NSNumber of TSLaTeXPanelRepair), in the order of the problems.
FOUNDATION_EXPORT TSLaTeXPanelFileKind TSLaTeXPanelCheckValueWithRepairs(id _Nullable value, TSLaTeXPanelCatalog *catalog,
	NSArray<NSString *> *_Nullable *_Nullable problems, NSArray<NSNumber *> *_Nullable *_Nullable repairs);

/// What became of choosing a shape on the panel.
typedef NS_ENUM(NSInteger, TSLaTeXPanelChoice) {
	/// The shape is gone, or a draft: nothing is kept and nothing is to be inserted.
	TSLaTeXPanelChoiceUnavailable = 0,
	/// The shape was already the one kept (or the one chosen when none is kept): nothing written.
	TSLaTeXPanelChoiceUnchanged,
	/// The choice was kept.
	TSLaTeXPanelChoiceSaved,
	/// The settings are read only: the choice is not kept, the shape is still to be inserted.
	TSLaTeXPanelChoiceNotSaved,
};

typedef NS_ENUM(NSInteger, TSLaTeXPanelMigrationResult) {
	/// Already done (a record is kept), or nothing to do.
	TSLaTeXPanelMigrationResultNotNeeded = 0,
	TSLaTeXPanelMigrationResultImported,
	TSLaTeXPanelMigrationResultNone,
	TSLaTeXPanelMigrationResultUnusable,
	TSLaTeXPanelMigrationResultSkipped,
	/// The file could not be read now: nothing recorded, tried again at the next launch.
	TSLaTeXPanelMigrationResultUnreadable,
	/// The settings are read only: nothing recorded.
	TSLaTeXPanelMigrationResultReadOnly,
	/// The stored value kept changing while it was written: nothing written, tried again at the next launch.
	TSLaTeXPanelMigrationResultAbandoned,
	/// The stored value could not be kept in the backups before it was changed: nothing written, not even the record,
	/// tried again at the next launch.
	TSLaTeXPanelMigrationResultHeld,
};

/// One write of the store: the stored value before and after it, whole and raw (nil for no value), for undo.
@interface TSLaTeXPanelStoreWrite : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (readonly, copy, nullable) id previousValue;
@property (readonly, copy, nullable) id writtenValue;
@end

/// Replacing the buttons at once: Import, Reset All, and leaving the read-only state with either; and Reset Button to
/// Default when it removes what the button does not show. Made from the stored value when the confirmation is shown,
/// and committed once confirmed.
@interface TSLaTeXPanelReplacement : NSObject
- (instancetype)init NS_UNAVAILABLE;
/// The button Reset Button to Default sets back, or Delete Button deletes; nil when the buttons are replaced at once.
@property (readonly, copy, nullable) NSString *buttonIdentifier;
/// Whether the replacement deletes the button (Delete Button that loses unknown items), not Reset Button.
@property (readonly, getter=isDeletion) BOOL deletion;
/// The stored value when the replacement was made (nil for none), and its state.
@property (readonly, copy, nullable) id originalValue;
@property (readonly) TSLaTeXPanelStoredState originalState;
/// What is written.
@property (readonly, copy) NSDictionary<NSString *, id> *candidate;
/// Whether the replacement leaves the read-only state (cannot be undone).
@property (readonly, getter=isRecovery) BOOL recovery;
/// Whether the original value goes to the backups first: there is one; for Reset Button, it loses unknown items.
@property (readonly) BOOL needsBackup;
/// For the confirmation: buttons that change, buttons that go, unknown items that go. For Import and Reset All the
/// buttons are counted by the recognized raw items under keys with their places (§2.4): Buttons by button ID, Placed by
/// place and ID; which item is shown is not counted.
/// changedButtonCount: keys in both whose items differ, and keys of the new value only; lostChangeCount: keys of the
/// present value only. For Reset Button: 1, and 1 when the button as shown differs from TeXShop's. For Delete Button:
/// 0, and the recognized items deleted. For Reset Button the unknown items are those of the button and the elements its
/// shapes of the user's have and do not show (each element counts once, with what it holds).
@property (readonly) NSUInteger changedButtonCount;
@property (readonly) NSUInteger lostChangeCount;
@property (readonly) NSUInteger lostUnknownItemCount;
@end

typedef NS_ENUM(NSInteger, TSLaTeXPanelCommitResult) {
	TSLaTeXPanelCommitResultCommitted = 0,
	/// The stored value changed since the replacement was made: make it again and confirm again.
	TSLaTeXPanelCommitResultChanged,
	/// The original could not be kept in the backups: nothing changed.
	TSLaTeXPanelCommitResultBackupFailed,
};

@interface TSLaTeXPanelStore : NSObject

/// The store TeXShop uses: the standard defaults, the catalog inside TeXShop, ~/Library and ~/Library/TeXShop/Backups.
@property (class, readonly, nullable) TSLaTeXPanelStore *sharedStore;
/// For checks: makes the store the shared one.
+ (void)setSharedStore:(nullable TSLaTeXPanelStore *)store;

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults catalog:(TSLaTeXPanelCatalog *)catalog
				   libraryFolder:(NSURL *)libraryFolder backupFolder:(NSURL *)backupFolder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly) TSLaTeXPanelCatalog *catalog;
/// Where Import, Reset All and leaving the read-only state keep the stored value first.
@property (readonly, copy) NSURL *backupFolder;
@property (readonly) TSLaTeXPanelStoredState state;
/// A newer or broken value: nothing is written until Import or Reset All replaces it.
@property (readonly, getter=isReadOnly) BOOL readOnly;
/// The stored value as last read or written (nil for none).
@property (readonly, copy, nullable) id storedValue;

/// Reads the stored value again and, when it is not the one last seen, takes it in: the buttons follow it and
/// TSLaTeXPanelButtonsDidChangeNotification is posted with the origin External. Returns whether it was taken in.
- (BOOL)takeInStoredValue;

#pragma mark Buttons

/// The buttons TeXShop comes with of a group, as shown (the buttons of the user's in its empty places: placedButtonsOfGroup:).
- (NSArray<TSLaTeXPanelButton *> *)buttonsOfGroup:(NSString *)group;
/// A button shown in any group.
- (nullable TSLaTeXPanelButton *)buttonWithIdentifier:(NSString *)identifier;
/// The button of a cell of the panel.
- (nullable TSLaTeXPanelButton *)buttonOfTag:(NSInteger)tag inGroup:(NSString *)group;
/// The marks of a button TeXShop comes with (§3.1), from its stored item (its value in Buttons) without its Chosen.
/// Content changed: the item is not a dictionary, or has
/// anything else (Shapes, Removed, Title, keys this version does not know), even when it shows as TeXShop has it: the
/// dot of the settings, and "changed" for VoiceOver. Choice changed: the item is a dictionary with a Chosen, whatever
/// it names. Both NO for no item, an empty dictionary, a container not of its kind, and a button of the user's (whose mark is the triangle: TSLaTeXPanelIsUserIdentifier).
- (BOOL)isButtonContentChanged:(NSString *)identifier;
- (BOOL)isButtonChoiceChanged:(NSString *)identifier;
/// Whether Reset Button to Default can be used: isButtonContentChanged || isButtonChoiceChanged.
- (BOOL)hasStoredEntryForButton:(NSString *)identifier;
/// Whether the button as shown differs from the one TeXShop comes with.
- (BOOL)isButtonChanged:(NSString *)identifier;
/// Whether the buttons TeXShop comes with of a group can be changed one by one: not read only, and the stored Buttons
/// is a dictionary or absent. A Buttons that is not a dictionary is replaced only by Import or Reset All.
- (BOOL)canChangeGroup:(NSString *)group;
/// The same for the button shown of an identifier: for a button of the user's shown in an empty place,
/// canChangePlacedButtons.
- (BOOL)canChangeButton:(NSString *)identifier;

#pragma mark Empty places (Placed)

/// The buttons of the user's in the empty places of the pages (§2.3 Placed) are kept under the keys of their places
/// (Greek.30). An item is recognized when its key is an empty place of this version and its value a dictionary whose ID
/// is one of the user's; any other item is kept as it is, unread. Every key of Placed occupies its place. A button of
/// the user's is shown once: the items of Placed in the order of their places (the groups in their order, then the
/// tags); an item not shown leaves its place empty and occupied. A
/// Placed that is not a dictionary is not read at all: nothing is shown in the empty places and nothing can be added.
/// buttonWithIdentifier: finds the buttons shown in empty places too, with the group of their page; buttonsOfGroup:
/// and buttonOfTag:inGroup: give only the buttons TeXShop comes with.

/// The buttons shown in the empty places of a page, by tag.
- (NSDictionary<NSNumber *, TSLaTeXPanelButton *> *)placedButtonsOfGroup:(NSString *)group;
- (nullable TSLaTeXPanelButton *)placedButtonOfTag:(NSInteger)tag inGroup:(NSString *)group;
/// Whether the button shown of an identifier is in an empty place, and which.
- (BOOL)isPlacedButton:(NSString *)identifier group:(NSString *_Nullable *_Nullable)group tag:(nullable NSInteger *)tag;
/// Whether a tag of a page is an empty place of this version.
- (BOOL)isEmptyPlace:(NSInteger)tag inGroup:(NSString *)group;
/// Whether Placed has a key for the place, whatever its value.
- (BOOL)isPlaceOccupied:(NSInteger)tag inGroup:(NSString *)group;
/// Whether the buttons in empty places can be changed one by one: not read only, and Placed absent or a dictionary.
@property (readonly) BOOL canChangePlacedButtons;
/// Whether a button can be added in a place: canChangePlacedButtons, an empty place, not occupied.
- (BOOL)canAddButtonAtTag:(NSInteger)tag inGroup:(NSString *)group;
/// Whether a button can be moved (§2.3 the condition of moving): it is shown in an empty place, Placed is sound, and
/// no other recognized item (an item of Placed in an empty place) has its identifier. The same with a place to move it to: an empty place of the same page, not occupied.
- (BOOL)canMoveButton:(NSString *)identifier;
- (BOOL)canMoveButton:(NSString *)identifier toTag:(NSInteger)tag;
/// Whether a button can be deleted (§2.1 the range, §2.3 the conditions): a button of the user's (a UUID) shown, with
/// Placed sound. The buttons TeXShop comes with are never deleted.
- (BOOL)canDeleteButton:(NSString *)identifier;
/// Whether deleting a button of the user's loses nothing written: nothing in any shape of every recognized item of its
/// identifier in Placed, the ones not shown too.
- (BOOL)isBlankToDelete:(NSString *)identifier;

#pragma mark The user's page

/// The title of a page's tab: for the user's page the one given it, else the catalog's.
- (NSString *)titleOfGroup:(NSString *)group language:(nullable NSString *)language;
/// The user's page as it is now, for exporting (nothing in a button left empty).
@property (readonly) TSLaTeXPanelPage *userPage;
/// Puts a page in place of the user's page, or empties it (nil), in one write; `previous`, what undoes it.
- (nullable TSLaTeXPanelStoreWrite *)replaceUserPage:(nullable TSLaTeXPanelPage *)page expecting:(NSDictionary *)expected
											previous:(NSDictionary *_Nullable *_Nullable)previous;
/// What is stored in the places of the user's page, shown or not, and its title: to tell whether the page is still as it was.
@property (readonly, copy) NSDictionary *userPageContents;
/// Whether something is stored in a place of the user's page, shown or not: what replaceUserPage: would delete.
@property (readonly, getter=isUserPageOccupied) BOOL userPageOccupied;
/// Puts back what replaceUserPage: gave as `previous`, only while the page is as `expected` (userPageContents); `previous`,
/// what undoes that.
- (nullable TSLaTeXPanelStoreWrite *)restoreUserPage:(NSDictionary *)stored expecting:(NSDictionary *)expected
											previous:(NSDictionary *_Nullable *_Nullable)previous;
/// Gives the tab a title (empty for the catalog's); the buttons stay as they are.
- (nullable TSLaTeXPanelStoreWrite *)renameUserPage:(NSString *)title;

#pragma mark Changes

/// Chooses the shape a button shows, from the panel: to be called once the shape was inserted in the document (§3.2,
/// the shape is kept as chosen only when it was inserted). Writes nothing when the shape is the one kept already (or
/// shown when none is kept), and nothing when the settings cannot be written (read only, the container of the button
/// not of its kind): NotSaved. Unavailable when the shape is gone or a draft.
- (TSLaTeXPanelChoice)chooseShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier;
/// The shape of a button the panel is to insert, with the stored value taken in first: nil when it is gone or a draft
/// (then nothing is inserted, nor kept as chosen).
- (nullable TSLaTeXPanelShape *)usableShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier;
/// Writes a button as given: its shapes, the shape kept as chosen and, for a button of the user's, its title. Nothing is
/// written when the button is gone, the store is read only, or the button is as stored already.
- (nullable TSLaTeXPanelStoreWrite *)updateButton:(TSLaTeXPanelButton *)button;
/// Changes a button as `change` says, on the button as the stored value read again has it: nil from `change`, or a
/// button that is gone, writes nothing. For changes of the settings that keep to what is stored now.
- (nullable TSLaTeXPanelStoreWrite *)modifyButton:(NSString *)identifier
											using:(TSLaTeXPanelButton *_Nullable (^)(TSLaTeXPanelButton *current))change;
/// Removes a shape from a button, the button's last shape never. When the shape was the one kept as chosen, the
/// same write forgets the choice: the implicit shape (TSLaTeXPanelButton implicitShape) is shown.
- (nullable TSLaTeXPanelStoreWrite *)removeShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier;
/// Removes what the stored value has for a button TeXShop comes with. Nothing is written
/// when the reset would lose unknown items (replacementResettingButton: asks first and keeps the value in the backups).
- (nullable TSLaTeXPanelStoreWrite *)resetButton:(NSString *)identifier;
/// Adds a button of the user's of drafts only (one empty shape, no name) in an empty place not occupied, read again
/// just before it is written; `button` tells the button as shown. Nil, with nothing written, when it cannot be added.
- (nullable TSLaTeXPanelStoreWrite *)addButtonAtTag:(NSInteger)tag inGroup:(NSString *)group
											  button:(TSLaTeXPanelButton *_Nullable *_Nullable)button;
/// Puts a button of the user's (a UUID no recognized item has) in an empty place not occupied.
- (nullable TSLaTeXPanelStoreWrite *)placeButton:(TSLaTeXPanelButton *)button atTag:(NSInteger)tag inGroup:(NSString *)group;
/// Moves a button shown in an empty place to another of the same page: its item, as it is, under the key of the new
/// place. Nothing is written unless canMoveButton:toTag: holds on the stored value read again just before.
- (nullable TSLaTeXPanelStoreWrite *)moveButton:(NSString *)identifier toTag:(NSInteger)tag;
/// Whether two buttons of the user's shown in empty places of the same page can change places (each canMoveButton:).
- (BOOL)canSwapButton:(NSString *)identifier withButton:(NSString *)other;
/// Puts two buttons of the user's of the same page in each other's places, in one write: their items, as they are,
/// under each other's keys. Nothing is written unless canSwapButton:withButton: holds on the stored value read again.
- (nullable TSLaTeXPanelStoreWrite *)swapButton:(NSString *)identifier withButton:(NSString *)other;
/// Deletes a button of the user's (canDeleteButton:): every recognized item of its identifier in Placed, in one write;
/// Placed left empty goes. What is not recognized stays (a key of Placed that is not an empty place with the same ID,
/// say). Nothing is written when unknown items would be lost: replacementDeletingButton: asks first and keeps the value
/// in the backups.
- (nullable TSLaTeXPanelStoreWrite *)deleteButton:(NSString *)identifier;
/// For undo and redo: writes a whole stored value again, when the stored value is still `expected`; the record of
/// completion.plist taken in stays as it is now. Nil for nothing written.
- (nullable TSLaTeXPanelStoreWrite *)restoreValue:(nullable id)value expecting:(nullable id)expected;

#pragma mark Replacing, export

- (TSLaTeXPanelReplacement *)replacementResettingAll;
/// Delete Button as a replacement (isDeletion): nil when it cannot be deleted. With no unknown item lost (needsBackup
/// NO), deleteButton: writes the same without asking.
- (nullable TSLaTeXPanelReplacement *)replacementDeletingButton:(NSString *)identifier;
/// Reset Button to Default as a replacement: nil when it writes nothing (read only, no entry, the button gone). With
/// no unknown item lost, resetButton: writes the same without asking.
- (nullable TSLaTeXPanelReplacement *)replacementResettingButton:(NSString *)identifier;
/// Nil, with the problems, for a file that is not one this version exported.
- (nullable TSLaTeXPanelReplacement *)replacementImporting:(id)fileValue kind:(TSLaTeXPanelFileKind *_Nullable)kind
												 problems:(NSArray<NSString *> *_Nullable *_Nullable)problems;
- (TSLaTeXPanelCommitResult)commitReplacement:(TSLaTeXPanelReplacement *)replacement
								 backupURL:(NSURL *_Nullable *_Nullable)backupURL
									 write:(TSLaTeXPanelStoreWrite *_Nullable *_Nullable)write;
/// What Export writes, as a property list; nil with the problems when it cannot be exported.
- (nullable NSData *)exportedDataWithProblems:(NSArray<NSString *> *_Nullable *_Nullable)problems;
/// The same, with how each problem is put right (NSNumber of TSLaTeXPanelRepair).
- (nullable NSData *)exportedDataWithProblems:(NSArray<NSString *> *_Nullable *_Nullable)problems
									  repairs:(NSArray<NSNumber *> *_Nullable *_Nullable)repairs;

#pragma mark completion.plist

/// Puts the custom buttons of the former layout of the Document page (Custom) in empty places, keeping their places
/// there where those are empty places now, else in the first empty places of the Document page, then of the other
/// pages; and takes in ~/Library/TeXShop/LatexPanel/completion.plist and LaTeXPanelShapes once (when no record is
/// kept): an entry of the custom buttons that is not one TeXShop came with at its place becomes a button of the user's
/// put in an empty place so.
- (TSLaTeXPanelMigrationResult)migrateIfNeeded;

@end

/// Asks for Settings › LaTeX Panel with a group and a button, or an empty place, chosen, from the panel, which knows
/// nothing of Settings: sent as the sender of showLaTeXPanelSettings: along the responder chain (TeXShop's delegate
/// answers it), and told whether the button, place or group could be chosen there.
@interface TSLaTeXPanelSettingsRequest : NSObject
- (instancetype)initWithGroup:(nullable NSString *)group button:(nullable NSString *)button NS_DESIGNATED_INITIALIZER;
/// An empty place of a page (Add Button… of the panel).
- (instancetype)initWithGroup:(NSString *)group emptyTag:(NSInteger)tag;
- (instancetype)init NS_UNAVAILABLE;
@property (readonly, copy, nullable) NSString *group;
@property (readonly, copy, nullable) NSString *button;
/// The empty place asked for; NSNotFound for a button or a group.
@property (readonly) NSInteger emptyTag;
/// Set by whoever answers: whether the pane chose what was asked for.
@property BOOL chosen;
/// Sends the request along the responder chain; whether it was chosen.
- (BOOL)send;
@end

/// What answers a TSLaTeXPanelSettingsRequest.
@protocol TSLaTeXPanelSettingsOpening <NSObject>
- (void)showLaTeXPanelSettings:(TSLaTeXPanelSettingsRequest *)request;
@end

/// The alert TeXShop shows once at launch when the LaTeX Panel's buttons could not be taken in because the stored value
/// could not be kept in the backups (TSLaTeXPanelMigrationResultHeld): the settings are kept as they are, and starting
/// TeXShop again once the folder of the backups is usable tries again.
FOUNDATION_EXPORT NSAlert *TSLaTeXPanelHeldMigrationAlert(NSURL *backupFolder);

NS_ASSUME_NONNULL_END
