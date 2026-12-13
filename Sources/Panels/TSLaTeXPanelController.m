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
#import "TSLibraryRepair.h"
#import "globals.h"
#import "TSOwnTextFileOpening.h"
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
// Like TSLaTeXPanelButtonCell, it adds no storage; the controller keeps the shapes.
@interface TSLaTeXPanelVariantButtonCell : TSLaTeXPanelButtonCell
@end

// The corner of a button with other shapes, where the chevron is and a click opens the menu.
static NSRect TSVariantCorner(NSRect frame, BOOL flipped)
{
	const CGFloat side = 11;
	return NSMakeRect(NSMaxX(frame) - side, flipped ? NSMaxY(frame) - side : NSMinY(frame), side, side);
}

@implementation TSLaTeXPanelVariantButtonCell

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

// The buttons with other shapes of their symbols. The first shape is the button's own: the picture of the
// button and the entry of completion.plist. Each other shape has its command and its picture in the asset
// catalog. The shape chosen is kept in LaTeXPanelShapes under the key, as its index.
static NSString *const TSLaTeXPanelShapesKey = @"LaTeXPanelShapes";

@interface TSLaTeXPanelVariant : NSObject
@property (copy) NSString *key;
@property (weak) NSMatrix *matrix;
@property NSInteger tag;
// The commands and the names of the pictures of the shapes, the button's own first.
@property (copy) NSArray<NSString *> *commands;
@property (copy) NSArray<NSString *> *images;
@end

@implementation TSLaTeXPanelVariant
@end

// The other shapes of the symbols: the key in LaTeXPanelShapes, the group and the tag of the button, and the
// commands and pictures of the shapes after the button's own.
static NSArray<NSDictionary *> *TSLaTeXPanelVariantDefinitions(void)
{
	return @[
		@{@"key": @"emptyset", @"group": @"Math", @"tag": @6,
		  @"commands": @[@"\\varnothing"], @"images": @[@"m7v2"]},
		@{@"key": @"leqslant", @"group": @"Symbols", @"tag": @44,
		  @"commands": @[@"\\leq", @"\\leqq"], @"images": @[@"s45v2", @"s45v3"]},
		@{@"key": @"geqslant", @"group": @"Symbols", @"tag": @45,
		  @"commands": @[@"\\geq", @"\\geqq"], @"images": @[@"s46v2", @"s46v3"]},
		@{@"key": @"nleqslant", @"group": @"Symbols", @"tag": @54,
		  @"commands": @[@"\\nleq", @"\\nleqq"], @"images": @[@"s55v2", @"s55v3"]},
		@{@"key": @"ngeqslant", @"group": @"Symbols", @"tag": @43,
		  @"commands": @[@"\\ngeq", @"\\ngeqq"], @"images": @[@"s44v2", @"s44v3"]},
		@{@"key": @"hbar", @"group": @"Math", @"tag": @0,
		  @"commands": @[@"\\hslash"], @"images": @[@"m1v2"]},
		@{@"key": @"triangle", @"group": @"Math", @"tag": @10,
		  @"commands": @[@"\\vartriangle"], @"images": @[@"m11v2"]},
		@{@"key": @"cdots", @"group": @"Symbols", @"tag": @10,
		  @"commands": @[@"\\ldots"], @"images": @[@"s11v2"]},
		@{@"key": @"subseteq", @"group": @"Symbols", @"tag": @13,
		  @"commands": @[@"\\subseteqq"], @"images": @[@"s14v2"]},
		@{@"key": @"supseteq", @"group": @"Symbols", @"tag": @14,
		  @"commands": @[@"\\supseteqq"], @"images": @[@"s15v2"]},
		@{@"key": @"propto", @"group": @"Symbols", @"tag": @22,
		  @"commands": @[@"\\varpropto"], @"images": @[@"s23v2"]},
		@{@"key": @"kappa", @"group": @"Greek", @"tag": @11,
		  @"commands": @[@"\\varkappa"], @"images": @[@"g12v2"]},
		@{@"key": @"Gamma", @"group": @"Greek", @"tag": @44,
		  @"commands": @[@"\\varGamma"], @"images": @[@"g31v2"]},
		@{@"key": @"Delta", @"group": @"Greek", @"tag": @45,
		  @"commands": @[@"\\varDelta"], @"images": @[@"g32v2"]},
		@{@"key": @"Theta", @"group": @"Greek", @"tag": @46,
		  @"commands": @[@"\\varTheta"], @"images": @[@"g33v2"]},
		@{@"key": @"Lambda", @"group": @"Greek", @"tag": @47,
		  @"commands": @[@"\\varLambda"], @"images": @[@"g34v2"]},
		@{@"key": @"Xi", @"group": @"Greek", @"tag": @48,
		  @"commands": @[@"\\varXi"], @"images": @[@"g35v2"]},
		@{@"key": @"Pi", @"group": @"Greek", @"tag": @49,
		  @"commands": @[@"\\varPi"], @"images": @[@"g36v2"]},
		@{@"key": @"Sigma", @"group": @"Greek", @"tag": @50,
		  @"commands": @[@"\\varSigma"], @"images": @[@"g37v2"]},
		@{@"key": @"Upsilon", @"group": @"Greek", @"tag": @51,
		  @"commands": @[@"\\varUpsilon"], @"images": @[@"g38v2"]},
		@{@"key": @"Phi", @"group": @"Greek", @"tag": @52,
		  @"commands": @[@"\\varPhi"], @"images": @[@"g39v2"]},
		@{@"key": @"Psi", @"group": @"Greek", @"tag": @53,
		  @"commands": @[@"\\varPsi"], @"images": @[@"g40v2"]},
		@{@"key": @"Omega", @"group": @"Greek", @"tag": @54,
		  @"commands": @[@"\\varOmega"], @"images": @[@"g41v2"]},
	];
}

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

@interface TSLaTeXPanelController ()
// The two groups of buttons: symbols above, environments below. Each shows the page chosen with the
// segmented control above it.
@property (strong) NSArray<NSTabView *> *buttonPages;
@property (strong) NSArray<NSSegmentedControl *> *pageChoosers;
// The buttons with other shapes of their symbols.
@property (strong) NSArray<TSLaTeXPanelVariant *> *variants;
// The owners of the tracking areas of the matrices of buttons.
@property (strong) NSMutableArray<TSLaTeXPanelPointerWatcher *> *pointerWatchers;
// The button that opens completion.plist, beside the segmented control of the lower group.
@property (strong) NSButton *editButton;
// completion.plist as the buttons show it (modification date and size), and what watches its folder.
@property (strong) NSArray *completionStamp;
@property (strong) NSArray<dispatch_source_t> *completionWatchers;
@property (copy) NSArray *completionWatchSignature;
@end

// The pictures of what the Math, Symbols and Greek buttons insert, as TeX sets it: m1-m55, s1-s55 and g1-g41
// in the asset catalog, numbered as the entries of their groups in completion.plist from 1. Each has an image
// for light and one for dark appearance, in vectors (Artwork/LaTeXPanel). A button that showed a title shows
// its picture instead. VoiceOver reads what the button inserts.
static void TSShowPictures(NSMatrix *matrix, NSString *prefix, NSArray *commands, NSInteger (^entry)(NSInteger tag))
{
	for (NSButtonCell *cell in [matrix cells]) {
		NSInteger index = entry([cell tag]);
		if (index < 0)
			continue;
		NSImage *image = [NSImage imageNamed:[NSString stringWithFormat:@"%@%ld", prefix, (long)index + 1]];
		if (image == nil)
			continue;
		[cell setTitle:@""];
		[cell setImage:image];
		[cell setImagePosition:NSImageOnly];
		if (index < (NSInteger)[commands count] && [commands[index] isKindOfClass:[NSString class]]) {
			NSString *command = [[commands[index] stringByReplacingOccurrencesOfString:@"#SEL#" withString:@""]
				stringByReplacingOccurrencesOfString:@"#INS#" withString:@""];
			[cell setAccessibilityLabel:command];
		}
	}
}

// The name of what a text of completion.plist inserts, for the title of its button: the environment it begins
// with, as figure for \begin{figure}, or \begin{…} when the name comes from the selection; or the command it
// begins with, as \textbf or \section*. Only the beginning counts, after spaces and new lines; a text that
// begins with anything else, or with a command whose name goes on in other letters (\café, \text_uppercase:n),
// has no name here, and its button keeps its title.
static NSString *_Nullable TSInsertedName(NSString *command)
{
	NSString *text = [command stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSRegularExpression *begin = [NSRegularExpression regularExpressionWithPattern:@"^\\\\begin\\s*\\{([^{}]*)\\}" options:0 error:NULL];
	NSTextCheckingResult *found = [begin firstMatchInString:text options:0 range:NSMakeRange(0, [text length])];
	if (found != nil) {
		NSString *name = [text substringWithRange:[found rangeAtIndex:1]];
		return ([name length] == 0 || [name containsString:@"#"]) ? @"\\begin{…}" : name;
	}
	// The name of a command: all its letters and @, then perhaps a star, and nothing of a longer name after them.
	NSRegularExpression *macro = [NSRegularExpression regularExpressionWithPattern:@"^(\\\\[A-Za-z@]++\\*?+)(?![\\p{L}\\p{M}\\p{N}_:@*])" options:0 error:NULL];
	found = [macro firstMatchInString:text options:0 range:NSMakeRange(0, [text length])];
	return found != nil ? [text substringWithRange:[found rangeAtIndex:1]] : nil;
}

// The environment and typeface buttons show the name of what they insert, as completion.plist says, so that each
// shows it even when the user changes it: \begin{figure} shows figure, \textbf{…} shows \textbf. A button whose
// text begins with no environment or command has the title of the compiled panel, also after completion.plist
// changed.
static const void *TSCompiledTitleKey = &TSCompiledTitleKey;

static void TSShowInsertedNames(NSMatrix *matrix, NSArray *commands)
{
	for (NSButtonCell *cell in [matrix cells]) {
		NSString *compiled = objc_getAssociatedObject(cell, TSCompiledTitleKey);
		if (compiled == nil) {
			compiled = [cell title] ?: @"";
			objc_setAssociatedObject(cell, TSCompiledTitleKey, compiled, OBJC_ASSOCIATION_COPY_NONATOMIC);
		}
		NSInteger index = [cell tag];
		BOOL entry = index >= 0 && index < (NSInteger)[commands count] && [commands[index] isKindOfClass:[NSString class]];
		NSString *name = entry ? TSInsertedName(commands[index]) : nil;
		[cell setTitle:name ?: compiled];
	}
}

// A custom button keeps the title the user gave it. The twelve buttons completion.plist came with only name
// their commands in words: one of them that still has its title in its place shows its command instead, as the
// typeface buttons do, also when the command was changed. A button added, or given another title, keeps it.
static BOOL TSIsBundledCustomTitle(NSString *title, NSInteger index)
{
	NSArray<NSString *> *titles = @[@"Section", @"Subsection", @"Subsubscn.", @"Section*", @"Subsection*", @"Subsubscn.*",
									@"Href", @"Footnote", @"Author", @"Title", @"Date", @"Maketitle"];
	return index >= 0 && index < (NSInteger)[titles count] && [titles[index] isEqual:title];
}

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
	for (dispatch_source_t watcher in self.completionWatchers)
		dispatch_source_cancel(watcher);
/*
	[arrayFunctions1 release];
	[arrayEnvironments release];
	[arrayTypeface release];
	[arrayGreek release];
	[arrayInternational release];
	[arrayMath release];
	[arraySymbols release];
	[arrayCustomized release];

	[super dealloc];
 */
}

// completion.plist of the user, restored from the application's copy when it is missing.
static NSString *TSCompletionPath(void)
{
	return [[LatexPanelPath stringByStandardizingPath] stringByAppendingPathComponent:@"completion.plist"];
}

// What tells that completion.plist changed: the file itself, through a symbolic link, its time, size and number.
static NSArray *TSCompletionStamp(NSString *path)
{
	NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:[path stringByResolvingSymlinksInPath] error:NULL];
	return @[[attributes fileModificationDate] ?: [NSDate distantPast], @([attributes fileSize]), @([attributes fileSystemFileNumber])];
}

// What the buttons insert: the user's completion.plist. When the panel already shows buttons (keep), a file that
// is missing or cannot be used gives nil; else a missing file is restored first, and one that cannot be used
// gives the application's copy.
- (nullable NSDictionary *)readCompletionKeeping:(BOOL)keep
{
	NSString *path = TSCompletionPath();
	NSString *bundledPath = TSLibraryBundledPath(@"LatexPanel/completion.plist");
	TSLibraryFileCheck check = TSLibraryShapeOfBundledCheck(TSLibraryLaTeXPanelAnyLength());
	// A file missing while the panel shows buttons may be being saved: it is not put back then.
	if (!keep)
		TSLibraryRestoreMissingFile(path, bundledPath, check);
	self.completionStamp = TSCompletionStamp(path);
	// The file is read once, and what was read is checked and used.
	NSData *data = [NSData dataWithContentsOfFile:path];
	NSData *bundled = bundledPath ? [NSData dataWithContentsOfFile:bundledPath] : nil;
	id completion = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
	if ([completion isKindOfClass:[NSDictionary class]] && check(data, bundled))
		return completion;
	if (keep)
		return nil;
	id own = bundled ? [NSPropertyListSerialization propertyListWithData:bundled options:NSPropertyListImmutable format:NULL error:NULL] : nil;
	return [own isKindOfClass:[NSDictionary class]] ? own : nil;
}

static NSArray *TSArrayOf(NSDictionary *completion, NSString *key)
{
	id value = [completion objectForKey:key];
	return [value isKindOfClass:[NSArray class]] ? [NSArray arrayWithArray:value] : @[];
}

// The buttons as completion.plist says: what each inserts, the titles of the words, the pictures of the
// symbols and the custom buttons in use.
- (void)applyCompletion:(NSDictionary *)completionDictionary
{
	NSInteger i, aButtons;
	arrayFunctions1 = TSArrayOf(completionDictionary, @"Functions1");
	arrayEnvironments = TSArrayOf(completionDictionary, @"Environments");
	arrayTypeface = TSArrayOf(completionDictionary, @"Typeface");
	arrayInternational = TSArrayOf(completionDictionary, @"International");
	arrayGreek = TSArrayOf(completionDictionary, @"Greek");
	arrayMath = TSArrayOf(completionDictionary, @"Math");
	arraySymbols = TSArrayOf(completionDictionary, @"Symbols");
	arrayCustomized = TSArrayOf(completionDictionary, @"Customized");

	// The custom buttons have their names whether or not LPanelOutlines is NO; the others are empty. Their
	// frames are shown as the other buttons' (TSShowsOutlineOnHover).
	BOOL onHover = [[NSUserDefaults standardUserDefaults] boolForKey:LPanelOutlinesKey];
	aButtons = MIN((NSInteger)[arrayCustomized count] / 2, 16);
	for (i = 0; i < 16; i++) {
		NSButtonCell *cell = [custombuttonmatrix cellWithTag:i];
		if (cell == nil)
			continue;
		BOOL used = i < aButtons;
		[cell setShowsBorderOnlyWhileMouseInside:NO];
		[cell setEnabled:used];
		[cell setBordered:used];
		objc_setAssociatedObject(cell, TSOutlineOnHoverKey, used && onHover ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		NSString *title = used ? [arrayCustomized objectAtIndex:(i*2)] : @"";
		NSString *command = used ? [arrayCustomized objectAtIndex:(i*2)+1] : nil;
		if (![title isKindOfClass:[NSString class]])
			title = @"";
		NSString *name = ([command isKindOfClass:[NSString class]] && TSIsBundledCustomTitle(title, i)) ? TSInsertedName(command) : nil;
		[cell setTitle:name ?: title];
	}
	[custombuttonmatrix setNeedsDisplay:YES];

	// The pictures of the symbols follow the light or dark appearance.
	TSShowPictures(mathbuttonmatrix, @"m", arrayMath, ^NSInteger(NSInteger tag) { return tag; });
	TSShowPictures(symbolsbuttonmatrix, @"s", arraySymbols, ^NSInteger(NSInteger tag) { return tag; });
	// The Greek buttons: tags 0-29 for the small letters, 44-54 for the capitals (putgreek:).
	TSShowPictures(greekbuttonmatrix, @"g", arrayGreek, ^NSInteger(NSInteger tag) {
		return tag < 30 ? tag : tag >= 44 ? tag - 14 : -1;
	});

	TSShowInsertedNames(environbuttonmatrix, arrayEnvironments);
	TSShowInsertedNames(typefacebuttonmatrix, arrayTypeface);

	[self installVariants];
}

- (void)windowDidLoad
{
	NSInteger			i;
	NSPoint		aPoint;
	NSDictionary	*completionDictionary = [self readCompletionKeeping:NO] ?: @{};

	[super windowDidLoad];
	[[NSNotificationCenter defaultCenter] addObserver: self selector:@selector(panelDidMove:)
												 name:NSWindowDidMoveNotification object:[self window]];
	[[NSNotificationCenter defaultCenter] addObserver: self selector:@selector(panelWillClose:)
												 name:NSWindowWillCloseNotification object:[self window]];

	// result = [[self window] setFrameAutosaveName:LatexPanelNameKey];
	aPoint.x = [[NSUserDefaults standardUserDefaults] floatForKey:PanelOriginXKey];
	aPoint.y = [[NSUserDefaults standardUserDefaults] floatForKey:PanelOriginYKey];
	[[self window] setFrameOrigin: aPoint];
	[[self window] setHidesOnDeactivate: YES];
	// [self window] is actually an NSPanel, so it responds to the message below
	[(NSPanel *)[self window] setBecomesKeyOnlyIfNeeded: YES];

	notifcenter=[NSNotificationCenter defaultCenter];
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

	[self applyCompletion:completionDictionary];
	[self arrangeControls];
	[self watchCompletion];
}

- (NSMatrix *)matrixOfGroup:(NSString *)group
{
	if ([group isEqual:@"Math"])
		return mathbuttonmatrix;
	if ([group isEqual:@"Symbols"])
		return symbolsbuttonmatrix;
	if ([group isEqual:@"Greek"])
		return greekbuttonmatrix;
	return nil;
}

- (NSArray *)commandsOfGroup:(NSString *)group
{
	if ([group isEqual:@"Math"])
		return arrayMath;
	if ([group isEqual:@"Symbols"])
		return arraySymbols;
	if ([group isEqual:@"Greek"])
		return arrayGreek;
	return nil;
}

// The index of the shape chosen for a button, 0 for its own.
- (NSUInteger)chosenShapeOf:(TSLaTeXPanelVariant *)variant
{
	id saved = [[[NSUserDefaults standardUserDefaults] dictionaryForKey:TSLaTeXPanelShapesKey] objectForKey:variant.key];
	if (![saved isKindOfClass:[NSNumber class]])
		return 0;
	NSInteger index = [(NSNumber *)saved integerValue];
	return index > 0 && index < (NSInteger)[variant.commands count] ? (NSUInteger)index : 0;
}

// The button shows the picture of the shape chosen, and VoiceOver reads its command.
- (void)showChosenShapeOf:(TSLaTeXPanelVariant *)variant
{
	NSButtonCell *cell = [variant.matrix cellWithTag:variant.tag];
	NSUInteger index = [self chosenShapeOf:variant];
	NSImage *image = [NSImage imageNamed:variant.images[index]];
	if (image != nil)
		[cell setImage:image];
	[cell setAccessibilityLabel:[self plainCommand:variant.commands[index]]];
	[variant.matrix setNeedsDisplay:YES];
}

- (NSString *)plainCommand:(NSString *)command
{
	return [[command stringByReplacingOccurrencesOfString:@"#SEL#" withString:@""]
		stringByReplacingOccurrencesOfString:@"#INS#" withString:@""];
}

- (void)installVariants
{
	NSMutableArray<TSLaTeXPanelVariant *> *variants = [NSMutableArray array];
	for (NSDictionary *definition in TSLaTeXPanelVariantDefinitions()) {
		NSMatrix *matrix = [self matrixOfGroup:definition[@"group"]];
		NSArray *own = [self commandsOfGroup:definition[@"group"]];
		NSInteger tag = [definition[@"tag"] integerValue];
		NSButtonCell *cell = [matrix cellWithTag:tag];
		BOOL greek = [definition[@"group"] isEqual:@"Greek"];
		NSString *prefix = [definition[@"group"] isEqual:@"Math"] ? @"m" : greek ? @"g" : @"s";
		// The capitals of the Greek page have tags 44-54 for the entries 30-40 (putgreek:).
		NSInteger entry = greek && tag > 29 ? tag - 14 : tag;
		if (cell == nil || entry < 0 || entry >= (NSInteger)[own count] || ![own[entry] isKindOfClass:[NSString class]])
			continue;
		TSLaTeXPanelVariant *variant = [[TSLaTeXPanelVariant alloc] init];
		variant.key = definition[@"key"];
		variant.matrix = matrix;
		variant.tag = tag;
		variant.commands = [@[own[entry]] arrayByAddingObjectsFromArray:definition[@"commands"]];
		variant.images = [@[[NSString stringWithFormat:@"%@%ld", prefix, (long)entry + 1]] arrayByAddingObjectsFromArray:definition[@"images"]];
		object_setClass(cell, [TSLaTeXPanelVariantButtonCell class]);
		// VoiceOver offers each shape as an action of the button.
		NSMutableArray<NSAccessibilityCustomAction *> *actions = [NSMutableArray array];
		for (NSUInteger i = 0; i < [variant.commands count]; i++) {
			__weak TSLaTeXPanelController *weakSelf = self;
			[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:[self plainCommand:variant.commands[i]] handler:^BOOL{
				[weakSelf chooseShape:i of:variant];
				return YES;
			}]];
		}
		[cell setAccessibilityCustomActions:actions];
		[variants addObject:variant];
		[self showChosenShapeOf:variant];
	}
	self.variants = variants;
}

- (TSLaTeXPanelVariant *)variantOfMatrix:(NSMatrix *)matrix tag:(NSInteger)tag
{
	for (TSLaTeXPanelVariant *variant in self.variants)
		if (variant.matrix == matrix && variant.tag == tag)
			return variant;
	return nil;
}

// Choosing a shape: it is kept, shown on the button and inserted.
- (void)chooseShape:(NSUInteger)index of:(TSLaTeXPanelVariant *)variant
{
	if (index >= [variant.commands count])
		return;
	NSMutableDictionary *shapes = [[[NSUserDefaults standardUserDefaults] dictionaryForKey:TSLaTeXPanelShapesKey] mutableCopy]
		?: [NSMutableDictionary dictionary];
	if (index == 0)
		[shapes removeObjectForKey:variant.key];
	else
		shapes[variant.key] = @(index);
	[[NSUserDefaults standardUserDefaults] setObject:shapes forKey:TSLaTeXPanelShapesKey];
	[self showChosenShapeOf:variant];
	[notifcenter postNotificationName:@"completionpanel" object:variant.commands[index]];
}

- (void)chooseShapeFromMenu:(NSMenuItem *)item
{
	TSLaTeXPanelVariant *variant = [item representedObject];
	[self chooseShape:(NSUInteger)[item tag] of:variant];
}

// A click on a button with other shapes: in its corner it opens the menu of the shapes, elsewhere it inserts the
// shape chosen. Returns NO for a button without other shapes.
- (BOOL)handleVariantClickIn:(NSMatrix *)matrix
{
	NSCell *cell = [matrix selectedCell];
	TSLaTeXPanelVariant *variant = [self variantOfMatrix:matrix tag:[cell tag]];
	if (variant == nil)
		return NO;
	NSInteger row, column;
	NSEvent *event = [NSApp currentEvent];
	BOOL inCorner = NO;
	NSRect frame = NSZeroRect;
	if ([matrix getRow:&row column:&column ofCell:cell]) {
		frame = [matrix cellFrameAtRow:row column:column];
		if ([event window] == [matrix window] && ([event type] == NSEventTypeLeftMouseUp || [event type] == NSEventTypeLeftMouseDown)) {
			NSPoint point = [matrix convertPoint:[event locationInWindow] fromView:nil];
			inCorner = NSMouseInRect(point, TSVariantCorner(frame, [matrix isFlipped]), [matrix isFlipped]);
		}
	}
	if (!inCorner) {
		[notifcenter postNotificationName:@"completionpanel" object:variant.commands[[self chosenShapeOf:variant]]];
		return YES;
	}
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
	NSUInteger chosen = [self chosenShapeOf:variant];
	for (NSUInteger i = 0; i < [variant.commands count]; i++) {
		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[self plainCommand:variant.commands[i]]
													  action:@selector(chooseShapeFromMenu:) keyEquivalent:@""];
		[item setTarget:self];
		[item setTag:(NSInteger)i];
		[item setRepresentedObject:variant];
		[item setState:i == chosen ? NSControlStateValueOn : NSControlStateValueOff];
		// The picture of the shape before its command, in the title: the menu draws no image of an item here.
		NSImage *picture = [[NSImage imageNamed:variant.images[i]] copy];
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
	// The menu opens below the button, as the menu of a pull-down button.
	NSPoint below = NSMakePoint(NSMinX(frame), [matrix isFlipped] ? NSMaxY(frame) + 2 : NSMinY(frame) - 2);
	[menu popUpMenuPositioningItem:nil atLocation:below inView:matrix];
	return YES;
}

- (IBAction)putenvironments:(id)sender
{
	[notifcenter postNotificationName:@"completionpanel" object:[arrayEnvironments objectAtIndex:[[sender selectedCell] tag]]];
}

- (IBAction)putfunctions1:(id)sender
{
	[notifcenter postNotificationName:@"completionpanel" object:[arrayFunctions1 objectAtIndex:[[sender selectedCell] tag]]];
}

- (IBAction)putgreek:(id)sender
{
	NSInteger i=[[sender selectedCell] tag];
	if ([self handleVariantClickIn:sender])
		return;
	if (i>29)
		i=i-14;
	[notifcenter postNotificationName:@"completionpanel" object:[arrayGreek objectAtIndex:i]];
}

- (IBAction)putintl:(id)sender
{
	NSInteger i=[[sender selectedCell] tag];
	if (i>34)
		i=i-9;
	[notifcenter postNotificationName:@"completionpanel" object:[arrayInternational objectAtIndex:i]];
}

- (IBAction)putmath:(id)sender
{
	NSInteger i=[[sender selectedCell] tag];
	if ([self handleVariantClickIn:sender])
		return;
	[notifcenter postNotificationName:@"completionpanel" object:[arrayMath objectAtIndex:i]];
}

- (IBAction)putsymbols:(id)sender
{
	NSInteger i=[[sender selectedCell] tag];
	if ([self handleVariantClickIn:sender])
		return;
	[notifcenter postNotificationName:@"completionpanel" object:[arraySymbols objectAtIndex:i]];
}

- (IBAction)puttypeface:(id)sender
{
	[notifcenter postNotificationName:@"completionpanel" object:[arrayTypeface objectAtIndex:[[sender selectedCell] tag]]];
}

// added by G.K.
- (IBAction)putcustomized:(id)sender
{
	[notifcenter postNotificationName:@"completionpanel" object:[arrayCustomized objectAtIndex:([[sender selectedCell] tag]*2)+1]];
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
	if ([self isWindowLoaded]) {
		[self reloadCompletionIfChanged];
		[self watchCompletion];
	}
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
	// The pictures of the symbols have an image for each appearance (TSShowPictures), so they need no
	// template in dark appearance.
}

#pragma mark Layout

static const CGFloat TSLaTeXPanelMargin = 20;
static const void *TSLeastCellWidthKey = &TSLeastCellWidthKey;
// The widest a button of words is: \\subsubsection* and the longest words of the compiled panels fit.
static const CGFloat TSLaTeXPanelLongestWord = 180;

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
		// The custom buttons in use may change when completion.plist does (reloadCompletion).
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
	// The button that opens completion.plist, the file of what the buttons insert, at the right of the
	// segmented control of the lower group.
	NSImage *pencil = [NSImage imageWithSystemSymbolName:@"square.and.pencil" accessibilityDescription:nil];
	NSImage *picture = pencil ?: [NSImage imageNamed:NSImageNameActionTemplate] ?: [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
	NSButton *edit = [NSButton buttonWithImage:picture target:self action:@selector(editCompletion:)];
	[edit setTitle:@""];
	[edit setBordered:NO];
	[edit setImagePosition:NSImageOnly];
	[edit setContentTintColor:[NSColor secondaryLabelColor]];
	NSString *editTitle = NSLocalizedString(@"Edit LaTeX Panel Buttons…", @"LaTeX Panel: the button that opens completion.plist");
	[edit setToolTip:editTitle];
	[edit setAccessibilityLabel:editTitle];
	[edit sizeToFit];
	[edit setAutoresizingMask:NSViewNotSizable];
	[content addSubview:edit];
	self.editButton = edit;
	self.buttonPages = pages;
	self.pageChoosers = choosers;
	[self layoutPagesKeepingTop:NO];
	for (NSUInteger i = 0; i < [pages count]; i++) {
		[pages[i] selectTabViewItemAtIndex:0];
		[choosers[i] setSelectedSegment:0];
	}
}

// The buttons of words as wide as their titles need, each page as large as its largest group of buttons and the
// panel as wide as the widest page. Done again when completion.plist changes, with the top left corner of the
// panel where it was.
- (void)layoutPagesKeepingTop:(BOOL)keepTop
{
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
	// widest word needs.
	NSArray<NSMatrix *> *words = @[functionsbuttonmatrix, environbuttonmatrix, typefacebuttonmatrix, custombuttonmatrix];
	NSFont *wordFont = [NSFont systemFontOfSize:[NSFont systemFontSize]];
	for (NSMatrix *matrix in words) {
		CGFloat width = [objc_getAssociatedObject(matrix, TSLeastCellWidthKey) doubleValue];
		for (NSButtonCell *cell in [matrix cells]) {
			[cell setFont:wordFont];
			width = MAX(width, ceil([[cell title] sizeWithAttributes:@{NSFontAttributeName: wordFont}].width) + 16);
		}
		// A long name set in completion.plist does not make the panel wider than a screen: its middle is left out.
		width = MIN(width, MAX([objc_getAssociatedObject(matrix, TSLeastCellWidthKey) doubleValue], TSLaTeXPanelLongestWord));
		[matrix setCellSize:NSMakeSize(width, [matrix cellSize].height)];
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
		CGFloat beside = i == 1 ? 2 * (NSWidth([self.editButton frame]) + 8) : 0;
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
			NSRect edit = [self.editButton frame];
			edit.origin = NSMakePoint(NSWidth([content bounds]) - margin - NSWidth(edit), round(NSMidY(place) - NSHeight(edit) / 2));
			[self.editButton setFrame:edit];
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

// Opens completion.plist in TeXShop, as plain text; the panel shows it again once it is saved.
- (IBAction)editCompletion:(id)sender
{
	NSString *path = TSCompletionPath();
	TSLibraryRestoreMissingFile(path, TSLibraryBundledPath(@"LatexPanel/completion.plist"), TSLibraryShapeOfBundledCheck(TSLibraryLaTeXPanelAnyLength()));
	NSURL *url = [NSURL fileURLWithPath:path];
	NSDocumentController *controller = [NSDocumentController sharedDocumentController];
	if ([controller conformsToProtocol:@protocol(TSOwnTextFileOpening)]) {
		id<TSOwnTextFileOpening> opener = (id<TSOwnTextFileOpening>)controller; // Swift: controller as? TSOwnTextFileOpening
		[opener openOwnTextFileAtURL:url completionHandler:nil];
	} else
		[controller openDocumentWithContentsOfURL:url display:YES completionHandler:^(__unused NSDocument *document, __unused BOOL open, __unused NSError *error) {}];
}

// A path with . and .. taken out, links kept as they are (stringByStandardizingPath may take /private away and
// make /private/var the link /var again).
static NSString *TSWithoutDots(NSString *path)
{
	NSMutableArray<NSString *> *kept = [NSMutableArray array];
	for (NSString *component in [path pathComponents]) {
		if ([component isEqual:@"."])
			continue;
		if ([component isEqual:@".."]) {
			if ([kept count] > 1)
				[kept removeLastObject];
			continue;
		}
		[kept addObject:component];
	}
	return [NSString pathWithComponents:kept];
}

// What leads to completion.plist: every folder on the way to the file, and on the way through each link met, a link
// in the middle of the way included. A folder tells when what is in it is saved, replaced, moved or made again.
static void TSCollectWayTo(NSString *path, NSMutableOrderedSet<NSString *> *paths, NSInteger depth)
{
	NSArray<NSString *> *components = [path pathComponents];
	if (depth > 32 || [components count] == 0 || ![components[0] isEqual:@"/"])
		return;
	NSFileManager *manager = [NSFileManager defaultManager];
	NSString *reached = @"/";
	[paths addObject:reached];
	for (NSUInteger i = 1; i < [components count]; i++) {
		NSString *folder = reached;
		reached = [folder stringByAppendingPathComponent:components[i]];
		[paths addObject:folder];
		NSString *destination = [manager destinationOfSymbolicLinkAtPath:reached error:NULL];
		if (destination != nil) {
			NSString *rest = [NSString pathWithComponents:[@[[destination isAbsolutePath] ? destination : [folder stringByAppendingPathComponent:destination]]
				arrayByAddingObjectsFromArray:[components subarrayWithRange:NSMakeRange(i + 1, [components count] - i - 1)]]];
			TSCollectWayTo(TSWithoutDots(rest), paths, depth + 1);
			return;
		}
		if (![manager fileExistsAtPath:reached])
			return;
	}
	[paths addObject:reached];
}

// completion.plist is watched as what leads to it. Whatever happens there, the panel follows the file and the
// watching starts again on what is there then.
- (void)watchCompletion
{
	NSMutableOrderedSet<NSString *> *paths = [NSMutableOrderedSet orderedSet];
	TSCollectWayTo(TSCompletionPath(), paths, 0);
	// The same folders and file as watched already: the watching goes on.
	NSMutableArray *signature = [NSMutableArray array];
	for (NSString *watched in paths) {
		NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:watched error:NULL];
		[signature addObject:@[watched, @([attributes fileSystemFileNumber])]];
	}
	if (self.completionWatchers != nil && [signature isEqual:self.completionWatchSignature])
		return;
	self.completionWatchSignature = signature;
	for (dispatch_source_t watcher in self.completionWatchers)
		dispatch_source_cancel(watcher);
	NSMutableArray<dispatch_source_t> *watchers = [NSMutableArray array];
	__weak TSLaTeXPanelController *weakSelf = self;
	for (NSString *watched in paths) {
		int descriptor = open([watched fileSystemRepresentation], O_EVTONLY);
		if (descriptor < 0)
			continue;
		dispatch_source_t watcher = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)descriptor,
			DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_ATTRIB,
			dispatch_get_main_queue());
		dispatch_source_set_event_handler(watcher, ^{
			[weakSelf reloadCompletionIfChanged];
			[weakSelf watchCompletion];
		});
		dispatch_source_set_cancel_handler(watcher, ^{ close(descriptor); });
		dispatch_resume(watcher);
		[watchers addObject:watcher];
	}
	self.completionWatchers = watchers;
}

// The buttons follow completion.plist when it has changed. A file that cannot be read leaves them as they are.
- (void)reloadCompletionIfChanged
{
	if (![self isWindowLoaded] || [TSCompletionStamp(TSCompletionPath()) isEqual:self.completionStamp])
		return;
	NSDictionary *completion = [self readCompletionKeeping:YES];
	if (completion == nil) {
		NSBeep();
		return;
	}
	[self applyCompletion:completion];
	[self layoutPagesKeepingTop:YES];
}


@end
