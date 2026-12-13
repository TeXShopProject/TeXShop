// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelLayout.h"

const CGFloat TSLaTeXPanelVariantCorner = 11;
const CGFloat TSLaTeXPanelCellSpacing = 4;
const CGFloat TSLaTeXPanelLongestWord = 180;
const CGFloat TSLaTeXPanelSmallestTitleSize = 9;

@implementation TSLaTeXPanelLayout

+ (CGFloat)cellWidthForTitles:(NSArray<NSString *> *)titles font:(NSFont *)font leastWidth:(CGFloat)leastWidth
				   hasVariant:(BOOL)hasVariant columns:(NSInteger)columns maximumGroupWidth:(CGFloat)maximumGroupWidth
{
	CGFloat width = leastWidth;
	for (NSString *title in titles)
		width = MAX(width, ceil([title sizeWithAttributes:@{NSFontAttributeName: font}].width) + 16 + (hasVariant ? TSLaTeXPanelVariantCorner : 0));
	// A long title does not make the panel wider than a screen: its middle is left out.
	width = MIN(width, MAX(leastWidth, TSLaTeXPanelLongestWord));
	if (columns > 0 && [self groupWidthOfCellWidth:width columns:columns] > maximumGroupWidth)
		width = MAX(leastWidth, floor((maximumGroupWidth - (columns - 1) * TSLaTeXPanelCellSpacing) / columns));
	return width;
}

+ (CGFloat)titleWidthInCellWidth:(CGFloat)cellWidth hasVariant:(BOOL)hasVariant
{
	return MAX(0, cellWidth - (hasVariant ? TSLaTeXPanelVariantCorner : 0));
}

+ (NSFont *)fontForTitle:(NSString *)title font:(NSFont *)font width:(CGFloat)width
{
	NSFont *fitted = font;
	// A little room at the sides, as a cell draws its title inset.
	while ([fitted pointSize] > TSLaTeXPanelSmallestTitleSize
		   && ceil([title sizeWithAttributes:@{NSFontAttributeName: fitted}].width) + 4 > width)
		fitted = [NSFont fontWithDescriptor:[fitted fontDescriptor] size:MAX(TSLaTeXPanelSmallestTitleSize, [fitted pointSize] - 0.5)] ?: fitted;
	return fitted;
}

+ (CGFloat)groupWidthOfCellWidth:(CGFloat)cellWidth columns:(NSInteger)columns
{
	return columns * cellWidth + MAX(0, columns - 1) * TSLaTeXPanelCellSpacing;
}

+ (CGFloat)panelMargin
{
	return 20;
}

static __weak NSWindow *TSPanelWindow;

+ (NSWindow *)panelWindow
{
	return TSPanelWindow;
}

+ (void)setPanelWindow:(NSWindow *)panelWindow
{
	TSPanelWindow = panelWindow;
}

+ (NSScreen *)referenceScreenWithKeptOrigin:(NSPoint)origin
{
	NSWindow *panel = TSPanelWindow;
	if (panel != nil && [panel isVisible]) {
		NSScreen *best = nil;
		CGFloat area = 0;
		for (NSScreen *screen in [NSScreen screens]) {
			NSRect common = NSIntersectionRect([screen frame], [panel frame]);
			if (NSWidth(common) * NSHeight(common) > area) {
				area = NSWidth(common) * NSHeight(common);
				best = screen;
			}
		}
		if (best != nil)
			return best;
	}
	for (NSScreen *screen in [NSScreen screens])
		if (NSPointInRect(origin, [screen frame]))
			return screen;
	return [NSScreen mainScreen];
}

+ (CGFloat)maximumGroupWidthOnScreen:(NSScreen *)screen
{
	return screen != nil ? NSWidth([screen visibleFrame]) - 2 * [self panelMargin] : CGFLOAT_MAX;
}

+ (NSSet<NSString *> *)groupsOfWords
{
	return [NSSet setWithArray:@[@"Functions", @"Environments", @"Typeface"]];
}

+ (NSDictionary<NSString *, NSValue *> *)cellSizesForTitles:(NSDictionary<NSString *, NSArray<NSString *> *> *)titles
												  variants:(NSSet<NSString *> *)groupsWithVariants
												leastSizes:(NSDictionary<NSString *, NSValue *> *)leastSizes
												   columns:(NSDictionary<NSString *, NSNumber *> *)columns
										 maximumGroupWidth:(CGFloat)maximumGroupWidth
{
	NSFont *font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
	NSMutableDictionary<NSString *, NSValue *> *sizes = [NSMutableDictionary dictionary];
	for (NSString *group in leastSizes) {
		NSSize least = [leastSizes[group] sizeValue];
		if (![[self groupsOfWords] containsObject:group]) {
			sizes[group] = [NSValue valueWithSize:least];
			continue;
		}
		CGFloat width = [self cellWidthForTitles:titles[group] ?: @[] font:font leastWidth:least.width
									  hasVariant:[groupsWithVariants containsObject:group]
										 columns:[columns[group] integerValue] maximumGroupWidth:maximumGroupWidth];
		sizes[group] = [NSValue valueWithSize:NSMakeSize(width, least.height)];
	}
	if (sizes[@"Functions"] != nil)
		sizes[@"Customized"] = sizes[@"Functions"];
	return sizes;
}

@end
