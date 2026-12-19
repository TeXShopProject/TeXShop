// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelButtonGrid.h"
#import "TSLaTeXPanelLayout.h"

NSString *TSLaTeXPanelButtonViewIdentifier(NSString *buttonIdentifier)
{
	return [@"latexpanel.button." stringByAppendingString:buttonIdentifier];
}

@implementation TSLaTeXPanelGridItem

- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title pictureName:(NSString *)pictureName
				accessibilityLabel:(NSString *)accessibilityLabel changed:(BOOL)changed shapeCount:(NSUInteger)shapeCount
						   enabled:(BOOL)enabled
{
	return [self initWithIdentifier:identifier title:title pictureName:pictureName accessibilityLabel:accessibilityLabel changed:changed
						 shapeCount:shapeCount listedShapeCount:shapeCount enabled:enabled];
}

- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title pictureName:(NSString *)pictureName
				accessibilityLabel:(NSString *)accessibilityLabel changed:(BOOL)changed shapeCount:(NSUInteger)shapeCount
				  listedShapeCount:(NSUInteger)listedShapeCount enabled:(BOOL)enabled
{
	return [self initWithIdentifier:identifier title:title pictureName:pictureName accessibilityLabel:accessibilityLabel help:nil
							changed:changed userButton:NO movable:NO shapeCount:shapeCount listedShapeCount:listedShapeCount enabled:enabled];
}

- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title pictureName:(NSString *)pictureName
				accessibilityLabel:(NSString *)accessibilityLabel help:(NSString *)help changed:(BOOL)changed
						userButton:(BOOL)userButton movable:(BOOL)movable shapeCount:(NSUInteger)shapeCount
				  listedShapeCount:(NSUInteger)listedShapeCount enabled:(BOOL)enabled
{
	if ((self = [super init])) {
		_help = [help length] ? [help copy] : nil;
		_userButton = userButton;
		_movable = movable;
		_identifier = [identifier copy];
		_title = [title copy];
		// No picture is nil, never an empty name, so that equal items compare equal both ways.
		_pictureName = [pictureName length] ? [pictureName copy] : nil;
		_accessibilityLabel = [accessibilityLabel copy];
		_changed = changed;
		_shapeCount = shapeCount;
		_listedShapeCount = listedShapeCount;
		_enabled = enabled;
	}
	return self;
}

- (BOOL)isEqual:(id)object
{
	if (object == self)
		return YES;
	if (![object isKindOfClass:[TSLaTeXPanelGridItem class]])
		return NO;
	TSLaTeXPanelGridItem *other = object;
	return [self.identifier isEqualToString:other.identifier] && [self.title isEqualToString:other.title]
		&& (self.pictureName == nil ? other.pictureName == nil : [self.pictureName isEqualToString:other.pictureName ?: @""])
		&& [self.accessibilityLabel isEqualToString:other.accessibilityLabel] && self.changed == other.changed
		&& (self.help == nil ? other.help == nil : [self.help isEqualToString:other.help ?: @""])
		&& self.userButton == other.userButton && self.movable == other.movable
		&& self.shapeCount == other.shapeCount && self.listedShapeCount == other.listedShapeCount && self.enabled == other.enabled;
}

- (NSUInteger)hash
{
	return [self.identifier hash] ^ [self.title hash];
}

@end

@interface TSLaTeXPanelGridCell ()
@property (readwrite, nullable) TSLaTeXPanelGridItem *item;
@property (readwrite, getter=isSelected) BOOL selected;
@property (readwrite, getter=isDimmed) BOOL dimmed;
@property (readwrite) NSInteger emptyTag;
// An empty place a custom button is dragged over, where it would go.
@property (getter=isDropTarget) BOOL dropTarget;
@property BOOL fixedWidth;
@property (weak) TSLaTeXPanelButtonGrid *grid;
@end

@interface TSLaTeXPanelButtonGrid ()
@property (readwrite, copy) NSArray<TSLaTeXPanelGridCell *> *cells;
@property NSInteger rows, columns;
@property NSSize cellSize;
- (void)chooseCell:(TSLaTeXPanelGridCell *)cell;
- (NSArray<NSAccessibilityCustomAction *> *)accessibilityActionsOfCell:(TSLaTeXPanelGridCell *)cell;
@end

// The dot and the triangle: in the top left corner, clear of the bounds' corner, of the chevron (bottom right) and of
// the bracket sizes' marks (bottom left).
static const CGFloat TSMarkInset = 3, TSMarkSide = 6;

@implementation TSLaTeXPanelGridCell

- (CGFloat)magnification
{
	return MAX(1, self.grid.magnification);
}

- (BOOL)isFlipped
{
	return YES;
}

- (NSView *)hitTest:(NSPoint)point
{
	// The grid handles the clicks and drags.
	return nil;
}

+ (NSColor *)textColorOfItem:(TSLaTeXPanelGridItem *)item
{
	return item.enabled ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
}

- (void)drawRect:(NSRect)dirtyRect
{
	NSRect bounds = NSInsetRect([self bounds], 0.5, 0.5);
	TSLaTeXPanelGridItem *item = self.item;
	// The frame lies wholly inside the cell whatever its width (2 when selected, 1.5 for a custom
	// button, else 1), with the same outer corner.
	CGFloat frameWidth = item == nil ? 1 : (self.selected ? 2 : (item.userButton ? 1.5 : 1));
	CGFloat frameRadius = 6.5 - frameWidth / 2;
	NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect([self bounds], frameWidth / 2, frameWidth / 2)
														  xRadius:frameRadius yRadius:frameRadius];
	if (item == nil) {
		// An empty place: dashed, with a plus; tinted while a custom button is dragged over it.
		CGFloat dashes[] = {3, 3};
		[frame setLineDash:dashes count:2 phase:0];
		if (self.dropTarget) {
			[[[NSColor controlAccentColor] colorWithAlphaComponent:0.15] setFill];
			[frame fill];
			[[NSColor controlAccentColor] setStroke];
		} else
			[[NSColor tertiaryLabelColor] setStroke];
		[frame stroke];
		NSImage *plus = [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:nil];
		NSSize size = [plus size];
		[plus drawInRect:NSMakeRect(round(NSMidX(bounds) - size.width / 2), round(NSMidY(bounds) - size.height / 2), size.width, size.height)
				fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.4 respectFlipped:YES hints:nil];
		return;
	}
	CGContextRef context = [[NSGraphicsContext currentContext] CGContext];
	CGContextSaveGState(context);
	// A button the search does not find is drawn faint.
	if (self.dimmed)
		CGContextSetAlpha(context, 0.25);
	CGContextBeginTransparencyLayer(context, NULL);
	NSColor *custom = [TSLaTeXPanelButtonGrid customColor];
	if (self.selected) {
		[[[NSColor controlAccentColor] colorWithAlphaComponent:0.2] setFill];
		[frame fill];
		[[NSColor controlAccentColor] setStroke];
		[frame setLineWidth:2];
	} else if (item.userButton) {
		// A custom button: light blue, its frame too.
		[[custom colorWithAlphaComponent:0.16] setFill];
		[frame fill];
		[custom setStroke];
		[frame setLineWidth:1.5];
	} else
		[[NSColor separatorColor] setStroke];
	[frame stroke];
	if (self.dropTarget) {
		// Another custom button dragged over it, to change places.
		NSBezierPath *target = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 1, 1) xRadius:5 yRadius:5];
		[target setLineWidth:3];
		[[NSColor controlAccentColor] setStroke];
		[target stroke];
	}
	CGFloat fraction = item.enabled ? 1 : 0.4;
	BOOL variant = item.shapeCount >= 2;
	NSRect room = [self bounds];
	room.size.width = [TSLaTeXPanelLayout titleWidthInCellWidth:NSWidth(room) hasVariant:variant];
	NSString *pictureName = item.pictureName;
	NSImage *picture = [TSLaTeXPanelPictures pictureNamed:pictureName];
	if (picture != nil) {
		NSSize size = [picture size];
		NSRect inner = NSInsetRect(room, 2, 2);
		CGFloat scale = MIN([self magnification], MIN(NSWidth(inner) / MAX(size.width, 1), NSHeight(inner) / MAX(size.height, 1)));
		NSSize shown = NSMakeSize(size.width * scale, size.height * scale);
		[picture drawInRect:NSMakeRect(round(NSMidX(inner) - shown.width / 2), round(NSMidY(inner) - shown.height / 2), shown.width, shown.height)
				   fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:fraction respectFlipped:YES hints:nil];
	} else {
		NSFont *font = [NSFont systemFontOfSize:[NSFont systemFontSize] * [self magnification]];
		if (self.fixedWidth)
			font = [TSLaTeXPanelLayout fontForTitle:item.title font:font width:NSWidth(room) - 4];
		NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
		[centered setAlignment:NSTextAlignmentCenter];
		[centered setLineBreakMode:NSLineBreakByTruncatingMiddle];
		NSDictionary *attributes = @{NSFontAttributeName: font, NSParagraphStyleAttributeName: centered,
			NSForegroundColorAttributeName: [TSLaTeXPanelGridCell textColorOfItem:item]};
		CGFloat height = ceil([font ascender] - [font descender]);
		[item.title drawInRect:NSMakeRect(NSMinX(room) + 2, round(NSMidY(room) - height / 2), NSWidth(room) - 4, height) withAttributes:attributes];
	}
	if (item.userButton) {
		// The triangle of a custom button, in its corner.
		NSBezierPath *triangle = [NSBezierPath bezierPath];
		[triangle moveToPoint:NSMakePoint(NSMinX(bounds) + 0.5, NSMinY(bounds) + 0.5)];
		[triangle lineToPoint:NSMakePoint(NSMinX(bounds) + 11, NSMinY(bounds) + 0.5)];
		[triangle lineToPoint:NSMakePoint(NSMinX(bounds) + 0.5, NSMinY(bounds) + 11)];
		[triangle closePath];
		[custom setFill];
		[triangle fill];
	} else if (item.changed) {
		[[NSColor controlAccentColor] setFill];
		[[NSBezierPath bezierPathWithOvalInRect:NSInsetRect([TSLaTeXPanelButtonGrid markRect], 0.5, 0.5)] fill];
	}
	if (variant) {
		// In the color of the cell's text (the template alone would draw black, lost on a dark cell).
		NSImageSymbolConfiguration *size = [NSImageSymbolConfiguration configurationWithPointSize:7 weight:NSFontWeightBold];
		NSImage *chevron = [[NSImage imageWithSystemSymbolName:@"chevron.down" accessibilityDescription:nil] imageWithSymbolConfiguration:size];
		NSColor *color = [TSLaTeXPanelGridCell textColorOfItem:item];
		NSSize image = [chevron size];
		const CGFloat side = TSLaTeXPanelVariantCorner;
		NSRect corner = NSMakeRect(NSMaxX([self bounds]) - side, NSMaxY([self bounds]) - side, side, side);
		NSRect place = NSMakeRect(round(NSMidX(corner) - image.width / 2) - 1, round(NSMidY(corner) - image.height / 2) - 1, image.width, image.height);
		if (chevron != nil) {
			NSImage *tinted = [NSImage imageWithSize:image flipped:NO drawingHandler:^BOOL(NSRect rect) {
				[chevron drawInRect:rect];
				[color set];
				NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
				return YES;
			}];
			[tinted drawInRect:place fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
		}
	}
	CGContextEndTransparencyLayer(context);
	CGContextRestoreGState(context);
}

// The corner of the chevron of a button with other shapes, where a click opens their menu.
- (NSRect)chevronRect
{
	const CGFloat side = TSLaTeXPanelVariantCorner;
	return NSMakeRect(NSMaxX([self bounds]) - side - 3, NSMaxY([self bounds]) - side - 3, side + 3, side + 3);
}

#pragma mark Accessibility

- (BOOL)isAccessibilityElement
{
	return YES;
}

- (NSAccessibilityRole)accessibilityRole
{
	return NSAccessibilityButtonRole;
}

- (NSString *)accessibilityLabel
{
	return self.item != nil ? self.item.accessibilityLabel : NSLocalizedString(@"Add Button", @"Settings › LaTeX Panel: an empty place of a page, which adds a custom button");
}

- (NSString *)accessibilityHelp
{
	return self.item.help;
}

- (NSArray<NSAccessibilityCustomAction *> *)accessibilityCustomActions
{
	TSLaTeXPanelButtonGrid *grid = self.grid;
	return grid != nil && self.item != nil ? [grid accessibilityActionsOfCell:self] : @[];
}

- (id)accessibilityValue
{
	TSLaTeXPanelGridItem *item = self.item;
	if (item == nil)
		return nil;
	NSMutableArray<NSString *> *parts = [NSMutableArray array];
	if (item.changed)
		[parts addObject:NSLocalizedString(@"Changed", @"Settings › LaTeX Panel: a button changed from its default, as VoiceOver reads it")];
	// The shapes the list shows, drafts too; the chevron alone goes by the usable ones.
	if (item.listedShapeCount == 1)
		[parts addObject:NSLocalizedString(@"1 shape", @"Settings › LaTeX Panel: a button with one shape, as VoiceOver reads it")];
	else
		[parts addObject:[NSString localizedStringWithFormat:NSLocalizedString(@"%lu shapes", @"Settings › LaTeX Panel: how many shapes a button has, as VoiceOver reads it"), (unsigned long)item.listedShapeCount]];
	return [parts componentsJoinedByString:@", "];
}

- (BOOL)isAccessibilitySelected
{
	return self.selected;
}

- (BOOL)accessibilityPerformPress
{
	TSLaTeXPanelButtonGrid *grid = self.grid;
	if (grid == nil)
		return NO;
	[grid clickCell:self];
	return YES;
}

@end

@implementation TSLaTeXPanelButtonGrid

- (instancetype)initWithFrame:(NSRect)frameRect
{
	if ((self = [super initWithFrame:frameRect])) {
		_cells = @[];
		[self setAccessibilityRole:NSAccessibilityGroupRole];
	}
	return self;
}

- (BOOL)isFlipped
{
	return YES;
}

- (BOOL)acceptsFirstResponder
{
	return YES;
}

- (BOOL)becomeFirstResponder
{
	[self setNeedsDisplay:YES];
	return YES;
}

- (NSSize)intrinsicContentSize
{
	if (self.columns <= 0 || self.rows <= 0)
		return NSMakeSize(0, 0);
	return NSMakeSize(self.columns * self.cellSize.width + (self.columns - 1) * TSLaTeXPanelCellSpacing,
					  self.rows * self.cellSize.height + (self.rows - 1) * TSLaTeXPanelCellSpacing);
}

- (void)showItems:(NSArray *)places rows:(NSInteger)rows columns:(NSInteger)columns cellSize:(NSSize)cellSize fixedWidth:(BOOL)fixedWidth
{
	for (NSView *view in [self.cells copy])
		[view removeFromSuperview];
	self.rows = rows;
	self.columns = columns;
	self.cellSize = cellSize;
	NSMutableArray<TSLaTeXPanelGridCell *> *cells = [NSMutableArray array];
	NSSet<NSString *> *matching = self.matchingIdentifiers;
	for (NSInteger index = 0; index < rows * columns && index < (NSInteger)[places count]; index++) {
		id place = places[(NSUInteger)index];
		TSLaTeXPanelGridItem *item = [place isKindOfClass:[TSLaTeXPanelGridItem class]] ? place : nil;
		NSNumber *emptyTag = [place isKindOfClass:[NSNumber class]] ? place : nil;
		if (item == nil && emptyTag == nil)
			continue;
		NSInteger row = index / columns, column = index % columns;
		TSLaTeXPanelGridCell *cell = [[TSLaTeXPanelGridCell alloc] initWithFrame:NSMakeRect(column * (cellSize.width + TSLaTeXPanelCellSpacing),
			row * (cellSize.height + TSLaTeXPanelCellSpacing), cellSize.width, cellSize.height)];
		cell.item = item;
		cell.emptyTag = emptyTag != nil ? [emptyTag integerValue] : NSNotFound;
		cell.grid = self;
		cell.fixedWidth = fixedWidth;
		cell.selected = item != nil && [item.identifier isEqualToString:self.selectedIdentifier ?: @""];
		cell.dimmed = item != nil && matching != nil && ![matching containsObject:item.identifier];
		if (item != nil)
			[cell setIdentifier:TSLaTeXPanelButtonViewIdentifier(item.identifier)];
		[cell setToolTip:item == nil ? [cell accessibilityLabel] : item.help ?: item.accessibilityLabel];
		[self addSubview:cell];
		[cells addObject:cell];
	}
	self.cells = cells;
	[self invalidateIntrinsicContentSize];
	[self setFrameSize:[self intrinsicContentSize]];
	[self setNeedsDisplay:YES];
}

- (void)setMatchingIdentifiers:(NSSet<NSString *> *)matchingIdentifiers
{
	_matchingIdentifiers = [matchingIdentifiers copy];
	for (TSLaTeXPanelGridCell *cell in self.cells) {
		BOOL dimmed = cell.item != nil && matchingIdentifiers != nil && ![matchingIdentifiers containsObject:cell.item.identifier];
		if (cell.dimmed != dimmed) {
			cell.dimmed = dimmed;
			[cell setNeedsDisplay:YES];
		}
	}
}

- (NSUInteger)emptyPlaceCount
{
	NSUInteger count = 0;
	for (TSLaTeXPanelGridCell *cell in self.cells)
		if (cell.item == nil)
			count++;
	return count;
}

- (void)setSelectedIdentifier:(NSString *)selectedIdentifier
{
	_selectedIdentifier = [selectedIdentifier copy];
	for (TSLaTeXPanelGridCell *cell in self.cells) {
		BOOL selected = cell.item != nil && [cell.item.identifier isEqualToString:selectedIdentifier ?: @""];
		if (cell.selected != selected) {
			cell.selected = selected;
			[cell setNeedsDisplay:YES];
		}
	}
}

- (TSLaTeXPanelGridCell *)cellOfButton:(NSString *)identifier
{
	for (TSLaTeXPanelGridCell *cell in self.cells)
		if ([cell.item.identifier isEqualToString:identifier])
			return cell;
	return nil;
}

- (void)chooseCell:(TSLaTeXPanelGridCell *)cell
{
	TSLaTeXPanelGridItem *item = cell.item;
	if (item == nil)
		return;
	[self setSelectedIdentifier:item.identifier];
	[cell scrollRectToVisible:[cell bounds]];
	NSAccessibilityPostNotification(cell, NSAccessibilityFocusedUIElementChangedNotification);
	[self.delegate grid:self didChooseButton:item.identifier];
}

- (void)clickCell:(TSLaTeXPanelGridCell *)cell
{
	if (cell.item != nil)
		[self chooseCell:cell];
	else if (cell.emptyTag != NSNotFound)
		[self.delegate grid:self addButtonAtTag:cell.emptyTag];
}

- (void)dragCell:(TSLaTeXPanelGridCell *)cell onto:(nullable TSLaTeXPanelGridCell *)target
{
	TSLaTeXPanelGridItem *item = cell.item;
	id<TSLaTeXPanelButtonGridDelegate> delegate = self.delegate;
	if (item == nil || !item.movable || target == nil || target == cell)
		return;
	// A custom button goes to an empty place of its page, or changes places with another custom button there; the
	// buttons TeXShop comes with stay where they are.
	if (target.item == nil && target.emptyTag != NSNotFound)
		[delegate grid:self moveButton:item.identifier toTag:target.emptyTag];
	else if (target.item.movable)
		[delegate grid:self swapButton:item.identifier withButton:target.item.identifier];
}

- (TSLaTeXPanelGridCell *)cellOfEmptyTag:(NSInteger)tag
{
	for (TSLaTeXPanelGridCell *cell in self.cells)
		if (cell.item == nil && cell.emptyTag == tag && tag != NSNotFound)
			return cell;
	return nil;
}

+ (NSRect)markRect
{
	return NSMakeRect(TSMarkInset, TSMarkInset, TSMarkSide, TSMarkSide);
}

+ (NSColor *)customColor
{
	return [NSColor systemTealColor];
}

- (NSArray<NSAccessibilityCustomAction *> *)accessibilityActionsOfCell:(TSLaTeXPanelGridCell *)cell
{
	id<TSLaTeXPanelButtonGridDelegate> delegate = self.delegate;
	NSString *identifier = cell.item.identifier;
	if (identifier == nil || ![delegate respondsToSelector:@selector(grid:accessibilityActionsOfButton:)])
		return @[];
	return [delegate grid:self accessibilityActionsOfButton:identifier];
}

- (nullable TSLaTeXPanelGridCell *)cellAtPoint:(NSPoint)point
{
	for (TSLaTeXPanelGridCell *cell in self.cells)
		if (NSPointInRect(point, [cell frame]))
			return cell;
	return nil;
}

- (void)mouseDown:(NSEvent *)event
{
	[[self window] makeFirstResponder:self];
	NSPoint start = [self convertPoint:[event locationInWindow] fromView:nil];
	TSLaTeXPanelGridCell *cell = [self cellAtPoint:start];
	if (cell == nil)
		return;
	id<TSLaTeXPanelButtonGridDelegate> delegate = self.delegate;
	TSLaTeXPanelGridItem *item = cell.item;
	if (item == nil) {
		[self clickCell:cell];
		return;
	}
	if ([event clickCount] == 2 && [delegate respondsToSelector:@selector(grid:insertButton:)]) {
		[delegate grid:self insertButton:item.identifier];
		return;
	}
	[self chooseCell:cell];
	// Choosing may have made the cells again: the cell of the button now, by its identifier.
	cell = [self cellOfButton:item.identifier];
	if (cell == nil)
		return;
	item = cell.item;
	if (item.shapeCount >= 2 && NSPointInRect([cell convertPoint:start fromView:self], [cell chevronRect])
		&& [delegate respondsToSelector:@selector(grid:showShapesOfButton:below:)]) {
		[delegate grid:self showShapesOfButton:item.identifier below:[cell frame]];
		return;
	}
	if (!item.movable)
		return;
	// A custom button dragged to an empty place of its page, or onto another custom button.
	NSRect home = [cell frame];
	BOOL dragging = NO;
	TSLaTeXPanelGridCell *over = nil;
	while (YES) {
		NSEvent *next = [[self window] nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
		if (next == nil)
			break;
		NSPoint point = [self convertPoint:[next locationInWindow] fromView:nil];
		if ([next type] == NSEventTypeLeftMouseUp) {
			if ([cell superview] != self)
				break;
			[cell setFrame:home];
			over.dropTarget = NO;
			[over setNeedsDisplay:YES];
			if (dragging)
				[self dragCell:cell onto:[self cellAtPoint:point except:cell]];
			break;
		}
		if (!dragging && hypot(point.x - start.x, point.y - start.y) < 3)
			continue;
		// The cells made again meanwhile (the stored value changed): the drag ends.
		if ([cell superview] != self)
			break;
		dragging = YES;
		[cell setFrameOrigin:NSMakePoint(NSMinX(home) + point.x - start.x, NSMinY(home) + point.y - start.y)];
		[self addSubview:cell positioned:NSWindowAbove relativeTo:nil];
		TSLaTeXPanelGridCell *target = [self cellAtPoint:point except:cell];
		if (target != nil && target.item != nil && !target.item.movable)
			target = nil;
		if (target != over) {
			over.dropTarget = NO;
			[over setNeedsDisplay:YES];
			target.dropTarget = YES;
			[target setNeedsDisplay:YES];
			over = target;
		}
	}
}

- (nullable TSLaTeXPanelGridCell *)cellAtPoint:(NSPoint)point except:(TSLaTeXPanelGridCell *)except
{
	for (TSLaTeXPanelGridCell *cell in self.cells)
		if (cell != except && NSPointInRect(point, [cell frame]))
			return cell;
	return nil;
}

- (void)moveSelectionByColumns:(NSInteger)dx rows:(NSInteger)dy
{
	NSArray<TSLaTeXPanelGridCell *> *cells = self.cells;
	NSString *selected = self.selectedIdentifier;
	TSLaTeXPanelGridCell *current = selected != nil ? [self cellOfButton:selected] : nil;
	if (current == nil) {
		for (TSLaTeXPanelGridCell *cell in cells)
			if (cell.item != nil) {
				[self chooseCell:cell];
				return;
			}
		return;
	}
	// The nearest button in the direction: along the row or column first, then the closest.
	NSPoint from = NSMakePoint(NSMidX([current frame]), NSMidY([current frame]));
	TSLaTeXPanelGridCell *best = nil;
	CGFloat bestScore = CGFLOAT_MAX;
	for (TSLaTeXPanelGridCell *cell in cells) {
		if (cell == current || cell.item == nil)
			continue;
		CGFloat x = NSMidX([cell frame]) - from.x, y = NSMidY([cell frame]) - from.y;
		CGFloat along = dx != 0 ? x * dx : y * dy, across = dx != 0 ? fabs(y) : fabs(x);
		if (along <= 0.5)
			continue;
		CGFloat score = across * 1000 + along;
		if (score < bestScore) {
			bestScore = score;
			best = cell;
		}
	}
	if (best != nil)
		[self chooseCell:best];
	else
		NSBeep();
}

- (void)keyDown:(NSEvent *)event
{
	NSString *characters = [event charactersIgnoringModifiers];
	unichar c = [characters length] ? [characters characterAtIndex:0] : 0;
	switch (c) {
		case NSLeftArrowFunctionKey: [self moveSelectionByColumns:-1 rows:0]; return;
		case NSRightArrowFunctionKey: [self moveSelectionByColumns:1 rows:0]; return;
		case NSUpArrowFunctionKey: [self moveSelectionByColumns:0 rows:-1]; return;
		case NSDownArrowFunctionKey: [self moveSelectionByColumns:0 rows:1]; return;
		default: [super keyDown:event];
	}
}

- (void)drawRect:(NSRect)dirtyRect
{
	NSString *selected = self.selectedIdentifier;
	if ([[self window] firstResponder] == self && selected != nil) {
		TSLaTeXPanelGridCell *cell = [self cellOfButton:selected];
		if (cell != nil) {
			[NSGraphicsContext saveGraphicsState];
			NSSetFocusRingStyle(NSFocusRingOnly);
			[[NSBezierPath bezierPathWithRoundedRect:[cell frame] xRadius:6 yRadius:6] fill];
			[NSGraphicsContext restoreGraphicsState];
		}
	}
}

- (NSArray *)accessibilityChildren
{
	return self.cells;
}

@end
