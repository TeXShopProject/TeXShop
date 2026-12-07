// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSRegexSearch.h"

#pragma mark Line endings

/// The UTF-16 units that start a line break. CR LF is one break.
static inline BOOL TSStartsLineBreak(unichar unit)
{
    switch (unit) {
        case '\n': case '\r': case 0x0085: case 0x2028: case 0x2029:
            return YES;
        default:
            return NO;
    }
}

NSString *TSRegexStringWithLineEnding(NSString *string, NSString *lineEnding)
{
    NSUInteger length = string.length;
    CFStringInlineBuffer buffer;
    CFStringInitInlineBuffer((__bridge CFStringRef)string, &buffer, CFRangeMake(0, (CFIndex)length));
    // A break already written as the line ending is left in place; the result is built only when one is not.
    BOOL endingIsCRLF = [lineEnding isEqualToString:@"\r\n"];
    unichar singleEnding = lineEnding.length == 1 ? [lineEnding characterAtIndex:0] : 0;
    NSMutableString *_Nullable result = nil;
    NSUInteger copiedUpTo = 0;
    for (NSUInteger i = 0; i < length; i++) {
        unichar unit = CFStringGetCharacterFromInlineBuffer(&buffer, (CFIndex)i);
        if (!TSStartsLineBreak(unit))
            continue;
        BOOL isCRLF = unit == '\r' && i + 1 < length && CFStringGetCharacterFromInlineBuffer(&buffer, (CFIndex)i + 1) == '\n';
        NSUInteger breakLength = isCRLF ? 2 : 1;
        BOOL alreadyRight = isCRLF ? endingIsCRLF : (singleEnding != 0 && unit == singleEnding);
        if (!alreadyRight) {
            if (!result)
                result = [NSMutableString stringWithCapacity:length + 16];
            [result appendString:[string substringWithRange:NSMakeRange(copiedUpTo, i - copiedUpTo)]];
            [result appendString:lineEnding];
            copiedUpTo = i + breakLength;
        }
        i += breakLength - 1;
    }
    NSMutableString *rewritten = result;
    if (!rewritten)
        return [string copy];
    [rewritten appendString:[string substringFromIndex:copiedUpTo]];
    return rewritten;
}

#pragma mark - Search

@implementation TSRegexSearch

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
    _string = [string copy];
    _pattern = pattern;
    _lineEnding = [lineEnding copy];
    _selectedRanges = [selectedRanges copy];
    _inSelection = inSelection;
    if (!inSelection) {
        _searchRanges = @[[NSValue valueWithRange:NSMakeRange(0, _string.length)]];
        return self;
    }
    NSMutableArray<NSValue *> *parts = [NSMutableArray arrayWithCapacity:selectedRanges.count];
    for (NSValue *value in selectedRanges)
        if (value.rangeValue.length > 0)
            [parts addObject:value];
    if (parts.count == 0) {
        if (error) {
            NSString *message = NSLocalizedStringFromTable(@"There is no selection to search in.", @"AdvancedFindEngine", @"Searching in the selection while nothing is selected.");
            *error = [NSError errorWithDomain:TSRegexFindErrorDomain code:TSRegexFindErrorEmptySelection userInfo:@{NSLocalizedDescriptionKey: message}];
        }
        return nil;
    }
    [parts sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
        NSUInteger x = a.rangeValue.location, y = b.rangeValue.location;
        return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    _searchRanges = parts;
    return self;
}

- (nullable instancetype)initWithString:(NSString *)string
                                pattern:(TSRegexFindPattern *)pattern
                         selectedRanges:(NSArray<NSValue *> *)selectedRanges
                            inSelection:(BOOL)inSelection
                                  error:(NSError **)error
{
    return [self initWithString:string pattern:pattern lineEnding:nil selectedRanges:selectedRanges inSelection:inSelection error:error];
}

/// The first selected range, from which Find Next, Find Previous and Replace start.
- (NSRange)primarySelection
{
    return self.selectedRanges.firstObject.rangeValue;
}

#pragma mark Matches

/// Walks the matches of every search range in order, and calls `rangeDone` after each range it finished. NO when the
/// walk was cancelled; a stop asked by `visit` is not one.
- (BOOL)walkMatchesAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                visit:(void (NS_NOESCAPE ^)(NSRange searchRange, NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop))visit
                            rangeDone:(nullable void (NS_NOESCAPE ^)(NSUInteger index, NSRange searchRange))rangeDone
{
    // Once the caller has said YES, it is not asked again and the walk is over.
    __block BOOL cancelled = NO;
    BOOL (^question)(void) = isCancelled ? ^BOOL { if (!cancelled) cancelled = isCancelled(); return cancelled; } : nil;
    __block BOOL stopped = NO;
    NSArray<NSValue *> *ranges = self.searchRanges;
    for (NSUInteger index = 0; index < ranges.count; index++) {
        NSRange searchRange = ranges[index].rangeValue;
        [self.pattern enumerateMatchesInString:self.string range:searchRange cancellation:question
                                    usingBlock:^(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
            visit(searchRange, match, result, &stopped);
            *stop = stopped;
        }];
        // The pattern asks only now and then, which a short range never reaches; so every range ends with a question,
        // and the last one is asked before anything is handed back.
        if (question && question())
            return NO;
        if (stopped)
            break;
        if (rangeDone)
            rangeDone(index, searchRange);
    }
    return YES;
}

/// The ranges of capture groups 1…n of a match; plain text has none.
static void TSAppendGroupRanges(NSMutableData *data, NSTextCheckingResult *_Nullable result, NSUInteger groupCount)
{
    for (NSUInteger group = 1; group <= groupCount; group++) {
        NSRange range = result && group < result.numberOfRanges ? [result rangeAtIndex:group] : NSMakeRange(NSNotFound, 0);
        [data appendBytes:&range length:sizeof range];
    }
}

- (nullable NSArray<NSValue *> *)findAllWithCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    NSMutableArray<NSValue *> *found = [NSMutableArray array];
    BOOL complete = [self walkMatchesAskingCancellation:isCancelled visit:^(NSRange searchRange, NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
        [found addObject:[NSValue valueWithRange:match]];
    } rangeDone:nil];
    return complete ? found : nil;
}

- (nullable NSArray<NSValue *> *)findAllWithGroupRanges:(NSData *_Nullable *_Nonnull)groupRanges
                                           cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    NSUInteger groupCount = self.pattern.numberOfCaptureGroups;
    NSMutableArray<NSValue *> *found = [NSMutableArray array];
    NSMutableData *groups = [NSMutableData data];
    BOOL complete = [self walkMatchesAskingCancellation:isCancelled visit:^(NSRange searchRange, NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
        [found addObject:[NSValue valueWithRange:match]];
        TSAppendGroupRanges(groups, result, groupCount);
    } rangeDone:nil];
    *groupRanges = complete ? groups : nil;
    return complete ? found : nil;
}

- (void)enumerateMatchesWithCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                              usingBlock:(void (NS_NOESCAPE ^)(NSArray<NSValue *> *ranges, BOOL *stop))block
{
    NSUInteger groupCount = self.pattern.numberOfCaptureGroups;
    [self walkMatchesAskingCancellation:isCancelled visit:^(NSRange searchRange, NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
        NSMutableArray<NSValue *> *ranges = [NSMutableArray arrayWithObject:[NSValue valueWithRange:match]];
        for (NSUInteger group = 1; group <= groupCount; group++)
            [ranges addObject:[NSValue valueWithRange:result && group < result.numberOfRanges ? [result rangeAtIndex:group] : NSMakeRange(NSNotFound, 0)]];
        block(ranges, stop);
    } rangeDone:nil];
}

#pragma mark Find Next and Previous

- (NSRange)rangeToSelectAmongMatches:(NSArray<NSValue *> *)matches
                             forward:(BOOL)forward
                    acceptsSelection:(BOOL)acceptsSelection
                          wrapAround:(BOOL)wrapAround
                             didWrap:(nullable BOOL *)didWrap
{
    if (didWrap)
        *didWrap = NO;
    // Limited to the selection, every match is inside it: Find Next starts at its beginning, Find Previous at its end.
    if (self.inSelection)
        return matches.count == 0 ? NSMakeRange(NSNotFound, 0) : (forward ? matches.firstObject : matches.lastObject).rangeValue;
    NSRange selection = [self primarySelection];
    // Whether a match lies beyond the selection in the direction of the search. The selection itself never does,
    // unless a typed search may keep it; a match that ends with the selection does when searching backwards then.
    BOOL (^ahead)(NSRange) = ^BOOL(NSRange match) {
        if (forward)
            return acceptsSelection ? match.location >= selection.location
                                    : match.location >= NSMaxRange(selection) && !NSEqualRanges(match, selection);
        NSUInteger limit = acceptsSelection ? NSMaxRange(selection) : selection.location;
        return NSMaxRange(match) <= limit && !NSEqualRanges(match, selection);
    };
    NSEnumerationOptions order = forward ? 0 : NSEnumerationReverse;
    NSUInteger index = [matches indexOfObjectWithOptions:order passingTest:^BOOL(NSValue *value, NSUInteger i, BOOL *stop) {
        return ahead(value.rangeValue);
    }];
    if (index != NSNotFound)
        return matches[index].rangeValue;
    if (!wrapAround || matches.count == 0)
        return NSMakeRange(NSNotFound, 0);
    if (didWrap)
        *didWrap = YES;
    return (forward ? matches.firstObject : matches.lastObject).rangeValue;
}

#pragma mark Replacing

/// The text that a template gives for a match, in the document's line ending when there is one.
- (NSString *)textReplacingMatch:(NSRange)match result:(nullable NSTextCheckingResult *)result
                    templateUsed:(TSRegexReplacementTemplate *)replacementTemplate previousMatchEnd:(NSUInteger)previousMatchEnd
{
    NSString *text = [replacementTemplate replacementForMatchRange:match result:result inString:self.string previousMatchEnd:previousMatchEnd];
    return self.lineEnding ? TSRegexStringWithLineEnding(text, (NSString *)self.lineEnding) : text;
}

- (nullable TSRegexFindReplacement *)replacementOfSelectedMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
{
    NSArray<NSValue *> *matches;
    if (!self.isInSelection)
        matches = [self findAllWithCancellation:nil] ?: @[];
    else {
        NSMutableArray<NSValue *> *all = [NSMutableArray array];
        [self.pattern enumerateMatchesInString:self.string range:NSMakeRange(0, self.string.length) cancellation:nil
                                    usingBlock:^(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
            [all addObject:[NSValue valueWithRange:match]];
        }];
        matches = all;
    }
    NSRange selection = [self primarySelection];
    NSUInteger index = [matches indexOfObject:[NSValue valueWithRange:selection] inSortedRange:NSMakeRange(0, matches.count)
                                      options:NSBinarySearchingFirstEqual usingComparator:^NSComparisonResult(NSValue *one, NSValue *other) {
        NSRange x = one.rangeValue, y = other.rangeValue;
        if (x.location != y.location)
            return x.location < y.location ? NSOrderedAscending : NSOrderedDescending;
        return x.length == y.length ? NSOrderedSame : (x.length < y.length ? NSOrderedAscending : NSOrderedDescending);
    }];
    if (index != NSNotFound)
        return [self replacementOfMatchAtIndex:index of:matches withTemplate:replacementTemplate];
    return [self replacementInSelectionWithTemplate:replacementTemplate];
}

- (nullable TSRegexFindReplacement *)replacementInSelectionWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
{
    NSRange selection = [self primarySelection];
    if (selection.length == 0)
        return nil;
    __block NSRange first = NSMakeRange(NSNotFound, 0);
    __block NSTextCheckingResult *_Nullable firstResult = nil;
    [self.pattern enumerateMatchesInString:self.string range:selection cancellation:nil
                                usingBlock:^(NSRange found, NSTextCheckingResult *_Nullable foundResult, BOOL *stop) {
        first = found;
        firstResult = foundResult;
        *stop = YES;
    }];
    if (first.location == NSNotFound)
        return nil;
    NSString *text = [self textReplacingMatch:first result:firstResult templateUsed:replacementTemplate previousMatchEnd:selection.location];
    return [[TSRegexFindReplacement alloc] initWithRange:first string:text];
}

- (nullable TSRegexFindReplacement *)replacementOfMatchAtIndex:(NSUInteger)index of:(NSArray<NSValue *> *)matches
                                                  withTemplate:(TSRegexReplacementTemplate *)replacementTemplate
{
    if (index >= matches.count)
        return nil;
    NSTextCheckingResult *_Nullable result = nil;
    NSRange match = [self wholeTextMatchAtIndex:index of:matches result:&result];
    if (match.location == NSNotFound)
        return nil;
    NSUInteger previousEnd = index > 0 ? NSMaxRange(matches[index - 1].rangeValue) : 0;
    NSString *text = [self textReplacingMatch:match result:result templateUsed:replacementTemplate previousMatchEnd:previousEnd];
    return [[TSRegexFindReplacement alloc] initWithRange:match string:text];
}

/// The first match found from `from` on that is `wanted`, with its groups; NSNotFound when the search passes it, or
/// when `first` is given and the search does not find it first.
- (NSRange)match:(NSRange)wanted searchedFrom:(NSUInteger)from firstFinding:(NSRange)first
          result:(NSTextCheckingResult *_Nullable *_Nonnull)result
{
    __block NSRange found = NSMakeRange(NSNotFound, 0);
    __block NSTextCheckingResult *_Nullable foundResult = nil;
    __block BOOL started = first.location == NSNotFound;
    [self.pattern enumerateMatchesInString:self.string range:NSMakeRange(from, self.string.length - from) cancellation:nil
                                usingBlock:^(NSRange match, NSTextCheckingResult *_Nullable matchResult, BOOL *stop) {
        if (!started) {
            started = YES;
            if (!NSEqualRanges(match, first)) {
                *stop = YES;
                return;
            }
        }
        if (NSEqualRanges(match, wanted)) {
            found = match;
            foundResult = matchResult;
        }
        *stop = found.location != NSNotFound || match.location > wanted.location;
    }];
    *result = foundResult;
    return found;
}

/// The match `matches[index]` with the groups that the search of the whole text gives it.
/// - An empty match at the end of the text is searched from the start of the text.
/// - Without \G, a search that starts where the match starts finds it so: what a match holds then depends on the text
///   around it alone.
/// - Otherwise (and when that search does not find it), the search starts at an earlier match and is taken only when it
///   finds that match first, as the search of the whole text did: from there on both go the same way. It goes back
///   one match, two, four and so on, and at last searches from the start of the text, which always finds it.
- (NSRange)wholeTextMatchAtIndex:(NSUInteger)index of:(NSArray<NSValue *> *)matches
                          result:(NSTextCheckingResult *_Nullable *_Nonnull)result
{
    NSRange wanted = matches[index].rangeValue;
    // At the end of the text, ICU may give an empty match other groups when its search did not start at the start
    // of the text (\b reads otherwise there): that match is searched from the start, as the whole text was.
    if (wanted.length == 0 && wanted.location == self.string.length)
        return [self match:wanted searchedFrom:0 firstFinding:NSMakeRange(NSNotFound, 0) result:result];
    if (!self.pattern.dependsOnPreviousMatch) {
        NSRange found = [self match:wanted searchedFrom:wanted.location firstFinding:NSMakeRange(NSNotFound, 0) result:result];
        if (found.location != NSNotFound)
            return found;
    }
    for (NSUInteger back = 1; back <= index; back *= 2) {
        NSRange earlier = matches[index - back].rangeValue;
        NSRange found = [self match:wanted searchedFrom:earlier.location firstFinding:earlier result:result];
        if (found.location != NSNotFound)
            return found;
    }
    return [self match:wanted searchedFrom:0 firstFinding:NSMakeRange(NSNotFound, 0) result:result];
}

- (TSRegexFindReplacement *)replacementOfMatchWithRanges:(NSArray<NSValue *> *)ranges previousMatchEnd:(NSUInteger)previousMatchEnd
                                            withTemplate:(TSRegexReplacementTemplate *)replacementTemplate
{
    NSParameterAssert(ranges.count > 0);
    NSRange match = ranges.firstObject.rangeValue;
    NSTextCheckingResult *_Nullable result = [self.pattern resultWithRanges:ranges];
    NSString *text = [self textReplacingMatch:match result:result templateUsed:replacementTemplate previousMatchEnd:previousMatchEnd];
    return [[TSRegexFindReplacement alloc] initWithRange:match string:text];
}

- (nullable TSRegexReplaceAllResult *)replaceEveryMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                                       cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    return [self replaceEveryMatchWithTemplate:replacementTemplate cancellation:isCancelled progress:nil];
}

- (nullable TSRegexReplaceAllResult *)replaceEveryMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                                       cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                           progress:(nullable void (NS_NOESCAPE ^)(double fractionCompleted, NSUInteger numberOfMatches))progress
{
    return [self replaceEveryMatchWithTemplate:replacementTemplate cancellation:isCancelled progress:progress error:NULL];
}

- (nullable TSRegexReplaceAllResult *)replaceEveryMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                                       cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                           progress:(nullable void (NS_NOESCAPE ^)(double fractionCompleted, NSUInteger numberOfMatches))progress
                                                              error:(NSError **)error
{
    // Once the caller has said YES, it is not asked again.
    __block BOOL cancelled = NO;
    BOOL (^question)(void) = isCancelled ? ^BOOL { if (!cancelled) cancelled = isCancelled(); return cancelled; } : nil;
    TSRegexEditList *edits = [self editsOfEveryMatchWithTemplate:replacementTemplate cancellation:question progress:progress];
    if (!edits)
        return nil;
    // Everything the text view needs is made here, where the search ran, so that only applying it is left.
    TSRegexReplaceAllResult *result = [[TSRegexReplaceAllResult alloc] initWithEdits:(TSRegexEditList *)edits inSelection:self.inSelection
                                                                         cancellation:question error:error];
    if (question && question())
        return nil;
    return result;
}

- (nullable TSRegexEditList *)editsOfEveryMatchWithTemplate:(TSRegexReplacementTemplate *)replacementTemplate
                                               cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                   progress:(nullable void (NS_NOESCAPE ^)(double fractionCompleted, NSUInteger numberOfMatches))progress
{
    NSString *string = self.string;
    NSUInteger searchedLength = 0;
    for (NSValue *value in self.searchRanges)
        searchedLength += value.rangeValue.length;
    // `done` characters of the search ranges have been searched and `count` matches found.
    void (^tell)(NSUInteger, NSUInteger) = ^(NSUInteger done, NSUInteger count) {
        if (progress)
            progress(searchedLength ? (double)done / (double)searchedLength : 1.0, count);
    };
    // Each match becomes one edit; the changes, the text and the selection are all read from the list afterwards.
    TSRegexEditList *edits = [[TSRegexEditList alloc] initWithString:string];
    __block NSUInteger found = 0;
    __block NSUInteger searchedBefore = 0;  // the length of the search ranges finished
    __block NSUInteger previousEnd = 0;     // where the previous match ended
    NSUInteger rangeCount = self.searchRanges.count;
    BOOL complete = [self walkMatchesAskingCancellation:isCancelled
                                                  visit:^(NSRange searchRange, NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
        // What the template makes for one match is let go of at once; only the edit keeps its characters.
        @autoreleasepool {
            // The first match of a range counts from the start of the range, not from the end of the range before.
            NSString *text = [self textReplacingMatch:match result:result templateUsed:replacementTemplate
                                     previousMatchEnd:MAX(previousEnd, searchRange.location)];
            [edits addEditOfRange:match text:text];
        }
        previousEnd = NSMaxRange(match);
        found++;
        if (found % 256 == 0)
            tell(searchedBefore + (NSMaxRange(match) - searchRange.location), found);
    } rangeDone:^(NSUInteger index, NSRange searchRange) {
        [edits closeSearchRange:searchRange];
        searchedBefore += searchRange.length;
        if (index + 1 < rangeCount)
            tell(searchedBefore, found);
    }];
    if (!complete)
        return nil;
    tell(searchedLength, found);
    // Cancel is often pressed when the bar is full: nothing is built from the edits then.
    if (isCancelled && isCancelled())
        return nil;
    return edits;
}

@end
