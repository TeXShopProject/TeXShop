// SPDX-License-Identifier: GPL-2.0-or-later
// How the LaTeX Panel's buttons are sized, for the panel and the settings alike: the cells of a group of words are
// as wide as their widest title needs, between the compiled panel's width and 180 points (or what the screen leaves
// for the group), with room in the corner of a button with other shapes for its chevron; a title that does not fit
// is set smaller (the symbols and accents, down to 9 points) or loses its middle. The custom buttons take the cells
// of the Functions buttons as they are.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The side of the corner of a button with other shapes, where its chevron is and a click opens their menu.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelVariantCorner;
/// The space between two buttons.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelCellSpacing;
/// The widest a button of words is made for its title: \subsubsection* and the longest words of the compiled panels fit.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelLongestWord;
/// The smallest size a title of a symbol or accent is set in before its middle is left out.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelSmallestTitleSize;

@interface TSLaTeXPanelLayout : NSObject

/// The width of every cell of a group of words: the widest title in `font` and 16 points, 11 more when a button of
/// the group has other shapes, at least `leastWidth` and at most the larger of it and 180 points; then no wider than
/// lets `columns` cells and their spacing fit in `maximumGroupWidth`, but never below `leastWidth`.
+ (CGFloat)cellWidthForTitles:(NSArray<NSString *> *)titles font:(NSFont *)font leastWidth:(CGFloat)leastWidth
				   hasVariant:(BOOL)hasVariant columns:(NSInteger)columns maximumGroupWidth:(CGFloat)maximumGroupWidth;
/// The width a title has in a cell: all of it, less the corner of the chevron for a button with other shapes.
+ (CGFloat)titleWidthInCellWidth:(CGFloat)cellWidth hasVariant:(BOOL)hasVariant;
/// The font of a title in a cell of fixed width: `font`, or smaller down to 9 points until the title fits.
+ (NSFont *)fontForTitle:(NSString *)title font:(NSFont *)font width:(CGFloat)width;
/// The width of a group of cells.
+ (CGFloat)groupWidthOfCellWidth:(CGFloat)cellWidth columns:(NSInteger)columns;

/// The space between the panel's edges and what it holds.
+ (CGFloat)panelMargin;
/// The panel's window, kept weakly while it is made (the panel sets it): the screen the panel and the settings measure by.
@property (class, nullable) NSWindow *panelWindow;
/// The screen the panel and the settings measure by: the one the panel overlaps most while it is shown; else the
/// one holding the place kept for it (`origin`, PanelOriginX and PanelOriginY); else the main screen.
+ (nullable NSScreen *)referenceScreenWithKeptOrigin:(NSPoint)origin;
/// The widest a group may be on a screen: its visible width less the panel's margins; unlimited without a screen.
+ (CGFloat)maximumGroupWidthOnScreen:(nullable NSScreen *)screen;
/// The cells of each group as the panel and the settings make them, from the titles of the groups' buttons and
/// whether a button of a group has other shapes: the size of a cell of each group by its name. The custom buttons
/// take the cells of the Functions buttons. `leastSizes` are the compiled panel's cells.
+ (NSDictionary<NSString *, NSValue *> *)cellSizesForTitles:(NSDictionary<NSString *, NSArray<NSString *> *> *)titles
												  variants:(NSSet<NSString *> *)groupsWithVariants
												leastSizes:(NSDictionary<NSString *, NSValue *> *)leastSizes
												   columns:(NSDictionary<NSString *, NSNumber *> *)columns
										 maximumGroupWidth:(CGFloat)maximumGroupWidth;
/// The groups whose cells are as wide as their titles need.
+ (NSSet<NSString *> *)groupsOfWords;

@end

NS_ASSUME_NONNULL_END
