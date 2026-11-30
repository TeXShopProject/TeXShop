// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSettingsQuitWindows.h"

NSString *const TSQuitAlwaysKeepsWindowsKey = @"NSQuitAlwaysKeepsWindows";

static id TSQuitWindowsValue(NSDictionary<NSString *, id> *domain)
{
    id value = domain[TSQuitAlwaysKeepsWindowsKey];
    return [value respondsToSelector:@selector(boolValue)] ? value : nil;
}

TSQuitWindowsChoice TSQuitWindowsChoiceInDomain(NSDictionary<NSString *, id> *domain)
{
    id value = TSQuitWindowsValue(domain);
    if (value == nil) return TSQuitWindowsSystem;
    return [value boolValue] ? TSQuitWindowsKeep : TSQuitWindowsClose;
}

BOOL TSQuitWindowsSystemKeeps(NSDictionary<NSString *, id> *globalDomain)
{
    return [TSQuitWindowsValue(globalDomain) boolValue];
}

void TSQuitWindowsWrite(NSUserDefaults *defaults, TSQuitWindowsChoice choice)
{
    switch (choice) {
        case TSQuitWindowsKeep: [defaults setBool:YES forKey:TSQuitAlwaysKeepsWindowsKey]; break;
        case TSQuitWindowsClose: [defaults setBool:NO forKey:TSQuitAlwaysKeepsWindowsKey]; break;
        default: [defaults removeObjectForKey:TSQuitAlwaysKeepsWindowsKey]; break;
    }
}

NSString *TSQuitWindowsNoteKey(TSQuitWindowsChoice choice, BOOL systemKeeps, BOOL restoresWindows)
{
    if (!restoresWindows) return @"catalog.general.0.2.note.restore-off";
    switch (choice) {
        // Option-Command-Q quits the other way.
        case TSQuitWindowsKeep: return @"catalog.general.0.2.note.closes";
        case TSQuitWindowsClose: return @"catalog.general.0.2.note.keeps";
        default: return systemKeeps ? @"catalog.general.0.2.note.system-closes" : @"catalog.general.0.2.note.system-keeps";
    }
}

void TSQuitWindowsShow(NSPopUpButton *popup, NSTextField *note, TSQuitWindowsChoice choice, BOOL systemKeeps,
    BOOL restoresWindows, NSBundle *bundle)
{
    NSString *(^text)(NSString *) = ^NSString *(NSString *key) {
        return [bundle localizedStringForKey:key value:key table:@"SettingsCategories"];
    };
    NSString *system = [NSString stringWithFormat:text(@"catalog.general.0.2.system"),
        text(systemKeeps ? @"catalog.general.0.2.system.keep" : @"catalog.general.0.2.system.close")];
    NSArray<NSString *> *titles = @[system, text(@"catalog.general.0.2.keep"), text(@"catalog.general.0.2.close")];
    if (popup.numberOfItems != (NSInteger)titles.count) {
        [popup removeAllItems];
        for (NSUInteger i = 0; i < titles.count; i++) {
            NSMenuItem *item = [popup.menu addItemWithTitle:titles[i] action:NULL keyEquivalent:@""];
            item.tag = (NSInteger)i;
        }
    } else {
        for (NSUInteger i = 0; i < titles.count; i++) [popup itemAtIndex:(NSInteger)i].title = titles[i];
    }
    [popup selectItemWithTag:choice];
    // The selected title is drawn from the item; the button is told again after a title changes.
    [popup synchronizeTitleAndSelectedItem];
    popup.enabled = restoresWindows;
    // The description says why the menu is dimmed, so it is not dimmed with it.
    [note unbind:NSEnabledBinding];
    note.enabled = YES;
    if (note != nil) note.stringValue = text(TSQuitWindowsNoteKey(choice, systemKeeps, restoresWindows));
}
