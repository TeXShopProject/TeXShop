#!/usr/bin/env python3
"""A selection on a page of a Preview has bounds even where a character belongs to no line of the text of the page.

CoreGraphics crashes on the bounds of such a selection, which PDFKit asks for when it looks for URLs, phone numbers and
so on under the pointer. The production page class (TSLivePDFPage) is used with a PDFPage in which a selection of one
chosen character has no range, as in the PDFs that crash. Selections with that character are empty, all others are
those of PDFKit, and the links that PDFKit finds in the rest of the page stay, in a real PDFView off the screen.
A search passes over a match with that character in both directions, and the list of the matches (the production methods
of MyPDFKitView) leaves it out.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import argparse, subprocess, tempfile
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
SOURCE = root / 'Sources/Preview/TSExternalPDFSnapshot.m'
MUTATIONS = {
    'no-check': ('numberOfTextRangesOnPage:self] == 0)', 'numberOfTextRangesOnPage:self] == 99)'),
    'first-character-only': ('i < end; i++', 'i < range.location + 1; i++'),
    'line-ends-too': ("if (c == '\\n' || c == '\\r') continue;", ''),
    'nil': ('return document ? [[PDFSelection alloc] initWithDocument:document] : nil;', 'return nil;'),
    'search-stops': ('if (found == nil || found.pages.count > 0) return found;', 'return found;'),
    'search-repeats': ('else start = MIN(end, from.index);', ''),
    'over-the-selection': ('if (backwards) end = MIN(end, from.index);', 'if (backwards) end = MIN(end, from.index + 1);'),
    'no-overlaps': ('end = NSMaxRange(match) - 1;', 'end = match.location;'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutations', action='store_true')
args = parser.parse_args()

PROGRAM = r"""
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <objc/runtime.h>
#import "TSExternalPDFReload.h"
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static NSUInteger outside = NSNotFound, lineEnd = NSNotFound; // the characters in no line
static PDFSelection *(*original)(id, SEL, NSRange);
static PDFSelection *Selection(PDFPage *self, SEL _cmd, NSRange range) {
    if (range.length == 1 && (range.location == outside || range.location == lineEnd))
        return [[PDFSelection alloc] initWithDocument:self.document];
    return original(self, _cmd, range);
}
static NSData *PDF(NSArray<NSString *> *lines) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 400, 300);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(context, NULL);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
    for (NSUInteger i = 0; i < lines.count; i++)
        [lines[i] drawAtPoint:NSMakePoint(40, 240 - 50.0 * i) withAttributes:@{NSFontAttributeName: [NSFont fontWithName:@"Helvetica" size:14]}];
    CGPDFContextEndPage(context); CGPDFContextClose(context); CGContextRelease(context); CGDataConsumerRelease(consumer);
    return data;
}
static BOOL IsLink(PDFView *view, NSUInteger index) {
    PDFPage *page = [view.document pageAtIndex:0];
    NSRect r = [original(page, @selector(selectionForRange:), NSMakeRange(index, 1)) boundsForPage:page];
    NSPoint p = [view convertPoint:[view convertPoint:NSMakePoint(NSMidX(r), NSMidY(r)) fromPage:page] toView:nil];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:p modifierFlags:0 timestamp:0
        windowNumber:view.window.windowNumber context:nil eventNumber:0 clickCount:0 pressure:0];
    return ([view areaOfInterestForMouse:event] & kPDFLinkArea) != 0;
}
// The list of the matches in the drawer.
static BOOL atLeastHighSierra = YES;
@interface ListOwner : NSObject @property (weak) id topView; @end
@implementation ListOwner @end
@interface List : NSObject { @public NSMutableArray *_searchResults; NSTableView *_searchTable; BOOL protectFind; }
@property BOOL toolbarFind; @property id outline; @property ListOwner *myDocument; @property PDFDocument *document;
@end
@implementation List
LIST_METHODS
@end
static void CheckSearch(TSLivePDFDocument *document, NSString *string, NSArray<NSNumber *> *expected) {
    PDFPage *page = [document pageAtIndex:0];
    for (int backwards = 0; backwards < 2; backwards++) {
        NSMutableArray *found = [NSMutableArray array];
        PDFSelection *selection = nil;
        while (found.count < 20 && (selection = [document findString:string fromSelection:selection
                withOptions:NSCaseInsensitiveSearch | (backwards ? NSBackwardsSearch : 0)])) {
            if (selection.pages.count == 0) { [found addObject:@-1]; break; }
            [found addObject:@([selection rangeAtIndex:0 onPage:page].location)];
        }
        NSArray *order = backwards ? expected.reverseObjectEnumerator.allObjects : expected;
        Check([found isEqual:order], [NSString stringWithFormat:@"search for %@ %@: %@, not %@", string, backwards ? @"backwards" : @"forwards",
            [found componentsJoinedByString:@" "], [order componentsJoinedByString:@" "]]);
    }
    List *list = [List new];
    ListOwner *owner = [ListOwner new];
    owner.topView = list; list.myDocument = owner; list.document = document;
    list->_searchResults = [NSMutableArray array];
    for (PDFSelection *match in [document findString:string withOptions:NSCaseInsensitiveSearch])
        [list documentDidFindMatch:[NSNotification notificationWithName:PDFDocumentDidFindMatchNotification object:document
            userInfo:@{@"PDFDocumentFoundSelection": match}]];
    Check([list numberOfRowsInTableView:nil] == (NSInteger)expected.count, [NSString stringWithFormat:@"search for %@: rows of the list", string]);
    for (NSInteger row = 0; row < [list numberOfRowsInTableView:nil]; row++)
        for (NSString *column in @[@"page", @"section"]) {
            id value = nil;
            @try { value = [list tableView:nil objectValueForTableColumn:[[NSTableColumn alloc] initWithIdentifier:column] row:row]; }
            @catch (NSException *exception) { }
            Check([value length] > 0, [NSString stringWithFormat:@"search for %@: the %@ of row %ld", string, column, (long)row]);
        }
}
// From every selection of one or two characters, in both directions and with every character outside the lines: the nearest
// match that has a place and is not over the selection. Without such a character that is what PDFKit finds.
static void CheckEveryStart(NSArray<NSString *> *lines, NSString *string) {
    TSLivePDFDocument *document = [[TSLivePDFDocument alloc] initWithData:PDF(lines)];
    PDFPage *page = [document pageAtIndex:0];
    NSString *text = page.string;
    NSUInteger length = string.length, wrong = 0;
    for (NSUInteger bad = 0; bad <= text.length; bad++) {
        if (bad < text.length && [text characterAtIndex:bad] == '\n') continue;
        for (NSUInteger start = 0; start < text.length; start++)
            for (NSUInteger size = 1; size <= 2 && start + size <= text.length; size++)
                for (int backwards = 0; backwards < 2; backwards++) {
                    if ([[text substringWithRange:NSMakeRange(start, size)] containsString:@"\n"]) continue;
                    outside = NSNotFound - 1;
                    PDFSelection *from = [page selectionForRange:NSMakeRange(start, size)];
                    outside = bad == text.length ? NSNotFound - 1 : bad;
                    NSUInteger expected = NSNotFound;
                    for (NSUInteger i = 0; i + length <= text.length; i++) {
                        if (![[text substringWithRange:NSMakeRange(i, length)] isEqualToString:string] || NSLocationInRange(outside, NSMakeRange(i, length))) continue;
                        if (backwards) { if (i + length <= start) expected = i; }
                        else if (i >= start + size) { expected = i; break; }
                    }
                    PDFSelection *found = [document findString:string fromSelection:from withOptions:backwards ? NSBackwardsSearch : 0];
                    NSUInteger place = !found ? NSNotFound : found.pages.count ? [found rangeAtIndex:0 onPage:page].location : NSNotFound - 1;
                    if (place != expected && wrong++ < 5)
                        Check(NO, [NSString stringWithFormat:@"\"%@\" %@ from {%lu, %lu} with %lu outside: %ld, not %ld", string, backwards ? @"backwards" : @"forwards",
                            start, size, bad, (long)place, (long)expected]);
                }
    }
    Check(wrong == 0, [NSString stringWithFormat:@"%lu starts of a search for \"%@\"", wrong, string]);
}
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    Method method = class_getInstanceMethod(PDFPage.class, @selector(selectionForRange:));
    original = (PDFSelection *(*)(id, SEL, NSRange))method_setImplementation(method, (IMP)Selection);
    NSData *data = PDF(@[@"01234 56 78", @"name@fam.tuwien.ac.at", @"https://example.org/abc"]);
    PDFDocument *document = [[TSLivePDFDocument alloc] initWithData:data];
    PDFPage *page = [document pageAtIndex:0], *plain = [[[PDFDocument alloc] initWithData:data] pageAtIndex:0];
    NSString *text = page.string;
    NSUInteger phone = [text rangeOfString:@"01234"].location, mail = [text rangeOfString:@"name@"].location, url = [text rangeOfString:@"https:"].location;
    lineEnd = [text rangeOfString:@"\n"].location;
    outside = mail + 4;
    Check(phone != NSNotFound && mail != NSNotFound && url != NSNotFound && lineEnd != NSNotFound, @"the text of the page");
    for (NSUInteger start = 0; start < text.length; start++)
        for (NSUInteger length = 1; start + length <= text.length; length += 3) {
            NSRange range = NSMakeRange(start, length);
            if (length == 1 && start == lineEnd) continue;
            PDFSelection *selection = [page selectionForRange:range];
            Check(selection != nil, @"a selection is given");
            NSString *expected = NSLocationInRange(outside, range) ? @"" : [plain selectionForRange:range].string;
            Check([selection.string ?: @"" isEqual:expected ?: @""], [NSString stringWithFormat:@"selection of %@", NSStringFromRange(range)]);
            [selection boundsForPage:page];
        }
    Check([page selectionForRange:NSMakeRange(url, text.length)].string.length > 0, @"a range past the end of the text");
    NSMutableArray<NSNumber *> *places = [NSMutableArray array];
    for (NSUInteger i = 0; i < text.length; i++) if ([text characterAtIndex:i] == 'a') [places addObject:@(i)];
    NSUInteger at = outside;
    outside = NSNotFound - 1;
    CheckSearch((TSLivePDFDocument *)document, @"a", places);
    for (NSNumber *place in [places copy]) { // also the first and the last match
        outside = place.unsignedIntegerValue;
        NSMutableArray *rest = [places mutableCopy];
        [rest removeObject:place];
        CheckSearch((TSLivePDFDocument *)document, @"a", rest);
    }
    outside = at;
    CheckSearch((TSLivePDFDocument *)document, @"@", @[]); // the only match
    outside = NSNotFound - 1;
    NSUInteger firstLineEnd = lineEnd;
    lineEnd = NSNotFound;
    CheckEveryStart(@[@"ababa zz", @"aba zz", @"xyz"], @"aba");
    CheckEveryStart(@[@"aba bla aba bla aba zz"], @"aba");
    CheckEveryStart(@[@"aaaa b aaa"], @"aa");
    outside = at;
    lineEnd = firstLineEnd;
    // PDFKit looks for links only in a window that is shown: far outside the screens, and nothing is saved.
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, 500, 400) styleMask:0 backing:NSBackingStoreBuffered defer:NO];
    window.restorable = NO;
    PDFView *view = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    window.contentView = view;
    [window orderBack:nil];
    view.document = document;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    view.enableDataDetectors = YES;
#pragma clang diagnostic pop
    [view display];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:10];
    do [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    while (!(IsLink(view, url + 9) && IsLink(view, phone + 2)) && end.timeIntervalSinceNow > 0);
    Check(IsLink(view, url + 9) && IsLink(view, phone + 2), @"the other links of the page stay");
    Check(!IsLink(view, mail + 8), @"the text with the character is no link");
    if (!failures) printf("PASS: selections on a page\n");
    fflush(stdout);
    return failures != 0;
} }
"""

view = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')
def method(text, signature):
    start = text.rindex(signature)
    return text[start:text.index('\n}', start) + 2]
def list_methods(text):
    return '\n'.join(method(text, signature) for signature in (
        '- (void) documentDidFindMatch: (NSNotification *) notification', '- (NSInteger) numberOfRowsInTableView:',
        '- (id) tableView: (NSTableView *) aTableView objectValueForTableColumn:')).encode('latin1').decode('utf-8')

def run(text, view=view):
    with tempfile.TemporaryDirectory(prefix='texshop-page-selection-') as name:
        tmp = Path(name)
        (tmp / SOURCE.name).write_text(text, encoding='utf-8')
        (tmp / 'probe.m').write_text(PROGRAM.replace('LIST_METHODS', list_methods(view)), encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wno-nullability-completeness', '-framework', 'Cocoa', '-framework', 'Quartz',
                        '-I', str(root / 'Tests'), *include_args(root), str(tmp / 'probe.m'), str(tmp / SOURCE.name), '-o', str(tmp / 'probe')], check=True)
        return subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=40)

source = SOURCE.read_text(encoding='utf-8')
# Every document that a Preview or the Preview of the Experiment window opens has these pages.
for name in ('MyPDFKitView.m', 'ScrapPDFKitView.m'):
    assert '[PDFDocument alloc]' not in (root / 'Sources/Preview' / name).read_text(encoding='utf-8'), f'{name}: a PDFDocument without TSLivePDFPage'
result = run(source)
print(result.stdout[:3000], end='')
if result.returncode:
    raise SystemExit(result.stderr or 1)
if args.mutations:
    for name, (old, _) in MUTATIONS.items():
        assert source.count(old) == 1, name
    with ThreadPoolExecutor() as pool:
        results = pool.map(run, [source.replace(old, new) for old, new in MUTATIONS.values()])
    filter_ = ' && instance.pages.count > 0'
    assert view.count(filter_) == 1
    MUTATIONS['list-keeps-it'] = None
    for name, result in zip(MUTATIONS, [*results, run(source, view.replace(filter_, ''))]):
        assert result.returncode, f'mutation {name} was not detected'
        print(f'detected: {name}')
