// The store of the LaTeX Panel's buttons (TSLaTeXPanelStore), its catalog and the title rules, with defaults kept in
// memory (TSMemoryDefaults) and the folders of a temporary home: the catalog and the cells, the buttons a stored value
// makes over the catalog, what a change writes and what it leaves, the buttons of the user's in the empty places and
// the marks of changed buttons, the four states of the stored value, Import,
// Export, Reset All and leaving the read-only state, and taking completion.plist and LaTeXPanelShapes in once.
// Usage: LaTeXPanelStoreChecks <DefaultButtons.plist> <the bundled completion.plist> <temporary folder> <the folder of pages>
#import <Cocoa/Cocoa.h>
#include <sys/stat.h>
#import "MemoryDefaults.h"
#import "TSLaTeXPanelStore.h"

// The button with a title given to each of its shapes (a button has no name of its own: its shapes have titles).
static TSLaTeXPanelButton *Named(TSLaTeXPanelButton *button, NSString *title)
{
	NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
	for (TSLaTeXPanelShape *shape in button.shapes)
		[shapes addObject:[shape shapeWithTitle:title]];
	return [button buttonWithShapes:shapes];
}

// The title given to the shape a button shows (else to its first shape).
static NSString *_Nullable NameOf(TSLaTeXPanelButton *_Nullable button)
{
	return (button.displayedShape ?: button.shapes.firstObject).title;
}

static int failures, passes;
static void Check(BOOL ok, NSString *what)
{
	if (ok)
		passes++;
	else {
		failures++;
		fprintf(stderr, "FAIL: %s\n", what.UTF8String);
	}
}

// Defaults that can let something else change the stored value at the nth read of LaTeXPanelButtons, as another
// process would, without telling (no key-value notice).
@interface TSHookedDefaults : TSMemoryDefaults
@property NSInteger readsUntilChange;
@property (copy) void (^change)(TSHookedDefaults *defaults);
@property NSInteger writes;
@end

@implementation TSHookedDefaults
- (id)objectForKey:(NSString *)key
{
	if ([key isEqual:TSLaTeXPanelButtonsKey] && self.change != nil && --self.readsUntilChange == 0) {
		void (^change)(TSHookedDefaults *) = self.change;
		self.change = nil;
		change(self);
	}
	return [super objectForKey:key];
}
- (void)setObject:(id)value forKey:(NSString *)key
{
	if ([key isEqual:TSLaTeXPanelButtonsKey])
		self.writes++;
	[super setObject:value forKey:key];
}
@end

static TSLaTeXPanelCatalog *Catalog;
static NSDictionary *Bundled;
static NSString *Work;
static NSUInteger StoreNumber;

@interface TSNotices : NSObject
@property NSMutableArray<NSNumber *> *origins;
@end
@implementation TSNotices
- (void)changed:(NSNotification *)note { [self.origins addObject:note.userInfo[TSLaTeXPanelChangeOriginKey]]; }
@end
static TSNotices *Notices;

// A store with defaults of its own and a home of its own: <work>/<n>/Library and <work>/<n>/Backups.
static TSLaTeXPanelStore *MakeStore(TSMemoryDefaults *defaults, NSString *_Nullable *_Nullable home)
{
	NSString *folder = [Work stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu", (unsigned long)++StoreNumber]];
	[NSFileManager.defaultManager createDirectoryAtPath:[folder stringByAppendingPathComponent:@"Library"] withIntermediateDirectories:YES attributes:nil error:NULL];
	if (home)
		*home = folder;
	return [[TSLaTeXPanelStore alloc] initWithDefaults:defaults catalog:Catalog
										 libraryFolder:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Library"]]
										  backupFolder:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Backups"]]];
}

static TSLaTeXPanelStore *StoreWith(id _Nullable value, TSMemoryDefaults *_Nullable *_Nullable out)
{
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	if (value)
		defaults.values[TSLaTeXPanelButtonsKey] = value;
	if (out)
		*out = defaults;
	return MakeStore(defaults, NULL);
}

// Reset Button as the settings do it: asked first, and the stored value kept in the backups, when it loses unknown
// items; `lost` tells how many.
static TSLaTeXPanelStoreWrite *_Nullable ResetAsked(TSLaTeXPanelStore *store, NSString *identifier, NSUInteger *_Nullable lost)
{
	TSLaTeXPanelReplacement *replacement = [store replacementResettingButton:identifier];
	if (lost)
		*lost = replacement.lostUnknownItemCount;
	TSLaTeXPanelStoreWrite *write = nil;
	if (replacement != nil)
		[store commitReplacement:replacement backupURL:NULL write:&write];
	return write;
}

static TSLaTeXPanelStoreWrite *_Nullable DeleteAsked(TSLaTeXPanelStore *store, NSString *identifier);

static NSArray<NSString *> *ShapeIDs(TSLaTeXPanelButton *button)
{
	return [button.shapes valueForKey:@"identifier"];
}

static NSDictionary *V(NSDictionary *rest)
{
	NSMutableDictionary *value = [rest mutableCopy];
	value[@"Version"] = @1;
	return value;
}

static NSArray<NSString *> *Backups(NSString *home)
{
	return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:[home stringByAppendingPathComponent:@"Backups"] error:NULL]
		sortedArrayUsingSelector:@selector(compare:)] ?: @[];
}

static void CheckCatalog(void)
{
	// The catalog itself is checked against the layout file by run-latexpanel-catalog.py; here what the store relies on.
	Check([Catalog.groups isEqual:(@[@"Math", @"Symbols", @"ArrowsLogic", @"Greek", @"International", @"Functions", @"Environments", @"Typeface", @"Customized", @"User"])], @"catalog: the groups in the order of the pages");
	Check([ShapeIDs([Catalog defaultButtonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"Symbols.42/emptyset", @"Symbols.42/varnothing"])], @"catalog: Symbols.42 has \\emptyset and \\varnothing");
	Check([[Catalog buttonIdentifierOfTag:33 inGroup:@"Greek"] isEqual:@"Greek.33"] && [[Catalog buttonIdentifierOfTag:43 inGroup:@"Greek"] isEqual:@"Greek.43"], @"catalog: a button is at the tag of its identifier");
	Check([Catalog buttonIdentifierOfTag:30 inGroup:@"Greek"] == nil && [Catalog buttonIdentifierOfTag:40 inGroup:@"International"] == nil && [Catalog buttonIdentifierOfTag:34 inGroup:@"Functions"] == nil,
		  @"catalog: the empty places have no button");
	// The Document page: 18 buttons TeXShop comes with in tags 0-17, empty places 18-29; the twelve custom buttons
	// TeXShop came with are kept as the pairs of the bundled completion.plist, each a command the page has.
	NSArray *list = Bundled[[Catalog legacyKeyOfGroup:@"Customized"]];
	NSMutableArray *pairs = [NSMutableArray array];
	for (NSUInteger i = 0; i < [Catalog.legacyCustomTitles count]; i++)
		[pairs addObjectsFromArray:@[Catalog.legacyCustomTitles[i], Catalog.legacyCustomCommands[i]]];
	Check([pairs isEqual:list] && [list count] == 24, @"catalog: the twelve custom buttons TeXShop came with, as the bundled completion.plist has them");
	NSMutableArray *document = [NSMutableArray array];
	for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:@"Customized"])
		[document addObject:button.displayedShape.command];
	Check([document count] == 18 && [[Catalog buttonIdentifierOfTag:17 inGroup:@"Customized"] isEqual:@"Customized.17"] && [Catalog buttonIdentifierOfTag:18 inGroup:@"Customized"] == nil
		  && [[Catalog emptyTagsOfGroup:@"Customized"] isEqual:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(18, 18)]]
		  && [document[0] hasPrefix:@"\\part{"] && [document[6] hasPrefix:@"\\part*{"] && [document[15] hasPrefix:@"\\maketitle"]
		  && [ShapeIDs([Catalog defaultButtonWithIdentifier:@"Customized.5"]) isEqual:(@[@"Customized.5/paragraph", @"Customized.5/subparagraph"])],
		  [NSString stringWithFormat:@"catalog: the Document page has its 18 buttons and 18 empty places %@", document]);
	Check([[Catalog legacyShapeOfKey:@"Omega" number:1] isEqual:@"Greek.43/varOmega"] && [Catalog legacyKeyOfGroup:@"Functions"] == nil, @"catalog: LaTeXPanelShapes keys and completion.plist keys");
	Check([Catalog rowsOfGroup:@"Customized"] == 6 && [Catalog columnsOfGroup:@"Customized"] == 6, @"catalog: the Document page has 6 rows of 6");
}

static void CheckTitles(void)
{
	Check([TSLaTeXPanelInsertedName(@"\\begin{figure}x") isEqual:@"figure"] && [TSLaTeXPanelInsertedName(@"\\section*{#SEL#}") isEqual:@"\\section*"]
		  && TSLaTeXPanelInsertedName(@"\\café") == nil && TSLaTeXPanelInsertedName(@"plain") == nil, @"titles: the name of what a text inserts");
	// A text of more commands than one is not named by the first; the arguments of one command are its own.
	Check(TSLaTeXPanelInsertedName(@"\\bigl(#SEL##INS#\\bigr)") == nil && TSLaTeXPanelInsertedName(@"\\left\\{#SEL#\\right.") == nil
		  && TSLaTeXPanelInsertedName(@"\\bigl[#SEL#\\bigr]") == nil && TSLaTeXPanelInsertedName(@"\\langle #SEL#\\rangle ") == nil
		  && [TSLaTeXPanelDerivedTitle(@"\\bigl(#SEL##INS#\\bigr)") isEqual:@"\\bigl(\\bigr)"]
		  && [TSLaTeXPanelInsertedName(@"\\sqrt[\u2022]{#SEL#}") isEqual:@"\\sqrt"] && [TSLaTeXPanelInsertedName(@"\\frac{\\alpha}{\u2022}") isEqual:@"\\frac"]
		  && [TSLaTeXPanelInsertedName(@"\\includegraphics[width=\\linewidth]{#SEL#}") isEqual:@"\\includegraphics"], @"titles: a text of more commands than one is not named by the first");
	Check([TSLaTeXPanelTextTitle(@"abcdefghijklmnop") isEqual:@"abcdefghijkl…"] && [TSLaTeXPanelTextTitle(@"abcdefghijkl") isEqual:@"abcdefghijkl"], @"titles: 12 visible characters, … only when more follow");
	Check([TSLaTeXPanelTextTitle(@"  \n​\t\n  ab c  \nlater") isEqual:@"ab c"], @"titles: the first line with visible characters, without invisible ones at its ends");
	Check([TSLaTeXPanelTextTitle(@"#SEL##INS#") isEqual:@"#SEL##INS#"] && TSLaTeXPanelTextTitle(@" \n ") == nil, @"titles: tokens alone, or blank");
	// The tokens are found once in the text as it is: what joins around a token taken out is kept (ninth audit 02).
	NSDictionary<NSString *, NSString *> *joined = @{@"#IN#SEL#S#": @"#INS#", @"#SE#INS#L#": @"#SEL#", @"#PA#SEL#STE#": @"#PASTE#",
		@"#IN#PASTE#S#x": @"#INS#x", @"##SEL#INS##": @"#INS##", @"#SEL##INS#": @""};
	for (NSString *command in joined) {
		NSString *plain = TSLaTeXPanelPlainCommand(command), *title = TSLaTeXPanelTextTitle(command), *name = TSLaTeXPanelShapeName(command);
		NSString *expected = [joined[command] length] ? joined[command] : nil;
		Check([plain isEqual:joined[command]] && (expected != nil ? [title isEqual:expected] && [name isEqual:expected]
												  : [title isEqual:command] && [name isEqual:command]),
			  [NSString stringWithFormat:@"titles: %@ loses only the tokens it has (%@ | %@ | %@)", command, plain, title, name]);
	}
	Check([TSLaTeXPanelShapeName(@" ") isEqual:TSLaTeXPanelBlankTitle()] && [TSLaTeXPanelShapeName(@"\t\n") isEqual:TSLaTeXPanelBlankTitle()]
		  && [TSLaTeXPanelBlankTitle() length] > 0, @"names of shapes: blank is named by the word for blank (ninth audit 01)");
	Check([TSLaTeXPanelTextTitle(@"\U0001F468‍\U0001F469‍\U0001F467#SEL#x") isEqual:@"\U0001F468‍\U0001F469‍\U0001F467x"], @"titles: a family emoji is one character with its joiners");
	Check([TSLaTeXPanelTextTitle(@"a​b​c​d​e​f​g​h​i​j​k​l​m") isEqual:@"a​b​c​d​e​f​g​h​i​j​k​l…"],
		  @"titles: invisible characters between are kept and not counted");
	TSLaTeXPanelButton *empty = [Catalog defaultButtonWithIdentifier:@"Symbols.42"];
	Check([[Catalog faceOfButton:empty language:nil].pictureName isEqual:@"m7"], @"faces: a symbol shows its picture");
	TSLaTeXPanelButton *changed = [empty buttonWithCommand:@"\\varnothing{}" ofShape:@"Symbols.42/emptyset"];
	Check([[Catalog faceOfButton:changed language:nil].pictureName isEqual:@"m7"], @"faces: a symbol whose command changed keeps its picture");
	Check([[Catalog faceOfButton:[empty buttonWithChosenShapeIdentifier:@"Symbols.42/varnothing"] language:nil].pictureName isEqual:@"m7v2"], @"faces: the picture of the shape chosen");
	Check([[Catalog faceOfButton:[Catalog defaultButtonWithIdentifier:@"Functions.19"] language:@"Base"].title isEqual:@"lim inf"], @"faces: a function shows its short title");
	Check([[Catalog faceOfButton:[Catalog defaultButtonWithIdentifier:@"Environments.0"] language:@"ja"].title isEqual:@"itemize"], @"faces: an environment shows its name");
	NSString *sectionTitle = [Catalog faceOfButton:[Catalog defaultButtonWithIdentifier:@"Customized.2"] language:nil].title;
	Check([sectionTitle isEqual:@"\\section"], [NSString stringWithFormat:@"faces: a button of the Document page shows its command (%@)", sectionTitle]);
	// Drafts only: every shape of the button emptied.
	TSLaTeXPanelButton *draft = [Catalog defaultButtonWithIdentifier:@"Customized.0"];
	for (TSLaTeXPanelShape *shape in [Catalog defaultButtonWithIdentifier:@"Customized.0"].shapes)
		draft = [draft buttonWithCommand:@"" ofShape:shape.identifier];
	draft = Named(draft, @"Section");
	TSLaTeXPanelFace *face = [Catalog faceOfButton:draft language:nil];
	Check([face.title isEqual:@"Section"] && [face.accessibilityLabel isEqual:@"Section"] && !face.enabled, @"faces: a button of drafts only keeps its name and cannot be pressed");
	TSLaTeXPanelButton *emptyTitle = [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:@"Customized"
		shapes:@[[[[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:@"\\chapter{#SEL#}" defaultCommand:nil pictureName:nil] shapeWithTitle:@""]] chosenShapeIdentifier:nil];
	Check([[Catalog faceOfButton:emptyTitle language:nil].title isEqual:@"\\chapter"], @"faces: an empty name is no name");
	NSString *upper = @"u:6F1E2B9C-3D4A-4B5C-8D6E-7F8091A2B3C4";
	Check(TSLaTeXPanelIdentifiersMatch(upper, upper.lowercaseString) && [upper.lowercaseString hasPrefix:@"u:"] && TSLaTeXPanelIsUserIdentifier(upper.lowercaseString)
		  && !TSLaTeXPanelIsUserIdentifier(@"u:not-a-uuid") && !TSLaTeXPanelIdentifiersMatch(@"Symbols.42", @"symbols.52"), @"identifiers: UUIDs in either case, the others as they are");
}

static void CheckOverlay(void)
{
	NSString *mine = @"u:6F1E2B9C-3D4A-4B5C-8D6E-7F8091A2B3C4";
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"\\varnothing{}"},
		@{@"ID": mine.lowercaseString, @"Command": @"\\myempty"}, @{@"ID": @"Greek.45/hbar"}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"dup"}]}}}), NULL);
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Symbols.42"];
	Check([ShapeIDs(button) isEqual:(@[@"Symbols.42/varnothing", mine.lowercaseString, @"Symbols.42/emptyset"])] && [button.shapes[0].command isEqual:@"\\varnothing{}"],
		  [NSString stringWithFormat:@"overlay: listed shapes first, another button's shape and a repeated one left out, the rest after %@", ShapeIDs(button)]);
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing"}], @"Removed": @[@"Symbols.42/varnothing", @"Greek.45/hbar"]}}}), NULL);
	Check([ShapeIDs([store buttonWithIdentifier:@"Symbols.42"]) isEqual:@[@"Symbols.42/emptyset"]], @"overlay: removed wins over listed, another button's removed shape does nothing");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Removed": @[@"Symbols.42/varnothing", @"Symbols.42/emptyset"]}}}), NULL);
	Check([ShapeIDs([store buttonWithIdentifier:@"Symbols.42"]) isEqual:@[@"Symbols.42/emptyset"]], @"overlay: with no shape left, the first shape it came with is shown");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing"}, @{@"ID": @"Symbols.42/emptyset"}], @"Chosen": @"Symbols.42/emptyset"}}}), NULL);
	Check([[store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier isEqual:@"Symbols.42/emptyset"], @"overlay: Chosen follows its shape by identifier, not by place");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Removed": @[@"Symbols.42/varnothing"], @"Chosen": @"Symbols.42/varnothing"}}}), NULL);
	Check([[store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier isEqual:@"Symbols.42/emptyset"], @"overlay: Chosen of a removed shape shows the first usable one");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @""}]}}}), NULL);
	Check([[store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier isEqual:@"Symbols.42/varnothing"], @"overlay: a draft is not shown; the next usable shape is");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @42, @"Greek.45": @{@"Shapes": @42}}}), NULL);
	Check([[store buttonWithIdentifier:@"Symbols.42"] isEqual:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]] && [[store buttonWithIdentifier:@"Greek.45"] isEqual:[Catalog defaultButtonWithIdentifier:@"Greek.45"]],
		  @"overlay: entries of the wrong type are not used");
	// A later version's catalog with a third shape: it reaches a button the user changed, at the end.
	NSMutableDictionary *plist = [[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:[Work stringByAppendingPathComponent:@"../DefaultButtons.plist"]]
		options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL] mutableCopy];
	for (NSMutableDictionary *group in plist[@"Groups"])
		for (NSMutableDictionary *entry in group[@"Buttons"])
			if ([entry[@"ID"] isEqual:@"Symbols.42"])
				[entry[@"Shapes"] addObject:[@{@"ID": @"Symbols.42/O", @"Command": @"\\O"} mutableCopy]];
	TSLaTeXPanelCatalog *later = [[TSLaTeXPanelCatalog alloc] initWithPropertyList:plist];
	TSLaTeXPanelStore *laterStore = [[TSLaTeXPanelStore alloc] initWithDefaults:({ TSMemoryDefaults *d = [TSMemoryDefaults new];
		d.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing"}, @{@"ID": @"Symbols.42/emptyset"}]}}}); d; })
		catalog:later libraryFolder:[NSURL fileURLWithPath:Work] backupFolder:[NSURL fileURLWithPath:Work]];
	Check([ShapeIDs([laterStore buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"Symbols.42/varnothing", @"Symbols.42/emptyset", @"Symbols.42/O"])], @"overlay: a shape added in a later version comes at the end");
	// The Document page as any other: its buttons from Buttons; Custom, the list of the former layout, is not read.
	store = StoreWith(V(@{@"Buttons": @{@"Customized.5": @{@"Chosen": @"Customized.5/subparagraph"}}, @"Custom": @[@{@"ID": @"Customized.3", @"Title": @"x"}]}), NULL);
	Check([[[store buttonsOfGroup:@"Customized"] valueForKey:@"identifier"] count] == 18 && [[store buttonWithIdentifier:@"Customized.5"].displayedShape.identifier isEqual:@"Customized.5/subparagraph"]
		  && NameOf([store buttonWithIdentifier:@"Customized.3"]) == nil && [[store buttonOfTag:2 inGroup:@"Customized"].identifier isEqual:@"Customized.2"],
		  @"overlay: the Document page shows its 18 buttons from Buttons; a leftover Custom is not read");
	NSString *broken = @"u:00000000-0000-0000-0000-000000000001";
	store = StoreWith(V(@{@"Placed": @{@"Customized.20": @{@"ID": broken, @"Title": @"T"}}}), NULL);
	TSLaTeXPanelButton *empty = [store buttonWithIdentifier:broken];
	Check(empty != nil && empty.shapes.count == 0 && !empty.usable && [[store placedButtonOfTag:20 inGroup:@"Customized"] isEqual:empty],
		  @"overlay: a button of the user's with no shape is shown in an empty place of the Document page, and cannot be pressed");
}

static void CheckWrites(void)
{
	TSMemoryDefaults *defaults;
	TSLaTeXPanelStore *store = StoreWith(nil, &defaults);
	// The panel: the shape shown when none is kept writes nothing; another is kept; choosing the first again keeps it
	// in so many words, and the entry stays.
	Check([store chooseShape:@"Symbols.42/emptyset" ofButton:@"Symbols.42"] == TSLaTeXPanelChoiceUnchanged && defaults.values[TSLaTeXPanelButtonsKey] == nil,
		  @"choice: the shape shown when none is kept writes nothing");
	Check([store chooseShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"] == TSLaTeXPanelChoiceSaved
		  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:(@{@"Version": @1, @"Buttons": @{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing"}}, @"ImportedCompletion": @{@"Result": @"skipped"}})],
		  [NSString stringWithFormat:@"choice: another shape is kept, with the record that completion.plist was skipped %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	Check([store chooseShape:@"Symbols.42/emptyset" ofButton:@"Symbols.42"] == TSLaTeXPanelChoiceSaved
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] isEqual:@{@"Chosen": @"Symbols.42/emptyset"}], @"choice: an explicit choice of the first shape stays");
	Check([store chooseShape:@"Symbols.42/nothing" ofButton:@"Symbols.42"] == TSLaTeXPanelChoiceUnavailable, @"choice: a shape that is gone is not available");
	// Writing a button as it came, with no choice: its entry goes, and only then.
	TSLaTeXPanelStoreWrite *write = [store updateButton:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]];
	Check(write != nil && [defaults.values[TSLaTeXPanelButtonsKey] objectForKey:@"Buttons"] == nil && [write.previousValue[@"Buttons"][@"Symbols.42"] isEqual:@{@"Chosen": @"Symbols.42/emptyset"}],
		  @"compaction: a button as it came, with no choice kept, leaves Buttons; the write tells the value before");
	// Nothing changed writes nothing, and adds no record.
	store = StoreWith(nil, &defaults);
	Check([store updateButton:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]] == nil && defaults.values[TSLaTeXPanelButtonsKey] == nil, @"a change to what is stored writes nothing, not even the record");
	// The §2.2 example: varnothing first, no choice kept: emptyset, the default shape, is shown wherever it is.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing"}, @{@"ID": @"Symbols.42/emptyset"}]}}}), &defaults);
	Check([store chooseShape:@"Symbols.42/emptyset" ofButton:@"Symbols.42"] == TSLaTeXPanelChoiceUnchanged, @"choice: the default shape, not first in the present order, is the one chosen when none is kept");
	Check([store chooseShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"] == TSLaTeXPanelChoiceSaved, @"choice: the other one, first, is written");
	// Unknown items stay: keys, shapes, removed shapes; a default shape changed is written with its command.
	NSDictionary *unknownEntry = @{@"Shapes": @[@{@"ID": @"Symbols.42/future"}], @"Removed": @[@"Symbols.42/gone"], @"Later": @YES, @"Chosen": @"Symbols.42/future"};
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": unknownEntry, @"Future.1": @{@"x": @1}}, @"TopLater": @"keep"}), &defaults);
	TSLaTeXPanelButton *math6 = [store buttonWithIdentifier:@"Symbols.42"];
	[store updateButton:[math6 buttonWithCommand:@"\\varnothing{}" ofShape:@"Symbols.42/varnothing"]];
	NSDictionary *value = defaults.values[TSLaTeXPanelButtonsKey];
	// The unknown shape stays first, before the shapes read after it (fifth audit 02).
	Check([value[@"Buttons"][@"Symbols.42"] isEqual:(@{@"Shapes": @[@{@"ID": @"Symbols.42/future"}, @{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\varnothing{}"}],
		@"Removed": @[@"Symbols.42/gone"], @"Later": @YES, @"Chosen": @"Symbols.42/future"})] && value[@"Buttons"][@"Future.1"] && [value[@"TopLater"] isEqual:@"keep"],
		  [NSString stringWithFormat:@"unknown items stay through a change %@", value]);
	[store updateButton:math6];
	value = defaults.values[TSLaTeXPanelButtonsKey];
	Check([value[@"Buttons"][@"Symbols.42"] isEqual:(@{@"Shapes": @[@{@"ID": @"Symbols.42/future"}], @"Removed": @[@"Symbols.42/gone"], @"Later": @YES, @"Chosen": @"Symbols.42/future"})],
		  [NSString stringWithFormat:@"compaction: back as it came, the unknown items keep the entry %@", value[@"Buttons"][@"Symbols.42"]]);
	// Removing the shape kept as chosen forgets the choice in the same write.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing"}}}), &defaults);
	[store removeShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] isEqual:@{@"Removed": @[@"Symbols.42/varnothing"]}], @"removing the shape chosen forgets the choice");
	Check([store removeShape:@"Symbols.42/emptyset" ofButton:@"Symbols.42"] == nil, @"the last shape is never removed");
	// The shape shown in place of a chosen draft is removed: the choice stays as stored.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @""}, @{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"u:00000000-0000-0000-0000-0000000000AA", @"Command": @"\\x"}], @"Chosen": @"Symbols.42/varnothing"}}}), &defaults);
	Check([[store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier isEqual:@"Symbols.42/emptyset"], @"a chosen draft shows the first usable shape");
	[store removeShape:@"Symbols.42/emptyset" ofButton:@"Symbols.42"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"][@"Chosen"] isEqual:@"Symbols.42/varnothing"], @"removing the shape shown in place of a chosen draft keeps the choice");
	// A choice of a shape that is not there, as it came from elsewhere, stays through a removal of another shape.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"u:00000000-0000-0000-0000-0000000000AB", @"Command": @"\\y"}], @"Chosen": @"u:00000000-0000-0000-0000-0000000000FF"}}}), &defaults);
	[store removeShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"][@"Chosen"] isEqual:@"u:00000000-0000-0000-0000-0000000000FF"], @"a choice of a shape not there stays as stored");
	// Every shape removed: the first one shown in their place, and changed, comes back from Removed in the same write.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Removed": @[@"Symbols.42/emptyset", @"Symbols.42/varnothing"]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithCommand:@"\\emptyset{}" ofShape:@"Symbols.42/emptyset"]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] isEqual:(@{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\emptyset{}"}], @"Removed": @[@"Symbols.42/varnothing"]})],
		  [NSString stringWithFormat:@"a shape shown in place of none, changed, leaves Removed at once %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"]]);
	// Every shape removed, and the one shown in their place under an empty command: a new shape writes it out.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @""}], @"Removed": @[@"Symbols.42/emptyset", @"Symbols.42/varnothing"]}}}), &defaults);
	TSLaTeXPanelButton *rescued = [store buttonWithIdentifier:@"Symbols.42"];
	TSLaTeXPanelShape *added = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"u:00000000-0000-0000-0000-0000000000D1" command:@"\\o" defaultCommand:nil pictureName:nil];
	[store updateButton:[rescued buttonWithShapes:[rescued.shapes arrayByAddingObject:added]]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] isEqual:(@{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"u:00000000-0000-0000-0000-0000000000D1", @"Command": @"\\o"}], @"Removed": @[@"Symbols.42/varnothing"]})],
		  [NSString stringWithFormat:@"a shape added beside the one shown in place of none writes that one out first %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"]]);
	// A button of the Document page is written in Buttons as any other, and Reset Button takes it back.
	store = StoreWith(nil, &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Customized.2"] buttonWithCommand:@"\\section{#SEL#}" ofShape:@"Customized.2/section"]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Customized.2"] isEqual:(@{@"Shapes": @[@{@"ID": @"Customized.2/section", @"Command": @"\\section{#SEL#}"}]})]
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil && [store isButtonContentChanged:@"Customized.2"],
		  [NSString stringWithFormat:@"document: a change is written in Buttons %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	[store resetButton:@"Customized.2"];
	Check(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil && [[store buttonWithIdentifier:@"Customized.2"] isEqual:[Catalog defaultButtonWithIdentifier:@"Customized.2"]],
		  @"document: Reset Button takes it back");
	Check(![store canDeleteButton:@"Customized.2"] && [store deleteButton:@"Customized.2"] == nil, @"document: a button TeXShop comes with is never deleted");
	// Undo of the first write from no value: the value written, with Version and the record, stays as the record keeps.
	store = StoreWith(nil, &defaults);
	[store chooseShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"];
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:nil expecting:defaults.values[TSLaTeXPanelButtonsKey]];
	Check(undo != nil && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:(@{@"Version": @1, @"ImportedCompletion": @{@"Result": @"skipped"}})], @"undo: back to no change keeps Version and the record");
	Check([store restoreValue:undo.previousValue expecting:@{@"Version": @2}] == nil, @"undo: nothing when the stored value is not the one expected");
}

static void CheckStates(void)
{
	TSMemoryDefaults *defaults;
	NSDictionary *newer = @{@"Version": @2, @"Buttons": @{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing"}}, @"ImportedCompletion": @{@"Result": @"imported", @"Size": @3}, @"Top": @1};
	TSLaTeXPanelStore *store = StoreWith(newer, &defaults);
	Check(store.state == TSLaTeXPanelStoredStateNewer && store.readOnly && [[store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier isEqual:@"Symbols.42/varnothing"],
		  @"states: a newer value is read only and shown as far as understood");
	Check([store chooseShape:@"Symbols.42/emptyset" ofButton:@"Symbols.42"] == TSLaTeXPanelChoiceNotSaved && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:newer]
		  && [store migrateIfNeeded] == TSLaTeXPanelMigrationResultReadOnly && [store updateButton:[Catalog defaultButtonWithIdentifier:@"Greek.45"]] == nil
		  && [store exportedDataWithProblems:NULL] == nil && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:newer], @"states: read only: a choice is inserted, nothing is written or exported");
	for (id broken in @[@"broken", @{@"Version": @"broken", @"Extra": @"keep"}, @{@"Extra": @1}, @{@"Version": @0}, @{@"Version": @YES}, @{@"Version": @1.5}]) {
		store = StoreWith(broken, &defaults);
		Check(store.state == TSLaTeXPanelStoredStateBroken && store.readOnly && [store migrateIfNeeded] == TSLaTeXPanelMigrationResultReadOnly
			  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:broken] && [[store buttonWithIdentifier:@"Symbols.42"] isEqual:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]],
			  [NSString stringWithFormat:@"states: %@ is broken: the defaults shown, nothing written, no migration", broken]);
	}
	// Leaving a broken value with Import: the file's unknown keys stay, the record says skipped, the value is backed up.
	NSString *home;
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = @"broken";
	store = MakeStore(defaults, &home);
	TSLaTeXPanelReplacement *replacement = [store replacementImporting:@{@"Version": @1, @"Extra": @"keep"} kind:NULL problems:NULL];
	// A backup that cannot be made changes nothing.
	[@"" writeToFile:[home stringByAppendingPathComponent:@"Backups"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
	Check([store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultBackupFailed && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:@"broken"],
		  @"recovery: when the backup fails, nothing changes");
	[NSFileManager.defaultManager removeItemAtPath:[home stringByAppendingPathComponent:@"Backups"] error:NULL];
	NSURL *backup = nil;
	Check(replacement.recovery && [store commitReplacement:replacement backupURL:&backup write:NULL] == TSLaTeXPanelCommitResultCommitted
		  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:(@{@"Version": @1, @"Extra": @"keep", @"ImportedCompletion": @{@"Result": @"skipped"}})]
		  && [[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfURL:backup] options:0 format:NULL error:NULL] isEqual:@"broken"],
		  @"recovery: Import over a broken value keeps the file's keys, records skipped and backs the string up");
	NSString *exported = [[NSString alloc] initWithData:[store exportedDataWithProblems:NULL] encoding:NSUTF8StringEncoding];
	Check([exported containsString:@"Extra"] && ![exported containsString:@"ImportedCompletion"], @"recovery: the kept key is exported, the record is not");
	// Leaving a newer value with Reset All: its sound record is carried, nothing else.
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = newer;
	store = MakeStore(defaults, &home);
	replacement = [store replacementResettingAll];
	Check([store commitReplacement:replacement backupURL:&backup write:NULL] == TSLaTeXPanelCommitResultCommitted
		  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:(@{@"Version": @1, @"ImportedCompletion": @{@"Result": @"imported", @"Size": @3}})]
		  && [[NSDictionary dictionaryWithContentsOfURL:backup] isEqual:newer], @"recovery: Reset All over a newer value carries its record only, and backs it all up");
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @3, @"ImportedCompletion": @"odd"};
	store = MakeStore(defaults, &home);
	[store commitReplacement:[store replacementResettingAll] backupURL:NULL write:NULL];
	Check([defaults.values[TSLaTeXPanelButtonsKey] isEqual:(@{@"Version": @1, @"ImportedCompletion": @{@"Result": @"skipped"}})], @"recovery: a record of another shape becomes skipped");
}

static void CheckReplacing(void)
{
	TSMemoryDefaults *defaults;
	NSString *home;
	// Reset All: Buttons and a leftover Custom go with what is unknown in them; the record and unknown top-level keys stay.
	NSDictionary *value = V(@{@"Buttons": @{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing", @"Later": @1}, @"Future.1": @{}}, @"Custom": @[@{@"ID": @"Future.2"}],
							  @"ImportedCompletion": @{@"Result": @"none"}, @"Top": @"keep"});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = value;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	TSLaTeXPanelReplacement *replacement = [store replacementResettingAll];
	// Counted by the recognized items (§2.4): Symbols.42 goes; Custom, not read, is an unknown item.
	Check(replacement.changedButtonCount == 0 && replacement.lostChangeCount == 1 && replacement.lostUnknownItemCount == 3 && replacement.needsBackup && !replacement.recovery,
		  [NSString stringWithFormat:@"reset all: counts %lu changes, %lu removed, %lu unknown items", (unsigned long)replacement.changedButtonCount,
		   (unsigned long)replacement.lostChangeCount, (unsigned long)replacement.lostUnknownItemCount]);
	NSURL *backup = nil;
	[store commitReplacement:replacement backupURL:&backup write:NULL];
	Check([defaults.values[TSLaTeXPanelButtonsKey] isEqual:(@{@"Version": @1, @"ImportedCompletion": @{@"Result": @"none"}, @"Top": @"keep"})]
		  && [[NSDictionary dictionaryWithContentsOfURL:backup] isEqual:value] && [backup.lastPathComponent hasPrefix:@"LaTeXPanelButtons-"], @"reset all: what goes and what stays, the whole value in the backups");
	store = MakeStore(defaults = [TSMemoryDefaults new], &home);
	replacement = [store replacementResettingAll];
	Check(!replacement.needsBackup && [store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultCommitted && Backups(home).count == 0,
		  @"reset all: with no value there is no backup");
	// The stored value changed while the confirmation was shown: made again.
	store = StoreWith(V(@{}), &defaults);
	replacement = [store replacementResettingAll];
	[defaults setObject:V(@{@"Top": @2}) forKey:TSLaTeXPanelButtonsKey];
	Check([store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultChanged && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:V(@{@"Top": @2})],
		  @"replacing: a value changed meanwhile asks for a new confirmation");
	// Import: the three kinds; the former format is broken; Version alone is sound.
	TSLaTeXPanelFileKind kind;
	NSArray *problems;
	Check(TSLaTeXPanelCheckValue(Bundled, Catalog, NULL) == TSLaTeXPanelFileKindBroken && TSLaTeXPanelCheckValue(@{@"Version": @1}, Catalog, NULL) == TSLaTeXPanelFileKindCurrent
		  && TSLaTeXPanelCheckValue(@{@"Version": @2}, Catalog, NULL) == TSLaTeXPanelFileKindNewer && TSLaTeXPanelCheckValue(@[], Catalog, NULL) == TSLaTeXPanelFileKindBroken,
		  @"import: completion.plist is broken, Version alone is this version, Version 2 is newer");
	Check(TSLaTeXPanelCheckValue(V(@{@"Custom": @42, @"Buttons": @{@"Customized.0": @{@"Chosen": @"Customized.0/part"}}}), Catalog, NULL) == TSLaTeXPanelFileKindCurrent,
		  @"import: a leftover Custom is not read; a button of the Document page in Buttons is sound");
	TSLaTeXPanelCheckValue(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @42}, @"Future.1": @{@"Shapes": @42}}, @"Placed": @{@"Customized.20": @{@"ID": @"u:00000000-0000-0000-0000-000000000009", @"Shapes": @7}}}), Catalog, &problems);
	Check([problems isEqual:(@[@"Buttons.Symbols.42.Shapes", @"Placed.Customized.20.Shapes (u:00000000-0000-0000-0000-000000000009)"])], [NSString stringWithFormat:@"import: problems named by place %@", problems]);
	// Export, import and export again: the same, with unknown items.
	NSDictionary *rich = V(@{@"Buttons": @{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing", @"Later": @1}, @"Future.1": @{@"Shapes": @42}},
							 @"Placed": @{@"Customized.18": @{@"ID": @"u:00000000-0000-0000-0000-000000000005", @"Shapes": @[@{@"ID": @"u:00000000-0000-0000-0000-000000000006"}]}, @"Future.2": @{@"ID": @"Future.2", @"Anything": @[@1]}}});
	store = StoreWith(rich, &defaults);
	NSData *first = [store exportedDataWithProblems:NULL];
	TSLaTeXPanelStore *other = StoreWith(nil, &defaults);
	replacement = [other replacementImporting:[NSPropertyListSerialization propertyListWithData:first options:0 format:NULL error:NULL] kind:&kind problems:NULL];
	Check(replacement.changedButtonCount > 0 && [other commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultCommitted, @"import: committed");
	Check([[other exportedDataWithProblems:NULL] isEqual:first], @"export, import, export: the same");
	TSLaTeXPanelButton *user = [other buttonWithIdentifier:@"u:00000000-0000-0000-0000-000000000005"];
	Check(user.shapes.count == 1 && [user.shapes[0].command isEqual:@""], @"import: a shape of the user's with no command is a draft that stays");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Title": @"x"}}}), NULL);
	Check([store exportedDataWithProblems:&problems] == nil && [problems isEqual:@[@"Buttons.Symbols.42.Title"]], @"export: a value that would not import is not exported");
	Check([[NSPropertyListSerialization propertyListWithData:[StoreWith(nil, NULL) exportedDataWithProblems:NULL] options:0 format:NULL error:NULL] isEqual:@{@"Version": @1}], @"export: no value exports Version alone");
}

static void CheckOutside(void)
{
	TSMemoryDefaults *defaults;
	TSLaTeXPanelStore *store = StoreWith(nil, &defaults);
	[Notices.origins removeAllObjects];
	[NSNotificationCenter.defaultCenter addObserver:Notices selector:@selector(changed:) name:TSLaTeXPanelButtonsDidChangeNotification object:store];
	[defaults setObject:V(@{@"Buttons": @{@"Greek.45": @{@"Chosen": @"Greek.45/hslash"}}}) forKey:TSLaTeXPanelButtonsKey];
	Check([Notices.origins isEqual:@[@(TSLaTeXPanelChangeOriginExternal)]] && [[store buttonWithIdentifier:@"Greek.45"].displayedShape.identifier isEqual:@"Greek.45/hslash"],
		  @"outside: a change of the defaults is taken in and told");
	// Changed without a notice, then a write: taken in first, and the write made on it.
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Symbols.20": @{@"Chosen": @"Symbols.20/leqq"}}});
	[store chooseShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"];
	NSDictionary *buttons = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"];
	Check(buttons[@"Symbols.20"] != nil && buttons[@"Symbols.42"] != nil && buttons[@"Greek.45"] == nil
		  && [Notices.origins isEqual:(@[@(TSLaTeXPanelChangeOriginExternal), @(TSLaTeXPanelChangeOriginExternal), @(TSLaTeXPanelChangeOriginPanel)])],
		  [NSString stringWithFormat:@"outside: a write reads the value again first %@ %@", buttons, Notices.origins]);
	[NSNotificationCenter.defaultCenter removeObserver:Notices];
	// Changed between the decision and the write: decided again on the new value.
	TSHookedDefaults *hooked = [TSHookedDefaults new];
	store = MakeStore(hooked, NULL);
	hooked.readsUntilChange = 2;
	hooked.change = ^(TSHookedDefaults *d) { d.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Greek.45": @{@"Chosen": @"Greek.45/hslash"}}}); };
	[store chooseShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"];
	buttons = hooked.values[TSLaTeXPanelButtonsKey][@"Buttons"];
	Check(buttons[@"Greek.45"] != nil && buttons[@"Symbols.42"] != nil, @"outside: a value changed just before the write is kept, and the change made on it");
}

static NSString *PutLegacy(NSString *home, id _Nullable completion)
{
	NSString *folder = [home stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel"];
	[NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
	NSString *file = [folder stringByAppendingPathComponent:@"completion.plist"];
	if ([completion isKindOfClass:NSData.class])
		[completion writeToFile:file atomically:YES];
	else if (completion)
		[[NSPropertyListSerialization dataWithPropertyList:completion format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL] writeToFile:file atomically:YES];
	return file;
}

static NSDictionary *Migrated(id _Nullable completion, NSDictionary *_Nullable shapes, TSLaTeXPanelMigrationResult *result, TSLaTeXPanelStore *_Nullable *_Nullable out)
{
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	if (shapes)
		defaults.values[TSLaTeXPanelLegacyShapesKey] = shapes;
	NSString *home;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	if (completion)
		PutLegacy(home, completion);
	*result = [store migrateIfNeeded];
	if (out)
		*out = store;
	return defaults.values[TSLaTeXPanelButtonsKey];
}

static NSDictionary *With(NSString *key, id value)
{
	NSMutableDictionary *completion = [Bundled mutableCopy];
	completion[key] = value;
	return completion;
}

static void CheckMigration(void)
{
	TSLaTeXPanelMigrationResult result;
	TSLaTeXPanelStore *store;
	NSDictionary *shapes = @{@"emptyset": @1, @"Omega": @1, @"hbar": @0, @"leqslant": @9, @"nothing": @1};
	// No file: none, and the former choices are taken (the key stays).
	NSDictionary *value = Migrated(nil, shapes, &result, &store);
	Check(result == TSLaTeXPanelMigrationResultNone && [value[@"ImportedCompletion"][@"Result"] isEqual:@"none"]
		  && [value[@"Buttons"] isEqual:(@{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing"}, @"Greek.43": @{@"Chosen": @"Greek.43/varOmega"}})],
		  [NSString stringWithFormat:@"migration: no file: none, and LaTeXPanelShapes as Chosen %@", value]);
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultNotNeeded, @"migration: once only");
	// As TeXShop came with it: imported with nothing to change.
	value = Migrated(Bundled, nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultImported && value[@"Buttons"] == nil && value[@"Placed"] == nil && value[@"Custom"] == nil && [value[@"ImportedCompletion"][@"Size"] integerValue] > 0
		  && value[@"ImportedCompletion"][@"Date"] != nil, @"migration: the bundled file: imported, nothing changed, its date and size kept");
	// Only the custom buttons are taken: entries of the other groups changed (one only in its spaces, the first ten of
	// Symbols among them) leave their buttons as this version has them; the record and the former choices are kept.
	NSMutableArray *math = [Bundled[@"Math"] mutableCopy];
	math[6] = @"\\emptyset ";
	math[54] = @42;
	NSMutableDictionary *others = [With(@"Math", math) mutableCopy];
	NSMutableArray *greek = [Bundled[@"Greek"] mutableCopy];
	greek[40] = @"\\Omega";
	others[@"Greek"] = greek;
	NSMutableArray *symbols = [Bundled[@"Symbols"] mutableCopy];
	symbols[1] = @"\\big\\lbrace";
	symbols[8] = @"\\vert";
	symbols[10] = @"\\dots";
	[symbols addObject:@"\\stray"];
	others[@"Symbols"] = symbols;
	others[@"Functions1"] = @[@"\\mysin"];
	value = Migrated(others, shapes, &result, &store);
	BOOL asCame = YES;
	for (NSString *group in Catalog.groups)
		for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:group])
			if (![group isEqual:@"Customized"])
				asCame = asCame && [[[store buttonWithIdentifier:button.identifier].shapes valueForKey:@"command"] isEqual:[button.shapes valueForKey:@"command"]];
	Check(result == TSLaTeXPanelMigrationResultImported && [value[@"ImportedCompletion"][@"Result"] isEqual:@"imported"] && value[@"Placed"] == nil
		  && [value[@"Buttons"] isEqual:(@{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing"}, @"Greek.43": @{@"Chosen": @"Greek.43/varOmega"}})] && asCame,
		  [NSString stringWithFormat:@"migration: the other groups are not taken, only the former choices %@", value]);
	// The other groups alone, without the custom buttons: nothing usable.
	value = Migrated(@{@"Math": math, @"Symbols": symbols}, nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable && value[@"Buttons"] == nil && [value[@"ImportedCompletion"][@"Result"] isEqual:@"unusable"],
		  [NSString stringWithFormat:@"migration: a file of other groups only: unusable, nothing taken %@", value]);
	// A custom button changed: taken.
	NSMutableArray *renamed = [Bundled[@"Customized"] mutableCopy];
	renamed[1] = @"\\mysection";
	NSDictionary *changedCustom = With(@"Customized", renamed);
	// The custom buttons: in so many words none; only unusable pairs; some usable; 17 pairs; renamed and empty. A pair as
	// TeXShop came with it at its place is a button of the Document page already; any other is a button of the user's
	// in the empty places of the Document page, then of the other pages.
	value = Migrated(With(@"Customized", @[]), nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultImported && value[@"Placed"] == nil && value[@"Custom"] == nil, @"migration: Customized = () keeps the Document page as it is");
	value = Migrated(@{@"Customized": @[@42, @"x"]}, nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable && value[@"Placed"] == nil && [value[@"ImportedCompletion"][@"Result"] isEqual:@"unusable"], @"migration: only unusable pairs: unusable");
	value = Migrated(With(@"Customized", @[@42, @"x"]), nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable && value[@"Placed"] == nil && value[@"Buttons"] == nil,
		  @"migration: unusable pairs beside the other groups: unusable, as the other groups are not taken");
	NSMutableArray *pairs = [Bundled[@"Customized"] mutableCopy];
	pairs[0] = @7;
	value = Migrated(With(@"Customized", pairs), nil, &result, &store);
	Check(result == TSLaTeXPanelMigrationResultImported && value[@"Placed"] == nil && [store buttonsOfGroup:@"Customized"].count == 18,
		  [NSString stringWithFormat:@"migration: the first pair unusable, the others as they came: nothing placed %@", value]);
	NSMutableArray *seventeen = [NSMutableArray array];
	for (int i = 0; i < 17; i++) [seventeen addObjectsFromArray:@[[NSString stringWithFormat:@"T%d", i], [NSString stringWithFormat:@"\\c%d", i]]];
	value = Migrated(With(@"Customized", seventeen), nil, &result, &store);
	NSDictionary<NSNumber *, TSLaTeXPanelButton *> *document = [store placedButtonsOfGroup:@"Customized"];
	NSUInteger elsewhere = 0;
	for (NSString *group in Catalog.groups)
		if (![group isEqual:@"Customized"])
			elsewhere += [store placedButtonsOfGroup:group].count;
	Check([value[@"Placed"] count] == 16 && document.count == 16 && elsewhere == 0 && [NameOf(document[@18]) isEqual:@"T0"] && [NameOf(document[@33]) isEqual:@"T15"]
		  && [document[@18].displayedShape.command isEqual:@"\\c0"] && TSLaTeXPanelIsUserIdentifier(document[@18].identifier),
		  [NSString stringWithFormat:@"migration: 17 usable pairs: the first 16, in the empty places of the Document page %@", value[@"Placed"]]);
	NSMutableArray *last = [NSMutableArray array];
	for (int i = 0; i < 16; i++) [last addObjectsFromArray:@[@1, @2]];
	[last addObjectsFromArray:@[@"T16", @"\\c16"]];
	Migrated(@{@"Customized": last}, nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable, @"migration: only the 17th pair usable: nothing taken");
	pairs = [Bundled[@"Customized"] mutableCopy];
	pairs[1] = @"";
	pairs[3] = @"plain text";
	pairs[4] = @"My title";
	[pairs addObjectsFromArray:@[@"Odd"]];
	value = Migrated(With(@"Customized", pairs), nil, &result, &store);
	document = [store placedButtonsOfGroup:@"Customized"];
	TSLaTeXPanelButton *section = document[@18], *subsection = document[@19], *mine = document[@20];
	Check([value[@"Placed"] count] == 3 && [NameOf(section) isEqual:@"Section"] && ![section isUsable] && [section.shapes.firstObject.command isEqual:@""]
		  && [NameOf(subsection) isEqual:@"Subsection"] && [subsection.displayedShape.command isEqual:@"plain text"]
		  && [NameOf(mine) isEqual:@"My title"] && [mine.displayedShape.command isEqual:Bundled[@"Customized"][5]]
		  && [[store buttonWithIdentifier:@"Customized.2"] isEqual:[Catalog defaultButtonWithIdentifier:@"Customized.2"]],
		  [NSString stringWithFormat:@"migration: (Section, \"\") a draft named Section, a title it came with over plain text stays, a new title stays, in the empty places; the odd one out is left %@", value[@"Placed"]]);
	// A broken file: unusable, and the former choices taken.
	value = Migrated([@"not a property list" dataUsingEncoding:NSUTF8StringEncoding], shapes, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable && value[@"Buttons"][@"Symbols.42"] != nil, @"migration: a broken file is unusable; the former choices are taken");
	// Cannot be read now: nothing recorded, and done at the next launch.
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	NSString *home;
	store = MakeStore(defaults, &home);
	[NSFileManager.defaultManager createDirectoryAtPath:[home stringByAppendingPathComponent:@"Library/TeXShop"] withIntermediateDirectories:YES attributes:nil error:NULL];
	[NSFileManager.defaultManager createSymbolicLinkAtPath:[home stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel"] withDestinationPath:@"/nonexistent/volume" error:NULL];
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultUnreadable && defaults.values[TSLaTeXPanelButtonsKey] == nil, @"migration: LatexPanel a broken link: nothing recorded");
	[NSFileManager.defaultManager removeItemAtPath:[home stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel"] error:NULL];
	[NSFileManager.defaultManager createDirectoryAtPath:[home stringByAppendingPathComponent:@"Elsewhere"] withIntermediateDirectories:YES attributes:nil error:NULL];
	[NSFileManager.defaultManager createSymbolicLinkAtPath:[home stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel"] withDestinationPath:[home stringByAppendingPathComponent:@"Elsewhere"] error:NULL];
	[NSFileManager.defaultManager createSymbolicLinkAtPath:[home stringByAppendingPathComponent:@"Elsewhere/completion.plist"] withDestinationPath:@"/nonexistent/completion.plist" error:NULL];
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultUnreadable && defaults.values[TSLaTeXPanelButtonsKey] == nil, @"migration: the file a broken link: nothing recorded");
	[NSFileManager.defaultManager removeItemAtPath:[home stringByAppendingPathComponent:@"Elsewhere/completion.plist"] error:NULL];
	[[NSPropertyListSerialization dataWithPropertyList:changedCustom format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL] writeToFile:[home stringByAppendingPathComponent:@"Elsewhere/completion.plist"] atomically:YES];
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultImported && [[store placedButtonOfTag:18 inGroup:@"Customized"].displayedShape.command isEqual:@"\\mysection"]
		  && NameOf([store placedButtonOfTag:18 inGroup:@"Customized"]) == nil,
		  @"migration: through a link that leads to the file again: imported; a command with a name shows the name");
	chmod([home stringByAppendingPathComponent:@"Library"].fileSystemRepresentation, 0);
	TSLaTeXPanelStore *locked = MakeStore([TSMemoryDefaults new], &home);
	chmod([home stringByAppendingPathComponent:@"Library"].fileSystemRepresentation, 0);
	Check([locked migrateIfNeeded] == TSLaTeXPanelMigrationResultUnreadable, @"migration: a folder that cannot be read: nothing recorded");
	chmod([home stringByAppendingPathComponent:@"Library"].fileSystemRepresentation, 0755);
	// Changes made in the settings come first.
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Greek.45": @{@"Chosen": @"Greek.45/hslash"}}});
	defaults.values[TSLaTeXPanelLegacyShapesKey] = shapes;
	store = MakeStore(defaults, &home);
	PutLegacy(home, With(@"Math", math));
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultSkipped
		  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:V(@{@"Buttons": @{@"Greek.45": @{@"Chosen": @"Greek.45/hslash"}}, @"ImportedCompletion": @{@"Result": @"skipped"}})]
		  && [defaults.values[TSLaTeXPanelLegacyShapesKey] isEqual:shapes], @"migration: changes made already: skipped, neither file nor former choices taken; the former key stays");
	// One write, the record with what was taken.
	TSHookedDefaults *counted = [TSHookedDefaults new];
	counted.values[TSLaTeXPanelLegacyShapesKey] = shapes;
	store = MakeStore(counted, &home);
	PutLegacy(home, With(@"Math", math));
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultImported && counted.writes == 1 && counted.values[TSLaTeXPanelButtonsKey][@"ImportedCompletion"] != nil,
		  [NSString stringWithFormat:@"migration: written once, with its record (%ld writes)", (long)counted.writes]);
	// Another process records skipped and a change between the decision and the write: neither is overwritten.
	TSHookedDefaults *hooked = [TSHookedDefaults new];
	store = MakeStore(hooked, &home);
	PutLegacy(home, With(@"Math", math));
	NSDictionary *theirs = V(@{@"Buttons": @{@"Greek.45": @{@"Chosen": @"Greek.45/hslash"}}, @"ImportedCompletion": @{@"Result": @"skipped"}});
	// The third read: the first is the look for a former Custom, the second the decision, the third just before the write.
	hooked.readsUntilChange = 3;
	hooked.change = ^(TSHookedDefaults *d) { d.values[TSLaTeXPanelButtonsKey] = theirs; };
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultNotNeeded && [hooked.values[TSLaTeXPanelButtonsKey] isEqual:theirs], @"migration: a record made meanwhile elsewhere is kept, nothing written");
	hooked = [TSHookedDefaults new];
	store = MakeStore(hooked, &home);
	PutLegacy(home, With(@"Math", math));
	hooked.readsUntilChange = 3;
	hooked.change = ^(TSHookedDefaults *d) { d.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Greek.45": @{@"Chosen": @"Greek.45/hslash"}}}); };
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultSkipped && hooked.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] == nil
		  && hooked.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Greek.45"] != nil, @"migration: a change made meanwhile elsewhere wins; skipped");
	// A choice made when the migration could not read the file records skipped.
	defaults = [TSMemoryDefaults new];
	store = MakeStore(defaults, &home);
	[NSFileManager.defaultManager createDirectoryAtPath:[home stringByAppendingPathComponent:@"Library/TeXShop"] withIntermediateDirectories:YES attributes:nil error:NULL];
	[NSFileManager.defaultManager createSymbolicLinkAtPath:[home stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel"] withDestinationPath:@"/nonexistent" error:NULL];
	[store migrateIfNeeded];
	[store chooseShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"ImportedCompletion"] isEqual:@{@"Result": @"skipped"}] && [store migrateIfNeeded] == TSLaTeXPanelMigrationResultNotNeeded,
		  @"migration: a choice made after the file could not be read records skipped");
}

static NSArray *Raw(TSMemoryDefaults *defaults, NSString *_Nullable button)
{
	NSDictionary *value = defaults.values[TSLaTeXPanelButtonsKey];
	return button != nil ? value[@"Buttons"][button][@"Shapes"] : value[@"Custom"];
}

static NSArray<NSString *> *Commands(TSLaTeXPanelButton *button)
{
	return [button.shapes valueForKey:@"command"];
}

// What the stored value shows and does not show (§2.3): the elements not shown stay where each change leaves them,
// and a list or an entry is left out only when nothing it does not show is left.
static void CheckHidden(void)
{
	TSMemoryDefaults *defaults;
	// (a) Two elements of emptyset: the first set back to what it came with keeps its ID, so that the second, not
	// shown, never comes up; undo, and a new store reading the value, show the same.
	NSDictionary *a = V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\A"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\B"}]}}});
	TSLaTeXPanelStore *store = StoreWith(a, &defaults);
	Check([Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\A", @"\\varnothing "])], @"hidden: the first element of a shape is shown");
	TSLaTeXPanelStoreWrite *write = [store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithCommand:@"\\emptyset " ofShape:@"Symbols.42/emptyset"]];
	Check([Raw(defaults, @"Symbols.42") isEqual:(@[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\B"}])]
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"hidden (a): the first element set back keeps its ID before the repeat %@", Raw(defaults, @"Symbols.42")]);
	Check([Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])], @"hidden (a): read again, the same");
	NSString *exported = [[NSString alloc] initWithData:[store exportedDataWithProblems:NULL] encoding:NSUTF8StringEncoding];
	Check([exported containsString:@"\\B"], @"hidden (a): the repeat is exported as it is");
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check([Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\A", @"\\varnothing "])], @"hidden (a): undo shows the command changed");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check([Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])] && [Raw(defaults, @"Symbols.42") count] == 2, @"hidden (a): redo, the first one again");

	// An unknown element between two changed shapes: the first set back keeps its ID and the unknown one its place.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\A"}, @{@"ID": @"X.1/x"}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\B"}]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithCommand:@"\\emptyset " ofShape:@"Symbols.42/emptyset"]];
	Check([Raw(defaults, @"Symbols.42") isEqual:(@[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"X.1/x"}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\B"}])]
		  && [[MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"].displayedShape.command isEqual:@"\\emptyset "],
		  [NSString stringWithFormat:@"hidden: a shape set back before an unknown element keeps its ID and the order %@", Raw(defaults, @"Symbols.42")]);

	// (b) Moving shapes: the elements not shown go to the end in their order.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\A"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\B"}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\C"}]}}}), &defaults);
	TSLaTeXPanelButton *math6 = [store buttonWithIdentifier:@"Symbols.42"];
	[store updateButton:[math6 buttonWithShapes:@[math6.shapes[1], math6.shapes[0]]]];
	Check([Raw(defaults, @"Symbols.42") isEqual:(@[@{@"ID": @"Symbols.42/varnothing", @"Command": @"\\C"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\A"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\B"}])],
		  [NSString stringWithFormat:@"hidden (b): shapes moved, the repeat after them %@", Raw(defaults, @"Symbols.42")]);

	// Adding: a new shape goes where it is put; the elements not shown after it move one place on, keeping their order
	// among the elements shown (§2.3).
	store = StoreWith(a, &defaults);
	math6 = [store buttonWithIdentifier:@"Symbols.42"];
	TSLaTeXPanelShape *added = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"u:00000000-0000-0000-0000-0000000000E1" command:@"\\A" defaultCommand:nil pictureName:nil];
	[store updateButton:[math6 buttonWithShapes:@[math6.shapes[0], added, math6.shapes[1]]]];
	Check([Raw(defaults, @"Symbols.42") isEqual:(@[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\A"}, @{@"ID": added.identifier, @"Command": @"\\A"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\B"}])],
		  [NSString stringWithFormat:@"hidden: a shape duplicated right after it, the repeat moved one place on, still after them %@", Raw(defaults, @"Symbols.42")]);

	// Deleting: every element of the identifier goes.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @42}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\C"}]}}}), &defaults);
	[store removeShape:@"Symbols.42/emptyset" ofButton:@"Symbols.42"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] isEqual:(@{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"\\C"}], @"Removed": @[@"Symbols.42/emptyset"]})]
		  && TSLaTeXPanelCheckValue(defaults.values[TSLaTeXPanelButtonsKey], Catalog, NULL) == TSLaTeXPanelFileKindCurrent,
		  [NSString stringWithFormat:@"hidden: deleting a shape deletes its repeats %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"]]);

	// Reset Button: what the button shows goes back, a repeat of a shape it came with stays (only Reset All puts it right).
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @42}], @"Chosen": @5, @"Title": @"x"}}}), &defaults);
	Check([Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])], @"hidden: a first element whose command is not text shows what the shape came with");
	Check([store resetButton:@"Symbols.42"] == nil, @"hidden: Reset Button that loses unknown items is not written without asking");
	NSUInteger lost = 0;
	ResetAsked(store, @"Symbols.42", &lost);
	Check(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil && lost == 3, [NSString stringWithFormat:@"hidden: Reset Button puts right what the button shows, asked (%lu)", (unsigned long)lost]);
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\A"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @42}, @{@"ID": @"u:00000000-0000-0000-0000-0000000000E2", @"Command": @"\\u"}],
		@"Removed": @[@"Symbols.42/varnothing"], @"Chosen": @"Symbols.42/emptyset"}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] isEqual:(@{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @42}]})]
		  && [[store buttonWithIdentifier:@"Symbols.42"] isEqual:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]],
		  [NSString stringWithFormat:@"hidden: Reset Button leaves the repeat after the shape set back %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"]]);

	// Every shape removed, an empty command of the first hidden: changed, it is written over that element.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @""}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\B"}], @"Removed": @[@"Symbols.42/emptyset", @"Symbols.42/varnothing"]}}}), &defaults);
	Check([Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:@[@"\\emptyset "]], @"rescue: the first shape it came with, as it came");
	[store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithCommand:@"\\x" ofShape:@"Symbols.42/emptyset"]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] isEqual:(@{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\x"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\B"}], @"Removed": @[@"Symbols.42/varnothing"]})]
		  && [[MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"].displayedShape.command isEqual:@"\\x"],
		  [NSString stringWithFormat:@"rescue: the shape shown is written over its hidden element %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"]]);
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @""}], @"Removed": @[@"Symbols.42/emptyset", @"Symbols.42/varnothing"]}}}), &defaults);
	math6 = [store buttonWithIdentifier:@"Symbols.42"];
	TSLaTeXPanelShape *draft = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"u:00000000-0000-0000-0000-0000000000E3" command:@"" defaultCommand:nil pictureName:nil];
	[store updateButton:[math6 buttonWithShapes:@[math6.shapes[0], draft]]];
	Check([[MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"].displayedShape.command isEqual:@"\\emptyset "], @"rescue: an empty shape added keeps the first one, which inserts");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Removed": @[@"Symbols.42/emptyset", @"Symbols.42/varnothing"]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithChosenShapeIdentifier:@"Symbols.42/emptyset"]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"] isEqual:(@{@"Removed": @[@"Symbols.42/varnothing"], @"Chosen": @"Symbols.42/emptyset"})],
		  [NSString stringWithFormat:@"rescue: choosing the shape shown brings it out of Removed %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"]]);
}

static TSLaTeXPanelCatalog *CatalogEntryChangedAt(NSString *identifier, void (^change)(NSMutableDictionary *entry))
{
	NSMutableDictionary *plist = [[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:[Work stringByAppendingPathComponent:@"../DefaultButtons.plist"]]
		options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL] mutableCopy];
	for (NSMutableDictionary *group in plist[@"Groups"])
		for (NSMutableDictionary *entry in group[@"Buttons"])
			if ([entry[@"ID"] isEqual:identifier])
				change(entry);
	return [[TSLaTeXPanelCatalog alloc] initWithPropertyList:plist];
}

static TSLaTeXPanelCatalog *CatalogChangedAt(NSString *identifier, void (^change)(NSMutableArray *shapes))
{
	return CatalogEntryChangedAt(identifier, ^(NSMutableDictionary *entry) { change(entry[@"Shapes"]); });
}

static TSLaTeXPanelCatalog *CatalogChanged(void (^change)(NSMutableArray *shapes))
{
	return CatalogChangedAt(@"Symbols.42", change);
}

// The former numbers of the shapes (LaTeXPanelShapes), by the catalog's table of the former keys: only the numbers
// stored are taken, each to the shape the table gives, and written only when it is not the shape shown anyway; the
// custom buttons from completion.plist into the shape the catalog gives them.
static void CheckFormerNumbers(void)
{
	Check([[Catalog legacyShapeOfKey:@"leqslant" number:2] isEqual:@"Symbols.20/leqq"] && [Catalog legacyShapeOfKey:@"leqslant" number:3] == nil
		  && [[Catalog legacyShapeOfKey:@"emptyset" number:0] isEqual:@"Symbols.42/emptyset"], @"catalog: the former numbers of the shapes, for the keys of LaTeXPanelShapes");
	NSDictionary *(^migrate)(TSLaTeXPanelCatalog *, id, id, TSLaTeXPanelStore **) = ^NSDictionary *(TSLaTeXPanelCatalog *catalog, id completion, id shapes, TSLaTeXPanelStore **out) {
		TSMemoryDefaults *defaults = [TSMemoryDefaults new];
		if (shapes)
			defaults.values[TSLaTeXPanelLegacyShapesKey] = shapes;
		NSString *home;
		TSLaTeXPanelStore *made = MakeStore(defaults, &home);
		TSLaTeXPanelStore *store = [[TSLaTeXPanelStore alloc] initWithDefaults:defaults catalog:catalog
			libraryFolder:[NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"Library"]] backupFolder:[NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"Backups"]]];
		(void)made;
		if (completion)
			PutLegacy(home, completion);
		[store migrateIfNeeded];
		*out = store;
		return defaults.values[TSLaTeXPanelButtonsKey];
	};
	TSLaTeXPanelStore *store;
	NSDictionary *value;
	value = migrate(Catalog, nil, @{@"leqslant": @2}, &store);
	Check([value[@"Buttons"] isEqual:(@{@"Symbols.20": @{@"Chosen": @"Symbols.20/leqq"}})], @"former numbers: leqslant = 2 is \\leqq");
	value = migrate(Catalog, nil, @{@"leqslant": @0}, &store);
	Check([value[@"Buttons"] isEqual:(@{@"Symbols.20": @{@"Chosen": @"Symbols.20/leqslant"}})] && [[store buttonWithIdentifier:@"Symbols.20"].displayedShape.command isEqual:@"\\leqslant "],
		  [NSString stringWithFormat:@"former numbers: leqslant = 0 is \\leqslant, now the third shape %@", value]);
	value = migrate(Catalog, nil, @{@"hbar": @1, @"nleqslant": @0, @"geqslant": @1}, &store);
	Check([value[@"Buttons"] isEqual:(@{@"Greek.45": @{@"Chosen": @"Greek.45/hslash"}, @"ArrowsLogic.40": @{@"Chosen": @"ArrowsLogic.40/nleqslant"}})],
		  [NSString stringWithFormat:@"former numbers: to the buttons on other pages; geqslant = 1 is \\geq, shown anyway %@", value]);
	for (id shapes in @[@{@"leqslant": @1}, @{@"hbar": @0}, @{@"leqslant": @99}, @{@"unknown": @1}, @{@"leqslant": @-1}, @{@"leqslant": @"2"}, @{@"leqslant": @YES},
						@{@"triangle": @1}, @{@"cdots": @1}, @{@"triangle": @0}, @"not a dictionary"]) {
		value = migrate(Catalog, nil, shapes, &store);
		Check(value[@"Buttons"] == nil && [value[@"ImportedCompletion"][@"Result"] isEqual:@"none"], [NSString stringWithFormat:@"former numbers: %@ keeps nothing", shapes]);
	}
	value = migrate(Catalog, nil, nil, &store);
	Check(value[@"Buttons"] == nil && [[store buttonWithIdentifier:@"Symbols.20"].displayedShape.command isEqual:@"\\leq "], @"former numbers: none stored: nothing taken, \\leq shown");
	// Only the custom buttons are taken from completion.plist: a changed command is a button of the user's.
	NSMutableArray *math = [Bundled[@"Math"] mutableCopy];
	math[6] = @"\\myempty";
	NSMutableArray *custom = [Bundled[@"Customized"] mutableCopy];
	custom[1] = @"\\myempty";
	NSMutableDictionary *completion = [Bundled mutableCopy];
	completion[@"Math"] = math;
	completion[@"Customized"] = custom;
	value = migrate(Catalog, completion, nil, &store);
	Check(value[@"Buttons"] == nil && [[store placedButtonOfTag:18 inGroup:@"Customized"].displayedShape.command isEqual:@"\\myempty"]
		  && [[store buttonWithIdentifier:@"Customized.2"] isEqual:[Catalog defaultButtonWithIdentifier:@"Customized.2"]] && [[store buttonWithIdentifier:@"Symbols.42"].displayedShape.command isEqual:@"\\emptyset "],
		  [NSString stringWithFormat:@"former numbers: the custom command a button of the user's, Math not taken %@", value]);
	// A pair as TeXShop came with it is kept as it is now, though the command now differs (\href, \maketitle).
	value = migrate(Catalog, Bundled, nil, &store);
	Check(value[@"Placed"] == nil && [[store buttonWithIdentifier:@"Customized.17"].displayedShape.command isEqual:@"\\href{#SEL##INS#}{\u2022}"]
		  && [[store buttonWithIdentifier:@"Customized.15"].displayedShape.command isEqual:@"\\maketitle "] && NameOf([store buttonWithIdentifier:@"Customized.17"]) == nil,
		  [NSString stringWithFormat:@"former numbers: the pairs TeXShop came with are the buttons of this version %@", value]);
	// A catalog with varnothing first, emptyset still its default: the shape a number gives, whatever its place, chosen
	// only when it is not shown anyway; no number, nothing.
	TSLaTeXPanelCatalog *reordered = CatalogChanged(^(NSMutableArray *shapes) { [shapes exchangeObjectAtIndex:0 withObjectAtIndex:1]; });
	value = migrate(reordered, completion, @{@"emptyset": @0}, &store);
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Symbols.42"];
	Check([button.shapes.firstObject.identifier isEqual:@"Symbols.42/varnothing"] && value[@"Buttons"][@"Symbols.42"] == nil && [button.displayedShape.command isEqual:@"\\emptyset "]
		  && [[button shapeWithIdentifier:@"Symbols.42/varnothing"].command isEqual:@"\\varnothing "], @"former numbers: shapes in another order, emptyset = 0 is emptyset, shown anyway");
	value = migrate(reordered, completion, @{@"emptyset": @1}, &store);
	Check([value[@"Buttons"][@"Symbols.42"] isEqual:@{@"Chosen": @"Symbols.42/varnothing"}] && [[store buttonWithIdentifier:@"Symbols.42"].displayedShape.command isEqual:@"\\varnothing "],
		  @"former numbers: shapes in another order, emptyset = 1 chooses varnothing");
	value = migrate(reordered, nil, nil, &store);
	Check(value[@"Buttons"] == nil && [value[@"ImportedCompletion"][@"Result"] isEqual:@"none"], @"former numbers: shapes in another order, nothing stored: nothing written");
	TSLaTeXPanelCatalog *dropped = CatalogChanged(^(NSMutableArray *shapes) { [shapes removeObjectAtIndex:0]; });
	value = migrate(dropped, nil, @{@"emptyset": @0}, &store);
	Check(value[@"Buttons"] == nil, @"former numbers: a number whose shape is gone keeps nothing");
}


// The first implementation audit (01-05): kinds of numbers, elements not changed, elements not shown, the advice of
// Export and what Reset All loses.
static NSString *User(NSUInteger n) { return [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012lu", (unsigned long)n]; }

static void CheckKindsAndKeptElements(void)
{
	// 01: a truth value, a whole number and a fraction are three kinds, at any depth.
	Check(!TSLaTeXPanelPropertyListsEqual(@1, @YES) && !TSLaTeXPanelPropertyListsEqual(@YES, @1) && !TSLaTeXPanelPropertyListsEqual(@1, @1.0)
		  && TSLaTeXPanelPropertyListsEqual(@1, [NSNumber numberWithLongLong:1]) && TSLaTeXPanelPropertyListsEqual(@1.5, [NSNumber numberWithFloat:1.5f])
		  && !TSLaTeXPanelPropertyListsEqual(@{@"a": @[@0]}, @{@"a": @[@NO]}) && TSLaTeXPanelPropertyListsEqual(@{@"a": @[@"x", @2]}, @{@"a": @[@"x", @2]})
		  && !TSLaTeXPanelPropertyListsEqual(@{@"a": @1}, @{@"b": @1}) && !TSLaTeXPanelPropertyListsEqual(@"1", @1) && !TSLaTeXPanelPropertyListsEqual(nil, @{}),
		  @"kinds: truth values, whole numbers and fractions differ, in dictionaries and arrays too");
	TSMemoryDefaults *defaults = nil;
	TSLaTeXPanelStore *store = StoreWith(@{@"Version": @1}, &defaults);
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @YES};
	Check([store takeInStoredValue] && store.readOnly && store.state == TSLaTeXPanelStoredStateBroken, @"kinds: Version 1 become true is taken in, and read only");
	Check([store chooseShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"] == TSLaTeXPanelChoiceNotSaved
		  && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], @{@"Version": @YES}), @"kinds: a choice over Version true writes nothing");
	store = StoreWith(@{@"Version": @1}, &defaults);
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1.0};
	Check([store takeInStoredValue] && store.readOnly, @"kinds: Version 1 become 1.0 is taken in, and read only");
	store = StoreWith(V(@{@"Later": @1}), &defaults);
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Later": @YES});
	Check([store takeInStoredValue], @"kinds: a value inside that changes only its kind is taken in");
	[store chooseShape:@"Symbols.42/varnothing" ofButton:@"Symbols.42"];
	Check(TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey][@"Later"], @YES), @"kinds: and kept as it now is");
	// Undo writes back only over the value it wrote, kind for kind.
	store = StoreWith(nil, &defaults);
	TSLaTeXPanelStoreWrite *write = [store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithChosenShapeIdentifier:@"Symbols.42/varnothing"]];
	NSMutableDictionary *changed = [defaults.values[TSLaTeXPanelButtonsKey] mutableCopy];
	changed[@"Version"] = @YES;
	defaults.values[TSLaTeXPanelButtonsKey] = changed;
	Check(write != nil && [store restoreValue:write.previousValue expecting:write.writtenValue] == nil && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], changed),
		  @"kinds: undo does not write over a value whose Version became true");
	// Reset All, and its backup, over a value that changed only in kind since the confirmation.
	NSString *home = nil;
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Later": @1});
	store = MakeStore(defaults, &home);
	TSLaTeXPanelReplacement *replacement = [store replacementResettingAll];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Later": @1.0});
	Check([store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultChanged && Backups(home).count == 0,
		  @"kinds: Reset All over a value changed only in kind asks again and keeps no backup");

	// 02: the other buttons of the user's keep their items as they are.
	NSDictionary *placed = @{@"Customized.18": @{@"ID": User(1), @"Shapes": @42}, @"Customized.19": @{@"ID": User(3), @"Shapes": @[@{@"ID": User(4), @"Command": @"\\u"}]}};
	store = StoreWith(V(@{@"Placed": placed}), &defaults);
	[store updateButton:Named([store buttonWithIdentifier:User(3)], @"Name")];
	NSDictionary *now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	Check(TSLaTeXPanelPropertyListsEqual(now[@"Customized.18"], placed[@"Customized.18"]) && [now[@"Customized.19"][@"Shapes"][0][@"Title"] isEqual:@"Name"],
		  [NSString stringWithFormat:@"kept: naming a button of the user's keeps another as it is %@", now]);
	TSLaTeXPanelButton *made = nil;
	[store addButtonAtTag:20 inGroup:@"Customized" button:&made];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	Check(now.count == 3 && made != nil && TSLaTeXPanelPropertyListsEqual(now[@"Customized.18"], placed[@"Customized.18"]), [NSString stringWithFormat:@"kept: adding a button keeps the first as it is %@", now]);
	[store deleteButton:made.identifier];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	Check(now.count == 2 && TSLaTeXPanelPropertyListsEqual(now[@"Customized.18"], placed[@"Customized.18"]), [NSString stringWithFormat:@"kept: deleting a button keeps the first as it is %@", now]);
	// And the other shapes of a button theirs.
	NSDictionary *odd = @{@"ID": @"Symbols.42/emptyset", @"Command": @42};
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[odd]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithCommand:@"\\none" ofShape:@"Symbols.42/varnothing"]];
	NSArray *shapes = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"][@"Shapes"];
	Check(shapes.count == 2 && TSLaTeXPanelPropertyListsEqual(shapes[0], odd) && TSLaTeXPanelPropertyListsEqual(shapes[1], (@{@"ID": @"Symbols.42/varnothing", @"Command": @"\\none"})),
		  [NSString stringWithFormat:@"kept: changing one shape keeps the element of another as it is %@", shapes]);

	// 03 ①: moving a shape not listed before one listed, after a shape this version does not know.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/X"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\e"}]}}}), &defaults);
	TSLaTeXPanelButton *math6 = [store buttonWithIdentifier:@"Symbols.42"];
	[store updateButton:[math6 buttonWithShapes:@[math6.shapes[1], math6.shapes[0]]]];
	shapes = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"][@"Shapes"];
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Symbols.42/varnothing"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\e"}, @{@"ID": @"Symbols.42/X"}])),
		  [NSString stringWithFormat:@"hidden: moved by the order shown, the shape not known follows %@", shapes]);
	// ②: the shape rescued keeps what its element has but its command.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Removed": @[@"Symbols.42/emptyset", @"Symbols.42/varnothing"], @"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Extra": @"keep"}]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithCommand:@"new" ofShape:@"Symbols.42/emptyset"]];
	NSDictionary *entry = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"];
	Check(TSLaTeXPanelPropertyListsEqual(entry, (@{@"Removed": @[@"Symbols.42/varnothing"], @"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"new", @"Extra": @"keep"}]})),
		  [NSString stringWithFormat:@"hidden: the element rescued keeps Extra %@", entry]);
	// ③: Reset Button of a button of the Document page (Customized.3, of one shape) keeps the later elements of its shape.
	NSDictionary *document = @{@"Customized.3": @{@"Shapes": @[@{@"ID": @"Customized.3/subsection", @"Command": @"\\x"}, @{@"ID": @"Customized.3/subsection", @"Command": @42}]}};
	store = StoreWith(V(@{@"Buttons": document}), &defaults);
	[store resetButton:@"Customized.3"];
	NSDictionary *after = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"];
	NSArray *problems = nil;
	Check([Catalog defaultButtonWithIdentifier:@"Customized.3"].shapes.count == 1
		  && TSLaTeXPanelPropertyListsEqual(after, (@{@"Customized.3": @{@"Shapes": @[@{@"ID": @"Customized.3/subsection"}, @{@"ID": @"Customized.3/subsection", @"Command": @42}]}}))
		  && [store exportedDataWithProblems:&problems] == nil && problems.count == 1,
		  [NSString stringWithFormat:@"hidden: Reset Button of Customized.3 keeps its later element, which Export still finds %@ %@", after, problems]);
}

static void CheckAdviceAndLosses(void)
{
	// 04 ①: a duplicate of a shape removed is not shown: only Reset All puts it right.
	NSArray *problems = nil, *repairs = nil;
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Removed": @[@"Symbols.42/emptyset"], @"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @42}]}}}), NULL);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:@[@(TSLaTeXPanelRepairResetAll)]],
		  [NSString stringWithFormat:@"advice: a duplicate of a removed shape is put right by Reset All %@ %@", problems, repairs]);
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Removed": @[@"Symbols.42/emptyset"], @"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @42}, @{@"ID": User(3), @"Command": @"\\m"}]}}}), NULL);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:@[@(TSLaTeXPanelRepairResetAll)]],
		  [NSString stringWithFormat:@"advice: with two shapes shown, a duplicate of a removed one is still put right by Reset All %@ %@", problems, repairs]);
	// 05: a key inside a known shape, and the kind of a value, are what Reset All loses.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"FutureStyle": @"keep"}]}}}), NULL);
	Check([store replacementResettingAll].lostUnknownItemCount == 1, @"losses: a key inside a shape TeXShop comes with is lost by Reset All");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @42}], @"Data": @1}}}), NULL);
	TSLaTeXPanelReplacement *replacement = [store replacementImporting:V(@{@"Buttons": @{@"Symbols.42": @{@"Data": @YES}}}) kind:NULL problems:NULL];
	Check(replacement.lostUnknownItemCount == 2, [NSString stringWithFormat:@"losses: a command not text, and a value that becomes another kind, are lost (%lu)", (unsigned long)replacement.lostUnknownItemCount]);
	replacement = [store replacementImporting:V(@{@"Buttons": @{@"Symbols.42": @{@"Data": @1}}}) kind:NULL problems:NULL];
	Check(replacement.lostUnknownItemCount == 1, @"losses: the same value of the same kind is kept");
}

// Second audit of the implementation: 01 Reset Button keeps what the button does not show, 02 it sets back what looks
// as it came, and the advice goes by the place of the first element of an ID, 03 a choice of an unknown shape is lost
// by Reset All, and a title of a button that is not custom is counted once.
static void CheckSecondAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	NSArray *problems = nil, *repairs = nil;
	// 01: an unknown shape among those changed stays in its place, its element as it was.
	NSDictionary *future = @{@"ID": @"Symbols.42/Future", @"Extra": @"keep"};
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"changed"}, future, @{@"ID": @"Symbols.42/varnothing"}]}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	NSDictionary *entry = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"];
	Check(TSLaTeXPanelPropertyListsEqual(entry, (@{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, future]})) && [[store buttonWithIdentifier:@"Symbols.42"] isEqual:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]],
		  [NSString stringWithFormat:@"second 01: Reset Button keeps an unknown shape in its place (fourth 02) %@", entry]);
	// The unknown shape before the shapes it came with, and they in another order: set back, the unknown one kept.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[future, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\v"}, @{@"ID": @"Symbols.42/emptyset"}], @"Chosen": @"Symbols.42/Other",
		@"Removed": @[@"Symbols.42/varnothing", @"Symbols.42/Gone"], @"Later": @YES}}}), &defaults);
	ResetAsked(store, @"Symbols.42", NULL);
	entry = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"];
	Check(TSLaTeXPanelPropertyListsEqual(entry, (@{@"Shapes": @[future], @"Removed": @[@"Symbols.42/Gone"], @"Later": @YES}))
		  && [[store buttonWithIdentifier:@"Symbols.42"] isEqual:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]],
		  [NSString stringWithFormat:@"second 01: Reset Button keeps an unknown removed shape and key, and the choice goes back %@", entry]);
	// A key inside a shape set back stays; a shape of the user's goes with its repeats, which are asked for first (third 01).
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\e", @"Style": @"keep"}, @{@"ID": User(7), @"Command": @"\\u"}, @{@"ID": User(7), @"Command": @42}]}}}), &defaults);
	NSDictionary *before = defaults.values[TSLaTeXPanelButtonsKey];
	Check([store resetButton:@"Symbols.42"] == nil && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], before),
		  @"third 01: Reset Button does not drop the repeat of a shape of the user's without asking");
	NSUInteger lost = 0;
	ResetAsked(store, @"Symbols.42", &lost);
	entry = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"];
	Check(TSLaTeXPanelPropertyListsEqual(entry, (@{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Style": @"keep"}]})) && [[store buttonWithIdentifier:@"Symbols.42"] isEqual:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]] && lost == 1,
		  [NSString stringWithFormat:@"second 01: Reset Button, asked, keeps a key inside a shape, drops a shape of the user's and its repeat (%lu) %@", (unsigned long)lost, entry]);
	// A button of the Document page, with an unknown shape.
	NSDictionary *futureShape = @{@"ID": @"Customized.3/Future", @"Extra": @"keep"};
	store = StoreWith(V(@{@"Buttons": @{@"Customized.3": @{@"Shapes": @[@{@"ID": @"Customized.3/subsection", @"Command": @"changed"}, futureShape]}}}), &defaults);
	[store resetButton:@"Customized.3"];
	NSDictionary *document = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"];
	Check(TSLaTeXPanelPropertyListsEqual(document, (@{@"Customized.3": @{@"Shapes": @[@{@"ID": @"Customized.3/subsection"}, futureShape]}})) && [[store buttonWithIdentifier:@"Customized.3"] isEqual:[Catalog defaultButtonWithIdentifier:@"Customized.3"]],
		  [NSString stringWithFormat:@"second 01: Reset Button of Customized.3 keeps an unknown shape %@", document]);
	// The ID of the shape set back stays when a later element of it follows, also when a shape of the user's went before.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": User(8), @"Command": @"\\u"}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\v"}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\w"}]}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	NSArray *shapes = Raw(defaults, @"Symbols.42");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/varnothing"}, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\w"}]))
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"second 01: a repeat does not come up in place of the shape set back %@", shapes]);

	// 02 ①: the first element looks as it came (its command is not text) and a repeat follows: set back to an ID alone.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @42}, @{@"ID": @"Symbols.42/emptyset"}]}}}), &defaults);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:@[@(TSLaTeXPanelRepairResetButton)]], [NSString stringWithFormat:@"second 02: Reset Button is advised %@ %@", problems, repairs]);
	ResetAsked(store, @"Symbols.42", NULL);
	shapes = Raw(defaults, @"Symbols.42");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/emptyset"}])) && [store exportedDataWithProblems:NULL] != nil,
		  [NSString stringWithFormat:@"second 02: Reset Button as advised makes it exportable %@", shapes]);
	// ②: a repeat of a button of the user's in an empty place is put right by deleting it, and only that is advised (third
	// 03); once it is deleted the buttons can be exported.
	store = StoreWith(V(@{@"Placed": @{@"Customized.18": @{@"ID": User(300), @"Shapes": @[@{@"ID": User(400), @"Command": @"x"}, @{@"ID": User(400), @"Command": @42}]}}}), &defaults);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:(@[@(TSLaTeXPanelRepairDeleteButton)])] && problems.count == 1,
		  [NSString stringWithFormat:@"third 03: a repeat in a button of the user's is put right by deleting it, and only that is advised %@ %@", problems, repairs]);
	DeleteAsked(store, User(300));
	Check([store exportedDataWithProblems:&problems] != nil, [NSString stringWithFormat:@"third 03: deleted as advised, the buttons can be exported %@", problems]);

	// 03: a choice of a shape the button does not know is lost by Reset All.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Chosen": @"Symbols.42/Future"}}}), NULL);
	Check([store replacementResettingAll].lostUnknownItemCount == 1, [NSString stringWithFormat:@"second 03: an unknown choice is lost (%lu)", (unsigned long)[store replacementResettingAll].lostUnknownItemCount]);
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing"}}, @"Placed": @{@"Customized.18": @{@"ID": User(9), @"Shapes": @[@{@"ID": User(10), @"Command": @"x"}], @"Chosen": User(11)}}}), NULL);
	Check([store replacementResettingAll].lostUnknownItemCount == 0, @"second 03: a choice of a known shape, or of the user's, is no unknown item");
	// A title, not text, of a button that is not custom: one item.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Title": @42}}}), NULL);
	Check([store replacementResettingAll].lostUnknownItemCount == 1, [NSString stringWithFormat:@"second 03: a title of Symbols.42 is counted once (%lu)", (unsigned long)[store replacementResettingAll].lostUnknownItemCount]);
}

// Third audit of the implementation: 01 Reset Button that removes what the button does not show asks first and keeps
// the stored value in the backups, 02 it keeps unknown shapes in their places.
static void CheckThirdAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	NSString *home = nil;
	// 01: a shape of the user's shown, and a repeat of it not shown with a key this version does not know.
	NSDictionary *value = V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": User(20), @"Command": @"\\u"},
		@{@"ID": User(20), @"Command": @"backup literal", @"FutureStyle": @"keep"}]}}});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = value;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	Check([store resetButton:@"Symbols.42"] == nil && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], value),
		  @"third 01: Reset Button does not drop a repeat it does not show without asking");
	TSLaTeXPanelReplacement *replacement = [store replacementResettingButton:@"Symbols.42"];
	Check(replacement != nil && replacement.lostUnknownItemCount == 1 && replacement.needsBackup && !replacement.isRecovery
		  && [replacement.buttonIdentifier isEqual:@"Symbols.42"],
		  [NSString stringWithFormat:@"third 01: the repeat and its key count once, and the value goes to the backups (%lu)", (unsigned long)replacement.lostUnknownItemCount]);
	// The backups cannot be written: nothing changes.
	[@"" writeToFile:[home stringByAppendingPathComponent:@"Backups"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
	Check([store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultBackupFailed
		  && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], value),
		  @"third 01: when the backups cannot be written, Reset Button changes nothing");
	[NSFileManager.defaultManager removeItemAtPath:[home stringByAppendingPathComponent:@"Backups"] error:NULL];
	NSURL *backup = nil;
	TSLaTeXPanelStoreWrite *write = nil;
	[Notices.origins removeAllObjects];
	[NSNotificationCenter.defaultCenter addObserver:Notices selector:@selector(changed:) name:TSLaTeXPanelButtonsDidChangeNotification object:store];
	Check([store commitReplacement:replacement backupURL:&backup write:&write] == TSLaTeXPanelCommitResultCommitted
		  && TSLaTeXPanelPropertyListsEqual([NSDictionary dictionaryWithContentsOfURL:backup], value)
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil && [[store buttonWithIdentifier:@"Symbols.42"] isEqual:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]]
		  && [Notices.origins isEqual:@[@(TSLaTeXPanelChangeOriginSettings)]],
		  [NSString stringWithFormat:@"third 01: confirmed, the value is in the backups first and the button is reset %@ %@", backup, defaults.values[TSLaTeXPanelButtonsKey]]);
	[NSNotificationCenter.defaultCenter removeObserver:Notices name:TSLaTeXPanelButtonsDidChangeNotification object:store];
	[store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"], value[@"Buttons"]), @"third 01: undo writes the buttons as they were");
	// A shape of the user's, a repeat of it with a key this version does not know, then an unknown shape: asked, kept in
	// the backups, and emptyset and varnothing take the places of the user's so that the unknown one stays third.
	NSDictionary *unknown = @{@"ID": @"Symbols.42/Future", @"FutureStyle": @"keep"};
	value = V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": User(25), @"Command": @"\\u"},
		@{@"ID": User(25), @"Command": @"backup literal", @"FutureStyle": @"keep"}, unknown]}}});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = value;
	store = MakeStore(defaults, &home);
	replacement = [store replacementResettingButton:@"Symbols.42"];
	Check([store resetButton:@"Symbols.42"] == nil && replacement.lostUnknownItemCount == 1 && replacement.needsBackup,
		  [NSString stringWithFormat:@"sixth 01: a shape of the user's before an unknown one, with a repeat, is asked for (%lu)", (unsigned long)replacement.lostUnknownItemCount]);
	backup = nil;
	Check([store commitReplacement:replacement backupURL:&backup write:&write] == TSLaTeXPanelCommitResultCommitted
		  && TSLaTeXPanelPropertyListsEqual([NSDictionary dictionaryWithContentsOfURL:backup], value)
		  && TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), (@[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/varnothing"}, unknown]))
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"sixth 01: confirmed, the value is in the backups and the unknown shape stays third %@", Raw(defaults, @"Symbols.42")]);
	[store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"], value[@"Buttons"]), @"sixth 01: undo writes the user's shapes back");
	// A repeat whose command is not text, of a custom button TeXShop comes with.
	value = V(@{@"Buttons": @{@"Customized.0": @{@"Shapes": @[@{@"ID": User(21), @"Command": @"\\u"}, @{@"ID": User(21), @"Command": @42}]}}});
	store = StoreWith(value, &defaults);
	replacement = [store replacementResettingButton:@"Customized.0"];
	Check([store resetButton:@"Customized.0"] == nil && replacement.lostUnknownItemCount == 1 && replacement.needsBackup,
		  [NSString stringWithFormat:@"third 01: a repeat whose command is not text, in Customized.0, is asked for (%lu)", (unsigned long)replacement.lostUnknownItemCount]);
	// A key of the button this version does not know that goes; a shape of the user's alone is no loss.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": User(22), @"Command": @"\\u", @"FutureStyle": @"x"}]}}}), &defaults);
	Check([store replacementResettingButton:@"Symbols.42"].lostUnknownItemCount == 1, @"third 01: a key inside a shape of the user's that goes is asked for");
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\e"}, @{@"ID": User(23), @"Command": @"\\u"}], @"Chosen": User(23)}}}), &defaults);
	replacement = [store replacementResettingButton:@"Symbols.42"];
	Check(replacement.lostUnknownItemCount == 0 && !replacement.needsBackup && replacement.lostChangeCount == 1, @"third 01: changes only: nothing to ask");
	Check([store resetButton:@"Symbols.42"] != nil && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil, @"third 01: changes only: reset at once");

	// 02: a changed varnothing, an unknown shape, a changed emptyset, both with a key to keep: the unknown one stays second.
	NSDictionary *future = @{@"ID": @"Symbols.42/Future"};
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"\\v", @"Style": @"a"}, future,
		@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\e", @"Style": @"b"}]}}}), &defaults);
	NSUInteger lost = 99;
	ResetAsked(store, @"Symbols.42", &lost);
	NSArray *shapes = Raw(defaults, @"Symbols.42");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Symbols.42/emptyset", @"Style": @"b"}, future, @{@"ID": @"Symbols.42/varnothing", @"Style": @"a"}]))
		  && lost == 0 && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"third 02: the unknown shape stays in its place, the shapes set back fill theirs in order (%lu) %@", (unsigned long)lost, shapes]);
	// With a shape of the user's among them, and with no key to keep.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Style": @"a"}, @{@"ID": User(24), @"Command": @"\\u"}, future,
		@{@"ID": @"Symbols.42/emptyset", @"Style": @"b"}]}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	shapes = Raw(defaults, @"Symbols.42");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Symbols.42/emptyset", @"Style": @"b"}, @{@"ID": @"Symbols.42/varnothing", @"Style": @"a"}, future])),
		  [NSString stringWithFormat:@"third 02: a shape of the user's goes, varnothing takes its place, the unknown one keeps its own %@", shapes]);
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"\\v"}, future, @{@"ID": @"Symbols.42/emptyset", @"Command": @"\\e"}]}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	shapes = Raw(defaults, @"Symbols.42");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Symbols.42/emptyset"}, future])) && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"third 02: with nothing else to keep, the shape before the unknown one keeps its ID so that it stays second %@", shapes]);
}

// Fourth audit of the implementation: 01 Reset Button never lets a repeat not shown come before the element of its
// shape, 02 a shape set back keeps its ID when an element not shown follows it.
static void CheckFourthAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	// 01: a changed varnothing, a repeat of it not shown, a changed emptyset. The places of varnothing and emptyset
	// cannot be refilled in the order they came with, as the repeat would come before varnothing.
	NSDictionary *repeat = @{@"ID": @"Symbols.42/varnothing", @"Command": @"hidden command", @"FutureStyle": @"keep"};
	NSDictionary *value = V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"changed V"}, repeat,
		@{@"ID": @"Symbols.42/emptyset", @"Command": @"changed E"}]}}});
	TSLaTeXPanelStore *store = StoreWith(value, &defaults);
	TSLaTeXPanelReplacement *replacement = [store replacementResettingButton:@"Symbols.42"];
	TSLaTeXPanelStoreWrite *write = [store resetButton:@"Symbols.42"];
	NSArray *raw = Raw(defaults, @"Symbols.42");
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Symbols.42"];
	Check(write != nil && replacement.lostUnknownItemCount == 0 && [Commands(button) isEqual:(@[@"\\emptyset ", @"\\varnothing "])]
		  && [button.implicitShape.identifier isEqual:@"Symbols.42/emptyset"]
		  && TSLaTeXPanelPropertyListsEqual(raw, (@[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/varnothing"}, repeat])),
		  [NSString stringWithFormat:@"fourth 01: the shapes come as they came with and the repeat is kept after its shape (%lu) %@ %@",
		   (unsigned long)replacement.lostUnknownItemCount, raw, Commands(button)]);
	// The same with an unknown shape between them: every repeat still follows the element of its shape.
	NSDictionary *future = @{@"ID": @"Symbols.42/Future"};
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"changed V"}, future, repeat,
		@{@"ID": @"Symbols.42/emptyset", @"Command": @"changed E"}]}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	raw = Raw(defaults, @"Symbols.42");
	NSUInteger first = [raw indexOfObject:@{@"ID": @"Symbols.42/varnothing"}];
	Check(first != NSNotFound && first < [raw indexOfObject:repeat] && [raw containsObject:future]
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"fourth 01: with an unknown shape too, varnothing comes before its repeat %@", raw]);
	// A repeat of emptyset that the places as they were keep behind it stays where it was.
	NSDictionary *repeatE = @{@"ID": @"Symbols.42/emptyset", @"Command": @"hidden E"};
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"changed V"},
		@{@"ID": @"Symbols.42/emptyset", @"Command": @"changed E"}, repeatE]}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	raw = Raw(defaults, @"Symbols.42");
	Check(TSLaTeXPanelPropertyListsEqual(raw, (@[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/varnothing"}, repeatE]))
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"fourth 01: a repeat that follows both shapes stays last %@", raw]);

	// 02: with no key to keep, the unknown shape keeps its place wherever it is.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[future, @{@"ID": @"Symbols.42/varnothing", @"Command": @"\\v"},
		@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\e"}]}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	raw = Raw(defaults, @"Symbols.42");
	Check(TSLaTeXPanelPropertyListsEqual(raw, (@[future])), [NSString stringWithFormat:@"fourth 02: an unknown shape first stays first alone %@", raw]);
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"\\v"},
		@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\e"}, future]}}}), &defaults);
	[store resetButton:@"Symbols.42"];
	raw = Raw(defaults, @"Symbols.42");
	Check(TSLaTeXPanelPropertyListsEqual(raw, (@[@{@"ID": @"Symbols.42/emptyset"}, @{@"ID": @"Symbols.42/varnothing"}, future]))
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"fourth 02: an unknown shape last stays third, both shapes keep their IDs %@", raw]);
}

// The shortest Shapes that keeps each element not shown (`hidden`, at `places` in the list before) where it was and
// reads as `shown` (with `elements`, those of the shapes listed): an explicit beginning of `elements`, the hidden ones
// in their places. Nil when there is none. `reader` reads each try.
static NSArray *_Nullable ShortestKeepingPlaces(TSLaTeXPanelStore *reader, TSMemoryDefaults *defaults, NSString *identifier,
												 NSArray<TSLaTeXPanelShape *> *shown, NSArray<NSDictionary *> *elements,
												 NSArray *hidden, NSArray<NSNumber *> *places)
{
	for (NSUInteger keep = 0; keep <= [elements count]; keep++) {
		BOOL plain = YES;
		for (NSUInteger k = keep; k < [elements count]; k++)
			plain = plain && [elements[k] count] == 1;
		if (!plain)
			continue;
		NSUInteger length = keep + [hidden count];
		BOOL fits = YES;
		for (NSNumber *place in places)
			fits = fits && [place unsignedIntegerValue] < length;
		if (!fits)
			continue;
		NSMutableArray *candidate = [NSMutableArray array];
		NSUInteger next = 0, nextHidden = 0;
		for (NSUInteger i = 0; i < length; i++)
			if (nextHidden < [places count] && [places[nextHidden] unsignedIntegerValue] == i)
				[candidate addObject:hidden[nextHidden++]];
			else
				[candidate addObject:elements[next++]];
		defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{identifier: @{@"Shapes": candidate}}});
		[reader takeInStoredValue];
		if ([[reader buttonWithIdentifier:identifier].shapes isEqualToArray:shown])
			return candidate;
	}
	return nil;
}

// Every way to put the elements not shown among those of the shapes listed, in their order.
static void Interleave(NSArray *listed, NSArray *hidden, NSArray *sofar, void (^each)(NSArray *list))
{
	if ([listed count] == 0 || [hidden count] == 0) {
		each([[sofar arrayByAddingObjectsFromArray:listed] arrayByAddingObjectsFromArray:hidden]);
		return;
	}
	Interleave([listed subarrayWithRange:NSMakeRange(1, [listed count] - 1)], hidden, [sofar arrayByAddingObject:listed[0]], each);
	Interleave(listed, [hidden subarrayWithRange:NSMakeRange(1, [hidden count] - 1)], [sofar arrayByAddingObject:hidden[0]], each);
}

// The ordered choices of some of `shapes`.
static void Arrangements(NSArray<TSLaTeXPanelShape *> *shapes, NSArray<TSLaTeXPanelShape *> *sofar, void (^each)(NSArray<TSLaTeXPanelShape *> *))
{
	each(sofar);
	for (TSLaTeXPanelShape *shape in shapes)
		if (![sofar containsObject:shape])
			Arrangements(shapes, [sofar arrayByAddingObject:shape], each);
}

// Fifth audit of the implementation: 01 Reset Button and 02 saving keep the elements not shown in their places, the
// shapes at the end being left out instead when they read the same; and, for every small list, both write the
// shortest list that keeps those places when there is one.
static void CheckFifthAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	NSDictionary *future = @{@"ID": @"Symbols.42/Future", @"FutureStyle": @"keep"};
	// 01: a changed varnothing, then Future. Reset: emptyset fills the place of varnothing, varnothing is read after.
	NSDictionary *value = V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing", @"Command": @"changed V"}, future]}}});
	TSLaTeXPanelStore *store = StoreWith(value, &defaults);
	TSLaTeXPanelStoreWrite *write = ResetAsked(store, @"Symbols.42", NULL);
	NSArray *expected = @[@{@"ID": @"Symbols.42/emptyset"}, future];
	Check(write != nil && TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), expected)
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])]
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"fifth 01: Reset keeps Future second, varnothing read after it %@", Raw(defaults, @"Symbols.42")]);
	NSString *exported = [[NSString alloc] initWithData:[store exportedDataWithProblems:NULL] encoding:NSUTF8StringEncoding];
	Check([exported containsString:@"Symbols.42/Future"], @"fifth 01: Future is exported");
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), value[@"Buttons"][@"Symbols.42"][@"Shapes"])
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"changed V", @"\\emptyset "])], @"fifth 01: undo, the list as it was");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), expected), @"fifth 01: redo, the list reset again");

	// 02: emptyset (an ID), Future, a changed varnothing; varnothing set back to its command. emptyset keeps its ID.
	value = V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}, future, @{@"ID": @"Symbols.42/varnothing", @"Command": @"changed V"}]}}});
	store = StoreWith(value, &defaults);
	write = [store updateButton:[[store buttonWithIdentifier:@"Symbols.42"] buttonWithCommand:@"\\varnothing " ofShape:@"Symbols.42/varnothing"]];
	Check(write != nil && TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), expected)
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])]
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"fifth 02: saving keeps Future second, emptyset by its ID %@", Raw(defaults, @"Symbols.42")]);
	undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), value[@"Buttons"][@"Symbols.42"][@"Shapes"])
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"changed V"])], @"fifth 02: undo, the list as it was");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), expected), @"fifth 02: redo, the command set back again");

	// Every small list: the shapes of a button of two and of one of three listed in any order, changed, with no, one or
	// two unknown shapes and a repeat, anywhere. Saving one shape back to its command, and Reset Button, write the
	// shortest list that keeps every element not shown where it was, when there is one; else the shapes come first and
	// the elements not shown follow in their order. Read again, the button shows what it should.
	NSMutableArray<TSLaTeXPanelButton *> *buttons = [NSMutableArray arrayWithObject:[Catalog defaultButtonWithIdentifier:@"Symbols.42"]];
	for (NSString *group in Catalog.groups)
		for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:group])
			if ([button.shapes count] == 3 && [buttons count] == 1)
				[buttons addObject:button];
	Check([buttons count] == 2, @"fifth: a button of three shapes to try");
	TSMemoryDefaults *readerDefaults = [TSMemoryDefaults new];
	TSLaTeXPanelStore *reader = MakeStore(readerDefaults, NULL);
	TSMemoryDefaults *own = [TSMemoryDefaults new];
	TSLaTeXPanelStore *tried = MakeStore(own, NULL);
	__block NSUInteger cases = 0, keptPlaces = 0, wrong = 0;
	__block NSString *firstWrong = nil;
	for (TSLaTeXPanelButton *original in buttons) {
		NSString *identifier = original.identifier;
		NSDictionary *unknown1 = @{@"ID": [identifier stringByAppendingString:@"/Future1"], @"FutureStyle": @"keep"};
		NSDictionary *unknown2 = @{@"ID": [identifier stringByAppendingString:@"/Future2"]};
		NSDictionary *userElement = @{@"ID": User(40), @"Command": @"\\mine"};
		Arrangements(original.shapes, @[], ^(NSArray<TSLaTeXPanelShape *> *listed) {
			NSMutableArray *defaultElements = [NSMutableArray array];
			for (TSLaTeXPanelShape *shape in listed)
				[defaultElements addObject:@{@"ID": shape.identifier, @"Command": [@"changed " stringByAppendingString:shape.identifier]}];
			// For the button of two, also with a shape of the user's anywhere among them (so before and after the
			// elements not shown too): Reset Button refills its place as well (sixth audit 01).
			NSMutableArray<NSArray *> *elementSets = [NSMutableArray arrayWithObject:defaultElements];
			if ([original.shapes count] == 2)
				for (NSUInteger at = 0; at <= [defaultElements count]; at++) {
					NSMutableArray *withUser = [defaultElements mutableCopy];
					[withUser insertObject:userElement atIndex:at];
					[elementSets addObject:withUser];
				}
			NSMutableArray<NSArray *> *hiddenSets = [NSMutableArray arrayWithObjects:@[], @[unknown1], @[unknown1, unknown2], nil];
			if ([listed count] > 0 && [original.shapes count] == 2) {
				NSDictionary *repeat = @{@"ID": listed[0].identifier, @"Command": @"hidden repeat"};
				[hiddenSets addObject:@[repeat]];
				[hiddenSets addObject:@[unknown1, repeat]];
			}
			for (NSArray *elements in elementSets)
			for (NSArray *hidden in hiddenSets)
				Interleave(elements, hidden, @[], ^(NSArray *list) {
					// A repeat before the element of its shape would be shown: not a list of this kind.
					NSDictionary *first = [listed count] ? defaultElements[0] : nil;
					for (NSUInteger i = 0; i < [list count]; i++)
						if (first != nil && list[i] != first && [list[i][@"ID"] isEqual:first[@"ID"]] && [list indexOfObjectIdenticalTo:first] > i)
							return;
					NSMutableArray<NSNumber *> *places = [NSMutableArray array];
					for (NSUInteger i = 0; i < [list count]; i++)
						if ([hidden indexOfObjectIdenticalTo:list[i]] != NSNotFound)
							[places addObject:@(i)];
					NSDictionary *start = V(@{@"Buttons": @{identifier: @{@"Shapes": list}}});
					NSMutableArray<NSArray<TSLaTeXPanelShape *> *> *shownAfter = [NSMutableArray array];
					NSMutableArray<NSString *> *operations = [NSMutableArray array];
					// Saving each shape listed back to its command, and Reset Button.
					for (TSLaTeXPanelShape *shape in listed) {
						[operations addObject:shape.identifier];
						own.values[TSLaTeXPanelButtonsKey] = start;
						[tried takeInStoredValue];
						[shownAfter addObject:[[tried buttonWithIdentifier:identifier] buttonWithCommand:shape.command ofShape:shape.identifier].shapes];
					}
					[operations addObject:@"reset"];
					[shownAfter addObject:original.shapes];
					for (NSUInteger o = 0; o < [operations count]; o++) {
						own.values[TSLaTeXPanelButtonsKey] = start;
						[tried takeInStoredValue];
						BOOL reset = [operations[o] isEqual:@"reset"];
						if (reset)
							ResetAsked(tried, identifier, NULL);
						else
							[tried updateButton:[[tried buttonWithIdentifier:identifier] buttonWithCommand:[original shapeWithIdentifier:operations[o]].command ofShape:operations[o]]];
						NSArray *raw = own.values[TSLaTeXPanelButtonsKey][@"Buttons"][identifier][@"Shapes"] ?: @[];
						NSArray<TSLaTeXPanelShape *> *shown = shownAfter[o];
						NSMutableArray<NSDictionary *> *wanted = [NSMutableArray array];
						for (TSLaTeXPanelShape *shape in shown)
							[wanted addObject:[shape.command isEqual:shape.defaultCommand] ? @{@"ID": shape.identifier} : @{@"ID": shape.identifier, @"Command": shape.command}];
						NSArray *shortest = ShortestKeepingPlaces(reader, readerDefaults, identifier, shown, wanted, hidden, places);
						readerDefaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{identifier: @{@"Shapes": raw}}});
						[reader takeInStoredValue];
						BOOL reads = [[reader buttonWithIdentifier:identifier].shapes isEqualToArray:shown];
						NSMutableArray *rawHidden = [NSMutableArray array];
						for (id element in raw)
							if ([hidden containsObject:element])
								[rawHidden addObject:element];
						BOOL ok = reads && TSLaTeXPanelPropertyListsEqual(rawHidden, hidden);
						if (shortest != nil) {
							ok = ok && TSLaTeXPanelPropertyListsEqual(raw, shortest);
							keptPlaces++;
						} else
							ok = ok && [raw count] <= [wanted count] + [hidden count];
						cases++;
						if (!ok) {
							wrong++;
							if (firstWrong == nil)
								firstWrong = [NSString stringWithFormat:@"%@ %@ from %@: %@, expected %@", identifier, operations[o], list, raw, shortest];
						}
					}
				});
		});
	}
	Check(wrong == 0 && cases > 1200, [NSString stringWithFormat:@"fifth: %lu small lists (%lu keeping places): the shortest list that keeps the places (%lu wrong; first %@)",
		(unsigned long)cases, (unsigned long)keptPlaces, (unsigned long)wrong, firstWrong]);
}

// Sixth audit of the implementation: 01 Reset Button refills the place a shape of the user's leaves, so that an unknown
// shape after it stays where it was.
static void CheckSixthAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	NSDictionary *future = @{@"ID": @"Symbols.42/Future", @"FutureStyle": @"keep"};
	NSDictionary *value = V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[@{@"ID": @"u:00000000-0000-0000-0000-0000000000e1", @"Command": @"user"}, future]}}});
	TSLaTeXPanelStore *store = StoreWith(value, &defaults);
	NSUInteger lost = 99;
	TSLaTeXPanelStoreWrite *write = ResetAsked(store, @"Symbols.42", &lost);
	NSArray *expected = @[@{@"ID": @"Symbols.42/emptyset"}, future];
	Check(write != nil && lost == 0 && TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), expected)
		  && [Commands([store buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])]
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"sixth 01: emptyset takes the place of the user's shape and Future stays second (%lu) %@", (unsigned long)lost, Raw(defaults, @"Symbols.42")]);
	NSArray<NSString *> *problems = nil;
	NSString *exported = [[NSString alloc] initWithData:[store exportedDataWithProblems:&problems] ?: [NSData data] encoding:NSUTF8StringEncoding];
	Check([exported containsString:@"Symbols.42/Future"] && [problems count] == 0, [NSString stringWithFormat:@"sixth 01: Future is exported %@", problems]);
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"], value[@"Buttons"]), @"sixth 01: undo, the user's shape is back");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), expected), @"sixth 01: redo, reset again");
	// A user's shape after the unknown one leaves a place at the end only: Future stays first, alone.
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Shapes": @[future, @{@"ID": @"u:00000000-0000-0000-0000-0000000000e2", @"Command": @"user"}]}}}), &defaults);
	ResetAsked(store, @"Symbols.42", NULL);
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Symbols.42"), (@[future]))
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Symbols.42"]) isEqual:(@[@"\\emptyset ", @"\\varnothing "])],
		  [NSString stringWithFormat:@"sixth 01: a user's shape after Future: Future stays first %@", Raw(defaults, @"Symbols.42")]);
}

// Thirteenth audit of the implementation: 01 a repeat not shown of a shape of the user's in a button TeXShop comes
// with is put right by Reset Button, which takes it away with the shape, and Export advises that and not Reset All.
static void CheckThirteenthAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	NSString *home = nil;
	NSString *repeated = @"u:00000000-0000-0000-0000-000000000003";
	NSDictionary *value = V(@{@"Buttons": @{
		@"Symbols.42": @{@"Removed": @[@"Symbols.42/emptyset", @"Symbols.42/varnothing"], @"Shapes": @[@{@"ID": repeated, @"Command": @"custom-one"}, @{@"ID": repeated, @"Command": @42}]},
		@"Symbols.51": @{@"Shapes": @[@{@"ID": @"Symbols.51/cdots", @"Command": @"\\cdotp"}]}}});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = value;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	NSArray *problems = nil, *repairs = nil;
	Check([store buttonWithIdentifier:@"Symbols.42"].shapes.count == 1 && [store exportedDataWithProblems:&problems repairs:&repairs] == nil
		  && [problems isEqual:@[[NSString stringWithFormat:@"Buttons.Symbols.42.Shapes (%@)", repeated]]] && [repairs isEqual:@[@(TSLaTeXPanelRepairResetButton)]],
		  [NSString stringWithFormat:@"thirteenth 01: a repeat of the user's only shape shown is put right by Reset Button %@ %@", problems, repairs]);
	TSLaTeXPanelReplacement *replacement = [store replacementResettingButton:@"Symbols.42"];
	NSURL *backup = nil;
	Check(replacement != nil && replacement.needsBackup && [store commitReplacement:replacement backupURL:&backup write:NULL] == TSLaTeXPanelCommitResultCommitted
		  && TSLaTeXPanelPropertyListsEqual([NSDictionary dictionaryWithContentsOfURL:backup], value) && Backups(home).count == 1,
		  [NSString stringWithFormat:@"thirteenth 01: Reset Button as advised keeps the whole value in the backups %@", backup]);
	NSData *data = [store exportedDataWithProblems:&problems];
	NSDictionary *exported = data != nil ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
	Check(exported != nil && exported[@"Buttons"][@"Symbols.42"] == nil
		  && TSLaTeXPanelPropertyListsEqual(exported[@"Buttons"][@"Symbols.51"], value[@"Buttons"][@"Symbols.51"]),
		  [NSString stringWithFormat:@"thirteenth 01: then the buttons are exported with the change of Symbols.51 %@ %@", problems, exported]);
	// A later element of a shape the button came with stays after Reset Button: still Reset All (as advice 04 ①).
	store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": @{@"Removed": @[@"Symbols.42/emptyset", @"Symbols.42/varnothing"],
		@"Shapes": @[@{@"ID": repeated, @"Command": @"custom-one"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @"x"}, @{@"ID": @"Symbols.42/emptyset", @"Command": @42}]}}}), NULL);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:@[@(TSLaTeXPanelRepairResetAll)]],
		  [NSString stringWithFormat:@"thirteenth 01: a repeat of a shape TeXShop comes with that Reset Button keeps: Reset All %@ %@", problems, repairs]);
}

// The bracket keys of the first row of the Symbols page (tags 0-7): six shapes each that put the selection or the
// insertion point between the halves, \left … \right first in the menu (as the in-house version), their pictures and
// names; tags 8 and 9 \cdots and \vdots.
static void CheckBracketKeys(void)
{
	NSArray<NSArray<NSString *> *> *halves = @[@[@"(", @")"], @[@"\\{", @"\\}"], @[@"[", @"]"], @[@"\\langle", @"\\rangle"],
		@[@"|", @"|"], @[@"\\|", @"\\|"], @[@"\\lfloor", @"\\rfloor"], @[@"\\lceil", @"\\rceil"]];
	// The plain shape of | and \| is \lvert … \rvert and \lVert … \rVert.
	NSArray<NSArray<NSString *> *> *plain = @[@[@"(", @")"], @[@"\\{", @"\\}"], @[@"[", @"]"], @[@"\\langle", @"\\rangle"],
		@[@"\\lvert", @"\\rvert"], @[@"\\lVert", @"\\rVert"], @[@"\\lfloor", @"\\rfloor"], @[@"\\lceil", @"\\rceil"]];
	NSArray<NSString *> *firstNames = @[@"paren", @"shape", @"bracket", @"langle", @"lvert", @"lVert", @"lfloor", @"lceil"];
	NSArray<NSArray<NSString *> *> *sizes = @[@[@"", @"", @""], @[@"bigl", @"\\bigl", @"\\bigr"], @[@"Bigl", @"\\Bigl", @"\\Bigr"],
		@[@"biggl", @"\\biggl", @"\\biggr"], @[@"Biggl", @"\\Biggl", @"\\Biggr"], @[@"left", @"\\left", @"\\right"]];
	// The place of each shape in the menu: \left … \right, the plain one, then \big to \Bigg.
	NSArray<NSNumber *> *order = @[@5, @0, @1, @2, @3, @4];
	BOOL (^letterEnd)(NSString *) = ^BOOL(NSString *text) { return [[NSCharacterSet letterCharacterSet] characterIsMember:[text characterAtIndex:[text length] - 1]]; };
	for (NSUInteger tag = 0; tag < 8; tag++) {
		NSString *identifier = [NSString stringWithFormat:@"Symbols.%lu", (unsigned long)tag];
		TSLaTeXPanelButton *button = [Catalog defaultButtonWithIdentifier:identifier];
		BOOL ok = [[Catalog buttonIdentifierOfTag:(NSInteger)tag inGroup:@"Symbols"] isEqual:identifier] && [Catalog tagOfButton:identifier] == (NSInteger)tag
			&& button.shapes.count == 6;
		NSMutableArray<NSString *> *names = [NSMutableArray array];
		for (NSUInteger place = 0; ok && place < 6; place++) {
			TSLaTeXPanelShape *shape = button.shapes[place];
			NSUInteger i = [order[place] unsignedIntegerValue];
			NSArray<NSString *> *pair = i == 0 ? plain[tag] : halves[tag];
			// A space after a half that ends in a letter, so that a selected word does not join its name.
			NSString *open = letterEnd(pair[0]) ? [pair[0] stringByAppendingString:@" "] : pair[0], *close = letterEnd(pair[1]) ? [pair[1] stringByAppendingString:@" "] : pair[1];
			NSString *command = [NSString stringWithFormat:@"%@%@#SEL##INS#%@%@", sizes[i][1], open, sizes[i][2], close];
			NSString *picture = i == 0 ? [NSString stringWithFormat:@"s%lu", (unsigned long)(56 + tag)] : [NSString stringWithFormat:@"s%luv%lu", (unsigned long)(56 + tag), (unsigned long)(i + 1)];
			NSString *name = i == 0 ? firstNames[tag] : sizes[i][0];
			ok = [shape.identifier isEqual:[NSString stringWithFormat:@"%@/%@", identifier, name]] && [shape.command isEqual:command]
				&& [shape.defaultCommand isEqual:command] && [shape.pictureName isEqual:picture];
			[names addObject:[button spokenNameOfShape:shape]];
		}
		// Each shape is named by its text without the tokens, all different, so no place is added.
		ok = ok && [[NSSet setWithArray:names] count] == 6;
		for (NSUInteger i = 0; ok && i < 6; i++)
			ok = [names[i] isEqual:TSLaTeXPanelShapeName(button.shapes[i].command)] && ![names[i] containsString:@"#"];
		// The face is the plain shape still, the default.
		TSLaTeXPanelFace *face = [Catalog faceOfButton:button language:nil];
		ok = ok && [button.defaultShape.identifier isEqual:[NSString stringWithFormat:@"%@/%@", identifier, firstNames[tag]]]
			&& [face.pictureName isEqual:button.defaultShape.pictureName] && face.enabled
			&& [face.accessibilityLabel isEqual:[Catalog nameOfShape:button.defaultShape language:nil]];
		Check(ok, [NSString stringWithFormat:@"brackets: %@ at tag %lu has the six shapes of %@ %@, their pictures and names %@", identifier, (unsigned long)tag, halves[tag][0], halves[tag][1], names]);
	}
	Check([[ShapeIDs([Catalog defaultButtonWithIdentifier:@"Symbols.0"]) componentsJoinedByString:@" "] isEqual:@"Symbols.0/left Symbols.0/paren Symbols.0/bigl Symbols.0/Bigl Symbols.0/biggl Symbols.0/Biggl"]
		  && [TSLaTeXPanelShapeName(@"\\bigl(#SEL##INS#\\bigr)") isEqual:@"\\bigl(\\bigr)"] && [TSLaTeXPanelShapeName(@"(#SEL##INS#)") isEqual:@"()"],
		  @"brackets: the identifiers of the shapes, and names such as () and \\bigl(\\bigr)");
	Check([[Catalog buttonIdentifierOfTag:51 inGroup:@"Symbols"] isEqual:@"Symbols.51"] && [[Catalog buttonIdentifierOfTag:52 inGroup:@"Symbols"] isEqual:@"Symbols.52"]
		  && [ShapeIDs([Catalog defaultButtonWithIdentifier:@"Symbols.51"]) isEqual:(@[@"Symbols.51/cdots", @"Symbols.51/dotsi"])] && [Catalog defaultButtonWithIdentifier:@"Symbols.55"] == nil,
		  @"brackets: tags 51 and 52 are \\cdots and \\vdots; no tag beyond the page");
	TSLaTeXPanelStore *store = StoreWith(nil, NULL);
	Check([[store buttonOfTag:1 inGroup:@"Symbols"].identifier isEqual:@"Symbols.1"] && [store buttonOfTag:30 inGroup:@"Greek"] == nil,
		  @"brackets: the store has the keys at their tags and nothing in an empty place");
}

// The buttons of the user's in the empty places of the pages (§2.3 Placed, §2.4, §3.1 the marks, §4.4): what is
// recognized and shown, the places occupied, adding, moving, deleting and changing them, Export and Import.
static NSString *const P = @"u:6B1F2D3A-0C4E-4F5A-9B7C-1D2E3F4A5B6C";
static NSString *const Q = @"u:0D0E0F10-1112-4314-9516-171819202122";

static NSDictionary *Shape(NSString *identifier, id command)
{
	return @{@"ID": identifier, @"Command": command};
}

// A button of the user's with one shape of its own.
static NSDictionary *UserButton(NSString *identifier, NSString *shape, NSString *command)
{
	return @{@"ID": identifier, @"Shapes": @[Shape(shape, command)]};
}

// Delete Button as the settings do it: asked first, and the stored value kept in the backups, when it loses unknown items.
static TSLaTeXPanelStoreWrite *_Nullable DeleteAsked(TSLaTeXPanelStore *store, NSString *identifier)
{
	TSLaTeXPanelReplacement *replacement = [store replacementDeletingButton:identifier];
	TSLaTeXPanelStoreWrite *write = nil;
	if (replacement != nil)
		[store commitReplacement:replacement backupURL:NULL write:&write];
	return write;
}

static NSArray<NSString *> *Problems(TSLaTeXPanelStore *store, NSArray<NSNumber *> *_Nullable *_Nullable repairs)
{
	NSArray<NSString *> *problems = nil;
	NSArray<NSNumber *> *ways = nil;
	NSData *data = [store exportedDataWithProblems:&problems repairs:&ways];
	if (repairs)
		*repairs = ways;
	return data != nil ? @[] : problems ?: @[];
}

static void CheckPlaced(void)
{
	TSMemoryDefaults *defaults;
	NSString *home;
	NSArray<NSNumber *> *repairs;
	NSArray<NSString *> *problems;
	NSString *s1 = @"u:00000000-0000-0000-0002-000000000001", *s2 = @"u:00000000-0000-0000-0002-000000000002", *s3 = @"u:00000000-0000-0000-0002-000000000003";

	// Recognized and shown: on its page, by its tag and by its ID, with its name and shapes; its place occupied.
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Placed": @{@"Greek.30": @{@"ID": P.lowercaseString, @"Title": @"digamma", @"Shapes": @[Shape(s1, @"\\digamma")]}}}), &defaults);
	TSLaTeXPanelButton *button = [store placedButtonOfTag:30 inGroup:@"Greek"];
	NSString *group = nil;
	NSInteger tag = 0;
	Check(button != nil && [button isEqual:[store buttonWithIdentifier:P]] && [button.group isEqual:@"Greek"] && [button isCustom] && [NameOf(button) isEqual:@"digamma"]
		  && [button.displayedShape.command isEqual:@"\\digamma"] && [store isPlacedButton:P group:&group tag:&tag] && [group isEqual:@"Greek"] && tag == 30
		  && [[store placedButtonsOfGroup:@"Greek"] count] == 1 && [store placedButtonsOfGroup:@"Symbols"].count == 0 && [store buttonOfTag:30 inGroup:@"Greek"] == nil,
		  @"placed: shown in its place of its page, found by its ID in either case");
	Check([store isPlaceOccupied:30 inGroup:@"Greek"] && ![store canAddButtonAtTag:30 inGroup:@"Greek"] && [store canAddButtonAtTag:31 inGroup:@"Greek"]
		  && ![store canAddButtonAtTag:33 inGroup:@"Greek"] && ![store canAddButtonAtTag:0 inGroup:@"Customized"] && [store isEmptyPlace:54 inGroup:@"Greek"] && ![store isEmptyPlace:55 inGroup:@"Greek"],
		  @"placed: a place with a key is occupied; a button can be added only in an empty place not occupied");
	Check([[Catalog faceOfButton:button language:nil].title isEqual:@"digamma"] && ![store isButtonContentChanged:P] && [store canChangeButton:P] && [store canDeleteButton:P] && [store canMoveButton:P],
		  @"placed: a button of the user's: its name, no dot, can be changed, deleted and moved");
	Check([store usableShape:s1 ofButton:P] != nil && [store chooseShape:s1 ofButton:P] == TSLaTeXPanelChoiceUnchanged, @"placed: its shape is inserted; choosing the shape shown writes nothing");
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": @{@"ID": P, @"Shapes": @[Shape(s1, @"\\digamma"), Shape(s2, @""), Shape(s3, @"\\x")]}}}), &defaults);
	Check([store usableShape:s2 ofButton:P] == nil && [store chooseShape:s2 ofButton:P] == TSLaTeXPanelChoiceUnavailable && [store chooseShape:s3 ofButton:P] == TSLaTeXPanelChoiceSaved
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Greek.30"][@"Chosen"] isEqual:s3] && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil
		  && [[store buttonWithIdentifier:P].displayedShape.identifier isEqual:s3], @"placed: a shape chosen once inserted is kept in its item; a draft is not inserted");

	// Each place a key of Placed has is occupied, whatever its value; an item not recognized is not shown.
	NSString *s4 = @"u:00000000-0000-0000-0002-000000000004";
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": @{@"ID": @"Greek.1"}, @"Greek.31": @{@"ID": @"Customized.0", @"Shapes": @42}, @"Greek.33": UserButton(Q, s4, @"x"),
									   @"Greek.054": UserButton(Q, s4, @"x"), @"Greek.99": UserButton(P, s1, @"y")}}), &defaults);
	Check([store placedButtonsOfGroup:@"Greek"].count == 0 && [store buttonWithIdentifier:P] == nil && [store buttonWithIdentifier:Q] == nil
		  && [store isPlaceOccupied:30 inGroup:@"Greek"] && [store isPlaceOccupied:31 inGroup:@"Greek"] && ![store canAddButtonAtTag:30 inGroup:@"Greek"] && [store canAddButtonAtTag:32 inGroup:@"Greek"]
		  && [store canAddButtonAtTag:54 inGroup:@"Greek"],
		  @"placed: a default ID, the place of a button TeXShop has, a key not of the form of a place, a place outside the page: not shown; their places occupied");
	TSLaTeXPanelButton *made = nil;
	Check([store addButtonAtTag:30 inGroup:@"Greek" button:&made] == nil && made == nil, @"placed: nothing is added in a place occupied by an item not recognized");
	// Another process writes to the place while it is shown free: Add writes nothing.
	TSHookedDefaults *hooked = [TSHookedDefaults new];
	hooked.values[TSLaTeXPanelButtonsKey] = V(@{});
	store = MakeStore(hooked, NULL);
	Check([store canAddButtonAtTag:30 inGroup:@"Greek"], @"placed: a free place");
	hooked.readsUntilChange = 1;
	hooked.change = ^(TSHookedDefaults *d) { d.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": @{@"Greek.30": @{@"ID": @"Greek.1"}}}); };
	hooked.writes = 0;
	Check([store addButtonAtTag:30 inGroup:@"Greek" button:NULL] == nil && hooked.writes == 0 && ![store canAddButtonAtTag:30 inGroup:@"Greek"],
		  @"placed: a place taken elsewhere meanwhile: Add writes nothing");
	// Adding: a button of drafts only, in its place, one write; the record of completion.plist is skipped.
	store = StoreWith(nil, &defaults);
	TSLaTeXPanelStoreWrite *write = [store addButtonAtTag:52 inGroup:@"Greek" button:&made];
	NSDictionary *item = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Greek.52"];
	Check(write != nil && made != nil && TSLaTeXPanelIsUserIdentifier(made.identifier) && made.shapes.count == 1 && !made.usable && [item[@"ID"] isEqual:made.identifier]
		  && [[store placedButtonOfTag:52 inGroup:@"Greek"] isEqual:made] && [defaults.values[TSLaTeXPanelButtonsKey][@"ImportedCompletion"] isEqual:@{@"Result": @"skipped"}],
		  [NSString stringWithFormat:@"placed: Add puts a button of drafts only in the place %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	Check([store placeButton:made atTag:53 inGroup:@"Greek"] == nil, @"placed: an ID a recognized item has is not placed twice");
	// Its name and shapes are changed in its item; Placed is the only container written.
	write = [store modifyButton:made.identifier using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
		return [Named(current, @"mine") buttonWithCommand:@"\\mine" ofShape:current.shapes[0].identifier];
	}];
	item = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Greek.52"];
	Check(write != nil && [item[@"Shapes"][0][@"Title"] isEqual:@"mine"] && item[@"Title"] == nil && [item[@"Shapes"][0][@"Command"] isEqual:@"\\mine"] && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil && [[store buttonWithIdentifier:made.identifier].displayedShape.command isEqual:@"\\mine"],
		  [NSString stringWithFormat:@"placed: the name and the command written in its item %@", item]);
	// Undo and redo are the raw values.
	[store restoreValue:write.previousValue expecting:write.writtenValue];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Greek.52"] isEqual:@{@"ID": made.identifier, @"Shapes": @[@{@"ID": made.shapes[0].identifier, @"Command": @""}]}],
		  [NSString stringWithFormat:@"placed: undo writes the raw value back %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	// Deleting the only one leaves no Placed.
	Check([store deleteButton:made.identifier] != nil && defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] == nil && [store placedButtonsOfGroup:@"Greek"].count == 0,
		  @"placed: deleting the last button in an empty place removes Placed");

	// The ranks (§2.3): the first item of an identifier, by the order of the places, is shown; a later one leaves its
	// place empty and occupied, and Export advises deleting the button.
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\p"), @"Greek.31": @{@"ID": P, @"Shapes": @42}}}), &defaults);
	problems = Problems(store, &repairs);
	Check([store placedButtonOfTag:31 inGroup:@"Greek"] == nil && [[store placedButtonOfTag:30 inGroup:@"Greek"].identifier isEqual:P] && [store isPlaceOccupied:31 inGroup:@"Greek"]
		  && [problems isEqual:@[[NSString stringWithFormat:@"Placed.Greek.31.Shapes (%@)", P]]] && [repairs isEqual:@[@(TSLaTeXPanelRepairDeleteButton)]],
		  [NSString stringWithFormat:@"placed: one item of an identifier shown, the other place empty; Export advises deleting it %@ %@", problems, repairs]);
	// A name not of its kind is ignored, the usable shape is used; Export stops at it.
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": @{@"ID": P, @"Title": @42, @"Shapes": @[Shape(s1, @"\\digamma")]}}}), &defaults);
	button = [store buttonWithIdentifier:P];
	problems = Problems(store, NULL);
	Check(NameOf(button) == nil && [[Catalog faceOfButton:button language:nil].title isEqual:@"\\digamma"] && [store usableShape:s1 ofButton:P] != nil
		  && [problems isEqual:@[[NSString stringWithFormat:@"Placed.Greek.30.Title (%@)", P]]], [NSString stringWithFormat:@"placed: Title = 42 is ignored; Export stops %@", problems]);

	// Moving (§2.3): the same UUID at Greek.30 and Greek.31: the one shown cannot be moved.
	NSDictionary *two = V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\digamma"), @"Greek.31": UserButton(P, s2, @"\\varkappa")}});
	hooked = [TSHookedDefaults new];
	hooked.values[TSLaTeXPanelButtonsKey] = two;
	store = MakeStore(hooked, NULL);
	hooked.writes = 0;
	Check([[store placedButtonOfTag:30 inGroup:@"Greek"].displayedShape.command isEqual:@"\\digamma"] && [store placedButtonOfTag:31 inGroup:@"Greek"] == nil
		  && ![store canMoveButton:P] && ![store canMoveButton:P toTag:32] && [store moveButton:P toTag:32] == nil && hooked.writes == 0,
		  @"placed: with another item of its UUID, the button cannot be moved; nothing written");
	// No repeat: moved, as it is; undo and redo by the raw values of the places.
	NSDictionary *one = V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\digamma")}});
	store = StoreWith(one, &defaults);
	Check(![store canMoveButton:P toTag:30] && ![store canMoveButton:P toTag:33] && ![store canMoveButton:P toTag:35] && [store canMoveButton:P toTag:32], @"placed: moved to an empty place of its page only");
	write = [store moveButton:P toTag:32];
	Check(write != nil && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] isEqual:@{@"Greek.32": UserButton(P, s1, @"\\digamma")}] && [store placedButtonOfTag:32 inGroup:@"Greek"] != nil
		  && [store placedButtonOfTag:30 inGroup:@"Greek"] == nil && ![store isPlaceOccupied:30 inGroup:@"Greek"] && [store canAddButtonAtTag:30 inGroup:@"Greek"],
		  @"placed: moved to Greek.32 with its ID and contents; Greek.30 is free again");
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(undo != nil && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] isEqual:one[@"Placed"]] && [store placedButtonOfTag:30 inGroup:@"Greek"] != nil
		  && [store restoreValue:write.writtenValue expecting:undo.writtenValue] != nil && [store placedButtonOfTag:32 inGroup:@"Greek"] != nil, @"placed: undo and redo of a move");
	// (a) a recognized item of the same UUID (above): not moved; (c) a key that is no place: moved.
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\digamma"), @"Greek.99": @{@"ID": P}}}), &defaults);
	Check([store canMoveButton:P toTag:32] && [store moveButton:P toTag:32] != nil && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Greek.99"] isEqual:@{@"ID": P}],
		  @"placed: an item under a key that is no place does not keep it from moving, and stays");
	// Moving to a place taken meanwhile writes nothing.
	hooked = [TSHookedDefaults new];
	hooked.values[TSLaTeXPanelButtonsKey] = one;
	store = MakeStore(hooked, NULL);
	hooked.readsUntilChange = 1;
	hooked.change = ^(TSHookedDefaults *d) { d.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\digamma"), @"Greek.32": @{@"ID": @"x"}}}); };
	hooked.writes = 0;
	Check([store moveButton:P toTag:32] == nil && hooked.writes == 0, @"placed: a place taken elsewhere meanwhile: Move writes nothing");

	// Deleting (§2.3): unknown data in an item that goes is asked for and kept in the backups; a key that is no place stays.
	NSDictionary *unknown = V(@{@"Placed": @{@"Greek.30": @{@"ID": P, @"X": @1, @"Shapes": @[Shape(s1, @"\\digamma")]}, @"Greek.99": @{@"ID": P}}});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = unknown;
	store = MakeStore(defaults, &home);
	TSLaTeXPanelReplacement *replacement = [store replacementDeletingButton:P];
	Check([store deleteButton:P] == nil && replacement.isDeletion && replacement.lostUnknownItemCount == 1 && replacement.needsBackup && replacement.lostChangeCount == 1,
		  [NSString stringWithFormat:@"placed: deleting asks for 1 unknown item (%lu)", (unsigned long)replacement.lostUnknownItemCount]);
	[@"" writeToFile:[home stringByAppendingPathComponent:@"Backups"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
	Check([store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultBackupFailed && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:unknown],
		  @"placed: deleting with no backup changes nothing");
	[NSFileManager.defaultManager removeItemAtPath:[home stringByAppendingPathComponent:@"Backups"] error:NULL];
	write = nil;
	Check([store commitReplacement:replacement backupURL:NULL write:&write] == TSLaTeXPanelCommitResultCommitted && Backups(home).count == 1
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] isEqual:@{@"Greek.99": @{@"ID": P}}] && [store isPlaceOccupied:99 inGroup:@"Greek"] == NO,
		  [NSString stringWithFormat:@"placed: Greek.30 deleted, Greek.99 stays %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(undo != nil && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Greek.30"][@"X"] isEqual:@1]
		  && [store restoreValue:write.writtenValue expecting:undo.writtenValue] != nil && defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Greek.30"] == nil && Backups(home).count == 1,
		  @"placed: undo brings Greek.30 back with X, redo deletes it again; no more backups");
	// A UUID button is deleted from every place at once; undo puts them back where they were.
	NSDictionary *both = V(@{@"Placed": @{@"Customized.18": UserButton(P, s1, @"\\p"), @"Greek.31": UserButton(P, s2, @"\\q"), @"Greek.32": UserButton(Q, s3, @"\\r")}});
	store = StoreWith(both, &defaults);
	write = [store deleteButton:P];
	Check(write != nil && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] isEqual:@{@"Greek.32": UserButton(Q, s3, @"\\r")}], @"placed: deleting a UUID removes its items in every place");
	Check([store restoreValue:write.previousValue expecting:write.writtenValue] != nil && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] isEqual:both[@"Placed"]], @"placed: undo puts them back");
	// An item of Placed with the ID of a button TeXShop comes with is not recognized: its place stays occupied.
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": @{@"ID": @"Customized.0"}}}), &defaults);
	Check(![store canDeleteButton:@"Customized.0"] && [store deleteButton:@"Customized.0"] == nil && [store isPlaceOccupied:30 inGroup:@"Greek"],
		  @"placed: Customized.0 is not deleted; the item of Placed with its ID keeps its place occupied");
	Check(![store canDeleteButton:@"Symbols.42"] && [store deleteButton:@"Symbols.42"] == nil, @"placed: a button of another page TeXShop has is not deleted");
	// The conditions of deleting: Placed = 42, no button of the user's can be deleted; a leftover Custom = 42 is not read.
	store = StoreWith(V(@{@"Custom": @42, @"Placed": @{@"Greek.30": UserButton(P, s1, @"\\p")}}), &defaults);
	Check([store canDeleteButton:P] && [store exportedDataWithProblems:NULL] != nil, @"placed: Custom = 42 is not read: the button in the place can be deleted, and exported");
	store = StoreWith(V(@{@"Placed": @42}), &defaults);
	problems = Problems(store, &repairs);
	Check([store canChangeGroup:@"Symbols"] && !store.canChangePlacedButtons && ![store canAddButtonAtTag:31 inGroup:@"Greek"] && ![store canAddButtonAtTag:18 inGroup:@"Customized"]
		  && [repairs isEqual:(@[@(TSLaTeXPanelRepairResetAll)])],
		  [NSString stringWithFormat:@"placed: Placed = 42: nothing added; Reset All advised %@ %@", problems, repairs]);

	// Export (§2.4 the depth of the checks).
	Check(TSLaTeXPanelCheckValue(V(@{@"Placed": @{@"Greek.30": @42}}), Catalog, &problems) == TSLaTeXPanelFileKindBroken && [problems isEqual:@[@"Placed.Greek.30"]]
		  && TSLaTeXPanelCheckValue(V(@{@"Placed": @{@"Greek.30": @{@"Title": @"x"}}}), Catalog, NULL) == TSLaTeXPanelFileKindBroken
		  && TSLaTeXPanelCheckValue(V(@{@"Placed": @42}), Catalog, NULL) == TSLaTeXPanelFileKindBroken
		  && TSLaTeXPanelCheckValue(V(@{@"Placed": @{@"Greek.30": @{@"ID": P, @"Shapes": @42}}}), Catalog, NULL) == TSLaTeXPanelFileKindBroken
		  && TSLaTeXPanelCheckValue(V(@{@"Buttons": @{@"Customized.0": @{@"Shapes": @42}}}), Catalog, NULL) == TSLaTeXPanelFileKindBroken,
		  @"export: Placed of the wrong kind, items without ID, a recognized item with Shapes = 42, Customized.0 with Shapes = 42 are refused");
	for (NSDictionary *value in @[V(@{@"Placed": @{@"Greek.30": @{@"ID": @"Customized.0", @"Shapes": @42}}}), V(@{@"Placed": @{@"Greek.99": @{@"ID": P, @"Shapes": @42}}})]) {
		store = StoreWith(value, NULL);
		NSData *first = [store exportedDataWithProblems:NULL];
		TSLaTeXPanelStore *other = StoreWith(nil, &defaults);
		replacement = [other replacementImporting:first != nil ? [NSPropertyListSerialization propertyListWithData:first options:0 format:NULL error:NULL] : @{} kind:NULL problems:NULL];
		Check(first != nil && replacement != nil && [other commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultCommitted
			  && [[other exportedDataWithProblems:NULL] isEqual:first], [NSString stringWithFormat:@"export: an item not recognized goes there and back as it is %@", value]);
	}
	// A repeat of a shape in the item shown: deleting the shape; in an item not shown: deleting the button.
	NSDictionary *repeat = @{@"ID": P, @"Shapes": @[Shape(s1, @"\\s"), Shape(s1, @42), Shape(s2, @"\\t")]};
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": repeat}}), &defaults);
	problems = Problems(store, &repairs);
	Check([repairs isEqual:@[@(TSLaTeXPanelRepairDeleteShape)]] && [store removeShape:s1 ofButton:P] != nil && [store exportedDataWithProblems:NULL] != nil
		  && [ShapeIDs([store buttonWithIdentifier:P]) isEqual:@[s2]], [NSString stringWithFormat:@"export: a repeat in the button shown: delete the shape %@ %@", problems, repairs]);
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\p"), @"Greek.31": repeat}}), &defaults);
	problems = Problems(store, &repairs);
	Check([repairs isEqual:@[@(TSLaTeXPanelRepairDeleteButton)]] && DeleteAsked(store, P) != nil && defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] == nil
		  && [store exportedDataWithProblems:NULL] != nil, [NSString stringWithFormat:@"export: a repeat in a button not shown: delete the button %@ %@", problems, repairs]);
	// Import counts the recognized items by their keys with places (§2.4).
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\p")}}), &defaults);
	replacement = [store replacementImporting:V(@{@"Placed": @{@"Greek.31": UserButton(P, s1, @"\\p")}}) kind:NULL problems:NULL];
	Check(replacement.changedButtonCount == 1 && replacement.lostChangeCount == 1, @"import: P from Greek.30 to Greek.31: 1 change, 1 removed");
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\p"), @"Greek.31": UserButton(P, s1, @"\\p")}}), &defaults);
	replacement = [store replacementImporting:V(@{@"Placed": @{@"Greek.31": UserButton(P, s1, @"\\p")}}) kind:NULL problems:NULL];
	Check(replacement.changedButtonCount == 0 && replacement.lostChangeCount == 1 && [store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultCommitted
		  && [store placedButtonOfTag:31 inGroup:@"Greek"] != nil, @"import: Greek.30 and 31, then 31 alone: 0 change, 1 removed; 31 shown");
	// A file without Placed: the present Placed goes.
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\p")}}), &defaults);
	replacement = [store replacementImporting:V(@{@"Buttons": @{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing"}}}) kind:NULL problems:NULL];
	Check(replacement.lostChangeCount == 1 && [store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultCommitted
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] == nil && [store placedButtonOfTag:30 inGroup:@"Greek"] == nil, @"import: a file without Placed: the present Placed goes");
	// Reset All removes Placed with what it holds; leaving the read-only state by Import takes the file's Placed.
	store = StoreWith(V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\p"), @"Greek.99": @7}, @"Top": @1}), &defaults);
	replacement = [store replacementResettingAll];
	Check(replacement.lostUnknownItemCount == 1 && replacement.lostChangeCount == 1 && [store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultCommitted
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] == nil && [defaults.values[TSLaTeXPanelButtonsKey][@"Top"] isEqual:@1], @"reset all: Placed goes");
	store = StoreWith(@{@"Version": @2, @"Placed": @{@"Greek.31": @{}}}, &defaults);
	replacement = [store replacementImporting:V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\p")}}) kind:NULL problems:NULL];
	Check(replacement.isRecovery && [store commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultCommitted
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] isEqual:@{@"Greek.30": UserButton(P, s1, @"\\p")}] && [store placedButtonOfTag:30 inGroup:@"Greek"] != nil,
		  @"recovery: Import takes the file's Placed");
	store = StoreWith(@{@"Version": @2, @"Placed": @{@"Greek.31": @{}}}, &defaults);
	Check([store placedButtonOfTag:31 inGroup:@"Greek"] == nil && ![store canAddButtonAtTag:30 inGroup:@"Greek"] && [store addButtonAtTag:30 inGroup:@"Greek" button:NULL] == nil,
		  @"read only: nothing is added");
}

// The marks (§3.1): content changed, without Chosen; choice changed, a Chosen.
static void CheckMarks(void)
{
	NSDictionary<NSString *, NSArray<NSNumber *> *> *cases = @{
		@"chosen": @[@NO, @YES], @"command": @[@YES, @NO], @"as it came": @[@YES, @NO], @"order": @[@YES, @NO], @"broken": @[@YES, @NO], @"empty": @[@NO, @NO]};
	NSDictionary<NSString *, id> *entries = @{
		@"chosen": @{@"Chosen": @"Symbols.42/varnothing"},
		@"command": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset", @"Command": @"\\x"}]},
		@"as it came": @{@"Shapes": @[@{@"ID": @"Symbols.42/emptyset"}]},
		@"order": @{@"Shapes": @[@{@"ID": @"Symbols.42/varnothing"}, @{@"ID": @"Symbols.42/emptyset"}]},
		@"broken": @42, @"empty": @{}};
	for (NSString *name in cases) {
		TSLaTeXPanelStore *store = StoreWith(V(@{@"Buttons": @{@"Symbols.42": entries[name]}}), NULL);
		BOOL content = [store isButtonContentChanged:@"Symbols.42"], choice = [store isButtonChoiceChanged:@"Symbols.42"];
		Check(content == [cases[name][0] boolValue] && choice == [cases[name][1] boolValue] && [store hasStoredEntryForButton:@"Symbols.42"] == (content || choice),
			  [NSString stringWithFormat:@"marks: Symbols.42 %@: content %d, choice %d", name, content, choice]);
	}
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Buttons": @{@"Customized.5": @{@"Chosen": @"Customized.5/subparagraph"}, @"Customized.3": @{@"Shapes": @[@{@"ID": @"Customized.3/subsection", @"Command": @"\\x"}]}},
											 @"Placed": @{@"Customized.18": UserButton(P, @"u:00000000-0000-0000-0002-000000000001", @"x")}}), NULL);
	Check(![store isButtonContentChanged:@"Customized.5"] && [store isButtonChoiceChanged:@"Customized.5"] && [store isButtonContentChanged:@"Customized.3"]
		  && ![store isButtonContentChanged:P] && ![store isButtonChoiceChanged:P] && ![store hasStoredEntryForButton:@"Customized.0"],
		  @"marks: the Document page as any other; Chosen alone a choice; a command a change; none for a button of the user's");
	store = StoreWith(V(@{@"Buttons": @42}), NULL);
	Check(![store isButtonContentChanged:@"Symbols.42"] && ![store hasStoredEntryForButton:@"Symbols.42"], @"marks: no mark while Buttons is not of its kind");
}

// The default shapes of the catalog (Default, §2.2), with the catalog of the source tree, whose buttons all have one:
// Typeface.10 (the sizes of type, in the order of meaning, small its default) and Customized.0 (part, chapter and
// section, section its default and its former entry) among them; or the same catalog with no Default at all.
static TSLaTeXPanelCatalog *CatalogWithDefaults(BOOL defaults, void (^_Nullable more)(NSMutableDictionary *plist))
{
	NSMutableDictionary *plist = [NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:[Work stringByAppendingPathComponent:@"../DefaultButtons.plist"]]
		options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL];
	if (!defaults)
		for (NSMutableDictionary *group in plist[@"Groups"])
			for (NSMutableDictionary *button in group[@"Buttons"])
				[button removeObjectForKey:@"Default"];
	if (more)
		more(plist);
	return [[TSLaTeXPanelCatalog alloc] initWithPropertyList:plist];
}

static TSLaTeXPanelStore *StoreOfCatalog(TSLaTeXPanelCatalog *catalog, TSMemoryDefaults *defaults, NSString *_Nullable *_Nullable home)
{
	NSString *folder;
	(void)MakeStore(defaults, &folder);
	if (home)
		*home = folder;
	return [[TSLaTeXPanelStore alloc] initWithDefaults:defaults catalog:catalog libraryFolder:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Library"]]
										 backupFolder:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"Backups"]]];
}

static NSString *SizeShape(NSString *size) { return [@"Typeface.10/" stringByAppendingString:size]; }

static void CheckDefaultShapes(void)
{
	TSLaTeXPanelCatalog *catalog = CatalogWithDefaults(YES, nil);
	Check(catalog != nil && [[catalog defaultButtonWithIdentifier:@"Typeface.10"].defaultShapeIdentifier isEqual:SizeShape(@"small")]
		  && [ShapeIDs([catalog defaultButtonWithIdentifier:@"Typeface.10"]).firstObject isEqual:SizeShape(@"Huge")]
		  && [[catalog defaultButtonWithIdentifier:@"Customized.5"].defaultShapeIdentifier isEqual:@"Customized.5/paragraph"]
		  && [ShapeIDs([catalog defaultButtonWithIdentifier:@"Customized.5"]) isEqual:(@[@"Customized.5/paragraph", @"Customized.5/subparagraph"])]
		  && [[catalog defaultButtonWithIdentifier:@"Symbols.42"].defaultShapeIdentifier isEqual:@"Symbols.42/emptyset"]
		  && [CatalogWithDefaults(NO, nil) defaultButtonWithIdentifier:@"Typeface.10"].defaultShapeIdentifier == nil,
		  @"Default: the catalog has it, small of the sizes (Huge first) and paragraph of paragraph and subparagraph; the one without has none");
	// (a) Nothing changed: small inserted, Huge first in the chevron (the two apart), no entry.
	TSHookedDefaults *defaults = [TSHookedDefaults new];
	TSLaTeXPanelStore *store = StoreOfCatalog(catalog, defaults, NULL);
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Typeface.10"];
	Check([button.displayedShape.identifier isEqual:SizeShape(@"small")] && [button.usableShapes.firstObject.identifier isEqual:SizeShape(@"Huge")]
		  && button.chosenShapeIdentifier == nil && ![store hasStoredEntryForButton:@"Typeface.10"] && ![store isButtonChanged:@"Typeface.10"],
		  [NSString stringWithFormat:@"Default (a): small shown, Huge first, nothing stored (%@)", button.displayedShape.identifier]);
	// (b) The panel: small again writes nothing; Huge writes once; small then is a choice of its own, written once and
	// kept; Reset Button sets it back to the implicit small.
	Check([store chooseShape:SizeShape(@"small") ofButton:@"Typeface.10"] == TSLaTeXPanelChoiceUnchanged && defaults.writes == 0, @"Default (b): small, shown already, writes nothing");
	Check([store chooseShape:SizeShape(@"Huge") ofButton:@"Typeface.10"] == TSLaTeXPanelChoiceSaved && defaults.writes == 1
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Typeface.10"] isEqual:@{@"Chosen": SizeShape(@"Huge")}], @"Default (b): Huge is written once");
	Check([store chooseShape:SizeShape(@"small") ofButton:@"Typeface.10"] == TSLaTeXPanelChoiceSaved && defaults.writes == 2
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Typeface.10"] isEqual:@{@"Chosen": SizeShape(@"small")}]
		  && ![store isButtonContentChanged:@"Typeface.10"] && [store hasStoredEntryForButton:@"Typeface.10"],
		  [NSString stringWithFormat:@"Default (b): small after Huge is kept as chosen, no dot, Reset Button usable %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	Check([store resetButton:@"Typeface.10"] != nil && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil
		  && [[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"small")], @"Default (b): Reset Button: the implicit small again");
	// (c) small moved to the end, nothing chosen: small still shown, the dot; Undo sets the order and the entry back.
	button = [store buttonWithIdentifier:@"Typeface.10"];
	NSMutableArray<TSLaTeXPanelShape *> *order = [button.shapes mutableCopy];
	TSLaTeXPanelShape *small = [button shapeWithIdentifier:SizeShape(@"small")];
	[order removeObject:small];
	[order addObject:small];
	TSLaTeXPanelStoreWrite *write = [store updateButton:[button buttonWithShapes:order]];
	button = [store buttonWithIdentifier:@"Typeface.10"];
	Check(write != nil && [button.shapes.lastObject.identifier isEqual:SizeShape(@"small")] && [button.displayedShape.identifier isEqual:SizeShape(@"small")]
		  && button.chosenShapeIdentifier == nil && [store isButtonContentChanged:@"Typeface.10"]
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Typeface.10"][@"Chosen"] == nil && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Typeface.10"][@"Default"] == nil,
		  [NSString stringWithFormat:@"Default (c): moved to the end small stays shown, the dot, nothing chosen %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	[store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil && [[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"small")],
		  @"Default (c): Undo sets the order back, no entry");
	// (d) small deleted: Huge, the first usable; Undo: small again. small emptied: Huge; Undo: small. One write each.
	NSInteger writes = defaults.writes;
	write = [store removeShape:SizeShape(@"small") ofButton:@"Typeface.10"];
	Check(write != nil && [defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Typeface.10"][@"Removed"] isEqual:@[SizeShape(@"small")]]
		  && [[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"Huge")] && defaults.writes == writes + 1,
		  @"Default (d): small deleted: Huge shown");
	// (e) Huge chosen on the panel then is the implicit shape: nothing written, and Undo of the deletion shows small.
	Check([store chooseShape:SizeShape(@"Huge") ofButton:@"Typeface.10"] == TSLaTeXPanelChoiceUnchanged && defaults.writes == writes + 1, @"Default (e): Huge, shown in place of small, writes nothing");
	[store restoreValue:write.previousValue expecting:write.writtenValue];
	Check([[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"small")] && defaults.writes == writes + 2, @"Default (d)(e): Undo of the deletion: small again");
	write = [store updateButton:[[store buttonWithIdentifier:@"Typeface.10"] buttonWithCommand:@"" ofShape:SizeShape(@"small")]];
	Check(write != nil && [[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"Huge")], @"Default (d): small a draft: Huge shown");
	[store restoreValue:write.previousValue expecting:write.writtenValue];
	Check([[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"small")], @"Default (d): its command back: small again");
	// (f) Chosen small given explicitly (the radio button of the settings): kept, not taken for the default.
	[store updateButton:[[store buttonWithIdentifier:@"Typeface.10"] buttonWithChosenShapeIdentifier:SizeShape(@"Huge")]];
	[store updateButton:[[store buttonWithIdentifier:@"Typeface.10"] buttonWithChosenShapeIdentifier:SizeShape(@"small")]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Typeface.10"] isEqual:@{@"Chosen": SizeShape(@"small")}] && ![store isButtonContentChanged:@"Typeface.10"]
		  && [store hasStoredEntryForButton:@"Typeface.10"], @"Default (f): Huge then small chosen: Chosen small kept, no dot, Reset Button usable");

	// A choice that cannot be used shows the implicit shape: an unknown one, and one emptied.
	store = StoreOfCatalog(catalog, [TSMemoryDefaults new], NULL);
	((TSMemoryDefaults *)[store valueForKey:@"defaults"]).values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Typeface.10": @{@"Chosen": @"Typeface.10/none"}}});
	[store takeInStoredValue];
	Check([[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"small")], @"Default: an unknown Chosen shows small");
	((TSMemoryDefaults *)[store valueForKey:@"defaults"]).values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Typeface.10": @{@"Chosen": SizeShape(@"Huge"), @"Shapes": @[@{@"ID": SizeShape(@"Huge"), @"Command": @""}]}}});
	[store takeInStoredValue];
	Check([[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"small")], @"Default: a Chosen emptied shows small");

	// Default in a stored entry is a key this version does not know: not read, kept, a change, carried by a write and
	// by Export and Import; the entry is not shortened away.
	TSMemoryDefaults *memory = [TSMemoryDefaults new];
	memory.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Typeface.10": @{@"Default": SizeShape(@"Huge")}, @"Customized.5": @{@"Default": @"Customized.5/subparagraph"}}});
	store = StoreOfCatalog(catalog, memory, NULL);
	Check([[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"small")] && [[store buttonWithIdentifier:@"Customized.5"].displayedShape.identifier isEqual:@"Customized.5/paragraph"]
		  && [store isButtonContentChanged:@"Typeface.10"] && [store isButtonContentChanged:@"Customized.5"], @"Default: a Default stored is not read, and is a change");
	[store chooseShape:SizeShape(@"Huge") ofButton:@"Typeface.10"];
	[store updateButton:[[store buttonWithIdentifier:@"Customized.5"] buttonWithChosenShapeIdentifier:@"Customized.5/subparagraph"]];
	Check([memory.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Typeface.10"] isEqual:(@{@"Default": SizeShape(@"Huge"), @"Chosen": SizeShape(@"Huge")})]
		  && [memory.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Customized.5"] isEqual:(@{@"Default": @"Customized.5/subparagraph", @"Chosen": @"Customized.5/subparagraph"})],
		  [NSString stringWithFormat:@"Default: a Default stored is kept by a write %@", memory.values[TSLaTeXPanelButtonsKey]]);
	[store chooseShape:SizeShape(@"small") ofButton:@"Typeface.10"];
	[store resetButton:@"Typeface.10"];
	Check(memory.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Typeface.10"] != nil || [store replacementResettingButton:@"Typeface.10"].lostUnknownItemCount > 0,
		  @"Default: a Default stored is not reset away without asking");
	NSData *exported = [store exportedDataWithProblems:NULL];
	TSLaTeXPanelStore *other = StoreOfCatalog(catalog, [TSMemoryDefaults new], NULL);
	TSLaTeXPanelReplacement *replacement = exported != nil ? [other replacementImporting:[NSPropertyListSerialization propertyListWithData:exported options:0 format:NULL error:NULL] kind:NULL problems:NULL] : nil;
	TSLaTeXPanelStoreWrite *imported = nil;
	if (replacement != nil)
		[other commitReplacement:replacement backupURL:NULL write:&imported];
	Check(imported != nil && [imported.writtenValue[@"Buttons"][@"Typeface.10"][@"Default"] isEqual:SizeShape(@"Huge")] && [imported.writtenValue[@"Buttons"][@"Customized.5"][@"Default"] isEqual:@"Customized.5/subparagraph"],
		  [NSString stringWithFormat:@"Default: a Default stored goes out by Export and in by Import %@", imported.writtenValue]);

	// No shape left: the default shape as it came is shown in their place, and the rule of §2.2 applies to it.
	store = StoreOfCatalog(catalog, [TSMemoryDefaults new], NULL);
	NSMutableArray *all = [NSMutableArray array];
	for (TSLaTeXPanelShape *shape in [catalog defaultButtonWithIdentifier:@"Typeface.10"].shapes)
		[all addObject:shape.identifier];
	((TSMemoryDefaults *)[store valueForKey:@"defaults"]).values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Typeface.10": @{@"Removed": all}}});
	[store takeInStoredValue];
	button = [store buttonWithIdentifier:@"Typeface.10"];
	Check([ShapeIDs(button) isEqual:@[SizeShape(@"small")]] && [button.displayedShape.identifier isEqual:SizeShape(@"small")], [NSString stringWithFormat:@"Default: all removed: small shown in their place %@", ShapeIDs(button)]);

	// Without Default the implicit shape is the first usable one, as before.
	TSLaTeXPanelCatalog *plain = CatalogWithDefaults(NO, nil);
	store = StoreOfCatalog(plain, [TSMemoryDefaults new], NULL);
	Check([[store buttonWithIdentifier:@"Typeface.10"].displayedShape.identifier isEqual:SizeShape(@"Huge")] && [[store buttonWithIdentifier:@"Customized.5"].displayedShape.identifier isEqual:@"Customized.5/paragraph"],
		  @"Default: without it, the first shape is shown");

	// Duplicating a button (TSLaTeXPanelButton): the copy shows what the button shows, small of the sizes when nothing
	// is chosen; without Default, a Chosen of a draft is copied as it is.
	TSLaTeXPanelButton *sizes = [catalog defaultButtonWithIdentifier:@"Typeface.10"];
	TSLaTeXPanelButton *copy = [sizes duplicateButton];
	NSUInteger smallAt = [ShapeIDs(sizes) indexOfObject:SizeShape(@"small")];
	Check(TSLaTeXPanelIsUserIdentifier(copy.identifier) && smallAt != NSNotFound && smallAt > 0 && TSLaTeXPanelIdentifiersMatch(copy.chosenShapeIdentifier, copy.shapes[smallAt].identifier)
		  && [copy.displayedShape.command isEqual:sizes.displayedShape.command], @"duplicate: the copy chooses small, the shape the button shows");
	Check([[sizes buttonWithCommand:@"\\mysmall " ofShape:SizeShape(@"small")].displayedShape.command isEqual:@"\\mysmall "],
		  @"Default: a command changed keeps its default shape: the new command inserted");
	TSLaTeXPanelButton *draft = [[[plain defaultButtonWithIdentifier:@"Typeface.10"] buttonWithCommand:@"" ofShape:SizeShape(@"small")] buttonWithChosenShapeIdentifier:SizeShape(@"small")];
	copy = [draft duplicateButton];
	Check([copy.shapes[smallAt].command isEqual:@""] && TSLaTeXPanelIdentifiersMatch(copy.chosenShapeIdentifier, copy.shapes[smallAt].identifier)
		  && [copy.displayedShape.identifier isEqual:copy.shapes[0].identifier], [NSString stringWithFormat:@"duplicate: no Default: a Chosen of a draft copied as it is %@", copy]);

	// The former numbers (LaTeXPanelShapes) against the implicit shape: Symbols.42 with varnothing its default.
	TSLaTeXPanelCatalog *nothing = CatalogWithDefaults(YES, ^(NSMutableDictionary *plist) {
		for (NSMutableDictionary *group in plist[@"Groups"])
			for (NSMutableDictionary *entry in group[@"Buttons"])
				if ([entry[@"ID"] isEqual:@"Symbols.42"])
					entry[@"Default"] = @"Symbols.42/varnothing";
	});
	for (NSNumber *number in @[@0, @1]) {
		TSMemoryDefaults *former = [TSMemoryDefaults new];
		former.values[TSLaTeXPanelLegacyShapesKey] = @{@"emptyset": number};
		store = StoreOfCatalog(nothing, former, NULL);
		[store migrateIfNeeded];
		id kept = former.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Symbols.42"];
		Check([number integerValue] == 0 ? [kept isEqual:@{@"Chosen": @"Symbols.42/emptyset"}] && [[store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier isEqual:@"Symbols.42/emptyset"]
			  : kept == nil && [[store buttonWithIdentifier:@"Symbols.42"].displayedShape.identifier isEqual:@"Symbols.42/varnothing"],
			  [NSString stringWithFormat:@"Default: emptyset = %@: %@", number, kept]);
	}

}

// Migration (§4.4): a value with Placed alone is skipped; pairs as TeXShop came with them are references only.
static void CheckPlacedMigration(void)
{
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": @{@"Greek.30": UserButton(P, @"u:00000000-0000-0000-0002-000000000001", @"x")}});
	defaults.values[TSLaTeXPanelLegacyShapesKey] = @{@"emptyset": @1};
	NSString *home;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	PutLegacy(home, Bundled);
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultSkipped && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"ImportedCompletion"] isEqual:@{@"Result": @"skipped"}] && defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] != nil,
		  [NSString stringWithFormat:@"migration: Placed alone: skipped, nothing taken %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	// The first pair renamed: a button of the user's with its own title and the file's command, in the first empty place
	// of the Document page; the others are the page's buttons already.
	NSMutableArray *pairs = [Bundled[@"Customized"] mutableCopy];
	pairs[0] = @"節";
	TSLaTeXPanelMigrationResult result;
	NSDictionary *value = Migrated(@{@"Customized": pairs}, nil, &result, &store);
	TSLaTeXPanelButton *renamed = [store placedButtonOfTag:18 inGroup:@"Customized"];
	Check(result == TSLaTeXPanelMigrationResultImported && [value[@"Placed"] count] == 1 && [NameOf(renamed) isEqual:@"節"] && [renamed.displayedShape.command isEqual:pairs[1]]
		  && value[@"Custom"] == nil && value[@"Buttons"] == nil && ![store isButtonContentChanged:@"Customized.2"]
		  && [[store buttonWithIdentifier:@"Customized.15"].displayedShape.command isEqual:@"\\maketitle "],
		  [NSString stringWithFormat:@"migration: the first pair renamed 節: a button of the user's in Customized.18; the page as it is %@", value]);
	// The first two pairs swapped: each judged at its own place, so both are changed and keep the titles they have.
	pairs = [Bundled[@"Customized"] mutableCopy];
	[pairs exchangeObjectAtIndex:0 withObjectAtIndex:2];
	[pairs exchangeObjectAtIndex:1 withObjectAtIndex:3];
	value = Migrated(@{@"Customized": pairs}, nil, &result, &store);
	Check([value[@"Placed"] count] == 2 && [NameOf([store placedButtonOfTag:18 inGroup:@"Customized"]) isEqual:pairs[0]]
		  && [NameOf([store placedButtonOfTag:19 inGroup:@"Customized"]) isEqual:pairs[2]],
		  [NSString stringWithFormat:@"migration: two pairs swapped: buttons of the user's with their titles %@", value]);
	value = Migrated(@{@"Customized": Bundled[@"Customized"]}, @{@"cdots": @0, @"emptyset": @1}, &result, &store);
	Check(result == TSLaTeXPanelMigrationResultImported && value[@"Placed"] == nil && [value[@"Buttons"] isEqual:@{@"Symbols.42": @{@"Chosen": @"Symbols.42/varnothing"}}],
		  [NSString stringWithFormat:@"migration: the twelve as they came: nothing placed; cdots = 0 keeps nothing, emptyset = 1 varnothing %@", value]);
}

// Audit 1-6: a container of buttons that is not a dictionary goes at launch, the stored value kept in the backups, so
// the buttons can be changed again; a value of a newer version stays as it is.
static void CheckBrokenContainers(void)
{
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @42, @"Placed": @"x", @"ImportedCompletion": @{@"Result": @"skipped"}});
	NSString *home = nil;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	Check(![store canChangeButton:@"Symbols.42"] && ![store canAddButtonAtTag:18 inGroup:@"Customized"], @"containers: broken, nothing can be changed");
	[store migrateIfNeeded];
	NSDictionary *value = defaults.values[TSLaTeXPanelButtonsKey];
	Check(value[@"Buttons"] == nil && value[@"Placed"] == nil && Backups(home).count == 1 && [store canChangeButton:@"Symbols.42"] && [store canAddButtonAtTag:18 inGroup:@"Customized"],
		  [NSString stringWithFormat:@"containers: at launch the broken ones go, the value in the backups, the buttons can be changed (%@)", value]);
	defaults = [TSMemoryDefaults new];
	NSDictionary *newer = @{@"Version": @2, @"Buttons": @42};
	defaults.values[TSLaTeXPanelButtonsKey] = newer;
	store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	Check([defaults.values[TSLaTeXPanelButtonsKey] isEqual:newer] && Backups(home).count == 0, @"containers: a value of a newer version stays");
}

// Audit 1-3: an identifier of the user's in two places of Placed, the shown one empty and the other with something in
// it: deleting is not taken for losing nothing; at launch the other gets identifiers of its own (the original in the
// backups), and deleting the empty one leaves it.
static void CheckRepeatedPlacedItems(void)
{
	NSString *b = @"u:00000000-0000-0000-0006-000000000001", *s1 = @"u:00000000-0000-0000-0006-000000000002", *s2 = @"u:00000000-0000-0000-0006-000000000003";
	NSDictionary *placed = @{@"Customized.18": @{@"ID": b, @"Shapes": @[@{@"ID": s1, @"Command": @""}]},
							 @"Customized.19": @{@"ID": b, @"Shapes": @[@{@"ID": s2, @"Command": @"valuable"}]}};
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": placed, @"ImportedCompletion": @{@"Result": @"skipped"}});
	NSString *home = nil;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	Check(![store isBlankToDelete:b] && [store placedButtonOfTag:19 inGroup:@"Customized"] == nil,
		  @"repeats: an empty button whose identifier has something written in another place is not empty to delete");
	[store migrateIfNeeded];
	TSLaTeXPanelButton *shown = [store placedButtonOfTag:18 inGroup:@"Customized"], *other = [store placedButtonOfTag:19 inGroup:@"Customized"];
	Check([shown.identifier isEqual:b] && TSLaTeXPanelIsUserIdentifier(other.identifier) && !TSLaTeXPanelIdentifiersMatch(other.identifier, b)
		  && [other.displayedShape.command isEqual:@"valuable"] && Backups(home).count == 1 && [store isBlankToDelete:b],
		  [NSString stringWithFormat:@"repeats: at launch the other gets an identifier of its own, the original in the backups (%@)", defaults.values[TSLaTeXPanelButtonsKey]]);
	[store deleteButton:b];
	Check([store placedButtonOfTag:18 inGroup:@"Customized"] == nil && [[store placedButtonOfTag:19 inGroup:@"Customized"].displayedShape.command isEqual:@"valuable"],
		  @"repeats: deleting the empty one leaves the other");
	// The same item twice: the first stays, the other goes at launch (the original in the backups), so that no place is
	// taken by a button not shown. The button moves to an empty place, one is added where the other was, and after an
	// edit and another launch nothing comes back (audit 2-2).
	defaults = [TSMemoryDefaults new];
	NSDictionary *same = @{@"ID": b, @"Shapes": @[@{@"ID": s2, @"Command": @"x"}]};
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": @{@"Customized.18": same, @"Customized.19": same}, @"ImportedCompletion": @{@"Result": @"skipped"}});
	store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] isEqual:(@{@"Customized.18": same})] && Backups(home).count == 1
		  && ![store isPlaceOccupied:19 inGroup:@"Customized"] && [store canAddButtonAtTag:19 inGroup:@"Customized"] && [store canMoveButton:b toTag:20],
		  [NSString stringWithFormat:@"repeats: the same item twice is one at launch, the original in the backups, the other place free (%@)", defaults.values[TSLaTeXPanelButtonsKey]]);
	Check([store moveButton:b toTag:20] != nil && [[store placedButtonOfTag:20 inGroup:@"Customized"].identifier isEqual:b]
		  && [store placedButtonOfTag:18 inGroup:@"Customized"] == nil, @"repeats: the button left moves to an empty place");
	TSLaTeXPanelButton *added = nil;
	Check([store addButtonAtTag:19 inGroup:@"Customized" button:&added] != nil && added != nil, @"repeats: a button is added where the other was");
	Check([store modifyButton:b using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
			  return [[TSLaTeXPanelButton alloc] initWithIdentifier:current.identifier group:current.group
															 shapes:@[[current.shapes.firstObject shapeWithTitle:@"New"]] chosenShapeIdentifier:nil];
		  }] != nil, @"repeats: the button left is edited");
	NSString *again = nil;
	TSLaTeXPanelStore *relaunched = MakeStore(defaults, &again);
	[relaunched migrateIfNeeded];
	NSDictionary *placedNow = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	Check([[NSSet setWithArray:placedNow.allKeys] isEqual:([NSSet setWithArray:@[@"Customized.19", @"Customized.20"]])]
		  && [[relaunched placedButtonOfTag:20 inGroup:@"Customized"].displayedShape.title isEqual:@"New"]
		  && [[relaunched placedButtonOfTag:19 inGroup:@"Customized"].identifier isEqual:added.identifier]
		  && [relaunched placedButtonOfTag:18 inGroup:@"Customized"] == nil && Backups(again).count == 0,
		  [NSString stringWithFormat:@"repeats: after moving, adding, editing and another launch, nothing old comes back (%@)", placedNow]);
}

// Audit 1-1, 1-2: the name earlier versions gave a whole button of the user's is the title of its shapes. A button kept
// with a name shows it, and what the user gives its shape later (a title, an icon) shows instead; the name is not
// written again. A button of the Document page only renamed in the former Custom keeps its name and its command.
static void CheckFormerButtonNames(void)
{
	NSString *b = @"u:00000000-0000-0000-0005-000000000001", *s = @"u:00000000-0000-0000-0005-000000000002";
	TSMemoryDefaults *defaults = nil;
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Placed": @{@"Customized.18": @{@"ID": b, @"Title": @"OLDNAME", @"Shapes": @[@{@"ID": s, @"Command": @"\\old"}]}}}), &defaults);
	TSLaTeXPanelButton *button = [store placedButtonOfTag:18 inGroup:@"Customized"];
	Check([NameOf(button) isEqual:@"OLDNAME"] && [[Catalog faceOfButton:button language:nil].title isEqual:@"OLDNAME"] && [[Catalog nameOfButton:button language:nil] isEqual:@"OLDNAME"],
		  [NSString stringWithFormat:@"former names: a button kept with a name shows it (%@)", button]);
	[store modifyButton:b using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
		TSLaTeXPanelShape *shape = [[current.shapes[0] shapeWithTitle:@"NEWNAME"] shapeWithIconName:@"sf:star" prefersTitle:NO];
		return [current buttonWithShapes:@[shape]];
	}];
	TSLaTeXPanelStore *again = StoreWith(defaults.values[TSLaTeXPanelButtonsKey], NULL);
	button = [again placedButtonOfTag:18 inGroup:@"Customized"];
	TSLaTeXPanelFace *face = [Catalog faceOfButton:button language:nil];
	NSDictionary *entry = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Customized.18"];
	Check([face.pictureName isEqual:@"sf:star"] && [face.accessibilityLabel isEqual:@"NEWNAME"] && [[Catalog nameOfButton:button language:nil] isEqual:@"NEWNAME"]
		  && entry[@"Title"] == nil && [entry[@"Shapes"][0][@"Title"] isEqual:@"NEWNAME"],
		  [NSString stringWithFormat:@"former names: the title and icon given later show, the name is not written again (%@, %@)", face, entry]);

	// A shape given an icon in a later version, under a name kept: the icon shows.
	store = StoreWith(V(@{@"Placed": @{@"Customized.18": @{@"ID": b, @"Title": @"OLDNAME", @"Shapes": @[@{@"ID": s, @"Command": @"\\old", @"Picture": @"sf:star"}]}}}), NULL);
	face = [Catalog faceOfButton:[store placedButtonOfTag:18 inGroup:@"Customized"] language:nil];
	Check([face.pictureName isEqual:@"sf:star"] && [face.accessibilityLabel isEqual:@"OLDNAME"], [NSString stringWithFormat:@"former names: an icon given to the shape shows, the name is what it is called (%@)", face]);

	// Only renamed in the former Custom: the command it had, under the name.
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": @[@{@"ID": @"Customized.0", @"Title": @"唯一の旧名"}], @"Placed": @{}});
	NSString *home = nil;
	store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	button = [store placedButtonOfTag:18 inGroup:@"Customized"];
	Check(TSLaTeXPanelIsUserIdentifier(button.identifier) && [NameOf(button) isEqual:@"唯一の旧名"] && [button.displayedShape.command isEqual:Bundled[@"Customized"][1]]
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil && Backups(home).count == 1,
		  [NSString stringWithFormat:@"former names: only renamed in the former Custom keeps its name and command, the original in the backups (%@, %@)", button, defaults.values[TSLaTeXPanelButtonsKey]]);
	// Renamed back to the name it came with: nothing.
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": @[@{@"ID": @"Customized.0", @"Title": Bundled[@"Customized"][0]}], @"Placed": @{}});
	store = MakeStore(defaults, NULL);
	[store migrateIfNeeded];
	Check([store placedButtonOfTag:18 inGroup:@"Customized"] == nil, @"former names: the name it came with is nothing to keep");
}

// The custom buttons of the former layout of the Document page (Custom) go to empty places at launch: the user's as they
// are, keeping their places where those are empty places now (18-29), else the first empty places of the Document page,
// then of the other pages; one TeXShop came with only with what the user put in it, under a new identifier; nothing is
// lost, and what finds no place stays in Custom for a later launch.
static void CheckFormerCustomList(void)
{
	NSString *s1 = @"u:00000000-0000-0000-0003-000000000001", *s2 = @"u:00000000-0000-0000-0003-000000000002";
	// Shown in the former layout: P at 0, the eleven at 1-11, Customized.0 changed at 12, five more at 13-17, Q at 18.
	NSMutableArray *list = [NSMutableArray arrayWithObject:UserButton(P, s1, @"\\first")];
	for (int i = 1; i < 12; i++) [list addObject:@{@"ID": [NSString stringWithFormat:@"Customized.%d", i]}];
	[list addObject:@{@"ID": @"Customized.0", @"Title": @"Mine", @"Shapes": @[@{@"ID": @"Customized.0/section", @"Command": @"\\mysection"}], @"Chosen": @"Customized.0/section"}];
	for (int i = 0; i < 5; i++) [list addObject:UserButton(User(500 + i), User(600 + i), @"\\more")];
	[list addObject:UserButton(Q, s2, @"\\eighteenth")];
	[list addObject:@{@"ID": @"Future.1", @"Data": @1}];
	[list addObject:UserButton(P, s2, @"\\repeat")];
	[list addObject:UserButton(Q, s2, @"\\eighteenth")];
	[list addObject:@{@"ID": @"Customized.3", @"Title": @"repeat"}];
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": list, @"Placed": @{@"Customized.20": @{@"ID": @"x"}}});
	NSString *home = nil;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	NSDictionary *before = defaults.values[TSLaTeXPanelButtonsKey];
	[store migrateIfNeeded];
	NSDictionary *value = defaults.values[TSLaTeXPanelButtonsKey];
	TSLaTeXPanelButton *eighteenth = [store placedButtonOfTag:18 inGroup:@"Customized"], *first = [store placedButtonOfTag:19 inGroup:@"Customized"];
	TSLaTeXPanelButton *mine = [store placedButtonOfTag:21 inGroup:@"Customized"];
	Check([eighteenth.identifier isEqual:Q] && [first.identifier isEqual:P] && [first.displayedShape.command isEqual:@"\\first"]
		  && TSLaTeXPanelIsUserIdentifier(mine.identifier) && [NameOf(mine) isEqual:@"Mine"] && [mine.displayedShape.command isEqual:@"\\mysection"]
		  && TSLaTeXPanelIdentifiersMatch(mine.chosenShapeIdentifier, mine.displayedShape.identifier) && [value[@"Placed"][@"Customized.20"] isEqual:@{@"ID": @"x"}]
		  && [[store placedButtonOfTag:26 inGroup:@"Customized"].identifier isEqual:User(504)] && [value[@"Placed"] count] == 11
		  && [value[@"Custom"] isEqual:@[@{@"ID": @"Future.1", @"Data": @1}]] && [value[@"ImportedCompletion"] isEqual:@{@"Result": @"skipped"}],
		  [NSString stringWithFormat:@"former Custom: Q keeps its place 18, the others go to the first empty places in their order; the ones as they came go; the unknown one stays %@", value]);
	// A repeat with something else in it is kept under a new identifier, after the others (audit 1-2); the original is in
	// the backups.
	TSLaTeXPanelButton *repeatP = [store placedButtonOfTag:27 inGroup:@"Customized"], *renamed = [store placedButtonOfTag:28 inGroup:@"Customized"];
	NSArray<NSString *> *kept = Backups(home);
	NSDictionary *original = kept.count == 1 ? [NSDictionary dictionaryWithContentsOfFile:[[home stringByAppendingPathComponent:@"Backups"] stringByAppendingPathComponent:kept[0]]] : nil;
	Check(TSLaTeXPanelIsUserIdentifier(repeatP.identifier) && !TSLaTeXPanelIdentifiersMatch(repeatP.identifier, P) && [repeatP.displayedShape.command isEqual:@"\\repeat"]
		  && TSLaTeXPanelIsUserIdentifier(renamed.identifier) && [NameOf(renamed) isEqual:@"repeat"] && [renamed.displayedShape.command isEqual:Bundled[@"Customized"][7]]
		  && TSLaTeXPanelPropertyListsEqual(original, before),
		  [NSString stringWithFormat:@"former Custom: the repeats with something else go to places of their own, the original to the backups (%@, %@, %@)", repeatP, renamed, kept]);
	// No empty place left: what finds none stays in Custom, and nothing is lost.
	NSMutableDictionary *full = [NSMutableDictionary dictionary];
	for (NSString *group in Catalog.groups)
		[[Catalog emptyTagsOfGroup:group] enumerateIndexesUsingBlock:^(NSUInteger tag, BOOL *stop) {
			full[[NSString stringWithFormat:@"%@.%lu", group, (unsigned long)tag]] = @{@"ID": @"x"};
		}];
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": @[UserButton(P, s1, @"\\p")], @"Placed": full});
	store = MakeStore(defaults, NULL);
	[store migrateIfNeeded];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] isEqual:@[UserButton(P, s1, @"\\p")]] && [defaults.values[TSLaTeXPanelButtonsKey][@"Placed"] isEqual:full],
		  @"former Custom: with no empty place left, it stays in Custom");
	// Placed not a dictionary: it goes first (kept in the backups), and Custom goes to the empty places (audit 1-6).
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": @[UserButton(P, s1, @"\\p")], @"Placed": @42});
	NSString *brokenHome = nil;
	store = MakeStore(defaults, &brokenHome);
	[store migrateIfNeeded];
	Check(defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil && [[store placedButtonOfTag:18 inGroup:@"Customized"].identifier isEqual:P] && Backups(brokenHome).count == 1,
		  [NSString stringWithFormat:@"former Custom: Placed = 42 goes, Custom placed (%@)", defaults.values[TSLaTeXPanelButtonsKey]]);
}

// Audit 2-1: an element of the former Custom is read over the button of the former Document page with its very
// identifier: the shape chosen and what was changed come back; an identifier that page had not is kept as it is.
static void CheckFormerCustomByItsCatalog(void)
{
	NSArray *list = @[@{@"ID": @"Customized.2", @"Title": @"My selected heading", @"Chosen": @"Customized.2/paragraph"},
					  @{@"ID": @"Customized.abc", @"Title": @"x"},
					  @{@"ID": @"Customized.17", @"Title": @"twelve"},
					  @{@"ID": @"Customized.1"},
					  @{@"ID": @"Customized.5", @"Chosen": @"Customized.5/paragraph*"},
					  @{@"ID": @"Customized.0", @"Shapes": @[@{@"ID": @"Customized.0/chapter", @"Command": @"\\mychapter"}]},
					  @{@"ID": @"Customized.3", @"Title": @"Section*", @"Removed": @[@"Customized.3/part*"]}];
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": list, @"Placed": @{}});
	NSString *home = nil;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	NSDictionary *value = defaults.values[TSLaTeXPanelButtonsKey];
	TSLaTeXPanelButton *heading = [store placedButtonOfTag:18 inGroup:@"Customized"], *starred = [store placedButtonOfTag:19 inGroup:@"Customized"];
	TSLaTeXPanelButton *chapter = [store placedButtonOfTag:20 inGroup:@"Customized"], *removed = [store placedButtonOfTag:21 inGroup:@"Customized"];
	Check([heading.displayedShape.command isEqual:@"\\paragraph{#SEL##INS#}"] && [heading.displayedShape.title isEqual:@"My selected heading"]
		  && [[heading.shapes valueForKey:@"command"] isEqual:(@[@"\\subsubsection{#SEL##INS#}", @"\\paragraph{#SEL##INS#}", @"\\subparagraph{#SEL##INS#}"])]
		  && TSLaTeXPanelIsUserIdentifier(heading.identifier),
		  [NSString stringWithFormat:@"former Custom by its catalog: the name kept over the shape chosen then, \\paragraph, its other shapes too (%@)", heading.shapes]);
	Check([starred.displayedShape.command isEqual:@"\\paragraph*{#SEL##INS#}"] && starred.displayedShape.title == nil,
		  [NSString stringWithFormat:@"former Custom by its catalog: another shape chosen only is a button of its own showing it (%@)", starred.displayedShape]);
	Check([chapter.displayedShape.command isEqual:@"\\section{#SEL##INS#}"] && [[chapter.shapes valueForKey:@"command"] containsObject:@"\\mychapter"],
		  [NSString stringWithFormat:@"former Custom by its catalog: a command changed comes with the shape shown then (%@)", chapter.shapes]);
	Check([[removed.shapes valueForKey:@"command"] isEqual:(@[@"\\chapter*{#SEL##INS#}", @"\\section*{#SEL##INS#}"])] && removed.displayedShape.title == nil,
		  [NSString stringWithFormat:@"former Custom by its catalog: a shape removed stays removed; the title it came with is no name (%@)", removed.shapes]);
	Check([value[@"Placed"] count] == 4 && [value[@"Custom"] isEqual:(@[@{@"ID": @"Customized.abc", @"Title": @"x"}, @{@"ID": @"Customized.17", @"Title": @"twelve"}])]
		  && Backups(home).count == 1,
		  [NSString stringWithFormat:@"former Custom by its catalog: identifiers that page had not are kept as they are, nothing made of them; the one as it came goes (%@)", value]);
	for (NSInteger tag = 18; tag < 30; tag++)
		Check(![[store placedButtonOfTag:tag inGroup:@"Customized"].displayedShape.command isEqual:@"\\section{#SEL##INS#}"] || tag == 20,
			  @"former Custom by its catalog: no \\section made of an identifier not known");
}

// Audit 3-1: a button of the former Document page emptied, with a name or not, comes as a button of drafts, none of its
// shapes chosen, which the settings can write in again.
static void CheckFormerCustomEmptied(void)
{
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": @[@{@"ID": @"Customized.6", @"Title": @"My draft", @"Shapes": @[@{@"ID": @"Customized.6/href", @"Command": @""}]},
														@{@"ID": @"Customized.7", @"Shapes": @[@{@"ID": @"Customized.7/footnote", @"Command": @""}]}],
												  @"Placed": @{}});
	TSLaTeXPanelStore *store = MakeStore(defaults, NULL);
	[store migrateIfNeeded];
	TSLaTeXPanelButton *named = [store placedButtonOfTag:18 inGroup:@"Customized"], *bare = [store placedButtonOfTag:19 inGroup:@"Customized"];
	Check(named != nil && named.usableShapes.count == 0 && named.chosenShapeIdentifier == nil && named.shapes.count == 1
		  && [named.shapes.firstObject.title isEqual:@"My draft"] && [store canChangeButton:named.identifier]
		  && bare != nil && bare.usableShapes.count == 0 && bare.chosenShapeIdentifier == nil && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil,
		  [NSString stringWithFormat:@"former Custom emptied: buttons of drafts, none chosen, the name kept, to be edited (%@)", defaults.values[TSLaTeXPanelButtonsKey]]);
}

// Audit 3-2: the repeats in Placed are made one before the former custom buttons are placed, so that a place they free
// takes one at the same launch; A, B, B of one identifier is A, B (every pair compared), kept in the backups once.
static void CheckRepeatsBeforeFormerCustom(void)
{
	NSString *b = @"u:00000000-0000-0000-0008-000000000001", *s = @"u:00000000-0000-0000-0008-000000000002";
	NSMutableDictionary *placed = [NSMutableDictionary dictionary];
	NSDictionary *same = UserButton(b, s, @"\\same");
	placed[@"Customized.18"] = same;
	placed[@"Customized.19"] = same;
	for (int tag = 20; tag < 30; tag++)
		placed[[NSString stringWithFormat:@"Customized.%d", tag]] = UserButton(User(700 + tag), User(800 + tag), @"\\x");
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": placed, @"Custom": @[UserButton(P, User(900), @"\\pending")]});
	NSString *home = nil;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	Check([[store placedButtonOfTag:19 inGroup:@"Customized"].identifier isEqual:P] && [[store placedButtonOfTag:18 inGroup:@"Customized"].identifier isEqual:b]
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil && Backups(home).count == 1,
		  [NSString stringWithFormat:@"repeats first: the place freed takes the former custom button at the same launch, one backup (%@)", defaults.values[TSLaTeXPanelButtonsKey][@"Placed"][@"Customized.19"]]);
	NSString *c = @"u:00000000-0000-0000-0008-000000000003";
	NSDictionary *one = UserButton(c, User(901), @"\\A"), *two = UserButton(c, User(902), @"\\B");
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": @{@"Customized.18": one, @"Customized.19": two, @"Customized.20": two}, @"ImportedCompletion": @{@"Result": @"skipped"}});
	store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	NSDictionary *now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	TSLaTeXPanelButton *second = [store placedButtonOfTag:19 inGroup:@"Customized"];
	Check(now.count == 2 && [now[@"Customized.18"] isEqual:one] && [second.displayedShape.command isEqual:@"\\B"] && !TSLaTeXPanelIdentifiersMatch(second.identifier, c)
		  && now[@"Customized.20"] == nil && Backups(home).count == 1,
		  [NSString stringWithFormat:@"repeats: A, B, B is A, B (%@)", now]);
	// A and B in Placed, the same B in the former Custom: compared by identifier and value before B gets an identifier of
	// its own, it is A, B, and the place after them stays empty (audit 4-1).
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": @{@"Customized.18": one, @"Customized.19": two}, @"Custom": @[two]});
	store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	Check(now.count == 2 && [now[@"Customized.18"] isEqual:one] && [[store placedButtonOfTag:19 inGroup:@"Customized"].displayedShape.command isEqual:@"\\B"]
		  && !TSLaTeXPanelIdentifiersMatch([store placedButtonOfTag:19 inGroup:@"Customized"].identifier, c) && now[@"Customized.20"] == nil
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil && Backups(home).count == 1,
		  [NSString stringWithFormat:@"repeats across Placed and the former Custom: A, B and B is A, B, 20 empty (%@)", now]);
	// The same with an extra key of B a Boolean in Placed and the number 1 in the former Custom: they are not the same
	// stored value, so both are kept, as three buttons (audit 5-1).
	NSMutableDictionary *boolB = [two mutableCopy], *numberB = [two mutableCopy];
	boolB[@"Extra"] = @YES;
	numberB[@"Extra"] = @1;
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": @{@"Customized.18": one, @"Customized.19": boolB}, @"Custom": @[numberB]});
	store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	Check(now.count == 3 && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil && Backups(home).count == 1,
		  [NSString stringWithFormat:@"repeats across Placed and the former Custom: a Boolean and a number are not the same value, three buttons (%@)", now]);
	// B kept unread at 12, a place of a button TeXShop comes with, does not stand for the B of the former Custom: that one
	// is placed at 19 under identifiers of its own, and 12 is kept as it is (audit 6-1).
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Placed": @{@"Customized.18": one, @"Customized.17": two}, @"Custom": @[two]});
	store = MakeStore(defaults, &home);
	[store migrateIfNeeded];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	TSLaTeXPanelButton *moved = [store placedButtonOfTag:19 inGroup:@"Customized"];
	Check(now.count == 3 && [now[@"Customized.17"] isEqual:two] && [now[@"Customized.18"] isEqual:one] && [moved.displayedShape.command isEqual:@"\\B"]
		  && !TSLaTeXPanelIdentifiersMatch(moved.identifier, c) && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil,
		  [NSString stringWithFormat:@"an item kept unread at a place not shown does not stand for a former custom button (%@)", now]);
	// B given identifiers of its own reads as it did: its Chosen naming its shape in the other case, a shape of no kind
	// the panel reads and a repeat of one shape in the other case stay what the panel leaves aside (audit 7-1).
	NSString *lower = @"u:abcdef00-0000-0000-0000-0000000000b1", *upper = @"u:ABCDEF00-0000-0000-0000-0000000000B1";
	NSDictionary *cased = @{@"ID": c, @"Chosen": upper, @"Shapes": @[Shape(@"Foreign.1", @"\\foreign"), Shape(User(910), @"\\fallback"),
															  Shape(lower, @"\\B"), Shape(upper, @"\\duplicate")]};
	for (NSNumber *withA in @[@NO, @YES]) {
		defaults = [TSMemoryDefaults new];
		defaults.values[TSLaTeXPanelButtonsKey] = V(withA.boolValue ? @{@"Placed": @{@"Customized.18": one}, @"Custom": @[cased]} : @{@"Custom": @[cased]});
		store = MakeStore(defaults, &home);
		[store migrateIfNeeded];
		TSLaTeXPanelButton *b = [store placedButtonOfTag:withA.boolValue ? 19 : 18 inGroup:@"Customized"];
		NSArray *commands = [b.shapes valueForKey:@"command"];
		Check([b.displayedShape.command isEqual:@"\\B"] && [commands isEqual:(@[@"\\fallback", @"\\B"])],
			  [NSString stringWithFormat:@"new identifiers: the chosen shape, the shapes listed as before (%@: %@, %@)", withA, b.displayedShape.command, commands]);
	}
	// Both in the former Custom: two buttons.
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": @[boolB, numberB], @"Placed": @{}});
	store = MakeStore(defaults, NULL);
	[store migrateIfNeeded];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	Check(now.count == 2, [NSString stringWithFormat:@"former Custom: a Boolean and a number are not the same value, two buttons (%@)", now]);
	// The same in the former Custom.
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Custom": @[one, two, two], @"Placed": @{}});
	store = MakeStore(defaults, NULL);
	[store migrateIfNeeded];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Placed"];
	Check(now.count == 2 && [now[@"Customized.18"] isEqual:one] && [[store placedButtonOfTag:19 inGroup:@"Customized"].displayedShape.command isEqual:@"\\B"],
		  [NSString stringWithFormat:@"former Custom: A, B, B is A, B (%@)", now]);
}

// Audit 3-3: the alert shown once at launch when the migration is held; made here, never shown.
static void CheckHeldMigrationAlert(void)
{
	NSURL *folder = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/TeXShop/Backups"] isDirectory:YES];
	NSAlert *alert = TSLaTeXPanelHeldMigrationAlert(folder);
	Check([alert.messageText isEqual:@"The LaTeX Panel’s buttons could not be carried over."]
		  && [alert.informativeText containsString:@"could not save a backup of the LaTeX Panel’s settings in “~/Library/TeXShop/Backups”"]
		  && [alert.informativeText containsString:@"have not been changed"] && [alert.informativeText containsString:@"write to that folder, then open TeXShop again"] && alert.buttons.count == 1 && alert.alertStyle == NSAlertStyleWarning
		  && !alert.window.visible,
		  [NSString stringWithFormat:@"held: the alert says what failed and where, that the settings are kept, and what to check before opening TeXShop again (%@ / %@)", alert.messageText, alert.informativeText]);
}

// Audit 2-3: when the stored value cannot be kept in the backups, nothing is changed and no record is written, so that
// all of it is done at the next launch; then it is kept once.
static void CheckMigrationHeldWithoutBackups(void)
{
	NSString *s1 = @"u:00000000-0000-0000-0007-000000000001";
	TSMemoryDefaults *defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @42, @"Placed": @{}, @"Custom": @[UserButton(P, s1, @"\\p")]});
	NSDictionary *before = [defaults.values[TSLaTeXPanelButtonsKey] copy];
	NSString *home = nil;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	NSString *blocked = [home stringByAppendingPathComponent:@"Backups"];
	[[NSData data] writeToFile:blocked atomically:NO];
	TSLaTeXPanelMigrationResult result = [store migrateIfNeeded];
	Check(result == TSLaTeXPanelMigrationResultHeld && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], before),
		  [NSString stringWithFormat:@"held: with no backups, nothing changed and no record written (%ld, %@)", (long)result, defaults.values[TSLaTeXPanelButtonsKey]]);
	[NSFileManager.defaultManager removeItemAtPath:blocked error:NULL];
	TSLaTeXPanelStore *next = MakeStore(defaults, &home);
	result = [next migrateIfNeeded];
	NSDictionary *value = defaults.values[TSLaTeXPanelButtonsKey];
	Check(result != TSLaTeXPanelMigrationResultHeld && value[@"Buttons"] == nil && value[@"Custom"] == nil
		  && [[next placedButtonOfTag:18 inGroup:@"Customized"].identifier isEqual:P] && Backups(home).count == 1
		  && [next canChangeButton:@"Math.0"],
		  [NSString stringWithFormat:@"held: at the next launch it is repaired and placed, the value kept once (%@, %@)", value, Backups(home)]);
	NSString *third = nil;
	[MakeStore(defaults, &third) migrateIfNeeded];
	Check(Backups(third).count == 0 && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], value), @"held: nothing more at a third launch");
}

#pragma mark The user's page

static NSData *JSON(id value) { return [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL]; }

static TSLaTeXPanelPage *_Nullable Page(NSData *data, NSError **error)
{
	return [[TSLaTeXPanelPage alloc] initWithJSONData:data group:@"User" rows:6 columns:6 error:error];
}

static NSDictionary *PageFile(NSArray *buttons)
{
	return @{@"format": @"TeXShop LaTeX Panel Page", @"version": @1, @"title": @"Mine", @"buttons": buttons};
}

// A page as a file: written and read back the same, the shape shown first; what is damaged or newer is refused whole.
static void CheckPageFiles(NSString *folder)
{
	NSError *error = nil;
	TSLaTeXPanelPage *plain = Page([NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"plain TeX.json"]], &error);
	Check(plain.buttons.count == 36 && [plain.title isEqual:@"plain TeX"] && [plain.buttons[@35].displayedShape.command isEqual:@"\\bye\n"], @"page: plain TeX has 36 buttons, \\bye the last");
	TSLaTeXPanelPage *again = Page(plain.JSONData, NULL);
	Check([again.JSONData isEqual:plain.JSONData] && ![again.buttons[@0].identifier isEqual:plain.buttons[@0].identifier] && TSLaTeXPanelIsUserIdentifier(again.buttons[@0].identifier),
		  @"page: exported and read back the same, with new identifiers");
	NSDictionary *a = @{@"content": @"a", @"title": @"A", @"description": @"first"}, *b = @{@"content": @"b", @"icon": @"alpha"};
	NSDictionary *one = @{@"row": @2, @"column": @3, @"shapes": @[a, b]};
	TSLaTeXPanelPage *page = Page(JSON(PageFile(@[one])), NULL);
	TSLaTeXPanelButton *button = page.buttons[@8];
	Check(page.buttons.count == 1 && button.shapes.count == 2 && [button.shapes[0].title isEqual:@"A"] && [button.shapes[0].usage isEqual:@"first"] && [button.shapes[1].iconName isEqual:@"alpha"],
		  @"page: row 2, column 3 is tag 8; the title, description and icon of its shapes");
	TSLaTeXPanelPage *chosen = [[TSLaTeXPanelPage alloc] initWithTitle:@"Mine" buttons:@{@8: [button buttonWithChosenShapeIdentifier:button.shapes[1].identifier]} columns:6];
	Check([Page(chosen.JSONData, NULL).buttons[@8].shapes[0].command isEqual:@"b"], @"page: the shape the button shows is exported first");
	TSLaTeXPanelPage *translated = [page pageByTranslating:^(NSString *text) { return [text uppercaseString]; }];
	Check([translated.buttons[@8].shapes[0].usage isEqual:@"FIRST"] && translated.buttons[@8].shapes[1].usage == nil && [translated.buttons[@8].shapes[0].title isEqual:@"A"],
		  @"page: only the descriptions are translated");
	NSMutableDictionary *lines = [PageFile(@[]) mutableCopy];
	lines[@"title"] = @" My  own\n page ";
	Check([Page(JSON(lines), NULL).title isEqual:@"My  own page"] && Page(JSON(lines), NULL).buttons.count == 0, @"page: the title on one line; a page of no buttons is a page");
	NSMutableDictionary *newer = [PageFile(@[one]) mutableCopy], *format = [PageFile(@[one]) mutableCopy], *title = [PageFile(@[one]) mutableCopy], *none = [PageFile(@[one]) mutableCopy];
	newer[@"version"] = @2;
	format[@"format"] = @"another";
	title[@"title"] = @3;
	[none removeObjectForKey:@"buttons"];
	NSString *(^raw)(NSString *, NSString *) = ^(NSString *version, NSString *row) {
		return [NSString stringWithFormat:@"{\"format\":\"TeXShop LaTeX Panel Page\",\"version\":%@,\"title\":\"x\",\"buttons\":[{\"row\":%@,\"column\":1,\"shapes\":[{\"content\":\"x\"}]}]}", version, row];
	};
	__block NSInteger code = 0;
	TSLaTeXPanelPage *(^read)(NSString *, NSString *) = ^(NSString *version, NSString *row) {
		NSError *why = nil;
		TSLaTeXPanelPage *made = Page([raw(version, row) dataUsingEncoding:NSUTF8StringEncoding], &why);
		code = why.code;
		return made;
	};
	Check(read(@"1", @"1") != nil && read(@"1.0", @"2") != nil, @"page: (whole numbers)");
	for (NSString *large in @[@"18446744073709551617", @"9223372036854775808", @"1e300", @"4294967297"]) {
		Check(read(large, @"1") == nil && code == TSLaTeXPanelPageErrorNewer, [@"page: a very large version is a newer one: " stringByAppendingString:large]);
		Check(read(@"1", large) == nil && code == TSLaTeXPanelPageErrorBroken, [@"page: a very large row is refused: " stringByAppendingString:large]);
	}
	Check(read(@"1", @"1.5") == nil && read(@"-1", @"1") == nil, @"page: a fraction and a negative version are refused");
	for (NSString *key in @[@"content", @"title", @"description", @"icon"]) {
		NSMutableDictionary *withNull = [@{@"content": @"x"} mutableCopy];
		withNull[key] = @"a\0b";
		error = nil;
		Check(Page(JSON(PageFile(@[@{@"row": @1, @"column": @1, @"shapes": @[withNull]}])), &error) == nil && error.code == TSLaTeXPanelPageErrorBroken, [@"page: a null character is refused: " stringByAppendingString:key]);
	}
	// An icon kept by a shape that shows its title goes with it.
	TSLaTeXPanelPage *starred = Page(JSON(PageFile(@[@{@"row": @1, @"column": @1, @"shapes": @[@{@"content": @"abc", @"title": @"T", @"icon": @"sf:star", @"display": @"title"}, b]}])), NULL);
	starred = Page(starred.JSONData, NULL);
	TSLaTeXPanelShape *kept = starred.buttons[@0].shapes[0], *shownIcon = starred.buttons[@0].shapes[1];
	Check([kept.iconName isEqual:@"sf:star"] && kept.prefersTitle && [kept.title isEqual:@"T"] && !shownIcon.prefersTitle, @"page: the icon a shape keeps and which of the two it shows");
	Check(Page(JSON(newer), &error) == nil && [error.domain isEqual:TSLaTeXPanelPageErrorDomain] && error.code == TSLaTeXPanelPageErrorNewer, @"page: a newer version is told apart");
	NSArray<NSData *> *broken = @[[@"{" dataUsingEncoding:NSUTF8StringEncoding], [NSData data], JSON(@[]), JSON(format), JSON(title), JSON(none),
		JSON(PageFile(@[one, one])), JSON(PageFile(@[@3])),
		JSON(PageFile(@[@{@"row": @7, @"column": @1, @"shapes": @[a]}])), JSON(PageFile(@[@{@"row": @1, @"column": @0, @"shapes": @[a]}])),
		JSON(PageFile(@[@{@"row": @1.5, @"column": @1, @"shapes": @[a]}])), JSON(PageFile(@[@{@"row": @YES, @"column": @1, @"shapes": @[a]}])),
		JSON(PageFile(@[@{@"row": @1, @"column": @1, @"shapes": @[]}])), JSON(PageFile(@[@{@"row": @1, @"column": @1, @"shapes": @[@{@"content": @""}]}])),
		JSON(PageFile(@[one, @{@"row": @1, @"column": @1, @"shapes": @[a, @{@"content": @"x", @"title": @1}]}]))];
	[broken enumerateObjectsUsingBlock:^(NSData *data, NSUInteger index, BOOL *stop) {
		NSError *why = nil;
		Check(Page(data, &why) == nil && why.code == TSLaTeXPanelPageErrorBroken, [NSString stringWithFormat:@"page: damaged file %lu is refused", (unsigned long)index]);
	}];
}

// The user's page replaced, renamed and emptied in one write each, and put back by undo and redo, while everything else
// stored stays as it is.
static void CheckUserPage(void)
{
	NSString *s1 = @"u:00000000-0000-0000-0002-000000000001", *s2 = @"u:00000000-0000-0000-0002-000000000002";
	NSDictionary *value = V(@{@"Placed": @{@"Greek.30": UserButton(P, s1, @"\\digamma"), @"User.3": @{@"ID": Q, @"Shapes": @[Shape(s2, @"mine")], @"Later": @7}, @"User.99": @"later"},
							  @"PageTitles": @{@"User": @"Mine", @"Later": @"kept"}, @"Later": @[@1],
							  @"ImportedCompletion": @{@"Result": @"skipped"}});
	__block TSMemoryDefaults *defaults;
	TSLaTeXPanelStore *(^storeWith)(id) = ^TSLaTeXPanelStore *(id stored) {
		TSMemoryDefaults *made;
		TSLaTeXPanelStore *store = StoreWith(stored, &made);
		defaults = made;
		return store;
	};
	TSLaTeXPanelStore *store = storeWith(value);
	NSString *catalogTitle = [Catalog titleOfGroup:@"User" language:Catalog.currentLanguage];
	Check([[store titleOfGroup:@"User" language:nil] isEqual:@"Mine"] && [[store titleOfGroup:@"Greek" language:@"ja"] isEqual:[Catalog titleOfGroup:@"Greek" language:@"ja"]]
		  && store.userPage.buttons.count == 1 && [store.userPage.title isEqual:@"Mine"], @"user page: its title and its buttons; the titles of the other pages");
	TSLaTeXPanelPage *page = Page(JSON(PageFile(@[@{@"row": @1, @"column": @1, @"shapes": @[@{@"content": @"x"}]}, @{@"row": @6, @"column": @6, @"shapes": @[@{@"content": @"y"}]}])), NULL);
	page = [[TSLaTeXPanelPage alloc] initWithTitle:@"New" buttons:page.buttons columns:6];
	NSDictionary *previous = nil, *next = nil;
	Check([store replaceUserPage:page expecting:store.userPageContents previous:&previous] != nil, @"user page: replaced");
	NSDictionary *(^now)(void) = ^NSDictionary *{ return defaults.values[TSLaTeXPanelButtonsKey]; };
	Check([[NSSet setWithArray:[now()[@"Placed"] allKeys]] isEqual:([NSSet setWithArray:@[@"Greek.30", @"User.0", @"User.35", @"User.99"]])] && TSLaTeXPanelPropertyListsEqual(now()[@"Placed"][@"Greek.30"], value[@"Placed"][@"Greek.30"])
		  && [now()[@"PageTitles"] isEqual:(@{@"User": @"New", @"Later": @"kept"})] && [now()[@"Later"] isEqual:@[@1]] && [now()[@"Version"] isEqual:@1],
		  @"user page: the new page in place of the old one, the rest as it was");
	Check([store restoreUserPage:previous previous:&next] != nil && TSLaTeXPanelPropertyListsEqual(now(), value), @"user page: undo puts back all that was there, what is not read too");
	Check([store restoreUserPage:next previous:&previous] != nil && [store.userPage.title isEqual:@"New"] && store.userPage.buttons.count == 2, @"user page: redo");
	[store restoreUserPage:previous previous:NULL];
	Check([store replaceUserPage:nil expecting:store.userPageContents previous:&previous] != nil && store.userPage.buttons.count == 0 && [[store titleOfGroup:@"User" language:nil] isEqual:catalogTitle] && [now()[@"Placed"] count] == 2,
		  @"user page: emptied, with its first title");
	[store restoreUserPage:previous previous:NULL];
	Check(TSLaTeXPanelPropertyListsEqual(now(), value), @"user page: emptying undone, with its title");
	[store renameUserPage:@"Other"];
	Check([store.userPage.title isEqual:@"Other"] && store.userPage.buttons.count == 1, @"user page: renamed");
	[store renameUserPage:@"Mine"];
	Check(TSLaTeXPanelPropertyListsEqual(now(), value), @"user page: renaming changes the title alone");
	// Written over only while it is what was asked about; put back with what was done since kept for redoing.
	NSDictionary *asked = store.userPageContents;
	[store addButtonAtTag:7 inGroup:@"User" button:NULL];
	NSDictionary *edited = now();
	Check([store replaceUserPage:page expecting:asked previous:&previous] == nil && previous == nil && TSLaTeXPanelPropertyListsEqual(now(), edited), @"user page: not written over when it has changed");
	[store restoreUserPage:asked previous:&next];
	[store restoreUserPage:next previous:NULL];
	Check(TSLaTeXPanelPropertyListsEqual(now()[@"Placed"], edited[@"Placed"]), @"user page: what was done since comes back with redoing");
	store = storeWith(V(@{@"Placed": @{@"User.0": @{@"ID": @"bad", @"Shapes": @[@{@"Command": @"keep"}]}}}));
	Check(store.userPageOccupied && [store placedButtonsOfGroup:@"User"].count == 0, @"user page: an item that is not shown occupies the page");
	// Nothing is written when nothing changes, and undoing leaves no empty container.
	store = storeWith(V(@{}));
	Check([store renameUserPage:@""] == nil && [store replaceUserPage:nil expecting:store.userPageContents previous:NULL] == nil, @"user page: nothing to write for an empty page");
	[store replaceUserPage:page expecting:store.userPageContents previous:&previous];
	Check([store restoreUserPage:previous previous:NULL] != nil && now()[@"Placed"] == nil && now()[@"PageTitles"] == nil, @"user page: undone, nothing is left of the page");
	Check([store.userPage.title isEqual:@""], @"user page: exported without a title of its own");
	// A title given in another language is the page's, though it is the catalog's in this one.
	store = storeWith(V(@{@"PageTitles": @{@"User": catalogTitle}}));
	Check([store.userPage.title isEqual:catalogTitle], @"user page: exported with the title given to it");
	store = storeWith(V(@{@"PageTitles": @{@"User": @"One\ntwo  "}}));
	Check([[store titleOfGroup:@"User" language:nil] isEqual:@"One two"], @"user page: a title on one line whatever is stored");
	store = storeWith(V(@{@"Placed": @{@"User.99": @"later"}}));
	Check(!store.userPageOccupied && [store replaceUserPage:page expecting:store.userPageContents previous:NULL] != nil && [now()[@"Placed"][@"User.99"] isEqual:@"later"], @"user page: an item of a place there is not is left as it is");
	store = storeWith(value);
	for (NSString *title in @[@"", catalogTitle]) {
		[store renameUserPage:title];
		Check([now()[@"PageTitles"] isEqual:@{@"Later": @"kept"}] && [[store titleOfGroup:@"User" language:@"ja"] isEqual:@"カスタム"], @"user page: no title, or the first one, follows the language");
	}
	page = [[TSLaTeXPanelPage alloc] initWithTitle:catalogTitle buttons:page.buttons columns:6];
	[store replaceUserPage:page expecting:store.userPageContents previous:NULL];
	Check(now()[@"PageTitles"][@"User"] == nil, @"user page: a page with the first title follows the language");
	// Nothing stored yet; a title not of its kind; Reset All; a value of a newer version is not written over.
	store = storeWith(nil);
	Check([store replaceUserPage:page expecting:store.userPageContents previous:&previous] != nil && [store placedButtonsOfGroup:@"User"].count == 2 && now()[@"PageTitles"] == nil, @"user page: into a stored value not there yet");
	store = storeWith(V(@{@"PageTitles": @"broken"}));
	Check([[store titleOfGroup:@"User" language:@"ja"] isEqual:@"カスタム"] && [store renameUserPage:@"Other"] != nil && [store.userPage.title isEqual:@"Other"], @"user page: titles not of their kind are written anew");
	store = storeWith(value);
	TSLaTeXPanelReplacement *reset = [store replacementResettingAll];
	Check(((NSDictionary *)[reset valueForKey:@"candidate"])[@"PageTitles"] == nil, @"user page: Reset All takes its title too");
	NSMutableDictionary *later = [value mutableCopy];
	later[@"Version"] = @99;
	store = storeWith(later);
	Check([store replaceUserPage:page expecting:store.userPageContents previous:&previous] == nil && previous == nil && [store renameUserPage:@"x"] == nil && TSLaTeXPanelPropertyListsEqual(now(), later),
		  @"user page: a value of a newer version stays as it is");
}

int main(int argc, char **argv)
{
	@autoreleasepool {
		if (argc < 5)
			return 2;
		Catalog = [[TSLaTeXPanelCatalog alloc] initWithContentsOfURL:[NSURL fileURLWithPath:@(argv[1])]];
		Bundled = [NSDictionary dictionaryWithContentsOfFile:@(argv[2])];
		Work = [@(argv[3]) stringByAppendingPathComponent:@"stores"];
		[NSFileManager.defaultManager createDirectoryAtPath:Work withIntermediateDirectories:YES attributes:nil error:NULL];
		[NSFileManager.defaultManager copyItemAtPath:@(argv[1]) toPath:[Work stringByAppendingPathComponent:@"../DefaultButtons.plist"] error:NULL];
		Notices = [TSNotices new];
		Notices.origins = [NSMutableArray array];
		if (Catalog == nil || Bundled == nil) {
			fprintf(stderr, "FAIL: the catalog or the bundled completion.plist cannot be read\n");
			return 1;
		}
		CheckCatalog();
		CheckTitles();
		CheckOverlay();
		CheckWrites();
		CheckStates();
		CheckReplacing();
		CheckOutside();
		CheckMigration();
		CheckHidden();
		CheckFormerNumbers();
		CheckKindsAndKeptElements();
		CheckAdviceAndLosses();
		CheckSecondAudit();
		CheckThirdAudit();
		CheckFourthAudit();
		CheckFifthAudit();
		CheckSixthAudit();
		CheckThirteenthAudit();
		CheckBracketKeys();
		CheckPlaced();
		CheckMarks();
		CheckPlacedMigration();
		CheckFormerCustomList();
		CheckFormerButtonNames();
		CheckRepeatedPlacedItems();
		CheckFormerCustomByItsCatalog();
		CheckMigrationHeldWithoutBackups();
		CheckFormerCustomEmptied();
		CheckRepeatsBeforeFormerCustom();
		CheckHeldMigrationAlert();
		CheckBrokenContainers();
		CheckDefaultShapes();
		CheckPageFiles(@(argv[4]));
		CheckUserPage();
		if (failures) {
			fprintf(stderr, "%d of %d checks failed\n", failures, failures + passes);
			return 1;
		}
		printf("PASS: %d checks of the LaTeX Panel's catalog, titles, store, replacing, outside changes and the migration of completion.plist\n", passes);
	}
	return 0;
}
