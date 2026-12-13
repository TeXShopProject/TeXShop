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
 * $Id: TSLaTeXPanelController.h 108 2006-02-10 13:50:25Z fingolfin $
 *
 * Created by lenglin on Sun Aug 26 2001.
 *
 */

#import <AppKit/AppKit.h>


@interface TSLaTeXPanelController : NSWindowController
{
	IBOutlet id environbuttonmatrix;
	IBOutlet id functionsbuttonmatrix;
	IBOutlet id greekbuttonmatrix;
	IBOutlet id intlbuttonmatrix;
	IBOutlet id mathbuttonmatrix;
	IBOutlet id symbolsbuttonmatrix;
	IBOutlet id typefacebuttonmatrix;
	// added by Georg Klein
	IBOutlet id custombuttonmatrix;
	// end add
	NSNotificationCenter *notifcenter;
	BOOL shown; //YES if user has chosen to display panel
}

+ (id)sharedInstance;
- (IBAction)putenvironments:(id)sender;
- (IBAction)putfunctions1:(id)sender;
- (IBAction)putgreek:(id)sender;
- (IBAction)putintl:(id)sender;
- (IBAction)putmath:(id)sender;
- (IBAction)putsymbols:(id)sender;
- (IBAction)puttypeface:(id)sender;
- (IBAction)putcustomized:(id)sender;
- (void)hideWindow:(id)sender;
/// Show LaTeX Panel in the settings: the panel is to be shown from now on, as Window › LaTeX Panel… does, and comes up
/// at once only while a source window (or one window with the source) is in front; with no document, or a PDF in
/// front, it comes up with the next source window.
- (void)showWithSourceInFront:(BOOL)sourceInFront;
/// Whether, among `orderedWindows` (front to back, those not visible passed over), the first window of a document is a
/// source window or the one window with the source. A Preview window comes first as such whatever owns it: a
/// document's Preview is tied to it by its nib (TSPreviewWindow document), not by a window controller.
+ (BOOL)isSourceWindowInFrontOf:(NSArray<NSWindow *> *_Nonnull)orderedWindows;
/// Show LaTeX Panel from the settings: showWithSourceInFront: with the windows of the application as they are now.
- (void)showFromSettings;
/// The panel, when it is to be shown, comes forward each time `window` (a source window, or the one window with the
/// source) becomes key; a document tells the panel of each such window it has. Nil (no such window) observes nothing.
- (void)observeSourceWindow:(NSWindow *_Nullable)window;
/// Whether the panel is to be shown (when a source window is in front).
@property (readonly, getter=isToBeShown) BOOL toBeShown;
- (void)setIconTemplate:(BOOL)value;
@end
