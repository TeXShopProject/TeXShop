#!/usr/bin/env python3
"""The annotations of a PDF as a list (Issue #123): TSAnnotationList.m, with nothing on screen.

A PDF with text is given annotations, written and read again, and the checks are: what is listed (links and the
popups of notes are not), page order (from the top down, also on a turned page), newest first and by author with
the unknown ones last and ties in page order, the words under a highlight without those of the lines next to it,
the title of each row, and the search over titles and authors.

--mutation NAME breaks a production line, and the checks must fail.
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
code = source_file(root, 'TSAnnotationList.m').read_text(encoding='utf-8')
MUTATIONS = {
    'popups-listed': (', @"Popup"] containsObject', '] containsObject'),
    'bottom-up': ('TSCompareNumbers(NSMaxY(b.shownBounds), NSMaxY(a.shownBounds))', 'TSCompareNumbers(NSMaxY(a.shownBounds), NSMaxY(b.shownBounds))'),
    'page-not-turned': ('CGRectApplyAffineTransform(NSRectToCGRect(annotation.bounds),', 'CGRectApplyAffineTransform(NSRectToCGRect(annotation.bounds), YES ? CGAffineTransformIdentity :'),
    'oldest-first': ('[dateB compare:dateA]', '[dateA compare:dateB]'),
    'unknown-date-first': ('return dateA != nil ? NSOrderedAscending : NSOrderedDescending;', 'return dateA != nil ? NSOrderedDescending : NSOrderedAscending;'),
    'unknown-author-first': ('return authorA != nil ? NSOrderedAscending : NSOrderedDescending;', 'return authorA != nil ? NSOrderedDescending : NSOrderedAscending;'),
    'whole-height': ('NSInsetRect(rect, 0, NSHeight(rect) * 0.35)', 'NSInsetRect(rect, 0, -NSHeight(rect))'),
    'author-not-searched': ('return [author localizedStandardContainsString:words];', 'return NO;'),
}
mutation = sys.argv[sys.argv.index('--mutation') + 1] if '--mutation' in sys.argv else None
if mutation:
    code = replace_counted(code, *MUTATIONS[mutation], mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TSAnnotationList.h"
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static NSString *Titles(NSArray<TSAnnotationListItem *> *items) { return [[items valueForKey:@"title"] componentsJoinedByString:@"|"]; }
static void Same(NSArray<TSAnnotationListItem *> *items, NSString *expected, NSString *what)
{ Check([Titles(items) isEqualToString:expected], [NSString stringWithFormat:@"%@: %@", what, Titles(items)]); }

static PDFDocument *MakePDF(void)
{
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGContextRef pdf = CGPDFContextCreate(consumer, NULL, NULL);
    for (int page = 0; page < 3; page++) {
        CGRect box = CGRectMake(0, 0, 600, 800);
        CGContextBeginPage(pdf, &box);
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:pdf flipped:NO];
        for (int line = 0; line < 3; line++)
            [[NSString stringWithFormat:@"alpha%d beta%d", line, line] drawAtPoint:NSMakePoint(100, 600 - 14 * line)
                withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12]}];
        [NSGraphicsContext restoreGraphicsState];
        CGContextEndPage(pdf);
    }
    CGPDFContextClose(pdf); CGContextRelease(pdf); CGDataConsumerRelease(consumer);
    return [[PDFDocument alloc] initWithData:data];
}

static PDFAnnotation *Add(PDFPage *page, PDFAnnotationSubtype type, NSRect bounds, NSString *text, NSString *author, NSTimeInterval date)
{
    PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:bounds forType:type withProperties:nil];
    a.contents = text; a.userName = author;
    a.modificationDate = date > 0 ? [NSDate dateWithTimeIntervalSinceReferenceDate:date] : nil;
    a.color = NSColor.orangeColor;
    [page addAnnotation:a];
    return a;
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    Check(TSAnnotationListItems(nil).count == 0, @"no PDF, no items");
    PDFDocument *document = MakePDF();
    Check(TSAnnotationListItems(document).count == 0, @"a PDF without annotations has no items");
    PDFPage *first = [document pageAtIndex:0], *second = [document pageAtIndex:1], *third = [document pageAtIndex:2];
    // Added from the bottom up, so that the order of the page is not the order they were made in.
    Add(first, PDFAnnotationSubtypeText, NSMakeRect(50, 100, 20, 20), @" low note\n", @"Student", 3000);
    Add(first, PDFAnnotationSubtypeSquare, NSMakeRect(50, 300, 40, 40), nil, nil, 0);
    PDFSelection *word = [document findString:@"beta1" withOptions:0].firstObject;
    Add(first, PDFAnnotationSubtypeHighlight, [word boundsForPage:first], nil, @"Teacher", 1000);
    Add(first, PDFAnnotationSubtypeLink, NSMakeRect(50, 700, 40, 40), @"link", nil, 0);
    // Turned a quarter: the left of the page is at its top.
    second.rotation = 90;
    Add(second, PDFAnnotationSubtypeText, NSMakeRect(400, 700, 20, 20), @"right", @"Teacher", 2000);
    Add(second, PDFAnnotationSubtypeText, NSMakeRect(50, 100, 20, 20), @"left", @"student B", 3000);
    Add(third, PDFAnnotationSubtypeInk, NSMakeRect(50, 100, 20, 20), nil, nil, 0);
    PDFDocument *read = [[PDFDocument alloc] initWithData:document.dataRepresentation ?: [NSData data]];
    NSArray<TSAnnotationListItem *> *items = TSAnnotationListItems(read);
    Same(items, @"beta1|Square|low note|left|right|Annotation", @"page order, without links and popups");
    if (items.count != 6) return 1;
    PDFPage *noted = [read pageAtIndex:0];
    [noted addAnnotation:[[PDFAnnotation alloc] initWithBounds:NSMakeRect(300, 300, 90, 90) forType:PDFAnnotationSubtypePopup withProperties:nil]];
    Check(TSAnnotationListItems(read).count == 6, @"the popup of a note is not listed");
    Check(items[0].kind == TSAnnotationKindHighlight && [items[0].markedText isEqualToString:@"beta1"] && items[0].contents == nil, @"a highlight has the words it marks");
    Check(items[1].author == nil && items[1].date == nil && items[1].markedText == nil, @"what is unknown stays unknown");
    Check(items[0].color != nil && [items[2].author isEqualToString:@"Student"], @"color and author are read");
    Check(items[3].pageIndex == 1, @"the page");
    Check(items[0].annotation.page == [read pageAtIndex:0], @"the annotation of the PDF");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderNewest), @"low note|left|right|beta1|Square|Annotation", @"newest first, unknown last, ties in page order");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderAuthor), @"low note|left|beta1|right|Square|Annotation", @"by author, unknown last, ties in page order");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderPage), Titles(items), @"page order again");
    Same(TSAnnotationListMatching(items, @"student"), @"low note|left", @"search by author");
    Same(TSAnnotationListMatching(items, @"BETA"), @"beta1", @"search in the marked words");
    Same(TSAnnotationListMatching(items, @"  "), Titles(items), @"an empty search");
    Check(TSAnnotationListMatching(items, @"zzz").count == 0, @"nothing found");
    // Two lines marked by one annotation, as other applications do.
    PDFPage *page = [read pageAtIndex:2];
    PDFAnnotation *both = Add(page, PDFAnnotationSubtypeHighlight, NSMakeRect(100, 585, 38, 30), nil, nil, 0);
    both.quadrilateralPoints = @[[NSValue valueWithPoint:NSMakePoint(0, 30)], [NSValue valueWithPoint:NSMakePoint(38, 30)], [NSValue valueWithPoint:NSMakePoint(0, 16)], [NSValue valueWithPoint:NSMakePoint(38, 16)],
                                 [NSValue valueWithPoint:NSMakePoint(0, 14)], [NSValue valueWithPoint:NSMakePoint(38, 14)], [NSValue valueWithPoint:NSMakePoint(0, 1)], [NSValue valueWithPoint:NSMakePoint(38, 1)]];
    NSString *two = TSAnnotationListItems(read)[5].title;
    Check([two isEqualToString:@"alpha0 alpha1"], [@"a highlight of two lines: " stringByAppendingString:two]);
    if (failures == 0) puts("PASS: the list of the annotations of a PDF");
} return failures ? 1 : 0; }
'''
with tempfile.TemporaryDirectory(prefix='texshop-annotation-list-') as directory:
    temp = Path(directory)
    (temp / 'home/Library/Preferences').mkdir(parents=True)
    (temp / 'TSAnnotationList.m').write_text(code, encoding='utf-8')
    (temp / 'main.m').write_text(program, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-Wall', '-Wnullable-to-nonnull-conversion', '-Werror', '-fobjc-arc', *include_args(root),
                    str(temp / 'main.m'), str(temp / 'TSAnnotationList.m'), '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit',
                    '-o', str(temp / 'test')], check=True)
    done = subprocess.run([str(temp / 'test')], timeout=120, capture_output=True, text=True,
                          env=dict(os.environ, HOME=str(temp / 'home'), CFFIXED_USER_HOME=str(temp / 'home')))
print(done.stdout, end='')
if mutation:
    print(done.stderr, file=sys.stderr, end='')
    sys.exit(1 if require_failed_check(mutation, done) else 0)
if done.returncode:
    print(done.stderr, file=sys.stderr)
sys.exit(done.returncode)
