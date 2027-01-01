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
 * $Id: TSDocument-RootFile.m 260 2007-08-08 22:51:09Z richard_koch $
 *
 */


#import "TSDocument.h"
#import "globals.h"
#import "TSEncodingSupport.h"
#import "TSTextEditorWindow.h"
#import "NSString-Extras.h"
#import "TSRootFileResolver.h"
#import "TSDocumentController.h"

@implementation TSDocument (RootFile)

/*
- (id) rootDocument
{
	return rootDocument;
}
*/

// This file comes back to the front once its root file, opened with it, has come up.
- (void)bringSourceWindowFront
{
	NSWindow *window = useFullSplitWindow ? fullSplitWindow : textWindow;
	if (window.isVisible)
		[window makeKeyAndOrderFront: nil];
}

- (BOOL) checkRootFile: (NSString *)nameString forTask:(NSInteger)task
{
	NSArray 			*wlist;
	NSEnumerator 		*en;
	id                      obj;
	NSDocumentController    *dc;

	// An Illustrator file named as the root is shown as a PDF: it is never typeset, nor are its aux files trashed.
	if ((task == RootForTexing || task == RootForTrashAUX) && [nameString.pathExtension.lowercaseString isEqualToString: @"ai"]) {
		NSBeep();
		if (task == RootForTexing) {
			taskDone = YES;
			[self endScriptTypesetRunRefusedForAnnotations:NO];
		}
		return YES;
	}

	// is the document open?
	wlist = [NSApp orderedDocuments];
	en = [wlist objectEnumerator];
	while ((obj = [en nextObject])) {
		// TODO: Consider using [obj isMemberOfClass:[TSDocument class]] here
		if ([[obj windowNibName] isEqualToString:@"TSDocument"]) {
            BOOL isRootFileWindow = [SUD boolForKey:AutomaticUTF8MACtoUTF8ConversionKey] ?
                                        [[[[obj fileURL] path] normalizedStringWithModifiedNFC] isEqualToString:[nameString normalizedStringWithModifiedNFC]] :
                                        [[[obj fileURL] path] isEqualToString:nameString];

            BOOL usingFullSplitWindow = NO;
            if (isRootFileWindow){
                id theTextWindow = [(TSDocument*)obj textWindow];
                if ([theTextWindow isMemberOfClass:[TSTextEditorWindow class]]) {
                    TSTextEditorWindow* theTextEditorWindow = (TSTextEditorWindow*)theTextWindow;
                    if ([theTextEditorWindow wasClosed]) {
                        isRootFileWindow = NO;
                    } else if ([(TSDocument*)obj useFullSplitWindow]) {
                        usingFullSplitWindow = YES;
                    }
                }
            }
            
            if (isRootFileWindow) {
				if (obj == self)
					return NO;
				self.rootDocument = obj;
				if (task == RootForConsole){
					[obj displayConsoleReturningTo:self.consolePendingReturnWindow];
				} else if (task == RootForLogFile){
					[obj displayLog:nil];
                } else if (task == RootForRedisplayLog){
					[obj reDisplayLog];
   				} else if (task == RootForPrinting) {
					[obj printDocument:nil];
				} else if (task == RootForPdfSync) {
					[obj doPreviewSyncWithFilename:[[self fileURL] path] andLine:pdfSyncLine andCharacterIndex:pdfCharacterIndex andTextView: textView];
				} else if (task == RootForSwitchWindow) {
					[obj setCallingWindow: textWindow];
                    if (usingFullSplitWindow) {
                        [obj readPendingAnnotatedPDF];
                        [[(TSDocument*)obj fullSplitWindow] makeKeyAndOrderFront:nil];
                    } else {
                        [obj bringPdfWindowFront];
                    }
				} else if (task == RootForTexing) {
					// Command-1 in the root preview returns to the file typeset from.
					[obj setCallingWindow: textWindow];
					// The keyboard returns to the file typesetting began in, not to the root.
					[obj takeTypesetRequestOptionsFrom: self];
			[obj takeTypesetReturnFrom: self];
					// The root typesets with the engine of this request, as it was asked for here.
					[obj continueTypesetRequestOf: self];
					[obj setTypesetReturnHandedOver: NO];
				} else if (task == RootForOpening) {
					/* This section was moved lower down for version 2.40
					 
					// added by Terada (from this line)
					NSRect activeWindowFrame = [[obj textWindow] frame];
					NSRect newFrame;
					NSScreen *screen = [NSScreen mainScreen];
					if(NSMinY(activeWindowFrame) + NSHeight([screen visibleFrame]) - NSHeight([screen frame]) + 20 < 0)
					{
						newFrame = NSMakeRect(NSMinX(activeWindowFrame) + 20, NSHeight([screen frame]), NSWidth(activeWindowFrame), NSHeight(activeWindowFrame));
					}
					else
					{
						newFrame = NSMakeRect(NSMinX(activeWindowFrame) + 20, NSMinY(activeWindowFrame) + 20, NSWidth(activeWindowFrame), NSHeight(activeWindowFrame));
					}
					
					[[obj textWindow] setFrame:newFrame display:YES];
					// added by Terada (until this line)
					*/
				} else if (task == RootForTrashAUX) {
					if (self.abortsRootBeforeTrash)
						[obj abortTypesettingOutputOnly:NO announcingIdle:NO];
					[obj trashAUXWithAggressiveness:aggressiveTrash];
				}
				return YES;
			}
		}
	}

	// The root is on its way, opened together with this file: it is not opened a second time.
	if (task == RootForOpening) {
		__weak TSDocument *weakSelf = self;
		TSDocumentController *controller = [TSDocumentController sharedTeXShopController];
		NSURL *rootURL = [NSURL fileURLWithPath:nameString];
		if ([controller documentForURL:rootURL] != self && [controller isOpeningDocumentAtURL:rootURL whenOpen:^(NSDocument *document) {
			TSDocument *strongSelf = weakSelf;
			if (strongSelf != nil && [document isKindOfClass:[TSDocument class]] && [[TSDocumentController sharedTeXShopController].documents containsObject:strongSelf])
				strongSelf.rootDocument = (TSDocument *)document;
		}])
			return YES;
	}

	// document not found, open document and typeset
	dc = [NSDocumentController sharedDocumentController];
	//	obj = [dc openDocumentWithContentsOfURL:[NSURL fileURLWithPath: nameString] display:YES error:NULL];
	obj = [[NSFileManager defaultManager] fileExistsAtPath:nameString] ? [dc openDocumentWithContentsOfURL:[NSURL fileURLWithPath: nameString] 
                                                                        display:YES error:NULL] : nil; // modified by Terada
	if (obj) {
		if (obj == self)
			return NO;
		// An Illustrator file opened as the root is the Preview this document shares, as when it was open.
		if ([obj isIllustratorPreview])
			self.rootDocument = obj;
		if (task == RootForPrinting) {
            
            if([SUD boolForKey:MiniaturizeRootFileKey])
                [[obj textWindow] performSelector:@selector(miniaturize:) withObject:self afterDelay:0];
			[obj printDocument:nil];
		} else if (task == RootForPdfSync) {
            if([SUD boolForKey:MiniaturizeRootFileKey])
                [[obj textWindow] performSelector:@selector(miniaturize:) withObject:self afterDelay:0];
			[obj doPreviewSyncWithFilename:[[self fileURL] path] andLine:pdfSyncLine andCharacterIndex:pdfCharacterIndex andTextView: textView];
		} else if (task == RootForTexing) {
			[obj setCallingWindow: textWindow];
            if([SUD boolForKey:MiniaturizeRootFileKey])
                [[obj textWindow] performSelector:@selector(miniaturize:) withObject:self afterDelay:0];
/*
			[obj printDocument:nil];
		} else if (task == RootForPdfSync) {
			[obj doPreviewSyncWithFilename:[[self fileURL] path] andLine:pdfSyncLine andCharacterIndex:pdfCharacterIndex andTextView: textView];
		} else if (task == RootForTexing) {
			// FIXME: The following code block exists twice in this function
*/
			// The keyboard returns to the file typesetting began in, not to the root.
			[obj takeTypesetRequestOptionsFrom: self];
			[obj takeTypesetReturnFrom: self];
			// The root typesets with the engine of this request, as it was asked for here.
			[obj continueTypesetRequestOf: self];
			[obj setTypesetReturnHandedOver: NO];
		} else if (task == RootForOpening) {
			// added by Terada (from this line) // This was moved here for version 2.40
			/*
             if([SUD integerForKey:DocumentWindowPosModeKey] == DocumentWindowPosSave){
				NSRect activeWindowFrame = [[obj textWindow] frame];
				NSScreen *screen = [NSScreen mainScreen];
				CGFloat minX = 20 + ((NSMinX(activeWindowFrame) + NSWidth(activeWindowFrame) + 20 > NSWidth([screen frame])) ? 0 : NSMinX(activeWindowFrame));
				CGFloat minY = (NSMinY(activeWindowFrame) + NSHeight([screen visibleFrame]) - NSHeight([screen frame]) + 20 < 0) ? NSHeight([screen frame]) : NSMinY(activeWindowFrame) - 20;
				NSRect newFrame = NSMakeRect(minX, minY, NSWidth(activeWindowFrame), NSHeight(activeWindowFrame));
				[[obj textWindow] setFrame:newFrame display:YES];
			}
             */
            
            if([SUD boolForKey:MiniaturizeRootFileKey])
                [[obj textWindow] performSelector:@selector(miniaturize:) withObject:self afterDelay:0];
            else
                [self performSelector:@selector(bringSourceWindowFront) withObject:nil afterDelay:0];
            // added by Terada (until this line)
        } else if (task == RootForSwitchWindow) {
            if([SUD boolForKey:MiniaturizeRootFileKey])
                [[obj textWindow] performSelector:@selector(miniaturize:) withObject:self afterDelay:0];
            [obj setCallingWindow: textWindow];
            [obj bringPdfWindowFront];
        } else if (task == RootForConsole || task == RootForLogFile) {
            self.rootDocument = obj;
            if([SUD boolForKey:MiniaturizeRootFileKey])
                [[obj textWindow] performSelector:@selector(miniaturize:) withObject:self afterDelay:0];
            if (task == RootForConsole)
                [obj displayConsoleReturningTo:self.consolePendingReturnWindow];
            else
                [obj displayLog:nil];
        } else if (task == RootForTrashAUX) {
			if (self.abortsRootBeforeTrash)
				[obj abortTypesettingOutputOnly:NO announcingIdle:NO];
			[obj trashAUXWithAggressiveness:aggressiveTrash];
		}
		return YES;
	} else {
		[self reportMissingRootFile: nameString forTask: task];
		// Nothing is typeset: a script waiting for it goes on.
		if (task == RootForTexing) {
			taskDone = YES;
			[self endScriptTypesetRunRefusedForAnnotations:NO];
		}
	}
        return YES;
}

// The root file named by "% !TEX root =" does not exist. NSUserNotification is no
// longer displayed on current macOS, so tell the user with a sheet on the document
// window instead; otherwise typesetting silently does nothing. Opening a document
// whose root file is missing stays quiet.
- (void)reportMissingRootFile: (NSString *)nameString forTask:(NSInteger)task
{
	if (task == RootForOpening)
		return;
	NSAlert *alert = [[NSAlert alloc] init];
	alert.alertStyle = NSAlertStyleWarning;
	alert.messageText = NSLocalizedString(@"The source LaTeX document cannot be found.", @"The source LaTeX document cannot be found.");
	alert.informativeText = nameString ?: @"";
	NSWindow *window = [self windowForSheet];
	if (window && !window.attachedSheet)
		[alert beginSheetModalForWindow: window completionHandler: nil];
	else
		[alert runModal];
}

/*
			// added by Terada (until this line)
			[[obj textWindow] miniaturize:self];
		} else if (task == RootForTrashAUX) {
			[obj trashAUXWithAggressiveness:aggressiveTrash];
		}
		return YES;
	} else {
		NSBeginAlertSheet(NSLocalizedString(@"The source LaTeX document cannot be found.", @"The source LaTeX document cannot be found."),
						  nil,nil,nil,nil,nil,nil,nil,nil,
						  @"Path Name: %@",nameString);
	}
	return YES;
}
*/

- (BOOL)checkMasterFile:(NSString *)theSource forTask:(NSInteger)task
{
	NSString                *home, *jobname;
	NSString                *nameString;
	TSRootFileSpecifier     *specifier;

	if (theSource == nil)
		return NO;

	// load home path and jobname
	home = [[[self fileURL] path] stringByDeletingLastPathComponent];
	jobname = [[[[self fileURL] path] lastPathComponent] stringByDeletingPathExtension];

	// see if there is a parent document: "% !TEX root =" in the first 20 lines, or the old "%SourceDoc "
	specifier = [TSRootFileResolver specifierInSource:theSource
	                                allowingSourceDoc:[SUD boolForKey:UseOldHeadingCommandsKey]];

	// A typeset or Command-1 given in this window makes it the calling window
	// again, replacing a window of another file that typeset this one as root.
	if (self.directRootCommand && ((task == RootForSwitchWindow) || (task == RootForTexing)))
		[self setCallingWindow: textWindow];
	self.directRootCommand = NO;

    if(task == RootForOpening && ![SUD boolForKey:AutoOpenRootFileKey])
        return NO;


	if (specifier) {

		nameString = [self
			decodeFile:specifier.value
			  homePath:home job:jobname];

		return [self checkRootFile:nameString forTask:task];
	}

	return NO;
}


- (BOOL) checkRootFile_forTask:(NSInteger)task
{
	NSString *nameString = [self projectRootPath];
	if (nameString == nil)
		return NO;
	return [self checkRootFile:nameString forTask:task];
}

// The root named by the .texshop file next to this one; nil: none.
- (NSString *)projectRootPath
{
	NSString *documentPath = self.fileURL.path;
	if (documentPath == nil)
		return nil;
	NSString *projectPath = [[documentPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"texshop"];
	if (![[NSFileManager defaultManager] fileExistsAtPath:projectPath])
		return nil;

	NSStringEncoding encoding;
	NSString *projectRoot = [NSString stringWithContentsOfFile:projectPath usedEncoding:&encoding error:NULL]
		?: [NSString stringWithContentsOfFile:projectPath encoding:NSISOLatin1StringEncoding error:NULL]; // written in Latin 1 before
	projectRoot = [projectRoot stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (projectRoot.length == 0)
		return nil;
	if (projectRoot.isAbsolutePath)
		return projectRoot;
	return [[[documentPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:projectRoot] stringByStandardizingPath];
}

// The root this file names now, as Typeset and Show Console find it: "% !TEX root" (or the old
// "%SourceDoc "), else, also when that names this file itself, the .texshop file; nil: none.
- (NSString *)namedRootPath
{
	NSString *documentPath = self.fileURL.path;
	if (documentPath == nil)
		return nil;
	TSRootFileSpecifier *specifier = [TSRootFileResolver specifierInSource:self.textStorage.string
	                                                     allowingSourceDoc:[SUD boolForKey:UseOldHeadingCommandsKey]];
	if (specifier != nil && specifier.value.length > 0) {
		NSString *path = [self decodeFile:specifier.value homePath:[documentPath stringByDeletingLastPathComponent]
		                              job:[[documentPath lastPathComponent] stringByDeletingPathExtension]];
		// -checkRootFile:forTask: finds this file open and gives up, and the .texshop file is read next.
		if (![self isFileAtRootPath:path])
			return path;
	}
	return [self projectRootPath];
}

// Whether the root file named now, or its root and so on, does the task (RootForConsole or RootForLogFile).
// Of files that name each other, the one asked first does it itself.
- (BOOL)rootDocumentDoesTask:(NSInteger)task
{
	if (self.askingRootDocument)
		return NO;
	self.askingRootDocument = YES;
	BOOL done = [self checkMasterFile:[[self textStorage] string] forTask:task] || [self checkRootFile_forTask:task];
	self.askingRootDocument = NO;
	return done;
}

// The document an Experiment takes its preamble and engine from: the root file named now, found as
// typesetting finds it (also the root of a root, and so on) and opened when it is not open; else this
// document. nil: a root file named cannot be found (the user is told).
- (TSDocument *)experimentRootDocument
{
	TSDocument *current = self;
	NSMutableSet<NSString *> *visited = [NSMutableSet set];
	while (YES) {
		NSString *path = [current namedRootPath];
		if ((path == nil) || [visited containsObject:path])
			break;
		[visited addObject:path];
		TSDocument *next = [self experimentDocumentAtRootPath:path];
		if (next == nil)
			return nil;
		if (next == current)
			break;
		current = next;
	}
	if (current != self)
		self.rootDocument = current;
	return current;
}

// The open document of the root file at path, or the one opened for it. nil: it cannot be found (the user is told).
- (TSDocument *)experimentDocumentAtRootPath:(NSString *)path
{
	for (id obj in [NSApp orderedDocuments]) {
		if (![obj isKindOfClass:[TSDocument class]] || ![[obj windowNibName] isEqualToString:@"TSDocument"])
			continue;
		TSDocument *document = obj;
		if (![document isFileAtRootPath:path])
			continue;
		id window = [document textWindow];
		if ([window isMemberOfClass:[TSTextEditorWindow class]] && [(TSTextEditorWindow *)window wasClosed])
			continue;
		return document;
	}
	if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
		[self reportMissingRootFile:path forTask:RootForTexing];
		return nil;
	}
	id opened = [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfURL:[NSURL fileURLWithPath:path]
	                                                                                   display:YES error:NULL];
	if (![opened isKindOfClass:[TSDocument class]]) {
		[self reportMissingRootFile:path forTask:RootForTexing];
		return nil;
	}
	if ((opened != self) && [SUD boolForKey:MiniaturizeRootFileKey])
		[[opened textWindow] performSelector:@selector(miniaturize:) withObject:self afterDelay:0];
	return opened;
}

// Whether this is the file at path, compared as -checkRootFile:forTask: finds an open root.
- (BOOL)isFileAtRootPath:(NSString *)path
{
	NSString *documentPath = self.fileURL.path;
	if (documentPath == nil)
		return NO;
	if ([SUD boolForKey:AutomaticUTF8MACtoUTF8ConversionKey])
		return [[documentPath normalizedStringWithModifiedNFC] isEqualToString:[path normalizedStringWithModifiedNFC]];
	return [documentPath isEqualToString:path];
}

// Whether this file names root as its root now.
- (BOOL)namesRootDocument:(TSDocument *)root
{
	if (root == self)
		return NO;
	NSString *path = [self namedRootPath];
	return path != nil && [root isFileAtRootPath:path];
}

/* Removed by Ulrich Bauer patch */

- (void) checkFileLinksA
{
	NSArray *wlist;
	NSEnumerator *en;
	id obj;
	id theRoot;

	// first save all related, open, dirty files
	theRoot = self.rootDocument ? self.rootDocument : self;

	wlist = [NSApp orderedDocuments];
	en = [wlist objectEnumerator];
	while ((obj = [en nextObject])) {

		if (([[obj windowNibName] isEqualToString:@"TSDocument"]) &&
			(obj != self) &&
			(([obj rootDocument] == theRoot) || (obj == self.rootDocument)) &&
			([obj isDocumentEdited])) {
			[obj saveDocument:self];
		}
	}
}

 
// End Bauer

// added by John A. Nairn
// get full path name for possible relative file name in relFile
// relative is from home
- (NSString *) decodeFile:(NSString *)relFile homePath:(NSString *)home job:(NSString *)jobname
{
	return [TSRootFileResolver pathForName:relFile homePath:home jobName:jobname
	                          jobNameToken:[self filterBackslashes:@"\\jobname"]];
}


@end
