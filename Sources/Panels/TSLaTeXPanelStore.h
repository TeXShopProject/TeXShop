// SPDX-License-Identifier: GPL-2.0-or-later
// The user's LaTeX Panel buttons: what differs from the catalog, kept in the defaults under LaTeXPanelButtons, and the
// buttons the catalog and those differences make together. The store keeps the stored value as it read it and
// writes back only what it knows, so that what a newer version wrote stays. Every write happens on the main thread,
// reads the stored value again first, and when that value is not the one last seen takes it in (a change from
// outside) before it decides what to write. completion.plist of the former versions is taken in once, at launch.
#import <Foundation/Foundation.h>
#import "TSLaTeXPanelButton.h"
#import "TSLaTeXPanelCatalog.h"

NS_ASSUME_NONNULL_BEGIN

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
/// Custom[3].Shapes (u:…); none for a sound value of this version.
/// How a place that cannot be exported is put right, losing the fewest changes: the first of these that does.
typedef NS_ENUM(NSInteger, TSLaTeXPanelRepair) {
	/// Reset Button to Default: something a button TeXShop has shows (the twelve custom ones too).
	TSLaTeXPanelRepairResetButton,
	/// Delete the shape (all its entries of the same ID): a duplicate the button does not show, in a button with
	/// another shape.
	TSLaTeXPanelRepairDeleteShape,
	/// Delete the button (all its entries of the same ID): a custom button added, or a duplicate in a custom button.
	TSLaTeXPanelRepairDeleteButton,
	/// Delete custom buttons until there are no more than 30, or Reset All to Defaults.
	TSLaTeXPanelRepairDeleteToLimit,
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
/// The button Reset Button to Default sets back; nil when the buttons are replaced at once.
@property (readonly, copy, nullable) NSString *buttonIdentifier;
/// The stored value when the replacement was made (nil for none), and its state.
@property (readonly, copy, nullable) id originalValue;
@property (readonly) TSLaTeXPanelStoredState originalState;
/// What is written.
@property (readonly, copy) NSDictionary<NSString *, id> *candidate;
/// Whether the replacement leaves the read-only state (cannot be undone).
@property (readonly, getter=isRecovery) BOOL recovery;
/// Whether the original value goes to the backups first: there is one; for Reset Button, it loses unknown items.
@property (readonly) BOOL needsBackup;
/// For the confirmation: buttons that change, buttons changed now whose changes go, unknown items that go. For Reset
/// Button, the unknown items are those of the button and the elements its shapes of the user's have and do not show
/// (each element counts once, with what it holds).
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

/// The buttons of a group as shown; for the custom buttons, the first 30 that can be shown.
- (NSArray<TSLaTeXPanelButton *> *)buttonsOfGroup:(NSString *)group;
/// A button shown in any group.
- (nullable TSLaTeXPanelButton *)buttonWithIdentifier:(NSString *)identifier;
/// The button of a cell of the panel.
- (nullable TSLaTeXPanelButton *)buttonOfTag:(NSInteger)tag inGroup:(NSString *)group;
/// Whether the stored value has an entry for the button (Reset Button can be used), and whether the button as shown
/// differs from the one TeXShop comes with.
- (BOOL)hasStoredEntryForButton:(NSString *)identifier;
- (BOOL)isButtonChanged:(NSString *)identifier;
/// The custom buttons that can be shown, those past the first 30 included.
@property (readonly) NSUInteger displayableCustomButtonCount;
/// Whether a custom button can be added or duplicated: writable, and fewer than 30 custom buttons.
@property (readonly) BOOL canAddCustomButton;
/// Whether the buttons of a group can be changed one by one: not read only, and the stored Buttons (for the custom
/// group, Custom) is of its kind or absent. A Buttons that is not a dictionary, or a Custom that is not an array,
/// is replaced only by Import or Reset All.
- (BOOL)canChangeGroup:(NSString *)group;
/// The same for the group of a button.
- (BOOL)canChangeButton:(NSString *)identifier;

#pragma mark Changes

/// Chooses the shape a button shows, from the panel.
- (TSLaTeXPanelChoice)chooseShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier;
/// Writes a button as given: its shapes, the shape kept as chosen and, for a custom button, its title. Nothing is
/// written when the button is gone, the store is read only, or the button is as stored already.
- (nullable TSLaTeXPanelStoreWrite *)updateButton:(TSLaTeXPanelButton *)button;
/// Changes a button as `change` says, on the button as the stored value read again has it: nil from `change`, or a
/// button that is gone, writes nothing. For changes of the settings that keep to what is stored now.
- (nullable TSLaTeXPanelStoreWrite *)modifyButton:(NSString *)identifier
											using:(TSLaTeXPanelButton *_Nullable (^)(TSLaTeXPanelButton *current))change;
/// Puts a copy of a custom button (TSLaTeXPanelButton duplicateButton) right after it. Nothing is written when 30
/// custom buttons can be shown already (canAddCustomButton) or the button is not shown; `copy` tells the new button.
/// A button TeXShop came with whose shapes are all drafts gives the copy its title as the copy's name.
- (nullable TSLaTeXPanelStoreWrite *)duplicateCustomButton:(NSString *)identifier
												   copy:(TSLaTeXPanelButton *_Nullable *_Nullable)copy;
/// Removes a shape from a button, the button's last shape never. When the shape was the one kept as chosen, the
/// same write forgets the choice: the first usable shape in the present order is shown.
- (nullable TSLaTeXPanelStoreWrite *)removeShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier;
/// Writes the custom buttons shown (at most 30): added, removed and moved ones. The buttons not shown stay where
/// they are in the stored list.
- (nullable TSLaTeXPanelStoreWrite *)setCustomButtons:(NSArray<TSLaTeXPanelButton *> *)buttons;
/// Removes what the stored value has for a button TeXShop comes with; a custom one keeps its place. Nothing is written
/// when the reset would lose unknown items (replacementResettingButton: asks first and keeps the value in the backups).
- (nullable TSLaTeXPanelStoreWrite *)resetButton:(NSString *)identifier;
/// For undo and redo: writes a whole stored value again, when the stored value is still `expected`; the record of
/// completion.plist taken in stays as it is now. Nil for nothing written.
- (nullable TSLaTeXPanelStoreWrite *)restoreValue:(nullable id)value expecting:(nullable id)expected;

#pragma mark Replacing, export

- (TSLaTeXPanelReplacement *)replacementResettingAll;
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

/// Takes in ~/Library/TeXShop/LatexPanel/completion.plist and LaTeXPanelShapes once (when no record is kept).
- (TSLaTeXPanelMigrationResult)migrateIfNeeded;

@end

/// Asks for Settings › LaTeX Panel with a group and a button chosen, from the panel, which knows nothing of Settings:
/// sent as the sender of showLaTeXPanelSettings: along the responder chain (TeXShop's delegate answers it), and told
/// whether the button or group could be chosen there.
@interface TSLaTeXPanelSettingsRequest : NSObject
- (instancetype)initWithGroup:(nullable NSString *)group button:(nullable NSString *)button NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (readonly, copy, nullable) NSString *group;
@property (readonly, copy, nullable) NSString *button;
/// Set by whoever answers: whether the pane chose what was asked for.
@property BOOL chosen;
/// Sends the request along the responder chain; whether it was chosen.
- (BOOL)send;
@end

/// What answers a TSLaTeXPanelSettingsRequest.
@protocol TSLaTeXPanelSettingsOpening <NSObject>
- (void)showLaTeXPanelSettings:(TSLaTeXPanelSettingsRequest *)request;
@end

NS_ASSUME_NONNULL_END
