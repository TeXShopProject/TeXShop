#import <Cocoa/Cocoa.h>
#import "TSPreviewTitlePathMenu.h"

static NSUInteger checks;
static void check(BOOL value, NSString *message) {
    checks++;
    if (!value) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
static NSTextField *titleField(NSView *view, NSString *title) {
    if ([view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue isEqual:title])
        return (NSTextField *)view;
    for (NSView *child in view.subviews) {
        NSTextField *found = titleField(child, title);
        if (found) return found;
    }
    return nil;
}
static NSEvent *click(NSWindow *window, NSView *view, NSEventModifierFlags flags, NSEventType type) {
    NSPoint point = [view convertPoint:NSMakePoint(NSMidX(view.bounds), NSMidY(view.bounds)) toView:nil];
    return [NSEvent mouseEventWithType:type location:point modifierFlags:flags timestamp:123
        windowNumber:window.windowNumber context:nil eventNumber:12 clickCount:1 pressure:0.5];
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        for (NSNumber *fullSize in @[@NO, @YES]) {
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 400)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                backing:NSBackingStoreBuffered defer:NO];
            if (fullSize.boolValue) {
                window.toolbarStyle = NSWindowToolbarStyleExpanded;
                window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"test"];
                window.styleMask |= NSWindowStyleMaskFullSizeContentView;
            }
            window.representedURL = [NSURL fileURLWithPath:@"/tmp/日本語 空白/sample.pdf"];
            for (NSString *name in @[@"sample.pdf", @"/tmp/日本語 空白/sample.pdf"]) {
                window.title = name;
                [window layoutIfNeeded];
                NSTextField *title = titleField(window.contentView.superview, name);
                check(title != nil, @"the actual AppKit title field is available");
                NSEvent *original = click(window, title, NSEventModifierFlagCommand, NSEventTypeLeftMouseDown);
                NSEvent *forward = TSPreviewTitlePathMenuEvent(window, original);
                check(forward != nil, @"both file-name and full-path titles forward the click");
                NSButton *icon = [window standardWindowButton:NSWindowDocumentIconButton];
                NSRect iconRect = [icon convertRect:icon.bounds toView:nil];
                check(NSPointInRect(forward.locationInWindow, iconRect), @"the click is forwarded to the standard document icon");
                check(forward.modifierFlags == original.modifierFlags && forward.windowNumber == original.windowNumber
                    && forward.timestamp == original.timestamp && forward.eventNumber == original.eventNumber,
                    @"event modifiers and identifying information are preserved");
                for (NSArray *kind in @[@[@(NSEventTypeRightMouseDown), @0], @[@(NSEventTypeRightMouseDown), @(NSEventModifierFlagControl)],
                                        @[@(NSEventTypeLeftMouseDown), @(NSEventModifierFlagControl)]]) {
                    NSEvent *secondary = click(window, title, [kind[1] unsignedIntegerValue], [kind[0] unsignedIntegerValue]);
                    NSEvent *moved = TSPreviewTitlePathMenuEvent(window, secondary);
                    check(moved != nil && NSPointInRect(moved.locationInWindow, iconRect) && moved.type == secondary.type
                        && moved.modifierFlags == secondary.modifierFlags,
                        @"right-clicks and Control-clicks on the title go to the document icon as the same kind of click");
                }
                check(TSPreviewTitlePathMenuEvent(window, click(window, title, 0, NSEventTypeRightMouseUp)) == nil,
                    @"right mouse-up events are unchanged");
                check(TSPreviewTitlePathMenuEvent(window, click(window, icon, 0, NSEventTypeRightMouseDown)) == nil,
                    @"right-clicks on the document icon use the existing handling");
                check(TSPreviewTitlePathMenuEvent(window, click(window, title, 0, NSEventTypeLeftMouseDown)) == nil,
                    @"ordinary title clicks are unchanged");
                check(TSPreviewTitlePathMenuEvent(window, click(window, title, NSEventModifierFlagOption | NSEventModifierFlagShift, NSEventTypeLeftMouseDown)) == nil,
                    @"Option- and Shift-clicks on the title are unchanged");
                check(TSPreviewTitlePathMenuEvent(window, click(window, title, NSEventModifierFlagCommand, NSEventTypeLeftMouseUp)) == nil,
                    @"mouse-up events are unchanged");
                check(TSPreviewTitlePathMenuEvent(window, click(window, icon, NSEventModifierFlagCommand, NSEventTypeLeftMouseDown)) == nil,
                    @"clicks on the document icon use the existing handling");
                title.editable = YES;
                check(TSPreviewTitlePathMenuEvent(window, original) == nil, @"clicks in editable fields are not forwarded");
                title.editable = NO;
                NSTextField *body = [NSTextField labelWithString:name];
                body.frame = NSMakeRect(10, 100, 800, 30);
                [window.contentView addSubview:body];
                check(TSPreviewTitlePathMenuEvent(window, click(window, body, NSEventModifierFlagCommand, NSEventTypeLeftMouseDown)) == nil,
                    @"a content label matching the title is not forwarded");
                [body removeFromSuperview];
            }
            NSURL *url = window.representedURL;
            NSTextField *title = titleField(window.contentView.superview, window.title);
            NSEvent *original = click(window, title, NSEventModifierFlagCommand, NSEventTypeLeftMouseDown);
            window.representedURL = nil;
            check(TSPreviewTitlePathMenuEvent(window, original) == nil, @"no menu is requested without a represented file");
            window.representedURL = url;
            window.titleVisibility = NSWindowTitleHidden;
            check(TSPreviewTitlePathMenuEvent(window, original) == nil, @"clicks on a hidden title are not forwarded");
        }
        printf("PASS: %lu preview title path menu checks\n", (unsigned long)checks);
    }
}
