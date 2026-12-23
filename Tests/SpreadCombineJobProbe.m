// Probe for Tests/run-combine-spreads-job.py: runs TSSpreadCombineJob (Sources/Preview/TSSpreadCombineJob.m,
// the code the app runs) with stand-ins for pdftex, and checks the names, the folders and the reading of
// TeX's errors. Run with TMPDIR set to a private folder. Prints FAIL lines and "OK"; exits 1 on a failure.
//
//   SpreadCombineJobProbe <real pdftex or ->
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <sys/acl.h>
#include <fcntl.h>
#import <objc/runtime.h>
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

static NSArray<TSSpreadCombineSheet *> *(^OtherInput)(NSURL *folder);
static NSUInteger OtherInputAsked;

static Result Run(NSString *pdftex, double cancelAfter)
{
    Result result = {TSSpreadCombineFailed, nil, nil, 0, nil, 0};
    NSURL *folder = TSSpreadCombineNewWorkFolder(NULL);
    result.folder = folder;
    WritePDF([folder URLByAppendingPathComponent:@"input.pdf"].path, @[@[@100, @200], @[@100, @200], @[@100, @200]]);
    TSSpreadCombineJob *job = [[TSSpreadCombineJob alloc] initWithPDFTeX:pdftex workFolder:folder sheets:Sheets()
                                                              searchPath:@"/usr/bin:/bin" outputName:@"out.pdf"];
    OtherInputAsked = 0;
    if (OtherInput)
        job.otherInput = ^NSArray<TSSpreadCombineSheet *> *{ OtherInputAsked++; return OtherInput(folder); };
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

// The turns and sizes of the pages of a PDF, as "WxH/turn ...".
static NSString *Pages(NSURL *url)
{
    CGPDFDocumentRef file = CGPDFDocumentCreateWithURL((__bridge CFURLRef)url);
    NSMutableArray *parts = [NSMutableArray array];
    for (size_t i = 1; i <= (file ? CGPDFDocumentGetNumberOfPages(file) : 0); i++) {
        CGPDFPageRef page = CGPDFDocumentGetPage(file, i);
        CGRect box = CGPDFPageGetBoxRect(page, kCGPDFMediaBox);
        [parts addObject:[NSString stringWithFormat:@"%.0fx%.0f/%d", box.size.width, box.size.height, CGPDFPageGetRotationAngle(page)]];
    }
    CGPDFDocumentRelease(file);
    return [parts componentsJoinedByString:@" "];
}

// A page as PDFKit draws it, one pixel a point.
static NSData *Drawn(NSURL *url, NSUInteger index, NSInteger turn)
{
    PDFPage *page = [[[PDFDocument alloc] initWithURL:url] pageAtIndex:index];
    page.rotation = turn;
    NSRect box = [page boundsForBox:kPDFDisplayBoxMediaBox];
    BOOL side = page.rotation % 180 != 0;
    NSInteger w = side ? NSHeight(box) : NSWidth(box), h = side ? NSWidth(box) : NSHeight(box);
    NSBitmapImageRep *map = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4
                                                                      hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32];
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:map];
    [page drawWithBox:kPDFDisplayBoxMediaBox toContext:context.CGContext];
    [context flushGraphics];
    return [NSData dataWithBytes:map.bitmapData length:w * h * 4];
}

static NSUInteger EntriesOf(NSString *folder) { return [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL].count; }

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
        // Another input, asked for once, when pdfTeX fails or its PDF is not good; not after a cancel nor a success.
        NSString *second = [Folder stringByAppendingPathComponent:@"second"];
        NSString *needsOther = [NSString stringWithFormat:@"[ -f other ] || { echo TSCOMBINE 1; echo '! bad' > job.log; exit 1; }; echo TSCOMBINE 1; echo TSCOMBINE 2; cp '%@' job.pdf\n", goodPDF];
        OtherInput = ^NSArray<TSSpreadCombineSheet *> *(NSURL *work) {
            [@"" writeToURL:[work URLByAppendingPathComponent:@"other"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
            return Sheets();
        };
        r = Run(FakeTeX(@"other", needsOther), -1);
        CHECK(r.outcome == TSSpreadCombineSucceeded && OtherInputAsked == 1 && r.progress == 2 && Exists(r.output), "other input: %ld asked %lu", (long)r.outcome, (unsigned long)OtherInputAsked);
        // The second run outlasts what is told again of the end of the first (two seconds).
        r = Run(FakeTeX(@"otherslow", [needsOther stringByReplacingOccurrencesOfString:@"; cp " withString:@"; sleep 3; cp "]), -1);
        CHECK(r.outcome == TSSpreadCombineSucceeded, "a slow second run: %ld", (long)r.outcome);
        // Late words of a process the first run left behind are not the progress of the second.
        r = Run(FakeTeX(@"otherlate", @"[ -f other ] || { (sleep 3; echo TSCOMBINE 1; echo TSCOMBINE 2) & exit 1; }; sleep 3; exit 1\n"), -1);
        CHECK(r.outcome == TSSpreadCombineFailed && r.progress == 0, "progress of an ended run: %lu", (unsigned long)r.progress);
        r = Run(FakeTeX(@"otherbad", [NSString stringWithFormat:@"[ -f other ] && cp '%@' job.pdf || cp '%@' job.pdf\n", goodPDF, onePage]), -1);
        CHECK(r.outcome == TSSpreadCombineSucceeded && OtherInputAsked == 1, "other input after a bad PDF");
        r = Run(FakeTeX(@"otherfails", @"echo '! bad' > job.log; exit 1\n"), -1);
        CHECK(r.outcome == TSSpreadCombineFailed && OtherInputAsked == 1 && !Exists(r.folder), "other input asked %lu times", (unsigned long)OtherInputAsked);
        r = Run(FakeTeX(@"othercancel", @"sleep 20\n"), 0.3);
        CHECK(r.outcome == TSSpreadCombineCancelled && OtherInputAsked == 0, "other input after a cancel");
        r = Run(FakeTeX(@"othergood", [NSString stringWithFormat:copy, goodPDF]), -1);
        CHECK(r.outcome == TSSpreadCombineSucceeded && OtherInputAsked == 0, "other input after a success");
        OtherInput = ^NSArray<TSSpreadCombineSheet *> *(NSURL *work) { return nil; };
        r = Run(FakeTeX(@"othernone", @"printf '! bad\n' > job.log; exit 1\n"), -1);
        CHECK(r.outcome == TSSpreadCombineFailed && [r.detail isEqualToString:@"bad"] && !Exists(r.folder), "no other input");
        OtherInput = nil;

        // Copying a PDF: its bytes, in a file of the user's alone, unlocked; nothing replaced.
        NSFileManager *files = NSFileManager.defaultManager;
        [files createDirectoryAtPath:second withIntermediateDirectories:YES attributes:nil error:NULL];
        NSURL *locked = [NSURL fileURLWithPath:[second stringByAppendingPathComponent:@"locked.pdf"]], *copied = [NSURL fileURLWithPath:[second stringByAppendingPathComponent:@"copy.pdf"]];
        WritePDF(locked.path, @[@[@100, @200], @[@200, @100, @90], @[@120, @80]]);
        NSData *bytes = [NSData dataWithContentsOfURL:locked];
        chmod(locked.path.fileSystemRepresentation, 0444);
        chflags(locked.path.fileSystemRepresentation, UF_IMMUTABLE);
        CHECK(TSSpreadCombineCopyPDF(locked, copied) && [[NSData dataWithContentsOfURL:copied] isEqualToData:bytes], "copy of a locked PDF");
        CHECK(stat(copied.path.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0600 && info.st_flags == 0, "copy: mode %o flags %x", info.st_mode & 0777, info.st_flags);
        CHECK(!TSSpreadCombineCopyPDF([NSURL fileURLWithPath:goodPDF], copied) && [[NSData dataWithContentsOfURL:copied] isEqualToData:bytes], "a copy over a file");
        CHECK(!TSSpreadCombineCopyPDF([NSURL fileURLWithPath:@"/nonexistent.pdf"], [NSURL fileURLWithPath:[second stringByAppendingPathComponent:@"none.pdf"]]), "copy of nothing");
        chflags(locked.path.fileSystemRepresentation, 0);

        // Putting a PDF in its place, as PDFKit writes one there.
        NSString *saves = [Folder stringByAppendingPathComponent:@"saves"];
        [files createDirectoryAtPath:saves withIntermediateDirectories:YES attributes:nil error:NULL];
        NSURL *(^place)(NSString *) = ^NSURL *(NSString *name) { return [NSURL fileURLWithPath:[saves stringByAppendingPathComponent:name]]; };
        BOOL (^holds)(NSURL *) = ^BOOL(NSURL *url) { return [[NSData dataWithContentsOfURL:url] isEqualToData:bytes]; };
        BOOL (^yes)(NSURL *) = ^BOOL(NSURL *url) { return YES; };
        mode_t mask = umask(0); umask(mask);
        CHECK(TSSpreadCombinePutPDF(copied, place(@"new.pdf"), yes) && holds(place(@"new.pdf")), "a new file");
        CHECK(stat(place(@"new.pdf").path.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == (0666 & ~mask), "a new file: mode %o", info.st_mode & 0777);
        const char *old = place(@"old.pdf").path.fileSystemRepresentation;
        [@"old" writeToURL:place(@"old.pdf") atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        setxattr(old, "com.example.tag", "abc", 3, 0, 0);
        CHECK(lchown(old, (uid_t)-1, getegid()) == 0 && chmod(old, 0640) == 0, "setup of old.pdf");
        CHECK(TSSpreadCombinePutPDF(copied, place(@"old.pdf"), yes) && holds(place(@"old.pdf")), "a file replaced");
        char tag[8];
        CHECK(stat(old, &info) == 0 && (info.st_mode & 0777) == 0640 && getxattr(old, "com.example.tag", tag, 8, 0, 0) == 3, "its attributes: mode %o", info.st_mode & 0777);
        const char *readOnly = place(@"ro.pdf").path.fileSystemRepresentation;
        [@"old" writeToURL:place(@"ro.pdf") atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        chmod(readOnly, 0444);
        CHECK(!TSSpreadCombinePutPDF(copied, place(@"ro.pdf"), yes) && !holds(place(@"ro.pdf")), "a read-only file replaced");
        symlink(readOnly, place(@"link.pdf").path.fileSystemRepresentation);
        CHECK(!TSSpreadCombinePutPDF(copied, place(@"link.pdf"), yes) && lstat(place(@"link.pdf").path.fileSystemRepresentation, &info) == 0 && S_ISLNK(info.st_mode), "a link replaced");
        CHECK(!TSSpreadCombinePutPDF([NSURL fileURLWithPath:@"/nonexistent.pdf"], place(@"old.pdf"), yes) && holds(place(@"old.pdf")), "a file lost");
        CHECK(!TSSpreadCombinePutPDF(copied, place(@"no/such.pdf"), yes), "a folder that is not there");
        // A file that comes to the place, or changes there, while the PDF is made ready is not replaced.
        BOOL (^appears)(NSURL *) = ^BOOL(NSURL *url) { [@"mine" writeToURL:url atomically:NO encoding:NSUTF8StringEncoding error:NULL]; return YES; };
        CHECK(!TSSpreadCombinePutPDF(copied, place(@"late.pdf"), appears) && !holds(place(@"late.pdf")), "a file that appeared replaced");
        NSString *state = TSSpreadCombineFileState(place(@"late.pdf"));
        CHECK(state && [state isEqualToString:TSSpreadCombineFileState(place(@"late.pdf"))] && TSSpreadCombineFileState(place(@"none.pdf")) == nil, "file state");
        struct stat then;
        const char *late = place(@"late.pdf").path.fileSystemRepresentation;
        BOOL same = stat(late, &then) == 0;
        struct timespec times[2] = {{0, 0}, {0, 0}};
        if (same) {
            times[0] = then.st_atimespec;
            times[1] = then.st_mtimespec;
        }
        int out = open(late, O_WRONLY);
        same = same && out >= 0 && write(out, "MINE", 4) == 4;
        if (out >= 0 && close(out) != 0)
            same = NO;
        same = same && utimensat(AT_FDCWD, late, times, 0) == 0 && stat(late, &info) == 0 &&
            info.st_ino == then.st_ino && info.st_size == then.st_size && info.st_mtimespec.tv_sec == then.st_mtimespec.tv_sec && info.st_mtimespec.tv_nsec == then.st_mtimespec.tv_nsec;
        CHECK(same, "setup of a change that keeps size and modification time");
        CHECK(![state isEqualToString:TSSpreadCombineFileState(place(@"late.pdf"))], "a change that keeps size and modification time has the same state");
        [@"other" writeToURL:place(@"late.pdf") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK(![state isEqualToString:TSSpreadCombineFileState(place(@"late.pdf"))], "a changed file has the same state");
        CHECK(!TSSpreadCombinePutPDF(copied, place(@"late.pdf"), ^BOOL(NSURL *url) { return NO; }) && !holds(place(@"late.pdf")), "a refused file replaced");
        __block BOOL ready = NO;
        TSSpreadCombinePutPDF([NSURL fileURLWithPath:@"/nonexistent.pdf"], place(@"none.pdf"), ^BOOL(NSURL *url) { ready = YES; return YES; });
        CHECK(!ready, "asked before the copy is ready");
        CHECK(EntriesOf(saves) == 5, "files left beside: %lu", (unsigned long)EntriesOf(saves));

        // Without the system's folder, a file beside the place: the user's alone while it is made ready, also
        // where files take over an access list, and in a folder that cannot be listed.
        Method lookup = class_getInstanceMethod(NSFileManager.class, @selector(URLForDirectory:inDomain:appropriateForURL:create:error:));
        IMP original = method_setImplementation(lookup, imp_implementationWithBlock(^NSURL *(id me, NSUInteger d, NSUInteger m, NSURL *u, BOOL c, NSError **e) { return nil; }));
        CHECK(system([NSString stringWithFormat:@"/bin/chmod +a 'everyone allow list,search,read,file_inherit,directory_inherit' '%@'", saves].fileSystemRepresentation) == 0, "setup of an access list");
        NSString *(^beside)(void) = ^NSString *{
            for (NSString *name in [files contentsOfDirectoryAtPath:saves error:NULL])
                if ([name hasPrefix:@"."] && name.length == 41)
                    return [saves stringByAppendingPathComponent:name];
            return nil;
        };
        __block NSUInteger asked = 0;
        BOOL (^private)(NSURL *) = ^BOOL(NSURL *url) {
            asked++;
            struct stat made;
            const char *path = beside().fileSystemRepresentation;
            CHECK(path && stat(path, &made) == 0 && (made.st_mode & 0777) == 0600, "file beside: mode");
            errno = 0;
            acl_t list = path ? acl_get_link_np(path, ACL_TYPE_EXTENDED) : NULL;
            acl_entry_t entry;
            CHECK(list ? acl_get_entry(list, ACL_FIRST_ENTRY, &entry) != 0 : errno == ENOENT, "file beside: an access list");
            if (list) acl_free(list);
            return YES;
        };
        CHECK(TSSpreadCombinePutPDF(copied, place(@"old.pdf"), private) && holds(place(@"old.pdf")) && asked == 1, "file beside: replaces");
        CHECK(EntriesOf(saves) == 5, "file beside: left after a save");
        CHECK(!TSSpreadCombinePutPDF(copied, place(@"late.pdf"), ^BOOL(NSURL *url) { return NO; }) && EntriesOf(saves) == 5, "file beside: left after a refusal");
        // A new place: the user's alone until it is in its place, refused or not.
        CHECK(!TSSpreadCombinePutPDF(copied, place(@"fresh.pdf"), ^BOOL(NSURL *url) { private(url); return NO; }) && asked == 2 && EntriesOf(saves) == 5, "file beside: a new place refused");
        mode_t usualMask = umask(022);
        CHECK(TSSpreadCombinePutPDFData([NSData dataWithContentsOfURL:copied], place(@"fresh.pdf"), private) && asked == 3 && holds(place(@"fresh.pdf")) &&
              stat(place(@"fresh.pdf").path.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0644, "file beside: a new place, from data");
        // A link put under its name: the file it leads to keeps its permissions.
        NSString *outside = [Folder stringByAppendingPathComponent:@"outside"];
        [@"x" writeToFile:outside atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        chmod(outside.fileSystemRepresentation, 0600);
        TSSpreadCombinePutPDF(copied, place(@"linked.pdf"), ^BOOL(NSURL *url) {
            NSString *made = beside();
            return made && unlink(made.fileSystemRepresentation) == 0 && symlink(outside.fileSystemRepresentation, made.fileSystemRepresentation) == 0;
        });
        CHECK(stat(outside.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0600, "file beside: permissions of another file changed");
        umask(usualMask);
        [files removeItemAtURL:place(@"linked.pdf") error:NULL];
        [files removeItemAtURL:place(@"fresh.pdf") error:NULL];
        // Another file put under its name stays when the save is refused.
        __block NSString *strangerFile = nil;
        CHECK(!TSSpreadCombinePutPDF(copied, place(@"late.pdf"), ^BOOL(NSURL *url) {
            strangerFile = beside();
            unlink(strangerFile.fileSystemRepresentation);
            [@"x" writeToFile:strangerFile atomically:NO encoding:NSUTF8StringEncoding error:NULL];
            return NO;
        }) && strangerFile && [files fileExistsAtPath:strangerFile], "file beside: another file removed");
        if (strangerFile)
            [files removeItemAtPath:strangerFile error:NULL];
        CHECK(system([NSString stringWithFormat:@"/bin/chmod -N '%@'", saves].fileSystemRepresentation) == 0 && chmod(saves.fileSystemRepresentation, 0300) == 0 &&
              open(saves.fileSystemRepresentation, O_RDONLY) < 0, "setup of a folder that cannot be listed");
        BOOL blind = TSSpreadCombinePutPDF(copied, place(@"blind.pdf"), yes);
        chmod(saves.fileSystemRepresentation, 0700);
        CHECK(blind && holds(place(@"blind.pdf")) && EntriesOf(saves) == 6, "file beside: a folder that cannot be listed");
        method_setImplementation(lookup, original);

        // Turning: failures leave nothing.
        TSSpreadCombineRemoveOwnFolders();
        NSUInteger before = EntriesOf(root.path);
        NSArray *turns = @[@90, @0, @270];
        CHECK(TSSpreadCombineTurnedPDF(copied, turns, FakeTeX(@"turnfail", @"exit 1\n"), @"/usr/bin:/bin") == nil, "turn: failure");
        CHECK(TSSpreadCombineTurnedPDF(copied, turns, FakeTeX(@"turnsame", @"cp input.pdf job.pdf\n"), @"/usr/bin:/bin") == nil, "turn: pages not turned");
        CHECK(TSSpreadCombineTurnedPDF(copied, @[@90], FakeTeX(@"turncount", @"cp input.pdf job.pdf\n"), @"/usr/bin:/bin") == nil, "turn: count");
        CHECK(TSSpreadCombineTurnedPDF(copied, turns, @"/nonexistent/pdftex", @"/usr/bin:/bin") == nil, "turn: no pdftex");
        CHECK(EntriesOf(root.path) == before, "turn: folders left");
        if (real) {
            NSURL *turnedPDF = TSSpreadCombineTurnedPDF(copied, turns, real, @"/usr/bin:/bin");
            CHECK([Pages(turnedPDF) isEqualToString:@"100x200/90 200x100/0 120x80/270"], "turned: %s", Pages(turnedPDF).UTF8String);
            for (NSUInteger i = 0; turnedPDF && i < 3; i++)
                CHECK([Drawn(turnedPDF, i, [turns[i] integerValue]) isEqualToData:Drawn(copied, i, [turns[i] integerValue])], "turned: page %lu looks different", (unsigned long)i + 1);
            CHECK(turnedPDF && TSSpreadCombineURLIsTemporary(turnedPDF), "turned: in a work folder");
            TSSpreadCombineRemoveWorkFolderOfURL(turnedPDF);
            CHECK(EntriesOf(root.path) == before, "turned: folder left");
        }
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
