// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelLayout.h"

const CGFloat TSLaTeXPanelVariantCorner = 11;
const CGFloat TSLaTeXPanelCellSpacing = 4;
const CGFloat TSLaTeXPanelLongestWord = 180;
const CGFloat TSLaTeXPanelSmallestTitleSize = 9;
NSNotificationName const TSLaTeXPanelReferenceScreenDidChangeNotification = @"TSLaTeXPanelReferenceScreenDidChangeNotification";

@interface TSLaTeXPanelFit ()
@property (readwrite) NSSize contentSize;
@property (readwrite) BOOL scrollsWhole;
@property (readwrite) NSSize documentSize;
@property (readwrite, copy) NSArray<NSNumber *> *groupScrolls;
@property (readwrite) CGFloat rowWidth;
@end

@implementation TSLaTeXPanelFit

- (instancetype)initPrivately
{
	return [super init];
}

@end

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

// The screens the panel and the settings measure by (checks put others in their place).
+ (NSArray<NSScreen *> *)screens
{
	return [NSScreen screens];
}

// Whether the panel was last told to be hidden while its window was still visible: as it closes.
static BOOL TSPanelClosing;

+ (NSScreen *)referenceScreenWithKeptOrigin:(NSPoint)origin
{
	NSWindow *panel = TSPanelWindow;
	return [self referenceScreenWithKeptOrigin:origin panelShown:panel != nil && [panel isVisible] && !TSPanelClosing];
}

+ (NSScreen *)referenceScreenWithKeptOrigin:(NSPoint)origin panelShown:(BOOL)panelShown
{
	NSWindow *panel = TSPanelWindow;
	if (panel != nil && panelShown) {
		NSScreen *best = nil;
		CGFloat area = 0;
		for (NSScreen *screen in [self screens]) {
			NSRect common = NSIntersectionRect([screen frame], [panel frame]);
			if (NSWidth(common) * NSHeight(common) > area) {
				area = NSWidth(common) * NSHeight(common);
				best = screen;
			}
		}
		if (best != nil)
			return best;
	}
	for (NSScreen *screen in [self screens])
		if (NSPointInRect(origin, [screen frame]))
			return screen;
	return [NSScreen mainScreen];
}

// The screen found last, with its frame and visible frame then.
static __weak NSScreen *TSLastReferenceScreen;
static BOOL TSReferenceScreenKnown;
static NSRect TSLastReferenceFrame, TSLastReferenceVisible;

+ (void)checkReferenceScreenWithKeptOrigin:(NSPoint)origin panelShown:(BOOL)panelShown
{
	NSWindow *panel = TSPanelWindow;
	// The settings, measuring as they are told, take the panel as closed too.
	TSPanelClosing = !panelShown && panel != nil && [panel isVisible];
	NSScreen *screen = [self referenceScreenWithKeptOrigin:origin panelShown:panelShown];
	NSRect frame = screen != nil ? [screen frame] : NSZeroRect, visible = [self visibleFrameOfScreen:screen];
	NSScreen *last = TSLastReferenceScreen;
	if (TSReferenceScreenKnown && last == screen && NSEqualRects(frame, TSLastReferenceFrame) && NSEqualRects(visible, TSLastReferenceVisible))
		return;
	TSReferenceScreenKnown = YES;
	TSLastReferenceScreen = screen;
	TSLastReferenceFrame = frame;
	TSLastReferenceVisible = visible;
	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelReferenceScreenDidChangeNotification object:nil];
}

static NSValue *TSVisibleFrameForChecks;

+ (NSValue *)visibleFrameForChecks
{
	return TSVisibleFrameForChecks;
}

+ (void)setVisibleFrameForChecks:(NSValue *)value
{
	TSVisibleFrameForChecks = [value copy];
}

+ (NSRect)visibleFrameOfScreen:(NSScreen *)screen
{
	if (TSVisibleFrameForChecks != nil)
		return [TSVisibleFrameForChecks rectValue];
	return screen != nil ? [screen visibleFrame] : NSZeroRect;
}

+ (CGFloat)maximumGroupWidthOnScreen:(NSScreen *)screen
{
	NSRect visible = [self visibleFrameOfScreen:screen];
	return !NSIsEmptyRect(visible) ? NSWidth(visible) - 2 * [self panelMargin] : CGFLOAT_MAX;
}

+ (CGFloat)scrollerHeight
{
	// The scroller of the legacy style, which takes room of its own: an overlay one would cover the last row.
	return [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy];
}

+ (TSLaTeXPanelFit *)fitGroups:(NSArray<NSValue *> *)groups controls:(NSArray<NSValue *> *)controls spacing:(CGFloat)spacing
						margin:(CGFloat)margin frame:(NSSize)frame visible:(NSSize)visible
{
	BOOL limited = visible.width > 0 && visible.height > 0;
	// The widest a group is shown: what the screen leaves of the window's inside.
	CGFloat widest = limited ? MAX(0, visible.width - frame.width - 2 * margin) : CGFLOAT_MAX;
	CGFloat scroller = [self scrollerHeight];
	CGFloat width = 0, naturalWidth = 0, height = margin, naturalHeight = margin;
	NSMutableArray<NSNumber *> *scrolling = [NSMutableArray array];
	for (NSUInteger i = 0; i < [groups count]; i++) {
		NSSize group = [groups[i] sizeValue];
		NSSize control = i < [controls count] ? [controls[i] sizeValue] : NSZeroSize;
		BOOL scrolls = group.width > widest;
		[scrolling addObject:@(scrolls)];
		width = MAX(width, MAX(scrolls ? widest : group.width, control.width));
		naturalWidth = MAX(naturalWidth, MAX(group.width, control.width));
		height += control.height + spacing + group.height + (scrolls ? scroller : 0) + margin;
		naturalHeight += control.height + spacing + group.height + margin;
	}
	TSLaTeXPanelFit *fit = [[TSLaTeXPanelFit alloc] initPrivately];
	NSSize content = NSMakeSize(ceil(width + 2 * margin), ceil(height));
	if (!limited || (content.width + frame.width <= visible.width && content.height + frame.height <= visible.height)) {
		fit.contentSize = content;
		fit.documentSize = content;
		fit.groupScrolls = scrolling;
		fit.rowWidth = content.width - 2 * margin;
		return fit;
	}
	// Even so larger than the screen: all of it scrolls, every group whole, in a window the screen holds.
	NSSize document = NSMakeSize(ceil(naturalWidth + 2 * margin), ceil(naturalHeight));
	fit.scrollsWhole = YES;
	fit.documentSize = document;
	fit.contentSize = NSMakeSize(MIN(document.width, MAX(0, visible.width - frame.width)), MIN(document.height, MAX(0, visible.height - frame.height)));
	NSMutableArray *none = [NSMutableArray array];
	for (NSUInteger i = 0; i < [groups count]; i++)
		[none addObject:@NO];
	fit.groupScrolls = none;
	fit.rowWidth = document.width - 2 * margin;
	return fit;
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
