/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2005 Richard Koch
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * $Id: TSDocumentScripting.m 159 2006-05-24 23:45:37Z fingolfin $
 *
 * Created by Anton Leuski on Sun Feb 03 2002.
 *
 */

#import "TSTeXRootDocumentApplier.h"
#import "TSAdvancedFindController.h"
#import "TSDocumentScripting.h"
#import "globals.h"


@implementation TSDocument (ScriptingSupport)

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSTextStorage *)textStorage
{
	return [[self textView] textStorage];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSTextView *)firstTextView
{
	return [self textView];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSWindow *)window
{
	return [self textWindow];
}

//- (NSUndoManager *)undoManager
//{
//   return [[self window] undoManager];
//}

- (NSLayoutManager *)layoutManager
{
	return [[[self textStorage] layoutManagers] objectAtIndex:0];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (MySelection*)selection
{
	if (!self.mSelection)
		self.mSelection = [[MySelection alloc] initWithMyDocument:self];
	return self.mSelection;
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

/// AppleScript does not change a text while a Replace All of "Find in TeX Sources with the Same Root File" replaces in it (Issue #45, spec
/// §2.5.1a): the command fails with an error.
- (BOOL)refusesScriptedChange
{
	// An Illustrator file shown as a PDF has no source.
	if ([self isIllustratorPreview]) {
		NSScriptCommand *command = [NSScriptCommand currentCommand];
		command.scriptErrorNumber = errAEEventNotPermitted;
		command.scriptErrorString = NSLocalizedString(@"An Illustrator file shown as a PDF has no text to change.", @"A script asked to change or read again the text of an Illustrator file shown as a PDF");
		return YES;
	}
	if (![TSTeXRootReplaceGuard locksTextStorage:[self textStorage]])
		return NO;
	NSScriptCommand *command = [NSScriptCommand currentCommand];
	command.scriptErrorNumber = errAEEventNotPermitted;
	command.scriptErrorString = TSAdvancedFindLocalized(@"TeXRootSearch.ScriptRefused", @"Replace All is replacing in this text now.");
	return YES;
}

- (void)setSelection:(id)ts
{
	// ts can actually be a string or an attributed string.
	if ([self refusesScriptedChange])
		return;

	NSRange		range = [[self firstTextView] selectedRange];
	NSString *oldString, *key= @"AppleEvent";
	NSUInteger newStringLen, from, to;

	// Determine the current selection
	oldString = [[textView string] substringWithRange: range];

	// Insert the new text
	if ([ts isKindOfClass:[NSAttributedString class]]) {
		[[self textStorage] replaceCharactersInRange:range withAttributedString:ts];
		newStringLen = [(NSAttributedString*)ts length];
	} else {
		[[self textStorage] replaceCharactersInRange:range withString:ts];
		newStringLen = [(NSString*)ts length];
	}

	// register undo
	[self registerUndoWithString:oldString location:range.location
						length:newStringLen key:key];

	from = range.location;
	to = from + newStringLen;
	[self fixColor:from :to];
	[self setupTags];
}


// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------
// Scripting support.

- (NSScriptObjectSpecifier *)objectSpecifier {
	NSArray *orderedDocs = [NSApp valueForKey:@"orderedDocuments"];
	NSUInteger theIndex = [orderedDocs indexOfObjectIdenticalTo:self];

	if (theIndex != NSNotFound) {
		NSScriptClassDescription *desc = (NSScriptClassDescription *)[NSScriptClassDescription classDescriptionForClass:[NSApplication class]];
	//	return [[[NSIndexSpecifier allocWithZone:[self zone]] initWithContainerClassDescription:desc containerSpecifier:nil key:@"orderedDocuments" index:theIndex] autorelease];
        return [[NSIndexSpecifier alloc] initWithContainerClassDescription:desc containerSpecifier:nil key:@"orderedDocuments" index:theIndex];
	} else {
		return nil;
	}
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------
// We already have a textStorage() method implemented above.

- (void)setTextStorage:(id)ts {
	// ts can actually be a string or an attributed string.
	if ([self refusesScriptedChange])
		return;
	if ([ts isKindOfClass:[NSAttributedString class]]) {
		[[self textStorage] replaceCharactersInRange:NSMakeRange(0, [[self textStorage] length]) withAttributedString:ts];
	} else {
		[[self textStorage] replaceCharactersInRange:NSMakeRange(0, [[self textStorage] length]) withString:ts];
	}
}


// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (id)coerceValueForTextStorage:(id)value {
	// We want to just get Strings unchanged.  We will detect this and do the right thing in setTextStorage().  We do this because, this way, we will do more reasonable things about attributes when we are receiving plain text.
	if ([value isKindOfClass:[NSString class]]) {
		return value;
	} else {
		return [[NSScriptCoercionHandler sharedCoercionHandler] coerceValue:value toClass:[NSTextStorage class]];
	}
}


// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (id)handleSearchCommand:(NSScriptCommand*)command
{
	NSDictionary*	args 			= [command evaluatedArguments];
	NSString*		text			= [args objectForKey:@"AText"];
	BOOL			caseSensitive	= [args objectForKey:@"CaseSensitive"] ?
											[[args objectForKey:@"CaseSensitive"] boolValue] : NO;
//	BOOL			wholeWord		= [args objectForKey:@"WholeWord"] ?
//											[[args objectForKey:@"WholeWord"] boolValue] : NO;
	BOOL			directionUp		= [args objectForKey:@"Direction"] ?
											[[args objectForKey:@"Direction"] boolValue] : NO;
	NSUInteger		startFrom		= [args objectForKey:@"StartOffset"] ?
											[[args objectForKey:@"StartOffset"] unsignedIntegerValue] :
											[[self firstTextView] selectedRange].location;
	NSString*		myText			= [[self firstTextView] string];

	NSRange			result, searchRange;
	NSUInteger		mask = NSLiteralSearch;

	if (!caseSensitive)
		mask |= NSCaseInsensitiveSearch;
	// A script may give an offset past the end, and a search needs a string.
	if (text == nil || myText == nil)
		return [NSNumber numberWithUnsignedInteger:0];
	startFrom = MIN(startFrom, [myText length]);

	if (directionUp) {
		mask |= NSBackwardsSearch;
		searchRange.location	= 0;
		searchRange.length 		= startFrom;
	} else {
		searchRange.location	= startFrom;
		searchRange.length 		= [myText length] - startFrom;
	}
    

	result	= [myText rangeOfString:text options:mask range:searchRange];
	if (result.location == NSNotFound) {
		return [NSNumber numberWithUnsignedInteger:0];
 	} else {
		return [NSNumber numberWithUnsignedInteger:(result.location + 1)];
 	}
}

- (id)handleLatexCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:LatexEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:LatexEngine withError:YES runContinuously:YES];

	return nil;
}

- (id)handleLatexInteractiveCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:LatexEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:LatexEngine withError:YES runContinuously:NO];

	return nil;
}

- (id)handleTexCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:TexEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:TexEngine withError:YES runContinuously:YES];

	return nil;
}

- (id)handleTexInteractiveCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:TexEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:TexEngine withError:YES runContinuously:NO];

	return nil;
}

- (id)handleBibtexCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:BibtexEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:BibtexEngine withError:YES runContinuously:YES];

	return nil;
}

- (id)handleBibtexInteractiveCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:BibtexEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:BibtexEngine withError:YES runContinuously:NO];

	return nil;
}

/*
- (id)handleContextCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:ContextEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:ContextEngine withError:YES runContinuously:YES];

	return nil;
}

- (id)handleContextInteractiveCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:ContextEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:ContextEngine withError:YES runContinuously:NO];

	return nil;
}
*/

- (id)handleMetapostCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:MetapostEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:MetapostEngine withError:YES runContinuously:YES];

	return nil;
}

- (id)handleMetapostInteractiveCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:MetapostEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:MetapostEngine withError:YES runContinuously:NO];

	return nil;
}

- (id)handleMakeindexCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:IndexEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:IndexEngine withError:YES runContinuously:YES];

	return nil;
}

- (id)handleMakeindexInteractiveCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:IndexEngine])
		return nil;
	taskDone = NO;
	[self doJobForScript:IndexEngine withError:YES runContinuously:NO];

	return nil;
}

- (id)handleTypesetCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:whichEngine])
		return nil;
	taskDone = NO;
	[self doTypesetForScriptContinuously:YES];

	return nil;
}

- (id)handleTypesetInteractiveCommand:(NSScriptCommand*)command
{
	if (! [self annotationScriptCommand:command mayTypesetWithEngine:whichEngine])
		return nil;
	taskDone = NO;
	[self doTypesetForScriptContinuously:NO];

	return nil;
}

- (id)handleRefreshPDFCommand:(NSScriptCommand*)command
{
	[self refreshPDFForScriptCommand: command front: YES];

	return nil;
}

- (id)handleRefreshPDFBackgroundCommand:(NSScriptCommand*)command
{
	[self refreshPDFForScriptCommand: command front: NO];

	return nil;
}

- (id)handleRefreshTEXTCommand:(NSScriptCommand*)command
{
	if ([self isIllustratorPreview]) {
		command.scriptErrorNumber = errAEEventNotPermitted;
		command.scriptErrorString = NSLocalizedString(@"An Illustrator file shown as a PDF has no text to change.", @"A script asked to change or read again the text of an Illustrator file shown as a PDF");
		return nil;
	}
	[self refreshTEXT];

	return nil;
}

- (id)handleTaskDoneCommand:(NSScriptCommand*)command
{
	return [self answerTaskDoneCommand:command];
}

- (id)handleGotoLineCommand:(NSScriptCommand*)command
{
	NSInteger line;

	NSDictionary* args = [command evaluatedArguments];
	line = [[args objectForKey:@"LineNumber"] unsignedIntegerValue];
	[self toLine:line];

	return nil;
}

- (id)handleSyncToPreviewCommand:(NSScriptCommand*)command
{
    
    // NSLog(@"got here");
    
    // NSLog(@"The line is $d", line);
    // NSLog(@"The index is $d", characterIndex);
    // NSLog(filePath);
 //   [self doPreviewSyncTeXExternalWithFilename: filePath andLine: line andCharacterIndex: characterIndex];
    
    return nil;
}

- (id)handleSyncLineCommand:(NSScriptCommand*)command
{
    NSDictionary* args = [command evaluatedArguments];
    self.syncLine = [[args objectForKey:@"Line"] unsignedIntegerValue];
 //   NSLog(@"The value is %d", self.syncLine);
    return nil;
}

- (id)handleSyncIndexCommand:(NSScriptCommand*)command
{
    NSDictionary* args = [command evaluatedArguments];
    self.syncIndex = [[args objectForKey:@"Index"] unsignedIntegerValue];
//   NSLog(@"The value is %d", self.syncIndex);
    return nil;
}

- (id)handleSyncRootNameCommand:(NSScriptCommand*)command
{
    NSString    *rootFile;
    
  //  NSLog(@"SyncRootName");
    
    rootFile = [[self fileURL] path];
    if ((_externalEditor) && (self.syncEditorMethod != 0))
        [self doPreviewSyncTeXExternalWithFilename: rootFile andLine: self.syncLine andCharacterIndex: self.syncIndex];
    
    return nil;
}

- (id)handleSyncNameCommand:(NSScriptCommand*)command
{
     NSDictionary* args = [command evaluatedArguments];
    NSString *myString = [args objectForKey:@"Name"];
    self.syncName = myString;
 //   NSLog(myString);
 //   NSLog(@"got here");
 //   NSLog(@"At end, line is %d", self.syncLine);
 //   NSLog(@"At end, index is %d", self.syncIndex);
 //   NSLog(self.syncName);
    
 //   if ((_externalEditor) && (self.syncEditorMethod != 0))
        [self doPreviewSyncTeXExternalWithFilename: self.syncName andLine: self.syncLine andCharacterIndex: self.syncIndex];
    
    return nil;
}


- (id)handleSyncPreviewCommand:(NSScriptCommand*)command
{
//    NSLog(@"got here");
//    NSLog(@"At end, line is %d", self.syncLine);
 //   NSLog(@"At end, index is %d", self.syncIndex);
//    NSLog(self.syncName);
    
    // [self doPreviewSyncTeXExternalWithFilename: self.syncName andLine: self.syncLine andCharacterIndex: self.syncIndex];
    
    return nil;
}

- (id)handleSyncRegularCommand:(NSScriptCommand*)command
{
    self.useConTeXtSyncParser = NO;
 //   NSLog(@"sync regular");
    return nil;
}

- (id)handleSyncConTeXtCommand:(NSScriptCommand*)command
{
    self.useConTeXtSyncParser = YES;
 //   NSLog(@"sync context");
    return nil;
}

- (id)handleSyncWithNoEditorCommand:(NSScriptCommand*)command
{
    self.syncEditorMethod = 0;
 //   NSLog(@"sync no editor");
    return nil;
}

- (id)handleSyncWithTextMateCommand:(NSScriptCommand*)command
{
    self.syncEditorMethod = 2;
 //   NSLog(@"sync textmate");
    return nil;
}

- (id)handleSyncWithOtherEditorCommand:(NSScriptCommand*)command
{
    self.syncEditorMethod = 1;
//    NSLog(@"sync other editor");
    return nil;
}

- (id)handleAlternateBinPathCommand:(NSScriptCommand*)command
{
    self.useAlternatePath = YES;
 //   NSLog(@"alternate bin path");
    return nil;
}

- (id)handleStandardBinPathCommand:(NSScriptCommand*)command
{
    self.useAlternatePath = NO;
//    NSLog(@"standard bin path");
    return nil;
}

- (id)handleSyncWithOvalsCommand:(NSScriptCommand*)command
{
    self.syncWithOvals = 1;
//    NSLog(@"syncWithOvals");
//    NSLog(@"%d", self.syncWithOvals);
    return nil;
}

- (id)handleSyncWithoutOvalsCommand:(NSScriptCommand*)command
{
    self.syncWithOvals = 0;
 //   NSLog(@"syncWithoutOvals");
 //   NSLog(@"%d", self.syncWithOvals);
    return nil;
}



@end

@implementation MySelection

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (id)initWithMyDocument:(TSDocument*)doc
{
	self.mDocument = doc;
	return self;
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSUInteger)offset
{
	NSUInteger	x = [[self.mDocument firstTextView] selectedRange].location;
    
	return x;
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSUInteger)length
{
	NSUInteger x = [[self.mDocument firstTextView] selectedRange].length;
   
	return x;
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (void)setOffset:(NSUInteger)off
{
	NSRange		range 		= [[self.mDocument firstTextView] selectedRange];
	NSUInteger	textLength	= [[[self.mDocument firstTextView] string] length];

	if (off > textLength)
		off = textLength;
	range.location = off;
	if ((range.location + range.length) > textLength)
		range.length = textLength - range.location;

		[[self.mDocument firstTextView] setSelectedRange:range];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (void)setLength:(NSUInteger)len
{
	NSRange		range 		= [[self.mDocument firstTextView] selectedRange];
	NSUInteger	textLength	= [[[self.mDocument firstTextView] string] length];

	range.length = len;
	if ((range.location + range.length) > textLength)
		range.length = textLength - range.location;

		[[self.mDocument firstTextView] setSelectedRange:range];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSString*)content
{
	NSRange		range 		= [[self.mDocument firstTextView] selectedRange];
	if (range.length == 0)
		return [NSString string];
	return [[[self.mDocument firstTextView] string] substringWithRange:range];
}


// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (void)setContent:(NSString*)ts
{
	[self.mDocument setSelection:ts];
}

/*
- (NSTextStorage*)textStorage
{
	NSRange		range 		= [[mDocument firstTextView] selectedRange];
	return [[[NSTextStorage alloc] initWithAttributedString:[[mDocument textStorage]
				attributedSubstringFromRange:range]] autorelease];
}

// We already have a textStorage() method implemented above.
- (void)setTextStorage:(id)ts
{
	[mDocument setSelection:ts];
}
*/
@end



@implementation NSApplication (ScriptingSupport)

// Scripting support.

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSArray *)orderedDocuments {
	NSArray *orderedWindows = [NSApp valueForKey:@"orderedWindows"];
	NSUInteger i, c = [orderedWindows count];
	NSMutableArray *orderedDocs = [NSMutableArray array];
	id curDelegate;

	for (i=0; i<c; i++) {
		curDelegate = [[orderedWindows objectAtIndex:i] delegate];

		if ((curDelegate != nil) && [curDelegate isKindOfClass:[TSDocument class]]) {
			[orderedDocs addObject:curDelegate];
		}
	}
	return orderedDocs;
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (BOOL)application:(NSApplication *)sender delegateHandlesKey:(NSString *)key {
	return [key isEqualToString:@"orderedDocuments"];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (void)insertInOrderedDocuments:(TSDocument *)doc atIndex:(NSInteger)idx {
//??    [doc retain];	// Keep it around...
        [[doc firstTextView] setSelectedRange:NSMakeRange(0, 0)];
//	[doc setDocumentName:nil];
//	[doc setDocumentEdited:NO];
//	[doc setPotentialSaveDirectory:[TSDocument openSavePanelDirectory]];
        [[doc window] makeKeyAndOrderFront:nil];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (id)handleOpenForExternalEditorCommand:(NSScriptCommand*)command
{
	NSDocumentController	*myController;
	BOOL			useExternalEditor;
	id                          result;

	NSDictionary *args = [command evaluatedArguments];
	NSString *myName = [args objectForKey:@"FileName"];
	if (!myName || [myName isEqualToString:@""])
		return [NSNumber numberWithBool:NO];

	useExternalEditor = [SUD boolForKey:UseExternalEditorKey];
	myController = [NSDocumentController sharedDocumentController];
  //  forPreview = YES;
	[(TSAppDelegate *)[self delegate] setForPreview:YES];

	result = [myController openDocumentWithContentsOfURL: [NSURL fileURLWithPath: myName] display: YES error:NULL];

	[(TSAppDelegate *)[self delegate] setForPreview:useExternalEditor];

	if (result == nil)
		return [NSNumber numberWithBool:NO];
	else
		return [NSNumber numberWithBool:YES];
}


@end


