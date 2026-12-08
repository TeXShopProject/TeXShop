/*
 TSLayoutManager.m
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

#import "globals.h"
#import "TSLayoutManager.h"
#import "TSInvisibleCharacters.h"
#import "TSThemeSystemColor.h"

// Gives control characters the width of the marker drawn over them.
@interface TSControlCharacterTypesetter : NSATSTypesetter
@end

@implementation TSControlCharacterTypesetter

- (NSTypesetterControlCharacterAction)actionForControlCharacterAtIndex:(NSUInteger)charIndex
{
    if (TSIsShownControlCharacter([self.attributedString.string characterAtIndex:charIndex]))
        return NSTypesetterWhitespaceAction;
    return [super actionForControlCharacterAtIndex:charIndex];
}

- (NSRect)boundingBoxForControlGlyphAtIndex:(NSUInteger)glyphIndex
                           forTextContainer:(NSTextContainer *)textContainer
                       proposedLineFragment:(NSRect)proposedRect
                              glyphPosition:(NSPoint)glyphPosition
                             characterIndex:(NSUInteger)charIndex
{
    NSRect rect = [super boundingBoxForControlGlyphAtIndex:glyphIndex forTextContainer:textContainer
                                      proposedLineFragment:proposedRect glyphPosition:glyphPosition characterIndex:charIndex];
    if (TSIsShownControlCharacter([self.attributedString.string characterAtIndex:charIndex])) {
        NSFont *font = [self.attributedString attribute:NSFontAttributeName atIndex:charIndex effectiveRange:NULL]
            ?: [NSFont userFixedPitchFontOfSize:12];
        rect.size.width = [TSControlCharacterMarker sizeWithAttributes:@{NSFontAttributeName: font}].width;
    }
    return rect;
}

@end

@implementation TSLayoutManager {
    /// In the drawing under way: the appearance as which the selection of the view, not in use, is drawn
    /// (TSThemeFillBackground), or nil; and the color the selected glyphs drawn now are given there, or nil.
    NSAppearance *_Nullable inactiveSelectionAppearance;
    NSColor *_Nullable inactiveSelectionTextColor;
}
- (id)init
{
	self = [super init];
    self.typesetter = [TSControlCharacterTypesetter new];
    self.tabCharacters = TSInvisibleMarkers(TabCharacterKindKey);
    self.nextLineCharacters = TSInvisibleMarkers(NewLineCharacterKindKey);
    self.fullwidthSpaceCharacters = TSInvisibleMarkers(FullwidthSpaceCharacterKindKey);
    self.spaceCharacters = TSInvisibleMarkers(SpaceCharacterKindKey);
	return self;
}

- (void)setInvisibleCharactersEnabled:(BOOL)enabled
{
	invisibleCharactersShowing = enabled;
}

/// How far the bottom of a line in the font and paragraph style at charIndex is below its baseline: an empty line
/// has its baseline this far above its bottom, but TextKit gives its line break the bottom of the line instead.
- (CGFloat)depthBelowBaselineOfEmptyLineAtCharacterIndex:(NSUInteger)charIndex cache:(NSMutableDictionary *)cache
{
    NSFont *font = [self.textStorage attribute:NSFontAttributeName atIndex:charIndex effectiveRange:NULL]
        ?: [NSFont userFixedPitchFontOfSize:12];
    NSParagraphStyle *style = [self.textStorage attribute:NSParagraphStyleAttributeName atIndex:charIndex effectiveRange:NULL]
        ?: NSParagraphStyle.defaultParagraphStyle;
    // The keys of the markers (below) start with the marker, which is never empty.
    NSArray *key = @[@"", font, style];
    NSNumber *depth = cache[key];
    if (depth == nil) {
        // A space is in every font, so the line keeps the height of an empty line in this font. It is measured from
        // the bottom, which the space before a paragraph does not move.
        NSTextStorage *storage = [[NSTextStorage alloc] initWithString:@" \n"
                                                            attributes:@{NSFontAttributeName: font, NSParagraphStyleAttributeName: style}];
        NSLayoutManager *layout = [NSLayoutManager new];
        layout.usesFontLeading = self.usesFontLeading;
        layout.typesetterBehavior = self.typesetterBehavior;
        NSTextContainer *container = [[NSTextContainer alloc] initWithContainerSize:NSMakeSize(10000, 10000)];
        [storage addLayoutManager:layout];
        [layout addTextContainer:container];
        [layout ensureLayoutForTextContainer:container];
        NSRect line = [layout lineFragmentRectForGlyphAtIndex:0 effectiveRange:NULL];
        depth = @(NSHeight(line) - [layout locationForGlyphAtIndex:0].y);
        cache[key] = depth;
    }
    return depth.doubleValue;
}

/// Whether the line fragment has nothing but the end of the line, such as an LF or a CR LF.
- (BOOL)isEmptyLineFragmentWithGlyphs:(NSRange)lineGlyphs
{
    NSRange characters = [self characterRangeForGlyphRange:lineGlyphs actualGlyphRange:NULL];
    NSString *text = self.textStorage.string;
    for (NSUInteger i = characters.location; i < NSMaxRange(characters); i++)
        if (![NSCharacterSet.newlineCharacterSet characterIsMember:[text characterAtIndex:i]])
            return NO;
    return characters.length > 0;
}

// changed by Terada (from this line): Align the marker baseline with the text baseline.
- (void)drawInvisibleCharacter:(NSString *)marker
               atGlyphIndex:(NSUInteger)glyphIndex
            containerOrigin:(NSPoint)containerOrigin
                 attributes:(NSDictionary *)attributes
                      cache:(NSMutableDictionary *)cache
{
    if (marker.length == 0) return;
    NSColor *color = attributes[NSForegroundColorAttributeName];
    NSArray *key = color ? @[marker, attributes[NSFontAttributeName], color] : @[marker, attributes[NSFontAttributeName]];
    NSTextStorage *markerStorage = cache[key];
    if (markerStorage == nil) {
        markerStorage = [[NSTextStorage alloc] initWithString:marker attributes:attributes];
        NSLayoutManager *markerLayout = [NSLayoutManager new];
        NSTextContainer *container = [[NSTextContainer alloc] initWithContainerSize:NSMakeSize(10000, 10000)];
        container.lineFragmentPadding = 0;
        [markerStorage addLayoutManager:markerLayout];
        [markerLayout addTextContainer:container];
        [markerLayout ensureLayoutForTextContainer:container];
        cache[key] = markerStorage;
    }
    NSLayoutManager *markerLayout = markerStorage.layoutManagers.firstObject;
    NSPoint textBaseline = [self locationForGlyphAtIndex:glyphIndex];
    NSRange lineGlyphs;
    NSRect textLine = [self lineFragmentRectForGlyphAtIndex:glyphIndex effectiveRange:&lineGlyphs];
    // On an empty line, the location of the line break is the bottom of the line (line spacing included),
    // not the baseline; the mark there sat lower than on lines with text.
    if ([self isEmptyLineFragmentWithGlyphs:lineGlyphs])
        textBaseline.y = NSHeight(textLine)
            - [self depthBelowBaselineOfEmptyLineAtCharacterIndex:[self characterIndexForGlyphAtIndex:glyphIndex] cache:cache];
    NSPoint markerBaseline = [markerLayout locationForGlyphAtIndex:0];
    NSRect markerLine = [markerLayout lineFragmentRectForGlyphAtIndex:0 effectiveRange:NULL];
    NSPoint origin = NSMakePoint(containerOrigin.x + textLine.origin.x + textBaseline.x
                                - markerLine.origin.x - markerBaseline.x,
                                containerOrigin.y + textLine.origin.y + textBaseline.y
                                - markerLine.origin.y - markerBaseline.y);
    [markerLayout drawGlyphsForGlyphRange:NSMakeRange(0, markerLayout.numberOfGlyphs) atPoint:origin];
}
// changed by Terada (until this line)

// The highlights of the Advanced Find panel go over the background that is already there (temporary attributes and the
// selection) and under the text; they are not attributes, so nothing underneath is overwritten or lost.
- (void)drawBackgroundForGlyphRange:(NSRange)glyphsToShow atPoint:(NSPoint)origin
{
    inactiveSelectionAppearance = nil;
	[super drawBackgroundForGlyphRange:glyphsToShow atPoint:origin];
	[TSAdvancedFindHighlights drawInLayoutManager:self forGlyphRange:glyphsToShow atPoint:origin];
}

// The selection of a view that is not the one in use is drawn as a window of its theme's kind draws it
// (TSThemeFillBackground): its gray here, its selected text color in -drawGlyphsForGlyphRange:atPoint:.
- (void)fillBackgroundRectArray:(const NSRect *)rectArray count:(NSUInteger)rectCount forCharacterRange:(NSRange)charRange color:(NSColor *)color
{
    NSAppearance *_Nullable appearance = TSThemeFillBackground(self.firstTextView, nil, color, ^(NSColor *ground) {
        [super fillBackgroundRectArray:rectArray count:rectCount forCharacterRange:charRange color:ground];
    });
    if (appearance != nil)
        inactiveSelectionAppearance = appearance;
}

- (void)drawGlyphsForGlyphRange:(NSRange)inGlyphRange atPoint:(NSPoint)inContainerOrigin
{
    markerCache = [NSMutableDictionary dictionary];
    NSTextView *view = self.firstTextView;
    NSColor *_Nullable selectedText = TSThemeInactiveSelectedTextColor(view, inactiveSelectionAppearance);
    [TSAdvancedFindHighlights drawGlyphsInLayoutManager:self forGlyphRange:inGlyphRange drawing:^(NSRange glyphs, BOOL matchText) {
        self->drawingMatchText = matchText;
        if (selectedText == nil)
            [self drawGlyphsAndMarkersForGlyphRange:glyphs atPoint:inContainerOrigin];
        else
            TSThemeDrawBySelection(self, view, glyphs, ^(NSRange part, BOOL selected) {
                self->inactiveSelectionTextColor = selected ? selectedText : nil;
                [self drawGlyphsAndMarkersForGlyphRange:part atPoint:inContainerOrigin];
            });
        self->inactiveSelectionTextColor = nil;
        self->drawingMatchText = NO;
    }];
    markerCache = nil;
}

- (void)showCGGlyphs:(const CGGlyph *)glyphs positions:(const CGPoint *)positions count:(NSInteger)glyphCount font:(NSFont *)font
          textMatrix:(CGAffineTransform)textMatrix attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes inContext:(CGContextRef)context
{
    if (drawingMatchText)
        CGContextSetFillColorWithColor(context, TSAdvancedFindHighlights.matchTextColor.CGColor);
    else if (inactiveSelectionTextColor != nil)
        CGContextSetFillColorWithColor(context, inactiveSelectionTextColor.CGColor);
    [super showCGGlyphs:glyphs positions:positions count:glyphCount font:font textMatrix:textMatrix attributes:attributes inContext:context];
}

/// The glyphs with the markers of the invisible characters.
- (void)drawGlyphsAndMarkersForGlyphRange:(NSRange)inGlyphRange atPoint:(NSPoint)inContainerOrigin
{
    NSString *theCompleteStr = [[self textStorage] string];
    NSUInteger theLengthToRedraw = NSMaxRange(inGlyphRange);
    NSUInteger theGlyphIndex, theCharIndex = 0;
    unichar theCharacter;
    // changed by Terada: Follow inline font changes and reuse marker layouts during drawing.
    NSMutableDictionary *cache = markerCache ?: [NSMutableDictionary dictionary];

	BOOL showTabCharacter = (invisibleCharactersShowing && [SUD boolForKey:showTabCharacterKey]) || self.alwaysShowsTabMarker;
	BOOL showNewLineCharacter = (invisibleCharactersShowing && [SUD boolForKey:showNewLineCharacterKey]);
	BOOL showFullwidthSpaceCharacter = (invisibleCharactersShowing && [SUD boolForKey:showFullwidthSpaceCharacterKey]);
	BOOL showSpaceCharacter = (invisibleCharactersShowing && [SUD boolForKey:showSpaceCharacterKey]);

	NSString *tabCharacter = TSInvisibleMarker(self.tabCharacters, TSInvisibleStoredIndex(SUD, TabCharacterKindKey));
    NSString *nextLineCharacter = TSInvisibleMarker(self.nextLineCharacters, TSInvisibleStoredIndex(SUD, NewLineCharacterKindKey));
    NSString *fullwidthSpaceCharacter = TSInvisibleMarker(self.fullwidthSpaceCharacters, TSInvisibleStoredIndex(SUD, FullwidthSpaceCharacterKindKey));
    NSString *spaceCharacter = TSInvisibleMarker(self.spaceCharacters, TSInvisibleStoredIndex(SUD, SpaceCharacterKindKey));

	for (theGlyphIndex = inGlyphRange.location; theGlyphIndex < theLengthToRedraw; theGlyphIndex++) {
		theCharIndex = [self characterIndexForGlyphAtIndex:theGlyphIndex];
		theCharacter = [theCompleteStr characterAtIndex:theCharIndex];
		
		NSString *marker = nil;
		if (theCharacter == '\t' && showTabCharacter ) {
            marker = tabCharacter;
		} else if (theCharacter == '\n' && showNewLineCharacter) {
            marker = nextLineCharacter;
		} else if (theCharacter == 0x3000 && showFullwidthSpaceCharacter) { // Fullwidth-space (JP)
            marker = fullwidthSpaceCharacter;
		} else if (theCharacter == ' ' && showSpaceCharacter) {
            marker = spaceCharacter;
        } else if (TSIsShownControlCharacter(theCharacter)) {
            marker = TSControlCharacterMarker; // shown whether or not invisible characters are
        }
        // added by Terada: Use the drawing origin and text baseline instead of a fixed offset.
        if (marker != nil) {
            NSFont *font = [self.textStorage attribute:NSFontAttributeName atIndex:theCharIndex effectiveRange:NULL];
            if (font == nil) font = [NSFont userFixedPitchFontOfSize:12];
            NSDictionary *attributes = @{NSFontAttributeName: font,
                                         NSForegroundColorAttributeName: drawingMatchText ? TSAdvancedFindHighlights.matchTextColor
                                                                                          : self.invisibleCharacterColor ?: NSColor.textColor};
            [self drawInvisibleCharacter:marker atGlyphIndex:theGlyphIndex
                         containerOrigin:inContainerOrigin attributes:attributes cache:cache];
        }
	}
	[super drawGlyphsForGlyphRange:inGlyphRange atPoint:inContainerOrigin];
}

@end
