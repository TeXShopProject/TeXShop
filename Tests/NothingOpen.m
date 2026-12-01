// SPDX-License-Identifier: GPL-2.0-or-later
// When Nothing Else Is Open: the choice from MakeEmptyDocument, the values written, the menu, what TeXShop does, search.
#import <Cocoa/Cocoa.h>
#import "TSSettingsNothingOpen.h"
#import "TSSettingsSearch.h"
#import "TSSettingsCategory.h"

static int failures;
#define CHECK(cond, name) do { if (!(cond)) { fprintf(stderr, "FAIL: %s\n", name); failures++; } } while (0)

// Memory-only settings: nothing is written to a real settings domain.
@interface TSProbeDefaults : NSUserDefaults
@property (strong) NSMutableDictionary *values;
@end
@implementation TSProbeDefaults
- (instancetype)init { self = [super initWithSuiteName:@"org.texshop.tests.nothing-open.unused"]; _values = [NSMutableDictionary dictionary]; return self; }
- (void)setBool:(BOOL)value forKey:(NSString *)key { self.values[key] = @(value); }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { self.values[key] = @(value); }
- (void)setObject:(id)value forKey:(NSString *)key { if (value) self.values[key] = value; else [self.values removeObjectForKey:key]; }
- (void)removeObjectForKey:(NSString *)key { [self.values removeObjectForKey:key]; }
- (id)objectForKey:(NSString *)key { return self.values[key]; }
- (BOOL)boolForKey:(NSString *)key { return [self.values[key] boolValue]; }
@end

static TSNothingOpenAction ActionWith(NSDictionary *values)
{
    TSProbeDefaults *defaults = [TSProbeDefaults new]; [defaults.values addEntriesFromDictionary:values];
    return TSNothingOpenActionInDefaults(defaults);
}

int main(int argc __unused, const char **argv)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSBundle *bundle = [NSBundle bundleWithPath:@(argv[1])];
        NSString *key = TSNothingOpenActionKey;
        CHECK([key isEqual:@"NoDocumentAction"], "The setting is NoDocumentAction");

        // The choice of earlier versions carries over; NoDocumentAction, once written, decides.
        CHECK(ActionWith(@{@"MakeEmptyDocument": @YES}) == TSNothingOpenNewDocument, "MakeEmptyDocument YES creates a new document");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @NO}) == TSNothingOpenDoNothing, "MakeEmptyDocument NO does nothing");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @"YES"}) == TSNothingOpenNewDocument, "A string YES written by defaults counts");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @YES, key: @1}) == TSNothingOpenShowOpenPanel, "NoDocumentAction decides over MakeEmptyDocument");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @NO, key: @0}) == TSNothingOpenNewDocument, "NoDocumentAction 0 creates a new document");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @YES, key: @2}) == TSNothingOpenDoNothing, "NoDocumentAction 2 does nothing");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @YES, key: @"1"}) == TSNothingOpenShowOpenPanel, "A string 1 written by defaults counts");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @NO, key: @7}) == TSNothingOpenDoNothing, "A value out of range falls back to MakeEmptyDocument");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @YES, key: @(-1)}) == TSNothingOpenNewDocument, "A negative value falls back to MakeEmptyDocument");
        CHECK(ActionWith(@{@"MakeEmptyDocument": @YES, key: @[]}) == TSNothingOpenNewDocument, "A value of another kind is ignored");

        // Each choice writes NoDocumentAction, and MakeEmptyDocument for earlier versions.
        TSProbeDefaults *defaults = [TSProbeDefaults new];
        TSNothingOpenWrite(defaults, TSNothingOpenShowOpenPanel);
        CHECK([defaults.values[key] isEqual:@1] && [defaults.values[@"MakeEmptyDocument"] isEqual:@NO], "The Open dialog writes 1, and NO for earlier versions");
        TSNothingOpenWrite(defaults, TSNothingOpenNewDocument);
        CHECK([defaults.values[key] isEqual:@0] && [defaults.values[@"MakeEmptyDocument"] isEqual:@YES], "A new document writes 0 and YES");
        TSNothingOpenWrite(defaults, TSNothingOpenDoNothing);
        CHECK([defaults.values[key] isEqual:@2] && [defaults.values[@"MakeEmptyDocument"] isEqual:@NO], "Nothing writes 2 and NO");
        CHECK(TSNothingOpenActionInDefaults(defaults) == TSNothingOpenDoNothing, "The choice reads back");

        // What TeXShop answers AppKit; the Open dialog comes after AppKit's question, not inside it.
        __block int panels = 0;
        void (^panel)(void) = ^{ panels++; };
        CHECK(TSNothingOpenShouldOpenUntitled(TSNothingOpenNewDocument, panel) && panels == 0, "A new document: AppKit opens an untitled document");
        CHECK(!TSNothingOpenShouldOpenUntitled(TSNothingOpenDoNothing, panel) && panels == 0, "Nothing: no document and no dialog");
        CHECK(!TSNothingOpenShouldOpenUntitled(TSNothingOpenShowOpenPanel, panel), "The Open dialog: no untitled document");
        CHECK(panels == 0, "The Open dialog is not shown inside AppKit's question");
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        CHECK(panels == 1, "The Open dialog is shown once AppKit's question is answered");

        // The menu.
        NSString *(^text)(NSString *) = ^NSString *(NSString *k) { return [bundle localizedStringForKey:k value:@"MISSING" table:@"SettingsCategories"]; };
        NSArray *keys = @[@"catalog.general.0.0.new", @"catalog.general.0.0.open", @"catalog.general.0.0.none"];
        for (NSString *k in [keys arrayByAddingObject:@"catalog.general.0.0.title"]) CHECK(![text(k) isEqual:@"MISSING"], "Every string is translated");
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        TSNothingOpenShow(popup, TSNothingOpenShowOpenPanel, bundle);
        CHECK(popup.numberOfItems == 3, "Three choices");
        for (NSInteger i = 0; i < 3; i++)
            CHECK([[popup itemAtIndex:i].title isEqual:text(keys[(NSUInteger)i])] && [popup itemAtIndex:i].tag == i, "The choices in order, tagged by value");
        CHECK(popup.selectedTag == TSNothingOpenShowOpenPanel, "The menu shows the choice");
        TSNothingOpenShow(popup, TSNothingOpenDoNothing, bundle);
        CHECK(popup.numberOfItems == 3 && popup.selectedTag == TSNothingOpenDoNothing, "Showing again selects without adding items");

        // Search Settings finds the row by its name and by every choice.
        TSSettingsSearch *search = [[TSSettingsSearch alloc] initWithBundle:bundle categoryOrder:@[TSSettingsCategoryGeneral] commandNames:@[]];
        for (NSString *k in [keys arrayByAddingObject:@"catalog.general.0.0.title"]) {
            BOOL found = NO;
            for (TSSettingsSearchResult *result in [search resultsForQuery:text(k)]) if ([result.targetIdentifier isEqual:@"row.catalog.general.0.0"]) found = YES;
            CHECK(found, "Search finds the row by its name and choices");
        }
        printf("%s: %d failures\n", bundle.preferredLocalizations.firstObject.UTF8String, failures);
    }
    return failures ? 1 : 0;
}
