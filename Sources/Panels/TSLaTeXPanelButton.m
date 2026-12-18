// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSLaTeXPanelButton.h"
#import "TSLaTeXPanelCatalog.h"

static NSString *const TSUserPrefix = @"u:";

BOOL TSLaTeXPanelIsUserIdentifier(NSString *identifier)
{
	if (![identifier hasPrefix:TSUserPrefix])
		return NO;
	NSString *uuid = [identifier substringFromIndex:[TSUserPrefix length]];
	// NSUUID takes a UUID in either case; only the 36 characters of one are an identifier.
	return [uuid length] == 36 && [[NSUUID alloc] initWithUUIDString:uuid] != nil;
}

NSString *TSLaTeXPanelNormalizedIdentifier(NSString *identifier)
{
	if (!TSLaTeXPanelIsUserIdentifier(identifier))
		return identifier;
	return [TSUserPrefix stringByAppendingString:[[identifier substringFromIndex:[TSUserPrefix length]] uppercaseString]];
}

BOOL TSLaTeXPanelIdentifiersMatch(NSString *one, NSString *other)
{
	if (one == nil || other == nil)
		return NO;
	return [TSLaTeXPanelNormalizedIdentifier(one) isEqualToString:TSLaTeXPanelNormalizedIdentifier(other)];
}

NSString *TSLaTeXPanelNewUserIdentifier(void)
{
	return [TSUserPrefix stringByAppendingString:[[NSUUID UUID] UUIDString]];
}

// Whether what follows the command a text begins with is only what that command takes: no other command outside its
// arguments. A text of more commands than one, as \bigl(…\bigr) or \left\{…\right., is not named by the first: the
// name would say the half of what it inserts. Arguments are the groups in braces and an optional argument in brackets
// that a group in braces follows (\sqrt[•]{…}); the brackets of \bigl[…\bigr] are not one.
static BOOL TSIsOneCommand(NSString *rest)
{
	NSUInteger length = [rest length], depth = 0;
	for (NSUInteger i = 0; i < length; i++) {
		unichar c = [rest characterAtIndex:i];
		if (c == '\\') {
			if (depth == 0)
				return NO;
			i++;
		} else if (c == '{')
			depth++;
		else if (c == '}') {
			if (depth > 0)
				depth--;
		} else if (c == '[' && depth == 0) {
			// The brackets close at the same depth of braces; an argument in braces after them makes them an argument.
			NSUInteger j = i + 1, inner = 0;
			for (; j < length; j++) {
				unichar d = [rest characterAtIndex:j];
				if (d == '\\')
					j++;
				else if (d == '{')
					inner++;
				else if (d == '}' && inner > 0)
					inner--;
				else if (d == ']' && inner == 0)
					break;
			}
			NSUInteger k = j + 1;
			while (k < length && ([rest characterAtIndex:k] == ' ' || [rest characterAtIndex:k] == '\t'))
				k++;
			if (j < length && k < length && [rest characterAtIndex:k] == '{')
				i = j;
		}
	}
	return YES;
}

NSString *TSLaTeXPanelInsertedName(NSString *command)
{
	// Made once: a title is found for every button each time the buttons are shown again.
	static NSRegularExpression *begin, *macro;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		begin = [NSRegularExpression regularExpressionWithPattern:@"^\\\\begin\\s*\\{([^{}]*)\\}" options:0 error:NULL];
		// The name of a command: all its letters and @, then perhaps a star, and nothing of a longer name after them.
		macro = [NSRegularExpression regularExpressionWithPattern:@"^(\\\\[A-Za-z@]++\\*?+)(?![\\p{L}\\p{M}\\p{N}_:@*])" options:0 error:NULL];
	});
	// The name comes from the command without its tokens and marks (a mark with its note), so that a name only its
	// marks fill (\begin{•‹name›}) is \begin{…}, and one with the selection before it (\begin{#SEL#theorem}) its own.
	NSString *text = [TSLaTeXPanelCommandWithoutMarks(command) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSTextCheckingResult *found = [begin firstMatchInString:text options:0 range:NSMakeRange(0, [text length])];
	if (found != nil) {
		NSString *name = [text substringWithRange:[found rangeAtIndex:1]];
		return ([name length] == 0 || [name containsString:@"#"]) ? @"\\begin{…}" : name;
	}
	found = [macro firstMatchInString:text options:0 range:NSMakeRange(0, [text length])];
	if (found == nil)
		return nil;
	// \verb takes all up to its delimiter again as it is: no command in it counts.
	NSString *name = [text substringWithRange:[found rangeAtIndex:1]];
	if (![name isEqualToString:@"\\verb"] && ![name isEqualToString:@"\\verb*"] && !TSIsOneCommand([text substringFromIndex:NSMaxRange([found range])]))
		return nil;
	return name;
}

// The tokens #SEL#, #INS# and #PASTE# of a text, found once in the text as it is from the left: what joins around a
// token taken out is not a token.
static NSArray<NSTextCheckingResult *> *TSMarksOfCommand(NSString *command)
{
	static NSRegularExpression *pattern;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		pattern = [NSRegularExpression regularExpressionWithPattern:@"#(?:SEL|INS|PASTE)#" options:0 error:NULL];
	});
	return [pattern matchesInString:command options:0 range:NSMakeRange(0, [command length])];
}

// The tokens and the marks of a text in one scan from the left: #SEL#, #INS#, #PASTE#, a mark with a note (• and ‹ up
// to the first › after it, as Next Mark selects it) and a mark (• alone, also when no › follows its ‹).
static NSArray<NSTextCheckingResult *> *TSTokensAndMarksOfCommand(NSString *command)
{
	static NSRegularExpression *pattern;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		pattern = [NSRegularExpression regularExpressionWithPattern:@"#(?:SEL|INS|PASTE)#|\\x{2022}\\x{2039}[^\\x{203A}]*\\x{203A}|\\x{2022}"
															options:0 error:NULL];
	});
	return [pattern matchesInString:command options:0 range:NSMakeRange(0, [command length])];
}

static NSString *TSCommandWithout(NSString *command, NSArray<NSTextCheckingResult *> *found)
{
	NSMutableString *plain = [NSMutableString string];
	NSUInteger from = 0;
	for (NSTextCheckingResult *one in found) {
		NSRange range = [one range];
		[plain appendString:[command substringWithRange:NSMakeRange(from, range.location - from)]];
		from = NSMaxRange(range);
	}
	[plain appendString:[command substringFromIndex:from]];
	return [plain copy];
}

NSString *TSLaTeXPanelPlainCommand(NSString *command)
{
	return TSCommandWithout(command, TSMarksOfCommand(command));
}

NSString *TSLaTeXPanelCommandWithoutMarks(NSString *command)
{
	return TSCommandWithout(command, TSTokensAndMarksOfCommand(command));
}

NSString *TSLaTeXPanelBlankTitle(void)
{
	return NSLocalizedString(@"(Blank)", @"LaTeX Panel: the title of a button whose text shows nothing");
}

// What is not seen in a title: White_Space, Default_Ignorable_Code_Point and the controls (Cc).
static NSCharacterSet *TSInvisibleCharacters(void)
{
	static NSCharacterSet *invisible;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableCharacterSet *set = [[NSCharacterSet whitespaceAndNewlineCharacterSet] mutableCopy];
		[set addCharactersInRange:NSMakeRange(0x0000, 0x20)];
		[set addCharactersInRange:NSMakeRange(0x007F, 0x21)];
		// White_Space beyond what NSCharacterSet counts.
		for (NSNumber *c in @[@0x85, @0xA0, @0x1680, @0x2028, @0x2029, @0x202F, @0x205F, @0x3000])
			[set addCharactersInRange:NSMakeRange([c unsignedIntegerValue], 1)];
		[set addCharactersInRange:NSMakeRange(0x2000, 0x0B)];
		// Default_Ignorable_Code_Point.
		NSUInteger ignorable[][2] = {
			{0x00AD, 1}, {0x034F, 1}, {0x061C, 1}, {0x115F, 2}, {0x17B4, 2}, {0x180B, 5}, {0x200B, 5}, {0x202A, 5},
			{0x2060, 0x10}, {0x3164, 1}, {0xFE00, 0x10}, {0xFEFF, 1}, {0xFFA0, 1}, {0xFFF0, 9}, {0x1BCA0, 4},
			{0x1D173, 8}, {0xE0000, 0x1000}};
		for (size_t i = 0; i < sizeof ignorable / sizeof ignorable[0]; i++)
			[set addCharactersInRange:NSMakeRange(ignorable[i][0], ignorable[i][1])];
		invisible = [set copy];
	});
	return invisible;
}

static BOOL TSIsInvisibleGrapheme(NSString *grapheme)
{
	return [[grapheme stringByTrimmingCharactersInSet:TSInvisibleCharacters()] length] == 0;
}

NSString *TSLaTeXPanelTextTitle(NSString *command)
{
	// The tokens and the marks out (a mark with its note); when nothing else is visible, the tokens and a • for each mark.
	NSArray<NSTextCheckingResult *> *found = TSTokensAndMarksOfCommand(command);
	NSMutableArray<NSString *> *marks = [NSMutableArray array];
	for (NSTextCheckingResult *one in found) {
		NSString *taken = [command substringWithRange:[one range]];
		[marks addObject:[taken hasPrefix:@"#"] ? taken : @"\u2022"];
	}
	NSString *text = TSCommandWithout(command, found);
	__block NSString *title = nil;
	[text enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
		NSMutableArray<NSString *> *graphemes = [NSMutableArray array];
		[line enumerateSubstringsInRange:NSMakeRange(0, [line length]) options:NSStringEnumerationByComposedCharacterSequences
							  usingBlock:^(NSString *grapheme, NSRange range, NSRange enclosing, BOOL *inner) {
			[graphemes addObject:grapheme];
		}];
		NSInteger first = -1, last = -1;
		for (NSUInteger i = 0; i < [graphemes count]; i++)
			if (!TSIsInvisibleGrapheme(graphemes[i])) {
				if (first < 0)
					first = (NSInteger)i;
				last = (NSInteger)i;
			}
		if (first < 0)
			return;
		NSMutableString *taken = [NSMutableString string];
		NSUInteger visible = 0;
		NSInteger i = first;
		for (; i <= last && visible < 12; i++) {
			[taken appendString:graphemes[(NSUInteger)i]];
			if (!TSIsInvisibleGrapheme(graphemes[(NSUInteger)i]))
				visible++;
		}
		// More visible characters after the twelve: the title says so.
		if (i <= last)
			[taken appendString:@"…"];
		title = [taken copy];
		*stop = YES;
	}];
	if (title != nil)
		return title;
	return [marks count] ? [marks componentsJoinedByString:@""] : nil;
}

NSString *TSLaTeXPanelDerivedTitle(NSString *command)
{
	return TSLaTeXPanelInsertedName(command) ?: TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle();
}

NSString *TSLaTeXPanelShapeName(NSString *command)
{
	// The title of rule iv: the marks out, the first line with visible characters, twelve of them and … after; the marks
	// when nothing else is visible; the word for blank when not even a mark is there.
	return TSLaTeXPanelTextTitle(command) ?: TSLaTeXPanelBlankTitle();
}

NSArray<NSString *> *TSLaTeXPanelDistinctNames(NSArray<NSString *> *names, NSString *format)
{
	NSMutableArray<NSString *> *result = [names mutableCopy];
	NSMutableIndexSet *numbered = [NSMutableIndexSet indexSet];
	// Each round numbers at least one name or numbers again names that differ only by their places, so a few rounds
	// end it; the bound only keeps a format without the place from going on for ever.
	for (NSUInteger round = 0; round <= 2 * [names count]; round++) {
		NSCountedSet<NSString *> *counted = [[NSCountedSet alloc] initWithArray:result];
		NSMutableIndexSet *shared = [NSMutableIndexSet indexSet];
		for (NSUInteger index = 0; index < [result count]; index++)
			if ([counted countForObject:result[index]] > 1)
				[shared addIndex:index];
		if ([shared count] == 0)
			break;
		NSMutableIndexSet *fresh = [shared mutableCopy];
		[fresh removeIndexes:numbered];
		NSIndexSet *toNumber = [fresh count] ? fresh : shared;
		[toNumber enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
			result[index] = [NSString stringWithFormat:format, result[index], (unsigned long)(index + 1)];
		}];
		[numbered addIndexes:toNumber];
	}
	return [result copy];
}

NSString *TSLaTeXPanelCommandName(NSString *command)
{
	NSString *plain = TSLaTeXPanelPlainCommand(command);
	return TSIsInvisibleGrapheme(plain) ? TSLaTeXPanelShapeName(command) : plain;
}

#pragma mark -

@implementation TSLaTeXPanelShape

- (instancetype)initWithIdentifier:(NSString *)identifier command:(NSString *)command
					defaultCommand:(NSString *)defaultCommand pictureName:(NSString *)pictureName
{
	return [self initWithIdentifier:identifier command:command defaultCommand:defaultCommand pictureName:pictureName
							  title:nil usage:nil iconName:nil prefersTitle:NO];
}

- (instancetype)initWithIdentifier:(NSString *)identifier command:(NSString *)command defaultCommand:(NSString *)defaultCommand
					   pictureName:(NSString *)pictureName title:(NSString *)title usage:(NSString *)usage
						  iconName:(NSString *)iconName prefersTitle:(BOOL)prefersTitle
{
	if ((self = [super init])) {
		_identifier = [identifier copy];
		_command = [command copy];
		_defaultCommand = [defaultCommand copy];
		// No picture is nil, never an empty name.
		_pictureName = [pictureName length] ? [pictureName copy] : nil;
		_title = [title copy];
		_usage = [usage copy];
		// The picture it came with is no icon of its own.
		_iconName = [iconName length] && ![iconName isEqualToString:_pictureName ?: @""] ? [iconName copy] : nil;
		// Showing the title is kept only where there is an icon to show instead.
		_prefersTitle = prefersTitle && (_iconName ?: _pictureName) != nil;
	}
	return self;
}

- (id)copyWithZone:(NSZone *)zone
{
	return self;
}

- (BOOL)isUsable
{
	return [self.command length] > 0;
}

- (BOOL)isDefault
{
	return self.defaultCommand != nil;
}

- (NSString *)effectivePictureName
{
	return self.iconName ?: self.pictureName;
}

- (NSString *)shownPictureName
{
	return self.prefersTitle ? nil : self.effectivePictureName;
}

- (BOOL)isBlank
{
	return [self.command length] == 0 && [self.title length] == 0 && [self.usage length] == 0 && self.effectivePictureName == nil;
}

- (TSLaTeXPanelShape *)shapeWithCommand:(NSString *)command
{
	return [[TSLaTeXPanelShape alloc] initWithIdentifier:self.identifier command:command defaultCommand:self.defaultCommand pictureName:self.pictureName
												   title:self.title usage:self.usage iconName:self.iconName prefersTitle:self.prefersTitle];
}

- (TSLaTeXPanelShape *)shapeWithTitle:(NSString *)title
{
	return [[TSLaTeXPanelShape alloc] initWithIdentifier:self.identifier command:self.command defaultCommand:self.defaultCommand pictureName:self.pictureName
												   title:title usage:self.usage iconName:self.iconName prefersTitle:self.prefersTitle];
}

- (TSLaTeXPanelShape *)shapeWithUsage:(NSString *)usage
{
	return [[TSLaTeXPanelShape alloc] initWithIdentifier:self.identifier command:self.command defaultCommand:self.defaultCommand pictureName:self.pictureName
												   title:self.title usage:usage iconName:self.iconName prefersTitle:self.prefersTitle];
}

- (TSLaTeXPanelShape *)shapeWithIconName:(NSString *)iconName prefersTitle:(BOOL)prefersTitle
{
	return [[TSLaTeXPanelShape alloc] initWithIdentifier:self.identifier command:self.command defaultCommand:self.defaultCommand pictureName:self.pictureName
												   title:self.title usage:self.usage iconName:iconName prefersTitle:prefersTitle];
}

- (TSLaTeXPanelShape *)shapeAsItCame
{
	return [[TSLaTeXPanelShape alloc] initWithIdentifier:self.identifier command:self.defaultCommand ?: @"" defaultCommand:self.defaultCommand
											 pictureName:self.pictureName];
}

static BOOL TSEqualOrBothNil(id _Nullable one, id _Nullable other)
{
	return one == other || (one != nil && other != nil && [one isEqual:other]);
}

- (BOOL)isEqual:(id)object
{
	if (object == self)
		return YES;
	if (![object isKindOfClass:[TSLaTeXPanelShape class]])
		return NO;
	TSLaTeXPanelShape *other = object; // Swift: object as? TSLaTeXPanelShape
	return [self.identifier isEqualToString:other.identifier] && [self.command isEqualToString:other.command]
		&& TSEqualOrBothNil(self.defaultCommand, other.defaultCommand) && TSEqualOrBothNil(self.pictureName, other.pictureName)
		&& TSEqualOrBothNil(self.title, other.title) && TSEqualOrBothNil(self.usage, other.usage)
		&& TSEqualOrBothNil(self.iconName, other.iconName) && self.prefersTitle == other.prefersTitle;
}

- (NSUInteger)hash
{
	return [self.identifier hash] ^ [self.command hash];
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%@ %@ %@>", [self class], self.identifier, self.command];
}

@end

#pragma mark -

@implementation TSLaTeXPanelButton

- (instancetype)initWithIdentifier:(NSString *)identifier group:(NSString *)group
							shapes:(NSArray<TSLaTeXPanelShape *> *)shapes chosenShapeIdentifier:(NSString *)chosenShapeIdentifier
			defaultShapeIdentifier:(NSString *)defaultShapeIdentifier
{
	if ((self = [super init])) {
		_identifier = [identifier copy];
		_group = [group copy];
		_shapes = [shapes copy];
		_chosenShapeIdentifier = [chosenShapeIdentifier copy];
		_defaultShapeIdentifier = [defaultShapeIdentifier copy];
	}
	return self;
}

- (instancetype)initWithIdentifier:(NSString *)identifier group:(NSString *)group
							shapes:(NSArray<TSLaTeXPanelShape *> *)shapes chosenShapeIdentifier:(NSString *)chosenShapeIdentifier
{
	return [self initWithIdentifier:identifier group:group shapes:shapes chosenShapeIdentifier:chosenShapeIdentifier
			 defaultShapeIdentifier:nil];
}

- (id)copyWithZone:(NSZone *)zone
{
	return self;
}

- (BOOL)isCustom
{
	return TSLaTeXPanelIsUserIdentifier(self.identifier);
}

- (NSArray<TSLaTeXPanelShape *> *)usableShapes
{
	return [self.shapes filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(TSLaTeXPanelShape *shape, NSDictionary *bindings) {
		return [shape isUsable];
	}]];
}

- (NSString *)spokenNameOfShape:(TSLaTeXPanelShape *)shape
{
	NSArray<TSLaTeXPanelShape *> *usable = [self usableShapes];
	NSUInteger index = [usable indexOfObjectIdenticalTo:shape];
	if (index == NSNotFound)
		index = [usable indexOfObject:shape];
	if (index == NSNotFound)
		return TSLaTeXPanelShapeName(shape.command);
	// The names of all the usable shapes of the button are told apart together, so that a name with a place added
	// is not the name of another shape either.
	NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:[usable count]];
	for (TSLaTeXPanelShape *each in usable)
		[names addObject:TSLaTeXPanelShapeName(each.command)];
	NSString *format = NSLocalizedString(@"%@, shape %lu", @"LaTeX Panel: the name of a shape and its place among the button's usable shapes, when another has the same name");
	return TSLaTeXPanelDistinctNames(names, format)[index];
}

- (TSLaTeXPanelShape *)shapeWithIdentifier:(NSString *)identifier
{
	for (TSLaTeXPanelShape *shape in self.shapes)
		if (TSLaTeXPanelIdentifiersMatch(shape.identifier, identifier))
			return shape;
	return nil;
}

- (TSLaTeXPanelShape *)chosenShape
{
	NSString *chosen = self.chosenShapeIdentifier;
	return chosen != nil ? [self shapeWithIdentifier:chosen] : nil;
}

- (TSLaTeXPanelShape *)defaultShape
{
	NSString *identifier = self.defaultShapeIdentifier;
	return identifier != nil ? [self shapeWithIdentifier:identifier] : nil;
}

- (TSLaTeXPanelShape *)implicitShape
{
	// The default shape while it is in the present order and inserts something, wherever it is there; else the first
	// usable shape.
	TSLaTeXPanelShape *preferred = [self defaultShape];
	if ([preferred isUsable])
		return preferred;
	return [[self usableShapes] firstObject];
}

- (TSLaTeXPanelShape *)displayedShape
{
	TSLaTeXPanelShape *chosen = [self chosenShape];
	return [chosen isUsable] ? chosen : [self implicitShape];
}

- (BOOL)isUsable
{
	return [self implicitShape] != nil;
}

- (TSLaTeXPanelButton *)buttonWithShapes:(NSArray<TSLaTeXPanelShape *> *)shapes
{
	return [[TSLaTeXPanelButton alloc] initWithIdentifier:self.identifier group:self.group
												   shapes:shapes chosenShapeIdentifier:self.chosenShapeIdentifier defaultShapeIdentifier:self.defaultShapeIdentifier];
}

- (TSLaTeXPanelButton *)buttonWithChosenShapeIdentifier:(NSString *)identifier
{
	return [[TSLaTeXPanelButton alloc] initWithIdentifier:self.identifier group:self.group
												   shapes:self.shapes chosenShapeIdentifier:identifier defaultShapeIdentifier:self.defaultShapeIdentifier];
}

- (TSLaTeXPanelButton *)buttonWithCommand:(NSString *)command ofShape:(NSString *)shapeIdentifier
{
	NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
	BOOL found = NO;
	for (TSLaTeXPanelShape *shape in self.shapes) {
		BOOL match = TSLaTeXPanelIdentifiersMatch(shape.identifier, shapeIdentifier);
		found = found || match;
		[shapes addObject:match ? [shape shapeWithCommand:command] : shape];
	}
	return found ? [self buttonWithShapes:shapes] : self;
}

- (TSLaTeXPanelButton *)duplicateButton
{
	NSMutableArray<TSLaTeXPanelShape *> *shapes = [NSMutableArray array];
	NSString *chosen = nil;
	for (TSLaTeXPanelShape *shape in self.shapes) {
		TSLaTeXPanelShape *copy = [[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:shape.command
																defaultCommand:nil pictureName:nil title:shape.title usage:shape.usage
																	  iconName:shape.effectivePictureName prefersTitle:shape.prefersTitle];
		if (chosen == nil && TSLaTeXPanelIdentifiersMatch(self.chosenShapeIdentifier, shape.identifier))
			chosen = copy.identifier;
		[shapes addObject:copy];
	}
	// A button with no shape gets one empty shape to be filled in.
	if ([shapes count] == 0)
		[shapes addObject:[[TSLaTeXPanelShape alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() command:@"" defaultCommand:nil pictureName:nil]];
	TSLaTeXPanelButton *duplicate = [[TSLaTeXPanelButton alloc] initWithIdentifier:TSLaTeXPanelNewUserIdentifier() group:self.group
																	 shapes:shapes chosenShapeIdentifier:chosen];
	// The copy has no default shape: when it would show another shape than this button shows (its default shape at
	// work, for a choice kept or not), the copy of the shape shown is chosen. This button's own value is not changed.
	TSLaTeXPanelShape *shown = [self displayedShape];
	NSUInteger index = shown != nil ? [self.shapes indexOfObjectIdenticalTo:shown] : NSNotFound;
	if (index != NSNotFound && index < [shapes count] && !TSLaTeXPanelIdentifiersMatch(duplicate.displayedShape.identifier, shapes[index].identifier))
		duplicate = [duplicate buttonWithChosenShapeIdentifier:shapes[index].identifier];
	return duplicate;
}

- (BOOL)isEqual:(id)object
{
	if (object == self)
		return YES;
	if (![object isKindOfClass:[TSLaTeXPanelButton class]])
		return NO;
	TSLaTeXPanelButton *other = object; // Swift: object as? TSLaTeXPanelButton
	return [self.identifier isEqualToString:other.identifier] && [self.group isEqualToString:other.group]
		&& [self.shapes isEqualToArray:other.shapes]
		&& TSEqualOrBothNil(self.chosenShapeIdentifier, other.chosenShapeIdentifier)
		&& TSEqualOrBothNil(self.defaultShapeIdentifier, other.defaultShapeIdentifier);
}

- (NSUInteger)hash
{
	return [self.identifier hash] ^ [self.shapes count];
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%@ %@ chosen %@ default %@ %@>", [self class], self.identifier, self.chosenShapeIdentifier,
			self.defaultShapeIdentifier, self.shapes];
}

@end

#pragma mark -

@implementation TSLaTeXPanelFace

- (instancetype)initWithTitle:(NSString *)title pictureName:(NSString *)pictureName accessibilityLabel:(NSString *)accessibilityLabel enabled:(BOOL)enabled
{
	if ((self = [super init])) {
		_title = [title copy];
		_pictureName = [pictureName copy];
		_accessibilityLabel = [accessibilityLabel copy];
		_enabled = enabled;
	}
	return self;
}

@end
