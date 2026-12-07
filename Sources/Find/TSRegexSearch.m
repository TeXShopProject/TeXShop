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

/// Walks the matches of every search range in order. NO when the walk was cancelled; a stop asked by `visit` is not one.
- (BOOL)walkMatchesAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                visit:(void (NS_NOESCAPE ^)(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop))visit
{
    // Once the caller has said YES, it is not asked again and the walk is over.
    __block BOOL cancelled = NO;
    BOOL (^question)(void) = isCancelled ? ^BOOL { if (!cancelled) cancelled = isCancelled(); return cancelled; } : nil;
    __block BOOL stopped = NO;
    for (NSValue *part in self.searchRanges) {
        [self.pattern enumerateMatchesInString:self.string range:part.rangeValue cancellation:question
                                    usingBlock:^(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
            visit(match, result, &stopped);
            *stop = stopped;
        }];
        if (cancelled)
            return NO;
        if (stopped)
            break;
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
    BOOL complete = [self walkMatchesAskingCancellation:isCancelled visit:^(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
        [found addObject:[NSValue valueWithRange:match]];
    }];
    return complete ? found : nil;
}

- (nullable NSArray<NSValue *> *)findAllWithGroupRanges:(NSData *_Nullable *_Nonnull)groupRanges
                                           cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    NSUInteger groupCount = self.pattern.numberOfCaptureGroups;
    NSMutableArray<NSValue *> *found = [NSMutableArray array];
    NSMutableData *groups = [NSMutableData data];
    BOOL complete = [self walkMatchesAskingCancellation:isCancelled visit:^(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
        [found addObject:[NSValue valueWithRange:match]];
        TSAppendGroupRanges(groups, result, groupCount);
    }];
    *groupRanges = complete ? groups : nil;
    return complete ? found : nil;
}

- (void)enumerateMatchesWithCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                              usingBlock:(void (NS_NOESCAPE ^)(NSArray<NSValue *> *ranges, BOOL *stop))block
{
    NSUInteger groupCount = self.pattern.numberOfCaptureGroups;
    [self walkMatchesAskingCancellation:isCancelled visit:^(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
        NSMutableArray<NSValue *> *ranges = [NSMutableArray arrayWithObject:[NSValue valueWithRange:match]];
        for (NSUInteger group = 1; group <= groupCount; group++)
            [ranges addObject:[NSValue valueWithRange:result && group < result.numberOfRanges ? [result rangeAtIndex:group] : NSMakeRange(NSNotFound, 0)]];
        block(ranges, stop);
    }];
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
    NSRange selection = [self primarySelection];
    __block NSRange first = NSMakeRange(NSNotFound, 0);
    __block NSTextCheckingResult *_Nullable firstResult = nil;
    [self.pattern enumerateMatchesInString:self.string range:selection cancellation:nil
                                usingBlock:^(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
        first = match;
        firstResult = result;
        *stop = YES;
    }];
    if (first.location == NSNotFound)
        return nil;
    NSString *text = [self textReplacingMatch:first result:firstResult templateUsed:replacementTemplate previousMatchEnd:selection.location];
    return [[TSRegexFindReplacement alloc] initWithRange:first string:text];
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
    NSString *string = self.string;
    NSArray<NSValue *> *parts = self.searchRanges;
    NSUInteger searchedLength = 0;
    for (NSValue *part in parts)
        searchedLength += part.rangeValue.length;
    // Once the caller has said YES, it is not asked again and nothing more is told.
    __block BOOL cancelled = NO;
    BOOL (^question)(void) = isCancelled ? ^BOOL { if (!cancelled) cancelled = isCancelled(); return cancelled; } : nil;
    // `done` characters of the search ranges have been searched and `found` matches found.
    void (^tell)(NSUInteger, NSUInteger) = ^(NSUInteger done, NSUInteger found) {
        if (progress && !cancelled)
            progress(searchedLength ? (double)done / (double)searchedLength : 1.0, found);
    };

    NSMutableArray<TSRegexFindReplacement *> *changedParts = [NSMutableArray array];
    NSMutableArray<NSValue *> *_Nullable newSelection = self.inSelection ? [NSMutableArray array] : nil;
    NSMutableData *edits = [NSMutableData data];
    __block NSUInteger found = 0;
    NSUInteger doneBefore = 0;
    NSInteger growth = 0; // how much longer the text has become in the parts before this one
    for (NSUInteger index = 0; index < parts.count; index++) {
        NSRange part = parts[index].rangeValue;
        NSMutableString *rewritten = [NSMutableString string];
        __block NSUInteger copiedUpTo = part.location;
        __block NSUInteger foundHere = 0;
        [self.pattern enumerateMatchesInString:string range:part cancellation:question
                                    usingBlock:^(NSRange match, NSTextCheckingResult *_Nullable result, BOOL *stop) {
            [rewritten appendString:[string substringWithRange:NSMakeRange(copiedUpTo, match.location - copiedUpTo)]];
            NSString *text = [self textReplacingMatch:match result:result templateUsed:replacementTemplate previousMatchEnd:copiedUpTo];
            [rewritten appendString:text];
            if (text.length != match.length) {
                TSRegexMatchEdit edit = {match.location, match.length, (NSInteger)text.length - (NSInteger)match.length};
                [edits appendBytes:&edit length:sizeof edit];
            }
            copiedUpTo = NSMaxRange(match);
            foundHere++;
            if ((found + foundHere) % 256 == 0)
                tell(doneBefore + (copiedUpTo - part.location), found + foundHere);
        }];
        if (cancelled)
            return nil;
        found += foundHere;
        [rewritten appendString:[string substringWithRange:NSMakeRange(copiedUpTo, NSMaxRange(part) - copiedUpTo)]];
        // A replacement that gives back the same characters changes nothing, and is not made.
        if (foundHere > 0 && ![rewritten isEqualToString:[string substringWithRange:part]])
            [changedParts addObject:[[TSRegexFindReplacement alloc] initWithRange:part string:rewritten]];
        [newSelection addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)((NSInteger)part.location + growth), rewritten.length)]];
        growth += (NSInteger)rewritten.length - (NSInteger)part.length;
        doneBefore += part.length;
        if (index + 1 < parts.count)
            tell(doneBefore, found);
    }
    tell(searchedLength, found);
    return [[TSRegexReplaceAllResult alloc] initWithReplacements:changedParts selectedRanges:newSelection numberOfMatches:found matchEdits:edits];
}

@end
