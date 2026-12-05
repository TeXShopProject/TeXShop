// The ? of the sheet that changes the encoding (status bar) opens the section
// "change_encoding" of TeXShop's own help book. The alert is built by the production
// lines of -[TSDocument statusBarChoseEncoding:] and its help button is clicked in a
// window that is never ordered on screen; NSHelpManager only records what it is asked.
// The book is named by helpd's identifier "<book name>*<version>", after the books of the
// bundle are registered: by its title alone helpd may look in another TeXShop's book. A section
// asked for before the books were registered waits until helpd has had time for them, counted from
// the registration; only the section asked for last opens then. A failed registration is tried again.
// argv[1] picks the case: "sheet" (the ? registers the books), "launch" (registered at launch, the
// sections are asked for later), "late" (a section asked for after the time, while the main queue was busy) or "late-long" (busy for longer).
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSHelpAnchor.h"
#define REQUIRE(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "FAIL: line %d: %s\n", __LINE__, #__VA_ARGS__); exit(1); } } while (0)

// What NSHelpManager was asked, in order: @[anchor, book], @[@"register", bundle path] or
// @[@"find", query, book]. A nil book, which looks in every help book, is recorded as EveryBook.
static NSMutableArray<NSArray<NSString *> *> *Opened;
static NSString *const EveryBook = @"<every help book>";
static void RecordOpenHelpAnchor(id receiver, SEL selector, NSString *_Nullable anchor, NSString *_Nullable book)
{
    REQUIRE(anchor != nil);
    [Opened addObject:@[anchor, book ?: EveryBook]];
}
static BOOL RegistrationSucceeds;
static BOOL RecordRegisterBooks(id receiver, SEL selector, NSBundle *bundle)
{
    [Opened addObject:@[@"register", bundle.bundlePath]];
    return RegistrationSucceeds;
}
static void RecordFindString(id receiver, SEL selector, NSString *_Nullable query, NSString *_Nullable book)
{
    REQUIRE(query != nil);
    [Opened addObject:@[@"find", query, book ?: EveryBook]];
}

static NSButton *_Nullable HelpButton(NSView *view)
{
    if ([view isKindOfClass:NSButton.class]) {
        NSButton *button = (NSButton *)view;  // Swift: view as? NSButton
        if (button.bezelStyle == NSBezelStyleHelpButton)
            return button;
    }
    for (NSView *sub in view.subviews) {
        NSButton *found = HelpButton(sub);
        if (found != nil)
            return found;
    }
    return nil;
}

static BOOL HasOpened(void)
{
    for (NSArray *entry in Opened)
        if (![entry[0] isEqualToString:@"register"] && ![entry[0] isEqualToString:@"find"])
            return YES;
    return NO;
}

// Runs the main queue until a section is opened, at most for seconds; returns the time it took.
static NSTimeInterval WaitForOpen(NSTimeInterval seconds)
{
    NSDate *start = [NSDate date];
    while (!HasOpened() && -start.timeIntervalSinceNow < seconds)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    return -start.timeIntervalSinceNow;
}

// Runs the main queue for seconds.
static void RunFor(NSTimeInterval seconds)
{
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

// Clicks the help button of alert without waiting for anything.
static void PressHelp(NSAlert *alert)
{
    [alert layout];
    NSView *content = alert.window.contentView;
    REQUIRE(content != nil);
    NSButton *help = HelpButton(content);
    REQUIRE(help != nil);
    REQUIRE(!alert.window.isVisible);
    [help performClick:nil];
}

// Clicks the help button of alert and returns what NSHelpManager was asked, until a section
// is opened; *waited is how long that took.
static NSArray<NSArray *> *ClickHelp(NSAlert *alert, NSTimeInterval *waited)
{
    [Opened removeAllObjects];
    PressHelp(alert);
    NSTimeInterval time = WaitForOpen(8);
    if (waited) *waited = time;
    return [Opened copy];
}

// Opens anchor with the helper; the same as ClickHelp.
static NSArray<NSArray *> *OpenAnchor(NSString *anchor, NSTimeInterval *waited)
{
    [Opened removeAllObjects];
    [TSHelpAnchor openAnchor:anchor];
    NSTimeInterval time = WaitForOpen(5);
    if (waited) *waited = time;
    return [Opened copy];
}

static NSAlert *ProductionEncodingAlert(NSString *name)
{
@@PRODUCTION_ALERT@@
    return alert;
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    Opened = [NSMutableArray array];
    Class manager = NSHelpManager.class;
    method_setImplementation(class_getInstanceMethod(manager, @selector(openHelpAnchor:inBook:)), (IMP)RecordOpenHelpAnchor);
    method_setImplementation(class_getInstanceMethod(manager, @selector(findString:inBook:)), (IMP)RecordFindString);
    method_setImplementation(class_getInstanceMethod(manager, @selector(registerBooksInBundle:)), (IMP)RecordRegisterBooks);
    NSString *name = @"@@BOOK@@";
    NSString *book = @"@@BOOK@@*@@VERSION@@";
    NSArray *registered = @[@"register", NSBundle.mainBundle.bundlePath];
    NSString *bookName = TSHelpAnchor.helpBookName;
    REQUIRE(bookName != nil && [bookName isEqualToString:name]);
    NSString *identifier = [TSHelpAnchor helpBookIdentifierForBundle:NSBundle.mainBundle];
    REQUIRE(identifier != nil && [identifier isEqualToString:book]);

    // AppKit's own route, without a delegate: the anchor goes to every help book (nil),
    // which is how the sheet showed the Mac User Guide.
    NSAlert *plain = [NSAlert new];
    plain.showsHelp = YES;
    plain.helpAnchor = @"change_encoding";
    NSArray *control = ClickHelp(plain, NULL);
    printf("without delegate: %s\n", control.description.UTF8String);
    REQUIRE(control.count == 1 && [control[0][0] isEqualToString:@"change_encoding"] && [control[0][1] isEqualToString:EveryBook]);

    // While helpd refuses the books, every section registers them again and opens at once.
    NSTimeInterval waited0 = 0;
    RegistrationSucceeds = NO;
    for (int i = 0; i < 2; i++) {
        NSArray *refused = OpenAnchor(@"marks", &waited0);
        printf("registration refused: %s after %.2f s\n", refused.description.UTF8String, waited0);
        REQUIRE(refused.count == 2 && [refused[0] isEqual:registered] && [refused[1] isEqual:(@[@"marks", book])]);
        REQUIRE(waited0 < 0.5);
    }

    // Sections asked for while helpd has time for the books: only the last one opens, once, when
    // that time since the registration is over, and nothing is opened after it.
    RegistrationSucceeds = YES;
    REQUIRE(argc == 6);
    NSString *mode = @(argv[1]);
    NSAlert *alert = ProductionEncodingAlert(@"Unicode (UTF-8)");
    REQUIRE(alert.showsHelp);
    NSString *alertAnchor = alert.helpAnchor;
    REQUIRE(alertAnchor != nil && [alertAnchor isEqualToString:@"change_encoding"]);
    REQUIRE(alert.buttons.count == 3);
    [Opened removeAllObjects];
    NSDate *registeredAt = [NSDate date];
    NSString *last = @"texroot_search";
    if ([mode isEqualToString:@"sheet"]) {
        // The ? of the production sheet registers the books; marks and texroot_search (twice) follow.
        PressHelp(alert);
        REQUIRE([Opened isEqual:@[registered]]);
        RunFor(1.0);
        [TSHelpAnchor openAnchor:@"marks"];
        RunFor(1.2);
        [TSHelpAnchor openAnchor:@"texroot_search"];
        [TSHelpAnchor openAnchor:@"texroot_search"];
    } else if ([mode isEqualToString:@"launch"]) {
        // Registered when the application finished launching; the sheet's ? a second later, then
        // texroot_search, and the ? again last.
        [TSHelpAnchor registerHelpBooks];
        REQUIRE([Opened isEqual:@[registered]]);
        RunFor(1.0);
        PressHelp(alert);
        RunFor(1.2);
        [TSHelpAnchor openAnchor:@"texroot_search"];
        PressHelp(alert);
        last = @"change_encoding";
    } else {
        // marks waits; the main queue is busy past the time, then texroot_search opens at once,
        // and marks, overtaken, does not open after it.
        // "late-long" is busy longer than the 5 seconds the others are watched.
        REQUIRE([mode isEqualToString:@"late"] || [mode isEqualToString:@"late-long"]);
        [TSHelpAnchor registerHelpBooks];
        [TSHelpAnchor openAnchor:@"marks"];
        [NSThread sleepForTimeInterval:[mode isEqualToString:@"late"] ? 3.3 : 5.2];
        [TSHelpAnchor openAnchor:@"texroot_search"];
        REQUIRE([Opened isEqual:(@[registered, @[@"texroot_search", book]])]);
    }
    BOOL late = [mode hasPrefix:@"late"];
    WaitForOpen(8);
    NSTimeInterval opened = -registeredAt.timeIntervalSinceNow;
    // Watched until 5 seconds after the registration, and for 2 seconds after a late section opened,
    // so that a section left waiting would open while watched.
    RunFor(late ? 2 : 5 - opened);
    printf("%s: %s, opened %.2f s after the registration\n", mode.UTF8String, Opened.description.UTF8String, opened);
    REQUIRE([Opened isEqual:(@[registered, @[last, book]])]);
    // In "late" texroot_search opened as soon as the main queue was free (checked above), however
    // long that took; the others open when the time since the registration is over.
    if (!late)
        REQUIRE(opened > 2.7 && opened < 3.6);

    // Once registered, the books are not registered again, and every section opens at once.
    NSTimeInterval waited = 0;
    for (NSString *anchor in @[@"change_encoding", @"marks", @"texroot_search"]) {
        NSArray *again = [anchor isEqualToString:@"change_encoding"] ? ClickHelp(alert, &waited) : OpenAnchor(anchor, &waited);
        printf("%s: %s after %.2f s\n", anchor.UTF8String, again.description.UTF8String, waited);
        REQUIRE(again.count == 1 && [again[0] isEqual:(@[anchor, book])]);
        REQUIRE(waited < 0.5);
    }
    [Opened removeAllObjects];
    [TSHelpAnchor registerHelpBooks];
    REQUIRE(Opened.count == 0);

    // Without a version (or with one that is not a string) the identifier is the book name; without
    // a book name (or with an empty one) there is none.
    NSMutableArray<NSBundle *> *bundles = [NSMutableArray array];
    for (int i = 2; i < 6; i++) {
        NSBundle *bundle = [NSBundle bundleWithPath:@(argv[i])];
        REQUIRE(bundle != nil);
        [bundles addObject:bundle];
    }
    NSString *unversioned = [TSHelpAnchor helpBookIdentifierForBundle:bundles[0]];
    REQUIRE(unversioned != nil && [unversioned isEqualToString:name]);
    REQUIRE([TSHelpAnchor helpBookIdentifierForBundle:bundles[1]] == nil);
    NSString *numeric = [TSHelpAnchor helpBookIdentifierForBundle:bundles[2]];
    REQUIRE(numeric != nil && [numeric isEqualToString:name]);
    REQUIRE([TSHelpAnchor helpBookIdentifierForBundle:bundles[3]] == nil);

    // An alert of the helper without an anchor leaves it to AppKit.
    NSAlert *empty = [NSAlert new];
    [TSHelpAnchor showHelpButtonInAlert:empty anchor:@""];
    REQUIRE([TSHelpAnchor.sharedInstance alertShowHelp:empty] == NO);

    printf("PASS (%s): the ? of the encoding sheet opens change_encoding in %s\n", mode.UTF8String, book.UTF8String);
} return 0; }
