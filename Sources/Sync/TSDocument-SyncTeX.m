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
 * $Id: TSDocument-SyncOld.m 262 2017-08-15 01:33:24Z richard_koch $
 *
 */

// Goto SECONDCOLOR to find code, commented out, to produce second yellow color

#import "TSDocument-SpreadCombine.h"
#import "TSDocument.h"
#import "TSTextView.h"
#import "globals.h"
#import "TSDocumentController.h"
#import "TSEncodingSupport.h"
#import "MyDragView.h"
#import "MyPDFKitView.h"
#import "synctex_parser.h"
#import <stdlib.h>
#import <string.h>



// A failed resolution must not be mistaken for a canonical pathname.
static NSString *TSSyncTeXResolvedPath(NSString *path)
{
    if (!path.length) return nil;
    const char *filePath = path.fileSystemRepresentation;
    if (!filePath) return nil;
    char *resolved = realpath(filePath, NULL);
    if (!resolved) return nil; // Includes ELOOP, ENOENT and EACCES.
    NSString *result = [NSFileManager.defaultManager stringWithFileSystemRepresentation:resolved
        length:strlen(resolved)];
    free(resolved);
    return result;
}

// Match filesystem aliases without changing the input name passed back to SyncTeX.
static const char *TSSyncTeXInputNameForSource(synctex_scanner_p scanner,
                                            NSString *sourcePath, NSString *rootPath)
{
    if (!scanner || !sourcePath.length || !rootPath.length)
        return NULL;
    NSString *source = [sourcePath stringByExpandingTildeInPath];
    // Do not collapse ".." before realpath: its meaning can depend on a symlink.
    NSString *resolvedSource = TSSyncTeXResolvedPath(source);
    if (!resolvedSource) return NULL;
    const char *aliasMatch = NULL;
    for (synctex_node_p node = synctex_scanner_input(scanner); node;
         node = synctex_node_sibling(node)) {
        const char *name = synctex_scanner_get_name(scanner, synctex_node_tag(node));
        if (!name) continue;
        NSString *input = [NSString stringWithUTF8String:name];
        if (!input.length) continue;
        NSString *candidate = input.isAbsolutePath ? input : [rootPath stringByAppendingPathComponent:input];
        NSString *resolvedCandidate = TSSyncTeXResolvedPath(candidate);
        if (!resolvedCandidate || ![resolvedSource isEqualToString:resolvedCandidate]) continue;
        // Prefer an exact spelling even when an equivalent alias appeared earlier.
        if ([source isEqualToString:candidate]) return name;
        if (!aliasMatch) aliasMatch = name;
    }
    return aliasMatch;
}

@implementation TSDocument (SyncTeX)

- (BOOL)checkForUniqueMatch: (NSString *)previewString withStart: (NSInteger)start andOffsetLength: (NSInteger)offset inSource: (NSString *)sourceString returnedRange: (NSRange *)foundRangeLocation multipleMatch: (BOOL *)multiple
{
	NSRange		searchRange, resultRange, newResultRange;
	NSInteger			end;
	NSString	*searchString, *clipString;
	
	if (start < 0)
		return NO;
	end = start + offset;
	if (end > [previewString length])
		return NO;
	searchRange.location = start;
	searchRange.length = offset;
	searchString = [previewString substringWithRange: searchRange];
	// NSLog(searchString);
	resultRange = [sourceString rangeOfString: searchString];
	if (resultRange.location == NSNotFound)
		return NO;
	clipString = [sourceString substringFromIndex: (resultRange.location + resultRange.length)];
	newResultRange = [clipString rangeOfString: searchString];
	if (newResultRange.location != NSNotFound) {
		*multiple = YES;
		return NO;
		}
	*foundRangeLocation = resultRange;
		return YES;
}

- (void)allocateSyncScanner
{
   
/*
    if (self.useOldSyncParser) {
        [self allocateSyncScannerOld];
        return;
    }
 */
    
    NSString        *myFileName, *mySyncTeXFileName;
    const char        *fileString;
    
    // myFileName = [self fileName];
    myFileName = [[self fileURL] path];
    if (! myFileName)
        return;
    
    mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
    if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
    {
        mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
        if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
            return;
    }
    
    if (scanner != NULL)
        synctex_scanner_free(scanner);
    scanner = NULL;
    
    fileString = [myFileName cStringUsingEncoding:NSUTF8StringEncoding];
    scanner = synctex_scanner_new_with_output_file(fileString, NULL, 1);
}


- (BOOL)doSyncTeXForPage: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition
{
	NSString		*myFileName, *mySyncTeXFileName;
	//const char		*fileString;
    //	const char		*syncTeXFileName;
    //	NSString		*syncTeXName;
	const char		*theFoundFileName;
	NSString 		*foundFileName;
	NSInteger				line;
	BOOL			gotSomething;
	NSString 		*newFile;
	NSError			*myError;
	
	NSInteger		theIndex;
	NSPoint			viewPosition;
	NSRange			correctedFoundRange;
	NSString		*sourceLineString;
	NSRange			myLineRange;
	BOOL			foundMatch, matchMultiple;
	NSInteger		matchStart, matchLength, i, matchAdjust, newLocation;
	NSRange			matchRange;
    TSDocument      *newDocument;
    BOOL            documentIsSelf, documentIsAlreadyOpen;
	// NSString		*lineString;
	
    if (self.useConTeXtSyncParser)
        return [self doSyncTeXForPageConTeXt: pageNumber x: xPosition y: yPosition yOriginal: yOriginalPosition];
  
    else if (self.useOldSyncParser)
        return [self doSyncTeXForPageOld: pageNumber x: xPosition y: yPosition yOriginal: yOriginalPosition];
    

	line = 0;
    foundFileName = NULL;
	
	// myFileName = [self fileName];
    myFileName = [[self fileURL] path];
	if (! myFileName)
		return NO;
	
	mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
	if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
	{ 
		mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
		if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
			return NO;
	}
	
    // BEGINNING OF PARSE SYNCTEX INFO CODE
	
	if (scanner == NULL)		
		return NO;
	else {
		
		// NSLog(@"OK, got scanner")
		//	syncTeXFileName = synctex_scanner_get_synctex(scanner);
		//	syncTeXName = [NSString stringWithCString: syncTeXFileName encoding:NSUTF8StringEncoding];
		//	NSLog(syncTeXName);
		
		gotSomething = NO;
		if (synctex_edit_query(scanner, (int)pageNumber, xPosition, yPosition) > 0) {
			gotSomething = YES;
			synctex_node_p node;
			while ((node = synctex_scanner_next_result(scanner)) != NULL) {
				theFoundFileName = synctex_scanner_get_name(scanner, synctex_node_tag(node));
                
                // This line is a patch by Klaus Tichmann
                if (theFoundFileName == NULL)
                    return NO;
				foundFileName = [NSString stringWithCString: theFoundFileName encoding:NSUTF8StringEncoding];
				line = synctex_node_line(node);
				
				// NSLog(foundFileName);
				// NSLog(@"got all the way");
				
				//NSNumber *myNumber = [NSNumber numberWithInt:line];
				// NSLog([myNumber stringValue]);
				
				break; // FIXME: use more nodes?
			}
			if (! gotSomething)
				return NO;
		}
		
        //		synctex_scanner_free(scanner);
        //		scanner = NULL;
        
        // END OF PARSING; NOW USE THE INFORMATION
		
		// foundFileName could be a full path, or just relative to the source directory
 /*
        //     if (! useFullSplitWindow)
  //     {
      	
		if ([foundFileName isAbsolutePath])
			newFile = [foundFileName stringByStandardizingPath];
		else
        {
            newFile = [[[[[self fileURL] path] stringByDeletingLastPathComponent] stringByAppendingPathComponent: foundFileName] stringByStandardizingPath];
        }
        
		// NSLog(newFile);
		
		id newURL = [NSURL fileURLWithPath: newFile];
        newDocument = [[TSDocumentController sharedDocumentController] documentForURL: newURL];
        if (newDocument == nil)
            return NO;
        
        if (! [newDocument useFullSplitWindow])
            newDocument = [[TSDocumentController sharedDocumentController] openDocumentWithContentsOfURL:newURL display:YES error: &myError];
		
		if (newDocument == nil)
			return NO;
   //    }
   //     else
   //   newDocument = self;
*/
       
        
        
        // A page without SyncTeX records (an included PDF or image, a blank page, a stale .synctex) finds no source,
        // and a recorded name that is not UTF-8 cannot be used.
        if (! gotSomething || foundFileName == nil)
            return NO;
        if ([foundFileName isAbsolutePath])
			newFile = [foundFileName stringByStandardizingPath];
		else
        {
            newFile = [[[[[self fileURL] path] stringByDeletingLastPathComponent] stringByAppendingPathComponent: foundFileName] stringByStandardizingPath];
        }
        
		// NSLog(newFile);
		
		id newURL = [NSURL fileURLWithPath: newFile];
        
       newDocument = [[TSDocumentController sharedDocumentController] documentForURL: newURL];
        
       // at this point, we want to remember if this newDocument is just the current document or something else
       // and if it is something else, we want to remember if it is currently open or needs to be opened
        documentIsSelf = YES;
        documentIsAlreadyOpen = YES;
        
        
        
        if (newDocument != self)
        {
            documentIsSelf = NO;
            newDocument = [[TSDocumentController sharedDocumentController] documentForURL:newURL];
            if (newDocument == nil)
            {
            documentIsAlreadyOpen = NO;
            newDocument = [[TSDocumentController sharedDocumentController] openDocumentWithContentsOfURL:newURL display:YES error: &myError];
            }
        }
        
		if (newDocument == nil)
			return NO;

		TSTextView *myTextView = [newDocument textView];
		NSWindow *myTextWindow = [newDocument textWindow];
        [newDocument setTextSelectionYellow: YES];
              
         // Now try to refine the selection
        // ------------------------------------------
		
		viewPosition.x = xPosition;
		viewPosition.y = yOriginalPosition;
		PDFDocument *pdfDocument = [[self pdfKitView] document];
		PDFPage *thePage = [pdfDocument pageAtIndex: (pageNumber - 1)]; 
		NSString *fullText = [thePage string];
		theIndex = [thePage characterIndexAtPoint:viewPosition];
		
		myLineRange = [newDocument lineRange: line];
		sourceLineString = [[myTextView string] substringWithRange: myLineRange];
		
		// NSLog(fullText);
		// NSLog(sourceLineString);
		
		// Strategy: Find a five character range centered at the character in question. Try to find a unique match. If there is no match, slide right one character and try again. 
		// Do this twenty times. If no match, go back to the start and slide left twenty times, trying to find a match. Do this twenty times. Any time there is a unique
		// match, declare victory and adjust for the slide.
		// If there were matches, but no unique match, repeat with a seven character range, and then a nine character range.
		
		foundMatch = NO;
		matchLength = 5;
		matchAdjust = 2;
		matchStart = theIndex - matchAdjust - 1;
		matchMultiple = NO;
		
		i = 0;
		while ((i < 20) && (! foundMatch)) {
			matchStart++;
			i++;
			foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
		}
		
		matchStart = theIndex - matchAdjust;
		i = 0;
		while ((i < 20) && (! foundMatch)) {
			matchStart--;
			i++;
			foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
		}
		
		
		
		if (matchMultiple) {
			
			matchLength = 7;
			matchAdjust = 3;
			matchStart = theIndex - matchAdjust - 1;
			matchMultiple = NO;
			
			i = 0;
			while ((i < 20) && (! foundMatch)) {
				matchStart++;
				i++;
				foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
			}
			
			matchStart = theIndex - matchAdjust;
			i = 0;
			while ((i < 20) && (! foundMatch)) {
				matchStart--;
				i++;
				foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
			}
		}
		
		if (matchMultiple) {
			
			matchLength = 9;
			matchAdjust = 4;
			matchStart = theIndex - matchAdjust - 1;
			matchMultiple = NO;
			
			i = 0;
			while ((i < 20) && (! foundMatch)) {
				matchStart++;
				i++;
				foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
			}
			
			matchStart = theIndex - matchAdjust;
			i = 0;
			while ((i < 20) && (! foundMatch)) {
				matchStart--;
				i++;
				foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
			}
		}
		
		if (foundMatch) {
			matchAdjust = theIndex - (matchStart + matchAdjust);
			newLocation = matchRange.location + matchAdjust - 3;
			if (newLocation < 0)
				newLocation = 0;
			correctedFoundRange.location = myLineRange.location + newLocation;
			correctedFoundRange.length = 7;
			
			if ((correctedFoundRange.location + correctedFoundRange.length) > (myLineRange.location + myLineRange.length)) {
				if ([sourceLineString length] > 7) // was lineString, but that was clearly an error
					correctedFoundRange.location = myLineRange.location + myLineRange.length - 7;
				else 
					foundMatch = NO;
			}
			
		}
		
        // End of refinement 
        // ---------------------------------------------------
		
        // The mark in the color of the theme of the document shown, which may be another than this one.
        [newDocument applyReverseSyncColorToTextView: myTextView];
		
        if (foundMatch) {
            [myTextView setSelectedRange: correctedFoundRange];
            [myTextView scrollRangeToVisible: correctedFoundRange];
        }
        else
            [newDocument reverseSyncToLine: line];
        
        if  (! useFullSplitWindow)
            
            {
            if ([SUD boolForKey:SyncUseTabsKey] && atLeastCatalina && (! documentIsSelf))
            {
                if (! documentIsAlreadyOpen)
                    [[self textWindow] addTabbedWindow: myTextWindow ordered:1];
                [myTextWindow makeKeyAndOrderFront:self];
            }
            else
                [myTextWindow makeKeyAndOrderFront:self];
            }
        else
            [newDocument revealFullSplitSide: YES];
		
  		return YES;
		
	}
	
	
	
	
	return YES;
	
}

/* This was the main routine for pdf --> source until switching to Jerome Lauren's Internal Code to
 parse the synctex.gz file */

/*


 - (BOOL)doSyncTeXForPage: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition
{

	NSDate          *myDate;
	NSString		*enginePath;
	NSString		*inputString;
	NSString		*pageString;
	NSString		*xString;
	NSString		*yString;
	NSString		*fileString;
	NSNumber		*pdfPageNumber, *xNumber, *yNumber;
	NSMutableArray	*args;
	NSRange			range1, range2, range3, range4, range5;
	NSUInteger		startIndex, lineEndIndex, contentsEndIndex;
	NSString		*sourceFile, *lineString;
	NSInteger				lineNumber;
	NSInteger				length, theIndex;
	NSPoint			viewPosition;
	NSRange			correctedFoundRange;
	NSString		*sourceLineString;
	NSRange			myLineRange;
	NSError			*myError;
	NSString		*newFile;
	BOOL			foundMatch, matchMultiple;
	NSInteger				matchStart, matchLength, i, matchAdjust, newLocation;
	NSRange			matchRange;
	NSString		*myFileName, *mySyncTeXFileName, *mySyncTeX;

	myFileName = [[self fileURL] path];
	if (! myFileName)
		return NO;
	mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
	if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
		{ 
		mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
		if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
			return NO;
		}
	mySyncTeX = [[SUD stringForKey:TetexBinPath] stringByAppendingPathComponent: @"synctex"];
	if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeX])
		{
		return NO;
		} 


	if (synctexTask != nil) {
		[synctexTask terminate];
		myDate = [NSDate date];
		while (([synctexTask isRunning]) && ([myDate timeIntervalSinceDate:myDate] < 0.5)) ;
		[synctexTask release];
		[synctexPipe release];
		synctexTask = nil;
		synctexPipe = nil;
		}

	synctexTask = [[NSTask alloc] init];
	[synctexTask setCurrentDirectoryPath: [[[self fileURL] path] stringByDeletingLastPathComponent]];
	synctexPipe = [[NSPipe pipe] retain];
	synctexHandle = [synctexPipe fileHandleForReading];
	[synctexTask setStandardOutput: synctexPipe];
	enginePath = [[NSBundle mainBundle] pathForResource:@"synctexwrap" ofType:nil inDirectory:@"Shellscripts"];
	[synctexTask setLaunchPath:enginePath];
	args = [NSMutableArray array];
	
	pdfPageNumber = [NSNumber numberWithInteger:pageNumber];
	xNumber = [NSNumber numberWithDouble:xPosition];
	yNumber = [NSNumber numberWithDouble:yPosition];
	
	pageString = [pdfPageNumber stringValue];
	xString = [xNumber stringValue];
	yString = [yNumber stringValue];
	fileString = [[self fileURL] path];
	
	inputString = [[[[[[pageString stringByAppendingString:@":"] stringByAppendingString: xString] stringByAppendingString:@":"] stringByAppendingString: yString] stringByAppendingString:@":"] stringByAppendingString: fileString]; 
	
	NSString *binPath = [[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath];
	[args addObject: binPath];
	[args addObject: inputString];
	
	[synctexTask setArguments:args];
	[synctexTask launch];
	
	NSData *myData = [synctexHandle readDataToEndOfFile];
	
	NSString *content;
	content = [[[NSString alloc] initWithData:myData encoding:_encoding] autorelease];
	if (!content) {
		_badEncoding = _encoding;
		showBadEncodingDialog = YES;
		content = [[[NSString alloc] initWithData:myData encoding:NSISOLatin9StringEncoding] autorelease];
	}
	
	NSString *outputString = [[NSString alloc] initWithData: myData encoding: NSUTF8StringEncoding];
	if (!outputString)
		outputString = [[NSString alloc] initWithData: myData encoding: NSASCIIStringEncoding];
	
	if (synctexTask != nil) {
		[synctexTask terminate];
		myDate = [NSDate date];
		while (([synctexTask isRunning]) && ([myDate timeIntervalSinceDate:myDate] < 0.5)) ;
		[synctexTask release];
		[synctexPipe release];
		synctexTask = nil;
		synctexPipe = nil;
		}
		
	
	// NSLog(outputString);
	
	range1 =  [outputString rangeOfString:@"SyncTeX result begin"];
	if (range1.location == NSNotFound)
		return NO;
		
	outputString = [outputString substringFromIndex: (range1.location + 20)];
	
	range2 = [outputString rangeOfString:@"Input:"];
	if (range2.location == NSNotFound)
		return NO;
	[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range2];
	range3.location = startIndex + 6;
	range3.length = lineEndIndex - startIndex - 6;
	sourceFile = [outputString substringWithRange: range3];
	
	outputString = [outputString substringFromIndex: lineEndIndex];
	
	range4 = [outputString rangeOfString:@"Line:"];
	if (range4.location == NSNotFound)
		return NO;
	[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range4];
	range5.location = startIndex + 5;
	range5.length = lineEndIndex - startIndex - 5;
	lineString = [outputString substringWithRange: range5];
	lineNumber = [lineString integerValue];	
	

	// NSLog(sourceFile);
	// NSLog(lineString);
	
	newFile = [[[self fileURL] path] stringByDeletingLastPathComponent];
	newFile = [newFile stringByAppendingPathComponent:sourceFile];
	// newFile = [newFile stringByDeletingPathExtension];
	newFile = [newFile stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	
	// NSLog(newFile);

	
	id newURL = [NSURL fileURLWithPath: newFile];
	TSDocument *newDocument = [[TSDocumentController sharedDocumentController] openDocumentWithContentsOfURL:newURL display:YES error: &myError];
	
	if (newDocument == nil)
		return NO;
	TSTextView *myTextView = [newDocument textView];
	NSWindow *myTextWindow = [newDocument textWindow];
	[newDocument setTextSelectionYellow: YES];
	
// *******************

	viewPosition.x = xPosition;
	viewPosition.y = yOriginalPosition;
	PDFDocument *pdfDocument = [[self pdfKitView] document];
	PDFPage *thePage = [pdfDocument pageAtIndex: (pageNumber - 1)]; 
	NSString *fullText = [thePage string];
	length = [fullText length];
	theIndex = [thePage characterIndexAtPoint:viewPosition];
	
	myLineRange = [newDocument lineRange: lineNumber];
	sourceLineString = [[myTextView string] substringWithRange: myLineRange];	

// Strategy: Find a five character range centered at the character in question. Try to find a unique match. If there is no match, slide right one character and try again. 
// Do this twenty times. If no match, go back to the start and slide left twenty times, trying to find a match. Do this twenty times. Any time there is a unique
// match, declare victory and adjust for the slide.
// If there were matches, but no unique match, repeat with a seven character range, and then a nine character range.

	foundMatch = NO;
	matchLength = 5;
	matchAdjust = 2;
	matchStart = theIndex - matchAdjust - 1;
	matchMultiple = NO;
	
	i = 0;
	while ((i < 20) && (! foundMatch)) {
		matchStart++;
		i++;
		foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
		}
		
	matchStart = theIndex - matchAdjust;
	i = 0;
	while ((i < 20) && (! foundMatch)) {
		matchStart--;
		i++;
		foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
		}
	
	
	
	if (matchMultiple) {
	
		matchLength = 7;
		matchAdjust = 3;
		matchStart = theIndex - matchAdjust - 1;
		matchMultiple = NO;
	
		i = 0;
		while ((i < 20) && (! foundMatch)) {
			matchStart++;
			i++;
			foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
			}
		
		matchStart = theIndex - matchAdjust;
		i = 0;
		while ((i < 20) && (! foundMatch)) {
			matchStart--;
			i++;
			foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
			}
		}
		
	if (matchMultiple) {
	
		matchLength = 9;
		matchAdjust = 4;
		matchStart = theIndex - matchAdjust - 1;
		matchMultiple = NO;
	
		i = 0;
		while ((i < 20) && (! foundMatch)) {
			matchStart++;
			i++;
			foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
			}
		
		matchStart = theIndex - matchAdjust;
		i = 0;
		while ((i < 20) && (! foundMatch)) {
			matchStart--;
			i++;
			foundMatch = [self checkForUniqueMatch: fullText withStart: matchStart andOffsetLength: matchLength inSource: sourceLineString returnedRange: &matchRange multipleMatch: &matchMultiple];
			}
		}
		
	if (foundMatch) {
		matchAdjust = theIndex - (matchStart + matchAdjust);
		newLocation = matchRange.location + matchAdjust - 3;
		if (newLocation < 0)
			newLocation = 0;
		correctedFoundRange.location = myLineRange.location + newLocation;
		correctedFoundRange.length = 7;
		
		if ((correctedFoundRange.location + correctedFoundRange.length) > (myLineRange.location + myLineRange.length)) {
			if ([lineString length] > 7) 
				correctedFoundRange.location = myLineRange.location + myLineRange.length - 7;
			else 
				foundMatch = NO;
			}
	
		}
		

// *******************
	

	NSDictionary *mySelectedAttributes = [myTextView selectedTextAttributes];
	NSMutableDictionary *newSelectedAttributes = [NSMutableDictionary dictionaryWithDictionary: mySelectedAttributes];
	[newSelectedAttributes setObject:[NSColor yellowColor] forKey:NSBackgroundColorAttributeName];
	// FIXME: use temporary attributes instead of abusing the text selection
	[myTextView setSelectedTextAttributes: newSelectedAttributes];

	if (foundMatch) {
		[myTextView setSelectedRange: correctedFoundRange];
		[myTextView scrollRangeToVisible: correctedFoundRange];
		}
	else
		[newDocument toLine: lineNumber];
		
	if (! useFullSplitWindow)
        [myTextWindow makeKeyAndOrderFront:self];

	return YES;

}
*/






/* The code below is the original 2008 version. But it is modified to call "synctex" embedded in the program, rather than the a version in TeX Live.
 This is important because the 2008 and 2009 versions of synctex are different. This program uses the 2008 version. The Intel portion has been modified
 to return additional information, "Magnification", so this code tests if that additional information is present.
*/

/*

- (BOOL)doPreviewSyncTeXWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView;
{
	NSDate          *myDate;
	NSString		*enginePath;
	NSString		*mainSourceString;
	NSString		*inputString;
	NSString		*pdfPreviewString;
	NSString		*lineString;
	NSString		*indexString;
	NSString		*fileString;
	NSNumber		*lineNumber, *indexNumber;
	NSMutableArray	*args;
	NSRange			myRange;
	NSRange			range1, range2;
	NSString		*paramString;
	NSInteger				pageNumber[200];
	CGFloat			hNumber[200], vNumber[200], WNumber[200], HNumber[200], xNumber[200], yNumber[200];
	NSString		*theText[200];
	NSRange			theRanges[200];
	BOOL			firstPage[200];
	NSInteger				initialFirstPage;
	NSInteger				boxNumber;
	CGFloat			Param;
	NSUInteger		startIndex, lineEndIndex, contentsEndIndex;
	NSRect			myOval;
	PDFPage			*thePage;
	NSInteger				i;
	NSString		*pageString;
	NSPoint			aPoint;
	NSInteger				theNumber, theLocation;
	NSRange			theRange;
	NSRange			myLineRange;
	NSString		*sourceLineString;
	TSDocument		*newDocument;
	NSInteger				searchIndex;
	PDFSelection	*theSelection;
	NSRect			anotherRect, pageSize;
	NSString		*myFileName, *mySyncTeXFileName, *mySyncTeX;
	CGFloat			magnification;
	CGFloat			xoffset, yoffset;

    initialFirstPage = 0;
    
	// return NO;  // temporarily use Search synchronization
	
	// THIS IS ACTIVE

	
	myFileName = [[self fileURL] path];
	if (! myFileName)
		return NO;
	mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
	if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
	{ 
		mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
		if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
			return NO;
	}
	mySyncTeX = [[SUD stringForKey:TetexBinPath] stringByAppendingPathComponent: @"synctex"];
	if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeX])
	{
		return NO;
	} 
	
	
	// First, get the synctex information 
// GET SYNCTEX INFO	
	
	
	if (synctexTask != nil) {
		[synctexTask terminate];
		myDate = [NSDate date];
		while (([synctexTask isRunning]) && ([myDate timeIntervalSinceDate:myDate] < 0.5)) ;
		[synctexTask release];
		[synctexPipe release];
		synctexTask = nil;
		synctexPipe = nil;
	}
	
	synctexTask = [[NSTask alloc] init];
	mainSourceString = [[self fileURL] path]; // note: this will be the root document when the doPeviewSyncTeXWithFilename is called
	[synctexTask setCurrentDirectoryPath: [mainSourceString stringByDeletingLastPathComponent]];
	synctexPipe = [[NSPipe pipe] retain];
	synctexHandle = [synctexPipe fileHandleForReading];
	[synctexTask setStandardOutput: synctexPipe];
	enginePath = [[NSBundle mainBundle] pathForResource:@"synctex" ofType:nil];
	// enginePath = [[NSBundle mainBundle] pathForResource:@"synctexviewwrap" ofType:nil inDirectory:@"Shellscripts"];
	[synctexTask setLaunchPath:enginePath];
	
	args = [NSMutableArray array];
	
	[args addObject: @"view"];
	[args addObject: @"-i"];
	
	
	
	lineNumber = [NSNumber numberWithInteger:line];
	indexNumber = [NSNumber numberWithInteger:idx];
	
	lineString = [lineNumber stringValue];
	indexString = [indexNumber stringValue];
	if (fileName == nil)
		fileString = [[[self fileURL] path] lastPathComponent];
	else {
		NSString *initialPart = [[[[self fileURL] path] stringByStandardizingPath] stringByDeletingLastPathComponent]; //get root complete path, minus root name
		initialPart = [initialPart stringByAppendingString:@"/"];
		myRange = [fileName rangeOfString: initialPart options:NSCaseInsensitiveSearch]; //see if this forms the first part of the source file's path
		if ((myRange.location == 0) && (myRange.length <= [fileName length])) {
			fileString = [fileName substringFromIndex: myRange.length]; //and remove it, so we have a relative path from root
		}
		else
			return NO;
	}
	
	pdfPreviewString = [[mainSourceString stringByDeletingPathExtension] stringByAppendingPathExtension: @"pdf"]; 
	
	inputString = [[[[lineString stringByAppendingString:@":"] stringByAppendingString: indexString] stringByAppendingString:@":"] stringByAppendingString: fileString]; 
	
	[args addObject: inputString];
	[args addObject: @"-o"];
	[args addObject: pdfPreviewString];
	
	
	
	
	[synctexTask setArguments:args];
	[synctexTask launch];
	
	
	
	
	NSData *myData = [synctexHandle readDataToEndOfFile];
	NSString *outputString = [[NSString alloc] initWithData: myData encoding: NSASCIIStringEncoding];
	
	if (synctexTask != nil) {
		[synctexTask terminate];
		myDate = [NSDate date];
		while (([synctexTask isRunning]) && ([myDate timeIntervalSinceDate:myDate] < 0.5)) ;
		[synctexTask release];
		[synctexPipe release];
		synctexTask = nil;
		synctexPipe = nil;
	}
	
	// NSLog(outputString);
	
	
	
	// Next, digest this information 
// DIGEST SYNCTEX INFO	
	
	
	range1 =  [outputString rangeOfString:@"SyncTeX result begin"];
	if (range1.location == NSNotFound)
		return NO;
	outputString = [outputString substringFromIndex: (range1.location + 20)];
	

// BEGIN ADDITIONS
	range1 = [outputString rangeOfString: @"Magnification:"];
	if (range1.location == NSNotFound) {
		
		magnification = 1;
		xoffset = 0;
		yoffset = 0;
	}
	
	else {
		// range1 = [outputString rangeOfString: @"Magnification:"];
		// if (range1.location == NSNotFound)
		// 	return NO;
		
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 14;
		range2.length = lineEndIndex - startIndex - 14;
		paramString = [outputString substringWithRange: range2];
		magnification = [paramString doubleValue];
		// NSLog(@"%f", magnification);
		magnification = magnification / .0000152018;
		// NSLog(paramString);
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		range1 = [outputString rangeOfString:@"XOffset:"];
		if (range1.location == NSNotFound)
			return NO;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 8;
		range2.length = lineEndIndex - startIndex - 8;
		paramString = [outputString substringWithRange: range2];
		// NSLog(paramString);
		xoffset = [paramString integerValue];
		// NSLog(@"%f", xoffset);
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		range1 = [outputString rangeOfString:@"YOffset:"];
		if (range1.location == NSNotFound)
			return NO;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 8;
		range2.length = lineEndIndex - startIndex - 8;
		paramString = [outputString substringWithRange: range2];
		// NSLog(paramString);
		yoffset = [paramString integerValue];
		// NSLog(@"%f", yoffset);
		outputString = [outputString substringFromIndex: lineEndIndex];
		xoffset = xoffset * 65536;
		yoffset = yoffset * 65536;
		// NSLog([NSString stringWithFormat:@"xoffset %d", xoffset]);
		
		// NSLog(@"yes, here");
		// NSLog(@"%f", magnification);
		// NSLog(@"%f", xoffset);
		// NSLog(@"%f", yoffset);
		// magnification = 1;
		// xoffset = 0;
		// yoffset = 0;
		
	}
	
	
	boxNumber = 0;
	
	while (boxNumber < 200) {
		
		range1 = [outputString rangeOfString:@"Page:"];
		if (range1.location == NSNotFound)
			break;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 5;
		range2.length = lineEndIndex - startIndex - 5;
		paramString = [outputString substringWithRange: range2];
		pageNumber[boxNumber] = [paramString integerValue];
		if (boxNumber == 0)
			initialFirstPage = pageNumber[boxNumber];
		if (pageNumber[boxNumber] == initialFirstPage)
			firstPage[boxNumber] = YES;
		else
			firstPage[boxNumber] = NO;
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		range1 = [outputString rangeOfString:@"x:"];
		if (range1.location == NSNotFound)
			break;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 2;
		range2.length = lineEndIndex - startIndex - 2;
		paramString = [outputString substringWithRange: range2];
		xNumber[boxNumber] = [paramString integerValue] * magnification + xoffset;	
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		range1 = [outputString rangeOfString:@"y:"];
		if (range1.location == NSNotFound)
			break;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 2;
		range2.length = lineEndIndex - startIndex - 2;
		paramString = [outputString substringWithRange: range2];
		yNumber[boxNumber] = [paramString integerValue] * magnification + yoffset;	
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		range1 = [outputString rangeOfString:@"h:"];
		if (range1.location == NSNotFound)
			break;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 2;
		range2.length = lineEndIndex - startIndex - 2;
		paramString = [outputString substringWithRange: range2];
		hNumber[boxNumber] = [paramString integerValue] * magnification + xoffset;	
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		range1 = [outputString rangeOfString:@"v:"];
		if (range1.location == NSNotFound)
			break;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 2;
		range2.length = lineEndIndex - startIndex - 2;
		paramString = [outputString substringWithRange: range2];
		vNumber[boxNumber] = [paramString integerValue] * magnification + yoffset;	
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		range1 = [outputString rangeOfString:@"W:"];
		if (range1.location == NSNotFound)
			break;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 2;
		range2.length = lineEndIndex - startIndex - 2;
		paramString = [outputString substringWithRange: range2];
		WNumber[boxNumber] = [paramString integerValue] * magnification;	
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		range1 = [outputString rangeOfString:@"H:"];
		if (range1.location == NSNotFound)
			break;
		[outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
		range2.location = startIndex + 2;
		range2.length = lineEndIndex - startIndex - 2;
		paramString = [outputString substringWithRange: range2];
		HNumber[boxNumber] = [paramString integerValue] * magnification;	
		outputString = [outputString substringFromIndex: lineEndIndex];
		
		boxNumber++;
	}
	
	if (boxNumber == 0)
		return NO;
	
	
	
	// Next, get the text inside these various boxes and under the "index point" 
	
	
	
	i = 0;
	while (i < boxNumber) {
		thePage = [[self.pdfKitWindow.activeView document] pageAtIndex: (pageNumber[i] - 1)];
		pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
		
		Param = 65536;
		aPoint.x = xNumber[i]/Param;
		// aPoint.x = xNumber[i]; in version 1.2
		aPoint.y = pageSize.size.height - yNumber[i]/Param;
		//aPoint.y = pageSize.size.height - yNumber[i]; in version 1.2
		theNumber = [thePage characterIndexAtPoint:aPoint];
		pageString = [thePage string];
		theLocation = theNumber - 2;
		if (theLocation < 0)
			theLocation = 0;
		theRange.location = theLocation;
		if ((theLocation + 5) < [pageString length])
			theRange.length = 5;
		else
			theRange.length = [pageString length] - theLocation;
		theRanges[i] = theRange;
		theText[i] = [pageString substringWithRange:theRange];
		
		i++;
	}
	
	
	//  Next get the text where the mouse was clicked and see if that text is inside one of these boxes.
	// If so, declare victory. 
	
	
	
	if (fileName == nil)
		newDocument = self;
	else {
		id newURL = [NSURL fileURLWithPath: fileName];
		newDocument = [[TSDocumentController sharedDocumentController] documentForURL:newURL];
	}
	if (newDocument == nil)
		return NO;
	myLineRange = [newDocument lineRange: line];
	sourceLineString = [[aTextView string] substringWithRange: myLineRange];
	// NSLog(sourceLineString);
	searchIndex = idx - myLineRange.location;
	
	i = 0;
	while (i < boxNumber) {
		theRange = [sourceLineString rangeOfString: theText[i]];
		if ((theRange.location != NSNotFound) && (theRange.location <= (searchIndex + 5)) && (searchIndex < (theRange.location + theRange.length + 5))) {
			
			thePage = [[self.myPDFKitView document] pageAtIndex: (pageNumber[i] - 1)];
			theSelection = [thePage selectionForRange: theRanges[i]];
			myOval = [theSelection boundsForPage:thePage];
			pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
			Param = 65536;
			[(MyPDFKitView *)self.pdfKitWindow.activeView setIndexForMark: (pageNumber[i] - 1)];
			[(MyPDFKitView *)self.pdfKitWindow.activeView setBoundsForMark: myOval];
			[(MyPDFKitView *)self.pdfKitWindow.activeView setDrawMark: YES];
			[self.pdfKitWindow.activeView goToPage: thePage];
			[self.pdfKitWindow.activeView setCurrentSelection: theSelection];
			[(MyPDFKitView *)self.pdfKitWindow.activeView scrollSyncSelectionToVisible:self];
			[self.pdfKitWindow.activeView setCurrentSelection: nil];
			[self.pdfKitWindow.activeView display];
            if (! useFullSplitWindow)
                [self.pdfKitWindow makeKeyAndOrderFront:self];
			
			return YES;
		}
		i++;
	}
	
	
	
	// In case of failure, guess the full box where the text occurs. 
	
	
	thePage = [[self.myPDFKitView document] pageAtIndex: (pageNumber[0] - 1)];
	pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
	
	
	Param = 65536;
	myOval.size.height = HNumber[0] / Param + 10; myOval.size.width = WNumber[0]/ Param + 10;
	myOval.origin.x = hNumber[0] / Param - 5; myOval.origin.y = pageSize.size.height - vNumber[0]/ Param - 5;
	
	theSelection = [thePage selectionForRange: theRanges[0]];
	i = 1;
	while (i < boxNumber) {
		if (firstPage[i]) {
			anotherRect.size.height = HNumber[i] / Param + 10; anotherRect.size.width = WNumber[i]/ Param + 10;
			anotherRect.origin.x = hNumber[i] / Param - 5; anotherRect.origin.y = pageSize.size.height - vNumber[i]/ Param - 5;
			if (NSIntersectsRect(myOval, anotherRect))
				myOval = NSUnionRect(myOval, anotherRect);
		}
		i++;
	}
	
	[(MyPDFKitView *)self.pdfKitWindow.activeView setIndexForMark: (initialFirstPage - 1)];
	[(MyPDFKitView *)self.pdfKitWindow.activeView setBoundsForMark: myOval];
	[(MyPDFKitView *)self.pdfKitWindow.activeView setDrawMark: YES];
	[self.pdfKitWindow.activeView goToPage: thePage];
	
	[self.pdfKitWindow.activeView goToPage: thePage];
	[self.pdfKitWindow.activeView setCurrentSelection: theSelection];
	
	[(MyPDFKitView *)self.pdfKitWindow.activeView scrollSyncSelectionToVisible:self];
	[self.pdfKitWindow.activeView setCurrentSelection: nil];
	[self.pdfKitWindow.activeView display];
	
	if (! useFullSplitWindow)
        [self.pdfKitWindow makeKeyAndOrderFront:self];
	
	return YES;
	
	
	return YES;
	
}

*/


- (BOOL)doPreviewSyncTeXWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView;
{
	// NSDate          *myDate;
	// NSString		*enginePath;
	// NSString		*mainSourceString;
	// NSString		*inputString;
	// NSString		*pdfPreviewString;
	// NSString		*lineString;
	// NSString		*indexString;
	// NSString		*fileString;
	// NSNumber		*lineNumber, *indexNumber;
	// NSMutableArray	*args;
	// NSRange			myRange;
	// NSRange			range1, range2;
	//  NSString		*paramString;
	int				pageNumber[200];
	float			hNumber[200], vNumber[200], WNumber[200], HNumber[200]; //, xNumber[200], yNumber[200];
	// NSString		*theText[200];
	// NSRange			theRanges[200];
	BOOL			firstPage[200];
	int				initialFirstPage;
	int				boxNumber;
	// float			Param;
	// unsigned		startIndex, lineEndIndex, contentsEndIndex;
	NSRect			myOval;
	PDFPage			*thePage;
	int				i;
	// NSString		*pageString;
	// NSPoint			aPoint;
	// int				theNumber, theLocation;
	// NSRange			theRange;
	// NSRange			myLineRange;
	// NSString		*sourceLineString;
	// TSDocument		*newDocument;
	// int				searchIndex;
	PDFSelection	*theSelection;
    NSRect          pageSize;
	// NSRect			anotherRect;
	NSString		*mySyncTeXFileName; //, *mySyncTeX;
	// float			magnification;
	// float			xoffset, yoffset;
	const char		*name;
	// NSString		*pathString;
	NSString		*rootFile, *rootPath, *theFile;
	float			h, v, width, height;
    PDFPage         *aPage;
    NSInteger       theindex;
    NSRect          tempSyncRect;
    
    
    // An Illustrator file shown as a PDF neither starts nor receives a sync.
    if ([self isIllustratorPreview] || [self isSpreadCombineResult])
        return NO;
    if (self.useConTeXtSyncParser)
        return [self doPreviewSyncTeXWithFilenameConTeXt:fileName andLine:line andCharacterIndex:idx andTextView:aTextView];
    
    else if (self.useOldSyncParser)
        return [self doPreviewSyncTeXWithFilenameOld:fileName andLine:line andCharacterIndex:idx andTextView:aTextView];
    
    
	// THIS IS ACTIVE
	
	// rootFile = [self fileName]; // root document
    rootFile = [[self fileURL] path];
	rootPath = [rootFile stringByDeletingLastPathComponent]; //path to root document
	
	if (fileName == NULL)
		theFile = rootFile;
	else 
		theFile = fileName; //file we want to sync; this is always a full path
    
	// NSLog(@"Using New Source->Output Sync");
	if (! rootFile)
		return NO;
	mySyncTeXFileName = [[rootFile stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
	
	if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
	{ 
		mySyncTeXFileName = [[rootFile stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
		if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
			return NO;
	}
    
 	
	if (scanner == NULL)
		return NO;
	
    name = TSSyncTeXInputNameForSource(scanner, theFile, rootPath);
    if (!name)
        return NO;
    synctex_node_p node;

	boxNumber = 0;
    
 //   NSLog(@"got here");
    aPage = self.myPDFKitView.currentPage;
    theindex = [[self.myPDFKitView document] indexForPage: aPage];
//  NSLog(@"thePageNumberIs %d", (long)theindex);
    
    
	
	if (synctex_display_query(scanner, name, (int)line, 0, (int)theindex) > 0) {  //last argument = page_hint
		int page = -1;
		
		
		while (((node = synctex_scanner_next_result(scanner)) != NULL) && (boxNumber < 200)) {
			if (page == -1) {
				page = synctex_node_page(node);
				thePage = [[self.myPDFKitView document] pageAtIndex: (page - 1)];
				pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
            }
			if (synctex_node_page(node) != page)
				continue;
			// x = synctex_node_box_visible_x(node);
			// y = synctex_node_box_visible_y(node);
			h = synctex_node_box_visible_h(node);
			v = synctex_node_box_visible_v(node) - synctex_node_box_visible_height(node);
			width = synctex_node_box_visible_width(node);
			height = synctex_node_box_visible_height(node) + synctex_node_box_visible_depth(node);
			
			myOval.size.height = HNumber[0]; 
			myOval.size.width = WNumber[0];
			myOval.origin.x = hNumber[0]; 
			myOval.origin.y = pageSize.size.height - vNumber[0] - myOval.size.height; //vNumber[0]; //pageSize.size.height - vNumber[0] - myOval.size.height;
            
			// The equations below define a rectangle, with origin (hNumber, vNumber) and size (WNumber, HNumber)
			
			hNumber[boxNumber] = h;
			vNumber[boxNumber] = pageSize.size.height - v - height; // v;
			WNumber[boxNumber] = width;
			HNumber[boxNumber] = height;
			pageNumber[boxNumber] = page;
			firstPage[boxNumber] = YES;
			boxNumber++;
			
		}
		
	}
	
	if (boxNumber == 0)
		return NO;
	
	
	[(MyPDFKitView *)self.pdfKitWindow.activeView setNumberSyncRect:boxNumber];
	
	i = 0;
	while (i < boxNumber) {
		[(MyPDFKitView *)self.pdfKitWindow.activeView setSyncRect: i originX: hNumber[i] originY: vNumber[i] width: WNumber[i] height: HNumber[i]];
        tempSyncRect.origin.x = hNumber[i]; tempSyncRect.origin.y = vNumber[i]; tempSyncRect.size.width = WNumber[i]; tempSyncRect.size.height = HNumber[i];
		i++;
	}
    
    
    
    /*
     // First, get the synctex information 
     // GET SYNCTEX INFO	
     
     
     if (synctexTask != nil) {
     [synctexTask terminate];
     myDate = [NSDate date];
     while (([synctexTask isRunning]) && ([myDate timeIntervalSinceDate:myDate] < 0.5)) ;
     [synctexTask release];
     [synctexPipe release];
     synctexTask = nil;
     synctexPipe = nil;
     }
     
     synctexTask = [[NSTask alloc] init];
     mainSourceString = [self fileName]; // note: this will be the root document when the doPeviewSyncTeXWithFilename is called
     [synctexTask setCurrentDirectoryPath: [mainSourceString stringByDeletingLastPathComponent]];
     synctexPipe = [[NSPipe pipe] retain];
     synctexHandle = [synctexPipe fileHandleForReading];
     [synctexTask setStandardOutput: synctexPipe];
     enginePath = [[NSBundle mainBundle] pathForResource:@"synctex" ofType:nil];
     // enginePath = [[NSBundle mainBundle] pathForResource:@"synctexviewwrap" ofType:nil inDirectory:@"Shellscripts"];
     [synctexTask setLaunchPath:enginePath];
     
     args = [NSMutableArray array];
     
     [args addObject: @"view"];
     [args addObject: @"-i"];
     
     
     
     lineNumber = [NSNumber numberWithInt: line];
     indexNumber = [NSNumber numberWithInt: idx];
     
     lineString = [lineNumber stringValue];
     indexString = [indexNumber stringValue];
     if (fileName == nil)
     fileString = [[self fileName] lastPathComponent];
     else {
     NSString *initialPart = [[[self fileName] stringByStandardizingPath] stringByDeletingLastPathComponent]; //get root complete path, minus root name
     initialPart = [initialPart stringByAppendingString:@"/"];
     myRange = [fileName rangeOfString: initialPart options:NSCaseInsensitiveSearch]; //see if this forms the first part of the source file's path
     if ((myRange.location == 0) && (myRange.length <= [fileName length])) {
     fileString = [fileName substringFromIndex: myRange.length]; //and remove it, so we have a relative path from root
     }
     else
     return NO;
     }
     
     pdfPreviewString = [[mainSourceString stringByDeletingPathExtension] stringByAppendingPathExtension: @"pdf"]; 
     
     inputString = [[[[lineString stringByAppendingString:@":"] stringByAppendingString: indexString] stringByAppendingString:@":"] stringByAppendingString: fileString]; 
     
     [args addObject: inputString];
     [args addObject: @"-o"];
     [args addObject: pdfPreviewString];
     
     
     
     
     [synctexTask setArguments:args];
     [synctexTask launch];
     
     
     
     
     NSData *myData = [synctexHandle readDataToEndOfFile];
     NSString *outputString = [[NSString alloc] initWithData: myData encoding: NSASCIIStringEncoding];
     
     if (synctexTask != nil) {
     [synctexTask terminate];
     myDate = [NSDate date];
     while (([synctexTask isRunning]) && ([myDate timeIntervalSinceDate:myDate] < 0.5)) ;
     [synctexTask release];
     [synctexPipe release];
     synctexTask = nil;
     synctexPipe = nil;
     }
     
     // NSLog(outputString);
     
     
     
     // Next, digest this information 
     // DIGEST SYNCTEX INFO	
     
     
     range1 =  [outputString rangeOfString:@"SyncTeX result begin"];
     if (range1.location == NSNotFound)
     return NO;
     outputString = [outputString substringFromIndex: (range1.location + 20)];
     
     
     // BEGIN ADDITIONS
     range1 = [outputString rangeOfString: @"Magnification:"];
     if (range1.location == NSNotFound) {
     
     magnification = 1;
     xoffset = 0;
     yoffset = 0;
     }
     
     else {
     // range1 = [outputString rangeOfString: @"Magnification:"];
     // if (range1.location == NSNotFound)
     // 	return NO;
     
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 14;
     range2.length = lineEndIndex - startIndex - 14;
     paramString = [outputString substringWithRange: range2];
     magnification = [paramString floatValue];
     // NSLog(@"%f", magnification);
     magnification = magnification / .0000152018;
     // NSLog(paramString);
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     range1 = [outputString rangeOfString:@"XOffset:"];
     if (range1.location == NSNotFound)
     return NO;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 8;
     range2.length = lineEndIndex - startIndex - 8;
     paramString = [outputString substringWithRange: range2];
     // NSLog(paramString);
     xoffset = [paramString intValue];
     // NSLog(@"%f", xoffset);
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     range1 = [outputString rangeOfString:@"YOffset:"];
     if (range1.location == NSNotFound)
     return NO;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 8;
     range2.length = lineEndIndex - startIndex - 8;
     paramString = [outputString substringWithRange: range2];
     // NSLog(paramString);
     yoffset = [paramString intValue];
     // NSLog(@"%f", yoffset);
     outputString = [outputString substringFromIndex: lineEndIndex];
     xoffset = xoffset * 65536;
     yoffset = yoffset * 65536;
     // NSLog([NSString stringWithFormat:@"xoffset %d", xoffset]);
     
     // NSLog(@"yes, here");
     // NSLog(@"%f", magnification);
     // NSLog(@"%f", xoffset);
     // NSLog(@"%f", yoffset);
     // magnification = 1;
     // xoffset = 0;
     // yoffset = 0;
     
     }
     
     */
	
    /*	
     boxNumber = 0;
     
     while (boxNumber < 200) {
     
     range1 = [outputString rangeOfString:@"Page:"];
     if (range1.location == NSNotFound)
     break;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 5;
     range2.length = lineEndIndex - startIndex - 5;
     paramString = [outputString substringWithRange: range2];
     pageNumber[boxNumber] = [paramString intValue];
     if (boxNumber == 0)
     initialFirstPage = pageNumber[boxNumber];
     if (pageNumber[boxNumber] == initialFirstPage)
     firstPage[boxNumber] = YES;
     else
     firstPage[boxNumber] = NO;
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     range1 = [outputString rangeOfString:@"x:"];
     if (range1.location == NSNotFound)
     break;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 2;
     range2.length = lineEndIndex - startIndex - 2;
     paramString = [outputString substringWithRange: range2];
     xNumber[boxNumber] = [paramString intValue] * magnification + xoffset;	
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     range1 = [outputString rangeOfString:@"y:"];
     if (range1.location == NSNotFound)
     break;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 2;
     range2.length = lineEndIndex - startIndex - 2;
     paramString = [outputString substringWithRange: range2];
     yNumber[boxNumber] = [paramString intValue] * magnification + yoffset;	
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     range1 = [outputString rangeOfString:@"h:"];
     if (range1.location == NSNotFound)
     break;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 2;
     range2.length = lineEndIndex - startIndex - 2;
     paramString = [outputString substringWithRange: range2];
     hNumber[boxNumber] = [paramString intValue] * magnification + xoffset;	
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     range1 = [outputString rangeOfString:@"v:"];
     if (range1.location == NSNotFound)
     break;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 2;
     range2.length = lineEndIndex - startIndex - 2;
     paramString = [outputString substringWithRange: range2];
     vNumber[boxNumber] = [paramString intValue] * magnification + yoffset;	
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     range1 = [outputString rangeOfString:@"W:"];
     if (range1.location == NSNotFound)
     break;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 2;
     range2.length = lineEndIndex - startIndex - 2;
     paramString = [outputString substringWithRange: range2];
     WNumber[boxNumber] = [paramString intValue] * magnification;	
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     range1 = [outputString rangeOfString:@"H:"];
     if (range1.location == NSNotFound)
     break;
     [outputString getLineStart: &startIndex   end: &lineEndIndex  contentsEnd: &contentsEndIndex  forRange: range1];
     range2.location = startIndex + 2;
     range2.length = lineEndIndex - startIndex - 2;
     paramString = [outputString substringWithRange: range2];
     HNumber[boxNumber] = [paramString intValue] * magnification;	
     outputString = [outputString substringFromIndex: lineEndIndex];
     
     boxNumber++;
     }
     
     if (boxNumber == 0)
     return NO;
     
     */	
	
	// Next, get the text inside these various boxes and under the "index point" 
	
	
    /*	
     i = 0;
     while (i < boxNumber) {
     thePage = [[self.pdfKitWindow.activeView document] pageAtIndex: (pageNumber[i] - 1)];
     pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
     
     Param = 65536;
     aPoint.x = xNumber[i]/Param;
     // aPoint.x = xNumber[i]; in version 1.2
     aPoint.y = pageSize.size.height - yNumber[i]/Param;
     //aPoint.y = pageSize.size.height - yNumber[i]; in version 1.2
     theNumber = [thePage characterIndexAtPoint:aPoint];
     pageString = [thePage string];
     theLocation = theNumber - 2;
     if (theLocation < 0)
     theLocation = 0;
     theRange.location = theLocation;
     if ((theLocation + 5) < [pageString length])
     theRange.length = 5;
     else
     theRange.length = [pageString length] - theLocation;
     theRanges[i] = theRange;
     theText[i] = [pageString substringWithRange:theRange];
     
     i++;
     }
     
     
     // Next get the text where the mouse was clicked and see if that text is inside one of these boxes.
     // If so, declare victory. 
     
     
     
     if (fileName == nil)
     newDocument = self;
     else {
     id newURL = [NSURL fileURLWithPath: fileName];
     newDocument = [[TSDocumentController sharedDocumentController] documentForURL:newURL];
     }
     if (newDocument == nil)
     return NO;
     myLineRange = [newDocument lineRange: line];
     sourceLineString = [[aTextView string] substringWithRange: myLineRange];
     // NSLog(sourceLineString);
     searchIndex = idx - myLineRange.location;
     
     i = 0;
     while (i < boxNumber) {
     theRange = [sourceLineString rangeOfString: theText[i]];
     if ((theRange.location != NSNotFound) && (theRange.location <= (searchIndex + 5)) && (searchIndex < (theRange.location + theRange.length + 5))) {
     
     thePage = [[self.myPDFKitView document] pageAtIndex: (pageNumber[i] - 1)];
     theSelection = [thePage selectionForRange: theRanges[i]];
     myOval = [theSelection boundsForPage:thePage];
     pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
     Param = 65536;
     [(MyPDFKitView *)self.pdfKitWindow.activeView setIndexForMark: (pageNumber[i] - 1)];
     [(MyPDFKitView *)self.pdfKitWindow.activeView setBoundsForMark: myOval];
     [(MyPDFKitView *)self.pdfKitWindow.activeView setDrawMark: YES];
     [self.pdfKitWindow.activeView goToPage: thePage];
     [self.pdfKitWindow.activeView setCurrentSelection: theSelection];
     [(MyPDFKitView *)self.pdfKitWindow.activeView scrollSyncSelectionToVisible:self];
     [self.pdfKitWindow.activeView setCurrentSelection: nil];
     [self.pdfKitWindow.activeView display];
     if (! useFullSplitWindow)
        [self.pdfKitWindow makeKeyAndOrderFront:self];
     
     return YES;
     }
     i++;
     }
     
     
     
     // In case of failure, guess the full box where the text occurs. 
     
     */	
	initialFirstPage = pageNumber[0];
	thePage = [[self.myPDFKitView document] pageAtIndex: (pageNumber[0] - 1)];
	pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
	
	
	myOval.size.height = HNumber[0]; 
	myOval.size.width = WNumber[0];
	myOval.origin.x = hNumber[0]; 
	myOval.origin.y = vNumber[0];
    
    if (atLeastElCapitan) {
        myOval.size.height = myOval.size.height + 40.0;
        myOval.origin.y = myOval.origin.y - 20.0;
    }
    
    // NSLog(@"The dimensions are %f and %f and %f and %f.", myOval.size.height, myOval.size.width, myOval.origin.x, myOval.origin.y);
    
    if ((HNumber[0] < 0.1) || (WNumber[0] <= 0.1))
		theSelection = NULL;
	else 
		theSelection = [thePage selectionForRect: myOval];

	
    //	theSelection = [thePage selectionForRange: theRanges[0]];
	// theSelection = [thePage selectionForRect: myOval];
	i = 1;
    //	while (i < boxNumber) {
    //		if (firstPage[i]) {
	//		anotherRect.size.height = HNumber[i] / Param + 10; anotherRect.size.width = WNumber[i]/ Param + 10;
	//		anotherRect.origin.x = hNumber[i] / Param - 5; anotherRect.origin.y = pageSize.size.height - vNumber[i]/ Param - 5;
	//		if (NSIntersectsRect(myOval, anotherRect))
	//			myOval = NSUnionRect(myOval, anotherRect);
    //		}
    //		i++;
    //	}
	
	//	while (i < boxNumber) {
	//		if (firstPage[i]) {
	//		anotherRect.size.height = HNumber[i] / Param + 10; anotherRect.size.width = WNumber[i]/ Param + 10;
	//		anotherRect.origin.x = hNumber[i] / Param - 5; anotherRect.origin.y = pageSize.size.height - vNumber[i]/ Param - 5;
	//		if (NSIntersectsRect(myOval, anotherRect))
	//			myOval = NSUnionRect(myOval, anotherRect);
	//		}
	//		i++;
	//	}
	
	[(MyPDFKitView *)self.pdfKitWindow.activeView setIndexForMark: (initialFirstPage - 1)];
	[(MyPDFKitView *)self.pdfKitWindow.activeView setBoundsForMark: myOval];
	[(MyPDFKitView *)self.pdfKitWindow.activeView setDrawMark: YES];
	[self.pdfKitWindow.activeView goToPage: thePage];
    
    // START OF SCROLL FIX AND EXPERIMENTATION
    
    [self.pdfKitWindow.activeView setCurrentSelection: NULL];
    
    /* More ambitious project, currently abandoned
     
    float bottomCorrection;
    float topCorrection;
    bottomCorrection = -60;
    topCorrection = 120;
    tempSyncRect.origin.y = tempSyncRect.origin.y + bottomCorrection;
    tempSyncRect.size.height = tempSyncRect.size.height + topCorrection;
    doScroll = YES;
    NSRect theVisibleRect = [[self.pdfKitWindow.activeView documentView] visibleRect];
    NSRect myTempSyncRect = [self.pdfKitWindow.activeView convertRect: tempSyncRect fromPage: thePage];
    NSPoint aTempPoint = [[self.pdfKitWindow.activeView documentView] convertPoint: myTempSyncRect.origin fromView: self.pdfKitWindow.activeView];
    myTempSyncRect.origin = aTempPoint;
 //   NSLog(@"The visible rect origin is %f and %f", theVisibleRect.origin.x, theVisibleRect.origin.y);
 //   NSLog(@"The temp Sync rect origin is %f and %f", myTempSyncRect.origin.x, myTempSyncRect.origin.y);
 
//    if ((aTempPoint.y >= theVisibleRect.origin.y) && ((aTempPoint.y + myTempSyncRect.size.height) <= (theVisibleRect.origin.y + theVisibleRect.size.height)))
//        doScroll = NO;
    
    NSLog(@"The tempSyncRect origin y is %f", aTempPoint.y);
    NSLog(@"The visibleRect origin y is %f", theVisibleRect.origin.y);
    newTempSyncRect = tempSyncRect;
    newTempSyncRect.origin.y = tempSyncRect.origin.y - 30;
    newTempSyncRect.size.height = tempSyncRect.size.height + 60;
 
    tempSyncRect = newTempSyncRect;
 */
    
    
    theSelection = [thePage selectionForRect: tempSyncRect];
    // Where no text is there (a picture, for example), PDFKit may give a selection without bounds.
    if (theSelection != NULL && NSIsEmptyRect([theSelection boundsForPage: thePage]))
        theSelection = NULL;
    [self.pdfKitWindow.activeView setCurrentSelection: theSelection];
    
    if (theSelection != NULL)
    {
        [(MyPDFKitView *)self.pdfKitWindow.activeView scrollSyncSelectionToVisible:self];
    }
    else
        // No text there (a picture, for example): the place of the mark.
        [(MyPDFKitView *)self.pdfKitWindow.activeView showSyncResult: tempSyncRect onPage: thePage];
    
    if (theSelection != NULL) {
        [self.pdfKitWindow.activeView setCurrentSelection: nil];
    
    // END OF SCROLL FIX AND EXPERIMENTATION
	
    
// SECONDCOLOR
      //  [theSelection setColor: [NSColor yellowColor]];
      //  [self.pdfKitWindow.activeView setCurrentSelection: theSelection];
      //  [self.pdfKitWindow.activeView scrollSelectionToVisible:self];
        if (atLeastSierra)
            ;
        else
            [self.pdfKitWindow.activeView setCurrentSelection: nil];
        }
    
	[self.pdfKitWindow.activeView display];
	
	if (! useFullSplitWindow)
            [self.pdfKitWindow makeKeyAndOrderFront:self];
	else
	    [self revealFullSplitSide: NO];
	
	return YES;
	
	
	return YES;
	
}


- (void)doPreviewSyncTeXExternalWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx
{
    int                pageNumber[200];
    float            hNumber[200], vNumber[200], WNumber[200], HNumber[200]; //, xNumber[200], yNumber[200];
    BOOL            firstPage[200];
    int                initialFirstPage;
    int                boxNumber;
    NSRect            myOval;
    PDFPage            *thePage;
    int                i;
    PDFSelection    *theSelection;
    NSRect          pageSize;
    NSString        *mySyncTeXFileName; //, *mySyncTeX;
    const char        *name;
    NSString        *rootFile, *rootPath, *theFile;
    float            h, v, width, height;
    PDFPage         *aPage;
    NSInteger       theindex;
    
    
    // An Illustrator file shown as a PDF neither starts nor receives a sync, nor sends one to an editor.
    if ([self isIllustratorPreview] || [self isSpreadCombineResult])
        return;
    if (self.useConTeXtSyncParser)
    {
 //       NSLog(@"using ConTeXt Sync Parwer for External");
        [self doPreviewSyncTeXExternalWithFilenameConTeXt:fileName andLine:line andCharacterIndex: idx];
        return;
    }
    
    
    rootFile = [[self fileURL] path];
    rootPath = [rootFile stringByDeletingLastPathComponent]; //path to root document
    
    theFile = fileName; //file we want to sync; this is always a full path
    
    // NSLog(@"Using New Source->Output Sync");
    if (! rootFile)
        return;
    mySyncTeXFileName = [[rootFile stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
    
    if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
    {
        mySyncTeXFileName = [[rootFile stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
        if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
            return;
    }
    
    [self allocateSyncScanner];
    
    name = TSSyncTeXInputNameForSource(scanner, theFile, rootPath);
    if (!name)
        return;
    synctex_node_p node;

    boxNumber = 0;
    
    //   NSLog(@"got here");
    aPage = self.myPDFKitView.currentPage;
    theindex = [[self.myPDFKitView document] indexForPage: aPage];
    //  NSLog(@"thePageNumberIs %d", (long)theindex);
    
    
    
    if (synctex_display_query(scanner, name, (int)line, 0, (int)theindex) > 0) {  //last argument = page_hint
        int page = -1;
        
        
        while (((node = synctex_scanner_next_result(scanner)) != NULL) && (boxNumber < 200)) {
            if (page == -1) {
                page = synctex_node_page(node);
                thePage = [[self.myPDFKitView document] pageAtIndex: (page - 1)];
                pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
            }
            if (synctex_node_page(node) != page)
                continue;
            // x = synctex_node_box_visible_x(node);
            // y = synctex_node_box_visible_y(node);
            h = synctex_node_box_visible_h(node);
            v = synctex_node_box_visible_v(node) - synctex_node_box_visible_height(node);
            width = synctex_node_box_visible_width(node);
            height = synctex_node_box_visible_height(node) + synctex_node_box_visible_depth(node);
            
            myOval.size.height = HNumber[0];
            myOval.size.width = WNumber[0];
            myOval.origin.x = hNumber[0];
            myOval.origin.y = pageSize.size.height - vNumber[0] - myOval.size.height; //vNumber[0]; //pageSize.size.height - vNumber[0] - myOval.size.height;
            
            // The equations below define a rectangle, with origin (hNumber, vNumber) and size (WNumber, HNumber)
            
            hNumber[boxNumber] = h;
            vNumber[boxNumber] = pageSize.size.height - v - height; // v;
            WNumber[boxNumber] = width;
            HNumber[boxNumber] = height;
            pageNumber[boxNumber] = page;
            firstPage[boxNumber] = YES;
            boxNumber++;
            
        }
        
    }
    
    if (boxNumber == 0)
        return;
    
    
    [(MyPDFKitView *)self.pdfKitWindow.activeView setNumberSyncRect:boxNumber];
    
    i = 0;
    while (i < boxNumber) {
        [(MyPDFKitView *)self.pdfKitWindow.activeView setSyncRect: i originX: hNumber[i] originY: vNumber[i] width: WNumber[i] height: HNumber[i]];
        i++;
    }
    
    
  
    initialFirstPage = pageNumber[0];
    thePage = [[self.myPDFKitView document] pageAtIndex: (pageNumber[0] - 1)];
    pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
    
    
    myOval.size.height = HNumber[0];
    myOval.size.width = WNumber[0];
    myOval.origin.x = hNumber[0];
    myOval.origin.y = vNumber[0];
    
    if (atLeastElCapitan) {
        myOval.size.height = myOval.size.height + 40.0;
        myOval.origin.y = myOval.origin.y - 20.0;
    }
    
    // NSLog(@"The dimensions are %f and %f and %f and %f.", myOval.size.height, myOval.size.width, myOval.origin.x, myOval.origin.y);
    
    if ((HNumber[0] < 0.1) || (WNumber[0] <= 0.1))
        theSelection = NULL;
    else
        theSelection = [thePage selectionForRect: myOval];
    
    
    i = 1;
     
    [(MyPDFKitView *)self.pdfKitWindow.activeView setIndexForMark: (initialFirstPage - 1)];
    [(MyPDFKitView *)self.pdfKitWindow.activeView setBoundsForMark: myOval];
    [(MyPDFKitView *)self.pdfKitWindow.activeView setDrawMark: YES];
    [self.pdfKitWindow.activeView goToPage: thePage];
    
    [self.pdfKitWindow.activeView goToPage: thePage];
    // The result right below the toolbar, in the box shown (Preview › Page Box).
    [(MyPDFKitView *)self.pdfKitWindow.activeView showSyncResult: myOval onPage: thePage];
    
    // SECONDCOLOR
    if (theSelection != NULL) {
        [self.pdfKitWindow.activeView setCurrentSelection: nil];
        //  [theSelection setColor: [NSColor yellowColor]];
        //  [self.pdfKitWindow.activeView setCurrentSelection: theSelection];
        //  [self.pdfKitWindow.activeView scrollSelectionToVisible:self];
        if (atLeastSierra)
            ;
        else
            [self.pdfKitWindow.activeView setCurrentSelection: nil];
    }
    
    [self.pdfKitWindow.activeView display];
    
    if (! useFullSplitWindow)
        [self.pdfKitWindow makeKeyAndOrderFront:self];
    
    
}


@end
