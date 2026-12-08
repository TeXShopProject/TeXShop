// SPDX-License-Identifier: GPL-2.0-or-later
// The mark of a reverse sync (from the Preview to the source) in a theme: the source (TSDocument-Color.m) and the
// sample of a theme in Settings (TSSettingsThemePreview.m) decide its text color and its underline here, so that both
// show it alike.
#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The relative luminance of a color (WCAG); 0 for a color without RGB components.
static inline CGFloat TSReverseSyncMarkLuminance(NSColor *color)
{
    NSColor *_Nullable rgb = [color colorUsingColorSpace: NSColorSpace.sRGBColorSpace];
    if (rgb == nil)
        return 0;
    CGFloat c[3] = {rgb.redComponent, rgb.greenComponent, rgb.blueComponent};
    for (int i = 0; i < 3; i++)
        c[i] = c[i] <= 0.03928 ? c[i] / 12.92 : pow((c[i] + 0.055) / 1.055, 2.4);
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}

/// The text on the mark: black or white, whichever reads on it (WCAG contrast 4.5; one of them always does), as the
/// text of the system's selection is black or white. When both read, the one farther from the theme's text color, so
/// that the text marked differs from the text around it even on a mark of the color of the background. The colors
/// of the text would not do: a theme may lack the mark and get the built-in one, or have a mark of the color of its
/// background or of one of its syntax colors.
static inline NSColor *TSReverseSyncMarkTextColor(NSColor *mark, NSColor *text)
{
    CGFloat ofMark = TSReverseSyncMarkLuminance(mark), ofText = TSReverseSyncMarkLuminance(text);
    BOOL blackReads = (ofMark + 0.05) / 0.05 >= 4.5, whiteReads = 1.05 / (ofMark + 0.05) >= 4.5;
    if (blackReads && whiteReads)
        return (ofText + 0.05) / 0.05 >= 1.05 / (ofText + 0.05) ? NSColor.blackColor : NSColor.whiteColor;
    return (ofMark + 0.05) / 0.05 >= 1.05 / (ofMark + 0.05) ? NSColor.blackColor : NSColor.whiteColor;
}

/// Whether the mark hardly differs from a color under it (CIE76 difference under 20; the bundled themes' marks differ
/// from their backgrounds by more than 30): on such a color, neither the text color above nor the theme's colors of
/// the text always show where the sync went, and the mark is underlined too. No for a color missing or without RGB
/// components.
static inline BOOL TSReverseSyncMarkIsNear(NSColor *mark, NSColor *_Nullable other)
{
    if (other == nil)
        return NO;
    NSColor *_Nullable one = [mark colorUsingColorSpace: NSColorSpace.sRGBColorSpace];
    NSColor *_Nullable two = [other colorUsingColorSpace: NSColorSpace.sRGBColorSpace];
    if (one == nil || two == nil)
        return NO;
    CGFloat lab[2][3];
    NSColor *colors[2] = {one, two};
    for (int n = 0; n < 2; n++) {
        CGFloat c[3] = {colors[n].redComponent, colors[n].greenComponent, colors[n].blueComponent};
        for (int i = 0; i < 3; i++)
            c[i] = c[i] <= 0.04045 ? c[i] / 12.92 : pow((c[i] + 0.055) / 1.055, 2.4);
        CGFloat xyz[3] = {(0.4124 * c[0] + 0.3576 * c[1] + 0.1805 * c[2]) / 0.95047, 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2],
                          (0.0193 * c[0] + 0.1192 * c[1] + 0.9505 * c[2]) / 1.08883};
        for (int i = 0; i < 3; i++)
            xyz[i] = xyz[i] > 0.008856 ? cbrt(xyz[i]) : 7.787 * xyz[i] + 16.0 / 116;
        lab[n][0] = 116 * xyz[1] - 16; lab[n][1] = 500 * (xyz[0] - xyz[1]); lab[n][2] = 200 * (xyz[1] - xyz[2]);
    }
    return sqrt(pow(lab[0][0] - lab[1][0], 2) + pow(lab[0][1] - lab[1][1], 2) + pow(lab[0][2] - lab[1][2], 2)) < 20;
}

NS_ASSUME_NONNULL_END
