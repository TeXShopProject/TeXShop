// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSettingsNothingOpen.h"
#import "globals.h"

NSString *const TSNothingOpenActionKey = @"NoDocumentAction";

TSNothingOpenAction TSNothingOpenActionInDefaults(NSUserDefaults *defaults)
{
    id value = [defaults objectForKey:TSNothingOpenActionKey];
    if ([value respondsToSelector:@selector(integerValue)]) {
        NSInteger action = [value integerValue];
        if (action >= TSNothingOpenNewDocument && action <= TSNothingOpenDoNothing) return action;
    }
    return [defaults boolForKey:MakeEmptyDocumentKey] ? TSNothingOpenNewDocument : TSNothingOpenDoNothing;
}

void TSNothingOpenWrite(NSUserDefaults *defaults, TSNothingOpenAction action)
{
    [defaults setInteger:action forKey:TSNothingOpenActionKey];
    [defaults setBool:action == TSNothingOpenNewDocument forKey:MakeEmptyDocumentKey];
}

void TSNothingOpenShow(NSPopUpButton *popup, TSNothingOpenAction action, NSBundle *bundle)
{
    NSArray<NSString *> *keys = @[@"catalog.general.0.0.new", @"catalog.general.0.0.open", @"catalog.general.0.0.none"];
    if (popup.numberOfItems != (NSInteger)keys.count) {
        [popup removeAllItems];
        for (NSUInteger i = 0; i < keys.count; i++) {
            NSString *title = [bundle localizedStringForKey:keys[i] value:keys[i] table:@"SettingsCategories"];
            [popup.menu addItemWithTitle:title action:NULL keyEquivalent:@""].tag = (NSInteger)i;
        }
    }
    [popup selectItemWithTag:action];
}

BOOL TSNothingOpenShouldOpenUntitled(TSNothingOpenAction action, void (^showOpenPanel)(void))
{
    switch (action) {
        case TSNothingOpenNewDocument: return YES;
        case TSNothingOpenShowOpenPanel:
            // Not from inside AppKit's question, which comes while TeXShop is still starting.
            dispatch_async(dispatch_get_main_queue(), showOpenPanel);
            return NO;
        default: return NO;
    }
}
