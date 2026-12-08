// SPDX-License-Identifier: GPL-2.0-or-later
// Character Info. The first version of this popover (2014) was based on CEGlyphPopoverController
// by 1024jp (GPL-2.0-or-later). The file was written anew for TeXShop 6.00 in 2026.
/*
 * TSGlyphPopoverController.m
 *
 * One character (a grapheme cluster, as the status bar counts characters) is shown as a
 * card: its glyph large on the left; on the right its Unicode name and a table of its code
 * point, block, general category and the Unicode version that added it. Everything comes
 * from ICU; block names come in the language of the interface from TSUnicodeBlockNames, and
 * a click on a translated block name shows the name of Unicode and back.
 *
 * A character of several code points also lists them, each with a disclosure button that
 * shows its own glyph, block and category. A base character with a variation selector or an
 * emoji modifier is described as the base character, its name followed by the style.
 *
 * Several characters show the numbers the status bar shows for the selection and their
 * first 64 code points, followed by an ellipsis when there are more.
 *
 * The view is built in code with stack views and sizes itself to its contents; text is in
 * the system label colors, so it reads well in light and dark appearance.
 */

#import "TSGlyphPopoverController.h"
#import "TSStatusBarCounting.h"
#import "TSUnicodeBlockNames.h"
#import <CoreText/CoreText.h>
#import <unicode/uchar.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - Layout

// The room between the edge of the popover and its contents.
static const CGFloat TSInfoInset = 15;
// The widest the column of text beside the glyph grows; longer names and block names wrap inside it.
static const CGFloat TSInfoColumnWidth = 320;
// Between the glyph and the column, between the parts of the column, and inside a table.
static const CGFloat TSInfoGlyphGap = 14;
static const CGFloat TSInfoPartGap = 8;
static const CGFloat TSInfoTableRowGap = 3;
static const CGFloat TSInfoTableColumnGap = 7;
static const CGFloat TSInfoListGap = 5;
// The glyph of the character: its point size, the smallest and largest box it is drawn in, the room
// kept around its ink. A glyph too large for the largest box is drawn smaller, down to the readable size.
static const CGFloat TSInfoGlyphPointSize = 54;
static const CGFloat TSInfoGlyphBoxMinimum = 72;
static const CGFloat TSInfoGlyphBoxMaximum = 168;
static const CGFloat TSInfoGlyphPadding = 7;
// The smallest point size a glyph is drawn in; a longer sequence shows how it begins.
static const CGFloat TSInfoGlyphReadableSize = 9;
// The glyph of one code point in the list of a character made of several.
static const CGFloat TSInfoSmallGlyphPointSize = 22;
static const CGFloat TSInfoSmallGlyphBoxMinimum = 40;
static const CGFloat TSInfoSmallGlyphBoxMaximum = 64;
// Text sizes.
static const CGFloat TSInfoNameSize = 14;
static const CGFloat TSInfoCountsSize = 13;
// The list of the code points of one character: the height from which it scrolls.
static const CGFloat TSInfoCodePointRowsMaximumHeight = 260;
// The list of code points of several characters: its width, and the height from which it scrolls.
static const CGFloat TSInfoCodePointsWidth = 340;
static const CGFloat TSInfoCodePointsMaximumHeight = 220;
// Code points listed, for several characters and for one character made of several; an ellipsis follows when
// there are more, for one character with their number. The list is kept short so that it is made at once.
static const NSUInteger TSInfoCodePointsShown = 64;
// The frame of the "deprecated" badge.
static const CGFloat TSInfoBadgeRadius = 4;
static const CGFloat TSInfoBadgeHorizontalPadding = 5;
static const CGFloat TSInfoBadgeVerticalPadding = 1;
// The gray label that stands in place of the name of a character made of several code points, and its size of text.
static const CGFloat TSInfoTagRadius = 6;
static const CGFloat TSInfoTagHorizontalPadding = 8;
static const CGFloat TSInfoTagVerticalPadding = 3;
static const CGFloat TSInfoTagTextSize = 13;

static NSFont *TSInfoTableFont(void) { return [NSFont systemFontOfSize:NSFont.smallSystemFontSize]; }
static NSFont *TSInfoCodeFont(void) { return [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular]; }

#pragma mark - What Unicode says about a code point

/// The code points of a string; an unpaired surrogate stands for itself.
static NSArray<NSNumber *> *TSCodePoints(NSString *string)
{
    NSMutableArray<NSNumber *> *codePoints = [NSMutableArray array];
    NSUInteger length = string.length;
    for (NSUInteger i = 0; i < length;) {
        unichar unit = [string characterAtIndex:i];
        UChar32 c = unit;
        NSUInteger units = 1;
        if (CFStringIsSurrogateHighCharacter(unit) && i + 1 < length) {
            unichar low = [string characterAtIndex:i + 1];
            if (CFStringIsSurrogateLowCharacter(low)) {
                c = (UChar32)CFStringGetLongCharacterForSurrogatePair(unit, low);
                units = 2;
            }
        }
        [codePoints addObject:@(c)];
        i += units;
    }
    return codePoints;
}

/// The first `limit` code points of the ranges of `text`, read in order; `more` tells whether others follow. Only
/// what is listed is read, however long the selection is. A surrogate pair is read within one range.
static NSArray<NSNumber *> *TSFirstCodePoints(NSString *text, NSArray<NSValue *> *ranges, NSUInteger limit, BOOL *more)
{
    NSMutableArray<NSNumber *> *codePoints = [NSMutableArray array];
    *more = NO;
    for (NSValue *value in ranges) {
        NSRange range = value.rangeValue;
        NSUInteger end = MIN(NSMaxRange(range), text.length);
        for (NSUInteger i = range.location; i < end;) {
            if (codePoints.count == limit) {
                *more = YES;
                return codePoints;
            }
            unichar unit = [text characterAtIndex:i];
            UChar32 c = unit;
            NSUInteger units = 1;
            if (CFStringIsSurrogateHighCharacter(unit) && i + 1 < end) {
                unichar low = [text characterAtIndex:i + 1];
                if (CFStringIsSurrogateLowCharacter(low)) {
                    c = (UChar32)CFStringGetLongCharacterForSurrogatePair(unit, low);
                    units = 2;
                }
            }
            [codePoints addObject:@(c)];
            i += units;
        }
    }
    return codePoints;
}

static NSString *TSCodePointText(UChar32 c)
{
    return [NSString stringWithFormat:@"U+%04X", (unsigned)c];
}

/// "(U+D83D U+DE00)" for a code point outside the Basic Multilingual Plane, nil inside it.
static NSString *_Nullable TSSurrogatesText(UChar32 c)
{
    if (c <= 0xFFFF) return nil;
    UChar32 offset = c - 0x10000;
    return [NSString stringWithFormat:@"(U+%04X U+%04X)", (unsigned)(0xD800 + (offset >> 10)), (unsigned)(0xDC00 + (offset & 0x3FF))];
}

/// The symbol of the Control Pictures block that stands for a C0 control character or DELETE, or 0.
static UChar32 TSControlPicture(UChar32 c)
{
    if (c >= 0 && c < 0x20) return 0x2400 + c;
    if (c == 0x7F) return 0x2421;
    return 0;
}

static NSString *_Nullable TSICUName(UChar32 c, UCharNameChoice choice)
{
    char buffer[256];
    UErrorCode error = U_ZERO_ERROR;
    int32_t length = u_charName(c, choice, buffer, sizeof buffer, &error);
    if (U_FAILURE(error) || length <= 0) return nil;
    return [[NSString alloc] initWithBytes:buffer length:(NSUInteger)length encoding:NSASCIIStringEncoding];
}

/// The name of a code point. A corrected name (NameAliases.txt) wins over the original one. Control characters have
/// no name in Unicode: a C0 control or DELETE is named after its symbol in the Control Pictures block ("SYMBOL FOR
/// LINE FEED" gives "LINE FEED"), any other control by the label ICU gives it ("<control-0085>"). Nil for code points
/// that have no name at all (private use, unassigned).
static NSString *_Nullable TSCharacterName(UChar32 c)
{
    NSString *name = TSICUName(c, U_CHAR_NAME_ALIAS) ?: TSICUName(c, U_UNICODE_CHAR_NAME);
    if (name) return name;
    UChar32 picture = TSControlPicture(c);
    NSString *pictureName = picture ? TSICUName(picture, U_UNICODE_CHAR_NAME) : nil;
    if ([pictureName hasPrefix:@"SYMBOL FOR "]) return [pictureName substringFromIndex:@"SYMBOL FOR ".length];
    if (u_charType(c) == U_CONTROL_CHAR) return TSICUName(c, U_EXTENDED_CHAR_NAME);
    return nil;
}

/// "Lowercase Letter (Ll)": the long and short names of the general category, as ICU spells them.
static NSString *TSCategoryText(UChar32 c)
{
    int32_t category = u_charType(c);
    const char *longName = u_getPropertyValueName(UCHAR_GENERAL_CATEGORY, category, U_LONG_PROPERTY_NAME);
    const char *shortName = u_getPropertyValueName(UCHAR_GENERAL_CATEGORY, category, U_SHORT_PROPERTY_NAME);
    NSString *words = [@(longName ?: "") stringByReplacingOccurrencesOfString:@"_" withString:@" "];
    return [NSString stringWithFormat:@"%@ (%s)", words, shortName ?: "?"];
}

/// "Unicode 6.1": the version that added the code point; nil for an unassigned one.
static NSString *_Nullable TSVersionText(UChar32 c)
{
    UVersionInfo age;
    u_charAge(c, age);
    if (age[0] == 0 && age[1] == 0) return nil;
    char version[U_MAX_VERSION_STRING_LENGTH];
    u_versionToString(age, version);
    return [NSString stringWithFormat:@"Unicode %s", version];
}

/// What the second code point of a pair does to the first (`base`): the style a variation selector asks for, or the
/// skin tone of an emoji modifier after an emoji that takes one; nil for anything else.
static NSString *_Nullable TSModifierDescription(UChar32 base, UChar32 c)
{
    if (u_hasBinaryProperty(c, UCHAR_VARIATION_SELECTOR)) {
        if (c == 0xFE0E) return NSLocalizedString(@"Text Style", @"Character Info: what the variation selector U+FE0E asks for");
        if (c == 0xFE0F) return NSLocalizedString(@"Emoji Style", @"Character Info: what the variation selector U+FE0F asks for");
        return NSLocalizedString(@"Variant", @"Character Info: what any other variation selector asks for");
    }
    if (u_hasBinaryProperty(c, UCHAR_EMOJI_MODIFIER) && u_hasBinaryProperty(base, UCHAR_EMOJI_MODIFIER_BASE)) {
        // The skin tone by the type of the Fitzpatrick scale the modifier is named after ("TYPE-1-2" to "TYPE-6").
        NSString *type = (c == 0x1F3FB) ? @"1\u20132" : [NSString stringWithFormat:@"%d", (int)(c - 0x1F3FB) + 2];
        return [NSString stringWithFormat:NSLocalizedString(@"Fitzpatrick Type %@", @"Character Info: the skin tone an emoji modifier gives, by its type of the Fitzpatrick scale"), type];
    }
    return nil;
}

/// The text drawn for a character: control characters and SPACE by their symbols in Control Pictures (`pictured` is
/// then YES), a combining mark on its own on a dotted circle, anything else as it is.
static NSString *TSDrawnText(NSString *character, BOOL *pictured)
{
    NSArray<NSNumber *> *codePoints = TSCodePoints(character);
    NSMutableString *drawn = [NSMutableString string];
    BOOL every = YES;
    for (NSNumber *number in codePoints) {
        UChar32 c = number.intValue;
        UChar32 picture = (c == 0x20) ? 0x2420 : TSControlPicture(c);
        UTF32Char shown = (UTF32Char)(picture ?: c);
        [drawn appendString:[[NSString alloc] initWithBytes:&shown length:sizeof shown encoding:NSUTF32LittleEndianStringEncoding] ?: @""];
        if (!picture) every = NO;
    }
    *pictured = codePoints.count > 0 && every;
    if (!every && codePoints.count) {
        int8_t category = u_charType(codePoints[0].intValue);
        if (category == U_NON_SPACING_MARK || category == U_ENCLOSING_MARK || category == U_COMBINING_SPACING_MARK)
            [drawn insertString:@"◌" atIndex:0];
    }
    return drawn;
}

#pragma mark - Plural forms

/// The locale whose plural rules the counts follow: the language of the interface (pt-PT and pt differ in "0
/// palavras" and "0 palavra"). The numbers themselves are written as the status bar writes them.
static NSLocale *CountsLocale(void)
{
    NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject;
    if (!language.length || [language isEqualToString:@"Base"]) language = @"en";
    return [NSLocale localeWithLocaleIdentifier:language];
}

static NSString *CountsText(TSStatusBarCounts counts)
{
    NSString *countsFormat = NSLocalizedString(@"%1$@ characters, %2$@ words, %3$@ lines", @"Character Info: the numbers of several characters");
    return [[NSString alloc] initWithFormat:countsFormat locale:CountsLocale(),
            TSStatusBarFormattedNumber(counts.selectedCharacters), TSStatusBarFormattedNumber(counts.selectedWords), TSStatusBarFormattedNumber(counts.selectedLines),
            (int)counts.selectedCharacters, (int)counts.selectedWords, (int)counts.selectedLines];
}

static NSString *ConsistingText(NSUInteger count)
{
    NSString *consistingFormat = NSLocalizedString(@"A character consisting of %1$@ code points", @"Character Info: the name line of a character made of several code points");
    return [[NSString alloc] initWithFormat:consistingFormat locale:CountsLocale(), TSStatusBarFormattedNumber(count), (int)count];
}

/// The last row of the code points of one character listed in part: how many more there are.
static NSString *MoreCodePointsText(NSUInteger count)
{
    NSString *moreFormat = NSLocalizedString(@"… and %1$@ more code points", @"Character Info: the last row of the code points of a long character, listed in part");
    return [[NSString alloc] initWithFormat:moreFormat locale:CountsLocale(), TSStatusBarFormattedNumber(count), (int)count];
}

#pragma mark - Views

/// A glyph drawn in the middle of a box that holds all of its ink and its line height: spaces, stacked combining
/// marks and tall glyphs keep a margin on every side. A glyph larger than the largest box is drawn smaller, and a
/// sequence still too large at 9 points shows how it begins.
@interface TSCharacterGlyphView : NSView
/// What is drawn, with its font and color.
@property (nonatomic, readonly, copy) NSAttributedString *glyph;
- (instancetype)initWithCharacter:(NSString *)character pointSize:(CGFloat)pointSize minimumBox:(CGFloat)minimum maximumBox:(CGFloat)maximum;
@end

@implementation TSCharacterGlyphView {
    CGRect _covered;
    NSSize _boxSize;
}

/// The rectangle a line covers from its origin on the baseline: its advance, ascent and descent, and the bounds of
/// the paths of its glyphs, which reach beyond them for stacked marks. `inked` tells whether any glyph has a path.
static CGRect TSLineCoverage(NSAttributedString *string, BOOL *_Nullable inked)
{
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
    CGRect typographic = CTLineGetBoundsWithOptions(line, 0);
    CGRect ink = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CFRelease(line);
    BOOL hasInk = !(CGRectIsNull(ink) || CGRectIsEmpty(ink));
    if (inked) *inked = hasInk;
    return hasInk ? CGRectUnion(typographic, ink) : typographic;
}

/// Whether a text draws nothing at all: a joiner, a selector or a space on its own, or a code point no font has a
/// glyph for. Emoji are drawn from bitmaps, which have no paths: they count as drawn.
static BOOL TSDrawsNothing(NSAttributedString *string)
{
    BOOL inked = NO;
    TSLineCoverage(string, &inked);
    if (inked) return NO;
    for (NSNumber *number in TSCodePoints(string.string)) {
        UChar32 c = number.intValue;
        if (u_hasBinaryProperty(c, UCHAR_EXTENDED_PICTOGRAPHIC) || u_hasBinaryProperty(c, UCHAR_EMOJI_PRESENTATION)
            || u_hasBinaryProperty(c, UCHAR_REGIONAL_INDICATOR) || u_hasBinaryProperty(c, UCHAR_EMOJI_MODIFIER))
            return NO;
    }
    return YES;
}

static NSAttributedString *TSGlyphString(NSString *text, CGFloat pointSize, NSColor *color)
{
    return [[NSAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:pointSize],
                                                                         NSForegroundColorAttributeName: color}];
}

/// The glyph made smaller until what it covers fits the room, down to the smallest point size. Fonts do not always
/// scale in proportion (fallback fonts, hinting): the size is measured again at each step, and at the smallest
/// itself before it is given up; `fits` tells whether it fits.
static NSAttributedString *TSFittedGlyph(NSAttributedString *glyph, CGFloat room, CGFloat smallest, CGRect *covered, BOOL *fits)
{
    CGFloat pointSize = [[glyph attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] pointSize];
    NSColor *color = [glyph attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] ?: NSColor.labelColor;
    *covered = TSLineCoverage(glyph, NULL);
    for (int round = 0; round < 8 && pointSize > smallest && MAX(CGRectGetWidth(*covered), CGRectGetHeight(*covered)) > room; round++) {
        CGFloat largest = MAX(CGRectGetWidth(*covered), CGRectGetHeight(*covered));
        pointSize = MAX(smallest, pointSize * room / largest * (round ? 0.95 : 1));
        glyph = TSGlyphString(glyph.string, pointSize, color);
        *covered = TSLineCoverage(glyph, NULL);
    }
    *fits = MAX(CGRectGetWidth(*covered), CGRectGetHeight(*covered)) <= room;
    return glyph;
}

/// Whether a code point after a base says how the base is drawn: a variation selector, the keycap, an emoji
/// modifier, a tag.
static BOOL TSStylesBase(UChar32 c)
{
    return (c >= 0xFE00 && c <= 0xFE0F) || (c >= 0xE0100 && c <= 0xE01EF) || c == 0x20E3
        || (c >= 0x1F3FB && c <= 0x1F3FF) || (c >= 0xE0020 && c <= 0xE007F);
}

/// How a sequence too long to be drawn readably begins, from the longest to the shortest: what comes before its
/// first joiner, its first grapheme, its first code point with those that say how it is drawn, its first code
/// point. They are parts of the character as selected; each is made ready to be drawn (a dotted circle before a
/// mark, pictures for controls) and given an ellipsis after.
static NSArray<NSString *> *TSBeginningTexts(NSString *text)
{
    NSMutableArray<NSString *> *beginnings = [NSMutableArray array];
    // Literally: a search by characters finds no joiner inside a sequence of emoji.
    NSRange joiner = [text rangeOfString:@"\u200D" options:NSLiteralSearch];
    NSUInteger firstCodePoint = (text.length > 1 && CFStringIsSurrogateHighCharacter([text characterAtIndex:0])) ? 2 : MIN((NSUInteger)1, text.length);
    // Foundation takes a base followed by many marks for one grapheme: the selectors, keycap, modifiers or tags
    // after the first code point are kept with it by themselves.
    NSUInteger styled = firstCodePoint;
    while (styled < text.length) {
        UChar32 c = [text characterAtIndex:styled];
        NSUInteger length = 1;
        if (CFStringIsSurrogateHighCharacter((UniChar)c) && styled + 1 < text.length) {
            c = (UChar32)CFStringGetLongCharacterForSurrogatePair((UniChar)c, [text characterAtIndex:styled + 1]);
            length = 2;
        }
        if (!TSStylesBase(c)) break;
        styled += length;
    }
    NSUInteger ends[4] = {(joiner.location != NSNotFound) ? joiner.location : 0,
                          text.length ? NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:0]) : 0, styled, firstCodePoint};
    for (int i = 0; i < 4; i++) {
        if (ends[i] == 0 || ends[i] >= text.length) continue;
        NSString *beginning = [text substringToIndex:ends[i]];
        if (![beginnings containsObject:beginning]) [beginnings addObject:beginning];
    }
    return beginnings;
}

/// What is drawn for a character or a part of it, and in which color, with an ellipsis after a part: the glyph,
/// a dotted circle before a mark, pictures for controls and SPACE (lighter, as they stand for something
/// invisible), a dotted square for what has no ink of its own.
static NSAttributedString *TSShownGlyph(NSString *part, CGFloat pointSize, BOOL beginning)
{
    BOOL pictured = NO;
    NSString *text = TSDrawnText(part, &pictured);
    NSColor *color = pictured ? NSColor.secondaryLabelColor : NSColor.labelColor;
    if (!text.length || TSDrawsNothing(TSGlyphString(text, pointSize, color))) {
        text = @"\u2B1A";
        color = NSColor.secondaryLabelColor;
    }
    return TSGlyphString(beginning ? [text stringByAppendingString:@"\u2026"] : text, pointSize, color);
}

- (instancetype)initWithCharacter:(NSString *)character pointSize:(CGFloat)pointSize minimumBox:(CGFloat)minimum maximumBox:(CGFloat)maximum
{
    self = [super initWithFrame:NSZeroRect];
    if (!self) return self;
    NSAttributedString *glyph = TSShownGlyph(character, pointSize, NO);
    CGRect covered = CGRectZero;
    CGFloat room = maximum - 2 * TSInfoGlyphPadding;
    BOOL fits = NO;
    NSAttributedString *fitted = TSFittedGlyph(glyph, room, MIN(TSInfoGlyphReadableSize, pointSize), &covered, &fits);
    // A sequence that does not fit even at the readable size (a long one of joined emoji) shows how it begins
    // instead, as long a beginning as fits; the list below has its first code points. What does not fit at the
    // readable size even so is drawn at that size, cut off by the box.
    if (!fits) {
        // Each beginning is drawn as it would be by itself, in its own color.
        for (NSString *beginning in TSBeginningTexts(character)) {
            fitted = TSFittedGlyph(TSShownGlyph(beginning, pointSize, YES), room, MIN(TSInfoGlyphReadableSize, pointSize), &covered, &fits);
            if (fits) break;
        }
    }
    glyph = fitted;
    _glyph = glyph;
    _covered = covered;
    // Rounded up, a size can come out a point larger than the room: the box stays within the largest.
    _boxSize = NSMakeSize(MIN(maximum, MAX(minimum, ceil(CGRectGetWidth(covered)) + 2 * TSInfoGlyphPadding)),
                          MIN(maximum, MAX(minimum, ceil(CGRectGetHeight(covered)) + 2 * TSInfoGlyphPadding)));
    self.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSLayoutConstraintOrientation orientation = 0; orientation < 2; orientation++) {
        [self setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:orientation];
        [self setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:orientation];
    }
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityImageRole;
    self.accessibilityLabel = character;
    return self;
}

- (NSSize)intrinsicContentSize
{
    return _boxSize;
}

- (void)drawRect:(NSRect)dirtyRect
{
    if (!self.glyph.length) return;
    NSMutableAttributedString *drawn = [self.glyph mutableCopy];
    // The color is set on the context below, resolved in the appearance of the view.
    [drawn addAttribute:(NSString *)kCTForegroundColorFromContextAttributeName value:@YES range:NSMakeRange(0, drawn.length)];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)drawn);
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(context);
    NSColor *color = [self.glyph attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] ?: NSColor.labelColor;
    [color setFill];
    CGContextSetTextMatrix(context, CGAffineTransformIdentity);
    // The middle of what the line covers on the middle of the view; what is larger is cut off by the view.
    NSRect bounds = self.bounds;
    CGContextClipToRect(context, bounds);
    CGContextTranslateCTM(context, round(NSMidX(bounds)), round(NSMidY(bounds)));
    CGContextSetTextPosition(context, -CGRectGetMidX(_covered), -CGRectGetMidY(_covered));
    CTLineDraw(line, context);
    CGContextRestoreGState(context);
    CFRelease(line);
}

@end

/// The document of a scroll view that starts at the top.
@interface TSInfoFlippedView : NSView
@end

@implementation TSInfoFlippedView

- (BOOL)isFlipped
{
    return YES;
}

@end

/// A rounded frame around a short word.
@interface TSInfoBadge : NSView
@end

@implementation TSInfoBadge

- (void)drawRect:(NSRect)dirtyRect
{
    NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5) xRadius:TSInfoBadgeRadius yRadius:TSInfoBadgeRadius];
    frame.lineWidth = 1;
    [NSColor.secondaryLabelColor setStroke];
    [frame stroke];
}

@end

/// A gray rounded label: says what a character is where it has no name, so that it is not read as a name.
@interface TSInfoTag : NSView
@end

@implementation TSInfoTag

- (void)drawRect:(NSRect)dirtyRect
{
    [NSColor.quaternaryLabelColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:TSInfoTagRadius yRadius:TSInfoTagRadius] fill];
}

@end

/// Lets the text of a label be selected and copied: names, code points and values, not headings.
static NSTextField *TSInfoCopyable(NSTextField *field)
{
    field.selectable = YES;
    return field;
}

static NSTextField *TSInfoLabel(NSString *text, NSFont *font, NSColor *color, NSString *identifier)
{
    NSTextField *field = [NSTextField labelWithString:text];
    field.font = font;
    field.textColor = color;
    field.identifier = identifier;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    // Never squeezed: the popover grows to show the whole text.
    for (NSLayoutConstraintOrientation orientation = 0; orientation < 2; orientation++)
        [field setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:orientation];
    return field;
}

/// Sets the text of a label; when it is wider than `width`, the label wraps at that width instead.
static void TSInfoSetText(NSTextField *field, NSString *text, CGFloat width)
{
    field.stringValue = text;
    field.usesSingleLineMode = YES;
    field.cell.wraps = NO;
    field.lineBreakMode = NSLineBreakByClipping;
    field.preferredMaxLayoutWidth = 0;
    CGFloat natural = ceil([field.cell cellSizeForBounds:NSMakeRect(0, 0, CGFLOAT_MAX, CGFLOAT_MAX)].width);
    BOOL wraps = natural > width;
    field.maximumNumberOfLines = 1;
    if (wraps) {
        field.maximumNumberOfLines = 0;
        field.usesSingleLineMode = NO;
        field.cell.wraps = YES;
        field.lineBreakMode = NSLineBreakByWordWrapping;
        field.preferredMaxLayoutWidth = width;
    }
    [field invalidateIntrinsicContentSize];
}

static NSStackView *TSInfoStack(NSUserInterfaceLayoutOrientation orientation, NSLayoutAttribute alignment, CGFloat spacing, NSArray<NSView *> *views)
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = orientation;
    stack.alignment = alignment;
    stack.spacing = spacing;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    return stack;
}

#pragma mark - Controller

@interface TSGlyphPopoverController () <NSLayoutManagerDelegate>
/// The character shown on its own, or nil for several characters.
@property (nonatomic, copy, nullable) NSString *character;
/// The text and its selected ranges (non-empty, inside the text), and the status bar's numbers for them.
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSArray<NSValue *> *ranges;
@property (nonatomic) TSStatusBarCounts counts;
/// The code points of a character made of several, the open ones, and the view of each in the list.
@property (nonatomic, copy) NSArray<NSNumber *> *listedCodePoints;
@property (nonatomic, strong) NSMutableIndexSet *openCodePoints;
@property (nonatomic, strong) NSMutableArray<NSStackView *> *codePointRows;
/// For every translated block name shown, by identifier: the names it switches between (translation, Unicode), and
/// the width at which it wraps.
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *blockNames;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *blockWidths;
/// The block names switched to the name of Unicode; they stay so while the popover lasts, also when a code point is closed and opened again.
@property (nonatomic, strong) NSMutableSet<NSString *> *unicodeBlockNames;
/// Where each code point starts in the list of several characters: lines break only there.
@property (nonatomic, strong) NSMutableIndexSet *codePointStarts;
@property (nonatomic, weak, nullable) NSPopover *popover;
/// The list of the code points of one character, the view that scrolls it, and the size given to that view.
@property (nonatomic, strong, nullable) NSStackView *codePointList;
@property (nonatomic, strong, nullable) NSScrollView *codePointScroll;
@property (nonatomic, strong, nullable) NSLayoutConstraint *codePointScrollWidth;
@property (nonatomic, strong, nullable) NSLayoutConstraint *codePointScrollHeight;
@end

@implementation TSGlyphPopoverController

- (nullable instancetype)initWithText:(NSString *)text ranges:(NSArray<NSValue *> *)ranges
{
    NSMutableArray<NSValue *> *selected = [NSMutableArray array];
    for (NSValue *value in ranges) {
        NSRange range = value.rangeValue;
        if (range.location >= text.length || range.length == 0) continue;
        range.length = MIN(range.length, text.length - range.location);
        [selected addObject:[NSValue valueWithRange:range]];
    }
    if (!selected.count) return nil;
    // Only the numbers of the selection: where the insertion point is would mean reading the text before it.
    TSStatusBarCounts counts = TSStatusBarCountsUnknown();
    TSStatusBarCountSelection(text, selected, &counts);
    if (counts.selectedCharacters == 0 || counts.selectedCharacters == NSNotFound) return nil;

    self = [super initWithNibName:nil bundle:nil];
    if (!self) return self;
    _text = [text copy];
    _ranges = [selected copy];
    _counts = counts;
    if (counts.selectedCharacters == 1) {
        NSMutableString *character = [NSMutableString string];
        for (NSValue *value in selected) [character appendString:[text substringWithRange:value.rangeValue]];
        _character = [character copy];
    }
    _listedCodePoints = @[];
    _openCodePoints = [NSMutableIndexSet indexSet];
    _codePointRows = [NSMutableArray array];
    _blockNames = [NSMutableDictionary dictionary];
    _blockWidths = [NSMutableDictionary dictionary];
    _unicodeBlockNames = [NSMutableSet set];
    _codePointStarts = [NSMutableIndexSet indexSet];
    return self;
}

- (nullable instancetype)initWithText:(NSString *)text range:(NSRange)range
{
    return [self initWithText:text ranges:@[[NSValue valueWithRange:range]]];
}

- (nullable instancetype)initWithCharacter:(NSString *)singleString
{
    return [self initWithText:singleString ranges:@[[NSValue valueWithRange:NSMakeRange(0, singleString.length)]]];
}

- (void)loadView
{
    NSView *root = [[NSView alloc] initWithFrame:NSZeroRect];
    NSString *character = self.character;
    NSView *contents = character ? [self characterContents:character] : [self severalContents];
    [root addSubview:contents];
    [NSLayoutConstraint activateConstraints:@[
        [contents.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:TSInfoInset],
        [contents.topAnchor constraintEqualToAnchor:root.topAnchor constant:TSInfoInset],
        [root.trailingAnchor constraintGreaterThanOrEqualToAnchor:contents.trailingAnchor constant:TSInfoInset],
        [root.bottomAnchor constraintGreaterThanOrEqualToAnchor:contents.bottomAnchor constant:TSInfoInset],
    ]];
    self.view = root;
    [self fitToContents];
}

/// Gives the view, and the popover, the size of what it shows.
- (void)fitToContents
{
    NSView *view = self.view;
    // Measured on the contents: the view itself holds the preferred content size given before (as constraints
    // of NSViewController), which would keep it from shrinking.
    NSSize fitting = view.subviews.firstObject.fittingSize;
    NSSize size = NSMakeSize(ceil(fitting.width + 2 * TSInfoInset), ceil(fitting.height + 2 * TSInfoInset));
    [view setFrameSize:size];
    [view layoutSubtreeIfNeeded];
    self.preferredContentSize = size;
    self.popover.contentSize = size;
}

- (void)showPopoverRelativeToRect:(NSRect)positioningRect ofView:(NSView *)parentView
{
    NSPopover *popover = [[NSPopover alloc] init];
    popover.behavior = NSPopoverBehaviorTransient;
    popover.contentViewController = self;
    popover.contentSize = self.view.frame.size;
    self.popover = popover;
    // Below the selection, whichever way the view counts its coordinates.
    [popover showRelativeToRect:positioningRect ofView:parentView preferredEdge:parentView.isFlipped ? NSRectEdgeMaxY : NSRectEdgeMinY];
}

#pragma mark One character

- (NSView *)characterContents:(NSString *)character
{
    NSArray<NSNumber *> *codePoints = TSCodePoints(character);
    UChar32 base = codePoints.firstObject.intValue;
    NSString *modifier = (codePoints.count == 2) ? TSModifierDescription(codePoints[0].intValue, codePoints[1].intValue) : nil;
    // One code point, or a base with a style: described by the table of the base.
    BOOL described = (codePoints.count == 1 || modifier != nil);

    NSTextField *name = TSInfoCopyable(TSInfoLabel(@"", [NSFont systemFontOfSize:TSInfoNameSize], NSColor.labelColor, @"name"));
    NSString *nameText;
    if (described) {
        NSString *unicodeName = TSCharacterName(base);
        if (unicodeName) {
            nameText = modifier ? [NSString stringWithFormat:@"%@ (%@)", unicodeName, modifier] : unicodeName;
            name.font = [NSFont systemFontOfSize:TSInfoNameSize weight:NSFontWeightBold];
        } else {
            nameText = NSLocalizedString(@"Unknown", @"Character Info: the name of a code point without one");
            name.textColor = NSColor.secondaryLabelColor;
        }
    } else {
        nameText = ConsistingText(codePoints.count);
        name.font = [NSFont systemFontOfSize:TSInfoTagTextSize];
        name.textColor = NSColor.secondaryLabelColor;
    }
    TSInfoSetText(name, nameText, described ? TSInfoColumnWidth : TSInfoColumnWidth - 2 * TSInfoTagHorizontalPadding);

    NSMutableArray<NSView *> *parts = [NSMutableArray arrayWithObject:described ? name : [self tagAround:name]];
    if (described && u_hasBinaryProperty(base, UCHAR_DEPRECATED)) [parts addObject:[self deprecatedBadge]];
    if (described) [parts addObject:[self tableOfCodePoint:base prefix:@"" width:TSInfoColumnWidth includingVersion:YES]];
    if (codePoints.count > 1) [parts addObject:[self listOfCodePoints:codePoints]];
    NSStackView *column = TSInfoStack(NSUserInterfaceLayoutOrientationVertical, NSLayoutAttributeLeading, TSInfoPartGap, parts);

    TSCharacterGlyphView *glyph = [[TSCharacterGlyphView alloc] initWithCharacter:character pointSize:TSInfoGlyphPointSize
                                                                       minimumBox:TSInfoGlyphBoxMinimum maximumBox:TSInfoGlyphBoxMaximum];
    glyph.identifier = @"glyph";
    return TSInfoStack(NSUserInterfaceLayoutOrientationHorizontal, NSLayoutAttributeTop, TSInfoGlyphGap, @[glyph, column]);
}

/// The gray label around the text of a character made of several code points, in place of a name.
- (NSView *)tagAround:(NSTextField *)text
{
    TSInfoTag *tag = [[TSInfoTag alloc] initWithFrame:NSZeroRect];
    tag.translatesAutoresizingMaskIntoConstraints = NO;
    tag.identifier = @"name.tag";
    [tag addSubview:text];
    [NSLayoutConstraint activateConstraints:@[
        [text.leadingAnchor constraintEqualToAnchor:tag.leadingAnchor constant:TSInfoTagHorizontalPadding],
        [tag.trailingAnchor constraintEqualToAnchor:text.trailingAnchor constant:TSInfoTagHorizontalPadding],
        [text.topAnchor constraintEqualToAnchor:tag.topAnchor constant:TSInfoTagVerticalPadding],
        [tag.bottomAnchor constraintEqualToAnchor:text.bottomAnchor constant:TSInfoTagVerticalPadding],
    ]];
    return tag;
}

- (NSView *)deprecatedBadge
{
    NSTextField *word = TSInfoLabel(NSLocalizedString(@"deprecated", @"Character Info: the mark of a deprecated code point"),
                                    [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium], NSColor.secondaryLabelColor, @"deprecated.text");
    TSInfoBadge *badge = [[TSInfoBadge alloc] initWithFrame:NSZeroRect];
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    badge.identifier = @"deprecated";
    [badge addSubview:word];
    [NSLayoutConstraint activateConstraints:@[
        [word.leadingAnchor constraintEqualToAnchor:badge.leadingAnchor constant:TSInfoBadgeHorizontalPadding],
        [badge.trailingAnchor constraintEqualToAnchor:word.trailingAnchor constant:TSInfoBadgeHorizontalPadding],
        [word.topAnchor constraintEqualToAnchor:badge.topAnchor constant:TSInfoBadgeVerticalPadding],
        [badge.bottomAnchor constraintEqualToAnchor:word.bottomAnchor constant:TSInfoBadgeVerticalPadding],
    ]];
    return badge;
}

/// The table of a code point: code point (with its surrogates), block, category and, if asked, version. The views
/// are named by `prefix` and the key ("block", "block.label" for its heading).
- (NSGridView *)tableOfCodePoint:(UChar32)c prefix:(NSString *)prefix width:(CGFloat)width includingVersion:(BOOL)includingVersion
{
    NSString *codePoint = TSCodePointText(c);
    NSString *surrogates = TSSurrogatesText(c);
    if (surrogates) codePoint = [NSString stringWithFormat:@"%@ %@", codePoint, surrogates];
    NSString *englishBlock = TSUnicodeBlockName((UInt32)c);
    NSString *block = englishBlock ? TSLocalizedUnicodeBlockName(englishBlock)
                                   : NSLocalizedString(@"No Block", @"Character Info: the block of a code point outside every block");
    NSString *version = includingVersion ? TSVersionText(c) : nil;

    NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
    if (includingVersion) [rows addObject:@[@"codePoint", NSLocalizedString(@"Code Point:", @"Character Info: heading"), codePoint]];
    [rows addObject:@[@"block", NSLocalizedString(@"Block:", @"Character Info: heading"), block]];
    [rows addObject:@[@"category", NSLocalizedString(@"Category:", @"Character Info: heading"), TSCategoryText(c)]];
    if (version) [rows addObject:@[@"version", NSLocalizedString(@"Version:", @"Character Info: heading"), version]];

    NSMutableArray<NSTextField *> *headings = [NSMutableArray array];
    CGFloat headingWidth = 0;
    for (NSArray<NSString *> *row in rows) {
        NSTextField *heading = TSInfoLabel(row[1], TSInfoTableFont(), NSColor.secondaryLabelColor, [prefix stringByAppendingFormat:@"%@.label", row[0]]);
        headingWidth = MAX(headingWidth, ceil(heading.intrinsicContentSize.width));
        [headings addObject:heading];
    }
    CGFloat valueWidth = MAX(80, width - headingWidth - TSInfoTableColumnGap);
    NSMutableArray<NSArray<NSView *> *> *cells = [NSMutableArray array];
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSString *key = rows[i][0];
        NSFont *font = [key isEqualToString:@"codePoint"] ? TSInfoCodeFont() : TSInfoTableFont();
        NSString *identifier = [prefix stringByAppendingString:key];
        NSTextField *value = TSInfoLabel(@"", font, NSColor.labelColor, identifier);
        TSInfoSetText(value, rows[i][2], valueWidth);
        if ([key isEqualToString:@"block"] && englishBlock && ![block isEqualToString:englishBlock]) {
            self.blockNames[identifier] = @[block, englishBlock];
            self.blockWidths[identifier] = @(valueWidth);
            BOOL unicode = [self.unicodeBlockNames containsObject:identifier];
            if (unicode) TSInfoSetText(value, englishBlock, valueWidth);
            // The tooltip tells the other name, the one a click shows.
            value.toolTip = unicode ? block : englishBlock;
            [value addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(toggleBlockName:)]];
        } else {
            // A block name that switches on a click is not selected by it.
            TSInfoCopyable(value);
        }
        [cells addObject:@[headings[i], value]];
    }
    NSGridView *table = [NSGridView gridViewWithViews:cells];
    table.translatesAutoresizingMaskIntoConstraints = NO;
    table.rowSpacing = TSInfoTableRowGap;
    table.columnSpacing = TSInfoTableColumnGap;
    table.rowAlignment = NSGridRowAlignmentFirstBaseline;
    [table columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    [table columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    for (NSLayoutConstraintOrientation orientation = 0; orientation < 2; orientation++)
        [table setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:orientation];
    return table;
}

/// A click on a translated block name shows the name of Unicode, and the next one the translation again.
- (void)toggleBlockName:(NSClickGestureRecognizer *)sender
{
    NSTextField *field = (NSTextField *)sender.view;
    NSString *identifier = field.identifier;
    if (![field isKindOfClass:NSTextField.class] || !identifier) return;
    NSArray<NSString *> *names = self.blockNames[identifier];
    if (names.count != 2) return;
    BOOL unicode = ![self.unicodeBlockNames containsObject:identifier];
    if (unicode) [self.unicodeBlockNames addObject:identifier];
    else [self.unicodeBlockNames removeObject:identifier];
    TSInfoSetText(field, names[unicode ? 1 : 0], self.blockWidths[identifier].doubleValue);
    field.toolTip = names[unicode ? 0 : 1];
    [self fitCodePointList];
    [self fitToContents];
}

#pragma mark Code points of one character

- (NSView *)listOfCodePoints:(NSArray<NSNumber *> *)codePoints
{
    NSUInteger total = codePoints.count;
    BOOL cut = total > TSInfoCodePointsShown;
    if (cut) codePoints = [codePoints subarrayWithRange:NSMakeRange(0, TSInfoCodePointsShown)];
    self.listedCodePoints = codePoints;
    [self.codePointRows removeAllObjects];
    for (NSUInteger index = 0; index < codePoints.count; index++) {
        UChar32 c = codePoints[index].intValue;
        NSString *prefix = [NSString stringWithFormat:@"scalar.%lu.", (unsigned long)index];
        NSButton *disclosure = [NSButton buttonWithTitle:@"" target:self action:@selector(toggleCodePoint:)];
        disclosure.bezelStyle = NSBezelStyleDisclosure;
        [disclosure setButtonType:NSButtonTypePushOnPushOff];
        disclosure.title = @"";
        disclosure.tag = (NSInteger)index;
        disclosure.state = NSControlStateValueOff;
        disclosure.identifier = [prefix stringByAppendingString:@"disclosure"];
        disclosure.translatesAutoresizingMaskIntoConstraints = NO;

        NSMutableArray<NSView *> *line = [NSMutableArray arrayWithObjects:disclosure,
                                          TSInfoCopyable(TSInfoLabel(TSCodePointText(c), TSInfoCodeFont(), NSColor.labelColor, [prefix stringByAppendingString:@"codePoint"])), nil];
        NSString *surrogates = TSSurrogatesText(c);
        if (surrogates) [line addObject:TSInfoCopyable(TSInfoLabel(surrogates, TSInfoCodeFont(), NSColor.secondaryLabelColor, [prefix stringByAppendingString:@"surrogates"]))];
        CGFloat used = 0;
        for (NSView *view in line) used += ceil(view.fittingSize.width) + TSInfoListGap;
        NSString *nameText = TSCharacterName(c);
        NSTextField *name = TSInfoCopyable(TSInfoLabel(@"", TSInfoTableFont(), nameText ? NSColor.labelColor : NSColor.secondaryLabelColor, [prefix stringByAppendingString:@"name"]));
        TSInfoSetText(name, nameText ?: NSLocalizedString(@"Unknown", @"Character Info: the name of a code point without one"), MAX(120, TSInfoColumnWidth - used));
        [line addObject:name];

        NSStackView *lineStack = TSInfoStack(NSUserInterfaceLayoutOrientationHorizontal, NSLayoutAttributeFirstBaseline, TSInfoListGap, line);
        NSStackView *row = TSInfoStack(NSUserInterfaceLayoutOrientationVertical, NSLayoutAttributeLeading, TSInfoListGap, @[lineStack]);
        row.identifier = [prefix stringByAppendingString:@"row"];
        [self.codePointRows addObject:row];
    }
    NSMutableArray<NSView *> *rows = [NSMutableArray arrayWithArray:self.codePointRows];
    if (cut) [rows addObject:TSInfoCopyable(TSInfoLabel(MoreCodePointsText(total - TSInfoCodePointsShown), TSInfoTableFont(), NSColor.secondaryLabelColor, @"scalars.more"))];
    NSStackView *list = TSInfoStack(NSUserInterfaceLayoutOrientationVertical, NSLayoutAttributeLeading, TSInfoListGap, rows);
    list.identifier = @"scalars";

    // The list scrolls when it is taller than its room, so that the popover keeps to the screen.
    TSInfoFlippedView *document = [[TSInfoFlippedView alloc] initWithFrame:NSZeroRect];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    [document addSubview:list];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.identifier = @"scalarsScroll";
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;
    scroll.hasHorizontalScroller = NO;
    scroll.documentView = document;
    NSClipView *clip = scroll.contentView;
    self.codePointScrollWidth = [scroll.widthAnchor constraintEqualToConstant:0];
    self.codePointScrollHeight = [scroll.heightAnchor constraintEqualToConstant:0];
    [NSLayoutConstraint activateConstraints:@[
        [list.leadingAnchor constraintEqualToAnchor:document.leadingAnchor],
        [list.topAnchor constraintEqualToAnchor:document.topAnchor],
        [document.trailingAnchor constraintEqualToAnchor:list.trailingAnchor],
        [document.bottomAnchor constraintEqualToAnchor:list.bottomAnchor],
        [document.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor],
        [document.topAnchor constraintEqualToAnchor:clip.topAnchor],
        [document.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor],
        self.codePointScrollWidth, self.codePointScrollHeight,
    ]];
    self.codePointList = list;
    self.codePointScroll = scroll;
    [self fitCodePointList];
    return scroll;
}

/// Gives the list of code points the size of its rows, up to its largest height.
- (void)fitCodePointList
{
    NSStackView *list = self.codePointList;
    NSScrollView *scroll = self.codePointScroll;
    if (!list || !scroll) return;
    NSSize size = list.fittingSize;
    BOOL scrolls = size.height > TSInfoCodePointRowsMaximumHeight;
    scroll.hasVerticalScroller = scrolls;
    CGFloat scroller = (scrolls && NSScroller.preferredScrollerStyle == NSScrollerStyleLegacy)
        ? [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy] : 0;
    self.codePointScrollWidth.constant = ceil(size.width) + scroller;
    self.codePointScrollHeight.constant = MIN(ceil(size.height), TSInfoCodePointRowsMaximumHeight);
}

/// A disclosure button opens or closes the details of its code point; the others stay as they are.
- (void)toggleCodePoint:(NSButton *)sender
{
    NSUInteger index = (NSUInteger)sender.tag;
    if (index >= self.codePointRows.count) return;
    if (sender.state == NSControlStateValueOn)
        [self.openCodePoints addIndex:index];
    else
        [self.openCodePoints removeIndex:index];
    [self showOpenCodePoints];
    [self fitCodePointList];
    [self fitToContents];
    // The row just opened or closed stays in sight.
    NSStackView *row = self.codePointRows[index];
    [row scrollRectToVisible:row.bounds];
}

/// Shows the details of the open code points, and only of them.
- (void)showOpenCodePoints
{
    for (NSUInteger index = 0; index < self.codePointRows.count; index++) {
        NSStackView *row = self.codePointRows[index];
        NSString *prefix = [NSString stringWithFormat:@"scalar.%lu.", (unsigned long)index];
        BOOL open = [self.openCodePoints containsIndex:index];
        NSStackView *line = (NSStackView *)row.arrangedSubviews.firstObject;
        for (NSView *view in line.arrangedSubviews)
            if ([view isKindOfClass:NSButton.class]) ((NSButton *)view).state = open ? NSControlStateValueOn : NSControlStateValueOff;
        NSView *detail = row.arrangedSubviews.count > 1 ? row.arrangedSubviews[1] : nil;
        if (open && !detail) {
            // Under the code point: indented by the disclosure button and the gap after it.
            CGFloat indent = ceil(line.arrangedSubviews.firstObject.fittingSize.width) + TSInfoListGap;
            [row addArrangedSubview:[self detailOfCodePoint:self.listedCodePoints[index].intValue prefix:prefix indent:indent]];
        } else if (!open && detail) {
            [row removeArrangedSubview:detail];
            [detail removeFromSuperview];
        }
    }
}

/// The glyph, block and category of one code point, under its code point.
- (NSView *)detailOfCodePoint:(UChar32)c prefix:(NSString *)prefix indent:(CGFloat)indent
{
    NSString *text = [[NSString alloc] initWithBytes:&(UTF32Char){(UTF32Char)c} length:sizeof(UTF32Char) encoding:NSUTF32LittleEndianStringEncoding] ?: @"";
    TSCharacterGlyphView *glyph = [[TSCharacterGlyphView alloc] initWithCharacter:text pointSize:TSInfoSmallGlyphPointSize
                                                                       minimumBox:TSInfoSmallGlyphBoxMinimum maximumBox:TSInfoSmallGlyphBoxMaximum];
    glyph.identifier = [prefix stringByAppendingString:@"glyph"];
    CGFloat tableWidth = TSInfoColumnWidth - indent - glyph.intrinsicContentSize.width - TSInfoPartGap;
    NSGridView *table = [self tableOfCodePoint:c prefix:prefix width:MAX(160, tableWidth) includingVersion:NO];
    NSStackView *detail = TSInfoStack(NSUserInterfaceLayoutOrientationHorizontal, NSLayoutAttributeCenterY, TSInfoPartGap, @[glyph, table]);
    detail.edgeInsets = NSEdgeInsetsMake(0, indent, 0, 0);
    detail.identifier = [prefix stringByAppendingString:@"detail"];
    return detail;
}

#pragma mark Several characters

- (NSView *)severalContents
{
    NSTextField *counts = TSInfoCopyable(TSInfoLabel(@"", [NSFont systemFontOfSize:TSInfoCountsSize weight:NSFontWeightSemibold], NSColor.labelColor, @"counts"));
    TSInfoSetText(counts, CountsText(self.counts), TSInfoCodePointsWidth);

    // The code points, two spaces apart; a line breaks only before a code point.
    NSMutableString *list = [NSMutableString string];
    [self.codePointStarts removeAllIndexes];
    BOOL more = NO;
    for (NSNumber *number in TSFirstCodePoints(self.text, self.ranges, TSInfoCodePointsShown, &more)) {
        if (list.length) [list appendString:@"  "];
        [self.codePointStarts addIndex:list.length];
        UChar32 c = number.intValue;
        [list appendString:TSCodePointText(c)];
        NSString *surrogates = TSSurrogatesText(c);
        if (surrogates) [list appendFormat:@" %@", surrogates];
    }
    if (more) {
        [list appendString:@"  "];
        [self.codePointStarts addIndex:list.length];
        [list appendString:@"\u2026"];
    }

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, TSInfoCodePointsWidth, TSInfoCodePointsMaximumHeight)];
    scroll.identifier = @"codePointsScroll";
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;
    scroll.hasHorizontalScroller = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;

    // TextKit 1, for the layout manager's say in where lines break.
    NSTextStorage *storage = [[NSTextStorage alloc] initWithString:list attributes:@{NSFontAttributeName: TSInfoCodeFont(),
                                                                                       NSForegroundColorAttributeName: NSColor.labelColor}];
    NSLayoutManager *layoutManager = [[NSLayoutManager alloc] init];
    layoutManager.delegate = self;
    [storage addLayoutManager:layoutManager];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(TSInfoCodePointsWidth, CGFLOAT_MAX)];
    container.lineFragmentPadding = 0;
    container.widthTracksTextView = YES;
    [layoutManager addTextContainer:container];
    NSTextView *textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, TSInfoCodePointsWidth, 10) textContainer:container];
    textView.identifier = @"codePoints";
    textView.editable = NO;
    textView.selectable = YES;
    textView.drawsBackground = NO;
    textView.textContainerInset = NSZeroSize;
    textView.verticallyResizable = YES;
    textView.horizontallyResizable = NO;
    textView.autoresizingMask = NSViewWidthSizable;
    textView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);

    // Laid out at the width it gets: the whole width, or what a scroller leaves when the list has to scroll.
    CGFloat height = [self heightOfTextView:textView container:container width:TSInfoCodePointsWidth];
    BOOL scrolls = height > TSInfoCodePointsMaximumHeight;
    if (scrolls) {
        scroll.hasVerticalScroller = YES;
        NSSize content = [NSScrollView contentSizeForFrameSize:NSMakeSize(TSInfoCodePointsWidth, TSInfoCodePointsMaximumHeight)
                                       horizontalScrollerClass:nil verticalScrollerClass:NSScroller.class
                                                    borderType:NSNoBorder controlSize:NSControlSizeRegular scrollerStyle:NSScroller.preferredScrollerStyle];
        height = [self heightOfTextView:textView container:container width:content.width];
    }
    scroll.documentView = textView;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.widthAnchor constraintEqualToConstant:TSInfoCodePointsWidth],
        [scroll.heightAnchor constraintEqualToConstant:MIN(height, TSInfoCodePointsMaximumHeight)],
    ]];
    return TSInfoStack(NSUserInterfaceLayoutOrientationVertical, NSLayoutAttributeLeading, TSInfoPartGap, @[counts, scroll]);
}

- (CGFloat)heightOfTextView:(NSTextView *)textView container:(NSTextContainer *)container width:(CGFloat)width
{
    [textView setFrameSize:NSMakeSize(width, NSHeight(textView.frame))];
    container.size = NSMakeSize(width, CGFLOAT_MAX);
    NSLayoutManager *layoutManager = container.layoutManager;
    [layoutManager ensureLayoutForTextContainer:container];
    CGFloat height = ceil(NSHeight([layoutManager usedRectForTextContainer:container]));
    [textView setFrameSize:NSMakeSize(width, height)];
    return height;
}

- (BOOL)layoutManager:(NSLayoutManager *)layoutManager shouldBreakLineByWordBeforeCharacterAtIndex:(NSUInteger)charIndex
{
    return [self.codePointStarts containsIndex:charIndex];
}

@end

NS_ASSUME_NONNULL_END
