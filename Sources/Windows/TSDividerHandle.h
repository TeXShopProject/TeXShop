// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN

/// The place over a horizontal line where the pointer takes the line to drag it up and down, for two parts of a window
/// that are laid out with frames and not by a split view. It draws nothing: the line is its owner's, and so are the
/// limits of the drag. The macro editor has one over the line below the contents.
NS_SWIFT_NAME(DividerHandle)
@interface TSDividerHandle : NSView

/// `position` gives where the line is, in points upward from any fixed place, when a drag begins; `move` takes where
/// the pointer has brought it since, as often as the pointer moves.
- (instancetype)initWithFrame:(NSRect)frame position:(CGFloat (^)(void))position move:(void (^)(CGFloat position))move NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
