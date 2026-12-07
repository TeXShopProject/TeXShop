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
/// Nil when there is no memory for it.
- (nullable NSString *)stringOfSpan:(NSRange)span from:(TSRegexSpliceReader)from to:(NSUInteger)end
{
    const uint8_t *bytes = _records.bytes;
    NSInteger length = (NSInteger)span.length;
    TSRegexSpliceReader reader = from;
    while (reader.edits < end)
        length += TSSpliceDelta(TSReadSplice(bytes, &reader));
    if (length <= 0)
        return @"";
    unichar *buffer = TSRegexEditListAllocate((size_t)length * sizeof(unichar));
    if (!buffer)
        return nil;
    NSString *original = self.originalString;
    NSUInteger written = 0, read = span.location;
    reader = from;
    while (reader.edits < end) {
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

- (BOOL)changesCharacters
{
    const uint8_t *bytes = _records.bytes;
    NSString *original = self.originalString;
    CFStringInlineBuffer before, after;
    CFStringInitInlineBuffer((__bridge CFStringRef)original, &before, CFRangeMake(0, (CFIndex)original.length));
    CFStringInitInlineBuffer((__bridge CFStringRef)_texts, &after, CFRangeMake(0, (CFIndex)_texts.length));
    TSRegexSpliceReader reader = {0, 0, 0, 0};
    while (reader.edits < _written.edits) {
        TSRegexSplice splice = TSReadSplice(bytes, &reader);
        if (splice.length != splice.textLength)
            return YES;
        for (NSUInteger k = 0; k < splice.length; k++)
            if (CFStringGetCharacterFromInlineBuffer(&before, (CFIndex)(splice.location + k)) != CFStringGetCharacterFromInlineBuffer(&after, (CFIndex)(splice.textStart + k)))
                return YES;
    }
    return NO;
}

- (nullable NSString *)editedStringWithError:(NSError **)error
{
    if (!self.changesCharacters)
        return self.originalString;
    TSRegexSpliceReader start = {0, 0, 0, 0};
    NSString *edited = [self stringOfSpan:NSMakeRange(0, self.originalString.length) from:start to:_written.edits];
    if (!edited && error)
        *error = TSNoMemoryError();
    return edited;
}

- (nullable NSArray<TSRegexFindReplacement *> *)changedSearchRangesWithError:(NSError **)error
{
    NSMutableArray<TSRegexFindReplacement *> *changes = [NSMutableArray array];
    const TSRegexClosedRange *closed = self.closedRanges;
    const uint8_t *bytes = _records.bytes;
    TSRegexSpliceReader start = {0, 0, 0, 0};
    for (NSUInteger index = 0; index < self.numberOfClosedRanges; index++) {
        NSRange range = closed[index].range;
        TSRegexSpliceReader end = closed[index].end;
        if (end.edits > start.edits) {
            NSInteger delta = 0;
            TSRegexSpliceReader reader = start;
            while (reader.edits < end.edits)
                delta += TSSpliceDelta(TSReadSplice(bytes, &reader));
            NSString *text = [self stringOfSpan:range from:start to:end.edits];
            if (!text) {
                if (error)
                    *error = TSNoMemoryError();
                return nil;
            }
            // Edits that give back the very characters of the range change nothing, and the range is not handed on.
            BOOL same = delta == 0 && [self.originalString compare:(NSString *)text options:NSLiteralSearch range:range] == NSOrderedSame;
            if (!same)
                [changes addObject:[[TSRegexFindReplacement alloc] initWithRange:range string:(NSString *)text]];
        }
        start = end;
    }
    return changes;
}

- (NSArray<NSValue *> *)searchRangesAfterEdits
{
    NSMutableArray<NSValue *> *ranges = [NSMutableArray arrayWithCapacity:self.numberOfClosedRanges];
    const TSRegexClosedRange *closed = self.closedRanges;
    const uint8_t *bytes = _records.bytes;
    NSInteger before = 0; // the length change of the edits in the ranges before this one
    TSRegexSpliceReader reader = {0, 0, 0, 0};
    for (NSUInteger index = 0; index < self.numberOfClosedRanges; index++) {
        NSInteger inside = 0;
        while (reader.edits < closed[index].end.edits)
            inside += TSSpliceDelta(TSReadSplice(bytes, &reader));
        NSRange range = closed[index].range;
        [ranges addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)((NSInteger)range.location + before),
                                                              (NSUInteger)((NSInteger)range.length + inside))]];
        before += inside;
    }
    return ranges;
}

- (NSData *)lengthChanges
{
    NSMutableData *changes = [NSMutableData data];
    const uint8_t *bytes = _records.bytes;
    TSRegexSpliceReader reader = {0, 0, 0, 0};
    while (reader.edits < _written.edits) {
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

- (nullable instancetype)initWithEdits:(TSRegexEditList *)edits inSelection:(BOOL)inSelection error:(NSError **)error
{
    if (!(self = [super init]))
        return nil;
    NSArray<TSRegexFindReplacement *> *replacements = [edits changedSearchRangesWithError:error];
    if (!replacements)
        return nil;
    _replacements = replacements;
    _numberOfMatches = edits.numberOfEdits;
    _selectedRanges = inSelection ? [edits searchRangesAfterEdits] : nil;
    _matchEdits = [edits lengthChanges];
    NSUInteger count = _matchEdits.length / sizeof(TSRegexMatchEdit);
    const TSRegexMatchEdit *changes = _matchEdits.bytes;
    NSMutableData *sums = [NSMutableData dataWithLength:count * sizeof(NSInteger)];
    NSInteger *sum = sums.mutableBytes, total = 0;
    for (NSUInteger i = 0; i < count; i++) {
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
