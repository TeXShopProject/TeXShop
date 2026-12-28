// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSDrawerAtScreenEdge.h
 *
 * In full screen, the drawer comes out when the pointer rests at the edge of the screen, and goes in when the
 * pointer leaves it (#122, Settings › Preview). A drawer opened with a command stays open as before.
 */

#import <Cocoa/Cocoa.h>
#import "TSDrawerPlace.h"

NS_ASSUME_NONNULL_BEGIN

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// Follows the pointer in the document windows that go into full screen from now on. Called after
// TSDocumentWindowPrepareTrio, whose part of opening and closing a drawer comes first.
void TSDrawerAtScreenEdgeInstall(void);

// Keeps a drawer open that the pointer brought out. NO for any other drawer, which the command
// opens or closes itself.
BOOL TSDrawerKeepOpen(NSDrawer *_Nullable drawer);

// Something in the drawer is asked for, such as its search field: a drawer that the pointer brought out stays,
// and in full screen one on its way out comes back. Any other is left to the caller.
void TSDrawerAskFor(NSDrawer *drawer);

// Preview › Drawer: opens the drawer to stay, or closes it.
void TSDrawerToggle(NSDrawer *_Nullable drawer, id _Nullable sender);

// The view that a click in a drawer following the pointer has moved to another place takes the keys.
void TSDrawerGiveKeysTo(NSView *view);

#pragma clang diagnostic pop

NS_ASSUME_NONNULL_END
