// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSDrawerAtScreenEdge.m
 */

#import "TSDrawerAtScreenEdge.h"
#import "TSDocumentWindowGlass.h"
#import "globals.h"

// The pointer cannot stop at an edge beside another display, so a strip of this width counts as the edge.
static const CGFloat TSEdgeWidth = 4;
// Hot corners, and at the top the menu bar and the toolbar.
static const CGFloat TSCornerHeight = 40;
static const NSTimeInterval TSRestBeforeOpening = 0.1;
static const NSTimeInterval TSTimeBeforeClosing = 0.15;
static const NSTimeInterval TSLookInterval = 0.025;

static const void *TSEdgeFollowerKey = &TSEdgeFollowerKey;
static const void *TSOpensAgainKey = &TSOpensAgainKey;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// Follows the pointer for one window while it is in full screen.
@interface TSDrawerEdgeFollower : NSObject
- (instancetype)initWithWindow:(NSWindow *)window;
- (void)stop;
// Puts away a drawer that the pointer brought out, and looks at the pointer again only when it moves.
- (void)rest;
// A command keeps the drawer open that the pointer brought out.
- (void)drawerWasKept;
- (void)drawerDidOpen:(NSDrawer *)drawer;
- (void)drawerDidClose;
@end

@implementation TSDrawerEdgeFollower
{
    __weak NSWindow *_window;
    NSTrackingArea *_area;
    NSTimer *_timer;
    // Since when the pointer rests at the edge, or is away from the drawer; 0 when it does not.
    NSTimeInterval _since;
    // The pointer has to leave the edge before the drawer comes out again.
    BOOL _hasToLeave;
    BOOL _closedAsPointerLeft;
}

- (instancetype)initWithWindow:(NSWindow *)window
{
    self = [super init];
    if (self) {
        _window = window;
        NSView *content = window.contentView;
        // The whole view: the edge can change sides with the source and the Preview.
        _area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                               owner:self userInfo:nil];
        [content addTrackingArea:_area];
        _hasToLeave = [self pointerIsAtEdge];
    }
    return self;
}

- (void)stop
{
    if (_area)
        [_window.contentView removeTrackingArea:_area];
    _area = nil;
    [self rest];
}

- (void)rest
{
    [self stopLooking];
    NSDrawer *drawer = _window.drawers.firstObject;
    if (TSDrawerFollowsPointer(drawer))
        [self closeDrawer:drawer];
}

- (void)dealloc
{
    [_timer invalidate];
}

- (void)mouseMoved:(NSEvent *)event
{
    [self pointerMoved];
}

- (void)mouseEntered:(NSEvent *)event
{
    [self pointerMoved];
}

- (void)mouseExited:(NSEvent *)event
{
    if (![self pointerIsAtEdge])
        _hasToLeave = NO;
}

- (void)pointerMoved
{
    if (![NSUserDefaults.standardUserDefaults boolForKey:DrawerAtScreenEdgeKey])
        return;
    if ([self pointerIsAtEdge])
        [self startLooking];
    else
        _hasToLeave = NO;
}

- (void)startLooking
{
    if (_timer)
        return;
    _since = NSProcessInfo.processInfo.systemUptime;
    __weak TSDrawerEdgeFollower *weakSelf = self;
    // Not while a menu is open or a button is held in a control: the default mode only.
    _timer = [NSTimer timerWithTimeInterval:TSLookInterval repeats:YES block:^(NSTimer *timer) {
        TSDrawerEdgeFollower *follower = weakSelf;
        if (follower)
            [follower look];
        else
            [timer invalidate];
    }];
    [NSRunLoop.currentRunLoop addTimer:_timer forMode:NSDefaultRunLoopMode];
}

- (void)stopLooking
{
    [_timer invalidate];
    _timer = nil;
    _since = 0;
}

- (BOOL)pointerIsAtEdge
{
    NSWindow *window = _window;
    if (![window respondsToSelector:@selector(fullScreenDrawerEdge)])
        return NO;
    NSRect edge = window.frame;
    if (((id<TSDrawerWindow>)window).fullScreenDrawerEdge == NSMaxXEdge)
        edge.origin.x = NSMaxX(edge) - TSEdgeWidth;
    edge.size.width = TSEdgeWidth;
    edge = NSInsetRect(edge, 0, TSCornerHeight);
    return NSMouseInRect(NSEvent.mouseLocation, edge, NO);
}

- (BOOL)pointerIsInDrawer:(NSDrawer *)drawer
{
    return [self pointerIsAtEdge] || NSMouseInRect(NSEvent.mouseLocation, drawer.contentView.window.frame, NO);
}

// Whether the drawer may be out for the pointer in this window at all.
- (BOOL)windowTakesPart
{
    NSWindow *window = _window;
    NSScreen *screen = window.screen;
    return [NSUserDefaults.standardUserDefaults boolForKey:DrawerAtScreenEdgeKey] && NSApp.isActive && window.isOnActiveSpace && screen != nil
        && (window.styleMask & NSWindowStyleMaskFullScreen)
        // Beside another app, the edge can lie in the middle of the screen.
        && NSWidth(window.frame) >= NSWidth(screen.frame)
        && ((id<TSDrawerWindow>)window).showsPreviewOfDrawer;
}

- (BOOL)mayOpen
{
    NSWindow *window = _window;
    return [self windowTakesPart] && NSEvent.pressedMouseButtons == 0 && window.attachedSheet == nil && NSApp.modalWindow == nil
        // Not through a window in front, such as the toolbar.
        && [NSWindow windowNumberAtPoint:NSEvent.mouseLocation belowWindowWithWindowNumber:0] == window.windowNumber;
}

// A search field of the drawer is being edited. The window of a drawer tells the first responder of its parent too,
// such as the source in the single window.
- (BOOL)isTypingInDrawer:(NSDrawer *)drawer
{
    NSView *content = drawer.contentView;
    NSResponder *responder = content.window.firstResponder;
    return content && content.window.isKeyWindow && [responder isKindOfClass:NSText.class] && [(NSText *)responder isDescendantOf:content];
}

- (void)look
{
    NSDrawer *drawer = _window.drawers.firstObject;
    if (drawer == nil) {
        [self stopLooking];
        return;
    }
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (TSDrawerFollowsPointer(drawer)) {
        if (drawer.state != NSDrawerOpenState && drawer.state != NSDrawerOpeningState)
            return;
        if (![self windowTakesPart]) {
            [self closeDrawer:drawer];
        } else if (TSDrawerIsSentAway(drawer)) {
            if ([self pointerIsAtEdge]) {
                _closedAsPointerLeft = NO;
                TSDrawerSlide(drawer, YES);
            }
        } else if ([self pointerIsInDrawer:drawer] || NSEvent.pressedMouseButtons != 0 || [self isTypingInDrawer:drawer]) {
            _since = 0;
        } else if (_since == 0) {
            _since = now;
        } else if (now - _since >= TSTimeBeforeClosing) {
            _closedAsPointerLeft = YES;
            [self closeDrawer:drawer];
        }
        return;
    }
    if (![self pointerIsAtEdge]) {
        _hasToLeave = NO;
        [self stopLooking];
    } else if (_hasToLeave || ![self windowTakesPart] || drawer.state == NSDrawerOpenState || drawer.state == NSDrawerOpeningState) {
        [self stopLooking];
    } else if (![self mayOpen]) {
        // After a drag to the edge the pointer has to leave it first.
        _hasToLeave = NSEvent.pressedMouseButtons != 0;
        _since = 0;
    } else if (_since == 0) {
        _since = now;
    } else if (now - _since >= TSRestBeforeOpening && drawer.state == NSDrawerClosedState) {
        _since = 0;
        _closedAsPointerLeft = NO;
        TSDrawerSetFollowsPointer(drawer, YES);
        [drawer open];
    }
}

- (void)closeDrawer:(NSDrawer *)drawer
{
    _since = 0;
    TSDrawerSlide(drawer, NO);
}

- (void)drawerDidOpen:(NSDrawer *)drawer
{
    if (!TSDrawerFollowsPointer(drawer))
        return;
    if (!_area || ![self windowTakesPart])
        [self closeDrawer:drawer];
    [self startLooking];
}

- (void)drawerWasKept
{
    [self stopLooking];
    _closedAsPointerLeft = NO;
}

- (void)drawerDidClose
{
    // Not when the pointer left and came back while the drawer went in.
    _hasToLeave = !_closedAsPointerLeft && [self pointerIsAtEdge];
    _closedAsPointerLeft = NO;
}

@end

static TSDrawerEdgeFollower *_Nullable TSEdgeFollowerOf(NSWindow *_Nullable window)
{
    return window ? objc_getAssociatedObject((NSWindow *_Nonnull)window, TSEdgeFollowerKey) : nil;
}

BOOL TSDrawerKeepOpen(NSDrawer *drawer)
{
    if (!TSDrawerFollowsPointer(drawer))
        return NO;
    if (drawer.state == NSDrawerClosedState) {
        // It never came out: the command opens it, to stay.
        TSDrawerSetFollowsPointer(drawer, NO);
        return NO;
    }
    if (drawer.state == NSDrawerOpenState || drawer.state == NSDrawerOpeningState) {
        TSDrawerSetFollowsPointer(drawer, NO);
        [TSEdgeFollowerOf(drawer.parentWindow) drawerWasKept];
        // Also from its way out.
        TSDrawerSlide(drawer, YES);
        [drawer.parentWindow invalidateRestorableState];
    } else {
        // AppKit does not open a drawer on its way in.
        objc_setAssociatedObject(drawer, TSOpensAgainKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return YES;
}

void TSDrawerAskFor(NSDrawer *drawer)
{
    if (TSDrawerKeepOpen(drawer))
        return;
    if (TSDrawerIsSentAway(drawer) && drawer.state != NSDrawerClosingState) {
        TSDrawerSlide(drawer, YES);
        [drawer.parentWindow invalidateRestorableState];
    } else if (drawer.state == NSDrawerClosingState && (drawer.parentWindow.styleMask & NSWindowStyleMaskFullScreen)) {
        // Already unseen there, and AppKit does not open it before it has closed.
        objc_setAssociatedObject(drawer, TSOpensAgainKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

void TSDrawerToggle(NSDrawer *drawer, id sender)
{
    if (!drawer)
        return;
    if (drawer.state == NSDrawerClosingState && objc_getAssociatedObject(drawer, TSOpensAgainKey)) {
        objc_setAssociatedObject(drawer, TSOpensAgainKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (TSDrawerKeepOpen(drawer))
        return;
    if (drawer.state == NSDrawerClosingState && (drawer.parentWindow.styleMask & NSWindowStyleMaskFullScreen)) {
        TSDrawerAskFor(drawer);
        return;
    }
    BOOL out = drawer.state == NSDrawerOpenState || drawer.state == NSDrawerOpeningState;
    if (out && ((drawer.parentWindow.styleMask & NSWindowStyleMaskFullScreen) || TSDrawerIsSentAway(drawer))) {
        TSDrawerSlide(drawer, TSDrawerIsSentAway(drawer));
        [drawer.parentWindow invalidateRestorableState];
    } else
        [drawer toggle:sender];
}

void TSDrawerGiveKeysTo(NSView *view)
{
    if (!TSDrawerFollowsPointer(view.window.drawers.firstObject))
        return;
    // The list in the drawer takes the keys once more as the click ends.
    dispatch_async(dispatch_get_main_queue(), ^{
        [view.window makeFirstResponder:view];
        [view.window makeKeyWindow];
    });
}

static void TSFollowEdge(NSWindow *window)
{
    if ([window respondsToSelector:@selector(fullScreenDrawerEdge)] && !TSEdgeFollowerOf(window))
        objc_setAssociatedObject(window, TSEdgeFollowerKey, [[TSDrawerEdgeFollower alloc] initWithWindow:window], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void TSDrawerAtScreenEdgeInstall(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        // Also when the window stays in full screen after all.
        for (NSNotificationName name in @[NSWindowDidEnterFullScreenNotification, TSWindowDidFailToExitFullScreenNotification])
            [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *notification) {
                NSWindow *window = notification.object;
                if (window)
                    TSFollowEdge(window);
            }];
        [center addObserverForName:NSWindowWillExitFullScreenNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
            NSWindow *window = notification.object;
            [TSEdgeFollowerOf(window) stop];
            if (window)
                objc_setAssociatedObject(window, TSEdgeFollowerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }];
        [center addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
            [TSEdgeFollowerOf(notification.object) rest];
        }];
        [center addObserverForName:NSDrawerDidOpenNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
            NSDrawer *drawer = notification.object;
            [TSEdgeFollowerOf(drawer.parentWindow) drawerDidOpen:drawer];
        }];
        [center addObserverForName:NSDrawerDidCloseNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
            NSDrawer *drawer = notification.object;
            TSDrawerEdgeFollower *follower = TSEdgeFollowerOf(drawer.parentWindow);
            [follower drawerDidClose];
            TSDrawerSetFollowsPointer(drawer, NO);
            if (objc_getAssociatedObject(drawer, TSOpensAgainKey)) {
                objc_setAssociatedObject(drawer, TSOpensAgainKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [drawer open];
            }
        }];
    });
}

#pragma clang diagnostic pop
