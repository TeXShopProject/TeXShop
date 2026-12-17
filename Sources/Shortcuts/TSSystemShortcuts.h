// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSKeyboardShortcuts.h"
#import <Carbon/Carbon.h>
NS_ASSUME_NONNULL_BEGIN

/// A shortcut of macOS (System Settings › Keyboard › Keyboard Shortcuts) that is turned on. macOS takes its key
/// before any application, so a TeXShop command with the same key never gets it.
@interface TSSystemShortcut : NSObject
/// The item and its group as System Settings names them in the language of TeXShop's interface; nil when unknown.
@property (nonatomic, copy, nullable, readonly) NSString *name;
@property (nonatomic, copy, nullable, readonly) NSString *category;
/// The key as menu items give it (TSBinding), in every spelling the current keyboard layout allows.
@property (nonatomic, copy, readonly) NSArray<TSShortcutBinding *> *bindings;
- (instancetype)initWithName:(nullable NSString *)name category:(nullable NSString *)category bindings:(NSArray<TSShortcutBinding *> *)bindings;
@end

/// The turned-on shortcuts of macOS. Until -useSystemShortcuts is called (at launch), there are none, so that
/// tests never depend on the Mac they run on; a test gives its own list with +setEntriesProvider:.
@interface TSSystemShortcuts : NSObject
+ (instancetype)current;
/// Reads the shortcuts of macOS from now on.
+ (void)useSystemShortcuts;
/// Entries as +systemEntries makes them: @{@"code": virtual key code, @"modifiers": Carbon modifiers,
/// @"name"/@"category": optional, @"character": for Show Help menu and Move focus to next window, the character of
/// their key}. nil goes back to the default.
+ (void)setEntriesProvider:(NSArray<NSDictionary *> * (^ _Nullable)(void))provider;
/// The keyboard layout whose keys the shortcuts are on: its identifier, key layout data and keyboard type. nil goes
/// back to the current input source (for tests).
+ (void)setLayoutProvider:(void (^ _Nullable)(NSString * _Nullable * _Nonnull, CFDataRef _Nullable * _Nonnull, UInt32 * _Nonnull))provider;
/// Reads the shortcuts again; YES when they, or the keyboard layout they were read on, differ from those before.
+ (BOOL)reload;
/// The shortcut of macOS that a menu item with this key would never get; nil when none.
- (nullable TSSystemShortcut *)shortcutForKey:(NSString *)key modifiers:(NSEventModifierFlags)flags;
@end

/// The turned-on shortcuts of macOS with a key (CopySymbolicHotKeys), named after System Settings when it tells.
FOUNDATION_EXPORT NSArray<NSDictionary *> *TSSystemShortcutEntries(void);
/// The same from CopySymbolicHotKeys' list, the saved keys (com.apple.symbolichotkeys' AppleSymbolicHotKeys), System
/// Settings' tables (@{@"items": the table, @"category": for a table with no groups}) and its translations.
FOUNDATION_EXPORT NSArray<NSDictionary *> *TSSystemShortcutEntriesFrom(NSArray *hotKeys, NSDictionary *saved, NSArray *tables, NSString * _Nullable (^localize)(NSString *));
/// The bindings of a key of macOS: its virtual key code and Carbon modifiers on a keyboard layout. A character key
/// with the Globe key (fn) is a key no TeXShop command has: none.
FOUNDATION_EXPORT NSArray<TSShortcutBinding *> *TSSystemShortcutBindings(UInt16 code, UInt32 carbonModifiers, CFDataRef _Nullable layout, UInt32 keyboardType);
/// The bindings of Show Help menu and Move focus to next window, which AppKit matches by the character of their key and
/// not by the key's place: the keys that type the character on a keyboard layout, alone or with Shift or Option, with
/// the shortcut's Carbon modifiers and those the character needs.
FOUNDATION_EXPORT NSArray<TSShortcutBinding *> *TSSystemShortcutCharacterBindings(NSString *character, UInt32 carbonModifiers, CFDataRef _Nullable layout, UInt32 keyboardType);
/// System Settings' names: each symbolic hot key number with its name and group (English), from its tables.
FOUNDATION_EXPORT NSDictionary<NSNumber *, NSArray<NSString *> *> *TSSystemShortcutNamesInTables(NSArray *tables);
/// The number of the shortcut that has this key now: the saved key (com.apple.symbolichotkeys) or else the default.
FOUNDATION_EXPORT NSNumber * _Nullable TSSystemShortcutNumber(UInt16 code, UInt32 carbonModifiers, NSDictionary * _Nullable saved, NSArray *tables);

NS_ASSUME_NONNULL_END
