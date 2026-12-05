#!/usr/bin/env python3
"""The page number box of the Preview with front matter pages, with the production code in a
window that is never shown.

When the log says where the main material starts ("Start of main material:"), or the source
gives "% !TEX numberingCorrection = ", the box counts the pages of the main material from 1
and shows the pages before them with "#" (their place in the PDF). A number typed with "#" is
a place in the PDF; a number without it is a page of the main material.

Going to a page wrote the place in the PDF in the box, without "#". When the page changed,
the box was written again from the page shown, so this was not seen; when the page stayed,
the place was left in the box and the next Return took it as a page of the main material,
which moved on by the number of front matter pages (reported on the macosx-tex list,
2026-12-03, with TeXShop 5.59). The box now shows the page the same way whether the page
changed or not, so Return on the box stays on the page.

Stand-ins, and what they hide:
- MyPDFKitView here has only the page number methods; the marquee, the pinned link popup and
  the drawer outline are not built (their methods do nothing).
- The document (TestHost) gives the numbering correction; how it is read from the log and the
  magic comment is not checked here.
- The fields are plain NSTextFields: the box of the Preview window (currentPage0), of the
  single window (scurrentPage, shared by both parts of a split) and of the page number panel
  (currentPage1). The panel is never shown, so ending its sheet does nothing.
- PDFKit tells the view of a change of page with its own notification, as in the app."""
from pathlib import Path
import argparse
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from production_fragments import method, verify_embedded

MUTATIONS = {
    # The box gets the place in the PDF when the page is gone to (the reported bug).
    'physical-in-box': ('- (void) goToKitPageNumber:', '\t[self displayPageChange: myPage - 1];\n',
                        '\t[currentPage0 setIntegerValue:myPage];\n\t[scurrentPage setIntegerValue:myPage];\n\t[currentPage1 setIntegerValue:myPage];\n'),
    # The box shows pages without the correction.
    'no-correction-shown': ('- (void) displayPageChange:', '    newValue = newPageIndex - self.myDocument.numberingCorrection;\n', '    newValue = newPageIndex;\n'),
    # A number before the first page is not taken as the first page.
    'lower-bound-missing': ('- (void) goToKitPageNumber:', '\tif (myPage < 1)\n\t\tmyPage = 1;\n', ''),
    # A number with "#" is corrected too.
    'hash-ignored': ('- (NSInteger) getModifiedValue:', '    if ([tempModifier containsString: @"#"])\n        revisedPage = tempPage;\n    else\n        revisedPage',
                     '    revisedPage'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
view_source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')

signatures = ('- (void) goToKitPageNumber: (NSInteger) thePage', '- (NSInteger) getModifiedValue: (id)sender',
              '- (void) goToKitPage: (id)sender', '- (void) displayPageChange: (NSInteger)pageNumber',
              '- (NSString *)romanStringValue: (NSInteger) n', '- (void) makePageChanges: (NSInteger) pageNumber',
              '- (void) pageChanged: (NSNotification *) notification')
view_methods = [method(view_source, s) for s in signatures]
fragments = [('complete method: ' + s, view_source, m) for s, m in zip(signatures, view_methods)]
if args.mutation:
    where, old, new = MUTATIONS[args.mutation]
    i = next(i for i, s in enumerate(signatures) if s.startswith(where))
    view_methods[i] = replace_counted(view_methods[i], old, new, args.mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TestAppKitIsolation.h"
#define PDF_SINGLE_PAGE_STYLE 2
#define PDF_TWO_PAGE_STYLE 3
#define PDF_MULTI_PAGE_STYLE 4
static NSUInteger checks;
static void check(BOOL ok, NSString *message) {
    checks++;
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
@interface TestHost : NSObject
@property NSInteger numberingCorrection;
- (NSWindow *)pagenumberPanel;
@end
@implementation TestHost
// A panel that is never shown: ending its sheet does nothing.
- (NSWindow *)pagenumberPanel {
    static NSPanel *panel;
    if (!panel) panel = [[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, 100, 100) styleMask: NSWindowStyleMaskTitled backing: NSBackingStoreBuffered defer: YES];
    return panel;
}
@end
@compatibility_alias TSDocument TestHost;
@interface TestPreviewWindow : NSWindow
@property (nonatomic, retain) PDFView *activeView;
@end
@implementation TestPreviewWindow
@end
@interface MyPDFKitView : PDFView {
@public
    NSInteger pageStyle;
    NSTextField *currentPage0, *scurrentPage, *currentPage1;
}
@property (strong) TestHost *myDocument;
@property (weak) TestPreviewWindow *myPDFWindow;
@property NSInteger outlinePage;
@end
@implementation MyPDFKitView
- (void)cleanupMarqueeKeepingPinnedLinkPreview {}
- (void)keepPinnedLinkPreviewThroughMove {}
- (void)centreContentRowLater {}
- (void)showPageInOutline:(NSInteger)pageNumber { self.outlinePage = pageNumber; }
VIEWMETHODS
@end

static MyPDFKitView *view;
static NSInteger pageIndex(void) { return [view.document indexForPage: view.currentPage]; }
static void typeAndReturn(NSTextField *field, NSString *text) {
    field.stringValue = text;
    [view goToKitPage: field];
}
static void returnAgain(NSTextField *field) { [view goToKitPage: field]; }
static void expect(NSString *what, NSInteger index, NSString *shown) {
    check(pageIndex() == index, [NSString stringWithFormat:@"%@: page %ld of the PDF is shown, not %ld", what, (long)index + 1, (long)pageIndex() + 1]);
    for (NSTextField *field in @[view->currentPage0, view->scurrentPage, view->currentPage1])
        check([field.stringValue isEqual: shown], [NSString stringWithFormat:@"%@: the box shows %@, not %@", what, shown, field.stringValue]);
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    PDFDocument *pdf = [[PDFDocument alloc] init];
    for (NSInteger i = 0; i < 8; i++)   // iii front matter pages and 5 of the main material
        [pdf insertPage: [[PDFPage alloc] init] atIndex: i];
    TestPreviewWindow *window = [[TestPreviewWindow alloc] initWithContentRect: NSMakeRect(0, 0, 400, 500)
        styleMask: NSWindowStyleMaskTitled backing: NSBackingStoreBuffered defer: NO];
    view = [[MyPDFKitView alloc] initWithFrame: NSMakeRect(0, 0, 400, 500)];
    window.contentView = view;
    window.activeView = view;
    view.myPDFWindow = window;
    view.myDocument = [TestHost new];
    view->pageStyle = PDF_SINGLE_PAGE_STYLE;
    view->currentPage0 = [NSTextField new]; view->scurrentPage = [NSTextField new]; view->currentPage1 = [NSTextField new];
    view.displayMode = kPDFDisplaySinglePage;
    view.document = pdf;
    [[NSNotificationCenter defaultCenter] addObserver: view selector: @selector(pageChanged:)
                                                 name: PDFViewPageChangedNotification object: view];
    NSTextField *box = view->currentPage0;

    view.myDocument.numberingCorrection = 3;
    // The steps of the report: "2#", then Return again.
    typeAndReturn(box, @"2#");
    expect(@"2# typed", 1, @"2#");
    returnAgain(box);
    expect(@"Return again after 2#", 1, @"2#");
    // "1", then Return twice more: the page stays.
    typeAndReturn(box, @"1");
    expect(@"1 typed", 3, @"1");
    returnAgain(box);
    expect(@"Return again after 1", 3, @"1");
    returnAgain(box);
    expect(@"Return a third time after 1", 3, @"1");
    // A number typed on the page shown leaves it as it is.
    typeAndReturn(box, @"1");
    expect(@"1 typed on page 1", 3, @"1");
    typeAndReturn(box, @"4#");
    expect(@"4# typed on page 1", 3, @"1");
    // A place in the PDF in the main material is shown as a page of the main material.
    typeAndReturn(box, @"6#");
    expect(@"6# typed", 5, @"3");
    returnAgain(box);
    expect(@"Return again after 6#", 5, @"3");
    // Beyond the last page: the last page, shown as a page of the main material.
    typeAndReturn(box, @"99");
    expect(@"99 typed", 7, @"5");
    returnAgain(box);
    expect(@"Return again after 99", 7, @"5");
    // Before the first page: the first page, shown with "#".
    typeAndReturn(box, @"0#");
    expect(@"0# typed", 0, @"1#");
    returnAgain(box);
    expect(@"Return again after 0#", 0, @"1#");
    typeAndReturn(box, @"-5");
    expect(@"-5 typed", 0, @"1#");
    returnAgain(box);
    expect(@"Return again after -5", 0, @"1#");
    typeAndReturn(box, @"-1#");
    expect(@"-1# typed", 0, @"1#");
    returnAgain(box);
    expect(@"Return again after -1#", 0, @"1#");
    // The box of the single window, shared by both parts of a split, and the page number panel.
    typeAndReturn(view->scurrentPage, @"3#");
    expect(@"3# typed in the single window", 2, @"3#");
    returnAgain(view->scurrentPage);
    expect(@"Return again in the single window", 2, @"3#");
    typeAndReturn(view->currentPage1, @"3#");
    expect(@"3# typed in the page number panel", 2, @"3#");
    // A page gone to from elsewhere (the old sync goes to a place in the PDF).
    [view goToKitPageNumber: 3];
    expect(@"place 3 gone to on that page", 2, @"3#");
    [view goToKitPageNumber: 4];
    expect(@"place 4 gone to", 3, @"1");
    [view goToKitPageNumber: 4];
    expect(@"place 4 gone to on that page", 3, @"1");
    check(view.outlinePage == 3, @"the drawer outline follows the page");

    // Without front matter the box shows the place in the PDF.
    view.myDocument.numberingCorrection = 0;
    typeAndReturn(box, @"3");
    expect(@"3 typed without correction", 2, @"3");
    returnAgain(box);
    expect(@"Return again without correction", 2, @"3");
    typeAndReturn(box, @"5#");
    expect(@"5# typed without correction", 4, @"5");
    returnAgain(box);
    expect(@"Return again after 5# without correction", 4, @"5");
    printf("PASS: %lu checks\n", (unsigned long)checks);
    return 0;
}}
'''
program = program.replace('VIEWMETHODS', '\n\n'.join(view_methods))
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    (temp / 'test.m').write_text(program, encoding='latin1')
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'PDFKit',
                            '-I', str(root / 'Tests'), str(temp / 'test.m'), '-o', str(temp / 'test')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    result = subprocess.run([str(temp / 'test')], capture_output=True, text=True)
    output = result.stdout + result.stderr
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    else:
        print(output.strip())
        if result.returncode and not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit(result.returncode)
