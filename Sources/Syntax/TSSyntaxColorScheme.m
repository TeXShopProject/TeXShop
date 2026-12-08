// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSyntaxColorScheme.h"
#import "TSColorSupport.h"
#import "TSThemeSystemColor.h"

// Where a role finds its color when the theme does not define its key.
typedef NS_ENUM(NSInteger, TSSyntaxThemeFallback) {
    TSSyntaxThemeFallbackNone,           // shown as plain text
    TSSyntaxThemeFallbackBuiltIn,        // the built-in color of a light or a dark window
    TSSyntaxThemeFallbackYellow,         // yellow in either window
    TSSyntaxThemeFallbackCommand,        // the color of commands, if the theme has one
};

typedef struct {
    TSSyntaxRole role;
    __unsafe_unretained NSString *key;
    TSSyntaxThemeFallback fallback;
    BOOL underlined;
} TSSyntaxRoleThemeKey;

// The one table of roles and theme keys. A role that is not here is shown as plain text.
static const TSSyntaxRoleThemeKey TSSyntaxRoleThemeKeys[] = {
    {TSSyntaxRoleCommand, @"SyntaxCommand", TSSyntaxThemeFallbackNone, NO},
    {TSSyntaxRoleComment, @"SyntaxComment", TSSyntaxThemeFallbackNone, NO},
    {TSSyntaxRoleMarker, @"SyntaxMarker", TSSyntaxThemeFallbackNone, NO},
    // Without its own key, a bracket takes the marker color (TSColorSupport), then the built-in color.
    {TSSyntaxRoleBracketParen, @"SyntaxMarkerParen", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleBracketCurly, @"SyntaxMarkerCurly", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleBracketSquare, @"SyntaxMarkerSquare", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleIndex, @"SyntaxIndex", TSSyntaxThemeFallbackYellow, NO},
    {TSSyntaxRoleFootnote, @"FootnoteColor", TSSyntaxThemeFallbackCommand, NO},
    {TSSyntaxRoleExplVariable, @"explVariable", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleExplFunction, @"explFunction", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleExplIntenseVariable, @"explIntenseVariable", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleExplIntenseFunction, @"explIntenseFunction", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleExplMessage, @"explmsg", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleExplKey, @"explmykey", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleExplKeyArgument, @"explmykeyArgument", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleXMLComment, @"XMLComment", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleXMLTag, @"XMLTag", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleXMLSpecial, @"XMLSpecial", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleXMLParameter, @"XMLParameter", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleXMLValue, @"XMLValue", TSSyntaxThemeFallbackBuiltIn, NO},
    // AppleScript in the macro editor uses the colors that the source already has.
    {TSSyntaxRoleString, @"XMLValue", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleKeyword, @"SyntaxCommand", TSSyntaxThemeFallbackNone, NO},
    {TSSyntaxRoleNumber, @"XMLSpecial", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleRawEvent, @"XMLSpecial", TSSyntaxThemeFallbackBuiltIn, NO},
    // A placeholder is underlined, to tell it from $ and & in the same color.
    {TSSyntaxRolePlaceholder, @"SyntaxMarker", TSSyntaxThemeFallbackNone, YES},
    {TSSyntaxRoleMark, @"SyntaxMarker", TSSyntaxThemeFallbackNone, NO},
    // Regular expressions and replacement templates in the find and replace fields use the colors that the source
    // already has, each with the fallback that its key has there. Escapes take a color that every bundled theme sets
    // for its own background (not XMLSpecial, the same dark blue in the themes of 5.59). Where a theme gives two of
    // these keys the same color, TSSyntaxSeparateRegexColors chooses another.
    {TSSyntaxRoleRegexCharacterClass, @"SyntaxCommand", TSSyntaxThemeFallbackNone, NO},
    {TSSyntaxRoleRegexEscape, @"explIntenseFunction", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleRegexBackreference, @"explVariable", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleRegexQuantifier, @"SyntaxMarker", TSSyntaxThemeFallbackNone, NO},
    {TSSyntaxRoleRegexAnchor, @"explFunction", TSSyntaxThemeFallbackBuiltIn, NO},
    {TSSyntaxRoleRegexSymbol, @"SyntaxMarkerParen", TSSyntaxThemeFallbackBuiltIn, NO},
};

static NSDictionary<NSAttributedStringKey, id> *TSSyntaxAttributes(NSAttributedStringKey key, NSColor *_Nullable color)
{
    NSColor *shown = color;
    if (shown == nil)
        return @{};
    return @{key: shown};
}

static NSColor *_Nullable TSSyntaxThemeColor(NSDictionary *theme, const TSSyntaxRoleThemeKey *entry, BOOL dark)
{
    TSColorSupport *support = [TSColorSupport sharedInstance];
    NSColor *color = [support colorFromDictionary:theme andKey:entry->key];
    if (color)
        return color;
    switch (entry->fallback) {
        case TSSyntaxThemeFallbackNone:
            return nil;
        case TSSyntaxThemeFallbackBuiltIn:
            return dark ? [support darkColorAndAlphaWithKey:entry->key] : [support liteColorAndAlphaWithKey:entry->key];
        case TSSyntaxThemeFallbackYellow:
            return [NSColor colorWithRed:1.0 green:1.0 blue:0.0 alpha:1.0];
        case TSSyntaxThemeFallbackCommand:
            return [support colorFromDictionary:theme andKey:@"SyntaxCommand"];
    }
    return nil;
}

// How different two colors look: the distance in CIE L*a*b* (D65) of their sRGB values. Two colors less than about
// ten apart are hard to tell from each other as the colors of text.
static CGFloat TSSyntaxColorDifference(NSColor *first, NSColor *second)
{
    CGFloat lab[2][3];
    NSColor *colors[2] = {first, second};
    for (int i = 0; i < 2; i++) {
        NSColor *rgb = [colors[i] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (rgb == nil)
            return CGFLOAT_MAX;
        CGFloat linear[3] = {rgb.redComponent, rgb.greenComponent, rgb.blueComponent};
        for (int j = 0; j < 3; j++)
            linear[j] = linear[j] <= 0.04045 ? linear[j] / 12.92 : pow((linear[j] + 0.055) / 1.055, 2.4);
        CGFloat xyz[3] = {(0.4124564 * linear[0] + 0.3575761 * linear[1] + 0.1804375 * linear[2]) / 0.95047,
                          0.2126729 * linear[0] + 0.7151522 * linear[1] + 0.0721750 * linear[2],
                          (0.0193339 * linear[0] + 0.1191920 * linear[1] + 0.9503041 * linear[2]) / 1.08883};
        for (int j = 0; j < 3; j++)
            xyz[j] = xyz[j] > 0.008856 ? cbrt(xyz[j]) : 7.787 * xyz[j] + 16.0 / 116.0;
        lab[i][0] = 116.0 * xyz[1] - 16.0;
        lab[i][1] = 500.0 * (xyz[0] - xyz[1]);
        lab[i][2] = 200.0 * (xyz[1] - xyz[2]);
    }
    return sqrt(pow(lab[0][0] - lab[1][0], 2) + pow(lab[0][1] - lab[1][1], 2) + pow(lab[0][2] - lab[1][2], 2));
}

static const CGFloat TSSyntaxRegexColorDifference = 10.0;

// The relative luminance of a color in sRGB, as WCAG defines it; -1 for a color that has no sRGB form.
static CGFloat TSSyntaxLuminance(NSColor *color)
{
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (rgb == nil)
        return -1;
    CGFloat linear[3] = {rgb.redComponent, rgb.greenComponent, rgb.blueComponent};
    for (int j = 0; j < 3; j++)
        linear[j] = linear[j] <= 0.04045 ? linear[j] / 12.92 : pow((linear[j] + 0.055) / 1.055, 2.4);
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
}

BOOL TSSyntaxBackgroundIsDark(NSColor *background)
{
    CGFloat luminance = TSSyntaxLuminance(background);
    return luminance >= 0 && luminance < 0.18;
}

// The contrast of two colors, as WCAG reckons it from their relative luminance in sRGB: 1 for the same lightness.
static CGFloat TSSyntaxContrast(NSColor *first, NSColor *second)
{
    CGFloat luminance[2] = {TSSyntaxLuminance(first), TSSyntaxLuminance(second)};
    if (luminance[0] < 0 || luminance[1] < 0)
        return 1;
    return (MAX(luminance[0], luminance[1]) + 0.05) / (MIN(luminance[0], luminance[1]) + 0.05);
}

// The parts of a regular expression are told apart by their colors, but a theme may give the keys of two of them the
// same color, or nearly: one whose expl3 functions have the color of commands does so for anchors and character
// classes. Character classes, repetitions and groups keep the colors of commands, markers and parentheses. An escape,
// a reference or an anchor whose color one of the parts before it has takes the first expl3 color that is near none
// of the colors of the other parts, those of the parts after it included (a part without a color of its own has the
// color of the text), nor the color of the text or of comments, and reads on the background of the theme, on its
// selection color and on the gray of a selection in a window not in use, at least as well as its own color does
// (contrast 3 is enough). Without such a color it keeps its own. A theme whose six colors differ is shown as it is.
static void TSSyntaxSeparateRegexColors(NSMutableDictionary<NSNumber *, NSDictionary<NSAttributedStringKey, id> *> *attributes,
                                        NSDictionary *theme, BOOL dark)
{
    static const TSSyntaxRole kept[] = {TSSyntaxRoleRegexCharacterClass, TSSyntaxRoleRegexQuantifier, TSSyntaxRoleRegexSymbol};
    static const TSSyntaxRole separated[] = {TSSyntaxRoleRegexEscape, TSSyntaxRoleRegexBackreference, TSSyntaxRoleRegexAnchor};
    static const size_t separatedCount = sizeof(separated) / sizeof(separated[0]);
    static const TSSyntaxRoleThemeKey spare[] = {
        {TSSyntaxRoleRegexAnchor, @"explIntenseVariable", TSSyntaxThemeFallbackBuiltIn, NO},
        {TSSyntaxRoleRegexAnchor, @"explmsg", TSSyntaxThemeFallbackBuiltIn, NO},
        {TSSyntaxRoleRegexAnchor, @"explmykey", TSSyntaxThemeFallbackBuiltIn, NO},
        {TSSyntaxRoleRegexAnchor, @"explmykeyArgument", TSSyntaxThemeFallbackBuiltIn, NO},
    };
    BOOL (^isNear)(NSColor *, NSArray<NSColor *> *) = ^BOOL(NSColor *color, NSArray<NSColor *> *colors) {
        for (NSColor *other in colors)
            if (TSSyntaxColorDifference(color, other) < TSSyntaxRegexColorDifference)
                return YES;
        return NO;
    };
    TSColorSupport *support = [TSColorSupport sharedInstance];
    // What the colors are read on: the background, the selection color, and the gray of a selection whose window is
    // not the one in use. Text on the background is drawn as in a window of its kind, light or dark, and so are the
    // system's colors. The system's selection keeps the colors of syntax coloring on a light background (it comes
    // with the system's white text on a dark one); the gray keeps them on both.
    NSColor *background = [support opaqueColorForKey:@"EditorBackground" fromDictionary:theme isWindowDark:dark];
    BOOL darkBackground = TSSyntaxBackgroundIsDark(background);
    __block NSColor *system = nil, *inactive = nil;
    [[NSAppearance appearanceNamed:darkBackground ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua] performAsCurrentDrawingAppearance:^{
        system = [NSColor.selectedTextBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        inactive = [NSColor.unemphasizedSelectedContentBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    NSMutableArray<NSColor *> *grounds = [NSMutableArray arrayWithObject:background];
    NSColor *selection = [support selectionColorFromDictionary:theme isWindowDark:dark];
    if (![selection isEqual:NSColor.selectedTextBackgroundColor] && ![selection isEqual:TSThemeDarkSystemSelectionColor()])
        [grounds addObject:selection];
    else if (!darkBackground && system)
        [grounds addObject:system];
    if (inactive)
        [grounds addObject:inactive];
    NSColor *text = [support opaqueColorForKey:@"EditorText" fromDictionary:theme isWindowDark:dark];
    // Colors a part that takes another color must not have, besides those of the other parts.
    NSMutableArray<NSColor *> *plain = [NSMutableArray arrayWithObject:text];
    NSColor *comment = attributes[@(TSSyntaxRoleComment)][NSForegroundColorAttributeName];
    if (comment)
        [plain addObject:comment];
    NSMutableArray<NSColor *> *taken = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(kept) / sizeof(kept[0]); i++)
        [taken addObject:attributes[@(kept[i])][NSForegroundColorAttributeName] ?: text];
    BOOL (^readsAsWell)(NSColor *, NSColor *) = ^BOOL(NSColor *candidate, NSColor *own) {
        for (NSColor *ground in grounds)
            if (TSSyntaxContrast(candidate, ground) < MIN(3.0, TSSyntaxContrast(own, ground)))
                return NO;
        return YES;
    };
    for (size_t i = 0; i < separatedCount; i++) {
        NSColor *color = attributes[@(separated[i])][NSForegroundColorAttributeName];
        if (color == nil)
            continue;
        if (isNear(color, taken)) {
            NSMutableArray<NSColor *> *avoided = [taken mutableCopy];
            [avoided addObjectsFromArray:plain];
            for (size_t later = i + 1; later < separatedCount; later++) {
                NSColor *laterColor = attributes[@(separated[later])][NSForegroundColorAttributeName];
                if (laterColor)
                    [avoided addObject:laterColor];
            }
            for (size_t j = 0; j < sizeof(spare) / sizeof(spare[0]); j++) {
                NSColor *other = TSSyntaxThemeColor(theme, &spare[j], dark);
                if (other == nil || isNear(other, avoided) || !readsAsWell(other, color))
                    continue;
                color = other;
                attributes[@(separated[i])] = TSSyntaxAttributes(NSForegroundColorAttributeName, color);
                break;
            }
        }
        [taken addObject:color];
    }
}

// Fullwidth characters show the foreground and the background that the theme gives them, if any. A theme made
// before these keys existed shows them like other text, and a transparent background adds none.
static NSDictionary<NSAttributedStringKey, id> *TSSyntaxFullwidthAttributes(NSDictionary *theme)
{
    TSColorSupport *support = [TSColorSupport sharedInstance];
    NSMutableDictionary<NSAttributedStringKey, id> *attributes = [NSMutableDictionary dictionary];
    NSColor *color = [support colorFromDictionary:theme andKey:@"EditorHighlightZenkakuSymbol"];
    if (color)
        attributes[NSForegroundColorAttributeName] = color;
    NSArray *background = theme[@"EditorHighlightZenkakuSymbolBackground"];
    if (background.count >= 4)
        color = [support colorAndAlphaFromDictionary:theme andKey:@"EditorHighlightZenkakuSymbolBackground"];
    else
        color = [support colorFromDictionary:theme andKey:@"EditorHighlightZenkakuSymbolBackground"];
    if (color && color.alphaComponent > 0)
        attributes[NSBackgroundColorAttributeName] = color;
    return [attributes copy];
}

@interface TSSyntaxColorScheme ()
@property (nonatomic, readonly, copy) NSDictionary<NSNumber *, NSDictionary<NSAttributedStringKey, id> *> *attributes;
@end

@implementation TSSyntaxColorScheme

- (instancetype)initWithTheme:(NSDictionary<NSString *, id> *)theme dark:(BOOL)dark
{
    NSMutableDictionary<NSNumber *, NSDictionary<NSAttributedStringKey, id> *> *attributes = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < sizeof(TSSyntaxRoleThemeKeys) / sizeof(TSSyntaxRoleThemeKeys[0]); i++) {
        const TSSyntaxRoleThemeKey *entry = &TSSyntaxRoleThemeKeys[i];
        NSDictionary<NSAttributedStringKey, id> *role = TSSyntaxAttributes(NSForegroundColorAttributeName, TSSyntaxThemeColor(theme, entry, dark));
        if (entry->underlined) {
            // The underline has the color of the text, given as a color of its own so that whoever removes its own
            // attributes can tell this underline by it.
            NSMutableDictionary<NSAttributedStringKey, id> *underlined = [role mutableCopy];
            underlined[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
            if (role[NSForegroundColorAttributeName])
                underlined[NSUnderlineColorAttributeName] = role[NSForegroundColorAttributeName];
            role = [underlined copy];
        }
        attributes[@(entry->role)] = role;
    }
    attributes[@(TSSyntaxRoleFullwidthSymbol)] = TSSyntaxFullwidthAttributes(theme);
    TSSyntaxSeparateRegexColors(attributes, theme, dark);

    TSColorSupport *support = [TSColorSupport sharedInstance];
    // Without its own color, the active line takes the built-in one that the text reads on (TSColorSupport).
    NSColor *activeLine = [support opaqueColorForKey:@"EntryColor" fromDictionary:theme isWindowDark:dark];
    return [self initWithAttributes:attributes
               activeLineAttributes:TSSyntaxAttributes(NSBackgroundColorAttributeName, activeLine)
          braceHighlightAttributes:TSSyntaxAttributes(NSForegroundColorAttributeName, [support colorFromDictionary:theme andKey:@"EditorHighlightBraces"])
        contentHighlightAttributes:TSSyntaxAttributes(NSBackgroundColorAttributeName, [support colorFromDictionary:theme andKey:@"EditorHighlightContent"])];
}

- (instancetype)initWithAttributes:(NSDictionary<NSNumber *, NSDictionary<NSAttributedStringKey, id> *> *)attributes
                activeLineAttributes:(NSDictionary<NSAttributedStringKey, id> *)activeLineAttributes
           braceHighlightAttributes:(NSDictionary<NSAttributedStringKey, id> *)braceHighlightAttributes
         contentHighlightAttributes:(NSDictionary<NSAttributedStringKey, id> *)contentHighlightAttributes
{
    if ((self = [super init])) {
        // Immutable all the way down: what the caller passes in may change later.
        NSMutableDictionary<NSNumber *, NSDictionary<NSAttributedStringKey, id> *> *copied = [NSMutableDictionary dictionary];
        [attributes enumerateKeysAndObjectsUsingBlock:^(NSNumber *role, NSDictionary<NSAttributedStringKey, id> *roleAttributes, BOOL *stop) {
            copied[role] = [roleAttributes copy];
        }];
        _attributes = [copied copy];
        _activeLineAttributes = [activeLineAttributes copy];
        _braceHighlightAttributes = [braceHighlightAttributes copy];
        _contentHighlightAttributes = [contentHighlightAttributes copy];
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone
{
    return self;
}

- (NSDictionary<NSAttributedStringKey, id> *)attributesForRole:(TSSyntaxRole)role
{
    return self.attributes[@(role)] ?: @{};
}

@end
