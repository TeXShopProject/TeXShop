// Where ⌘← goes: the LineStartMove setting of Settings › Editor › Typing, read by the source and the Experiment
// source (TSTextView.h) and shown by Settings.
#import <Foundation/Foundation.h>

@class NSTextView;

NS_ASSUME_NONNULL_BEGIN

extern NSString *LineStartMoveKey;

typedef NS_ENUM(NSInteger, TSLineStartMove) {
    TSLineStartMoveLineStart = 0,       // The start of the line, as AppKit moves.
    TSLineStartMoveIndentFirst = 1,     // The end of the indent, then the start of the line.
    TSLineStartMoveIndentToggle = 2,    // The end of the indent and the start of the line in turn.
};

/// The LineStartMove setting as it is used: TSLineStartMoveLineStart unless it is the integer 1 or 2 (not a
/// fraction, a Boolean or a string).
static inline TSLineStartMove TSLineStartMoveInDefaults(NSUserDefaults *defaults)
{
    id value = [defaults objectForKey:LineStartMoveKey];
    if (![value isKindOfClass:NSNumber.class])
        return TSLineStartMoveLineStart;
    CFNumberRef number = (__bridge CFNumberRef)value;
    if (CFGetTypeID(number) != CFNumberGetTypeID() || CFNumberIsFloatType(number))
        return TSLineStartMoveLineStart;
    NSInteger move = [(NSNumber *)value integerValue];
    return (move == TSLineStartMoveIndentFirst || move == TSLineStartMoveIndentToggle) ? (TSLineStartMove)move : TSLineStartMoveLineStart;
}

/// Runs AppKit's move to the start of the line (moveAsAppKit), then moves the start of the selection to the end of
/// the indent as LineStartMove chooses. The source and the Experiment source call it for ⌘← and Shift-⌘←.
void TSMoveToStartOfLine(NSTextView *textView, BOOL extending, void (NS_NOESCAPE ^moveAsAppKit)(void));

NS_ASSUME_NONNULL_END
