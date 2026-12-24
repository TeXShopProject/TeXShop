#!/usr/bin/env python3
"""A selection on a page of a Preview has bounds even where a character belongs to no line of the text of the page.

CoreGraphics crashes on the bounds of such a selection, which PDFKit asks for when it looks for URLs, phone numbers and
so on under the pointer. The production page class (TSLivePDFPage) is used with a PDFPage in which a selection of one
chosen character has no range, as in the PDFs that crash. Selections with that character are empty, all others are
those of PDFKit, and the links that PDFKit finds in the rest of the page stay, in a real PDFView off the screen.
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
    'nil': ('return [[PDFSelection alloc] initWithDocument:self.document];', 'return nil;'),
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
static NSData *PDF(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 400, 300);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(context, NULL);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
    NSArray *lines = @[@"01234 56 78", @"name@fam.tuwien.ac.at", @"https://example.org/abc"];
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
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    Method method = class_getInstanceMethod(PDFPage.class, @selector(selectionForRange:));
    original = (PDFSelection *(*)(id, SEL, NSRange))method_setImplementation(method, (IMP)Selection);
    NSData *data = PDF();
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
    while (!(IsLink(view, url + 9) & IsLink(view, phone + 2)) && end.timeIntervalSinceNow > 0);
    Check(IsLink(view, url + 9) && IsLink(view, phone + 2), @"the other links of the page stay");
    Check(!IsLink(view, mail + 8), @"the text with the character is no link");
    if (!failures) printf("PASS: selections on a page\n");
    fflush(stdout);
    return failures != 0;
} }
"""

def run(text):
    with tempfile.TemporaryDirectory(prefix='texshop-page-selection-') as name:
        tmp = Path(name)
        (tmp / SOURCE.name).write_text(text, encoding='utf-8')
        (tmp / 'probe.m').write_text(PROGRAM, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wno-nullability-completeness', '-framework', 'Cocoa', '-framework', 'Quartz',
                        '-I', str(root / 'Tests'), *include_args(root), str(tmp / 'probe.m'), str(tmp / SOURCE.name), '-o', str(tmp / 'probe')], check=True)
        return subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=60)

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
    for name, result in zip(MUTATIONS, results):
        assert result.returncode, f'mutation {name} was not detected'
        print(f'detected: {name}')
