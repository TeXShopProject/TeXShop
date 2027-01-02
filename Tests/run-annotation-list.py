#!/usr/bin/env python3
"""The annotations of a PDF as a list (Issue #123): TSAnnotationList.m, with nothing on screen.

A PDF with text is given annotations, written and read again, and the checks are: what is listed (links and the
popups of notes are not), page order (from the top down, also on a turned page), by the date of the last change
and the date each was made, from the newest and from the oldest, and by author, with the unknown ones last and ties
in page order, one date in place of the other where the PDF gives only one, the date a new annotation is given, the words under a highlight without those of the lines next to it,
the title of each row, and the search over titles and authors.

--mutation NAME breaks a production line, and the checks must fail.
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check
from production_fragments import method
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
code = source_file(root, 'TSAnnotationList.m').read_text(encoding='utf-8')
MUTATIONS = {
    'popups-listed': (', @"Popup"] containsObject', '] containsObject'),
    'bottom-up': ('TSCompareNumbers(NSMaxY(b.shownBounds), NSMaxY(a.shownBounds))', 'TSCompareNumbers(NSMaxY(a.shownBounds), NSMaxY(b.shownBounds))'),
    'page-not-turned': ('CGRectApplyAffineTransform(NSRectToCGRect(annotation.bounds),', 'CGRectApplyAffineTransform(NSRectToCGRect(annotation.bounds), YES ? CGAffineTransformIdentity :'),
    'oldest-first': ('newestFirst ? [(NSDate *)dateB', 'NO ? [(NSDate *)dateB'),
    'always-newest-first': ('newestFirst ? [(NSDate *)dateB', 'YES ? [(NSDate *)dateB'),
    'created-by-change': ('TSCompareDates(a.dateCreated, b.dateCreated,', 'TSCompareDates(a.dateModified, b.dateModified,'),
    'changed-by-creation': ('TSCompareDates(a.dateModified, b.dateModified,', 'TSCompareDates(a.dateCreated, b.dateCreated,'),
    'change-not-for-creation': ('[created ?: modified copy]', '[created copy]'),
    'creation-not-written': ('    [annotation setValue:[formatter stringFromDate:[NSDate date]] forAnnotationKey:TSCreationDateKey];\n', ''),
    'creation-in-another-zone': ('timeZoneForSecondsFromGMT:0];\n    formatter', 'timeZoneForSecondsFromGMT:3600];\n    formatter'),
    'unknown-date-first': ('return dateA != nil ? NSOrderedAscending : NSOrderedDescending;', 'return dateA != nil ? NSOrderedDescending : NSOrderedAscending;'),
    'unknown-author-first': ('return authorA != nil ? NSOrderedAscending : NSOrderedDescending;', 'return authorA != nil ? NSOrderedDescending : NSOrderedAscending;'),
    'whole-height': ('NSInsetRect(rect, 0, NSHeight(rect) * 0.35)', 'NSInsetRect(rect, 0, -NSHeight(rect))'),
    'vertical-cut': ('return vertical.length > words.length ? vertical : words;', 'return vertical.length > 9999 ? vertical : words;'),
    'line-is-arrow': ('!TSIsArrowhead(annotation.endLineStyle))', 'NO)'),
    'no-view-listed': ('    if (!annotation.shouldDisplay)\n        return NO;\n', ''),
    'last-line-end-taken': ('\\\\z" options', '$" options'),
    'wrong-date-taken': ('month > 12 || ', ''),
    'hidden-listed': ('.unsignedIntegerValue & hidden) == 0', '.unsignedIntegerValue & hidden) != 99'),
    'creation-date-unused': ('[modified ?: created copy]', '[modified copy]'),
    'ink-not-exported': ('if (TSAnnotationIsListed(annotations[j]))', 'if ([annotations[j].type isEqualToString:@"Text"])'),
    'earlier-order-unused': ('TSSortedBy(TSSortedBy(items, earlier), order)', 'TSSortedBy(items, order)'),
    'author-not-searched': ('if (author != nil && [author', 'if (NO && [author'),
}
output = method(source_file(root, 'MyPDFKitView-Annotations.m').read_text(encoding='utf-8'), '- (PDFDocument *)constructOutput\n')
mutation = sys.argv[sys.argv.index('--mutation') + 1] if '--mutation' in sys.argv else None
if mutation:
    if mutation == 'ink-not-exported':
        output = replace_counted(output, *MUTATIONS[mutation], mutation)
    else:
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

@interface Exporter : NSObject { @public BOOL annotationsFound; }
@property (strong) PDFDocument *document;
- (PDFDocument *)constructOutput;
@end
@implementation Exporter
OUTPUT
@end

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
    Check(items[1].author == nil && items[1].dateModified == nil && items[1].dateCreated == nil && items[1].markedText == nil, @"what is unknown stays unknown");
    Check(items[0].color != nil && [items[2].author isEqualToString:@"Student"], @"color and author are read");
    Check(items[3].pageIndex == 1, @"the page");
    Check(items[0].annotation.page == [read pageAtIndex:0], @"the annotation of the PDF");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderModifiedNewest, TSAnnotationOrderPage), @"low note|left|right|beta1|Square|Annotation", @"newest first, unknown last, ties in page order");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderAuthor, TSAnnotationOrderPage), @"low note|left|beta1|right|Square|Annotation", @"by author, unknown last, ties in page order");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderPage, TSAnnotationOrderPage), Titles(items), @"page order again");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderPage, TSAnnotationOrderModifiedNewest), Titles(items), @"page order, whatever was before");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderAuthor, TSAnnotationOrderModifiedNewest), @"low note|left|right|beta1|Square|Annotation", @"by author, newest first of each");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderModifiedOldest, TSAnnotationOrderPage), @"beta1|right|low note|left|Square|Annotation", @"oldest first, unknown last, ties in page order");
    Same(TSAnnotationListSorted(items, TSAnnotationOrderCreatedOldest, TSAnnotationOrderPage), @"beta1|right|low note|left|Square|Annotation", @"without the dates they were made, by the last change");
    // Made in another order than they were changed in: right, low note, beta1; left has only the date of its change, 3000.
    NSString *(^onSecond)(int) = ^NSString *(int second) { return [NSString stringWithFormat:@"D:200101010000%02dZ", second]; };
    [items[4].annotation setValue:onSecond(1) forAnnotationKey:@"/CreationDate"];
    [items[2].annotation setValue:onSecond(2) forAnnotationKey:@"/CreationDate"];
    [items[0].annotation setValue:onSecond(3) forAnnotationKey:@"/CreationDate"];
    NSArray<TSAnnotationListItem *> *dated = TSAnnotationListItems(read);
    Same(TSAnnotationListSorted(dated, TSAnnotationOrderCreatedOldest, TSAnnotationOrderPage), @"right|low note|beta1|left|Square|Annotation", @"made, oldest first");
    Same(TSAnnotationListSorted(dated, TSAnnotationOrderCreatedNewest, TSAnnotationOrderPage), @"left|beta1|low note|right|Square|Annotation", @"made, newest first");
    Same(TSAnnotationListSorted(dated, TSAnnotationOrderModifiedOldest, TSAnnotationOrderPage), @"beta1|right|low note|left|Square|Annotation", @"the last change does not look at it");
    Same(TSAnnotationListSorted(dated, TSAnnotationOrderAuthor, TSAnnotationOrderCreatedOldest), @"low note|left|right|beta1|Square|Annotation", @"by author, each from the first made");
    Check([dated[0].dateCreated isEqualToDate:[NSDate dateWithTimeIntervalSinceReferenceDate:3]] && [dated[0].dateModified isEqualToDate:[NSDate dateWithTimeIntervalSinceReferenceDate:1000]], @"both dates are read");
    // A new one, written and read again.
    PDFDocument *blank = MakePDF();
    TSAnnotationNoteCreation(Add([blank pageAtIndex:0], PDFAnnotationSubtypeText, NSMakeRect(50, 100, 20, 20), @"new", nil, 1000));
    TSAnnotationListItem *fresh = TSAnnotationListItems([[PDFDocument alloc] initWithData:blank.dataRepresentation ?: [NSData data]]).firstObject;
    Check(fabs(fresh.dateCreated.timeIntervalSinceNow) < 30 && [fresh.dateModified isEqualToDate:[NSDate dateWithTimeIntervalSinceReferenceDate:1000]], [NSString stringWithFormat:@"a new annotation has the date it is made: %@, %@", fresh.dateCreated, fresh.dateModified]);
    // Two of the same date: page order has the Teacher's first, and by author the Student's.
    items[3].annotation.userName = @"Zoe"; items[3].annotation.modificationDate = items[4].annotation.modificationDate;
    NSArray<TSAnnotationListItem *> *same = TSAnnotationListItems(read);
    Same(TSAnnotationListSorted(same, TSAnnotationOrderModifiedNewest, TSAnnotationOrderPage), @"low note|left|right|beta1|Square|Annotation", @"the same date, in page order");
    Same(TSAnnotationListSorted(same, TSAnnotationOrderModifiedNewest, TSAnnotationOrderAuthor), @"low note|right|left|beta1|Square|Annotation", @"the same date, by author");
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
    // Words not read yet do not match, and reading them once is enough.
    TSAnnotationListItem *unread = TSAnnotationListItems(read)[0];
    Check(!unread.titleIsRead && ![unread matchesSearch:@"beta"] && [unread matchesSearch:@"teach"], @"the author is found without reading the words");
    (void)unread.markedText;
    Check(unread.titleIsRead && [unread matchesSearch:@"beta"], @"the words are found once read");
    // Vertical writing on a page that is not turned.
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 300, 600);
    CGContextRef pdf = CGPDFContextCreate(consumer, &box, NULL);
    CGContextBeginPage(pdf, NULL);
    NSString *text = @"縦書きの文章を十文字以上並べて一覧に表示する";
    CTFontRef font = CTFontCreateWithName(CFSTR("HiraMinProN-W3"), 12, NULL);
    NSAttributedString *vertical = [[NSAttributedString alloc] initWithString:text attributes:@{(id)kCTFontAttributeName: (__bridge NSFont *)font, (id)kCTVerticalFormsAttributeName: @YES}];
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)vertical);
    CGPathRef path = CGPathCreateWithRect(CGRectMake(100, 100, 30, 400), NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, (__bridge CFDictionaryRef)@{(id)kCTFrameProgressionAttributeName: @(kCTFrameProgressionRightToLeft)});
    CTFrameDraw(frame, pdf);
    CGContextEndPage(pdf); CGPDFContextClose(pdf);
    PDFDocument *japanese = [[PDFDocument alloc] initWithData:data];
    PDFPage *column = [japanese pageAtIndex:0];
    PDFSelection *whole = [column selectionForRect:NSMakeRect(90, 90, 60, 420)];
    NSRect line = [whole boundsForPage:column];
    Check(NSHeight(line) > 5 * NSWidth(line), [@"a vertical line: " stringByAppendingString:NSStringFromRect(line)]);
    Add(column, PDFAnnotationSubtypeHighlight, line, nil, nil, 0);
    NSString *shown = [[[TSAnnotationListItems(japanese)[0].title componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""] copy];
    Check([shown isEqualToString:text], [@"the whole vertical line: " stringByAppendingString:shown]);
    // From other applications: a line without an arrowhead, a note not shown on the screen, one with only the date it was made.
    PDFDocument *foreign = MakePDF();
    PDFPage *ink = [foreign pageAtIndex:0], *notes = [foreign pageAtIndex:1];
    Add(ink, PDFAnnotationSubtypeInk, NSMakeRect(50, 100, 20, 20), nil, nil, 0);
    PDFAnnotation *plain = Add(notes, PDFAnnotationSubtypeLine, NSMakeRect(50, 700, 90, 20), nil, nil, 0);
    PDFAnnotation *arrow = Add(notes, PDFAnnotationSubtypeLine, NSMakeRect(50, 600, 90, 20), nil, nil, 0);
    plain.startLineStyle = kPDFLineStyleCircle; plain.endLineStyle = kPDFLineStyleSquare; arrow.endLineStyle = kPDFLineStyleClosedArrow;
    PDFAnnotation *made = Add(notes, PDFAnnotationSubtypeText, NSMakeRect(50, 500, 20, 20), @"made", nil, 0);
    [made setValue:@"D:20251224120000Z" forAnnotationKey:@"/CreationDate"];
    PDFAnnotation *hidden = Add(notes, PDFAnnotationSubtypeText, NSMakeRect(50, 400, 20, 20), @"hidden", nil, 0);
    hidden.shouldDisplay = NO;
    PDFAnnotation *flagged = Add(notes, PDFAnnotationSubtypeSquare, NSMakeRect(300, 300, 100, 100), @"flagged", nil, 0);
    flagged.color = NSColor.redColor; flagged.interiorColor = NSColor.redColor;
    [flagged setValue:@2 forAnnotationKey:PDFAnnotationKeyFlags];
    foreign = [[PDFDocument alloc] initWithData:foreign.dataRepresentation ?: [NSData data]];
    NSArray<TSAnnotationListItem *> *others = TSAnnotationListItems(foreign);
    Same(others, @"Annotation|Annotation|Arrow|made", @"annotations of other applications");
    Check([others.lastObject.dateModified isEqualToDate:[NSDate dateWithTimeIntervalSince1970:1766577600]], [NSString stringWithFormat:@"the date it was made: %@", others.lastObject.dateModified]);
    for (NSArray<NSString *> *pair in @[@[@"D:20251224130000+01'00'", @"1766577600"], @[@"D:20251224073000-04'30", @"1766577600"], @[@"D:2025", @"1735689600"]]) {
        [others.lastObject.annotation setValue:pair[0] forAnnotationKey:@"/CreationDate"];
        NSDate *read = TSAnnotationListItems(foreign).lastObject.dateModified;
        Check(read.timeIntervalSince1970 == pair[1].doubleValue, [NSString stringWithFormat:@"%@ is %@", pair[0], read]);
    }
    for (NSString *wrong in @[@"D:20251333129999Z", @"D:20251224120000ABC", @"D:20250230", @"D:20251301", @"D:20251224120000Z\n", @"D:20251224250000Z", @"yesterday"]) {
        [others.lastObject.annotation setValue:wrong forAnnotationKey:@"/CreationDate"];
        NSDate *read = TSAnnotationListItems(foreign).lastObject.dateModified;
        Check(read == nil, [NSString stringWithFormat:@"%@ is no date: %@", wrong, read]);
    }
    // PDFKit does not draw one with the Hidden flag, so that it is right to leave it out.
    for (NSNumber *flag in @[@0, @2]) {
        for (PDFAnnotation *each in [foreign pageAtIndex:1].annotations)
            if ([each.contents isEqualToString:@"flagged"]) [each setValue:flag forAnnotationKey:PDFAnnotationKeyFlags];
        PDFDocument *copied = [[PDFDocument alloc] initWithData:foreign.dataRepresentation ?: [NSData data]];
        PDFPage *drawn = [copied pageAtIndex:1];
        drawn.rotation = 0;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:600 pixelsHigh:800 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        CGContextRef canvas = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep].CGContext;
        if (canvas != NULL) [drawn drawWithBox:kPDFDisplayBoxMediaBox toContext:canvas];
        BOOL red = [rep colorAtX:350 y:450].redComponent > 0.5 && [rep colorAtX:350 y:450].alphaComponent > 0.5;
        Check(red == (flag.integerValue == 0), [NSString stringWithFormat:@"flags %@: drawn %d", flag, red]);
        Check(drawn.document == copied, @"the page is drawn while its PDF is there");
    }
    // What is listed is also in the copy of the pages with annotations.
    Exporter *exporter = [Exporter new];
    exporter.document = foreign;
    PDFDocument *copy = [exporter constructOutput];
    Check(exporter->annotationsFound && copy.pageCount == 2 && TSAnnotationListItems(copy).count == 4, @"a page with only ink is saved with the pages with annotations");
    if (failures == 0) puts("PASS: the list of the annotations of a PDF");
} return failures ? 1 : 0; }
'''
with tempfile.TemporaryDirectory(prefix='texshop-annotation-list-') as directory:
    temp = Path(directory)
    (temp / 'home/Library/Preferences').mkdir(parents=True)
    (temp / 'TSAnnotationList.m').write_text(code, encoding='utf-8')
    (temp / 'main.m').write_text(program.replace('OUTPUT', output), encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-Wall', '-Wnullable-to-nonnull-conversion', '-Werror', '-fobjc-arc', *include_args(root),
                    str(temp / 'main.m'), str(temp / 'TSAnnotationList.m'), '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit', '-framework', 'CoreText',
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
