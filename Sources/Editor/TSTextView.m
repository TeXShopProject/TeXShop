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
 * $Id: TSTextView.m 261 2007-08-09 20:10:11Z richard_koch $
 *
 */

#import "TSTextView.h"
#import "TSDroppedFileInsertions.h"
#import "TSSpecialInsertion.h"
#import "TSCompletionKeys.h"
#import "TSTeXRootDocumentApplier.h"
#import "TSLaTeXPanelController.h"

// added by mitsu --(A) g_texChar filtering
#import "TSEncodingSupport.h"
#import "NSMutableString-Extras.h"
#import "globals.h"
#import "TSDocument.h" // mitsu 1.29 (T2-4)
#import "TSStyledCopy.h"
#import "TSAdvancedFindTextView.h"
#import "MyPDFKitView.h"
#import "TSPreviewSplitDivider.h"
#import "TSWindowManager.h" // mitsu 1.29 (T2)
#import "TSEncodingSupport.h"
#import "TSPreferences.h"
#import "TSMacroMenuController.h" // zenitani 1.33
#import <OgreKit/OgreKit.h>
// Adam Maxwell addition
#import <unistd.h>
#import "TSLayoutManager.h" // added by Terada
#import "GlobalData.h"
#import "TSColorSupport.h"
#import "TSSpellExclusions.h"
#import "TSSpellSupport.h"
#import "NSString-CharacterConversion.h"
#import "NSString-Extras.h"
#import "TSSourceFormatRanges.h"
#import "TSFindInterface.h"
#import "TSAdvancedFindPanelController.h"
#import "TSAdvancedFindTextView.h"
#import <objc/runtime.h>

@protocol BDSKCompletionProtocol <NSObject>
- (NSArray *)completionsForString:(NSString *)searchString;
- (NSArray *)orderedDocumentURLs;
@end

static NSString *SERVER_NAME = @"BDSKCompletionServer";
#define BIBDESK_IDENTIFIER "edu.ucsd.cs.mmccrack.bibdesk"
static const CFAbsoluteTime MAX_WAIT_TIME = 10.0;
// end Adam Maxwell addition

// end addition

// The Advanced Find panel acts on the source that had the focus last.
@interface TSTextView () <TSAdvancedFindTarget, TSSplitDividerColors, TSTeXAwareTextView>
@end

@implementation TSTextView

// The background of the theme, not a flash of the background that may be showing (#93).
- (NSArray<NSColor *> *)splitDividerBackgroundColors
{
    NSColor *color = self.document.sourceThemeBackgroundColor ?: self.backgroundColor;
    return color ? @[color] : @[];
}
// added by Terada (- (void)awakeFromNib)
- (void)awakeFromNib
{

    /*
    if ([self respondsToSelector:@selector(setMathExpressionCompletionType:)])
    {   if ([SUD integerForKey:MathExpressionCompletionKey] == 0)
        if (@available(macOS 15.0, *)) {
            [self setMathExpressionCompletionType: NSTextInputTraitTypeNo];
        }
    }
    */
    
    if (atLeastSequoia)
    {
        if (([self respondsToSelector:@selector(setMathExpressionCompletionType:)]) &&
                    ([SUD integerForKey:MathExpressionCompletionKey] == 0))
                    
                {
                    if (@available(macOS 15.0, *))
                        [self setMathExpressionCompletionType: NSTextInputTraitTypeNo];
                }
        
        else if (([self respondsToSelector:@selector(setMathExpressionCompletionType:)]) &&
                 ([SUD integerForKey:MathExpressionCompletionKey] == 1))
                 
             {
                 if (@available(macOS 15.0, *))
                     [self setMathExpressionCompletionType: NSTextInputTraitTypeYes];
             }
     
       else if (([self respondsToSelector:@selector(setMathExpressionCompletionType:)]) &&
              ([SUD integerForKey:MathExpressionCompletionKey] == 2))
              
          {
              if (@available(macOS 15.0, *))
                  [self setMathExpressionCompletionType: NSTextInputTraitTypeDefault];
          }
  
 
    }

    
    [super awakeFromNib];
    // Before anything observes the clip view: Replace All holds it still (#72).
    TSAdvancedFindHoldScrollsOf(self);
    
	TSLayoutManager *layoutManager = [[TSLayoutManager alloc] init];
	// Lay out only the text that is displayed or asked for, so that long documents
	// open and scroll without laying out everything before the visible part.
	// The ContiguousTextLayout default restores full layout.
	layoutManager.allowsNonContiguousLayout = ![SUD boolForKey:@"ContiguousTextLayout"];
	[[self textContainer] replaceLayoutManager:layoutManager];
	
	[self setSmartInsertDeleteEnabled:[SUD boolForKey:SmartInsertDeleteKey]];
	
	//10.5
	if ([super respondsToSelector:@selector(setAutomaticQuoteSubstitutionEnabled:)])
		[self setAutomaticQuoteSubstitutionEnabled: [SUD boolForKey:AutomaticQuoteSubstitutionKey]];
	
	//10.5
	if ([super respondsToSelector:@selector(setAutomaticLinkDetectionEnabled:)])
		[self setAutomaticLinkDetectionEnabled: [SUD boolForKey:AutomaticLinkDetectionKey]];
	
	//10.6
	if ([super respondsToSelector:@selector(setAutomaticDataDetectionEnabled:)])
		[self setAutomaticDataDetectionEnabled: [SUD boolForKey:AutomaticDataDetectionKey]];

	//10.6
	if ([super respondsToSelector:@selector(setAutomaticTextReplacementEnabled:)])
		[self setAutomaticTextReplacementEnabled: [SUD boolForKey:AutomaticTextReplacementKey]];
	
	//10.6
	if ([super respondsToSelector:@selector(setAutomaticDashSubstitutionEnabled:)])
		[self setAutomaticDashSubstitutionEnabled: [SUD boolForKey:AutomaticDashSubstitutionKey]];
	
}

- (void)moveForwardTo: (NSString *)c;
{
//    NSLog(@"moveForwardTo");
//    NSLog(c);
//    NSLog(@"that's it");
    
    NSRange cursorRange, searchRange, resultRange, finalRange;
    NSString *text, *searchText;
    
    text = [self string];
    cursorRange = [self selectedRange];
    searchRange.location = cursorRange.location + cursorRange.length;
    searchRange.length = text.length - searchRange.location;
    searchText = [text substringWithRange: searchRange];
    resultRange = [searchText rangeOfString: c ];
    if (resultRange.location == NSNotFound)
        return;
    finalRange.location = cursorRange.location + resultRange.location + [c length];
    finalRange.length = 0;
    [self setSelectedRange: finalRange];
}

- (void)moveBackwardTo: (NSString *)c;
{
    NSRange cursorRange, searchRange, resultRange, finalRange;
    NSString *text, *searchText;
    
    text = [self string];
    cursorRange = [self selectedRange];
    searchRange.length = cursorRange.location;
    searchRange.location = 0;
    searchText = [text substringWithRange: searchRange];
    resultRange = [searchText rangeOfString: c options: NSBackwardsSearch];
    if (resultRange.location == NSNotFound)
        return;
    finalRange.location = resultRange.location;
    finalRange.length = 0;
    [self setSelectedRange: finalRange];
}

- (void)moveForwardTo$: (id)sender;
{
    [self moveForwardTo: @"$"];
}

- (void)moveBackwardTo$: (id)sender;
{
    [self moveBackwardTo: @"$"];
}

- (void)moveForwardTo$$: (id)sender;
{
    [self moveForwardTo: @"$$"];
}

- (void)moveBackwardTo$$: (id)sender;
{
    [self moveBackwardTo: @"$$"];
}


- (void)paste: (id)sender;
{
    [self pasteAsPlainText: sender];
}


// ---- TeX-aware spell checking -------------------------------------------------
// What is ignored is not built in: it comes from SpellingExclusions.txt
// (see TSSpellExclusions). The standard Spelling and Grammar panel is used for
// the review; only the search for the next misspelled word is TeX-aware.

// The panel's Find Next and Edit > Spelling and Grammar > Check Document Now
// (Command-;) end up here. Holding Option gives the original system behaviour.
// TeXShop's isTeX category also includes scripts and plain text. Only apply
// TeX exclusion rules to TeX source formats and new, unsaved TeX documents.
- (BOOL)usesTeXAwareSpellChecking
{
    if (![SUD boolForKey:@"TeXAwareSpellChecking"] || !self.document ||
        self.document.documentType != isTeX || g_texChar != '\\') return NO;
    NSString *extension = self.document.fileURL.pathExtension.lowercaseString;
    if (!self.document.fileURL) return YES;
    return [@[@"tex", @"ltx", @"latex", @"dtx", @"ins", @"sty", @"cls", @"clo", @"bbx", @"cbx", @"lbx"] containsObject:extension];
}

// The panel's Change button replaces the current selection. If the user has
// selected other text since the misspelling was shown, in this pane or another
// one, do nothing, as Change All does. The button then asks for the next
// misspelling (-checkSpelling: below), which is skipped too.
- (void)changeSpelling:(id)sender
{
    if ([TSSpellSupport refuseStaleChangeInTextView:self]) return;
    [super changeSpelling:sender];
}

- (void)checkSpelling:(id)sender
{
    if ([TSSpellSupport skipsSearchAfterRefusedChange]) return;
    if (![self usesTeXAwareSpellChecking] || ([NSEvent modifierFlags] & NSEventModifierFlagOption)) {
        [TSSpellSupport endReview];
        [super checkSpelling:sender];
        return;
    }
    [TSSpellSupport findNextMisspellingInTextView:self mask:[self freshSpellMask]];
}

// Edit > Spelling and Grammar > Show Spelling and Grammar (Command-:) opens the
// panel, and the system then runs its own search, without going through
// -checkSpelling:. Open the panel without that search and run the TeX-aware one.
// Holding Option gives the original behaviour.
- (void)showGuessPanel:(id)sender
{
    if (![self usesTeXAwareSpellChecking] || ([NSEvent modifierFlags] & NSEventModifierFlagOption)) {
        [TSSpellSupport endReview];
        [super showGuessPanel:sender];
        return;
    }
    [TSSpellSupport showSpellingPanelForTextView:self mask:[self freshSpellMask] hidePanel:^{
        [super showGuessPanel:sender];
    }];
}

// The masked form of the text. It keeps markup out of the review above and out
// of the continuous ("check while typing") spell checking. It is shared by the
// panes showing the same text, and made again after the text or the rules file
// has changed (see TSSpellMaskCache).
- (TSSpellMask *)spellMask
{
    return [self spellMaskForCheckingRange:NSMakeRange(NSNotFound, 0)];
}

// The mask for the check while typing, which is about to mark `range`. nil
// while a long text that has just been edited is being masked again.
- (TSSpellMask *)spellMaskForCheckingRange:(NSRange)range
{
    TSSpellMask *mask = [[TSSpellMaskCache cacheForTextStorage:self.textStorage] maskForCheckingRange:range];
    [self noteSpellMask:mask];
    return mask;
}

// The review is run on a mask made afresh from the text as it is now: making it
// takes a few tens of milliseconds even for a long document, and it cannot then be
// out of date, however the text was changed since the cached one was made.
- (TSSpellMask *)freshSpellMask
{
    TSSpellMask *mask = [[TSSpellMaskCache cacheForTextStorage:self.textStorage] freshMask];
    [self noteSpellMask:mask];
    return mask;
}

// A mask made with rules read anew is the time to report mistakes in the rules.
- (void)noteSpellMask:(TSSpellMask *)mask
{
    if (!mask || mask == _spellMask) return;
    _spellMask = mask;
    [self showSpellingRulesProblems:[TSSpellExclusions sharedExclusions].problems];
}

// Tell the user once about mistakes in the rules file.
- (void)showSpellingRulesProblems:(NSString *)problems
{
    static NSString *lastShown;
    if (problems == nil || [problems isEqualToString:lastShown]) return;
    NSString *shown = [problems copy];
    __weak TSTextView *weakView = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Recorded only once the sheet is up, so that a window that is busy with
        // another sheet (or not on screen) gets the warning the next time.
        NSWindow *window = weakView.window;
        if (!window || window.attachedSheet || [shown isEqualToString:lastShown]) return;
        lastShown = shown;
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = NSLocalizedString(@"Problems in the spelling exclusions file", @"");
        alert.informativeText = [NSString stringWithFormat:@"%@\n\n%@", [TSSpellExclusions userRulesPath], shown];
        [alert addButtonWithTitle:NSLocalizedString(@"OK", @"")];
        [alert beginSheetModalForWindow:window completionHandler:nil];
    });
}

- (void)invalidateSpellMask
{
    [[TSSpellMaskCache cacheForTextStorage:self.textStorage] invalidate];
}


- (void)pasteAsComment: (id)sender;
{
    NSRange     insertRange, newRange, pasteRange;
    NSString    *text;
    NSUInteger  start, end, irrelevant;
    
    NSRange oldRange = [self selectedRange];
    text = [self string];
    [text getLineStart: &start end: &end contentsEnd: &irrelevant forRange: oldRange];
    insertRange.location = start;
    insertRange.length = 0;
    [self setSelectedRange: insertRange];
    [self insertNewline: self];
     [self setSelectedRange: insertRange];
   [super paste:sender];
    newRange = [self selectedRange];
    pasteRange.location = start;
    pasteRange.length = newRange.location - start;
    [self setSelectedRange: pasteRange];
   [self.document doCommentOrIndentForTag: 1];  // replace 1 by better code
    
    
}

- (void)updateInsertionPointStateAndRestartTimer:(BOOL)restartFlag
{
  [super updateInsertionPointStateAndRestartTimer: restartFlag];
[self.document performSelector: @selector(cursorMoved:) withObject:[self.document textView] afterDelay:0];
  //  [self.document cursorMoved:[self.document textView]];
}






- (void)toggleSmartInsertDelete:(id)sender
{
	BOOL value;
	
	value = [SUD boolForKey:SmartInsertDeleteKey];
	[SUD setBool: (!value) forKey:SmartInsertDeleteKey];
	[super toggleSmartInsertDelete:sender];
}

- (void)toggleAutomaticQuoteSubstitution:(id)sender // at least 10.5
{
	BOOL value;
	
	if ([super respondsToSelector:@selector(isAutomaticQuoteSubstitutionEnabled)]) {
		value = [SUD boolForKey:AutomaticQuoteSubstitutionKey];
		[SUD setBool: (!value) forKey:AutomaticQuoteSubstitutionKey];
		[super toggleAutomaticQuoteSubstitution:sender];
		}
}

- (void)toggleAutomaticLinkDetection:(id)sender // at least 10.5
{
	BOOL value;
	
	if ([super respondsToSelector:@selector(isAutomaticLinkDetectionEnabled)]) {
		value = [SUD boolForKey:AutomaticLinkDetectionKey];
		[SUD setBool: (!value) forKey:AutomaticLinkDetectionKey];
		[super toggleAutomaticLinkDetection:sender];
		}
}

- (void)toggleAutomaticDataDetection:(id)sender // at least 10.6
{
	BOOL value;
	
	if ([super respondsToSelector:@selector(isAutomaticDataDetectionEnabled)]) {
		value = [SUD boolForKey:AutomaticDataDetectionKey];
		[SUD setBool: (!value) forKey:AutomaticDataDetectionKey];
		[super toggleAutomaticDataDetection:sender];
		}
}

- (void)toggleAutomaticDashSubstitution:(id)sender // at least 10.6
{
	BOOL value;
	
	if ([super respondsToSelector:@selector(isAutomaticDashSubstitutionEnabled)]) {
		value = [SUD boolForKey:AutomaticDashSubstitutionKey];
		[SUD setBool: (!value) forKey:AutomaticDashSubstitutionKey];
		[super toggleAutomaticDashSubstitution:sender];
		}
}

- (void)toggleAutomaticTextReplacement:(id)sender // at least 10.6
{
	BOOL value;
	
	if ([super respondsToSelector:@selector(isAutomaticTextReplacementEnabled)]) {
		value = [SUD boolForKey:AutomaticTextReplacementKey];
		[SUD setBool: (!value) forKey:AutomaticTextReplacementKey];
		[super toggleAutomaticTextReplacement:sender];
		}
}
 
#pragma mark =====pdfSync=====


- (void)doSyncForMenu:(id)sender
{
    [self doSyncFinal:menuPoint];
}

- (void)doSync:(NSEvent *)theEvent
{
    // Use the click's position even if the pointer has moved before dispatch.
    NSWindow *window = theEvent.window;
    if (!window)
        return;
    [self doSyncFinal:[window convertPointToScreen:theEvent.locationInWindow]];
}

- (void)doSyncFinal:(NSPoint)screenPosition
{
	NSInteger             line;
	NSString        *text;
	BOOL            found;
	NSUInteger        start, end, irrelevant, stringlength, theIndex;
	NSRange         myRange;
	NSString        *theSource;

    if (!self.window)
        return;
    NSPoint viewPosition = [self convertPoint:[self.window convertPointFromScreen:screenPosition] fromView:nil];
    theIndex = [self characterIndexForInsertionAtPoint:viewPosition];
    text = self.string;
    stringlength = text.length;
    if (!stringlength || theIndex == NSNotFound || theIndex > stringlength)
        return;
    [self.document setCharacterIndex:theIndex];
	myRange.location = 0;
	myRange.length = 1;
	line = 0;
	found = NO;
	while ((! found) && (myRange.location < stringlength)) {
		[text getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
		if (end > theIndex || (theIndex == stringlength && end == stringlength))
			found = YES;
		myRange.location = end;
		line++;
	}
	if (!found)
		return;
	[self.document setPdfSyncLine:line];

	// see if there is a root file; if so, call the root file's doPreviewSync
	// code with the filename of this file and this line number
	// see if there is a %SourceDoc file; if so, call the root file's doPreviewSync
	// code with the filename of this file and this line number
	// otherwise call this document's doPreviewSync with nil for filename and
	// this line number

	 theSource = text;
	 if (theSource == nil)
		return;
	 if ([self.document checkMasterFile:theSource forTask:RootForPdfSync])
			return;
	 if ([self.document checkRootFile_forTask:RootForPdfSync])
			return;

	 [self.document doPreviewSyncWithFilename:nil andLine:line andCharacterIndex: theIndex andTextView:self];
}

- (void)mouseDown:(NSEvent *)theEvent
{
  //  [[NSColorPanel sharedColorPanel] close];
    
	if ([theEvent modifierFlags] & NSEventModifierFlagOption)
		_alternateDown = YES;
	else
		_alternateDown = NO;
    
	
	// Reset the special 'yellow' selection (which is used by PDF sync).
	if ([self.document textSelectionYellow])
		[self.document endReverseSyncSelection];

	// koch; Dec 13, 2003

	// Trigger PDF sync when a click occurs while cmd is pressed (and alt is not pressed).
	if (!([theEvent modifierFlags] & NSEventModifierFlagOption) && ([theEvent modifierFlags] & NSEventModifierFlagCommand)) {
		[self doSync: theEvent];
		return;
	}

	[super mouseDown:theEvent];
}

- (void)rightMouseDown:(NSEvent *)theEvent
{
	// A secondary click is a click too: the reverse sync mark ends before the context menu opens.
	if ([self.document textSelectionYellow])
		[self.document endReverseSyncSelection];
	[super rightMouseDown:theEvent];
}

- (void)mouseUp:(NSEvent *)theEvent
{
	_alternateDown = NO;
 	[super mouseUp:theEvent];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent
{
	// return YES;
	return [SUD boolForKey:AcceptFirstMouseKey];
}

#pragma mark =====others=====

// drag & drop support --- added by zenitani, Feb 13, 2003
- (NSUInteger) dragOperationForDraggingInfo : (id <NSDraggingInfo>) sender
{
	NSPasteboard *pb = [sender draggingPasteboard];
	NSString *type = [pb availableTypeFromArray:
		[NSArray arrayWithObjects: NSPasteboardTypeString, NSFilenamesPboardType, nil] ];
	if( type && [self.document fileIsTex] ) {
		if( [type isEqualToString:NSPasteboardTypeString] ||
			[type isEqualToString:NSFilenamesPboardType] ){
			NSPoint location = [self convertPoint:[sender draggingLocation] fromView:nil];
			NSLayoutManager *layoutManager = [self layoutManager];
			NSTextContainer *textContainer = [self textContainer];
			CGFloat tmp;
			NSInteger glyphIndex = [layoutManager glyphIndexForPoint:location
				inTextContainer:textContainer fractionOfDistanceThroughGlyph:&tmp];
			NSInteger characterIndex = [layoutManager characterIndexForGlyphAtIndex:glyphIndex];
			NSRange selRange = [self selectedRange];
			// moves cursor's position if necessary
			if(( selRange.location != characterIndex ) || ( selRange.length != 0 )){
				[self setSelectedRange: NSMakeRange( characterIndex, 0 ) ];
			}
			return NSDragOperationGeneric;
		}
	}
	return NSDragOperationNone;
}

- (NSDragOperation) draggingEntered : (id <NSDraggingInfo>) sender
{
	return [self dragOperationForDraggingInfo:sender];
}
- (NSDragOperation) draggingUpdated : (id <NSDraggingInfo>) sender
{
	return [self dragOperationForDraggingInfo:sender];
}

- (void) draggingExited : (id <NSDraggingInfo>) sender
{
	return;
}

- (BOOL) prepareForDragOperation : (id <NSDraggingInfo>) sender
{
	return YES;
}
- (BOOL) performDragOperation : (id <NSDraggingInfo>) sender
{
   // return YES;    this fix, by Koch on May 1, 2005, seems required in Tiger when dragging text from one spot to another
   return [super performDragOperation: sender];
}


// zenitani 1.33 begin
- (void) concludeDragOperation : (id <NSDraggingInfo>) sender {
    [[self window] makeFirstResponder:self]; // added by Terada (required in the case of split window)
	NSPasteboard *pb = [ sender draggingPasteboard ];
	NSString *type = [ pb availableTypeFromArray:
		[NSArray arrayWithObjects: NSPasteboardTypeString, NSFilenamesPboardType, nil]];

	if ([type isEqualToString:NSFilenamesPboardType]) {
		NSArray *ar = [pb propertyListForType:NSFilenamesPboardType];
		NSUInteger cnt = [ar count];
		if (cnt == 0)
			return;
		NSString *thisFile = [[self.document fileURL] path];
		NSDragOperation sourceDragMask = [sender draggingSourceOperationMask];
		// Each file dropped, in the order given, as it would be alone; all of them put in as one change.
		NSMutableArray<TSSpecialInsertionTemplate *> *insertions = [NSMutableArray array];
		for (NSString *tempPath in ar) {
			NSString *filePath = [self resolveAlias:tempPath];
			NSString *fileExt  = [[[filePath lastPathComponent] pathExtension] lowercaseString];
			NSString *relPath  = [[TSPreferences sharedInstance] relativePath: filePath fromFile: thisFile ];

			// zenitani 1.33(2) begin
			// If the dropped file is a PDF, pass it on to readSourceFromEquationEditorPDF.
			if ([fileExt isEqualToString: @"pdf"] &&
				((sourceDragMask & NSDragOperationLink) || (sourceDragMask & NSDragOperationGeneric)) ){
				NSString *insertString = [self readSourceFromEquationEditorPDF: filePath];
				if (insertString != nil) {
					// The source in the PDF is data: put in as it is, the insertion point after it.
					[insertions addObject:[TSSpecialInsertionTemplate templateWithData:insertString]];
					continue;
				}
			}
			// zenitani 1.33(2) end

			[insertions addObject:[self insertionOfDroppedFile:filePath relativePath:relPath]];
		}
		NSString *selection = [[self string] substringWithRange:[self selectedRange]];
		[self.document insertSpecialTemplate:TSJoinedSpecialInsertion(insertions, selection, ^NSString * { return TSSpecialInsertionClipboardText(); })
									 undoKey: NSLocalizedString(@"Drag && Drop", @"Drag && Drop")];
	} else {
		[super concludeDragOperation:sender];
	}
}

/* Koch: this method comes from ADC Reference Library/Cocoa/LowLevelFileManagement */
- (NSString *)resolveAlias: (NSString *)path
{
	NSString *resolvedPath = nil;
	CFURLRef url;

	url = CFURLCreateWithFileSystemPath(NULL /*allocator*/, (CFStringRef)path,
						 kCFURLPOSIXPathStyle, NO /*isDirectory*/);
	if(url != NULL) {
		FSRef fsRef;
		if(CFURLGetFSRef(url, &fsRef)) {
			Boolean targetIsFolder, wasAliased;
			if (FSResolveAliasFile (&fsRef, true /*resolveAliasChains*/,
				&targetIsFolder, &wasAliased) == noErr && wasAliased) {
					CFURLRef resolvedUrl = CFURLCreateFromFSRef(NULL, &fsRef);
					if(resolvedUrl != NULL) {
						resolvedPath = (NSString*)CFBridgingRelease(CFURLCopyFileSystemPath(resolvedUrl, kCFURLPOSIXPathStyle));
						CFRelease(resolvedUrl);
						}
					}
				}
			CFRelease(url);
			}
	if(resolvedPath==nil)
		resolvedPath = [[NSString alloc] initWithString:path];
	return resolvedPath;
}

// What a file dropped inserts: the row of Settings > Editor > Dropping Files that names its extension, else the row
// of other files (TSDroppedFileInsertions.h). The template is read for the marks and the slots %F (the path), %f (the
// name), %n (the name without its extension), %e (the extension) and %r (the path relative to the source); what goes in
// the slots is data, never read for marks (TSSpecialInsertion.h).
- (TSSpecialInsertionTemplate *)insertionOfDroppedFile:(NSString *)filePath relativePath:(NSString *)relPath
{
	NSString *fileName = [filePath lastPathComponent];
	NSString *baseName = [fileName stringByDeletingPathExtension];
	NSString *fileExt  = [[fileName pathExtension] lowercaseString];
	NSArray<TSDroppedFileInsertion *> *rows = TSDroppedFileInsertionsInDefaults(SUD);
	NSString *insertString = TSDroppedFileInsertionForExtension(rows, fileExt) ?: TSDroppedFileOtherInsertion(rows);

	return [[TSSpecialInsertionTemplate alloc] initWithPieces:@[[TSSpecialInsertionPiece templatePiece:insertString]]
														slots:@{@"%F": filePath ?: @"", @"%f": fileName ?: @"", @"%n": baseName ?: @"",
																@"%e": fileExt ?: @"", @"%r": relPath ?: @""}];
}

// zenitani 1.33 end

// zenitani 1.33(2) begin
- (NSString *)readSourceFromEquationEditorPDF:(NSString *)filePath
{
	NSDictionary *fileAttr;
	NSNumber    *fileSize;
	NSString    *fileContent;
	NSUInteger    fileLength;
	NSMutableString *equationString;
	NSData      *fileData;
	NSRange myRange, searchRange;

	// check filesize. (< 1MB)
	fileAttr = [[NSFileManager defaultManager] attributesOfItemAtPath:filePath error:NULL];
	fileSize = [fileAttr objectForKey:NSFileSize];
	if(! ( fileSize && [fileSize integerValue] < 1024 * 1024 ) ){  return nil; }

	// Encoding tag is fixed to 0 (Mac OS Roman). At least it doesn't work when it is 5 (DOSJapanese; Shift JIS).
	fileData = [NSData dataWithContentsOfFile:filePath];
	fileContent = [[NSString alloc] initWithData:fileData encoding:NSISOLatin9StringEncoding];
	if( fileContent == nil ) return nil;

	fileLength = [fileContent length];
	myRange = [fileContent rangeOfString: @"/Subject (ESannot" options: NSLiteralSearch];
	if(( myRange.location == NSNotFound ) || ( myRange.location + myRange.length > fileLength - 10 ))  return nil;

	searchRange.location = myRange.location + myRange.length;
	searchRange.length   = fileLength - searchRange.location;
	myRange = [fileContent rangeOfString: @"ESannotend" options: NSLiteralSearch range: searchRange ];
	if( myRange.location == NSNotFound )  return nil;

	searchRange.length   = myRange.location - searchRange.location;
	equationString = [NSMutableString stringWithString: [fileContent substringWithRange: searchRange]];
	[equationString replaceOccurrencesOfString: @"ESslash" withString: @"\\" options: 0 range: NSMakeRange(0, [equationString length])];
	[equationString replaceOccurrencesOfString: @"ESleftbrack" withString: @"{" options: 0 range: NSMakeRange(0, [equationString length])];
	[equationString replaceOccurrencesOfString: @"ESrightbrack" withString: @"}" options: 0 range: NSMakeRange(0, [equationString length])];
	[equationString replaceOccurrencesOfString: @"ESdollar" withString: @"$" options: 0 range: NSMakeRange(0, [equationString length])];
	[equationString appendString: @"\n"];
	return equationString;
}
// zenitani 1.33(2) end

// The new two routines just insure that the cursor does not change when the option key is
// pressed. This paves the way for a serious change in the third routine. If the option key
// is down during a double click over a bracket, the bracket is chosen. If it is not down
// during a double click, the text between the bracket and its matching pair is selected.
// This is exactly the behavior of XCode.

- (void)flagsChanged:(NSEvent *)theEvent
{
	if (!([theEvent modifierFlags] & NSEventModifierFlagOption))
		[super flagsChanged:theEvent];
}

- (void)mouseMoved:(NSEvent *)theEvent
{
	if (!([theEvent modifierFlags] & NSEventModifierFlagOption))
		[super mouseMoved:theEvent];
}

// New version by David Reitter selects beginning backslash with words as in "\int"
- (NSRange)selectionRangeForProposedRange:(NSRange)proposedSelRange granularity:(NSSelectionGranularity)granularity
{
	NSRange	    replacementRange = { 0, 0 };
	NSString	*textString, *searchString;
    NSString    *firstString, *secondString, *thirdString, *newString, *typeString, *aString, *bString;
	NSInteger	level, length, i, j;
	BOOL	    done;
	NSInteger	leftpar, rightpar, nestingLevel, uchar;
    NSRange     mySelectedRange, myLineRange, closeRange, typeRange, searchRange, finalRange, selectRange, myNewSelectedRange;
    NSRange     myFinalRange, finalStartRange, finalEndRange, finalCommentRange, fullCommentRange, tempRange;
    NSUInteger  stringLength;
    
	textString = [self string];
	if (textString == nil)
		return replacementRange;
    stringLength = [textString length];

    replacementRange = [super selectionRangeForProposedRange: proposedSelRange granularity: granularity];
    

    if (_alternateDown)
        {
        mySelectedRange = [self selectedRange];
        myNewSelectedRange = mySelectedRange;
        if (mySelectedRange.location != NSNotFound)
        {
            newString = [textString substringWithRange:mySelectedRange];
            
            if ([newString isEqualToString: @"\\begin"])
            {
                myLineRange = [textString lineRangeForRange: mySelectedRange];
                myLineRange.length = myLineRange.length - (mySelectedRange.location + 6 - myLineRange.location);
                myLineRange.location = mySelectedRange.location + 6;
                bString = [textString substringWithRange: myLineRange];
                uchar = [textString characterAtIndex: myLineRange.location];
                if (uchar == '{') {
                    closeRange = [bString rangeOfString:@"}"];
                    if (closeRange.location != NSNotFound)
                    {
                        typeRange.location = 1;
                        typeRange.length = closeRange.location - 1;
                        typeString = [bString substringWithRange:typeRange];
                        firstString = [[@"\\begin{" stringByAppendingString: typeString] stringByAppendingString: @"}"];
                        secondString = [[@"\\end{" stringByAppendingString: typeString] stringByAppendingString: @"}"];
                        thirdString = @"%";
                        
                        myFinalRange.location = mySelectedRange.location;
                        searchRange.location = mySelectedRange.location + 3;
                        searchRange.length = stringLength - searchRange.location;
                        level = 1;
                        while ((level > 0) && (searchRange.location < stringLength))
                            {
                                searchString = [textString substringWithRange: searchRange];
                                finalStartRange = [searchString rangeOfString: firstString];
                                finalEndRange = [searchString rangeOfString: secondString];
                                finalCommentRange = [searchString rangeOfString: thirdString];
                                if (finalCommentRange.location != NSNotFound)
                                    uchar = [textString characterAtIndex: (searchRange.location + finalCommentRange.location - 1)];
                                
                                if (((finalCommentRange.location != NSNotFound) && ( uchar != '\\')) &&
                                    ((finalStartRange.location == NSNotFound) || (finalStartRange.location > finalCommentRange.location))
                                        && ((finalEndRange.location == NSNotFound) || (finalEndRange.location > finalCommentRange.location)))
                                            {
                                                fullCommentRange.location = searchRange.location + finalCommentRange.location;
                                                fullCommentRange.length = 1;
                                                myLineRange = [textString lineRangeForRange: fullCommentRange];
                                                searchRange.location = myLineRange.location + myLineRange.length - 1;
                                                searchRange.length = stringLength - searchRange.location;
                                             }
                                
                                else if (finalEndRange.location != NSNotFound)
                                    {
                                        if ((finalStartRange.location != NSNotFound) && (finalStartRange.location < finalEndRange.location))
                                        {
                                            level++;
                                            searchRange.location = searchRange.location + finalStartRange.location + 1;
                                            searchRange.length = [textString length] - searchRange.location;
                                        }
                                        else
                                        {
                                            level--;
                                            searchRange.location = searchRange.location + finalEndRange.location + 1;
                                            searchRange.length = [textString length] - searchRange.location;
                                        }
                                    }
                            else level = -1;
                        }
                        
                        if (level == 0)
                        {
                            myFinalRange.length = searchRange.location - 1 + [secondString length] - myFinalRange.location;
                            return myFinalRange;
                        }
                    }
                }
            }
         
            
            
            
        
    
    
    
            else if ([newString isEqualToString: @"\\end"]) {
                myLineRange = [textString lineRangeForRange: mySelectedRange];
                myLineRange.length = myLineRange.length - (mySelectedRange.location + 4 - myLineRange.location);
                myLineRange.location = mySelectedRange.location + 4;
                bString = [textString substringWithRange: myLineRange];
                uchar = [textString characterAtIndex: myLineRange.location];
                if (uchar == '{') {
                    closeRange = [bString rangeOfString:@"}"];
                    if (closeRange.location != NSNotFound)
                    {
                        typeRange.location = 1;
                        typeRange.length = closeRange.location - 1;
                        typeString = [bString substringWithRange:typeRange];
                        firstString = [[@"\\begin{" stringByAppendingString: typeString] stringByAppendingString: @"}"];
                        secondString = [[@"\\end{" stringByAppendingString: typeString] stringByAppendingString: @"}"];
                        thirdString = @"%";
                        
                        searchRange.location = 0;
                        searchRange.length = mySelectedRange.location;
                        level = 1;
                        
                        while (level > 0)
                        {
                            searchString = [textString substringWithRange: searchRange];
                            finalStartRange = [searchString rangeOfString: firstString options: NSBackwardsSearch];
                            finalEndRange = [searchString rangeOfString: secondString options: NSBackwardsSearch];
                            finalCommentRange = [searchString rangeOfString: thirdString options: NSBackwardsSearch];
                            if ((finalCommentRange.location != NSNotFound) && (finalCommentRange.location > 0))
                                uchar = [textString characterAtIndex: (searchRange.location + finalCommentRange.location - 1)];
                            if ((finalCommentRange.location != NSNotFound) && ( uchar != '\\'))
                                {
                                    fullCommentRange.location = finalCommentRange.location;
                                    fullCommentRange.length = 1;
                                    myLineRange = [textString lineRangeForRange: fullCommentRange];
                                    // tempRange.location = 0;
                                    // tempRange.length = myLineRange.location;
                                    tempRange.location = 0;
                                    tempRange.length = finalCommentRange.location - 1;
                                }
                            else
                            {   tempRange.length = 0; tempRange.location = 0; }
                            
                            
                            if ((tempRange.length != 0) &&
                                ((finalStartRange.location == NSNotFound) || (finalStartRange.location < (myLineRange.location + myLineRange.length))) &&
                                ((finalEndRange.location == NSNotFound) || (finalEndRange.location < (myLineRange.location + myLineRange.length))))
                               // ((finalStartRange.location == NSNotFound) || (finalStartRange.location < (myLineRange.location + myLineRange.length)))
                               //  && ((finalEndRange.location == NSNotFound) || (finalEndRange.location < (myLineRange.location + myLineRange.length))))
                           // ((finalStartRange.location == NSNotFound) || (finalStartRange.location < finalCommentRange.location) ||
                           //                     (finalStartRange.location > myLineRange.length))
                           // && ((finalEndRange.location == NSNotFound) || (finalEndRange.location < finalCommentRange.location) ||
                           //                 (finalEndRange.location > myLineRange.length) ))
                            {
                                searchRange.location = tempRange.location;
                                searchRange.length = tempRange.length;
                            }
                            
                            else if (finalStartRange.location != NSNotFound)
                            {
                                if ((finalEndRange.location != NSNotFound) && (finalEndRange.location > finalStartRange.location))
                                {
                                    level++;
                                    searchRange.location = 0;
                                    searchRange.length = finalEndRange.location;
                                }
                                else
                                {
                                    level--;
                                    searchRange.location = 0;
                                    searchRange.length = finalStartRange.location;
                                }
                            }
                            else level = -1;
                        }
                        
                        if (level == 0)
                        {
                            myFinalRange.location = finalStartRange.location;
                            myFinalRange.length = mySelectedRange.location + [secondString length] - myFinalRange.location;
                            return myFinalRange;
                        }
                    }
                        
                }
                
            }
            
     
        else if ([newString isEqualToString: @"-"]) { // search for "<!--" and associate with $"-->"
            myNewSelectedRange = mySelectedRange;
            firstString = @"<!--";
            secondString = @"-->";
            if ((mySelectedRange.location >= 2) && ((mySelectedRange.location + mySelectedRange.length) < ([textString length] - 2)))
            {   myNewSelectedRange.location = mySelectedRange.location - 2;
                myNewSelectedRange.length = 4;
                aString = [textString substringWithRange:myNewSelectedRange];
                if ([aString isEqualToString: firstString]) {
                    searchRange.location = myNewSelectedRange.location + [firstString length];
                    searchRange.length = [textString length] - searchRange.location;
                    searchString = [textString substringWithRange: searchRange];
                    finalRange = [searchString rangeOfString: secondString];
                    if (finalRange.location != NSNotFound)
                        {
                            selectRange.location = myNewSelectedRange.location;
                            selectRange.length = (finalRange.location + searchRange.location)  + [secondString length]  - selectRange.location;
                            return selectRange;
                        }
                    }
                
                myNewSelectedRange.location = myNewSelectedRange.location - 1;
                myNewSelectedRange.length = myNewSelectedRange.length;
                aString = [textString substringWithRange:myNewSelectedRange];
                if ([aString isEqualToString: firstString])
                    {
                        searchRange.location = myNewSelectedRange.location + [firstString length];
                        searchRange.length = [textString length] - searchRange.location;
                        searchString = [textString substringWithRange: searchRange];
                        finalRange = [searchString rangeOfString: secondString];
                        if (finalRange.location != NSNotFound)
                        {
                            selectRange.location = myNewSelectedRange.location;
                            selectRange.length = (finalRange.location + searchRange.location) + [secondString length]  - selectRange.location;
                            return selectRange;
                        }
                    }
                        
                myNewSelectedRange.location = mySelectedRange.location;
                myNewSelectedRange.length = mySelectedRange.length + 2;
                aString = [textString substringWithRange: myNewSelectedRange];
                if ([aString isEqualToString: secondString])
                {
                    searchRange.location = 0; //mySelectedRange.location + 6;
                    searchRange.length = myNewSelectedRange.location; //[textString length] - searchRange.location;
                    searchString = [textString substringWithRange: searchRange];
                    finalRange = [searchString rangeOfString: firstString options: NSBackwardsSearch];
                    if (finalRange.location != NSNotFound)
                    {
                        selectRange.location = finalRange.location;
                        selectRange.length = searchRange.length - finalRange.location  + [secondString length] ;
                        return selectRange;
                    }
                }
                
                myNewSelectedRange.location = mySelectedRange.location - 1;
                myNewSelectedRange.length = 3;
                aString = [textString substringWithRange: myNewSelectedRange];
                if ([aString isEqualToString: secondString])
                {
                    searchRange.location = 0; //mySelectedRange.location + 6;
                    searchRange.length = myNewSelectedRange.location; //[textString length] - searchRange.location;
                    searchString = [textString substringWithRange: searchRange];
                    finalRange = [searchString rangeOfString: firstString options: NSBackwardsSearch];
                    if (finalRange.location != NSNotFound)
                    {
                        selectRange.location = finalRange.location;
                        selectRange.length = searchRange.length - finalRange.location  + [secondString length];
                        return selectRange;
                    }
                  }
            }
        }
            
        
        
            
    
        else  { // search for "<word" and associate with "</word>"
            
            myNewSelectedRange = mySelectedRange;
                firstString = [@"<" stringByAppendingString: newString];
                secondString = [[@"</" stringByAppendingString: newString] stringByAppendingString:@">"];
                if ((mySelectedRange.location >= 1) && ((mySelectedRange.location + mySelectedRange.length) < stringLength))
                 { myNewSelectedRange.location = mySelectedRange.location - 1;
                     myNewSelectedRange.length = mySelectedRange.length + 1;
                     aString = [textString substringWithRange:myNewSelectedRange];
                     if ([aString isEqualToString: firstString])
                     {
                     
               myFinalRange.location = mySelectedRange.location - 1;
               searchRange.location = mySelectedRange.location + 3;
               searchRange.length = stringLength - searchRange.location;
               level = 1;
               
               while ((level > 0) && (searchRange.location < stringLength))
               {
               searchString = [textString substringWithRange: searchRange];
               finalStartRange = [searchString rangeOfString: firstString];
               finalEndRange = [searchString rangeOfString: secondString];
               if (finalEndRange.location != NSNotFound)
               {
               if ((finalStartRange.location != NSNotFound) && (finalStartRange.location < finalEndRange.location))
               {
               level++;
               searchRange.location = searchRange.location + finalStartRange.location + 1;
               searchRange.length = [textString length] - searchRange.location;
               }
               else
               {
               level--;
               searchRange.location = searchRange.location + finalEndRange.location + 1;
               searchRange.length = [textString length] - searchRange.location;
               }
               }
               else level = -1;
               }
               
               if (level == 0)
               {
               myFinalRange.length = searchRange.location - 1 + [secondString length] - myFinalRange.location;
               return myFinalRange;
               }
               }
               
                     else {
                         mySelectedRange = [self selectedRange];
                         if ((mySelectedRange.location > 1) && (mySelectedRange.length < [textString length]))
                         {
                             myNewSelectedRange.location = mySelectedRange.location - 2;
                             myNewSelectedRange.length = mySelectedRange.length + 3;
                             aString = [textString substringWithRange: myNewSelectedRange];
                             if ([aString isEqualToString: secondString])
                             {
                     myNewSelectedRange = mySelectedRange;
                    searchRange.location = 0;
                    searchRange.length = mySelectedRange.location;
                    level = 1;
                    
                    while (level > 0)
                    {
                        searchString = [textString substringWithRange: searchRange];
                        finalStartRange = [searchString rangeOfString: firstString options: NSBackwardsSearch];
                        finalEndRange = [searchString rangeOfString: secondString options: NSBackwardsSearch];
                        if (finalStartRange.location != NSNotFound)
                        {
                            if ((finalEndRange.location != NSNotFound) && (finalEndRange.location > finalStartRange.location))
                            {
                                level++;
                                searchRange.location = 0;
                                searchRange.length = finalEndRange.location;
                            }
                            else
                            {
                                level--;
                                searchRange.location = 0;
                                searchRange.length = finalStartRange.location;
                            }
                        }
                        else level = -1;
                    }
                    
                    if (level == 0)
                    {
                        myFinalRange.location = finalStartRange.location;
                        myFinalRange.length = mySelectedRange.location + [secondString length] - myFinalRange.location - 2 ;
                        return myFinalRange;
                    }
            }
               
                
            }
        }
    
                 }
            
        }
 

        
  
 
}

}
         
// The section below was extensively modified by Koch in September, 2018.  Before the modification,
// clicking on } located the corresponding {, but the search for matches extended to comments,
// \% was ignored, and \} and \{ were included as matches

	// Extend word selection to cover an initial backslash (TeX command)
	if (granularity == NSSelectByWord)
	{
        // added by Terada (from this line)
        BOOL flag;
        unichar c;
        
        if(replacementRange.location < [textString length]){
            c = [textString characterAtIndex:replacementRange.location];
            if((c != '{') && (c != '(') && (c != '[') && (c != '<') && (c != ' ')){  // Koch, July 19, 2013, double click on space selects space
                do {
                    if (replacementRange.location >= 1){
                        c = [textString characterAtIndex: replacementRange.location-1];
                     //   if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])){
                        // Terada, 2/5/2024
                        //    if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])
                        //         || (((c == '@') || (c == '_') || (c == ':')) && [SUD boolForKey:expl3SyntaxColoringKey]) ){
                                
                            if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])
                                || (((c == '@') || (c == '_') || (c == ':')) && self.document.useExplColor) ){

                            replacementRange.location--;
                            replacementRange.length++;
                            flag = YES;
                        }else{
                            flag = NO;
                        }
                    }else{
                        flag = NO;
                    }
                } while (flag);
                
                do {
                    if (replacementRange.location + replacementRange.length  < [textString length]){
                        c = [textString characterAtIndex: replacementRange.location + replacementRange.length];
                     //   if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])){
                        // Terada, 2/5/2024
                        //    if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])
                        //         || (((c == '@') || (c == '_') || (c == ':')) && [SUD boolForKey:expl3SyntaxColoringKey]) ){
                        if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])
                             || (((c == '@') || (c == '_') || (c == ':')) && self.document.useExplColor) ){

                            replacementRange.length++;
                            flag = YES;
                        }else{
                            flag = NO;
                        }
                    }else{
                        flag = NO;
                    }
                } while (flag);
            }
        }
		
        // added by Terada (until this line)
		
        if (replacementRange.location >= 1 && [textString characterAtIndex: replacementRange.location-1] == BACKSLASH)
		{
			replacementRange.location--;
			replacementRange.length++;
			return replacementRange;
		}
	}

	if ((proposedSelRange.length != 0) || (granularity != NSSelectByWord))
        return replacementRange;
	
	if (_alternateDown)
		return replacementRange;

	length = [textString length];
	i = proposedSelRange.location;
	if (i >= length)
		return replacementRange;
	uchar = [textString characterAtIndex: i];

	// If the users double clicks an opening or closing parenthesis / bracket / brace,
	// then the following code will extend the selection to the matching opposite
	// parenthesis / bracket / brace.
    
    
    NSUInteger start, lineEnd, unmodifiedLineEnd, contentsEnd;
    NSRange rangeInLine;
    NSRange newSearchRange, commentRange;
    NSString *textLine;
    BOOL commentFound;
    NSUInteger k;
    char c1;
    NSInteger whichLine;

    
	if ((uchar == '}') || (uchar == ')') || (uchar == ']') || (uchar == '>')) { // modified by Terada
        j = i;
		rightpar = uchar;
		if (rightpar == '}')
			leftpar = '{';
		else if (rightpar == ')')
			leftpar = '(';
		else if (rightpar == '>') // added by Terada
			leftpar = '<'; // added by Terada
		else
			leftpar = '[';
        
        
        nestingLevel = 1;
		done = NO;
		// Try searching to the left to find a match...
        
        
        while ((i > 0) && (! done)) {
            i--;
        // find current line containing key i
            
            rangeInLine.location = i;
            rangeInLine.length = 1;
            [textString getLineStart: &start end: &lineEnd contentsEnd: &contentsEnd forRange: rangeInLine];
    
            
        // truncate this line, removing comments at the end
       
            
            commentFound = NO;
            newSearchRange.location = start;
            newSearchRange.length = lineEnd - start;
            textLine =  [textString substringWithRange: newSearchRange];
            commentRange = [textLine rangeOfString: @"%"];
            if ((commentRange.location != NSNotFound) &&
             (((commentRange.location == 0) || ([textLine characterAtIndex: (commentRange.location - 1)] != '\\'))))
                {
                    lineEnd = start + commentRange.location ;
                    commentFound = YES;
                }
             
            
        // at this point, we are done except in the very unusual case that a line has a % but the first occurrence is \%.
        // In this special case, we will use brute force to search the line character by character to see if it needs to be truncated
    
            if ((commentRange.location != NSNotFound) && (! commentFound))
            {   commentFound = NO;
                k = start;
                do {
                        c1 = [textString characterAtIndex:k];
                        if ((c1 == '%') && ((k == 0) || ( [textString characterAtIndex:(k - 1)] != '\\')))
                            {
                                commentFound = YES;
                                lineEnd = k;
                            }
                        k++;
                            
                    }
                while (( ! commentFound) && (k < lineEnd));
            }
     
            
            
        // search through the line to find a match
            
            if (i >= lineEnd)
                i = lineEnd - 1;
            while ((start <= i) && (i < lineEnd) && (! done)) {
                uchar = [textString characterAtIndex:i];
                if (start < i) c1 = [textString characterAtIndex:(i - 1)]; else c1 = 'a';
                if ((uchar == rightpar) && (c1 != '\\'))
                    nestingLevel++;
                else if ((uchar == leftpar) && (c1 != '\\'))
                    nestingLevel--;
                if (nestingLevel == 0) {
                    done = YES;
                    replacementRange.location = i;
                    replacementRange.length = j - i + 1;
                }
                i--;
            }
        }
 
    }

	else if ((uchar == '{') || (uchar == '(') || (uchar == '[') ||  (uchar == '<') ) { // modified by Terada
		j = i;
		leftpar = uchar;
		if (leftpar == '{')
			rightpar = '}';
		else if (leftpar == '(')
			rightpar = ')';
		else if (leftpar == '<') // added by Terada
			rightpar = '>'; // added by Terada
		else
			rightpar = ']';
        
        nestingLevel = 1;
        done = NO;
        whichLine = 0;
        // Try searching to the right to find a match...
        
        while  ( (i < (length - 1)) && (! done)) {
            i++;
 
            // find current line containing key i
            
            rangeInLine.location = i;
            rangeInLine.length = 1;
            [textString getLineStart: &start end: &lineEnd contentsEnd: &contentsEnd forRange: rangeInLine];
            whichLine++;
            unmodifiedLineEnd = lineEnd;
            
            // truncate this line, removing comments at the end
            
            
            commentFound = NO;
            newSearchRange.location = start;
            newSearchRange.length = lineEnd - start;
            textLine =  [textString substringWithRange: newSearchRange];
            
            commentRange = [textLine rangeOfString: @"%"];
            if ((commentRange.location != NSNotFound) &&
                (((commentRange.location == 0) || ([textLine characterAtIndex: (commentRange.location - 1)] != '\\'))))
            {
                lineEnd = start + commentRange.location ;
                commentFound = YES;
            }
            
            
            // at this point, we are done except in the very unusual case that a line has a % but the first occurrence is \%.
            // In this special case, we will use brute force to search the line character by character to see if it needs to be truncated
         
            if ((commentRange.location != NSNotFound) && (! commentFound))
            {   commentFound = NO;
                k = start;
                do {
                    c1 = [textString characterAtIndex:k];
                    if ((c1 == '%') && ((k == 0) || ( [textString characterAtIndex:(k - 1)] != '\\')))
                    {
                        commentFound = YES;
                        lineEnd = k;
         //               NSLog(@"end of line %d", k);
                    }
                    k++;
                    
                }
                while (( ! commentFound) && (k < lineEnd));
            }
          
            
         
            
            // search through the line to find a match

      
            if (whichLine > 1) i = start;
            while ((start <= i) && (i < lineEnd) && (! done)) {
                uchar = [textString characterAtIndex:i];
                if (start < i) c1 = [textString characterAtIndex:(i - 1)]; else c1 = 'a';
                if ((uchar == leftpar) && (c1 != '\\'))
                    nestingLevel++;
                else if ((uchar == rightpar) && (c1 != '\\'))
                    nestingLevel--;
                if (nestingLevel == 0) {
                    done = YES;
                    replacementRange.location = j;
                    replacementRange.length = i - j + 1;
                }
                i++;
            }
            i = unmodifiedLineEnd;
        }
    }
    

        
        
        
        
   /*
        
        
        
        
        
        
        
        
        
		nestingLevel = 1;
		done = NO;
		while ((i < (length - 1)) && (! done)) {
			i++;
			uchar = [textString characterAtIndex:i];
			if (uchar == leftpar)
				nestingLevel++;
			else if (uchar == rightpar)
				nestingLevel--;
			if (nestingLevel == 0) {
				done = YES;
				replacementRange.location = j;
				replacementRange.length = i - j + 1;
			}
		}
	}
    */
    
	return replacementRange;
}


// added by mitsu --(A) g_texChar filtering
- (void)insertText:(id)aString
{
    
    // The following is an Emoji Palette fix by Yusuke Terada
    if (![aString isKindOfClass:[NSString class]]) {
        [super insertText:aString];
        return;
    }
    // End of Fix


	// AutoCompletion
	// Code added by Greg Landweber for auto-completions of '^', '_', etc.
	// First, avoid completing \^, \_, \"
	if ([(NSString *)aString length] == 1 &&  [self.document isDoAutoCompleteEnabled]) {
		if ([aString characterAtIndex:0] >= 128 ||
			[self selectedRange].location == 0 ||
			[[self string] characterAtIndex:[self selectedRange].location - 1 ] != g_texChar )
		{
			NSString *completionString = [[GlobalData sharedGlobalData].g_autocompletionDictionary objectForKey:aString];
			if ( completionString &&
				(!g_shouldFilter || [aString characterAtIndex:0] != YEN)) // avoid completing yen
			{
				[self.document setAutoCompleting:YES]; // added by Terada
				[self.document insertSpecialNonStandard:completionString
						undoKey: NSLocalizedString(@"Autocompletion", @"Autocompletion")];
				[self.document setAutoCompleting:NO]; // added by Terada
				return;
			}
		}
	}
	// End of code added by Greg Landweber

	NSString *newString = aString;

	// Filtering for Japanese
	if (g_shouldFilter == kMacJapaneseFilterMode) {
		newString = filterBackslashToYen(newString);
	} else if (g_shouldFilter == kOtherJapaneseFilterMode) {
		newString = filterYenToBackslash(newString);
	}

	// zenitani 1.35 (A) -- normalizing newline character for regular expression
	if ([SUD boolForKey:ConvertLFKey]) {
		newString = [OGRegularExpression replaceNewlineCharactersInString:newString
				withCharacter:OgreLfNewlineCharacter];
	}

	[super insertText: newString];
}

- (BOOL)readSelectionFromPasteboard:(NSPasteboard *)pboard type:(NSString *)type
{
	BOOL answer = NO;
	if ([self pasteFilteredTextFromPasteboard: pboard type: type japaneseFilter: YES keyBindings: [self.document isDoAutoCompleteEnabled] answer: &answer])
		return answer;
	return [super readSelectionFromPasteboard: pboard type: type];
}

// end addition

// mitsu 1.29 (T2-4)

- (id)initWithFrame:(NSRect)frameRect
{
	self = [super initWithFrame: frameRect];
	[self setUpCompletionAndDragging];
	return self;
}

// A view made with its own text system, such as the TextKit 1 contents of the macro editor.
- (instancetype)initWithFrame:(NSRect)frameRect textContainer:(NSTextContainer *)container
{
	self = [super initWithFrame: frameRect textContainer: container];
	[self setUpCompletionAndDragging];
	return self;
}

- (void)setUpCompletionAndDragging
{
	[ self registerForDraggedTypes:
			[NSArray arrayWithObjects: NSPasteboardTypeString, NSFilenamesPboardType, nil] ];
	self.document = nil;
    wasCompleted = NO; // was completed on last keyDown
	latexSpecial = NO; // was last time LaTeX Special?  \begin{...}
	self.originalString = nil; // string before completion, starts at replaceLocation
	self.currentString = nil; // completed string
	replaceLocation = NSNotFound; // completion started here
	completionListLocation = 0; // location to start search in the list
	textLocation = NSNotFound; // location of insertion point
}

// Adam Maxwell addition



// added by Yusuke Terada
- (void)changeFont:(id)sender
{
    NSTextView  *firstTextView;
    NSFont      *thisFont;
    
    [super changeFont:sender];
    
    firstTextView = [self.document textView1];
    thisFont = self.font;

    if (firstTextView == self)
        [self.document textView2].font = thisFont;
    else
        [self.document textView1].font = thisFont;
    
    [self fixupTabs];
    [self.document applyExperimentTextLayout];
}
 

- (void)fixupTabs
{
    NSMutableParagraphStyle *paragraphStyle = [[self defaultParagraphStyle] mutableCopy];
    
    if (!paragraphStyle) {
        paragraphStyle = [NSParagraphStyle.defaultParagraphStyle mutableCopy];
    }
    
    // The width of the space character; glyph number 32 is another glyph in most proportional fonts.
    NSFont *font = [self font];
    CGFloat charWidth = font ? [@" " sizeWithAttributes:@{NSFontAttributeName: font}].width : 0;
    paragraphStyle.defaultTabInterval = charWidth * TSStoredIntegerInRange(SUD, tabsKey, TSTabWidthRange);
    paragraphStyle.tabStops = @[];
    
    self.defaultParagraphStyle = paragraphStyle;
    
    NSMutableDictionary *typingAttributes = [[self typingAttributes] mutableCopy];
    typingAttributes[NSParagraphStyleAttributeName] = paragraphStyle;
    typingAttributes[NSFontAttributeName] = [self font];
    // A font change writes these attributes over the whole text. Without the theme color,
    // that write drops the foreground and the text draws black.
    if (self.textColor)
        typingAttributes[NSForegroundColorAttributeName] = self.textColor;
    self.typingAttributes = typingAttributes;
    
    // The other half of a split source shows the same text; it takes the same style for what is
    // typed there, and the Experiment source copies the style of whichever half is in use.
    for (NSTextView *other in @[[self.document textView1] ?: self, [self.document textView2] ?: self]) {
        if (other == self || other.textStorage != self.textStorage)
            continue;
        other.defaultParagraphStyle = paragraphStyle;
        NSMutableDictionary *otherTypingAttributes = [other.typingAttributes mutableCopy];
        otherTypingAttributes[NSParagraphStyleAttributeName] = paragraphStyle;
        otherTypingAttributes[NSFontAttributeName] = [self font];
        if (other.textColor)
            otherTypingAttributes[NSForegroundColorAttributeName] = other.textColor;
        other.typingAttributes = otherTypingAttributes;
    }
    
    NSRange rangeOfChange = NSMakeRange(0, [[self string] length]);
    [self shouldChangeTextInRange:rangeOfChange replacementString:nil];
    [[self textStorage] setAttributes:typingAttributes range:rangeOfChange];
    [self didChangeText];
}
// end addition


#pragma mark -




static inline 
NSRange SafeBackwardSearchRange(NSRange startRange, NSUInteger seekLength){
    NSUInteger minLoc = ( (startRange.location > seekLength) ? seekLength : startRange.location);
    return NSMakeRange(startRange.location - minLoc, minLoc);
}

static inline
NSRange SafeForwardSearchRange( NSUInteger startLoc, NSUInteger seekLength, NSUInteger maxLoc ){
    seekLength = ( (startLoc + seekLength > maxLoc) ? maxLoc - startLoc : seekLength );
    return NSMakeRange(startLoc, seekLength);
}

#pragma mark Reference-searching heuristics

// ** Check to see if it's TeX
//  - look back to see if { ; if no brace, return not TeX
//  - if { found, look back between insertion point and { to find comma; check to see if it's BibTeX, then return the match range
// ** Check to see if it's BibTeX
//  - look back to see if it's jurabib with }{
//  - look back to see if ] ; if no options, then just find the citecommand (or not) by searching back from {
//  - look back to see if ][ ; if so, set ] range again
//  - look back to find [ starting from ]
//  - now we have the last [, see if there is a cite immediately preceding it using rangeOfString:@"cite" || rangeOfString:@"bibentry"
//  - if there were no brackets, but there was a double curly brace, then check for a jurabib citation
// ** After all of this, we've searched back to a brace, and then checked for a cite command with two optional parameters

- (BOOL)isBibTeXCitation:(NSRange)braceRange{
    
    NSString *str = [self string];
    NSRange citeSearchRange = NSMakeRange(NSNotFound, 0);
    NSRange doubleBracketRange = NSMakeRange(NSNotFound, 0);
    
    NSRange rightBracketRange = [str rangeOfString:@"]" options:NSBackwardsSearch | NSLiteralSearch range:SafeBackwardSearchRange(braceRange, 1)]; // see if there are any optional parameters
    
    // check for jurabib \citefield, which has two mandatory parameters in curly braces, e.g. \citefield[pagerange]{title}{cite:key}
    NSRange doubleBraceRange = [str rangeOfString:@"}{" options:NSBackwardsSearch | NSLiteralSearch range:SafeBackwardSearchRange( NSMakeRange(braceRange.location + 1, 1), 10)];
    
    if(rightBracketRange.location == NSNotFound && doubleBraceRange.location == NSNotFound){ // no options and not jurabib, so life is easy; look backwards 10 characters from the brace and see if there's a citecommand
        citeSearchRange = SafeBackwardSearchRange(braceRange, 20);
        if([str rangeOfString:@"cite" options:NSBackwardsSearch | NSLiteralSearch range:citeSearchRange].location != NSNotFound ||
           [str rangeOfString:@"bibentry" options:NSBackwardsSearch | NSLiteralSearch range:citeSearchRange].location != NSNotFound){
            return YES;
        } else {
            return NO;
        }
    }
    
    if(doubleBraceRange.location != NSNotFound) // reset the brace range if we have jurabib
        braceRange = [str rangeOfString:@"{" options:NSBackwardsSearch | NSLiteralSearch range:SafeBackwardSearchRange(doubleBraceRange, 10)];
    
    NSRange leftBracketRange = [str rangeOfString:@"[" options:NSBackwardsSearch | NSLiteralSearch range:SafeBackwardSearchRange(braceRange, 100)]; // first occurrence of it, looking backwards
    // next, see if we have two optional parameters; this range is tricky, since we have to go forward one, then do a safe backward search over the previous characters
    if(leftBracketRange.location != NSNotFound)
        doubleBracketRange = [str rangeOfString:@"][" options:NSBackwardsSearch | NSLiteralSearch range:SafeBackwardSearchRange( NSMakeRange(leftBracketRange.location + 1, 3), 3)]; 
    
    if(doubleBracketRange.location != NSNotFound) // if we had two parameters, find the last opening bracket
        leftBracketRange = [str rangeOfString:@"[" options:NSBackwardsSearch | NSLiteralSearch range:SafeBackwardSearchRange(doubleBracketRange, 50)];
    
    if(leftBracketRange.location != NSNotFound){
        citeSearchRange = SafeBackwardSearchRange(leftBracketRange, 20); // could be larger
        if([str rangeOfString:@"cite" options:NSBackwardsSearch | NSLiteralSearch range:citeSearchRange].location != NSNotFound ||
           [str rangeOfString:@"bibentry" options:NSBackwardsSearch | NSLiteralSearch range:citeSearchRange].location != NSNotFound){
            return YES;
        } else {
            return NO;
        }
    }
    
    if(doubleBraceRange.location != NSNotFound){ // jurabib with no options on it
        citeSearchRange = SafeBackwardSearchRange(braceRange, 20); // could be larger
        if([str rangeOfString:@"cite" options:NSBackwardsSearch | NSLiteralSearch range:citeSearchRange].location != NSNotFound ||
           [str rangeOfString:@"bibentry" options:NSBackwardsSearch | NSLiteralSearch range:citeSearchRange].location != NSNotFound){
            return YES;
        } else {
            return NO;
        }
    }        
    
    return NO;
}

- (NSRange)citeKeyRange{
    
    NSString *str = [self string];
    NSRange r = [self selectedRange]; // here's the insertion point
    NSRange commaRange;
    NSRange finalRange;
    NSUInteger maxLoc;
    
    NSRange braceRange = [str rangeOfString:@"{" options:NSBackwardsSearch | NSLiteralSearch range:SafeBackwardSearchRange(r, 100)]; // look for an opening brace
    NSRange closingBraceRange = [str rangeOfString:@"}" options:NSBackwardsSearch | NSLiteralSearch range:SafeBackwardSearchRange(r, 100)];
    
    if(closingBraceRange.location != NSNotFound && closingBraceRange.location > braceRange.location) // if our { has a matching }, don't bother
        return finalRange = NSMakeRange(NSNotFound, 0);
    
    if(braceRange.location != NSNotFound){ // may be TeX
        commaRange = [str rangeOfString:@"," options:NSBackwardsSearch | NSLiteralSearch range:NSUnionRange(braceRange, r)]; // exclude commas in the optional parameters
    } else { // definitely not TeX
        return finalRange = NSMakeRange(NSNotFound, 0);
    }
    
    if([self isBibTeXCitation:braceRange]){
        if(commaRange.location != NSNotFound && r.location > commaRange.location){
            maxLoc = ( (commaRange.location + 1 > r.location) ? commaRange.location : commaRange.location + 1 );
            finalRange = SafeForwardSearchRange(maxLoc, r.location - commaRange.location - 1, r.location);
        } else {
            maxLoc = ( (braceRange.location + 1 > r.location) ? braceRange.location : braceRange.location + 1 );
            finalRange = SafeForwardSearchRange(maxLoc, r.location - braceRange.location - 1, r.location);
        }
    } else {
        finalRange = NSMakeRange(NSNotFound, 0);
    }
    
    return finalRange;
}

/*
- (NSRange)refLabelRange{
    
    NSString *s = [self string];
    NSRange r = [self selectedRange];
    NSRange searchRange = SafeBackwardSearchRange(r, 12);
    
    // look for standard \ref
    NSRange foundRange = [s rangeOfString:@"\\ref{" options:NSBackwardsSearch range:searchRange];
    
    if(foundRange.location == NSNotFound){
        
        // maybe it's a pageref
        foundRange = [s rangeOfString:@"\\pageref{" options:NSBackwardsSearch range:searchRange];
        
        // could also be an eqref (amsmath)
        if(foundRange.location == NSNotFound)
            foundRange = [s rangeOfString:@"\\eqref{" options:NSBackwardsSearch range:searchRange];
    }
    unsigned idx = NSMaxRange(foundRange);
    idx = (idx < r.location ? r.location - idx : 0);
    
    return NSMakeRange(NSMaxRange(foundRange), idx);
}
 */
/* The previous procedure was modified by Tammo Jan Dijkema to handle BibDesk autocompletion for \autoref 
 (which is included in the package hyperref).*/

- (NSRange)refLabelRange{
	
	NSString *s = [self string];
	NSRange r = [self selectedRange];
	NSRange searchRange = SafeBackwardSearchRange(r, 12);
	
	// look for standard \ref
	NSRange foundRange = [s rangeOfString:@"\\ref{" options:NSBackwardsSearch range:searchRange];
	
	if(foundRange.location == NSNotFound)
		// maybe it's a pageref
		foundRange = [s rangeOfString:@"\\pageref{" options:NSBackwardsSearch range:searchRange];
	
	if(foundRange.location == NSNotFound)
		// could also be an eqref (amsmath)
		foundRange = [s rangeOfString:@"\\eqref{" options:NSBackwardsSearch range:searchRange];
	
	if(foundRange.location == NSNotFound)
		// could also be an autoref (hyperref)
		foundRange = [s rangeOfString:@"\\autoref{" options:NSBackwardsSearch range:searchRange];
	
	NSUInteger idx = NSMaxRange(foundRange);
	idx = (idx < r.location ? r.location - idx : 0);
	
	return NSMakeRange(NSMaxRange(foundRange), idx);
}


#pragma mark -
#pragma mark AppKit overrides

// Override usual behaviour so we can have dots, colons and hyphens in our cite keys
- (NSRange)rangeForBibTeXUserCompletion{
    
    NSRange range = [self citeKeyRange];
    return range.location == NSNotFound ? [self refLabelRange] : range;
}

static BOOL isCompletingTeX = NO;

// we replace this method since the completion controller uses it to update
- (NSRange)rangeForUserCompletion{
    
    NSRange range = [self rangeForBibTeXUserCompletion];
    isCompletingTeX = range.location != NSNotFound;
    
    return range.location != NSNotFound ? range : [super rangeForUserCompletion];
}

// this returns -1 instead of NSNotFound for compatibility with the completion controller indexOfSelectedItem parameter
static inline NSInteger
BDIndexOfItemInArrayWithPrefix(NSArray *array, NSString *prefix)
{
    NSUInteger idx, count = [array count];
    for(idx = 0; idx < count; idx++){
        if([[array objectAtIndex:idx] hasPrefix:prefix])
            return idx;
    }
    
    return -1;
}
/* Establishes the DO connection to BibDesk and asks it for completions.  Also tells BibDesk to open
 files that we need for completion, launching it if necessary.  The return value is an array of
 KVC-compliant completion objects from BibDesk, without any polishing.
 */

static BOOL launchBibDeskAndOpenURLs(NSArray *fileURLs)
{
    // !!! NSWorkspace will unhide the app regardless, which is annoying, so the caller should only pass fileURLs if necessary (using LS directly doesn't help, either)
    OSStatus err;
    CFURLRef appURL = NULL;
    err = LSFindApplicationForInfo('BDSK', CFSTR(BIBDESK_IDENTIFIER), NULL, NULL, &appURL);
    
    if (noErr == err) {
        LSLaunchURLSpec spec;
        memset(&spec, 0, sizeof(LSLaunchURLSpec));
        spec.appURL = appURL;
        spec.itemURLs = (CFArrayRef)CFBridgingRetain(fileURLs);
        spec.launchFlags = kLSLaunchAndHide | kLSLaunchDontSwitch;
        err = LSOpenFromURLSpec(&spec, NULL);
        
        CFRelease(appURL);
    }
    return noErr == err;
}

- (void)connectToBibDesk
{
    if ((nil != [self.document completionConnection]) && (nil != [self.document completionServer]))
        return;
    
    NSConnection *connection = [NSConnection connectionWithRegisteredName:SERVER_NAME host:nil];
    
    // !!! launchBibDeskAndOpenURLs returns before the application is fully launched, so the first connect can fail
    
    // launch the app if we don't get a connection
    if (nil == connection) {
        if (launchBibDeskAndOpenURLs(nil) == NO) {
            fprintf(stderr, "Error: unable to find and launch BibDesk\n");
        }
        
        // !!! hack in case the app isn't finished launching; it's only a heuristic, but better than connection failures
        CFAbsoluteTime stopTime = CFAbsoluteTimeGetCurrent() + MAX_WAIT_TIME;
        while (nil == connection && CFAbsoluteTimeGetCurrent() < stopTime) {
            usleep(200);
            connection = [NSConnection connectionWithRegisteredName:SERVER_NAME host:nil];
        }
    }
    
    // give up after 10 seconds of waiting; no idea what's wrong here, but BibDesk could be too old
    if (nil == connection) {
        fprintf(stderr, "Error: unable to connect to BibDesk\n");
        fprintf(stderr, "*** You must be running BibDesk 1.3.0 or later to use this program! ***\n");
    }
    
    // if we don't set these explicitly, timeout never seems to take place
    [connection setRequestTimeout:MAX_WAIT_TIME];
    [connection setReplyTimeout:MAX_WAIT_TIME];
    
	[self.document setCompletionConnection:connection ];
    @try {
        [self.document setCompletionServer:[[self.document completionConnection] rootProxy] ];
        [[self.document completionServer] setProtocolForProxy:@protocol(BDSKCompletionProtocol)];
		[self.document registerForConnectionDidDieNotification];
    }
    @catch(id exception) {
        fprintf(stderr, "Error: caught exception \"%s\" while contacting BibDesk\n", [[exception description] UTF8String]);
        fprintf(stderr, "*** You must be running BibDesk 1.3.0 or later to use this program! ***\n");
    }    
}    

- (NSArray *)completionsWithSearchString:(NSString *)searchTerm
{    
    [self connectToBibDesk];
    NSArray *completions = nil;
    
    @try {
        completions = [[self.document completionServer] completionsForString:searchTerm];
    }
    @catch(id exception) {
        fprintf(stderr, "Error: caught exception \"%s\" while contacting BibDesk\n", [[exception description] UTF8String]);
        fprintf(stderr, "*** You must be running BibDesk 1.3.0 or later to use this program! ***\n");
        completions = nil;
    }    
    return completions;
}

#define COMPLETIONSTRING @" (BibDesk)"


// Provide own completions based on results by Bibdesk.  
// Should check whether Bibdesk is available first.  
// Setting initial selection in list to second item doesn't work.  
// Requires X.3
- (NSArray *)completionsForPartialWordRange:(NSRange)charRange indexOfSelectedItem:(NSInteger *)idx{

	NSString *s = [self string];
    NSRange refLabelRange = [self refLabelRange];
	BOOL _bibDeskCompletion = [SUD boolForKey:BibDeskCompletionKey];
    
    // don't bother checking for a citekey if this is a \ref
    NSRange keyRange = ( (refLabelRange.location == NSNotFound) ? [self citeKeyRange] : NSMakeRange(NSNotFound, 0) ); 
    NSMutableArray *returnArray = [NSMutableArray array];
    
	if ((keyRange.location != NSNotFound) && (_bibDeskCompletion)) {
        
        NSString *end = [[s substringWithRange:keyRange] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		
        // array of KVC objects
        NSEnumerator *compEnum = [[self completionsWithSearchString:end] objectEnumerator];
        id object;
        while ((object = [compEnum nextObject])) {
            NSInteger nameCount = [[object valueForKey:@"numberOfNames"] integerValue];
            NSString *title = [object valueForKey:@"title"];
            NSString *citeKey = [object valueForKey:@"citeKey"];
            NSString *name = [object valueForKey:@"lastName"];
            if (nil == name)
                name = @"";
            else if (nameCount > 2)
                name = [name stringByAppendingString:@" et al"];
            NSString *compValue = [NSString stringWithFormat:@"%@%@%% %@, %@", citeKey, COMPLETIONSTRING, name, title];
            [returnArray addObject:compValue];
        }
                
        *idx = BDIndexOfItemInArrayWithPrefix(returnArray, end);
        
	} else if(refLabelRange.location != NSNotFound){
        NSString *hint = [s substringWithRange:refLabelRange];
        
        NSScanner *labelScanner = [[NSScanner alloc] initWithString:s];
        [labelScanner setCharactersToBeSkipped:nil];
        NSString *scanned = nil;
        NSMutableSet *setOfLabels = [NSMutableSet setWithCapacity:10];
        NSString *scanFormat;
        
        scanFormat = [@"\\label{" stringByAppendingString:hint];
        
        while(![labelScanner isAtEnd]){
            [labelScanner scanUpToString:scanFormat intoString:nil]; // scan for strings with \label{hint in them
            [labelScanner scanString:@"\\label{" intoString:nil];    // scan away the \label{
            [labelScanner scanUpToString:@"}" intoString:&scanned];  // scan up to the next brace
            if(scanned != nil) [setOfLabels addObject:[scanned stringByAppendingString:COMPLETIONSTRING]]; // add it to the set
        }
      //  [labelScanner release];
        // return the set as an array, sorted alphabetically
        [returnArray setArray:[[setOfLabels allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]]; 
        *idx = BDIndexOfItemInArrayWithPrefix(returnArray, hint);
    } else {
        // return the spellchecker's guesses
        
    // Comment by Koch on 6/6/2013 When the above code was written (I think by Adam Maxwell), the Mac probably got its list
    // of completions from the spell checker. But modern versions of NSTextView are smarter and also find completions from
        // the surrounding text, putting these at the top of the list. So instead of asking the spell checker, we just
        // call super to provide the list
        
       //  returnArray = (NSMutableArray *)[[NSSpellChecker sharedSpellChecker] completionsForPartialWordRange:charRange inString:s language:nil inSpellDocumentWithTag:[self spellCheckerDocumentTag]];
        // *idx = BDIndexOfItemInArrayWithPrefix(returnArray, [s substringWithRange:charRange]);
        
        return  [super completionsForPartialWordRange: charRange indexOfSelectedItem: idx];
    }
	return returnArray;
}

// for legacy reasons, rangeForUserCompletion gives us an incorrect range for replacement; since it's compatible with searching and I don't feel like changing all the range code, we'll fix it up here
- (void)fixRange:(NSRange *)range{    
    NSString *string = [self string];
    
    NSRange selRange = [self selectedRange];
    NSUInteger minLoc = ( (selRange.location > 100) ? 100 : selRange.location);
    NSRange safeRange = NSMakeRange(selRange.location - minLoc, minLoc);
    
    NSRange braceRange = [string rangeOfString:@"{" options:NSBackwardsSearch | NSLiteralSearch range:safeRange]; // look for an opening brace
    NSRange commaRange = [string rangeOfString:@"," options:NSBackwardsSearch | NSLiteralSearch range:safeRange]; // look for a comma
    NSUInteger maxLoc = [[self string] length];
    
    if(braceRange.location != NSNotFound && braceRange.location < range->location){
        // we found the brace, which must exist if we're here; if not, we won't adjust anything, though
        if(commaRange.location != NSNotFound && commaRange.location > braceRange.location)
            range->location = MIN(commaRange.location + 1, maxLoc);
        else
            range->location = MIN(braceRange.location + 1, maxLoc);
    }
}

// finish off the completion, inserting just the cite key
- (void)insertCompletion:(NSString *)word forPartialWordRange:(NSRange)charRange movement:(NSInteger)movement isFinal:(BOOL)flag {
    
    if(isCompletingTeX || [self refLabelRange].location != NSNotFound)
        [self fixRange:&charRange];
    
	if (flag == YES && ([word rangeOfString:COMPLETIONSTRING].location != NSNotFound)) {
        // this is one of our suggestions, so we need to trim it
        // strip the comment for this, this assumes cite keys can't have spaces in them
        
        // Antti Knowles, antti.knowles@unige.ch, noticed the restriction that no spaces be in cite keys; to fix it, he added the option parameter
        // to the existing code in the line below. This turned out to be a bad idea, and the fix was removed in 3.87. The Bibtex documentation
        // says that spaces are not allowed in citation keys.
        // NSRange firstSpace = [word rangeOfString:@" " options:NSBackwardsSearch];
        NSRange firstSpace = [word rangeOfString:@" "];
		word = [word substringToIndex:firstSpace.location];
	}
    [super insertCompletion:word forPartialWordRange:charRange movement:movement isFinal:flag];
}

#pragma mark -
// end Adam Maxwell addition

/*
- (void)setDocument: (TSDocument *)doc
{

	self.document = doc;
}
*/

// Beginning of the code added by Soheil Hassas Yeganeh
- (void) autoComplete:(NSMenuItem *)theMenu
{
	NSDictionary *dictionary = [theMenu representedObject];
	NSNumber *selectedLocationObj = [dictionary valueForKey:@"sloc"];
	NSNumber *replaceLocationObj = [dictionary valueForKey:@"rloc"];
	NSInteger selectedLocation = [selectedLocationObj integerValue];
	NSInteger replaceLocationLocal = [replaceLocationObj integerValue];
	NSString *originalStringNew = [dictionary valueForKey:@"originalString"];
	NSString *newString = [theMenu title];
	NSRange replaceRange;
	replaceRange.location = replaceLocationLocal;
	replaceRange.length = selectedLocation-replaceLocationLocal;
	
	
	[self replaceCharactersInRange:replaceRange withString:	newString];
	// register undo
	if (self.document)
		[self.document registerUndoWithString:originalStringNew location:replaceLocationLocal
								   length:[newString length]
									  key:NSLocalizedString(@"Completion", @"Completion")];
	//[self registerUndoWithString:originalStringNew location:replaceLocationLocal
	//		length:[newString length]
	//		key:NSLocalizedString(@"Completion", @"Completion")];
	// clean up
	NSInteger from, to;
	NSRange insRange;
	static NSUInteger completionTextLocation = NSNotFound; // location of insertion point
	if (self.document) {
		from =replaceLocationLocal;
		to = from + [newString length];
		[self.document fixColor:from :to];
		[self.document setupTags];
     
	}
	// currentStringNew = [newString retain];
	// flash the new string
	[self setSelectedRange: NSMakeRange(replaceLocationLocal, [newString length])];
	[self display];
	NSDate *myDate = [NSDate date];
	while ([myDate timeIntervalSinceNow] > - 0.050) ;
	insRange = [newString rangeOfString:@"#INS#" options:0];
	// set the insertion point
	if (insRange.location != NSNotFound) // position of #INS#
		completionTextLocation = replaceLocationLocal+insRange.location;
	else{
		completionTextLocation = replaceLocationLocal+[newString length];
		[self setSelectedRange: NSMakeRange(completionTextLocation,5)];
	}
}
// End of the code added by Soheil Hassas Yeganeh


// It is easiest for MyPDFKitView to set its background color directly, since this is done within its draw routine.
// All other colors for a given document are reset in an NSDocument routine after being triggered by this
// TSTextView method. Only textView1 is allowed to trigger a recoloring.

- (id) viewDidChangeEffectiveAppearance {
    
    if (self != self.document.textView1)
        return NULL;
    

#ifdef MOJAVEORHIGHER
    if ((atLeastMojave) && ( self.effectiveAppearance.name == NSAppearanceNameDarkAqua))
    {
        [self.document changeColors: YES];
        // next two lines are key
// changed by Terada (from this line)
        [self.document.myPDFKitView updateDarkModeInversion];
        [self.document.myPDFKitView2 updateDarkModeInversion];
// changed by Terada (until this line)
      //  [self.document.myPDFKitView updateDarkModeInversion];
      //  [self.document.myPDFKitView2 updateDarkModeInversion];
        // [self.document changeColors: NO];
        [[TSLaTeXPanelController sharedInstance] setIconTemplate:YES];
    }
    else
#endif
    {
        [self.document changeColors: NO];
        // bext two lines are key
// changed by Terada (from this line)
        [self.document.myPDFKitView updateDarkModeInversion];
        [self.document.myPDFKitView2 updateDarkModeInversion];
// changed by Terada (until this line)
        // [self.document.myPDFKitView updateDarkModeInversion];
        // [self.document.myPDFKitView2 updateDarkModeInversion];
        [[TSLaTeXPanelController sharedInstance] setIconTemplate:NO];
    }
    
    return NULL;
    
}
    

// Command Completion!!

// mitsu 1.29 (P)

// Trap "keyDown:" for command completion:
// most of command completion function is concentrated here.
// two types of completions are activated on escape or g_commandCompletionChar:
// (1) ordinary: staring from the insertion point search backward for word boundary,
// which are defined by space, tab, linefeed, period, comma, colon, semicolon, {. }, (, ),
// and TeX character.  the string up to the boundary (TeX character and "{" are inclusive
// and others are not) is compared with the completion list.  the line whose beginning
// matches with the string will be inserted.  further escape(g_commandCompletionChar)
// will cycle through the candidates.  it cycles backward with shift key.
// special treatments: in the candiate,
//     #RET# will be replaced by linefeed (new line) **** 2011/03/05 preserve proper indent (HS) **** Copied from Alvise Trevisan; preserve tabs code
//     #INS# will be removed and the insertion point will be placed there
//     A second #INS# will be removed and text between the two will be selected (Change made by (HS))
//     if there is ":=", the string after it (the first one) will be inserted
// (2) LaTeX special: if the insertion point is right after "\begin{...}"
// where ... contains no word boundary characters, then "\end{...}" together with
// linefeeds is completed, and the insertion point will be placed after "\begin{...}".
// these two types can be combined:  if after type (1) completion the situation matches
// with type (2) then the next candidate will be type (2).
// you only need to supply g_commandCompletionChar(unichar) and g_commandCompletionList
// (a string which starts and ends with line feeds).
// so the code can be reused in other applications???

/* OLD VERSION */ 

// A command the input method leaves for Escape or Tab during composition is dropped
// (TSCompletionKeys.h).
- (void)doCommandBySelector:(SEL)selector
{
    if (TSCompletionKeyComposingView == self) return;
    [super doCommandBySelector:selector];
}

// Escape and Tab during composition go to the input method (TSCompletionKeys.h); any
// other key is handled by handleKeyDown:, with its commands kept even while an outer
// key is still being delivered to this view.
- (void)keyDown:(NSEvent *)theEvent
{
    // During composition, Escape and Tab with any modifier belong to the input method.
    if ([self hasMarkedText] && TSIsCompletionFamilyKey(theEvent)) {
        TSDeliverCompletionKeyToInputMethod(self, ^{ [super keyDown: theEvent]; });
        return;
    }
    TSHandleKeyOutsideComposition(self, ^{ [self handleKeyDown: theEvent]; });
}

- (void)handleKeyDown:(NSEvent *)theEvent
{
    
    // The following is from Antti Knowles, antti.knowles@unige.ch
    // If the user uses synctex from pdf to text, the selection is yellow. If additional selectios are made from the keyboard,
    // they are also in yellow until the cursor converts them back to selection color. This code fixes the problem
    
    if ([_document textSelectionYellow])
        [_document endReverseSyncSelection];
    
   
	
	// FIXME: Using static variables like this is *EVIL*
	// It will simply not work correctly when using more than one window/view (which we frequently do)!
	// TODO: Convert all of these static stack variables to member variables.
	
	// static BOOL wasCompleted = NO; // was completed on last keyDown
	// static BOOL latexSpecial = NO; // was last time LaTeX Special?  \begin{...}
	// static NSString *originalString = nil; // string before completion, starts at replaceLocation
	// static NSString *currentString = nil; // completed string
	// static NSUInteger replaceLocation = NSNotFound; // completion started here
	// static NSUInteger completionListLocation = 0; // location to start search in the list
	// static NSUInteger textLocation = NSNotFound; // location of insertion point
	BOOL foundCandidate;
	NSString *textString, *foundString, *latexString = 0;
	NSMutableString *indentString = [NSMutableString stringWithString:@""]; // Alvise Trevisan; preserve tabs code
	NSMutableString *newString;
	NSUInteger selectedLocation, currentLength, from, to;
	NSRange foundRange, searchRange, spaceRange, insRange, replaceRange;
	// Start Changed by (HS) - define ins2Range, selectlength
	NSRange ins2Range;
	NSUInteger selectlength = 0;
	NSMutableString *indentRETString = [NSMutableString stringWithString:@"\n"]; // **** 2011/03/05 preserve proper indent (HS) **** Copied from Alvise Trevisan; preserve tabs code
	// End Changed by (HS) - define ins2Range, selectlength,
    NSMutableString *TABString = [NSMutableString stringWithString:@"\t"];
	NSCharacterSet *charSet;
    NSString *selectedString, *aString, *replacementString;
    BOOL boolResult;
	unichar c;
    

    // if character is $, {, (, [ and control is down and there is a selection, then enclose the selection in appropriate brackets
    // and return. Not while text is being composed: the brackets are part of the composition then.
    
    if ((self.selectedRange.length > 2) && editorCanAddBrackets && ![self hasMarkedText])
    { if ([[theEvent characters] isEqualToString: @"["])
        {
            selectedString = [[self string] substringWithRange:self.selectedRange];
            aString = @"[";
            replacementString =[[aString stringByAppendingString:selectedString] stringByAppendingString: @"]"];
            boolResult = [self shouldChangeTextInRange: self.selectedRange replacementString: replacementString];
            if (boolResult) {
                [self replaceCharactersInRange: self.selectedRange withString: replacementString];
                [self didChangeText];
            }
            return;
        }
    else if ([[theEvent characters] isEqualToString: @"{"])
        {
            selectedString = [[self string] substringWithRange:self.selectedRange];
            aString = @"{";
            replacementString =[[aString stringByAppendingString:selectedString] stringByAppendingString: @"}"];
            boolResult = [self shouldChangeTextInRange: self.selectedRange replacementString: replacementString];
            if (boolResult) {
                [self replaceCharactersInRange: self.selectedRange withString: replacementString];
                [self didChangeText];
            }
            return;
        }
    else if ([[theEvent characters] isEqualToString: @"("])
        {
            selectedString = [[self string] substringWithRange:self.selectedRange];
            aString = @"(";
            replacementString =[[aString stringByAppendingString:selectedString] stringByAppendingString: @")"];
            boolResult = [self shouldChangeTextInRange: self.selectedRange replacementString: replacementString];
            if (boolResult) {
                [self replaceCharactersInRange: self.selectedRange withString: replacementString];
                [self didChangeText];
            }
            return;
        }
    else if ([[theEvent characters] isEqualToString: @"$"])
        {
            selectedString = [[self string] substringWithRange:self.selectedRange];
            aString = @"$";
            replacementString =[[aString stringByAppendingString:selectedString] stringByAppendingString: @"$"];
            boolResult = [self shouldChangeTextInRange: self.selectedRange replacementString: replacementString];
            if (boolResult) {
                [self replaceCharactersInRange: self.selectedRange withString: replacementString];
                [self didChangeText];
            }
            return;
        }
    }
    
	if (TSIsCompletionTrigger(theEvent, g_commandCompletionChar) &&
		[SUD boolForKey: CommandCompletionAlternateMarkShortcutKey] &&
		(([theEvent modifierFlags] & NSEventModifierFlagOption) != 0))
			{
 				[self.document doNextBullet:self];
				return;
			}
		
	else if (TSIsCompletionTrigger(theEvent, g_commandCompletionChar) &&
		[SUD boolForKey: CommandCompletionAlternateMarkShortcutKey] &&
		(([theEvent modifierFlags] & NSEventModifierFlagControl) != 0))
			{
 				[self.document doPreviousBullet:self];
				return;
			}

	else if (TSIsCompletionTrigger(theEvent, g_commandCompletionChar) &&
		(([theEvent modifierFlags] & NSEventModifierFlagOption) == 0) &&
		![self hasMarkedText] && g_commandCompletionList)

	  //  if ([TSCompletionTypedKey(theEvent) isEqualToString: g_commandCompletionChar] && (![self hasMarkedText]) && g_commandCompletionList)
	{
        textString = [self string]; // this will change during operations (such as undo)
		selectedLocation = [self selectedRange].location;
		// check for LaTeX \begin{...}
		if (selectedLocation > 0 && [textString characterAtIndex: selectedLocation-1] == '}'
					&& !latexSpecial)
		{
			charSet = [NSCharacterSet characterSetWithCharactersInString:
                       [NSString stringWithFormat: @"\n \t.,:;{}()%C", (unichar)g_texChar]]; //should be global?
			foundRange = [textString rangeOfCharacterFromSet:charSet
						options:NSBackwardsSearch range:NSMakeRange(0,selectedLocation-1)];
			if (foundRange.location != NSNotFound  &&  foundRange.location >= 6  &&
				[textString characterAtIndex: foundRange.location-6] == g_texChar  &&
				[[textString substringWithRange: NSMakeRange(foundRange.location-5, 6)]
															isEqualToString: @"begin{"])
			{
				latexSpecial = YES;
				latexString = [textString substringWithRange:
							NSMakeRange(foundRange.location, selectedLocation-foundRange.location)];
				
				// Alvise Trevisan; preserve tabs code (begin addition)
				NSInteger indentSpace;
				NSInteger indentTab = [self.document textViewCountTabs:self andSpaces: &indentSpace];
				NSInteger n;
				
				for (n = 0; n < indentTab; ++ n)
					[indentString appendString:@"\t"];
				for (n = 0; n < indentSpace; ++ n)
					[indentString appendString:@" "];
				// Alvise Trevisan; preserve tabs code (end addition)
				
				// if (wasCompleted)
					//[self.currentString retain]; // extend life time
			}
		}
		else
            latexSpecial = NO;
 
		// if it was completed last time, revert to the uncompleted stage
		if (wasCompleted)
		{
 			currentLength = (self.currentString)?[self.currentString length]:0;
			// make sure that it was really completed last time
			// check: insertion point, string before insertion point, undo title
			if ( selectedLocation == textLocation &&
				[textString length]>= replaceLocation+currentLength && // this shouldn't be necessary
				[[textString substringWithRange:
						NSMakeRange(replaceLocation, currentLength)]
						isEqualToString: self.currentString] &&
				[[[self undoManager] undoActionName] isEqualToString:
						NSLocalizedString(@"Completion", @"Completion")])
			{
                // revert the completion:
				// by doing this, even after showing several completion candidates
				// you can get back to the uncompleted string by one undo.
				[[self undoManager] undo];
				selectedLocation = [self selectedRange].location;
				if (selectedLocation >= replaceLocation &&
					[[textString substringWithRange:
						NSMakeRange(replaceLocation, selectedLocation-replaceLocation)]
						isEqualToString: self.originalString]) // still checking
				{
					// this is supposed to happen
					if (completionListLocation == NSNotFound)
					{	// this happens if last one was LaTeX Special without previous completion
						// [self.originalString release];
						// [self.currentString release];
						wasCompleted = NO;
						[super keyDown: theEvent];
						return; // no other completion is possible
					}
				} else { // this shouldn't happen
					[[self undoManager] redo];
					selectedLocation = [self selectedRange].location;
					// [self.originalString release];
					wasCompleted = NO;
				}
			} else { // probably there were other operations such as cut/paste/Macros which changed text
				// [self.originalString release];
				wasCompleted = NO;
			}
			// [self.currentString release];
		}
        
        
  

		if (!wasCompleted && !latexSpecial) {
			// determine the word to complete--search for word boundary
			charSet = [NSCharacterSet characterSetWithCharactersInString:
                       [NSString stringWithFormat: @"\n \t.,:;{}()%C", (unichar)g_texChar]];
			foundRange = [textString rangeOfCharacterFromSet:charSet
						options:NSBackwardsSearch range:NSMakeRange(0,selectedLocation)];
			if (foundRange.location != NSNotFound) {
				if (foundRange.location + 1 == selectedLocation)
				{ [super keyDown: theEvent];
					return;} // no string to match
				c = [textString characterAtIndex: foundRange.location];
				if (c == g_texChar || c == '{') // special characters
					replaceLocation = foundRange.location; // include these characters for search
				else
					replaceLocation = foundRange.location + 1;
			} else {
				if (selectedLocation == 0)
				{
					[super keyDown: theEvent];
					return; // no string to match
				}
				replaceLocation = 0; // start from the beginning
			}
			self.originalString = [textString substringWithRange:
            NSMakeRange(replaceLocation, selectedLocation-replaceLocation)];
			// [self.originalString retain];
			completionListLocation = 0;
		}

		// try to find a completion candidate
		if (!latexSpecial) { // ordinary case -- find from the list
			while (YES) { // look for a candidate which is not equal to originalString
// (HS) modification to reverse search 2014/05/11
/* original code
                if (([theEvent modifierFlags] & NSEventModifierFlagShift) && wasCompleted) {
					// backward
					searchRange.location = 0;
					searchRange.length = completionListLocation-1;
				} else {
					// forward
					searchRange.location = completionListLocation;
					searchRange.length = [g_commandCompletionList length] - completionListLocation;
				}
				// search the string in the completion list
				foundRange = [g_commandCompletionList rangeOfString:
						[@"\n" stringByAppendingString: self.originalString]
						options: (([theEvent modifierFlags] & NSEventModifierFlagShift)?NSBackwardsSearch:0)
						range: searchRange];
*/
                if (!([theEvent modifierFlags] & NSEventModifierFlagShift) && wasCompleted) {
					// backward
					searchRange.location = 0;
					searchRange.length = completionListLocation-1;
				} else {
					// forward
					searchRange.location = completionListLocation;
					searchRange.length = [g_commandCompletionList length] - completionListLocation;
				}
				// search the string in the completion list
				foundRange = [g_commandCompletionList rangeOfString:
                        [@"\n" stringByAppendingString: self.originalString]
                        options: (!(([theEvent modifierFlags] & NSEventModifierFlagShift))?NSBackwardsSearch:0)
                        range: searchRange];
// End of modification to reverse search
				if (foundRange.location == NSNotFound) { // a completion candidate was not found
					foundCandidate = NO;
					break;
				} else { // found a completion candidate-- create replacement string
					foundCandidate = YES;
					// get the whole line
					foundRange.location ++; // eliminate first LF
					foundRange.length--;
					foundRange = [g_commandCompletionList lineRangeForRange: foundRange];
					foundRange.length--; // eliminate last LF
					foundString = [g_commandCompletionList substringWithRange: foundRange];
					completionListLocation = foundRange.location; // remember this location
					// check if there is ":="
					spaceRange = [foundString rangeOfString: @":="
								options: 0 range: NSMakeRange(0, [foundString length])];
					if (spaceRange.location != NSNotFound) {
						spaceRange.location += 2;
						spaceRange.length = [foundString length]-spaceRange.location;
						foundString = [foundString substringWithRange: spaceRange]; //string after first space
					}
					newString = [NSMutableString stringWithString: foundString];
					// replace #RET# by linefeed -- this could be tab -> \n
					// **** 2011/03/05 preserve proper indent (HS) **** Copied from Alvise Trevisan; preserve tabs code
					NSInteger indentSpace;
					NSInteger indentTab = [self.document textViewCountTabs:self andSpaces: &indentSpace];
					NSInteger n;
					for (n = 0; n < indentTab; ++ n)
					    [indentRETString appendString:@"\t"];
					for (n = 0; n < indentSpace; ++ n)
					    [indentRETString appendString:@" "];
					[newString replaceOccurrencesOfString: @"#RET#" withString: indentRETString
								      options: 0 range: NSMakeRange(0, [newString length])];
                    [newString replaceOccurrencesOfString: @"#T#" withString: TABString
                                                  options: 0 range: NSMakeRange(0, [newString length])];
					//[newString replaceOccurrencesOfString: @"#RET#" withString: @"\n"
					//			  options: 0 range: NSMakeRange(0, [newString length])];
					// **** 2011/03/05 preserve proper indent (HS) **** Copied from Alvise Trevisan; preserve tabs code
					// Substitute #PASTE# with the text on the clipboard
					[newString replacePasteMarkersWithClipboardText];
					// search for #INS#
					insRange = [newString rangeOfString:@"#INS#" options:0];
					// Start Changed by (HS) - find second #INS#, remove if it's there and 
					// set selection length. NOTE: selectlength inited to 0 so ok if not found.
					//if (insRange.location != NSNotFound)
					//	[newString replaceCharactersInRange:insRange withString:@""];
					if (insRange.location != NSNotFound) {
						[newString replaceCharactersInRange:insRange withString:@""];
						ins2Range = [newString rangeOfString:@"#INS#" options:0];
						if (ins2Range.location != NSNotFound) {
						    [newString replaceCharactersInRange:ins2Range withString:@""];
						    selectlength = ins2Range.location - insRange.location;
						}
					}
					// End Changed by (HS) - find second #INS# if it's there and set selection length
					// Filtering for Japanese
					//if (shouldFilter == filterMacJ)//we use current encoding, so this isn't necessary
					//	newString = filterBackslashToYen(newString);
					if (![newString isEqualToString: self.originalString])
						break;		// continue search if newString is equal to self.originalString
				}
			}
		} else { // LaTeX Special -- just add \end and copy of {...}
			foundCandidate = YES;
			if (!wasCompleted) {
				self.originalString = @"" ;
				replaceLocation = selectedLocation;
				// newString = [NSMutableString stringWithFormat: @"\n%Cend%@\n",
				//					g_texChar, latexString];
				newString = [NSMutableString stringWithFormat: @"\n%@%Cend%@\n",
                             indentString, (unichar)g_texChar, latexString]; // Alvise Trevisan; preserve tabs code (revision of previous lines)
				insRange.location = 0;
				completionListLocation = NSNotFound; // just to remember that it wasn't completed
			} else {
				// reuse the current string
				// newString = [NSMutableString stringWithFormat: @"%@\n%Cend%@\n",
				//					currentString, g_texChar, latexString];
				newString = [NSMutableString stringWithFormat: @"%@\n%@%Cend%@\n",
                             self.currentString, indentString, (unichar)g_texChar, latexString];  // Alvise Trevisan; preserve tabs code (revision of previous lines)
				insRange.location = [self.currentString length];
				// [self.currentString release];
			}
		}

		if (foundCandidate) { // found a completion candidate
			// replace the text
			replaceRange.location = replaceLocation;
			replaceRange.length = selectedLocation-replaceLocation;

			[self replaceCharactersInRange:replaceRange withString: newString];
			// register undo
			if (self.document)
				[self.document registerUndoWithString:self.originalString location:replaceLocation
					length:[newString length]
					key:NSLocalizedString(@"Completion", @"Completion")];
			//[self registerUndoWithString:self.originalString location:replaceLocation
			//		length:[newString length]
			//		key:NSLocalizedString(@"Completion", @"Completion")];
			// clean up
			if (self.document) {
				from = replaceLocation;
				to = from + [newString length];
				[self.document fixColor:from :to];
    			[self.document setupTags];
                
			}
			self.currentString = newString;
			wasCompleted = YES;
			// flash the new string
			[self setSelectedRange: NSMakeRange(replaceLocation, [newString length])];
			[self display];
			NSDate *myDate = [NSDate date];
			while ([myDate timeIntervalSinceNow] > - 0.050) ;
			// set the insertion point
			if (insRange.location != NSNotFound) // position of #INS#
				textLocation = replaceLocation+insRange.location;
			else
				textLocation = replaceLocation+[newString length];
			// Start changed by (HS) - set selection length as well as insertion point
			// NOTE: selectlength inited to 0 so it's already correct if we get here
			//[self setSelectedRange: NSMakeRange(textLocation,0)];
			[self setSelectedRange: NSMakeRange(textLocation,selectlength)];
			[self scrollRangeToVisible: NSMakeRange(textLocation,selectlength)]; // Force into view (7/25/06) (HS)
			// End changed by (HS) - set selection length as well as insertion point
		}
		else // candidate was not found
		{
			self.originalString = self.currentString = nil;
			if (! wasCompleted)
				[super keyDown: theEvent];
			wasCompleted = NO;
			//NSLog(@"called super");
		}
		return;
	} else if (wasCompleted) { // we are not doing the completion
		// [self.originalString release];
		// [self.currentString release];
		self.originalString = self.currentString = nil;
		wasCompleted = NO;
		// return; //Herb Suggested Error Here		
	}

	[super keyDown: theEvent];
}


/* NEW VERSION 
- (void)keyDown:(NSEvent *)theEvent
{
	// FIXME: Using static variables like this is *EVIL*
	// It will simply not work correctly when using more than one window/view (which we frequently do)!
	// TODO: Convert all of these static stack variables to member variables.
	
	
	
	static BOOL wasCompleted = NO; // was completed on last keyDown
	static BOOL latexSpecial = NO; // was last time LaTeX Special?  \begin{...}
	static NSString *originalString = nil; // string before completion, starts at replaceLocation
	static NSString *currentString = nil; // completed string
	static unsigned replaceLocation = NSNotFound; // completion started here
	static unsigned int completionListLocation = 0; // location to start search in the list
	static unsigned textLocation = NSNotFound; // location of insertion point
	BOOL foundCandidate;
	NSString *textString, *foundString, *latexString = 0;
	NSMutableString *newString;
	unsigned selectedLocation, currentLength, from, to;
	NSRange foundRange, searchRange, spaceRange, insRange, replaceRange;
	NSCharacterSet *charSet;
	unichar c;
	
	if ([[theEvent characters] isEqualToString: g_commandCompletionChar] &&
		(([theEvent modifierFlags] & NSEventModifierFlagOption) == 0) &&
		![self hasMarkedText] && g_commandCompletionList)
		
		//  if ([[theEvent characters] isEqualToString: g_commandCompletionChar] && (![self hasMarkedText]) && g_commandCompletionList)
	{
		textString = [self string]; // this will change during operations (such as undo)
		selectedLocation = [self selectedRange].location;
		// check for LaTeX \begin{...}
		if (selectedLocation > 0 && [textString characterAtIndex: selectedLocation-1] == '}'
			&& !latexSpecial)
		{
			charSet = [NSCharacterSet characterSetWithCharactersInString:
					   [NSString stringWithFormat: @"\n \t.,:;{}()%C", g_texChar]]; //should be global?
			foundRange = [textString rangeOfCharacterFromSet:charSet
													 options:NSBackwardsSearch range:NSMakeRange(0,selectedLocation-1)];
			if (foundRange.location != NSNotFound  &&  foundRange.location >= 6  &&
				[textString characterAtIndex: foundRange.location-6] == g_texChar  &&
				[[textString substringWithRange: NSMakeRange(foundRange.location-5, 6)]
				 isEqualToString: @"begin{"])
			{
				latexSpecial = YES;
				latexString = [textString substringWithRange:
							   NSMakeRange(foundRange.location, selectedLocation-foundRange.location)];
				if (wasCompleted)
					[currentString retain]; // extend life time
			}
		}
		else
			latexSpecial = NO;
		
		// if it was completed last time, revert to the uncompleted stage
		if (wasCompleted)
		{
			currentLength = (currentString)?[currentString length]:0;
			// make sure that it was really completed last time
			// check: insertion point, string before insertion point, undo title
			if ( selectedLocation == textLocation &&
				[textString length]>= replaceLocation+currentLength && // this shouldn't be necessary
				[[textString substringWithRange:
				  NSMakeRange(replaceLocation, currentLength)]
				 isEqualToString: currentString] &&
				[[[self undoManager] undoActionName] isEqualToString:
				 NSLocalizedString(@"Completion", @"Completion")])
			{
				// revert the completion:
				// by doing this, even after showing several completion candidates
				// you can get back to the uncompleted string by one undo.
				[[self undoManager] undo];
				selectedLocation = [self selectedRange].location;
				if (selectedLocation >= replaceLocation &&
					[[textString substringWithRange:
					  NSMakeRange(replaceLocation, selectedLocation-replaceLocation)]
					 isEqualToString: originalString]) // still checking
				{
					// this is supposed to happen
					if (completionListLocation == NSNotFound)
					{	// this happens if last one was LaTeX Special without previous completion
						[originalString release];
						[currentString release];
						wasCompleted = NO;
						return; // no other completion is possible
					}
				} else { // this shouldn't happen
					[[self undoManager] redo];
					selectedLocation = [self selectedRange].location;
					[originalString release];
					wasCompleted = NO;
				}
			} else { // probably there were other operations such as cut/paste/Macros which changed text
				[originalString release];
				wasCompleted = NO;
			}
			[currentString release];
		}
		
		if (!wasCompleted && !latexSpecial) {
			// determine the word to complete--search for word boundary
			charSet = [NSCharacterSet characterSetWithCharactersInString:
					   [NSString stringWithFormat: @"\n \t.,:;{}()%C", g_texChar]];
			foundRange = [textString rangeOfCharacterFromSet:charSet
													 options:NSBackwardsSearch range:NSMakeRange(0,selectedLocation)];
			if (foundRange.location != NSNotFound) {
				if (foundRange.location + 1 == selectedLocation)
					return; // no string to match
				c = [textString characterAtIndex: foundRange.location];
				if (c == g_texChar || c == '{') // special characters
					replaceLocation = foundRange.location; // include these characters for search
				else
					replaceLocation = foundRange.location + 1;
			} else {
				if (selectedLocation == 0)
					return; // no string to match
				replaceLocation = 0; // start from the beginning
			}
			originalString = [textString substringWithRange:
							  NSMakeRange(replaceLocation, selectedLocation-replaceLocation)];
			[originalString retain];
			completionListLocation = 0;
		}
		
		// try to find a completion candidate
		if (!latexSpecial) { // ordinary case -- find from the list
			searchRange.location = 0;
			searchRange.length = [g_commandCompletionList length];		
			NSMutableArray *completionList = [NSMutableArray array];
			
			while (YES) { // look for a candidate which is not equal to originalString
				//				if ([theEvent modifierFlags] && wasCompleted) {
				//					// backward
				//					searchRange.location = 0;
				//					searchRange.length = completionListLocation-1;
				//				} else {
				//					// forward
				//					searchRange.location = completionListLocation;
				//					searchRange.length = [g_commandCompletionList length] - completionListLocation;
				//				}
				
				// search the string in the completion list
				foundRange = [g_commandCompletionList rangeOfString: [@"\n" stringByAppendingString: originalString]
															options: 0  range: searchRange];
				
				if (foundRange.location == NSNotFound) { // a completion candidate was not found
					break;
				} else { // found a completion candidate-- create replacement string
					// get the whole line
					foundRange.location++; // eliminate first LF
					foundRange.length--;
					foundRange = [g_commandCompletionList lineRangeForRange: foundRange];
					foundRange.length--; // eliminate last LF
					foundString = [g_commandCompletionList substringWithRange: foundRange];
					completionListLocation = foundRange.location; // remember this location
					// check if there is ":="
					spaceRange = [foundString rangeOfString: @":="
													options: 0 range: NSMakeRange(0, [foundString length])];
					if (spaceRange.location != NSNotFound) {
						spaceRange.location += 2;
						spaceRange.length = [foundString length]-spaceRange.location;
						foundString = [foundString substringWithRange: spaceRange]; //string after first space
					}
					newString = [NSMutableString stringWithString: foundString];
					// replace #RET# by linefeed -- this could be tab -> \n
					[newString replaceOccurrencesOfString: @"#RET#" withString: @"\n"
												  options: 0 range: NSMakeRange(0, [newString length])];
					// search for #INS#
					insRange = [newString rangeOfString:@"#INS#" options:0];
					if (insRange.location != NSNotFound)
						[newString replaceCharactersInRange:insRange withString:@""];
					[completionList addObject:newString];
				}
				searchRange.location = foundRange.location + foundRange.length;
				searchRange.length = [g_commandCompletionList length] - searchRange.location;		
			}
			unsigned rectCount = 0;
			NSRange myRange= NSMakeRange(replaceLocation, selectedLocation-replaceLocation);
			NSRectArray selectedPositionRect = [[self layoutManager] rectArrayForCharacterRange:myRange withinSelectedCharacterRange:myRange inTextContainer:[self textContainer] rectCount:&rectCount];
			if(rectCount != 0){
				NSRect rectangle = selectedPositionRect[0];
				NSPoint pointLoc = {rectangle.origin.x + [[NSFont systemFontOfSize:[NSFont smallSystemFontSize]] boundingRectForFont].size.width * (selectedLocation - replaceLocation - 1), rectangle.origin.y + [[self font] boundingRectForFont].size.height};
				
				pointLoc = [self convertPoint:pointLoc fromView:nil];
				
				NSEvent* myEvent = [NSEvent keyEventWithType:[theEvent type] 
													location:pointLoc modifierFlags:[theEvent modifierFlags] timestamp:[theEvent timestamp] windowNumber:[theEvent windowNumber]
													 context:[theEvent context] characters:[theEvent characters] charactersIgnoringModifiers:[theEvent charactersIgnoringModifiers] 
												   isARepeat:[theEvent isARepeat] keyCode:[theEvent keyCode]];
				
				NSMenu *theMenu = [[[NSMenu alloc] initWithTitle:@"Contextual Menu"] autorelease];
				
				NSArray *keys = [NSArray arrayWithObjects:@"sloc", @"rloc", @"originalString", nil];
				NSArray *objects = [NSArray arrayWithObjects:[NSNumber numberWithInt:selectedLocation], [NSNumber numberWithInt:replaceLocation], originalString, nil];
				NSDictionary *dictionary = [NSDictionary dictionaryWithObjects:objects forKeys:keys];
				int count = [completionList count];
				int i = 0;
				for (i = 0; i < count; i++) {
					NSMenuItem *item = [theMenu insertItemWithTitle:[completionList objectAtIndex:i] action:@selector(autoComplete:) keyEquivalent:@"" atIndex:0];
					[item setRepresentedObject:dictionary];
				}
				
				[NSMenu popUpContextMenu:theMenu withEvent:myEvent forView:self withFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
				
				//			[[NSHelpManager sharedHelpManager] setContextHelp:@"sss" forObject:self]; // r20s2
				
				
				
				//			NSHelpManager* help = [[[NSHelpManager alloc] view:self stringForToolTip:@"SSSS" point:pointLoc userData:nil] autorelease];
				//			[help showContextHelpForObject:[self textContainer] locationHint:pointLoc];
			}
			
		} else { // LaTeX Special -- just add \end and copy of {...}
			foundCandidate = YES;
			if (!wasCompleted) {
				originalString = [[NSString stringWithString: @""] retain];
				replaceLocation = selectedLocation;
				newString = [NSMutableString stringWithFormat: @"\n%Cend%@\n",
							 g_texChar, latexString];
				insRange.location = 0;
				completionListLocation = NSNotFound; // just to remember that it wasn't completed
			} else {
				// reuse the current string
				newString = [NSMutableString stringWithFormat: @"%@\n%Cend%@\n",
							 currentString, g_texChar, latexString];
				insRange.location = [currentString length];
				[currentString release];
			}
		}
		[originalString release];
		originalString = currentString = nil;
		wasCompleted = NO;
		return;
	} 
	[super keyDown: theEvent];
}

*/

- (void)registerForCommandCompletion: (id)sender
{
	NSString		*initialWord, *aWord, *completionPath, *backupPath;
	NSData 			*myData;

	if (!g_commandCompletionList)
		return;

	// get the word(s) to register
	initialWord = [[self string] substringWithRange: [self selectedRange]];
	aWord = [initialWord stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]];
	// Nothing to add (a selection of spaces only), or no list read.
	if ([aWord length] == 0 || [g_commandCompletionList length] == 0)
		return;

	// add to the list-- it will be ideal if one can check redundancy
	[g_commandCompletionList deleteCharactersInRange:NSMakeRange(0,1)]; // remove first LF
	[g_commandCompletionList appendString: aWord];
	if ([g_commandCompletionList characterAtIndex: [g_commandCompletionList length]-1] != '\n')
		[g_commandCompletionList appendString: @"\n"];

	completionPath = [[GlobalData sharedGlobalData].CommandCompletionPath stringByStandardizingPath];
	// back up old list
	backupPath = [completionPath stringByDeletingPathExtension];
	backupPath = [backupPath stringByAppendingString:@"~"];
	backupPath = [backupPath stringByAppendingPathExtension:@"txt"];
	NS_DURING
    [[NSFileManager defaultManager] removeItemAtPath:backupPath error:NULL];
    [[NSFileManager defaultManager] copyItemAtPath:completionPath toPath:backupPath error:NULL];
	NS_HANDLER
	NS_ENDHANDLER
	// save the new list to file
	//myData = [g_commandCompletionList dataUsingEncoding: NSUTF8StringEncoding]; // not used

	myData = [g_commandCompletionList dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];

	NS_DURING
		[myData writeToFile:completionPath atomically:YES];
	NS_HANDLER
	NS_ENDHANDLER

	[g_commandCompletionList insertString: @"\n" atIndex: 0];
}


// Undo and Redo do not reach a text that a Replace All of "Find in TeX Sources with the Same Root File" is replacing in (Issue #45, spec
// §2.5.1a). NSTextView does not answer them (the window does): only then does this view, which disables them.
- (BOOL)respondsToSelector:(SEL)selector
{
	if (selector == @selector(undo:) || selector == @selector(redo:))
		return [TSTeXRootReplaceGuard locksTextStorage:self.textStorage];
	return [super respondsToSelector:selector];
}

- (void)undo:(id)sender
{
	NSBeep();
}

- (void)redo:(id)sender
{
	NSBeep();
}

// Select All ends the mark of a reverse sync as a click or key does, also when the mark is on all the text already.
- (void)selectAll:(id)sender
{
	if ([self.document textSelectionYellow])
		[self.document endReverseSyncSelection];
	[super selectAll:sender];
}

- (BOOL)validateMenuItem:(NSMenuItem *)anItem
{

	if ([anItem action] == @selector(undo:) || [anItem action] == @selector(redo:))
		return NO;
	if ([anItem action] == @selector(registerForCommandCompletion:))
		return (g_canRegisterCommandCompletion && ([self selectedRange].length > 0));
	BOOL enabled;
	if ([self validateEditTextCommand:anItem enabled:&enabled])
		return enabled;
	if (TSStyledCopyAction([anItem action], NULL, NULL))
		return self.document != nil && TSStyledCopyCanCopy(self);
	TSAdvancedFindController *advancedFind = [self advancedFindController];
	if (advancedFind && ([anItem action] == @selector(performFindPanelAction:) || [anItem action] == @selector(performTextFinderAction:)))
		return [advancedFind validateFindMenuItem:anItem inTextView:self];
    
	return [super validateMenuItem: anItem];
}

#pragma mark ========Start of Line==========

// The selection after a move to the start of the line, as LineStartMove chooses (Settings › Editor › Typing). On
// the first line as shown of a line, the start of the line becomes the end of the spaces and tabs that begin it:
// with TSLineStartMoveIndentFirst if the start of the selection was after them; with TSLineStartMoveIndentToggle
// unless the start of the selection was just after them. Elsewhere, and on a line of spaces and tabs only, the
// move stays as AppKit made it: the following lines as shown of a wrapped line move to their own start.
// AppKit moves the start of the selection, and keeps its end when extending.
// before and after are the selection before and after AppKit's move; NSNotFound: nothing to change.
static NSUInteger TSIndentEndForLineStartMove(NSString *text, NSRange before, NSRange after, BOOL extending, TSLineStartMove move)
{
    if (move == TSLineStartMoveLineStart || NSMaxRange(before) > text.length || NSMaxRange(after) > text.length)
        return NSNotFound;
    NSUInteger origin = before.location;
    NSUInteger lineStart = 0, contentsEnd = 0;
    [text getLineStart:&lineStart end:NULL contentsEnd:&contentsEnd forRange:NSMakeRange(origin, 0)];
    NSRange expected = extending ? NSMakeRange(lineStart, NSMaxRange(before) - lineStart) : NSMakeRange(lineStart, 0);
    // AppKit stopped elsewhere: the start of the selection was on a following line as shown.
    if (!NSEqualRanges(after, expected))
        return NSNotFound;
    NSUInteger indentEnd = lineStart;
    while (indentEnd < contentsEnd) {
        unichar c = [text characterAtIndex:indentEnd];
        if (c != ' ' && c != '\t')
            break;
        indentEnd++;
    }
    // A line without an indent: AppKit's move is the move.
    if (indentEnd == lineStart)
        return NSNotFound;
    if (move == TSLineStartMoveIndentToggle)
        return (indentEnd < contentsEnd && origin != indentEnd) ? indentEnd : NSNotFound;
    // On a line of spaces and tabs only, the start of the selection is never after the indent.
    return (origin > indentEnd) ? indentEnd : NSNotFound;
}

void TSMoveToStartOfLine(NSTextView *textView, BOOL extending, void (NS_NOESCAPE ^moveAsAppKit)(void))
{
    NSArray<NSValue *> *beforeRanges = textView.selectedRanges;
    TSLineStartMove move = TSLineStartMoveInDefaults(SUD);
    if (move == TSLineStartMoveLineStart || beforeRanges.count != 1) {
        moveAsAppKit();
        return;
    }
    NSRange before = beforeRanges.firstObject.rangeValue;
    moveAsAppKit();
    NSArray<NSValue *> *afterRanges = textView.selectedRanges;
    if (afterRanges.count != 1)
        return;
    NSRange after = afterRanges.firstObject.rangeValue;
    NSUInteger indentEnd = TSIndentEndForLineStartMove(textView.string, before, after, extending, move);
    if (indentEnd == NSNotFound)
        return;
    if (!extending) {
        [textView setSelectedRange:NSMakeRange(indentEnd, 0)];
        [textView scrollRangeToVisible:NSMakeRange(indentEnd, 0)];
        return;
    }
    // The selection runs between its end and the end of the indent; with TSLineStartMoveIndentToggle the end may be
    // inside the indent. It is made with AppKit's moves where it can, so that Shift with an arrow key goes on from it.
    // When the selection was made from its end, AppKit moves its start: it is moved on over the indent, turning the
    // selection when it passes the end. Otherwise AppKit moves the end, which would go on down the text and scroll
    // it; the first step shows this. The selection is then made again from its end when that is inside the indent
    // (from the insertion point at the start of the line too), and set otherwise.
    NSUInteger end = NSMaxRange(after);
    NSRange wanted = (end >= indentEnd) ? NSMakeRange(indentEnd, end - indentEnd) : NSMakeRange(end, indentEnd - end);
    [textView moveForwardAndModifySelection:nil];
    if (NSMaxRange(textView.selectedRange) == end) {
        for (NSUInteger i = after.location + 1; i < indentEnd; i++)
            [textView moveForwardAndModifySelection:nil];
    } else if (end < indentEnd) {
        [textView setSelectedRange:NSMakeRange(end, 0)];
        for (NSUInteger i = end; i < indentEnd; i++)
            [textView moveForwardAndModifySelection:nil];
    }
    if (!NSEqualRanges(textView.selectedRange, wanted))
        [textView setSelectedRange:wanted];
}

- (void)moveToLeftEndOfLine:(id)sender
{
    TSMoveToStartOfLine(self, NO, ^{ [super moveToLeftEndOfLine:sender]; });
}

- (void)moveToLeftEndOfLineAndModifySelection:(id)sender
{
    TSMoveToStartOfLine(self, YES, ^{ [super moveToLeftEndOfLineAndModifySelection:sender]; });
}

- (void)moveToBeginningOfLine:(id)sender
{
    TSMoveToStartOfLine(self, NO, ^{ [super moveToBeginningOfLine:sender]; });
}

- (void)moveToBeginningOfLineAndModifySelection:(id)sender
{
    TSMoveToStartOfLine(self, YES, ^{ [super moveToBeginningOfLineAndModifySelection:sender]; });
}

#pragma mark ========Copy with Style==========

// The four commands of Edit › Copy with Style; the document finds the colors (TSStyledCopy).
- (void)copyWithStyleForAction:(SEL)action
{
	BOOL dark = NO, withBackground = NO;
	if (!TSStyledCopyAction(action, &dark, &withBackground) || !TSStyledCopyCanCopy(self) ||
		![self.document copyStyledSelectionOfTextView:self darkTheme:dark withBackground:withBackground])
		NSBeep();
}

- (IBAction)copyWithLightTheme:(id)sender { [self copyWithStyleForAction:_cmd]; }
- (IBAction)copyWithLightThemeAndBackground:(id)sender { [self copyWithStyleForAction:_cmd]; }
- (IBAction)copyWithDarkTheme:(id)sender { [self copyWithStyleForAction:_cmd]; }
- (IBAction)copyWithDarkThemeAndBackground:(id)sender { [self copyWithStyleForAction:_cmd]; }

#pragma mark ========Advanced Find Panel==========

// With the Advanced Find panel (FindMethod 3) the Find menu's actions go to it instead of NSTextView's find; the menu
// itself is not changed, so the setting takes effect without a restart.
- (nullable TSAdvancedFindController *)advancedFindController
{
	return TSAdvancedFindControllerForFindMethod();
}

- (void)performFindPanelAction:(id)sender
{
	TSAdvancedFindController *advancedFind = [self advancedFindController];
	if (advancedFind)
		[advancedFind performFindPanelAction:sender inTextView:self];
	else
		[super performFindPanelAction:sender];
}

- (void)performTextFinderAction:(id)sender
{
	TSAdvancedFindController *advancedFind = [self advancedFindController];
	if (advancedFind)
		[advancedFind performFindPanelAction:sender inTextView:self];
	else
		[super performTextFinderAction:sender];
}

#pragma mark ========Ruler==========

//mfwitten@mit.edu: delegate methods for rulers"
// Moving the right indent marker of the ruler sets the right indent of the whole
// text. Which marker was moved is told by what the move changed: AppKit gives
// the paragraphs being edited the style of the first of them with the moved
// value, and when the right indent (tailIndent) of that style has changed,
// every paragraph gets the new right indent. The drag of the marker is one
// event, so that one Undo takes back both changes. Moving another marker
// changes only what AppKit changes.
- (void)rulerView: (NSRulerView*)aRulerView didMoveMarker: (NSRulerMarker*)aMarker
{
    CGFloat tailIndent = [self tailIndentOfParagraphsBeingEdited];
    [super rulerView: aRulerView didMoveMarker: aMarker];
    CGFloat newTailIndent = [self tailIndentOfParagraphsBeingEdited];
    if (newTailIndent != tailIndent)
        [self setTailIndentOfAllParagraphs: newTailIndent];
}

// The right indent of the first paragraph a change of the ruler applies to.
// After the end of a text that ends with a line break, it is the right indent of
// the typing attributes; without a paragraph style there, AppKit starts from
// the style of the last paragraph, and so does this.
- (CGFloat)tailIndentOfParagraphsBeingEdited
{
    NSRange range = [self rangeForUserParagraphAttributeChange];
    NSTextStorage *storage = [self textStorage];
    NSUInteger length = [storage length];
    NSParagraphStyle *style = nil;
    if (range.location != NSNotFound && range.location < length)
        style = [storage attribute: NSParagraphStyleAttributeName atIndex: range.location effectiveRange: NULL];
    else {
        style = [self typingAttributes][NSParagraphStyleAttributeName];
        if (!style && length > 0)
            style = [storage attribute: NSParagraphStyleAttributeName atIndex: length - 1 effectiveRange: NULL];
    }
    return (style ?: [self defaultParagraphStyle] ?: [NSParagraphStyle defaultParagraphStyle]).tailIndent;
}

- (void)setTailIndentOfAllParagraphs: (CGFloat)tailIndent
{
    NSTextStorage *storage = [self textStorage];
    NSRange all = NSMakeRange(0, [storage length]);
    NSParagraphStyle *fallback = [self defaultParagraphStyle] ?: [NSParagraphStyle defaultParagraphStyle];
    __block BOOL needed = NO;
    [storage enumerateAttribute: NSParagraphStyleAttributeName inRange: all options: 0
                     usingBlock: ^(id value, NSRange range, BOOL *stop) {
        if (((NSParagraphStyle *)value ?: fallback).tailIndent != tailIndent) { needed = YES; *stop = YES; }
    }];
    if (!needed || ![self shouldChangeTextInRange: all replacementString: nil])
        return;
    [storage beginEditing];
    [storage enumerateAttribute: NSParagraphStyleAttributeName inRange: all options: 0
                     usingBlock: ^(id value, NSRange range, BOOL *stop) {
        NSMutableParagraphStyle *style = [((NSParagraphStyle *)value ?: fallback) mutableCopy];
        if (style.tailIndent == tailIndent)
            return;
        style.tailIndent = tailIndent;
        [storage addAttribute: NSParagraphStyleAttributeName value: style range: range];
    }];
    [storage endEditing];
    [self didChangeText];
}

- (NSMenu *)menuForEvent:(NSEvent *)theEvent
{
	NSMenu *theMenu = [super menuForEvent: theEvent];
	if (theMenu != nil) {
        menuPoint = [theEvent.window convertPointToScreen:theEvent.locationInWindow];
        
		[theMenu insertItemWithTitle:NSLocalizedString(@"Sync", @"Sync") action:@selector(doSyncForMenu:) keyEquivalent:@"" atIndex:0];
        [theMenu insertItemWithTitle:NSLocalizedString(@"Split Window", @"Split Window") action:@selector(splitWindow:) keyEquivalent:@"" atIndex:1];
		[theMenu insertItem:[NSMenuItem separatorItem] atIndex:2];
		}
    return theMenu;
}

#pragma mark ========Edit Menu Text Commands==========

// Validation of the commands below; returns NO for other menu items.
- (BOOL)validateEditTextCommand:(NSMenuItem *)anItem enabled:(BOOL *)enabled
{
	SEL action = [anItem action];
	if (action == @selector(convertCharacterType:) || action == @selector(normalizeSelectedString:)) {
		*enabled = [self isEditable];
		return YES;
	}
	if (action == @selector(exchangePaste:)) {
		*enabled = [self isEditable] && [[NSPasteboard generalPasteboard] canReadObjectForClasses:@[[NSString class]] options:nil];
		return YES;
	}
	return NO;
}

// Replaces the selection with the text on the clipboard and puts the replaced
// text on the clipboard, so that two pieces of text can be swapped. With
// nothing selected this is an ordinary paste.
- (IBAction)exchangePaste:(id)sender
{
	NSPasteboard *general = [NSPasteboard generalPasteboard];
	NSString *replaced = nil;
	if ([self selectedRange].length > 0 && [general canReadObjectForClasses:@[[NSString class]] options:nil]) {
		// Copy the selection the way Copy does.
		NSPasteboard *selection = [NSPasteboard pasteboardWithUniqueName];
		if ([self writeSelectionToPasteboard:selection types:[self writablePasteboardTypes]])
			replaced = [selection stringForType:NSPasteboardTypeString];
		[selection releaseGlobally];
	}
	[self paste:sender];
	if (replaced) {
		[general clearContents];
		[general setString:replaced forType:NSPasteboardTypeString];
	}
}

// Replaces the text in range with its converted form as one undoable edit.
- (void)replaceRange:(NSRange)range usingConversion:(NSString *(^)(NSString *))conversion actionName:(NSString *)actionName
{
	NSString *oldString = [[self string] substringWithRange:range];
	NSString *newString = conversion(oldString);
	if (![newString isEqualToString:oldString] && [self shouldChangeTextInRange:range replacementString:newString]) {
		[self replaceCharactersInRange:range withString:newString];
		[self didChangeText];
		[[self undoManager] setActionName:actionName];
		range.length = [newString length];
	}
	[self setSelectedRange:range];
}

// Converts the selection. With nothing selected the whole document is
// converted, after the user agrees.
- (void)convertSelectionUsing:(NSString *(^)(NSString *))conversion actionName:(NSString *)actionName completion:(void (^)(void))completion
{
	NSRange range = [self selectedRange];
	if (range.length > 0) {
		[self replaceRange:range usingConversion:conversion actionName:actionName];
		if (completion) completion();
		return;
	}
	if ([[self string] length] == 0) {
		NSBeep();
		return;
	}
	NSAlert *alert = [[NSAlert alloc] init];
	alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"Apply \"%@\" to the whole document?", @"Asked when a conversion is chosen with nothing selected"), actionName];
	[alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
	[alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"Cancel")];
	__weak TSTextView *weakSelf = self;
	void (^answer)(NSModalResponse) = ^(NSModalResponse response) {
		TSTextView *view = weakSelf;
		if (response != NSAlertFirstButtonReturn || !view || ![view isEditable]) return;
		[view replaceRange:NSMakeRange(0, [[view string] length]) usingConversion:conversion actionName:actionName];
	};
	if ([self window])
		[alert beginSheetModalForWindow:[self window] completionHandler:answer];
	else
		answer([alert runModal]);
}

- (IBAction)convertCharacterType:(id)sender
{
	NSString *(^conversion)(NSString *);
	switch ([sender tag]) {
		case TSHiraganaToKatakanaTag:
			conversion = ^(NSString *s) { return [s stringByReplacingHiraganaWithKatakana]; }; break;
		case TSKatakanaToHiraganaTag:
			conversion = ^(NSString *s) { return [s stringByReplacingKatakanaWithHiragana]; }; break;
		case TSFullwidthToHalfwidthDigitsTag:
			conversion = ^(NSString *s) { return [s stringByReplacingFullwidthDigitsWithHalfwidthDigits]; }; break;
		case TSHalfwidthToFullwidthDigitsTag:
			conversion = ^(NSString *s) { return [s stringByReplacingHalfwidthDigitsWithFullwidthDigits]; }; break;
		case TSFullwidthToHalfwidthAlphabetsTag:
			conversion = ^(NSString *s) { return [s stringByReplacingFullwidthAlphabetsWithHalfwidthAlphabets]; }; break;
		case TSHalfwidthToFullwidthAlphabetsTag:
			conversion = ^(NSString *s) { return [s stringByReplacingHalfwidthAlphabetsWithFullwidthAlphabets]; }; break;
		case TSUnicodeToAJMacrosTag:
			conversion = ^(NSString *s) { return [s stringByReplacingUnicodeCharactersWithAjMacros]; }; break;
		case TSAJMacrosToUnicodeTag:
			conversion = ^(NSString *s) { return [s stringByReplacingAjMacrosWithUnicodeCharacters]; }; break;
		case TSUnicodeToUTFTag:
			conversion = ^(NSString *s) { return [s stringByReplacingUnicodeCharactersWithUTF]; }; break;
		case TSUTFToUnicodeTag:
			conversion = ^(NSString *s) { return [s stringByReplacingUTFWithUnicodeCharacters]; }; break;
		case TSFullwidthToHalfwidthQuotesTag:
			conversion = ^(NSString *s) { return [s stringByReplacingFullwidthQuotesWithHalfwidthQuotes]; }; break;
		default:
			NSBeep();
			return;
	}
	[self convertSelectionUsing:conversion actionName:[sender title] completion:nil];
}

- (IBAction)normalizeSelectedString:(id)sender
{
	NSString *(^conversion)(NSString *);
	switch ([sender tag]) {
		case TSNFCTag:
			conversion = ^(NSString *s) { return [s precomposedStringWithCanonicalMapping]; }; break;
		case TSModifiedNFCTag:
			conversion = ^(NSString *s) { return [s normalizedStringWithModifiedNFC]; }; break;
		case TSNFDTag:
			conversion = ^(NSString *s) { return [s decomposedStringWithCanonicalMapping]; }; break;
		case TSModifiedNFDTag:
			conversion = ^(NSString *s) { return [s normalizedStringWithModifiedNFD]; }; break;
		case TSNFKCTag:
			conversion = ^(NSString *s) { return [s precomposedStringWithCompatibilityMapping]; }; break;
		case TSNFKDTag:
			conversion = ^(NSString *s) { return [s decomposedStringWithCompatibilityMapping]; }; break;
		default:
			NSBeep();
			return;
	}
	// The result looks the same as before, so show what the selection now contains.
	__weak TSTextView *weakSelf = self;
	[self convertSelectionUsing:conversion actionName:[sender title] completion:^{
		[weakSelf.document showCharacterInfo:nil];
	}];
}


@end

@implementation NSTextView (TeXShop)

// Pasted text with keyBindings gets the key bindings checked for pasting, with ConvertLF (the
// default) LF line endings, as in a file that is opened, and with japaneseFilter, in the Japanese
// modes, the yen sign or the backslash of the mode, as typing gives. All of it is one paste for
// Undo. Returns NO when the text needs none of this, or there is no text: AppKit then pastes;
// otherwise YES, with what readSelectionFromPasteboard:type: answers in answer.
- (BOOL)pasteFilteredTextFromPasteboard:(NSPasteboard *)pboard type:(NSString *)type japaneseFilter:(BOOL)japaneseFilter keyBindings:(BOOL)keyBindings answer:(BOOL *)answer
{
	// AppKit asks for plain text under the old name NSStringPboardType, the value of that constant,
	// not under NSPasteboardTypeString (public.utf8-plain-text): both are plain text.
	if (! [type isEqualToString: NSPasteboardTypeString] && ! [type isEqualToString: @"NSStringPboardType"])
		return NO;
	BOOL convertLF = [SUD boolForKey:ConvertLFKey];
	TSFilterMode filter = japaneseFilter ? g_shouldFilter : kNoFilterMode;
	NSDictionary<NSString *, NSString *> *bindings = keyBindings ? [[GlobalData sharedGlobalData] pasteKeyBindings] : nil;
	if (! filter && ! convertLF && bindings.count == 0)
		return NO;
	NSString *pasted = [pboard stringForType: NSPasteboardTypeString];
	// Empty text is pasted by AppKit, which changes nothing.
	if (pasted.length == 0)
		return NO;
	// The key bindings first, as typed characters; the encoding's own filter then applies to their output.
	NSString *string = TSApplyKeyBindings(pasted, bindings);
	// Filtering for Japanese
	if (filter == kMacJapaneseFilterMode)
		string = filterBackslashToYen(string);
	else if (filter == kOtherJapaneseFilterMode)
		string = filterYenToBackslash(string);
	// zenitani 1.35 (A) -- normalizing newline character for regular expression
	if (convertLF)
		string = [OGRegularExpression replaceNewlineCharactersInString:string withCharacter:OgreLfNewlineCharacter];
	if (! filter && [string isEqualToString: pasted])
		return NO;
	// mitsu 1.29 (T1)-- in order to enable "Undo Paste"
	BOOL selected = NO;
	for (NSValue *range in [self selectedRanges])
		selected |= range.rangeValue.length > 0;
	if (string.length == 0 && selected) {
		// Nothing is left to paste: the selected text is deleted, as AppKit deletes it.
		void (*deleteSelection)(id, SEL, id) = (void (*)(id, SEL, id))
			class_getMethodImplementation([NSTextView class], @selector(delete:));
		deleteSelection(self, @selector(delete:), nil);
		*answer = YES;
		return YES;
	}
	// AppKit pastes the converted text, as it pastes any text: in place of the selected ranges, with
	// the typing attributes and, after a word copied with smart copy, the spaces around it, in one step
	// of Undo that restores the selection. Empty text at the insertion point changes nothing, as when
	// the clipboard holds empty text. What AppKit answers is the answer of the paste.
	NSString *smartType = @"NeXT smart paste pasteboard type";
	NSData *smart = [pboard availableTypeFromArray:@[smartType]] ? [pboard dataForType:smartType] : nil;
	NSPasteboard *converted = [NSPasteboard pasteboardWithUniqueName];
	[converted declareTypes:smart ? @[NSPasteboardTypeString, smartType] : @[NSPasteboardTypeString] owner:nil];
	[converted setString:string forType:NSPasteboardTypeString];
	if (smart)
		[converted setData:smart forType:smartType];
	BOOL (*paste)(id, SEL, NSPasteboard *, NSString *) = (BOOL (*)(id, SEL, NSPasteboard *, NSString *))
		class_getMethodImplementation([NSTextView class], @selector(readSelectionFromPasteboard:type:));
	*answer = paste(self, @selector(readSelectionFromPasteboard:type:), converted, NSPasteboardTypeString);
	[converted releaseGlobally];
	return YES;
}

- (CGFloat)theViewWidth
{
    NSView  *myContentView;
    CGFloat myWidth;
    
    myContentView = [[self enclosingScrollView] contentView];
    myWidth = myContentView.bounds.size.width;
    return myWidth;
}

// Compute the range of characters visible in this text view (a range into the
// NSTextStorage of this view).
- (NSRange)visibleCharacterRange
{
	NSLayoutManager *layoutManager;
	NSRect visibleRect;
	NSRange visibleRange;

	layoutManager = [self layoutManager];
	visibleRect = [[[self enclosingScrollView] contentView] documentVisibleRect];
	visibleRange = [layoutManager glyphRangeForBoundingRect:visibleRect inTextContainer:[self textContainer]];
	visibleRange = [layoutManager characterRangeForGlyphRange:visibleRange actualGlyphRange:nil];
	
	return visibleRange;
}

- (BOOL) countTest: (NSString *)word countStart: (NSUInteger)locationStart countEnd: (NSUInteger)locationEnd
{   NSString *text;
    NSUInteger textlength;
    NSUInteger startCount;
    NSUInteger endCount;
    NSRange    searchRange, selectedRange, selectedCommentRange;
    NSString   *searchString, *commentStart, *commentEnd;
    
    
    text = [self string];
    textlength = [text length];
    
    startCount = 0; endCount = 0;
    searchRange.location = locationStart; searchRange.length = locationEnd - locationStart;
    searchString = @"<";
    searchString = [searchString stringByAppendingString: word];
 //   NSLog(searchString);
    commentStart = @"<!--";
    commentEnd = @"-->";
  
    do {
        selectedRange = [text rangeOfString: searchString options:NSLiteralSearch range: searchRange];
        selectedCommentRange = [text rangeOfString: commentStart options:NSLiteralSearch range: searchRange];
        if ((selectedRange.location != NSNotFound) && (selectedCommentRange.location != NSNotFound)
            && (selectedRange.location > selectedCommentRange.location))
        {
            selectedCommentRange = [text rangeOfString: commentEnd options:NSLiteralSearch range: searchRange];
            if (selectedCommentRange.location != NSNotFound)
            {
               searchRange.location = selectedCommentRange.location + 3;
                searchRange.length = textlength - searchRange.location;
            }
            else
            {
                return FALSE;
            }
        }
        else if ( selectedRange.location != NSNotFound)
        {
            startCount++;
            searchRange.location = selectedRange.location + 1;
            searchRange.length = textlength - searchRange.location;
        }
    }
    while ( selectedRange.location != NSNotFound);
        
        
    searchRange.location = locationStart; searchRange.length = locationEnd - locationStart;
    searchString = @"</";
    searchString = [[searchString stringByAppendingString: word] stringByAppendingString: @">"];
    
 //   NSLog(searchString);
 
 //   selectedRange = [text rangeOfString: searchString options:NSLiteralSearch range: searchRange];

    do {
        selectedRange = [text rangeOfString: searchString options:NSLiteralSearch range: searchRange];
        selectedCommentRange = [text rangeOfString: commentStart options:NSLiteralSearch range: searchRange];
        if ((selectedRange.location != NSNotFound) && (selectedCommentRange.location != NSNotFound)
            && (selectedRange.location > selectedCommentRange.location))
        {
            selectedCommentRange = [text rangeOfString: commentEnd options:NSLiteralSearch range: searchRange];
            if (selectedCommentRange.location != NSNotFound)
            {
                searchRange.location = selectedCommentRange.location + 3;
                searchRange.length = textlength - searchRange.location;
            }
            else
            {
                return FALSE;
            }
        }
        else if ( selectedRange.location != NSNotFound)
        {
            endCount++;
            searchRange.location = selectedRange.location + 1;
            searchRange.length = textlength - searchRange.location;
        }
    }
    while ( selectedRange.location != NSNotFound);
    
 //   NSLog(@"Start = %d  End = %d", startCount, endCount);
    
    if (startCount ==  (endCount + 1))
        return TRUE;
    else
        return FALSE;
    
}


- (void) closeTag: (id)sender
{
    /* For a moment, we ignore comments. Here is an outline of the code. Invent a variable named "textlocation". Initially set it to the
     position of the cursor. Search backward for </aword> and for <bword, where aword and bword must have at least one character. If the first such element, searching backward, is <bword, then enter </bword> at the cursor location and quit. Otherwise, search backward for <aword. Set
     textlocation to the character just before < and continue the process. If the process reaches the start of the text, do nothing. */
    
    NSUInteger textlocation, cursorlocation, textlength;
    NSRange cursorRange, selectedRange, searchRange, selectedCommentEndRange, selectedCommentStartRange;
    BOOL  stillletter;
    BOOL tagOpens;
    NSUInteger state, newstate;
    NSString *text;
    NSString *pureword, *charString, *oppositeTag, *foundTag;
    NSString *commentStart, *commentEnd, *desiredOpening;
    NSUInteger myIndex;
    unichar    c;
    NSCharacterSet *letterset;
    commentStart = @"<!--";
    commentEnd = @"-->";
    tagOpens = TRUE;
    
 //   NSLog(@"here");
    letterset = [NSCharacterSet letterCharacterSet];
    text = [self string];
    textlength = [text length];
    cursorRange = [self selectedRange];
    cursorlocation = cursorRange.location;
    
    if ((cursorlocation < 2) || (cursorlocation >= textlength))
        return;
    textlocation = cursorlocation - 1;
    
    // we will only search source before cursor location
    searchRange.location = 0;
    searchRange.length = textlocation;
    
    selectedCommentStartRange = [text rangeOfString: commentStart options:NSBackwardsSearch range: searchRange];
    selectedCommentEndRange = [text rangeOfString: commentEnd options:NSBackwardsSearch range: searchRange];
    if ((selectedCommentStartRange.location != NSNotFound) && (selectedCommentEndRange.location != NSNotFound)
        && (selectedCommentStartRange.location > selectedCommentEndRange.location))
        // the user clicked inside a comment
        return;
    if ((selectedCommentStartRange.location != NSNotFound) && (selectedCommentEndRange.location == NSNotFound))
        // again a click in a comment
        return;
    
    // at this point, we know that the click was not in a comment, so we do serious work
    // we look for start tags like <section and end tags like </section>, avoiding comments
    // if the first element we find is <section, then it closes the tag and we are done
    // if the first element we find is </section>, then we find its matching <section, while again
    // avoiding comments. After we find it, we start again looking for <section and </section>.
    // So we really have a two state machine. We can be looking for both kinds of tags, or we can be
    // trying to match a close tag. Call these states 1 and 2. If we first come to a comment, then we
    // skip it without changing the state.
    
    state = 1;
    
    do {
        
        selectedRange = [text rangeOfString: @"<" options:NSBackwardsSearch range: searchRange];
        if (selectedRange.location == NSNotFound)
            return;
        if ((selectedRange.location < 2) || (selectedRange.location >= textlength))
            return;
        selectedCommentStartRange = [text rangeOfString: commentStart options:NSBackwardsSearch range: searchRange];
        selectedCommentEndRange = [text rangeOfString: commentEnd options:NSBackwardsSearch range: searchRange];
        if ((selectedCommentStartRange.location != NSNotFound) && (selectedRange.location == selectedCommentStartRange.location))
            // our tag string is actually the start of a comment
            {
            searchRange.length = selectedCommentStartRange.location - 1;
            }
        else if ((selectedCommentEndRange.location != NSNotFound) &&
                 (selectedCommentEndRange.location > selectedRange.location))
            // a comment started before we got to < and might end before or after this symbol
            {
                if (selectedCommentStartRange.location != NSNotFound)
                    searchRange.length = selectedCommentStartRange.location - 1;
                else
                    return;
            }
                
        else
         // now we have a true element <, so either we are in state 1 and this is an opening and we are done,
        // or else we are in state 1 and this is a closing and we switch to state 2, while saving the opening
        // or else we are in state 2, and we will ignore the element unless it opens the thing previously closed, in which case we switch to state 1
        {
            myIndex = selectedRange.location + 1;
            if (myIndex >= textlength)
                return;
            c = [text characterAtIndex:myIndex];
            charString = [NSString stringWithFormat:@"%c" , c];
            if (c == '/')
                {
                    tagOpens = FALSE;
                    oppositeTag = @"<"; pureword = @""; foundTag = @"</";
                    myIndex++;
                    if (myIndex >= textlength)
                        return;
                    c = [text characterAtIndex:myIndex];
                    charString = [NSString stringWithFormat:@"%c" , c];
                }
            else
                {
                    tagOpens = TRUE;
                    oppositeTag = @"</"; pureword = @""; foundTag = @"<";
                }
            
           do {
                c = [text characterAtIndex:myIndex];
                charString = [NSString stringWithFormat:@"%c" , c];
                stillletter = [letterset characterIsMember:c];
                if (stillletter) {
                    oppositeTag = [oppositeTag stringByAppendingString: charString];
                    foundTag = [foundTag stringByAppendingString: charString];
                    pureword = [pureword stringByAppendingString: charString];
                }
                myIndex++;
                if (myIndex >= textlength)
                    return;
            }
            while (stillletter);
            if (tagOpens)
                oppositeTag = [oppositeTag stringByAppendingString:@">"];
            
           newstate = state;
            if ((state == 1) && ( tagOpens))
            {
                // oppositeTag = [oppositeTag stringByAppendingString: @">"];
                [self replaceCharactersInRange:cursorRange withString: oppositeTag];
                return;
            }
            else if ((state == 1) && (! tagOpens))
            {
                newstate = 2;
                desiredOpening = oppositeTag;
            }
            else if ((state == 2) && ([desiredOpening isEqualToString: foundTag]))
            {
                newstate = 1;
            }
            
            state = newstate;
            searchRange.length = selectedRange.location - 1;
        }
        
    } while (searchRange.length > 3);
        
  
    
 //   if (! [self countTest: pureword])
 //       return;
    
     
    
}

@end


