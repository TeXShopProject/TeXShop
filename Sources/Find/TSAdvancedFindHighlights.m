// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSAdvancedFindHighlights.h"
#import <objc/runtime.h>

static const void *TSAdvancedFindHighlightsKey = &TSAdvancedFindHighlightsKey;

/// The match with every group that took part: what an edit must not touch.
static NSRange TSHighlightExtent(NSRange match, const NSRange *_Nullable groups, NSUInteger groupCount)
{
    NSRange extent = match;
    for (NSUInteger k = 0; k < groupCount; k++)
        if (groups[k].location != NSNotFound)
            extent = NSUnionRange(extent, groups[k]);
    return extent;
}

static NSRange TSShiftedRange(NSRange range, NSInteger delta)
{
    if (range.location != NSNotFound)
        range.location = (NSUInteger)((NSInteger)range.location + delta);
    return range;
}

@interface TSAdvancedFindHighlights ()
- (instancetype)initWithTextStorage:(NSTextStorage *)storage NS_DESIGNATED_INITIALIZER;
@end

@implementation TSAdvancedFindHighlights {
    /// `groupCount` NSRanges for each match, in the order of the matches; nil without groups. Plain ranges, not
    /// objects: there may be hundreds of thousands of matches, and an edit moves all those after it.
    NSMutableData *_groupRanges;
    /// How far a group reaches at most before the start of its match, and for each match the end of the highlights that
    /// reach furthest among it and those before it (NSUIntegers). The matches are sorted by their start, but those of
    /// Multiple Replace may contain each other: with these, the matches that may show in a part of the text are found
    /// without visiting the others.
    NSUInteger _reachBefore;
    NSMutableData *_ends;
    /// Where edits took highlights away, in the edited text, to be drawn again once the edits are done;
    /// {NSNotFound, 0} if nowhere.
    NSRange _dropped;
}

+ (instancetype)highlightsForTextStorage:(NSTextStorage *)storage
{
    TSAdvancedFindHighlights *highlights = [self existingHighlightsForTextStorage:storage];
    if (!highlights) {
        highlights = [[TSAdvancedFindHighlights alloc] initWithTextStorage:storage];
        objc_setAssociatedObject(storage, TSAdvancedFindHighlightsKey, highlights, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return highlights;
}

+ (nullable instancetype)existingHighlightsForTextStorage:(NSTextStorage *)storage
{
    return objc_getAssociatedObject(storage, TSAdvancedFindHighlightsKey);
}

+ (NSColor *)color
{
    return NSColor.findHighlightColor;
}

+ (NSColor *)listColor
{
    return [NSColor.findHighlightColor colorWithAlphaComponent:0.45];
}

+ (NSColor *)matchTextColor
{
    return NSColor.blackColor;
}

+ (NSArray<NSColor *> *)groupColors
{
    NSArray<NSColor *> *base = @[NSColor.systemTealColor, NSColor.systemPinkColor, NSColor.systemPurpleColor, NSColor.systemOrangeColor, NSColor.systemBlueColor];
    NSMutableArray<NSColor *> *colors = [NSMutableArray array];
    for (NSColor *color in base)
        [colors addObject:[color colorWithAlphaComponent:0.35]];
    return colors;
}

- (instancetype)initWithTextStorage:(NSTextStorage *)storage
{
    if ((self = [super init])) {
        _textStorage = storage;
        _ranges = @[];
        _dropped = NSMakeRange(NSNotFound, 0);
        // Before the edit is processed: afterwards the text storage has widened the edited range to whole paragraphs
        // while fixing attributes, and every highlight in the paragraph would be dropped.
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(textStorageWillProcessEditing:)
                                                   name:NSTextStorageWillProcessEditingNotification object:storage];
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (NSArray<NSArray<NSValue *> *> *)groups
{
    NSUInteger count = self.groupCount;
    if (count == 0)
        return @[];
    const NSRange *groups = _groupRanges.bytes;
    NSMutableArray<NSArray<NSValue *> *> *all = [NSMutableArray arrayWithCapacity:self.ranges.count];
    for (NSUInteger i = 0; i < self.ranges.count; i++) {
        NSMutableArray<NSValue *> *own = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger k = 0; k < count; k++)
            [own addObject:[NSValue valueWithRange:groups[i * count + k]]];
        [all addObject:own];
    }
    return all;
}

- (void)setRanges:(NSArray<NSValue *> *)ranges
{
    [self setRanges:ranges groupRanges:[NSData data] groupCount:0];
}

- (void)setRanges:(NSArray<NSValue *> *)ranges groups:(NSArray<NSArray<NSValue *> *> *)groups
{
    NSParameterAssert(groups.count == 0 || groups.count == ranges.count);
    NSUInteger count = groups.count == ranges.count ? groups.firstObject.count : 0;
    NSMutableData *data = [NSMutableData dataWithCapacity:ranges.count * count * sizeof(NSRange)];
    for (NSArray<NSValue *> *own in count ? groups : @[]) {
        NSParameterAssert(own.count == count);
        for (NSUInteger k = 0; k < count; k++) {
            NSRange group = k < own.count ? own[k].rangeValue : NSMakeRange(NSNotFound, 0);
            [data appendBytes:&group length:sizeof group];
        }
    }
    [self setRanges:ranges groupRanges:data groupCount:count];
}

- (void)setRanges:(NSArray<NSValue *> *)ranges groupRanges:(NSData *)groupRanges groupCount:(NSUInteger)groupCount
{
    NSParameterAssert(groupRanges.length == ranges.count * groupCount * sizeof(NSRange));
    if (groupRanges.length != ranges.count * groupCount * sizeof(NSRange) || ranges.count == 0)
        groupCount = 0;
    NSRange old = self.span;
    _ranges = [ranges copy];
    _groupCount = groupCount;
    _groupRanges = groupCount ? [groupRanges mutableCopy] : nil;
    _reachBefore = 0;
    _ends = [NSMutableData dataWithLength:_ranges.count * sizeof(NSUInteger)];
    NSUInteger *ends = _ends.mutableBytes, furthest = 0, i = 0;
    const NSRange *groups = groupCount ? _groupRanges.bytes : NULL;
    for (NSValue *value in _ranges) {
        NSRange match = value.rangeValue;
        NSRange extent = TSHighlightExtent(match, groups ? groups + i * groupCount : NULL, groupCount);
        _reachBefore = MAX(_reachBefore, match.location - extent.location);
        furthest = MAX(furthest, NSMaxRange(extent));
        ends[i++] = furthest;
    }
    [self redisplayRange:old];
    [self redisplayRange:self.span];
}

- (void)removeAll
{
    self.ranges = @[];
}

/// From where the first highlight may start to where the furthest one ends, with their groups; {NSNotFound, 0} if none.
- (NSRange)span
{
    NSUInteger count = self.ranges.count;
    if (count == 0)
        return NSMakeRange(NSNotFound, 0);
    NSRange first = self.ranges.firstObject.rangeValue;
    NSUInteger start = first.location - MIN(_reachBefore, first.location);
    NSUInteger end = ((const NSUInteger *)_ends.bytes)[count - 1];
    return NSMakeRange(start, MAX(end, start) - start);
}

/// The first match that may show at `location` or after it: every match before it, with its groups, ends before.
- (NSUInteger)firstMatchReaching:(NSUInteger)location
{
    const NSUInteger *ends = _ends.bytes;
    NSUInteger low = 0, high = self.ranges.count;
    while (low < high) {
        NSUInteger middle = low + (high - low) / 2;
        if (ends[middle] <= location)
            low = middle + 1;
        else
            high = middle;
    }
    return low;
}

- (void)redisplayRange:(NSRange)range
{
    NSTextStorage *storage = self.textStorage;
    if (range.location == NSNotFound || !storage)
        return;
    NSRange all = NSIntersectionRange(range, NSMakeRange(0, storage.length));
    for (NSLayoutManager *layout in storage.layoutManagers)
        [layout invalidateDisplayForCharacterRange:all];
}

/// `range` of the text before an edit, in the edited text: moved if after the edit, else up to the edit's end too.
static NSRange TSRangeAfterEdit(NSRange range, NSRange edited, NSUInteger oldEnd, NSInteger delta)
{
    if (NSMaxRange(range) <= edited.location)
        return range;
    if (range.location >= oldEnd)
        return TSShiftedRange(range, delta);
    NSUInteger start = MIN(range.location, edited.location);
    NSUInteger end = NSMaxRange(range) > oldEnd ? (NSUInteger)((NSInteger)NSMaxRange(range) + delta) : NSMaxRange(edited);
    return NSMakeRange(start, MAX(end, start) - start);
}

/// Moves the ranges after an edit and drops the ones the edit touched, each match with its groups. The layout manager
/// redraws only around the edited text: where a dropped match or group lies beyond it (a match over lines, a group
/// outside its match), it is drawn again once the edits are done, before the window is drawn.
- (void)textStorageWillProcessEditing:(NSNotification *)notification
{
    NSTextStorage *storage = self.textStorage;
    if (!(storage.editedMask & NSTextStorageEditedCharacters))
        return;
    NSRange edited = storage.editedRange;
    NSInteger delta = storage.changeInLength;
    NSUInteger oldEnd = (NSUInteger)((NSInteger)NSMaxRange(edited) - delta); // end of the replaced text, before the edit
    if (_dropped.location != NSNotFound) // dropped by an earlier edit, still to be drawn
        _dropped = TSRangeAfterEdit(_dropped, edited, oldEnd, delta);
    if (self.ranges.count == 0)
        return;
    NSArray<NSValue *> *ranges = self.ranges;
    NSUInteger count = ranges.count, groupCount = self.groupCount;
    NSRange *groups = groupCount ? _groupRanges.mutableBytes : NULL;
    // The matches before `first` end before the edit with their groups and stay as they are.
    NSUInteger first = [self firstMatchReaching:edited.location];
    NSMutableArray<NSValue *> *moved = [NSMutableArray arrayWithCapacity:count];
    [moved addObjectsFromArray:[ranges subarrayWithRange:NSMakeRange(0, first)]];
    NSUInteger kept = first;
    _ends.length = first * sizeof(NSUInteger); // the ends before stay
    NSUInteger furthest = first > 0 ? ((const NSUInteger *)_ends.bytes)[first - 1] : 0;
    NSRange dropped = NSMakeRange(NSNotFound, 0);
    for (NSUInteger i = first; i < count; i++) {
        NSValue *value = ranges[i];
        NSRange match = value.rangeValue;
        NSRange *own = groups ? groups + i * groupCount : NULL;
        NSRange extent = TSHighlightExtent(match, own, groupCount);
        BOOL before = NSMaxRange(extent) <= edited.location, after = extent.location >= oldEnd;
        if (before || after) {
            if (after && delta != 0)
                value = [NSValue valueWithRange:TSShiftedRange(match, delta)];
            [moved addObject:value];
            if (groupCount) {
                NSRange *target = groups + kept * groupCount;
                if (target != own)
                    memmove(target, own, groupCount * sizeof(NSRange));
                if (after && delta != 0)
                    for (NSUInteger k = 0; k < groupCount; k++)
                        target[k] = TSShiftedRange(target[k], delta);
            }
            furthest = MAX(furthest, NSMaxRange(after ? TSShiftedRange(extent, delta) : extent));
            [_ends appendBytes:&furthest length:sizeof furthest];
            kept++;
        } else {
            NSRange place = TSRangeAfterEdit(extent, edited, oldEnd, delta);
            dropped = dropped.location == NSNotFound ? place : NSUnionRange(dropped, place);
        }
    }
    _ranges = moved;
    if (groupCount)
        _groupRanges.length = kept * groupCount * sizeof(NSRange);
    if (dropped.location == NSNotFound)
        return;
    BOOL scheduled = _dropped.location != NSNotFound;
    _dropped = scheduled ? NSUnionRange(_dropped, dropped) : dropped;
    if (!scheduled)
        [self redisplayDroppedLater];
}

/// The layout managers cannot draw again while the text storage processes the edit (they would lay out text they do
/// not know yet): after it, in the same pass of the run loop, before the window is drawn.
- (void)redisplayDroppedLater
{
    __weak TSAdvancedFindHighlights *weakSelf = self;
    CFRunLoopRef loop = CFRunLoopGetMain();
    CFRunLoopPerformBlock(loop, kCFRunLoopCommonModes, ^{
        TSAdvancedFindHighlights *highlights = weakSelf;
        NSTextStorage *storage = highlights.textStorage;
        if (!highlights || !storage)
            return;
        if (storage.editedMask != 0) { // inside another edit: after that one
            [highlights redisplayDroppedLater];
            return;
        }
        NSRange dropped = highlights->_dropped;
        highlights->_dropped = NSMakeRange(NSNotFound, 0);
        [highlights redisplayRange:dropped];
    });
    CFRunLoopWakeUp(loop);
}

/// Calls `piece` with each piece of the highlights that may show in `characters`, in drawing order, and the color of
/// the piece: that of the match where no group is (`isMatch`), else that of the last group over it.
- (void)enumeratePiecesInCharacterRange:(NSRange)characters
                             usingBlock:(void (NS_NOESCAPE ^)(NSRange range, NSColor *color, BOOL isMatch))piece
{
    NSArray<NSValue *> *ranges = self.ranges;
    NSUInteger groupCount = self.groupCount;
    const NSRange *groups = groupCount ? _groupRanges.bytes : NULL;
    NSColor *matchColor = TSAdvancedFindHighlights.color;
    NSArray<NSColor *> *groupColors = groupCount ? TSAdvancedFindHighlights.groupColors : @[];
    // Only the matches that may show here: from the first that reaches the drawn text to the last that starts before
    // its end, with the reach of the groups on both sides.
    NSUInteger last = NSMaxRange(characters) + _reachBefore;
    NSUInteger *ends = groupCount ? malloc((2 + 2 * groupCount) * sizeof(NSUInteger)) : NULL;
    for (NSUInteger i = [self firstMatchReaching:characters.location]; i < ranges.count; i++) {
        NSRange match = ranges[i].rangeValue;
        if (match.location >= last)
            break;
        if (groupCount == 0) {
            piece(match, matchColor, YES);
            continue;
        }
        // A group shows its color instead of the match's, and a group inside another its own: each piece between
        // two ends takes the color of the last group over it, or of the match.
        const NSRange *own = groups + i * groupCount;
        NSUInteger count = 0;
        ends[count++] = match.location;
        ends[count++] = NSMaxRange(match);
        for (NSUInteger k = 0; k < groupCount; k++)
            if (own[k].location != NSNotFound && own[k].length > 0) {
                ends[count++] = own[k].location;
                ends[count++] = NSMaxRange(own[k]);
            }
        for (NSUInteger a = 1; a < count; a++) // a handful of ends: insertion sort
            for (NSUInteger b = a; b > 0 && ends[b - 1] > ends[b]; b--) {
                NSUInteger swap = ends[b];
                ends[b] = ends[b - 1];
                ends[b - 1] = swap;
            }
        NSUInteger runStart = NSNotFound;
        NSColor *runColor = nil;
        for (NSUInteger e = 0; e + 1 < count; e++) {
            NSUInteger start = ends[e];
            if (start == ends[e + 1])
                continue;
            NSColor *color = NSLocationInRange(start, match) ? matchColor : nil;
            for (NSUInteger k = 0; k < groupCount; k++)
                if (own[k].location != NSNotFound && NSLocationInRange(start, own[k]))
                    color = groupColors[k % groupColors.count];
            if (color != runColor) {
                if (runColor)
                    piece(NSMakeRange(runStart, start - runStart), runColor, runColor == matchColor);
                runColor = color;
                runStart = start;
            }
        }
        if (runColor)
            piece(NSMakeRange(runStart, ends[count - 1] - runStart), runColor, runColor == matchColor);
    }
    free(ends);
}

/// The pieces of `range` outside the selection of the text view of `container`: the selection shows over a match. In a
/// PDF or in print, where no selection is drawn, all of `range`.
static void TSOutsideSelection(NSTextContainer *container, NSRange range, void (NS_NOESCAPE ^body)(NSRange piece))
{
    NSUInteger start = range.location;
    NSArray<NSValue *> *selection = NSGraphicsContext.currentContextDrawingToScreen ? container.textView.selectedRanges : @[];
    for (NSValue *value in selection) {
        NSRange selected = value.rangeValue;
        if (selected.length == 0 || NSMaxRange(selected) <= start)
            continue;
        if (selected.location >= NSMaxRange(range))
            break;
        if (selected.location > start)
            body(NSMakeRange(start, selected.location - start));
        start = NSMaxRange(selected);
    }
    if (start < NSMaxRange(range))
        body(NSMakeRange(start, NSMaxRange(range) - start));
}

+ (void)drawInLayoutManager:(NSLayoutManager *)layoutManager forGlyphRange:(NSRange)glyphRange atPoint:(NSPoint)origin
{
    NSTextStorage *storage = layoutManager.textStorage;
    TSAdvancedFindHighlights *highlights = storage ? [self existingHighlightsForTextStorage:storage] : nil;
    if (highlights.ranges.count == 0)
        return;
    NSRange characters = [layoutManager characterRangeForGlyphRange:glyphRange actualGlyphRange:NULL];
    NSTextContainer *container = [layoutManager textContainerForGlyphAtIndex:glyphRange.location effectiveRange:NULL];
    if (!container)
        return;
    void (^fill)(NSRange, NSColor *) = ^(NSRange range, NSColor *color) {
        range = NSIntersectionRange(range, characters);
        if (range.length == 0)
            return;
        [color setFill];
        NSRange glyphs = [layoutManager glyphRangeForCharacterRange:range actualCharacterRange:NULL];
        [layoutManager enumerateEnclosingRectsForGlyphRange:glyphs withinSelectedGlyphRange:NSMakeRange(NSNotFound, 0)
                                            inTextContainer:container usingBlock:^(NSRect rect, BOOL *stop) {
            NSRectFillUsingOperation(NSOffsetRect(rect, origin.x, origin.y), NSCompositingOperationSourceOver);
        }];
    };
    [NSGraphicsContext saveGraphicsState];
    [highlights enumeratePiecesInCharacterRange:characters usingBlock:^(NSRange range, NSColor *color, BOOL isMatch) {
        if (!isMatch)
            fill(range, color);
        else // opaque: the selection is left to show
            TSOutsideSelection(container, range, ^(NSRange piece) { fill(piece, color); });
    }];
    [NSGraphicsContext restoreGraphicsState];
}

/// The pieces of the matches (outside their groups and the selection) whose text shows in `matchTextColor`, as glyph
/// ranges within `glyphRange`, in order.
+ (NSArray<NSValue *> *)matchTextGlyphRangesInLayoutManager:(NSLayoutManager *)layoutManager forGlyphRange:(NSRange)glyphRange
{
    NSTextStorage *storage = layoutManager.textStorage;
    TSAdvancedFindHighlights *highlights = storage ? [self existingHighlightsForTextStorage:storage] : nil;
    if (highlights.ranges.count == 0 || glyphRange.length == 0)
        return @[];
    NSRange characters = [layoutManager characterRangeForGlyphRange:glyphRange actualGlyphRange:NULL];
    NSTextContainer *container = [layoutManager textContainerForGlyphAtIndex:glyphRange.location effectiveRange:NULL];
    if (!container)
        return @[];
    NSMutableIndexSet *glyphs = [NSMutableIndexSet indexSet];
    [highlights enumeratePiecesInCharacterRange:characters usingBlock:^(NSRange range, NSColor *color, BOOL isMatch) {
        if (!isMatch)
            return;
        TSOutsideSelection(container, NSIntersectionRange(range, characters), ^(NSRange piece) {
            [glyphs addIndexesInRange:NSIntersectionRange([layoutManager glyphRangeForCharacterRange:piece actualCharacterRange:NULL], glyphRange)];
        });
    }];
    NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
    [glyphs enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        [ranges addObject:[NSValue valueWithRange:range]];
    }];
    return ranges;
}

+ (void)drawGlyphsInLayoutManager:(NSLayoutManager *)layoutManager forGlyphRange:(NSRange)glyphRange
                          drawing:(void (NS_NOESCAPE ^)(NSRange glyphRange, BOOL matchText))drawGlyphs
{
    NSUInteger start = glyphRange.location;
    for (NSValue *value in [self matchTextGlyphRangesInLayoutManager:layoutManager forGlyphRange:glyphRange]) {
        NSRange match = value.rangeValue;
        if (match.location > start)
            drawGlyphs(NSMakeRange(start, match.location - start), NO);
        drawGlyphs(match, YES);
        start = NSMaxRange(match);
    }
    if (start < NSMaxRange(glyphRange) || glyphRange.length == 0)
        drawGlyphs(NSMakeRange(start, NSMaxRange(glyphRange) - start), NO);
}

+ (BOOL)showsMatchTextAtCharacterIndex:(NSUInteger)index inLayoutManager:(NSLayoutManager *)layoutManager
{
    if (index >= layoutManager.textStorage.length)
        return NO;
    NSRange glyphs = [layoutManager glyphRangeForCharacterRange:NSMakeRange(index, 1) actualCharacterRange:NULL];
    return [self matchTextGlyphRangesInLayoutManager:layoutManager forGlyphRange:glyphs].count > 0;
}

@end
