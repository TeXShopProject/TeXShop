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

@implementation TSLaTeXPanelButtonCell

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

// What makes the VoiceOver actions of a button with other shapes each time they are asked for (applyButtons).
static const void *TSActionMakerKey = &TSActionMakerKey;
typedef NSArray<NSAccessibilityCustomAction *> *_Nullable (^TSActionMaker)(void);

// The corner of a button with other shapes, where the chevron is and a click opens the menu.
static NSRect TSVariantCorner(NSRect frame, BOOL flipped)
{
	const CGFloat side = TSLaTeXPanelVariantCorner;
	return NSMakeRect(NSMaxX(frame) - side, flipped ? NSMaxY(frame) - side : NSMinY(frame), side, side);
}

@implementation TSLaTeXPanelVariantButtonCell

// A title keeps clear of the corner of the chevron.
- (NSArray<NSAccessibilityCustomAction *> *)accessibilityCustomActions
{
	TSActionMaker make = objc_getAssociatedObject(self, TSActionMakerKey);
	return make != nil ? make() : [super accessibilityCustomActions];
}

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

// The shape a menu item or a VoiceOver action of a button chooses.
@interface TSLaTeXPanelShapeChoice : NSObject
@property (copy) NSString *button;
@property (copy) NSString *shape;
@end

@implementation TSLaTeXPanelShapeChoice
@end

@interface TSLaTeXPanelController ()
// The two groups of buttons: symbols above, environments below. Each shows the page chosen with the
// segmented control above it.
@property (strong) NSArray<NSTabView *> *buttonPages;
@property (strong) NSArray<NSSegmentedControl *> *pageChoosers;
// The owners of the tracking areas of the matrices of buttons.
@property (strong) NSMutableArray<TSLaTeXPanelPointerWatcher *> *pointerWatchers;
// The place of the button that opens the LaTeX Panel settings, beside the segmented control of the lower group;
// hidden until the settings have their pane.
@property (strong) NSButton *settingsButton;
// What the layout depends on as it was last laid out: the titles of the buttons and which have other shapes.
@property (copy) NSArray<NSString *> *laidOutFaces;
@end

// The custom buttons: 5 rows of 6, tags 0-29 from the top left, row by row.
static const NSInteger TSCustomRows = 5, TSCustomColumns = 6;

// The title a compiled panel gave a cell, kept before the panel shows its own.
static const void *TSCompiledTitleKey = &TSCompiledTitleKey;

@implementation TSLaTeXPanelController

static id _sharedInstance = nil;

+ (id)sharedInstance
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

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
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
					[cell setAccessibilityLabel:nil];
					[cell setAccessibilityCustomActions:nil];
					objc_setAssociatedObject(cell, TSActionMakerKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
					if ([cell class] == [TSLaTeXPanelVariantButtonCell class])
						object_setClass(cell, [TSLaTeXPanelButtonCell class]);
					continue;
				}
			}
			if (button == nil)
				continue;
			TSLaTeXPanelFace *face = [catalog faceOfButton:button compiledTitle:compiled language:nil];
			NSImage *picture = face.pictureName != nil ? [NSImage imageNamed:face.pictureName] : nil;
			if (picture != nil) {
				[cell setTitle:@""];
				[cell setImage:picture];
				[cell setImagePosition:NSImageOnly];
			} else {
				[cell setImage:nil];
				[cell setImagePosition:NSNoImage];
				[cell setTitle:[face.title length] ? face.title : TSLaTeXPanelPlainCommand(button.displayedShape.command)];
			}
			[cell setEnabled:face.enabled];
			[cell setAccessibilityLabel:face.accessibilityLabel];
			NSArray<TSLaTeXPanelShape *> *shapes = button.usableShapes;
			if ([shapes count] >= 2) {
				object_setClass(cell, [TSLaTeXPanelVariantButtonCell class]);
				// VoiceOver offers each shape as an action of the button, made each time they are asked for from the
				// store as saved, and found again when used.
				__weak TSLaTeXPanelController *weakSelf = self;
				__weak NSMatrix *weakMatrix = matrix;
				NSInteger tag = [cell tag];
				TSActionMaker make = ^NSArray<NSAccessibilityCustomAction *> *{
					return [weakSelf shapeActionsOfTag:tag inGroup:group matrix:weakMatrix];
				};
				objc_setAssociatedObject(cell, TSActionMakerKey, make, OBJC_ASSOCIATION_COPY_NONATOMIC);
			} else {
				if ([cell class] == [TSLaTeXPanelVariantButtonCell class])
					object_setClass(cell, [TSLaTeXPanelButtonCell class]);
				[cell setAccessibilityCustomActions:nil];
				objc_setAssociatedObject(cell, TSActionMakerKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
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
	[self arrangeControls];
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

// The VoiceOver actions of a button: one for each usable shape of the store as saved, nil with fewer than two. Used,
// an action has what is typed in the settings saved first; when its shape is then gone or inserts something else,
// it inserts nothing, keeps nothing, fails and tells VoiceOver to ask for the actions again.
- (nullable NSArray<NSAccessibilityCustomAction *> *)shapeActionsOfTag:(NSInteger)tag inGroup:(NSString *)group matrix:(nullable NSMatrix *)matrix
{
	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];
	[store takeInStoredValue];
	TSLaTeXPanelButton *button = [store buttonOfTag:tag inGroup:group];
	NSArray<TSLaTeXPanelShape *> *shapes = button.usableShapes;
	if ([shapes count] < 2)
		return nil;
	NSMutableArray<NSAccessibilityCustomAction *> *actions = [NSMutableArray array];
	__weak TSLaTeXPanelController *weakSelf = self;
	__weak NSMatrix *weakMatrix = matrix;
	for (TSLaTeXPanelShape *shape in shapes) {
		NSString *buttonIdentifier = button.identifier, *shapeIdentifier = shape.identifier, *command = shape.command;
		[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:TSLaTeXPanelPlainCommand(command) handler:^BOOL{
			[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelWillMakeMenuNotification object:weakSelf];
			[store takeInStoredValue];
			// The action is done only when the actions made again would have it: the same button at this place, with
			// other shapes, and this shape among them inserting the same command.
			TSLaTeXPanelButton *again = [store buttonOfTag:tag inGroup:group];
			TSLaTeXPanelShape *now = [again shapeWithIdentifier:shapeIdentifier];
			if (!TSLaTeXPanelIdentifiersMatch(again.identifier, buttonIdentifier) || [again.usableShapes count] < 2
				|| ![now isUsable] || ![now.command isEqualToString:command]) {
				if (weakMatrix != nil)
					NSAccessibilityPostNotification(weakMatrix, NSAccessibilityLayoutChangedNotification);
				return NO;
			}
			[weakSelf chooseShape:shapeIdentifier ofButton:buttonIdentifier];
			return YES;
		}]];
	}
	return actions;
}

- (void)chooseShapeFromMenu:(NSMenuItem *)item
{
	TSLaTeXPanelShapeChoice *choice = [item representedObject];
	if ([choice isKindOfClass:[TSLaTeXPanelShapeChoice class]])
		[self chooseShape:choice.shape ofButton:choice.button];
}

// The menu of a button's usable shapes, below the button as the menu of a pull-down button, the shape shown checked.
- (void)showShapesOf:(TSLaTeXPanelButton *)button in:(NSMatrix *)matrix frame:(NSRect)frame
{
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
	TSLaTeXPanelShape *displayed = button.displayedShape;
	for (TSLaTeXPanelShape *shape in button.usableShapes) {
		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:TSLaTeXPanelPlainCommand(shape.command)
													  action:@selector(chooseShapeFromMenu:) keyEquivalent:@""];
		TSLaTeXPanelShapeChoice *choice = [[TSLaTeXPanelShapeChoice alloc] init];
		choice.button = button.identifier;
		choice.shape = shape.identifier;
		[item setTarget:self];
		[item setRepresentedObject:choice];
		[item setState:[shape.identifier isEqualToString:displayed.identifier] ? NSControlStateValueOn : NSControlStateValueOff];
		// The picture of the shape before its command, in the title: the menu draws no image of an item here.
		NSImage *picture = shape.shownPictureName != nil ? [[NSImage imageNamed:shape.shownPictureName] copy] : nil;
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
	TSLaTeXPanelButton *button = group != nil && cell != nil ? [store buttonOfTag:[cell tag] inGroup:group] : nil;
	if (button == nil)
		return;
	if ([button.usableShapes count] >= 2) {
		NSInteger row, column;
		NSEvent *event = [NSApp currentEvent];
		if ([matrix getRow:&row column:&column ofCell:cell] && [event window] == [matrix window]
			&& ([event type] == NSEventTypeLeftMouseUp || [event type] == NSEventTypeLeftMouseDown)) {
			NSRect frame = [matrix cellFrameAtRow:row column:column];
			NSPoint point = [matrix convertPoint:[event locationInWindow] fromView:nil];
			if (NSMouseInRect(point, TSVariantCorner(frame, [matrix isFlipped]), [matrix isFlipped])) {
				// What is typed in the settings is saved first; the menu is made from the store as it then is, and
				// a shape chosen is found in it again.
				[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelWillMakeMenuNotification object:self];
				[store takeInStoredValue];
				button = [store buttonOfTag:[cell tag] inGroup:group];
				if (button == nil)
					return;
				// Fewer than two shapes now: no menu, and nothing inserted.
				if ([button.usableShapes count] >= 2)
					[self showShapesOf:button in:matrix frame:frame];
				return;
			}
		}
	}
	TSLaTeXPanelShape *shape = button.displayedShape;
	if (shape != nil)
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
    {
		[[self window] orderFront:self];
    }
}

- (void)pdfWindowDidBecomeKey:(NSNotification *)note
{
	// if latex panel is visible, hide it
	if (shown)
		[[self window] orderOut:self];
}

- (IBAction)showWindow:(id)sender
{
	shown = YES;
	[super showWindow:sender];
}

- (void)hideWindow:(id)sender
{
	shown = NO;
	[[self window] close];
}

- (void)panelWillClose:(NSNotification *)notification
{
        shown = NO;
        NSMenuItem *myItem = [[NSApp windowsMenu] itemWithTitle:NSLocalizedString(@"Close LaTeX Panel", @"Close LaTeX Panel")];
        [myItem  setTitle:NSLocalizedString(@"LaTeX Panel...", @"LaTeX Panel...")];
        [myItem setTag:0];
}

- (void)panelDidMove:(NSNotification *)notification
{
	NSRect	myFrame;
	CGFloat	x, y;

	myFrame = [[self window] frame];
	x = myFrame.origin.x; y = myFrame.origin.y;
	[[NSUserDefaults standardUserDefaults] setFloat:x forKey:PanelOriginXKey];
	[[NSUserDefaults standardUserDefaults] setFloat:y forKey:PanelOriginYKey];
	// [[self window] saveFrameUsingName:@"theLatexPanel"];
}

- (void)setIconTemplate:(BOOL)value
{
	// The pictures of the symbols have an image for each appearance (applyButtons), so they need no
	// template in dark appearance.
}

#pragma mark Layout

static const CGFloat TSLaTeXPanelMargin = 20;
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
		// The custom buttons in use may change when the store does (buttonsDidChange:).
		BOOL onHover = matrix == custombuttonmatrix && [[NSUserDefaults standardUserDefaults] boolForKey:LPanelOutlinesKey];
		for (NSButtonCell *cell in [matrix cells]) {
			if ([cell class] == [NSButtonCell class])
				object_setClass(cell, [TSLaTeXPanelButtonCell class]);
			[cell setBezelStyle:NSBezelStyleToolbar];
			// The panel, not AppKit, shows the frame under the pointer (TSShowsOutlineOnHover): AppKit draws the
			// frame of every bordered button, and the button fills it where the pointer is.
			if ([cell showsBorderOnlyWhileMouseInside] && [cell isEnabled]) {
				[cell setShowsBorderOnlyWhileMouseInside:NO];
				[cell setBordered:YES];
				objc_setAssociatedObject(cell, TSOutlineOnHoverKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			}
			onHover = onHover || TSShowsOutlineOnHover(cell);
		}
		[matrix setIntercellSpacing:NSMakeSize(4, 4)];
		// The width of the words' buttons in the compiled panel, the least they have (layoutPages).
		objc_setAssociatedObject(matrix, TSLeastCellWidthKey, @([matrix cellSize].width), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		// A matrix whose buttons show their frames under the pointer is drawn again as the pointer enters it,
		// moves over it and leaves it, so that the filled frame follows the pointer. Its tracking area is
		// as large as the matrix (layoutPages).
		if (!onHover)
			continue;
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
	// The place of the button that opens the LaTeX Panel settings, at the right of the segmented control of the
	// lower group. Hidden until the settings have their pane.
	NSImage *gear = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
	NSImage *picture = gear ?: [NSImage imageNamed:NSImageNameActionTemplate] ?: [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
	NSButton *settings = [NSButton buttonWithImage:picture target:nil action:NULL];
	[settings setTitle:@""];
	[settings setBordered:NO];
	[settings setImagePosition:NSImageOnly];
	[settings setContentTintColor:[NSColor secondaryLabelColor]];
	[settings sizeToFit];
	[settings setAutoresizingMask:NSViewNotSizable];
	[settings setHidden:YES];
	[content addSubview:settings];
	self.settingsButton = settings;
	self.buttonPages = pages;
	self.pageChoosers = choosers;
	[self layoutPagesKeepingTop:NO];
	for (NSUInteger i = 0; i < [pages count]; i++) {
		[pages[i] selectTabViewItemAtIndex:0];
		[choosers[i] setSelectedSegment:0];
	}
}

// The buttons of words as wide as their titles need (TSLaTeXPanelLayout), each page as large as its largest group of
// buttons and the panel as wide as the widest page. Done again when the buttons change, with the top left corner of
// the panel where it was.
- (void)layoutPagesKeepingTop:(BOOL)keepTop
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
	NSScreen *screen = [window screen] ?: [NSScreen mainScreen];
	CGFloat chrome = NSWidth([window frame]) - NSWidth([content bounds]);
	CGFloat widest = screen != nil ? NSWidth([screen visibleFrame]) - chrome - 2 * TSLaTeXPanelMargin : CGFLOAT_MAX;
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
			NSFont *font = [NSFont fontWithDescriptor:[[cell font] fontDescriptor] size:[size doubleValue]] ?: wordFont;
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
	for (TSLaTeXPanelPointerWatcher *watcher in self.pointerWatchers) {
		NSMatrix *matrix = watcher.matrix;
		for (NSTrackingArea *area in [[matrix trackingAreas] copy])
			if ([area owner] == watcher)
				[matrix removeTrackingArea:area];
		[matrix addTrackingArea:[[NSTrackingArea alloc] initWithRect:[matrix bounds]
			options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways
			owner:watcher userInfo:nil]];
	}

	NSMutableArray<NSValue *> *pageSizes = [NSMutableArray array];
	CGFloat width = 0;
	for (NSUInteger i = 0; i < [pages count]; i++) {
		NSSize size = NSZeroSize;
		for (NSTabViewItem *item in [pages[i] tabViewItems]) {
			NSRect group = TSUnionOfSubviews([item view]);
			size.width = MAX(size.width, NSWidth(group));
			size.height = MAX(size.height, NSHeight(group));
		}
		[pageSizes addObject:[NSValue valueWithSize:size]];
		CGFloat beside = i == 1 ? 2 * (NSWidth([self.settingsButton frame]) + 8) : 0;
		width = MAX(width, MAX(size.width, NSWidth([choosers[i] frame]) + beside));
	}
	const CGFloat margin = TSLaTeXPanelMargin;
	CGFloat height = margin;
	for (NSUInteger i = 0; i < [pages count]; i++)
		height += NSHeight([choosers[i] frame]) + 12 + [pageSizes[i] sizeValue].height + margin;
	NSSize contentSize = NSMakeSize(ceil(width + 2 * margin), ceil(height));
	if (keepTop) {
		NSRect frame = [window frameRectForContentRect:NSMakeRect(0, 0, contentSize.width, contentSize.height)];
		NSRect old = [window frame];
		frame.origin = NSMakePoint(NSMinX(old), NSMaxY(old) - NSHeight(frame));
		[window setFrame:frame display:YES];
	} else
		[window setContentSize:contentSize];

	CGFloat top = NSHeight([content bounds]) - margin;
	for (NSUInteger i = 0; i < [pages count]; i++) {
		NSTabView *page = pages[i];
		NSSegmentedControl *chooser = choosers[i];
		NSSize size = [pageSizes[i] sizeValue];
		NSRect place = [chooser frame];
		place.origin = NSMakePoint(round((NSWidth([content bounds]) - NSWidth(place)) / 2), top - NSHeight(place));
		[chooser setFrame:place];
		if (i == 1) {
			NSRect settings = [self.settingsButton frame];
			settings.origin = NSMakePoint(NSWidth([content bounds]) - margin - NSWidth(settings), round(NSMidY(place) - NSHeight(settings) / 2));
			[self.settingsButton setFrame:settings];
		}
		top = NSMinY(place) - 12;
		[page setFrame:NSMakeRect(margin, top - size.height, width, size.height)];
		top -= size.height + margin;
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

@end
