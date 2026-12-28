#!/usr/bin/env python3
"""In full screen the drawer of a document window lies over the edge of the window.

A window in full screen fills the screen, so a drawer beside it would open off the screen
(#122). The production TSDocumentWindowGlass.m is run with windows that are never ordered on
screen and only tell that they are in full screen, and with a drawer that tells its state and
its side. Dragging its edge beside the pages resizes it. The notifications of AppKit are sent in the order in which it sends them.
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
    'beside-the-window': ('    frame.origin.x = TSDrawerShownEdge(drawer) == NSMaxXEdge ? NSMaxX(window.frame) - NSWidth(old) : NSMinX(window.frame);\n', ''),
    'right-side-only': ('TSDrawerShownEdge(drawer) == NSMaxXEdge ? NSMaxX(window.frame) - NSWidth(old) : NSMinX(window.frame);', 'NSMaxX(window.frame) - NSWidth(old);'),
    'over-the-toolbar': ('TSFullScreenToolbarBottom(window, drawerWindow) - NSMinY(window.frame)', 'NSHeight(window.frame)'),
    'any-child-is-the-toolbar': (' && NSWidth(child.frame) >= NSWidth(window.frame) &&', ' &&'),
    'hidden-toolbar-counts': (' && child.alphaValue > 0', ''),
    'sheet-is-the-toolbar': (' &&\n            NSMinY(child.frame) > NSMidY(window.frame))', ')'),
    'never-in-front': ('        TSOrderDrawerWindow(drawerWindow, window, NSWindowAbove);\n', '            ;\n'),
    'behind-after-failing': ('            TSOrderDrawerWindow(drawer.contentView.window, window, NSWindowAbove);\n', ''),
    'beside-after-failing': ('            TSPlaceDrawerOverWindow(drawer);\n            // Where', '            // Where'),
    'not-placed-again': ('usingBlock:^(NSNotification *notification) { TSChildWindowDidMove(notification.object); }', 'usingBlock:^(NSNotification *notification) { (void)TSChildWindowDidMove; }'),
    'slide-shown': ('    if (TSDrawerLiesOverWindow(drawer)) {\n        drawer.contentView.window.alphaValue = 0;\n', '    if (TSDrawerLiesOverWindow(drawer)) {\n'),
    'shown-only-when-open': ('        if (!TSDrawerIsSentAway(drawer))\n            TSDrawerSlide(drawer, YES);\n', ''),
    'told-too-early': ('waits && shown ? nil : @(shown)', '@(shown)'),
    'slides-in-view': (' && !opening) || !drawerWindow', ') || !drawerWindow'),
    'handle-while-opening': ('    if (!opening)\n        TSShowDrawer', '        TSShowDrawer'),
    'behind-while-opening': ('opening ? objc_getAssociatedObject(drawer, TSDrawerNotShownYetKey) != nil : NSMinX(frame)', '!opening && NSMinX(frame)'),
    'stays-hidden': ('    if (!TSDrawerIsSentAway(drawer) || !TSDrawerLiesOverWindow(drawer))\n        TSDrawerSlide(drawer, YES);\n    else if', '    if (TSDrawerIsSentAway(drawer) && TSDrawerLiesOverWindow(drawer)) if'),
    'hidden-after-closing': ('    TSEndDrawerSlide(drawer);\n    drawer.contentView.window.alphaValue = 1;\n', '    TSEndDrawerSlide(drawer);\n'),
    'held-while-leaving': ('    objc_setAssociatedObject(window, TSLeavingFullScreenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);\n', ''),
    'never-over-again': ('                objc_setAssociatedObject(changed, TSLeavingFullScreenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);\n', ''),
    'in-front-after-leaving': ('            TSOrderDrawerWindow(drawer.contentView.window, window, NSWindowBelow);\n', '            ;\n'),
    'order-not-changed': ('    [window removeChildWindow:drawerWindow];\n', ''),
    'open-drawer-not-moved-in': ('            TSPlaceDrawer(drawer, window);\n            TSPlaceDrawerOverWindow(drawer);\n', '            TSPlaceDrawer(drawer, window);\n'),
    'no-handle': ('        TSShowDrawerWidthHandle(drawer);\n', '            ;\n'),
    'handle-at-the-screen-edge': ('right ? 0 : inner, 0, right ? inner : NSWidth(around.bounds) - inner', 'right ? NSMaxX(content.frame) : 0, 0, 8'),
    'handle-left-when-leaving': ('        TSHideDrawerWidthHandle(drawer);\n        if (TSDrawerIsSentAway', '        if (TSDrawerIsSentAway'),
    'handle-left-when-closing': ('    TSHideDrawerWidthHandle(drawer);\n    if (TSDrawerLies', '    if (TSDrawerLies'),
    'cursor-not-shown': ('- (void)mouseMoved:(NSEvent *)event\n{\n    [NSCursor.resizeLeftRightCursor set];', '- (void)mouseMoved:(NSEvent *)event\n{'),
    'closing-still-dragged': ('|| self.hidden)', ')'),
    'wrong-way': ('(right ? -moved : moved)', '(right ? moved : -moved)'),
    'inner-edge-stays': ('        frame.origin.x = NSMaxX(frame) - width;\n', '            ;\n'),
    'too-narrow': ('drawer.minContentSize.width + border', 'border'),
    'frame-not-counted': ('drawer.minContentSize.width + border', 'drawer.minContentSize.width'),
    'wider-than-the-drawer-allows': ('MIN(drawer.maxContentSize.width + border, floor(NSWidth(window.frame) / 2))', 'floor(NSWidth(window.frame) / 2)'),
    'too-wide': ('floor(NSWidth(window.frame) / 2)', 'NSWidth(window.frame)'),
    'jumps-to-the-widest': ('MAX(most, now)', 'most'),
    'jumps-to-the-narrowest': ('MIN(least, now)', 'least'),
    'past-the-limit-again': ('MAX(most, now)', 'MAX(most, startWidth)'),
    'under-the-limit-again': ('MIN(least, now)', 'MIN(least, startWidth)'),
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
@property NSUInteger frameCount;
@end
@implementation Child
- (void)setFrame:(NSRect)frame display:(BOOL)display { self.frameCount++; [super setFrame:frame display:display]; }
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
// Drags the point of the drawer's window by the first distance and, with the button still down, to the other.
static NSView *DragTo(NSWindow *window, NSPoint point, CGFloat first, CGFloat distance) {
    NSView *around = window.contentView, *hit = [around hitTest:point];
    NSPoint start = [window convertPointToScreen:point];
    NSEvent *(^event)(NSEventType, CGFloat) = ^(NSEventType type, CGFloat x) {
        return [NSEvent mouseEventWithType:type location:[window convertPointFromScreen:NSMakePoint(x, start.y)] modifierFlags:0 timestamp:0
                              windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    };
    if (![hit isKindOfClass:NSClassFromString(@"TSDrawerWidthHandle")]) return nil;
    [hit mouseDown:event(NSEventTypeLeftMouseDown, start.x)];
    if (first != distance) [hit mouseDragged:event(NSEventTypeLeftMouseDragged, start.x + first)];
    for (int step = 1; step <= 4; step++) [hit mouseDragged:event(NSEventTypeLeftMouseDragged, start.x + distance * step / 4)];
    [NSCursor.arrowCursor set];
    [hit mouseMoved:event(NSEventTypeMouseMoved, start.x)];
    Check(NSCursor.currentCursor == NSCursor.resizeLeftRightCursor, @"the pointer over the handle shows that it resizes");
    [hit mouseUp:event(NSEventTypeLeftMouseUp, start.x + distance)];
    return hit;
}
static NSView *DragBy(NSWindow *window, NSPoint point, CGFloat distance) { return DragTo(window, point, distance, distance); }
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
        Drawer *drawer = [[Drawer alloc] initWithContentSize:NSMakeSize(184, 768) preferredEdge:side.integerValue];
        drawer.minContentSize = NSMakeSize(50, 50); drawer.maxContentSize = NSMakeSize(600, 400);
        drawer.itsWindow = window; drawer.itsEdge = side.integerValue;
        // The drawer's content leaves a frame of 8 points, as AppKit does.
        drawer.itsContent = [[NSView alloc] initWithFrame:NSMakeRect(8, 7, 184, 768)];
        drawer.itsContent.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [drawerWindow.contentView addSubview:drawer.itsContent];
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
        toolbar.alphaValue = 0;
        Post(NSWindowDidMoveNotification, toolbar);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": a toolbar that is not shown takes no room"]);
        toolbar.alphaValue = 1;
        [toolbar setFrame:NSMakeRect(100, 850, 1000, 76) display:NO];
        Post(NSWindowDidMoveNotification, toolbar);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": it goes to the top again without the toolbar"]);

        // The edge beside the pages is dragged: away from the edge of the screen the drawer gets wider.
        [drawerWindow setFrame:beside display:NO];
        Post(NSWindowDidMoveNotification, drawerWindow);
        CGFloat away = right ? -1 : 1;
        NSPoint (^pagesEdge)(void) = ^{ return NSMakePoint(right ? 3 : NSWidth(drawerWindow.frame) - 3, 400); };
        NSRect (^wide)(CGFloat) = ^(CGFloat width) { return NSMakeRect(right ? 1100 - width : 100, 50, width, 800); };
        drawerWindow.frameCount = 0;
        Check(DragBy(drawerWindow, pagesEdge(), away * 120) != nil, [name stringByAppendingString:@": the drawer has a handle beside the pages"]);
        CheckFrame(drawerWindow, wide(320), [name stringByAppendingString:@": dragging it away from the edge of the screen makes the drawer wider"]);
        Check(drawerWindow.frameCount == 4, [name stringByAppendingString:@": each step of the drag puts the drawer in its place at once"]);
        Check(DragBy(drawerWindow, NSMakePoint(right ? NSWidth(drawerWindow.frame) - 3 : 3, 400), 0) == nil, [name stringByAppendingString:@": the edge of the screen has no handle"]);
        Check(DragBy(drawerWindow, NSMakePoint(160, 400), 0) == nil, [name stringByAppendingString:@": the content has no handle"]);
        DragBy(drawerWindow, pagesEdge(), away * 400);
        CheckFrame(drawerWindow, wide(500), [name stringByAppendingString:@": the drawer takes at most half of the window"]);
        DragBy(drawerWindow, pagesEdge(), away * -480);
        CheckFrame(drawerWindow, wide(66), [name stringByAppendingString:@": the drawer gets no narrower than it allows"]);
        drawer.maxContentSize = NSMakeSize(300, 400);
        DragBy(drawerWindow, pagesEdge(), away * 400);
        CheckFrame(drawerWindow, wide(316), [name stringByAppendingString:@": the drawer gets no wider than it allows"]);
        drawer.maxContentSize = NSMakeSize(600, 400);
        for (NSNumber *width in @[@60, @700]) {
            [drawerWindow setFrame:wide(width.doubleValue) display:NO];
            DragBy(drawerWindow, pagesEdge(), 0);
            CheckFrame(drawerWindow, wide(width.doubleValue), [name stringByAppendingString:@": a drawer beyond the limits does not jump"]);
        }
        // Out of the limits, into them and back without letting go.
        [drawerWindow setFrame:wide(700) display:NO];
        DragTo(drawerWindow, pagesEdge(), away * -400, 0);
        CheckFrame(drawerWindow, wide(500), [name stringByAppendingString:@": back within the limits the drawer gets no wider than half of the window"]);
        [drawerWindow setFrame:wide(60) display:NO];
        DragTo(drawerWindow, pagesEdge(), away * 200, 0);
        CheckFrame(drawerWindow, wide(66), [name stringByAppendingString:@": back within the limits the drawer gets no narrower than it allows"]);
        [drawerWindow setFrame:over display:NO];

        [window addChildWindow:sheet ordered:NSWindowAbove];
        Post(NSWindowDidMoveNotification, sheet);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": a sheet as wide as the window is not taken for the toolbar"]);
        [window removeChildWindow:sheet];

        // Closed and opened in full screen: the slide off the screen and back is not shown.
        // The handle was pressed before that.
        NSView *held = DragBy(drawerWindow, pagesEdge(), 0);
        drawer.itsState = NSDrawerClosingState; Post(NSDrawerWillCloseNotification, drawer);
        NSRect closing = drawerWindow.frame;
        [held mouseDragged:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(pagesEdge().x + away * 60, 400) modifierFlags:0
                                             timestamp:0 windowNumber:drawerWindow.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
        CheckFrame(drawerWindow, closing, [name stringByAppendingString:@": a drag going on does not resize a closing drawer"]);
        Check(held != nil, [name stringByAppendingString:@": the handle was pressed as the drawer started to close"]);
        Check(drawerWindow.alphaValue == 0, [name stringByAppendingString:@": the drawer is gone as it starts to close"]);
        Check(DragBy(drawerWindow, pagesEdge(), 0) == nil, [name stringByAppendingString:@": a closing drawer is not resized"]);
        [drawerWindow setFrame:beside display:NO];
        Post(NSWindowDidMoveNotification, drawerWindow);
        CheckFrame(drawerWindow, beside, [name stringByAppendingString:@": a closing drawer is left to AppKit"]);
        drawer.itsState = NSDrawerClosedState; Post(NSDrawerDidCloseNotification, drawer);
        Check(drawerWindow.alphaValue == 1, [name stringByAppendingString:@": a closed drawer is ready to be shown"]);
        open();
        Check(drawerWindow.alphaValue == 0, [name stringByAppendingString:@": the slide off the screen is not shown"]);
        window.lastPlace = NSWindowBelow;
        for (int step = 1; step <= 3; step++) {
            [drawerWindow setFrame:NSOffsetRect(beside, (right ? -40 : 40) * (4 - step), 0) display:NO];
            Post(NSWindowDidMoveNotification, drawerWindow);
            CheckFrame(drawerWindow, over, [name stringByAppendingString:@": from the first step of its slide the drawer is held over the edge"]);
            Check(drawerWindow.alphaValue == 1, [name stringByAppendingString:@": and shown there, before AppKit is done with it"]);
            Check(window.lastPlace == NSWindowAbove, [name stringByAppendingString:@": in front of the pages"]);
        }
        Check(DragBy(drawerWindow, pagesEdge(), 0) == nil, [name stringByAppendingString:@": it is not resized before it is open"]);
        opened();
        Check(drawerWindow.alphaValue == 1, [name stringByAppendingString:@": the open drawer is shown"]);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": opened in full screen it lies over the edge of the window"]);

        drawer.itsState = NSDrawerClosingState; Post(NSDrawerWillCloseNotification, drawer);
        drawer.itsState = NSDrawerClosedState; Post(NSDrawerDidCloseNotification, drawer);
        open(); drawer.itsState = NSDrawerOpenState; Post(NSDrawerDidOpenNotification, drawer);
        Check(drawerWindow.alphaValue == 1, [name stringByAppendingString:@": a drawer opened without a slide is shown too"]);

        // Kept by a command before AppKit has moved it at all.
        drawer.itsState = NSDrawerClosingState; Post(NSDrawerWillCloseNotification, drawer);
        drawer.itsState = NSDrawerClosedState; Post(NSDrawerDidCloseNotification, drawer);
        open(); TSDrawerSlide((NSDrawer *)drawer, YES);
        [drawerWindow setFrame:NSOffsetRect(beside, right ? -40 : 40, 0) display:NO];
        Post(NSWindowDidMoveNotification, drawerWindow);
        Check(drawerWindow.alphaValue == 1, [name stringByAppendingString:@": told to come before its first step, it comes with that step"]);
        opened();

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
        Check(DragBy(drawerWindow, pagesEdge(), 0) == nil, [name stringByAppendingString:@": out of full screen the handle is gone"]);

        window.full = YES;
        Post(NSWindowDidEnterFullScreenNotification, window);
        CheckFrame(drawerWindow, over, [name stringByAppendingString:@": in full screen again it lies over the edge of the window"]);
        Check(window.lastPlace == NSWindowAbove, [name stringByAppendingString:@": in full screen again it lies in front of the pages"]);
        // Closed in full screen and opened out of it.
        drawer.itsState = NSDrawerClosingState; Post(NSDrawerWillCloseNotification, drawer);
        drawer.itsState = NSDrawerClosedState; Post(NSDrawerDidCloseNotification, drawer);
        window.full = NO;
        open(); opened();
        Check(DragBy(drawerWindow, pagesEdge(), 0) == nil, [name stringByAppendingString:@": opened out of full screen the drawer has no handle"]);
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
    built = subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.6', '-w', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'QuartzCore',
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
