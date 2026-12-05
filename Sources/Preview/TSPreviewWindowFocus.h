#pragma once
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>

NS_ASSUME_NONNULL_BEGIN

// A PDF view draws its selection blue while its window is key and gray while it is not.
// PDFKit follows the window with three notifications it observes in -viewDidMoveToWindow,
// naming the view's window as the sender. It takes them off in -viewWillMoveToWindow: only
// when the view leaves for no window. So a view taken out of its window (as when the source
// and the Preview are put in one window, or a part of a split is hidden) then listens to
// every window, and one moved straight to another window still listens to the first. When
// a menu opened from the toolbar closes, its own window stops being key, and such a view
// then draws its selection gray although its window is still key (macOS 27).
// After each move the three are observed again for the view's own window only, and the
// selection takes the state that window is in now.
static inline void TSPreviewFollowOwnWindowFocus(PDFView *view)
{
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSWindow *_Nullable window = view.window;
    NSArray<NSNotificationName> *names = @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification,
                                           NSWindowDidChangeScreenNotification];
    NSArray<NSString *> *selectors = @[@"windowDidBecomeKey:", @"windowDidResignKey:", @"windowDidChangeScreen:"];
    for (NSUInteger i = 0; i < names.count; i++) {
        SEL selector = NSSelectorFromString(selectors[i]);
        if (![view respondsToSelector:selector])
            continue;
        [center removeObserver:view name:names[i] object:nil];
        if (window != nil)
            [center addObserver:view selector:selector name:names[i] object:window];
    }
    if (window == nil)
        return;
    SEL follow = NSSelectorFromString(window.isKeyWindow ? @"windowDidBecomeKey:" : @"windowDidResignKey:");
    if (![view respondsToSelector:follow])
        return;
    NSNotification *state = [NSNotification notificationWithName:window.isKeyWindow ? NSWindowDidBecomeKeyNotification
                                                                                    : NSWindowDidResignKeyNotification
                                                          object:window];
    ((void (*)(id, SEL, NSNotification *))[view methodForSelector:follow])(view, follow, state);
}

NS_ASSUME_NONNULL_END
