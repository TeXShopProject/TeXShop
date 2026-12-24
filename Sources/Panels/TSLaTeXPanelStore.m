// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelStore.h"
#import <AppKit/AppKit.h>
#import "TSLibraryRepair.h"
#include <sys/stat.h>
#include <errno.h>
#include <unistd.h>
#include <stdlib.h>

NSString *const TSLaTeXPanelButtonsKey = @"LaTeXPanelButtons";
NSString *const TSLaTeXPanelLegacyShapesKey = @"LaTeXPanelShapes";
const NSInteger TSLaTeXPanelButtonsVersion = 1;
NSNotificationName const TSLaTeXPanelWillMakeMenuNotification = @"TSLaTeXPanelWillMakeMenuNotification";
NSNotificationName const TSLaTeXPanelButtonsDidChangeNotification = @"TSLaTeXPanelButtonsDidChangeNotification";
NSString *const TSLaTeXPanelChangeOriginKey = @"TSLaTeXPanelChangeOrigin";

static NSString *const TSVersionKey = @"Version";
static NSString *const TSButtonsKey = @"Buttons";
// The list of custom buttons of the former layout of the Document page: read only to put its buttons in empty places
// (migrateIfNeeded), and kept while some of them find no place.
static NSString *const TSCustomKey = @"Custom";
static NSString *const TSPlacedKey = @"Placed";
// The titles the user gave the tabs, by group (the user's page only). 6.01 keeps the key as it is.
static NSString *const TSPageTitlesKey = @"PageTitles";
static NSString *const TSImportedKey = @"ImportedCompletion";
static NSString *const TSShapesKey = @"Shapes";
static NSString *const TSRemovedKey = @"Removed";
static NSString *const TSChosenKey = @"Chosen";
static NSString *const TSTitleKey = @"Title";
static NSString *const TSIDKey = @"ID";
static NSString *const TSCommandKey = @"Command";
// What the user gives a shape besides its command (Settings › LaTeX Panel): its title, what it is for, its icon, and
// Face Title for a shape that shows its title though it has an icon.
static NSString *const TSShapeTitleKey = @"Title";
static NSString *const TSShapeUsageKey = @"Usage";
static NSString *const TSShapePictureKey = @"Picture";
static NSString *const TSShapeFaceKey = @"Face";
static NSString *const TSShapeFaceTitle = @"Title";

// The keys of an element of Shapes this version reads and writes.
static BOOL TSIsShapeKey(NSString *key)
{
	return [key isEqualToString:TSIDKey] || [key isEqualToString:TSCommandKey] || [key isEqualToString:TSShapeTitleKey]
		|| [key isEqualToString:TSShapeUsageKey] || [key isEqualToString:TSShapePictureKey] || [key isEqualToString:TSShapeFaceKey];
}

static id _Nullable TSAs(id _Nullable value, Class class)
{
	return [value isKindOfClass:class] ? value : nil;
}

// For the models (buttons, lists of identifiers); stored values are compared by TSLaTeXPanelPropertyListsEqual.
static BOOL TSSameValue(id _Nullable one, id _Nullable other)
{
	return one == other || (one != nil && other != nil && [one isEqual:other]);
}

static BOOL TSIsTruthValue(NSNumber *number)
{
	return CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID();
}

BOOL TSLaTeXPanelPropertyListsEqual(id one, id other)
{
	if (one == other)
		return YES;
	if (one == nil || other == nil)
		return NO;
	if ([one isKindOfClass:[NSNumber class]] || [other isKindOfClass:[NSNumber class]]) {
		NSNumber *first = TSAs(one, [NSNumber class]), *second = TSAs(other, [NSNumber class]);
		if (first == nil || second == nil || TSIsTruthValue(first) != TSIsTruthValue(second))
			return NO;
		if (TSIsTruthValue(first))
			return [first boolValue] == [second boolValue];
		if (CFNumberIsFloatType((__bridge CFNumberRef)first) != CFNumberIsFloatType((__bridge CFNumberRef)second))
			return NO;
		return [first isEqualToNumber:second];
	}
	if ([one isKindOfClass:[NSDictionary class]] || [other isKindOfClass:[NSDictionary class]]) {
		NSDictionary *first = TSAs(one, [NSDictionary class]), *second = TSAs(other, [NSDictionary class]);
		if (first == nil || second == nil || [first count] != [second count])
			return NO;
		for (id key in first) {
			id value = second[key];
			if (value == nil || !TSLaTeXPanelPropertyListsEqual(first[key], value))
				return NO;
		}
		return YES;
	}
	if ([one isKindOfClass:[NSArray class]] || [other isKindOfClass:[NSArray class]]) {
		NSArray *first = TSAs(one, [NSArray class]), *second = TSAs(other, [NSArray class]);
		if (first == nil || second == nil || [first count] != [second count])
			return NO;
		for (NSUInteger i = 0; i < [first count]; i++)
			if (!TSLaTeXPanelPropertyListsEqual(first[i], second[i]))
				return NO;
		return YES;
	}
	if ([one isKindOfClass:[NSString class]] || [other isKindOfClass:[NSString class]]) {
		NSString *first = TSAs(one, [NSString class]), *second = TSAs(other, [NSString class]);
		return first != nil && second != nil && [first isEqualToString:second];
	}
	return [one isEqual:other];
}

// A property list as text that tells its kinds apart (a truth value, a whole number, a fraction, a string), for
// counting what a replacement loses.
static NSString *TSTypedDescription(id _Nullable value)
{
	if (value == nil)
		return @"nil";
	if ([value isKindOfClass:[NSNumber class]]) {
		NSNumber *number = value;
		if (TSIsTruthValue(number))
			return [number boolValue] ? @"b:true" : @"b:false";
		return [(CFNumberIsFloatType((__bridge CFNumberRef)number) ? @"r:" : @"i:") stringByAppendingString:[number stringValue]];
	}
	if ([value isKindOfClass:[NSString class]])
		return [NSString stringWithFormat:@"s%lu:%@", (unsigned long)[(NSString *)value length], value];
	if ([value isKindOfClass:[NSData class]])
		return [@"d:" stringByAppendingString:[(NSData *)value base64EncodedStringWithOptions:0]];
	if ([value isKindOfClass:[NSDate class]])
		return [NSString stringWithFormat:@"t:%.17g", [(NSDate *)value timeIntervalSinceReferenceDate]];
	if ([value isKindOfClass:[NSArray class]]) {
		NSMutableArray<NSString *> *parts = [NSMutableArray array];
		for (id item in (NSArray *)value)
			[parts addObject:TSTypedDescription(item)];
		return [NSString stringWithFormat:@"a(%@)", [parts componentsJoinedByString:@","]];
	}
	if ([value isKindOfClass:[NSDictionary class]]) {
		NSDictionary *dictionary = value;
		NSMutableArray<NSString *> *parts = [NSMutableArray array];
		for (id key in dictionary)
			[parts addObject:[NSString stringWithFormat:@"%@=%@", TSTypedDescription(key), TSTypedDescription(dictionary[key])]];
		[parts sortUsingSelector:@selector(compare:)];
		return [NSString stringWithFormat:@"{%@}", [parts componentsJoinedByString:@";"]];
	}
	Class kind = [value class];
	return [NSString stringWithFormat:@"?%@:%@", kind != Nil ? NSStringFromClass(kind) : @"", value];
}

// A whole number that is not a truth value nor a fraction.
static BOOL TSIntegerOf(id _Nullable value, NSInteger *integer)
{
	NSNumber *number = TSAs(value, [NSNumber class]);
	if (number == nil || CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID() || CFNumberIsFloatType((__bridge CFNumberRef)number))
		return NO;
	*integer = [number integerValue];
	return YES;
}

static TSLaTeXPanelStoredState TSStateOfValue(id _Nullable value)
{
	if (value == nil)
		return TSLaTeXPanelStoredStateAbsent;
	NSDictionary *dictionary = TSAs(value, [NSDictionary class]);
	NSInteger version = 0;
	if (dictionary == nil || !TSIntegerOf(dictionary[TSVersionKey], &version) || version < 1)
		return TSLaTeXPanelStoredStateBroken;
	return version > TSLaTeXPanelButtonsVersion ? TSLaTeXPanelStoredStateNewer : TSLaTeXPanelStoredStateCurrent;
}

static BOOL TSIsResultOfRecord(id _Nullable record)
{
	NSString *result = TSAs(TSAs(record, [NSDictionary class])[@"Result"], [NSString class]);
	return result != nil && [@[@"imported", @"none", @"unusable", @"skipped"] containsObject:result];
}

static NSDictionary *TSSkippedRecord(void)
{
	return @{@"Result": @"skipped"};
}

// The identifier of an element of a stored list (a shape of Shapes), or of an item of Placed, if it has one.
static NSString *_Nullable TSElementIdentifier(id _Nullable element)
{
	return TSAs(TSAs(element, [NSDictionary class])[TSIDKey], [NSString class]);
}

// The key of Placed of an empty place: the group and the tag, as "Greek.30".
static NSString *TSPlaceKey(NSString *group, NSInteger tag)
{
	return [NSString stringWithFormat:@"%@.%ld", group, (long)tag];
}

// The empty places of the pages, as keys of Placed, in the order the buttons placed in them are ranked (§2.3): by the
// order of the groups, then of the tags.
static NSArray<NSString *> *TSPlaceKeys(TSLaTeXPanelCatalog *catalog)
{
	NSMutableArray<NSString *> *keys = [NSMutableArray array];
	for (NSString *group in catalog.groups) {
		[[catalog emptyTagsOfGroup:group] enumerateIndexesUsingBlock:^(NSUInteger tag, BOOL *stop) {
			[keys addObject:TSPlaceKey(group, (NSInteger)tag)];
		}];
	}
	return keys;
}

// Whether an item of Placed is one this version recognizes (§2.3 principle B): its key is an empty place of this
// version, and its value a dictionary whose ID is one of the user's. Any other item is kept as it is, unread, and
// still makes its place occupied (principle D).
static BOOL TSIsRecognizedPlaced(NSString *key, id _Nullable value, NSSet<NSString *> *places)
{
	NSString *identifier = TSElementIdentifier(value);
	return [places containsObject:key] && identifier != nil && TSLaTeXPanelIsUserIdentifier(identifier);
}

// The shapes of a button of the user's with the name earlier versions gave the whole button (Title of its entry) as
// the title of each shape that has no title of its own, so that the button shows and is found by what it showed (an
// icon given to a shape still shows); the shapes as they are for no name or an empty one (which showed the name of
// what the shape inserts).
static NSArray<TSLaTeXPanelShape *> *TSShapesWithButtonName(NSArray<TSLaTeXPanelShape *> *shapes, NSString *_Nullable name)
{
	if (![name length])
		return shapes;
	NSMutableArray<TSLaTeXPanelShape *> *named = [NSMutableArray arrayWithCapacity:[shapes count]];
	for (TSLaTeXPanelShape *shape in shapes)
		[named addObject:shape.title == nil ? [shape shapeWithTitle:name] : shape];
	return named;
}

// An item of a button of the user's under a new identifier, its shapes of the user's too (by normalized identifier, so
// that the repeats of one still name one shape, and the one chosen with them); a shape of another kind keeps its
// identifier, so that the item reads as it did.
static NSDictionary *TSItemWithNewIdentifiers(NSDictionary *item)
{
	NSMutableDictionary *copy = [item mutableCopy];
	copy[TSIDKey] = TSLaTeXPanelNewUserIdentifier();
	NSMutableArray *shapes = [NSMutableArray array];
	NSMutableDictionary<NSString *, NSString *> *renamed = [NSMutableDictionary dictionary];
	for (id element in TSAs(item[TSShapesKey], [NSArray class])) {
		NSDictionary *shape = TSAs(element, [NSDictionary class]);
		NSString *identifier = TSAs(shape[TSIDKey], [NSString class]);
		if (shape == nil || identifier == nil || !TSLaTeXPanelIsUserIdentifier(identifier)) {
			[shapes addObject:element];
			continue;
		}
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
		NSMutableDictionary *renamedShape = [shape mutableCopy];
		renamedShape[TSIDKey] = renamed[normalized] ?: (renamed[normalized] = TSLaTeXPanelNewUserIdentifier());
		[shapes addObject:renamedShape];
	}
	if (item[TSShapesKey] != nil)
		copy[TSShapesKey] = shapes;
	NSString *chosen = TSAs(item[TSChosenKey], [NSString class]);
	if (chosen != nil && renamed[TSLaTeXPanelNormalizedIdentifier(chosen)] != nil)
		copy[TSChosenKey] = renamed[TSLaTeXPanelNormalizedIdentifier(chosen)];
	return copy;
}

// Whether the container of the stored value under the key (Buttons, Placed) is absent or a dictionary.
static BOOL TSContainerIsSound(NSDictionary *_Nullable value, NSString *key)
{
	id container = value[key];
	return container == nil || [container isKindOfClass:[NSDictionary class]];
}

// A stored list (Shapes of a button) written again with what it shows changed (§2.3): `items` (normalized
// identifiers) shown now, as `elements`; `shown`, where the element of each item shown before is in `old`; `gone`,
// the items shown before and not now. The elements not shown are kept as they are:
// - an item shown before takes the place of its element, and a new one goes right after the item before it (before
//   the first item shown, when it comes first); the elements not shown keep their places;
// - the elements of an item gone go, every one of its identifier;
// - when the items shown before come in another order than their places, all the items are written in their order,
//   and the elements not shown follow in theirs (so that a repeat never comes before the element shown, nor an
//   element not shown moves among them). Every item shown before has a place: the shapes a button reads after its
//   Shapes are given places after it (entryOfButton:old:).
static NSArray *TSMergedList(NSArray *old, NSDictionary<NSString *, NSNumber *> *shown, NSSet<NSString *> *gone,
							 NSArray<NSString *> *items, NSArray *elements)
{
	NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
	NSMutableArray<NSNumber *> *order = [NSMutableArray array];
	for (NSString *item in items) {
		NSNumber *place = shown[item];
		if (place != nil) {
			[used addIndex:[place unsignedIntegerValue]];
			[order addObject:place];
		}
	}
	for (NSString *item in gone)
		if (shown[item] != nil)
			[used addIndex:[shown[item] unsignedIntegerValue]];
	BOOL (^kept)(NSUInteger) = ^BOOL(NSUInteger i) {
		if ([used containsIndex:i])
			return NO;
		NSString *identifier = TSElementIdentifier(old[i]);
		return identifier == nil || ![gone containsObject:TSLaTeXPanelNormalizedIdentifier(identifier)];
	};
	BOOL moved = NO;
	for (NSUInteger i = 1; i < [order count]; i++)
		moved = moved || [order[i] compare:order[i - 1]] == NSOrderedAscending;
	NSMutableArray *list = [NSMutableArray array];
	if (moved) {
		[list addObjectsFromArray:elements];
		for (NSUInteger i = 0; i < [old count]; i++)
			if (kept(i))
				[list addObject:old[i]];
		return list;
	}
	NSMutableDictionary<NSNumber *, NSMutableArray *> *after = [NSMutableDictionary dictionary];
	NSMutableArray *leading = [NSMutableArray array];
	NSNumber *before = nil;
	for (NSUInteger k = 0; k < [items count]; k++) {
		NSNumber *place = shown[items[k]];
		if (place != nil)
			before = place;
		if (before == nil)
			[leading addObject:elements[k]];
		else {
			if (after[before] == nil)
				after[before] = [NSMutableArray array];
			[after[before] addObject:elements[k]];
		}
	}
	NSUInteger first = [order count] ? [[order firstObject] unsignedIntegerValue] : 0;
	if ([order count] == 0)
		[list addObjectsFromArray:leading];
	for (NSUInteger i = 0; i < [old count]; i++) {
		if ([order count] && i == first)
			[list addObjectsFromArray:leading];
		NSArray *following = after[@(i)];
		if (following != nil)
			[list addObjectsFromArray:following];
		else if (kept(i))
			[list addObject:old[i]];
	}
	return list;
}

// Whether in `list` the element of each item (`elements`, of the normalized identifiers `items`) comes before every
// other element of its identifier, so that it is the one shown.
static BOOL TSElementsComeFirst(NSArray *list, NSArray<NSString *> *items, NSArray *elements)
{
	for (NSUInteger k = 0; k < [elements count]; k++) {
		NSUInteger at = [list indexOfObjectIdenticalTo:elements[k]];
		if (at == NSNotFound)
			continue;
		for (NSUInteger j = 0; j < at; j++)
			if ([TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(list[j]) ?: @"") isEqualToString:items[k]])
				return NO;
	}
	return YES;
}

// The shape a button TeXShop comes with shows when its stored entry leaves it none (§2.3): its default shape as it
// came, else the first shape it came with; nil for a button of the user's. The rule of §2.2 is then applied to it.
static TSLaTeXPanelShape *_Nullable TSRescueShapeOf(TSLaTeXPanelButton *_Nullable original)
{
	return original.defaultShape ?: [original.shapes firstObject];
}

#pragma mark - Checking a value (import and export)

@interface TSLaTeXPanelChecker : NSObject
@property (strong) TSLaTeXPanelCatalog *catalog;
@property (strong) NSMutableArray<NSString *> *problems;
@property (strong) NSMutableArray<NSNumber *> *repairs;
// The button each problem is of ("" for none), and the button being checked.
@property (strong) NSMutableArray<NSString *> *buttons;
@property (copy) NSString *button;
@end

@implementation TSLaTeXPanelChecker

- (void)addProblem:(NSString *)place repair:(TSLaTeXPanelRepair)repair
{
	[self.problems addObject:place];
	[self.repairs addObject:@(repair)];
	[self.buttons addObject:self.button];
}

- (BOOL)isKnownButton:(NSString *)identifier custom:(BOOL)custom
{
	if (TSLaTeXPanelIsUserIdentifier(identifier))
		return custom;
	return !custom && [self.catalog groupOfButton:identifier] != nil;
}

- (BOOL)isKnownShape:(NSString *)shape ofButton:(NSString *)button
{
	return TSLaTeXPanelIsUserIdentifier(shape) || [self.catalog isDefaultShape:shape ofButton:button];
}

// The shapes the button shows (normalized), as the store shows them: those it lists that are not removed, those it
// came with that are neither listed nor removed, and with none of these, the one shown in their place
// (TSRescueShapeOf).
- (NSSet<NSString *> *)shownShapesOf:(NSDictionary *)button identifier:(NSString *)identifier
{
	NSMutableSet<NSString *> *shapes = [NSMutableSet set];
	NSArray *removed = TSAs(button[TSRemovedKey], [NSArray class]) ?: @[];
	for (id item in TSAs(button[TSShapesKey], [NSArray class])) {
		NSString *shape = TSAs(TSAs(item, [NSDictionary class])[TSIDKey], [NSString class]);
		if (shape == nil || ![self isKnownShape:shape ofButton:identifier])
			continue;
		if ([self.catalog isDefaultShape:shape ofButton:identifier] && [removed containsObject:shape])
			continue;
		[shapes addObject:TSLaTeXPanelNormalizedIdentifier(shape)];
	}
	TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:identifier];
	for (TSLaTeXPanelShape *shape in original.shapes)
		if (![removed containsObject:shape.identifier])
			[shapes addObject:TSLaTeXPanelNormalizedIdentifier(shape.identifier)];
	TSLaTeXPanelShape *first = TSRescueShapeOf(original);
	if ([shapes count] == 0 && first != nil)
		[shapes addObject:TSLaTeXPanelNormalizedIdentifier(first.identifier)];
	return shapes;
}

// `hidden`: a custom button not shown, after another of the same ID.
- (void)checkButton:(NSDictionary *)button identifier:(NSString *)identifier custom:(BOOL)custom hidden:(BOOL)hidden at:(NSString *)place
{
	// What the button shows is put right by Reset Button to Default, for a button TeXShop has; a button of the user's,
	// shown or not, only by deleting it.
	TSLaTeXPanelRepair repair = hidden || TSLaTeXPanelIsUserIdentifier(identifier) ? TSLaTeXPanelRepairDeleteButton : TSLaTeXPanelRepairResetButton;
	id shapes = button[TSShapesKey];
	if (shapes != nil) {
		NSArray *list = TSAs(shapes, [NSArray class]);
		BOOL sound = list != nil;
		NSMutableSet<NSString *> *seen = [NSMutableSet set];
		NSMutableArray<NSString *> *duplicates = [NSMutableArray array];
		for (id item in list) {
			NSDictionary *shape = TSAs(item, [NSDictionary class]);
			NSString *shapeIdentifier = TSAs(shape[TSIDKey], [NSString class]);
			if (shapeIdentifier == nil) {
				sound = NO;
				continue;
			}
			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(shapeIdentifier);
			// An unknown shape is checked only as far as its outside.
			if ([self isKnownShape:shapeIdentifier ofButton:identifier] && shape[TSCommandKey] != nil && TSAs(shape[TSCommandKey], [NSString class]) == nil) {
				if ([seen containsObject:normalized]) {
					if (![duplicates containsObject:shapeIdentifier])
						[duplicates addObject:shapeIdentifier];
				} else
					sound = NO;
			}
			[seen addObject:normalized];
		}
		if (!sound)
			[self addProblem:[place stringByAppendingString:@".Shapes"] repair:repair];
		// A duplicate the button does not show: deleting the shape removes it, while the shape is in the list of the
		// button and the button keeps another shape; otherwise deleting the button, for a custom one, or Reset All.
		NSSet<NSString *> *shown = [self shownShapesOf:button identifier:identifier];
		for (NSString *duplicate in duplicates) {
			BOOL deletable = !hidden && [shown count] >= 2 && [shown containsObject:TSLaTeXPanelNormalizedIdentifier(duplicate)];
			[self addProblem:[NSString stringWithFormat:@"%@.Shapes (%@)", place, duplicate]
					  repair:deletable ? TSLaTeXPanelRepairDeleteShape : custom ? TSLaTeXPanelRepairDeleteButton : TSLaTeXPanelRepairResetAll];
		}
	}
	id removed = button[TSRemovedKey];
	if (removed != nil) {
		NSArray *list = TSAs(removed, [NSArray class]);
		BOOL sound = list != nil;
		for (id item in list)
			sound = sound && TSAs(item, [NSString class]) != nil;
		if (!sound)
			[self addProblem:[place stringByAppendingString:@".Removed"] repair:repair];
	}
	if (button[TSChosenKey] != nil && TSAs(button[TSChosenKey], [NSString class]) == nil)
		[self addProblem:[place stringByAppendingString:@".Chosen"] repair:repair];
	if (button[TSTitleKey] != nil && (!custom || TSAs(button[TSTitleKey], [NSString class]) == nil))
		[self addProblem:[place stringByAppendingString:@".Title"] repair:repair];
}

@end

static TSLaTeXPanelFileKind TSLaTeXPanelCheckValueOfButtons(id value, TSLaTeXPanelCatalog *catalog, NSArray<NSString *> **problems,
															NSArray<NSNumber *> **repairs, NSArray<NSString *> **buttonsOfProblems);

TSLaTeXPanelFileKind TSLaTeXPanelCheckValue(id value, TSLaTeXPanelCatalog *catalog, NSArray<NSString *> **problems)
{
	return TSLaTeXPanelCheckValueWithRepairs(value, catalog, problems, NULL);
}

TSLaTeXPanelFileKind TSLaTeXPanelCheckValueWithRepairs(id value, TSLaTeXPanelCatalog *catalog, NSArray<NSString *> **problems,
													   NSArray<NSNumber *> **repairs)
{
	return TSLaTeXPanelCheckValueOfButtons(value, catalog, problems, repairs, NULL);
}

// The same, with the button each problem is of ("" for none).
static TSLaTeXPanelFileKind TSLaTeXPanelCheckValueOfButtons(id value, TSLaTeXPanelCatalog *catalog, NSArray<NSString *> **problems,
															NSArray<NSNumber *> **repairs, NSArray<NSString *> **buttonsOfProblems)
{
	if (buttonsOfProblems)
		*buttonsOfProblems = @[@""];
	NSDictionary *dictionary = TSAs(value, [NSDictionary class]);
	NSInteger version = 0;
	if (dictionary == nil) {
		if (problems)
			*problems = @[@"(top level)"];
		if (repairs)
			*repairs = @[@(TSLaTeXPanelRepairResetAll)];
		return TSLaTeXPanelFileKindBroken;
	}
	if (!TSIntegerOf(dictionary[TSVersionKey], &version) || version < 1) {
		if (problems)
			*problems = @[TSVersionKey];
		if (repairs)
			*repairs = @[@(TSLaTeXPanelRepairResetAll)];
		return TSLaTeXPanelFileKindBroken;
	}
	if (version > TSLaTeXPanelButtonsVersion) {
		if (problems)
			*problems = @[TSVersionKey];
		if (repairs)
			*repairs = @[@(TSLaTeXPanelRepairResetAll)];
		return TSLaTeXPanelFileKindNewer;
	}
	TSLaTeXPanelChecker *checker = [[TSLaTeXPanelChecker alloc] init];
	checker.catalog = catalog;
	checker.problems = [NSMutableArray array];
	checker.repairs = [NSMutableArray array];
	checker.buttons = [NSMutableArray array];
	checker.button = @"";
	id buttons = dictionary[TSButtonsKey];
	if (buttons != nil && TSAs(buttons, [NSDictionary class]) == nil)
		[checker addProblem:TSButtonsKey repair:TSLaTeXPanelRepairResetAll];
	else
		for (NSString *identifier in [[(NSDictionary *)buttons allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			NSString *place = [NSString stringWithFormat:@"Buttons.%@", identifier];
			NSDictionary *button = TSAs(((NSDictionary *)buttons)[identifier], [NSDictionary class]);
			checker.button = identifier;
			if (button == nil)
				// A button that is not a dictionary: Reset Button removes it, if it is one TeXShop has.
				[checker addProblem:place repair:[checker isKnownButton:identifier custom:NO] ? TSLaTeXPanelRepairResetButton : TSLaTeXPanelRepairResetAll];
			else if ([checker isKnownButton:identifier custom:NO])
				[checker checkButton:button identifier:identifier custom:NO hidden:NO at:place];
		}
	// Placed (§2.4 the depth of the checks): the outside of every item, the inside of those recognized only. A problem
	// is put right on the button shown of its identifier: deleting a shape of it, or deleting it (which removes every
	// recognized item of its identifier), wherever it is shown. A later item of an identifier shown already is not shown.
	checker.button = @"";
	id placedValue = dictionary[TSPlacedKey];
	NSDictionary *placed = TSAs(placedValue, [NSDictionary class]);
	NSArray<NSString *> *placeKeys = TSPlaceKeys(catalog);
	NSSet<NSString *> *places = [NSSet setWithArray:placeKeys];
	if (placedValue != nil && placed == nil)
		[checker addProblem:TSPlacedKey repair:TSLaTeXPanelRepairResetAll];
	else {
		NSMutableArray<NSString *> *keys = [NSMutableArray array];
		for (NSString *key in placeKeys)
			if (placed[key] != nil)
				[keys addObject:key];
		NSMutableArray<NSString *> *others = [NSMutableArray array];
		for (id key in placed)
			if (![places containsObject:key])
				[others addObject:[key description]];
		[keys addObjectsFromArray:[others sortedArrayUsingSelector:@selector(compare:)]];
		NSMutableSet<NSString *> *placedSeen = [NSMutableSet set];
		for (NSString *key in keys) {
			id item = placed[key];
			NSString *place = [NSString stringWithFormat:@"Placed.%@", key];
			NSString *identifier = TSElementIdentifier(item);
			checker.button = identifier ?: @"";
			if (identifier == nil) {
				[checker addProblem:place repair:TSLaTeXPanelRepairResetAll];
				continue;
			}
			if (!TSIsRecognizedPlaced(key, item, places))
				continue;
			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
			BOOL hidden = [placedSeen containsObject:normalized];
			[placedSeen addObject:normalized];
			NSUInteger before = [checker.problems count];
			[checker checkButton:item identifier:identifier custom:YES hidden:hidden at:place];
			for (NSUInteger i = before; i < [checker.problems count]; i++)
				checker.problems[i] = [NSString stringWithFormat:@"%@ (%@)", checker.problems[i], identifier];
		}
	}
	if (problems)
		*problems = [checker.problems copy];
	if (repairs)
		*repairs = [checker.repairs copy];
	if (buttonsOfProblems)
		*buttonsOfProblems = [checker.buttons copy];
	return [checker.problems count] ? TSLaTeXPanelFileKindBroken : TSLaTeXPanelFileKindCurrent;
}

#pragma mark - Small value classes

@interface TSLaTeXPanelStoreWrite ()
- (instancetype)initWithPrevious:(nullable id)previous written:(nullable id)written;
@end

@implementation TSLaTeXPanelStoreWrite

- (instancetype)initWithPrevious:(id)previous written:(id)written
{
	if ((self = [super init])) {
		_previousValue = [previous copy];
		_writtenValue = [written copy];
	}
	return self;
}

@end

@interface TSLaTeXPanelReplacement ()
@property (readwrite, copy, nullable) NSString *buttonIdentifier;
@property (readwrite, getter=isDeletion) BOOL deletion;
@property (readwrite, copy, nullable) id originalValue;
@property (readwrite) TSLaTeXPanelStoredState originalState;
@property (readwrite, copy) NSDictionary<NSString *, id> *candidate;
@property (readwrite) NSUInteger changedButtonCount;
@property (readwrite) NSUInteger lostChangeCount;
@property (readwrite) NSUInteger lostUnknownItemCount;
@end

@implementation TSLaTeXPanelReplacement

- (instancetype)initPrivately
{
	return [super init];
}

- (BOOL)isRecovery
{
	return self.originalState == TSLaTeXPanelStoredStateNewer || self.originalState == TSLaTeXPanelStoredStateBroken;
}

- (BOOL)needsBackup
{
	if (self.buttonIdentifier != nil)
		return self.originalValue != nil && self.lostUnknownItemCount > 0;
	return self.originalValue != nil;
}

@end

#pragma mark - The buttons a value makes

// The buttons a stored value makes, by group and by identifier (normalized); the buttons of the user's shown in empty
// places, by group and tag, the place (key of Placed) of each by identifier (normalized), and the places Placed occupies.
@interface TSLaTeXPanelOverlay : NSObject
@property (copy) NSDictionary<NSString *, NSArray<TSLaTeXPanelButton *> *> *groups;
@property (copy) NSDictionary<NSString *, TSLaTeXPanelButton *> *buttons;
@property (copy) NSDictionary<NSString *, NSDictionary<NSNumber *, TSLaTeXPanelButton *> *> *placed;
@property (copy) NSDictionary<NSString *, NSString *> *placeKeys;
@property (copy) NSSet<NSString *> *occupied;
@end

@implementation TSLaTeXPanelOverlay
@end

@interface TSLaTeXPanelStore ()
@property (strong) NSUserDefaults *defaults;
@property (readwrite, strong) TSLaTeXPanelCatalog *catalog;
@property (copy) NSURL *libraryFolder;
@property (copy) NSURL *backupFolder;
@property (readwrite, copy, nullable) id storedValue;
@property (strong) TSLaTeXPanelOverlay *overlay;
// The empty places as keys of Placed, in their order, and the group and tag of each.
@property (copy) NSArray<NSString *> *placeKeys;
@property (copy) NSSet<NSString *> *places;
@property (copy) NSDictionary<NSString *, NSString *> *groupOfPlace;
@property (copy) NSDictionary<NSString *, NSNumber *> *tagOfPlace;
@end

@implementation TSLaTeXPanelStore

static TSLaTeXPanelStore *TSSharedStore;
static BOOL TSSharedStoreSet;

+ (TSLaTeXPanelStore *)sharedStore
{
	if (!TSSharedStoreSet) {
		TSSharedStoreSet = YES;
		TSLaTeXPanelCatalog *catalog = [TSLaTeXPanelCatalog sharedCatalog];
		if (catalog != nil)
			TSSharedStore = [[TSLaTeXPanelStore alloc] initWithDefaults:[NSUserDefaults standardUserDefaults] catalog:catalog
				libraryFolder:[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library"] isDirectory:YES]
				 backupFolder:[NSURL fileURLWithPath:TSLibraryBackupFolder() isDirectory:YES]];
	}
	return TSSharedStore;
}

+ (void)setSharedStore:(TSLaTeXPanelStore *)store
{
	TSSharedStoreSet = YES;
	TSSharedStore = store;
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults catalog:(TSLaTeXPanelCatalog *)catalog
				   libraryFolder:(NSURL *)libraryFolder backupFolder:(NSURL *)backupFolder
{
	if ((self = [super init])) {
		_defaults = defaults;
		_catalog = catalog;
		_libraryFolder = [libraryFolder copy];
		_backupFolder = [backupFolder copy];
		_placeKeys = TSPlaceKeys(catalog);
		_places = [NSSet setWithArray:_placeKeys];
		NSMutableDictionary *groups = [NSMutableDictionary dictionary], *tags = [NSMutableDictionary dictionary];
		for (NSString *group in catalog.groups)
			[[catalog emptyTagsOfGroup:group] enumerateIndexesUsingBlock:^(NSUInteger tag, BOOL *stop) {
				NSString *key = TSPlaceKey(group, (NSInteger)tag);
				if ([self->_places containsObject:key]) {
					groups[key] = group;
					tags[key] = @(tag);
				}
			}];
		_groupOfPlace = groups;
		_tagOfPlace = tags;
		_storedValue = [[defaults objectForKey:TSLaTeXPanelButtonsKey] copy];
		_overlay = [self overlayOfValue:_storedValue];
		// A change of the stored value by anything but this store is taken in at once (takeInStoredValue).
		[defaults addObserver:self forKeyPath:TSLaTeXPanelButtonsKey options:0 context:NULL];
	}
	return self;
}

- (void)dealloc
{
	[_defaults removeObserver:self forKeyPath:TSLaTeXPanelButtonsKey];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
	__weak TSLaTeXPanelStore *weakSelf = self;
	if ([NSThread isMainThread])
		[self takeInStoredValue];
	else
		dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf takeInStoredValue]; });
}

- (TSLaTeXPanelStoredState)state
{
	return TSStateOfValue(self.storedValue);
}

- (BOOL)isReadOnly
{
	TSLaTeXPanelStoredState state = self.state;
	return state == TSLaTeXPanelStoredStateNewer || state == TSLaTeXPanelStoredStateBroken;
}

- (void)postChangeWithOrigin:(TSLaTeXPanelChangeOrigin)origin
{
	[[NSNotificationCenter defaultCenter] postNotificationName:TSLaTeXPanelButtonsDidChangeNotification object:self
													  userInfo:@{TSLaTeXPanelChangeOriginKey: @(origin)}];
}

- (BOOL)takeInStoredValue
{
	NSAssert([NSThread isMainThread], @"The LaTeX Panel's buttons are read and written on the main thread");
	id value = [self.defaults objectForKey:TSLaTeXPanelButtonsKey];
	if (TSLaTeXPanelPropertyListsEqual(value, self.storedValue))
		return NO;
	self.storedValue = value;
	self.overlay = [self overlayOfValue:value];
	[self postChangeWithOrigin:TSLaTeXPanelChangeOriginExternal];
	return YES;
}

#pragma mark Overlay

- (BOOL)isDefaultShape:(NSString *)shape ofButton:(TSLaTeXPanelButton *_Nullable)original
{
	for (TSLaTeXPanelShape *own in original.shapes)
		if ([own.identifier isEqualToString:shape])
			return YES;
	return NO;
}

// The shapes an entry of the stored value shows over the button TeXShop comes with (nil for one the user added), in
// their order, and the place in Shapes of the element of each shape listed and shown (by normalized identifier). The
// first element of an identifier is the one used, and the later ones are not shown. A command that is not text is not
// used: the shape inserts what it came with, or is a draft for a shape of the user's. The shapes TeXShop comes with
// that the entry neither lists nor removed follow: a shape added in a later version reaches buttons the user changed.
// `rescued`: no shape was left, and the default shape TeXShop comes with (else its first) is shown in their place
// (TSRescueShapeOf). The entry is not changed.
- (NSArray<TSLaTeXPanelShape *> *)shapesOfEntry:(NSDictionary *_Nullable)entry original:(TSLaTeXPanelButton *_Nullable)original
										places:(NSDictionary<NSString *, NSNumber *> *_Nullable *_Nullable)places rescued:(BOOL *_Nullable)rescued
{
	NSMutableSet<NSString *> *removed = [NSMutableSet set];
	for (id item in TSAs(entry[TSRemovedKey], [NSArray class]))
		if ([item isKindOfClass:[NSString class]] && [self isDefaultShape:item ofButton:original])
			[removed addObject:item];
	NSArray *listed = TSAs(entry[TSShapesKey], [NSArray class]);
	NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
	NSMutableDictionary<NSString *, NSNumber *> *shown = [NSMutableDictionary dictionary];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	for (NSUInteger i = 0; i < [listed count]; i++) {
		NSDictionary *shape = TSAs(listed[i], [NSDictionary class]);
		NSString *shapeIdentifier = TSAs(shape[TSIDKey], [NSString class]);
		if (shapeIdentifier == nil)
			continue;
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(shapeIdentifier);
		if ([seen containsObject:normalized])
			continue;
		NSString *command = TSAs(shape[TSCommandKey], [NSString class]);
		TSLaTeXPanelShape *own = [self isDefaultShape:shapeIdentifier ofButton:original] ? [original shapeWithIdentifier:shapeIdentifier] : nil;
		if (own != nil) {
			[seen addObject:normalized];
			if ([removed containsObject:shapeIdentifier])
				continue;
			shown[normalized] = @(i);
			[shapes addObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:own.identifier command:command ?: own.command defaultCommand:own.defaultCommand
																 pictureName:own.pictureName title:TSAs(shape[TSShapeTitleKey], [NSString class])
																	   usage:TSAs(shape[TSShapeUsageKey], [NSString class])
																	iconName:TSAs(shape[TSShapePictureKey], [NSString class])
																prefersTitle:[TSAs(shape[TSShapeFaceKey], [NSString class]) isEqualToString:TSShapeFaceTitle]]];
		} else if (TSLaTeXPanelIsUserIdentifier(shapeIdentifier)) {
			[seen addObject:normalized];
			shown[normalized] = @(i);
			[shapes addObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:shapeIdentifier command:command ?: @"" defaultCommand:nil pictureName:nil
																	   title:TSAs(shape[TSShapeTitleKey], [NSString class])
																	   usage:TSAs(shape[TSShapeUsageKey], [NSString class])
																	iconName:TSAs(shape[TSShapePictureKey], [NSString class])
																prefersTitle:[TSAs(shape[TSShapeFaceKey], [NSString class]) isEqualToString:TSShapeFaceTitle]]];
		}
	}
	for (TSLaTeXPanelShape *own in original.shapes)
		if (![seen containsObject:own.identifier] && ![removed containsObject:own.identifier])
			[shapes addObject:own];
	TSLaTeXPanelShape *first = TSRescueShapeOf(original);
	BOOL none = [shapes count] == 0 && first != nil;
	if (none)
		[shapes addObject:first];
	if (places)
		*places = shown;
	if (rescued)
		*rescued = none;
	return shapes;
}

// A button as an entry of the stored value makes it over the one TeXShop comes with (nil for one the user added).
// What cannot be used is left out of what is shown; the entry itself is not changed.
- (TSLaTeXPanelButton *)button:(NSString *)identifier group:(NSString *)group original:(TSLaTeXPanelButton *_Nullable)original entry:(id _Nullable)value
{
	NSDictionary *entry = TSAs(value, [NSDictionary class]);
	if (entry == nil && original != nil)
		return original;
	NSArray<TSLaTeXPanelShape *> *shapes = [self shapesOfEntry:entry original:original places:NULL rescued:NULL];
	NSString *chosen = TSAs(entry[TSChosenKey], [NSString class]);
	// A button of the user's in an empty place (original nil) may have the name earlier versions gave the whole button:
	// it is the title of each of its shapes that has none of its own (TSShapesWithButtonName), and goes once it is written.
	if (original == nil)
		shapes = TSShapesWithButtonName(shapes, TSAs(entry[TSTitleKey], [NSString class]));
	// The default shape is the catalog's, never read from the entry (a Default there is a key this version does not know).
	return [[TSLaTeXPanelButton alloc] initWithIdentifier:identifier group:group shapes:shapes chosenShapeIdentifier:chosen
								   defaultShapeIdentifier:original.defaultShapeIdentifier];
}

- (TSLaTeXPanelOverlay *)overlayOfValue:(id _Nullable)value
{
	TSLaTeXPanelStoredState state = TSStateOfValue(value);
	NSDictionary *dictionary = state == TSLaTeXPanelStoredStateCurrent || state == TSLaTeXPanelStoredStateNewer ? value : nil;
	NSDictionary *entries = TSAs(dictionary[TSButtonsKey], [NSDictionary class]);
	NSMutableDictionary *groups = [NSMutableDictionary dictionary], *buttons = [NSMutableDictionary dictionary];
	for (NSString *group in self.catalog.groups) {
		NSMutableArray *list = [NSMutableArray array];
		for (TSLaTeXPanelButton *original in [self.catalog defaultButtonsOfGroup:group]) {
			TSLaTeXPanelButton *button = [self button:original.identifier group:group original:original entry:entries[original.identifier]];
			[list addObject:button];
			buttons[button.identifier] = button;
		}
		groups[group] = list;
	}
	// The buttons of the user's in empty places (§2.3): Placed not of its kind is not read at all. Each place with a key
	// is occupied; an item recognized is shown unless its identifier is shown already, by an item in an earlier place.
	// What cannot be used in it is left out (a button of drafts only, with no usable shape).
	NSDictionary *placedValue = TSAs(dictionary[TSPlacedKey], [NSDictionary class]);
	NSMutableDictionary<NSString *, NSMutableDictionary<NSNumber *, TSLaTeXPanelButton *> *> *placed = [NSMutableDictionary dictionary];
	NSMutableDictionary<NSString *, NSString *> *placeKeys = [NSMutableDictionary dictionary];
	NSMutableSet<NSString *> *occupied = [NSMutableSet set];
	for (NSString *key in self.placeKeys) {
		id item = placedValue[key];
		if (item == nil)
			continue;
		[occupied addObject:key];
		if (!TSIsRecognizedPlaced(key, item, self.places))
			continue;
		NSString *identifier = TSElementIdentifier(item);
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
		if (buttons[normalized] != nil)
			continue;
		NSString *group = self.groupOfPlace[key];
		TSLaTeXPanelButton *button = [self button:identifier group:group original:nil entry:item];
		if (placed[group] == nil)
			placed[group] = [NSMutableDictionary dictionary];
		placed[group][self.tagOfPlace[key]] = button;
		buttons[normalized] = button;
		placeKeys[normalized] = key;
	}
	TSLaTeXPanelOverlay *overlay = [[TSLaTeXPanelOverlay alloc] init];
	overlay.groups = groups;
	overlay.buttons = buttons;
	overlay.placed = placed;
	overlay.placeKeys = placeKeys;
	overlay.occupied = occupied;
	return overlay;
}

#pragma mark Reading

- (NSArray<TSLaTeXPanelButton *> *)buttonsOfGroup:(NSString *)group
{
	return self.overlay.groups[group] ?: @[];
}

- (TSLaTeXPanelButton *)buttonWithIdentifier:(NSString *)identifier
{
	return self.overlay.buttons[TSLaTeXPanelNormalizedIdentifier(identifier)];
}

- (TSLaTeXPanelButton *)buttonOfTag:(NSInteger)tag inGroup:(NSString *)group
{
	NSString *identifier = [self.catalog buttonIdentifierOfTag:tag inGroup:group];
	return identifier != nil ? [self buttonWithIdentifier:identifier] : nil;
}

- (BOOL)canChangeGroup:(NSString *)group
{
	[self takeInStoredValue];
	if (self.readOnly)
		return NO;
	NSDictionary *current = self.state == TSLaTeXPanelStoredStateCurrent ? self.storedValue : nil;
	return TSContainerIsSound(current, TSButtonsKey);
}

- (BOOL)canChangeButton:(NSString *)identifier
{
	[self takeInStoredValue];
	// A button of the user's shown in an empty place is written in Placed.
	if (self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)] != nil)
		return self.canChangePlacedButtons;
	NSString *group = TSLaTeXPanelIsUserIdentifier(identifier) ? nil : [self.catalog groupOfButton:identifier];
	return group != nil && [self canChangeGroup:group];
}

- (BOOL)canChangePlacedButtons
{
	[self takeInStoredValue];
	if (self.readOnly)
		return NO;
	NSDictionary *current = self.state == TSLaTeXPanelStoredStateCurrent ? self.storedValue : nil;
	return TSContainerIsSound(current, TSPlacedKey);
}

#pragma mark Empty places

- (NSDictionary<NSNumber *, TSLaTeXPanelButton *> *)placedButtonsOfGroup:(NSString *)group
{
	return self.overlay.placed[group] ?: @{};
}

- (TSLaTeXPanelButton *)placedButtonOfTag:(NSInteger)tag inGroup:(NSString *)group
{
	return self.overlay.placed[group][@(tag)];
}

- (BOOL)isPlacedButton:(NSString *)identifier group:(NSString **)group tag:(NSInteger *)tag
{
	NSString *key = self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)];
	if (group)
		*group = key != nil ? self.groupOfPlace[key] : nil;
	if (tag)
		*tag = key != nil ? [self.tagOfPlace[key] integerValue] : NSNotFound;
	return key != nil;
}

- (BOOL)isEmptyPlace:(NSInteger)tag inGroup:(NSString *)group
{
	return [self.places containsObject:TSPlaceKey(group, tag)];
}

- (BOOL)isPlaceOccupied:(NSInteger)tag inGroup:(NSString *)group
{
	return [self.overlay.occupied containsObject:TSPlaceKey(group, tag)];
}

- (BOOL)canAddButtonAtTag:(NSInteger)tag inGroup:(NSString *)group
{
	return self.canChangePlacedButtons && [self isEmptyPlace:tag inGroup:group] && ![self isPlaceOccupied:tag inGroup:group];
}

- (BOOL)canMoveButton:(NSString *)identifier
{
	[self takeInStoredValue];
	if (self.readOnly || self.state != TSLaTeXPanelStoredStateCurrent)
		return NO;
	NSDictionary *current = self.storedValue;
	NSString *key = self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)];
	return key != nil && TSContainerIsSound(current, TSPlacedKey) && [self recognizedItemCountOf:identifier in:current] == 1;
}

- (BOOL)canMoveButton:(NSString *)identifier toTag:(NSInteger)tag
{
	if (![self canMoveButton:identifier])
		return NO;
	NSString *group = nil;
	[self isPlacedButton:identifier group:&group tag:NULL];
	return group != nil && [self isEmptyPlace:tag inGroup:group] && ![self isPlaceOccupied:tag inGroup:group];
}

- (BOOL)canDeleteButton:(NSString *)identifier
{
	[self takeInStoredValue];
	if (self.readOnly)
		return NO;
	NSDictionary *current = self.state == TSLaTeXPanelStoredStateCurrent ? self.storedValue : @{};
	return [self value:current deletingButton:identifier] != nil;
}

- (BOOL)isBlankToDelete:(NSString *)identifier
{
	[self takeInStoredValue];
	if (self.state != TSLaTeXPanelStoredStateCurrent)
		return NO;
	NSDictionary *placed = TSAs(self.storedValue[TSPlacedKey], [NSDictionary class]);
	for (NSString *key in placed) {
		if (!TSIsRecognizedPlaced(key, placed[key], self.places) || !TSLaTeXPanelIdentifiersMatch(TSElementIdentifier(placed[key]), identifier))
			continue;
		NSDictionary *entry = placed[key];
		// A name earlier versions gave the whole button is something written too.
		if ([TSAs(entry[TSTitleKey], [NSString class]) length])
			return NO;
		TSLaTeXPanelButton *button = [self button:identifier group:self.groupOfPlace[key] original:nil entry:entry];
		for (TSLaTeXPanelShape *shape in button.shapes)
			if (![shape isBlank])
				return NO;
		// What this version does not read in the item (unknown keys, shapes left out) is not judged blank.
		NSUInteger listed = [TSAs(entry[TSShapesKey], [NSArray class]) count];
		if (listed != [button.shapes count] || entry[TSShapesKey] == nil)
			return NO;
		for (NSString *field in entry)
			if (![@[TSIDKey, TSShapesKey, TSChosenKey, TSTitleKey] containsObject:field])
				return NO;
	}
	return YES;
}

// How many recognized raw items have the identifier (§2.3 principle B): items of Placed whose keys are empty places,
// in a Placed of its kind.
- (NSUInteger)recognizedItemCountOf:(NSString *)identifier in:(NSDictionary *_Nullable)current
{
	NSUInteger count = 0;
	NSDictionary *placed = TSAs(current[TSPlacedKey], [NSDictionary class]);
	for (NSString *key in placed)
		if (TSIsRecognizedPlaced(key, placed[key], self.places) && TSLaTeXPanelIdentifiersMatch(TSElementIdentifier(placed[key]), identifier))
			count++;
	return count;
}

- (NSDictionary *_Nullable)storedDictionary
{
	return self.state == TSLaTeXPanelStoredStateCurrent || self.state == TSLaTeXPanelStoredStateNewer ? self.storedValue : nil;
}

// The stored item of a button TeXShop comes with (§3.1 the marks): its value in Buttons; nil for none, for a container
// not of its kind, and for a button of the user's.
- (id _Nullable)storedItemOfDefaultButton:(NSString *)identifier
{
	if (TSLaTeXPanelIsUserIdentifier(identifier) || [self.catalog groupOfButton:identifier] == nil)
		return nil;
	return TSAs([self storedDictionary][TSButtonsKey], [NSDictionary class])[identifier];
}

- (BOOL)isButtonContentChanged:(NSString *)identifier
{
	id item = [self storedItemOfDefaultButton:identifier];
	if (item == nil)
		return NO;
	NSDictionary *entry = TSAs(item, [NSDictionary class]);
	if (entry == nil)
		return YES;
	for (id key in entry)
		if (![key isEqual:TSChosenKey])
			return YES;
	return NO;
}

- (BOOL)isButtonChoiceChanged:(NSString *)identifier
{
	return TSAs([self storedItemOfDefaultButton:identifier], [NSDictionary class])[TSChosenKey] != nil;
}

- (BOOL)hasStoredEntryForButton:(NSString *)identifier
{
	return [self isButtonContentChanged:identifier] || [self isButtonChoiceChanged:identifier];
}

- (BOOL)isButtonChanged:(NSString *)identifier
{
	TSLaTeXPanelButton *button = [self buttonWithIdentifier:identifier];
	TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:identifier];
	return button != nil && ![button isEqual:original];
}

#pragma mark Writing

// Every write: the stored value read again and taken in when it is not the one last seen, the change made on it, and
// the stored value read once more just before it is written. A value that changes meanwhile makes the change again
// on it, three times at most. A change that leaves the value as it is writes nothing. The first write with no record
// of completion.plist records that it was skipped (an explicit change comes first).
- (nullable TSLaTeXPanelStoreWrite *)writeWithOrigin:(TSLaTeXPanelChangeOrigin)origin exhausted:(BOOL *_Nullable)exhausted
												make:(NSDictionary *_Nullable (^)(NSDictionary *current))make
{
	NSAssert([NSThread isMainThread], @"The LaTeX Panel's buttons are read and written on the main thread");
	if (exhausted)
		*exhausted = NO;
	for (int attempt = 0; attempt < 3; attempt++) {
		[self takeInStoredValue];
		if (self.readOnly)
			return nil;
		NSDictionary *current = self.state == TSLaTeXPanelStoredStateCurrent ? self.storedValue : @{};
		NSDictionary *made = make(current);
		if (made == nil)
			return nil;
		NSMutableDictionary *value = [made mutableCopy];
		value[TSVersionKey] = @(TSLaTeXPanelButtonsVersion);
		NSMutableDictionary *compared = [current mutableCopy];
		compared[TSVersionKey] = @(TSLaTeXPanelButtonsVersion);
		if (TSLaTeXPanelPropertyListsEqual(value, compared))
			return nil;
		if (origin != TSLaTeXPanelChangeOriginMigration && value[TSImportedKey] == nil)
			value[TSImportedKey] = TSSkippedRecord();
		if (!TSLaTeXPanelPropertyListsEqual([self.defaults objectForKey:TSLaTeXPanelButtonsKey], self.storedValue))
			continue;
		return [self write:[value copy] origin:origin];
	}
	if (exhausted)
		*exhausted = YES;
	return nil;
}

- (TSLaTeXPanelStoreWrite *)write:(nullable id)value origin:(TSLaTeXPanelChangeOrigin)origin
{
	id previous = self.storedValue;
	// The value last seen is the one written, before the defaults tell of the change.
	self.storedValue = value;
	self.overlay = [self overlayOfValue:value];
	if (value != nil)
		[self.defaults setObject:value forKey:TSLaTeXPanelButtonsKey];
	else
		[self.defaults removeObjectForKey:TSLaTeXPanelButtonsKey];
	[self postChangeWithOrigin:origin];
	return [[TSLaTeXPanelStoreWrite alloc] initWithPrevious:previous written:value];
}

// The shortest Shapes that reads as `full` does (§2.3), `full` holding the element of each shape shown (`elements`,
// of `shapes`, in their order) and the elements not shown in their places. Elements of shapes are left out from the
// end only: a shape left out is added after those listed, as TeXShop has it. Each one left out must be an ID alone of
// a shape TeXShop comes with, at its command, and come after every element not shown (else that element would move);
// and the list read again (with `removed`) must show `shapes`, each by its element kept, so that none comes after a
// repeat of it nor in another order. `full` itself when nothing can be left out.
- (NSArray *)shortestListOf:(NSArray *)full shapes:(NSArray<TSLaTeXPanelShape *> *)shapes elements:(NSArray *)elements
				   original:(TSLaTeXPanelButton *_Nullable)original removed:(NSArray *)removed
{
	NSUInteger count = [elements count];
	NSInteger lastHidden = -1;
	for (NSUInteger i = 0; i < [full count]; i++)
		if ([elements indexOfObjectIdenticalTo:full[i]] == NSNotFound)
			lastHidden = (NSInteger)i;
	// How many elements from the end may be left out, at most, as each is.
	NSUInteger keep = count;
	while (keep > 0) {
		TSLaTeXPanelShape *shape = shapes[keep - 1];
		NSDictionary *element = TSAs(elements[keep - 1], [NSDictionary class]);
		NSUInteger at = [full indexOfObjectIdenticalTo:elements[keep - 1]];
		TSLaTeXPanelShape *own = [self isDefaultShape:shape.identifier ofButton:original] ? [original shapeWithIdentifier:shape.identifier] : nil;
		if (own == nil || [element count] != 1 || ![TSAs(element[TSIDKey], [NSString class]) isEqualToString:shape.identifier]
			|| ![own isEqual:shape] || at == NSNotFound || (NSInteger)at <= lastHidden)
			break;
		keep--;
	}
	for (; keep < count; keep++) {
		NSMutableArray *candidate = [full mutableCopy];
		for (NSUInteger k = keep; k < count; k++)
			[candidate removeObjectIdenticalTo:elements[k]];
		NSDictionary<NSString *, NSNumber *> *places = nil;
		NSArray<TSLaTeXPanelShape *> *read = [self shapesOfEntry:@{TSShapesKey: candidate, TSRemovedKey: removed} original:original
														   places:&places rescued:NULL];
		BOOL same = [read isEqualToArray:shapes];
		for (NSUInteger k = 0; same && k < keep; k++) {
			NSNumber *place = places[TSLaTeXPanelNormalizedIdentifier(shapes[k].identifier)];
			same = place != nil && [candidate indexOfObjectIdenticalTo:elements[k]] == [place unsignedIntegerValue];
		}
		if (same)
			return candidate;
	}
	return full;
}

// What the stored value keeps of a button: what differs from the button TeXShop comes with, and whatever this
// version does not know in the entry it had (`old`), and what the entry does not show. Empty for a button TeXShop
// comes with that is as it came, with no shape kept as chosen and nothing else in its entry.
- (NSDictionary *)entryOfButton:(TSLaTeXPanelButton *)button old:(NSDictionary *_Nullable)old
{
	TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:button.identifier];
	// A button of the user's in an empty place keeps its ID and name.
	BOOL custom = [button isCustom] || original == nil;
	NSSet<NSString *> *known = custom ? [NSSet setWithArray:@[TSIDKey, TSShapesKey, TSRemovedKey, TSChosenKey, TSTitleKey]]
		: [NSSet setWithArray:@[TSShapesKey, TSRemovedKey, TSChosenKey]];
	NSMutableDictionary *entry = [NSMutableDictionary dictionary];
	for (NSString *key in old)
		if (![known containsObject:key])
			entry[key] = old[key];

	// The shapes the entry showed, and where their elements are in Shapes.
	NSArray *oldList = TSAs(old[TSShapesKey], [NSArray class]) ?: @[];
	NSDictionary<NSString *, NSNumber *> *places = nil;
	BOOL rescued = NO;
	NSArray<TSLaTeXPanelShape *> *before = [self shapesOfEntry:old original:original places:&places rescued:&rescued];
	NSMutableDictionary<NSString *, NSNumber *> *shown = [places mutableCopy];
	// The shapes it came with that Shapes does not list are read after it: they have their places there, after every
	// element not shown, and a change keeps those elements where they are.
	if (!rescued) {
		NSMutableArray *read = [oldList mutableCopy];
		for (TSLaTeXPanelShape *shape in before) {
			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(shape.identifier);
			if (shown[normalized] == nil) {
				shown[normalized] = @([read count]);
				[read addObject:@{TSIDKey: shape.identifier}];
			}
		}
		oldList = read;
	}
	// The shape shown in place of none comes out of Removed with what it showed, over the first element of its
	// identifier (an empty command, say) where there is one.
	NSNumber *slot = nil;
	if (rescued) {
		NSString *first = [before firstObject].identifier;
		for (NSUInteger i = 0; slot == nil && i < [oldList count]; i++)
			if (TSLaTeXPanelIdentifiersMatch(TSElementIdentifier(oldList[i]), first))
				slot = @(i);
		if (slot != nil)
			shown[TSLaTeXPanelNormalizedIdentifier(first)] = slot;
	}
	NSMutableSet<NSString *> *gone = [NSMutableSet set];
	NSMutableDictionary<NSString *, TSLaTeXPanelShape *> *shapesBefore = [NSMutableDictionary dictionary];
	for (TSLaTeXPanelShape *shape in before) {
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(shape.identifier);
		[gone addObject:normalized];
		shapesBefore[normalized] = shape;
	}
	for (TSLaTeXPanelShape *shape in button.shapes)
		[gone removeObject:TSLaTeXPanelNormalizedIdentifier(shape.identifier)];

	NSMutableArray *removed = [NSMutableArray array];
	for (TSLaTeXPanelShape *own in original.shapes)
		if ([button shapeWithIdentifier:own.identifier] == nil)
			[removed addObject:own.identifier];
	for (id item in TSAs(old[TSRemovedKey], [NSArray class]))
		if (![item isKindOfClass:[NSString class]] || ![self isDefaultShape:item ofButton:original])
			[removed addObject:item];

	NSMutableArray<NSString *> *items = [NSMutableArray array];
	NSMutableArray<NSDictionary *> *elements = [NSMutableArray array];
	for (NSUInteger i = 0; i < [button.shapes count]; i++) {
		TSLaTeXPanelShape *shape = button.shapes[i];
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(shape.identifier);
		NSMutableDictionary *item = [NSMutableDictionary dictionary];
		NSNumber *place = shown[normalized];
		// The element of the shape rescued keeps what it has but its ID and command (§2.3).
		BOOL rescuedElement = place != nil && [place isEqual:slot];
		NSDictionary *oldShape = place != nil ? TSAs(oldList[[place unsignedIntegerValue]], [NSDictionary class]) : nil;
		for (NSString *key in oldShape)
			if (!TSIsShapeKey(key))
				item[key] = oldShape[key];
		item[TSIDKey] = shape.identifier;
		BOOL own = [self isDefaultShape:shape.identifier ofButton:original];
		NSString *defaultCommand = [original shapeWithIdentifier:shape.identifier].defaultCommand;
		if (!own || defaultCommand == nil || ![shape.command isEqualToString:defaultCommand])
			item[TSCommandKey] = shape.command;
		if (shape.title != nil)
			item[TSShapeTitleKey] = shape.title;
		if (shape.usage != nil)
			item[TSShapeUsageKey] = shape.usage;
		if (shape.iconName != nil)
			item[TSShapePictureKey] = shape.iconName;
		if (shape.prefersTitle)
			item[TSShapeFaceKey] = TSShapeFaceTitle;
		// A shape not changed keeps its element as it is, whatever it holds (a command that is not text, say).
		NSDictionary *element = item;
		if (oldShape != nil && !rescuedElement && [shapesBefore[normalized] isEqual:shape] && !TSLaTeXPanelPropertyListsEqual(oldShape, item))
			element = oldShape;
		[items addObject:normalized];
		[elements addObject:element];
	}
	// The shapes at the end that are as they came need not be listed, as far as the list reads the same (§2.3).
	NSArray *list = [self shortestListOf:TSMergedList(oldList, shown, gone, items, elements) shapes:button.shapes
								elements:elements original:original removed:removed];
	if ([list count])
		entry[TSShapesKey] = list;

	if ([removed count])
		entry[TSRemovedKey] = removed;

	if (button.chosenShapeIdentifier != nil)
		entry[TSChosenKey] = button.chosenShapeIdentifier;
	if (custom) {
		// The name of the whole button of earlier versions is in the titles of its shapes now (TSShapesWithButtonName).
		NSString *oldIdentifier = TSAs(old[TSIDKey], [NSString class]);
		entry[TSIDKey] = TSLaTeXPanelIdentifiersMatch(oldIdentifier, button.identifier) ? oldIdentifier : button.identifier;
	}
	return entry;
}

// What Reset Button leaves of the entry of a button TeXShop comes with (§2.3, §3.1). The shapes it came with fill, in
// their order, the places of the first elements of the shapes it came with (removed or not) and of the elements of the
// shapes of the user's, each an ID alone with the keys its own element held besides ID and Command; those
// beyond them follow at the end, and places left over go. The shapes of the user's go with every element of their
// identifier, and the choice goes, whatever it names. What the button does not show stays where it was, as it was:
// the later elements of an identifier, shapes and keys this version does not know, removed shapes it does not know.
// What is not of its kind and only this puts right (a title of a button that is not custom, an element without an ID,
// a choice that is not text) goes. When those places would put a shape after a repeat of it, the shapes come first and
// what the button does not show follows as it was. The list is then shortened as when saving (shortestListOf:). Nil
// when nothing is left.
- (NSDictionary *_Nullable)entryResettingButton:(TSLaTeXPanelButton *)original old:(NSDictionary *_Nullable)old
{
	NSSet<NSString *> *setBack = [NSSet setWithArray:@[TSIDKey, TSShapesKey, TSRemovedKey, TSChosenKey, TSTitleKey]];
	NSMutableDictionary *entry = [NSMutableDictionary dictionary];
	for (NSString *key in old)
		if (![setBack containsObject:key])
			entry[key] = old[key];

	NSMutableArray *list = [NSMutableArray array];
	for (id item in TSAs(old[TSShapesKey], [NSArray class]))
		if (TSElementIdentifier(item) != nil)
			[list addObject:item];
	NSMutableArray *removed = [NSMutableArray array];
	for (id item in TSAs(old[TSRemovedKey], [NSArray class]))
		if ([item isKindOfClass:[NSString class]] && ![self isDefaultShape:item ofButton:original])
			[removed addObject:item];
	// The places the shapes set back fill: the first element of each shape it came with, removed before or not, and
	// every element of a shape of the user's, which goes. Filling the first of them keeps each element not shown where
	// it was when the shapes are enough, and puts each shape no later than the places of its own alone would.
	NSMutableDictionary<NSString *, NSNumber *> *own = [NSMutableDictionary dictionary];
	NSMutableIndexSet *places = [NSMutableIndexSet indexSet];
	NSMutableSet<NSString *> *seen = [NSMutableSet set], *gone = [NSMutableSet set];
	for (NSUInteger i = 0; i < [list count]; i++) {
		NSString *identifier = TSElementIdentifier(list[i]) ?: @"";
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
		BOOL isDefault = [self isDefaultShape:identifier ofButton:original];
		BOOL isUser = TSLaTeXPanelIsUserIdentifier(identifier);
		if (isUser) {
			// The places the shapes of the user's leave are places for the shapes set back too (§2.3).
			[gone addObject:normalized];
			[places addIndex:i];
		} else if (isDefault && ![seen containsObject:normalized]) {
			[seen addObject:normalized];
			[places addIndex:i];
			own[normalized] = @(i);
		}
	}
	NSMutableArray<NSString *> *items = [NSMutableArray array];
	NSMutableArray<NSDictionary *> *elements = [NSMutableArray array];
	for (TSLaTeXPanelShape *shape in original.shapes) {
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(shape.identifier);
		NSNumber *place = own[normalized];
		NSMutableDictionary *element = [NSMutableDictionary dictionary];
		NSDictionary *oldShape = place != nil ? list[[place unsignedIntegerValue]] : nil;
		for (NSString *key in oldShape)
			if (!TSIsShapeKey(key))
				element[key] = oldShape[key];
		element[TSIDKey] = shape.identifier;
		[items addObject:normalized];
		[elements addObject:[element copy]];
	}
	// The shapes set back fill those places in the order they came with; those beyond them follow at the end, where the
	// shapes not listed are read (so that they need not be listed), and places left over go. The elements not shown
	// keep their places, as they were, but the elements of the shapes of the user's, which go with them (§3.1).
	NSMutableArray *merged = [NSMutableArray array];
	NSUInteger next = 0;
	for (NSUInteger i = 0; i < [list count]; i++) {
		if ([places containsIndex:i]) {
			if (next < [elements count])
				[merged addObject:elements[next++]];
		} else if (![gone containsObject:TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(list[i]) ?: @"")])
			[merged addObject:list[i]];
	}
	while (next < [elements count])
		[merged addObject:elements[next++]];
	// Refilled so, a shape may come after a repeat of its identifier (the place of varnothing behind the repeat of it
	// that followed the first), and the repeat would be shown in its place. Then the shapes come first in the order
	// they came with, and what the button does not show follows as it was: the order shown and every element are kept,
	// though not the places of the elements not shown.
	if (!TSElementsComeFirst(merged, items, elements)) {
		merged = [elements mutableCopy];
		for (NSUInteger i = 0; i < [list count]; i++)
			if (![places containsIndex:i] && ![gone containsObject:TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(list[i]) ?: @"")])
				[merged addObject:list[i]];
	}
	// As when saving, the shapes at the end that are as they came need not be listed, as far as the list reads the same.
	merged = [[self shortestListOf:merged shapes:original.shapes elements:elements original:original removed:removed] mutableCopy];
	if ([merged count])
		entry[TSShapesKey] = merged;
	if ([removed count])
		entry[TSRemovedKey] = removed;
	return [entry count] ? entry : nil;
}

// Nil, for no write, when the container under the key is not of its kind: only Import and Reset All replace it.
- (NSDictionary *_Nullable)value:(NSDictionary *)current setting:(NSString *)key to:(id _Nullable)value
{
	if (!TSContainerIsSound(current, key))
		return nil;
	NSMutableDictionary *next = [current mutableCopy];
	next[key] = value;
	return next;
}

- (nullable TSLaTeXPanelStoreWrite *)modifyButton:(NSString *)identifier origin:(TSLaTeXPanelChangeOrigin)origin
										   using:(TSLaTeXPanelButton *_Nullable (^)(TSLaTeXPanelButton *current))change
{
	return [self writeWithOrigin:origin exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		TSLaTeXPanelButton *button = [self buttonWithIdentifier:identifier];
		TSLaTeXPanelButton *changed = button != nil ? change(button) : nil;
		if (changed == nil || !TSLaTeXPanelIdentifiersMatch(changed.identifier, button.identifier))
			return nil;
		// A button of the user's shown in an empty place: its item in Placed, the others as they are.
		NSString *place = self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)];
		if (place != nil) {
			if (!TSContainerIsSound(current, TSPlacedKey))
				return nil;
			NSMutableDictionary *placed = [TSAs(current[TSPlacedKey], [NSDictionary class]) mutableCopy] ?: [NSMutableDictionary dictionary];
			placed[place] = [self entryOfButton:changed old:TSAs(placed[place], [NSDictionary class])];
			return [self value:current setting:TSPlacedKey to:placed];
		}
		if (TSLaTeXPanelIsUserIdentifier(identifier))
			return nil;
		NSMutableDictionary *buttons = [TSAs(current[TSButtonsKey], [NSDictionary class]) mutableCopy] ?: [NSMutableDictionary dictionary];
		NSDictionary *entry = [self entryOfButton:changed old:TSAs(buttons[identifier], [NSDictionary class])];
		buttons[identifier] = [entry count] ? entry : nil;
		return [self value:current setting:TSButtonsKey to:[buttons count] ? buttons : nil];
	}];
}

- (TSLaTeXPanelStoreWrite *)updateButton:(TSLaTeXPanelButton *)button
{
	return [self modifyButton:button.identifier origin:TSLaTeXPanelChangeOriginSettings using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
		return button;
	}];
}

- (TSLaTeXPanelStoreWrite *)modifyButton:(NSString *)identifier using:(TSLaTeXPanelButton *(^)(TSLaTeXPanelButton *current))change
{
	return [self modifyButton:identifier origin:TSLaTeXPanelChangeOriginSettings using:change];
}

- (TSLaTeXPanelStoreWrite *)removeShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier
{
	return [self modifyButton:buttonIdentifier origin:TSLaTeXPanelChangeOriginSettings using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
		TSLaTeXPanelShape *shape = [current shapeWithIdentifier:shapeIdentifier];
		if (shape == nil || [current.shapes count] < 2)
			return nil;
		NSMutableArray<TSLaTeXPanelShape *> *shapes = [current.shapes mutableCopy];
		[shapes removeObject:shape];
		TSLaTeXPanelButton *button = [current buttonWithShapes:shapes];
		return TSLaTeXPanelIdentifiersMatch(current.chosenShapeIdentifier, shape.identifier) ? [button buttonWithChosenShapeIdentifier:nil] : button;
	}];
}

- (TSLaTeXPanelShape *)usableShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier
{
	[self takeInStoredValue];
	TSLaTeXPanelShape *shape = [[self buttonWithIdentifier:buttonIdentifier] shapeWithIdentifier:shapeIdentifier];
	return [shape isUsable] ? shape : nil;
}

- (TSLaTeXPanelChoice)chooseShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier
{
	[self takeInStoredValue];
	TSLaTeXPanelButton *button = [self buttonWithIdentifier:buttonIdentifier];
	TSLaTeXPanelShape *shape = [button shapeWithIdentifier:shapeIdentifier];
	if (![shape isUsable])
		return TSLaTeXPanelChoiceUnavailable;
	// Read only, or the buttons of its group stored in a container that is not of its kind: inserted, not kept.
	if (![self canChangeButton:buttonIdentifier])
		return TSLaTeXPanelChoiceNotSaved;
	// The shape kept, or when none is kept the implicit one (§2.2): choosing it again writes nothing.
	NSString *kept = button.chosenShapeIdentifier ?: button.implicitShape.identifier;
	if (TSLaTeXPanelIdentifiersMatch(kept, shape.identifier))
		return TSLaTeXPanelChoiceUnchanged;
	TSLaTeXPanelStoreWrite *write = [self modifyButton:buttonIdentifier origin:TSLaTeXPanelChangeOriginPanel using:^TSLaTeXPanelButton *(TSLaTeXPanelButton *current) {
		TSLaTeXPanelShape *now = [current shapeWithIdentifier:shapeIdentifier];
		return [now isUsable] ? [current buttonWithChosenShapeIdentifier:now.identifier] : nil;
	}];
	if (write != nil)
		return TSLaTeXPanelChoiceSaved;
	TSLaTeXPanelShape *now = [[self buttonWithIdentifier:buttonIdentifier] shapeWithIdentifier:shapeIdentifier];
	if (![now isUsable])
		return TSLaTeXPanelChoiceUnavailable;
	return self.readOnly ? TSLaTeXPanelChoiceNotSaved : TSLaTeXPanelChoiceUnchanged;
}

// Placed without the recognized items of the identifiers (normalized); nil when nothing is left.
- (NSDictionary *_Nullable)placedOf:(NSDictionary *)current without:(NSSet<NSString *> *)identifiers
{
	NSMutableDictionary *placed = [TSAs(current[TSPlacedKey], [NSDictionary class]) mutableCopy];
	for (NSString *key in [placed allKeys])
		if (TSIsRecognizedPlaced(key, placed[key], self.places) && [identifiers containsObject:TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(placed[key]))])
			[placed removeObjectForKey:key];
	return [placed count] ? placed : nil;
}

// The stored value with Placed as given (nil for none: Placed left empty goes, placedOf:without:).
- (NSDictionary *)value:(NSDictionary *)current settingPlaced:(NSDictionary *_Nullable)placed
{
	NSMutableDictionary *next = [current mutableCopy];
	next[TSPlacedKey] = placed;
	return next;
}

// The stored value with a button deleted (§2.1 the range of deleting, §2.3): a button of the user's (a UUID) shown in an
// empty place, with every recognized item of its identifier in Placed, those not shown too, in one write; what is not
// recognized stays (principle D). Nil when the button is not shown, is one TeXShop comes with, or Placed is not of its
// kind.
- (NSDictionary *_Nullable)value:(NSDictionary *)current deletingButton:(NSString *)identifier
{
	if ([self buttonWithIdentifier:identifier] == nil || !TSLaTeXPanelIsUserIdentifier(identifier) || !TSContainerIsSound(current, TSPlacedKey))
		return nil;
	return [self value:current settingPlaced:[self placedOf:current without:[NSSet setWithObject:TSLaTeXPanelNormalizedIdentifier(identifier)]]];
}

// The recognized items a deletion removes, counted by their keys with places (recognizedItemsOf:).
- (NSUInteger)removedItemsFrom:(id _Nullable)current to:(id _Nullable)candidate
{
	NSDictionary *before = [self recognizedItemsOf:current], *after = [self recognizedItemsOf:candidate];
	NSUInteger removed = 0;
	for (NSString *key in before)
		if (after[key] == nil)
			removed++;
	return removed;
}

- (TSLaTeXPanelReplacement *)replacementDeletingButton:(NSString *)identifier
{
	NSAssert([NSThread isMainThread], @"The LaTeX Panel's buttons are read and written on the main thread");
	[self takeInStoredValue];
	if (self.readOnly)
		return nil;
	NSDictionary *current = self.state == TSLaTeXPanelStoredStateCurrent ? self.storedValue : @{};
	NSDictionary *made = [self value:current deletingButton:identifier];
	if (made == nil)
		return nil;
	NSMutableDictionary *value = [made mutableCopy];
	value[TSVersionKey] = @(TSLaTeXPanelButtonsVersion);
	NSMutableDictionary *compared = [current mutableCopy];
	compared[TSVersionKey] = @(TSLaTeXPanelButtonsVersion);
	if (TSLaTeXPanelPropertyListsEqual(value, compared))
		return nil;
	if (value[TSImportedKey] == nil)
		value[TSImportedKey] = TSSkippedRecord();
	TSLaTeXPanelReplacement *replacement = [[TSLaTeXPanelReplacement alloc] initPrivately];
	replacement.buttonIdentifier = identifier;
	replacement.deletion = YES;
	replacement.originalValue = self.storedValue;
	replacement.originalState = self.state;
	replacement.candidate = value;
	replacement.changedButtonCount = 0;
	replacement.lostChangeCount = [self removedItemsFrom:current to:value];
	replacement.lostUnknownItemCount = [self lostUnknownItemsFrom:current to:value];
	return replacement;
}

- (TSLaTeXPanelStoreWrite *)deleteButton:(NSString *)identifier
{
	return [self writeWithOrigin:TSLaTeXPanelChangeOriginSettings exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		NSDictionary *made = [self value:current deletingButton:identifier];
		// What would lose unknown items is asked first (replacementDeletingButton:).
		if (made == nil || [self lostUnknownItemsFrom:current to:made] > 0)
			return nil;
		return made;
	}];
}

// The stored value with a button of the user's put in an empty place (§2.3): the place must be one of this version
// and not occupied, Placed sound, and the identifier no other recognized item's.
- (NSDictionary *_Nullable)value:(NSDictionary *)current placingButton:(TSLaTeXPanelButton *)button atPlace:(NSString *)key
{
	if (![self.places containsObject:key] || !TSContainerIsSound(current, TSPlacedKey) || current[TSPlacedKey][key] != nil
		|| !TSLaTeXPanelIsUserIdentifier(button.identifier) || [self recognizedItemCountOf:button.identifier in:current] > 0)
		return nil;
	NSMutableDictionary *placed = [TSAs(current[TSPlacedKey], [NSDictionary class]) mutableCopy] ?: [NSMutableDictionary dictionary];
	TSLaTeXPanelButton *placedButton = [[TSLaTeXPanelButton alloc] initWithIdentifier:button.identifier group:self.groupOfPlace[key]
		shapes:button.shapes chosenShapeIdentifier:button.chosenShapeIdentifier];
	placed[key] = [self entryOfButton:placedButton old:nil];
	return [self value:current settingPlaced:placed];
}

- (TSLaTeXPanelStoreWrite *)placeButton:(TSLaTeXPanelButton *)button atTag:(NSInteger)tag inGroup:(NSString *)group
{
	NSString *key = TSPlaceKey(group, tag);
	return [self writeWithOrigin:TSLaTeXPanelChangeOriginSettings exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		return [self value:current placingButton:button atPlace:key];
	}];
}

- (TSLaTeXPanelStoreWrite *)addButtonAtTag:(NSInteger)tag inGroup:(NSString *)group button:(TSLaTeXPanelButton **)made
{
	TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:@"" defaultCommand:nil pictureName:nil];
	TSLaTeXPanelButton *button = [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:group
																 shapes:@[shape] chosenShapeIdentifier:nil];
	TSLaTeXPanelStoreWrite *write = [self placeButton:button atTag:tag inGroup:group];
	if (made)
		*made = write != nil ? [self buttonWithIdentifier:button.identifier] : nil;
	return write;
}

// The stored value with a button of the user's moved to another empty place of its page (§2.3 the condition of
// moving): its item takes the new key as it is (value and ID unchanged). Nil when the button is not shown in an empty
// place, another recognized item has its identifier (moving could change which one is shown), the place is not an
// empty place of the same page or is occupied, or Placed is not sound.
- (NSDictionary *_Nullable)value:(NSDictionary *)current movingButton:(NSString *)identifier toTag:(NSInteger)tag
{
	NSString *from = self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)];
	NSDictionary *placed = TSAs(current[TSPlacedKey], [NSDictionary class]);
	if (from == nil || placed == nil || placed[from] == nil)
		return nil;
	NSString *to = TSPlaceKey(self.groupOfPlace[from], tag);
	if (![self.places containsObject:to] || placed[to] != nil || [self recognizedItemCountOf:identifier in:current] != 1)
		return nil;
	NSMutableDictionary *moved = [placed mutableCopy];
	moved[to] = placed[from];
	[moved removeObjectForKey:from];
	return [self value:current settingPlaced:moved];
}

// The stored value with two buttons of the user's of the same page in each other's places: their items, as they are,
// under each other's keys. Nil unless both can be moved.
- (NSDictionary *_Nullable)value:(NSDictionary *)current swappingButton:(NSString *)identifier withButton:(NSString *)other
{
	NSString *one = self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)];
	NSString *two = self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(other)];
	NSDictionary *placed = TSAs(current[TSPlacedKey], [NSDictionary class]);
	if (one == nil || two == nil || [one isEqualToString:two] || placed == nil || placed[one] == nil || placed[two] == nil
		|| ![self.groupOfPlace[one] isEqualToString:self.groupOfPlace[two] ?: @""]
		|| [self recognizedItemCountOf:identifier in:current] != 1 || [self recognizedItemCountOf:other in:current] != 1)
		return nil;
	NSMutableDictionary *swapped = [placed mutableCopy];
	swapped[one] = placed[two];
	swapped[two] = placed[one];
	return [self value:current settingPlaced:swapped];
}

- (BOOL)canSwapButton:(NSString *)identifier withButton:(NSString *)other
{
	if (![self canMoveButton:identifier] || ![self canMoveButton:other])
		return NO;
	return [self value:self.storedValue swappingButton:identifier withButton:other] != nil;
}

- (TSLaTeXPanelStoreWrite *)swapButton:(NSString *)identifier withButton:(NSString *)other
{
	return [self writeWithOrigin:TSLaTeXPanelChangeOriginSettings exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		return [self value:current swappingButton:identifier withButton:other];
	}];
}

- (TSLaTeXPanelStoreWrite *)moveButton:(NSString *)identifier toTag:(NSInteger)tag
{
	return [self writeWithOrigin:TSLaTeXPanelChangeOriginSettings exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		return [self value:current movingButton:identifier toTag:tag];
	}];
}

// The stored value with a button TeXShop comes with set back (Reset Button), and the entry it had (nil for none);
// nil when nothing is to be written.
- (NSDictionary *_Nullable)value:(NSDictionary *)current resettingButton:(NSString *)identifier entry:(NSDictionary *_Nullable *_Nonnull)entry
{
	*entry = nil;
	if (TSLaTeXPanelIsUserIdentifier(identifier) || ![self hasStoredEntryForButton:identifier])
		return nil;
	TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:identifier];
	if (original == nil)
		return nil;
	NSMutableDictionary *buttons = [TSAs(current[TSButtonsKey], [NSDictionary class]) mutableCopy];
	NSDictionary *old = TSAs(buttons[identifier], [NSDictionary class]);
	*entry = old;
	buttons[identifier] = [self entryResettingButton:original old:old];
	return [self value:current setting:TSButtonsKey to:[buttons count] ? buttons : nil];
}

// What Reset Button loses that the button does not show (§3.1): each later element of a shape of the user's (the
// shapes of the user's go with every element of their identifier) once, with what it holds, and the unknown items of
// the stored value that go besides.
- (NSUInteger)lostItemsResettingButton:(NSString *)identifier entry:(NSDictionary *_Nullable)entry
								  from:(NSDictionary *)current to:(NSDictionary *)candidate
{
	NSMutableArray *repeats = [NSMutableArray array];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	for (id item in TSAs(entry[TSShapesKey], [NSArray class])) {
		NSString *shape = TSElementIdentifier(item);
		if (shape == nil || !TSLaTeXPanelIsUserIdentifier(shape))
			continue;
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(shape);
		if ([seen containsObject:normalized])
			[repeats addObject:item];
		[seen addObject:normalized];
	}
	// The unknown items inside those repeats are counted with them.
	NSDictionary *alone = @{TSButtonsKey: @{identifier: @{TSShapesKey: repeats}}};
	NSCountedSet *inRepeats = [self unknownItemsOf:alone];
	NSCountedSet *before = [self unknownItemsOf:current], *after = [self unknownItemsOf:candidate];
	NSUInteger lost = [repeats count];
	for (NSString *item in before) {
		NSInteger gone = (NSInteger)[before countForObject:item] - (NSInteger)[after countForObject:item] - (NSInteger)[inRepeats countForObject:item];
		if (gone > 0)
			lost += (NSUInteger)gone;
	}
	return lost;
}

- (TSLaTeXPanelReplacement *)replacementResettingButton:(NSString *)identifier
{
	NSAssert([NSThread isMainThread], @"The LaTeX Panel's buttons are read and written on the main thread");
	[self takeInStoredValue];
	if (self.readOnly)
		return nil;
	NSDictionary *current = self.state == TSLaTeXPanelStoredStateCurrent ? self.storedValue : @{};
	NSDictionary *entry = nil;
	NSDictionary *made = [self value:current resettingButton:identifier entry:&entry];
	if (made == nil)
		return nil;
	NSMutableDictionary *value = [made mutableCopy];
	value[TSVersionKey] = @(TSLaTeXPanelButtonsVersion);
	NSMutableDictionary *compared = [current mutableCopy];
	compared[TSVersionKey] = @(TSLaTeXPanelButtonsVersion);
	if (TSLaTeXPanelPropertyListsEqual(value, compared))
		return nil;
	if (value[TSImportedKey] == nil)
		value[TSImportedKey] = TSSkippedRecord();
	TSLaTeXPanelReplacement *replacement = [[TSLaTeXPanelReplacement alloc] initPrivately];
	replacement.buttonIdentifier = identifier;
	replacement.originalValue = self.storedValue;
	replacement.originalState = self.state;
	replacement.candidate = value;
	replacement.changedButtonCount = 1;
	replacement.lostChangeCount = [self isButtonChanged:identifier] ? 1 : 0;
	replacement.lostUnknownItemCount = [self lostItemsResettingButton:identifier entry:entry from:current to:value];
	return replacement;
}

- (TSLaTeXPanelStoreWrite *)resetButton:(NSString *)identifier
{
	if (TSLaTeXPanelIsUserIdentifier(identifier) || [self.catalog defaultButtonWithIdentifier:identifier] == nil)
		return nil;
	return [self writeWithOrigin:TSLaTeXPanelChangeOriginSettings exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		NSDictionary *entry = nil;
		NSDictionary *made = [self value:current resettingButton:identifier entry:&entry];
		// What would lose unknown items is asked first (replacementResettingButton:).
		if (made == nil || [self lostItemsResettingButton:identifier entry:entry from:current to:made] > 0)
			return nil;
		return made;
	}];
}

- (TSLaTeXPanelStoreWrite *)restoreValue:(id)value expecting:(id)expected
{
	NSAssert([NSThread isMainThread], @"The LaTeX Panel's buttons are read and written on the main thread");
	[self takeInStoredValue];
	if (self.readOnly || !TSLaTeXPanelPropertyListsEqual(self.storedValue, expected))
		return nil;
	id record = TSAs(self.storedValue, [NSDictionary class])[TSImportedKey];
	NSMutableDictionary *restored = [TSAs(value, [NSDictionary class]) mutableCopy];
	if (value != nil && restored == nil)
		return nil;
	if (restored == nil && record == nil)
		return [self write:nil origin:TSLaTeXPanelChangeOriginUndo];
	if (restored == nil)
		restored = [@{TSVersionKey: @(TSLaTeXPanelButtonsVersion)} mutableCopy];
	restored[TSImportedKey] = record;
	if (TSLaTeXPanelPropertyListsEqual(restored, self.storedValue))
		return nil;
	return [self write:[restored copy] origin:TSLaTeXPanelChangeOriginUndo];
}

#pragma mark The user's page

- (NSString *)titleOfGroup:(NSString *)group language:(NSString *)language
{
	NSString *given = [group isEqualToString:TSLaTeXPanelGroupUser] ? [self givenPageTitle] : @"";
	return [given length] ? given : [self.catalog titleOfGroup:group language:language];
}

// The title given to the user's page; empty for none. One written outside TeXShop may have lines.
- (NSString *)givenPageTitle
{
	NSString *title = TSAs(TSAs([self storedDictionary][TSPageTitlesKey], [NSDictionary class])[TSLaTeXPanelGroupUser], [NSString class]);
	return title != nil ? [TSLaTeXPanelPage titleOnOneLine:title] : @"";
}

- (TSLaTeXPanelPage *)userPage
{
	NSString *group = TSLaTeXPanelGroupUser;
	// Without one given, none: loaded in another language, the page has the title of that language.
	return [[TSLaTeXPanelPage alloc] initWithTitle:[self givenPageTitle]
										   buttons:[self placedButtonsOfGroup:group] columns:[self.catalog columnsOfGroup:group]];
}

// The title to keep for the user's page: none for an empty one or the catalog's, which then follows the language.
- (nullable NSString *)keptPageTitle:(nullable NSString *)title
{
	return [title length] && ![title isEqualToString:[self.catalog titleOfGroup:TSLaTeXPanelGroupUser language:self.catalog.currentLanguage]] ? title : nil;
}

// What the stored value has of the user's page: its items of Placed and its title.
- (NSDictionary *)userPartOf:(NSDictionary *)current
{
	NSMutableDictionary *items = [NSMutableDictionary dictionary], *part = [NSMutableDictionary dictionary];
	NSDictionary *placed = TSAs(current[TSPlacedKey], [NSDictionary class]);
	// An item of a place this version does not have is not the page's.
	for (NSString *key in placed)
		if ([self.groupOfPlace[key] isEqualToString:TSLaTeXPanelGroupUser])
			items[key] = placed[key];
	part[TSPlacedKey] = items;
	part[TSTitleKey] = TSAs(current[TSPageTitlesKey], [NSDictionary class])[TSLaTeXPanelGroupUser];
	return part;
}

- (NSDictionary *)userPageContents
{
	return [self userPartOf:[self storedDictionary] ?: @{}];
}

- (BOOL)isUserPageOccupied
{
	return [(NSDictionary *)self.userPageContents[TSPlacedKey] count] > 0;
}

- (nullable TSLaTeXPanelStoreWrite *)writeUserPart:(NSDictionary *_Nullable (^)(NSDictionary *part))change origin:(TSLaTeXPanelChangeOrigin)origin
										  previous:(NSDictionary *_Nullable *_Nullable)previous
{
	__block NSDictionary *before = nil;
	TSLaTeXPanelStoreWrite *write = [self writeWithOrigin:origin exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		if (!TSContainerIsSound(current, TSPlacedKey))
			return nil;
		NSDictionary *old = [self userPartOf:current], *part = change(old);
		if (part == nil)
			return nil;
		before = old;
		NSMutableDictionary *placed = [TSAs(current[TSPlacedKey], [NSDictionary class]) mutableCopy] ?: [NSMutableDictionary dictionary];
		[placed removeObjectsForKeys:[(NSDictionary *)old[TSPlacedKey] allKeys]];
		[placed addEntriesFromDictionary:part[TSPlacedKey] ?: @{}];
		NSMutableDictionary *next = [[self value:current settingPlaced:[placed count] ? placed : nil] mutableCopy];
		NSMutableDictionary *titles = [TSAs(current[TSPageTitlesKey], [NSDictionary class]) mutableCopy] ?: [NSMutableDictionary dictionary];
		titles[TSLaTeXPanelGroupUser] = part[TSTitleKey];
		next[TSPageTitlesKey] = [titles count] ? titles : nil;
		return next;
	}];
	if (previous)
		*previous = write != nil ? before : nil;
	return write;
}

- (TSLaTeXPanelStoreWrite *)replaceUserPage:(TSLaTeXPanelPage *)page expecting:(NSDictionary *)expected previous:(NSDictionary **)previous
{
	NSMutableDictionary *part = [NSMutableDictionary dictionary], *items = [NSMutableDictionary dictionary];
	for (NSNumber *tag in page.buttons)
		items[TSPlaceKey(TSLaTeXPanelGroupUser, [tag integerValue])] = [self entryOfButton:page.buttons[tag] old:nil];
	part[TSPlacedKey] = items;
	part[TSTitleKey] = [self keptPageTitle:page.title];
	return [self writeUserPart:^NSDictionary *(NSDictionary *before) { return TSLaTeXPanelPropertyListsEqual(before, expected) ? part : nil; } origin:TSLaTeXPanelChangeOriginSettings previous:previous];
}

- (TSLaTeXPanelStoreWrite *)restoreUserPage:(NSDictionary *)stored previous:(NSDictionary **)previous
{
	return [self writeUserPart:^(NSDictionary *before) { return stored; } origin:TSLaTeXPanelChangeOriginUndo previous:previous];
}

- (TSLaTeXPanelStoreWrite *)renameUserPage:(NSString *)title
{
	return [self writeUserPart:^(NSDictionary *before) {
		NSMutableDictionary *part = [before mutableCopy];
		part[TSTitleKey] = [self keptPageTitle:title];
		return part;
	} origin:TSLaTeXPanelChangeOriginSettings previous:NULL];
}

#pragma mark Replacing

// The record of completion.plist a replacement keeps: the present one; from a newer version's value only a sound
// one; else that it was skipped.
- (NSDictionary *)recordKeptFrom:(id _Nullable)value state:(TSLaTeXPanelStoredState)state
{
	id record = TSAs(value, [NSDictionary class])[TSImportedKey];
	if (state == TSLaTeXPanelStoredStateCurrent && record != nil)
		return record;
	if (state == TSLaTeXPanelStoredStateNewer && TSIsResultOfRecord(record))
		return record;
	return TSSkippedRecord();
}

// Descriptions of what this version does not know in a value, each with its place, kind and value: keys, buttons,
// list elements, shapes, removed shapes, keys inside the elements of known shapes, and values not of their kind.
- (NSCountedSet<NSString *> *)unknownItemsOf:(id _Nullable)value
{
	NSCountedSet *items = [NSCountedSet set];
	NSDictionary *dictionary = TSAs(value, [NSDictionary class]);
	void (^add)(NSString *, id) = ^(NSString *place, id item) {
		[items addObject:[NSString stringWithFormat:@"%@=%@", place, TSTypedDescription(item)]];
	};
	void (^button)(NSString *, NSDictionary *, BOOL) = ^(NSString *place, NSDictionary *entry, BOOL custom) {
		NSString *identifier = custom ? entry[TSIDKey] : [place substringFromIndex:2];
		TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:identifier];
		NSSet *known = custom ? [NSSet setWithArray:@[TSIDKey, TSShapesKey, TSRemovedKey, TSChosenKey, TSTitleKey]]
			: [NSSet setWithArray:@[TSShapesKey, TSRemovedKey, TSChosenKey]];
		for (NSString *key in entry)
			if (![known containsObject:key])
				add([NSString stringWithFormat:@"%@.%@", place, key], entry[key]);
		// A title of a button that is not custom is an unknown key already, counted once.
		for (NSString *key in custom ? @[TSChosenKey, TSTitleKey] : @[TSChosenKey])
			if (entry[key] != nil && TSAs(entry[key], [NSString class]) == nil)
				add([NSString stringWithFormat:@"%@.%@", place, key], entry[key]);
		// A choice of a shape the button cannot have (neither its own nor the user's).
		NSString *choice = TSAs(entry[TSChosenKey], [NSString class]);
		if (choice != nil && !TSLaTeXPanelIsUserIdentifier(choice) && ![self isDefaultShape:choice ofButton:original])
			add([place stringByAppendingString:@".Chosen"], choice);
		if (entry[TSShapesKey] != nil && TSAs(entry[TSShapesKey], [NSArray class]) == nil)
			add([place stringByAppendingString:@".Shapes"], entry[TSShapesKey]);
		for (id item in TSAs(entry[TSShapesKey], [NSArray class])) {
			NSDictionary *element = TSAs(item, [NSDictionary class]);
			NSString *shape = TSAs(element[TSIDKey], [NSString class]);
			if (shape == nil || (!TSLaTeXPanelIsUserIdentifier(shape) && ![self isDefaultShape:shape ofButton:original])) {
				add([place stringByAppendingString:@".Shapes"], item);
				continue;
			}
			NSString *at = [NSString stringWithFormat:@"%@.Shapes[%@]", place, TSLaTeXPanelNormalizedIdentifier(shape)];
			for (NSString *key in element)
				if (!TSIsShapeKey(key) || (![key isEqualToString:TSIDKey] && TSAs(element[key], [NSString class]) == nil))
					add([NSString stringWithFormat:@"%@.%@", at, key], element[key]);
		}
		if (entry[TSRemovedKey] != nil && TSAs(entry[TSRemovedKey], [NSArray class]) == nil)
			add([place stringByAppendingString:@".Removed"], entry[TSRemovedKey]);
		for (id item in TSAs(entry[TSRemovedKey], [NSArray class]))
			if (![item isKindOfClass:[NSString class]] || ![self isDefaultShape:item ofButton:original])
				add([place stringByAppendingString:@".Removed"], item);
	};
	for (NSString *key in dictionary)
		if (![@[TSVersionKey, TSButtonsKey, TSPlacedKey, TSPageTitlesKey, TSImportedKey] containsObject:key])
			add([@"T:" stringByAppendingString:[key description]], dictionary[key]);
	id buttonsValue = dictionary[TSButtonsKey];
	NSDictionary *buttons = TSAs(buttonsValue, [NSDictionary class]);
	if (buttonsValue != nil && buttons == nil)
		add(@"B", buttonsValue);
	for (NSString *identifier in buttons) {
		NSDictionary *entry = TSAs(buttons[identifier], [NSDictionary class]);
		if (entry != nil && [[self.catalog groupOfButton:identifier] length] && !TSLaTeXPanelIsUserIdentifier(identifier))
			button([@"B:" stringByAppendingString:identifier], entry, NO);
		else
			add([@"B:" stringByAppendingString:[identifier description]], buttons[identifier]);
	}
	id placedValue = dictionary[TSPlacedKey];
	NSDictionary *placed = TSAs(placedValue, [NSDictionary class]);
	if (placedValue != nil && placed == nil)
		add(@"P", placedValue);
	for (id key in placed) {
		if ([key isKindOfClass:[NSString class]] && TSIsRecognizedPlaced(key, placed[key], self.places))
			button([NSString stringWithFormat:@"P:%@:%@", key, TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(placed[key]))], placed[key], YES);
		else
			add([@"P:" stringByAppendingString:[key description]], placed[key]);
	}
	return items;
}

// How many unknown items a value loses when `candidate` takes its place.
- (NSUInteger)lostUnknownItemsFrom:(id _Nullable)current to:(id _Nullable)candidate
{
	NSCountedSet *before = [self unknownItemsOf:current], *after = [self unknownItemsOf:candidate];
	NSUInteger gone = 0;
	for (NSString *item in before)
		if ([before countForObject:item] > [after countForObject:item])
			gone += [before countForObject:item] - [after countForObject:item];
	return gone;
}

// The recognized raw items of a value (§2.3 principle B, §2.4 the confirmation), each under a key with its place, and
// what is compared: B:<ID> for an entry of Buttons; P:<place>:<ID> for an item of Placed. A container absent or not of
// its kind reads as TeXShop comes with it: no entry, no item.
- (NSDictionary<NSString *, id> *)recognizedItemsOf:(id _Nullable)value
{
	NSDictionary *dictionary = TSAs(value, [NSDictionary class]);
	NSMutableDictionary<NSString *, id> *items = [NSMutableDictionary dictionary];
	NSDictionary *buttons = TSAs(dictionary[TSButtonsKey], [NSDictionary class]);
	for (id key in buttons)
		if ([key isKindOfClass:[NSString class]] && [self.catalog groupOfButton:key] != nil)
			items[[@"B:" stringByAppendingString:key]] = buttons[key];
	NSDictionary *placed = TSAs(dictionary[TSPlacedKey], [NSDictionary class]);
	for (id key in placed)
		if ([key isKindOfClass:[NSString class]] && TSIsRecognizedPlaced(key, placed[key], self.places))
			items[[NSString stringWithFormat:@"P:%@:%@", key, TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(placed[key]))]] = placed[key];
	return items;
}

- (TSLaTeXPanelReplacement *)replacementWithCandidate:(NSDictionary *)candidate
{
	TSLaTeXPanelReplacement *replacement = [[TSLaTeXPanelReplacement alloc] initPrivately];
	replacement.originalValue = self.storedValue;
	replacement.originalState = self.state;
	replacement.candidate = candidate;
	// Counted by the recognized raw items and their keys with places (§2.4): which item is shown is not counted.
	NSDictionary *before = [self recognizedItemsOf:self.storedValue], *after = [self recognizedItemsOf:candidate];
	NSUInteger changed = 0, removed = 0;
	for (NSString *key in after)
		if (before[key] == nil || !TSLaTeXPanelPropertyListsEqual(before[key], after[key]))
			changed++;
	for (NSString *key in before)
		if (after[key] == nil)
			removed++;
	replacement.changedButtonCount = changed;
	replacement.lostChangeCount = removed;
	replacement.lostUnknownItemCount = [self lostUnknownItemsFrom:self.storedValue to:candidate];
	return replacement;
}

- (TSLaTeXPanelReplacement *)replacementResettingAll
{
	[self takeInStoredValue];
	TSLaTeXPanelStoredState state = self.state;
	NSMutableDictionary *candidate = state == TSLaTeXPanelStoredStateCurrent ? [self.storedValue mutableCopy] : [NSMutableDictionary dictionary];
	[candidate removeObjectForKey:TSButtonsKey];
	[candidate removeObjectForKey:TSCustomKey];
	[candidate removeObjectForKey:TSPlacedKey];
	[candidate removeObjectForKey:TSPageTitlesKey];
	candidate[TSVersionKey] = @(TSLaTeXPanelButtonsVersion);
	candidate[TSImportedKey] = [self recordKeptFrom:self.storedValue state:state];
	return [self replacementWithCandidate:candidate];
}

- (TSLaTeXPanelReplacement *)replacementImporting:(id)fileValue kind:(TSLaTeXPanelFileKind *)kind problems:(NSArray<NSString *> **)problems
{
	TSLaTeXPanelFileKind found = TSLaTeXPanelCheckValue(fileValue, self.catalog, problems);
	if (kind)
		*kind = found;
	if (found != TSLaTeXPanelFileKindCurrent)
		return nil;
	[self takeInStoredValue];
	TSLaTeXPanelStoredState state = self.state;
	NSDictionary *file = fileValue;
	NSMutableDictionary *candidate = state == TSLaTeXPanelStoredStateCurrent ? [self.storedValue mutableCopy] : [NSMutableDictionary dictionary];
	[candidate removeObjectForKey:TSButtonsKey];
	[candidate removeObjectForKey:TSCustomKey];
	[candidate removeObjectForKey:TSPlacedKey];
	[candidate removeObjectForKey:TSPageTitlesKey];
	for (NSString *key in file)
		if (![key isEqualToString:TSVersionKey] && ![key isEqualToString:TSImportedKey])
			candidate[key] = file[key];
	candidate[TSVersionKey] = @(TSLaTeXPanelButtonsVersion);
	candidate[TSImportedKey] = [self recordKeptFrom:self.storedValue state:state];
	return [self replacementWithCandidate:candidate];
}

// Keeps a value in the backups as LaTeXPanelButtons-<date>.plist, never over a file there.
- (NSURL *_Nullable)keepInBackups:(id)value
{
	NSData *data = [NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
	if (data == nil || ![[NSFileManager defaultManager] createDirectoryAtURL:self.backupFolder withIntermediateDirectories:YES attributes:nil error:NULL])
		return nil;
	NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
	[formatter setLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
	[formatter setDateFormat:@"yyyy-MM-dd-HHmmss"];
	NSString *base = [@"LaTeXPanelButtons-" stringByAppendingString:[formatter stringFromDate:[NSDate date]]];
	for (NSUInteger number = 1; number < 1000; number++) {
		NSString *name = number == 1 ? base : [NSString stringWithFormat:@"%@ %lu", base, (unsigned long)number];
		NSURL *url = [self.backupFolder URLByAppendingPathComponent:[name stringByAppendingString:@".plist"]];
		NSError *error = nil;
		if ([data writeToURL:url options:NSDataWritingWithoutOverwriting error:&error])
			return url;
		if (!([[error domain] isEqualToString:NSCocoaErrorDomain] && [error code] == NSFileWriteFileExistsError))
			return nil;
	}
	return nil;
}

- (TSLaTeXPanelCommitResult)commitReplacement:(TSLaTeXPanelReplacement *)replacement backupURL:(NSURL **)backupURL write:(TSLaTeXPanelStoreWrite **)write
{
	NSAssert([NSThread isMainThread], @"The LaTeX Panel's buttons are read and written on the main thread");
	if (backupURL)
		*backupURL = nil;
	if (write)
		*write = nil;
	if (!TSLaTeXPanelPropertyListsEqual([self.defaults objectForKey:TSLaTeXPanelButtonsKey], replacement.originalValue)) {
		[self takeInStoredValue];
		return TSLaTeXPanelCommitResultChanged;
	}
	if (replacement.needsBackup) {
		NSURL *kept = [self keepInBackups:replacement.originalValue];
		if (kept == nil)
			return TSLaTeXPanelCommitResultBackupFailed;
		if (backupURL)
			*backupURL = kept;
	}
	// Read once more just before it is written.
	if (!TSLaTeXPanelPropertyListsEqual([self.defaults objectForKey:TSLaTeXPanelButtonsKey], replacement.originalValue)) {
		[self takeInStoredValue];
		return TSLaTeXPanelCommitResultChanged;
	}
	self.storedValue = replacement.originalValue;
	TSLaTeXPanelStoreWrite *written = [self write:replacement.candidate
										   origin:replacement.buttonIdentifier != nil ? TSLaTeXPanelChangeOriginSettings : TSLaTeXPanelChangeOriginReplacement];
	if (write)
		*write = written;
	return TSLaTeXPanelCommitResultCommitted;
}

// The ways `repairs` with Reset Button for the problems only Reset All was found to put right, of a button TeXShop
// comes with whose Reset Button leaves no problem of it (§2.4: the way that loses the fewest changes). Whether it does
// is told by checking what Reset Button would write, as the checks cannot tell every case apart (a repeat of a shape of
// the user's goes with it, a later element of a shape the button came with stays).
- (NSArray<NSNumber *> *)repairs:(NSArray<NSNumber *> *)repairs ofButtons:(NSArray<NSString *> *)buttons value:(NSDictionary *)value
{
	NSMutableArray<NSNumber *> *ways = [repairs mutableCopy];
	NSMutableDictionary<NSString *, NSNumber *> *resettable = [NSMutableDictionary dictionary];
	for (NSUInteger i = 0; i < [ways count] && i < [buttons count]; i++) {
		NSString *identifier = buttons[i];
		if ([ways[i] integerValue] != TSLaTeXPanelRepairResetAll || [identifier length] == 0 || TSLaTeXPanelIsUserIdentifier(identifier)
			|| [self.catalog defaultButtonWithIdentifier:identifier] == nil)
			continue;
		if (resettable[identifier] == nil) {
			NSDictionary *entry = nil;
			NSDictionary *candidate = [self value:value resettingButton:identifier entry:&entry];
			BOOL putRight = NO;
			if (candidate != nil) {
				NSArray<NSString *> *left = nil;
				TSLaTeXPanelCheckValueOfButtons(candidate, self.catalog, NULL, NULL, &left);
				putRight = ![left containsObject:identifier];
			}
			resettable[identifier] = @(putRight);
		}
		if ([resettable[identifier] boolValue])
			ways[i] = @(TSLaTeXPanelRepairResetButton);
	}
	return [ways copy];
}

- (NSData *)exportedDataWithProblems:(NSArray<NSString *> **)problems
{
	return [self exportedDataWithProblems:problems repairs:NULL];
}

- (NSData *)exportedDataWithProblems:(NSArray<NSString *> **)problems repairs:(NSArray<NSNumber *> **)repairs
{
	[self takeInStoredValue];
	if (self.readOnly) {
		if (problems)
			*problems = @[TSVersionKey];
		if (repairs)
			*repairs = @[@(TSLaTeXPanelRepairResetAll)];
		return nil;
	}
	NSMutableDictionary *value = self.state == TSLaTeXPanelStoredStateCurrent ? [self.storedValue mutableCopy]
		: [@{TSVersionKey: @(TSLaTeXPanelButtonsVersion)} mutableCopy];
	[value removeObjectForKey:TSImportedKey];
	NSArray<NSString *> *found = nil, *buttons = nil;
	NSArray<NSNumber *> *ways = nil;
	if (TSLaTeXPanelCheckValueOfButtons(value, self.catalog, &found, &ways, &buttons) != TSLaTeXPanelFileKindCurrent) {
		if (repairs)
			*repairs = [self repairs:ways ?: @[] ofButtons:buttons ?: @[] value:value];
		if (problems)
			*problems = found ?: @[];
		return nil;
	}
	return [NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}

#pragma mark completion.plist

typedef NS_ENUM(NSInteger, TSLegacyFileLook) {
	TSLegacyFileFound,
	TSLegacyFileMissing,
	TSLegacyFileUnreadable,
};

// ~/Library/TeXShop/LatexPanel/completion.plist, followed from ~/Library one part at a time: missing only when a
// part is not there in a folder that can be read; a link that leads nowhere, or any other error, cannot be read now.
- (TSLegacyFileLook)lookAtLegacyFile:(NSData *_Nullable *_Nonnull)data attributes:(NSDictionary *_Nullable *_Nonnull)attributes
{
	*data = nil;
	*attributes = nil;
	NSString *reached = [self.libraryFolder path];
	NSArray<NSString *> *parts = @[@"TeXShop", @"LatexPanel", @"completion.plist"];
	for (NSString *part in parts) {
		NSString *path = [reached stringByAppendingPathComponent:part];
		struct stat status;
		if (lstat([path fileSystemRepresentation], &status) != 0) {
			if (errno != ENOENT)
				return TSLegacyFileUnreadable;
			struct stat folder;
			BOOL readable = stat([reached fileSystemRepresentation], &folder) == 0 && S_ISDIR(folder.st_mode)
				&& access([reached fileSystemRepresentation], R_OK | X_OK) == 0;
			return readable ? TSLegacyFileMissing : TSLegacyFileUnreadable;
		}
		if (S_ISLNK(status.st_mode)) {
			char resolved[PATH_MAX];
			struct stat target;
			if (stat([path fileSystemRepresentation], &target) != 0 || realpath([path fileSystemRepresentation], resolved) == NULL)
				return TSLegacyFileUnreadable;
			reached = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:resolved length:strlen(resolved)];
		} else
			reached = path;
	}
	NSError *error = nil;
	NSData *contents = [NSData dataWithContentsOfFile:reached options:0 error:&error];
	if (contents == nil)
		return TSLegacyFileUnreadable;
	*data = contents;
	*attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:reached error:NULL];
	return TSLegacyFileFound;
}

// The empty places items go to when they come from the custom buttons of the former layout of the Document page, each
// with the place it had there (`formerTags`): its own place when that is an empty place not occupied now, else the
// first empty place not occupied of the Document page, else of the other pages in their order. The items that keep
// their places are placed first, then the others in their order. Placed (a dictionary) gets them; the indexes of those
// that find no place are returned.
- (NSIndexSet *)placeFormerCustomItems:(NSArray<NSDictionary *> *)items formerTags:(NSArray<NSNumber *> *)formerTags
								  into:(NSMutableDictionary *)placed
{
	NSMutableArray<NSString *> *order = [NSMutableArray array];
	for (NSString *key in self.placeKeys)
		if ([self.groupOfPlace[key] isEqualToString:TSLaTeXPanelGroupCustomized])
			[order addObject:key];
	for (NSString *key in self.placeKeys)
		if (![self.groupOfPlace[key] isEqualToString:TSLaTeXPanelGroupCustomized])
			[order addObject:key];
	NSMutableIndexSet *left = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, [items count])];
	for (NSUInteger i = 0; i < [items count]; i++) {
		NSString *own = TSPlaceKey(TSLaTeXPanelGroupCustomized, [formerTags[i] integerValue]);
		if ([self.places containsObject:own] && placed[own] == nil) {
			placed[own] = items[i];
			[left removeIndex:i];
		}
	}
	NSMutableIndexSet *unplaced = [NSMutableIndexSet indexSet];
	[left enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
		NSUInteger free = [order indexOfObjectPassingTest:^BOOL(NSString *key, NSUInteger k, BOOL *found) {
			return placed[key] == nil;
		}];
		if (free == NSNotFound)
			[unplaced addIndex:i];
		else
			placed[order[free]] = items[i];
	}];
	return unplaced;
}

// What completion.plist changes: only the custom buttons are taken; the other groups start from this version's buttons
// (their entries stay in the file). A pair exactly as one of the twelve custom buttons the former versions came with at
// its place is a button of the Document page already; any other becomes a button of the user's (its title as its name,
// its command as its one shape), put in the empty places of the Document page from its place there (then of the other
// pages). A title the button came with, in its place, over a command with a name: the button shows the name. Counts the
// pairs that could be used; `placed` gets the buttons put in empty places, nil for none.
- (void)takeLegacyCompletion:(NSDictionary *)completion placed:(NSDictionary *_Nullable *_Nonnull)placedOut usable:(NSUInteger *)usable
{
	*placedOut = nil;
	*usable = 0;
	NSString *legacyKey = [self.catalog legacyKeyOfGroup:TSLaTeXPanelGroupCustomized];
	NSArray *entries = legacyKey != nil ? TSAs(completion[legacyKey], [NSArray class]) : nil;
	if (entries == nil)
		return;
	if ([entries count] == 0) {
		// No custom buttons, said in so many words: the buttons of the Document page stay.
		(*usable)++;
		return;
	}
	NSArray<NSString *> *titles = self.catalog.legacyCustomTitles, *commands = self.catalog.legacyCustomCommands;
	NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
	NSMutableArray<NSNumber *> *tags = [NSMutableArray array];
	// The first 16 pairs, as the former versions showed; each judged at its own place.
	NSUInteger pairs = MIN([entries count] / 2, 16);
	for (NSUInteger i = 0; i < pairs; i++) {
		NSString *title = TSAs(entries[2 * i], [NSString class]), *command = TSAs(entries[2 * i + 1], [NSString class]);
		if (title == nil || command == nil)
			continue;
		(*usable)++;
		BOOL titleAsItCame = i < [titles count] && [title isEqualToString:titles[i]];
		if (titleAsItCame && i < [commands count] && [command isEqualToString:commands[i]])
			continue;
		// The name the button had is the title of its shape, unless it is the name of what the shape inserts.
		BOOL ownTitle = titleAsItCame && TSLaTeXPanelInsertedName(command) != nil;
		TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:command defaultCommand:nil pictureName:nil];
		shape = TSShapesWithButtonName(@[shape], ownTitle ? nil : title).firstObject;
		TSLaTeXPanelButton *button = [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:TSLaTeXPanelGroupCustomized
																			shapes:@[shape] chosenShapeIdentifier:nil];
		[items addObject:[self entryOfButton:button old:nil]];
		[tags addObject:@(i)];
	}
	NSMutableDictionary *placed = [NSMutableDictionary dictionary];
	[self placeFormerCustomItems:items formerTags:tags into:placed];
	*placedOut = [placed count] ? placed : nil;
}

// Whether Placed has an item equal to this one at a place this version shows (one kept unread elsewhere does not
// stand for it).
- (BOOL)value:(NSDictionary *)current hasItem:(NSDictionary *)item
{
	NSDictionary *placed = TSAs(current[TSPlacedKey], [NSDictionary class]);
	for (NSString *key in placed)
		if (TSIsRecognizedPlaced(key, placed[key], self.places) && TSLaTeXPanelPropertyListsEqual(placed[key], item))
			return YES;
	return NO;
}

// A custom button of the former layout of the Document page (an element of Custom) as a button of the user's in an
// empty place. One of the user's is taken as it is. One TeXShop came with is read over that button as the catalog of
// that layout had it, found by its very identifier (FormerCustom; the same identifiers name other buttons now): when
// anything in it is not as it came (a name given, another shape chosen, a command, title, description or icon changed,
// a shape removed or added), all its shapes as they were shown become the shapes of a button of the user's under new
// identifiers, the one it showed chosen, the name it was given as their title; nothing when all is as it came (the
// Document page has its buttons). Whether a shape was changed and whether one inserts anything are apart: a button
// emptied, with a name or with changes, comes as a button of drafts, none of them chosen, to be written again in the
// settings (audit 3-1). `unknown`: an identifier
// that catalog had not (Customized.abc, a number it had not): nothing is read from it, and it is kept as it is.
- (NSDictionary *_Nullable)itemOfFormerCustomElement:(NSDictionary *)element unknown:(BOOL *)unknown
{
	*unknown = NO;
	NSString *identifier = TSElementIdentifier(element);
	if (identifier != nil && TSLaTeXPanelIsUserIdentifier(identifier))
		return element;
	TSLaTeXPanelButton *former = identifier != nil ? [self.catalog formerCustomButtonWithIdentifier:identifier] : nil;
	if (identifier == nil || former == nil) {
		*unknown = YES;
		return nil;
	}
	NSArray<TSLaTeXPanelShape *> *shown = [self shapesOfEntry:element original:former places:NULL rescued:NULL];
	TSLaTeXPanelButton *button = [[TSLaTeXPanelButton alloc] initWithIdentifier:identifier group:TSLaTeXPanelGroupCustomized shapes:shown
														  chosenShapeIdentifier:TSAs(element[TSChosenKey], [NSString class])
														 defaultShapeIdentifier:former.defaultShapeIdentifier];
	TSLaTeXPanelShape *front = button.displayedShape;
	NSString *title = TSAs(element[TSTitleKey], [NSString class]);
	BOOL named = [title length] > 0 && ![title isEqualToString:[self.catalog formerCustomTitleOfButton:identifier] ?: @""];
	BOOL asItCame = !named && [shown isEqualToArray:former.shapes]
		&& TSLaTeXPanelIdentifiersMatch(front.identifier ?: @"", former.displayedShape.identifier ?: @"");
	if (asItCame)
		return nil;
	NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
	NSString *chosen = nil;
	for (TSLaTeXPanelShape *shape in shown) {
		TSLaTeXPanelShape *own = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:shape.command defaultCommand:nil
																   pictureName:nil title:shape.title usage:shape.usage iconName:shape.iconName
																  prefersTitle:shape.prefersTitle];
		if (front != nil && shape == front)
			chosen = own.identifier;
		[shapes addObject:own];
	}
	TSLaTeXPanelButton *made = [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:TSLaTeXPanelGroupCustomized
																		shapes:TSShapesWithButtonName(shapes, named ? title : nil) chosenShapeIdentifier:chosen];
	return [self entryOfButton:made old:nil];
}

// The stored value with the custom buttons of the former layout of the Document page (Custom, a list whose places
// were the page's) put in empty places, keeping their places on the Document page where those are empty places now:
// the first element of each identifier, as the list showed it (a later one was not shown, and goes). Custom goes once
// all of them have places; what finds no place, and what is not a custom button, stays in it to be placed at a later
// launch. Nil when Custom is not a list, or Placed is not a dictionary.
- (NSDictionary *_Nullable)valueTakingFormerCustomList:(NSDictionary *)current
{
	NSArray *list = TSAs(current[TSCustomKey], [NSArray class]);
	if (list == nil || !TSContainerIsSound(current, TSPlacedKey))
		return nil;
	NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
	NSMutableArray<NSNumber *> *tags = [NSMutableArray array];
	NSMutableArray *kept = [NSMutableArray array];
	NSMutableIndexSet *taken = [NSMutableIndexSet indexSet];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *earlier = [NSMutableDictionary dictionary];
	NSUInteger place = 0;
	for (NSUInteger i = 0; i < [list count]; i++) {
		NSDictionary *element = TSAs(list[i], [NSDictionary class]);
		NSString *identifier = TSElementIdentifier(element);
		// A custom button was one of the user's, or one of those TeXShop came with on the page.
		if (identifier == nil || !(TSLaTeXPanelIsUserIdentifier(identifier) || [identifier hasPrefix:@"Customized."]))
			continue;
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
		// One whose identifier is not known is kept as it is (audit 2-1).
		BOOL unknown = NO;
		NSDictionary *item = [self itemOfFormerCustomElement:element unknown:&unknown];
		if (unknown)
			continue;
		[taken addIndex:i];
		// A later element of an identifier was not shown: the same as the first goes; another one, and a button of the
		// user's whose identifier is in use already, are kept under new identifiers (the original is in the backups).
		// (They were not shown, and have no place of their own.)
		if ([seen containsObject:normalized]) {
			BOOL same = NO;
			for (id one in earlier[normalized])
				same = same || TSLaTeXPanelPropertyListsEqual(one, element);
			[earlier[normalized] addObject:element];
			if (item != nil && !same && ![self value:current hasItem:item]) {
				[items addObject:TSItemWithNewIdentifiers(item)];
				[tags addObject:@(-1)];
			}
			continue;
		}
		[seen addObject:normalized];
		earlier[normalized] = [NSMutableArray arrayWithObject:element];
		if (item != nil && [self recognizedItemCountOf:TSElementIdentifier(item) in:current] > 0 && ![self value:current hasItem:item])
			item = TSItemWithNewIdentifiers(item);
		else if (item != nil && [self recognizedItemCountOf:TSElementIdentifier(item) in:current] > 0)
			item = nil;
		if (item != nil) {
			[items addObject:item];
			[tags addObject:@(place)];
		}
		place++;
	}
	NSMutableDictionary *placed = [TSAs(current[TSPlacedKey], [NSDictionary class]) mutableCopy] ?: [NSMutableDictionary dictionary];
	NSIndexSet *unplaced = [self placeFormerCustomItems:items formerTags:tags into:placed];
	[unplaced enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
		[kept addObject:items[i]];
	}];
	for (NSUInteger i = 0; i < [list count]; i++)
		if (![taken containsIndex:i])
			[kept addObject:list[i]];
	NSMutableDictionary *next = [current mutableCopy];
	next[TSPlacedKey] = [placed count] ? placed : nil;
	next[TSCustomKey] = [kept count] ? kept : nil;
	return next;
}

// The stored value without a container of buttons (Buttons, Placed) that is not a dictionary, which nothing can be
// written into, nor read from: those buttons start again as they came. Nil when both are sound. (A value of a newer
// version is never written.)
- (NSDictionary *_Nullable)valueRepairingContainers:(NSDictionary *)current
{
	if (TSContainerIsSound(current, TSButtonsKey) && TSContainerIsSound(current, TSPlacedKey))
		return nil;
	NSMutableDictionary *next = [current mutableCopy];
	for (NSString *key in @[TSButtonsKey, TSPlacedKey])
		if (!TSContainerIsSound(current, key))
			[next removeObjectForKey:key];
	return next;
}

// The stored value with the later recognized items of an identifier of the user's in Placed (not shown: the first in
// the order of the places is) made buttons of their own: one the same as any earlier one of that identifier goes, so
// that no place is taken by a button not shown (audit 2-2, 3-2: A, B, B is A, B); with `split`, one with something
// else in it gets new identifiers, so that it is shown and deleting one never takes another along. Migration makes the
// repeats one before the former custom buttons are compared with Placed by their identifiers and values and put in the
// places freed, and gives new identifiers only after that (audit 4-1). Nil when nothing changes.
- (NSDictionary *_Nullable)valueSplittingRepeatedPlaced:(NSDictionary *)current split:(BOOL)split
{
	if (!TSContainerIsSound(current, TSPlacedKey))
		return nil;
	NSMutableDictionary *placed = [TSAs(current[TSPlacedKey], [NSDictionary class]) mutableCopy];
	NSMutableDictionary<NSString *, NSMutableArray *> *earlier = [NSMutableDictionary dictionary];
	BOOL changed = NO;
	for (NSString *key in self.placeKeys) {
		id item = placed[key];
		NSString *identifier = item != nil ? TSElementIdentifier(item) : nil;
		if (identifier == nil || !TSIsRecognizedPlaced(key, item, self.places) || !TSLaTeXPanelIsUserIdentifier(identifier))
			continue;
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
		NSMutableArray *items = earlier[normalized];
		if (items == nil) {
			earlier[normalized] = [NSMutableArray arrayWithObject:item];
			continue;
		}
		BOOL same = NO;
		for (id one in items)
			same = same || TSLaTeXPanelPropertyListsEqual(one, item);
		if (same) {
			[placed removeObjectForKey:key];
			changed = YES;
		} else {
			[items addObject:item];
			if (split) {
				placed[key] = TSItemWithNewIdentifiers(item);
				changed = YES;
			}
		}
	}
	return changed ? [self value:current settingPlaced:placed] : nil;
}

// The shapes the former versions kept as chosen (LaTeXPanelShapes: key, number), as Chosen of their buttons, by the
// catalog's fixed table of what each number meant. Only the values kept count: a key that is not there (never chosen,
// or the first shape chosen again, which the former versions kept the same way) keeps nothing, and the button starts
// from this version's implicit shape. A number, 0 too, whose shape this version has is kept as chosen when the button
// would show another one without it (the implicit shape, §2.2); anything else (out of range, not a whole number, an unknown key, a number whose
// shape moved to a button of one shape, a shape no longer here) keeps nothing for that key.
- (void)takeLegacyChoicesInto:(NSMutableDictionary *)buttons
{
	NSDictionary *choices = TSAs([self.defaults objectForKey:TSLaTeXPanelLegacyShapesKey], [NSDictionary class]) ?: @{};
	for (NSString *key in self.catalog.legacyShapesKeys) {
		id stored = choices[key];
		NSInteger number = 0;
		if (stored == nil || !TSIntegerOf(stored, &number) || number < 0)
			continue;
		NSString *chosen = [self.catalog legacyShapeOfKey:key number:number];
		NSString *identifier = chosen != nil ? [self.catalog buttonOfDefaultShape:chosen] : nil;
		TSLaTeXPanelButton *original = identifier != nil ? [self.catalog defaultButtonWithIdentifier:identifier] : nil;
		if (original == nil)
			continue;
		TSLaTeXPanelButton *button = [self button:identifier group:original.group original:original entry:buttons[identifier]];
		TSLaTeXPanelShape *shape = [button shapeWithIdentifier:chosen];
		if (![shape isUsable] || TSLaTeXPanelIdentifiersMatch(button.implicitShape.identifier, chosen))
			continue;
		button = [button buttonWithChosenShapeIdentifier:chosen];
		buttons[identifier] = [self entryOfButton:button old:TSAs(buttons[identifier], [NSDictionary class])];
	}
}

- (TSLaTeXPanelMigrationResult)migrateIfNeeded
{
	// The custom buttons of the former layout of the Document page go to empty places first, the stored value as it
	// is kept in the backups before (nothing is written when it cannot be kept).
	__block id keptValue = nil;
	__block BOOL held = NO;
	// Items of the user's repeated in Placed get identifiers of their own the same way, or go when they are the same, and
	// a container of buttons that is not a dictionary goes (audit 1-6).
	[self writeWithOrigin:TSLaTeXPanelChangeOriginMigration exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		held = NO;
		// The same items are made one first, in Placed and against the former Custom by their identifiers and values, so
		// that the places they free take the former custom buttons; then the repeats with something else in them get
		// identifiers of their own (audit 3-2, 4-1).
		NSDictionary *repaired = [self valueRepairingContainers:current] ?: current;
		NSDictionary *merged = [self valueSplittingRepeatedPlaced:repaired split:NO] ?: repaired;
		NSDictionary *taken = [self valueTakingFormerCustomList:merged] ?: merged;
		NSDictionary *next = [self valueSplittingRepeatedPlaced:taken split:YES] ?: taken;
		if (TSLaTeXPanelPropertyListsEqual(next, current))
			return nil;
		if (keptValue == nil || !TSLaTeXPanelPropertyListsEqual(keptValue, current)) {
			if ([self keepInBackups:current] == nil) {
				held = YES;
				return nil;
			}
			keptValue = current;
		}
		return next;
	}];
	// What cannot be kept in the backups is not changed, nor is the record of completion.plist written: all of it is
	// tried again at the next launch (audit 2-3), and the log says so, as the repair of the Library does.
	if (held) {
		NSLog(@"TeXShop left the buttons of the LaTeX Panel as they are, and takes them in again at the next launch: they could not be kept in %@",
			  [self.backupFolder.path stringByAbbreviatingWithTildeInPath]);
		return TSLaTeXPanelMigrationResultHeld;
	}
	__block TSLaTeXPanelMigrationResult result = TSLaTeXPanelMigrationResultNotNeeded;
	BOOL exhausted = NO;
	TSLaTeXPanelStoreWrite *write = [self writeWithOrigin:TSLaTeXPanelChangeOriginMigration exhausted:&exhausted make:^NSDictionary *(NSDictionary *current) {
		// Decided again from the start on the value read each time.
		result = TSLaTeXPanelMigrationResultNotNeeded;
		if (current[TSImportedKey] != nil)
			return nil;
		NSMutableDictionary *value = [current mutableCopy];
		// Changes made in the settings come first: neither the file nor the former choices are taken.
		if (current[TSButtonsKey] != nil || current[TSCustomKey] != nil || current[TSPlacedKey] != nil) {
			result = TSLaTeXPanelMigrationResultSkipped;
			value[TSImportedKey] = TSSkippedRecord();
			return value;
		}
		NSData *data = nil;
		NSDictionary *attributes = nil;
		TSLegacyFileLook look = [self lookAtLegacyFile:&data attributes:&attributes];
		if (look == TSLegacyFileUnreadable) {
			result = TSLaTeXPanelMigrationResultUnreadable;
			return nil;
		}
		NSMutableDictionary *buttons = [NSMutableDictionary dictionary];
		NSDictionary *placed = nil;
		result = TSLaTeXPanelMigrationResultNone;
		if (look == TSLegacyFileFound) {
			result = TSLaTeXPanelMigrationResultUnusable;
			NSDictionary *completion = TSAs([NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL], [NSDictionary class]);
			BOOL shaped = NO;
			for (NSString *group in self.catalog.groups) {
				NSString *legacyKey = [self.catalog legacyKeyOfGroup:group];
				shaped = shaped || (legacyKey != nil && TSAs(completion[legacyKey], [NSArray class]) != nil);
			}
			NSUInteger usable = 0;
			if (shaped)
				[self takeLegacyCompletion:completion placed:&placed usable:&usable];
			if (usable > 0)
				result = TSLaTeXPanelMigrationResultImported;
		}
		[self takeLegacyChoicesInto:buttons];
		if ([buttons count])
			value[TSButtonsKey] = buttons;
		if (placed != nil)
			value[TSPlacedKey] = placed;
		NSMutableDictionary *record = [NSMutableDictionary dictionary];
		record[@"Result"] = result == TSLaTeXPanelMigrationResultImported ? @"imported"
			: result == TSLaTeXPanelMigrationResultNone ? @"none" : @"unusable";
		if ([attributes fileModificationDate] != nil)
			record[@"Date"] = [attributes fileModificationDate];
		if (attributes != nil)
			record[@"Size"] = @([attributes fileSize]);
		value[TSImportedKey] = record;
		return value;
	}];
	if (write != nil)
		return result;
	if (exhausted)
		return TSLaTeXPanelMigrationResultAbandoned;
	if (self.readOnly)
		return TSLaTeXPanelMigrationResultReadOnly;
	return result == TSLaTeXPanelMigrationResultUnreadable ? result : TSLaTeXPanelMigrationResultNotNeeded;
}

@end

NSAlert *TSLaTeXPanelHeldMigrationAlert(NSURL *backupFolder)
{
	NSAlert *alert = [[NSAlert alloc] init];
	alert.alertStyle = NSAlertStyleWarning;
	alert.messageText = NSLocalizedString(@"The LaTeX Panel’s buttons could not be carried over.", @"alert at launch when the LaTeX Panel's buttons of an earlier version could not be taken in, because they could not be kept in Backups first");
	alert.informativeText = [NSString stringWithFormat:NSLocalizedString(@"TeXShop could not save a backup of the LaTeX Panel’s settings in “%@”. Your settings have not been changed. Make sure that you can write to that folder, then open TeXShop again.", @"alert at launch when the LaTeX Panel's buttons could not be taken in: %@ is the folder of the backups"),
							 [backupFolder.path stringByAbbreviatingWithTildeInPath]];
	[alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
	return alert;
}

@implementation TSLaTeXPanelSettingsRequest

- (instancetype)initWithGroup:(NSString *)group button:(NSString *)button
{
	if ((self = [super init])) {
		_group = [group copy];
		_button = [button copy];
		_emptyTag = NSNotFound;
	}
	return self;
}

- (instancetype)initWithGroup:(NSString *)group emptyTag:(NSInteger)tag
{
	if ((self = [self initWithGroup:group button:nil]))
		_emptyTag = tag;
	return self;
}

- (BOOL)send
{
	self.chosen = NO;
	return [NSApp sendAction:@selector(showLaTeXPanelSettings:) to:nil from:self] && self.chosen;
}

@end
