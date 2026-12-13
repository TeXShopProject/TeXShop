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

static BOOL TSSameValue(id _Nullable one, id _Nullable other)
{
	return one == other || (one != nil && other != nil && [one isEqual:other]);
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

#pragma mark - Checking a value (import and export)

@interface TSLaTeXPanelChecker : NSObject
@property (strong) TSLaTeXPanelCatalog *catalog;
@property (strong) NSMutableArray<NSString *> *problems;
@property (strong) NSMutableArray<NSNumber *> *repairs;
@end

@implementation TSLaTeXPanelChecker

- (void)addProblem:(NSString *)place repair:(TSLaTeXPanelRepair)repair
{
	[self.problems addObject:place];
	[self.repairs addObject:@(repair)];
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

// How many shapes the button shows: those it lists, and those it came with that are neither listed nor removed.
- (NSUInteger)shapeCountOf:(NSDictionary *)button identifier:(NSString *)identifier
{
	NSMutableSet<NSString *> *shapes = [NSMutableSet set];
	for (id item in TSAs(button[TSShapesKey], [NSArray class])) {
		NSString *shape = TSAs(TSAs(item, [NSDictionary class])[TSIDKey], [NSString class]);
		if (shape != nil && [self isKnownShape:shape ofButton:identifier])
			[shapes addObject:TSLaTeXPanelNormalizedIdentifier(shape)];
	}
	NSArray *removed = TSAs(button[TSRemovedKey], [NSArray class]) ?: @[];
	for (TSLaTeXPanelShape *own in [self.catalog defaultButtonWithIdentifier:identifier].shapes)
		if (![removed containsObject:own.identifier])
			[shapes addObject:TSLaTeXPanelNormalizedIdentifier(own.identifier)];
	return [shapes count];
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
		// A duplicate the button does not show: deleting the shape removes it, while the button keeps another shape;
		// otherwise deleting the button, for a custom one, or Reset All.
		BOOL deletable = !hidden && [self shapeCountOf:button identifier:identifier] >= 2;
		for (NSString *duplicate in duplicates)
			[self addProblem:[NSString stringWithFormat:@"%@.Shapes (%@)", place, duplicate]
					  repair:deletable ? TSLaTeXPanelRepairDeleteShape : custom ? TSLaTeXPanelRepairDeleteButton : TSLaTeXPanelRepairResetAll];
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

TSLaTeXPanelFileKind TSLaTeXPanelCheckValue(id value, TSLaTeXPanelCatalog *catalog, NSArray<NSString *> **problems)
{
	return TSLaTeXPanelCheckValueWithRepairs(value, catalog, problems, NULL);
}

TSLaTeXPanelFileKind TSLaTeXPanelCheckValueWithRepairs(id value, TSLaTeXPanelCatalog *catalog, NSArray<NSString *> **problems,
													   NSArray<NSNumber *> **repairs)
{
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
	id buttons = dictionary[TSButtonsKey];
	if (buttons != nil && TSAs(buttons, [NSDictionary class]) == nil)
		[checker addProblem:TSButtonsKey repair:TSLaTeXPanelRepairResetAll];
	else
		for (NSString *identifier in [[(NSDictionary *)buttons allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			NSString *place = [NSString stringWithFormat:@"Buttons.%@", identifier];
			NSDictionary *button = TSAs(((NSDictionary *)buttons)[identifier], [NSDictionary class]);
			if (button == nil)
				// A button that is not a dictionary: Reset Button removes it, if it is one TeXShop has.
				[checker addProblem:place repair:[checker isKnownButton:identifier custom:NO] ? TSLaTeXPanelRepairResetButton : TSLaTeXPanelRepairResetAll];
			else if ([checker isKnownButton:identifier custom:NO])
				[checker checkButton:button identifier:identifier custom:NO hidden:NO at:place];
		}
	id custom = dictionary[TSCustomKey];
	if (custom != nil && TSAs(custom, [NSArray class]) == nil)
		[checker addProblem:TSCustomKey repair:TSLaTeXPanelRepairResetAll];
	else {
		NSMutableSet<NSString *> *seen = [NSMutableSet set];
		NSUInteger index = 0;
		for (id item in (NSArray *)custom) {
			NSDictionary *button = TSAs(item, [NSDictionary class]);
			NSString *identifier = TSAs(button[TSIDKey], [NSString class]);
			NSString *place = [NSString stringWithFormat:@"Custom[%lu]", (unsigned long)index++];
			if (identifier == nil) {
				[checker addProblem:place repair:TSLaTeXPanelRepairResetAll];
				continue;
			}
			if (![checker isKnownButton:identifier custom:YES])
				continue;
			NSUInteger before = [checker.problems count];
			[checker checkButton:button identifier:identifier custom:YES
						  hidden:[seen containsObject:TSLaTeXPanelNormalizedIdentifier(identifier)] at:place];
			for (NSUInteger i = before; i < [checker.problems count]; i++)
				checker.problems[i] = [NSString stringWithFormat:@"%@ (%@)", checker.problems[i], identifier];
			[seen addObject:TSLaTeXPanelNormalizedIdentifier(identifier)];
		}
		if ([seen count] > TSLaTeXPanelCustomLimit)
			[checker addProblem:[NSString stringWithFormat:@"Custom (%lu > %lu)", (unsigned long)[seen count], (unsigned long)TSLaTeXPanelCustomLimit]
						 repair:TSLaTeXPanelRepairDeleteToLimit];
	}
	if (problems)
		*problems = [checker.problems copy];
	if (repairs)
		*repairs = [checker.repairs copy];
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
	return self.originalValue != nil;
}

@end

#pragma mark - The buttons a value makes

// The buttons a stored value makes, by group and by identifier (normalized), and how many custom buttons it could show.
@interface TSLaTeXPanelOverlay : NSObject
@property (copy) NSDictionary<NSString *, NSArray<TSLaTeXPanelButton *> *> *groups;
@property (copy) NSDictionary<NSString *, TSLaTeXPanelButton *> *buttons;
@property NSUInteger displayableCustomCount;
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
	if (TSSameValue(value, self.storedValue))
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

// A button as an entry of the stored value makes it over the one TeXShop comes with (nil for one the user added).
// What cannot be used is left out of what is shown; the entry itself is not changed.
- (TSLaTeXPanelButton *)button:(NSString *)identifier group:(NSString *)group original:(TSLaTeXPanelButton *_Nullable)original entry:(id _Nullable)value
{
	NSDictionary *entry = TSAs(value, [NSDictionary class]);
	if (entry == nil && original != nil)
		return original;
	NSArray *listed = TSAs(entry[TSShapesKey], [NSArray class]);
	NSMutableSet<NSString *> *removed = [NSMutableSet set];
	for (id item in TSAs(entry[TSRemovedKey], [NSArray class]))
		if ([item isKindOfClass:[NSString class]] && [self isDefaultShape:item ofButton:original])
			[removed addObject:item];
	NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	for (id item in listed) {
		NSDictionary *shape = TSAs(item, [NSDictionary class]);
		NSString *shapeIdentifier = TSAs(shape[TSIDKey], [NSString class]);
		if (shapeIdentifier == nil)
			continue;
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(shapeIdentifier);
		if ([seen containsObject:normalized])
			continue;
		id command = shape[TSCommandKey];
		if (command != nil && TSAs(command, [NSString class]) == nil)
			continue;
		TSLaTeXPanelShape *own = [original shapeWithIdentifier:shapeIdentifier];
		if (own != nil && [self isDefaultShape:shapeIdentifier ofButton:original]) {
			[seen addObject:normalized];
			if (![removed containsObject:shapeIdentifier])
				[shapes addObject:command != nil ? [own shapeWithCommand:command] : own];
		} else if (TSLaTeXPanelIsUserIdentifier(shapeIdentifier)) {
			[seen addObject:normalized];
			[shapes addObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:shapeIdentifier command:command ?: @"" defaultCommand:nil pictureName:nil]];
		}
	}
	// The shapes TeXShop comes with that the entry neither lists nor removed follow: a shape added in a later
	// version reaches buttons the user changed.
	for (TSLaTeXPanelShape *own in original.shapes)
		if (![seen containsObject:own.identifier] && ![removed containsObject:own.identifier])
			[shapes addObject:own];
	if ([shapes count] == 0 && original != nil)
		[shapes addObject:[original.shapes firstObject]];
	NSString *chosen = TSAs(entry[TSChosenKey], [NSString class]);
	NSString *title = [group isEqualToString:TSLaTeXPanelGroupCustomized] ? TSAs(entry[TSTitleKey], [NSString class]) : nil;
	return [[TSLaTeXPanelButton alloc] initWithIdentifier:identifier group:group explicitTitle:title shapes:shapes chosenShapeIdentifier:chosen];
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
	TSLaTeXPanelOverlay *overlay = [[TSLaTeXPanelOverlay alloc] init];
	overlay.groups = groups;
	overlay.buttons = buttons;
	overlay.displayableCustomCount = displayable;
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

// Whether the container of the stored value under the key is absent or of its kind (Buttons a dictionary, Custom an
// array).
static BOOL TSContainerIsSound(NSDictionary *_Nullable value, NSString *key)
{
	id container = value[key];
	return container == nil || [container isKindOfClass:[key isEqualToString:TSCustomKey] ? [NSArray class] : [NSDictionary class]];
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
	NSString *group = TSLaTeXPanelIsUserIdentifier(identifier) ? TSLaTeXPanelGroupCustomized : [self.catalog groupOfButton:identifier];
	return group != nil && [self canChangeGroup:group];
}

- (NSDictionary *_Nullable)storedDictionary
{
	return self.state == TSLaTeXPanelStoredStateCurrent || self.state == TSLaTeXPanelStoredStateNewer ? self.storedValue : nil;
}

- (BOOL)hasStoredEntryForButton:(NSString *)identifier
{
	NSDictionary *dictionary = [self storedDictionary];
	if (![self isKnownCustomIdentifier:identifier])
		return TSAs(dictionary[TSButtonsKey], [NSDictionary class])[identifier] != nil;
	if (TSAs(dictionary[TSCustomKey], [NSArray class]) == nil)
		return NO;
	for (id item in dictionary[TSCustomKey]) {
		NSDictionary *element = TSAs(item, [NSDictionary class]);
		if (TSLaTeXPanelIdentifiersMatch(TSAs(element[TSIDKey], [NSString class]), identifier))
			return TSLaTeXPanelIsUserIdentifier(identifier) || [element count] > 1;
	}
	return NO;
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
		if ([value isEqual:compared])
			return nil;
		if (origin != TSLaTeXPanelChangeOriginMigration && value[TSImportedKey] == nil)
			value[TSImportedKey] = TSSkippedRecord();
		if (!TSSameValue([self.defaults objectForKey:TSLaTeXPanelButtonsKey], self.storedValue))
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

// What the stored value keeps of a button: what differs from the button TeXShop comes with, and whatever this
// version does not know in the entry it had (`old`). Empty for a button TeXShop comes with that is as it came, with
// no shape kept as chosen. `reset` leaves out all of the old entry.
- (NSDictionary *)entryOfButton:(TSLaTeXPanelButton *)button old:(NSDictionary *_Nullable)old
{
	TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:button.identifier];
	BOOL custom = [button isCustom];
	NSSet<NSString *> *known = custom ? [NSSet setWithArray:@[TSIDKey, TSShapesKey, TSRemovedKey, TSChosenKey, TSTitleKey]]
		: [NSSet setWithArray:@[TSShapesKey, TSRemovedKey, TSChosenKey]];
	NSMutableDictionary *entry = [NSMutableDictionary dictionary];
	for (NSString *key in old)
		if (![known containsObject:key])
			entry[key] = old[key];

	NSMutableDictionary<NSString *, NSDictionary *> *oldShapes = [NSMutableDictionary dictionary];
	NSMutableArray *unknownShapes = [NSMutableArray array];
	for (id item in TSAs(old[TSShapesKey], [NSArray class])) {
		NSDictionary *shape = TSAs(item, [NSDictionary class]);
		NSString *identifier = TSAs(shape[TSIDKey], [NSString class]);
		if (identifier == nil)
			continue;
		if (!TSLaTeXPanelIsUserIdentifier(identifier) && ![self isDefaultShape:identifier ofButton:original])
			[unknownShapes addObject:shape];
		else if (oldShapes[TSLaTeXPanelNormalizedIdentifier(identifier)] == nil)
			oldShapes[TSLaTeXPanelNormalizedIdentifier(identifier)] = shape;
	}
	NSMutableArray *shapes = [NSMutableArray array];
	// The shapes it came with, as far as they are kept, in their order and with their commands, need no Shapes:
	// the removed ones are told by Removed.
	NSMutableArray<NSString *> *keptOrder = [NSMutableArray array];
	for (TSLaTeXPanelShape *own in original.shapes)
		if ([button shapeWithIdentifier:own.identifier] != nil)
			[keptOrder addObject:own.identifier];
	BOOL asItCame = original != nil && [button.shapes count] == [keptOrder count];
	for (NSUInteger i = 0; i < [button.shapes count]; i++) {
		TSLaTeXPanelShape *shape = button.shapes[i];
		NSMutableDictionary *item = [NSMutableDictionary dictionary];
		NSDictionary *oldShape = oldShapes[TSLaTeXPanelNormalizedIdentifier(shape.identifier)];
		for (NSString *key in oldShape)
			if (![key isEqualToString:TSIDKey] && ![key isEqualToString:TSCommandKey]) {
				item[key] = oldShape[key];
				asItCame = NO;
			}
		item[TSIDKey] = shape.identifier;
		BOOL own = [self isDefaultShape:shape.identifier ofButton:original];
		if (!own || ![shape.command isEqualToString:[original shapeWithIdentifier:shape.identifier].defaultCommand]) {
			item[TSCommandKey] = shape.command;
			asItCame = NO;
		}
		if (asItCame && ![keptOrder[i] isEqualToString:shape.identifier])
			asItCame = NO;
		[shapes addObject:item];
	}
	if (!asItCame)
		entry[TSShapesKey] = [shapes arrayByAddingObjectsFromArray:unknownShapes];
	else if ([unknownShapes count])
		entry[TSShapesKey] = unknownShapes;

	NSMutableArray *removed = [NSMutableArray array];
	for (TSLaTeXPanelShape *own in original.shapes) {
		BOOL kept = NO;
		for (TSLaTeXPanelShape *shape in button.shapes)
			kept = kept || [shape.identifier isEqualToString:own.identifier];
		if (!kept)
			[removed addObject:own.identifier];
	}
	for (id item in TSAs(old[TSRemovedKey], [NSArray class]))
		if ([item isKindOfClass:[NSString class]] && ![self isDefaultShape:item ofButton:original])
			[removed addObject:item];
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

// The list of custom buttons with the buttons shown replaced by `buttons`; the elements not shown stay in their
// places, except the duplicates of a button deleted, which go with it. Nil for no list (the twelve TeXShop comes
// with, as they came).
- (NSArray *_Nullable)customListOf:(NSDictionary *)current with:(NSArray<TSLaTeXPanelButton *> *)buttons
							 reset:(NSSet<NSString *> *)reset
{
	NSArray *elements = [self customElementsOfValue:current];
	NSIndexSet *shown = [self shownCustomIndexesOf:elements displayable:NULL];
	NSMutableSet<NSString *> *deleted = [NSMutableSet set];
	[shown enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
		NSString *identifier = TSAs(elements[i][TSIDKey], [NSString class]);
		if (identifier != nil)
			[deleted addObject:TSLaTeXPanelNormalizedIdentifier(identifier)];
	}];
	for (TSLaTeXPanelButton *button in buttons)
		[deleted removeObject:TSLaTeXPanelNormalizedIdentifier(button.identifier)];
	NSDictionary *(^oldElement)(NSString *) = ^NSDictionary *(NSString *identifier) {
		for (NSUInteger i = 0; i < [elements count]; i++)
			if ([shown containsIndex:i] && TSLaTeXPanelIdentifiersMatch(elements[i][TSIDKey], identifier))
				return elements[i];
		return nil;
	};
	NSDictionary *(^encode)(TSLaTeXPanelButton *) = ^NSDictionary *(TSLaTeXPanelButton *button) {
		NSString *normalized = TSLaTeXPanelNormalizedIdentifier(button.identifier);
		return [self entryOfButton:button old:[reset containsObject:normalized] ? nil : oldElement(button.identifier)];
	};
	NSMutableArray *list = [NSMutableArray array];
	NSUInteger next = 0;
	for (NSUInteger i = 0; i < [elements count]; i++) {
		if (![shown containsIndex:i]) {
			NSString *identifier = TSAs(TSAs(elements[i], [NSDictionary class])[TSIDKey], [NSString class]);
			if (identifier == nil || ![deleted containsObject:TSLaTeXPanelNormalizedIdentifier(identifier)])
				[list addObject:elements[i]];
			continue;
		}
		if (next < [buttons count])
			[list addObject:encode(buttons[next++])];
		// Buttons added go after the last one shown.
		if (i == [shown lastIndex])
			while (next < [buttons count])
				[list addObject:encode(buttons[next++])];
	}
	while (next < [buttons count])
		[list addObject:encode(buttons[next++])];
	// The twelve as TeXShop comes with them, and nothing else: no list.
	NSArray<TSLaTeXPanelButton *> *originals = [self.catalog defaultButtonsOfGroup:TSLaTeXPanelGroupCustomized];
	BOOL asTheyCame = [list count] == [originals count];
	for (NSUInteger i = 0; asTheyCame && i < [list count]; i++)
		asTheyCame = [list[i] isEqual:@{TSIDKey: originals[i].identifier}];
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
		if ([changed isCustom]) {
			NSMutableArray *custom = [[self buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
			NSUInteger index = [custom indexOfObject:button];
			if (index == NSNotFound)
				return nil;
			custom[index] = changed;
			return [self value:current setting:TSCustomKey to:[self customListOf:current with:custom reset:[NSSet set]]];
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
			made = [made buttonWithExplicitTitle:[self.catalog faceOfButton:source compiledTitle:nil language:nil].title];
		[custom insertObject:made atIndex:index + 1];
		return [self value:current setting:TSCustomKey to:[self customListOf:current with:custom reset:[NSSet set]]];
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
	// The shape kept, or when none is kept the first usable one: choosing it again writes nothing.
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
		return [self value:current setting:TSCustomKey to:[self customListOf:current with:buttons reset:[NSSet set]]];
	}];
}

- (TSLaTeXPanelStoreWrite *)resetButton:(NSString *)identifier
{
	if (TSLaTeXPanelIsUserIdentifier(identifier) || [self.catalog defaultButtonWithIdentifier:identifier] == nil)
		return nil;
	return [self writeWithOrigin:TSLaTeXPanelChangeOriginSettings exhausted:NULL make:^NSDictionary *(NSDictionary *current) {
		if (![self hasStoredEntryForButton:identifier])
			return nil;
		TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:identifier];
		if ([original isCustom]) {
			NSMutableArray *custom = [[self buttonsOfGroup:TSLaTeXPanelGroupCustomized] mutableCopy];
			NSUInteger index = [custom indexOfObject:[self buttonWithIdentifier:identifier]];
			if (index == NSNotFound)
				return nil;
			custom[index] = original;
			return [self value:current setting:TSCustomKey
							to:[self customListOf:current with:custom reset:[NSSet setWithObject:identifier]]];
		}
		NSMutableDictionary *buttons = [TSAs(current[TSButtonsKey], [NSDictionary class]) mutableCopy];
		[buttons removeObjectForKey:identifier];
		return [self value:current setting:TSButtonsKey to:[buttons count] ? buttons : nil];
	}];
}

- (TSLaTeXPanelStoreWrite *)restoreValue:(id)value expecting:(id)expected
{
	NSAssert([NSThread isMainThread], @"The LaTeX Panel's buttons are read and written on the main thread");
	[self takeInStoredValue];
	if (self.readOnly || !TSSameValue(self.storedValue, expected))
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
	if (TSSameValue(restored, self.storedValue))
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

// Descriptions of what this version does not know in a value: buttons, list elements, keys, shapes and removed shapes.
- (NSCountedSet<NSString *> *)unknownItemsOf:(id _Nullable)value
{
	NSCountedSet *items = [NSCountedSet set];
	NSDictionary *dictionary = TSAs(value, [NSDictionary class]);
	void (^button)(NSString *, NSDictionary *, BOOL) = ^(NSString *place, NSDictionary *entry, BOOL custom) {
		NSString *identifier = custom ? entry[TSIDKey] : [place substringFromIndex:2];
		TSLaTeXPanelButton *original = [self.catalog defaultButtonWithIdentifier:identifier];
		NSSet *known = custom ? [NSSet setWithArray:@[TSIDKey, TSShapesKey, TSRemovedKey, TSChosenKey, TSTitleKey]]
			: [NSSet setWithArray:@[TSShapesKey, TSRemovedKey, TSChosenKey]];
		for (NSString *key in entry)
			if (![known containsObject:key])
				[items addObject:[NSString stringWithFormat:@"%@.%@=%@", place, key, entry[key]]];
		for (id item in TSAs(entry[TSShapesKey], [NSArray class])) {
			NSString *shape = TSAs(TSAs(item, [NSDictionary class])[TSIDKey], [NSString class]);
			if (shape != nil && !TSLaTeXPanelIsUserIdentifier(shape) && ![self isDefaultShape:shape ofButton:original])
				[items addObject:[NSString stringWithFormat:@"%@.Shapes=%@", place, item]];
		}
		for (id item in TSAs(entry[TSRemovedKey], [NSArray class]))
			if ([item isKindOfClass:[NSString class]] && ![self isDefaultShape:item ofButton:original])
				[items addObject:[NSString stringWithFormat:@"%@.Removed=%@", place, item]];
	};
	NSDictionary *buttons = TSAs(dictionary[TSButtonsKey], [NSDictionary class]);
	for (NSString *identifier in buttons) {
		NSDictionary *entry = TSAs(buttons[identifier], [NSDictionary class]);
		if (entry != nil && [[self.catalog groupOfButton:identifier] length] && ![self isKnownCustomIdentifier:identifier])
			button([@"B:" stringByAppendingString:identifier], entry, NO);
		else
			[items addObject:[NSString stringWithFormat:@"B:%@=%@", identifier, buttons[identifier]]];
	}
	for (id item in TSAs(dictionary[TSCustomKey], [NSArray class])) {
		NSDictionary *entry = TSAs(item, [NSDictionary class]);
		NSString *identifier = TSAs(entry[TSIDKey], [NSString class]);
		if (identifier != nil && [self isKnownCustomIdentifier:identifier])
			button([@"C:" stringByAppendingString:TSLaTeXPanelNormalizedIdentifier(identifier)], entry, YES);
		else
			[items addObject:[NSString stringWithFormat:@"C=%@", item]];
	}
	return items;
}

- (TSLaTeXPanelReplacement *)replacementWithCandidate:(NSDictionary *)candidate
{
	TSLaTeXPanelReplacement *replacement = [[TSLaTeXPanelReplacement alloc] initPrivately];
	replacement.originalValue = self.storedValue;
	replacement.originalState = self.state;
	replacement.candidate = candidate;
	TSLaTeXPanelOverlay *before = [self overlayOfValue:self.storedValue], *after = [self overlayOfValue:candidate];
	NSMutableSet<NSString *> *identifiers = [NSMutableSet setWithArray:[before.buttons allKeys]];
	[identifiers addObjectsFromArray:[after.buttons allKeys]];
	NSUInteger changed = 0, lost = 0;
	for (NSString *identifier in identifiers) {
		TSLaTeXPanelButton *old = before.buttons[identifier], *new = after.buttons[identifier];
		if (TSSameValue(old, new))
			continue;
		changed++;
		if (old != nil && ![old isEqual:[self.catalog defaultButtonWithIdentifier:identifier]])
			lost++;
	}
	// The order of the custom buttons, and which are there, is one change more.
	NSArray *customBefore = [before.groups[TSLaTeXPanelGroupCustomized] valueForKey:@"identifier"];
	NSArray *customAfter = [after.groups[TSLaTeXPanelGroupCustomized] valueForKey:@"identifier"];
	NSArray *customAsItCame = [[self.catalog defaultButtonsOfGroup:TSLaTeXPanelGroupCustomized] valueForKey:@"identifier"];
	if (!TSSameValue(customBefore, customAfter) && !TSSameValue(customBefore, customAsItCame))
		lost++;
	replacement.changedButtonCount = changed;
	replacement.lostChangeCount = lost;
	NSCountedSet *unknownBefore = [self unknownItemsOf:self.storedValue], *unknownAfter = [self unknownItemsOf:candidate];
	NSUInteger gone = 0;
	for (NSString *item in unknownBefore)
		if ([unknownBefore countForObject:item] > [unknownAfter countForObject:item])
			gone += [unknownBefore countForObject:item] - [unknownAfter countForObject:item];
	replacement.lostUnknownItemCount = gone;
	return replacement;
}

- (TSLaTeXPanelReplacement *)replacementResettingAll
{
	[self takeInStoredValue];
	TSLaTeXPanelStoredState state = self.state;
	NSMutableDictionary *candidate = state == TSLaTeXPanelStoredStateCurrent ? [self.storedValue mutableCopy] : [NSMutableDictionary dictionary];
	[candidate removeObjectForKey:TSButtonsKey];
	[candidate removeObjectForKey:TSCustomKey];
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
		NSURL *url = [self.backupFolder URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"plist"]];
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
	if (!TSSameValue([self.defaults objectForKey:TSLaTeXPanelButtonsKey], replacement.originalValue)) {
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
	if (!TSSameValue([self.defaults objectForKey:TSLaTeXPanelButtonsKey], replacement.originalValue)) {
		[self takeInStoredValue];
		return TSLaTeXPanelCommitResultChanged;
	}
	self.storedValue = replacement.originalValue;
	TSLaTeXPanelStoreWrite *written = [self write:replacement.candidate origin:TSLaTeXPanelChangeOriginReplacement];
	if (write)
		*write = written;
	return TSLaTeXPanelCommitResultCommitted;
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
	if (TSLaTeXPanelCheckValueWithRepairs(value, self.catalog, problems, repairs) != TSLaTeXPanelFileKindCurrent)
		return nil;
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

// What completion.plist changes: the entries that differ from what TeXShop came with, as the first shape of their
// buttons, and the custom buttons when they differ. Counts the entries that could be used.
- (void)takeLegacyCompletion:(NSDictionary *)completion buttons:(NSMutableDictionary *)buttons
					  custom:(NSArray *_Nullable *_Nonnull)custom usable:(NSUInteger *)usable
{
	*custom = nil;
	*usable = 0;
	for (NSString *group in self.catalog.groups) {
		NSArray *entries = TSAs(completion[[self.catalog legacyKeyOfGroup:group]], [NSArray class]);
		if (entries == nil)
			continue;
		if ([group isEqualToString:TSLaTeXPanelGroupCustomized]) {
			if ([entries count] == 0) {
				// No custom buttons, said in so many words.
				(*usable)++;
				*custom = @[];
				continue;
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
				if (original != nil) {
					// A title the button came with, in its place, over a command with a name: the button shows the name.
					BOOL ownTitle = [title isEqualToString:[self.catalog legacyTitleOfButton:original.identifier] ?: @""]
						&& TSLaTeXPanelInsertedName(command) != nil;
					TSLaTeXPanelButton *button = [original buttonWithCommand:command ofShape:[original.shapes firstObject].identifier];
					[list addObject:[button buttonWithExplicitTitle:ownTitle ? nil : title]];
				} else {
					TSLaTeXPanelShape *shape = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:command defaultCommand:nil pictureName:nil];
					[list addObject:[[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:TSLaTeXPanelGroupCustomized
																	 explicitTitle:title shapes:@[shape] chosenShapeIdentifier:nil]];
				}
			}
			if ([list count])
				*custom = [self customListOf:@{} with:list reset:[NSSet set]] ?: (id)[NSNull null];
			continue;
		}
		for (TSLaTeXPanelButton *original in [self.catalog defaultButtonsOfGroup:group]) {
			NSInteger position = [self.catalog legacyPositionOfButton:original.identifier];
			if (position == NSNotFound || position >= (NSInteger)[entries count])
				continue;
			NSString *command = TSAs(entries[(NSUInteger)position], [NSString class]);
			if (command == nil)
				continue;
			(*usable)++;
			// Only exactly what TeXShop came with is unchanged.
			TSLaTeXPanelShape *first = [original.shapes firstObject];
			if ([command isEqualToString:first.defaultCommand])
				continue;
			buttons[original.identifier] = [self entryOfButton:[original buttonWithCommand:command ofShape:first.identifier] old:nil];
		}
	}
}

// The shapes the former versions kept as chosen (LaTeXPanelShapes: key, index), as Chosen of their buttons.
- (void)takeLegacyChoicesInto:(NSMutableDictionary *)buttons
{
	NSDictionary *choices = TSAs([self.defaults objectForKey:TSLaTeXPanelLegacyShapesKey], [NSDictionary class]);
	for (NSString *key in [[choices allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		NSString *identifier = [self.catalog buttonOfLegacyShapesKey:key];
		TSLaTeXPanelButton *original = identifier != nil ? [self.catalog defaultButtonWithIdentifier:identifier] : nil;
		NSInteger index = 0;
		if (original == nil || !TSIntegerOf(choices[key], &index) || index <= 0 || index >= (NSInteger)[original.shapes count])
			continue;
		TSLaTeXPanelButton *button = [self button:identifier group:original.group original:original entry:buttons[identifier]];
		button = [button buttonWithChosenShapeIdentifier:original.shapes[(NSUInteger)index].identifier];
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
		if (current[TSButtonsKey] != nil || current[TSCustomKey] != nil) {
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
			for (NSString *group in self.catalog.groups)
				shaped = shaped || TSAs(completion[[self.catalog legacyKeyOfGroup:group]], [NSArray class]) != nil;
			NSUInteger usable = 0;
			if (shaped)
				[self takeLegacyCompletion:completion buttons:buttons custom:&custom usable:&usable];
			if (usable > 0)
				result = TSLaTeXPanelMigrationResultImported;
		}
		[self takeLegacyChoicesInto:buttons];
		if ([buttons count])
			value[TSButtonsKey] = buttons;
		if (custom != nil && ![custom isEqual:[NSNull null]])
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
