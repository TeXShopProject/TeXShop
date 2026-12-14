// The store of the LaTeX Panel's buttons (TSLaTeXPanelStore), its catalog and the title rules, with defaults kept in
// memory (TSMemoryDefaults) and the folders of a temporary home: the catalog and the cells, the buttons a stored value
// makes over the catalog, what a change writes and what it leaves, the four states of the stored value, Import,
// Export, Reset All and leaving the read-only state, and taking completion.plist and LaTeXPanelShapes in once.
// Usage: LaTeXPanelStoreChecks <DefaultButtons.plist> <the bundled completion.plist> <temporary folder>
#import <Cocoa/Cocoa.h>
#include <sys/stat.h>
#import "MemoryDefaults.h"
#import "TSLaTeXPanelStore.h"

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
	Check([Catalog.groups isEqual:(@[@"Math", @"Greek", @"Symbols", @"Functions", @"International", @"Environments", @"Typeface", @"Customized"])], @"catalog: the groups in the order of the pages");
	Check([ShapeIDs([Catalog defaultButtonWithIdentifier:@"Math.6"]) isEqual:(@[@"Math.6/emptyset", @"Math.6/varnothing"])], @"catalog: Math.6 has \\emptyset and \\varnothing");
	Check([[Catalog buttonIdentifierOfTag:44 inGroup:@"Greek"] isEqual:@"Greek.30"] && [[Catalog buttonIdentifierOfTag:54 inGroup:@"Greek"] isEqual:@"Greek.40"], @"catalog: Greek tags 44-54 are the entries 30-40");
	Check([Catalog buttonIdentifierOfTag:35 inGroup:@"Greek"] == nil && [Catalog buttonIdentifierOfTag:40 inGroup:@"International"] == nil, @"catalog: the empty tags have no button");
	Check([[Catalog buttonIdentifierOfTag:44 inGroup:@"International"] isEqual:@"International.35"], @"catalog: International tags 44-54 are the entries 35-45");
	Check([Catalog buttonIdentifierOfTag:14 inGroup:@"Typeface"] == nil && [Catalog buttonIdentifierOfTag:15 inGroup:@"Typeface"] == nil, @"catalog: Typeface tags 14 and 15 have no button");
	// Every entry of the bundled completion.plist but the first ten of Symbols is the first shape of its button; 23 of
	// these buttons and the 8 bracket keys have other shapes.
	NSUInteger entries = 0, variants = 0, brackets = 0;
	for (NSString *group in Catalog.groups) {
		NSArray *list = Bundled[[Catalog legacyKeyOfGroup:group]];
		for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:group]) {
			// The place of the entry in completion.plist is the number of the identifier; the bracket keys are after
			// the entries of Symbols.
			NSInteger position = [[button.identifier pathExtension] integerValue];
			if ([group isEqual:@"Symbols"] && position >= 55) {
				brackets++;
				variants += button.shapes.count > 1;
				continue;
			}
			NSString *expected = [group isEqual:@"Customized"] ? list[2 * position + 1] : list[position];
			Check([button.shapes.firstObject.command isEqual:expected], [NSString stringWithFormat:@"catalog: %@ inserts %@", button.identifier, expected]);
			entries++;
			variants += button.shapes.count > 1;
		}
	}
	Check(entries == 55 + 41 + 45 + 30 + 46 + 16 + 14 + 12 && brackets == 8 && variants == 31,
		  [NSString stringWithFormat:@"catalog: %lu buttons of entries, %lu bracket keys, %lu with other shapes", (unsigned long)entries, (unsigned long)brackets, (unsigned long)variants]);
	Check([[Catalog buttonOfLegacyShapesKey:@"Omega"] isEqual:@"Greek.40"] && [[Catalog legacyKeyOfGroup:@"Functions"] isEqual:@"Functions1"], @"catalog: LaTeXPanelShapes keys and completion.plist keys");
	Check([[Catalog compiledTitleOfButton:@"Functions.28" language:@"ja"] isEqual:@"lim inf"] && [[Catalog compiledTitleOfButton:@"International.0" language:@"xx"] isEqual:@"á"], @"catalog: compiled titles by language, Base for others");
	Check([Catalog rowsOfGroup:@"Customized"] == 5 && [Catalog columnsOfGroup:@"Customized"] == 6 && NSEqualSizes([Catalog cellSizeOfGroup:@"Customized" language:nil], [Catalog cellSizeOfGroup:@"Functions" language:nil]),
		  @"catalog: 5 rows of 6 custom buttons, as large as the Functions buttons");
}

static void CheckTitles(void)
{
	Check([TSLaTeXPanelInsertedName(@"\\begin{figure}x") isEqual:@"figure"] && [TSLaTeXPanelInsertedName(@"\\section*{#SEL#}") isEqual:@"\\section*"]
		  && TSLaTeXPanelInsertedName(@"\\café") == nil && TSLaTeXPanelInsertedName(@"plain") == nil, @"titles: the name of what a text inserts");
	Check([TSLaTeXPanelTextTitle(@"abcdefghijklmnop") isEqual:@"abcdefghijkl…"] && [TSLaTeXPanelTextTitle(@"abcdefghijkl") isEqual:@"abcdefghijkl"], @"titles: 12 visible characters, … only when more follow");
	Check([TSLaTeXPanelTextTitle(@"  \n​\t\n  ab c  \nlater") isEqual:@"ab c"], @"titles: the first line with visible characters, without invisible ones at its ends");
	Check([TSLaTeXPanelTextTitle(@"#SEL##INS#") isEqual:@"#SEL##INS#"] && TSLaTeXPanelTextTitle(@" \n ") == nil, @"titles: marks alone, or blank");
	// The marks are found once in the text as it is: what joins around a mark taken out is kept (ninth audit 02).
	NSDictionary<NSString *, NSString *> *joined = @{@"#IN#SEL#S#": @"#INS#", @"#SE#INS#L#": @"#SEL#", @"#PA#SEL#STE#": @"#PASTE#",
		@"#IN#PASTE#S#x": @"#INS#x", @"##SEL#INS##": @"#INS##", @"#SEL##INS#": @""};
	for (NSString *command in joined) {
		NSString *plain = TSLaTeXPanelPlainCommand(command), *title = TSLaTeXPanelTextTitle(command), *name = TSLaTeXPanelShapeName(command);
		NSString *expected = [joined[command] length] ? joined[command] : nil;
		Check([plain isEqual:joined[command]] && (expected != nil ? [title isEqual:expected] && [name isEqual:expected]
												  : [title isEqual:command] && [name isEqual:command]),
			  [NSString stringWithFormat:@"titles: %@ loses only the marks it has (%@ | %@ | %@)", command, plain, title, name]);
	}
	Check([TSLaTeXPanelShapeName(@" ") isEqual:TSLaTeXPanelBlankTitle()] && [TSLaTeXPanelShapeName(@"\t\n") isEqual:TSLaTeXPanelBlankTitle()]
		  && [TSLaTeXPanelBlankTitle() length] > 0, @"names of shapes: blank is named by the word for blank (ninth audit 01)");
	Check([TSLaTeXPanelTextTitle(@"\U0001F468‍\U0001F469‍\U0001F467#SEL#x") isEqual:@"\U0001F468‍\U0001F469‍\U0001F467x"], @"titles: a family emoji is one character with its joiners");
	Check([TSLaTeXPanelTextTitle(@"a​b​c​d​e​f​g​h​i​j​k​l​m") isEqual:@"a​b​c​d​e​f​g​h​i​j​k​l…"],
		  @"titles: invisible characters between are kept and not counted");
	TSLaTeXPanelButton *math6 = [Catalog defaultButtonWithIdentifier:@"Math.6"];
	Check([[Catalog faceOfButton:math6 compiledTitle:nil language:nil].pictureName isEqual:@"m7"], @"faces: a symbol shows its picture");
	TSLaTeXPanelButton *changed = [math6 buttonWithCommand:@"\\varnothing{}" ofShape:@"Math.6/emptyset"];
	Check([[Catalog faceOfButton:changed compiledTitle:nil language:nil].title isEqual:@"\\varnothing"] && [Catalog faceOfButton:changed compiledTitle:nil language:nil].pictureName == nil,
		  @"faces: a symbol whose command changed shows the name of its command");
	Check([[Catalog faceOfButton:[math6 buttonWithChosenShapeIdentifier:@"Math.6/varnothing"] compiledTitle:nil language:nil].pictureName isEqual:@"m7v2"], @"faces: the picture of the shape chosen");
	Check([[Catalog faceOfButton:[Catalog defaultButtonWithIdentifier:@"Functions.28"] compiledTitle:nil language:@"Base"].title isEqual:@"lim inf"], @"faces: a function shows the compiled title");
	Check([[Catalog faceOfButton:[Catalog defaultButtonWithIdentifier:@"Environments.0"] compiledTitle:@"Itemize" language:nil].title isEqual:@"itemize"], @"faces: an environment shows its name");
	Check([[Catalog faceOfButton:[Catalog defaultButtonWithIdentifier:@"Customized.2"] compiledTitle:nil language:nil].title isEqual:@"\\subsubsection"], @"faces: a custom button TeXShop comes with shows its command");
	TSLaTeXPanelButton *draft = [[[Catalog defaultButtonWithIdentifier:@"Customized.0"] buttonWithCommand:@"" ofShape:@"Customized.0/0"] buttonWithExplicitTitle:@"Section"];
	TSLaTeXPanelFace *face = [Catalog faceOfButton:draft compiledTitle:nil language:nil];
	Check([face.title isEqual:@"Section"] && [face.accessibilityLabel isEqual:@"Section"] && !face.enabled, @"faces: a button of drafts only keeps its name and cannot be pressed");
	TSLaTeXPanelButton *emptyTitle = [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:@"Customized" explicitTitle:@""
		shapes:@[[[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:@"\\chapter{#SEL#}" defaultCommand:nil pictureName:nil]] chosenShapeIdentifier:nil];
	Check([[Catalog faceOfButton:emptyTitle compiledTitle:nil language:nil].title isEqual:@"\\chapter"], @"faces: an empty name is no name");
	NSString *upper = @"u:6F1E2B9C-3D4A-4B5C-8D6E-7F8091A2B3C4";
	Check(TSLaTeXPanelIdentifiersMatch(upper, upper.lowercaseString) && [upper.lowercaseString hasPrefix:@"u:"] && TSLaTeXPanelIsUserIdentifier(upper.lowercaseString)
		  && !TSLaTeXPanelIsUserIdentifier(@"u:not-a-uuid") && !TSLaTeXPanelIdentifiersMatch(@"Math.6", @"math.6"), @"identifiers: UUIDs in either case, the others as they are");
}

static void CheckOverlay(void)
{
	NSString *mine = @"u:6F1E2B9C-3D4A-4B5C-8D6E-7F8091A2B3C4";
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"\\varnothing{}"},
		@{@"ID": mine.lowercaseString, @"Command": @"\\myempty"}, @{@"ID": @"Math.0/hbar"}, @{@"ID": @"Math.6/varnothing", @"Command": @"dup"}]}}}), NULL);
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Math.6"];
	Check([ShapeIDs(button) isEqual:(@[@"Math.6/varnothing", mine.lowercaseString, @"Math.6/emptyset"])] && [button.shapes[0].command isEqual:@"\\varnothing{}"],
		  [NSString stringWithFormat:@"overlay: listed shapes first, another button's shape and a repeated one left out, the rest after %@", ShapeIDs(button)]);
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing"}], @"Removed": @[@"Math.6/varnothing", @"Math.0/hbar"]}}}), NULL);
	Check([ShapeIDs([store buttonWithIdentifier:@"Math.6"]) isEqual:@[@"Math.6/emptyset"]], @"overlay: removed wins over listed, another button's removed shape does nothing");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Removed": @[@"Math.6/varnothing", @"Math.6/emptyset"]}}}), NULL);
	Check([ShapeIDs([store buttonWithIdentifier:@"Math.6"]) isEqual:@[@"Math.6/emptyset"]], @"overlay: with no shape left, the first shape it came with is shown");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing"}, @{@"ID": @"Math.6/emptyset"}], @"Chosen": @"Math.6/emptyset"}}}), NULL);
	Check([[store buttonWithIdentifier:@"Math.6"].displayedShape.identifier isEqual:@"Math.6/emptyset"], @"overlay: Chosen follows its shape by identifier, not by place");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Removed": @[@"Math.6/varnothing"], @"Chosen": @"Math.6/varnothing"}}}), NULL);
	Check([[store buttonWithIdentifier:@"Math.6"].displayedShape.identifier isEqual:@"Math.6/emptyset"], @"overlay: Chosen of a removed shape shows the first usable one");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @""}]}}}), NULL);
	Check([[store buttonWithIdentifier:@"Math.6"].displayedShape.identifier isEqual:@"Math.6/varnothing"], @"overlay: a draft is not shown; the next usable shape is");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @42, @"Math.0": @{@"Shapes": @42}}}), NULL);
	Check([[store buttonWithIdentifier:@"Math.6"] isEqual:[Catalog defaultButtonWithIdentifier:@"Math.6"]] && [[store buttonWithIdentifier:@"Math.0"] isEqual:[Catalog defaultButtonWithIdentifier:@"Math.0"]],
		  @"overlay: entries of the wrong type are not used");
	// A later version's catalog with a third shape: it reaches a button the user changed, at the end.
	NSMutableDictionary *plist = [[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:[Work stringByAppendingPathComponent:@"../DefaultButtons.plist"]]
		options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL] mutableCopy];
	for (NSMutableDictionary *group in plist[@"Groups"])
		for (NSMutableDictionary *entry in group[@"Buttons"])
			if ([entry[@"ID"] isEqual:@"Math.6"])
				[entry[@"Shapes"] addObject:[@{@"ID": @"Math.6/O", @"Command": @"\\O"} mutableCopy]];
	TSLaTeXPanelCatalog *later = [[TSLaTeXPanelCatalog alloc] initWithPropertyList:plist];
	TSLaTeXPanelStore *laterStore = [[TSLaTeXPanelStore alloc] initWithDefaults:({ TSMemoryDefaults *d = [TSMemoryDefaults new];
		d.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing"}, @{@"ID": @"Math.6/emptyset"}]}}}); d; })
		catalog:later libraryFolder:[NSURL fileURLWithPath:Work] backupFolder:[NSURL fileURLWithPath:Work]];
	Check([ShapeIDs([laterStore buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"Math.6/varnothing", @"Math.6/emptyset", @"Math.6/O"])], @"overlay: a shape added in a later version comes at the end");
	// Custom buttons: none, repeated ones, unknown ones, and more than 30.
	store = StoreWith(V(@{@"Custom": @[]}), NULL);
	Check([store buttonsOfGroup:@"Customized"].count == 0, @"overlay: Custom = () shows no custom button");
	store = StoreWith(V(@{@"Custom": @[@{@"ID": @"Customized.3"}, @{@"ID": @"x.unknown"}, @{@"ID": @"Customized.3", @"Title": @"second"}, @42]}), NULL);
	Check([[[store buttonsOfGroup:@"Customized"] valueForKey:@"identifier"] isEqual:@[@"Customized.3"]] && [store buttonsOfGroup:@"Customized"].firstObject.explicitTitle == nil,
		  @"overlay: the first of a repeated custom button is used; unknown ones are not shown");
	NSString *broken = @"u:00000000-0000-0000-0000-000000000001";
	store = StoreWith(V(@{@"Custom": @[@{@"ID": broken, @"Title": @"T"}]}), NULL);
	TSLaTeXPanelButton *empty = [store buttonWithIdentifier:broken];
	Check(empty != nil && empty.shapes.count == 0 && !empty.usable, @"overlay: a button of the user's with no shape is shown, and cannot be pressed");
}

static NSArray *ManyCustom(NSUInteger count)
{
	NSMutableArray *list = [NSMutableArray array];
	for (NSUInteger i = 0; i < count; i++) {
		NSString *identifier = [NSString stringWithFormat:@"u:00000000-0000-0000-0000-%012lu", (unsigned long)i + 100];
		[list addObject:@{@"ID": identifier, @"Title": [NSString stringWithFormat:@"B%lu", (unsigned long)i],
						  @"Shapes": @[@{@"ID": [NSString stringWithFormat:@"u:00000000-0000-0000-0001-%012lu", (unsigned long)i], @"Command": @"x"}]}];
	}
	return list;
}

static void CheckWrites(void)
{
	TSMemoryDefaults *defaults;
	TSLaTeXPanelStore *store = StoreWith(nil, &defaults);
	// The panel: the shape shown when none is kept writes nothing; another is kept; choosing the first again keeps it
	// in so many words, and the entry stays.
	Check([store chooseShape:@"Math.6/emptyset" ofButton:@"Math.6"] == TSLaTeXPanelChoiceUnchanged && defaults.values[TSLaTeXPanelButtonsKey] == nil,
		  @"choice: the shape shown when none is kept writes nothing");
	Check([store chooseShape:@"Math.6/varnothing" ofButton:@"Math.6"] == TSLaTeXPanelChoiceSaved
		  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:(@{@"Version": @1, @"Buttons": @{@"Math.6": @{@"Chosen": @"Math.6/varnothing"}}, @"ImportedCompletion": @{@"Result": @"skipped"}})],
		  [NSString stringWithFormat:@"choice: another shape is kept, with the record that completion.plist was skipped %@", defaults.values[TSLaTeXPanelButtonsKey]]);
	Check([store chooseShape:@"Math.6/emptyset" ofButton:@"Math.6"] == TSLaTeXPanelChoiceSaved
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] isEqual:@{@"Chosen": @"Math.6/emptyset"}], @"choice: an explicit choice of the first shape stays");
	Check([store chooseShape:@"Math.6/nothing" ofButton:@"Math.6"] == TSLaTeXPanelChoiceUnavailable, @"choice: a shape that is gone is not available");
	// Writing a button as it came, with no choice: its entry goes, and only then.
	TSLaTeXPanelStoreWrite *write = [store updateButton:[Catalog defaultButtonWithIdentifier:@"Math.6"]];
	Check(write != nil && [defaults.values[TSLaTeXPanelButtonsKey] objectForKey:@"Buttons"] == nil && [write.previousValue[@"Buttons"][@"Math.6"] isEqual:@{@"Chosen": @"Math.6/emptyset"}],
		  @"compaction: a button as it came, with no choice kept, leaves Buttons; the write tells the value before");
	// Nothing changed writes nothing, and adds no record.
	store = StoreWith(nil, &defaults);
	Check([store updateButton:[Catalog defaultButtonWithIdentifier:@"Math.6"]] == nil && defaults.values[TSLaTeXPanelButtonsKey] == nil, @"a change to what is stored writes nothing, not even the record");
	// The §2.2 example: varnothing first, no choice kept.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing"}, @{@"ID": @"Math.6/emptyset"}]}}}), &defaults);
	Check([store chooseShape:@"Math.6/varnothing" ofButton:@"Math.6"] == TSLaTeXPanelChoiceUnchanged, @"choice: the first usable shape of the present order is the one chosen when none is kept");
	Check([store chooseShape:@"Math.6/emptyset" ofButton:@"Math.6"] == TSLaTeXPanelChoiceSaved, @"choice: the other one is written");
	// Unknown items stay: keys, shapes, removed shapes; a default shape changed is written with its command.
	NSDictionary *unknownEntry = @{@"Shapes": @[@{@"ID": @"Math.6/future"}], @"Removed": @[@"Math.6/gone"], @"Later": @YES, @"Chosen": @"Math.6/future"};
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": unknownEntry, @"Future.1": @{@"x": @1}}, @"TopLater": @"keep"}), &defaults);
	TSLaTeXPanelButton *math6 = [store buttonWithIdentifier:@"Math.6"];
	[store updateButton:[math6 buttonWithCommand:@"\\varnothing{}" ofShape:@"Math.6/varnothing"]];
	NSDictionary *value = defaults.values[TSLaTeXPanelButtonsKey];
	// The unknown shape stays first, before the shapes read after it (fifth audit 02).
	Check([value[@"Buttons"][@"Math.6"] isEqual:(@{@"Shapes": @[@{@"ID": @"Math.6/future"}, @{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/varnothing", @"Command": @"\\varnothing{}"}],
		@"Removed": @[@"Math.6/gone"], @"Later": @YES, @"Chosen": @"Math.6/future"})] && value[@"Buttons"][@"Future.1"] && [value[@"TopLater"] isEqual:@"keep"],
		  [NSString stringWithFormat:@"unknown items stay through a change %@", value]);
	[store updateButton:math6];
	value = defaults.values[TSLaTeXPanelButtonsKey];
	Check([value[@"Buttons"][@"Math.6"] isEqual:(@{@"Shapes": @[@{@"ID": @"Math.6/future"}], @"Removed": @[@"Math.6/gone"], @"Later": @YES, @"Chosen": @"Math.6/future"})],
		  [NSString stringWithFormat:@"compaction: back as it came, the unknown items keep the entry %@", value[@"Buttons"][@"Math.6"]]);
	// Removing the shape kept as chosen forgets the choice in the same write.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Chosen": @"Math.6/varnothing"}}}), &defaults);
	[store removeShape:@"Math.6/varnothing" ofButton:@"Math.6"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] isEqual:@{@"Removed": @[@"Math.6/varnothing"]}], @"removing the shape chosen forgets the choice");
	Check([store removeShape:@"Math.6/emptyset" ofButton:@"Math.6"] == nil, @"the last shape is never removed");
	// The shape shown in place of a chosen draft is removed: the choice stays as stored.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @""}, @{@"ID": @"Math.6/emptyset"}, @{@"ID": @"u:00000000-0000-0000-0000-0000000000AA", @"Command": @"\\x"}], @"Chosen": @"Math.6/varnothing"}}}), &defaults);
	Check([[store buttonWithIdentifier:@"Math.6"].displayedShape.identifier isEqual:@"Math.6/emptyset"], @"a chosen draft shows the first usable shape");
	[store removeShape:@"Math.6/emptyset" ofButton:@"Math.6"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"][@"Chosen"] isEqual:@"Math.6/varnothing"], @"removing the shape shown in place of a chosen draft keeps the choice");
	// A choice of a shape that is not there, as it came from elsewhere, stays through a removal of another shape.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"u:00000000-0000-0000-0000-0000000000AB", @"Command": @"\\y"}], @"Chosen": @"u:00000000-0000-0000-0000-0000000000FF"}}}), &defaults);
	[store removeShape:@"Math.6/varnothing" ofButton:@"Math.6"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"][@"Chosen"] isEqual:@"u:00000000-0000-0000-0000-0000000000FF"], @"a choice of a shape not there stays as stored");
	// Every shape removed: the first one shown in their place, and changed, comes back from Removed in the same write.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Removed": @[@"Math.6/emptyset", @"Math.6/varnothing"]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithCommand:@"\\emptyset{}" ofShape:@"Math.6/emptyset"]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] isEqual:(@{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"\\emptyset{}"}], @"Removed": @[@"Math.6/varnothing"]})],
		  [NSString stringWithFormat:@"a shape shown in place of none, changed, leaves Removed at once %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"]]);
	// Duplicating: new identifiers, commands written out, an explicit choice follows to the new shape, none stays none.
	store = StoreWith(nil, &defaults);
	TSLaTeXPanelButton *copy = nil;
	Check([store duplicateCustomButton:@"Customized.2" copy:&copy] != nil && TSLaTeXPanelIsUserIdentifier(copy.identifier) && copy.chosenShapeIdentifier == nil
		  && TSLaTeXPanelIsUserIdentifier(copy.shapes[0].identifier) && copy.shapes[0].defaultCommand == nil
		  && [[[store buttonsOfGroup:@"Customized"][3] identifier] isEqual:copy.identifier] && [store buttonsOfGroup:@"Customized"].count == 13,
		  @"duplicate: a copy right after it, under new identifiers, with no choice kept");
	NSDictionary *written = [defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] objectAtIndex:3];
	Check([written[@"Shapes"][0][@"Command"] isEqual:[Catalog defaultButtonWithIdentifier:@"Customized.2"].shapes[0].command] && written[@"Chosen"] == nil, @"duplicate: the command of a shape TeXShop came with is written out");
	NSString *b1 = @"u:00000000-0000-0000-0000-0000000000B1";
	store = StoreWith(V(@{@"Custom": @[@{@"ID": b1, @"Title": @"Two", @"Shapes": @[@{@"ID": @"u:00000000-0000-0000-0000-0000000000C1", @"Command": @"a"}, @{@"ID": @"u:00000000-0000-0000-0000-0000000000C2", @"Command": @"b"}], @"Chosen": @"u:00000000-0000-0000-0000-0000000000c2"}]}), &defaults);
	[store duplicateCustomButton:b1 copy:&copy];
	Check([copy.chosenShapeIdentifier isEqual:copy.shapes[1].identifier] && [copy.explicitTitle isEqual:@"Two"] && ![copy.shapes[1].identifier isEqual:@"u:00000000-0000-0000-0000-0000000000C2"]
		  && [[defaults.values[TSLaTeXPanelButtonsKey][@"Custom"][1][@"Chosen"] uppercaseString] isEqual:[copy.shapes[1].identifier uppercaseString]], @"duplicate: an explicit choice follows to the new shape");
	store = StoreWith(V(@{@"Custom": @[@{@"ID": b1, @"Shapes": @[@{@"ID": @"u:00000000-0000-0000-0000-0000000000C1", @"Command": @"a"}], @"Chosen": @"u:00000000-0000-0000-0000-0000000000C9"},
		@{@"ID": @"Customized.0", @"Shapes": @[@{@"ID": @"Customized.0/0", @"Command": @""}]}]}), &defaults);
	[store duplicateCustomButton:b1 copy:&copy];
	Check(copy.chosenShapeIdentifier == nil && defaults.values[TSLaTeXPanelButtonsKey][@"Custom"][1][@"Chosen"] == nil, @"duplicate: a choice of a shape that is not there is no choice in the copy");
	[store duplicateCustomButton:@"Customized.0" copy:&copy];
	Check([copy.explicitTitle isEqual:@"\\section"] && [defaults.values[TSLaTeXPanelButtonsKey][@"Custom"][3][@"Title"] isEqual:@"\\section"] && [copy.shapes[0].command isEqual:@""],
		  [NSString stringWithFormat:@"duplicate: a button of drafts TeXShop came with gives the copy its title (%@)", copy.explicitTitle]);
	// Every shape removed, and the one shown in their place under an empty command: a new shape writes it out.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @""}], @"Removed": @[@"Math.6/emptyset", @"Math.6/varnothing"]}}}), &defaults);
	TSLaTeXPanelButton *rescued = [store buttonWithIdentifier:@"Math.6"];
	TSLaTeXPanelShape *added = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"u:00000000-0000-0000-0000-0000000000D1" command:@"\\o" defaultCommand:nil pictureName:nil];
	[store updateButton:[rescued buttonWithShapes:[rescued.shapes arrayByAddingObject:added]]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] isEqual:(@{@"Shapes": @[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"u:00000000-0000-0000-0000-0000000000D1", @"Command": @"\\o"}], @"Removed": @[@"Math.6/varnothing"]})],
		  [NSString stringWithFormat:@"a shape added beside the one shown in place of none writes that one out first %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"]]);
	store = StoreWith(V(@{@"Custom": @[@{@"ID": b1, @"Title": @"None"}]}), &defaults);
	[store duplicateCustomButton:b1 copy:&copy];
	Check(copy.shapes.count == 1 && [copy.shapes[0].command isEqual:@""] && TSLaTeXPanelIsUserIdentifier(copy.shapes[0].identifier)
		  && [defaults.values[TSLaTeXPanelButtonsKey][@"Custom"][1][@"Shapes"] count] == 1, @"duplicate: a button with no shape gives the copy one empty shape");
	store = StoreWith(V(@{@"Custom": ManyCustom(30)}), &defaults);
	Check([store duplicateCustomButton:@"u:00000000-0000-0000-0000-000000000100" copy:&copy] == nil && copy == nil, @"duplicate: not past 30");
	// Custom buttons: one of the twelve changed and reset, with an unknown 13th; the empty title stays as stored.
	NSMutableArray *list = [NSMutableArray array];
	for (int i = 0; i < 12; i++) [list addObject:@{@"ID": [NSString stringWithFormat:@"Customized.%d", i]}];
	[list addObject:@{@"ID": @"Future.9", @"Data": @1}];
	list[4] = @{@"ID": @"Customized.4", @"Title": @""};
	store = StoreWith(V(@{@"Custom": list}), &defaults);
	TSLaTeXPanelButton *c0 = [store buttonWithIdentifier:@"Customized.0"];
	[store updateButton:[c0 buttonWithExplicitTitle:@"Mine"]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Custom"][0] isEqual:(@{@"ID": @"Customized.0", @"Title": @"Mine"})] && [store hasStoredEntryForButton:@"Customized.0"], @"custom: a title given is written in place");
	[store resetButton:@"Customized.0"];
	NSArray *custom = defaults.values[TSLaTeXPanelButtonsKey][@"Custom"];
	Check(custom.count == 13 && [custom[0] isEqual:@{@"ID": @"Customized.0"}] && [custom[12] isEqual:(@{@"ID": @"Future.9", @"Data": @1})] && [custom[4] isEqual:(@{@"ID": @"Customized.4", @"Title": @""})],
		  [NSString stringWithFormat:@"custom: Reset Button keeps the place, the unknown 13th and an empty title as stored %@", custom]);
	// Reset Button resets the custom button shown, not a hidden repeat of it.
	store = StoreWith(V(@{@"Custom": @[@{@"ID": @"Customized.3", @"Title": @"a"}, @{@"ID": @"Customized.3", @"Title": @"b"}]}), &defaults);
	[store resetButton:@"Customized.3"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] isEqual:(@[@{@"ID": @"Customized.3"}, @{@"ID": @"Customized.3", @"Title": @"b"}])],
		  [NSString stringWithFormat:@"custom: Reset Button touches only the one shown %@", defaults.values[TSLaTeXPanelButtonsKey][@"Custom"]]);
	// Order and removal; the twelve as they came leave no list.
	store = StoreWith(nil, &defaults);
	NSArray *twelve = [store buttonsOfGroup:@"Customized"];
	[store setCustomButtons:[[twelve reverseObjectEnumerator] allObjects]];
	Check([[defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] firstObject] isEqual:@{@"ID": @"Customized.11"}], @"custom: moved buttons are written");
	[store setCustomButtons:twelve];
	Check(defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] == nil, @"custom: the twelve as they came leave no list");
	// 31 stored: 30 shown, none can be added, removing the first brings the 31st up.
	store = StoreWith(V(@{@"Custom": ManyCustom(31)}), &defaults);
	NSArray *shown = [store buttonsOfGroup:@"Customized"];
	Check(shown.count == 30 && store.displayableCustomButtonCount == 31 && !store.canAddCustomButton, @"custom: 30 of 31 shown, none can be added");
	Check([store setCustomButtons:[shown arrayByAddingObject:[shown.firstObject buttonWithExplicitTitle:@"x"]]] == nil, @"custom: no 31st can be written");
	[store setCustomButtons:[shown subarrayWithRange:NSMakeRange(1, 29)]];
	shown = [store buttonsOfGroup:@"Customized"];
	Check(shown.count == 30 && [((TSLaTeXPanelButton *)shown.lastObject).explicitTitle isEqual:@"B30"] && [defaults.values[TSLaTeXPanelButtonsKey][@"Custom"] count] == 30, @"custom: removing one brings the 31st up");
	store = StoreWith(V(@{@"Custom": ManyCustom(29)}), &defaults);
	Check(store.canAddCustomButton, @"custom: with 29, one can be added");
	// Undo of the first write from no value: the value written, with Version and the record, stays as the record keeps.
	store = StoreWith(nil, &defaults);
	[store chooseShape:@"Math.6/varnothing" ofButton:@"Math.6"];
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:nil expecting:defaults.values[TSLaTeXPanelButtonsKey]];
	Check(undo != nil && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:(@{@"Version": @1, @"ImportedCompletion": @{@"Result": @"skipped"}})], @"undo: back to no change keeps Version and the record");
	Check([store restoreValue:undo.previousValue expecting:@{@"Version": @2}] == nil, @"undo: nothing when the stored value is not the one expected");
}

static void CheckStates(void)
{
	TSMemoryDefaults *defaults;
	NSDictionary *newer = @{@"Version": @2, @"Buttons": @{@"Math.6": @{@"Chosen": @"Math.6/varnothing"}}, @"ImportedCompletion": @{@"Result": @"imported", @"Size": @3}, @"Top": @1};
	TSLaTeXPanelStore *store = StoreWith(newer, &defaults);
	Check(store.state == TSLaTeXPanelStoredStateNewer && store.readOnly && [[store buttonWithIdentifier:@"Math.6"].displayedShape.identifier isEqual:@"Math.6/varnothing"],
		  @"states: a newer value is read only and shown as far as understood");
	Check([store chooseShape:@"Math.6/emptyset" ofButton:@"Math.6"] == TSLaTeXPanelChoiceNotSaved && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:newer]
		  && [store migrateIfNeeded] == TSLaTeXPanelMigrationResultReadOnly && [store updateButton:[Catalog defaultButtonWithIdentifier:@"Math.0"]] == nil
		  && [store exportedDataWithProblems:NULL] == nil && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:newer], @"states: read only: a choice is inserted, nothing is written or exported");
	for (id broken in @[@"broken", @{@"Version": @"broken", @"Extra": @"keep"}, @{@"Extra": @1}, @{@"Version": @0}, @{@"Version": @YES}, @{@"Version": @1.5}]) {
		store = StoreWith(broken, &defaults);
		Check(store.state == TSLaTeXPanelStoredStateBroken && store.readOnly && [store migrateIfNeeded] == TSLaTeXPanelMigrationResultReadOnly
			  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:broken] && [[store buttonWithIdentifier:@"Math.6"] isEqual:[Catalog defaultButtonWithIdentifier:@"Math.6"]],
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
	// Reset All: Buttons and Custom go with what is unknown in them; the record and unknown top-level keys stay.
	NSDictionary *value = V(@{@"Buttons": @{@"Math.6": @{@"Chosen": @"Math.6/varnothing", @"Later": @1}, @"Future.1": @{}}, @"Custom": @[@{@"ID": @"Future.2"}],
							  @"ImportedCompletion": @{@"Result": @"none"}, @"Top": @"keep"});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = value;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	TSLaTeXPanelReplacement *replacement = [store replacementResettingAll];
	Check(replacement.lostChangeCount == 2 && replacement.lostUnknownItemCount == 3 && replacement.needsBackup && !replacement.recovery,
		  [NSString stringWithFormat:@"reset all: counts %lu changes, %lu unknown items", (unsigned long)replacement.lostChangeCount, (unsigned long)replacement.lostUnknownItemCount]);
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
	// Import: the three kinds; the former format is broken; Version alone is sound; 30 custom buttons and not 31.
	TSLaTeXPanelFileKind kind;
	NSArray *problems;
	Check(TSLaTeXPanelCheckValue(Bundled, Catalog, NULL) == TSLaTeXPanelFileKindBroken && TSLaTeXPanelCheckValue(@{@"Version": @1}, Catalog, NULL) == TSLaTeXPanelFileKindCurrent
		  && TSLaTeXPanelCheckValue(@{@"Version": @2}, Catalog, NULL) == TSLaTeXPanelFileKindNewer && TSLaTeXPanelCheckValue(@[], Catalog, NULL) == TSLaTeXPanelFileKindBroken,
		  @"import: completion.plist is broken, Version alone is this version, Version 2 is newer");
	Check(TSLaTeXPanelCheckValue(V(@{@"Custom": ManyCustom(30)}), Catalog, NULL) == TSLaTeXPanelFileKindCurrent
		  && TSLaTeXPanelCheckValue(V(@{@"Custom": [ManyCustom(31) arrayByAddingObject:@{@"ID": @"Future"}]}), Catalog, &problems) == TSLaTeXPanelFileKindBroken
		  && TSLaTeXPanelCheckValue(V(@{@"Custom": [ManyCustom(30) arrayByAddingObject:@{@"ID": @"Future"}]}), Catalog, NULL) == TSLaTeXPanelFileKindCurrent,
		  @"import: 30 custom buttons pass, 31 do not, unknown ones are not counted");
	TSLaTeXPanelCheckValue(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @42}, @"Future.1": @{@"Shapes": @42}}, @"Custom": @[@{@"ID": @"u:00000000-0000-0000-0000-000000000009", @"Shapes": @7}, @{@"Title": @"x"}]}), Catalog, &problems);
	Check([problems isEqual:(@[@"Buttons.Math.6.Shapes", @"Custom[0].Shapes (u:00000000-0000-0000-0000-000000000009)", @"Custom[1]"])], [NSString stringWithFormat:@"import: problems named by place %@", problems]);
	// Export, import and export again: the same, with unknown items.
	NSDictionary *rich = V(@{@"Buttons": @{@"Math.6": @{@"Chosen": @"Math.6/varnothing", @"Later": @1}, @"Future.1": @{@"Shapes": @42}},
							 @"Custom": @[@{@"ID": @"Customized.1"}, @{@"ID": @"Future.2", @"Anything": @[@1]}, @{@"ID": @"u:00000000-0000-0000-0000-000000000005", @"Shapes": @[@{@"ID": @"u:00000000-0000-0000-0000-000000000006"}]}]});
	store = StoreWith(rich, &defaults);
	NSData *first = [store exportedDataWithProblems:NULL];
	TSLaTeXPanelStore *other = StoreWith(nil, &defaults);
	replacement = [other replacementImporting:[NSPropertyListSerialization propertyListWithData:first options:0 format:NULL error:NULL] kind:&kind problems:NULL];
	Check(replacement.changedButtonCount > 0 && [other commitReplacement:replacement backupURL:NULL write:NULL] == TSLaTeXPanelCommitResultCommitted, @"import: committed");
	Check([[other exportedDataWithProblems:NULL] isEqual:first], @"export, import, export: the same");
	TSLaTeXPanelButton *user = [other buttonWithIdentifier:@"u:00000000-0000-0000-0000-000000000005"];
	Check(user.shapes.count == 1 && [user.shapes[0].command isEqual:@""], @"import: a shape of the user's with no command is a draft that stays");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Title": @"x"}}}), NULL);
	Check([store exportedDataWithProblems:&problems] == nil && [problems isEqual:@[@"Buttons.Math.6.Title"]], @"export: a value that would not import is not exported");
	Check([[NSPropertyListSerialization propertyListWithData:[StoreWith(nil, NULL) exportedDataWithProblems:NULL] options:0 format:NULL error:NULL] isEqual:@{@"Version": @1}], @"export: no value exports Version alone");
}

static void CheckOutside(void)
{
	TSMemoryDefaults *defaults;
	TSLaTeXPanelStore *store = StoreWith(nil, &defaults);
	[Notices.origins removeAllObjects];
	[NSNotificationCenter.defaultCenter addObserver:Notices selector:@selector(changed:) name:TSLaTeXPanelButtonsDidChangeNotification object:store];
	[defaults setObject:V(@{@"Buttons": @{@"Math.0": @{@"Chosen": @"Math.0/hslash"}}}) forKey:TSLaTeXPanelButtonsKey];
	Check([Notices.origins isEqual:@[@(TSLaTeXPanelChangeOriginExternal)]] && [[store buttonWithIdentifier:@"Math.0"].displayedShape.identifier isEqual:@"Math.0/hslash"],
		  @"outside: a change of the defaults is taken in and told");
	// Changed without a notice, then a write: taken in first, and the write made on it.
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Math.10": @{@"Chosen": @"Math.10/vartriangle"}}});
	[store chooseShape:@"Math.6/varnothing" ofButton:@"Math.6"];
	NSDictionary *buttons = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"];
	Check(buttons[@"Math.10"] != nil && buttons[@"Math.6"] != nil && buttons[@"Math.0"] == nil
		  && [Notices.origins isEqual:(@[@(TSLaTeXPanelChangeOriginExternal), @(TSLaTeXPanelChangeOriginExternal), @(TSLaTeXPanelChangeOriginPanel)])],
		  [NSString stringWithFormat:@"outside: a write reads the value again first %@ %@", buttons, Notices.origins]);
	[NSNotificationCenter.defaultCenter removeObserver:Notices];
	// Changed between the decision and the write: decided again on the new value.
	TSHookedDefaults *hooked = [TSHookedDefaults new];
	store = MakeStore(hooked, NULL);
	hooked.readsUntilChange = 2;
	hooked.change = ^(TSHookedDefaults *d) { d.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Math.0": @{@"Chosen": @"Math.0/hslash"}}}); };
	[store chooseShape:@"Math.6/varnothing" ofButton:@"Math.6"];
	buttons = hooked.values[TSLaTeXPanelButtonsKey][@"Buttons"];
	Check(buttons[@"Math.0"] != nil && buttons[@"Math.6"] != nil, @"outside: a value changed just before the write is kept, and the change made on it");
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
		  && [value[@"Buttons"] isEqual:(@{@"Math.6": @{@"Chosen": @"Math.6/varnothing"}, @"Greek.40": @{@"Chosen": @"Greek.40/varOmega"}})],
		  [NSString stringWithFormat:@"migration: no file: none, and LaTeXPanelShapes as Chosen %@", value]);
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultNotNeeded, @"migration: once only");
	// As TeXShop came with it: imported with nothing to change.
	value = Migrated(Bundled, nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultImported && value[@"Buttons"] == nil && value[@"Custom"] == nil && [value[@"ImportedCompletion"][@"Size"] integerValue] > 0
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
	Check(result == TSLaTeXPanelMigrationResultImported && [value[@"ImportedCompletion"][@"Result"] isEqual:@"imported"] && value[@"Custom"] == nil
		  && [value[@"Buttons"] isEqual:(@{@"Math.6": @{@"Chosen": @"Math.6/varnothing"}, @"Greek.40": @{@"Chosen": @"Greek.40/varOmega"}})] && asCame,
		  [NSString stringWithFormat:@"migration: the other groups are not taken, only the former choices %@", value]);
	// The other groups alone, without the custom buttons: nothing usable.
	value = Migrated(@{@"Math": math, @"Symbols": symbols}, nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable && value[@"Buttons"] == nil && [value[@"ImportedCompletion"][@"Result"] isEqual:@"unusable"],
		  [NSString stringWithFormat:@"migration: a file of other groups only: unusable, nothing taken %@", value]);
	// A custom button changed: taken.
	NSMutableArray *renamed = [Bundled[@"Customized"] mutableCopy];
	renamed[1] = @"\\mysection";
	NSDictionary *changedCustom = With(@"Customized", renamed);
	// The custom buttons: in so many words none; only unusable pairs; some usable; 17 pairs; renamed and empty.
	value = Migrated(With(@"Customized", @[]), nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultImported && [value[@"Custom"] isEqual:@[]], @"migration: Customized = () gives no custom buttons");
	value = Migrated(@{@"Customized": @[@42, @"x"]}, nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable && value[@"Custom"] == nil && [value[@"ImportedCompletion"][@"Result"] isEqual:@"unusable"], @"migration: only unusable pairs: unusable");
	value = Migrated(With(@"Customized", @[@42, @"x"]), nil, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable && value[@"Custom"] == nil && value[@"Buttons"] == nil,
		  @"migration: unusable pairs beside the other groups: unusable, as the other groups are not taken");
	NSMutableArray *pairs = [Bundled[@"Customized"] mutableCopy];
	pairs[0] = @7;
	value = Migrated(With(@"Customized", pairs), nil, &result, &store);
	NSArray *custom = [[store buttonsOfGroup:@"Customized"] valueForKey:@"identifier"];
	Check(custom.count == 11 && [custom[0] isEqual:@"Customized.1"], [NSString stringWithFormat:@"migration: the first pair unusable: the others keep their identifiers %@", custom]);
	NSMutableArray *seventeen = [NSMutableArray array];
	for (int i = 0; i < 17; i++) [seventeen addObjectsFromArray:@[[NSString stringWithFormat:@"T%d", i], [NSString stringWithFormat:@"\\c%d", i]]];
	Migrated(With(@"Customized", seventeen), nil, &result, &store);
	Check([store buttonsOfGroup:@"Customized"].count == 16 && [[store buttonsOfGroup:@"Customized"][15].explicitTitle isEqual:@"T15"], @"migration: 17 usable pairs: the first 16");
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
	Migrated(With(@"Customized", pairs), nil, &result, &store);
	TSLaTeXPanelButton *section = [store buttonWithIdentifier:@"Customized.0"], *subsection = [store buttonWithIdentifier:@"Customized.1"];
	TSLaTeXPanelFace *face = [store.catalog faceOfButton:section compiledTitle:nil language:nil];
	Check([face.title isEqual:@"Section"] && !face.enabled && [subsection.explicitTitle isEqual:@"Subsection"] && [[store buttonWithIdentifier:@"Customized.2"].explicitTitle isEqual:@"My title"]
		  && [store buttonWithIdentifier:@"Customized.3"].explicitTitle == nil && [store buttonsOfGroup:@"Customized"].count == 12,
		  @"migration: (Section, \"\") is a draft named Section; a title it came with over plain text stays; a new title stays; the odd one out is left");
	// A broken file: unusable, and the former choices taken.
	value = Migrated([@"not a property list" dataUsingEncoding:NSUTF8StringEncoding], shapes, &result, NULL);
	Check(result == TSLaTeXPanelMigrationResultUnusable && value[@"Buttons"][@"Math.6"] != nil, @"migration: a broken file is unusable; the former choices are taken");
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
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultImported && [[[store buttonWithIdentifier:@"Customized.0"].shapes.firstObject command] isEqual:@"\\mysection"],
		  @"migration: through a link that leads to the file again: imported");
	chmod([home stringByAppendingPathComponent:@"Library"].fileSystemRepresentation, 0);
	TSLaTeXPanelStore *locked = MakeStore([TSMemoryDefaults new], &home);
	chmod([home stringByAppendingPathComponent:@"Library"].fileSystemRepresentation, 0);
	Check([locked migrateIfNeeded] == TSLaTeXPanelMigrationResultUnreadable, @"migration: a folder that cannot be read: nothing recorded");
	chmod([home stringByAppendingPathComponent:@"Library"].fileSystemRepresentation, 0755);
	// Changes made in the settings come first.
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Math.0": @{@"Chosen": @"Math.0/hslash"}}});
	defaults.values[TSLaTeXPanelLegacyShapesKey] = shapes;
	store = MakeStore(defaults, &home);
	PutLegacy(home, With(@"Math", math));
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultSkipped
		  && [defaults.values[TSLaTeXPanelButtonsKey] isEqual:V(@{@"Buttons": @{@"Math.0": @{@"Chosen": @"Math.0/hslash"}}, @"ImportedCompletion": @{@"Result": @"skipped"}})]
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
	NSDictionary *theirs = V(@{@"Buttons": @{@"Math.0": @{@"Chosen": @"Math.0/hslash"}}, @"ImportedCompletion": @{@"Result": @"skipped"}});
	hooked.readsUntilChange = 2;
	hooked.change = ^(TSHookedDefaults *d) { d.values[TSLaTeXPanelButtonsKey] = theirs; };
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultNotNeeded && [hooked.values[TSLaTeXPanelButtonsKey] isEqual:theirs], @"migration: a record made meanwhile elsewhere is kept, nothing written");
	hooked = [TSHookedDefaults new];
	store = MakeStore(hooked, &home);
	PutLegacy(home, With(@"Math", math));
	hooked.readsUntilChange = 2;
	hooked.change = ^(TSHookedDefaults *d) { d.values[TSLaTeXPanelButtonsKey] = V(@{@"Buttons": @{@"Math.0": @{@"Chosen": @"Math.0/hslash"}}}); };
	Check([store migrateIfNeeded] == TSLaTeXPanelMigrationResultSkipped && hooked.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] == nil
		  && hooked.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.0"] != nil, @"migration: a change made meanwhile elsewhere wins; skipped");
	// A choice made when the migration could not read the file records skipped.
	defaults = [TSMemoryDefaults new];
	store = MakeStore(defaults, &home);
	[NSFileManager.defaultManager createDirectoryAtPath:[home stringByAppendingPathComponent:@"Library/TeXShop"] withIntermediateDirectories:YES attributes:nil error:NULL];
	[NSFileManager.defaultManager createSymbolicLinkAtPath:[home stringByAppendingPathComponent:@"Library/TeXShop/LatexPanel"] withDestinationPath:@"/nonexistent" error:NULL];
	[store migrateIfNeeded];
	[store chooseShape:@"Math.6/varnothing" ofButton:@"Math.6"];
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
	NSDictionary *a = V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"\\A"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\B"}]}}});
	TSLaTeXPanelStore *store = StoreWith(a, &defaults);
	Check([Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\A", @"\\varnothing"])], @"hidden: the first element of a shape is shown");
	TSLaTeXPanelStoreWrite *write = [store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithCommand:@"\\emptyset" ofShape:@"Math.6/emptyset"]];
	Check([Raw(defaults, @"Math.6") isEqual:(@[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\B"}])]
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"hidden (a): the first element set back keeps its ID before the repeat %@", Raw(defaults, @"Math.6")]);
	Check([Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])], @"hidden (a): read again, the same");
	NSString *exported = [[NSString alloc] initWithData:[store exportedDataWithProblems:NULL] encoding:NSUTF8StringEncoding];
	Check([exported containsString:@"\\B"], @"hidden (a): the repeat is exported as it is");
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check([Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\A", @"\\varnothing"])], @"hidden (a): undo shows the command changed");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check([Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])] && [Raw(defaults, @"Math.6") count] == 2, @"hidden (a): redo, the first one again");

	// An unknown element between two changed shapes: the first set back keeps its ID and the unknown one its place.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"\\A"}, @{@"ID": @"X.1/x"}, @{@"ID": @"Math.6/varnothing", @"Command": @"\\B"}]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithCommand:@"\\emptyset" ofShape:@"Math.6/emptyset"]];
	Check([Raw(defaults, @"Math.6") isEqual:(@[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"X.1/x"}, @{@"ID": @"Math.6/varnothing", @"Command": @"\\B"}])]
		  && [[MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"].displayedShape.command isEqual:@"\\emptyset"],
		  [NSString stringWithFormat:@"hidden: a shape set back before an unknown element keeps its ID and the order %@", Raw(defaults, @"Math.6")]);

	// (b) Moving: the elements not shown go to the end in their order, here and in Shapes.
	NSDictionary *p = @{@"ID": @"Customized.0", @"Title": @"P"}, *hiddenP = @{@"ID": @"Customized.0", @"Title": @"other"}, *q = @{@"ID": @"Customized.1"};
	store = StoreWith(V(@{@"Custom": @[p, hiddenP, q]}), &defaults);
	NSArray<TSLaTeXPanelButton *> *shown = [store buttonsOfGroup:@"Customized"];
	[store setCustomButtons:@[shown[1], shown[0]]];
	Check([Raw(defaults, nil) isEqual:(@[q, p, hiddenP])], [NSString stringWithFormat:@"hidden (b): P moved after Q, its repeat after it %@", Raw(defaults, nil)]);
	NSDictionary *x = @{@"ID": @"Future.1", @"Data": @1};
	store = StoreWith(V(@{@"Custom": @[p, x, q]}), &defaults);
	shown = [store buttonsOfGroup:@"Customized"];
	write = [store setCustomButtons:@[shown[1], shown[0]]];
	Check([Raw(defaults, nil) isEqual:(@[q, p, x])], [NSString stringWithFormat:@"hidden (b): P moved after Q, the unknown X at the end %@", Raw(defaults, nil)]);
	undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check([Raw(defaults, nil) isEqual:(@[p, x, q])], @"hidden (b): undo, P X Q");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check([Raw(defaults, nil) isEqual:(@[q, p, x])] && [[[MakeStore(defaults, NULL) buttonsOfGroup:@"Customized"] valueForKey:@"identifier"] isEqual:(@[@"Customized.1", @"Customized.0"])],
		  @"hidden (b): redo, Q P X, and read again");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"\\A"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\B"}, @{@"ID": @"Math.6/varnothing", @"Command": @"\\C"}]}}}), &defaults);
	TSLaTeXPanelButton *math6 = [store buttonWithIdentifier:@"Math.6"];
	[store updateButton:[math6 buttonWithShapes:@[math6.shapes[1], math6.shapes[0]]]];
	Check([Raw(defaults, @"Math.6") isEqual:(@[@{@"ID": @"Math.6/varnothing", @"Command": @"\\C"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\A"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\B"}])],
		  [NSString stringWithFormat:@"hidden (b): shapes moved, the repeat after them %@", Raw(defaults, @"Math.6")]);

	// (c) Reset Button of P shown and changed: in its place, the repeat second still.
	store = StoreWith(V(@{@"Custom": @[p, hiddenP, q]}), &defaults);
	[store resetButton:@"Customized.0"];
	Check([Raw(defaults, nil) isEqual:(@[@{@"ID": @"Customized.0"}, hiddenP, q])], [NSString stringWithFormat:@"hidden (c): reset in its place %@", Raw(defaults, nil)]);
	// The twelve as they came and a repeat at the end: Custom stays, through undo and redo.
	NSMutableArray *twelve = [NSMutableArray array];
	for (int i = 0; i < 12; i++) [twelve addObject:@{@"ID": [NSString stringWithFormat:@"Customized.%d", i]}];
	twelve[0] = @{@"ID": @"Customized.0", @"Title": @"T"};
	[twelve addObject:@{@"ID": @"Customized.0", @"Title": @"second"}];
	store = StoreWith(V(@{@"Custom": twelve}), &defaults);
	write = [store resetButton:@"Customized.0"];
	Check([Raw(defaults, nil) count] == 13 && [Raw(defaults, nil)[0] isEqual:@{@"ID": @"Customized.0"}] && [[Raw(defaults, nil) lastObject] isEqual:(@{@"ID": @"Customized.0", @"Title": @"second"})],
		  @"hidden: Custom with a repeat is kept when the twelve are as they came");
	undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check([[Raw(defaults, nil) lastObject] isEqual:(@{@"ID": @"Customized.0", @"Title": @"second"})] && [[MakeStore(defaults, NULL) buttonWithIdentifier:@"Customized.0"] isEqual:[Catalog defaultButtonWithIdentifier:@"Customized.0"]],
		  @"hidden: the repeat stays through undo, redo and reading again");

	// Adding and duplicating: the new element goes where it is put (a copy right after its original) first; the
	// elements not shown after it move one place on, keeping their order among the elements shown (§2.3).
	store = StoreWith(V(@{@"Custom": @[p, hiddenP, q]}), &defaults);
	TSLaTeXPanelButton *copy = nil;
	[store duplicateCustomButton:@"Customized.0" copy:&copy];
	NSArray *custom = Raw(defaults, nil);
	Check(custom.count == 4 && [custom[0] isEqual:p] && TSLaTeXPanelIdentifiersMatch(custom[1][@"ID"], copy.identifier) && [custom[2] isEqual:hiddenP] && [custom[3] isEqual:q],
		  [NSString stringWithFormat:@"hidden: a copy right after its button, the repeat moved one place on, before Q still %@", custom]);
	store = StoreWith(a, &defaults);
	math6 = [store buttonWithIdentifier:@"Math.6"];
	TSLaTeXPanelShape *added = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"u:00000000-0000-0000-0000-0000000000E1" command:@"\\A" defaultCommand:nil pictureName:nil];
	[store updateButton:[math6 buttonWithShapes:@[math6.shapes[0], added, math6.shapes[1]]]];
	Check([Raw(defaults, @"Math.6") isEqual:(@[@{@"ID": @"Math.6/emptyset", @"Command": @"\\A"}, @{@"ID": added.identifier, @"Command": @"\\A"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\B"}])],
		  [NSString stringWithFormat:@"hidden: a shape duplicated right after it, the repeat moved one place on, still after them %@", Raw(defaults, @"Math.6")]);

	// Deleting: every element of the identifier goes.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/emptyset", @"Command": @42}, @{@"ID": @"Math.6/varnothing", @"Command": @"\\C"}]}}}), &defaults);
	[store removeShape:@"Math.6/emptyset" ofButton:@"Math.6"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] isEqual:(@{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"\\C"}], @"Removed": @[@"Math.6/emptyset"]})]
		  && TSLaTeXPanelCheckValue(defaults.values[TSLaTeXPanelButtonsKey], Catalog, NULL) == TSLaTeXPanelFileKindCurrent,
		  [NSString stringWithFormat:@"hidden: deleting a shape deletes its repeats %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"]]);

	// Reset Button: what the button shows goes back, a repeat of a shape it came with stays (only Reset All puts it right).
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @42}], @"Chosen": @5, @"Title": @"x"}}}), &defaults);
	Check([Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])], @"hidden: a first element whose command is not text shows what the shape came with");
	Check([store resetButton:@"Math.6"] == nil, @"hidden: Reset Button that loses unknown items is not written without asking");
	NSUInteger lost = 0;
	ResetAsked(store, @"Math.6", &lost);
	Check(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil && lost == 3, [NSString stringWithFormat:@"hidden: Reset Button puts right what the button shows, asked (%lu)", (unsigned long)lost]);
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"\\A"}, @{@"ID": @"Math.6/emptyset", @"Command": @42}, @{@"ID": @"u:00000000-0000-0000-0000-0000000000E2", @"Command": @"\\u"}],
		@"Removed": @[@"Math.6/varnothing"], @"Chosen": @"Math.6/emptyset"}}}), &defaults);
	[store resetButton:@"Math.6"];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] isEqual:(@{@"Shapes": @[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/emptyset", @"Command": @42}]})]
		  && [[store buttonWithIdentifier:@"Math.6"] isEqual:[Catalog defaultButtonWithIdentifier:@"Math.6"]],
		  [NSString stringWithFormat:@"hidden: Reset Button leaves the repeat after the shape set back %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"]]);

	// Every shape removed, an empty command of the first hidden: changed, it is written over that element.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @""}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\B"}], @"Removed": @[@"Math.6/emptyset", @"Math.6/varnothing"]}}}), &defaults);
	Check([Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:@[@"\\emptyset"]], @"rescue: the first shape it came with, as it came");
	[store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithCommand:@"\\x" ofShape:@"Math.6/emptyset"]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] isEqual:(@{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"\\x"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\B"}], @"Removed": @[@"Math.6/varnothing"]})]
		  && [[MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"].displayedShape.command isEqual:@"\\x"],
		  [NSString stringWithFormat:@"rescue: the shape shown is written over its hidden element %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"]]);
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @""}], @"Removed": @[@"Math.6/emptyset", @"Math.6/varnothing"]}}}), &defaults);
	math6 = [store buttonWithIdentifier:@"Math.6"];
	TSLaTeXPanelShape *draft = [[TSLaTeXPanelShape alloc] initWithIdentifier:@"u:00000000-0000-0000-0000-0000000000E3" command:@"" defaultCommand:nil pictureName:nil];
	[store updateButton:[math6 buttonWithShapes:@[math6.shapes[0], draft]]];
	Check([[MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"].displayedShape.command isEqual:@"\\emptyset"], @"rescue: an empty shape added keeps the first one, which inserts");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Removed": @[@"Math.6/emptyset", @"Math.6/varnothing"]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithChosenShapeIdentifier:@"Math.6/emptyset"]];
	Check([defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"] isEqual:(@{@"Removed": @[@"Math.6/varnothing"], @"Chosen": @"Math.6/emptyset"})],
		  [NSString stringWithFormat:@"rescue: choosing the shape shown brings it out of Removed %@", defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"]]);
}

static TSLaTeXPanelCatalog *CatalogChangedAt(NSString *identifier, void (^change)(NSMutableArray *shapes))
{
	NSMutableDictionary *plist = [[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:[Work stringByAppendingPathComponent:@"../DefaultButtons.plist"]]
		options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL] mutableCopy];
	for (NSMutableDictionary *group in plist[@"Groups"])
		for (NSMutableDictionary *entry in group[@"Buttons"])
			if ([entry[@"ID"] isEqual:identifier])
				change(entry[@"Shapes"]);
	return [[TSLaTeXPanelCatalog alloc] initWithPropertyList:plist];
}

static TSLaTeXPanelCatalog *CatalogChanged(void (^change)(NSMutableArray *shapes))
{
	return CatalogChangedAt(@"Math.6", change);
}

// The former numbers of the shapes, by the catalog's fixed table: in this catalog, one whose shapes are in another
// order, and one without the shape the former versions numbered 0.
static void CheckFormerNumbers(void)
{
	Check([[Catalog legacyShapeOfButton:@"Symbols.44" number:2] isEqual:@"Symbols.44/leqq"] && [Catalog legacyShapeOfButton:@"Symbols.44" number:3] == nil
		  && [[Catalog legacyShapeOfButton:@"Customized.3" number:0] isEqual:@"Customized.3/0"] && [Catalog legacyShapeOfButton:@"Math.1" number:0] == nil
		  && [[Catalog legacyShapeOfButton:@"Math.6" number:0] isEqual:@"Math.6/emptyset"], @"catalog: the former numbers of the shapes, for the custom buttons and the keys of LaTeXPanelShapes only");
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
	Check([value[@"Buttons"] isEqual:(@{@"Symbols.44": @{@"Chosen": @"Symbols.44/leqq"}})], @"former numbers: leqslant = 2 is \\leqq");
	for (id shapes in @[@{@"leqslant": @0}, @{@"leqslant": @99}, @{@"unknown": @1}, @{@"leqslant": @-1}, @{@"leqslant": @"2"}, @{@"leqslant": @YES}, @"not a dictionary"]) {
		value = migrate(Catalog, nil, shapes, &store);
		Check(value[@"Buttons"] == nil && [value[@"ImportedCompletion"][@"Result"] isEqual:@"none"], [NSString stringWithFormat:@"former numbers: %@ keeps nothing", shapes]);
	}
	// Only the custom buttons are taken from completion.plist: a changed command goes into the shape numbered 0.
	NSMutableArray *math = [Bundled[@"Math"] mutableCopy];
	math[6] = @"\\myempty";
	NSMutableArray *custom = [Bundled[@"Customized"] mutableCopy];
	custom[1] = @"\\myempty";
	NSMutableDictionary *completion = [Bundled mutableCopy];
	completion[@"Math"] = math;
	completion[@"Customized"] = custom;
	value = migrate(Catalog, completion, nil, &store);
	Check(value[@"Buttons"] == nil && [[store buttonWithIdentifier:@"Customized.0"].shapes.firstObject.identifier isEqual:@"Customized.0/0"]
		  && [[store buttonWithIdentifier:@"Customized.0"].displayedShape.command isEqual:@"\\myempty"] && [[store buttonWithIdentifier:@"Math.6"].displayedShape.command isEqual:@"\\emptyset"],
		  [NSString stringWithFormat:@"former numbers: the custom command into the shape numbered 0, Math not taken %@", value]);
	// A catalog with varnothing first: the shape the former versions inserted (number 0 or none) stays chosen.
	TSLaTeXPanelCatalog *reordered = CatalogChanged(^(NSMutableArray *shapes) { [shapes exchangeObjectAtIndex:0 withObjectAtIndex:1]; });
	for (id shapes in @[[NSNull null], @{@"emptyset": @0}]) {
		value = migrate(reordered, completion, shapes == [NSNull null] ? nil : shapes, &store);
		TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Math.6"];
		Check([value[@"Buttons"][@"Math.6"] isEqual:@{@"Chosen": @"Math.6/emptyset"}] && [button.displayedShape.command isEqual:@"\\emptyset"]
			  && [[button shapeWithIdentifier:@"Math.6/varnothing"].command isEqual:@"\\varnothing"],
			  [NSString stringWithFormat:@"former numbers: shapes in another order, %@: emptyset chosen %@", shapes, value[@"Buttons"][@"Math.6"]]);
	}
	value = migrate(reordered, completion, @{@"emptyset": @1}, &store);
	Check([value[@"Buttons"][@"Math.6"][@"Chosen"] isEqual:@"Math.6/varnothing"] && [[store buttonWithIdentifier:@"Math.6"].displayedShape.command isEqual:@"\\varnothing"]
		  && [[[store buttonWithIdentifier:@"Math.6"] shapeWithIdentifier:@"Math.6/emptyset"].command isEqual:@"\\emptyset"], @"former numbers: shapes in another order, emptyset = 1 is varnothing");
	value = migrate(reordered, nil, nil, &store);
	Check([value[@"Buttons"][@"Math.6"] isEqual:@{@"Chosen": @"Math.6/emptyset"}] && [value[@"ImportedCompletion"][@"Result"] isEqual:@"none"],
		  @"former numbers: shapes in another order, no file: the shape the former versions inserted is chosen");
	// A catalog without the shape numbered 0 of a custom button: the command as a shape of the user's, first.
	TSLaTeXPanelCatalog *renumbered = CatalogChangedAt(@"Customized.0", ^(NSMutableArray *shapes) { shapes[0][@"ID"] = @"Customized.0/later"; });
	value = migrate(renumbered, completion, nil, &store);
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Customized.0"];
	Check(button.shapes.count == 2 && TSLaTeXPanelIsUserIdentifier(button.shapes[0].identifier) && [button.displayedShape.command isEqual:@"\\myempty"]
		  && [button.shapes[1].identifier isEqual:@"Customized.0/later"], [NSString stringWithFormat:@"former numbers: the shape numbered 0 gone: a shape of the user's first %@", button.shapes]);
	TSLaTeXPanelCatalog *dropped = CatalogChanged(^(NSMutableArray *shapes) { [shapes removeObjectAtIndex:0]; });
	value = migrate(dropped, nil, @{@"emptyset": @1}, &store);
	Check([value[@"Buttons"][@"Math.6"] isEqual:@{@"Chosen": @"Math.6/varnothing"}], @"former numbers: a positive number whose shape is here is kept");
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
	Check([store chooseShape:@"Math.6/varnothing" ofButton:@"Math.6"] == TSLaTeXPanelChoiceNotSaved
		  && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], @{@"Version": @YES}), @"kinds: a choice over Version true writes nothing");
	store = StoreWith(@{@"Version": @1}, &defaults);
	defaults.values[TSLaTeXPanelButtonsKey] = @{@"Version": @1.0};
	Check([store takeInStoredValue] && store.readOnly, @"kinds: Version 1 become 1.0 is taken in, and read only");
	store = StoreWith(V(@{@"Later": @1}), &defaults);
	defaults.values[TSLaTeXPanelButtonsKey] = V(@{@"Later": @YES});
	Check([store takeInStoredValue], @"kinds: a value inside that changes only its kind is taken in");
	[store chooseShape:@"Math.6/varnothing" ofButton:@"Math.6"];
	Check(TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey][@"Later"], @YES), @"kinds: and kept as it now is");
	// Undo writes back only over the value it wrote, kind for kind.
	store = StoreWith(nil, &defaults);
	TSLaTeXPanelStoreWrite *write = [store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithChosenShapeIdentifier:@"Math.6/varnothing"]];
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

	// 02: the other custom buttons keep their elements as they are.
	NSArray *custom = @[@{@"ID": @"Customized.0", @"Shapes": @42}, @{@"ID": @"Customized.1"}];
	store = StoreWith(V(@{@"Custom": custom}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Customized.1"] buttonWithExplicitTitle:@"Name"]];
	NSArray *now = defaults.values[TSLaTeXPanelButtonsKey][@"Custom"];
	Check(TSLaTeXPanelPropertyListsEqual(now[0], custom[0]) && TSLaTeXPanelPropertyListsEqual(now[1], (@{@"ID": @"Customized.1", @"Title": @"Name"})),
		  [NSString stringWithFormat:@"kept: naming the second custom button keeps the first as it is %@", now]);
	TSLaTeXPanelButton *added = [[TSLaTeXPanelButton alloc] initWithIdentifier:User(1) group:@"Customized" explicitTitle:@"New"
		shapes:@[[[TSLaTeXPanelShape alloc] initWithIdentifier:User(2) command:@"\\new" defaultCommand:nil pictureName:nil]] chosenShapeIdentifier:nil];
	NSMutableArray *buttons = [[store buttonsOfGroup:@"Customized"] mutableCopy];
	[buttons addObject:added];
	[store setCustomButtons:buttons];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Custom"];
	Check(now.count == 3 && TSLaTeXPanelPropertyListsEqual(now[0], custom[0]), [NSString stringWithFormat:@"kept: adding a button keeps the first as it is %@", now]);
	[buttons removeObjectAtIndex:1];
	[store setCustomButtons:buttons];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Custom"];
	Check(now.count == 2 && TSLaTeXPanelPropertyListsEqual(now[0], custom[0]), [NSString stringWithFormat:@"kept: deleting a button keeps the first as it is %@", now]);
	// And the other shapes of a button theirs.
	NSDictionary *odd = @{@"ID": @"Math.6/emptyset", @"Command": @42};
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[odd]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithCommand:@"\\none" ofShape:@"Math.6/varnothing"]];
	NSArray *shapes = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"][@"Shapes"];
	Check(shapes.count == 2 && TSLaTeXPanelPropertyListsEqual(shapes[0], odd) && TSLaTeXPanelPropertyListsEqual(shapes[1], (@{@"ID": @"Math.6/varnothing", @"Command": @"\\none"})),
		  [NSString stringWithFormat:@"kept: changing one shape keeps the element of another as it is %@", shapes]);

	// 03 ①: moving a shape not listed before one listed, after a shape this version does not know.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/X"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\e"}]}}}), &defaults);
	TSLaTeXPanelButton *math6 = [store buttonWithIdentifier:@"Math.6"];
	[store updateButton:[math6 buttonWithShapes:@[math6.shapes[1], math6.shapes[0]]]];
	shapes = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"][@"Shapes"];
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Math.6/varnothing"}, @{@"ID": @"Math.6/emptyset", @"Command": @"\\e"}, @{@"ID": @"Math.6/X"}])),
		  [NSString stringWithFormat:@"hidden: moved by the order shown, the shape not known follows %@", shapes]);
	// ②: the shape rescued keeps what its element has but its command.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Removed": @[@"Math.6/emptyset", @"Math.6/varnothing"], @"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Extra": @"keep"}]}}}), &defaults);
	[store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithCommand:@"new" ofShape:@"Math.6/emptyset"]];
	NSDictionary *entry = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"];
	Check(TSLaTeXPanelPropertyListsEqual(entry, (@{@"Removed": @[@"Math.6/varnothing"], @"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"new", @"Extra": @"keep"}]})),
		  [NSString stringWithFormat:@"hidden: the element rescued keeps Extra %@", entry]);
	// ③: Reset Button of a custom button TeXShop comes with keeps the later elements of its shape.
	custom = @[@{@"ID": @"Customized.0", @"Shapes": @[@{@"ID": @"Customized.0/0", @"Command": @"\\x"}, @{@"ID": @"Customized.0/0", @"Command": @42}]}];
	store = StoreWith(V(@{@"Custom": custom}), &defaults);
	[store resetButton:@"Customized.0"];
	now = defaults.values[TSLaTeXPanelButtonsKey][@"Custom"];
	NSArray *problems = nil;
	Check(TSLaTeXPanelPropertyListsEqual(now, (@[@{@"ID": @"Customized.0", @"Shapes": @[@{@"ID": @"Customized.0/0"}, @{@"ID": @"Customized.0/0", @"Command": @42}]}]))
		  && [store exportedDataWithProblems:&problems] == nil && problems.count == 1,
		  [NSString stringWithFormat:@"hidden: Reset Button of Customized.0 keeps its later element, which Export still finds %@ %@", now, problems]);
}

static void CheckAdviceAndLosses(void)
{
	// 04 ①: a duplicate of a shape removed is not shown: only Reset All puts it right.
	NSArray *problems = nil, *repairs = nil;
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Removed": @[@"Math.6/emptyset"], @"Shapes": @[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/emptyset", @"Command": @42}]}}}), NULL);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:@[@(TSLaTeXPanelRepairResetAll)]],
		  [NSString stringWithFormat:@"advice: a duplicate of a removed shape is put right by Reset All %@ %@", problems, repairs]);
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Removed": @[@"Math.6/emptyset"], @"Shapes": @[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/emptyset", @"Command": @42}, @{@"ID": User(3), @"Command": @"\\m"}]}}}), NULL);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:@[@(TSLaTeXPanelRepairResetAll)]],
		  [NSString stringWithFormat:@"advice: with two shapes shown, a duplicate of a removed one is still put right by Reset All %@ %@", problems, repairs]);
	// ②: past the first 30, deleting down to 30 comes first.
	NSMutableArray *custom = [NSMutableArray array];
	for (NSUInteger i = 0; i < 30; i++)
		[custom addObject:@{@"ID": User(100 + i), @"Shapes": @[@{@"ID": User(200 + i), @"Command": @"x"}]}];
	[custom addObject:@{@"ID": @"Customized.0", @"Shapes": @42}];
	store = StoreWith(V(@{@"Custom": custom}), NULL);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && problems.count == 2
		  && [repairs isEqual:(@[@(TSLaTeXPanelRepairDeleteToLimit), @(TSLaTeXPanelRepairDeleteToLimit)])],
		  [NSString stringWithFormat:@"advice: the 31st button is put right by deleting down to 30 first %@ %@", problems, repairs]);

	// 05: a key inside a known shape, and the kind of a value, are what Reset All loses.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"FutureStyle": @"keep"}]}}}), NULL);
	Check([store replacementResettingAll].lostUnknownItemCount == 1, @"losses: a key inside a shape TeXShop comes with is lost by Reset All");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @42}], @"Data": @1}}}), NULL);
	TSLaTeXPanelReplacement *replacement = [store replacementImporting:V(@{@"Buttons": @{@"Math.6": @{@"Data": @YES}}}) kind:NULL problems:NULL];
	Check(replacement.lostUnknownItemCount == 2, [NSString stringWithFormat:@"losses: a command not text, and a value that becomes another kind, are lost (%lu)", (unsigned long)replacement.lostUnknownItemCount]);
	replacement = [store replacementImporting:V(@{@"Buttons": @{@"Math.6": @{@"Data": @1}}}) kind:NULL problems:NULL];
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
	NSDictionary *future = @{@"ID": @"Math.6/Future", @"Extra": @"keep"};
	TSLaTeXPanelStore *store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"changed"}, future, @{@"ID": @"Math.6/varnothing"}]}}}), &defaults);
	[store resetButton:@"Math.6"];
	NSDictionary *entry = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"];
	Check(TSLaTeXPanelPropertyListsEqual(entry, (@{@"Shapes": @[@{@"ID": @"Math.6/emptyset"}, future]})) && [[store buttonWithIdentifier:@"Math.6"] isEqual:[Catalog defaultButtonWithIdentifier:@"Math.6"]],
		  [NSString stringWithFormat:@"second 01: Reset Button keeps an unknown shape in its place (fourth 02) %@", entry]);
	// The unknown shape before the shapes it came with, and they in another order: set back, the unknown one kept.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[future, @{@"ID": @"Math.6/varnothing", @"Command": @"\\v"}, @{@"ID": @"Math.6/emptyset"}], @"Chosen": @"Math.6/Other",
		@"Removed": @[@"Math.6/varnothing", @"Math.6/Gone"], @"Later": @YES}}}), &defaults);
	ResetAsked(store, @"Math.6", NULL);
	entry = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"];
	Check(TSLaTeXPanelPropertyListsEqual(entry, (@{@"Shapes": @[future], @"Removed": @[@"Math.6/Gone"], @"Later": @YES}))
		  && [[store buttonWithIdentifier:@"Math.6"] isEqual:[Catalog defaultButtonWithIdentifier:@"Math.6"]],
		  [NSString stringWithFormat:@"second 01: Reset Button keeps an unknown removed shape and key, and the choice goes back %@", entry]);
	// A key inside a shape set back stays; a shape of the user's goes with its repeats, which are asked for first (third 01).
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"\\e", @"Style": @"keep"}, @{@"ID": User(7), @"Command": @"\\u"}, @{@"ID": User(7), @"Command": @42}]}}}), &defaults);
	NSDictionary *before = defaults.values[TSLaTeXPanelButtonsKey];
	Check([store resetButton:@"Math.6"] == nil && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], before),
		  @"third 01: Reset Button does not drop the repeat of a shape of the user's without asking");
	NSUInteger lost = 0;
	ResetAsked(store, @"Math.6", &lost);
	entry = defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"][@"Math.6"];
	Check(TSLaTeXPanelPropertyListsEqual(entry, (@{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Style": @"keep"}]})) && [[store buttonWithIdentifier:@"Math.6"] isEqual:[Catalog defaultButtonWithIdentifier:@"Math.6"]] && lost == 1,
		  [NSString stringWithFormat:@"second 01: Reset Button, asked, keeps a key inside a shape, drops a shape of the user's and its repeat (%lu) %@", (unsigned long)lost, entry]);
	// The custom button TeXShop comes with, with an unknown shape.
	NSDictionary *futureCustom = @{@"ID": @"Customized.0/Future", @"Extra": @"keep"};
	store = StoreWith(V(@{@"Custom": @[@{@"ID": @"Customized.0", @"Shapes": @[@{@"ID": @"Customized.0/0", @"Command": @"changed"}, futureCustom]}]}), &defaults);
	[store resetButton:@"Customized.0"];
	NSArray *custom = defaults.values[TSLaTeXPanelButtonsKey][@"Custom"];
	Check(TSLaTeXPanelPropertyListsEqual(custom, (@[@{@"ID": @"Customized.0", @"Shapes": @[@{@"ID": @"Customized.0/0"}, futureCustom]}])) && [[store buttonWithIdentifier:@"Customized.0"] isEqual:[Catalog defaultButtonWithIdentifier:@"Customized.0"]],
		  [NSString stringWithFormat:@"second 01: Reset Button of Customized.0 keeps an unknown shape %@", custom]);
	// The ID of the shape set back stays when a later element of it follows, also when a shape of the user's went before.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": User(8), @"Command": @"\\u"}, @{@"ID": @"Math.6/varnothing", @"Command": @"\\v"}, @{@"ID": @"Math.6/varnothing", @"Command": @"\\w"}]}}}), &defaults);
	[store resetButton:@"Math.6"];
	NSArray *shapes = Raw(defaults, @"Math.6");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/varnothing"}, @{@"ID": @"Math.6/varnothing", @"Command": @"\\w"}]))
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"second 01: a repeat does not come up in place of the shape set back %@", shapes]);

	// 02 ①: the first element looks as it came (its command is not text) and a repeat follows: set back to an ID alone.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @42}, @{@"ID": @"Math.6/emptyset"}]}}}), &defaults);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:@[@(TSLaTeXPanelRepairResetButton)]], [NSString stringWithFormat:@"second 02: Reset Button is advised %@ %@", problems, repairs]);
	ResetAsked(store, @"Math.6", NULL);
	shapes = Raw(defaults, @"Math.6");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/emptyset"}])) && [store exportedDataWithProblems:NULL] != nil,
		  [NSString stringWithFormat:@"second 02: Reset Button as advised makes it exportable %@", shapes]);
	// ②: a repeat of the 31st custom button: deleting down to 30 is advised, not deleting a button not shown.
	custom = [NSMutableArray array];
	for (NSUInteger i = 0; i < 31; i++)
		[(NSMutableArray *)custom addObject:@{@"ID": User(300 + i), @"Shapes": @[@{@"ID": User(400 + i), @"Command": @"x"}]}];
	[(NSMutableArray *)custom addObject:@{@"ID": User(330), @"Shapes": @42}];
	store = StoreWith(V(@{@"Custom": custom}), NULL);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && problems.count == 2
		  && [repairs isEqual:(@[@(TSLaTeXPanelRepairDeleteToLimit), @(TSLaTeXPanelRepairDeleteToLimit)])],
		  [NSString stringWithFormat:@"second 02: a repeat of the 31st button is put right by deleting down to 30 first %@ %@", problems, repairs]);
	// The repeat of a button among the first 30 is still put right by deleting it; that leaves 30, so only that is
	// advised (third 03), and once it is deleted the buttons can be exported.
	custom = [custom mutableCopy];
	((NSMutableArray *)custom)[31] = @{@"ID": User(300), @"Shapes": @42};
	store = StoreWith(V(@{@"Custom": custom}), &defaults);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:(@[@(TSLaTeXPanelRepairDeleteButton)])] && problems.count == 1,
		  [NSString stringWithFormat:@"third 03: a repeat of the first button is put right by deleting it, and only that is advised %@ %@", problems, repairs]);
	NSMutableArray *shownCustom = [[store buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
	[shownCustom removeObjectAtIndex:0];
	[store setCustomButtons:shownCustom];
	Check([store exportedDataWithProblems:&problems] != nil, [NSString stringWithFormat:@"third 03: deleted as advised, the buttons can be exported %@", problems]);

	// 03: a choice of a shape the button does not know is lost by Reset All.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Chosen": @"Math.6/Future"}}}), NULL);
	Check([store replacementResettingAll].lostUnknownItemCount == 1, [NSString stringWithFormat:@"second 03: an unknown choice is lost (%lu)", (unsigned long)[store replacementResettingAll].lostUnknownItemCount]);
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Chosen": @"Math.6/varnothing"}}, @"Custom": @[@{@"ID": User(9), @"Shapes": @[@{@"ID": User(10), @"Command": @"x"}], @"Chosen": User(11)}]}), NULL);
	Check([store replacementResettingAll].lostUnknownItemCount == 0, @"second 03: a choice of a known shape, or of the user's, is no unknown item");
	// A title, not text, of a button that is not custom: one item.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Title": @42}}}), NULL);
	Check([store replacementResettingAll].lostUnknownItemCount == 1, [NSString stringWithFormat:@"second 03: a title of Math.6 is counted once (%lu)", (unsigned long)[store replacementResettingAll].lostUnknownItemCount]);
}

// Third audit of the implementation: 01 Reset Button that removes what the button does not show asks first and keeps
// the stored value in the backups, 02 it keeps unknown shapes in their places.
static void CheckThirdAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	NSString *home = nil;
	// 01: a shape of the user's shown, and a repeat of it not shown with a key this version does not know.
	NSDictionary *value = V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset"}, @{@"ID": User(20), @"Command": @"\\u"},
		@{@"ID": User(20), @"Command": @"backup literal", @"FutureStyle": @"keep"}]}}});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = value;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	Check([store resetButton:@"Math.6"] == nil && TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey], value),
		  @"third 01: Reset Button does not drop a repeat it does not show without asking");
	TSLaTeXPanelReplacement *replacement = [store replacementResettingButton:@"Math.6"];
	Check(replacement != nil && replacement.lostUnknownItemCount == 1 && replacement.needsBackup && !replacement.isRecovery
		  && [replacement.buttonIdentifier isEqual:@"Math.6"],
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
		  && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil && [[store buttonWithIdentifier:@"Math.6"] isEqual:[Catalog defaultButtonWithIdentifier:@"Math.6"]]
		  && [Notices.origins isEqual:@[@(TSLaTeXPanelChangeOriginSettings)]],
		  [NSString stringWithFormat:@"third 01: confirmed, the value is in the backups first and the button is reset %@ %@", backup, defaults.values[TSLaTeXPanelButtonsKey]]);
	[NSNotificationCenter.defaultCenter removeObserver:Notices name:TSLaTeXPanelButtonsDidChangeNotification object:store];
	[store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"], value[@"Buttons"]), @"third 01: undo writes the buttons as they were");
	// A shape of the user's, a repeat of it with a key this version does not know, then an unknown shape: asked, kept in
	// the backups, and emptyset and varnothing take the places of the user's so that the unknown one stays third.
	NSDictionary *unknown = @{@"ID": @"Math.6/Future", @"FutureStyle": @"keep"};
	value = V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": User(25), @"Command": @"\\u"},
		@{@"ID": User(25), @"Command": @"backup literal", @"FutureStyle": @"keep"}, unknown]}}});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = value;
	store = MakeStore(defaults, &home);
	replacement = [store replacementResettingButton:@"Math.6"];
	Check([store resetButton:@"Math.6"] == nil && replacement.lostUnknownItemCount == 1 && replacement.needsBackup,
		  [NSString stringWithFormat:@"sixth 01: a shape of the user's before an unknown one, with a repeat, is asked for (%lu)", (unsigned long)replacement.lostUnknownItemCount]);
	backup = nil;
	Check([store commitReplacement:replacement backupURL:&backup write:&write] == TSLaTeXPanelCommitResultCommitted
		  && TSLaTeXPanelPropertyListsEqual([NSDictionary dictionaryWithContentsOfURL:backup], value)
		  && TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), (@[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/varnothing"}, unknown]))
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"sixth 01: confirmed, the value is in the backups and the unknown shape stays third %@", Raw(defaults, @"Math.6")]);
	[store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"], value[@"Buttons"]), @"sixth 01: undo writes the user's shapes back");
	// A repeat whose command is not text, of a custom button TeXShop comes with.
	value = V(@{@"Custom": @[@{@"ID": @"Customized.0", @"Shapes": @[@{@"ID": User(21), @"Command": @"\\u"}, @{@"ID": User(21), @"Command": @42}]}]});
	store = StoreWith(value, &defaults);
	replacement = [store replacementResettingButton:@"Customized.0"];
	Check([store resetButton:@"Customized.0"] == nil && replacement.lostUnknownItemCount == 1 && replacement.needsBackup,
		  [NSString stringWithFormat:@"third 01: a repeat whose command is not text, in Customized.0, is asked for (%lu)", (unsigned long)replacement.lostUnknownItemCount]);
	// A key of the button this version does not know that goes; a shape of the user's alone is no loss.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": User(22), @"Command": @"\\u", @"FutureStyle": @"x"}]}}}), &defaults);
	Check([store replacementResettingButton:@"Math.6"].lostUnknownItemCount == 1, @"third 01: a key inside a shape of the user's that goes is asked for");
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset", @"Command": @"\\e"}, @{@"ID": User(23), @"Command": @"\\u"}], @"Chosen": User(23)}}}), &defaults);
	replacement = [store replacementResettingButton:@"Math.6"];
	Check(replacement.lostUnknownItemCount == 0 && !replacement.needsBackup && replacement.lostChangeCount == 1, @"third 01: changes only: nothing to ask");
	Check([store resetButton:@"Math.6"] != nil && defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"] == nil, @"third 01: changes only: reset at once");

	// 02: a changed varnothing, an unknown shape, a changed emptyset, both with a key to keep: the unknown one stays second.
	NSDictionary *future = @{@"ID": @"Math.6/Future"};
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"\\v", @"Style": @"a"}, future,
		@{@"ID": @"Math.6/emptyset", @"Command": @"\\e", @"Style": @"b"}]}}}), &defaults);
	NSUInteger lost = 99;
	ResetAsked(store, @"Math.6", &lost);
	NSArray *shapes = Raw(defaults, @"Math.6");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Math.6/emptyset", @"Style": @"b"}, future, @{@"ID": @"Math.6/varnothing", @"Style": @"a"}]))
		  && lost == 0 && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"third 02: the unknown shape stays in its place, the shapes set back fill theirs in order (%lu) %@", (unsigned long)lost, shapes]);
	// With a shape of the user's among them, and with no key to keep.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Style": @"a"}, @{@"ID": User(24), @"Command": @"\\u"}, future,
		@{@"ID": @"Math.6/emptyset", @"Style": @"b"}]}}}), &defaults);
	[store resetButton:@"Math.6"];
	shapes = Raw(defaults, @"Math.6");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Math.6/emptyset", @"Style": @"b"}, @{@"ID": @"Math.6/varnothing", @"Style": @"a"}, future])),
		  [NSString stringWithFormat:@"third 02: a shape of the user's goes, varnothing takes its place, the unknown one keeps its own %@", shapes]);
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"\\v"}, future, @{@"ID": @"Math.6/emptyset", @"Command": @"\\e"}]}}}), &defaults);
	[store resetButton:@"Math.6"];
	shapes = Raw(defaults, @"Math.6");
	Check(TSLaTeXPanelPropertyListsEqual(shapes, (@[@{@"ID": @"Math.6/emptyset"}, future])) && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"third 02: with nothing else to keep, the shape before the unknown one keeps its ID so that it stays second %@", shapes]);
}

// Fourth audit of the implementation: 01 Reset Button never lets a repeat not shown come before the element of its
// shape, 02 a shape set back keeps its ID when an element not shown follows it.
static void CheckFourthAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	// 01: a changed varnothing, a repeat of it not shown, a changed emptyset. The places of varnothing and emptyset
	// cannot be refilled in the order they came with, as the repeat would come before varnothing.
	NSDictionary *repeat = @{@"ID": @"Math.6/varnothing", @"Command": @"hidden command", @"FutureStyle": @"keep"};
	NSDictionary *value = V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"changed V"}, repeat,
		@{@"ID": @"Math.6/emptyset", @"Command": @"changed E"}]}}});
	TSLaTeXPanelStore *store = StoreWith(value, &defaults);
	TSLaTeXPanelReplacement *replacement = [store replacementResettingButton:@"Math.6"];
	TSLaTeXPanelStoreWrite *write = [store resetButton:@"Math.6"];
	NSArray *raw = Raw(defaults, @"Math.6");
	TSLaTeXPanelButton *button = [store buttonWithIdentifier:@"Math.6"];
	Check(write != nil && replacement.lostUnknownItemCount == 0 && [Commands(button) isEqual:(@[@"\\emptyset", @"\\varnothing"])]
		  && [button.implicitShape.identifier isEqual:@"Math.6/emptyset"]
		  && TSLaTeXPanelPropertyListsEqual(raw, (@[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/varnothing"}, repeat])),
		  [NSString stringWithFormat:@"fourth 01: the shapes come as they came with and the repeat is kept after its shape (%lu) %@ %@",
		   (unsigned long)replacement.lostUnknownItemCount, raw, Commands(button)]);
	// The same with an unknown shape between them: every repeat still follows the element of its shape.
	NSDictionary *future = @{@"ID": @"Math.6/Future"};
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"changed V"}, future, repeat,
		@{@"ID": @"Math.6/emptyset", @"Command": @"changed E"}]}}}), &defaults);
	[store resetButton:@"Math.6"];
	raw = Raw(defaults, @"Math.6");
	NSUInteger first = [raw indexOfObject:@{@"ID": @"Math.6/varnothing"}];
	Check(first != NSNotFound && first < [raw indexOfObject:repeat] && [raw containsObject:future]
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"fourth 01: with an unknown shape too, varnothing comes before its repeat %@", raw]);
	// A repeat of emptyset that the places as they were keep behind it stays where it was.
	NSDictionary *repeatE = @{@"ID": @"Math.6/emptyset", @"Command": @"hidden E"};
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"changed V"},
		@{@"ID": @"Math.6/emptyset", @"Command": @"changed E"}, repeatE]}}}), &defaults);
	[store resetButton:@"Math.6"];
	raw = Raw(defaults, @"Math.6");
	Check(TSLaTeXPanelPropertyListsEqual(raw, (@[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/varnothing"}, repeatE]))
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"fourth 01: a repeat that follows both shapes stays last %@", raw]);

	// 02: with no key to keep, the unknown shape keeps its place wherever it is.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[future, @{@"ID": @"Math.6/varnothing", @"Command": @"\\v"},
		@{@"ID": @"Math.6/emptyset", @"Command": @"\\e"}]}}}), &defaults);
	[store resetButton:@"Math.6"];
	raw = Raw(defaults, @"Math.6");
	Check(TSLaTeXPanelPropertyListsEqual(raw, (@[future])), [NSString stringWithFormat:@"fourth 02: an unknown shape first stays first alone %@", raw]);
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"\\v"},
		@{@"ID": @"Math.6/emptyset", @"Command": @"\\e"}, future]}}}), &defaults);
	[store resetButton:@"Math.6"];
	raw = Raw(defaults, @"Math.6");
	Check(TSLaTeXPanelPropertyListsEqual(raw, (@[@{@"ID": @"Math.6/emptyset"}, @{@"ID": @"Math.6/varnothing"}, future]))
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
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
	NSDictionary *future = @{@"ID": @"Math.6/Future", @"FutureStyle": @"keep"};
	// 01: a changed varnothing, then Future. Reset: emptyset fills the place of varnothing, varnothing is read after.
	NSDictionary *value = V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/varnothing", @"Command": @"changed V"}, future]}}});
	TSLaTeXPanelStore *store = StoreWith(value, &defaults);
	TSLaTeXPanelStoreWrite *write = ResetAsked(store, @"Math.6", NULL);
	NSArray *expected = @[@{@"ID": @"Math.6/emptyset"}, future];
	Check(write != nil && TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), expected)
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])]
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"fifth 01: Reset keeps Future second, varnothing read after it %@", Raw(defaults, @"Math.6")]);
	NSString *exported = [[NSString alloc] initWithData:[store exportedDataWithProblems:NULL] encoding:NSUTF8StringEncoding];
	Check([exported containsString:@"Math.6/Future"], @"fifth 01: Future is exported");
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), value[@"Buttons"][@"Math.6"][@"Shapes"])
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"changed V", @"\\emptyset"])], @"fifth 01: undo, the list as it was");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), expected), @"fifth 01: redo, the list reset again");

	// 02: emptyset (an ID), Future, a changed varnothing; varnothing set back to its command. emptyset keeps its ID.
	value = V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"Math.6/emptyset"}, future, @{@"ID": @"Math.6/varnothing", @"Command": @"changed V"}]}}});
	store = StoreWith(value, &defaults);
	write = [store updateButton:[[store buttonWithIdentifier:@"Math.6"] buttonWithCommand:@"\\varnothing" ofShape:@"Math.6/varnothing"]];
	Check(write != nil && TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), expected)
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])]
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"fifth 02: saving keeps Future second, emptyset by its ID %@", Raw(defaults, @"Math.6")]);
	undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), value[@"Buttons"][@"Math.6"][@"Shapes"])
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"changed V"])], @"fifth 02: undo, the list as it was");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), expected), @"fifth 02: redo, the command set back again");

	// Every small list: the shapes of a button of two and of one of three listed in any order, changed, with no, one or
	// two unknown shapes and a repeat, anywhere. Saving one shape back to its command, and Reset Button, write the
	// shortest list that keeps every element not shown where it was, when there is one; else the shapes come first and
	// the elements not shown follow in their order. Read again, the button shows what it should.
	NSMutableArray<TSLaTeXPanelButton *> *buttons = [NSMutableArray arrayWithObject:[Catalog defaultButtonWithIdentifier:@"Math.6"]];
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
	NSDictionary *future = @{@"ID": @"Math.6/Future", @"FutureStyle": @"keep"};
	NSDictionary *value = V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[@{@"ID": @"u:00000000-0000-0000-0000-0000000000e1", @"Command": @"user"}, future]}}});
	TSLaTeXPanelStore *store = StoreWith(value, &defaults);
	NSUInteger lost = 99;
	TSLaTeXPanelStoreWrite *write = ResetAsked(store, @"Math.6", &lost);
	NSArray *expected = @[@{@"ID": @"Math.6/emptyset"}, future];
	Check(write != nil && lost == 0 && TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), expected)
		  && [Commands([store buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])]
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"sixth 01: emptyset takes the place of the user's shape and Future stays second (%lu) %@", (unsigned long)lost, Raw(defaults, @"Math.6")]);
	NSArray<NSString *> *problems = nil;
	NSString *exported = [[NSString alloc] initWithData:[store exportedDataWithProblems:&problems] ?: [NSData data] encoding:NSUTF8StringEncoding];
	Check([exported containsString:@"Math.6/Future"] && [problems count] == 0, [NSString stringWithFormat:@"sixth 01: Future is exported %@", problems]);
	TSLaTeXPanelStoreWrite *undo = [store restoreValue:write.previousValue expecting:write.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(defaults.values[TSLaTeXPanelButtonsKey][@"Buttons"], value[@"Buttons"]), @"sixth 01: undo, the user's shape is back");
	[store restoreValue:undo.previousValue expecting:undo.writtenValue];
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), expected), @"sixth 01: redo, reset again");
	// A user's shape after the unknown one leaves a place at the end only: Future stays first, alone.
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Shapes": @[future, @{@"ID": @"u:00000000-0000-0000-0000-0000000000e2", @"Command": @"user"}]}}}), &defaults);
	ResetAsked(store, @"Math.6", NULL);
	Check(TSLaTeXPanelPropertyListsEqual(Raw(defaults, @"Math.6"), (@[future]))
		  && [Commands([MakeStore(defaults, NULL) buttonWithIdentifier:@"Math.6"]) isEqual:(@[@"\\emptyset", @"\\varnothing"])],
		  [NSString stringWithFormat:@"sixth 01: a user's shape after Future: Future stays first %@", Raw(defaults, @"Math.6")]);
}

// Thirteenth audit of the implementation: 01 a repeat not shown of a shape of the user's in a button TeXShop comes
// with is put right by Reset Button, which takes it away with the shape, and Export advises that and not Reset All.
static void CheckThirteenthAudit(void)
{
	TSMemoryDefaults *defaults = nil;
	NSString *home = nil;
	NSString *repeated = @"u:00000000-0000-0000-0000-000000000003";
	NSDictionary *value = V(@{@"Buttons": @{
		@"Math.6": @{@"Removed": @[@"Math.6/emptyset", @"Math.6/varnothing"], @"Shapes": @[@{@"ID": repeated, @"Command": @"custom-one"}, @{@"ID": repeated, @"Command": @42}]},
		@"Symbols.10": @{@"Shapes": @[@{@"ID": @"Symbols.10/cdots", @"Command": @"\\cdotp"}]}}});
	defaults = [TSMemoryDefaults new];
	defaults.values[TSLaTeXPanelButtonsKey] = value;
	TSLaTeXPanelStore *store = MakeStore(defaults, &home);
	NSArray *problems = nil, *repairs = nil;
	Check([store buttonWithIdentifier:@"Math.6"].shapes.count == 1 && [store exportedDataWithProblems:&problems repairs:&repairs] == nil
		  && [problems isEqual:@[[NSString stringWithFormat:@"Buttons.Math.6.Shapes (%@)", repeated]]] && [repairs isEqual:@[@(TSLaTeXPanelRepairResetButton)]],
		  [NSString stringWithFormat:@"thirteenth 01: a repeat of the user's only shape shown is put right by Reset Button %@ %@", problems, repairs]);
	TSLaTeXPanelReplacement *replacement = [store replacementResettingButton:@"Math.6"];
	NSURL *backup = nil;
	Check(replacement != nil && replacement.needsBackup && [store commitReplacement:replacement backupURL:&backup write:NULL] == TSLaTeXPanelCommitResultCommitted
		  && TSLaTeXPanelPropertyListsEqual([NSDictionary dictionaryWithContentsOfURL:backup], value) && Backups(home).count == 1,
		  [NSString stringWithFormat:@"thirteenth 01: Reset Button as advised keeps the whole value in the backups %@", backup]);
	NSData *data = [store exportedDataWithProblems:&problems];
	NSDictionary *exported = data != nil ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
	Check(exported != nil && exported[@"Buttons"][@"Math.6"] == nil
		  && TSLaTeXPanelPropertyListsEqual(exported[@"Buttons"][@"Symbols.10"], value[@"Buttons"][@"Symbols.10"]),
		  [NSString stringWithFormat:@"thirteenth 01: then the buttons are exported with the change of Symbols.10 %@ %@", problems, exported]);
	// A later element of a shape the button came with stays after Reset Button: still Reset All (as advice 04 ①).
	store = StoreWith(V(@{@"Buttons": @{@"Math.6": @{@"Removed": @[@"Math.6/emptyset", @"Math.6/varnothing"],
		@"Shapes": @[@{@"ID": repeated, @"Command": @"custom-one"}, @{@"ID": @"Math.6/emptyset", @"Command": @"x"}, @{@"ID": @"Math.6/emptyset", @"Command": @42}]}}}), NULL);
	Check([store exportedDataWithProblems:&problems repairs:&repairs] == nil && [repairs isEqual:@[@(TSLaTeXPanelRepairResetAll)]],
		  [NSString stringWithFormat:@"thirteenth 01: a repeat of a shape TeXShop comes with that Reset Button keeps: Reset All %@ %@", problems, repairs]);
}

// The bracket keys of the first row of the Symbols page (tags 0-7): new identifiers, six shapes each that put the
// selection or the insertion point between the halves, pictures, names; tags 8 and 9 empty; the former first ten
// entries of Symbols no buttons (completion.plist is taken for the custom buttons only: CheckMigration).
static void CheckBracketKeys(void)
{
	NSArray<NSArray<NSString *> *> *halves = @[@[@"(", @")"], @[@"\\{", @"\\}"], @[@"[", @"]"], @[@"\\langle", @"\\rangle"],
		@[@"|", @"|"], @[@"\\|", @"\\|"], @[@"\\lfloor", @"\\rfloor"], @[@"\\lceil", @"\\rceil"]];
	NSArray<NSArray<NSString *> *> *sizes = @[@[@"plain", @"", @""], @[@"big", @"\\bigl", @"\\bigr"], @[@"Big", @"\\Bigl", @"\\Bigr"],
		@[@"bigg", @"\\biggl", @"\\biggr"], @[@"Bigg", @"\\Biggl", @"\\Biggr"], @[@"left", @"\\left", @"\\right"]];
	for (NSUInteger tag = 0; tag < 8; tag++) {
		NSString *identifier = [NSString stringWithFormat:@"Symbols.%lu", (unsigned long)(55 + tag)];
		TSLaTeXPanelButton *button = [Catalog defaultButtonWithIdentifier:identifier];
		BOOL ok = [[Catalog buttonIdentifierOfTag:(NSInteger)tag inGroup:@"Symbols"] isEqual:identifier] && [Catalog tagOfButton:identifier] == (NSInteger)tag
			&& [Catalog legacyShapeOfButton:identifier number:0] == nil && button.shapes.count == 6;
		NSMutableArray<NSString *> *names = [NSMutableArray array];
		for (NSUInteger i = 0; ok && i < 6; i++) {
			TSLaTeXPanelShape *shape = button.shapes[i];
			// A space after an opening that ends in a letter, so that a selected word does not join its name.
			NSString *space = [[NSCharacterSet letterCharacterSet] characterIsMember:[halves[tag][0] characterAtIndex:[halves[tag][0] length] - 1]] ? @" " : @"";
			NSString *command = [NSString stringWithFormat:@"%@%@%@#SEL##INS#%@%@", sizes[i][1], halves[tag][0], space, sizes[i][2], halves[tag][1]];
			NSString *picture = i == 0 ? [NSString stringWithFormat:@"s%lu", (unsigned long)(56 + tag)] : [NSString stringWithFormat:@"s%luv%lu", (unsigned long)(56 + tag), (unsigned long)(i + 1)];
			ok = [shape.identifier isEqual:[NSString stringWithFormat:@"%@/%@", identifier, sizes[i][0]]] && [shape.command isEqual:command]
				&& [shape.defaultCommand isEqual:command] && [shape.pictureName isEqual:picture];
			[names addObject:[button spokenNameOfShape:shape]];
		}
		// Each shape is named by its text without the marks, all different, so no place is added.
		ok = ok && [[NSSet setWithArray:names] count] == 6;
		for (NSUInteger i = 0; ok && i < 6; i++)
			ok = [names[i] isEqual:TSLaTeXPanelShapeName(button.shapes[i].command)] && ![names[i] containsString:@"#"];
		TSLaTeXPanelFace *face = [Catalog faceOfButton:button compiledTitle:nil language:nil];
		ok = ok && [face.pictureName isEqual:button.shapes[0].pictureName] && face.enabled
			&& [face.accessibilityLabel isEqual:TSLaTeXPanelPlainCommand(button.shapes[0].command)];
		Check(ok, [NSString stringWithFormat:@"brackets: %@ at tag %lu has the six shapes of %@ %@, their pictures and names %@", identifier, (unsigned long)tag, halves[tag][0], halves[tag][1], names]);
	}
	Check([[ShapeIDs([Catalog defaultButtonWithIdentifier:@"Symbols.55"]) componentsJoinedByString:@" "] isEqual:@"Symbols.55/plain Symbols.55/big Symbols.55/Big Symbols.55/bigg Symbols.55/Bigg Symbols.55/left"]
		  && [TSLaTeXPanelShapeName(@"\\bigl(#SEL##INS#\\bigr)") isEqual:@"\\bigl(\\bigr)"] && [TSLaTeXPanelShapeName(@"(#SEL##INS#)") isEqual:@"()"],
		  @"brackets: the identifiers of the shapes, and names such as () and \\bigl(\\bigr)");
	Check([Catalog buttonIdentifierOfTag:8 inGroup:@"Symbols"] == nil && [Catalog buttonIdentifierOfTag:9 inGroup:@"Symbols"] == nil
		  && [[Catalog buttonIdentifierOfTag:10 inGroup:@"Symbols"] isEqual:@"Symbols.10"]
		  && [ShapeIDs([Catalog defaultButtonWithIdentifier:@"Symbols.10"]) isEqual:(@[@"Symbols.10/cdots", @"Symbols.10/ldots"])],
		  @"brackets: tags 8 and 9 are empty, tag 10 is \\cdots as before");
	BOOL gone = YES;
	for (NSUInteger i = 0; i < 10; i++)
		gone = gone && [Catalog defaultButtonWithIdentifier:[NSString stringWithFormat:@"Symbols.%lu", (unsigned long)i]] == nil;
	Check(gone, @"brackets: the first ten entries of Symbols are no buttons");
	TSLaTeXPanelStore *store = StoreWith(nil, NULL);
	Check([[store buttonOfTag:1 inGroup:@"Symbols"].identifier isEqual:@"Symbols.56"] && [store buttonOfTag:8 inGroup:@"Symbols"] == nil,
		  @"brackets: the store has the keys at their tags and nothing at tag 8");
}

int main(int argc, char **argv)
{
	@autoreleasepool {
		if (argc < 4)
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
		if (failures) {
			fprintf(stderr, "%d of %d checks failed\n", failures, failures + passes);
			return 1;
		}
		printf("PASS: %d checks of the LaTeX Panel's catalog, titles, store, replacing, outside changes and the migration of completion.plist\n", passes);
	}
	return 0;
}
