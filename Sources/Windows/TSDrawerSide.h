/*
 * TSDrawerSide.h
 *
 * The toolbar button of the drawer shows the side of the window the drawer is on, or, while it is
 * closed, the side it would open on now (#102). AppKit opens a drawer on the side it last opened on
 * (at first the preferred side) when it fits there on the screen, else on the other side; the edge
 * of a closed drawer is that side, worked out by AppKit when it is asked. The button follows it as
 * the window moves, resizes or goes to another screen, and as the screens change.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Preview › Drawer: the Preview opens and closes its drawer.
@protocol TSDrawerToggling
- (void)toggleDrawer:(nullable id)sender;
@end

// The symbol of a drawer button for the side: sidebar.left, or sidebar.right for the right side.
NSString *TSDrawerSideSymbolName(NSRectEdge edge);

// The toolbar item shows the side of the drawer it opens and closes, and follows it from now on.
// The drawer is asked for each time: the item can be made before the Preview has its drawer, and
// the drawer goes to the single window and back.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
void TSDrawerSideTrackToolbarItem(NSToolbarItem *item, NSDrawer *_Nullable (^drawer)(void));

// The toolbar items of the drawer show its side again: after it has gone to another window, which
// was brought to the front before.
void TSDrawerSideRefresh(NSDrawer *drawer);

// On the next launch a drawer opens on the side it was on. AppKit starts from the side it prefers, and in
// full screen it finds room on neither side. The drawer opens on the other side if there is room only there.
void TSDrawerKeepRestoredEdge(NSDrawer *_Nullable drawer, NSRectEdge edge);
void TSDrawerOpenRestored(NSDrawer *_Nullable drawer);

// Preview › Drawer is checked while the drawer is open or opening, and not while it closes; it is
// not checked without a drawer, as for the Experiment panel or with no document.
void TSCheckDrawerItem(NSMenuItem *item, NSDrawer *_Nullable drawer);
#pragma clang diagnostic pop

NS_ASSUME_NONNULL_END
