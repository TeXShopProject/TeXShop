// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSRegexReplaceAllResult.h"

NS_ASSUME_NONNULL_BEGIN

/// One edit, as read back: `length` characters at `location` of the original text give way to `textLength` characters
/// of the list's pooled texts, which hold the texts of the edits one after another, from `textStart`.
typedef struct {
    NSUInteger location;
    NSUInteger length;
    NSUInteger textLength;
    NSUInteger textStart;
} TSRegexSplice;

/// Where reading the edits stands: the next byte of the records, the end of the edit before, and the next character
/// of the pooled texts. The state at the end of each search range is kept, so that a range is read from its start.
typedef struct {
    NSUInteger byte;
    NSUInteger previousEnd;
    NSUInteger textStart;
    NSUInteger edits;
} TSRegexSpliceReader;

/// A closed search range, and where the reading stands at its end.
typedef struct {
    NSRange range;
    TSRegexSpliceReader end;
} TSRegexClosedRange;

void *_Nullable (*TSRegexEditListAllocate)(size_t size) = malloc;
void (*TSRegexEditListFree)(void *pointer) = free;

/// Long walks over the edits ask whether they are cancelled once in this many edits.
static const NSUInteger TSEditsBetweenQuestions = 4096;

/// Whether the work is cancelled, asked now.
static BOOL TSAskNow(BOOL (NS_NOESCAPE ^_Nullable isCancelled)(void))
{
    return isCancelled && isCancelled();
}

/// Whether the work is cancelled, asked at every `TSEditsBetweenQuestions`th step counted in `steps`.
static BOOL TSAskNowAndThen(BOOL (NS_NOESCAPE ^_Nullable isCancelled)(void), NSUInteger *steps)
{
    return ++*steps % TSEditsBetweenQuestions == 0 && TSAskNow(isCancelled);
}

/// Whether a closed search range changes: not at all, in its characters, or not known since the work was cancelled.
typedef NS_ENUM(NSInteger, TSRegexRangeChange) {
    TSRegexRangeKept,
    TSRegexRangeChanged,
    TSRegexRangeCancelled,
};

/// A long comparison of characters asks whether it is cancelled once in this many UTF-16 units.
static const NSUInteger TSUnitsBetweenQuestions = 1 << 16;

/// Whether `length` units of `a` from `aStart` are those of `b` from `bStart` (kept) or not (changed). `units` counts
/// the units compared so far by all the comparisons of one task, across matches and ranges; each time it passes a
/// multiple of `TSUnitsBetweenQuestions`, the comparison asks whether it is cancelled.
static TSRegexRangeChange TSCompareUnits(CFStringInlineBuffer *a, NSUInteger aStart, CFStringInlineBuffer *b, NSUInteger bStart, NSUInteger length,
                                         BOOL (NS_NOESCAPE ^_Nullable isCancelled)(void), NSUInteger *units)
{
    NSUInteger done = 0;
    while (done < length) {
        NSUInteger stretch = MIN(length - done, TSUnitsBetweenQuestions - *units % TSUnitsBetweenQuestions);
        for (NSUInteger stop = done + stretch; done < stop; done++)
            if (CFStringGetCharacterFromInlineBuffer(a, (CFIndex)(aStart + done)) != CFStringGetCharacterFromInlineBuffer(b, (CFIndex)(bStart + done)))
                return TSRegexRangeChanged;
        *units += stretch;
        if (*units % TSUnitsBetweenQuestions == 0 && TSAskNow(isCancelled))
            return TSRegexRangeCancelled;
    }
    return TSRegexRangeKept;
}

static NSError *TSNoMemoryError(void)
{
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOMEM userInfo:nil];
}

static NSInteger TSSpliceDelta(TSRegexSplice splice)
{
    return (NSInteger)splice.textLength - (NSInteger)splice.length;
}

/// A number in as few bytes as it needs, seven bits a byte, the high bit set on every byte but the last. A large
/// Replace All has an edit for every match, and most of them take three bytes this way.
static void TSAppendNumber(NSMutableData *data, NSUInteger number)
{
    uint8_t bytes[10];
    size_t count = 0;
    do {
        uint8_t byte = number & 0x7F;
        number >>= 7;
        bytes[count++] = number ? (byte | 0x80) : byte;
    } while (number);
    [data appendBytes:bytes length:count];
}

static NSUInteger TSReadNumber(const uint8_t *bytes, NSUInteger *at)
{
    NSUInteger number = 0;
    unsigned shift = 0;
    uint8_t byte;
    do {
        byte = bytes[(*at)++];
        number |= (NSUInteger)(byte & 0x7F) << shift;
        shift += 7;
    } while (byte & 0x80);
    return number;
}

/// The next edit, the reader moved past it. An edit is kept as the gap since the end of the one before, its length and
/// the length of its text.
static TSRegexSplice TSReadSplice(const uint8_t *bytes, TSRegexSpliceReader *reader)
{
    TSRegexSplice splice;
    splice.location = reader->previousEnd + TSReadNumber(bytes, &reader->byte);
    splice.length = TSReadNumber(bytes, &reader->byte);
    splice.textLength = TSReadNumber(bytes, &reader->byte);
    splice.textStart = reader->textStart;
    reader->previousEnd = splice.location + splice.length;
    reader->textStart += splice.textLength;
    reader->edits++;
    return splice;
}

@implementation TSRegexEditList {
    NSMutableData *_records;        // the edits, as TSReadSplice reads them
    TSRegexSpliceReader _written;   // where writing stands
    NSMutableString *_texts;        // the texts of all edits, one after another
    NSMutableData *_closedRanges;   // TSRegexClosedRange records
}

- (instancetype)initWithString:(NSString *)string
{
    if ((self = [super init])) {
        _originalString = [string copy];
        _records = [NSMutableData data];
        _texts = [NSMutableString string];
        _closedRanges = [NSMutableData data];
    }
    return self;
}

- (NSUInteger)numberOfEdits
{
    return _written.edits;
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
    NSParameterAssert(range.location >= _written.previousEnd);
    TSAppendNumber(_records, range.location - _written.previousEnd);
    TSAppendNumber(_records, range.length);
    TSAppendNumber(_records, text.length);
    _written.byte = _records.length;
    _written.previousEnd = NSMaxRange(range);
    _written.textStart += text.length;
    _written.edits++;
    [_texts appendString:text];
}

- (void)closeSearchRange:(NSRange)searchRange
{
    TSRegexClosedRange closed = {searchRange, _written};
    [_closedRanges appendBytes:&closed length:sizeof closed];
}

/// The characters of `span` of the original text with the edits from `from` up to `end` edits made in it; they all
/// lie in `span`. The new length is known beforehand, so the characters are copied once into a buffer of that size.
/// Nil when cancelled, and nil with the error when there is no memory for it.
- (nullable NSString *)stringOfSpan:(NSRange)span from:(TSRegexSpliceReader)from to:(NSUInteger)end
                       cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled steps:(NSUInteger *)steps error:(NSError **)error
{
    const uint8_t *bytes = _records.bytes;
    NSInteger length = (NSInteger)span.length;
    TSRegexSpliceReader reader = from;
    while (reader.edits < end) {
        if (TSAskNowAndThen(isCancelled, steps))
            return nil;
        length += TSSpliceDelta(TSReadSplice(bytes, &reader));
    }
    if (length <= 0)
        return @"";
    // The memory is not taken for work that is no longer wanted.
    if (TSAskNow(isCancelled))
        return nil;
    unichar *buffer = TSRegexEditListAllocate((size_t)length * sizeof(unichar));
    if (!buffer) {
        if (error)
            *error = TSNoMemoryError();
        return nil;
    }
    NSString *original = self.originalString;
    NSUInteger written = 0, read = span.location;
    reader = from;
    while (reader.edits < end) {
        if (TSAskNowAndThen(isCancelled, steps)) {
            TSRegexEditListFree(buffer);
            return nil;
        }
        TSRegexSplice splice = TSReadSplice(bytes, &reader);
        [original getCharacters:buffer + written range:NSMakeRange(read, splice.location - read)];
        written += splice.location - read;
        [_texts getCharacters:buffer + written range:NSMakeRange(splice.textStart, splice.textLength)];
        written += splice.textLength;
        read = splice.location + splice.length;
    }
    [original getCharacters:buffer + written range:NSMakeRange(read, NSMaxRange(span) - read)];
    return [[NSString alloc] initWithCharactersNoCopy:buffer length:(NSUInteger)length freeWhenDone:YES];
}

/// Whether the edits of the closed search range `range`, read from `from` up to `end` edits, change its characters,
/// found without building its new text. `before` reads the original text and `after` the pooled texts.
- (TSRegexRangeChange)changeOfRange:(NSRange)range from:(TSRegexSpliceReader)from to:(NSUInteger)end
                             before:(CFStringInlineBuffer *)before after:(CFStringInlineBuffer *)after
                       cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled steps:(NSUInteger *)steps units:(NSUInteger *)units
{
    const uint8_t *bytes = _records.bytes;
    // Each edit by itself: does it put back the very characters it takes out?
    NSInteger delta = 0;
    BOOL eachKeeps = YES;
    TSRegexSpliceReader reader = from;
    while (reader.edits < end) {
        if (TSAskNowAndThen(isCancelled, steps))
            return TSRegexRangeCancelled;
        TSRegexSplice splice = TSReadSplice(bytes, &reader);
        delta += TSSpliceDelta(splice);
        if (!eachKeeps)
            continue;
        if (splice.length != splice.textLength) {
            eachKeeps = NO;
            continue;
        }
        TSRegexRangeChange same = TSCompareUnits(before, splice.location, after, splice.textStart, splice.length, isCancelled, units);
        if (same == TSRegexRangeCancelled)
            return TSRegexRangeCancelled;
        eachKeeps = same == TSRegexRangeKept;
    }
    if (eachKeeps)
        return TSRegexRangeKept;
    if (delta != 0)
        return TSRegexRangeChanged;
    // Edits that change characters, one making up for another, can still give the range back as it was: its new
    // characters, in order, are compared with its old ones, unit by unit.
    NSUInteger compared = range.location; // the old character that the next new one is compared with
    NSUInteger read = range.location;     // the next character of the original text that the edits keep
    reader = from;
    while (reader.edits < end) {
        if (TSAskNowAndThen(isCancelled, steps))
            return TSRegexRangeCancelled;
        TSRegexSplice splice = TSReadSplice(bytes, &reader);
        // A kept stretch still in its place is itself: it is passed over, not read.
        if (read != compared) {
            TSRegexRangeChange kept = TSCompareUnits(before, read, before, compared, splice.location - read, isCancelled, units);
            if (kept != TSRegexRangeKept)
                return kept;
        }
        compared += splice.location - read;
        TSRegexRangeChange put = TSCompareUnits(after, splice.textStart, before, compared, splice.textLength, isCancelled, units);
        if (put != TSRegexRangeKept)
            return put;
        compared += splice.textLength;
        read = splice.location + splice.length;
    }
    // The lengths came out even, so what follows the last edit is in its place.
    return TSRegexRangeKept;
}

/// Whether the edits change the characters of any closed search range.
- (TSRegexRangeChange)changeOfAllRangesAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled steps:(NSUInteger *)steps
{
    NSString *original = self.originalString;
    CFStringInlineBuffer before, after;
    CFStringInitInlineBuffer((__bridge CFStringRef)original, &before, CFRangeMake(0, (CFIndex)original.length));
    CFStringInitInlineBuffer((__bridge CFStringRef)_texts, &after, CFRangeMake(0, (CFIndex)_texts.length));
    const TSRegexClosedRange *closed = self.closedRanges;
    TSRegexSpliceReader start = {0, 0, 0, 0};
    NSUInteger units = 0;
    for (NSUInteger index = 0; index < self.numberOfClosedRanges; index++) {
        TSRegexRangeChange change = [self changeOfRange:closed[index].range from:start to:closed[index].end.edits before:&before after:&after
                                           cancellation:isCancelled steps:steps units:&units];
        if (change != TSRegexRangeKept)
            return change;
        start = closed[index].end;
    }
    return TSRegexRangeKept;
}

- (nullable NSString *)editedStringAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled error:(NSError **)error
{
    NSUInteger steps = 0;
    TSRegexRangeChange change = [self changeOfAllRangesAskingCancellation:isCancelled steps:&steps];
    if (change == TSRegexRangeCancelled)
        return nil;
    if (change == TSRegexRangeKept)
        return self.originalString;
    TSRegexSpliceReader start = {0, 0, 0, 0};
    return [self stringOfSpan:NSMakeRange(0, self.originalString.length) from:start to:_written.edits cancellation:isCancelled steps:&steps error:error];
}

- (nullable NSArray<TSRegexFindReplacement *> *)changedSearchRangesAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
                                                                                 error:(NSError **)error
{
    NSMutableArray<TSRegexFindReplacement *> *changes = [NSMutableArray array];
    NSString *original = self.originalString;
    CFStringInlineBuffer before, after;
    CFStringInitInlineBuffer((__bridge CFStringRef)original, &before, CFRangeMake(0, (CFIndex)original.length));
    CFStringInitInlineBuffer((__bridge CFStringRef)_texts, &after, CFRangeMake(0, (CFIndex)_texts.length));
    const TSRegexClosedRange *closed = self.closedRanges;
    TSRegexSpliceReader start = {0, 0, 0, 0};
    NSUInteger steps = 0, units = 0;
    for (NSUInteger index = 0; index < self.numberOfClosedRanges; index++) {
        NSRange range = closed[index].range;
        TSRegexSpliceReader end = closed[index].end;
        // Edits that give back the very characters of the range change nothing, and the range is not handed on.
        TSRegexRangeChange change = [self changeOfRange:range from:start to:end.edits before:&before after:&after cancellation:isCancelled steps:&steps units:&units];
        if (change == TSRegexRangeCancelled)
            return nil;
        if (change == TSRegexRangeChanged) {
            NSString *text = [self stringOfSpan:range from:start to:end.edits cancellation:isCancelled steps:&steps error:error];
            if (!text)
                return nil;
            [changes addObject:[[TSRegexFindReplacement alloc] initWithRange:range string:(NSString *)text]];
        }
        start = end;
    }
    return changes;
}

- (nullable NSArray<NSValue *> *)searchRangesAfterEditsAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    NSMutableArray<NSValue *> *ranges = [NSMutableArray arrayWithCapacity:self.numberOfClosedRanges];
    const TSRegexClosedRange *closed = self.closedRanges;
    const uint8_t *bytes = _records.bytes;
    NSInteger before = 0; // the length change of the edits in the ranges before this one
    TSRegexSpliceReader reader = {0, 0, 0, 0};
    NSUInteger steps = 0;
    for (NSUInteger index = 0; index < self.numberOfClosedRanges; index++) {
        NSInteger inside = 0;
        while (reader.edits < closed[index].end.edits) {
            if (TSAskNowAndThen(isCancelled, &steps))
                return nil;
            inside += TSSpliceDelta(TSReadSplice(bytes, &reader));
        }
        NSRange range = closed[index].range;
        [ranges addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)((NSInteger)range.location + before),
                                                              (NSUInteger)((NSInteger)range.length + inside))]];
        before += inside;
    }
    return ranges;
}

- (nullable NSData *)lengthChangesAskingCancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled
{
    NSMutableData *changes = [NSMutableData data];
    const uint8_t *bytes = _records.bytes;
    TSRegexSpliceReader reader = {0, 0, 0, 0};
    NSUInteger steps = 0;
    while (reader.edits < _written.edits) {
        if (TSAskNowAndThen(isCancelled, &steps))
            return nil;
        TSRegexSplice splice = TSReadSplice(bytes, &reader);
        NSInteger delta = TSSpliceDelta(splice);
        if (delta == 0)
            continue;
        TSRegexMatchEdit change = {splice.location, splice.length, delta};
        [changes appendBytes:&change length:sizeof change];
    }
    return changes;
}

@end

@implementation TSRegexReplaceAllResult {
    NSData *_shiftBefore; // NSInteger per length change: the sum of the deltas before it
}

- (nullable instancetype)initWithEdits:(TSRegexEditList *)edits inSelection:(BOOL)inSelection
                          cancellation:(nullable BOOL (NS_NOESCAPE ^)(void))isCancelled error:(NSError **)error
{
    if (!(self = [super init]))
        return nil;
    NSArray<TSRegexFindReplacement *> *replacements = [edits changedSearchRangesAskingCancellation:isCancelled error:error];
    if (!replacements)
        return nil;
    _replacements = replacements;
    _numberOfMatches = edits.numberOfEdits;
    if (inSelection) {
        NSArray<NSValue *> *selectedRanges = [edits searchRangesAfterEditsAskingCancellation:isCancelled];
        if (!selectedRanges)
            return nil;
        _selectedRanges = selectedRanges;
    }
    NSData *matchEdits = [edits lengthChangesAskingCancellation:isCancelled];
    if (!matchEdits)
        return nil;
    _matchEdits = matchEdits;
    NSUInteger count = _matchEdits.length / sizeof(TSRegexMatchEdit);
    const TSRegexMatchEdit *changes = _matchEdits.bytes;
    NSMutableData *sums = [NSMutableData dataWithLength:count * sizeof(NSInteger)];
    NSInteger *sum = sums.mutableBytes, total = 0;
    NSUInteger steps = 0;
    for (NSUInteger i = 0; i < count; i++) {
        if (TSAskNowAndThen(isCancelled, &steps))
            return nil;
        sum[i] = total;
        total += changes[i].delta;
    }
    _shiftBefore = sums;
    return self;
}

- (NSUInteger)locationByFollowingEdits:(NSUInteger)location
{
    NSData *data = self.matchEdits;
    NSUInteger count = data.length / sizeof(TSRegexMatchEdit);
    if (count == 0)
        return location;
    const TSRegexMatchEdit *changes = data.bytes;
    const NSInteger *shiftBefore = _shiftBefore.bytes;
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
