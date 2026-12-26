// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationToolMemory.m
 */

#import "TSAnnotationToolMemory.h"
#import <objc/runtime.h>

TSAnnotationToolName const TSAnnotationToolStrikeout = @"strikeout";
TSAnnotationToolName const TSAnnotationToolHighlight = @"highlight";
TSAnnotationToolName const TSAnnotationToolUnderline = @"underline";
TSAnnotationToolName const TSAnnotationToolSquare = @"square";
TSAnnotationToolName const TSAnnotationToolBorderedSquare = @"borderedSquare";
TSAnnotationToolName const TSAnnotationToolCircle = @"circle";
TSAnnotationToolName const TSAnnotationToolBorderedCircle = @"borderedCircle";
TSAnnotationToolName const TSAnnotationToolArrow = @"arrow";
TSAnnotationToolName const TSAnnotationToolText = @"text";
TSAnnotationToolName const TSAnnotationToolBorderedText = @"borderedText";
TSAnnotationToolName const TSAnnotationToolPopup = @"popup";

NSString * const TSAnnotationToolLooksKey = @"AnnotationToolLooks";

static NSString * const TSLookColorKey = @"color";
static NSString * const TSLookTextColorKey = @"textColor";
static NSString * const TSLookFontNameKey = @"fontName";
static NSString * const TSLookFontSizeKey = @"fontSize";

// The bordered shapes are drawn 7 points wide, the others 1.
static const CGFloat TSBorderedShapeWidth = 4;

static char TSAnnotationToolKey;

static NSArray<NSNumber *> *_Nullable TSComponentsOfColor(NSColor *_Nullable color)
{
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (rgb == nil)
        return nil;
    return @[@(rgb.redComponent), @(rgb.greenComponent), @(rgb.blueComponent), @(rgb.alphaComponent)];
}

// The settings may have been edited elsewhere: anything but four numbers is no color.
static NSColor *_Nullable TSColorOfComponents(id _Nullable value)
{
    if (![value isKindOfClass:NSArray.class])
        return nil;
    NSArray *components = (NSArray *)value; // Swift: value as? [Double]
    if (components.count != 4)
        return nil;
    for (NSObject *component in components)
        if (![component isKindOfClass:NSNumber.class] || !isfinite([(NSNumber *)component doubleValue]))
            return nil;
    CGFloat alpha = [(NSNumber *)components[3] doubleValue];
    if (alpha < 0 || alpha > 1)
        return nil;
    return [NSColor colorWithSRGBRed:[(NSNumber *)components[0] doubleValue] green:[(NSNumber *)components[1] doubleValue]
                                blue:[(NSNumber *)components[2] doubleValue] alpha:alpha];
}

static const CGFloat TSSmallestFontSize = 1, TSLargestFontSize = 288;

static BOOL TSIsArrowhead(PDFLineStyle style)
{
    return style == kPDFLineStyleOpenArrow || style == kPDFLineStyleClosedArrow;
}

// Opacity aside: a PDF keeps one for the whole annotation, not one for each color.
static BOOL TSSameHue(NSColor *_Nullable one, NSColor *_Nullable other)
{
    NSArray<NSNumber *> *a = TSComponentsOfColor(one), *b = TSComponentsOfColor(other);
    if (a == nil || b == nil)
        return NO;
    for (NSUInteger i = 0; i < 3; i++)
        if (fabs(a[i].doubleValue - b[i].doubleValue) > 0.01)
            return NO;
    return YES;
}

void TSAnnotationSetColor(PDFAnnotation *annotation, NSColor *color)
{
    // An arrow of another application may have a head of another color, or an empty one.
    BOOL filled = [annotation.type isEqualToString:@"Line"] && TSSameHue(annotation.interiorColor, annotation.color);
    annotation.color = color;
    if (filled)
        annotation.interiorColor = color;
}

static BOOL TSTakesText(TSAnnotationToolName tool)
{
    return [tool isEqualToString:TSAnnotationToolText] || [tool isEqualToString:TSAnnotationToolBorderedText];
}

@implementation TSAnnotationToolMemory {
    NSUserDefaults *_defaults;
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults
{
    self = [super init];
    if (self)
        _defaults = defaults;
    return self;
}

- (NSDictionary<NSString *, id> *)lookOfTool:(TSAnnotationToolName)tool
{
    NSDictionary *look = [_defaults dictionaryForKey:TSAnnotationToolLooksKey][tool];
    return [look isKindOfClass:NSDictionary.class] ? look : @{};
}

- (void)prepareNewAnnotation:(PDFAnnotation *)annotation ofTool:(TSAnnotationToolName)tool
{
    objc_setAssociatedObject(annotation, &TSAnnotationToolKey, tool, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSDictionary<NSString *, id> *look = [self lookOfTool:tool];
    NSColor *color = TSColorOfComponents(look[TSLookColorKey]);
    if (color != nil)
        annotation.color = color;
    // PDFKit draws only the outline of the head, which leaves gaps beside the line.
    if ([tool isEqualToString:TSAnnotationToolArrow])
        annotation.interiorColor = annotation.color;
    if (!TSTakesText(tool))
        return;
    NSColor *textColor = TSColorOfComponents(look[TSLookTextColorKey]);
    if (textColor != nil)
        annotation.fontColor = textColor;
    NSString *name = look[TSLookFontNameKey];
    NSNumber *size = look[TSLookFontSizeKey];
    if (![name isKindOfClass:NSString.class] || ![size isKindOfClass:NSNumber.class] || !(size.doubleValue >= TSSmallestFontSize && size.doubleValue <= TSLargestFontSize))
        return;
    // A font that is no longer installed: the tool's own.
    NSFont *font = [NSFont fontWithName:name size:size.doubleValue];
    if (font != nil)
        annotation.font = font;
}

- (TSAnnotationToolName)toolOfAnnotation:(PDFAnnotation *)annotation
{
    TSAnnotationToolName made = objc_getAssociatedObject(annotation, &TSAnnotationToolKey);
    if (made != nil)
        return made;
    TSAnnotationToolName tool = [self toolByLookOfAnnotation:annotation];
    // It stays of that tool while its look changes, as during a drag in the Colors panel.
    if (tool != nil)
        objc_setAssociatedObject(annotation, &TSAnnotationToolKey, tool, OBJC_ASSOCIATION_COPY_NONATOMIC);
    return tool;
}

- (nullable TSAnnotationToolName)toolByLookOfAnnotation:(PDFAnnotation *)annotation
{
    NSString *type = annotation.type;
    if ([type isEqualToString:@"StrikeOut"])
        return TSAnnotationToolStrikeout;
    if ([type isEqualToString:@"Highlight"])
        return TSAnnotationToolHighlight;
    if ([type isEqualToString:@"Underline"])
        return TSAnnotationToolUnderline;
    // A line without an arrowhead comes from another application.
    if ([type isEqualToString:@"Line"])
        return TSIsArrowhead(annotation.startLineStyle) || TSIsArrowhead(annotation.endLineStyle) ? TSAnnotationToolArrow : nil;
    if ([type isEqualToString:@"Text"])
        return TSAnnotationToolPopup;
    // PDFKit does not write the width of a border: a thin one may have been wide, and tells no tool.
    BOOL bordered = annotation.border.lineWidth >= TSBorderedShapeWidth;
    if ([type isEqualToString:@"Square"])
        return bordered ? TSAnnotationToolBorderedSquare : nil;
    if ([type isEqualToString:@"Circle"])
        return bordered ? TSAnnotationToolBorderedCircle : nil;
    // A text of the Text tool has no background.
    if ([type isEqualToString:@"FreeText"])
        return annotation.color.alphaComponent > 0 ? TSAnnotationToolBorderedText : TSAnnotationToolText;
    return nil;
}

- (void)noteTrait:(TSAnnotationToolTrait)trait ofAnnotation:(PDFAnnotation *)annotation tool:(TSAnnotationToolName)tool
{
    if (tool == nil)
        return;
    NSMutableDictionary<NSString *, id> *look = [[self lookOfTool:tool] mutableCopy];
    switch (trait) {
        case TSAnnotationToolColor: {
            NSArray<NSNumber *> *components = TSComponentsOfColor(annotation.color);
            if (components == nil)
                return;
            look[TSLookColorKey] = components;
            break;
        }
        case TSAnnotationToolTextColor: {
            // The text of a note has no color of its own.
            NSArray<NSNumber *> *components = TSTakesText(tool) ? TSComponentsOfColor(annotation.fontColor) : nil;
            if (components == nil)
                return;
            look[TSLookTextColorKey] = components;
            break;
        }
        case TSAnnotationToolFont: {
            NSFont *font = annotation.font;
            if (font == nil || !TSTakesText(tool))
                return;
            look[TSLookFontNameKey] = font.fontName;
            look[TSLookFontSizeKey] = @(MIN(MAX(font.pointSize, TSSmallestFontSize), TSLargestFontSize));
            break;
        }
    }
    NSMutableDictionary<NSString *, id> *looks = [[_defaults dictionaryForKey:TSAnnotationToolLooksKey] ?: @{} mutableCopy];
    looks[tool] = look;
    [_defaults setObject:looks forKey:TSAnnotationToolLooksKey];
}

@end
