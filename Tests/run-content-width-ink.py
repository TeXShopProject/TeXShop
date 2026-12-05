#!/usr/bin/env python3
"""Resolution-1.0 ink for Fit to Content Width (#62).

Synthetic PDFs are generated while the probe runs. Core Graphics and PDFKit must agree within
one page point on each edge. A borderless link may use the background measurement; a popup,
highlight, ink mark, bordered link or unknown annotation may not. The workers reject those
annotations themselves, and a rejection stores nothing. A highlight or ink mark added to
the open document leaves the clone for the rest of its life. The three benchmark PDFs stay
outside this repository.
"""
from pathlib import Path
import argparse, os, subprocess, sys, tempfile
from mutation_outcome import broken, replace_counted, require_failed_check
from source_tree import include_args

MUTATIONS = {
    'gray-not-ink': ('if (line[column] < 240)', 'if (line[column] < 200)'),
    # The bitmap is the requested box, so deleting the clip still leaves outside ink off the
    # bitmap. Measuring the media box instead pulls that ink in. Both box arguments change.
    'crop-includes-outside': ('(CGPDFBox)box', 'kCGPDFMediaBox'),
    'corner-flipped': ('(height - 1 - maxY)', 'minY'),
    # Invisible (1) is treated as NoView (32). The only such test is the allowlist.
    'invisible-ignored': ('(flags & 32)', '(flags & 33)'),
    # /BS replaces /Border instead of taking the wider of the two.
    'bs-overridden': ('width = saw ? MAX(width, value) : value;', 'width = value;'),
    # The fast path accepts an encrypted document. The worker check is removed below too.
    'encrypted-allowed': ('document.isEncrypted || document.isLocked || ', ''),
    # An annotation added or removed in memory is not heard of: the clone file stays in use.
    'annotation-edits-unheard': ('        TSContentWidthNoteAnnotationChange(note.object);\n', '        (void)note;\n'),
    # Pages inserted, removed or exchanged are not heard of.
    'page-edits-unheard': ('        TSContentWidthNoteDrawingDiverged(note.object);\n', '        (void)note;\n'),
}
# Mutations of the displayed document and its pages (TSExternalPDFSnapshot.m).
SNAPSHOT_MUTATIONS = {
    'pages-not-live': ('    return [TSLivePDFPage class];\n', '    return [PDFPage class];\n'),
    'removal-unheard': ('''    [super removeAnnotation:annotation];
    if (document)
        [NSNotificationCenter.defaultCenter postNotificationName:TSLivePDFAnnotationsChangedNotification object:document];
''', '''    [super removeAnnotation:annotation];
'''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted([*MUTATIONS, *SNAPSHOT_MUTATIONS]))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import "TSContentWidth.h"
#import "TSExternalPDFReload.h"
#import "TSContentZoom.h"

static NSUInteger checks;
static void check(BOOL ok, NSString *message) {
    checks++;
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}

@interface PDFBuf : NSObject
@property (strong) NSMutableData *data;
@property (strong) NSMutableArray<NSNumber *> *offsets;
@end
@implementation PDFBuf
- (instancetype)init {
    self = [super init];
    _data = [NSMutableData dataWithData:[@"%PDF-1.4\n" dataUsingEncoding:NSASCIIStringEncoding]];
    _offsets = [NSMutableArray array];
    return self;
}
- (NSUInteger)add:(NSString *)body {
    NSUInteger number = self.offsets.count + 1;
    [self.offsets addObject:@(self.data.length)];
    NSString *object = [NSString stringWithFormat:@"%lu 0 obj\n%@\nendobj\n", (unsigned long)number, body];
    [self.data appendData:[object dataUsingEncoding:NSASCIIStringEncoding]];
    return number;
}
- (NSData *)finish {
    NSUInteger xref = self.data.length;
    NSMutableString *table = [NSMutableString stringWithFormat:@"xref\n0 %lu\n0000000000 65535 f \n", (unsigned long)self.offsets.count + 1];
    for (NSNumber *offset in self.offsets)
        [table appendFormat:@"%010ld 00000 n \n", offset.longValue];
    [table appendFormat:@"trailer\n<< /Size %lu /Root 1 0 R >>\nstartxref\n%lu\n%%%%EOF\n",
        (unsigned long)self.offsets.count + 1, (unsigned long)xref];
    [self.data appendData:[table dataUsingEncoding:NSASCIIStringEncoding]];
    return self.data;
}
@end

static NSData *pdfPages(NSArray<NSDictionary *> *pages) {
    PDFBuf *buf = [PDFBuf new];
    [buf add:@"<< /Type /Catalog /Pages 2 0 R >>"];
    NSMutableString *kids = [NSMutableString string];
    for (NSUInteger i = 0; i < pages.count; i++)
        [kids appendFormat:@"%lu 0 R ", (unsigned long)(3 + i * 2)];
    [buf add:[NSString stringWithFormat:@"<< /Type /Pages /Kids [%@] /Count %lu >>", kids, (unsigned long)pages.count]];
    for (NSDictionary *page in pages) {
        NSString *extra = page[@"extra"] ?: @"";
        [buf add:[NSString stringWithFormat:@"<< /Type /Page /Parent 2 0 R /MediaBox %@ /CropBox %@ /Rotate %ld /Contents %lu 0 R /Resources << >> %@ >>",
            page[@"media"], page[@"crop"] ?: page[@"media"], [page[@"rotate"] integerValue],
            (unsigned long)buf.offsets.count + 2, extra]];
        NSString *stream = page[@"stream"] ?: @"";
        [buf add:[NSString stringWithFormat:@"<< /Length %lu >>\nstream\n%@\nendstream",
            (unsigned long)stream.length + 1, stream]];
    }
    return buf.finish;
}

// A one-page PDF whose only annotation is written into the file, not added afterwards.
static NSData *pdfAnnotated(NSString *annotation, NSString *extra) {
    PDFBuf *buf = [PDFBuf new];
    [buf add:@"<< /Type /Catalog /Pages 2 0 R >>"];
    [buf add:@"<< /Type /Pages /Kids [3 0 R] /Count 1 >>"];
    [buf add:@"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents 4 0 R /Resources << >> /Annots [5 0 R] >>"];
    NSString *stream = @"0 g\n30 20 40 30 re f";
    [buf add:[NSString stringWithFormat:@"<< /Length %lu >>\nstream\n%@\nendstream", (unsigned long)stream.length + 1, stream]];
    [buf add:annotation];
    if (extra) [buf add:extra];
    return buf.finish;
}

// Enough blank pages that rereading the stored prefix from page 0 takes longer than one slice.
static NSData *manyBlankPages(NSUInteger count) {
    PDFBuf *buf = [PDFBuf new];
    [buf add:@"<< /Type /Catalog /Pages 2 0 R >>"];
    NSMutableString *kids = [NSMutableString string];
    for (NSUInteger i = 0; i < count; i++)
        [kids appendFormat:@"%lu 0 R ", (unsigned long)(3 + i)];
    [buf add:[NSString stringWithFormat:@"<< /Type /Pages /Kids [%@] /Count %lu >>", kids, (unsigned long)count]];
    NSUInteger contents = 3 + count;
    for (NSUInteger i = 0; i < count; i++)
        [buf add:[NSString stringWithFormat:@"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents %lu 0 R >>", (unsigned long)contents]];
    [buf add:@"<< /Length 1 >>\nstream\n\nendstream"];
    return buf.finish;
}

// Borderless links, then one popup. The workers still have to see the popup.
static NSData *manyLinks(NSUInteger count) {
    PDFBuf *buf = [PDFBuf new];
    [buf add:@"<< /Type /Catalog /Pages 2 0 R >>"];
    [buf add:@"<< /Type /Pages /Kids [3 0 R] /Count 1 >>"];
    NSMutableString *annots = [NSMutableString string];
    for (NSUInteger i = 0; i < count + 1; i++)
        [annots appendFormat:@"%lu 0 R ", (unsigned long)(5 + i)];
    [buf add:[NSString stringWithFormat:@"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents 4 0 R /Annots [%@] >>", annots]];
    [buf add:@"<< /Length 1 >>\nstream\n\nendstream"];
    for (NSUInteger i = 0; i < count; i++)
        [buf add:@"<< /Type /Annot /Subtype /Link /Rect [1 1 2 2] /Border [0 0 0] >>"];
    [buf add:@"<< /Type /Annot /Subtype /Popup /Rect [1 1 20 20] >>"];
    return buf.finish;
}

static BOOL near(CGFloat value, CGFloat expected) { return fabs(value - expected) <= 1.0; }
static BOOL sameRect(NSRect a, NSRect b) {
    return near(a.origin.x, b.origin.x) && near(a.origin.y, b.origin.y) && near(NSMaxX(a), NSMaxX(b)) && near(NSMaxY(a), NSMaxY(b));
}
static NSString *rectString(NSRect r) {
    return [NSString stringWithFormat:@"(%.2f,%.2f %.2fx%.2f)", r.origin.x, r.origin.y, r.size.width, r.size.height];
}

static void checkInk(NSString *name, PDFPage *page, CGPDFPageRef cg, PDFDisplayBox box, BOOL expectInk, NSRect expected) {
    NSRect kit = NSZeroRect, cgInk = NSZeroRect;
    TSContentInkStatus kitStatus = TSContentInkMeasure(page, box, 1.0, &kit);
    TSContentInkStatus cgStatus = TSContentInkMeasureCG(cg, box, 1.0, &cgInk);
    BOOL kitBlank = kitStatus == TSContentInkBlank, cgBlank = cgStatus == TSContentInkBlank;
    check(kitStatus != TSContentInkFailed && cgStatus != TSContentInkFailed, [name stringByAppendingString:@" draws"]);
    check(kitBlank == cgBlank && (kitBlank || sameRect(kit, cgInk)),
          [NSString stringWithFormat:@"%@ Core Graphics %@ PDFKit %@", name, rectString(cgInk), rectString(kit)]);
    if (expectInk)
        check(kitStatus == TSContentInkFound && sameRect(kit, expected),
              [NSString stringWithFormat:@"%@ %@ wanted %@", name, rectString(kit), rectString(expected)]);
    else
        check(kitBlank && cgBlank, [name stringByAppendingString:@" is blank"]);
    NSRect old = TSContentInkBoundsAt(page, box, 1.0);
    check(NSIsEmptyRect(old) == kitBlank && (kitBlank || NSEqualRects(old, kit)), [name stringByAppendingString:@" matches the zoom measurement"]);
}

@interface TSExternalPDFDocument : PDFDocument
@property (copy) NSString *snapshotDirectory;
@end
@interface ProbeView : PDFView <TSContentWidthMeasuring>
@property NSUInteger later;
@end
@implementation ProbeView
- (void)measureContentLater { self.later++; }
@end

static BOOL drawDiverges = NO;
@interface PDFPage (SliceGeneration)
- (void)ts_test_drawWithBox:(PDFDisplayBox)box toContext:(CGContextRef)context;
@end
@implementation PDFPage (SliceGeneration)
- (void)ts_test_drawWithBox:(PDFDisplayBox)box toContext:(CGContextRef)context
{
    [self ts_test_drawWithBox:box toContext:context];
    if (!drawDiverges) return;
    drawDiverges = NO;
    PDFAnnotation *mark = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(100, 60, 25, 25) forType:PDFAnnotationSubtypeSquare withProperties:nil];
    mark.color = NSColor.blackColor;
    [self addAnnotation:mark];
    [self.document insertPage:[[PDFPage alloc] init] atIndex:self.document.pageCount];
}
@end

static PDFDocument *cloneAt(NSString *root, NSString *name, NSData *data, NSMutableArray *keep) {
    NSString *directory = [root stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
    NSURL *url = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"snapshot.pdf"]];
    [data writeToURL:url atomically:YES];
    TSExternalPDFDocument *document = [[TSExternalPDFDocument alloc] initWithURL:url];
    document.snapshotDirectory = directory;
    [keep addObject:document];
    return document;
}

static TSContentWidthResult finish(ProbeView *view) {
    __block TSContentWidthResult result = (TSContentWidthResult)-1;
    BOOL started = TSContentWidthScheduleFast(view, ^(TSContentWidthResult next) { result = next; });
    check(started, @"a background measurement starts");
    for (int i = 0; i < 300 && result < 0; i++)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    check(result >= 0, @"the background measurement finishes");
    return result;
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *root = [NSString stringWithUTF8String:argv[1]];
        [NSApplication sharedApplication];
        // After NSApplication, which installs a handler of its own.
        NSSetUncaughtExceptionHandler(FailOnException);
        NSData *data = pdfPages(@[
            @{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @"0 g\n10 20 30 40 re f"},
            @{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @""},
            @{@"media": @"[0 0 180 240]", @"rotate": @90, @"stream": @"0 g\n12 18 25 36 re f"},
            @{@"media": @"[0 0 180 240]", @"rotate": @180, @"stream": @"0 g\n12 18 25 36 re f"},
            @{@"media": @"[0 0 180 240]", @"rotate": @270, @"stream": @"0 g\n12 18 25 36 re f"},
            @{@"media": @"[0 0 220 400]", @"crop": @"[15 25 180 300]", @"rotate": @90, @"stream": @"0 g\n4 6 8 8 re f\n0 g\n40 60 50 70 re f"},
            @{@"media": @"[-80 -40 120 160]", @"rotate": @0, @"stream": @"0 g\n-10 20 30 25 re f"},
            @{@"media": @"[100 80 280 260]", @"rotate": @0, @"stream": @"0 g\n130 110 40 50 re f"},
            @{@"media": @"[0 0 200 300]", @"crop": @"[30 40 170 250]", @"rotate": @0, @"stream": @"0 g\n5 5 10 10 re f\n0 g\n50 70 40 30 re f"},
            @{@"media": @"[0 0 120 80]", @"rotate": @0, @"stream": @"0 g\n0 0 1 80 re f"},
            @{@"media": @"[0 0 50 40]", @"rotate": @0, @"stream": @"0 g\n49 39 1 1 re f"},
            @{@"media": @"[0 0 80 60]", @"rotate": @0, @"stream": @"0.9372549 g\n10 10 40 30 re f"},
            @{@"media": @"[0 0 80 60]", @"rotate": @0, @"stream": @"0.9411765 g\n10 10 40 30 re f"},
            @{@"media": @"[0 0 4500 90]", @"rotate": @0, @"stream": @"0 g\n100 15 30 20 re f"},
            @{@"media": @"[0 0 200 80]", @"rotate": @0, @"stream": @"0 g\n10 10 40 20 re f"},
            @{@"media": @"[0 0 200 80]", @"rotate": @0, @"stream": @"0 g\n150 10 40 20 re f"},
            @{@"media": @"[0 0 595 842]", @"rotate": @0, @"stream": @"0 g\n107 150 200 400 re f"},
            @{@"media": @"[0 0 842 1191]", @"rotate": @0, @"stream": @"0 g\n80 90 300 500 re f"},
        ]);
        NSString *path = [root stringByAppendingPathComponent:@"pages.pdf"];
        [data writeToFile:path atomically:YES];
        PDFDocument *document = [[PDFDocument alloc] initWithData:data];
        CGPDFDocumentRef cg = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path]);
        check(document.pageCount == 18 && CGPDFDocumentGetNumberOfPages(cg) == 18, @"the synthetic PDF opens");
        NSArray *names = @[@"black", @"blank", @"rot90", @"rot180", @"rot270", @"rot90-crop", @"negative", @"shifted",
            @"crop", @"edge", @"corner", @"gray239", @"gray240", @"long", @"left", @"right", @"a4", @"a3"];
        NSArray *expect = @[
            @[@YES, [NSValue valueWithRect:NSMakeRect(10, 20, 30, 40)]], @[@NO],
            @[@YES, [NSValue valueWithRect:NSMakeRect(12, 18, 25, 36)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(12, 18, 25, 36)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(12, 18, 25, 36)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(40, 60, 50, 70)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(-10, 20, 30, 25)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(130, 110, 40, 50)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(50, 70, 40, 30)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(0, 0, 1, 80)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(49, 39, 1, 1)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(10, 10, 40, 30)]], @[@NO],
            @[@YES, [NSValue valueWithRect:NSMakeRect(100, 15, 30, 20)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(10, 10, 40, 20)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(150, 10, 40, 20)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(107, 150, 200, 400)]],
            @[@YES, [NSValue valueWithRect:NSMakeRect(80, 90, 300, 500)]],
        ];
        for (NSUInteger i = 0; i < names.count; i++) {
            BOOL ink = [expect[i][0] boolValue];
            checkInk(names[i], [document pageAtIndex:i], CGPDFDocumentGetPage(cg, i + 1), kPDFDisplayBoxCropBox,
                     ink, ink ? [expect[i][1] rectValue] : NSZeroRect);
        }
        NSRect media = NSZeroRect;
        TSContentInkMeasure([document pageAtIndex:8], kPDFDisplayBoxMediaBox, 1.0, &media);
        check(near(media.origin.x, 5) && near(media.origin.y, 5), @"the media box keeps ink outside the crop");
        CGPDFDocumentRelease(cg);

        check(TSContentWidthMeasureAll(document, kPDFDisplayBoxCropBox), @"every page is stored");
        check(TSContentWidthIsComplete(document, kPDFDisplayBoxCropBox), @"the store is complete");
        BOOL known = NO;
        NSRect blank = TSContentWidthRawInk(document, kPDFDisplayBoxCropBox, [document pageAtIndex:1], &known);
        check(known && NSIsEmptyRect(blank), @"a blank page is stored and empty");
        NSInteger generation = TSContentWidthGeneration(document);
        TSContentWidthNoteAnnotationChange(document);
        check(TSContentWidthGeneration(document) == generation + 1 && !TSContentWidthIsComplete(document, kPDFDisplayBoxCropBox),
              @"an annotation change drops the stored ink");
        TSContentWidthRecordFailure(document, kPDFDisplayBoxCropBox);
        check(TSContentWidthHasFailure(document, kPDFDisplayBoxCropBox), @"a failed measurement is recorded");
        TSContentWidthNoteAnnotationChange(document);
        check(!TSContentWidthHasFailure(document, kPDFDisplayBoxCropBox), @"the next generation can be measured");
        PDFDocument *empty = [PDFDocument new];
        check(!TSContentWidthIsComplete(empty, kPDFDisplayBoxCropBox) && !TSContentWidthHasFailure(empty, kPDFDisplayBoxCropBox),
              @"a document with no pages is not measured and not a failure");
        ProbeView *plain = [ProbeView new];
        plain.document = document;
        check(!TSContentWidthScheduleFast(plain, nil), @"a document opened from memory stays on PDFKit");

        NSMutableArray *keep = [NSMutableArray array];
        NSData *plainPage = pdfPages(@[@{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @"0 g\n10 20 30 40 re f"}]);
        PDFDocument *fast = cloneAt(root, @"fast", plainPage, keep);
        check(!TSContentWidthDrawingDiverged(fast), @"opening a clone is not a structural edit");
        ProbeView *view = [ProbeView new];
        view.displayBox = kPDFDisplayBoxCropBox;
        view.document = fast;
        TSContentWidthWatch(view);
        check(finish(view) == TSContentWidthResultReady && TSContentWidthIsComplete(fast, kPDFDisplayBoxCropBox),
              @"the clone is measured off the main thread");
        known = NO;
        NSRect stored = TSContentWidthRawInk(fast, kPDFDisplayBoxCropBox, [fast pageAtIndex:0], &known);
        check(known && sameRect(stored, NSMakeRect(10, 20, 30, 40)), @"the background result is the raw ink");

        ProbeView *other = [ProbeView new];
        other.displayBox = kPDFDisplayBoxCropBox;
        other.document = fast;
        TSContentWidthWatch(other);
        __block NSUInteger ready = 0;
        check(TSContentWidthScheduleFast(view, ^(TSContentWidthResult result) { if (result == TSContentWidthResultReady) ready++; }), @"the first view joins");
        check(TSContentWidthScheduleFast(other, ^(TSContentWidthResult result) { if (result == TSContentWidthResultReady) ready++; }), @"the second view joins the same job");
        for (int i = 0; i < 300 && ready < 2; i++)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        check(ready == 2, @"both views hear the same result");

        PDFDocument *stale = cloneAt(root, @"stale", plainPage, keep);
        ProbeView *staleView = [ProbeView new];
        staleView.displayBox = kPDFDisplayBoxCropBox;
        staleView.document = stale;
        __block TSContentWidthResult staleResult = (TSContentWidthResult)-1;
        check(TSContentWidthScheduleFast(staleView, ^(TSContentWidthResult result) { staleResult = result; }), @"a job can be cancelled");
        TSContentWidthNoteAnnotationChange(stale);
        for (int i = 0; i < 300 && staleResult < 0; i++)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        check(staleResult == TSContentWidthResultRetry && !TSContentWidthIsComplete(stale, kPDFDisplayBoxCropBox),
              @"a cancelled job writes nothing");

        PDFDocument *turned = cloneAt(root, @"turned", plainPage, keep);
        TSContentWidthNoteDrawingDiverged(turned);
        ProbeView *turnedView = [ProbeView new];
        turnedView.document = turned;
        check(TSContentWidthDrawingDiverged(turned) && !TSContentWidthScheduleFast(turnedView, nil),
              @"after the pages are turned the clone stays on PDFKit");

        NSDictionary *annotations = @{
            @"link": @"<< /Type /Annot /Subtype /Link /Rect [1 1 12 12] /Border [0 0 0] >>",
            @"noview": @"<< /Type /Annot /Subtype /Square /Rect [1 1 20 12] /F 32 >>",
            @"no-border-key": @"<< /Type /Annot /Subtype /Link /Rect [1 1 12 12] >>",
            @"border": @"<< /Type /Annot /Subtype /Link /Rect [1 1 12 12] /BS << /W 1 >> /Border [0 0 1] >>",
            @"appearance": @"<< /Type /Annot /Subtype /Link /Rect [1 1 12 12] /Border [0 0 0] /AP << /N 6 0 R >> >>",
            @"popup": @"<< /Type /Annot /Subtype /Popup /Rect [1 1 20 20] >>",
            @"highlight": @"<< /Type /Annot /Subtype /Highlight /Rect [1 1 20 12] /QuadPoints [1 12 20 12 1 1 20 1] >>",
            @"ink": @"<< /Type /Annot /Subtype /Ink /Rect [1 1 20 12] /InkList [[1 1 12 8]] >>",
            @"unknown": @"<< /Type /Annot /Subtype /Foo /Rect [1 1 20 12] >>",
            @"invisible": @"<< /Type /Annot /Subtype /Square /Rect [1 1 20 12] /F 1 >>",
            @"hidden": @"<< /Type /Annot /Subtype /Square /Rect [1 1 20 12] /F 2 >>",
            @"noview-popup": @"<< /Type /Annot /Subtype /Popup /Rect [1 1 20 20] /F 32 >>",
            @"border0-bs1": @"<< /Type /Annot /Subtype /Link /Rect [1 1 12 12] /Border [0 0 0] /BS << /W 1 >> >>",
            @"bs-no-w": @"<< /Type /Annot /Subtype /Link /Rect [1 1 12 12] /BS << /S /S >> >>",
            // /Border is wider than /BS. PDFKit follows /BS and draws nothing. Taking only
            // /BS would accept the page; the allowlist still refuses the wider /Border.
            @"border2-bs0": @"<< /Type /Annot /Subtype /Link /Rect [1 1 12 12] /Border [0 0 2] /BS << /W 0 >> >>",
        };
        NSSet *allowed = [NSSet setWithArray:@[@"link", @"noview", @"no-border-key"]];
        for (NSString *name in annotations) {
            NSString *extra = [name isEqualToString:@"appearance"] ?
                @"<< /Type /XObject /Subtype /Form /BBox [0 0 12 12] /Length 19 >>\nstream\n0 g\n0 0 12 12 re f\nendstream" : nil;
            PDFDocument *annotated = cloneAt(root, name, pdfAnnotated(annotations[name], extra), keep);
            ProbeView *annotatedView = [ProbeView new];
            annotatedView.displayBox = kPDFDisplayBoxCropBox;
            annotatedView.document = annotated;
            BOOL allow = [allowed containsObject:name];
            __block TSContentWidthResult result = (TSContentWidthResult)-1;
            BOOL started = TSContentWidthScheduleFast(annotatedView, ^(TSContentWidthResult next) { result = next; });
            check(started, [NSString stringWithFormat:@"%@ starts a background measurement", name]);
            for (int i = 0; i < 300 && result < 0; i++)
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
            known = NO;
            NSRect ink = TSContentWidthRawInk(annotated, kPDFDisplayBoxCropBox, [annotated pageAtIndex:0], &known);
            // PDFKit draws an appearance, a highlight, or ink differently from Core Graphics.
            // The new cases are the ones whose allowlist has to follow what PDFKit draws.
            NSRect pageInk = NSMakeRect(30, 20, 40, 30);
            if (allow || [@[@"invisible", @"border0-bs1", @"bs-no-w"] containsObject:name]) {
                NSRect kitInk = NSZeroRect;
                TSContentInkStatus kitStatus = TSContentInkMeasure([annotated pageAtIndex:0], kPDFDisplayBoxCropBox, 1.0, &kitInk);
                BOOL matchesPage = sameRect(kitInk, pageInk);
                check(kitStatus == TSContentInkFound && matchesPage == allow,
                      [NSString stringWithFormat:@"%@ PDFKit %@ the page ink %@", name, allow ? @"keeps" : @"extends", rectString(kitInk)]);
            }
            if (allow) {
                check(result == TSContentWidthResultReady && known && sameRect(ink, NSMakeRect(30, 20, 40, 30)),
                      [NSString stringWithFormat:@"%@ leaves the ink unchanged", name]);
            } else {
                check(result == TSContentWidthResultPDFKit && !known,
                      [NSString stringWithFormat:@"%@ stays off the stored measurement", name]);
                check(!TSContentWidthScheduleFast(annotatedView, nil),
                      [NSString stringWithFormat:@"%@ is not measured in the background again", name]);
            }
        }
        PDFDocument *dictAnnots = cloneAt(root, @"dict-annots", pdfPages(@[
            @{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @"0 g\n30 20 40 30 re f",
              @"extra": @"/Annots << /Subtype /Link >>"},
        ]), keep);
        ProbeView *dictView = [ProbeView new];
        dictView.displayBox = kPDFDisplayBoxCropBox;
        dictView.document = dictAnnots;
        __block TSContentWidthResult dictResult = (TSContentWidthResult)-1;
        check(TSContentWidthScheduleFast(dictView, ^(TSContentWidthResult next) { dictResult = next; }),
              @"a dictionary of annotations can start a background measurement");
        for (int i = 0; i < 300 && dictResult < 0; i++)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        known = NO;
        TSContentWidthRawInk(dictAnnots, kPDFDisplayBoxCropBox, [dictAnnots pageAtIndex:0], &known);
        check(dictResult == TSContentWidthResultPDFKit && !known, @"annotations that are not an array stay off the stored measurement");
        check(!TSContentWidthScheduleFast(dictView, nil), @"annotations that are not an array are not measured in the background again");
        {
            NSString *directory = [root stringByAppendingPathComponent:@"owner-password"];
            [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
            NSURL *url = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"snapshot.pdf"]];
            PDFDocument *plain = [[PDFDocument alloc] initWithData:plainPage];
            check([plain writeToURL:url withOptions:@{PDFDocumentOwnerPasswordOption: @"ts-owner"}],
                  @"an owner password can be written");
            TSExternalPDFDocument *locked = [[TSExternalPDFDocument alloc] initWithURL:url];
            locked.snapshotDirectory = directory;
            [keep addObject:locked];
            ProbeView *lockedView = [ProbeView new];
            lockedView.displayBox = kPDFDisplayBoxCropBox;
            lockedView.document = locked;
            check(locked.isEncrypted && locked.pageCount > 0 && !TSContentWidthScheduleFast(lockedView, nil),
                  @"an owner password stays off the background measurement");
        }

        NSData *mixed = pdfPages(@[
            @{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @"0 g\n10 20 30 40 re f"},
            @{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @"0 g\n12 18 20 16 re f",
              @"extra": @"/Annots [<< /Type /Annot /Subtype /Popup /Rect [1 1 20 20] >>]"},
        ]);
        PDFDocument *mixedDocument = cloneAt(root, @"mixed", mixed, keep);
        ProbeView *mixedView = [ProbeView new];
        mixedView.displayBox = kPDFDisplayBoxCropBox;
        mixedView.document = mixedDocument;
        __block TSContentWidthResult mixedResult = (TSContentWidthResult)-1;
        check(TSContentWidthScheduleFast(mixedView, ^(TSContentWidthResult next) { mixedResult = next; }),
              @"a later popup can start a background measurement");
        for (int i = 0; i < 300 && mixedResult < 0; i++)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        known = NO;
        TSContentWidthRawInk(mixedDocument, kPDFDisplayBoxCropBox, [mixedDocument pageAtIndex:0], &known);
        BOOL secondKnown = NO;
        TSContentWidthRawInk(mixedDocument, kPDFDisplayBoxCropBox, [mixedDocument pageAtIndex:1], &secondKnown);
        check(mixedResult == TSContentWidthResultPDFKit && !known && !secondKnown,
              @"a popup on a later page stores neither page");

        // The clone file has no annotation added or removed after it was copied. Finishing
        // the fast path again would fit without that ink.
        for (NSString *kind in @[@"highlight", @"ink"]) {
            PDFDocument *live = cloneAt(root, [@"live-" stringByAppendingString:kind], plainPage, keep);
            ProbeView *liveView = [ProbeView new];
            liveView.displayBox = kPDFDisplayBoxCropBox;
            liveView.document = live;
            check(finish(liveView) == TSContentWidthResultReady && TSContentWidthIsComplete(live, kPDFDisplayBoxCropBox),
                  [NSString stringWithFormat:@"%@ starts from a clone with no annotations", kind]);
            PDFAnnotationSubtype type = [kind isEqualToString:@"highlight"] ? PDFAnnotationSubtypeHighlight : PDFAnnotationSubtypeInk;
            PDFAnnotation *mark = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(4, 4, 36, 14) forType:type withProperties:nil];
            mark.color = NSColor.blackColor;
            [[live pageAtIndex:0] addAnnotation:mark];
            check(TSContentWidthDrawingDiverged(live) && !TSContentWidthIsComplete(live, kPDFDisplayBoxCropBox),
                  [NSString stringWithFormat:@"adding %@ in memory leaves the clone", kind]);
            check(!TSContentWidthScheduleFast(liveView, nil),
                  [NSString stringWithFormat:@"%@ added in memory is not measured from the clone", kind]);
        }
        PDFDocument *removedLink = cloneAt(root, @"live-remove", pdfAnnotated(annotations[@"link"], nil), keep);
        ProbeView *removedLinkView = [ProbeView new];
        removedLinkView.displayBox = kPDFDisplayBoxCropBox;
        removedLinkView.document = removedLink;
        check(finish(removedLinkView) == TSContentWidthResultReady,
              @"a borderless link can be measured before it is removed");
        PDFAnnotation *link = [removedLink pageAtIndex:0].annotations.firstObject;
        check(link != nil, @"the borderless link is on the page");
        [[removedLink pageAtIndex:0] removeAnnotation:link];
        check(TSContentWidthDrawingDiverged(removedLink) && !TSContentWidthIsComplete(removedLink, kPDFDisplayBoxCropBox) &&
              !TSContentWidthScheduleFast(removedLinkView, nil),
              @"removing an annotation in memory leaves the clone");

        NSData *twoPages = pdfPages(@[
            @{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @"0 g\n10 20 30 40 re f"},
            @{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @"0 g\n120 15 60 20 re f"},
        ]);
        PDFDocument *reordered = cloneAt(root, @"reordered", twoPages, keep);
        ProbeView *reorderView = [ProbeView new];
        reorderView.displayBox = kPDFDisplayBoxCropBox;
        reorderView.document = reordered;
        TSContentWidthWatch(reorderView);
        __block TSContentWidthResult reorderResult = (TSContentWidthResult)-1;
        check(TSContentWidthScheduleFast(reorderView, ^(TSContentWidthResult result) { reorderResult = result; }),
              @"a measurement of the old page order can start");
        [reordered exchangePageAtIndex:0 withPageAtIndex:1];
        check(TSContentWidthDrawingDiverged(reordered), @"reordering pages leaves the clone");
        for (int i = 0; i < 300 && reorderResult < 0; i++)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        check(reorderResult == TSContentWidthResultRetry && !TSContentWidthIsComplete(reordered, kPDFDisplayBoxCropBox),
              @"a reorder writes nothing from the old page order");
        known = NO;
        NSRect moved = TSContentWidthRawInk(reordered, kPDFDisplayBoxCropBox, [reordered pageAtIndex:0], &known);
        check(!known || !sameRect(moved, NSMakeRect(10, 20, 30, 40)),
              @"the first page does not keep the ink of the page that left it");
        check(!TSContentWidthScheduleFast(reorderView, nil), @"a reordered document stays on PDFKit");
        PDFDocument *inserted = cloneAt(root, @"inserted", plainPage, keep);
        [inserted insertPage:[[PDFPage alloc] init] atIndex:0];
        ProbeView *insertedView = [ProbeView new];
        insertedView.document = inserted;
        check(TSContentWidthDrawingDiverged(inserted) && !TSContentWidthScheduleFast(insertedView, nil),
              @"inserting a page leaves the clone");
        PDFDocument *removed = cloneAt(root, @"removed", twoPages, keep);
        [removed removePageAtIndex:0];
        check(TSContentWidthDrawingDiverged(removed), @"deleting a page leaves the clone");
        NSData *rotatedFile = pdfPages(@[@{@"media": @"[0 0 180 240]", @"rotate": @90, @"stream": @"0 g\n12 18 25 36 re f"}]);
        PDFDocument *fileRotate = cloneAt(root, @"file-rotate", rotatedFile, keep);
        check(!TSContentWidthDrawingDiverged(fileRotate) &&
              TSContentWidthPrepareFast(fileRotate, kPDFDisplayBoxCropBox, 1) == TSContentWidthScanAllow,
              @"a file /Rotate stays eligible for the background measurement");

        PDFDocument *dense = cloneAt(root, @"dense", manyLinks(12000), keep);
        NSDate *denseStart = [NSDate date];
        TSContentWidthScan denseScan = TSContentWidthPrepareFast(dense, kPDFDisplayBoxCropBox, 0.001);
        NSTimeInterval denseElapsed = -denseStart.timeIntervalSinceNow;
        check(denseScan == TSContentWidthScanAllow && denseElapsed < 0.05,
              [NSString stringWithFormat:@"thousands of links do not occupy the main thread (%.3f s)", denseElapsed]);
        ProbeView *denseView = [ProbeView new];
        denseView.displayBox = kPDFDisplayBoxCropBox;
        denseView.document = dense;
        __block TSContentWidthResult denseResult = (TSContentWidthResult)-1;
        check(TSContentWidthScheduleFast(denseView, ^(TSContentWidthResult next) { denseResult = next; }),
              @"a page of links can start a background measurement");
        for (int i = 0; i < 300 && denseResult < 0; i++)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        check(denseResult == TSContentWidthResultPDFKit && !TSContentWidthIsComplete(dense, kPDFDisplayBoxCropBox),
              @"the workers still refuse a popup");
        check(TSContentWidthPrepareFast(dense, kPDFDisplayBoxCropBox, 1) == TSContentWidthScanDeny,
              @"the refusal is remembered");

        const NSUInteger prefix = 48000;
        NSData *blanks = manyBlankPages(prefix);
        NSString *blankPath = [root stringByAppendingPathComponent:@"blanks.pdf"];
        [blanks writeToFile:blankPath atomically:YES];
        PDFDocument *longDocument = [[PDFDocument alloc] initWithData:blanks];
        check(longDocument.pageCount == prefix, @"the long document opens");
        for (NSUInteger i = 0; i + 1 < prefix; i++)
            TSContentWidthStoreRaw(longDocument, kPDFDisplayBoxCropBox, [longDocument pageAtIndex:i], NSZeroRect);
        BOOL sliceFailed = NO;
        BOOL firstSlice = TSContentWidthMeasureSlice(longDocument, kPDFDisplayBoxCropBox, 0.008, &sliceFailed);
        check(!sliceFailed && !firstSlice, @"one short slice does not finish a long stored prefix");
        BOOL done = NO;
        for (int i = 0; i < 40 && !done; i++)
            done = TSContentWidthMeasureSlice(longDocument, kPDFDisplayBoxCropBox, 0.008, &sliceFailed);
        known = NO;
        TSContentWidthRawInk(longDocument, kPDFDisplayBoxCropBox, [longDocument pageAtIndex:prefix - 1], &known);
        check(!sliceFailed && done && known, @"later short slices reach the page that was not measured");

        // No annotations: the main thread must not open every page before the workers start.
        PDFDocument *quiet = cloneAt(root, @"quiet", manyBlankPages(2000), keep);
        NSDate *quietStart = [NSDate date];
        TSContentWidthScan quietScan = TSContentWidthPrepareFast(quiet, kPDFDisplayBoxCropBox, 0.008);
        NSTimeInterval quietElapsed = -quietStart.timeIntervalSinceNow;
        check(quietScan == TSContentWidthScanAllow && quietElapsed < 0.05,
              [NSString stringWithFormat:@"a long document does not open its pages on the main thread (%.3f s)", quietElapsed]);

        // A page inserted during the draw advances the generation. The ink of that draw stays out. The
        // document is one a Preview shows, whose pages and structure say when they change.
        PDFDocument *edited = [[TSLivePDFDocument alloc] initWithData:pdfPages(@[
            @{@"media": @"[0 0 200 100]", @"rotate": @0, @"stream": @""},
        ])];
        check(edited.pageCount == 1, @"the page that will change during the draw opens");
        Method draw = class_getInstanceMethod(PDFPage.class, @selector(drawWithBox:toContext:));
        Method hooked = class_getInstanceMethod(PDFPage.class, @selector(ts_test_drawWithBox:toContext:));
        method_exchangeImplementations(draw, hooked);
        drawDiverges = YES;
        NSInteger generationBefore = TSContentWidthGeneration(edited);
        sliceFailed = NO;
        BOOL editedSlice = TSContentWidthMeasureSlice(edited, kPDFDisplayBoxCropBox, 5, &sliceFailed);
        method_exchangeImplementations(draw, hooked);
        known = NO;
        TSContentWidthRawInk(edited, kPDFDisplayBoxCropBox, [edited pageAtIndex:0], &known);
        check(!editedSlice && !sliceFailed && TSContentWidthGeneration(edited) == generationBefore + 1 && !known,
              @"ink drawn before a generation change is not stored");
        sliceFailed = NO;
        editedSlice = TSContentWidthMeasureSlice(edited, kPDFDisplayBoxCropBox, 5, &sliceFailed);
        known = NO;
        NSRect editedInk = TSContentWidthRawInk(edited, kPDFDisplayBoxCropBox, [edited pageAtIndex:0], &known);
        check(!sliceFailed && editedSlice && known && !NSIsEmptyRect(editedInk),
              [NSString stringWithFormat:@"the retry stores the ink added during the draw %@", rectString(editedInk)]);
        printf("PASS: %lu checks\n", (unsigned long)checks);
        return 0;
    }
}
'''

with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    home = temp / 'home'
    work = temp / 'work'
    home.mkdir()
    work.mkdir()
    source = (root / 'Sources/Preview/TSContentWidth.m').read_text()
    snapshot = (root / 'Sources/Preview/TSExternalPDFSnapshot.m').read_text()
    if args.mutation in SNAPSHOT_MUTATIONS:
        old, new = SNAPSHOT_MUTATIONS[args.mutation]
        snapshot = replace_counted(snapshot, old, new, args.mutation)
    elif args.mutation:
        old, new = MUTATIONS[args.mutation]
        source = replace_counted(source, old, new, args.mutation, 2 if args.mutation == 'crop-includes-outside' else 1)
        if args.mutation == 'encrypted-allowed':
            source = replace_counted(source, 'CGPDFDocumentIsEncrypted(document) || ', '', args.mutation)
    (temp / 'TSContentWidth.m').write_text(source)
    (temp / 'TSExternalPDFSnapshot.m').write_text(snapshot)
    (temp / 'test.m').write_text(program)
    build = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit',
                            '-I', str(root / 'Tests'), *include_args(root), str(temp / 'test.m'), str(temp / 'TSContentWidth.m'),
                            str(temp / 'TSExternalPDFSnapshot.m'), '-I', str(root / 'Sources/Preview'), '-o', str(temp / 'test')], capture_output=True, text=True)
    if build.returncode:
        broken('the probe did not compile: ' + build.stderr[-2000:])
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(work) + '/')
    result = subprocess.run([str(temp / 'test'), str(work)], capture_output=True, text=True, env=env, timeout=300)
    output = result.stdout + result.stderr
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected\n' + output)
        print(f'PASS: detected mutation {args.mutation}: ' + next(line.strip() for line in output.splitlines() if line.lstrip().startswith('FAIL')))
    else:
        print(output.strip())
        sys.exit(result.returncode)
