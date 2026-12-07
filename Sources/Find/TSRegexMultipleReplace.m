// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSRegexMultipleReplace.h"
#import "TSRegexSearch.h"
#include <xlocale.h>

// The keys of a CotEditor replacement definition.
static NSString *const TSDefinitionRulesKey = @"replacements";
static NSString *const TSDefinitionSettingsKey = @"settings";
static NSString *const TSSettingsTextualKey = @"textualOptions";
static NSString *const TSSettingsRegexKey = @"regexOptions";
static NSString *const TSSettingsWholeWordKey = @"matchesFullWord";
static NSString *const TSSettingsUnescapesKey = @"unescapesReplacementString";
// TeXShop's own keys; CotEditor ignores them.
static NSString *const TSSettingsSyntaxKey = @"texshopReplacementSyntax";
static NSString *const TSSettingsYenKey = @"texshopYenIsBackslash";
static NSString *const TSSettingsEmptyKey = @"texshopIgnoresEmptyMatches";
static NSString *const TSSettingsWordsKey = @"texshopDelimitsByWhitespace";
static NSString *const TSSyntaxOgreKitValue = @"OgreKit";
static NSString *const TSSyntaxICUValue = @"ICU";

static const TSRegexFindOptions TSTextualOptionsMask = TSRegexFindIgnoreCase | TSRegexFindLiteral | TSRegexFindIgnoreDiacritics
    | TSRegexFindIgnoreWidth | TSRegexFindWholeWord | TSRegexFindDelimitByWhitespace | TSRegexFindYenIsBackslash;
static const TSRegexFindOptions TSRegexOptionsMask = TSRegexFindIgnoreCase | TSRegexFindDotMatchesLineSeparators
    | TSRegexFindAnchorsMatchLines | TSRegexFindAllowCommentsAndWhitespace | TSRegexFindUnicodeWordBoundaries
    | TSRegexFindIgnoreMetacharacters | TSRegexFindUseUnixLineSeparators
    | TSRegexFindUnescapesReplacement | TSRegexFindIgnoreEmptyMatches | TSRegexFindYenIsBackslash;

static BOOL TSIsBooleanValue(id value)
{
    return value && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

#pragma mark - Numbers read as Swift reads them

// CotEditor reads its options with Swift's JSONDecoder, which reads a number from its text, and only when it decodes it.
// NSJSONSerialization keeps only a double for most fractions, and refuses some numbers that Swift reads, such as
// `1e00000`. So NSJSONSerialization is given every number as `0`, and the two option numbers are read from their text.

typedef struct {
    NSStringEncoding encoding;
    NSUInteger width;       // Bytes in a code unit.
    BOOL bigEndian;
} TSJSONEncoding;

/// The encoding of JSON data, as NSJSONSerialization detects it.
static TSJSONEncoding TSJSONEncodingOfData(NSData *data)
{
    const uint8_t *b = data.bytes;
    NSUInteger n = data.length;
    if (n >= 4 && b[0] == 0 && b[1] == 0 && b[2] == 0xFE && b[3] == 0xFF)
        return (TSJSONEncoding){NSUTF32StringEncoding, 4, YES};
    if (n >= 4 && b[0] == 0xFF && b[1] == 0xFE && b[2] == 0 && b[3] == 0)
        return (TSJSONEncoding){NSUTF32StringEncoding, 4, NO};
    if (n >= 2 && b[0] == 0xFE && b[1] == 0xFF)
        return (TSJSONEncoding){NSUTF16StringEncoding, 2, YES};
    if (n >= 2 && b[0] == 0xFF && b[1] == 0xFE)
        return (TSJSONEncoding){NSUTF16StringEncoding, 2, NO};
    if (n >= 4 && b[0] == 0 && b[1] == 0 && b[2] == 0)
        return (TSJSONEncoding){NSUTF32BigEndianStringEncoding, 4, YES};
    if (n >= 4 && b[1] == 0 && b[2] == 0 && b[3] == 0)
        return (TSJSONEncoding){NSUTF32LittleEndianStringEncoding, 4, NO};
    if (n >= 2 && b[0] == 0)
        return (TSJSONEncoding){NSUTF16BigEndianStringEncoding, 2, YES};
    if (n >= 2 && b[1] == 0)
        return (TSJSONEncoding){NSUTF16LittleEndianStringEncoding, 2, NO};
    return (TSJSONEncoding){NSUTF8StringEncoding, 1, NO};
}

/// The text of JSON data, in the encoding NSJSONSerialization detects.
static NSString *_Nullable TSJSONText(NSData *data)
{
    NSString *text = [[NSString alloc] initWithData:data encoding:TSJSONEncodingOfData(data).encoding];
    if ([text hasPrefix:@"﻿"])
        text = [text substringFromIndex:1];
    return text;
}

static uint32_t TSJSONUnit(const uint8_t *bytes, NSUInteger index, TSJSONEncoding encoding)
{
    const uint8_t *unit = bytes + index * encoding.width;
    uint32_t value = 0;
    for (NSUInteger i = 0; i < encoding.width; i++)
        value |= (uint32_t)unit[encoding.bigEndian ? i : encoding.width - 1 - i] << (8 * (encoding.width - 1 - i));
    return value;
}

static void TSJSONSetUnit(uint8_t *bytes, NSUInteger index, TSJSONEncoding encoding, uint8_t character)
{
    uint8_t *unit = bytes + index * encoding.width;
    memset(unit, 0, encoding.width);
    unit[encoding.bigEndian ? encoding.width - 1 : 0] = character;
}

static BOOL TSIsJSONNumberCharacter(uint32_t c)
{
    return (c >= '0' && c <= '9') || c == '.' || c == '+' || c == '-' || c == 'e' || c == 'E';
}

/// JSON data in which every number is `0` followed by spaces, so that NSJSONSerialization accepts the numbers that
/// Swift's JSONDecoder accepts. Until it decodes a number, Swift takes as one any run of digits, `.`, `+`, `-`, `e` and
/// `E` that begins with a digit or `-`; anything else in the data stays as it is, in its own encoding.
static NSData *TSJSONDataWithPlainNumbers(NSData *data)
{
    TSJSONEncoding encoding = TSJSONEncodingOfData(data);
    NSMutableData *plain = [data mutableCopy];
    uint8_t *bytes = plain.mutableBytes;
    NSUInteger count = plain.length / encoding.width;
    BOOL inString = NO;
    for (NSUInteger i = 0; i < count; i++) {
        uint32_t c = TSJSONUnit(bytes, i, encoding);
        if (inString) {
            if (c == '\\')
                i++;
            else if (c == '"')
                inString = NO;
        } else if (c == '"') {
            inString = YES;
        } else if (c == '-' || (c >= '0' && c <= '9')) {
            TSJSONSetUnit(bytes, i, encoding, '0');
            while (i + 1 < count && TSIsJSONNumberCharacter(TSJSONUnit(bytes, i + 1, encoding)))
                TSJSONSetUnit(bytes, ++i, encoding, ' ');
        }
    }
    return plain;
}

typedef struct {
    CFStringInlineBuffer buffer;
    CFIndex length, index;
} TSJSONScanner;

static UniChar TSJSONPeek(TSJSONScanner *scanner)
{
    return scanner->index < scanner->length ? CFStringGetCharacterFromInlineBuffer(&scanner->buffer, scanner->index) : 0;
}

static void TSJSONSkipSpace(TSJSONScanner *scanner)
{
    for (UniChar c = TSJSONPeek(scanner); c == ' ' || c == '\t' || c == '\n' || c == '\r'; c = TSJSONPeek(scanner))
        scanner->index++;
}

/// Moves past the value at the scanner, which NSJSONSerialization has already found valid.
static BOOL TSJSONSkipValue(TSJSONScanner *scanner)
{
    NSInteger depth = 0;
    BOOL inString = NO;
    while (scanner->index < scanner->length) {
        UniChar c = TSJSONPeek(scanner);
        if (inString) {
            scanner->index += (c == '\\') ? 2 : 1;
            if (c == '"') {
                inString = NO;
                if (depth == 0)
                    return YES;
            }
            continue;
        }
        if (c == '"') {
            inString = YES;
        } else if (c == '{' || c == '[') {
            depth++;
        } else if (c == '}' || c == ']') {
            if (depth == 0)
                return YES;     // The end of a number or a literal that closes its container.
            if (--depth == 0) {
                scanner->index++;
                return YES;
            }
        } else if (depth == 0 && (c == ',' || c == ' ' || c == '\t' || c == '\n' || c == '\r')) {
            return YES;
        }
        scanner->index++;
    }
    return depth == 0 && !inString;
}

/// The range of the first value of each member of the object at the scanner, by key: NSJSONSerialization and Swift's
/// JSONDecoder both use the first of duplicate keys.
static NSDictionary<NSString *, NSValue *> *_Nullable TSJSONMemberRanges(TSJSONScanner *scanner, NSString *text)
{
    TSJSONSkipSpace(scanner);
    if (TSJSONPeek(scanner) != '{')
        return nil;
    scanner->index++;
    NSMutableDictionary<NSString *, NSValue *> *members = [NSMutableDictionary dictionary];
    for (;;) {
        TSJSONSkipSpace(scanner);
        if (TSJSONPeek(scanner) == '}')
            return members;
        CFIndex keyStart = scanner->index;
        if (TSJSONPeek(scanner) != '"' || !TSJSONSkipValue(scanner))
            return nil;
        NSString *keyText = [text substringWithRange:NSMakeRange((NSUInteger)keyStart, (NSUInteger)(scanner->index - keyStart))];
        id key = [keyText rangeOfString:@"\\"].location == NSNotFound
            ? [keyText substringWithRange:NSMakeRange(1, keyText.length - 2)]
            : [NSJSONSerialization JSONObjectWithData:[keyText dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data]
                                              options:NSJSONReadingFragmentsAllowed error:NULL];
        TSJSONSkipSpace(scanner);
        if (![key isKindOfClass:[NSString class]] || TSJSONPeek(scanner) != ':')
            return nil;
        scanner->index++;
        TSJSONSkipSpace(scanner);
        CFIndex valueStart = scanner->index;
        if (!TSJSONSkipValue(scanner))
            return nil;
        if (!members[key])
            members[key] = [NSValue valueWithRange:NSMakeRange((NSUInteger)valueStart, (NSUInteger)(scanner->index - valueStart))];
        TSJSONSkipSpace(scanner);
        if (TSJSONPeek(scanner) == ',')
            scanner->index++;
    }
}

/// The texts of the values of the settings object, by key.
static NSDictionary<NSString *, NSString *> *TSSettingsTexts(NSData *data)
{
    NSString *text = TSJSONText(data);
    if (!text)
        return @{};
    TSJSONScanner scanner = {.length = (CFIndex)text.length, .index = 0};
    CFStringInitInlineBuffer((__bridge CFStringRef)text, &scanner.buffer, CFRangeMake(0, scanner.length));
    NSValue *settingsRange = TSJSONMemberRanges(&scanner, text)[TSDefinitionSettingsKey];
    if (!settingsRange)
        return @{};
    scanner.index = (CFIndex)settingsRange.rangeValue.location;
    NSMutableDictionary<NSString *, NSString *> *texts = [NSMutableDictionary dictionary];
    [TSJSONMemberRanges(&scanner, text) enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSValue *range, BOOL *stop) {
        texts[key] = [text substringWithRange:range.rangeValue];
    }];
    return texts;
}

/// A decimal number as Foundation's Decimal reads its text: up to 128 bits of digits and an exponent from -128 to
/// 127, without trailing zeros. NO when Decimal refuses the text, or does not read all of it.
static BOOL TSDecimalOfNumberText(const char *s, BOOL *negative, unsigned __int128 *mantissa, int *exponent)
{
    const unsigned __int128 max = ~(unsigned __int128)0;
    unsigned __int128 m = 0;
    int e = 0;
    BOOL tooBig = NO;
    *negative = (*s == '-');
    if (*s == '-' || *s == '+')
        s++;
    for (; *s >= '0' && *s <= '9'; s++) {
        unsigned digit = (unsigned)(*s - '0');
        if (!tooBig && m <= (max - digit) / 10) {
            m = m * 10 + digit;
            continue;
        }
        // Digits that do not fit only raise the exponent.
        tooBig = YES;
        if (e == 127)
            return NO;
        e++;
    }
    if (*s == '.') {
        for (s++; *s >= '0' && *s <= '9'; s++) {
            unsigned digit = (unsigned)(*s - '0');
            if (tooBig)
                continue;
            if (m > (max - digit) / 10) {
                tooBig = YES;
                continue;
            }
            m = m * 10 + digit;
            if (e == -128)
                return NO;
            e--;
        }
    }
    if (*s == 'e' || *s == 'E') {
        s++;
        BOOL negativeExponent = (*s == '-');
        if (*s == '-' || *s == '+')
            s++;
        int value = 0;
        for (; *s >= '0' && *s <= '9'; s++) {
            value = value * 10 + (*s - '0');
            if (value > 254)
                return NO;
        }
        value = (negativeExponent ? -value : value) + e;
        if (value > 127 || value < -128)
            return NO;
        e = value;
    }
    if (*s)
        return NO;
    if (m != 0) {
        BOOL changed = NO;
        while (m % 10 == 0) {
            m /= 10;
            e++;
            changed = YES;
        }
        while (changed && e > 127) {
            m *= 10;
            e--;
        }
    }
    *mantissa = m;
    *exponent = e;
    return YES;
}

/// Whether the text of a number passes the first checks of Swift's JSONDecoder: it begins with a digit, or `-` and a
/// digit; a leading 0 is followed by nothing, `.`, `e` or `E`; the first `e` or `E` follows a digit; it ends with a
/// digit.
static BOOL TSJSONNumberTextIsPlausible(const char *s)
{
    const char *digits = (*s == '-') ? s + 1 : s;
    if (!(*digits >= '0' && *digits <= '9'))
        return NO;
    if (*digits == '0' && digits[1] && digits[1] != '.' && digits[1] != 'e' && digits[1] != 'E')
        return NO;
    const char *e = strpbrk(digits + 1, "eE");
    if (e && !(e[-1] >= '0' && e[-1] <= '9'))
        return NO;
    char last = s[strlen(s) - 1];
    return last >= '0' && last <= '9';
}

/// Reads the text of a JSON number as the JSONDecoder of macOS reads a UInt:
/// - an integer is read exactly, from 0 to UInt64.max;
/// - anything else is read as a double, which must be a whole number below 2^64; below 2^53 that double is the value;
/// - from 2^53, or when the double is not all of the text, the text is read as a Decimal, whose digits must fit in
///   64 bits; the fraction is cut off.
/// So `1.0` is 1, `1.5`, `-1` and `01` are refused, `9007199254740993.9` is 9007199254740993, and
/// `9223372036854775807.9` is refused.
static BOOL TSUnsignedValueOfNumberText(NSString *text, uint64_t *result)
{
    const char *s = text.UTF8String;
    if (!s || !TSJSONNumberTextIsPlausible(s))
        return NO;
    if (strpbrk(s, ".eE") == NULL && *s != '-') {
        uint64_t value = 0;
        BOOL fits = YES;
        for (const char *p = s; *p && fits; p++) {
            if (*p < '0' || *p > '9')
                return NO;
            fits = !__builtin_mul_overflow(value, 10, &value) && !__builtin_add_overflow(value, (uint64_t)(*p - '0'), &value);
        }
        if (fits) {
            *result = value;
            return YES;
        }
    }
    static locale_t cLocale;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cLocale = newlocale(LC_ALL_MASK, "C", NULL);
    });
    char *end = NULL;
    double d = strtod_l(s, &end, cLocale);
    if (!*end) {
        // UInt(exactly:); -0.0 is 0. 2^64 is the first double above UInt64.max.
        if (!(d >= 0 && d < 0x1p64 && d == floor(d)))
            return NO;
        if (d < 0x1p53) {
            *result = (uint64_t)d;
            return YES;
        }
    }
    BOOL negative = NO;
    unsigned __int128 mantissa = 0;
    int exponent = 0;
    if (!TSDecimalOfNumberText(s, &negative, &mantissa, &exponent) || negative || mantissa > UINT64_MAX)
        return NO;
    uint64_t value = (uint64_t)mantissa;
    for (; exponent < 0; exponent++)
        value /= 10;
    for (; exponent > 0; exponent--) {
        if (__builtin_mul_overflow(value, 10, &value))
            return NO;
    }
    *result = value;
    return YES;
}

/// Reads an option number of the settings as Swift's JSONDecoder reads a UInt. Booleans are refused.
static BOOL TSUnsignedValue(id value, NSString *_Nullable text, uint64_t *result)
{
    if (![value isKindOfClass:[NSNumber class]] || TSIsBooleanValue(value) || text == nil)
        return NO;
    NSString *numberText = text;
    return TSUnsignedValueOfNumberText(numberText, result);
}

/// Reads an optional boolean of the settings as Swift's decodeIfPresent reads a Bool: nil when it is missing or a JSON
/// null; anything but true or false turns `valid` to NO.
static NSNumber *_Nullable TSOptionalBooleanValue(id _Nullable value, BOOL *valid)
{
    if (value == nil || [value isKindOfClass:[NSNull class]])
        return nil;
    if (!TSIsBooleanValue(value)) {
        *valid = NO;
        return nil;
    }
    return value;
}

static NSError *TSDefinitionError(NSString *description)
{
    return [NSError errorWithDomain:TSRegexFindErrorDomain code:TSRegexFindErrorInvalidDefinition
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

@implementation TSRegexMultipleReplaceResult

- (instancetype)initWithString:(NSString *)string selectedRanges:(nullable NSArray<NSValue *> *)selectedRanges
                        counts:(NSArray<NSNumber *> *)counts errors:(NSDictionary<NSNumber *, NSError *> *)errors
{
    if ((self = [super init])) {
        _string = [string copy];
        _selectedRanges = [selectedRanges copy];
        _counts = [counts copy];
        _errors = [errors copy];
    }
    return self;
}

- (NSUInteger)totalCount
{
    NSUInteger total = 0;
    for (NSNumber *count in self.counts)
        total += count.unsignedIntegerValue;
    return total;
}

@end

@implementation TSRegexMultipleReplace

+ (TSRegexFindOptions)defaultTextualOptions
{
    return TSRegexFindYenIsBackslash;
}

+ (TSRegexFindOptions)defaultRegularExpressionOptions
{
    return TSRegexFindAnchorsMatchLines | TSRegexFindUnescapesReplacement | TSRegexFindYenIsBackslash;
}

- (instancetype)initWithRules:(NSArray<TSRegexReplacementRule *> *)rules
               textualOptions:(TSRegexFindOptions)textualOptions
     regularExpressionOptions:(TSRegexFindOptions)regularExpressionOptions
            replacementSyntax:(TSRegexReplacementSyntax)replacementSyntax
{
    if ((self = [super init])) {
        _rules = [rules copy];
        // The yen sign is one setting of the whole set.
        TSRegexFindOptions yen = (textualOptions | regularExpressionOptions) & TSRegexFindYenIsBackslash;
        _textualOptions = (textualOptions & TSTextualOptionsMask) | yen;
        _regularExpressionOptions = (regularExpressionOptions & TSRegexOptionsMask) | yen;
        _replacementSyntax = replacementSyntax == TSRegexReplacementSyntaxOgreKit ? TSRegexReplacementSyntaxOgreKit : TSRegexReplacementSyntaxICU;
    }
    return self;
}

- (nullable instancetype)initWithJSONData:(NSData *)data error:(NSError **)error
{
    NSError *parseError = nil;
    id root = [NSJSONSerialization JSONObjectWithData:TSJSONDataWithPlainNumbers(data) options:0 error:&parseError];
    NSDictionary *settings = [root isKindOfClass:[NSDictionary class]] ? root[TSDefinitionSettingsKey] : nil;
    NSArray *objects = [root isKindOfClass:[NSDictionary class]] ? root[TSDefinitionRulesKey] : nil;
    if (![settings isKindOfClass:[NSDictionary class]] || ![objects isKindOfClass:[NSArray class]]) {
        if (error)
            *error = parseError ?: TSDefinitionError(NSLocalizedStringFromTable(@"The replacement definition has no replacements or settings.", @"AdvancedFindEngine", @"A multiple replacement definition (CotEditor .cotrpl) lacks its rules or its settings."));
        return nil;
    }
    NSMutableArray<TSRegexReplacementRule *> *rules = [NSMutableArray array];
    for (id object in objects) {
        TSRegexReplacementRule *rule = [[TSRegexReplacementRule alloc] initWithJSONObject:object];
        if (!rule) {
            if (error)
                *error = TSDefinitionError(NSLocalizedStringFromTable(@"A replacement of the definition is not valid.", @"AdvancedFindEngine", @"A rule of a multiple replacement definition is not valid."));
            return nil;
        }
        [rules addObject:rule];
    }
    id textual = settings[TSSettingsTextualKey], regex = settings[TSSettingsRegexKey];
    BOOL booleansValid = YES;
    NSNumber *_Nullable wholeWord = TSOptionalBooleanValue(settings[TSSettingsWholeWordKey], &booleansValid);
    NSNumber *_Nullable unescapes = TSOptionalBooleanValue(settings[TSSettingsUnescapesKey], &booleansValid);
    id syntax = settings[TSSettingsSyntaxKey];
    id yen = settings[TSSettingsYenKey], empty = settings[TSSettingsEmptyKey], words = settings[TSSettingsWordsKey];
    uint64_t compareValue = 0, regexValue = 0;
    NSDictionary<NSString *, NSString *> *texts = TSSettingsTexts(data);
    if (!TSUnsignedValue(textual, texts[TSSettingsTextualKey], &compareValue) || !TSUnsignedValue(regex, texts[TSSettingsRegexKey], &regexValue)
        || !booleansValid) {
        if (error)
            *error = TSDefinitionError(NSLocalizedStringFromTable(@"The settings of the replacement definition are not valid.", @"AdvancedFindEngine", @"The settings of a multiple replacement definition are not valid."));
        return nil;
    }
    // Comparison options that the panel does not show (backwards, anchored, numeric, regular expression...) are
    // ignored rather than kept, so that nothing invisible changes what a set does (user's decision, 2026-11-12).
    NSStringCompareOptions compare = (NSStringCompareOptions)compareValue;
    NSRegularExpressionOptions regexOptions = (NSRegularExpressionOptions)regexValue;
    TSRegexFindOptions textualOptions = 0, regularExpressionOptions = 0;
    if (compare & NSCaseInsensitiveSearch) textualOptions |= TSRegexFindIgnoreCase;
    if (compare & NSLiteralSearch) textualOptions |= TSRegexFindLiteral;
    if (compare & NSDiacriticInsensitiveSearch) textualOptions |= TSRegexFindIgnoreDiacritics;
    if (compare & NSWidthInsensitiveSearch) textualOptions |= TSRegexFindIgnoreWidth;
    if (wholeWord.boolValue) textualOptions |= TSRegexFindWholeWord;
    if (regexOptions & NSRegularExpressionCaseInsensitive) regularExpressionOptions |= TSRegexFindIgnoreCase;
    if (regexOptions & NSRegularExpressionAllowCommentsAndWhitespace) regularExpressionOptions |= TSRegexFindAllowCommentsAndWhitespace;
    if (regexOptions & NSRegularExpressionDotMatchesLineSeparators) regularExpressionOptions |= TSRegexFindDotMatchesLineSeparators;
    if (regexOptions & NSRegularExpressionAnchorsMatchLines) regularExpressionOptions |= TSRegexFindAnchorsMatchLines;
    if (regexOptions & NSRegularExpressionUseUnicodeWordBoundaries) regularExpressionOptions |= TSRegexFindUnicodeWordBoundaries;
    if (regexOptions & NSRegularExpressionIgnoreMetacharacters) regularExpressionOptions |= TSRegexFindIgnoreMetacharacters;
    if (regexOptions & NSRegularExpressionUseUnixLineSeparators) regularExpressionOptions |= TSRegexFindUseUnixLineSeparators;
    // CotEditor reads a missing value as NO, though a new set unescapes.
    if (unescapes.boolValue) regularExpressionOptions |= TSRegexFindUnescapesReplacement;
    // TeXShop's own keys: anything but true is NO, so that CotEditor's files mean what they mean in CotEditor.
    if (TSIsBooleanValue(yen) && [yen boolValue]) textualOptions |= TSRegexFindYenIsBackslash;
    if (TSIsBooleanValue(empty) && [empty boolValue]) regularExpressionOptions |= TSRegexFindIgnoreEmptyMatches;
    if (TSIsBooleanValue(words) && [words boolValue]) textualOptions |= TSRegexFindDelimitByWhitespace;
    TSRegexReplacementSyntax replacementSyntax = [syntax isEqual:TSSyntaxOgreKitValue] ? TSRegexReplacementSyntaxOgreKit : TSRegexReplacementSyntaxICU;
    return [self initWithRules:rules textualOptions:textualOptions regularExpressionOptions:regularExpressionOptions replacementSyntax:replacementSyntax];
}

- (instancetype)initWithTabSeparatedText:(NSString *)text
{
    NSMutableArray<TSRegexReplacementRule *> *rules = [NSMutableArray array];
    // Every kind of line break ends a line, the vertical tab and the form feed included.
    for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSRange firstTab = [line rangeOfString:@"\t"];
        if (firstTab.location == NSNotFound || firstTab.location == 0)
            continue; // no replacement column, or nothing to find
        NSString *findString = [line substringToIndex:firstTab.location];
        NSString *rest = [line substringFromIndex:NSMaxRange(firstTab)];
        NSUInteger secondTab = [rest rangeOfString:@"\t"].location;
        NSString *replaceString = secondTab == NSNotFound ? rest : [rest substringToIndex:secondTab];
        [rules addObject:[[TSRegexReplacementRule alloc] initWithFindString:findString replaceString:replaceString
                                                      usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil]];
    }
    return [self initWithRules:rules textualOptions:0
      regularExpressionOptions:TSRegexFindAnchorsMatchLines | TSRegexFindUnescapesReplacement
             replacementSyntax:TSRegexReplacementSyntaxICU];
}

- (id)copyWithZone:(nullable NSZone *)zone
{
    return self;
}

- (BOOL)isEqual:(id)object
{
    if (![object isKindOfClass:[TSRegexMultipleReplace class]])
        return NO;
    TSRegexMultipleReplace *other = object;
    return [other.rules isEqualToArray:self.rules] && other.textualOptions == self.textualOptions
        && other.regularExpressionOptions == self.regularExpressionOptions && other.replacementSyntax == self.replacementSyntax;
}

- (NSUInteger)hash
{
    return self.rules.count ^ self.textualOptions ^ (self.regularExpressionOptions << 8);
}

- (NSData *)JSONData
{
    TSRegexFindOptions textual = self.textualOptions, regex = self.regularExpressionOptions;
    NSStringCompareOptions compare = 0;
    if (textual & TSRegexFindIgnoreCase) compare |= NSCaseInsensitiveSearch;
    if (textual & TSRegexFindLiteral) compare |= NSLiteralSearch;
    if (textual & TSRegexFindIgnoreDiacritics) compare |= NSDiacriticInsensitiveSearch;
    if (textual & TSRegexFindIgnoreWidth) compare |= NSWidthInsensitiveSearch;
    NSRegularExpressionOptions regexOptions = 0;
    if (regex & TSRegexFindIgnoreCase) regexOptions |= NSRegularExpressionCaseInsensitive;
    if (regex & TSRegexFindAllowCommentsAndWhitespace) regexOptions |= NSRegularExpressionAllowCommentsAndWhitespace;
    if (regex & TSRegexFindDotMatchesLineSeparators) regexOptions |= NSRegularExpressionDotMatchesLineSeparators;
    if (regex & TSRegexFindAnchorsMatchLines) regexOptions |= NSRegularExpressionAnchorsMatchLines;
    if (regex & TSRegexFindUnicodeWordBoundaries) regexOptions |= NSRegularExpressionUseUnicodeWordBoundaries;
    if (regex & TSRegexFindIgnoreMetacharacters) regexOptions |= NSRegularExpressionIgnoreMetacharacters;
    if (regex & TSRegexFindUseUnixLineSeparators) regexOptions |= NSRegularExpressionUseUnixLineSeparators;
    NSMutableDictionary<NSString *, id> *settings = [@{
        TSSettingsTextualKey: @(compare),
        TSSettingsRegexKey: @(regexOptions),
        TSSettingsWholeWordKey: (textual & TSRegexFindWholeWord) ? @YES : @NO,
        TSSettingsUnescapesKey: (regex & TSRegexFindUnescapesReplacement) ? @YES : @NO,
    } mutableCopy];
    if (self.replacementSyntax == TSRegexReplacementSyntaxOgreKit)
        settings[TSSettingsSyntaxKey] = TSSyntaxOgreKitValue;
    if (textual & TSRegexFindYenIsBackslash)
        settings[TSSettingsYenKey] = @YES;
    if (regex & TSRegexFindIgnoreEmptyMatches)
        settings[TSSettingsEmptyKey] = @YES;
    if (textual & TSRegexFindDelimitByWhitespace)
        settings[TSSettingsWordsKey] = @YES;
    NSMutableArray *objects = [NSMutableArray array];
    for (TSRegexReplacementRule *rule in self.rules)
        [objects addObject:rule.JSONObject];
    // Strings, numbers and booleans in dictionaries and arrays always serialize.
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{TSDefinitionRulesKey: objects, TSDefinitionSettingsKey: settings}
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                     error:NULL];
    return data ?: [NSData data];
}

- (TSRegexFindOptions)optionsForRule:(TSRegexReplacementRule *)rule
{
    TSRegexFindOptions options = rule.usesRegularExpression ? self.regularExpressionOptions | TSRegexFindRegularExpression : self.textualOptions;
    return rule.ignoresCase ? options | TSRegexFindIgnoreCase : options;
}

#pragma mark Applying the rules

/// The search that `rule` makes in `string`, or nil with the reason the rule cannot be used.
- (nullable TSRegexSearch *)searchOfRule:(TSRegexReplacementRule *)rule
                                inString:(NSString *)string
                          selectedRanges:(NSArray<NSValue *> *)selectedRanges
                             inSelection:(BOOL)inSelection
                              lineEnding:(nullable NSString *)lineEnding
                                   error:(NSError **)error
{
    NSString *findString = rule.findString;
    if (lineEnding)
        findString = TSRegexStringWithLineEnding(findString, (NSString *)lineEnding);
    TSRegexFindPattern *pattern = [[TSRegexFindPattern alloc] initWithFindString:findString options:[self optionsForRule:rule] error:error];
    if (!pattern)
        return nil;
    return [[TSRegexSearch alloc] initWithString:string pattern:pattern lineEnding:lineEnding
                                  selectedRanges:selectedRanges inSelection:inSelection error:error];
}

- (nullable TSRegexMultipleReplaceResult *)applyToString:(NSString *)string
                                          selectedRanges:(NSArray<NSValue *> *)selectedRanges
                                             inSelection:(BOOL)inSelection
                                              lineEnding:(nullable NSString *)lineEnding
                                            cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    return [self applyToString:string selectedRanges:selectedRanges inSelection:inSelection lineEnding:lineEnding cancellation:isCancelled progress:nil];
}

- (nullable TSRegexMultipleReplaceResult *)applyToString:(NSString *)string
                                          selectedRanges:(NSArray<NSValue *> *)selectedRanges
                                             inSelection:(BOOL)inSelection
                                              lineEnding:(nullable NSString *)lineEnding
                                            cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                progress:(nullable void (NS_NOESCAPE ^)(NSUInteger ruleIndex, NSUInteger ruleCount, double fractionCompleted))progress
{
    return [self applyToString:string selectedRanges:selectedRanges inSelection:inSelection lineEnding:lineEnding cancellation:isCancelled progress:progress error:NULL];
}

- (nullable TSRegexMultipleReplaceResult *)applyToString:(NSString *)string
                                          selectedRanges:(NSArray<NSValue *> *)selectedRanges
                                             inSelection:(BOOL)inSelection
                                              lineEnding:(nullable NSString *)lineEnding
                                            cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                progress:(nullable void (NS_NOESCAPE ^)(NSUInteger ruleIndex, NSUInteger ruleCount, double fractionCompleted))progress
                                                   error:(NSError **)outError
{
    // Once the caller has said YES, it is not asked again.
    __block BOOL cancelled = NO;
    BOOL (^question)(void) = isCancelled ? ^BOOL { if (!cancelled) cancelled = isCancelled(); return cancelled; } : nil;
    NSUInteger ruleCount = self.rules.count;
    NSString *text = [string copy];             // what the next rule works on
    NSArray<NSValue *> *selection = [selectedRanges copy];
    NSMutableArray<NSNumber *> *counts = [NSMutableArray arrayWithCapacity:ruleCount];
    NSMutableDictionary<NSNumber *, NSError *> *errors = [NSMutableDictionary dictionary];
    BOOL selectionHadCharacters = NO;
    for (NSValue *range in selection)
        selectionHadCharacters |= range.rangeValue.length > 0;
    for (NSUInteger ruleIndex = 0; ruleIndex < ruleCount; ruleIndex++) {
        if (question && question())
            return nil;
        TSRegexReplacementRule *rule = self.rules[ruleIndex];
        NSError *error = nil;
        TSRegexSearch *search = rule.enabled ? [self searchOfRule:rule inString:text selectedRanges:selection inSelection:inSelection lineEnding:lineEnding error:&error] : nil;
        if (!search) {
            // A rule that is off or cannot be used replaces nothing, and is done at once. A selection that the rules
            // before took away entirely leaves nothing to search: that rule simply finds nothing, which is no fault of it.
            BOOL emptied = selectionHadCharacters && [error.domain isEqualToString:TSRegexFindErrorDomain] && error.code == TSRegexFindErrorEmptySelection;
            if (error && !emptied)
                errors[@(ruleIndex)] = error;
            [counts addObject:@0];
            if (progress)
                progress(ruleIndex, ruleCount, 1.0);
            continue;
        }
        TSRegexReplacementTemplate *replacementTemplate = [[TSRegexReplacementTemplate alloc] initWithString:rule.replaceString pattern:search.pattern
                                                                                                       syntax:self.replacementSyntax];
        TSRegexEditList *edits = [search editsOfEveryMatchWithTemplate:replacementTemplate cancellation:question
                                                              progress:progress ? ^(double fraction, NSUInteger matches) { progress(ruleIndex, ruleCount, fraction); } : nil];
        if (!edits)
            return nil;
        // The next rule works on the text as this one left it, and in the selection as this one moved it. A rule
        // whose replacements, all together, give back the very characters of its ranges leaves the text itself, not a
        // copy of it; its count and the selection still come from its edits.
        NSString *edited = [edits editedStringAskingCancellation:question error:outError];
        if (!edited)
            return nil;
        text = (NSString *)edited;
        if (inSelection) {
            NSArray<NSValue *> *moved = [edits searchRangesAfterEditsAskingCancellation:question];
            if (!moved)
                return nil;
            selection = (NSArray<NSValue *> *)moved;
        }
        [counts addObject:@(edits.numberOfEdits)];
    }
    // Also after the last rule: a result that is no longer wanted is not handed on.
    if (question && question())
        return nil;
    return [[TSRegexMultipleReplaceResult alloc] initWithString:text selectedRanges:inSelection ? selection : nil counts:counts errors:errors];
}

- (nullable NSArray<NSValue *> *)matchesOfEveryRuleInString:(NSString *)string
                                             selectedRanges:(NSArray<NSValue *> *)selectedRanges
                                                inSelection:(BOOL)inSelection
                                                 lineEnding:(nullable NSString *)lineEnding
                                               cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    __block BOOL cancelled = NO;
    BOOL (^question)(void) = isCancelled ? ^BOOL { if (!cancelled) cancelled = isCancelled(); return cancelled; } : nil;
    NSMutableArray<NSValue *> *matches = [NSMutableArray array];
    for (TSRegexReplacementRule *rule in self.rules) {
        // Asked for every rule, also one that is off or cannot be used.
        if (question && question())
            return nil;
        TSRegexSearch *search = rule.enabled ? [self searchOfRule:rule inString:string selectedRanges:selectedRanges inSelection:inSelection lineEnding:lineEnding error:NULL] : nil;
        if (!search)
            continue;
        NSArray<NSValue *> *found = [search findAllWithCancellation:question];
        if (!found)
            return nil;
        [matches addObjectsFromArray:(NSArray<NSValue *> *)found];
    }
    return matches;
}

@end
