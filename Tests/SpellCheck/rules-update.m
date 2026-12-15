// The rules file of an earlier version, unedited, is replaced by the current one;
// an edited file, and the current one, are left as they are.
#import <Foundation/Foundation.h>
#import "TSSpellExclusions.h"
#import "TSLibraryRepair.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

// The files in the backups (~/Library/TeXShop/Backups, below the test's own home) that hold `data`.
static NSUInteger BackupsHolding(NSData *data)
{
    NSUInteger count = 0;
    NSString *folder = TSLibraryBackupFolder();
    for (NSString *name in [NSFileManager.defaultManager subpathsOfDirectoryAtPath:folder error:NULL])
        if ([[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:name]] isEqualToData:data]) count++;
    return count;
}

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
            NSUInteger kept = BackupsHolding(data);
            BOOL replaced = [TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled];
            if (!replaced || ![[NSData dataWithContentsOfFile:path] isEqualToData:current] || BackupsHolding(data) != kept + 1) {
                printf("FAIL: the unedited rules file %s is not replaced, with the earlier file in the backups\n", earlier.lastPathComponent.UTF8String); failures++;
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
        // What is written through a descriptor still open on the earlier file is kept: the earlier
        // file stays in the backups.
        [earliest writeToFile:path atomically:YES];
        int descriptor = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND);
        NSMutableData *appended = [earliest mutableCopy];
        [appended appendData:saved];
        BOOL replaced = [TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled];
        write(descriptor, saved.bytes, saved.length);
        close(descriptor);
        if (!replaced || BackupsHolding(appended) != 1) { puts("FAIL: what is written to the open earlier file is lost"); failures++; }
        // When the current file cannot be put in place, the earlier file is not lost: it goes back,
        // or stays in the backups when it cannot.
        [earliest writeToFile:path atomically:YES];
        NSUInteger kept = BackupsHolding(earliest);
        [TSSpellExclusions setRulesUpdateStepHandler:^(NSString *step) {
            if ([step isEqualToString:@"moved aside"]) chmod(work.fileSystemRepresentation, 0555);
        }];
        replaced = [TSSpellExclusions updateUnchangedRulesAtPath:path bundledPath:bundled];
        [TSSpellExclusions setRulesUpdateStepHandler:nil];
        chmod(work.fileSystemRepresentation, 0755);
        if (replaced || BackupsHolding(earliest) != kept + 1 || [NSFileManager.defaultManager fileExistsAtPath:path]) {
            puts("FAIL: the earlier file is lost when the current one cannot be written"); failures++;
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

        // TeXShop's first use of the rules: when the update cannot put the current file in place and the
        // restore cannot either, TeXShop's copy is used, and the file is restored once it can be.
        NSString *rules = [work stringByAppendingPathComponent:@"SpellingExclusions.txt"];
        [earliest writeToFile:rules atomically:YES];
        setenv("TSSPELL_RULES", rules.fileSystemRepresentation, 1);
        setenv("TSSPELL_BUNDLED_RULES", bundled.fileSystemRepresentation, 1);
        [TSSpellExclusions setRulesUpdateStepHandler:^(NSString *step) {
            if ([step isEqualToString:@"moved aside"]) chmod(work.fileSystemRepresentation, 0555);
        }];
        TSSpellExclusions *shared = [TSSpellExclusions sharedExclusions];
        [TSSpellExclusions setRulesUpdateStepHandler:nil];
        BOOL rulesMissing = ![NSFileManager.defaultManager fileExistsAtPath:rules];
        TSSpellMask *mask = [shared maskForText:@"\\label{zzlabel} prose"];
        BOOL bundledRules = [mask.masked rangeOfString:@"zzlabel"].location == NSNotFound;
        chmod(work.fileSystemRepresentation, 0755);
        [NSThread sleepForTimeInterval:1.1];
        BOOL reloaded = [shared reloadIfChanged];
        if (!rulesMissing || !bundledRules || !reloaded || ![[NSData dataWithContentsOfFile:rules] isEqualToData:current]) {
            printf("FAIL: rules missing after a failed update: missing=%d, TeXShop's rules used=%d, restored=%d\n", rulesMissing, bundledRules, reloaded);
            failures++;
        }
        // A rules file behind a link: when the file it points to is deleted, TeXShop's copy is put there, the link
        // stays, and the rules are read again.
        [NSFileManager.defaultManager removeItemAtPath:rules error:NULL];
        NSString *linked = [work stringByAppendingPathComponent:@"linked.txt"];
        [[NSData data] writeToFile:linked atomically:YES];
        [NSFileManager.defaultManager createSymbolicLinkAtPath:rules withDestinationPath:linked error:NULL];
        [NSThread sleepForTimeInterval:1.1];
        [shared reloadIfChanged];
        BOOL emptyRead = [[shared maskForText:@"\\label{zzlabel} prose"].masked rangeOfString:@"zzlabel"].location != NSNotFound;
        [NSFileManager.defaultManager removeItemAtPath:linked error:NULL];
        [NSThread sleepForTimeInterval:1.1];
        BOOL reread = [shared reloadIfChanged];
        BOOL stillLink = [[NSFileManager.defaultManager attributesOfItemAtPath:rules error:NULL][NSFileType] isEqual:NSFileTypeSymbolicLink];
        BOOL excluded = [[shared maskForText:@"\\label{zzlabel} prose"].masked rangeOfString:@"zzlabel"].location == NSNotFound;
        if (!emptyRead || !reread || !stillLink || ![[NSData dataWithContentsOfFile:linked] isEqualToData:current] || !excluded) {
            printf("FAIL: a deleted file behind a link: empty rules read=%d, read again=%d, link kept=%d, rules used=%d\n",
                   emptyRead, reread, stillLink, excluded);
            failures++;
        }
        // A link moved to another file of the same date and size is a change.
        NSString *other = [work stringByAppendingPathComponent:@"other.txt"];
        [@"skip-args 1 input\n" writeToFile:linked atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"skip-args 1 label\n" writeToFile:other atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:1700000000];
        for (NSString *file in @[linked, other])
            [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: date} ofItemAtPath:file error:NULL];
        [NSThread sleepForTimeInterval:1.1];
        [shared reloadIfChanged];
        BOOL inputSkipped = [[shared maskForText:@"\\label{zzlabel}"].masked rangeOfString:@"zzlabel"].location != NSNotFound;
        NSString *moved = [work stringByAppendingPathComponent:@"moved-link"];
        [NSFileManager.defaultManager createSymbolicLinkAtPath:moved withDestinationPath:other error:NULL];
        rename(moved.fileSystemRepresentation, rules.fileSystemRepresentation);
        [NSThread sleepForTimeInterval:1.1];
        BOOL changed = [shared reloadIfChanged];
        BOOL labelSkipped = [[shared maskForText:@"\\label{zzlabel}"].masked rangeOfString:@"zzlabel"].location == NSNotFound;
        // A link moved to another file right after the rules were read: the change is still seen.
        NSString *third = [work stringByAppendingPathComponent:@"third.txt"];
        [@"skip-args 1 input\n" writeToFile:third atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSString *labels = [work stringByAppendingPathComponent:@"labels.txt"];
        [@"skip-args 1 label\n" writeToFile:labels atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSString *toLabels = [work stringByAppendingPathComponent:@"labels-link"];
        [NSFileManager.defaultManager createSymbolicLinkAtPath:toLabels withDestinationPath:labels error:NULL];
        rename(toLabels.fileSystemRepresentation, rules.fileSystemRepresentation);
        __block BOOL switched = NO;
        [TSSpellExclusions setRulesUpdateStepHandler:^(NSString *step) {
            if (![step isEqualToString:@"rules read"] || switched) return;
            switched = YES;
            NSString *next = [work stringByAppendingPathComponent:@"next-link"];
            [NSFileManager.defaultManager createSymbolicLinkAtPath:next withDestinationPath:third error:NULL];
            rename(next.fileSystemRepresentation, rules.fileSystemRepresentation);
        }];
        [NSThread sleepForTimeInterval:1.1];
        [shared reloadIfChanged];       // reads the label rules, then the link moves to the input rules
        [TSSpellExclusions setRulesUpdateStepHandler:nil];
        [NSThread sleepForTimeInterval:1.1];
        BOOL seen = [shared reloadIfChanged];
        BOOL thirdRules = [[shared maskForText:@"\\label{zzlabel}"].masked rangeOfString:@"zzlabel"].location != NSNotFound;
        if (!switched || !seen || !thirdRules) {
            printf("FAIL: a link moved while the rules are read: moved=%d, read again=%d, rules of the new file=%d\n", switched, seen, thirdRules);
            failures++;
        }
        // A link moved from a file that is not UTF-8 to good rules right after the first was read: the change is
        // still seen, and the problem goes away.
        NSString *bad = [work stringByAppendingPathComponent:@"bad.txt"];
        [[NSData dataWithBytes:"skip-args 1 \xff\xfe\n" length:15] writeToFile:bad atomically:YES];
        NSString *toBad = [work stringByAppendingPathComponent:@"bad-link"];
        [NSFileManager.defaultManager createSymbolicLinkAtPath:toBad withDestinationPath:bad error:NULL];
        rename(toBad.fileSystemRepresentation, rules.fileSystemRepresentation);
        __block BOOL switchedFromBad = NO;
        [TSSpellExclusions setRulesUpdateStepHandler:^(NSString *step) {
            if (![step isEqualToString:@"rules read"] || switchedFromBad) return;
            switchedFromBad = YES;
            NSString *next = [work stringByAppendingPathComponent:@"next-link"];
            [NSFileManager.defaultManager createSymbolicLinkAtPath:next withDestinationPath:labels error:NULL];
            rename(next.fileSystemRepresentation, rules.fileSystemRepresentation);
        }];
        [NSThread sleepForTimeInterval:1.1];
        [shared reloadIfChanged];       // reads the bad file, then the link moves to the label rules
        [TSSpellExclusions setRulesUpdateStepHandler:nil];
        BOOL badProblem = shared.problems.length > 0;
        [NSThread sleepForTimeInterval:1.1];
        BOOL seenAfterBad = [shared reloadIfChanged];
        BOOL goodRules = [[shared maskForText:@"\\label{zzlabel}"].masked rangeOfString:@"zzlabel"].location == NSNotFound;
        if (!switchedFromBad || !badProblem || !seenAfterBad || !goodRules || shared.problems.length) {
            printf("FAIL: a link moved from a file that is not UTF-8 while it is read: moved=%d, problem=%d, read again=%d, good rules=%d, problem left=%d\n",
                   switchedFromBad, badProblem, seenAfterBad, goodRules, (int)(shared.problems.length > 0));
            failures++;
        }
        [NSFileManager.defaultManager removeItemAtPath:bad error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:third error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:labels error:NULL];
        if (!inputSkipped || !changed || !labelSkipped) {
            printf("FAIL: a link moved to another file of the same date and size: read=%d, rules of the other file=%d\n", changed, labelSkipped);
            failures++;
        }
        [NSFileManager.defaultManager removeItemAtPath:other error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:rules error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:linked error:NULL];
        NSArray *left = [NSFileManager.defaultManager contentsOfDirectoryAtPath:work error:NULL];
        NSArray *expectedLeft = @[@"SpellingExclusions.txt"];
        for (NSString *name in left)
            if (![expectedLeft containsObject:name]) { printf("FAIL: %s is left in the folder\n", name.UTF8String); failures++; }
        if (failures) return 1;
        printf("PASS: %d earlier rules files replaced when unedited and kept when edited; the current one is left alone; the earlier file stays in the backups; files saved meanwhile or written to an open file, links and a bundled file that is not UTF-8 are safe; a file left missing, also behind a link, is restored, with TeXShop's rules in the meantime.\n", argc - 3);
    }
    return 0;
}
