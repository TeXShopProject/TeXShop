// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelPaneController.h"
#import "TSLaTeXPanelButtonGrid.h"
#import "TSLaTeXPanelIconPicker.h"
#import "TSLaTeXPanelLayout.h"
#import "TSKeyBindingsController.h"
#import "TSPlaceholderToken.h"
#import "TSSettingsStateStore.h"
#import "TSSettingsCategory.h"
#import "TSTestDocumentView.h"
#import "TSHelpAnchor.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const TSPanelOriginXKey = @"PanelOriginX", *const TSPanelOriginYKey = @"PanelOriginY";
static NSString *const TSStateGroupKey = @"Group", *const TSStateButtonsKey = @"Buttons";
static NSPasteboardType const TSShapeRowType = @"org.texshop.latexpanel-shape-row";
// The size the pane is laid out in: what Settings leaves beside the list of categories in its first size (1040×780).
// The buttons are drawn as large as the grid allows, up to TSGridMagnification times their size on the panel. A wider
// pane widens the grid and the editor in the same proportion (layoutPaneParts), and a taller one shares the height
// added between the grid and the test document.
// The card of the two switches is at the top, and the rest below it by TSTop.
static const CGFloat TSPaneWidth = 1000, TSPaneHeight = 822, TSLeastPaneWidth = 860, TSGridWidth = 620;
static const CGFloat TSSwitchCardTop = 16, TSSwitchRowHeight = 38, TSTop = 92;
static const CGFloat TSGridLeft = 20, TSGridEditorGap = 24, TSEditorRight = 20;
static const CGFloat TSGridMagnification = 3, TSGridHeight = 370, TSLeastGridHeight = 200;
static const CGFloat TSTestDocumentHeight = 192, TSLeastTestDocumentHeight = 150;
static NSString *const TSFrontColumn = @"front", *const TSDisplayColumn = @"display", *const TSContentColumn = @"content";

/// The view of the pane and of its parts, laid out from the top left.
@interface TSLaTeXPanelPaneView : NSView
/// Run after its size changed and its subviews were resized, for a part laid out by its width.
@property (copy, nullable) void (^afterResize)(void);
/// Run when it is put in a window, for the pane to follow the height of Settings.
@property (copy, nullable) void (^afterMove)(void);
@end

@implementation TSLaTeXPanelPaneView
- (BOOL)isFlipped
{
	return YES;
}

// The pane takes the height of a taller Settings window (TSLaTeXPanelPaneController fitHeightToWindow).
- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	if (self.afterMove != nil)
		self.afterMove();
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize
{
	[super resizeSubviewsWithOldSize:oldSize];
	if (self.afterResize != nil && !NSEqualSizes(oldSize, self.frame.size))
		self.afterResize();
}
@end

/// The list of shapes: Delete removes the shape chosen.
@interface TSLaTeXPanelShapeTable : NSTableView
@property (weak) TSLaTeXPanelPaneController *pane;
@end

@implementation TSLaTeXPanelShapeTable
- (void)keyDown:(NSEvent *)event
{
	NSString *key = [event charactersIgnoringModifiers];
	if ([key length] == 1 && ([key characterAtIndex:0] == NSDeleteCharacter || [key characterAtIndex:0] == NSDeleteFunctionKey)) {
		[self.pane removeShape:self];
		return;
	}
	[super keyDown:event];
}
@end

// The defaults key of Show LaTeX Panel Button Outlines, stored the other way round (NO shows them).
static NSString *const TSOutlinesKey = @"LPanelOutlines";
// The defaults key of Keep the LaTeX Panel and the Matrix Panel on top (globals PanelsFloatKey).
static NSString *const TSPanelsFloatKey = @"PanelsFloat";

@interface TSLaTeXPanelPaneController () <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
	TSLaTeXPanelButtonGridDelegate, NSSearchFieldDelegate, NSMenuDelegate>
@property (strong) NSPopUpButton *pageButton;
@property (readwrite, nullable) TSLaTeXPanelStore *store;
@property (strong) NSUserDefaults *defaults;
@property (strong) TSSettingsStateStore *stateStore;
@property (readwrite, copy, nonatomic) NSString *group;
@property (readwrite, copy, nullable, nonatomic) NSString *buttonIdentifier;
@property (readwrite, copy, nullable) NSString *shapeIdentifier;
// The pane is writing: the store's notices of it are not changes from elsewhere.
@property NSInteger writing;
// An undoable change to the user's page is being made; the page as the last one left it, and what can still undo it.
@property NSInteger changingPage;
@property (copy, nullable) NSDictionary *pageContents;
@property (weak, nullable) NSUndoManager *pageUndoManager;
// The targets of the undo of loading and clearing, and of the titles given to each page loaded (by its number): what can
// no longer be undone goes without the rest.
@property (strong) NSObject *replacementTarget;
@property (strong) NSMutableDictionary<NSNumber *, NSObject *> *titleTargets;
@property NSInteger pageNumber, lastPageNumber;
// The list of shapes is being shown again: its selection changing is not a choice.
@property NSInteger syncing;

@property (readwrite) TSLaTeXPanelButtonGrid *grid;
@property (readwrite) NSTableView *shapeTable;
@property (readwrite) NSTextField *commandField, *titleField, *usageField;
@property (readwrite) NSButton *titleRadio, *iconRadio, *iconButton, *bottomButton, *testButton, *panelButton, *helpButton;
// Show LaTeX Panel Button Outlines: LPanelOutlines the other way round (NO shows them), a setting of its own, apart from the
// buttons (not restored with them) and usable while they are read only.
@property (readwrite) NSSwitch *outlinesButton;
@property (readwrite, nullable) NSSwitch *floatingSwitch;
@property (readwrite) NSSegmentedControl *addRemoveControl;
@property (readwrite) NSPopUpButton *insertButton;
@property (readwrite) NSSearchField *searchField;
@property (readwrite) NSTextField *emptyLabel;
@property (readwrite) NSView *editorView;
@property (readwrite) TSTestDocumentView *testDocument;
@property (readwrite, nonatomic) TSLaTeXPanelIconPicker *iconPicker;
@property (readwrite) NSArray<NSSegmentedControl *> *groupChoosers;
@property (readwrite) NSArray<NSArray<NSString *> *> *groupsOfChoosers;
@property (strong) NSScrollView *gridScroll;
@property (strong) NSView *testDocumentBox;
@property (strong) NSLayoutConstraint *paneHeight;
@property (weak) NSClipView *followedClip;
@property (copy) NSDictionary<NSString *, NSTextField *> *fieldLabels;
// The width of the labels of the fields, the longest in the language.
@property CGFloat labelWidth;
// The button whose menu of shapes is open.
@property (copy, nullable) NSString *menuButton;
@end

@implementation TSLaTeXPanelPaneController

- (instancetype)initWithStore:(TSLaTeXPanelStore *)store defaults:(NSUserDefaults *)defaults
{
	if ((self = [super initWithNibName:nil bundle:nil])) {
		_store = store;
		_defaults = defaults;
		_stateStore = [[TSSettingsStateStore alloc] initWithDefaults:defaults];
		_group = store.catalog.groups.firstObject ?: @"Math";
		_language = [store.catalog.currentLanguage copy];
		__weak TSLaTeXPanelPaneController *weakSelf = self;
		_alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) {
			NSWindow *window = weakSelf.view.window;
			if (window != nil)
				[alert beginSheetModalForWindow:window completionHandler:completion];
			else
				completion([alert runModal]);
		};
		_iconSheetPresenter = ^(TSLaTeXPanelIconPicker *picker) {
			NSWindow *window = weakSelf.view.window;
			if (window != nil)
				[window beginSheet:picker.panel completionHandler:nil];
			else
				[picker cancel:nil];
		};
		if (store != nil) {
			[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(storeDidChange:)
														 name:TSLaTeXPanelButtonsDidChangeNotification object:store];
			[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(panelWillAct:)
														 name:TSLaTeXPanelWillMakeMenuNotification object:nil];
		}
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(panelVisibilityDidChange:)
													 name:TSLaTeXPanelOpenDidChangeNotification object:nil];
		// The cells take their sizes from the screen the panel goes by (TSLaTeXPanelLayout), as the panel does.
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
	if (_outlinesButton != nil)
		[_defaults removeObserver:self forKeyPath:TSOutlinesKey context:(__bridge void *)TSOutlinesKey];
	if (_floatingSwitch != nil)
		[_defaults removeObserver:self forKeyPath:TSPanelsFloatKey context:(__bridge void *)TSPanelsFloatKey];
}

- (void)observeValueForKeyPath:(nullable NSString *)keyPath ofObject:(nullable id)object change:(nullable NSDictionary<NSKeyValueChangeKey, id> *)change context:(nullable void *)context
{
	if (context == (__bridge void *)TSOutlinesKey) {
		__weak TSLaTeXPanelPaneController *weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf updateOutlinesButton]; });
	} else if (context == (__bridge void *)TSPanelsFloatKey) {
		__weak TSLaTeXPanelPaneController *weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf updateFloatingSwitch]; });
	} else
		[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)updateOutlinesButton
{
	self.outlinesButton.state = [self.defaults boolForKey:TSOutlinesKey] ? NSControlStateValueOff : NSControlStateValueOn;
}

- (IBAction)toggleOutlines:(id)sender
{
	[self.defaults setBool:self.outlinesButton.state != NSControlStateValueOn forKey:TSOutlinesKey];
}

#pragma mark View

- (NSTextField *)label:(NSString *)text in:(NSView *)parent
{
	NSTextField *label = [NSTextField labelWithString:text];
	label.alignment = NSTextAlignmentRight;
	[parent addSubview:label];
	return label;
}

- (NSButton *)pushButton:(NSString *)title action:(SEL)action identifier:(NSString *)identifier
{
	NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
	button.identifier = identifier;
	return button;
}

- (void)loadView
{
	const CGFloat W = TSPaneWidth;
	TSLaTeXPanelPaneView *view = [[TSLaTeXPanelPaneView alloc] initWithFrame:NSMakeRect(0, 0, W, TSPaneHeight)];
	view.translatesAutoresizingMaskIntoConstraints = NO;
	view.identifier = @"latexpanel.pane";
	[view.widthAnchor constraintGreaterThanOrEqualToConstant:TSLeastPaneWidth].active = YES;
	NSLayoutConstraint *height = [view.heightAnchor constraintEqualToConstant:TSPaneHeight];
	height.active = YES;
	self.paneHeight = height;
	view.autoresizesSubviews = YES;
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	[self makeSwitchCardIn:view];

	// The pages, in the two rows of the panel, each row as wide as the grid, its pages of equal widths.
	NSMutableArray<NSSegmentedControl *> *choosers = [NSMutableArray array];
	NSArray<NSArray<NSString *> *> *rows = catalog != nil ? @[[catalog groupsOfTier:TSLaTeXPanelTierUpper], [catalog groupsOfTier:TSLaTeXPanelTierLower]] : @[@[], @[]];
	self.groupsOfChoosers = rows;
	for (NSArray<NSString *> *row in rows) {
		NSMutableArray<NSString *> *labels = [NSMutableArray array];
		for (NSString *group in row)
			[labels addObject:[group isEqualToString:TSLaTeXPanelGroupUser] ? @"" : [catalog titleOfGroup:group language:[self language]] ?: @""];
		NSSegmentedControl *chooser = [NSSegmentedControl segmentedControlWithLabels:labels trackingMode:NSSegmentSwitchTrackingSelectOne
																			  target:self action:@selector(chooseGroup:)];
		chooser.identifier = [choosers count] == 0 ? @"latexpanel.groups.upper" : @"latexpanel.groups.lower";
		chooser.hidden = [row count] == 0;
		// Five names do not fit equal segments in a narrow window.
		chooser.segmentDistribution = [row count] > 4 && [choosers count] > 0 ? NSSegmentDistributionFillProportionally : NSSegmentDistributionFillEqually;
		chooser.frame = NSMakeRect(20, TSTop + ([choosers count] == 0 ? 16 : 46), TSGridWidth, 24);
		[view addSubview:chooser];
		[choosers addObject:chooser];
	}
	self.groupChoosers = choosers;
	// What is done with the user's page as a whole, at the end of its row while the page is shown.
	NSPopUpButton *page = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, TSTop + 47, 22, 22) pullsDown:YES];
	page.bordered = NO;
	page.imagePosition = NSImageOnly;
	((NSPopUpButtonCell *)page.cell).arrowPosition = NSPopUpNoArrow;
	page.identifier = @"latexpanel.page-actions";
	page.toolTip = NSLocalizedString(@"Page Actions", @"Settings › LaTeX Panel: the menu of the user's page");
	page.accessibilityLabel = page.toolTip;
	page.menu.delegate = self;
	page.menu.autoenablesItems = NO;
	[page addItemWithTitle:@""];
	page.lastItem.image = [NSImage imageWithSystemSymbolName:@"ellipsis.circle" accessibilityDescription:nil];
	[view addSubview:page];
	self.pageButton = page;

	NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(W - 308, TSTop + 30, 288, 24)];
	search.placeholderString = NSLocalizedString(@"Filter by Content or Title", @"Settings › LaTeX Panel: the placeholder of the search field of the buttons");
	search.accessibilityLabel = search.placeholderString;
	search.identifier = @"latexpanel.search";
	search.delegate = self;
	search.target = self;
	search.action = @selector(searchChanged:);
	search.sendsSearchStringImmediately = YES;
	search.autoresizingMask = NSViewMinXMargin;
	[view addSubview:search];
	self.searchField = search;
	NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(20, TSTop + 82, W - 40, 1)];
	// A line of one point drawn in the color of separators (a separator box has no height to lay out).
	line.boxType = NSBoxCustom;
	line.borderWidth = 0;
	line.fillColor = [NSColor separatorColor];
	line.titlePosition = NSNoTitle;
	line.contentViewMargins = NSZeroSize;
	line.identifier = @"latexpanel.separator";
	line.autoresizingMask = NSViewWidthSizable;
	[view addSubview:line];

	// The buttons of the page, scrolling when larger than their room.
	TSLaTeXPanelButtonGrid *grid = [[TSLaTeXPanelButtonGrid alloc] initWithFrame:NSMakeRect(0, 0, TSGridWidth, 100)];
	grid.delegate = self;
	grid.identifier = @"latexpanel.grid";
	self.grid = grid;
	NSScrollView *gridScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, TSTop + 100, TSGridWidth, TSGridHeight)];
	gridScroll.drawsBackground = NO;
	gridScroll.hasHorizontalScroller = YES;
	gridScroll.hasVerticalScroller = YES;
	gridScroll.autohidesScrollers = YES;
	gridScroll.documentView = grid;
	[view addSubview:gridScroll];
	self.gridScroll = gridScroll;

	[self makeEditorIn:view];
	[self makeTestDocumentIn:view];

	NSButton *panel = [self pushButton:@"" action:@selector(togglePanel:) identifier:@"latexpanel.show-panel"];
	panel.frame = NSMakeRect(0, TSTop + 688, [self panelButtonWidth], 32);
	// The bezel's left edge, not the frame's, in line with the left edge of the test document above.
	panel.frame = NSOffsetRect(panel.frame, TSGridLeft - NSMinX([panel alignmentRectForFrame:panel.frame]), 0);
	[view addSubview:panel];
	self.panelButton = panel;
	NSButton *help = [[NSButton alloc] initWithFrame:NSMakeRect(W - 45, TSTop + 692, 25, 25)];
	help.bezelStyle = NSBezelStyleHelpButton;
	help.title = @"";
	help.target = self;
	help.action = @selector(showHelp:);
	help.identifier = @"latexpanel.help";
	help.autoresizingMask = NSViewMinXMargin;
	[view addSubview:help];
	self.helpButton = help;
	[self updatePanelButton];

	self.view = view;
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	view.afterResize = ^{ [weakSelf layoutPaneParts]; };
	view.afterMove = ^{ [weakSelf followClipView]; };
	[self layoutPaneParts];
	[self showSavedChoice];
}

// The two settings of the panels themselves, in a card at the top where they are seen without scrolling, drawn as the
// cards of the other panes: Keep the LaTeX Panel and the Matrix Panel on top (PanelsFloat), then Show Button
// Outlines (LPanelOutlines the other way round), each a row with a switch at its right end, a line between them.
- (void)makeSwitchCardIn:(NSView *)view
{
	NSBox *card = [[NSBox alloc] initWithFrame:NSMakeRect(TSGridLeft, TSSwitchCardTop, TSPaneWidth - TSGridLeft - TSEditorRight, 2 * TSSwitchRowHeight)];
	card.boxType = NSBoxCustom;
	card.borderWidth = 0;
	card.titlePosition = NSNoTitle;
	card.contentViewMargins = NSZeroSize;
	card.cornerRadius = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? 12 : 10;
	card.fillColor = [NSColor colorWithName:@"LaTeXPanelPaneCardFill" dynamicProvider:^NSColor *(NSAppearance *appearance) {
		BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
		return [NSColor colorWithWhite:dark ? 1 : 0 alpha:dark ? 0.055 : 0.04];
	}];
	card.identifier = @"latexpanel.switches";
	card.autoresizingMask = NSViewWidthSizable;
	NSView *content = card.contentView;
	content.autoresizesSubviews = YES;
	self.floatingSwitch = [self switchRow:0 title:[self floatingTitle] identifier:@"latexpanel.panels-float" action:@selector(toggleFloating:) in:content];
	self.outlinesButton = [self switchRow:1 title:NSLocalizedString(@"Show LaTeX Panel Button Outlines", @"Settings › LaTeX Panel: LPanelOutlines")
							   identifier:@"latexpanel.outlines" action:@selector(toggleOutlines:) in:content];
	NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(12, TSSwitchRowHeight, NSWidth(card.frame) - 24, 1)];
	line.boxType = NSBoxCustom;
	line.borderWidth = 0;
	line.fillColor = [NSColor separatorColor];
	line.titlePosition = NSNoTitle;
	line.contentViewMargins = NSZeroSize;
	line.identifier = @"latexpanel.switches.separator";
	line.autoresizingMask = NSViewWidthSizable;
	[content addSubview:line];
	[view addSubview:card];
	[self updateFloatingSwitch];
	[self updateOutlinesButton];
	[self.defaults addObserver:self forKeyPath:TSPanelsFloatKey options:0 context:(__bridge void *)TSPanelsFloatKey];
	[self.defaults addObserver:self forKeyPath:TSOutlinesKey options:0 context:(__bridge void *)TSOutlinesKey];
}

// A row of the card, counted from its top (the box's content view is not flipped): its title at the left, its switch at
// the right end, both centered on the row.
- (NSSwitch *)switchRow:(NSInteger)index title:(NSString *)title identifier:(NSString *)identifier action:(SEL)action in:(NSView *)content
{
	const CGFloat width = TSPaneWidth - TSGridLeft - TSEditorRight, top = (1 - index) * TSSwitchRowHeight;
	NSSwitch *toggle = [[NSSwitch alloc] initWithFrame:NSZeroRect];
	toggle.controlSize = NSControlSizeSmall;
	[toggle sizeToFit];
	toggle.target = self;
	toggle.action = action;
	toggle.identifier = identifier;
	toggle.accessibilityLabel = title;
	NSRect frame = toggle.frame;
	frame.origin = NSMakePoint(width - 12 - NSWidth(frame), top + round((TSSwitchRowHeight - NSHeight(frame)) / 2));
	toggle.frame = frame;
	toggle.autoresizingMask = NSViewMinXMargin;
	NSTextField *label = [NSTextField labelWithString:title];
	label.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
	label.lineBreakMode = NSLineBreakByTruncatingTail;
	label.identifier = [identifier stringByAppendingString:@".label"];
	[label sizeToFit];
	CGFloat labelHeight = NSHeight(label.frame);
	label.frame = NSMakeRect(12, top + round((TSSwitchRowHeight - labelHeight) / 2), NSMinX(frame) - 16 - 12, labelHeight);
	label.autoresizingMask = NSViewWidthSizable;
	[content addSubview:label];
	[content addSubview:toggle];
	return toggle;
}

- (NSString *)floatingTitle
{
	return NSLocalizedString(@"Keep the LaTeX Panel and the Matrix Panel on top", @"Settings › LaTeX Panel: PanelsFloat");
}

- (void)updateFloatingSwitch
{
	self.floatingSwitch.state = [self.defaults boolForKey:TSPanelsFloatKey] ? NSControlStateValueOn : NSControlStateValueOff;
}

- (IBAction)toggleFloating:(id)sender
{
	[self.defaults setBool:self.floatingSwitch.state == NSControlStateValueOn forKey:TSPanelsFloatKey];
}

// The pane's width beyond the least shared by the grid and the editor in the proportion of their least widths, and its
// height beyond the least given to the test document. A symbol page is drawn again for the width of the grid.
- (void)layoutPaneParts
{
	NSView *view = [self isViewLoaded] ? self.view : nil;
	if (view == nil || self.gridScroll == nil || self.editorView == nil)
		return;
	const CGFloat W = NSWidth(view.bounds), dy = MAX(0, NSHeight(view.bounds) - TSPaneHeight);
	const CGFloat leastEditor = TSPaneWidth - TSGridLeft - TSGridWidth - TSGridEditorGap - TSEditorRight;
	const CGFloat room = W - TSGridLeft - TSGridEditorGap - TSEditorRight;
	const CGFloat gridWidth = round(room * TSGridWidth / (TSGridWidth + leastEditor));
	const CGFloat x0 = TSGridLeft + gridWidth + TSGridEditorGap;
	BOOL gridChanged = fabs(NSWidth(self.gridScroll.frame) - gridWidth) >= 0.5;
	for (NSSegmentedControl *chooser in self.groupChoosers) {
		NSRect frame = chooser.frame;
		frame.size.width = gridWidth;
		chooser.frame = frame;
	}
	self.pageButton.frame = NSMakeRect(TSGridLeft + gridWidth + 2, TSTop + 47, 22, 22);
	if (gridChanged)
		[self updateGroupLabels];
	// The grid as tall as its tallest page needs at this width, within what leaves the test document its least height;
	// the test document takes the rest of the height.
	const CGFloat tallest = TSGridHeight + TSTestDocumentHeight - TSLeastTestDocumentHeight + dy;
	const CGFloat needed = self.store != nil ? [self gridHeightNeededForWidth:gridWidth] : TSGridHeight;
	const CGFloat gridHeight = MAX(TSLeastGridHeight, MIN(tallest, needed));
	const CGFloat gridExtra = gridHeight - TSGridHeight;
	NSRect grid = self.gridScroll.frame;
	gridChanged = gridChanged || fabs(NSHeight(grid) - gridHeight) >= 0.5;
	grid.size.width = gridWidth;
	grid.size.height = gridHeight;
	self.gridScroll.frame = grid;
	NSRect editor = self.editorView.frame;
	editor.origin.x = x0;
	editor.size.width = W - x0 - TSEditorRight;
	self.editorView.frame = editor;
	// The search field above the editor, at the right, never wider than its own width nor past the editor's left edge.
	NSRect search = self.searchField.frame;
	search.size.width = MIN(288, NSWidth(editor));
	search.origin.x = NSMaxX(editor) - NSWidth(search);
	self.searchField.frame = search;
	NSRect empty = self.emptyLabel.frame;
	empty.origin.x = x0;
	empty.size.width = NSWidth(editor);
	self.emptyLabel.frame = empty;
	// Below the grid and below the editor beside it, whichever ends lower: a grid shorter than the editor leaves the
	// test document under the editor's fields.
	NSRect box = self.testDocumentBox.frame;
	const CGFloat boxBottom = TSTop + 488 + TSTestDocumentHeight + dy;
	box.origin.y = MAX(TSTop + 488 + gridExtra, NSMaxY(self.editorView.frame) + 8);
	box.size.height = boxBottom - NSMinY(box);
	self.testDocumentBox.frame = box;
	for (NSView *below in @[self.panelButton ?: view, self.helpButton ?: view]) {
		if (below == view)
			continue;
		NSRect frame = below.frame;
		frame.origin.y = TSTop + (below == self.panelButton ? 688 : 692) + dy;
		below.frame = frame;
	}
	if (gridChanged && self.store != nil && self.group != nil)
		[self reloadGrid];
}

+ (CGFloat)leastPaneHeight
{
	return TSPaneHeight;
}

// The pane is as tall as the visible part of Settings leaves below its top, never less than its least height: a taller
// window gives the test document the height added (layoutPaneParts), and a shorter one scrolls.
- (void)followClipView
{
	NSClipView *clip = [self isViewLoaded] ? self.view.enclosingScrollView.contentView : nil;
	if (clip == self.followedClip)
		return;
	if (self.followedClip != nil)
		[[NSNotificationCenter defaultCenter] removeObserver:self name:NSViewFrameDidChangeNotification object:self.followedClip];
	self.followedClip = clip;
	if (clip == nil)
		return;
	clip.postsFrameChangedNotifications = YES;
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(clipViewDidResize:) name:NSViewFrameDidChangeNotification object:clip];
	[self fitHeightToWindow];
}

- (void)clipViewDidResize:(NSNotification *)notification
{
	[self fitHeightToWindow];
}

- (void)fitHeightToWindow
{
	NSClipView *clip = self.followedClip;
	NSView *document = clip.documentView;
	if (clip == nil || document == nil || self.paneHeight == nil)
		return;
	NSScrollView *scroll = self.view.enclosingScrollView;
	NSRect frame = [self.view convertRect:self.view.bounds toView:document];
	CGFloat top = document.isFlipped ? NSMinY(frame) : NSHeight(document.bounds) - NSMaxY(frame);
	CGFloat below = document.isFlipped ? NSHeight(document.bounds) - NSMaxY(frame) : NSMinY(frame);
	CGFloat visible = NSHeight(clip.frame) - scroll.contentInsets.top - scroll.contentInsets.bottom;
	CGFloat height = MAX(TSPaneHeight, floor(visible - top - below));
	if (fabs(self.paneHeight.constant - height) >= 1)
		self.paneHeight.constant = height;
}

// As wide as the longer of its two titles.
- (CGFloat)panelButtonWidth
{
	NSButton *probe = [NSButton buttonWithTitle:@"" target:nil action:nil];
	CGFloat width = 150;
	for (NSString *title in @[[self showPanelTitle], [self hidePanelTitle]]) {
		probe.title = title;
		width = MAX(width, ceil(probe.fittingSize.width) + 8);
	}
	return width;
}

- (NSString *)showPanelTitle
{
	return NSLocalizedString(@"Show LaTeX Panel", @"Settings › LaTeX Panel: shows the LaTeX Panel");
}

- (NSString *)hidePanelTitle
{
	return NSLocalizedString(@"Hide LaTeX Panel", @"Settings › LaTeX Panel: hides the LaTeX Panel");
}

- (void)makeEditorIn:(NSView *)view
{
	const CGFloat x0 = TSGridWidth + 44, width = TSPaneWidth - x0 - 20;
	TSLaTeXPanelPaneView *editor = [[TSLaTeXPanelPaneView alloc] initWithFrame:NSMakeRect(x0, TSTop + 96, width, 384)];
	editor.identifier = @"latexpanel.editor";
	editor.autoresizingMask = NSViewWidthSizable;
	editor.autoresizesSubviews = YES;
	[view addSubview:editor];
	self.editorView = editor;
	NSTextField *empty = [NSTextField labelWithString:NSLocalizedString(@"No Button Selected", @"Settings › LaTeX Panel: where the shapes of a button are, while none is chosen")];
	empty.textColor = [NSColor secondaryLabelColor];
	empty.font = [NSFont systemFontOfSize:15];
	empty.alignment = NSTextAlignmentCenter;
	empty.frame = NSMakeRect(x0, TSTop + 250, width, 22);
	empty.autoresizingMask = NSViewWidthSizable;
	empty.identifier = @"latexpanel.no-button";
	[view addSubview:empty];
	self.emptyLabel = empty;

	// The shapes: the one the button shows, how it shows, and what it inserts on one line.
	TSLaTeXPanelShapeTable *table = [[TSLaTeXPanelShapeTable alloc] initWithFrame:NSMakeRect(0, 0, width, 150)];
	table.pane = self;
	for (NSArray *column in @[@[TSFrontColumn, NSLocalizedString(@"Front", @"Settings › LaTeX Panel: the column of the shape a button shows"), @36],
							  @[TSDisplayColumn, NSLocalizedString(@"Display", @"Settings › LaTeX Panel: the column of the title or icon of a shape"), @84],
							  @[TSContentColumn, NSLocalizedString(@"Content", @"Settings › LaTeX Panel: the column of what a shape inserts"), @60]]) {
		NSTableColumn *one = [[NSTableColumn alloc] initWithIdentifier:column[0]];
		one.title = column[1];
		// As wide as its title in the language too.
		one.width = MAX([column[2] doubleValue], ceil(one.headerCell.cellSize.width) + 12);
		one.resizingMask = [column[0] isEqualToString:TSContentColumn] ? NSTableColumnAutoresizingMask : NSTableColumnNoResizing;
		[table addTableColumn:one];
	}
	table.style = NSTableViewStyleFullWidth;
	table.usesAlternatingRowBackgroundColors = YES;
	table.rowHeight = 26;
	table.dataSource = self;
	table.delegate = self;
	table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	table.identifier = @"latexpanel.shapes";
	// A double-click on a shape tries it in the test document, as Test does.
	table.target = self;
	table.doubleAction = @selector(testClickedShape:);
	[table registerForDraggedTypes:@[TSShapeRowType]];
	table.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleGap;
	NSScrollView *tableScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 4, width, 144)];
	tableScroll.hasVerticalScroller = YES;
	tableScroll.borderType = NSBezelBorder;
	tableScroll.documentView = table;
	tableScroll.autoresizingMask = NSViewWidthSizable;
	// Content takes what the other columns leave.
	[table sizeLastColumnToFit];
	[editor addSubview:tableScroll];
	self.shapeTable = table;

	NSImage *plus = [NSImage imageNamed:NSImageNameAddTemplate] ?: [[NSImage alloc] init], *minus = [NSImage imageNamed:NSImageNameRemoveTemplate] ?: [[NSImage alloc] init];
	NSSegmentedControl *addRemove = [NSSegmentedControl segmentedControlWithImages:@[plus, minus]
																	  trackingMode:NSSegmentSwitchTrackingMomentary target:self action:@selector(addOrRemoveShape:)];
	addRemove.segmentStyle = NSSegmentStyleSmallSquare;
	[addRemove setWidth:26 forSegment:0];
	[addRemove setWidth:26 forSegment:1];
	[addRemove setToolTip:NSLocalizedString(@"Add Shape", @"Settings › LaTeX Panel: + below the list of shapes") forSegment:0];
	[addRemove setToolTip:NSLocalizedString(@"Remove Shape", @"Settings › LaTeX Panel: − below the list of shapes") forSegment:1];
	// As tall as it is drawn, which differs between versions of macOS, clear of the list above and the fields below.
	addRemove.frame = NSMakeRect(0, NSMaxY(tableScroll.frame) + 6, 54, ceil(addRemove.fittingSize.height));
	addRemove.identifier = @"latexpanel.shapes.add-remove";
	[editor addSubview:addRemove];
	self.addRemoveControl = addRemove;

	NSMutableDictionary<NSString *, NSTextField *> *labels = [NSMutableDictionary dictionary];
	labels[@"command"] = [self label:NSLocalizedString(@"Content:", @"Settings › LaTeX Panel: the field of what a shape inserts") in:editor];
	labels[@"face"] = [self label:NSLocalizedString(@"Display:", @"Settings › LaTeX Panel: whether a button shows the title or the icon of a shape") in:editor];
	labels[@"title"] = [self label:NSLocalizedString(@"Title:", @"Settings › LaTeX Panel: the field of the title of a shape") in:editor];
	labels[@"usage"] = [self label:NSLocalizedString(@"Description:", @"Settings › LaTeX Panel: the field of what a shape is for") in:editor];
	self.fieldLabels = labels;
	CGFloat labelWidth = 60;
	for (NSTextField *label in [labels allValues])
		labelWidth = MAX(labelWidth, ceil(label.fittingSize.width));
	self.labelWidth = labelWidth;

	// What the shape inserts: one line with its symbols as tokens, as the output of a key binding.
	NSTextField *command = [[NSTextField alloc] initWithFrame:NSZeroRect];
	command.cell = [[TSKeyBindingOutputCell alloc] initTextCell:@""];
	command.editable = YES;
	command.selectable = YES;
	command.bezeled = YES;
	command.bezelStyle = NSTextFieldRoundedBezel;
	command.usesSingleLineMode = YES;
	command.cell.scrollable = YES;
	command.cell.wraps = NO;
	command.font = [TSKeyBindingsController outputFont];
	command.allowsEditingTextAttributes = YES;
	command.importsGraphics = NO;
	command.delegate = self;
	command.identifier = @"latexpanel.command";
	command.accessibilityLabel = NSLocalizedString(@"Content", @"Settings › LaTeX Panel: the column of what a shape inserts");
	command.autoresizingMask = NSViewWidthSizable;
	[editor addSubview:command];
	self.commandField = command;
	NSPopUpButton *insert = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
	insert.bezelStyle = NSBezelStylePush;
	insert.bordered = YES;
	insert.refusesFirstResponder = YES;
	[insert addItemWithTitle:NSLocalizedString(@"Insert", @"Key binding Insert menu")];
	TSAddPlaceholderInsertItems(insert.menu, self, @selector(insertMark:));
	insert.identifier = @"latexpanel.insert";
	insert.autoresizingMask = NSViewMinXMargin;
	[editor addSubview:insert];
	self.insertButton = insert;

	NSButton *titleRadio = [NSButton radioButtonWithTitle:NSLocalizedString(@"Title", @"Settings › LaTeX Panel: a button shows the title of the shape") target:self action:@selector(showTitle:)];
	titleRadio.identifier = @"latexpanel.face.title";
	[titleRadio sizeToFit];
	[editor addSubview:titleRadio];
	self.titleRadio = titleRadio;
	NSButton *iconRadio = [NSButton radioButtonWithTitle:NSLocalizedString(@"Icon", @"Settings › LaTeX Panel: a button shows the icon of the shape") target:self action:@selector(showIcon:)];
	iconRadio.identifier = @"latexpanel.face.icon";
	[iconRadio sizeToFit];
	[editor addSubview:iconRadio];
	self.iconRadio = iconRadio;
	NSButton *iconButton = [[NSButton alloc] initWithFrame:NSZeroRect];
	iconButton.bezelStyle = NSBezelStyleSmallSquare;
	iconButton.imagePosition = NSImageOnly;
	iconButton.imageScaling = NSImageScaleProportionallyDown;
	iconButton.title = @"";
	iconButton.target = self;
	iconButton.action = @selector(chooseIcon:);
	iconButton.identifier = @"latexpanel.icon";
	iconButton.accessibilityLabel = NSLocalizedString(@"Icon", @"Settings › LaTeX Panel: a button shows the icon of the shape");
	[editor addSubview:iconButton];
	self.iconButton = iconButton;

	NSTextField *title = [NSTextField textFieldWithString:@""];
	title.delegate = self;
	title.usesSingleLineMode = YES;
	title.cell.scrollable = YES;
	title.identifier = @"latexpanel.title";
	title.autoresizingMask = NSViewWidthSizable;
	[editor addSubview:title];
	self.titleField = title;
	NSTextField *usage = [NSTextField textFieldWithString:@""];
	usage.delegate = self;
	usage.usesSingleLineMode = NO;
	usage.cell.wraps = YES;
	usage.cell.scrollable = NO;
	usage.identifier = @"latexpanel.usage";
	usage.autoresizingMask = NSViewWidthSizable;
	[editor addSubview:usage];
	self.usageField = usage;

	NSButton *bottom = [self pushButton:@"" action:@selector(resetOrDeleteButton:) identifier:@"latexpanel.reset-or-delete"];
	[editor addSubview:bottom];
	self.bottomButton = bottom;
	[self layoutShapeFields];
	// The sample of the icon and the rows follow the width while a shape stays chosen (audit 2-4).
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	editor.afterResize = ^{
		[weakSelf layoutShapeFields];
	};
}

// Title shows only for a shape that shows its title; the fields below it move up when it does not.
- (void)layoutShapeFields
{
	NSView *editor = self.editorView;
	const CGFloat lw = self.labelWidth, fx = lw + 6, fw = NSWidth(editor.bounds) - fx;
	BOOL showTitle = [self currentShape].shownPictureName == nil;
	__block CGFloat y = 188;
	CGFloat (^row)(NSString *, CGFloat) = ^CGFloat(NSString *key, CGFloat height) {
		self.fieldLabels[key].frame = NSMakeRect(0, y + 3, lw, 17);
		CGFloat top = y;
		y += height + 12;
		return top;
	};
	CGFloat commandTop = row(@"command", 22);
	CGFloat insertWidth = MAX(80, ceil(self.insertButton.fittingSize.width));
	self.commandField.frame = NSMakeRect(fx, commandTop, fw - insertWidth - 4, 22);
	// Its edge, not its frame, at the right edge of the fields.
	self.insertButton.frame = [self.insertButton frameForAlignmentRect:NSMakeRect(fx + fw - insertWidth, commandTop - 2, insertWidth, 26)];
	CGFloat faceTop = row(@"face", 30);
	self.titleRadio.frame = NSMakeRect(fx, faceTop + 2, NSWidth(self.titleRadio.frame), 20);
	self.iconRadio.frame = NSMakeRect(NSMaxX(self.titleRadio.frame) + 12, faceTop + 2, NSWidth(self.iconRadio.frame), 20);
	// The sample of the icon beside the radio buttons, as narrow as 40 points to stay inside the fields' right edge;
	// on a line of its own below them where even that does not fit.
	CGFloat iconX = NSMaxX(self.iconRadio.frame) + 12, iconWidth = MIN(56, fx + fw - iconX);
	if (iconWidth >= 40)
		self.iconButton.frame = NSMakeRect(iconX, faceTop - 6, iconWidth, 38);
	else {
		self.iconButton.frame = NSMakeRect(fx, faceTop + 26, 56, 38);
		if (!self.iconButton.hidden)
			y += 40;
	}
	self.fieldLabels[@"title"].hidden = !showTitle;
	self.titleField.hidden = !showTitle;
	if (showTitle)
		self.titleField.frame = NSMakeRect(fx, row(@"title", 22), fw, 22);
	self.usageField.frame = NSMakeRect(fx, row(@"usage", 40), fw, 40);
	[self.bottomButton sizeToFit];
	// Under the fields, moved left as far as the editor's edge where its title is long.
	CGFloat bottomWidth = MIN(MAX(NSWidth(self.bottomButton.frame) + 16, 140), NSWidth(editor.bounds));
	self.bottomButton.frame = NSMakeRect(MAX(0, MIN(fx - 6, NSWidth(editor.bounds) - bottomWidth)), y + 2, bottomWidth, 28);
}

- (void)makeTestDocumentIn:(NSView *)view
{
	// The text to try a shape in, with Test beside it, under a title of its own (no box around them).
	TSLaTeXPanelPaneView *area = [[TSLaTeXPanelPaneView alloc] initWithFrame:NSMakeRect(20, TSTop + 488, TSPaneWidth - 40, 192)];
	area.identifier = @"latexpanel.test-document";
	area.autoresizingMask = NSViewWidthSizable;
	area.autoresizesSubviews = YES;
	[view addSubview:area];
	self.testDocumentBox = area;
	const CGFloat width = NSWidth(area.bounds), height = NSHeight(area.bounds);
	NSString *title = NSLocalizedString(@"Test Document", @"Macro editor › the title of the text Test inserts a macro into");
	NSTextField *label = [NSTextField labelWithString:title];
	label.font = [NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]];
	label.frame = NSMakeRect(0, 0, width - 112, 16);
	label.identifier = @"latexpanel.test-document.title";
	label.autoresizingMask = NSViewWidthSizable;
	[area addSubview:label];
	TSTestDocumentView *document = [[TSTestDocumentView alloc] initWithFrame:NSMakeRect(0, 22, width - 112, height - 22)];
	document.identifier = @"latexpanel.test-document.text";
	document.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	document.textView.accessibilityLabel = title;
	document.scrollView.borderType = NSBezelBorder;
	[area addSubview:document];
	self.testDocument = document;
	NSButton *test = [self pushButton:NSLocalizedString(@"Test", @"Settings › LaTeX Panel: inserts the shape chosen into the test document")
							   action:@selector(testShape:) identifier:@"latexpanel.test"];
	test.frame = NSMakeRect(width - 100, 18, 100, 32);
	// The bezel's right edge in line with the right edge of the pane's parts.
	test.frame = NSOffsetRect(test.frame, width - NSMaxX([test alignmentRectForFrame:test.frame]), 0);
	test.autoresizingMask = NSViewMinXMargin;
	[area addSubview:test];
	self.testButton = test;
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

// The buttons a page shows: those TeXShop comes with, then the custom buttons in its empty places by their tags.
- (NSArray<TSLaTeXPanelButton *> *)shownButtonsOfGroup:(NSString *)group
{
	NSArray<TSLaTeXPanelButton *> *buttons = [self.store buttonsOfGroup:group] ?: @[];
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

// Leaving a button for another: the buttons of the user's with nothing written in them go, all but the one now chosen,
// so that empty places tried and left do not fill with empty buttons.
- (void)dropBlankButtonsBut:(nullable NSString *)kept
{
	TSLaTeXPanelStore *store = self.store;
	if (store == nil || ![store canChangePlacedButtons])
		return;
	NSMutableArray<NSString *> *blanks = [NSMutableArray array];
	for (NSString *group in store.catalog.groups)
		for (TSLaTeXPanelButton *button in [[store placedButtonsOfGroup:group] allValues])
			if (TSLaTeXPanelIsUserIdentifier(button.identifier) && !TSLaTeXPanelIdentifiersMatch(button.identifier, kept)
				&& [store isBlankToDelete:button.identifier])
				[blanks addObject:button.identifier];
	for (NSString *identifier in blanks)
		[self writing:^TSLaTeXPanelStoreWrite *{ return [store deleteButton:identifier]; }];
}

- (void)setGroup:(NSString *)group buttonIdentifier:(nullable NSString *)button
{
	if (!TSLaTeXPanelIdentifiersMatch(button, self.buttonIdentifier) || button == nil)
		[self dropBlankButtonsBut:button];
	self.group = group;
	self.buttonIdentifier = button;
	self.shapeIdentifier = nil;
	[self saveChoice];
	[self reloadAll];
	NSString *shown = self.buttonIdentifier;
	TSLaTeXPanelGridCell *cell = shown != nil ? [self.grid cellOfButton:shown] : nil;
	if (cell != nil)
		[cell scrollRectToVisible:[cell bounds]];
}

// The page and button last chosen.
- (void)showSavedChoice
{
	if (self.store == nil) {
		[self reloadAll];
		return;
	}
	NSString *group = [self savedState][TSStateGroupKey];
	if (![group isKindOfClass:[NSString class]] || ![self.store.catalog.groups containsObject:group])
		group = self.store.catalog.groups.firstObject ?: @"Math";
	self.group = group;
	self.buttonIdentifier = [self shownButton:[self savedButtonOfGroup:group] inGroup:group].identifier;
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
		NSString *place = button.group ?: [self.store.catalog groupOfButton:identifier] ?: group;
		if (button != nil && [self shownButton:identifier inGroup:button.group] != nil) {
			[self setGroup:button.group buttonIdentifier:button.identifier];
			return YES;
		}
		// Not shown: only its page, nothing chosen.
		if (place != nil && [groups containsObject:place])
			[self setGroup:place buttonIdentifier:nil];
		return NO;
	}
	if (group == nil || ![groups containsObject:group])
		return NO;
	// The page alone: the button last chosen in it, if any.
	[self setGroup:group buttonIdentifier:[self shownButton:[self savedButtonOfGroup:group] inGroup:group].identifier];
	return YES;
}

- (BOOL)showGroup:(NSString *)group emptyTag:(NSInteger)tag
{
	(void)self.view;
	[self commitPendingEdit];
	if (self.store == nil || ![self.store.catalog.groups containsObject:group])
		return NO;
	if ([self.searchField.stringValue length])
		[self setSearchText:@""];
	if (![group isEqualToString:self.group])
		[self setGroup:group buttonIdentifier:nil];
	return [self addButtonAtTag:tag];
}

- (BOOL)showSearchTarget:(NSString *)target
{
	NSString *buttonPrefix = @"latexpanel.button.", *groupPrefix = @"latexpanel.group.";
	// The card of the switches is always in sight at the top.
	if ([target isEqualToString:@"latexpanel.panels-float"] || [target isEqualToString:@"latexpanel.outlines"])
		return self.floatingSwitch != nil;
	if ([target hasPrefix:groupPrefix])
		return [self showGroup:[target substringFromIndex:[groupPrefix length]] button:nil];
	if (![target hasPrefix:buttonPrefix])
		return NO;
	NSString *identifier = [target substringFromIndex:[buttonPrefix length]];
	return [self showGroup:[self.store.catalog groupOfButton:identifier] button:identifier];
}

// What the search of the whole settings finds: the two switches at the top, the names of the pages, and the buttons
// as TeXShop comes with them, by their titles and the commands of their shapes; never what the user wrote.
- (NSArray<TSSettingsSearchEntry *> *)settingsSearchEntries
{
	NSMutableArray<TSSettingsSearchEntry *> *entries = [NSMutableArray array];
	[entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryLaTeXPanel target:@"latexpanel.panels-float"
																  text:[self floatingTitle] weight:TSSettingsSearchWeightLabel command:NO]];
	[entries addObject:[[TSSettingsSearchEntry alloc] initWithCategory:TSSettingsCategoryLaTeXPanel target:@"latexpanel.outlines"
																  text:NSLocalizedString(@"Show LaTeX Panel Button Outlines", @"Settings › LaTeX Panel: LPanelOutlines")
																weight:TSSettingsSearchWeightLabel command:NO]];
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
			// The name of the page goes with each button found: a command several buttons have is found in each.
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
	// Another page leaves no button chosen.
	[self setGroup:group buttonIdentifier:[group isEqualToString:self.group] ? self.buttonIdentifier : nil];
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
	if (identifier != nil && [self shownButton:identifier inGroup:self.group] == nil)
		return;
	if (TSLaTeXPanelIdentifiersMatch(identifier, self.buttonIdentifier) && identifier != nil)
		return;
	[self dropBlankButtonsBut:identifier];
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

// The title a shape shows in the list, in the menus and in the confirmations.
- (NSString *)titleOfShape:(TSLaTeXPanelShape *)shape
{
	return [self.store.catalog titleOfShape:shape group:self.group language:[self language]];
}

// The title of a shape when it has none of its own (the field shows it faint): made from what it inserts.
- (BOOL)hasOwnTitle:(TSLaTeXPanelShape *)shape
{
	return [shape.title length] > 0 || (shape.title == nil && [[self.store.catalog defaultTitleOfShape:shape group:self.group language:[self language]] length] > 0);
}

// The tooltip of a button: its title and what it inserts, or what it inserts alone when that is its title.
- (NSString *)toolTipOf:(TSLaTeXPanelButton *)button
{
	TSLaTeXPanelShape *shape = button.displayedShape;
	NSCharacterSet *spaces = [NSCharacterSet whitespaceCharacterSet];
	NSString *name = [(shape != nil ? [self titleOfShape:shape] : [self titleOf:button]) stringByTrimmingCharactersInSet:spaces];
	NSString *command = [shape.command ?: @"" stringByTrimmingCharactersInSet:spaces];
	if ([name length] == 0 || [name isEqualToString:command])
		return command;
	return [command length] ? [NSString stringWithFormat:@"%@\n%@", name, command] : name;
}

- (TSLaTeXPanelGridItem *)itemOf:(TSLaTeXPanelButton *)button
{
	TSLaTeXPanelFace *face = [self faceOf:button];
	NSString *title = [self titleOf:button];
	BOOL user = TSLaTeXPanelIsUserIdentifier(button.identifier);
	NSString *group = nil;
	BOOL placed = [self.store isPlacedButton:button.identifier group:&group tag:NULL];
	return [[TSLaTeXPanelGridItem alloc] initWithIdentifier:button.identifier title:title pictureName:face.pictureName
		accessibilityLabel:[face.accessibilityLabel length] ? face.accessibilityLabel : title help:[self toolTipOf:button]
		changed:!user && [self.store isButtonContentChanged:button.identifier] userButton:user && ![group isEqualToString:TSLaTeXPanelGroupUser]
		movable:placed && [self.store canMoveButton:button.identifier] shapeCount:[button.usableShapes count]
		listedShapeCount:[button.shapes count] enabled:face.enabled];
}

// Whether `title` is one TeXShop gives a shape of `button`, not one the user has given.
- (BOOL)isDefaultTitle:(NSString *)title ofButton:(TSLaTeXPanelButton *)button
{
	TSLaTeXPanelButton *original = [self.store.catalog defaultButtonWithIdentifier:button.identifier];
	for (TSLaTeXPanelShape *shape in original.shapes)
		if ([[self titleOf:[original buttonWithChosenShapeIdentifier:shape.identifier]] isEqual:title])
			return YES;
	return NO;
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
		// The Document page takes the cells of Functions (cellSizesForCandidates:).
		if ([one isEqualToString:TSLaTeXPanelGroupCustomized] || [one isEqualToString:TSLaTeXPanelGroupUser] || ![[TSLaTeXPanelLayout groupsOfWords] containsObject:one])
			continue;
		NSMutableArray<NSNumber *> *widths = [NSMutableArray array];
		CGFloat widestDefault = [TSLaTeXPanelLayout widestDefaultTitleWidthForColumns:[catalog columnsOfGroup:one]];
		for (TSLaTeXPanelButton *button in [self.store buttonsOfGroup:one]) {
			NSString *title = [self titleOf:button];
			CGFloat candidate = [TSLaTeXPanelLayout candidateWidthOfTitle:title font:font hasVariant:[button.usableShapes count] >= 2];
			// A title TeXShop comes with widens the page only so far; one the user has given, as before.
			if (!TSLaTeXPanelIsUserIdentifier(button.identifier) && [self isDefaultTitle:title ofButton:button])
				candidate = MIN(candidate, widestDefault);
			[widths addObject:@(candidate)];
		}
		candidates[one] = widths;
		floors[one] = @([TSLaTeXPanelLayout floorWidthOfGroup:one catalog:catalog]);
	}
	CGFloat widest = [TSLaTeXPanelLayout maximumGroupWidthOnScreen:[TSLaTeXPanelLayout referenceScreenWithKeptOrigin:
		NSMakePoint([self.defaults floatForKey:TSPanelOriginXKey], [self.defaults floatForKey:TSPanelOriginYKey])]];
	NSDictionary *sizes = [TSLaTeXPanelLayout cellSizesForCandidates:candidates floors:floors leastSizes:least columns:columns maximumGroupWidth:widest];
	return [sizes[group] sizeValue];
}

// How much larger than on the panel the buttons of a page are drawn in a grid of this size: as large as it shows
// without scrolling, up to TSGridMagnification, in steps of 0.05.
- (CGFloat)magnificationOfGroup:(NSString *)group cellSize:(NSSize)cell width:(CGFloat)width height:(CGFloat)height
{
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	NSInteger columns = [catalog columnsOfGroup:group], rows = [catalog rowsOfGroup:group];
	if (columns <= 0 || rows <= 0 || cell.width <= 0 || cell.height <= 0)
		return 1;
	CGFloat room = width - [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleOverlay]
		- (columns - 1) * TSLaTeXPanelCellSpacing;
	CGFloat tall = height - (rows - 1) * TSLaTeXPanelCellSpacing;
	CGFloat fit = MIN(room / (columns * cell.width), tall / (rows * cell.height));
	return MAX(1, MIN(TSGridMagnification, floor(fit * 20) / 20));
}

// The height the grid needs for its tallest page at this width, its buttons as large as the width allows.
- (CGFloat)gridHeightNeededForWidth:(CGFloat)width
{
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	CGFloat needed = 0;
	for (NSString *group in catalog.groups) {
		NSSize cell = [self cellSizeOfGroup:group];
		NSInteger rows = [catalog rowsOfGroup:group];
		if (rows <= 0 || cell.height <= 0)
			continue;
		CGFloat magnification = [self magnificationOfGroup:group cellSize:cell width:width height:CGFLOAT_MAX];
		needed = MAX(needed, rows * round(cell.height * magnification) + (rows - 1) * TSLaTeXPanelCellSpacing);
	}
	return ceil(needed);
}

- (void)reloadGrid
{
	TSLaTeXPanelStore *store = self.store;
	NSString *group = self.group;
	TSLaTeXPanelCatalog *catalog = store.catalog;
	if (store == nil)
		return;
	NSMutableArray *places = [NSMutableArray array];
	for (NSNumber *tag in [catalog tagsOfGroup:group]) {
		NSInteger place = [tag integerValue];
		// A button TeXShop comes with, a custom button in an empty place, an empty place that can take one (dashed,
		// with a plus), or nothing.
		TSLaTeXPanelButton *button = place >= 0 ? [store buttonOfTag:place inGroup:group] ?: [store placedButtonOfTag:place inGroup:group] : nil;
		if (button != nil)
			[places addObject:[self itemOf:button]];
		else if (place >= 0 && [store canAddButtonAtTag:place inGroup:group])
			[places addObject:tag];
		else
			[places addObject:[NSNull null]];
	}
	self.grid.selectedIdentifier = self.buttonIdentifier;
	self.grid.matchingIdentifiers = [self matchingButtonsOfGroup:group];
	BOOL fixedWidth = ![[TSLaTeXPanelLayout groupsOfWords] containsObject:group];
	NSSize cell = [self cellSizeOfGroup:group];
	NSInteger columns = [catalog columnsOfGroup:group];
	// The buttons are drawn as large as the grid shows without scrolling, so that their pictures and titles can be read.
	CGFloat magnification = [self magnificationOfGroup:group cellSize:cell width:NSWidth([self.gridScroll frame]) height:NSHeight([self.gridScroll frame])];
	self.grid.magnification = magnification;
	[self.grid showItems:places rows:[catalog rowsOfGroup:group] columns:columns
				cellSize:NSMakeSize(round(cell.width * magnification), round(cell.height * magnification)) fixedWidth:fixedWidth];
}

// The screen the sizes go by may have changed: only the sizes of the cells are made again.
- (void)screensDidChange:(NSNotification *)notification
{
	if (![self isViewLoaded] || self.store == nil)
		return;
	if ([notification.name isEqualToString:NSWindowDidChangeScreenNotification]) {
		id window = notification.object;
		if (window == nil || window != self.view.window)
			return;
	}
	[self reloadGrid];
}

// Shows the store: the pages, the buttons, the shapes and the fields.
- (void)reloadAll
{
	if (![self isViewLoaded])
		return;
	NSString *group = self.group;
	[self.groupsOfChoosers enumerateObjectsUsingBlock:^(NSArray<NSString *> *groups, NSUInteger row, BOOL *stop) {
		NSUInteger index = [groups indexOfObject:group];
		self.groupChoosers[row].selectedSegment = index == NSNotFound ? -1 : (NSInteger)index;
	}];
	self.pageButton.hidden = ![group isEqualToString:TSLaTeXPanelGroupUser];
	[self updateGroupLabels];
	if ([self currentButton] == nil)
		self.buttonIdentifier = nil;
	TSLaTeXPanelShape *shape = [self currentShape];
	if (shape != nil && ![shape.identifier isEqualToString:self.shapeIdentifier ?: @""])
		self.shapeIdentifier = shape.identifier;
	if (shape == nil)
		self.shapeIdentifier = nil;
	[self reloadGrid];
	BOOL chosen = [self currentButton] != nil;
	self.editorView.hidden = !chosen;
	self.emptyLabel.hidden = chosen;
	[self reloadShapeTable];
	[self reloadShapeFields];
	[self updateBottomButton];
}

- (void)reloadShapeTable
{
	self.syncing++;
	[self.shapeTable reloadData];
	TSLaTeXPanelButton *button = [self currentButton];
	TSLaTeXPanelShape *shape = [self currentShape];
	NSUInteger row = shape != nil ? [button.shapes indexOfObject:shape] : NSNotFound;
	if (row != NSNotFound) {
		[self.shapeTable selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
		[self.shapeTable scrollRowToVisible:(NSInteger)row];
	} else
		[self.shapeTable deselectAll:nil];
	self.syncing--;
}

- (void)reloadShapeFields
{
	TSLaTeXPanelButton *button = [self currentButton];
	TSLaTeXPanelShape *shape = [self currentShape];
	BOOL editable = shape != nil && [self canChange];
	for (NSControl *control in @[self.commandField, self.titleField, self.usageField, self.titleRadio, self.iconRadio, self.iconButton, self.insertButton])
		control.enabled = editable;
	NSFont *font = [TSKeyBindingsController outputFont];
	if (self.commandField.currentEditor == nil)
		self.commandField.attributedStringValue = [TSKeyBindingsController displayStringForOutput:shape.command ?: @"" font:font];
	if (self.titleField.currentEditor == nil)
		self.titleField.stringValue = shape != nil ? [self titleFieldTextOf:shape] : @"";
	self.titleField.placeholderString = shape != nil ? TSLaTeXPanelDerivedTitle(shape.command) : @"";
	if (self.usageField.currentEditor == nil)
		self.usageField.stringValue = shape != nil ? [self.store.catalog usageOfShape:shape language:[self language]] ?: @"" : @"";
	[self reloadFaceControls];
	// Test inserts the shape chosen: none without something to insert.
	self.testButton.enabled = [shape isUsable];
	[self.addRemoveControl setEnabled:[self canChange] && button != nil forSegment:0];
	[self.addRemoveControl setEnabled:[self canChange] && [button.shapes count] > 1 && shape != nil forSegment:1];
}

// What the field of the title shows: the title given, else the one the shape came with; empty for one made from what
// it inserts (shown faint as the placeholder).
- (NSString *)titleFieldTextOf:(TSLaTeXPanelShape *)shape
{
	if (shape.title != nil)
		return shape.title;
	return [self.store.catalog defaultTitleOfShape:shape group:self.group language:[self language]] ?: @"";
}

- (void)reloadFaceControls
{
	TSLaTeXPanelShape *shape = [self currentShape];
	BOOL icon = shape.shownPictureName != nil;
	self.titleRadio.state = icon ? NSControlStateValueOff : NSControlStateValueOn;
	self.iconRadio.state = icon ? NSControlStateValueOn : NSControlStateValueOff;
	self.iconButton.image = icon ? [TSLaTeXPanelPictures pictureNamed:shape.shownPictureName] : nil;
	self.iconButton.hidden = !icon;
	[self layoutShapeFields];
}

- (void)updateBottomButton
{
	TSLaTeXPanelButton *button = [self currentButton];
	if (button == nil)
		return;
	if (TSLaTeXPanelIsUserIdentifier(button.identifier)) {
		self.bottomButton.title = NSLocalizedString(@"Delete Button…", @"Settings › LaTeX Panel: deletes the custom button chosen");
		self.bottomButton.enabled = [self.store canDeleteButton:button.identifier];
	} else {
		self.bottomButton.title = NSLocalizedString(@"Restore Default…", @"Settings › LaTeX Panel: puts the button chosen back as TeXShop comes with it");
		self.bottomButton.enabled = [self canChange] && [self.store isButtonContentChanged:button.identifier];
	}
	[self layoutShapeFields];
}

// After a change made here: all but the field being edited, the numbers the search finds too.
- (void)refreshAfterEdit
{
	[self updateGroupLabels];
	[self reloadGrid];
	[self reloadShapeTable];
	[self reloadShapeFields];
	[self updateBottomButton];
}

// Whether the button chosen can be changed (a custom button by Placed, the others by the container of their page).
- (BOOL)canChange
{
	NSString *button = self.buttonIdentifier;
	if (self.store == nil)
		return NO;
	return button != nil && [self currentButton] != nil ? [self.store canChangeButton:button] : [self.store canChangeGroup:self.group];
}

#pragma mark Search

- (void)searchChanged:(NSSearchField *)sender
{
	if ([(NSTextView *)sender.currentEditor hasMarkedText])
		return;
	[self setSearchText:sender.stringValue];
}

- (void)setSearchText:(NSString *)text
{
	if (![self.searchField.stringValue isEqualToString:text])
		self.searchField.stringValue = text;
	[self updateGroupLabels];
	self.grid.matchingIdentifiers = [self matchingButtonsOfGroup:self.group];
}

- (NSString *)query
{
	return [[self.searchField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
}

// A button the search finds: one of its shapes has the text in what it inserts or in its title.
- (BOOL)button:(TSLaTeXPanelButton *)button matches:(NSString *)query inGroup:(NSString *)group
{
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	for (TSLaTeXPanelShape *shape in button.shapes)
		if ([[shape.command lowercaseString] containsString:query]
			|| [[[catalog titleOfShape:shape group:group language:[self language]] lowercaseString] containsString:query])
			return YES;
	return NO;
}

// The buttons of a page the search finds; nil with no search.
- (nullable NSSet<NSString *> *)matchingButtonsOfGroup:(NSString *)group
{
	NSString *query = [self query];
	if ([query length] == 0)
		return nil;
	NSMutableSet<NSString *> *found = [NSMutableSet set];
	for (TSLaTeXPanelButton *button in [self shownButtonsOfGroup:group])
		if ([self button:button matches:query inGroup:group])
			[found addObject:button.identifier];
	return found;
}

// While searching, each page tells how many buttons it has found. When the row is too narrow, the end of the user's title
// is left out first, then that of the longest names; the whole name is then the tooltip.
- (void)updateGroupLabels
{
	BOOL searching = [[self query] length] > 0;
	[self.groupsOfChoosers enumerateObjectsUsingBlock:^(NSArray<NSString *> *groups, NSUInteger row, BOOL *stop) {
		NSSegmentedControl *chooser = self.groupChoosers[row];
		const CGFloat width = NSWidth(chooser.frame);
		NSMutableArray<NSString *> *names = [NSMutableArray array];
		NSMutableArray<NSNumber *> *counts = [NSMutableArray array];
		for (NSString *group in groups) {
			[names addObject:[self.store titleOfGroup:group language:[self language]] ?: @""];
			[counts addObject:@(searching ? [[self matchingButtonsOfGroup:group] count] : 0)];
		}
		NSString *(^label)(NSString *, NSUInteger) = ^(NSString *name, NSUInteger segment) {
			return searching ? [NSString localizedStringWithFormat:NSLocalizedString(@"%@ (%lu)", @"Settings › LaTeX Panel: a page and the number of its buttons the search finds"),
				name, [counts[segment] unsignedLongValue]] : name;
		};
		NSUInteger longest = 0;
		for (NSUInteger segment = 0; segment < [groups count]; segment++) {
			[chooser setLabel:label(names[segment], segment) forSegment:(NSInteger)segment];
			[chooser setToolTip:nil forSegment:(NSInteger)segment];
			if (![groups[segment] isEqualToString:TSLaTeXPanelGroupUser])
				longest = MAX(longest, [names[segment] length]);
		}
		NSUInteger user = [groups indexOfObject:TSLaTeXPanelGroupUser];
		if (user == NSNotFound)
			return;
		[TSLaTeXPanelLayout labelSegment:(NSInteger)user ofControl:chooser title:names[user] width:width using:^(NSString *name) { return label(name, user); }];
		for (NSUInteger length = longest; length-- > 1 && chooser.intrinsicContentSize.width > width;)
			for (NSUInteger segment = 0; segment < [groups count]; segment++) {
				if (segment == user || [names[segment] length] <= length)
					continue;
				[chooser setLabel:label([TSLaTeXPanelLayout title:names[segment] shortenedToLength:length], segment) forSegment:(NSInteger)segment];
				[chooser setToolTip:names[segment] forSegment:(NSInteger)segment];
			}
	}];
}

#pragma mark Editing

- (void)commitPendingEdit
{
	// What is typed is saved as it is typed: only the editing ends, so that the panel and the pane agree.
	NSWindow *window = [self isViewLoaded] ? self.view.window : nil;
	for (NSTextField *field in [self isViewLoaded] ? @[self.commandField, self.titleField, self.usageField] : @[])
		if (field.currentEditor != nil && window != nil)
			[window makeFirstResponder:nil];
}

- (void)panelWillAct:(NSNotification *)notification
{
	[self commitPendingEdit];
}

// Writes as the pane; the store's notice of it is not taken as a change from elsewhere.
- (nullable TSLaTeXPanelStoreWrite *)writing:(TSLaTeXPanelStoreWrite *_Nullable (^)(void))make
{
	self.writing++;
	TSLaTeXPanelStoreWrite *write = make();
	self.writing--;
	return write;
}

// Changes the shape chosen as `change` says, on the button as stored now.
- (void)changeShape:(TSLaTeXPanelShape *_Nullable (^)(TSLaTeXPanelShape *shape))change
{
	NSString *button = self.buttonIdentifier, *identifier = [self currentShape].identifier;
	if (button == nil || identifier == nil || ![self canChange])
		return;
	[self writing:^TSLaTeXPanelStoreWrite *{
		return [self.store modifyButton:button using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
			TSLaTeXPanelShape *shape = [current shapeWithIdentifier:identifier];
			TSLaTeXPanelShape *changed = shape != nil ? change(shape) : nil;
			if (changed == nil)
				return nil;
			NSMutableArray<TSLaTeXPanelShape *> *shapes = [current.shapes mutableCopy];
			shapes[[shapes indexOfObject:shape]] = changed;
			return [current buttonWithShapes:shapes];
		}];
	}];
	[self refreshAfterEdit];
}

- (NSString *)commandText
{
	NSTextView *editor = (NSTextView *)self.commandField.currentEditor;
	NSAttributedString *text = [editor isKindOfClass:[NSTextView class]] ? editor.textStorage : self.commandField.attributedStringValue;
	return [TSKeyBindingsController outputForDisplayString:text];
}

// A title the same as the one the shape came with is no title of its own; an empty one is made from the content.
- (nullable NSString *)titleToStore:(NSString *)text ofShape:(TSLaTeXPanelShape *)shape
{
	NSString *came = [self.store.catalog defaultTitleOfShape:shape group:self.group language:[self language]] ?: @"";
	if ([text isEqualToString:came])
		return nil;
	return text;
}

// A description the same as the one the shape came with is none of its own; an empty one is none.
- (nullable NSString *)usageToStore:(NSString *)text ofShape:(TSLaTeXPanelShape *)shape
{
	NSString *came = [self.store.catalog usageOfShape:[shape shapeWithUsage:nil] language:[self language]] ?: @"";
	if ([text isEqualToString:came])
		return nil;
	return text;
}

- (void)controlTextDidChange:(NSNotification *)notification
{
	id field = notification.object;
	if (field == self.searchField) {
		[self searchChanged:self.searchField];
		return;
	}
	NSTextView *editor = notification.userInfo[@"NSFieldEditor"];
	if ([editor isKindOfClass:[NSTextView class]] && [editor hasMarkedText])
		return;
	if (field == self.commandField) {
		NSString *command = [self commandText];
		[self changeShape:^TSLaTeXPanelShape *(TSLaTeXPanelShape *shape) { return [shape shapeWithCommand:command]; }];
	} else if (field == self.titleField) {
		NSString *text = self.titleField.stringValue;
		[self changeShape:^TSLaTeXPanelShape *(TSLaTeXPanelShape *shape) { return [shape shapeWithTitle:[self titleToStore:text ofShape:shape]]; }];
	} else if (field == self.usageField) {
		NSString *text = self.usageField.stringValue;
		[self changeShape:^TSLaTeXPanelShape *(TSLaTeXPanelShape *shape) { return [shape shapeWithUsage:[self usageToStore:text ofShape:shape]]; }];
	}
}

// Return makes a new line in the description.
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector
{
	if (control == self.usageField && selector == @selector(insertNewline:)) {
		[textView insertNewlineIgnoringFieldEditor:nil];
		return YES;
	}
	return NO;
}

- (void)typeCommand:(NSString *)command
{
	self.commandField.attributedStringValue = [TSKeyBindingsController displayStringForOutput:command font:[TSKeyBindingsController outputFont]];
	[self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:self.commandField]];
}

- (void)typeTitle:(NSString *)title
{
	self.titleField.stringValue = title;
	[self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:self.titleField]];
}

- (void)typeUsage:(NSString *)usage
{
	self.usageField.stringValue = usage;
	[self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:self.usageField]];
}

// An item of Insert: at the insertion point of the content field, or after its text when it is not being edited.
- (void)insertMark:(NSMenuItem *)sender
{
	NSString *mark = [sender representedObject];
	NSWindow *window = self.view.window;
	if (![mark isKindOfClass:[NSString class]] || !self.commandField.enabled) {
		NSBeep();
		return;
	}
	NSTextView *editor = (NSTextView *)self.commandField.currentEditor;
	if (editor == nil && window != nil && [window makeFirstResponder:self.commandField]) {
		editor = (NSTextView *)self.commandField.currentEditor;
		editor.selectedRange = NSMakeRange(editor.string.length, 0);
	}
	if (![editor isKindOfClass:[TSKeyBindingFieldEditor class]]) {
		// No window to edit in: the mark goes after the text.
		[self typeCommand:[[self commandText] stringByAppendingString:mark]];
		return;
	}
	[(TSKeyBindingFieldEditor *)editor insertOutput:mark];
	// A mark with a note leaves the insertion point in the note.
	if ([mark hasSuffix:@"›"] && editor.selectedRange.location > 0)
		editor.selectedRange = NSMakeRange(editor.selectedRange.location - 1, 0);
}

#pragma mark Title and icon

- (IBAction)showTitle:(id)sender
{
	TSLaTeXPanelShape *shape = [self currentShape];
	if (shape.effectivePictureName != nil && !shape.prefersTitle)
		[self changeShape:^TSLaTeXPanelShape *(TSLaTeXPanelShape *one) { return [one shapeWithIconName:one.iconName prefersTitle:YES]; }];
	[self reloadFaceControls];
}

// A shape with no icon yet opens the sheet of icons at once.
- (IBAction)showIcon:(id)sender
{
	TSLaTeXPanelShape *shape = [self currentShape];
	if (shape == nil)
		return;
	if (shape.effectivePictureName == nil) {
		[self reloadFaceControls];
		[self chooseIcon:sender];
		return;
	}
	if (shape.prefersTitle)
		[self changeShape:^TSLaTeXPanelShape *(TSLaTeXPanelShape *one) { return [one shapeWithIconName:one.iconName prefersTitle:NO]; }];
	[self reloadFaceControls];
}

- (TSLaTeXPanelIconPicker *)iconPicker
{
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	if (_iconPicker == nil && catalog != nil)
		_iconPicker = [[TSLaTeXPanelIconPicker alloc] initWithCatalog:catalog language:[self language]];
	return _iconPicker;
}

- (IBAction)chooseIcon:(id)sender
{
	TSLaTeXPanelShape *shape = [self currentShape];
	TSLaTeXPanelIconPicker *picker = self.iconPicker;
	if (shape == nil || picker == nil || ![self canChange])
		return;
	[self commitPendingEdit];
	NSString *button = self.buttonIdentifier, *identifier = shape.identifier;
	[picker prepareWithIcon:shape.effectivePictureName command:shape.command];
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	picker.completion = ^(NSString *icon) {
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane == nil)
			return;
		// The shape the sheet was opened for, if it is still the one chosen.
		if (icon != nil && TSLaTeXPanelIdentifiersMatch(pane.buttonIdentifier, button) && [[pane currentShape].identifier isEqualToString:identifier])
			[pane changeShape:^TSLaTeXPanelShape *(TSLaTeXPanelShape *one) { return [one shapeWithIconName:icon prefersTitle:NO]; }];
		[pane reloadFaceControls];
	};
	self.iconSheetPresenter(picker);
}

#pragma mark Shapes

- (void)changeShapes:(NSArray<TSLaTeXPanelShape *> *_Nullable (^)(TSLaTeXPanelButton *current))change
{
	NSString *identifier = self.buttonIdentifier;
	if (identifier == nil || ![self canChange])
		return;
	[self writing:^TSLaTeXPanelStoreWrite *{
		return [self.store modifyButton:identifier using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
			NSArray<TSLaTeXPanelShape *> *shapes = change(current);
			return shapes != nil ? [current buttonWithShapes:shapes] : nil;
		}];
	}];
}

- (void)chooseShape:(NSString *)shapeIdentifier
{
	[self commitPendingEdit];
	NSString *button = self.buttonIdentifier;
	self.shapeIdentifier = shapeIdentifier;
	if (button != nil && [self canChange])
		[self writing:^TSLaTeXPanelStoreWrite *{
			return [self.store modifyButton:button using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
				return [[current shapeWithIdentifier:shapeIdentifier] isUsable] ? [current buttonWithChosenShapeIdentifier:shapeIdentifier] : nil;
			}];
		}];
	[self reloadAll];
}

- (void)frontClicked:(NSButton *)sender
{
	NSInteger row = [self.shapeTable rowForView:sender];
	TSLaTeXPanelButton *button = [self currentButton];
	if (row >= 0 && row < (NSInteger)[button.shapes count])
		[self chooseShape:button.shapes[(NSUInteger)row].identifier];
}

- (void)addOrRemoveShape:(NSSegmentedControl *)sender
{
	if (sender.selectedSegment == 1) {
		[self removeShape:sender];
		return;
	}
	TSLaTeXPanelButton *button = [self currentButton];
	if (button == nil)
		return;
	// A button TeXShop comes with offers the shapes it came with that were removed, too.
	if (!TSLaTeXPanelIsUserIdentifier(button.identifier))
		[[self addShapeMenu] popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSMaxY(sender.bounds) + 2) inView:sender];
	else
		[self addShape:sender];
}

- (NSMenu *)addShapeMenu
{
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
	menu.autoenablesItems = NO;
	NSMenuItem *add = [menu addItemWithTitle:NSLocalizedString(@"New Shape", @"Settings › LaTeX Panel, the menu of +: adds an empty shape") action:@selector(addShape:) keyEquivalent:@""];
	add.target = self;
	[menu addItem:[NSMenuItem separatorItem]];
	NSArray<TSLaTeXPanelShape *> *removed = [self removedDefaultShapes];
	NSString *heading = [removed count] ? NSLocalizedString(@"Restore Removed Default Shape", @"Settings › LaTeX Panel, the menu of +: above the shapes TeXShop comes with that were removed")
		: NSLocalizedString(@"No Removed Default Shapes", @"Settings › LaTeX Panel, the menu of +: no shape TeXShop comes with was removed");
	NSMenuItem *head = [menu addItemWithTitle:heading action:nil keyEquivalent:@""];
	head.enabled = NO;
	for (TSLaTeXPanelShape *shape in removed) {
		NSMenuItem *item = [menu addItemWithTitle:[self titleOfShape:shape] action:@selector(restoreShapeItem:) keyEquivalent:@""];
		item.target = self;
		item.representedObject = shape.identifier;
		item.indentationLevel = 1;
		if (@available(macOS 14.4, *))
			item.subtitle = shape.command;
		NSImage *picture = [TSLaTeXPanelPictures pictureNamed:shape.shownPictureName];
		if (picture != nil) {
			NSSize size = picture.size;
			CGFloat scale = MIN(1, 24 / MAX(size.height, 1));
			NSImage *small = [picture copy];
			small.size = NSMakeSize(size.width * scale, size.height * scale);
			item.image = small;
			// From macOS 27 AppKit usually hides the images of menu items; the picture is the shape to restore.
#if defined(MAC_OS_VERSION_27_0)   // SDKs before 27 do not have the setting
			if (@available(macOS 27.0, *))
				item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
#endif
		}
	}
	return menu;
}

- (NSArray<TSLaTeXPanelShape *> *)removedDefaultShapes
{
	TSLaTeXPanelButton *button = [self currentButton];
	if (button == nil || TSLaTeXPanelIsUserIdentifier(button.identifier))
		return @[];
	NSMutableArray<TSLaTeXPanelShape *> *removed = [NSMutableArray array];
	for (TSLaTeXPanelShape *shape in [self.store.catalog defaultButtonWithIdentifier:button.identifier].shapes)
		if ([button shapeWithIdentifier:shape.identifier] == nil)
			[removed addObject:shape];
	return removed;
}

- (void)restoreShapeItem:(NSMenuItem *)sender
{
	NSString *identifier = [sender.representedObject isKindOfClass:[NSString class]] ? sender.representedObject : nil;
	if (identifier != nil)
		[self restoreShape:identifier];
}

// As it came, right after the nearest shape before it in the catalog that the button still has (else first).
- (void)restoreShape:(NSString *)shapeIdentifier
{
	[self commitPendingEdit];
	TSLaTeXPanelButton *defaults = [self.store.catalog defaultButtonWithIdentifier:self.buttonIdentifier ?: @""];
	[self changeShapes:^NSArray<TSLaTeXPanelShape *> *(TSLaTeXPanelButton *current) {
		TSLaTeXPanelShape *original = [defaults shapeWithIdentifier:shapeIdentifier];
		if (original == nil || [current shapeWithIdentifier:shapeIdentifier] != nil)
			return nil;
		NSUInteger at = 0, index = [defaults.shapes indexOfObject:original];
		for (NSUInteger i = index; i > 0; i--) {
			TSLaTeXPanelShape *before = [current shapeWithIdentifier:defaults.shapes[i - 1].identifier];
			if (before != nil) {
				at = [current.shapes indexOfObject:before] + 1;
				break;
			}
		}
		NSMutableArray<TSLaTeXPanelShape *> *shapes = [current.shapes mutableCopy];
		[shapes insertObject:original atIndex:at];
		return shapes;
	}];
	if ([[self currentButton] shapeWithIdentifier:shapeIdentifier] != nil)
		self.shapeIdentifier = shapeIdentifier;
	[self reloadAll];
}

- (IBAction)addShape:(id)sender
{
	[self commitPendingEdit];
	TSLaTeXPanelButton *button = [self currentButton];
	if (button == nil || ![self canChange]) {
		NSBeep();
		return;
	}
	TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:@"" defaultCommand:nil pictureName:nil];
	NSString *after = [self currentShape].identifier;
	[self changeShapes:^NSArray<TSLaTeXPanelShape *> *(TSLaTeXPanelButton *current) {
		NSMutableArray<TSLaTeXPanelShape *> *shapes = [current.shapes mutableCopy];
		TSLaTeXPanelShape *chosen = after != nil ? [current shapeWithIdentifier:after] : nil;
		[shapes insertObject:shape atIndex:chosen != nil ? [shapes indexOfObject:chosen] + 1 : [shapes count]];
		return shapes;
	}];
	if ([[self currentButton] shapeWithIdentifier:shape.identifier] != nil)
		self.shapeIdentifier = shape.identifier;
	[self reloadAll];
	[self focusCommand];
}

- (IBAction)removeShape:(id)sender
{
	NSString *button = self.buttonIdentifier, *shape = [self currentShape].identifier;
	[self commitPendingEdit];
	if (button == nil || shape == nil || [[self currentButton].shapes count] < 2
		|| [self writing:^TSLaTeXPanelStoreWrite *{ return [self.store removeShape:shape ofButton:button]; }] == nil) {
		NSBeep();
		return;
	}
	self.shapeIdentifier = nil;
	[self reloadAll];
}

- (void)moveShapeAtIndex:(NSUInteger)from toIndex:(NSUInteger)to
{
	NSArray<TSLaTeXPanelShape *> *shapes = [self currentButton].shapes;
	NSString *moved = from < [shapes count] ? shapes[from].identifier : nil;
	[self commitPendingEdit];
	if (moved == nil || ![self canChange]) {
		NSBeep();
		return;
	}
	[self changeShapes:^NSArray<TSLaTeXPanelShape *> *(TSLaTeXPanelButton *current) {
		TSLaTeXPanelShape *shape = [current shapeWithIdentifier:moved];
		if (shape == nil || to >= [current.shapes count])
			return nil;
		NSMutableArray *list = [current.shapes mutableCopy];
		[list removeObject:shape];
		[list insertObject:shape atIndex:to];
		return list;
	}];
	self.shapeIdentifier = moved;
	[self reloadAll];
}

- (void)focusCommand
{
	NSWindow *window = self.view.window;
	if (window != nil && self.commandField.enabled)
		[window makeFirstResponder:self.commandField];
}

#pragma mark Buttons

- (BOOL)addButtonAtTag:(NSInteger)tag
{
	[self commitPendingEdit];
	NSString *group = self.group;
	__block TSLaTeXPanelButton *made = nil;
	if ([self writing:^TSLaTeXPanelStoreWrite *{ return [self.store addButtonAtTag:tag inGroup:group button:&made]; }] == nil || made == nil) {
		NSBeep();
		return NO;
	}
	[self setGroup:group buttonIdentifier:made.identifier];
	[self focusCommand];
	return YES;
}

- (void)moveButton:(NSString *)identifier toTag:(NSInteger)tag
{
	[self commitPendingEdit];
	if ([self writing:^TSLaTeXPanelStoreWrite *{ return [self.store moveButton:identifier toTag:tag]; }] == nil)
		NSBeep();
	[self reloadAll];
}

- (void)swapButton:(NSString *)identifier withButton:(NSString *)other
{
	[self commitPendingEdit];
	if ([self writing:^TSLaTeXPanelStoreWrite *{ return [self.store swapButton:identifier withButton:other]; }] == nil)
		NSBeep();
	[self reloadAll];
}

// The name of a button in the confirmations: the title of the shape it shows.
- (NSString *)confirmationNameOf:(TSLaTeXPanelButton *)button
{
	TSLaTeXPanelShape *shape = button.displayedShape ?: button.shapes.firstObject;
	NSString *name = shape != nil ? [self titleOfShape:shape] : [self titleOf:button];
	return [name length] ? name : [self titleOf:button];
}

- (IBAction)resetOrDeleteButton:(id)sender
{
	[self commitPendingEdit];
	TSLaTeXPanelButton *button = [self currentButton];
	NSString *identifier = button.identifier;
	if (button == nil) {
		NSBeep();
		return;
	}
	BOOL custom = TSLaTeXPanelIsUserIdentifier(identifier);
	// A custom button with nothing written in it, its items not shown too, has nothing to lose.
	if (custom && [self.store isBlankToDelete:identifier]) {
		[self deleteButton:identifier];
		return;
	}
	NSAlert *alert = [[NSAlert alloc] init];
	NSString *name = [self confirmationNameOf:button];
	if (custom) {
		alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"Delete the button “%@”?", @"Settings › LaTeX Panel: asks before deleting a custom button"), name];
		[alert addButtonWithTitle:NSLocalizedString(@"Delete", @"Delete")];
	} else {
		alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"Restore the button “%@” to its default?", @"Settings › LaTeX Panel: asks before putting a button back as TeXShop comes with it"), name];
		[alert addButtonWithTitle:NSLocalizedString(@"Restore Default", @"Restore Default")];
	}
	alert.informativeText = NSLocalizedString(@"You can’t undo this action.", @"Settings › LaTeX Panel: below the question before deleting or restoring a button");
	[alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"Cancel")];
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	self.alertPresenter(alert, ^(NSModalResponse response) {
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane == nil || response != NSAlertFirstButtonReturn || !TSLaTeXPanelIdentifiersMatch(pane.buttonIdentifier, identifier))
			return;
		if (custom)
			[pane deleteButton:identifier];
		else
			[pane resetButton:identifier];
	});
}

// Asked already: what the stored value has for the button and the panel does not show goes too (kept in the backups).
- (void)deleteButton:(NSString *)identifier
{
	TSLaTeXPanelStore *store = self.store;
	if ([self writing:^TSLaTeXPanelStoreWrite *{ return [store deleteButton:identifier]; }] == nil) {
		TSLaTeXPanelReplacement *replacement = [store replacementDeletingButton:identifier];
		if (replacement == nil || [self commitReplacement:replacement] != TSLaTeXPanelCommitResultCommitted) {
			NSBeep();
			return;
		}
	}
	[self setGroup:self.group buttonIdentifier:nil];
}

- (void)resetButton:(NSString *)identifier
{
	TSLaTeXPanelStore *store = self.store;
	if ([self writing:^TSLaTeXPanelStoreWrite *{ return [store resetButton:identifier]; }] == nil) {
		TSLaTeXPanelReplacement *replacement = [store replacementResettingButton:identifier];
		if (replacement == nil || [self commitReplacement:replacement] != TSLaTeXPanelCommitResultCommitted) {
			NSBeep();
			return;
		}
	}
	self.shapeIdentifier = nil;
	[self reloadAll];
}

- (TSLaTeXPanelCommitResult)commitReplacement:(TSLaTeXPanelReplacement *)replacement
{
	self.writing++;
	TSLaTeXPanelCommitResult result = [self.store commitReplacement:replacement backupURL:NULL write:NULL];
	self.writing--;
	return result;
}

#pragma mark The user's page

// The pages TeXShop comes with, by their file names.
- (NSArray<NSURL *> *)includedPages
{
	NSURL *folder = [[NSBundle mainBundle] URLForResource:@"Pages" withExtension:nil subdirectory:@"LaTeXPanel"];
	NSArray<NSURL *> *files = folder != nil ? [[NSFileManager defaultManager] contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil
		options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL] : nil;
	NSPredicate *json = [NSPredicate predicateWithFormat:@"pathExtension ==[c] 'json'"];
	return [[files ?: @[] filteredArrayUsingPredicate:json] sortedArrayUsingComparator:^(NSURL *a, NSURL *b) {
		return [a.lastPathComponent ?: @"" localizedStandardCompare:b.lastPathComponent ?: @""];
	}];
}

- (void)menuNeedsUpdate:(NSMenu *)menu
{
	while ([menu numberOfItems] > 1)
		[menu removeItemAtIndex:1];
	BOOL change = [self.store canChangePlacedButtons], filled = [[self.store placedButtonsOfGroup:TSLaTeXPanelGroupUser] count] > 0;
	NSMenuItem *(^add)(NSMenu *, NSString *, SEL, BOOL) = ^(NSMenu *to, NSString *title, SEL action, BOOL enabled) {
		NSMenuItem *item = [to addItemWithTitle:title action:action keyEquivalent:@""];
		item.target = self;
		item.enabled = enabled;
		return item;
	};
	NSMenu *load = [[NSMenu alloc] initWithTitle:@""];
	load.autoenablesItems = NO;
	for (NSURL *file in [self includedPages])
		add(load, [file.lastPathComponent stringByDeletingPathExtension], @selector(loadIncludedPage:), change).representedObject = file;
	if ([load numberOfItems])
		[load addItem:[NSMenuItem separatorItem]];
	add(load, NSLocalizedString(@"From File…", @"Settings › LaTeX Panel: loads the user's page from a file"), @selector(loadPageFromFile:), change);
	[menu addItemWithTitle:NSLocalizedString(@"Load", @"Settings › LaTeX Panel: the submenu of the pages to load") action:nil keyEquivalent:@""].submenu = load;
	add(menu, NSLocalizedString(@"Export…", @"Settings › LaTeX Panel: exports the user's page"), @selector(exportPage:), filled);
	[menu addItem:[NSMenuItem separatorItem]];
	add(menu, NSLocalizedString(@"Rename Tab…", @"Settings › LaTeX Panel: renames the tab of the user's page"), @selector(renamePage:), change);
	add(menu, NSLocalizedString(@"Clear Page…", @"Settings › LaTeX Panel: deletes every button of the user's page"), @selector(clearPage:), change && self.store.userPageOccupied);
}

- (NSString *)pageTitle
{
	return [self.store titleOfGroup:TSLaTeXPanelGroupUser language:[self language]];
}

// The undo manager of the window, for an operation on the page.
- (nullable NSUndoManager *)undoManagerForPage
{
	NSWindow *window = self.view.window;
	NSUndoManager *undo = window.undoManager;
	// Text with an undo of its own (the trial text, after Test) must not take the ⌘Z meant for the page.
	if (undo != nil && window.firstResponder.undoManager != undo)
		[window makeFirstResponder:nil];
	self.pageUndoManager = undo;
	return undo;
}

// Makes a change to the page that can be undone, and shows the page.
- (nullable TSLaTeXPanelStoreWrite *)changePage:(TSLaTeXPanelStoreWrite *_Nullable (^)(void))make
{
	// What was changed elsewhere and not told of yet is not a part of this change.
	[self.store takeInStoredValue];
	self.changingPage++;
	TSLaTeXPanelStoreWrite *write = [self writing:make];
	self.changingPage--;
	self.pageContents = self.store.userPageContents;
	return write;
}

// The page was changed otherwise: loading or clearing cannot be undone over it, nor can a title be put back in place of
// another one. A title given to the tab can still be undone after its buttons are edited.
- (void)followChangesOfPageWithOrigin:(TSLaTeXPanelChangeOrigin)origin
{
	if (self.changingPage > 0 || self.pageUndoManager == nil)
		return;
	NSDictionary *before = self.pageContents, *now = self.store.userPageContents;
	if (before == nil)
		return;
	BOOL replacedAll = origin == TSLaTeXPanelChangeOriginReplacement;
	if (!replacedAll && TSLaTeXPanelPropertyListsEqual(before, now))
		return;
	NSMutableDictionary *titled = [before mutableCopy];
	titled[@"Placed"] = now[@"Placed"];
	self.pageContents = now;
	BOOL keepsTitles = !replacedAll && TSLaTeXPanelPropertyListsEqual(titled, now);
	if (self.replacementTarget != nil)
		[self.pageUndoManager removeAllActionsWithTarget:self.replacementTarget];
	self.replacementTarget = nil;
	for (NSNumber *number in [self.titleTargets allKeys]) {
		NSObject *target = self.titleTargets[number];
		if (target == nil || (keepsTitles && [number integerValue] == self.pageNumber))
			continue;
		[self.pageUndoManager removeAllActionsWithTarget:target];
		[self.titleTargets removeObjectForKey:number];
	}
}

// Undo and redo put back the whole page, its title too.
- (void)registerUndoOfPage:(nullable NSDictionary *)previous number:(NSInteger)number name:(NSString *)name
{
	NSUndoManager *undo = [self undoManagerForPage];
	NSDictionary *expected = self.pageContents;
	if (previous == nil || expected == nil || undo == nil)
		return;
	NSDictionary *stored = previous;
	NSObject *target = self.replacementTarget ?: [[NSObject alloc] init];
	self.replacementTarget = target;
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	[undo registerUndoWithTarget:target handler:^(NSObject *ignored) {
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane == nil)
			return;
		[pane commitPendingEdit];
		__block NSDictionary *before = nil;
		if ([pane changePage:^{ return [pane.store restoreUserPage:stored expecting:expected previous:&before]; }] != nil) {
			NSInteger undone = pane.pageNumber;
			pane.pageNumber = number;
			[pane registerUndoOfPage:before number:undone name:name];
		}
		else
			NSBeep();
		[pane setGroup:TSLaTeXPanelGroupUser buttonIdentifier:nil];
	}];
	[undo setActionName:name];
}

// Puts a page (nil: an empty one) in place of the user's, asking first when something would be deleted. A page changed
// since it was asked about is asked about again.
- (void)replacePage:(nullable TSLaTeXPanelPage *)page name:(NSString *)name question:(NSString *)question button:(NSString *)button
{
	[self.store takeInStoredValue];
	// A button added and left empty goes now: brought back by undo, it would be dropped at once, as an edit.
	[self dropBlankButtonsBut:nil];
	[self reloadAll];
	NSDictionary *asked = self.store.userPageContents;
	BOOL occupied = self.store.userPageOccupied;
	if (page == nil && !occupied)
		return;
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	void (^replace)(void) = ^{
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane == nil)
			return;
		__block NSDictionary *previous = nil;
		if ([pane changePage:^{ return [pane.store replaceUserPage:page expecting:asked previous:&previous]; }] != nil) {
			NSInteger replaced = pane.pageNumber;
			pane.pageNumber = ++pane.lastPageNumber;
			[pane registerUndoOfPage:previous number:replaced name:name];
		}
		else if (!TSLaTeXPanelPropertyListsEqual(asked, pane.store.userPageContents)) {
			[pane replacePage:page name:name question:question button:button];
			return;
		}
		else
			NSBeep();
		[pane setGroup:TSLaTeXPanelGroupUser buttonIdentifier:nil];
	};
	if (occupied)
		[self askThen:replace question:[NSString stringWithFormat:question, [self pageTitle]] button:button];
	else
		replace();
}

// Undo and redo put back the title alone, whatever was done to the buttons since.
- (void)renamePageTo:(NSString *)title
{
	NSString *old = [self pageTitle];
	if ([self changePage:^{ return [self.store renameUserPage:title]; }] != nil) {
		NSUndoManager *undo = [self undoManagerForPage];
		if (self.titleTargets == nil)
			self.titleTargets = [NSMutableDictionary dictionary];
		NSObject *target = self.titleTargets[@(self.pageNumber)] ?: [[NSObject alloc] init];
		self.titleTargets[@(self.pageNumber)] = target;
		__weak TSLaTeXPanelPaneController *weakSelf = self;
		[undo registerUndoWithTarget:target handler:^(NSObject *ignored) { [weakSelf renamePageTo:old]; }];
		[undo setActionName:NSLocalizedString(@"Rename Tab", @"Settings › LaTeX Panel: undo of renaming the tab")];
	}
	else
		NSBeep();
	[self reloadAll];
}

- (void)askThen:(void (^)(void))act question:(NSString *)question button:(NSString *)button
{
	NSAlert *alert = [[NSAlert alloc] init];
	alert.messageText = question;
	[alert addButtonWithTitle:button];
	[alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"Cancel")];
	self.alertPresenter(alert, ^(NSModalResponse response) {
		if (response == NSAlertFirstButtonReturn)
			act();
	});
}

- (void)loadPageAtURL:(NSURL *)url included:(BOOL)included
{
	[self commitPendingEdit];
	TSLaTeXPanelCatalog *catalog = self.store.catalog;
	NSError *error = nil;
	NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&error];
	TSLaTeXPanelPage *page = data != nil ? [[TSLaTeXPanelPage alloc] initWithJSONData:data group:TSLaTeXPanelGroupUser rows:[catalog rowsOfGroup:TSLaTeXPanelGroupUser]
																			  columns:[catalog columnsOfGroup:TSLaTeXPanelGroupUser] error:&error] : nil;
	if (page == nil) {
		NSAlert *alert = [[NSAlert alloc] init];
		alert.alertStyle = NSAlertStyleWarning;
		alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"“%@” could not be loaded.", @"Settings › LaTeX Panel: a file of a page that cannot be read"), url.lastPathComponent];
		if (![error.domain isEqualToString:TSLaTeXPanelPageErrorDomain])
			alert.informativeText = error.localizedDescription ?: @"";
		else if (error.code == TSLaTeXPanelPageErrorNewer)
			alert.informativeText = NSLocalizedString(@"The file was exported by a newer version of TeXShop.", @"Settings › LaTeX Panel: a file of a page of a newer version");
		else
			alert.informativeText = NSLocalizedString(@"The file is damaged or is not a page of the LaTeX Panel.", @"Settings › LaTeX Panel: a file that is not a page");
		self.alertPresenter(alert, ^(NSModalResponse response) {});
		return;
	}
	if (included)
		page = [page pageByTranslating:^(NSString *text) { return [[NSBundle mainBundle] localizedStringForKey:text value:text table:@"LaTeXPanelPages"]; }];
	NSString *name = NSLocalizedString(@"Load Page", @"Settings › LaTeX Panel: undo of loading a page");
	[self replacePage:page name:name question:NSLocalizedString(@"Overwrite the existing “%@” tab?", @"Settings › LaTeX Panel: asks before loading a page over the user's")
			   button:NSLocalizedString(@"Overwrite", @"Settings › LaTeX Panel: the button that loads a page over the user's")];
}

- (void)loadIncludedPage:(NSMenuItem *)sender
{
	[self loadPageAtURL:sender.representedObject included:YES];
}

- (void)loadPageFromFile:(id)sender
{
	NSWindow *window = self.view.window;
	if (window == nil)
		return;
	NSOpenPanel *panel = [NSOpenPanel openPanel];
	panel.allowedContentTypes = @[UTTypeJSON];
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	[panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
		NSURL *url = panel.URL;
		if (response == NSModalResponseOK && url != nil)
			dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf loadPageAtURL:url included:NO]; });
	}];
}

- (void)exportPage:(id)sender
{
	NSWindow *window = self.view.window;
	if (window == nil)
		return;
	[self commitPendingEdit];
	NSSavePanel *panel = [NSSavePanel savePanel];
	panel.allowedContentTypes = @[UTTypeJSON];
	panel.nameFieldStringValue = [self pageTitle];
	NSData *data = self.store.userPage.JSONData;
	[panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
		NSURL *url = panel.URL;
		NSError *error = nil;
		if (response == NSModalResponseOK && url != nil && ![data writeToURL:url options:NSDataWritingAtomic error:&error] && error != nil)
			dispatch_async(dispatch_get_main_queue(), ^{ [NSApp presentError:error]; });
	}];
}

- (void)renamePage:(id)sender
{
	[self commitPendingEdit];
	NSAlert *alert = [[NSAlert alloc] init];
	alert.messageText = NSLocalizedString(@"Name of the Tab", @"Settings › LaTeX Panel: asks for the title of the tab of the user's page");
	NSTextField *field = [NSTextField textFieldWithString:[self pageTitle]];
	field.frame = NSMakeRect(0, 0, 230, 24);
	alert.accessoryView = field;
	[alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
	[alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"Cancel")];
	alert.window.initialFirstResponder = field;
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	self.alertPresenter(alert, ^(NSModalResponse response) {
		TSLaTeXPanelPaneController *pane = weakSelf;
		if (pane == nil || response != NSAlertFirstButtonReturn)
			return;
		NSString *title = [TSLaTeXPanelPage titleOnOneLine:field.stringValue];
		if (![title isEqualToString:[pane pageTitle]])
			[pane renamePageTo:title];
	});
}

- (void)clearPage:(id)sender
{
	[self commitPendingEdit];
	[self replacePage:nil name:NSLocalizedString(@"Clear Page", @"Settings › LaTeX Panel: undo of clearing the page")
			 question:NSLocalizedString(@"Delete all buttons of “%@”?", @"Settings › LaTeX Panel: asks before clearing the user's page")
			   button:NSLocalizedString(@"Delete", @"Delete")];
}

#pragma mark Test document, panel, help

- (void)insertShape:(nullable TSLaTeXPanelShape *)shape
{
	NSString *command = shape.command;
	if (![shape isUsable] || command == nil || ![self.testDocument insertSpecial:command undoActionName:NSLocalizedString(@"LaTeX Panel", @"LaTeX Panel")])
		NSBeep();
}

- (void)resetTestDocument
{
	[self.testDocument resetText];
}

- (IBAction)testShape:(id)sender
{
	[self commitPendingEdit];
	[self insertShape:[self currentShape]];
}

- (void)testClickedShape:(id)sender
{
	if ([self.shapeTable clickedRow] < 0 || ![self.testButton isEnabled])
		return;
	[self testShape:sender];
}

// Open now: hidden by a Preview in front, the panel is shown again by the button.
- (BOOL)panelShown
{
	return TSLaTeXPanelLayout.panelOpen;
}

- (void)updatePanelButton
{
	self.panelButton.title = [self panelShown] ? [self hidePanelTitle] : [self showPanelTitle];
}

- (void)panelVisibilityDidChange:(NSNotification *)notification
{
	if ([self isViewLoaded])
		[self updatePanelButton];
}

- (IBAction)togglePanel:(id)sender
{
	[self commitPendingEdit];
	NSString *action = [self panelShown] ? @"hideLaTeXPanelFromSettings:" : @"showLaTeXPanelFromSettings:";
	[NSApp sendAction:NSSelectorFromString(action) to:nil from:self];
	[self updatePanelButton];
}

- (IBAction)showHelp:(id)sender
{
	[TSHelpAnchor openAnchor:@"latexpanel"];
}

#pragma mark Changes from elsewhere

- (void)storeDidChange:(NSNotification *)notification
{
	[self followChangesOfPageWithOrigin:(TSLaTeXPanelChangeOrigin)[notification.userInfo[TSLaTeXPanelChangeOriginKey] integerValue]];
	if (self.writing > 0 || ![self isViewLoaded])
		return;
	// The field being edited keeps what is typed; the rest shows the store.
	[self reloadAll];
}

#pragma mark The list of shapes

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
	return (NSInteger)[[self currentButton].shapes count];
}

- (NSView *)centered:(NSView *)view height:(CGFloat)height inset:(CGFloat)inset
{
	NSView *holder = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 26)];
	view.translatesAutoresizingMaskIntoConstraints = NO;
	[holder addSubview:view];
	[NSLayoutConstraint activateConstraints:@[[view.leadingAnchor constraintEqualToAnchor:holder.leadingAnchor constant:inset],
		[view.trailingAnchor constraintLessThanOrEqualToAnchor:holder.trailingAnchor constant:-2],
		[view.centerYAnchor constraintEqualToAnchor:holder.centerYAnchor]]];
	if (height > 0)
		[view.heightAnchor constraintEqualToConstant:height].active = YES;
	return holder;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
	TSLaTeXPanelButton *button = [self currentButton];
	if (row < 0 || row >= (NSInteger)[button.shapes count])
		return nil;
	TSLaTeXPanelShape *shape = button.shapes[(NSUInteger)row];
	NSString *identifier = column.identifier;
	if ([identifier isEqualToString:TSFrontColumn]) {
		NSButton *radio = [NSButton radioButtonWithTitle:@"" target:self action:@selector(frontClicked:)];
		radio.state = [shape.identifier isEqualToString:button.displayedShape.identifier ?: @""] ? NSControlStateValueOn : NSControlStateValueOff;
		radio.enabled = [shape isUsable] && [self canChange];
		radio.accessibilityLabel = [self titleOfShape:shape];
		return [self centered:radio height:0 inset:9];
	}
	if ([identifier isEqualToString:TSDisplayColumn]) {
		NSImage *picture = [TSLaTeXPanelPictures pictureNamed:shape.shownPictureName];
		if (picture != nil) {
			NSImageView *image = [NSImageView imageViewWithImage:picture];
			image.imageScaling = NSImageScaleProportionallyDown;
			image.accessibilityLabel = [self titleOfShape:shape];
			[image.widthAnchor constraintEqualToConstant:MAX(0, MIN(picture.size.width, column.width - 6))].active = YES;
			return [self centered:image height:22 inset:2];
		}
		NSTextField *title = [NSTextField labelWithString:[self titleOfShape:shape]];
		title.lineBreakMode = NSLineBreakByTruncatingTail;
		title.allowsExpansionToolTips = YES;
		if (![self hasOwnTitle:shape])
			title.textColor = [NSColor secondaryLabelColor];
		[title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
		return [self centered:title height:0 inset:2];
	}
	NSTextField *content = [NSTextField labelWithAttributedString:[TSKeyBindingsController displayStringForOutput:shape.command font:[TSKeyBindingsController outputFont]]];
	content.lineBreakMode = NSLineBreakByTruncatingTail;
	content.maximumNumberOfLines = 1;
	content.usesSingleLineMode = YES;
	content.cell.wraps = NO;
	// Shortened in a narrow column, shown whole on hover.
	content.allowsExpansionToolTips = YES;
	[content setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	return [self centered:content height:0 inset:2];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
	if (self.syncing || notification.object != self.shapeTable)
		return;
	NSInteger row = [self.shapeTable selectedRow];
	NSArray<TSLaTeXPanelShape *> *shapes = [self currentButton].shapes;
	if (row >= 0 && row < (NSInteger)[shapes count])
		[self selectShape:shapes[(NSUInteger)row].identifier];
}

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row
{
	if (![self canChange])
		return nil;
	NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
	[item setString:[@(row) stringValue] forType:TSShapeRowType];
	return item;
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
	   proposedDropOperation:(NSTableViewDropOperation)operation
{
	if ([info draggingSource] != tableView)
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

- (void)grid:(TSLaTeXPanelButtonGrid *)grid addButtonAtTag:(NSInteger)tag
{
	[self addButtonAtTag:tag];
}

- (void)grid:(TSLaTeXPanelButtonGrid *)grid moveButton:(NSString *)identifier toTag:(NSInteger)tag
{
	[self moveButton:identifier toTag:tag];
}

- (void)grid:(TSLaTeXPanelButtonGrid *)grid swapButton:(NSString *)identifier withButton:(NSString *)other
{
	[self swapButton:identifier withButton:other];
}

// A double click tries the button in the test document, as the panel would insert it.
- (void)grid:(TSLaTeXPanelButtonGrid *)grid insertButton:(NSString *)identifier
{
	[self selectButton:identifier];
	[self insertShape:[self currentButton].displayedShape];
}

// The chevron: the shapes of the button, the one chosen goes to the front; the test document is left as it is.
- (void)grid:(TSLaTeXPanelButtonGrid *)grid showShapesOfButton:(NSString *)identifier below:(NSRect)cellFrame
{
	TSLaTeXPanelButton *button = [self shownButton:identifier inGroup:self.group];
	if (button == nil)
		return;
	self.menuButton = identifier;
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
	menu.autoenablesItems = NO;
	for (TSLaTeXPanelShape *shape in button.usableShapes) {
		NSMenuItem *item = [menu addItemWithTitle:@"" action:@selector(chooseFromMenu:) keyEquivalent:@""];
		item.target = self;
		item.representedObject = shape.identifier;
		item.state = [shape.identifier isEqualToString:button.displayedShape.identifier ?: @""] ? NSControlStateValueOn : NSControlStateValueOff;
		// As the panel's menu shows it.
		[TSLaTeXPanelPictures setTitle:[self.store.catalog nameOfShape:shape language:[self language]] picture:shape.shownPictureName
								 usage:[self.store.catalog usageOfShape:shape language:[self language]] ofMenuItem:item];
	}
	[menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(cellFrame), NSMaxY(cellFrame) + 2) inView:grid];
}

- (void)chooseFromMenu:(NSMenuItem *)sender
{
	NSString *identifier = self.menuButton, *shape = sender.representedObject;
	if (identifier == nil || ![shape isKindOfClass:[NSString class]])
		return;
	if (!TSLaTeXPanelIdentifiersMatch(identifier, self.buttonIdentifier))
		[self selectButton:identifier];
	[self chooseShape:shape];
}

- (NSArray<NSAccessibilityCustomAction *> *)grid:(TSLaTeXPanelButtonGrid *)grid accessibilityActionsOfButton:(NSString *)identifier
{
	return [self accessibilityActionsOfButton:identifier];
}

// VoiceOver's ways to what the pointer does to a button: Restore Default… or Delete Button…, and a move to each empty
// place of its page a custom button can go to (the drag).
- (NSArray<NSAccessibilityCustomAction *> *)accessibilityActionsOfButton:(NSString *)identifier
{
	TSLaTeXPanelStore *store = self.store;
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:identifier];
	if (button == nil || store.readOnly)
		return @[];
	NSMutableArray<NSAccessibilityCustomAction *> *actions = [NSMutableArray array];
	__weak TSLaTeXPanelPaneController *weakSelf = self;
	BOOL user = TSLaTeXPanelIsUserIdentifier(identifier);
	if (user ? [store canDeleteButton:identifier] : [store isButtonContentChanged:identifier] && [store canChangeButton:identifier]) {
		NSString *name = user ? NSLocalizedString(@"Delete Button…", @"Settings › LaTeX Panel: deletes the custom button chosen")
			: NSLocalizedString(@"Restore Default…", @"Settings › LaTeX Panel: puts the button chosen back as TeXShop comes with it");
		[actions addObject:[[NSAccessibilityCustomAction alloc] initWithName:name handler:^BOOL{
			TSLaTeXPanelPaneController *pane = weakSelf;
			if (pane == nil || [pane.store buttonWithIdentifier:identifier] == nil)
				return NO;
			[pane showGroup:[pane.store buttonWithIdentifier:identifier].group button:identifier];
			[pane resetOrDeleteButton:nil];
			return YES;
		}]];
	}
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
