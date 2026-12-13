// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelCatalog.h"

NSString *const TSLaTeXPanelGroupMath = @"Math";
NSString *const TSLaTeXPanelGroupGreek = @"Greek";
NSString *const TSLaTeXPanelGroupSymbols = @"Symbols";
NSString *const TSLaTeXPanelGroupFunctions = @"Functions";
NSString *const TSLaTeXPanelGroupInternational = @"International";
NSString *const TSLaTeXPanelGroupEnvironments = @"Environments";
NSString *const TSLaTeXPanelGroupTypeface = @"Typeface";
NSString *const TSLaTeXPanelGroupCustomized = @"Customized";

const NSUInteger TSLaTeXPanelCustomLimit = 30;

// Values of the catalog, read with their types checked: a catalog that is not as made gives nil.
static id _Nullable TSValueOfClass(id _Nullable value, Class class)
{
	return [value isKindOfClass:class] ? value : nil;
}

@interface TSLaTeXPanelCatalog ()
@property (copy) NSArray<NSString *> *groups;
@property (copy) NSDictionary<NSString *, NSString *> *legacyKeys;
@property (copy) NSDictionary<NSString *, NSArray<TSLaTeXPanelButton *> *> *buttonsByGroup;
@property (copy) NSDictionary<NSString *, TSLaTeXPanelButton *> *buttonsByIdentifier;
@property (copy) NSDictionary<NSString *, NSString *> *buttonsByTag; // "group/tag"
@property (copy) NSDictionary<NSString *, NSNumber *> *tags;
@property (copy) NSDictionary<NSString *, NSNumber *> *positions;
@property (copy) NSDictionary<NSString *, NSString *> *legacyShapesKeys;
@property (copy) NSDictionary<NSString *, NSString *> *buttonsByLegacyShapesKey;
@property (copy) NSDictionary<NSString *, NSString *> *legacyTitles;
@property (copy) NSDictionary<NSString *, NSDictionary *> *legacy;
@property (copy) NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *titles;
@property (copy) NSDictionary<NSString *, NSDictionary *> *layout;
@property (copy) NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *groupTitles;
@property (copy) NSDictionary<NSString *, NSDictionary<NSString *, NSArray *> *> *cellSizes;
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
	NSMutableDictionary *legacyKeys = [NSMutableDictionary dictionary], *byGroup = [NSMutableDictionary dictionary];
	NSMutableDictionary *byIdentifier = [NSMutableDictionary dictionary], *byTag = [NSMutableDictionary dictionary];
	NSMutableDictionary *tags = [NSMutableDictionary dictionary], *positions = [NSMutableDictionary dictionary];
	NSMutableDictionary *shapesKeys = [NSMutableDictionary dictionary], *byShapesKey = [NSMutableDictionary dictionary];
	// The numbers of the former versions' shapes, fixed apart from the order of the shapes here.
	NSDictionary *formerKeys = TSValueOfClass(propertyList[@"LegacyShapesKeys"], [NSDictionary class]) ?: @{};
	for (NSString *key in formerKeys) {
		NSString *button = TSValueOfClass(formerKeys[key], [NSString class]);
		if (![key isKindOfClass:[NSString class]] || button == nil)
			continue;
		shapesKeys[button] = key;
		byShapesKey[key] = button;
	}
	NSMutableDictionary *legacyTitles = [NSMutableDictionary dictionary];
	for (id item in groups) {
		NSDictionary *group = TSValueOfClass(item, [NSDictionary class]);
		NSString *name = TSValueOfClass(group[@"Name"], [NSString class]);
		NSArray *buttons = TSValueOfClass(group[@"Buttons"], [NSArray class]);
		if (name == nil || buttons == nil)
			return nil;
		[names addObject:name];
		legacyKeys[name] = TSValueOfClass(group[@"LegacyKey"], [NSString class]) ?: name;
		NSMutableArray<TSLaTeXPanelButton *> *models = [NSMutableArray array];
		for (id entry in buttons) {
			NSDictionary *button = TSValueOfClass(entry, [NSDictionary class]);
			NSString *identifier = TSValueOfClass(button[@"ID"], [NSString class]);
			NSNumber *tag = TSValueOfClass(button[@"Tag"], [NSNumber class]);
			NSNumber *position = TSValueOfClass(button[@"Position"], [NSNumber class]);
			NSArray *shapes = TSValueOfClass(button[@"Shapes"], [NSArray class]);
			if (identifier == nil || tag == nil || position == nil || [shapes count] == 0)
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
			}
			TSLaTeXPanelButton *model = [[TSLaTeXPanelButton alloc] initWithIdentifier:identifier group:name explicitTitle:nil
																				shapes:shapeModels chosenShapeIdentifier:nil];
			[models addObject:model];
			byIdentifier[identifier] = model;
			byTag[[NSString stringWithFormat:@"%@/%@", name, tag]] = identifier;
			tags[identifier] = tag;
			positions[identifier] = position;
			NSString *legacyTitle = TSValueOfClass(button[@"LegacyTitle"], [NSString class]);
			if (legacyTitle != nil)
				legacyTitles[identifier] = legacyTitle;
		}
		byGroup[name] = models;
	}
	self.groups = names;
	self.legacyKeys = legacyKeys;
	self.buttonsByGroup = byGroup;
	self.buttonsByIdentifier = byIdentifier;
	self.buttonsByTag = byTag;
	self.tags = tags;
	self.positions = positions;
	self.legacyShapesKeys = shapesKeys;
	self.buttonsByLegacyShapesKey = byShapesKey;
	self.legacyTitles = legacyTitles;
	self.legacy = TSValueOfClass(propertyList[@"Legacy"], [NSDictionary class]) ?: @{};
	self.titles = TSValueOfClass(propertyList[@"Titles"], [NSDictionary class]) ?: @{};
	self.layout = TSValueOfClass(propertyList[@"Layout"], [NSDictionary class]) ?: @{};
	self.groupTitles = TSValueOfClass(propertyList[@"GroupTitles"], [NSDictionary class]) ?: @{};
	self.cellSizes = TSValueOfClass(propertyList[@"CellSizes"], [NSDictionary class]) ?: @{};
	return self;
}

- (NSString *)legacyKeyOfGroup:(NSString *)group
{
	return self.legacyKeys[group];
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
	for (TSLaTeXPanelShape *shape in self.buttonsByIdentifier[buttonIdentifier].shapes)
		if ([shape.identifier isEqualToString:shapeIdentifier])
			return YES;
	return NO;
}

- (NSString *)buttonIdentifierOfTag:(NSInteger)tag inGroup:(NSString *)group
{
	if ([group isEqualToString:TSLaTeXPanelGroupCustomized])
		return nil;
	return self.buttonsByTag[[NSString stringWithFormat:@"%@/%ld", group, (long)tag]];
}

- (NSInteger)tagOfButton:(NSString *)identifier
{
	NSNumber *tag = self.tags[identifier];
	return tag != nil ? [tag integerValue] : NSNotFound;
}

- (NSInteger)legacyPositionOfButton:(NSString *)identifier
{
	NSNumber *position = self.positions[identifier];
	return position != nil ? [position integerValue] : NSNotFound;
}

- (NSString *)legacyShapesKeyOfButton:(NSString *)identifier
{
	return self.legacyShapesKeys[identifier];
}

- (NSString *)buttonOfLegacyShapesKey:(NSString *)key
{
	return self.buttonsByLegacyShapesKey[key];
}

- (NSString *)legacyTitleOfButton:(NSString *)identifier
{
	return self.legacyTitles[identifier];
}

- (NSString *)legacyShapeOfButton:(NSString *)identifier number:(NSInteger)number
{
	NSArray *shapes = TSValueOfClass(TSValueOfClass(self.legacy[identifier], [NSDictionary class])[@"Shapes"], [NSArray class]);
	if (number < 0 || number >= (NSInteger)[shapes count])
		return nil;
	return TSValueOfClass(shapes[(NSUInteger)number], [NSString class]);
}

- (NSString *)legacyCommandOfButton:(NSString *)identifier
{
	return TSValueOfClass(TSValueOfClass(self.legacy[identifier], [NSDictionary class])[@"Command"], [NSString class]);
}

- (NSArray<NSString *> *)languages
{
	return [[self.titles allKeys] sortedArrayUsingSelector:@selector(compare:)];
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

- (NSString *)compiledTitleOfButton:(NSString *)identifier language:(NSString *)language
{
	NSDictionary *titles = (language != nil ? TSValueOfClass(self.titles[language], [NSDictionary class]) : nil)
		?: TSValueOfClass(self.titles[@"Base"], [NSDictionary class]);
	return TSValueOfClass(titles[identifier], [NSString class]);
}

// The title a button has while its shape inserts what it came with: its picture (the symbols), the compiled panel's
// title (functions and accents), the name of what it inserts or else the compiled title (environments and typefaces),
// or the name of what it inserts (the custom buttons TeXShop comes with).
- (nullable TSLaTeXPanelFace *)presentFaceOfShape:(TSLaTeXPanelShape *)shape group:(NSString *)group
									compiledTitle:(nullable NSString *)compiledTitle enabled:(BOOL)enabled
{
	NSString *spoken = TSLaTeXPanelPlainCommand(shape.command);
	if (shape.pictureName != nil)
		return [[TSLaTeXPanelFace alloc] initWithTitle:@"" pictureName:shape.pictureName accessibilityLabel:spoken enabled:enabled];
	NSString *defaultCommand = shape.defaultCommand ?: @"";
	NSString *title = nil;
	if ([group isEqualToString:TSLaTeXPanelGroupFunctions] || [group isEqualToString:TSLaTeXPanelGroupInternational])
		title = compiledTitle;
	else if ([group isEqualToString:TSLaTeXPanelGroupEnvironments] || [group isEqualToString:TSLaTeXPanelGroupTypeface])
		title = TSLaTeXPanelInsertedName(defaultCommand) ?: compiledTitle;
	else
		title = TSLaTeXPanelInsertedName(defaultCommand);
	if ([title length] == 0)
		return nil;
	return [[TSLaTeXPanelFace alloc] initWithTitle:title pictureName:nil accessibilityLabel:title enabled:enabled];
}

static NSString *TSBlankTitle(void)
{
	return NSLocalizedString(@"(Blank)", @"LaTeX Panel: the title of a button whose text shows nothing");
}

static NSString *TSEmptyTitle(void)
{
	return NSLocalizedString(@"(Empty)", @"LaTeX Panel: the title of a button that inserts nothing");
}

- (TSLaTeXPanelFace *)faceOfButton:(TSLaTeXPanelButton *)button compiledTitle:(NSString *)compiledTitle language:(NSString *)language
{
	TSLaTeXPanelButton *original = [self defaultButtonWithIdentifier:button.identifier];
	NSString *present = compiledTitle ?: [self compiledTitleOfButton:button.identifier language:language];
	TSLaTeXPanelShape *shape = button.displayedShape;
	if (shape == nil) {
		// Only drafts: the button cannot be pressed, and has its name, the present title of the first shape it came
		// with, or a word for empty.
		NSString *name = button.explicitTitle;
		if (name != nil)
			return [[TSLaTeXPanelFace alloc] initWithTitle:name pictureName:nil accessibilityLabel:name enabled:NO];
		TSLaTeXPanelShape *first = [original.shapes firstObject];
		TSLaTeXPanelFace *face = first != nil ? [self presentFaceOfShape:first group:button.group compiledTitle:present enabled:NO] : nil;
		if (face != nil)
			return face;
		return [[TSLaTeXPanelFace alloc] initWithTitle:TSEmptyTitle() pictureName:nil accessibilityLabel:TSEmptyTitle() enabled:NO];
	}
	NSString *name = button.explicitTitle;
	if (name != nil)
		return [[TSLaTeXPanelFace alloc] initWithTitle:name pictureName:nil accessibilityLabel:name enabled:YES];
	if (![button isCustom]) {
		// The picture of the shape, while it inserts exactly what it came with.
		NSString *picture = shape.shownPictureName;
		if (picture != nil)
			return [[TSLaTeXPanelFace alloc] initWithTitle:@"" pictureName:picture accessibilityLabel:TSLaTeXPanelPlainCommand(shape.command) enabled:YES];
		// The present title, while the shape is one the button came with and inserts what it came with.
		NSString *defaultCommand = shape.defaultCommand;
		if ([shape isDefault] && defaultCommand != nil && [shape.command isEqualToString:defaultCommand]) {
			TSLaTeXPanelFace *face = [self presentFaceOfShape:shape group:button.group compiledTitle:present enabled:YES];
			if (face != nil)
				return face;
		}
	}
	NSString *title = TSLaTeXPanelInsertedName(shape.command) ?: TSLaTeXPanelTextTitle(shape.command) ?: TSBlankTitle();
	return [[TSLaTeXPanelFace alloc] initWithTitle:title pictureName:nil accessibilityLabel:title enabled:YES];
}

- (NSDictionary *)layoutOfGroup:(NSString *)group
{
	return TSValueOfClass(self.layout[group], [NSDictionary class]) ?: @{};
}

- (NSInteger)rowsOfGroup:(NSString *)group
{
	return [TSValueOfClass([self layoutOfGroup:group][@"Rows"], [NSNumber class]) integerValue];
}

- (NSInteger)columnsOfGroup:(NSString *)group
{
	return [TSValueOfClass([self layoutOfGroup:group][@"Columns"], [NSNumber class]) integerValue];
}

- (NSArray<NSNumber *> *)tagsOfGroup:(NSString *)group
{
	return TSValueOfClass([self layoutOfGroup:group][@"Tags"], [NSArray class]) ?: @[];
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
	return [@[TSLaTeXPanelGroupFunctions, TSLaTeXPanelGroupEnvironments, TSLaTeXPanelGroupTypeface, TSLaTeXPanelGroupCustomized] containsObject:group];
}

@end
