// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSpecialInsertion.h"
#import "NSMutableString-Extras.h"

NSString *const TSSpecialInsertionOutcomeKey = @"TSSpecialInsertionOutcome";
NSString *const TSSpecialInsertionTargetWindowKey = @"TSSpecialInsertionTargetWindow";

@implementation TSSpecialInsertionPiece

- (instancetype)initWithText:(NSString *)text isTemplate:(BOOL)isTemplate
{
	if ((self = [super init])) {
		_text = [text copy];
		_isTemplate = isTemplate;
	}
	return self;
}

+ (instancetype)templatePiece:(NSString *)text
{
	return [[self alloc] initWithText:text isTemplate:YES];
}

+ (instancetype)dataPiece:(NSString *)text
{
	return [[self alloc] initWithText:text isTemplate:NO];
}

- (NSString *)description
{
	return self.text;
}

@end

@implementation TSSpecialInsertionTemplate

- (instancetype)initWithPieces:(NSArray<TSSpecialInsertionPiece *> *)pieces slots:(NSDictionary<NSString *, NSString *> *)slots
{
	if ((self = [super init])) {
		_pieces = [pieces copy];
		_slots = [slots copy] ?: @{};
	}
	return self;
}

+ (instancetype)templateWithString:(NSString *)string
{
	return [[self alloc] initWithPieces:@[[TSSpecialInsertionPiece templatePiece:string]] slots:nil];
}

+ (instancetype)templateWithData:(NSString *)data
{
	return [[self alloc] initWithPieces:@[[TSSpecialInsertionPiece dataPiece:data]] slots:nil];
}

- (NSString *)joinedString
{
	NSMutableString *joined = [NSMutableString string];
	for (TSSpecialInsertionPiece *piece in self.pieces)
		[joined appendString:piece.text];
	return joined;
}

// The text as it was posted before: what the checks of the Matrix panel compare.
- (NSString *)description
{
	return self.joinedString;
}

@end

@interface TSSpecialInsertionResult ()
- (instancetype)initWithText:(NSString *)text insertionPoint:(NSUInteger)insertionPoint hasInsertionMark:(BOOL)hasInsertionMark;
@end

@implementation TSSpecialInsertionResult

- (instancetype)initWithText:(NSString *)text insertionPoint:(NSUInteger)insertionPoint hasInsertionMark:(BOOL)hasInsertionMark
{
	if ((self = [super init])) {
		_text = [text copy];
		_insertionPoint = insertionPoint;
		_hasInsertionMark = hasInsertionMark;
	}
	return self;
}

@end

@implementation TSSpecialInsertionOutcome
@end

// Whether `mark` is in `text` at `index`, code unit by code unit.
static BOOL TSMarkAt(NSString *text, NSUInteger index, NSString *mark)
{
	NSUInteger length = [mark length];
	return [text length] - index >= length
		&& [text compare:mark options:NSLiteralSearch range:NSMakeRange(index, length)] == NSOrderedSame;
}

TSSpecialInsertionResult *TSExpandSpecialInsertion(TSSpecialInsertionTemplate *insertion, NSString *selection,
												   NSString *(^clipboard)(void), NSString *(^filter)(NSString *text))
{
	// Before the insertion point and after it: the text filtered in two parts puts the point where the first #INS#
	// is in the text filtered (the filter changes characters one by one).
	NSMutableString *before = [NSMutableString string], *after = [NSMutableString string];
	NSMutableString *output = before;
	BOOL pointFound = NO;
	NSString *pasted = nil;
	NSArray<NSString *> *slotNames = [[insertion.slots allKeys] sortedArrayUsingSelector:@selector(compare:)];
	NSArray<TSSpecialInsertionPiece *> *pieces = insertion.pieces;
	NSUInteger index = 0;
	while (index < [pieces count]) {
		TSSpecialInsertionPiece *piece = pieces[index];
		if (!piece.isTemplate) {
			[output appendString:piece.text];
			index++;
			continue;
		}
		// The template pieces next to each other, read as one.
		NSMutableString *run = [NSMutableString string];
		while (index < [pieces count] && pieces[index].isTemplate)
			[run appendString:pieces[index++].text];
		NSUInteger at = 0, length = [run length], copiedFrom = 0;
		while (at < length) {
			unichar c = [run characterAtIndex:at];
			NSString *mark = nil, *replacement = nil;
			if (c == '#') {
				if (TSMarkAt(run, at, @"#SEL#")) {
					mark = @"#SEL#";
					replacement = selection;
				} else if (TSMarkAt(run, at, @"#PASTE#")) {
					mark = @"#PASTE#";
					if (pasted == nil)
						pasted = clipboard != nil ? clipboard() : @"";
					replacement = pasted;
				} else if (TSMarkAt(run, at, @"#INS#")) {
					mark = @"#INS#";
					// The first #INS# is the insertion point; a later one stays as it is.
					replacement = pointFound ? mark : nil;
				}
			} else if (c == '%') {
				for (NSString *slot in slotNames)
					if (TSMarkAt(run, at, slot)) {
						mark = slot;
						replacement = insertion.slots[slot];
						break;
					}
			}
			if (mark == nil) {
				at++;
				continue;
			}
			[output appendString:[run substringWithRange:NSMakeRange(copiedFrom, at - copiedFrom)]];
			if (replacement != nil)
				[output appendString:replacement];
			else {
				pointFound = YES;
				output = after;
			}
			at += [mark length];
			copiedFrom = at;
		}
		[output appendString:[run substringFromIndex:copiedFrom]];
	}
	NSString *filteredBefore = filter != nil ? filter(before) : before, *filteredAfter = filter != nil ? filter(after) : after;
	NSString *text = [filteredBefore stringByAppendingString:filteredAfter];
	return [[TSSpecialInsertionResult alloc] initWithText:text insertionPoint:pointFound ? [filteredBefore length] : [text length]
										   hasInsertionMark:pointFound];
}

TSSpecialInsertionTemplate *TSJoinedSpecialInsertion(NSArray<TSSpecialInsertionTemplate *> *insertions, NSString *selection,
													 NSString *(^clipboard)(void))
{
	if ([insertions count] == 1)
		return insertions[0];
	__block NSString *pasted = nil;
	NSString *(^pastedOnce)(void) = ^NSString * {
		if (pasted == nil)
			pasted = clipboard != nil ? clipboard() : @"";
		return pasted;
	};
	// Each read alone, its text put in as data: the slots of one file are never read in another's text.
	NSMutableString *text = [NSMutableString string];
	NSUInteger point = NSNotFound;
	for (TSSpecialInsertionTemplate *insertion in insertions) {
		TSSpecialInsertionResult *result = TSExpandSpecialInsertion(insertion, selection, pastedOnce, nil);
		if ([text length] > 0 && ![text hasSuffix:@"\n"] && ![text hasSuffix:@"\r"])
			[text appendString:@"\n"];
		if (point == NSNotFound && result.hasInsertionMark)
			point = [text length] + result.insertionPoint;
		[text appendString:result.text];
	}
	if (point == NSNotFound)
		return [TSSpecialInsertionTemplate templateWithData:text];
	NSArray<TSSpecialInsertionPiece *> *pieces = @[[TSSpecialInsertionPiece dataPiece:[text substringToIndex:point]],
													 [TSSpecialInsertionPiece templatePiece:@"#INS#"],
													 [TSSpecialInsertionPiece dataPiece:[text substringFromIndex:point]]];
	return [[TSSpecialInsertionTemplate alloc] initWithPieces:pieces slots:nil];
}

NSString *TSSpecialInsertionClipboardText(void)
{
	NSMutableString *clipboard = [([[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString] ?: @"") mutableCopy];
	// ConvertLFKey of globals.m: as a paste, the text gets LF line endings.
	if ([NSUserDefaults.standardUserDefaults boolForKey:@"ConvertLF"])
		[clipboard replaceLineEndingsWithLF];
	return clipboard;
}

BOOL TSInsertSpecialIntoTextView(NSTextView *textView, TSSpecialInsertionTemplate *insertion, NSString *undoKey,
								 NSString *(^filter)(NSString *text))
{
	if (textView == nil)
		return NO;
	NSRange oldRange = [textView selectedRange];
	NSString *oldString = [[textView string] substringWithRange:oldRange];
	TSSpecialInsertionResult *result = TSExpandSpecialInsertion(insertion, oldString, ^NSString * { return TSSpecialInsertionClipboardText(); }, filter);
	// One undo puts back the selection too: the text view's own undo leaves the insertion point after the text it puts
	// back, and the actions of a change are undone last to first, so the selection is registered before the text.
	NSUndoManager *undo = [textView allowsUndo] ? [textView undoManager] : nil;
	// The undo manager does not retain the target: the handler does, for as long as the action is kept.
	NSObject *selectionToken = [NSObject new];
	[undo registerUndoWithTarget:selectionToken handler:^(NSObject *target) {
		(void)selectionToken;
		[textView setSelectedRange:oldRange];
	}];
	// Apple's guideline "Subclassing NSTextView/Notifying About Changes to the Text": each change between
	// shouldChangeTextInRange:replacementString: and didChangeText.
	if (![textView shouldChangeTextInRange:oldRange replacementString:result.text]) {
		[undo removeAllActionsWithTarget:selectionToken];
		return NO;
	}
	[textView replaceCharactersInRange:oldRange withString:result.text];
	[textView didChangeText];
	if (undoKey != nil)
		[[textView undoManager] setActionName:undoKey];
	[textView setSelectedRange:NSMakeRange(oldRange.location + result.insertionPoint, 0)];
	return YES;
}
