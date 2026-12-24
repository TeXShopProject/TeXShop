#!/usr/bin/env python3
"""The store of the LaTeX Panel's buttons, its catalog and its title rules (LaTeXPanelStoreChecks.m), offscreen with
defaults in memory and the folders of a temporary home: overlaying the stored differences on the catalog, keeping them
small, the buttons of the user's in the empty places (Placed: what is recognized, shown and occupied, adding, moving,
deleting), the marks of changed buttons, the four states of the stored value, Import, Export, Reset All and leaving the
read-only state, changes made elsewhere, and taking completion.plist and LaTeXPanelShapes in once. That the catalog in the source tree is what
make-latexpanel-catalog.py makes is checked by run-latexpanel-catalog.py.

  --mutations   also check that the checks find deliberate faults
  --only=A,B     with --mutations, only those whose names contain A or B (of the store, and of TSLaTeXPanelButton.m)"""
from pathlib import Path
import os, subprocess, sys, tempfile
from source_tree import include_args, source_file
root = Path(__file__).resolve().parents[1]
store_source = source_file(root, 'TSLaTeXPanelStore.m')
MUTATIONS = {
    'user page: another page goes with it': ('		if ([self.groupOfPlace[key] isEqualToString:TSLaTeXPanelGroupUser])\n			items[key]', '		if (YES)\n			items[key]'),
    'user page: put back over a later change': ('TSLaTeXPanelPropertyListsEqual(before, expected) ? stored : nil', 'stored'),
    'user page: the title is not put back': ('		titles[TSLaTeXPanelGroupUser] = part[TSTitleKey];\n', '		if (part[TSTitleKey] != nil) titles[TSLaTeXPanelGroupUser] = part[TSTitleKey];\n'),
    'user page: the title of the catalog is kept': ('part[TSTitleKey] = [self keptPageTitle:page.title];', 'part[TSTitleKey] = page.title;'),
    'user page: Reset All leaves its title': ('	[candidate removeObjectForKey:TSPageTitlesKey];\n	candidate[TSVersionKey]', '	candidate[TSVersionKey]'),
    'audit 7-1: new identifiers by the identifier as it is written': ('		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);\n		NSMutableDictionary *renamedShape', '		NSString *normalized = identifier;\n		NSMutableDictionary *renamedShape'),
    'audit 7-1: a shape of no kind renamed': ('		if (shape == nil || identifier == nil || !TSLaTeXPanelIsUserIdentifier(identifier)) {', '		if (shape == nil || identifier == nil) {'),
    'audit 6-1: an item kept unread stands for a former custom button': ('		if (TSIsRecognizedPlaced(key, placed[key], self.places) && TSLaTeXPanelPropertyListsEqual(placed[key], item))', '		if (TSLaTeXPanelPropertyListsEqual(placed[key], item))'),
    'audit 5-1: Placed and the former Custom compared with isEqual:': ('&& TSLaTeXPanelPropertyListsEqual(placed[key], item))', '&& [placed[key] isEqual:item])'),
    'audit 5-1: the former Custom compared with containsObject:': ('				same = same || TSLaTeXPanelPropertyListsEqual(one, element);', '				same = same || [one isEqual:element];'),
    'chosen by place': ('	NSString *chosen = TSAs(entry[TSChosenKey], [NSString class]);\n', '	NSString *chosen = TSAs(entry[TSChosenKey], [NSString class]); if (chosen && [TSAs(entry[TSShapesKey], [NSArray class]) count]) chosen = [TSAs([entry[TSShapesKey] firstObject], [NSDictionary class])[TSIDKey] description];\n'),
    'unknown dropped': ('		if (![known containsObject:key])\n			entry[key] = old[key];\n', '		if (NO)\n			entry[key] = old[key];\n'),
    'record written apart': ('		return [self write:[value copy] origin:origin];', '		{ if (origin == TSLaTeXPanelChangeOriginMigration) { NSMutableDictionary *v = [value mutableCopy]; [v removeObjectForKey:TSImportedKey]; [self.defaults setObject:v forKey:TSLaTeXPanelButtonsKey]; } return [self write:[value copy] origin:origin]; }'),
    'explicit choice compacted': ('	if (button.chosenShapeIdentifier != nil)\n		entry[TSChosenKey] = button.chosenShapeIdentifier;', '	if (button.chosenShapeIdentifier != nil && ![button.chosenShapeIdentifier isEqual:[original.shapes firstObject].identifier])\n		entry[TSChosenKey] = button.chosenShapeIdentifier;'),
    'no read before write': ('		if (!TSLaTeXPanelPropertyListsEqual([self.defaults objectForKey:TSLaTeXPanelButtonsKey], self.storedValue))\n			continue;\n', ''),
    'removed loses': ('			if ([removed containsObject:shapeIdentifier])\n				continue;\n', ''),
    'removal forgets any choice': ('		return TSLaTeXPanelIdentifiersMatch(current.chosenShapeIdentifier, shape.identifier) ? [button buttonWithChosenShapeIdentifier:nil] : button;', '		return [button buttonWithChosenShapeIdentifier:nil];'),
    'elements not shown stay among the moved': ('	if (moved) {\n', '	if (NO) {\n'),
    'a deleted shape keeps its repeats': ('		return identifier == nil || ![gone containsObject:TSLaTeXPanelNormalizedIdentifier(identifier)];', '		return YES;'),
    'Reset Button loses a repeat without asking': ('	NSUInteger lost = [repeats count];\n', '	NSUInteger lost = 0;\n'),
    'Reset Button asks nothing': ('		if (made == nil || [self lostItemsResettingButton:identifier entry:entry from:current to:made] > 0)\n', '		if (made == nil)\n'),
    'Reset Button keeps the element that looks as it came': ('			if (!TSIsShapeKey(key))\n				element[key] = oldShape[key];', '			if (![key isEqualToString:TSIDKey])\n				element[key] = oldShape[key];'),
    'an unknown choice is not counted': ('		if (choice != nil && !TSLaTeXPanelIsUserIdentifier(choice) && ![self isDefaultShape:choice ofButton:original])', '		if (NO)'),
    'a title of a button not custom counted twice': ('		for (NSString *key in custom ? @[TSChosenKey, TSTitleKey] : @[TSChosenKey])', '		for (NSString *key in @[TSChosenKey, TSTitleKey])'),
    'the shape rescued is added beside its element': ('		if (slot != nil)\n			shown[TSLaTeXPanelNormalizedIdentifier(first)] = slot;\n', ''),
    'former numbers by the present order': ('		NSString *chosen = [self.catalog legacyShapeOfKey:key number:number];', '		NSString *chosen = [self.catalog legacyShapeOfKey:key number:0]; { NSString *b = chosen != nil ? [self.catalog buttonOfDefaultShape:chosen] : nil; NSArray *list = b != nil ? [self.catalog defaultButtonWithIdentifier:b].shapes : nil; chosen = number < (NSInteger)[list count] ? [list[(NSUInteger)number] identifier] : nil; }'),
    'a missing former key taken as 0': ('		if (stored == nil || !TSIntegerOf(stored, &number) || number < 0)\n			continue;', '		if (stored != nil && (!TSIntegerOf(stored, &number) || number < 0))\n			continue;'),
    'the shape shown anyway written as chosen': ('		if (![shape isUsable] || TSLaTeXPanelIdentifiersMatch(button.implicitShape.identifier, chosen))', '		if (![shape isUsable])'),
    'kinds of numbers ignored': ('		if (first == nil || second == nil || TSIsTruthValue(first) != TSIsTruthValue(second))\n			return NO;', '		if (first == nil || second == nil)\n			return NO;'),
    'fractions as whole numbers': ('		if (CFNumberIsFloatType((__bridge CFNumberRef)first) != CFNumberIsFloatType((__bridge CFNumberRef)second))\n			return NO;\n', ''),
    'a shape not changed is written again': ('		if (oldShape != nil && !rescuedElement && [shapesBefore[normalized] isEqual:shape]', '		if (NO && oldShape != nil && !rescuedElement && [shapesBefore[normalized] isEqual:shape]'),
    'the element rescued loses its keys': ('		NSDictionary *oldShape = place != nil ? TSAs(', '		NSDictionary *oldShape = place != nil && !rescuedElement ? TSAs('),
    'a duplicate of a shape not shown is deleted as a shape': ('[shown containsObject:TSLaTeXPanelNormalizedIdentifier(duplicate)]', 'YES'),
    'the shortened list is not read again': ('		BOOL same = [read isEqualToArray:shapes];', '		BOOL same = YES;'),
    'a shape left out moves an element not shown': ('			|| ![own isEqual:shape] || at == NSNotFound || (NSInteger)at <= lastHidden)', '			|| ![own isEqual:shape] || at == NSNotFound)'),
    'the shapes not listed have no places when saving': ('	if (!rescued) {\n		NSMutableArray *read', '	if (NO) {\n		NSMutableArray *read'),
    'Reset Button drops what the button does not show': ('		} else if (![gone containsObject:TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(list[i]) ?: @"")])\n			[merged addObject:list[i]];', '		}'),
    'Reset Button moves an unknown shape to the end': ('	if (!TSElementsComeFirst(merged, items, elements)) {', '	if (YES) {'),
    'Reset Button refills the places behind a repeat': ('	if (!TSElementsComeFirst(merged, items, elements)) {', '	if (NO) {'),
    'Reset Button puts every shape in the first place': ('			if (next < [elements count])\n				[merged addObject:elements[next++]];', '			while (next < [elements count])\n				[merged addObject:elements[next++]];'),
    "Reset Button leaves the places of the user's shapes": ('			[gone addObject:normalized];\n			[places addIndex:i];\n', '			[gone addObject:normalized];\n'),
    'another group counted as usable': ('	NSString *legacyKey = [self.catalog legacyKeyOfGroup:TSLaTeXPanelGroupCustomized];\n	NSArray *entries = legacyKey != nil ? TSAs(completion[legacyKey], [NSArray class]) : nil;\n	if (entries == nil)\n		return;', '	NSString *legacyKey = [self.catalog legacyKeyOfGroup:TSLaTeXPanelGroupCustomized];\n	NSArray *entries = legacyKey != nil ? TSAs(completion[legacyKey], [NSArray class]) : nil;\n	if (TSAs(completion[@"Math"], [NSArray class]) != nil)\n		(*usable)++;\n	if (entries == nil)\n		return;'),
    'Placed: a default ID recognized': ('	return [places containsObject:key] && identifier != nil && TSLaTeXPanelIsUserIdentifier(identifier);', '	return [places containsObject:key] && identifier != nil;'),
    'Placed: any key taken for a place': ('	return [places containsObject:key] && identifier != nil && TSLaTeXPanelIsUserIdentifier(identifier);', '	return identifier != nil && TSLaTeXPanelIsUserIdentifier(identifier);'),
    'Placed: shown before the custom buttons': ('		if (buttons[normalized] != nil)\n			continue;\n		NSString *group = self.groupOfPlace[key];', '		NSString *group = self.groupOfPlace[key];'),
    'Placed: only recognized items occupy': ('		[occupied addObject:key];\n		if (!TSIsRecognizedPlaced(key, item, self.places))\n			continue;\n', '		if (!TSIsRecognizedPlaced(key, item, self.places))\n			continue;\n		[occupied addObject:key];\n'),
    'Placed: changes written in Buttons': ('		if (place != nil) {\n			if (!TSContainerIsSound(current, TSPlacedKey))', '		if (NO) {\n			if (!TSContainerIsSound(current, TSPlacedKey))'),
    'Placed: changed by the soundness of Custom': ('	if (self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)] != nil)\n		return self.canChangePlacedButtons;\n', ''),
    'Placed: added over an ID in use': ('		|| !TSLaTeXPanelIsUserIdentifier(button.identifier) || [self recognizedItemCountOf:button.identifier in:current] > 0)', '		|| !TSLaTeXPanelIsUserIdentifier(button.identifier))'),
    'Placed: added in a place occupied': ('|| !TSContainerIsSound(current, TSPlacedKey) || current[TSPlacedKey][key] != nil', '|| !TSContainerIsSound(current, TSPlacedKey)'),
    'Placed: moved beside a repeat': ('	if (![self.places containsObject:to] || placed[to] != nil || [self recognizedItemCountOf:identifier in:current] != 1)', '	if (![self.places containsObject:to] || placed[to] != nil)'),
    'Placed: moving offered beside a repeat': ('TSContainerIsSound(current, TSPlacedKey) && [self recognizedItemCountOf:identifier in:current] == 1;', 'TSContainerIsSound(current, TSPlacedKey);'),
    'Placed: moved to a place occupied': ('	if (![self.places containsObject:to] || placed[to] != nil || [self', '	if (![self.places containsObject:to] || [self'),
    'Placed: deleting asks nothing': ('		if (made == nil || [self lostUnknownItemsFrom:current to:made] > 0)\n			return nil;\n		return made;\n	}];\n}\n\n// The stored value with a button of the user', '		if (made == nil)\n			return nil;\n		return made;\n	}];\n}\n\n// The stored value with a button of the user'),
    'Placed: an empty Placed kept': ('			[placed removeObjectForKey:key];\n	return [placed count] ? placed : nil;', '			[placed removeObjectForKey:key];\n	return placed;'),
    'Placed: unknown items inside a recognized item not told apart': ('		if ([key isKindOfClass:[NSString class]] && TSIsRecognizedPlaced(key, placed[key], self.places))\n			button(', '		if (NO)\n			button('),
    'export: the inside of Placed not checked': ('			if (!TSIsRecognizedPlaced(key, item, places))\n				continue;\n			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);', '			continue;\n			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);'),
    'import: Placed counted without its place': ('			items[[NSString stringWithFormat:@"P:%@:%@", key,', '			items[[NSString stringWithFormat:@"P:%@%@", @"",'),
    'Reset All keeps Placed': ('	[candidate removeObjectForKey:TSPlacedKey];\n	candidate[TSVersionKey]', '	candidate[TSVersionKey]'),
    'Import keeps the present Placed': ('	[candidate removeObjectForKey:TSPlacedKey];\n	for (NSString *key in file)', '	for (NSString *key in file)'),
    'migration: Placed alone not skipped': (' || current[TSPlacedKey] != nil) {', ') {'),
    'marks: an empty entry can be reset': ('	return [self isButtonContentChanged:identifier] || [self isButtonChoiceChanged:identifier];', '	return [self storedItemOfDefaultButton:identifier] != nil;'),
    'marks: a choice is a change': ('		if (![key isEqual:TSChosenKey])\n			return YES;', '		if (YES)\n			return YES;'),
    'Placed: deleting leaves the items in Placed': ('	return [self value:current settingPlaced:[self placedOf:current without:[NSSet setWithObject:TSLaTeXPanelNormalizedIdentifier(identifier)]]];', '	return [self value:current settingPlaced:TSAs(current[TSPlacedKey], [NSDictionary class])];'),
    'export: an item of Placed not shown advised as shown': ('			BOOL hidden = [placedSeen containsObject:normalized];', '			BOOL hidden = NO;'),
    'former Custom: its own place not kept': ('		if ([self.places containsObject:own] && placed[own] == nil) {', '		if (NO) {'),
    'former Custom: only the Document page': ('	for (NSString *key in self.placeKeys)\n		if (![self.groupOfPlace[key] isEqualToString:TSLaTeXPanelGroupCustomized])\n			[order addObject:key];\n', ''),
    'former Custom: the unplaced dropped': ('		[kept addObject:items[i]];\n	}];', '	}];'),
    'former Custom: the repeats as the first placed too': ('			if (item != nil && !same && ![self value:current hasItem:item]) {', '			if (item != nil) {'),
    'former Custom: a repeat with something else lost': ('				[items addObject:TSItemWithNewIdentifiers(item)];\n				[tags addObject:@(-1)];\n', ''),
    'former Custom: only renamed lost': ('	BOOL named = [title length] > 0 &&', '	BOOL named = NO &&'),
    'former Custom: renamed back to its name kept': ('![title isEqualToString:[self.catalog formerCustomTitleOfButton:identifier] ?: @""]', 'YES'),
    'migration: no backup before the former Custom is taken': ('			if ([self keepInBackups:current] == nil) {\n				held = YES;\n				return nil;\n			}\n', ''),
    'former names: the name of a button not shown': ('	if (original == nil)\n		shapes = TSShapesWithButtonName(shapes, TSAs(entry[TSTitleKey], [NSString class]));', ''),
    'repeats in Placed left sharing an identifier': ('			if (split) {\n				placed[key] = TSItemWithNewIdentifiers(item);', '			if (split) {\n				(void)0;'),
    'repeats in Placed split when the same': ('		if (same) {\n			[placed removeObjectForKey:key];', '		if (same) {\n			placed[key] = TSItemWithNewIdentifiers(item);'),
    'empty to delete judged by the item shown': ('		if (!TSIsRecognizedPlaced(key, placed[key], self.places) || !TSLaTeXPanelIdentifiersMatch(TSElementIdentifier(placed[key]), identifier))\n			continue;\n		NSDictionary *entry',
        '		if (!TSIsRecognizedPlaced(key, placed[key], self.places) || ![key isEqual:self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)]])\n			continue;\n		NSDictionary *entry'),
    'former Custom: a button TeXShop came with placed as it is': ('	if (identifier != nil && TSLaTeXPanelIsUserIdentifier(identifier))\n		return element;', '	if (identifier != nil)\n		return element;'),
    'former Custom: its name lost': ('TSShapesWithButtonName(shapes, named ? title : nil)', 'TSShapesWithButtonName(shapes, nil)'),
    'migration: a pair as it came taken as changed': ('		if (titleAsItCame && i < [commands count] && [command isEqualToString:commands[i]])\n			continue;', '		if (NO)\n			continue;'),
    'migration: a pair judged by another place': ('		BOOL titleAsItCame = i < [titles count] && [title isEqualToString:titles[i]];', '		BOOL titleAsItCame = [titles containsObject:title];'),
    'migration: the title kept over a command with a name': ('		BOOL ownTitle = titleAsItCame && TSLaTeXPanelInsertedName(command) != nil;', '		BOOL ownTitle = NO;'),
    'migration: the buttons of the user not placed': ('	*placedOut = [placed count] ? placed : nil;\n}', '	*placedOut = nil;\n}'),
    'former Custom: the shape chosen then not read': ('														  chosenShapeIdentifier:TSAs(element[TSChosenKey], [NSString class])', '														  chosenShapeIdentifier:nil'),
    'former Custom: read by the number in its identifier': ('	TSLaTeXPanelButton *former = identifier != nil ? [self.catalog formerCustomButtonWithIdentifier:identifier] : nil;',
                                                            '	TSLaTeXPanelButton *former = identifier != nil ? [self.catalog formerCustomButtonWithIdentifier:[NSString stringWithFormat:@"Customized.%ld", (long)MAX(0, [[identifier substringFromIndex:MIN([identifier length], (NSUInteger)11)] integerValue])]] : nil;'),
    'former Custom: an unknown identifier not kept': ('		if (unknown)\n			continue;\n		[taken addIndex:i];', '		[taken addIndex:i];'),
    'former Custom: only the shapes changed taken': ('		if (front != nil && shape == front)\n			chosen = own.identifier;\n		[shapes addObject:own];', '		if (front != nil && shape == front)\n			chosen = own.identifier;\n		if (shape == front || !shape.isDefault || ![shape.command isEqual:shape.defaultCommand])\n			[shapes addObject:own];'),
    'repeats: the same kept in a place not shown': ('		if (same) {\n			[placed removeObjectForKey:key];', '		if (same) {\n			(void)0;'),
    'held: the record written without backups': ('		return TSLaTeXPanelMigrationResultHeld;\n', '		(void)0;\n'),
    'held: the change written without backups': ('			if ([self keepInBackups:current] == nil) {\n				held = YES;\n				return nil;\n			}', '			if ([self keepInBackups:current] == nil) {\n				held = YES;\n				return next;\n			}'),
    'former Custom: an emptied button dropped': ('	if (asItCame)\n		return nil;', '	if (asItCame || front == nil)\n		return nil;'),
    'repeats: compared with the first only': ('		for (id one in items)\n			same = same || TSLaTeXPanelPropertyListsEqual(one, item);', '		same = TSLaTeXPanelPropertyListsEqual(items.firstObject, item);'),
    'former Custom: repeats compared with the first only': ('			for (id one in earlier[normalized])\n				same = same || TSLaTeXPanelPropertyListsEqual(one, element);', '			same = TSLaTeXPanelPropertyListsEqual(earlier[normalized].firstObject, element);'),
    'migration: the repeats made one after the former Custom placed': ('		NSDictionary *merged = [self valueSplittingRepeatedPlaced:repaired split:NO] ?: repaired;', '		NSDictionary *merged = repaired;'),
    'migration: new identifiers before the former Custom is compared': ('		NSDictionary *merged = [self valueSplittingRepeatedPlaced:repaired split:NO] ?: repaired;', '		NSDictionary *merged = [self valueSplittingRepeatedPlaced:repaired split:YES] ?: repaired;'),
    'migration: the repeats with something else left sharing an identifier': ('		NSDictionary *next = [self valueSplittingRepeatedPlaced:taken split:YES] ?: taken;', '		NSDictionary *next = taken;'),
    'held: the alert without the folder': ('							 [backupFolder.path stringByAbbreviatingWithTildeInPath]];', '							 @""];'),
    'containers: a broken one kept at launch': ('		NSDictionary *repaired = [self valueRepairingContainers:current] ?: current;', '		NSDictionary *repaired = current;'),
    'migration: the former Custom not taken first': ('		NSDictionary *taken = [self valueTakingFormerCustomList:merged] ?: merged;', '		NSDictionary *taken = merged;'),
    'keys inside a shape are not counted': ('					add([NSString stringWithFormat:@"%@.%@", at, key], element[key]);', '					(void)at;'),
    'Default: the shape rescued is the first': ('	TSLaTeXPanelShape *first = TSRescueShapeOf(original);\n	BOOL none', '	TSLaTeXPanelShape *first = [original.shapes firstObject];\n	BOOL none'),
    'Default: read from the stored entry': ('chosenShapeIdentifier:chosen\n								   defaultShapeIdentifier:original.defaultShapeIdentifier];',
                                            'chosenShapeIdentifier:chosen\n								   defaultShapeIdentifier:TSAs(entry[@"Default"], [NSString class]) ?: original.defaultShapeIdentifier];'),
    'Default: kept by its place': ('chosenShapeIdentifier:chosen\n								   defaultShapeIdentifier:original.defaultShapeIdentifier];',
                                   'chosenShapeIdentifier:chosen\n								   defaultShapeIdentifier:(original.defaultShape != nil && [shapes count] > [original.shapes indexOfObject:original.defaultShape] ? shapes[[original.shapes indexOfObject:original.defaultShape]].identifier : nil)];'),
}
button_source = source_file(root, 'TSLaTeXPanelButton.m')
# Mutations of the buttons (TSLaTeXPanelButton.m), checked by the same checks.
BUTTON_MUTATIONS = {
    'Default: ignored by the implicit shape': ('	TSLaTeXPanelShape *preferred = [self defaultShape];\n	if ([preferred isUsable])', '	TSLaTeXPanelShape *preferred = [self defaultShape];\n	if (NO && [preferred isUsable])'),
    'Default: a draft taken': ('	TSLaTeXPanelShape *preferred = [self defaultShape];\n	if ([preferred isUsable])', '	TSLaTeXPanelShape *preferred = [self defaultShape];\n	if (preferred != nil)'),
    'Default: not carried by a change': ('												   shapes:shapes chosenShapeIdentifier:self.chosenShapeIdentifier defaultShapeIdentifier:self.defaultShapeIdentifier];',
                                         '												   shapes:shapes chosenShapeIdentifier:self.chosenShapeIdentifier defaultShapeIdentifier:nil];'),
    'duplicate: the copy shows its first shape': ('	if (index != NSNotFound && index < [shapes count] && !TSLaTeXPanelIdentifiersMatch', '	if (NO && index != NSNotFound && index < [shapes count] && !TSLaTeXPanelIdentifiersMatch'),
    'duplicate: a Chosen of a draft taken again': ('	if (index != NSNotFound && index < [shapes count] && !TSLaTeXPanelIdentifiersMatch(duplicate.displayedShape.identifier, shapes[index].identifier))',
                                                    '	if (index != NSNotFound && index < [shapes count])'),
}


def run(store_text, button_text=None):
    with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-store-') as tmp:
        tmp = Path(tmp)
        source = tmp / 'TSLaTeXPanelStore.m'
        source.write_text(store_text, encoding='utf-8')
        button = button_source
        if button_text is not None:
            button = tmp / 'TSLaTeXPanelButton.m'
            button.write_text(button_text, encoding='utf-8')
        binary = tmp / 'LaTeXPanelStoreChecks'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wno-unused-function', '-framework', 'Cocoa', '-I', str(root / 'Tests'), *include_args(root),
                        str(root / 'Tests/LaTeXPanelStoreChecks.m'), str(source), str(source_file(root, 'TSLaTeXPanelCatalog.m')),
                        str(button), str(source_file(root, 'TSLaTeXPanelPage.m')), str(source_file(root, 'TSLibraryRepair.m')), '-o', str(binary)], check=True)
        home = tmp / 'home'; home.mkdir()
        private = tmp / 'tmp'; private.mkdir()
        env = dict(os.environ, CFFIXED_USER_HOME=str(home), HOME=str(home), TMPDIR=str(private) + '/')
        return subprocess.run([str(binary), str(root / 'Resources/LaTeXPanel/DefaultButtons.plist'),
                               str(root / 'Tests/Fixtures/LaTeXPanelBundledCompletion.plist'), str(tmp / 'work'), str(root / 'Resources/LaTeXPanel/Pages')],
                              capture_output=True, text=True, timeout=120, env=env)


original = store_source.read_text(encoding='utf-8')
result = run(original)
print(result.stdout, end=''); print(result.stderr, end='', file=sys.stderr)
assert result.returncode == 0, 'the LaTeX Panel store checks failed'
# The alert of a migration held (audit 3-3) in the 12 languages: both texts translated, the folder once in the second.
import json as _json
HELD = ('The LaTeX Panel\u2019s buttons could not be carried over.',
        'TeXShop could not save a backup of the LaTeX Panel\u2019s settings in \u201c%@\u201d. Your settings have not been changed. Make sure that you can write to that folder, then open TeXShop again.')
languages = sorted((root / 'Resources/Interfaces').glob('*.lproj/Localizable.strings'))
assert len(languages) == 12, languages
for strings in languages:
    table = _json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(strings)], capture_output=True, check=True).stdout)
    assert all(key in table for key in HELD), 'the alert of a migration held is not in %s' % strings.parent.name
    assert table[HELD[1]].count('%@') == 1 and '%' not in table[HELD[0]], 'the alert of a migration held: %s' % strings.parent.name
    assert strings.parent.name == 'en.lproj' or table[HELD[0]] != HELD[0], 'the alert of a migration held is not translated in %s' % strings.parent.name
    # What the fourth audit asked of the wording: the folder in 「」 in Japanese, no word of again twice.
    body, name = table[HELD[1]], strings.parent.name
    assert name != 'ja.lproj' or '「%@」' in body, 'the Japanese alert puts the folder in 「」'
    assert name != 'fr.lproj' or 'Vos réglages n’ont pas été modifiés' in body, 'the French alert: Vos réglages n’ont pas été modifiés'
    assert name != 'zh_CN.lproj' or '未能迁移' in table[HELD[0]], 'the Chinese alert: 未能迁移'
    for word in [{'en.lproj': 'again', 'ko.lproj': '다시', 'de.lproj': 'erneut', 'ro.lproj': 'din nou'}.get(name)] if name in ('en.lproj', 'ko.lproj', 'de.lproj', 'ro.lproj') else []:
        assert body.count(word) <= 1, 'the alert says %s twice in %s' % (word, name)
delegate = (root / 'Sources/App/TSAppDelegate.m').read_text(encoding='utf-8')
assert delegate.count('migrateIfNeeded] == TSLaTeXPanelMigrationResultHeld') == 1 and delegate.count('TSLaTeXPanelHeldMigrationAlert(') == 1, \
    'the app says once at launch that the migration is held'
print('PASS: the alert of a migration held is in the 12 languages')


def check_pages():
    """The pages TeXShop comes with (Resources/LaTeXPanel/Pages): written as the panel exports a page, with every
    description in LaTeXPanelPages.strings of every language, and nothing else there; bundled with the application."""
    folder = root / 'Resources/LaTeXPanel/Pages'
    files = sorted(folder.glob('*.json'))
    assert [f.name for f in files] == ['plain TeX.json'], files
    described = set()
    for file in files:
        page = _json.loads(file.read_text(encoding='utf-8'))
        assert page['format'] == 'TeXShop LaTeX Panel Page' and page['version'] == 1 and page['title'] == file.stem, file.name
        places = [(b['row'], b['column']) for b in page['buttons']]
        assert places == [(r, c) for r in range(1, 7) for c in range(1, 7)], '%s: a button in each of the 36 places, in order' % file.name
        shapes = [s for b in page['buttons'] for s in b['shapes']]
        assert all(s['title'] and s['content'] and s['description'] and s['description'].isascii() for s in shapes), file.name
        described |= {s['description'] for s in shapes}
    for strings in sorted((root / 'Resources/Interfaces').glob('*.lproj/LaTeXPanelPages.strings')):
        table = _json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(strings)], capture_output=True, check=True).stdout)
        name = strings.parent.name
        assert set(table) == described, '%s: %s' % (name, set(table) ^ described)
        assert all(table.values()) and (name != 'en.lproj' or all(k == v for k, v in table.items())), name
    assert len(list((root / 'Resources/Interfaces').glob('*.lproj/LaTeXPanelPages.strings'))) == 12
    project = (root / 'TeXShop.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
    assert project.count('/* LaTeXPanelPages.strings in Resources */,') == 1 and project.count('/* TSLaTeXPanelPage.m in Sources */,') == 1
    assert project.count('.lproj/LaTeXPanelPages.strings;') == 12 and 'lastKnownFileType = folder; path = Resources/LaTeXPanel;' in project
    print('PASS: the pages TeXShop comes with, and their descriptions in 12 languages')


check_pages()
if '--mutations' in sys.argv:
    only = [o for a in sys.argv if a.startswith('--only=') for o in a[len('--only='):].split(',')]
    for name, (before, after) in MUTATIONS.items():
        if only and not any(o in name for o in only):
            continue
        assert original.count(before) == 1, name
        r = run(original.replace(before, after))
        assert r.returncode != 0, 'mutation went unnoticed: ' + name
        print('DETECTED %s: %s' % (name, ([l for l in r.stderr.splitlines() if 'FAIL' in l] or ['failed'])[0]))
    button_original = button_source.read_text(encoding='utf-8')
    for name, (before, after) in BUTTON_MUTATIONS.items():
        if only and not any(o in name for o in only):
            continue
        assert button_original.count(before) == 1, name
        r = run(original, button_original.replace(before, after))
        assert r.returncode != 0, 'mutation went unnoticed: ' + name
        print('DETECTED %s: %s' % (name, ([l for l in r.stderr.splitlines() if 'FAIL' in l] or ['failed'])[0]))
