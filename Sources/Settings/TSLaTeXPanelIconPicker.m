// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelIconPicker.h"
#import "TSLaTeXPanelCatalog.h"
#import "TSLaTeXPanelLayout.h"

static const NSSize TSIconCellSize = {63, 44};

@interface TSLaTeXPanelIconGrid ()
@property (readwrite, copy) NSArray<NSString *> *shownNames;
@property (copy) NSArray<NSString *> *names;
@property (copy) NSString *filter;
@property (copy, nullable) NSArray<NSString *> *(^filterTexts)(NSString *name);
@property (copy, nullable) NSString *(^toolTipOfName)(NSString *name);
@property (copy, nullable) void (^onChange)(void);
@property (copy, nullable) void (^onDoubleClick)(void);
@property BOOL toolTipsDirty;
@end

@implementation TSLaTeXPanelIconGrid

- (instancetype)initWithFrame:(NSRect)frameRect
{
	if ((self = [super initWithFrame:frameRect])) {
		_names = @[];
		_shownNames = @[];
		_filter = @"";
		_toolTipsDirty = YES;
	}
	return self;
}

- (BOOL)isFlipped
{
	return YES;
}

- (NSInteger)columns
{
	return MAX(1, (NSInteger)(NSWidth([self bounds]) / TSIconCellSize.width));
}

- (NSRect)frameAtIndex:(NSUInteger)index
{
	NSInteger columns = [self columns];
	return NSInsetRect(NSMakeRect((index % (NSUInteger)columns) * TSIconCellSize.width, (index / (NSUInteger)columns) * TSIconCellSize.height,
								  TSIconCellSize.width, TSIconCellSize.height), 2, 2);
}

- (NSRect)frameOfName:(NSString *)name
{
	NSUInteger index = [self.shownNames indexOfObject:name];
	return index == NSNotFound ? NSZeroRect : [self frameAtIndex:index];
}

// The icons the filter keeps, and the size that holds them (at least the height the scroll view shows).
- (void)relayout
{
	NSString *filter = [[self.filter stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
	NSMutableArray<NSString *> *shown = [NSMutableArray array];
	for (NSString *name in self.names) {
		BOOL found = [filter length] == 0;
		for (NSString *text in found || self.filterTexts == nil ? @[] : self.filterTexts(name))
			if ([[text lowercaseString] containsString:filter]) {
				found = YES;
				break;
			}
		if (found)
			[shown addObject:name];
	}
	self.shownNames = shown;
	NSInteger columns = [self columns];
	NSUInteger rows = ([shown count] + (NSUInteger)columns - 1) / (NSUInteger)columns;
	CGFloat least = NSHeight([[self superview] bounds]);
	[self setFrameSize:NSMakeSize(NSWidth([self frame]), MAX(rows * TSIconCellSize.height, least))];
	self.toolTipsDirty = YES;
	[self setNeedsDisplay:YES];
}

- (void)setSelectedName:(NSString *)selectedName
{
	_selectedName = [selectedName copy];
	[self setNeedsDisplay:YES];
	if (self.onChange != nil)
		self.onChange();
}

- (void)scrollToSelection
{
	NSString *name = self.selectedName;
	if (name == nil || [self.shownNames indexOfObject:name] == NSNotFound) {
		[self scrollPoint:NSZeroPoint];
		return;
	}
	[self scrollRectToVisible:NSInsetRect([self frameOfName:name], 0, -20)];
}

- (void)drawRect:(NSRect)dirtyRect
{
	NSArray<NSString *> *shown = self.shownNames;
	for (NSUInteger i = 0; i < [shown count]; i++) {
		NSRect cell = [self frameAtIndex:i];
		if (!NSIntersectsRect(cell, dirtyRect))
			continue;
		if ([shown[i] isEqualToString:self.selectedName ?: @""]) {
			NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:cell xRadius:5 yRadius:5];
			[[[NSColor controlAccentColor] colorWithAlphaComponent:0.2] setFill];
			[path fill];
			[path setLineWidth:2];
			[[NSColor controlAccentColor] setStroke];
			[path stroke];
		}
		NSImage *picture = [TSLaTeXPanelPictures pictureNamed:shown[i]];
		if (picture == nil)
			continue;
		NSSize size = [picture size];
		CGFloat scale = MIN(1, MIN((NSWidth(cell) - 6) / MAX(size.width, 1), (NSHeight(cell) - 6) / MAX(size.height, 1)));
		size = NSMakeSize(size.width * scale, size.height * scale);
		[picture drawInRect:NSMakeRect(round(NSMidX(cell) - size.width / 2), round(NSMidY(cell) - size.height / 2), size.width, size.height)
				   fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
	}
	if ([shown count] == 0) {
		NSString *none = NSLocalizedString(@"No Matching Icons", @"Settings › LaTeX Panel, the sheet of icons: the filter finds none");
		[none drawAtPoint:NSMakePoint(12, 12) withAttributes:@{NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
															  NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize]]}];
	}
}

- (void)clickName:(NSString *)name count:(NSInteger)count
{
	if ([self.shownNames indexOfObject:name] == NSNotFound)
		return;
	self.selectedName = name;
	if (count == 2 && self.onDoubleClick != nil)
		self.onDoubleClick();
}

- (void)mouseDown:(NSEvent *)event
{
	NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
	NSArray<NSString *> *shown = self.shownNames;
	for (NSUInteger i = 0; i < [shown count]; i++)
		if (NSPointInRect(point, [self frameAtIndex:i])) {
			[self clickName:shown[i] count:[event clickCount]];
			return;
		}
}

- (void)setFrameSize:(NSSize)newSize
{
	[super setFrameSize:newSize];
	self.toolTipsDirty = YES;
}

// The tooltips are made by the grid itself, from the name, when they are shown: a string owner is not kept.
- (void)viewWillDraw
{
	[super viewWillDraw];
	if (!self.toolTipsDirty)
		return;
	self.toolTipsDirty = NO;
	[self removeAllToolTips];
	for (NSUInteger i = 0; i < [self.shownNames count]; i++)
		[self addToolTipRect:[self frameAtIndex:i] owner:self userData:NULL];
}

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data
{
	NSArray<NSString *> *shown = self.shownNames;
	for (NSUInteger i = 0; i < [shown count]; i++)
		if (NSPointInRect(point, [self frameAtIndex:i]))
			return self.toolTipOfName != nil ? self.toolTipOfName(shown[i]) : @"";
	return @"";
}

@end

#pragma mark -

@interface TSLaTeXPanelIconPicker () <NSSearchFieldDelegate>
@property (strong) TSLaTeXPanelCatalog *catalog;
@property (copy, nullable) NSString *language;
@property (readwrite, copy) NSArray<NSString *> *latexNames, *letterNames, *symbolNames;
// The commands of the shapes with each picture of the panel; the name and command of each template and symbol.
@property (copy) NSDictionary<NSString *, NSArray<NSString *> *> *filterTexts;
@property (copy) NSDictionary<NSString *, NSString *> *toolTips;
@property (readwrite) NSPanel *panel;
@property (readwrite) NSSegmentedControl *kindControl;
@property (readwrite) NSSearchField *searchField;
@property (readwrite) TSLaTeXPanelIconGrid *grid;
@property (readwrite) NSButton *chooseButton, *cancelButton;
@property (strong) NSScrollView *scroll;
@end

@implementation TSLaTeXPanelIconPicker

- (instancetype)initWithCatalog:(TSLaTeXPanelCatalog *)catalog language:(NSString *)language
{
	if ((self = [super init])) {
		_catalog = catalog;
		_language = [language copy];
		[self collectIcons];
		[self makePanel];
	}
	return self;
}

- (void)collectIcons
{
	NSMutableArray<NSString *> *latex = [NSMutableArray array], *symbols = [NSMutableArray array];
	// The pictures of the letters: those a shape of Greek or International shows.
	NSMutableSet<NSString *> *letters = [NSMutableSet set];
	for (NSString *group in @[TSLaTeXPanelGroupGreek, TSLaTeXPanelGroupInternational])
		for (TSLaTeXPanelButton *button in [self.catalog defaultButtonsOfGroup:group])
			for (TSLaTeXPanelShape *shape in button.shapes)
				if (shape.pictureName != nil)
					[letters addObject:shape.pictureName];
	NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *texts = [NSMutableDictionary dictionary];
	NSMutableDictionary<NSString *, NSString *> *tips = [NSMutableDictionary dictionary];
	NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
	for (NSString *group in self.catalog.groups)
		for (TSLaTeXPanelButton *button in [self.catalog defaultButtonsOfGroup:group])
			for (TSLaTeXPanelShape *shape in button.shapes) {
				NSString *picture = shape.pictureName;
				if (picture == nil)
					continue;
				if (texts[picture] == nil) {
					[latex addObject:picture];
					texts[picture] = [NSMutableArray array];
				}
				NSString *command = [shape.defaultCommand ?: shape.command stringByTrimmingCharactersInSet:spaces];
				if ([command length] && ![texts[picture] containsObject:command])
					[texts[picture] addObject:command];
			}
	for (NSString *picture in latex)
		tips[picture] = [texts[picture] componentsJoinedByString:@"\n"];
	NSMutableArray<NSString *> *letterNames = [NSMutableArray array];
	for (NSString *picture in latex)
		if ([letters containsObject:picture])
			[letterNames addObject:picture];
	[latex removeObjectsInArray:letterNames];
	// The names of the generic icons are in Japanese: the tooltips show them in Japanese only.
	BOOL japanese = [self.language isEqualToString:@"ja"];
	for (NSDictionary<NSString *, NSString *> *icon in TSLaTeXPanelPictures.genericTemplateIcons) {
		NSString *name = icon[TSLaTeXPanelIconNameKey];
		if (name == nil)
			continue;
		[latex addObject:name];
		NSMutableArray<NSString *> *found = [NSMutableArray array];
		for (NSString *key in @[TSLaTeXPanelIconLabelKey, TSLaTeXPanelIconFilterKey, TSLaTeXPanelIconCommandKey])
			if ([icon[key] length])
				[found addObject:icon[key]];
		texts[name] = found;
		NSString *filter = icon[TSLaTeXPanelIconFilterKey] ?: @"";
		tips[name] = japanese && [icon[TSLaTeXPanelIconLabelKey] length] ? [NSString stringWithFormat:@"%@\n%@", icon[TSLaTeXPanelIconLabelKey], filter] : filter;
	}
	for (NSDictionary<NSString *, NSString *> *icon in TSLaTeXPanelPictures.genericSymbolIcons) {
		NSString *name = icon[TSLaTeXPanelIconNameKey];
		if (name == nil)
			continue;
		[symbols addObject:name];
		NSString *symbol = [name hasPrefix:@"sf:"] ? [name substringFromIndex:3] : name;
		NSMutableArray<NSString *> *found = [NSMutableArray arrayWithObject:symbol];
		if ([icon[TSLaTeXPanelIconLabelKey] length])
			[found addObject:icon[TSLaTeXPanelIconLabelKey]];
		texts[name] = found;
		tips[name] = japanese && [icon[TSLaTeXPanelIconLabelKey] length] ? [NSString stringWithFormat:@"%@\n%@", icon[TSLaTeXPanelIconLabelKey], symbol] : symbol;
	}
	self.latexNames = latex;
	self.letterNames = letterNames;
	self.symbolNames = symbols;
	self.filterTexts = texts;
	self.toolTips = tips;
}

- (NSArray<NSString *> *)filterTextsOfName:(NSString *)name
{
	return self.filterTexts[name] ?: @[];
}

- (NSString *)pictureMatchingCommand:(NSString *)command
{
	NSString *wanted = [command stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([wanted length] == 0)
		return nil;
	for (NSString *name in [self.latexNames arrayByAddingObjectsFromArray:self.letterNames])
		if (![name hasPrefix:@"tpl-"] && [self.filterTexts[name] containsObject:wanted])
			return name;
	return nil;
}

- (void)makePanel
{
	const NSSize size = NSMakeSize(560, 460);
	NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height) styleMask:NSWindowStyleMaskTitled
												  backing:NSBackingStoreBuffered defer:YES];
	panel.releasedWhenClosed = NO;
	NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
	panel.contentView = content;
	// The frames below are from the top.
	NSRect (^top)(CGFloat, CGFloat, CGFloat, CGFloat) = ^NSRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
		return NSMakeRect(x, size.height - y - h, w, h);
	};

	NSSegmentedControl *kind = [NSSegmentedControl segmentedControlWithLabels:@[
		NSLocalizedString(@"LaTeX", @"Settings › LaTeX Panel, the sheet of icons: the pictures of the panel and the templates of formulas"),
		NSLocalizedString(@"Letters", @"Settings › LaTeX Panel, the sheet of icons: the pictures of Greek and International"),
		NSLocalizedString(@"Symbols", @"Settings › LaTeX Panel, the sheet of icons: the SF Symbols")]
															  trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(kindChanged:)];
	// As wide as its labels need in every language, at least 240; the search field takes the rest of the row.
	[kind sizeToFit];
	kind.frame = top(20, 16, MAX(240, NSWidth(kind.frame)), 24);
	kind.selectedSegment = 0;
	kind.identifier = @"latexpanel.icons.kind";
	[content addSubview:kind];
	self.kindControl = kind;

	const CGFloat searchX = NSMaxX(kind.frame) + 12;
	NSSearchField *search = [[NSSearchField alloc] initWithFrame:top(searchX, 16, size.width - 20 - searchX, 24)];
	search.placeholderString = NSLocalizedString(@"Filter by Content", @"Settings › LaTeX Panel, the sheet of icons: the placeholder of its search field");
	search.delegate = self;
	search.identifier = @"latexpanel.icons.search";
	[content addSubview:search];
	self.searchField = search;

	NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:top(20, 52, 520, 340)];
	scroll.hasVerticalScroller = YES;
	scroll.borderType = NSBezelBorder;
	TSLaTeXPanelIconGrid *grid = [[TSLaTeXPanelIconGrid alloc] initWithFrame:NSMakeRect(0, 0, scroll.contentSize.width, scroll.contentSize.height)];
	__weak TSLaTeXPanelIconPicker *weakSelf = self;
	grid.filterTexts = ^NSArray<NSString *> *(NSString *name) { return [weakSelf filterTextsOfName:name]; };
	grid.toolTipOfName = ^NSString *(NSString *name) { return weakSelf.toolTips[name] ?: @""; };
	grid.onChange = ^{ [weakSelf updateChooseButton]; };
	grid.onDoubleClick = ^{ [weakSelf choose:nil]; };
	grid.identifier = @"latexpanel.icons.grid";
	scroll.documentView = grid;
	[content addSubview:scroll];
	self.scroll = scroll;
	self.grid = grid;

	NSButton *cancel = [NSButton buttonWithTitle:NSLocalizedString(@"Cancel", @"Cancel") target:self action:@selector(cancel:)];
	cancel.keyEquivalent = @"\e";
	cancel.frame = top(330, 410, 100, 32);
	[content addSubview:cancel];
	self.cancelButton = cancel;
	NSButton *choose = [NSButton buttonWithTitle:NSLocalizedString(@"Choose", @"Settings › LaTeX Panel, the sheet of icons: the button that takes the icon chosen") target:self action:@selector(choose:)];
	choose.keyEquivalent = @"\r";
	choose.frame = top(440, 410, 100, 32);
	[content addSubview:choose];
	self.chooseButton = choose;
	self.panel = panel;
}

- (TSLaTeXPanelIconKind)kind
{
	NSInteger segment = self.kindControl.selectedSegment;
	return segment == 2 ? TSLaTeXPanelIconKindSymbols : segment == 1 ? TSLaTeXPanelIconKindLetters : TSLaTeXPanelIconKindLaTeX;
}

- (void)showNamesOfKind
{
	TSLaTeXPanelIconKind kind = self.kind;
	self.grid.names = kind == TSLaTeXPanelIconKindSymbols ? self.symbolNames : kind == TSLaTeXPanelIconKindLetters ? self.letterNames : self.latexNames;
	[self.grid relayout];
	[self.grid scrollToSelection];
	[self updateChooseButton];
}

// The icon chosen is shown: one the kind or the filter leaves out is not what Choose takes.
- (nullable NSString *)shownSelection
{
	NSString *name = self.grid.selectedName;
	return name != nil && [self.grid.shownNames containsObject:name] ? name : nil;
}

- (void)updateChooseButton
{
	self.chooseButton.enabled = [self shownSelection] != nil;
}

- (void)prepareWithIcon:(NSString *)current command:(NSString *)command
{
	self.searchField.stringValue = @"";
	self.grid.filter = @"";
	NSString *chosen = current ?: [self pictureMatchingCommand:command];
	self.kindControl.selectedSegment = [chosen hasPrefix:@"sf:"] ? TSLaTeXPanelIconKindSymbols
		: chosen != nil && [self.letterNames containsObject:chosen] ? TSLaTeXPanelIconKindLetters : TSLaTeXPanelIconKindLaTeX;
	self.grid.selectedName = chosen;
	[self showNamesOfKind];
}

- (void)kindChanged:(id)sender
{
	[self showNamesOfKind];
}

- (void)showKind:(TSLaTeXPanelIconKind)kind
{
	self.kindControl.selectedSegment = kind;
	[self showNamesOfKind];
}

- (void)setFilter:(NSString *)text
{
	self.searchField.stringValue = text;
	self.grid.filter = text;
	[self.grid relayout];
	[self.grid scrollToSelection];
	[self updateChooseButton];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
	if (notification.object == self.searchField) {
		self.grid.filter = self.searchField.stringValue;
		[self.grid relayout];
		[self updateChooseButton];
	}
}

- (void)finish:(NSString *)icon
{
	NSWindow *parent = self.panel.sheetParent;
	if (parent != nil)
		[parent endSheet:self.panel];
	void (^completion)(NSString *) = self.completion;
	self.completion = nil;
	if (completion != nil)
		completion(icon);
}

- (IBAction)choose:(id)sender
{
	NSString *icon = [self shownSelection];
	if (icon == nil)
		return;
	[self finish:icon];
}

- (IBAction)cancel:(id)sender
{
	[self finish:nil];
}

@end
