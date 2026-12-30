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
 * $Id: TSConsoleWindow.h 108 2006-02-10 13:50:25Z fingolfin $
 *
 * Originally part of TSDocument. Broken out by dirk on Tue Jan 09 2001.
 *
 */

#import <AppKit/NSWindow.h>
#import <AppKit/NSWindowRestoration.h>

@class TSDocument;

// macOS keeps an open console, and brings it back in its place among the windows on the next launch (#71).
extern NSUserInterfaceItemIdentifier const TSConsoleWindowRestorationIdentifier;

@interface TSConsoleWindow : NSWindow <NSWindowRestoration>
{
//	TSDocument	*myDocument;
//	BOOL		firstResize;
}

@property           BOOL        firstResize;
@property (weak)  TSDocument   *myDocument;
// Counted so that putting the console back after typesetting began can tell whether it was made key,
// or closed, meanwhile.
@property           NSUInteger  keyCount;
@property           NSUInteger  hideCount;

- (void) doChooseMethod: sender;
- (void) doError: sender;
- (void) doTypeset: sender;
- (void) doAlternateTypeset: sender;
- (void) displayLog: sender;
- (void) displayConsole: sender;
- (void) associatedWindow: (id)sender;
- (void) abort: sender;
- (void) trashAUXFiles: sender;
- (IBAction) convertTiff:(id)sender;
- (TSDocument *)document;
- (NSRect)windowWillUseStandardFrame:(NSWindow *)window defaultFrame:(NSRect)defaultFrame;
- (NSSize)windowWillResize:(NSWindow *)window toSize:(NSSize)proposedFrameSize;

@end
