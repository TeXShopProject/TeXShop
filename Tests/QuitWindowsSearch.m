// SPDX-License-Identifier: GPL-2.0-or-later
// Search Settings finds Windows When Quitting by every title of its menu, Use System Setting included.
#import <Cocoa/Cocoa.h>
#import "TSSettingsSearch.h"
#import "TSSettingsCategory.h"

int main(int argc __unused, const char **argv)
{
    @autoreleasepool {
        NSBundle *bundle = [NSBundle bundleWithPath:@(argv[1])];
        NSString *(^text)(NSString *) = ^NSString *(NSString *key) { return [bundle localizedStringForKey:key value:@"MISSING" table:@"SettingsCategories"]; };
        TSSettingsSearch *search = [[TSSettingsSearch alloc] initWithBundle:bundle categoryOrder:@[TSSettingsCategoryGeneral] commandNames:@[]];
        NSString *format = text(@"catalog.general.0.2.system");
        NSString *name = [[format componentsSeparatedByString:@"%@"].firstObject stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" (（"]];
        NSArray *queries = @[name, [NSString stringWithFormat:format, text(@"catalog.general.0.2.system.close")],
            [NSString stringWithFormat:format, text(@"catalog.general.0.2.system.keep")], text(@"catalog.general.0.2.keep")];
        int failures = 0;
        for (NSString *query in queries) {
            BOOL found = NO;
            for (TSSettingsSearchResult *result in [search resultsForQuery:query]) if ([result.targetIdentifier isEqual:@"row.catalog.general.0.2"]) found = YES;
            if (!found) { fprintf(stderr, "FAIL: Search finds Windows When Quitting by “%s”\n", query.UTF8String); failures++; }
        }
        printf("%s search: %d failures\n", bundle.preferredLocalizations.firstObject.UTF8String, failures);
        return failures ? 1 : 0;
    }
}
