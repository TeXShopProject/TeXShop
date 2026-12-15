// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelCatalog.h"

NSString *const TSLaTeXPanelGroupMath = @"Math";
NSString *const TSLaTeXPanelGroupGreek = @"Greek";
NSString *const TSLaTeXPanelGroupSymbols = @"Symbols";
NSString *const TSLaTeXPanelGroupArrowsLogic = @"ArrowsLogic";
NSString *const TSLaTeXPanelGroupInternational = @"International";
NSString *const TSLaTeXPanelGroupFunctions = @"Functions";
NSString *const TSLaTeXPanelGroupEnvironments = @"Environments";
NSString *const TSLaTeXPanelGroupTypeface = @"Typeface";
NSString *const TSLaTeXPanelGroupCustomized = @"Customized";

// Values of the catalog, read with their types checked: a catalog that is not as made gives nil.
static id _Nullable TSValueOfClass(id _Nullable value, Class class)
{
	return [value isKindOfClass:class] ? value : nil;
}

// A string of a dictionary of strings by language: the language's, else Base's.
static NSString *_Nullable TSStringInLanguage(id _Nullable byLanguage, NSString *_Nullable language)
{
	NSDictionary *strings = TSValueOfClass(byLanguage, [NSDictionary class]);
	NSString *string = language != nil ? TSValueOfClass(strings[language], [NSString class]) : nil;
	return string ?: TSValueOfClass(strings[@"Base"], [NSString class]);
}

// A group of the catalog: its row of the panel, its matrix and its empty places.
@interface TSLaTeXPanelCatalogGroup : NSObject
@property TSLaTeXPanelTier tier;
@property NSInteger rows, columns;
@property (copy) NSIndexSet *emptyTags;
@property (copy, nullable) NSString *legacyKey;
@end

@implementation TSLaTeXPanelCatalogGroup
@end

@interface TSLaTeXPanelCatalog ()
@property (copy) NSArray<NSString *> *groups;
@property (copy) NSDictionary<NSString *, TSLaTeXPanelCatalogGroup *> *groupInfo;
@property (copy) NSDictionary<NSString *, NSArray<TSLaTeXPanelButton *> *> *buttonsByGroup;
@property (copy) NSDictionary<NSString *, TSLaTeXPanelButton *> *buttonsByIdentifier;
@property (copy) NSDictionary<NSString *, NSString *> *buttonsByTag; // "group/tag"
@property (copy) NSDictionary<NSString *, NSNumber *> *tags;
@property (copy) NSDictionary<NSString *, NSString *> *modes;
@property (copy) NSDictionary<NSString *, NSDictionary *> *shapeEntries;
@property (copy) NSDictionary<NSString *, NSString *> *buttonsByShape;
@property (copy) NSArray<NSString *> *legacyCustomTitles;
@property (copy) NSArray<NSString *> *legacyCustomCommands;
@property (copy) NSDictionary<NSString *, TSLaTeXPanelButton *> *formerCustomButtons;
@property (copy) NSDictionary<NSString *, NSString *> *formerCustomTitles;
@property (copy) NSArray<NSString *> *legacyShapesKeys;
@property (copy) NSDictionary<NSString *, NSDictionary *> *legacyShapes;
@property (copy) NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *groupTitles;
@property (copy) NSDictionary<NSString *, NSDictionary<NSString *, NSArray *> *> *cellSizes;
@property (copy) NSDictionary *modeUsage;
@property (copy) NSDictionary *markUsage;
@end

@implementation TSLaTeXPanelCatalog

+ (TSLaTeXPanelCatalog *)sharedCatalog
{
	static TSLaTeXPanelCatalog *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSURL *url = [[NSBundle mainBundle] URLForResource:@"DefaultButtons" withExtension:@"plist" subdirectory:@"LaTeXPanel"];
		shared = url != nil ? [[TSLaTeXPanelCatalog alloc] initWithContentsOfURL:url] : nil;
	});
	return shared;
}

- (instancetype)initWithContentsOfURL:(NSURL *)url
{
	NSData *data = [NSData dataWithContentsOfURL:url];
	id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
	NSDictionary *dictionary = TSValueOfClass(plist, [NSDictionary class]);
	if (dictionary == nil)
		return nil;
	return [self initWithPropertyList:dictionary];
}

- (instancetype)initWithPropertyList:(NSDictionary<NSString *, id> *)propertyList
{
	if (!(self = [super init]))
		return nil;
	NSArray *groups = TSValueOfClass(propertyList[@"Groups"], [NSArray class]);
	if (groups == nil)
		return nil;
	NSMutableArray<NSString *> *names = [NSMutableArray array];
	NSMutableDictionary *info = [NSMutableDictionary dictionary], *byGroup = [NSMutableDictionary dictionary];
	NSMutableDictionary *byIdentifier = [NSMutableDictionary dictionary], *byTag = [NSMutableDictionary dictionary];
	NSMutableDictionary *tags = [NSMutableDictionary dictionary], *modes = [NSMutableDictionary dictionary];
	NSMutableDictionary *shapeEntries = [NSMutableDictionary dictionary], *byShape = [NSMutableDictionary dictionary];
	for (id item in groups) {
		NSDictionary *group = TSValueOfClass(item, [NSDictionary class]);
		NSString *name = TSValueOfClass(group[@"Name"], [NSString class]);
		NSArray *buttons = TSValueOfClass(group[@"Buttons"], [NSArray class]);
		NSNumber *rows = TSValueOfClass(group[@"Rows"], [NSNumber class]), *columns = TSValueOfClass(group[@"Columns"], [NSNumber class]);
		if (name == nil || buttons == nil || rows == nil || columns == nil)
			return nil;
		[names addObject:name];
		TSLaTeXPanelCatalogGroup *one = [[TSLaTeXPanelCatalogGroup alloc] init];
		one.tier = [TSValueOfClass(group[@"Tier"], [NSString class]) isEqualToString:@"Lower"] ? TSLaTeXPanelTierLower : TSLaTeXPanelTierUpper;
		one.rows = [rows integerValue];
		one.columns = [columns integerValue];
		NSMutableIndexSet *empty = [NSMutableIndexSet indexSet];
		for (id tag in TSValueOfClass(group[@"EmptyTags"], [NSArray class]) ?: @[])
			if (TSValueOfClass(tag, [NSNumber class]) != nil)
				[empty addIndex:[tag unsignedIntegerValue]];
		one.emptyTags = empty;
		one.legacyKey = TSValueOfClass(group[@"LegacyKey"], [NSString class]);
		info[name] = one;
		NSMutableArray<TSLaTeXPanelButton *> *models = [NSMutableArray array];
		for (id entry in buttons) {
			NSDictionary *button = TSValueOfClass(entry, [NSDictionary class]);
			NSString *identifier = TSValueOfClass(button[@"ID"], [NSString class]);
			NSNumber *tag = TSValueOfClass(button[@"Tag"], [NSNumber class]);
			NSArray *shapes = TSValueOfClass(button[@"Shapes"], [NSArray class]);
			if (identifier == nil || tag == nil || [shapes count] == 0)
				return nil;
			NSMutableArray<TSLaTeXPanelShape *> *shapeModels = [NSMutableArray array];
			for (id shapeEntry in shapes) {
				NSDictionary *shape = TSValueOfClass(shapeEntry, [NSDictionary class]);
				NSString *shapeIdentifier = TSValueOfClass(shape[@"ID"], [NSString class]);
				NSString *command = TSValueOfClass(shape[@"Command"], [NSString class]);
				if (shapeIdentifier == nil || command == nil)
					return nil;
				[shapeModels addObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:shapeIdentifier command:command defaultCommand:command
																		 pictureName:TSValueOfClass(shape[@"Picture"], [NSString class])]];
				shapeEntries[shapeIdentifier] = shape;
				byShape[shapeIdentifier] = identifier;
			}
			// The default shape, when the button has one, is one of its own shapes that inserts something.
			id defaultValue = button[@"Default"];
			NSString *defaultShape = TSValueOfClass(defaultValue, [NSString class]);
			if (defaultValue != nil) {
				BOOL own = NO;
				for (TSLaTeXPanelShape *shape in shapeModels)
					own = own || ([shape.identifier isEqualToString:defaultShape ?: @""] && [shape isUsable]);
				if (!own)
					return nil;
			}
			TSLaTeXPanelButton *model = [[TSLaTeXPanelButton alloc] initWithIdentifier:identifier group:name
																				shapes:shapeModels chosenShapeIdentifier:nil defaultShapeIdentifier:defaultShape];
			[models addObject:model];
			byIdentifier[identifier] = model;
			byTag[[NSString stringWithFormat:@"%@/%@", name, tag]] = identifier;
			tags[identifier] = tag;
			modes[identifier] = TSValueOfClass(button[@"Mode"], [NSString class]);
		}
		byGroup[name] = models;
	}
	self.groups = names;
	self.groupInfo = info;
	self.buttonsByGroup = byGroup;
	self.buttonsByIdentifier = byIdentifier;
	self.buttonsByTag = byTag;
	self.tags = tags;
	self.modes = modes;
	self.shapeEntries = shapeEntries;
	self.buttonsByShape = byShape;
	// The custom buttons of the former versions, in their order: a pair whose title or command is not text ends them.
	NSMutableArray<NSString *> *legacyTitles = [NSMutableArray array], *legacyCommands = [NSMutableArray array];
	for (id item in TSValueOfClass(propertyList[@"LegacyCustom"], [NSArray class]) ?: @[]) {
		NSDictionary *pair = TSValueOfClass(item, [NSDictionary class]);
		NSString *title = TSValueOfClass(pair[@"Title"], [NSString class]), *command = TSValueOfClass(pair[@"Command"], [NSString class]);
		if (title == nil || command == nil)
			break;
		[legacyTitles addObject:title];
		[legacyCommands addObject:command];
	}
	self.legacyCustomTitles = legacyTitles;
	self.legacyCustomCommands = legacyCommands;
	// The buttons of the Document page before it was laid out again, by their identifiers then: one whose shapes or
	// Default cannot be read is left out (an element of it is then kept as it is).
	NSMutableDictionary<NSString *, TSLaTeXPanelButton *> *formerButtons = [NSMutableDictionary dictionary];
	NSMutableDictionary<NSString *, NSString *> *formerTitles = [NSMutableDictionary dictionary];
	NSDictionary *former = TSValueOfClass(propertyList[@"FormerCustom"], [NSDictionary class]) ?: @{};
	for (id key in former) {
		NSString *identifier = TSValueOfClass(key, [NSString class]);
		NSDictionary *button = TSValueOfClass(former[key], [NSDictionary class]);
		NSString *defaultShape = TSValueOfClass(button[@"Default"], [NSString class]);
		NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
		BOOL whole = identifier != nil && defaultShape != nil;
		for (id item in TSValueOfClass(button[@"Shapes"], [NSArray class]) ?: @[]) {
			NSDictionary *shape = TSValueOfClass(item, [NSDictionary class]);
			NSString *shapeIdentifier = TSValueOfClass(shape[@"ID"], [NSString class]), *command = TSValueOfClass(shape[@"Command"], [NSString class]);
			if (shapeIdentifier == nil || [command length] == 0) {
				whole = NO;
				break;
			}
			[shapes addObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:shapeIdentifier command:command defaultCommand:command pictureName:nil]];
		}
		if (!whole || [shapes count] == 0)
			continue;
		TSLaTeXPanelButton *model = [[TSLaTeXPanelButton alloc] initWithIdentifier:identifier group:TSLaTeXPanelGroupCustomized
																			shapes:shapes chosenShapeIdentifier:nil defaultShapeIdentifier:defaultShape];
		if (model.defaultShape == nil)
			continue;
		formerButtons[identifier] = model;
		NSString *title = TSValueOfClass(button[@"Title"], [NSString class]);
		if (title != nil)
			formerTitles[identifier] = title;
	}
	self.formerCustomButtons = formerButtons;
	self.formerCustomTitles = formerTitles;
	NSDictionary *legacyShapes = TSValueOfClass(propertyList[@"LegacyShapes"], [NSDictionary class]) ?: @{};
	self.legacyShapes = legacyShapes;
	NSMutableArray<NSString *> *keys = [NSMutableArray array];
	for (id key in legacyShapes)
		if (TSValueOfClass(key, [NSString class]) != nil)
			[keys addObject:key];
	self.legacyShapesKeys = [keys sortedArrayUsingSelector:@selector(compare:)];
	self.groupTitles = TSValueOfClass(propertyList[@"GroupTitles"], [NSDictionary class]) ?: @{};
	self.cellSizes = TSValueOfClass(propertyList[@"CellSizes"], [NSDictionary class]) ?: @{};
	self.modeUsage = TSValueOfClass(propertyList[@"ModeUsage"], [NSDictionary class]) ?: @{};
	self.markUsage = TSValueOfClass(propertyList[@"MarkUsage"], [NSDictionary class]) ?: @{};
	return self;
}

#pragma mark Groups and buttons

- (TSLaTeXPanelTier)tierOfGroup:(NSString *)group
{
	return self.groupInfo[group].tier;
}

- (NSArray<NSString *> *)groupsOfTier:(TSLaTeXPanelTier)tier
{
	NSMutableArray<NSString *> *groups = [NSMutableArray array];
	for (NSString *group in self.groups)
		if (self.groupInfo[group].tier == tier)
			[groups addObject:group];
	return groups;
}

- (NSString *)legacyKeyOfGroup:(NSString *)group
{
	return self.groupInfo[group].legacyKey;
}

- (NSArray<TSLaTeXPanelButton *> *)defaultButtonsOfGroup:(NSString *)group
{
	return self.buttonsByGroup[group] ?: @[];
}

- (TSLaTeXPanelButton *)defaultButtonWithIdentifier:(NSString *)identifier
{
	return self.buttonsByIdentifier[identifier];
}

- (NSString *)groupOfButton:(NSString *)identifier
{
	return self.buttonsByIdentifier[identifier].group;
}

- (BOOL)isDefaultShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier
{
	return [self.buttonsByShape[shapeIdentifier] isEqualToString:buttonIdentifier];
}

- (NSString *)buttonOfDefaultShape:(NSString *)shapeIdentifier
{
	return self.buttonsByShape[shapeIdentifier];
}

- (NSString *)modeOfButton:(NSString *)identifier
{
	return self.modes[identifier];
}

- (NSString *)buttonIdentifierOfTag:(NSInteger)tag inGroup:(NSString *)group
{
	return self.buttonsByTag[[NSString stringWithFormat:@"%@/%ld", group, (long)tag]];
}

- (NSInteger)tagOfButton:(NSString *)identifier
{
	NSNumber *tag = self.tags[identifier];
	return tag != nil ? [tag integerValue] : NSNotFound;
}

- (NSIndexSet *)emptyTagsOfGroup:(NSString *)group
{
	return self.groupInfo[group].emptyTags ?: [NSIndexSet indexSet];
}

#pragma mark Shapes

- (NSString *)titleBaseOfShapeIdentifier:(NSString *)shapeIdentifier
{
	return TSValueOfClass(self.shapeEntries[shapeIdentifier][@"TitleBase"], [NSString class]);
}

- (NSString *)titleOfShapeIdentifier:(NSString *)shapeIdentifier language:(NSString *)language
{
	return TSStringInLanguage(self.shapeEntries[shapeIdentifier][@"Titles"], language);
}

- (NSString *)usageOfShapeIdentifier:(NSString *)shapeIdentifier language:(NSString *)language
{
	return TSStringInLanguage(self.shapeEntries[shapeIdentifier][@"Usage"], language);
}

- (BOOL)shapeIdentifierNeedsSelection:(NSString *)shapeIdentifier
{
	return [TSValueOfClass(self.shapeEntries[shapeIdentifier][@"NeedsSelection"], [NSNumber class]) boolValue];
}

- (NSArray<NSString *> *)aliasesOfShapeIdentifier:(NSString *)shapeIdentifier
{
	NSMutableArray<NSString *> *aliases = [NSMutableArray array];
	for (id alias in TSValueOfClass(self.shapeEntries[shapeIdentifier][@"Aliases"], [NSArray class]) ?: @[])
		if (TSValueOfClass(alias, [NSString class]) != nil)
			[aliases addObject:alias];
	return aliases;
}

- (TSLaTeXPanelButton *)formerCustomButtonWithIdentifier:(NSString *)identifier
{
	return self.formerCustomButtons[identifier];
}

- (NSString *)formerCustomTitleOfButton:(NSString *)identifier
{
	return self.formerCustomTitles[identifier];
}

- (NSString *)legacyIdentifierOfShapeIdentifier:(NSString *)shapeIdentifier
{
	return TSValueOfClass(TSValueOfClass(self.shapeEntries[shapeIdentifier][@"Legacy"], [NSDictionary class])[@"ID"], [NSString class]);
}

- (NSString *)usageOfMode:(NSString *)mode language:(NSString *)language
{
	return TSStringInLanguage(self.modeUsage[mode], language);
}

- (NSString *)markUsageInLanguage:(NSString *)language
{
	return TSStringInLanguage(self.markUsage, language) ?: @"";
}

#pragma mark The former versions

- (NSString *)legacyShapeOfKey:(NSString *)key number:(NSInteger)number
{
	if (number < 0)
		return nil;
	NSDictionary *shapes = TSValueOfClass(TSValueOfClass(self.legacyShapes[key], [NSDictionary class])[@"Shapes"], [NSDictionary class]);
	return TSValueOfClass(shapes[[NSString stringWithFormat:@"%ld", (long)number]], [NSString class]);
}

- (NSString *)legacyButtonOfKey:(NSString *)key
{
	return TSValueOfClass(TSValueOfClass(self.legacyShapes[key], [NSDictionary class])[@"Button"], [NSString class]);
}

#pragma mark Languages

- (NSArray<NSString *> *)languages
{
	return [[self.groupTitles allKeys] sortedArrayUsingSelector:@selector(compare:)];
}

- (NSString *)currentLanguage
{
	for (NSString *localization in [[NSBundle mainBundle] preferredLocalizations]) {
		NSString *language = [localization isEqualToString:@"zh-Hans"] ? @"zh_CN" : localization;
		if ([self.languages containsObject:language] && ![language isEqualToString:@"Base"])
			return language;
		if ([language isEqualToString:@"en"] || [language isEqualToString:@"Base"])
			return nil;
	}
	return nil;
}

- (NSString *)titleOfGroup:(NSString *)group language:(NSString *)language
{
	NSDictionary *titles = (language != nil ? TSValueOfClass(self.groupTitles[language], [NSDictionary class]) : nil)
		?: TSValueOfClass(self.groupTitles[@"Base"], [NSDictionary class]);
	return TSValueOfClass(titles[group], [NSString class]) ?: group;
}

#pragma mark Titles

// The title rule ii gives a shape TeXShop comes with, by the group of its button: the accents and letters of
// International their titles in the language; the buttons of the Document page none (the name of what they insert);
// the others their short titles (the same in every language: Functions, Environments, Typeface, and a shape without a
// picture on a page of pictures). Nil when there is none: a shape of the user's, and one with no title in the catalog.
// It does not change with the command.
- (NSString *)defaultTitleOfShape:(TSLaTeXPanelShape *)shape group:(NSString *)group language:(NSString *)language
{
	if (shape.defaultCommand == nil || self.shapeEntries[shape.identifier] == nil)
		return nil;
	NSString *title = nil;
	if ([group isEqualToString:TSLaTeXPanelGroupInternational])
		title = [self titleOfShapeIdentifier:shape.identifier language:language];
	else if (![group isEqualToString:TSLaTeXPanelGroupCustomized])
		title = [self titleBaseOfShapeIdentifier:shape.identifier];
	return [title length] ? title : nil;
}

- (NSString *)titleOfShape:(TSLaTeXPanelShape *)shape group:(NSString *)group language:(NSString *)language
{
	NSString *title = shape.title;
	if ([title length])
		return title;
	if (title == nil) {
		title = [self defaultTitleOfShape:shape group:group language:language];
		if (title != nil)
			return title;
	}
	return TSLaTeXPanelDerivedTitle(shape.command);
}

// The present title of rule ii, else the name of what the shape inserts; nil when there is neither.
- (nullable NSString *)presentTitleOfShape:(TSLaTeXPanelShape *)shape group:(NSString *)group language:(nullable NSString *)language
{
	NSString *title = [shape.title length] ? shape.title : shape.title == nil ? [self defaultTitleOfShape:shape group:group language:language] : nil;
	if (![title length])
		title = TSLaTeXPanelInsertedName(shape.command);
	return [title length] ? title : nil;
}

- (NSString *)nameOfShape:(TSLaTeXPanelShape *)shape language:(NSString *)language
{
	if ([shape.title length])
		return shape.title;
	if (shape.title == nil && shape.defaultCommand != nil && self.shapeEntries[shape.identifier] != nil) {
		NSString *title = [self titleOfShapeIdentifier:shape.identifier language:language] ?: [self titleBaseOfShapeIdentifier:shape.identifier];
		if ([title length])
			return title;
	}
	return TSLaTeXPanelDerivedTitle(shape.command);
}

- (NSString *)nameOfShape:(TSLaTeXPanelShape *)shape inButton:(TSLaTeXPanelButton *)button language:(NSString *)language
{
	NSArray<TSLaTeXPanelShape *> *usable = button.usableShapes;
	NSUInteger index = [usable indexOfObjectIdenticalTo:shape];
	if (index == NSNotFound)
		index = [usable indexOfObject:shape];
	if (index == NSNotFound)
		return [self nameOfShape:shape language:language];
	// The names of all the usable shapes of the button are told apart together, so that a name with a place added is
	// not the name of another shape either.
	NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:[usable count]];
	for (TSLaTeXPanelShape *each in usable)
		[names addObject:[self nameOfShape:each language:language]];
	NSString *format = NSLocalizedString(@"%@, shape %lu", @"LaTeX Panel: the name of a shape and its place among the button's usable shapes, when another has the same name");
	return TSLaTeXPanelDistinctNames(names, format)[index];
}

- (NSString *)usageOfShape:(TSLaTeXPanelShape *)shape language:(NSString *)language
{
	if (shape.usage != nil)
		return [shape.usage length] ? shape.usage : nil;
	if (shape.defaultCommand == nil || self.shapeEntries[shape.identifier] == nil)
		return nil;
	NSMutableArray<NSString *> *parts = [NSMutableArray array];
	NSString *mode = [self modeOfButton:[self buttonOfDefaultShape:shape.identifier] ?: @""];
	NSString *modeUsage = mode != nil ? [self usageOfMode:mode language:language] : nil;
	if ([modeUsage length])
		[parts addObject:modeUsage];
	NSString *usage = [self usageOfShapeIdentifier:shape.identifier language:language];
	if ([usage length])
		[parts addObject:usage];
	if ([shape.defaultCommand containsString:@"•"]) {
		NSString *marks = [self markUsageInLanguage:language];
		if ([marks length])
			[parts addObject:marks];
	}
	if ([parts count] == 0)
		return nil;
	// The sentences follow one another: after a full stop of East Asian text with nothing between, else a space.
	NSMutableString *text = [NSMutableString stringWithString:parts[0]];
	for (NSUInteger i = 1; i < [parts count]; i++) {
		if (![text hasSuffix:@"。"])
			[text appendString:@" "];
		[text appendString:parts[i]];
	}
	return [text copy];
}

static NSString *TSEmptyTitle(void)
{
	return NSLocalizedString(@"(Empty)", @"LaTeX Panel: the title of a button that inserts nothing");
}

- (NSString *)nameOfButton:(TSLaTeXPanelButton *)button language:(NSString *)language
{
	TSLaTeXPanelShape *shape = button.displayedShape;
	if (shape != nil)
		return [self nameOfShape:shape language:language];
	return [self faceOfButton:button language:language].title;
}

// The face of a shape TeXShop comes with as it came: its picture, else its present title (rule ii). Nil when it has
// neither.
- (nullable TSLaTeXPanelFace *)presentFaceOfShape:(TSLaTeXPanelShape *)shape group:(NSString *)group
										language:(nullable NSString *)language enabled:(BOOL)enabled
{
	NSString *name = [self nameOfShape:shape language:language];
	if (shape.pictureName != nil)
		return [[TSLaTeXPanelFace alloc] initWithTitle:@"" pictureName:shape.pictureName accessibilityLabel:name enabled:enabled];
	NSString *title = [self presentTitleOfShape:shape group:group language:language];
	if (title == nil)
		return nil;
	return [[TSLaTeXPanelFace alloc] initWithTitle:title pictureName:nil accessibilityLabel:enabled ? name : title enabled:enabled];
}

- (TSLaTeXPanelFace *)faceOfButton:(TSLaTeXPanelButton *)button language:(NSString *)language
{
	TSLaTeXPanelButton *original = [self defaultButtonWithIdentifier:button.identifier];
	TSLaTeXPanelShape *shape = button.displayedShape;
	if (shape == nil) {
		// Only drafts: the button cannot be pressed, and has the title or icon of its draft, the present title of its
		// default shape as it came (else of the first shape it came with), or a word for empty.
		// A draft given a title or an icon shows it.
		TSLaTeXPanelShape *draft = button.chosenShape ?: [button.shapes firstObject];
		if ([draft.iconName length] || [draft.title length]) {
			NSString *title = [self titleOfShape:draft group:button.group language:language];
			return [[TSLaTeXPanelFace alloc] initWithTitle:draft.shownPictureName != nil ? @"" : title pictureName:draft.shownPictureName
										accessibilityLabel:title enabled:NO];
		}
		TSLaTeXPanelShape *first = original.defaultShape ?: [original.shapes firstObject];
		TSLaTeXPanelFace *face = first != nil ? [self presentFaceOfShape:first group:button.group language:language enabled:NO] : nil;
		if (face != nil)
			return face;
		return [[TSLaTeXPanelFace alloc] initWithTitle:TSEmptyTitle() pictureName:nil accessibilityLabel:TSEmptyTitle() enabled:NO];
	}
	NSString *spoken = [self nameOfShape:shape language:language];
	// The icon of the shape (rule i), unless it shows its title; else its title (rule ii), else the name of what it
	// inserts (rule iii), else a few of its characters (rule iv). The command changed changes neither the icon nor a
	// title given.
	NSString *picture = shape.shownPictureName;
	if (picture != nil)
		return [[TSLaTeXPanelFace alloc] initWithTitle:@"" pictureName:picture accessibilityLabel:spoken enabled:YES];
	NSString *title = [self titleOfShape:shape group:button.group language:language];
	return [[TSLaTeXPanelFace alloc] initWithTitle:title pictureName:nil accessibilityLabel:spoken enabled:YES];
}

#pragma mark Matrices

- (NSInteger)rowsOfGroup:(NSString *)group
{
	return self.groupInfo[group].rows;
}

- (NSInteger)columnsOfGroup:(NSString *)group
{
	return self.groupInfo[group].columns;
}

- (NSArray<NSNumber *> *)tagsOfGroup:(NSString *)group
{
	TSLaTeXPanelCatalogGroup *info = self.groupInfo[group];
	NSMutableArray<NSNumber *> *tags = [NSMutableArray array];
	for (NSInteger tag = 0; tag < info.rows * info.columns; tag++)
		[tags addObject:@(tag)];
	return tags;
}

- (NSSize)cellSizeOfGroup:(NSString *)group language:(NSString *)language
{
	NSDictionary *sizes = (language != nil ? TSValueOfClass(self.cellSizes[language], [NSDictionary class]) : nil)
		?: TSValueOfClass(self.cellSizes[@"Base"], [NSDictionary class]);
	NSArray *size = TSValueOfClass(sizes[group], [NSArray class]);
	if ([size count] != 2)
		return NSZeroSize;
	return NSMakeSize([TSValueOfClass(size[0], [NSNumber class]) doubleValue], [TSValueOfClass(size[1], [NSNumber class]) doubleValue]);
}

- (BOOL)groupHasVariableWidth:(NSString *)group
{
	return [@[TSLaTeXPanelGroupFunctions, TSLaTeXPanelGroupEnvironments, TSLaTeXPanelGroupTypeface, TSLaTeXPanelGroupCustomized,
			  @"Chemistry", @"Numbering"] containsObject:group];
}

@end
