// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Fonts read from the settings. A font that is no longer installed, a size of 0, or settings data that is damaged,
// written by hand or by another version give nil or raise in AppKit; text views and the font panel raise when given
// nil (-setFont:, -convertFont:). Every font read from the settings goes through these.

// The font that the settings name, or `fallback` when it is not installed or the name or size is unusable.
static inline NSFont *TSFontNamed(id _Nullable name, CGFloat size, NSFont *fallback)
{
    if (![name isKindOfClass:NSString.class] || [(NSString *)name length] == 0 || !(size > 0) || !isfinite(size))
        return fallback;
    return [NSFont fontWithName:(NSString *)name size:size] ?: fallback;
}

// The console font of the settings, or a fixed-pitch font of its size.
static inline NSFont *TSConsoleFontFromDefaults(NSUserDefaults *defaults, NSString *nameKey, NSString *sizeKey)
{
    CGFloat size = [defaults floatForKey:sizeKey];
    if (!(size > 0) || !isfinite(size)) size = 12.0;
    NSFont *fallback = [NSFont userFixedPitchFontOfSize:size] ?: [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
    return TSFontNamed([defaults objectForKey:nameKey], size, fallback);
}

// The font notes of a PDF are read and written in: the one of the settings, or the system font, which is the
// default. Its name is not kept in the settings then, as AppKit does not give system fonts by name.
static const CGFloat TSDefaultNoteFontSize = 15.0;

static inline NSFont *TSNoteFontFromDefaults(NSUserDefaults *defaults, NSString *nameKey, NSString *sizeKey)
{
    CGFloat size = [defaults floatForKey:sizeKey];
    if (!(size > 0) || !isfinite(size)) size = TSDefaultNoteFontSize;
    size = MIN(MAX(size, 1.0), 288.0);
    return TSFontNamed([defaults objectForKey:nameKey], size, [NSFont systemFontOfSize:size]);
}

// Whether `font` is the system font in its regular face.
static inline BOOL TSIsSystemFont(NSFont *font)
{
    return [font.fontName isEqualToString:[NSFont systemFontOfSize:font.pointSize].fontName];
}

// The name of `font` in Settings: the display name of the system font may begin with a dot.
static inline NSString *TSNoteFontDisplayName(NSFont *font)
{
    NSString *name = font.displayName ?: font.fontName;
    return TSIsSystemFont(font) && [name hasPrefix:@"."] ? @"San Francisco" : name;
}

// The object archived with NSArchiver in settings data, when it is of `expected` class; nil for anything else.
static inline id _Nullable TSUnarchivedObject(id _Nullable data, Class expected)
{
    if (![data isKindOfClass:NSData.class]) return nil;
    id object = nil;
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        object = [NSUnarchiver unarchiveObjectWithData:(NSData *)data];
#pragma clang diagnostic pop
    } @catch (NSException *exception) {
        object = nil;
    }
    return [object isKindOfClass:expected] ? object : nil;
}

// The document font of the settings (DocumentFontKey, archived), or nil when there is none that can be used.
static inline NSFont * _Nullable TSArchivedFont(id _Nullable data)
{
    return TSUnarchivedObject(data, NSFont.class);
}

// The source font. New users get the monospaced system font (SF Mono). AppKit gives it by a public method, but it
// is not among the fonts of the Font panel (-availableFonts) and its names begin with a dot: keeping it in the
// settings relies on NSArchiver bringing such a font back, which is checked on each update of macOS
// (Documentation/macOS-resources.md).

// The size of the default source font: that of new users, and the one Restore Default in Settings gives.
static const CGFloat TSDefaultDocumentFontSize = 13.0;

// A size of the source font: the default size for one that is not finite, otherwise kept between 1 and 288 (the
// largest size the Font panel lists). Reading the settings and saving from the Font panel both use it.
static inline CGFloat TSDocumentFontSize(CGFloat size)
{
    if (!isfinite(size)) return TSDefaultDocumentFontSize;
    return MIN(MAX(size, 1.0), 288.0);
}

// Whether `font` is the monospaced system font, in any weight, slant or size. The family is compared with the one
// AppKit gives now, so no name of it is written here.
static inline BOOL TSIsSystemMonospacedFont(NSFont * _Nullable font)
{
    NSString *family = [NSFont monospacedSystemFontOfSize:12.0 weight:NSFontWeightRegular].familyName;
    return font != nil && family.length > 0 && [font.familyName isEqualToString:family];
}

// Whether a text view can be given `font`: one of the fonts of the Font panel, or the monospaced system font.
static inline BOOL TSFontIsUsableForText(NSFont * _Nullable font)
{
    if (font == nil) return NO;
    return TSIsSystemMonospacedFont(font) || [[[NSFontManager sharedFontManager] availableFonts] containsObject:font.fontName ?: @""];
}

// The default source font of `size`, from `systemFont` (the monospaced system font, or nil where there is none);
// failing that the first of Menlo, the user's fixed-pitch font and the user font that is among `available` (the
// names of the fonts of the Font panel); failing all, the user font.
static inline NSFont *TSDefaultDocumentFontFrom(CGFloat size, NSFont * _Nullable systemFont, NSArray<NSString *> *available)
{
    size = TSDocumentFontSize(size);
    NSFont *user = [NSFont userFontOfSize:size];
    NSMutableArray<NSFont *> *candidates = [NSMutableArray array];
    if (systemFont != nil) [candidates addObject:(NSFont * _Nonnull)systemFont];
    NSFont *menlo = [NSFont fontWithName:@"Menlo-Regular" size:size];
    if (menlo != nil && [available containsObject:menlo.fontName]) [candidates addObject:menlo];
    NSFont *fixed = [NSFont userFixedPitchFontOfSize:size];
    if (fixed != nil && [available containsObject:fixed.fontName]) [candidates addObject:fixed];
    if (user != nil && [available containsObject:user.fontName]) [candidates addObject:user];
    return candidates.firstObject ?: user ?: [NSFont systemFontOfSize:size];
}

// The default source font of `size`.
static inline NSFont *TSDefaultDocumentFont(CGFloat size)
{
    size = TSDocumentFontSize(size);
    return TSDefaultDocumentFontFrom(size, [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular],
                                     [[NSFontManager sharedFontManager] availableFonts]);
}

// The source font that the settings data `data` (DocumentFontKey) gives: the saved font when it comes back with a
// finite size and a text view can be given it, at a size kept between 1 and 288; otherwise the default font, at the
// size of the saved font when it has one. The settings data is never changed here.
static inline NSFont *TSUsableDocumentFont(id _Nullable data)
{
    NSFont *saved = TSArchivedFont(data);
    if (saved != nil && isfinite(saved.pointSize) && TSFontIsUsableForText(saved)) {
        CGFloat size = TSDocumentFontSize(saved.pointSize);
        if (size == saved.pointSize) return saved;
        return [NSFont fontWithDescriptor:saved.fontDescriptor size:size] ?: TSDefaultDocumentFont(size);
    }
    return TSDefaultDocumentFont(saved != nil ? saved.pointSize : TSDefaultDocumentFontSize);
}

// The name of `font` in Settings: "SF Mono" and its face for the monospaced system font, whose own display name
// begins with a dot; the display name of any other font.
static inline NSString *TSDocumentFontDisplayName(NSFont *font)
{
    if (!TSIsSystemMonospacedFont(font)) return font.displayName ?: font.fontName;
    id face = [font.fontDescriptor objectForKey:NSFontFaceAttribute];
    if ([face isKindOfClass:NSString.class] && [(NSString *)face length] > 0)
        return [@"SF Mono " stringByAppendingString:(NSString *)face];
    return @"SF Mono";
}

NS_ASSUME_NONNULL_END
