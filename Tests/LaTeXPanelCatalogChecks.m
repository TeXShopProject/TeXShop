// The catalog of the LaTeX Panel's buttons as TSLaTeXPanelCatalog reads it, and the title rules of the catalog and the
// buttons: the groups and the rows of the panel, the matrices and their empty places, the shapes and what the catalog
// says of them (titles, descriptions, marks, NeedsSelection, aliases), the former versions' keys, the titles of the
// buttons and the names and descriptions of their shapes, by the examples of the specification.
// Usage: LaTeXPanelCatalogChecks <DefaultButtons.plist>
//        LaTeXPanelCatalogChecks <a catalog with Default> --defaults: the default shapes as the catalog reads them (§2.2):
//        each button's Default, implicit shape and first shape as JSON, a button of drafts only titled by its default
//        shape, and a catalog whose Default is not one of the button's own usable shapes not read.
//        LaTeXPanelCatalogChecks <a catalog> --faces <expected.json>: every shape of the JSON (those without a picture on
//        the pages of pictures, by run-latexpanel-catalog.py from the layout file): the cell of its button showing it, its
//        name in every language (the settings' list of shapes and VoiceOver), and the chevron only on a button of two
//        usable shapes or more, whose menus name it by its name (§3.4, §6).
#import <Cocoa/Cocoa.h>
#import "TSLaTeXPanelCatalog.h"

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

static TSLaTeXPanelCatalog *Catalog;
// What the version of the layout file has (EXPECTED of run-latexpanel-catalog.py, in TS_LATEXPANEL_EXPECTED).
static NSDictionary<NSString *, id> *Expected;


static TSLaTeXPanelButton *Button(NSString *identifier)
{
	return [Catalog defaultButtonWithIdentifier:identifier];
}

static TSLaTeXPanelShape *Shape(NSString *identifier)
{
	NSString *button = [Catalog buttonOfDefaultShape:identifier];
	return button != nil ? [Button(button) shapeWithIdentifier:identifier] : nil;
}

// A button of the user's with one shape.
static TSLaTeXPanelButton *UserButton(NSString *group, NSString *_Nullable title, NSString *command)
{
	TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:command defaultCommand:nil pictureName:nil];
	if (title != nil)
		shape = [shape shapeWithTitle:title];
	return [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:group shapes:@[shape] chosenShapeIdentifier:nil];
}

static NSString *Describe(id value)
{
	return [value description] ?: @"(nil)";
}

static void CheckGroups(void)
{
	NSArray *upper = @[@"Math", @"Greek", @"Symbols", @"ArrowsLogic", @"International"];
	NSArray *lower = @[@"Functions", @"Environments", @"Typeface", @"Customized"];
	Check([Catalog.groups isEqual:[upper arrayByAddingObjectsFromArray:lower]], [@"groups: in the order of the pages: " stringByAppendingString:Describe(Catalog.groups)]);
	Check([[Catalog groupsOfTier:TSLaTeXPanelTierUpper] isEqual:upper] && [[Catalog groupsOfTier:TSLaTeXPanelTierLower] isEqual:lower],
		  @"groups: Math, Greek, Symbols, Arrows & Logic and International above; Functions, Environments, Typeface and Customized below");
	Check([Catalog tierOfGroup:TSLaTeXPanelGroupArrowsLogic] == TSLaTeXPanelTierUpper && [Catalog tierOfGroup:TSLaTeXPanelGroupFunctions] == TSLaTeXPanelTierLower,
		  @"groups: the row of a group");
	NSDictionary<NSString *, NSArray<NSNumber *> *> *matrices = Expected[@"Matrices"];
	Check([matrices count] == 9, @"matrices: the columns and rows of the nine pages are expected");
	for (NSString *group in matrices) {
		NSInteger columns = [matrices[group][0] integerValue], rows = [matrices[group][1] integerValue];
		NSArray<NSNumber *> *tags = [Catalog tagsOfGroup:group];
		BOOL inOrder = (NSInteger)[tags count] == columns * rows;
		for (NSUInteger i = 0; inOrder && i < [tags count]; i++)
			inOrder = [tags[i] integerValue] == (NSInteger)i;
		Check([Catalog columnsOfGroup:group] == columns && [Catalog rowsOfGroup:group] == rows && inOrder,
			  [NSString stringWithFormat:@"matrices: %@ is %ld columns by %ld rows, tags from the top left row by row", group, (long)columns, (long)rows]);
	}
	// The empty places of the pages (the tags without a button TeXShop comes with).
	NSMutableDictionary<NSString *, NSIndexSet *> *empty = [NSMutableDictionary dictionary];
	NSDictionary<NSString *, NSArray<NSNumber *> *> *emptyExpected = Expected[@"Empty"];
	for (NSString *group in emptyExpected) {
		NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
		for (NSNumber *tag in emptyExpected[group])
			[set addIndex:[tag unsignedIntegerValue]];
		empty[group] = set;
	}
	NSUInteger buttons = 0, shapes = 0;
	for (NSString *group in Catalog.groups) {
		NSIndexSet *expected = empty[group];
		Check([[Catalog emptyTagsOfGroup:group] isEqual:expected], [NSString stringWithFormat:@"empty places: %@ has %@, not %@", group, Describe(expected), Describe([Catalog emptyTagsOfGroup:group])]);
		NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
		for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:group]) {
			buttons++;
			shapes += [button.shapes count];
			NSInteger tag = [Catalog tagOfButton:button.identifier];
			[used addIndex:(NSUInteger)tag];
			Check([button.identifier isEqual:[NSString stringWithFormat:@"%@.%ld", group, (long)tag]] && [button.group isEqual:group],
				  [NSString stringWithFormat:@"buttons: %@ is named by its group and tag", button.identifier]);
			Check([[Catalog buttonIdentifierOfTag:tag inGroup:group] isEqual:button.identifier], [NSString stringWithFormat:@"buttons: the cell of %@", button.identifier]);
			for (TSLaTeXPanelShape *shape in button.shapes)
				Check([shape.identifier hasPrefix:[button.identifier stringByAppendingString:@"/"]] && [[Catalog buttonOfDefaultShape:shape.identifier] isEqual:button.identifier]
					  && [shape isDefault] && [shape.command isEqual:shape.defaultCommand], [NSString stringWithFormat:@"shapes: %@ is a shape of %@", shape.identifier, button.identifier]);
		}
		{
			NSMutableIndexSet *all = [used mutableCopy];
			[all addIndexes:[Catalog emptyTagsOfGroup:group]];
			Check([all count] == [[Catalog tagsOfGroup:group] count] && [Catalog emptyTagsOfGroup:group].count + used.count == all.count,
				  [NSString stringWithFormat:@"empty places: %@ has a button or an empty place in each cell, never both", group]);
			Check([Catalog buttonIdentifierOfTag:(NSInteger)[[Catalog emptyTagsOfGroup:group] firstIndex] inGroup:group] == nil || [[Catalog emptyTagsOfGroup:group] count] == 0,
				  [NSString stringWithFormat:@"empty places: %@ has no button in an empty place", group]);
		}
	}
	Check(buttons == [Expected[@"Buttons"] unsignedIntegerValue] && shapes == [Expected[@"Shapes"] unsignedIntegerValue], [NSString stringWithFormat:@"catalog: %@ buttons and %@ shapes, not %lu and %lu", Expected[@"Buttons"], Expected[@"Shapes"], (unsigned long)buttons, (unsigned long)shapes]);
	Check([[Catalog titleOfGroup:@"ArrowsLogic" language:@"ja"] isEqual:@"矢印・論理"] && [[Catalog titleOfGroup:@"ArrowsLogic" language:nil] isEqual:@"Arrows & Logic"]
		  && [[Catalog titleOfGroup:@"Functions" language:@"ja"] isEqual:@"関数"] && [[Catalog titleOfGroup:@"Math" language:@"xx"] isEqual:[Catalog titleOfGroup:@"Math" language:nil]],
		  @"groups: the titles of the pages by language, Base for others");
	Check([Catalog.languages count] == 12 && [Catalog.languages containsObject:@"Base"] && [Catalog.languages containsObject:@"zh_CN"], @"catalog: the languages of the compiled panels");
	Check(NSEqualSizes([Catalog cellSizeOfGroup:@"Customized" language:nil], [Catalog cellSizeOfGroup:@"Functions" language:nil])
		  && NSEqualSizes([Catalog cellSizeOfGroup:@"ArrowsLogic" language:@"de"], [Catalog cellSizeOfGroup:@"Math" language:@"de"])
		  && [Catalog cellSizeOfGroup:@"Environments" language:nil].width > 0, @"catalog: the least cell sizes; Customized as Functions, Arrows & Logic as Math");
}

static void CheckShapes(void)
{
	// Commands, pictures and modes of the layout file's examples.
	Check([[Button(@"Symbols.52").shapes valueForKey:@"identifier"] isEqual:(@[@"Symbols.52/emptyset", @"Symbols.52/varnothing"])]
		  && [Shape(@"Symbols.52/emptyset").command isEqual:@"\\emptyset "] && [Shape(@"Symbols.12/leq").command isEqual:@"\\leq "],
		  @"shapes: Symbols.52 is ∅ with \\emptyset and \\varnothing; Symbols.12 ≤");
	Check([Shape(@"Environments.4/shape").command hasPrefix:@"\\["] && [Shape(@"Math.3/frac").command isEqual:@"\\frac{#SEL##INS#}{\u2022}"],
		  @"shapes: Environments.4 is \\[ \\], Math.3/frac has its mark");
	Check([Shape(@"Symbols.45/perp").pictureName isEqual:@"m16"] && Shape(@"Functions.0/sin").pictureName == nil && Shape(@"International.0/shape").pictureName == nil
		  && [Shape(@"Math.3/frac").pictureName isEqual:@"mn3"], @"shapes: the picture of a shape, the one it shares, none for words");
	Check([[Catalog modeOfButton:@"Environments.12"] isEqual:@"md"] && [[Catalog modeOfButton:@"Symbols.53"] isEqual:@"mt"] && [[Catalog modeOfButton:@"Math.0"] isEqual:@"m"],
		  @"shapes: the Mode of a button");
	// NeedsSelection only for the shapes that cannot be typeset without a selection (the environment of any name, and the
	// space of a given length).
	NSMutableArray<NSString *> *needing = [NSMutableArray array];
	NSMutableArray<NSString *> *aliased = [NSMutableArray array];
	for (NSString *group in Catalog.groups)
		for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:group])
			for (TSLaTeXPanelShape *shape in button.shapes) {
				if ([Catalog shapeIdentifierNeedsSelection:shape.identifier])
					[needing addObject:shape.identifier];
				if ([[Catalog aliasesOfShapeIdentifier:shape.identifier] count])
					[aliased addObject:shape.identifier];
			}
	Check([needing isEqual:Expected[@"NeedsSelection"]], [NSString stringWithFormat:@"NeedsSelection: only %@, not %@", Describe(Expected[@"NeedsSelection"]), Describe(needing)]);
	Check([aliased count] == [Expected[@"Aliased"] unsignedIntegerValue] && [[Catalog aliasesOfShapeIdentifier:@"ArrowsLogic.0/to"] isEqual:@[@"\\rightarrow"]]
		  && [[Catalog aliasesOfShapeIdentifier:@"ArrowsLogic.26/land"] isEqual:@[@"\\wedge"]],
		  [NSString stringWithFormat:@"aliases: %@ shapes, not %lu; \\to found by \\rightarrow", Expected[@"Aliased"], (unsigned long)[aliased count]]);
	Check([[Catalog legacyIdentifierOfShapeIdentifier:@"International.44/shape"] isEqual:@"International.35"] && [Catalog legacyIdentifierOfShapeIdentifier:@"Math.3/dfrac"] == nil,
		  @"shapes: the button of the former catalog with the same command");
	// The former versions: the twelve custom buttons, and the 23 keys of LaTeXPanelShapes by their numbers.
	Check([[Catalog legacyKeyOfGroup:@"Customized"] isEqual:@"Customized"] && [Catalog legacyKeyOfGroup:@"Math"] == nil, @"former versions: only the custom buttons are taken from completion.plist");
	Check([Catalog.legacyCustomTitles count] == 12 && [Catalog.legacyCustomCommands count] == 12
		  && [Catalog.legacyCustomTitles[6] isEqual:@"Href"] && [Catalog.legacyCustomCommands[6] isEqual:@"\\href{#SEL#}{#INS#}"]
		  && [Catalog.legacyCustomCommands[11] isEqual:@"\\maketitle"] && [Shape(@"Customized.17/maketitle").command isEqual:@"\\maketitle "],
		  @"former versions: the titles and commands of the twelve custom buttons they came with, in their order");
	Check([Catalog.legacyShapesKeys count] == [Expected[@"LegacyKeys"] unsignedIntegerValue], [NSString stringWithFormat:@"former versions: %@ keys of LaTeXPanelShapes, not %lu", Expected[@"LegacyKeys"], (unsigned long)[Catalog.legacyShapesKeys count]]);
	Check([[Catalog legacyShapeOfKey:@"leqslant" number:0] isEqual:@"Symbols.12/leqslant"] && [[Catalog legacyShapeOfKey:@"leqslant" number:1] isEqual:@"Symbols.12/leq"]
		  && [[Catalog legacyShapeOfKey:@"leqslant" number:2] isEqual:@"Symbols.12/leqq"] && [Catalog legacyShapeOfKey:@"leqslant" number:3] == nil
		  && [Catalog legacyShapeOfKey:@"leqslant" number:-1] == nil, @"former versions: ≤ 0, 1, 2 are the third, first and second shapes; nothing out of range");
	Check([[Catalog legacyShapeOfKey:@"hbar" number:1] isEqual:@"Greek.45/hslash"] && [[Catalog legacyShapeOfKey:@"emptyset" number:1] isEqual:@"Symbols.52/varnothing"]
		  && [[Catalog legacyShapeOfKey:@"nleqslant" number:0] isEqual:@"ArrowsLogic.40/nleqslant"] && [[Catalog legacyButtonOfKey:@"hbar"] isEqual:@"Math.0"],
		  @"former versions: keys whose buttons moved to another page");
	Check([Catalog legacyShapeOfKey:@"triangle" number:0] == nil && [Catalog legacyShapeOfKey:@"triangle" number:1] == nil
		  && [Catalog legacyShapeOfKey:@"cdots" number:0] == nil && [Catalog legacyShapeOfKey:@"cdots" number:1] == nil && [Catalog legacyShapeOfKey:@"unknown" number:0] == nil,
		  @"former versions: triangle and cdots keep nothing (their shapes moved to buttons of one shape)");
}

static void CheckTitleRules(void)
{
	// Rule iii takes the name without the tokens and the marks (a mark with its note); an empty environment is \begin{…}.
	NSDictionary<NSString *, NSString *> *names = @{
		@"\\begin{\u2022\u2039環境名\u203A}\n#INS#\n\\end{\u2022\u2039環境名\u203A}": @"\\begin{…}",
		@"\\begin{#SEL#theorem}\n#INS#\n\\end{#SEL#theorem}": @"theorem",
		@"\\begin{#SEL#}\n#INS#\n\\end{#SEL#}": @"\\begin{…}",
		@"\\begin{theorem}\u2022": @"theorem",
		@"\\frac{#SEL##INS#}{\u2022}": @"\\frac",
		@"\u2022\\textbf{#SEL#}": @"\\textbf",
	};
	for (NSString *command in names) {
		TSLaTeXPanelButton *button = UserButton(TSLaTeXPanelGroupCustomized, nil, command);
		TSLaTeXPanelFace *face = [Catalog faceOfButton:button language:@"ja"];
		Check([TSLaTeXPanelInsertedName(command) isEqual:names[command]] && [face.title isEqual:names[command]] && [face.accessibilityLabel isEqual:names[command]]
			  && [[Catalog nameOfButton:button language:nil] isEqual:names[command]] && [[Catalog nameOfShape:button.shapes[0] language:nil] isEqual:names[command]],
			  [NSString stringWithFormat:@"rule iii: %@ is titled and read %@, not %@ / %@", command, names[command], face.title, face.accessibilityLabel]);
	}
	// Rule iv takes the tokens and the marks out; with nothing else visible, the tokens and a • for each mark.
	NSDictionary<NSString *, NSString *> *texts = @{
		@"#IN#SEL#S#": @"#INS#", @"(#SEL##INS#)": @"()", @"a\u2022\u2039note\u203Ab": @"ab", @"x \u2022\u2039no end": @"x \u2039no end",
		@"\u2022\u2039note\u203A": @"\u2022", @"#SEL#\u2022 \u2022": @"#SEL#\u2022\u2022", @"\u2039a\u203A": @"\u2039a\u203A",
		@"\u2022\u2039A#INS#B\u203A#INS#": @"\u2022#INS#"};
	for (NSString *command in texts) {
		TSLaTeXPanelButton *button = UserButton(TSLaTeXPanelGroupCustomized, nil, command);
		Check([TSLaTeXPanelTextTitle(command) isEqual:texts[command]] && [[Catalog faceOfButton:button language:nil].title isEqual:texts[command]],
			  [NSString stringWithFormat:@"rule iv: %@ is titled %@, not %@", command, texts[command], TSLaTeXPanelTextTitle(command)]);
	}
	Check(TSLaTeXPanelTextTitle(@" \n ") == nil && [TSLaTeXPanelDerivedTitle(@" \n ") isEqual:TSLaTeXPanelBlankTitle()], @"rule iv: blank");
	Check([TSLaTeXPanelPlainCommand(@"\\frac{#SEL##INS#}{\u2022}") isEqual:@"\\frac{}{\u2022}"] && [TSLaTeXPanelCommandWithoutMarks(@"\\frac{#SEL##INS#}{\u2022\u2039d\u203A}") isEqual:@"\\frac{}{}"],
		  @"commands: the tokens alone, or the tokens and the marks with their notes, taken out");

	// The main title of the buttons TeXShop comes with, the same in every language for Functions, Environments and
	// Typeface; the former titles for International; the names of what they insert for the custom buttons.
	for (NSString *language in @[@"Base", @"ja", @"de", @"fr", @"ko"]) {
		NSString *lang = [language isEqual:@"Base"] ? nil : language;
		Check([[Catalog faceOfButton:Button(@"Functions.0") language:lang].title isEqual:@"sin"] && [[Catalog faceOfButton:Button(@"Functions.1") language:lang].title isEqual:@"cos"]
			  && [[Catalog faceOfButton:Button(@"Functions.19") language:lang].title isEqual:@"lim sup"] && [[Catalog faceOfButton:Button(@"Functions.32") language:lang].title isEqual:@"(mod)"]
			  && [[Catalog faceOfButton:Button(@"Environments.4") language:lang].title isEqual:@"\\[ \\]"] && [[Catalog faceOfButton:Button(@"Environments.8") language:lang].title isEqual:@"equation"]
			  && [[Catalog faceOfButton:Button(@"Environments.25") language:lang].title isEqual:@"begin…end"]
			  && [[Catalog faceOfButton:Button(@"Typeface.3") language:lang].title isEqual:@"\\textsc"] && [[Catalog faceOfButton:Button(@"Typeface.1") language:lang].title isEqual:@"\\textbf"]
			  && [[Catalog faceOfButton:Button(@"International.44") language:lang].title isEqual:@"ó"] && [[Catalog faceOfButton:Button(@"International.53") language:lang].title isEqual:@"ő"]
			  && [[Catalog faceOfButton:Button(@"International.21") language:lang].title isEqual:@"æ"]
			  && [[Catalog faceOfButton:Button(@"Customized.4") language:lang].title isEqual:@"\\subsubsection"] && [[Catalog faceOfButton:Button(@"Customized.12") language:lang].title isEqual:@"\\href"],
			  [@"main titles: the short titles, the former titles of International and the names of the buttons of the Document page in " stringByAppendingString:language]);
	}
	Check([[Catalog faceOfButton:Button(@"Symbols.52") language:nil].pictureName isEqual:@"m7"] && [[Catalog faceOfButton:Button(@"Symbols.52") language:nil].title isEqual:@""]
		  && [[Catalog faceOfButton:[Button(@"Symbols.52") buttonWithChosenShapeIdentifier:@"Symbols.52/varnothing"] language:nil].pictureName isEqual:Shape(@"Symbols.52/varnothing").pictureName],
		  @"main titles: a symbol shows the picture of the shape chosen");
	// A shape whose command changed keeps the title, the name and the picture it came with (a title or an icon of the
	// user's is what changes them).
	TSLaTeXPanelButton *textsl = [Button(@"Typeface.3") buttonWithCommand:@"\\textsl{#SEL##INS#}" ofShape:@"Typeface.3/textsc"];
	Check([[Catalog faceOfButton:textsl language:@"ja"].title isEqual:[Catalog faceOfButton:Button(@"Typeface.3") language:@"ja"].title]
		  && [[Catalog nameOfShape:textsl.shapes[0] language:@"ja"] isEqual:[Catalog nameOfShape:Shape(@"Typeface.3/textsc") language:@"ja"]],
		  [NSString stringWithFormat:@"titles: \\textsc changed to \\textsl keeps its title and name (%@, %@)", [Catalog faceOfButton:textsl language:@"ja"].title, [Catalog nameOfShape:textsl.shapes[0] language:@"ja"]]);
	TSLaTeXPanelButton *sin = [Button(@"Functions.0") buttonWithCommand:@"\\arcsin " ofShape:@"Functions.0/sin"];
	Check([[Catalog faceOfButton:sin language:nil].title isEqual:[Catalog faceOfButton:Button(@"Functions.0") language:nil].title], @"titles: sin changed to \\arcsin keeps the title sin");
	TSLaTeXPanelButton *empty = [Button(@"Symbols.52") buttonWithCommand:@"\\varnothing{}" ofShape:@"Symbols.52/emptyset"];
	Check([[Catalog faceOfButton:empty language:nil].pictureName isEqual:@"m7"], @"titles: a symbol whose command changed keeps its picture");
	TSLaTeXPanelButton *titled = [empty buttonWithShapes:@[[[empty.shapes.firstObject shapeWithTitle:@"\\vn"] shapeWithIconName:nil prefersTitle:YES], empty.shapes[1]]];
	Check([Catalog faceOfButton:titled language:nil].pictureName == nil && [[Catalog faceOfButton:titled language:nil].title isEqual:@"\\vn"], @"titles: a title of the user's shows instead of the picture");

	// The names of the shapes: the translated title of the language (Base when it has none), else the short title,
	// else rules iii and iv.
	Check([[Catalog nameOfShape:Shape(@"Typeface.3/textsc") language:@"ja"] isEqual:@"スモールキャピタル"] && [[Catalog nameOfShape:Shape(@"Typeface.3/textsc") language:nil] isEqual:@"Small Caps"]
		  && [[Catalog nameOfShape:Shape(@"Typeface.3/textsc") language:@"xx"] isEqual:@"Small Caps"], @"names: \\textsc is スモールキャピタル in Japanese, Small Caps in Base and others");
	Check([[Catalog nameOfShape:Shape(@"Environments.8/equation") language:@"ja"] isEqual:@"equation"] && [[Catalog nameOfShape:Shape(@"Symbols.52/varnothing") language:@"ja"] isEqual:@"\\varnothing"]
		  && [[Catalog nameOfShape:Shape(@"Math.3/frac") language:nil] isEqual:@"\\frac"] && [[Catalog nameOfShape:Shape(@"Symbols.0/paren") language:nil] isEqual:@"()"],
		  @"names: the short title, else rules iii and iv (never a mark)");
	Check([[Catalog nameOfButton:Button(@"Typeface.3") language:@"ja"] isEqual:@"スモールキャピタル"] && [[Catalog faceOfButton:Button(@"Typeface.3") language:@"ja"].accessibilityLabel isEqual:@"スモールキャピタル"],
		  @"names: a button is read by the name of the shape it shows");
	// A name the user gave comes first; the names of the shapes are still those of their commands.
	TSLaTeXPanelButton *lessons = UserButton(@"Greek", @"授業用", @"\\digamma"), *exercises = UserButton(@"Greek", @"演習用", @"\\digamma");
	Check([[Catalog faceOfButton:lessons language:@"ja"].title isEqual:@"授業用"] && [[Catalog faceOfButton:exercises language:@"ja"].accessibilityLabel isEqual:@"演習用"]
		  && [[Catalog nameOfButton:lessons language:@"ja"] isEqual:@"授業用"] && [[Catalog nameOfShape:lessons.shapes[0] language:@"ja"] isEqual:@"授業用"],
		  @"names: buttons titled 授業用 and 演習用 are told apart; the title is their shapes'");
	TSLaTeXPanelButton *emptyName = UserButton(TSLaTeXPanelGroupCustomized, @"", @"plain text");
	Check([[Catalog faceOfButton:emptyName language:nil].title isEqual:@"plain text"] && [[Catalog nameOfButton:emptyName language:nil] isEqual:@"plain text"], @"names: an empty name is no name");
	// Drafts only: every shape of the button emptied.
	TSLaTeXPanelButton *draft = Button(@"Customized.5");
	for (TSLaTeXPanelShape *shape in Button(@"Customized.5").shapes)
		draft = [draft buttonWithCommand:@"" ofShape:shape.identifier];
	draft = Named(draft, @"Section");
	TSLaTeXPanelFace *face = [Catalog faceOfButton:draft language:nil];
	Check([face.title isEqual:@"Section"] && [face.accessibilityLabel isEqual:@"Section"] && !face.enabled, @"titles: a button of drafts only keeps its name and cannot be pressed");
	TSLaTeXPanelButton *bare = [Button(@"Customized.3") buttonWithCommand:@"" ofShape:@"Customized.3/subsection"];
	Check([[Catalog faceOfButton:bare language:nil].title isEqual:@"\\subsection"] && ![Catalog faceOfButton:bare language:nil].enabled, @"titles: a button of drafts without a name has the present title of its first shape");

	// What a shape is for: the Mode (md, mt), its own description, then the marks; in the language or else Base.
	NSString *math = [Catalog usageOfMode:@"md" language:@"ja"], *both = [Catalog usageOfMode:@"mt" language:@"ja"], *marks = [Catalog markUsageInLanguage:@"ja"];
	Check([math isEqual:@"数式の中で使う（インライン・別行とも）。"] && [both isEqual:@"数式でも本文でも使える。"] && [Catalog usageOfMode:@"m" language:@"ja"] == nil
		  && [marks containsString:@"\u2022"] && [[Catalog markUsageInLanguage:@"de"] containsString:@"Bearbeiten \u203A Marken \u203A N\u00E4chste Marke"]
		  && [[Catalog markUsageInLanguage:@"sv"] isEqual:[Catalog markUsageInLanguage:nil]], @"descriptions: of the Modes md and mt, and of the marks (German, Base for a language without)");
	// A shape's own description is a short name of what it is for, without a full stop (run-latexpanel-catalog.py).
	Check([[Catalog usageOfShapeIdentifier:@"Environments.12/cases" language:@"ja"] isEqual:@"場合分け"]
		  && [[Catalog usageOfShapeIdentifier:@"Environments.26/hspace" language:@"ja"] isEqual:@"水平の空き"]
		  && [[Catalog usageOfShapeIdentifier:@"Environments.26/hspace*" language:@"ja"] isEqual:@"水平の空き（行頭でも残す）"]
		  && [[Catalog usageOfShapeIdentifier:@"Environments.26/hspace*" language:nil] isEqual:@"Horizontal space (kept at line start)"]
		  && [[Catalog usageOfShapeIdentifier:@"Environments.9/flalign" language:@"ja"] isEqual:@"番号つき（行幅いっぱい）"]
		  && [Catalog usageOfShapeIdentifier:@"Symbols.16/dashcolon" language:@"ja"] == nil,
		  [@"descriptions: short names (cases is 場合分け, \\hspace* 水平の空き（行頭でも残す）, \\dashcolon none), not " stringByAppendingString:Describe([Catalog usageOfShapeIdentifier:@"Environments.12/cases" language:@"ja"])]);
	Check([[Catalog usageOfShape:Shape(@"Environments.12/cases") language:@"ja"] isEqual:[math stringByAppendingString:@"場合分け"]],
		  [@"descriptions: cases is the Mode, then 場合分け, not " stringByAppendingString:Describe([Catalog usageOfShape:Shape(@"Environments.12/cases") language:@"ja"])]);
	Check([[Catalog usageOfShape:Shape(@"Environments.12/cases") language:nil] isEqual:@"Use inside math (inline or display). Definition by cases"]
		  && [[Catalog usageOfShape:Shape(@"Environments.12/cases") language:@"sv"] isEqual:[Catalog usageOfShape:Shape(@"Environments.12/cases") language:nil]]
		  && [[Catalog usageOfShape:Shape(@"Environments.12/cases") language:@"fr"] isEqual:@"S\u2019utilise en mode math\u00E9matique (dans le texte ou hors texte). D\u00E9finition par cas"]
		  && [[Catalog usageOfShape:Shape(@"Environments.12/cases") language:@"zh_CN"] isEqual:@"\u5728\u6570\u5B66\u516C\u5F0F\u4E2D\u4F7F\u7528\uFF08\u884C\u5185\u3001\u884C\u95F4\u5747\u53EF\uFF09\u3002\u5206\u60C5\u51B5\u5B9A\u4E49"],
		  @"descriptions: in Base and French, a space after the sentence of the Mode, in Chinese none after its full stop; Base for a language without them");
	Check([[Catalog usageOfShape:Shape(@"Environments.13/pmatrix") language:@"ja"] isEqual:[math stringByAppendingString:@"丸括弧の行列"]],
		  @"descriptions: pmatrix is a matrix in parentheses");
	NSString *array = [Catalog usageOfShape:Shape(@"Environments.16/array") language:@"ja"], *tabular = [Catalog usageOfShape:Shape(@"Environments.17/tabular") language:@"ja"];
	Check([array hasPrefix:math] && [array containsString:@"数式の中の表"] && [array hasSuffix:marks]
		  && [tabular hasPrefix:@"本文の表"] && [tabular hasSuffix:marks] && ![tabular isEqual:array],
		  @"descriptions: array and tabular: the Mode first (array is md), their own, the marks last");
	NSString *dag = [Catalog usageOfShape:Shape(@"Symbols.53/dag") language:@"ja"];
	Check([dag isEqual:[both stringByAppendingString:@"ダガー（本文用）"]]
		  && [[Catalog usageOfShape:Shape(@"ArrowsLogic.51/dagger") language:@"ja"] isEqual:@"ダガー（二項演算）"], @"descriptions: \\dag and \\dagger told apart");
	Check([[Catalog usageOfShape:Shape(@"Math.3/frac") language:@"ja"] isEqual:marks] && [[Catalog usageOfShape:Shape(@"Customized.12/href") language:nil] isEqual:[Catalog markUsageInLanguage:nil]]
		  && [[Catalog usageOfShape:Shape(@"Environments.2/description") language:@"ja"] hasPrefix:@"用語と説明の箇条書き"] && [[Catalog usageOfShape:Shape(@"Environments.2/description") language:@"ja"] hasSuffix:marks],
		  @"descriptions: a shape with marks ends with what the marks are for");
	Check([Catalog usageOfShape:Shape(@"Math.0/shape") language:@"ja"] == nil && [Catalog usageOfShape:Shape(@"Symbols.52/emptyset") language:nil] == nil && [Catalog usageOfShape:Shape(@"Functions.0/sin") language:@"ja"] == nil, @"descriptions: none for a shape without any");
	TSLaTeXPanelButton *cases = [Button(@"Environments.12") buttonWithCommand:@"\\begin{cases} #SEL##INS# \\end{cases}" ofShape:@"Environments.12/cases"];
	TSLaTeXPanelButton *frac = [Button(@"Math.3") buttonWithCommand:@"\\frac{#SEL##INS#}{}" ofShape:@"Math.3/frac"];
	NSString *casesUsage = [Catalog usageOfShape:cases.shapes[0] language:@"ja"], *fracUsage = [Catalog usageOfShape:frac.shapes[0] language:@"ja"];
	NSString *userUsage = [Catalog usageOfShape:UserButton(TSLaTeXPanelGroupCustomized, nil, @"\\frac{#SEL##INS#}{\u2022}").shapes[0] language:@"ja"];
	Check([casesUsage isEqual:[Catalog usageOfShape:Shape(@"Environments.12/cases") language:@"ja"]] && [fracUsage isEqual:marks] && userUsage == nil,
		  [NSString stringWithFormat:@"descriptions: a shape whose command changed keeps the one it came with; none for one of the user's (with marks too) (%@ / %@ / %@)", casesUsage, fracUsage, userUsage]);
	// The description of the marks comes exactly with the shapes that have marks.
	NSUInteger marked = 0;
	NSString *markUsage = [Catalog markUsageInLanguage:nil];
	for (NSString *group in Catalog.groups)
		for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:group])
			for (TSLaTeXPanelShape *shape in button.shapes) {
				BOOL hasMarks = [shape.command containsString:@"\u2022"];
				marked += hasMarks;
				NSString *usage = [Catalog usageOfShape:shape language:nil];
				Check(hasMarks == [usage hasSuffix:markUsage], [NSString stringWithFormat:@"descriptions: %@ tells of marks only if it has any", shape.identifier]);
				NSString *name = [Catalog nameOfShape:shape language:nil];
				Check(![name containsString:@"\u2022"] && ![name containsString:@"\u2039"] && ![name containsString:@"#SEL#"],
					  [NSString stringWithFormat:@"names: %@ is named without its marks and tokens (%@)", shape.identifier, name]);
			}
	Check(marked == [Expected[@"MarkedShapes"] unsignedIntegerValue], [NSString stringWithFormat:@"marks: %@ shapes have marks, not %lu", Expected[@"MarkedShapes"], (unsigned long)marked]);
}

// The default shapes of a catalog made with Default: printed by button for run-latexpanel-catalog.py to compare with
// the layout file, and checked here as far as the catalog alone tells.
static int CheckDefaults(NSString *path)
{
	NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:path];
	Catalog = plist != nil ? [[TSLaTeXPanelCatalog alloc] initWithPropertyList:plist] : nil;
	if (Catalog == nil) {
		fprintf(stderr, "FAIL: the catalog with Default cannot be read\n");
		return 1;
	}
	NSMutableDictionary *read = [NSMutableDictionary dictionary];
	for (NSString *group in Catalog.groups)
		for (TSLaTeXPanelButton *button in [Catalog defaultButtonsOfGroup:group]) {
			read[button.identifier] = @{@"Default": button.defaultShapeIdentifier ?: [NSNull null], @"Implicit": button.implicitShape.identifier ?: [NSNull null],
										@"Displayed": button.displayedShape.identifier ?: [NSNull null], @"First": button.shapes.firstObject.identifier ?: [NSNull null]};
			if (button.defaultShapeIdentifier == nil || [button isCustom])
				continue;
			// Drafts only: the title of the default shape as it came, where the button shows it now.
			NSMutableArray<TSLaTeXPanelShape *> *drafts = [NSMutableArray array];
			for (TSLaTeXPanelShape *shape in button.shapes)
				[drafts addObject:[shape shapeWithCommand:@""]];
			TSLaTeXPanelFace *now = [Catalog faceOfButton:button language:@"ja"];
			TSLaTeXPanelFace *draft = [Catalog faceOfButton:[button buttonWithShapes:drafts] language:@"ja"];
			Check(!draft.enabled && [draft.title isEqual:now.title] && (draft.pictureName == now.pictureName || [draft.pictureName isEqual:now.pictureName]),
				  [NSString stringWithFormat:@"Default: %@ of drafts only is titled by its default shape (%@ %@, not %@ %@)", button.identifier,
				   now.title, now.pictureName, draft.title, draft.pictureName]);
		}
	// A Default that is not one of the button's own shapes that insert something: the catalog is not read.
	NSString *(^firstButton)(NSDictionary *) = ^NSString *(NSDictionary *list) { return list[@"Groups"][0][@"Buttons"][0][@"ID"]; };
	for (NSString *wrong in @[@"elsewhere", @"empty", @"unknown", @"number"]) {
		NSMutableDictionary *changed = [NSPropertyListSerialization propertyListWithData:[NSPropertyListSerialization dataWithPropertyList:plist
			format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL] options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL];
		NSMutableDictionary *button = changed[@"Groups"][0][@"Buttons"][0];
		if ([wrong isEqual:@"elsewhere"])
			button[@"Default"] = changed[@"Groups"][0][@"Buttons"][1][@"Shapes"][0][@"ID"];
		else if ([wrong isEqual:@"empty"]) {
			button[@"Default"] = button[@"Shapes"][0][@"ID"];
			button[@"Shapes"][0][@"Command"] = @"";
		} else if ([wrong isEqual:@"unknown"])
			button[@"Default"] = [firstButton(changed) stringByAppendingString:@"/none"];
		else
			button[@"Default"] = @1;
		Check([[TSLaTeXPanelCatalog alloc] initWithPropertyList:changed] == nil, [NSString stringWithFormat:@"Default: a catalog whose Default is %@ is not read", wrong]);
	}
	NSData *json = [NSJSONSerialization dataWithJSONObject:read options:NSJSONWritingSortedKeys error:NULL];
	fwrite(json.bytes, 1, json.length, stdout);
	if (failures) {
		fprintf(stderr, "%d of %d checks failed\n", failures, failures + passes);
		return 1;
	}
	return 0;
}

// The faces and names of the shapes the JSON gives, each as {ID, Cell (nil: the name of what it inserts, rule iii or iv),
// Names (by language, Base for the compiled panels' Base), Chevron}.
static int CheckFaces(NSString *path, NSString *expectedPath)
{
	Catalog = [[TSLaTeXPanelCatalog alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path]];
	NSArray *expected = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:expectedPath] ?: [NSData data] options:0 error:NULL];
	if (Catalog == nil || ![expected isKindOfClass:[NSArray class]] || [expected count] == 0) {
		fprintf(stderr, "FAIL: faces: the catalog or the shapes expected cannot be read\n");
		return 1;
	}
	NSUInteger shapes = 0;
	for (NSDictionary *one in expected) {
		NSString *identifier = one[@"ID"];
		NSString *buttonIdentifier = [Catalog buttonOfDefaultShape:identifier];
		TSLaTeXPanelButton *button = buttonIdentifier != nil ? [[Catalog defaultButtonWithIdentifier:buttonIdentifier] buttonWithChosenShapeIdentifier:identifier] : nil;
		TSLaTeXPanelShape *shape = [button shapeWithIdentifier:identifier];
		if (shape == nil) {
			Check(NO, [NSString stringWithFormat:@"faces: %@ is in the catalog", identifier]);
			continue;
		}
		shapes++;
		NSString *cell = [one[@"Cell"] isKindOfClass:[NSString class]] ? one[@"Cell"] : TSLaTeXPanelDerivedTitle(shape.command);
		BOOL chevron = [one[@"Chevron"] boolValue];
		Check(shape.pictureName == nil && [button.displayedShape.identifier isEqual:identifier],
			  [NSString stringWithFormat:@"faces: %@ has no picture and is shown when chosen", identifier]);
		Check(([button.usableShapes count] >= 2) == chevron,
			  [NSString stringWithFormat:@"faces: %@ %@ (%lu usable shapes)", buttonIdentifier, chevron ? @"has the chevron" : @"has no chevron", (unsigned long)[button.usableShapes count]]);
		for (NSString *language in one[@"Names"]) {
			NSString *lproj = [language isEqual:@"Base"] ? nil : language;
			TSLaTeXPanelFace *face = [Catalog faceOfButton:button language:lproj];
			NSString *name = [one[@"Names"][language] isKindOfClass:[NSString class]] ? one[@"Names"][language] : TSLaTeXPanelDerivedTitle(shape.command);
			Check(face.pictureName == nil && [face.title isEqual:cell] && face.enabled,
				  [NSString stringWithFormat:@"faces: %@ in %@ shows %@ in its cell (%@ %@)", identifier, language, cell, face.title, face.pictureName]);
			Check([[Catalog nameOfShape:shape language:lproj] isEqual:name] && [face.accessibilityLabel isEqual:name] && [[Catalog nameOfButton:button language:lproj] isEqual:name],
				  [NSString stringWithFormat:@"faces: %@ in %@ is named %@ in the list of shapes and by VoiceOver (%@, %@)", identifier, language, name,
				   [Catalog nameOfShape:shape language:lproj], face.accessibilityLabel]);
			if (chevron)
				Check([[Catalog nameOfShape:shape inButton:button language:lproj] hasPrefix:name],
					  [NSString stringWithFormat:@"faces: %@ in %@ is named %@ in the menus (%@)", identifier, language, name, [Catalog nameOfShape:shape inButton:button language:lproj]]);
		}
	}
	if (failures) {
		fprintf(stderr, "%d of %d checks failed\n", failures, failures + passes);
		return 1;
	}
	printf("PASS: faces: %lu shapes without a picture, %d checks\n", (unsigned long)shapes, passes);
	return 0;
}

int main(int argc, char **argv)
{
	@autoreleasepool {
		if (argc < 2)
			return 2;
		if (argc >= 3 && strcmp(argv[2], "--defaults") == 0)
			return CheckDefaults(@(argv[1]));
		if (argc >= 4 && strcmp(argv[2], "--faces") == 0)
			return CheckFaces(@(argv[1]), @(argv[3]));
		NSData *expected = [@(getenv("TS_LATEXPANEL_EXPECTED") ?: "") dataUsingEncoding:NSUTF8StringEncoding];
		NSDictionary *read = [expected length] ? [NSJSONSerialization JSONObjectWithData:expected options:0 error:NULL] : nil;
		if (![read isKindOfClass:[NSDictionary class]]) {
			fprintf(stderr, "FAIL: TS_LATEXPANEL_EXPECTED gives what the layout file has (run-latexpanel-catalog.py)\n");
			return 1;
		}
		Expected = read;
		Catalog = [[TSLaTeXPanelCatalog alloc] initWithContentsOfURL:[NSURL fileURLWithPath:@(argv[1])]];
		if (Catalog == nil) {
			fprintf(stderr, "FAIL: the catalog cannot be read\n");
			return 1;
		}
		CheckGroups();
		CheckShapes();
		CheckTitleRules();
		if (failures) {
			fprintf(stderr, "%d of %d checks failed\n", failures, failures + passes);
			return 1;
		}
		printf("PASS: %d checks of the LaTeX Panel's catalog, the titles of its buttons and the names and descriptions of their shapes\n", passes);
	}
	return 0;
}
