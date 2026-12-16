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

NS_ASSUME_NONNULL_BEGIN

@interface TSLaTeXPanelController : NSWindowController
{
	IBOutlet id _Null_unspecified environbuttonmatrix;
	IBOutlet id _Null_unspecified functionsbuttonmatrix;
	IBOutlet id _Null_unspecified greekbuttonmatrix;
	IBOutlet id _Null_unspecified intlbuttonmatrix;
	IBOutlet id _Null_unspecified mathbuttonmatrix;
	IBOutlet id _Null_unspecified symbolsbuttonmatrix;
	IBOutlet id _Null_unspecified typefacebuttonmatrix;
	// added by Georg Klein
	IBOutlet id _Null_unspecified custombuttonmatrix;
	// end add
	// The page of arrows and logic, which the compiled panels do not have: made from the Math page as the nib is loaded.
	IBOutlet id _Null_unspecified arrowsbuttonmatrix;
	NSNotificationCenter *_Nullable notifcenter;
	BOOL shown; //YES if user has chosen to display panel
}

/// The one panel, made from its nib the first time it is asked for.
+ (instancetype)sharedInstance;
- (IBAction)putenvironments:(nullable id)sender;
- (IBAction)putfunctions1:(nullable id)sender;
- (IBAction)putgreek:(nullable id)sender;
- (IBAction)putintl:(nullable id)sender;
- (IBAction)putmath:(nullable id)sender;
- (IBAction)putsymbols:(nullable id)sender;
- (IBAction)puttypeface:(nullable id)sender;
- (IBAction)putcustomized:(nullable id)sender;
- (IBAction)putarrows:(nullable id)sender;
- (void)hideWindow:(nullable id)sender;
/// Show LaTeX Panel in the settings: the panel is to be shown from now on, as Window › LaTeX Panel… does, and comes up
/// at once only while a source window (or one window with the source) is in front; with no document, or a PDF in
/// front, it comes up with the next source window.
- (void)showWithSourceInFront:(BOOL)sourceInFront;
/// Whether, among `orderedWindows` (front to back, those not visible passed over), the first window of a document is a
/// source window or the one window with the source. A Preview window comes first as such whatever owns it: a
/// document's Preview is tied to it by its nib (TSPreviewWindow document), not by a window controller.
+ (BOOL)isSourceWindowInFrontOf:(NSArray<NSWindow *> *)orderedWindows;
/// Show LaTeX Panel from the settings: the panel comes up at once, as with Window › LaTeX Panel…, whatever window is in
/// front.
- (void)showFromSettings;
/// The window the panel inserts in: among `orderedWindows` (front to back), the first visible source window or one
/// window with the source, whatever comes before it (the source window last in front); nil for none.
+ (nullable NSWindow *)sourceWindowToInsertInOf:(NSArray<NSWindow *> *)orderedWindows;
/// The test document the panel inserts in instead: the one shown in the first visible window of `orderedWindows` that
/// is not a panel (the test document of Settings › LaTeX Panel in front of the source windows); nil for none.
+ (nullable NSView *)testDocumentToInsertInOf:(NSArray<NSWindow *> *)orderedWindows;
/// The tooltip of a button: its name, then what `help` tells (what it is for, and Custom for a button of the user's),
/// one per line; only the command when the name is the command itself.
+ (NSString *)toolTipWithName:(NSString *)name command:(nullable NSString *)command help:(nullable NSString *)help;
/// The panel, when it is to be shown, comes forward each time `window` (a source window, or the one window with the
/// source) becomes key; a document tells the panel of each such window it has. Nil (no such window) observes nothing.
- (void)observeSourceWindow:(NSWindow *_Nullable)window;
/// Whether the panel is to be shown (when a source window is in front).
@property (readonly, getter=isToBeShown) BOOL toBeShown;
- (void)setIconTemplate:(BOOL)value;
@end

NS_ASSUME_NONNULL_END
