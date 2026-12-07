// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSRegexFindPattern.h"
#import "TSRegexPatternLexer.h"

static NSString *const TSYenSign = @"¥";

#pragma mark - Plain text found quickly

// NSString's search without NSLiteralSearch finds a word where the text has the same characters, or characters with
// the same canonical decomposition, or, for digits, numbers of the same value. For a word of the characters below, with
// no decomposable one, a match of the other kinds needs a character in the text whose decomposition is free of marks
// and made of the word's own characters (U+212A KELVIN SIGN for K, U+FA03 for 糖), or, for a word with a digit, another
// number.
// Where the text has none of them, every match is a literal match: the literal matches are found quickly, and each is
// checked by the same search, anchored there.

/// The characters whose canonical decomposition has no combining mark, with that decomposition, by the decomposition's
/// first UTF-16 unit.
static NSDictionary<NSNumber *, NSArray<NSArray *> *> *TSUnmarkedDecompositions(void)
{
    static NSDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary<NSNumber *, NSMutableArray<NSArray *> *> *byFirst = [NSMutableDictionary dictionary];
        NSCharacterSet *decomposable = NSCharacterSet.decomposableCharacterSet, *marks = NSCharacterSet.nonBaseCharacterSet;
        for (UTF32Char c = 0; c <= 0x10FFFF; c++) {
            if ((c & 0xFFFF) == 0 && ![decomposable hasMemberInPlane:(uint8_t)(c >> 16)]) {
                c += 0xFFFF;
                continue;
            }
            if (![decomposable longCharacterIsMember:c])
                continue;
            UTF32Char little = NSSwapHostIntToLittle(c);
            NSString *character = [[NSString alloc] initWithBytes:&little length:4 encoding:NSUTF32LittleEndianStringEncoding];
            NSString *decomposition = character.decomposedStringWithCanonicalMapping;
            if (decomposition.length == 0 || [decomposition rangeOfCharacterFromSet:marks].location != NSNotFound
                || [decomposition compare:character options:NSLiteralSearch] == NSOrderedSame)
                continue;
            NSNumber *first = @([decomposition characterAtIndex:0]);
            if (!byFirst[first])
                byFirst[first] = [NSMutableArray array];
            [byFirst[first] addObject:@[@(c), decomposition]];
        }
        table = byFirst;
    });
    return table;
}

/// The numbers (Unicode N*) other than the ASCII digits. NSString's search without NSLiteralSearch takes a digit of
/// another script or a number of the same value for an ASCII digit (U+0660 or U+3007 for 0), and in a row of numbers
/// even more (９〇 is found as ９0, macOS 27.2).
static NSCharacterSet *TSNumbersButASCIIDigits(void)
{
    static NSCharacterSet *numbers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *set = [NSCharacterSet.alphanumericCharacterSet mutableCopy];
        [set formIntersectionWithCharacterSet:NSCharacterSet.letterCharacterSet.invertedSet];
        [set removeCharactersInRange:NSMakeRange('0', 10)];
        numbers = [set copy];
    });
    return numbers;
}

/// The same numbers as a bitmap of the BMP and a set of the others.
static void TSNumbersButASCIIDigitsTables(NSData *_Nonnull *_Nonnull bmp, NSSet<NSNumber *> *_Nonnull *_Nonnull astral)
{
    static NSData *bitmap;
    static NSSet<NSNumber *> *others;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSCharacterSet *numbers = TSNumbersButASCIIDigits();
        bitmap = [numbers.bitmapRepresentation subdataWithRange:NSMakeRange(0, 0x10000 / 8)];
        NSMutableSet<NSNumber *> *all = [NSMutableSet set];
        for (UTF32Char c = 0x10000; c <= 0x10FFFF; c++) {
            if ((c & 0xFFFF) == 0 && ![numbers hasMemberInPlane:(uint8_t)(c >> 16)]) {
                c += 0xFFFF;
                continue;
            }
            if ([numbers longCharacterIsMember:c])
                [all addObject:@(c)];
        }
        others = all;
    });
    *bmp = bitmap;
    *astral = others;
}

/// The characters a quick word may hold: ASCII and Latin-1 but the controls (tab and LF are kept) and the soft hyphen,
/// the spacing modifier letters, CJK ideographs and symbols, kana but the sound marks, and full-width forms; no number
/// but the ASCII digits. NSString's search matches some other characters in its own way: U+0937 U+200D is found as
/// U+0937 U+0600, and U+00AD 1 as U+110BD 1 (macOS 27.2).
static inline BOOL TSIsQuickCharacter(unichar c)
{
    return (c == '\t' || c == '\n' || (c >= 0x20 && c < 0x7F) || (c >= 0xA0 && c < 0x0300 && c != 0xAD) || (c >= 0x3000 && c <= 0x3098)
            || (c >= 0x309D && c <= 0x30FF) || (c >= 0x3400 && c <= 0x4DBF) || (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0xFF01 && c <= 0xFF9D))
        && ![TSNumbersButASCIIDigits() characterIsMember:c];
}

/// A word that can be found quickly: only quick characters, none decomposable.
@interface TSQuickWord : NSObject {
@public
    NSUInteger _length;
    const unichar *_units;
    uint32_t _skip[256];
    /// The characters that a match of the word without NSLiteralSearch could hold in its place: a bitmap of the
    /// BMP, and the others; nil when there are none.
    NSData *_others;
    NSSet<NSNumber *> *_astralOthers;
    /// Whether the word has a digit, so that every number but the ASCII digits is one of them too.
    BOOL _hasDigit;
}
@property (nonatomic, readonly) NSData *unitData;
@end

@implementation TSQuickWord

+ (nullable TSQuickWord *)quickWordWithString:(NSString *)word
{
    NSUInteger length = word.length;
    if (length == 0 || [word rangeOfCharacterFromSet:NSCharacterSet.nonBaseCharacterSet].location != NSNotFound
        || [word.decomposedStringWithCanonicalMapping compare:word options:NSLiteralSearch] != NSOrderedSame)
        return nil;
    NSMutableData *units = [NSMutableData dataWithLength:length * sizeof(unichar)];
    unichar *u = units.mutableBytes;
    [word getCharacters:u range:NSMakeRange(0, length)];
    NSMutableIndexSet *own = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < length; i++) {
        if (!TSIsQuickCharacter(u[i]))
            return nil;
        [own addIndex:u[i]];
    }
    TSQuickWord *quick = [[TSQuickWord alloc] init];
    quick->_length = length;
    quick->_unitData = units;
    quick->_units = u;
    for (NSUInteger i = 0; i < 256; i++)
        quick->_skip[i] = (uint32_t)length;
    for (NSUInteger i = 0; i + 1 < length; i++)
        quick->_skip[u[i] & 0xFF] = (uint32_t)(length - 1 - i);
    __block NSMutableData *others = nil;
    NSMutableSet<NSNumber *> *astral = [NSMutableSet set];
    void (^addOther)(NSNumber *) = ^(NSNumber *character) {
        UTF32Char c = character.unsignedIntValue;
        if (c > 0xFFFF) {
            [astral addObject:character];
            return;
        }
        if (!others)
            others = [NSMutableData dataWithLength:0x10000 / 8];
        ((uint8_t *)others.mutableBytes)[c >> 3] |= (uint8_t)(1u << (c & 7));
    };
    // With a digit, any other number in the text is left to the search itself.
    quick->_hasDigit = [own intersectsIndexesInRange:NSMakeRange('0', 10)];
    if (quick->_hasDigit) {
        NSData *numberBitmap = nil;
        NSSet<NSNumber *> *astralNumbers = nil;
        TSNumbersButASCIIDigitsTables(&numberBitmap, &astralNumbers);
        others = [numberBitmap mutableCopy];
    }
    NSDictionary<NSNumber *, NSArray<NSArray *> *> *table = TSUnmarkedDecompositions();
    [own enumerateIndexesUsingBlock:^(NSUInteger first, BOOL *stop) {
        for (NSArray *entry in table[@(first)]) {
            NSString *decomposition = entry[1];
            BOOL allOwn = YES;
            for (NSUInteger i = 0; i < decomposition.length && allOwn; i++)
                allOwn = [own containsIndex:[decomposition characterAtIndex:i]];
            if (allOwn)
                addOther(entry[0]);
        }
    }];
    quick->_others = others;
    quick->_astralOthers = astral.count ? astral : nil;
    return quick;
}

/// Whether the characters hold one that a match of the word without NSLiteralSearch could hold in its place.
- (BOOL)hasOthersIn:(const unichar *)chars length:(NSUInteger)length
{
    // The BMP bitmap holds the numbers too when the word has a digit; none of them is ASCII.
    const uint8_t *bits = _others.bytes;
    NSData *numberBitmap = nil;
    NSSet<NSNumber *> *astralNumbers = nil;
    if (_hasDigit)
        TSNumbersButASCIIDigitsTables(&numberBitmap, &astralNumbers);
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = chars[i];
        if (c < 0x80)
            continue;
        if (bits && (bits[c >> 3] & (1u << (c & 7))))
            return YES;
        if ((_astralOthers || astralNumbers) && CFStringIsSurrogateHighCharacter(c) && i + 1 < length && CFStringIsSurrogateLowCharacter(chars[i + 1])) {
            NSNumber *scalar = @(CFStringGetLongCharacterForSurrogatePair(c, chars[i + 1]));
            if ([_astralOthers containsObject:scalar] || [astralNumbers containsObject:scalar])
                return YES;
        }
    }
    return NO;
}

/// The first literal match in chars[from - base ..< limit - base], or NSNotFound (Boyer-Moore-Horspool).
- (NSUInteger)literalMatchIn:(const unichar *)chars base:(NSUInteger)base from:(NSUInteger)from limit:(NSUInteger)limit
{
    NSUInteger m = _length;
    unichar last = _units[m - 1];
    for (NSUInteger i = from; i + m <= limit; ) {
        unichar c = chars[i - base + m - 1];
        if (c == last && memcmp(chars + (i - base), _units, (m - 1) * sizeof(unichar)) == 0)
            return i;
        i += _skip[c & 0xFF];
    }
    return NSNotFound;
}

@end

#pragma mark -

@interface TSRegexFindPattern ()
@property (nonatomic, readonly, nullable) NSRegularExpression *regex;
/// The words to look for in plain text; one word unless whitespace delimits them.
@property (nonatomic, readonly, copy) NSArray<NSString *> *words;
/// The quick form of each word that has one, by the word's index; empty unless the comparison is the plain one.
@property (nonatomic, readonly, copy) NSDictionary<NSNumber *, TSQuickWord *> *quickWords;
@end

@implementation TSRegexFindPattern

+ (NSString *)normalizedString:(NSString *)string options:(TSRegexFindOptions)options
{
    if (!(options & TSRegexFindYenIsBackslash) || [string rangeOfString:TSYenSign].location == NSNotFound)
        return [string copy];
    return [string stringByReplacingOccurrencesOfString:TSYenSign withString:@"\\"];
}

+ (NSError *)errorWithCode:(TSRegexFindError)code description:(NSString *)description underlyingError:(nullable NSError *)underlyingError
{
    NSMutableDictionary<NSErrorUserInfoKey, id> *info = [NSMutableDictionary dictionaryWithObject:description forKey:NSLocalizedDescriptionKey];
    if (underlyingError)
        info[NSUnderlyingErrorKey] = underlyingError;
    return [NSError errorWithDomain:TSRegexFindErrorDomain code:code userInfo:info];
}

+ (NSRegularExpressionOptions)regularExpressionOptions:(TSRegexFindOptions)options
{
    NSRegularExpressionOptions result = 0;
    if (options & TSRegexFindIgnoreCase) result |= NSRegularExpressionCaseInsensitive;
    if (options & TSRegexFindDotMatchesLineSeparators) result |= NSRegularExpressionDotMatchesLineSeparators;
    if (options & TSRegexFindAnchorsMatchLines) result |= NSRegularExpressionAnchorsMatchLines;
    if (options & TSRegexFindAllowCommentsAndWhitespace) result |= NSRegularExpressionAllowCommentsAndWhitespace;
    if (options & TSRegexFindUnicodeWordBoundaries) result |= NSRegularExpressionUseUnicodeWordBoundaries;
    if (options & TSRegexFindIgnoreMetacharacters) result |= NSRegularExpressionIgnoreMetacharacters;
    if (options & TSRegexFindUseUnixLineSeparators) result |= NSRegularExpressionUseUnixLineSeparators;
    return result;
}

+ (NSStringCompareOptions)compareOptions:(TSRegexFindOptions)options
{
    NSStringCompareOptions result = 0;
    if (options & TSRegexFindIgnoreCase) result |= NSCaseInsensitiveSearch;
    if (options & TSRegexFindLiteral) result |= NSLiteralSearch;
    if (options & TSRegexFindIgnoreDiacritics) result |= NSDiacriticInsensitiveSearch;
    if (options & TSRegexFindIgnoreWidth) result |= NSWidthInsensitiveSearch;
    return result;
}

- (nullable instancetype)initWithFindString:(NSString *)findString options:(TSRegexFindOptions)options error:(NSError **)error
{
    if (!(self = [super init]))
        return nil;
    NSString *normalized = [TSRegexFindPattern normalizedString:findString options:options];
    if (normalized.length == 0) {
        if (error)
            *error = [TSRegexFindPattern errorWithCode:TSRegexFindErrorEmptyFindString description:NSLocalizedStringFromTable(@"The find string is empty.", @"AdvancedFindEngine", @"A plain-text or regular expression find string has nothing to find.") underlyingError:nil];
        return nil;
    }
    _findString = [findString copy];
    _options = options;
    if (options & TSRegexFindRegularExpression) {
        NSError *regexError = nil;
        _regex = [NSRegularExpression regularExpressionWithPattern:normalized options:[TSRegexFindPattern regularExpressionOptions:options] error:&regexError];
        if (!_regex) {
            if (error)
                *error = [TSRegexFindPattern errorWithCode:TSRegexFindErrorInvalidPattern description:regexError.localizedDescription underlyingError:regexError];
            return nil;
        }
        // A pattern read literally has no groups, whatever it looks like.
        // From the lexer: not a (?<name> inside a class, a comment or \Q…\E, nor any with the pattern read literally.
        _captureGroupNames = [[TSRegexPatternLexer alloc] initWithString:normalized options:options].groupNames;
        _words = @[];
        _quickWords = @{};
    } else {
        _captureGroupNames = @[];
        if (options & TSRegexFindDelimitByWhitespace) {
            NSMutableArray<NSString *> *words = [NSMutableArray array];
            for (NSString *word in [normalized componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet])
                if (word.length > 0 && ![words containsObject:word])
                    [words addObject:word];
            if (words.count == 0) {
                if (error)
                    *error = [TSRegexFindPattern errorWithCode:TSRegexFindErrorEmptyFindString description:NSLocalizedStringFromTable(@"The find string is empty.", @"AdvancedFindEngine", @"A plain-text or regular expression find string has nothing to find.") underlyingError:nil];
                return nil;
            }
            _words = words;
        } else {
            _words = @[normalized];
        }
        NSMutableDictionary<NSNumber *, TSQuickWord *> *quickWords = [NSMutableDictionary dictionary];
        if ([TSRegexFindPattern compareOptions:options] == 0)
            for (NSUInteger i = 0; i < _words.count; i++)
                quickWords[@(i)] = [TSQuickWord quickWordWithString:_words[i]];
        _quickWords = quickWords;
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone
{
    return self;
}

- (BOOL)isRegularExpression
{
    return self.regex != nil;
}

- (BOOL)dependsOnPreviousMatch
{
    // \G after an odd number of backslashes, read unit by unit (not as characters: a combining mark may follow it).
    NSString *pattern = self.regex.pattern ?: @"";
    NSUInteger length = pattern.length;
    for (NSUInteger i = 1; i < length; i++) {
        if ([pattern characterAtIndex:i] != 'G')
            continue;
        NSUInteger backslashes = 0;
        while (backslashes < i && [pattern characterAtIndex:i - 1 - backslashes] == '\\')
            backslashes++;
        if (backslashes % 2 == 1)
            return YES;
    }
    return NO;
}

- (NSUInteger)numberOfCaptureGroups
{
    return self.regex.numberOfCaptureGroups;
}

- (BOOL)isEqual:(id)object
{
    if (![object isKindOfClass:[TSRegexFindPattern class]])
        return NO;
    TSRegexFindPattern *other = object;
    // Literal comparison: canonically equivalent find strings can match differently.
    return other.options == self.options && [other.findString compare:self.findString options:NSLiteralSearch] == NSOrderedSame;
}

- (NSUInteger)hash
{
    return self.findString.hash ^ self.options;
}

- (nullable NSTextCheckingResult *)resultWithRanges:(NSArray<NSValue *> *)ranges
{
    NSRegularExpression *_Nullable regex = self.regex;
    NSUInteger count = ranges.count;
    if (!regex || count == 0)
        return nil;
    NSMutableData *data = [NSMutableData dataWithLength:count * sizeof(NSRange)];
    NSRange *groups = data.mutableBytes;
    for (NSUInteger k = 0; k < count; k++)
        groups[k] = ranges[k].rangeValue;
    return [NSTextCheckingResult regularExpressionCheckingResultWithRanges:groups count:count regularExpression:(NSRegularExpression *)regex];
}

#pragma mark Matching

- (void)enumerateMatchesInString:(NSString *)string
                           range:(NSRange)range
                    cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                      usingBlock:(void (NS_NOESCAPE ^)(NSRange, NSTextCheckingResult *_Nullable, BOOL *))block
{
    NSParameterAssert(NSMaxRange(range) <= string.length);
    if (self.regex)
        [self enumerateRegexMatchesInString:string range:range cancellation:isCancelled usingBlock:block];
    else
        [self enumerateTextualMatchesInString:string range:range cancellation:isCancelled usingBlock:block];
}

- (void)enumerateRegexMatchesInString:(NSString *)string
                                range:(NSRange)range
                         cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                           usingBlock:(void (NS_NOESCAPE ^)(NSRange, NSTextCheckingResult *_Nullable, BOOL *))block
{
    NSRegularExpression *regex = (NSRegularExpression *)self.regex;
    BOOL skipsEmpty = (self.options & TSRegexFindIgnoreEmptyMatches) != 0;
    // The text around the range stays visible to look-around, \b and the anchors: the range is not the whole text.
    NSMatchingOptions matching = NSMatchingWithTransparentBounds | NSMatchingWithoutAnchoringBounds;
    if (isCancelled)
        matching |= NSMatchingReportProgress; // also called during a long stretch without a match
    // The caller is asked after every 64th match, and after every 256th report of a stretch searched without one: the
    // reports come about once per character, a match costs far more.
    __block NSUInteger matchesUnasked = 0, reportsUnasked = 0;
    [regex enumerateMatchesInString:string options:matching range:range usingBlock:^(NSTextCheckingResult *_Nullable result, NSMatchingFlags flags, BOOL *stop) {
        BOOL due = result ? ++matchesUnasked == 64 : ++reportsUnasked == 256;
        if (isCancelled && due) {
            matchesUnasked = 0;
            reportsUnasked = 0;
            if (isCancelled()) {
                *stop = YES;
                return;
            }
        }
        if (!result)
            return;
        NSRange match = result.range;
        // macOS 27.2 can answer with a match that runs past the end of the range: \R at a CR takes the LF after the
        // range, and an empty match can come after a range that ends inside a surrogate pair. Such a match is not in
        // the range, and neither is any that would follow it.
        if (match.location < range.location || NSMaxRange(match) > NSMaxRange(range)) {
            *stop = YES;
            return;
        }
        if (match.length == 0 && skipsEmpty)
            return;
        block(match, result, stop);
    }];
}

/// `\w` and `\b` as ICU reads them, for the whole word check of plain text.
static NSRegularExpression *TSWordCharacterExpression(void)
{
    static NSRegularExpression *expression;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ expression = [NSRegularExpression regularExpressionWithPattern:@"\\w" options:0 error:NULL]; });
    return expression;
}

static NSRegularExpression *TSWordBoundaryExpression(void)
{
    static NSRegularExpression *expression;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ expression = [NSRegularExpression regularExpressionWithPattern:@"\\b" options:0 error:NULL]; });
    return expression;
}

/// How a character of the text takes part in ICU's `\w` and `\b`, as far as it can be told from that character alone.
typedef NS_ENUM(NSInteger, TSWordClass) {
    TSWordClassWord,        // an ASCII letter, digit or low line
    TSWordClassOther,       // any other ASCII character: no word character, never joined to the one before it
    TSWordClassUnknown,     // beyond ASCII: ICU is asked, with the text around it
};

static TSWordClass TSClassOfUnit(unichar unit)
{
    if (unit >= 0x80)
        return TSWordClassUnknown;
    BOOL word = (unit >= 'a' && unit <= 'z') || (unit >= 'A' && unit <= 'Z') || (unit >= '0' && unit <= '9') || unit == '_';
    return word ? TSWordClassWord : TSWordClassOther;
}

/// Whether the code point in `units` of `string` is a word character. Only the units given are looked at, so half of a
/// surrogate pair is no word character.
static BOOL TSIsWordCodePoint(NSString *string, NSRange units)
{
    if (units.length == 1) {
        TSWordClass kind = TSClassOfUnit([string characterAtIndex:units.location]);
        if (kind != TSWordClassUnknown)
            return kind == TSWordClassWord;
    }
    NSString *codePoint = [string substringWithRange:units];
    return [TSWordCharacterExpression() firstMatchInString:codePoint options:NSMatchingAnchored range:NSMakeRange(0, codePoint.length)] != nil;
}

/// Whether ICU sees a word boundary at `index`, with the whole string around it. The search covers the code points on
/// both sides of `index`, since Foundation does not search an empty range at the end of a string.
static BOOL TSIsWordBoundaryByICU(NSString *string, NSUInteger index)
{
    NSUInteger length = string.length, from = index, to = index;
    if (from > 0)
        from -= from >= 2 && CFStringIsSurrogateLowCharacter([string characterAtIndex:from - 1])
            && CFStringIsSurrogateHighCharacter([string characterAtIndex:from - 2]) ? 2 : 1;
    if (to < length)
        to += to + 1 < length && CFStringIsSurrogateHighCharacter([string characterAtIndex:to])
            && CFStringIsSurrogateLowCharacter([string characterAtIndex:to + 1]) ? 2 : 1;
    __block BOOL boundary = NO;
    [TSWordBoundaryExpression() enumerateMatchesInString:string options:NSMatchingWithTransparentBounds | NSMatchingWithoutAnchoringBounds
                                                   range:NSMakeRange(from, to - from)
                                              usingBlock:^(NSTextCheckingResult *_Nullable result, NSMatchingFlags flags, BOOL *stop) {
        if (!result || result.range.location < index)
            return;
        boundary = result.range.location == index;
        *stop = YES;
    }];
    return boundary;
}

/// Whether there is a word boundary at `index`, which has the word character `inside` on one side: before it when
/// `inside` is the last character of a match, after it when it is the first. An ASCII word character there decides at
/// once: the edge of the text is a boundary next to it, and so is an ASCII character that is not a word character,
/// since no ASCII character is a mark or a format character that ICU would join to its neighbour. Anything else, a
/// mark at the edge of the text included, is left to ICU.
static BOOL TSIsWordBoundaryNextTo(NSString *string, NSUInteger index, NSUInteger inside)
{
    if (TSClassOfUnit([string characterAtIndex:inside]) == TSWordClassWord) {
        BOOL outsideIsBefore = inside >= index;
        if (outsideIsBefore ? index == 0 : index == string.length)
            return YES;
        TSWordClass outsideClass = TSClassOfUnit([string characterAtIndex:outsideIsBefore ? index - 1 : index]);
        if (outsideClass != TSWordClassUnknown)
            return outsideClass == TSWordClassOther;
    }
    return TSIsWordBoundaryByICU(string, index);
}

/// A plain-text match is a whole word when neither of its ends runs on into a word. An end whose own character is a
/// word character must be a word boundary; an end whose character is not one is always fine, so `-a` is found in `x-a`.
- (BOOL)isWholeWordMatch:(NSRange)match inString:(NSString *)string
{
    NSUInteger start = match.location, end = NSMaxRange(match);
    // The first and the last code point of the match, a surrogate pair counted whole only when the match holds both halves.
    NSRange first = NSMakeRange(start, 1), last = NSMakeRange(end - 1, 1);
    if (end - start >= 2 && CFStringIsSurrogateHighCharacter([string characterAtIndex:start]) && CFStringIsSurrogateLowCharacter([string characterAtIndex:start + 1]))
        first.length = 2;
    if (end - start >= 2 && CFStringIsSurrogateLowCharacter([string characterAtIndex:end - 1]) && CFStringIsSurrogateHighCharacter([string characterAtIndex:end - 2]))
        last = NSMakeRange(end - 2, 2);
    BOOL firstIsWord = TSIsWordCodePoint(string, first);
    // A match of one code point has it at both ends.
    BOOL lastIsWord = NSEqualRanges(first, last) ? firstIsWord : TSIsWordCodePoint(string, last);
    if (firstIsWord && !TSIsWordBoundaryNextTo(string, start, first.location))
        return NO;
    if (lastIsWord && !TSIsWordBoundaryNextTo(string, end, NSMaxRange(last) - 1))
        return NO;
    return YES;
}

/// NSString's search for one word between `location` and `limit`.
- (NSRange)searchWord:(NSString *)word inString:(NSString *)string from:(NSUInteger)location limit:(NSUInteger)limit compare:(NSStringCompareOptions)compare
{
    NSRange none = NSMakeRange(NSNotFound, 0);
    if (location >= limit)
        return none;
    NSRange found = [string rangeOfString:word options:compare range:NSMakeRange(location, limit - location)];
    // macOS 27.2 can find a combining mark as an empty range, or as one that ends past `limit`. Neither is a match,
    // and the word is not looked for further in the range.
    BOOL usable = found.location != NSNotFound && found.length > 0 && NSMaxRange(found) <= limit;
    return usable ? found : none;
}

/// The first match of a quick word, as searchWord finds it.
- (NSRange)rangeOfQuickWord:(TSQuickWord *)quick word:(NSString *)word inString:(NSString *)string
                      chars:(const unichar *)chars base:(NSUInteger)base from:(NSUInteger)location limit:(NSUInteger)limit
{
    if (location >= limit)
        return NSMakeRange(NSNotFound, 0);
    for (NSUInteger from = location; ; ) {
        NSUInteger at = [quick literalMatchIn:chars base:base from:from limit:limit];
        if (at == NSNotFound)
            return NSMakeRange(NSNotFound, 0);
        // The search reads the text a character at a time, and some characters join the next to them (U+0600 and a
        // digit): unless the character before the match is a quick one, the search itself is left to decide.
        if (at > 0 && !TSIsQuickCharacter(at > base ? chars[at - base - 1] : [string characterAtIndex:at - 1]))
            return [self searchWord:word inString:string from:location limit:limit compare:0];
        NSRange found = [string rangeOfString:word options:NSAnchoredSearch range:NSMakeRange(at, limit - at)];
        if (found.location != NSNotFound) {
            if (found.length == 0 || NSMaxRange(found) > limit)
                return NSMakeRange(NSNotFound, 0);
            return found;
        }
        from = at + 1;
    }
}

- (void)enumerateTextualMatchesInString:(NSString *)string
                                  range:(NSRange)range
                           cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                             usingBlock:(void (NS_NOESCAPE ^)(NSRange, NSTextCheckingResult *_Nullable, BOOL *))block
{
    NSStringCompareOptions compare = [TSRegexFindPattern compareOptions:self.options];
    BOOL wholeWord = (self.options & TSRegexFindWholeWord) != 0;
    NSUInteger limit = NSMaxRange(range);
    NSUInteger count = self.words.count;
    // The characters of the range, for the quick words that can be used in it.
    const unichar *chars = CFStringGetCharactersPtr((__bridge CFStringRef)string);
    NSUInteger base = 0;
    NSMutableData *copy = nil;
    // The quick form of each word that can use it in the range, by the word's index.
    NSMutableDictionary<NSNumber *, TSQuickWord *> *quick = [NSMutableDictionary dictionaryWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        TSQuickWord *_Nullable quickWord = self.quickWords[@(i)];
        if (quickWord == nil)
            continue;
        TSQuickWord *word = quickWord;
        if (!chars) {
            copy = [NSMutableData dataWithLength:range.length * sizeof(unichar)];
            [string getCharacters:copy.mutableBytes range:range];
            chars = copy.bytes;
            base = range.location;
        }
        if (!((word->_others || word->_astralOthers || word->_hasDigit) && [word hasOthersIn:chars + (range.location - base) length:range.length]))
            quick[@(i)] = word;
    }
    NSRange (^find)(NSUInteger, NSUInteger) = ^NSRange(NSUInteger i, NSUInteger from) {
        TSQuickWord *_Nullable quickWord = quick[@(i)];
        if (quickWord != nil) {
            TSQuickWord *word = quickWord;
            return [self rangeOfQuickWord:word word:self.words[i] inString:string chars:chars base:base from:from limit:limit];
        }
        return [self searchWord:self.words[i] inString:string from:from limit:limit compare:compare];
    };
    NSRange next[count];
    for (NSUInteger i = 0; i < count; i++)
        next[i] = find(i, range.location);
    NSUInteger location = range.location;
    NSUInteger steps = 0;
    while (YES) {
        if (isCancelled && ++steps % 64 == 0 && isCancelled())
            return;
        // The earliest candidate wins; the longer one breaks a tie.
        NSUInteger best = NSNotFound;
        for (NSUInteger i = 0; i < count; i++) {
            if (next[i].location == NSNotFound)
                continue;
            if (best == NSNotFound || next[i].location < next[best].location
                || (next[i].location == next[best].location && next[i].length > next[best].length))
                best = i;
        }
        if (best == NSNotFound)
            return;
        NSRange found = next[best];
        if (wholeWord && ![self isWholeWordMatch:found inString:string]) {
            // The next candidate of the same word can overlap the rejected one.
            next[best] = find(best, found.location + 1);
            continue;
        }
        BOOL stop = NO;
        block(found, nil, &stop);
        if (stop)
            return;
        location = NSMaxRange(found);
        for (NSUInteger i = 0; i < count; i++)
            if (next[i].location != NSNotFound && next[i].location < location)
                next[i] = find(i, location);
    }
}

@end
