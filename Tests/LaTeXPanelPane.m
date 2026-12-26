// Settings › LaTeX Panel (TSLaTeXPanelPaneController) and the ways from the LaTeX Panel to it, offscreen, with defaults
// in memory (TestAppKitIsolation.h) and the folders of a temporary home: the pages and buttons as the panel has them,
// the choice kept, the shapes, what is typed saved at once, the marks as tokens, the pane itself
// (LaTeXPanelSettingsPane.inc), and from the panel: saving what is typed before a button inserts, Edit Button…, Add
// Button… and the gear, and whether the pane could choose the button (not while a sheet is open).
// Usage: LaTeXPanelPane <completionpanel1.2 nib> <temporary folder>
#import <Cocoa/Cocoa.h>
#import <objc/message.h>
#import "TestAppKitIsolation.h"
#import "PanelEnvironment.h"
#import "TSLaTeXPanelStore.h"
#import "TSLaTeXPanelController.h"
#import "TSLaTeXPanelPaneController.h"
#import "TSLaTeXPanelButtonGrid.h"
#import "TSLaTeXPanelLayout.h"
#import "TSSpecialInsertion.h"
#import "TSSettingsSearch.h"
#import "TSPlaceholderToken.h"
#import "TSLaTeXPanelIconPicker.h"
#import "TSTestDocumentView.h"
#import "TSKeyBindingsController.h"

static int failures, passes;
static void Check(BOOL ok, NSString *what)
{
	if (ok)
		passes++;
	else {
		failures++;
		fprintf(stderr, "FAIL: %s\n", what.UTF8String);
	}
}

static NSString *Work;
static NSUInteger StoreNumber;
static TSLaTeXPanelCatalog *Catalog;

static TSLaTeXPanelStore *MakeStore(NSUserDefaults *defaults)
{
	NSString *folder = [Work stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu", (unsigned long)++StoreNumber]];
	[NSFileManager.defaultManager createDirectoryAtPath:[folder stringByAppendingPathComponent:@"Library"] withIntermediateDirectories:YES attributes:nil error:NULL];
	return [[TSLaTeXPanelStore alloc] initWithDefaults:defaults catalog:Catalog
										 libraryFolder:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Library"]]
										  backupFolder:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Backups"]]];
}

@interface TSLaTeXPanelController (Notices)
- (void)textWindowDidBecomeKey:(NSNotification *)note;
- (void)pdfWindowDidBecomeKey:(NSNotification *)note;
- (void)panelDidMove:(NSNotification *)notification;
@end

// Two screens side by side, never asked of the window server (TSLaTeXPanelLayout screens; AppKit keeps its own), and the panel's window shown or not
// as a check says (its window is never ordered).
// Its frame and its visible frame apart: setting the frame sets the visible frame to it, which may be set after.
@interface StandInScreen : NSScreen
@property (nonatomic) NSRect standInFrame;
@property (nonatomic) NSRect standInVisibleFrame;
@end
@implementation StandInScreen
- (void)setStandInFrame:(NSRect)frame { _standInFrame = frame; _standInVisibleFrame = frame; }
- (NSRect)frame { return self.standInFrame; }
- (NSRect)visibleFrame { return self.standInVisibleFrame; }
@end
static NSArray<NSScreen *> *StandInScreens;
static IMP OriginalScreens, OriginalIsVisible;
static NSArray *StandInScreensOf(id class, SEL selector)
{
	return StandInScreens ?: ((NSArray *(*)(id, SEL))OriginalScreens)(class, selector);
}
static BOOL PanelVisibleForCheck;
static BOOL StandInIsVisible(NSWindow *window, SEL selector)
{
	if (StandInScreens != nil && window == TSLaTeXPanelLayout.panelWindow)
		return PanelVisibleForCheck;
	return ((BOOL (*)(id, SEL))OriginalIsVisible)(window, selector);
}

// The panel's window on the active Space or not as a check says (never ordered in, AppKit would say it is not).
static IMP OriginalIsOnActiveSpace;
static BOOL PanelOnActiveSpaceForCheck = YES;
static BOOL StandInIsOnActiveSpace(NSWindow *window, SEL selector)
{
	if (window == TSLaTeXPanelLayout.panelWindow)
		return PanelOnActiveSpaceForCheck;
	return ((BOOL (*)(id, SEL))OriginalIsOnActiveSpace)(window, selector);
}

// The panel's window told it moved as AppKit tells a window on screen whose origin changes, and how deep the panel's
// layout goes inside itself.
static IMP OriginalSetFrame, OriginalSetFrameOrigin, OriginalLayOut;
static void PostMoveIfMoved(NSWindow *window, NSPoint was)
{
	if (window == TSLaTeXPanelLayout.panelWindow && !NSEqualPoints(was, window.frame.origin))
		[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidMoveNotification object:window];
}
// Once, as the panel's frame is set and before setFrame:display: returns: what AppKit may tell then (a notice of
// the window going to another screen).
static void (^DuringSetFrame)(void);
static void MovingSetFrame(NSWindow *window, SEL selector, NSRect frame, BOOL display)
{
	NSPoint was = window.frame.origin;
	((void (*)(id, SEL, NSRect, BOOL))OriginalSetFrame)(window, selector, frame, display);
	if (window == TSLaTeXPanelLayout.panelWindow && DuringSetFrame != nil) {
		void (^during)(void) = DuringSetFrame;
		DuringSetFrame = nil;
		during();
	}
	PostMoveIfMoved(window, was);
}
static void MovingSetFrameOrigin(NSWindow *window, SEL selector, NSPoint origin)
{
	NSPoint was = window.frame.origin;
	((void (*)(id, SEL, NSPoint))OriginalSetFrameOrigin)(window, selector, origin);
	PostMoveIfMoved(window, was);
}
static NSInteger LayOutDepth, DeepestLayOut;
// Whether the panel was taken as shown at each layout, from when a check starts to keep it.
static NSMutableArray<NSNumber *> *LayOutShown;
static NSUInteger LayOutCount;
static void CountingLayOut(id panel, SEL selector, BOOL keepTop)
{
	LayOutCount++;
	[LayOutShown addObject:@(TSLaTeXPanelLayout.panelShown)];
	LayOutDepth++;
	DeepestLayOut = MAX(DeepestLayOut, LayOutDepth);
	((void (*)(id, SEL, BOOL))OriginalLayOut)(panel, selector, keepTop);
	LayOutDepth--;
}

// A pane in a window that is never shown.
static TSLaTeXPanelPaneController *MakePane(TSLaTeXPanelStore *store, NSUserDefaults *defaults, NSWindow *_Nullable *_Nullable out)
{
	TSLaTeXPanelPaneController *pane = [[TSLaTeXPanelPaneController alloc] initWithStore:store defaults:defaults];
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { completion(NSAlertFirstButtonReturn); };
	pane.iconSheetPresenter = ^(TSLaTeXPanelIconPicker *picker) { [picker cancel:nil]; };
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 880, 770) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	window.releasedWhenClosed = NO;
	[window.contentView addSubview:pane.view];
	[NSLayoutConstraint activateConstraints:@[[pane.view.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor constant:20],
		[pane.view.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor constant:-20],
		[pane.view.topAnchor constraintEqualToAnchor:window.contentView.topAnchor constant:20]]];
	[window layoutIfNeeded];
	if (out)
		*out = window;
	return pane;
}

static NSString *CommandOf(TSLaTeXPanelStore *store, NSString *button, NSString *shape)
{
	return [[store buttonWithIdentifier:button] shapeWithIdentifier:shape].command;
}

static NSDictionary *Shape(NSString *identifier, NSString *command) { return @{@"ID": identifier, @"Command": command}; }

// The text of what a field or a row shows, its tokens read back as the marks they show.
static NSString *TextOfDisplay(NSAttributedString *display)
{
	NSMutableString *text = [NSMutableString string];
	[display enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, display.length) options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
		if (value != nil && [value respondsToSelector:NSSelectorFromString(@"mark")])
			[text appendString:[value valueForKey:@"mark"]];
		else
			[text appendString:[display.string substringWithRange:range]];
	}];
	return text;
}

// The tokens a text shows, and their marks in order.
static NSArray<NSString *> *TokensOfDisplay(NSAttributedString *display)
{
	NSMutableArray<NSString *> *marks = [NSMutableArray array];
	[display enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, display.length) options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
		if (value != nil && [value respondsToSelector:NSSelectorFromString(@"mark")])
			[marks addObject:[value valueForKey:@"mark"]];
	}];
	return marks;
}
static NSUInteger TokenCount(NSAttributedString *display) { return TokensOfDisplay(display).count; }

// What TeXShop's delegate does with a request from the panel: the pane chooses, unless a sheet is open on Settings.
@interface SettingsStandIn : NSObject <TSLaTeXPanelSettingsOpening>
@property (strong) TSLaTeXPanelPaneController *pane;
@property (strong) TSLaTeXPanelController *panel;
@property BOOL sheetOpen;
@property (strong) NSMutableArray<NSString *> *asked;
@end

@implementation SettingsStandIn
// As TeXShop's delegate does with Show LaTeX Panel from the pane (its Window menu aside).
- (void)showLaTeXPanelFromSettings:(id)sender
{
	[self.panel showFromSettings];
}
- (void)hideLaTeXPanelFromSettings:(id)sender
{
	[self.panel hideWindow:nil];
}
- (void)showLaTeXPanelSettings:(TSLaTeXPanelSettingsRequest *)request
{
	// As TeXShop's delegate does: an empty place (Add Button…) or a group and button.
	if (request.emptyTag != NSNotFound) {
		[self.asked addObject:[NSString stringWithFormat:@"%@|#%ld", request.group ?: @"", (long)request.emptyTag]];
		request.chosen = !self.sheetOpen && [self.pane showGroup:request.group emptyTag:request.emptyTag];
		return;
	}
	[self.asked addObject:[NSString stringWithFormat:@"%@|%@", request.group ?: @"", request.button ?: @""]];
	request.chosen = !self.sheetOpen && [self.pane showGroup:request.group button:request.button];
}
@end

// The event a press or a right-click is made with (NSApp currentEvent), and the menus of shapes that would pop up.
@interface FakeEvent : NSObject
@property (weak) NSWindow *window;
@property NSPoint locationInWindow;
@property NSEventType type;
@end
@implementation FakeEvent
// Anything else is asked of a real event of the same kind at the same place.
- (id)forwardingTargetForSelector:(SEL)selector
{
	return [NSEvent mouseEventWithType:self.type location:self.locationInWindow modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1];
}
@end
static FakeEvent *CurrentFake;
static IMP OriginalCurrentEvent;
static NSUInteger PoppedMenus;
static id FakeCurrentEvent(id app, SEL selector)
{
	return CurrentFake ?: ((id (*)(id, SEL))OriginalCurrentEvent)(app, selector);
}
// Windows brought forward (never on screen: the window server is not asked).
// The windows of TeXShop the panel tells apart, by their class names, never shown: a source window, the one window with
// the source, and a Preview, which a document owns through its nib (document), not through a window controller.
@interface StandInWindow : NSWindow
@property BOOL visibleForCheck;
@end
@implementation StandInWindow
- (BOOL)isVisible { return self.visibleForCheck; }
@end
@interface TSTextEditorWindow : StandInWindow
@end
@implementation TSTextEditorWindow
@end
@interface TSFullSplitWindow : StandInWindow
@end
@implementation TSFullSplitWindow
@end
@interface TSPreviewWindow : StandInWindow
@property (weak) id document;
@end
@implementation TSPreviewWindow
@end
// Another window a document has without a window controller (its HTML window, say).
@interface OwnedWindow : StandInWindow
@property (weak) id document;
@end
@implementation OwnedWindow
@end
// A panel in front (the LaTeX Panel, say), visible for the check without being shown.
@interface StandInPanel : NSPanel
@end
@implementation StandInPanel
- (BOOL)isVisible { return YES; }
@end
static NSArray<NSWindow *> *StandInOrder;
// The windows as they are when StandInOrder gives none: one source window, which the panel inserts in.
static NSArray<NSWindow *> *DefaultOrder;
static NSArray *StandInOrderedWindows(id app, SEL selector) { return StandInOrder ?: DefaultOrder ?: @[]; }
static id MakeStandIn(Class class)
{
	StandInWindow *window = [[class alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	window.releasedWhenClosed = NO;
	window.visibleForCheck = YES;
	return window;
}

static NSUInteger BroughtForward;
static void CountBringForward(id window, SEL selector, id sender) { BroughtForward++; }
static NSMenu *LastPoppedMenu;

// The name of a shape in a menu, as VoiceOver reads it: the name its picture is described by, else its title.
static NSString *ShapeItemName(NSMenuItem *item)
{
	__block NSString *name = nil;
	NSAttributedString *shown = item.attributedTitle;
	if (shown.length)
		[shown enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, shown.length) options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
			if ([value isKindOfClass:[NSTextAttachment class]] && [((NSTextAttachment *)value).image.accessibilityDescription length]) {
				name = ((NSTextAttachment *)value).image.accessibilityDescription;
				*stop = YES;
			}
		}];
	return name ?: item.title;
}

static NSArray<NSString *> *ShapeItemNames(NSMenu *menu)
{
	NSMutableArray<NSString *> *names = [NSMutableArray array];
	for (NSMenuItem *item in menu.itemArray)
		[names addObject:ShapeItemName(item)];
	return names;
}
static BOOL CountPopUp(id menu, SEL selector, NSMenuItem *item, NSPoint location, NSView *view)
{
	PoppedMenus++;
	LastPoppedMenu = menu;
	return NO;
}
// A click on a cell of a matrix: in its corner of other shapes, or in its middle.
static void ClickAt(NSMatrix *matrix, NSInteger tag, BOOL corner, NSEventType type)
{
	NSInteger row = 0, column = 0;
	[matrix getRow:&row column:&column ofCell:[matrix cellWithTag:tag]];
	NSRect frame = [matrix cellFrameAtRow:row column:column];
	NSPoint point = corner ? NSMakePoint(NSMaxX(frame) - 2, matrix.isFlipped ? NSMaxY(frame) - 2 : NSMinY(frame) + 2) : NSMakePoint(NSMidX(frame), NSMidY(frame));
	CurrentFake = [FakeEvent new];
	CurrentFake.window = matrix.window;
	CurrentFake.locationInWindow = [matrix convertPoint:point toView:nil];
	CurrentFake.type = type;
	[matrix selectCellWithTag:tag];
}

// It stands in for the source in front: what is posted is taken as inserted (TSSpecialInsertionOutcome), unless it is
// to refuse it (no source, or one that does not let its text change); with a text view, it is inserted there as the
// document does (TSInsertSpecialIntoTextView), the text view telling whether it was.
@interface Listener : NSObject
@property (strong) NSMutableArray<NSString *> *posted;
@property BOOL refuses;
@property (strong) NSTextView *textView;
@end
@implementation Listener
- (void)got:(NSNotification *)n {
	if (self.refuses) return;
	BOOL inserted = YES;
	if (self.textView != nil) {
		id object = n.object;
		TSSpecialInsertionTemplate *insertion = [object isKindOfClass:TSSpecialInsertionTemplate.class] ? object : [TSSpecialInsertionTemplate templateWithString:object];
		// One change to undo, as an event of its own (the undo manager of the test does not group by events).
		NSUndoManager *undo = self.textView.undoManager;
		BOOL group = undo != nil && undo.groupingLevel == 0;
		if (group) [undo beginUndoGrouping];
		inserted = TSInsertSpecialIntoTextView(self.textView, insertion, @"LaTeX Panel", nil);
		if (group) [undo endUndoGrouping];
	}
	if (inserted) [self.posted addObject:[n.object description]];
	TSSpecialInsertionOutcome *outcome = n.userInfo[TSSpecialInsertionOutcomeKey];
	if (inserted && [outcome isKindOfClass:TSSpecialInsertionOutcome.class]) outcome.inserted = YES;
}
@end

// The relative luminance of an sRGB color (WCAG).
static double Luminance(NSColor *color)
{
	NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
	double (^linear)(double) = ^double(double c) { return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); };
	return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent);
}

// A button with two shapes drawn offscreen over the window's background, and in its corner the contrast of the
// chevron (the pixel that differs most) to the cell (the commonest pixel).
static double ChevronContrast(NSAppearanceName name, BOOL selected)
{
	NSView *back = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 60, 40)];
	back.appearance = [NSAppearance appearanceNamed:name];
	back.wantsLayer = NO;
	TSLaTeXPanelButtonGrid *grid = [[TSLaTeXPanelButtonGrid alloc] initWithFrame:NSMakeRect(0, 0, 60, 40)];
	[back addSubview:grid];
	TSLaTeXPanelGridItem *item = [[TSLaTeXPanelGridItem alloc] initWithIdentifier:@"Symbols.42" title:@"" pictureName:nil accessibilityLabel:@"x" changed:NO shapeCount:2 enabled:YES];
	[grid showItems:@[item] rows:1 columns:1 cellSize:NSMakeSize(40, 30) fixedWidth:NO];
	grid.selectedIdentifier = selected ? @"Symbols.42" : nil;
	TSLaTeXPanelGridCell *cell = grid.cells.firstObject;
	__block NSBitmapImageRep *rep = nil;
	[back.appearance performAsCurrentDrawingAppearance:^{
		NSImage *image = [[NSImage alloc] initWithSize:cell.bounds.size];
		[image lockFocusFlipped:YES];
		[NSColor.windowBackgroundColor setFill];
		NSRectFill(cell.bounds);
		[NSGraphicsContext saveGraphicsState];
		[cell drawRect:cell.bounds];
		[NSGraphicsContext restoreGraphicsState];
		rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect:cell.bounds];
		[image unlockFocus];
	}];
	if (rep == nil)
		return 0;
	CGFloat scale = rep.pixelsWide / NSWidth(cell.bounds);
	NSInteger side = (NSInteger)(TSLaTeXPanelVariantCorner * scale);
	NSCountedSet<NSString *> *counts = [NSCountedSet set];
	NSMutableDictionary<NSString *, NSColor *> *colors = [NSMutableDictionary dictionary];
	// The corner without its last 4 points, where the frame of a chosen cell curves.
	for (NSInteger y = rep.pixelsHigh - side; y < rep.pixelsHigh - (NSInteger)(4 * scale); y++)
		for (NSInteger x = rep.pixelsWide - side; x < rep.pixelsWide - (NSInteger)(4 * scale); x++) {
			NSColor *color = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
			NSString *key = [NSString stringWithFormat:@"%.3f %.3f %.3f", color.redComponent, color.greenComponent, color.blueComponent];
			[counts addObject:key];
			colors[key] = color;
		}
	NSString *commonest = nil;
	for (NSString *key in counts)
		if (commonest == nil || [counts countForObject:key] > [counts countForObject:commonest])
			commonest = key;
	double ground = Luminance(colors[commonest]), best = 1;
	for (NSString *key in colors) {
		double other = Luminance(colors[key]);
		best = MAX(best, (MAX(ground, other) + 0.05) / (MIN(ground, other) + 0.05));
	}
	return best;
}

// The mean luminance of the ink (the pixels mostly opaque) of a picture drawn in an appearance; -1 with no ink.
static double InkLuminance(NSImage *picture, NSAppearanceName name)
{
	__block NSBitmapImageRep *rep = nil;
	NSSize size = NSMakeSize(26, 26);
	[[NSAppearance appearanceNamed:name] performAsCurrentDrawingAppearance:^{
		rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:52 pixelsHigh:52 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
														isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
		rep.size = size;
		[NSGraphicsContext saveGraphicsState];
		NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
		[picture drawInRect:NSMakeRect(0, 0, size.width, size.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
		[NSGraphicsContext restoreGraphicsState];
	}];
	double sum = 0;
	NSInteger count = 0;
	for (NSInteger y = 0; y < rep.pixelsHigh; y++)
		for (NSInteger x = 0; x < rep.pixelsWide; x++) {
			NSColor *color = [rep colorAtX:x y:y];
			if (color.alphaComponent < 0.5)
				continue;
			// The color unpremultiplied, as it was drawn.
			NSColor *opaque = [NSColor colorWithSRGBRed:color.redComponent green:color.greenComponent blue:color.blueComponent alpha:1];
			sum += Luminance(opaque);
			count++;
		}
	return count ? sum / count : -1;
}

// The checks of the pane itself: LaTeXPanelSettingsPane.inc.
#include "LaTeXPanelSettingsPane.inc"

// The button with a title given to each of its shapes (a button has no name of its own: its shapes have titles).
static TSLaTeXPanelButton *Named(TSLaTeXPanelButton *button, NSString *title)
{
	NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
	for (TSLaTeXPanelShape *shape in button.shapes)
		[shapes addObject:[shape shapeWithTitle:title]];
	return [button buttonWithShapes:shapes];
}

// The title given to the shape a button shows (else to its first shape).
static NSString *_Nullable NameOf(TSLaTeXPanelButton *_Nullable button)
{
	return (button.displayedShape ?: button.shapes.firstObject).title;
}

// The LaTeX Panel with the pane on the same store: every button saves what is typed first; Edit Button… and
// the gear ask for Settings, and fail while a sheet is open.
static void CheckPanel(NSString *nib)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelStore *store = TSLaTeXPanelStore.sharedStore;
	NSWindow *paneWindow = nil;
	TSLaTeXPanelPaneController *pane = MakePane(store, defaults, &paneWindow);
	// The test document starts below the fields of the editor on every page, in the first size of Settings and in a
	// larger one, however tall the grid of the tallest page is.
	for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(1040, 780)], [NSValue valueWithSize:NSMakeSize(1400, 1000)], [NSValue valueWithSize:NSMakeSize(880, 770)]]) {
		[paneWindow setContentSize:size.sizeValue];
		[paneWindow layoutIfNeeded];
		NSString *overlapping = nil;
		for (NSString *group in store.catalog.groups) {
			[pane selectGroup:group];
			[pane.view layoutSubtreeIfNeeded];
			CGFloat top = NSMinY([pane.view convertRect:pane.testDocument.bounds fromView:pane.testDocument]);
			CGFloat fields = MAX(NSMaxY([pane.view convertRect:pane.usageField.bounds fromView:pane.usageField]),
				NSMaxY([pane.view convertRect:pane.bottomButton.bounds fromView:pane.bottomButton]));
			CGFloat label = NSMinY([pane.view convertRect:pane.testButton.bounds fromView:pane.testButton]);
			if (top < fields || label < fields)
				overlapping = [NSString stringWithFormat:@"%@ in %@: fields to %.0f, test document from %.0f", group, NSStringFromSize(size.sizeValue), fields, MIN(top, label)];
		}
		Check(overlapping == nil, [NSString stringWithFormat:@"The test document starts below the fields of the editor (%@)", overlapping ?: @"every page"]);
	}
	[paneWindow setContentSize:NSMakeSize(880, 770)];
	[paneWindow layoutIfNeeded];
	// + and - at their full height, between the list of shapes and the fields.
	NSRect list = [pane.view convertRect:pane.shapeTable.enclosingScrollView.bounds fromView:pane.shapeTable.enclosingScrollView];
	NSRect addRemove = [pane.view convertRect:pane.addRemoveControl.bounds fromView:pane.addRemoveControl];
	NSRect content = [pane.view convertRect:pane.commandField.bounds fromView:pane.commandField];
	Check(NSHeight(addRemove) >= pane.addRemoveControl.fittingSize.height && NSMinY(addRemove) >= NSMaxY(list) + 4 && NSMaxY(addRemove) + 4 <= NSMinY(content),
		[NSString stringWithFormat:@"+ and - are clear of the list of shapes and the fields (list to %.0f, + and - %.0f to %.0f, fields from %.0f)", NSMaxY(list), NSMinY(addRemove), NSMaxY(addRemove), NSMinY(content)]);
	// The columns of the shapes: dragged wider and narrower, never moved, and the list never wider than its frame.
	NSTableView *shapes = pane.shapeTable;
	NSTableColumn *front = shapes.tableColumns[0], *display = shapes.tableColumns[1];
	Check(!shapes.allowsColumnReordering && front.resizingMask == NSTableColumnNoResizing && front.minWidth == front.width && front.maxWidth == front.width && (display.resizingMask & NSTableColumnUserResizingMask) && display.maxWidth > 300 &&
		  [shapes.autosaveName isEqualToString:@"SettingsLaTeXPanelShapes"] && shapes.autosaveTableColumns && NSWidth(shapes.frame) <= NSWidth(shapes.enclosingScrollView.contentView.bounds) + 0.5,
		  @"The width of Display can be dragged and is kept, Front has one width, and the columns stay in their order");
	SettingsStandIn *settings = [SettingsStandIn new];
	settings.pane = pane;
	settings.asked = [NSMutableArray array];
	NSApp.delegate = (id)settings;
	Listener *listener = [Listener new];
	listener.posted = [NSMutableArray array];
	[NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"completionpanel" object:nil];

	OriginalIsOnActiveSpace = method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(isOnActiveSpace)), (IMP)StandInIsOnActiveSpace);
	TSLaTeXPanelController *panel = [[TSLaTeXPanelController alloc] initWithWindow:nil];
	NSArray *objects = nil;
	if (![[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:nib] bundle:nil] instantiateWithOwner:panel topLevelObjects:&objects]) {
		Check(NO, @"the panel loads");
		return;
	}
	[panel windowDidLoad];
	NSMatrix *math = [panel valueForKey:@"symbolsbuttonmatrix"], *greek = [panel valueForKey:@"greekbuttonmatrix"];

	// A press saves what is typed in the pane first, and inserts it.
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane selectShape:@"Symbols.42/emptyset"];
	[pane typeCommand:@"\\typed"];
	[math selectCellWithTag:42];
	[panel putsymbols:math];
	Check([listener.posted.lastObject isEqual:@"\\typed"] && [CommandOf(store, @"Symbols.42", @"Symbols.42/emptyset") isEqual:@"\\typed"], @"a press inserts what was typed in the pane, saved first");

	// VoiceOver: Insert, the shapes, Edit Button…
	NSArray<NSAccessibilityCustomAction *> *actions = [math cellWithTag:42].accessibilityCustomActions;
	Check(actions.count == 4 && [actions[0].name containsString:@"\\typed"] && [actions[3].name hasPrefix:@"Edit Button"], @"the actions: Insert, the two shapes, Edit Button…");
	[pane showGroup:@"Greek" button:@"Greek.0"];
	settings.sheetOpen = YES;
	Check(!actions[3].handler() && [pane.buttonIdentifier isEqual:@"Greek.0"], @"Edit Button… fails while a sheet is open on Settings");
	settings.sheetOpen = NO;
	Check(actions[3].handler() && [pane.buttonIdentifier isEqual:@"Symbols.42"], @"the same action chooses the button when the sheet is closed");
	NSInteger one = 0;
	while (one < 55 && [store buttonOfTag:one inGroup:@"Symbols"].usableShapes.count != 1)
		one++;
	NSArray<NSAccessibilityCustomAction *> *single = [math cellWithTag:one].accessibilityCustomActions;
	Check(single.count == 2, @"a button with one shape has Insert and Edit Button…");

	// Edit Button… of a button gone since fails and asks for nothing.
	NSUInteger asked = settings.asked.count;
	NSString *gone = @"u:00000000-0000-0000-0000-000000000721";
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": @{@"ID": gone, @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-000000000721", @"\\gone")]}}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	NSArray<NSAccessibilityCustomAction *> *custom = [((NSMatrix *)[panel valueForKey:@"custombuttonmatrix"]) cellWithTag:18].accessibilityCustomActions;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	Check(custom.count >= 2 && !custom.lastObject.handler() && settings.asked.count == asked, @"Edit Button… of a button gone fails and opens nothing");

	// Buttons not a dictionary: a shape chosen with VoiceOver is inserted once; nothing is kept or shown, and the
	// pane keeps its records.
	NSString *recorded = @"u:00000000-0000-0000-0000-000000000722";
	[defaults setObject:@{@"Version": @1, @"Buttons": @42, @"Placed": @{@"Customized.18": @{@"ID": recorded, @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-000000000722", @"\\recorded")]}}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[pane showGroup:@"Customized" button:recorded];
	[pane typeTitle:@"Record"];
	[pane commitPendingEdit];
	NSButtonCell *emptyset = [math cellWithTag:42];
	NSString *picture = emptyset.image.name;
	NSArray<NSAccessibilityCustomAction *> *choices = emptyset.accessibilityCustomActions;
	[listener.posted removeAllObjects];
	BOOL done = choices.count == 4 && choices[2].handler();
	Check(done && listener.posted.count == 1 && [listener.posted.lastObject isEqual:@"\\varnothing "] && [emptyset.image.name isEqual:picture]
		  && [[defaults objectForKey:TSLaTeXPanelButtonsKey][@"Buttons"] isEqual:@42],
		  @"Buttons broken: a shape chosen on the panel is inserted once, not kept, not shown, and the pane keeps its records");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];

	// The gear: the settings at the group of the button last pressed.
	[greek selectCellWithTag:2];
	[panel putgreek:greek];
	NSButton *gear = [panel valueForKey:@"settingsButton"];
	[gear performClick:nil];
	Check([settings.asked.lastObject isEqual:@"Greek|"] && [pane.group isEqual:@"Greek"], @"the gear opens the settings at the group last used");

	// The corner or the button itself is decided as it is pressed: a corner whose shapes fall below two once what is
	// typed is saved opens no menu and inserts nothing.
	OriginalCurrentEvent = method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(currentEvent)), (IMP)FakeCurrentEvent);
	method_setImplementation(class_getInstanceMethod(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:)), (IMP)CountPopUp);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[listener.posted removeAllObjects];
	ClickAt(math, 42, YES, NSEventTypeLeftMouseUp);
	[panel putsymbols:math];
	CurrentFake = nil;
	Check(PoppedMenus == 1 && listener.posted.count == 0, @"the corner of a button with two shapes opens their menu and inserts nothing");
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane selectShape:@"Symbols.42/emptyset"];
	[pane typeCommand:@""];
	ClickAt(math, 42, YES, NSEventTypeLeftMouseUp);
	[panel putsymbols:math];
	CurrentFake = nil;
	// What is typed is saved as it is typed: the button has one shape left when its corner is pressed.
	Check([CommandOf(store, @"Symbols.42", @"Symbols.42/emptyset") isEqual:@""] && PoppedMenus == 1 && [listener.posted isEqual:@[@"\\varnothing "]],
		  [NSString stringWithFormat:@"the corner of a button whose other shape was just emptied opens no menu and inserts the shape left (%@)", listener.posted]);
	[listener.posted removeAllObjects];
	ClickAt(math, 42, NO, NSEventTypeLeftMouseUp);
	[panel putsymbols:math];
	CurrentFake = nil;
	Check([listener.posted isEqual:@[@"\\varnothing "]], @"the button itself still inserts the shape left");
	// Edit Button… of the right-click menu and of VoiceOver, taken while the button still has a shape left.
	ClickAt(math, 42, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	NSMenuItem *editLeft = math.menu.itemArray.lastObject;
	NSArray<NSAccessibilityCustomAction *> *leftActions = [math cellWithTag:42].accessibilityCustomActions;
	Check([editLeft.title hasPrefix:@"Edit Button"] && leftActions.count == 2 && [leftActions.lastObject.name hasPrefix:@"Edit Button"],
		  [NSString stringWithFormat:@"a button with one shape left: its menu and its actions end with Edit Button… (%lu actions)", (unsigned long)leftActions.count]);
	// That shape emptied too: the button is left with drafts only and so not pressable, and can still be edited (audit
	// 1-6): the action taken before asks the settings for it.
	[pane selectShape:@"Symbols.42/varnothing"];
	[pane typeCommand:@""];
	asked = settings.asked.count;
	BOOL editDone = leftActions.lastObject.handler();
	Check(editDone && settings.asked.count == asked + 1 && [CommandOf(store, @"Symbols.42", @"Symbols.42/varnothing") isEqual:@""] && listener.posted.count == 1,
		  [NSString stringWithFormat:@"Edit Button… of VoiceOver on a button left with drafts only asks the settings for it (%d, %lu asked)",
		   editDone, (unsigned long)(settings.asked.count - asked)]);
	asked = settings.asked.count;
	// The button with drafts only: disabled and read by its title as before, with Edit Button… its only VoiceOver
	// action; the item of the menu taken before asks the settings for it too.
	NSButtonCell *drafts = [math cellWithTag:42];
	BOOL listed = NO;
	for (id child in math.accessibilityChildren)
		listed = listed || [[child accessibilityAttributeValue:NSAccessibilityDescriptionAttribute] isEqual:drafts.accessibilityLabel]
			|| [[child accessibilityLabel] isEqual:drafts.accessibilityLabel];
	Check(!drafts.isEnabled && drafts.isAccessibilityElement && drafts.accessibilityLabel.length > 0 && listed && drafts.accessibilityCustomActions.count == 1
		  && [drafts.accessibilityCustomActions.firstObject.name hasPrefix:@"Edit Button"],
		  [NSString stringWithFormat:@"a button with drafts only is disabled, read by its title (%@, listed %d) and has Edit Button… alone (%lu)",
		   drafts.accessibilityLabel, listed, (unsigned long)drafts.accessibilityCustomActions.count]);
	// The item of the menu taken before: the shape typed back and emptied again, each saved as it is typed; choosing
	// the item then, with drafts only left, asks the settings for nothing.
	[pane selectShape:@"Symbols.42/varnothing"];
	[pane typeCommand:@"\\varnothing "];
	Check([CommandOf(store, @"Symbols.42", @"Symbols.42/varnothing") isEqual:@"\\varnothing "],
		  [NSString stringWithFormat:@"typed back, \\varnothing is stored again at once (%@)", CommandOf(store, @"Symbols.42", @"Symbols.42/varnothing")]);
	[pane typeCommand:@""];
	[NSApp sendAction:editLeft.action to:editLeft.target from:editLeft];
	Check(settings.asked.count == asked + 1 && [CommandOf(store, @"Symbols.42", @"Symbols.42/varnothing") isEqual:@""],
		  @"Edit Button… of the menu taken before, with drafts only left, asks the settings for it");
	asked = settings.asked.count;
	// A new right-click on a button left with no shape: Edit Button… alone.
	[pane selectShape:@"Symbols.42/varnothing"];
	[pane typeCommand:@""];
	ClickAt(math, 42, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	Check([CommandOf(store, @"Symbols.42", @"Symbols.42/varnothing") isEqual:@""] && math.menu.numberOfItems == 1
		  && [math.menu.itemArray.firstObject.title hasPrefix:@"Edit Button"] && settings.asked.count == asked,
		  @"a right-click on a button that saving what is typed leaves with no shape saves it and has Edit Button… alone");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	ClickAt(math, 42, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	Check(math.menu.numberOfItems == 6, @"a right-click on a button with two shapes: Insert, the shapes, Edit Button…");
	CurrentFake = nil;

	// A menu item, used, saves what is typed in the settings first and finds its button and shape again by their IDs in
	// the store as it then is: Insert inserts what the button shows then, once; a shape inserts its command then (fifth
	// audit 03).
	void (^use)(NSMenuItem *) = ^(NSMenuItem *item) { [NSApp sendAction:item.action to:item.target from:item]; };
	NSMenuItem *oldInsert = [math.menu itemAtIndex:0], *oldVarnothing = [math.menu itemAtIndex:3];
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane selectShape:@"Symbols.42/emptyset"];
	[pane typeCommand:@"\\auditPending"];
	[listener.posted removeAllObjects];
	use(oldInsert);
	Check([CommandOf(store, @"Symbols.42", @"Symbols.42/emptyset") isEqual:@"\\auditPending"] && [listener.posted isEqual:@[@"\\auditPending"]],
		  [NSString stringWithFormat:@"fifth 03: Insert of a menu made before saves what is typed and inserts it once (%@, %@)",
		   CommandOf(store, @"Symbols.42", @"Symbols.42/emptyset"), listener.posted]);
	[pane selectShape:@"Symbols.42/varnothing"];
	[pane typeCommand:@"\\auditVar"];
	[listener.posted removeAllObjects];
	use(oldVarnothing);
	Check([CommandOf(store, @"Symbols.42", @"Symbols.42/varnothing") isEqual:@"\\auditVar"] && [listener.posted isEqual:@[@"\\auditVar"]]
		  && [[store buttonWithIdentifier:@"Symbols.42"].chosenShapeIdentifier isEqual:@"Symbols.42/varnothing"],
		  [NSString stringWithFormat:@"fifth 03: a shape of a menu made before saves what is typed, is kept and inserts it once (%@)", listener.posted]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	ClickAt(math, 42, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	oldInsert = [math.menu itemAtIndex:0];
	NSMenuItem *oldEmptyset = [math.menu itemAtIndex:2];
	LastPoppedMenu = nil;
	ClickAt(math, 42, YES, NSEventTypeLeftMouseUp);
	[panel putsymbols:math];
	CurrentFake = nil;
	NSMenuItem *oldChevronEmptyset = [LastPoppedMenu itemAtIndex:0];
	[defaults setObject:@{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Shapes": @[Shape(@"Symbols.42/emptyset", @"external-new")]}}} forKey:TSLaTeXPanelButtonsKey];
	[listener.posted removeAllObjects];
	use(oldInsert);
	use(oldEmptyset);
	use(oldChevronEmptyset);
	Check([listener.posted isEqual:@[@"external-new", @"external-new", @"external-new"]],
		  [NSString stringWithFormat:@"fifth 03: changed elsewhere after the menus were made, Insert and the shape insert the command now (%@)", listener.posted]);
	[defaults setObject:@{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Shapes": @[Shape(@"Symbols.42/emptyset", @"")], @"Removed": @[@"Symbols.42/varnothing"]}}} forKey:TSLaTeXPanelButtonsKey];
	[listener.posted removeAllObjects];
	use(oldInsert);
	use(oldEmptyset);
	Check(listener.posted.count == 0, [NSString stringWithFormat:@"fifth 03: with no usable shape left, Insert and the shape insert nothing (%@)", listener.posted]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	// Moved since, the button of a menu item is found by its ID, not by its place.
	NSMatrix *customs = [panel valueForKey:@"custombuttonmatrix"];
	NSString *mineP = @"u:00000000-0000-0000-0000-000000000701", *mineQ = @"u:00000000-0000-0000-0000-000000000702";
	NSDictionary *(^mine)(NSString *, NSString *) = ^NSDictionary *(NSString *identifier, NSString *command) {
		return @{@"ID": identifier, @"Shapes": @[Shape([identifier stringByReplacingOccurrencesOfString:@"-0000-0000-0000-" withString:@"-0000-0000-0001-"], command)]};
	};
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": mine(mineP, @"\\mineP"), @"Customized.19": mine(mineQ, @"\\mineQ")}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	ClickAt(customs, 18, NO, NSEventTypeRightMouseDown);
	[customs.menu.delegate menuNeedsUpdate:customs.menu];
	CurrentFake = nil;
	NSMenuItem *firstInsert = [customs.menu itemAtIndex:0];
	NSMenuItem *editFirst = customs.menu.itemArray.lastObject;
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.19": mine(mineP, @"\\mineP"), @"Customized.18": mine(mineQ, @"\\mineQ")}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[listener.posted removeAllObjects];
	use(firstInsert);
	Check([listener.posted isEqual:@[@"\\mineP"]], [NSString stringWithFormat:@"fifth 03: Insert of a button moved since inserts that button's (%@)", listener.posted]);

	// Edit Button… of the right-click menu, used, saves what is typed in the settings first and finds its button
	// again by its ID: the settings show it only while it is shown (sixth audit 02).
	ClickAt(customs, 11, NO, NSEventTypeRightMouseDown);
	[customs.menu.delegate menuNeedsUpdate:customs.menu];
	CurrentFake = nil;
	NSMenuItem *editEleven = customs.menu.itemArray.lastObject;
	Check([editEleven.title hasPrefix:@"Edit Button"] && [editFirst.title hasPrefix:@"Edit Button"], @"sixth 02: the right-click menus end with Edit Button…");
	// Moved: the settings show it by its ID.
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	asked = settings.asked.count;
	use(editFirst);
	Check(settings.asked.count == asked + 1 && [pane.buttonIdentifier isEqual:mineP],
		  [NSString stringWithFormat:@"sixth 02: Edit Button… of a button moved shows it (%@)", pane.buttonIdentifier]);
	// Deleted elsewhere since: nothing is asked and the pane keeps its button.
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": mine(mineQ, @"\\mineQ")}} forKey:TSLaTeXPanelButtonsKey];
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	asked = settings.asked.count;
	use(editFirst);
	Check(settings.asked.count == asked && [pane.group isEqual:@"Symbols"] && [pane.buttonIdentifier isEqual:@"Symbols.42"],
		  [NSString stringWithFormat:@"sixth 02: Edit Button… of a button deleted since asks nothing (%@, %@)", pane.group, pane.buttonIdentifier]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	// A sheet open on Settings keeps the pane where it is; what is typed is saved all the same.
	ClickAt(greek, 2, NO, NSEventTypeRightMouseDown);
	[greek.menu.delegate menuNeedsUpdate:greek.menu];
	CurrentFake = nil;
	NSMenuItem *editGreek = greek.menu.itemArray.lastObject;
	NSString *greekButton = [store buttonOfTag:2 inGroup:@"Greek"].identifier;
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane selectShape:@"Symbols.42/emptyset"];
	[pane typeCommand:@"\\sheetPending"];
	settings.sheetOpen = YES;
	asked = settings.asked.count;
	use(editGreek);
	Check([CommandOf(store, @"Symbols.42", @"Symbols.42/emptyset") isEqual:@"\\sheetPending"] && settings.asked.count == asked + 1
		  && [pane.buttonIdentifier isEqual:@"Symbols.42"],
		  [NSString stringWithFormat:@"sixth 02: with a sheet open, Edit Button… saves what is typed and leaves the pane at its button (%@, %@)",
		   CommandOf(store, @"Symbols.42", @"Symbols.42/emptyset"), pane.buttonIdentifier]);
	settings.sheetOpen = NO;
	use(editGreek);
	Check(greekButton != nil && [pane.buttonIdentifier isEqual:greekButton], [NSString stringWithFormat:@"sixth 02: the sheet closed, the same item shows the button (%@)", pane.buttonIdentifier]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// A shape whose command is a mark alone is named by the mark, as the title of the button is (rule iv): in the
	// right-click menu, the chevron's menu and the VoiceOver actions (fourth audit 04).
	TSLaTeXPanelShape *sample = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"Symbols.42/x" command:@"  #INS#\n" defaultCommand:nil pictureName:nil];
	Check([TSLaTeXPanelShapeName(sample.command) isEqual:@"#INS#"] && [TSLaTeXPanelShapeName(@"\\a#SEL#") isEqual:@"\\a"]
		  && [TSLaTeXPanelShapeName(@"#SEL##PASTE#") isEqual:@"#SEL##PASTE#"] && [TSLaTeXPanelShapeName(@"#IN#SEL#S#") isEqual:@"#INS#"]
		  && [TSLaTeXPanelShapeName(@"#SE#INS#L#") isEqual:@"#SEL#"],
		  [NSString stringWithFormat:@"the name of a shape: the marks only when nothing else shows (%@)", TSLaTeXPanelShapeName(sample.command)]);
	for (NSString *mark in @[@"#SEL#", @"#PASTE#", @"#INS#"]) {
		[pane showGroup:@"Symbols" button:@"Symbols.42"];
		[pane selectShape:@"Symbols.42/emptyset"];
		[pane typeCommand:mark];
		[pane commitPendingEdit];
		NSArray<NSAccessibilityCustomAction *> *named = [math cellWithTag:42].accessibilityCustomActions;
		ClickAt(math, 42, NO, NSEventTypeRightMouseDown);
		[math.menu.delegate menuNeedsUpdate:math.menu];
		CurrentFake = nil;
		NSString *insert = [NSString stringWithFormat:@"Insert “%@”", mark];
		LastPoppedMenu = nil;
		ClickAt(math, 42, YES, NSEventTypeLeftMouseUp);
		[panel putsymbols:math];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		Check(named.count == 4 && [named[0].name isEqual:insert] && [named[1].name isEqual:mark]
			  && math.menu.numberOfItems == 6 && [[math.menu itemAtIndex:0].title isEqual:insert] && [ShapeItemName([math.menu itemAtIndex:2]) isEqual:mark]
			  && chevron.numberOfItems == 2 && [ShapeItemName([chevron itemAtIndex:0]) isEqual:mark],
			  [NSString stringWithFormat:@"fourth 04: %@ alone is named by itself: actions %@, menu %@, chevron %@", mark,
			   [named valueForKey:@"name"], ShapeItemNames(math.menu), ShapeItemNames(chevron)]);
	}
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// Blank shapes of one button are named by the word for blank and their places in the VoiceOver actions, by the word
	// alone in the right-click menu and the chevron's menu (ninth audit 01; the menus show no places).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000F1";
		[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": @{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000F2", @" "), Shape(@"u:00000000-0000-0000-0000-0000000000F3", @"\t"),
			Shape(@"u:00000000-0000-0000-0000-0000000000F4", @"")]}}} forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		NSMatrix *blanks = [panel valueForKey:@"custombuttonmatrix"];
		NSString *blank = NSLocalizedString(@"(Blank)", @"");
		NSString *first = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), blank, 1UL];
		NSString *second = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), blank, 2UL];
		NSArray<NSAccessibilityCustomAction *> *named = [blanks cellWithTag:18].accessibilityCustomActions;
		ClickAt(blanks, 18, NO, NSEventTypeRightMouseDown);
		[blanks.menu.delegate menuNeedsUpdate:blanks.menu];
		CurrentFake = nil;
		LastPoppedMenu = nil;
		ClickAt(blanks, 18, YES, NSEventTypeLeftMouseUp);
		[panel putcustomized:blanks];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		NSString *insert = [NSString stringWithFormat:NSLocalizedString(@"Insert “%@”", @""), blank];
		Check(named.count == 4 && [named[0].name isEqual:insert] && [named[1].name isEqual:first] && [named[2].name isEqual:second]
			  && blanks.menu.numberOfItems == 6 && [ShapeItemName([blanks.menu itemAtIndex:2]) isEqual:blank] && [ShapeItemName([blanks.menu itemAtIndex:3]) isEqual:blank]
			  && chevron.numberOfItems == 2 && [ShapeItemName([chevron itemAtIndex:0]) isEqual:blank] && [ShapeItemName([chevron itemAtIndex:1]) isEqual:blank],
			  [NSString stringWithFormat:@"ninth 01: a space and a tab are blank, apart: actions %@, menu %@, chevron %@",
			   [named valueForKey:@"name"], [blanks.menu.itemArray valueForKey:@"title"], ShapeItemNames(chevron)]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// Long and many-line shapes are named by their titles (rule iv) in the VoiceOver actions, the right-click menu and the
	// chevron's menu; names the same once cut are told apart by their places in the actions (ninth audit 01).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000F5";
		[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": @{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000F6", @"abcdefghijklX#INS#"), Shape(@"u:00000000-0000-0000-0000-0000000000F7", @"abcdefghijklY"),
			Shape(@"u:00000000-0000-0000-0000-0000000000F8", @"\n  first line  \nsecond line")]}}} forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		NSMatrix *longs = [panel valueForKey:@"custombuttonmatrix"];
		NSString *cut = TSLaTeXPanelTextTitle(@"abcdefghijklY");
		NSString *first = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), cut, 1UL];
		NSString *second = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), cut, 2UL];
		NSArray<NSAccessibilityCustomAction *> *named = [longs cellWithTag:18].accessibilityCustomActions;
		ClickAt(longs, 18, NO, NSEventTypeRightMouseDown);
		[longs.menu.delegate menuNeedsUpdate:longs.menu];
		CurrentFake = nil;
		LastPoppedMenu = nil;
		ClickAt(longs, 18, YES, NSEventTypeLeftMouseUp);
		[panel putcustomized:longs];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		NSString *insert = [NSString stringWithFormat:NSLocalizedString(@"Insert “%@”", @""), cut];
		NSArray *expected = @[first, second, @"first line"], *shown = @[cut, cut, @"first line"];
		Check(named.count == 5 && [named[0].name isEqual:insert] && [[[named valueForKey:@"name"] subarrayWithRange:NSMakeRange(1, 3)] isEqual:expected]
			  && longs.menu.numberOfItems == 7 && [[ShapeItemNames(longs.menu) subarrayWithRange:NSMakeRange(2, 3)] isEqual:shown]
			  && chevron.numberOfItems == 3 && [ShapeItemNames(chevron) isEqual:shown],
			  [NSString stringWithFormat:@"ninth 01: long and many-line shapes are named by their titles: actions %@, menu %@, chevron %@",
			   [named valueForKey:@"name"], [longs.menu.itemArray valueForKey:@"title"], ShapeItemNames(chevron)]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// A name with a place added that is the name of another shape is told apart again in the VoiceOver actions; the
	// menus show the names alone (tenth audit 01).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000F9";
		NSString *format = NSLocalizedString(@"%@, shape %lu", @"");
		NSString *numbered = [NSString stringWithFormat:format, @"x", 1UL];
		[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": @{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000FA", @"x"), Shape(@"u:00000000-0000-0000-0000-0000000000FB", @"x#INS#"),
			Shape(@"u:00000000-0000-0000-0000-0000000000FC", numbered)]}}} forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		NSMatrix *xs = [panel valueForKey:@"custombuttonmatrix"];
		NSArray<NSAccessibilityCustomAction *> *named = [xs cellWithTag:18].accessibilityCustomActions;
		ClickAt(xs, 18, NO, NSEventTypeRightMouseDown);
		[xs.menu.delegate menuNeedsUpdate:xs.menu];
		CurrentFake = nil;
		LastPoppedMenu = nil;
		ClickAt(xs, 18, YES, NSEventTypeLeftMouseUp);
		[panel putcustomized:xs];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		NSArray *expected = @[numbered, [NSString stringWithFormat:format, @"x", 2UL], [NSString stringWithFormat:format, numbered, 3UL]];
		NSArray *shown = @[@"x", @"x", numbered];
		Check(named.count == 5 && [[[named valueForKey:@"name"] subarrayWithRange:NSMakeRange(1, 3)] isEqual:expected]
			  && xs.menu.numberOfItems == 7 && [[ShapeItemNames(xs.menu) subarrayWithRange:NSMakeRange(2, 3)] isEqual:shown]
			  && chevron.numberOfItems == 3 && [ShapeItemNames(chevron) isEqual:shown] && [[NSSet setWithArray:expected] count] == 3,
			  [NSString stringWithFormat:@"tenth 01: x, x#INS# and %@ are named apart: actions %@, menu %@, chevron %@", numbered,
			   [named valueForKey:@"name"], [xs.menu.itemArray valueForKey:@"title"], ShapeItemNames(chevron)]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// Shapes of the same name are told apart in the VoiceOver actions by what they are for, and those with nothing to
	// tell them apart by their places; the menus show the name alone, what each is for below it.
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000E1";
		NSDictionary *(^used)(NSString *, NSString *, NSString *) = ^NSDictionary *(NSString *identifier, NSString *command, NSString *usage) {
			return @{@"ID": identifier, @"Command": command, @"Usage": usage};
		};
		[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": @{@"ID": custom, @"Shapes": @[
			used(@"u:00000000-0000-0000-0000-0000000000E2", @"x", @"one"), used(@"u:00000000-0000-0000-0000-0000000000E3", @"x#INS#", @"two"),
			Shape(@"u:00000000-0000-0000-0000-0000000000E4", @"x#SEL#"), Shape(@"u:00000000-0000-0000-0000-0000000000E5", @"x#PASTE#")]}}} forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		NSMatrix *xs = [panel valueForKey:@"custombuttonmatrix"];
		NSArray<NSAccessibilityCustomAction *> *named = [xs cellWithTag:18].accessibilityCustomActions;
		LastPoppedMenu = nil;
		ClickAt(xs, 18, YES, NSEventTypeLeftMouseUp);
		[panel putcustomized:xs];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		NSString *format = NSLocalizedString(@"%@, shape %lu", @""), *withUsage = NSLocalizedString(@"%@ (%@)", @"");
		NSArray *expected = @[[NSString stringWithFormat:withUsage, @"x", @"one"], [NSString stringWithFormat:withUsage, @"x", @"two"],
							  [NSString stringWithFormat:format, @"x", 3UL], [NSString stringWithFormat:format, @"x", 4UL]];
		NSMutableArray<NSString *> *subtitles = [NSMutableArray array];
		for (NSMenuItem *item in chevron.itemArray)
			[subtitles addObject:item.subtitle ?: @""];
		Check(named.count == 6 && [[[named valueForKey:@"name"] subarrayWithRange:NSMakeRange(1, 4)] isEqual:expected]
			  && [ShapeItemNames(chevron) isEqual:(@[@"x", @"x", @"x", @"x"])] && [subtitles isEqual:(@[@"one", @"two", @"", @""])],
			  [NSString stringWithFormat:@"shapes of one name: told apart by what they are for, else their places, in the actions %@; the name alone in the menu %@ %@",
			   [named valueForKey:@"name"], ShapeItemNames(chevron), subtitles]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// An action is for its button wherever the button goes: moved, the actions made before still work; deleted, they
	// fail (fourth audit 03).
	NSMatrix *customMatrix = [panel valueForKey:@"custombuttonmatrix"];
	NSString *movedP = @"u:00000000-0000-0000-0000-000000000711";
	NSDictionary *movedItem = @{@"ID": movedP, @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-000000000711", @"\\movedP")]};
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": movedItem}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	NSArray<NSAccessibilityCustomAction *> *beforeMoving = [customMatrix cellWithTag:18].accessibilityCustomActions;
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.19": movedItem}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	NSArray<NSAccessibilityCustomAction *> *afterMoving = [customMatrix cellWithTag:19].accessibilityCustomActions;
	[pane showGroup:@"Greek" button:@"Greek.0"];
	[listener.posted removeAllObjects];
	BOOL insertedAfterMove = beforeMoving.firstObject.handler();
	BOOL editedAfterMove = beforeMoving.lastObject.handler();
	Check(beforeMoving.count == afterMoving.count && [[beforeMoving valueForKey:@"name"] isEqual:[afterMoving valueForKey:@"name"]]
		  && insertedAfterMove && [listener.posted isEqual:@[@"\\movedP"]] && editedAfterMove && [pane.buttonIdentifier isEqual:movedP],
		  [NSString stringWithFormat:@"fourth 03: the actions of a button moved still do what they say (insert %d %@, edit %d, %@)",
		   insertedAfterMove, listener.posted, editedAfterMove, pane.buttonIdentifier]);
	NSArray<NSAccessibilityCustomAction *> *ofDeleted = [customMatrix cellWithTag:19].accessibilityCustomActions;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[pane showGroup:@"Greek" button:@"Greek.0"];
	[listener.posted removeAllObjects];
	asked = settings.asked.count;
	Check(ofDeleted.count >= 2 && !ofDeleted.firstObject.handler() && !ofDeleted.lastObject.handler() && listener.posted.count == 0
		  && settings.asked.count == asked && [pane.buttonIdentifier isEqual:@"Greek.0"],
		  @"fourth 03: the actions of a button deleted fail, inserting and asking for nothing");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// Show LaTeX Panel from the settings	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// showWithSourceInFront: with no source window in front only sets the panel to be shown (a Preview's key); a
	// source window in front shows it.
	method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(makeKeyAndOrderFront:)), (IMP)CountBringForward);
	method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(orderFront:)), (IMP)CountBringForward);
	TSLaTeXPanelController *later = [[TSLaTeXPanelController alloc] initWithWindowNibName:@"completionpanel1.2"];
	[later showWithSourceInFront:NO];
	Check(later.toBeShown && !later.isWindowLoaded && BroughtForward == 0, @"Show LaTeX Panel with no source in front: to be shown, the panel not made");
	[later showWithSourceInFront:NO];
	Check(later.toBeShown && !later.isWindowLoaded && BroughtForward == 0, @"pressed again, still only to be shown");
	[panel hideWindow:nil];
	[panel showWithSourceInFront:NO];
	Check(panel.toBeShown && BroughtForward == 0, @"Show LaTeX Panel with a PDF in front and the panel made: to be shown, not brought forward");
	[panel textWindowDidBecomeKey:nil];
	Check(BroughtForward == 1, @"a source window coming to the front then brings the panel forward");
	[panel showWithSourceInFront:YES];
	Check(panel.toBeShown && BroughtForward == 2, @"Show LaTeX Panel with a source in front brings the panel forward");

	// From the pane's Show LaTeX Panel, with TeXShop's windows in their order (04 of the second audit).
	NSObject *document = [NSObject new];
	TSTextEditorWindow *source = MakeStandIn(TSTextEditorWindow.class);
	TSFullSplitWindow *combined = MakeStandIn(TSFullSplitWindow.class);
	TSPreviewWindow *preview = MakeStandIn(TSPreviewWindow.class), *lonePreview = MakeStandIn(TSPreviewWindow.class);
	OwnedWindow *owned = MakeStandIn(OwnedWindow.class);
	StandInWindow *hiddenSource = MakeStandIn(TSTextEditorWindow.class);
	hiddenSource.visibleForCheck = NO;
	preview.document = document;
	owned.document = document;
	Check(![TSLaTeXPanelController isSourceWindowInFrontOf:(@[paneWindow, preview, source])] && ![TSLaTeXPanelController isSourceWindowInFrontOf:(@[paneWindow, lonePreview, source])]
		  && ![TSLaTeXPanelController isSourceWindowInFrontOf:(@[owned, source])] && [TSLaTeXPanelController isSourceWindowInFrontOf:(@[paneWindow, hiddenSource, combined, preview])]
		  && [TSLaTeXPanelController isSourceWindowInFrontOf:(@[paneWindow, source, preview])] && ![TSLaTeXPanelController isSourceWindowInFrontOf:(@[paneWindow])],
		  @"source in front: a Preview (of a document by its nib, or of none) or a window its document owns comes first; the settings and windows not shown are passed over");
	method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(orderedWindows)), (IMP)StandInOrderedWindows);
	settings.panel = panel;
	[panel hideWindow:nil];
	BroughtForward = 0;
	// Show LaTeX Panel of the pane shows the panel whatever window is in front, as Window › LaTeX Panel… does.
	StandInOrder = @[paneWindow, preview, source];
	[pane togglePanel:nil];
	Check(panel.toBeShown && BroughtForward == 1, @"Show LaTeX Panel with the settings, a Preview and then its source: brought forward");
	StandInOrder = @[paneWindow, source, preview];
	[panel hideWindow:nil];
	Check([pane.panelButton.title isEqual:@"Show LaTeX Panel"], [NSString stringWithFormat:@"the panel hidden, the pane's button shows it (%@)", pane.panelButton.title]);
	[pane togglePanel:nil];
	Check(BroughtForward == 2, @"Show LaTeX Panel with the settings, a source and then its Preview: brought forward");
	[panel hideWindow:nil];
	BroughtForward = 0;
	StandInOrder = @[paneWindow];
	[pane togglePanel:nil];
	Check(panel.toBeShown && BroughtForward == 1 && [pane.panelButton.title isEqual:@"Hide LaTeX Panel"], @"Show LaTeX Panel with no document: brought forward, and the button then hides it");
	[pane togglePanel:nil];
	Check(!panel.toBeShown && [pane.panelButton.title isEqual:@"Show LaTeX Panel"], @"Hide LaTeX Panel hides the panel");
	// Audit 1-11: put away by a Preview coming to the front, the panel is not open: the button shows it, and does.
	[pane togglePanel:nil];
	[panel pdfWindowDidBecomeKey:nil];
	NSString *awayTitle = [pane.panelButton.title copy];
	BroughtForward = 0;
	[pane togglePanel:nil];
	Check(panel.toBeShown && [awayTitle isEqual:@"Show LaTeX Panel"] && BroughtForward == 1 && [pane.panelButton.title isEqual:@"Hide LaTeX Panel"],
		  [NSString stringWithFormat:@"the panel put away by a Preview: the button shows it again (%@, %lu)", awayTitle, (unsigned long)BroughtForward]);
	[pane togglePanel:nil];
	// Set to be shown (its key in a Preview); then the one window with the source becomes key.
	[panel hideWindow:nil];
	BroughtForward = 0;
	[panel showWithSourceInFront:NO];
	[panel observeSourceWindow:combined];
	[panel observeSourceWindow:nil];
	[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:preview];
	Check(BroughtForward == 0, @"a Preview becoming key does not bring the panel forward");
	[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:combined];
	Check(BroughtForward == 1, @"the one window with the source becoming key brings the panel set to be shown forward");
	[NSNotificationCenter.defaultCenter removeObserver:panel name:NSWindowDidBecomeKeyNotification object:combined];
	// What a button inserts goes to the source window last in front: the first visible source window or one window
	// with the source, whatever comes before it; none, nothing.
	Check([TSLaTeXPanelController sourceWindowToInsertInOf:(@[paneWindow, preview, source, combined])] == source
		  && [TSLaTeXPanelController sourceWindowToInsertInOf:(@[owned, hiddenSource, combined, source])] == combined
		  && [TSLaTeXPanelController sourceWindowToInsertInOf:(@[paneWindow, preview, lonePreview])] == nil
		  && [TSLaTeXPanelController sourceWindowToInsertInOf:(@[hiddenSource])] == nil,
		  @"the window inserted in: the first visible source window or one window with the source, behind a Preview or the settings too; none without");
	// A button pressed with no source window: nothing inserted; with one behind a Preview, inserted there.
	StandInOrder = @[paneWindow, lonePreview];
	[listener.posted removeAllObjects];
	[greek selectCellWithTag:2];
	[panel putgreek:greek];
	BOOL nothingInserted = listener.posted.count == 0;
	StandInOrder = @[paneWindow, lonePreview, source];
	[panel putgreek:greek];
	Check(nothingInserted && listener.posted.count == 1, [NSString stringWithFormat:@"no source window: a press inserts nothing; a source behind a Preview: inserted (%@)", listener.posted]);
	// A window in front with a test document shown (Settings › LaTeX Panel): a press inserts there, not in the source
	// behind; the panels in front are passed over, and a test document hidden or in a window behind is not used.
	StandInWindow *tryWindow = MakeStandIn(StandInWindow.class);
	TSTestDocumentView *tried = [[TSTestDocumentView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
	[tryWindow.contentView addSubview:tried];
	tried.textView.string = @"";
	StandInPanel *floating = [[StandInPanel alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	[listener.posted removeAllObjects];
	StandInOrder = @[tryWindow, source];
	[panel putgreek:greek];
	NSString *triedText = [tried.textView.string copy];
	BOOL triedFirst = triedText.length > 0 && listener.posted.count == 0;
	tried.hidden = YES;
	[panel putgreek:greek];
	BOOL hiddenPassed = listener.posted.count == 1 && [tried.textView.string isEqual:triedText];
	tried.hidden = NO;
	Check(triedFirst && hiddenPassed && [TSLaTeXPanelController testDocumentToInsertInOf:(@[floating, tryWindow, source])] == tried
		  && [TSLaTeXPanelController testDocumentToInsertInOf:(@[source, tryWindow])] == nil
		  && [TSLaTeXPanelController testDocumentToInsertInOf:(@[hiddenSource, preview, tryWindow])] == nil,
		  [NSString stringWithFormat:@"a test document shown in the window in front takes what a press inserts (%@, %@)", triedText, listener.posted]);
	StandInOrder = nil;
	[NSNotificationCenter.defaultCenter removeObserver:listener];

	// The screen the cells go by (§4.6; fifteenth to seventeenth audits), the panel following its notice as the
	// settings do: a screen 640 points wide on the left, one 1440 wide on the right. The panel's window is told it moved
	// as AppKit tells a window on screen, and is visible as AppKit has it (still as it closes); the panel goes by being
	// shown or hidden as it is told, not by that. The button chosen in the settings, the place scrolled to and what is
	// typed (its focus and selection) are kept throughout; the notice is never posted while the panel is laid out.
	{
		TSLaTeXPanelLayout.visibleFrameForChecks = nil;
		StandInScreen *left = [StandInScreen new], *right = [StandInScreen new];
		left.standInFrame = NSMakeRect(0, 0, 640, 900);
		right.standInFrame = NSMakeRect(640, 0, 1440, 900);
		OriginalScreens = method_setImplementation(class_getClassMethod(TSLaTeXPanelLayout.class, @selector(screens)), (IMP)StandInScreensOf);
		OriginalIsVisible = method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(isVisible)), (IMP)StandInIsVisible);
		OriginalSetFrame = method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(setFrame:display:)), (IMP)MovingSetFrame);
		OriginalSetFrameOrigin = method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(setFrameOrigin:)), (IMP)MovingSetFrameOrigin);
		OriginalLayOut = method_setImplementation(class_getInstanceMethod(TSLaTeXPanelController.class, NSSelectorFromString(@"layOutPagesKeepingTop:")), (IMP)CountingLayOut);
		StandInScreens = @[left, right];
		__block NSUInteger told = 0, toldInLayOut = 0, windowScreenNotices = 0;
		id observer = [NSNotificationCenter.defaultCenter addObserverForName:TSLaTeXPanelReferenceScreenDidChangeNotification object:nil queue:nil
																  usingBlock:^(NSNotification *note) { told++; if (LayOutDepth > 0) toldInLayOut++; }];
		NSWindow *panelWindow = panel.window;
		id screenObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidChangeScreenNotification object:panelWindow queue:nil
																		usingBlock:^(NSNotification *note) { windowScreenNotices++; }];
		NSMatrix *functions = [panel valueForKey:@"functionsbuttonmatrix"], *customs = [panel valueForKey:@"custombuttonmatrix"];
		// The width of a cell of the grid as the panel makes it: Settings draws it magnified.
		CGFloat (^width)(void) = ^CGFloat { return round(NSWidth(pane.grid.cells.firstObject.frame) / MAX(1, pane.grid.magnification)); };
		CGFloat (^panelWidth)(void) = ^CGFloat { return functions.cellSize.width; };
		BOOL (^same)(void) = ^BOOL { return panelWidth() == width() && customs.cellSize.width == width(); };
		CGFloat (^kept)(void) = ^CGFloat { return [defaults floatForKey:@"PanelOriginX"]; };
		NSString *medium = @"\\mediumfunctionname";
		void (^longName)(void) = ^{
			[store modifyButton:@"Functions.0" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) {
				// The title the button shows: a shape TeXShop comes with keeps its title when its command changes.
				NSMutableArray<TSLaTeXPanelShape *> *shapes = [b.shapes mutableCopy];
				for (NSUInteger i = 0; i < shapes.count; i++)
					if ([shapes[i].identifier isEqual:@"Functions.0/sin"])
						shapes[i] = [[shapes[i] shapeWithCommand:medium] shapeWithTitle:medium];
				return [b buttonWithShapes:shapes]; }];
		};
		void (^shortNames)(void) = ^{
			[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
			[store takeInStoredValue];
		};
		NSString *(^state)(void) = ^NSString * {
			return [NSString stringWithFormat:@"panel %.0f, settings %.0f, custom %.0f; window x %.0f wide %.0f, kept x %.0f; told %lu (in layout %lu), deepest %ld",
				panelWidth(), width(), customs.cellSize.width, NSMinX(panelWindow.frame), NSWidth(panelWindow.frame), kept(),
				(unsigned long)told, (unsigned long)toldInLayOut, (long)DeepestLayOut];
		};

		// Hidden, its place kept at x = 700 on the right screen; the long function name set.
		[panel hideWindow:nil];
		PanelVisibleForCheck = NO;
		shortNames();
		[defaults setFloat:700 forKey:@"PanelOriginX"];
		[defaults setFloat:100 forKey:@"PanelOriginY"];
		[panelWindow setFrameOrigin:NSMakePoint(700, 100)];
		NSString *chosen = [store buttonsOfGroup:@"Customized"][1].identifier;
		[pane showGroup:@"Customized" button:chosen];
		longName();
		CGFloat byRight = panelWidth();
		Check(byRight > 96 && byRight < 180 && same() && kept() == 700, [NSString stringWithFormat:@"hidden, its place on the right screen: by the right screen (%@)", state()]);

		// Shown from the menu where it is: inside the right screen, not moved.
		PanelVisibleForCheck = YES;
		[panel showWithSourceInFront:YES];
		Check(width() == byRight && same() && NSMinX(panelWindow.frame) == 700 && kept() == 700, [NSString stringWithFormat:@"shown inside the right screen (%@)", state()]);
		NSScrollView *scroll = pane.grid.enclosingScrollView;
		[scroll.contentView scrollToPoint:NSMakePoint(40, scroll.contentView.bounds.origin.y)];
		[scroll reflectScrolledClipView:scroll.contentView];
		[pane typeCommand:@"\\typedwhilethepanelcloses"];
		NSString *saved = [store buttonWithIdentifier:chosen].displayedShape.command;
		id storedBefore = store.storedValue;
		// The place scrolled to stays where it was, as far as the grid still lets it.
		__block CGFloat place = scroll.contentView.bounds.origin.x;
		BOOL (^paneKept)(void) = ^BOOL {
			CGFloat most = MAX(0, NSWidth(pane.grid.frame) - NSWidth(scroll.contentView.bounds)), was = place;
			place = scroll.contentView.bounds.origin.x;
			return [pane.group isEqual:@"Customized"] && [pane.buttonIdentifier isEqual:chosen] && [pane.grid cellOfButton:chosen].selected
				&& place == MIN(was, most)
				&& [pane.commandText isEqual:@"\\typedwhilethepanelcloses"] && [[store buttonWithIdentifier:chosen].displayedShape.command isEqual:saved]
				&& (store.storedValue == storedBefore || [store.storedValue isEqual:storedBefore]);
		};
		Check(place == 40 && paneKept(), @"the settings scrolled, a button chosen and a command typed");

		// Dragged to x = 620: mostly on the right screen still, its place on the left one. Nothing is told.
		told = 0;
		[panelWindow setFrameOrigin:NSMakePoint(620, 100)];
		Check(told == 0 && width() == byRight && same() && NSMinX(panelWindow.frame) == 620 && kept() == 620 && paneKept(),
			  [NSString stringWithFormat:@"dragged to x = 620, mostly on the right screen: nothing told, its place kept (%@)", state()]);

		// Hidden as a Preview becomes key: by the screen of its place; shown as a source becomes key: by the right one,
		// kept inside it at its new size.
		PanelVisibleForCheck = NO;
		DeepestLayOut = 0;
		[panel pdfWindowDidBecomeKey:nil];
		Check(width() == 96 && same() && told == 1 && toldInLayOut == 0 && DeepestLayOut == 1 && NSMinX(panelWindow.frame) == 620 && kept() == 620 && paneKept(),
			  [NSString stringWithFormat:@"hidden as a Preview becomes key: by the left screen of its place, not moved (%@)", state()]);
		PanelVisibleForCheck = YES;
		DeepestLayOut = 0;
		[panel textWindowDidBecomeKey:nil];
		Check(width() == byRight && same() && told == 2 && toldInLayOut == 0 && DeepestLayOut == 1 && windowScreenNotices == 0
			  && NSMinX(panelWindow.frame) == 640 && kept() == 640 && paneKept(),
			  [NSString stringWithFormat:@"shown as a source becomes key: by the right screen, kept inside it at its new size (%@)", state()]);

		// Seventeenth 01: dragged back to x = 620 and closed, its window still visible as it closes. Hidden from then:
		// by the left screen of its place, the panel and the settings alike, neither kept on the screen nor its place
		// changed, and told once.
		[panelWindow setFrameOrigin:NSMakePoint(620, 100)];
		told = 0;
		DeepestLayOut = 0;
		Check(width() == byRight && kept() == 620, [NSString stringWithFormat:@"dragged back to x = 620 (%@)", state()]);
		[NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:panelWindow];
		Check(width() == 96 && same() && told == 1 && toldInLayOut == 0 && NSMinX(panelWindow.frame) == 620 && kept() == 620 && paneKept(),
			  [NSString stringWithFormat:@"seventeenth 01: closed while still visible: by the left screen of its place, at x = 620, told once (%@)", state()]);
		// Moved while it closes and after: its place is kept, nothing is told.
		[panelWindow setFrameOrigin:NSMakePoint(660, 100)];
		PanelVisibleForCheck = NO;
		[panelWindow setFrameOrigin:NSMakePoint(700, 100)];
		Check(width() == 96 && same() && told == 1 && kept() == 620, [NSString stringWithFormat:@"seventeenth 01: moved as it closes and after, its place kept (%@)", state()]);
		[panelWindow setFrameOrigin:NSMakePoint(620, 100)];
		// Hidden, a Preview becoming key changes nothing.
		[panel pdfWindowDidBecomeKey:nil];
		Check(told == 1 && width() == 96, @"closed, nothing changed: nothing is told");

		// Shown again from the menu at x = 620: by the right screen, kept inside it.
		PanelVisibleForCheck = YES;
		DeepestLayOut = 0;
		[panel showWithSourceInFront:YES];
		Check(width() == byRight && same() && told == 2 && toldInLayOut == 0 && DeepestLayOut == 1 && NSMinX(panelWindow.frame) == 640 && kept() == 640 && paneKept(),
			  [NSString stringWithFormat:@"shown again: by the right screen, kept inside it (%@)", state()]);
		// Moved within the same screen: nothing is told.
		[panelWindow setFrameOrigin:NSMakePoint(700, 100)];
		Check(told == 2 && width() == byRight && kept() == 700, [NSString stringWithFormat:@"moved on the same screen, nothing is told (%@)", state()]);
		// Moved wholly onto the left screen while shown.
		DeepestLayOut = 0;
		[panelWindow setFrameOrigin:NSMakePoint(0, 100)];
		Check(width() == 96 && same() && told == 3 && toldInLayOut == 0 && DeepestLayOut == 1 && NSMinX(panelWindow.frame) == 0 && kept() == 0 && paneKept(),
			  [NSString stringWithFormat:@"moved onto the left screen: by it (%@)", state()]);
		// Hidden as a Preview becomes key, on the screen of its place: nothing is told.
		PanelVisibleForCheck = NO;
		[panel pdfWindowDidBecomeKey:nil];
		Check(told == 3 && width() == 96, [NSString stringWithFormat:@"hidden on the screen of its place: nothing told (%@)", state()]);
		// The screens change while it is hidden: the left one 1100 wide (from x = -460), then 640 again.
		left.standInFrame = NSMakeRect(-460, 0, 1100, 900);
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
		Check(width() == byRight && same() && told == 4 && toldInLayOut == 0 && NSMinX(panelWindow.frame) == 0 && paneKept(),
			  [NSString stringWithFormat:@"the screen of its place made wider while hidden: by it, not moved (%@)", state()]);
		left.standInFrame = NSMakeRect(0, 0, 640, 900);
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
		Check(width() == 96 && same() && told == 5 && toldInLayOut == 0 && paneKept(), [NSString stringWithFormat:@"and narrower again (%@)", state()]);
		[pane commitPendingEdit];

		// Seventeenth 02: shown mostly on the left screen with the short names; the long name set, the window is wider
		// and mostly on the right screen, and AppKit tells it went to another screen before setFrame:display: returns.
		// Asked once the layout is done: by the right screen, the panel and the settings alike, told once.
		CGFloat leftWide = NSWidth(panelWindow.frame);
		shortNames();
		CGFloat shortWide = NSWidth(panelWindow.frame), shortCell = width();
		CGFloat x = round(640 - (shortWide + leftWide) / 4);
		// Shown where it is, then moved there by its user.
		PanelVisibleForCheck = YES;
		[panel textWindowDidBecomeKey:nil];
		[panelWindow setFrameOrigin:NSMakePoint(x, 100)];
		Check(kept() == x && shortWide < leftWide && width() == shortCell && same() && NSMinX(panelWindow.frame) == x && NSWidth(panelWindow.frame) == shortWide,
			  [NSString stringWithFormat:@"seventeenth 02: shown at x = %.0f with the short names, mostly on the left screen (%@)", x, state()]);
		told = 0;
		toldInLayOut = 0;
		DeepestLayOut = 0;
		windowScreenNotices = 0;
		DuringSetFrame = ^{ [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeScreenNotification object:panelWindow]; };
		longName();
		Check(DuringSetFrame == nil && windowScreenNotices == 1 && width() == byRight && same() && told == 1 && toldInLayOut == 0 && DeepestLayOut == 1
			  && NSMinX(panelWindow.frame) == 640 && kept() == 640,
			  [NSString stringWithFormat:@"seventeenth 02: the long name set, told of another screen inside the layout: by the right screen after it (%@)", state()]);
		DuringSetFrame = nil;

		// Eighteenth 02: TeXShop inactive, AppKit hides the panel, which stays open. Covered by other windows only, it is
		// still shown; hidden as TeXShop becomes inactive: by the left screen of its place, the screens changing then
		// neither moving it nor changing its place, nor a move of its window; active again: by the right screen, kept
		// inside it.
		[panelWindow setFrameOrigin:NSMakePoint(620, 100)];
		told = 0;
		[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:panelWindow];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && same() && told == 0 && NSMinX(panelWindow.frame) == 620 && kept() == 620,
			  [NSString stringWithFormat:@"eighteenth 02: covered by other windows at x = 620: still shown, by the right screen (%@)", state()]);
		PanelVisibleForCheck = NO;
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp];
		[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:panelWindow];
		Check(!TSLaTeXPanelLayout.panelShown && panel.toBeShown && width() == 96 && same() && told == 1 && toldInLayOut == 0
			  && NSMinX(panelWindow.frame) == 620 && kept() == 620,
			  [NSString stringWithFormat:@"eighteenth 02: hidden as TeXShop becomes inactive: by the left screen of its place, still open (%@)", state()]);
		right.standInFrame = NSMakeRect(640, 0, 1320, 900);
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
		Check(!TSLaTeXPanelLayout.panelShown && width() == 96 && same() && NSMinX(panelWindow.frame) == 620 && kept() == 620,
			  [NSString stringWithFormat:@"eighteenth 02: the right screen narrower while inactive: not moved, its place kept (%@)", state()]);
		[panelWindow setFrameOrigin:NSMakePoint(660, 100)];
		Check(kept() == 620 && width() == 96, [NSString stringWithFormat:@"eighteenth 02: its window moved while inactive: its place kept (%@)", state()]);
		// Active again inside the right screen, its window not moved: by the right screen all the same.
		PanelVisibleForCheck = YES;
		told = 0;
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && same() && told == 1 && NSMinX(panelWindow.frame) == 660,
			  [NSString stringWithFormat:@"eighteenth 02: active again inside the right screen: by it, not moved (%@)", state()]);
		// Inactive again at x = 620, and active again there.
		[panelWindow setFrameOrigin:NSMakePoint(620, 100)];
		PanelVisibleForCheck = NO;
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp];
		Check(!TSLaTeXPanelLayout.panelShown && width() == 96 && kept() == 620, [NSString stringWithFormat:@"eighteenth 02: inactive again at x = 620 (%@)", state()]);
		PanelVisibleForCheck = YES;
		told = 0;
		DeepestLayOut = 0;
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && same() && told == 1 && toldInLayOut == 0 && DeepestLayOut == 1
			  && NSMinX(panelWindow.frame) == 640 && kept() == 640,
			  [NSString stringWithFormat:@"eighteenth 02: active again: by the right screen, kept inside it (%@)", state()]);

		// Nineteenth 01: TeXShop active, the panel left on another Space as it becomes active. Out of sight: by the left
		// screen of its place, still open, the screens changing then neither moving it nor changing its place, nor a
		// move of its window; on the active Space again: by the screen it is on, kept inside it.
		NSNotificationCenter *spaces = NSWorkspace.sharedWorkspace.notificationCenter;
		[panelWindow setFrameOrigin:NSMakePoint(620, 100)];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && kept() == 620, [NSString stringWithFormat:@"nineteenth 01: shown at x = 620 (%@)", state()]);
		told = 0;
		PanelOnActiveSpaceForCheck = NO;
		[spaces postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:NSWorkspace.sharedWorkspace];
		[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:panelWindow];
		Check(!TSLaTeXPanelLayout.panelShown && panel.toBeShown && width() == 96 && same() && told == 1 && toldInLayOut == 0
			  && NSMinX(panelWindow.frame) == 620 && kept() == 620,
			  [NSString stringWithFormat:@"nineteenth 01: left on another Space: by the left screen of its place, still open (%@)", state()]);
		right.standInFrame = NSMakeRect(640, 0, 1280, 900);
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
		Check(!TSLaTeXPanelLayout.panelShown && width() == 96 && same() && NSMinX(panelWindow.frame) == 620 && kept() == 620,
			  [NSString stringWithFormat:@"nineteenth 01: the right screen narrower meanwhile: not moved, its place kept (%@)", state()]);
		[panelWindow setFrameOrigin:NSMakePoint(660, 100)];
		Check(kept() == 620 && width() == 96, [NSString stringWithFormat:@"nineteenth 01: its window moved meanwhile: its place kept (%@)", state()]);
		PanelOnActiveSpaceForCheck = YES;
		told = 0;
		[spaces postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:NSWorkspace.sharedWorkspace];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && same() && told == 1 && NSMinX(panelWindow.frame) == 660,
			  [NSString stringWithFormat:@"nineteenth 01: on the active Space again inside the right screen: by it, not moved (%@)", state()]);
		[panelWindow setFrameOrigin:NSMakePoint(620, 100)];
		PanelOnActiveSpaceForCheck = NO;
		[spaces postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:NSWorkspace.sharedWorkspace];
		Check(!TSLaTeXPanelLayout.panelShown && width() == 96 && kept() == 620, [NSString stringWithFormat:@"nineteenth 01: on another Space again at x = 620 (%@)", state()]);
		PanelOnActiveSpaceForCheck = YES;
		told = 0;
		DeepestLayOut = 0;
		[spaces postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:NSWorkspace.sharedWorkspace];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && same() && told == 1 && toldInLayOut == 0 && DeepestLayOut == 1
			  && NSMinX(panelWindow.frame) == 640 && kept() == 640,
			  [NSString stringWithFormat:@"nineteenth 01: on the active Space again at x = 620: by the right screen, kept inside it (%@)", state()]);
		// Covered by other windows only: still shown.
		[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:panelWindow];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && NSMinX(panelWindow.frame) == 640,
			  [NSString stringWithFormat:@"nineteenth 01: covered by other windows on the active Space: still shown (%@)", state()]);

		// Twentieth 01: shown at x = 1000 inside the right screen, hidden as a Preview becomes key; the right screen
		// made narrower meanwhile, the panel no longer fits it. Shown again as a source becomes key, by the same screen
		// at the same size and nothing more told: kept inside it then, x = 948 (1920 less its width 972: the cells of
		// Functions 152, \\mediumfunctionname and 16 points, no chevron on its button, §4.6). Moved partly off it while
		// shown, hidden and shown again with nothing changed: left there.
		right.standInFrame = NSMakeRect(640, 0, 1440, 900);
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
		[panelWindow setFrameOrigin:NSMakePoint(1000, 100)];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && NSWidth(panelWindow.frame) == 972 && kept() == 1000,
			  [NSString stringWithFormat:@"twentieth 01: shown at x = 1000 inside the right screen (%@)", state()]);
		told = 0;
		PanelVisibleForCheck = NO;
		[panel pdfWindowDidBecomeKey:nil];
		Check(!TSLaTeXPanelLayout.panelShown && told == 0 && width() == byRight && NSMinX(panelWindow.frame) == 1000 && kept() == 1000,
			  [NSString stringWithFormat:@"twentieth 01: hidden as a Preview becomes key: by the right screen of its place still (%@)", state()]);
		right.standInFrame = NSMakeRect(640, 0, 1280, 900);
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
		NSUInteger toldNarrower = told;
		Check(toldNarrower == 1 && width() == byRight && same() && NSMinX(panelWindow.frame) == 1000 && kept() == 1000,
			  [NSString stringWithFormat:@"twentieth 01: the right screen narrower while hidden: not moved, its place kept (%@)", state()]);
		PanelVisibleForCheck = YES;
		DeepestLayOut = 0;
		[panel textWindowDidBecomeKey:nil];
		Check(TSLaTeXPanelLayout.panelShown && told == toldNarrower && width() == byRight && same() && NSMinX(panelWindow.frame) == 948 && kept() == 948,
			  [NSString stringWithFormat:@"twentieth 01: shown again as a source becomes key, nothing more told: kept inside the right screen (%@)", state()]);
		[panelWindow setFrameOrigin:NSMakePoint(1100, 100)];
		PanelVisibleForCheck = NO;
		[panel pdfWindowDidBecomeKey:nil];
		PanelVisibleForCheck = YES;
		[panel textWindowDidBecomeKey:nil];
		Check(TSLaTeXPanelLayout.panelShown && told == toldNarrower && NSMinX(panelWindow.frame) == 1100 && kept() == 1100,
			  [NSString stringWithFormat:@"twentieth 01: moved partly off the screen while shown, hidden and shown again: left there (%@)", state()]);
		// Twenty-first 01: hidden there, partly off the screen, the title of a button of the user's changed: laid out again at
		// the same size, nothing told. Shown again: left at x = 1100, as it did not fit as it was hidden.
		PanelVisibleForCheck = NO;
		[panel pdfWindowDidBecomeKey:nil];
		NSString *customOne = @"u:00000000-0000-0000-0000-000000000731";
		[store placeButton:[[TSLaTeXPanelButton alloc] initWithIdentifier:customOne group:TSLaTeXPanelGroupCustomized
			shapes:@[[[[TSLaTeXPanelShape alloc] initWithIdentifier:@"u:00000000-0000-0000-0001-000000000731" command:@"\\mine" defaultCommand:nil pictureName:nil] shapeWithTitle:@"Mine"]]
			chosenShapeIdentifier:nil] atTag:18 inGroup:TSLaTeXPanelGroupCustomized];
		NSInteger laidOut = (NSInteger)LayOutCount;
		[store modifyButton:customOne using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) { return Named(b, @"Audit"); }];
		Check(!TSLaTeXPanelLayout.panelShown && (NSInteger)LayOutCount == laidOut + 1 && told == toldNarrower && NSMinX(panelWindow.frame) == 1100 && kept() == 1100,
			  [NSString stringWithFormat:@"twenty-first 01: hidden partly off the screen, a custom title changed: laid out again, not moved (laid out %ld, %@)", (long)((NSInteger)LayOutCount - laidOut), state()]);
		PanelVisibleForCheck = YES;
		[panel textWindowDidBecomeKey:nil];
		Check(TSLaTeXPanelLayout.panelShown && told == toldNarrower && NSMinX(panelWindow.frame) == 1100 && kept() == 1100,
			  [NSString stringWithFormat:@"twenty-first 01: shown again: left at x = 1100, as it did not fit as it was hidden (%@)", state()]);
		shortNames();
		longName();
		[panelWindow setFrameOrigin:NSMakePoint(948, 100)];
		right.standInFrame = NSMakeRect(640, 0, 1440, 900);
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];

		// Twenty-second 01: hidden and shown again at x = 948 inside the right screen (it fitted as it was hidden), then
		// moved to x = 300 across both screens, mostly on the right one, its place on the left one. Hidden as a Preview
		// becomes key: laid out by the left screen as it hides, not fitting it. Shown again by the screen it is now
		// mostly on, the left one, nothing told: left at x = 300.
		PanelVisibleForCheck = NO;
		[panel pdfWindowDidBecomeKey:nil];
		PanelVisibleForCheck = YES;
		[panel textWindowDidBecomeKey:nil];
		[panelWindow setFrameOrigin:NSMakePoint(300, 100)];
		Check(TSLaTeXPanelLayout.panelShown && width() == byRight && NSMinX(panelWindow.frame) == 300 && kept() == 300,
			  [NSString stringWithFormat:@"twenty-second 01: shown at x = 300 across both screens, mostly on the right one (%@)", state()]);
		PanelVisibleForCheck = NO;
		[panel pdfWindowDidBecomeKey:nil];
		Check(!TSLaTeXPanelLayout.panelShown && width() == 96 && same() && NSMinX(panelWindow.frame) == 300 && kept() == 300,
			  [NSString stringWithFormat:@"twenty-second 01: hidden: by the left screen of its place, not moved (%@)", state()]);
		told = 0;
		PanelVisibleForCheck = YES;
		[panel textWindowDidBecomeKey:nil];
		Check(TSLaTeXPanelLayout.panelShown && told == 0 && width() == 96 && NSMinX(panelWindow.frame) == 300 && kept() == 300,
			  [NSString stringWithFormat:@"twenty-second 01: shown again, mostly on the left screen, nothing told: left at x = 300 (%@)", state()]);
		[panelWindow setFrameOrigin:NSMakePoint(948, 100)];

		// Twenty-third 01: shown at y = 100 inside the right screen, hidden as a Preview becomes key; the bottom of the
		// visible part of the right screen raised from y = 0 to 160 meanwhile, its frame as it was (the Dock shown):
		// hidden, neither its window nor its place moves. Shown again as a source becomes key, nothing more told: kept
		// inside the visible part, at y = 160, its window and its place alike.
		{
			CGFloat (^keptY)(void) = ^CGFloat { return [defaults floatForKey:@"PanelOriginY"]; };
			PanelVisibleForCheck = NO;
			[panel pdfWindowDidBecomeKey:nil];
			PanelVisibleForCheck = YES;
			[panel textWindowDidBecomeKey:nil];
			CGFloat height = NSHeight(panelWindow.frame);
			Check(TSLaTeXPanelLayout.panelShown && NSMinX(panelWindow.frame) == 948 && NSMinY(panelWindow.frame) == 100 && kept() == 948 && keptY() == 100
				  && height <= 740,
				  [NSString stringWithFormat:@"twenty-third 01: shown at y = 100 inside the right screen (y %.0f, kept y %.0f, high %.0f; %@)",
				   NSMinY(panelWindow.frame), keptY(), height, state()]);
			PanelVisibleForCheck = NO;
			[panel pdfWindowDidBecomeKey:nil];
			right.standInVisibleFrame = NSMakeRect(640, 160, 1440, 740);
			[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
			NSUInteger toldRaised = told;
			Check(!TSLaTeXPanelLayout.panelShown && NSHeight(panelWindow.frame) == height && NSEqualPoints(panelWindow.frame.origin, NSMakePoint(948, 100))
				  && kept() == 948 && keptY() == 100,
				  [NSString stringWithFormat:@"twenty-third 01: the bottom of the visible part raised while hidden: not moved, its place kept (y %.0f, kept y %.0f; %@)",
				   NSMinY(panelWindow.frame), keptY(), state()]);
			PanelVisibleForCheck = YES;
			[panel textWindowDidBecomeKey:nil];
			Check(TSLaTeXPanelLayout.panelShown && told == toldRaised && NSEqualPoints(panelWindow.frame.origin, NSMakePoint(948, 160)) && kept() == 948 && keptY() == 160,
				  [NSString stringWithFormat:@"twenty-third 01: shown again, nothing more told: kept inside the visible part at y = 160 (y %.0f, kept y %.0f; %@)",
				   NSMinY(panelWindow.frame), keptY(), state()]);
			right.standInFrame = NSMakeRect(640, 0, 1440, 900);
			[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
			[panelWindow setFrameOrigin:NSMakePoint(948, 100)];
		}

		// Twenty-second: sequences of what may happen to the panel, from the panel shown at x = 1100 on the right screen
		// of 1440 (it fits, not on one of 1280) after one of four beginnings: shown again after it was hidden there;
		// hidden there; hidden partly off the screen; moved across both screens after it was hidden and shown again.
		// After each beginning every sequence of one and two, and after none some of three to five drawn from a fixed
		// seed. A move while hidden is AppKit's; the visible part of the right screen may change alone (its bottom
		// raised). Fitting goes by the visible part of a screen, and its change is a change of the screen. After each event:
		// (a) hidden, neither its window (but as AppKit moves it; laid out to another height, its top) nor its place moves; (b) shown again with no layout,
		// its window moves only if it fitted as it was hidden and does not now, and then inside its screen; laid out, it
		// is inside its screen;
		// (c) the cells go by the screen it overlaps most while shown, by the screen of its place while hidden;
		// (d) the panel, its custom buttons and the settings have the same cells; (e) the change of that screen is told
		// once, and nothing when it does not change, never inside a layout; shown, its place is where its window is.
		// The first sequence that fails is told, the shortest as they go by length.
		{
			NSArray<NSString *> *names = @[@"menu", @"source key", @"Preview key", @"close", @"TeXShop inactive", @"TeXShop active",
				@"other Space", @"this Space", @"move inside left", @"move inside right", @"move across", @"move partly off",
				@"right 1280", @"right 1600", @"right 1440", @"custom title", @"right visible from 160"];
			const NSInteger eventCount = (NSInteger)names.count;
			__block BOOL mOpen = YES, mActive = YES, mSpace = YES, mToBeShown = YES, fitAtHide = NO, strayed = NO;
			__block NSInteger titleTurn = 0;
			NSScreen *(^expectedScreen)(BOOL) = ^NSScreen *(BOOL shownNow) {
				if (shownNow) {
					NSScreen *best = nil;
					CGFloat area = 0;
					for (NSScreen *screen in StandInScreens) {
						NSRect common = NSIntersectionRect(screen.frame, panelWindow.frame);
						if (NSWidth(common) * NSHeight(common) > area) {
							area = NSWidth(common) * NSHeight(common);
							best = screen;
						}
					}
					if (best != nil)
						return best;
				}
				NSPoint place = NSMakePoint(kept(), [defaults floatForKey:@"PanelOriginY"]);
				for (NSScreen *screen in StandInScreens)
					if (NSPointInRect(place, screen.frame))
						return screen;
				return nil;
			};
			BOOL (^fits)(NSRect, NSScreen *) = ^BOOL(NSRect frame, NSScreen *screen) {
				return screen != nil && NSContainsRect(screen.visibleFrame, frame);
			};
			NSString *customId = [store buttonsOfGroup:TSLaTeXPanelGroupCustomized].firstObject.identifier;
			__block NSScreen *lastScreen = nil;
			__block NSRect lastScreenFrame = NSZeroRect, lastScreenVisible = NSZeroRect;
			void (^reset)(void) = ^{
				mActive = YES; mSpace = YES; mOpen = YES; mToBeShown = YES; strayed = NO;
				PanelOnActiveSpaceForCheck = YES;
				PanelVisibleForCheck = YES;
				[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
				[NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:NSWorkspace.sharedWorkspace];
				right.standInFrame = NSMakeRect(640, 0, 1440, 900);
				[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
				if (titleTurn != 0) {
					shortNames();
					longName();
					titleTurn = 0;
				}
				[panel showWithSourceInFront:YES];
				// Moved there by its user, its place kept, wherever it was.
				[panelWindow setFrameOrigin:NSMakePoint(1101, 100)];
				[panelWindow setFrameOrigin:NSMakePoint(1100, 100)];
				lastScreen = expectedScreen(YES);
				lastScreenFrame = lastScreen.frame;
				lastScreenVisible = lastScreen.visibleFrame;
			};
			// Applies an event; NO with what went wrong when a check fails.
			NSString *(^step)(NSInteger) = ^NSString *(NSInteger event) {
				BOOL shownBefore = mOpen && mActive && mSpace;
				NSPoint before = panelWindow.frame.origin;
				NSRect frameBefore = panelWindow.frame;
				CGFloat keptXBefore = kept(), keptYBefore = [defaults floatForKey:@"PanelOriginY"];
				NSUInteger laidOutBefore = LayOutCount;
				told = 0;
				toldInLayOut = 0;
				CGFloat target = -1;
				switch (event) {
					case 0: mOpen = YES; mToBeShown = YES; break;
					case 1: if (mToBeShown) mOpen = YES; break;
					case 2: if (mToBeShown) mOpen = NO; break;
					case 3: mOpen = NO; mToBeShown = NO; break;
					case 4: mActive = NO; break;
					case 5: mActive = YES; break;
					case 6: mSpace = NO; break;
					case 7: mSpace = YES; break;
				}
				PanelVisibleForCheck = mOpen && mActive;
				PanelOnActiveSpaceForCheck = mSpace;
				switch (event) {
					case 0: [panel showWithSourceInFront:YES]; break;
					case 1: [panel textWindowDidBecomeKey:nil]; break;
					case 2: [panel pdfWindowDidBecomeKey:nil]; break;
					case 3: [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:panelWindow]; break;
					case 4: [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp]; break;
					case 5: [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp]; break;
					case 6: case 7:
						[NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:NSWorkspace.sharedWorkspace];
						break;
					case 8: case 9: case 10: case 11:
						// Shown, by its user; hidden, by AppKit.
						target = ((const CGFloat[]){0, 1100, 300, 1500})[event - 8];
						[panelWindow setFrameOrigin:NSMakePoint(target, 100)];
						break;
					case 12: case 13: case 14:
						right.standInFrame = NSMakeRect(640, 0, ((const CGFloat[]){1280, 1600, 1440})[event - 12], 900);
						[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
						break;
					case 16:
						// The visible part of the right screen only: its bottom raised, as the Dock is shown.
						right.standInVisibleFrame = NSMakeRect(640, 160, NSWidth(right.standInFrame), 740);
						[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:nil];
						break;
					case 15:
						titleTurn++;
						[store modifyButton:customId using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) {
							return Named(b, titleTurn % 2 ? @"Audit" : @"Audit 2"); }];
						break;
				}
				BOOL shownAfter = mOpen && mActive && mSpace;
				BOOL laidOut = LayOutCount != laidOutBefore;
				NSRect frame = panelWindow.frame;
				NSScreen *screen = expectedScreen(shownAfter);
				if (mToBeShown != panel.toBeShown)
					return @"to be shown as the panel has it";
				if (TSLaTeXPanelLayout.panelShown != shownAfter)
					return [NSString stringWithFormat:@"shown %d, expected %d", TSLaTeXPanelLayout.panelShown, shownAfter];
				// Hidden: at the same height its window stays where it was (or where AppKit moved it); laid out to another
				// height, its top stays.
				NSPoint expectedOrigin = target >= 0 ? NSMakePoint(target, 100) : before;
				BOOL windowKept = NSHeight(frame) == NSHeight(frameBefore) ? NSEqualPoints(frame.origin, expectedOrigin)
					: NSMinX(frame) == expectedOrigin.x && NSMaxY(frame) == expectedOrigin.y + NSHeight(frameBefore);
				if (!shownAfter && (!windowKept || kept() != keptXBefore || [defaults floatForKey:@"PanelOriginY"] != keptYBefore))
					return @"(a) hidden, its window or its place moved";
				if (!shownAfter && target >= 0)
					strayed = YES;
				if (shownAfter && target >= 0)
					strayed = NO;
				if (shownAfter && !strayed && (kept() != NSMinX(frame) || [defaults floatForKey:@"PanelOriginY"] != NSMinY(frame)))
					return @"shown, its place is not where its window is";
				if (shownAfter && !shownBefore) {
					if (!laidOut) {
						BOOL expectMove = fitAtHide && !fits(frameBefore, screen);
						BOOL moved = !NSEqualPoints(frame.origin, before);
						if (moved != expectMove || (expectMove && !fits(frame, screen)))
							return [NSString stringWithFormat:@"(b) shown again: moved %d, expected %d (fitted as hidden %d)", moved, expectMove, fitAtHide];
					} else if (!fits(frame, screen))
						return @"(b) shown again and laid out: not inside its screen";
				} else if (shownAfter) {
					if (laidOut && !fits(frame, screen))
						return @"shown and laid out: not inside its screen";
					if (!laidOut && target >= 0 && NSMinX(frame) != target)
						return @"shown and moved: not where it was moved";
					if (!laidOut && target < 0 && !NSEqualPoints(frame.origin, before))
						return @"shown, nothing laid out: moved";
				}
				if (shownBefore && !shownAfter)
					fitAtHide = fits(frame, screen);
				if (screen == nil || width() != (screen == left ? 96 : byRight))
					return [NSString stringWithFormat:@"(c) cells %.0f by the %@ screen", width(), screen == left ? @"left" : screen == right ? @"right" : @"no"];
				if (!same())
					return @"(d) the panel, its custom buttons and the settings differ";
				BOOL changed = screen != lastScreen || !NSEqualRects(screen.frame, lastScreenFrame) || !NSEqualRects(screen.visibleFrame, lastScreenVisible);
				if (told != (changed ? 1u : 0u) || toldInLayOut != 0)
					return [NSString stringWithFormat:@"(e) told %lu (in layout %lu), the screen changed %d", (unsigned long)told, (unsigned long)toldInLayOut, changed];
				lastScreen = screen;
				lastScreenFrame = screen.frame;
				lastScreenVisible = screen.visibleFrame;
				return nil;
			};
			__block NSUInteger sequences = 0;
			__block NSString *failure = nil;
			BOOL (^run)(NSArray<NSNumber *> *) = ^BOOL(NSArray<NSNumber *> *events) {
				// The events of `events` are all checked; the beginning is among them. What each event leaves to be
				// released is released after it, as an event loop would.
				@autoreleasepool { reset(); }
				sequences++;
				for (NSUInteger i = 0; i < events.count; i++) {
					NSString *wrong = nil;
					@autoreleasepool { wrong = step(events[i].integerValue); }
					if (wrong != nil) {
						NSMutableArray *told = [NSMutableArray array];
						for (NSNumber *e in events)
							[told addObject:names[e.integerValue]];
						failure = [NSString stringWithFormat:@"%@; after step %lu (%@): %@ (%@)", [told componentsJoinedByString:@", "],
							(unsigned long)i + 1, names[events[i].integerValue], wrong, state()];
						return NO;
					}
				}
				return YES;
			};
			BOOL good = YES;
			NSArray<NSArray<NSNumber *> *> *beginnings = @[@[], @[@2, @1], @[@2, @1, @2], @[@11, @2], @[@2, @1, @10]];
			for (NSArray<NSNumber *> *beginning in beginnings) {
				for (NSInteger a = 0; a < eventCount && good; a++)
					good = run([beginning arrayByAddingObject:@(a)]);
				for (NSInteger a = 0; a < eventCount && good; a++)
					for (NSInteger b = 0; b < eventCount && good; b++)
						good = run([beginning arrayByAddingObjectsFromArray:@[@(a), @(b)]]);
			}
			uint64_t seed = 22;
			for (NSInteger length = 3; length <= 5 && good; length++)
				for (NSInteger n = 0; n < 80 && good; n++) {
					NSMutableArray<NSNumber *> *events = [NSMutableArray array];
					for (NSInteger i = 0; i < length; i++) {
						seed = seed * 6364136223846793005ULL + 1442695040888963407ULL;
						[events addObject:@((NSInteger)((seed >> 33) % (uint64_t)eventCount))];
					}
					good = run(events);
				}
			Check(good, good ? [NSString stringWithFormat:@"twenty-second: %lu sequences of events keep (a) to (e)", (unsigned long)sequences]
				  : [NSString stringWithFormat:@"twenty-second: a sequence of events breaks (a) to (e): %@", failure]);
			if (good)
				printf("%lu sequences of events checked\n", (unsigned long)sequences);
			reset();
			if (titleTurn != 0) {
				shortNames();
				longName();
			}
			[panelWindow setFrameOrigin:NSMakePoint(948, 100)];
		}

		// Eighteenth 01: a panel whose nib is not loaded yet, shown from the menu or as a source window becomes key with
		// it set to be shown, its place at x = 620. Shown once its nib is loaded: by the right screen, kept inside it,
		// the panel and the settings alike. The panel made first is hidden and no longer listens.
		[panel pdfWindowDidBecomeKey:nil];
		[NSNotificationCenter.defaultCenter removeObserver:panel];
		[spaces removeObserver:panel];
		NSString *nibPath = [[nib lastPathComponent] hasPrefix:@"keyedobjects"] ? [nib stringByDeletingLastPathComponent] : nib;
		for (NSInteger way = 0; way < 2; way++) {
			// Hidden at x = 620: by the left screen first.
			PanelVisibleForCheck = NO;
			[defaults setFloat:620 forKey:@"PanelOriginX"];
			[defaults setFloat:100 forKey:@"PanelOriginY"];
			[TSLaTeXPanelLayout checkReferenceScreenWithKeptOrigin:NSMakePoint(620, 100)];
			TSLaTeXPanelController *fresh = [TSLaTeXPanelController alloc];
			fresh = [fresh initWithWindowNibPath:nibPath owner:fresh];
			// TeXShop makes one panel; a second one here would be cascaded from the window of the first.
			fresh.shouldCascadeWindows = NO;
			NSString *wayName = way == 0 ? @"from the menu" : @"as a source window becomes key";
			Check(!fresh.isWindowLoaded && width() == 96, [NSString stringWithFormat:@"eighteenth 01 %@: not made yet, the settings by the left screen (%@)", wayName, state()]);
			BroughtForward = 0;
			told = 0;
			PanelVisibleForCheck = YES;
			LayOutShown = [NSMutableArray array];
			if (way == 0)
				[fresh showWindow:nil];
			else {
				[fresh showWithSourceInFront:NO];
				Check(!fresh.isWindowLoaded, @"eighteenth 01: set to be shown, not made");
				[fresh textWindowDidBecomeKey:nil];
			}
			Check(LayOutShown.count > 0 && [LayOutShown.firstObject boolValue], [NSString stringWithFormat:@"eighteenth 01 %@: laid out from the first, as its nib is loaded, as shown (%@)", wayName, LayOutShown]);
			LayOutShown = nil;
			NSMatrix *freshFunctions = [fresh valueForKey:@"functionsbuttonmatrix"], *freshCustoms = [fresh valueForKey:@"custombuttonmatrix"];
			NSWindow *freshWindow = fresh.window;
			Check(fresh.isWindowLoaded && TSLaTeXPanelLayout.panelWindow == freshWindow && TSLaTeXPanelLayout.panelShown && BroughtForward == 1
				  && freshFunctions.cellSize.width == byRight && freshCustoms.cellSize.width == byRight && width() == byRight && told == 1
				  && NSMinX(freshWindow.frame) == 640 && kept() == 640,
				  [NSString stringWithFormat:@"eighteenth 01 %@: made and shown: by the right screen, kept inside it (shown %d, brought %lu, panel %.0f, custom %.0f, settings %.0f, x %.0f, kept %.0f, told %lu)",
				   wayName, TSLaTeXPanelLayout.panelShown, (unsigned long)BroughtForward, freshFunctions.cellSize.width, freshCustoms.cellSize.width, width(),
				   NSMinX(freshWindow.frame), kept(), (unsigned long)told]);
			// TeXShop inactive and active again, followed from the panel's making.
			PanelVisibleForCheck = NO;
			[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp];
			BOOL hiddenInactive = !TSLaTeXPanelLayout.panelShown;
			PanelVisibleForCheck = YES;
			[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
			Check(hiddenInactive && TSLaTeXPanelLayout.panelShown, [NSString stringWithFormat:@"eighteenth 01 %@: TeXShop inactive and active again is followed", wayName]);
			PanelOnActiveSpaceForCheck = NO;
			[spaces postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:NSWorkspace.sharedWorkspace];
			BOOL hiddenOnSpace = !TSLaTeXPanelLayout.panelShown;
			PanelOnActiveSpaceForCheck = YES;
			[spaces postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:NSWorkspace.sharedWorkspace];
			Check(hiddenOnSpace && TSLaTeXPanelLayout.panelShown, [NSString stringWithFormat:@"nineteenth 01 %@: another Space and back is followed from the panel's making", wayName]);
			[fresh pdfWindowDidBecomeKey:nil];
			[NSNotificationCenter.defaultCenter removeObserver:fresh];
			[spaces removeObserver:fresh];
			PanelVisibleForCheck = NO;
		}

		method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(setFrame:display:)), OriginalSetFrame);
		method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(setFrameOrigin:)), OriginalSetFrameOrigin);
		method_setImplementation(class_getInstanceMethod(TSLaTeXPanelController.class, NSSelectorFromString(@"layOutPagesKeepingTop:")), OriginalLayOut);
		[NSNotificationCenter.defaultCenter removeObserver:screenObserver];
		[NSNotificationCenter.defaultCenter removeObserver:observer];
		[pane commitPendingEdit];
		StandInScreens = nil;
		method_setImplementation(class_getClassMethod(TSLaTeXPanelLayout.class, @selector(screens)), OriginalScreens);
		method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(isVisible)), OriginalIsVisible);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}
	[paneWindow close];
}

// The write of a button that fails (a stand-in for the store's own write): nothing is written.
static BOOL FailWrites;
static IMP OriginalModify;
static id FailingModify(id store, SEL selector, NSString *identifier, NSInteger origin, id change)
{
	if (FailWrites)
		return nil;
	return ((id (*)(id, SEL, NSString *, NSInteger, id))OriginalModify)(store, selector, identifier, origin, change);
}

// The undo manager of a text view in no window, as a document gives its own.
@interface UndoGiver : NSObject <NSTextViewDelegate>
@property (strong) NSUndoManager *undo;
@end
@implementation UndoGiver
- (NSUndoManager *)undoManagerForTextView:(NSTextView *)view { return self.undo; }
@end

// The marks as Edit › Marks › Next Mark finds them (TSDocument doNextBullet:): the first • after the selection, with
// the comment •‹…› that follows it when there is one.
static NSRange NextMark(NSTextView *view)
{
	NSString *text = view.string;
	NSUInteger from = NSMaxRange(view.selectedRange);
	NSRange mark = [text rangeOfString:@"•" options:NSLiteralSearch range:NSMakeRange(from, text.length - from)];
	if (mark.location == NSNotFound)
		return mark;
	if ([[text substringFromIndex:mark.location] hasPrefix:@"•‹"]) {
		NSRange end = [text rangeOfString:@"›" options:NSLiteralSearch range:NSMakeRange(mark.location, text.length - mark.location)];
		if (end.location != NSNotFound)
			mark.length = NSMaxRange(end) - mark.location;
	}
	view.selectedRange = mark;
	return mark;
}

// What the panel inserts and keeps (§3.2, the table of what is inserted and kept; §3.4; §3.6; requirements 1-17,
// 1-19): every way of inserting tells whether it was; a shape is kept as chosen only once inserted, not with no source,
// a source that refuses it, settings that cannot be written, nor undone by Undo; the gear opens the group of the last
// button inserted. The marks: where the selection and the insertion point go, and the order Next Mark takes them in.
// The name and what it is for, told apart: VoiceOver reads the name as the label and what it is for as the help; the
// tooltip is the name, then what it is for; the menus give what it is for under each name.
static void CheckInsertionOutcome(NSString *nib)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelStore *store = TSLaTeXPanelStore.sharedStore;
	[store takeInStoredValue];
	SettingsStandIn *settings = (SettingsStandIn *)NSApp.delegate;
	Listener *listener = [Listener new];
	listener.posted = [NSMutableArray array];
	[NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"completionpanel" object:nil];
	TSLaTeXPanelController *panel = [[TSLaTeXPanelController alloc] initWithWindow:nil];
	NSArray *objects = nil;
	if (![[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:nib] bundle:nil] instantiateWithOwner:panel topLevelObjects:&objects]) {
		Check(NO, @"the panel loads again");
		return;
	}
	[panel windowDidLoad];
	NSMatrix *math = [panel valueForKey:@"mathbuttonmatrix"], *greek = [panel valueForKey:@"greekbuttonmatrix"];
	NSMatrix *environments = [panel valueForKey:@"environbuttonmatrix"], *arrows = [panel valueForKey:@"arrowsbuttonmatrix"];
	NSButton *gear = [panel valueForKey:@"settingsButton"];
	NSString *(^chosen)(NSString *, NSString *) = ^NSString *(NSString *group, NSString *button) {
		id item = [defaults dictionaryForKey:TSLaTeXPanelButtonsKey][@"Buttons"][button];
		return [item isKindOfClass:NSDictionary.class] ? item[@"Chosen"] : nil;
	};
	// The fraction, with four shapes: Insert, \frac, \dfrac, \tfrac, \cfrac, Edit Button….
	NSButtonCell *fraction = [math cellWithTag:3];
	NSArray<NSAccessibilityCustomAction *> *actions = fraction.accessibilityCustomActions;
	Check(actions.count == 6 && [actions.lastObject.name hasPrefix:@"Edit Button"],
		  [NSString stringWithFormat:@"the fraction has Insert, four shapes and Edit Button… (%lu)", (unsigned long)actions.count]);
	if (actions.count != 6)
		return;

	// A Greek letter inserted: the gear opens Greek.
	[greek selectCellWithTag:2];
	[panel putgreek:greek];
	// The source refuses it: the action fails, nothing is kept, and the gear still opens Greek.
	listener.refuses = YES;
	[listener.posted removeAllObjects];
	BOOL refused = actions[2].handler();
	listener.refuses = NO;
	[gear performClick:nil];
	Check(!refused && listener.posted.count == 0 && chosen(@"Math", @"Math.3") == nil && [settings.asked.lastObject isEqual:@"Greek|"],
		  [NSString stringWithFormat:@"refused by the source: VoiceOver's choice fails, \\dfrac is not kept, the gear opens the group inserted before (%@)", settings.asked.lastObject]);
	// No source at all: the same.
	[NSNotificationCenter.defaultCenter removeObserver:listener];
	BOOL noSource = actions[2].handler();
	Check(!noSource && chosen(@"Math", @"Math.3") == nil, @"no source to insert in: the choice fails and nothing is kept");
	[math selectCellWithTag:3];
	[panel putmath:math];
	[gear performClick:nil];
	Check([settings.asked.lastObject isEqual:@"Greek|"], @"no source to insert in: a press leaves the gear's group as it was");
	[NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"completionpanel" object:nil];
	// The Insert action tells whether it was inserted.
	listener.refuses = YES;
	BOOL insertRefused = actions[0].handler();
	listener.refuses = NO;
	BOOL insertDone = actions[0].handler();
	Check(!insertRefused && insertDone && [listener.posted.lastObject isEqual:@"\\frac{#SEL##INS#}{•}"], @"VoiceOver's Insert tells whether the source inserted it");

	// Inserted: kept, and the gear opens Math.
	[listener.posted removeAllObjects];
	BOOL done = actions[2].handler();
	[gear performClick:nil];
	Check(done && [listener.posted isEqual:@[@"\\dfrac{#SEL##INS#}{•}"]] && [chosen(@"Math", @"Math.3") isEqual:@"Math.3/dfrac"] && [settings.asked.lastObject isEqual:@"Math|"],
		  @"inserted: \\dfrac is kept as chosen, and the gear opens Math");

	// A write that fails: inserted, not kept.
	OriginalModify = method_setImplementation(class_getInstanceMethod(TSLaTeXPanelStore.class, NSSelectorFromString(@"modifyButton:origin:using:")), (IMP)FailingModify);
	FailWrites = YES;
	[listener.posted removeAllObjects];
	BOOL failedWrite = actions[3].handler();
	FailWrites = NO;
	Check(failedWrite && [listener.posted isEqual:@[@"\\tfrac{#SEL##INS#}{•}"]] && [chosen(@"Math", @"Math.3") isEqual:@"Math.3/dfrac"],
		  @"a write that fails: \\tfrac is inserted, \\dfrac stays kept");
	// Read only: inserted, not kept.
	[defaults setObject:@{@"Version": @99} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	NSArray<NSAccessibilityCustomAction *> *readOnlyActions = fraction.accessibilityCustomActions;
	[listener.posted removeAllObjects];
	BOOL readOnly = readOnlyActions.count == 6 && readOnlyActions[3].handler();
	Check(store.readOnly && readOnly && [listener.posted isEqual:@[@"\\tfrac{#SEL##INS#}{•}"]] && [[defaults objectForKey:TSLaTeXPanelButtonsKey] isEqual:@{@"Version": @99}],
		  @"read only: \\tfrac is inserted and nothing is written");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// Into a text view, as the document inserts (TSInsertSpecialIntoTextView): Undo takes the text back, and the shape
	// stays kept (the choice is not part of the text's changes).
	NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
	UndoGiver *giver = [UndoGiver new];
	giver.undo = [NSUndoManager new];
	giver.undo.groupsByEvent = NO;
	view.delegate = giver;
	view.allowsUndo = YES;
	listener.textView = view;
	actions = fraction.accessibilityCustomActions;
	BOOL intoView = actions[3].handler();
	Check(intoView && [view.string isEqual:@"\\tfrac{}{•}"] && NSEqualRanges(view.selectedRange, NSMakeRange(7, 0)) && [chosen(@"Math", @"Math.3") isEqual:@"Math.3/tfrac"],
		  [NSString stringWithFormat:@"inserted into the text: \\tfrac{}{•}, the insertion point in the first braces, kept (%@, %@)", view.string, NSStringFromRange(view.selectedRange)]);
	[giver.undo undo];
	Check(view.string.length == 0 && [chosen(@"Math", @"Math.3") isEqual:@"Math.3/tfrac"], @"Undo takes the text back; \\tfrac stays kept");

	// The marks: with nothing selected, the insertion point where #INS# was and Next Mark at the •; with a selection,
	// it goes where #SEL# was.
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	view.string = @"";
	[math selectCellWithTag:3];
	[panel putmath:math];
	NSRange first = view.selectedRange, mark = NextMark(view);
	Check([view.string isEqual:@"\\frac{}{•}"] && NSEqualRanges(first, NSMakeRange(6, 0)) && NSEqualRanges(mark, NSMakeRange(8, 1)) && NextMark(view).location == NSNotFound,
		  [NSString stringWithFormat:@"\\frac with nothing selected: in the first braces, Next Mark selects the • of the second, then none (%@)", view.string]);
	view.string = @"a";
	view.selectedRange = NSMakeRange(0, 1);
	[panel putmath:math];
	first = view.selectedRange;
	mark = NextMark(view);
	Check([view.string isEqual:@"\\frac{a}{•}"] && NSEqualRanges(first, NSMakeRange(7, 0)) && NSEqualRanges(mark, NSMakeRange(9, 1)),
		  [NSString stringWithFormat:@"\\frac with a selected: a in the first braces, the insertion point after it, Next Mark at the • (%@)", view.string]);
	// The environments: description and tabular, with a selection and without; Next Mark goes through every • in
	// order, from where it was inserted.
	struct { NSInteger tag; NSString *selection; NSUInteger marks; } environmentChecks[] = {{2, @"", 5}, {2, @"Label", 5}, {17, @"", 5}, {17, @"x", 5}};
	for (NSUInteger i = 0; i < sizeof environmentChecks / sizeof environmentChecks[0]; i++) {
		NSString *selection = environmentChecks[i].selection;
		view.string = selection;
		view.selectedRange = NSMakeRange(0, selection.length);
		[environments selectCellWithTag:environmentChecks[i].tag];
		[panel putenvironments:environments];
		NSString *text = view.string;
		NSUInteger point = view.selectedRange.location, count = 0, last = 0;
		BOOL inOrder = view.selectedRange.length == 0 && (selection.length == 0 || [[text substringToIndex:point] hasSuffix:selection]);
		for (NSRange next = NextMark(view); next.location != NSNotFound; next = NextMark(view)) {
			inOrder = inOrder && next.location > last && next.location > point && next.length == 1;
			last = next.location;
			count++;
		}
		NSUInteger all = [text componentsSeparatedByString:@"•"].count - 1;
		Check(inOrder && count == environmentChecks[i].marks && all == count,
			  [NSString stringWithFormat:@"Environments.%ld with %@ selected: the insertion point after it, then Next Mark takes the %lu marks in order (%lu of %lu)",
			   (long)environmentChecks[i].tag, selection.length ? selection : @"nothing", (unsigned long)environmentChecks[i].marks, (unsigned long)count, (unsigned long)all]);
	}
	// A mark with a comment, •‹…›: Next Mark selects it whole.
	view.string = @"";
	[defaults setObject:@{@"Version": @1, @"Buttons": @{@"Math.0": @{@"Shapes": @[Shape(@"Math.0/shape", @"\\begin{•‹name›}#INS#")]}}} forKey:TSLaTeXPanelButtonsKey];
	[math selectCellWithTag:0];
	[panel putmath:math];
	view.selectedRange = NSMakeRange(0, 0);
	mark = NextMark(view);
	Check([[view.string substringWithRange:mark] isEqual:@"•‹name›"], [NSString stringWithFormat:@"Next Mark selects a mark with its comment (%@)", view.string]);
	listener.textView = nil;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];

	// The name and what it is for, apart (§3.4): the label is the name, the help what it is for (its short name alone,
	// nothing of its marks); the tooltip the name, a new line, then what it is for (the fraction, with a mark). A shape
	// changed has a name made of what it inserts (rule iii), and nothing it is for.
	TSLaTeXPanelCatalog *catalog = store.catalog;
	NSString *continued = [catalog usageOfShapeIdentifier:@"Math.3/cfrac" language:nil];
	NSArray<NSString *> *fractions = @[[catalog usageOfShapeIdentifier:@"Math.3/frac" language:nil] ?: @"", [catalog usageOfShapeIdentifier:@"Math.3/dfrac" language:nil] ?: @"",
		[catalog usageOfShapeIdentifier:@"Math.3/tfrac" language:nil] ?: @""];
	fraction = [math cellWithTag:3];
	NSString *label = fraction.accessibilityLabel, *help = fraction.accessibilityHelp, *tip = [math toolTipForCell:fraction];
	Check([label isEqual:@"\\frac"] && [help isEqual:fractions[0]] && [fractions[0] isEqual:@"Fraction (standard)"]
		  && [tip isEqual:[NSString stringWithFormat:@"%@\n%@", label, help]] && [continued isEqual:@"Continued fraction"],
		  [NSString stringWithFormat:@"the fraction: its name (%@), what it is for (%@), the tooltip the name and what it is for (%@)", label, help, tip]);
	// A name that is the command itself: the tooltip is that one line, whatever is said of it.
	Check([[TSLaTeXPanelController toolTipWithName:@"\\mine" command:@"\\mine" help:@"Custom"] isEqual:@"\\mine"]
		  && [[TSLaTeXPanelController toolTipWithName:@"Mine" command:@"\\mine" help:@"Custom"] isEqual:@"Mine\nCustom"]
		  && [[TSLaTeXPanelController toolTipWithName:@"Mine" command:@"\\mine" help:nil] isEqual:@"Mine"],
		  @"the tooltip: the command alone when the name is the command; else the name, then what is told of it");
	NSButtonCell *description = [environments cellWithTag:2];
	Check([description.accessibilityHelp isEqual:@"Labeled list"]
		  && ![description.accessibilityLabel containsString:@"selection"] && [[environments toolTipForCell:description] isEqual:[description.accessibilityLabel stringByAppendingString:@"\nLabeled list"]],
		  [NSString stringWithFormat:@"description: what its shape is for, its short name alone though it has marks, apart from its name (%@ / %@)", description.accessibilityLabel, description.accessibilityHelp]);
	NSButtonCell *rightArrow = [arrows cellWithTag:0];
	Check(rightArrow.accessibilityLabel.length && rightArrow.isEnabled && [[arrows toolTipForCell:rightArrow] hasPrefix:rightArrow.accessibilityLabel],
		  [NSString stringWithFormat:@"Arrows & Logic: its first button is named (%@)", rightArrow.accessibilityLabel]);
	// The menus: each shape named as VoiceOver names it, what it is for below its name; a button of one shape tells
	// it under Insert.
	ClickAt(math, 3, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	NSMutableArray<NSString *> *names = [NSMutableArray array], *subtitles = [NSMutableArray array];
	for (NSMenuItem *item in math.menu.itemArray)
		if (item.action == NSSelectorFromString(@"chooseShapeFromMenu:")) {
			[names addObject:ShapeItemName(item)];
			[subtitles addObject:item.subtitle ?: @""];
		}
	NSArray<NSAccessibilityCustomAction *> *named = fraction.accessibilityCustomActions;
	Check(names.count == 4 && [names[0] isEqual:named[1].name] && [names[1] isEqual:named[2].name] && [names[2] isEqual:named[3].name] && [names[3] isEqual:named[4].name]
		  && [subtitles[0] isEqual:fractions[0]] && [subtitles[1] isEqual:fractions[1]] && [subtitles[2] isEqual:fractions[2]] && [subtitles[3] isEqual:continued] && [NSSet setWithArray:names].count == 4,
		  [NSString stringWithFormat:@"the right-click menu: the four shapes named as VoiceOver names them, what each is for below (%@)", names]);
	ClickAt(environments, 2, NO, NSEventTypeRightMouseDown);
	[environments.menu.delegate menuNeedsUpdate:environments.menu];
	CurrentFake = nil;
	NSMenuItem *insertItem = environments.menu.itemArray.firstObject;
	Check(insertItem.action == NSSelectorFromString(@"insertFromMenu:") && [insertItem.subtitle isEqual:description.accessibilityHelp],
		  [NSString stringWithFormat:@"a button of one shape: what it is for under Insert (%@)", insertItem.subtitle]);
	// The names of shapes changed or of the user's: what they insert (rule iii).
	NSString *u1 = @"u:7C1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B01", *u2 = @"u:7C1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B02", *u3 = @"u:7C1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B03";
	NSString *u0 = @"u:7C1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B00";
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": @{@"ID": u0, @"Shapes": @[Shape(u1, @"\\begin{•‹環境名›}"), Shape(u2, @"\\begin{#SEL#theorem}"), Shape(u3, @"\\frac{#SEL##INS#}{•}")]}}}
				 forKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelButton *mine = [store buttonWithIdentifier:u0];
	NSString *n1 = [catalog nameOfShape:[mine shapeWithIdentifier:u1] language:nil], *n2 = [catalog nameOfShape:[mine shapeWithIdentifier:u2] language:nil];
	NSString *n3 = [catalog nameOfShape:[mine shapeWithIdentifier:u3] language:nil];
	Check([n1 isEqual:@"\\begin{…}"] && [n2 isEqual:@"theorem"] && [n3 isEqual:@"\\frac"] && [catalog usageOfShape:[mine shapeWithIdentifier:u3] language:nil] == nil,
		  [NSString stringWithFormat:@"shapes of the user's named by what they insert, with nothing they are for: %@, %@, %@", n1, n2, n3]);

	// The same command twice (§3.6): a shape of the user's in the fraction inserting what \frac does. Chosen, it is
	// the one kept, also for a store that reads the settings again.
	NSString *twin = @"u:7C1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B10";
	[defaults setObject:@{@"Version": @1, @"Buttons": @{@"Math.3": @{@"Shapes": @[Shape(@"Math.3/frac", @"\\frac{#SEL##INS#}{•}"), Shape(twin, @"\\frac{#SEL##INS#}{•}")]}}}
				 forKey:TSLaTeXPanelButtonsKey];
	NSArray<NSAccessibilityCustomAction *> *twins = fraction.accessibilityCustomActions;
	[listener.posted removeAllObjects];
	// Insert, \frac and its twin, the three other shapes of the fraction after them, Edit Button….
	BOOL twinDone = twins.count == 7 && ![twins[1].name isEqual:twins[2].name] && twins[2].handler();
	TSLaTeXPanelStore *again = MakeStore(defaults);
	Check(twinDone && [listener.posted isEqual:@[@"\\frac{#SEL##INS#}{•}"]] && [chosen(@"Math", @"Math.3") isEqual:twin]
		  && [[again buttonWithIdentifier:@"Math.3"].chosenShapeIdentifier isEqual:twin],
		  [NSString stringWithFormat:@"the same command twice, told apart by their places: the second shape, chosen, is the one kept (%@), also when read again (%@ / %@)",
		   chosen(@"Math", @"Math.3"), twins.count > 2 ? twins[1].name : @"", twins.count > 2 ? twins[2].name : @""]);

	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	method_setImplementation(class_getInstanceMethod(TSLaTeXPanelStore.class, NSSelectorFromString(@"modifyButton:origin:using:")), OriginalModify);
	[NSNotificationCenter.defaultCenter removeObserver:listener];
	[NSNotificationCenter.defaultCenter removeObserver:panel];
}

static NSDictionary *StoredButtons(TSLaTeXPanelStore *store) { return [store.storedValue isKindOfClass:[NSDictionary class]] ? store.storedValue : @{}; }

#pragma mark - Stage 3: the ways to the settings (§3.2, §3.3, §3.4)

// The tag of a button TeXShop comes with in its group.
static NSInteger TagOfButton(NSString *identifier, NSString *group)
{
	for (NSNumber *tag in [Catalog tagsOfGroup:group])
		if ([[Catalog buttonIdentifierOfTag:tag.integerValue inGroup:group] isEqual:identifier])
			return tag.integerValue;
	return NSNotFound;
}

// The items of a matrix's right-click menu at a tag, as made just before it opens.
static NSArray<NSMenuItem *> *RightClickItems(NSMatrix *matrix, NSInteger tag)
{
	ClickAt(matrix, tag, NO, NSEventTypeRightMouseDown);
	[matrix.menu.delegate menuNeedsUpdate:matrix.menu];
	CurrentFake = nil;
	return matrix.menu.itemArray;
}

static NSMenuItem *_Nullable ItemWithAction(NSArray<NSMenuItem *> *items, NSString *action)
{
	for (NSMenuItem *item in items)
		if (item.action == NSSelectorFromString(action))
			return item;
	return nil;
}

static void Use(TSLaTeXPanelController *panel, NSMenuItem *item)
{
	((void (*)(id, SEL, id))objc_msgSend)(panel, item.action, item);
}

static void Press(TSLaTeXPanelController *panel, NSMatrix *matrix, NSInteger tag)
{
	[matrix selectCellWithTag:tag];
	((void (*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(@"pressButtonIn:"), matrix);
}

// The page of the upper row shown on the panel, chosen as its segmented control does.
static BOOL ShowUpperPage(TSLaTeXPanelController *panel, NSString *group)
{
	NSSegmentedControl *chooser = [[panel valueForKey:@"pageChoosers"] firstObject];
	NSTabView *pages = [[panel valueForKey:@"buttonPages"] firstObject];
	for (NSInteger i = 0; i < chooser.segmentCount; i++) {
		chooser.selectedSegment = i;
		((void (*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(@"choosePage:"), chooser);
		if ([pages.selectedTabViewItem.identifier isEqual:group])
			return YES;
	}
	return NO;
}

// Requirements 3-1 to 3-3: the gear opens the group of the button last inserted from, found again by its ID where it
// is shown then (§2.3 principle A), and only an insertion that succeeded changes it; a button no longer found is
// forgotten, the page shown above taken instead. Insert “…” of a button with one usable shape tells what it is for.
// The entries of the settings (the gear, Edit Button…, the search, the API) find a button in an empty place, and
// a custom button past the first 30 shows its group only; an entry clears the pane's search.
static void CheckStageThree(NSString *nib)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelStore *store = TSLaTeXPanelStore.sharedStore;
	[store takeInStoredValue];
	SettingsStandIn *settings = (SettingsStandIn *)NSApp.delegate;
	TSLaTeXPanelPaneController *pane = settings.pane;
	settings.sheetOpen = NO;
	Listener *listener = [Listener new];
	listener.posted = [NSMutableArray array];
	[NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"completionpanel" object:nil];
	TSLaTeXPanelController *panel = [[TSLaTeXPanelController alloc] initWithWindow:nil];
	NSArray *objects = nil;
	if (![[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:nib] bundle:nil] instantiateWithOwner:panel topLevelObjects:&objects]) {
		Check(NO, @"stage 3: the panel loads again");
		return;
	}
	[panel windowDidLoad];
	NSMatrix *(^matrixOf)(NSString *) = ^NSMatrix *(NSString *group) {
		return ((NSMatrix *(*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(@"matrixOfGroup:"), group);
	};
	NSMatrix *symbols = matrixOf(@"Symbols"), *functions = matrixOf(@"Functions"), *greek = matrixOf(@"Greek"), *environments = matrixOf(@"Environments");
	NSButton *gear = [panel valueForKey:@"settingsButton"];
	NSString *(^gearOpens)(void) = ^NSString *{
		[gear performClick:nil];
		return settings.asked.lastObject;
	};
	NSInteger symbol = TagOfButton(@"Symbols.53", @"Symbols"), function = TagOfButton(@"Functions.0", @"Functions");
	NSInteger shaped = TagOfButton(@"Functions.32", @"Functions");
	Check(symbol != NSNotFound && function != NSNotFound && shaped != NSNotFound && [store buttonWithIdentifier:@"Functions.32"].usableShapes.count >= 2,
		  @"stage 3: Symbols.53, Functions.0 and Functions.32 (with other shapes) are on the panel");
	// Every button offers its VoiceOver actions as the panel is loaded, those of the cells the nib has as plain
	// buttons too (Functions, Symbols), before anything changes the store.
	NSMutableArray<NSString *> *silent = [NSMutableArray array];
	for (NSString *group in Catalog.groups)
		for (NSCell *cell in matrixOf(group).cells)
			if ([store buttonOfTag:cell.tag inGroup:group] != nil && [store buttonOfTag:cell.tag inGroup:group].isUsable && cell.accessibilityCustomActions.count < 2)
				[silent addObject:[NSString stringWithFormat:@"%@.%ld", group, (long)cell.tag]];
	Check(silent.count == 0, [NSString stringWithFormat:@"stage 3: every button has its VoiceOver actions once the panel is loaded (none: %@)", [silent componentsJoinedByString:@" "]]);
	ShowUpperPage(panel, @"Math");

	// Nothing inserted yet: the page shown above.
	Check([gearOpens() isEqual:@"Math|"] && [pane.group isEqual:@"Math"], @"stage 3-1: nothing inserted yet, the gear opens the page shown above");

	// A symbol inserted, then Edit Button… of a function: the gear still opens Symbols.
	Press(panel, symbols, symbol);
	NSMenuItem *edit = ItemWithAction(RightClickItems(functions, function), @"editFromMenu:");
	Use(panel, edit);
	Check(edit != nil && [settings.asked.lastObject isEqual:@"Functions|Functions.0"] && [pane.buttonIdentifier isEqual:@"Functions.0"],
		  [NSString stringWithFormat:@"stage 3-3: Edit Button… of a function shows it in the settings (%@)", settings.asked.lastObject]);
	Check([gearOpens() isEqual:@"Symbols|"] && [pane.group isEqual:@"Symbols"],
		  [NSString stringWithFormat:@"stage 3-1: Edit Button… leaves the gear at the button inserted from (%@)", settings.asked.lastObject]);
	// The same with VoiceOver's Edit Button….
	NSAccessibilityCustomAction *voiceOverEdit = [functions cellWithTag:function].accessibilityCustomActions.lastObject;
	BOOL voiceOverEdited = voiceOverEdit != nil && voiceOverEdit.handler();
	NSString *voiceOverGear = gearOpens();
	Check([voiceOverEdit.name hasPrefix:@"Edit Button"] && voiceOverEdited && [voiceOverGear isEqual:@"Symbols|"],
		  [NSString stringWithFormat:@"stage 3-1: VoiceOver's Edit Button… leaves the gear at the button inserted from (%@, %d, %@)", voiceOverEdit.name, voiceOverEdited, voiceOverGear]);
	// A sheet open on the settings: the request fails and moves nothing; the sheet closed, the gear opens Symbols.
	[pane showGroup:@"Greek" button:@"Greek.0"];
	settings.sheetOpen = YES;
	Use(panel, ItemWithAction(RightClickItems(functions, function), @"editFromMenu:"));
	BOOL gearDuringSheet = [gearOpens() isEqual:@"Symbols|"] && [pane.buttonIdentifier isEqual:@"Greek.0"];
	settings.sheetOpen = NO;
	Check(gearDuringSheet && [pane.buttonIdentifier isEqual:@"Greek.0"] && [gearOpens() isEqual:@"Symbols|"] && [pane.group isEqual:@"Symbols"],
		  @"stage 3-1: while a sheet is open neither Edit Button… nor the gear moves the settings; closed, the gear opens Symbols");

	// The menu of a function's other shapes opened and closed with no choice: Symbols still.
	PoppedMenus = 0;
	ClickAt(functions, shaped, YES, NSEventTypeLeftMouseUp);
	((void (*)(id, SEL, id))objc_msgSend)(panel, NSSelectorFromString(@"pressButtonIn:"), functions);
	CurrentFake = nil;
	NSMenu *shapes = LastPoppedMenu;
	Check(PoppedMenus == 1 && [gearOpens() isEqual:@"Symbols|"], @"stage 3-1: the chevron's menu closed with no choice leaves the gear at Symbols");
	// A function's press that fails (no source to insert in): Symbols still.
	[NSNotificationCenter.defaultCenter removeObserver:listener];
	Press(panel, functions, function);
	Check([gearOpens() isEqual:@"Symbols|"], @"stage 3-1: a press with no source to insert in leaves the gear at Symbols");
	// A shape of the chevron's menu that fails, then one that is inserted: Functions.
	NSMenuItem *other = nil;
	for (NSMenuItem *item in shapes.itemArray)
		if (item.state != NSControlStateValueOn)
			other = item;
	Use(panel, other);
	Check(other != nil && [gearOpens() isEqual:@"Symbols|"], @"stage 3-1: a shape of the chevron's menu with no source to insert in leaves the gear at Symbols");
	[NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"completionpanel" object:nil];
	[listener.posted removeAllObjects];
	Use(panel, other);
	Check(listener.posted.count == 1 && [gearOpens() isEqual:@"Functions|"] && [pane.group isEqual:@"Functions"],
		  @"stage 3-1: a shape of the chevron's menu inserted: the gear opens Functions");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// The gear's group with no button: the button last chosen in it; an entry clears the pane's search.
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane showGroup:@"Math" button:@"Math.0"];
	[pane setSearchText:@"varnothing"];
	Press(panel, symbols, symbol);
	Check([gearOpens() isEqual:@"Symbols|"] && [pane.buttonIdentifier isEqual:@"Symbols.42"] && pane.searchField.stringValue.length == 0 && pane.grid.matchingIdentifiers == nil,
		  [NSString stringWithFormat:@"stage 3-3: the gear clears the search and chooses the button last chosen in its group (%@)", pane.buttonIdentifier]);

	// A button of the user's in Greek.30 (§3.2): pressed, the gear opens Greek; Edit Button… and the API find it.
	NSString *p = @"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B6C", *pShape = @"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B6D";
	NSDictionary *placedP = @{@"ID": p, @"Title": @"P", @"Shapes": @[Shape(pShape, @"\\P ")]};
	Check([[Catalog emptyTagsOfGroup:@"Greek"] containsIndex:30], @"stage 3: Greek.30 is an empty place");
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Greek.30": placedP}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[listener.posted removeAllObjects];
	Press(panel, greek, 30);
	Check([listener.posted isEqual:@[@"\\P "]] && [gearOpens() isEqual:@"Greek|"] && [pane.group isEqual:@"Greek"],
		  [NSString stringWithFormat:@"stage 3-1: P of Greek.30 inserted: the gear opens Greek (%@)", settings.asked.lastObject]);
	Use(panel, ItemWithAction(RightClickItems(greek, 30), @"editFromMenu:"));
	Check([settings.asked.lastObject isEqual:[@"Greek|" stringByAppendingString:p]] && [pane.group isEqual:@"Greek"] && [pane.buttonIdentifier isEqual:p],
		  @"stage 3-3: Edit Button… of P chooses it on the page of its empty place");
	[pane showGroup:@"Math" button:@"Math.0"];
	Check([pane showGroup:nil button:p] && [pane.group isEqual:@"Greek"] && [pane.buttonIdentifier isEqual:p],
		  @"stage 3-3: the API, given P alone, chooses it on the page of its empty place");
	// P deleted in the pane, Symbols shown above: the gear opens Symbols, twice, and forgets P (P brought back by
	// Undo is not taken again).
	[pane showGroup:@"Greek" button:p];
	id beforeDeleting = store.storedValue;
	[pane resetOrDeleteButton:nil];
	ShowUpperPage(panel, @"Symbols");
	BOOL first = [gearOpens() isEqual:@"Symbols|"], second = [gearOpens() isEqual:@"Symbols|"];
	[store restoreValue:beforeDeleting expecting:store.storedValue];
	BOOL back = [store buttonWithIdentifier:p] != nil;
	ShowUpperPage(panel, @"Math");
	Check([store buttonWithIdentifier:p] != nil && first && second && back && [gearOpens() isEqual:@"Math|"],
		  [NSString stringWithFormat:@"stage 3-1: P deleted: the gear opens the page shown above, twice, and P brought back is forgotten (%@)", settings.asked.lastObject]);

	// Add Button… of an empty place (the panel's right-click): the settings at that place, chosen; on a place with a
	// button of the user's, Edit Button… instead.
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	NSMatrix *documentPage = [panel valueForKey:@"custombuttonmatrix"];
	NSArray<NSMenuItem *> *emptyItems = RightClickItems(documentPage, 20);
	NSMenuItem *add = ItemWithAction(emptyItems, @"addFromMenu:");
	Check(emptyItems.count == 1 && [add.title isEqual:NSLocalizedString(@"Add Button…", @"")] && ItemWithAction(emptyItems, @"editFromMenu:") == nil,
		  [NSString stringWithFormat:@"Add Button…: the one item of an empty place's menu (%@)", [emptyItems valueForKey:@"title"]]);
	[pane showGroup:@"Math" button:@"Math.0"];
	Use(panel, add);
	NSString *added = [store placedButtonOfTag:20 inGroup:@"Customized"].identifier;
	Check([settings.asked.lastObject isEqual:@"Customized|#20"] && [pane.group isEqual:@"Customized"] && added != nil && [pane.buttonIdentifier isEqual:added],
		  [NSString stringWithFormat:@"Add Button…: the settings add a custom button at the empty place clicked, chosen (%@, %@)", settings.asked.lastObject, pane.buttonIdentifier]);
	BOOL shownEmpty = [pane showGroup:@"Customized" emptyTag:20];
	Check(!shownEmpty && [pane.group isEqual:@"Customized"] && [[store placedButtonOfTag:20 inGroup:@"Customized"].identifier isEqual:added],
		  @"an empty place with a custom button in it takes no other");
	[store modifyButton:[store placedButtonOfTag:20 inGroup:@"Customized"].identifier using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) {
		return [b buttonWithCommand:@"\\added" ofShape:b.shapes.firstObject.identifier]; }];
	NSArray<NSMenuItem *> *placedItems = RightClickItems(documentPage, 20);
	Check(ItemWithAction(placedItems, @"addFromMenu:") == nil && [ItemWithAction(placedItems, @"editFromMenu:").title isEqual:NSLocalizedString(@"Edit Button…", @"")],
		  @"a button of the user's in the place: Edit Button…, no Add Button…");
	Check(ItemWithAction(RightClickItems(greek, 31), @"addFromMenu:") != nil && ItemWithAction(RightClickItems(documentPage, 2), @"addFromMenu:") == nil,
		  @"Add Button… on the empty places of every page, never on a button TeXShop comes with");
	// Audit 1-6: a place the settings cannot add a button at (its item not a button) has no Add Button… either.
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"Customized.18": @42}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	Check(![store canAddButtonAtTag:18 inGroup:@"Customized"] && ItemWithAction(RightClickItems(documentPage, 18), @"addFromMenu:") == nil,
		  @"Add Button… only where the settings can add a button");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// 3-2: a button whose other shapes became drafts has one usable shape: no list of shapes, and Insert tells what
	// its shape is for (Environments.13, pmatrix kept).
	TSLaTeXPanelButton *matrixButton = [store buttonWithIdentifier:@"Environments.13"];
	TSLaTeXPanelShape *pmatrix = [matrixButton shapeWithIdentifier:@"Environments.13/pmatrix"];
	[store modifyButton:@"Environments.13" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) {
		for (TSLaTeXPanelShape *shape in b.shapes)
			if (![shape.identifier isEqual:@"Environments.13/pmatrix"])
				b = [b buttonWithCommand:@"" ofShape:shape.identifier];
		return b;
	}];
	NSString *usage = [Catalog usageOfShape:pmatrix language:Catalog.currentLanguage];
	NSArray<NSMenuItem *> *items = RightClickItems(environments, TagOfButton(@"Environments.13", @"Environments"));
	NSMenuItem *insert = ItemWithAction(items, @"insertFromMenu:");
	Check(matrixButton.shapes.count == 8 && [store buttonWithIdentifier:@"Environments.13"].usableShapes.count == 1 && usage.length
		  && ItemWithAction(items, @"chooseShapeFromMenu:") == nil && [insert.subtitle isEqual:usage],
		  [NSString stringWithFormat:@"stage 3-2: pmatrix the one usable shape left: no shapes in the menu, what it is for under Insert (%@)", insert.subtitle]);
	// Eight usable shapes: each tells what it is for, Insert does not.
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	items = RightClickItems(environments, TagOfButton(@"Environments.13", @"Environments"));
	NSUInteger listed = 0;
	for (NSMenuItem *item in items)
		if (item.action == NSSelectorFromString(@"chooseShapeFromMenu:") && item.subtitle.length)
			listed++;
	Check(listed == 8 && ItemWithAction(items, @"insertFromMenu:").subtitle == nil,
		  [NSString stringWithFormat:@"stage 3-2: with eight usable shapes, each tells what it is for (%lu) and Insert tells nothing", (unsigned long)listed]);

	[NSNotificationCenter.defaultCenter removeObserver:listener];
	[NSNotificationCenter.defaultCenter removeObserver:panel];
}

// The card at the top of the pane, above the pages and the search field, in sight without scrolling and as wide as them
// at every size: Keep the LaTeX Panel and the Matrix Panel on top (PanelsFloat), then Show LaTeX Panel Button Outlines
// (LPanelOutlines the other way round), each title whole at the left of its row and its switch at the right end. Each
// switch shows its setting, sets it and follows a change made elsewhere; the search of the whole settings finds both.
static void SendTo(id target, NSString *selector, id argument) { ((void (*)(id, SEL, id))objc_msgSend)(target, NSSelectorFromString(selector), argument); }

// The tab of the user's page: in the lower row of the panel while the page has a button, with the title given it, the
// page shown staying shown; its buttons insert, without the triangle of the user's buttons on the other pages.
static void CheckUserPageOnPanel(NSString *nib)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelStore *store = TSLaTeXPanelStore.sharedStore;
	[store takeInStoredValue];
	Listener *listener = [Listener new];
	listener.posted = [NSMutableArray array];
	[NSNotificationCenter.defaultCenter addObserver:listener selector:@selector(got:) name:@"completionpanel" object:nil];
	TSLaTeXPanelController *panel = [[TSLaTeXPanelController alloc] initWithWindow:nil];
	NSArray *objects = nil;
	if (![[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:nib] bundle:nil] instantiateWithOwner:panel topLevelObjects:&objects]) {
		Check(NO, @"user page: the panel loads again");
		return;
	}
	[panel windowDidLoad];
	NSSegmentedControl *chooser = [[panel valueForKey:@"pageChoosers"] lastObject];
	NSTabView *pages = [[panel valueForKey:@"buttonPages"] lastObject];
	NSMatrix *matrix = [panel valueForKey:@"userMatrix"];
	CGFloat width = NSWidth(panel.window.frame);
	Check(chooser.segmentCount == 4 && pages.numberOfTabViewItems == 4 && matrix != nil, @"user page: no tab while the page is empty");
	chooser.selectedSegment = 2;
	SendTo(panel, @"choosePage:", chooser);
	NSData *data = [NSData dataWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"plain TeX" withExtension:@"json" subdirectory:@"LaTeXPanel/Pages"]];
	TSLaTeXPanelPage *page = [[TSLaTeXPanelPage alloc] initWithJSONData:data group:@"User" rows:6 columns:6 error:NULL];
	NSDictionary *previous = nil;
	Check([store replaceUserPage:page expecting:store.userPageContents previous:&previous] != nil && chooser.segmentCount == 5 && [[chooser labelForSegment:4] isEqual:@"plain TeX"] && pages.numberOfTabViewItems == 5
		  && chooser.selectedSegment == 2 && [pages indexOfTabViewItem:pages.selectedTabViewItem] == 2, @"user page: loaded, its tab is the last, and the page shown stays");
	Check(NSWidth(panel.window.frame) == width && NSMaxX(chooser.frame) < NSMinX([[panel valueForKey:@"settingsButton"] frame]) + 1,
		  [NSString stringWithFormat:@"user page: five tabs fit beside the gear in the width of the panel (%g, %g)", width, NSWidth(panel.window.frame)]);
	chooser.selectedSegment = 4;
	SendTo(panel, @"choosePage:", chooser);
	Press(panel, matrix, 0);
	Check([[[matrix cellWithTag:0] title] isEqual:@"\\bf"] && listener.posted.count == 1 && [[listener.posted.lastObject description] containsString:@"\\bf"],
		  [@"user page: its button inserts its content: " stringByAppendingString:listener.posted.description]);
	Check(![[matrix toolTipForCell:[matrix cellWithTag:0]] containsString:@"Custom"] && [[matrix toolTipForCell:[matrix cellWithTag:0]] containsString:@"\\bf"], @"user page: its tooltips do not tell that each button is the user's");
	[store renameUserPage:[@"" stringByPaddingToLength:512 withString:@"W" startingAtIndex:0]];
	Check([[chooser labelForSegment:4] hasSuffix:@"…"] && NSWidth(panel.window.frame) == width, [NSString stringWithFormat:@"user page: a long title does not widen the panel (%g, %g)", width, NSWidth(panel.window.frame)]);
	// A wider panel shows more of it, a narrower one less again.
	NSString *(^shown)(CGFloat) = ^NSString *(CGFloat wider) {
		[panel.window setContentSize:NSMakeSize(width + wider, NSHeight(panel.window.contentView.bounds))];
		return [chooser labelForSegment:4];
	};
	NSString *narrow = [chooser labelForSegment:4], *wide = shown(120);
	Check(wide.length > narrow.length && NSMaxX(chooser.frame) < NSMinX([[panel valueForKey:@"settingsButton"] frame]) + 1 && [shown(0) isEqual:narrow],
		  [NSString stringWithFormat:@"user page: the title takes the room of a wider panel (%@, %@, %g)", narrow, wide, NSWidth(panel.window.frame)]);
	NSString *middling = [narrow stringByReplacingOccurrencesOfString:@"…" withString:@"WWW"];
	[store renameUserPage:middling];
	Check([shown(120) isEqual:middling] && [chooser toolTipForSegment:4] == nil && ![shown(0) isEqual:middling], @"user page: the whole title in a panel wide enough");
	// In every language the title of the catalog and that of the page for plain TeX are whole, in a panel as wide as with
	// a short one; in French a little wider for the catalog's.
	NSString *interfaces = nib.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
	Method current = class_getInstanceMethod(Catalog.class, @selector(currentLanguage));
	IMP ordinary = method_getImplementation(current);
	for (NSString *language in Catalog.languages) {
		method_setImplementation(current, imp_implementationWithBlock(^NSString *(id catalog) { return language; }));
		NSString *folder = [[interfaces stringByAppendingPathComponent:[language stringByAppendingPathExtension:@"lproj"]] stringByAppendingPathComponent:@"completionpanel1.2.nib"];
		NSString *path = [folder stringByAppendingPathComponent:@"keyedobjects-101300.nib"];
		if (![NSFileManager.defaultManager fileExistsAtPath:path])
			path = [folder stringByAppendingPathComponent:@"keyedobjects.nib"];
		TSLaTeXPanelController *other = [[TSLaTeXPanelController alloc] initWithWindow:nil];
		NSArray *loaded = nil;
		BOOL opened = [[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:path] ?: NSData.data bundle:nil] instantiateWithOwner:other topLevelObjects:&loaded];
		Check(opened, [@"user page: the panel loads in " stringByAppendingString:language]);
		if (!opened)
			continue;
		[other windowDidLoad];
		NSSegmentedControl *tabs = [[other valueForKey:@"pageChoosers"] lastObject];
		[store renameUserPage:@"x"];
		CGFloat narrowest = NSWidth(other.window.frame);
		for (NSString *name in @[[Catalog titleOfGroup:@"User" language:language], @"plain TeX"]) {
			[store renameUserPage:name];
			NSString *label = [tabs labelForSegment:4];
			NSString *whole = [store titleOfGroup:@"User" language:Catalog.currentLanguage];
			CGFloat allowed = [language isEqual:@"fr"] && ![name isEqual:@"plain TeX"] ? 10 : 0;
			Check([label isEqual:whole] && NSWidth(other.window.frame) <= narrowest + allowed, [NSString stringWithFormat:@"user page: the whole title in %@: %@ for %@ (%g in %g)", language, label, whole, NSWidth(tabs.frame), NSWidth(other.window.frame)]);
		}
	}
	method_setImplementation(current, ordinary);
	[store renameUserPage:@"Mine"];
	Check([[chooser labelForSegment:4] isEqual:@"Mine"] && chooser.selectedSegment == 4, @"user page: renamed on the panel");
	[store replaceUserPage:nil expecting:store.userPageContents previous:&previous];
	Check(chooser.segmentCount == 4 && pages.numberOfTabViewItems == 4 && chooser.selectedSegment == 0 && [pages indexOfTabViewItem:pages.selectedTabViewItem] == 0,
		  @"user page: emptied while shown, its tab goes and the first page shows");
	[store restoreUserPage:previous previous:NULL];
	Check(chooser.segmentCount == 5 && [[chooser labelForSegment:4] isEqual:@"Mine"], @"user page: its tab comes back with undo");
	[NSNotificationCenter.defaultCenter removeObserver:listener];
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
}

static void CheckSwitchCard(void)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:@"PanelsFloat"];
	[defaults removeObjectForKey:@"LPanelOutlines"];
	NSWindow *window = nil;
	TSLaTeXPanelPaneController *pane = MakePane(TSLaTeXPanelStore.sharedStore, defaults, &window);
	NSSwitch *floating = pane.floatingSwitch;
	NSSwitch *outlines = nil;
	NSTextField *floatingLabel = nil, *outlinesLabel = nil;
	for (NSView *view in floating.superview.subviews) {
		if ([view.identifier isEqualToString:@"latexpanel.outlines"] && [view isKindOfClass:NSSwitch.class])
			outlines = (NSSwitch *)view;
		if ([view.identifier isEqualToString:@"latexpanel.panels-float.label"])
			floatingLabel = (NSTextField *)view;
		if ([view.identifier isEqualToString:@"latexpanel.outlines.label"])
			outlinesLabel = (NSTextField *)view;
	}
	Check(floating != nil && outlines != nil && floatingLabel != nil && outlinesLabel != nil, @"The card has the two switches, each with its title");
	if (floating == nil || outlines == nil || floatingLabel == nil || outlinesLabel == nil)
		return;
	BOOL bottomRowGone = YES;
	for (NSView *view in pane.view.subviews)
		if ([view.identifier isEqualToString:@"latexpanel.outlines"])
			bottomRowGone = NO;
	Check(bottomRowGone, @"Show LaTeX Panel Button Outlines is no longer beside Show LaTeX Panel at the bottom");
	Check([floatingLabel.stringValue isEqualToString:@"Keep the LaTeX Panel and the Matrix Panel on top"] && [floating.accessibilityLabel isEqualToString:floatingLabel.stringValue]
		  && [outlinesLabel.stringValue isEqualToString:@"Show LaTeX Panel Button Outlines"] && [outlines.accessibilityLabel isEqualToString:outlinesLabel.stringValue],
		  @"Each row names its setting, and so does its switch for VoiceOver");
	NSView *card = floating.superview;
	while (card != nil && ![card.identifier isEqualToString:@"latexpanel.switches"])
		card = card.superview;
	NSView *upper = nil;
	for (NSView *view in pane.view.subviews)
		if ([view.identifier isEqualToString:@"latexpanel.groups.upper"])
			upper = view;
	for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(1040, 780)], [NSValue valueWithSize:NSMakeSize(1400, 1000)], [NSValue valueWithSize:NSMakeSize(880, 770)]]) {
		[window setContentSize:size.sizeValue];
		[window layoutIfNeeded];
		NSRect (^in)(NSView *) = ^NSRect(NSView *view) { return [pane.view convertRect:view.bounds fromView:view]; };
		NSRect cardFrame = card != nil ? in(card) : NSZeroRect, search = in(pane.searchField), pages = upper != nil ? upper.frame : NSZeroRect;
		BOOL top = NSMinY(cardFrame) < 40 && NSMaxY(cardFrame) <= MIN(NSMinY(pages), NSMinY(search)) - 8;
		BOOL wide = NSMinX(cardFrame) == NSMinX(pages) && fabs(NSMaxX(cardFrame) - NSMaxX(search)) < 1;
		BOOL order = NSMaxY(in(floatingLabel)) <= NSMinY(in(outlinesLabel)) && NSMaxY(in(floating)) <= NSMinY(in(outlines));
		BOOL rows = YES;
		for (NSArray *row in @[@[floating, floatingLabel], @[outlines, outlinesLabel]]) {
			NSRect toggle = in(row[0]), label = in(row[1]);
			rows = rows && NSContainsRect(cardFrame, toggle) && NSContainsRect(cardFrame, label) && NSMaxX(label) <= NSMinX(toggle)
				&& fabs(NSMaxX(toggle) + 12 - NSMaxX(cardFrame)) < 1 && fabs(NSMidY(toggle) - NSMidY(label)) < 1.5
				&& [row[1] attributedStringValue].size.width <= NSWidth(label);
		}
		Check(top && wide && order && rows && NSMinY(in(pane.testDocument)) > NSMaxY(cardFrame),
			  [NSString stringWithFormat:@"At %@ the card is at the top, above the pages and the search field, as wide as them; Keep … on top first, then Show LaTeX Panel Button Outlines, each title whole and its switch at the right end", NSStringFromSize(size.sizeValue)]);
	}
	Check([defaults boolForKey:@"PanelsFloat"] && floating.state == NSControlStateValueOn, @"Keep … on top is on by default, as the panels float");
	Check(![defaults boolForKey:@"LPanelOutlines"] == (outlines.state == NSControlStateValueOn), @"Show LaTeX Panel Button Outlines shows LPanelOutlines the other way round");
	for (NSArray *pair in @[@[floating, @"PanelsFloat", @NO], @[outlines, @"LPanelOutlines", @YES]]) {
		NSSwitch *toggle = pair[0];
		NSString *key = pair[1];
		BOOL reversed = [pair[2] boolValue];
		for (NSNumber *on in @[@NO, @YES]) {
			toggle.state = on.boolValue ? NSControlStateValueOn : NSControlStateValueOff;
			[toggle sendAction:toggle.action to:toggle.target];
			Check([defaults boolForKey:key] == (on.boolValue != reversed), [NSString stringWithFormat:@"Turning the switch of %@ %@ sets it", key, on.boolValue ? @"on" : @"off"]);
		}
		[defaults setBool:!([defaults boolForKey:key]) forKey:key];
		[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
		Check((toggle.state == NSControlStateValueOn) == ([defaults boolForKey:key] != reversed), [NSString stringWithFormat:@"The switch follows %@ changed elsewhere", key]);
		[defaults removeObjectForKey:key];
	}
	NSMutableSet<NSString *> *found = [NSMutableSet set];
	for (TSSettingsSearchEntry *entry in [pane settingsSearchEntries])
		if (([entry.targetIdentifier isEqualToString:@"latexpanel.panels-float"] && [entry.text isEqualToString:floatingLabel.stringValue])
			|| ([entry.targetIdentifier isEqualToString:@"latexpanel.outlines"] && [entry.text isEqualToString:outlinesLabel.stringValue]))
			[found addObject:entry.targetIdentifier];
	Check(found.count == 2 && [pane showSearchTarget:@"latexpanel.panels-float"] && [pane showSearchTarget:@"latexpanel.outlines"],
		  @"The search of the whole settings finds both switches by their titles and shows them");
	[window close];
}

int main(int argc, char **argv) { @autoreleasepool {
	TSInstallAppKitIsolation();
	[NSApplication sharedApplication];
	[NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
	TSInstallPanelEnvironment();
	Work = @(argv[2]);
	Catalog = TSLaTeXPanelStore.sharedStore.catalog;
	DefaultOrder = @[MakeStandIn(TSTextEditorWindow.class)];
	method_setImplementation(class_getInstanceMethod(NSApplication.class, @selector(orderedWindows)), (IMP)StandInOrderedWindows);
	CheckSettingsPane();
	CheckSwitchCard();
	CheckPanel(@(argv[1]));
	CheckInsertionOutcome(@(argv[1]));
	CheckStageThree(@(argv[1]));
	CheckUserPageOnPanel(@(argv[1]));
	if (failures) {
		printf("FAIL: %d of %d checks\n", failures, failures + passes);
		return 1;
	}
	printf("PASS: %d checks of Settings › LaTeX Panel and the ways to it from the panel\n", passes);
} return 0; }
