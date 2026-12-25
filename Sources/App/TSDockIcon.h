// Shared drawing for the application and its Dock plug-in.
// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>

static NSString * const TSDockIconKey = @"DockIconStyle";
static inline NSArray<NSString *> *TSDockIconNames(void) {
    return @[@"original", @"triangle", @"retina", @"round", @"framed", @"current"];
}
static inline NSArray<NSString *> *TSDockIconYears(void) {
    return @[@"2000–2001", @"2001–2013", @"2013–2014", @"2014–2026", @"2026", @"2026–"];
}
/// The keys of the names and of the versions of the icons in SettingsDock.strings, in the order of TSDockIconNames.
static inline NSArray<NSString *> *TSDockIconTitles(void) {
    return @[@"Original", @"Classic Triangle", @"Retina Triangle", @"Classic Circle", @"White Frame", @"Current (Default)"];
}
static inline NSArray<NSString *> *TSDockIconVersions(void) {
    return @[@"Before 1.0", @"1.0–3.13", @"3.14–3.38", @"3.39–5.58", @"6.00–6.01", @"6.02–"];
}
static inline NSString *TSDockIconName(id value) {
    return [TSDockIconNames() containsObject:value ?: @""] ? value : @"current";
}
static inline NSImage *TSDockIconImage(NSBundle *bundle, NSString *name) {
    NSString *path = [bundle pathForResource:TSDockIconName(name) ofType:@"png" inDirectory:@"DockIcons"];
    return path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
}
/// The color of the current icon, one of TSDockIconColors.
static NSString * const TSDockIconColorKey = @"DockIconColor";
static inline NSArray<NSString *> *TSDockIconColors(void) {
    return @[@"gray-green", @"gold", @"copper", @"rose", @"oxblood", @"plum", @"ink-blue", @"chalkboard"];
}
/// The keys of the names of the colors in SettingsDock.strings, in the order of TSDockIconColors.
static inline NSArray<NSString *> *TSDockIconColorTitles(void) {
    return @[@"Gray-Green (Default)", @"Gold", @"Copper", @"Rose", @"Oxblood", @"Plum", @"Ink Blue", @"Chalkboard"];
}
static inline NSString *TSDockIconColorName(id value) {
    return [TSDockIconColors() containsObject:value ?: @""] ? value : TSDockIconColors()[0];
}
/// The bundle that holds only the icon of a color (Scripts/build-dock-icon-colors.sh); nil for the color of the app icon.
static inline NSString *TSDockIconColorPath(NSBundle *bundle, NSString *color) {
    return [bundle pathForResource:TSDockIconColorName(color) ofType:@"app" inDirectory:@"DockIconColors"];
}
/// A picture of a color for Settings, the same in every icon style of macOS so that the colors can be told apart.
static inline NSImage *TSDockIconColorSample(NSBundle *bundle, NSString *color) {
    NSString *path = TSDockIconColorPath(bundle, color);
    if (!path) return TSDockIconImage(bundle, @"current");
    NSString *file = [NSString stringWithFormat:@"Contents/Resources/%@.icns", TSDockIconColorName(color)];
    return [[NSImage alloc] initWithContentsOfFile:[path stringByAppendingPathComponent:file]];
}
static inline void TSApplyDockImage(NSDockTile *tile, NSImage *image) {
    if (!tile) return;
    if (image) {
        NSImageView *view = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, tile.size.width, tile.size.height)];
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        view.imageScaling = NSImageScaleProportionallyUpOrDown;
        view.image = image;
        tile.contentView = view;
    } else {
        tile.contentView = nil;
    }
    [tile display];
}

/// The icon of a file, drawn now: a Dock tile drawn before macOS has made the icon stays empty until it is drawn again.
static inline NSImage *TSDockIconOfFile(NSString *path) {
    NSInteger side = 512;
    NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:side pixelsHigh:side bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *context = picture ? [NSGraphicsContext graphicsContextWithBitmapImageRep:picture] : nil;
    if (!context) return nil;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = context;
    context.imageInterpolation = NSImageInterpolationHigh;
    [[NSWorkspace.sharedWorkspace iconForFile:path] drawInRect:NSMakeRect(0, 0, side, side)];
    [context flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(128, 128)];
    [image addRepresentation:picture];
    return image;
}
static inline void TSApplyDockIcon(NSDockTile *tile, NSBundle *bundle, NSString *name, NSString *color) {
    name = TSDockIconName(name);
    if (![name isEqualToString:@"current"]) { TSApplyDockImage(tile, TSDockIconImage(bundle, name)); return; }
    // The icon of a file follows the icon style of macOS; a picture read from the bundle does not.
    NSString *path = TSDockIconColorPath(bundle, color);
    TSApplyDockImage(tile, path ? TSDockIconOfFile(path) : nil);
}
