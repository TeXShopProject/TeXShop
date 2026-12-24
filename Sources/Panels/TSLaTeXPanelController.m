/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2005 Richard Koch
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * $Id: TSLaTeXPanelController.m 254 2007-06-03 21:09:25Z fingolfin $
 *
 * Created by lenglin on Sun Aug 26 2001.
 *
 */

#import "TSLaTeXPanelController.h"
#import "TSLaTeXPanelStore.h"
#import "TSLaTeXPanelLayout.h"
#import "TSSpecialInsertion.h"
#import "globals.h"
#import <objc/runtime.h>

// A window of a document that is not a window controller's: a Preview tied to its document by the nib.
@protocol TSLaTeXPanelDocumentWindow
- (nullable id)document;
@end

// The test document of Settings (TSTestDocumentView), found by its class name: the panel is also built without it.
@protocol TSLaTeXPanelTestDocument
- (BOOL)insertSpecial:(NSString *)string undoActionName:(nullable NSString *)undoActionName;
@end

// The buttons of the panel: a frame with rounded corners as large as the button, filled under the pointer
// and when pressed, or drawn as a thin outline all the time when LPanelOutlines is NO. The buttons come from
// the compiled panels as NSButtonCell; they become this class, which adds no storage of its own.
@interface TSLaTeXPanelButtonCell : NSButtonCell
@end

// Whether a button shows its frame only under the pointer. The compiled panels ask AppKit for that
// (showsBorderOnlyWhileMouseInside), but AppKit's note of the button under the pointer goes wrong: after a page
// was hidden and shown again, it no longer said that the pointer had left a button, and the buttons the pointer
// had passed over stayed filled. The panel keeps the choice itself, and fills the frame where the pointer is
// when the button is drawn (arrangeControls, TSLaTeXPanelPointerWatcher).
static const void *TSOutlineOnHoverKey = &TSOutlineOnHoverKey;

static BOOL TSShowsOutlineOnHover(NSCell *cell)
{
	return [objc_getAssociatedObject(cell, TSOutlineOnHoverKey) boolValue];
}

// The width of the panel's content the user has given it (chosenContentWidth).
static NSString *const TSPanelWidthKey = @"LPanelWidth";

// What makes the VoiceOver actions of a button each time they are asked for (applyButtons).
static const void *TSActionMakerKey = &TSActionMakerKey;
typedef NSArray<NSAccessibilityCustomAction *> *_Nullable (^TSActionMaker)(void);
// Whether a button may show its frame only under the pointer, as LPanelOutlines asks (arrangeControls).
static const void *TSOutlineCandidateKey = &TSOutlineCandidateKey;
static const void *TSFloatingContext = &TSFloatingContext;
// Whether a button is one of the user's (one put in an empty place): it has the
// small triangle of the settings in its top left corner (§3.2). The dot of a changed button is not shown on the panel.
static const void *TSUserButtonKey = &TSUserButtonKey;
// Whether a button is put in an empty place of its page: its title and chevron count for no size (§4.6).
static const void *TSPlacedButtonKey = &TSPlacedButtonKey;

static BOOL TSIsUserButton(NSCell *cell)
{
	return [objc_getAssociatedObject(cell, TSUserButtonKey) boolValue];
}

static BOOL TSIsPlacedButton(NSCell *cell)
{
	return [objc_getAssociatedObject(cell, TSPlacedButtonKey) boolValue];
}

// The side of the triangle of a button of the user's, and how far it is from the corner of the button's frame.
static const CGFloat TSUserTriangleSide = 6, TSUserTriangleInset = 3;

// The triangle of a button of the user's, in its top left corner, in the color of the settings' marks.
static NSBezierPath *TSUserTriangle(NSRect frame, BOOL flipped)
{
	CGFloat left = NSMinX(frame) + TSUserTriangleInset;
	CGFloat top = flipped ? NSMinY(frame) + TSUserTriangleInset : NSMaxY(frame) - TSUserTriangleInset;
	CGFloat down = flipped ? TSUserTriangleSide : -TSUserTriangleSide;
	NSBezierPath *triangle = [NSBezierPath bezierPath];
	[triangle moveToPoint:NSMakePoint(left, top)];
	[triangle lineToPoint:NSMakePoint(left + TSUserTriangleSide, top)];
	[triangle lineToPoint:NSMakePoint(left, top + down)];
	[triangle closePath];
	return triangle;
}

@implementation TSLaTeXPanelButtonCell

- (NSArray<NSAccessibilityCustomAction *> *)accessibilityCustomActions
{
	TSActionMaker make = objc_getAssociatedObject(self, TSActionMakerKey);
	return make != nil ? make() : [super accessibilityCustomActions];
}

// Whether the pointer is over the frame of a button now.
static BOOL TSPointerIsOver(NSRect frame, NSView *view)
{
	NSWindow *window = [view window];
	if (window == nil || ![window isVisible] || [view isHiddenOrHasHiddenAncestor])
		return NO;
	NSPoint pointer = [view convertPoint:[window mouseLocationOutsideOfEventStream] fromView:nil];
	return NSMouseInRect(pointer, frame, [view isFlipped]);
}

- (void)drawWithFrame:(NSRect)frame inView:(NSView *)controlView
{
	[super drawWithFrame:frame inView:controlView];
	if (TSIsUserButton(self)) {
		[[NSColor tertiaryLabelColor] setFill];
		[TSUserTriangle(frame, [controlView isFlipped]) fill];
	}
}

- (void)drawBezelWithFrame:(NSRect)frame inView:(NSView *)controlView
{
	NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(frame, 0.5, 0.5) xRadius:6 yRadius:6];
	BOOL onHover = TSShowsOutlineOnHover(self);
	if ([self isHighlighted] || (onHover && TSPointerIsOver(frame, controlView))) {
		[([self isHighlighted] ? [NSColor tertiaryLabelColor] : [NSColor quaternaryLabelColor]) setFill];
		[shape fill];
	} else if (!onHover) {
		[[NSColor separatorColor] setStroke];
		[shape setLineWidth:1];
		[shape stroke];
	}
}

@end

// A button with other shapes of its symbol: a small chevron in its lower right corner opens a menu of the shapes.
// Like TSLaTeXPanelButtonCell, it adds no storage; the store keeps the shapes.
@interface TSLaTeXPanelVariantButtonCell : TSLaTeXPanelButtonCell
@end

// The corner of a button with other shapes, where the chevron is and a click opens the menu.
static NSRect TSVariantCorner(NSRect frame, BOOL flipped)
{
	const CGFloat side = TSLaTeXPanelVariantCorner;
	return NSMakeRect(NSMaxX(frame) - side, flipped ? NSMaxY(frame) - side : NSMinY(frame), side, side);
}

@implementation TSLaTeXPanelVariantButtonCell

// A title keeps clear of the corner of the chevron.
- (NSRect)drawTitle:(NSAttributedString *)title withFrame:(NSRect)frame inView:(NSView *)controlView
{
	frame.size.width = [TSLaTeXPanelLayout titleWidthInCellWidth:NSWidth(frame) hasVariant:YES];
	return [super drawTitle:title withFrame:frame inView:controlView];
}

- (void)drawWithFrame:(NSRect)frame inView:(NSView *)controlView
{
	[super drawWithFrame:frame inView:controlView];
	NSImageSymbolConfiguration *size = [NSImageSymbolConfiguration configurationWithPointSize:7 weight:NSFontWeightBold];
	NSImage *chevron = [[NSImage imageWithSystemSymbolName:@"chevron.down" accessibilityDescription:nil]
		imageWithSymbolConfiguration:size];
	if (chevron == nil)
		return;
	NSRect corner = TSVariantCorner(frame, [controlView isFlipped]);
	NSSize image = [chevron size];
	NSRect target = NSMakeRect(round(NSMidX(corner) - image.width / 2) - 1, round(NSMidY(corner) - image.height / 2) - 1,
							   image.width, image.height);
	// The chevron in the secondary color of text, as the chevrons of pull-down buttons.
	NSImage *tinted = [NSImage imageWithSize:image flipped:NO drawingHandler:^BOOL(NSRect rect) {
		[chevron drawInRect:rect];
		[[NSColor secondaryLabelColor] set];
		NSRectFillUsingOperation(rect, NSCompositingOperationSourceIn);
		return YES;
	}];
	[tinted drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1
		respectFlipped:YES hints:nil];
}

@end

// Draws a matrix of buttons again as the pointer enters it, moves over it and leaves it, so that a filled frame
// follows the pointer (TSPointerIsOver). The owner of the matrix's tracking area; the controller keeps it.
@interface TSLaTeXPanelPointerWatcher : NSObject
@property (weak) NSMatrix *matrix;
@end

@implementation TSLaTeXPanelPointerWatcher

- (void)mouseEntered:(NSEvent *)event
{
	[self.matrix setNeedsDisplay:YES];
}

- (void)mouseMoved:(NSEvent *)event
{
	[self.matrix setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event
{
	[self.matrix setNeedsDisplay:YES];
}

@end

// What a menu item of a button is for: the button and its group, and the shape it chooses (empty for Insert and Edit
// This Button…). Used, the item finds them again by these IDs, not by the place the button had.
@interface TSLaTeXPanelShapeChoice : NSObject
@property (copy) NSString *button;
@property (copy) NSString *shape;
@property (copy) NSString *group;
@end

@implementation TSLaTeXPanelShapeChoice
@end

@interface TSLaTeXPanelController () <NSMenuDelegate>
// The button last inserted from, by its ID: the gear opens the settings at the group it is shown in then (§3.2).
@property (copy, nullable) NSString *lastButton;
// The two groups of buttons: symbols above, environments below. Each shows the page chosen with the
// segmented control above it.
@property (strong) NSArray<NSTabView *> *buttonPages;
@property (strong) NSArray<NSSegmentedControl *> *pageChoosers;
// The user's page, in the lower row while it has a button.
@property (strong, nullable) NSMatrix *userMatrix;
@property (strong, nullable) NSTabViewItem *userItem;
// The owners of the tracking areas of the matrices of buttons.
@property (strong) NSMutableArray<TSLaTeXPanelPointerWatcher *> *pointerWatchers;
// The button that opens the LaTeX Panel settings, beside the segmented control of the lower group.
@property (strong) NSButton *settingsButton;
// Where a group scrolls sideways when the screen is too narrow for it, and where everything scrolls when the window
// would still not fit (layoutPagesKeepingTop:).
@property (strong) NSArray<NSScrollView *> *pageScrolls;
@property (strong) NSScrollView *wholeScroll;
// What the layout depends on as it was last laid out: the titles of the buttons and which have other shapes.
@property (copy) NSArray<NSString *> *laidOutFaces;
// The width of the content the user has given the panel by dragging its side (LPanelWidth), 0 for none: the buttons of
// the lower row grow with it, all in one proportion, from the width the panel needs (naturalContentWidth), the least
// it can be made. Its height stays as its buttons need.
@property CGFloat chosenContentWidth;
@property CGFloat naturalContentWidth;
// The width of the content as the panel was last laid out.
@property CGFloat laidOutContentWidth;
// A width the panel was given otherwise than by a side dragged, followed until the screen changes (panelDidResize:).
@property CGFloat transientContentWidth;
@property BOOL observesOutlines;
// While the panel is laid out, or is shown or hidden, and follows the screen it goes by after (followScreenAfter:):
// a notice that the screen may have changed then only marks the screen to be asked, and the notice that it has
// changed marks the panel to be laid out again; both are done when the layout is.
@property BOOL laysOutPages;
@property BOOL screenToBeAsked;
@property BOOL toBeLaidOutAgain;
// Whether the panel is open: shown from the menu or as a source comes to the front, until it is hidden as a Preview
// does or begins to close. It stays open while TeXShop is inactive and AppKit hides it (hidesOnDeactivate).
@property (nonatomic) BOOL panelOpen;
// Whether TeXShop is inactive, as its notices tell (not known inactive before the first of them).
@property (nonatomic) BOOL applicationInactive;
// Whether the panel is on the active Space: its window's, a panel not made yet taken as on it.
@property (nonatomic, readonly) BOOL onActiveSpace;
// Whether the panel is shown, as the screen it goes by and its place go (TSLaTeXPanelLayout panelShown): open, TeXShop
// active (or the panel an ordinary window, PanelsFloat NO) and on the active Space. Covered by other windows, it is
// still shown.
@property (nonatomic, readonly) BOOL referenceShown;
// Whether the panel was shown as it last followed the screen (followScreenAfter:), to find it being shown again.
@property BOOL followedShown;
// Whether the panel fitted inside the screen it goes by as it was hidden: only then is it kept inside the screen it is
// shown on next, never a panel moved partly off its screen before.
@property BOOL fitWhenHidden;
// Whether Settings is the key window (keyWindowDidChange:): the panel does not float over it.
@property BOOL settingsKey;
// Whether AppKit hides the panel while TeXShop is inactive (PanelsFloat).
@property (nonatomic, readonly) BOOL hidesWhileInactive;
// Whether the panel follows PanelsFloat (windowDidLoad until dealloc).
@property BOOL observesFloating;
@end

@implementation TSLaTeXPanelController

static id _sharedInstance = nil;

+ (instancetype)sharedInstance
{
	if (_sharedInstance == nil)
	{
		_sharedInstance = [[TSLaTeXPanelController alloc] initWithWindowNibName:@"completionpanel1.2"];
	}
	return _sharedInstance;
}

- (id)init
{
	if ((self = [super init])) {
		shown = NO;
	}
	return self;
}

// Every way of making the panel comes here: TeXShop becoming inactive or active is followed from the start, as the
// panel may be made while TeXShop is inactive.
- (instancetype)initWithWindow:(nullable NSWindow *)window
{
	if ((self = [super initWithWindow:window])) {
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationActiveDidChange:)
													 name:NSApplicationDidResignActiveNotification object:nil];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationActiveDidChange:)
													 name:NSApplicationDidBecomeActiveNotification object:nil];
		// Another Space made active: the panel may be left on the one before, out of sight though TeXShop is active.
		[[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(activeSpaceDidChange:)
																   name:NSWorkspaceActiveSpaceDidChangeNotification object:nil];
	}
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
	if (self.observesOutlines)
		[[NSUserDefaults standardUserDefaults] removeObserver:self forKeyPath:LPanelOutlinesKey context:(void *)TSOutlineCandidateKey];
	if (self.observesFloating)
		[[NSUserDefaults standardUserDefaults] removeObserver:self forKeyPath:PanelsFloatKey context:(void *)TSFloatingContext];
}

// The matrix of a group's buttons; nil for one not made yet (Arrows & Logic before the nib is arranged).
- (nullable NSMatrix *)matrixOfGroup:(NSString *)group
{
	if ([group isEqualToString:TSLaTeXPanelGroupMath])
		return mathbuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupGreek])
		return greekbuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupSymbols])
		return symbolsbuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupArrowsLogic])
		return arrowsbuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupInternational])
		return intlbuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupFunctions])
		return functionsbuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupEnvironments])
		return environbuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupTypeface])
		return typefacebuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupCustomized])
		return custombuttonmatrix;
	if ([group isEqualToString:TSLaTeXPanelGroupUser])
		return self.userMatrix;
	return nil;
}

// Every matrix of buttons the panel has, in the order of the catalog's groups.
- (NSArray<NSMatrix *> *)allMatrices
{
	NSMutableArray<NSMatrix *> *matrices = [NSMutableArray array];
	for (NSString *group in [TSLaTeXPanelStore sharedStore].catalog.groups) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		if (matrix != nil)
			[matrices addObject:matrix];
	}
	return matrices;
}

// The matrices whose cells keep their width (the symbols and International): a title there is set smaller first.
- (NSArray<NSMatrix *> *)fixedWidthMatrices
{
	NSMutableArray<NSMatrix *> *matrices = [NSMutableArray array];
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	for (NSString *group in catalog.groups) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		if (matrix != nil && ![catalog groupHasVariableWidth:group])
			[matrices addObject:matrix];
	}
	return matrices;
}

#pragma mark The pages as the catalog has them

// The tab view item, among those of the tab views, whose view holds a matrix.
static NSTabViewItem *TSItemHolding(NSArray<NSTabView *> *tabViews, NSMatrix *matrix)
{
	for (NSTabView *tabs in tabViews)
		for (NSTabViewItem *item in [tabs tabViewItems])
			if ([item view] != nil && [matrix isDescendantOf:[item view]])
				return item;
	return nil;
}

// The two tab views of the compiled panel, the upper one first.
- (NSArray<NSTabView *> *)compiledTabViews
{
	NSMutableArray<NSTabView *> *pages = [NSMutableArray array];
	for (NSView *view in [[[self window] contentView] subviews])
		if ([view isKindOfClass:[NSTabView class]])
			[pages addObject:(NSTabView *)view];
	[pages sortUsingComparator:^NSComparisonResult(NSTabView *a, NSTabView *b) {
		return NSMaxY([a frame]) > NSMaxY([b frame]) ? NSOrderedAscending : NSOrderedDescending;
	}];
	return pages;
}

// The language of the compiled panel loaded: the one whose titles of the pages are those of its tabs, TeXShop's own
// language first (the catalog took the titles from the compiled panels). The language TeXShop shows when none is.
- (nullable NSString *)languageOfPages:(NSDictionary<NSString *, NSString *> *)labels
{
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	NSString *current = catalog.currentLanguage;
	NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithObject:current ?: @"Base"];
	[candidates addObjectsFromArray:catalog.languages];
	for (NSString *language in candidates) {
		BOOL all = [labels count] > 0;
		for (NSString *group in labels)
			all = all && [[catalog titleOfGroup:group language:language] isEqualToString:labels[group]];
		if (all)
			return [language isEqualToString:@"Base"] ? nil : language;
	}
	return current;
}

// The pages as the catalog has them (§4.6, §6 stage 1): the upper row Formulas, Relations & Operators, Arrows & Logic,
// Greek and International, the lower row Functions, Environments, Typeface and Document. The compiled panels have Functions in the
// upper row and no Arrows & Logic: Functions moves to the front of the lower row, and Arrows & Logic is made in its
// place above from the Math page (a matrix of the same cells, and a page titled in the panel's language). Each page
// is known by its group (the identifier of its tab view item), which the segmented controls made from the tabs open.
- (void)arrangePagesAsTheCatalog
{
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	NSArray<NSTabView *> *rows = [self compiledTabViews];
	if ([rows count] != 2 || mathbuttonmatrix == nil)
		return;
	NSMutableDictionary<NSString *, NSTabViewItem *> *items = [NSMutableDictionary dictionary];
	NSMutableDictionary<NSString *, NSString *> *labels = [NSMutableDictionary dictionary];
	for (NSString *group in catalog.groups) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		NSTabViewItem *item = matrix != nil ? TSItemHolding(rows, matrix) : nil;
		if (item == nil)
			continue;
		items[group] = item;
		// Math and Symbols are titled anew since the compiled panels (Formulas, Relations & Operators): their tabs tell
		// no language.
		if (![group isEqualToString:TSLaTeXPanelGroupMath] && ![group isEqualToString:TSLaTeXPanelGroupSymbols])
			labels[group] = [item label] ?: @"";
		[item setIdentifier:group];
	}
	NSTabViewItem *mathItem = items[TSLaTeXPanelGroupMath];
	if (arrowsbuttonmatrix == nil && mathItem != nil) {
		// A matrix as the Math one is in the compiled panel, of cells made from its first one (no picture, no title
		// until the buttons are applied), with an action of its own. Not archived and read again: that would put
		// copies of the pictures of Math in place of the named images the buttons use.
		NSMatrix *math = mathbuttonmatrix;
		NSButtonCell *prototype = [[math cellWithTag:0] copy];
		[prototype setTitle:@""];
		[prototype setImage:nil];
		NSMatrix *arrows = prototype != nil ? [[NSMatrix alloc] initWithFrame:[math frame] mode:[math mode] prototype:prototype
															 numberOfRows:[math numberOfRows] numberOfColumns:[math numberOfColumns]] : nil;
		if (arrows != nil) {
			[arrows setCellSize:[math cellSize]];
			[arrows setIntercellSpacing:[math intercellSpacing]];
			[arrows setAllowsEmptySelection:[math allowsEmptySelection]];
			[arrows setSelectionByRect:[math isSelectionByRect]];
			[arrows setDrawsBackground:[math drawsBackground]];
			[arrows setDrawsCellBackground:[math drawsCellBackground]];
			[arrows setAutosizesCells:[math autosizesCells]];
			[arrows setAutoresizingMask:[math autoresizingMask]];
			for (NSInteger row = 0; row < [arrows numberOfRows]; row++)
				for (NSInteger column = 0; column < [arrows numberOfColumns]; column++)
					[[arrows cellAtRow:row column:column] setTag:row * [arrows numberOfColumns] + column];
			[arrows setTarget:self];
			[arrows setAction:@selector(putarrows:)];
			NSView *view = [[NSView alloc] initWithFrame:[[mathItem view] frame]];
			[view addSubview:arrows];
			NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:TSLaTeXPanelGroupArrowsLogic];
			[item setView:view];
			arrowsbuttonmatrix = arrows;
			items[TSLaTeXPanelGroupArrowsLogic] = item;
		}
	}
	// The user's page: a matrix as the Document page's, of cells made from its first one.
	NSTabViewItem *documentItem = items[TSLaTeXPanelGroupCustomized];
	NSButtonCell *userPrototype = [[custombuttonmatrix cellWithTag:0] copy];
	if (documentItem != nil && userPrototype != nil && [catalog.groups containsObject:TSLaTeXPanelGroupUser]) {
		[userPrototype setTitle:@""];
		[userPrototype setImage:nil];
		NSInteger userRows = [catalog rowsOfGroup:TSLaTeXPanelGroupUser], columns = [catalog columnsOfGroup:TSLaTeXPanelGroupUser];
		NSMatrix *user = [[NSMatrix alloc] initWithFrame:[custombuttonmatrix frame] mode:[custombuttonmatrix mode] prototype:userPrototype
											 numberOfRows:userRows numberOfColumns:columns];
		[user setCellSize:[custombuttonmatrix cellSize]];
		[user setAllowsEmptySelection:[custombuttonmatrix allowsEmptySelection]];
		[user setAutosizesCells:[custombuttonmatrix autosizesCells]];
		[user setDrawsBackground:[custombuttonmatrix drawsBackground]];
		[user setAutoresizingMask:NSViewNotSizable];
		for (NSInteger row = 0; row < userRows; row++)
			for (NSInteger column = 0; column < columns; column++)
				[[user cellAtRow:row column:column] setTag:row * columns + column];
		[user setTarget:self];
		[user setAction:@selector(putcustomized:)];
		NSView *view = [[NSView alloc] initWithFrame:[[documentItem view] frame]];
		[view addSubview:user];
		NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:TSLaTeXPanelGroupUser];
		[item setView:view];
		self.userMatrix = user;
		self.userItem = item;
	}
	// The compiled International page has headings over the gaps of its former layout ("Generics", the accents); the
	// catalog's grid fills those places, so a page shows its matrix alone.
	for (NSString *group in items) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		for (NSView *view in [[items[group] view] subviews])
			if (view != matrix && [view isKindOfClass:[NSTextField class]])
				[view setHidden:YES];
	}
	NSString *language = [self languageOfPages:labels];
	for (NSString *group in items)
		[items[group] setLabel:[catalog titleOfGroup:group language:language]];
	// Each row as the catalog has it; a page of a row that is none of the catalog's (none is) stays after them.
	NSMutableArray<NSArray<NSTabViewItem *> *> *others = [NSMutableArray array];
	for (NSTabView *row in rows) {
		NSMutableArray<NSTabViewItem *> *left = [NSMutableArray array];
		for (NSTabViewItem *item in [row tabViewItems])
			if (![[items allValues] containsObject:item])
				[left addObject:item];
		[others addObject:left];
	}
	for (NSTabView *row in rows)
		for (NSTabViewItem *item in [[row tabViewItems] copy])
			[row removeTabViewItem:item];
	for (NSUInteger i = 0; i < 2; i++) {
		TSLaTeXPanelTier tier = i == 0 ? TSLaTeXPanelTierUpper : TSLaTeXPanelTierLower;
		for (NSString *group in [catalog groupsOfTier:tier])
			if (items[group] != nil)
				[rows[i] addTabViewItem:items[group]];
		for (NSTabViewItem *item in others[i])
			[rows[i] addTabViewItem:item];
	}
}

- (NSString *)groupOfMatrix:(NSMatrix *)matrix
{
	for (NSString *group in [TSLaTeXPanelStore sharedStore].catalog.groups)
		if ([self matrixOfGroup:group] == matrix)
			return group;
	return nil;
}

// The matrices as the catalog has them: its rows and columns, and the tags of the cells from the top left, row by row.
// A matrix of the compiled panels that is not so (the Document page, 4 rows of 4 there; the pages the catalog made
// larger) is made again from its first cell.
- (void)arrangeMatricesAsTheCatalog
{
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	for (NSString *group in catalog.groups) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		NSInteger rows = [catalog rowsOfGroup:group], columns = [catalog columnsOfGroup:group];
		NSButtonCell *prototype = [[matrix cellWithTag:0] copy];
		if (matrix == nil || prototype == nil || rows <= 0 || columns <= 0)
			continue;
		BOOL same = [matrix numberOfRows] == rows && [matrix numberOfColumns] == columns;
		for (NSInteger row = 0; same && row < rows; row++)
			for (NSInteger column = 0; same && column < columns; column++)
				same = [[matrix cellAtRow:row column:column] tag] == row * columns + column;
		if (same)
			continue;
		[matrix renewRows:rows columns:columns];
		for (NSInteger row = 0; row < rows; row++)
			for (NSInteger column = 0; column < columns; column++) {
				NSButtonCell *cell = [prototype copy];
				[cell setTag:row * columns + column];
				[cell setTitle:@""];
				[cell setImage:nil];
				[matrix putCell:cell atRow:row column:column];
			}
	}
}

// The button a cell shows: the one TeXShop comes with in its place, else (in an empty place of a page) one of the
// user's put there (§2.3 Placed). Nil for an empty place with nothing in it.
// Whether `title` is one TeXShop gives a shape of the button at `tag` (in this language), not one the user has given.
- (BOOL)isDefaultTitle:(NSString *)title ofTag:(NSInteger)tag inMatrix:(NSMatrix *)matrix
{
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	TSLaTeXPanelButton *button = [self buttonOfTag:tag inGroup:[self groupOfMatrix:matrix]];
	TSLaTeXPanelButton *original = button != nil ? [catalog defaultButtonWithIdentifier:button.identifier] : nil;
	NSString *language = catalog.currentLanguage;
	for (TSLaTeXPanelShape *shape in original.shapes) {
		TSLaTeXPanelButton *one = [original buttonWithChosenShapeIdentifier:shape.identifier];
		if ([[self titleOfButton:one face:[catalog faceOfButton:one language:language] language:language] isEqual:title])
			return YES;
	}
	return NO;
}

// The title of a button without a picture.
- (NSString *)titleOfButton:(TSLaTeXPanelButton *)button face:(TSLaTeXPanelFace *)face language:(NSString *)language
{
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	NSString *title = face.pictureName == nil && [face.title length] ? face.title : [catalog nameOfButton:button language:language];
	return [title length] ? title : TSLaTeXPanelCommandName(button.displayedShape.command ?: @"");
}

- (nullable TSLaTeXPanelButton *)buttonOfTag:(NSInteger)tag inGroup:(NSString *)group
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	return [store buttonOfTag:tag inGroup:group] ?: [store placedButtonOfTag:tag inGroup:group];
}

// What the tooltip and VoiceOver's help of a button tell after its name (§3.4, §4.7): what the shape it shows is for,
// and "Custom" for a button of the user's outside the user's page (where every button is). Nil when neither.
- (nullable NSString *)helpOfButton:(TSLaTeXPanelButton *)button
{
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	NSMutableArray<NSString *> *lines = [NSMutableArray array];
	TSLaTeXPanelShape *shape = button.displayedShape;
	NSString *usage = shape != nil ? [catalog usageOfShape:shape language:catalog.currentLanguage] : nil;
	if ([usage length])
		[lines addObject:usage];
	if (TSLaTeXPanelIsUserIdentifier(button.identifier) && ![button.group isEqualToString:TSLaTeXPanelGroupUser])
		[lines addObject:NSLocalizedString(@"Custom", @"LaTeX Panel: what VoiceOver and the tooltip tell of a button the user made")];
	return [lines count] ? [lines componentsJoinedByString:@"\n"] : nil;
}

+ (NSString *)toolTipWithName:(NSString *)name command:(nullable NSString *)command help:(nullable NSString *)help
{
	if (command != nil && [name isEqualToString:command])
		return command;
	return help != nil ? [NSString stringWithFormat:@"%@\n%@", name, help] : name;
}

// A cell with no button: no frame, nothing to press, read or tell.
- (void)emptyCell:(NSButtonCell *)cell ofMatrix:(NSMatrix *)matrix
{
	[cell setShowsBorderOnlyWhileMouseInside:NO];
	[cell setBordered:NO];
	[cell setEnabled:NO];
	[cell setTitle:@""];
	[cell setImage:nil];
	[cell setAccessibilityElement:NO];
	[cell setAccessibilityLabel:nil];
	[cell setAccessibilityHelp:nil];
	[cell setAccessibilityCustomActions:nil];
	[matrix setToolTip:nil forCell:cell];
	objc_setAssociatedObject(cell, TSOutlineCandidateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	objc_setAssociatedObject(cell, TSOutlineOnHoverKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	objc_setAssociatedObject(cell, TSActionMakerKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
	objc_setAssociatedObject(cell, TSUserButtonKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	objc_setAssociatedObject(cell, TSPlacedButtonKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	if ([cell class] == [TSLaTeXPanelVariantButtonCell class])
		object_setClass(cell, [TSLaTeXPanelButtonCell class]);
}

// The buttons as the store has them: what each shows (a picture, the catalog's title, the name of what it inserts or a
// few of its characters), whether it can be pressed, the triangle of a button of the user's, its tooltip, and the
// chevron and VoiceOver actions of a button with other shapes. An empty place with no button stays empty.
- (void)applyButtons
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	TSLaTeXPanelCatalog *catalog = store.catalog;
	NSString *language = catalog.currentLanguage;
	BOOL onHover = [[NSUserDefaults standardUserDefaults] boolForKey:LPanelOutlinesKey];
	for (NSString *group in catalog.groups) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		BOOL document = [group isEqualToString:TSLaTeXPanelGroupCustomized];
		for (NSButtonCell *cell in [matrix cells]) {
			TSLaTeXPanelButton *button = [self buttonOfTag:[cell tag] inGroup:group];
			if (button == nil) {
				// A place with no button (the empty places of the catalog, whatever the compiled panel has there) is
				// empty. VoiceOver passes over it: the matrix leaves it out of its children.
				[self emptyCell:cell ofMatrix:matrix];
				continue;
			}
			BOOL placed = [store buttonOfTag:[cell tag] inGroup:group] == nil;
			if (document || placed) {
				// The buttons of the Document page (whose cells the compiled panel made for buttons of the user's) and the
				// buttons put in empty places have frames whatever the compiled panel has there; they are shown as the
				// other buttons' (TSShowsOutlineOnHover).
				[cell setShowsBorderOnlyWhileMouseInside:NO];
				[cell setBordered:YES];
				objc_setAssociatedObject(cell, TSOutlineCandidateKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
				objc_setAssociatedObject(cell, TSOutlineOnHoverKey, onHover ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			}
			objc_setAssociatedObject(cell, TSPlacedButtonKey, placed ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			objc_setAssociatedObject(cell, TSUserButtonKey, TSLaTeXPanelIsUserIdentifier(button.identifier) && ![group isEqualToString:TSLaTeXPanelGroupUser] ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			TSLaTeXPanelFace *face = [catalog faceOfButton:button language:language];
			NSString *pictureName = face.pictureName;
			NSImage *picture = [TSLaTeXPanelPictures pictureNamed:pictureName];
			if (picture != nil) {
				[cell setTitle:@""];
				[cell setImage:picture];
				[cell setImagePosition:NSImageOnly];
			} else {
				[cell setImage:nil];
				[cell setImagePosition:NSNoImage];
				[cell setTitle:[self titleOfButton:button face:face language:language]];
			}
			[cell setEnabled:face.enabled];
			[cell setAccessibilityElement:YES];
			[cell setAccessibilityLabel:face.accessibilityLabel];
			// The tooltip: the name of the button, then what it is for; VoiceOver reads the name and tells the rest.
			NSString *help = [self helpOfButton:button];
			NSString *name = [catalog nameOfButton:button language:language];
			[cell setAccessibilityHelp:help];
			[matrix setToolTip:[[self class] toolTipWithName:name command:button.displayedShape.command help:help] forCell:cell];
			NSArray<TSLaTeXPanelShape *> *shapes = button.usableShapes;
			// A cell as the nib has it is one of the panel's from the first time its button is shown (before
			// arrangeControls), so that it offers its VoiceOver actions from the start.
			if ([cell class] == [NSButtonCell class])
				object_setClass(cell, [TSLaTeXPanelButtonCell class]);
			if ([shapes count] >= 2)
				object_setClass(cell, [TSLaTeXPanelVariantButtonCell class]);
			else if ([cell class] == [TSLaTeXPanelVariantButtonCell class])
				object_setClass(cell, [TSLaTeXPanelButtonCell class]);
			// VoiceOver offers Insert, each shape of a button with other shapes, and Edit Button, made each time
			// they are asked for from the store as saved, and found again when used.
			[cell setAccessibilityCustomActions:nil];
			if ([cell isKindOfClass:[TSLaTeXPanelButtonCell class]]) {
				__weak TSLaTeXPanelController *weakSelf = self;
				__weak NSMatrix *weakMatrix = matrix;
				NSInteger tag = [cell tag];
				TSActionMaker make = ^NSArray<NSAccessibilityCustomAction *> *{
					return [weakSelf actionsOfTag:tag inGroup:group matrix:weakMatrix];
				};
				objc_setAssociatedObject(cell, TSActionMakerKey, make, OBJC_ASSOCIATION_COPY_NONATOMIC);
			}
		}
		[matrix setNeedsDisplay:YES];
	}
	// A title set here is a plain one: it is given its font, color and the loss of its middle again.
	[self styleTitles];
}

- (void)keyWindowDidChange:(NSNotification *)notification
{
	NSWindow *window = [notification object];
	Class settings = NSClassFromString(@"TSSettingsWindow");
	NSPanel *panel = (NSPanel *)[self window];
	if (settings == nil || ![window isKindOfClass:settings] || ![panel isKindOfClass:[NSPanel class]])
		return;
	BOOL key = [[notification name] isEqualToString:NSWindowDidBecomeKeyNotification];
	self.settingsKey = key;
	[self applyFloating];
	if (key)
		[window orderFront:nil];
}

// With PanelsFloat the panel floats over the documents (not over Settings while it is the key window) and AppKit hides it
// while TeXShop is inactive; without, it is an ordinary window, in front only when clicked or shown, and stays in sight.
- (void)applyFloating
{
	NSPanel *panel = (NSPanel *)[self window];
	if (![panel isKindOfClass:[NSPanel class]])
		return;
	BOOL setting = [[NSUserDefaults standardUserDefaults] boolForKey:PanelsFloatKey];
	BOOL floats = setting && !self.settingsKey;
	if ([panel isFloatingPanel] != floats)
		[panel setFloatingPanel:floats];
	if ([panel hidesOnDeactivate] != setting)
		[panel setHidesOnDeactivate:setting];
	[self publishReferenceShown];
}

- (void)windowDidLoad
{
	NSInteger			i;
	NSPoint		aPoint;

	[super windowDidLoad];
	// The panel floats over documents (PanelsFloat), not over Settings: while Settings is the key window the panel is an
	// ordinary window, and the one clicked last is in front.
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyWindowDidChange:)
												 name:NSWindowDidBecomeKeyNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyWindowDidChange:)
												 name:NSWindowDidResignKeyNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver: self selector:@selector(panelDidMove:)
												 name:NSWindowDidMoveNotification object:[self window]];
	[[NSNotificationCenter defaultCenter] addObserver: self selector:@selector(panelWillClose:)
												 name:NSWindowWillCloseNotification object:[self window]];
	// Wider by its sides only (layOutPagesKeepingTop: sets the least and the most size, of one height).
	[[self window] setStyleMask:[[self window] styleMask] | NSWindowStyleMaskResizable];
	self.chosenContentWidth = MAX(0, [[NSUserDefaults standardUserDefaults] doubleForKey:TSPanelWidthKey]);
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(panelDidResize:)
												 name:NSWindowDidResizeNotification object:[self window]];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(panelDidEndLiveResize:)
												 name:NSWindowDidEndLiveResizeNotification object:[self window]];
	// The buttons follow the store: the settings, a shape chosen, a change from outside.
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(buttonsDidChange:)
												 name:TSLaTeXPanelButtonsDidChangeNotification object:nil];

	// result = [[self window] setFrameAutosaveName:LatexPanelNameKey];
	aPoint.x = [[NSUserDefaults standardUserDefaults] floatForKey:PanelOriginXKey];
	aPoint.y = [[NSUserDefaults standardUserDefaults] floatForKey:PanelOriginYKey];
	[[self window] setFrameOrigin: aPoint];
	// Settings may be the key window already, its notice gone before the panel was made.
	Class settings = NSClassFromString(@"TSSettingsWindow");
	self.settingsKey = settings != Nil && [[NSApp keyWindow] isKindOfClass:settings];
	[self applyFloating];
	// [self window] is actually an NSPanel, so it responds to the message below
	[(NSPanel *)[self window] setBecomesKeyOnlyIfNeeded: YES];

	notifcenter=[NSNotificationCenter defaultCenter];
	[self arrangePagesAsTheCatalog];
	[self arrangeMatricesAsTheCatalog];
	if ([[NSUserDefaults standardUserDefaults] boolForKey:LPanelOutlinesKey]) {

		for (i=0;i<16;i++)
		{
			[[environbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
		}

		for (i=0;i<30;i++)
		{
			[[functionsbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
		}

		for (i=0;i<15;i++)
		{
			[[typefacebuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
		}

		for (i=0;i<55;i++)
		{
			[[mathbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
            // [[mathbuttonmatrix cellWithTag:i] image].template=YES;
		}

		for (i=0;i<55;i++)
		{
			[[symbolsbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
            // if (i > 10)  [[symbolsbuttonmatrix cellWithTag:i] image].template=YES;
		}

		for (i=0;i<55;i++)
		{
			[[arrowsbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
		}

		for (i=0;i<30;i++)
		{
			[[greekbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
		}
		for (i=44;i<55;i++)
		{
			[[greekbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
		}

		for (i=0;i<35;i++)
		{
			[[intlbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
		}
		for (i=44;i<55;i++)
		{
			[[intlbuttonmatrix cellWithTag:i] setShowsBorderOnlyWhileMouseInside:YES];
		}
	}

	[self applyButtons];
	// The panel's state is its own, not the nib's: open already when the nib is loaded to show it (TSLaTeXPanelLayout
	// panelShown).
	TSLaTeXPanelLayout.panelWindow = [self window];
	TSLaTeXPanelLayout.panelShown = self.referenceShown;
	// Laid out by that screen, which is asked after (layoutPagesKeepingTop:).
	[self arrangeControls];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screensDidChange:)
												 name:NSWindowDidChangeScreenNotification object:[self window]];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screensDidChange:)
												 name:NSApplicationDidChangeScreenParametersNotification object:nil];
	// Shown or hidden some other way (as TeXShop becomes inactive, say): the screen to measure by may change.
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(panelDidChangeOcclusion:)
												 name:NSWindowDidChangeOcclusionStateNotification object:[self window]];
	// The panel, as the settings, is laid out again when the screen it goes by changes: the one way it follows it
	// (after its first layout, which went by the screen found there).
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(referenceScreenDidChange:)
												 name:TSLaTeXPanelReferenceScreenDidChangeNotification object:nil];
	// Show LaTeX Panel Button Outlines, from the settings, is followed at once.
	[[NSUserDefaults standardUserDefaults] addObserver:self forKeyPath:LPanelOutlinesKey options:0 context:(void *)TSOutlineCandidateKey];
	self.observesOutlines = YES;
	// So is whether the panel floats.
	[[NSUserDefaults standardUserDefaults] addObserver:self forKeyPath:PanelsFloatKey options:0 context:(void *)TSFloatingContext];
	self.observesFloating = YES;
	// The right-click menu of every button.
	for (NSString *group in [TSLaTeXPanelStore sharedStore].catalog.groups) {
		NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
		[menu setDelegate:self];
		[[self matrixOfGroup:group] setMenu:menu];
	}
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
	if (context == TSFloatingContext) {
		__weak TSLaTeXPanelController *weakSelf = self;
		void (^follow)(void) = ^{
			TSLaTeXPanelController *strongSelf = weakSelf;
			if (strongSelf != nil && [strongSelf isWindowLoaded])
				[strongSelf followScreenAfter:^{ [strongSelf applyFloating]; }];
		};
		if ([NSThread isMainThread])
			follow();
		else
			dispatch_async(dispatch_get_main_queue(), follow);
		return;
	}
	if (context != TSOutlineCandidateKey) {
		[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
		return;
	}
	// The defaults may tell on another thread; the buttons are set on the main thread.
	__weak TSLaTeXPanelController *weakSelf = self;
	void (^update)(void) = ^{
		[weakSelf applyOutlines];
		[weakSelf applyButtons];
	};
	if ([NSThread isMainThread])
		update();
	else
		dispatch_async(dispatch_get_main_queue(), update);
}

// The buttons that may show their frames only under the pointer do so when LPanelOutlines is YES.
- (void)applyOutlines
{
	BOOL onHover = [[NSUserDefaults standardUserDefaults] boolForKey:LPanelOutlinesKey];
	for (NSString *group in [TSLaTeXPanelStore sharedStore].catalog.groups) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		for (NSButtonCell *cell in [matrix cells])
			if ([objc_getAssociatedObject(cell, TSOutlineCandidateKey) boolValue])
				objc_setAssociatedObject(cell, TSOutlineOnHoverKey, onHover ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		[matrix setNeedsDisplay:YES];
	}
	[self trackPointer];
}

// The pointer is followed over the buttons only while their frames show under it (LPanelOutlines YES).
- (void)trackPointer
{
	BOOL onHover = [[NSUserDefaults standardUserDefaults] boolForKey:LPanelOutlinesKey];
	for (TSLaTeXPanelPointerWatcher *watcher in self.pointerWatchers) {
		NSMatrix *matrix = watcher.matrix;
		for (NSTrackingArea *area in [[matrix trackingAreas] copy])
			if ([area owner] == watcher)
				[matrix removeTrackingArea:area];
		if (onHover)
			[matrix addTrackingArea:[[NSTrackingArea alloc] initWithRect:[matrix bounds]
				options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways
				owner:watcher userInfo:nil]];
	}
}

- (void)buttonsDidChange:(NSNotification *)notification
{
	if (![self isWindowLoaded])
		return;
	[self applyButtons];
	// Choosing a shape changes a picture, not the sizes: the panel is laid out again only when a title or a chevron
	// changed.
	NSArray<NSString *> *faces = [self faces];
	BOOL userPageChanged = [self followUserPage];
	if (userPageChanged || ![faces isEqualToArray:self.laidOutFaces ?: @[]])
		[self layoutPagesKeepingTop:YES];
}

- (NSArray<NSString *> *)faces
{
	NSMutableArray<NSString *> *faces = [NSMutableArray array];
	for (NSString *group in [TSLaTeXPanelStore sharedStore].catalog.groups)
		for (NSButtonCell *cell in [[self matrixOfGroup:group] cells])
			[faces addObject:[NSString stringWithFormat:@"%d%@", [cell isKindOfClass:[TSLaTeXPanelVariantButtonCell class]], [cell title] ?: @""]];
	return faces;
}

// Every way of inserting from the panel comes here (a click, the chevron, the right-click menu, VoiceOver): the source
// window last in front inserts the command, whatever window is in front now, and tells whether it did. NO with no
// source window to insert in, or when the source refused the change (§3.2, whether it was inserted).
- (BOOL)insert:(NSString *)command
{
	NSArray<NSWindow *> *ordered = [NSApp orderedWindows];
	NSView *testDocument = [[self class] testDocumentToInsertInOf:ordered];
	if (testDocument != nil)
		return [(id<TSLaTeXPanelTestDocument>)testDocument insertSpecial:command undoActionName:NSLocalizedString(@"LaTeX Panel", @"LaTeX Panel")];
	NSWindow *target = [[self class] sourceWindowToInsertInOf:ordered];
	if (target == nil)
		return NO;
	TSSpecialInsertionOutcome *outcome = [[TSSpecialInsertionOutcome alloc] init];
	[[NSNotificationCenter defaultCenter] postNotificationName:@"completionpanel" object:command
													  userInfo:@{TSSpecialInsertionOutcomeKey: outcome, TSSpecialInsertionTargetWindowKey: target}];
	return outcome.inserted;
}

// The test document shown in the window in front, the panels passed over (Settings › LaTeX Panel, say): what is tried
// there goes where it is looked at, not to a source window behind.
+ (nullable NSView *)testDocumentToInsertInOf:(NSArray<NSWindow *> *)orderedWindows
{
	Class testDocument = NSClassFromString(@"TSTestDocumentView");
	if (testDocument == Nil)
		return nil;
	for (NSWindow *window in orderedWindows) {
		if (![window isVisible] || [window isKindOfClass:[NSPanel class]])
			continue;
		return [self shownView:testDocument in:window.contentView];
	}
	return nil;
}

+ (nullable NSView *)shownView:(Class)viewClass in:(nullable NSView *)view
{
	if (view == nil || [view isHiddenOrHasHiddenAncestor])
		return nil;
	if ([view isKindOfClass:viewClass])
		return NSIsEmptyRect([view visibleRect]) || ![view respondsToSelector:@selector(insertSpecial:undoActionName:)] ? nil : view;
	for (NSView *subview in view.subviews) {
		NSView *found = [self shownView:viewClass in:subview];
		if (found != nil)
			return found;
	}
	return nil;
}

+ (nullable NSWindow *)sourceWindowToInsertInOf:(NSArray<NSWindow *> *)orderedWindows
{
	Class source = NSClassFromString(@"TSTextEditorWindow"), combined = NSClassFromString(@"TSFullSplitWindow");
	for (NSWindow *window in orderedWindows)
		if ([window isVisible] && ((source != Nil && [window isKindOfClass:source]) || (combined != Nil && [window isKindOfClass:combined])))
			return window;
	return nil;
}

// The command of a button inserted: once it was, and only then, the button is the one the gear opens the settings at
// (§3.2). Edit Button…, a menu closed without a choice and an insertion that failed leave it as it was.
- (BOOL)insert:(NSString *)command ofButton:(NSString *)buttonIdentifier
{
	if (![self insert:command])
		return NO;
	self.lastButton = buttonIdentifier;
	return YES;
}

// The button an action made before is for, as it is now: what is typed in the settings is saved first, and the button
// is found by its ID among those its group shows, wherever it moved (not by the cell, which may show another button
// since). Nil when the group no longer shows it.
- (nullable TSLaTeXPanelButton *)buttonAgain:(NSString *)buttonIdentifier inGroup:(NSString *)group
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelWillMakeMenuNotification object:self];
	[store takeInStoredValue];
	for (TSLaTeXPanelButton *now in [store buttonsOfGroup:group])
		if (TSLaTeXPanelIdentifiersMatch(now.identifier, buttonIdentifier))
			return now;
	// A button of the user's in an empty place of the group's page.
	for (TSLaTeXPanelButton *now in [[store placedButtonsOfGroup:group] allValues])
		if (TSLaTeXPanelIdentifiersMatch(now.identifier, buttonIdentifier))
			return now;
	return nil;
}

// Choosing a shape, with the chevron's menu, the right-click menu or VoiceOver: it is inserted, and kept as chosen
// only once it was (§3.2, the table of what is inserted and kept). A shape that is gone or became a draft is neither
// (a beep); with no source to insert in, or one that refused it, nothing is kept; inserted with settings that cannot
// be written (read only, a container not of its kind, a write that failed), it stays inserted and is not kept.
// Returns whether it was inserted.
- (BOOL)chooseShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier inGroup:(NSString *)group
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	TSLaTeXPanelShape *shape = [store usableShape:shapeIdentifier ofButton:buttonIdentifier];
	if (shape == nil) {
		NSBeep();
		return NO;
	}
	if (![self insert:shape.command ofButton:buttonIdentifier])
		return NO;
	[store chooseShape:shapeIdentifier ofButton:buttonIdentifier];
	return YES;
}

// The VoiceOver actions of a button, made from the store as saved: Insert, one for each usable shape when it has two
// or more, and Edit Button (the only one of a button with no usable shape, which cannot be pressed but can be edited),
// as its right-click menu. Used, an action has what is typed in the settings saved first; it is done only when the button, found again by
// its ID among those of its group wherever it moved, would have it again (Insert of the same shape inserting the same,
// the shape among its usable shapes inserting the same, Edit Button of a button still shown); else it inserts nothing,
// keeps nothing, asks the settings for nothing, fails and tells VoiceOver to ask for the actions again.
- (nullable NSArray<NSAccessibilityCustomAction *> *)actionsOfTag:(NSInteger)tag inGroup:(NSString *)group matrix:(nullable NSMatrix *)matrix
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	TSLaTeXPanelCatalog *catalog = store.catalog;
	[store takeInStoredValue];
	TSLaTeXPanelButton *button = [self buttonOfTag:tag inGroup:group];
	if (button == nil)
		return nil;
	NSMutableArray<NSAccessibilityCustomAction *> *actions = [NSMutableArray array];
	__weak TSLaTeXPanelController *weakSelf = self;
	__weak NSMatrix *weakMatrix = matrix;
	NSString *buttonIdentifier = button.identifier;
	// Found again: the button the actions were made for, as the right-click menu finds it.
	TSLaTeXPanelButton *_Nullable (^again)(void) = ^TSLaTeXPanelButton *{
		return [weakSelf buttonAgain:buttonIdentifier inGroup:group];
	};
	BOOL (^fail)(void) = ^BOOL{
		if (weakMatrix != nil)
			NSAccessibilityPostNotification(weakMatrix, NSAccessibilityLayoutChangedNotification);
		return NO;
	};
	TSLaTeXPanelShape *displayed = button.displayedShape;
	if ([displayed isUsable]) {
		NSString *command = displayed.command, *displayedIdentifier = displayed.identifier;
		NSString *name = [NSString stringWithFormat:NSLocalizedString(@"Insert “%@”", @"LaTeX Panel: inserts what a button shows"), TSLaTeXPanelShapeName(command)];
		[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:name handler:^BOOL{
			TSLaTeXPanelButton *now = again();
			if (now == nil || ![now.displayedShape isUsable] || ![now.displayedShape.command isEqualToString:command]
				|| !TSLaTeXPanelIdentifiersMatch(now.displayedShape.identifier, displayedIdentifier))
				return fail();
			// The action tells whether it was inserted, not that it was asked for.
			return [weakSelf insert:command ofButton:buttonIdentifier];
		}]];
	}
	NSArray<TSLaTeXPanelShape *> *shapes = button.usableShapes;
	if ([shapes count] >= 2)
		for (TSLaTeXPanelShape *shape in shapes) {
			NSString *shapeIdentifier = shape.identifier, *command = shape.command;
			NSString *shapeName = [catalog nameOfShape:shape inButton:button language:catalog.currentLanguage];
			[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:shapeName handler:^BOOL{
				TSLaTeXPanelButton *now = again();
				TSLaTeXPanelShape *chosen = [now shapeWithIdentifier:shapeIdentifier];
				if (now == nil || [now.usableShapes count] < 2 || ![chosen isUsable] || ![chosen.command isEqualToString:command])
					return fail();
				return [weakSelf chooseShape:shapeIdentifier ofButton:buttonIdentifier inGroup:group];
			}]];
		}
	[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:NSLocalizedString(@"Edit Button…", @"LaTeX Panel: opens the button in Settings") handler:^BOOL{
		if (again() == nil)
			return fail();
		return [[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group button:buttonIdentifier] send];
	}]];
	return actions;
}

#pragma mark The menu of a button

// The button a right-click is on: its place, or NO.
- (BOOL)clickedTag:(NSInteger *)tag inMatrix:(NSMatrix *)matrix
{
	NSEvent *event = [NSApp currentEvent];
	if ([event window] != [matrix window])
		return NO;
	NSPoint point = [matrix convertPoint:[event locationInWindow] fromView:nil];
	NSInteger row, column;
	if (![matrix getRow:&row column:&column forPoint:point])
		return NO;
	NSCell *cell = [matrix cellAtRow:row column:column];
	if (cell == nil)
		return NO;
	*tag = [cell tag];
	return YES;
}

// Insert “…”, the shapes of a button with other shapes, and Edit Button…, made from the store as saved after what is
// typed in the settings is saved (Edit Button… alone for a button that cannot be pressed); Add Button… for an empty
// place of the page where the settings can add one; nothing for a place of the compiled panel the page does not use.
- (void)menuNeedsUpdate:(NSMenu *)menu
{
	[menu removeAllItems];
	NSString *group = nil;
	NSMatrix *matrix = nil;
	for (NSString *one in [TSLaTeXPanelStore sharedStore].catalog.groups)
		if ([[self matrixOfGroup:one] menu] == menu) {
			group = one;
			matrix = [self matrixOfGroup:one];
		}
	NSInteger tag = 0;
	if (group == nil || ![self clickedTag:&tag inMatrix:matrix])
		return;
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	// The button is the one clicked, found again by its ID after what is typed in the settings is saved.
	[store takeInStoredValue];
	NSString *identifier = [self buttonOfTag:tag inGroup:group].identifier;
	if (identifier == nil) {
		if (![store canAddButtonAtTag:tag inGroup:group])
			return;
		NSMenuItem *add = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Add Button…", @"LaTeX Panel: opens an empty place in Settings")
													 action:@selector(addFromMenu:) keyEquivalent:@""];
		[add setTarget:self];
		[add setRepresentedObject:@{@"Group": group, @"Tag": @(tag)}];
		[menu addItem:add];
		return;
	}
	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelWillMakeMenuNotification object:self];
	[store takeInStoredValue];
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:identifier];
	if (button == nil)
		return;
	TSLaTeXPanelShapeChoice *(^choice)(TSLaTeXPanelShape *_Nullable) = ^TSLaTeXPanelShapeChoice *(TSLaTeXPanelShape *shape) {
		TSLaTeXPanelShapeChoice *one = [[TSLaTeXPanelShapeChoice alloc] init];
		one.button = button.identifier;
		one.shape = shape.identifier ?: @"";
		one.group = group;
		return one;
	};
	TSLaTeXPanelCatalog *catalog = store.catalog;
	NSString *language = catalog.currentLanguage;
	TSLaTeXPanelShape *displayed = button.displayedShape;
	if ([displayed isUsable]) {
		NSMenuItem *insert = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Insert “%@”", @""), TSLaTeXPanelShapeName(displayed.command)]
														action:@selector(insertFromMenu:) keyEquivalent:@""];
		[insert setTarget:self];
		[insert setRepresentedObject:choice(displayed)];
		// A button with one usable shape tells what it is for here; one with more tells it under each shape (§3.4).
		if ([button.usableShapes count] < 2)
			[insert setSubtitle:[catalog usageOfShape:displayed language:language]];
		[menu addItem:insert];
	}
	if ([button.usableShapes count] >= 2) {
		[menu addItem:[NSMenuItem separatorItem]];
		for (TSLaTeXPanelShape *shape in button.usableShapes) {
			NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(chooseShapeFromMenu:) keyEquivalent:@""];
			[TSLaTeXPanelPictures setTitle:[catalog nameOfShape:shape language:language] picture:shape.shownPictureName
									 usage:[catalog usageOfShape:shape language:language] ofMenuItem:item];
			[item setTarget:self];
			[item setRepresentedObject:choice(shape)];
			[item setState:[shape.identifier isEqualToString:displayed.identifier ?: @""] ? NSControlStateValueOn : NSControlStateValueOff];
			[menu addItem:item];
		}
	}
	if ([menu numberOfItems] > 0)
		[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem *edit = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Edit Button…", @"") action:@selector(editFromMenu:) keyEquivalent:@""];
	[edit setTarget:self];
	[edit setRepresentedObject:choice(nil)];
	[menu addItem:edit];
}

// Insert, used: what is typed in the settings is saved, and what the button shows then is inserted once, as a click
// on it would (§3.1); nothing when the button is gone or has no usable shape left.
- (void)insertFromMenu:(NSMenuItem *)item
{
	TSLaTeXPanelShapeChoice *choice = [item representedObject];
	if (![choice isKindOfClass:[TSLaTeXPanelShapeChoice class]])
		return;
	TSLaTeXPanelShape *shape = [self buttonAgain:choice.button inGroup:choice.group].displayedShape;
	if (![shape isUsable]) {
		NSBeep();
		return;
	}
	[self insert:shape.command ofButton:choice.button];
}

// Edit Button, used: what is typed in the settings is saved, and the settings show the button by its ID only when its
// group still shows it, pressable or not (as VoiceOver's action); else nothing is looked for (a beep).
- (void)editFromMenu:(NSMenuItem *)item
{
	TSLaTeXPanelShapeChoice *choice = [item representedObject];
	if (![choice isKindOfClass:[TSLaTeXPanelShapeChoice class]])
		return;
	if ([self buttonAgain:choice.button inGroup:choice.group] == nil) {
		NSBeep();
		return;
	}
	[[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:choice.group button:choice.button] send];
}

// Add Button, used: the settings show the empty place clicked, chosen.
- (void)addFromMenu:(NSMenuItem *)item
{
	NSDictionary *place = [item representedObject];
	NSString *group = [place isKindOfClass:[NSDictionary class]] ? place[@"Group"] : nil;
	NSNumber *tag = [place isKindOfClass:[NSDictionary class]] ? place[@"Tag"] : nil;
	if (![group isKindOfClass:[NSString class]] || ![tag isKindOfClass:[NSNumber class]])
		return;
	[[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group emptyTag:[tag integerValue]] send];
}

// The gear: the settings at the group of the button last inserted from, found again by its ID where it is shown now
// (the page of its place); else at the group of the page
// shown above. A button no longer found (deleted, its container broken, whatever the reason) is forgotten, as if none
// had been pressed.
- (void)openSettings:(id)sender
{
	NSString *group = nil;
	if (self.lastButton != nil) {
		TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
		[store takeInStoredValue];
		group = [store buttonWithIdentifier:self.lastButton].group;
		if (group == nil)
			self.lastButton = nil;
	}
	if (group == nil) {
		// The group of the page shown above, known by its tab (arrangePagesAsTheCatalog).
		id page = [[self.buttonPages.firstObject selectedTabViewItem] identifier];
		group = [page isKindOfClass:[NSString class]] ? page : nil;
	}
	[[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group button:nil] send];
}

// A shape chosen in the right-click or the chevron's menu: what is typed in the settings is saved, and the shape is
// found again by its ID in the button as it then is (§3.2); one gone or left a draft is neither kept nor inserted.
- (void)chooseShapeFromMenu:(NSMenuItem *)item
{
	TSLaTeXPanelShapeChoice *choice = [item representedObject];
	if (![choice isKindOfClass:[TSLaTeXPanelShapeChoice class]])
		return;
	if ([self buttonAgain:choice.button inGroup:choice.group] == nil) {
		NSBeep();
		return;
	}
	[self chooseShape:choice.shape ofButton:choice.button inGroup:choice.group];
}

// The menu of a button's usable shapes, below the button as the menu of a pull-down button, the shape shown checked.
- (void)showShapesOf:(TSLaTeXPanelButton *)button in:(NSMatrix *)matrix frame:(NSRect)frame
{
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	NSString *language = catalog.currentLanguage;
	TSLaTeXPanelShape *displayed = button.displayedShape;
	NSString *group = [self groupOfMatrix:matrix] ?: button.group;
	for (TSLaTeXPanelShape *shape in button.usableShapes) {
		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(chooseShapeFromMenu:) keyEquivalent:@""];
		// Its picture or name, and what the shape is for below (§3.4).
		[TSLaTeXPanelPictures setTitle:[catalog nameOfShape:shape language:language] picture:shape.shownPictureName
								 usage:[catalog usageOfShape:shape language:language] ofMenuItem:item];
		TSLaTeXPanelShapeChoice *choice = [[TSLaTeXPanelShapeChoice alloc] init];
		choice.button = button.identifier;
		choice.shape = shape.identifier;
		choice.group = group;
		[item setTarget:self];
		[item setRepresentedObject:choice];
		[item setState:[shape.identifier isEqualToString:displayed.identifier] ? NSControlStateValueOn : NSControlStateValueOff];
		[menu addItem:item];
	}
	NSPoint below = NSMakePoint(NSMinX(frame), [matrix isFlipped] ? NSMaxY(frame) + 2 : NSMinY(frame) - 2);
	[menu popUpMenuPositioningItem:nil atLocation:below inView:matrix];
}

// Every button: the cell, its button, and what the button shows inserted, found again in the store when pressed. A
// click in the corner of a button with other shapes opens their menu. A button with no usable shape inserts nothing.
- (void)pressButtonIn:(NSMatrix *)matrix
{
	NSString *group = [self groupOfMatrix:matrix];
	NSCell *cell = [matrix selectedCell];
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	if (group == nil || cell == nil)
		return;
	// The button and whether its corner or the button itself was pressed are decided as it is pressed, and kept after
	// what is typed in the settings is saved.
	[store takeInStoredValue];
	TSLaTeXPanelButton *pressed = [self buttonOfTag:[cell tag] inGroup:group];
	if (pressed == nil)
		return;
	NSString *identifier = pressed.identifier;
	BOOL corner = NO;
	NSRect frame = NSZeroRect;
	if ([pressed.usableShapes count] >= 2) {
		NSInteger row, column;
		NSEvent *event = [NSApp currentEvent];
		if ([matrix getRow:&row column:&column ofCell:cell] && [event window] == [matrix window]
			&& ([event type] == NSEventTypeLeftMouseUp || [event type] == NSEventTypeLeftMouseDown)) {
			frame = [matrix cellFrameAtRow:row column:column];
			NSPoint point = [matrix convertPoint:[event locationInWindow] fromView:nil];
			corner = NSMouseInRect(point, TSVariantCorner(frame, [matrix isFlipped]), [matrix isFlipped]);
		}
	}
	// What is typed in the settings is saved first, and the button found again in the store as it then is.
	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelWillMakeMenuNotification object:self];
	[store takeInStoredValue];
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:identifier];
	if (button == nil)
		return;
	if (corner) {
		// The menu is made from the store as saved, and a shape chosen is found in it again. Fewer than two shapes
		// now: no menu, and nothing inserted. The menu closed without a choice leaves the group of the gear as it was.
		if ([button.usableShapes count] >= 2)
			[self showShapesOf:button in:matrix frame:frame];
		return;
	}
	TSLaTeXPanelShape *shape = button.displayedShape;
	if ([shape isUsable])
		[self insert:shape.command ofButton:identifier];
}

- (IBAction)putenvironments:(id)sender
{
	[self pressButtonIn:sender];
}

- (IBAction)putfunctions1:(id)sender
{
	[self pressButtonIn:sender];
}

- (IBAction)putgreek:(id)sender
{
	[self pressButtonIn:sender];
}

- (IBAction)putintl:(id)sender
{
	[self pressButtonIn:sender];
}

- (IBAction)putmath:(id)sender
{
	[self pressButtonIn:sender];
}

- (IBAction)putsymbols:(id)sender
{
	[self pressButtonIn:sender];
}

- (IBAction)puttypeface:(id)sender
{
	[self pressButtonIn:sender];
}

// added by G.K.
- (IBAction)putcustomized:(id)sender
{
	[self pressButtonIn:sender];
}
// end add

- (IBAction)putarrows:(id)sender
{
	[self pressButtonIn:sender];
}

- (void)textWindowDidBecomeKey:(NSNotification *)note
{
    
	// if latex panel is hidden, show it
	// An ordinary window (PanelsFloat NO) in sight already stays where it is among the windows, behind the source
	// clicked.
	if (shown)
		[self followScreenAfter:^{
			self.panelOpen = YES;
			if ([[self window] isFloatingPanel] || ![[self window] isVisible])
				[[self window] orderFront:self];
		}];
}

- (void)pdfWindowDidBecomeKey:(NSNotification *)note
{
	// if latex panel is visible, hide it
	if (shown)
		[self followScreenAfter:^{
			self.panelOpen = NO;
			[[self window] orderOut:self];
		}];
}

- (IBAction)showWindow:(id)sender
{
	shown = YES;
	// Laid out first by the screen it now goes by, then kept on that screen at the size it has then.
	[self followScreenAfter:^{
		self.panelOpen = YES;
		[super showWindow:sender];
	}];
}

- (void)showWithSourceInFront:(BOOL)sourceInFront
{
	shown = YES;
	if (sourceInFront)
		[self showWindow:self];
}

+ (BOOL)isSourceWindowInFrontOf:(NSArray<NSWindow *> *)orderedWindows
{
	Class source = NSClassFromString(@"TSTextEditorWindow"), combined = NSClassFromString(@"TSFullSplitWindow");
	Class preview = NSClassFromString(@"TSPreviewWindow");
	for (NSWindow *window in orderedWindows) {
		if (![window isVisible])
			continue;
		if ((source != Nil && [window isKindOfClass:source]) || (combined != Nil && [window isKindOfClass:combined]))
			return YES;
		if (preview != Nil && [window isKindOfClass:preview])
			return NO;
		if ([[window windowController] document] != nil)
			return NO;
		if ([window respondsToSelector:@selector(document)] && [(id<TSLaTeXPanelDocumentWindow>)window document] != nil)
			return NO;
	}
	return NO;
}

- (void)showFromSettings
{
	[self showWithSourceInFront:YES];
}

- (void)observeSourceWindow:(NSWindow *)window
{
	// With no object, the notice of every window would come.
	if (window == nil)
		return;
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(textWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:window];
}

- (BOOL)isToBeShown
{
	return shown;
}

// Whether the panel is shown, as the screen it goes by and its place go (TSLaTeXPanelLayout panelShown): the one
// state they follow, from the panel being open, TeXShop active or the panel not hidden while it is inactive, and the
// panel on the active Space, never from its window being visible.
- (BOOL)referenceShown
{
	return self.panelOpen && (!self.applicationInactive || !self.hidesWhileInactive) && self.onActiveSpace;
}

// Whether AppKit hides the panel while TeXShop is inactive: as PanelsFloat says until the nib is loaded.
- (BOOL)hidesWhileInactive
{
	return [self isWindowLoaded] ? [[self window] hidesOnDeactivate] : [[NSUserDefaults standardUserDefaults] boolForKey:PanelsFloatKey];
}

- (BOOL)onActiveSpace
{
	return ![self isWindowLoaded] || [[self window] isOnActiveSpace];
}

- (void)setPanelOpen:(BOOL)panelOpen
{
	_panelOpen = panelOpen;
	// What Settings › LaTeX Panel names its button by: the panel open now.
	TSLaTeXPanelLayout.panelOpen = panelOpen;
	[self publishReferenceShown];
}

- (void)setApplicationInactive:(BOOL)applicationInactive
{
	_applicationInactive = applicationInactive;
	[self publishReferenceShown];
}

// Before the nib is loaded, the state waits for it (windowDidLoad).
- (void)publishReferenceShown
{
	if ([self isWindowLoaded] && TSLaTeXPanelLayout.panelWindow == [self window])
		TSLaTeXPanelLayout.panelShown = self.referenceShown;
}

// TeXShop inactive, AppKit hides the panel (PanelsFloat), which stays open: by the screen of its place, neither kept on a screen nor
// its place kept. Active again, it is shown: by the screen it is on, kept inside it.
- (void)applicationActiveDidChange:(NSNotification *)notification
{
	BOOL inactive = [[notification name] isEqualToString:NSApplicationDidResignActiveNotification];
	if (![self isWindowLoaded]) {
		self.applicationInactive = inactive;
		return;
	}
	[self followScreenAfter:^{
		self.applicationInactive = inactive;
	}];
}

// Left on a Space no longer active, the panel goes by the screen of its place, neither kept on a screen nor its place
// kept; on the active Space again, it goes by the screen it is on, kept inside it. (The checks stand in for AppKit's
// Space of the window and its notices; the order of these as Spaces change or a window goes full screen is checked on
// a Mac.)
- (void)activeSpaceDidChange:(NSNotification *)notification
{
	if (![self isWindowLoaded])
		return;
	[self followScreenAfter:nil];
}

- (void)screensDidChange:(NSNotification *)notification
{
	if (![self isWindowLoaded])
		return;
	[self askScreen];
}

- (void)panelDidChangeOcclusion:(NSNotification *)notification
{
	[self askScreen];
}

// The screen the panel goes by may have changed (the screens, the panel's screen, what covers it, a move): asked at
// once, or, while the panel is laid out, once that is done.
- (void)askScreen
{
	if (self.laysOutPages) {
		self.screenToBeAsked = YES;
		return;
	}
	[self followScreenAfter:nil];
}

// The screen the panel and the settings go by has changed (TSLaTeXPanelLayout): the panel is laid out again for it,
// as the settings are. The notice comes as the panel asks, while it follows the screen: the layout is then done there.
- (void)referenceScreenDidChange:(NSNotification *)notification
{
	if (![self isWindowLoaded])
		return;
	self.transientContentWidth = 0;
	self.toBeLaidOutAgain = YES;
	if (!self.laysOutPages)
		[self followScreenAfter:nil];
}

// The one place the panel follows the screen it goes by: `change` (a layout, showing or hiding the panel) is done
// first, the notices of the window meanwhile only marking the screen to be asked; then the screen is asked and, while
// it has changed, the panel is laid out again by it, a few rounds at most, as the panel's new size may put it on
// another screen. Asked during that, `change` is done at once and the screen is asked in the rounds already going.
// Last, the one place the panel is found shown again, however that came (the menu, a source window, TeXShop or the
// Space becoming active): kept inside its screen then if it fitted as it was hidden (fitWhenHidden) and no longer does,
// whatever changed meanwhile (the screens, its size, AppKit moving it).
- (void)followScreenAfter:(nullable NS_NOESCAPE void (^)(void))change
{
	if (self.laysOutPages) {
		if (change != nil)
			change();
		self.screenToBeAsked = YES;
		return;
	}
	self.laysOutPages = YES;
	if (change != nil)
		change();
	self.screenToBeAsked = YES;
	for (NSInteger round = 0; round < 3; round++) {
		if (self.screenToBeAsked) {
			self.screenToBeAsked = NO;
			// Whether it is on the active Space is its window's, asked here each time.
			[self publishReferenceShown];
			if (TSLaTeXPanelLayout.panelWindow == [self window]) {
				NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
				[TSLaTeXPanelLayout checkReferenceScreenWithKeptOrigin:NSMakePoint([defaults floatForKey:PanelOriginXKey], [defaults floatForKey:PanelOriginYKey])];
			}
		}
		if (!self.toBeLaidOutAgain)
			break;
		self.toBeLaidOutAgain = NO;
		[self layOutPagesKeepingTop:YES];
		self.screenToBeAsked = YES;
	}
	self.screenToBeAsked = NO;
	self.toBeLaidOutAgain = NO;
	self.laysOutPages = NO;
	BOOL nowShown = self.referenceShown, shownAgain = nowShown && !self.followedShown;
	BOOL hiddenNow = !nowShown && self.followedShown;
	self.followedShown = nowShown;
	// Hidden now: whether it fits is taken as it is now, laid out as it hides.
	if (hiddenNow) {
		NSPoint kept;
		self.fitWhenHidden = [self originKeptOnScreen:&kept] && NSEqualPoints(kept, [[self window] frame].origin);
	}
	if (shownAgain && self.fitWhenHidden)
		[self keepOnScreen];
}

// The panel inside the visible part of its screen (TSLaTeXPanelLayout referenceScreenWithKeptOrigin:), its top left
// corner kept when it fits; a panel larger than the screen shows its top left.
- (void)keepOnScreen
{
	NSPoint placed;
	if (![self originKeptOnScreen:&placed])
		return;
	NSWindow *window = [self window];
	NSPoint origin = [window frame].origin;
	// Only a panel shown is kept on screen: one hidden or closing stays where its place is kept, to be kept inside the
	// screen it is shown on next if it fitted as it was hidden (followScreenAfter:).
	if (!self.referenceShown || NSEqualPoints(placed, origin))
		return;
	[window setFrameOrigin:placed];
}

// Where the panel's window is inside the visible part of the screen it goes by, its top left corner kept when it
// fits; NO without a window or a screen.
- (BOOL)originKeptOnScreen:(NSPoint *)origin
{
	if (![self isWindowLoaded])
		return NO;
	NSWindow *window = [self window];
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSScreen *screen = [TSLaTeXPanelLayout referenceScreenWithKeptOrigin:NSMakePoint([defaults floatForKey:PanelOriginXKey], [defaults floatForKey:PanelOriginYKey])];
	NSRect visible = [TSLaTeXPanelLayout visibleFrameOfScreen:screen], frame = [window frame];
	if (window == nil || NSIsEmptyRect(visible))
		return NO;
	// Put inside the screen only when the screen is larger than the window's frame alone: on a smaller one only the
	// size of the window follows the screen (§4.6).
	NSRect probe = [window frameRectForContentRect:NSMakeRect(0, 0, 100, 100)];
	if (![TSLaTeXPanelLayout placesWindowWithFrame:NSMakeSize(NSWidth(probe) - 100, NSHeight(probe) - 100) inVisible:visible.size])
		return NO;
	NSRect placed = frame;
	if (NSMaxX(placed) > NSMaxX(visible))
		placed.origin.x = NSMaxX(visible) - NSWidth(placed);
	if (NSMinX(placed) < NSMinX(visible))
		placed.origin.x = NSMinX(visible);
	if (NSMinY(placed) < NSMinY(visible))
		placed.origin.y = NSMinY(visible);
	if (NSMaxY(placed) > NSMaxY(visible))
		placed.origin.y = NSMaxY(visible) - NSHeight(placed);
	*origin = placed.origin;
	return YES;
}

- (void)hideWindow:(id)sender
{
	shown = NO;
	self.panelOpen = NO;
	[[self window] close];
}

- (void)panelWillClose:(NSNotification *)notification
{
        shown = NO;
        NSMenuItem *myItem = [[NSApp windowsMenu] itemWithTitle:NSLocalizedString(@"Close LaTeX Panel", @"Close LaTeX Panel")];
        [myItem  setTitle:NSLocalizedString(@"LaTeX Panel...", @"LaTeX Panel...")];
        [myItem setTag:0];
	// Hidden from now on, though the window is still visible as it closes: neither kept on a screen nor its place kept.
	[self followScreenAfter:^{
		self.panelOpen = NO;
	}];
}

- (void)panelDidMove:(NSNotification *)notification
{
	NSRect	myFrame;
	CGFloat	x, y;

	// A panel hidden or closing keeps its place, and the screen it goes by is that of its place.
	if (!self.referenceShown)
		return;
	myFrame = [[self window] frame];
	x = myFrame.origin.x; y = myFrame.origin.y;
	[[NSUserDefaults standardUserDefaults] setFloat:x forKey:PanelOriginXKey];
	[[NSUserDefaults standardUserDefaults] setFloat:y forKey:PanelOriginYKey];
	// [[self window] saveFrameUsingName:@"theLatexPanel"];
	[self askScreen];
}

// The panel's width changed, not by its own layout. A side dragged gives the width the panel keeps (chosenContentWidth,
// kept for the next time as the drag ends). Any other change of its width (a tool that sizes windows, AppKit pulling
// it inside a screen) is followed only for now (transientContentWidth): not kept, and given up when the screen the
// panel goes by changes, so that a width the panel was pushed to for a while never takes the place of the one dragged.
// A change of its height alone, or to less than the least, is not followed: it is laid out again as it was.
- (void)panelDidResize:(NSNotification *)notification
{
	NSWindow *window = [self window];
	if (self.laysOutPages)
		return;
	CGFloat width = NSWidth([[window contentView] bounds]);
	if ([window inLiveResize]) {
		self.chosenContentWidth = width;
		self.transientContentWidth = 0;
	} else if (fabs(width - self.laidOutContentWidth) >= 0.5 && width >= self.naturalContentWidth - 0.5)
		self.transientContentWidth = width;
	[self layoutPagesKeepingTop:YES];
}

- (void)panelDidEndLiveResize:(NSNotification *)notification
{
	[self keepChosenWidth];
}

// The width given is kept for the next time; brought back to the least, the panel needs none.
- (void)keepChosenWidth
{
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	if (self.chosenContentWidth > self.naturalContentWidth + 0.5)
		[defaults setDouble:self.chosenContentWidth forKey:TSPanelWidthKey];
	else {
		self.chosenContentWidth = 0;
		[defaults removeObjectForKey:TSPanelWidthKey];
	}
}

- (void)setIconTemplate:(BOOL)value
{
	// The pictures of the symbols have an image for each appearance (applyButtons), so they need no
	// template in dark appearance.
}

#pragma mark Layout

#define TSLaTeXPanelMargin ([TSLaTeXPanelLayout panelMargin])
static const void *TSLeastCellWidthKey = &TSLeastCellWidthKey;
// The size of the titles of a matrix of symbols or accents in the compiled panel.
static const void *TSTitleSizeKey = &TSTitleSizeKey;

static NSRect TSUnionOfSubviews(NSView *view)
{
	NSRect all = NSZeroRect;
	for (NSView *subview in [view subviews])
		all = NSIsEmptyRect(all) ? [subview frame] : NSUnionRect(all, [subview frame]);
	return all;
}

// The tab of the user's page is in the lower row while the page has a button, with the title the user gave it. Returns
// whether the tabs changed.
- (BOOL)followUserPage
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	NSTabViewItem *item = self.userItem;
	NSTabView *row = self.buttonPages.lastObject;
	NSSegmentedControl *chooser = self.pageChoosers.lastObject;
	if (item == nil || row == nil || chooser == nil)
		return NO;
	NSString *title = [store titleOfGroup:TSLaTeXPanelGroupUser language:store.catalog.currentLanguage];
	BOOL wanted = [[store placedButtonsOfGroup:TSLaTeXPanelGroupUser] count] > 0;
	BOOL shownNow = [[row tabViewItems] containsObject:item];
	if (wanted == shownNow && (!wanted || [[item label] isEqualToString:title]))
		return NO;
	NSTabViewItem *selected = [row selectedTabViewItem];
	[item setLabel:title];
	if (wanted && !shownNow)
		[row addTabViewItem:item];
	else if (!wanted && shownNow) {
		if (selected == item)
			selected = [row tabViewItemAtIndex:0];
		[row removeTabViewItem:item];
	}
	NSArray<NSTabViewItem *> *items = [row tabViewItems];
	[chooser setSegmentCount:(NSInteger)[items count]];
	[items enumerateObjectsUsingBlock:^(NSTabViewItem *one, NSUInteger index, BOOL *stop) {
		[chooser setLabel:[one label] forSegment:(NSInteger)index];
		[chooser setToolTip:nil forSegment:(NSInteger)index];
		[chooser setWidth:0 forSegment:(NSInteger)index];
	}];
	[chooser sizeToFit];
	NSUInteger index = selected != nil ? [items indexOfObject:selected] : 0;
	[row selectTabViewItemAtIndex:index == NSNotFound ? 0 : (NSInteger)index];
	[chooser setSelectedSegment:index == NSNotFound ? 0 : (NSInteger)index];
	return YES;
}

// Choosing a page with the segmented control above it.
- (void)choosePage:(NSSegmentedControl *)sender
{
	NSUInteger index = [self.pageChoosers indexOfObject:sender];
	if (index != NSNotFound)
		[self.buttonPages[index] selectTabViewItemAtIndex:[sender selectedSegment]];
}

// The compiled panels of the localizations draw each group in a tab view with its own frame, and the buttons
// with words as text that is gray until the pointer is over it. The groups now have a segmented control
// above them and no frame.
- (void)arrangeControls
{
	NSWindow *window = [self window];
	NSView *content = [window contentView];
	NSMutableArray<NSTabView *> *pages = [NSMutableArray array];
	for (NSView *view in [content subviews])
		if ([view isKindOfClass:[NSTabView class]])
			[pages addObject:(NSTabView *)view];
	if ([pages count] != 2)
		return;
	// The symbols are above the environments.
	[pages sortUsingComparator:^NSComparisonResult(NSTabView *a, NSTabView *b) {
		return NSMaxY([a frame]) > NSMaxY([b frame]) ? NSOrderedAscending : NSOrderedDescending;
	}];

	for (NSMatrix *matrix in [self allMatrices]) {
		// The buttons in use may change when the store does (buttonsDidChange:, applyButtons).
		for (NSButtonCell *cell in [matrix cells]) {
			if ([cell class] == [NSButtonCell class])
				object_setClass(cell, [TSLaTeXPanelButtonCell class]);
			[cell setBezelStyle:NSBezelStyleToolbar];
			// The panel, not AppKit, shows the frame under the pointer (TSShowsOutlineOnHover): AppKit draws the
			// frame of every bordered button, and the button fills it where the pointer is.
			// Any button with a frame may show it only under the pointer, as LPanelOutlines asks (applyOutlines).
			if (([cell showsBorderOnlyWhileMouseInside] || [cell isBordered]) && [cell isEnabled]) {
				[cell setShowsBorderOnlyWhileMouseInside:NO];
				[cell setBordered:YES];
				objc_setAssociatedObject(cell, TSOutlineCandidateKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			}
		}
		[matrix setIntercellSpacing:NSMakeSize(4, 4)];
		// The width of the words' buttons in the compiled panel, the least they have (layoutPages).
		objc_setAssociatedObject(matrix, TSLeastCellWidthKey, @([matrix cellSize].width), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		// A matrix is drawn again as the pointer enters it,
		// moves over it and leaves it, so that a filled frame follows the pointer. Its tracking area is
		// as large as the matrix (layoutPages). Every matrix has one, as LPanelOutlines may change.
		TSLaTeXPanelPointerWatcher *watcher = [[TSLaTeXPanelPointerWatcher alloc] init];
		watcher.matrix = matrix;
		if (self.pointerWatchers == nil)
			self.pointerWatchers = [NSMutableArray array];
		[self.pointerWatchers addObject:watcher];
	}

	NSMutableArray<NSSegmentedControl *> *choosers = [NSMutableArray array];
	for (NSTabView *page in pages) {
		NSMutableArray<NSString *> *labels = [NSMutableArray array];
		for (NSTabViewItem *item in [page tabViewItems])
			[labels addObject:[item label]];
		NSSegmentedControl *chooser = [NSSegmentedControl segmentedControlWithLabels:labels trackingMode:NSSegmentSwitchTrackingSelectOne
																			   target:self action:@selector(choosePage:)];
		[chooser sizeToFit];
		[chooser setAutoresizingMask:NSViewNotSizable];
		[choosers addObject:chooser];
		[content addSubview:chooser];
		[page setTabViewType:NSNoTabsNoBorder];
		[page setAutoresizingMask:NSViewNotSizable];
		// The groups keep their sizes when their pages change size.
		for (NSTabViewItem *item in [page tabViewItems])
			for (NSView *group in [[item view] subviews])
				[group setAutoresizingMask:NSViewNotSizable];
	}
	// The button that opens the LaTeX Panel settings, at the right of the segmented control of the lower group.
	NSImage *gear = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
	NSImage *picture = gear ?: [NSImage imageNamed:NSImageNameActionTemplate] ?: [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
	NSButton *settings = [NSButton buttonWithImage:picture target:self action:@selector(openSettings:)];
	[settings setTitle:@""];
	[settings setBordered:NO];
	[settings setImagePosition:NSImageOnly];
	[settings setContentTintColor:[NSColor secondaryLabelColor]];
	[settings sizeToFit];
	[settings setAutoresizingMask:NSViewNotSizable];
	[settings setToolTip:NSLocalizedString(@"LaTeX Panel Settings…", @"LaTeX Panel: opens Settings › LaTeX Panel")];
	[settings setAccessibilityLabel:[settings toolTip]];
	[content addSubview:settings];
	self.settingsButton = settings;
	[self applyOutlines];
	self.buttonPages = pages;
	self.pageChoosers = choosers;
	[self followUserPage];
	[self layoutPagesKeepingTop:NO];
	for (NSUInteger i = 0; i < [pages count]; i++) {
		[pages[i] selectTabViewItemAtIndex:0];
		[choosers[i] setSelectedSegment:0];
	}
}

// The titles as the cells they are in now have them: the words in the regular size of text; a title of a symbol or an
// accent set smaller, down to 9 points, before its middle is left out; every title in the color of text (not in the
// gray AppKit gives a title whose frame is hidden), centered, and losing its middle when it is longer than its cell.
// Done whenever the titles are set (applyButtons), as a title set anew has none of this, and when the cells change.
- (void)styleTitles
{
	NSFont *wordFont = [NSFont systemFontOfSize:[NSFont systemFontSize]];
	for (NSString *group in [TSLaTeXPanelStore sharedStore].catalog.groups)
		if ([[TSLaTeXPanelLayout groupsOfWords] containsObject:group])
			for (NSButtonCell *cell in [[self matrixOfGroup:group] cells])
				[cell setFont:wordFont];
	for (NSMatrix *matrix in [self fixedWidthMatrices]) {
		NSNumber *size = objc_getAssociatedObject(matrix, TSTitleSizeKey);
		if (size == nil) {
			size = @([[[[matrix cells] firstObject] font] pointSize] ?: [NSFont systemFontSize]);
			objc_setAssociatedObject(matrix, TSTitleSizeKey, size, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		}
		for (NSButtonCell *cell in [matrix cells]) {
			if ([cell image] != nil || [[cell title] length] == 0)
				continue;
			NSFontDescriptor *descriptor = [[cell font] fontDescriptor];
			NSFont *font = (descriptor != nil ? [NSFont fontWithDescriptor:descriptor size:[size doubleValue]] : nil) ?: wordFont;
			CGFloat room = [TSLaTeXPanelLayout titleWidthInCellWidth:[matrix cellSize].width
				hasVariant:[cell isKindOfClass:[TSLaTeXPanelVariantButtonCell class]]];
			[cell setFont:[TSLaTeXPanelLayout fontForTitle:[cell title] font:font width:room]];
		}
	}
	NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
	[centered setAlignment:NSTextAlignmentCenter];
	[centered setLineBreakMode:NSLineBreakByTruncatingMiddle];
	for (NSMatrix *matrix in [self allMatrices]) {
		for (NSButtonCell *cell in [matrix cells])
			if ([[cell title] length])
				[cell setAttributedTitle:[[NSAttributedString alloc] initWithString:[cell title] attributes:@{
					NSFontAttributeName: [cell font] ?: [NSFont systemFontOfSize:[NSFont smallSystemFontSize]],
					NSForegroundColorAttributeName: [NSColor labelColor], NSParagraphStyleAttributeName: centered}]];
		[matrix setNeedsDisplay:YES];
	}
}

// The buttons of words as wide as their titles need (TSLaTeXPanelLayout), each page as large as its largest group of
// buttons and the panel as wide as the widest page. Done again when the buttons change and when the screen the panel
// goes by does, with the top left corner of the panel where it was. The window's frame changing meanwhile asks
// nothing; the screen is asked once after, as the panel's new size may put it on another one.
- (void)layoutPagesKeepingTop:(BOOL)keepTop
{
	// Asked again while it is laid out: once more after, in the same rounds.
	if (self.laysOutPages) {
		self.toBeLaidOutAgain = YES;
		return;
	}
	[self followScreenAfter:^{
		[self layOutPagesKeepingTop:keepTop];
	}];
}

- (void)layOutPagesKeepingTop:(BOOL)keepTop
{
	self.laidOutFaces = [self faces];
	NSWindow *window = [self window];
	NSView *content = [window contentView];
	NSArray<NSTabView *> *pages = self.buttonPages;
	NSArray<NSSegmentedControl *> *choosers = self.pageChoosers;
	if ([pages count] != 2 || [choosers count] != 2)
		return;

	// Every button, symbol or word, has no frame of its own: a frame with rounded corners shows under the
	// pointer (or all the time when LPanelOutlines is NO; TSLaTeXPanelButtonCell). The buttons are a little apart so
	// that two frames never touch.
	// The words in the regular size of text, as in the segmented controls; each page of words as wide as its
	// widest word needs, with room for the chevron of the buttons with other shapes, never narrower than the short
	// titles of all the shapes it comes with need (its floor), and no wider than the screen leaves. The Document page
	// takes the cells of the Functions buttons as they are, as the lower row's pages of six columns.
	TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelStore sharedStore].catalog;
	NSMutableArray<NSMatrix *> *words = [NSMutableArray array];
	for (NSString *group in catalog.groups) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		if (matrix != nil && matrix != custombuttonmatrix && matrix != self.userMatrix && [[TSLaTeXPanelLayout groupsOfWords] containsObject:group])
			[words addObject:matrix];
	}
	NSFont *wordFont = [NSFont systemFontOfSize:[NSFont systemFontSize]];
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSScreen *screen = [TSLaTeXPanelLayout referenceScreenWithKeptOrigin:NSMakePoint([defaults floatForKey:PanelOriginXKey], [defaults floatForKey:PanelOriginYKey])];
	CGFloat chrome = NSWidth([window frame]) - NSWidth([content bounds]);
	CGFloat widest = screen != nil ? [TSLaTeXPanelLayout maximumGroupWidthOnScreen:screen] - chrome : CGFLOAT_MAX;
	for (NSMatrix *matrix in words) {
		NSMutableArray<NSNumber *> *candidates = [NSMutableArray array];
		for (NSButtonCell *cell in [matrix cells]) {
			[cell setFont:wordFont];
			// A button of the user's in an empty place widens nothing, nor does its chevron (§4.6): its title loses its
			// middle in the cell the others make.
			if (TSIsPlacedButton(cell))
				continue;
			// Each title with the chevron's corner only when its own button has one. A title TeXShop comes with widens
			// the page only so far; one the user has given, as before.
			CGFloat candidate = [TSLaTeXPanelLayout candidateWidthOfTitle:[cell title] font:wordFont
				hasVariant:[cell isKindOfClass:[TSLaTeXPanelVariantButtonCell class]]];
			if (!TSIsUserButton(cell) && [self isDefaultTitle:[cell title] ofTag:[cell tag] inMatrix:matrix])
				candidate = MIN(candidate, [TSLaTeXPanelLayout widestDefaultTitleWidthForColumns:[matrix numberOfColumns]]);
			[candidates addObject:@(candidate)];
		}
		CGFloat width = [TSLaTeXPanelLayout cellWidthForCandidates:candidates
			floorWidth:[TSLaTeXPanelLayout floorWidthOfGroup:[self groupOfMatrix:matrix] catalog:catalog]
			leastWidth:[objc_getAssociatedObject(matrix, TSLeastCellWidthKey) doubleValue]
			   columns:[matrix numberOfColumns] maximumGroupWidth:widest];
		[matrix setCellSize:NSMakeSize(width, [matrix cellSize].height)];
	}
	[custombuttonmatrix setCellSize:[functionsbuttonmatrix cellSize]];
	[self.userMatrix setCellSize:[functionsbuttonmatrix cellSize]];
	[self styleTitles];
	for (NSMatrix *matrix in [self allMatrices])
		[matrix sizeToCells];

	NSMutableArray<NSValue *> *pageSizes = [NSMutableArray array], *controls = [NSMutableArray array];
	void (^measure)(void) = ^{
		[pageSizes removeAllObjects];
		[controls removeAllObjects];
		for (NSUInteger i = 0; i < [pages count]; i++) {
			NSSize size = NSZeroSize;
			for (NSTabViewItem *item in [pages[i] tabViewItems]) {
				NSRect group = TSUnionOfSubviews([item view]);
				size.width = MAX(size.width, NSWidth(group));
				size.height = MAX(size.height, NSHeight(group));
			}
			[pageSizes addObject:[NSValue valueWithSize:size]];
			CGFloat beside = i == 1 ? 2 * (NSWidth([self.settingsButton frame]) + 8) : 0;
			[controls addObject:[NSValue valueWithSize:NSMakeSize(NSWidth([choosers[i] frame]) + beside, NSHeight([choosers[i] frame]))]];
		}
	};
	measure();
	// A long title given to the user's page does not widen the panel: its end is left out. The catalog's is always whole.
	NSTabViewItem *userItem = self.userItem;
	NSUInteger userSegment = userItem != nil ? [[pages[1] tabViewItems] indexOfObject:userItem] : NSNotFound;
	void (^labelUserPage)(CGFloat) = ^(CGFloat rowWidth) {
		if (userSegment == NSNotFound)
			return;
		NSSegmentedControl *lower = choosers[1];
		CGFloat beside = [controls[1] sizeValue].width - NSWidth([lower frame]);
		NSString *title = [[pages[1] tabViewItemAtIndex:(NSInteger)userSegment] label];
		BOOL whole = [title isEqualToString:[catalog titleOfGroup:TSLaTeXPanelGroupUser language:catalog.currentLanguage]];
		[TSLaTeXPanelLayout labelSegment:(NSInteger)userSegment ofControl:lower title:title width:whole ? CGFLOAT_MAX : rowWidth - beside
								   using:^(NSString *part) { return part; }];
		[lower sizeToFit];
		measure();
	};
	labelUserPage(MAX(MAX([pageSizes[0] sizeValue].width, [pageSizes[1] sizeValue].width), [controls[0] sizeValue].width));
	const CGFloat margin = TSLaTeXPanelMargin;
	// A group wider than the screen allows scrolls sideways; a window larger than the screen even so scrolls whole.
	NSRect visible = [TSLaTeXPanelLayout visibleFrameOfScreen:screen];
	NSRect probe = [window frameRectForContentRect:NSMakeRect(0, 0, 100, 100)];
	NSSize frameSize = NSMakeSize(NSWidth(probe) - 100, NSHeight(probe) - 100);
	TSLaTeXPanelFit *fit = [TSLaTeXPanelLayout fitGroups:pageSizes controls:controls spacing:12 margin:margin
												  frame:frameSize visible:visible.size];
	BOOL fits = !fit.scrollsWhole && ![fit.groupScrolls containsObject:@YES];
	self.naturalContentWidth = fit.contentSize.width;
	// The most the content may be: what the screen leaves; a panel that does not fit is as the screen makes it.
	CGFloat mostWidth = NSWidth(visible) > 0 ? MAX(fit.contentSize.width, floor(NSWidth(visible) - frameSize.width)) : CGFLOAT_MAX;
	CGFloat wanted = self.transientContentWidth > 0 ? self.transientContentWidth : self.chosenContentWidth;
	CGFloat chosen = fits ? MIN(wanted, mostWidth) : 0;
	if (chosen > fit.contentSize.width) {
		// Wider than it needs, by the user: the widest page of the lower row grows by as much as the panel, and every
		// page of it in the same proportion, each group of its buttons too, its spacing as it is (from its own width:
		// room the upper row left beside the lower one is not taken at once). The upper row is as it was.
		CGFloat lower = [pageSizes[1] sizeValue].width;
		if (lower > 0) {
			CGFloat scale = (lower + chosen - fit.contentSize.width) / lower;
			NSMutableArray<NSMatrix *> *grown = [NSMutableArray array];
			NSMutableArray<NSMatrix *> *candidates = [words mutableCopy];
			if (custombuttonmatrix != nil)
				[candidates addObject:custombuttonmatrix];
			NSMatrix *user = self.userMatrix;
			if (user != nil)
				[candidates addObject:user];
			for (NSMatrix *matrix in candidates)
				for (NSTabViewItem *item in [pages[1] tabViewItems]) {
					NSView *view = [item view];
					if (view != nil && [matrix isDescendantOf:view] && ![grown containsObject:matrix])
						[grown addObject:matrix];
				}
			for (NSMatrix *matrix in grown) {
				if (matrix == custombuttonmatrix || matrix == self.userMatrix)
					continue;
				NSInteger columns = MAX(1, [matrix numberOfColumns]);
				CGFloat group = [TSLaTeXPanelLayout groupWidthOfCellWidth:[matrix cellSize].width columns:columns];
				CGFloat width = floor((group * scale - (columns - 1) * TSLaTeXPanelCellSpacing) / columns);
				[matrix setCellSize:NSMakeSize(MAX([matrix cellSize].width, width), [matrix cellSize].height)];
			}
			[custombuttonmatrix setCellSize:[functionsbuttonmatrix cellSize]];
			[self.userMatrix setCellSize:[functionsbuttonmatrix cellSize]];
			[self styleTitles];
			for (NSMatrix *matrix in grown)
				[matrix sizeToCells];
			measure();
		}
		// The title takes the room the panel now has.
		labelUserPage(chosen - 2 * margin);
		fit = [TSLaTeXPanelLayout fitGroups:pageSizes controls:controls spacing:12 margin:margin
									  frame:frameSize visible:visible.size leastContentWidth:chosen];
	}
	// The pointer followed over the matrices as large as they are now, the lower row grown or not.
	[self trackPointer];
	NSView *container = [self containerForFit:fit];
	NSSize contentSize = fit.contentSize;
	// Only its width can be changed, by its sides, from the width it needs to what the screen leaves; a panel larger
	// than the screen not at all.
	self.laidOutContentWidth = contentSize.width;
	[window setContentMinSize:NSMakeSize(fits ? self.naturalContentWidth : contentSize.width, contentSize.height)];
	[window setContentMaxSize:NSMakeSize(fits ? mostWidth : contentSize.width, contentSize.height)];
	if (keepTop) {
		NSRect frame = [window frameRectForContentRect:NSMakeRect(0, 0, contentSize.width, contentSize.height)];
		NSRect old = [window frame];
		frame.origin = NSMakePoint(NSMinX(old), NSMaxY(old) - NSHeight(frame));
		[window setFrame:frame display:YES];
	} else
		[window setContentSize:contentSize];
	if (fit.scrollsWhole) {
		[self.wholeScroll setFrame:[content bounds]];
		[container setFrame:NSMakeRect(0, 0, fit.documentSize.width, fit.documentSize.height)];
		// The top left of it all first.
		[[self.wholeScroll contentView] scrollToPoint:NSMakePoint(0, MAX(0, fit.documentSize.height - NSHeight([[self.wholeScroll contentView] bounds])))];
		[self.wholeScroll reflectScrolledClipView:[self.wholeScroll contentView]];
	}
	[self keepOnScreen];

	CGFloat top = NSHeight([container bounds]) - margin;
	CGFloat scroller = [TSLaTeXPanelLayout scrollerHeight];
	for (NSUInteger i = 0; i < [pages count]; i++) {
		NSTabView *page = pages[i];
		NSSegmentedControl *chooser = choosers[i];
		NSSize size = [pageSizes[i] sizeValue];
		BOOL scrolls = [fit.groupScrolls[i] boolValue];
		NSRect place = [chooser frame];
		place.origin = NSMakePoint(round((NSWidth([container bounds]) - NSWidth(place)) / 2), top - NSHeight(place));
		[chooser setFrame:place];
		if (i == 1) {
			NSRect settings = [self.settingsButton frame];
			settings.origin = NSMakePoint(NSWidth([container bounds]) - margin - NSWidth(settings), round(NSMidY(place) - NSHeight(settings) / 2));
			[self.settingsButton setFrame:settings];
		}
		top = NSMinY(place) - 12;
		CGFloat height = size.height + (scrolls ? scroller : 0);
		NSRect row = NSMakeRect(margin, top - height, fit.rowWidth, height);
		if (scrolls) {
			NSScrollView *scroll = self.pageScrolls[i];
			[scroll setFrame:row];
			// The page fills what the scroll view shows, and is as wide as its group needs.
			NSSize scrolled = [scroll contentSize];
			[page setFrame:NSMakeRect(0, 0, MAX(size.width, scrolled.width), MAX(size.height, scrolled.height))];
			[[scroll contentView] scrollToPoint:NSMakePoint(0, MAX(0, NSHeight([page frame]) - scrolled.height))];
			[scroll reflectScrolledClipView:[scroll contentView]];
		} else
			[page setFrame:row];
		top -= height + margin;
		// Each group of buttons centered at the top of its page.
		for (NSTabViewItem *item in [page tabViewItems]) {
			NSView *view = [item view];
			NSRect group = TSUnionOfSubviews(view);
			[view setFrame:[page contentRect]];
			// The views of a page (a group of buttons, and on some pages a note) keep their places among themselves.
			CGFloat dx = round((NSWidth([view bounds]) - NSWidth(group)) / 2) - NSMinX(group);
			CGFloat dy = NSHeight([view bounds]) - NSMaxY(group);
			for (NSView *subview in [view subviews])
				[subview setFrameOrigin:NSMakePoint(NSMinX([subview frame]) + dx, NSMinY([subview frame]) + dy)];
		}
	}
}

// Puts the segmented controls, the settings button and the pages where the fit has them: in the window's content, a
// page that scrolls sideways in a scroll view of its own; or all in one scroll view. Returns what holds them.
- (NSView *)containerForFit:(TSLaTeXPanelFit *)fit
{
	NSView *content = [[self window] contentView];
	NSArray<NSTabView *> *pages = self.buttonPages;
	if (self.pageScrolls == nil) {
		NSMutableArray<NSScrollView *> *scrolls = [NSMutableArray array];
		for (NSUInteger i = 0; i < [pages count]; i++) {
			NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
			[scroll setDrawsBackground:NO];
			[scroll setHasHorizontalScroller:YES];
			[scroll setHasVerticalScroller:NO];
			[scroll setScrollerStyle:NSScrollerStyleLegacy];
			[scroll setAutoresizingMask:NSViewNotSizable];
			[scrolls addObject:scroll];
		}
		self.pageScrolls = scrolls;
		NSScrollView *whole = [[NSScrollView alloc] initWithFrame:[content bounds]];
		[whole setDrawsBackground:NO];
		[whole setHasHorizontalScroller:YES];
		[whole setHasVerticalScroller:YES];
		[whole setAutohidesScrollers:YES];
		[whole setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		[whole setDocumentView:[[NSView alloc] initWithFrame:NSZeroRect]];
		self.wholeScroll = whole;
	}
	NSView *container = content;
	if (fit.scrollsWhole) {
		container = [self.wholeScroll documentView];
		if ([self.wholeScroll superview] != content)
			[content addSubview:self.wholeScroll];
	} else
		[self.wholeScroll removeFromSuperview];
	void (^put)(NSView *, NSView *) = ^(NSView *view, NSView *holder) {
		if ([view superview] != holder) {
			[view removeFromSuperview];
			[holder addSubview:view];
		}
	};
	for (NSSegmentedControl *chooser in self.pageChoosers)
		put(chooser, container);
	put(self.settingsButton, container);
	for (NSUInteger i = 0; i < [pages count]; i++) {
		NSScrollView *scroll = self.pageScrolls[i];
		if ([fit.groupScrolls[i] boolValue]) {
			put(scroll, container);
			if ([scroll documentView] != pages[i]) {
				[pages[i] removeFromSuperview];
				[scroll setDocumentView:pages[i]];
			}
		} else {
			if ([scroll documentView] == pages[i])
				[scroll setDocumentView:nil];
			[scroll removeFromSuperview];
			put(pages[i], container);
		}
	}
	return container;
}

@end
