// Swap Views in the source (#83).
//
// A part of the split source is found again at the same place when it changes places with the other
// part: what can be seen of it from its left, as the rounded corners of the window and the band under
// the toolbar give the parts insets by their place.
//
// A source that is not split shows one of two views of its text, each with the line at its top, how far
// it is scrolled sideways and its selection, kept as they were just before the view was hidden. The
// first time, the other view starts from what is shown. Editing the text while a view is hidden moves
// what it keeps along with the text, as the text moves.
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

// Where a place in the text goes when the characters in edited, which were changed in length, replaced
// others: after them it moves along, and in the text replaced it goes to its start.
static NSUInteger TSSourceIndexAfterEdit(NSUInteger index, NSRange edited, NSInteger change)
{
    NSUInteger oldEnd = (NSUInteger)MAX(0, (NSInteger)NSMaxRange(edited) - change);
    if (index >= oldEnd)
        return (NSUInteger)MAX(0, (NSInteger)index + change);
    if (index > edited.location)
        return edited.location;
    return index;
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
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver: self];
}

// The text changed while this view was hidden.
- (void)textEdited: (NSNotification *)notification
{
    NSTextStorage *storage = notification.object;
    if (storage != _storage || ! (storage.editedMask & NSTextStorageEditedCharacters))
        return;
    NSRange edited = storage.editedRange;
    NSInteger change = storage.changeInLength;
    _top = TSSourceIndexAfterEdit(_top, edited, change);
    NSMutableArray<NSValue *> *selection = [NSMutableArray arrayWithCapacity: _selection.count];
    for (NSValue *value in _selection) {
        NSRange range = value.rangeValue;
        NSUInteger start = TSSourceIndexAfterEdit(range.location, edited, change);
        NSUInteger end = MAX(start, TSSourceIndexAfterEdit(NSMaxRange(range), edited, change));
        [selection addObject: [NSValue valueWithRange: NSMakeRange(start, end - start)]];
    }
    _selection = selection;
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

    // The other view comes back, unless it was kept for another text, as before the document was reverted.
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
}
@end
