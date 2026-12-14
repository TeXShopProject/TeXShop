#!/usr/bin/env python3
"""The store of the LaTeX Panel's buttons, its catalog and its title rules (LaTeXPanelStoreChecks.m), offscreen with
defaults in memory and the folders of a temporary home: overlaying the stored differences on the catalog, keeping them
small, the four states of the stored value, Import, Export, Reset All and leaving the read-only state, changes made
elsewhere, and taking completion.plist and LaTeXPanelShapes in once. The catalog in the source tree must be what
make-latexpanel-catalog.py makes.

  --mutations   also check that the checks find deliberate faults
  --only=A,B     with --mutations, only those whose names contain A or B"""
from pathlib import Path
import os, subprocess, sys, tempfile
from source_tree import include_args, source_file
root = Path(__file__).resolve().parents[1]
store_source = source_file(root, 'TSLaTeXPanelStore.m')
MUTATIONS = {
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
    'the limit advised beside a deletion that keeps to it': ('[deleted count] > 0 && [seen count] - [deleted count] <= TSLaTeXPanelCustomLimit', 'NO'),
    'Reset Button keeps the element that looks as it came': ('			if (![key isEqualToString:TSIDKey] && ![key isEqualToString:TSCommandKey])\n				element[key] = oldShape[key];', '			if (![key isEqualToString:TSIDKey])\n				element[key] = oldShape[key];'),
    'a repeat past 30 by its own place': ('			BOOL beyond = [ranks[normalized] unsignedIntegerValue] >= TSLaTeXPanelCustomLimit;', '			BOOL beyond = !hidden && [seen count] >= TSLaTeXPanelCustomLimit;'),
    'an unknown choice is not counted': ('		if (choice != nil && !TSLaTeXPanelIsUserIdentifier(choice) && ![self isDefaultShape:choice ofButton:original])', '		if (NO)'),
    'a title of a button not custom counted twice': ('		for (NSString *key in custom ? @[TSChosenKey, TSTitleKey] : @[TSChosenKey])', '		for (NSString *key in @[TSChosenKey, TSTitleKey])'),
    'the shape rescued is added beside its element': ('		if (slot != nil)\n			shown[TSLaTeXPanelNormalizedIdentifier(first)] = slot;\n', ''),
    'former numbers by the present order': ('			NSString *chosen = [self.catalog legacyShapeOfButton:identifier number:number];', '			NSString *chosen = number < (NSInteger)[original.shapes count] ? original.shapes[(NSUInteger)number].identifier : nil;'),
    'former command into the present first shape': ('	NSString *former = [self.catalog legacyShapeOfButton:original.identifier number:0];', '	NSString *former = [original.shapes firstObject].identifier;'),
    'former number 0 always kept': ('(number == 0 && TSLaTeXPanelIdentifiersMatch(button.implicitShape.identifier, chosen))', 'NO'),
    'former number 0 never kept': ('(number == 0 && TSLaTeXPanelIdentifiersMatch(button.implicitShape.identifier, chosen))', 'number == 0'),
    'thirty-one accepted': ('if ([seen count] > TSLaTeXPanelCustomLimit)', 'if ([seen count] > TSLaTeXPanelCustomLimit + 1)'),
    'kinds of numbers ignored': ('		if (first == nil || second == nil || TSIsTruthValue(first) != TSIsTruthValue(second))\n			return NO;', '		if (first == nil || second == nil)\n			return NO;'),
    'fractions as whole numbers': ('		if (CFNumberIsFloatType((__bridge CFNumberRef)first) != CFNumberIsFloatType((__bridge CFNumberRef)second))\n			return NO;\n', ''),
    'a custom button not changed is written again': ('		else if (old != nil && [overlay.buttons[normalized] isEqual:button])', '		else if (NO)'),
    'a shape not changed is written again': ('		if (oldShape != nil && !rescuedElement && [shapesBefore[normalized] isEqual:shape]', '		if (NO && oldShape != nil && !rescuedElement && [shapesBefore[normalized] isEqual:shape]'),
    'the element rescued loses its keys': ('		NSDictionary *oldShape = place != nil ? TSAs(', '		NSDictionary *oldShape = place != nil && !rescuedElement ? TSAs('),
    'Reset Button of a custom button drops its later elements': ('[self entryResettingButton:original old:old] ?: @{TSIDKey:', 'nil ?: @{TSIDKey:'),
    'a duplicate of a shape not shown is deleted as a shape': ('[shown containsObject:TSLaTeXPanelNormalizedIdentifier(duplicate)]', 'YES'),
    'a button past 30 is reset first': ('				if (beyond) {\n', '				if (NO) {\n'),
    'the shortened list is not read again': ('		BOOL same = [read isEqualToArray:shapes];', '		BOOL same = YES;'),
    'a shape left out moves an element not shown': ('			|| ![own isEqual:shape] || at == NSNotFound || (NSInteger)at <= lastHidden)', '			|| ![own isEqual:shape] || at == NSNotFound)'),
    'the shapes not listed have no places when saving': ('	if (!rescued) {\n		NSMutableArray *read', '	if (NO) {\n		NSMutableArray *read'),
    'Reset Button drops what the button does not show': ('		} else if (![gone containsObject:TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(list[i]) ?: @"")])\n			[merged addObject:list[i]];', '		}'),
    'Reset Button moves an unknown shape to the end': ('	if (!TSElementsComeFirst(merged, items, elements)) {', '	if (YES) {'),
    'Reset Button refills the places behind a repeat': ('	if (!TSElementsComeFirst(merged, items, elements)) {', '	if (NO) {'),
    'Reset Button puts every shape in the first place': ('			if (next < [elements count])\n				[merged addObject:elements[next++]];', '			while (next < [elements count])\n				[merged addObject:elements[next++]];'),
    "Reset Button leaves the places of the user's shapes": ('			[gone addObject:normalized];\n			[places addIndex:i];\n', '			[gone addObject:normalized];\n'),
    'another group counted as usable': ('	NSString *legacyKey = [self.catalog legacyKeyOfGroup:TSLaTeXPanelGroupCustomized];\n	NSArray *entries = legacyKey != nil ? TSAs(completion[legacyKey], [NSArray class]) : nil;\n	if (entries == nil)\n		return;', '	NSString *legacyKey = [self.catalog legacyKeyOfGroup:TSLaTeXPanelGroupCustomized];\n	NSArray *entries = legacyKey != nil ? TSAs(completion[legacyKey], [NSArray class]) : nil;\n	if (TSAs(completion[@"Math"], [NSArray class]) != nil)\n		(*usable)++;\n	if (entries == nil)\n		return;'),
    'keys inside a shape are not counted': ('					add([NSString stringWithFormat:@"%@.%@", at, key], element[key]);', '					(void)at;'),
}


def run(store_text):
    with tempfile.TemporaryDirectory(prefix='texshop-latexpanel-store-') as tmp:
        tmp = Path(tmp)
        source = tmp / 'TSLaTeXPanelStore.m'
        source.write_text(store_text, encoding='utf-8')
        binary = tmp / 'LaTeXPanelStoreChecks'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wno-unused-function', '-framework', 'Cocoa', '-I', str(root / 'Tests'), *include_args(root),
                        str(root / 'Tests/LaTeXPanelStoreChecks.m'), str(source), str(source_file(root, 'TSLaTeXPanelCatalog.m')),
                        str(source_file(root, 'TSLaTeXPanelButton.m')), str(source_file(root, 'TSLibraryRepair.m')), '-o', str(binary)], check=True)
        home = tmp / 'home'; home.mkdir()
        private = tmp / 'tmp'; private.mkdir()
        env = dict(os.environ, CFFIXED_USER_HOME=str(home), HOME=str(home), TMPDIR=str(private) + '/')
        return subprocess.run([str(binary), str(root / 'Resources/LaTeXPanel/DefaultButtons.plist'),
                               str(root / 'Tests/Fixtures/LaTeXPanelBundledCompletion.plist'), str(tmp / 'work')],
                              capture_output=True, text=True, timeout=120, env=env)


catalog = subprocess.run([sys.executable, str(root / 'Tests/make-latexpanel-catalog.py'), '--check'], capture_output=True, text=True)
print(catalog.stdout, end=''); print(catalog.stderr, end='', file=sys.stderr)
assert catalog.returncode == 0, 'the catalog is not what make-latexpanel-catalog.py makes'
original = store_source.read_text(encoding='utf-8')
result = run(original)
print(result.stdout, end=''); print(result.stderr, end='', file=sys.stderr)
assert result.returncode == 0, 'the LaTeX Panel store checks failed'
if '--mutations' in sys.argv:
    only = [o for a in sys.argv if a.startswith('--only=') for o in a[len('--only='):].split(',')]
    for name, (before, after) in MUTATIONS.items():
        if only and not any(o in name for o in only):
            continue
        assert original.count(before) == 1, name
        r = run(original.replace(before, after))
        assert r.returncode != 0, 'mutation went unnoticed: ' + name
        print('DETECTED %s: %s' % (name, ([l for l in r.stderr.splitlines() if 'FAIL' in l] or ['failed'])[0]))
