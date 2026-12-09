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
  macOS 26 a little below it.

macOS 26 keeps the place to the pixel, half a point apart at twice the scale.

Mutations: 'always-reveal' shows the top of every turned page below the toolbar, as 6.00
did; 'never-reveal' leaves the top of the page in continuous display under the toolbar.
"""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from source_tree import include_args

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['always-reveal', 'never-reveal'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='utf-8')
def method(signature):
    assert source.count(signature) == 1, signature
    start = source.index(signature)
    return source[start:source.index('\n}', start) + 2]
methods = '\n'.join(method(signature) for signature in (
    '- (void)keepHorizontalPositionDuring:', '- (BOOL)scrollingKeepsPage', '- (BOOL)isPageTurnFromScrolling:',
    '- (void)revealCurrentPageBelowToolbar', '- (void)turnPageDuring:', '- (void)goToNextPage:',
    '- (void)goToPreviousPage:', '- (void)stepPageForward:'))
def mutate(old, new):
    global methods
    assert methods.count(old) == 1, old
    methods = methods.replace(old, new)
if args.mutation == 'always-reveal':
    mutate('fabs(after - before) < 1)\n        return;', 'NO)\n        return;')
elif args.mutation == 'never-reveal':
    mutate('        return;\n    [self revealCurrentPageBelowToolbar];\n}', '        return;\n}')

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
@property BOOL keeps;
@end
@implementation KeepingPDFKit
- (void)turn:(BOOL)forward {
    BOOL paginated = self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp;
    TSExternalPDFPosition place = TSExternalPDFCapture(self);
    NSUInteger old = [self.document indexForPage:self.currentPage];
    if (forward) [super goToNextPage:nil]; else [super goToPreviousPage:nil];
    if (!self.keeps || !paginated) return;
    place.pageIndex = place.pageIndex + [self.document indexForPage:self.currentPage] - old;
    TSExternalPDFRestore(self, place);
}
- (void)goToNextPage:(id)sender { [self turn:YES]; }
- (void)goToPreviousPage:(id)sender { [self turn:NO]; }
@end
@interface PreviewView : KeepingPDFKit
- (void)stepPageForward:(BOOL)forward sender:(id)sender;
@end
@implementation PreviewView
METHODS
@end
static PDFDocument *MakePDF(void) {
    PDFDocument *pdf = [PDFDocument new];
    for (NSUInteger n = 0; n < 6; n++) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600, 800)];
        [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, 600, 800)); [image unlockFocus];
        [pdf insertPage:[[PDFPage alloc] initWithImage:image] atIndex:n];
    }
    return pdf;
}
// How far the top of the current page lies below the bottom of the toolbar band, in points.
static CGFloat TopBelowBand(PDFView *view) {
    PDFPage *page = view.currentPage;
    NSPoint top = [view convertPoint:[view convertPoint:NSMakePoint(0, NSMaxY([page boundsForBox:view.displayBox])) fromPage:page] toView:nil];
    return NSMaxY(view.window.contentLayoutRect) - top.y;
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
        view.document = MakePDF(); view.displayMode = mode.integerValue; view.scaleFactor = 1.5;
        [TSPreviewScrollerKeeper installInView:view];
        pump(.1);
        CGFloat band = NSHeight(window.contentView.frame) - NSMaxY(window.contentLayoutRect);
        check(band > 20, @"Fixture: the window has a toolbar band");
        for (NSNumber *below in @[@0, @-10, @-60, @-200])
        for (NSNumber *forward in @[@YES, @NO]) {
            [view goToPage:[view.document pageAtIndex:2]]; pump(.05);
            PutTopBelowBand(view, below.doubleValue);
            CGFloat before = TopBelowBand(view);
            NSUInteger page = [view.document indexForPage:view.currentPage];
            if (macOS26.boolValue) {
                if (forward.boolValue) [view goToNextPage:nil]; else [view goToPreviousPage:nil];
            } else
                [view stepPageForward:forward.boolValue sender:nil];
            pump(.05);
            CGFloat after = TopBelowBand(view);
            NSString *context = [NSString stringWithFormat:@"mode %ld, %@, top %.0f below the band, %@ page",
                (long)mode.integerValue, macOS26.boolValue ? @"PDFKit keeping the place" : @"this system's PDFKit",
                below.doubleValue, forward.boolValue ? @"next" : @"previous"];
            check([view.document indexForPage:view.currentPage] != page, [@"Fixture: the page turns; " stringByAppendingString:context]);
            check(fabs(before - below.doubleValue) < 1, [@"Fixture: the page top is placed; " stringByAppendingString:context]);
            if (paginated) {
                check(fabs(after - before) < 1.5, [NSString stringWithFormat:@"the turn keeps the place on the page (%.1f -> %.1f); %@", before, after, context]);
                kept++;
            } else
                check(after > -1 && after < 16, [NSString stringWithFormat:@"continuous display shows the top of the page right below the toolbar (%.1f); %@", after, context]);
        }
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
