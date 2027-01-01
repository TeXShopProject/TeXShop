// SPDX-License-Identifier: GPL-2.0-or-later
// The menu and the description of Open New Windows as Tabs, and Search Settings. Run by run-window-tabs-setting.py.
#import <Cocoa/Cocoa.h>
#import "TSSettingsWindowTabs.h"
#import "TSSettingsSearch.h"
#import "TSSettingsCategory.h"

static int failures = 0;
#define CHECK(condition, what) do { if (!(condition)) { fprintf(stderr, "FAIL: %s\n", what); failures++; } } while (0)

int main(int argc __unused, const char **argv)
{
    @autoreleasepool {
        NSBundle *bundle = [NSBundle bundleWithPath:@(argv[1])];
        NSString *(^text)(NSString *) = ^NSString *(NSString *k) {
            return [bundle localizedStringForKey:[@"catalog.general.1.2." stringByAppendingString:k] value:@"MISSING" table:@"SettingsCategories"]; };
        for (NSString *k in @[@"system", @"system.never", @"system.full-screen", @"system.always", @"note.never", @"note.always",
                              @"note.system-never", @"note.system-full-screen", @"note.system-always"])
            CHECK(![text(k) isEqual:@"MISSING"], "Every string is translated");
        NSString *format = text(@"system");
        CHECK([format componentsSeparatedByString:@"%@"].count == 2, "The system item has one placeholder");
        CHECK([text(@"note.system-never") hasPrefix:text(@"note.never")], "macOS never: described as Never");
        CHECK([text(@"note.system-always") hasPrefix:text(@"note.always")], "macOS always: described as Always");

        // As in the nib: Never, the system choice, Always.
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        for (NSArray *item in @[@[@"N", @2], @[@"S", @0], @[@"A", @1]])
            [popup.menu addItemWithTitle:item[0] action:NULL keyEquivalent:@""].tag = [item[1] integerValue];
        NSTextField *note = [NSTextField labelWithString:@""];
        NSString *names[] = {@"never", @"always", @"full-screen"};
        NSWindowUserTabbingPreference systems[] = {NSWindowUserTabbingPreferenceManual, NSWindowUserTabbingPreferenceAlways, NSWindowUserTabbingPreferenceInFullScreen};
        for (int i = 0; i < 3; i++) {
            TSWindowTabsShow(popup, note, 0, systems[i], bundle);
            CHECK(popup.selectedTag == 0 && popup.indexOfSelectedItem == 1, "The system choice is selected");
            NSString *title = [NSString stringWithFormat:format, text([@"system." stringByAppendingString:names[i]])];
            CHECK([popup.titleOfSelectedItem isEqual:title], "The system item names the setting of macOS");
            CHECK([note.stringValue isEqual:text([@"note.system-" stringByAppendingString:names[i]])], "The system description follows macOS");
            TSWindowTabsShow(popup, note, 1, systems[i], bundle);
            CHECK(popup.selectedTag == 1 && [note.stringValue isEqual:text(@"note.always")], "Always is described whatever macOS says");
            TSWindowTabsShow(popup, note, 2, systems[i], bundle);
            CHECK(popup.selectedTag == 2 && [note.stringValue isEqual:text(@"note.never")], "Never is described whatever macOS says");
        }
        TSWindowTabsShow(popup, note, 7, NSWindowUserTabbingPreferenceManual, bundle);
        CHECK(popup.selectedTag == 0 && [note.stringValue isEqual:text(@"note.system-never")], "Another value counts as the system choice");
        CHECK([[popup itemAtIndex:0].title isEqual:@"N"] && [[popup itemAtIndex:2].title isEqual:@"A"], "The other items keep their titles");

        TSSettingsSearch *search = [[TSSettingsSearch alloc] initWithBundle:bundle categoryOrder:@[TSSettingsCategoryGeneral] commandNames:@[]];
        NSMutableArray<NSString *> *queries = [NSMutableArray arrayWithObject:text(@"note.never")];
        for (int i = 0; i < 3; i++) [queries addObject:[NSString stringWithFormat:format, text([@"system." stringByAppendingString:names[i]])]];
        for (NSString *query in queries) {
            BOOL found = NO;
            for (TSSettingsSearchResult *result in [search resultsForQuery:query]) if ([result.targetIdentifier isEqual:@"row.catalog.general.1.2"]) found = YES;
            CHECK(found, "Search finds the setting by its choices and descriptions");
        }
        printf("%s: %d failures\n", bundle.preferredLocalizations.firstObject.UTF8String, failures);
    }
    return failures ? 1 : 0;
}
