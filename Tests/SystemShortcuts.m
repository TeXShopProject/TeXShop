// Runs against production code with in-memory preferences and no visible windows: shortcuts of macOS that take a
// TeXShop command's key (TSSystemShortcuts), as read and as the menu and Settings › Keyboard follow them.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "TSKeyboardShortcuts.m"
#pragma clang diagnostic pop
#import "TestAppKitIsolation.h"
static int failures;
#define CHECK(cond, name) do { if (!(cond)) { fprintf(stderr, "FAIL: %s\n", name); failures++; } } while (0)
@interface SystemMemoryDefaults : NSObject
@property NSMutableDictionary *values;
@end
@interface SplitTarget : NSObject
@property NSInteger vertical;
@end
@implementation SplitTarget
- (void)verticalAction:(id)sender { self.vertical++; }
- (void)horizontalAction:(id)sender {}
@end
@implementation SystemMemoryDefaults
- (instancetype)init { if ((self = [super init])) _values = [NSMutableDictionary dictionary]; return self; }
- (id)objectForKey:(NSString *)key { return self.values[key]; }
- (void)setObject:(id)value forKey:(NSString *)key { self.values[key] = value; }
- (void)removeObjectForKey:(NSString *)key { [self.values removeObjectForKey:key]; }
@end
static CFDataRef Layout(NSString *identifier) {
    NSArray *list = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)@{(__bridge NSString *)kTISPropertyInputSourceID: identifier}, true));
    return list.count ? TISGetInputSourceProperty((__bridge TISInputSourceRef)list.firstObject, kTISPropertyUnicodeKeyLayoutData) : NULL;
}
static UInt32 KeyboardType(PhysicalKeyboardLayoutType wanted) {
    for (UInt32 type = 0; type < 256; type++) if (KBGetLayoutType((SInt16)type) == wanted) return type;
    return 0;
}
static NSMenuItem *Item(NSString *ident, NSString *key, NSEventModifierFlags flags) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:ident action:NSSelectorFromString([ident stringByAppendingString:@"Action:"]) keyEquivalent:@""];
    item.identifier = [NSString stringWithFormat:@"TSShortcut.%@:.0", ident]; item.keyEquivalentModifierMask = flags; item.keyEquivalent = key;
    return item;
}
static TSShortcutCommand *Command(TSShortcutStore *store, NSString *name) {
    for (TSShortcutCommand *command in store.commands) if ([command.item.title isEqual:name]) return command;
    return nil;
}
int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
    const NSEventModifierFlags ctrl = NSEventModifierFlagControl, cmd = NSEventModifierFlagCommand, shift = NSEventModifierFlagShift;
    CFDataRef us = Layout(@"com.apple.keylayout.US");
    UInt32 ansi = KeyboardType(kKeyboardANSI), jis = KeyboardType(kKeyboardJIS);
    CHECK(us != NULL, "The US layout is at hand");

    // Keys of macOS as menu items give them.
    CHECK([TSSystemShortcutBindings(19, controlKey, us, ansi) containsObject:TSBinding(@"2", ctrl)], "Control-2 of macOS is the key ⌃2 of a menu item");
    CHECK(![TSSystemShortcutBindings(19, controlKey, us, ansi) containsObject:TSBinding(@"2", cmd)], "Control is not Command");
    CHECK([TSSystemShortcutBindings(44, cmdKey | shiftKey, us, ansi) containsObject:TSBinding(@"?", cmd)], "Shift-Command-/ is also ⌘? on a US layout");
    CHECK([TSSystemShortcutBindings(19, cmdKey | shiftKey, us, ansi) containsObject:TSBinding(@"@", cmd)], "Shift-Command-2 is ⌘@ on a US keyboard");
    CHECK([TSSystemShortcutBindings(19, cmdKey | shiftKey, us, jis) containsObject:TSBinding(@"\"", cmd)], "Shift-Command-2 is ⌘\" on a JIS keyboard");
    unichar f1 = NSF1FunctionKey, left = NSLeftArrowFunctionKey;
    CHECK([TSSystemShortcutBindings(122, controlKey, us, ansi) containsObject:TSBinding([NSString stringWithCharacters:&f1 length:1], ctrl)], "Control-F1 is a function key");
    CHECK([TSSystemShortcutBindings(123, controlKey | (1 << 17), us, ansi) containsObject:TSBinding([NSString stringWithCharacters:&left length:1], ctrl)], "The Globe key of an arrow changes nothing");
    CHECK(TSSystemShortcutBindings(8, controlKey | (1 << 17), us, ansi).count == 0, "A character key with the Globe key takes no key of TeXShop");
    CHECK(TSSystemShortcutBindings(65535, controlKey, us, ansi).count == 0, "A shortcut without a key takes none");

    // System Settings' tables and the saved keys name a shortcut; window management and unnamed ones do not count.
    NSArray *tables = @[@{@"items": @[@{@"name": @"DO_NOT_LOCALIZE: Expose and Spaces", @"elements": @[
            @{@"name": @"DO_NOT_LOCALIZE: Move to next space", @"key": @124, @"modifier": @262144, @"sybmolichotkey": @81}]},
        @{@"name": @"DO_NOT_LOCALIZE: Windows", @"elements": @[@{@"name": @"DO_NOT_LOCALIZE: General", @"elements": @[
            @{@"name": @"DO_NOT_LOCALIZE: Minimize", @"key": @46, @"modifier": @1048576, @"sybmolichotkey": @233}]}]}]},
        @{@"items": @[@{@"name": @"DO_NOT_LOCALIZE: Switch to Space 2", @"key": @19, @"modifier": @262144, @"sybmolichotkey": @119},
                      @{@"name": @"DO_NOT_LOCALIZE: Switch to Space 3", @"key": @20, @"modifier": @262144, @"sybmolichotkey": @120}],
          @"category": @"Expose and Spaces"}];
    NSDictionary *saved = @{@"120": @{@"enabled": @YES, @"value": @{@"parameters": @[@65535, @21, @262144]}}};
    CHECK([TSSystemShortcutNumber(19, controlKey, saved, tables) isEqual:@119], "A default key names its shortcut");
    CHECK(TSSystemShortcutNumber(20, controlKey, saved, tables) == nil, "A shortcut given another key no longer has its default");
    CHECK([TSSystemShortcutNumber(21, controlKey, saved, tables) isEqual:@120], "A saved key names its shortcut");
    NSString *(^localize)(NSString *) = ^NSString *(NSString *english) {
        return @{@"Switch to Space 2": @"デスクトップ2へ切り替え", @"Expose and Spaces": @"Mission Control", @"Minimize": @"しまう"}[english];
    };
    NSDictionary *(^hot)(UInt16, UInt32, BOOL) = ^NSDictionary *(UInt16 code, UInt32 modifiers, BOOL enabled) {
        return @{(__bridge NSString *)kHISymbolicHotKeyCode: @(code), (__bridge NSString *)kHISymbolicHotKeyModifiers: @(modifiers), (__bridge NSString *)kHISymbolicHotKeyEnabled: @(enabled)};
    };
    NSArray *entries = TSSystemShortcutEntriesFrom(@[hot(19, controlKey, YES), hot(46, cmdKey, YES), hot(3, cmdKey | shiftKey, YES), hot(21, controlKey, NO), hot(65535, 0, YES)], saved, tables, localize);
    CHECK(entries.count == 1, "Only turned-on shortcuts that System Settings names count, and not window management");
    CHECK([entries.firstObject[@"name"] isEqual:@"デスクトップ2へ切り替え"] && [entries.firstObject[@"category"] isEqual:@"Mission Control"], "A shortcut has the name and group System Settings shows");
    NSArray *unnamed = TSSystemShortcutEntriesFrom(@[hot(3, cmdKey | shiftKey, YES)], @{}, @[], localize);
    CHECK(unnamed.count == 1 && unnamed.firstObject[@"name"] == nil, "Without System Settings' tables every turned-on shortcut counts, without a name");

    // The menu: the key macOS takes is not shown; Settings keeps it as the command's key; it comes back.
    __block NSArray *system = @[@{@"code": @19, @"modifiers": @(controlKey), @"name": @"Switch to Desktop 2", @"category": @"Mission Control"}];
    [TSSystemShortcuts setEntriesProvider:^NSArray *{ return system; }];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Main"];
    NSMenuItem *top = [[NSMenuItem alloc] initWithTitle:@"Window" action:nil keyEquivalent:@""]; top.submenu = [[NSMenu alloc] initWithTitle:@"Window"]; [menu addItem:top];
    for (NSMenuItem *item in @[Item(@"split", @"2", ctrl), Item(@"other", @"k", cmd), Item(@"third", @"j", cmd)]) [top.submenu addItem:item];
    SystemMemoryDefaults *defaults = [SystemMemoryDefaults new];
    TSShortcutStore *store = [[TSShortcutStore alloc] initWithMenu:menu defaults:(NSUserDefaults *)defaults];
    TSShortcutCommand *split = Command(store, @"split"), *other = Command(store, @"other");
    CHECK(split.item.keyEquivalent.length == 0, "The menu does not show a key macOS takes");
    CHECK([[store displayKeyForCommand:split] isEqual:[TSShortcutStore displayKey:@"2" modifiers:ctrl]], "Settings keeps the key as the command's");
    CHECK([[store systemShortcutTakingCommand:split].name isEqual:@"Switch to Desktop 2"], "Settings knows which shortcut of macOS takes it");
    CHECK([other.item.keyEquivalent isEqual:@"k"] && [store systemShortcutTakingCommand:other] == nil, "Other keys stay in the menu");
    CHECK([[store conflictForKey:@"2" modifiers:ctrl except:other.item restoring:nil] length] > 0, "Another command cannot take the key the command keeps");
    NSString *recorded = [store setKey:@"j" modifiers:ctrl forCommand:other];
    CHECK(recorded == nil, "A key macOS does not take is recorded");
    system = @[@{@"code": @19, @"modifiers": @(controlKey), @"name": @"Switch to Desktop 2", @"category": @"Mission Control"},
               @{@"code": @38, @"modifiers": @(controlKey)}];
    [TSSystemShortcuts reload]; [store refreshMenu];
    CHECK(other.item.keyEquivalent.length == 0 && [store systemShortcutTakingCommand:other] != nil && [store systemShortcutTakingCommand:other].name == nil, "A recorded key macOS takes leaves the menu too, without a name");
    CHECK([store.overrides[other.commandID] isEqual:TSBinding(@"j", ctrl)], "The recorded key stays saved");
    system = @[];
    CHECK([TSSystemShortcuts reload], "Turning the shortcut of macOS off is a change");
    [store refreshMenu];
    CHECK([split.item.keyEquivalent isEqual:@"2"] && split.item.keyEquivalentModifierMask == ctrl, "Turned off in macOS, the key is in the menu again");
    CHECK([other.item.keyEquivalent isEqual:@"j"] && [store systemShortcutTakingCommand:split] == nil, "Every key comes back");
    CHECK(![TSSystemShortcuts reload], "Reading the same shortcuts again is no change");

    // Macros meet a key macOS takes as the command's, as they do while the menu shows it.
    [[TSKeyboardShortcuts sharedController] setValue:store forKey:@"store"];
    NSArray *macro = @[@{@"path": @"Macros › Two", @"key": @"2", @"modifiers": @(ctrl)}];
    NSUInteger freeConflicts = [store conflictsForMacroShortcuts:macro].count;
    system = @[@{@"code": @19, @"modifiers": @(controlKey), @"name": @"Switch to Desktop 2", @"category": @"Mission Control"}];
    [TSSystemShortcuts reload]; [store refreshMenu];
    CHECK(split.item.keyEquivalent.length == 0 && freeConflicts > 0 && [store conflictsForMacroShortcuts:macro].count == freeConflicts, "A macro meets the key macOS takes as the command's");

    // An item and its Option alternate are one line of the menu only while both have the same key. When macOS takes the
    // item's key, the alternate gives up showing its key too; that key still works and Settings keeps it, with no warning.
    {
        const NSEventModifierFlags opt = NSEventModifierFlagOption;
        NSMenu *pairMenu = [[NSMenu alloc] initWithTitle:@"Main"];
        NSMenuItem *window = [[NSMenuItem alloc] initWithTitle:@"Window" action:nil keyEquivalent:@""]; window.submenu = [[NSMenu alloc] initWithTitle:@"Window"]; [pairMenu addItem:window];
        NSMenuItem *horizontal = Item(@"horizontal", @"2", ctrl), *vertical = Item(@"vertical", @"2", ctrl | opt), *after = Item(@"after", @"k", cmd);
        vertical.alternate = YES;
        SplitTarget *target = [SplitTarget new]; horizontal.target = target; vertical.target = target;
        for (NSMenuItem *item in @[horizontal, vertical, after]) [window.submenu addItem:item];
        system = @[@{@"code": @19, @"modifiers": @(controlKey), @"name": @"Switch to Desktop 2", @"category": @"Mission Control"}];
        [TSSystemShortcuts reload];
        TSShortcutStore *pairs = [[TSShortcutStore alloc] initWithMenu:pairMenu defaults:(NSUserDefaults *)[SystemMemoryDefaults new]];
        TSShortcutCommand *verticalCommand = Command(pairs, @"vertical"), *afterCommand = Command(pairs, @"after");
        CHECK(horizontal.keyEquivalent.length == 0 && vertical.keyEquivalent.length == 0 && vertical.isAlternate &&
              horizontal.keyEquivalentModifierMask == ctrl && vertical.keyEquivalentModifierMask == (ctrl | opt),
              "The alternate stays one line with the item whose key macOS takes");
        CHECK([store systemShortcutTakingCommand:verticalCommand] == nil && [pairs systemShortcutTakingCommand:verticalCommand] == nil &&
              [[pairs displayKeyForCommand:verticalCommand] isEqual:[TSShortcutStore displayKey:@"2" modifiers:ctrl | opt]],
              "The alternate keeps its key in Settings, with no warning");
        NSEvent *(^press)(NSEventModifierFlags) = ^NSEvent *(NSEventModifierFlags flags) {
            return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                characters:@"2" charactersIgnoringModifiers:@"2" isARepeat:NO keyCode:19];
        };
        CHECK([pairs heldItemForEvent:press(ctrl | opt)] == vertical && [pairs heldItemForEvent:press(ctrl)] == nil && [pairs heldItemForEvent:press(cmd)] == nil,
              "The alternate's key still finds it");
        TSKeyboardShortcuts *shortcuts = [TSKeyboardShortcuts sharedController];
        TSShortcutStore *saved = shortcuts.store;
        [shortcuts setValue:pairs forKey:@"store"];
        CHECK([shortcuts performHeldKey:press(ctrl | opt)] && target.vertical == 1 && ![shortcuts performHeldKey:press(ctrl)] && target.vertical == 1,
              "The alternate's key still does its command");
        [shortcuts setValue:saved forKey:@"store"];
        CHECK([[pairs conflictForKey:@"2" modifiers:ctrl | opt except:afterCommand.item restoring:nil] length] > 0, "Another command cannot take the alternate's key");
        system = @[@{@"code": @19, @"modifiers": @(controlKey | optionKey), @"name": @"Something of macOS", @"category": @"Keyboard"}];
        [TSSystemShortcuts reload]; [pairs refreshMenu];
        CHECK(horizontal.keyEquivalent.length == 0 && vertical.keyEquivalent.length == 0 && [pairs systemShortcutTakingCommand:Command(pairs, @"horizontal")] == nil &&
              [pairs systemShortcutTakingCommand:verticalCommand] != nil && [pairs heldItemForEvent:press(ctrl)] == horizontal,
              "When macOS takes the alternate's key, the item gives up showing its key too");
        system = @[];
        [TSSystemShortcuts reload]; [pairs refreshMenu];
        CHECK([horizontal.keyEquivalent isEqual:@"2"] && [vertical.keyEquivalent isEqual:@"2"] && [pairs heldItemForEvent:press(ctrl | opt)] == nil,
              "Turned off in macOS, both keys are in the menu again");
    }

    // Another keyboard layout: the same shortcut of macOS is another key of TeXShop.
    CFDataRef french = Layout(@"com.apple.keylayout.French");
    CHECK(french != NULL, "The French layout is at hand");
    __block NSString *layoutName = @"US"; __block CFDataRef layoutData = us;
    [TSSystemShortcuts setLayoutProvider:^(NSString **name, CFDataRef *data, UInt32 *type) { *name = layoutName; *data = layoutData; *type = ansi; }];
    TSShortcutCommand *third = Command(store, @"third");
    CHECK([store setKey:@"a" modifiers:ctrl forCommand:other] == nil && [store setKey:@"q" modifiers:ctrl forCommand:third] == nil, "Control-A and Control-Q are recorded");
    system = @[@{@"code": @0, @"modifiers": @(controlKey), @"name": @"Switch to Desktop 2"}];
    [TSSystemShortcuts reload]; [store refreshMenu];
    CHECK(other.item.keyEquivalent.length == 0 && [third.item.keyEquivalent isEqual:@"q"], "On a US layout the first key of the row is A");
    layoutName = @"French"; layoutData = french;
    CHECK([TSSystemShortcuts reload], "Another keyboard layout is a change");
    [store refreshMenu];
    CHECK([other.item.keyEquivalent isEqual:@"a"] && third.item.keyEquivalent.length == 0, "On a French layout the same key is Q");
    layoutName = @"US"; layoutData = us;
    [store refreshMenu];
    CHECK(other.item.keyEquivalent.length == 0 && [third.item.keyEquivalent isEqual:@"q"], "Back on the US layout without reading macOS again, the menu follows the layout");
    [TSSystemShortcuts setLayoutProvider:nil];

    // Show Help menu is matched by AppKit by the character of its key, on any key that types it with or without Shift,
    // not by the key's place: on a French layout the place of / is =, and ⇧⌘= (Zoom In) still reaches TeXShop.
    {
        CFDataRef german = Layout(@"com.apple.keylayout.German");
        CHECK(german != NULL, "The German layout is at hand");
        UInt32 helpModifiers = cmdKey | shiftKey;
        NSArray *usHelp = TSSystemShortcutCharacterBindings(@"/", helpModifiers, us, ansi);
        CHECK([usHelp containsObject:TSBinding(@"/", cmd | shift)] && [usHelp containsObject:TSBinding(@"?", cmd)],
              "On a US layout Show Help menu is ⇧⌘/, also spelled ⌘?");
        CHECK([[NSSet setWithArray:TSSystemShortcutBindings(44, helpModifiers, us, ansi)] isSubsetOfSet:[NSSet setWithArray:usHelp]],
              "On a US layout Show Help menu keeps the key it had by its place");
        // A key given to Show Help menu is looked for in the same way: a dead key, or a key that types a character
        // outside the BMP, counts by what it types with Shift (! at the place of = on a US keyboard, Swiss German, and
        // at the place of 2, Adlam QWERTY).
        CFDataRef swissGerman = Layout(@"com.apple.keylayout.SwissGerman"), adlam = Layout(@"com.apple.keylayout.Adlam-QWERTY");
        CHECK(swissGerman != NULL && adlam != NULL, "The Swiss German and Adlam QWERTY layouts are at hand");
        CHECK([[NSSet setWithArray:TSSystemShortcutBindings(30, helpModifiers, swissGerman, ansi)] isSubsetOfSet:
               [NSSet setWithArray:TSSystemShortcutCharacterBindings(@"!", helpModifiers, swissGerman, ansi)]] &&
              TSSystemShortcutBindings(30, helpModifiers, swissGerman, ansi).count > 0,
              "A dead key that types the character of Show Help menu with Shift is its key");
        CHECK([[NSSet setWithArray:TSSystemShortcutBindings(18, helpModifiers, adlam, ansi)] isSubsetOfSet:
               [NSSet setWithArray:TSSystemShortcutCharacterBindings(@"!", helpModifiers, adlam, ansi)]] &&
              TSSystemShortcutBindings(18, helpModifiers, adlam, ansi).count > 0,
              "A key that types a character outside the BMP and the character of Show Help menu with Shift is its key");
        UInt32 iso = KeyboardType(kKeyboardISO);
        for (NSNumber *type in @[@(ansi), @(iso), @(jis)]) {
            NSArray *typed = TSSystemShortcutCharacterBindings(@"/", helpModifiers, us, type.unsignedIntValue);
            CHECK(![typed containsObject:TSBinding(@"/", cmd)], "On a US layout ⌘/ without Shift is not Show Help menu, on ANSI, ISO and JIS keyboards");
        }
        NSArray *frenchHelp = TSSystemShortcutCharacterBindings(@"/", helpModifiers, french, ansi);
        CHECK([frenchHelp containsObject:TSBinding(@":", cmd | shift)], "On a French layout Show Help menu is ⇧⌘:, the key that types /");
        CHECK(![frenchHelp containsObject:TSBinding(@"=", cmd | shift)] && ![frenchHelp containsObject:TSBinding(@"+", cmd)],
              "On a French layout Show Help menu is not ⇧⌘=, the place of / on a US layout");
        CHECK(![frenchHelp containsObject:TSBinding(@"?", cmd)] && ![frenchHelp containsObject:TSBinding(@",", cmd | shift)],
              "On a French layout Show Help menu is not ⌘?, the key that types ?");
        NSArray *germanHelp = TSSystemShortcutCharacterBindings(@"/", helpModifiers, german, ansi);
        CHECK([germanHelp containsObject:TSBinding(@"7", cmd | shift)], "On a German layout Show Help menu is ⇧⌘7, the key that types /");
        CHECK(![germanHelp containsObject:TSBinding(@"-", cmd | shift)] && ![germanHelp containsObject:TSBinding(@"_", cmd)] &&
              ![germanHelp containsObject:TSBinding(@"?", cmd)], "On a German layout Show Help menu is neither ⇧⌘- nor ⌘?");
        CHECK(TSSystemShortcutCharacterBindings(@"", helpModifiers, us, ansi).count == 0 && TSSystemShortcutCharacterBindings(@"/", helpModifiers, NULL, ansi).count == 0,
              "Without a character or a layout, Show Help menu has no key");

        // Move focus to next window is matched by AppKit by its character too, pressed with the modifiers the character
        // needs: @ (as macOS saves it for a JIS keyboard, at the place of [ on a US one) is ⇧⌘2 on a US layout and ⌥⌘L
        // on a German one, not ⌘[ or ⌘ü at that place.
        {
            UInt32 nextModifiers = cmdKey;
            NSArray *usNext = TSSystemShortcutCharacterBindings(@"@", nextModifiers, us, ansi);
            CHECK([usNext containsObject:TSBinding(@"2", cmd | shift)] && [usNext containsObject:TSBinding(@"@", cmd)],
                  "On a US layout Move focus to next window given @ is ⇧⌘2, also spelled ⌘@");
            CHECK(![usNext containsObject:TSBinding(@"[", cmd)] && ![usNext containsObject:TSBinding(@"2", cmd)],
                  "On a US layout Move focus to next window given @ is neither ⌘[ nor ⌘2");
            NSArray *germanNext = TSSystemShortcutCharacterBindings(@"@", nextModifiers, german, ansi);
            CHECK([[NSSet setWithArray:TSSystemShortcutBindings(37, cmdKey | optionKey, german, ansi)] isSubsetOfSet:[NSSet setWithArray:germanNext]] &&
                  [germanNext containsObject:TSBinding(@"l", cmd | NSEventModifierFlagOption)],
                  "On a German layout Move focus to next window given @ is ⌥⌘L");
            CHECK(![germanNext containsObject:TSBinding(@"ü", cmd)] && ![germanNext containsObject:TSBinding(@"l", cmd)],
                  "On a German layout Move focus to next window given @ is neither ⌘ü nor ⌘L");
            const NSEventModifierFlags opt = NSEventModifierFlagOption;
            NSArray *usDefault = TSSystemShortcutCharacterBindings(@"`", nextModifiers, us, ansi);
            CHECK([usDefault containsObject:TSBinding(@"`", cmd)] && ![usDefault containsObject:TSBinding(@"`", cmd | opt)] &&
                  ![usDefault containsObject:TSBinding(@"~", cmd | opt)] && ![usDefault containsObject:TSBinding(@"`", cmd | shift | opt)],
                  "On a US layout Move focus to next window is ⌘` alone, not with modifiers ` does not need");
            NSArray *keypadHelp = TSSystemShortcutCharacterBindings(@"/", cmdKey | shiftKey, us, ansi);
            CHECK(![keypadHelp containsObject:TSBinding(@"/", cmd | shift | opt)] && ![keypadHelp containsObject:TSBinding(@"?", cmd | opt)],
                  "On a US layout Show Help menu takes no key with Option, which / does not need");
            NSArray *nextTables = @[@{@"items": @[@{@"name": @"DO_NOT_LOCALIZE: Keyboard", @"elements": @[
                @{@"name": @"DO_NOT_LOCALIZE: Move focus to next window", @"key": @50, @"modifier": @1048576, @"sybmolichotkey": @27}]}]}];
            NSArray *next = TSSystemShortcutEntriesFrom(@[hot(50, cmdKey, YES)], @{}, nextTables, localize);
            CHECK(next.count == 1 && [next.firstObject[@"character"] isEqual:@"`"], "Move focus to next window has the character of its key, ` by default");
            NSDictionary *jis = @{@"27": @{@"enabled": @YES, @"value": @{@"parameters": @[@64, @33, @1048576]}}};
            next = TSSystemShortcutEntriesFrom(@[hot(33, cmdKey, YES)], jis, nextTables, localize);
            CHECK(next.count == 1 && [next.firstObject[@"character"] isEqual:@"@"], "Move focus to next window has the character of its key, @ as saved for a JIS keyboard");

            NSMenu *nextMenu = [[NSMenu alloc] initWithTitle:@"Main"];
            NSMenuItem *edit = [[NSMenuItem alloc] initWithTitle:@"Edit" action:nil keyEquivalent:@""]; edit.submenu = [[NSMenu alloc] initWithTitle:@"Edit"]; [nextMenu addItem:edit];
            NSMenuItem *uUmlaut = Item(@"uUmlaut", @"ü", cmd), *bracket = Item(@"bracket", @"[", cmd), *optionL = Item(@"optionL", @"l", cmd | NSEventModifierFlagOption), *two = Item(@"two", @"2", cmd | shift);
            for (NSMenuItem *item in @[uUmlaut, bracket, optionL, two]) { item.allowsAutomaticKeyEquivalentLocalization = NO; [edit.submenu addItem:item]; }
            system = @[@{@"code": @33, @"modifiers": @(cmdKey), @"name": @"Move focus to next window", @"category": @"Keyboard", @"character": @"@"}];
            layoutName = @"German"; layoutData = german;
            [TSSystemShortcuts setLayoutProvider:^(NSString **name, CFDataRef *data, UInt32 *type) { *name = layoutName; *data = layoutData; *type = ansi; }];
            [TSSystemShortcuts reload];
            TSShortcutStore *nextStore = [[TSShortcutStore alloc] initWithMenu:nextMenu defaults:(NSUserDefaults *)[SystemMemoryDefaults new]];
            CHECK([uUmlaut.keyEquivalent isEqual:@"ü"] && [nextStore systemShortcutTakingCommand:Command(nextStore, @"uUmlaut")] == nil,
                  "On a German layout ⌘ü reaches TeXShop");
            CHECK(optionL.keyEquivalent.length == 0 && [[nextStore systemShortcutTakingCommand:Command(nextStore, @"optionL")].name isEqual:@"Move focus to next window"],
                  "On a German layout Move focus to next window takes ⌥⌘L");
            layoutName = @"US"; layoutData = us;
            [TSSystemShortcuts reload]; [nextStore refreshMenu];
            CHECK([bracket.keyEquivalent isEqual:@"["] && [uUmlaut.keyEquivalent isEqual:@"ü"] && [optionL.keyEquivalent isEqual:@"l"],
                  "On a US layout ⌘[ reaches TeXShop");
            CHECK(two.keyEquivalent.length == 0 && [[nextStore systemShortcutTakingCommand:Command(nextStore, @"two")].name isEqual:@"Move focus to next window"],
                  "On a US layout Move focus to next window takes ⇧⌘2");
            system = @[];
            [TSSystemShortcuts reload]; [TSSystemShortcuts setLayoutProvider:nil];
        }

        NSArray *helpTables = @[@{@"items": @[@{@"name": @"DO_NOT_LOCALIZE: Keyboard", @"elements": @[
            @{@"name": @"DO_NOT_LOCALIZE: Show Help menu", @"key": @44, @"modifier": @1179648, @"sybmolichotkey": @98}]}]}];
        NSArray *help = TSSystemShortcutEntriesFrom(@[hot(44, cmdKey | shiftKey, YES)], @{}, helpTables, localize);
        CHECK(help.count == 1 && [help.firstObject[@"character"] isEqual:@"/"], "Show Help menu has the character of its default key, /");
        NSDictionary *moved = @{@"98": @{@"enabled": @YES, @"value": @{@"parameters": @[@104, @4, @(1048576 | 524288)]}}};
        help = TSSystemShortcutEntriesFrom(@[hot(4, cmdKey | optionKey, YES)], moved, helpTables, localize);
        CHECK(help.count == 1 && [help.firstObject[@"character"] isEqual:@"h"], "Show Help menu given another key has that key's character");
        NSDictionary *function = @{@"98": @{@"enabled": @YES, @"value": @{@"parameters": @[@65535, @122, @(1048576)]}}};
        help = TSSystemShortcutEntriesFrom(@[hot(122, cmdKey, YES)], function, helpTables, localize);
        CHECK(help.count == 1 && help.firstObject[@"character"] == nil, "Show Help menu on a key without a character goes by the key's place");
        NSDictionary *malformed = @{@"98": @{@"enabled": @YES, @"value": @{@"parameters": @[@"47", @44, @1179648]}}};
        help = TSSystemShortcutEntriesFrom(@[hot(44, cmdKey | shiftKey, YES)], malformed, helpTables, localize);
        CHECK(help.count == 1 && help.firstObject[@"character"] == nil, "A saved key of Show Help menu that is not a number gives no character");
        NSArray *others = TSSystemShortcutEntriesFrom(@[hot(19, controlKey, YES)], @{}, tables, localize);
        CHECK(others.count == 1 && others.firstObject[@"character"] == nil, "Other shortcuts of macOS go by the key's place");

        NSMenu *helpMenu = [[NSMenu alloc] initWithTitle:@"Main"];
        NSMenuItem *view = [[NSMenuItem alloc] initWithTitle:@"View" action:nil keyEquivalent:@""]; view.submenu = [[NSMenu alloc] initWithTitle:@"View"]; [helpMenu addItem:view];
        NSMenuItem *zoomIn = Item(@"zoomIn", @"=", cmd | shift), *colon = Item(@"colon", @":", cmd | shift), *slash = Item(@"slash", @"/", cmd | shift), *question = Item(@"question", @"?", cmd);
        for (NSMenuItem *item in @[zoomIn, colon, slash, question]) { item.allowsAutomaticKeyEquivalentLocalization = NO; [view.submenu addItem:item]; }
        system = @[@{@"code": @44, @"modifiers": @(cmdKey | shiftKey), @"name": @"Show Help menu", @"category": @"Keyboard", @"character": @"/"}];
        layoutName = @"French"; layoutData = french;
        [TSSystemShortcuts setLayoutProvider:^(NSString **name, CFDataRef *data, UInt32 *type) { *name = layoutName; *data = layoutData; *type = ansi; }];
        [TSSystemShortcuts reload];
        TSShortcutStore *helpStore = [[TSShortcutStore alloc] initWithMenu:helpMenu defaults:(NSUserDefaults *)[SystemMemoryDefaults new]];
        CHECK([zoomIn.keyEquivalent isEqual:@"="] && [helpStore systemShortcutTakingCommand:Command(helpStore, @"zoomIn")] == nil,
              "On a French layout Zoom In keeps ⇧⌘=, the place of / on a US layout");
        CHECK(colon.keyEquivalent.length == 0 && [[helpStore systemShortcutTakingCommand:Command(helpStore, @"colon")].name isEqual:@"Show Help menu"],
              "On a French layout Show Help menu takes ⇧⌘:");
        CHECK([question.keyEquivalent isEqual:@"?"], "On a French layout ⌘? reaches TeXShop");
        CHECK(slash.keyEquivalent.length == 0, "On a French layout ⇧⌘/ is the same key as ⇧⌘:, which Show Help menu takes");

        // With shortcuts customized in Settings › Keyboard, on the French layout.
        TSShortcutCommand *zoomInCommand = Command(helpStore, @"zoomIn"), *colonCommand = Command(helpStore, @"colon");
        TSShortcutPaneController *helpPane = [[TSShortcutPaneController alloc] initWithShortcuts:[TSKeyboardShortcuts new]];
        helpPane.store = helpStore;
        CHECK([[helpPane systemReasonForCommand:colonCommand] containsString:@"Show Help menu"] && [helpPane systemReasonForCommand:zoomInCommand] == nil,
              "Settings warns about the key Show Help menu takes, and not about Zoom In");
        CHECK([[helpStore conflictForKey:@":" modifiers:cmd | shift except:zoomInCommand.item restoring:nil] length] > 0,
              "Another command cannot take the key Show Help menu takes while a command keeps it");
        CHECK([helpStore setKey:@"k" modifiers:cmd forCommand:colonCommand] == nil && [colon.keyEquivalent isEqual:@"k"] &&
              [helpStore systemShortcutTakingCommand:colonCommand] == nil, "A command whose key Show Help menu takes can be given another key");
        CHECK([helpStore setKey:@":" modifiers:cmd | shift forCommand:zoomInCommand] == nil && zoomIn.keyEquivalent.length == 0 &&
              [[helpStore systemShortcutTakingCommand:zoomInCommand].name isEqual:@"Show Help menu"] &&
              [helpStore.overrides[zoomInCommand.commandID] isEqual:TSBinding(@":", cmd | shift)] &&
              [[helpStore displayKeyForCommand:zoomInCommand] isEqual:[TSShortcutStore displayKey:@":" modifiers:cmd | shift]],
              "The key of Show Help menu recorded for Zoom In is saved, kept out of the menu and warned about");
        NSArray *helpMacro = @[@{@"path": @"Macros › Colon", @"key": @":", @"modifiers": @(cmd | shift)}];
        TSShortcutStore *sharedStore = [TSKeyboardShortcuts sharedController].store;
        [[TSKeyboardShortcuts sharedController] setValue:helpStore forKey:@"store"];
        CHECK([helpStore conflictsForMacroShortcuts:helpMacro].count > 0, "A macro meets the key of Show Help menu that Zoom In keeps");
        [[TSKeyboardShortcuts sharedController] setValue:sharedStore forKey:@"store"];
        CHECK([helpStore setKey:@"=" modifiers:cmd | shift forCommand:zoomInCommand] == nil && [zoomIn.keyEquivalent isEqual:@"="] &&
              [helpStore systemShortcutTakingCommand:zoomInCommand] == nil, "⇧⌘= recorded for Zoom In is in the menu");
        CHECK([helpStore setKey:@":" modifiers:cmd | shift forCommand:zoomInCommand] == nil && [helpStore restoreCommand:zoomInCommand] == nil &&
              [zoomIn.keyEquivalent isEqual:@"="] && zoomIn.keyEquivalentModifierMask == (cmd | shift) && helpStore.overrides[zoomInCommand.commandID] == nil &&
              [helpStore systemShortcutTakingCommand:zoomInCommand] == nil, "Restoring Zoom In brings ⇧⌘= back to the menu, with no warning");
        CHECK([helpStore restoreCommand:colonCommand] == nil && colon.keyEquivalent.length == 0 &&
              [[helpStore systemShortcutTakingCommand:colonCommand].name isEqual:@"Show Help menu"], "Restoring a default that Show Help menu takes keeps it out of the menu again");
        [helpStore restoreAll];
        CHECK([zoomIn.keyEquivalent isEqual:@"="] && colon.keyEquivalent.length == 0 && slash.keyEquivalent.length == 0 && [question.keyEquivalent isEqual:@"?"],
              "Restore All gives the same keys as the defaults");

        // The same menu on a German and on a US layout.
        layoutName = @"German"; layoutData = german;
        [TSSystemShortcuts reload]; [helpStore refreshMenu];
        CHECK([zoomIn.keyEquivalent isEqual:@"="] && [colon.keyEquivalent isEqual:@":"] && [question.keyEquivalent isEqual:@"?"] && slash.keyEquivalent.length == 0,
              "On a German layout Show Help menu takes ⇧⌘/ (⇧⌘7) and none of the other keys");
        layoutName = @"US"; layoutData = us;
        [TSSystemShortcuts reload]; [helpStore refreshMenu];
        CHECK([zoomIn.keyEquivalent isEqual:@"="] && [colon.keyEquivalent isEqual:@":"], "On a US layout ⇧⌘= and ⇧⌘: reach TeXShop");
        CHECK(slash.keyEquivalent.length == 0 && question.keyEquivalent.length == 0, "On a US layout Show Help menu takes ⇧⌘/, also spelled ⌘?");
        CHECK([helpStore setKey:@"/" modifiers:cmd forCommand:zoomInCommand] == nil && [zoomIn.keyEquivalent isEqual:@"/"] &&
              zoomIn.keyEquivalentModifierMask == cmd && [helpStore systemShortcutTakingCommand:zoomInCommand] == nil,
              "On a US layout ⌘/ recorded without Shift is in the menu, with no warning");
        [helpStore restoreCommand:zoomInCommand];
        system = @[];
        [TSSystemShortcuts reload]; [TSSystemShortcuts setLayoutProvider:nil];
    }
    printf("system shortcuts: %d failures\n", failures);
} return failures ? 1 : 0; }
