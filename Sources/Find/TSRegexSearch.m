// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSRegexTextFind.h"

NSString *TSRegexStringByReplacingLineEndings(NSString *string, NSString *lineEnding)
{
    // Most replaced texts have no line ending but the one asked for, and reading them is far quicker than replacing.
    BOOL keepsLineFeeds = [lineEnding isEqualToString:@"\n"];
    CFIndex length = (CFIndex)string.length;
    CFStringInlineBuffer buffer;
    CFStringInitInlineBuffer((__bridge CFStringRef)string, &buffer, CFRangeMake(0, length));
    BOOL changes = NO;
    for (CFIndex i = 0; i < length && !changes; i++) {
        UniChar c = CFStringGetCharacterFromInlineBuffer(&buffer, i);
        changes = c == '\r' || c == 0x0085 || c == 0x2028 || c == 0x2029 || (c == '\n' && !keepsLineFeeds);
    }
    if (!changes)
        return [string copy];
    static NSRegularExpression *lineEndings;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lineEndings = [NSRegularExpression regularExpressionWithPattern:@"\\r\\n|[\\r\\n\\u0085\\u2028\\u2029]" options:0 error:NULL];
    });
    return [lineEndings stringByReplacingMatchesInString:string options:0 range:NSMakeRange(0, string.length)
                                            withTemplate:[NSRegularExpression escapedTemplateForString:lineEnding]];
}

@implementation TSRegexTextFind

- (nullable instancetype)initWithString:(NSString *)string
                                pattern:(TSRegexFindPattern *)pattern
                         selectedRanges:(NSArray<NSValue *> *)selectedRanges
                            inSelection:(BOOL)inSelection
                                  error:(NSError **)error
{
    return [self initWithString:string pattern:pattern lineEnding:nil selectedRanges:selectedRanges inSelection:inSelection error:error];
}

- (nullable instancetype)initWithString:(NSString *)string
                                pattern:(TSRegexFindPattern *)pattern
                             lineEnding:(nullable NSString *)lineEnding
                         selectedRanges:(NSArray<NSValue *> *)selectedRanges
                            inSelection:(BOOL)inSelection
                                  error:(NSError **)error
{
    NSParameterAssert(selectedRanges.count > 0);
    if (!(self = [super init]))
        return nil;
    NSMutableArray<NSValue *> *scope = [NSMutableArray array];
    if (inSelection) {
        for (NSValue *value in selectedRanges)
            if (value.rangeValue.length > 0)
                [scope addObject:value];
        if (scope.count == 0) {
            if (error)
                *error = [NSError errorWithDomain:TSRegexFindErrorDomain code:TSRegexFindErrorEmptySelection
                                         userInfo:@{NSLocalizedDescriptionKey: NSLocalizedStringFromTable(@"There is no selection to search in.", @"AdvancedFindEngine", @"Searching in the selection while nothing is selected.")}];
            return nil;
        }
        [scope sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
            NSUInteger x = a.rangeValue.location, y = b.rangeValue.location;
            return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
        }];
    } else {
        [scope addObject:[NSValue valueWithRange:NSMakeRange(0, string.length)]];
    }
    _string = [string copy];
    _pattern = pattern;
    _lineEnding = [lineEnding copy];
    _selectedRanges = [selectedRanges copy];
    _inSelection = inSelection;
    _scopeRanges = scope;
    return self;
}

- (nullable NSArray<NSValue *> *)matchRangesWithCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    // Once isCancelled has said YES, the search is cancelled whatever it says later.
    __block BOOL cancelled = NO;
    BOOL (^cancellation)(void) = isCancelled ? ^BOOL { return cancelled || (cancelled = isCancelled()); } : nil;
    NSMutableArray<NSValue *> *matches = [NSMutableArray array];
    for (NSValue *scope in self.scopeRanges) {
        [self.pattern enumerateMatchesInString:self.string range:scope.rangeValue cancellation:cancellation usingBlock:^(NSRange matchRange, NSTextCheckingResult *result, BOOL *stop) {
            [matches addObject:[NSValue valueWithRange:matchRange]];
        }];
        if (cancellation && cancellation())
            return nil;
    }
    return matches;
}

- (nullable NSArray<NSValue *> *)matchRangesWithGroupRanges:(NSData *_Nullable *_Nonnull)groupRanges
                                               cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    // The groups as plain ranges: there may be hundreds of thousands of matches.
    NSUInteger groupCount = self.pattern.numberOfCaptureGroups;
    NSMutableArray<NSValue *> *matches = [NSMutableArray array];
    NSMutableData *groups = [NSMutableData data];
    for (NSValue *scope in self.scopeRanges) {
        [self.pattern enumerateMatchesInString:self.string range:scope.rangeValue cancellation:isCancelled usingBlock:^(NSRange matchRange, NSTextCheckingResult *result, BOOL *stop) {
            [matches addObject:[NSValue valueWithRange:matchRange]];
            for (NSUInteger k = 1; k <= groupCount; k++) {
                NSRange group = k < result.numberOfRanges ? [result rangeAtIndex:k] : NSMakeRange(NSNotFound, 0);
                [groups appendBytes:&group length:sizeof group];
            }
        }];
        if (isCancelled && isCancelled()) {
            *groupRanges = nil;
            return nil;
        }
    }
    *groupRanges = groups;
    return matches;
}

- (void)enumerateMatchesWithCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                              usingBlock:(void (NS_NOESCAPE ^)(NSArray<NSValue *> *, BOOL *))block
{
    __block BOOL stopped = NO;
    for (NSValue *scope in self.scopeRanges) {
        [self.pattern enumerateMatchesInString:self.string range:scope.rangeValue cancellation:isCancelled usingBlock:^(NSRange matchRange, NSTextCheckingResult *result, BOOL *stop) {
            NSMutableArray<NSValue *> *ranges = [NSMutableArray arrayWithObject:[NSValue valueWithRange:matchRange]];
            for (NSUInteger k = 1; k < result.numberOfRanges; k++)
                [ranges addObject:[NSValue valueWithRange:[result rangeAtIndex:k]]];
            block(ranges, stop);
            stopped = *stop;
        }];
        if (stopped || (isCancelled && isCancelled()))
            return;
    }
}

- (NSRange)nextMatchInRanges:(NSArray<NSValue *> *)matches
                     forward:(BOOL)forward
          includingSelection:(BOOL)includingSelection
                       wraps:(BOOL)wraps
                     wrapped:(nullable BOOL *)wrapped
{
    if (wrapped)
        *wrapped = NO;
    if (matches.count == 0)
        return NSMakeRange(NSNotFound, 0);
    if (self.inSelection)
        return (forward ? matches.firstObject : matches.lastObject).rangeValue;
    NSRange selection = self.selectedRanges.firstObject.rangeValue;
    if (forward) {
        NSUInteger start = includingSelection ? selection.location : NSMaxRange(selection);
        for (NSValue *value in matches) {
            NSRange match = value.rangeValue;
            // An empty match at the caret is skipped, or the search would never move.
            if (match.location >= start && !(!includingSelection && NSEqualRanges(match, selection)))
                return match;
        }
    } else {
        NSUInteger start = includingSelection ? NSMaxRange(selection) : selection.location;
        for (NSValue *value in matches.reverseObjectEnumerator) {
            NSRange match = value.rangeValue;
            if (NSMaxRange(match) <= start && !NSEqualRanges(match, selection))
                return match;
        }
    }
    if (!wraps)
        return NSMakeRange(NSNotFound, 0);
    if (wrapped)
        *wrapped = YES;
    return (forward ? matches.firstObject : matches.lastObject).rangeValue;
}

- (NSString *)normalizedLineEndings:(NSString *)text
{
    NSString *_Nullable lineEnding = self.lineEnding;
    if (lineEnding != nil) {
        NSString *ending = lineEnding;
        return TSRegexStringByReplacingLineEndings(text, ending);
    }
    return text;
}

- (nullable TSRegexFindReplacement *)replacementInSelectionWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
{
    NSRange selection = self.selectedRanges.firstObject.rangeValue;
    __block TSRegexFindReplacement *replacement = nil;
    [self.pattern enumerateMatchesInString:self.string range:selection cancellation:nil usingBlock:^(NSRange matchRange, NSTextCheckingResult *result, BOOL *stop) {
        NSString *text = [self normalizedLineEndings:[replacementTemplate replacementForMatchRange:matchRange result:result inString:self.string previousMatchEnd:selection.location]];
        replacement = [[TSRegexFindReplacement alloc] initWithRange:matchRange string:text];
        *stop = YES;
    }];
    return replacement;
}

- (nullable TSRegexReplaceAllResult *)replaceAllWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                                cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    return [self replaceAllWithTemplate:replacementTemplate cancellation:isCancelled progress:nil];
}

- (nullable TSRegexReplaceAllResult *)replaceAllWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                                cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                    progress:(nullable void (NS_NOESCAPE ^)(double, NSUInteger))progress
{
    // Once isCancelled has said YES, the search is cancelled whatever it says later.
    __block BOOL cancelled = NO;
    BOOL (^cancellation)(void) = isCancelled ? ^BOOL { return cancelled || (cancelled = isCancelled()); } : nil;
    NSString *string = self.string;
    NSUInteger scopeLength = 0;
    for (NSValue *scopeValue in self.scopeRanges)
        scopeLength += scopeValue.rangeValue.length;
    __block NSUInteger searched = 0;    // Characters of the finished scope ranges.
    // Every report follows a poll of isCancelled that returned NO.
    void (^report)(NSUInteger, NSUInteger) = ^(NSUInteger searchedNow, NSUInteger matches) {
        if (progress)
            progress(scopeLength > 0 ? (double)searchedNow / (double)scopeLength : 1.0, matches);
    };
    NSMutableArray<TSRegexFindReplacement *> *replacements = [NSMutableArray array];
    NSMutableArray<NSValue *> *selectedRanges = [NSMutableArray array];
    // Only a match whose length changes moves the text after it. Kept so a caret can stay on the same character.
    NSMutableData *edits = [NSMutableData data];
    __block NSUInteger total = 0;
    NSInteger offset = 0;
    for (NSValue *scopeValue in self.scopeRanges) {
        NSRange scope = scopeValue.rangeValue;
        // Build each scope's new text in order; replacing in place would move the rest at every match.
        NSMutableString *scopeText = [NSMutableString string];
        __block NSUInteger location = scope.location;
        __block NSUInteger count = 0;
        [self.pattern enumerateMatchesInString:string range:scope cancellation:cancellation usingBlock:^(NSRange matchRange, NSTextCheckingResult *result, BOOL *stop) {
            [scopeText appendString:[string substringWithRange:NSMakeRange(location, matchRange.location - location)]];
            NSString *inserted = [self normalizedLineEndings:[replacementTemplate replacementForMatchRange:matchRange result:result inString:string previousMatchEnd:location]];
            [scopeText appendString:inserted];
            if (inserted.length != matchRange.length) {
                TSRegexMatchEdit edit = {matchRange.location, matchRange.length, (NSInteger)inserted.length - (NSInteger)matchRange.length};
                [edits appendBytes:&edit length:sizeof edit];
            }
            location = NSMaxRange(matchRange);
            count++;
            if ((total + count) % 256 == 0)
                report(searched + (location - scope.location), total + count);
        }];
        if (cancellation && cancellation())
            return nil;
        [scopeText appendString:[string substringWithRange:NSMakeRange(location, NSMaxRange(scope) - location)]];
        total += count;
        searched += scope.length;
        if (scopeValue != self.scopeRanges.lastObject)
            report(searched, total);
        // Literal comparison catches changes between canonically equivalent texts.
        if (count > 0 && (scopeText.length != scope.length || [scopeText compare:[string substringWithRange:scope] options:NSLiteralSearch] != NSOrderedSame))
            [replacements addObject:[[TSRegexFindReplacement alloc] initWithRange:scope string:scopeText]];
        if (self.inSelection) {
            [selectedRanges addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)((NSInteger)scope.location + offset), scopeText.length)]];
            offset += (NSInteger)scopeText.length - (NSInteger)scope.length;
        }
    }
    if (progress)
        progress(1.0, total);
    return [[TSRegexReplaceAllResult alloc] initWithReplacements:replacements
                                                  selectedRanges:self.inSelection ? selectedRanges : nil
                                                 numberOfMatches:total
                                                      matchEdits:edits];
}

@end
