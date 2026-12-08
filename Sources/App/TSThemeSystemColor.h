// SPDX-License-Identifier: GPL-2.0-or-later
// The colors of a theme that may give way to the system's: the cursor and the selection of the source. Each has a
// switch in the theme, "Use system color" in Settings, which keeps the theme's color while it is on.
#pragma once
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN

typedef NSString *TSThemeSystemColorKey NS_TYPED_EXTENSIBLE_ENUM;
// The color of the selection of the source. The cursor's is EditorInsertionPoint.
static TSThemeSystemColorKey const TSThemeSelectionKey = @"EditorSelection";
// The switches.
static TSThemeSystemColorKey const TSThemeInsertionPointUsesSystemColorKey = @"EditorInsertionPointUsesSystemColor";
static TSThemeSystemColorKey const TSThemeSelectionUsesSystemColorKey = @"EditorSelectionUsesSystemColor";

static inline BOOL TSThemeIsSystemColorSwitch(id _Nullable key)
{
    return [key isEqual:TSThemeInsertionPointUsesSystemColorKey] || [key isEqual:TSThemeSelectionUsesSystemColorKey];
}

// Whether the system's color is drawn instead of the theme's. A theme without the switch, or with anything but a number
// in its place (written by hand), gets what TeXShop drew before there were switches: its own cursor color and the
// system's selection color.
static inline BOOL TSThemeUsesSystemColor(NSDictionary *_Nullable theme, TSThemeSystemColorKey switchKey)
{
    id value = [theme isKindOfClass:NSDictionary.class] ? theme[switchKey] : nil;
    if ([value isKindOfClass:NSNumber.class])
        return [value boolValue];
    return [switchKey isEqualToString:TSThemeSelectionUsesSystemColorKey];
}

// The system's selection as a dark window draws it. A dark theme that takes the system's selection is given it in a
// light window, with the selected text in white as in a dark window: in the light selection of a light window, where
// AppKit leaves the text its own colors, the light text of a dark theme could not be read.
static inline NSColor *TSThemeDarkSystemSelectionColor(void)
{
    __block NSColor *_Nullable dark = nil;
    [[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] performAsCurrentDrawingAppearance:^{
        dark = [NSColor.selectedTextBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    return dark ?: NSColor.selectedTextBackgroundColor;
}

// Gives a text view its selection color, each time its theme's colors are applied: the system's included, so that a
// view whose theme turns the switch on again draws the system's, not the color it had. Under the theme's own color the
// text keeps the colors of the theme, which are chosen for it; under the system's, the system's selected text color
// (white in a dark window), as before. Without this, a light selection of a theme drew white text in a dark window.
static inline void TSThemeSetSelectionColor(NSTextView *_Nullable view, NSColor *_Nullable color)
{
    if (view == nil)
        return;
    NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithDictionary:view.selectedTextAttributes ?: @{}];
    BOOL system = color == nil || [color isEqual:NSColor.selectedTextBackgroundColor];
    attributes[NSBackgroundColorAttributeName] = system ? NSColor.selectedTextBackgroundColor : color;
    if (system)
        attributes[NSForegroundColorAttributeName] = NSColor.selectedTextColor;
    else if ([color isEqual:TSThemeDarkSystemSelectionColor()]) {
        __block NSColor *_Nullable white = nil;
        [[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] performAsCurrentDrawingAppearance:^{
            white = [NSColor.selectedTextColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        }];
        attributes[NSForegroundColorAttributeName] = white ?: NSColor.whiteColor;
    } else
        [attributes removeObjectForKey:NSForegroundColorAttributeName];
    view.selectedTextAttributes = attributes;
}

// The relative luminance of a color as WCAG defines it, from 0 (black) to 1 (white); -1 for a color that has no red,
// green and blue.
static inline CGFloat TSThemeLuminance(NSColor *_Nullable color)
{
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (rgb == nil)
        return -1;
    CGFloat parts[3] = {rgb.redComponent, rgb.greenComponent, rgb.blueComponent};
    for (int j = 0; j < 3; j++)
        parts[j] = parts[j] <= 0.04045 ? parts[j] / 12.92 : pow((parts[j] + 0.055) / 1.055, 2.4);
    return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2];
}

// The contrast of two colors as WCAG defines it, from 1 (the same lightness) to 21 (black and white); 0 for a color
// that has no red, green and blue.
static inline CGFloat TSThemeContrast(NSColor *_Nullable one, NSColor *_Nullable other)
{
    CGFloat a = TSThemeLuminance(one), b = TSThemeLuminance(other);
    if (a < 0 || b < 0)
        return 0;
    return (MAX(a, b) + 0.05) / (MIN(a, b) + 0.05);
}

// The selection of a text view that is not the one in use (its window is not, or another view of the window is). AppKit
// fills it with a gray of its own, a light one in a light window and a dark one in a dark window, whatever selection
// color the view has. A theme may be used in a window of the other kind, a dark theme in Light Mode: its light text
// could not be read on the light gray. The selection is then drawn as a window of the theme's kind draws it: in its
// gray, and the selected text in the color that window gives it (white under the system's selection, where the view
// has the keyboard of its window). The kind of the theme is that of its text on its ground: dark where the text is the
// lighter. themeText is the text color the theme gave the view; without it, the view's text color (the color of its
// first character). Answers the appearance of that window, or nil where the selection is drawn as AppKit draws it:
// where the theme is of the window's kind, where the view draws no ground, and where the selected text is drawn in a
// color of the selection that reads better on the window's gray (white, in a dark window).
static inline NSAppearance *_Nullable TSThemeInactiveSelectionAppearance(NSTextView *_Nullable view, NSColor *_Nullable themeText)
{
    if (view == nil)
        return nil;
    NSAppearance *appearance = view.effectiveAppearance;
    BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSAppearance *other = [NSAppearance appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    NSColor *_Nullable text = themeText ?: view.textColor;
    NSColor *_Nullable background = view.drawsBackground ? view.backgroundColor : nil;
    if (other == nil || text == nil || background == nil)
        return nil;
    // AppKit draws the selected text in the color the view's selection gives it only in the view that has the
    // keyboard of its window, and the system's selected text color only in a dark window.
    NSColor *_Nullable selected = view.window.firstResponder == view ? view.selectedTextAttributes[NSForegroundColorAttributeName] : nil;
    if (selected != nil && !dark && [selected isEqual:NSColor.selectedTextColor])
        selected = nil;
    NSColor *gray = NSColor.unemphasizedSelectedContentBackgroundColor;
    __block NSColor *_Nullable here = nil, *_Nullable there = nil, *_Nullable textHere = nil, *_Nullable groundHere = nil, *_Nullable selectedHere = nil;
    [appearance performAsCurrentDrawingAppearance:^{
        here = [gray colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        textHere = [text colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        groundHere = background.alphaComponent > 0 ? [background colorUsingColorSpace:NSColorSpace.sRGBColorSpace] : nil;
        selectedHere = [selected colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    [other performAsCurrentDrawingAppearance:^{
        there = [gray colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    if (here == nil || there == nil || textHere == nil || groundHere == nil)
        return nil;
    if (selectedHere != nil)
        return TSThemeContrast(selectedHere, there) > TSThemeContrast(selectedHere, here) ? other : nil;
    BOOL themeDark = TSThemeLuminance(textHere) > TSThemeLuminance(groundHere);
    return themeDark == dark ? nil : other;
}

// The ground the layout manager of a view fills: the gray of TSThemeInactiveSelectionAppearance for the selection of a
// view not in use (AppKit's gray, unemphasizedSelectedContentBackgroundColor); any other ground as it is.
static inline NSColor *TSThemeInactiveSelectionColor(NSTextView *_Nullable view, NSColor *_Nullable themeText, NSColor *color)
{
    if (![color isEqual:NSColor.unemphasizedSelectedContentBackgroundColor])
        return color;
    NSAppearance *_Nullable appearance = TSThemeInactiveSelectionAppearance(view, themeText);
    if (appearance == nil)
        return color;
    __block NSColor *_Nullable gray = nil;
    [appearance performAsCurrentDrawingAppearance:^{
        gray = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    return gray ?: color;
}

// The color the selected glyphs of a view not in use are drawn in when its selection is drawn as a window of
// appearance draws it: there, the color of the view's selection where the view has the keyboard of its window (white
// under the system's selection, appearance being dark: in a dark window the selection keeps the window's gray); nil
// where each character keeps its own, and where there is no such window.
static inline NSColor *_Nullable TSThemeInactiveSelectedTextColor(NSTextView *_Nullable view, NSAppearance *_Nullable appearance)
{
    NSColor *_Nullable selected = view.window.firstResponder == view ? view.selectedTextAttributes[NSForegroundColorAttributeName] : nil;
    if (selected == nil || appearance == nil)
        return nil;
    __block NSColor *_Nullable resolved = nil;
    [appearance performAsCurrentDrawingAppearance:^{
        resolved = [selected colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    return resolved;
}

// Fills the grounds of the layout manager of a view, the selection when the view is not in use in the gray of
// TSThemeInactiveSelectionColor; fill is the layout manager's own filling (super's), with the color to fill. The color
// given is already the one of the drawing, and is again on return. Answers the appearance whose gray it filled, or nil.
static inline NSAppearance *_Nullable TSThemeFillBackground(NSTextView *_Nullable view, NSColor *_Nullable themeText, NSColor *color, void (NS_NOESCAPE ^fill)(NSColor *ground))
{
    NSColor *ground = TSThemeInactiveSelectionColor(view, themeText, color);
    if (ground == color) {
        fill(color);
        return nil;
    }
    [ground setFill];
    fill(ground);
    [color setFill];
    return TSThemeInactiveSelectionAppearance(view, themeText);
}

// The index of the first of the selected ranges of a view (in order, apart from each other, as a text view keeps them)
// that ends after a character, or the count of the ranges.
static inline NSUInteger TSThemeFirstSelectionAfter(NSArray<NSValue *> *ranges, NSUInteger location)
{
    NSUInteger low = 0, high = ranges.count;
    while (low < high) {
        NSUInteger middle = (low + high) / 2;
        if (NSMaxRange(ranges[middle].rangeValue) <= location)
            low = middle + 1;
        else
            high = middle;
    }
    return low;
}

// The glyphs drawn as one with a glyph: a ligature, a character with its combining marks. AppKit draws them together,
// in the colors of the first of their characters, which is given in first.
static inline NSRange TSThemeGlyphCluster(NSLayoutManager *manager, NSUInteger glyph, NSUInteger *first)
{
    NSRange cluster = NSMakeRange(glyph, 1);
    *first = [manager characterRangeForGlyphRange:cluster actualGlyphRange:&cluster].location;
    return cluster;
}

// Draws a range of glyphs in parts, in order: draw is given each part and whether it is selected in the view. The
// glyphs drawn as one (TSThemeGlyphCluster) are never in two parts, as each part would draw all of them: they are
// selected where their first character is, the one whose colors AppKit draws them in (a ligature of which only a later
// character is selected is not). Only the selected ranges within the characters of the glyphs are read.
static inline void TSThemeDrawBySelection(NSLayoutManager *manager, NSTextView *_Nullable view, NSRange glyphs, void (NS_NOESCAPE ^draw)(NSRange part, BOOL selected))
{
    NSUInteger at = glyphs.location, end = NSMaxRange(glyphs);
    if (glyphs.length == 0)
        return;
    NSRange characters = [manager characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
    NSArray<NSValue *> *ranges = view.selectedRanges ?: @[];
    for (NSUInteger index = TSThemeFirstSelectionAfter(ranges, characters.location); index < ranges.count; index++) {
        NSRange selected = ranges[index].rangeValue;
        if (selected.location >= NSMaxRange(characters))
            break;
        if (selected.length == 0)
            continue;
        // The glyphs of the selected characters, all the glyphs drawn as one with them: the first of these may begin
        // with a character before the selection.
        NSRange shown = [manager glyphRangeForCharacterRange:selected actualCharacterRange:NULL];
        NSUInteger first = MAX(shown.location, at), last = MIN(NSMaxRange(shown), end), character = 0;
        if (first >= last)
            continue;
        NSRange cluster = TSThemeGlyphCluster(manager, first, &character);
        first = character < selected.location ? NSMaxRange(cluster) : MAX(cluster.location, at);
        if (first >= last)
            continue;
        if (first > at)
            draw(NSMakeRange(at, first - at), NO);
        draw(NSMakeRange(first, last - first), YES);
        at = last;
    }
    if (end > at)
        draw(NSMakeRange(at, end - at), NO);
}

// Whether any character of a range is selected in a view.
static inline BOOL TSThemeIsSelected(NSTextView *_Nullable view, NSRange range)
{
    NSArray<NSValue *> *ranges = view.selectedRanges ?: @[];
    for (NSUInteger index = TSThemeFirstSelectionAfter(ranges, range.location); index < ranges.count; index++) {
        NSRange selected = ranges[index].rangeValue;
        if (selected.location >= NSMaxRange(range))
            break;
        if (NSIntersectionRange(selected, range).length > 0)
            return YES;
    }
    return NO;
}

NS_ASSUME_NONNULL_END
