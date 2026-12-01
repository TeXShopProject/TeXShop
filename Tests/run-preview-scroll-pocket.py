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
down with it, over the pages, while the Preview keeps its insets. With the menu bar always
shown in full screen the window itself starts below the menu bar, and the toolbar stays at
its top. The window color under
the band and the start of the scrollers then follow the toolbar down to the bottom of its
window, as the color under the band over the source does, and go back up with it; with
the blur hidden, the pages no longer showed through the lowered toolbar (RC6 real-device
check, macOS 27.2).

The test checks that AppKit still puts a view of that class into the scroll view of a
PDF view under a toolbar, so that a rename in a new macOS shows here, that the
keeper hides a blur longer than the band only in the single window and shows it again
when it fits, and that in a single window made to report full screen the band follows a
stand-in for the toolbar's window when it is moved down and up again, without another
layout of the Preview, and keeps its height with the menu bar always shown. The windows are never ordered on screen.
"""
import argparse, os, subprocess, tempfile
from pathlib import Path
from source_tree import include_args

MUTATIONS = {
    # The blur longer than the band is left as it is.
    'pocket-kept': ('                pocket.hidden = YES;\n', ''),
    # A blur hidden once stays hidden after it fits again.
    'pocket-not-shown-again': ('            pocket.hidden = NO;\n', ''),
    # The toolbar that came down with the menu bar is left without the window color under it.
    'lowered-toolbar-ignored': ('    CGFloat cover = toolbarWindow ? fmax(band, TSLoweredToolbarOverScroll(scroll)) : band;\n',
                                '    CGFloat cover = band;\n'),
    # The scrollers start at the bottom of the band, under the lowered toolbar.
    'scrollers-under-lowered-toolbar': ('    TSPreviewPlaceScrollers(scroll, underToolbar ? cover : 0);\n',
                                        '    TSPreviewPlaceScrollers(scroll, underToolbar ? band : 0);\n'),
    # The toolbar is taken as come down when it lies below the top of the screen, as it lies
    # with the menu bar always shown in full screen, where the window starts below the menu bar.
    'lowered-from-screen-top': ('    if (!toolbarWindow.isVisible || NSMaxY(window.frame) - NSMaxY(toolbarWindow.frame) < 0.5)\n',
                                '    if (!toolbarWindow.isVisible || NSMaxY(window.screen.frame) - NSMaxY(toolbarWindow.frame) < 0.5)\n'),
    # A move of the toolbar's window is not followed until the Preview is laid out again.
    'toolbar-move-not-watched': ('                                                   name:NSWindowDidMoveNotification object:toolbarWindow];\n',
                                 '                                                   name:@"TSNoSuchNotification" object:toolbarWindow];\n'),
    # The blur is looked for under another name.
    'pocket-name': ('isEqualToString:@"NSScrollPocket"', 'isEqualToString:@"NSScrollPocketView"'),
}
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
// The toolbar's own window in full screen; it is not ordered on screen.
@interface TSTestToolbarWindow : NSWindow
@end
@implementation TSTestToolbarWindow
- (BOOL)isVisible { return YES; }
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen { return frameRect; }
@end
// In full screen the views of the toolbar's items lie in the toolbar's own window. The item
// answers with a view in a stand-in for that window while the window reports full screen;
// AppKit's own view stays where AppKit put it.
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
        {
            NSScreen *screen = NSScreen.screens.firstObject;
            check(screen != nil, @"a screen is known");
            fakeFullScreen = YES;
            NSRect frame = window.frame;
            frame.origin.y = NSMaxY(screen.frame) - NSHeight(frame);
            [window setFrame:frame display:NO];
            NSToolbarItem *item = window.toolbar.items.firstObject;
            check(item.view != nil, @"the toolbar has an item with a view");
            TSTestToolbarWindow *toolbarWindow = [[TSTestToolbarWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, band + 16)
                styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
            [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(screen.frame) - (band + 16))];
            viewInToolbarWindow = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
            [toolbarWindow.contentView addSubview:viewInToolbarWindow];
            check(item.view.window == toolbarWindow, @"the toolbar's item lies in the toolbar's own window");
            CGFloat (^Top)(NSView *) = ^CGFloat(NSView *view) {
                return NSMaxY(window.contentView.bounds) - NSMinY([view convertRect:view.bounds toView:nil]);
            };
            Stretch(pockets, band + 16);
            TSPreviewViewDidLayout(pdf);
            check(fabs(Top(Ground(scroll)) - band) < 0.5,
                  [NSString stringWithFormat:@"in full screen with the toolbar at the top the window color ends with the band (%.1f, band %.1f)", Top(Ground(scroll)), band]);
            NSScroller *scroller = scroll.verticalScroller;
            CGFloat (^ScrollerTop)(void) = ^CGFloat{
                return NSMaxY(window.contentView.bounds) - NSMaxY([scroller convertRect:scroller.bounds toView:nil]);
            };
            check(scroller && !scroller.hidden, @"the Preview has a vertical scroller");
            check(fabs(ScrollerTop() - band) < 1.5,
                      [NSString stringWithFormat:@"in full screen with the toolbar at the top the scroller starts at the band (%.1f)", ScrollerTop()]);
            // The menu bar comes down: the toolbar's window moves down by its height. Only the
            // move tells the keeper; the Preview is not laid out again.
            CGFloat menuBar = 30;
            [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(screen.frame) - menuBar - (band + 16))];
            Pump();
            CGFloat lowered = menuBar + band + 16;
            check(fabs(Top(Ground(scroll)) - lowered) < 0.5,
                  [NSString stringWithFormat:@"with the toolbar come down with the menu bar the window color reaches the bottom of the toolbar (%.1f, toolbar %.1f)", Top(Ground(scroll)), lowered]);
            check(Ground(scroll).material == NSVisualEffectMaterialWindowBackground,
                  @"the band under the lowered toolbar takes the window's color, as over the source");
            for (NSView *pocket in pockets) check(pocket.hidden, @"AppKit's blur stays hidden under the lowered toolbar");
            check(fabs(ScrollerTop() - lowered) < 1.5,
                      [NSString stringWithFormat:@"with the toolbar come down the scroller starts at its bottom (%.1f, toolbar %.1f)", ScrollerTop(), lowered]);
            // The menu bar goes up again.
            [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(screen.frame) - (band + 16))];
            Pump();
            check(fabs(Top(Ground(scroll)) - band) < 0.5,
                  [NSString stringWithFormat:@"with the toolbar back at the top the window color ends with the band again (%.1f)", Top(Ground(scroll))]);
            check(fabs(ScrollerTop() - band) < 1.5,
                      [NSString stringWithFormat:@"with the toolbar back at the top the scroller starts at the band again (%.1f)", ScrollerTop()]);
            // With the menu bar always shown in full screen the window starts below the menu bar
            // and the toolbar lies at its top: the band keeps its height.
            {
                NSRect below = frame;
                below.origin.y -= menuBar;
                [window setFrame:below display:NO];
                [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(below) - (band + 16))];
                TSPreviewViewDidLayout(pdf);
                Pump();
                check(fabs(Top(Ground(scroll)) - band) < 0.5,
                      [NSString stringWithFormat:@"with the menu bar always shown the window color ends with the band (%.1f, band %.1f)", Top(Ground(scroll)), band]);
                check(fabs(ScrollerTop() - band) < 1.5,
                      [NSString stringWithFormat:@"with the menu bar always shown the scroller starts at the band (%.1f)", ScrollerTop()]);
                [window setFrame:frame display:NO];
                [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(screen.frame) - (band + 16))];
                TSPreviewViewDidLayout(pdf);
                Pump();
            }
            // Out of full screen a toolbar item elsewhere does not move the band.
            fakeFullScreen = NO;
            [toolbarWindow setFrameOrigin:NSMakePoint(NSMinX(frame), NSMaxY(screen.frame) - menuBar - (band + 16))];
            TSPreviewViewDidLayout(pdf);
            Pump();
            check(fabs(NSHeight(Ground(scroll).frame) - band) < 0.5, @"out of full screen the band keeps its height");
            Stretch(pockets, band);
            TSPreviewViewDidLayout(pdf);
        }

        NSWindow *plainWindow = nil;
        PDFView *plain = Preview(NSWindow.class, &plainWindow);
        NSScrollView *plainScroll = plain.documentView.enclosingScrollView;
        NSArray<NSView *> *plainPockets = Pockets(plainScroll);
        Stretch(plainPockets, band + 16);
        TSPreviewViewDidLayout(plain);
        for (NSView *pocket in plainPockets) check(!pocket.hidden, @"a Preview of a window of its own keeps AppKit's blur");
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
        assert result.returncode == 1 and 'FAIL:' in result.stderr, result.stdout + result.stderr
        print('PASS: detected', args.mutation)
    elif result.returncode:
        raise SystemExit(result.stdout + result.stderr)
    else:
        print(result.stdout, end='')
