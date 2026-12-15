#!/usr/bin/env python3
"""Settings › LaTeX Panel and the ways to it from the LaTeX Panel (LaTeXPanelPane.m), offscreen with defaults in
memory and the folders of a temporary home: the groups and buttons, the choice kept, the shapes, saving what is typed
(after a pause, before every change, once, and not when it is as saved), Undo and Redo of the pane and of its fields,
the read-only state, Export and Import, the search, 30 custom buttons at most, the marks as tokens; and from the panel,
saving what is typed before a button inserts, Edit Button… (failing while a sheet is open) and the gear. Stage 2:
the rows of groups in 12 languages against the layout file (LATEX_PANEL_LAYOUT), the dot and the triangle, the empty
places (add, move, delete, Undo, Placed), the tokens, Insert, the search of Placed and Aliases, what a shape is for,
and the actions of VoiceOver. Stage 3: the gear's button
(written only once inserted, found again by its ID, forgotten when gone), what Insert of one usable shape is for,
and the entries of the settings with buttons in empty places and past the 30 custom buttons.

  --mutations   also check that the checks find deliberate faults"""
from pathlib import Path
import importlib.util, json, os, subprocess, sys, tempfile
from source_tree import include_args, source_file
from panel_sources import DEFINE, panel_controller_sources, panel_environment
root = Path(__file__).resolve().parents[1]
# The layout file (--layout, else LATEX_PANEL_LAYOUT, else the one next to the repository): the order of the groups and
# their Japanese names, which the rows of the pane are checked against.
spec = importlib.util.spec_from_file_location('make_latexpanel_catalog', root / 'Tests/make-latexpanel-catalog.py')
make_catalog = importlib.util.module_from_spec(spec)
spec.loader.exec_module(make_catalog)
layout_file, _ = make_catalog.arguments(sys.argv[1:])
if not layout_file.exists():
    sys.exit('FAIL: no layout file at %s: pass --layout or set LATEX_PANEL_LAYOUT' % layout_file)
layout_groups = json.loads(layout_file.read_text(encoding='utf-8'))['Groups']
GROUPS = json.dumps({'Order': [g['Name'] for g in layout_groups], 'NameJa': {g['Name']: g['NameJa'] for g in layout_groups}}, ensure_ascii=False)
pane_source = source_file(root, 'TSLaTeXPanelPaneController.m')
panel_source = source_file(root, 'TSLaTeXPanelController.m')
store_source = source_file(root, 'TSLaTeXPanelStore.m')
grid_source = source_file(root, 'TSLaTeXPanelButtonGrid.m')
button_source = source_file(root, 'TSLaTeXPanelButton.m')
layout_source = source_file(root, 'TSLaTeXPanelLayout.m')
catalog_source = source_file(root, 'TSLaTeXPanelCatalog.m')
MUTATIONS = {
    'a save of what is saved clears the field': (pane_source, '		// As saved already: nothing is written, and the field keeps its own Undo and Redo.\n		self.committing = NO;\n',
                                                 '		self.committing = NO;\n		[[view undoManager] removeAllActions];\n'),
    'a move does not save what is typed first': (pane_source, '	NSString *moved = from < [[self currentButton].shapes count] ? [self currentButton].shapes[from].identifier : nil;\n	[self commitPendingEdit];\n',
                                                 '	NSString *moved = from < [[self currentButton].shapes count] ? [self currentButton].shapes[from].identifier : nil;\n'),
    'Redo goes to the pane while typing': (pane_source, '	if ([self fieldHasUnsavedInput:view]) {\n		// Typed and not saved: only the field\'s own Redo.',
                                           '	if (NO) {\n		// Typed and not saved: only the field\'s own Redo.'),
    'a duplicate not shown is put right by deleting the button or Reset All only': (store_source, 'repair:deletable ? TSLaTeXPanelRepairDeleteShape : custom', 'repair:NO ? TSLaTeXPanelRepairDeleteShape : custom'),
    'a duplicate not shown in a default button is put right by its reset': (store_source, 'custom ? TSLaTeXPanelRepairDeleteButton : TSLaTeXPanelRepairResetAll];', 'custom ? TSLaTeXPanelRepairDeleteButton : repair];'),
    'deleting a custom button keeps its duplicates': (store_source, '		return identifier == nil || ![gone containsObject:TSLaTeXPanelNormalizedIdentifier(identifier)];', '		return YES;'),
    'a change is written into a Buttons that is not a dictionary': (store_source, '	if (!TSContainerIsSound(current, key))\n		return nil;\n', ''),
    'Reset Button that removes a repeat asks nothing': (pane_source, '	if (replacement.lostUnknownItemCount > 0) {\n		__weak TSLaTeXPanelStore *weakStore', '	if (NO) {\n		__weak TSLaTeXPanelStore *weakStore'),
    'Reset Button keeps nothing in the backups': (store_source, '		return self.originalValue != nil && self.lostUnknownItemCount > 0;', '		return NO;'),
    'a place only Reset All puts right leaves the other advice': (pane_source, '	BOOL all = [repairs count] < [problems count] || [repairs containsObject:@(TSLaTeXPanelRepairResetAll)];', '	BOOL all = NO;'),
    'the command field ignores its own color': (pane_source, 'NSForegroundColorAttributeName: color ?: [NSColor textColor]}', 'NSForegroundColorAttributeName: [NSColor textColor]}'),
    'the corner is decided after saving': (panel_source, '	if (corner) {\n', '	if (corner && [button.usableShapes count] >= 2) {\n'),
    'an empty picture name is kept': (grid_source, '		_pictureName = [pictureName length] ? [pictureName copy] : nil;', '		_pictureName = [pictureName copy];'),
    'a right-click on a button left with no shape still has a menu': (panel_source, '	if (![button isUsable])\n		return;\n	TSLaTeXPanelShapeChoice', '	if (button == nil)\n		return;\n	TSLaTeXPanelShapeChoice'),
    'the settings search takes the buttons as shown': (pane_source, '		for (TSLaTeXPanelButton *button in [catalog defaultButtonsOfGroup:group]) {\n			NSString *target', '		for (TSLaTeXPanelButton *button in [self.store buttonsOfGroup:group]) {\n			NSString *target'),
    'a group found is not shown': (pane_source, '		return [self showGroup:[target substringFromIndex:[groupPrefix length]] button:nil];', '		return NO;'),
    'Show LaTeX Panel shows the panel whatever is in front': (panel_source, '	if (sourceInFront)\n		[self showWindow:self];', '	[self showWindow:self];'),
    'a Preview without a window controller is passed over': (panel_source, '		if (preview != Nil && [window isKindOfClass:preview])\n			return NO;\n', ''),
    'a window its document owns by the nib is passed over': (panel_source, '		if ([window respondsToSelector:@selector(document)] && [(id<TSLaTeXPanelDocumentWindow>)window document] != nil)\n			return NO;\n', ''),
    'a source window becoming key is not watched': (panel_source, '	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(textWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:window];', '	(void)window;'),
    'the grid tells the usable shapes': (grid_source, '(unsigned long)item.listedShapeCount]];', '(unsigned long)item.shapeCount]];'),
    'the grid tells no count below two': (grid_source, '	if (item.listedShapeCount == 1)\n', '	if (item.listedShapeCount < 2)\n		;\n	else if (item.listedShapeCount == 1)\n'),
    'the chevron drawn as its template': (grid_source, '			[tinted drawInRect:place fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];',
                                         '			(void)tinted; [chevron drawInRect:place fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.6 respectFlipped:YES hints:nil];'),
    'an action finds its button by the place it had': (panel_source, '	for (TSLaTeXPanelButton *now in [store buttonsOfGroup:group])\n		if (TSLaTeXPanelIdentifiersMatch(now.identifier, buttonIdentifier))\n			return now;\n	// A button',
                                                       '	NSArray<TSLaTeXPanelButton *> *first = [store buttonsOfGroup:group];\n	if ([first count] && TSLaTeXPanelIdentifiersMatch(first[0].identifier, buttonIdentifier))\n		return first[0];\n	// A button'),
    'a menu item saves nothing typed when used': (panel_source, '	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];\n	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelWillMakeMenuNotification object:self];\n	[store takeInStoredValue];\n	for (TSLaTeXPanelButton *now',
                                                  '	TSLaTeXPanelStore *store = [TSLaTeXPanelStore sharedStore];\n	if (![group isEqual:@"Symbols"]) [[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelWillMakeMenuNotification object:self];\n	[store takeInStoredValue];\n	for (TSLaTeXPanelButton *now'),
    'Insert of the menu inserts what it showed': (panel_source, '	[self insert:shape.command ofButton:choice.button];\n}\n\n// Edit Button, used',
                                                  '	[self insert:[item.title substringWithRange:NSMakeRange(8, [item.title length] - 9)] ofButton:choice.button];\n}\n\n// Edit Button, used'),
    'a shape of the menu is chosen without saving what is typed': (panel_source, '	if ([self buttonAgain:choice.button inGroup:choice.group] == nil) {\n		NSBeep();\n		return;\n	}\n	[self chooseShape:',
                                                                   '	[self chooseShape:'),
    'Edit Button… of the menu is not found again': (panel_source, '	TSLaTeXPanelButton *now = [self buttonAgain:choice.button inGroup:choice.group];\n	if (now == nil || ![now isUsable]) {\n		NSBeep();\n		return;\n	}\n	[[[TSLaTeXPanelSettingsRequest',
                                                         '	[[[TSLaTeXPanelSettingsRequest'),
    'Edit Button… of the menu shows a button left with drafts only': (panel_source, '	if (now == nil || ![now isUsable]) {\n		NSBeep();\n		return;\n	}\n	[[[TSLaTeXPanelSettingsRequest',
                                                                           '	if (now == nil) {\n		NSBeep();\n		return;\n	}\n	[[[TSLaTeXPanelSettingsRequest'),
    'a button with drafts only has VoiceOver actions': (panel_source, '	if (![button isUsable])\n		return @[];\n', ''),
    'Edit Button… of VoiceOver shows a button left with drafts only': (panel_source, '		if (now == nil || ![now isUsable])\n			return fail();\n		return [[[TSLaTeXPanelSettingsRequest',
                                                                            '		if (now == nil)\n			return fail();\n		return [[[TSLaTeXPanelSettingsRequest'),
    'a mark alone names a shape by nothing': (button_source, '	return TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle();', '	return TSLaTeXPanelPlainCommand(command);'),
    'a shape is named by its whole command': (button_source, '	return TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle();',
                                              '	NSString *plain = TSLaTeXPanelPlainCommand(command);\n	return [[plain stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length] ? plain : (TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle());'),
    'the pane search takes the commands of the shapes shown only': (pane_source, '	for (TSLaTeXPanelShape *shape in [catalog defaultButtonWithIdentifier:button.identifier].shapes) {',
                                                                  '	for (TSLaTeXPanelShape *shape in button.shapes) {'),
    'a shape row with no picture shows no title': (pane_source, '	NSString *title = cell.picture.hidden && [shape isUsable] ? name : @"";',
                                                   '	NSString *title = @"";'),
    'a shape row shows what it inserts and not the name of its shape': (pane_source, '	NSString *title = cell.picture.hidden && [shape isUsable] ? name : @"";',
                                                                 '	NSString *title = cell.picture.hidden && [shape isUsable] ? (TSLaTeXPanelInsertedName(shape.command) ?: name) : @"";'),
    'a result of the search shows no picture': (pane_source, '							result[@"Picture"] = picture;', '							(void)picture;'),
    'a result of the search drops the marks of its command': (pane_source, '							@"Command": command != nil ? TSFirstLineOfCommand(command) : @""}',
                                                             '							@"Command": command != nil ? TSLaTeXPanelPlainCommand(TSFirstLineOfCommand(command)) : @""}'),
    'a result of the search shows no title': (pane_source, '		cell.title = [NSTextField labelWithString:cell.picture.hidden ? text(@"Title") : @""];',
                                              '		cell.title = [NSTextField labelWithString:@""];'),
    'a radio button of a mark alone is named by nothing': (pane_source, '	NSString *name = [shape isUsable] ? [catalog nameOfShape:shape inButton:button language:[self language]]',
                                                          '	NSString *name = [shape isUsable] ? TSLaTeXPanelPlainCommand(shape.command)'),
    'a radio button is named without its place': (pane_source, '	NSString *name = [shape isUsable] ? [catalog nameOfShape:shape inButton:button language:[self language]]',
                                                  '	NSString *name = [shape isUsable] ? TSLaTeXPanelShapeName(shape.command)'),
    'the marks are found again after one is taken out': (button_source, '	[plain appendString:[command substringFromIndex:from]];\n	return [plain copy];',
                                                         '	[plain appendString:[command substringFromIndex:from]];\n	NSString *again = [plain copy];\n	for (NSString *mark in @[@"#SEL#", @"#INS#", @"#PASTE#"])\n		again = [again stringByReplacingOccurrencesOfString:mark withString:@""];\n	return again;'),
    'a blank shape is named by its blanks': (button_source, '	return TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle();', '	return TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelPlainCommand(command);'),
    'an action of a shape is named without its place': (panel_source, '			NSString *shapeName = [catalog nameOfShape:shape inButton:button language:catalog.currentLanguage];',
                                                         '			NSString *shapeName = TSLaTeXPanelShapeName(command);'),
    'the chevron names a shape without its place': (panel_source, '		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[catalog nameOfShape:shape inButton:button language:language]\n',
                                                    '		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:TSLaTeXPanelShapeName(shape.command)\n'),
    'the right-click menu names a shape without its place': (panel_source, '			NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[catalog nameOfShape:shape inButton:button language:language] action:',
                                                             '			NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:TSLaTeXPanelShapeName(shape.command) action:'),
    # What is inserted and kept (§3.2).
    'the panel takes every insertion as done': (panel_source, '	return outcome.inserted;\n', '	return YES;\n'),
    'a shape is kept before it is inserted': (panel_source, '	if (![self insert:shape.command ofButton:buttonIdentifier])\n		return NO;\n	[store chooseShape:shapeIdentifier ofButton:buttonIdentifier];\n	return YES;',
                                              '	[store chooseShape:shapeIdentifier ofButton:buttonIdentifier];\n	return [self insert:shape.command ofButton:buttonIdentifier];'),
    'the gear takes the group of a button not inserted': (panel_source, '	if (![self insert:command])\n		return NO;\n	self.lastButton = buttonIdentifier;\n	return YES;',
                                                          '	self.lastButton = buttonIdentifier;\n	return [self insert:command];'),
    'VoiceOver\'s Insert tells it was asked, not done': (panel_source, '			return [weakSelf insert:command ofButton:buttonIdentifier];\n		}]];', '			[weakSelf insert:command ofButton:buttonIdentifier];\n			return YES;\n		}]];'),
    # The name and what it is for (§3.4).
    'what a button is for left out of VoiceOver and the tooltip': (panel_source, '	if ([usage length])\n		[lines addObject:usage];\n', ''),
    'the tooltip without the name': (panel_source, '	return help != nil ? [NSString stringWithFormat:@"%@\\n%@", name, help] : name;', '	return help ?: name;'),
    'the tooltip tells the command twice': (panel_source, '	if (command != nil && [name isEqualToString:command])\n		return command;\n', ''),
    'the tooltip one line for any command': (panel_source, '	if (command != nil && [name isEqualToString:command])\n		return command;\n', '	if (command != nil)\n		return command;\n'),
    'the right-click menu without what each shape is for': (panel_source, '			[item setSubtitle:[catalog usageOfShape:shape language:language]];\n			[item setTarget:self];', '			[item setTarget:self];'),
    'Insert of a button of one shape without what it is for': (panel_source, '		if ([button.usableShapes count] < 2)\n			[insert setSubtitle:', '		if (NO)\n			[insert setSubtitle:'),
    # The pane and the panel name a shape by the catalog (§3.4).
    'shapes of the same name are not told apart': (catalog_source, '	if (index == NSNotFound)\n		return [self nameOfShape:shape language:language];', '	if (YES)\n		return [self nameOfShape:shape language:language];'),
    'names with places are not told apart again': (button_source, '	for (NSUInteger round = 0; round <= 2 * [names count]; round++) {', '	for (NSUInteger round = 0; round < 1; round++) {'),
    'numbered names are numbered again first': (button_source, '		NSIndexSet *toNumber = [fresh count] ? fresh : shared;', '		NSIndexSet *toNumber = shared;'),
    'the pane does not follow the screen': (pane_source, '		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screensDidChange:)\n													 name:NSApplicationDidChangeScreenParametersNotification object:nil];\n', ''),
    'the pane does not follow its window to another screen': (pane_source, '		if (window == nil || window != self.view.window)\n			return;\n', '		if (window == nil || window != TSLaTeXPanelLayout.panelWindow)\n			return;\n'),
    'the panel never tells the screen it goes by changed': (layout_source, '	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelReferenceScreenDidChangeNotification object:nil];\n', ''),
    'the panel tells the screen changed every time it is asked': (layout_source, '	if (TSReferenceScreenKnown && last == screen', '	if (NO && last == screen'),
    'the pane does not follow the screen the panel goes by': (pane_source, '		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screensDidChange:)\n													 name:TSLaTeXPanelReferenceScreenDidChangeNotification object:nil];\n', ''),
    'closing the panel is not looked at as hiding it': (panel_source, '	[self followScreenAfter:^{\n		self.panelOpen = NO;\n	}];\n}', '	[self followScreenAfter:nil];\n}'),
    'a Preview hiding the panel does not take it as hidden': (panel_source, '			self.panelOpen = NO;\n			[[self window] orderOut:self];\n', '			[[self window] orderOut:self];\n'),
    'a source showing the panel does not take it as shown': (panel_source, '			self.panelOpen = YES;\n			[[self window] orderFront:self];\n', '			[[self window] orderFront:self];\n'),
    'showing the panel does not take it as shown': (panel_source, '		self.panelOpen = YES;\n		[super showWindow:sender];\n', '		[super showWindow:sender];\n'),
    'the screen goes by the window being visible': (layout_source, '	if (panel != nil && TSPanelShown) {', '	if (panel != nil && [panel isVisible]) {'),
    'the panel is kept on the screen while its window is visible': (panel_source, '	if (!self.referenceShown || NSEqualPoints(placed, origin))', '	if (![[self window] isVisible] || NSEqualPoints(placed, origin))'),
    'the place of a panel closing or hidden is kept': (panel_source, '	if (!self.referenceShown)\n		return;\n	myFrame = [[self window] frame];', '	myFrame = [[self window] frame];'),
    # Loading the nib inside the panel's own showing, its first layout waits for the rounds, which publish the state
    # again: alone, taking the panel as hidden there changes nothing, so both are taken out.
    'loading the nib takes the panel as hidden': (panel_source, ['	TSLaTeXPanelLayout.panelWindow = [self window];\n	TSLaTeXPanelLayout.panelShown = self.referenceShown;\n',
                                                                 '			[self publishReferenceShown];\n			if (TSLaTeXPanelLayout.panelWindow'],
                                                  ['	TSLaTeXPanelLayout.panelWindow = [self window];\n	TSLaTeXPanelLayout.panelShown = NO;\n',
                                                   '			if (TSLaTeXPanelLayout.panelWindow']),
    'the state is not published as the screen is asked': (panel_source, '			[self publishReferenceShown];\n			if (TSLaTeXPanelLayout.panelWindow', '			if (TSLaTeXPanelLayout.panelWindow'),
    'TeXShop becoming inactive is not looked at': (panel_source, '	return self.panelOpen && !self.applicationInactive && self.onActiveSpace;', '	return self.panelOpen && self.onActiveSpace;'),
    'the Space of the panel is not looked at': (panel_source, '	return self.panelOpen && !self.applicationInactive && self.onActiveSpace;', '	return self.panelOpen && !self.applicationInactive;'),
    'the place of a panel left on another Space is kept': (panel_source, '	if (!self.referenceShown)\n		return;\n	myFrame = [[self window] frame];', '	if (!self.panelOpen || self.applicationInactive)\n		return;\n	myFrame = [[self window] frame];'),
    'the panel back on the active Space is not followed': (panel_source, '		return;\n	[self followScreenAfter:nil];\n}', '		return;\n}'),
    'the place of a panel hidden as TeXShop becomes inactive is kept': (panel_source, '	if (!self.referenceShown)\n		return;\n	myFrame = [[self window] frame];', '	if (!self.panelOpen)\n		return;\n	myFrame = [[self window] frame];'),
    'the panel hidden as TeXShop becomes inactive is kept on the screen': (panel_source, '	if (!self.referenceShown || NSEqualPoints(placed, origin))', '	if (!self.panelOpen || NSEqualPoints(placed, origin))'),
    'TeXShop becoming active again is not followed': (panel_source, '	[self followScreenAfter:^{\n		self.applicationInactive = inactive;\n	}];\n', '	self.applicationInactive = inactive;\n'),
    'a panel shown again is kept inside sideways only': (panel_source, '	if (NSMinY(placed) < NSMinY(visible))\n		placed.origin.y = NSMinY(visible);\n	if (NSMaxY(placed) > NSMaxY(visible))\n		placed.origin.y = NSMaxY(visible) - NSHeight(placed);\n', ''),
    'a panel shown again is not kept inside when it fitted as it was hidden': (panel_source, '	if (shownAgain && self.fitWhenHidden)\n		[self keepOnScreen];\n', ''),
    'a panel shown again is kept inside though it did not fit as it was hidden': (panel_source, '	if (shownAgain && self.fitWhenHidden)\n', '	if (shownAgain)\n'),
    'whether it fits is not taken as the panel is hidden': (panel_source, '		self.fitWhenHidden = [self originKeptOnScreen:&kept] && NSEqualPoints(kept, [[self window] frame].origin);\n', '		(void)kept;\n'),
    'the panel does not follow the screen it goes by': (panel_source, '	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(referenceScreenDidChange:)\n												 name:TSLaTeXPanelReferenceScreenDidChangeNotification object:nil];\n', ''),
    'the screen is asked at once inside a layout': (panel_source, '	if (self.laysOutPages) {\n		self.screenToBeAsked = YES;\n		return;\n	}\n	[self followScreenAfter:nil];',
                                                    '	if (self.laysOutPages) {\n		[TSLaTeXPanelLayout checkReferenceScreenWithKeptOrigin:NSMakePoint([[NSUserDefaults standardUserDefaults] floatForKey:PanelOriginXKey], [[NSUserDefaults standardUserDefaults] floatForKey:PanelOriginYKey])];\n		return;\n	}\n	[self followScreenAfter:nil];'),
    'the rounds do not lay out again what the notice asked': (panel_source, '		if (!self.toBeLaidOutAgain)\n			break;\n', '		break;\n'),
    'the panel laid out again is not kept on the screen': (panel_source, '	[self keepOnScreen];\n\n	CGFloat top', '\n	CGFloat top'),
    'moving the panel does not ask the screen again': (panel_source, '	// [[self window] saveFrameUsingName:@"theLatexPanel"];\n	[self askScreen];\n', '	// [[self window] saveFrameUsingName:@"theLatexPanel"];\n'),
    'the screens changing do not ask the screen again': (panel_source, '	if (![self isWindowLoaded])\n		return;\n	[self askScreen];\n', '	if (![self isWindowLoaded])\n		return;\n'),
    'the pane follows the screen by building everything again': (pane_source, '	NSPoint place = clip.bounds.origin;\n	[self reloadGrid];', '	NSPoint place = clip.bounds.origin;\n	[self commitPendingEdit];\n	[self reloadAll];'),
    'Edit Button… always succeeds': (panel_source, '		return [[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group button:buttonIdentifier] send];',
                                          '		[[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group button:buttonIdentifier] send];\n		return YES;'),
    # Stage 2 (§3.1, §3.6, §4.7).
    'the rows are made in the language of the app': (pane_source, '			[labels addObject:[catalog titleOfGroup:group language:[self language]]];', '			[labels addObject:[catalog titleOfGroup:group language:nil]];'),
    'a row wider than the pane keeps the regular size': (pane_source, '	if (widest > TSNarrowestPaneWidth)\n', '	if (NO)\n'),
    'the search field stays beside the lower row': (pane_source, '	self.searchBesideGroups = choosers[1].fittingSize.width + TSSearchGap + TSSearchWidth <= TSNarrowestPaneWidth;', '	self.searchBesideGroups = YES;'),
    'the dot goes by the choice of shape too': (pane_source, 'changed:!user && [self.store isButtonContentChanged:button.identifier]', 'changed:!user && [self.store hasStoredEntryForButton:button.identifier]'),
    'a button of the user\'s has no triangle': (pane_source, 'userButton:user\n', 'userButton:NO\n'),
    'Changed is not told': (pane_source, '	else if ([self.store isButtonContentChanged:button.identifier])\n		[lines addObject:', '	else if (NO)\n		[lines addObject:'),
    'the help of a cell is not told': (grid_source, '	return self.item.help;', '	return nil;'),
    'no empty place can take a button': (pane_source, '			else if (place >= 0 && [store canAddButtonAtTag:place inGroup:group])', '			else if (NO)'),
    'an empty place has no tag': (grid_source, '		cell.emptyTag = emptyTag != nil ? [emptyTag integerValue] : NSNotFound;', '		cell.emptyTag = NSNotFound;'),
    'adding a button is not recorded for Undo': (pane_source, '[self recording:^TSLaTeXPanelStoreWrite *{ return [self.store addButtonAtTag:tag inGroup:group button:&made]; }] == nil', '[self.store addButtonAtTag:tag inGroup:group button:&made] == nil'),
    'a placed button has no name field': (pane_source, '	BOOL named = button != nil && [store isPlacedButton:button.identifier group:NULL tag:NULL];', '	BOOL named = NO;'),
    'a button of the user\'s keeps Reset Button to Default': (pane_source, '	self.resetButtonButton.action = user ? @selector(removeButton:) : @selector(resetButton:);', '	self.resetButtonButton.action = @selector(resetButton:);'),
    'the drag does not move to an empty place': (grid_source, '		if (target.item == nil && target.emptyTag != NSNotFound && [delegate', '		if (NO && target.item == nil && target.emptyTag != NSNotFound && [delegate'),
    'deleting what is not known asks nothing': (pane_source, '	if (replacement.needsBackup) {\n		__weak TSLaTeXPanelStore *weakStore = store;', '	if (NO) {\n		__weak TSLaTeXPanelStore *weakStore = store;'),
    'the confirmation tells the changes lost': (pane_source, 'NSLocalizedString(@"Buttons that change: %lu. Buttons that go: %lu."', 'NSLocalizedString(@"Buttons that change: %lu. Buttons whose changes are lost: %lu."'),
    'VoiceOver offers no move': (pane_source, '			if (to < 0 || ![store canMoveButton:identifier toTag:to])', '			if (YES)'),
    'VoiceOver offers no Delete Button': (pane_source, '	if ([store canDeleteButton:identifier])\n		[actions addObject:', '	if (NO)\n		[actions addObject:'),
    'every #INS# is a token': (pane_source, '			if (insertionFound) {', '			if (NO) {'),
    'a later #INS# is passed over in part': (pane_source, '				// A later #INS#: text, passed over whole.\n				index += [found length];', '				// A later #INS#: text, passed over whole.\n				index += 1;'),
    'the mark is not a token': (pane_source, '	return @[@"#SEL#", @"#INS#", @"#PASTE#", TSPaneMark];', '	return @[@"#SEL#", @"#INS#", @"#PASTE#"];'),
    'Insert is made apart from the key bindings': (pane_source, '	TSAddPlaceholderInsertItems(insert.menu, self, @selector(insertMark:));',
        '	for (NSString *mark in @[@"#SEL#", @"#INS#", @"#PASTE#"]) {\n		NSMenuItem *item = [insert.menu addItemWithTitle:mark action:@selector(insertMark:) keyEquivalent:@""];\n		item.target = self;\n		item.representedObject = mark;\n	}'),
    'Mark with Note leaves the insertion point after the note': (pane_source, '	if ([mark hasSuffix:@"\\u203A"] && self.commandView.selectedRange.location > 0)', '	if (NO)'),
    'the help button shows nothing': (pane_source, '	return self.symbolListProvider != nil ? self.symbolListProvider() : nil;', '	return nil;'),
    'the search leaves out the buttons in empty places': (pane_source, '			for (TSLaTeXPanelButton *button in [self shownButtonsOfGroup:group]) {\n				NSArray<NSString *> *texts',
        '			for (TSLaTeXPanelButton *button in [self.store buttonsOfGroup:group]) {\n				NSArray<NSString *> *texts'),
    'the search leaves out Aliases': (pane_source, '		[texts addObjectsFromArray:[catalog aliasesOfShapeIdentifier:shape.identifier] ?: @[]];\n', ''),
    'Default: no mark in the row of the default shape': (pane_source, '	cell.defaultMark.hidden = !isDefault;', '	cell.defaultMark.hidden = YES;'),
    'Default: the mark in the row of the shape shown': (pane_source, '	BOOL isDefault = button.defaultShapeIdentifier != nil && TSLaTeXPanelIdentifiersMatch(shape.identifier, button.defaultShapeIdentifier);',
        '	BOOL isDefault = button.defaultShapeIdentifier != nil && TSLaTeXPanelIdentifiersMatch(shape.identifier, button.displayedShape.identifier);'),
    'Default: the mark in the row of the first shape': (pane_source, '	BOOL isDefault = button.defaultShapeIdentifier != nil && TSLaTeXPanelIdentifiersMatch(shape.identifier, button.defaultShapeIdentifier);',
        '	BOOL isDefault = button.defaultShapeIdentifier != nil && shape == button.shapes.firstObject;'),
    'Default: VoiceOver not told': (pane_source, '	cell.radio.accessibilityLabel = isDefault ?', '	cell.radio.accessibilityLabel = NO ?'),
    'Default: the mark read by VoiceOver apart': (pane_source, '	cell.defaultMark.accessibilityElement = NO;', '	cell.defaultMark.accessibilityElement = YES;'),
    'search: the names of the shapes not taken': (pane_source, '			[texts addObject:[catalog nameOfShape:shape language:language]];\n', ''),
    'search: the names of shapes in every language': (pane_source, '			[texts addObject:[catalog nameOfShape:shape language:language]];\n',
        '			for (NSString *other in @[@"en", @"ja"])\n				[texts addObject:[catalog nameOfShape:shape language:other]];\n'),
    'search: a short title of a shape edited taken from the catalog': (pane_source, '		NSString *titleBase = defaultCommand != nil && [shape.command isEqualToString:defaultCommand] ? [catalog titleBaseOfShapeIdentifier:shape.identifier] : nil;',
        '		NSString *titleBase = [catalog titleBaseOfShapeIdentifier:shape.identifier];'),
    'search: the names of edited shapes as they came': (pane_source, '			[texts addObject:[catalog nameOfShape:shape language:language]];\n',
        '			[texts addObject:[catalog nameOfShape:([catalog defaultButtonWithIdentifier:button.identifier] ? [[catalog defaultButtonWithIdentifier:button.identifier] shapeWithIdentifier:shape.identifier] : nil) ?: shape language:language]];\n'),
    'search: the short title of picture shapes not taken': (pane_source, '		if ([titleBase length])\n			[texts addObject:titleBase];', '		(void)titleBase;'),
    'a shape row does not show what it is for': (pane_source, '	cell.usage.hidden = usage == nil;', '	cell.usage.hidden = YES;'),
    'a radio button does not tell what its shape is for': (pane_source, '	cell.radio.accessibilityHelp = usage;\n', ''),
    'a row with what it is for is not taller': (pane_source, '[self.store.catalog usageOfShape:shape language:[self language]] != nil) ? 48 : tableView.rowHeight;', '[self.store.catalog usageOfShape:shape language:[self language]] != nil) ? tableView.rowHeight : tableView.rowHeight;'),
    # The right-click of an empty place, and the window inserted in (the panel shown with no document).
    'Add Button… on no empty place': (panel_source, '		if (![store isEmptyPlace:tag inGroup:group])\n			return;', '		return;'),
    'Add Button… asks for the group alone': (panel_source, '[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group emptyTag:[tag integerValue]]', '[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group emptyTag:NSNotFound]'),
    'the settings at an occupied empty place': (pane_source, '	BOOL empty = [self.store isEmptyPlace:tag inGroup:group] && [self.store placedButtonOfTag:tag inGroup:group] == nil;', '	BOOL empty = [self.store isEmptyPlace:tag inGroup:group];'),
    'inserted in the window in front whatever it is': (panel_source, '		if ([window isVisible] && ((source != Nil && [window isKindOfClass:source]) || (combined != Nil && [window isKindOfClass:combined])))\n			return window;', '		if ([window isVisible])\n			return window;'),
    'inserted in a window not shown': (panel_source, '		if ([window isVisible] && ((source != Nil && [window isKindOfClass:source]) || (combined != Nil && [window isKindOfClass:combined])))', '		if (((source != Nil && [window isKindOfClass:source]) || (combined != Nil && [window isKindOfClass:combined])))'),
    'the panel inserts with no source window': (panel_source, '	if (target == nil)\n		return NO;', '	if (NO)\n		return NO;'),
    # Stage 3 (requirements 3-1 to 3-3): the gear's button, Insert of one usable shape, the entries of the settings.
    'stage 3: Edit Button… of the menu moves the gear': (panel_source, '		return;\n	}\n	[[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:choice.group button:choice.button] send];',
        '		return;\n	}\n	self.lastButton = choice.button;\n	[[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:choice.group button:choice.button] send];'),
    'stage 3: Edit Button… of VoiceOver moves the gear': (panel_source, '			return fail();\n		return [[[TSLaTeXPanelSettingsRequest',
        '			return fail();\n		weakSelf.lastButton = buttonIdentifier;\n		return [[[TSLaTeXPanelSettingsRequest'),
    'stage 3: the gear keeps a button it no longer finds': (panel_source, '		if (group == nil)\n			self.lastButton = nil;\n', ''),
    'stage 3: the gear goes by the group TeXShop gives the button': (panel_source, '		group = [store buttonWithIdentifier:self.lastButton].group;',
        '		group = [store.catalog groupOfButton:self.lastButton];'),
    'stage 3: the gear keeps the group the button was pressed in': (panel_source, ['		group = [store buttonWithIdentifier:self.lastButton].group;', '	self.lastButton = buttonIdentifier;\n	return YES;'],
        ['		group = self.lastButton;', '	self.lastButton = [[TSLaTeXPanelStore sharedStore] buttonWithIdentifier:buttonIdentifier].group;\n	return YES;']),
    'stage 3: the gear opens the first page of the upper row': (panel_source, '		id page = [[self.buttonPages.firstObject selectedTabViewItem] identifier];',
        '		id page = [[self.buttonPages.firstObject tabViewItemAtIndex:0] identifier];'),
    'stage 3: Insert of one usable shape tells nothing': (panel_source, '		if ([button.usableShapes count] < 2)\n			[insert setSubtitle:', '		if ([button.shapes count] < 2)\n			[insert setSubtitle:'),
    'stage 3: an entry goes to the group asked for, not where the button is shown': (pane_source, '		if (button != nil && [self shownButton:identifier inGroup:button.group] != nil) {\n			[self setGroup:button.group buttonIdentifier:button.identifier];',
        '		if (button != nil && [self shownButton:identifier inGroup:group ?: button.group] != nil) {\n			[self setGroup:group ?: button.group buttonIdentifier:button.identifier];'),
    'stage 3: a cell of the nib has no VoiceOver actions until the store changes': (panel_source, '			if ([cell class] == [NSButtonCell class])\n				object_setClass(cell, [TSLaTeXPanelButtonCell class]);\n			if ([shapes count] >= 2)', '			if ([shapes count] >= 2)'),
    'stage 3: an entry leaves the search of the pane shown': (pane_source, '	if ([self.searchField.stringValue length])\n		[self setSearchText:@""];\n	NSArray<NSString *> *groups', '	NSArray<NSString *> *groups'),
}


def run(replaced=None):
    with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-pane-') as tmp:
        tmp = Path(tmp)
        sources = [str(p) for p in [*map(Path, panel_controller_sources(root)), source_file(root, 'TSLaTeXPanelPaneController.m'),
                                    source_file(root, 'TSLaTeXPanelButtonGrid.m'), source_file(root, 'TSListBottomBar.m'),
                                    source_file(root, 'TSPlaceholderToken.m'), source_file(root, 'TSSettingsStateStore.m'),
                                    source_file(root, 'TSSettingsSearch.m'), source_file(root, 'TSSettingsCategory.m'),
                                    source_file(root, 'TSPreferenceProfile.m')]]
        if replaced:
            path, text = replaced
            copy = tmp / path.name
            copy.write_text(text, encoding='utf-8')
            sources = [str(copy) if s == str(path) else s for s in sources]
        binary = tmp / 'LaTeXPanelPane'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'UniformTypeIdentifiers', DEFINE,
                        '-I', str(root / 'Tests'), *include_args(root), str(root / 'Tests/LaTeXPanelPane.m'), *sources, '-o', str(binary)], check=True)
        private = tmp / 'tmp'; private.mkdir()
        work = tmp / 'work'; work.mkdir()
        env = dict(panel_environment(root, tmp / 'home'), HOME=str(tmp / 'home'), TMPDIR=str(private) + '/', LATEX_PANEL_GROUPS=GROUPS)
        nib = root / 'Resources/Interfaces/Base.lproj/completionpanel1.2.nib'
        nib = nib / 'keyedobjects-101300.nib' if (nib / 'keyedobjects-101300.nib').exists() else nib / 'keyedobjects.nib'
        return subprocess.run([str(binary), str(nib), str(work)], capture_output=True, text=True, timeout=300, env=env)


# A document tells the panel of its source window and of its one window with the source (TSDocument.m), and TeXShop's
# delegate shows the panel from the settings by the windows as they are (TSAppDelegate.m).
document_text = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')
delegate_text = source_file(root, 'TSAppDelegate.m').read_text(encoding='utf-8')
assert 'observeSourceWindow:textWindow]' in document_text and 'observeSourceWindow:fullSplitWindow]' in document_text, 'a source window not told to the panel'
assert '[[TSLaTeXPanelController sharedInstance] showFromSettings];' in delegate_text, 'Show LaTeX Panel from the settings does not ask the panel'
# Insert of the pane and of the key bindings are made by one function (§3.6), and the help button of the pane shows the
# list of marks of Keyboard, which has How to Use Marks… (TSSettingsPaneClassification.inc, TSKeyBindingsController.m).
bindings_text = source_file(root, 'TSKeyBindingsController.m').read_text(encoding='utf-8')
classification_text = source_file(root, 'TSSettingsPaneClassification.inc').read_text(encoding='utf-8')
assert 'TSAddPlaceholderInsertItems(insert.menu, self, @selector(insertSymbol:));' in bindings_text, 'Insert of the key bindings is made apart'
assert 'TSAddPlaceholderInsertItems(insert.menu, self, @selector(insertMark:));' in source_file(root, 'TSLaTeXPanelPaneController.m').read_text(encoding='utf-8'), 'Insert of the pane is made apart'
assert 'latexPanelPane.symbolListProvider=^NSView *{return [weakBindings makeSymbolListView];};' in classification_text, 'the help button of the pane does not show the list of marks'
assert 'NSLocalizedString(@"How to Use Marks…", @"Edit › Mark") target:[TSMarkMenu sharedInstance] action:@selector(showMarkHelp:)' in bindings_text, 'the list of marks has no How to Use Marks…'
# The entry of the settings (§3.3): Settings brought forward, and while a sheet is open nothing chosen (NO), as the
# stand-in of the checks does; else the category, then the pane's group and button (TSPreferences.m).
preferences_text = source_file(root, 'TSPreferences.m').read_text(encoding='utf-8')
assert ('    [self showPreferences:self];\n    if (self.settingsController == nil || _prefsWindow.attachedSheet != nil) return NO;\n'
        '    if (![self.settingsController selectCategoryIdentifier:TSSettingsCategoryLaTeXPanel]) return NO;\n'
        '    return [self.latexPanelPane showGroup:group button:button];') in preferences_text, 'the entry of the settings is not as the checks take it'
result = run()
print(result.stdout, end=''); print(result.stderr, end='', file=sys.stderr)
assert result.returncode == 0, 'the checks of Settings › LaTeX Panel failed'
if '--mutations' in sys.argv:
    # --only=<text>: the mutations whose names have it (several, comma-separated).
    only = [a[len('--only='):].split(',') for a in sys.argv if a.startswith('--only=')]
    for name, (path, before, after) in MUTATIONS.items():
        if only and not any(o in name for o in only[0]):
            continue
        original = path.read_text(encoding='utf-8')
        # One replacement, or several made together.
        befores, afters = (before, after) if isinstance(before, list) else ([before], [after])
        mutated = original
        for b, a in zip(befores, afters):
            assert mutated.count(b) == 1, name
            mutated = mutated.replace(b, a)
        r = run((path, mutated))
        assert r.returncode != 0, 'mutation went unnoticed: ' + name
        print('DETECTED %s: %s' % (name, ([l for l in r.stderr.splitlines() if 'FAIL' in l] or ['failed'])[0]))
