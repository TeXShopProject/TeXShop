#!/usr/bin/env python3
"""In full screen the drawer of a document window lies over the edge of the window.

A window in full screen fills the screen, so a drawer beside it would open off the screen
(#122). The production TSDocumentWindowGlass.m is run with windows that are never ordered on
screen and only tell that they are in full screen, and with a drawer that tells its state and
its side. The notifications of AppKit are sent in the order in which it sends them.
"""
from pathlib import Path
import argparse
import os
import subprocess
import sys
import tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check
from source_tree import include_args, source_file

MUTATIONS = {
    'beside-the-window': ('    frame.origin.x = drawer.edge == NSMaxXEdge ? NSMaxX(window.frame) - NSWidth(old) : NSMinX(window.frame);\n', ''),
    'right-side-only': ('drawer.edge == NSMaxXEdge ? NSMaxX(window.frame) - NSWidth(old) : NSMinX(window.frame);', 'NSMaxX(window.frame) - NSWidth(old);'),
    'over-the-toolbar': ('TSFullScreenToolbarBottom(window, drawerWindow) - NSMinY(window.frame)', 'NSHeight(window.frame)'),
    'any-child-is-the-toolbar': (' && NSWidth(child.frame) >= NSWidth(window.frame) &&', ' &&'),
    'sheet-is-the-toolbar': (' &&\n            NSMinY(child.frame) > NSMidY(window.frame))', ')'),
    'never-in-front': ('        TSOrderDrawerWindow(drawerWindow, window, NSWindowAbove);\n', '            ;\n'),
    'behind-after-failing': ('            TSOrderDrawerWindow(drawer.contentView.window, window, NSWindowAbove);\n', ''),
    'beside-after-failing': ('            TSPlaceDrawerOverWindow(drawer);\n            // Where', '            // Where'),
    'not-placed-again': ('usingBlock:^(NSNotification *notification) { TSChildWindowDidMove(notification.object); }', 'usingBlock:^(NSNotification *notification) { (void)TSChildWindowDidMove; }'),
    'slide-shown': ('    if (TSDrawerLiesOverWindow(drawer))\n        drawer.contentView.window.alphaValue = 0;\n    // The frame of', '    // The frame of'),
    'stays-hidden': ('    TSPlaceDrawerOverWindow(drawer);\n    drawer.contentView.window.alphaValue = 1;\n', '    TSPlaceDrawerOverWindow(drawer);\n'),
    'hidden-after-closing': ('static void TSDrawerDidClose(NSDrawer *drawer)\n{\n    drawer.contentView.window.alphaValue = 1;\n', 'static void TSDrawerDidClose(NSDrawer *drawer)\n{\n'),
    'held-while-leaving': ('    objc_setAssociatedObject(window, TSLeavingFullScreenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);\n', ''),
    'never-over-again': ('                objc_setAssociatedObject(changed, TSLeavingFullScreenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);\n', ''),
    'in-front-after-leaving': ('            TSOrderDrawerWindow(drawer.contentView.window, window, NSWindowBelow);\n', '            ;\n'),
    'order-not-changed': ('    [window removeChildWindow:drawerWindow];\n', ''),
    'open-drawer-not-moved-in': ('            TSPlaceDrawer(drawer, window);\n            TSPlaceDrawerOverWindow(drawer);\n', '            TSPlaceDrawer(drawer, window);\n'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
glass = source_file(root, 'TSDocumentWindowGlass.m').read_text()
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    glass = replace_counted(glass, old, new, args.mutation)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TSDocumentWindowGlass.h"
#import "TestAppKitIsolation.h"

// Tells that it is in full screen and what its drawers are.
@interface Window : NSWindow
@property BOOL full;
@property (copy) NSArray<NSDrawer *> *itsDrawers;
@property NSWindowOrderingMode lastPlace;
@end
@implementation Window
// As AppKit does on the screen: a window that is a child already keeps its place.
- (void)addChildWindow:(NSWindow *)child ordered:(NSWindowOrderingMode)place { if (child == self.itsDrawers.firstObject.contentView.window && ![self.childWindows containsObject:child]) self.lastPlace = place; [super addChildWindow:child ordered:place]; }
- (NSWindowStyleMask)styleMask { return super.styleMask | (self.full ? NSWindowStyleMaskFullScreen : 0); }
- (NSArray *)drawers { return self.itsDrawers; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen { return frame; }
@end

// A child window that tells it is on the screen.
@interface Child : NSWindow
@end
@implementation Child
- (BOOL)isVisible { return YES; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen { return frame; }
@end

@interface Drawer : NSDrawer
@property NSInteger itsState;
@property NSRectEdge itsEdge;
@property (weak) Window *itsWindow;
@property (strong) NSView *itsContent;
@end
@implementation Drawer
- (NSInteger)state { return self.itsState; }
- (NSRectEdge)edge { return self.itsEdge; }
- (NSWindow *)parentWindow { return self.itsWindow; }
- (NSView *)contentView { return self.itsContent; }
@end

static int failures;
static void Check(BOOL ok, NSString *what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String); if (!ok) failures++; }
static void Post(NSString *name, id object) { [NSNotificationCenter.defaultCenter postNotificationName:name object:object]; }
static void CheckFrame(NSWindow *window, NSRect frame, NSString *what) {
    Check(NSEqualRects(window.frame, frame), [NSString stringWithFormat:@"%@ (%@, expected %@)", what, NSStringFromRect(window.frame), NSStringFromRect(frame)]);
}
static Child *MakeChild(NSRect frame) {
    Child *child = [[Child alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    child.releasedWhenClosed = NO;
    return child;
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    const NSRect screen = NSMakeRect(100, 50, 1000, 800);
    for (NSNumber *side in @[@(NSMaxXEdge), @(NSMinXEdge)]) {
        BOOL right = side.integerValue == NSMaxXEdge;
        NSString *name = right ? @"right" : @"left";
        Window *window = [[Window alloc] initWithContentRect:screen styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        [window setFrame:screen display:NO];
        TSDocumentWindowPrepare(window);
        // Where AppKit puts the drawer: beside the window, all but 6 points.
        const NSRect beside = NSMakeRect(right ? 1094 : -94, 50, 200, 785);
        const NSRect over = NSMakeRect(right ? 900 : 100, 50, 200, 800);
        Child *drawerWindow = MakeChild(beside), *toolbar = MakeChild(NSMakeRect(100, 850, 1000, 76)), *popup = MakeChild(NSMakeRect(300, 600, 100, 100)), *sheet = MakeChild(NSMakeRect(100, 200, 1000, 600));
        Drawer *drawer = [[Drawer alloc] init];
        drawer.itsWindow = window; drawer.itsEdge = side.integerValue; drawer.itsContent = drawerWindow.contentView;
        window.itsDrawers = @[drawer];
        void (^open)(void) = ^{ drawer.itsState = NSDrawerOpeningState; Post(NSDrawerWillOpenNotification, drawer); };
        void (^opened)(void) = ^{ [drawerWindow setFrame:beside display:NO]; drawer.itsState = NSDrawerOpenState; Post(NSDrawerDidOpenNotification, drawer); };

        open();
        Check(drawerWindow.alphaValue == 1, [name stringByAppendingString:@": out of full screen the drawer is seen sliding out"]);
        opened();
        CheckFrame(drawerWindow, beside, [name stringByAppendingString:@": out of full screen the drawer stays beside the window"]);

        // Into full screen with the drawer open.
        [window addChildWindow:drawerWindow ordered:NSWindowBelow];
        [window addChildWindow:toolbar ordered:NSWindowAbove];
        [window addChildWindow:popup ordered:NSWindowAbove];
        window.full = YES;
        Post(NSWindowDidEnterFullScreenNotification, window);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": a drawer left open lies over the edge of the window in full screen"]);

        Check(window.lastPlace == NSWindowAbove, [name stringByAppendingString:@": it lies in front of the pages"]);

        // AppKit puts it beside the window again when its offsets or its size change.
        [drawerWindow setFrame:beside display:NO];
        Post(NSWindowDidMoveNotification, drawerWindow);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": it goes back over the window when AppKit moves it"]);

        // The toolbar comes down and goes up.
        [toolbar setFrame:NSMakeRect(100, 744, 1000, 76) display:NO];
        Post(NSWindowDidMoveNotification, toolbar);
        NSRect below = over; below.size.height = 694;
        CheckFrame(drawerWindow, below, [name stringByAppendingString:@": it ends below the toolbar"]);
        [toolbar setFrame:NSMakeRect(100, 850, 1000, 76) display:NO];
        Post(NSWindowDidMoveNotification, toolbar);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": it goes to the top again without the toolbar"]);

        [window addChildWindow:sheet ordered:NSWindowAbove];
        Post(NSWindowDidMoveNotification, sheet);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": a sheet as wide as the window is not taken for the toolbar"]);
        [window removeChildWindow:sheet];

        // Closed and opened in full screen: the slide off the screen and back is not shown.
        drawer.itsState = NSDrawerClosingState; Post(NSDrawerWillCloseNotification, drawer);
        Check(drawerWindow.alphaValue == 0, [name stringByAppendingString:@": the drawer is gone as it starts to close"]);
        [drawerWindow setFrame:beside display:NO];
        Post(NSWindowDidMoveNotification, drawerWindow);
        CheckFrame(drawerWindow, beside, [name stringByAppendingString:@": a closing drawer is left to AppKit"]);
        drawer.itsState = NSDrawerClosedState; Post(NSDrawerDidCloseNotification, drawer);
        Check(drawerWindow.alphaValue == 1, [name stringByAppendingString:@": a closed drawer is ready to be shown"]);
        open();
        Check(drawerWindow.alphaValue == 0, [name stringByAppendingString:@": the slide off the screen is not shown"]);
        opened();
        Check(drawerWindow.alphaValue == 1, [name stringByAppendingString:@": the open drawer is shown"]);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": opened in full screen it lies over the edge of the window"]);

        // The window cannot leave full screen: with the drawer where it was, and moved by AppKit on the way.
        for (NSNumber *moved in @[@NO, @YES]) {
            Post(NSWindowWillExitFullScreenNotification, window);
            if (moved.boolValue) { [drawerWindow setFrame:beside display:NO]; Post(NSWindowDidMoveNotification, drawerWindow); }
            TSDocumentWindowDidFailToExitFullScreen(window);
            CheckFrame(drawerWindow, over, [name stringByAppendingString:@": the window stays in full screen, and the drawer over its edge"]);
            Check(window.lastPlace == NSWindowAbove, [name stringByAppendingString:@": the window stays in full screen, and the drawer in front"]);
        }

        // Out of full screen: AppKit puts it beside the window while the window still tells it is in full screen.
        Post(NSWindowWillExitFullScreenNotification, window);
        [drawerWindow setFrame:beside display:NO];
        Post(NSWindowDidMoveNotification, drawerWindow);
        CheckFrame(drawerWindow, beside, [name stringByAppendingString:@": leaving full screen it goes beside the window"]);
        Check(window.lastPlace == NSWindowBelow, [name stringByAppendingString:@": leaving full screen it goes behind the window"]);
        window.full = NO;
        Post(NSWindowDidExitFullScreenNotification, window);
        CheckFrame(drawerWindow, beside, [name stringByAppendingString:@": out of full screen it stays there"]);

        window.full = YES;
        Post(NSWindowDidEnterFullScreenNotification, window);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": in full screen again it lies over the edge of the window"]);
        Check(window.lastPlace == NSWindowAbove, [name stringByAppendingString:@": in full screen again it lies in front of the pages"]);
        Check(!window.isVisible, [name stringByAppendingString:@": nothing is shown on screen"]);
        for (NSWindow *child in window.childWindows.copy) [window removeChildWindow:child];
        window.itsDrawers = @[];
    }
    if (failures) { printf("%d failed\n", failures); return 1; }
    printf("PASS: in full screen the drawer lies over the edge of its window\n");
} return 0; }
'''

with tempfile.TemporaryDirectory(prefix='texshop-drawer-full-screen-') as tmp:
    tmp = Path(tmp)
    (tmp / 'test.m').write_text(program, encoding='utf-8')
    (tmp / 'TSDocumentWindowGlass.m').write_text(glass, encoding='utf-8')
    built = subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-w', '-fobjc-arc', '-framework', 'Cocoa',
                            '-I', str(root / 'Tests'), *include_args(root), str(tmp / 'test.m'),
                            str(tmp / 'TSDocumentWindowGlass.m'), '-o', str(tmp / 'test')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    (tmp / 'home/Library/Preferences').mkdir(parents=True)
    env = dict(os.environ, HOME=str(tmp / 'home'), CFFIXED_USER_HOME=str(tmp / 'home'), TMPDIR=str(tmp))
    result = subprocess.run([str(tmp / 'test')], capture_output=True, text=True, timeout=60, env=env)
    print(result.stdout, end='')
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    elif result.returncode:
        print(result.stderr[-3000:])
        if not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit('FAIL')
