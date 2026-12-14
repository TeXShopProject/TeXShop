#!/usr/bin/env python3
"""Settings › LaTeX Panel and the ways to it from the LaTeX Panel (LaTeXPanelPane.m), offscreen with defaults in
memory and the folders of a temporary home: the groups and buttons, the choice kept, the shapes, saving what is typed
(after a pause, before every change, once, and not when it is as saved), Undo and Redo of the pane and of its fields,
the read-only state, Export and Import, the search, 30 custom buttons at most, the marks as tokens; and from the panel,
saving what is typed before a button inserts, Edit This Button… (failing while a sheet is open) and the gear.

  --mutations   also check that the checks find deliberate faults"""
from pathlib import Path
import os, subprocess, sys, tempfile
from source_tree import include_args, source_file
from panel_sources import DEFINE, panel_controller_sources, panel_environment
root = Path(__file__).resolve().parents[1]
pane_source = source_file(root, 'TSLaTeXPanelPaneController.m')
panel_source = source_file(root, 'TSLaTeXPanelController.m')
store_source = source_file(root, 'TSLaTeXPanelStore.m')
grid_source = source_file(root, 'TSLaTeXPanelButtonGrid.m')
button_source = source_file(root, 'TSLaTeXPanelButton.m')
layout_source = source_file(root, 'TSLaTeXPanelLayout.m')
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
    'the limit advised beside a deletion that keeps to it': (store_source, '[deleted count] > 0 && [seen count] - [deleted count] <= TSLaTeXPanelCustomLimit', 'NO'),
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
    'Insert of the menu inserts what it showed': (panel_source, '	[self insert:shape.command ofGroup:choice.group];\n}\n\n// Edit This Button, used',
                                                  '	[self insert:[item.title substringWithRange:NSMakeRange(8, [item.title length] - 9)] ofGroup:choice.group];\n}\n\n// Edit This Button, used'),
    'a shape of the menu is chosen without saving what is typed': (panel_source, '	if ([self buttonAgain:choice.button inGroup:choice.group] == nil) {\n		NSBeep();\n		return;\n	}\n	[self chooseShape:',
                                                                   '	[self chooseShape:'),
    'Edit This Button… of the menu is not found again': (panel_source, '	TSLaTeXPanelButton *now = [self buttonAgain:choice.button inGroup:choice.group];\n	if (now == nil || ![now isUsable]) {\n		NSBeep();\n		return;\n	}\n	self.lastGroup = choice.group;\n	[[[TSLaTeXPanelSettingsRequest',
                                                         '	self.lastGroup = choice.group;\n	[[[TSLaTeXPanelSettingsRequest'),
    'Edit This Button… of the menu shows a button left with drafts only': (panel_source, '	if (now == nil || ![now isUsable]) {\n		NSBeep();\n		return;\n	}\n	self.lastGroup = choice.group;\n	[[[TSLaTeXPanelSettingsRequest',
                                                                           '	if (now == nil) {\n		NSBeep();\n		return;\n	}\n	self.lastGroup = choice.group;\n	[[[TSLaTeXPanelSettingsRequest'),
    'a button with drafts only has VoiceOver actions': (panel_source, '	if (![button isUsable])\n		return @[];\n', ''),
    'Edit This Button… of VoiceOver shows a button left with drafts only': (panel_source, '		if (now == nil || ![now isUsable])\n			return fail();\n		weakSelf.lastGroup = group;\n		return [[[TSLaTeXPanelSettingsRequest',
                                                                            '		if (now == nil)\n			return fail();\n		weakSelf.lastGroup = group;\n		return [[[TSLaTeXPanelSettingsRequest'),
    'a mark alone names a shape by nothing': (button_source, '	return TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle();', '	return TSLaTeXPanelPlainCommand(command);'),
    'a shape is named by its whole command': (button_source, '	return TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle();',
                                              '	NSString *plain = TSLaTeXPanelPlainCommand(command);\n	return [[plain stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length] ? plain : (TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle());'),
    'the pane search takes the commands of the shapes shown only': (pane_source, '				for (TSLaTeXPanelShape *shape in [self.store.catalog defaultButtonWithIdentifier:button.identifier].shapes) {',
                                                                  '				for (TSLaTeXPanelShape *shape in button.shapes) {'),
    'a shape row with no picture shows no title': (pane_source, '	NSString *title = cell.picture.hidden && [shape isUsable] ? TSLaTeXPanelShapeName(shape.command) : @"";',
                                                   '	NSString *title = @"";'),
    'a shape row shows the title of the button, not of rule iv': (pane_source, '	NSString *title = cell.picture.hidden && [shape isUsable] ? TSLaTeXPanelShapeName(shape.command) : @"";',
                                                                 '	NSString *title = cell.picture.hidden && [shape isUsable] ? (TSLaTeXPanelInsertedName(shape.command) ?: TSLaTeXPanelShapeName(shape.command)) : @"";'),
    'a result of the search shows no picture': (pane_source, '							result[@"Picture"] = picture;', '							(void)picture;'),
    'a result of the search drops the marks of its command': (pane_source, '							@"Command": command != nil ? TSFirstLineOfCommand(command) : @""}',
                                                             '							@"Command": command != nil ? TSLaTeXPanelPlainCommand(TSFirstLineOfCommand(command)) : @""}'),
    'a result of the search shows no title': (pane_source, '		cell.title = [NSTextField labelWithString:cell.picture.hidden ? text(@"Title") : @""];',
                                              '		cell.title = [NSTextField labelWithString:@""];'),
    'a radio button of a mark alone is named by nothing': (pane_source, '	cell.radio.accessibilityLabel = [shape isUsable] ? [button spokenNameOfShape:shape]',
                                                          '	cell.radio.accessibilityLabel = [shape isUsable] ? TSLaTeXPanelPlainCommand(shape.command)'),
    'a radio button is named without its place': (pane_source, '	cell.radio.accessibilityLabel = [shape isUsable] ? [button spokenNameOfShape:shape]',
                                                  '	cell.radio.accessibilityLabel = [shape isUsable] ? TSLaTeXPanelShapeName(shape.command)'),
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
    'a shape is kept before it is inserted': (panel_source, '	if (![self insert:shape.command ofGroup:group])\n		return NO;\n	[store chooseShape:shapeIdentifier ofButton:buttonIdentifier];\n	return YES;',
                                              '	[store chooseShape:shapeIdentifier ofButton:buttonIdentifier];\n	return [self insert:shape.command ofGroup:group];'),
    'the gear takes the group of a button not inserted': (panel_source, '	if (![self insert:command])\n		return NO;\n	self.lastGroup = group;\n	return YES;',
                                                          '	self.lastGroup = group;\n	return [self insert:command];'),
    'VoiceOver\'s Insert tells it was asked, not done': (panel_source, '			return [weakSelf insert:command ofGroup:group];\n		}]];', '			[weakSelf insert:command ofGroup:group];\n			return YES;\n		}]];'),
    # The name and what it is for (§3.4).
    'what a button is for left out of VoiceOver and the tooltip': (panel_source, '	if ([usage length])\n		[lines addObject:usage];\n', ''),
    'the tooltip without the name': (panel_source, '[matrix setToolTip:help != nil ? [NSString stringWithFormat:@"%@\\n%@", name, help] : name forCell:cell];', '[matrix setToolTip:help ?: name forCell:cell];'),
    'the right-click menu without what each shape is for': (panel_source, '			[item setSubtitle:[catalog usageOfShape:shape language:language]];\n			[item setTarget:self];', '			[item setTarget:self];'),
    'Insert of a button of one shape without what it is for': (panel_source, '		if ([button.usableShapes count] < 2)\n			[insert setSubtitle:', '		if (NO)\n			[insert setSubtitle:'),
    'shapes of the same name are not told apart': (button_source, '	if (index == NSNotFound)\n		return TSLaTeXPanelShapeName(shape.command);', '	if (YES)\n		return TSLaTeXPanelShapeName(shape.command);'),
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
    'Edit This Button… always succeeds': (panel_source, '		return [[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group button:buttonIdentifier] send];',
                                          '		[[[TSLaTeXPanelSettingsRequest alloc] initWithGroup:group button:buttonIdentifier] send];\n		return YES;'),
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
        env = dict(panel_environment(root, tmp / 'home'), HOME=str(tmp / 'home'), TMPDIR=str(private) + '/')
        nib = root / 'Resources/Interfaces/Base.lproj/completionpanel1.2.nib'
        nib = nib / 'keyedobjects-101300.nib' if (nib / 'keyedobjects-101300.nib').exists() else nib / 'keyedobjects.nib'
        return subprocess.run([str(binary), str(nib), str(work)], capture_output=True, text=True, timeout=300, env=env)


# A document tells the panel of its source window and of its one window with the source (TSDocument.m), and TeXShop's
# delegate shows the panel from the settings by the windows as they are (TSAppDelegate.m).
document_text = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')
delegate_text = source_file(root, 'TSAppDelegate.m').read_text(encoding='utf-8')
assert 'observeSourceWindow:textWindow]' in document_text and 'observeSourceWindow:fullSplitWindow]' in document_text, 'a source window not told to the panel'
assert '[[TSLaTeXPanelController sharedInstance] showFromSettings];' in delegate_text, 'Show LaTeX Panel from the settings does not ask the panel'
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
