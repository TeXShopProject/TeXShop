#!/usr/bin/env python3
"""Sync from the source to the Preview in the window that shows both (#118).

With Settings set to sync by search (or search first, or pdfsync), a
Command-click in the source of the single window moves its Preview to the
place, as SyncTeX does, and never brings the separate Preview window forward.
In separate windows the Preview window still comes forward.

The production doPreviewSyncWithFilename: and doNewPreviewSyncWithFilename:
run unchanged in a stand-in document. Its Preview is a recording PDFView
holding a real two-page PDF drawn with Core Text; nothing is put on screen and
no settings domain is read or written.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from source_tree import source_file

MUTATIONS = {
    'single-window-skips-sync': (
        '    [(MyPDFKitView *)self.pdfKitWindow.activeView setOldSync: YES];',
        '    if (useFullSplitWindow)\n        return;\n    [(MyPDFKitView *)self.pdfKitWindow.activeView setOldSync: YES];'),
    'search-brings-preview-window-forward': (
        '\t\t\t[self.pdfKitWindow.activeView display];\n'
        '            if (! useFullSplitWindow)\n'
        '                [self.pdfKitWindow makeKeyAndOrderFront:self];\n'
        '\t\t\t\n\t\t\t/*\n\t\t\t[self.pdfKitWindow.activeView setIndexForMark: [[self.myPDFKitView document] indexForPage: thePage]];\n'
        '\t\t\t[self.pdfKitWindow.activeView setBoundsForMark: selectionBounds];\n'
        '\t\t\t[self.pdfKitWindow.activeView setDrawMark: YES];\n'
        '\t\t\t[self.pdfKitWindow.activeView goToPage: thePage];\n'
        '\t\t\t[self.pdfKitWindow.activeView display];\n'
        '\t\t\t[self.pdfKitWindow makeKeyAndOrderFront:self];',
        '\t\t\t[self.pdfKitWindow.activeView display];\n'
        '\t\t\t[self.pdfKitWindow makeKeyAndOrderFront:self];\n'
        '\t\t\t\n\t\t\t/*\n\t\t\t[self.pdfKitWindow.activeView setIndexForMark: [[self.myPDFKitView document] indexForPage: thePage]];\n'
        '\t\t\t[self.pdfKitWindow.activeView setBoundsForMark: selectionBounds];\n'
        '\t\t\t[self.pdfKitWindow.activeView setDrawMark: YES];\n'
        '\t\t\t[self.pdfKitWindow.activeView goToPage: thePage];\n'
        '\t\t\t[self.pdfKitWindow.activeView display];\n'
        '\t\t\t[self.pdfKitWindow makeKeyAndOrderFront:self];'),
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
@property BOOL oldSync;
@end
@implementation MyPDFKitView
- (void)cancelSearch {}
- (void)setProtectFind:(BOOL)flag {}
- (void)setIndexForMark:(NSInteger)index {}
- (void)setBoundsForMark:(NSRect)bounds {}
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

@interface TSDocument : NSObject
{
    BOOL useFullSplitWindow;
}
@property (strong) RecordingPreviewWindow *pdfKitWindow;
@property (strong) MyPDFKitView *myPDFKitView;
@property NSInteger synctexCalls;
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
- (NSURL *)fileURL { return nil; }
- (BOOL)doPreviewSyncTeXWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView
{
    self.synctexCalls++;
    return NO;
}
''' + methods + r'''
@end

// Two pages of text that PDFKit can search; each sentence is on one page only.
static PDFDocument *TwoPagePDF(NSArray<NSString *> *pages)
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

int main(void)
{
    @autoreleasepool {
        NSString *first = @"Quiet harbors keep the morning ferries waiting for the tide.";
        NSString *second = @"Copper lanterns swing above the narrow market street at dusk.";
        PDFDocument *pdf = TwoPagePDF(@[first, second]);
        Check(pdf.pageCount == 2, @"the test PDF has two pages");
        NSString *source = [NSString stringWithFormat:@"\\section{One}\n%@\n\n\\section{Two}\n%@\n", first, second];
        NSTextView *textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
        textView.string = source;
        NSUInteger click = [source rangeOfString:@"narrow market"].location + 3;
        testSettings = [TestSettings new];

        for (NSNumber *method in @[@(SEARCHONLY), @(SEARCHFIRST), @(PDFSYNC), @(SYNCTEXFIRST)]) {
            for (NSNumber *single in @[@YES, @NO]) {
                testSettings.syncMethod = method.integerValue;
                TSDocument *document = [[TSDocument alloc] initSingleWindow:single.boolValue];
                MyPDFKitView *preview = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
                preview.document = pdf;
                preview.pageShown = -1;
                document.myPDFKitView = preview;
                document.pdfKitWindow = [RecordingPreviewWindow new];
                document.pdfKitWindow.activeView = preview;
                [document doPreviewSyncWithFilename:nil andLine:5 andCharacterIndex:click andTextView:textView];
                NSString *where = [NSString stringWithFormat:@"method %ld, %@", (long)method.integerValue,
                                   single.boolValue ? @"single window" : @"separate windows"];
                if (method.integerValue == SYNCTEXFIRST) {
                    Check(document.synctexCalls == 1, [where stringByAppendingString:@": SyncTeX is asked"]);
                    Check(preview.pageShown == -1, [where stringByAppendingString:@": no search follows SyncTeX"]);
                    Check(document.pdfKitWindow.broughtForward == 0, [where stringByAppendingString:@": the window stays"]);
                    continue;
                }
                Check(document.synctexCalls == 0, [where stringByAppendingString:@": SyncTeX is not asked"]);
                if (method.integerValue == PDFSYNC) {
                    // No .pdfsync file: nothing moves, and nothing comes forward.
                    Check(preview.pageShown == -1, [where stringByAppendingString:@": pdfsync without a file does nothing"]);
                    Check(document.pdfKitWindow.broughtForward == 0, [where stringByAppendingString:@": pdfsync without a file keeps the window"]);
                    continue;
                }
                Check(preview.pageShown == 1, [where stringByAppendingString:@": the Preview shows the second page"]);
                Check(preview.marks == 1, [where stringByAppendingString:@": the place is marked"]);
                NSInteger forward = single.boolValue ? 0 : 1;
                Check(document.pdfKitWindow.broughtForward == forward,
                      [where stringByAppendingString:single.boolValue ? @": the separate Preview window stays hidden"
                                                                     : @": the Preview window comes forward"]);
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
    run = subprocess.run([str(binary)], capture_output=True, text=True, env={'TMPDIR': str(temp) + '/', 'HOME': str(temp)})
    sys.stdout.write(run.stdout)
    sys.stderr.write(run.stderr)
    sys.exit(run.returncode)
