// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSKeyboardShortcuts.h"
#import <Carbon/Carbon.h>
/// The answer Escape gives: the button whose key equivalent is Escape, or else the first button.
NSModalResponse TSShortcutAlertEscapeResponse(NSAlert *alert) {
    NSArray<NSButton *> *buttons = alert.buttons;
    for (NSUInteger index = 0; index < buttons.count; index++)
        if ([buttons[index].keyEquivalent isEqualToString:@"\e"])
            return NSAlertFirstButtonReturn + (NSModalResponse)index;
    return NSAlertFirstButtonReturn;
}
NSModalResponse TSRunShortcutAlert(NSAlert *alert) {
    NSModalResponse escape = TSShortcutAlertEscapeResponse(alert);
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        if (NSApp.modalWindow == alert.window && event.keyCode == kVK_Escape) {
            [NSApp stopModalWithCode:escape];
            return nil;
        }
        return event;
    }];
    @try { return [alert runModal]; }
    @finally { [NSEvent removeMonitor:monitor]; }
}

