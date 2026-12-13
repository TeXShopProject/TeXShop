// SPDX-License-Identifier: GPL-2.0-or-later
// The buttons of one group of the LaTeX Panel in Settings › LaTeX Panel: in the places and sizes the panel gives them
// (TSLaTeXPanelLayout), with their pictures or titles, a dot on a button changed from the default and the chevron of a
// button with other shapes. A click or the arrow keys choose a button; nothing is inserted. The custom buttons can be
// dragged to another place, and their empty places, drawn dashed, add a button.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The identifier of the view of a button, also the target of the settings search: latexpanel.button.<ID>.
FOUNDATION_EXPORT NSString *TSLaTeXPanelButtonViewIdentifier(NSString *buttonIdentifier);

/// How one button is shown in the grid.
@interface TSLaTeXPanelGridItem : NSObject
/// `shapeCount`: the usable shapes; `listedShapeCount`: every shape the button lists, drafts too (the rows of its shapes).
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title pictureName:(nullable NSString *)pictureName
				accessibilityLabel:(NSString *)accessibilityLabel changed:(BOOL)changed shapeCount:(NSUInteger)shapeCount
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
/// Changed from the button TeXShop comes with: a dot.
@property (readonly, getter=isChanged) BOOL changed;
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
@end

/// One place of the grid: a button, or an empty place of the custom buttons.
@interface TSLaTeXPanelGridCell : NSView
@property (readonly, nullable) TSLaTeXPanelGridItem *item;
@property (readonly, getter=isSelected) BOOL selected;
@end

@interface TSLaTeXPanelButtonGrid : NSView

@property (weak, nullable) id<TSLaTeXPanelButtonGridDelegate> delegate;

/// Shows the buttons of a group. `places` has, row by row from the top left, the item of each place or NSNull for a
/// place without a button; with `emptyPlaces`, the places after the items (of the custom buttons) are empty places
/// that add a button. Every cell is `cellSize`, 4 points apart.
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

@end

NS_ASSUME_NONNULL_END
