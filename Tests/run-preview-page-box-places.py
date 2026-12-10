#!/usr/bin/env python3
"""Places the Preview goes to in the box it shows (Preview › Page Box), below the toolbar band.

The production goToDestination: and revealSelectionBelowToolbar of MyPDFKitView run in a hidden
window with a toolbar and a full-size content view, as the Preview window has on macOS 26 and
later, with TSPreviewScrollerKeeper.m. The pages have a TrimBox inside the MediaBox; TrimBox is
shown, in continuous display at 200%:
- a link with a height given puts that height right below the band, whether PDFKit left it under
  the band or lower down; a height above the TrimBox goes to the top of the TrimBox;
- a link without a height keeps PDFKit's place, with the top of the TrimBox no higher than the band;
- a SyncTeX result (scrollSyncSelectionToVisible:, and showSyncResult:onPage: for the ways of
  syncing that only go to the page) goes right below the band, in the TrimBox or one above it at
  the top of the TrimBox; showSyncResult:onPage: brings a result off to the side, or the edge of
  the TrimBox nearest to a result left of it, into view; in a lower part of a split window, which
  no band lies over, a result goes to the top of the part;
- a Find result in the TrimBox stays where PDFKit showed it; one above the TrimBox goes to the top
  of the TrimBox, right below the band.
Mutations: 'reveal-only' uses the earlier correction for a height given (only a place under the
band moves); 'no-clamp' takes the destination's own height above the box; 'sync-reveal' shows a
SyncTeX result as a Find result; 'find-put-always' puts every Find result below the band;
'sync-no-box' leaves a result outside the box where PDFKit put it; 'page-sync-no-put' leaves a
result of the ways that only go to the page at the top of the page; 'page-sync-no-side' does not
scroll sideways; 'side-unclamped' scrolls sideways only to a result in the box; 'no-band-stays'
leaves a part without a band as PDFKit put it.
"""
import argparse, os, subprocess, sys, tempfile
from pathlib import Path
from source_tree import include_args

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['reveal-only', 'no-clamp', 'sync-reveal', 'find-put-always', 'sync-no-box', 'page-sync-no-put', 'page-sync-no-side', 'side-unclamped', 'no-band-stays'])
args = parser.parse_args()
keeper_mutation = None
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='utf-8')
def method(signature):
    assert source.count(signature) == 1, signature
    start = source.index(signature)
    return source[start:source.index('\n}', start) + 2]
methods = '\n'.join(method(s) for s in ('- (NSPoint)shownTopOfPage:', '- (void)goToDestination:', '- (void)revealSelectionBelowToolbar',
    'static NSRect TSSyncResultInBox(', '- (void)putSyncResult:', '- (void)scrollSyncSelectionToVisible:', '- (void)showSyncResult:', '- (void)scrollSelectionToVisible:'))
def mutate(old, new):
    global methods
    assert methods.count(old) == 1, old
    methods = methods.replace(old, new)
if args.mutation == 'reveal-only':
    mutate('    } else\n        TSPreviewPutBelowToolbar(self, page, target);', '    } else\n        TSPreviewRevealBelowToolbar(self, page, target);')
elif args.mutation == 'no-clamp':
    mutate('NSPoint target = TSPageBoxPointInBox(NSMakePoint(hasX ? point.x : top.x, hasY ? point.y : top.y), box);',
           'NSPoint target = NSMakePoint(hasX ? point.x : top.x, hasY ? point.y : top.y);')
elif args.mutation == 'sync-reveal':
    mutate('    if (self.showingSyncResult)\n        [self putSyncResult:bounds onPage:page];\n    else if', '    if')
elif args.mutation == 'find-put-always':
    mutate('    else if (NSEqualPoints(corner, inBox))\n        TSPreviewRevealBelowToolbar(self, page, corner);',
           '    else if (NSEqualPoints(corner, inBox))\n        TSPreviewPutBelowToolbar(self, page, corner);')
elif args.mutation == 'sync-no-box':
    mutate('        TSPreviewPutBelowToolbar(self, page, inBox);', '        TSPreviewRevealBelowToolbar(self, page, corner);')
    mutate('    NSRect inBox = NSIntersectionRect(rect, box);\n    if (NSWidth(inBox) <= 0', '    NSRect inBox = rect;\n    if (NSWidth(inBox) <= 0')
elif args.mutation == 'page-sync-no-put':
    mutate('    [self putSyncResult:rect onPage:page];\n    NSScrollView', '    NSScrollView')
elif args.mutation == 'side-unclamped':
    mutate('    NSRect shown = [clip convertRect:[self convertRect:TSSyncResultInBox(rect, box) fromPage:page] fromView:self];',
           '    if (NSIsEmptyRect(NSIntersectionRect(rect, box))) return;\n    NSRect shown = [clip convertRect:[self convertRect:TSSyncResultInBox(rect, box) fromPage:page] fromView:self];')
elif args.mutation == 'no-band-stays':
    keeper_mutation = ('    if (below < 1)\n        below = 0;\n    CGFloat distance', '    if (below < 1)\n        return;\n    CGFloat distance')
elif args.mutation == 'page-sync-no-side':
    mutate('x, width, margin);\n    if (isfinite(origin) && fabs(origin - x) > 0.5) TSPreviewScrollHorizontally(scroll, origin);', 'x, width, margin);')

program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewHorizontalPosition.h"
#import "TSPageBoxGeometry.h"
#import "TSPreviewScrollerKeeper.h"
static NSUInteger checks, failures;
static void check(BOOL ok, NSString *message) { checks++; if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", message.UTF8String); } }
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
#define NEW_PDF_FIT_TO_CONTENT_WIDTH 6
@interface PreviewView : PDFView { @public int resizeOption; }
@property (nonatomic) BOOL showingSyncResult;
- (void)revealSelectionBelowToolbar;
- (void)scrollSyncSelectionToVisible:(id)sender;
- (void)showSyncResult:(NSRect)rect onPage:(PDFPage *)page;
@end
@implementation PreviewView
- (void)keepContentWidthPlaceDuring:(void (NS_NOESCAPE ^)(void))navigation { navigation(); }
METHODS
@end
// How far a point of a page lies below the bottom of the toolbar band, in points.
static CGFloat BelowBand(PDFView *view, PDFPage *page, NSPoint point) {
    NSPoint shown = [view convertPoint:[view convertPoint:point fromPage:page] toView:nil];
    return NSMaxY(view.window.contentLayoutRect) - shown.y;
}
static void ScrollBy(PDFView *view, CGFloat down) {
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    NSPoint origin = clip.bounds.origin;
    origin.y += (clip.isFlipped ? 1 : -1) * down / scroll.magnification;
    [clip scrollToPoint:origin]; [scroll reflectScrolledClipView:clip]; pump(.05);
}
int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    if (@available(macOS 26.0, *)) {} else { printf("SKIP: no full-size Preview window before macOS 26\n"); return 0; }
    Toolbar *delegate = [Toolbar new];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 600)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"preview"]; toolbar.delegate = delegate; window.toolbar = toolbar;
    PreviewView *view = [[PreviewView alloc] initWithFrame:window.contentView.bounds];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [window.contentView addSubview:view];
    PDFDocument *pdf = [PDFDocument new];
    for (NSUInteger n = 0; n < 4; n++) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(400, 500)];
        [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0, 0, 400, 500)); [image unlockFocus];
        PDFPage *page = [[PDFPage alloc] initWithImage:image];
        [page setBounds:NSMakeRect(40, 40, 320, 410) forBox:kPDFDisplayBoxTrimBox];
        [pdf insertPage:page atIndex:n];
    }
    view.document = pdf; view.displayMode = kPDFDisplaySinglePageContinuous; view.displayBox = kPDFDisplayBoxTrimBox;
    view.autoScales = NO; view.scaleFactor = 2;
    [TSPreviewScrollerKeeper installInView:view];
    pump(.2);
    PDFPage *page = [pdf pageAtIndex:1];
    CGFloat band = NSHeight(window.contentView.frame) - NSMaxY(window.contentLayoutRect);
    check(band > 20, @"Fixture: the window has a toolbar band");
    // A height given, inside the TrimBox (top at 450): right below the band.
    for (NSNumber *y in @[@440, @300, @200]) {
        [view goToDestination:[[PDFDestination alloc] initWithPage:page atPoint:NSMakePoint(100, y.doubleValue)]]; pump(.05);
        CGFloat below = BelowBand(view, page, NSMakePoint(100, y.doubleValue));
        check(fabs(below) < 1.5, [NSString stringWithFormat:@"a link to height %@ puts it right below the band (%.1f below)", y, below]);
    }
    // A height above the TrimBox: the top of the TrimBox right below the band.
    [view goToDestination:[[PDFDestination alloc] initWithPage:page atPoint:NSMakePoint(100, 480)]]; pump(.05);
    CGFloat top = BelowBand(view, page, NSMakePoint(100, 450));
    check(fabs(top) < 1.5, [NSString stringWithFormat:@"a link above the TrimBox puts the top of the TrimBox right below the band (%.1f below)", top]);
    // Without a height: the top of the TrimBox is not under the band.
    [view goToDestination:[[PDFDestination alloc] initWithPage:page atPoint:NSMakePoint(kPDFDestinationUnspecifiedValue, kPDFDestinationUnspecifiedValue)]]; pump(.05);
    top = BelowBand(view, page, NSMakePoint(100, 450));
    check(top > -1 && top < 40, [NSString stringWithFormat:@"a link without a height shows the top of the TrimBox below the band (%.1f below)", top]);
    // The results: lines of text drawn on page 2.
    PDFDocument *text = [[PDFDocument alloc] initWithData:[NSData dataWithContentsOfFile:@(getenv("TEXT_PDF"))]];
    view.document = text; view.displayBox = kPDFDisplayBoxTrimBox; view.scaleFactor = 2; pump(.1);
    PDFPage *textPage = [text pageAtIndex:1];
    PDFSelection *line = [text findString:@"Inside" withOptions:0].firstObject;
    check(line != nil && line.pages.firstObject == textPage, @"Fixture: the text inside the TrimBox is found on page 2");
    NSRect bounds = [line boundsForPage:textPage];
    NSPoint corner = NSMakePoint(NSMinX(bounds), NSMaxY(bounds));
    PDFSelection *bleed = [text findString:@"Bleed" withOptions:0].firstObject;
    check(bleed != nil && bleed.pages.firstObject == textPage, @"Fixture: the text above the TrimBox is found on page 2");
    // Find: a result in the TrimBox stays where PDFKit showed it, here low in the view.
    [view goToDestination:[[PDFDestination alloc] initWithPage:textPage atPoint:NSMakePoint(100, 440)]]; pump(.05);
    CGFloat before = BelowBand(view, textPage, corner);
    view.currentSelection = line;
    // Our step after PDFKit's scroll, which itself moves the result as it likes.
    [view revealSelectionBelowToolbar]; pump(.05);
    CGFloat after = BelowBand(view, textPage, corner);
    check(before > 50 && fabs(after - before) < 1, [NSString stringWithFormat:@"a Find result in the TrimBox stays where it was shown (%.1f -> %.1f)", before, after]);
    // Find: a result above the TrimBox (in the bleed): the top of the TrimBox right below the band.
    [view goToDestination:[[PDFDestination alloc] initWithPage:textPage atPoint:NSMakePoint(100, 200)]]; pump(.05);
    view.currentSelection = bleed;
    [view scrollSelectionToVisible:nil]; pump(.05);
    top = BelowBand(view, textPage, NSMakePoint(100, 450));
    check(fabs(top) < 1.5, [NSString stringWithFormat:@"a Find result above the TrimBox puts the top of the TrimBox right below the band (%.1f below)", top]);
    // SyncTeX: a result in the TrimBox right below the band, from above and from below it.
    for (NSNumber *from in @[@440, @200]) {
        [view goToDestination:[[PDFDestination alloc] initWithPage:textPage atPoint:NSMakePoint(100, from.doubleValue)]]; pump(.05);
        view.currentSelection = line;
        [view scrollSyncSelectionToVisible:nil]; pump(.05);
        CGFloat below = BelowBand(view, textPage, corner);
        check(fabs(below) < 1.5, [NSString stringWithFormat:@"a SyncTeX result in the TrimBox goes right below the band, from height %@ (%.1f below)", from, below]);
        check(!view.showingSyncResult, @"the SyncTeX state is over after the result is shown");
    }
    // SyncTeX: a result above the TrimBox: the top of the TrimBox right below the band.
    [view goToDestination:[[PDFDestination alloc] initWithPage:textPage atPoint:NSMakePoint(100, 200)]]; pump(.05);
    view.currentSelection = bleed;
    [view scrollSyncSelectionToVisible:nil]; pump(.05);
    top = BelowBand(view, textPage, NSMakePoint(100, 450));
    check(fabs(top) < 1.5, [NSString stringWithFormat:@"a SyncTeX result above the TrimBox puts the top of the TrimBox right below the band (%.1f below)", top]);
    view.currentSelection = nil;
    // The ways of syncing that only go to the page: the result right below the band.
    [view goToPage:textPage]; pump(.05);
    [view showSyncResult:bounds onPage:textPage]; pump(.05);
    CGFloat below = BelowBand(view, textPage, corner);
    check(fabs(below) < 1.5, [NSString stringWithFormat:@"a result of a way of syncing that only goes to the page goes right below the band (%.1f below)", below]);
    [view goToPage:textPage]; pump(.05);
    [view showSyncResult:[bleed boundsForPage:textPage] onPage:textPage]; pump(.05);
    top = BelowBand(view, textPage, NSMakePoint(100, 450));
    check(fabs(top) < 1.5, [NSString stringWithFormat:@"such a result above the TrimBox puts the top of the TrimBox right below the band (%.1f below)", top]);
    // Off to the side, at 400%: brought into view sideways.
    view.scaleFactor = 4; pump(.1);
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    [clip scrollToPoint:NSMakePoint(NSMaxX(view.documentView.bounds) - NSWidth(clip.bounds), NSMinY(clip.bounds))];
    [scroll reflectScrolledClipView:clip]; pump(.05);
    NSRect shown = [clip convertRect:[view convertRect:bounds fromPage:textPage] fromView:view];
    check(NSMinX(shown) < NSMinX(clip.bounds), @"Fixture: the result lies off to the left at 400%");
    [view showSyncResult:bounds onPage:textPage]; pump(.05);
    shown = [clip convertRect:[view convertRect:bounds fromPage:textPage] fromView:view];
    check(NSMinX(shown) >= NSMinX(clip.bounds) - 0.5 && NSMaxX(shown) <= NSMaxX(clip.bounds) + 0.5,
          [NSString stringWithFormat:@"a result off to the side is brought into view sideways (%@ in %@)", NSStringFromRect(shown), NSStringFromRect(clip.bounds)]);
    // Left of the TrimBox at 400%: the edge of the TrimBox nearest to it is brought into view sideways.
    [clip scrollToPoint:NSMakePoint(NSMaxX(view.documentView.bounds) - NSWidth(clip.bounds), NSMinY(clip.bounds))];
    [scroll reflectScrolledClipView:clip]; pump(.05);
    [view showSyncResult:NSMakeRect(5, 300, 20, 12) onPage:textPage]; pump(.05);
    NSPoint trimEdge = [clip convertPoint:[view convertPoint:NSMakePoint(40, 312) fromPage:textPage] fromView:view];
    check(trimEdge.x >= NSMinX(clip.bounds) - 0.5 && trimEdge.x <= NSMaxX(clip.bounds) + 0.5,
          [NSString stringWithFormat:@"a result left of the TrimBox brings the edge of the TrimBox into view sideways (%.1f in %@)", trimEdge.x, NSStringFromRect(clip.bounds)]);
    below = BelowBand(view, textPage, NSMakePoint(40, 312));
    check(fabs(below) < 1.5, [NSString stringWithFormat:@"and puts it right below the band (%.1f below)", below]);
    // A lower part of a split window, which no band lies over: at the top of the part.
    view.scaleFactor = 2;
    [view setFrame:NSMakeRect(0, 300, NSWidth(window.contentView.bounds), 300)];
    PreviewView *lower = [[PreviewView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(window.contentView.bounds), 280)];
    [window.contentView addSubview:lower];
    lower.document = text; lower.displayMode = kPDFDisplaySinglePageContinuous; lower.displayBox = kPDFDisplayBoxCropBox;
    lower.autoScales = NO; lower.scaleFactor = 2;
    [TSPreviewScrollerKeeper installInView:lower];
    pump(.2);
    NSRect lowerShown = [lower convertRect:lower.bounds toView:nil];
    check(NSMaxY(lowerShown) < NSMaxY(window.contentLayoutRect) - 10, @"Fixture: no band lies over the lower part");
    // From the top of the result, in points below the top of the lower part.
    CGFloat (^belowTop)(NSPoint) = ^CGFloat(NSPoint point) {
        NSScrollView *lowerScroll = lower.documentView.enclosingScrollView;
        NSPoint shownPoint = [lower convertPoint:[lower convertPoint:point fromPage:textPage] toView:nil];
        return NSMaxY([lowerScroll convertRect:lowerScroll.bounds toView:nil]) - shownPoint.y;
    };
    for (NSNumber *from in @[@480, @150]) {
        [lower goToDestination:[[PDFDestination alloc] initWithPage:textPage atPoint:NSMakePoint(100, from.doubleValue)]]; pump(.05);
        lower.currentSelection = line;
        [lower scrollSyncSelectionToVisible:nil]; pump(.05);
        CGFloat top = belowTop(corner);
        check(fabs(top) < 1.5, [NSString stringWithFormat:@"in the lower part, a SyncTeX result goes to its top, from height %@ (%.1f below)", from, top]);
        [lower goToDestination:[[PDFDestination alloc] initWithPage:textPage atPoint:NSMakePoint(100, from.doubleValue)]]; pump(.05);
        lower.currentSelection = nil;
        [lower showSyncResult:bounds onPage:textPage]; pump(.05);
        top = belowTop(corner);
        check(fabs(top) < 1.5, [NSString stringWithFormat:@"in the lower part, a result given by its rectangle goes to its top, from height %@ (%.1f below)", from, top]);
    }
    lower.document = nil;
    view.document = nil;
    [window close];
    if (failures) { fprintf(stderr, "FAIL: %lu of %lu checks\n", (unsigned long)failures, (unsigned long)checks); return 1; }
    printf("PASS: links and SyncTeX results go to places in the TrimBox shown, below the toolbar (%lu checks)\n", (unsigned long)checks);
}
return 0; }
'''.replace('METHODS', methods)

def text_pdf(path):
    # Four pages 400 by 500 with TrimBox 40 40 360 450; page 2 has "Inside" at height 300 and
    # "Bleed" at height 470, above the TrimBox.
    objs = []
    def add(b): objs.append(b); return len(objs)
    font = add(b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>')
    contents = []
    for n in range(4):
        s = (b'BT /F1 12 Tf 100 300 Td (Inside) Tj ET BT /F1 12 Tf 100 470 Td (Bleed) Tj ET' if n == 1 else b'')
        contents.append(add(b'<< /Length %d >>\nstream\n' % len(s) + s + b'\nendstream'))
    pages_id = len(objs) + 5
    kids = [add(f'<< /Type /Page /Parent {pages_id} 0 R /MediaBox [0 0 400 500] /TrimBox [40 40 360 450] /Contents {c} 0 R '
                f'/Resources << /Font << /F1 {font} 0 R >> >> >>'.encode()) for c in contents]
    assert add(('<< /Type /Pages /Count 4 /Kids [%s] >>' % ' '.join(f'{k} 0 R' for k in kids)).encode()) == pages_id
    catalog = add(f'<< /Type /Catalog /Pages {pages_id} 0 R >>'.encode())
    out = bytearray(b'%PDF-1.4\n'); offsets = []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out)); out += b'%d 0 obj\n' % i + o + b'\nendobj\n'
    xref = len(out); out += b'xref\n0 %d\n0000000000 65535 f \n' % (len(objs) + 1)
    out += b''.join(b'%010d 00000 n \n' % o for o in offsets)
    out += b'trailer << /Size %d /Root %d 0 R >>\nstartxref\n%d\n%%%%EOF\n' % (len(objs) + 1, catalog, xref)
    Path(path).write_bytes(bytes(out))

with tempfile.TemporaryDirectory(prefix='texshop-page-box-places-') as directory:
    temp = Path(directory)
    (temp / 'home' / 'Library' / 'Preferences').mkdir(parents=True)
    (temp / 'tmp').mkdir()
    (temp / 'test.m').write_text(program)
    keeper = (root / 'Sources/Preview/TSPreviewScrollerKeeper.m').read_text(encoding='utf-8')
    if keeper_mutation:
        assert keeper.count(keeper_mutation[0]) == 1, keeper_mutation[0]
        keeper = keeper.replace(*keeper_mutation)
    (temp / 'TSPreviewScrollerKeeper.m').write_text(keeper, encoding='utf-8')
    text_pdf(temp / 'text.pdf')
    subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-mmacosx-version-min=14.6', '-w', '-fobjc-arc',
                    '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit', *include_args(root), str(temp / 'test.m'),
                    str(temp / 'TSPreviewScrollerKeeper.m'), '-o', str(temp / 'test')], check=True)
    result = subprocess.run([str(temp / 'test')], timeout=300,
                   env=dict(os.environ, HOME=str(temp / 'home'), CFFIXED_USER_HOME=str(temp / 'home'), TMPDIR=str(temp / 'tmp'),
                            TEXT_PDF=str(temp / 'text.pdf')))
    sys.exit(result.returncode)
