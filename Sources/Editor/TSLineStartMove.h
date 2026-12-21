// Where ⌘← goes: the LineStartMove setting of Settings › Editor › Typing, read by the source and the Experiment
// source (TSTextView.h) and shown by Settings.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *LineStartMoveKey;

typedef NS_ENUM(NSInteger, TSLineStartMove) {
    TSLineStartMoveLineStart = 0,       // The start of the line, as AppKit moves.
    TSLineStartMoveIndentFirst = 1,     // The end of the indent, then the start of the line.
    TSLineStartMoveIndentToggle = 2,    // The end of the indent and the start of the line in turn.
};

/// The LineStartMove setting as it is used: TSLineStartMoveLineStart when it is not one of the three.
static inline TSLineStartMove TSLineStartMoveInDefaults(NSUserDefaults *defaults)
{
    id value = [defaults objectForKey:LineStartMoveKey];
    if (![value isKindOfClass:NSNumber.class])
        return TSLineStartMoveLineStart;
    NSInteger move = [(NSNumber *)value integerValue];
    return (move == TSLineStartMoveIndentFirst || move == TSLineStartMoveIndentToggle) ? (TSLineStartMove)move : TSLineStartMoveLineStart;
}

NS_ASSUME_NONNULL_END
