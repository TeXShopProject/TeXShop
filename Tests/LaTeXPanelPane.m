// Settings › LaTeX Panel (TSLaTeXPanelPaneController) and the ways from the LaTeX Panel to it, offscreen, with defaults
// in memory (TestAppKitIsolation.h) and the folders of a temporary home: the groups and buttons as the panel has
// them, the choice kept, the shapes, saving what is typed (after a pause, before every change, once, not when it is as
// saved), Undo and Redo of the pane and of the fields, the read-only state, Export and Import, the search, the custom
// buttons up to 30, the marks as tokens, and from the panel: saving what is typed before a button inserts, Edit This
// Button… and the gear, whether the pane could choose the button (not while a sheet is open), and the 31st custom
// button opening its group only.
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
	pane.savePanelPresenter = ^(NSSavePanel *panel, void (^completion)(NSURL *)) { completion(nil); };
	pane.openPanelPresenter = ^(NSOpenPanel *panel, void (^completion)(NSURL *)) { completion(nil); };
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 820, 720) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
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

// Types as the keyboard does: the whole field replaced, in one step of the field's own Undo.
static void Type(TSLaTeXPanelPaneController *pane, NSTextView *view, NSString *text)
{
	[view.window makeFirstResponder:view];
	[view.undoManager beginUndoGrouping];
	[view setSelectedRange:NSMakeRange(0, view.string.length)];
	[view insertText:text replacementRange:NSMakeRange(0, view.string.length)];
	[view.undoManager endUndoGrouping];
}

// Undo or Redo (⌘Z, ⇧⌘Z) sent to a field.
static void Send(SEL action, NSTextView *view) { [NSApp sendAction:action to:view from:nil]; }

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
- (void)showLaTeXPanelSettings:(TSLaTeXPanelSettingsRequest *)request
{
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
static NSArray<NSWindow *> *StandInOrder;
static NSArray *StandInOrderedWindows(id app, SEL selector) { return StandInOrder ?: @[]; }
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
	TSLaTeXPanelGridItem *item = [[TSLaTeXPanelGridItem alloc] initWithIdentifier:@"Symbols.52" title:@"" pictureName:nil accessibilityLabel:@"x" changed:NO shapeCount:2 enabled:YES];
	[grid showItems:@[item] rows:1 columns:1 cellSize:NSMakeSize(40, 30) emptyPlaces:NO reorderable:NO fixedWidth:NO];
	grid.selectedIdentifier = selected ? @"Symbols.52" : nil;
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

static void CheckPane(void)
{
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[@"LPanelOutlines"] = @YES;
	TSLaTeXPanelStore *store = MakeStore(defaults);
	NSWindow *window = nil;
	TSLaTeXPanelPaneController *pane = MakePane(store, defaults, &window);

	// The groups as the panel has them, in two rows; the first group and its first button at first.
	Check(pane.groupChoosers.count == 2 && pane.groupChoosers[0].segmentCount == 5 && pane.groupChoosers[1].segmentCount == 4, @"the groups in two rows of 5 and 4");
	Check([pane.group isEqual:@"Math"] && pane.buttonIdentifier != nil, @"Math and a button chosen at first");
	Check(pane.grid.cells.count == 55 && [pane.grid cellOfButton:@"Math.3"] != nil, @"the Math grid has the panel's 55 places");
	Check(!pane.outlinesButton.state, @"Always Show Button Outlines is off when LPanelOutlines is YES");
	[pane.outlinesButton performClick:nil];
	Check([defaults.values[@"LPanelOutlines"] boolValue] == NO && pane.store.storedValue == nil, @"turned on, LPanelOutlines is NO and the buttons are not written");
	[pane.outlinesButton performClick:nil];

	// The choice is kept per group, and a pane made again opens there.
	[pane selectGroup:@"Greek"];
	[pane selectButton:@"Greek.3"];
	[pane selectGroup:@"Math"];
	[pane selectGroup:@"Greek"];
	Check([pane.buttonIdentifier isEqual:@"Greek.3"], @"a group opens at the button last chosen in it");
	TSLaTeXPanelPaneController *again = MakePane(store, defaults, NULL);
	Check([again.group isEqual:@"Greek"] && [again.buttonIdentifier isEqual:@"Greek.3"], @"a new pane opens at the group and button chosen");
	again = nil;

	// The radio button writes the choice, and Undo and Redo take it back and again.
	[pane selectGroup:@"Symbols"];
	[pane selectButton:@"Symbols.52"];
	Check(pane.shapeTable.numberOfRows == 2, @"Symbols.52 has two shapes");
	Check(!pane.resetButtonButton.enabled, @"Reset Button cannot be used for a button as TeXShop has it");
	[pane chooseShape:@"Symbols.52/varnothing"];
	Check([[store buttonWithIdentifier:@"Symbols.52"].chosenShapeIdentifier isEqual:@"Symbols.52/varnothing"], @"the radio button writes the choice");
	// A shape chosen alone is no change of the content (§3.1): no dot, and Reset Button can be used.
	Check(pane.resetButtonButton.enabled && ![pane.grid cellOfButton:@"Symbols.52"].item.changed, @"a button whose shape alone is chosen can be reset and shows no dot");
	[pane undo:nil];
	Check([store buttonWithIdentifier:@"Symbols.52"].chosenShapeIdentifier == nil && pane.canRedo, @"Undo takes the choice back");
	[pane redo:nil];
	Check([[store buttonWithIdentifier:@"Symbols.52"].chosenShapeIdentifier isEqual:@"Symbols.52/varnothing"], @"Redo writes it again");

	// Typing: saved after a pause, as one change of the pane, the field's own Undo then empty.
	[pane selectShape:@"Symbols.52/emptyset"];
	Type(pane, pane.commandView, @"\\A");
	Check(pane.hasSaveTimer && [CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\emptyset "], @"what is typed waits for a pause");
	[pane saveAfterPause];
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\A"] && !pane.commandView.undoManager.canUndo, @"saved after a pause; the field's own Undo is empty");
	Send(@selector(undo:), pane.commandView);
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\emptyset "] && [[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:@"\\emptyset "], @"Undo in the field then takes the save back");
	Send(@selector(redo:), pane.commandView);
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\A"], @"Redo in the field writes it again");

	// As saved: nothing is written and the field keeps its own Redo (A, B, field Undo to A, a save of A, Redo: B).
	Type(pane, pane.commandView, @"\\B");
	Send(@selector(undo:), pane.commandView);
	Check([[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:@"\\A"], @"the field's own Undo while B is not saved");
	id before = store.storedValue;
	[pane saveAfterPause];
	Check([store.storedValue isEqual:before] && pane.commandView.undoManager.canRedo, @"a save of what is saved writes nothing and keeps the field's Redo");
	Send(@selector(redo:), pane.commandView);
	Check([[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:@"\\B"] && [CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\A"], @"Redo is the field's: B, not saved");
	Send(@selector(undo:), pane.commandView);
	Check([[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:@"\\A"] && [CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\A"], @"Undo before B is saved is the field's");
	Send(@selector(redo:), pane.commandView);
	[pane saveAfterPause];
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\B"], @"B saved");
	Send(@selector(undo:), pane.commandView);
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\A"], @"Undo after B is saved takes the save back");
	// Redo while typing stays in the field: what is typed is kept and the pane's Redo is not used.
	Type(pane, pane.commandView, @"\\E");
	Send(@selector(redo:), pane.commandView);
	Check([[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:@"\\E"] && [CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\A"] && pane.canRedo,
		  @"Redo while typing keeps what is typed and leaves the pane's Redo");
	[pane saveAfterPause];
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\E"] && !pane.canRedo, @"saved, the new change ends the pane's Redo");

	// Undo while text is composed stays in the field: the pane takes nothing back.
	[pane.view.window makeFirstResponder:pane.commandView];
	[pane.commandView setMarkedText:@"か" selectedRange:NSMakeRange(1, 0) replacementRange:NSMakeRange(pane.commandView.string.length, 0)];
	id composing = store.storedValue;
	Send(@selector(undo:), pane.commandView);
	Check([store.storedValue isEqual:composing], @"Undo while text is composed takes nothing back in the pane");
	[pane.commandView unmarkText];
	[pane commitPendingEdit];
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\Eか"], @"what was composed is saved once");

	// Typing, then a move: the typing is saved first, so the first Undo takes the move back, the second the typing.
	Type(pane, pane.commandView, @"\\C");
	[pane moveShapeAtIndex:0 toIndex:1];
	TSLaTeXPanelButton *moved = [store buttonWithIdentifier:@"Symbols.52"];
	Check([moved.shapes[1].identifier isEqual:@"Symbols.52/emptyset"] && [moved.shapes[1].command isEqual:@"\\C"], @"a move saves what is typed first");
	[pane undo:nil];
	moved = [store buttonWithIdentifier:@"Symbols.52"];
	Check([moved.shapes[0].identifier isEqual:@"Symbols.52/emptyset"] && [moved.shapes[0].command isEqual:@"\\C"], @"the first Undo takes the move back");
	[pane undo:nil];
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\Eか"], @"the second Undo takes the typing back");

	// A choice made on the panel is a change from elsewhere: the pane's records go.
	[pane selectShape:@"Symbols.52/emptyset"];
	Type(pane, pane.commandView, @"\\D");
	[pane saveAfterPause];
	Check(pane.canUndo, @"a record to take back");
	[store chooseShape:@"Symbols.52/emptyset" ofButton:@"Symbols.52"];
	Check(!pane.canUndo && !pane.canRedo, @"a shape chosen on the panel clears the pane's records");

	// Duplicate a shape: right after it, a new identifier, its command, the choice unchanged, and chosen in the list.
	[pane selectShape:@"Symbols.52/emptyset"];
	NSString *chosen = [store buttonWithIdentifier:@"Symbols.52"].chosenShapeIdentifier;
	[pane duplicateShape:nil];
	TSLaTeXPanelButton *duplicated = [store buttonWithIdentifier:@"Symbols.52"];
	Check(duplicated.shapes.count == 3 && TSLaTeXPanelIsUserIdentifier(duplicated.shapes[1].identifier) && [duplicated.shapes[1].command isEqual:@"\\D"]
		  && duplicated.shapes[1].defaultCommand == nil && [pane.shapeIdentifier isEqual:duplicated.shapes[1].identifier]
		  && (duplicated.chosenShapeIdentifier == chosen || [duplicated.chosenShapeIdentifier isEqual:chosen]), @"Duplicate puts the shape right after its original, chosen in the list");
	[pane removeShape:nil];
	Check([store buttonWithIdentifier:@"Symbols.52"].shapes.count == 2, @"Delete removes the shape chosen");
	[pane resetButton:nil];
	Check(![store hasStoredEntryForButton:@"Symbols.52"], @"Reset Button removes what is stored for the button");

	// The marks as tokens: what is saved comes back as it was, new lines and tabs too.
	NSString *marked = @"a#SEL#\n\tb#INS##PASTE#c";
	Type(pane, pane.commandView, marked);
	[pane commitPendingEdit];
	Check([CommandOf(store, @"Symbols.52", pane.shapeIdentifier) isEqual:marked], @"the marks, new lines and tabs are saved as typed");
	BOOL tokens = NO;
	for (NSUInteger i = 0; i < pane.commandView.textStorage.length; i++)
		tokens = tokens || [pane.commandView.textStorage attribute:NSAttachmentAttributeName atIndex:i effectiveRange:NULL] != nil;
	Check(tokens && [[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:marked], @"the marks show as tokens and read back as text");

	// TeXShop colors the field of the command as the source (commandTextDecorator): what the field shows, tokens
	// too, takes the field's color of text.
	{
		__block NSUInteger decorated = 0;
		TSLaTeXPanelPaneController.commandTextDecorator = ^(NSTextView *view) { decorated++; view.textColor = NSColor.systemOrangeColor; view.backgroundColor = NSColor.blackColor; };
		TSLaTeXPanelPaneController *colored = MakePane(store, defaults, NULL);
		TSLaTeXPanelPaneController.commandTextDecorator = nil;
		[colored showGroup:@"Symbols" button:@"Symbols.52"];
		NSMenuItem *mark = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
		mark.representedObject = @"#SEL#";
		((void (*)(id, SEL, id))objc_msgSend)(colored, NSSelectorFromString(@"insertMark:"), mark);
		BOOL orange = colored.commandView.textStorage.length > 0;
		for (NSUInteger i = 0; i < colored.commandView.textStorage.length; i++)
			orange = orange && [[colored.commandView.textStorage attribute:NSForegroundColorAttributeName atIndex:i effectiveRange:NULL] isEqual:NSColor.systemOrangeColor];
		Check(decorated == 1 && orange, [NSString stringWithFormat:@"the field of the command is colored as TeXShop colors it (%lu, %@)", (unsigned long)decorated, colored.commandView.textStorage]);
	}

	// The search: a list instead of the grid; a result chooses its button in its group.
	[pane setSearchText:@"varnothing"];
	Check(!pane.resultTable.enclosingScrollView.hidden && pane.resultTable.numberOfRows >= 1, @"the search lists the buttons found");
	[pane.resultTable selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
	[NSApp sendAction:pane.resultTable.action to:pane.resultTable.target from:pane.resultTable];
	Check([pane.buttonIdentifier isEqual:@"Symbols.52"] && pane.searchField.stringValue.length == 0, @"a result chooses its button and the search is cleared");
	BOOL found = NO;
	for (TSSettingsSearchEntry *entry in [pane settingsSearchEntries])
		found = found || ([entry.targetIdentifier isEqual:@"latexpanel.button.Symbols.52"] && [entry.text containsString:@"varnothing"]);
	Check(found, @"the settings search finds a button by what a shape inserts");
	Check([pane showSearchTarget:@"latexpanel.button.Greek.3"] && [pane.buttonIdentifier isEqual:@"Greek.3"], @"a result of the settings search chooses its button");

	// The custom buttons: a name field, Add and Delete, up to 30.
	[pane selectGroup:@"Customized"];
	Check(!pane.titleView.enclosingScrollView.hidden && pane.addButtonButton.enabled, @"the custom buttons have a name and can be added");
	while (store.canAddCustomButton)
		[pane addButton:nil];
	Check([store buttonsOfGroup:@"Customized"].count == 30 && !pane.addButtonButton.enabled && pane.grid.emptyPlaceCount == 0, @"30 custom buttons at most: Add cannot be used and no empty place shows");
	NSUInteger count = [store buttonsOfGroup:@"Customized"].count;
	[pane duplicateButton:nil];
	Check([store buttonsOfGroup:@"Customized"].count == count, @"a 31st custom button is not made by Duplicate");
	[pane removeButton:nil];
	Check([store buttonsOfGroup:@"Customized"].count == 29 && pane.addButtonButton.enabled, @"Delete makes room again");
	Type(pane, pane.titleView, @"Named");
	[pane commitPendingEdit];
	Check([[store buttonWithIdentifier:pane.buttonIdentifier].explicitTitle isEqual:@"Named"], @"the name of a custom button is saved");

	// Export and Import through the panels given, Undo of an Import.
	NSURL *file = [NSURL fileURLWithPath:[Work stringByAppendingPathComponent:@"buttons.plist"]];
	pane.savePanelPresenter = ^(NSSavePanel *panel, void (^completion)(NSURL *)) { completion(file); };
	[pane exportButtons:nil];
	Check([NSFileManager.defaultManager fileExistsAtPath:file.path], @"Export writes the file chosen");
	id exported = store.storedValue;
	[pane resetAllButtons:nil];
	Check([store buttonsOfGroup:@"Customized"].count == 12, @"Reset All brings back the 12 custom buttons");
	pane.openPanelPresenter = ^(NSOpenPanel *panel, void (^completion)(NSURL *)) { completion(file); };
	[pane importButtons:nil];
	Check([store buttonsOfGroup:@"Customized"].count == 29, @"Import brings back what was exported");
	[pane undo:nil];
	Check([store buttonsOfGroup:@"Customized"].count == 12, @"Undo takes the Import back");
	[pane redo:nil];
	Check([store.storedValue[@"Custom"] isEqual:exported[@"Custom"]], @"Redo imports again");

	// A value of a newer version: read only, with a note; Import and Reset All can still be used.
	[pane selectGroup:@"Symbols"];
	[pane selectButton:@"Symbols.52"];
	Type(pane, pane.commandView, @"\\pending");
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @99};
	[store takeInStoredValue];
	Check(store.readOnly && !pane.noteField.hidden && pane.noteField.stringValue.length, @"a newer value shows the note");
	Check(!pane.commandView.isEditable && !pane.exportButton.enabled && pane.importButton.enabled && pane.resetAllButton.enabled && !pane.addShapeButton.enabled,
		  @"read only: nothing can be edited or exported; Import and Reset All can be used");
	Check(!pane.canUndo && !pane.canRedo && ![[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:@"\\pending"], @"what was typed and the records are dropped");
	[pane resetAllButtons:nil];
	Check(!store.readOnly && !pane.canUndo && pane.commandView.isEditable, @"Reset All leaves the read-only state and cannot be undone");

	// More than 30 custom buttons stored: the 31st is not shown; asked for, its group shows with nothing chosen.
	NSMutableArray *custom = [NSMutableArray array];
	for (NSInteger i = 0; i < 31; i++)
		[custom addObject:@{@"ID": [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012ld", (long)i + 1],
							@"Shapes": @[Shape([NSString stringWithFormat:@"u:00000000-0000-0000-0001-%012ld", (long)i + 1], [NSString stringWithFormat:@"\\c%ld", (long)i])]}];
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": custom};
	[store takeInStoredValue];
	Check(![pane showGroup:nil button:@"u:00000000-0000-0000-0000-000000000031"] && [pane.group isEqual:@"Customized"] && pane.buttonIdentifier == nil,
		  @"the 31st custom button shows its group only");
	Check([pane showGroup:nil button:@"u:00000000-0000-0000-0000-000000000030"] && [pane.buttonIdentifier isEqual:@"u:00000000-0000-0000-0000-000000000030"], @"the 30th is chosen");

	// What Export cannot write: for each place, the way that loses the fewest changes.
	__block NSString *advice = nil;
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { advice = alert.informativeText; completion(NSAlertFirstButtonReturn); };
	NSString *(^exportAdvice)(void) = ^NSString *{ advice = nil; [pane exportButtons:nil]; return advice; };
	NSString *limit = exportAdvice();
	Check([limit hasPrefix:@"Delete custom buttons until there are no more than 30"] && [limit containsString:@"Custom (31 > 30)"], @"31 custom buttons: delete to 30, or Reset All");
	[pane removeButton:nil];
	Check(exportAdvice() == nil, @"one deleted, the buttons can be exported");
	NSString *user = @"u:00000000-0000-0000-0000-0000000000aa";
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": user, @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-0000000000aa", @"\\x")]}, @{@"ID": user, @"Shapes": @42}]};
	[store takeInStoredValue];
	Check([exportAdvice() hasPrefix:@"Delete the button: Custom[1].Shapes"], @"a custom button's duplicate not shown: delete the button");
	[pane showGroup:nil button:user];
	[pane removeButton:nil];
	Check(exportAdvice() == nil, @"the button deleted with its duplicate, the buttons can be exported");
	[pane undo:nil];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] count] == 2, @"Undo brings the button back with its duplicate");
	// 31 buttons, the first with a repeat not shown at the end: deleting the first leaves 30, and only that is advised.
	NSMutableArray *thirtyOne = [custom mutableCopy];
	[thirtyOne addObject:@{@"ID": @"u:00000000-0000-0000-0000-000000000001", @"Shapes": @42}];
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": thirtyOne};
	[store takeInStoredValue];
	Check([exportAdvice() isEqual:@"Delete the button: Custom[31].Shapes (u:00000000-0000-0000-0000-000000000001)"],
		  [NSString stringWithFormat:@"31 buttons, the first with a repeat: only deleting it is advised: %@", advice]);
	[pane showGroup:nil button:@"u:00000000-0000-0000-0000-000000000001"];
	[pane removeButton:nil];
	Check(exportAdvice() == nil, @"the first deleted as advised, the buttons can be exported");
	[pane redo:nil];
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": @"Customized.1", @"Shapes": @[@{@"ID": @"Customized.1/subsection"}, @{@"ID": @"Customized.1/subsection", @"Command": @42}]}]};
	[store takeInStoredValue];
	Check([Catalog defaultButtonWithIdentifier:@"Customized.1"].shapes.count == 1 && [exportAdvice() isEqual:@"Delete the button: Custom[0].Shapes (Customized.1/subsection) (Customized.1)"],
		  [NSString stringWithFormat:@"a duplicate shape in one of the 12 custom buttons with one shape (Customized.1): delete the button: %@", advice]);
	[pane showGroup:nil button:@"Customized.1"];
	[pane removeButton:nil];
	Check(exportAdvice() == nil, @"Customized.1 deleted, the buttons can be exported");
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[@{@"ID": @"Symbols.52/emptyset"}, @{@"ID": @"Symbols.52/emptyset", @"Command": @42}, Shape(@"Symbols.52/varnothing", @"\\vn")]},
		@"Greek.3": @{@"Chosen": @"Greek.3/delta"}}};
	[store takeInStoredValue];
	Check([exportAdvice() isEqual:@"Delete the shape: Buttons.Symbols.52.Shapes (Symbols.52/emptyset)"], @"a duplicate not shown in Symbols.52 with two shapes: delete the shape");
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane selectShape:@"Symbols.52/emptyset"];
	[pane removeShape:nil];
	Check(exportAdvice() == nil && [CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing") isEqual:@"\\vn"] && [store hasStoredEntryForButton:@"Greek.3"],
		  @"the shape deleted with its duplicate, the buttons can be exported and the other changes stay");
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[@{@"ID": @"Symbols.52/emptyset"}, @{@"ID": @"Symbols.52/emptyset", @"Command": @42}], @"Removed": @[@"Symbols.52/varnothing"]}}};
	[store takeInStoredValue];
	Check([exportAdvice() isEqual:@"Choose Reset All to Defaults…: Buttons.Symbols.52.Shapes (Symbols.52/emptyset)"], @"a duplicate not shown in Symbols.52 with one shape: Reset All only");
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[@{@"ID": @"Symbols.52/emptyset", @"Command": @42}], @"Chosen": @5}}};
	[store takeInStoredValue];
	Check([exportAdvice() isEqual:@"Choose Reset Button to Default for: Buttons.Symbols.52.Chosen, Buttons.Symbols.52.Shapes"] || [advice isEqual:@"Choose Reset Button to Default for: Buttons.Symbols.52.Shapes, Buttons.Symbols.52.Chosen"],
		  @"what Symbols.52 shows: Reset Button to Default");
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane resetButton:nil];
	Check(exportAdvice() == nil, @"Symbols.52 reset, the buttons can be exported");

	// Reset Button that removes a repeat the button does not show: asked as Reset All is, kept in the backups first,
	// and undone to the stored value as it was.
	NSString *mine = @"u:00000000-0000-0000-0002-0000000000b1";
	NSDictionary *withRepeat = @{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[@{@"ID": @"Symbols.52/emptyset"}, Shape(mine, @"\\u"),
		@{@"ID": mine, @"Command": @"backup literal", @"FutureStyle": @"keep"}]}}};
	defaults.values[TSLaTeXPanelButtonsKey] = withRepeat;
	[store takeInStoredValue];
	NSString *backups = store.backupFolder.path;
	NSUInteger backupsBefore = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:backups error:NULL] count];
	__block NSString *question = nil;
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { question = alert.messageText; advice = alert.informativeText; completion(NSAlertSecondButtonReturn); };
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane resetButton:nil];
	Check([question isEqual:@"Reset this LaTeX Panel button to its default?"] && [advice containsString:@"Items the LaTeX Panel does not show that are removed: 1."] && ![advice containsString:@"another version"]
		  && [advice containsString:@"The present settings are saved in"] && ![advice containsString:@"Buttons that change"]
		  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:withRepeat],
		  [NSString stringWithFormat:@"Reset Button that removes a repeat asks first; cancelled, nothing changes: %@ / %@", question, advice]);
	// Reset All tells the same line (fourth audit 05).
	question = advice = nil;
	[pane resetAllButtons:nil];
	Check([question isEqual:@"Reset all LaTeX Panel buttons to their defaults?"] && [advice containsString:@"Items the LaTeX Panel does not show that are removed: "]
		  && ![advice containsString:@"another version"] && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:withRepeat],
		  [NSString stringWithFormat:@"Reset All tells what the panel does not show and goes, not who made it: %@ / %@", question, advice]);
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { question = alert.messageText; advice = alert.informativeText; completion(NSAlertFirstButtonReturn); };
	[pane resetButton:nil];
	Check(![store hasStoredEntryForButton:@"Symbols.52"] && [[NSFileManager.defaultManager contentsOfDirectoryAtPath:backups error:NULL] count] == backupsBefore + 1,
		  @"confirmed, the stored value is in the backups and the button is reset");
	[pane undo:nil];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] isEqual:withRepeat[@"Buttons"]], @"Undo brings back the stored buttons with the repeat");
	// Changes only: no question.
	question = nil;
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[Shape(@"Symbols.52/emptyset", @"\\e")]}}};
	[store takeInStoredValue];
	[pane resetButton:nil];
	Check(question == nil && ![store hasStoredEntryForButton:@"Symbols.52"], @"Reset Button of changes only asks nothing");
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { advice = alert.informativeText; completion(NSAlertFirstButtonReturn); };
	// A repeat not shown of a shape of the user's, in a button TeXShop comes with that shows that shape alone: Reset
	// Button takes it away with the shape (asked, kept in the backups), so that is advised and not Reset All, and the
	// change of another button stays (thirteenth audit 01).
	NSString *repeated = @"u:00000000-0000-0000-0000-000000000003";
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{
		@"Symbols.52": @{@"Removed": @[@"Symbols.52/emptyset", @"Symbols.52/varnothing"], @"Shapes": @[Shape(repeated, @"custom-one"), @{@"ID": repeated, @"Command": @42}]},
		@"Symbols.8": @{@"Shapes": @[Shape(@"Symbols.8/cdots", @"\\cdotp")]}}};
	[store takeInStoredValue];
	NSString *repeatAdvice = exportAdvice();
	Check([repeatAdvice isEqual:[NSString stringWithFormat:@"Choose Reset Button to Default for: Buttons.Symbols.52.Shapes (%@)", repeated]],
		  [NSString stringWithFormat:@"a repeat of the user's only shape of Symbols.52: Reset Button, not Reset All: %@", repeatAdvice]);
	backupsBefore = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:backups error:NULL] count];
	question = nil;
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { question = alert.messageText; advice = alert.informativeText; completion(NSAlertFirstButtonReturn); };
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane resetButton:nil];
	Check([question isEqual:@"Reset this LaTeX Panel button to its default?"] && ![store hasStoredEntryForButton:@"Symbols.52"]
		  && [[NSFileManager.defaultManager contentsOfDirectoryAtPath:backups error:NULL] count] == backupsBefore + 1,
		  [NSString stringWithFormat:@"Reset Button as advised asks first and keeps the stored value in the backups: %@", question]);
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { advice = alert.informativeText; completion(NSAlertFirstButtonReturn); };
	Check(exportAdvice() == nil && [CommandOf(store, @"Symbols.8", @"Symbols.8/cdots") isEqual:@"\\cdotp"],
		  @"Symbols.52 reset as advised, the buttons can be exported and the change of Symbols.8 stays");

	// A Buttons that is not a dictionary: those buttons cannot be changed one by one, the custom ones can; a shape
	// chosen on the panel is inserted and neither kept nor shown, and the pane keeps its records.
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @42};
	[store takeInStoredValue];
	[pane showGroup:@"Customized" button:@"Customized.1"];
	Check(pane.titleView.isEditable && pane.addButtonButton.enabled && pane.noteField.hidden, @"Buttons broken: the custom buttons can be changed");
	Type(pane, pane.titleView, @"Kept");
	[pane commitPendingEdit];
	Check([[store buttonWithIdentifier:@"Customized.1"].explicitTitle isEqual:@"Kept"] && [defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] isEqual:@42] && pane.canUndo,
		  @"a custom button changed, Buttons is left as it is");
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	Check(!pane.commandView.isEditable && !pane.addShapeButton.enabled && !pane.removeShapeButton.enabled && !pane.resetButtonButton.enabled
		  && !pane.noteField.hidden && [pane.noteField.stringValue hasSuffix:@"Reset All to Defaults…"] && pane.resetAllButton.enabled,
		  @"Buttons broken: Symbols cannot be changed, and the note tells Reset All");
	id broken = defaults.values[TSLaTeXPanelButtonsKey];
	Check([store chooseShape:@"Symbols.52/varnothing" ofButton:@"Symbols.52"] == TSLaTeXPanelChoiceNotSaved && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:broken]
		  && [store buttonWithIdentifier:@"Symbols.52"].chosenShapeIdentifier == nil && pane.canUndo, @"a shape chosen in Symbols is not kept, not shown, and the pane keeps its records");
	Check(![store modifyButton:@"Symbols.52" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) { return [b buttonWithChosenShapeIdentifier:@"Symbols.52/varnothing"]; }]
		  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:broken], @"nothing writes into a Buttons that is not a dictionary");
	NSMutableArray *many = [NSMutableArray array];
	for (NSInteger i = 0; i < 31; i++)
		[many addObject:@{@"ID": [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012ld", (long)i + 1]}];
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @42, @"Custom": many};
	[store takeInStoredValue];
	Check([exportAdvice() isEqual:@"Choose Reset All to Defaults…: Buttons, Custom (31 > 30)"], @"a place only Reset All puts right: Reset All only, for every place");
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @"x"};
	[store takeInStoredValue];
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	Check(pane.commandView.isEditable && pane.noteField.hidden, @"Custom broken: Symbols can be changed");
	[pane showGroup:@"Customized" button:nil];
	Check(!pane.addButtonButton.enabled && !pane.noteField.hidden, @"Custom broken: no custom button can be added");
	[pane resetAllButtons:nil];
	Check([store canChangeGroup:@"Customized"] && [store canChangeGroup:@"Symbols"], @"Reset All makes every group changeable again");

	// The search of the whole settings is made from the catalog and the names of the groups, never from the user's
	// values; a button deleted is found too and shows its group.
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[], @"Buttons": @{@"Symbols.52": @{@"Shapes": @[Shape(@"Symbols.52/emptyset", @"privateSnippet")]}}};
	[store takeInStoredValue];
	BOOL userValue = NO, section = NO, greek = NO;
	for (TSSettingsSearchEntry *entry in [pane settingsSearchEntries]) {
		userValue = userValue || [entry.text containsString:@"privateSnippet"];
		section = section || ([entry.targetIdentifier isEqual:@"latexpanel.button.Customized.0"] && [entry.text isEqual:@"\\section"]);
		greek = greek || ([entry.targetIdentifier isEqual:@"latexpanel.group.Greek"] && [entry.text isEqual:[Catalog titleOfGroup:@"Greek" language:Catalog.currentLanguage]]);
	}
	Check(!userValue && section && greek, @"the settings search has the catalog's commands and the groups' names, not the user's values");
	[pane showGroup:@"Math" button:@"Math.0"];
	Check(![pane showSearchTarget:@"latexpanel.button.Customized.0"] && [pane.group isEqual:@"Customized"] && pane.buttonIdentifier == nil,
		  @"a button deleted, found by the settings search, shows its group only");
	Check([pane showSearchTarget:@"latexpanel.group.Greek"] && [pane.group isEqual:@"Greek"], @"a group found by the settings search is shown");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];

	// Equal items and shapes are equal both ways, with no picture as nil or as an empty name.
	TSLaTeXPanelGridItem *a = [[TSLaTeXPanelGridItem alloc] initWithIdentifier:@"Symbols.52" title:@"x" pictureName:nil accessibilityLabel:@"x" changed:NO shapeCount:1 enabled:YES];
	TSLaTeXPanelGridItem *b = [[TSLaTeXPanelGridItem alloc] initWithIdentifier:@"Symbols.52" title:@"x" pictureName:@"" accessibilityLabel:@"x" changed:NO shapeCount:1 enabled:YES];
	TSLaTeXPanelShape *c = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"Symbols.52/x" command:@"x" defaultCommand:nil pictureName:nil];
	TSLaTeXPanelShape *d = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"Symbols.52/x" command:@"x" defaultCommand:nil pictureName:@""];
	Check([a isEqual:b] && [b isEqual:a] && a.hash == b.hash && [c isEqual:d] && [d isEqual:c], @"equal items and shapes are equal both ways");

	// VoiceOver tells as many shapes as the list shows, drafts too; the chevron goes by the usable ones (06 of the
	// second audit): two, one, a draft among two, none.
	[pane selectGroup:@"Symbols"];
	NSString *single = nil;
	for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:@"Symbols"])
		if (single == nil && button.shapes.count == 1)
			single = button.identifier;
	Check(single != nil && [[[pane.grid cellOfButton:@"Symbols.52"] accessibilityValue] isEqual:@"2 shapes"] && [[[pane.grid cellOfButton:single] accessibilityValue] isEqual:@"1 shape"],
		  [NSString stringWithFormat:@"the grid tells 2 shapes and 1 shape (%@, %@ %@)", [[pane.grid cellOfButton:@"Symbols.52"] accessibilityValue], single, [[pane.grid cellOfButton:single ?: @""] accessibilityValue]]);
	NSString *empty = @"u:00000000-0000-0000-0000-0000000000AA";
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[Shape(@"Symbols.52/emptyset", @"")]}}, @"Custom": @[@{@"ID": empty, @"Title": @"E", @"Shapes": @[]}]};
	[store takeInStoredValue];
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	TSLaTeXPanelGridCell *drafted = [pane.grid cellOfButton:@"Symbols.52"];
	Check(pane.shapeTable.numberOfRows == 2 && drafted.item.shapeCount == 1 && [[drafted accessibilityValue] containsString:@"2 shapes"],
		  [NSString stringWithFormat:@"a draft among two shapes: no chevron, still 2 shapes told (%@)", [drafted accessibilityValue]]);
	[pane showGroup:@"Customized" button:empty];
	Check(pane.shapeTable.numberOfRows == 0 && [[[pane.grid cellOfButton:empty] accessibilityValue] containsString:@"0 shapes"],
		  [NSString stringWithFormat:@"a button of the user's with no shape tells 0 shapes (%@)", [[pane.grid cellOfButton:empty] accessibilityValue]]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// A row of a shape with no picture shows the shape's title, beside the first line of its command; a draft shows
	// the word for empty only (seventh audit 02).
	{
		NSString *draft = @"u:00000000-0000-0000-0000-0000000000AB";
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes":
			@[Shape(@"Symbols.52/emptyset", @"\n\\auditFace"), @{@"ID": @"Symbols.52/varnothing"}, Shape(draft, @"")]}}};
		[store takeInStoredValue];
		[pane showGroup:@"Symbols" button:@"Symbols.52"];
		id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
		NSTableCellView *(^row)(NSInteger) = ^NSTableCellView *(NSInteger index) {
			return (NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:index];
		};
		NSTableCellView *blankFirst = row(0), *pictured = row(1), *empty = row(2);
		NSTextField *blankTitle = [blankFirst valueForKey:@"title"], *picturedTitle = [pictured valueForKey:@"title"], *emptyTitle = [empty valueForKey:@"title"];
		Check(pane.shapeTable.numberOfRows == 3 && !blankTitle.hidden && [blankTitle.stringValue isEqual:@"\\auditFace"]
			  && [((NSImageView *)[blankFirst valueForKey:@"picture"]) isHidden] && blankFirst.textField.stringValue.length == 0,
			  [NSString stringWithFormat:@"seventh 02: a command beginning with an empty line shows its title (%@ | %@)", blankTitle.stringValue, blankFirst.textField.stringValue]);
		Check(picturedTitle.hidden && ![((NSImageView *)[pictured valueForKey:@"picture"]) isHidden] && [pictured.textField.stringValue isEqual:@"\\varnothing "],
			  [NSString stringWithFormat:@"seventh 02: a shape with its picture shows no title (%@)", picturedTitle.stringValue]);
		Check(emptyTitle.hidden && [empty.textField.stringValue isEqual:NSLocalizedString(@"(Empty)", @"")] && empty.textField.textColor == NSColor.tertiaryLabelColor,
			  [NSString stringWithFormat:@"seventh 02: a draft shows the word for empty, dimmed (%@ | %@)", emptyTitle.stringValue, empty.textField.stringValue]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// The search in the pane finds a button by a command it came with whose shape is removed (seventh audit 01).
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[@{@"ID": @"Symbols.52/emptyset"}], @"Removed": @[@"Symbols.52/varnothing"]}}};
	[store takeInStoredValue];
	[pane selectGroup:@"Greek"];
	[pane setSearchText:@"varnothing"];
	{
		NSInteger index = -1;
		for (NSInteger i = 0; i < pane.resultTable.numberOfRows; i++) {
			NSDictionary *result = [[pane valueForKey:@"results"] objectAtIndex:(NSUInteger)i];
			if (index < 0 && [result[@"Button"] isEqual:@"Symbols.52"])
				index = i;
		}
		Check(index >= 0, @"seventh 01: the search finds Symbols.52 by \\varnothing removed");
		if (index >= 0) {
			[pane.resultTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)index] byExtendingSelection:NO];
			[NSApp sendAction:pane.resultTable.action to:pane.resultTable.target from:pane.resultTable];
		}
		Check([pane.group isEqual:@"Symbols"] && [pane.buttonIdentifier isEqual:@"Symbols.52"] && pane.searchField.stringValue.length == 0,
			  [NSString stringWithFormat:@"seventh 01: the result chooses Symbols.52 (%@ %@)", pane.group, pane.buttonIdentifier]);
	}
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// A row of the search in the pane shows the group, the picture of the button or else its title, and its command
	// apart, the marks as written (eighth audit 01).
	{
		id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
		NSTableCellView *(^resultRow)(NSString *) = ^NSTableCellView *(NSString *button) {
			for (NSInteger i = 0; i < pane.resultTable.numberOfRows; i++)
				if ([[[pane valueForKey:@"results"] objectAtIndex:(NSUInteger)i][@"Button"] isEqual:button])
					return (NSTableCellView *)[rows tableView:pane.resultTable viewForTableColumn:pane.resultTable.tableColumns.firstObject row:i];
			return nil;
		};
		[pane setSearchText:@"emptyset"];
		NSTableCellView *found = resultRow(@"Symbols.52");
		NSImageView *picture = [found valueForKey:@"picture"];
		NSTextField *title = [found valueForKey:@"title"], *command = [found valueForKey:@"command"], *groupName = [found valueForKey:@"groupName"];
		Check(found != nil && !picture.hidden && [picture.image.name isEqual:@"m7"] && title.hidden && [TextOfDisplay(command.attributedStringValue) isEqual:@"\\emptyset "]
			  && [groupName.stringValue isEqual:[store.catalog titleOfGroup:@"Symbols" language:nil]] && [picture.accessibilityLabel isEqual:@"\\emptyset"],
			  [NSString stringWithFormat:@"eighth 01: the result of \\emptyset shows m7 and its command (%@ | %@ | %@)", picture.image.name, title.stringValue, command.stringValue]);
		double light = picture.image != nil ? InkLuminance(picture.image, NSAppearanceNameAqua) : -1;
		double dark = picture.image != nil ? InkLuminance(picture.image, NSAppearanceNameDarkAqua) : -1;
		Check(light >= 0 && light < 0.2 && dark > 0.6, [NSString stringWithFormat:@"eighth 01: the picture of the result is dark in light and light in dark (%.2f, %.2f)", light, dark]);

		NSString *custom = @"u:00000000-0000-0000-0000-0000000000C1";
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Title": @"Audit custom title",
			@"Shapes": @[Shape(@"u:00000000-0000-0000-0000-0000000000C2", @"#INS#")]}]};
		[store takeInStoredValue];
		[pane setSearchText:@"#INS#"];
		found = resultRow(custom);
		picture = [found valueForKey:@"picture"];
		title = [found valueForKey:@"title"];
		command = [found valueForKey:@"command"];
		// The command as the field shows it: the mark as a token, read back as written (§3.6).
		Check(found != nil && picture.hidden && !title.hidden && [title.stringValue isEqual:@"Audit custom title"] && [TextOfDisplay(command.attributedStringValue) isEqual:@"#INS#"]
			  && TokenCount(command.attributedStringValue) == 1,
			  [NSString stringWithFormat:@"eighth 01: the result of a custom button of a mark alone shows its title and the mark as a token (%@ | %@)", title.stringValue, TextOfDisplay(command.attributedStringValue)]);
		[pane setSearchText:@""];
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// The radio buttons of shapes of marks alone are named by their marks, each its own; a draft is named Draft
	// (eighth audit 02).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000D1";
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000D2", @"#INS#"), Shape(@"u:00000000-0000-0000-0000-0000000000D3", @"#SEL#"),
			Shape(@"u:00000000-0000-0000-0000-0000000000D4", @"")]}]};
		[store takeInStoredValue];
		[pane showGroup:@"Customized" button:custom];
		id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
		NSButton *(^radio)(NSInteger) = ^NSButton *(NSInteger index) {
			return [(NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:index] valueForKey:@"radio"];
		};
		NSTextField *(^titleOfRow)(NSInteger) = ^NSTextField *(NSInteger index) {
			return [(NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:index] valueForKey:@"title"];
		};
		NSButton *ins = radio(0), *sel = radio(1), *draft = radio(2);
		Check(pane.shapeTable.numberOfRows == 3 && ins.enabled && sel.enabled && [ins.accessibilityLabel isEqual:@"#INS#"] && [sel.accessibilityLabel isEqual:@"#SEL#"]
			  && [titleOfRow(0).stringValue isEqual:ins.accessibilityLabel] && [titleOfRow(1).stringValue isEqual:sel.accessibilityLabel],
			  [NSString stringWithFormat:@"eighth 02: the radio buttons of #INS# and #SEL# are named apart, as their titles (%@ | %@)", ins.accessibilityLabel, sel.accessibilityLabel]);
		Check(!draft.enabled && [draft.accessibilityLabel isEqual:NSLocalizedString(@"Draft", @"")],
			  [NSString stringWithFormat:@"eighth 02: a draft is named Draft (%@)", draft.accessibilityLabel]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// Blank shapes are named by the word for blank, two of them apart by their places; a draft is named Draft (ninth
	// audit 01).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000E1";
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000E2", @" "), Shape(@"u:00000000-0000-0000-0000-0000000000E3", @"\t"),
			Shape(@"u:00000000-0000-0000-0000-0000000000E4", @"")]}]};
		[store takeInStoredValue];
		[pane showGroup:@"Customized" button:custom];
		id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
		NSButton *(^radio)(NSInteger) = ^NSButton *(NSInteger index) {
			return [(NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:index] valueForKey:@"radio"];
		};
		NSButton *space = radio(0), *tab = radio(1), *draft = radio(2);
		NSString *blank = NSLocalizedString(@"(Blank)", @"");
		NSString *first = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), blank, 1UL];
		NSString *second = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), blank, 2UL];
		Check(pane.shapeTable.numberOfRows == 3 && space.enabled && tab.enabled && [space.accessibilityLabel isEqual:first]
			  && [tab.accessibilityLabel isEqual:second] && ![first isEqual:second] && [first hasPrefix:blank],
			  [NSString stringWithFormat:@"ninth 01: the radio buttons of a space and a tab are named blank, apart (%@ | %@)", space.accessibilityLabel, tab.accessibilityLabel]);
		Check(!draft.enabled && [draft.accessibilityLabel isEqual:NSLocalizedString(@"Draft", @"")],
			  [NSString stringWithFormat:@"ninth 01: a draft is named Draft (%@)", draft.accessibilityLabel]);
		// One blank shape alone is named blank, with no place.
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000E2", @" "), Shape(@"u:00000000-0000-0000-0000-0000000000E3", @"x")]}]};
		[store takeInStoredValue];
		[pane showGroup:@"Customized" button:custom];
		Check([radio(0).accessibilityLabel isEqual:blank] && [radio(1).accessibilityLabel isEqual:@"x"],
			  [NSString stringWithFormat:@"ninth 01: a blank shape no other shares its name with is named blank (%@ | %@)", radio(0).accessibilityLabel, radio(1).accessibilityLabel]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// A long or many-line shape is named by its title (rule iv), and names the same once cut are told apart by their
	// places (ninth audit 01).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000E5";
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000E6", @"abcdefghijklX#INS#"), Shape(@"u:00000000-0000-0000-0000-0000000000E7", @"abcdefghijklY"),
			Shape(@"u:00000000-0000-0000-0000-0000000000E8", @"\n  first line  \nsecond line")]}]};
		[store takeInStoredValue];
		[pane showGroup:@"Customized" button:custom];
		id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
		NSButton *(^radio)(NSInteger) = ^NSButton *(NSInteger index) {
			return [(NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:index] valueForKey:@"radio"];
		};
		NSString *cut = TSLaTeXPanelTextTitle(@"abcdefghijklY");
		NSString *first = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), cut, 1UL];
		NSString *second = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), cut, 2UL];
		Check([cut isEqual:@"abcdefghijkl…"] && [radio(0).accessibilityLabel isEqual:first] && [radio(1).accessibilityLabel isEqual:second]
			  && [radio(2).accessibilityLabel isEqual:@"first line"] && [radio(2).accessibilityLabel isEqual:TSLaTeXPanelTextTitle(@"\n  first line  \nsecond line")],
			  [NSString stringWithFormat:@"ninth 01: the radio buttons of long and many-line shapes are named by their titles (%@ | %@ | %@)",
			   radio(0).accessibilityLabel, radio(1).accessibilityLabel, radio(2).accessibilityLabel]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// A name with a place added that is the name of another shape is told apart again, so the radio buttons of one
	// button are all named differently; a row with no picture shows the title of rule iv, as its radio button is named
	// (tenth audit 01, 02).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000E9";
		NSString *format = NSLocalizedString(@"%@, shape %lu", @"");
		NSString *numbered = [NSString stringWithFormat:format, @"x", 1UL];
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000EA", @"x"), Shape(@"u:00000000-0000-0000-0000-0000000000EB", @"x#INS#"),
			Shape(@"u:00000000-0000-0000-0000-0000000000EC", numbered), Shape(@"u:00000000-0000-0000-0000-0000000000ED", @"\\textbf{X}")]}]};
		[store takeInStoredValue];
		[pane showGroup:@"Customized" button:custom];
		id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
		NSTableCellView *(^row)(NSInteger) = ^NSTableCellView *(NSInteger index) {
			return (NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:index];
		};
		NSMutableArray<NSString *> *labels = [NSMutableArray array], *titles = [NSMutableArray array];
		for (NSInteger index = 0; index < 4; index++) {
			NSTableCellView *cell = row(index);
			[labels addObject:((NSButton *)[cell valueForKey:@"radio"]).accessibilityLabel ?: @""];
			[titles addObject:((NSTextField *)[cell valueForKey:@"title"]).stringValue ?: @""];
		}
		// Named as the panel's menus name them (§3.4, the name of a shape: rules iii and iv), the last by its command.
		NSArray *expected = @[numbered, [NSString stringWithFormat:format, @"x", 2UL], [NSString stringWithFormat:format, numbered, 3UL], @"\\textbf"];
		TSLaTeXPanelButton *shown = [store buttonWithIdentifier:custom];
		NSMutableArray<NSString *> *menuNames = [NSMutableArray array];
		for (TSLaTeXPanelShape *shape in shown.shapes)
			[menuNames addObject:[store.catalog nameOfShape:shape inButton:shown language:pane.language]];
		Check(pane.shapeTable.numberOfRows == 4 && [labels isEqual:expected] && [labels isEqual:menuNames] && [[NSSet setWithArray:labels] count] == 4,
			  [NSString stringWithFormat:@"tenth 01: the radio buttons of x, x#INS# and %@ are all named apart, as the panel's menus name them (%@)", numbered, [labels componentsJoinedByString:@" | "]]);
		Check([titles isEqual:labels], [NSString stringWithFormat:@"tenth 02: a row with no picture shows the name of its shape, as its radio button (%@)", [titles componentsJoinedByString:@" | "]]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// Two shapes that insert the same command are told apart in their rows too, as their radio buttons are (§3.4).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000EE";
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000EF", @"\\textbf{A}"), Shape(@"u:00000000-0000-0000-0000-0000000000F0", @"\\textbf{B}")]}]};
		[store takeInStoredValue];
		[pane showGroup:@"Customized" button:custom];
		id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
		NSMutableArray<NSString *> *labels = [NSMutableArray array], *titles = [NSMutableArray array];
		for (NSInteger index = 0; index < 2; index++) {
			NSTableCellView *cell = (NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:index];
			[labels addObject:((NSButton *)[cell valueForKey:@"radio"]).accessibilityLabel ?: @""];
			[titles addObject:((NSTextField *)[cell valueForKey:@"title"]).stringValue ?: @""];
		}
		NSString *format = NSLocalizedString(@"%@, shape %lu", @"");
		NSArray *expected = @[[NSString stringWithFormat:format, @"\\textbf", 1UL], [NSString stringWithFormat:format, @"\\textbf", 2UL]];
		Check([labels isEqual:expected] && [titles isEqual:labels],
			  [NSString stringWithFormat:@"tenth 02: the rows of two shapes of \\textbf show their names told apart (%@)", [titles componentsJoinedByString:@" | "]]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// Names are told apart with the formats of English and Japanese alike (tenth audit 01).
	for (NSString *format in @[@"%@, shape %lu", @"%@\u3001%lu\u756A\u76EE"]) {
		NSString *numbered = [NSString stringWithFormat:format, @"x", 1UL];
		NSArray<NSString *> *names = TSLaTeXPanelDistinctNames(@[@"x", TSLaTeXPanelShapeName(@"x#INS#"), TSLaTeXPanelShapeName(numbered)], format);
		NSArray *expected = @[numbered, [NSString stringWithFormat:format, @"x", 2UL], [NSString stringWithFormat:format, numbered, 3UL]];
		Check([names isEqual:expected] && [[NSSet setWithArray:names] count] == 3,
			  [NSString stringWithFormat:@"tenth 01: x, x#INS# and %@ are named apart (%@)", numbered, [names componentsJoinedByString:@" | "]]);
		NSArray<NSString *> *blanks = TSLaTeXPanelDistinctNames(@[@"(Blank)", @"(Blank)", @"y"], format);
		Check([blanks isEqual:@[[NSString stringWithFormat:format, @"(Blank)", 1UL], [NSString stringWithFormat:format, @"(Blank)", 2UL], @"y"]],
			  [NSString stringWithFormat:@"tenth 01: two blanks are numbered once, the other name kept (%@)", [blanks componentsJoinedByString:@" | "]]);
	}
	// The Japanese format is the one the app has.
	{
		NSString *strings = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent];
		strings = [[strings stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Resources/Interfaces/ja.lproj/Localizable.strings"];
		NSDictionary *japanese = [NSDictionary dictionaryWithContentsOfFile:strings];
		Check([japanese[@"%@, shape %lu"] isEqual:@"%@\u3001%lu\u756A\u76EE"], [NSString stringWithFormat:@"tenth 01: the Japanese format is %@", japanese[@"%@, shape %lu"]]);
	}

	// The chevron in the color of the cell's text: at least 3:1 to the cell, light and dark, chosen or not (07).
	for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua])
		for (NSNumber *selected in @[@NO, @YES]) {
			double contrast = ChevronContrast(name, selected.boolValue);
			Check(contrast >= 3, [NSString stringWithFormat:@"the chevron stands out %.2f:1 (%@, %@)", contrast, name, selected.boolValue ? @"chosen" : @"not chosen"]);
		}

	// The pane follows the screen as the panel does: a narrower screen makes the cells narrower at once, the button
	// chosen, the place scrolled to and what is typed (with the focus and its selection) kept (fourteenth audit 01).
	{
		[store modifyButton:@"Functions.0" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) {
			return [b buttonWithCommand:@"\\averyveryverylongoperatornameforthecheck" ofShape:@"Functions.0/sin"]; }];
		TSLaTeXPanelLayout.visibleFrameForChecks = [NSValue valueWithRect:NSMakeRect(0, 0, 1440, 900)];
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
		NSString *chosen = [store buttonsOfGroup:@"Customized"][1].identifier;
		[pane showGroup:@"Customized" button:chosen];
		CGFloat wide = NSWidth(pane.grid.cells.firstObject.frame);
		NSScrollView *scroll = pane.grid.enclosingScrollView;
		[scroll.contentView scrollToPoint:NSMakePoint(40, scroll.contentView.bounds.origin.y)];
		[scroll reflectScrolledClipView:scroll.contentView];
		CGFloat scrolled = scroll.contentView.bounds.origin.x;
		NSString *saved = [store buttonWithIdentifier:chosen].displayedShape.command;
		Type(pane, pane.commandView, @"\\typedwhilethescreenchanges");
		[pane.commandView setSelectedRange:NSMakeRange(3, 4)];
		id storedBefore = store.storedValue;
		TSLaTeXPanelLayout.visibleFrameForChecks = [NSValue valueWithRect:NSMakeRect(0, 0, 640, 900)];
		[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
		CGFloat narrow = NSWidth(pane.grid.cells.firstObject.frame);
		CGFloat most = MAX(0, NSWidth(pane.grid.frame) - NSWidth(scroll.contentView.bounds));
		Check(wide > narrow && [pane.group isEqual:@"Customized"] && [pane.buttonIdentifier isEqual:chosen]
			  && [pane.grid cellOfButton:chosen].selected && scroll.contentView.bounds.origin.x == MIN(scrolled, most),
			  [NSString stringWithFormat:@"fourteenth 01: a narrower screen narrows the cells at once (%.0f to %.0f), the button chosen and the place scrolled to kept (%.0f to %.0f)",
			   wide, narrow, scrolled, scroll.contentView.bounds.origin.x]);
		Check([pane.commandView.string isEqual:@"\\typedwhilethescreenchanges"] && pane.view.window.firstResponder == pane.commandView
			  && NSEqualRanges(pane.commandView.selectedRange, NSMakeRange(3, 4)) && [[store buttonWithIdentifier:chosen].displayedShape.command isEqual:saved]
			  && (store.storedValue == storedBefore || [store.storedValue isEqual:storedBefore]),
			  @"fourteenth 01: what is typed is neither saved nor dropped, and keeps the focus and its selection");
		// Reselected, the group has the same cells.
		[pane commitPendingEdit];
		[pane showGroup:@"Customized" button:chosen];
		Check(NSWidth(pane.grid.cells.firstObject.frame) == narrow, @"fourteenth 01: the cells as the group chosen again has them");
		// The window of the pane moving to another screen asks again too; another window does not.
		TSLaTeXPanelLayout.visibleFrameForChecks = [NSValue valueWithRect:NSMakeRect(0, 0, 1440, 900)];
		NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
		other.releasedWhenClosed = NO;
		[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeScreenNotification object:other];
		Check(NSWidth(pane.grid.cells.firstObject.frame) == narrow, @"fourteenth 01: another window changing its screen leaves the cells");
		[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeScreenNotification object:window];
		Check(NSWidth(pane.grid.cells.firstObject.frame) == wide, @"fourteenth 01: the pane's window changing its screen sizes the cells again");
		TSLaTeXPanelLayout.visibleFrameForChecks = nil;
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}
	[window close];
}

// The LaTeX Panel with the pane on the same store: every button saves what is typed first; Edit This Button… and
// the gear ask for Settings, and fail while a sheet is open.
static void CheckPanel(NSString *nib)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelStore *store = TSLaTeXPanelStore.sharedStore;
	NSWindow *paneWindow = nil;
	TSLaTeXPanelPaneController *pane = MakePane(store, defaults, &paneWindow);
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
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane selectShape:@"Symbols.52/emptyset"];
	Type(pane, pane.commandView, @"\\typed");
	[math selectCellWithTag:52];
	[panel putsymbols:math];
	Check([listener.posted.lastObject isEqual:@"\\typed"] && [CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\typed"], @"a press inserts what was typed in the pane, saved first");

	// VoiceOver: Insert, the shapes, Edit This Button…
	NSArray<NSAccessibilityCustomAction *> *actions = [math cellWithTag:52].accessibilityCustomActions;
	Check(actions.count == 4 && [actions[0].name containsString:@"\\typed"] && [actions[3].name hasPrefix:@"Edit This Button"], @"the actions: Insert, the two shapes, Edit This Button…");
	[pane showGroup:@"Greek" button:@"Greek.0"];
	settings.sheetOpen = YES;
	Check(!actions[3].handler() && [pane.buttonIdentifier isEqual:@"Greek.0"], @"Edit This Button… fails while a sheet is open on Settings");
	settings.sheetOpen = NO;
	Check(actions[3].handler() && [pane.buttonIdentifier isEqual:@"Symbols.52"], @"the same action chooses the button when the sheet is closed");
	NSInteger one = 0;
	while (one < 55 && [store buttonOfTag:one inGroup:@"Symbols"].usableShapes.count != 1)
		one++;
	NSArray<NSAccessibilityCustomAction *> *single = [math cellWithTag:one].accessibilityCustomActions;
	Check(single.count == 2, @"a button with one shape has Insert and Edit This Button…");

	// Edit This Button… of a button gone since fails and asks for nothing.
	NSUInteger asked = settings.asked.count;
	NSArray<NSAccessibilityCustomAction *> *custom = [((NSMatrix *)[panel valueForKey:@"custombuttonmatrix"]) cellWithTag:11].accessibilityCustomActions;
	NSMutableArray *list = [NSMutableArray array];
	for (NSInteger i = 0; i < 11; i++) [list addObject:@{@"ID": [NSString stringWithFormat:@"Customized.%ld", (long)i]}];
	[defaults setObject:@{@"Version": @1, @"Custom": list} forKey:TSLaTeXPanelButtonsKey];
	Check(custom.count >= 2 && !custom.lastObject.handler() && settings.asked.count == asked, @"Edit This Button… of a button gone fails and opens nothing");

	// Buttons not a dictionary: a shape chosen with VoiceOver is inserted once; nothing is kept or shown, and the
	// pane keeps its records.
	[defaults setObject:@{@"Version": @1, @"Buttons": @42} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[pane showGroup:@"Customized" button:@"Customized.1"];
	Type(pane, pane.titleView, @"Record");
	[pane commitPendingEdit];
	NSButtonCell *emptyset = [math cellWithTag:52];
	NSString *picture = emptyset.image.name;
	NSArray<NSAccessibilityCustomAction *> *choices = emptyset.accessibilityCustomActions;
	[listener.posted removeAllObjects];
	BOOL done = choices.count == 4 && choices[2].handler();
	Check(done && listener.posted.count == 1 && [listener.posted.lastObject isEqual:@"\\varnothing "] && [emptyset.image.name isEqual:picture]
		  && [[defaults objectForKey:TSLaTeXPanelButtonsKey][@"Buttons"] isEqual:@42] && pane.canUndo,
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
	ClickAt(math, 52, YES, NSEventTypeLeftMouseUp);
	[panel putsymbols:math];
	CurrentFake = nil;
	Check(PoppedMenus == 1 && listener.posted.count == 0, @"the corner of a button with two shapes opens their menu and inserts nothing");
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane selectShape:@"Symbols.52/emptyset"];
	Type(pane, pane.commandView, @"");
	ClickAt(math, 52, YES, NSEventTypeLeftMouseUp);
	[panel putsymbols:math];
	CurrentFake = nil;
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@""] && PoppedMenus == 1 && listener.posted.count == 0,
		  [NSString stringWithFormat:@"the corner, pressed while a shape is emptied, saves it and then neither opens a menu nor inserts (%@)", listener.posted]);
	ClickAt(math, 52, NO, NSEventTypeLeftMouseUp);
	[panel putsymbols:math];
	CurrentFake = nil;
	Check([listener.posted isEqual:@[@"\\varnothing "]], @"the button itself still inserts the shape left");
	// Edit This Button… of the right-click menu and of VoiceOver, taken while the button still has a shape left.
	ClickAt(math, 52, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	NSMenuItem *editLeft = math.menu.itemArray.lastObject;
	NSArray<NSAccessibilityCustomAction *> *leftActions = [math cellWithTag:52].accessibilityCustomActions;
	Check([editLeft.title hasPrefix:@"Edit This Button"] && leftActions.count == 2 && [leftActions.lastObject.name hasPrefix:@"Edit This Button"],
		  [NSString stringWithFormat:@"a button with one shape left: its menu and its actions end with Edit This Button… (%lu actions)", (unsigned long)leftActions.count]);
	// That shape emptied and not saved yet: the action taken before saves it, and then, the button left with drafts
	// only and so not pressable, fails and asks the settings for nothing.
	[pane selectShape:@"Symbols.52/varnothing"];
	Type(pane, pane.commandView, @"");
	asked = settings.asked.count;
	BOOL editDone = leftActions.lastObject.handler();
	Check(!editDone && settings.asked.count == asked && [CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing") isEqual:@""] && listener.posted.count == 1,
		  [NSString stringWithFormat:@"Edit This Button… of VoiceOver on a button left with drafts only once saved fails and asks nothing (%d, %lu asked)",
		   editDone, (unsigned long)(settings.asked.count - asked)]);
	// The button with drafts only: disabled and read by its title as before, with no menu and no VoiceOver action;
	// the item of the menu taken before asks nothing either.
	NSButtonCell *drafts = [math cellWithTag:52];
	BOOL listed = NO;
	for (id child in math.accessibilityChildren)
		listed = listed || [[child accessibilityAttributeValue:NSAccessibilityDescriptionAttribute] isEqual:drafts.accessibilityLabel]
			|| [[child accessibilityLabel] isEqual:drafts.accessibilityLabel];
	Check(!drafts.isEnabled && drafts.isAccessibilityElement && drafts.accessibilityLabel.length > 0 && listed && drafts.accessibilityCustomActions.count == 0,
		  [NSString stringWithFormat:@"a button with drafts only is disabled, read by its title (%@, listed %d) and has no VoiceOver action (%lu)",
		   drafts.accessibilityLabel, listed, (unsigned long)drafts.accessibilityCustomActions.count]);
	// The item of the menu taken before: the shape brought back by Undo and emptied again, not saved yet when it is
	// chosen; choosing it saves that, which leaves drafts only, and asks the settings for nothing.
	[pane undo:nil];
	[pane selectShape:@"Symbols.52/varnothing"];
	Type(pane, pane.commandView, @"");
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing") isEqual:@"\\varnothing "],
		  [NSString stringWithFormat:@"undone, \\varnothing is stored again while its emptying is only typed (%@)", CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing")]);
	[NSApp sendAction:editLeft.action to:editLeft.target from:editLeft];
	Check(settings.asked.count == asked && [CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing") isEqual:@""] && pane.canUndo,
		  @"Edit This Button… of the menu taken before saves what is typed, which leaves drafts only, and asks nothing");
	// A new right-click on a button that saving what is typed leaves with no shape: no menu.
	[pane undo:nil];
	[pane selectShape:@"Symbols.52/varnothing"];
	Type(pane, pane.commandView, @"");
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing") isEqual:@"\\varnothing "],
		  [NSString stringWithFormat:@"undone again, \\varnothing is stored while its emptying is only typed (%@)", CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing")]);
	ClickAt(math, 52, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing") isEqual:@""] && math.menu.numberOfItems == 0 && settings.asked.count == asked,
		  @"a right-click on a button that saving what is typed leaves with no shape saves it and makes no menu");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	ClickAt(math, 52, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	Check(math.menu.numberOfItems == 6, @"a right-click on a button with two shapes: Insert, the shapes, Edit This Button…");
	CurrentFake = nil;

	// A menu item, used, saves what is typed in the settings first and finds its button and shape again by their IDs in
	// the store as it then is: Insert inserts what the button shows then, once; a shape inserts its command then (fifth
	// audit 03).
	void (^use)(NSMenuItem *) = ^(NSMenuItem *item) { [NSApp sendAction:item.action to:item.target from:item]; };
	NSMenuItem *oldInsert = [math.menu itemAtIndex:0], *oldVarnothing = [math.menu itemAtIndex:3];
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane selectShape:@"Symbols.52/emptyset"];
	Type(pane, pane.commandView, @"\\auditPending");
	[listener.posted removeAllObjects];
	use(oldInsert);
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\auditPending"] && [listener.posted isEqual:@[@"\\auditPending"]] && pane.canUndo,
		  [NSString stringWithFormat:@"fifth 03: Insert of a menu made before saves what is typed and inserts it once (%@, %@)",
		   CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset"), listener.posted]);
	[pane selectShape:@"Symbols.52/varnothing"];
	Type(pane, pane.commandView, @"\\auditVar");
	[listener.posted removeAllObjects];
	use(oldVarnothing);
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/varnothing") isEqual:@"\\auditVar"] && [listener.posted isEqual:@[@"\\auditVar"]]
		  && [[store buttonWithIdentifier:@"Symbols.52"].chosenShapeIdentifier isEqual:@"Symbols.52/varnothing"],
		  [NSString stringWithFormat:@"fifth 03: a shape of a menu made before saves what is typed, is kept and inserts it once (%@)", listener.posted]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	ClickAt(math, 52, NO, NSEventTypeRightMouseDown);
	[math.menu.delegate menuNeedsUpdate:math.menu];
	CurrentFake = nil;
	oldInsert = [math.menu itemAtIndex:0];
	NSMenuItem *oldEmptyset = [math.menu itemAtIndex:2];
	LastPoppedMenu = nil;
	ClickAt(math, 52, YES, NSEventTypeLeftMouseUp);
	[panel putsymbols:math];
	CurrentFake = nil;
	NSMenuItem *oldChevronEmptyset = [LastPoppedMenu itemAtIndex:0];
	[defaults setObject:@{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[Shape(@"Symbols.52/emptyset", @"external-new")]}}} forKey:TSLaTeXPanelButtonsKey];
	[listener.posted removeAllObjects];
	use(oldInsert);
	use(oldEmptyset);
	use(oldChevronEmptyset);
	Check([listener.posted isEqual:@[@"external-new", @"external-new", @"external-new"]],
		  [NSString stringWithFormat:@"fifth 03: changed elsewhere after the menus were made, Insert and the shape insert the command now (%@)", listener.posted]);
	[defaults setObject:@{@"Version": @1, @"Buttons": @{@"Symbols.52": @{@"Shapes": @[Shape(@"Symbols.52/emptyset", @"")], @"Removed": @[@"Symbols.52/varnothing"]}}} forKey:TSLaTeXPanelButtonsKey];
	[listener.posted removeAllObjects];
	use(oldInsert);
	use(oldEmptyset);
	Check(listener.posted.count == 0, [NSString stringWithFormat:@"fifth 03: with no usable shape left, Insert and the shape insert nothing (%@)", listener.posted]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	// Moved since, the button of a menu item is found by its ID, not by its place.
	NSMatrix *customs = [panel valueForKey:@"custombuttonmatrix"];
	ClickAt(customs, 0, NO, NSEventTypeRightMouseDown);
	[customs.menu.delegate menuNeedsUpdate:customs.menu];
	CurrentFake = nil;
	NSMenuItem *firstInsert = [customs.menu itemAtIndex:0];
	NSMutableArray<TSLaTeXPanelButton *> *swapped = [[store buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
	NSString *firstCommand = [swapped[0].displayedShape.command copy];
	[swapped exchangeObjectAtIndex:0 withObjectAtIndex:1];
	[store setCustomButtons:swapped];
	[listener.posted removeAllObjects];
	use(firstInsert);
	Check([listener.posted isEqual:@[firstCommand]], [NSString stringWithFormat:@"fifth 03: Insert of a button moved since inserts that button's (%@)", listener.posted]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// Edit This Button… of the right-click menu, used, saves what is typed in the settings first and finds its button
	// again by its ID: the settings show it only when its group still shows it (sixth audit 02).
	ClickAt(customs, 11, NO, NSEventTypeRightMouseDown);
	[customs.menu.delegate menuNeedsUpdate:customs.menu];
	CurrentFake = nil;
	NSMenuItem *editEleven = customs.menu.itemArray.lastObject;
	ClickAt(customs, 0, NO, NSEventTypeRightMouseDown);
	[customs.menu.delegate menuNeedsUpdate:customs.menu];
	CurrentFake = nil;
	NSMenuItem *editFirst = customs.menu.itemArray.lastObject;
	Check([editEleven.title hasPrefix:@"Edit This Button"] && [editFirst.title hasPrefix:@"Edit This Button"], @"sixth 02: the right-click menus end with Edit This Button…");
	// Deleted elsewhere since: nothing is asked and the pane keeps its button.
	NSMutableArray *eleven = [NSMutableArray array];
	for (NSInteger i = 0; i < 11; i++) [eleven addObject:@{@"ID": [NSString stringWithFormat:@"Customized.%ld", (long)i]}];
	[defaults setObject:@{@"Version": @1, @"Custom": eleven} forKey:TSLaTeXPanelButtonsKey];
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	asked = settings.asked.count;
	use(editEleven);
	Check(settings.asked.count == asked && [pane.group isEqual:@"Symbols"] && [pane.buttonIdentifier isEqual:@"Symbols.52"],
		  [NSString stringWithFormat:@"sixth 02: Edit This Button… of a button deleted since asks nothing (%@, %@)", pane.group, pane.buttonIdentifier]);
	// Moved past the 30 shown: nothing is asked either.
	NSMutableArray *past = [NSMutableArray array];
	for (NSUInteger i = 0; i < 30; i++)
		[past addObject:@{@"ID": [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012lu", (unsigned long)(900 + i)],
						  @"Shapes": @[@{@"ID": [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012lu", (unsigned long)(950 + i)], @"Command": @"\\x"}]}];
	[past addObject:@{@"ID": @"Customized.0"}];
	[defaults setObject:@{@"Version": @1, @"Custom": past} forKey:TSLaTeXPanelButtonsKey];
	use(editFirst);
	Check(settings.asked.count == asked && [pane.buttonIdentifier isEqual:@"Symbols.52"],
		  [NSString stringWithFormat:@"sixth 02: Edit This Button… of a button moved past the 30 shown asks nothing (%@)", pane.buttonIdentifier]);
	// Moved within the 30: the settings show it by its ID.
	[defaults setObject:@{@"Version": @1, @"Custom": @[@{@"ID": @"Customized.1"}, @{@"ID": @"Customized.0"}]} forKey:TSLaTeXPanelButtonsKey];
	use(editFirst);
	Check(settings.asked.count == asked + 1 && [pane.buttonIdentifier isEqual:@"Customized.0"],
		  [NSString stringWithFormat:@"sixth 02: Edit This Button… of a button moved shows it (%@)", pane.buttonIdentifier]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	// A sheet open on Settings keeps the pane where it is; what is typed is saved all the same.
	ClickAt(greek, 2, NO, NSEventTypeRightMouseDown);
	[greek.menu.delegate menuNeedsUpdate:greek.menu];
	CurrentFake = nil;
	NSMenuItem *editGreek = greek.menu.itemArray.lastObject;
	NSString *greekButton = [store buttonOfTag:2 inGroup:@"Greek"].identifier;
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane selectShape:@"Symbols.52/emptyset"];
	Type(pane, pane.commandView, @"\\sheetPending");
	settings.sheetOpen = YES;
	asked = settings.asked.count;
	use(editGreek);
	Check([CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset") isEqual:@"\\sheetPending"] && settings.asked.count == asked + 1
		  && [pane.buttonIdentifier isEqual:@"Symbols.52"] && pane.canUndo,
		  [NSString stringWithFormat:@"sixth 02: with a sheet open, Edit This Button… saves what is typed and leaves the pane at its button (%@, %@)",
		   CommandOf(store, @"Symbols.52", @"Symbols.52/emptyset"), pane.buttonIdentifier]);
	settings.sheetOpen = NO;
	use(editGreek);
	Check(greekButton != nil && [pane.buttonIdentifier isEqual:greekButton], [NSString stringWithFormat:@"sixth 02: the sheet closed, the same item shows the button (%@)", pane.buttonIdentifier]);
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// A shape whose command is a mark alone is named by the mark, as the title of the button is (rule iv): in the
	// right-click menu, the chevron's menu and the VoiceOver actions (fourth audit 04).
	TSLaTeXPanelShape *sample = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"Symbols.52/x" command:@"  #INS#\n" defaultCommand:nil pictureName:nil];
	Check([TSLaTeXPanelShapeName(sample.command) isEqual:@"#INS#"] && [TSLaTeXPanelShapeName(@"\\a#SEL#") isEqual:@"\\a"]
		  && [TSLaTeXPanelShapeName(@"#SEL##PASTE#") isEqual:@"#SEL##PASTE#"] && [TSLaTeXPanelShapeName(@"#IN#SEL#S#") isEqual:@"#INS#"]
		  && [TSLaTeXPanelShapeName(@"#SE#INS#L#") isEqual:@"#SEL#"],
		  [NSString stringWithFormat:@"the name of a shape: the marks only when nothing else shows (%@)", TSLaTeXPanelShapeName(sample.command)]);
	for (NSString *mark in @[@"#SEL#", @"#PASTE#", @"#INS#"]) {
		[pane showGroup:@"Symbols" button:@"Symbols.52"];
		[pane selectShape:@"Symbols.52/emptyset"];
		Type(pane, pane.commandView, mark);
		[pane commitPendingEdit];
		NSArray<NSAccessibilityCustomAction *> *named = [math cellWithTag:52].accessibilityCustomActions;
		ClickAt(math, 52, NO, NSEventTypeRightMouseDown);
		[math.menu.delegate menuNeedsUpdate:math.menu];
		CurrentFake = nil;
		NSString *insert = [NSString stringWithFormat:@"Insert “%@”", mark];
		LastPoppedMenu = nil;
		ClickAt(math, 52, YES, NSEventTypeLeftMouseUp);
		[panel putsymbols:math];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		Check(named.count == 4 && [named[0].name isEqual:insert] && [named[1].name isEqual:mark]
			  && math.menu.numberOfItems == 6 && [[math.menu itemAtIndex:0].title isEqual:insert] && [[math.menu itemAtIndex:2].title isEqual:mark]
			  && chevron.numberOfItems == 2 && [[chevron itemAtIndex:0].title isEqual:mark],
			  [NSString stringWithFormat:@"fourth 04: %@ alone is named by itself: actions %@, menu %@, chevron %@", mark,
			   [named valueForKey:@"name"], [math.menu.itemArray valueForKey:@"title"], [chevron.itemArray valueForKey:@"title"]]);
	}
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// Blank shapes of one button are named by the word for blank and their places in the VoiceOver actions, the
	// right-click menu and the chevron's menu (ninth audit 01).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000F1";
		[defaults setObject:@{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000F2", @" "), Shape(@"u:00000000-0000-0000-0000-0000000000F3", @"\t"),
			Shape(@"u:00000000-0000-0000-0000-0000000000F4", @"")]}]} forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		NSMatrix *blanks = [panel valueForKey:@"custombuttonmatrix"];
		NSString *blank = NSLocalizedString(@"(Blank)", @"");
		NSString *first = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), blank, 1UL];
		NSString *second = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), blank, 2UL];
		NSArray<NSAccessibilityCustomAction *> *named = [blanks cellWithTag:0].accessibilityCustomActions;
		ClickAt(blanks, 0, NO, NSEventTypeRightMouseDown);
		[blanks.menu.delegate menuNeedsUpdate:blanks.menu];
		CurrentFake = nil;
		LastPoppedMenu = nil;
		ClickAt(blanks, 0, YES, NSEventTypeLeftMouseUp);
		[panel putcustomized:blanks];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		NSString *insert = [NSString stringWithFormat:NSLocalizedString(@"Insert “%@”", @""), blank];
		Check(named.count == 4 && [named[0].name isEqual:insert] && [named[1].name isEqual:first] && [named[2].name isEqual:second]
			  && blanks.menu.numberOfItems == 6 && [[blanks.menu itemAtIndex:2].title isEqual:first] && [[blanks.menu itemAtIndex:3].title isEqual:second]
			  && chevron.numberOfItems == 2 && [[chevron itemAtIndex:0].title isEqual:first] && [[chevron itemAtIndex:1].title isEqual:second],
			  [NSString stringWithFormat:@"ninth 01: a space and a tab are blank, apart: actions %@, menu %@, chevron %@",
			   [named valueForKey:@"name"], [blanks.menu.itemArray valueForKey:@"title"], [chevron.itemArray valueForKey:@"title"]]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// Long and many-line shapes are named by their titles (rule iv) in the VoiceOver actions, the right-click menu and the
	// chevron's menu; names the same once cut are told apart by their places (ninth audit 01).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000F5";
		[defaults setObject:@{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000F6", @"abcdefghijklX#INS#"), Shape(@"u:00000000-0000-0000-0000-0000000000F7", @"abcdefghijklY"),
			Shape(@"u:00000000-0000-0000-0000-0000000000F8", @"\n  first line  \nsecond line")]}]} forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		NSMatrix *longs = [panel valueForKey:@"custombuttonmatrix"];
		NSString *cut = TSLaTeXPanelTextTitle(@"abcdefghijklY");
		NSString *first = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), cut, 1UL];
		NSString *second = [NSString stringWithFormat:NSLocalizedString(@"%@, shape %lu", @""), cut, 2UL];
		NSArray<NSAccessibilityCustomAction *> *named = [longs cellWithTag:0].accessibilityCustomActions;
		ClickAt(longs, 0, NO, NSEventTypeRightMouseDown);
		[longs.menu.delegate menuNeedsUpdate:longs.menu];
		CurrentFake = nil;
		LastPoppedMenu = nil;
		ClickAt(longs, 0, YES, NSEventTypeLeftMouseUp);
		[panel putcustomized:longs];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		NSString *insert = [NSString stringWithFormat:NSLocalizedString(@"Insert “%@”", @""), cut];
		NSArray *expected = @[first, second, @"first line"];
		Check(named.count == 5 && [named[0].name isEqual:insert] && [[[named valueForKey:@"name"] subarrayWithRange:NSMakeRange(1, 3)] isEqual:expected]
			  && longs.menu.numberOfItems == 7 && [[[longs.menu.itemArray valueForKey:@"title"] subarrayWithRange:NSMakeRange(2, 3)] isEqual:expected]
			  && chevron.numberOfItems == 3 && [[chevron.itemArray valueForKey:@"title"] isEqual:expected],
			  [NSString stringWithFormat:@"ninth 01: long and many-line shapes are named by their titles: actions %@, menu %@, chevron %@",
			   [named valueForKey:@"name"], [longs.menu.itemArray valueForKey:@"title"], [chevron.itemArray valueForKey:@"title"]]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// A name with a place added that is the name of another shape is told apart again in the VoiceOver actions, the
	// right-click menu and the chevron's menu (tenth audit 01).
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000000F9";
		NSString *format = NSLocalizedString(@"%@, shape %lu", @"");
		NSString *numbered = [NSString stringWithFormat:format, @"x", 1UL];
		[defaults setObject:@{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[
			Shape(@"u:00000000-0000-0000-0000-0000000000FA", @"x"), Shape(@"u:00000000-0000-0000-0000-0000000000FB", @"x#INS#"),
			Shape(@"u:00000000-0000-0000-0000-0000000000FC", numbered)]}]} forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		NSMatrix *xs = [panel valueForKey:@"custombuttonmatrix"];
		NSArray<NSAccessibilityCustomAction *> *named = [xs cellWithTag:0].accessibilityCustomActions;
		ClickAt(xs, 0, NO, NSEventTypeRightMouseDown);
		[xs.menu.delegate menuNeedsUpdate:xs.menu];
		CurrentFake = nil;
		LastPoppedMenu = nil;
		ClickAt(xs, 0, YES, NSEventTypeLeftMouseUp);
		[panel putcustomized:xs];
		CurrentFake = nil;
		NSMenu *chevron = LastPoppedMenu;
		NSArray *expected = @[numbered, [NSString stringWithFormat:format, @"x", 2UL], [NSString stringWithFormat:format, numbered, 3UL]];
		Check(named.count == 5 && [[[named valueForKey:@"name"] subarrayWithRange:NSMakeRange(1, 3)] isEqual:expected]
			  && xs.menu.numberOfItems == 7 && [[[xs.menu.itemArray valueForKey:@"title"] subarrayWithRange:NSMakeRange(2, 3)] isEqual:expected]
			  && chevron.numberOfItems == 3 && [[chevron.itemArray valueForKey:@"title"] isEqual:expected] && [[NSSet setWithArray:expected] count] == 3,
			  [NSString stringWithFormat:@"tenth 01: x, x#INS# and %@ are named apart: actions %@, menu %@, chevron %@", numbered,
			   [named valueForKey:@"name"], [xs.menu.itemArray valueForKey:@"title"], [chevron.itemArray valueForKey:@"title"]]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// An action is for its button wherever the button goes: moved, the actions made before still work; deleted, they
	// fail (fourth audit 03).
	NSMatrix *customMatrix = [panel valueForKey:@"custombuttonmatrix"];
	NSArray<NSAccessibilityCustomAction *> *beforeMoving = [customMatrix cellWithTag:0].accessibilityCustomActions;
	NSMutableArray<TSLaTeXPanelButton *> *reordered = [[store buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
	NSString *movedCommand = [reordered[0].displayedShape.command copy];
	[reordered exchangeObjectAtIndex:0 withObjectAtIndex:1];
	[store setCustomButtons:reordered];
	NSArray<NSAccessibilityCustomAction *> *afterMoving = [customMatrix cellWithTag:1].accessibilityCustomActions;
	[pane showGroup:@"Greek" button:@"Greek.0"];
	[listener.posted removeAllObjects];
	BOOL insertedAfterMove = beforeMoving.firstObject.handler();
	BOOL editedAfterMove = beforeMoving.lastObject.handler();
	Check(beforeMoving.count == afterMoving.count && [[beforeMoving valueForKey:@"name"] isEqual:[afterMoving valueForKey:@"name"]]
		  && insertedAfterMove && [listener.posted isEqual:@[movedCommand]] && editedAfterMove && [pane.buttonIdentifier isEqual:@"Customized.0"],
		  [NSString stringWithFormat:@"fourth 03: the actions of a button moved still do what they say (insert %d %@, edit %d, %@)",
		   insertedAfterMove, listener.posted, editedAfterMove, pane.buttonIdentifier]);
	NSArray<NSAccessibilityCustomAction *> *ofDeleted = [customMatrix cellWithTag:1].accessibilityCustomActions;
	NSMutableArray<TSLaTeXPanelButton *> *without = [[store buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
	[without removeObjectAtIndex:1];
	[store setCustomButtons:without];
	[pane showGroup:@"Greek" button:@"Greek.0"];
	[listener.posted removeAllObjects];
	asked = settings.asked.count;
	Check(ofDeleted.count >= 2 && !ofDeleted.firstObject.handler() && !ofDeleted.lastObject.handler() && listener.posted.count == 0
		  && settings.asked.count == asked && [pane.buttonIdentifier isEqual:@"Greek.0"],
		  @"fourth 03: the actions of a button deleted fail, inserting and asking for nothing");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];

	// Show LaTeX Panel from the settings with no source window in front only sets the panel to be shown; a source
	// window in front shows it.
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
	StandInOrder = @[paneWindow, preview, source];
	[pane showLaTeXPanel:nil];
	Check(panel.toBeShown && BroughtForward == 0, @"Show LaTeX Panel with the settings, a Preview and then its source: to be shown, not brought forward");
	StandInOrder = @[paneWindow, source, preview];
	[pane showLaTeXPanel:nil];
	Check(BroughtForward == 1, @"Show LaTeX Panel with the settings, a source and then its Preview: brought forward");
	// Set to be shown with no document; then the one window with the source becomes key.
	[panel hideWindow:nil];
	BroughtForward = 0;
	StandInOrder = @[paneWindow];
	[pane showLaTeXPanel:nil];
	Check(panel.toBeShown && BroughtForward == 0, @"Show LaTeX Panel with no document: to be shown");
	[panel observeSourceWindow:combined];
	[panel observeSourceWindow:nil];
	[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:preview];
	Check(BroughtForward == 0, @"a Preview becoming key does not bring the panel forward");
	[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:combined];
	Check(BroughtForward == 1, @"the one window with the source becoming key brings the panel set to be shown forward");
	[NSNotificationCenter.defaultCenter removeObserver:panel name:NSWindowDidBecomeKeyNotification object:combined];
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
		CGFloat (^width)(void) = ^CGFloat { return NSWidth(pane.grid.cells.firstObject.frame); };
		CGFloat (^panelWidth)(void) = ^CGFloat { return functions.cellSize.width; };
		BOOL (^same)(void) = ^BOOL { return panelWidth() == width() && customs.cellSize.width == width(); };
		CGFloat (^kept)(void) = ^CGFloat { return [defaults floatForKey:@"PanelOriginX"]; };
		NSString *medium = @"\\mediumfunctionname";
		void (^longName)(void) = ^{
			[store modifyButton:@"Functions.0" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) {
				return [b buttonWithCommand:medium ofShape:@"Functions.0/sin"]; }];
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
		NSString *saved = [store buttonWithIdentifier:chosen].displayedShape.command;
		Type(pane, pane.commandView, @"\\typedwhilethepanelcloses");
		[pane.commandView setSelectedRange:NSMakeRange(3, 4)];
		id storedBefore = store.storedValue;
		// The place scrolled to stays where it was, as far as the grid still lets it.
		__block CGFloat place = scroll.contentView.bounds.origin.x;
		BOOL (^paneKept)(void) = ^BOOL {
			CGFloat most = MAX(0, NSWidth(pane.grid.frame) - NSWidth(scroll.contentView.bounds)), was = place;
			place = scroll.contentView.bounds.origin.x;
			return [pane.group isEqual:@"Customized"] && [pane.buttonIdentifier isEqual:chosen] && [pane.grid cellOfButton:chosen].selected
				&& place == MIN(was, most)
				&& [pane.commandView.string isEqual:@"\\typedwhilethepanelcloses"] && pane.view.window.firstResponder == pane.commandView
				&& NSEqualRanges(pane.commandView.selectedRange, NSMakeRange(3, 4)) && [[store buttonWithIdentifier:chosen].displayedShape.command isEqual:saved]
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
		// Twenty-first 01: hidden there, partly off the screen, the title of a custom button changed: laid out again at
		// the same size, nothing told. Shown again: left at x = 1100, as it did not fit as it was hidden.
		PanelVisibleForCheck = NO;
		[panel pdfWindowDidBecomeKey:nil];
		NSString *customOne = [store buttonsOfGroup:TSLaTeXPanelGroupCustomized].firstObject.identifier;
		NSInteger laidOut = (NSInteger)LayOutCount;
		[store modifyButton:customOne using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) { return [b buttonWithExplicitTitle:@"Audit"]; }];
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
							return [b buttonWithExplicitTitle:titleTurn % 2 ? @"Audit" : @"Audit 2"]; }];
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
	// The fraction, with four shapes: Insert, \frac, \dfrac, \tfrac, \cfrac, Edit This Button….
	NSButtonCell *fraction = [math cellWithTag:3];
	NSArray<NSAccessibilityCustomAction *> *actions = fraction.accessibilityCustomActions;
	Check(actions.count == 6 && [actions.lastObject.name hasPrefix:@"Edit This Button"],
		  [NSString stringWithFormat:@"the fraction has Insert, four shapes and Edit This Button… (%lu)", (unsigned long)actions.count]);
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

	// The name and what it is for, apart (§3.4): the label is the name, the help what it is for, ending in what the
	// marks are for; the tooltip the name, a new line, then what it is for. A shape changed has a name made of what
	// it inserts (rule iii), and nothing it is for.
	TSLaTeXPanelCatalog *catalog = store.catalog;
	NSString *marks = [catalog usageOfShape:[[store buttonWithIdentifier:@"Math.3"] shapeWithIdentifier:@"Math.3/frac"] language:nil];
	NSString *markUsage = @"The other places to fill in have marks (•): Edit › Marks › Next Mark selects each in turn.";
	fraction = [math cellWithTag:3];
	NSString *label = fraction.accessibilityLabel, *help = fraction.accessibilityHelp, *tip = [math toolTipForCell:fraction];
	Check(label.length && ![label containsString:@"•"] && ![label containsString:markUsage] && [help isEqual:marks] && [help hasSuffix:markUsage]
		  && [tip isEqual:[NSString stringWithFormat:@"%@\n%@", label, help]],
		  [NSString stringWithFormat:@"the fraction: its name (%@) apart from what it is for (%@), the tooltip both on two lines", label, help]);
	NSButtonCell *description = [environments cellWithTag:2];
	Check([description.accessibilityHelp hasPrefix:@"The selection becomes the item label."] && [description.accessibilityHelp hasSuffix:markUsage]
		  && ![description.accessibilityLabel containsString:@"selection"] && [[environments toolTipForCell:description] hasPrefix:[description.accessibilityLabel stringByAppendingString:@"\n"]],
		  [NSString stringWithFormat:@"description: what its shape is for, then what the marks are for, apart from its name (%@ / %@)", description.accessibilityLabel, description.accessibilityHelp]);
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
			[names addObject:item.title];
			[subtitles addObject:item.subtitle ?: @""];
		}
	NSArray<NSAccessibilityCustomAction *> *named = fraction.accessibilityCustomActions;
	Check(names.count == 4 && [names[0] isEqual:named[1].name] && [names[1] isEqual:named[2].name] && [names[2] isEqual:named[3].name] && [names[3] isEqual:named[4].name]
		  && [subtitles[0] isEqual:marks] && [subtitles[1] hasSuffix:markUsage] && [subtitles[3] hasSuffix:markUsage] && [NSSet setWithArray:names].count == 4,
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
	[defaults setObject:@{@"Version": @1, @"Custom": @[@{@"ID": u0, @"Shapes": @[Shape(u1, @"\\begin{•‹環境名›}"), Shape(u2, @"\\begin{#SEL#theorem}"), Shape(u3, @"\\frac{#SEL##INS#}{•}")]}]}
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
	// Insert, \frac and its twin, the three other shapes of the fraction after them, Edit This Button….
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

#pragma mark - Stage 2 of the pane (§3.1, §3.6, §4.7)

// A pane at the narrowest width the settings give it, in a window that is never shown, its names in a language.
static TSLaTeXPanelPaneController *MakeNarrowPane(TSLaTeXPanelStore *store, NSUserDefaults *defaults, NSString *_Nullable language, NSWindow *_Nullable *_Nullable out)
{
	TSLaTeXPanelPaneController *pane = [[TSLaTeXPanelPaneController alloc] initWithStore:store defaults:defaults];
	pane.language = language;
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { completion(NSAlertFirstButtonReturn); };
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 538, 720) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	window.releasedWhenClosed = NO;
	[window.contentView addSubview:pane.view];
	[NSLayoutConstraint activateConstraints:@[[pane.view.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor constant:20],
		[pane.view.widthAnchor constraintEqualToConstant:498],
		[pane.view.topAnchor constraintEqualToAnchor:window.contentView.topAnchor constant:20]]];
	[window layoutIfNeeded];
	if (out)
		*out = window;
	return pane;
}

static NSRect FrameIn(NSView *view, NSView *ancestor) { return [view convertRect:view.bounds toView:ancestor]; }

// The rows of groups from the catalog in every language, as the layout file orders and (in Japanese) names them;
// each segment opens its group; both rows and the search field fit the narrowest pane, the search field over no group
// and the grid under both (§4.5, §6 stage 2).
static void CheckGroupRows(void)
{
	NSDictionary *layout = nil;
	NSString *json = NSProcessInfo.processInfo.environment[@"LATEX_PANEL_GROUPS"];
	if (json != nil)
		layout = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
	NSArray<NSString *> *order = layout[@"Order"];
	NSDictionary<NSString *, NSString *> *japanese = layout[@"NameJa"];
	Check(order.count == 9 && japanese.count == 9, @"stage 2-1: the order and the Japanese names of the groups come from the layout file");
	for (NSString *language in @[@"Base", @"de", @"es", @"fr", @"it", @"ja", @"ko", @"nl", @"pt", @"pt-PT", @"ro", @"zh_CN"]) {
		TSMemoryDefaults *defaults = [TSMemoryDefaults new];
		TSLaTeXPanelStore *store = MakeStore(defaults);
		NSWindow *window = nil;
		NSString *lang = [language isEqual:@"Base"] ? nil : language;
		TSLaTeXPanelPaneController *pane = MakeNarrowPane(store, defaults, lang, &window);
		NSArray<NSString *> *upper = [Catalog groupsOfTier:TSLaTeXPanelTierUpper], *lower = [Catalog groupsOfTier:TSLaTeXPanelTierLower];
		Check([pane.groupsOfChoosers isEqual:@[upper, lower]] && upper.count == 5 && lower.count == 4
			  && [[upper arrayByAddingObjectsFromArray:lower] isEqual:order],
			  [NSString stringWithFormat:@"stage 2-1 (%@): the rows are the groups of the catalog's tiers, in the order of the layout file", language]);
		BOOL labels = YES, opens = YES;
		for (NSUInteger row = 0; row < 2; row++) {
			NSSegmentedControl *chooser = pane.groupChoosers[row];
			labels = labels && chooser.segmentCount == (NSInteger)pane.groupsOfChoosers[row].count;
			for (NSInteger segment = 0; segment < chooser.segmentCount; segment++) {
				NSString *group = pane.groupsOfChoosers[row][(NSUInteger)segment];
				NSString *label = [chooser labelForSegment:segment];
				labels = labels && [label isEqual:[Catalog titleOfGroup:group language:lang]] && (![language isEqual:@"ja"] || [label isEqual:japanese[group]]);
				chooser.selectedSegment = segment;
				[NSApp sendAction:chooser.action to:chooser.target from:chooser];
				opens = opens && [pane.group isEqual:group] && pane.groupChoosers[1 - row].selectedSegment == -1;
			}
		}
		Check(labels, [NSString stringWithFormat:@"stage 2-1 (%@): each segment is named by the catalog%@", language, [language isEqual:@"ja"] ? @", as the layout file names it in Japanese" : @""]);
		Check(opens, [NSString stringWithFormat:@"stage 2-1 (%@): each segment opens its group, the other row chooses none", language]);
		[window layoutIfNeeded];
		NSView *view = pane.view;
		NSRect bounds = view.bounds, search = FrameIn(pane.searchField, view);
		NSRect grid = FrameIn(pane.grid.enclosingScrollView, view);
		BOOL fits = NSWidth(bounds) == 498 && NSContainsRect(bounds, search);
		BOOL apart = YES;
		for (NSSegmentedControl *chooser in pane.groupChoosers) {
			NSRect frame = FrameIn(chooser, view);
			fits = fits && NSContainsRect(bounds, frame) && chooser.fittingSize.width <= NSWidth(frame) + 0.5;
			apart = apart && !NSIntersectsRect(frame, search) && !NSIntersectsRect(frame, grid);
		}
		apart = apart && !NSIntersectsRect(search, grid);
		BOOL small = pane.groupChoosers[0].controlSize == NSControlSizeSmall;
		BOOL beside = [@[@"ja", @"ko", @"zh_CN", @"ro"] containsObject:language];
		Check(fits && apart, [NSString stringWithFormat:@"stage 2-1 (%@): the rows (%.1f, %.1f wide) and the search field fit 498 points, over nothing else",
			language, pane.groupChoosers[0].fittingSize.width, pane.groupChoosers[1].fittingSize.width]);
		Check(small == [language isEqual:@"ro"] && pane.groupChoosers[1].controlSize == pane.groupChoosers[0].controlSize && pane.searchBesideGroups == beside,
			  [NSString stringWithFormat:@"stage 2-1 (%@): %@ size, the search field %@", language, small ? @"small" : @"regular", pane.searchBesideGroups ? @"beside the lower row" : @"on a row of its own"]);
		[window close];
	}
}

static NSDictionary *StoredButtons(TSLaTeXPanelStore *store) { return [store.storedValue isKindOfClass:[NSDictionary class]] ? store.storedValue : @{}; }

static void CheckStageTwo(void)
{
	CheckGroupRows();
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	TSLaTeXPanelStore *store = MakeStore(defaults);
	NSWindow *window = nil;
	TSLaTeXPanelPaneController *pane = MakePane(store, defaults, &window);
	NSString *changedLabel = NSLocalizedString(@"Changed", @""), *customLabel = NSLocalizedString(@"Custom", @"");

	// 2-2: the dot goes by the content only, the triangle marks a button of the user's; Reset Button to Default by
	// either change; the tooltip and VoiceOver tell Changed or Custom after what the shape is for.
	{
		[pane showGroup:@"ArrowsLogic" button:@"ArrowsLogic.0"];
		TSLaTeXPanelGridItem *item = [pane.grid cellOfButton:@"ArrowsLogic.0"].item;
		Check(!item.changed && !item.userButton && !pane.resetButtonButton.enabled, @"stage 2-2: a button as it comes has no mark and no Reset");
		[pane chooseShape:@"ArrowsLogic.0/longrightarrow"];
		item = [pane.grid cellOfButton:@"ArrowsLogic.0"].item;
		Check(!item.changed && pane.resetButtonButton.enabled && ![item.help containsString:changedLabel],
			  @"stage 2-2: a shape chosen alone: no dot, Changed not told, Reset can be used");
		[store modifyButton:@"ArrowsLogic.0" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) { return [b buttonWithCommand:@"\\to\\to " ofShape:@"ArrowsLogic.0/to"]; }];
		[pane showGroup:@"ArrowsLogic" button:@"ArrowsLogic.0"];
		item = [pane.grid cellOfButton:@"ArrowsLogic.0"].item;
		TSLaTeXPanelGridCell *cell = [pane.grid cellOfButton:@"ArrowsLogic.0"];
		Check(item.changed && !item.userButton && pane.resetButtonButton.enabled && [item.help hasSuffix:changedLabel]
			  && [cell.accessibilityHelp isEqual:item.help] && [cell.toolTip containsString:changedLabel],
			  [NSString stringWithFormat:@"stage 2-2, 2-8: a changed content shows the dot and tells Changed (%@)", item.help]);
		[pane resetButton:nil];
		Check(![pane.grid cellOfButton:@"ArrowsLogic.0"].item.changed && ![store hasStoredEntryForButton:@"ArrowsLogic.0"], @"stage 2-2: Reset Button to Default takes the dot away");
		// The mark keeps to its corner: above and left of the picture and the title.
		NSRect mark = TSLaTeXPanelButtonGrid.markRect;
		Check(NSMaxX(mark) <= 10 && NSMaxY(mark) <= 10 && NSMinX(mark) >= 2 && NSMinY(mark) >= 2, @"stage 2-2: the mark is in the top left corner");
	}

	// 2-3, 2-9: an empty place that can take a button is dashed with a plus and named Add Button; using it makes a
	// button of the user's there, chosen, with its name field and Delete Button; it moves to another empty place,
	// by the drag or by VoiceOver, is deleted, and each is undone and redone; Placed is written and read back.
	{
		NSIndexSet *empty = [Catalog emptyTagsOfGroup:@"Greek"];
		NSInteger first = (NSInteger)empty.firstIndex, second = (NSInteger)[empty indexGreaterThanIndex:empty.firstIndex];
		[pane showGroup:@"Greek" button:nil];
		TSLaTeXPanelGridCell *place = [pane.grid cellOfEmptyTag:first];
		Check(empty.count >= 3 && place != nil && place.item == nil && [place.accessibilityLabel isEqual:NSLocalizedString(@"Add Button", @"")],
			  [NSString stringWithFormat:@"stage 2-3, 2-9: an empty place of Greek (%ld) can take a button and is named Add Button", (long)first]);
		[pane.grid clickCell:place];
		TSLaTeXPanelButton *made = [store placedButtonOfTag:first inGroup:@"Greek"];
		NSString *key = [NSString stringWithFormat:@"Greek.%ld", (long)first];
		Check(made != nil && TSLaTeXPanelIsUserIdentifier(made.identifier) && [pane.buttonIdentifier isEqual:made.identifier]
			  && [StoredButtons(store)[@"Placed"][key][@"ID"] isEqual:made.identifier],
			  @"stage 2-3: using an empty place makes a button of the user's there, written in Placed and chosen");
		[pane undo:nil];
		Check([store placedButtonOfTag:first inGroup:@"Greek"] == nil && [pane.grid cellOfEmptyTag:first] != nil, @"stage 2-3: Undo takes the button added away");
		[pane redo:nil];
		Check([[store placedButtonOfTag:first inGroup:@"Greek"].identifier isEqual:made.identifier], @"stage 2-3: Redo adds it again");
		[pane showGroup:@"Greek" button:made.identifier];
		TSLaTeXPanelGridItem *item = [pane.grid cellOfButton:made.identifier].item;
		Check(item.userButton && !item.changed && item.movable && [item.help containsString:customLabel],
			  @"stage 2-2, 2-8: the button of the user's has the triangle, tells Custom and can be dragged");
		Check(!pane.titleView.enclosingScrollView.hidden && pane.titleView.editable && pane.resetButtonButton.enabled
			  && [pane.resetButtonButton.title isEqual:NSLocalizedString(@"Delete Button", @"")] && pane.resetButtonButton.action == @selector(removeButton:),
			  @"stage 2-3: its name field shows, and Delete Button takes the place of Reset Button to Default");
		Type(pane, pane.titleView, @"Audit placed");
		Type(pane, pane.commandView, @"\\auditplaced");
		[pane commitPendingEdit];
		made = [store placedButtonOfTag:first inGroup:@"Greek"];
		Check([made.explicitTitle isEqual:@"Audit placed"] && [made.displayedShape.command isEqual:@"\\auditplaced"], @"stage 2-3: its name and command are saved in Placed");
		// Found by the search, the group of its page shown (2-7).
		[pane setSearchText:@"auditplaced"];
		NSDictionary *result = nil;
		for (NSDictionary *one in [pane valueForKey:@"results"])
			if ([one[@"Button"] isEqual:made.identifier])
				result = one;
		Check(result != nil && [result[@"GroupName"] isEqual:[Catalog titleOfGroup:@"Greek" language:pane.language]],
			  @"stage 2-7: the search finds a button of the user's in an empty place, with the group of its page");
		[pane setSearchText:@""];
		[pane showGroup:@"Greek" button:made.identifier];

		// Moved by the drag, undone and redone.
		[pane.grid dragCell:[pane.grid cellOfButton:made.identifier] onto:[pane.grid cellOfEmptyTag:second]];
		Check([store placedButtonOfTag:second inGroup:@"Greek"] != nil && [store placedButtonOfTag:first inGroup:@"Greek"] == nil
			  && [pane.grid cellOfEmptyTag:first] != nil, @"stage 2-3: the drag moves it to another empty place");
		[pane undo:nil];
		Check([store placedButtonOfTag:first inGroup:@"Greek"] != nil && [store placedButtonOfTag:second inGroup:@"Greek"] == nil, @"stage 2-3: Undo moves it back");
		[pane redo:nil];
		Check([store placedButtonOfTag:second inGroup:@"Greek"] != nil, @"stage 2-3: Redo moves it again");

		// VoiceOver: Delete Button and a move to each empty place it can go to.
		NSArray<NSAccessibilityCustomAction *> *actions = [pane accessibilityActionsOfButton:made.identifier];
		NSArray<NSAccessibilityCustomAction *> *cellActions = [pane.grid cellOfButton:made.identifier].accessibilityCustomActions;
		NSUInteger moves = 0;
		NSAccessibilityCustomAction *moveBack = nil, *deleteAction = nil;
		NSInteger columns = [Catalog columnsOfGroup:@"Greek"];
		NSUInteger firstIndex = [[Catalog tagsOfGroup:@"Greek"] indexOfObject:@(first)];
		NSString *moveName = [NSString localizedStringWithFormat:NSLocalizedString(@"Move to Row %ld, Column %ld", @""), (long)(firstIndex / (NSUInteger)columns) + 1, (long)(firstIndex % (NSUInteger)columns) + 1];
		for (NSAccessibilityCustomAction *action in actions) {
			if ([action.name hasPrefix:[NSLocalizedString(@"Move to Row %ld, Column %ld", @"") componentsSeparatedByString:@"%"].firstObject])
				moves++;
			if ([action.name isEqual:moveName])
				moveBack = action;
			if ([action.name isEqual:NSLocalizedString(@"Delete Button", @"")])
				deleteAction = action;
		}
		Check(deleteAction != nil && moves == empty.count - 1 && moveBack != nil && cellActions.count == actions.count,
			  [NSString stringWithFormat:@"stage 2-9: VoiceOver offers Delete Button and a move to each other empty place (%lu of %lu)", (unsigned long)moves, (unsigned long)empty.count - 1]);
		Check(moveBack.handler() && [store placedButtonOfTag:first inGroup:@"Greek"] != nil, @"stage 2-9: the move of VoiceOver moves it");
		NSArray<NSAccessibilityCustomAction *> *plain = [pane accessibilityActionsOfButton:@"Greek.0"];
		Check(plain.count == 0, @"stage 2-9: a button as it comes has no action of its own");

		// Placed read back: the stored value taken in again shows the same button in the same place.
		NSDictionary *saved = StoredButtons(store);
		TSMemoryDefaults *other = [TSMemoryDefaults new];
		other.values[TSLaTeXPanelButtonsKey] = saved;
		TSLaTeXPanelStore *again = MakeStore(other);
		TSLaTeXPanelButton *read = [again placedButtonOfTag:first inGroup:@"Greek"];
		Check([read.identifier isEqual:made.identifier] && [read.explicitTitle isEqual:@"Audit placed"] && [read.displayedShape.command isEqual:@"\\auditplaced"],
			  @"stage 2-10: Placed is read back as written");

		// Deleted (nothing unknown goes: no question), undone and redone.
		__block NSUInteger asked = 0;
		pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { asked++; completion(NSAlertFirstButtonReturn); };
		[pane showGroup:@"Greek" button:made.identifier];
		[pane removeButton:nil];
		Check(asked == 0 && [store placedButtonOfTag:first inGroup:@"Greek"] == nil && StoredButtons(store)[@"Placed"] == nil
			  && [pane.grid cellOfEmptyTag:first] != nil && ![pane.buttonIdentifier isEqual:made.identifier] && [pane.group isEqual:@"Greek"],
			  [NSString stringWithFormat:@"stage 2-3: Delete Button deletes it at once, Placed left empty goes, the place can take a button again (%lu %@ %@ %@)",
			   (unsigned long)asked, StoredButtons(store)[@"Placed"], [pane.grid cellOfEmptyTag:first], pane.buttonIdentifier]);
		[pane undo:nil];
		Check([store placedButtonOfTag:first inGroup:@"Greek"] != nil, @"stage 2-3: Undo brings it back");
		[pane redo:nil];
		Check([store placedButtonOfTag:first inGroup:@"Greek"] == nil, @"stage 2-3: Redo deletes it again");

		// A button with what this version does not know asks first, tells what goes, and keeps it in the backups.
		NSString *custom = @"u:00000000-0000-0000-0000-0000000002A1";
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Future": @1, @"Shapes": @[Shape(@"u:00000000-0000-0000-0000-0000000002A2", @"\\x")]}]};
		[store takeInStoredValue];
		__block NSString *question = nil, *advice = nil;
		pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { question = alert.messageText; advice = alert.informativeText; completion(NSAlertSecondButtonReturn); };
		[pane showGroup:@"Customized" button:custom];
		[pane removeButton:nil];
		Check([question isEqual:NSLocalizedString(@"Delete this LaTeX Panel button?", @"")] && [store buttonWithIdentifier:custom] != nil,
			  @"stage 2-3: deleting a button with unknown items asks first; Cancel keeps it");
		pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { question = alert.messageText; advice = alert.informativeText; completion(NSAlertFirstButtonReturn); };
		[pane removeButton:nil];
		NSArray *backups = [NSFileManager.defaultManager contentsOfDirectoryAtPath:store.backupFolder.path error:NULL];
		Check([store buttonWithIdentifier:custom] == nil && backups.count >= 1, @"stage 2-3: confirmed, it is deleted and the value before kept in the backups");
		[pane undo:nil];
		Check([store buttonWithIdentifier:custom] != nil, @"stage 2-3: Undo brings the button asked for back");
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { completion(NSAlertFirstButtonReturn); };

		// Reset All tells the buttons that change and those that go (§2.3 lostChangeCount).
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[Shape(@"u:00000000-0000-0000-0000-0000000002A2", @"\\x")]}]};
		[store takeInStoredValue];
		advice = nil;
		pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { advice = alert.informativeText; completion(NSAlertSecondButtonReturn); };
		[pane resetAllButtons:nil];
		NSString *goes = [[NSLocalizedString(@"Buttons that change: %lu. Buttons that go: %lu.", @"") componentsSeparatedByString:@"%lu"] objectAtIndex:1];
		Check([advice containsString:[goes stringByAppendingString:@"1"]], [NSString stringWithFormat:@"stage 2-3: Reset All tells the buttons that go (%@)", advice]);
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) { completion(NSAlertFirstButtonReturn); };
	}

	// 2-4: the field shows #SEL#, #PASTE#, the first #INS# and • as tokens in one scan from the left; a later #INS#
	// stays text, whole; the note of a mark is text; the field reads back as written.
	{
		NSString *custom = @"u:00000000-0000-0000-0000-0000000002B1";
		NSArray<NSArray *> *examples = @[
			@[@"•‹A#INS#B›#INS#", @[@"•", @"#INS#"]],
			@[@"#INS#SEL#", @[@"#INS#"]],
			@[@"#INS##INS#", @[@"#INS#"]],
			// The later #INS# passed over whole: its # does not start #SEL#.
			@[@"#INS##INS#SEL#", @[@"#INS#"]],
			@[@"#SEL##PASTE##INS#", @[@"#SEL#", @"#PASTE#", @"#INS#"]],
			@[@"x#INS#SEL##SEL#", @[@"#INS#", @"#SEL#"]],
			@[@"••‹›", @[@"•", @"•"]]];
		for (NSArray *example in examples) {
			defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[Shape(@"u:00000000-0000-0000-0000-0000000002B2", example[0])]}]};
			[store takeInStoredValue];
			[pane showGroup:@"Customized" button:custom];
			NSAttributedString *shown = pane.commandView.textStorage;
			Check([TokensOfDisplay(shown) isEqual:example[1]] && [TextOfDisplay(shown) isEqual:example[0]] && [[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:example[0]],
				  [NSString stringWithFormat:@"stage 2-4: %@ shows the tokens %@ and reads back as written (%@)", example[0], [example[1] componentsJoinedByString:@" "], [TokensOfDisplay(shown) componentsJoinedByString:@" "]]);
			[pane commitPendingEdit];
			Check([CommandOf(store, custom, @"u:00000000-0000-0000-0000-0000000002B2") isEqual:example[0]], [NSString stringWithFormat:@"stage 2-4: %@ is saved as it was", example[0]]);
		}

		// 2-5: Insert has the items and order of Insert of the key bindings; a mark with a note leaves the insertion
		// point in the note; a line break and a tab go in as themselves.
		NSMenu *expected = [[NSMenu alloc] init];
		TSAddPlaceholderInsertItems(expected, nil, NULL);
		NSArray<NSMenuItem *> *items = [pane.insertButton.menu.itemArray subarrayWithRange:NSMakeRange(1, pane.insertButton.menu.numberOfItems - 1)];
		BOOL same = items.count == (NSUInteger)expected.numberOfItems;
		for (NSUInteger i = 0; same && i < items.count; i++) {
			NSMenuItem *one = items[i], *other = expected.itemArray[i];
			same = one.isSeparatorItem == other.isSeparatorItem && (one.isSeparatorItem || ([one.title isEqual:other.title]
				&& [one.representedObject isEqual:other.representedObject] && one.action == @selector(insertMark:) && one.target == pane));
		}
		NSArray *order = @[@"#SEL#", @"#INS#", @"#PASTE#", @"\n", @"\t", @"•", TSPlaceholderMarkWithNote()];
		NSMutableArray *objects = [NSMutableArray array];
		for (NSMenuItem *one in items)
			if (!one.isSeparatorItem)
				[objects addObject:one.representedObject];
		Check(same && [objects isEqual:order] && [items[3] isSeparatorItem] && [items[6] isSeparatorItem],
			  @"stage 2-5: Insert has the items of Insert of the key bindings, in their order");
		defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Custom": @[@{@"ID": custom, @"Shapes": @[Shape(@"u:00000000-0000-0000-0000-0000000002B2", @"x")]}]};
		[store takeInStoredValue];
		[pane showGroup:@"Customized" button:custom];
		[pane.view.window makeFirstResponder:pane.commandView];
		pane.commandView.selectedRange = NSMakeRange(1, 0);
		NSMenuItem *(^itemOf)(NSString *) = ^NSMenuItem *(NSString *object) {
			for (NSMenuItem *one in items)
				if ([one.representedObject isEqual:object])
					return one;
			return nil;
		};
		[NSApp sendAction:@selector(insertMark:) to:pane from:itemOf(TSPlaceholderMarkWithNote())];
		Check([[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:@"x•‹›"] && NSEqualRanges(pane.commandView.selectedRange, NSMakeRange(pane.commandView.string.length - 1, 0)),
			  @"stage 2-5: Mark with Note leaves the insertion point in the note");
		[pane.commandView insertText:@"n" replacementRange:pane.commandView.selectedRange];
		pane.commandView.selectedRange = NSMakeRange(pane.commandView.string.length, 0);
		[NSApp sendAction:@selector(insertMark:) to:pane from:itemOf(@"\n")];
		[NSApp sendAction:@selector(insertMark:) to:pane from:itemOf(@"\t")];
		Check([[pane textOfField:TSLaTeXPanelPaneFieldCommand] isEqual:@"x•‹n›\n\t"] && TokensOfDisplay(pane.commandView.textStorage).count == 1,
			  @"stage 2-5: a line break and a tab go in as themselves, the note as text");
		[pane commitPendingEdit];
		[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}

	// 2-6: the help button shows what the settings give (the list of marks of Keyboard, with How to Use Marks…).
	{
		NSView *list = [NSView new];
		pane.symbolListProvider = ^NSView *{ return list; };
		Check(pane.symbolList == list, @"stage 2-6: the help button shows the list of marks the settings give");
	}

	// 2-7: a command of the same meaning (Aliases) finds its button.
	{
		[pane setSearchText:@"\\rightarrow"];
		BOOL found = NO;
		for (NSDictionary *one in [pane valueForKey:@"results"])
			found = found || [one[@"Button"] isEqual:@"ArrowsLogic.0"];
		Check(found, @"stage 2-7: \\rightarrow finds ArrowsLogic.0 by its Aliases");
		[pane setSearchText:@""];
	}

	// 2-8: a shape row shows what the shape is for below its command; its radio button tells it and the row's tooltip
	// has it after the name.
	{
		[pane showGroup:@"Environments" button:@"Environments.12"];
		id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
		NSTableCellView *row = (NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:0];
		TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Environments.12"];
		NSString *usage = [Catalog usageOfShape:button.shapes.firstObject language:pane.language];
		NSTextField *shown = [row valueForKey:@"usage"], *label = [row valueForKey:@"label"];
		NSButton *radio = [row valueForKey:@"radio"];
		[row layoutSubtreeIfNeeded];
		Check(usage.length > 0 && !shown.hidden && [shown.stringValue isEqual:usage] && [radio.accessibilityHelp isEqual:usage]
			  && [row.toolTip hasSuffix:usage] && [row.toolTip hasPrefix:radio.accessibilityLabel]
			  && [rows respondsToSelector:@selector(tableView:heightOfRow:)] && [(id)rows tableView:pane.shapeTable heightOfRow:0] > pane.shapeTable.rowHeight,
			  [NSString stringWithFormat:@"stage 2-8: the row of cases tells what it is for (%@)", usage]);
		(void)label;
	}
	[window close];
}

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
// The entries of the settings (the gear, Edit This Button…, the search, the API) find a button in an empty place, and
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
	NSInteger symbol = TagOfButton(@"Symbols.10", @"Symbols"), function = TagOfButton(@"Functions.0", @"Functions");
	NSInteger shaped = TagOfButton(@"Functions.32", @"Functions");
	Check(symbol != NSNotFound && function != NSNotFound && shaped != NSNotFound && [store buttonWithIdentifier:@"Functions.32"].usableShapes.count >= 2,
		  @"stage 3: Symbols.10, Functions.0 and Functions.32 (with other shapes) are on the panel");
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

	// A symbol inserted, then Edit This Button… of a function: the gear still opens Symbols.
	Press(panel, symbols, symbol);
	NSMenuItem *edit = ItemWithAction(RightClickItems(functions, function), @"editFromMenu:");
	Use(panel, edit);
	Check(edit != nil && [settings.asked.lastObject isEqual:@"Functions|Functions.0"] && [pane.buttonIdentifier isEqual:@"Functions.0"],
		  [NSString stringWithFormat:@"stage 3-3: Edit This Button… of a function shows it in the settings (%@)", settings.asked.lastObject]);
	Check([gearOpens() isEqual:@"Symbols|"] && [pane.group isEqual:@"Symbols"],
		  [NSString stringWithFormat:@"stage 3-1: Edit This Button… leaves the gear at the button inserted from (%@)", settings.asked.lastObject]);
	// The same with VoiceOver's Edit This Button….
	NSAccessibilityCustomAction *voiceOverEdit = [functions cellWithTag:function].accessibilityCustomActions.lastObject;
	BOOL voiceOverEdited = voiceOverEdit != nil && voiceOverEdit.handler();
	NSString *voiceOverGear = gearOpens();
	Check([voiceOverEdit.name hasPrefix:@"Edit This Button"] && voiceOverEdited && [voiceOverGear isEqual:@"Symbols|"],
		  [NSString stringWithFormat:@"stage 3-1: VoiceOver's Edit This Button… leaves the gear at the button inserted from (%@, %d, %@)", voiceOverEdit.name, voiceOverEdited, voiceOverGear]);
	// A sheet open on the settings: the request fails and moves nothing; the sheet closed, the gear opens Symbols.
	[pane showGroup:@"Greek" button:@"Greek.0"];
	settings.sheetOpen = YES;
	Use(panel, ItemWithAction(RightClickItems(functions, function), @"editFromMenu:"));
	BOOL gearDuringSheet = [gearOpens() isEqual:@"Symbols|"] && [pane.buttonIdentifier isEqual:@"Greek.0"];
	settings.sheetOpen = NO;
	Check(gearDuringSheet && [pane.buttonIdentifier isEqual:@"Greek.0"] && [gearOpens() isEqual:@"Symbols|"] && [pane.group isEqual:@"Symbols"],
		  @"stage 3-1: while a sheet is open neither Edit This Button… nor the gear moves the settings; closed, the gear opens Symbols");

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
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane showGroup:@"Math" button:@"Math.0"];
	[pane setSearchText:@"varnothing"];
	Press(panel, symbols, symbol);
	Check([gearOpens() isEqual:@"Symbols|"] && [pane.buttonIdentifier isEqual:@"Symbols.52"] && pane.searchField.stringValue.length == 0 && pane.resultTable.enclosingScrollView.hidden,
		  [NSString stringWithFormat:@"stage 3-3: the gear clears the search and chooses the button last chosen in its group (%@)", pane.buttonIdentifier]);

	// A button of the user's in Greek.30 (§3.2): pressed, the gear opens Greek; Edit This Button… and the API find it.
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
		  @"stage 3-3: Edit This Button… of P chooses it on the page of its empty place");
	[pane showGroup:@"Math" button:@"Math.0"];
	Check([pane showGroup:nil button:p] && [pane.group isEqual:@"Greek"] && [pane.buttonIdentifier isEqual:p],
		  @"stage 3-3: the API, given P alone, chooses it on the page of its empty place");
	// P deleted in the pane, Symbols shown above: the gear opens Symbols, twice, and forgets P (P brought back by
	// Undo is not taken again).
	[pane showGroup:@"Greek" button:p];
	[pane removeButton:nil];
	ShowUpperPage(panel, @"Symbols");
	BOOL first = [gearOpens() isEqual:@"Symbols|"], second = [gearOpens() isEqual:@"Symbols|"];
	[pane undo:nil];
	BOOL back = [store buttonWithIdentifier:p] != nil;
	ShowUpperPage(panel, @"Math");
	Check([store buttonWithIdentifier:p] != nil && first && second && back && [gearOpens() isEqual:@"Math|"],
		  [NSString stringWithFormat:@"stage 3-1: P deleted: the gear opens the page shown above, twice, and P brought back is forgotten (%@)", settings.asked.lastObject]);

	// P as the 31st custom button and in Greek.30: shown in Greek.30, the gear opens Greek; once a custom button
	// before it is deleted, P is the 30th custom button, and the gear, the API and Edit This Button… go to Custom.
	NSMutableArray *custom = [NSMutableArray array];
	for (NSInteger i = 0; i < 30; i++)
		[custom addObject:@{@"ID": [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012ld", (long)i + 1],
							@"Shapes": @[Shape([NSString stringWithFormat:@"u:00000000-0000-0000-0001-%012ld", (long)i + 1], [NSString stringWithFormat:@"\\c%ld ", (long)i])]}];
	[custom addObject:placedP];
	[defaults setObject:@{@"Version": @1, @"Custom": custom, @"Placed": @{@"Greek.30": placedP}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[listener.posted removeAllObjects];
	Press(panel, greek, 30);
	Check([listener.posted isEqual:@[@"\\P "]] && [gearOpens() isEqual:@"Greek|"],
		  @"stage 3-1: P, 31st custom button and in Greek.30, is pressed there and the gear opens Greek");
	Check([pane showGroup:nil button:p] && [pane.group isEqual:@"Greek"], @"stage 3-3: the API finds P in Greek.30 while it is the 31st custom button");
	[pane showGroup:@"Customized" button:@"u:00000000-0000-0000-0000-000000000001"];
	[pane removeButton:nil];
	Check([store buttonsOfGroup:@"Customized"].count == 30 && [[store buttonWithIdentifier:p].group isEqual:@"Customized"]
		  && [gearOpens() isEqual:@"Customized|"] && [pane.group isEqual:@"Customized"],
		  [NSString stringWithFormat:@"stage 3-1: a custom button before P deleted, P is the 30th: the gear opens Custom (%@)", settings.asked.lastObject]);
	[pane showGroup:@"Math" button:@"Math.0"];
	Check([pane showGroup:@"Greek" button:p] && [pane.group isEqual:@"Customized"] && [pane.buttonIdentifier isEqual:p],
		  @"stage 3-3: the API, asked for P in Greek, chooses it where it is shown now, in Custom");

	// The search of the whole settings: Customized.0 31st shows Custom only; the first deleted, it is chosen.
	[custom removeAllObjects];
	for (NSInteger i = 0; i < 30; i++)
		[custom addObject:@{@"ID": [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012ld", (long)i + 1],
							@"Shapes": @[Shape([NSString stringWithFormat:@"u:00000000-0000-0000-0001-%012ld", (long)i + 1], [NSString stringWithFormat:@"\\c%ld ", (long)i])]}];
	[custom addObject:@{@"ID": @"Customized.0"}];
	[defaults setObject:@{@"Version": @1, @"Custom": custom} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[pane showGroup:@"Math" button:@"Math.0"];
	BOOL groupOnly = ![pane showSearchTarget:@"latexpanel.button.Customized.0"] && [pane.group isEqual:@"Customized"] && pane.buttonIdentifier == nil;
	[pane showGroup:@"Customized" button:@"u:00000000-0000-0000-0000-000000000001"];
	[pane removeButton:nil];
	[pane showGroup:@"Math" button:@"Math.0"];
	Check(groupOnly && [pane showSearchTarget:@"latexpanel.button.Customized.0"] && [pane.group isEqual:@"Customized"] && [pane.buttonIdentifier isEqual:@"Customized.0"],
		  @"stage 3-3: Customized.0, found by the settings search as the 31st, shows Custom only; once it is the 30th, it is chosen");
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

#pragma mark - The default shapes (Default, §2.2, §3.1)

// The catalog of the source tree with Default on Symbols.52 (varnothing, the second shape: no button of two shapes
// has its second one as its default), none on Symbols.12, and for the pictured emptyset a short title its command does
// not have and names apart from it.
static TSLaTeXPanelCatalog *CatalogWithDefault(void)
{
	NSMutableDictionary *plist = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:@(getenv("TS_LATEXPANEL_CATALOG"))]
		options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL];
	for (NSMutableDictionary *group in plist[@"Groups"])
		for (NSMutableDictionary *button in group[@"Buttons"])
			if ([button[@"ID"] isEqual:@"Symbols.52"]) {
				button[@"Default"] = @"Symbols.52/varnothing";
				button[@"Shapes"][0][@"TitleBase"] = @"Nullmenge";
				button[@"Shapes"][0][@"Titles"] = [@{@"Base": @"Empty Set", @"ja": @"空集合"} mutableCopy];
			} else if ([button[@"ID"] isEqual:@"Symbols.12"])
				[button removeObjectForKey:@"Default"];
	return [[TSLaTeXPanelCatalog alloc] initWithPropertyList:plist];
}

static void CheckDefaultShapes(void)
{
	TSLaTeXPanelCatalog *catalog = CatalogWithDefault();
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	NSString *folder = [Work stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu", (unsigned long)++StoreNumber]];
	[NSFileManager.defaultManager createDirectoryAtPath:[folder stringByAppendingPathComponent:@"Library"] withIntermediateDirectories:YES attributes:nil error:NULL];
	TSLaTeXPanelStore *store = [[TSLaTeXPanelStore alloc] initWithDefaults:defaults catalog:catalog libraryFolder:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Library"]]
															 backupFolder:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Backups"]]];
	NSWindow *window = nil;
	TSLaTeXPanelPaneController *pane = MakePane(store, defaults, &window);
	pane.language = @"en";
	id<NSTableViewDelegate> rows = (id<NSTableViewDelegate>)pane;
	NSTableCellView *(^row)(NSString *) = ^NSTableCellView *(NSString *shape) {
		NSArray<TSLaTeXPanelShape *> *shapes = [store buttonWithIdentifier:@"Symbols.52"].shapes;
		for (NSUInteger i = 0; i < shapes.count; i++)
			if ([shapes[i].identifier isEqual:shape])
				return (NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:(NSInteger)i];
		return nil;
	};
	NSString *(^marked)(void) = ^NSString *(void) {
		NSMutableArray *found = [NSMutableArray array];
		for (TSLaTeXPanelShape *shape in [store buttonWithIdentifier:@"Symbols.52"].shapes) {
			NSTextField *mark = [row(shape.identifier) valueForKey:@"defaultMark"];
			if (mark != nil && !mark.hidden && [mark.stringValue isEqual:NSLocalizedString(@"Default", @"")])
				[found addObject:[shape.identifier substringFromIndex:11]];
		}
		return [found componentsJoinedByString:@","];
	};
	NSString *(^label)(NSString *) = ^NSString *(NSString *shape) { return ((NSButton *)[row(shape) valueForKey:@"radio"]).accessibilityLabel ?: @""; };
	NSString *defaultLabel = [NSString stringWithFormat:NSLocalizedString(@"%@, default", @""), [catalog nameOfShape:[[store buttonWithIdentifier:@"Symbols.52"] shapeWithIdentifier:@"Symbols.52/varnothing"]
		inButton:[store buttonWithIdentifier:@"Symbols.52"] language:@"en"]];
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	NSButton *shown = [row(@"Symbols.52/varnothing") valueForKey:@"radio"];
	Check([marked() isEqual:@"varnothing"] && shown.state == NSControlStateValueOn && [label(@"Symbols.52/varnothing") isEqual:defaultLabel]
		  && ![label(@"Symbols.52/emptyset") containsString:@"default"] && ![[row(@"Symbols.52/varnothing") valueForKey:@"defaultMark"] isAccessibilityElement],
		  [NSString stringWithFormat:@"Default: the row of varnothing is marked, shown, and VoiceOver reads it so (%@ | %@)", marked(), label(@"Symbols.52/varnothing")]);
	// The mark stays with the shape whatever is chosen or where it goes; a draft keeps it.
	[pane chooseShape:@"Symbols.52/emptyset"];
	Check([marked() isEqual:@"varnothing"] && ((NSButton *)[row(@"Symbols.52/emptyset") valueForKey:@"radio"]).state == NSControlStateValueOn,
		  [NSString stringWithFormat:@"Default: emptyset chosen, the mark stays on varnothing (%@)", marked()]);
	[pane undo:nil];
	[pane moveShapeAtIndex:1 toIndex:0];
	Check([[store buttonWithIdentifier:@"Symbols.52"].shapes.firstObject.identifier isEqual:@"Symbols.52/varnothing"] && [marked() isEqual:@"varnothing"],
		  [NSString stringWithFormat:@"Default: moved first, the mark goes with it (%@)", marked()]);
	[pane undo:nil];
	[store modifyButton:@"Symbols.52" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) { return [b buttonWithCommand:@"" ofShape:@"Symbols.52/varnothing"]; }];
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	Check([marked() isEqual:@"varnothing"] && [[store buttonWithIdentifier:@"Symbols.52"].displayedShape.identifier isEqual:@"Symbols.52/emptyset"],
		  [NSString stringWithFormat:@"Default: varnothing a draft: emptyset shown, the mark kept (%@)", marked()]);
	[pane resetButton:nil];
	// Deleted: no mark; Undo: back.
	[pane showGroup:@"Symbols" button:@"Symbols.52"];
	[pane selectShape:@"Symbols.52/varnothing"];
	[pane removeShape:nil];
	Check([marked() isEqual:@""] && [store buttonWithIdentifier:@"Symbols.52"].shapes.count == 1, [NSString stringWithFormat:@"Default: varnothing deleted, no mark (%@)", marked()]);
	[pane undo:nil];
	Check([marked() isEqual:@"varnothing"], [NSString stringWithFormat:@"Default: Undo, the mark again (%@)", marked()]);
	// A button without Default has no mark.
	[pane showGroup:@"Symbols" button:@"Symbols.12"];
	BOOL none = YES;
	for (NSInteger i = 0; i < pane.shapeTable.numberOfRows; i++)
		none = none && ((NSTextField *)[(NSTableCellView *)[rows tableView:pane.shapeTable viewForTableColumn:pane.shapeTable.tableColumns.firstObject row:i] valueForKey:@"defaultMark"]).hidden;
	Check(none, @"Default: a button without it has no mark");

	// The search (§3.1): the short titles and the names of the shapes in the language shown.
	NSArray<NSString *> *(^found)(NSString *) = ^NSArray<NSString *> *(NSString *text) {
		[pane setSearchText:text];
		NSMutableArray *buttons = [NSMutableArray array];
		for (NSDictionary *result in [pane valueForKey:@"results"])
			[buttons addObject:result[@"Button"]];
		[pane setSearchText:@""];
		return buttons;
	};
	pane.language = @"ja";
	Check([found(@"スモールキャピタル") containsObject:@"Typeface.3"] && ![found(@"Small Caps") containsObject:@"Typeface.3"],
		  @"search: in Japanese スモールキャピタル finds \\textsc, Small Caps does not");
	Check([found(@"begin…end") containsObject:@"Environments.25"], @"search: the short title begin…end finds its button");
	Check([found(@"Nullmenge") containsObject:@"Symbols.52"] && [found(@"空集合") containsObject:@"Symbols.52"] && ![found(@"Empty Set") containsObject:@"Symbols.52"],
		  @"search: a pictured shape is found by its short title and by its name in Japanese, not by its English name");
	pane.language = @"en";
	Check([found(@"Small Caps") containsObject:@"Typeface.3"] && ![found(@"スモールキャピタル") containsObject:@"Typeface.3"], @"search: in English Small Caps finds \\textsc");
	[store modifyButton:@"Typeface.3" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) { return [b buttonWithCommand:@"\\textsl{#SEL##INS#}" ofShape:@"Typeface.3/textsc"]; }];
	Check(![found(@"Small Caps") containsObject:@"Typeface.3"] && [found(@"\\textsl") containsObject:@"Typeface.3"],
		  [NSString stringWithFormat:@"search: \\textsc edited to \\textsl: not found by Small Caps, found by \\textsl (%@)", found(@"Small Caps")]);
	pane.language = @"ja";
	Check(![found(@"スモールキャピタル") containsObject:@"Typeface.3"], @"search: \\textsc edited to \\textsl: not found by スモールキャピタル");
	[store modifyButton:@"Symbols.52" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) { return [b buttonWithCommand:@"\\O " ofShape:@"Symbols.52/emptyset"]; }];
	Check(![found(@"Nullmenge") containsObject:@"Symbols.52"] && [found(@"\\O") containsObject:@"Symbols.52"], @"search: a pictured shape edited is not found by its short title as it came");
	(void)window;
}

int main(int argc, char **argv) { @autoreleasepool {
	TSInstallAppKitIsolation();
	[NSApplication sharedApplication];
	[NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
	TSInstallPanelEnvironment();
	Work = @(argv[2]);
	Catalog = TSLaTeXPanelStore.sharedStore.catalog;
	CheckPane();
	CheckStageTwo();
	CheckPanel(@(argv[1]));
	CheckInsertionOutcome(@(argv[1]));
	CheckStageThree(@(argv[1]));
	CheckDefaultShapes();
	if (failures) {
		printf("FAIL: %d of %d checks\n", failures, failures + passes);
		return 1;
	}
	printf("PASS: %d checks of Settings › LaTeX Panel and the ways to it from the panel\n", passes);
} return 0; }
