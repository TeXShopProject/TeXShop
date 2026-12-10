#!/usr/bin/env python3
"""A PDF that does not allow printing still prints, as it is shown, once it is open: with no
password, or with either of its passwords. TSPDFPrintableCopy draws it page by page into a copy
without the restriction (same boxes, rotation, annotations, text and title), and the print of
the copy has the pages' content; a PDF that allows printing, or one still locked, gives no copy.
The Preview's print path takes the copy after the password sheet.
Pass --mutation=NAME (no-copy, copy-always, no-boxes, no-rotation, no-annotations, no-title,
locked-copy, print-path) to show the checks fail without each part.
No window, panel or printer is used: the print saves its job to a file."""
from pathlib import Path
import os, subprocess, sys, tempfile
from source_tree import include_args, source_file
root = Path(__file__).resolve().parents[1]
mutation = next((a.split('=', 1)[1] for a in sys.argv[1:] if a.startswith('--mutation=')), None)

PROBE = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TSPDFPrinting.h"
static int failures;
static void Check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }

// Two pages: the first turned 90 degrees with a smaller CropBox and a TrimBox, both with text;
// the second with a link annotation.
static PDFDocument *Source(void)
{
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGContextRef c = CGPDFContextCreate(consumer, NULL, NULL);
    CGDataConsumerRelease(consumer);
    for (int i = 0; i < 2; i++) {
        CGRect media = CGRectMake(0, 0, 400, 500);
        NSDictionary *info = @{(id)kCGPDFContextMediaBox: [NSData dataWithBytes:&media length:sizeof media]};
        CGPDFContextBeginPage(c, (__bridge CFDictionaryRef)info);
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:NO];
        CGContextSetGrayFillColor(c, 0, 1);
        CGContextFillRect(c, CGRectMake(100, 100, 200, 200));
        [(i ? @"Second page words" : @"First page words") drawAtPoint:NSMakePoint(60, 400) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:20]}];
        CGPDFContextEndPage(c);
    }
    CGPDFContextClose(c); CGContextRelease(c);
    PDFDocument *doc = [[PDFDocument alloc] initWithData:data];
    PDFPage *first = [doc pageAtIndex:0];
    first.rotation = 90;
    [first setBounds:NSMakeRect(20, 30, 360, 440) forBox:kPDFDisplayBoxCropBox];
    [first setBounds:NSMakeRect(40, 50, 320, 400) forBox:kPDFDisplayBoxTrimBox];
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(60, 60, 100, 30) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.URL = [NSURL URLWithString:@"https://example.com"];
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

static NSString *PrintedText(PDFDocument *doc, NSString *output, NSUInteger *pages)
{
    NSPrintInfo *info = [[NSPrintInfo alloc] initWithDictionary:@{}];
    info.paperSize = NSMakeSize(595.276, 841.89);
    info.jobDisposition = NSPrintSaveJob;
    info.dictionary[NSPrintJobSavingURL] = [NSURL fileURLWithPath:output];
    NSPrintOperation *operation = TSPDFPrintOperation(doc, info, nil);
    if (!operation) { *pages = 0; return @""; }
    operation.showsPrintPanel = NO; operation.showsProgressPanel = NO;
    TSPDFPrintRun(operation);
    PDFDocument *printed = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:output]];
    *pages = printed.pageCount;
    return printed.string ?: @"";
}

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    NSString *dir = @(argv[1]);
    PDFDocument *source = Source();
    struct { NSString *name, *user, *owner; BOOL print; NSString *password; BOOL restricted; } cases[] = {
        {@"open-password-no-print.pdf", @"user", @"owner", NO, @"user", YES},
        {@"open-password-no-print-owner.pdf", @"user", @"owner", NO, @"owner", NO},
        {@"no-open-password-no-print.pdf", nil, @"owner", NO, nil, YES},
        {@"open-password-print.pdf", @"user", @"owner", YES, @"user", NO},
        {@"plain.pdf", nil, nil, YES, nil, NO},
    };
    for (size_t k = 0; k < sizeof cases / sizeof cases[0]; k++) {
        NSString *path = Write(source, dir, cases[k].name, cases[k].user, cases[k].owner, cases[k].print);
        PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
        NSString *n = cases[k].name;
        if (doc.isLocked) {
            Check(TSPDFPrintableCopy(doc) == nil, [NSString stringWithFormat:@"%@: no copy while locked", n]);
            [doc unlockWithPassword:cases[k].password];
        }
        Check(!doc.isLocked && doc.allowsPrinting == !cases[k].restricted,
              [NSString stringWithFormat:@"%@: fixture: open, printing %@", n, cases[k].restricted ? @"not allowed" : @"allowed"]);
        PDFDocument *copy = TSPDFPrintableCopy(doc);
        if (!cases[k].restricted) {
            Check(copy == nil, [NSString stringWithFormat:@"%@: printing allowed: printed as it is, no copy", n]);
            continue;
        }
        Check(copy != nil, [NSString stringWithFormat:@"%@: a copy to print", n]);
        if (!copy) continue;
        Check(!copy.isEncrypted && copy.allowsPrinting, [NSString stringWithFormat:@"%@: the copy allows printing", n]);
        Check(copy.pageCount == 2, [NSString stringWithFormat:@"%@: the copy has every page", n]);
        PDFPage *a = [copy pageAtIndex:0], *b = [copy pageAtIndex:1];
        Check(a.rotation == 90, [NSString stringWithFormat:@"%@: the first page stays turned 90 degrees (%ld)", n, (long)a.rotation]);
        Check(NSEqualRects([a boundsForBox:kPDFDisplayBoxCropBox], NSMakeRect(20, 30, 360, 440))
              && NSEqualRects([a boundsForBox:kPDFDisplayBoxTrimBox], NSMakeRect(40, 50, 320, 400))
              && NSEqualRects([a boundsForBox:kPDFDisplayBoxMediaBox], NSMakeRect(0, 0, 400, 500)),
              [NSString stringWithFormat:@"%@: the boxes stay (crop %@)", n, NSStringFromRect([a boundsForBox:kPDFDisplayBoxCropBox])]);
        Check(b.annotations.count == 1 && [[(PDFAnnotation *)b.annotations.firstObject URL].absoluteString isEqual:@"https://example.com"],
              [NSString stringWithFormat:@"%@: the link annotation stays", n]);
        Check([copy.documentAttributes[PDFDocumentTitleAttribute] isEqual:@"Restricted sample"], [NSString stringWithFormat:@"%@: the title stays", n]);
        Check([a.string containsString:@"First page words"] && [b.string containsString:@"Second page words"], [NSString stringWithFormat:@"%@: the text stays", n]);
        NSUInteger pages = 0;
        NSString *printed = PrintedText(copy, [dir stringByAppendingPathComponent:[@"printed-" stringByAppendingString:n]], &pages);
        Check(pages == 2 && [printed containsString:@"First page words"] && [printed containsString:@"Second page words"],
              [NSString stringWithFormat:@"%@: the print has both pages with their content (%lu pages)", n, (unsigned long)pages]);
        NSUInteger refused = 0;
        PrintedText(doc, [dir stringByAppendingPathComponent:[@"refused-" stringByAppendingString:n]], &refused);
        Check(refused == 0, [NSString stringWithFormat:@"%@: fixture: PDFKit does not print the PDF itself", n]);
    }
    return failures ? 1 : 0;
}}
'''

MUTATIONS = {
    'no-copy': ('TSPDFPrinting.m', 'if (document.isLocked || document.allowsPrinting || document.pageCount == 0)', 'if (1)'),
    'copy-always': ('TSPDFPrinting.m', 'if (document.isLocked || document.allowsPrinting || document.pageCount == 0)', 'if (document.isLocked || document.pageCount == 0)'),
    'locked-copy': ('TSPDFPrinting.m', 'if (document.isLocked || document.allowsPrinting || document.pageCount == 0)', 'if (document.allowsPrinting || document.pageCount == 0)'),
    'no-boxes': ('TSPDFPrinting.m', '            [to setBounds:[from boundsForBox:box] forBox:box];', '            ;'),
    'no-rotation': ('TSPDFPrinting.m', '        to.rotation = from.rotation;', ''),
    'no-annotations': ('TSPDFPrinting.m', '            [to addAnnotation:[annotation copy]];', '            ;'),
    'no-title': ('TSPDFPrinting.m', '        copy.documentAttributes = document.documentAttributes;', '        ;'),
    'print-path': ('TSDocument.m', 'PDFDocument *printable = TSPDFPrintableCopy(printDocument);', 'PDFDocument *printable = nil;'),
}

def check_print_path(text):
    """The Preview's print: the password sheet first, then the copy, then PDFKit's operation."""
    unlock = text.find('![self unlockPrintDocument:printDocument showingPrintPanel:flag]')
    copy = text.find('PDFDocument *printable = TSPDFPrintableCopy(printDocument);')
    operation = text.find('printOperation = printDocument ? TSPDFPrintOperation(printDocument')
    body = text[copy:operation] if copy >= 0 else ''
    ok = 0 <= unlock < copy < operation and 'printDocument = printable;' in body and 'aRep = printableRep;' in body
    between = text[unlock:operation] if unlock >= 0 else ''
    ok = ok and 'NSBeep()' not in between and '!printDocument.allowsPrinting' not in between
    print('%s: the print takes the copy after the password sheet, and never refuses a PDF that does not allow printing' % ('ok' if ok else 'FAIL'))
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
    result = subprocess.run([str(t/'probe'), str(t/'out')], env=env, text=True, capture_output=True)
    lines = result.stdout.splitlines()
    path_ok = check_print_path(texts['TSDocument.m'])
    print('%d checks passed' % (sum(l.startswith('ok:') for l in lines) + path_ok))
    print(''.join(l + '\n' for l in lines if not l.startswith('ok:')), end='')
    if result.returncode or not path_ok or not any(l.startswith('ok:') for l in lines):
        if result.returncode and not lines: print(result.stderr[-2000:])
        raise SystemExit(1)
