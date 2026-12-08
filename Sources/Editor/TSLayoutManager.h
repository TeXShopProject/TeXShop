/*
 TSLayoutManager.h 
 Created by Terada on Feb 2011.
 
 ------------
 TSLayoutManager is based on CotEditor - CELayoutManager (written by nakamuxu – http://www.aynimac.com/)
 CotEditor Copyright (c) 2004-2007 nakamuxu, All rights reserved.
 CotEditor is released under GNU General Public License, http://www.gnu.org/copyleft/gpl.html
 arranged by Terada, Feb 2011.
 -------------------------------------------------
 
 ------------
 CELayoutManager is based on Smultron - SMLLayoutManager (written by Peter Borg – http://smultron.sourceforge.net)
 Smultron Copyright (c) 2004 Peter Borg, All rights reserved.
 Smultron is released under GNU General Public License, http://www.gnu.org/copyleft/gpl.html
 arranged by nakamuxu, Jan 2005.
 -------------------------------------------------
 
 This program is free software; you can redistribute it and/or
 modify it under the terms of the GNU General Public License
 as published by the Free Software Foundation; either version 2
 of the License, or (at your option) any later version.
 
 This program is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.
 
 You should have received a copy of the GNU General Public License
 along with this program; if not, write to the Free Software
 Foundation, Inc., 59 Temple Place - Suite 330, Boston, MA  02111-1307, USA. 
 
 =================================================
 */

#import <Cocoa/Cocoa.h>
#import "TSAdvancedFindHighlights.h"

// Draws the Advanced Find panel's highlights over the background (TSAdvancedFindHighlightDrawing).
@interface TSLayoutManager : NSLayoutManager <TSAdvancedFindHighlightDrawing> {
//    NSArray *tabCharacters;
//    NSArray *newLineCharacters;
//    NSArray *fullwidthSpaceCharacters;
//    NSArray *spaceCharacters;
	BOOL invisibleCharactersShowing;
	/// Drawing the glyphs where the text of a match of Highlight All shows: in its match text color.
	BOOL drawingMatchText;
	/// The layouts of the markers and empty lines, kept for all the parts that Highlight All draws in one call.
	NSMutableDictionary *markerCache;
}

@property (retain) NSArray *tabCharacters;
@property (retain) NSArray *nextLineCharacters;
@property (retain) NSArray *fullwidthSpaceCharacters;
@property (retain) NSArray *spaceCharacters;
/// The color of the marks of the invisible characters: that of the theme of the document whose text this draws, which
/// the document hands over with its theme's colors. Without one, the text color of the system.
@property (strong) NSColor *invisibleCharacterColor;
/// Draws the marker of tabs whatever the settings of invisible characters, in the kind the settings choose: the sample
/// of a theme in Settings shows it.
@property (assign) BOOL alwaysShowsTabMarker;

- (void)setInvisibleCharactersEnabled:(BOOL)enabled;
@end
