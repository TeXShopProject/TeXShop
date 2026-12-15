// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelPaneController.h"
#import "TSLaTeXPanelButtonGrid.h"
#import "TSLaTeXPanelLayout.h"
#import "TSListBottomBar.h"
#import "TSPlaceholderToken.h"
#import "TSSettingsStateStore.h"
#import "TSSettingsCategory.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// The defaults key of Always Show Button Outlines, stored the other way round (NO shows them).
static NSString *const TSOutlinesKey = @"LPanelOutlines";
static NSString *const TSPanelOriginXKey = @"PanelOriginX", *const TSPanelOriginYKey = @"PanelOriginY";
static NSString *const TSStateGroupKey = @"Group", *const TSStateButtonsKey = @"Buttons";
// The narrowest the settings make the pane (a page of Settings fits 570 points), which the rows of groups and the
// search field fit in every language (§4.5); the width of the search field, and the room between them.
static const CGFloat TSNarrowestPaneWidth = 498, TSSearchWidth = 200, TSSearchGap = 12;
static NSPasteboardType const TSShapeRowType = @"org.texshop.latexpanel-shape-row";
static const NSTimeInterval TSSaveDelay = 0.5;

// What a confirmed replacement does, for the words of its confirmation.
typedef NS_ENUM(NSInteger, TSReplacementKind) {
	TSReplacementKindImport,
	TSReplacementKindResetAll,
	TSReplacementKindResetButton,
	TSReplacementKindDeleteButton,
};

#pragma mark - Marks shown as tokens

// What the field shows as tokens (§3.6): #SEL#, #INS#, #PASTE# and the mark •, found as the panel inserts them, in one
// scan from the left.
static NSString *const TSPaneMark = @"\u2022";
static NSArray<NSString *> *TSPaneMarks(void)
{
	return @[@"#SEL#", @"#INS#", @"#PASTE#", TSPaneMark];
}

static NSFont *TSCommandFont(void)
{
	return [NSFont monospacedSystemFontOfSize:[NSFont systemFontSize] weight:NSFontWeightRegular];
}

// A mark (#SEL#, #INS#, #PASTE#, •) shown as a token; the text keeps the mark.
@interface TSLaTeXPanelMarkToken : NSTextAttachment
@property (copy) NSString *mark;
@end

@implementation TSLaTeXPanelMarkToken
@end

// `color`: the field's own (the source's theme, when TeXShop colors the field), or the color of text. The text is
// scanned once from the left, as the panel inserts it: at each place #SEL#, #PASTE# and #INS# are looked for together
// and the one found is passed over whole; only the first #INS# is a token, later ones stay in the text as they stay in
// the document (§3.6). A mark with a note shows its token, then ‹note› as text.
static NSAttributedString *TSDisplayOfText(NSString *text, NSFont *font, NSColor *_Nullable color)
{
	NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
	NSDictionary *attributes = @{NSFontAttributeName: font, NSForegroundColorAttributeName: color ?: [NSColor textColor]};
	NSUInteger index = 0, length = [text length], start = 0;
	BOOL insertionFound = NO;
	while (index < length) {
		NSString *found = nil;
		for (NSString *mark in TSPaneMarks())
			if (length - index >= [mark length] && [text compare:mark options:NSLiteralSearch range:NSMakeRange(index, [mark length])] == NSOrderedSame) {
				found = mark;
				break;
			}
		if (found == nil) {
			index = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:index]);
			continue;
		}
		if ([found isEqualToString:@"#INS#"]) {
			if (insertionFound) {
				// A later #INS#: text, passed over whole.
				index += [found length];
				continue;
			}
			insertionFound = YES;
		}
		if (index > start)
			[result appendAttributedString:[[NSAttributedString alloc] initWithString:[text substringWithRange:NSMakeRange(start, index - start)] attributes:attributes]];
		NSString *title = TSPlaceholderTokenTitle(found);
		NSSize size = TSPlaceholderTokenSize(title, font);
		TSLaTeXPanelMarkToken *token = [[TSLaTeXPanelMarkToken alloc] init];
		token.mark = found;
		token.image = TSPlaceholderTokenImage(title, font);
		token.bounds = NSMakeRect(0, floor([font descender]) - 1, size.width, size.height);
		NSMutableAttributedString *piece = [[NSAttributedString attributedStringWithAttachment:token] mutableCopy];
		[piece addAttributes:attributes range:NSMakeRange(0, [piece length])];
		[result appendAttributedString:piece];
		index += [found length];
		start = index;
	}
	if (length > start)
		[result appendAttributedString:[[NSAttributedString alloc] initWithString:[text substringFromIndex:start] attributes:attributes]];
	return result;
}

static NSString *TSTextOfDisplay(NSAttributedString *display)
{
	NSMutableString *text = [NSMutableString string];
	NSString *string = [display string];
	[display enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, [display length]) options:0
					 usingBlock:^(id value, NSRange range, BOOL *stop) {
		if ([value isKindOfClass:[TSLaTeXPanelMarkToken class]]) {
			for (NSUInteger i = 0; i < range.length; i++)
				[text appendString:((TSLaTeXPanelMarkToken *)value).mark];
		} else if (value == nil)
			[text appendString:[string substringWithRange:range]];
		else
			[text appendString:[[string substringWithRange:range] stringByReplacingOccurrencesOfString:@"￼" withString:@""]];
	}];
	return text;
}

#pragma mark - Small classes

// One change made in the pane, to take back: the stored value to write, while the stored value is the one expected.
@interface TSLaTeXPanelPaneRecord : NSObject
@property (copy, nullable) id value;
@property (copy, nullable) id expected;
@end

@implementation TSLaTeXPanelPaneRecord
@end

// What a field is being typed for: the button, the shape (of the command), and the stored value when typing began
// or was last saved.
@interface TSLaTeXPanelEditTarget : NSObject
@property (copy) NSString *button;
@property (copy, nullable) NSString *shape;
@property TSLaTeXPanelPaneField field;
@property (copy) NSString *original;
@end

@implementation TSLaTeXPanelEditTarget
@end

// The value of a field in a button: the command of a shape, or the name of a custom button (none is empty). Nil when
// the shape is gone.
static NSString *_Nullable TSFieldValue(TSLaTeXPanelButton *_Nullable button, TSLaTeXPanelPaneField field, NSString *_Nullable shape)
{
	if (button == nil)
		return nil;
	if (field == TSLaTeXPanelPaneFieldTitle)
		return button.explicitTitle ?: @"";
	NSString *identifier = shape;
	return identifier != nil ? [button shapeWithIdentifier:identifier].command : nil;
}

#pragma mark - The fields

@interface TSLaTeXPanelPaneController ()
- (void)fieldView:(NSTextView *)view undo:(id)sender;
- (void)fieldView:(NSTextView *)view redo:(id)sender;
- (BOOL)fieldHasUnsavedInput:(NSTextView *)view;
@end

// The field of a command or a name: its own Undo while typing, the pane's Undo after it is saved; the marks as tokens,
// copied and pasted as text.
@interface TSLaTeXPanelFieldView : NSTextView
@property (weak) TSLaTeXPanelPaneController *pane;
@property TSLaTeXPanelPaneField field;
@property (strong) NSUndoManager *fieldUndoManager;
- (void)insertText:(NSString *)text asMarks:(BOOL)marks;
@end

@implementation TSLaTeXPanelFieldView

- (NSUndoManager *)undoManager
{
	if (self.fieldUndoManager == nil)
		self.fieldUndoManager = [[NSUndoManager alloc] init];
	return self.fieldUndoManager;
}

- (void)undo:(id)sender
{
	[self.pane fieldView:self undo:sender];
}

- (void)redo:(id)sender
{
	[self.pane fieldView:self redo:sender];
}

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
	if ([item action] == @selector(undo:))
		return [[self undoManager] canUndo] || (![self.pane fieldHasUnsavedInput:self] && self.pane.canUndo);
	if ([item action] == @selector(redo:))
		return [[self undoManager] canRedo] || (![self.pane fieldHasUnsavedInput:self] && self.pane.canRedo);
	return [super validateUserInterfaceItem:item];
}

- (void)insertText:(NSString *)text asMarks:(BOOL)marks
{
	NSAttributedString *shown = marks ? TSDisplayOfText(text, [self font] ?: TSCommandFont(), [self textColor])
		: [[NSAttributedString alloc] initWithString:text attributes:[self typingAttributes]];
	NSRange range = [self selectedRange];
	if (![self shouldChangeTextInRange:range replacementString:[shown string]])
		return;
	[[self textStorage] replaceCharactersInRange:range withAttributedString:shown];
	[self didChangeText];
	[self setSelectedRange:NSMakeRange(range.location + [shown length], 0)];
}

- (void)insertNewline:(id)sender
{
	if (self.field == TSLaTeXPanelPaneFieldTitle)
		[[self window] selectNextKeyView:self];
	else
		[super insertNewline:sender];
}

- (void)insertTab:(id)sender
{
	if (self.field == TSLaTeXPanelPaneFieldTitle)
		[[self window] selectNextKeyView:self];
	else
		[super insertTab:sender];
}

- (void)insertBacktab:(id)sender
{
	[[self window] selectPreviousKeyView:self];
}

- (NSArray<NSPasteboardType> *)writablePasteboardTypes
{
	return @[NSPasteboardTypeString];
}

- (BOOL)writeSelectionToPasteboard:(NSPasteboard *)pasteboard type:(NSPasteboardType)type
{
	if (![type isEqualToString:NSPasteboardTypeString])
		return NO;
	NSMutableString *text = [NSMutableString string];
	for (NSValue *range in [self selectedRanges])
		[text appendString:TSTextOfDisplay([[self textStorage] attributedSubstringFromRange:[range rangeValue]])];
	return [pasteboard setString:text forType:NSPasteboardTypeString];
}

- (NSArray<NSPasteboardType> *)readablePasteboardTypes
{
	return @[NSPasteboardTypeString];
}

- (BOOL)readSelectionFromPasteboard:(NSPasteboard *)pasteboard type:(NSPasteboardType)type
{
	NSString *text = [pasteboard stringForType:NSPasteboardTypeString];
	if (text == nil)
		return NO;
	if (self.field == TSLaTeXPanelPaneFieldTitle)
		text = [[text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
	[self insertText:text asMarks:self.field == TSLaTeXPanelPaneFieldCommand];
	return YES;
}

@end

// The radio button of a shape in the list.
@interface TSLaTeXPanelShapeRow : NSTableCellView
@property (strong) NSButton *radio;
@property (strong) NSImageView *picture;
/// The title of the shape when it has no picture (the title rules of a button showing it).
@property (strong) NSTextField *title;
/// The first line of the command, or the word for empty for a draft.
@property (strong) NSTextField *label;
/// What the shape is for, below the command (§3.4); hidden when there is nothing to tell.
@property (strong) NSTextField *usage;
/// "Default" at the end of the row of the button's default shape (§3.1), apart from the radio button; hidden in the
/// other rows.
@property (strong) NSTextField *defaultMark;
@end

@implementation TSLaTeXPanelShapeRow
@end

// A row of the search: the group, the picture or the title of the button, and its command.
@interface TSLaTeXPanelResultRow : NSTableCellView
@property (strong) NSTextField *groupName;
@property (strong) NSImageView *picture;
/// The title of the button when it has no picture (§3.4).
@property (strong) NSTextField *title;
/// The first line of the command the button inserts, its marks as written.
@property (strong) NSTextField *command;
@end

@implementation TSLaTeXPanelResultRow
@end

// The first line of a command as the lists show it: the marks stay as they are written.
static NSString *TSFirstLineOfCommand(NSString *command)
{
	return [[command componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] firstObject] ?: @"";
}

#pragma mark - The pane

static void (^TSCommandTextDecorator)(NSTextView *);

@interface TSLaTeXPanelPaneController () <NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate,
	TSLaTeXPanelButtonGridDelegate, NSSearchFieldDelegate>
@property (readwrite, nullable) TSLaTeXPanelStore *store;
@property (strong) NSUserDefaults *defaults;
@property (strong) TSSettingsStateStore *stateStore;
@property (readwrite, copy) NSString *group;
@property (readwrite, copy, nullable) NSString *buttonIdentifier;
@property (readwrite, copy, nullable) NSString *shapeIdentifier;
@property (strong) NSMutableArray<TSLaTeXPanelPaneRecord *> *undoRecords, *redoRecords;
@property (strong, nullable) TSLaTeXPanelEditTarget *editTarget;
@property (strong, nullable) NSTimer *saveTimer;
// The pane is writing (the store's notifications of it are not changes from outside), showing the store (the end of
// editing it causes saves nothing), saving.
@property NSInteger writing;
@property NSInteger syncing;
@property BOOL committing;
// What each field shows: the button and shape, to know when its own Undo is about another one.
@property (copy, nullable) NSString *commandBinding, *titleBinding;
@property (copy) NSArray<NSDictionary *> *results;

@property (readwrite) TSLaTeXPanelButtonGrid *grid;
@property (readwrite) NSTableView *shapeTable, *resultTable;
@property (readwrite) NSTextView *commandView, *titleView;
@property (readwrite) NSSearchField *searchField;
@property (readwrite) NSTextField *noteField;
@property (readwrite) NSButton *outlinesButton, *resetButtonButton, *exportButton, *importButton, *resetAllButton,
	*addShapeButton, *removeShapeButton, *addButtonButton, *removeButtonButton;
@property (readwrite) NSPopUpButton *insertButton;
@property (readwrite) NSArray<NSSegmentedControl *> *groupChoosers;
@property (readwrite) NSArray<NSArray<NSString *> *> *groupsOfChoosers;
@property (readwrite) BOOL searchBesideGroups;
@property (strong) NSScrollView *gridScroll, *resultScroll, *titleScroll, *commandScroll;
@property (strong) NSLayoutConstraint *gridHeight;
@property (strong) TSListBottomBar *buttonBar, *shapeBar;
@property (strong) NSTextField *titleLabel;
@property (strong) NSButton *helpButton, *showPanelButton;
@property (strong, nullable) NSPopover *symbolsPopover;
@end

@implementation TSLaTeXPanelPaneController

+ (void (^)(NSTextView *))commandTextDecorator
{
	return TSCommandTextDecorator;
}

+ (void)setCommandTextDecorator:(void (^)(NSTextView *))decorator
{
	TSCommandTextDecorator = [decorator copy];
}

- (instancetype)initWithStore:(TSLaTeXPanelStore *)store defaults:(NSUserDefaults *)defaults
{
	if ((self = [super initWithNibName:nil bundle:nil])) {
		_store = store;
		_defaults = defaults;
		_stateStore = [[TSSettingsStateStore alloc] initWithDefaults:defaults];
		_group = store.catalog.groups.firstObject ?: @"Math";
		_language = [store.catalog.currentLanguage copy];
		_undoRecords = [NSMutableArray array];
		_redoRecords = [NSMutableArray array];
		_results = @[];
		__weak TSLaTeXPanelPaneController *weakSelf = self;
		_alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) {
			NSWindow *window = weakSelf.view.window;
			if (window != nil)
				[alert beginSheetModalForWindow:window completionHandler:completion];
			else
				completion([alert runModal]);
		};
		_savePanelPresenter = ^(NSSavePanel *panel, void (^completion)(NSURL *)) {
			NSWindow *window = weakSelf.view.window;
			void (^done)(NSModalResponse) = ^(NSModalResponse response) { completion(response == NSModalResponseOK ? panel.URL : nil); };
			if (window != nil)
				[panel beginSheetModalForWindow:window completionHandler:done];
			else
				done([panel runModal]);
		};
		_openPanelPresenter = ^(NSOpenPanel *panel, void (^completion)(NSURL *)) {
			NSWindow *window = weakSelf.view.window;
			void (^done)(NSModalResponse) = ^(NSModalResponse response) { completion(response == NSModalResponseOK ? panel.URL : nil); };
			if (window != nil)
				[panel beginSheetModalForWindow:window completionHandler:done];
			else
				done([panel runModal]);
		};
		if (store != nil) {
			[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(storeDidChange:)
														 name:TSLaTeXPanelButtonsDidChangeNotification object:store];
			// Everything the panel does saves what is typed here first.
			[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(panelWillAct:)
														 name:TSLaTeXPanelWillMakeMenuNotification object:nil];
		}
		[defaults addObserver:self forKeyPath:TSOutlinesKey options:0 context:NULL];
		// The cells take their sizes from the screen the panel goes by (TSLaTeXPanelLayout), as the panel does: the
		// panel tells when that screen changes as it is shown, hidden, closed or moved; the screens changing, and the
		// pane's own window going to another screen, are followed here too.
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screensDidChange:)
													 name:TSLaTeXPanelReferenceScreenDidChangeNotification object:nil];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screensDidChange:)
													 name:NSApplicationDidChangeScreenParametersNotification object:nil];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screensDidChange:)
													 name:NSWindowDidChangeScreenNotification object:nil];
	}
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[_defaults removeObserver:self forKeyPath:TSOutlinesKey];
	[_saveTimer invalidate];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
	// The defaults may tell on another thread; the switch is set on the main thread.
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	void (^update)(void) = ^{
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane != nil && [pane isViewLoaded])
			[pane.outlinesButton setState:[pane.defaults boolForKey:TSOutlinesKey] ? NSControlStateValueOff : NSControlStateValueOn];
	};
	if ([NSThread isMainThread])
		update();
	else
		dispatch_async(dispatch_get_main_queue(), update);
}

- (BOOL)isCustomGroup
{
	return [self.group isEqualToString:TSLaTeXPanelGroupCustomized];
}

#pragma mark View

- (NSButton *)button:(NSString *)title action:(SEL)action identifier:(NSString *)identifier
{
	NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
	button.translatesAutoresizingMaskIntoConstraints = NO;
	button.identifier = identifier;
	return button;
}

- (NSTextField *)heading:(NSString *)title
{
	NSTextField *label = [NSTextField labelWithString:title];
	label.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
	label.translatesAutoresizingMaskIntoConstraints = NO;
	return label;
}

- (TSLaTeXPanelFieldView *)fieldView:(TSLaTeXPanelPaneField)field scroll:(NSScrollView *_Nonnull *_Nonnull)scroll
{
	NSScrollView *frame = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 80)];
	frame.translatesAutoresizingMaskIntoConstraints = NO;
	frame.borderType = NSBezelBorder;
	frame.hasVerticalScroller = field == TSLaTeXPanelPaneFieldCommand;
	frame.autohidesScrollers = YES;
	TSLaTeXPanelFieldView *view = [[TSLaTeXPanelFieldView alloc] initWithFrame:NSMakeRect(0, 0, 300, 80)];
	view.pane = self;
	view.field = field;
	view.delegate = self;
	view.richText = NO;
	view.importsGraphics = NO;
	view.allowsUndo = YES;
	view.automaticQuoteSubstitutionEnabled = NO;
	view.automaticDashSubstitutionEnabled = NO;
	view.automaticTextReplacementEnabled = NO;
	view.automaticSpellingCorrectionEnabled = NO;
	view.continuousSpellCheckingEnabled = NO;
	view.font = field == TSLaTeXPanelPaneFieldCommand ? TSCommandFont() : [NSFont systemFontOfSize:[NSFont systemFontSize]];
	view.textContainerInset = NSMakeSize(2, 3);
	view.verticallyResizable = YES;
	view.horizontallyResizable = NO;
	view.autoresizingMask = NSViewWidthSizable;
	view.textContainer.widthTracksTextView = YES;
	if (field == TSLaTeXPanelPaneFieldTitle) {
		view.textContainer.maximumNumberOfLines = 1;
		view.textContainer.lineBreakMode = NSLineBreakByTruncatingTail;
	}
	frame.documentView = view;
	*scroll = frame;
	if (field == TSLaTeXPanelPaneFieldCommand && TSCommandTextDecorator != nil)
		TSCommandTextDecorator(view);
	return view;
}

- (void)loadView
{
	NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 700, 620)];
	view.translatesAutoresizingMaskIntoConstraints = NO;
	view.identifier = @"latexpanel.pane";
	TSLaTeXPanelCatalog *catalog = self.store.catalog;

	// The note of the read-only state, and Show LaTeX Panel.
	NSTextField *note = [NSTextField wrappingLabelWithString:@""];
	note.translatesAutoresizingMaskIntoConstraints = NO;
	note.textColor = [NSColor secondaryLabelColor];
	note.identifier = @"latexpanel.note";
	[note setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
	self.noteField = note;
	NSButton *show = [self button:NSLocalizedString(@"Show LaTeX Panel", @"Settings › LaTeX Panel: shows the LaTeX Panel")
						   action:@selector(showLaTeXPanel:) identifier:@"latexpanel.show-panel"];
	self.showPanelButton = show;

	// The groups, as the two rows of the panel, made from the catalog.
	NSMutableArray<NSSegmentedControl *> *choosers = [NSMutableArray array];
	NSArray<NSArray<NSString *> *> *rows = catalog != nil ? @[[catalog groupsOfTier:TSLaTeXPanelTierUpper], [catalog groupsOfTier:TSLaTeXPanelTierLower]] : @[@[], @[]];
	self.groupsOfChoosers = rows;
	for (NSArray<NSString *> *row in rows) {
		NSMutableArray<NSString *> *labels = [NSMutableArray array];
		for (NSString *group in row)
			[labels addObject:[catalog titleOfGroup:group language:[self language]]];
		NSSegmentedControl *chooser = [NSSegmentedControl segmentedControlWithLabels:labels trackingMode:NSSegmentSwitchTrackingSelectOne
																			  target:self action:@selector(chooseGroup:)];
		chooser.translatesAutoresizingMaskIntoConstraints = NO;
		chooser.identifier = [choosers count] == 0 ? @"latexpanel.groups.upper" : @"latexpanel.groups.lower";
		// Without the buttons (no catalog was read), no empty row shows.
		chooser.hidden = [row count] == 0;
		[choosers addObject:chooser];
	}
	self.groupChoosers = choosers;
	// Both rows fit the narrowest pane: in the small size when one is wider in the regular size. The search field goes
	// beside the lower row when it fits there, else on a row of its own below it, never over a group.
	CGFloat widest = MAX(choosers[0].fittingSize.width, choosers[1].fittingSize.width);
	if (widest > TSNarrowestPaneWidth)
		for (NSSegmentedControl *chooser in choosers) {
			chooser.controlSize = NSControlSizeSmall;
			chooser.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
		}
	self.searchBesideGroups = choosers[1].fittingSize.width + TSSearchGap + TSSearchWidth <= TSNarrowestPaneWidth;
	NSSearchField *search = [[NSSearchField alloc] init];
	search.translatesAutoresizingMaskIntoConstraints = NO;
	search.placeholderString = NSLocalizedString(@"Search Commands", @"Settings › LaTeX Panel: the search field of the buttons");
	search.accessibilityLabel = search.placeholderString;
	search.identifier = @"latexpanel.search";
	search.delegate = self;
	search.target = self;
	search.action = @selector(searchChanged:);
	search.sendsSearchStringImmediately = YES;
	[search.widthAnchor constraintEqualToConstant:TSSearchWidth].active = YES;
	self.searchField = search;

	// The buttons of the group, scrolling sideways when wider than the pane, or the results of the search.
	TSLaTeXPanelButtonGrid *grid = [[TSLaTeXPanelButtonGrid alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
	grid.delegate = self;
	grid.identifier = @"latexpanel.grid";
	self.grid = grid;
	NSScrollView *gridScroll = [[NSScrollView alloc] init];
	gridScroll.translatesAutoresizingMaskIntoConstraints = NO;
	gridScroll.drawsBackground = NO;
	gridScroll.hasHorizontalScroller = YES;
	gridScroll.autohidesScrollers = YES;
	gridScroll.documentView = grid;
	self.gridScroll = gridScroll;
	self.gridHeight = [gridScroll.heightAnchor constraintEqualToConstant:100];
	self.gridHeight.active = YES;
	NSTableView *results = [[NSTableView alloc] init];
	results.headerView = nil;
	results.style = NSTableViewStyleInset;
	results.rowHeight = 30;
	results.identifier = @"latexpanel.results";
	results.accessibilityLabel = search.placeholderString;
	NSTableColumn *resultColumn = [[NSTableColumn alloc] initWithIdentifier:@"result"];
	resultColumn.title = @"";
	[results addTableColumn:resultColumn];
	results.dataSource = self;
	results.delegate = self;
	results.target = self;
	results.action = @selector(chooseResult:);
	self.resultTable = results;
	NSScrollView *resultScroll = [[NSScrollView alloc] init];
	resultScroll.translatesAutoresizingMaskIntoConstraints = NO;
	resultScroll.documentView = results;
	resultScroll.hasVerticalScroller = YES;
	resultScroll.drawsBackground = NO;
	resultScroll.hidden = YES;
	self.resultScroll = resultScroll;

	// The custom buttons: add, delete, duplicate.
	TSListBottomBar *buttonBar = [[TSListBottomBar alloc] initWithTarget:self addAction:@selector(addButton:)
		addToolTip:NSLocalizedString(@"Add Button", @"Settings › LaTeX Panel: adds a custom button")
		removeAction:@selector(removeButton:) removeToolTip:NSLocalizedString(@"Delete Button", @"Settings › LaTeX Panel: deletes a custom button")
		actionsToolTip:NSLocalizedString(@"More", @"Settings › LaTeX Panel: the menu of more actions")];
	buttonBar.translatesAutoresizingMaskIntoConstraints = NO;
	buttonBar.identifier = @"latexpanel.button-bar";
	NSMenuItem *duplicateButton = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Duplicate", @"Settings › LaTeX Panel: duplicates a button or shape")
															 action:@selector(duplicateButton:) keyEquivalent:@""];
	duplicateButton.target = self;
	[buttonBar.actionsButton.menu addItem:duplicateButton];
	self.buttonBar = buttonBar;
	self.addButtonButton = buttonBar.addButton;
	self.removeButtonButton = buttonBar.removeButton;

	// The shapes of the button.
	NSTableView *shapes = [[NSTableView alloc] init];
	shapes.headerView = nil;
	shapes.rowHeight = 30;
	shapes.style = NSTableViewStyleFullWidth;
	shapes.backgroundColor = [NSColor clearColor];
	shapes.identifier = @"latexpanel.shapes";
	shapes.accessibilityLabel = NSLocalizedString(@"Shapes", @"Settings › LaTeX Panel: the shapes of a button");
	NSTableColumn *shapeColumn = [[NSTableColumn alloc] initWithIdentifier:@"shape"];
	shapeColumn.title = @"";
	[shapes addTableColumn:shapeColumn];
	shapes.dataSource = self;
	shapes.delegate = self;
	[shapes registerForDraggedTypes:@[TSShapeRowType]];
	[shapes setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
	self.shapeTable = shapes;
	NSScrollView *shapeScroll = [[NSScrollView alloc] init];
	shapeScroll.translatesAutoresizingMaskIntoConstraints = NO;
	shapeScroll.documentView = shapes;
	shapeScroll.hasVerticalScroller = YES;
	shapeScroll.autohidesScrollers = YES;
	shapeScroll.drawsBackground = NO;
	TSListBottomBar *shapeBar = [[TSListBottomBar alloc] initWithTarget:self addAction:@selector(addShape:)
		addToolTip:NSLocalizedString(@"Add Shape", @"Settings › LaTeX Panel: adds a shape to a button")
		removeAction:@selector(removeShape:) removeToolTip:NSLocalizedString(@"Delete Shape", @"Settings › LaTeX Panel: deletes a shape")
		actionsToolTip:NSLocalizedString(@"More", @"Settings › LaTeX Panel: the menu of more actions")];
	shapeBar.translatesAutoresizingMaskIntoConstraints = NO;
	shapeBar.identifier = @"latexpanel.shape-bar";
	for (NSArray *item in @[@[NSLocalizedString(@"Duplicate", @""), NSStringFromSelector(@selector(duplicateShape:))],
							@[NSLocalizedString(@"Move Up", @"Settings › LaTeX Panel: moves a shape up"), NSStringFromSelector(@selector(moveShapeUp:))],
							@[NSLocalizedString(@"Move Down", @"Settings › LaTeX Panel: moves a shape down"), NSStringFromSelector(@selector(moveShapeDown:))]]) {
		NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:item[0] action:NSSelectorFromString(item[1]) keyEquivalent:@""];
		menuItem.target = self;
		[shapeBar.actionsButton.menu addItem:menuItem];
	}
	self.shapeBar = shapeBar;
	self.addShapeButton = shapeBar.addButton;
	self.removeShapeButton = shapeBar.removeButton;
	TSListFrameView *shapeFrame = [[TSListFrameView alloc] init];
	shapeFrame.translatesAutoresizingMaskIntoConstraints = NO;
	[shapeFrame addSubview:shapeScroll];
	[shapeFrame addSubview:shapeBar];

	// What the shape inserts, and the name of a custom button.
	NSScrollView *titleScroll = nil, *commandScroll = nil;
	self.titleView = [self fieldView:TSLaTeXPanelPaneFieldTitle scroll:&titleScroll];
	self.titleView.identifier = @"latexpanel.name";
	self.titleView.accessibilityLabel = NSLocalizedString(@"Button Name", @"Settings › LaTeX Panel: the name of a custom button");
	self.titleScroll = titleScroll;
	self.titleLabel = [NSTextField labelWithString:self.titleView.accessibilityLabel ?: @""];
	self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
	self.commandView = [self fieldView:TSLaTeXPanelPaneFieldCommand scroll:&commandScroll];
	self.commandView.identifier = @"latexpanel.command";
	self.commandView.accessibilityLabel = NSLocalizedString(@"Inserted Text", @"Settings › LaTeX Panel: the text a shape inserts");
	self.commandScroll = commandScroll;
	NSPopUpButton *insert = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
	insert.translatesAutoresizingMaskIntoConstraints = NO;
	insert.identifier = @"latexpanel.insert";
	[insert addItemWithTitle:NSLocalizedString(@"Insert", @"Key binding Insert menu")];
	// The items and order of Insert of the key bindings.
	TSAddPlaceholderInsertItems(insert.menu, self, @selector(insertMark:));
	self.insertButton = insert;
	NSButton *help = [NSButton buttonWithTitle:@"" target:self action:@selector(showSymbols:)];
	help.translatesAutoresizingMaskIntoConstraints = NO;
	help.bezelStyle = NSBezelStyleHelpButton;
	help.identifier = @"latexpanel.symbols";
	help.accessibilityLabel = NSLocalizedString(@"Symbols", @"Key binding symbols help button");
	help.toolTip = help.accessibilityLabel;
	self.helpButton = help;

	// The buttons below.
	self.resetButtonButton = [self button:NSLocalizedString(@"Reset Button to Default", @"Settings › LaTeX Panel: resets the button chosen")
								   action:@selector(resetButton:) identifier:@"latexpanel.reset-button"];
	self.exportButton = [self button:NSLocalizedString(@"Export…", @"Settings › LaTeX Panel: exports the buttons")
							  action:@selector(exportButtons:) identifier:@"latexpanel.export"];
	self.importButton = [self button:NSLocalizedString(@"Import…", @"Settings › LaTeX Panel: imports buttons")
							  action:@selector(importButtons:) identifier:@"latexpanel.import"];
	self.resetAllButton = [self button:NSLocalizedString(@"Reset All to Defaults…", @"Settings › LaTeX Panel: resets every button")
								action:@selector(resetAllButtons:) identifier:@"latexpanel.reset-all"];
	NSButton *outlines = [NSButton checkboxWithTitle:NSLocalizedString(@"Always Show Button Outlines", @"Settings › LaTeX Panel: LPanelOutlines")
											  target:self action:@selector(toggleOutlines:)];
	outlines.translatesAutoresizingMaskIntoConstraints = NO;
	outlines.identifier = @"latexpanel.outlines";
	outlines.state = [self.defaults boolForKey:TSOutlinesKey] ? NSControlStateValueOff : NSControlStateValueOn;
	self.outlinesButton = outlines;

	NSTextField *shapesHeading = [self heading:shapes.accessibilityLabel];
	NSTextField *commandHeading = [self heading:self.commandView.accessibilityLabel];
	for (NSView *child in @[note, show, choosers[0], choosers[1], search, gridScroll, resultScroll, buttonBar, shapesHeading, shapeFrame,
							commandHeading, self.titleLabel, titleScroll, commandScroll, insert, help, self.resetButtonButton,
							self.exportButton, self.importButton, self.resetAllButton, outlines])
		[view addSubview:child];
	NSView *editor = commandScroll;
	[NSLayoutConstraint activateConstraints:@[
		[show.topAnchor constraintEqualToAnchor:view.topAnchor],
		[show.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[note.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[note.centerYAnchor constraintEqualToAnchor:show.centerYAnchor],
		[note.trailingAnchor constraintLessThanOrEqualToAnchor:show.leadingAnchor constant:-12],
		[choosers[0].topAnchor constraintEqualToAnchor:show.bottomAnchor constant:12],
		[choosers[0].leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[choosers[1].topAnchor constraintEqualToAnchor:choosers[0].bottomAnchor constant:6],
		[choosers[1].leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[search.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[gridScroll.topAnchor constraintEqualToAnchor:(self.searchBesideGroups ? choosers[1] : search).bottomAnchor constant:12],
		[gridScroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[gridScroll.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[resultScroll.topAnchor constraintEqualToAnchor:gridScroll.topAnchor],
		[resultScroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[resultScroll.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[resultScroll.heightAnchor constraintEqualToAnchor:gridScroll.heightAnchor],
		[buttonBar.topAnchor constraintEqualToAnchor:gridScroll.bottomAnchor constant:4],
		[buttonBar.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[buttonBar.widthAnchor constraintEqualToConstant:200],
		[shapesHeading.topAnchor constraintEqualToAnchor:buttonBar.bottomAnchor constant:12],
		[shapesHeading.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[shapeFrame.topAnchor constraintEqualToAnchor:shapesHeading.bottomAnchor constant:6],
		[shapeFrame.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[shapeFrame.widthAnchor constraintEqualToAnchor:view.widthAnchor multiplier:0.45],
		[shapeScroll.topAnchor constraintEqualToAnchor:shapeFrame.topAnchor],
		[shapeScroll.leadingAnchor constraintEqualToAnchor:shapeFrame.leadingAnchor],
		[shapeScroll.trailingAnchor constraintEqualToAnchor:shapeFrame.trailingAnchor],
		[shapeScroll.heightAnchor constraintEqualToConstant:150],
		[shapeBar.topAnchor constraintEqualToAnchor:shapeScroll.bottomAnchor],
		[shapeBar.leadingAnchor constraintEqualToAnchor:shapeFrame.leadingAnchor],
		[shapeBar.trailingAnchor constraintEqualToAnchor:shapeFrame.trailingAnchor],
		[shapeBar.bottomAnchor constraintEqualToAnchor:shapeFrame.bottomAnchor],
		[commandHeading.topAnchor constraintEqualToAnchor:shapesHeading.topAnchor],
		[commandHeading.leadingAnchor constraintEqualToAnchor:shapeFrame.trailingAnchor constant:16],
		[self.titleLabel.topAnchor constraintEqualToAnchor:shapeFrame.topAnchor],
		[self.titleLabel.leadingAnchor constraintEqualToAnchor:commandHeading.leadingAnchor],
		[titleScroll.topAnchor constraintEqualToAnchor:self.titleLabel.bottomAnchor constant:4],
		[titleScroll.leadingAnchor constraintEqualToAnchor:commandHeading.leadingAnchor],
		[titleScroll.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[titleScroll.heightAnchor constraintEqualToConstant:24],
		[editor.topAnchor constraintEqualToAnchor:titleScroll.bottomAnchor constant:8],
		[editor.leadingAnchor constraintEqualToAnchor:commandHeading.leadingAnchor],
		[editor.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[editor.bottomAnchor constraintEqualToAnchor:insert.topAnchor constant:-6],
		[insert.bottomAnchor constraintEqualToAnchor:shapeFrame.bottomAnchor],
		[help.centerYAnchor constraintEqualToAnchor:insert.centerYAnchor],
		[help.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[insert.trailingAnchor constraintEqualToAnchor:help.leadingAnchor constant:-8],
		[self.resetButtonButton.topAnchor constraintEqualToAnchor:shapeFrame.bottomAnchor constant:16],
		[self.resetButtonButton.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[self.resetAllButton.centerYAnchor constraintEqualToAnchor:self.resetButtonButton.centerYAnchor],
		[self.resetAllButton.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[self.resetAllButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.resetButtonButton.trailingAnchor constant:12],
		// Export and Import on the row below, beside the outlines, so that both rows fit the width of Settings.
		[self.importButton.centerYAnchor constraintEqualToAnchor:outlines.centerYAnchor],
		[self.importButton.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
		[self.exportButton.centerYAnchor constraintEqualToAnchor:outlines.centerYAnchor],
		[self.exportButton.trailingAnchor constraintEqualToAnchor:self.importButton.leadingAnchor constant:-8],
		[self.exportButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:outlines.trailingAnchor constant:12],
		[outlines.topAnchor constraintEqualToAnchor:self.resetButtonButton.bottomAnchor constant:12],
		[outlines.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
		[self.importButton.bottomAnchor constraintLessThanOrEqualToAnchor:view.bottomAnchor],
		[outlines.bottomAnchor constraintEqualToAnchor:view.bottomAnchor]]];
	if (self.searchBesideGroups)
		[NSLayoutConstraint activateConstraints:@[[search.centerYAnchor constraintEqualToAnchor:choosers[1].centerYAnchor],
			[search.leadingAnchor constraintGreaterThanOrEqualToAnchor:choosers[1].trailingAnchor constant:TSSearchGap]]];
	else
		[search.topAnchor constraintEqualToAnchor:choosers[1].bottomAnchor constant:8].active = YES;
	// Without the name, the field of the command takes its place.
	self.view = view;
	[self showSavedChoice];
}

// Whether the button chosen can be changed (a button of the user's in an empty place by Placed, the others by the
// container of their group), or with none chosen the buttons of the group shown.
- (BOOL)canChange
{
	NSString *button = self.buttonIdentifier;
	if (self.store == nil)
		return NO;
	return button != nil && [self currentButton] != nil ? [self.store canChangeButton:button] : [self.store canChangeGroup:self.group];
}

#pragma mark Choosing

- (NSDictionary *)savedState
{
	return [self.stateStore paneStateOfCategory:TSSettingsCategoryLaTeXPanel];
}

- (void)saveChoice
{
	NSMutableDictionary *state = [[self savedState] mutableCopy];
	NSMutableDictionary *buttons = [([state[TSStateButtonsKey] isKindOfClass:[NSDictionary class]] ? state[TSStateButtonsKey] : @{}) mutableCopy];
	buttons[self.group] = self.buttonIdentifier;
	state[TSStateGroupKey] = self.group;
	state[TSStateButtonsKey] = buttons;
	[self.stateStore savePaneState:state ofCategory:TSSettingsCategoryLaTeXPanel];
}

- (nullable NSString *)savedButtonOfGroup:(NSString *)group
{
	id buttons = [self savedState][TSStateButtonsKey];
	id button = [buttons isKindOfClass:[NSDictionary class]] ? buttons[group] : nil;
	return [button isKindOfClass:[NSString class]] ? button : nil;
}

// The buttons a page shows: those TeXShop comes with, then those of the user's in its empty places by their tags.
- (NSArray<TSLaTeXPanelButton *> *)shownButtonsOfGroup:(NSString *)group
{
	NSArray<TSLaTeXPanelButton *> *buttons = [self.store buttonsOfGroup:group] ?: @[];
	if ([group isEqualToString:TSLaTeXPanelGroupCustomized])
		return buttons;
	NSDictionary<NSNumber *, TSLaTeXPanelButton *> *placed = [self.store placedButtonsOfGroup:group];
	for (NSNumber *tag in [[placed allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		TSLaTeXPanelButton *button = placed[tag];
		if (button != nil)
			buttons = [buttons arrayByAddingObject:button];
	}
	return buttons;
}

- (nullable TSLaTeXPanelButton *)shownButton:(nullable NSString *)identifier inGroup:(NSString *)group
{
	if (identifier == nil)
		return nil;
	for (TSLaTeXPanelButton *button in [self shownButtonsOfGroup:group])
		if (TSLaTeXPanelIdentifiersMatch(button.identifier, identifier))
			return button;
	return nil;
}

- (void)setGroup:(NSString *)group buttonIdentifier:(nullable NSString *)button
{
	self.group = group;
	self.buttonIdentifier = button;
	self.shapeIdentifier = nil;
	[self saveChoice];
	[self reloadAll];
	NSString *shown = self.buttonIdentifier;
	if (shown != nil) {
		TSLaTeXPanelGridCell *cell = [self.grid cellOfButton:shown];
		if (cell != nil)
			[cell scrollRectToVisible:[cell bounds]];
	}
}

- (void)showSavedChoice
{
	if (self.store == nil) {
		[self reloadAll];
		return;
	}
	NSString *group = [self savedState][TSStateGroupKey];
	if (![group isKindOfClass:[NSString class]] || ![self.store.catalog.groups containsObject:group])
		group = self.store.catalog.groups.firstObject ?: @"Math";
	TSLaTeXPanelButton *button = [self shownButton:[self savedButtonOfGroup:group] inGroup:group] ?: [self.store buttonsOfGroup:group].firstObject;
	self.group = group;
	self.buttonIdentifier = button.identifier;
	self.shapeIdentifier = nil;
	[self reloadAll];
}

- (BOOL)showGroup:(NSString *)group button:(NSString *)identifier
{
	(void)self.view;
	[self commitPendingEdit];
	if (self.store == nil)
		return NO;
	if ([self.searchField.stringValue length])
		[self setSearchText:@""];
	NSArray<NSString *> *groups = self.store.catalog.groups;
	if (identifier != nil) {
		TSLaTeXPanelButton *button = [self.store buttonWithIdentifier:identifier];
		NSString *place = button.group ?: [self.store.catalog groupOfButton:identifier]
			?: (TSLaTeXPanelIsUserIdentifier(identifier) ? TSLaTeXPanelGroupCustomized : group);
		if (button != nil && [self shownButton:identifier inGroup:button.group] != nil) {
			[self setGroup:button.group buttonIdentifier:button.identifier];
			return YES;
		}
		// Not shown: only its group, nothing chosen.
		if (place != nil && [groups containsObject:place]) {
			self.group = place;
			self.buttonIdentifier = nil;
			self.shapeIdentifier = nil;
			[self reloadAll];
		}
		return NO;
	}
	if (group == nil || ![groups containsObject:group])
		return NO;
	TSLaTeXPanelButton *button = [self shownButton:[self savedButtonOfGroup:group] inGroup:group] ?: [self.store buttonsOfGroup:group].firstObject;
	[self setGroup:group buttonIdentifier:button.identifier];
	return YES;
}

- (BOOL)showSearchTarget:(NSString *)target
{
	NSString *buttonPrefix = @"latexpanel.button.", *groupPrefix = @"latexpanel.group.";
	if ([target hasPrefix:groupPrefix])
		return [self showGroup:[target substringFromIndex:[groupPrefix length]] button:nil];
	if (![target hasPrefix:buttonPrefix])
		return NO;
	NSString *identifier = [target substringFromIndex:[buttonPrefix length]];
	return [self showGroup:[self.store.catalog groupOfButton:identifier] button:identifier];
}

// What the search of the whole settings finds (§3.3): the names of the groups, and the buttons as TeXShop comes with
// them, by their titles and the commands of their shapes; never what the user wrote. A button the user hid or deleted
// is found too: choosing it shows its group (showGroup:button:).
- (NSArray<TSSettingsSearchEntry *> *)settingsSearchEntries
{
	NSMutableArray<TSSettingsSearchEntry *> *entries = [NSMutableArray array];
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	for (NSString *group in catalog.groups) {
		NSString *name = [catalog titleOfGroup:group language:[self language]];
		if ([name length])
			[entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryLaTeXPanel target:[@"latexpanel.group." stringByAppendingString:group]
																		  text:name weight:TSSettingsSearchWeightLabel command:NO]];
		for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:group]) {
			NSString *target = TSLaTeXPanelButtonViewIdentifier(button.identifier);
			TSLaTeXPanelFace *face = [catalog faceOfButton:button language:[self language]];
			NSString *title = [face.title length] ? face.title : TSLaTeXPanelCommandName(button.displayedShape.command ?: @"");
			// The name of the group goes with each button found: a command several buttons have is found in each.
			NSString *context = [name length] ? name : nil;
			if ([title length])
				[entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryLaTeXPanel target:target text:title
																			weight:TSSettingsSearchWeightLabel command:NO context:context]];
			NSMutableOrderedSet<NSString *> *commands = [NSMutableOrderedSet orderedSet];
			for (TSLaTeXPanelShape *shape in button.shapes) {
				NSString *defaultCommand = shape.defaultCommand;
				if (defaultCommand != nil)
					[commands addObject:TSLaTeXPanelCommandName(defaultCommand)];
			}
			[commands removeObject:title];
			for (NSString *command in commands)
				if ([command length])
					[entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryLaTeXPanel target:target text:command
																				weight:TSSettingsSearchWeightChoice command:NO context:context]];
		}
	}
	return entries;
}

- (void)selectGroup:(NSString *)group
{
	[self commitPendingEdit];
	if (![self.store.catalog.groups containsObject:group])
		return;
	TSLaTeXPanelButton *button = [self shownButton:[self savedButtonOfGroup:group] inGroup:group] ?: [self.store buttonsOfGroup:group].firstObject;
	[self setGroup:group buttonIdentifier:button.identifier];
}

- (void)chooseGroup:(NSSegmentedControl *)sender
{
	NSUInteger row = [self.groupChoosers indexOfObject:sender];
	NSInteger segment = [sender selectedSegment];
	if (row == NSNotFound || segment < 0)
		return;
	NSArray<NSString *> *groups = self.groupsOfChoosers[row];
	if ((NSUInteger)segment < [groups count])
		[self selectGroup:groups[(NSUInteger)segment]];
}

- (void)selectButton:(NSString *)identifier
{
	[self commitPendingEdit];
	if ([self shownButton:identifier inGroup:self.group] == nil)
		return;
	self.buttonIdentifier = identifier;
	self.shapeIdentifier = nil;
	[self saveChoice];
	[self reloadAll];
}

- (void)selectShape:(NSString *)shapeIdentifier
{
	[self commitPendingEdit];
	self.shapeIdentifier = shapeIdentifier;
	[self reloadAll];
}

#pragma mark What is shown

- (nullable TSLaTeXPanelButton *)currentButton
{
	return [self shownButton:self.buttonIdentifier inGroup:self.group];
}

// The shape chosen in the list: the one chosen, or the one the button shows, or its first.
- (nullable TSLaTeXPanelShape *)currentShape
{
	TSLaTeXPanelButton *button = [self currentButton];
	NSString *shapeIdentifier = self.shapeIdentifier;
	TSLaTeXPanelShape *shape = shapeIdentifier != nil ? [button shapeWithIdentifier:shapeIdentifier] : nil;
	return shape ?: button.displayedShape ?: button.shapes.firstObject;
}

- (TSLaTeXPanelFace *)faceOf:(TSLaTeXPanelButton *)button
{
	return [self.store.catalog faceOfButton:button language:[self language]];
}

- (NSString *)titleOf:(TSLaTeXPanelButton *)button
{
	TSLaTeXPanelFace *face = [self faceOf:button];
	return [face.title length] ? face.title : TSLaTeXPanelCommandName(button.displayedShape.command ?: @"");
}

// What the tooltip and VoiceOver's help of a button tell after its name (§3.4, §4.7): what the shape it shows is for,
// then Changed for a button TeXShop comes with whose content is changed (not its choice of shape alone), or Custom for
// a button of the user's. Nil when none.
- (nullable NSString *)helpOf:(TSLaTeXPanelButton *)button
{
	NSMutableArray<NSString *> *lines = [NSMutableArray array];
	TSLaTeXPanelShape *shape = button.displayedShape;
	NSString *usage = shape != nil ? [self.store.catalog usageOfShape:shape language:[self language]] : nil;
	if ([usage length])
		[lines addObject:usage];
	if (TSLaTeXPanelIsUserIdentifier(button.identifier))
		[lines addObject:NSLocalizedString(@"Custom", @"LaTeX Panel: what VoiceOver and the tooltip tell of a button the user made")];
	else if ([self.store isButtonContentChanged:button.identifier])
		[lines addObject:NSLocalizedString(@"Changed", @"Settings › LaTeX Panel: a button changed from its default, as VoiceOver reads it")];
	return [lines count] ? [lines componentsJoinedByString:@"\n"] : nil;
}

- (TSLaTeXPanelGridItem *)itemOf:(TSLaTeXPanelButton *)button
{
	TSLaTeXPanelFace *face = [self faceOf:button];
	NSString *title = [self titleOf:button];
	BOOL user = TSLaTeXPanelIsUserIdentifier(button.identifier);
	// The dot goes by the content only: a shape chosen is no change of it (§3.1).
	BOOL placed = [self.store isPlacedButton:button.identifier group:NULL tag:NULL];
	return [[TSLaTeXPanelGridItem alloc] initWithIdentifier:button.identifier title:title pictureName:face.pictureName
		accessibilityLabel:[face.accessibilityLabel length] ? face.accessibilityLabel : title help:[self helpOf:button]
		changed:!user && [self.store isButtonContentChanged:button.identifier] userButton:user
		movable:placed && [self.store canMoveButton:button.identifier] shapeCount:[button.usableShapes count]
		listedShapeCount:[button.shapes count] enabled:face.enabled];
}

// The sizes of the cells as the panel makes them.
- (NSSize)cellSizeOfGroup:(NSString *)group
{
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *candidates = [NSMutableDictionary dictionary];
	NSMutableDictionary<NSString *, NSNumber *> *floors = [NSMutableDictionary dictionary];
	NSMutableDictionary<NSString *, NSValue *> *least = [NSMutableDictionary dictionary];
	NSMutableDictionary<NSString *, NSNumber *> *columns = [NSMutableDictionary dictionary];
	NSFont *font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
	for (NSString *one in catalog.groups) {
		least[one] = [NSValue valueWithSize:[catalog cellSizeOfGroup:one language:[self language]]];
		columns[one] = @([catalog columnsOfGroup:one]);
		if ([one isEqualToString:TSLaTeXPanelGroupCustomized] || ![[TSLaTeXPanelLayout groupsOfWords] containsObject:one])
			continue;
		// Each title shown, with the chevron's corner only when its own button has one; the buttons of the user's in
		// empty places are not among them (buttonsOfGroup:).
		NSMutableArray<NSNumber *> *widths = [NSMutableArray array];
		for (TSLaTeXPanelButton *button in [self.store buttonsOfGroup:one])
			[widths addObject:@([TSLaTeXPanelLayout candidateWidthOfTitle:[self titleOf:button] font:font hasVariant:[button.usableShapes count] >= 2])];
		candidates[one] = widths;
		floors[one] = @([TSLaTeXPanelLayout floorWidthOfGroup:one catalog:catalog]);
	}
	CGFloat widest = [TSLaTeXPanelLayout maximumGroupWidthOnScreen:[TSLaTeXPanelLayout referenceScreenWithKeptOrigin:
		NSMakePoint([self.defaults floatForKey:TSPanelOriginXKey], [self.defaults floatForKey:TSPanelOriginYKey])]];
	NSDictionary *sizes = [TSLaTeXPanelLayout cellSizesForCandidates:candidates floors:floors leastSizes:least columns:columns maximumGroupWidth:widest];
	return [sizes[group] sizeValue];
}

- (void)reloadGrid
{
	TSLaTeXPanelStore *store = self.store;
	NSString *group = self.group;
	TSLaTeXPanelCatalog *catalog = store.catalog;
	if (store == nil)
		return;
	NSMutableArray *places = [NSMutableArray array];
	BOOL custom = [self isCustomGroup];
	if (custom) {
		for (TSLaTeXPanelButton *button in [store buttonsOfGroup:group])
			[places addObject:[self itemOf:button]];
	} else
		for (NSNumber *tag in [catalog tagsOfGroup:group]) {
			NSInteger place = [tag integerValue];
			// A button TeXShop comes with, a button of the user's in an empty place, an empty place that can take one
			// (dashed, with a plus), or nothing (no cell, or an empty place that is occupied or cannot be changed).
			TSLaTeXPanelButton *button = place >= 0 ? [store buttonOfTag:place inGroup:group] ?: [store placedButtonOfTag:place inGroup:group] : nil;
			if (button != nil)
				[places addObject:[self itemOf:button]];
			else if (place >= 0 && [store canAddButtonAtTag:place inGroup:group])
				[places addObject:tag];
			else
				[places addObject:[NSNull null]];
		}
	self.grid.selectedIdentifier = self.buttonIdentifier;
	[self.grid showItems:places rows:[catalog rowsOfGroup:group] columns:[catalog columnsOfGroup:group] cellSize:[self cellSizeOfGroup:group]
			 emptyPlaces:custom && store.canAddCustomButton reorderable:custom && [store canChangeGroup:group]
			  fixedWidth:![[TSLaTeXPanelLayout groupsOfWords] containsObject:group] && !custom];
	CGFloat scroller = NSWidth([self.grid frame]) > NSWidth([self.gridScroll frame]) && NSWidth([self.gridScroll frame]) > 0
		? [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:[NSScroller preferredScrollerStyle]] : 0;
	self.gridHeight.constant = NSHeight([self.grid frame]) + 2 + scroller;
}

// The screen the sizes go by may have changed: only the sizes of the cells are made again. The selection, the place
// scrolled to and what is being typed (with the focus) stay as they are.
- (void)screensDidChange:(NSNotification *)notification
{
	if (![self isViewLoaded] || self.store == nil)
		return;
	if ([notification.name isEqualToString:NSWindowDidChangeScreenNotification]) {
		id window = notification.object;
		if (window == nil || window != self.view.window)
			return;
	}
	NSClipView *clip = self.gridScroll.contentView;
	NSPoint place = clip.bounds.origin;
	[self reloadGrid];
	[self.gridScroll layoutSubtreeIfNeeded];
	[clip scrollToPoint:[clip constrainBoundsRect:NSMakeRect(place.x, place.y, NSWidth(clip.bounds), NSHeight(clip.bounds))].origin];
	[self.gridScroll reflectScrolledClipView:clip];
}

// Shows the store: the groups, the buttons, the shapes and the fields, all but what is being typed.
- (void)reloadAll
{
	if (![self isViewLoaded])
		return;
	self.syncing++;
	TSLaTeXPanelStore *store = self.store;
	BOOL readOnly = store == nil || store.readOnly;
	for (NSUInteger row = 0; row < [self.groupChoosers count]; row++) {
		NSUInteger index = [self.groupsOfChoosers[row] indexOfObject:self.group];
		[self.groupChoosers[row] setSelectedSegment:index != NSNotFound ? (NSInteger)index : -1];
	}
	if (self.buttonIdentifier != nil && [self currentButton] == nil) {
		// The button is gone: the one at its place, or the group's first.
		self.buttonIdentifier = [store buttonsOfGroup:self.group].firstObject.identifier;
		self.shapeIdentifier = nil;
	}
	[self reloadGrid];
	TSLaTeXPanelButton *button = [self currentButton];
	TSLaTeXPanelShape *shape = [self currentShape];
	// The button chosen cannot be changed (read only, or its container is not of its kind).
	BOOL locked = readOnly || ![self canChange];
	self.shapeIdentifier = shape.identifier;
	[self.shapeTable reloadData];
	NSInteger row = shape != nil ? (NSInteger)[button.shapes indexOfObject:shape] : -1;
	[self.shapeTable selectRowIndexes:row >= 0 ? [NSIndexSet indexSetWithIndex:(NSUInteger)row] : [NSIndexSet indexSet] byExtendingSelection:NO];

	BOOL custom = [self isCustomGroup];
	BOOL user = button != nil && TSLaTeXPanelIsUserIdentifier(button.identifier);
	// The name: every custom button, and a button of the user's in an empty place (§3.1).
	BOOL named = custom || (button != nil && [store isPlacedButton:button.identifier group:NULL tag:NULL]);
	self.buttonBar.hidden = !custom;
	self.titleLabel.hidden = self.titleScroll.hidden = !named;
	[self loadField:TSLaTeXPanelPaneFieldTitle];
	[self loadField:TSLaTeXPanelPaneFieldCommand];
	[self.commandView setEditable:!locked && shape != nil];
	[self.titleView setEditable:!locked && button != nil && named];

	self.noteField.stringValue = store.state == TSLaTeXPanelStoredStateNewer
		? NSLocalizedString(@"These settings were changed by a newer version of TeXShop.", @"Settings › LaTeX Panel: the settings are read only")
		: store.state == TSLaTeXPanelStoredStateBroken ? NSLocalizedString(@"These settings cannot be read.", @"Settings › LaTeX Panel: the settings are read only") : @"";
	if (!readOnly && locked)
		self.noteField.stringValue = NSLocalizedString(@"These buttons cannot be read. To change them, choose Reset All to Defaults…", @"Settings › LaTeX Panel: the buttons of the group are stored in a form that cannot be read");
	self.noteField.hidden = !locked || store == nil;
	self.addShapeButton.enabled = !locked && button != nil;
	self.removeShapeButton.enabled = !locked && [button.shapes count] >= 2 && shape != nil;
	self.addButtonButton.enabled = !locked && store.canAddCustomButton;
	self.removeButtonButton.enabled = custom && button != nil && [store canDeleteButton:button.identifier];
	for (NSMenuItem *item in self.buttonBar.actionItems)
		item.enabled = !locked && store.canAddCustomButton && button != nil;
	self.buttonBar.actionsButton.enabled = !locked && store.canAddCustomButton && button != nil;
	self.shapeBar.actionsButton.enabled = !locked && shape != nil;
	self.insertButton.enabled = !locked && shape != nil;
	// A button of the user's has Delete Button in place of Reset Button to Default (§3.1).
	NSString *resetTitle = user ? NSLocalizedString(@"Delete Button", @"Settings › LaTeX Panel: deletes a custom button")
		: NSLocalizedString(@"Reset Button to Default", @"Settings › LaTeX Panel: resets the button chosen");
	if (![self.resetButtonButton.title isEqualToString:resetTitle])
		self.resetButtonButton.title = resetTitle;
	self.resetButtonButton.action = user ? @selector(removeButton:) : @selector(resetButton:);
	self.resetButtonButton.enabled = button != nil && (user ? [store canDeleteButton:button.identifier]
		: !locked && [store hasStoredEntryForButton:button.identifier]);
	self.exportButton.enabled = !readOnly;
	self.importButton.enabled = self.resetAllButton.enabled = store != nil;
	self.outlinesButton.state = [self.defaults boolForKey:TSOutlinesKey] ? NSControlStateValueOff : NSControlStateValueOn;
	[self.shapeTable setEnabled:store != nil];
	if ([self.searchField.stringValue length])
		[self reloadResults];
	self.syncing--;
}

- (NSTextView *)viewOfField:(TSLaTeXPanelPaneField)field
{
	return field == TSLaTeXPanelPaneFieldTitle ? self.titleView : self.commandView;
}

- (NSString *)textOfField:(TSLaTeXPanelPaneField)field
{
	return TSTextOfDisplay([[self viewOfField:field] textStorage]);
}

- (void)setText:(NSString *)text ofField:(TSLaTeXPanelPaneField)field
{
	NSTextView *view = [self viewOfField:field];
	NSAttributedString *shown = field == TSLaTeXPanelPaneFieldCommand ? TSDisplayOfText(text, TSCommandFont(), [view textColor])
		: [[NSAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize]],
			NSForegroundColorAttributeName: [NSColor textColor]}];
	if ([[view textStorage] isEqualToAttributedString:shown])
		return;
	NSRange selection = [view selectedRange];
	[[view textStorage] setAttributedString:shown];
	[view setSelectedRange:NSMakeRange(MIN(selection.location, [shown length]), 0)];
}

// A field shows the store, unless it is being typed in for what it shows.
- (void)loadField:(TSLaTeXPanelPaneField)field
{
	TSLaTeXPanelButton *button = [self currentButton];
	NSString *shape = field == TSLaTeXPanelPaneFieldCommand ? [self currentShape].identifier : nil;
	NSString *binding = button != nil ? [NSString stringWithFormat:@"%@|%@", button.identifier, shape ?: @""] : nil;
	NSString *old = field == TSLaTeXPanelPaneFieldTitle ? self.titleBinding : self.commandBinding;
	TSLaTeXPanelEditTarget *target = self.editTarget;
	BOOL edited = target != nil && target.field == field;
	if (edited)
		return;
	if (!(binding == old || [binding isEqualToString:old ?: @""]))
		[[[self viewOfField:field] undoManager] removeAllActions];
	if (field == TSLaTeXPanelPaneFieldTitle)
		self.titleBinding = binding;
	else
		self.commandBinding = binding;
	[self setText:(field == TSLaTeXPanelPaneFieldTitle ? button.explicitTitle : [button shapeWithIdentifier:shape ?: @""].command) ?: @"" ofField:field];
}

#pragma mark Saving what is typed

- (nullable TSLaTeXPanelPaneField *)fieldOfView:(NSTextView *)view field:(TSLaTeXPanelPaneField *)field
{
	*field = view == self.titleView ? TSLaTeXPanelPaneFieldTitle : TSLaTeXPanelPaneFieldCommand;
	return field;
}

- (BOOL)textView:(NSTextView *)textView shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)string
{
	if (self.syncing || ![self canChange])
		return self.syncing > 0;
	TSLaTeXPanelPaneField field;
	[self fieldOfView:textView field:&field];
	return [self beginEditingField:field];
}

// What a field is typed for, from its first change (typing, or its own Undo and Redo) until it is saved: the button,
// the shape, and the stored value then.
- (BOOL)beginEditingField:(TSLaTeXPanelPaneField)field
{
	TSLaTeXPanelEditTarget *target = self.editTarget;
	if (target != nil && target.field != field) {
		// Typing in the other field: the first is saved.
		[self commitPendingEdit];
		target = nil;
	}
	if (target == nil) {
		TSLaTeXPanelButton *button = [self currentButton];
		NSString *shape = field == TSLaTeXPanelPaneFieldCommand ? [self currentShape].identifier : nil;
		NSString *original = TSFieldValue(button, field, shape);
		if (button == nil || original == nil)
			return NO;
		target = [[TSLaTeXPanelEditTarget alloc] init];
		target.button = button.identifier;
		target.shape = shape;
		target.field = field;
		target.original = original;
		self.editTarget = target;
	}
	return YES;
}

- (void)textDidChange:(NSNotification *)notification
{
	[self fieldDidChange:[notification object]];
}

// Typed, or changed by the field's own Undo and Redo (which tell no delegate): saved after a pause.
- (void)fieldDidChange:(NSTextView *)view
{
	TSLaTeXPanelPaneField field;
	[self fieldOfView:view field:&field];
	if (self.syncing || ![self canChange] || ![self beginEditingField:field])
		return;
	[self.saveTimer invalidate];
	self.saveTimer = nil;
	// No save while text is being composed.
	if (![view hasMarkedText]) {
		// The timer holds the pane weakly: a pane let go meanwhile is not kept for it.
		__weak TSLaTeXPanelPaneController *weakSelf = self;
		self.saveTimer = [NSTimer scheduledTimerWithTimeInterval:TSSaveDelay repeats:NO block:^(NSTimer *timer) {
			[weakSelf saveTimerFired:timer];
		}];
	}
}

- (void)textDidEndEditing:(NSNotification *)notification
{
	if (self.syncing)
		return;
	[self commitPendingEdit];
}

- (void)saveTimerFired:(NSTimer *)timer
{
	[self saveAfterPause];
}

- (BOOL)hasSaveTimer
{
	return self.saveTimer != nil;
}

- (void)saveAfterPause
{
	[self.saveTimer invalidate];
	self.saveTimer = nil;
	TSLaTeXPanelEditTarget *target = self.editTarget;
	if (target == nil || [[self viewOfField:target.field] hasMarkedText])
		return;
	[self commitPendingEdit];
}

- (BOOL)fieldHasUnsavedInput:(NSTextView *)view
{
	TSLaTeXPanelEditTarget *target = self.editTarget;
	if (target == nil || [self viewOfField:target.field] != view)
		return NO;
	return [view hasMarkedText] || ![[self textOfField:target.field] isEqualToString:target.original];
}

// Drops what is typed (and composed) in the field of a target, showing the store.
- (void)discardEdit
{
	TSLaTeXPanelEditTarget *target = self.editTarget;
	if (target == nil)
		return;
	NSTextView *view = [self viewOfField:target.field];
	if ([view hasMarkedText]) {
		[[view inputContext] discardMarkedText];
		[view unmarkText];
	}
	self.editTarget = nil;
	[self.saveTimer invalidate];
	self.saveTimer = nil;
	[[view undoManager] removeAllActions];
}

- (void)commitPendingEdit
{
	TSLaTeXPanelEditTarget *target = self.editTarget;
	if (target == nil || self.committing || self.store == nil)
		return;
	self.committing = YES;
	NSTextView *view = [self viewOfField:target.field];
	if ([view hasMarkedText])
		[view unmarkText];
	[self.saveTimer invalidate];
	self.saveTimer = nil;
	// A change from outside is taken in first: it may drop what is typed.
	[self.store takeInStoredValue];
	if (self.editTarget != target) {
		self.committing = NO;
		return;
	}
	self.editTarget = nil;
	NSString *text = [self textOfField:target.field];
	BOOL typed = ![text isEqualToString:target.original];
	TSLaTeXPanelButton *button = [self.store canChangeButton:target.button] ? [self.store buttonWithIdentifier:target.button] : nil;
	NSString *now = TSFieldValue(button, target.field, target.shape);
	if (now == nil || ![now isEqualToString:target.original]) {
		// The button or shape is gone, or the field was changed elsewhere: what is typed is dropped.
		if (typed)
			NSBeep();
		[[view undoManager] removeAllActions];
		self.committing = NO;
		[self reloadAll];
		return;
	}
	if (!typed) {
		// As saved already: nothing is written, and the field keeps its own Undo and Redo.
		self.committing = NO;
		[self reloadAll];
		return;
	}
	TSLaTeXPanelPaneField field = target.field;
	NSString *shape = target.shape, *original = target.original;
	TSLaTeXPanelStoreWrite *write = [self recording:^TSLaTeXPanelStoreWrite *{
		return [self.store modifyButton:target.button using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
			if (![TSFieldValue(current, field, shape) isEqualToString:original])
				return nil;
			return field == TSLaTeXPanelPaneFieldTitle ? [current buttonWithExplicitTitle:[text length] ? text : nil]
				: [current buttonWithCommand:text ofShape:shape ?: @""];
		}];
	}];
	if (write != nil)
		[[view undoManager] removeAllActions];
	else
		NSBeep();
	self.committing = NO;
	[self reloadAll];
}

- (void)panelWillAct:(NSNotification *)notification
{
	[self commitPendingEdit];
}

#pragma mark Changes from the store

- (void)storeDidChange:(NSNotification *)notification
{
	TSLaTeXPanelChangeOrigin origin = [notification.userInfo[TSLaTeXPanelChangeOriginKey] integerValue];
	BOOL own = self.writing > 0 && (origin == TSLaTeXPanelChangeOriginSettings || origin == TSLaTeXPanelChangeOriginUndo
								  || origin == TSLaTeXPanelChangeOriginReplacement);
	if (!own) {
		// A change from elsewhere: what the pane did cannot be taken back any more.
		[self.undoRecords removeAllObjects];
		[self.redoRecords removeAllObjects];
		TSLaTeXPanelEditTarget *target = self.editTarget;
		if (self.store.readOnly || (target != nil && ![self.store canChangeButton:target.button]))
			[self discardEdit];
		else if (target != nil && !self.committing) {
			NSString *now = TSFieldValue([self.store buttonWithIdentifier:target.button], target.field, target.shape);
			if (now == nil || ![now isEqualToString:target.original]) {
				BOOL typed = [self fieldHasUnsavedInput:[self viewOfField:target.field]];
				[self discardEdit];
				if (typed)
					NSBeep();
			}
		}
	}
	if (!self.committing)
		[self reloadAll];
}

// A write of the pane, kept to be taken back.
- (nullable TSLaTeXPanelStoreWrite *)recording:(TSLaTeXPanelStoreWrite *_Nullable (^)(void))make
{
	self.writing++;
	TSLaTeXPanelStoreWrite *write = make();
	self.writing--;
	if (write != nil) {
		TSLaTeXPanelPaneRecord *record = [[TSLaTeXPanelPaneRecord alloc] init];
		record.value = write.previousValue;
		record.expected = write.writtenValue;
		[self.undoRecords addObject:record];
		[self.redoRecords removeAllObjects];
	}
	return write;
}

#pragma mark Undo

- (BOOL)canUndo
{
	return [self.undoRecords count] > 0;
}

- (BOOL)canRedo
{
	return [self.redoRecords count] > 0;
}

- (void)takeBack:(NSMutableArray<TSLaTeXPanelPaneRecord *> *)from to:(NSMutableArray<TSLaTeXPanelPaneRecord *> *)to
{
	[self commitPendingEdit];
	TSLaTeXPanelPaneRecord *record = from.lastObject;
	if (record == nil || self.store == nil) {
		NSBeep();
		return;
	}
	NSString *command = [self textOfField:TSLaTeXPanelPaneFieldCommand], *title = [self textOfField:TSLaTeXPanelPaneFieldTitle];
	self.writing++;
	TSLaTeXPanelStoreWrite *write = [self.store restoreValue:record.value expecting:record.expected];
	self.writing--;
	if (write == nil) {
		[self.undoRecords removeAllObjects];
		[self.redoRecords removeAllObjects];
		NSBeep();
		[self reloadAll];
		return;
	}
	[from removeLastObject];
	TSLaTeXPanelPaneRecord *back = [[TSLaTeXPanelPaneRecord alloc] init];
	back.value = record.expected;
	back.expected = write.writtenValue;
	[to addObject:back];
	[self reloadAll];
	// A field whose value changed starts again from it.
	if (![command isEqualToString:[self textOfField:TSLaTeXPanelPaneFieldCommand]])
		[[self.commandView undoManager] removeAllActions];
	if (![title isEqualToString:[self textOfField:TSLaTeXPanelPaneFieldTitle]])
		[[self.titleView undoManager] removeAllActions];
}

- (IBAction)undo:(id)sender
{
	[self takeBack:self.undoRecords to:self.redoRecords];
}

- (IBAction)redo:(id)sender
{
	[self takeBack:self.redoRecords to:self.undoRecords];
}

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
	if ([item action] == @selector(undo:))
		return self.canUndo;
	if ([item action] == @selector(redo:))
		return self.canRedo;
	return [self respondsToSelector:[item action]];
}

- (void)fieldView:(NSTextView *)view undo:(id)sender
{
	if ([self fieldHasUnsavedInput:view]) {
		// Typed and not saved: only the field's own Undo.
		if ([view hasMarkedText] || ![[view undoManager] canUndo])
			NSBeep();
		else {
			[[view undoManager] undo];
			[self fieldDidChange:view];
		}
		return;
	}
	if ([[view undoManager] canUndo]) {
		[[view undoManager] undo];
		[self fieldDidChange:view];
	} else
		[self undo:sender];
}

- (void)fieldView:(NSTextView *)view redo:(id)sender
{
	if ([self fieldHasUnsavedInput:view]) {
		// Typed and not saved: only the field's own Redo.
		if ([[view undoManager] canRedo]) {
			[[view undoManager] redo];
			[self fieldDidChange:view];
		} else
			NSBeep();
		return;
	}
	if ([[view undoManager] canRedo]) {
		[[view undoManager] redo];
		[self fieldDidChange:view];
	} else
		[self redo:sender];
}

#pragma mark Changes

- (void)focusCommand
{
	NSWindow *window = self.view.window;
	if (window != nil && [self.commandView isEditable])
		[window makeFirstResponder:self.commandView];
}

- (void)chooseShape:(NSString *)shapeIdentifier
{
	[self commitPendingEdit];
	NSString *button = self.buttonIdentifier;
	self.shapeIdentifier = shapeIdentifier;
	if (button == nil || ![self canChange])
		return;
	TSLaTeXPanelStoreWrite *write = [self recording:^TSLaTeXPanelStoreWrite *{
		return [self.store modifyButton:button using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
			return [[current shapeWithIdentifier:shapeIdentifier] isUsable] ? [current buttonWithChosenShapeIdentifier:shapeIdentifier] : nil;
		}];
	}];
	if (write == nil)
		[self reloadAll];
}

- (void)radioClicked:(NSButton *)sender
{
	NSInteger row = [self.shapeTable rowForView:sender];
	TSLaTeXPanelButton *button = [self currentButton];
	if (row >= 0 && row < (NSInteger)[button.shapes count])
		[self chooseShape:button.shapes[(NSUInteger)row].identifier];
}

- (void)changeShapes:(NSArray<TSLaTeXPanelShape *> *(^)(TSLaTeXPanelButton *current))change ofButton:(NSString *)identifier
{
	[self recording:^TSLaTeXPanelStoreWrite *{
		return [self.store modifyButton:identifier using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
			NSArray<TSLaTeXPanelShape *> *shapes = change(current);
			return shapes != nil ? [current buttonWithShapes:shapes] : nil;
		}];
	}];
}

- (IBAction)addShape:(id)sender
{
	[self commitPendingEdit];
	NSString *button = self.buttonIdentifier;
	if (button == nil || ![self canChange]) {
		NSBeep();
		return;
	}
	TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:@"" defaultCommand:nil pictureName:nil];
	[self changeShapes:^NSArray<TSLaTeXPanelShape *> *(TSLaTeXPanelButton *current) {
		return [current.shapes arrayByAddingObject:shape];
	} ofButton:button];
	if ([[self currentButton] shapeWithIdentifier:shape.identifier] != nil) {
		self.shapeIdentifier = shape.identifier;
		[self reloadAll];
		[self focusCommand];
	}
}

- (IBAction)removeShape:(id)sender
{
	// The shape chosen when Delete was chosen, whatever saving what is typed does to the list.
	NSString *button = self.buttonIdentifier, *shape = self.shapeIdentifier;
	[self commitPendingEdit];
	if (button == nil || shape == nil || [self recording:^TSLaTeXPanelStoreWrite *{ return [self.store removeShape:shape ofButton:button]; }] == nil) {
		NSBeep();
		return;
	}
	self.shapeIdentifier = nil;
	[self reloadAll];
}

- (IBAction)duplicateShape:(id)sender
{
	NSString *button = self.buttonIdentifier, *source = self.shapeIdentifier;
	[self commitPendingEdit];
	if (button == nil || source == nil || ![self canChange]) {
		NSBeep();
		return;
	}
	NSString *identifier = TSLaTeXPanelNewUserIdentifier();
	[self changeShapes:^NSArray<TSLaTeXPanelShape *> *(TSLaTeXPanelButton *current) {
		TSLaTeXPanelShape *shape = [current shapeWithIdentifier:source];
		if (shape == nil)
			return nil;
		NSMutableArray *shapes = [current.shapes mutableCopy];
		[shapes insertObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:identifier command:shape.command defaultCommand:nil pictureName:nil]
					 atIndex:[shapes indexOfObject:shape] + 1];
		return shapes;
	} ofButton:button];
	if ([[self currentButton] shapeWithIdentifier:identifier] != nil) {
		self.shapeIdentifier = identifier;
		[self reloadAll];
		[self focusCommand];
		return;
	}
	[self reloadAll];
}

- (void)moveShapeAtIndex:(NSUInteger)from toIndex:(NSUInteger)to
{
	// Saving what is typed comes first, and the shape moved is the one at `from` before it.
	NSString *button = self.buttonIdentifier;
	NSString *moved = from < [[self currentButton].shapes count] ? [self currentButton].shapes[from].identifier : nil;
	[self commitPendingEdit];
	if (button == nil || moved == nil || ![self canChange]) {
		NSBeep();
		return;
	}
	[self changeShapes:^NSArray<TSLaTeXPanelShape *> *(TSLaTeXPanelButton *current) {
		TSLaTeXPanelShape *shape = [current shapeWithIdentifier:moved];
		if (shape == nil || to >= [current.shapes count])
			return nil;
		NSMutableArray *shapes = [current.shapes mutableCopy];
		[shapes removeObject:shape];
		[shapes insertObject:shape atIndex:to];
		return shapes;
	} ofButton:button];
	[self reloadAll];
}

- (IBAction)moveShapeUp:(id)sender
{
	TSLaTeXPanelShape *shape = [self currentShape];
	NSUInteger index = shape != nil ? [[self currentButton].shapes indexOfObject:shape] : NSNotFound;
	if (index == NSNotFound || index == 0) {
		NSBeep();
		return;
	}
	[self moveShapeAtIndex:index toIndex:index - 1];
}

- (IBAction)moveShapeDown:(id)sender
{
	NSArray *shapes = [self currentButton].shapes;
	TSLaTeXPanelShape *shape = [self currentShape];
	NSUInteger index = shape != nil ? [shapes indexOfObject:shape] : NSNotFound;
	if (index == NSNotFound || index + 1 >= [shapes count]) {
		NSBeep();
		return;
	}
	[self moveShapeAtIndex:index toIndex:index + 1];
}

- (IBAction)addButton:(id)sender
{
	[self commitPendingEdit];
	if (!self.store.canAddCustomButton) {
		NSBeep();
		return;
	}
	TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:@"" defaultCommand:nil pictureName:nil];
	TSLaTeXPanelButton *button = [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:TSLaTeXPanelGroupCustomized
																 explicitTitle:nil shapes:@[shape] chosenShapeIdentifier:nil];
	TSLaTeXPanelStoreWrite *write = [self recording:^TSLaTeXPanelStoreWrite *{
		return [self.store setCustomButtons:[([self.store buttonsOfGroup:TSLaTeXPanelGroupCustomized] ?: @[]) arrayByAddingObject:button]];
	}];
	if (write == nil) {
		NSBeep();
		return;
	}
	[self setGroup:TSLaTeXPanelGroupCustomized buttonIdentifier:button.identifier];
	[self focusCommand];
}

- (IBAction)removeButton:(id)sender
{
	// The button chosen when Delete was chosen, whatever saving what is typed does (§3.1, by its ID).
	NSString *identifier = self.buttonIdentifier;
	[self commitPendingEdit];
	TSLaTeXPanelStore *store = self.store;
	TSLaTeXPanelReplacement *replacement = identifier != nil ? [store replacementDeletingButton:identifier] : nil;
	if (replacement == nil) {
		NSBeep();
		return;
	}
	NSArray<TSLaTeXPanelButton *> *before = [self shownButtonsOfGroup:self.group];
	NSUInteger index = [before indexOfObjectPassingTest:^BOOL(TSLaTeXPanelButton *one, NSUInteger i, BOOL *stop) {
		return TSLaTeXPanelIdentifiersMatch(one.identifier, identifier);
	}];
	// What the button does not show and goes with it is asked for first, and kept in the backups (§2.3).
	if (replacement.needsBackup) {
		__weak TSLaTeXPanelStore *weakStore = store;
		[self confirmReplacement:^TSLaTeXPanelReplacement *{ return [weakStore replacementDeletingButton:identifier]; } kind:TSReplacementKindDeleteButton];
		return;
	}
	if ([self recording:^TSLaTeXPanelStoreWrite *{ return [store deleteButton:identifier]; }] == nil) {
		NSBeep();
		return;
	}
	[self chooseAfterDeleting:index];
}

// After a button is deleted: the custom button that took its place in the list; in a page, the page's first button as
// when none is chosen.
- (void)chooseAfterDeleting:(NSUInteger)index
{
	NSArray<TSLaTeXPanelButton *> *after = [self.store buttonsOfGroup:TSLaTeXPanelGroupCustomized];
	if ([self isCustomGroup] && index != NSNotFound && [after count])
		self.buttonIdentifier = after[MIN(index, [after count] - 1)].identifier;
	else if ([self currentButton] == nil)
		self.buttonIdentifier = nil;
	self.shapeIdentifier = nil;
	[self saveChoice];
	[self reloadAll];
}

- (void)addButtonAtTag:(NSInteger)tag
{
	[self commitPendingEdit];
	NSString *group = self.group;
	__block TSLaTeXPanelButton *made = nil;
	if ([self isCustomGroup] || [self recording:^TSLaTeXPanelStoreWrite *{ return [self.store addButtonAtTag:tag inGroup:group button:&made]; }] == nil || made == nil) {
		NSBeep();
		return;
	}
	[self setGroup:group buttonIdentifier:made.identifier];
	[self focusCommand];
}

- (void)moveButton:(NSString *)identifier toTag:(NSInteger)tag
{
	[self commitPendingEdit];
	if ([self recording:^TSLaTeXPanelStoreWrite *{ return [self.store moveButton:identifier toTag:tag]; }] == nil) {
		NSBeep();
		[self reloadAll];
		return;
	}
	[self reloadAll];
}

- (IBAction)duplicateButton:(id)sender
{
	NSString *identifier = self.buttonIdentifier;
	[self commitPendingEdit];
	__block TSLaTeXPanelButton *copy = nil;
	if (identifier == nil || [self recording:^TSLaTeXPanelStoreWrite *{ return [self.store duplicateCustomButton:identifier copy:&copy]; }] == nil || copy == nil) {
		NSBeep();
		return;
	}
	[self setGroup:TSLaTeXPanelGroupCustomized buttonIdentifier:copy.identifier];
}

- (void)moveCustomButtonAtIndex:(NSUInteger)from toIndex:(NSUInteger)to
{
	NSArray<TSLaTeXPanelButton *> *shown = [self.store buttonsOfGroup:TSLaTeXPanelGroupCustomized];
	NSString *moved = from < [shown count] ? shown[from].identifier : nil;
	[self commitPendingEdit];
	shown = [self.store buttonsOfGroup:TSLaTeXPanelGroupCustomized];
	NSMutableArray *buttons = [shown mutableCopy];
	NSUInteger index = [shown indexOfObjectPassingTest:^BOOL(TSLaTeXPanelButton *one, NSUInteger i, BOOL *stop) {
		return TSLaTeXPanelIdentifiersMatch(one.identifier, moved);
	}];
	if (moved == nil || index == NSNotFound || to >= [shown count] || ![self canChange]) {
		NSBeep();
		return;
	}
	TSLaTeXPanelButton *button = buttons[index];
	[buttons removeObjectAtIndex:index];
	[buttons insertObject:button atIndex:to];
	[self recording:^TSLaTeXPanelStoreWrite *{ return [self.store setCustomButtons:buttons]; }];
	[self reloadAll];
}

- (IBAction)resetButton:(id)sender
{
	NSString *identifier = self.buttonIdentifier;
	[self commitPendingEdit];
	TSLaTeXPanelStore *store = self.store;
	TSLaTeXPanelReplacement *replacement = identifier != nil ? [store replacementResettingButton:identifier] : nil;
	if (identifier == nil || replacement == nil) {
		NSBeep();
		return;
	}
	// What the button does not show and the reset removes is asked for first, and kept in the backups (§3.1).
	if (replacement.lostUnknownItemCount > 0) {
		__weak TSLaTeXPanelStore *weakStore = store;
		[self confirmReplacement:^TSLaTeXPanelReplacement *{ return [weakStore replacementResettingButton:identifier]; } kind:TSReplacementKindResetButton];
		return;
	}
	if ([self recording:^TSLaTeXPanelStoreWrite *{ return [store resetButton:identifier]; }] == nil) {
		NSBeep();
		return;
	}
	self.shapeIdentifier = nil;
	[self reloadAll];
}

- (IBAction)toggleOutlines:(id)sender
{
	[self.defaults setBool:self.outlinesButton.state != NSControlStateValueOn forKey:TSOutlinesKey];
}

- (IBAction)showLaTeXPanel:(id)sender
{
	[self commitPendingEdit];
	[NSApp sendAction:NSSelectorFromString(@"showLaTeXPanelFromSettings:") to:nil from:self];
}

// An item of Insert: a token, a line break or a tab as itself, or a mark with a note, the insertion point left in the
// note as Insert of the key bindings leaves it.
- (void)insertMark:(NSMenuItem *)sender
{
	NSString *mark = [sender representedObject];
	if (![mark isKindOfClass:[NSString class]] || ![self.commandView isEditable])
		return;
	[self.view.window makeFirstResponder:self.commandView];
	[(TSLaTeXPanelFieldView *)self.commandView insertText:mark asMarks:YES];
	if ([mark hasSuffix:@"\u203A"] && self.commandView.selectedRange.location > 0)
		self.commandView.selectedRange = NSMakeRange(self.commandView.selectedRange.location - 1, 0);
}

- (NSView *)symbolList
{
	return self.symbolListProvider != nil ? self.symbolListProvider() : nil;
}

- (void)showSymbols:(id)sender
{
	if (self.symbolsPopover.shown) {
		[self.symbolsPopover close];
		return;
	}
	NSView *list = [self symbolList];
	if (list == nil)
		return;
	NSPopover *popover = [[NSPopover alloc] init];
	popover.behavior = NSPopoverBehaviorTransient;
	NSViewController *content = [[NSViewController alloc] initWithNibName:nil bundle:nil];
	list.frame = (NSRect){NSZeroPoint, list.fittingSize};
	content.view = list;
	content.preferredContentSize = list.frame.size;
	popover.contentViewController = content;
	self.symbolsPopover = popover;
	[popover showRelativeToRect:self.helpButton.bounds ofView:self.helpButton preferredEdge:NSRectEdgeMaxY];
}

#pragma mark Replacing, exporting

- (void)showProblem:(NSString *)message details:(NSString *)details
{
	NSAlert *alert = [[NSAlert alloc] init];
	alert.alertStyle = NSAlertStyleWarning;
	alert.messageText = message;
	alert.informativeText = details;
	self.alertPresenter(alert, ^(NSModalResponse response) {});
}

- (NSString *)backupFolderName
{
	NSString *path = self.store.backupFolder.path ?: @"";
	NSString *home = NSHomeDirectory();
	return [path hasPrefix:home] ? [@"~" stringByAppendingString:[path substringFromIndex:[home length]]] : path;
}

// Asks, then replaces the buttons (Import, Reset All, Reset Button that removes what the button does not show); made
// again and asked again when the buttons changed meanwhile.
- (void)confirmReplacement:(TSLaTeXPanelReplacement *_Nullable (^)(void))make kind:(TSReplacementKind)kind
{
	TSLaTeXPanelReplacement *replacement = make();
	if (replacement == nil) {
		if (kind == TSReplacementKindResetButton)
			NSBeep();
		return;
	}
	BOOL importing = kind == TSReplacementKindImport, deleting = kind == TSReplacementKindDeleteButton;
	NSAlert *alert = [[NSAlert alloc] init];
	switch (kind) {
		case TSReplacementKindImport:
			alert.messageText = NSLocalizedString(@"Replace the LaTeX Panel’s buttons with those of the file?", @"Settings › LaTeX Panel: Import");
			break;
		case TSReplacementKindResetAll:
			alert.messageText = NSLocalizedString(@"Reset all LaTeX Panel buttons to their defaults?", @"Settings › LaTeX Panel: Reset All");
			break;
		case TSReplacementKindResetButton:
			alert.messageText = NSLocalizedString(@"Reset this LaTeX Panel button to its default?", @"Settings › LaTeX Panel: Reset Button to Default that removes what the button does not show");
			break;
		case TSReplacementKindDeleteButton:
			alert.messageText = NSLocalizedString(@"Delete this LaTeX Panel button?", @"Settings › LaTeX Panel: Delete Button that removes what the button does not show");
			break;
	}
	NSMutableArray<NSString *> *lines = [NSMutableArray array];
	if (kind != TSReplacementKindResetButton && !deleting)
		[lines addObject:[NSString localizedStringWithFormat:NSLocalizedString(@"Buttons that change: %lu. Buttons that go: %lu.", @"Settings › LaTeX Panel: what Import or Reset All changes: the buttons whose items differ or come, and those whose items go"),
			(unsigned long)replacement.changedButtonCount, (unsigned long)replacement.lostChangeCount]];
	if (replacement.lostUnknownItemCount > 0)
		[lines addObject:[NSString localizedStringWithFormat:NSLocalizedString(@"Items the LaTeX Panel does not show that are removed: %lu.", @"Settings › LaTeX Panel: what Import, Reset All or Reset Button removes that the panel does not show, whatever made it"),
			(unsigned long)replacement.lostUnknownItemCount]];
	if (replacement.isRecovery)
		[lines addObject:NSLocalizedString(@"The present settings, which this version cannot change, are moved to the backups.", @"Settings › LaTeX Panel: leaving the read-only state")];
	if (replacement.needsBackup)
		[lines addObject:[NSString localizedStringWithFormat:NSLocalizedString(@"The present settings are saved in %@.", @"Settings › LaTeX Panel: the folder of the backups"), [self backupFolderName]]];
	alert.informativeText = [lines componentsJoinedByString:@"\n"];
	[alert addButtonWithTitle:importing ? NSLocalizedString(@"Replace", @"") : deleting ? NSLocalizedString(@"Delete", @"Delete the selected key bindings")
		: NSLocalizedString(@"Reset", @"Settings › LaTeX Panel: confirms Reset All")];
	[alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"")];
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	self.alertPresenter(alert, ^(NSModalResponse response) {
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane == nil || response != NSAlertFirstButtonReturn)
			return;
		[pane commitPendingEdit];
		NSArray<TSLaTeXPanelButton *> *before = [pane shownButtonsOfGroup:pane.group];
		NSString *deleted = replacement.buttonIdentifier;
		NSUInteger index = [before indexOfObjectPassingTest:^BOOL(TSLaTeXPanelButton *one, NSUInteger i, BOOL *stop) {
			return TSLaTeXPanelIdentifiersMatch(one.identifier, deleted);
		}];
		TSLaTeXPanelStoreWrite *write = nil;
		pane.writing++;
		TSLaTeXPanelCommitResult result = [pane.store commitReplacement:replacement backupURL:NULL write:&write];
		pane.writing--;
		switch (result) {
			case TSLaTeXPanelCommitResultCommitted:
				if (replacement.isRecovery || write == nil) {
					[pane.undoRecords removeAllObjects];
					[pane.redoRecords removeAllObjects];
				} else {
					TSLaTeXPanelPaneRecord *record = [[TSLaTeXPanelPaneRecord alloc] init];
					record.value = write.previousValue;
					record.expected = write.writtenValue;
					[pane.undoRecords addObject:record];
					[pane.redoRecords removeAllObjects];
				}
				if (deleting)
					[pane chooseAfterDeleting:index];
				else {
					pane.shapeIdentifier = nil;
					[pane reloadAll];
				}
				break;
			case TSLaTeXPanelCommitResultChanged:
				[pane confirmReplacement:make kind:kind];
				break;
			case TSLaTeXPanelCommitResultBackupFailed:
				[pane showProblem:NSLocalizedString(@"The present settings could not be saved in the backups.", @"Settings › LaTeX Panel: the backup failed")
						  details:NSLocalizedString(@"Nothing was changed.", @"Settings › LaTeX Panel: the backup failed")];
				break;
		}
	});
}

- (IBAction)resetAllButtons:(id)sender
{
	[self commitPendingEdit];
	if (self.store == nil)
		return;
	__weak TSLaTeXPanelStore *store = self.store;
	[self confirmReplacement:^TSLaTeXPanelReplacement *{ return [store replacementResettingAll]; } kind:TSReplacementKindResetAll];
}

- (void)importValue:(id)value
{
	__weak TSLaTeXPanelStore *store = self.store;
	TSLaTeXPanelFileKind kind = TSLaTeXPanelFileKindBroken;
	NSArray<NSString *> *problems = nil;
	if ([store replacementImporting:value kind:&kind problems:&problems] == nil) {
		if (kind == TSLaTeXPanelFileKindNewer)
			[self showProblem:NSLocalizedString(@"This file was exported by a newer version of TeXShop.", @"Settings › LaTeX Panel: Import")
					  details:NSLocalizedString(@"Nothing was changed.", @"")];
		else
			[self showProblem:NSLocalizedString(@"This file is not one of LaTeX Panel buttons that this version can read.", @"Settings › LaTeX Panel: Import")
					  details:[problems count] ? [problems componentsJoinedByString:@", "] : NSLocalizedString(@"Nothing was changed.", @"")];
		return;
	}
	[self confirmReplacement:^TSLaTeXPanelReplacement *{ return [store replacementImporting:value kind:NULL problems:NULL]; } kind:TSReplacementKindImport];
}

- (IBAction)importButtons:(id)sender
{
	[self commitPendingEdit];
	if (self.store == nil)
		return;
	NSOpenPanel *panel = [NSOpenPanel openPanel];
	panel.allowedContentTypes = @[UTTypePropertyList];
	panel.allowsMultipleSelection = NO;
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	self.openPanelPresenter(panel, ^(NSURL *url) {
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane == nil || url == nil)
			return;
		NSError *error = nil;
		NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&error];
		id value = data != nil ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
		if (data == nil) {
			[pane showProblem:NSLocalizedString(@"The file could not be read.", @"Settings › LaTeX Panel: Import") details:error.localizedDescription ?: @""];
			return;
		}
		[pane importValue:value ?: [NSNull null]];
	});
}

// What to do for the places that cannot be exported, each with the way that loses the fewest changes.
static NSString *TSRepairAdvice(NSArray<NSString *> *problems, NSArray<NSNumber *> *repairs)
{
	NSArray<NSString *> *formats = @[
		NSLocalizedString(@"Choose Reset Button to Default for: %@", @"Settings › LaTeX Panel: Export; the places a reset of their button puts right"),
		NSLocalizedString(@"Delete the shape: %@", @"Settings › LaTeX Panel: Export; the duplicate shapes that deleting the shape puts right"),
		NSLocalizedString(@"Delete the button: %@", @"Settings › LaTeX Panel: Export; the custom buttons that deleting puts right"),
		NSLocalizedString(@"Delete custom buttons until there are no more than 30, or choose Reset All to Defaults…: %@", @"Settings › LaTeX Panel: Export; more than 30 custom buttons"),
		NSLocalizedString(@"Choose Reset All to Defaults…: %@", @"Settings › LaTeX Panel: Export; the places only Reset All puts right"),
	];
	// A place that only Reset All puts right: Reset All, for every place, and nothing else.
	BOOL all = [repairs count] < [problems count] || [repairs containsObject:@(TSLaTeXPanelRepairResetAll)];
	NSMutableArray<NSString *> *lines = [NSMutableArray array];
	for (NSInteger repair = TSLaTeXPanelRepairResetButton; repair <= TSLaTeXPanelRepairResetAll; repair++) {
		NSMutableArray<NSString *> *places = [NSMutableArray array];
		for (NSUInteger i = 0; i < [problems count]; i++)
			if ((all ? TSLaTeXPanelRepairResetAll : [repairs[i] integerValue]) == repair)
				[places addObject:problems[i]];
		if ([places count])
			[lines addObject:[NSString localizedStringWithFormat:formats[(NSUInteger)repair], [places componentsJoinedByString:@", "]]];
	}
	return [lines componentsJoinedByString:@"\n"];
}

- (IBAction)exportButtons:(id)sender
{
	[self commitPendingEdit];
	NSArray<NSString *> *problems = nil;
	NSArray<NSNumber *> *repairs = nil;
	NSData *data = [self.store exportedDataWithProblems:&problems repairs:&repairs];
	if (data == nil) {
		if (self.store != nil)
			[self showProblem:NSLocalizedString(@"These buttons cannot be exported.", @"Settings › LaTeX Panel: Export")
					  details:TSRepairAdvice(problems ?: @[], repairs ?: @[])];
		return;
	}
	NSSavePanel *panel = [NSSavePanel savePanel];
	panel.allowedContentTypes = @[UTTypePropertyList];
	NSString *fileName = NSLocalizedString(@"LaTeX Panel Buttons", @"Settings › LaTeX Panel: the name of an exported file");
	panel.nameFieldStringValue = [fileName stringByAppendingPathExtension:@"plist"] ?: fileName;
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	self.savePanelPresenter(panel, ^(NSURL *url) {
		NSError *error = nil;
		if (url != nil && ![data writeToURL:url options:NSDataWritingAtomic error:&error])
			[weakSelf showProblem:NSLocalizedString(@"The file could not be saved.", @"Settings › LaTeX Panel: Export") details:error.localizedDescription ?: @""];
	});
}

#pragma mark Search

- (void)searchChanged:(NSSearchField *)sender
{
	if ([(NSTextView *)sender.currentEditor hasMarkedText])
		return;
	[self setSearchText:sender.stringValue];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
	if (notification.object == self.searchField)
		[self searchChanged:self.searchField];
}

- (void)setSearchText:(NSString *)text
{
	[self commitPendingEdit];
	if (![self.searchField.stringValue isEqualToString:text])
		self.searchField.stringValue = text;
	BOOL searching = [[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;
	self.gridScroll.hidden = searching;
	self.resultScroll.hidden = !searching;
	[self reloadResults];
}

// What the search of the pane looks at in a button (§3.1): its title and the name the user gave it; for each usable
// shape, the title the button shows with it (the short title) and its name in the language of the pane (the detailed
// title: of a shape TeXShop comes with as it came, the catalog's, else from its present command), and the short title
// of a shape as it came that shows a picture; what each shape inserts, what any shape it came with inserts (a shape
// removed too), and the commands of the same meaning those are found by (Aliases, found here only).
- (NSArray<NSString *> *)searchTextsOf:(TSLaTeXPanelButton *)button
{
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	NSString *language = [self language];
	NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithObject:[self titleOf:button]];
	if (button.explicitTitle != nil)
		[texts addObject:button.explicitTitle];
	for (TSLaTeXPanelShape *shape in button.shapes) {
		[texts addObject:shape.command];
		if ([shape isUsable]) {
			NSString *shortTitle = [catalog faceOfButton:[[button buttonWithExplicitTitle:nil] buttonWithChosenShapeIdentifier:shape.identifier] language:language].title;
			if ([shortTitle length])
				[texts addObject:shortTitle];
			[texts addObject:[catalog nameOfShape:shape language:language]];
		}
		// A shape as it came keeps its short title also where its button shows its picture.
		NSString *defaultCommand = shape.defaultCommand;
		NSString *titleBase = defaultCommand != nil && [shape.command isEqualToString:defaultCommand] ? [catalog titleBaseOfShapeIdentifier:shape.identifier] : nil;
		if ([titleBase length])
			[texts addObject:titleBase];
	}
	for (TSLaTeXPanelShape *shape in [catalog defaultButtonWithIdentifier:button.identifier].shapes) {
		NSString *defaultCommand = shape.defaultCommand;
		if (defaultCommand != nil)
			[texts addObject:defaultCommand];
		[texts addObjectsFromArray:[catalog aliasesOfShapeIdentifier:shape.identifier] ?: @[]];
	}
	return texts;
}

// Every button with the text in what the search looks at (searchTextsOf:): the buttons of the pages, those of the
// user's in their empty places (with the group of their page), and the custom buttons shown.
- (void)reloadResults
{
	NSString *query = [self.searchField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
	if ([query length] && self.store != nil)
		for (NSString *group in self.store.catalog.groups)
			for (TSLaTeXPanelButton *button in [self shownButtonsOfGroup:group]) {
				NSArray<NSString *> *texts = [self searchTextsOf:button];
				for (NSString *text in texts)
					if ([text rangeOfString:query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch].location != NSNotFound) {
						// The row shows the picture of the button or else its title, and its command apart.
						TSLaTeXPanelFace *face = [self faceOf:button];
						NSString *picture = face.pictureName;
						NSString *command = button.displayedShape.command;
						NSMutableDictionary *result = [@{@"Group": group, @"Button": button.identifier,
							@"GroupName": [self.store.catalog titleOfGroup:group language:[self language]] ?: @"",
							@"Title": [self titleOf:button], @"Spoken": [face.accessibilityLabel length] ? face.accessibilityLabel : [self titleOf:button],
							@"Command": command != nil ? TSFirstLineOfCommand(command) : @""} mutableCopy];
						if ([picture length] && [NSImage imageNamed:picture] != nil)
							result[@"Picture"] = picture;
						[results addObject:result];
						break;
					}
			}
	self.results = results;
	[self.resultTable reloadData];
}

- (void)chooseResult:(id)sender
{
	NSInteger row = [self.resultTable clickedRow] >= 0 ? [self.resultTable clickedRow] : [self.resultTable selectedRow];
	if (row < 0 || row >= (NSInteger)[self.results count])
		return;
	NSDictionary *result = self.results[(NSUInteger)row];
	[self showGroup:result[@"Group"] button:result[@"Button"]];
}

#pragma mark The lists

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
	if (tableView == self.resultTable)
		return (NSInteger)[self.results count];
	return (NSInteger)[[self currentButton].shapes count];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
	if (tableView == self.resultTable) {
		NSDictionary *result = self.results[(NSUInteger)row];
		NSString *(^text)(NSString *) = ^NSString *(NSString *key) {
			return [result[key] isKindOfClass:[NSString class]] ? result[key] : @"";
		};
		TSLaTeXPanelResultRow *cell = [[TSLaTeXPanelResultRow alloc] init];
		cell.groupName = [NSTextField labelWithString:text(@"GroupName")];
		cell.groupName.textColor = [NSColor secondaryLabelColor];
		cell.picture = [[NSImageView alloc] init];
		cell.picture.imageScaling = NSImageScaleProportionallyDown;
		NSString *pictureName = text(@"Picture");
		// The image of the asset catalog follows the appearance of the table, light or dark.
		cell.picture.image = [pictureName length] ? [NSImage imageNamed:pictureName] : nil;
		cell.picture.hidden = cell.picture.image == nil;
		cell.picture.accessibilityLabel = text(@"Spoken");
		cell.title = [NSTextField labelWithString:cell.picture.hidden ? text(@"Title") : @""];
		cell.title.hidden = !cell.picture.hidden;
		cell.title.lineBreakMode = NSLineBreakByTruncatingTail;
		[cell.title setContentCompressionResistancePriority:250 forOrientation:NSLayoutConstraintOrientationHorizontal];
		[cell.title setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
		// The command as the field shows it: its marks as tokens (§3.6).
		cell.command = [NSTextField labelWithAttributedString:TSDisplayOfText(text(@"Command"), TSCommandFont(), [NSColor labelColor])];
		cell.command.font = TSCommandFont();
		cell.command.lineBreakMode = NSLineBreakByTruncatingTail;
		[cell.command setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
		cell.textField = cell.command;
		for (NSView *view in @[cell.groupName, cell.picture, cell.title, cell.command]) {
			view.translatesAutoresizingMaskIntoConstraints = NO;
			[cell addSubview:view];
		}
		[cell.groupName setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
		[NSLayoutConstraint activateConstraints:@[
			[cell.groupName.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
			[cell.groupName.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			[cell.picture.leadingAnchor constraintEqualToAnchor:cell.groupName.trailingAnchor constant:8],
			[cell.picture.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			[cell.picture.widthAnchor constraintEqualToConstant:cell.picture.hidden ? 0 : 26],
			[cell.picture.heightAnchor constraintEqualToConstant:26],
			[cell.title.leadingAnchor constraintEqualToAnchor:cell.picture.trailingAnchor],
			[cell.title.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			[cell.title.widthAnchor constraintLessThanOrEqualToConstant:cell.title.hidden ? 0 : 160],
			[cell.command.leadingAnchor constraintEqualToAnchor:cell.title.trailingAnchor constant:8],
			[cell.command.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4],
			[cell.command.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
		return cell;
	}
	TSLaTeXPanelButton *button = [self currentButton];
	TSLaTeXPanelShape *shape = button.shapes[(NSUInteger)row];
	TSLaTeXPanelShapeRow *cell = [[TSLaTeXPanelShapeRow alloc] init];
	cell.radio = [NSButton radioButtonWithTitle:@"" target:self action:@selector(radioClicked:)];
	cell.radio.translatesAutoresizingMaskIntoConstraints = NO;
	cell.radio.state = [shape.identifier isEqualToString:button.displayedShape.identifier ?: @""] ? NSControlStateValueOn : NSControlStateValueOff;
	cell.radio.enabled = [shape isUsable] && [self canChange];
	NSString *first = TSFirstLineOfCommand(shape.command);
	// Named as the panel's menus name the shape: a command of marks only by its marks, a blank one by the word for
	// blank, and a name two shapes share with the place of the shape.
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	NSString *name = [shape isUsable] ? [catalog nameOfShape:shape inButton:button language:[self language]]
		: NSLocalizedString(@"Draft", @"Settings › LaTeX Panel: a shape that inserts nothing, as VoiceOver reads it");
	// The default shape of the button (the catalog's Default) is marked in its row wherever the row is, whatever is
	// chosen, edited or a draft, and VoiceOver reads it with the name.
	BOOL isDefault = button.defaultShapeIdentifier != nil && TSLaTeXPanelIdentifiersMatch(shape.identifier, button.defaultShapeIdentifier);
	cell.radio.accessibilityLabel = isDefault ? [NSString stringWithFormat:NSLocalizedString(@"%@, default", @"Settings › LaTeX Panel: a shape that is the default shape of its button, as VoiceOver reads it"), name] : name;
	// What the shape is for (§3.4): below the command, in the tooltip after the name, and VoiceOver's help.
	NSString *usage = [shape isUsable] ? [catalog usageOfShape:shape language:[self language]] : nil;
	cell.radio.accessibilityHelp = usage;
	cell.toolTip = usage != nil ? [NSString stringWithFormat:@"%@\n%@", cell.radio.accessibilityLabel, usage] : cell.radio.accessibilityLabel;
	cell.picture = [[NSImageView alloc] init];
	cell.picture.translatesAutoresizingMaskIntoConstraints = NO;
	cell.picture.imageScaling = NSImageScaleProportionallyDown;
	NSString *pictureName = shape.shownPictureName;
	cell.picture.image = pictureName != nil ? [NSImage imageNamed:pictureName] : nil;
	// With no picture the place of the picture takes no width and is not there for VoiceOver; a usable shape shows its
	// name there instead (the name of the shape, §3.4), as its radio button and the panel's menus name it.
	cell.picture.hidden = cell.picture.image == nil;
	NSString *title = cell.picture.hidden && [shape isUsable] ? name : @"";
	cell.title = [NSTextField labelWithString:title];
	cell.title.translatesAutoresizingMaskIntoConstraints = NO;
	cell.title.hidden = [title length] == 0;
	cell.title.lineBreakMode = NSLineBreakByTruncatingTail;
	[cell.title setContentCompressionResistancePriority:250 forOrientation:NSLayoutConstraintOrientationHorizontal];
	[cell.title setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
	cell.label = [NSTextField labelWithString:[shape isUsable] ? first : NSLocalizedString(@"(Empty)", @"LaTeX Panel: the title of a button that inserts nothing")];
	cell.label.translatesAutoresizingMaskIntoConstraints = NO;
	cell.label.font = [shape isUsable] ? TSCommandFont() : [NSFont systemFontOfSize:[NSFont systemFontSize]];
	cell.label.textColor = [shape isUsable] ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
	cell.label.lineBreakMode = NSLineBreakByTruncatingTail;
	[cell.label setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
	cell.textField = cell.label;
	cell.usage = [NSTextField wrappingLabelWithString:usage ?: @""];
	cell.usage.translatesAutoresizingMaskIntoConstraints = NO;
	cell.usage.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
	cell.usage.textColor = [NSColor secondaryLabelColor];
	cell.usage.maximumNumberOfLines = 2;
	cell.usage.lineBreakMode = NSLineBreakByTruncatingTail;
	cell.usage.hidden = usage == nil;
	[cell.usage setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
	cell.defaultMark = [NSTextField labelWithString:isDefault ? NSLocalizedString(@"Default", @"Settings › LaTeX Panel: marks the shape a button inserts when none is chosen, in the list of its shapes") : @""];
	cell.defaultMark.translatesAutoresizingMaskIntoConstraints = NO;
	cell.defaultMark.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
	cell.defaultMark.textColor = [NSColor secondaryLabelColor];
	cell.defaultMark.hidden = !isDefault;
	// Read in the name of the radio button already.
	cell.defaultMark.accessibilityElement = NO;
	[cell.defaultMark setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
	[cell.defaultMark setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
	for (NSView *view in @[cell.radio, cell.picture, cell.title, cell.label, cell.defaultMark])
		[cell addSubview:view];
	if (usage != nil)
		[cell addSubview:cell.usage];
	[NSLayoutConstraint activateConstraints:@[
		[cell.radio.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6],
		[cell.radio.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		[cell.picture.leadingAnchor constraintEqualToAnchor:cell.radio.trailingAnchor constant:4],
		[cell.picture.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		[cell.picture.widthAnchor constraintEqualToConstant:cell.picture.image != nil ? 26 : 0],
		[cell.picture.heightAnchor constraintEqualToConstant:26],
		[cell.title.leadingAnchor constraintEqualToAnchor:cell.picture.trailingAnchor constant:cell.title.hidden ? 0 : 6],
		[cell.title.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		[cell.title.widthAnchor constraintLessThanOrEqualToConstant:cell.title.hidden ? 0 : 160],
		[cell.label.leadingAnchor constraintEqualToAnchor:cell.title.trailingAnchor constant:6],
		[cell.defaultMark.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-6]]];
	if (usage != nil || isDefault)
		// The command on the whole width, and what the shape is for below it with the mark of the default shape after
		// it: the command keeps the room it needs.
		[NSLayoutConstraint activateConstraints:@[
			[cell.label.topAnchor constraintEqualToAnchor:cell.topAnchor constant:5],
			[cell.label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-6],
			[cell.defaultMark.topAnchor constraintEqualToAnchor:cell.label.bottomAnchor constant:1]]];
	if (usage != nil)
		[NSLayoutConstraint activateConstraints:@[
			[cell.usage.topAnchor constraintEqualToAnchor:cell.label.bottomAnchor constant:1],
			[cell.usage.leadingAnchor constraintEqualToAnchor:cell.label.leadingAnchor],
			[cell.usage.trailingAnchor constraintLessThanOrEqualToAnchor:(isDefault ? cell.defaultMark.leadingAnchor : cell.trailingAnchor) constant:-6]]];
	else if (!isDefault)
		[NSLayoutConstraint activateConstraints:@[
			[cell.label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			[cell.label.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-6]]];
	return cell;
}

// A row of a shape with what it is for, or of the default shape, is two lines and a bit taller.
- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row
{
	if (tableView != self.shapeTable)
		return tableView.rowHeight;
	NSArray<TSLaTeXPanelShape *> *shapes = [self currentButton].shapes;
	TSLaTeXPanelShape *shape = row >= 0 && row < (NSInteger)[shapes count] ? shapes[(NSUInteger)row] : nil;
	TSLaTeXPanelButton *button = [self currentButton];
	BOOL isDefault = shape != nil && button.defaultShapeIdentifier != nil && TSLaTeXPanelIdentifiersMatch(shape.identifier, button.defaultShapeIdentifier);
	return isDefault || ([shape isUsable] && [self.store.catalog usageOfShape:shape language:[self language]] != nil) ? 48 : tableView.rowHeight;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
	if (self.syncing || notification.object != self.shapeTable)
		return;
	NSInteger row = [self.shapeTable selectedRow];
	NSArray *shapes = [self currentButton].shapes;
	if (row >= 0 && row < (NSInteger)[shapes count])
		[self selectShape:((TSLaTeXPanelShape *)shapes[(NSUInteger)row]).identifier];
}

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row
{
	if (tableView != self.shapeTable || ![self canChange])
		return nil;
	NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
	[item setString:[@(row) stringValue] forType:TSShapeRowType];
	return item;
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
	   proposedDropOperation:(NSTableViewDropOperation)operation
{
	if (tableView != self.shapeTable || [info draggingSource] != tableView)
		return NSDragOperationNone;
	[tableView setDropRow:row dropOperation:NSTableViewDropAbove];
	return NSDragOperationMove;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation
{
	NSString *from = [[info draggingPasteboard] stringForType:TSShapeRowType];
	if (from == nil)
		return NO;
	NSInteger source = [from integerValue];
	NSInteger target = row > source ? row - 1 : row;
	if (source < 0 || target < 0 || source == target)
		return NO;
	[self moveShapeAtIndex:(NSUInteger)source toIndex:(NSUInteger)target];
	return YES;
}

#pragma mark The grid

- (void)grid:(TSLaTeXPanelButtonGrid *)grid didChooseButton:(NSString *)identifier
{
	[self selectButton:identifier];
}

- (void)gridDidAskToAddButton:(TSLaTeXPanelButtonGrid *)grid
{
	[self addButton:grid];
}

- (void)grid:(TSLaTeXPanelButtonGrid *)grid moveButtonAtIndex:(NSUInteger)from toIndex:(NSUInteger)to
{
	[self moveCustomButtonAtIndex:from toIndex:to];
}

- (void)grid:(TSLaTeXPanelButtonGrid *)grid addButtonAtTag:(NSInteger)tag
{
	[self addButtonAtTag:tag];
}

- (void)grid:(TSLaTeXPanelButtonGrid *)grid moveButton:(NSString *)identifier toTag:(NSInteger)tag
{
	[self moveButton:identifier toTag:tag];
}

- (NSArray<NSAccessibilityCustomAction *> *)grid:(TSLaTeXPanelButtonGrid *)grid accessibilityActionsOfButton:(NSString *)identifier
{
	return [self accessibilityActionsOfButton:identifier];
}

// VoiceOver's ways to what the pointer does to a button (§4.7): Reset Button to Default when it can be used, Delete
// Button for a button that can be deleted, and a move to each empty place of its page it can go to (the drag). Made
// from the store as it is; each finds its button again by its ID when used.
- (NSArray<NSAccessibilityCustomAction *> *)accessibilityActionsOfButton:(NSString *)identifier
{
	TSLaTeXPanelStore *store = self.store;
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:identifier];
	if (button == nil || store.readOnly)
		return @[];
	NSMutableArray<NSAccessibilityCustomAction *> *actions = [NSMutableArray array];
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	BOOL (^choose)(void) = ^BOOL{
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane == nil || [pane.store buttonWithIdentifier:identifier] == nil)
			return NO;
		NSString *group = [pane.store buttonWithIdentifier:identifier].group;
		if (![group isEqualToString:pane.group] || !TSLaTeXPanelIdentifiersMatch(pane.buttonIdentifier, identifier))
			[pane showGroup:group button:identifier];
		return TSLaTeXPanelIdentifiersMatch(pane.buttonIdentifier, identifier);
	};
	if (!TSLaTeXPanelIsUserIdentifier(identifier) && [store canChangeButton:identifier] && [store hasStoredEntryForButton:identifier])
		[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:NSLocalizedString(@"Reset Button to Default", @"Settings › LaTeX Panel: resets the button chosen") handler:^BOOL{
			if (!choose())
				return NO;
			[weakSelf resetButton:nil];
			return YES;
		}]];
	if ([store canDeleteButton:identifier])
		[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:NSLocalizedString(@"Delete Button", @"Settings › LaTeX Panel: deletes a custom button") handler:^BOOL{
			if (!choose())
				return NO;
			[weakSelf removeButton:nil];
			return YES;
		}]];
	NSString *group = nil;
	if ([store isPlacedButton:identifier group:&group tag:NULL] && group != nil && [store canMoveButton:identifier]) {
		NSArray<NSNumber *> *tags = [store.catalog tagsOfGroup:group];
		NSInteger columns = MAX([store.catalog columnsOfGroup:group], 1);
		[tags enumerateObjectsUsingBlock:^(NSNumber *tag, NSUInteger place, BOOL *stop) {
			NSInteger to = [tag integerValue];
			if (to < 0 || ![store canMoveButton:identifier toTag:to])
				return;
			NSString *name = [NSString localizedStringWithFormat:NSLocalizedString(@"Move to Row %ld, Column %ld", @"Settings › LaTeX Panel: moves a button of the user's to an empty place of its page, as VoiceOver offers it"),
				(long)(place / (NSUInteger)columns) + 1, (long)(place % (NSUInteger)columns) + 1];
			[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:name handler:^BOOL{
				TSLaTeXPanelPaneController *pane = weakSelf;
				if (pane == nil || ![pane.store canMoveButton:identifier toTag:to])
					return NO;
				[pane moveButton:identifier toTag:to];
				return YES;
			}]];
		}];
	}
	return actions;
}

@end
