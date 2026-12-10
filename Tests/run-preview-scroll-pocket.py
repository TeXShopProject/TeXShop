#!/usr/bin/env python3
"""AppKit's blur under the band over the Preview of the single window (macOS 26 and later, #74).

In full screen AppKit gives the Preview's blur under the band (a view of the class
NSScrollPocket) the height of the toolbar's own window, so it hangs 16 points below the
band, while the source's blur ends with the band. TeXShop hides a blur longer than the
band in the single window and paints the band in the window's color instead, so the
Preview and the source end at the same height. No public interface sets the height of
that blur; finding it by the name of its class is kept on purpose
(Documentation/macOS-resources.md).

When the menu bar comes down at the top of the screen, the toolbar's own window comes
down with it, over the pages, while the Preview keeps its insets. With the blur hidden,
the pages showed through the lowered toolbar (RC6 real-device check, macOS 27.2). The
color under the band over the source lies in the row of the toolbar in that window, so it
comes down with the toolbar; the keeper puts the window color over the width of the
Preview into that row too, right below the items. Painted in the Preview's own window
after each move of the toolbar's window, the color came late (RC6 build 3204).

The test checks that AppKit still puts a view of that class into the scroll view of a
PDF view under a toolbar, so that a rename in a new macOS shows here, that the
keeper hides a blur longer than the band only in the single window and shows it again
when it fits, and that in a single window made to report full screen the window color is
put into the row of a stand-in for the toolbar's window, below the items, over the width
of the Preview, follows a change of that width, comes down with the window, and is taken
away again with the toolbar hidden and out of full screen, while the band in the
Preview's window keeps its height. A Preview of a window of its own gets none. The
windows are never ordered on screen.
"""
import argparse, os, subprocess, tempfile
from pathlib import Path
from source_tree import include_args

MUTATIONS = {
    # The blur longer than the band is left as it is.
    'pocket-kept': ('                pocket.hidden = YES;\n', ''),
    # A blur hidden once stays hidden after it fits again.
    'pocket-not-shown-again': ('            pocket.hidden = NO;\n', ''),
    # The toolbar's window gets no window color, and the pages show through the toolbar
    # that came down with the menu bar.
    'backdrop-not-placed': ('        [row addSubview:backdrop positioned:NSWindowBelow relativeTo:items];\n', '        ;\n'),
    # The window color lies over the items of the toolbar.
    'backdrop-over-items': ('        [row addSubview:backdrop positioned:NSWindowBelow relativeTo:items];\n',
                            '        [row addSubview:backdrop positioned:NSWindowAbove relativeTo:items];\n'),
    # The window color spans the whole toolbar, over the source too.
    'backdrop-whole-row': ('    NSRect frame = NSMakeRect(NSMinX(inRow), NSMinY(row.bounds), NSWidth(inRow), NSHeight(row.bounds));\n',
                           '    NSRect frame = row.bounds;\n'),
    # The window color stays in the toolbar's window out of full screen or with the toolbar hidden.
    'backdrop-kept': ('TSFullScreenToolbarRow(window, toolbarWindow, &row, &items)) {\n        [self.toolbarBackdrop removeFromSuperview];\n',
                      'TSFullScreenToolbarRow(window, toolbarWindow, &row, &items)) {\n'),
    # A part of a split Preview taken out of the window leaves its window color behind.
    'backdrop-kept-after-detach': ('    if (!view.window)\n        [keeper.toolbarBackdrop removeFromSuperview];\n', ''),
    # A Preview of a window of its own gets the window color too, where AppKit's blur covers.
    'backdrop-in-every-window': ('    NSWindow *toolbarWindow = wanted ? TSFullScreenToolbarWindow(window) : nil;\n',
                                 '    NSWindow *toolbarWindow = TSFullScreenToolbarWindow(window);\n'),
    # The band in the Preview's window follows the toolbar's window down again.
    'band-follows-toolbar-window': ('    ground.frame = scroll.isFlipped ? NSMakeRect(NSMinX(bounds), NSMinY(bounds), NSWidth(bounds), band)\n',
                                    '    if (TSFullScreenToolbarWindow(scroll.window)) band = fmax(band, NSMaxY(scroll.window.frame) - NSMinY(TSFullScreenToolbarWindow(scroll.window).frame));\n    ground.frame = scroll.isFlipped ? NSMakeRect(NSMinX(bounds), NSMinY(bounds), NSWidth(bounds), band)\n'),
    # The Preview window keeps AppKit's blur alone, and the pages show under the lower part of
    # the toolbar.
    'preview-window-no-ground': ('        ownWindow = [scroll.window isKindOfClass:NSClassFromString(@"TSPreviewWindow")];\n', ''),
    # The Preview window hides AppKit's blur when it is longer than the band.
    'preview-window-hides-pocket': ('        BOOL tooLong = singleWanted && NSHeight(pocket.frame) > band + 0.5;\n',
                                    '        BOOL tooLong = wanted && NSHeight(pocket.frame) > band + 0.5;\n'),
    # The Preview window puts the window color into the toolbar's window in full screen.
    'preview-window-backdrop': ('    [self placeToolbarBackdropOverScroll:scroll wanted:singleWanted];\n',
                                '    [self placeToolbarBackdropOverScroll:scroll wanted:wanted];\n'),
    # Every window under a toolbar gets the band.
    'ground-in-every-window': ('    BOOL wanted = band >= 1 && (single || ownWindow);\n', '    BOOL wanted = band >= 1;\n'),
    # The blur is looked for under another name.
    'pocket-name': ('isEqualToString:@"NSScrollPocket"', 'isEqualToString:@"NSScrollPocketView"'),
}
# The check each mutation is meant to break. A run that stops at another check, such as
# a precondition on a machine without a screen, does not count as the mutation detected.
EXPECTED = {
    'pocket-kept': "a blur longer than the band is hidden in the single window",
    'pocket-not-shown-again': "the blur is shown again once it fits the band",
    'backdrop-not-placed': "in full screen the window color is put into the row of the toolbar's window",
    'backdrop-over-items': "the window color lies right below the items of the toolbar",
    'backdrop-whole-row': "the window color spans the width of the Preview",
    'backdrop-kept': "with the toolbar hidden the window color is taken out of the toolbar's window",
    'backdrop-kept-after-detach': "a Preview taken out of the window takes its window color out of the toolbar's window",
    'backdrop-in-every-window': "a Preview of a window of its own puts no window color into the toolbar's window",
    'band-follows-toolbar-window': "in full screen the window color in the Preview's window ends with the band",
    'preview-window-no-ground': "the Preview window blurs the whole band under the toolbar",
    'preview-window-hides-pocket': "a blur longer than the band is kept in the Preview window",
    'preview-window-backdrop': "the Preview window puts no window color into the toolbar's window",
    'ground-in-every-window': "a PDF view in another kind of window gets no band of TeXShop",
    'pocket-name': "a blur longer than the band is hidden in the single window",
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
// It can be made to report full screen on its screen, as the toolbar then lies in a window
// of its own.
static BOOL fakeFullScreen;
@interface TSFullSplitWindow : NSWindow
@end
@implementation TSFullSplitWindow
- (NSWindowStyleMask)styleMask { return super.styleMask | (fakeFullScreen ? NSWindowStyleMaskFullScreen : 0); }
- (NSScreen *)screen { return fakeFullScreen ? NSScreen.screens.firstObject : super.screen; }
@end
// A window of its own, as the Preview window, made to report full screen in the same way.
@interface TSTestPlainWindow : NSWindow
@end
@implementation TSTestPlainWindow
- (NSWindowStyleMask)styleMask { return super.styleMask | (fakeFullScreen ? NSWindowStyleMaskFullScreen : 0); }
- (NSScreen *)screen { return fakeFullScreen ? NSScreen.screens.firstObject : super.screen; }
@end
// The Preview window, as the keeper knows it by its class, made to report full screen in the
// same way.
@interface TSPreviewWindow : NSWindow
@end
@implementation TSPreviewWindow
- (NSWindowStyleMask)styleMask { return super.styleMask | (fakeFullScreen ? NSWindowStyleMaskFullScreen : 0); }
- (NSScreen *)screen { return fakeFullScreen ? NSScreen.screens.firstObject : super.screen; }
@end
// The toolbar's own window in full screen; it is not ordered on screen.
@interface TSTestToolbarWindow : NSWindow
@end
@implementation TSTestToolbarWindow
- (BOOL)isVisible { return YES; }
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen { return frameRect; }
@end
// In full screen the views of the toolbar's items lie in the toolbar's own window, in the
// view of the items inside the row of the toolbar, a subview of the window's content view.
// The item answers with a view in a stand-in for that window while the window reports full
// screen; AppKit's own view stays where AppKit put it.
static NSView *viewInToolbarWindow;
@interface TSTestToolbarItem : NSToolbarItem
@end
@implementation TSTestToolbarItem
- (NSView *)view { return fakeFullScreen && viewInToolbarWindow ? viewInToolbarWindow : super.view; }
@end
// A toolbar with one item that has a view, as the items of TeXShop's toolbars have.
@interface TSTestToolbarDelegate : NSObject <NSToolbarDelegate>
@end
@implementation TSTestToolbarDelegate
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return @[@"TSTestItem"]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"TSTestItem"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)flag
{
    NSToolbarItem *item = [[TSTestToolbarItem alloc] initWithItemIdentifier:identifier];
    item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
    return item;
}
@end
static TSTestToolbarDelegate *toolbarDelegate;
static PDFDocument *Document(void) {
    PDFDocument *document = [PDFDocument new];
    for (int i = 0; i < 3; i++) [document insertPage:[[PDFPage alloc] init] atIndex:i];
    return document;
}
static void Pump(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
static NSArray<NSView *> *Pockets(NSScrollView *scroll) {
    NSMutableArray *pockets = [NSMutableArray array];
    for (NSView *subview in scroll.subviews)
        if ([NSStringFromClass(subview.class) isEqualToString:@"NSScrollPocket"]) [pockets addObject:subview];
    return pockets;
}
static NSVisualEffectView *Ground(NSScrollView *scroll) {
    for (NSView *subview in scroll.subviews)
        if ([subview isKindOfClass:NSVisualEffectView.class] && [subview.className hasPrefix:@"TS"] && !subview.hidden)
            return (NSVisualEffectView *)subview;
    return nil;
}
static PDFView *Preview(Class windowClass, NSWindow **out) {
    NSWindow *window = [[windowClass alloc] initWithContentRect:NSMakeRect(0, 0, 700, 520)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    window.toolbarStyle = NSWindowToolbarStyleUnified;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"TSPreviewScrollPocketTest"];
    if (!toolbarDelegate) toolbarDelegate = [TSTestToolbarDelegate new];
    toolbar.delegate = toolbarDelegate;
    window.toolbar = toolbar;
    PDFView *pdf = [[PDFView alloc] initWithFrame:window.contentView.bounds];
    pdf.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [window.contentView addSubview:pdf];
    pdf.document = Document();
    [window layoutIfNeeded];
    [TSPreviewScrollerKeeper installInView:pdf];
    TSPreviewViewDidLayout(pdf);
    Pump();
    *out = window;
    return pdf;
}
// AppKit's height for the blur in full screen: longer than the band.
static void Stretch(NSArray<NSView *> *pockets, CGFloat height) {
    for (NSView *pocket in pockets) {
        NSRect frame = pocket.frame;
        frame.size.height = height;
        pocket.frame = frame;
    }
}
int main(void) {
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        if (@available(macOS 26.0, *)) {} else { printf("SKIP: the blur under the band comes with macOS 26\n"); return 0; }

        NSWindow *window = nil;
        PDFView *pdf = Preview(TSFullSplitWindow.class, &window);
        NSScrollView *scroll = pdf.documentView.enclosingScrollView;
        CGFloat band = window.contentView.safeAreaInsets.top;
        check(band > 20, @"the window runs its content under a band");
        NSArray<NSView *> *pockets = Pockets(scroll);
        check(pockets.count > 0, @"AppKit puts its blur under the band (NSScrollPocket) into the scroll view of the Preview");
        for (NSView *pocket in pockets) check(!pocket.hidden, @"a blur that fits the band is shown");
        check(Ground(scroll).material == NSVisualEffectMaterialTitlebar, @"with AppKit's blur shown the band of TeXShop is a blur");

        Stretch(pockets, band + 16);
        TSPreviewViewDidLayout(pdf);
        for (NSView *pocket in pockets) check(pocket.hidden, @"a blur longer than the band is hidden in the single window");
        check(Ground(scroll).material == NSVisualEffectMaterialWindowBackground,
              @"with AppKit's blur hidden the band takes the window's color, as over the source");
        check(fabs(NSHeight(Ground(scroll).frame) - band) < 0.5, @"the band is as high as the band of the toolbar");

        Stretch(pockets, band);
        TSPreviewViewDidLayout(pdf);
        for (NSView *pocket in pockets) check(!pocket.hidden, @"the blur is shown again once it fits the band");
        check(Ground(scroll).material == NSVisualEffectMaterialTitlebar, @"the band is a blur again once AppKit's blur fits");

        // Full screen: the toolbar lies in a window of its own at the top of the screen, and
        // comes down with the menu bar over the pages.
        NSScreen *screen = NSScreen.screens.firstObject;
        check(screen != nil, @"a screen is known");
        CGFloat menuBar = 30, hiddenPart = 16;
        TSTestToolbarWindow *toolbarWindow = [[TSTestToolbarWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, band + hiddenPart)
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        // The row lies higher than the window by the part kept for the menu bar while the
        // toolbar is at the top, as AppKit's row lies (macOS 27.2).
        NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, hiddenPart, 700, band + hiddenPart)];
        NSView *sourceColor = [[NSView alloc] initWithFrame:row.bounds];
        NSView *items = [[NSView alloc] initWithFrame:row.bounds];
        [toolbarWindow.contentView addSubview:row];
        [row addSubview:sourceColor];
        [row addSubview:items];
        viewInToolbarWindow = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
        [items addSubview:viewInToolbarWindow];
        NSView *(^Backdrop)(void) = ^NSView *{
            for (NSView *view in row.subviews)
                if ([view.className hasPrefix:@"TS"]) return view;
            return nil;
        };
        NSRect (^OnScreen)(NSView *) = ^NSRect(NSView *view) {
            return [view.window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
        };
        {
            fakeFullScreen = YES;
            NSRect frame = window.frame;
            frame.origin.y = NSMaxY(screen.frame) - NSHeight(frame);
            [window setFrame:frame display:NO];
            [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(screen.frame) - (band + hiddenPart))];
            NSToolbarItem *item = window.toolbar.items.firstObject;
            check(item.view != nil, @"the toolbar has an item with a view");
            check(item.view.window == toolbarWindow, @"the toolbar's item lies in the toolbar's own window");
            CGFloat (^Top)(NSView *) = ^CGFloat(NSView *view) {
                return NSMaxY(window.contentView.bounds) - NSMinY([view convertRect:view.bounds toView:nil]);
            };
            NSScroller *scroller = scroll.verticalScroller;
            CGFloat (^ScrollerTop)(void) = ^CGFloat{
                return NSMaxY(window.contentView.bounds) - NSMaxY([scroller convertRect:scroller.bounds toView:nil]);
            };
            Stretch(pockets, band + hiddenPart);
            // The Preview takes the right part of the window, as next to the source.
            NSRect pdfFrame = pdf.frame;
            pdfFrame.origin.x = 260;
            pdfFrame.size.width = 440;
            pdf.frame = pdfFrame;
            [window layoutIfNeeded];
            TSPreviewViewDidLayout(pdf);
            Pump();
            NSView *backdrop = Backdrop();
            check(backdrop != nil, @"in full screen the window color is put into the row of the toolbar's window");
            NSUInteger at = [row.subviews indexOfObjectIdenticalTo:backdrop];
            check(at != NSNotFound && at + 1 < row.subviews.count && row.subviews[at + 1] == items,
                  @"the window color lies right below the items of the toolbar");
            check([row.subviews indexOfObjectIdenticalTo:sourceColor] < at, @"the window color lies above the color AppKit puts there");
            check(fabs(NSMinX(OnScreen(backdrop)) - NSMinX(OnScreen(scroll))) < 0.5 && fabs(NSWidth(OnScreen(backdrop)) - NSWidth(OnScreen(scroll))) < 0.5,
                  [NSString stringWithFormat:@"the window color spans the width of the Preview (%@, Preview %@)", NSStringFromRect(OnScreen(backdrop)), NSStringFromRect(OnScreen(scroll))]);
            check(fabs(NSMinY(backdrop.frame) - NSMinY(row.bounds)) < 0.5 && fabs(NSHeight(backdrop.frame) - NSHeight(row.bounds)) < 0.5,
                  @"the window color fills the row from top to bottom, as the color over the source");
            check(fabs(NSMaxY(screen.frame) - NSMinY(OnScreen(backdrop)) - band) < 0.5,
                  [NSString stringWithFormat:@"with the toolbar at the top the window color in the toolbar's window ends with the band (%.1f)", NSMaxY(screen.frame) - NSMinY(OnScreen(backdrop))]);
            check(fabs(Top(Ground(scroll)) - band) < 0.5,
                  [NSString stringWithFormat:@"in full screen the window color in the Preview's window ends with the band (%.1f, band %.1f)", Top(Ground(scroll)), band]);
            check(fabs(ScrollerTop() - band) < 1.5,
                  [NSString stringWithFormat:@"in full screen the scroller starts at the band (%.1f)", ScrollerTop()]);

            // A move of the divider changes the width of the Preview.
            pdfFrame.origin.x = 320;
            pdfFrame.size.width = 380;
            pdf.frame = pdfFrame;
            [window layoutIfNeeded];
            TSPreviewViewDidLayout(pdf);
            Pump();
            check(Backdrop() == backdrop, @"the window color is kept when the Preview changes its width");
            check(fabs(NSMinX(OnScreen(backdrop)) - NSMinX(OnScreen(scroll))) < 0.5 && fabs(NSWidth(OnScreen(backdrop)) - NSWidth(OnScreen(scroll))) < 0.5,
                  [NSString stringWithFormat:@"the window color follows the width of the Preview (%@, Preview %@)", NSStringFromRect(OnScreen(backdrop)), NSStringFromRect(OnScreen(scroll))]);

            // The menu bar comes down: the toolbar's window moves down, and AppKit moves the row
            // down to the top of that window. The Preview is not laid out again.
            [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(screen.frame) - menuBar - (band + hiddenPart))];
            [row setFrameOrigin:NSZeroPoint];
            Pump();
            CGFloat lowered = menuBar + band + hiddenPart;
            check(fabs(NSMaxY(screen.frame) - NSMinY(OnScreen(backdrop)) - lowered) < 0.5,
                  [NSString stringWithFormat:@"the window color comes down with the toolbar to its bottom (%.1f, toolbar %.1f)", NSMaxY(screen.frame) - NSMinY(OnScreen(backdrop)), lowered]);
            NSArray<NSView *> *lowPockets = Pockets(scroll);
            Stretch(lowPockets, band + hiddenPart);
            TSPreviewViewDidLayout(pdf);
            Pump();
            check(fabs(Top(Ground(scroll)) - band) < 0.5,
                  [NSString stringWithFormat:@"the band in the Preview's window keeps its height under the lowered toolbar (%.1f)", Top(Ground(scroll))]);
            check(fabs(ScrollerTop() - band) < 1.5,
                  [NSString stringWithFormat:@"the scroller keeps its start under the lowered toolbar (%.1f)", ScrollerTop()]);
            for (NSView *pocket in lowPockets) check(pocket.hidden, @"AppKit's blur stays hidden under the lowered toolbar");
            [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(screen.frame) - (band + hiddenPart))];
            [row setFrameOrigin:NSMakePoint(0, hiddenPart)];
            TSPreviewViewDidLayout(pdf);
            Pump();
            check(Backdrop() == backdrop, @"the window color stays in the row with the toolbar back at the top");

            // A part of a split Preview taken out of the window takes its window color away; it is
            // put back when the part comes back.
            NSView *pdfSuperview = pdf.superview;
            [pdf removeFromSuperview];
            [TSPreviewScrollerKeeper installInView:pdf];
            Pump();
            check(Backdrop() == nil, @"a Preview taken out of the window takes its window color out of the toolbar's window");
            [pdfSuperview addSubview:pdf];
            [TSPreviewScrollerKeeper installInView:pdf];
            [window layoutIfNeeded];
            TSPreviewViewDidLayout(pdf);
            Pump();
            check(Backdrop() != nil, @"a Preview put back into the window gets its window color again");

            // The toolbar hidden in full screen: no band, no window color in the toolbar's window.
            window.toolbar.visible = NO;
            TSPreviewViewDidLayout(pdf);
            Pump();
            check(Backdrop() == nil, @"with the toolbar hidden the window color is taken out of the toolbar's window");
            window.toolbar.visible = YES;
            TSPreviewViewDidLayout(pdf);
            Pump();
            check(Backdrop() != nil, @"with the toolbar shown again the window color is put back");

            // Out of full screen the toolbar goes back into the window.
            fakeFullScreen = NO;
            TSPreviewViewDidLayout(pdf);
            Pump();
            check(Backdrop() == nil && backdrop.superview == nil, @"out of full screen the window color is taken out of the toolbar's row");
            check(fabs(NSHeight(Ground(scroll).frame) - band) < 0.5, @"out of full screen the band keeps its height");
            Stretch(pockets, band);
            TSPreviewViewDidLayout(pdf);
        }

        NSWindow *plainWindow = nil;
        PDFView *plain = Preview(TSTestPlainWindow.class, &plainWindow);
        NSScrollView *plainScroll = plain.documentView.enclosingScrollView;
        NSArray<NSView *> *plainPockets = Pockets(plainScroll);
        Stretch(plainPockets, band + 16);
        TSPreviewViewDidLayout(plain);
        for (NSView *pocket in plainPockets) check(!pocket.hidden, @"a Preview of a window of its own keeps AppKit's blur");
        check(Ground(plainScroll) == nil, @"a PDF view in another kind of window gets no band of TeXShop");
        // In full screen its toolbar's window gets no window color: AppKit's blur covers there.
        fakeFullScreen = YES;
        TSPreviewViewDidLayout(plain);
        Pump();
        check(plainWindow.toolbar.items.firstObject.view.window == toolbarWindow, @"the toolbar's item of the other window lies in the stand-in toolbar's window");
        check(Backdrop() == nil, @"a Preview of a window of its own puts no window color into the toolbar's window");
        fakeFullScreen = NO;
        Stretch(plainPockets, band);
        TSPreviewViewDidLayout(plain);

        // The Preview window: AppKit's blur alone fades out toward the bottom of the band, so the
        // band is blurred to its bottom edge as over the Preview of the single window. AppKit's
        // blur stays shown, and nothing is put into the toolbar's window in full screen.
        NSWindow *previewWindow = nil;
        PDFView *own = Preview(TSPreviewWindow.class, &previewWindow);
        NSScrollView *ownScroll = own.documentView.enclosingScrollView;
        NSArray<NSView *> *ownPockets = Pockets(ownScroll);
        check(ownPockets.count > 0, @"AppKit puts its blur under the band into the scroll view of the Preview window");
        NSVisualEffectView *ownGround = Ground(ownScroll);
        check(ownGround != nil, @"the Preview window blurs the whole band under the toolbar");
        check(ownGround.material == NSVisualEffectMaterialTitlebar && ownGround.blendingMode == NSVisualEffectBlendingModeWithinWindow,
              @"the band of the Preview window is the blur of the single window");
        check(fabs(NSHeight(ownGround.frame) - band) < 0.5 && fabs(NSWidth(ownGround.frame) - NSWidth(ownScroll.bounds)) < 0.5,
              [NSString stringWithFormat:@"the band of the Preview window covers the band of the toolbar (%@, band %.1f)", NSStringFromRect(ownGround.frame), band]);
        NSArray<NSView *> *ownSubviews = ownScroll.subviews;
        NSUInteger ownClip = [ownSubviews indexOfObjectIdenticalTo:ownScroll.contentView];
        check(ownClip != NSNotFound && ownClip + 1 < ownSubviews.count && ownSubviews[ownClip + 1] == ownGround,
              @"the band of the Preview window lies right above the pages, below AppKit's blur and the scroll bars");
        for (NSView *pocket in ownPockets) check(!pocket.hidden, @"the Preview window keeps AppKit's blur over its band");
        Stretch(ownPockets, band + 16);
        TSPreviewViewDidLayout(own);
        for (NSView *pocket in ownPockets) check(!pocket.hidden, @"a blur longer than the band is kept in the Preview window");
        check(Ground(ownScroll).material == NSVisualEffectMaterialTitlebar, @"the band of the Preview window stays a blur");
        fakeFullScreen = YES;
        TSPreviewViewDidLayout(own);
        Pump();
        check(previewWindow.toolbar.items.firstObject.view.window == toolbarWindow, @"the toolbar's item of the Preview window lies in the stand-in toolbar's window");
        check(Backdrop() == nil, @"the Preview window puts no window color into the toolbar's window");
        check(Ground(ownScroll) != nil, @"in full screen the Preview window keeps its band");
        fakeFullScreen = NO;
        previewWindow.toolbar.visible = NO;
        TSPreviewViewDidLayout(own);
        Pump();
        CGFloat titleBand = previewWindow.contentView.safeAreaInsets.top;
        check(titleBand < band && Ground(ownScroll) != nil && fabs(NSHeight(Ground(ownScroll).frame) - titleBand) < 0.5,
              [NSString stringWithFormat:@"with the toolbar hidden the band of the Preview window shrinks to the title bar (%.1f, title bar %.1f)", NSHeight(Ground(ownScroll).frame), titleBand]);
        previewWindow.toolbar.visible = YES;
        TSPreviewViewDidLayout(own);
        Pump();
        check(fabs(NSHeight(Ground(ownScroll).frame) - band) < 0.5, @"with the toolbar shown again the band of the Preview window covers the toolbar again");
        printf("PASS: %d checks of AppKit's blur under the band of the Preview\n", checks);
    }
    return 0;
}
'''
with tempfile.TemporaryDirectory(prefix='texshop-scroll-pocket-') as temp:
    temp = Path(temp)
    (temp / 'test.m').write_text(program, encoding='utf-8')
    (temp / 'TSPreviewScrollerKeeper.m').write_text(keeper, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-I', str(root / 'Tests'), *include_args(root),
                    '-framework', 'Cocoa', '-framework', 'Quartz', str(temp / 'test.m'),
                    str(temp / 'TSPreviewScrollerKeeper.m'), '-o', str(temp / 'test')], check=True)
    home = temp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(temp / 'test')], capture_output=True, text=True, timeout=60,
                            env=dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home)))
    if args.mutation:
        failures = [line for line in result.stderr.splitlines() if line.startswith('FAIL: ')]
        assert result.returncode == 1 and failures and failures[-1].startswith('FAIL: ' + EXPECTED[args.mutation]), \
            'the mutation did not break its check: ' + result.stdout + result.stderr
        print('PASS: detected', args.mutation)
    elif result.returncode:
        raise SystemExit(result.stdout + result.stderr)
    else:
        print(result.stdout, end='')
