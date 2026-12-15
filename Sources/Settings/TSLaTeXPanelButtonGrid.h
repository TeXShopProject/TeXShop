// SPDX-License-Identifier: GPL-2.0-or-later
// The buttons of one group of the LaTeX Panel in Settings › LaTeX Panel: in the places and sizes the panel gives them
// (TSLaTeXPanelLayout), with their pictures or titles, a dot in the top left corner of a button changed from the
// default, a triangle there for a button of the user's, and the chevron of a button with other shapes. A click or the
// arrow keys choose a button; nothing is inserted. The custom buttons can be dragged to another place, and their empty
// places, drawn dashed, add a button; so do the empty places of the other pages that can take one, and a button of the
// user's in one of them can be dragged to another.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The identifier of the view of a button, also the target of the settings search: latexpanel.button.<ID>.
FOUNDATION_EXPORT NSString *TSLaTeXPanelButtonViewIdentifier(NSString *buttonIdentifier);

/// How one button is shown in the grid.
@interface TSLaTeXPanelGridItem : NSObject
/// `shapeCount`: the usable shapes; `listedShapeCount`: every shape the button lists, drafts too (the rows of its shapes).
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title pictureName:(nullable NSString *)pictureName
				accessibilityLabel:(NSString *)accessibilityLabel changed:(BOOL)changed shapeCount:(NSUInteger)shapeCount
				  listedShapeCount:(NSUInteger)listedShapeCount enabled:(BOOL)enabled;
/// The same, with what the tooltip and VoiceOver tell after the name (nil for nothing), whether it is a button of the
/// user's (a triangle), and whether it can be dragged to an empty place of its page.
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title pictureName:(nullable NSString *)pictureName
				accessibilityLabel:(NSString *)accessibilityLabel help:(nullable NSString *)help changed:(BOOL)changed
						userButton:(BOOL)userButton movable:(BOOL)movable shapeCount:(NSUInteger)shapeCount
				  listedShapeCount:(NSUInteger)listedShapeCount enabled:(BOOL)enabled NS_DESIGNATED_INITIALIZER;
/// The same with no draft: as many shapes listed as usable.
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title pictureName:(nullable NSString *)pictureName
				accessibilityLabel:(NSString *)accessibilityLabel changed:(BOOL)changed shapeCount:(NSUInteger)shapeCount
						   enabled:(BOOL)enabled;
- (instancetype)init NS_UNAVAILABLE;
@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSString *title;
@property (readonly, copy, nullable) NSString *pictureName;
@property (readonly, copy) NSString *accessibilityLabel;
/// What the tooltip shows after the name, and VoiceOver tells as help: what the button is for, and its state.
@property (readonly, copy, nullable) NSString *help;
/// Changed from the button TeXShop comes with: a dot.
@property (readonly, getter=isChanged) BOOL changed;
/// A button of the user's: a triangle.
@property (readonly, getter=isUserButton) BOOL userButton;
/// A button of the user's in an empty place, which can be dragged to another of its page.
@property (readonly, getter=isMovable) BOOL movable;
/// Usable shapes: two or more have a chevron.
@property (readonly) NSUInteger shapeCount;
/// The shapes listed, drafts too: what VoiceOver tells as the number of shapes, as the list of shapes shows them.
@property (readonly) NSUInteger listedShapeCount;
/// A button with only drafts is shown dimmed (it can still be chosen here).
@property (readonly, getter=isEnabled) BOOL enabled;
@end

@class TSLaTeXPanelButtonGrid;

@protocol TSLaTeXPanelButtonGridDelegate <NSObject>
- (void)grid:(TSLaTeXPanelButtonGrid *)grid didChooseButton:(NSString *)identifier;
/// An empty place of the custom buttons was clicked.
- (void)gridDidAskToAddButton:(TSLaTeXPanelButtonGrid *)grid;
/// A custom button was dragged from one place to another (places in the list of the buttons shown).
- (void)grid:(TSLaTeXPanelButtonGrid *)grid moveButtonAtIndex:(NSUInteger)from toIndex:(NSUInteger)to;
@optional
/// An empty place of a page that can take a button was clicked (its tag).
- (void)grid:(TSLaTeXPanelButtonGrid *)grid addButtonAtTag:(NSInteger)tag;
/// A button of the user's was dragged to an empty place of its page.
- (void)grid:(TSLaTeXPanelButtonGrid *)grid moveButton:(NSString *)identifier toTag:(NSInteger)tag;
/// The VoiceOver actions of a button, asked for each time.
- (NSArray<NSAccessibilityCustomAction *> *)grid:(TSLaTeXPanelButtonGrid *)grid accessibilityActionsOfButton:(NSString *)identifier;
@end

/// One place of the grid: a button, or an empty place that adds one.
@interface TSLaTeXPanelGridCell : NSView
@property (readonly, nullable) TSLaTeXPanelGridItem *item;
/// The tag of an empty place of a page that adds a button there; NSNotFound for a button and for an empty place of
/// the custom buttons.
@property (readonly) NSInteger emptyTag;
@property (readonly, getter=isSelected) BOOL selected;
@end

@interface TSLaTeXPanelButtonGrid : NSView

@property (weak, nullable) id<TSLaTeXPanelButtonGridDelegate> delegate;

/// Shows the buttons of a group. `places` has, row by row from the top left, the item of each place, an NSNumber of
/// its tag for an empty place that adds a button there, or NSNull for a place with nothing; with `emptyPlaces`, the
/// places after the items (of the custom buttons) are empty places that add a button. Every cell is `cellSize`, 4
/// points apart.
- (void)showItems:(NSArray *)places rows:(NSInteger)rows columns:(NSInteger)columns cellSize:(NSSize)cellSize
	  emptyPlaces:(BOOL)emptyPlaces reorderable:(BOOL)reorderable fixedWidth:(BOOL)fixedWidth;

@property (nonatomic, copy, nullable) NSString *selectedIdentifier;
@property (readonly, copy) NSArray<TSLaTeXPanelGridCell *> *cells;
- (nullable TSLaTeXPanelGridCell *)cellOfButton:(NSString *)identifier;
/// The empty places that add a button.
@property (readonly) NSUInteger emptyPlaceCount;

/// Moves the choice as an arrow key does (dx, dy of -1, 0 or 1); for checks.
- (void)moveSelectionByColumns:(NSInteger)dx rows:(NSInteger)dy;
/// What a click on a cell does; for checks.
- (void)clickCell:(TSLaTeXPanelGridCell *)cell;
/// What dragging a button of the user's onto a cell does; for checks.
- (void)dragCell:(TSLaTeXPanelGridCell *)cell onto:(nullable TSLaTeXPanelGridCell *)target;
/// The cell of an empty place of a page; for checks.
- (nullable TSLaTeXPanelGridCell *)cellOfEmptyTag:(NSInteger)tag;
/// The top left corner where a cell shows its dot or triangle, in the cell's flipped coordinates.
@property (class, readonly) NSRect markRect;

@end

NS_ASSUME_NONNULL_END
