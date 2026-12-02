// Swap Views in the source (#83).
//
// A part of the split source is found again at the same place when it changes places with the other
// part: what can be seen of it from its left, as the rounded corners of the window and the band under
// the toolbar give the parts insets by their place.
//
// A source that is not split shows one of two views of its text, each with the line at its top, how far
// it is scrolled sideways and its selection, kept as they were just before the view was hidden. The
// first time, the other view starts from what is shown. Editing the text while a view is hidden moves
// what it keeps along with the text, as the text moves, also when the text is replaced around it, as by
// Replace All or Revert.
//
// Included once, by TSDocument.m, and by the tests.
#import <Cocoa/Cocoa.h>
#import "TSPreviewSplitDivider.h"

// How far a part of the source is scrolled sideways, from the left of what can be seen of it.
static CGFloat TSSourcePartSeenLeft(NSScrollView *part)
{
    NSClipView *clip = part.contentView;
    return NSMinX(clip.bounds) + clip.contentInsets.left;
}

static void TSSourcePartScrollToSeenLeft(NSScrollView *part, CGFloat left)
{
    NSClipView *clip = part.contentView;
    NSRect bounds = clip.bounds;
    bounds.origin.x = left - clip.contentInsets.left;
    NSPoint target = [clip constrainBoundsRect: bounds].origin;
    if (fabs(target.x - NSMinX(clip.bounds)) < 0.5)
        return;
    target.y = NSMinY(clip.bounds);
    [clip scrollToPoint: target];
    [part reflectScrolledClipView: clip];
}


// The text around a place, to find the place again in text replaced around it.
static const NSUInteger TSSourceAnchorLength = 48;

// Where a place in the text goes when the characters in edited, which were changed in length, replaced
// others. A place inside the text replaced is found again by the text around it when that text is still there:
// several replacements made together, as by Replace All, or the whole text read again, as after
// Revert, report one edit from the first change to the last. Of the places where the text around it
// is found, the nearest one to where it was is taken; otherwise it goes to the start of the edit.
static NSUInteger TSSourceFindPlace(NSString *text, NSRange edited, NSInteger change, NSUInteger index,
    NSString *before, NSString *after)
{
    // After the edit it moves along, also where text was only added, and before it it stays.
    NSUInteger oldEnd = (NSUInteger)MAX(0, (NSInteger)NSMaxRange(edited) - change);
    if (index >= oldEnd)
        return (NSUInteger)MAX(0, (NSInteger)index + change);
    if (index <= edited.location)
        return index;
    NSUInteger length = text.length;
    NSUInteger start = edited.location >= before.length ? edited.location - before.length : 0;
    NSUInteger end = MIN(length, NSMaxRange(edited) + after.length);
    NSUInteger guess = MIN(index, NSMaxRange(edited));
    NSArray<NSArray *> *tries = @[@[[before stringByAppendingString: after], @(before.length)],
                                  @[after, @0], @[before, @(before.length)]];
    for (NSArray *try in tries) {
        NSString *wanted = try[0];
        NSUInteger offset = [try[1] unsignedIntegerValue];
        if (wanted.length < 8)
            continue;
        NSUInteger near = NSNotFound, best = NSUIntegerMax;
        // The nearest occurrence at or after the guess, and the nearest before it.
        NSUInteger from = MAX(start, MIN(guess >= offset ? guess - offset : 0, end));
        NSRange found = [text rangeOfString: wanted options: NSLiteralSearch range: NSMakeRange(from, end - from)];
        if (found.location != NSNotFound) {
            near = found.location + offset;
            best = near >= guess ? near - guess : guess - near;
        }
        NSUInteger upTo = MIN(end, from + wanted.length);
        if (upTo > start) {
            found = [text rangeOfString: wanted options: NSLiteralSearch | NSBackwardsSearch range: NSMakeRange(start, upTo - start)];
            if (found.location != NSNotFound) {
                NSUInteger place = found.location + offset;
                NSUInteger distance = place >= guess ? place - guess : guess - place;
                if (distance < best) {
                    near = place;
                    best = distance;
                }
            }
        }
        if (near != NSNotFound)
            return near;
    }
    return edited.location;
}

static NSString *TSSourceTextBefore(NSString *text, NSUInteger index)
{
    index = MIN(index, text.length);
    NSUInteger from = index >= TSSourceAnchorLength ? index - TSSourceAnchorLength : 0;
    return [text substringWithRange: NSMakeRange(from, index - from)];
}

static NSString *TSSourceTextAfter(NSString *text, NSUInteger index)
{
    index = MIN(index, text.length);
    return [text substringWithRange: NSMakeRange(index, MIN(TSSourceAnchorLength, text.length - index))];
}

@interface TSSourceOtherView : NSObject
- (void)switchTextView: (NSTextView *)textView;
@end

@implementation TSSourceOtherView
{
    BOOL _kept;
    NSUInteger _top;
    CGFloat _offset, _left;
    NSArray<NSValue *> *_selection;
    __weak NSTextStorage *_storage;
    // The text around the top and around both ends of each selected range, in that order.
    NSMutableArray<NSString *> *_around;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver: self];
}

// The text around the places kept, to find them again after an edit around them.
- (void)noteTextAround: (NSString *)text
{
    _around = [NSMutableArray array];
    NSMutableArray<NSNumber *> *places = [NSMutableArray arrayWithObject: @(_top)];
    for (NSValue *value in _selection) {
        [places addObject: @(value.rangeValue.location)];
        [places addObject: @(NSMaxRange(value.rangeValue))];
    }
    for (NSNumber *place in places) {
        [_around addObject: TSSourceTextBefore(text, place.unsignedIntegerValue)];
        [_around addObject: TSSourceTextAfter(text, place.unsignedIntegerValue)];
    }
}

- (NSUInteger)place: (NSUInteger)index number: (NSUInteger)number afterEdit: (NSRange)edited change: (NSInteger)change
    inText: (NSString *)text
{
    NSString *before = 2 * number + 1 < _around.count ? _around[2 * number] : @"";
    NSString *after = 2 * number + 1 < _around.count ? _around[2 * number + 1] : @"";
    return TSSourceFindPlace(text, edited, change, index, before, after);
}

// The text changed while this view was hidden.
- (void)textEdited: (NSNotification *)notification
{
    NSTextStorage *storage = notification.object;
    if (storage != _storage || ! (storage.editedMask & NSTextStorageEditedCharacters))
        return;
    NSRange edited = storage.editedRange;
    NSInteger change = storage.changeInLength;
    NSString *text = storage.string;
    _top = [self place: _top number: 0 afterEdit: edited change: change inText: text];
    NSMutableArray<NSValue *> *selection = [NSMutableArray arrayWithCapacity: _selection.count];
    NSUInteger number = 1;
    for (NSValue *value in _selection) {
        NSRange range = value.rangeValue;
        NSUInteger start = [self place: range.location number: number afterEdit: edited change: change inText: text];
        NSUInteger end = MAX(start, [self place: NSMaxRange(range) number: number + 1 afterEdit: edited change: change inText: text]);
        [selection addObject: [NSValue valueWithRange: NSMakeRange(start, end - start)]];
        number += 2;
    }
    _selection = selection;
    [self noteTextAround: text];
}

// The view shown and the other view change places. The text view and the keyboard stay as they are.
- (void)switchTextView: (NSTextView *)textView
{
    NSTextStorage *storage = textView.textStorage;
    NSScrollView *part = textView.enclosingScrollView;
    if (storage == nil || part == nil)
        return;
    CGFloat offset = 0;
    NSUInteger top = [TSPreviewSplitDivider topCharacterOfTextView: textView offset: &offset];
    CGFloat left = TSSourcePartSeenLeft(part);
    NSArray<NSValue *> *selection = textView.selectedRanges;

    // The other view comes back, unless it was kept for another text.
    if (_kept && storage == _storage && top != NSNotFound) {
        NSUInteger length = storage.length;
        NSMutableArray<NSValue *> *ranges = [NSMutableArray arrayWithCapacity: _selection.count];
        for (NSValue *value in _selection) {
            NSRange range = value.rangeValue;
            NSUInteger start = MIN(range.location, length);
            [ranges addObject: [NSValue valueWithRange: NSMakeRange(start, MIN(NSMaxRange(range), length) - start)]];
        }
        if (ranges.count > 0)
            [textView setSelectedRanges: ranges affinity: NSSelectionAffinityDownstream stillSelecting: NO];
        [TSPreviewSplitDivider scrollTextView: textView toCharacter: MIN(_top, length) offset: _offset];
        TSSourcePartScrollToSeenLeft(part, _left);
    }

    if (storage != _storage) {
        [[NSNotificationCenter defaultCenter] removeObserver: self name: NSTextStorageDidProcessEditingNotification object: nil];
        [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(textEdited:)
            name: NSTextStorageDidProcessEditingNotification object: storage];
    }
    _kept = top != NSNotFound;
    _top = top;
    _offset = offset;
    _left = left;
    _selection = selection;
    _storage = storage;
    [self noteTextAround: storage.string];
}
@end
