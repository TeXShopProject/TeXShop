// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSystemShortcuts.h"
#import "TSShortcutInternal.h"

@implementation TSSystemShortcut
- (instancetype)initWithName:(NSString *)name category:(NSString *)category bindings:(NSArray<TSShortcutBinding *> *)bindings {
    if (!(self = [super init])) return nil;
    _name = [name copy]; _category = [category copy]; _bindings = [bindings copy];
    return self;
}
@end

// Carbon's modifier bits (CopySymbolicHotKeys) and the Globe key, kEventKeyModifierFnMask.
static const UInt32 TSCarbonGlobe = 1 << 17;
static NSEventModifierFlags TSFlagsFromCarbon(UInt32 modifiers) {
    return ((modifiers & cmdKey) ? NSEventModifierFlagCommand : 0) | ((modifiers & shiftKey) ? NSEventModifierFlagShift : 0) |
        ((modifiers & optionKey) ? NSEventModifierFlagOption : 0) | ((modifiers & controlKey) ? NSEventModifierFlagControl : 0);
}
static UInt32 TSCarbonFromFlags(NSUInteger flags) {
    return ((flags & NSEventModifierFlagCommand) ? cmdKey : 0) | ((flags & NSEventModifierFlagShift) ? shiftKey : 0) |
        ((flags & NSEventModifierFlagOption) ? optionKey : 0) | ((flags & NSEventModifierFlagControl) ? controlKey : 0) |
        ((flags & NSEventModifierFlagFunction) ? TSCarbonGlobe : 0);
}
// Keys that are not characters, by virtual key code, as AppKit names them.
static unichar TSFunctionKeyForCode(UInt16 code) {
    static NSDictionary<NSNumber *, NSNumber *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @{@122: @(NSF1FunctionKey), @120: @(NSF2FunctionKey), @99: @(NSF3FunctionKey), @118: @(NSF4FunctionKey),
            @96: @(NSF5FunctionKey), @97: @(NSF6FunctionKey), @98: @(NSF7FunctionKey), @100: @(NSF8FunctionKey),
            @101: @(NSF9FunctionKey), @109: @(NSF10FunctionKey), @103: @(NSF11FunctionKey), @111: @(NSF12FunctionKey),
            @105: @(NSF13FunctionKey), @107: @(NSF14FunctionKey), @113: @(NSF15FunctionKey), @106: @(NSF16FunctionKey),
            @64: @(NSF17FunctionKey), @79: @(NSF18FunctionKey), @80: @(NSF19FunctionKey), @90: @(NSF20FunctionKey),
            @123: @(NSLeftArrowFunctionKey), @124: @(NSRightArrowFunctionKey), @125: @(NSDownArrowFunctionKey),
            @126: @(NSUpArrowFunctionKey), @115: @(NSHomeFunctionKey), @119: @(NSEndFunctionKey),
            @116: @(NSPageUpFunctionKey), @121: @(NSPageDownFunctionKey), @117: @(NSDeleteFunctionKey),
            @114: @(NSHelpFunctionKey), @36: @('\r'), @76: @(0x03), @48: @('\t'), @51: @(0x08), @53: @(0x1b)};
    });
    return [keys[@(code)] unsignedShortValue];
}

NSArray<TSShortcutBinding *> *TSSystemShortcutBindings(UInt16 code, UInt32 carbonModifiers, CFDataRef layout, UInt32 keyboardType) {
    if (code >= 128) return @[];
    NSEventModifierFlags flags = TSFlagsFromCarbon(carbonModifiers);
    unichar function = TSFunctionKeyForCode(code);
    if (function) {
        // The Globe key comes with these keys by themselves; it changes nothing.
        NSString *key = [NSString stringWithCharacters:&function length:1];
        return @[TSBinding(key, flags)];
    }
    // A character key with the Globe key is a key TeXShop's commands never have (TSGlobeRecordingRefusal).
    if (carbonModifiers & TSCarbonGlobe) return @[];
    // As the recorder reads the key pressed (TSEventBindings), so that ⇧⌘/ is also ⌘? on a US layout.
    NSString *characters = TSRestorationCharacters(layout, code, flags, keyboardType);
    NSString *ignoring = TSRestorationCharacters(layout, code, flags & NSEventModifierFlagShift, keyboardType);
    NSString *plain = TSRestorationCharacters(layout, code, 0, keyboardType);
    if (!ignoring.length) return @[];
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0
        windowNumber:0 context:nil characters:characters charactersIgnoringModifiers:ignoring isARepeat:NO keyCode:code];
    return TSEventBindings(event, plain);
}

NSArray<TSShortcutBinding *> *TSSystemShortcutCharacterBindings(NSString *character, UInt32 carbonModifiers, CFDataRef layout, UInt32 keyboardType) {
    NSMutableOrderedSet<TSShortcutBinding *> *bindings = [NSMutableOrderedSet orderedSet];
    if (character.length != 1 || !layout) return @[];
    const NSEventModifierFlags shift = NSEventModifierFlagShift, option = NSEventModifierFlagOption;
    for (UInt16 code = 0; code < 128; code++) {
        if (TSFunctionKeyForCode(code)) continue;
        // A key that types a control character by itself is left out, though one of them types / with Shift on a
        // US layout: its spellings, such as ⌘/ without Shift, would take keys of other commands. A dead key, or one
        // that types a character outside the BMP, still counts by what it types with Shift or Option.
        NSString *plain = TSRestorationCharacters(layout, code, 0, keyboardType);
        unichar first = plain.length == 1 ? [plain characterAtIndex:0] : 0x20;
        if (first < 0x20 || first == 0x7f) continue;
        // The key is pressed with the shortcut's modifiers and those the character needs on this layout: a set of
        // modifiers counts only when no smaller one types the character on the same key.
        NSMutableArray<NSNumber *> *typing = [NSMutableArray array];
        for (NSNumber *needed in @[@0, @(shift), @(option), @(shift | option)]) {
            NSEventModifierFlags flags = needed.unsignedIntegerValue;
            BOOL smaller = NO;
            for (NSNumber *found in typing) if ((found.unsignedIntegerValue & flags) == found.unsignedIntegerValue) smaller = YES;
            if (smaller || ![TSRestorationCharacters(layout, code, flags, keyboardType) isEqual:character]) continue;
            [typing addObject:needed];
            [bindings addObjectsFromArray:TSSystemShortcutBindings(code, carbonModifiers | TSCarbonFromFlags(flags), layout, keyboardType)];
        }
    }
    return bindings.array;
}

// Two shortcuts of macOS are matched by AppKit in the application, as keys of its own: Show Help menu (⇧⌘/ by
// default) and Move focus to next window (⌘` by default). AppKit matches them by the character of their key, on any
// key that types it, with the modifiers it needs on the layout (/ on a US layout and ⇧7 on a German one; @ given to
// Move focus to next window is ⇧2 on a US layout and ⌥L on a German one), and not by the key's place on the
// keyboard. macOS takes its other shortcuts by the key's place.
static NSSet<NSNumber *> *TSCharacterShortcuts(void) { return [NSSet setWithObjects:@27, @98, nil]; }
// The character System Settings saves with the key (its first parameter), or for the default key, the character
// of that key on a US layout, where System Settings' tables place it. nil for a key without a character.
static NSString *TSShortcutCharacter(NSNumber *number, UInt16 code, NSDictionary *saved) {
    id value = saved[number.stringValue];
    NSDictionary *entry = [value isKindOfClass:NSDictionary.class] ? value : nil;
    NSArray *parameters = entry[@"value"][@"parameters"];
    if ([entry[@"enabled"] boolValue] && [parameters isKindOfClass:NSArray.class] && parameters.count >= 3 &&
        [parameters[1] isKindOfClass:NSNumber.class] && [parameters[1] unsignedShortValue] == code) {
        if (![parameters[0] isKindOfClass:NSNumber.class]) return nil;
        unichar c = [parameters[0] unsignedShortValue];
        return c > 0x20 && c < 0x7f ? [NSString stringWithCharacters:&c length:1].lowercaseString : nil;
    }
    NSArray *list = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)@{(__bridge NSString *)kTISPropertyInputSourceID: @"com.apple.keylayout.US"}, true));
    CFDataRef us = list.count ? TISGetInputSourceProperty((__bridge TISInputSourceRef)list.firstObject, kTISPropertyUnicodeKeyLayoutData) : NULL;
    NSString *character = TSRestorationCharacters(us, code, 0, LMGetKbdType());
    return character.length == 1 && [character characterAtIndex:0] > 0x20 && [character characterAtIndex:0] < 0x7f ? character : nil;
}

// System Settings' tables: an item has its number (sybmolichotkey, as the tables spell it), its English name and
// default key; Mission Control's desktops come from a table of their own.
static void TSVisitTable(id node, NSString *category, void (^visit)(NSDictionary *, NSString *)) {
    if ([node isKindOfClass:NSArray.class]) { for (id child in node) TSVisitTable(child, category, visit); return; }
    if (![node isKindOfClass:NSDictionary.class]) return;
    NSDictionary *item = node;
    NSString *(^plain)(id) = ^NSString *(id name) {
        return [name isKindOfClass:NSString.class] ? [name stringByReplacingOccurrencesOfString:@"DO_NOT_LOCALIZE: " withString:@""] : nil;
    };
    if (item[@"sybmolichotkey"]) visit(item, category);
    // A group at the top names the category; its subgroups keep it.
    NSString *inner = category ?: plain(item[@"name"]);
    for (NSString *children in @[@"elements", @"children", @"items"]) if (item[children]) TSVisitTable(item[children], inner, visit);
}
NSDictionary<NSNumber *, NSArray<NSString *> *> *TSSystemShortcutNamesInTables(NSArray *tables) {
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (NSDictionary *table in tables) {
        NSString *group = table[@"category"];
        TSVisitTable(table[@"items"], group, ^(NSDictionary *item, NSString *category) {
            NSString *name = [item[@"name"] stringByReplacingOccurrencesOfString:@"DO_NOT_LOCALIZE: " withString:@""];
            if (!name.length) return;
            for (NSString *field in @[@"sybmolichotkey", @"slow_sybmolichotkey", @"prefs_sybmolichotkey"]) {
                NSNumber *number = [item[field] isKindOfClass:NSNumber.class] ? item[field] : nil;
                if (number != nil && !names[number]) names[number] = @[name, category ?: @""];
            }
        });
    }
    return names;
}
NSNumber *TSSystemShortcutNumber(UInt16 code, UInt32 carbonModifiers, NSDictionary *saved, NSArray *tables) {
    UInt32 wanted = carbonModifiers & (cmdKey | shiftKey | optionKey | controlKey | TSCarbonGlobe);
    // A saved key decides for its number: one turned off or moved is not the one that has the key.
    for (NSString *number in saved) {
        NSDictionary *entry = [saved[number] isKindOfClass:NSDictionary.class] ? saved[number] : nil;
        NSArray *parameters = entry[@"value"][@"parameters"];
        if (![entry[@"enabled"] boolValue] || ![parameters isKindOfClass:NSArray.class] || parameters.count < 3) continue;
        if ([parameters[1] unsignedShortValue] == code && TSCarbonFromFlags([parameters[2] unsignedIntegerValue]) == wanted) return @(number.integerValue);
    }
    __block NSNumber *found = nil;
    for (NSDictionary *table in tables)
        TSVisitTable(table[@"items"], nil, ^(NSDictionary *item, NSString *category) {
            NSNumber *number = item[@"sybmolichotkey"];
            if (found || saved[number.stringValue] || [item[@"enabled"] isEqual:@NO]) return;
            if ([item[@"key"] unsignedShortValue] == code && TSCarbonFromFlags([item[@"modifier"] unsignedIntegerValue]) == wanted) found = number;
        });
    return found;
}

static NSString * const TSKeyboardSettingsResources = @"/System/Library/ExtensionKit/Extensions/KeyboardSettings.appex/Contents/Resources";
// The tables of System Settings, and their names in the language of TeXShop's interface. Not an API of macOS:
// when they are missing or changed, the shortcuts have no names.
static NSArray *TSKeyboardSettingsTables(void) {
    static NSArray *tables;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *found = [NSMutableArray array];
        id general = [NSArray arrayWithContentsOfFile:[TSKeyboardSettingsResources stringByAppendingPathComponent:@"en.lproj/DefaultShortcutsTable.xml"]];
        if (general) [found addObject:@{@"items": general}];
        id spaces = [NSArray arrayWithContentsOfFile:[TSKeyboardSettingsResources stringByAppendingPathComponent:@"DefaultSpacesShortcuts.xml"]];
        if (spaces) [found addObject:@{@"items": spaces, @"category": @"Expose and Spaces"}];
        tables = found;
    });
    return tables;
}
static NSString *TSLocalizedSystemName(NSString *english) {
    static NSDictionary *strings;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *all = [NSDictionary dictionaryWithContentsOfFile:[TSKeyboardSettingsResources stringByAppendingPathComponent:@"DefaultShortcutsTable.loctable"]];
        NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
        NSDictionary *names = @{@"Base": @"en", @"pt": @"pt_BR", @"pt-PT": @"pt_PT"};
        strings = all[names[language] ?: language] ?: all[@"en"];
    });
    NSString *name = strings[english];
    return [name isKindOfClass:NSString.class] ? name : nil;
}
NSArray<NSDictionary *> *TSSystemShortcutEntriesFrom(NSArray *hotKeys, NSDictionary *saved, NSArray *tables, NSString *(^localize)(NSString *)) {
    NSDictionary *names = TSSystemShortcutNamesInTables(tables);
    NSMutableArray *entries = [NSMutableArray array];
    // With System Settings' tables at hand, a shortcut they do not name is one System Settings does not show and
    // that could not be told; without them, every shortcut counts, without a name.
    BOOL named = names.count > 0;
    for (NSDictionary *hotKey in hotKeys) {
        if (![hotKey isKindOfClass:NSDictionary.class] || ![hotKey[(__bridge NSString *)kHISymbolicHotKeyEnabled] boolValue]) continue;
        UInt16 code = [hotKey[(__bridge NSString *)kHISymbolicHotKeyCode] unsignedShortValue];
        UInt32 modifiers = [hotKey[(__bridge NSString *)kHISymbolicHotKeyModifiers] unsignedIntValue];
        if (code >= 128) continue;
        NSNumber *number = TSSystemShortcutNumber(code, modifiers, saved, tables);
        NSArray<NSString *> *english = names[number ?: @(-1)];
        if (named && !english) continue;
        // Window management (Minimize, Fill, tiles) works on the window in front as the application's own Window
        // menu does, ⌘M being the key of both: it takes no key from TeXShop.
        if ([english[1] isEqual:@"Windows"]) continue;
        NSMutableDictionary *entry = [@{@"code": @(code), @"modifiers": @(modifiers)} mutableCopy];
        if (english) {
            entry[@"name"] = localize(english[0]);
            if (english[1].length) entry[@"category"] = localize(english[1]);
        }
        if (number != nil && [TSCharacterShortcuts() containsObject:number]) {
            NSString *character = TSShortcutCharacter(number, code, saved);
            if (character.length) entry[@"character"] = character;
        }
        [entries addObject:entry];
    }
    return entries;
}
NSArray<NSDictionary *> *TSSystemShortcutEntries(void) {
    CFArrayRef hotKeys = NULL;
    if (CopySymbolicHotKeys(&hotKeys) != noErr || !hotKeys) return @[];
    NSArray *list = CFBridgingRelease(hotKeys);
    CFPreferencesAppSynchronize(CFSTR("com.apple.symbolichotkeys"));
    NSDictionary *saved = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("AppleSymbolicHotKeys"), CFSTR("com.apple.symbolichotkeys")));
    if (![saved isKindOfClass:NSDictionary.class]) saved = @{};
    return TSSystemShortcutEntriesFrom(list, saved, TSKeyboardSettingsTables(), ^NSString *(NSString *english) { return TSLocalizedSystemName(english); });
}

@interface TSSystemShortcuts ()
@property (nonatomic, copy) NSArray<NSDictionary *> *entries;
@property (nonatomic, copy) NSArray<TSSystemShortcut *> *shortcuts;
// The keyboard layout the keys were read on: another layout reads them again (+current).
@property (nonatomic, copy) NSString *layout;
@end
static NSArray<NSDictionary *> * (^TSSystemEntriesProvider)(void);
static void (^TSSystemLayoutProvider)(NSString **, CFDataRef *, UInt32 *);
static BOOL TSReadsSystemShortcuts;
static TSSystemShortcuts *TSCurrentSystemShortcuts;
@implementation TSSystemShortcuts
+ (instancetype)current {
    NSString *layout = nil; CFDataRef data = NULL; UInt32 type = 0;
    [self currentLayout:&layout data:&data type:&type];
    // The same shortcuts of macOS are other keys of TeXShop on another keyboard layout.
    if (!TSCurrentSystemShortcuts) [self reload];
    else if (![TSCurrentSystemShortcuts.layout isEqual:layout]) TSCurrentSystemShortcuts = [self shortcutsFromEntries:TSCurrentSystemShortcuts.entries];
    return TSCurrentSystemShortcuts;
}
+ (void)setLayoutProvider:(void (^)(NSString **, CFDataRef *, UInt32 *))provider { TSSystemLayoutProvider = [provider copy]; }
+ (void)currentLayout:(NSString **)layout data:(CFDataRef *)data type:(UInt32 *)type {
    if (TSSystemLayoutProvider) { TSSystemLayoutProvider(layout, data, type); return; }
    *layout = TSKeyboardLayoutID();
    TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
    // The layout data lives as long as the input sources do; the source itself is let go here.
    *data = source ? TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) : NULL;
    *type = LMGetKbdType();
    if (source) CFRelease(source);
}
+ (TSSystemShortcuts *)shortcutsFromEntries:(NSArray<NSDictionary *> *)entries {
    NSString *layout = nil; CFDataRef data = NULL; UInt32 type = 0;
    [self currentLayout:&layout data:&data type:&type];
    NSMutableArray *shortcuts = [NSMutableArray array];
    for (NSDictionary *entry in entries) {
        UInt32 modifiers = [entry[@"modifiers"] unsignedIntValue];
        NSString *character = [entry[@"character"] isKindOfClass:NSString.class] ? entry[@"character"] : nil;
        NSArray *bindings = character.length && !(modifiers & TSCarbonGlobe) ? TSSystemShortcutCharacterBindings(character, modifiers, data, type)
            : TSSystemShortcutBindings([entry[@"code"] unsignedShortValue], modifiers, data, type);
        if (bindings.count) [shortcuts addObject:[[TSSystemShortcut alloc] initWithName:entry[@"name"] category:entry[@"category"] bindings:bindings]];
    }
    TSSystemShortcuts *made = [TSSystemShortcuts new];
    made.entries = entries; made.shortcuts = shortcuts; made.layout = layout ?: @"";
    return made;
}
+ (void)useSystemShortcuts { TSReadsSystemShortcuts = YES; [self reload]; }
+ (void)setEntriesProvider:(NSArray<NSDictionary *> * (^)(void))provider {
    TSSystemEntriesProvider = [provider copy];
    [self reload];
}
+ (BOOL)reload {
    NSArray *entries = TSSystemEntriesProvider ? TSSystemEntriesProvider() : TSReadsSystemShortcuts ? TSSystemShortcutEntries() : @[];
    TSSystemShortcuts *previous = TSCurrentSystemShortcuts, *current = [self shortcutsFromEntries:entries];
    TSCurrentSystemShortcuts = current;
    // A change of the shortcuts of macOS, or of the keys they are on this keyboard layout.
    return ![previous.entries isEqual:entries] || ![previous.layout isEqual:current.layout];
}
- (TSSystemShortcut *)shortcutForKey:(NSString *)key modifiers:(NSEventModifierFlags)flags {
    if (!key.length) return nil;
    TSShortcutBinding *binding = TSBinding(key, flags);
    for (TSSystemShortcut *shortcut in self.shortcuts) if ([shortcut.bindings containsObject:binding]) return shortcut;
    return nil;
}
@end
