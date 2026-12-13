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

// The symbol of a drawer button for the side: sidebar.left, or sidebar.right for the right side.
NSString *TSDrawerSideSymbolName(NSRectEdge edge);

// The toolbar item shows the side of the drawer it opens and closes, and follows it from now on.
// The drawer is asked for each time: the item can be made before the Preview has its drawer, and
// the drawer goes to the single window and back.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
void TSDrawerSideTrackToolbarItem(NSToolbarItem *item, NSDrawer *_Nullable (^drawer)(void));
#pragma clang diagnostic pop

NS_ASSUME_NONNULL_END
