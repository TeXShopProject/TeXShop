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

// The lowest contrast of the colors with a ground.
static inline CGFloat TSThemeLeastContrast(NSArray<NSColor *> *colors, NSColor *ground)
{
    CGFloat least = 21;
    for (NSColor *color in colors)
        least = MIN(least, TSThemeContrast(color, ground));
    return least;
}

// The ground of the selection of a text view that is not the one in use (its window is not, or another view of the
// window is), asked for by the layout manager of the view each time it fills a ground; any other ground comes back
// as it is. AppKit fills that selection with a gray of its own, a light one in a light window and a dark one in a
// dark window, whatever selection color the view has, and leaves the text its colors. A theme may be used in a
// window of the other kind, a dark theme in Light Mode: its light text could not be read on the light gray.
// - The kind of the theme is that of its text on its ground: dark where the text is the lighter of the two.
// - Where the theme and the window are of one kind, the gray is the window's own, as before. Otherwise it is the gray
//   of the other kind of window if the selected characters, in the colors they are drawn in, read better on it.
// - A gray that is the view's ground itself is moved away from it, so that the selection shows.
static inline NSColor *TSThemeInactiveSelectionColor(NSLayoutManager *_Nullable manager, NSRange range, NSColor *color)
{
    NSTextView *view = manager.firstTextView;
    NSTextStorage *storage = manager.textStorage;
    if (view == nil || storage == nil || ![color isEqual:NSColor.unemphasizedSelectedContentBackgroundColor])
        return color;
    NSAppearance *appearance = view.effectiveAppearance;
    BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSAppearance *other = [NSAppearance appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    if (other == nil)
        return color;
    // The colors the selected characters are drawn in. AppKit draws them in the color the view's selection gives
    // them only in the view that has the keyboard of its window, and in the system's selected text color only in a
    // dark window; otherwise each keeps its own: a temporary attribute (the syntax coloring), or else its attribute
    // in the text, or else the view's text color. The runs are read in the range drawn, up to a number of them.
    NSMutableArray<NSColor *> *texts = [NSMutableArray array];
    NSColor *_Nullable selected = view.window.firstResponder == view ? view.selectedTextAttributes[NSForegroundColorAttributeName] : nil;
    if (selected != nil && (dark || ![selected isEqual:NSColor.selectedTextColor]))
        [texts addObject:selected];
    else {
        NSRange limit = NSIntersectionRange(range, NSMakeRange(0, storage.length));
        NSUInteger index = limit.location, end = NSMaxRange(limit);
        for (int runs = 0; index < end && runs < 64; runs++) {
            NSRange temporaryRun = NSMakeRange(index, end - index), storedRun = NSMakeRange(index, end - index);
            id _Nullable temporary = [manager temporaryAttribute:NSForegroundColorAttributeName atCharacterIndex:index effectiveRange:&temporaryRun];
            id _Nullable stored = [storage attribute:NSForegroundColorAttributeName atIndex:index effectiveRange:&storedRun];
            NSColor *_Nullable drawn = view.textColor;
            if ([temporary isKindOfClass:NSColor.class])
                drawn = temporary;
            else if ([stored isKindOfClass:NSColor.class])
                drawn = stored;
            if (drawn != nil && ![texts containsObject:drawn])
                [texts addObject:drawn];
            index = MAX(index + 1, MIN(NSMaxRange(temporaryRun), NSMaxRange(storedRun)));
        }
    }
    NSColor *_Nullable themeText = view.textColor;
    NSColor *_Nullable background = view.drawsBackground ? view.backgroundColor : nil;
    NSMutableArray<NSColor *> *textsHere = [NSMutableArray array];
    __block NSColor *_Nullable here = nil, *_Nullable there = nil, *_Nullable textHere = nil, *_Nullable groundHere = nil;
    [appearance performAsCurrentDrawingAppearance:^{
        for (NSColor *text in texts) {
            NSColor *rgb = [text colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (rgb != nil)
                [textsHere addObject:rgb];
        }
        here = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        textHere = [themeText colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        groundHere = background.alphaComponent > 0 ? [background colorUsingColorSpace:NSColorSpace.sRGBColorSpace] : nil;
    }];
    [other performAsCurrentDrawingAppearance:^{
        there = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    if (textsHere.count == 0 || here == nil || there == nil)
        return color;
    BOOL themeDark = textHere != nil && groundHere != nil ? TSThemeLuminance(textHere) > TSThemeLuminance(groundHere) : dark;
    NSColor *ground = themeDark != dark && TSThemeLeastContrast(textsHere, there) > TSThemeLeastContrast(textsHere, here) ? there : color;
    NSColor *groundRGB = ground == color ? here : there;
    if (groundHere != nil && TSThemeContrast(groundRGB, groundHere) < 1.05) {
        // Toward black under text lighter than the gray, toward white under darker text: the text reads better too.
        CGFloat lightness = 0;
        for (NSColor *text in textsHere)
            lightness += TSThemeLuminance(text) / textsHere.count;
        CGFloat target = lightness > TSThemeLuminance(groundRGB) ? 0 : 1;
        NSColor *moved = groundRGB;
        for (int step = 1; step <= 10 && TSThemeContrast(moved, groundHere) < 1.3; step++) {
            CGFloat f = step / 10.0;
            moved = [NSColor colorWithSRGBRed:groundRGB.redComponent * (1 - f) + target * f green:groundRGB.greenComponent * (1 - f) + target * f
                                         blue:groundRGB.blueComponent * (1 - f) + target * f alpha:1];
        }
        return moved;
    }
    return ground;
}

// Fills the grounds of a layout manager, the selection of a view not in use in the gray of
// TSThemeInactiveSelectionColor; fill is the layout manager's own filling (super's), with the color to fill. The color
// given is already the one of the drawing, and is again on return.
static inline void TSThemeFillBackground(NSLayoutManager *manager, NSRange range, NSColor *color, void (NS_NOESCAPE ^fill)(NSColor *ground))
{
    NSColor *ground = TSThemeInactiveSelectionColor(manager, range, color);
    if (ground == color) {
        fill(color);
        return;
    }
    [ground setFill];
    fill(ground);
    [color setFill];
}

NS_ASSUME_NONNULL_END
