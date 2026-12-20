// Probe for Tests/run-combine-spreads-job.py: runs TSSpreadCombineJob (Sources/Preview/TSSpreadCombineJob.m,
// the code the app runs) with stand-ins for pdftex, and checks the names, the folders and the reading of
// TeX's errors. Run with TMPDIR set to a private folder. Prints FAIL lines and "OK"; exits 1 on a failure.
//
//   SpreadCombineJobProbe <real pdftex or ->
#import <Cocoa/Cocoa.h>
#include <sys/stat.h>
#import "TSSpreadCombine.h"
#import "TSSpreadCombineJob.h"

static int failures = 0;
#define CHECK(condition, ...) do { if (!(condition)) { printf("FAIL "); printf(__VA_ARGS__); printf("\n"); failures++; } } while (0)

static NSString *Folder;

// A PDF of pages of the given sizes and turns, written with Core Graphics.
static void WritePDF(NSString *path, NSArray<NSArray<NSNumber *> *> *pages)
{
    CGContextRef pdf = CGPDFContextCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL, NULL);
    for (NSArray<NSNumber *> *p in pages) {
        CGRect box = CGRectMake(0, 0, p[0].doubleValue, p[1].doubleValue);
        NSDictionary *info = @{(__bridge NSString *)kCGPDFContextMediaBox: [NSData dataWithBytes:&box length:sizeof(box)]};
        CGPDFContextBeginPage(pdf, (__bridge CFDictionaryRef)info);
        CGContextFillRect(pdf, CGRectMake(10, 10, 20, 20));
        CGPDFContextEndPage(pdf);
    }
    CGPDFContextClose(pdf);
    CGContextRelease(pdf);
    if (pages.count && pages[0].count > 2 && pages[0][2].integerValue) {
        // A /Rotate on the first page, put in by hand.
        NSMutableData *data = [NSMutableData dataWithContentsOfFile:path];
        NSString *text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        NSRange r = [text rangeOfString:@"/Type /Page"];
        if (r.location != NSNotFound && ![[text substringWithRange:NSMakeRange(NSMaxRange(r), 1)] isEqualToString:@"s"]) {
            text = [text stringByReplacingCharactersInRange:r withString:@"/Type /Page /Rotate 90"];
            [[text dataUsingEncoding:NSISOLatin1StringEncoding] writeToFile:path atomically:YES];
        }
    }
}

// A stand-in for pdftex: a shell script.
static NSString *FakeTeX(NSString *name, NSString *body)
{
    NSString *dir = [Folder stringByAppendingPathComponent:name];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *path = [dir stringByAppendingPathComponent:@"pdftex"];
    [[@"#!/bin/sh\n" stringByAppendingString:body] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    chmod(path.fileSystemRepresentation, 0755);
    return path;
}

typedef struct { TSSpreadCombineOutcome outcome; NSURL *output; NSString *detail; NSUInteger progress; NSURL *folder; double seconds; } Result;

static NSArray<TSSpreadCombineSheet *> *Sheets(void)
{
    TSSpreadCombinePage pages[3];
    for (int i = 0; i < 3; i++)
        pages[i] = (TSSpreadCombinePage){CGRectMake(0, 0, 100, 200), CGRectMake(0, 0, 100, 200), 0, 0};
    return TSSpreadCombineSheets(pages, 3, TSSpreadCombineSideBySide, NO, NO, NSNotFound);   // 200x200, 200x200
}

static Result Run(NSString *pdftex, double cancelAfter)
{
    Result result = {TSSpreadCombineFailed, nil, nil, 0, nil, 0};
    NSURL *folder = TSSpreadCombineNewWorkFolder(NULL);
    result.folder = folder;
    WritePDF([folder URLByAppendingPathComponent:@"input.pdf"].path, @[@[@100, @200], @[@100, @200], @[@100, @200]]);
    TSSpreadCombineJob *job = [[TSSpreadCombineJob alloc] initWithPDFTeX:pdftex workFolder:folder sheets:Sheets()
                                                              searchPath:@"/usr/bin:/bin" outputName:@"out.pdf"];
    __block BOOL done = NO;
    __block Result *r = &result;
    job.progress = ^(NSUInteger n, NSUInteger total) { r->progress = n; };
    NSDate *start = [NSDate date];
    [job startWithCompletion:^(TSSpreadCombineOutcome outcome, NSURL *output, NSString *detail) {
        r->outcome = outcome;
        r->output = output;
        r->detail = detail;
        done = YES;
    }];
    if (cancelAfter >= 0)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(cancelAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [job cancel]; });
    while (!done && -start.timeIntervalSinceNow < 30)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    result.seconds = -start.timeIntervalSinceNow;
    return result;
}

static BOOL Exists(NSURL *url) { return [NSFileManager.defaultManager fileExistsAtPath:url.path]; }

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        // TMPDIR as a real path: /var is /private/var.
        char realTemporary[PATH_MAX];
        NSString *temporary = getenv("TMPDIR") && realpath(getenv("TMPDIR"), realTemporary) ? @(realTemporary) : @"/nonexistent";
        Folder = [temporary stringByAppendingPathComponent:@"fakes"];
        if (![TSSpreadCombineRoot().path hasPrefix:temporary]) { printf("SETUP run with TMPDIR set to a private folder\n"); return 1; }
        NSString *real = argc > 1 && strcmp(argv[1], "-") ? @(argv[1]) : nil;

        // Names.
        CHECK([TSSpreadCombineFileName(@"main.pdf", @"side by side", nil) isEqualToString:@"main side by side.pdf"], "name");
        CHECK([TSSpreadCombineFileName(@"main.pdf", @"左右結合", @"p50-51") isEqualToString:@"main 左右結合 p50-51.pdf"], "name with pages");
        CHECK([TSSpreadCombineFileName(@"a/b:c.pdf", @"x/y", nil) rangeOfString:@"/"].location == NSNotFound, "slash in name");
        NSString *longName = [[@"" stringByPaddingToLength:200 withString:@"あ" startingAtIndex:0] stringByAppendingString:@"👨‍👩‍👧.pdf"];
        NSString *shortened = TSSpreadCombineFileName(longName, @"左右結合", @"p1");
        CHECK([shortened lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 255 && [shortened hasSuffix:@" 左右結合 p1.pdf"], "long name: %lu bytes", (unsigned long)[shortened lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
        NSString *emoji = [[@"" stringByPaddingToLength:230 withString:@"e" startingAtIndex:0] stringByAppendingString:@"👨‍👩‍👧👨‍👩‍👧👨‍👩‍👧.pdf"];
        NSString *cut = TSSpreadCombineFileName(emoji, @"side by side", nil);
        CHECK([cut lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 255 && [cut canBeConvertedToEncoding:NSUTF8StringEncoding] &&
              ([cut rangeOfString:@"👨‍👩‍👧"].location == NSNotFound || [cut containsString:@"👨‍👩‍👧 side"]), "emoji cut whole");

        // TeX's errors.
        CHECK([TSSpreadCombineFirstError(@"This is pdfTeX\n! Undefined control sequence.\nl.3 \\foo\n") isEqualToString:@"Undefined control sequence."], "first error");
        NSString *wrapped = [[@"! " stringByPaddingToLength:79 withString:@"x" startingAtIndex:0] stringByAppendingString:@"\nyz\n"];
        CHECK([TSSpreadCombineFirstError(wrapped) hasSuffix:@"xyz"], "wrapped error");
        CHECK(TSSpreadCombineFirstError(@"no error\n") == nil, "no error");
        NSString *huge = [@"! " stringByPaddingToLength:600 withString:@"y" startingAtIndex:0];
        CHECK(TSSpreadCombineFirstError(huge).length <= 201, "long error cut");

        // pdftex in the TeX folder only, by an absolute path.
        NSString *texFolder = [Folder stringByAppendingPathComponent:@"bin"];
        [NSFileManager.defaultManager createDirectoryAtPath:texFolder withIntermediateDirectories:YES attributes:nil error:NULL];
        CHECK(TSSpreadCombinePDFTeXInFolder(texFolder) == nil, "no pdftex");
        CHECK(TSSpreadCombinePDFTeXInFolder(@"") == nil && TSSpreadCombinePDFTeXInFolder(nil) == nil, "empty folder");
        CHECK(TSSpreadCombinePDFTeXInFolder(@"bin") == nil, "relative folder");
        NSString *plain = [texFolder stringByAppendingPathComponent:@"pdftex"];
        [@"x" writeToFile:plain atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK(TSSpreadCombinePDFTeXInFolder(texFolder) == nil, "not executable");
        chmod(plain.fileSystemRepresentation, 0755);
        CHECK([TSSpreadCombinePDFTeXInFolder(texFolder) isEqualToString:plain], "executable");

        // The folders.
        NSURL *root = TSSpreadCombineRoot();
        CHECK([root.path hasPrefix:temporary], "root in TMPDIR");
        NSURL *folder = TSSpreadCombineNewWorkFolder(NULL);
        struct stat info;
        CHECK(folder && stat(folder.path.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0700, "folder 0700");
        CHECK(stat(root.path.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0700, "root 0700");
        NSURL *file = [folder URLByAppendingPathComponent:@"x.pdf"];
        CHECK(TSSpreadCombineURLIsTemporary(file) && !TSSpreadCombineURLIsTemporary([NSURL fileURLWithPath:temporary]), "temporary");
        CHECK(!TSSpreadCombineURLIsTemporary(root), "the root itself is no combined PDF");
        TSSpreadCombineRemoveWorkFolderOfURL(file);
        CHECK(!Exists(folder), "folder removed with its PDF");
        // A folder put in the place of one made here, with its name: kept.
        NSURL *swapped = TSSpreadCombineNewWorkFolder(NULL);
        rmdir(swapped.path.fileSystemRepresentation);
        mkdir(swapped.path.fileSystemRepresentation, 0700);
        TSSpreadCombineRemoveWorkFolderOfURL([swapped URLByAppendingPathComponent:@"x.pdf"]);
        CHECK(Exists(swapped), "a folder put in the place of one made here removed");
        [NSFileManager.defaultManager removeItemAtURL:swapped error:NULL];
        // Not this process's folder: kept.
        NSURL *other = [root URLByAppendingPathComponent:[NSString stringWithFormat:@"%d-%@", getpid(), NSUUID.UUID.UUIDString]];
        mkdir(other.path.fileSystemRepresentation, 0700);
        TSSpreadCombineRemoveWorkFolderOfURL([other URLByAppendingPathComponent:@"x.pdf"]);
        CHECK(Exists(other), "a folder not made here stays");
        // Stale folders: of a process that is gone; not of this one, nor other names, nor links.
        NSURL *stale = [root URLByAppendingPathComponent:[NSString stringWithFormat:@"999999-%@", NSUUID.UUID.UUIDString]];
        mkdir(stale.path.fileSystemRepresentation, 0700);
        NSURL *odd = [root URLByAppendingPathComponent:@"999999-notauuid"];
        mkdir(odd.path.fileSystemRepresentation, 0700);
        NSURL *linkTarget = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@"keep"]];
        mkdir(linkTarget.path.fileSystemRepresentation, 0700);
        NSURL *link = [root URLByAppendingPathComponent:[NSString stringWithFormat:@"999998-%@", NSUUID.UUID.UUIDString]];
        symlink(linkTarget.path.fileSystemRepresentation, link.path.fileSystemRepresentation);
        TSSpreadCombineRemoveStaleFolders();
        CHECK(!Exists(stale), "stale folder removed");
        CHECK(Exists(other) && Exists(odd) && Exists(linkTarget), "others kept");

        // The job, with stand-ins for pdftex.
        NSString *goodPDF = [Folder stringByAppendingPathComponent:@"good.pdf"];
        WritePDF(goodPDF, @[@[@200, @200], @[@200, @200]]);
        NSString *onePage = [Folder stringByAppendingPathComponent:@"one.pdf"];
        WritePDF(onePage, @[@[@200, @200]]);
        NSString *wrongSize = [Folder stringByAppendingPathComponent:@"size.pdf"];
        WritePDF(wrongSize, @[@[@200, @200], @[@200, @201]]);
        NSString *turned = [Folder stringByAppendingPathComponent:@"turned.pdf"];
        WritePDF(turned, @[@[@200, @200, @90], @[@200, @200]]);
        NSString *copy = @"echo TSCOMBINE 1; echo TSCOMBINE 2; cp '%@' job.pdf\n";

        Result r = Run(FakeTeX(@"error", @"printf 'This is pdfTeX\\n! TeX capacity exceeded, sorry.\\nl.9\\n' > job.log; exit 1\n"), -1);
        CHECK(r.outcome == TSSpreadCombineFailed && [r.detail isEqualToString:@"TeX capacity exceeded, sorry."] && !Exists(r.folder), "error exit: %ld %s", (long)r.outcome, r.detail.UTF8String);
        r = Run(FakeTeX(@"nopdf", @"exit 0\n"), -1);
        CHECK(r.outcome == TSSpreadCombineFailed && !Exists(r.folder), "no output");
        r = Run(FakeTeX(@"onepage", [NSString stringWithFormat:copy, onePage]), -1);
        CHECK(r.outcome == TSSpreadCombineFailed && !Exists(r.folder), "page count");
        r = Run(FakeTeX(@"size", [NSString stringWithFormat:copy, wrongSize]), -1);
        CHECK(r.outcome == TSSpreadCombineFailed, "page size");
        r = Run(FakeTeX(@"turned", [NSString stringWithFormat:copy, turned]), -1);
        CHECK(r.outcome == TSSpreadCombineFailed, "turned page");
        r = Run(FakeTeX(@"linked", [NSString stringWithFormat:@"ln -s '%@' job.pdf\n", goodPDF]), -1);
        CHECK(r.outcome == TSSpreadCombineFailed, "a link instead of a file");
        r = Run(FakeTeX(@"hardlink", [NSString stringWithFormat:@"ln '%@' job.pdf\n", goodPDF]), -1);
        CHECK(r.outcome == TSSpreadCombineFailed, "a link to another file");
        r = Run(FakeTeX(@"crashafter", [NSString stringWithFormat:@"cp '%@' job.pdf; kill -9 $$\n", goodPDF]), -1);
        CHECK(r.outcome == TSSpreadCombineFailed, "killed after writing");
        r = Run(FakeTeX(@"signal", @"kill -9 $$\n"), -1);
        CHECK(r.outcome == TSSpreadCombineFailed, "killed");
        r = Run([Folder stringByAppendingPathComponent:@"missing/pdftex"], -1);
        CHECK(r.outcome == TSSpreadCombineFailed && !Exists(r.folder), "cannot start");
        // A lot on stderr and stdout does not stop it; the progress lines are read through it.
        r = Run(FakeTeX(@"chatty", [NSString stringWithFormat:@"head -c 3000000 /dev/zero | tr '\\0' x >&2; head -c 300000 /dev/zero | tr '\\0' y; echo; echo TSCOMBINE 1; printf 'TSCOMB'; sleep 0.2; echo 'INE 2'; cp '%@' job.pdf\n", goodPDF]), -1);
        CHECK(r.outcome == TSSpreadCombineSucceeded && r.progress == 2, "chatty: %ld progress %lu", (long)r.outcome, (unsigned long)r.progress);
        CHECK(r.output && [r.output.lastPathComponent isEqualToString:@"out.pdf"] && Exists(r.output), "output named");
        CHECK(!Exists([r.folder URLByAppendingPathComponent:@"input.pdf"]) && !Exists([r.folder URLByAppendingPathComponent:@"job.tex"]), "work files removed");
        // Cancel: a pdftex that ignores TERM is killed after two seconds; nothing is left.
        r = Run(FakeTeX(@"slow", @"trap '' TERM; sleep 20\n"), 0.3);
        CHECK(r.outcome == TSSpreadCombineCancelled && !Exists(r.folder) && r.seconds < 6, "cancel: %ld after %.1f s", (long)r.outcome, r.seconds);
        r = Run(FakeTeX(@"slow2", @"sleep 20\n"), 0.3);
        CHECK(r.outcome == TSSpreadCombineCancelled && r.seconds < 2, "cancel at once: %.1f s", r.seconds);
        // The environment: no TEXINPUTS from TeXShop.
        setenv("TEXINPUTS", "/nowhere:", 1);
        r = Run(FakeTeX(@"env", [NSString stringWithFormat:@"[ -z \"$TEXINPUTS\" ] || exit 3; [ \"$LANG\" = C ] || exit 4; [ \"$1\" = -ini ] || exit 5; [ \"$5\" = ./job.tex ] || exit 6; [ -f job.tex ] || exit 7; cp '%@' job.pdf\n", goodPDF]), -1);
        CHECK(r.outcome == TSSpreadCombineSucceeded, "environment and arguments");
        unsetenv("TEXINPUTS");
        if (real) {
            r = Run(real, -1);
            CHECK(r.outcome == TSSpreadCombineSucceeded && r.progress == 2 && Exists(r.output), "real pdftex: %ld %s", (long)r.outcome, r.detail.UTF8String ?: "");
        }
        TSSpreadCombineRemoveOwnFolders();
        // A link in place of the folders: nothing is made, changed or removed through it.
        NSString *application = root.path.stringByDeletingLastPathComponent;
        [NSFileManager.defaultManager removeItemAtPath:application error:NULL];
        NSString *elsewhere = [Folder stringByAppendingPathComponent:@"elsewhere"];
        NSString *victim = [[elsewhere stringByAppendingPathComponent:@"Combined PDFs"] stringByAppendingPathComponent:[NSString stringWithFormat:@"999999-%@", NSUUID.UUID.UUIDString]];
        [NSFileManager.defaultManager createDirectoryAtPath:victim withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0755} error:NULL];
        chmod([elsewhere stringByAppendingPathComponent:@"Combined PDFs"].fileSystemRepresentation, 0755);
        symlink(elsewhere.fileSystemRepresentation, application.fileSystemRepresentation);
        TSSpreadCombineRemoveStaleFolders();
        CHECK(Exists([NSURL fileURLWithPath:victim]), "a stale folder through a link removed");
        CHECK(TSSpreadCombineNewWorkFolder(NULL) == nil, "a folder made through a link");
        CHECK(stat([elsewhere stringByAppendingPathComponent:@"Combined PDFs"].fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0755, "permissions changed through a link");
        printf("%s\n", failures ? "FAILED" : "OK");
        return failures ? 1 : 0;
    }
}
