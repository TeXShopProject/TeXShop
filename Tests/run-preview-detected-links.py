#!/usr/bin/env python3
"""Links that PDFKit makes of what it finds in the text follow Settings › Preview (Issue #120).

A PDF with a number, a mail address and a URL in its text and one link of its own is shown in real PDFViews off the
screen, through the -setDocument: of the header TSPreviewDetectedLinks.h. With the setting off only the link of the
PDF is a link, also in the next PDF and in a second view of the same PDF; changing the setting changes the PDF shown;
the link of the PDF stays throughout. The production sources are checked to apply it in both Preview views after
-setDocument: and when a setting changes, and to have the setting on by default.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import argparse, plistlib, subprocess, tempfile
from production_fragments import method
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
MUTATIONS = {
    'ignores-setting': ('BOOL detects = [SUD boolForKey:PreviewDetectedLinksKey];', 'BOOL detects = YES;'),
    'only-turns-off': ('if (view.enableDataDetectors != detects)', 'if (!detects)'),
    'inverted': ('view.enableDataDetectors = detects;', 'view.enableDataDetectors = !detects;'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutations', action='store_true')
args = parser.parse_args()

header = (root / 'Sources/Preview/TSPreviewDetectedLinks.h').read_text(encoding='utf-8')
main = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='utf-8')
scrap = (root / 'Sources/Preview/ScrapPDFKitView.m').read_text(encoding='utf-8')
apply = 'TSPreviewApplyDetectedLinks(self);'
for name, source, changed in (('MyPDFKitView', main, '- (void)previewAppearanceDefaultsChanged:(NSNotification *)notification'),
                              ('ScrapPDFKitView', scrap, '- (void)experimentDefaultsChanged:(NSNotification *)notification')):
    setter = method(source, '- (void)setDocument:(PDFDocument *)document')
    assert apply in setter and setter.index('[super setDocument:document]') < setter.index(apply), f'{name}: after -setDocument:'
    assert apply in method(source, changed), f'{name}: when a setting changes'
defaults = plistlib.loads((root / 'Resources/Defaults/FactoryDefaults.plist').read_bytes())
assert defaults['PreviewDetectedLinks'] == 'YES', 'on by default'

PROGRAM = r"""
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import "TSPreviewDetectedLinks.h"
NSString *PreviewDetectedLinksKey = @"PreviewDetectedLinks";
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static void Spin(NSTimeInterval t) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:t]]; }
@interface TestView : PDFView @end
@implementation TestView
- (void)setDocument:(PDFDocument *)document { [super setDocument:document]; TSPreviewApplyDetectedLinks(self); }
@end
static NSData *PDF(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 400, 300);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(context, NULL);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
    NSArray *lines = @[@"01234 56 78", @"name@fam.tuwien.ac.at", @"https://example.org/abc", @"explicit"];
    for (NSUInteger i = 0; i < lines.count; i++)
        [lines[i] drawAtPoint:NSMakePoint(40, 240 - 50.0 * i) withAttributes:@{NSFontAttributeName: [NSFont fontWithName:@"Helvetica" size:14]}];
    CGPDFContextSetURLForRect(context, (__bridge CFURLRef)[NSURL URLWithString:@"https://explicit.example/"], CGRectMake(40, 88, 60, 20));
    CGPDFContextEndPage(context); CGPDFContextClose(context); CGContextRelease(context); CGDataConsumerRelease(consumer);
    return data;
}
// PDFKit looks for them only in a window that is shown: far outside the screens, and nothing is saved.
static TestView *View(void) {
    static NSMutableArray *windows; windows = windows ?: [NSMutableArray array];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, 500, 400) styleMask:0 backing:NSBackingStoreBuffered defer:NO];
    window.restorable = NO;
    [windows addObject:window];
    TestView *view = [[TestView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    window.contentView = view;
    [window orderBack:nil];
    return view;
}
static BOOL IsLink(PDFView *view, NSString *text) {
    PDFPage *page = [view.document pageAtIndex:0];
    NSRect r = [[view.document findString:text withOptions:0].firstObject boundsForPage:page];
    NSPoint p = [view convertPoint:[view convertPoint:NSMakePoint(NSMidX(r), NSMidY(r)) fromPage:page] toView:nil];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:p modifierFlags:0 timestamp:0
        windowNumber:view.window.windowNumber context:nil eventNumber:0 clickCount:0 pressure:0];
    return ([view areaOfInterestForMouse:event] & kPDFLinkArea) != 0;
}
// PDFKit looks for them while the page is shown: waits for as long as they are expected, and a while when they are not.
static void Links(PDFView *view, BOOL expected, NSString *when) {
    NSArray *found = @[@"01234", @"name@", @"https:"];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:expected ? 10 : 1.5];
    [view display]; // once: drawing again makes PDFKit start over
    do {
        Spin(0.3);
        BOOL all = YES;
        for (NSString *text in found) all = IsLink(view, text) && all;
        if (expected && all) break;
    } while (end.timeIntervalSinceNow > 0);
    for (NSString *text in found) Check(IsLink(view, text) == expected, [NSString stringWithFormat:@"%@: %@", when, text]);
    Check(IsLink(view, @"explicit"), [NSString stringWithFormat:@"%@: the link of the PDF stays", when]);
    Check([view.document pageAtIndex:0].annotations.count == 1, [NSString stringWithFormat:@"%@: no annotation is added", when]);
}
static void Set(BOOL on) { [SUD setVolatileDomain:@{PreviewDetectedLinksKey: @(on)} forName:NSArgumentDomain]; }
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSData *data = PDF();
    TestView *view = View(), *second = View();
    Set(YES); view.document = [[PDFDocument alloc] initWithData:data]; Links(view, YES, @"on");
    Set(NO); TSPreviewApplyDetectedLinks(view); Links(view, NO, @"turned off while shown");
    view.document = [[PDFDocument alloc] initWithData:data]; Links(view, NO, @"off, next PDF");
    second.document = view.document; Links(second, NO, @"off, second view"); Links(view, NO, @"off, first view again");
    Set(YES); TSPreviewApplyDetectedLinks(view); Links(view, YES, @"turned on while shown");
    view.document = nil; TSPreviewApplyDetectedLinks(view);
    if (!failures) printf("PASS: detected links\n");
    return failures != 0;
} }
"""

def run(text):
    with tempfile.TemporaryDirectory(prefix='texshop-detected-links-') as name:
        tmp = Path(name)
        (tmp / 'TSPreviewDetectedLinks.h').write_text(text, encoding='utf-8')
        (tmp / 'probe.m').write_text(PROGRAM, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-Wno-nullability-completeness', '-framework', 'Cocoa', '-framework', 'Quartz',
                        '-I', str(tmp), '-I', str(root / 'Tests'), *include_args(root), str(tmp / 'probe.m'), '-o', str(tmp / 'probe')], check=True)
        return subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=120)

result = run(header)
print(result.stdout, end='')
if result.returncode:
    raise SystemExit(result.stderr or 1)
if args.mutations:
    for name, (old, _) in MUTATIONS.items():
        assert header.count(old) == 1, name
    with ThreadPoolExecutor() as pool:
        results = pool.map(run, [header.replace(old, new) for old, new in MUTATIONS.values()])
    for name, result in zip(MUTATIONS, results):
        assert result.returncode, f'mutation {name} was not detected'
        print(f'detected: {name}')
