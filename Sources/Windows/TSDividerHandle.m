// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSDividerHandle.h"

@interface TSDividerHandle ()
@property (nonatomic, readonly, copy) CGFloat (^position)(void);
@property (nonatomic, readonly, copy) void (^move)(CGFloat position);
/// Where the line and the pointer (in the window) were when the drag began.
@property (nonatomic) CGFloat initialPosition;
@property (nonatomic) CGFloat initialPointer;
@end

@implementation TSDividerHandle

- (instancetype)initWithFrame:(NSRect)frame position:(CGFloat (^)(void))position move:(void (^)(CGFloat))move
{
    if (!(self = [super initWithFrame:frame]))
        return nil;
    _position = [position copy];
    _move = [move copy];
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilitySplitterRole;
    self.accessibilityOrientation = NSAccessibilityOrientationHorizontal;
    return self;
}

- (void)resetCursorRects
{
    [self addCursorRect:self.bounds cursor:NSCursor.resizeUpDownCursor];
}

- (BOOL)mouseDownCanMoveWindow
{
    return NO;
}

// The line can be dragged in a window behind others, without a click to bring it forward first.
- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    self.initialPosition = self.position();
    self.initialPointer = event.locationInWindow.y;
}

- (void)mouseDragged:(NSEvent *)event
{
    self.move(self.initialPosition + event.locationInWindow.y - self.initialPointer);
}

@end
