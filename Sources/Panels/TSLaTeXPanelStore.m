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
static NSString *const TSCustomKey = @"Custom";
static NSString *const TSPlacedKey = @"Placed";
static NSString *const TSImportedKey = @"ImportedCompletion";
static NSString *const TSShapesKey = @"Shapes";
static NSString *const TSRemovedKey = @"Removed";
static NSString *const TSChosenKey = @"Chosen";
static NSString *const TSTitleKey = @"Title";
static NSString *const TSIDKey = @"ID";
static NSString *const TSCommandKey = @"Command";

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

// The identifier of an element of a stored list (a shape of Shapes, a button of Custom), if it has one.
static NSString *_Nullable TSElementIdentifier(id _Nullable element)
{
	return TSAs(TSAs(element, [NSDictionary class])[TSIDKey], [NSString class]);
}

// The key of Placed of an empty place: the group and the tag, as "Greek.30".
static NSString *TSPlaceKey(NSString *group, NSInteger tag)
{
	return [NSString stringWithFormat:@"%@.%ld", group, (long)tag];
}

// The empty places of the pages other than the custom buttons, as keys of Placed, in the order the buttons placed in
// them are ranked (§2.3): by the order of the groups, then of the tags.
static NSArray<NSString *> *TSPlaceKeys(TSLaTeXPanelCatalog *catalog)
{
	NSMutableArray<NSString *> *keys = [NSMutableArray array];
	for (NSString *group in catalog.groups) {
		if ([group isEqualToString:TSLaTeXPanelGroupCustomized])
			continue;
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

// Whether the container of the stored value under the key is absent or of its kind (Buttons and Placed dictionaries,
// Custom an array).
static BOOL TSContainerIsSound(NSDictionary *_Nullable value, NSString *key)
{
	id container = value[key];
	return container == nil || [container isKindOfClass:[key isEqualToString:TSCustomKey] ? [NSArray class] : [NSDictionary class]];
}

// A stored list (Shapes of a button, Custom) written again with what it shows changed (§2.3): `items` (normalized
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
	NSString *group = [self.catalog groupOfButton:identifier];
	return group != nil && [group isEqualToString:TSLaTeXPanelGroupCustomized] == custom;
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
	// What the button shows is put right by Reset Button to Default, for a button TeXShop has (the twelve custom ones
	// too); a button added, or a custom button not shown, only by deleting it.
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
	checker.button = @"";
	id custom = dictionary[TSCustomKey];
	id placedValue = dictionary[TSPlacedKey];
	NSDictionary *placed = TSAs(placedValue, [NSDictionary class]);
	NSArray<NSString *> *placeKeys = TSPlaceKeys(catalog);
	NSSet<NSString *> *places = [NSSet setWithArray:placeKeys];
	// The buttons shown (§2.3 principle A): first the custom buttons among the first 30 that can be shown, then the
	// items of Placed in the order of their places, each identifier once.
	NSMutableSet<NSString *> *shownCustom = [NSMutableSet set], *shownPlaced = [NSMutableSet set];
	{
		NSMutableSet<NSString *> *firsts = [NSMutableSet set];
		for (id item in TSAs(custom, [NSArray class])) {
			NSString *identifier = TSElementIdentifier(item);
			if (identifier == nil || ![checker isKnownButton:identifier custom:YES])
				continue;
			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
			if ([firsts containsObject:normalized])
				continue;
			[firsts addObject:normalized];
			if ([firsts count] <= TSLaTeXPanelCustomLimit)
				[shownCustom addObject:normalized];
		}
		for (NSString *key in placeKeys) {
			id item = placed[key];
			if (!TSIsRecognizedPlaced(key, item, places))
				continue;
			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(item));
			if (![shownCustom containsObject:normalized])
				[shownPlaced addObject:normalized];
		}
	}
	// The rank of each button among those that can be shown, by its first element.
	NSMutableDictionary<NSString *, NSNumber *> *ranks = [NSMutableDictionary dictionary];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	// The custom buttons that deleting puts right (deleting a button removes all its elements), and the problems of
	// those past the first 30.
	NSMutableSet<NSString *> *deleted = [NSMutableSet set];
	NSMutableIndexSet *beyondProblems = [NSMutableIndexSet indexSet];
	if (custom != nil && TSAs(custom, [NSArray class]) == nil)
		[checker addProblem:TSCustomKey repair:TSLaTeXPanelRepairResetAll];
	else {
		NSUInteger index = 0;
		for (id item in (NSArray *)custom) {
			NSDictionary *button = TSAs(item, [NSDictionary class]);
			NSString *identifier = TSAs(button[TSIDKey], [NSString class]);
			NSString *place = [NSString stringWithFormat:@"Custom[%lu]", (unsigned long)index++];
			checker.button = identifier ?: @"";
			if (identifier == nil) {
				[checker addProblem:place repair:TSLaTeXPanelRepairResetAll];
				continue;
			}
			if (![checker isKnownButton:identifier custom:YES])
				continue;
			NSUInteger before = [checker.problems count];
			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
			BOOL hidden = [seen containsObject:normalized];
			if (!hidden)
				ranks[normalized] = @([seen count]);
			// Past the first 30 the button is not shown, nor can it be deleted: deleting custom buttons down to 30 comes
			// first, and what it then shows is checked again. So for a later element of its ID, by the place of its first.
			// Unless the button is shown in an empty place: deleting it there removes this element too.
			BOOL beyond = [ranks[normalized] unsignedIntegerValue] >= TSLaTeXPanelCustomLimit && ![shownPlaced containsObject:normalized];
			hidden = hidden || [shownPlaced containsObject:normalized];
			[checker checkButton:button identifier:identifier custom:YES hidden:hidden at:place];
			for (NSUInteger i = before; i < [checker.problems count]; i++) {
				checker.problems[i] = [NSString stringWithFormat:@"%@ (%@)", checker.problems[i], identifier];
				if (beyond) {
					checker.repairs[i] = @(TSLaTeXPanelRepairDeleteToLimit);
					[beyondProblems addIndex:i];
				} else if ([checker.repairs[i] integerValue] == TSLaTeXPanelRepairDeleteButton)
					[deleted addObject:normalized];
			}
			[seen addObject:normalized];
		}
	}
	// Placed (§2.4 the depth of the checks): the outside of every item, the inside of those recognized only. A problem
	// is put right on the button shown of its identifier: deleting a shape of it, or deleting it (which removes every
	// recognized item of its identifier), wherever it is shown.
	checker.button = @"";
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
			BOOL hidden = [shownCustom containsObject:normalized] || [placedSeen containsObject:normalized];
			[placedSeen addObject:normalized];
			NSUInteger before = [checker.problems count];
			[checker checkButton:item identifier:identifier custom:YES hidden:hidden at:place];
			for (NSUInteger i = before; i < [checker.problems count]; i++) {
				checker.problems[i] = [NSString stringWithFormat:@"%@ (%@)", checker.problems[i], identifier];
				if ([checker.repairs[i] integerValue] == TSLaTeXPanelRepairDeleteButton && [seen containsObject:normalized])
					[deleted addObject:normalized];
			}
		}
	}
	// When deleting the buttons shown that are to be deleted anyway leaves no more than 30, only that is advised
	// (§2.4): what the buttons past them show is checked again once they are shown.
	if ([seen count] > TSLaTeXPanelCustomLimit && [deleted count] > 0 && [seen count] - [deleted count] <= TSLaTeXPanelCustomLimit) {
		[checker.problems removeObjectsAtIndexes:beyondProblems];
		[checker.repairs removeObjectsAtIndexes:beyondProblems];
		[checker.buttons removeObjectsAtIndexes:beyondProblems];
	} else if ([seen count] > TSLaTeXPanelCustomLimit) {
		checker.button = @"";
		[checker addProblem:[NSString stringWithFormat:@"Custom (%lu > %lu)", (unsigned long)[seen count], (unsigned long)TSLaTeXPanelCustomLimit]
					 repair:TSLaTeXPanelRepairDeleteToLimit];
	}
	// A button of the user's (a UUID) can be deleted only while Custom and Placed are both sound (§2.3 the conditions
	// of deleting): else Reset All is advised from the start.
	if (!TSContainerIsSound(dictionary, TSCustomKey) || !TSContainerIsSound(dictionary, TSPlacedKey))
		for (NSUInteger i = 0; i < [checker.repairs count]; i++)
			if ([checker.repairs[i] integerValue] == TSLaTeXPanelRepairDeleteButton && TSLaTeXPanelIsUserIdentifier(checker.buttons[i]))
				checker.repairs[i] = @(TSLaTeXPanelRepairResetAll);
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

// The buttons a stored value makes, by group and by identifier (normalized), and how many custom buttons it could show;
// the buttons of the user's shown in empty places, by group and tag, the place (key of Placed) of each by identifier
// (normalized), and the places Placed occupies.
@interface TSLaTeXPanelOverlay : NSObject
@property (copy) NSDictionary<NSString *, NSArray<TSLaTeXPanelButton *> *> *groups;
@property (copy) NSDictionary<NSString *, TSLaTeXPanelButton *> *buttons;
@property NSUInteger displayableCustomCount;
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
			[shapes addObject:command != nil ? [own shapeWithCommand:command] : own];
		} else if (TSLaTeXPanelIsUserIdentifier(shapeIdentifier)) {
			[seen addObject:normalized];
			shown[normalized] = @(i);
			[shapes addObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:shapeIdentifier command:command ?: @"" defaultCommand:nil pictureName:nil]];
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
	// A custom button, and a button of the user's in an empty place (original nil), may have a name.
	NSString *title = original == nil || [group isEqualToString:TSLaTeXPanelGroupCustomized] ? TSAs(entry[TSTitleKey], [NSString class]) : nil;
	// The default shape is the catalog's, never read from the entry (a Default there is a key this version does not know).
	return [[TSLaTeXPanelButton alloc] initWithIdentifier:identifier group:group explicitTitle:title shapes:shapes chosenShapeIdentifier:chosen
								   defaultShapeIdentifier:original.defaultShapeIdentifier];
}

// The elements of the stored list of custom buttons (the twelve TeXShop comes with when there is no list), and
// which of them are shown: those of known buttons, the first of each, at most 30.
- (NSArray *)customElementsOfValue:(NSDictionary *_Nullable)dictionary
{
	NSArray *list = TSAs(dictionary[TSCustomKey], [NSArray class]);
	if (list != nil)
		return list;
	NSMutableArray *elements = [NSMutableArray array];
	for (TSLaTeXPanelButton *button in [self.catalog defaultButtonsOfGroup:TSLaTeXPanelGroupCustomized])
		[elements addObject:@{TSIDKey: button.identifier}];
	return elements;
}

- (BOOL)isKnownCustomIdentifier:(NSString *)identifier
{
	return TSLaTeXPanelIsUserIdentifier(identifier) || [[self.catalog groupOfButton:identifier] isEqualToString:TSLaTeXPanelGroupCustomized];
}

// The indexes of the elements shown, and of all that could be.
- (NSIndexSet *)shownCustomIndexesOf:(NSArray *)elements displayable:(NSUInteger *_Nullable)displayable
{
	NSMutableIndexSet *shown = [NSMutableIndexSet indexSet];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	for (NSUInteger i = 0; i < [elements count]; i++) {
		NSString *identifier = TSAs(TSAs(elements[i], [NSDictionary class])[TSIDKey], [NSString class]);
		if (identifier == nil || ![self isKnownCustomIdentifier:identifier])
			continue;
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
		if ([seen containsObject:normalized])
			continue;
		[seen addObject:normalized];
		if ([shown count] < TSLaTeXPanelCustomLimit)
			[shown addIndex:i];
	}
	if (displayable)
		*displayable = [seen count];
	return shown;
}

- (TSLaTeXPanelOverlay *)overlayOfValue:(id _Nullable)value
{
	TSLaTeXPanelStoredState state = TSStateOfValue(value);
	NSDictionary *dictionary = state == TSLaTeXPanelStoredStateCurrent || state == TSLaTeXPanelStoredStateNewer ? value : nil;
	NSDictionary *entries = TSAs(dictionary[TSButtonsKey], [NSDictionary class]);
	NSMutableDictionary *groups = [NSMutableDictionary dictionary], *buttons = [NSMutableDictionary dictionary];
	for (NSString *group in self.catalog.groups) {
		if ([group isEqualToString:TSLaTeXPanelGroupCustomized])
			continue;
		NSMutableArray *list = [NSMutableArray array];
		for (TSLaTeXPanelButton *original in [self.catalog defaultButtonsOfGroup:group]) {
			TSLaTeXPanelButton *button = [self button:original.identifier group:group original:original entry:entries[original.identifier]];
			[list addObject:button];
			buttons[button.identifier] = button;
		}
		groups[group] = list;
	}
	NSArray *elements = [self customElementsOfValue:dictionary];
	NSUInteger displayable = 0;
	NSIndexSet *shown = [self shownCustomIndexesOf:elements displayable:&displayable];
	NSMutableArray *custom = [NSMutableArray array];
	[shown enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
		NSDictionary *element = elements[index];
		NSString *identifier = element[TSIDKey];
		TSLaTeXPanelButton *button = [self button:identifier group:TSLaTeXPanelGroupCustomized
										 original:[self.catalog defaultButtonWithIdentifier:identifier] entry:element];
		[custom addObject:button];
		buttons[TSLaTeXPanelNormalizedIdentifier(identifier)] = button;
	}];
	groups[TSLaTeXPanelGroupCustomized] = custom;
	// The buttons of the user's in empty places (§2.3): Placed not of its kind is not read at all. Each place with a key
	// is occupied; an item recognized is shown unless its identifier is shown already, by a custom button among the
	// first 30 or by an item in an earlier place. What cannot be used in it is left out (a button of drafts only, with
	// no usable shape).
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
	overlay.displayableCustomCount = displayable;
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
	if ([group isEqualToString:TSLaTeXPanelGroupCustomized]) {
		NSArray *custom = [self buttonsOfGroup:group];
		return tag >= 0 && tag < (NSInteger)[custom count] ? custom[(NSUInteger)tag] : nil;
	}
	NSString *identifier = [self.catalog buttonIdentifierOfTag:tag inGroup:group];
	return identifier != nil ? [self buttonWithIdentifier:identifier] : nil;
}

- (NSUInteger)displayableCustomButtonCount
{
	return self.overlay.displayableCustomCount;
}

- (BOOL)canAddCustomButton
{
	return [self canChangeGroup:TSLaTeXPanelGroupCustomized] && self.displayableCustomButtonCount < TSLaTeXPanelCustomLimit;
}

- (BOOL)canChangeGroup:(NSString *)group
{
	[self takeInStoredValue];
	if (self.readOnly)
		return NO;
	NSDictionary *current = self.state == TSLaTeXPanelStoredStateCurrent ? self.storedValue : nil;
	return TSContainerIsSound(current, [group isEqualToString:TSLaTeXPanelGroupCustomized] ? TSCustomKey : TSButtonsKey);
}

- (BOOL)canChangeButton:(NSString *)identifier
{
	[self takeInStoredValue];
	// A button of the user's shown in an empty place is written in Placed.
	if (self.overlay.placeKeys[TSLaTeXPanelNormalizedIdentifier(identifier)] != nil)
		return self.canChangePlacedButtons;
	NSString *group = TSLaTeXPanelIsUserIdentifier(identifier) ? TSLaTeXPanelGroupCustomized : [self.catalog groupOfButton:identifier];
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

// How many recognized raw items have the identifier (§2.3 principle B): elements of Custom, and items of Placed whose
// keys are empty places, in containers of their kind.
- (NSUInteger)recognizedItemCountOf:(NSString *)identifier in:(NSDictionary *_Nullable)current
{
	NSUInteger count = 0;
	for (id item in TSAs(current[TSCustomKey], [NSArray class]))
		if (TSLaTeXPanelIdentifiersMatch(TSElementIdentifier(item), identifier) && [self isKnownCustomIdentifier:identifier])
			count++;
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

// The stored item of a button TeXShop comes with (§3.1 the marks): its value in Buttons, or the first element of its
// identifier in Custom (the one shown); nil for none, for a container not of its kind, and for a button of the user's.
- (id _Nullable)storedItemOfDefaultButton:(NSString *)identifier
{
	if (TSLaTeXPanelIsUserIdentifier(identifier))
		return nil;
	NSString *group = [self.catalog groupOfButton:identifier];
	if (group == nil)
		return nil;
	NSDictionary *dictionary = [self storedDictionary];
	if (![group isEqualToString:TSLaTeXPanelGroupCustomized])
		return TSAs(dictionary[TSButtonsKey], [NSDictionary class])[identifier];
	for (id item in TSAs(dictionary[TSCustomKey], [NSArray class]))
		if (TSLaTeXPanelIdentifiersMatch(TSElementIdentifier(item), identifier))
			return item;
	return nil;
}

- (BOOL)isButtonContentChanged:(NSString *)identifier
{
	id item = [self storedItemOfDefaultButton:identifier];
	if (item == nil)
		return NO;
	NSDictionary *entry = TSAs(item, [NSDictionary class]);
	if (entry == nil)
		return YES;
	BOOL custom = [[self.catalog groupOfButton:identifier] isEqualToString:TSLaTeXPanelGroupCustomized];
	for (id key in entry)
		if (![key isEqual:TSChosenKey] && !(custom && [key isEqual:TSIDKey]))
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
	// A custom button, or a button of the user's in an empty place, keeps its ID and name.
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
			if (![key isEqualToString:TSIDKey] && ![key isEqualToString:TSCommandKey])
				item[key] = oldShape[key];
		item[TSIDKey] = shape.identifier;
		BOOL own = [self isDefaultShape:shape.identifier ofButton:original];
		NSString *defaultCommand = [original shapeWithIdentifier:shape.identifier].defaultCommand;
		if (!own || defaultCommand == nil || ![shape.command isEqualToString:defaultCommand])
			item[TSCommandKey] = shape.command;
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
		if (button.explicitTitle != nil)
			entry[TSTitleKey] = button.explicitTitle;
		else if ([TSAs(old[TSTitleKey], [NSString class]) isEqualToString:@""])
			entry[TSTitleKey] = @"";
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
// when nothing is left (for a custom button, nothing but its ID).
- (NSDictionary *_Nullable)entryResettingButton:(TSLaTeXPanelButton *)original old:(NSDictionary *_Nullable)old
{
	BOOL custom = [original isCustom];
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
			if (![key isEqualToString:TSIDKey] && ![key isEqualToString:TSCommandKey])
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
	if (custom) {
		if ([entry count] == 0)
			return nil;
		entry[TSIDKey] = TSElementIdentifier(old) ?: original.identifier;
	}
	return [entry count] ? entry : nil;
}

// The list of custom buttons with the buttons shown replaced by `buttons` (TSMergedList): the elements not shown stay,
// except the repeats of a button deleted, which go with it. Nil for no list (the twelve TeXShop comes with, as they
// came, and nothing else). A button shown as it was keeps its element as it is; `replacing`: the elements of buttons
// (normalized) written as given instead.
- (NSArray *_Nullable)customListOf:(NSDictionary *)current with:(NSArray<TSLaTeXPanelButton *> *)buttons
						 replacing:(NSDictionary<NSString *, NSDictionary *> *)replacing
{
	NSArray *elements = [self customElementsOfValue:current];
	NSIndexSet *shownIndexes = [self shownCustomIndexesOf:elements displayable:NULL];
	NSMutableDictionary<NSString *, NSNumber *> *shown = [NSMutableDictionary dictionary];
	[shownIndexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
		shown[TSLaTeXPanelNormalizedIdentifier(TSElementIdentifier(elements[i]) ?: @"")] = @(i);
	}];
	TSLaTeXPanelOverlay *overlay = [self overlayOfValue:current];
	NSMutableArray<NSString *> *items = [NSMutableArray array];
	NSMutableArray<NSDictionary *> *encoded = [NSMutableArray array];
	for (TSLaTeXPanelButton *button in buttons) {
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(button.identifier);
		NSNumber *place = shown[normalized];
		NSDictionary *old = place != nil ? TSAs(elements[[place unsignedIntegerValue]], [NSDictionary class]) : nil;
		[items addObject:normalized];
		NSDictionary *replaced = replacing[normalized];
		if (replaced != nil)
			[encoded addObject:replaced];
		else if (old != nil && [overlay.buttons[normalized] isEqual:button])
			[encoded addObject:old];
		else
			[encoded addObject:[self entryOfButton:button old:old]];
	}
	NSMutableSet<NSString *> *gone = [NSMutableSet setWithArray:[shown allKeys]];
	[gone minusSet:[NSSet setWithArray:items]];
	NSArray *list = TSMergedList(elements, shown, gone, items, encoded);
	// The twelve as TeXShop comes with them, and nothing else: no list.
	NSArray<TSLaTeXPanelButton *> *originals = [self.catalog defaultButtonsOfGroup:TSLaTeXPanelGroupCustomized];
	BOOL asTheyCame = [list count] == [originals count];
	for (NSUInteger i = 0; asTheyCame && i < [list count]; i++)
		asTheyCame = TSLaTeXPanelPropertyListsEqual(list[i], @{TSIDKey: originals[i].identifier});
	return asTheyCame ? nil : list;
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
		if ([changed isCustom]) {
			NSMutableArray *custom = [[self buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
			NSUInteger index = [custom indexOfObject:button];
			if (index == NSNotFound)
				return nil;
			custom[index] = changed;
			return [self value:current setting:TSCustomKey to:[self customListOf:current with:custom replacing:@{}]];
		}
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

- (TSLaTeXPanelStoreWrite *)duplicateCustomButton:(NSString *)identifier copy:(TSLaTeXPanelButton **)copy
{
	__block TSLaTeXPanelButton *made = nil;
	TSLaTeXPanelStoreWrite *write = [self writeWithOrigin:TSLaTeXPanelChangeOriginSettings exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		made = nil;
		if (!self.canAddCustomButton)
			return nil;
		NSMutableArray<TSLaTeXPanelButton *> *custom = [[self buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
		NSUInteger index = [custom indexOfObjectPassingTest:^BOOL(TSLaTeXPanelButton *button, NSUInteger i, BOOL *stop) {
			return TSLaTeXPanelIdentifiersMatch(button.identifier, identifier);
		}];
		if (index == NSNotFound)
			return nil;
		TSLaTeXPanelButton *source = custom[index];
		made = [source duplicateButton];
		// A button TeXShop came with whose shapes are all drafts shows its own title: the copy keeps it as its name.
		if (![source isUsable] && source.explicitTitle == nil && [self.catalog defaultButtonWithIdentifier:source.identifier] != nil)
			made = [made buttonWithExplicitTitle:[self.catalog faceOfButton:source language:self.catalog.currentLanguage].title];
		[custom insertObject:made atIndex:index + 1];
		return [self value:current setting:TSCustomKey to:[self customListOf:current with:custom replacing:@{}]];
	}];
	if (copy)
		*copy = write != nil ? made : nil;
	return write;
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

- (TSLaTeXPanelStoreWrite *)setCustomButtons:(NSArray<TSLaTeXPanelButton *> *)buttons
{
	if ([buttons count] > TSLaTeXPanelCustomLimit)
		return nil;
	return [self writeWithOrigin:TSLaTeXPanelChangeOriginSettings exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		NSMutableSet<NSString *> *seen = [NSMutableSet set];
		for (TSLaTeXPanelButton *button in buttons) {
			NSString *normalized = TSLaTeXPanelNormalizedIdentifier(button.identifier);
			if (![button isCustom] || ![self isKnownCustomIdentifier:button.identifier] || [seen containsObject:normalized])
				return nil;
			[seen addObject:normalized];
		}
		// No more buttons than there were, while 30 or more can be shown.
		if ([buttons count] > [[self buttonsOfGroup:TSLaTeXPanelGroupCustomized] count] && self.displayableCustomButtonCount >= TSLaTeXPanelCustomLimit)
			return nil;
		NSDictionary *next = [self value:current setting:TSCustomKey to:[self customListOf:current with:buttons replacing:@{}]];
		// A button of the user's that goes is deleted (§2.3): its recognized items in Placed go in the same write, which
		// needs Placed to be sound.
		NSMutableSet<NSString *> *gone = [NSMutableSet set];
		for (TSLaTeXPanelButton *button in [self buttonsOfGroup:TSLaTeXPanelGroupCustomized])
			if (TSLaTeXPanelIsUserIdentifier(button.identifier) && ![seen containsObject:TSLaTeXPanelNormalizedIdentifier(button.identifier)])
				[gone addObject:TSLaTeXPanelNormalizedIdentifier(button.identifier)];
		if (next == nil || [gone count] == 0)
			return next;
		if (!TSContainerIsSound(current, TSPlacedKey))
			return nil;
		return [self value:next settingPlaced:[self placedOf:current without:gone]];
	}];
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

// The list of custom buttons as stored: nil for the twelve as TeXShop comes with them and nothing else.
- (NSArray *_Nullable)compactedCustomList:(NSArray *_Nullable)list
{
	if (list == nil)
		return nil;
	NSArray<TSLaTeXPanelButton *> *originals = [self.catalog defaultButtonsOfGroup:TSLaTeXPanelGroupCustomized];
	BOOL asTheyCame = [list count] == [originals count];
	for (NSUInteger i = 0; asTheyCame && i < [list count]; i++)
		asTheyCame = TSLaTeXPanelPropertyListsEqual(list[i], @{TSIDKey: originals[i].identifier});
	return asTheyCame ? nil : list;
}

// The stored value with a button deleted (§2.1 the range of deleting, §2.3): every recognized raw item of its
// identifier goes, those not shown too, in one write; what is not recognized stays (principle D). A button of the
// user's (a UUID) is written in Custom and Placed and needs both sound; one of the twelve custom buttons TeXShop comes
// with, only in Custom, needs Custom sound. Nil when the button is not shown, cannot be deleted (a button of another
// page TeXShop comes with), or a container it writes is not of its kind.
- (NSDictionary *_Nullable)value:(NSDictionary *)current deletingButton:(NSString *)identifier
{
	TSLaTeXPanelButton *button = [self buttonWithIdentifier:identifier];
	if (button == nil)
		return nil;
	BOOL user = TSLaTeXPanelIsUserIdentifier(identifier);
	if (!user && ![[self.catalog groupOfButton:identifier] isEqualToString:TSLaTeXPanelGroupCustomized])
		return nil;
	if (!TSContainerIsSound(current, TSCustomKey) || (user && !TSContainerIsSound(current, TSPlacedKey)))
		return nil;
	NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
	NSMutableDictionary *next = [current mutableCopy];
	NSMutableArray<TSLaTeXPanelButton *> *custom = [[self buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
	NSUInteger index = [custom indexOfObjectPassingTest:^BOOL(TSLaTeXPanelButton *one, NSUInteger i, BOOL *stop) {
		return TSLaTeXPanelIdentifiersMatch(one.identifier, identifier);
	}];
	if (index != NSNotFound) {
		[custom removeObjectAtIndex:index];
		next[TSCustomKey] = [self customListOf:current with:custom replacing:@{}];
	}
	// The elements of its identifier past the first 30, when it is shown in an empty place.
	NSArray *list = TSAs(next[TSCustomKey], [NSArray class]);
	if (list != nil) {
		NSIndexSet *mine = [list indexesOfObjectsPassingTest:^BOOL(id item, NSUInteger i, BOOL *stop) {
			return TSLaTeXPanelIdentifiersMatch(TSElementIdentifier(item), identifier);
		}];
		if ([mine count]) {
			NSMutableArray *rest = [list mutableCopy];
			[rest removeObjectsAtIndexes:mine];
			next[TSCustomKey] = [self compactedCustomList:rest];
		}
	}
	if (user)
		return [self value:next settingPlaced:[self placedOf:current without:[NSSet setWithObject:normalized]]];
	return next;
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
		explicitTitle:button.explicitTitle shapes:button.shapes chosenShapeIdentifier:button.chosenShapeIdentifier];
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
																 explicitTitle:nil shapes:@[shape] chosenShapeIdentifier:nil];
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
	if ([original isCustom]) {
		NSMutableArray *custom = [[self buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
		TSLaTeXPanelButton *shownButton = [self buttonWithIdentifier:identifier];
		NSUInteger index = shownButton != nil ? [custom indexOfObject:shownButton] : NSNotFound;
		if (index == NSNotFound)
			return nil;
		custom[index] = original;
		// As for the other buttons TeXShop comes with, the later elements of a shape it came with, which the button
		// does not show, stay (only Reset All puts them right).
		NSArray *elements = [self customElementsOfValue:current];
		NSIndexSet *shown = [self shownCustomIndexesOf:elements displayable:NULL];
		NSDictionary *old = nil;
		for (NSUInteger i = [shown firstIndex]; i != NSNotFound; i = [shown indexGreaterThanIndex:i])
			if (TSLaTeXPanelIdentifiersMatch(TSElementIdentifier(elements[i]), identifier))
				old = TSAs(elements[i], [NSDictionary class]);
		*entry = old;
		NSDictionary *element = [self entryResettingButton:original old:old] ?: @{TSIDKey: TSElementIdentifier(old) ?: identifier};
		return [self value:current setting:TSCustomKey
						to:[self customListOf:current with:custom replacing:@{TSLaTeXPanelNormalizedIdentifier(identifier): element}]];
	}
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
	TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:identifier];
	NSDictionary *alone = [original isCustom] ? @{TSCustomKey: @[@{TSIDKey: TSElementIdentifier(entry) ?: identifier, TSShapesKey: repeats}]}
		: @{TSButtonsKey: @{identifier: @{TSShapesKey: repeats}}};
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
				if (![key isEqualToString:TSIDKey] && ![key isEqualToString:TSCommandKey])
					add([NSString stringWithFormat:@"%@.%@", at, key], element[key]);
			if (element[TSCommandKey] != nil && TSAs(element[TSCommandKey], [NSString class]) == nil)
				add([at stringByAppendingString:@".Command"], element[TSCommandKey]);
		}
		if (entry[TSRemovedKey] != nil && TSAs(entry[TSRemovedKey], [NSArray class]) == nil)
			add([place stringByAppendingString:@".Removed"], entry[TSRemovedKey]);
		for (id item in TSAs(entry[TSRemovedKey], [NSArray class]))
			if (![item isKindOfClass:[NSString class]] || ![self isDefaultShape:item ofButton:original])
				add([place stringByAppendingString:@".Removed"], item);
	};
	for (NSString *key in dictionary)
		if (![@[TSVersionKey, TSButtonsKey, TSCustomKey, TSPlacedKey, TSImportedKey] containsObject:key])
			add([@"T:" stringByAppendingString:[key description]], dictionary[key]);
	id buttonsValue = dictionary[TSButtonsKey];
	NSDictionary *buttons = TSAs(buttonsValue, [NSDictionary class]);
	if (buttonsValue != nil && buttons == nil)
		add(@"B", buttonsValue);
	for (NSString *identifier in buttons) {
		NSDictionary *entry = TSAs(buttons[identifier], [NSDictionary class]);
		if (entry != nil && [[self.catalog groupOfButton:identifier] length] && ![self isKnownCustomIdentifier:identifier])
			button([@"B:" stringByAppendingString:identifier], entry, NO);
		else
			add([@"B:" stringByAppendingString:[identifier description]], buttons[identifier]);
	}
	id customValue = dictionary[TSCustomKey];
	if (customValue != nil && TSAs(customValue, [NSArray class]) == nil)
		add(@"C", customValue);
	for (id item in TSAs(customValue, [NSArray class])) {
		NSDictionary *entry = TSAs(item, [NSDictionary class]);
		NSString *identifier = TSAs(entry[TSIDKey], [NSString class]);
		if (identifier != nil && [self isKnownCustomIdentifier:identifier])
			button([@"C:" stringByAppendingString:TSLaTeXPanelNormalizedIdentifier(identifier)], entry, YES);
		else
			add(@"C", item);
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
// what is compared: B:<ID> for an entry of Buttons; C:<ID>#<n> for the nth element of that ID in Custom, with its
// index; P:<place>:<ID> for an item of Placed. A container absent or not of its kind reads as TeXShop comes with it:
// no entry, no item, and the twelve custom buttons as an ID each.
- (NSDictionary<NSString *, id> *)recognizedItemsOf:(id _Nullable)value
{
	NSDictionary *dictionary = TSAs(value, [NSDictionary class]);
	NSMutableDictionary<NSString *, id> *items = [NSMutableDictionary dictionary];
	NSDictionary *buttons = TSAs(dictionary[TSButtonsKey], [NSDictionary class]);
	for (id key in buttons) {
		NSString *group = [key isKindOfClass:[NSString class]] ? [self.catalog groupOfButton:key] : nil;
		if (group != nil && ![group isEqualToString:TSLaTeXPanelGroupCustomized])
			items[[@"B:" stringByAppendingString:key]] = buttons[key];
	}
	NSArray *custom = TSAs(dictionary[TSCustomKey], [NSArray class]) ?: [self customElementsOfValue:nil];
	NSCountedSet<NSString *> *occurrences = [NSCountedSet set];
	for (NSUInteger i = 0; i < [custom count]; i++) {
		NSString *identifier = TSElementIdentifier(custom[i]);
		if (identifier == nil || ![self isKnownCustomIdentifier:identifier])
			continue;
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(identifier);
		[occurrences addObject:normalized];
		items[[NSString stringWithFormat:@"C:%@#%lu", normalized, (unsigned long)[occurrences countForObject:normalized]]] = @[@(i), custom[i]];
	}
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

// A button TeXShop comes with, with what an entry of completion.plist had: the command of the shape the former
// versions numbered 0 (by the catalog's fixed table, wherever that shape is now), or, when this version no longer
// has that shape, a shape of the user's with it before the others. A command that is not empty is shown right after
// migration: when the button would show another shape (§2.2: its default shape, or a first shape that is another one),
// the shape that took it in is kept as chosen (§4.4). An empty command keeps nothing as chosen.
- (TSLaTeXPanelButton *)button:(TSLaTeXPanelButton *)original withFormerCommand:(NSString *)command
{
	NSString *former = [self.catalog legacyShapeOfButton:original.identifier number:0];
	TSLaTeXPanelButton *button = nil;
	NSString *taker = nil;
	if (former != nil && [original shapeWithIdentifier:former] != nil) {
		button = [original buttonWithCommand:command ofShape:former];
		taker = former;
	} else {
		TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:command defaultCommand:nil pictureName:nil];
		button = [original buttonWithShapes:[@[shape] arrayByAddingObjectsFromArray:original.shapes]];
		taker = shape.identifier;
	}
	if ([command length] && !TSLaTeXPanelIdentifiersMatch(button.displayedShape.identifier, taker))
		button = [button buttonWithChosenShapeIdentifier:taker];
	return button;
}

// What completion.plist changes: only the custom buttons are taken, when they differ from what TeXShop came with; the
// other groups start from this version's buttons (their entries stay in the file). Counts the custom pairs that could
// be used.
- (void)takeLegacyCompletion:(NSDictionary *)completion custom:(NSArray *_Nullable *_Nonnull)custom usable:(NSUInteger *)usable
{
	*custom = nil;
	*usable = 0;
	NSString *legacyKey = [self.catalog legacyKeyOfGroup:TSLaTeXPanelGroupCustomized];
	NSArray *entries = legacyKey != nil ? TSAs(completion[legacyKey], [NSArray class]) : nil;
	if (entries == nil)
		return;
	if ([entries count] == 0) {
		// No custom buttons, said in so many words.
		(*usable)++;
		*custom = @[];
		return;
	}
	NSMutableArray<TSLaTeXPanelButton *> *list = [NSMutableArray array];
	// The first 16 pairs, as the former versions showed; each judged at its own place.
	NSUInteger pairs = MIN([entries count] / 2, 16);
	for (NSUInteger i = 0; i < pairs; i++) {
		NSString *title = TSAs(entries[2 * i], [NSString class]), *command = TSAs(entries[2 * i + 1], [NSString class]);
		if (title == nil || command == nil)
			continue;
		(*usable)++;
		TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:[NSString stringWithFormat:@"Customized.%lu", (unsigned long)i]];
		if (original != nil && [title isEqualToString:[self.catalog legacyTitleOfButton:original.identifier] ?: @""]
			&& [command isEqualToString:[self.catalog legacyCommandOfButton:original.identifier] ?: @""]) {
			// A pair exactly as TeXShop came with it at its place: the button as this version comes with it.
			[list addObject:original];
		} else if (original != nil) {
			// A title the button came with, in its place, over a command with a name: the button shows the name.
			BOOL ownTitle = [title isEqualToString:[self.catalog legacyTitleOfButton:original.identifier] ?: @""]
				&& TSLaTeXPanelInsertedName(command) != nil;
			TSLaTeXPanelButton *button = [self button:original withFormerCommand:command];
			[list addObject:[button buttonWithExplicitTitle:ownTitle ? nil : title]];
		} else {
			TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:command defaultCommand:nil pictureName:nil];
			[list addObject:[[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:TSLaTeXPanelGroupCustomized
															 explicitTitle:title shapes:@[shape] chosenShapeIdentifier:nil]];
		}
	}
	// The twelve as TeXShop comes with them need no list.
	if ([list count])
		*custom = [self customListOf:@{} with:list replacing:@{}];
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
		if (original == nil || [original isCustom])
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
		NSArray *custom = nil;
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
				[self takeLegacyCompletion:completion custom:&custom usable:&usable];
			if (usable > 0)
				result = TSLaTeXPanelMigrationResultImported;
		}
		[self takeLegacyChoicesInto:buttons];
		if ([buttons count])
			value[TSButtonsKey] = buttons;
		if (custom != nil)
			value[TSCustomKey] = custom;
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

@implementation TSLaTeXPanelSettingsRequest

- (instancetype)initWithGroup:(NSString *)group button:(NSString *)button
{
	if ((self = [super init])) {
		_group = [group copy];
		_button = [button copy];
	}
	return self;
}

- (BOOL)send
{
	self.chosen = NO;
	return [NSApp sendAction:@selector(showLaTeXPanelSettings:) to:nil from:self] && self.chosen;
}

@end
