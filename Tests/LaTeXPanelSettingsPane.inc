// Settings › LaTeX Panel itself (TSLaTeXPanelPaneController), included by LaTeXPanelPane.m: the buttons moved and
// swapped by dragging, a button added at an empty place, a blank custom button deleted with no question, the removed
// default shapes put back where they were, Title and Icon, the content field's tokens, the sheet of icons and the test
// document.

static NSUInteger AlertsShown;
static NSString *LastAlertText;

static TSLaTeXPanelPaneController *MakeCountingPane(TSLaTeXPanelStore *store, NSUserDefaults *defaults, NSModalResponse answer, NSWindow **out)
{
	TSLaTeXPanelPaneController *pane = MakePane(store, defaults, out);
	pane.language = @"en";
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) {
		AlertsShown++;
		LastAlertText = [NSString stringWithFormat:@"%@|%@|%@", alert.messageText, alert.informativeText, [alert.buttons valueForKey:@"title"]];
		completion(answer);
	};
	return pane;
}

// A delegate that makes the cells again whenever a button is chosen, moved or swapped, as the pane does when its
// stored value changes (audit 1-4).
@interface GridRemaker : NSObject <TSLaTeXPanelButtonGridDelegate>
@property NSMutableArray *places;
@property NSUInteger menus, swaps;
@end

@implementation GridRemaker
- (void)remake:(TSLaTeXPanelButtonGrid *)grid
{
	[grid showItems:self.places rows:1 columns:3 cellSize:NSMakeSize(60, 40) fixedWidth:NO];
}
- (void)grid:(TSLaTeXPanelButtonGrid *)grid didChooseButton:(NSString *)identifier { [self remake:grid]; }
- (void)grid:(TSLaTeXPanelButtonGrid *)grid addButtonAtTag:(NSInteger)tag {}
- (void)grid:(TSLaTeXPanelButtonGrid *)grid moveButton:(NSString *)identifier toTag:(NSInteger)tag { [self remake:grid]; }
- (void)grid:(TSLaTeXPanelButtonGrid *)grid swapButton:(NSString *)identifier withButton:(NSString *)other
{
	self.swaps++;
	[self.places exchangeObjectAtIndex:0 withObjectAtIndex:1];
	[self remake:grid];
}
- (void)grid:(TSLaTeXPanelButtonGrid *)grid showShapesOfButton:(NSString *)identifier below:(NSRect)cellFrame { self.menus++; }
@end

static NSEvent *GridMouse(NSEventType type, TSLaTeXPanelButtonGrid *grid, NSPoint point)
{
	return [NSEvent mouseEventWithType:type location:[grid convertPoint:point toView:nil] modifierFlags:0 timestamp:0
						  windowNumber:grid.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}

// Audit 1-4: from mouseDown:, the first click on the chevron of a button not chosen opens its shapes, and a drag that
// swaps two buttons leaves only the cells made again.
static void CheckGridMouse(void)
{
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	window.releasedWhenClosed = NO;
	TSLaTeXPanelButtonGrid *grid = [[TSLaTeXPanelButtonGrid alloc] initWithFrame:NSMakeRect(0, 0, 200, 40)];
	[window.contentView addSubview:grid];
	GridRemaker *remaker = [GridRemaker new];
	remaker.places = [@[[[TSLaTeXPanelGridItem alloc] initWithIdentifier:@"one" title:@"one" pictureName:nil accessibilityLabel:@"one" help:nil changed:NO
														  userButton:YES movable:YES shapeCount:2 listedShapeCount:2 enabled:YES],
						[[TSLaTeXPanelGridItem alloc] initWithIdentifier:@"two" title:@"two" pictureName:nil accessibilityLabel:@"two" help:nil changed:NO
														  userButton:YES movable:YES shapeCount:1 listedShapeCount:1 enabled:YES], @7] mutableCopy];
	grid.delegate = remaker;
	[remaker remake:grid];
	TSLaTeXPanelGridCell *one = [grid cellOfButton:@"one"];
	NSRect chevron = ((NSRect (*)(id, SEL))objc_msgSend)(one, NSSelectorFromString(@"chevronRect"));
	NSPoint inChevron = [grid convertPoint:NSMakePoint(NSMidX(chevron), NSMidY(chevron)) fromView:one];
	[grid mouseDown:GridMouse(NSEventTypeLeftMouseDown, grid, inChevron)];
	Check(remaker.menus == 1 && [grid.selectedIdentifier isEqual:@"one"], [NSString stringWithFormat:@"the first click on the chevron of a button not chosen opens its shapes (%lu)", (unsigned long)remaker.menus]);
	// Dragged from the second onto the first: swapped, and only the cells made again are in the grid.
	NSRect from = [grid cellOfButton:@"two"].frame, to = [grid cellOfButton:@"one"].frame;
	[NSApp postEvent:GridMouse(NSEventTypeLeftMouseDragged, grid, NSMakePoint(NSMidX(to), NSMidY(to))) atStart:NO];
	[NSApp postEvent:GridMouse(NSEventTypeLeftMouseUp, grid, NSMakePoint(NSMidX(to), NSMidY(to))) atStart:NO];
	[grid mouseDown:GridMouse(NSEventTypeLeftMouseDown, grid, NSMakePoint(NSMidX(from) - 10, NSMidY(from)))];
	Check(remaker.swaps == 1 && grid.subviews.count == grid.cells.count && [grid cellOfButton:@"two"].frame.origin.x == 0,
		  [NSString stringWithFormat:@"a drag that swaps leaves only the cells made again (%lu swaps, %lu views, %lu cells)", (unsigned long)remaker.swaps,
		   (unsigned long)grid.subviews.count, (unsigned long)grid.cells.count]);
	[window close];
}

static void CheckSettingsPaneGrid(void)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelStore *store = MakeStore(defaults);
	NSWindow *window = nil;
	TSLaTeXPanelPaneController *pane = MakeCountingPane(store, defaults, NSAlertFirstButtonReturn, &window);
	[pane showGroup:@"Customized" button:nil];

	// An empty place clicked adds a custom button there, chosen, its content field ready.
	TSLaTeXPanelGridCell *empty = [pane.grid cellOfEmptyTag:20];
	NSUInteger emptyPlaces = pane.grid.emptyPlaceCount;
	Check(empty != nil && emptyPlaces > 2, [NSString stringWithFormat:@"the page of custom buttons has empty places (%lu)", (unsigned long)emptyPlaces]);
	[pane.grid clickCell:empty];
	TSLaTeXPanelButton *first = [store placedButtonOfTag:20 inGroup:@"Customized"];
	Check(first != nil && TSLaTeXPanelIsUserIdentifier(first.identifier) && [pane.buttonIdentifier isEqual:first.identifier]
		  && [pane.grid.selectedIdentifier isEqual:first.identifier] && pane.grid.emptyPlaceCount == emptyPlaces - 1 && pane.commandField.enabled,
		  [NSString stringWithFormat:@"a click on an empty place adds a custom button there and chooses it (%@)", pane.buttonIdentifier]);
	TSLaTeXPanelGridCell *addedCell = [pane.grid cellOfButton:first.identifier];
	Check(addedCell.item.userButton, @"the added button is drawn as a custom one");

	// Blank: deleted with no question.
	AlertsShown = 0;
	[pane resetOrDeleteButton:nil];
	Check(AlertsShown == 0 && [store placedButtonOfTag:20 inGroup:@"Customized"] == nil && pane.buttonIdentifier == nil,
		  [NSString stringWithFormat:@"a blank custom button is deleted with no question (%lu alerts)", (unsigned long)AlertsShown]);

	// Blank and left for another button: deleted, so that empty places tried do not fill with empty buttons; one with
	// something written stays.
	Check([pane addButtonAtTag:20] && [pane addButtonAtTag:21], @"buttons added at places 20 and 21");
	Check([store placedButtonOfTag:20 inGroup:@"Customized"] == nil && [store placedButtonOfTag:21 inGroup:@"Customized"] != nil,
		  @"a blank custom button left for a new one is deleted");
	[pane.grid clickCell:[pane.grid cellOfButton:@"Customized.0"]];
	Check([store placedButtonOfTag:21 inGroup:@"Customized"] == nil && [pane.buttonIdentifier isEqual:@"Customized.0"],
		  @"a blank custom button left for a built-in one is deleted");
	[pane addButtonAtTag:22];
	[pane typeCommand:@"\\kept"];
	NSString *written = pane.buttonIdentifier;
	[pane addButtonAtTag:23];
	[pane showGroup:@"Symbols" button:nil];
	Check([[store placedButtonOfTag:22 inGroup:@"Customized"].identifier isEqual:written] && [store placedButtonOfTag:23 inGroup:@"Customized"] == nil,
		  @"one with something written stays; a blank one left for another page goes");
	[pane showGroup:@"Customized" button:written];
	[pane resetOrDeleteButton:nil];
	Check([store placedButtonOfTag:22 inGroup:@"Customized"] == nil, @"the button written in is deleted again");
	[pane showGroup:@"Customized" button:nil];

	// Two buttons with content: one dragged to an empty place moves, onto the other swaps them.
	Check([pane addButtonAtTag:20], @"a button added at place 20");
	[pane typeCommand:@"\\first"];
	NSString *a = pane.buttonIdentifier;
	Check([pane addButtonAtTag:21], @"a button added at place 21");
	[pane typeCommand:@"\\second"];
	NSString *b = pane.buttonIdentifier;
	Check([CommandOf(store, a, [store buttonWithIdentifier:a].shapes.firstObject.identifier) isEqual:@"\\first"]
		  && [[store buttonWithIdentifier:b].displayedShape.command isEqual:@"\\second"], @"what is typed is saved at once");
	[pane.grid dragCell:[pane.grid cellOfButton:a] onto:[pane.grid cellOfEmptyTag:25]];
	Check([[store placedButtonOfTag:25 inGroup:@"Customized"].identifier isEqual:a] && [store placedButtonOfTag:20 inGroup:@"Customized"] == nil,
		  @"a custom button dragged to an empty place moves there");
	[pane.grid dragCell:[pane.grid cellOfButton:a] onto:[pane.grid cellOfButton:b]];
	Check([[store placedButtonOfTag:21 inGroup:@"Customized"].identifier isEqual:a] && [[store placedButtonOfTag:25 inGroup:@"Customized"].identifier isEqual:b],
		  @"a custom button dragged onto another swaps them");
	// Built-in buttons stay where they are, dragged or dragged onto.
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	TSLaTeXPanelGridCell *builtIn = [pane.grid cellOfButton:@"Symbols.42"];
	id before = store.storedValue;
	[pane.grid dragCell:builtIn onto:[pane.grid cellOfButton:@"Symbols.20"]];
	Check(builtIn != nil && !builtIn.item.userButton && (store.storedValue == before || [store.storedValue isEqual:before]),
		  @"a built-in button does not move");

	// VoiceOver: Delete Button… and a move to each empty place of a custom button's page; none for a built-in one as it came.
	NSArray<NSString *> *actionNames = [[pane accessibilityActionsOfButton:a] valueForKey:@"name"];
	NSUInteger moves = 0;
	for (NSString *name in actionNames)
		moves += [name hasPrefix:@"Move to Row "];
	Check([actionNames.firstObject isEqual:@"Delete Button…"] && moves > 2 && [pane accessibilityActionsOfButton:@"Symbols.20"].count == 0,
		  [NSString stringWithFormat:@"VoiceOver's actions of a custom button (%@)", actionNames]);
	// The dot of a built-in button goes by its content, not by the shape it shows; the help of a cell is told.
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane chooseShape:@"Symbols.42/varnothing"];
	BOOL chosenOnly = [pane.grid cellOfButton:@"Symbols.42"].item.changed;
	[pane typeCommand:@"\\varnothing changed"];
	BOOL contentChanged = [pane.grid cellOfButton:@"Symbols.42"].item.changed;
	Check(!chosenOnly && contentChanged, [NSString stringWithFormat:@"the dot of a built-in button: a shape chosen %d, its content changed %d", chosenOnly, contentChanged]);
	Check([pane.grid cellOfButton:@"Symbols.42"].accessibilityHelp.length > 0, @"a cell tells its help");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[store addButtonAtTag:25 inGroup:@"Customized" button:NULL];
	a = [store placedButtonOfTag:25 inGroup:@"Customized"].identifier;
	[store modifyButton:a using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *one) { return [one buttonWithCommand:@"\\first" ofShape:one.shapes.firstObject.identifier]; }];

	// The pages named in the pane's language.
	TSLaTeXPanelPaneController *japanese = [[TSLaTeXPanelPaneController alloc] initWithStore:store defaults:defaults];
	japanese.language = @"ja";
	(void)japanese.view;
	NSString *firstGroup = japanese.groupsOfChoosers[0][0];
	Check([[japanese.groupChoosers[0] labelForSegment:0] isEqual:[Catalog titleOfGroup:firstGroup language:@"ja"]]
		  && ![[japanese.groupChoosers[0] labelForSegment:0] isEqual:[Catalog titleOfGroup:firstGroup language:@"en"]],
		  [NSString stringWithFormat:@"the pages are named in the pane's language (%@)", [japanese.groupChoosers[0] labelForSegment:0]]);

	// A custom button with content: asked first, as the mockup words it; Cancel keeps it, Delete deletes it.
	[pane showGroup:@"Customized" button:a];
	TSLaTeXPanelPaneController *cancelling = MakeCountingPane(store, defaults, NSAlertSecondButtonReturn, NULL);
	[cancelling showGroup:@"Customized" button:a];
	AlertsShown = 0;
	[cancelling resetOrDeleteButton:nil];
	Check(AlertsShown == 1 && [store buttonWithIdentifier:a] != nil && [LastAlertText hasPrefix:@"Delete the button “\\first”?|You can’t undo this action.|"]
		  && [LastAlertText containsString:@"Delete"] && [LastAlertText containsString:@"Cancel"],
		  [NSString stringWithFormat:@"a custom button with content: asked, and Cancel keeps it (%@)", LastAlertText]);
	Check([pane.bottomButton.title isEqual:@"Delete Button…"], [NSString stringWithFormat:@"the bottom button of a custom button (%@)", pane.bottomButton.title]);
	AlertsShown = 0;
	[pane resetOrDeleteButton:nil];
	Check(AlertsShown == 1 && [store buttonWithIdentifier:a] == nil, @"Delete deletes it");

	// A built-in button: Restore Default…, asked.
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane selectShape:@"Symbols.42/emptyset"];
	[pane typeCommand:@"\\changed"];
	Check([pane.bottomButton.title isEqual:@"Restore Default…"] && [CommandOf(store, @"Symbols.42", @"Symbols.42/emptyset") isEqual:@"\\changed"],
		  [NSString stringWithFormat:@"the bottom button of a built-in button (%@)", pane.bottomButton.title]);
	AlertsShown = 0;
	[pane resetOrDeleteButton:nil];
	Check(AlertsShown == 1 && [LastAlertText hasPrefix:@"Restore the button “"] && [LastAlertText containsString:@"Restore Default"]
		  && ![store isButtonContentChanged:@"Symbols.42"],
		  [NSString stringWithFormat:@"Restore Default… asks and puts the button back (%@)", LastAlertText]);

	// The search dims what does not match, by content or by title, and counts per page.
	[pane setSearchText:@"varnothing"];
	Check([pane.grid.matchingIdentifiers containsObject:@"Symbols.42"] && ![pane.grid.matchingIdentifiers containsObject:@"Symbols.20"],
		  [NSString stringWithFormat:@"the search keeps the buttons whose content matches (%@)", pane.grid.matchingIdentifiers]);
	BOOL counted = NO;
	for (NSSegmentedControl *chooser in pane.groupChoosers)
		for (NSInteger i = 0; i < chooser.segmentCount; i++)
			counted = counted || [[chooser labelForSegment:i] hasSuffix:@"(1)"];
	Check(counted, @"a page with a match shows how many");
	[pane setSearchText:@""];
	Check(pane.grid.matchingIdentifiers == nil, @"no search: nothing dimmed");
	// Found by a content its title does not show.
	[pane showGroup:@"Customized" button:nil];
	Check([pane addButtonAtTag:22], @"a button added at place 22");
	[pane typeCommand:@"\\zzqcontent"];
	[pane typeTitle:@"Shown"];
	NSString *titled = pane.buttonIdentifier;
	[pane setSearchText:@"zzqcontent"];
	Check([pane.grid.matchingIdentifiers containsObject:titled], [NSString stringWithFormat:@"the search finds a button by a content its title does not show (%@)", pane.grid.matchingIdentifiers]);
	[pane setSearchText:@""];

	[window close];
}

static void CheckSettingsPaneShapes(void)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelStore *store = MakeStore(defaults);
	NSWindow *window = nil;
	TSLaTeXPanelPaneController *pane = MakeCountingPane(store, defaults, NSAlertFirstButtonReturn, &window);

	// Removed default shapes: offered in the menu of +, one by one, and put back where they were.
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	NSArray<NSString *> *original = [[store buttonWithIdentifier:@"Symbols.42"].shapes valueForKey:@"identifier"];
	Check(pane.removedDefaultShapes.count == 0 && [[pane addShapeMenu].itemArray.lastObject.title isEqual:@"No Removed Default Shapes"],
		  @"nothing removed: the menu of + says so");
	[pane selectShape:original.firstObject];
	[pane removeShape:nil];
	NSArray<NSString *> *removed = [pane.removedDefaultShapes valueForKey:@"identifier"];
	NSMenu *menu = [pane addShapeMenu];
	Check([removed isEqual:@[original.firstObject]] && [store buttonWithIdentifier:@"Symbols.42"].shapes.count == original.count - 1
		  && [[menu itemAtIndex:0].title isEqual:@"New Shape"] && [[menu itemAtIndex:2].title isEqual:@"Restore Removed Default Shape"]
		  && [[menu itemAtIndex:3].representedObject isEqual:original.firstObject],
		  [NSString stringWithFormat:@"a removed shape is offered back in the menu of + (%@)", [menu.itemArray valueForKey:@"title"]]);
	[pane restoreShape:original.firstObject];
	Check([[[store buttonWithIdentifier:@"Symbols.42"].shapes valueForKey:@"identifier"] isEqual:original] && pane.removedDefaultShapes.count == 0,
		  @"put back, the shape is where it was");
	// A shape in the middle of three goes back to the middle, not last.
	TSLaTeXPanelButton *three = nil;
	for (NSString *group in Catalog.groups)
		for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:group])
			if (three == nil && button.shapes.count >= 3)
				three = button;
	NSArray<NSString *> *threeShapes = [three.shapes valueForKey:@"identifier"];
	[pane showGroup:three.group button:three.identifier];
	[pane selectShape:threeShapes[1]];
	[pane removeShape:nil];
	[pane restoreShape:threeShapes[1]];
	Check(three != nil && [[[store buttonWithIdentifier:three.identifier].shapes valueForKey:@"identifier"] isEqual:threeShapes],
		  [NSString stringWithFormat:@"the middle shape of %@ put back in the middle", three.identifier]);
	// A custom button has no such menu items: no removed default shapes.
	[pane showGroup:@"Customized" button:nil];
	[pane addButtonAtTag:20];
	Check(pane.removedDefaultShapes.count == 0, @"a custom button has no removed default shapes");
	[pane addShape:nil];
	Check([store buttonWithIdentifier:pane.buttonIdentifier].shapes.count == 2, @"+ adds a shape to a custom button");
	[pane removeShape:nil];
	Check([store buttonWithIdentifier:pane.buttonIdentifier].shapes.count == 1, @"− removes it");
	[pane removeShape:nil];
	Check([store buttonWithIdentifier:pane.buttonIdentifier].shapes.count == 1, @"the last shape stays");

	// The content field: the marks as tokens, and back as the marks.
	NSString *marked = @"\\frac{#SEL#}{#INS#}#PASTE#\n\t•";
	[pane typeCommand:marked];
	NSString *custom = pane.buttonIdentifier;
	Check([pane.commandText isEqual:marked] && [[store buttonWithIdentifier:custom].displayedShape.command isEqual:marked],
		  [NSString stringWithFormat:@"the content field gives back the marks it shows as tokens (%@)", pane.commandText]);
	Check([pane.commandField.attributedStringValue containsAttachmentsInRange:NSMakeRange(0, pane.commandField.attributedStringValue.length)],
		  @"the marks are shown as tokens");
	Check(pane.insertButton.menu.numberOfItems >= 7, [NSString stringWithFormat:@"Insert has the marks (%ld)", (long)pane.insertButton.menu.numberOfItems]);

	// Title and Icon.
	[pane typeCommand:@"\\alpha "];
	Check(pane.titleRadio.state == NSControlStateValueOn && !pane.titleField.hidden && pane.iconButton.hidden,
		  @"a shape with no icon: Title, with the title field");
	__block NSUInteger sheets = 0;
	__block NSString *preselected = nil;
	pane.iconSheetPresenter = ^(TSLaTeXPanelIconPicker *picker) {
		sheets++;
		preselected = picker.grid.selectedName;
		[picker showKind:TSLaTeXPanelIconKindSymbols];
		[picker.grid clickName:@"sf:star" count:1];
		[picker choose:nil];
	};
	[pane showIcon:nil];
	TSLaTeXPanelShape *shown = [store buttonWithIdentifier:custom].displayedShape;
	Check(sheets == 1 && preselected != nil && [shown.iconName isEqual:@"sf:star"] && !shown.prefersTitle
		  && pane.iconRadio.state == NSControlStateValueOn && pane.titleField.hidden && !pane.iconButton.hidden,
		  [NSString stringWithFormat:@"Icon with no icon opens the sheet at once, on the picture of the same content (%@), and takes what is chosen (%@)", preselected, shown.iconName]);
	[pane showTitle:nil];
	shown = [store buttonWithIdentifier:custom].displayedShape;
	Check(sheets == 1 && shown.prefersTitle && [shown.iconName isEqual:@"sf:star"] && !pane.titleField.hidden && pane.iconButton.hidden,
		  @"Title keeps the icon and shows the title");
	[pane showIcon:nil];
	Check(sheets == 1 && ![store buttonWithIdentifier:custom].displayedShape.prefersTitle, @"Icon with an icon opens no sheet");
	pane.iconSheetPresenter = ^(TSLaTeXPanelIconPicker *picker) { sheets++; [picker cancel:nil]; };
	[pane chooseIcon:nil];
	Check(sheets == 2 && [[store buttonWithIdentifier:custom].displayedShape.iconName isEqual:@"sf:star"], @"Cancel keeps the icon");
	[pane typeTitle:@"Alpha"];
	[pane typeUsage:@"Greek alpha"];
	shown = [store buttonWithIdentifier:custom].displayedShape;
	Check([shown.title isEqual:@"Alpha"] && [shown.usage isEqual:@"Greek alpha"], @"title and description saved as typed");

	// The test document: Test inserts the shape chosen in the list, as a source window does.
	[pane.testDocument resetText];
	NSString *text = [pane.testDocument.textView.string copy];
	[pane testShape:nil];
	Check(![pane.testDocument.textView.string isEqual:text] && [pane.testDocument.textView.string containsString:@"\\alpha "],
		  @"Test inserts into the test document, at its selection");
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane selectShape:@"Symbols.42/varnothing"];
	[pane.testDocument resetText];
	[pane testShape:nil];
	Check([pane.testDocument.textView.string containsString:@"\\varnothing"] && pane.testButton.enabled, @"Test inserts the shape chosen in the list");
	// A shape chosen with the chevron of a button goes to the front of the button, and the test document is left as it is.
	[pane.testDocument resetText];
	text = [pane.testDocument.textView.string copy];
	[pane setValue:@"Symbols.42" forKey:@"menuButton"];
	NSMenuItem *chevronItem = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
	chevronItem.representedObject = @"Symbols.42/emptyset";
	[pane performSelector:@selector(chooseFromMenu:) withObject:chevronItem];
	Check([pane.testDocument.textView.string isEqual:text] && [[store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier isEqual:@"Symbols.42/emptyset"],
		  [NSString stringWithFormat:@"a shape chosen with the chevron: shown first, nothing inserted (%@)", [store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier]);
	// Audit 1-5: an empty shape chosen: Test cannot be pressed, and inserts nothing, not the shape shown on the panel.
	[pane showGroup:@"Customized" button:custom];
	[pane addShape:nil];
	[pane.testDocument resetText];
	text = [pane.testDocument.textView.string copy];
	[pane testShape:nil];
	Check(!pane.testButton.enabled && [pane.testDocument.textView.string isEqual:text],
		  [NSString stringWithFormat:@"an empty shape chosen: Test off, nothing inserted (%d)", pane.testButton.enabled]);
	[pane typeCommand:@"\\beta "];
	Check(pane.testButton.enabled, @"something typed in it: Test on");
	// Audit 1-7: the numbers the search finds follow what is typed.
	[pane setSearchText:@"qqqxyz"];
	[pane typeTitle:@"qqqxyz"];
	BOOL counted = NO;
	for (NSSegmentedControl *chooser in pane.groupChoosers)
		for (NSInteger i = 0; i < chooser.segmentCount; i++)
			counted = counted || [[chooser labelForSegment:i] hasSuffix:@"(1)"];
	Check(counted && [pane.grid.matchingIdentifiers containsObject:custom], @"a title typed that the search has: its page counts it at once");
	[pane setSearchText:@""];
	[window close];
}

static void CheckSettingsPaneIconPicker(void)
{
	TSLaTeXPanelIconPicker *picker = [[TSLaTeXPanelIconPicker alloc] initWithCatalog:Catalog language:@"en"];
	NSUInteger templates = 0;
	for (NSString *name in picker.latexNames)
		templates += [name hasPrefix:@"tpl-"];
	BOOL lettersApart = picker.letterNames.count > 40 && ![picker.latexNames firstObjectCommonWithArray:picker.letterNames];
	Check(templates == 49 && picker.symbolNames.count == 135 && picker.latexNames.count > 100 && lettersApart,
		  [NSString stringWithFormat:@"the sheet: panel pictures, 49 templates, the letters apart, 135 symbols (%lu, %lu, %lu, %lu)", (unsigned long)picker.latexNames.count, (unsigned long)templates,
		   (unsigned long)picker.letterNames.count, (unsigned long)picker.symbolNames.count]);
	NSString *alpha = [picker pictureMatchingCommand:@"\\alpha"];
	[picker prepareWithIcon:nil command:@" \\alpha "];
	Check(alpha != nil && [picker.grid.selectedName isEqual:alpha] && picker.kind == TSLaTeXPanelIconKindLetters && picker.searchField.stringValue.length == 0
		  && [picker.grid.shownNames containsObject:alpha],
		  [NSString stringWithFormat:@"opened for \\alpha, Letters shows the picture of \\alpha chosen (%@)", picker.grid.selectedName]);
	[picker prepareWithIcon:@"sf:star" command:@"\\alpha"];
	Check([picker.grid.selectedName isEqual:@"sf:star"] && picker.kind == TSLaTeXPanelIconKindSymbols, @"opened with a symbol, Symbols shows it chosen");
	[picker setFilter:@"star"];
	BOOL allStars = picker.grid.shownNames.count > 0;
	for (NSString *name in picker.grid.shownNames)
		allStars = allStars && [[[picker filterTextsOfName:name] componentsJoinedByString:@" "] localizedCaseInsensitiveContainsString:@"star"];
	Check(allStars && picker.grid.shownNames.count < picker.symbolNames.count, @"the filter keeps the icons whose names match");
	// Audit 1-8: the star chosen, LaTeX shown: Choose cannot be pressed and takes nothing; back in Symbols it can.
	Check(picker.chooseButton.enabled, @"the icon chosen shown: Choose on");
	[picker showKind:TSLaTeXPanelIconKindLaTeX];
	__block NSString *taken = @"unset";
	picker.completion = ^(NSString *icon) { taken = icon; };
	[picker choose:nil];
	Check(!picker.chooseButton.enabled && [taken isEqual:@"unset"] && [picker.grid.selectedName isEqual:@"sf:star"],
		  [NSString stringWithFormat:@"the icon chosen not shown: Choose off, nothing taken (%@)", taken]);
	[picker showKind:TSLaTeXPanelIconKindSymbols];
	[picker setFilter:@"zzzznothing"];
	Check(!picker.chooseButton.enabled, @"the icon chosen filtered out: Choose off");
	[picker setFilter:@"star"];
	Check(picker.chooseButton.enabled, @"shown again: Choose on");
	picker.completion = nil;
	[picker showKind:TSLaTeXPanelIconKindLaTeX];
	[picker setFilter:@"\\sqrt"];
	Check(picker.grid.shownNames.count > 0 && picker.grid.shownNames.count < picker.latexNames.count, @"the filter finds LaTeX pictures by content");
	[picker setFilter:@"zzzznothing"];
	Check(picker.grid.shownNames.count == 0, @"nothing matches: nothing shown");
	__block NSString *result = @"unset";
	picker.completion = ^(NSString *icon) { result = icon; };
	[picker setFilter:@""];
	[picker.grid clickName:picker.grid.shownNames.firstObject count:2];
	Check([result isEqual:picker.latexNames.firstObject], [NSString stringWithFormat:@"a double click chooses (%@)", result]);
	result = @"unset";
	picker.completion = ^(NSString *icon) { result = icon; };
	[picker cancel:nil];
	Check(result == nil, @"Cancel gives nothing");
	// Tooltips are asked of the grid itself.
	NSRect frame = [picker.grid frameOfName:picker.grid.shownNames.firstObject];
	NSString *tip = [picker.grid view:picker.grid stringForToolTip:0 point:NSMakePoint(NSMidX(frame), NSMidY(frame)) userData:NULL];
	Check(tip.length > 0, [NSString stringWithFormat:@"an icon's tooltip (%@)", tip]);
}

// What the store keeps safe through the pane: the stored value of a button reset kept in the backups when the panel
// does not show all of it, the repeats of a deleted custom button deleted with it, no write into a Buttons that is not
// a dictionary, the settings search by the buttons as TeXShop comes with them, a page found shown, and the cells sized
// again for another screen.
static void CheckSettingsPaneKeeping(void)
{
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	TSLaTeXPanelStore *store = MakeStore(defaults);
	NSWindow *window = nil;
	TSLaTeXPanelPaneController *pane = MakeCountingPane(store, defaults, NSAlertFirstButtonReturn, &window);
	NSMutableDictionary *values = defaults.values;

	// Restore Default… of a button whose stored value has a repeat the panel does not show: kept in the backups.
	NSString *mine = @"u:00000000-0000-0000-0002-0000000000b1";
	values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, Shape(mine, @"\\u"),
		@{@"ID": mine, @"Command": @"backup literal", @"FutureStyle": @"keep"}]}}};
	[store takeInStoredValue];
	NSString *backups = store.backupFolder.path;
	NSUInteger backupsBefore = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:backups error:NULL] count];
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane resetOrDeleteButton:nil];
	Check(![store hasStoredEntryForButton:@"Symbols.42"] && [[NSFileManager.defaultManager contentsOfDirectoryAtPath:backups error:NULL] count] == backupsBefore + 1,
		  @"Restore Default… of a button with a repeat not shown keeps the stored value in the backups");

	// A custom button stored twice: deleted, both go.
	NSString *user = @"u:00000000-0000-0000-0000-0000000000aa";
	values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Placed": @{@"Greek.30": @{@"ID": user, @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-0000000000aa", @"\\x")]},
		@"Greek.31": @{@"ID": user, @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-0000000000ab", @"\\y")]}}};
	[store takeInStoredValue];
	[pane showGroup:@"Greek" button:user];
	[pane resetOrDeleteButton:nil];
	Check([values[TSLaTeXPanelButtonsKey][@"Placed"] count] == 0, [NSString stringWithFormat:@"a deleted custom button takes its repeat with it (%@)", values[TSLaTeXPanelButtonsKey][@"Placed"]]);
	// Audit 1-3: the one shown has nothing in it, its repeat has: asked first, not deleted at once.
	values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Placed": @{@"Greek.30": @{@"ID": user, @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-0000000000aa", @"")]},
		@"Greek.31": @{@"ID": user, @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-0000000000ab", @"valuable")]}}};
	[store takeInStoredValue];
	TSLaTeXPanelPaneController *keeping = MakeCountingPane(store, defaults, NSAlertSecondButtonReturn, NULL);
	[keeping showGroup:@"Greek" button:user];
	AlertsShown = 0;
	[keeping resetOrDeleteButton:nil];
	Check(AlertsShown == 1 && [values[TSLaTeXPanelButtonsKey][@"Placed"] count] == 2,
		  [NSString stringWithFormat:@"an empty custom button with something in its repeat is asked about first (%lu alerts)", (unsigned long)AlertsShown]);
	// Audit 1-1: a button kept with the name earlier versions gave it is found by that name; its title given later shows
	// and is found instead.
	values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Placed": @{@"Greek.30": @{@"ID": user, @"Title": @"OLDNAME", @"Shapes": @[Shape(@"u:00000000-0000-0000-0001-0000000000aa", @"\\x")]}}};
	[store takeInStoredValue];
	[pane showGroup:@"Greek" button:user];
	[pane setSearchText:@"OLDNAME"];
	BOOL foundOld = [pane.grid.matchingIdentifiers containsObject:user];
	[pane setSearchText:@""];
	[pane typeTitle:@"NEWNAME"];
	[pane setSearchText:@"NEWNAME"];
	BOOL foundNew = [pane.grid.matchingIdentifiers containsObject:user];
	[pane setSearchText:@""];
	TSLaTeXPanelGridCell *named = [pane.grid cellOfButton:user];
	Check(foundOld && foundNew && [named.item.title isEqual:@"NEWNAME"] && values[TSLaTeXPanelButtonsKey][@"Placed"][@"Greek.30"][@"Title"] == nil,
		  [NSString stringWithFormat:@"a former name is found, and the title given later shows instead (%d %d %@)", foundOld, foundNew, named.item.title]);
	// A shape removed takes its repeats the panel does not show with it.
	values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @42}, Shape(@"Symbols.42/varnothing", @"\\vn")]}}};
	[store takeInStoredValue];
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane selectShape:@"Symbols.42/emptyset"];
	[pane removeShape:nil];
	NSArray *left = [values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"][@"Shapes"] valueForKey:@"ID"];
	Check(left.count > 0 && ![left containsObject:@"Symbols.42/emptyset"], [NSString stringWithFormat:@"a shape removed takes its repeat with it (%@)", left]);

	// Buttons that is not a dictionary: nothing written into it.
	values[TSLaTeXPanelButtonsKey] = @{@"Version": @1, @"Buttons": @42};
	[store takeInStoredValue];
	[pane showGroup:@"Symbols" button:@"Symbols.42"];
	[pane typeCommand:@"\\notwritten"];
	Check([values[TSLaTeXPanelButtonsKey][@"Buttons"] isEqual:@42], @"nothing is written into a Buttons that is not a dictionary");
	Check(![store modifyButton:@"Symbols.42" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) { return [b buttonWithChosenShapeIdentifier:@"Symbols.42/varnothing"]; }]
		  && [values[TSLaTeXPanelButtonsKey][@"Buttons"] isEqual:@42], @"the store writes nothing into a Buttons that is not a dictionary");

	// The settings search: never what the user wrote; a page found is shown.
	[values removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[pane showGroup:@"Customized" button:nil];
	[pane addButtonAtTag:20];
	[pane typeCommand:@"\\zzzownbutton"];
	[store modifyButton:@"Functions.0" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) {
		return [b buttonWithShapes:@[[[b.shapes.firstObject shapeWithTitle:@"Zzzowntitle"] shapeWithIconName:nil prefersTitle:YES]]]; }];
	BOOL own = NO;
	for (TSSettingsSearchEntry *entry in [pane settingsSearchEntries])
		own |= [[entry.text lowercaseString] containsString:@"zzzown"];
	Check(!own, @"the search of the whole settings does not find what the user wrote");
	Check([pane showSearchTarget:@"latexpanel.group.Greek"] && [pane.group isEqual:@"Greek"], @"a page found by the settings search is shown");

	// Another screen: the cells sized again for the pane's window, not for another window.
	[store modifyButton:@"Functions.0" using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *b) {
		return [[b buttonWithCommand:@"\\averyveryverylongoperatornameforthecheck" ofShape:@"Functions.0/sin"] buttonWithShapes:@[[b.shapes.firstObject shapeWithTitle:@"\\averyveryverylongoperatornameforthecheck"]]]; }];
	TSLaTeXPanelLayout.visibleFrameForChecks = [NSValue valueWithRect:NSMakeRect(0, 0, 1440, 900)];
	[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
	[pane showGroup:@"Customized" button:nil];
	CGFloat wide = NSWidth(pane.grid.cells.firstObject.frame);
	TSLaTeXPanelLayout.visibleFrameForChecks = [NSValue valueWithRect:NSMakeRect(0, 0, 640, 900)];
	[NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
	CGFloat narrow = NSWidth(pane.grid.cells.firstObject.frame);
	Check(wide > narrow, [NSString stringWithFormat:@"a narrower screen narrows the cells at once (%.0f to %.0f)", wide, narrow]);
	TSLaTeXPanelLayout.visibleFrameForChecks = [NSValue valueWithRect:NSMakeRect(0, 0, 1440, 900)];
	NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
	other.releasedWhenClosed = NO;
	[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeScreenNotification object:other];
	Check(NSWidth(pane.grid.cells.firstObject.frame) == narrow, @"another window changing its screen leaves the cells");
	[NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeScreenNotification object:window];
	Check(NSWidth(pane.grid.cells.firstObject.frame) == wide, @"the pane's window changing its screen sizes the cells again");
	TSLaTeXPanelLayout.visibleFrameForChecks = nil;

	// A picture named with nothing is no picture.
	TSLaTeXPanelGridItem *item = [[TSLaTeXPanelGridItem alloc] initWithIdentifier:@"x" title:@"x" pictureName:@"" accessibilityLabel:@"x" changed:NO shapeCount:1 enabled:YES];
	Check(item.pictureName == nil, @"an empty picture name is no picture");
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	[window close];
}

// A text whose undo is not the window's, as the trial text's.
@interface OwnUndoTextDelegate : NSObject <NSTextViewDelegate>
@property (nonatomic, readonly) NSUndoManager *manager;
@end

@implementation OwnUndoTextDelegate
- (instancetype)init
{
	if ((self = [super init]))
		_manager = [NSUndoManager new];
	return self;
}

- (NSUndoManager *)undoManagerForTextView:(NSTextView *)view
{
	return self.manager;
}
@end

// The user's page as a whole: its menu, loading a page TeXShop comes with and one of a file, the question before buttons
// are written over, files that cannot be loaded, renaming, emptying, and undo and redo of each.
static void CheckSettingsPaneUserPage(void)
{
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	TSLaTeXPanelStore *store = TSLaTeXPanelStore.sharedStore;
	[store takeInStoredValue];
	NSWindow *window = nil;
	TSLaTeXPanelPaneController *pane = MakeCountingPane(store, defaults, NSAlertFirstButtonReturn, &window);
	__block NSModalResponse answer = NSAlertFirstButtonReturn;
	__block NSString *typed = nil;
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) {
		AlertsShown++;
		LastAlertText = [NSString stringWithFormat:@"%@|%@|%@", alert.messageText, alert.informativeText, [[alert.buttons valueForKey:@"title"] componentsJoinedByString:@","]];
		if (typed != nil && [alert.accessoryView isKindOfClass:NSTextField.class])
			((NSTextField *)alert.accessoryView).stringValue = typed;
		completion(answer);
	};
	NSUndoManager *undo = window.undoManager;
	undo.groupsByEvent = NO;
	void (^doing)(void (^)(void)) = ^(void (^act)(void)) {
		[undo beginUndoGrouping];
		act();
		[undo endUndoGrouping];
	};
	NSPopUpButton *button = [pane valueForKey:@"pageButton"];
	[pane selectGroup:@"Customized"];
	Check(button.hidden, @"user page: no menu on the other pages");
	[pane selectGroup:@"User"];
	Check(!button.hidden, @"user page: the menu beside the tabs while the page is shown");
	NSArray<NSMenuItem *> *(^items)(void) = ^NSArray<NSMenuItem *> *{
		[button.menu.delegate menuNeedsUpdate:button.menu];
		return button.menu.itemArray;
	};
	NSArray<NSMenuItem *> *menu = items();
	Check(menu.count == 6 && menu[1].submenu.numberOfItems == 3 && [[menu[1].submenu itemAtIndex:0].title isEqual:@"plain TeX"] && menu[1].submenu.itemArray[1].separatorItem
		  && !menu[2].enabled && menu[3].separatorItem && menu[4].enabled && !menu[5].enabled,
		  @"user page: Load with the pages TeXShop comes with and From File…, Export…, Rename Tab…, Clear Page…; nothing to export or clear while it is empty");
	NSMenuItem *plain = [menu[1].submenu itemAtIndex:0];
	NSUInteger (^count)(void) = ^NSUInteger { return [store placedButtonsOfGroup:@"User"].count; };
	NSString *(^title)(void) = ^NSString *{ return [store titleOfGroup:@"User" language:@"en"]; };
	NSSegmentedControl *chooser = [[pane valueForKey:@"groupChoosers"] lastObject];
	AlertsShown = 0;
	doing(^{ [pane performSelector:NSSelectorFromString(@"loadIncludedPage:") withObject:plain]; });
	Check(AlertsShown == 0 && count() == 36 && [title() isEqual:@"plain TeX"] && [[chooser labelForSegment:4] isEqual:@"plain TeX"], @"user page: plain TeX loaded into the empty page without a question, its tab renamed");
	Check([[store placedButtonOfTag:0 inGroup:@"User"].displayedShape.usage isEqual:@"ボールド体"], @"user page: the descriptions of a page TeXShop comes with are translated");
	TSLaTeXPanelGridItem *item = ((id (*)(id, SEL, id))objc_msgSend)(pane, NSSelectorFromString(@"itemOf:"), [store placedButtonOfTag:0 inGroup:@"User"]);
	Check(!item.userButton && item.movable, @"user page: its buttons have no triangle and can be moved");
	menu = items();
	Check(menu[2].enabled && menu[5].enabled, @"user page: with buttons it can be exported and cleared");

	// A file of the user's: asked before the buttons there are written over, its descriptions as they are.
	NSURL *folder = [NSURL fileURLWithPath:Work], *file = [folder URLByAppendingPathComponent:@"mine.json"], *bad = [folder URLByAppendingPathComponent:@"bad.json"], *newer = [folder URLByAppendingPathComponent:@"newer.json"];
	NSString *format = @"{\"format\":\"TeXShop LaTeX Panel Page\",\"version\":%d,\"title\":\"Mine\",\"buttons\":[{\"row\":1,\"column\":2,\"shapes\":[{\"content\":\"\\\\mine\",\"description\":\"Bold\"}]}]}";
	[[NSString stringWithFormat:format, 1] writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
	[[NSString stringWithFormat:format, 2] writeToURL:newer atomically:YES encoding:NSUTF8StringEncoding error:NULL];
	[@"{" writeToURL:bad atomically:YES encoding:NSUTF8StringEncoding error:NULL];
	void (^load)(NSURL *) = ^(NSURL *url) {
		((void (*)(id, SEL, id, BOOL))objc_msgSend)(pane, NSSelectorFromString(@"loadPageAtURL:included:"), url, NO);
	};
	answer = NSAlertSecondButtonReturn;
	id before = [defaults objectForKey:TSLaTeXPanelButtonsKey];
	doing(^{ load(file); });
	Check(AlertsShown == 1 && [LastAlertText hasPrefix:@"Overwrite the existing “plain TeX” tab?|"] && [LastAlertText hasSuffix:@"|Overwrite,Cancel"] && [[defaults objectForKey:TSLaTeXPanelButtonsKey] isEqual:before],
		  [@"user page: asked before it is written over; Cancel leaves it: " stringByAppendingString:LastAlertText ?: @""]);
	answer = NSAlertFirstButtonReturn;
	for (NSURL *url in @[bad, newer, [folder URLByAppendingPathComponent:@"none.json"]]) {
		AlertsShown = 0;
		doing(^{ load(url); });
		Check(AlertsShown == 1 && [LastAlertText hasPrefix:[NSString stringWithFormat:@"“%@” could not be loaded.|", url.lastPathComponent]] && [LastAlertText containsString:@"newer version"] == (url == newer)
			  && [[defaults objectForKey:TSLaTeXPanelButtonsKey] isEqual:before], [@"user page: a file that cannot be loaded changes nothing: " stringByAppendingString:LastAlertText ?: @""]);
	}
	doing(^{ load(file); });
	Check(count() == 1 && [title() isEqual:@"Mine"] && [[store placedButtonOfTag:1 inGroup:@"User"].displayedShape.usage isEqual:@"Bold"], @"user page: the file in place of the page, its descriptions not translated");
	[undo undo];
	Check(count() == 36 && [title() isEqual:@"plain TeX"], @"user page: Undo puts back the page written over, with its title");
	[undo redo];
	Check(count() == 1 && [title() isEqual:@"Mine"], @"user page: Redo loads it again");

	// After Test the insertion point is in the trial text, which has an undo of its own.
	NSTextView *trial = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
	OwnUndoTextDelegate *own = [OwnUndoTextDelegate new];
	trial.allowsUndo = YES;
	trial.delegate = own;
	[pane.view addSubview:trial];
	Check([window makeFirstResponder:trial] && window.firstResponder.undoManager != undo, @"user page: (the text has an undo of its own)");
	typed = @"  Other ";
	doing(^{ [pane performSelector:NSSelectorFromString(@"renamePage:") withObject:nil]; });
	Check([title() isEqual:@"Other"] && [[chooser labelForSegment:4] isEqual:@"Other"] && count() == 1, @"user page: Rename Tab…");
	Check(window.firstResponder.undoManager == undo, @"user page: ⌘Z after an operation on the page is the page's, not the trial text's");
	[trial removeFromSuperview];
	[undo undo];
	Check([title() isEqual:@"Mine"] && [[chooser labelForSegment:4] isEqual:@"Mine"], @"user page: renaming undone");
	typed = @"";
	doing(^{ [pane performSelector:NSSelectorFromString(@"renamePage:") withObject:nil]; });
	Check([title() isEqual:@"Custom"], @"user page: with no name the tab has its first one");
	[undo undo];
	AlertsShown = 0;
	doing(^{ [pane performSelector:NSSelectorFromString(@"clearPage:") withObject:nil]; });
	Check(AlertsShown == 1 && [LastAlertText hasPrefix:@"Delete all buttons of “Mine”?|"] && count() == 0 && [title() isEqual:@"Custom"], @"user page: Clear Page… asks, and empties it");
	[undo undo];
	Check(count() == 1 && [title() isEqual:@"Mine"], @"user page: clearing undone, with its title");

	// Undo after the buttons were edited: a title comes back alone.
	void (^rename)(NSString *) = ^(NSString *to) {
		typed = to;
		doing(^{ [pane performSelector:NSSelectorFromString(@"renamePage:") withObject:nil]; });
	};
	NSArray<NSNumber *> *(^tags)(void) = ^NSArray<NSNumber *> *{ return [[store placedButtonsOfGroup:@"User"].allKeys sortedArrayUsingSelector:@selector(compare:)]; };
	NSString *first = [store placedButtonOfTag:1 inGroup:@"User"].identifier;
	rename(@"Named");
	[store addButtonAtTag:7 inGroup:@"User" button:NULL];
	[store moveButton:first toTag:2];
	[undo undo];
	Check([title() isEqual:@"Mine"] && [tags() isEqual:(@[@2, @7])], [NSString stringWithFormat:@"user page: undoing the title leaves the buttons added and moved since: %@", tags()]);
	[store addButtonAtTag:8 inGroup:@"User" button:NULL];
	[undo redo];
	Check([title() isEqual:@"Named"] && [tags() isEqual:(@[@2, @7, @8])], @"user page: so does redoing it");
	[undo removeAllActions];
	doing(^{ load(file); });
	[store addButtonAtTag:9 inGroup:@"User" button:NULL];
	rename(@"Named");
	[store commitReplacement:[store replacementResettingAll] backupURL:NULL write:NULL];
	Check(![undo canUndo] && count() == 0 && [title() isEqual:@"Custom"], @"user page: after Reset All nothing of the page is brought back");
	// What is stored in the page without being shown is asked about too, and what was asked about is what is written over.
	[defaults setObject:@{@"Version": @1, @"Placed": @{@"User.0": @{@"ID": @"bad", @"Shapes": @[@{@"Command": @"keep"}]}}} forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	AlertsShown = 0;
	answer = NSAlertSecondButtonReturn;
	doing(^{ load(file); });
	Check(AlertsShown == 1 && [defaults dictionaryForKey:TSLaTeXPanelButtonsKey][@"Placed"][@"User.0"] != nil && items()[5].enabled, @"user page: an item that is not shown is not written over without a question");
	answer = NSAlertFirstButtonReturn;
	doing(^{ load(file); });
	void (^presenter)(NSAlert *, void (^)(NSModalResponse)) = pane.alertPresenter;
	pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) {
		if (++AlertsShown == 1)
			[store moveButton:[store placedButtonOfTag:1 inGroup:@"User"].identifier toTag:20];
		completion(AlertsShown == 1 ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn);
	};
	AlertsShown = 0;
	doing(^{ load(file); });
	Check(AlertsShown == 2 && [tags() isEqual:(@[@20])], @"user page: a page changed during the question is asked about again");
	[store moveButton:[store placedButtonOfTag:20 inGroup:@"User"].identifier toTag:1];
	// So it is when the change has not been told of yet, for loading and for clearing.
	for (NSNumber *clears in @[@NO, @YES]) {
		pane.alertPresenter = ^(NSAlert *alert, void (^completion)(NSModalResponse)) {
			if (++AlertsShown == 1) {
				NSMutableDictionary *value = [[defaults dictionaryForKey:TSLaTeXPanelButtonsKey] mutableCopy], *placed = [value[@"Placed"] mutableCopy];
				placed[@"User.30"] = placed[@"User.1"];
				value[@"Placed"] = placed;
				[defaults setObject:value forKey:TSLaTeXPanelButtonsKey];
			}
			completion(AlertsShown == 1 ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn);
		};
		AlertsShown = 0;
		doing(^{
			if ([clears boolValue])
				[pane performSelector:NSSelectorFromString(@"clearPage:") withObject:nil];
			else
				load(file);
		});
		Check(AlertsShown == 2 && [defaults dictionaryForKey:TSLaTeXPanelButtonsKey][@"Placed"][@"User.30"] != nil, [NSString stringWithFormat:@"user page: what was stored during the question is asked about too (%@)", clears]);
		NSMutableDictionary *value = [[defaults dictionaryForKey:TSLaTeXPanelButtonsKey] mutableCopy], *placed = [value[@"Placed"] mutableCopy];
		[placed removeObjectForKey:@"User.30"];
		value[@"Placed"] = placed;
		[defaults setObject:value forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
	}
	pane.alertPresenter = presenter;

	// Loading and clearing are undone after the page was edited, a title given in between too; redoing brings the edits back.
	for (NSNumber *clears in @[@NO, @YES]) {
		[undo removeAllActions];
		[store renameUserPage:@"Former"];
		NSDictionary *former = store.userPageContents;
		doing(^{
			if ([clears boolValue])
				[pane performSelector:NSSelectorFromString(@"clearPage:") withObject:nil];
			else
				load(file);
		});
		NSString *given = title();
		rename(@"Independent");
		NSMutableDictionary *value = [[defaults dictionaryForKey:TSLaTeXPanelButtonsKey] mutableCopy], *placed = [(value[@"Placed"] ?: @{}) mutableCopy];
		[placed removeObjectForKey:@"User.1"];
		placed[@"User.25"] = former[@"Placed"][@"User.1"];
		value[@"Placed"] = placed;
		[defaults setObject:value forKey:TSLaTeXPanelButtonsKey];
		[store takeInStoredValue];
		NSArray *kept = tags();
		[undo undo];
		Check([title() isEqual:given] && [tags() isEqual:kept], [NSString stringWithFormat:@"user page: the title undone alone after loading (%@, %@)", clears, title()]);
		[undo undo];
		Check(TSLaTeXPanelPropertyListsEqual(store.userPageContents, former), @"user page: the former page back although the new one was edited");
		[undo redo];
		Check([title() isEqual:given] && [tags() isEqual:kept], @"user page: and the edited one with redoing");
		[undo redo];
		Check([title() isEqual:@"Independent"] && [tags() isEqual:kept], @"user page: with its title");
		[undo undo];
		[undo undo];
	}
	// Settings shows another category: the pane is out of the window, its undo and redo are not lost, nor does Reset All
	// leave them.
	[undo removeAllActions];
	NSDictionary *atFirst = store.userPageContents;
	doing(^{ load(file); });
	NSString *only = [store placedButtonOfTag:1 inGroup:@"User"].identifier;
	[store moveButton:only toTag:12];
	NSDictionary *moved = store.userPageContents;
	NSView *shownPane = pane.view, *parent = shownPane.superview;
	BOOL isContent = window.contentView == shownPane;
	if (isContent)
		window.contentView = [[NSView alloc] initWithFrame:shownPane.frame];
	else
		[shownPane removeFromSuperview];
	Check(shownPane.window == nil, @"user page: (the pane out of the window)");
	[undo undo];
	Check(TSLaTeXPanelPropertyListsEqual(store.userPageContents, atFirst) && [undo canRedo], @"user page: undone while another category is shown");
	[undo redo];
	Check(TSLaTeXPanelPropertyListsEqual(store.userPageContents, moved), @"user page: and redone, the button where it was moved");
	[undo undo];
	id kept = [defaults objectForKey:TSLaTeXPanelButtonsKey];
	[store commitReplacement:[store replacementResettingAll] backupURL:NULL write:NULL];
	while ([undo canRedo])
		[undo redo];
	while ([undo canUndo])
		[undo undo];
	Check(count() == 0 && [title() isEqual:@"Custom"], @"user page: Reset All ends the undo while another category is shown");
	[defaults setObject:kept forKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
	if (isContent)
		window.contentView = shownPane;
	else
		[parent addSubview:shownPane];
	// A button just added is something too: asked about, and still there after Cancel.
	[store replaceUserPage:nil expecting:store.userPageContents previous:NULL];
	[store renameUserPage:@"Notes"];
	[store addButtonAtTag:3 inGroup:@"User" button:NULL];
	answer = NSAlertSecondButtonReturn;
	AlertsShown = 0;
	doing(^{ load(file); });
	Check(AlertsShown == 1 && [title() isEqual:@"Notes"] && [tags() isEqual:@[@3]], @"user page: a button just added is not written over without a question");
	answer = NSAlertFirstButtonReturn;
	doing(^{ [pane performSelector:NSSelectorFromString(@"clearPage:") withObject:nil]; });
	Check(AlertsShown == 2 && count() == 0 && [title() isEqual:@"Custom"], @"user page: cleared, its first title too");
	// Titles across a loading, all undone and redone in turn; Reset All leaves none of them, the page as it was or not.
	[undo removeAllActions];
	rename(@"First");
	doing(^{ load(file); });
	NSString *loaded = title();
	rename(@"Second");
	[undo undo];
	[undo undo];
	Check([title() isEqual:@"First"], @"user page: back to the title before loading");
	[undo redo];
	[undo redo];
	Check([title() isEqual:@"Second"], @"user page: and forth again");
	[undo undo];
	Check([title() isEqual:loaded], @"user page: the title loaded");
	[undo removeAllActions];
	doing(^{ [pane performSelector:NSSelectorFromString(@"clearPage:") withObject:nil]; });
	[undo removeAllActions];
	rename(@"Revived");
	rename(@"");
	[store commitReplacement:[store replacementResettingAll] backupURL:NULL write:NULL];
	while ([undo canUndo])
		[undo undo];
	Check([title() isEqual:@"Custom"], @"user page: Reset All ends the undo of a title although the page is as it was");
	doing(^{ load(file); });

	// A long title is shortened, the other tabs whole; the title itself stays.
	NSString *lengthy = [@"" stringByPaddingToLength:512 withString:@"W" startingAtIndex:0];
	[store renameUserPage:lengthy];
	Check(chooser.intrinsicContentSize.width <= NSWidth(chooser.frame) + 1 && [[chooser labelForSegment:4] hasSuffix:@"…"] && [[chooser toolTipForSegment:4] isEqual:lengthy]
		  && [title() isEqual:lengthy], [NSString stringWithFormat:@"user page: a long title does not take the room of the other tabs (%g in %g)", chooser.intrinsicContentSize.width, NSWidth(chooser.frame)]);
	[store renameUserPage:@"Mine"];
	// In every language the row fits in the narrowest window, while searching too: the names shortened, the counts whole.
	[window setContentSize:NSMakeSize(880, 770)];
	[window layoutIfNeeded];
	NSData *included = [NSData dataWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"plain TeX" withExtension:@"json" subdirectory:@"LaTeXPanel/Pages"]];
	[store replaceUserPage:[[TSLaTeXPanelPage alloc] initWithJSONData:included group:@"User" rows:6 columns:6 error:NULL] expecting:store.userPageContents previous:NULL];
	Check(count() == 36, @"user page: (all its places filled)");
	NSSearchField *search = [pane valueForKey:@"searchField"];
	NSString *language = pane.language;
	for (NSString *code in Catalog.languages)
		for (NSString *query in @[@"", @"\\"])
			for (NSString *name in @[@"plain TeX", lengthy, @""]) {
				pane.language = code;
				search.stringValue = query;
				[store renameUserPage:name];
				[pane performSelector:NSSelectorFromString(@"updateGroupLabels")];
				BOOL counted = YES;
				for (NSInteger segment = 0; segment < 5; segment++)
					counted = counted && (query.length == 0 || [[chooser labelForSegment:segment] hasSuffix:@")"]);
				Check(chooser.intrinsicContentSize.width <= NSWidth(chooser.frame) && counted, [NSString stringWithFormat:@"user page: the tabs fit in %@, searching “%@”: %g in %g, %@ … %@",
					code, query, chooser.intrinsicContentSize.width, NSWidth(chooser.frame), [chooser labelForSegment:1], [chooser labelForSegment:4]]);
			}
	pane.language = language;
	search.stringValue = @"";
	[store renameUserPage:@"Mine"];
	[pane performSelector:NSSelectorFromString(@"updateGroupLabels")];
	Check([[chooser labelForSegment:1] hasPrefix:@"Env"] && [chooser toolTipForSegment:1] == nil, @"user page: the names whole again");

	// The page keeps its five tabs whole in the narrowest window.
	[window setContentSize:NSMakeSize(880, 770)];
	[window layoutIfNeeded];
	Check(chooser.segmentCount == 5 && chooser.intrinsicContentSize.width <= NSWidth(chooser.frame) + 1 && NSMinX(button.frame) >= NSMaxX(chooser.frame),
		  [NSString stringWithFormat:@"user page: the five tabs fit in the narrowest window (%g in %g)", chooser.intrinsicContentSize.width, NSWidth(chooser.frame)]);
	[window close];
	[defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[store takeInStoredValue];
}

static void CheckSettingsPane(void)
{
	CheckGridMouse();
	CheckSettingsPaneGrid();
	CheckSettingsPaneShapes();
	CheckSettingsPaneIconPicker();
	CheckSettingsPaneKeeping();
	CheckSettingsPaneUserPage();
}
