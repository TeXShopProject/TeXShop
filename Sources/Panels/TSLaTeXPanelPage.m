// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelPage.h"

NSErrorDomain const TSLaTeXPanelPageErrorDomain = @"TSLaTeXPanelPageErrorDomain";
static NSString *const TSPageFormat = @"TeXShop LaTeX Panel Page";
static const NSInteger TSPageVersion = 1;

static NSString *_Nullable TSPageString(id _Nullable value)
{
	NSString *string = [value isKindOfClass:[NSString class]] ? value : nil;
	// The settings with a null character in them could not be written to a file, a backup for one.
	return [string rangeOfString:@"\0"].location == NSNotFound ? string : nil;
}

static BOOL TSPageInteger(id _Nullable value, NSInteger *integer)
{
	NSNumber *number = [value isKindOfClass:[NSNumber class]] ? value : nil;
	if (number == nil || CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID())
		return NO;
	// Compared as the number read: converted first, a large one would wrap round and one just over an integer be rounded.
	if (fabs([number doubleValue]) >= 1e15) {
		*integer = [number doubleValue] > 0 ? NSIntegerMax : NSIntegerMin;
		return YES;
	}
	NSDecimal exact = [number decimalValue], rounded;
	NSDecimalRound(&rounded, &exact, 0, NSRoundPlain);
	if (NSDecimalCompare(&rounded, &exact) != NSOrderedSame)
		return NO;
	*integer = [number integerValue];
	return YES;
}

@implementation TSLaTeXPanelPage

- (instancetype)initWithTitle:(NSString *)title buttons:(NSDictionary<NSNumber *, TSLaTeXPanelButton *> *)buttons columns:(NSInteger)columns
{
	if ((self = [super init])) {
		_title = [title copy];
		_buttons = [buttons copy];
		_columns = columns;
	}
	return self;
}

- (instancetype)initWithJSONData:(NSData *)data group:(NSString *)group rows:(NSInteger)rows columns:(NSInteger)columns error:(NSError **)error
{
	NSError *(^failure)(TSLaTeXPanelPageError) = ^(TSLaTeXPanelPageError code) {
		return [NSError errorWithDomain:TSLaTeXPanelPageErrorDomain code:code userInfo:nil];
	};
	id value = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
	NSDictionary *file = [value isKindOfClass:[NSDictionary class]] ? value : nil;
	NSInteger version = 0;
	if (![TSPageString(file[@"format"]) isEqualToString:TSPageFormat] || !TSPageInteger(file[@"version"], &version) || version < 1) {
		if (error)
			*error = failure(TSLaTeXPanelPageErrorBroken);
		return nil;
	}
	if (version > TSPageVersion) {
		if (error)
			*error = failure(TSLaTeXPanelPageErrorNewer);
		return nil;
	}
	NSArray *entries = [file[@"buttons"] isKindOfClass:[NSArray class]] ? file[@"buttons"] : nil;
	NSString *title = file[@"title"] == nil ? @"" : TSPageString(file[@"title"]);
	NSMutableDictionary<NSNumber *, TSLaTeXPanelButton *> *buttons = [NSMutableDictionary dictionary];
	BOOL sound = entries != nil && title != nil;
	for (id item in entries) {
		NSDictionary *entry = [item isKindOfClass:[NSDictionary class]] ? item : nil;
		NSInteger row = 0, column = 0;
		NSArray *shapeEntries = [entry[@"shapes"] isKindOfClass:[NSArray class]] ? entry[@"shapes"] : nil;
		if (!TSPageInteger(entry[@"row"], &row) || !TSPageInteger(entry[@"column"], &column) || row < 1 || row > rows
			|| column < 1 || column > columns || [shapeEntries count] == 0) {
			sound = NO;
			break;
		}
		NSNumber *tag = @((row - 1) * columns + column - 1);
		NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
		for (id shapeItem in shapeEntries) {
			NSDictionary *shape = [shapeItem isKindOfClass:[NSDictionary class]] ? shapeItem : nil;
			NSString *content = TSPageString(shape[@"content"]);
			BOOL kinds = YES;
			for (NSString *key in @[@"title", @"icon", @"display", @"description"])
				kinds = kinds && (shape[key] == nil || TSPageString(shape[key]) != nil);
			if ([content length] == 0 || !kinds) {
				sound = NO;
				break;
			}
			NSString *icon = TSPageString(shape[@"icon"]);
			// A shape with an icon shows it, unless the file says that it shows its title.
			BOOL showsTitle = icon == nil || [TSPageString(shape[@"display"]) isEqualToString:@"title"];
			[shapes addObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:content defaultCommand:nil
				pictureName:nil title:TSPageString(shape[@"title"]) usage:TSPageString(shape[@"description"]) iconName:icon prefersTitle:showsTitle]];
		}
		if (!sound || buttons[tag] != nil) {
			sound = NO;
			break;
		}
		buttons[tag] = [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:group shapes:shapes chosenShapeIdentifier:nil];
	}
	if (!sound) {
		if (error)
			*error = failure(TSLaTeXPanelPageErrorBroken);
		return nil;
	}
	return [self initWithTitle:[TSLaTeXPanelPage titleOnOneLine:title ?: @""] buttons:buttons columns:columns];
}

+ (NSString *)titleOnOneLine:(NSString *)title
{
	NSCharacterSet *spaces = [NSCharacterSet whitespaceCharacterSet];
	NSMutableArray<NSString *> *lines = [NSMutableArray array];
	for (NSString *line in [title componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
		NSString *trimmed = [line stringByTrimmingCharactersInSet:spaces];
		if ([trimmed length])
			[lines addObject:trimmed];
	}
	return [lines componentsJoinedByString:@" "];
}

- (TSLaTeXPanelPage *)pageByTranslating:(NSString *(NS_NOESCAPE ^)(NSString *))translate
{
	NSMutableDictionary<NSNumber *, TSLaTeXPanelButton *> *buttons = [NSMutableDictionary dictionary];
	for (NSNumber *tag in self.buttons) {
		NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
		for (TSLaTeXPanelShape *shape in self.buttons[tag].shapes) {
			NSString *usage = shape.usage;
			[shapes addObject:usage != nil ? [shape shapeWithUsage:translate(usage)] : shape];
		}
		buttons[tag] = [self.buttons[tag] buttonWithShapes:shapes];
	}
	return [[TSLaTeXPanelPage alloc] initWithTitle:self.title buttons:buttons columns:self.columns];
}

- (NSData *)JSONData
{
	NSMutableArray *entries = [NSMutableArray array];
	for (NSNumber *tag in [[self.buttons allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
		NSMutableArray *shapes = [NSMutableArray array];
		TSLaTeXPanelButton *button = self.buttons[tag];
		// The shape the button shows first: a page read shows the first shape of each button.
		NSMutableArray<TSLaTeXPanelShape *> *ordered = [button.usableShapes mutableCopy];
		TSLaTeXPanelShape *front = button.displayedShape;
		if (front != nil && [ordered containsObject:front]) {
			[ordered removeObject:front];
			[ordered insertObject:front atIndex:0];
		}
		for (TSLaTeXPanelShape *shape in ordered) {
			NSMutableDictionary *entry = [@{@"content": shape.command} mutableCopy];
			entry[@"title"] = shape.title;
			entry[@"icon"] = shape.iconName;
			entry[@"display"] = shape.iconName != nil && shape.prefersTitle ? @"title" : nil;
			entry[@"description"] = [shape.usage length] ? shape.usage : nil;
			[shapes addObject:entry];
		}
		if ([shapes count])
			[entries addObject:@{@"row": @([tag integerValue] / self.columns + 1), @"column": @([tag integerValue] % self.columns + 1), @"shapes": shapes}];
	}
	NSDictionary *file = @{@"format": TSPageFormat, @"version": @(TSPageVersion), @"title": self.title, @"buttons": entries};
	return [NSJSONSerialization dataWithJSONObject:file options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:NULL] ?: [NSData data];
}

@end
