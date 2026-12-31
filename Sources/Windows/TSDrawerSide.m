/*
 * TSDrawerSide.m
 *
 * See TSDrawerSide.h. -[NSDrawer edge] of a closed drawer is the side -[NSDrawer open] opens it on:
 * open asks edge, which then chooses the side as AppKit does when it opens a drawer.
 */

#import "TSDrawerSide.h"
#import "TSDrawerPlace.h"
#import <objc/runtime.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

NSString *TSDrawerSideSymbolName(NSRectEdge edge)
{
    return edge == NSMaxXEdge ? @"sidebar.right" : @"sidebar.left";
}

static NSMapTable<NSToolbarItem *, NSDrawer *_Nullable (^)(void)> *TSDrawerItems;
static const void *TSDrawerSymbolKey = &TSDrawerSymbolKey;

static void TSDrawerSideShow(NSToolbarItem *item, NSDrawer *_Nullable drawer)
{
    NSString *name = TSDrawerSideSymbolName(drawer ? TSDrawerShownEdge((NSDrawer *_Nonnull)drawer) : NSMinXEdge);
    if ([objc_getAssociatedObject(item, TSDrawerSymbolKey) isEqual:name])
        return;
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:item.image.accessibilityDescription];
    if (image == nil)
        return;
    objc_setAssociatedObject(item, TSDrawerSymbolKey, name, OBJC_ASSOCIATION_COPY_NONATOMIC);
    item.image = image;
}

// The items of that drawer, those of a drawer of that window, or all.
static void TSDrawerSideUpdateFor(id _Nullable object)
{
    for (NSToolbarItem *item in TSDrawerItems.keyEnumerator.allObjects) {
        NSDrawer *_Nullable (^find)(void) = [TSDrawerItems objectForKey:item];
        NSDrawer *drawer = find ? find() : nil;
        if ([object isKindOfClass:NSDrawer.class] && object != drawer)
            continue;
        if ([object isKindOfClass:NSWindow.class] && (drawer == nil || object != drawer.parentWindow))
            continue;
        TSDrawerSideShow(item, drawer);
    }
}

// The items the notification is about.
static void TSDrawerSideUpdate(NSNotification *notification)
{
    TSDrawerSideUpdateFor(notification.object);
}

void TSDrawerSideRefresh(NSDrawer *drawer)
{
    TSDrawerSideUpdateFor(drawer);
}

static const void *TSDrawerRestoredEdgeKey = &TSDrawerRestoredEdgeKey;

void TSDrawerKeepRestoredEdge(NSDrawer *_Nullable drawer, NSRectEdge edge)
{
    if (drawer)
        objc_setAssociatedObject((NSDrawer *_Nonnull)drawer, TSDrawerRestoredEdgeKey, @(edge), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The edge of a drawer around its contents: AppKit opens a drawer with contents of 200 points on a side
// with 211 points of room.
static const CGFloat TSDrawerBorder = 11;

static BOOL TSDrawerHasRoom(NSDrawer *drawer, NSRectEdge edge)
{
    NSWindow *window = drawer.parentWindow;
    if (window.screen == nil)
        return YES;
    NSRect screen = window.screen.visibleFrame, frame = window.frame;
    CGFloat room = edge == NSMinXEdge ? NSMinX(frame) - NSMinX(screen) : NSMaxX(screen) - NSMaxX(frame);
    return room >= drawer.contentSize.width + TSDrawerBorder;
}

// The side it was on, or the other one if there is room only there.
static NSRectEdge TSDrawerEdgeWithRoom(NSDrawer *drawer, NSRectEdge edge)
{
    NSRectEdge other = edge == NSMinXEdge ? NSMaxXEdge : NSMinXEdge;
    BOOL fullScreen = (drawer.parentWindow.styleMask & NSWindowStyleMaskFullScreen) != 0;
    if (!fullScreen && !TSDrawerHasRoom(drawer, edge) && TSDrawerHasRoom(drawer, other))
        return other;
    return edge;
}

void TSDrawerOpenRestored(NSDrawer *_Nullable drawer)
{
    if (!drawer)
        return;
    NSNumber *kept = objc_getAssociatedObject((NSDrawer *_Nonnull)drawer, TSDrawerRestoredEdgeKey);
    objc_setAssociatedObject((NSDrawer *_Nonnull)drawer, TSDrawerRestoredEdgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (kept == nil) {
        [drawer open];
        return;
    }
    NSRectEdge edge = (NSRectEdge)kept.unsignedIntegerValue;
    if (drawer.state == NSDrawerClosedState) {
        [drawer openOnEdge:TSDrawerEdgeWithRoom((NSDrawer *_Nonnull)drawer, edge)];
        return;
    }
    if (drawer.edge == TSDrawerEdgeWithRoom((NSDrawer *_Nonnull)drawer, edge)) {
        [drawer open];
        return;
    }
    // Already out on the other side (the hidden setting PreviewDrawerOpen puts it out as the Preview
    // opens): it changes sides once it is in. Waiting ends as well when it starts to open before that.
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    __weak NSDrawer *waiting = drawer;
    __block id closed = nil, opening = nil;
    void (^stopWaiting)(void) = ^{
        [center removeObserver:closed];
        [center removeObserver:opening];
        closed = nil;
        opening = nil;
    };
    opening = [center addObserverForName:NSDrawerWillOpenNotification object:drawer queue:nil
                              usingBlock:^(NSNotification *note) { stopWaiting(); }];
    closed = [center addObserverForName:NSDrawerDidCloseNotification object:drawer queue:nil
                             usingBlock:^(NSNotification *note) {
        stopWaiting();
        NSDrawer *now = waiting;
        if (now)
            [now openOnEdge:TSDrawerEdgeWithRoom((NSDrawer *_Nonnull)now, edge)];
    }];
    [drawer close];
}

void TSCheckDrawerItem(NSMenuItem *item, NSDrawer *_Nullable drawer)
{
    NSInteger state = TSDrawerChosenState(drawer);
    item.state = (state == NSDrawerOpenState || state == NSDrawerOpeningState) ? NSControlStateValueOn : NSControlStateValueOff;
}

void TSDrawerSideTrackToolbarItem(NSToolbarItem *item, NSDrawer *_Nullable (^drawer)(void))
{
    if (TSDrawerItems == nil) {
        TSDrawerItems = [NSMapTable weakToStrongObjectsMapTable];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        // The window of the drawer moves, resizes or goes to another screen; the drawer goes to the
        // single window or back to the Preview window, which then comes to the front; the drawer opens
        // or closes; the screens change.
        for (NSNotificationName name in @[NSWindowDidMoveNotification, NSWindowDidResizeNotification,
                                          NSWindowDidChangeScreenNotification, NSWindowDidBecomeKeyNotification,
                                          NSWindowDidBecomeMainNotification, NSWindowDidEnterFullScreenNotification,
                                          NSWindowDidExitFullScreenNotification, NSDrawerWillOpenNotification,
                                          NSDrawerDidOpenNotification, NSDrawerDidCloseNotification,
                                          NSApplicationDidChangeScreenParametersNotification])
            [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *notification) {
                TSDrawerSideUpdate(notification);
            }];
    }
    [TSDrawerItems setObject:[drawer copy] forKey:item];
    TSDrawerSideShow(item, drawer());
}

#pragma clang diagnostic pop
