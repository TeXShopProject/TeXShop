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
        // The current file, and a missing one, are left alone.
        NSString *path = [work stringByAppendingPathComponent:@"current.txt"];
        [current writeToFile:path atomically:YES];
        if ([TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled]) { puts("FAIL: the current rules file is written again"); failures++; }
        NSString *missing = [work stringByAppendingPathComponent:@"missing.txt"];
        if ([TSSpellExclusions updateUnchangedRulesAtPath:missing bundledPath:bundled] ||
            [NSFileManager.defaultManager fileExistsAtPath:missing]) { puts("FAIL: a missing rules file is made"); failures++; }
        if (failures) return 1;
        printf("PASS: %d earlier rules files replaced when unedited and kept when edited; the current one is left alone.\n", argc - 3);
    }
    return 0;
}
