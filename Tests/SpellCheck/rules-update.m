// The rules file of an earlier version, unedited, is replaced by the current one;
// an edited file, and the current one, are left as they are.
#import <Foundation/Foundation.h>
#import "TSSpellExclusions.h"

int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc < 4) return 2;
        NSString *bundled = @(argv[1]), *work = @(argv[2]);
        NSData *current = [NSData dataWithContentsOfFile:bundled];
        int failures = 0;
        for (int i = 3; i < argc; i++) {
            NSString *earlier = @(argv[i]);
            NSData *data = [NSData dataWithContentsOfFile:earlier];
            NSString *path = [work stringByAppendingPathComponent:@"SpellingExclusions.txt"];
            // Unedited: replaced.
            [data writeToFile:path atomically:YES];
            BOOL replaced = [TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled];
            if (!replaced || ![[NSData dataWithContentsOfFile:path] isEqualToData:current]) {
                printf("FAIL: the unedited rules file %s is not replaced\n", earlier.lastPathComponent.UTF8String); failures++;
            }
            // Edited: left as it is.
            NSMutableData *edited = [data mutableCopy];
            [edited appendData:[@"language-map  klingon tlh\n" dataUsingEncoding:NSUTF8StringEncoding]];
            [edited writeToFile:path atomically:YES];
            if ([TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled] ||
                ![[NSData dataWithContentsOfFile:path] isEqualToData:edited]) {
                printf("FAIL: the edited rules file %s is replaced\n", earlier.lastPathComponent.UTF8String); failures++;
            }
        }
        NSData *earliest = [NSData dataWithContentsOfFile:@(argv[3])];
        NSData *saved = [@"% saved meanwhile\n" dataUsingEncoding:NSUTF8StringEncoding];
        NSString *path = [work stringByAppendingPathComponent:@"SpellingExclusions.txt"];
        // A file saved between the steps is kept: right after the file was read, and after
        // it was moved aside.
        for (NSString *moment in @[@"read", @"moved aside"]) {
            [earliest writeToFile:path atomically:YES];
            [TSSpellExclusions setRulesUpdateStepHandler:^(NSString *step) {
                if ([step isEqualToString:moment]) [saved writeToFile:path atomically:YES];
            }];
            BOOL replaced = [TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled];
            [TSSpellExclusions setRulesUpdateStepHandler:nil];
            if (replaced || ![[NSData dataWithContentsOfFile:path] isEqualToData:saved]) {
                printf("FAIL: a file saved after the step '%s' is lost\n", moment.UTF8String); failures++;
            }
        }
        // A link to an earlier file stays a link, and what it points to is not changed.
        NSString *target = [work stringByAppendingPathComponent:@"target.txt"];
        [earliest writeToFile:target atomically:YES];
        [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        [NSFileManager.defaultManager createSymbolicLinkAtPath:path withDestinationPath:target error:NULL];
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
        if ([TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled] ||
            ![attributes[NSFileType] isEqual:NSFileTypeSymbolicLink] ||
            ![[NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL][NSFileType] isEqual:NSFileTypeSymbolicLink] ||
            ![[NSData dataWithContentsOfFile:target] isEqualToData:earliest]) {
            puts("FAIL: a link to the rules file is replaced"); failures++;
        }
        [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:target error:NULL];
        // A bundled file that is not UTF-8 replaces nothing.
        NSString *broken = [work stringByAppendingPathComponent:@"broken.txt"];
        [[NSData dataWithBytes:"\xff\xfe\xfd" length:3] writeToFile:broken atomically:YES];
        [earliest writeToFile:path atomically:YES];
        if ([TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:broken] ||
            ![[NSData dataWithContentsOfFile:path] isEqualToData:earliest]) {
            puts("FAIL: a bundled file that is not UTF-8 replaces the rules"); failures++;
        }
        [NSFileManager.defaultManager removeItemAtPath:broken error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:path error:NULL];

        // The current file, and a missing one, are left alone.
        path = [work stringByAppendingPathComponent:@"current.txt"];
        [current writeToFile:path atomically:YES];
        if ([TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled]) { puts("FAIL: the current rules file is written again"); failures++; }
        NSString *missing = [work stringByAppendingPathComponent:@"missing.txt"];
        if ([TSSpellExclusions updateUnchangedRulesAtPath:missing bundledPath:bundled] ||
            [NSFileManager.defaultManager fileExistsAtPath:missing]) { puts("FAIL: a missing rules file is made"); failures++; }
        [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        NSArray *left = [NSFileManager.defaultManager contentsOfDirectoryAtPath:work error:NULL];
        NSArray *expectedLeft = @[@"SpellingExclusions.txt"];
        for (NSString *name in left)
            if (![expectedLeft containsObject:name]) { printf("FAIL: %s is left in the folder\n", name.UTF8String); failures++; }
        if (failures) return 1;
        printf("PASS: %d earlier rules files replaced when unedited and kept when edited; the current one is left alone; files saved meanwhile, links and a bundled file that is not UTF-8 are safe.\n", argc - 3);
    }
    return 0;
}
