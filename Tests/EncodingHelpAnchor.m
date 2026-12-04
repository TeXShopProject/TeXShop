// The ? of the sheet that changes the encoding (status bar) opens the section
// "change_encoding" of TeXShop's own help book. The alert is built by the production
// lines of -[TSDocument statusBarChoseEncoding:] and its help button is clicked in a
// window that is never ordered on screen; NSHelpManager only records what it is asked.
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSHelpAnchor.h"
#define REQUIRE(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "FAIL: line %d: %s\n", __LINE__, #__VA_ARGS__); exit(1); } } while (0)

static NSMutableArray<NSArray *> *Opened;
static void RecordOpenHelpAnchor(id receiver, SEL selector, NSString *anchor, NSString *book)
{
    [Opened addObject:@[anchor ?: (id)NSNull.null, book ?: (id)NSNull.null]];
}
static void RecordFindString(id receiver, SEL selector, NSString *query, NSString *book)
{
    [Opened addObject:@[@"find", query ?: (id)NSNull.null, book ?: (id)NSNull.null]];
}

static NSButton *HelpButton(NSView *view)
{
    if ([view isKindOfClass:NSButton.class] && ((NSButton *)view).bezelStyle == NSBezelStyleHelpButton)
        return (NSButton *)view;
    for (NSView *sub in view.subviews) {
        NSButton *found = HelpButton(sub);
        if (found) return found;
    }
    return nil;
}

// Clicks the help button of alert and returns what NSHelpManager was asked to open.
static NSArray<NSArray *> *ClickHelp(NSAlert *alert)
{
    [Opened removeAllObjects];
    [alert layout];
    NSButton *help = HelpButton(alert.window.contentView);
    REQUIRE(help != nil);
    REQUIRE(!alert.window.isVisible);
    [help performClick:nil];
    return [Opened copy];
}

static NSAlert *ProductionEncodingAlert(NSString *name)
{
@@PRODUCTION_ALERT@@
    return alert;
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    Opened = [NSMutableArray array];
    Class manager = NSHelpManager.class;
    method_setImplementation(class_getInstanceMethod(manager, @selector(openHelpAnchor:inBook:)), (IMP)RecordOpenHelpAnchor);
    method_setImplementation(class_getInstanceMethod(manager, @selector(findString:inBook:)), (IMP)RecordFindString);
    NSString *book = @"@@BOOK@@";
    REQUIRE([TSHelpAnchor.helpBookName isEqualToString:book]);

    // AppKit's own route, without a delegate: the anchor goes to every help book (nil),
    // which is how the sheet showed the Mac User Guide.
    NSAlert *plain = [NSAlert new];
    plain.showsHelp = YES;
    plain.helpAnchor = @"change_encoding";
    NSArray *control = ClickHelp(plain);
    printf("without delegate: %s\n", control.description.UTF8String);
    REQUIRE(control.count == 1 && [control[0][0] isEqual:@"change_encoding"] && control[0][1] == NSNull.null);

    // The production sheet.
    NSAlert *alert = ProductionEncodingAlert(@"Unicode (UTF-8)");
    REQUIRE(alert.showsHelp);
    REQUIRE([alert.helpAnchor isEqualToString:@"change_encoding"]);
    REQUIRE(alert.buttons.count == 3);
    NSArray *opened = ClickHelp(alert);
    printf("encoding sheet: %s\n", opened.description.UTF8String);
    REQUIRE(opened.count == 1);
    REQUIRE([opened[0] isEqual:(@[@"change_encoding", book])]);

    // An alert of the helper without an anchor leaves it to AppKit.
    NSAlert *empty = [NSAlert new];
    [TSHelpAnchor showHelpButtonInAlert:empty anchor:@""];
    REQUIRE([TSHelpAnchor.sharedInstance alertShowHelp:empty] == NO);

    printf("PASS: the ? of the encoding sheet opens change_encoding in %s\n", book.UTF8String);
} return 0; }
