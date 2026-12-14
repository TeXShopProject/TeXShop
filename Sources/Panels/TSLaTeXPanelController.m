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
#import "globals.h"
#import <objc/runtime.h>

// A window of a document that is not a window controller's: a Preview tied to its document by the nib.
@protocol TSLaTeXPanelDocumentWindow
- (nullable id)document;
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

// What makes the VoiceOver actions of a button each time they are asked for (applyButtons).
static const void *TSActionMakerKey = &TSActionMakerKey;
typedef NSArray<NSAccessibilityCustomAction *> *_Nullable (^TSActionMaker)(void);
// Whether a button may show its frame only under the pointer, as LPanelOutlines asks (arrangeControls).
static const void *TSOutlineCandidateKey = &TSOutlineCandidateKey;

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
// The group of the button last pressed, which the settings open at.
@property (copy) NSString *lastGroup;
// The two groups of buttons: symbols above, environments below. Each shows the page chosen with the
// segmented control above it.
@property (strong) NSArray<NSTabView *> *buttonPages;
@property (strong) NSArray<NSSegmentedControl *> *pageChoosers;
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
// active and on the active Space. Covered by other windows, it is still shown.
@property (nonatomic, readonly) BOOL referenceShown;
// Whether the panel was shown as it last followed the screen (followScreenAfter:), to find it being shown again.
@property BOOL followedShown;
// Whether the panel fitted inside the screen it goes by as it was hidden: only then is it marked when it no longer fits
// (keepOnScreenPending), never a panel moved partly off its screen before.
@property BOOL fitWhenHidden;
// Whether the panel, hidden, no longer fits inside the screen it goes by though it did as it was hidden: kept inside
// the screen it is shown on next.
@property BOOL keepOnScreenPending;
@end

// The custom buttons: 5 rows of 6, tags 0-29 from the top left, row by row.
static const NSInteger TSCustomRows = 5, TSCustomColumns = 6;

// The title a compiled panel gave a cell, kept before the panel shows its own.
static const void *TSCompiledTitleKey = &TSCompiledTitleKey;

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
}

- (NSMatrix *)matrixOfGroup:(NSString *)group
{
	NSDictionary<NSString *, NSMatrix *> *matrices = @{TSLaTeXPanelGroupMath: mathbuttonmatrix, TSLaTeXPanelGroupSymbols: symbolsbuttonmatrix,
		TSLaTeXPanelGroupGreek: greekbuttonmatrix, TSLaTeXPanelGroupInternational: intlbuttonmatrix,
		TSLaTeXPanelGroupFunctions: functionsbuttonmatrix, TSLaTeXPanelGroupEnvironments: environbuttonmatrix,
		TSLaTeXPanelGroupTypeface: typefacebuttonmatrix, TSLaTeXPanelGroupCustomized: custombuttonmatrix};
	return matrices[group];
}

- (NSString *)groupOfMatrix:(NSMatrix *)matrix
{
	for (NSString *group in [TSLaTeXPanelStore sharedStore].catalog.groups)
		if ([self matrixOfGroup:group] == matrix)
			return group;
	return nil;
}

// The compiled panels have 4 rows of 4 custom buttons; there are 5 rows of 6, made from the first.
- (void)widenCustomButtons
{
	NSMatrix *matrix = custombuttonmatrix;
	NSButtonCell *prototype = [[matrix cellWithTag:0] copy];
	if (prototype == nil || ([matrix numberOfRows] == TSCustomRows && [matrix numberOfColumns] == TSCustomColumns))
		return;
	[matrix renewRows:TSCustomRows columns:TSCustomColumns];
	for (NSInteger row = 0; row < TSCustomRows; row++)
		for (NSInteger column = 0; column < TSCustomColumns; column++) {
			NSButtonCell *cell = [prototype copy];
			[cell setTag:row * TSCustomColumns + column];
			[cell setTitle:@""];
			[matrix putCell:cell atRow:row column:column];
		}
}

// The buttons as the store has them: what each shows (a picture, the compiled panel's title, the name of what it
// inserts or a few of its characters), whether it can be pressed, and the chevron and VoiceOver actions of a button
// with other shapes.
- (void)applyButtons
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	TSLaTeXPanelCatalog *catalog = store.catalog;
	BOOL onHover = [[NSUserDefaults standardUserDefaults] boolForKey:LPanelOutlinesKey];
	for (NSString *group in catalog.groups) {
		NSMatrix *matrix = [self matrixOfGroup:group];
		BOOL custom = [group isEqualToString:TSLaTeXPanelGroupCustomized];
		for (NSButtonCell *cell in [matrix cells]) {
			NSString *compiled = objc_getAssociatedObject(cell, TSCompiledTitleKey);
			if (compiled == nil) {
				compiled = [cell title] ?: @"";
				objc_setAssociatedObject(cell, TSCompiledTitleKey, compiled, OBJC_ASSOCIATION_COPY_NONATOMIC);
			}
			TSLaTeXPanelButton *button = [store buttonOfTag:[cell tag] inGroup:group];
			if (custom) {
				// The custom buttons in use are outlined whether or not LPanelOutlines is NO; the others are empty.
				// Their frames are shown as the other buttons' (TSShowsOutlineOnHover).
				BOOL used = button != nil;
				[cell setShowsBorderOnlyWhileMouseInside:NO];
				[cell setBordered:used];
				objc_setAssociatedObject(cell, TSOutlineOnHoverKey, used && onHover ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
				if (!used) {
					[cell setEnabled:NO];
					[cell setTitle:@""];
					[cell setImage:nil];
					[cell setAccessibilityElement:NO];
					[cell setAccessibilityLabel:nil];
					[cell setAccessibilityCustomActions:nil];
					objc_setAssociatedObject(cell, TSActionMakerKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
					if ([cell class] == [TSLaTeXPanelVariantButtonCell class])
						object_setClass(cell, [TSLaTeXPanelButtonCell class]);
					continue;
				}
			}
			if (button == nil) {
				// A place with no button (tags 8 and 9 of Symbols, where the compiled panel still has | and \|) is
				// empty, as the empty places of the Greek and International pages: no frame, nothing to press or read.
				// VoiceOver passes over it: the matrix leaves it out of its children.
				[cell setShowsBorderOnlyWhileMouseInside:NO];
				[cell setBordered:NO];
				[cell setEnabled:NO];
				[cell setTitle:@""];
				[cell setImage:nil];
				[cell setAccessibilityElement:NO];
				[cell setAccessibilityLabel:nil];
				[cell setAccessibilityCustomActions:nil];
				objc_setAssociatedObject(cell, TSOutlineCandidateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
				objc_setAssociatedObject(cell, TSOutlineOnHoverKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
				objc_setAssociatedObject(cell, TSActionMakerKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
				if ([cell class] == [TSLaTeXPanelVariantButtonCell class])
					object_setClass(cell, [TSLaTeXPanelButtonCell class]);
				continue;
			}
			TSLaTeXPanelFace *face = [catalog faceOfButton:button compiledTitle:compiled language:nil];
			NSString *pictureName = face.pictureName;
			NSImage *picture = pictureName != nil ? [NSImage imageNamed:pictureName] : nil;
			if (picture != nil) {
				[cell setTitle:@""];
				[cell setImage:picture];
				[cell setImagePosition:NSImageOnly];
			} else {
				[cell setImage:nil];
				[cell setImagePosition:NSNoImage];
				[cell setTitle:[face.title length] ? face.title : TSLaTeXPanelCommandName(button.displayedShape.command ?: @"")];
			}
			[cell setEnabled:face.enabled];
			[cell setAccessibilityElement:YES];
			[cell setAccessibilityLabel:face.accessibilityLabel];
			NSArray<TSLaTeXPanelShape *> *shapes = button.usableShapes;
			if ([shapes count] >= 2)
				object_setClass(cell, [TSLaTeXPanelVariantButtonCell class]);
			else if ([cell class] == [TSLaTeXPanelVariantButtonCell class])
				object_setClass(cell, [TSLaTeXPanelButtonCell class]);
			// VoiceOver offers Insert, each shape of a button with other shapes, and Edit This Button, made each time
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
}

- (void)windowDidLoad
{
	NSInteger			i;
	NSPoint		aPoint;

	[super windowDidLoad];
	[[NSNotificationCenter defaultCenter] addObserver: self selector:@selector(panelDidMove:)
												 name:NSWindowDidMoveNotification object:[self window]];
	[[NSNotificationCenter defaultCenter] addObserver: self selector:@selector(panelWillClose:)
												 name:NSWindowWillCloseNotification object:[self window]];
	// The buttons follow the store: the settings, a shape chosen, a change from outside.
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(buttonsDidChange:)
												 name:TSLaTeXPanelButtonsDidChangeNotification object:nil];

	// result = [[self window] setFrameAutosaveName:LatexPanelNameKey];
	aPoint.x = [[NSUserDefaults standardUserDefaults] floatForKey:PanelOriginXKey];
	aPoint.y = [[NSUserDefaults standardUserDefaults] floatForKey:PanelOriginYKey];
	[[self window] setFrameOrigin: aPoint];
	[[self window] setHidesOnDeactivate: YES];
	// [self window] is actually an NSPanel, so it responds to the message below
	[(NSPanel *)[self window] setBecomesKeyOnlyIfNeeded: YES];

	notifcenter=[NSNotificationCenter defaultCenter];
	[self widenCustomButtons];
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
	// Always Show Button Outlines, from the settings, is followed at once.
	[[NSUserDefaults standardUserDefaults] addObserver:self forKeyPath:LPanelOutlinesKey options:0 context:(void *)TSOutlineCandidateKey];
	self.observesOutlines = YES;
	// The right-click menu of every button.
	for (NSString *group in [TSLaTeXPanelStore sharedStore].catalog.groups) {
		NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
		[menu setDelegate:self];
		[[self matrixOfGroup:group] setMenu:menu];
	}
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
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
	if (![faces isEqualToArray:self.laidOutFaces ?: @[]])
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

- (void)insert:(NSString *)command
{
	[notifcenter postNotificationName:@"completionpanel" object:command];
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
	return nil;
}

// Choosing a shape, with the chevron's menu or VoiceOver: it is kept and inserted. A shape that is gone or became a
// draft is neither (a beep); with read-only settings it is inserted and not kept.
- (void)chooseShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	TSLaTeXPanelChoice choice = [store chooseShape:shapeIdentifier ofButton:buttonIdentifier];
	TSLaTeXPanelShape *shape = [[store buttonWithIdentifier:buttonIdentifier] shapeWithIdentifier:shapeIdentifier];
	if (choice == TSLaTeXPanelChoiceUnavailable || ![shape isUsable]) {
		NSBeep();
		return;
	}
	[self insert:shape.command];
}

// The VoiceOver actions of a button, made from the store as saved: Insert, one for each usable shape when it has two
// or more, and Edit This Button; none for a button with no usable shape (only drafts), which cannot be pressed and so
// has no right-click menu either (§3.2). Used, an action has what is typed in the settings saved first; it is done
// only when the button, found again by its ID among those of its group wherever it moved, would have it again (Insert
// of the same shape inserting the same, the shape among its usable shapes inserting the same, Edit This Button of a
// button that can still be pressed); else it inserts nothing, keeps nothing, asks the settings for nothing, fails and
// tells VoiceOver to ask for the actions again.
- (nullable NSArray<NSAccessibilityCustomAction *> *)actionsOfTag:(NSInteger)tag inGroup:(NSString *)group matrix:(nullable NSMatrix *)matrix
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	[store takeInStoredValue];
	TSLaTeXPanelButton *button = [store buttonOfTag:tag inGroup:group];
	if (button == nil)
		return nil;
	if (![button isUsable])
		return @[];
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
			weakSelf.lastGroup = group;
			[weakSelf insert:command];
			return YES;
		}]];
	}
	NSArray<TSLaTeXPanelShape *> *shapes = button.usableShapes;
	if ([shapes count] >= 2)
		for (TSLaTeXPanelShape *shape in shapes) {
			NSString *shapeIdentifier = shape.identifier, *command = shape.command;
			[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:[button spokenNameOfShape:shape] handler:^BOOL{
				TSLaTeXPanelButton *now = again();
				TSLaTeXPanelShape *chosen = [now shapeWithIdentifier:shapeIdentifier];
				if (now == nil || [now.usableShapes count] < 2 || ![chosen isUsable] || ![chosen.command isEqualToString:command])
					return fail();
				weakSelf.lastGroup = group;
				[weakSelf chooseShape:shapeIdentifier ofButton:buttonIdentifier];
				return YES;
			}]];
		}
	[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:NSLocalizedString(@"Edit This Button…", @"LaTeX Panel: opens the button in Settings") handler:^BOOL{
		TSLaTeXPanelButton *now = again();
		if (now == nil || ![now isUsable])
			return fail();
		weakSelf.lastGroup = group;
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

// Insert “…”, the shapes of a button with other shapes, and Edit This Button…, made from the store as saved after what
// is typed in the settings is saved; nothing for a place with no button.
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
	// The button is the one clicked, found again by its ID after what is typed in the settings is saved; one that can
	// no longer be pressed has no menu.
	[store takeInStoredValue];
	NSString *identifier = [store buttonOfTag:tag inGroup:group].identifier;
	if (identifier == nil)
		return;
	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelWillMakeMenuNotification object:self];
	[store takeInStoredValue];
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:identifier];
	if (![button isUsable])
		return;
	TSLaTeXPanelShapeChoice *(^choice)(TSLaTeXPanelShape *_Nullable) = ^TSLaTeXPanelShapeChoice *(TSLaTeXPanelShape *shape) {
		TSLaTeXPanelShapeChoice *one = [[TSLaTeXPanelShapeChoice alloc] init];
		one.button = button.identifier;
		one.shape = shape.identifier ?: @"";
		one.group = group;
		return one;
	};
	TSLaTeXPanelShape *displayed = button.displayedShape;
	if ([displayed isUsable]) {
		NSMenuItem *insert = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Insert “%@”", @""), TSLaTeXPanelShapeName(displayed.command)]
														action:@selector(insertFromMenu:) keyEquivalent:@""];
		[insert setTarget:self];
		[insert setRepresentedObject:choice(displayed)];
		[menu addItem:insert];
	}
	if ([button.usableShapes count] >= 2) {
		[menu addItem:[NSMenuItem separatorItem]];
		for (TSLaTeXPanelShape *shape in button.usableShapes) {
			NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[button spokenNameOfShape:shape] action:@selector(chooseShapeFromMenu:) keyEquivalent:@""];
			[item setTarget:self];
			[item setRepresentedObject:choice(shape)];
			[item setState:[shape.identifier isEqualToString:displayed.identifier ?: @""] ? NSControlStateValueOn : NSControlStateValueOff];
			[menu addItem:item];
		}
	}
	if ([menu numberOfItems] > 0)
		[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem *edit = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Edit This Button…", @"") action:@selector(editFromMenu:) keyEquivalent:@""];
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
	self.lastGroup = choice.group;
	[self insert:shape.command];
}

// Edit This Button, used: what is typed in the settings is saved, and the settings show the button by its ID only when
// its group still shows it and it can still be pressed (§3.1, as VoiceOver's action); else nothing is looked for (a
// beep).
- (void)editFromMenu:(NSMenuItem *)item
{
	TSLaTeXPanelShapeChoice *choice = [item representedObject];
	if (![choice isKindOfClass:[TSLaTeXPanelShapeChoice class]])
		return;
	TSLaTeXPanelButton *now = [self buttonAgain:choice.button inGroup:choice.group];
	if (now == nil || ![now isUsable]) {
		NSBeep();
		return;
	}
	self.lastGroup = choice.group;
	[[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:choice.group button:choice.button] send];
}

// The gear: the settings at the group of the button last pressed, or of the page shown above.
- (void)openSettings:(id)sender
{
	NSString *group = self.lastGroup;
	if (group == nil) {
		NSInteger page = [self.pageChoosers.firstObject selectedSegment];
		NSArray<NSString *> *groups = [TSLaTeXPanelStore sharedStore].catalog.groups;
		group = page >= 0 && page < (NSInteger)[groups count] ? groups[(NSUInteger)page] : nil;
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
	self.lastGroup = choice.group;
	[self chooseShape:choice.shape ofButton:choice.button];
}

// The menu of a button's usable shapes, below the button as the menu of a pull-down button, the shape shown checked.
- (void)showShapesOf:(TSLaTeXPanelButton *)button in:(NSMatrix *)matrix frame:(NSRect)frame
{
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
	TSLaTeXPanelShape *displayed = button.displayedShape;
	for (TSLaTeXPanelShape *shape in button.usableShapes) {
		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[button spokenNameOfShape:shape]
													  action:@selector(chooseShapeFromMenu:) keyEquivalent:@""];
		TSLaTeXPanelShapeChoice *choice = [[TSLaTeXPanelShapeChoice alloc] init];
		choice.button = button.identifier;
		choice.shape = shape.identifier;
		choice.group = button.group;
		[item setTarget:self];
		[item setRepresentedObject:choice];
		[item setState:[shape.identifier isEqualToString:displayed.identifier] ? NSControlStateValueOn : NSControlStateValueOff];
		// The picture of the shape before its command, in the title: the menu draws no image of an item here.
		NSString *pictureName = shape.shownPictureName;
		NSImage *picture = pictureName != nil ? [[NSImage imageNamed:pictureName] copy] : nil;
		if (picture != nil) {
			NSFont *font = [NSFont menuFontOfSize:0];
			[picture setSize:NSMakeSize(20, 24.7)];
			NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
			[attachment setImage:picture];
			[attachment setBounds:NSMakeRect(0, round(([font capHeight] - 24.7) / 2), 20, 24.7)];
			NSMutableAttributedString *title = [[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];
			[title appendAttributedString:[[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:[item title]]
				attributes:@{NSFontAttributeName: font}]];
			[item setAttributedTitle:title];
		}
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
	TSLaTeXPanelButton *pressed = [store buttonOfTag:[cell tag] inGroup:group];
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
	self.lastGroup = group;
	if (corner) {
		// The menu is made from the store as saved, and a shape chosen is found in it again. Fewer than two shapes
		// now: no menu, and nothing inserted.
		if ([button.usableShapes count] >= 2)
			[self showShapesOf:button in:matrix frame:frame];
		return;
	}
	TSLaTeXPanelShape *shape = button.displayedShape;
	if ([shape isUsable])
		[self insert:shape.command];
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

- (void)textWindowDidBecomeKey:(NSNotification *)note
{
    
	// if latex panel is hidden, show it
	if (shown)
		[self followScreenAfter:^{
			self.panelOpen = YES;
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
	[self showWithSourceInFront:[[self class] isSourceWindowInFrontOf:[NSApp orderedWindows]]];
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
// state they follow, from the panel being open, TeXShop active and the panel on the active Space, never from its
// window being visible.
- (BOOL)referenceShown
{
	return self.panelOpen && !self.applicationInactive && self.onActiveSpace;
}

- (BOOL)onActiveSpace
{
	return ![self isWindowLoaded] || [[self window] isOnActiveSpace];
}

- (void)setPanelOpen:(BOOL)panelOpen
{
	_panelOpen = panelOpen;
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

// TeXShop inactive, AppKit hides the panel, which stays open: by the screen of its place, neither kept on a screen nor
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
	self.toBeLaidOutAgain = YES;
	if (!self.laysOutPages)
		[self followScreenAfter:nil];
}

// The one place the panel follows the screen it goes by: `change` (a layout, showing or hiding the panel) is done
// first, the notices of the window meanwhile only marking the screen to be asked; then the screen is asked and, while
// it has changed, the panel is laid out again by it, a few rounds at most, as the panel's new size may put it on
// another screen. Asked during that, `change` is done at once and the screen is asked in the rounds already going.
// Last, the one place the panel is found shown again, however that came (the menu, a source window, TeXShop or the
// Space becoming active): kept inside its screen then if it no longer fit as it was hidden (keepOnScreenPending).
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
	if (hiddenNow) {
		NSPoint kept;
		self.fitWhenHidden = [self originKeptOnScreen:&kept] && NSEqualPoints(kept, [[self window] frame].origin);
	}
	if (shownAgain && self.keepOnScreenPending)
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
	// screen it is shown on next if it does not fit now though it did as it was hidden. Hidden, it is found here
	// whenever it is laid out again, as it is when the screen of its place changes, the one screen it goes by then.
	if (!self.referenceShown) {
		self.keepOnScreenPending = self.fitWhenHidden && !NSEqualPoints(placed, origin);
		return;
	}
	self.keepOnScreenPending = NO;
	if (!NSEqualPoints(placed, origin))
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

	for (NSMatrix *matrix in @[mathbuttonmatrix, symbolsbuttonmatrix, greekbuttonmatrix, intlbuttonmatrix,
							   functionsbuttonmatrix, environbuttonmatrix, typefacebuttonmatrix, custombuttonmatrix]) {
		// The custom buttons in use may change when the store does (buttonsDidChange:, applyButtons).
		for (NSButtonCell *cell in [matrix cells]) {
			if ([cell class] == [NSButtonCell class])
				object_setClass(cell, [TSLaTeXPanelButtonCell class]);
			[cell setBezelStyle:NSBezelStyleToolbar];
			// The panel, not AppKit, shows the frame under the pointer (TSShowsOutlineOnHover): AppKit draws the
			// frame of every bordered button, and the button fills it where the pointer is.
			// Any button with a frame may show it only under the pointer, as LPanelOutlines asks (applyOutlines).
			if (([cell showsBorderOnlyWhileMouseInside] || [cell isBordered]) && [cell isEnabled] && matrix != custombuttonmatrix) {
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
	[self layoutPagesKeepingTop:NO];
	for (NSUInteger i = 0; i < [pages count]; i++) {
		[pages[i] selectTabViewItemAtIndex:0];
		[choosers[i] setSelectedSegment:0];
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
	// pointer (or all the time when LPanelOutlines is NO; TSLaTeXPanelButtonCell), and the symbols and words
	// are in the color of text, not in the gray AppKit gives a title whose frame is hidden. The buttons are a
	// little apart so that two frames never touch.
	NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
	[centered setAlignment:NSTextAlignmentCenter];
	[centered setLineBreakMode:NSLineBreakByTruncatingMiddle];
	// The words in the regular size of text, as in the segmented controls; each page of words as wide as its
	// widest word needs, with room for the chevron when a button has other shapes, and no wider than the screen
	// leaves. The custom buttons take the cells of the Functions buttons as they are: their own titles are shortened.
	NSArray<NSMatrix *> *words = @[functionsbuttonmatrix, environbuttonmatrix, typefacebuttonmatrix];
	NSFont *wordFont = [NSFont systemFontOfSize:[NSFont systemFontSize]];
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSScreen *screen = [TSLaTeXPanelLayout referenceScreenWithKeptOrigin:NSMakePoint([defaults floatForKey:PanelOriginXKey], [defaults floatForKey:PanelOriginYKey])];
	CGFloat chrome = NSWidth([window frame]) - NSWidth([content bounds]);
	CGFloat widest = screen != nil ? [TSLaTeXPanelLayout maximumGroupWidthOnScreen:screen] - chrome : CGFLOAT_MAX;
	for (NSMatrix *matrix in words) {
		NSMutableArray<NSString *> *titles = [NSMutableArray array];
		BOOL variant = NO;
		for (NSButtonCell *cell in [matrix cells]) {
			[cell setFont:wordFont];
			[titles addObject:[cell title]];
			variant = variant || [cell isKindOfClass:[TSLaTeXPanelVariantButtonCell class]];
		}
		CGFloat width = [TSLaTeXPanelLayout cellWidthForTitles:titles font:wordFont
			leastWidth:[objc_getAssociatedObject(matrix, TSLeastCellWidthKey) doubleValue] hasVariant:variant
			   columns:[matrix numberOfColumns] maximumGroupWidth:widest];
		[matrix setCellSize:NSMakeSize(width, [matrix cellSize].height)];
	}
	for (NSButtonCell *cell in [custombuttonmatrix cells])
		[cell setFont:wordFont];
	[custombuttonmatrix setCellSize:[functionsbuttonmatrix cellSize]];
	// A title of a symbol or an accent is set smaller, down to 9 points, before its middle is left out.
	for (NSMatrix *matrix in @[mathbuttonmatrix, symbolsbuttonmatrix, greekbuttonmatrix, intlbuttonmatrix]) {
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
	for (NSMatrix *matrix in @[mathbuttonmatrix, symbolsbuttonmatrix, greekbuttonmatrix, intlbuttonmatrix,
							   functionsbuttonmatrix, environbuttonmatrix, typefacebuttonmatrix, custombuttonmatrix]) {
		for (NSButtonCell *cell in [matrix cells])
			if ([[cell title] length])
				[cell setAttributedTitle:[[NSAttributedString alloc] initWithString:[cell title] attributes:@{
					NSFontAttributeName: [cell font] ?: [NSFont systemFontOfSize:[NSFont smallSystemFontSize]],
					NSForegroundColorAttributeName: [NSColor labelColor], NSParagraphStyleAttributeName: centered}]];
		[matrix sizeToCells];
		[matrix setNeedsDisplay:YES];
	}
	[self trackPointer];

	NSMutableArray<NSValue *> *pageSizes = [NSMutableArray array], *controls = [NSMutableArray array];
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
	const CGFloat margin = TSLaTeXPanelMargin;
	// A group wider than the screen allows scrolls sideways; a window larger than the screen even so scrolls whole.
	NSRect visible = [TSLaTeXPanelLayout visibleFrameOfScreen:screen];
	NSRect probe = [window frameRectForContentRect:NSMakeRect(0, 0, 100, 100)];
	TSLaTeXPanelFit *fit = [TSLaTeXPanelLayout fitGroups:pageSizes controls:controls spacing:12 margin:margin
												  frame:NSMakeSize(NSWidth(probe) - 100, NSHeight(probe) - 100) visible:visible.size];
	NSView *container = [self containerForFit:fit];
	NSSize contentSize = fit.contentSize;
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
