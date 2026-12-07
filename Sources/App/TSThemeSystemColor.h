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

// The contrast of two colors as WCAG defines it, from 1 (the same lightness) to 21 (black and white); 0 for a color
// that has no red, green and blue.
static inline CGFloat TSThemeContrast(NSColor *_Nullable one, NSColor *_Nullable other)
{
    CGFloat luminance[2] = {0, 0};
    NSColor *_Nullable colors[2] = {[one colorUsingColorSpace:NSColorSpace.sRGBColorSpace], [other colorUsingColorSpace:NSColorSpace.sRGBColorSpace]};
    for (int i = 0; i < 2; i++) {
        if (colors[i] == nil)
            return 0;
        CGFloat parts[3] = {colors[i].redComponent, colors[i].greenComponent, colors[i].blueComponent};
        for (int j = 0; j < 3; j++)
            parts[j] = parts[j] <= 0.04045 ? parts[j] / 12.92 : pow((parts[j] + 0.055) / 1.055, 2.4);
        luminance[i] = 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2];
    }
    return (MAX(luminance[0], luminance[1]) + 0.05) / (MIN(luminance[0], luminance[1]) + 0.05);
}

// The ground of the selection of a text view that is not the one in use (its window is not, or another view of the
// window is), asked for by the layout manager of the view each time it fills a ground
// (-fillBackgroundRectArray:count:forCharacterRange:color:); any other ground comes back as it is. AppKit fills that
// selection with a gray of its own, a light one in a light window and a dark one in a dark window, whatever selection
// color the view has, and leaves the text its colors. A theme may be used in a window of the other kind, a dark theme
// in Light Mode: its light text could not be read on the light gray. The gray is then the one of the other kind of
// window. It is chosen by the text as it is drawn: where the window and the theme are of one kind, and where the
// selected text is drawn in the system's color (white, in a dark window whose keyboard the view has), nothing changes.
static inline NSColor *TSThemeInactiveSelectionColor(NSTextView *_Nullable view, NSColor *color)
{
    if (view == nil || ![color isEqual:NSColor.unemphasizedSelectedContentBackgroundColor])
        return color;
    NSAppearance *appearance = view.effectiveAppearance;
    BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSAppearance *other = [NSAppearance appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    if (other == nil)
        return color;
    // The selected text. AppKit draws it in the color the view's selection gives it only in the view that has the
    // keyboard of its window, and in the system's selected text color only in a dark window; otherwise the text
    // keeps its own colors.
    NSColor *text = view.window.firstResponder == view ? view.selectedTextAttributes[NSForegroundColorAttributeName] : nil;
    if (text == nil || (!dark && [text isEqual:NSColor.selectedTextColor]))
        text = view.textColor;
    if (text == nil)
        return color;
    __block NSColor *_Nullable textHere = nil, *_Nullable here = nil, *_Nullable there = nil;
    [appearance performAsCurrentDrawingAppearance:^{
        textHere = [text colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        here = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    [other performAsCurrentDrawingAppearance:^{
        there = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    if (textHere == nil || here == nil)
        return color;
    NSColor *gray = there ?: color;
    return TSThemeContrast(textHere, gray) > TSThemeContrast(textHere, here) ? gray : color;
}

NS_ASSUME_NONNULL_END
