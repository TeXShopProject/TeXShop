#!/usr/bin/env python3
"""The band over the Preview of the single window: where it starts and where it ends (#93).

On macOS 26 and later AppKit parts the background of the band of the single window at the
trailing edge of the divider between the source and the Preview, and draws the line of the
toolbar item that follows the divider (NSTrackingSeparatorToolbarItem) at its leading edge.
With a divider wider than a point, the blur over the Preview on the right began some points
after the line, with a strip of the source's color between them. The keeper moves that line
to the trailing edge of the divider, with the Preview on either side, and leaves the other
separators of the toolbar where AppKit put them; a line moved before goes back once the
divider is gone. The view of the line is found by the name of its class
(NSSeparatorToolbarItemView), so a rename in a new macOS shows here.

Above the first page the keeper paints the window color down to the page, so that a light
gutter does not light the glass of the toolbar. In the single window the blur of TeXShop
covers the band, and painted down to the page, the color ended at the top of the page as it
scrolled up, in the middle of the buttons of the toolbar. There the band is either all
window color, while the first page lies below it, or all blur, once the page reaches into
it. A Preview of a window of its own keeps the color down to the page.

The production TSPreviewScrollerKeeper.m is compiled unchanged in stand-in windows with real
toolbars and PDF views. The windows are never ordered on screen, and no user settings are
read.
"""
import argparse, os, subprocess, tempfile
from pathlib import Path
from source_tree import include_args

MUTATIONS = {
    # The line stays at the leading edge of the divider.
    'line-not-moved': ('            view.layer.affineTransform = CGAffineTransformMakeTranslation(shift, 0);\n', ''),
    # A line moved before stays moved after the divider is gone.
    'line-kept-moved': ('            view.layer.affineTransform = CGAffineTransformIdentity;\n', ''),
    # Every line of the toolbar moves, not only the one at the divider between the source and the Preview.
    'every-separator': ('            if (fabs(NSMidX(onScreen) - divider.pointValue.x) < 2)\n', '            if (YES)\n'),
    # The line of a divider inside a side moves too.
    'inner-divider': ('            if (inside)\n                continue;\n', ''),
    # The line is not placed again after a fold, or after the toolbar is put together again.
    'not-after-turns': ('            TSAlignToolbarSeparators(weakWindow);\n', '            ;\n'),
    # The color ends at the top of the page in the single window too.
    'color-to-page': ('    if (ground && !ground.hidden && height < limit - 0.5)\n        height = 0;\n', ''),
    # The Preview window gets no band of its own, and the color goes down to the top of the
    # page in the middle of its toolbar.
    'preview-window-color-to-page': ('        ownWindow = [scroll.window isKindOfClass:NSClassFromString(@"TSPreviewWindow")];\n', ''),
    'separator-name': ('isEqualToString:@"NSSeparatorToolbarItemView"', 'isEqualToString:@"NSToolbarSeparatorView"'),
}
# The check each mutation is meant to break: a run that stops at another check does not count.
# Where the same check runs for several windows, the end of the message names the window.
EXPECTED = {
    'line-not-moved': "the line goes to the trailing edge of the divider, where the source's background meets the Preview's",
    'line-kept-moved': "with the first side folded away the line is where AppKit puts it",
    'every-separator': "the line of another divider stays where AppKit put it",
    'inner-divider': "the line of another divider stays where AppKit put it",
    'not-after-turns': "opened again, the line goes back to the trailing edge",
    'color-to-page': ("the band is all window color or all blur, never color down to the top of the page in the middle of the toolbar",
                      " in the single window"),
    'preview-window-color-to-page': ("the band is all window color or all blur, never color down to the top of the page in the middle of the toolbar",
                                     " in the Preview window"),
    'separator-name': "the line goes to the trailing edge of the divider, where the source's background meets the Preview's",
}
assert set(EXPECTED) == set(MUTATIONS)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
keeper = (root / 'Sources/Preview/TSPreviewScrollerKeeper.m').read_text(encoding='utf-8')
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    assert keeper.count(old) == 1, args.mutation
    keeper = keeper.replace(old, new, 1)
# The toolbar of the single window is put together again when the sides change places: the
# line of the new item is placed once AppKit has laid it out.
toolbar_source = (root / 'Sources/Windows/TSToolbarController.m').read_text(encoding='latin1')
start = toolbar_source.index('- (void) keepSidesInFullSplitToolbar')
body = toolbar_source[start:toolbar_source.index('\n}\n', start)]
if body.rstrip().splitlines()[-1].strip() != 'TSAlignToolbarSeparatorsSoon(fullSplitWindow);':
    raise SystemExit('FAIL: the toolbar put together again places the line at the divider once more')

program = r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import "TestAppKitIsolation.h"
#import "TSPreviewScrollerKeeper.h"
static int checks;
static void check(BOOL ok, NSString *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
    checks++;
}
// The window that shows the source and the Preview, as the keeper knows it by its class.
@interface TSFullSplitWindow : NSWindow
@end
@implementation TSFullSplitWindow
@end
// The Preview window, as the keeper knows it by its class.
@interface TSPreviewWindow : NSWindow
@end
@implementation TSPreviewWindow
@end
// A window of another kind, as a panel that shows a PDF.
@interface TSTestPlainWindow : NSWindow
@end
@implementation TSTestPlainWindow
@end
// The toolbar of the single window: items, the item that follows a divider inside the source,
// more items, the item that follows the divider between the source and the Preview, and more
// items; with the Preview on the left, the two items that follow dividers change places.
static NSSplitView *trackedSplit, *innerSplit;
static BOOL innerAfterSides;
@interface TSTestToolbarDelegate : NSObject <NSToolbarDelegate>
@end
@implementation TSTestToolbarDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    if (!trackedSplit)
        return @[@"TSTestA"];
    return innerAfterSides ? @[@"TSTestA", @"TSTestSides", @"TSTestB", @"TSTestInner", @"TSTestC"]
                           : @[@"TSTestA", @"TSTestInner", @"TSTestB", @"TSTestSides", @"TSTestC"];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarDefaultItemIdentifiers:toolbar]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)flag
{
    if ([identifier isEqual:@"TSTestSides"])
        return [NSTrackingSeparatorToolbarItem trackingSeparatorToolbarItemWithIdentifier:identifier splitView:trackedSplit dividerIndex:0];
    if ([identifier isEqual:@"TSTestInner"])
        return [NSTrackingSeparatorToolbarItem trackingSeparatorToolbarItemWithIdentifier:identifier splitView:innerSplit dividerIndex:0];
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
    return item;
}
@end
static TSTestToolbarDelegate *toolbarDelegate;
static PDFDocument *Document(void) {
    PDFDocument *document = [PDFDocument new];
    for (int i = 0; i < 3; i++) {
        PDFPage *page = [[PDFPage alloc] init];
        [page setBounds:NSMakeRect(0, 0, 612, 792) forBox:kPDFDisplayBoxMediaBox];
        [document insertPage:page atIndex:i];
    }
    return document;
}
static void Pump(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
static NSWindow *MakeWindow(Class windowClass) {
    NSWindow *window = [[windowClass alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 600)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    window.toolbarStyle = NSWindowToolbarStyleUnified;
    return window;
}
static void AddToolbar(NSWindow *window) {
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:[NSString stringWithFormat:@"TSBandEdgeTest-%p", window]];
    if (!toolbarDelegate) toolbarDelegate = [TSTestToolbarDelegate new];
    toolbar.delegate = toolbarDelegate;
    window.toolbar = toolbar;
}
static PDFView *AddPreview(NSView *container) {
    PDFView *pdf = [[PDFView alloc] initWithFrame:container.bounds];
    pdf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [container addSubview:pdf];
    pdf.document = Document();
    return pdf;
}
static void Lay(NSWindow *window, PDFView *pdf) {
    [window layoutIfNeeded];
    [window displayIfNeeded];
    TSPreviewViewDidLayout(pdf);
    Pump();
}
static NSArray<NSView *> *SeparatorLines(NSWindow *window) {
    NSMutableArray *found = [NSMutableArray array];
    NSMutableArray *stack = [NSMutableArray arrayWithObject:window.contentView.superview];
    while (stack.count) {
        NSView *view = stack.lastObject;
        [stack removeLastObject];
        if ([NSStringFromClass(view.class) isEqualToString:@"NSSeparatorToolbarItemView"])
            [found addObject:view];
        [stack addObjectsFromArray:view.subviews];
    }
    return found;
}
static CGFloat X(NSView *view) { return NSMidX([view convertRect:view.bounds toView:nil]); }
static CGFloat Shift(NSView *view) { return view.layer ? view.layer.affineTransform.tx : 0; }
// The window color above the first page: its height, or 0 when it is hidden.
static CGFloat ColorHeight(NSScrollView *scroll) {
    for (NSView *subview in scroll.subviews)
        if ([subview.className isEqualToString:@"TSPreviewToolbarShield"])
            return subview.hidden ? 0 : NSHeight(subview.frame);
    return 0;
}
// Scrolls down by a distance from the top of the document and notes the window color.
static CGFloat ColorAfterScroll(NSWindow *window, PDFView *pdf, NSPoint top, CGFloat down) {
    NSScrollView *scroll = pdf.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    [clip scrollToPoint:NSMakePoint(top.x, top.y + (scroll.documentView.isFlipped ? down : -down))];
    [scroll reflectScrolledClipView:clip];
    Lay(window, pdf);
    return ColorHeight(scroll);
}
int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        if (@available(macOS 26.0, *)) {} else { printf("SKIP: the band over the Preview of the single window comes with macOS 26\n"); return 0; }

        for (NSNumber *previewOnLeft in @[@NO, @YES]) {
            NSString *side = previewOnLeft.boolValue ? @"with the Preview on the left" : @"with the Preview on the right";
            NSWindow *window = MakeWindow(TSFullSplitWindow.class);
            NSSplitView *sides = [[NSSplitView alloc] initWithFrame:window.contentView.bounds];
            sides.vertical = YES;
            sides.dividerStyle = NSSplitViewDividerStyleThick;
            sides.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            NSSplitView *source = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 500, 600)];
            source.vertical = YES;
            [source addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 600)]];
            [source addSubview:[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 299, 600)]];
            innerSplit = source;
            NSView *previewSide = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 691, 600)];
            [sides addSubview:previewOnLeft.boolValue ? previewSide : source];
            [sides addSubview:previewOnLeft.boolValue ? source : previewSide];
            [window.contentView addSubview:sides];
            [sides adjustSubviews];
            trackedSplit = sides;
            innerAfterSides = previewOnLeft.boolValue;
            AddToolbar(window);
            PDFView *pdf = AddPreview(previewSide);
            [window layoutIfNeeded];
            [TSPreviewScrollerKeeper installInView:pdf];
            Lay(window, pdf);
            CGFloat thickness = sides.dividerThickness;
            check(thickness > 1, [NSString stringWithFormat:@"the divider is wider than a point (%.1f)", thickness]);
            NSView *first = sides.subviews[0];
            CGFloat leading = [sides convertRect:first.frame toView:nil].origin.x + NSWidth(first.frame);

            NSArray<NSView *> *lines = SeparatorLines(window);
            check(lines.count == 2, [NSString stringWithFormat:@"AppKit draws the lines of the items that follow dividers in views of the class NSSeparatorToolbarItemView (%lu) %@",
                                     (unsigned long)lines.count, side]);
            NSView *atDivider = nil, *other = nil;
            for (NSView *line in lines) {
                if (fabs(X(line) - leading) < 2) atDivider = line;
                else other = line;
            }
            check(atDivider != nil && other != nil, [NSString stringWithFormat:@"AppKit draws the line of the item that follows the divider at its leading edge %@", side]);
            check(fabs(Shift(atDivider) - thickness) < 0.01,
                  [NSString stringWithFormat:@"the line goes to the trailing edge of the divider, where the source's background meets the Preview's (%.1f, divider %.1f) %@",
                   Shift(atDivider), thickness, side]);
            check(fabs(Shift(other)) < 0.01, [NSString stringWithFormat:@"the line of another divider stays where AppKit put it (%.1f) %@", Shift(other), side]);
            Lay(window, pdf);
            check(fabs(Shift(atDivider) - thickness) < 0.01, [NSString stringWithFormat:@"the line is moved once, not again at each layout %@", side]);

            // A part of the Preview below the toolbar, as the lower part of a Preview split one above
            // the other, places its own band, of no height: the line stays where it is.
            {
                NSView *pane = source.subviews[1];
                PDFView *lower = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(pane.bounds), 200)];
                [pane addSubview:lower];
                lower.document = Document();
                [TSPreviewScrollerKeeper installInView:lower];
                Lay(window, lower);
                check(fabs(Shift(atDivider) - thickness) < 0.01,
                      [NSString stringWithFormat:@"a part below the toolbar leaves the line at the trailing edge (%.1f) %@", Shift(atDivider), side]);
                [lower removeFromSuperview];
            }

            // A side folded away by a drag: AppKit puts the line between the items, unmoved; the
            // side opened again moves it back to the trailing edge. The split view reports the
            // resize; nothing else places the line.
            for (NSNumber *foldFirst in @[@YES, @NO]) {
                CGFloat open = NSWidth(sides.subviews[0].frame);
                [sides setPosition:(foldFirst.boolValue ? 0 : NSWidth(sides.bounds)) ofDividerAtIndex:0];
                Pump();
                [window layoutIfNeeded];
                [window displayIfNeeded];
                Pump();
                for (NSView *line in SeparatorLines(window))
                    if (line != other)
                        check(fabs(Shift(line)) < 0.01, [NSString stringWithFormat:@"with the %@ side folded away the line is where AppKit puts it (%.1f) %@",
                                                         foldFirst.boolValue ? @"first" : @"second", Shift(line), side]);
                [sides setPosition:open ofDividerAtIndex:0];
                Pump();
                [window layoutIfNeeded];
                [window displayIfNeeded];
                Pump();
                NSView *reopened = nil;
                for (NSView *line in SeparatorLines(window))
                    if (fabs(X(line) - leading) < 2) reopened = line;
                check(reopened && fabs(Shift(reopened) - thickness) < 0.01,
                      [NSString stringWithFormat:@"opened again, the line goes back to the trailing edge (%.1f) %@", reopened ? Shift(reopened) : -1, side]);
                atDivider = reopened;
            }

            // The sides change places and the toolbar is put together again, as in the app.
            {
                NSView *a0 = sides.subviews[0], *a1 = sides.subviews[1];
                [a0 removeFromSuperview];
                [sides addSubview:a0 positioned:NSWindowAbove relativeTo:a1];
                [sides adjustSubviews];
                innerAfterSides = !innerAfterSides;
                NSToolbar *toolbar = window.toolbar;
                while (toolbar.items.count > 0)
                    [toolbar removeItemAtIndex:toolbar.items.count - 1];
                for (NSString *identifier in [toolbarDelegate toolbarDefaultItemIdentifiers:toolbar])
                    [toolbar insertItemWithItemIdentifier:identifier atIndex:toolbar.items.count];
                TSAlignToolbarSeparatorsSoon(window);
                Pump();
                [window layoutIfNeeded];
                [window displayIfNeeded];
                Pump();
                NSView *firstNow = sides.subviews[0];
                CGFloat leadingNow = [sides convertRect:firstNow.frame toView:nil].origin.x + NSWidth(firstNow.frame);
                NSView *lineNow = nil;
                for (NSView *line in SeparatorLines(window))
                    if (fabs(X(line) - leadingNow) < 2) lineNow = line;
                check(lineNow != nil && fabs(Shift(lineNow) - thickness) < 0.01,
                      [NSString stringWithFormat:@"after the sides change places the new line is at the trailing edge (%.1f) %@", lineNow ? Shift(lineNow) : -1, side]);
                // Back as before for the rest.
                [firstNow removeFromSuperview];
                [sides addSubview:firstNow positioned:NSWindowAbove relativeTo:sides.subviews[0]];
                [sides adjustSubviews];
                innerAfterSides = !innerAfterSides;
                while (toolbar.items.count > 0)
                    [toolbar removeItemAtIndex:toolbar.items.count - 1];
                for (NSString *identifier in [toolbarDelegate toolbarDefaultItemIdentifiers:toolbar])
                    [toolbar insertItemWithItemIdentifier:identifier atIndex:toolbar.items.count];
                Lay(window, pdf);
                for (NSView *line in SeparatorLines(window)) {
                    if (fabs(X(line) - leading) < 2) atDivider = line;
                    else other = line;
                }
            }

            // The Preview goes to a window of its own: the line goes back.
            [pdf removeFromSuperview];
            NSWindow *own = MakeWindow(TSPreviewWindow.class);
            [own.contentView addSubview:pdf];
            pdf.frame = own.contentView.bounds;
            Lay(own, pdf);
            [pdf removeFromSuperview];
            [previewSide addSubview:pdf];
            pdf.frame = previewSide.bounds;
            Lay(window, pdf);
            check(fabs(Shift(atDivider) - thickness) < 0.01, [NSString stringWithFormat:@"back next to the source the line is at the trailing edge again %@", side]);
            [sides removeFromSuperview];
            [window.contentView addSubview:pdf];
            pdf.frame = window.contentView.bounds;
            Lay(window, pdf);
            check(fabs(Shift(atDivider)) < 0.01, [NSString stringWithFormat:@"without the divider the line goes back where AppKit put it (%.1f) %@", Shift(atDivider), side]);
        }
        trackedSplit = innerSplit = nil;

        // The window color above the first page, scrolled up step by step under the band.
        // The Preview window blurs its band as the single window does (TSPreviewBandGround);
        // a window of another kind keeps the color down to the top of the page.
        for (Class windowClass in @[TSFullSplitWindow.class, TSPreviewWindow.class, TSTestPlainWindow.class]) {
            BOOL single = windowClass == TSFullSplitWindow.class;
            BOOL blurred = single || windowClass == TSPreviewWindow.class;
            NSString *which = single ? @"in the single window" : blurred ? @"in the Preview window" : @"in another kind of window";
            NSWindow *window = MakeWindow(windowClass);
            AddToolbar(window);
            PDFView *pdf = AddPreview(window.contentView);
            [window layoutIfNeeded];
            [TSPreviewScrollerKeeper installInView:pdf];
            pdf.autoScales = NO;
            pdf.scaleFactor = 2;
            Lay(window, pdf);
            NSScrollView *scroll = pdf.documentView.enclosingScrollView;
            CGFloat band = window.contentView.safeAreaInsets.top;
            check(band > 20, @"the window runs its content under a band");
            {
                NSClipView *clip = scroll.contentView;
                NSRect bounds = clip.bounds;
                bounds.origin.y = scroll.documentView.isFlipped ? -1e6 : 1e6;
                [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
                [scroll reflectScrolledClipView:clip];
                Lay(window, pdf);
            }
            NSPoint top = scroll.contentView.bounds.origin;
            CGFloat atTop = ColorHeight(scroll);
            check(fabs(atTop - band) < 0.5, [NSString stringWithFormat:@"at the top of the document the window color covers the band (%.1f, band %.1f) %@", atTop, band, which]);
            int full = 0, part = 0, none = 0;
            for (CGFloat down = 0; down <= band + 80; down += 2) {
                CGFloat height = ColorAfterScroll(window, pdf, top, down);
                if (height < 0.5) none++;
                else if (height > band - 0.5) full++;
                else part++;
            }
            check(full > 0 && none > 0, [NSString stringWithFormat:@"the first page scrolls up into the band and beyond (%d covered, %d not) %@", full, none, which]);
            if (blurred)
                check(part == 0, [NSString stringWithFormat:@"the band is all window color or all blur, never color down to the top of the page in the middle of the toolbar (%d) %@", part, which]);
            else
                check(part > 0, [NSString stringWithFormat:@"the color goes down to the top of the page as before (%d) %@", part, which]);
        }
        printf("PASS: %d checks of the band over the Preview of the single window\n", checks);
    }
    return 0;
}
'''
with tempfile.TemporaryDirectory(prefix='texshop-band-edge-') as temp:
    temp = Path(temp)
    (temp / 'test.m').write_text(program, encoding='utf-8')
    (temp / 'TSPreviewScrollerKeeper.m').write_text(keeper, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-I', str(root / 'Tests'), *include_args(root),
                    '-framework', 'Cocoa', '-framework', 'Quartz', str(temp / 'test.m'),
                    str(temp / 'TSPreviewScrollerKeeper.m'), '-o', str(temp / 'test')], check=True)
    home = temp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(temp / 'test')], capture_output=True, text=True, timeout=120,
                            env=dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home)))
    if args.mutation:
        failures = [line for line in result.stderr.splitlines() if line.startswith('FAIL: ')]
        expected = EXPECTED[args.mutation]
        start, end = expected if isinstance(expected, tuple) else (expected, '')
        assert result.returncode == 1 and failures and failures[-1].startswith('FAIL: ' + start) and failures[-1].endswith(end), \
            'the mutation did not break its check: ' + result.stdout + result.stderr
        print('PASS: detected', args.mutation)
    elif result.returncode:
        raise SystemExit(result.stdout + result.stderr)
    else:
        print(result.stdout, end='')
