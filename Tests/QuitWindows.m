// SPDX-License-Identifier: GPL-2.0-or-later
// Windows When Quitting: the three choices and NSQuitAlwaysKeepsWindows, the description, the dimmed menu.
#import <Cocoa/Cocoa.h>
#import "TSSettingsQuitWindows.h"

static int failures;
#define CHECK(cond, name) do { if (!(cond)) { fprintf(stderr, "FAIL: %s\n", name); failures++; } } while (0)

// Memory-only settings: nothing is written to a real settings domain.
@interface TSProbeDefaults : NSUserDefaults
@property (strong) NSMutableDictionary *values;
@end
@implementation TSProbeDefaults
- (instancetype)init { self = [super initWithSuiteName:@"org.texshop.tests.quit-windows.unused"]; _values = [NSMutableDictionary dictionary]; return self; }
- (void)setBool:(BOOL)value forKey:(NSString *)key { self.values[key] = @(value); }
- (void)setObject:(id)value forKey:(NSString *)key { if (value) self.values[key] = value; else [self.values removeObjectForKey:key]; }
- (void)removeObjectForKey:(NSString *)key { [self.values removeObjectForKey:key]; }
- (id)objectForKey:(NSString *)key { return self.values[key]; }
@end

int main(int argc, const char **argv)
{
    @autoreleasepool {
        NSBundle *bundle = [NSBundle bundleWithPath:@(argv[1])];
        NSString *key = TSQuitAlwaysKeepsWindowsKey;
        CHECK([key isEqual:@"NSQuitAlwaysKeepsWindows"], "The key is AppKit's NSQuitAlwaysKeepsWindows");

        // Existing values in TeXShop's settings select their choice.
        CHECK(TSQuitWindowsChoiceInDomain(nil) == TSQuitWindowsSystem, "No settings means the system choice");
        CHECK(TSQuitWindowsChoiceInDomain(@{}) == TSQuitWindowsSystem, "No value means the system choice");
        CHECK(TSQuitWindowsChoiceInDomain(@{key: @YES}) == TSQuitWindowsKeep, "YES selects Keep");
        CHECK(TSQuitWindowsChoiceInDomain(@{key: @NO}) == TSQuitWindowsClose, "NO selects Close");
        CHECK(TSQuitWindowsChoiceInDomain(@{key: @"1"}) == TSQuitWindowsKeep, "A string 1 written by defaults selects Keep");
        CHECK(TSQuitWindowsChoiceInDomain(@{key: @[]}) == TSQuitWindowsSystem, "A value of another kind is ignored");
        CHECK(!TSQuitWindowsSystemKeeps(nil), "Without a system value macOS closes windows");
        CHECK(TSQuitWindowsSystemKeeps(@{key: @YES}), "System YES keeps windows");
        CHECK(!TSQuitWindowsSystemKeeps(@{key: @NO}), "System NO closes windows");

        // Each choice writes its value; the system choice removes it.
        TSProbeDefaults *defaults = [TSProbeDefaults new];
        TSQuitWindowsWrite(defaults, TSQuitWindowsKeep);
        CHECK([defaults.values[key] isEqual:@YES], "Keep writes YES");
        CHECK(TSQuitWindowsChoiceInDomain(defaults.values) == TSQuitWindowsKeep, "Keep reads back as Keep");
        TSQuitWindowsWrite(defaults, TSQuitWindowsClose);
        CHECK([defaults.values[key] isEqual:@NO], "Close writes NO");
        CHECK(TSQuitWindowsChoiceInDomain(defaults.values) == TSQuitWindowsClose, "Close reads back as Close");
        TSQuitWindowsWrite(defaults, TSQuitWindowsSystem);
        CHECK(defaults.values[key] == nil, "The system choice removes the value");

        // The description says what Option-Command-Q does: the other way.
        CHECK([TSQuitWindowsNoteKey(TSQuitWindowsKeep, NO, YES) isEqual:@"catalog.general.0.2.note.closes"], "Keep: Option-Command-Q closes");
        CHECK([TSQuitWindowsNoteKey(TSQuitWindowsKeep, YES, YES) isEqual:@"catalog.general.0.2.note.closes"], "Keep ignores the system value");
        CHECK([TSQuitWindowsNoteKey(TSQuitWindowsClose, NO, YES) isEqual:@"catalog.general.0.2.note.keeps"], "Close: Option-Command-Q keeps");
        CHECK([TSQuitWindowsNoteKey(TSQuitWindowsSystem, YES, YES) isEqual:@"catalog.general.0.2.note.system-closes"], "System keeps: Option-Command-Q closes");
        CHECK([TSQuitWindowsNoteKey(TSQuitWindowsSystem, NO, YES) isEqual:@"catalog.general.0.2.note.system-keeps"], "System closes: Option-Command-Q keeps");
        for (NSInteger c = 0; c < 3; c++) for (int s = 0; s < 2; s++)
            CHECK([TSQuitWindowsNoteKey(c, s, NO) isEqual:@"catalog.general.0.2.note.restore-off"], "RestoreWindows off replaces every description");

        NSString *(^text)(NSString *) = ^NSString *(NSString *k) { return [bundle localizedStringForKey:k value:@"MISSING" table:@"SettingsCategories"]; };
        NSArray *keys = @[@"title", @"system", @"system.close", @"system.keep", @"keep", @"close", @"note.closes", @"note.keeps",
            @"note.system-closes", @"note.system-keeps", @"note.restore-off"];
        for (NSString *k in keys) CHECK(![text([@"catalog.general.0.2." stringByAppendingString:k]) isEqual:@"MISSING"], "Every string is translated");
        NSString *format = text(@"catalog.general.0.2.system");
        CHECK([format componentsSeparatedByString:@"%@"].count == 2, "The system item has one placeholder");
        CHECK([text(@"catalog.general.0.2.note.system-closes") hasSuffix:text(@"catalog.general.0.2.note.closes")], "The system description ends as Keep's does");
        CHECK([text(@"catalog.general.0.2.note.system-keeps") hasSuffix:text(@"catalog.general.0.2.note.keeps")], "The system description ends as Close's does");
        CHECK(![text(@"catalog.general.0.2.note.closes") isEqual:text(@"catalog.general.0.2.note.keeps")], "The two descriptions differ");
        CHECK(![text(@"catalog.general.0.2.note.closes") isEqual:text(@"catalog.general.0.2.note.system-closes")], "Only the system choice names System Settings");
        CHECK([text(@"catalog.general.0.2.note.restore-off") containsString:@"RestoreWindows"], "The dimmed description names RestoreWindows");

        // The menu and the description as Settings shows them.
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        NSTextField *note = [NSTextField labelWithString:@""];
        // As in Settings, the row's labels follow the menu.
        [note bind:NSEnabledBinding toObject:popup withKeyPath:@"enabled" options:nil];
        TSQuitWindowsShow(popup, note, TSQuitWindowsSystem, NO, YES, bundle);
        CHECK(popup.numberOfItems == 3, "Three choices");
        CHECK(popup.selectedTag == TSQuitWindowsSystem && popup.indexOfSelectedItem == 0, "The system choice comes first");
        NSString *closeItem = [NSString stringWithFormat:format, text(@"catalog.general.0.2.system.close")];
        NSString *keepItem = [NSString stringWithFormat:format, text(@"catalog.general.0.2.system.keep")];
        CHECK([popup.titleOfSelectedItem isEqual:closeItem], "The system item says Close when macOS closes");
        CHECK([[popup itemAtIndex:1].title isEqual:text(@"catalog.general.0.2.keep")] && [popup itemAtIndex:1].tag == TSQuitWindowsKeep, "Second: Keep");
        CHECK([[popup itemAtIndex:2].title isEqual:text(@"catalog.general.0.2.close")] && [popup itemAtIndex:2].tag == TSQuitWindowsClose, "Third: Close");
        CHECK([note.stringValue isEqual:text(@"catalog.general.0.2.note.system-keeps")], "System closing: description");
        CHECK(popup.enabled, "The menu is available with RestoreWindows on");
        TSQuitWindowsShow(popup, note, TSQuitWindowsSystem, YES, YES, bundle);
        CHECK(popup.numberOfItems == 3 && [popup.titleOfSelectedItem isEqual:keepItem], "The system item follows a change in System Settings");
        CHECK([note.stringValue isEqual:text(@"catalog.general.0.2.note.system-closes")], "System keeping: description");
        TSQuitWindowsShow(popup, note, TSQuitWindowsKeep, YES, YES, bundle);
        CHECK(popup.selectedTag == TSQuitWindowsKeep && [note.stringValue isEqual:text(@"catalog.general.0.2.note.closes")], "Keep selected and described");
        TSQuitWindowsShow(popup, note, TSQuitWindowsClose, NO, YES, bundle);
        CHECK(popup.selectedTag == TSQuitWindowsClose && [note.stringValue isEqual:text(@"catalog.general.0.2.note.keeps")], "Close selected and described");
        TSQuitWindowsShow(popup, note, TSQuitWindowsKeep, NO, NO, bundle);
        CHECK(!popup.enabled, "RestoreWindows off dims the menu");
        CHECK(popup.selectedTag == TSQuitWindowsKeep, "The dimmed menu still shows the value");
        CHECK([note.stringValue isEqual:text(@"catalog.general.0.2.note.restore-off")], "RestoreWindows off: description");
        CHECK(note.enabled, "The description of the dimmed menu stays readable");
        TSQuitWindowsShow(popup, note, TSQuitWindowsKeep, NO, YES, bundle);
        CHECK(popup.enabled, "RestoreWindows on again makes the menu available");

        printf("%s: %d failures\n", bundle.preferredLocalizations.firstObject.UTF8String, failures);
    }
    return failures ? 1 : 0;
}
