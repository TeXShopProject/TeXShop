#!/usr/bin/env python3
"""A page turn keeps the place on the page in single and double page display (#96).

The production page turn methods of MyPDFKitView run in a hidden window with a toolbar
and a full-size content view, as the Preview window has on macOS 26 and later. The page
is scrolled so that its top lies under the toolbar band or above the window, as when the
margins are kept out of view, and the next and the previous page are turned:

- through PDFKit as macOS 26 has it, which keeps the place on the page (a stand-in class
  under the view), the top of the new page stays where the top of the old one was; in
  6.00 the top of the new page went to the bottom of the toolbar (#78 then);
- through nextPage: and previousPage: of this system's PDFKit (stepPageForward:), the
  same;
- in continuous display, where PDFKit goes to the top of the page, that top still shows
  right below the toolbar, within one PDF margin (#78): macOS 27 puts it at the band,
  macOS 26 a little below it. This holds also where the top of the page before lay just
  where PDFKit puts the top of the new one, above the band.

The documents: pages of one size; the later pages turned half way round, whose top as
shown is the bottom of the page; the later pages taller. On a page turned round macOS 26
keeps the top as shown, on a page of another height the point at the middle of the view
(measured in a macOS 26.7.3 VM); the stand-in keeps the point at the middle. macOS 26 keeps
the place to the pixel, half a point apart at one and a half times the scale.

Mutations: 'always-reveal' shows the top of every turned page below the toolbar, as 6.00
did; 'never-reveal' leaves the top of the page in continuous display under the toolbar;
'all-modes' takes the top in continuous display for a kept place; 'top-only' looks only at
the top of the page, which moves on a taller page; 'pdf-top' takes the top of the page in
its own coordinates, the bottom as shown on a page turned round; 'any-side' compares the
point at the middle also when it went from the left page of a spread to the right one;
'parity' takes the side of the spread from the number of the page, which a cover shown
alone and the right-to-left order change.

A last case in double page display, on this system's PDFKit: the point at the middle moves
from the left page of a spread to the right page of the next one, where by chance it has
the same coordinates; the place was not kept, and the top of the new spread, which PDFKit
left above the band, shows below it (pages and place as Codex found them, macOS 27.2).
And with the cover shown alone (displaysAsBook), a turn from the cover to the page of the
next spread in the same column (the second page from left to right, the third from right to
left) that keeps the point at the middle keeps the place.
"""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from source_tree import include_args

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['always-reveal', 'never-reveal', 'all-modes', 'top-only', 'pdf-top', 'any-side', 'parity'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='utf-8')
def method(signature):
    assert source.count(signature) == 1, signature
    start = source.index(signature)
    return source[start:source.index('\n}', start) + 2]
methods = '\n'.join(method(signature) for signature in (
    '- (void)keepHorizontalPositionDuring:', '- (BOOL)scrollingKeepsPage', '- (BOOL)isPageTurnFromScrolling:',
    '- (NSPoint)shownTopOfPage:', '- (void)revealCurrentPageBelowToolbar', '- (void)turnPageDuring:', '- (void)goToNextPage:',
    '- (void)goToPreviousPage:', '- (void)stepPageForward:'))
def mutate(old, new):
    global methods
    assert methods.count(old) == 1, old
    methods = methods.replace(old, new)
if args.mutation == 'always-reveal':
    mutate('    if (known && place(', '    if (NO && place(')
elif args.mutation == 'never-reveal':
    mutate('    }\n    [self revealCurrentPageBelowToolbar];\n}', '    }\n}')
elif args.mutation == 'all-modes':
    mutate('BOOL paginated = self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp;\n    // The place',
           'BOOL paginated = YES;\n    // The place')
elif args.mutation == 'top-only':
    mutate(' ||\n            (sameColumn && hypot(middleAfter.x - middleBefore.x, middleAfter.y - middleBefore.y) * fmax(self.scaleFactor, 0.01) < 1))', ')')
elif args.mutation == 'any-side':
    mutate('(sameColumn && hypot(', '(hypot(')
elif args.mutation == 'parity':
    # The count of pages that the third and fourth audits found wrong for a cover shown alone.
    mutate('BOOL sameColumn = fabs(columnAfter - columnBefore) < 1;',
           'BOOL sameColumn = self.displayMode != kPDFDisplayTwoUp || ((NSInteger)[self.document indexForPage:self.currentPage] % 2) == 0;')
elif args.mutation == 'pdf-top':
    mutate('return [self convertPoint:NSMakePoint(NSMidX(shown), NSMaxY(shown)) toPage:page];',
           'return NSMakePoint(0, NSMaxY([page boundsForBox:self.displayBox]));')

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TestAppKitIsolation.h"
#import "TSExternalPDFReload.h"
#import "TSPreviewHorizontalPosition.h"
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
// PDFKit as macOS 26 has it: a page turn in single and double page display keeps the place on the page.
@interface KeepingPDFKit : PDFView
@property BOOL keeps, keepsShownTop;
@end
static CGFloat TopBelowBand(PDFView *view);
static void PutTopBelowBand(PDFView *view, CGFloat below);
@implementation KeepingPDFKit
- (void)turn:(BOOL)forward {
    BOOL paginated = self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp;
    TSExternalPDFPosition place = TSExternalPDFCapture(self);
    CGFloat top = TopBelowBand(self);
    NSUInteger old = [self.document indexForPage:self.currentPage];
    if (forward) [super goToNextPage:nil]; else [super goToPreviousPage:nil];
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
- (void)stepPageForward:(BOOL)forward sender:(id)sender;
- (void)keepHorizontalPositionDuring:(void (NS_NOESCAPE ^)(void))navigation;
@end
@implementation PreviewView
METHODS
@end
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
// How far the top of the current page as shown lies below the bottom of the toolbar band, in points.
static CGFloat TopBelowBand(PDFView *view) {
    PDFPage *page = view.currentPage;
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
int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    if (@available(macOS 26.0, *)) {} else { printf("SKIP: no full-size Preview window before macOS 26\n"); return 0; }
    Toolbar *delegate = [Toolbar new];
    NSUInteger kept = 0;
    for (int kind = 0; kind < 3; kind++)
    for (NSNumber *mode in @[@(kPDFDisplaySinglePage), @(kPDFDisplayTwoUp), @(kPDFDisplaySinglePageContinuous)])
    for (NSNumber *macOS26 in @[@YES, @NO]) {
        BOOL paginated = mode.integerValue != kPDFDisplaySinglePageContinuous;
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
            backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"preview"]; toolbar.delegate = delegate; window.toolbar = toolbar;
        PreviewView *view = [[PreviewView alloc] initWithFrame:window.contentView.bounds];
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [window.contentView addSubview:view];
        view.keeps = macOS26.boolValue;
        view.keepsShownTop = kind == 1;
        // From page 4 the next page or spread is another one; in double page display from the spread of pages 3 and 4.
        NSUInteger start = mode.integerValue == kPDFDisplayTwoUp ? 2 : 3;
        view.document = MakePDF(kind); view.displayMode = mode.integerValue; view.scaleFactor = 1.5;
        [TSPreviewScrollerKeeper installInView:view];
        pump(.1);
        CGFloat band = NSHeight(window.contentView.frame) - NSMaxY(window.contentLayoutRect);
        check(band > 20, @"Fixture: the window has a toolbar band");
        // Where PDFKit alone puts the top of the next page in continuous display, the top of the
        // page before is put too: the place looks kept, but the new top is under the band.
        NSMutableArray<NSNumber *> *places = [@[@0, @-10, @-60, @-200] mutableCopy];
        if (!paginated) {
            [view goToPage:[view.document pageAtIndex:start]]; pump(.05);
            PutTopBelowBand(view, 0);
            [view plainTurn:YES]; pump(.05);
            CGFloat landing = TopBelowBand(view);
            if (landing < -1) [places addObject:@(landing)];
        }
        for (NSNumber *below in places)
        for (NSNumber *forward in @[@YES, @NO]) {
            [view goToPage:[view.document pageAtIndex:start]]; pump(.05);
            PutTopBelowBand(view, below.doubleValue);
            CGFloat before = TopBelowBand(view);
            NSUInteger middlePageBefore = 0, middlePageAfter = 0;
            NSPoint middleBefore = Middle(view, &middlePageBefore);
            NSUInteger page = [view.document indexForPage:view.currentPage];
            if (macOS26.boolValue) {
                if (forward.boolValue) [view goToNextPage:nil]; else [view goToPreviousPage:nil];
            } else
                [view stepPageForward:forward.boolValue sender:nil];
            pump(.05);
            CGFloat after = TopBelowBand(view);
            NSPoint middleAfter = Middle(view, &middlePageAfter);
            NSString *context = [NSString stringWithFormat:@"%@, mode %ld, %@, top %.2f below the band, %@ page",
                @[@"pages of one size", @"later pages turned round", @"later pages taller"][kind], (long)mode.integerValue, macOS26.boolValue ? @"PDFKit keeping the place" : @"this system's PDFKit",
                below.doubleValue, forward.boolValue ? @"next" : @"previous"];
            check([view.document indexForPage:view.currentPage] != page, [@"Fixture: the page turns; " stringByAppendingString:context]);
            check(fabs(before - below.doubleValue) < 1, [@"Fixture: the page top is placed; " stringByAppendingString:context]);
            // On this system's PDFKit, the place on a page turned round or of another height is
            // stepPageForward:'s, outside #96.
            if (paginated && (macOS26.boolValue || kind == 0)) {
                // PDFKit kept the top as shown or the point at the middle; macOS 26 itself keeps the first on
                // a page turned round, the stand-in the second.
                BOOL topKept = fabs(after - before) < 1.5;
                BOOL middleKept = middlePageAfter != middlePageBefore &&
                    hypot(middleAfter.x - middleBefore.x, middleAfter.y - middleBefore.y) < 1.5;
                check(topKept || middleKept, [NSString stringWithFormat:@"the turn keeps the place on the page (top %.1f -> %.1f, middle %.1f,%.1f -> %.1f,%.1f); %@",
                    before, after, middleBefore.x, middleBefore.y, middleAfter.x, middleAfter.y, context]);
                kept++;
            } else if (!paginated)
                check(after > -1 && after < 16, [NSString stringWithFormat:@"continuous display shows the top of the page right below the toolbar (%.1f); %@", after, context]);
        }
        view.document = nil;
        [window close];
    }
    // The left page of a spread to the right page of the next one.
    {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
            backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"preview"]; toolbar.delegate = delegate; window.toolbar = toolbar;
        PreviewView *view = [[PreviewView alloc] initWithFrame:window.contentView.bounds];
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [window.contentView addSubview:view];
        PDFDocument *pdf = [PDFDocument new];
        NSSize sizes[6] = {{600, 800}, {600, 800}, {600, 1000}, {600, 800}, {200, 800}, {1000, 800}};
        for (NSUInteger n = 0; n < 6; n++) {
            NSImage *image = [[NSImage alloc] initWithSize:sizes[n]];
            [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill((NSRect){NSZeroPoint, sizes[n]}); [image unlockFocus];
            PDFPage *page = [[PDFPage alloc] initWithImage:image];
            if (n == 2) page.rotation = 180;
            [pdf insertPage:page atIndex:n];
        }
        view.document = pdf; view.displayMode = kPDFDisplayTwoUp; view.scaleFactor = 1.5;
        [TSPreviewScrollerKeeper installInView:view];
        pump(.1);
        void (^place)(void) = ^{
            [view goToPage:[pdf pageAtIndex:2]]; pump(.05);
            PutTopBelowBand(view, -710);
            NSScrollView *scroll = view.documentView.enclosingScrollView;
            NSPoint origin = scroll.contentView.bounds.origin; origin.x = 178.25;
            [scroll.contentView scrollToPoint:origin]; [scroll reflectScrolledClipView:scroll.contentView]; pump(.05);
        };
        // PDFKit, with the place sideways kept on macOS 27, without the top shown below the band: the
        // middle lands on the right page of the next spread at the same coordinates.
        place();
        NSUInteger middlePageBefore = 0, middlePageAfter = 0;
        NSPoint middleBefore = Middle(view, &middlePageBefore);
        [view keepHorizontalPositionDuring:^{ [view plainTurn:YES]; }]; pump(.05);
        NSPoint middleAfter = Middle(view, &middlePageAfter);
        BOOL fixture = middlePageBefore == 2 && middlePageAfter == 5 &&
            hypot(middleAfter.x - middleBefore.x, middleAfter.y - middleBefore.y) < 1 && TopBelowBand(view) < -1;
        if (@available(macOS 27.0, *))
            check(fixture, [NSString stringWithFormat:@"Fixture: PDFKit takes the middle from page %lu to page %lu at %.2f,%.2f -> %.2f,%.2f, the top above the band (%.1f)",
                (unsigned long)middlePageBefore, (unsigned long)middlePageAfter, middleBefore.x, middleBefore.y, middleAfter.x, middleAfter.y, TopBelowBand(view)]);
        place();
        [view goToNextPage:nil]; pump(.05);
        if (fixture)
            check(TopBelowBand(view) > -1, [NSString stringWithFormat:@"a middle on the other side of the next spread is no kept place: its top shows below the toolbar (%.1f)", TopBelowBand(view)]);
        view.document = nil;
        [window close];
    }
    // The cover shown alone to the page in the same column of the next spread.
    for (NSNumber *rtl in @[@NO, @YES]) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
            backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"preview"]; toolbar.delegate = delegate; window.toolbar = toolbar;
        PreviewView *view = [[PreviewView alloc] initWithFrame:window.contentView.bounds];
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [window.contentView addSubview:view];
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
            check(fixture, [NSString stringWithFormat:@"Fixture: PDFKit keeps the middle from the cover to page %lu at %.2f,%.2f -> %.2f,%.2f",
                (unsigned long)middlePageAfter, middleBefore.x, middleBefore.y, middleAfter.x, middleAfter.y]);
        place();
        [view goToNextPage:nil]; pump(.05);
        NSPoint middleTurned = Middle(view, &middlePageAfter);
        if (fixture)
            check(middlePageAfter == column && hypot(middleTurned.x - middleBefore.x, middleTurned.y - middleBefore.y) < 1,
                  [NSString stringWithFormat:@"from the cover to the next spread the kept place stays (%@, %.2f,%.2f -> %.2f,%.2f)",
                   rtl.boolValue ? @"right to left" : @"left to right", middleBefore.x, middleBefore.y, middleTurned.x, middleTurned.y]);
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
