#!/usr/bin/env python3
"""The next and the previous page keep the place on the page in single and double page
display (#96).

The production page turn methods of MyPDFKitView run in a hidden window with a toolbar
and a full-size content view, as the Preview window has on macOS 26 and later. The page
is scrolled so that its top lies under the toolbar band or above the window, as when the
margins are kept out of view, and the next and the previous page are turned with
stepPageForward:sender:, which the keys, the toolbar and the menu use:

- in single and double page display the place on the page stays: the top of the page as
  shown, or the point at the middle of the view. PDFKit runs as this system has it, and as
  macOS 26 has it (a stand-in class under the view: on a page turned round it keeps the top
  as shown, otherwise the point at the middle, as measured in a macOS 26.7.3 VM). In 6.00
  the top of the new page went to the bottom of the toolbar on macOS 26 (#78 then);
- in continuous display, where PDFKit goes to the top of the page, that top shows right
  below the toolbar, within one PDF margin (#78): macOS 27 puts it at the band, macOS 26 a
  little below it. The top is the top as shown, also on a page turned round;
- with the cover shown alone (displaysAsBook), the next page keeps the place on the page
  in the cover's column: the second page from left to right, the third from right to left.

On macOS 27 stepPageForward:sender: puts back the point at the middle on the page, as
macOS 26 PDFKit keeps it; onto a page turned round another way, from the top left corner
of the page as shown, so that the top as shown stays. On macOS 26 PDFKit's own place is
left as it is.

The documents: pages of one size; the later pages turned half way round; the later
pages taller.

Mutations: 'always-reveal' shows the top of every turned page below the toolbar, as 6.00
did (found where PDFKit keeps the place, as on macOS 26: macOS 27 puts the place back
after the move); 'never-reveal' leaves the top of the page in
continuous display under the toolbar; 'no-keep' treats single and double page display as
continuous; 'pdf-top' takes the top of the page in its own coordinates, the bottom as
shown on a page turned round; 'rtl-cover' takes the page after the cover from left to
right also from right to left; 'page-point' puts the place back at the same point of the
page, the other end as shown on a page turned round; 'page-box' measures the place from the
MediaBox in place of the box shown; 'source-scale' converts it at the magnification before
the turn.

The box shown (Preview › Page Box): on macOS 27 the place goes over as its distance from the
top left corner of the box shown of its page, in page units, at the magnification of the page
turned to. Checked with boxes of one size starting at other points of their pages, a TrimBox
on a page turned a quarter round, and a magnification that changes on the turn onto taller
pages, as Fit to Content Width refits.
"""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from source_tree import include_args

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['always-reveal', 'never-reveal', 'no-keep', 'pdf-top', 'rtl-cover', 'page-point', 'page-box', 'source-scale'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='utf-8')
def method(signature):
    assert source.count(signature) == 1, signature
    start = source.index(signature)
    return source[start:source.index('\n}', start) + 2]
methods = '\n'.join(method(signature) for signature in (
    '- (void)keepHorizontalPositionDuring:', '- (BOOL)scrollingKeepsPage', '- (BOOL)isPageTurnFromScrolling:',
    '- (NSPoint)shownTopOfPage:', '- (void)revealCurrentPageBelowToolbar', '- (void)goToNextPage:',
    '- (void)goToPreviousPage:', '- (void)stepPageForward:'))
def mutate(old, new, count=1):
    global methods
    assert methods.count(old) == count, old
    methods = methods.replace(old, new)
if args.mutation == 'always-reveal':
    mutate('    if (!self.turningPageKeepingPlace)\n        [self revealCurrentPageBelowToolbar];',
           '    [self revealCurrentPageBelowToolbar];', 2)
elif args.mutation == 'never-reveal':
    mutate('    if (!self.turningPageKeepingPlace)\n        [self revealCurrentPageBelowToolbar];', '', 2)
elif args.mutation == 'no-keep':
    mutate('BOOL keepsPlace = self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp;',
           'BOOL keepsPlace = NO;')
elif args.mutation == 'pdf-top':
    mutate('return [self convertPoint:NSMakePoint(NSMidX(shown), NSMaxY(shown)) toPage:page];',
           'return NSMakePoint(0, NSMaxY([page boundsForBox:self.displayBox]));')
elif args.mutation == 'page-point':
    mutate('    viewport.pagePoint = TSPageBoxPointInBox(', '    if (NO) viewport.pagePoint = TSPageBoxPointInBox(')
elif args.mutation == 'page-box':
    mutate('NSRect shown = [self convertRect:TSPageBoxEffectiveBounds(middle, self.displayBox) fromPage:middle];',
           'NSRect shown = [self convertRect:[middle boundsForBox:kPDFDisplayBoxMediaBox] fromPage:middle];')
    mutate('NSRect targetBox = TSPageBoxEffectiveBounds(targetPage, self.displayBox);',
           'NSRect targetBox = [targetPage boundsForBox:kPDFDisplayBoxMediaBox];')
elif args.mutation == 'source-scale':
    mutate('CGFloat scale = self.scaleFactor > 0 ? self.scaleFactor : viewport.scale;\n    viewport.scale = scale;',
           'CGFloat scale = viewport.scale;')
elif args.mutation == 'rtl-cover':
    mutate('&& self.displaysRTL && oldPage == 0)', '&& NO)')

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TestAppKitIsolation.h"
#import "TSExternalPDFReload.h"
#import "TSPreviewHorizontalPosition.h"
#import "TSPageBoxGeometry.h"
#import "TSScrollPageTurn.h"
#import "TSPreviewScrollerKeeper.h"
#define SUD NSUserDefaults.standardUserDefaults
#define NoScrollPageTurnKey @"NoScrollPageTurn"
static NSUInteger checks, failures;
static void check(BOOL ok, NSString *message) {
    checks++;
    if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", message.UTF8String); }
}
static void pump(double seconds) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
@interface Toolbar : NSObject <NSToolbarDelegate> @end
@implementation Toolbar
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"item"]; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"item"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = @"Item"; item.view = [NSButton buttonWithTitle:@"Item" target:nil action:nil];
    return item;
}
@end
// How far the top of the current page as shown lies below the bottom of the toolbar band, in points.
static CGFloat TopBelowBand(PDFView *view) {
    PDFPage *page = view.currentPage;
    NSRect shown = [view convertRect:[view convertRect:[page boundsForBox:view.displayBox] fromPage:page] toView:nil];
    return NSMaxY(view.window.contentLayoutRect) - NSMaxY(shown);
}
static void PutTopBelowBand(PDFView *view, CGFloat below) {
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    CGFloat move = (TopBelowBand(view) - below) / scroll.magnification;
    NSPoint origin = clip.bounds.origin;
    origin.y += clip.isFlipped ? move : -move;
    [clip scrollToPoint:origin];
    [scroll reflectScrolledClipView:clip];
    pump(.05);
}
// How far the top of a page as shown lies below the bottom of the toolbar band, in points.
static CGFloat PageTopBelowBand(PDFView *view, NSUInteger index) {
    PDFPage *page = [view.document pageAtIndex:index];
    NSRect shown = [view convertRect:[view convertRect:[page boundsForBox:view.displayBox] fromPage:page] toView:nil];
    return NSMaxY(view.window.contentLayoutRect) - NSMaxY(shown);
}
// The point of a page at the middle of the view, in screen points of the page.
static NSPoint Middle(PDFView *view, NSUInteger *index) {
    NSClipView *clip = view.documentView.enclosingScrollView.contentView;
    NSPoint point = [view convertPoint:NSMakePoint(NSMidX(clip.bounds), NSMidY(clip.bounds)) fromView:clip];
    PDFPage *page = [view pageForPoint:point nearest:YES];
    *index = [view.document indexForPage:page];
    NSPoint onPage = [view convertPoint:point toPage:page];
    return NSMakePoint(onPage.x * view.scaleFactor, onPage.y * view.scaleFactor);
}
// PDFKit as macOS 26 has it: a page turn in single and double page display keeps the place on the
// page, the top as shown on a page turned round, otherwise the point at the middle.
@interface KeepingPDFKit : PDFView
@property BOOL keeps, keepsShownTop;
// An automatic magnification that changes on the turn, as Fit to Content Width refits to the page
// turned to: the scale the page is shown at after the turn, or 0.
@property CGFloat scaleAfterTurn;
@end
@implementation KeepingPDFKit
- (void)turn:(BOOL)forward {
    BOOL paginated = self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp;
    TSExternalPDFPosition place = TSExternalPDFCapture(self);
    CGFloat top = TopBelowBand(self);
    NSUInteger old = [self.document indexForPage:self.currentPage];
    if (forward) [super goToNextPage:nil]; else [super goToPreviousPage:nil];
    if (self.scaleAfterTurn > 0) self.scaleFactor = self.scaleAfterTurn;
    if (!self.keeps || !paginated) return;
    if (self.keepsShownTop) { PutTopBelowBand(self, top); return; }
    place.pageIndex = place.pageIndex + [self.document indexForPage:self.currentPage] - old;
    TSExternalPDFRestore(self, place);
}
- (void)plainTurn:(BOOL)forward { if (forward) [super goToNextPage:nil]; else [super goToPreviousPage:nil]; }
- (void)goToNextPage:(id)sender { [self turn:YES]; }
- (void)goToPreviousPage:(id)sender { [self turn:NO]; }
@end
@interface PreviewView : KeepingPDFKit
@property (nonatomic) BOOL turningPageKeepingPlace;
- (void)stepPageForward:(BOOL)forward sender:(id)sender;
- (void)keepHorizontalPositionDuring:(void (NS_NOESCAPE ^)(void))navigation;
@end
@implementation PreviewView
METHODS
@end
static Toolbar *delegate;
static PreviewView *MakeView(NSWindow **window) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"preview"]; toolbar.delegate = delegate; w.toolbar = toolbar;
    PreviewView *view = [[PreviewView alloc] initWithFrame:w.contentView.bounds];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [w.contentView addSubview:view];
    *window = w;
    return view;
}
// kind 0: pages of one size; 1: pages 5 and 6 turned half way round; 2: pages 5 and 6 taller.
static PDFDocument *MakePDF(int kind) {
    PDFDocument *pdf = [PDFDocument new];
    for (NSUInteger n = 0; n < 6; n++) {
        CGFloat height = kind == 2 && n >= 4 ? 880 : 800;
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, height)];
        [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, 600, height));
        [NSColor.blackColor setFill]; NSRectFill(NSMakeRect(0, height - 40, 600, 40)); [image unlockFocus];
        PDFPage *page = [[PDFPage alloc] initWithImage:image];
        if (kind == 1 && n >= 4) page.rotation = 180;
        [pdf insertPage:page atIndex:n];
    }
    return pdf;
}
// Pages whose box shown starts elsewhere. kind 3: CropBoxes of one size, from (0,0) on pages 1-4 and
// from (40,60) on pages 5 and 6; 4: TrimBox shown, at (30,30) on pages 1-4 and at (80,20) on pages 5
// and 6, which are turned a quarter round; 5: pages 5 and 6 taller, the magnification changing on the turn.
static PDFDocument *MakeBoxPDF(int kind) {
    PDFDocument *pdf = [PDFDocument new];
    for (NSUInteger n = 0; n < 6; n++) {
        BOOL later = n >= 4;
        CGFloat height = kind == 5 && later ? 1000 : 800;
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, height)];
        [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, 600, height)); [image unlockFocus];
        PDFPage *page = [[PDFPage alloc] initWithImage:image];
        if (kind == 3) [page setBounds:later ? NSMakeRect(40, 60, 520, 700) : NSMakeRect(0, 0, 520, 700) forBox:kPDFDisplayBoxCropBox];
        if (kind == 4) {
            [page setBounds:later ? NSMakeRect(80, 20, 480, 740) : NSMakeRect(30, 30, 480, 740) forBox:kPDFDisplayBoxTrimBox];
            if (later) page.rotation = 90;
        }
        [pdf insertPage:page atIndex:n];
    }
    return pdf;
}
// The point at the middle of the view, from the top left corner of the box shown of its page as
// shown, in page units.
static NSPoint FromBoxCorner(PDFView *view, NSUInteger *index) {
    NSClipView *clip = view.documentView.enclosingScrollView.contentView;
    NSPoint point = [view convertPoint:NSMakePoint(NSMidX(clip.bounds), NSMidY(clip.bounds)) fromView:clip];
    PDFPage *page = [view pageForPoint:point nearest:YES];
    *index = [view.document indexForPage:page];
    NSRect shown = [view convertRect:TSPageBoxEffectiveBounds(page, view.displayBox) fromPage:page];
    return NSMakePoint((point.x - NSMinX(shown)) / view.scaleFactor, (NSMaxY(shown) - point.y) / view.scaleFactor);
}
int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    if (@available(macOS 26.0, *)) {} else { printf("SKIP: no full-size Preview window before macOS 26\n"); return 0; }
    delegate = [Toolbar new];
    NSUInteger kept = 0;
    for (int kind = 0; kind < 3; kind++)
    for (NSNumber *mode in @[@(kPDFDisplaySinglePage), @(kPDFDisplayTwoUp), @(kPDFDisplaySinglePageContinuous)])
    for (NSNumber *macOS26 in @[@YES, @NO]) {
        BOOL paginated = mode.integerValue != kPDFDisplaySinglePageContinuous;
        NSWindow *window;
        PreviewView *view = MakeView(&window);
        view.keeps = macOS26.boolValue;
        view.keepsShownTop = kind == 1;
        // From page 4 the next page or spread is another one; in double page display from the spread of pages 3 and 4.
        NSUInteger start = mode.integerValue == kPDFDisplayTwoUp ? 2 : 3;
        view.document = MakePDF(kind); view.displayMode = mode.integerValue; view.scaleFactor = 1.5;
        [TSPreviewScrollerKeeper installInView:view];
        pump(.1);
        CGFloat band = NSHeight(window.contentView.frame) - NSMaxY(window.contentLayoutRect);
        check(band > 20, @"Fixture: the window has a toolbar band");
        for (NSNumber *below in @[@0, @-10, @-60, @-200])
        for (NSNumber *forward in @[@YES, @NO]) {
            [view goToPage:[view.document pageAtIndex:start]]; pump(.05);
            PutTopBelowBand(view, below.doubleValue);
            CGFloat before = TopBelowBand(view);
            NSUInteger middlePageBefore = 0, middlePageAfter = 0;
            NSPoint middleBefore = Middle(view, &middlePageBefore);
            NSUInteger page = [view.document indexForPage:view.currentPage];
            [view stepPageForward:forward.boolValue sender:nil];
            pump(.05);
            CGFloat after = TopBelowBand(view);
            NSPoint middleAfter = Middle(view, &middlePageAfter);
            NSString *context = [NSString stringWithFormat:@"%@, mode %ld, %@, top %.2f below the band, %@ page",
                @[@"pages of one size", @"later pages turned round", @"later pages taller"][kind], (long)mode.integerValue,
                macOS26.boolValue ? @"PDFKit keeping the place" : @"this system's PDFKit",
                below.doubleValue, forward.boolValue ? @"next" : @"previous"];
            check([view.document indexForPage:view.currentPage] != page, [@"Fixture: the page turns; " stringByAppendingString:context]);
            check(fabs(before - below.doubleValue) < 1, [@"Fixture: the page top is placed; " stringByAppendingString:context]);
            if (paginated) {
                BOOL topKept = fabs(after - before) < 1.5;
                BOOL middleKept = middlePageAfter != middlePageBefore &&
                    hypot(middleAfter.x - middleBefore.x, middleAfter.y - middleBefore.y) < 1.5;
                check(topKept || middleKept, [NSString stringWithFormat:@"the turn keeps the place on the page (top %.1f -> %.1f, middle %.1f,%.1f -> %.1f,%.1f); %@",
                    before, after, middleBefore.x, middleBefore.y, middleAfter.x, middleAfter.y, context]);
                kept++;
            } else
                check(after > -1 && after < 16, [NSString stringWithFormat:@"continuous display shows the top of the page right below the toolbar (%.1f); %@", after, context]);
        }
        view.document = nil;
        [window close];
    }
    // The box shown: the distance from the top left corner of the box of the page is kept.
    if (@available(macOS 27.0, *))
    for (int kind = 3; kind <= 5; kind++)
    for (NSNumber *mode in @[@(kPDFDisplaySinglePage), @(kPDFDisplayTwoUp)]) {
        NSWindow *window;
        PreviewView *view = MakeView(&window);
        view.keeps = NO;
        NSUInteger start = mode.integerValue == kPDFDisplayTwoUp ? 2 : 3;
        view.document = MakeBoxPDF(kind); view.displayMode = mode.integerValue;
        if (kind == 4) view.displayBox = kPDFDisplayBoxTrimBox;
        view.scaleFactor = 1.5;
        if (kind == 5) view.scaleAfterTurn = 1.8;
        [TSPreviewScrollerKeeper installInView:view];
        pump(.1);
        for (NSNumber *below in @[@-60, @-200]) {
            view.scaleFactor = 1.5;
            [view goToPage:[view.document pageAtIndex:start]]; pump(.05);
            PutTopBelowBand(view, below.doubleValue);
            NSScrollView *scroll = view.documentView.enclosingScrollView;
            NSPoint origin = scroll.contentView.bounds.origin; origin.x += 40;
            [scroll.contentView scrollToPoint:[scroll.contentView constrainBoundsRect:(NSRect){origin, scroll.contentView.bounds.size}].origin];
            [scroll reflectScrolledClipView:scroll.contentView]; pump(.05);
            NSUInteger pageBefore = 0, pageAfter = 0;
            NSPoint before = FromBoxCorner(view, &pageBefore);
            CGFloat scaleBefore = view.scaleFactor;
            [view stepPageForward:YES sender:nil]; pump(.05);
            NSPoint after = FromBoxCorner(view, &pageAfter);
            NSString *context = [NSString stringWithFormat:@"%@, mode %ld, top %.0f below the band, page %lu -> %lu, scale %.3f -> %.3f",
                @[@"CropBoxes starting elsewhere", @"TrimBox on a page turned a quarter round", @"an automatic magnification onto taller pages"][kind - 3],
                (long)mode.integerValue, below.doubleValue, (unsigned long)pageBefore + 1, (unsigned long)pageAfter + 1, scaleBefore, view.scaleFactor];
            check(pageAfter >= 4, [@"Fixture: the turn reaches the later pages; " stringByAppendingString:context]);
            if (kind == 5) check(fabs(view.scaleFactor - scaleBefore) > 0.01, [@"Fixture: the magnification changes; " stringByAppendingString:context]);
            check(hypot(after.x - before.x, after.y - before.y) < 1.5,
                  [NSString stringWithFormat:@"the place keeps its distance from the top left of the box shown (%.1f,%.1f -> %.1f,%.1f); %@",
                   before.x, before.y, after.x, after.y, context]);
            kept++;
        }
        view.document = nil;
        [window close];
    }
    // The cover shown alone to the page in its column of the next spread.
    for (NSNumber *rtl in @[@NO, @YES]) {
        NSWindow *window;
        PreviewView *view = MakeView(&window);
        PDFDocument *pdf = [PDFDocument new];
        for (NSUInteger n = 0; n < 6; n++) {
            NSSize size = NSMakeSize(600, n == 0 ? 880 : 800);
            NSImage *image = [[NSImage alloc] initWithSize:size];
            [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill((NSRect){NSZeroPoint, size}); [image unlockFocus];
            [pdf insertPage:[[PDFPage alloc] initWithImage:image] atIndex:n];
        }
        view.document = pdf; view.displayMode = kPDFDisplayTwoUp; view.displaysAsBook = YES; view.displaysRTL = rtl.boolValue; view.scaleFactor = 1.5;
        NSUInteger column = rtl.boolValue ? 2 : 1;
        [TSPreviewScrollerKeeper installInView:view];
        pump(.1);
        void (^place)(void) = ^{
            [view goToPage:[pdf pageAtIndex:0]]; pump(.05);
            PutTopBelowBand(view, -142);
            NSScrollView *scroll = view.documentView.enclosingScrollView;
            NSPoint origin = scroll.contentView.bounds.origin; origin.x = 50;
            [scroll.contentView scrollToPoint:origin]; [scroll reflectScrolledClipView:scroll.contentView]; pump(.05);
        };
        place();
        NSUInteger middlePageBefore = 0, middlePageAfter = 0;
        NSPoint middleBefore = Middle(view, &middlePageBefore);
        [view keepHorizontalPositionDuring:^{ [view plainTurn:YES]; }]; pump(.05);
        NSPoint middleAfter = Middle(view, &middlePageAfter);
        BOOL fixture = middlePageBefore == 0 && middlePageAfter == column &&
            hypot(middleAfter.x - middleBefore.x, middleAfter.y - middleBefore.y) < 1;
        if (@available(macOS 27.0, *))
            check(fixture, [NSString stringWithFormat:@"Fixture: PDFKit takes the middle from the cover to page %lu at %.2f,%.2f -> %.2f,%.2f",
                (unsigned long)middlePageAfter, middleBefore.x, middleBefore.y, middleAfter.x, middleAfter.y]);
        place();
        CGFloat coverTop = PageTopBelowBand(view, 0);
        [view stepPageForward:YES sender:nil]; pump(.05);
        NSPoint middleTurned = Middle(view, &middlePageAfter);
        // The cover is taller: the top as shown or the point at the middle stays, in the same place sideways.
        BOOL topKept = middlePageAfter == column && fabs(PageTopBelowBand(view, column) - coverTop) < 1.5;
        BOOL middleKept = hypot(middleTurned.x - middleBefore.x, middleTurned.y - middleBefore.y) < 1.5;
        check(middlePageAfter == column && fabs(middleTurned.x - middleBefore.x) < 1.5 && (topKept || middleKept),
              [NSString stringWithFormat:@"from the cover the next page keeps the place in its column (%@, page %lu, %.2f,%.2f -> %.2f,%.2f, top %.1f -> %.1f)",
               rtl.boolValue ? @"right to left" : @"left to right", (unsigned long)middlePageAfter,
               middleBefore.x, middleBefore.y, middleTurned.x, middleTurned.y, coverTop, PageTopBelowBand(view, column)]);
        view.document = nil;
        [window close];
    }
    if (failures) { fprintf(stderr, "FAIL: %lu of %lu checks\n", (unsigned long)failures, (unsigned long)checks); return 1; }
    printf("PASS: page turns keep the place on the page in single and double page display (%lu turns); continuous display shows the top below the toolbar (%lu checks)\n",
           (unsigned long)kept, (unsigned long)checks);
}
return 0; }
'''.replace('METHODS', methods)
with tempfile.TemporaryDirectory(prefix='texshop-page-turn-place-') as directory:
    temp = Path(directory)
    (temp / 'home' / 'Library' / 'Preferences').mkdir(parents=True)
    (temp / 'tmp').mkdir()
    (temp / 'test.m').write_text(program)
    subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-mmacosx-version-min=14.6', '-w', '-fobjc-arc',
                    '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit', *include_args(root), str(temp / 'test.m'),
                    str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), '-o', str(temp / 'test')], check=True)
    subprocess.run([str(temp / 'test')], check=True, timeout=300,
                   env=dict(os.environ, HOME=str(temp / 'home'), CFFIXED_USER_HOME=str(temp / 'home'), TMPDIR=str(temp / 'tmp')))
