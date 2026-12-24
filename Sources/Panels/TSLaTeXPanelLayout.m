// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelLayout.h"
#import "TSLaTeXPanelCatalog.h"

const CGFloat TSLaTeXPanelVariantCorner = 11;
const CGFloat TSLaTeXPanelCellSpacing = 4;
const CGFloat TSLaTeXPanelLongestWord = 180;
const CGFloat TSLaTeXPanelWidestWordGroup = 520;
const CGFloat TSLaTeXPanelSmallestTitleSize = 9;
NSNotificationName const TSLaTeXPanelReferenceScreenDidChangeNotification = @"TSLaTeXPanelReferenceScreenDidChangeNotification";
NSNotificationName const TSLaTeXPanelOpenDidChangeNotification = @"TSLaTeXPanelOpenDidChangeNotification";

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

+ (CGFloat)candidateWidthOfTitle:(NSString *)title font:(NSFont *)font hasVariant:(BOOL)hasVariant
{
	return ceil([title sizeWithAttributes:@{NSFontAttributeName: font}].width) + 16 + (hasVariant ? TSLaTeXPanelVariantCorner : 0);
}

+ (CGFloat)cellWidthForCandidates:(NSArray<NSNumber *> *)candidates floorWidth:(CGFloat)floorWidth leastWidth:(CGFloat)leastWidth
						  columns:(NSInteger)columns maximumGroupWidth:(CGFloat)maximumGroupWidth
{
	// The titles TeXShop comes with make a page no wider than TSLaTeXPanelWidestWordGroup (the floor is of those).
	if (columns > 0)
		floorWidth = MIN(floorWidth, [self widestDefaultTitleWidthForColumns:columns]);
	CGFloat width = MAX(leastWidth, floorWidth);
	for (NSNumber *candidate in candidates)
		width = MAX(width, [candidate doubleValue]);
	// A long title does not make the panel wider than a screen: its middle is left out.
	width = MIN(width, MAX(leastWidth, TSLaTeXPanelLongestWord));
	if (columns > 0 && [self groupWidthOfCellWidth:width columns:columns] > maximumGroupWidth)
		width = MAX(leastWidth, floor((maximumGroupWidth - (columns - 1) * TSLaTeXPanelCellSpacing) / columns));
	return width;
}

+ (CGFloat)widestDefaultTitleWidthForColumns:(NSInteger)columns
{
	return floor((TSLaTeXPanelWidestWordGroup - MAX(0, columns - 1) * TSLaTeXPanelCellSpacing) / MAX(1, columns));
}

+ (CGFloat)floorWidthOfGroup:(NSString *)group catalog:(TSLaTeXPanelCatalog *)catalog
{
	if ([group isEqualToString:TSLaTeXPanelGroupCustomized] || [group isEqualToString:TSLaTeXPanelGroupUser] || ![[self groupsOfWords] containsObject:group])
		return 0;
	NSFont *font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
	CGFloat width = 0;
	for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:group]) {
		BOOL variant = [button.usableShapes count] >= 2;
		for (TSLaTeXPanelShape *shape in button.shapes) {
			NSString *title = [catalog titleBaseOfShapeIdentifier:shape.identifier];
			if (![title length])
				title = TSLaTeXPanelDerivedTitle(shape.command);
			width = MAX(width, [self candidateWidthOfTitle:title font:font hasVariant:variant]);
		}
	}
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

+ (void)labelSegment:(NSInteger)segment ofControl:(NSSegmentedControl *)control title:(NSString *)title width:(CGFloat)width
			   using:(NSString *(NS_NOESCAPE ^)(NSString *))label
{
	[control setLabel:label(title) forSegment:segment];
	BOOL fits = [control intrinsicContentSize].width <= width;
	[control setToolTip:fits ? nil : title forSegment:segment];
	if (fits)
		return;
	// The longest beginning that fits, of three characters or more.
	NSUInteger least = MIN((NSUInteger)3, [title length]), most = [title length];
	while (least < most) {
		NSUInteger middle = (least + most + 1) / 2;
		[control setLabel:label([self title:title shortenedToLength:middle]) forSegment:segment];
		if ([control intrinsicContentSize].width <= width)
			least = middle;
		else
			most = middle - 1;
	}
	[control setLabel:label([self title:title shortenedToLength:least]) forSegment:segment];
}

+ (NSString *)title:(NSString *)title shortenedToLength:(NSUInteger)length
{
	if (length >= [title length])
		return title;
	NSRange kept = [title rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, length)];
	return [[title substringToIndex:NSMaxRange(kept)] stringByAppendingString:@"…"];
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

// Whether the panel is shown, as the panel sets it (not its window's visibility).
static BOOL TSPanelShown;

+ (BOOL)panelShown
{
	return TSPanelShown;
}

+ (void)setPanelShown:(BOOL)panelShown
{
	TSPanelShown = panelShown;
}

static BOOL TSPanelOpen;

+ (BOOL)panelOpen
{
	return TSPanelOpen;
}

+ (void)setPanelOpen:(BOOL)panelOpen
{
	if (TSPanelOpen == panelOpen)
		return;
	TSPanelOpen = panelOpen;
	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelOpenDidChangeNotification object:nil];
}

+ (NSScreen *)referenceScreenWithKeptOrigin:(NSPoint)origin
{
	NSWindow *panel = TSPanelWindow;
	if (panel != nil && TSPanelShown) {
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

+ (BOOL)checkReferenceScreenWithKeptOrigin:(NSPoint)origin
{
	NSScreen *screen = [self referenceScreenWithKeptOrigin:origin];
	NSRect frame = screen != nil ? [screen frame] : NSZeroRect, visible = [self visibleFrameOfScreen:screen];
	NSScreen *last = TSLastReferenceScreen;
	if (TSReferenceScreenKnown && last == screen && NSEqualRects(frame, TSLastReferenceFrame) && NSEqualRects(visible, TSLastReferenceVisible))
		return NO;
	TSReferenceScreenKnown = YES;
	TSLastReferenceScreen = screen;
	TSLastReferenceFrame = frame;
	TSLastReferenceVisible = visible;
	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelReferenceScreenDidChangeNotification object:nil];
	return YES;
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
	return [self fitGroups:groups controls:controls spacing:spacing margin:margin frame:frame visible:visible leastContentWidth:0];
}

+ (TSLaTeXPanelFit *)fitGroups:(NSArray<NSValue *> *)groups controls:(NSArray<NSValue *> *)controls spacing:(CGFloat)spacing
						margin:(CGFloat)margin frame:(NSSize)frame visible:(NSSize)visible leastContentWidth:(CGFloat)leastContentWidth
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
	NSSize content = NSMakeSize(MAX(ceil(width + 2 * margin), ceil(leastContentWidth)), ceil(height));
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

+ (BOOL)placesWindowWithFrame:(NSSize)frame inVisible:(NSSize)visible
{
	return visible.width > frame.width && visible.height > frame.height;
}

+ (NSSet<NSString *> *)groupsOfWords
{
	return [NSSet setWithArray:@[TSLaTeXPanelGroupFunctions, TSLaTeXPanelGroupEnvironments, TSLaTeXPanelGroupTypeface,
								 TSLaTeXPanelGroupCustomized, TSLaTeXPanelGroupUser, @"Chemistry", @"Numbering"]];
}

+ (NSDictionary<NSString *, NSValue *> *)cellSizesForCandidates:(NSDictionary<NSString *, NSArray<NSNumber *> *> *)candidates
														 floors:(NSDictionary<NSString *, NSNumber *> *)floors
													 leastSizes:(NSDictionary<NSString *, NSValue *> *)leastSizes
														columns:(NSDictionary<NSString *, NSNumber *> *)columns
											  maximumGroupWidth:(CGFloat)maximumGroupWidth
{
	NSMutableDictionary<NSString *, NSValue *> *sizes = [NSMutableDictionary dictionary];
	for (NSString *group in leastSizes) {
		NSSize least = [leastSizes[group] sizeValue];
		if (![[self groupsOfWords] containsObject:group]) {
			sizes[group] = [NSValue valueWithSize:least];
			continue;
		}
		CGFloat width = [self cellWidthForCandidates:candidates[group] ?: @[] floorWidth:[floors[group] doubleValue] leastWidth:least.width
											 columns:[columns[group] integerValue] maximumGroupWidth:maximumGroupWidth];
		sizes[group] = [NSValue valueWithSize:NSMakeSize(width, least.height)];
	}
	if (sizes[TSLaTeXPanelGroupFunctions] != nil)
		sizes[TSLaTeXPanelGroupCustomized] = sizes[TSLaTeXPanelGroupUser] = sizes[TSLaTeXPanelGroupFunctions];
	return sizes;
}

@end

NSString *const TSLaTeXPanelIconNameKey = @"Name";
NSString *const TSLaTeXPanelIconLabelKey = @"Label";
NSString *const TSLaTeXPanelIconCommandKey = @"Command";
NSString *const TSLaTeXPanelIconFilterKey = @"Filter";
NSString *const TSLaTeXPanelIconSectionKey = @"Section";

static NSURL *TSGenericIconsFolder;
static NSMutableDictionary<NSString *, NSImage *> *TSPictureCache;

static BOOL TSDrawsDark(void)
{
	return [[[NSAppearance currentDrawingAppearance] bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
		isEqualToString:NSAppearanceNameDarkAqua];
}

// A picture of one color drawn in black or white as the appearance it is drawn in: the color over what it draws only,
// in a layer of its own so that nothing under it is touched.
static NSImage *TSAppearanceTinted(NSImage *base, NSSize size, NSRect (^place)(NSRect bounds), BOOL tintLight)
{
	return [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect bounds) {
		BOOL dark = TSDrawsDark();
		CGContextRef context = [[NSGraphicsContext currentContext] CGContext];
		CGContextBeginTransparencyLayerWithRect(context, NSRectToCGRect(bounds), NULL);
		NSRect where = place(bounds);
		[base drawInRect:where];
		if (dark || tintLight) {
			[(dark ? [NSColor whiteColor] : [NSColor blackColor]) set];
			NSRectFillUsingOperation(where, NSCompositingOperationSourceAtop);
		}
		CGContextEndTransparencyLayer(context);
		return YES;
	}];
}

// The entries of a list of the generic icons: tab-separated fields, a line starting with # a section's heading.
static NSArray<NSDictionary<NSString *, NSString *> *> *TSGenericIconList(NSString *file, NSArray<NSString *> *keys,
																		 NSString *_Nullable (^name)(NSArray<NSString *> *fields, NSUInteger number))
{
	NSURL *folder = TSLaTeXPanelPictures.genericIconsFolder;
	NSString *text = folder != nil ? [NSString stringWithContentsOfURL:[folder URLByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:NULL] : nil;
	NSMutableArray<NSDictionary<NSString *, NSString *> *> *entries = [NSMutableArray array];
	NSString *section = @"";
	for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
		if ([line hasPrefix:@"#"]) {
			section = [[line substringFromIndex:1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
			continue;
		}
		NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];
		if ([fields count] != [keys count])
			continue;
		NSMutableDictionary<NSString *, NSString *> *entry = [NSMutableDictionary dictionary];
		[keys enumerateObjectsUsingBlock:^(NSString *key, NSUInteger index, BOOL *stop) {
			entry[key] = fields[index];
		}];
		NSString *picture = name(fields, [entries count] + 1);
		if (picture == nil)
			continue;
		entry[TSLaTeXPanelIconNameKey] = picture;
		entry[TSLaTeXPanelIconSectionKey] = section;
		[entries addObject:entry];
	}
	return entries;
}

@implementation TSLaTeXPanelPictures

+ (void)setTitle:(NSString *)title picture:(NSString *)name usage:(NSString *)usage ofMenuItem:(NSMenuItem *)item
{
	[item setTitle:title];
	if ([usage length])
		if (@available(macOS 14.4, *))
			[item setSubtitle:usage];
	NSImage *picture = [[self pictureNamed:name] copy];
	if (picture == nil)
		return;
	NSFont *font = [NSFont menuFontOfSize:0];
	NSSize size = [self menuSizeOfPictureOfSize:[picture size]];
	CGFloat height = size.height, width = size.width;
	[picture setSize:size];
	// The title VoiceOver reads for the picture.
	[picture setAccessibilityDescription:title];
	NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
	[attachment setImage:picture];
	[attachment setBounds:NSMakeRect(0, round(([font capHeight] - height) / 2), width, height)];
	NSMutableAttributedString *shown = [[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];
	if (![usage length])
		[shown appendAttributedString:[[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:title]
			attributes:@{NSFontAttributeName: font}]];
	[item setAttributedTitle:shown];
}

+ (NSSize)menuSizeOfPictureOfSize:(NSSize)size
{
	// One scale for every picture, so that a sign is as large in the menu whatever the width of its picture: the
	// symbols' 37 points to 24.7, a wider picture (a question number with its label) as much wider, the size of the
	// panel's pictures kept between them.
	const CGFloat highest = 24.7, widest = 80;
	if (!(size.width > 0) || !(size.height > 0))
		return NSMakeSize(20, highest);
	CGFloat scale = MIN(highest / 37, MIN(highest / size.height, widest / size.width));
	return NSMakeSize(size.width * scale, size.height * scale);
}

+ (NSURL *)genericIconsFolder
{
	return TSGenericIconsFolder ?: [[[NSBundle mainBundle] resourceURL] URLByAppendingPathComponent:@"LaTeXPanel/GenericIcons" isDirectory:YES];
}

+ (void)setGenericIconsFolder:(NSURL *)folder
{
	TSGenericIconsFolder = [folder copy];
	[TSPictureCache removeAllObjects];
}

+ (NSImage *)pictureNamed:(NSString *)name
{
	if (![name length])
		return nil;
	if (TSPictureCache == nil)
		TSPictureCache = [NSMutableDictionary dictionary];
	NSImage *cached = TSPictureCache[name];
	if (cached != nil)
		return cached;
	NSImage *picture = nil;
	if ([name hasPrefix:@"sf:"]) {
		NSImageSymbolConfiguration *configuration = [NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightRegular];
		NSImage *symbol = [[NSImage imageWithSystemSymbolName:[name substringFromIndex:3] accessibilityDescription:nil]
			imageWithSymbolConfiguration:configuration];
		if (symbol != nil) {
			NSSize inner = [symbol size];
			picture = TSAppearanceTinted(symbol, NSMakeSize(MAX(30, inner.width + 6), 37), ^NSRect(NSRect bounds) {
				return NSMakeRect(NSMidX(bounds) - inner.width / 2, NSMidY(bounds) - inner.height / 2, inner.width, inner.height);
			}, YES);
		}
	} else if ([name hasPrefix:@"tpl-"]) {
		NSURL *url = [[self.genericIconsFolder URLByAppendingPathComponent:name] URLByAppendingPathExtension:@"pdf"];
		NSImage *template = [[name substringFromIndex:4] rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound
			? [[NSImage alloc] initWithContentsOfURL:url] : nil;
		if (template != nil)
			picture = TSAppearanceTinted(template, [template size], ^NSRect(NSRect bounds) { return bounds; }, NO);
	} else
		return [NSImage imageNamed:name];
	if (picture != nil) {
		[picture setAccessibilityDescription:nil];
		TSPictureCache[name] = picture;
	}
	return picture;
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)genericTemplateIcons
{
	return TSGenericIconList(@"templates.txt", @[TSLaTeXPanelIconCommandKey, TSLaTeXPanelIconLabelKey, TSLaTeXPanelIconFilterKey],
		^NSString *(NSArray<NSString *> *fields, NSUInteger number) {
			return [NSString stringWithFormat:@"tpl-%02lu", (unsigned long)number];
		});
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)genericSymbolIcons
{
	return TSGenericIconList(@"sfsymbols.txt", @[TSLaTeXPanelIconNameKey, TSLaTeXPanelIconLabelKey],
		^NSString *(NSArray<NSString *> *fields, NSUInteger number) {
			return [fields[0] length] ? [@"sf:" stringByAppendingString:fields[0]] : nil;
		});
}

@end
