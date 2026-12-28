// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSRegexPatternLexer.h"

static BOOL TSIsDigit(unichar c) { return c >= '0' && c <= '9'; }
static BOOL TSIsHex(unichar c) { return TSIsDigit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'); }
/// YES when c is one of the ASCII characters in `set` (strchr alone would match the terminating NUL and truncate c).
static BOOL TSIn(const char *set, unichar c) { return c > 0 && c < 128 && strchr(set, (char)c) != NULL; }

@implementation TSRegexPatternLexer {
    NSMutableData *_tokens;                     // TSRegexLexerToken, in the order they were found
    NSMutableArray<NSValue *> *_pairs;
    NSMutableArray<NSString *> *_names;
    NSString *_s;
    NSUInteger _n;
    BOOL _yen, _extended;
    BOOL _canRepeat;                            // the previous item can take a quantifier
    NSUInteger _lastClosingBracket;             // the last ] of the pattern, or NSNotFound
    NSMutableDictionary<NSNumber *, NSNumber *> *_badGroupEnds; // the groups marked at their start, and where the marks end
    NSMutableArray<NSNumber *> *_openGroups;   // where the unclosed groups start
    NSMutableArray<NSNumber *> *_openExtended; // whether spaces and # comments were ignored before each of them
}

- (instancetype)initWithString:(NSString *)string options:(TSRegexFindOptions)options
{
    if ((self = [super init])) {
        _s = string;
        _n = string.length;
        _yen = (options & TSRegexFindYenIsBackslash) != 0;
        _extended = (options & TSRegexFindAllowCommentsAndWhitespace) != 0;
        _tokens = [NSMutableData data];
        _openGroups = [NSMutableArray array];
        _openExtended = [NSMutableArray array];
        _badGroupEnds = [NSMutableDictionary dictionary];
        _lastClosingBracket = [string rangeOfString:@"]" options:NSLiteralSearch | NSBackwardsSearch].location;
        _pairs = [NSMutableArray array];
        _names = [NSMutableArray array];
        if (!(options & TSRegexFindIgnoreMetacharacters))
            [self scan];
        [self sortTokens];
        [_pairs sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
            return a.rangeValue.location < b.rangeValue.location ? NSOrderedAscending : a.rangeValue.location > b.rangeValue.location ? NSOrderedDescending : NSOrderedSame;
        }];
    }
    return self;
}

- (NSUInteger)numberOfTokens
{
    return _tokens.length / sizeof(TSRegexLexerToken);
}

- (TSRegexLexerToken)tokenAtIndex:(NSUInteger)index
{
    return ((const TSRegexLexerToken *)_tokens.bytes)[index];
}

- (NSArray<NSValue *> *)bracketPairs
{
    return [_pairs copy];
}

- (NSArray<NSString *> *)groupNames
{
    return [_names copy];
}

/// By location, keeping the order of tokens at the same place (the unclosed groups are found at the end).
- (void)sortTokens
{
    NSUInteger count = self.numberOfTokens;
    NSMutableArray<NSNumber *> *order = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++)
        [order addObject:@(i)];
    const TSRegexLexerToken *tokens = _tokens.bytes;
    [order sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSUInteger x = tokens[a.unsignedIntegerValue].range.location, y = tokens[b.unsignedIntegerValue].range.location;
        return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableData *sorted = [NSMutableData dataWithCapacity:_tokens.length];
    for (NSNumber *index in order)
        [sorted appendBytes:&tokens[index.unsignedIntegerValue] length:sizeof(TSRegexLexerToken)];
    _tokens = sorted;
}

- (void)addToken:(NSRange)range role:(TSSyntaxRole)role problem:(TSRegexLexerProblem)problem incompatibility:(NSInteger)incompatibility
{
    if (range.length == 0)
        return;
    TSRegexLexerToken token = {range, role, problem, incompatibility};
    [_tokens appendBytes:&token length:sizeof token];
}

/// Removes the tokens that start at `location` (an open group found unclosed at the end).
- (void)removeTokensAtLocation:(NSUInteger)location
{
    NSMutableData *kept = [NSMutableData dataWithCapacity:_tokens.length];
    const TSRegexLexerToken *tokens = _tokens.bytes;
    for (NSUInteger i = 0; i < self.numberOfTokens; i++)
        if (tokens[i].range.location != location)
            [kept appendBytes:&tokens[i] length:sizeof(TSRegexLexerToken)];
    _tokens = kept;
}

- (unichar)at:(NSUInteger)i { return i < _n ? [_s characterAtIndex:i] : 0; }
- (BOOL)isBackslash:(unichar)c { return c == '\\' || (_yen && c == 0x00A5); }

/// The end of the run that starts at `i` and ends with `close`, or NSNotFound.
- (NSUInteger)find:(unichar)close from:(NSUInteger)i
{
    for (NSUInteger j = i; j < _n; j++)
        if ([self at:j] == close)
            return j;
    return NSNotFound;
}

- (void)add:(NSUInteger)start end:(NSUInteger)end role:(TSSyntaxRole)role
{
    [self addToken:NSMakeRange(start, end - start) role:role problem:TSRegexLexerProblemNone incompatibility:NSNotFound];
}

/// Valid in ICU, but read otherwise by Onigmo (OgreKit).
- (void)add:(NSUInteger)start end:(NSUInteger)end incompatibility:(TSRegexOnigmoIncompatibilityKind)kind
{
    [self addToken:NSMakeRange(start, end - start) role:TSSyntaxRoleRegexIncompatible problem:TSRegexLexerProblemNone incompatibility:kind];
}

- (void)add:(NSUInteger)start end:(NSUInteger)end problem:(TSRegexLexerProblem)problem
{
    [self addToken:NSMakeRange(start, end - start) role:TSSyntaxRoleInvalid problem:problem incompatibility:NSNotFound];
}

/// Pattern_White_Space, which ICU skips when spaces and # comments are ignored.
- (BOOL)isPatternWhiteSpace:(unichar)c
{
    return TSIn(" \t\n\v\f\r", c) || c == 0x85 || c == 0x200E || c == 0x200F || c == 0x2028 || c == 0x2029;
}

/// The end of the # comment at `i`. As ICU: it runs to a line feed, a carriage return, NEL or LINE SEPARATOR (not to
/// U+2029).
- (NSUInteger)endOfCommentAt:(NSUInteger)i
{
    NSUInteger j = i;
    while (j < _n && !TSIn("\n\r", [self at:j]) && [self at:j] != 0x85 && [self at:j] != 0x2028)
        j++;
    return j;
}

/// The next character that ICU reads from `i`: itself, or the one after spaces (and # comments) when they are ignored.
- (NSUInteger)skipIgnoredFrom:(NSUInteger)i comments:(BOOL)comments
{
    while (_extended && i < _n) {
        if ([self isPatternWhiteSpace:[self at:i]])
            i++;
        else if (comments && [self at:i] == '#')
            i = [self endOfCommentAt:i];
        else
            break;
    }
    return i;
}

/// The end of a name (of a group, a property or a character) that starts at `i`: the first character that cannot be in
/// one (a # that starts a comment too). A name that is not closed ends there, so that the rest of the pattern is read
/// as usual.
- (NSUInteger)endOfNameFrom:(NSUInteger)i
{
    while (i < _n && !TSIn("()[]{}<>|*+?$", [self at:i]) && ![self isBackslash:[self at:i]] && !(_extended && [self at:i] == '#'))
        i++;
    return i;
}

/// The end of the escape at `i`, and the character it gives when it is written with its number (\u007D, \x7D, \x{7D},
/// \0175), or 0.
- (NSUInteger)endOfEscapeAt:(NSUInteger)i character:(uint32_t *)character
{
    unichar kind = [self at:i + 1];
    BOOL braced = kind == 'x' && [self at:i + 2] == '{', octal = kind == '0';
    NSUInteger j = MIN(i + (braced ? 3 : 2), _n);
    NSUInteger limit = j + (braced || kind == 'U' ? 8 : kind == 'u' ? 4 : octal ? 3 : kind == 'x' ? 2 : 0);
    *character = 0;
    for (; j < limit && (octal ? [self at:j] >= '0' && [self at:j] <= '7' : TSIsHex([self at:j])); j++) {
        unichar c = [self at:j];
        *character = *character * (octal ? 8 : 16) + (TSIsDigit(c) ? c - '0' : (c | 0x20) - 'a' + 10);
    }
    return braced && [self at:j] == '}' ? j + 1 : j;
}

/// Reads the name that starts at `i` up to its `close` (> or }): YES, and `end` is after it. NO when it is not closed,
/// and `end` is where the name ends. A `close` before the next ) still closes a name with a wrong character in it, as
/// in \p{L(}: ICU's error says enough.
- (BOOL)readNameFrom:(NSUInteger)i closedWith:(unichar)close end:(NSUInteger *)end
{
    *end = [self endOfNameFrom:i];
    for (NSUInteger j = *end; j < _n; j++) {
        unichar c = [self at:j];
        if (c == close) {
            *end = j + 1;
            return YES;
        }
        if (c == ')' || c == (close == '>' ? '<' : '{'))
            break;
        if ([self isBackslash:c]) {
            // ICU reads the escapes in the name of a property or a character: \p{\x{4C}} is \p{L}.
            uint32_t character = 0;
            NSUInteger escapeEnd = [self endOfEscapeAt:j character:&character];
            if (character == close) {
                *end = escapeEnd;
                return YES;
            }
            j = escapeEnd - 1;
        } else if (_extended && c == '#')
            j = [self endOfCommentAt:j];
    }
    while (_extended && *end > i && [self isPatternWhiteSpace:[self at:*end - 1]])
        --*end; // the mark leaves out the spaces before a comment or the next line
    return NO;
}

/// An unclosed [ or \Q takes in the rest of the pattern from `start`. Takes the groups that a ) in it was written to
/// close off the open ones, as their ( is no second mistake, and returns the last of them. A ( counts only after the
/// first ), where the class was probably to end. `classes` are the closed classes and the [:…:] inside the
/// unclosed one.
- (nullable NSNumber *)closeGroupsInRestFrom:(NSUInteger)start literal:(BOOL)literal classes:(NSArray<NSValue *> *)classes
{
    NSMutableIndexSet *inClasses = [NSMutableIndexSet indexSet];
    for (NSValue *range in classes)
        [inClasses addIndexesInRange:range.rangeValue];
    NSNumber *last = nil;
    NSUInteger depth = 0;
    for (NSUInteger j = start; j < _n && _openGroups.count > 0; j++) {
        unichar c = [self at:j];
        if (!literal && [self isBackslash:c])
            j++;
        else if ([inClasses containsIndex:j])
            continue;
        else if (c == '(' && last)
            depth++;
        else if (c == ')' && depth > 0)
            depth--;
        else if (c == ')') {
            last = _openGroups.lastObject;
            [_openGroups removeLastObject];
            [_openExtended removeLastObject];
        }
    }
    return last;
}

- (void)scan
{
    NSUInteger i = 0;
    while (i < _n) {
        unichar c = [self at:i];
        if ([self isBackslash:c])
            i = [self escapeAt:i];
        else if (c == '[')
            i = [self characterClassAt:i];
        else if (c == '(')
            i = [self groupAt:i];
        else if (c == ')') {
            if (_openGroups.count == 0)
                [self add:i end:i + 1 problem:TSRegexLexerProblemUnmatchedParen];
            else {
                NSUInteger open = _openGroups.lastObject.unsignedIntegerValue;
                [_openGroups removeLastObject];
                // A flag set inside the group, as (?x), ends with it.
                _extended = _openExtended.lastObject.boolValue;
                [_openExtended removeLastObject];
                [_pairs addObject:[NSValue valueWithRange:NSMakeRange(open, i + 1 - open)]];
                [self add:i end:i + 1 role:TSSyntaxRoleRegexSymbol];
            }
            _canRepeat = YES;
            i++;
        } else if (c == '|') {
            [self add:i end:i + 1 role:TSSyntaxRoleRegexSymbol];
            _canRepeat = NO;
            i++;
        } else if (c == '*' || c == '+' || c == '?')
            i = [self quantifierAt:i length:1];
        else if (c == '{')
            i = [self braceAt:i];
        else if (c == '}')
            i = [self literalBraceAt:i];
        else if (c == '^' || c == '$') {
            [self add:i end:i + 1 role:TSSyntaxRoleRegexAnchor];
            _canRepeat = NO;
            i++;
        } else if (c == '.') {
            [self add:i end:i + 1 role:TSSyntaxRoleRegexCharacterClass];
            _canRepeat = YES;
            i++;
        } else if (_extended && c == '#') {
            NSUInteger j = [self endOfCommentAt:i];
            [self add:i end:j role:TSSyntaxRoleComment];
            i = j;
        } else if (_extended && [self isPatternWhiteSpace:c]) {
            i++;
        } else {
            _canRepeat = YES;
            i += CFStringIsSurrogateHighCharacter(c) && CFStringIsSurrogateLowCharacter([self at:i + 1]) ? 2 : 1;
        }
    }
    NSNumber *badEnd = nil;
    for (NSNumber *start in _openGroups) {
        // A group marked at its start has its mark, and so has a ( next to that mark: in (?i(a the ( was to be a ).
        BOOL marked = _badGroupEnds[start] || [start isEqual:badEnd];
        badEnd = _badGroupEnds[start];
        if (marked)
            continue;
        [self removeTokensAtLocation:start.unsignedIntegerValue];
        [self add:start.unsignedIntegerValue end:start.unsignedIntegerValue + 1 problem:TSRegexLexerProblemUnclosedParen];
    }
}

- (NSUInteger)escapeAt:(NSUInteger)i
{
    if (i + 1 >= _n) {
        [self add:i end:i + 1 problem:TSRegexLexerProblemTrailingBackslash];
        return i + 1;
    }
    unichar d = [self at:i + 1];
    NSUInteger end = i + 2;
    TSSyntaxRole role = TSSyntaxRoleRegexEscape;
    _canRepeat = YES;
    if (d >= '1' && d <= '9') {
        while (TSIsDigit([self at:end]))
            end++;
        role = TSSyntaxRoleRegexBackreference;
    } else if (d == 'k' && [self at:end] == '<') {
        if (![self readNameFrom:end + 1 closedWith:'>' end:&end]) {
            [self add:i end:end problem:TSRegexLexerProblemUnclosedName];
            return end;
        }
        role = TSSyntaxRoleRegexBackreference;
    } else if (TSIn("dDwWsSXRvV", d)) {
        role = TSSyntaxRoleRegexCharacterClass;
    } else if (TSIn("pPNx", d) && [self at:end] == '{') {
        if (![self readNameFrom:end + 1 closedWith:'}' end:&end]) {
            [self add:i end:end problem:TSRegexLexerProblemUnclosedBrace];
            return end;
        }
        role = d == 'p' || d == 'P' ? TSSyntaxRoleRegexCharacterClass : TSSyntaxRoleRegexEscape;
    } else if (d == 'p' || d == 'P' || d == 'N') {
        if (d != 'N')
            end = MIN(end + 1, _n); // \p at the end of the pattern
        role = d == 'N' ? TSSyntaxRoleRegexEscape : TSSyntaxRoleRegexCharacterClass;
    } else if (d == 'h' || d == 'H') {
        [self add:i end:end incompatibility:TSRegexOnigmoIncompatibilityHexDigit];
        return end;
    } else if (TSIn("bBAzZG", d)) {
        role = TSSyntaxRoleRegexAnchor;
        _canRepeat = NO;
    } else if (d == 'K') {
        [self add:i end:end incompatibility:TSRegexOnigmoIncompatibilityKeep];
        return end;
    } else if (d == 'g') {
        if ([self at:end] == '<') {
            end = [self endOfNameFrom:end + 1];
            if ([self at:end] == '>')
                end++;
        }
        [self add:i end:end incompatibility:TSRegexOnigmoIncompatibilityCall];
        return end;
    } else if (d == 'Q') {
        [self add:i end:end role:TSSyntaxRoleRegexEscape];
        NSUInteger j = end;
        while (j + 1 < _n && !([self isBackslash:[self at:j]] && [self at:j + 1] == 'E'))
            j++;
        if (j + 1 < _n) {
            [self add:j end:j + 2 role:TSSyntaxRoleRegexEscape];
            return j + 2;
        }
        // Without \E, one of the groups that a ) in the text was to close keeps the mark: the \Q itself is valid.
        NSNumber *open = [self closeGroupsInRestFrom:end literal:YES classes:@[]];
        if (open) {
            [_openGroups addObject:open];
            [_openExtended addObject:@(_extended)];
        }
        return _n;
    } else if (d == 'x') {
        while (end < i + 4 && TSIsHex([self at:end]))
            end++;
    } else if (d == 'u') {
        while (end < i + 6 && TSIsHex([self at:end]))
            end++;
    } else if (d == 'U') {
        while (end < i + 10 && TSIsHex([self at:end]))
            end++;
    } else if (d == 'c') {
        end = MIN(end + 1, _n);
    } else if (d == '0') {
        while (end < i + 5 && [self at:end] >= '0' && [self at:end] <= '7')
            end++;
    } else if (CFStringIsSurrogateHighCharacter(d) && CFStringIsSurrogateLowCharacter([self at:end])) {
        end++;
    }
    [self add:i end:end role:role];
    return end;
}

- (NSUInteger)characterClassAt:(NSUInteger)i
{
    NSUInteger j = i + 1;
    if ([self at:j] == '^')
        j++;
    if ([self at:j] == ']')
        j++;
    NSUInteger depth = 1;
    NSMutableArray<NSNumber *> *opens = [NSMutableArray arrayWithObject:@(i)]; // nested classes: [a-z&&[^aeiou]]
    NSMutableArray<NSValue *> *pairs = [NSMutableArray array];
    NSMutableArray<NSValue *> *sets = [NSMutableArray array]; // [:alpha:]
    while (j < _n) {
        unichar c = [self at:j];
        if ([self isBackslash:c])
            j += 2;
        else if (c == '[' && [self at:j + 1] == ':') {
            NSUInteger close = j + 2;
            while (close + 1 < _n && !([self at:close] == ':' && [self at:close + 1] == ']'))
                close++;
            if (close + 1 < _n)
                [sets addObject:[NSValue valueWithRange:NSMakeRange(j, close + 2 - j)]];
            j = close + 2;
        } else if (c == '[') {
            depth++;
            [opens addObject:@(j)];
            j++;
        } else if (c == ']') {
            NSUInteger open = opens.lastObject.unsignedIntegerValue;
            [opens removeLastObject];
            [pairs addObject:[NSValue valueWithRange:NSMakeRange(open, j + 1 - open)]];
            j++;
            if (--depth == 0)
                break;
        } else
            j++;
    }
    if (depth == 0)
        [_pairs addObjectsFromArray:pairs];
    if (depth > 0) {
        [self add:i end:_n problem:TSRegexLexerProblemUnclosedClass];
        [self closeGroupsInRestFrom:i + 1 literal:NO classes:[pairs arrayByAddingObjectsFromArray:sets]];
        return _n;
    }
    [self add:i end:j role:TSSyntaxRoleRegexCharacterClass];
    _canRepeat = YES;
    return j;
}

- (void)openGroupAt:(NSUInteger)i
{
    [_openGroups addObject:@(i)];
    [_openExtended addObject:@(_extended)];
}

/// Marks the group at `i` up to `end` and opens it, so that its ) is no second mistake.
- (NSUInteger)badGroupAt:(NSUInteger)i end:(NSUInteger)end problem:(TSRegexLexerProblem)problem
{
    [self add:i end:end problem:problem];
    _badGroupEnds[@(i)] = @(end);
    [self openGroupAt:i];
    _canRepeat = YES; // no second mark for a quantifier after it
    return end;
}

- (NSUInteger)groupAt:(NSUInteger)i
{
    // When spaces and # comments are ignored, ICU skips them inside the opening of a group too: ( ? <n>…), (? -x).
    NSUInteger question = [self skipIgnoredFrom:i + 1 comments:YES];
    if ([self at:question] != '?') {
        [self add:i end:i + 1 role:TSSyntaxRoleRegexSymbol];
        [self openGroupAt:i];
        _canRepeat = NO;
        return i + 1;
    }
    NSUInteger kind = [self skipIgnoredFrom:question + 1 comments:NO];
    unichar k = [self at:kind];
    if (k == '#') {
        NSUInteger close = [self find:')' from:kind + 1];
        if (close == NSNotFound) {
            [self add:i end:_n problem:TSRegexLexerProblemUnclosedComment];
            return _n;
        }
        [self add:i end:close + 1 role:TSSyntaxRoleComment];
        return close + 1;
    }
    NSUInteger end = kind + 1;
    if (k == '<') {
        NSUInteger next = [self skipIgnoredFrom:kind + 1 comments:YES];
        if ([self at:next] == '=' || [self at:next] == '!')
            end = next + 1;
        else {
            NSMutableString *name = [NSMutableString string];
            if (![self readNameFrom:next closedWith:'>' end:&end])
                return [self badGroupAt:i end:end problem:TSRegexLexerProblemUnclosedName];
            for (NSUInteger j = next; j < end - 1; j = [self skipIgnoredFrom:j + 1 comments:YES])
                [name appendString:[_s substringWithRange:NSMakeRange(j, 1)]];
            [_names addObject:name];
        }
    } else if (k == '~') {
        [self add:i end:end incompatibility:TSRegexOnigmoIncompatibilityAbsent];
        [self openGroupAt:i];
        _canRepeat = NO;
        return end;
    } else if (!TSIn(":=!>", k)) {
        // Flags: (?i) (?im-sx) or (?i:…). Of them, x changes how the rest is read.
        NSUInteger j = kind;
        BOOL multiline = NO, off = NO, extended = _extended;
        while (j < _n && TSIn("dimsxwu-", [self at:j])) {
            unichar flag = [self at:j];
            multiline = multiline || flag == 'm';
            if (flag == '-')
                off = YES;
            else if (flag == 'x')
                extended = !off;
            j = [self skipIgnoredFrom:j + 1 comments:YES];
        }
        unichar close = [self at:j];
        if (close != ')' && close != ':') {
            // The mark takes in the character that says the kind, but not one that starts an item of its own, as in
            // (?(1)a|b).
            BOOL item = close == '(' || (close == '[' && _lastClosingBracket != NSNotFound && _lastClosingBracket > j)
                || ([self isBackslash:close] && j + 1 < _n);
            NSUInteger length = CFStringIsSurrogateHighCharacter(close) && CFStringIsSurrogateLowCharacter([self at:j + 1]) ? 2 : 1;
            return [self badGroupAt:i end:item ? j : MIN(j + length, _n) problem:TSRegexLexerProblemBadGroup];
        }
        if (multiline)
            [self add:i end:j + 1 incompatibility:TSRegexOnigmoIncompatibilityMultiline];
        else
            [self add:i end:j + 1 role:TSSyntaxRoleRegexSymbol];
        if (close == ':')
            [self openGroupAt:i]; // (?x:…): until the group ends
        _extended = extended;     // (?x): until the enclosing group ends
        _canRepeat = NO;
        return j + 1;
    }
    [self add:i end:end role:TSSyntaxRoleRegexSymbol];
    [self openGroupAt:i];
    _canRepeat = NO;
    return end;
}

- (NSUInteger)quantifierAt:(NSUInteger)i length:(NSUInteger)length
{
    NSUInteger end = i + length;
    unichar next = [self at:end];
    if (next == '?' || next == '+')
        end++;
    if (!_canRepeat) {
        while (TSIn("*+?", [self at:end]))
            end++; // ** and *** at a place are one mistake
        [self add:i end:end problem:TSRegexLexerProblemNothingToRepeat];
    } else
        [self add:i end:end role:TSSyntaxRoleRegexQuantifier];
    _canRepeat = NO;
    return end;
}

- (NSUInteger)literalBraceAt:(NSUInteger)i
{
    [self addToken:NSMakeRange(i, 1) role:TSSyntaxRoleInvalid problem:TSRegexLexerProblemLiteralBrace incompatibility:TSRegexOnigmoIncompatibilityLiteralBrace];
    _canRepeat = YES;
    return i + 1;
}

- (NSUInteger)braceAt:(NSUInteger)i
{
    // {n} {n,} {n,m}. ICU refuses any other brace (OgreKit read it as a literal one).
    NSUInteger j = i + 1;
    if (!TSIsDigit([self at:j]))
        return [self literalBraceAt:i];
    while (TSIsDigit([self at:j]))
        j++;
    if ([self at:j] == ',') {
        j++;
        while (TSIsDigit([self at:j]))
            j++;
    }
    if ([self at:j] != '}')
        return [self literalBraceAt:i];
    if (_canRepeat && [self at:j + 1] == '+') {
        [self add:i end:j + 2 incompatibility:TSRegexOnigmoIncompatibilityPossessive];
        _canRepeat = NO;
        return j + 2;
    }
    return [self quantifierAt:i length:j + 1 - i];
}

@end
