// The engine of the Advanced Find panel: patterns, replacement strings in the ICU and OgreKit
// syntaxes, next/previous search, replace all and multiple replacement. Foundation only; nothing is displayed.
#import <Foundation/Foundation.h>
#import "TSRegexSearch.h"
#import "TSRegexMultipleReplace.h"

static int failures;
static void *_Nullable NoMemory(size_t size)
{
    return NULL;
}

/// Memory for new texts, counted; and the memory given back unfinished, counted too.
static NSUInteger allocations, givenBack;
static void *_Nullable CountedMemory(size_t size)
{
    allocations++;
    return malloc(size);
}
static void CountedGiveBack(void *pointer)
{
    givenBack++;
    free(pointer);
}

static void Check(BOOL ok, NSString *name)
{
    if (!ok) {
        printf("FAIL %s\n", name.UTF8String);
        failures++;
    }
}

static TSRegexFindPattern *Pattern(NSString *find, TSRegexFindOptions options)
{
    NSError *error = nil;
    TSRegexFindPattern *pattern = [[TSRegexFindPattern alloc] initWithFindString:find options:options error:&error];
    if (!pattern)
        printf("FAIL pattern %s: %s\n", find.UTF8String, error.localizedDescription.UTF8String), failures++;
    return pattern;
}

static NSString *Matches(NSString *find, TSRegexFindOptions options, NSString *text)
{
    TSRegexFindPattern *pattern = Pattern(find, options);
    if (!pattern)
        return @"<error>";
    TSRegexSearch *finder = [[TSRegexSearch alloc] initWithString:text pattern:pattern selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:NO error:NULL];
    NSMutableArray *parts = [NSMutableArray array];
    for (NSValue *value in [finder findAllWithCancellation:nil])
        [parts addObject:[text substringWithRange:value.rangeValue]];
    return [parts componentsJoinedByString:@"|"];
}

static NSString *ReplaceAll(NSString *find, TSRegexFindOptions options, NSString *replace, NSString *text, TSRegexReplacementSyntax syntax)
{
    TSRegexFindPattern *pattern = Pattern(find, options);
    if (!pattern)
        return @"<error>";
    TSRegexSearch *finder = [[TSRegexSearch alloc] initWithString:text pattern:pattern selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:NO error:NULL];
    TSRegexReplacementTemplate *template = [[TSRegexReplacementTemplate alloc] initWithString:replace pattern:pattern syntax:syntax];
    TSRegexReplaceAllResult *result = [finder replaceEveryMatchWithTemplate:template cancellation:nil];
    NSMutableString *output = [text mutableCopy];
    for (TSRegexFindReplacement *replacement in result.replacements.reverseObjectEnumerator)
        [output replaceCharactersInRange:replacement.range withString:replacement.string];
    return output;
}

static void ExpectMatches(NSString *find, TSRegexFindOptions options, NSString *text, NSString *expected)
{
    NSString *actual = Matches(find, options, text);
    Check([actual isEqualToString:expected], [NSString stringWithFormat:@"find %@ in %@: got [%@], expected [%@]", find, text, actual, expected]);
}

static void ExpectReplaceIn(TSRegexReplacementSyntax syntax, NSString *find, TSRegexFindOptions options, NSString *replace, NSString *text, NSString *expected)
{
    NSString *actual = ReplaceAll(find, options, replace, text, syntax);
    Check([actual isEqualToString:expected], [NSString stringWithFormat:@"replace %@ by %@ in %@ (syntax %ld): got [%@], expected [%@]", find, replace, text, (long)syntax, actual, expected]);
}

static void ExpectReplace(NSString *find, TSRegexFindOptions options, NSString *replace, NSString *text, NSString *expected)
{
    ExpectReplaceIn(TSRegexReplacementSyntaxOgreKit, find, options, replace, text, expected);
}

static void ExpectICU(NSString *find, TSRegexFindOptions options, NSString *replace, NSString *text, NSString *expected)
{
    ExpectReplaceIn(TSRegexReplacementSyntaxICU, find, options, replace, text, expected);
}

/// The string with every unit outside ASCII written as \uXXXX, so that lone surrogates can be printed.
static const char *Shown(NSString *string)
{
    NSMutableString *shown = [NSMutableString string];
    for (NSUInteger i = 0; i < string.length; i++) {
        unichar c = [string characterAtIndex:i];
        if (c < 0x80)
            [shown appendFormat:@"%C", c];
        else
            [shown appendFormat:@"\\u%04X", c];
    }
    return shown.UTF8String;
}

/// CotEditor's "Unescape replacement text", written here with a regular expression as CotEditor does.
static NSString *UnescapedLikeCotEditor(NSString *template)
{
    NSRegularExpression *escapes = [NSRegularExpression regularExpressionWithPattern:@"\\\\([0tnr\"'\\\\])" options:0 error:NULL];
    NSMutableString *result = [NSMutableString string];
    __block NSUInteger location = 0;
    [escapes enumerateMatchesInString:template options:0 range:NSMakeRange(0, template.length) usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        [result appendString:[template substringWithRange:NSMakeRange(location, match.range.location - location)]];
        NSString *c = [template substringWithRange:[match rangeAtIndex:1]];
        NSDictionary *map = @{@"0": [NSString stringWithFormat:@"%C", (unichar)0], @"t": @"\t", @"n": @"\n", @"r": @"\r", @"\"": @"\"", @"'": @"'", @"\\": @"\\\\"};
        [result appendString:map[c]];
        location = NSMaxRange(match.range);
    }];
    [result appendString:[template substringFromIndex:location]];
    return result;
}

/// The ICU syntax gives what NSRegularExpression gives; with unescaping, what it gives for CotEditor's unescaped template.
static void CompareWithFoundation(NSString *find, NSString *text, NSUInteger count, uint32_t seed, BOOL unescapes)
{
    // Single characters, and characters outside the BMP whole and as lone surrogates.
    static NSString *const alphabet = @"$$$\\\\0123456789ax{}&g<>+`'-uUtnr\"\n";
    NSMutableArray<NSString *> *pieces = [NSMutableArray array];
    for (NSUInteger j = 0; j < alphabet.length; j++)
        [pieces addObject:[alphabet substringWithRange:NSMakeRange(j, 1)]];
    unichar high = 0xD83D, low = 0xDE00;
    [pieces addObjectsFromArray:@[@"\U0001F600", @"\U0001F600", @"\U00020BB7", @"あ",
                                  [NSString stringWithCharacters:&high length:1], [NSString stringWithCharacters:&low length:1]]];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:find options:0 error:NULL];
    uint32_t state = seed;
    NSUInteger mismatches = 0;
    for (NSUInteger k = 0; k < count; k++) {
        NSMutableString *replace = [NSMutableString string];
        state = state * 1664525u + 1013904223u;
        NSUInteger length = (state >> 24) % 9;
        for (NSUInteger j = 0; j < length; j++) {
            state = state * 1664525u + 1013904223u;
            [replace appendString:pieces[(state >> 16) % pieces.count]];
        }
        NSString *expected = [regex stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:unescapes ? UnescapedLikeCotEditor(replace) : replace];
        NSString *actual = ReplaceAll(find, TSRegexFindRegularExpression | (unescapes ? TSRegexFindUnescapesReplacement : 0), replace, text, TSRegexReplacementSyntaxICU);
        if (![actual isEqualToString:expected] && mismatches++ < 5)
            printf("FAIL ICU template %s on %s: got [%s], Foundation gives [%s]\n", Shown(replace), find.UTF8String, Shown(actual), Shown(expected));
    }
    if (mismatches)
        failures++;
}

/// Plain text found as TSRegexFindPattern found it before quick words: NSString's search without options, the
/// earliest of the words winning and the longer breaking a tie, a match that is empty or beyond the range ending it.
static NSArray<NSValue *> *PlainMatchesBySearch(NSArray<NSString *> *words, NSString *string, NSRange range)
{
    NSUInteger limit = NSMaxRange(range), count = words.count;
    NSRange (^find)(NSString *, NSUInteger) = ^NSRange(NSString *word, NSUInteger location) {
        if (location >= limit)
            return NSMakeRange(NSNotFound, 0);
        NSRange found = [string rangeOfString:word options:0 range:NSMakeRange(location, limit - location)];
        return found.location == NSNotFound || found.length == 0 || NSMaxRange(found) > limit ? NSMakeRange(NSNotFound, 0) : found;
    };
    NSRange next[count];
    for (NSUInteger i = 0; i < count; i++)
        next[i] = find(words[i], range.location);
    NSMutableArray<NSValue *> *matches = [NSMutableArray array];
    for (;;) {
        NSUInteger best = NSNotFound;
        for (NSUInteger i = 0; i < count; i++)
            if (next[i].location != NSNotFound && (best == NSNotFound || next[i].location < next[best].location
                                                   || (next[i].location == next[best].location && next[i].length > next[best].length)))
                best = i;
        if (best == NSNotFound)
            return matches;
        NSRange found = next[best];
        [matches addObject:[NSValue valueWithRange:found]];
        for (NSUInteger i = 0; i < count; i++)
            if (next[i].location != NSNotFound && next[i].location < NSMaxRange(found))
                next[i] = find(words[i], NSMaxRange(found));
    }
}

/// Plain text is found quickly where it can be, and always where NSString's search finds it: random texts of
/// characters that decompose, compose, join or extend others, words taken from them, and random ranges.
static void ComparePlainSearch(NSUInteger count, uint32_t seed)
{
    unichar lone[] = {0xD800, 0xDC00};
    unichar nel = 0x0085;
    NSArray<NSString *> *pieces = @[@"a", @"b", @"K", @";", @"`", @" ", @"\n", @"\r", @"\r\n", @"\t", @"e", @"\u0301", @"\u00E9", @"A", @"\u030A", @"\u00C5",
        @"\u212B", @"\u212A", @"\u037E", @"\u1FEF", @"\u7CD6", @"\uFA03", @"\u304B", @"\u3099", @"\u304C", @"\u1100", @"\u1161", @"\u11A8", @"\uAC00",
        @"\u200D", @"\u200C", @"\uFF76", @"\uFF9E", @"\u0600", @"\u0915", @"\u094D", @"\u0937", @"\u263A", @"\uFE0F", @"\U0001F600", @"\U0002F800",
        @"\u4E3D", @"\u0387", @"\u00B7", @"x", @"y", @"\u00AD", @"\u0E40", @"\u0E01", @"\u0E33", @"\u0627", @"\u0644", @"\u0915\u094D\u0937",
        @"\U0001F1EF", @"\U0001F1F5", @"\U0001F3FB", @"\u2764", @"\u3000", @"\u309B", @"\uFF0C", @"\u02BC", @"\u00A0", @"\u2028",
        @"0", @"1", @"\uFF10", @"\u0601", @"\u06DD", @"\u070F", @"\u08E2", @"\u0D4E", @"\U000110BD", @"\u0660", @"\u0967", @"\u3007", @"\U000104A1",
        [NSString stringWithCharacters:&nel length:1], [NSString stringWithCharacters:lone length:1], [NSString stringWithCharacters:lone + 1 length:1]];
    // Words that can be found quickly, in texts that also hold what can match them otherwise or join them to a neighbor.
    NSArray<NSString *> *plain = @[@"a", @"b", @"K", @";", @"`", @" ", @"\n", @"\t", @"e", @"\u00E9", @"A", @"\u00C5", @"x", @"y", @"\u7CD6", @"0", @"9", @"\uFF10", @"\uFF19",
        @"\u4E3D", @"\u00B7", @"\u304B", @"\uFF76", @"\u3000", @"\uFF0C", @"\u02BC", @"\u00A0", @"\u00AD"];
    __block uint32_t state = seed;
    uint32_t (^next)(uint32_t) = ^uint32_t(uint32_t n) {
        state = state * 1664525u + 1013904223u;
        return (state >> 8) % n;
    };
    NSUInteger mismatches = 0, quick = 0;
    for (NSUInteger k = 0; k < count; k++) {
        // Some texts only ASCII, which NSString keeps in 8 bits; some mostly the characters of quick words.
        NSUInteger mode = next(4), alphabet = mode == 0 ? 10 : pieces.count;
        NSMutableString *text = [NSMutableString string];
        NSUInteger length = 1 + next(40);
        for (NSUInteger j = 0; j < length; j++)
            [text appendString:mode == 1 && next(4) ? plain[next((uint32_t)plain.count)] : pieces[next((uint32_t)alphabet)]];
        NSString *string = [text copy];
        NSString *find;
        if (next(2)) {
            NSUInteger start = next((uint32_t)string.length), size = 1 + next(4);
            find = [string substringWithRange:NSMakeRange(start, MIN(size, string.length - start))];
        } else {
            NSMutableString *word = [NSMutableString string];
            for (NSUInteger j = 1 + next(3); j > 0; j--)
                [word appendString:mode == 1 ? plain[next((uint32_t)plain.count)] : pieces[next((uint32_t)alphabet)]];
            find = word;
        }
        BOOL delimits = next(5) == 0;
        NSError *error = nil;
        TSRegexFindPattern *pattern = [[TSRegexFindPattern alloc] initWithFindString:find options:delimits ? TSRegexFindDelimitByWhitespace : 0 error:&error];
        if (!pattern)
            continue;
        NSMutableArray<NSString *> *words = [NSMutableArray array];
        for (NSString *word in delimits ? [find componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @[find])
            if (word.length > 0 && ![words containsObject:word])
                [words addObject:word];
        NSUInteger location = next((uint32_t)string.length + 1);
        NSRange range = NSMakeRange(location, next((uint32_t)(string.length - location) + 1));
        NSMutableArray<NSValue *> *found = [NSMutableArray array];
        [pattern enumerateMatchesInString:string range:range cancellation:nil usingBlock:^(NSRange match, NSTextCheckingResult *result, BOOL *stop) {
            [found addObject:[NSValue valueWithRange:match]];
        }];
        NSArray<NSValue *> *expected = PlainMatchesBySearch(words, string, range);
        quick += found.count;
        if (![found isEqual:expected] && mismatches++ < 5)
            printf("FAIL plain search of %s in %s %s: got %s, NSString finds %s\n", Shown(find), Shown(string), NSStringFromRange(range).UTF8String,
                   found.description.UTF8String, expected.description.UTF8String);
    }
    if (mismatches || quick == 0)
        failures++;
}

/// Quick words beside characters that join the next or the previous one (U+0600 and a digit), over the whole text and
/// a part of it, as NSString's search finds them.
static void ComparePlainNeighbors(void)
{
    NSMutableArray<NSString *> *neighbors = [NSMutableArray arrayWithArray:@[@"\u0600", @"\u0601", @"\u0602", @"\u0603", @"\u0604", @"\u0605",
        @"\u06DD", @"\u070F", @"\u0890", @"\u0891", @"\u08E2", @"\u0D4E", @"\U000110BD", @"\U000110CD", @"\u200D", @"\u200C", @"\u0301", @"\u094D",
        @"\uFE0F", @"\uFF9E", @"\u00AD", @"\r", @"\u1100", @"\u1161", @"\u0E40", @"\u0915", @"\u0627", @"\u2066", @"\uFEFF", @"\u034F",
        @"\u0660", @"\u0B66", @"\u3007", @"\u1369", @"\u0967", @"\U000104A0"]];
    unichar lone[] = {0xD800, 0xDC00};
    [neighbors addObject:[NSString stringWithCharacters:lone length:1]];
    [neighbors addObject:[NSString stringWithCharacters:lone + 1 length:1]];
    NSUInteger mismatches = 0;
    for (NSString *word in @[@"0", @"9", @"\uFF10", @"\uFF19", @"a", @"\u30AB", @"K", @";", @"12", @"\u3042\u3044"])
        for (NSString *t in neighbors)
            for (NSString *text in @[[t stringByAppendingString:word], [word stringByAppendingString:t], [NSString stringWithFormat:@"%@%@%@%@", t, word, t, word],
                                     [NSString stringWithFormat:@"x%@%@x", t, word]])
                for (NSUInteger start = 0; start < text.length; start++) {
                    NSRange range = NSMakeRange(start, text.length - start);
                    TSRegexFindPattern *pattern = [[TSRegexFindPattern alloc] initWithFindString:word options:0 error:NULL];
                    NSMutableArray<NSValue *> *found = [NSMutableArray array];
                    [pattern enumerateMatchesInString:text range:range cancellation:nil usingBlock:^(NSRange match, NSTextCheckingResult *result, BOOL *stop) {
                        [found addObject:[NSValue valueWithRange:match]];
                    }];
                    NSArray<NSValue *> *expected = PlainMatchesBySearch(@[word], text, range);
                    if (![found isEqual:expected] && mismatches++ < 5)
                        printf("FAIL plain search of %s in %s %s: got %s, NSString finds %s\n", Shown(word), Shown(text), NSStringFromRange(range).UTF8String,
                               found.description.UTF8String, expected.description.UTF8String);
                }
    // Pairs found while comparing: a soft hyphen taken for a prepended number sign, numbers in a row.
    NSArray<NSArray<NSString *> *> *pairs = @[@[@"\u00AD1", @"x\U000110BD1"], @[@"\uFF19\u3007", @"x\uFF190"], @[@"0", @"\u06000"], @[@"90", @"\uFF19\u3007"],
                                              @[@"90", @"9\u3007"], @[@"\u00AD", @"a\u00ADb"], @[@"\u3007", @"x0"],
                                              @[@"\u00AD1", @"\u0601\u00AD1\U000110BD1"]];
    for (NSArray<NSString *> *pair in pairs) {
        NSString *word = pair[0], *text = pair[1];
        for (NSUInteger start = 0; start < text.length; start++) {
            NSRange range = NSMakeRange(start, text.length - start);
            NSMutableArray<NSValue *> *found = [NSMutableArray array];
            [[[TSRegexFindPattern alloc] initWithFindString:word options:0 error:NULL] enumerateMatchesInString:text range:range cancellation:nil
                                                                                                       usingBlock:^(NSRange match, NSTextCheckingResult *result, BOOL *stop) {
                [found addObject:[NSValue valueWithRange:match]];
            }];
            NSArray<NSValue *> *expected = PlainMatchesBySearch(@[word], text, range);
            if (![found isEqual:expected] && mismatches++ < 10)
                printf("FAIL plain search of %s in %s %s: got %s, NSString finds %s\n", Shown(word), Shown(text), NSStringFromRange(range).UTF8String,
                       found.description.UTF8String, expected.description.UTF8String);
        }
    }
    if (mismatches)
        failures++;
}

/// Line endings are put in as a replacement of every CRLF, CR, LF, NEL, line separator and paragraph separator gives them.
static void CompareLineEndings(NSUInteger count, uint32_t seed)
{
    unichar nel = 0x0085;
    NSArray<NSString *> *pieces = @[@"a", @"b", @"\u3042", @"\n", @"\r", @"\r\n", @"\u2028", @"\u2029", [NSString stringWithCharacters:&nel length:1], @"\n\r", @"\U0001F600"];
    NSArray<NSString *> *lineEndings = @[@"\n", @"\r", @"\r\n", @"\u2028", @"$1\\"];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"\\r\\n|[\\r\\n\\u0085\\u2028\\u2029]" options:0 error:NULL];
    uint32_t state = seed;
    NSUInteger mismatches = 0;
    for (NSUInteger k = 0; k < count; k++) {
        NSMutableString *text = [NSMutableString string];
        state = state * 1664525u + 1013904223u;
        for (NSUInteger j = (state >> 24) % 8; j > 0; j--) {
            state = state * 1664525u + 1013904223u;
            [text appendString:pieces[(state >> 16) % pieces.count]];
        }
        state = state * 1664525u + 1013904223u;
        NSString *lineEnding = lineEndings[(state >> 16) % lineEndings.count];
        NSString *expected = [regex stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length)
                                                         withTemplate:[NSRegularExpression escapedTemplateForString:lineEnding]];
        NSString *actual = TSRegexStringWithLineEnding(text, lineEnding);
        if (![actual isEqualToString:expected] && mismatches++ < 5)
            printf("FAIL line endings %s in %s: got %s, expected %s\n", Shown(lineEnding), Shown(text), Shown(actual), Shown(expected));
    }
    if (mismatches)
        failures++;
}

int main(void)
{
    @autoreleasepool {
        const TSRegexFindOptions R = TSRegexFindRegularExpression | TSRegexFindDefaultOptions;
        const TSRegexFindOptions T = TSRegexFindDefaultOptions;

        // Replacement strings written for OgreKit keep their meaning in the OgreKit syntax.
        ExpectReplace(@"(a)(b)", R, @"\\2\\1", @"ab", @"ba");
        ExpectReplace(@"a(b)", R, @"[\\0|\\&]", @"ab", @"[ab|ab]");
        ExpectReplace(@"(?<x>a)(?<y>b)", R, @"\\g<y>\\g<x>\\g<1>", @"ab", @"baa");
        ExpectReplace(@"(a)|(b)", R, @"<\\+>", @"ab", @"<a><b>");
        ExpectReplace(@"b", R, @"[\\`|\\']", @"abc", @"a[a|c]c");
        ExpectReplace(@"x", R, @"(\\-)", @"1x23x", @"1(1)23(23)");
        ExpectReplace(@"a", R, @"\\t\\n\\r\\\\", @"a", @"\t\n\r\\");
        ExpectReplace(@"a", R, @"\\x{3042}\\x{1F600}\\x{D835}\\x{DC00}", @"a", @"あ\U0001F600\U0001D400");
        // TeX: `$` is literal, and an escaped letter stands for itself.
        ExpectReplace(@"(x)", R, @"$1$\\\\frac", @"x", @"$1$\\frac");
        ExpectReplace(@"a", R, @"\\section", @"a", @"section");
        ExpectReplace(@"a", R, @"b\\", @"a", @"b");
        ExpectReplace(@"(a)", R, @"\\9\\g<nope>\\g<", @"a", @"g<");
        // A yen sign counts as a backslash when the option is on.
        ExpectReplace(@"¥d+", R, @"<¥0>", @"a12", @"a<12>");
        ExpectReplace(@"¥d+", TSRegexFindRegularExpression, @"x", @"¥dd", @"x");
        ExpectReplace(@"¥", T, @"¥¥", @"\\a", @"\\\\a");
        // Plain text replacements are literal.
        ExpectReplace(@"a.", T, @"\\1$0", @"a.a", @"\\1$0a");

        // The ICU syntax, the default: as NSRegularExpression reads it, plus \t \n \r.
        ExpectICU(@"(a)(b)", R, @"$2$1", @"ab", @"ba");
        ExpectICU(@"(a)(b)", R, @"[$0|\\2\\1]", @"ab", @"[ab|21]");
        ExpectICU(@"(a)(b)", R, @"$12|$21|$9", @"ab", @"a2|b1|");
        ExpectICU(@"(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)", R, @"$11$10$110", @"abcdefghijk", @"kjk0");
        ExpectICU(@"(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)", R, @"[$13|$99|$019]", @"abcdefghijk", @"[||a9]");
        ExpectICU(@"a", R, @"\\t\\n\\r\\\\\\$", @"a", @"\t\n\r\\$");
        ExpectICU(@"(x)", R, @"$1$ \\$1\\$ $x$ $", @"x", @"x$ $1$ $x$ $");
        ExpectICU(@"a", R, @"\\section\\g<1>\\x{3042}b\\", @"a", @"sectiong<1>x{3042}b");
        ExpectICU(@"(?<n>a)", R, @"${n}$n\\g<n>", @"a", @"${n}$ng<n>");
        ExpectICU(@"¥d+", R, @"<$0¥$>", @"a12", @"a<12$>");
        ExpectICU(@"a.", T, @"\\1$0", @"a.a", @"\\1$0a");
        // NSRegularExpression copies a surrogate with the unit after it, so an escaped character outside the BMP
        // keeps the next character as it stands. `\\u` is only a `u`.
        ExpectICU(@"(a)", R, @"\\\U0001F600$1|\\\U00020BB7\U0001F600$1$1|\\\U0001F600\\$1|\\\U0001F600\\\\$1|\\あ$1", @"a",
                  @"\U0001F600$1|\U00020BB7\U0001F600$1a|\U0001F600\\a|\U0001F600\\$1|あa");
        CompareLineEndings(20000, 5);
        ComparePlainNeighbors();
        ComparePlainSearch(60000, 11);
        ComparePlainSearch(60000, 12);
        CompareWithFoundation(@"(a)(b)?(c)", @"xacy abcz ac", 3000, 1, NO);
        CompareWithFoundation(@"(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)(l)", @"-abcdefghijkl-", 3000, 7, NO);
        CompareWithFoundation(@"(a)(b)?(c)", @"xacy abcz ac", 3000, 11, YES);
        CompareWithFoundation(@"(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)(l)", @"-abcdefghijkl-", 3000, 17, YES);
        // Without unescaping, \t is a t, as in NSRegularExpression; with it, \0 is NUL and \\ stays one backslash.
        ExpectICU(@"(a)", TSRegexFindRegularExpression, @"\\t\\n$1\\0", @"a", @"tna0");
        ExpectICU(@"(a)", TSRegexFindRegularExpression | TSRegexFindUnescapesReplacement, @"\\t\\n$1\\0|\\\\n|\\\\\\n|\\\"", @"a",
                  [NSString stringWithFormat:@"\t\na%C|\\n|\\\n|\"", (unichar)0]);

        // Options of the regular expression.
        ExpectMatches(@"^\\w", R, @"ab\ncd", @"a|c");
        ExpectMatches(@"^\\w", TSRegexFindRegularExpression, @"ab\ncd", @"a");
        ExpectMatches(@"a.b", R, @"a\nb", @"");
        ExpectMatches(@"a.b", R | TSRegexFindDotMatchesLineSeparators, @"a\nb", @"a\nb");
        ExpectMatches(@"A", R | TSRegexFindIgnoreCase, @"aA", @"a|A");
        ExpectMatches(@"a b # comment", R | TSRegexFindAllowCommentsAndWhitespace, @"ab", @"ab");
        ExpectMatches(@"x*", R, @"axb", @"|x||");
        ExpectMatches(@"x*", R | TSRegexFindIgnoreEmptyMatches, @"axb", @"x");
        ExpectMatches(@"\\R", R, @"a\r\nb\nc", @"\r\n|\n");

        // Literal patterns and Unix line separators, for regular expressions.
        const TSRegexFindOptions L = R | TSRegexFindIgnoreMetacharacters;
        ExpectMatches(@"a.b", L, @"a.b axb", @"a.b");
        ExpectMatches(@"(?<x>a)", L, @"a (?<x>a)", @"(?<x>a)");
        Check(Pattern(@"(?<x>a)", L).captureGroupNames.count == 0 && Pattern(@"(?<x>a)", L).numberOfCaptureGroups == 0, @"a literal pattern has no groups");
        ExpectICU(@"\u3002", L, @"$0\\n", @"a\u3002b", @"a\u3002\nb");
        ExpectMatches(@"^b", R, @"a\rb", @"b");
        ExpectMatches(@"^b", R | TSRegexFindUseUnixLineSeparators, @"a\rb", @"");
        ExpectMatches(@"a.b", R | TSRegexFindUseUnixLineSeparators, @"a\rb", @"a\rb");

        // Plain text search.
        ExpectMatches(@"a.", T, @"a.ab", @"a.");
        ExpectMatches(@"cat", T | TSRegexFindWholeWord, @"cat concat cat_ cat.", @"cat|cat");
        ExpectMatches(@"aa", T, @"aaaa", @"aa|aa");
        ExpectMatches(@"aa", T | TSRegexFindWholeWord, @"aaa aa", @"aa");
        // Characters outside the BMP are letters too.
        ExpectMatches(@"a", T | TSRegexFindWholeWord, @"a\U00020BB7 \U00020BB7a a\U00010400 a", @"a");
        ExpectMatches(@"\U00020BB7", T | TSRegexFindWholeWord, @"x\U00020BB7y \U00020BB7", @"\U00020BB7");
        ExpectMatches(@"a", T | TSRegexFindWholeWord, @"\U0001F600a\U0001F600", @"a");
        // Word characters are ICU's \w, as in CotEditor: not circled digits or superscripts, but full-width low lines.
        ExpectMatches(@"a", T | TSRegexFindWholeWord, @"a\u2460 a\u00B2 a\uFF3F \u203Fa", @"a|a");
        // An edge that is not a word character needs no boundary.
        ExpectMatches(@"-a", T | TSRegexFindWholeWord, @"x-a x-ab --a", @"-a|-a");
        ExpectMatches(@"a-", T | TSRegexFindWholeWord, @"a-x ba- a--", @"a-|a-");
        // A combining mark belongs to the character before it, even at the edge of the text, where there is none.
        ExpectMatches(@"́", T | TSRegexFindWholeWord, @"́ a", @"");
        ExpectMatches(@"a", T | TSRegexFindWholeWord, @"á a あa a。 _a a_", @"a|a");
        ExpectMatches(@"foo bar", T | TSRegexFindDelimitByWhitespace, @"bar foo foobar", @"bar|foo|foo|bar");
        ExpectMatches(@"a ab", T | TSRegexFindDelimitByWhitespace, @"ab", @"ab");
        ExpectMatches(@"A", T | TSRegexFindIgnoreCase, @"aA", @"a|A");
        ExpectMatches(@"e", T | TSRegexFindIgnoreDiacritics, @"eé", @"e|é");
        ExpectMatches(@"a1", T | TSRegexFindIgnoreWidth, @"ａ１ a1", @"ａ１|a1");
        ExpectMatches(@"¥section", T, @"\\section", @"\\section");

        // Errors.
        NSError *error = nil;
        Check([[TSRegexFindPattern alloc] initWithFindString:@"(" options:R error:&error] == nil && error.code == TSRegexFindErrorInvalidPattern, @"an invalid pattern is reported");
        error = nil;
        Check([[TSRegexFindPattern alloc] initWithFindString:@"" options:R error:&error] == nil && error.code == TSRegexFindErrorEmptyFindString, @"an empty find string is reported");
        error = nil;
        Check([[TSRegexFindPattern alloc] initWithFindString:@" \n" options:T | TSRegexFindDelimitByWhitespace error:&error] == nil && error.code == TSRegexFindErrorEmptyFindString, @"only whitespace has no word to find");
        TSRegexFindPattern *x = Pattern(@"x", R);
        error = nil;
        Check([[TSRegexSearch alloc] initWithString:@"x" pattern:x selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:YES error:&error] == nil && error.code == TSRegexFindErrorEmptySelection, @"an empty selection cannot be searched in");

        // Next and previous match, wrapping.
        NSString *text = @"x1 x2 x3";
        NSArray<NSValue *> *(^matchesFrom)(NSRange) = ^(NSRange selection) {
            TSRegexSearch *f = [[TSRegexSearch alloc] initWithString:text pattern:Pattern(@"x\\d", R) selectedRanges:@[[NSValue valueWithRange:selection]] inSelection:NO error:NULL];
            return [f findAllWithCancellation:nil];
        };
        TSRegexSearch *(^finderAt)(NSRange) = ^(NSRange selection) {
            return [[TSRegexSearch alloc] initWithString:text pattern:Pattern(@"x\\d", R) selectedRanges:@[[NSValue valueWithRange:selection]] inSelection:NO error:NULL];
        };
        BOOL wrapped = NO;
        NSArray *all = matchesFrom(NSMakeRange(0, 0));
        Check(NSEqualRanges([finderAt(NSMakeRange(3, 2)) rangeToSelectAmongMatches:all forward:YES acceptsSelection:NO wrapAround:YES didWrap:&wrapped], NSMakeRange(6, 2)) && !wrapped, @"next after the selected match");
        Check(NSEqualRanges([finderAt(NSMakeRange(6, 2)) rangeToSelectAmongMatches:all forward:YES acceptsSelection:NO wrapAround:YES didWrap:&wrapped], NSMakeRange(0, 2)) && wrapped, @"next wraps to the top");
        Check([finderAt(NSMakeRange(6, 2)) rangeToSelectAmongMatches:all forward:YES acceptsSelection:NO wrapAround:NO didWrap:&wrapped].location == NSNotFound, @"next stops at the end without wrapping");
        Check(NSEqualRanges([finderAt(NSMakeRange(3, 2)) rangeToSelectAmongMatches:all forward:NO acceptsSelection:NO wrapAround:YES didWrap:&wrapped], NSMakeRange(0, 2)) && !wrapped, @"previous before the selected match");
        Check(NSEqualRanges([finderAt(NSMakeRange(0, 2)) rangeToSelectAmongMatches:all forward:NO acceptsSelection:NO wrapAround:YES didWrap:&wrapped], NSMakeRange(6, 2)) && wrapped, @"previous wraps to the bottom");
        Check(NSEqualRanges([finderAt(NSMakeRange(3, 2)) rangeToSelectAmongMatches:all forward:YES acceptsSelection:YES wrapAround:YES didWrap:&wrapped], NSMakeRange(3, 2)), @"incremental search keeps the selected match");
        TSRegexSearch *empty = [[TSRegexSearch alloc] initWithString:@"ab" pattern:Pattern(@"x*", R) selectedRanges:@[[NSValue valueWithRange:NSMakeRange(1, 0)]] inSelection:NO error:NULL];
        Check(NSEqualRanges([empty rangeToSelectAmongMatches:[empty findAllWithCancellation:nil] forward:YES acceptsSelection:NO wrapAround:YES didWrap:&wrapped], NSMakeRange(2, 0)), @"an empty match at the caret is passed over");

        // Selection scope and replace in selection.
        TSRegexSearch *scoped = [[TSRegexSearch alloc] initWithString:@"aa|aa|aa" pattern:Pattern(@"a", R)
                                                           selectedRanges:@[[NSValue valueWithRange:NSMakeRange(6, 2)], [NSValue valueWithRange:NSMakeRange(0, 2)]] inSelection:YES error:NULL];
        TSRegexReplaceAllResult *scopedResult = [scoped replaceEveryMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"bbb" pattern:scoped.pattern syntax:TSRegexReplacementSyntaxICU] cancellation:nil];
        Check(scopedResult.numberOfMatches == 4 && scopedResult.replacements.count == 2, @"replace all in two selections");
        Check([scopedResult.selectedRanges isEqual:@[[NSValue valueWithRange:NSMakeRange(0, 6)], [NSValue valueWithRange:NSMakeRange(10, 6)]]], @"selections follow the replaced text");
        TSRegexSearch *lookaround = [[TSRegexSearch alloc] initWithString:@"xa ya" pattern:Pattern(@"(?<=x)a", R)
                                                               selectedRanges:@[[NSValue valueWithRange:NSMakeRange(1, 1)]] inSelection:YES error:NULL];
        Check([lookaround findAllWithCancellation:nil].count == 1, @"look-behind sees the text before the selection");
        TSRegexSearch *lookahead = [[TSRegexSearch alloc] initWithString:@"ab" pattern:Pattern(@"a(?=b)", R)
                                                              selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 1)]] inSelection:YES error:NULL];
        Check([lookahead findAllWithCancellation:nil].count == 1, @"look-ahead sees the text after the selection");
        TSRegexSearch *boundary = [[TSRegexSearch alloc] initWithString:@"concat" pattern:Pattern(@"\\bcat", R)
                                                             selectedRanges:@[[NSValue valueWithRange:NSMakeRange(3, 3)]] inSelection:YES error:NULL];
        Check([boundary findAllWithCancellation:nil].count == 0, @"the edge of the selection is not a word boundary");
        TSRegexSearch *one = [[TSRegexSearch alloc] initWithString:@"say hello" pattern:Pattern(@"h(e)llo", R)
                                                        selectedRanges:@[[NSValue valueWithRange:NSMakeRange(4, 5)]] inSelection:NO error:NULL];
        TSRegexFindReplacement *single = [one replacementOfSelectedMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"j\\1llo" pattern:one.pattern syntax:TSRegexReplacementSyntaxOgreKit]];
        Check([single isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(4, 5) string:@"jello"]], @"replace the selected match");
        TSRegexSearch *outside = [[TSRegexSearch alloc] initWithString:@"hello say" pattern:Pattern(@"hello", R)
                                                       selectedRanges:@[[NSValue valueWithRange:NSMakeRange(4, 5)]] inSelection:NO error:NULL];
        Check([outside replacementOfSelectedMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"" pattern:outside.pattern syntax:TSRegexReplacementSyntaxICU]] == nil,
              @"Replace takes only a match inside the selection");
        // A range that ends between CR and LF: \R does not take the LF after it.
        TSRegexSearch *halfBreak = [[TSRegexSearch alloc] initWithString:@"a\r\nb" pattern:Pattern(@"\\R", R)
                                                         selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 2)]] inSelection:YES error:NULL];
        Check([halfBreak findAllWithCancellation:nil].count == 0, @"a match that runs past the selection is not found");
        // A typed search going backwards may keep a match that ends with the selection, but not the selection itself.
        Check(NSEqualRanges([finderAt(NSMakeRange(3, 3)) rangeToSelectAmongMatches:all forward:NO acceptsSelection:YES wrapAround:YES didWrap:&wrapped], NSMakeRange(3, 2)) && !wrapped
              && NSEqualRanges([finderAt(NSMakeRange(3, 2)) rangeToSelectAmongMatches:all forward:NO acceptsSelection:YES wrapAround:YES didWrap:&wrapped], NSMakeRange(0, 2)),
              @"a typed search backwards keeps a match that ends with the selection");
        // Limited to the selection, Find Next and Previous give the first and the last match without going round.
        TSRegexSearch *within = [[TSRegexSearch alloc] initWithString:text pattern:Pattern(@"x\\d", R) selectedRanges:@[[NSValue valueWithRange:NSMakeRange(3, 5)]] inSelection:YES error:NULL];
        NSArray *inside = [within findAllWithCancellation:nil];
        Check(NSEqualRanges([within rangeToSelectAmongMatches:inside forward:YES acceptsSelection:NO wrapAround:YES didWrap:&wrapped], NSMakeRange(3, 2)) && !wrapped
              && NSEqualRanges([within rangeToSelectAmongMatches:inside forward:NO acceptsSelection:NO wrapAround:YES didWrap:&wrapped], NSMakeRange(6, 2)) && !wrapped,
              @"in the selection, next and previous are the first and the last match");
        TSRegexSearch *none = [[TSRegexSearch alloc] initWithString:@"say hello" pattern:Pattern(@"x", R)
                                                         selectedRanges:@[[NSValue valueWithRange:NSMakeRange(4, 5)]] inSelection:NO error:NULL];
        Check([none replacementOfSelectedMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"" pattern:none.pattern syntax:TSRegexReplacementSyntaxICU]] == nil, @"no replacement without a match in the selection");
        // A caret at the end of the text: Replace judges \b, \B and $ there as a search of the whole text does.
        for (NSArray *row in @[@[@"\\b", @YES], @[@"\\B", @NO], @[@"$", @YES]]) {
            TSRegexSearch *atEnd = [[TSRegexSearch alloc] initWithString:@"abc" pattern:Pattern(row[0], R)
                                                          selectedRanges:@[[NSValue valueWithRange:NSMakeRange(3, 0)]] inSelection:NO error:NULL];
            TSRegexFindReplacement *bar = [atEnd replacementOfSelectedMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"|" pattern:atEnd.pattern syntax:TSRegexReplacementSyntaxICU]];
            BOOL found = [[atEnd findAllWithCancellation:nil] containsObject:[NSValue valueWithRange:NSMakeRange(3, 0)]];
            Check(found == [row[1] boolValue] && (bar != nil) == found
                  && (!bar || [bar isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 0) string:@"|"]]),
                  [NSString stringWithFormat:@"Replace at the end of the text agrees with Find for %@", row[0]]);
        }
        // The selected match as the whole text has it: \G and the matches before it read as they do for Find Next.
        TSRegexReplacementTemplate *(^icu)(TSRegexSearch *, NSString *) = ^(TSRegexSearch *search, NSString *string) {
            return [[TSRegexReplacementTemplate alloc] initWithString:string pattern:search.pattern syntax:TSRegexReplacementSyntaxICU];
        };
        TSRegexSearch *anchored = [[TSRegexSearch alloc] initWithString:@"a b" pattern:Pattern(@"\\G(\\w)|\\w", R)
                                                          selectedRanges:@[[NSValue valueWithRange:NSMakeRange(2, 1)]] inSelection:NO error:NULL];
        Check([[anchored replacementOfSelectedMatchWithTemplate:icu(anchored, @"<$1>")] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(2, 1) string:@"<>"]],
              @"Replace takes the groups of the match in the whole text");
        TSRegexSearch *(^digits)(NSRange) = ^(NSRange selected) {
            return [[TSRegexSearch alloc] initWithString:@"a12b" pattern:Pattern(@"\\d*", R) selectedRanges:@[[NSValue valueWithRange:selected]] inSelection:NO error:NULL];
        };
        Check([digits(NSMakeRange(2, 0)) replacementOfSelectedMatchWithTemplate:icu(digits(NSMakeRange(2, 0)), @"|")] == nil
              && [[digits(NSMakeRange(3, 0)) replacementOfSelectedMatchWithTemplate:icu(digits(NSMakeRange(3, 0)), @"|")] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 0) string:@"|"]]
              && [[digits(NSMakeRange(1, 2)) replacementOfSelectedMatchWithTemplate:icu(digits(NSMakeRange(1, 2)), @"|")] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(1, 2) string:@"|"]],
              @"a caret is replaced only where the whole text has an empty match");
        // \G with a match before it that a search from that match reads otherwise: the groups of the whole text.
        TSRegexSearch *(^spaced)(NSString *) = ^(NSString *find) {
            return [[TSRegexSearch alloc] initWithString:@" a-b" pattern:Pattern(find, R) selectedRanges:@[[NSValue valueWithRange:NSMakeRange(3, 1)]] inSelection:NO error:NULL];
        };
        TSRegexSearch *eitherSide = spaced(@"\\G(a-|b)|[ab]"), *grouped = spaced(@"\\G(a-b)|([ab])");
        Check([[eitherSide replacementOfSelectedMatchWithTemplate:icu(eitherSide, @"<$1>")] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 1) string:@"<>"]]
              && [[grouped replacementOfSelectedMatchWithTemplate:icu(grouped, @"<$1:$2>")] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 1) string:@"<:b>"]],
              @"with \\G, Replace takes the groups of the whole text whatever the match before it reads from its own start");
        // OgreKit's \- is the text after the match before; for characters selected by hand, after the selection's start.
        TSRegexSearch *between = [[TSRegexSearch alloc] initWithString:@"a b" pattern:Pattern(@"[ab]", R)
                                                         selectedRanges:@[[NSValue valueWithRange:NSMakeRange(2, 1)]] inSelection:NO error:NULL];
        TSRegexReplacementTemplate *dash = [[TSRegexReplacementTemplate alloc] initWithString:@"<\\->" pattern:between.pattern syntax:TSRegexReplacementSyntaxOgreKit];
        TSRegexSearch *byHand = [[TSRegexSearch alloc] initWithString:@"xx hello yy" pattern:Pattern(@"hello", R)
                                                        selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 11)]] inSelection:NO error:NULL];
        Check([[between replacementOfSelectedMatchWithTemplate:dash] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(2, 1) string:@"< >"]]
              && [[byHand replacementOfSelectedMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"<\\->" pattern:byHand.pattern syntax:TSRegexReplacementSyntaxOgreKit]]
                  isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 5) string:@"<xx >"]],
              @"\\- of Replace is the text since the match before, or since the start of a selection made by hand");
        // A match that a search selected, among the matches of the whole text: its groups there, also at the end of the
        // text and with \G found through a combining mark (U+0301 right after it in the pattern).
        TSRegexFindReplacement *(^atIndex)(NSString *, NSString *, NSRange, NSString *) = ^TSRegexFindReplacement *(NSString *text, NSString *find, NSRange match, NSString *template) {
            TSRegexSearch *search = [[TSRegexSearch alloc] initWithString:text pattern:Pattern(find, R) selectedRanges:@[[NSValue valueWithRange:match]] inSelection:NO error:NULL];
            NSArray<NSValue *> *all = [search findAllWithCancellation:nil];
            NSUInteger index = [all indexOfObject:[NSValue valueWithRange:match]];
            return index == NSNotFound ? nil : [search replacementOfSelectedMatchWithTemplate:icu(search, template)];
        };
        Check([atIndex(@" a-b", @"\\G(a-|b)|[ab]", NSMakeRange(3, 1), @"<$1>") isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 1) string:@"<>"]]
              && [atIndex(@"e\u0301a", @"e|(?<=\\G\u0301)(a)|a", NSMakeRange(2, 1), @"<$1>") isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(2, 1) string:@"<a>"]]
              && [atIndex(@"abc", @"(?<=(c))\\b|(?<=(.))\\B", NSMakeRange(3, 0), @"<$1:$2>") isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 0) string:@"<c:>"]]
              && [atIndex(@"a\n", @"\\b|\\B", NSMakeRange(2, 0), @"X") isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(2, 0) string:@"X"]],
              @"a match of the whole text is replaced with the groups it has there");
        // ICU gives the empty match at the end of the text other groups when its search starts later than the start of
        // the text: that match is taken as the search of the whole text has it.
        TSRegexFindReplacement *(^atEnd)(NSString *, NSString *, TSRegexFindOptions) = ^TSRegexFindReplacement *(NSString *text, NSString *find, TSRegexFindOptions options) {
            TSRegexSearch *search = [[TSRegexSearch alloc] initWithString:text pattern:Pattern(find, options)
                                                           selectedRanges:@[[NSValue valueWithRange:NSMakeRange(text.length, 0)]] inSelection:NO error:NULL];
            NSArray<NSValue *> *all = [search findAllWithCancellation:nil];
            return NSEqualRanges(all.lastObject.rangeValue, NSMakeRange(text.length, 0)) ? [search replacementOfSelectedMatchWithTemplate:icu(search, @"<$1:$2>")] : nil;
        };
        Check([atEnd(@"a", @"\\b(?<=(a))|(?<=(a))", R).string isEqualToString:@"<a:>"]
              && [atEnd(@"a ", @"^|\\b(?<=(.))|(?<=(.))", R | TSRegexFindAnchorsMatchLines).string isEqualToString:@"<: >"],
              [NSString stringWithFormat:@"the empty match at the end of the text has the groups of the whole text (%@, %@)",
               atEnd(@"a", @"\\b(?<=(a))|(?<=(a))", R).string, atEnd(@"a ", @"^|\\b(?<=(.))|(?<=(.))", R | TSRegexFindAnchorsMatchLines).string]);
        // ICU gives a match other groups when its search starts at the match (\b read otherwise at the start of a
        // search): a match that a search selected keeps the groups the search of the whole text found.
        TSRegexFindReplacement *(^selectedIn)(NSString *, NSString *, NSRange) = ^TSRegexFindReplacement *(NSString *text, NSString *find, NSRange match) {
            TSRegexSearch *search = [[TSRegexSearch alloc] initWithString:text pattern:Pattern(find, R | TSRegexFindAnchorsMatchLines)
                                                           selectedRanges:@[[NSValue valueWithRange:match]] inSelection:NO error:NULL];
            return [search replacementOfSelectedMatchWithTemplate:icu(search, @"<$1:$2>")];
        };
        TSRegexFindReplacement *atTheEnd = selectedIn(@"aba", @"(\\X)\\b|(\\X)", NSMakeRange(2, 1));
        TSRegexFindReplacement *inTheMiddle = selectedIn(@"xa!", @"(?=(.)(?=\\X\\b)).|(.)", NSMakeRange(1, 1));
        Check([atTheEnd.string isEqualToString:@"<a:>"] && [inTheMiddle.string isEqualToString:@"<:a>"],
              [NSString stringWithFormat:@"a match keeps the groups of the search of the whole text (%@, %@)", atTheEnd.string, inTheMiddle.string]);
        // A row of Find All gives its groups as it was listed: no search.
        {
            TSRegexSearch *listed = [[TSRegexSearch alloc] initWithString:@"a b" pattern:Pattern(@"\\G(b)|(b)", R)
                                                           selectedRanges:@[[NSValue valueWithRange:NSMakeRange(2, 1)]] inSelection:NO error:NULL];
            NSArray<NSValue *> *row = @[[NSValue valueWithRange:NSMakeRange(2, 1)], [NSValue valueWithRange:NSMakeRange(2, 1)], [NSValue valueWithRange:NSMakeRange(NSNotFound, 0)]];
            TSRegexFindReplacement *fromRow = [listed replacementOfMatchWithRanges:row previousMatchEnd:2 withTemplate:icu(listed, @"<$1:$2>")];
            TSRegexSearch *named = [[TSRegexSearch alloc] initWithString:@"a b" pattern:Pattern(@"(?<x>b)", R)
                                                          selectedRanges:@[[NSValue valueWithRange:NSMakeRange(2, 1)]] inSelection:NO error:NULL];
            TSRegexFindReplacement *byName = [named replacementOfMatchWithRanges:@[[NSValue valueWithRange:NSMakeRange(2, 1)], [NSValue valueWithRange:NSMakeRange(2, 1)]]
                                                                previousMatchEnd:0 withTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"<\\g<x>>" pattern:named.pattern syntax:TSRegexReplacementSyntaxOgreKit]];
            TSRegexSearch *plain = [[TSRegexSearch alloc] initWithString:@"a b" pattern:Pattern(@"b", R)
                                                          selectedRanges:@[[NSValue valueWithRange:NSMakeRange(2, 1)]] inSelection:NO error:NULL];
            TSRegexFindReplacement *dashed = [plain replacementOfMatchWithRanges:@[[NSValue valueWithRange:NSMakeRange(2, 1)]] previousMatchEnd:1
                                                                    withTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"<\\->" pattern:plain.pattern syntax:TSRegexReplacementSyntaxOgreKit]];
            Check([fromRow isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(2, 1) string:@"<b:>"]]
                  && [byName.string isEqualToString:@"<b>"] && [dashed.string isEqualToString:@"< >"],
                  [NSString stringWithFormat:@"a match with its groups given is replaced with them (%@, %@, %@)", fromRow.string, byName.string, dashed.string]);
        }
        // A selection made by hand: the first match inside it, as a search of it reads it; nothing for a caret.
        TSRegexSearch *handG = [[TSRegexSearch alloc] initWithString:@" a-b" pattern:Pattern(@"\\G(a-|b)|[ab]", R)
                                                       selectedRanges:@[[NSValue valueWithRange:NSMakeRange(3, 1)]] inSelection:NO error:NULL];
        Check([[handG replacementInSelectionWithTemplate:icu(handG, @"<$1>")] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 1) string:@"<b>"]]
              && [digits(NSMakeRange(3, 0)) replacementInSelectionWithTemplate:icu(digits(NSMakeRange(3, 0)), @"|")] == nil
              && [[digits(NSMakeRange(1, 2)) replacementInSelectionWithTemplate:icu(digits(NSMakeRange(1, 2)), @"|")] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(1, 2) string:@"|"]],
              @"a selection made by hand: the first match inside it, none for a caret");
        TSRegexSearch *wide = [[TSRegexSearch alloc] initWithString:@"xx hello yy" pattern:Pattern(@"h(e)llo", R)
                                                      selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 11)]] inSelection:NO error:NULL];
        Check([[wide replacementOfSelectedMatchWithTemplate:icu(wide, @"j$1llo")] isEqual:[[TSRegexFindReplacement alloc] initWithRange:NSMakeRange(3, 5) string:@"jello"]],
              @"characters selected by hand: the first match inside them");
        TSRegexReplaceAllResult *unchanged = [none replaceEveryMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"x" pattern:none.pattern syntax:TSRegexReplacementSyntaxICU] cancellation:nil];
        Check(unchanged.replacements.count == 0 && unchanged.numberOfMatches == 0 && unchanged.selectedRanges == nil, @"nothing to replace leaves the text alone");
        // "alpha beta alpha" -> "X beta X". A caret just after the first match, at the start of the second, and inside it.
        TSRegexSearch *shorter = [[TSRegexSearch alloc] initWithString:@"alpha beta alpha" pattern:Pattern(@"alpha", R)
                                                            selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:NO error:NULL];
        TSRegexReplaceAllResult *shortened = [shorter replaceEveryMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"X" pattern:shorter.pattern syntax:TSRegexReplacementSyntaxICU] cancellation:nil];
        Check([shortened locationByFollowingEdits:5] == 1 && [shortened locationByFollowingEdits:6] == 2, @"a caret after a shorter match keeps its place");
        Check([shortened locationByFollowingEdits:11] == 7, @"a caret at the start of a match stays at its start");
        Check([shortened locationByFollowingEdits:13] == 8 && [shortened locationByFollowingEdits:0] == 0, @"a caret inside a match goes to the end of its replacement");
        TSRegexSearch *same = [[TSRegexSearch alloc] initWithString:@"alpha beta" pattern:Pattern(@"alpha", R)
                                                         selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:NO error:NULL];
        TSRegexReplaceAllResult *unmoved = [same replaceEveryMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"AAAAA" pattern:same.pattern syntax:TSRegexReplacementSyntaxICU] cancellation:nil];
        Check(unmoved.matchEdits.length == 0 && [unmoved locationByFollowingEdits:6] == 6, @"a match that keeps its length leaves a caret where it was");

        // Groups for Find All and cancellation.
        TSRegexSearch *groups = [[TSRegexSearch alloc] initWithString:@"ab b" pattern:Pattern(@"(a)?(b)", R)
                                                           selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:NO error:NULL];
        NSMutableArray *seen = [NSMutableArray array];
        [groups enumerateMatchesWithCancellation:nil usingBlock:^(NSArray<NSValue *> *ranges, BOOL *stop) { [seen addObject:ranges]; }];
        Check(seen.count == 2 && [seen[1][1] rangeValue].location == NSNotFound && NSEqualRanges([seen[1][2] rangeValue], NSMakeRange(3, 1)), @"groups that did not take part are reported as not found");
        NSString *long_ = [@"" stringByPaddingToLength:200000 withString:@"ab" startingAtIndex:0];
        TSRegexSearch *cancel = [[TSRegexSearch alloc] initWithString:long_ pattern:Pattern(@"b", R) selectedRanges:@[[NSValue valueWithRange:NSMakeRange(0, 0)]] inSelection:NO error:NULL];
        __block NSUInteger polls = 0;
        Check([cancel findAllWithCancellation:^BOOL { return ++polls > 10; }] == nil, @"cancelling a search returns nothing");
        Check([cancel replaceEveryMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"" pattern:cancel.pattern syntax:TSRegexReplacementSyntaxICU] cancellation:^BOOL { return YES; }] == nil, @"cancelling replace all returns nothing");

        // The progress of replace all: the fraction of the scope searched and the matches so far, after every 256
        // matches and at the end of each scope range, last with 1; it never goes back and does not change the result.
        NSArray<NSValue *> *whole0 = @[[NSValue valueWithRange:NSMakeRange(0, 0)]];
        NSString *progressText = [@"" stringByPaddingToLength:20000 withString:@"ab " startingAtIndex:0];
        NSArray<NSValue *> *twoScopes = @[[NSValue valueWithRange:NSMakeRange(12000, 6000)], [NSValue valueWithRange:NSMakeRange(0, 9000)]];
        TSRegexSearch *progressFind = [[TSRegexSearch alloc] initWithString:progressText pattern:Pattern(@"b", R) selectedRanges:twoScopes inSelection:YES error:NULL];
        TSRegexReplacementTemplate *progressTemplate = [[TSRegexReplacementTemplate alloc] initWithString:@"cc" pattern:progressFind.pattern syntax:TSRegexReplacementSyntaxICU];
        NSMutableArray<NSArray<NSNumber *> *> *reports = [NSMutableArray array];
        TSRegexReplaceAllResult *withProgress = [progressFind replaceEveryMatchWithTemplate:progressTemplate cancellation:^BOOL { return NO; }
                                                                             progress:^(double fraction, NSUInteger matches) { [reports addObject:@[@(fraction), @(matches)]]; }];
        TSRegexReplaceAllResult *withoutProgress = [progressFind replaceEveryMatchWithTemplate:progressTemplate cancellation:nil];
        BOOL rising = YES;
        for (NSUInteger i = 1; i < reports.count; i++)
            rising = rising && [reports[i][0] doubleValue] >= [reports[i - 1][0] doubleValue] && [reports[i][1] unsignedIntegerValue] >= [reports[i - 1][1] unsignedIntegerValue];
        Check(withProgress.numberOfMatches == 5000 && [withProgress.replacements isEqual:withoutProgress.replacements]
              && [withProgress.selectedRanges isEqual:withoutProgress.selectedRanges], @"progress does not change replace all");
        // The 256th b is at 766; the first scope range has 3000 of them in 9000 characters, of 15000 in all.
        Check(rising && reports.count == 5000 / 256 + 2 && [reports.firstObject isEqual:@[@(767.0 / 15000), @256]]
              && [reports containsObject:@[@(9000.0 / 15000), @3000]] && [reports.lastObject isEqual:@[@1.0, @5000]],
              [@"replace all reports its progress: " stringByAppendingString:reports.description]);
        NSMutableArray<NSArray<NSNumber *> *> *emptyReports = [NSMutableArray array];
        [[[TSRegexSearch alloc] initWithString:@"" pattern:Pattern(@"b", R) selectedRanges:whole0 inSelection:NO error:NULL]
            replaceEveryMatchWithTemplate:progressTemplate cancellation:nil progress:^(double fraction, NSUInteger matches) { [emptyReports addObject:@[@(fraction), @(matches)]]; }];
        Check([emptyReports isEqual:@[@[@1.0, @0]]], @"replace all in an empty text reports 1");
        __block BOOL cancelSeen = NO, reportedAfterCancel = NO;
        __block NSUInteger cancelPolls = 0;
        [progressFind replaceEveryMatchWithTemplate:progressTemplate cancellation:^BOOL { cancelPolls++; return NO; }];
        NSUInteger allPolls = cancelPolls;
        for (NSUInteger after = 0; after < allPolls; after += 7) {
            cancelSeen = NO;
            cancelPolls = 0;
            TSRegexReplaceAllResult *cancelled = [progressFind replaceEveryMatchWithTemplate:progressTemplate cancellation:^BOOL { return cancelSeen = cancelSeen || ++cancelPolls > after; }
                                                                             progress:^(double fraction, NSUInteger matches) { reportedAfterCancel = reportedAfterCancel || cancelSeen; }];
            Check(!cancelled && cancelSeen, @"replace all can be cancelled while it reports its progress");
        }
        Check(!reportedAfterCancel, @"nothing is reported once replace all is cancelled");
        // A YES is kept, even when the question later says NO.
        for (NSNumber *kind in @[@(T), @(R)]) {
            TSRegexSearch *once = [[TSRegexSearch alloc] initWithString:progressText pattern:Pattern(@"b", kind.unsignedIntegerValue) selectedRanges:twoScopes inSelection:YES error:NULL];
            TSRegexReplacementTemplate *onceTemplate = [[TSRegexReplacementTemplate alloc] initWithString:@"cc" pattern:once.pattern syntax:TSRegexReplacementSyntaxICU];
            __block NSUInteger replacePolls = 0, findPolls = 0;
            [once replaceEveryMatchWithTemplate:onceTemplate cancellation:^BOOL { replacePolls++; return NO; }];
            [once findAllWithCancellation:^BOOL { findPolls++; return NO; }];
            BOOL allNil = YES, quiet = YES;
            for (NSUInteger yes = 1; yes <= MAX(replacePolls, findPolls); yes++) {
                __block NSUInteger polls = 0;
                __block BOOL said = NO, reportedAfter = NO;
                BOOL (^onlyOnce)(void) = ^BOOL { if (++polls != yes) return NO; said = YES; return YES; };
                if (yes <= replacePolls) {
                    allNil = allNil && ![once replaceEveryMatchWithTemplate:onceTemplate cancellation:onlyOnce progress:^(double fraction, NSUInteger matches) { reportedAfter = reportedAfter || said; }];
                    quiet = quiet && !reportedAfter;
                    polls = 0;
                    allNil = allNil && ![once replaceEveryMatchWithTemplate:onceTemplate cancellation:onlyOnce];
                }
                polls = 0;
                if (yes <= findPolls)
                    allNil = allNil && ![once findAllWithCancellation:onlyOnce];
            }
            Check(replacePolls > 2 && findPolls > 2 && allNil && quiet, [@"a single YES cancels replace all and find all, kind " stringByAppendingString:kind.stringValue]);
        }
        // Many short selected ranges, as Select All leaves them: each is too short for the pattern to ask in, and the
        // search still stops at once.
        NSString *pairs = [@"" stringByPaddingToLength:10000 withString:@"a " startingAtIndex:0];
        NSMutableArray<NSValue *> *letters = [NSMutableArray array];
        for (NSUInteger i = 0; i < 5000; i++)
            [letters addObject:[NSValue valueWithRange:NSMakeRange(2 * i, 1)]];
        for (NSNumber *kind in @[@(T), @(R)]) {
            TSRegexSearch *selected = [[TSRegexSearch alloc] initWithString:pairs pattern:Pattern(@"a", kind.unsignedIntegerValue) selectedRanges:letters inSelection:YES error:NULL];
            __block NSUInteger asked = 0;
            NSArray *listed = [selected findAllWithCancellation:^BOOL { asked++; return YES; }];
            Check(listed == nil && asked == 1, [NSString stringWithFormat:@"find all in 5000 short ranges, cancelled from the start, kind %@: %@ after %lu questions",
                                                kind, listed ? @"a list" : @"nothing", (unsigned long)asked]);
            __block BOOL wanted = NO;
            __block NSUInteger told = 0;
            TSRegexReplacementTemplate *toB = [[TSRegexReplacementTemplate alloc] initWithString:@"b" pattern:selected.pattern syntax:TSRegexReplacementSyntaxICU];
            TSRegexReplaceAllResult *stopped = [selected replaceEveryMatchWithTemplate:toB cancellation:^BOOL { return wanted; }
                                                                              progress:^(double fraction, NSUInteger matches) { told++; wanted = YES; }];
            Check(stopped == nil && told == 1, [NSString stringWithFormat:@"replace all in 5000 short ranges, cancelled at the first report, kind %@: %@ after %lu reports",
                                                 kind, stopped ? @"a result" : @"nothing", (unsigned long)told]);
        }
        // Without memory for the new text, Replace All and a multiple replacement give nothing back but the reason.
        {
            void *_Nullable (*usual)(size_t) = TSRegexEditListAllocate;
            TSRegexEditListAllocate = NoMemory;
            TSRegexSearch *plain = [[TSRegexSearch alloc] initWithString:@"before a after" pattern:Pattern(@"a", T) selectedRanges:whole0 inSelection:NO error:NULL];
            NSError *error = nil;
            TSRegexReplaceAllResult *none = [plain replaceEveryMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"b" pattern:plain.pattern syntax:TSRegexReplacementSyntaxICU]
                                                                    cancellation:nil progress:nil error:&error];
            Check(none == nil && [error.domain isEqualToString:NSPOSIXErrorDomain] && error.code == ENOMEM, @"Replace All without memory gives the reason, no result");
            TSRegexMultipleReplace *one = [[TSRegexMultipleReplace alloc] initWithRules:@[[[TSRegexReplacementRule alloc] initWithFindString:@"a" replaceString:@"b" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil]]
                                                                         textualOptions:T regularExpressionOptions:R replacementSyntax:TSRegexReplacementSyntaxICU];
            error = nil;
            TSRegexMultipleReplaceResult *nothing = [one applyToString:@"before a after" selectedRanges:whole0 inSelection:NO lineEnding:nil cancellation:nil progress:nil error:&error];
            Check(nothing == nil && error.code == ENOMEM, @"a multiple replacement without memory gives the reason, no result");
            TSRegexSearch *everything = [[TSRegexSearch alloc] initWithString:@"before a after" pattern:Pattern(@"[\\s\\S]+", R) selectedRanges:whole0 inSelection:NO error:NULL];
            TSRegexReplaceAllResult *emptied = [everything replaceEveryMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"" pattern:everything.pattern syntax:TSRegexReplacementSyntaxICU]
                                                                            cancellation:nil progress:nil error:NULL];
            Check(emptied.replacements.count == 1 && emptied.replacements.firstObject.string.length == 0, @"emptying the text needs no new memory");
            TSRegexEditListAllocate = usual;
        }
        // A rule that puts back the very characters it found hands the next rule the text itself, not a copy.
        {
            NSString *long_text = [[@"" stringByPaddingToLength:100000 withString:@"a " startingAtIndex:0] stringByAppendingString:@" TeX00 TeX01"];
            NSMutableArray<TSRegexReplacementRule *> *same = [NSMutableArray array];
            for (int i = 0; i < 2; i++)
                [same addObject:[[TSRegexReplacementRule alloc] initWithFindString:[NSString stringWithFormat:@"tex%02d", i] replaceString:[NSString stringWithFormat:@"TeX%02d", i]
                                                              usesRegularExpression:NO ignoresCase:YES enabled:YES note:nil]];
            TSRegexMultipleReplace *canonical = [[TSRegexMultipleReplace alloc] initWithRules:same textualOptions:T regularExpressionOptions:R replacementSyntax:TSRegexReplacementSyntaxICU];
            NSArray<NSValue *> *tail = @[[NSValue valueWithRange:NSMakeRange(100000, 12)]];
            TSRegexMultipleReplaceResult *kept = [canonical applyToString:long_text selectedRanges:tail inSelection:YES lineEnding:nil cancellation:nil];
            Check(kept.string == long_text && kept.totalCount == 2 && [kept.selectedRanges isEqualToArray:tail],
                  @"rules that change no character leave the text itself, and still count their matches");
            TSRegexReplacementRule *composed = [[TSRegexReplacementRule alloc] initWithFindString:@"e\u0301" replaceString:@"\u00E9" usesRegularExpression:YES ignoresCase:NO enabled:YES note:nil];
            TSRegexMultipleReplace *nfc = [[TSRegexMultipleReplace alloc] initWithRules:@[composed] textualOptions:T regularExpressionOptions:R | TSRegexFindUnescapesReplacement replacementSyntax:TSRegexReplacementSyntaxICU];
            TSRegexMultipleReplaceResult *changed = [nfc applyToString:@"cafe\u0301" selectedRanges:whole0 inSelection:NO lineEnding:nil cancellation:nil];
            Check([changed.string isEqualToString:@"caf\u00E9"] && changed.string.length == 4, @"a rule that composes characters changes the text, though it reads the same");
        }
        // Replacements that make up for each other: two line feeds become one, and the end of the text gains one. The
        // selection reads as before, so the text itself is handed on, with no memory taken for a copy.
        {
            NSString *lines = [[@"" stringByPaddingToLength:100000 withString:@"ab" startingAtIndex:0] stringByAppendingString:@"\n\n"];
            NSArray<NSValue *> *tail = @[[NSValue valueWithRange:NSMakeRange(100000, 2)]];
            TSRegexReplacementRule *squeeze = [[TSRegexReplacementRule alloc] initWithFindString:@"\\n+|\\z" replaceString:@"\n" usesRegularExpression:YES ignoresCase:NO enabled:YES note:nil];
            TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithRules:@[squeeze] textualOptions:T regularExpressionOptions:R replacementSyntax:TSRegexReplacementSyntaxICU];
            void *_Nullable (*usual)(size_t) = TSRegexEditListAllocate;
            TSRegexEditListAllocate = CountedMemory;
            allocations = 0;
            TSRegexMultipleReplaceResult *evened = [set applyToString:lines selectedRanges:tail inSelection:YES lineEnding:nil cancellation:nil];
            Check(evened.string == lines && evened.totalCount == 2 && [evened.selectedRanges isEqualToArray:tail] && allocations == 0,
                  [NSString stringWithFormat:@"replacements that make up for each other hand on the text itself (%lu matches, %lu allocations)",
                                             (unsigned long)evened.totalCount, (unsigned long)allocations]);
            TSRegexSearch *inTail = [[TSRegexSearch alloc] initWithString:lines pattern:Pattern(@"\\n+|\\z", R) selectedRanges:tail inSelection:YES error:NULL];
            TSRegexReplaceAllResult *nothing = [inTail replaceEveryMatchWithTemplate:[[TSRegexReplacementTemplate alloc] initWithString:@"\n" pattern:inTail.pattern syntax:TSRegexReplacementSyntaxICU]
                                                                        cancellation:nil progress:nil error:NULL];
            Check(nothing.numberOfMatches == 2 && nothing.replacements.count == 0 && allocations == 0, @"so does Replace All: no range to change, no memory");
            TSRegexEditListAllocate = usual;
        }
        // Cancel pressed when the bar is full: no memory is taken for a new text, and nothing comes back.
        {
            void *_Nullable (*usual)(size_t) = TSRegexEditListAllocate;
            void (*usualFree)(void *) = TSRegexEditListFree;
            TSRegexEditListAllocate = CountedMemory;
            TSRegexEditListFree = CountedGiveBack;
            NSString *as = [@"" stringByPaddingToLength:200000 withString:@"a " startingAtIndex:0];
            TSRegexSearch *search = [[TSRegexSearch alloc] initWithString:as pattern:Pattern(@"a", T) selectedRanges:whole0 inSelection:NO error:NULL];
            TSRegexReplacementTemplate *toBB = [[TSRegexReplacementTemplate alloc] initWithString:@"bb" pattern:search.pattern syntax:TSRegexReplacementSyntaxICU];
            __block BOOL full = NO;
            allocations = 0;
            TSRegexReplaceAllResult *cancelled = [search replaceEveryMatchWithTemplate:toBB cancellation:^BOOL { return full; }
                                                                              progress:^(double fraction, NSUInteger matches) { full = full || fraction >= 1.0; } error:NULL];
            Check(full && cancelled == nil && allocations == 0, [NSString stringWithFormat:@"Replace All cancelled at the full bar takes no memory (%lu allocations)", (unsigned long)allocations]);
            TSRegexReplacementRule *rule = [[TSRegexReplacementRule alloc] initWithFindString:@"a" replaceString:@"bb" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil];
            TSRegexReplacementRule *widen = [[TSRegexReplacementRule alloc] initWithFindString:@"b" replaceString:@"cc" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil];
            TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithRules:@[rule, widen] textualOptions:T regularExpressionOptions:R replacementSyntax:TSRegexReplacementSyntaxICU];
            __block NSUInteger takenBefore = NSNotFound;
            full = NO;
            allocations = 0;
            TSRegexMultipleReplaceResult *none = [set applyToString:as selectedRanges:whole0 inSelection:NO lineEnding:nil cancellation:^BOOL { return full; }
                                                           progress:^(NSUInteger ruleIndex, NSUInteger ruleCount, double fraction) {
                if (!full && ruleIndex + 1 == ruleCount && fraction >= 1.0) {
                    full = YES;
                    takenBefore = allocations;
                }
            } error:NULL];
            Check(full && none == nil && takenBefore == 1 && allocations == takenBefore, [NSString stringWithFormat:@"a multiple replacement cancelled at the full bar of its last rule takes no more memory (%lu, then %lu)",
                                                                                                  (unsigned long)takenBefore, (unsigned long)allocations]);
            // A last rule that empties the text needs no memory at all, and still gives nothing back when Cancel comes
            // after the full bar was asked about.
            TSRegexReplacementRule *empty = [[TSRegexReplacementRule alloc] initWithFindString:@"[\\s\\S]+" replaceString:@"" usesRegularExpression:YES ignoresCase:NO enabled:YES note:nil];
            TSRegexMultipleReplace *emptying = [[TSRegexMultipleReplace alloc] initWithRules:@[empty] textualOptions:T regularExpressionOptions:R replacementSyntax:TSRegexReplacementSyntaxICU];
            full = NO;
            __block NSUInteger emptyingAsks = 0;
            TSRegexMultipleReplaceResult *notEmptied = [emptying applyToString:@"a b" selectedRanges:whole0 inSelection:NO lineEnding:nil cancellation:^BOOL { return full && ++emptyingAsks >= 2; }
                                                                    progress:^(NSUInteger ruleIndex, NSUInteger ruleCount, double fraction) { full = full || fraction >= 1.0; } error:NULL];
            Check(full && notEmptied == nil && emptyingAsks == 2, @"a multiple replacement cancelled after the full bar of its last rule gives nothing back");
            // Cancelled just after the full bar was asked about: still before the memory is taken.
            __block NSUInteger asksAfterFull = 0;
            full = NO;
            allocations = 0;
            TSRegexSearch *few = [[TSRegexSearch alloc] initWithString:@"a a a" pattern:Pattern(@"a", T) selectedRanges:whole0 inSelection:NO error:NULL];
            TSRegexReplaceAllResult *late = [few replaceEveryMatchWithTemplate:toBB cancellation:^BOOL { return full && ++asksAfterFull >= 2; }
                                                                       progress:^(double fraction, NSUInteger matches) { full = full || fraction >= 1.0; } error:NULL];
            Check(late == nil && asksAfterFull == 2 && allocations == 0, [NSString stringWithFormat:@"cancelled after the full bar, still before the memory is taken (%lu allocations)", (unsigned long)allocations]);
            // Cancelled while the new text is being written: the memory is given back unfinished.
            full = NO;
            allocations = 0;
            givenBack = 0;
            TSRegexReplaceAllResult *unfinished = [search replaceEveryMatchWithTemplate:toBB cancellation:^BOOL { return allocations > 0; } progress:nil error:NULL];
            Check(unfinished == nil && allocations == 1 && givenBack == 1, [NSString stringWithFormat:@"Replace All cancelled while writing gives the memory back (%lu taken, %lu given back)",
                                                                                                    (unsigned long)allocations, (unsigned long)givenBack]);
            // Comparing a long text with what the edits make of it, after the full bar. One edit at the very end: the
            // kept text before it is in its place and is not read, so the question comes only a few times. Two edits
            // that make up for each other, the text between them one place off: it is compared stretch by stretch, the
            // question asked between the stretches, and Cancel stops it there.
            const NSUInteger longLength = 2000000;
            NSString *endsInX = [[@"" stringByPaddingToLength:longLength withString:@"ordinary line.\n" startingAtIndex:0] stringByAppendingString:@"X"];
            NSString *cs = [[@"" stringByPaddingToLength:longLength withString:@"c" startingAtIndex:0] stringByAppendingString:@"y"];
            TSRegexSearch *atEnd = [[TSRegexSearch alloc] initWithString:endsInX pattern:Pattern(@"X", T) selectedRanges:whole0 inSelection:NO error:NULL];
            TSRegexReplacementTemplate *toY = [[TSRegexReplacementTemplate alloc] initWithString:@"Y" pattern:atEnd.pattern syntax:TSRegexReplacementSyntaxICU];
            TSRegexSearch *shifted = [[TSRegexSearch alloc] initWithString:cs pattern:Pattern(@"\\A(c)|(c)(y)\\z", R) selectedRanges:whole0 inSelection:NO error:NULL];
            TSRegexReplacementTemplate *evenOut = [[TSRegexReplacementTemplate alloc] initWithString:@"$2$2$3" pattern:shifted.pattern syntax:TSRegexReplacementSyntaxICU];
            __block NSUInteger asks = 0;
            full = NO;
            TSRegexReplaceAllResult *y = [atEnd replaceEveryMatchWithTemplate:toY cancellation:^BOOL { if (full) asks++; return NO; }
                                                                     progress:^(double fraction, NSUInteger matches) { full = full || fraction >= 1.0; } error:NULL];
            Check(y.replacements.count == 1 && asks < 8, [NSString stringWithFormat:@"one edit at the end of a long text: the text before it is not read (%lu questions)", (unsigned long)asks]);
            asks = 0;
            full = NO;
            TSRegexReplaceAllResult *even = [shifted replaceEveryMatchWithTemplate:evenOut cancellation:^BOOL { if (full) asks++; return NO; }
                                                                          progress:^(double fraction, NSUInteger matches) { full = full || fraction >= 1.0; } error:NULL];
            Check(even.numberOfMatches == 2 && even.replacements.count == 0 && asks >= longLength / 65536 / 2,
                  [NSString stringWithFormat:@"two edits that make up for each other: the text between them is compared with questions between stretches (%lu matches, %lu changes, %lu questions)",
                                             (unsigned long)even.numberOfMatches, (unsigned long)even.replacements.count, (unsigned long)asks]);
            for (TSRegexSearch *search in @[atEnd, shifted]) {
                TSRegexReplacementTemplate *template = search == atEnd ? toY : evenOut;
                // At the end there is little to compare: Cancel comes at the next question, before the memory is taken.
                NSUInteger cancelAt = search == atEnd ? 2 : 5;
                asks = 0;
                full = NO;
                allocations = 0;
                TSRegexReplaceAllResult *stopped = [search replaceEveryMatchWithTemplate:template cancellation:^BOOL { return full && ++asks >= cancelAt; }
                                                                                progress:^(double fraction, NSUInteger matches) { full = full || fraction >= 1.0; } error:NULL];
                Check(stopped == nil && asks == cancelAt && allocations == 0, [NSString stringWithFormat:@"Replace All cancelled while comparing %@ gives nothing back (%lu questions, %lu allocations)",
                                                                                                  search == atEnd ? @"one edit at the end" : @"two edits that make up for each other", (unsigned long)asks, (unsigned long)allocations]);
            }
            // Many matches, each shorter than the stretch between questions, that give back their own characters: the units
            // compared are counted across the matches, so the question still comes now and then, and Cancel stops the
            // comparison before the whole text is compared.
            NSMutableString *lines = [NSMutableString string];
            NSString *line = [[@"" stringByPaddingToLength:60000 withString:@"a" startingAtIndex:0] stringByAppendingString:@"\n"];
            for (int i = 0; i < 64; i++)
                [lines appendString:line];
            TSRegexSearch *runs = [[TSRegexSearch alloc] initWithString:lines pattern:Pattern(@"a+", R) selectedRanges:whole0 inSelection:NO error:NULL];
            TSRegexReplacementTemplate *same = [[TSRegexReplacementTemplate alloc] initWithString:@"$0" pattern:runs.pattern syntax:TSRegexReplacementSyntaxICU];
            asks = 0;
            full = NO;
            TSRegexReplaceAllResult *sameRuns = [runs replaceEveryMatchWithTemplate:same cancellation:^BOOL { if (full) asks++; return NO; }
                                                                           progress:^(double fraction, NSUInteger matches) { full = full || fraction >= 1.0; } error:NULL];
            Check(sameRuns.numberOfMatches == 64 && sameRuns.replacements.count == 0 && asks >= 64 * 60000 / 65536 - 2,
                  [NSString stringWithFormat:@"64 matches of 60,000 characters each are compared with questions between stretches (%lu questions)", (unsigned long)asks]);
            asks = 0;
            full = NO;
            TSRegexReplaceAllResult *runsStopped = [runs replaceEveryMatchWithTemplate:same cancellation:^BOOL { return full && ++asks >= 5; }
                                                                              progress:^(double fraction, NSUInteger matches) { full = full || fraction >= 1.0; } error:NULL];
            Check(runsStopped == nil && asks == 5, [NSString stringWithFormat:@"Replace All cancelled while comparing many shorter matches gives nothing back (%lu questions)", (unsigned long)asks]);
            TSRegexReplacementRule *sameRule = [[TSRegexReplacementRule alloc] initWithFindString:@"a+" replaceString:@"$0" usesRegularExpression:YES ignoresCase:NO enabled:YES note:nil];
            TSRegexMultipleReplace *sameSet = [[TSRegexMultipleReplace alloc] initWithRules:@[sameRule] textualOptions:T regularExpressionOptions:R replacementSyntax:TSRegexReplacementSyntaxICU];
            asks = 0;
            full = NO;
            TSRegexMultipleReplaceResult *sameStopped = [sameSet applyToString:lines selectedRanges:whole0 inSelection:NO lineEnding:nil cancellation:^BOOL { return full && ++asks >= 5; }
                                                                      progress:^(NSUInteger ruleIndex, NSUInteger ruleCount, double fraction) { full = full || fraction >= 1.0; } error:NULL];
            Check(sameStopped == nil && asks == 5, [NSString stringWithFormat:@"a multiple replacement cancelled while comparing many shorter matches gives nothing back (%lu questions)", (unsigned long)asks]);
            TSRegexReplacementRule *evenRule = [[TSRegexReplacementRule alloc] initWithFindString:@"\\A(c)|(c)(y)\\z" replaceString:@"$2$2$3" usesRegularExpression:YES ignoresCase:NO enabled:YES note:nil];
            TSRegexMultipleReplace *evenSet = [[TSRegexMultipleReplace alloc] initWithRules:@[evenRule] textualOptions:T regularExpressionOptions:R replacementSyntax:TSRegexReplacementSyntaxICU];
            asks = 0;
            full = NO;
            TSRegexMultipleReplaceResult *evenStopped = [evenSet applyToString:cs selectedRanges:whole0 inSelection:NO lineEnding:nil cancellation:^BOOL { return full && ++asks >= 5; }
                                                                      progress:^(NSUInteger ruleIndex, NSUInteger ruleCount, double fraction) { full = full || fraction >= 1.0; } error:NULL];
            Check(evenStopped == nil && asks == 5, @"a multiple replacement cancelled while comparing gives nothing back");
            TSRegexMultipleReplaceResult *evenDone = [evenSet applyToString:cs selectedRanges:whole0 inSelection:NO lineEnding:nil cancellation:nil];
            Check(evenDone.string == cs && evenDone.totalCount == 2, @"and, not cancelled, hands on the text itself");
            TSRegexEditListAllocate = usual;
            TSRegexEditListFree = usualFree;
        }
        // A long stretch without a match is asked about now and then, not at every character.
        {
            TSRegexSearch *nothing = [[TSRegexSearch alloc] initWithString:[@"" stringByPaddingToLength:1000000 withString:@"a" startingAtIndex:0]
                                                                   pattern:Pattern(@"[A-Z]+", R) selectedRanges:whole0 inSelection:NO error:NULL];
            __block NSUInteger asked = 0;
            NSArray *none = [nothing findAllWithCancellation:^BOOL { asked++; return NO; }];
            Check(none.count == 0 && asked > 1 && asked < 20000, [NSString stringWithFormat:@"a million characters without a match asked %lu times", (unsigned long)asked]);
        }
        // Reporting costs next to nothing.
        TSRegexSearch *manyMatches = [[TSRegexSearch alloc] initWithString:[@"" stringByPaddingToLength:600000 withString:@"ab " startingAtIndex:0]
                                                                       pattern:Pattern(@"b", R) selectedRanges:whole0 inSelection:NO error:NULL];
        __block NSUInteger reportCount = 0;
        NSDate *plainStart = NSDate.date;
        [manyMatches replaceEveryMatchWithTemplate:progressTemplate cancellation:^BOOL { return NO; }];
        NSTimeInterval plainTime = -plainStart.timeIntervalSinceNow;
        NSDate *reportingStart = NSDate.date;
        [manyMatches replaceEveryMatchWithTemplate:progressTemplate cancellation:^BOOL { return NO; } progress:^(double fraction, NSUInteger matches) { reportCount++; }];
        NSTimeInterval reportingTime = -reportingStart.timeIntervalSinceNow;
        Check(reportCount == 200000 / 256 + 1 && reportingTime < plainTime * 1.5 + 0.05,
              [NSString stringWithFormat:@"progress does not slow replace all down (%lu reports, %.3f s against %.3f s)", (unsigned long)reportCount, reportingTime, plainTime]);

        // Multiple replacement, as CotEditor's: rules in order, each on the previous result, with the set's options.
        NSArray<NSValue *> *whole = @[[NSValue valueWithRange:NSMakeRange(0, 0)]];
        TSRegexReplacementRule *(^rule)(NSString *, NSString *, BOOL, BOOL, BOOL) = ^(NSString *f, NSString *r, BOOL regex, BOOL ignoresCase, BOOL on) {
            return [[TSRegexReplacementRule alloc] initWithFindString:f replaceString:r usesRegularExpression:regex ignoresCase:ignoresCase enabled:on note:nil];
        };
        TSRegexMultipleReplace *(^set)(NSArray *, TSRegexFindOptions, TSRegexFindOptions, TSRegexReplacementSyntax) = ^(NSArray *rules, TSRegexFindOptions textual, TSRegexFindOptions regex, TSRegexReplacementSyntax syntax) {
            return [[TSRegexMultipleReplace alloc] initWithRules:rules textualOptions:textual regularExpressionOptions:regex replacementSyntax:syntax];
        };
        NSArray *rules = @[rule(@"a", @"b", NO, NO, YES), rule(@"b", @"c", NO, NO, YES), rule(@"c", @"X", NO, NO, NO),
                           rule(@"(", @"", YES, NO, YES), rule(@"(\\w+)\\{(\\w)\\}", @"$1[$2]", YES, NO, YES)];
        TSRegexMultipleReplace *plain = set(rules, 0, TSRegexFindAnchorsMatchLines, TSRegexReplacementSyntaxICU);
        TSRegexMultipleReplaceResult *multi = [plain applyToString:@"a b \\x{y}" selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil];
        Check([multi.string isEqualToString:@"c c \\x[y]"], [@"rules apply in order: " stringByAppendingString:multi.string]);
        Check([multi.counts isEqual:@[@1, @2, @0, @0, @1]] && multi.totalCount == 4, @"counts per rule; disabled and invalid rules count 0");
        Check(multi.errors.count == 1 && multi.errors[@3].code == TSRegexFindErrorInvalidPattern, @"an invalid rule is skipped and reported");
        TSRegexMultipleReplaceResult *scopedMulti = [set(@[rule(@"a", @"aaa", NO, NO, YES), rule(@"a", @"b", NO, NO, YES)], 0, 0, TSRegexReplacementSyntaxICU)
            applyToString:@"a|a" selectedRanges:@[[NSValue valueWithRange:NSMakeRange(2, 1)]] inSelection:YES lineEnding:nil cancellation:nil];
        Check([scopedMulti.string isEqualToString:@"a|bbb"] && [scopedMulti.selectedRanges isEqual:@[[NSValue valueWithRange:NSMakeRange(2, 3)]]], @"the selection follows each rule");
        // A rule that deletes the whole selection leaves the next ones nothing to search: they find nothing, and that is
        // no skipped rule. An invalid rule after it is still reported.
        TSRegexMultipleReplaceResult *emptied = [set(@[rule(@"x", @"", NO, NO, YES), rule(@"y", @"Y", NO, NO, YES), rule(@"(", @"", YES, NO, YES)], 0, 0, TSRegexReplacementSyntaxICU)
            applyToString:@"Axy" selectedRanges:@[[NSValue valueWithRange:NSMakeRange(1, 1)]] inSelection:YES lineEnding:nil cancellation:nil];
        Check([emptied.string isEqualToString:@"Ay"] && [emptied.counts isEqual:@[@1, @0, @0]] && emptied.errors.count == 1
              && emptied.errors[@2].code == TSRegexFindErrorInvalidPattern, @"a selection deleted by a rule makes no later rule skipped");
        // The set's options apply by kind; the rule's case option is added to them.
        TSRegexMultipleReplace *kinds = set(@[rule(@"A", @"1", NO, NO, YES), rule(@"^B", @"2", YES, NO, YES), rule(@"c", @"3", NO, YES, YES), rule(@"¥.", @"#", YES, NO, YES)],
                                            TSRegexFindIgnoreCase, TSRegexFindAnchorsMatchLines | TSRegexFindYenIsBackslash, TSRegexReplacementSyntaxICU);
        TSRegexMultipleReplaceResult *kindResult = [kinds applyToString:@"aA\nB b\nC." selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil];
        Check([kindResult.string isEqualToString:@"11\n2 b\n3#"], [@"options by kind of rule: " stringByAppendingString:kindResult.string]);
        TSRegexMultipleReplaceResult *ruleCase = [set(@[rule(@"c", @"3", NO, YES, YES), rule(@"d", @"4", YES, YES, YES), rule(@"e", @"5", NO, NO, YES)], 0, 0, TSRegexReplacementSyntaxICU)
            applyToString:@"CDE" selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil];
        Check([ruleCase.string isEqualToString:@"34E"], [@"a rule's own case option: " stringByAppendingString:ruleCase.string]);
        Check((kinds.textualOptions & TSRegexFindYenIsBackslash) && (kinds.regularExpressionOptions & TSRegexFindYenIsBackslash), @"the yen sign is one setting of the set");
        Check(!(set(@[], TSRegexFindDotMatchesLineSeparators, TSRegexFindWholeWord, 0).textualOptions & TSRegexFindDotMatchesLineSeparators)
              && !(set(@[], TSRegexFindDotMatchesLineSeparators, TSRegexFindWholeWord, 0).regularExpressionOptions & TSRegexFindWholeWord), @"options of the other kind are dropped");
        // The set's syntax reads every replacement.
        TSRegexMultipleReplaceResult *ogre = [set(@[rule(@"(a)", @"\\1$1", YES, NO, YES)], 0, TSRegexFindUnescapesReplacement, TSRegexReplacementSyntaxOgreKit)
            applyToString:@"a" selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil];
        Check([ogre.string isEqualToString:@"a$1"], [@"the OgreKit syntax of the set: " stringByAppendingString:ogre.string]);
        // Line endings: find strings and replaced text follow the document's.
        TSRegexMultipleReplaceResult *crlf = [set(@[rule(@"a\nb", @"x\ny", NO, NO, YES), rule(@"(y)", @"$1\\n", YES, NO, YES)], 0, TSRegexFindUnescapesReplacement, TSRegexReplacementSyntaxICU)
            applyToString:@"a\r\nb" selectedRanges:whole inSelection:NO lineEnding:@"\r\n" cancellation:nil];
        Check([crlf.string isEqualToString:@"x\r\ny\r\n"], @"find strings and replacements take the document's line ending");
        NSArray<NSValue *> *highlights = [plain matchesOfEveryRuleInString:@"a b" selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil];
        Check([highlights isEqual:@[[NSValue valueWithRange:NSMakeRange(0, 1)], [NSValue valueWithRange:NSMakeRange(2, 1)]]], @"matches of every rule are found in the unchanged string");

        // CotEditor's definition files.
        Check(![rule(@"\u00E9", @"", NO, NO, YES) isEqual:rule(@"e\u0301", @"", NO, NO, YES)] && [rule(@"\u00E9", @"", NO, NO, YES) isEqual:rule(@"\u00E9", @"", NO, NO, YES)],
              @"rules are equal only with the same characters");
        TSRegexReplacementRule *noted = [[TSRegexReplacementRule alloc] initWithFindString:@"x/y" replaceString:@"$0" usesRegularExpression:YES ignoresCase:YES enabled:NO note:@"memo"];
        TSRegexMultipleReplace *stored = set(@[noted, rule(@"a", @"b", NO, NO, YES)], TSRegexFindWholeWord | TSRegexFindIgnoreWidth | TSRegexFindDelimitByWhitespace | TSRegexFindYenIsBackslash,
                                            TSRegexFindAnchorsMatchLines | TSRegexFindUnicodeWordBoundaries | TSRegexFindUnescapesReplacement | TSRegexFindIgnoreEmptyMatches, TSRegexReplacementSyntaxOgreKit);
        NSData *json = stored.JSONData;
        Check([[[TSRegexMultipleReplace alloc] initWithJSONData:json error:NULL] isEqual:stored], @"a set survives its JSON");
        NSDictionary *object = [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL];
        Check([object[@"settings"] isEqual:@{@"textualOptions": @(NSWidthInsensitiveSearch), @"regexOptions": @(NSRegularExpressionAnchorsMatchLines | NSRegularExpressionUseUnicodeWordBoundaries),
                                             @"matchesFullWord": @YES, @"unescapesReplacementString": @YES, @"texshopReplacementSyntax": @"OgreKit",
                                             @"texshopYenIsBackslash": @YES, @"texshopIgnoresEmptyMatches": @YES, @"texshopDelimitsByWhitespace": @YES}], @"settings are written with CotEditor's keys");
        Check([object[@"replacements"] isEqual:@[@{@"findString": @"x/y", @"replacementString": @"$0", @"usesRegularExpression": @YES, @"ignoresCase": @YES, @"isEnabled": @NO, @"description": @"memo"},
                                                 @{@"findString": @"a", @"replacementString": @"b"}]], @"default values are left out as CotEditor does");
        Check([[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] containsString:@"\"x/y\""], @"slashes are not escaped");
        NSString *cot = @"{\"replacements\":[{\"findString\":\"(\\\\d)\",\"replacementString\":\"<$1>\\\\t\",\"usesRegularExpression\":true},{\"findString\":\"b\",\"replacementString\":\"c\",\"isEnabled\":false,\"description\":null}],"
                         "\"settings\":{\"textualOptions\":1,\"regexOptions\":16,\"matchesFullWord\":false,\"unescapesReplacementString\":true,\"unknown\":3}}";
        TSRegexMultipleReplace *fromCot = [[TSRegexMultipleReplace alloc] initWithJSONData:[cot dataUsingEncoding:NSUTF8StringEncoding] error:NULL];
        Check(fromCot && fromCot.rules.count == 2 && fromCot.textualOptions == TSRegexFindIgnoreCase
              && fromCot.regularExpressionOptions == (TSRegexFindAnchorsMatchLines | TSRegexFindUnescapesReplacement)
              && fromCot.replacementSyntax == TSRegexReplacementSyntaxICU && !fromCot.rules[1].enabled && !fromCot.rules[1].note, @"a CotEditor file is read; unknown keys are ignored");
        Check([[fromCot applyToString:@"a1b" selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil].string isEqualToString:@"a<1>\tb"], @"a CotEditor file replaces as in CotEditor");
        // The progress of a multiple replacement: each rule, used or not, from 0 to 1 in order.
        NSString *abs = [@"" stringByPaddingToLength:2000 withString:@"ab" startingAtIndex:0];
        TSRegexMultipleReplace *progressSet = set(@[rule(@"a", @"x", NO, NO, YES), rule(@"q", @"", NO, NO, NO), rule(@"(", @"", YES, NO, YES), rule(@"b", @"yy", NO, NO, YES)],
                                                  TSRegexFindDefaultOptions, TSRegexFindDefaultOptions, TSRegexReplacementSyntaxICU);
        NSMutableArray<NSArray<NSNumber *> *> *ruleReports = [NSMutableArray array];
        TSRegexMultipleReplaceResult *progressed = [progressSet applyToString:abs selectedRanges:whole inSelection:NO lineEnding:nil cancellation:^BOOL { return NO; }
                                                                     progress:^(NSUInteger index, NSUInteger count, double fraction) { [ruleReports addObject:@[@(index), @(count), @(fraction)]]; }];
        TSRegexMultipleReplaceResult *unprogressed = [progressSet applyToString:abs selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil];
        BOOL inOrder = YES;
        for (NSUInteger i = 1; i < ruleReports.count; i++) {
            NSUInteger a = [ruleReports[i - 1][0] unsignedIntegerValue], b = [ruleReports[i][0] unsignedIntegerValue];
            inOrder = inOrder && [ruleReports[i][1] isEqual:@4] && (b == a ? [ruleReports[i][2] doubleValue] >= [ruleReports[i - 1][2] doubleValue] : (b == a + 1 && [ruleReports[i - 1][2] isEqual:@1.0]));
        }
        Check([progressed.string isEqualToString:unprogressed.string] && [progressed.counts isEqual:unprogressed.counts] && [progressed.counts isEqual:@[@1000, @0, @0, @1000]],
              @"progress does not change a multiple replacement");
        Check(inOrder && [ruleReports.firstObject[0] isEqual:@0] && [ruleReports.lastObject isEqual:@[@3, @4, @1.0]] && ruleReports.count == 2 * (1000 / 256 + 1) + 2
              && [ruleReports containsObject:@[@1, @4, @1.0]] && [ruleReports containsObject:@[@2, @4, @1.0]], [@"a multiple replacement reports its progress: " stringByAppendingString:ruleReports.description]);
        __block BOOL setCancelSeen = NO, setReportedAfterCancel = NO;
        __block NSUInteger setPolls = 0;
        [progressSet applyToString:abs selectedRanges:whole inSelection:NO lineEnding:nil cancellation:^BOOL { setPolls++; return NO; }];
        NSUInteger allSetPolls = setPolls;
        for (NSUInteger after = 0; after < allSetPolls; after++) {
            setCancelSeen = NO;
            setPolls = 0;
            TSRegexMultipleReplaceResult *cancelled = [progressSet applyToString:abs selectedRanges:whole inSelection:NO lineEnding:nil
                                                                    cancellation:^BOOL { return setCancelSeen = setCancelSeen || ++setPolls > after; }
                                                                        progress:^(NSUInteger index, NSUInteger count, double fraction) { setReportedAfterCancel = setReportedAfterCancel || setCancelSeen; }];
            Check(!cancelled && setCancelSeen, @"a multiple replacement can be cancelled while it reports its progress");
        }
        Check(!setReportedAfterCancel, @"nothing is reported once a multiple replacement is cancelled");
        BOOL setAllNil = YES, setQuiet = YES;
        __block NSUInteger highlightPolls = 0;
        [progressSet matchesOfEveryRuleInString:abs selectedRanges:whole inSelection:NO lineEnding:nil cancellation:^BOOL { highlightPolls++; return NO; }];
        for (NSUInteger yes = 1; yes <= MAX(allSetPolls, highlightPolls); yes++) {
            __block NSUInteger polls = 0;
            __block BOOL said = NO, reportedAfter = NO;
            BOOL (^onlyOnce)(void) = ^BOOL { if (++polls != yes) return NO; said = YES; return YES; };
            if (yes <= allSetPolls)
                setAllNil = setAllNil && ![progressSet applyToString:abs selectedRanges:whole inSelection:NO lineEnding:nil cancellation:onlyOnce
                                                            progress:^(NSUInteger index, NSUInteger count, double fraction) { reportedAfter = reportedAfter || said; }];
            setQuiet = setQuiet && !reportedAfter;
            polls = 0;
            if (yes <= highlightPolls)
                setAllNil = setAllNil && ![progressSet matchesOfEveryRuleInString:abs selectedRanges:whole inSelection:NO lineEnding:nil cancellation:onlyOnce];
        }
        Check(setAllNil && setQuiet, @"a single YES cancels a multiple replacement and its highlights");
        // Rules not used are asked about too.
        for (NSArray *unused in @[@[rule(@"q", @"", NO, NO, NO)], @[rule(@"(", @"", YES, NO, YES)], @[rule(@"q", @"", NO, NO, NO), rule(@"(", @"", YES, NO, YES)]]) {
            __block NSUInteger polls = 0, reports = 0;
            TSRegexMultipleReplaceResult *cancelled = [set(unused, T, R, TSRegexReplacementSyntaxICU) applyToString:abs selectedRanges:whole inSelection:NO lineEnding:nil
                cancellation:^BOOL { polls++; return YES; } progress:^(NSUInteger index, NSUInteger count, double fraction) { reports++; }];
            Check(!cancelled && polls > 0 && reports == 0, [NSString stringWithFormat:@"a multiple replacement of rules not used is cancelled (%lu rules)", (unsigned long)unused.count]);
            __block NSUInteger highlightAsks = 0;
            Check(![set(unused, T, R, TSRegexReplacementSyntaxICU) matchesOfEveryRuleInString:abs selectedRanges:whole inSelection:NO lineEnding:nil cancellation:^BOOL { highlightAsks++; return YES; }]
                  && highlightAsks > 0, [NSString stringWithFormat:@"highlights of rules not used are cancelled (%lu rules)", (unsigned long)unused.count]);
        }

        // Every regular expression option of a file is used and written again; comparison options the panel does not
        // show are ignored (user's decision, 2026-11-12).
        NSString *literalFile = @"{\"replacements\":[{\"findString\":\"a.b\",\"replacementString\":\"X\",\"usesRegularExpression\":true},{\"findString\":\"^q\",\"replacementString\":\"Q\",\"usesRegularExpression\":true}],"
                                 "\"settings\":{\"textualOptions\":1677,\"regexOptions\":52}}";
        TSRegexMultipleReplace *literal = [[TSRegexMultipleReplace alloc] initWithJSONData:[literalFile dataUsingEncoding:NSUTF8StringEncoding] error:NULL];
        Check(literal.regularExpressionOptions == (TSRegexFindIgnoreMetacharacters | TSRegexFindAnchorsMatchLines | TSRegexFindUseUnixLineSeparators)
              && literal.textualOptions == (TSRegexFindIgnoreCase | TSRegexFindIgnoreDiacritics), @"regular expression options are all read; hidden comparison options are ignored");
        Check([[literal applyToString:@"a.b axb\r^q" selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil].string isEqualToString:@"X axb\rQ"], @"a literal set replaces as in CotEditor");
        NSDictionary *literalSettings = [NSJSONSerialization JSONObjectWithData:literal.JSONData options:0 error:NULL][@"settings"];
        Check([literalSettings[@"regexOptions"] isEqual:@52] && [literalSettings[@"textualOptions"] isEqual:@(NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch)], @"they are written again; ignored ones are not");
        TSRegexMultipleReplace *unix = [[TSRegexMultipleReplace alloc] initWithJSONData:[@"{\"replacements\":[{\"findString\":\"^b\",\"replacementString\":\"X\",\"usesRegularExpression\":true}],\"settings\":{\"textualOptions\":0,\"regexOptions\":48}}" dataUsingEncoding:NSUTF8StringEncoding] error:NULL];
        Check([[unix applyToString:@"a\rb\nb" selectedRanges:whole inSelection:NO lineEnding:nil cancellation:nil].string isEqualToString:@"a\rb\nX"], @"Unix line separators are used as in CotEditor");
        // Option values are read from their text as the JSONDecoder of macOS reads a UInt (answers measured with Swift);
        // the low bits of the value read as regexOptions show which whole number it became.
        const TSRegexFindOptions bitOptions[] = {TSRegexFindIgnoreCase, TSRegexFindAllowCommentsAndWhitespace, TSRegexFindIgnoreMetacharacters,
            TSRegexFindDotMatchesLineSeparators, TSRegexFindAnchorsMatchLines, TSRegexFindUseUnixLineSeparators, TSRegexFindUnicodeWordBoundaries};
        NSDictionary<NSString *, NSNumber *> *wholeNumbers = @{
            @"0": @0, @"1": @1, @"1.0": @1, @"1e0": @1, @"-0": @0, @"-0.0": @0, @"1e-400": @0, @"1.0000000000000001": @1, @"0.5e1": @5,
            @"18446744073709551615": @127, @"9223372036854775807.0": @127, @"9223372036854775808e0": @0, @"1e19": @0,
            // From 2^53 the fraction is cut off, not rounded as a double would be.
            @"9007199254740993.9": @1, @"9007199254740995.5": @3, @"12345678901234567890e-1": @21, @"90071992547409930000e-4": @1,
            @"9007199254740993.00000000000000000000000000000000000001": @1,
            // Exponents and digits that NSJSONSerialization cannot read.
            @"1e00000": @1, @"1e+00000": @1, @"1e-00000": @1, @"1E+0000000000": @1, @"0e-9999": @0,
            [[@"9007199254739967" stringByPaddingToLength:16 + 254 withString:@"0" startingAtIndex:0] stringByAppendingString:@"e-254"]: @127};
        for (NSString *number in wholeNumbers) {
            NSString *textual = [NSString stringWithFormat:@"{\"replacements\":[],\"settings\":{\"textualOptions\":%@,\"regexOptions\":0}}", number];
            NSString *regex = [NSString stringWithFormat:@"{\"replacements\":[],\"settings\":{\"textualOptions\":0,\"regexOptions\":%@}}", number];
            TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithJSONData:[regex dataUsingEncoding:NSUTF8StringEncoding] error:NULL];
            TSRegexFindOptions expected = 0;
            for (NSUInteger bit = 0; bit < 7; bit++)
                if (wholeNumbers[number].unsignedIntegerValue & (1u << bit))
                    expected |= bitOptions[bit];
            Check([[TSRegexMultipleReplace alloc] initWithJSONData:[textual dataUsingEncoding:NSUTF8StringEncoding] error:NULL] != nil
                  && set && set.regularExpressionOptions == expected, [@"a whole number is accepted as Swift reads it: " stringByAppendingString:number]);
        }
        for (NSString *number in @[@"18446744073709551616", @"18446744073709551617", @"18446744073709551614.9", @"1.5", @"-1", @"1e40", @"1e309",
                                   @"9223372036854775807.9", @"9223372036854775792.9", @"9007199254740993.000001", @"18446744073709551600.0",
                                   @"18446744073709551600e0", @"18446744073709551615.0", @"1.8446744073709551615e19", @"18446744073709550592.0",
                                   @"01", @"00", @"-01", @"-.0", @"-", @"1.", @"1e", @"1e+", @"1.e5", @"1..2", @"1e5e5", @"1e+-5", @"1-2",
                                   @"1.5-3", @"--1", @"5-", @"true", @"null", @"\"1\""]) {
            for (NSString *format in @[@"{\"replacements\":[],\"settings\":{\"textualOptions\":%@,\"regexOptions\":0}}",
                                       @"{\"replacements\":[],\"settings\":{\"textualOptions\":0,\"regexOptions\":%@}}"]) {
                NSString *file = [NSString stringWithFormat:format, number];
                Check([[TSRegexMultipleReplace alloc] initWithJSONData:[file dataUsingEncoding:NSUTF8StringEncoding] error:NULL] == nil, [@"a value that is not a UInt is refused: " stringByAppendingString:file]);
            }
        }
        // The number is found wherever the file puts it, as Swift finds it: the first of duplicate keys, escaped keys,
        // other encodings, and look-alikes in strings and nested objects.
        NSString *shaped = @"{\"replacements\":[{\"findString\":\"\\\"settings\\\":{\\\"regexOptions\\\":2} } ] {\",\"replacementString\":\"\\\\\"}],"
                           "\"x\":{\"settings\":{\"regexOptions\":2}},\"settings\":{\"x\":[{\"regexOptions\":2},\"]}\"],\"textualOptions\":0,"
                           "\"regex\\u004fptions\" :\r\n 9007199254740993.9\n,\"regexOptions\":2},\"settings\":{\"textualOptions\":0,\"regexOptions\":2}}";
        for (NSNumber *encoding in @[@(NSUTF8StringEncoding), @(NSUTF16LittleEndianStringEncoding), @(NSUTF16StringEncoding), @(NSUTF32BigEndianStringEncoding)]) {
            TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithJSONData:(NSData *_Nonnull)[shaped dataUsingEncoding:encoding.unsignedIntegerValue] error:NULL];
            Check(set.regularExpressionOptions == TSRegexFindIgnoreCase, [@"the number is found as Swift finds it, in encoding " stringByAppendingString:encoding.stringValue]);
        }
        // Swift reads a number only when it decodes it: until then any run of digits, `.`, `+`, `-`, `e` and `E` that
        // begins with a digit or `-` is a number, wherever it is.
        NSString *loose = @"{\"replacements\":[{\"findString\":\"a\\\"1e00000\",\"replacementString\":\"-1 2e-9999\",\"x\":-}],"
                          "\"x\":[1e00000,01,1.,1e,-,1-2,1e400,0e-9999,{\"y\":5+5}],"
                          "\"settings\":{\"textualOptions\":1e00000,\"regexOptions\":1E+0000,\"x\":1e99999,\"texshopYenIsBackslash\":1e00000}}";
        for (NSNumber *encoding in @[@(NSUTF8StringEncoding), @(NSUTF16BigEndianStringEncoding), @(NSUTF32LittleEndianStringEncoding)]) {
            TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithJSONData:(NSData *_Nonnull)[loose dataUsingEncoding:encoding.unsignedIntegerValue] error:NULL];
            Check(set && set.textualOptions == TSRegexFindIgnoreCase && set.regularExpressionOptions == TSRegexFindIgnoreCase
                  && [set.rules[0].findString isEqualToString:@"a\"1e00000"] && [set.rules[0].replaceString isEqualToString:@"-1 2e-9999"],
                  [@"numbers Swift does not decode are not read, in encoding " stringByAppendingString:encoding.stringValue]);
        }
        for (NSString *bad in @[@"{\"replacements\":[{\"findString\":\"a\",\"replacementString\":\"b\",\"isEnabled\":1e00000}],\"settings\":{\"textualOptions\":0,\"regexOptions\":0}}",
                                @"{\"replacements\":[],\"settings\":{\"textualOptions\":0,\"regexOptions\":0,\"matchesFullWord\":1e00000}}",
                                @"{\"replacements\":[],\"settings\":{\"textualOptions\":0,\"regexOptions\":0},\"x\":1x}",
                                @"{\"replacements\":[],\"settings\":{\"textualOptions\":0,\"regexOptions\":0},\"x\":1e00000\"a\"}"]) {
            Check([[TSRegexMultipleReplace alloc] initWithJSONData:[bad dataUsingEncoding:NSUTF8StringEncoding] error:NULL] == nil,
                  [@"a number where Swift wants something else, or followed by something else, is refused: " stringByAppendingString:bad]);
        }
        NSString *missingUnescape = @"{\"replacements\":[],\"settings\":{\"textualOptions\":0,\"regexOptions\":0}}";
        Check([[TSRegexMultipleReplace alloc] initWithJSONData:[missingUnescape dataUsingEncoding:NSUTF8StringEncoding] error:NULL].regularExpressionOptions == 0, @"a missing unescape value reads as off, as in CotEditor");
        for (NSString *bad in @[@"{\"replacements\":[]}", @"{\"settings\":{\"textualOptions\":0,\"regexOptions\":0}}", @"[]", @"{",
                                @"{\"replacements\":[{\"findString\":\"a\"}],\"settings\":{\"textualOptions\":0,\"regexOptions\":0}}",
                                @"{\"replacements\":[{\"findString\":\"a\",\"replacementString\":\"b\",\"isEnabled\":1}],\"settings\":{\"textualOptions\":0,\"regexOptions\":0}}",
                                @"{\"replacements\":[],\"settings\":{\"textualOptions\":-1,\"regexOptions\":0}}",
                                @"{\"replacements\":[],\"settings\":{\"textualOptions\":true,\"regexOptions\":0}}",
                                @"{\"replacements\":[],\"settings\":{\"textualOptions\":0,\"regexOptions\":0,\"matchesFullWord\":\"yes\"}}"]) {
            NSError *error = nil;
            Check([[TSRegexMultipleReplace alloc] initWithJSONData:[bad dataUsingEncoding:NSUTF8StringEncoding] error:&error] == nil && error,
                  [@"an invalid definition is refused: " stringByAppendingString:bad]);
        }
        TSRegexMultipleReplace *tsv = [[TSRegexMultipleReplace alloc] initWithTabSeparatedText:@"a\tb\textra\r\n\nnotab\n\tempty\r\nc\t d\te"];
        Check(tsv.rules.count == 3 && [tsv.rules[0].findString isEqualToString:@"a"] && [tsv.rules[0].replaceString isEqualToString:@"b"]
              && [tsv.rules[1].replaceString isEqualToString:@""] && [tsv.rules[2].findString isEqualToString:@"d"]
              && tsv.regularExpressionOptions == (TSRegexFindAnchorsMatchLines | TSRegexFindUnescapesReplacement), @"tab-separated lines are read as CotEditor reads them");

        if (failures == 0)
            puts("PASS: multiple replacement in order, options by kind of rule, the set's syntax, counts and errors, selection scope, line endings, CotEditor definition files and tab-separated text");
        if (failures == 0)
            puts("PASS: ICU replacement strings (compared with Foundation), OgreKit replacement strings, TeX dollars, yen signs, regex and plain-text options, next/previous/wrap, selection scope, groups, cancellation");
    }
    return failures ? 1 : 0;
}
