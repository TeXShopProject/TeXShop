/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2005 Richard Koch
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * $Id: TSToolbarController.h 108 2006-02-10 13:50:25Z fingolfin $
 *
 * Created by Anton Leuski on Sun Feb 03 2002.
 * Parts of this code are taken from Apple's example SimpleToolbar.
 *
 */

#import <Cocoa/Cocoa.h>
#import "TSDocument.h"

// After a window is split or unsplit, its split toolbar buttons show what a click
// does next (TSSplitToggleCue.h).
void TSSplitToggleItemsFollowSplit(void);

@interface TSDocument (ToolbarSupport)

- (void) setupToolbar;
- (void) showMouseToolInToolbars: (NSInteger)tool;
- (NSToolbarItem *) toolbar: (NSToolbar *)toolbar itemForItemIdentifier: (NSString *) itemIdent willBeInsertedIntoToolbar:(BOOL) willBeInserted;
- (NSArray *) toolbarDefaultItemIdentifiers: (NSToolbar *) toolbar;
- (NSArray *) toolbarAllowedItemIdentifiers: (NSToolbar *) toolbar;
- (void) toolbarWillAddItem: (NSNotification *) notif;
- (void) toolbarDidRemoveItem: (NSNotification *) notif;
- (void) keepSidesInFullSplitToolbar;
// Gives a source toolbar saved before 6.00 the Theme item once.
- (void) installWindowThemeToolbarItemOnce: (NSToolbar *)toolbar;
// A view in an item of the single window's toolbar that belongs to the Preview, as its search field.
- (BOOL) fullSplitToolbarItemOfPreviewHoldsView: (NSView *)view;
- (BOOL) validateToolbarItem: (NSToolbarItem *) toolbarItem;
@end
