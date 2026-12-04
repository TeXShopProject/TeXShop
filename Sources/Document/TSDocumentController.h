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
 * $Id: TSDocumentController.h 260 2007-08-08 22:51:09Z richard_koch $
 *
 * Created by Richard Koch on Sun Feb 16 2003.
 *
 */

#import <Cocoa/Cocoa.h>
#import "TSOwnTextFileOpening.h"

@interface TSDocumentController : NSDocumentController <TSOwnTextFileOpening>
{
	NSView				*encodingView;
	NSPopUpButton		*encodingMenu;
	NSStringEncoding	_encoding;
	BOOL				doList;
	NSStringEncoding	_chosenEncoding;
	NSMutableSet		*_chosenEncodingURLs;
}
- (IBAction)openDocument:(id)sender;
- (IBAction)newDocumentFromStationery: (id)sender;
- (void)initializeEncoding;
- (NSInteger)runModalOpenPanel:(NSOpenPanel *)openPanel forTypes:(NSArray *)extensions;
- (NSStringEncoding)encoding;
// The encoding chosen in the Open dialog for url, if one was chosen; it is used once.
- (BOOL)takeEncoding:(NSStringEncoding *)encoding chosenForURL:(NSURL *)url;
// The shared document controller when it is TeXShop's (MainMenu makes it so); nil otherwise.
+ (TSDocumentController *)sharedTeXShopController;
- (void)noteNewRecentDocument:(NSDocument *)aDocument;
- (void)listDocument:(BOOL)value;
// Quitting asks about unsaved annotations: while the documents are reviewed, closing one uses
// the answer given for quitting.
+ (BOOL)reviewingForQuit;
- (BOOL)annotationsMayBeDiscardedOnQuit;
- (void)revokeAnnotationDiscardsForQuit;
// - (id)openDocumentWithContentsOfURL:(NSURL *)absoluteURL display:(BOOL)displayDocument error:(NSError **)outError; // Support Stationery bit?

@end
