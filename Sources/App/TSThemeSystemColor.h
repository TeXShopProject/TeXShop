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
    else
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

// The ground of the selection of a text view that is not the one in use (its window is not, or another view of the
// window is), asked for by the layout manager of the view each time it fills a ground; any other ground comes back
// as it is. AppKit fills that selection with a gray of its own, a light one in a light window and a dark one in a
// dark window, whatever selection color the view has, and leaves the text its colors. A theme may be used in a
// window of the other kind, a dark theme in Light Mode: its light text could not be read on the light gray. The
// gray is the one of a window of the theme's kind, so that the selection looks as it does there; the kind of the
// theme is that of its text on its ground: dark where the text is the lighter. themeText is the text color the
// theme gave the view; without it, the view's text color (the color of its first character). Where the view has
// the keyboard of its window, the selected text may be drawn in one color of the selection (white in a dark
// window, under the system's selection color): the gray is then the one that color reads better on.
static inline NSColor *TSThemeInactiveSelectionColor(NSTextView *_Nullable view, NSColor *_Nullable themeText, NSColor *color)
{
    if (view == nil || ![color isEqual:NSColor.unemphasizedSelectedContentBackgroundColor])
        return color;
    NSAppearance *appearance = view.effectiveAppearance;
    BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSAppearance *other = [NSAppearance appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    NSColor *_Nullable text = themeText ?: view.textColor;
    NSColor *_Nullable background = view.drawsBackground ? view.backgroundColor : nil;
    if (other == nil || text == nil || background == nil)
        return color;
    // AppKit draws the selected text in the color the view's selection gives it only in the view that has the
    // keyboard of its window, and the system's selected text color only in a dark window.
    NSColor *_Nullable selected = view.window.firstResponder == view ? view.selectedTextAttributes[NSForegroundColorAttributeName] : nil;
    if (selected != nil && !dark && [selected isEqual:NSColor.selectedTextColor])
        selected = nil;
    __block NSColor *_Nullable here = nil, *_Nullable there = nil, *_Nullable textHere = nil, *_Nullable groundHere = nil, *_Nullable selectedHere = nil;
    [appearance performAsCurrentDrawingAppearance:^{
        here = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        textHere = [text colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        groundHere = background.alphaComponent > 0 ? [background colorUsingColorSpace:NSColorSpace.sRGBColorSpace] : nil;
        selectedHere = [selected colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    [other performAsCurrentDrawingAppearance:^{
        there = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    if (here == nil || there == nil || textHere == nil || groundHere == nil)
        return color;
    NSColor *gray = there ?: color;
    if (selectedHere != nil)
        return TSThemeContrast(selectedHere, gray) > TSThemeContrast(selectedHere, here) ? gray : color;
    BOOL themeDark = TSThemeLuminance(textHere) > TSThemeLuminance(groundHere);
    return themeDark == dark ? color : gray;
}

// Fills the grounds of the layout manager of a view, the selection when the view is not in use in the gray of
// TSThemeInactiveSelectionColor; fill is the layout manager's own filling (super's), with the color to fill. The color
// given is already the one of the drawing, and is again on return.
static inline void TSThemeFillBackground(NSTextView *_Nullable view, NSColor *_Nullable themeText, NSColor *color, void (NS_NOESCAPE ^fill)(NSColor *ground))
{
    NSColor *ground = TSThemeInactiveSelectionColor(view, themeText, color);
    if (ground == color) {
        fill(color);
        return;
    }
    [ground setFill];
    fill(ground);
    [color setFill];
}

NS_ASSUME_NONNULL_END
