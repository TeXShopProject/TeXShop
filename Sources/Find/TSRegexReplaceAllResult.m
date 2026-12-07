// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSRegexReplaceAllResult.h"

NS_ASSUME_NONNULL_BEGIN

/// One edit: `length` characters at `location` of the original text give way to `textLength` characters of the
/// list's pooled texts, which hold the texts of the edits one after another. Sixteen bytes, as a large Replace All
/// has an edit for every match; a match or a replacement longer than 2^32 characters is not supported.
typedef struct {
    NSUInteger location;
    uint32_t length;
    uint32_t textLength;
} TSRegexSplice;

/// A closed search range, and how many edits had been recorded when it was closed.
typedef struct {
    NSRange range;
    NSUInteger editsUpTo;
} TSRegexClosedRange;

static NSInteger TSSpliceDelta(TSRegexSplice splice)
{
    return (NSInteger)splice.textLength - (NSInteger)splice.length;
}

@implementation TSRegexEditList {
    NSMutableData *_splices;        // TSRegexSplice records
    NSMutableString *_texts;        // the texts of all edits, one after another
    NSMutableData *_closedRanges;   // TSRegexClosedRange records
}

- (instancetype)initWithString:(NSString *)string
{
    if ((self = [super init])) {
        _originalString = [string copy];
        _splices = [NSMutableData data];
        _texts = [NSMutableString string];
        _closedRanges = [NSMutableData data];
    }
    return self;
}

- (NSUInteger)numberOfEdits
{
    return _splices.length / sizeof(TSRegexSplice);
}

- (const TSRegexSplice *)splices
{
    return _splices.bytes;
}

- (NSUInteger)numberOfClosedRanges
{
    return _closedRanges.length / sizeof(TSRegexClosedRange);
}

- (const TSRegexClosedRange *)closedRanges
{
    return _closedRanges.bytes;
}

- (void)addEditOfRange:(NSRange)range text:(NSString *)text
{
    NSParameterAssert(range.length <= UINT32_MAX && text.length <= UINT32_MAX);
    TSRegexSplice splice = {range.location, (uint32_t)range.length, (uint32_t)text.length};
    [_splices appendBytes:&splice length:sizeof splice];
    [_texts appendString:text];
}

- (void)closeSearchRange:(NSRange)searchRange
{
    TSRegexClosedRange closed = {searchRange, self.numberOfEdits};
    [_closedRanges appendBytes:&closed length:sizeof closed];
}

/// The characters of `span` of the original text with the edits `first` up to `end` made in it; they all lie in `span`,
/// and the text of edit `first` starts at `textStart` of the pooled texts. The new length is known beforehand, so the
/// characters are copied once into a buffer of that size.
- (NSString *)stringOfSpan:(NSRange)span editsFrom:(NSUInteger)first to:(NSUInteger)end textStart:(NSUInteger)textStart
{
    const TSRegexSplice *splices = self.splices;
    NSInteger length = (NSInteger)span.length;
    for (NSUInteger i = first; i < end; i++)
        length += TSSpliceDelta(splices[i]);
    if (length <= 0)
        return @"";
    unichar *buffer = malloc((size_t)length * sizeof(unichar));
    if (!buffer)
        return @"";
    NSString *original = self.originalString;
    NSUInteger written = 0, read = span.location, taken = textStart;
    for (NSUInteger i = first; i < end; i++) {
        TSRegexSplice splice = splices[i];
        [original getCharacters:buffer + written range:NSMakeRange(read, splice.location - read)];
        written += splice.location - read;
        [_texts getCharacters:buffer + written range:NSMakeRange(taken, splice.textLength)];
        written += splice.textLength;
        taken += splice.textLength;
        read = splice.location + splice.length;
    }
    [original getCharacters:buffer + written range:NSMakeRange(read, NSMaxRange(span) - read)];
    return [[NSString alloc] initWithCharactersNoCopy:buffer length:(NSUInteger)length freeWhenDone:YES];
}

- (NSString *)editedString
{
    if (self.numberOfEdits == 0)
        return self.originalString;
    return [self stringOfSpan:NSMakeRange(0, self.originalString.length) editsFrom:0 to:self.numberOfEdits textStart:0];
}

- (NSArray<TSRegexFindReplacement *> *)changedSearchRanges
{
    NSMutableArray<TSRegexFindReplacement *> *changes = [NSMutableArray array];
    const TSRegexClosedRange *closed = self.closedRanges;
    const TSRegexSplice *splices = self.splices;
    NSUInteger first = 0, textStart = 0;
    for (NSUInteger index = 0; index < self.numberOfClosedRanges; index++) {
        NSRange range = closed[index].range;
        NSUInteger end = closed[index].editsUpTo;
        if (end > first) {
            NSInteger delta = 0;
            NSUInteger textLength = 0;
            for (NSUInteger i = first; i < end; i++) {
                delta += TSSpliceDelta(splices[i]);
                textLength += splices[i].textLength;
            }
            NSString *text = [self stringOfSpan:range editsFrom:first to:end textStart:textStart];
            textStart += textLength;
            // Edits that give back the very characters of the range change nothing, and the range is not handed on.
            BOOL same = delta == 0 && [self.originalString compare:text options:NSLiteralSearch range:range] == NSOrderedSame;
            if (!same)
                [changes addObject:[[TSRegexFindReplacement alloc] initWithRange:range string:text]];
        }
        first = end;
    }
    return changes;
}

- (NSArray<NSValue *> *)searchRangesAfterEdits
{
    NSMutableArray<NSValue *> *ranges = [NSMutableArray arrayWithCapacity:self.numberOfClosedRanges];
    const TSRegexClosedRange *closed = self.closedRanges;
    const TSRegexSplice *splices = self.splices;
    NSInteger before = 0; // the length change of the edits in the ranges before this one
    NSUInteger first = 0;
    for (NSUInteger index = 0; index < self.numberOfClosedRanges; index++) {
        NSInteger inside = 0;
        for (NSUInteger i = first; i < closed[index].editsUpTo; i++)
            inside += TSSpliceDelta(splices[i]);
        NSRange range = closed[index].range;
        [ranges addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)((NSInteger)range.location + before),
                                                              (NSUInteger)((NSInteger)range.length + inside))]];
        before += inside;
        first = closed[index].editsUpTo;
    }
    return ranges;
}

- (NSData *)lengthChanges
{
    NSMutableData *changes = [NSMutableData data];
    const TSRegexSplice *splices = self.splices;
    for (NSUInteger i = 0; i < self.numberOfEdits; i++) {
        NSInteger delta = TSSpliceDelta(splices[i]);
        if (delta == 0)
            continue;
        TSRegexMatchEdit change = {splices[i].location, splices[i].length, delta};
        [changes appendBytes:&change length:sizeof change];
    }
    return changes;
}

@end

@implementation TSRegexReplaceAllResult {
    TSRegexEditList *_edits;
    NSArray<TSRegexFindReplacement *> *_Nullable _replacements;
    NSData *_Nullable _matchEdits;
    NSData *_Nullable _shiftBefore; // NSInteger per length change: the sum of the deltas before it
}

- (instancetype)initWithEdits:(TSRegexEditList *)edits inSelection:(BOOL)inSelection
{
    if ((self = [super init])) {
        _edits = edits;
        _numberOfMatches = edits.numberOfEdits;
        _selectedRanges = inSelection ? [edits searchRangesAfterEdits] : nil;
    }
    return self;
}

// Made when first asked: the editor wants the changes and the carets, the next rule of a multiple replacement the text.

- (NSArray<TSRegexFindReplacement *> *)replacements
{
    if (!_replacements)
        _replacements = [_edits changedSearchRanges];
    return (NSArray<TSRegexFindReplacement *> *)_replacements;
}

- (NSData *)matchEdits
{
    if (!_matchEdits)
        _matchEdits = [_edits lengthChanges];
    return (NSData *)_matchEdits;
}

- (NSString *)replacedString
{
    return [_edits editedString];
}

- (NSUInteger)locationByFollowingEdits:(NSUInteger)location
{
    NSData *data = self.matchEdits;
    NSUInteger count = data.length / sizeof(TSRegexMatchEdit);
    if (count == 0)
        return location;
    const TSRegexMatchEdit *changes = data.bytes;
    if (!_shiftBefore) {
        NSMutableData *sums = [NSMutableData dataWithLength:count * sizeof(NSInteger)];
        NSInteger *sum = sums.mutableBytes, total = 0;
        for (NSUInteger i = 0; i < count; i++) {
            sum[i] = total;
            total += changes[i].delta;
        }
        _shiftBefore = sums;
    }
    const NSInteger *shiftBefore = ((NSData *)_shiftBefore).bytes;
    // The changes that end at or before `location` all move it; their ends never decrease.
    NSUInteger low = 0, high = count;
    while (low < high) {
        NSUInteger middle = low + (high - low) / 2;
        if (changes[middle].location + changes[middle].length <= location)
            low = middle + 1;
        else
            high = middle;
    }
    NSInteger moved;
    if (low < count && changes[low].location <= location) {
        TSRegexMatchEdit change = changes[low];
        // On the first character of a match: the start of its replacement. Further in: the end of it.
        if (location == change.location)
            moved = (NSInteger)location + shiftBefore[low];
        else
            moved = (NSInteger)(change.location + change.length) + shiftBefore[low] + change.delta;
    } else {
        moved = (NSInteger)location + (low < count ? shiftBefore[low] : shiftBefore[count - 1] + changes[count - 1].delta);
    }
    return moved > 0 ? (NSUInteger)moved : 0;
}

@end

NS_ASSUME_NONNULL_END
