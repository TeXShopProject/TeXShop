#!/usr/bin/env python3
"""Sync from the source to the Preview in the window that shows both (#118).

With Settings set to sync by search (or search first, or pdfsync), a
Command-click in the source of the single window moves its Preview to the
place, as SyncTeX does: the window comes forward when another window, such
as a file of the root, covers it, the side of the Preview opens when it is
folded away, and the separate Preview window never comes forward. In separate windows the
Preview window comes forward. Search sync marks the place with its own mark;
a short source never makes it search outside the text. pdfsync moves to the
page, also when the source's path is written with /private/tmp and the root's
with /tmp.

The production doPreviewSyncWithFilename:, its helpers and
doNewPreviewSyncWithFilename: run unchanged in a stand-in document. Its Preview
is a recording PDFView holding a real two-page PDF drawn with Core Text, and a
real .pdfsync file is read from a private folder. Nothing is put on screen and
no settings domain is read or written.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from source_tree import source_file

MUTATIONS = {
    'single-window-skips-sync': (
        '    [(MyPDFKitView *)self.pdfKitWindow.activeView setOldSync: YES];',
        '    if (useFullSplitWindow)\n        return;\n    [(MyPDFKitView *)self.pdfKitWindow.activeView setOldSync: YES];'),
    'single-window-brings-preview-window-forward': (
        '    if (! useFullSplitWindow) {\n        [self.pdfKitWindow makeKeyAndOrderFront: self];\n        return;\n    }\n',
        '    [self.pdfKitWindow makeKeyAndOrderFront: self];\n    if (! useFullSplitWindow)\n        return;\n'),
    'folded-preview-stays-folded': (
        '    [self revealFullSplitSide: NO];\n', ''),
    'covered-single-window-stays-behind': (
        '    if (! [fullSplitWindow isKeyWindow])\n        [fullSplitWindow makeKeyAndOrderFront: self];\n', ''),
    'late-match-shows-nothing': (
        '\t\t\t[self.pdfKitWindow.activeView display];\n\t\t\t[self showPreviewAfterSourceSync];\n\t\t\t\n\t\t\t/*\n\t\t\t[self.pdfKitWindow.activeView setIndexForMark: [[self.myPDFKitView document] indexForPage: thePage]];\n\t\t\t[self.pdfKitWindow.activeView setBoundsForMark: selectionBounds];\n\t\t\t[self.pdfKitWindow.activeView setDrawMark: YES];\n\t\t\t[self.pdfKitWindow.activeView goToPage: thePage];\n\t\t\t[self.pdfKitWindow.activeView display];\n\t\t\t*/',
        '\t\t\t[self.pdfKitWindow.activeView display];\n\t\t\t\n\t\t\t/*\n\t\t\t[self.pdfKitWindow.activeView setIndexForMark: [[self.myPDFKitView document] indexForPage: thePage]];\n\t\t\t[self.pdfKitWindow.activeView setBoundsForMark: selectionBounds];\n\t\t\t[self.pdfKitWindow.activeView setDrawMark: YES];\n\t\t\t[self.pdfKitWindow.activeView goToPage: thePage];\n\t\t\t[self.pdfKitWindow.activeView display];\n\t\t\t*/'),
    'range-past-end': (
        '    NSUInteger end = MIN(middle + window, length - 1);',
        '    NSUInteger end = middle + window;'),
    'search-uses-synctex-mark': (
        '    [(MyPDFKitView *)self.pdfKitWindow.activeView setOldSync: YES];',
        '    [(MyPDFKitView *)self.pdfKitWindow.activeView setOldSync: NO];'),
    'source-path-not-standardized': (
        '\t\tNSString *sourcePath = [fileName stringByStandardizingPath];',
        '\t\tNSString *sourcePath = fileName;'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')
a = source.index('- (void)doPreviewSyncWithFilename:(NSString *)fileName')
b = source.index('- (BOOL)doNewPreviewSyncWithFilename:', a)
b = source.index('\n}\n', b) + 3
methods = source[a:b]
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    assert methods.count(old) == 1, args.mutation
    methods = methods.replace(old, new, 1)

program = r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <CoreText/CoreText.h>

typedef enum { PDFSYNC = 0, SEARCHONLY = 1, SEARCHFIRST = 2, SYNCTEXFIRST = 3 } _SyncMethodType;
static NSString *SyncMethodKey = @"SyncMethod";

// The settings come from this stand-in, never from a defaults domain.
@interface TestSettings : NSObject
@property NSInteger syncMethod;
- (NSInteger)integerForKey:(NSString *)key;
@end
@implementation TestSettings
- (NSInteger)integerForKey:(NSString *)key { return [key isEqualToString:SyncMethodKey] ? self.syncMethod : 0; }
@end
static TestSettings *testSettings;
#define SUD testSettings

@interface MyPDFKitView : PDFView
@property NSInteger pageShown;
@property NSInteger marks;
@property NSInteger markPage;
@property NSRect markBounds;
@property NSInteger oldSyncValue; // -1 until set
@end
@implementation MyPDFKitView
- (void)cancelSearch {}
- (void)setProtectFind:(BOOL)flag {}
- (void)setOldSync:(BOOL)flag { self.oldSyncValue = flag; }
- (void)setIndexForMark:(NSInteger)index { self.markPage = index; }
- (void)setBoundsForMark:(NSRect)bounds { self.markBounds = bounds; }
- (void)setDrawMark:(BOOL)flag { if (flag) self.marks++; }
- (void)scrollSyncSelectionToVisible:(id)sender {}
- (void)goToKitPageNumber:(NSInteger)number { self.pageShown = number - 1; }
- (void)goToPage:(PDFPage *)page { self.pageShown = [self.document indexForPage:page]; }
- (void)display {}
@end

@interface RecordingPreviewWindow : NSObject
@property (strong) PDFView *activeView;
@property NSInteger broughtForward;
- (void)makeKeyAndOrderFront:(id)sender;
@end
@implementation RecordingPreviewWindow
- (void)makeKeyAndOrderFront:(id)sender { self.broughtForward++; }
@end

@interface RecordingSingleWindow : NSObject
@property BOOL key;
@property NSInteger broughtForward;
@end
@implementation RecordingSingleWindow
- (BOOL)isKeyWindow { return self.key; }
- (void)makeKeyAndOrderFront:(id)sender { self.broughtForward++; self.key = YES; }
@end

@interface TSDocument : NSObject
{
    BOOL useFullSplitWindow;
    RecordingSingleWindow *fullSplitWindow;
}
@property (strong) RecordingPreviewWindow *pdfKitWindow;
@property (strong) MyPDFKitView *myPDFKitView;
@property (strong) NSURL *fileURL;
@property NSInteger synctexCalls;
@property NSInteger previewSideOpened;
- (instancetype)initSingleWindow:(BOOL)single;
@end

@implementation TSDocument
- (instancetype)initSingleWindow:(BOOL)single
{
    self = [super init];
    useFullSplitWindow = single;
    return self;
}
- (BOOL)isIllustratorPreview { return NO; }
- (RecordingSingleWindow *)singleWindow { return fullSplitWindow; }
- (void)setSingleWindow:(RecordingSingleWindow *)window { fullSplitWindow = window; }
- (void)revealFullSplitSide:(BOOL)source { if (!source) self.previewSideOpened++; }
- (BOOL)doPreviewSyncTeXWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView
{
    self.synctexCalls++;
    return NO;
}
''' + methods + r'''
@end

// Pages of text that PDFKit can search; each sentence is on one page only.
static PDFDocument *PDFWithPages(NSArray<NSString *> *pages)
{
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 612, 792);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    for (NSString *text in pages) {
        CGContextBeginPage(context, &box);
        NSDictionary *attributes = @{NSFontAttributeName: [NSFont fontWithName:@"Helvetica" size:12]};
        NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:attributes];
        CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)string);
        CGPathRef path = CGPathCreateWithRect(CGRectMake(72, 72, 468, 648), NULL);
        CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL);
        CTFrameDraw(frame, context);
        CFRelease(frame); CGPathRelease(path); CFRelease(setter);
        CGContextEndPage(context);
    }
    CGPDFContextClose(context);
    CGContextRelease(context);
    CGDataConsumerRelease(consumer);
    return [[PDFDocument alloc] initWithData:data];
}

static int failures = 0;
static void Check(BOOL condition, NSString *what)
{
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", what.UTF8String);
        failures++;
    }
}

typedef struct { TSDocument *document; MyPDFKitView *preview; } Setup;
static Setup MakeDocument(BOOL single, PDFDocument *pdf, NSURL *url)
{
    TSDocument *document = [[TSDocument alloc] initSingleWindow:single];
    MyPDFKitView *preview = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    preview.document = pdf;
    preview.pageShown = -1;
    preview.markPage = -1;
    preview.oldSyncValue = -1;
    document.myPDFKitView = preview;
    document.pdfKitWindow = [RecordingPreviewWindow new];
    document.pdfKitWindow.activeView = preview;
    document.fileURL = url;
    RecordingSingleWindow *window = [RecordingSingleWindow new];
    window.key = YES; // the click was in the source of this window
    [document setSingleWindow:window];
    return (Setup){document, preview};
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        NSString *folder = [NSString stringWithUTF8String:argv[1]];
        NSString *first = @"Quiet harbors keep the morning ferries waiting for the tide.";
        NSString *second = @"Copper lanterns swing above the narrow market street at dusk.";
        PDFDocument *pdf = PDFWithPages(@[first, second]);
        Check(pdf.pageCount == 2, @"the test PDF has two pages");
        NSString *source = [NSString stringWithFormat:@"\\section{One}\n%@\n\n\\section{Two}\n%@\n", first, second];
        NSTextView *textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
        textView.string = source;
        NSUInteger click = [source rangeOfString:@"narrow market"].location + 3;
        testSettings = [TestSettings new];

        // Search sync and SyncTeX, in both kinds of window.
        for (NSNumber *method in @[@(SEARCHONLY), @(SEARCHFIRST), @(PDFSYNC), @(SYNCTEXFIRST)]) {
            for (NSNumber *single in @[@YES, @NO]) {
                testSettings.syncMethod = method.integerValue;
                Setup s = MakeDocument(single.boolValue, pdf, nil);
                [s.document doPreviewSyncWithFilename:nil andLine:5 andCharacterIndex:click andTextView:textView];
                NSString *where = [NSString stringWithFormat:@"method %ld, %@", (long)method.integerValue,
                                   single.boolValue ? @"single window" : @"separate windows"];
                if (method.integerValue == SYNCTEXFIRST) {
                    Check(s.document.synctexCalls == 1, [where stringByAppendingString:@": SyncTeX is asked"]);
                    Check(s.preview.oldSyncValue == NO, [where stringByAppendingString:@": the SyncTeX mark is used"]);
                    Check(s.preview.pageShown == -1, [where stringByAppendingString:@": no search follows SyncTeX"]);
                    Check(s.document.pdfKitWindow.broughtForward == 0, [where stringByAppendingString:@": the window stays"]);
                    continue;
                }
                Check(s.document.synctexCalls == 0, [where stringByAppendingString:@": SyncTeX is not asked"]);
                Check(s.preview.oldSyncValue == YES, [where stringByAppendingString:@": the search mark is used"]);
                if (method.integerValue == PDFSYNC) {
                    // No .pdfsync file: nothing moves, nothing opens and nothing comes forward.
                    Check(s.preview.pageShown == -1, [where stringByAppendingString:@": pdfsync without a file does nothing"]);
                    Check(s.document.pdfKitWindow.broughtForward == 0 && s.document.previewSideOpened == 0,
                          [where stringByAppendingString:@": pdfsync without a file keeps the windows"]);
                    continue;
                }
                Check(s.preview.pageShown == 1, [where stringByAppendingString:@": the Preview shows the second page"]);
                Check(s.preview.marks == 1 && s.preview.markPage == 1 && !NSIsEmptyRect(s.preview.markBounds),
                      [where stringByAppendingString:@": the place on the second page is marked"]);
                Check(s.document.pdfKitWindow.broughtForward == (single.boolValue ? 0 : 1),
                      [where stringByAppendingString:single.boolValue ? @": the separate Preview window stays hidden"
                                                                     : @": the Preview window comes forward"]);
                Check(s.document.previewSideOpened == (single.boolValue ? 1 : 0),
                      [where stringByAppendingString:single.boolValue ? @": the side of the Preview opens"
                                                                     : @": nothing else opens"]);
            }
        }

        // A short source: every click stays inside the text, and nothing is found or moved.
        testSettings.syncMethod = SEARCHONLY;
        for (NSString *text in @[@"a", @"abc\\bye\n", @"0123456789", @"0123456789A"]) {
            NSTextView *shortView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
            shortView.string = text;
            for (NSUInteger index = 0; index <= text.length; index++) {
                Setup s = MakeDocument(YES, pdf, nil);
                @try {
                    [s.document doPreviewSyncWithFilename:nil andLine:1 andCharacterIndex:index andTextView:shortView];
                } @catch (NSException *exception) {
                    Check(NO, [NSString stringWithFormat:@"a click at %lu in a source of %lu characters raises %@",
                               (unsigned long)index, (unsigned long)text.length, exception.name]);
                }
                Check(s.preview.pageShown == -1, @"a short source that is not in the PDF moves nothing");
            }
        }

        // A file of the root in a window of its own covers the single window: it comes forward.
        // The place is found only by the forward search, after the text around the click.
        testSettings.syncMethod = SEARCHONLY;
        NSString *late = [@"qqqqqqqqqqqqqqqqqqqq " stringByAppendingString:second];
        NSTextView *lateView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
        lateView.string = late;
        for (NSNumber *covered in @[@YES, @NO]) {
            Setup s = MakeDocument(YES, pdf, nil);
            [s.document singleWindow].key = !covered.boolValue;
            [s.document doPreviewSyncWithFilename:nil andLine:1 andCharacterIndex:0 andTextView:lateView];
            NSString *where = covered.boolValue ? @"covered single window" : @"single window in front";
            Check(s.preview.pageShown == 1 && s.preview.marks == 1, [where stringByAppendingString:@": a place found after the click is shown"]);
            Check(s.document.previewSideOpened == 1, [where stringByAppendingString:@": the side of the Preview opens for a place found after the click"]);
            Check([s.document singleWindow].broughtForward == (covered.boolValue ? 1 : 0),
                  [where stringByAppendingString:covered.boolValue ? @": the single window comes forward" : @": nothing is reordered"]);
            Check(s.document.pdfKitWindow.broughtForward == 0, [where stringByAppendingString:@": the separate Preview window stays hidden"]);
        }

        // pdfsync: a real file beside the root; the source's path may say /private/tmp for /tmp.
        NSString *rootPath = [folder stringByAppendingPathComponent:@"root.tex"];
        NSString *chapterPath = [folder stringByAppendingPathComponent:@"chapter.tex"];
        NSString *sync = @"root\nversion 1\n(chapter\nl 1 3\n)\nl 2 1\ns 1\np 2 100 100\ns 2\np 1 100 100\n";
        [sync writeToFile:[folder stringByAppendingPathComponent:@"root.pdfsync"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        // The files exist, as they do beside a typeset root; a path is standardized only then.
        [@"" writeToFile:rootPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [@"" writeToFile:chapterPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSString *spelled = [chapterPath hasPrefix:@"/private/"] ? chapterPath : [@"/private" stringByAppendingString:chapterPath];
        NSString *rootSpelled = [rootPath hasPrefix:@"/private/"] ? [rootPath substringFromIndex:8] : rootPath;
        for (NSNumber *single in @[@YES, @NO]) {
            for (NSNumber *method in @[@(PDFSYNC), @(SEARCHFIRST)]) {
                testSettings.syncMethod = method.integerValue;
                Setup s = MakeDocument(single.boolValue, pdf, [NSURL fileURLWithPath:rootSpelled]);
                NSTextView *chapterView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
                chapterView.string = @"Words that are not in the PDF at all, here.\n\n\nMore of them.\n";
                [s.document doPreviewSyncWithFilename:spelled andLine:3 andCharacterIndex:5 andTextView:chapterView];
                NSString *where = [NSString stringWithFormat:@"pdfsync, method %ld, %@", (long)method.integerValue,
                                   single.boolValue ? @"single window" : @"separate windows"];
                Check(s.preview.pageShown == 1, [where stringByAppendingString:@": the Preview shows the page of the chapter's line"]);
                Check(s.document.pdfKitWindow.broughtForward == (single.boolValue ? 0 : 1),
                      [where stringByAppendingString:@": only the separate Preview window comes forward"]);
                Check(s.document.previewSideOpened == (single.boolValue ? 1 : 0),
                      [where stringByAppendingString:@": the side of the Preview opens in the single window"]);
            }
        }
    }
    if (failures) {
        fprintf(stderr, "%d failure(s)\n", failures);
        return 1;
    }
    printf("ok\n");
    return 0;
}
'''

with tempfile.TemporaryDirectory(prefix='single-window-search-sync-') as temp:
    temp = Path(temp)
    (temp / 'test.m').write_text(program, encoding='utf-8')
    binary = temp / 'test'
    compile = subprocess.run(['clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz',
                              '-framework', 'CoreText', str(temp / 'test.m'), '-o', str(binary)],
                             capture_output=True, text=True)
    if compile.returncode:
        sys.stderr.write(compile.stderr)
        sys.exit(2)
    work = temp / 'work'
    work.mkdir()
    run = subprocess.run([str(binary), str(work)], capture_output=True, text=True,
                         env={'TMPDIR': str(temp) + '/', 'HOME': str(temp)})
    sys.stdout.write(run.stdout)
    sys.stderr.write(run.stderr)
    sys.exit(run.returncode)
