// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSettingsWindowTabs.h"

static NSString *TSWindowTabsSystemKey(NSWindowUserTabbingPreference system)
{
    switch (system) {
        case NSWindowUserTabbingPreferenceManual: return @"catalog.general.1.2.system.never";
        case NSWindowUserTabbingPreferenceAlways: return @"catalog.general.1.2.system.always";
        default: return @"catalog.general.1.2.system.full-screen";
    }
}

NSString *TSWindowTabsNoteKey(TSWindowTabsChoice choice, NSWindowUserTabbingPreference system)
{
    switch (choice) {
        case TSWindowTabsAlways: return @"catalog.general.1.2.note.always";
        case TSWindowTabsNever: return @"catalog.general.1.2.note.never";
        default: break;
    }
    switch (system) {
        case NSWindowUserTabbingPreferenceManual: return @"catalog.general.1.2.note.system-never";
        case NSWindowUserTabbingPreferenceAlways: return @"catalog.general.1.2.note.system-always";
        default: return @"catalog.general.1.2.note.system-full-screen";
    }
}

void TSWindowTabsShow(NSPopUpButton *popup, NSTextField *note, NSInteger value, NSWindowUserTabbingPreference system,
    NSBundle *bundle)
{
    NSString *(^text)(NSString *) = ^NSString *(NSString *key) {
        return [bundle localizedStringForKey:key value:key table:@"SettingsCategories"];
    };
    TSWindowTabsChoice choice = value == TSWindowTabsAlways || value == TSWindowTabsNever ? value : TSWindowTabsSystem;
    NSInteger index = [popup indexOfItemWithTag:TSWindowTabsSystem];
    if (index >= 0)
        [popup itemAtIndex:index].title = [NSString stringWithFormat:text(@"catalog.general.1.2.system"), text(TSWindowTabsSystemKey(system))];
    [popup selectItemWithTag:choice];
    // The selected title is drawn from the item; the button is told again after a title changes.
    [popup synchronizeTitleAndSelectedItem];
    if (note != nil) note.stringValue = text(TSWindowTabsNoteKey(choice, system));
}
