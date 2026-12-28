// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSDrawerPlace.h
 *
 * Where a drawer is shown, and whether it was opened to stay (#122). In full screen TeXShop chooses the
 * side: AppKit finds room on neither side there, and would choose by the other displays.
 */

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

// A document window that has a drawer.
@protocol TSDrawerWindow
// The side of the window its drawer lies on in full screen.
@property (nonatomic, readonly) NSRectEdge fullScreenDrawerEdge;
// NO while the Preview the drawer belongs to is folded away.
@property (nonatomic, readonly) BOOL showsPreviewOfDrawer;
@end

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// The side the drawer is shown on, or would be shown on now.
static inline NSRectEdge TSDrawerShownEdge(NSDrawer *drawer)
{
    NSWindow *window = drawer.parentWindow;
    if ((window.styleMask & NSWindowStyleMaskFullScreen) && [window respondsToSelector:@selector(fullScreenDrawerEdge)])
        return ((id<TSDrawerWindow>)window).fullScreenDrawerEdge;
    return drawer.edge;
}

// YES from when the pointer at the edge of the screen opens the drawer until it has closed or is kept open.
static inline BOOL TSDrawerFollowsPointer(NSDrawer *_Nullable drawer)
{
    return drawer != nil && [objc_getAssociatedObject((NSDrawer *_Nonnull)drawer, @selector(showsPreviewOfDrawer)) boolValue];
}

static inline void TSDrawerSetFollowsPointer(NSDrawer *drawer, BOOL follows)
{
    objc_setAssociatedObject(drawer, @selector(showsPreviewOfDrawer), follows ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The state of the drawer as the user chose it: closed while the drawer only follows the pointer.
static inline NSInteger TSDrawerChosenState(NSDrawer *_Nullable drawer)
{
    return drawer == nil || TSDrawerFollowsPointer(drawer) ? NSDrawerClosedState : drawer.state;
}

#pragma clang diagnostic pop

NS_ASSUME_NONNULL_END
