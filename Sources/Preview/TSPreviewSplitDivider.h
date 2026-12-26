// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSPreviewSplitDivider.h
 *
 * When the divider of a Preview window split into a top and a bottom part is
 * dragged, each part keeps the text at its top edge where it is: the top part
 * shows more or less below it, and the text of the bottom part moves with the
 * divider, like a sheet of paper laid over the lower part of a page.
 *
 * When the height of such a window changes, both parts also keep the text at
 * their top edges.
 *
 * With partFolded set, which the Preview and the source split into two parts set,
 * neither part can be dragged smaller than a minimum length. Dragged on toward the
 * edge, to less than half of that, the part shrinks away; let go there, it is folded
 * into the other part, which the owner does by unsplitting the window. Dragged back
 * before the button is released, the part opens again. Only public API: the split
 * view's delegate places the divider.
 */

#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>

NS_ASSUME_NONNULL_BEGIN

@interface TSPreviewSplitDivider : NSObject

- (instancetype)initWithSplitView:(NSSplitView *)splitView;
- (instancetype)init NS_UNAVAILABLE;

// Takes the divider's mark out of the window and stops following the split view, on the main thread,
// when its document closes: the last reference to a closed document can go away on another thread (#107).
- (void)tearDown;

// Called when the user lets go of the divider with a part shrunk away: the part, and the lengths
// of the two parts along the split (the band under the toolbar left out) when the drag started.
@property (copy, nullable) void (^partFolded)(NSView *part, NSArray<NSNumber *> *lengthsBefore);
// Called when the user starts dragging the divider, while both parts are still as they were.
@property (copy, nullable) void (^dragStarted)(void);

// The smallest length a part of the split view can be dragged to: less in a small window.
+ (CGFloat)minimumLengthInSplitView:(NSSplitView *)splitView;

// The first character at the top of the part of a text view that can be read (below the toolbar
// where the text runs under it), and how far that top is below the top of its line; NSNotFound
// when the text view shows nothing.
+ (NSUInteger)topCharacterOfTextView:(NSTextView *)textView offset:(CGFloat *)offset;
// Scrolls a text view so that a character is at the top of the part that can be read again,
// that far below the top of its line, as far as the text allows.
+ (void)scrollTextView:(NSTextView *)textView toCharacter:(NSUInteger)index offset:(CGFloat)offset;

// Whether the resize described by a split view notification comes from the user
// dragging a divider, and not from a window resize or from the program.
+ (BOOL)isDividerDrag:(NSNotification *)notification;

// Whether an event moves a divider held with the mouse button: a move of the mouse, or a change of
// pressure on a trackpad that senses it.
+ (BOOL)isDragEvent:(nullable NSEvent *)event;

// The last press of the mouse button in a window, which tells a divider drag from a resize
// that the program makes while the mouse is dragged elsewhere. TeXShop watches every press
// from launch on; a test tells it about one this way.
+ (void)noteMouseDown:(NSEvent *)event;
+ (void)notePressAt:(NSPoint)point inWindow:(nullable NSWindow *)window;

@end

// A view in a part of a split view that shows the source or pages: the colors it shows most, its
// background or its paper first, for the band of the divider beside it (#93).
@protocol TSSplitDividerColors
- (NSArray<NSColor *> *)splitDividerBackgroundColors;
@end

// Posted when a source or a Preview changes the colors it tells the divider beside it.
static NSString * const TSSplitDividerColorsDidChangeNotification = @"TSSplitDividerColorsDidChange";

// A view drawn over the parts of a split view that rounds off some of their corners by painting over
// them, as the mark of a divider does. The line along the part in use follows those corners.
@protocol TSPartCornerRounding <NSObject>
// Each corner it rounds off, in the coordinates of the window: the corner of the part, and the center of
// the circle that the rounding follows. None while the view is hidden or in no window.
- (void)enumerateRoundedCornersInWindow:(void (NS_NOESCAPE ^)(NSPoint corner, NSPoint center))block;
@end

// Drawn over the divider of a split view with two parts, so that it can be seen as on iPadOS and
// macOS: a band of a gray set apart from what the parts of the window show (the background of the source, the
// paper and the backdrop of the Preview, as the theme and the Appearance menu make them), the corners
// of the parts rounded off at its ends, and a grip in the middle.
// It takes no clicks: the split view under it still tracks the divider. Hidden while a part is
// folded away or hidden.
@interface TSSplitDividerMark : NSView <TSPartCornerRounding>
- (instancetype)initWithSplitView:(NSSplitView *)splitView;
- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
// Puts the mark over the divider again, or hides it.
- (void)place;
// Takes the mark out of the window for good when its divider goes: it no longer follows the split view.
- (void)takeAway;
// The gray of the band beside parts that show these colors, and that of the grip on it.
+ (NSColor *)bandColorBesideColors:(NSArray<NSColor *> *)colors;
// The band as it is drawn in a window of this appearance: the color of a dark window beside light parts (#124).
+ (NSColor *)bandColorBesideColors:(NSArray<NSColor *> *)colors inAppearance:(NSAppearance *)appearance;
+ (NSColor *)gripColorOnBand:(NSColor *)band;
// The colors the band of a split view's divider is set apart from: those of every part of the window's
// split around it, so that every divider in a window is of one gray (#114). Resolved in the current
// drawing appearance.
+ (NSArray<NSColor *> *)bandColorsBesideSplitView:(NSSplitView *)splitView;
@end

// Runs work with its context on the main thread: at once on it, or later from another thread. The context is
// retained for work, which releases it. This is how a divider or a document that goes away on another thread hands
// what it put into a window over to the main thread: nothing on the other thread may keep a reference to it after
// the handover, or the last one could go away there once the main thread is done (#107).
FOUNDATION_EXPORT void TSLetGoOnMainThread(void *context, dispatch_function_t work);
// The work for a block handed over as the context, retained (__bridge_retained): runs it and releases it.
FOUNDATION_EXPORT void TSRunHandedBlock(void *context);

NS_ASSUME_NONNULL_END
