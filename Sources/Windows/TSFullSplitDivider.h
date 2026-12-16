// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSFullSplitDivider.h
 *
 * In the window that shows the source and the Preview side by side, remembers
 * how wide the source is, as a share of the window, whenever the user drags the
 * divider. The next time such a window opens, the divider goes back there. One
 * share is kept for all documents, and it belongs to the source whichever side
 * the source is on.
 *
 * Neither side can be dragged narrower than a minimum width. Dragged close to the
 * edge of the window, a side folds away, as the sidebar of a Finder window does;
 * the divider stays at the edge, from where it can be dragged out again. Folding
 * a side away is not remembered for other windows.
 *
 * Only public API: the split view gets no delegate. The minimum widths are
 * constraints on the two sides, and a side folds away by being hidden.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface TSFullSplitDivider : NSObject

// splitView holds the two sides; sourceView is the source, or a view inside it.
- (instancetype)initWithSplitView:(NSSplitView *)splitView sourceView:(NSView *)sourceView;
- (instancetype)init NS_UNAVAILABLE;

// Takes what the divider put into the window out again, on the main thread, when its document
// closes: the last reference to a closed document can go away on another thread (#107).
- (void)tearDown;

// Moves the divider to the remembered share. Nothing happens before the user
// has dragged a divider for the first time.
- (void)restore;

// A remembered share kept away from the edges, or 0 when there is none.
+ (CGFloat)usableFraction:(double)fraction;

// Whether the side of the source (YES) or of the Preview (NO) is folded away.
- (BOOL)isFolded:(BOOL)source;
// Opens the side of the source (YES) or of the Preview (NO) when it is folded away,
// as wide as it was before.
- (void)reveal:(BOOL)source;
// Folds the side of the source (YES) or of the Preview (NO) away.
- (void)fold:(BOOL)source;
// The source's share of the window before a side was folded away, or 0.
@property double openSourceFraction;

// Gives the keyboard to the side of the source (YES) or of the Preview (NO): called
// when the side that has it folds away.
@property (copy, nullable) void (^focusSide)(BOOL source);
// Called when a side folds away or opens again.
@property (copy, nullable) void (^foldChanged)(void);

@end

NS_ASSUME_NONNULL_END
