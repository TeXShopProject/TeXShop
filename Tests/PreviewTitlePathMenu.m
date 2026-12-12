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
static NSEvent *clickAt(NSWindow *window, NSPoint point, NSEventModifierFlags flags, NSEventType type) {
    return [NSEvent mouseEventWithType:type location:point modifierFlags:flags timestamp:123
        windowNumber:window.windowNumber context:nil eventNumber:12 clickCount:1 pressure:0.5];
}
static NSEvent *click(NSWindow *window, NSView *view, NSEventModifierFlags flags, NSEventType type) {
    NSPoint point = [view convertPoint:NSMakePoint(NSMidX(view.bounds), NSMidY(view.bounds)) toView:nil];
    return clickAt(window, point, flags, type);
}
// The AppKit title field is found only by the test, to see where the title text really is.
static BOOL forwards(NSWindow *window, NSPoint point) {
    NSEvent *forward = TSPreviewTitlePathMenuEvent(window, clickAt(window, point, NSEventModifierFlagCommand, NSEventTypeLeftMouseDown));
    NSButton *icon = [window standardWindowButton:NSWindowDocumentIconButton];
    return forward && NSPointInRect(forward.locationInWindow, [icon convertRect:icon.bounds toView:nil]);
}
// A document that autosaves in place gets AppKit's button after the title (versions, Rename, Move To).
@interface AutosavedDocument : NSDocument
@end
@implementation AutosavedDocument
+ (BOOL)autosavesInPlace { return YES; }
- (void)makeWindowControllers {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"test"];
    window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    [self addWindowController:[[NSWindowController alloc] initWithWindow:window]];
}
- (NSData *)dataOfType:(NSString *)typeName error:(NSError **)outError { return [NSData data]; }
- (BOOL)readFromData:(NSData *)data ofType:(NSString *)typeName error:(NSError **)outError { return YES; }
@end
static void checkAllKinds(NSWindow *window, NSPoint point, BOOL forwarded, NSString *message) {
    for (NSArray *kind in @[@[@(NSEventTypeLeftMouseDown), @(NSEventModifierFlagCommand)], @[@(NSEventTypeRightMouseDown), @0],
                            @[@(NSEventTypeLeftMouseDown), @(NSEventModifierFlagControl)]]) {
        NSEvent *event = clickAt(window, point, [kind[1] unsignedIntegerValue], [kind[0] unsignedIntegerValue]);
        check((TSPreviewTitlePathMenuEvent(window, event) != nil) == forwarded, message);
    }
}
@interface ItemSource : NSObject <NSToolbarDelegate>
@end
@interface SearchSource : NSObject <NSToolbarDelegate>
@end
@implementation SearchSource
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"s"]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"s"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    return [[NSSearchToolbarItem alloc] initWithItemIdentifier:identifier];
}
@end
@implementation ItemSource
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"b"]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"b"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.view = [NSButton buttonWithTitle:@"Button" target:nil action:nil];
    return item;
}
@end
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        for (NSNumber *style in @[@-1, @(NSWindowToolbarStyleExpanded), @(NSWindowToolbarStyleUnified)])
        for (NSNumber *windowWidth in @[@1000, @320]) {
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, windowWidth.doubleValue, 400)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                backing:NSBackingStoreBuffered defer:NO];
            if (style.integerValue >= 0) {
                window.toolbarStyle = style.integerValue;
                window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"test"];
                window.styleMask |= NSWindowStyleMaskFullSizeContentView;
            }
            window.representedURL = [NSURL fileURLWithPath:@"/tmp/日本語 空白/sample.pdf"];
            for (NSString *name in @[@"sample.pdf", @"/tmp/日本語 空白/sample.pdf",
                                     @"/Users/someone/Documents/日本語の長いフォルダ名/さらに深いフォルダ/another level/sample.pdf"]) {
                window.title = name;
                [window layoutIfNeeded];
                // macOS 27 shows the icon of a Unified title bar only under the pointer; earlier
                // systems show it all the time.
                [window standardWindowButton:NSWindowDocumentIconButton].hidden = NO;
                NSTextField *title = titleField(window.contentView.superview, name);
                check(title != nil, @"the actual AppKit title field is available");
                // The whole visible text forwards: its beginning, its end, a truncated end, and the gap after the icon.
                NSRect field = [title convertRect:title.bounds toView:nil];
                CGFloat textWidth = MIN(NSWidth(field), title.cell.cellSize.width);
                CGFloat y = NSMidY([[window standardWindowButton:NSWindowDocumentIconButton] convertRect:
                    [window standardWindowButton:NSWindowDocumentIconButton].bounds toView:nil]);
                check(forwards(window, NSMakePoint(NSMinX(field) + 1, y)), @"the first letter of the title forwards");
                check(forwards(window, NSMakePoint(NSMinX(field) + textWidth - 1, y)), @"the last letter shown forwards");
                check(forwards(window, NSMakePoint(NSMinX(field) - 1, y)), @"the gap after the icon forwards");
                check(!forwards(window, NSMakePoint(NSMinX(field) + textWidth + 40, y)), @"the title bar well past the title does not forward");
                check(!forwards(window, NSMakePoint(NSMinX(field) + 1, y + 30)) && !forwards(window, NSMakePoint(NSMinX(field) + 1, y - 30)),
                    @"above and below the title row nothing forwards");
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
                    NSEvent *past = clickAt(window, NSMakePoint(NSMinX(field) + textWidth + 40, y),
                        [kind[1] unsignedIntegerValue], [kind[0] unsignedIntegerValue]);
                    check(TSPreviewTitlePathMenuEvent(window, past) == nil,
                        @"right-clicks and Control-clicks well past the title are unchanged");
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
                // While the title is renamed, Command-clicks go to the text being edited.
                title.editable = YES;
                if ([window makeFirstResponder:title]) {
                    check(TSPreviewTitlePathMenuEvent(window, original) == nil, @"clicks in the title being renamed are not forwarded");
                    check(TSPreviewTitlePathMenuEvent(window, click(window, title, 0, NSEventTypeRightMouseDown)) == nil,
                        @"right-clicks in the title being renamed are not forwarded");
                    [window makeFirstResponder:nil];
                    title.editable = NO;
                    check(TSPreviewTitlePathMenuEvent(window, original) != nil, @"after renaming, clicks on the title forward again");
                } else {
                    check(NO, @"fixture: the title field can be edited");
                }
                title.editable = NO;
                // Editing a field in the window's content does not keep the title from forwarding.
                NSTextField *contentField = [NSTextField textFieldWithString:@"x"];
                contentField.frame = NSMakeRect(10, 50, 100, 22);
                [window.contentView addSubview:contentField];
                check([window makeFirstResponder:contentField] && TSPreviewTitlePathMenuEvent(window, original) != nil,
                      @"editing a field in the content keeps the title forwarding");
                [window makeFirstResponder:nil];
                [contentField removeFromSuperview];
                NSTextField *body = [NSTextField labelWithString:name];
                body.frame = NSMakeRect(10, 100, 800, 30);
                [window.contentView addSubview:body];
                check(TSPreviewTitlePathMenuEvent(window, click(window, body, NSEventModifierFlagCommand, NSEventTypeLeftMouseDown)) == nil,
                    @"a content label matching the title is not forwarded");
                [body removeFromSuperview];
            }
            // A toolbar item that shares the row with the title keeps its clicks.
            if (style.integerValue == NSWindowToolbarStyleUnified && windowWidth.doubleValue > 500) {
                ItemSource *source = [ItemSource new];
                NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"items"];
                toolbar.delegate = source;
                window.toolbar = toolbar;
                // A title longer than the row is cut short before the item; its measured width reaches past the item.
                window.title = [@"/Users/someone/Documents/日本語の長いフォルダ名/さらに深いフォルダ" stringByAppendingString:
                    [@"" stringByPaddingToLength:300 withString:@"/another level" startingAtIndex:0]];
                [window layoutIfNeeded];
                [window displayIfNeeded];
                [window standardWindowButton:NSWindowDocumentIconButton].hidden = NO;
                NSView *view = toolbar.visibleItems.firstObject.view;
                check(view.window == window, @"the toolbar item is in the window");
                NSRect itemRect = [view convertRect:view.bounds toView:nil];
                NSButton *icon = [window standardWindowButton:NSWindowDocumentIconButton];
                NSRect iconRect = [icon convertRect:icon.bounds toView:nil];
                NSPoint inItem = NSMakePoint(NSMidX(itemRect), NSMidY(iconRect));
                check(NSPointInRect(inItem, itemRect), @"the toolbar item shares the row with the title");
                check(!forwards(window, inItem) && TSPreviewTitlePathMenuEvent(window, clickAt(window, inItem, 0, NSEventTypeRightMouseDown)) == nil,
                    @"a toolbar item in the title's row keeps its clicks");
                window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"test"];
                window.toolbar.delegate = nil;
            }
            // Typing in the search field of the toolbar does not keep the title from forwarding.
            if (style.integerValue >= 0) {
                SearchSource *searchSource = [SearchSource new];
                NSToolbar *previous = window.toolbar;
                NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"search"];
                toolbar.delegate = searchSource;
                window.toolbar = toolbar;
                window.title = @"sample.pdf";
                [window layoutIfNeeded];
                [window displayIfNeeded];
                [window standardWindowButton:NSWindowDocumentIconButton].hidden = NO;
                NSSearchField *search = ((NSSearchToolbarItem *)toolbar.items.firstObject).searchField;
                NSTextField *title = titleField(window.contentView.superview, window.title);
                NSEvent *original = click(window, title, NSEventModifierFlagCommand, NSEventTypeLeftMouseDown);
                check(search.window == window && [window makeFirstResponder:search] && [window.firstResponder isKindOfClass:NSText.class],
                      @"fixture: the toolbar's search field is being edited");
                check(TSPreviewTitlePathMenuEvent(window, original) != nil, @"editing the toolbar's search field keeps the title forwarding");
                [window makeFirstResponder:nil];
                window.toolbar = previous;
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
        // The button after the title of an autosaved document keeps its clicks; the title next to it forwards.
        for (NSNumber *width in @[@1000, @600, @360])
        for (NSString *name in @[@"foo.tex", @"/Users/someone/Documents/日本語の長いフォルダ名/さらに深いフォルダ/another level/foo.tex"]) {
            AutosavedDocument *document = [AutosavedDocument new];
            document.fileURL = [NSURL fileURLWithPath:@"/tmp/foo.tex"];
            document.fileType = @"public.plain-text";
            [document makeWindowControllers];
            NSWindowController *controller = document.windowControllers.firstObject;
            NSWindow *window = controller.window;
            [window setContentSize:NSMakeSize(width.doubleValue, 400)];
            [controller synchronizeWindowTitleWithDocumentName];
            window.title = name;
            [window layoutIfNeeded];
            [window displayIfNeeded];
            NSButton *versions = [window standardWindowButton:NSWindowDocumentVersionsButton];
            check(versions.window == window && !versions.isHiddenOrHasHiddenAncestor, @"fixture: the button after the title is shown");
            NSRect versionsRect = [versions convertRect:versions.bounds toView:nil];
            NSPoint inButton = NSMakePoint(NSMidX(versionsRect), NSMidY(versionsRect));
            NSTextField *title = titleField(window.contentView.superview, name);
            NSRect field = [title convertRect:title.bounds toView:nil];
            check(title != nil && NSMinX(field) + 1 < NSMinX(versionsRect), @"fixture: the title is before the button");
            checkAllKinds(window, inButton, NO, @"the button after the title of an autosaved document keeps its clicks");
            checkAllKinds(window, NSMakePoint(NSMinX(field) + 1, inButton.y), YES, @"the title next to the button forwards");
            [window close];
            [document close];
        }
        // A title bar accessory that the measured title would reach keeps its clicks.
        {
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 400)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                backing:NSBackingStoreBuffered defer:NO];
            window.representedURL = [NSURL fileURLWithPath:@"/tmp/sample.pdf"];
            window.title = [@"/Users/someone/Documents/日本語の長いフォルダ名" stringByAppendingString:
                [@"" stringByPaddingToLength:300 withString:@"/another level" startingAtIndex:0]];
            NSTitlebarAccessoryViewController *accessory = [NSTitlebarAccessoryViewController new];
            accessory.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 22)];
            accessory.layoutAttribute = NSLayoutAttributeRight;
            [window addTitlebarAccessoryViewController:accessory];
            [window layoutIfNeeded];
            [window displayIfNeeded];
            NSButton *icon = [window standardWindowButton:NSWindowDocumentIconButton];
            NSRect iconRect = [icon convertRect:icon.bounds toView:nil];
            NSRect accessoryRect = [accessory.view convertRect:accessory.view.bounds toView:nil];
            NSPoint inAccessory = NSMakePoint(NSMidX(accessoryRect), NSMidY(iconRect));
            check(NSPointInRect(inAccessory, accessoryRect), @"fixture: the accessory shares the row with the title");
            check(NSMaxX(iconRect) + TSPreviewTitlePathMenuTitleWidth(window) > inAccessory.x,
                @"fixture: the measured title reaches the accessory");
            checkAllKinds(window, inAccessory, NO, @"a title bar accessory in the title's row keeps its clicks");
            checkAllKinds(window, NSMakePoint(NSMaxX(iconRect) + 10, NSMidY(iconRect)), YES, @"the title before the accessory forwards");
        }
        // In a Unified title bar, the search field of the toolbar keeps its clicks even where a long title would reach.
        {
            SearchSource *searchSource = [SearchSource new];
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 400)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                backing:NSBackingStoreBuffered defer:NO];
            window.toolbarStyle = NSWindowToolbarStyleUnified;
            NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"unified-search"];
            toolbar.delegate = searchSource;
            window.toolbar = toolbar;
            window.styleMask |= NSWindowStyleMaskFullSizeContentView;
            window.representedURL = [NSURL fileURLWithPath:@"/tmp/sample.pdf"];
            window.title = [@"/Users/someone/Documents/日本語の長いフォルダ名" stringByAppendingString:
                [@"" stringByPaddingToLength:300 withString:@"/another level" startingAtIndex:0]];
            [window layoutIfNeeded];
            [window displayIfNeeded];
            NSButton *icon = [window standardWindowButton:NSWindowDocumentIconButton];
            icon.hidden = NO;
            NSRect iconRect = [icon convertRect:icon.bounds toView:nil];
            NSSearchField *search = ((NSSearchToolbarItem *)toolbar.items.firstObject).searchField;
            NSRect searchRect = [search convertRect:search.bounds toView:nil];
            NSPoint inSearch = NSMakePoint(NSMidX(searchRect), NSMidY(searchRect));
            if (search.window == window && inSearch.y >= NSMinY(iconRect) && inSearch.y <= NSMaxY(iconRect)
                && NSMaxX(iconRect) + TSPreviewTitlePathMenuTitleWidth(window) > inSearch.x)
                checkAllKinds(window, inSearch, NO, @"the toolbar's search field in the title's row keeps its clicks");
            else
                printf("note: the search field does not share the title's row here; not checked\n");
        }
        printf("PASS: %lu preview title path menu checks\n", (unsigned long)checks);
    }
}
