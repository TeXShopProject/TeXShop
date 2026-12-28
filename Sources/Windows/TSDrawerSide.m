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
