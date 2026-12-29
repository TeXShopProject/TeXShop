#!/usr/bin/env python3
"""A PDF that does not allow printing still prints, as it is shown, once it is open: with no
password, or with either of its passwords. TSPDFPrintableDocument draws it page by page into a copy
without the restriction (same boxes, rotation, annotations, text and title), whose
print is pixel for pixel the print of the same PDF opened with its owner password, also once the
PDF opened is gone. A PDF that allows printing prints itself; one still locked, or a copy that
cannot be made, prints nothing. The Preview's print path takes the copy after the password sheet
and never falls back to another way of printing for such a PDF.
Pass --mutation=NAME (no-copy, copy-always, locked-copy, no-boxes, no-rotation, no-annotations,
source-gone, no-title, incomplete, print-path, fallback, no-refusal) to show the checks fail
without each part.
No window, panel or printer is used: the print saves its job to a file."""
from pathlib import Path
import os, subprocess, sys, tempfile
from no_printer import run_without_printer
from source_tree import include_args, source_file
root = Path(__file__).resolve().parents[1]
mutation = next((a.split('=', 1)[1] for a in sys.argv[1:] if a.startswith('--mutation=')), None)

PROBE = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TSPDFPrinting.h"
static int failures;
static void Check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }

// Two pages with their MediaBox away from the origin and text: the first turned 90 degrees with a
// smaller CropBox (and drawing outside it) and a TrimBox, a stamp, a stamp across the CropBox's
// edge, a hidden stamp, a highlight over the drawing, a link with a red border and a checked check
// box.
static PDFDocument *Source(void)
{
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGContextRef c = CGPDFContextCreate(consumer, NULL, NULL);
    CGDataConsumerRelease(consumer);
    for (int i = 0; i < 2; i++) {
        CGRect media = CGRectMake(10, 12, 400, 500);
        NSDictionary *info = @{(id)kCGPDFContextMediaBox: [NSData dataWithBytes:&media length:sizeof media]};
        CGPDFContextBeginPage(c, (__bridge CFDictionaryRef)info);
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:NO];
        CGContextSetGrayFillColor(c, 0, 1);
        CGContextFillRect(c, CGRectMake(60, 80, 70, 150));
        CGContextFillRect(c, CGRectMake(12, 14, 6, 300)); // between the MediaBox and the CropBox
        [(i ? @"Second page words" : @"First page words") drawAtPoint:NSMakePoint(60, 420) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:20]}];
        CGPDFContextEndPage(c);
    }
    CGPDFContextClose(c); CGContextRelease(c);
    PDFDocument *doc = [[PDFDocument alloc] initWithData:data];
    PDFPage *first = [doc pageAtIndex:0];
    first.rotation = 90;
    [first setBounds:NSMakeRect(20, 30, 380, 470) forBox:kPDFDisplayBoxCropBox];
    [first setBounds:NSMakeRect(40, 50, 320, 400) forBox:kPDFDisplayBoxTrimBox];
    PDFAnnotation *stamp = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(200, 300, 150, 70) forType:PDFAnnotationSubtypeStamp withProperties:nil];
    stamp.stampName = @"Approved";
    [first addAnnotation:stamp];
    PDFAnnotation *box = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(220, 120, 50, 50) forType:PDFAnnotationSubtypeWidget withProperties:nil];
    box.widgetFieldType = PDFAnnotationWidgetSubtypeButton;
    box.widgetControlType = kPDFWidgetCheckBoxControl;
    box.fieldName = @"agreed";
    box.backgroundColor = NSColor.cyanColor;
    box.buttonWidgetState = NSControlStateValueOn;
    [first addAnnotation:box];
    PDFAnnotation *across = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(0, 250, 120, 60) forType:PDFAnnotationSubtypeStamp withProperties:nil];
    across.stampName = @"Draft";
    [first addAnnotation:across];
    PDFAnnotation *hidden = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(250, 400, 120, 60) forType:PDFAnnotationSubtypeStamp withProperties:nil];
    hidden.stampName = @"Final";
    [hidden setValue:@6 forAnnotationKey:PDFAnnotationKeyFlags]; // Print and Hidden: neither shown nor printed
    [first addAnnotation:hidden];
    PDFAnnotation *highlight = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(50, 150, 120, 40) forType:PDFAnnotationSubtypeHighlight withProperties:nil];
    highlight.color = NSColor.yellowColor;
    highlight.quadrilateralPoints = @[[NSValue valueWithPoint:NSMakePoint(0, 40)], [NSValue valueWithPoint:NSMakePoint(120, 40)], [NSValue valueWithPoint:NSMakePoint(0, 0)], [NSValue valueWithPoint:NSMakePoint(120, 0)]];
    [first addAnnotation:highlight];
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(60, 410, 200, 30) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.URL = [NSURL URLWithString:@"https://example.com"];
    link.color = NSColor.redColor;
    PDFBorder *border = [PDFBorder new]; border.lineWidth = 2; link.border = border;
    [[doc pageAtIndex:1] addAnnotation:link];
    doc.documentAttributes = @{PDFDocumentTitleAttribute: @"Restricted sample"};
    return doc;
}

static NSString *Write(PDFDocument *doc, NSString *dir, NSString *name, NSString *user, NSString *owner, BOOL print)
{
    NSString *path = [dir stringByAppendingPathComponent:name];
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    if (owner) {
        options[PDFDocumentOwnerPasswordOption] = owner;
        options[PDFDocumentUserPasswordOption] = user ?: @"";
        PDFAccessPermissions all = PDFAllowsLowQualityPrinting | PDFAllowsHighQualityPrinting | PDFAllowsDocumentChanges
            | PDFAllowsDocumentAssembly | PDFAllowsContentCopying | PDFAllowsContentAccessibility | PDFAllowsCommenting | PDFAllowsFormFieldEntry;
        options[PDFDocumentAccessPermissionsOption] = @(print ? all : all & ~(PDFAllowsLowQualityPrinting | PDFAllowsHighQualityPrinting));
    }
    [doc writeToFile:path withOptions:options];
    return path;
}

// Prints to a file, as the Preview's print does; the number of pages printed.
static NSUInteger PrintTo(PDFDocument *doc, NSString *output)
{
    NSPrintInfo *info = [[NSPrintInfo alloc] initWithDictionary:@{}];
    info.paperSize = NSMakeSize(595.276, 841.89);
    info.jobDisposition = NSPrintSaveJob;
    info.dictionary[NSPrintJobSavingURL] = [NSURL fileURLWithPath:output];
    NSPrintOperation *operation = TSPDFPrintOperation(doc, info, nil);
    if (!operation) return 0;
    operation.showsPrintPanel = NO; operation.showsProgressPanel = NO;
    TSPDFPrintRun(operation);
    return [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:output]].pageCount;
}

// The printed pages as gray images at 72 dpi.
static NSArray<NSData *> *Pixels(NSString *path)
{
    NSMutableArray *pages = [NSMutableArray array];
    CGPDFDocumentRef d = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path]);
    for (size_t i = 1; d && i <= CGPDFDocumentGetNumberOfPages(d); i++) {
        CGPDFPageRef page = CGPDFDocumentGetPage(d, i);
        CGRect box = CGPDFPageGetBoxRect(page, kCGPDFMediaBox);
        size_t w = (size_t)box.size.width, h = (size_t)box.size.height;
        NSMutableData *bytes = [NSMutableData dataWithLength:w * h];
        CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
        CGContextRef c = CGBitmapContextCreate(bytes.mutableBytes, w, h, 8, w, gray, (CGBitmapInfo)kCGImageAlphaNone);
        CGColorSpaceRelease(gray);
        CGContextSetGrayFillColor(c, 1, 1); CGContextFillRect(c, CGRectMake(0, 0, w, h));
        CGContextTranslateCTM(c, -box.origin.x, -box.origin.y);
        CGContextDrawPDFPage(c, page);
        CGContextRelease(c);
        [pages addObject:bytes];
    }
    if (d) CGPDFDocumentRelease(d);
    return pages;
}

static NSUInteger Differing(NSArray<NSData *> *a, NSArray<NSData *> *b)
{
    if (a.count != b.count) return NSNotFound;
    NSUInteger n = 0;
    for (NSUInteger p = 0; p < a.count; p++) {
        if (a[p].length != b[p].length) return NSNotFound;
        const unsigned char *x = a[p].bytes, *y = b[p].bytes;
        for (NSUInteger i = 0; i < a[p].length; i++) if (abs(x[i] - y[i]) > 40) n++;
    }
    return n;
}

static NSUInteger Dark(NSArray<NSData *> *pages)
{
    NSUInteger n = 0;
    for (NSData *page in pages) { const unsigned char *x = page.bytes; for (NSUInteger i = 0; i < page.length; i++) if (x[i] < 200) n++; }
    return n;
}

// A PDF that does not allow printing, with a page that has nothing to draw.
@interface NoPrintPDF : PDFDocument
@end
@implementation NoPrintPDF
- (BOOL)allowsPrinting { return NO; }
@end
// A PDF that reports itself locked though its pages can be read.
@interface StillLockedPDF : NoPrintPDF
@end
@implementation StillLockedPDF
- (BOOL)isLocked { return YES; }
@end

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    NSString *dir = @(argv[1]);
    PDFDocument *source = Source();
    // The control: the PDF opened with its owner password, which allows printing, printed itself.
    NSString *control = Write(source, dir, @"control.pdf", @"user", @"owner", NO);
    NSString *controlPrint = [dir stringByAppendingPathComponent:@"printed-control.pdf"];
    @autoreleasepool {
        PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:control]];
        [doc unlockWithPassword:@"owner"];
        Check(doc.allowsPrinting && TSPDFPrintableDocument(doc) == doc, @"owner password: the PDF prints itself");
        PrintTo(doc, controlPrint);
    }
    NSArray *controlPixels = Pixels(controlPrint);
    Check(controlPixels.count == 2 && Dark(controlPixels) > 1000, @"fixture: the control prints both pages");
    struct { NSString *name, *user, *owner; BOOL print; NSString *password; BOOL restricted; } cases[] = {
        {@"open-password-no-print.pdf", @"user", @"owner", NO, @"user", YES},
        {@"no-open-password-no-print.pdf", nil, @"owner", NO, nil, YES},
        {@"open-password-print.pdf", @"user", @"owner", YES, @"user", NO},
        {@"plain.pdf", nil, nil, YES, nil, NO},
    };
    for (size_t k = 0; k < sizeof cases / sizeof cases[0]; k++) {
        NSString *path = Write(source, dir, cases[k].name, cases[k].user, cases[k].owner, cases[k].print);
        NSString *n = cases[k].name;
        NSString *printedPath = [dir stringByAppendingPathComponent:[@"printed-" stringByAppendingString:n]];
        NSUInteger pages = 0, refused = 1;
        PDFDocument *toPrint = nil;
        @autoreleasepool {
            PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
            if (doc.isLocked) {
                Check(TSPDFPrintableDocument(doc) == nil, [NSString stringWithFormat:@"%@: nothing to print while locked", n]);
                [doc unlockWithPassword:cases[k].password];
            }
            Check(!doc.isLocked && doc.allowsPrinting == !cases[k].restricted,
                  [NSString stringWithFormat:@"%@: fixture: open, printing %@", n, cases[k].restricted ? @"not allowed" : @"allowed"]);
            PDFDocument *printable = TSPDFPrintableDocument(doc);
            if (!cases[k].restricted) {
                Check(printable == doc, [NSString stringWithFormat:@"%@: printing allowed: the PDF prints itself", n]);
            } else {
                Check(printable != nil && printable != doc, [NSString stringWithFormat:@"%@: a copy to print", n]);
                if (!printable) continue;
                refused = PrintTo(doc, [dir stringByAppendingPathComponent:[@"refused-" stringByAppendingString:n]]);
                Check(!printable.isEncrypted && printable.allowsPrinting, [NSString stringWithFormat:@"%@: the copy allows printing", n]);
                Check(printable.pageCount == 2, [NSString stringWithFormat:@"%@: the copy has every page", n]);
                PDFPage *a = [printable pageAtIndex:0], *b = [printable pageAtIndex:1];
                Check(a.rotation == 90, [NSString stringWithFormat:@"%@: the first page stays turned 90 degrees (%ld)", n, (long)a.rotation]);
                Check(NSEqualRects([a boundsForBox:kPDFDisplayBoxCropBox], NSMakeRect(20, 30, 380, 470))
                      && NSEqualRects([a boundsForBox:kPDFDisplayBoxTrimBox], NSMakeRect(40, 50, 320, 400))
                      && NSEqualRects([a boundsForBox:kPDFDisplayBoxMediaBox], NSMakeRect(10, 12, 400, 500)),
                      [NSString stringWithFormat:@"%@: the boxes stay (crop %@)", n, NSStringFromRect([a boundsForBox:kPDFDisplayBoxCropBox])]);
                NSUInteger a0 = [doc pageAtIndex:0].annotations.count, b0 = [doc pageAtIndex:1].annotations.count;
                Check(a0 >= 5 && b0 == 1 && a.annotations.count == a0 && b.annotations.count == b0,
                      [NSString stringWithFormat:@"%@: the annotations stay annotations (%lu of %lu, %lu of %lu)", n, (unsigned long)a.annotations.count, (unsigned long)a0, (unsigned long)b.annotations.count, (unsigned long)b0]);
                Check([printable.documentAttributes[PDFDocumentTitleAttribute] isEqual:@"Restricted sample"], [NSString stringWithFormat:@"%@: the title stays", n]);
                Check([a.string containsString:@"First page words"] && [b.string containsString:@"Second page words"], [NSString stringWithFormat:@"%@: the text stays", n]);
            }
            toPrint = printable;
        }
        // The PDF opened is gone before the copy prints.
        pages = toPrint ? PrintTo(toPrint, printedPath) : 0;
        if (cases[k].restricted)
            Check(refused == 0, [NSString stringWithFormat:@"%@: fixture: PDFKit does not print the PDF itself", n]);
        NSArray *printed = Pixels(printedPath);
        NSUInteger differing = Differing(printed, controlPixels);
        Check(pages == 2 && differing == 0,
              [NSString stringWithFormat:@"%@: the print is the control's, page for page and pixel for pixel, also with the PDF opened gone (%lu pages, %ld pixels differ)", n, (unsigned long)pages, (long)differing]);
    }
    NoPrintPDF *blank = [NoPrintPDF new];
    [blank insertPage:[PDFPage new] atIndex:0];
    Check(TSPDFPrintableDocument(blank) == nil, @"a page the copy cannot draw: nothing to print");
    // Preview › Page Box › MediaBox: the copy's CropBox set to its MediaBox, as for the PDF itself,
    // prints as the control does, also the drawing between the MediaBox and the CropBox, and once
    // the PDF opened is gone.
    NSString *mediaControl = [dir stringByAppendingPathComponent:@"printed-media-control.pdf"], *mediaCopy = [dir stringByAppendingPathComponent:@"printed-media-copy.pdf"];
    @autoreleasepool {
        PDFDocument *owner = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:control]];
        [owner unlockWithPassword:@"owner"];
        PDFDocument *user = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:control]];
        [user unlockWithPassword:@"user"];
        PDFDocument *copy = TSPDFPrintableDocument(user);
        for (PDFDocument *d in @[owner, copy ?: owner])
            for (NSInteger i = 0; i < d.pageCount; i++)
                [[d pageAtIndex:i] setBounds:[[d pageAtIndex:i] boundsForBox:kPDFDisplayBoxMediaBox] forBox:kPDFDisplayBoxCropBox];
        PrintTo(owner, mediaControl);
        user = nil;
        if (copy) PrintTo(copy, mediaCopy);
    }
    NSUInteger mediaDiffering = Differing(Pixels(mediaCopy), Pixels(mediaControl));
    Check(Pixels(mediaControl).count == 2 && mediaDiffering == 0, [NSString stringWithFormat:@"MediaBox: the copy prints as the control does (%ld pixels differ)", (long)mediaDiffering]);
    StillLockedPDF *locked = [[StillLockedPDF alloc] initWithData:source.dataRepresentation];
    Check(locked.pageCount == 2 && TSPDFPrintableDocument(locked) == nil, @"a PDF still locked: nothing to print, even with pages to read");
    return failures ? 1 : 0;
}}
'''

MUTATIONS = {
    'no-copy': ('TSPDFPrinting.m', '    if (document.allowsPrinting)\n        return document;\n', '    return document;\n'),
    'copy-always': ('TSPDFPrinting.m', '    if (document.allowsPrinting)\n        return document;\n', ''),
    'locked-copy': ('TSPDFPrinting.m', 'if (document.isLocked || document.pageCount == 0)', 'if (document.pageCount == 0)'),
    'no-boxes': ('TSPDFPrinting.m', '            [to setBounds:[from boundsForBox:box] forBox:box];', '            ;'),
    'no-rotation': ('TSPDFPrinting.m', '        to.rotation = from.rotation;', ''),
    'no-annotations': ('TSPDFPrinting.m', '            [to addAnnotation:[annotation copy]];', '            ;'),
    'source-gone': ('TSPDFPrinting.m', '    objc_setAssociatedObject(copy, &TSPDFPrintableSourceKey, document, OBJC_ASSOCIATION_RETAIN_NONATOMIC);', ''),
    'no-title': ('TSPDFPrinting.m', '        copy.documentAttributes = document.documentAttributes;', '        ;'),
    'incomplete': ('TSPDFPrinting.m', '        if (!pageRef) {\n            complete = NO;\n            break;\n        }', ''),
    'print-path': ('TSDocument.m', 'PDFDocument *printable = TSPDFPrintableDocument(printDocument);', 'PDFDocument *printable = printDocument;'),
    'fallback': ('TSDocument.m', 'if (printOperation == nil && (wasLocked || restricted))', 'if (printOperation == nil && wasLocked)'),
    'no-refusal': ('TSDocument.m', '                if (!printable) {\n                    NSBeep();\n                    return;\n                }\n', ''),
}

def check_print_path(text):
    """The Preview's print: the password sheet first, then the copy, then PDFKit's operation; no
    print of such a PDF without the copy, and no fall back to the print view for it."""
    unlock = text.find('![self unlockPrintDocument:printDocument showingPrintPanel:flag]')
    copy = text.find('PDFDocument *printable = TSPDFPrintableDocument(printDocument);')
    operation = text.find('printOperation = printDocument ? TSPDFPrintOperation(printDocument')
    view = text.find('printView = [[TSPrintView alloc] initWithImageRep: aRep];')
    body = text[copy:operation] if copy >= 0 else ''
    ok = 0 <= unlock < copy < operation < view and 'BOOL restricted = printDocument && !printDocument.allowsPrinting;' in text[unlock:copy]
    ok = ok and 'if (wasLocked || restricted) {' in text[unlock:copy] and 'printDocument = printable;' in body
    ok = ok and 'if (!printable) {\n                    NSBeep();\n                    return;' in body
    ok = ok and 'if (printOperation == nil && (wasLocked || restricted))\n                return;' in text[operation:view]
    print('%s: the print takes the copy after the password sheet, prints nothing without it, and never falls back to the print view for such a PDF' % ('ok' if ok else 'FAIL'))
    return ok

with tempfile.TemporaryDirectory(prefix='texshop-pdf-print-restricted-') as td:
    t = Path(td); (t/'home/Library').mkdir(parents=True); (t/'tmp').mkdir(); (t/'out').mkdir(); (t/'src').mkdir()
    printing = source_file(root, 'TSPDFPrinting.m'); document = source_file(root, 'TSDocument.m')
    texts = {'TSPDFPrinting.m': printing.read_text(), 'TSDocument.m': document.read_text()}
    if mutation:
        name, old, new = MUTATIONS[mutation]
        assert texts[name].count(old) == 1, mutation
        texts[name] = texts[name].replace(old, new)
    (t/'src/TSPDFPrinting.m').write_text(texts['TSPDFPrinting.m'])
    (t/'probe.m').write_text(PROBE)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'PDFKit', *include_args(root),
                    str(t/'probe.m'), str(t/'src/TSPDFPrinting.m'), '-o', str(t/'probe')], check=True)
    env = dict(os.environ, HOME=str(t/'home'), TMPDIR=str(t/'tmp') + '/', CFFIXED_USER_HOME=str(t/'home'))
    result = run_without_printer([str(t/'probe'), str(t/'out')], env=env, text=True, capture_output=True)
    lines = result.stdout.splitlines()
    if os.environ.get('KEEP_PRINTS'):
        import shutil; shutil.copytree(t/'out', os.environ['KEEP_PRINTS'], dirs_exist_ok=True)
    path_ok = check_print_path(texts['TSDocument.m'])
    print('%d checks passed' % (sum(l.startswith('ok:') for l in lines) + path_ok))
    print(''.join(l + '\n' for l in lines if not l.startswith('ok:')), end='')
    if result.returncode or not path_ok or not any(l.startswith('ok:') for l in lines):
        if result.returncode and not lines: print(result.stderr[-2000:])
        raise SystemExit(1)
