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
 * $Id: TSDocument-Jobs.m 254 2007-06-03 21:09:25Z fingolfin $
 *
 */

/* Note: NDS stands for Neil Sims, from The University of Sheffield, who added four features for version 4.18 */

#import "TSTeXRootDocumentApplier.h"
#import "UseMitsu.h"

#import <objc/runtime.h>

#import "TSDocument.h"
#import "TSFullSplitDivider.h"
#import "TSTeXOptions.h"
#import "TSPreferenceProfile.h"
#import "TSExperimentConsoleController.h"

#import "MyPDFView.h"
#import "MyPDFKitView.h"

#import "TSConsoleOutput.h"
#import "TSConsoleWaitDetector.h"

// An engine file of the document that asked to typeset that this window does not list: it is reported only
// if it is still the engine when typesetting starts (completeSaveFinished).
static const NSInteger TSEngineNotListed = NSIntegerMax;
#import "globals.h"

#import "TSWindowManager.h"
#import "TSEncodingSupport.h"
#include "TSGhostscriptCheck.inc"
#import "TSSearchPath.h"
#include "TSMissingProgram.inc"


@implementation TSDocument (JobProcessing)

// Ghostscript is looked for where the conversion looks for it: in the folders a
// command adds in front of the PATH, and in the PATH given to the tasks of this
// conversion or typesetting, which includes the Ghostscript path in Settings.
// When it is missing, say so instead of starting a conversion that cannot make a PDF.
- (BOOL)ghostscriptIsAvailableAlsoIn:(NSArray<NSString *> *)folders path:(NSString *)taskPath
{
    NSString *path = taskPath ?: @"";
    if (folders.count > 0)
        path = [[[folders componentsJoinedByString:@":"] stringByAppendingString:@":"] stringByAppendingString:path];
    if (TSGhostscriptFoundInPath(path))
        return YES;
    NSString *title = NSLocalizedString(@"Can't find required tool.", @"Can't find required tool.");
    NSString *message = NSLocalizedString(@"Ghostscript was not found. Install Ghostscript, then choose Detect Paths in Settings > Typesetting.", @"");
    NSWindow *window = [[textView window] isVisible] ? [textView window] : ([self.pdfKitWindow isVisible] ? self.pdfKitWindow : nil);
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = message;
    if (window != nil)
        [alert beginSheetModalForWindow:window completionHandler:nil];
    else
        [alert runModal];
    return NO;
}
    
    
    
    


// The PATH given to the programs started for this document: the PATH TeXShop was started with (the system
// default when it has none), the TeX and Ghostscript folders of Settings, the given folder (the folder of the
// document in Experiment), then the places where package managers and /etc/paths and /etc/paths.d put
// programs. A program that the earlier places have is found there as before.
- (NSString *)subTaskSearchPathAddingFolder:(NSString *)folder
{
    NSString *home = NSHomeDirectory();
    NSString *tex = TSExpandTildeWithHome([SUD stringForKey:TetexBinPath] ?: @"", home);
    NSString *gs = TSExpandTildeWithHome([SUD stringForKey:GSBinPath] ?: @"", home);
    return TSComposeSearchPath(@[[TSPathSegment inheritedPath:[[[NSProcessInfo processInfo] environment] objectForKey:@"PATH"]],
                                 [TSPathSegment folder:tex], [TSPathSegment folder:gs], [TSPathSegment folder:folder],
                                 [TSPathSegment folders:TSFallbackSearchFolders(TSSystemPathFoldersOfThisMac())]]);
}

- (NSDictionary *)environmentForSubTask
{
	NSMutableDictionary *env;


	// get copy of environment and add the preferences paths
	env = [NSMutableDictionary dictionaryWithDictionary:[[NSProcessInfo processInfo] environment]];

// NSEnumerator *enu = [env keyEnumerator];
/*
for(NSString *key in enu)
    { // NSLog(@"key : %@", key);
   //     NSLog(@"value : %@",[[env valueForKey:key] string]);
        
    }
 */
    
	// Customize 'PATH'
	[env setObject: [self subTaskSearchPathAddingFolder:nil] forKey: @"PATH"];
    
//    enu = [dict keyEnumerator]; for(NSString *key in enu) {         NSLog(@"key : %@",key);         NSLog(@"value : %@",[[dic // //valueForKey:keystring]);  }
    
    //  NDS - add the current file location as a new env variable called TS_CHAR.
    // this allows custom engines to operate based upon the current location in the file.
    // the corresponding line number can be calculated from the bash script ('engine') using:
    //     line=`head -c $TS_CHAR $1 | wc -l`; line = `expr $line + 1`
    NSMutableString *envtschar;
    NSRange sel;
    sel=[[[textView selectedRanges] objectAtIndex:0] rangeValue];
    envtschar = [NSMutableString stringWithString: [NSString stringWithFormat: @"%lu",sel.location]];
    [env setObject:envtschar forKey: @"TS_CHAR"];
    // End NDS


	// Set 'TEXEDIT' env var (see the 'tex' man page for details). We construct a simple shell
	// command, which first (re)opens the document, and then uses osascript to run an AppleScript
	// which selects the right line. The AppleScript looks like this:
	//   tell application "TeXShop"
	//       goto document 1 line %d
	//       activate
	//   end tell
	// NSMutableString *script = [NSMutableString string];

/*
	[script appendFormat:@"open -a '%@' '%%s' &&", [[NSBundle mainBundle] bundlePath]];
	[script appendString:@" osascript"];
	[script appendString:@" -e 'tell application \"TeXShop\"'"];
	[script appendString:@" -e     'goto document 1 line %d'"];
	[script appendString:@" -e     'activate'"];
	[script appendString:@" -e 'end tell'"];

	[env setObject: script forKey:@"TEXEDIT"];
 */
	
	return env;
}


    
    
    


// NSTask starts each job in a process group of its own, led by the task.
// That group is recorded on the task when it is launched, so that stopping
// the job also stops the processes it started, even after the task itself
// has exited. The record is removed once the task has been cleaned up, since
// the group id may be reused after the group is gone.

- (void)recordProcessGroupOfTask: (NSTask *)task
{
	pid_t	pid, group;

	pid = [task processIdentifier];
	if (pid <= 1)
		return;
	group = getpgid(pid);
	// Only a group led by the task itself, and never TeXShop's own group.
	if ((group == pid) && (group != getpgrp()))
		objc_setAssociatedObject(task, @selector(recordProcessGroupOfTask:), @(group), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)forgetProcessGroupOfTask: (NSTask *)task
{
	if (task != nil)
		objc_setAssociatedObject(task, @selector(recordProcessGroupOfTask:), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Send SIGTERM to the task (to its recorded process group if there is one),
// wait up to 0.5 seconds for the task and its group to exit, and then send
// SIGKILL to whatever remains. An unlaunched task has process identifier 0,
// and kill(0, ...) would signal TeXShop's own process group; only running
// tasks and recorded groups other than TeXShop's own are signalled.
- (void)stopJobTask: (NSTask *)task
{
	NSDate	*myDate;
	pid_t	group;

	group = [objc_getAssociatedObject(task, @selector(recordProcessGroupOfTask:)) intValue];
	if ((group <= 1) || (group == getpgrp()) || (kill(-group, 0) != 0))
		group = 0;

	if (group > 0)
		kill(-group, SIGTERM);
	else if ([task isRunning])
		[task terminate];
	myDate = [NSDate date];
	while ((([task isRunning]) || ((group > 0) && (kill(-group, 0) == 0))) && ([myDate timeIntervalSinceNow] > -0.5))
		;
	if ((group > 0) && (kill(-group, 0) == 0))
		kill(-group, SIGKILL);
	if (([task isRunning]) && ([task processIdentifier] > 0))
		kill([task processIdentifier], SIGKILL);
	[self forgetProcessGroupOfTask: task];
}

- (void)killRunningTasks
{
    BOOL    MainLogs;
    
    // Not needed since "sudden halt" bug is fixed
    MainLogs = NO;
    
    if (MainLogs)
        NSLog(@"killRunningTasks");
    
	/* The lines of code below kill previously running tasks. This is
		necessary because otherwise the source file will be open when the
		system tries to save a new version. If the source file is open,
		NSDocument makes a backup in /tmp which is never removed. */

	[self endConsoleRun];
	[self endTypesetAnnotationLock];
	[self endScriptTypesetRunRefusedForAnnotations:NO];

	if (self.texTask != nil) {
		[self stopJobTask: self.texTask];
	//	[self.texTask release];
		self.texTask = nil;
	}

	if (self.bibTask != nil) {
		[self stopJobTask: self.bibTask];
	//	[self.bibTask release];
		self.bibTask = nil;
	}

	if (self.indexTask != nil) {
		[self stopJobTask: self.indexTask];
	//	[self.indexTask release];
		self.indexTask = nil;
	}

	if (self.metaFontTask != nil) {
		[self stopJobTask: self.metaFontTask];
	//	[self.metaFontTask release];
		self.metaFontTask = nil;
	}
}



// A toolbar button or a script command: the engine chosen by name, which leaves the toolbar's choice alone.
- (void) doJobForScript:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous
{
	[self doTemporaryJob:type named:YES withError:error runContinuously:continuous];
}

// A request with an engine that does not become the toolbar's choice: named, the engine is used whatever
// a % !TEX TS-program line says; otherwise a line comes first (a root file typesetting for another file).
- (void) doTemporaryJob:(NSInteger)type named:(BOOL)named withError:(BOOL)error runContinuously:(BOOL)continuous
{
	// Typeset › Alternate asks for this request only, also when it does not start.
	BOOL alternate = fromAlternate;
	fromAlternate = NO;
	_typesetNamedNext = NO;
	// So do Trash Aux & Typeset and whether unsaved annotations may be asked about (Issue #92).
	BOOL mayAsk = _typesetMayAskNext, trash = _trashAUXForNextRequest, trashPDF = _trashAUXNextPDF;
	_typesetMayAskNext = YES;
	_trashAUXForNextRequest = NO;
	TSScriptTypesetRequest *scriptRequest = [self takeNextScriptTypesetRequest];
	// Typesetting saves the documents: not while a Replace All puts its replacements in this one or in one of its root
	// (Issue #45).
	if ([self isBeingReplacedIn] || [TSTeXRootReplaceGuard isApplyingInProjectOfURL:self.fileURL]) {
		NSBeep();
		// Nothing starts: a script waiting with taskdone goes on.
		if (self.texTask == nil)
			taskDone = YES;
		[self endScriptTypesetRequest:scriptRequest];
		return;
	}
    SEL saveFinished;
    
    if (! fileIsTex) {
		taskDone = YES;
		[self endScriptTypesetRequest:scriptRequest];
		return;
	}

	// "Return to the original window" brings the keyboard back here when the Preview is updated.
	[self recordTypesetReturn];

	useTempEngine = YES;
	tempEngine = type;

	typesetContinuously = continuous;
	
	[self killRunningTasks];
	// A new request: the saves of earlier ones no longer start anything (saveFinished:).
	// The document the request was made in: nil here; continueTypesetRequestOf: names the one of a request carried
	// on from another file, before a save that ends at once hands it on to a further root.
	self.typesetRequester = self.typesetRequesterNext;
	self.typesetRequesterNext = nil;
	void *request = (void *)(uintptr_t)(++typesetRequest);
	[self beginScriptTypesetRun:scriptRequest];
	typesetRequestFromAlternate = alternate;
	_typesetRequestNamed = named || type == BibtexEngine || type == IndexEngine;
	_typesetRequestEngine = type;
	_typesetRequestEngineTitle = _typesetContinuedEngineTitle ?: [self titleOfUserEngine:type];
	_typesetContinuedEngineTitle = nil;
	_typesetMayAsk = mayAsk;
	_trashAUXRequest = trash;
	_trashAUXPDF = trashPDF;

	errorNumber = 0;
	whichError = 0;
	makeError = error;
    
// KOCH
    
    if (! doAutoSave) {
    


	if (!_externalEditor)
		[self checkFileLinksA];

	if (_externalEditor || ([self fileURL] && (! [self isDocumentEdited]))) {
		[self saveFinished: self didSave:YES contextInfo:request];
	} else {
		[self saveDocumentWithDelegate: self didSaveSelector: @selector(saveFinished:didSave:contextInfo:) contextInfo: request];
	}
    }
    
    else {
    
// patch by Ulrich Bauer; remove commented lines above and replace with
    
    if (!_externalEditor) {
            id wlist = [NSApp orderedDocuments];
            id en = [wlist objectEnumerator];
            id obj;
            while (obj = [en nextObject]) {
                if (([[obj windowNibName] isEqualToString:@"TSDocument"]) && (obj != self) && ([obj hasUnautosavedChanges])) 
                    {
                        [obj autosaveDocumentWithDelegate: self didAutosaveSelector: @selector(autosaveFinished:didSave:contextInfo:) contextInfo: nil];
                    }
                }
                
            saveFinished = @selector(saveFinished:didSave:contextInfo:);
            if ([self fileURL])
                    [self autosaveDocumentWithDelegate: self didAutosaveSelector: saveFinished contextInfo: request];
            else
                    [self saveDocumentWithDelegate: self didSaveSelector: saveFinished contextInfo: request];
                
            } 
        else {
            [self saveFinished: self didSave:YES contextInfo:request];
        }

    }
    
}


- (void) doJob:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous
{
	// Typeset › Alternate asks for this request only, also when it does not start.
	BOOL alternate = fromAlternate;
	fromAlternate = NO;
	// So does a plain TeX, LaTeX or MetaPost menu item. BibTeX and MakeIndex are always run by name,
	// also when the toolbar has them and Typeset is chosen.
	BOOL named = _typesetNamedNext || type == BibtexEngine || type == IndexEngine;
	_typesetNamedNext = NO;
	// So do Trash Aux & Typeset and whether unsaved annotations may be asked about (Issue #92).
	BOOL mayAsk = _typesetMayAskNext, trash = _trashAUXForNextRequest, trashPDF = _trashAUXNextPDF;
	_typesetMayAskNext = YES;
	_trashAUXForNextRequest = NO;
	TSScriptTypesetRequest *scriptRequest = [self takeNextScriptTypesetRequest];
	// Typesetting saves the documents: not while a Replace All puts its replacements in this one or in one of its root
	// (Issue #45).
	if ([self isBeingReplacedIn] || [TSTeXRootReplaceGuard isApplyingInProjectOfURL:self.fileURL]) {
		NSBeep();
		// Nothing starts: a script waiting with taskdone goes on.
		if (self.texTask == nil)
			taskDone = YES;
		[self endScriptTypesetRequest:scriptRequest];
		return;
	}
	SEL		saveFinished;

	useTempEngine = NO;

	if (! fileIsTex) {
		taskDone = YES;
		[self endScriptTypesetRequest:scriptRequest];
		return;
	}

	// "Return to the original window" brings the keyboard back here when the Preview is updated.
	[self recordTypesetReturn];

	typesetContinuously = continuous;

	[self killRunningTasks];
	// A new request: the saves of earlier ones no longer start anything (saveFinished:).
	// The document the request was made in: nil here; continueTypesetRequestOf: names the one of a request carried
	// on from another file, before a save that ends at once hands it on to a further root.
	self.typesetRequester = self.typesetRequesterNext;
	self.typesetRequesterNext = nil;
	void *request = (void *)(uintptr_t)(++typesetRequest);
	[self beginScriptTypesetRun:scriptRequest];
	typesetRequestFromAlternate = alternate;
	_typesetMayAsk = mayAsk;
	_trashAUXRequest = trash;
	_trashAUXPDF = trashPDF;

	errorNumber = 0;
	whichError = 0;
	makeError = error;

	//  whichEngine = type;

	// added by mitsu --(J+) check mark in "Typeset" menu
	// [[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
	// whichEngine = type;
	// [[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
	if ((type == BibtexEngine) || (type == IndexEngine)) {
		useTempEngine = YES;
		tempEngine = type;
		}
	else {
		[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
		whichEngine = type;
		[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
		}
	
	[self fixMacroMenu];
	// end addition
	_typesetRequestNamed = named;
	_typesetRequestEngine = useTempEngine ? tempEngine : whichEngine;
	_typesetRequestEngineTitle = [self titleOfUserEngine:_typesetRequestEngine];

// KOCH
    
    
    if (! doAutoSave) {
	if (!_externalEditor)
		[self checkFileLinksA];


	if (_externalEditor || ([self fileURL] && (! [self isDocumentEdited])) ) {
		[self saveFinished: self didSave:YES contextInfo:request];
	} else {
		saveFinished = @selector(saveFinished:didSave:contextInfo:);
		[self saveDocumentWithDelegate: self didSaveSelector: saveFinished contextInfo: request];
	}
    }
    
    else
 
    
 {

    
// bug fix by Ulrich Bauer; remove above lines and add
    
    	if (!_externalEditor) {
            id wlist = [NSApp orderedDocuments];
            id en = [wlist objectEnumerator];
            id obj;
            while (obj = [en nextObject]) {
                if (([[obj windowNibName] isEqualToString:@"TSDocument"]) && (obj != self) && ([obj hasUnautosavedChanges])) 
                    {
                    [obj autosaveDocumentWithDelegate: self didAutosaveSelector: @selector(autosaveFinished:didSave:contextInfo:) contextInfo: nil];
                    }
                }
         
        
        
 		saveFinished = @selector(saveFinished:didSave:contextInfo:);
        if ([self fileURL])
                [self autosaveDocumentWithDelegate: self didAutosaveSelector: saveFinished contextInfo: request];
        else
                [self saveDocumentWithDelegate: self didSaveSelector: saveFinished contextInfo: request];
        
        } else {
            [self saveFinished: self didSave:YES contextInfo:request];
        }
    }
}

    
- (void) autosaveFinished: (NSDocument *)doc didSave:(BOOL)didSave contextInfo:(void *)contextInfo
{
}

    


- (NSString *) separate: (NSString *)myEngine into:(NSMutableArray *)args
{
	NSArray		*myList;
	NSString		*myString, *middleString = 0;
	NSInteger			size, i, pos;
	BOOL		programFound, inMiddle;
	NSString		*theEngine = 0;
	NSRange		aRange;

	if ([myEngine isKindOfClass:NSString.class]) {
		myList = [myEngine componentsSeparatedByString:@" "];
		programFound = NO;
		inMiddle = NO;
		size = [myList count];
		i = 0;
		while (i < size) {
			myString = [myList objectAtIndex:i];
			if ((myString != nil) && ([myString length] > 0)) {
				if (! programFound) {
					theEngine = myString;
					programFound = YES;
				}
				else if (inMiddle) {
					middleString = [middleString stringByAppendingString:@" "];
					middleString = [middleString stringByAppendingString:myString];
					pos = [myString length] - 1;
					if ([myString characterAtIndex:pos] == '"') {
						aRange.location = 1;
						aRange.length = [middleString length] - 2;
						middleString = [middleString substringWithRange: aRange];
						[args addObject: middleString];
						inMiddle = NO;
					}
				}
				else if ([myString characterAtIndex:0] == '"') {
					pos = [myString length] - 1;
					// A lone '"' opens a quoted argument; it cannot also close it.
					if (([myString length] >= 2) && ([myString characterAtIndex:pos] == '"')) {
						aRange.location = 1;
						aRange.length = [myString length] - 2;
						myString = [myString substringWithRange: aRange];
						[args addObject: myString];
					}
					else {
						middleString = [NSString stringWithString: myString];
						inMiddle = YES;
					}
				} else {
					[args addObject: myString];
				}
			}
			i = i + 1;
		}
		if (! programFound)
			theEngine = nil;
	}

	return (theEngine);
}

- (void) testGSCommandKey;
{
    NSString	    *gsTeXCommand, *path;
    NSRange			theRange;
    NSString	    *binaryLocation;
    NSFileManager   *fileManager;
    NSString	    *newGSTeXCommand;
    BOOL			changed;
	NSInteger				locationOfRest;
    
    changed = NO;
    gsTeXCommand = [SUD stringForKey:TexGSCommandKey];
    theRange = [gsTeXCommand rangeOfString: @"altpdftex"];
    if (theRange.location != NSNotFound) { // && (theRange.location == 0)) {
    locationOfRest = theRange.location + 9;
	binaryLocation = [[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath];
	path = [binaryLocation stringByAppendingString:@"/simpdftex"];
	fileManager = [NSFileManager defaultManager];
	if ([fileManager fileExistsAtPath:path]) {
		newGSTeXCommand = @"simpdftex tex";
		if ([gsTeXCommand length] > locationOfRest)
		    newGSTeXCommand = [newGSTeXCommand stringByAppendingString: [gsTeXCommand substringFromIndex: locationOfRest]];
		[SUD setObject:newGSTeXCommand forKey:TexGSCommandKey];
		changed = YES;
		}
	}
	
    gsTeXCommand = [SUD stringForKey:LatexGSCommandKey];
    theRange = [gsTeXCommand rangeOfString: @"altpdflatex"];
    if (theRange.location != NSNotFound) { // && (theRange.location == 0)) {
    locationOfRest = theRange.location + 11;
	binaryLocation = [[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath];
	path = [binaryLocation stringByAppendingString:@"/simpdftex"];
	fileManager = [NSFileManager defaultManager];
	if ([fileManager fileExistsAtPath:path]) {
		newGSTeXCommand = @"simpdftex latex";
		if ([gsTeXCommand length] > locationOfRest)
		    newGSTeXCommand = [newGSTeXCommand stringByAppendingString: [gsTeXCommand substringFromIndex: locationOfRest]];
		[SUD setObject:newGSTeXCommand forKey:LatexGSCommandKey];
		changed = YES;
		}
	}
	
    if (changed)
	[SUD synchronize];
    
}

// A conversion of a .dvi, .ps or .eps file that does not end within this time is stopped.
static const NSTimeInterval TSConversionTimeout = 120.0;

// The conversion of a .dvi by dvips and Ghostscript. Arguments: $1 name without extension, $2 the .dvi, $3 the wrapper
// of ps2pdf, $4 the Ghostscript folder, $5 dvips. The PostScript is made in a folder of its own that is removed in the
// end, so that a .ps of the user with the same name is never written or removed. Ghostscript writes <name>.pdf in the
// working directory, which is the folder of the PDF.
static NSString *const TSDvipsConversionScript =
    @"t=$(mktemp -d \"${TMPDIR:-/tmp}/TeXShop-convert.XXXXXX\") || exit 1; "
    @"trap 'rm -rf \"$t\"' EXIT; trap 'exit 143' TERM INT; "
    @"\"$5\" -q -o \"$t/$1.ps\" \"$2\" && \"$3\" Ghostscript \"$4\" \"$t/$1.ps\"";

// Tell the user that a conversion failed, with the end of what the tool printed.
- (void)showConversionFailure:(NSString *)reason output:(NSString *)output
{
    NSString *title = NSLocalizedString(@"The conversion to PDF failed.", @"");
    NSString *tail = @"";
    if (output.length > 0) {
        NSArray *lines = [output componentsSeparatedByString:@"\n"];
        NSUInteger from = lines.count > 12 ? lines.count - 12 : 0;
        tail = [[lines subarrayWithRange:NSMakeRange(from, lines.count - from)] componentsJoinedByString:@"\n"];
    }
    NSString *message = tail.length > 0 ? [NSString stringWithFormat:@"%@\n\n%@", reason, tail] : reason;
    NSWindow *window = [[textView window] isVisible] ? [textView window] : ([self.pdfKitWindow isVisible] ? self.pdfKitWindow : nil);
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = message;
    if (window != nil)
        [alert beginSheetModalForWindow:window completionHandler:nil];
    else
        [alert runModal];
}

- (NSString *)conversionReason:(NSString *)reason usedProgram:(NSString *)usedProgram
{
    if (usedProgram.length == 0)
        return reason;
    return [NSString stringWithFormat:@"%@\n%@", reason,
            [NSString stringWithFormat:NSLocalizedString(@"Program used: %@", @"The path of the converter, under the reason of a failed conversion"), usedProgram]];
}

// Run the tool that converts the file to PDF without waiting for it on the main thread.
// The tool cannot ask anything: its standard input is closed at once, so that a prompt
// of TeX or Ghostscript meets the end of the input. What it prints goes to a file, shown
// when it fails. A tool that is still running after TSConversionTimeout is stopped.
// The result is shown by checkATaskStatusFromTerminationRoutine, as for typesetting.
// usedProgram: the converter found by name, shown when the conversion fails; it may differ from program,
// which may be a shell that runs it.
- (void)launchConversionTask:(NSTask *)task program:(NSString *)program arguments:(NSArray *)args usedProgram:(NSString *)usedProgram
{
    NSString *logPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"TeXShop-convert-%@.log", [[NSUUID UUID] UUIDString]]];
    NSFileHandle *logHandle = nil;
    if ([[NSFileManager defaultManager] createFileAtPath:logPath contents:nil attributes:nil])
        logHandle = [NSFileHandle fileHandleForWritingAtPath:logPath];

    self.inputPipe = [NSPipe pipe];
    [task setStandardInput:self.inputPipe];
    [[self.inputPipe fileHandleForWriting] closeFile];
    NSFileHandle *sink = logHandle ?: [NSFileHandle fileHandleWithNullDevice];
    [task setStandardOutput:sink];
    [task setStandardError:sink];
    [task setLaunchPath:program];
    [task setArguments:args];

    __block BOOL timedOut = NO;
    __weak TSDocument *weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            TSDocument *strongSelf = weakSelf;
            NSString *output = [NSString stringWithContentsOfFile:logPath encoding:NSUTF8StringEncoding error:NULL];
            [logHandle closeFile];
            [[NSFileManager defaultManager] removeItemAtPath:logPath error:NULL];
            if (strongSelf == nil)
                return;
            // A task that was stopped by the user or replaced by a newer one is not reported.
            BOOL current = (finished == strongSelf.texTask);
            BOOL failed = (finished.terminationReason != NSTaskTerminationReasonExit) || (finished.terminationStatus != 0);
            [strongSelf checkATaskStatusFromTerminationRoutine:finished];
            if (current && (timedOut || failed)) {
                NSString *reason = timedOut
                    ? [NSString stringWithFormat:NSLocalizedString(@"%@ did not finish in %d seconds and was stopped.", @""),
                       [program lastPathComponent], (int)TSConversionTimeout]
                    : ((usedProgram != nil) && ![usedProgram isEqualToString:program])
                    ? [NSString stringWithFormat:NSLocalizedString(@"The conversion with %@ failed.", @""), [usedProgram lastPathComponent]]
                    : [NSString stringWithFormat:NSLocalizedString(@"%@ ended with an error.", @""), [program lastPathComponent]];
                [strongSelf showConversionFailure:[strongSelf conversionReason:reason usedProgram:usedProgram] output:output];
            }
        });
    };

    NSError *error = nil;
    BOOL launched = NO;
    @try {
        launched = [task launchAndReturnError:&error];
    } @catch (NSException *exception) {
        launched = NO;
    }
    if (!launched) {
        [logHandle closeFile];
        [[NSFileManager defaultManager] removeItemAtPath:logPath error:NULL];
        task.terminationHandler = nil;
        self.texTask = nil;
        [self showConversionFailure:[self conversionReason:[NSString stringWithFormat:NSLocalizedString(@"%@ could not be started.", @""),
                                                            [program lastPathComponent]] usedProgram:usedProgram]
                             output:error.localizedDescription];
        return;
    }
    [self recordProcessGroupOfTask:task];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TSConversionTimeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSDocument *strongSelf = weakSelf;
        if ((strongSelf == nil) || (task != strongSelf.texTask) || ![task isRunning])
            return;
        timedOut = YES;
        // Stop it without waiting on the main thread: TERM now, KILL half a second later if it is still there.
        pid_t pid = [task processIdentifier];
        pid_t group = (pid > 1) ? getpgid(pid) : 0;
        BOOL ownGroup = (group == pid) && (group != getpgrp());
        if (ownGroup)
            kill(-group, SIGTERM);
        else
            [task terminate];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (ownGroup && (kill(-group, 0) == 0))
                kill(-group, SIGKILL);
            if ([task isRunning] && (pid > 1))
                kill(pid, SIGKILL);
        });
    });
}

// The place of a program of the TeX distribution: the folder in Settings, else the PATH given to the tasks
// of this conversion. Only a file that can run counts: a folder of the same name is passed over.
- (NSString *)conversionProgramNamed:(NSString *)name inPath:(NSString *)path
{
    NSString *bin = TSExpandTildeWithHome([SUD stringForKey:TetexBinPath] ?: @"", NSHomeDirectory());
    NSArray *folders = [@[bin] arrayByAddingObjectsFromArray:TSSearchPathFolders(path)];
    return TSFindProgram(name, folders, NO);
}

- (void) convertDocument
{
	NSFileManager	*fileManager;
	NSString		*myFileName;
	NSMutableArray	*args;
	NSDictionary	*myAttributes;
	NSString		*imagePath;
	NSString		*sourcePath;
	NSString		*directoryPath;
	NSString		*enginePath = nil;
	NSString		*gsPath;
	NSString		*tetexBinPath;
	NSString		*epstopdfPath;
	BOOL			writeable, result;
	NSString           *tempDestinationString;

	myFileName = [[self fileURL] path];
	if ([myFileName length] == 0)
		return;

	// One PATH for this conversion: to find the converter, to look for Ghostscript and for the task.
	NSDictionary *environment = [self environmentForSubTask];
	NSString *taskPath = [environment objectForKey:@"PATH"];
	NSString *usedProgram = nil;
	fileManager = [NSFileManager defaultManager];
	directoryPath = [myFileName stringByDeletingLastPathComponent];
	writeable = [fileManager isWritableFileAtPath: directoryPath];
	// The conversion does not start when what it writes, removes or copies over is the original of an
	// Illustrator file shown as a PDF, or a folder holding one.
	{
		NSString *base = [[myFileName lastPathComponent] stringByDeletingPathExtension];
		NSString *outputFolder = writeable ? directoryPath : TempOutputKey;
		// Every conversion writes <name>.pdf there; dvips writes its PostScript in a folder of its own.
		NSMutableArray<NSString *> *written = [NSMutableArray arrayWithObject:
			[[outputFolder stringByAppendingPathComponent: base] stringByAppendingPathExtension: @"pdf"]];
		if (! writeable && ! [[myFileName pathExtension] isEqualToString: @"dvi"])
			[written addObject: [TempOutputKey stringByAppendingPathComponent: [myFileName lastPathComponent]]];
		for (NSString *path in written)
			if ([TSDocument illustratorProtectsURL: [NSURL fileURLWithPath: path]]) {
				[self showConversionFailure: [NSString stringWithFormat: NSLocalizedString(@"The conversion would write over “%@”, an Illustrator file open in TeXShop, or a folder that holds one.",
					@"A conversion refused because its output is, or holds, the original of an Illustrator file shown as a PDF; %@ is its name"), path.lastPathComponent] output: nil];
				return;
			}
	}
	if (! writeable) {
		// put converted file in folder named TempOutputKey; create that folder now
		if (!([fileManager fileExistsAtPath: TempOutputKey]))
		{
			NSString		*reason = nil;
			NSError			*error = nil;

			// create the necessary directories
			NS_DURING
			result = [fileManager createDirectoryAtPath:TempOutputKey withIntermediateDirectories:NO attributes:nil error:&error];
			NS_HANDLER
				result = NO;
				reason = [localException reason];
			NS_ENDHANDLER
			if (!result) {
				// Without an exception the reason is in the error, so that the alert never says "(null)".
				if (reason == nil)
					reason = error.localizedDescription ?: TempOutputKey;
				NSRunAlertPanel(@"Error", @"%@", @"Couldn't Create Temp Folder", nil, nil, reason);
				return;
			}
		}
		if (! [[myFileName pathExtension] isEqualToString:@"dvi"]) {
			tempDestinationString = [[TempOutputKey stringByAppendingString:@"/"]
							stringByAppendingString: [myFileName lastPathComponent]];
			if ([fileManager fileExistsAtPath: tempDestinationString])
				[fileManager removeItemAtPath:tempDestinationString error:NULL];
			[fileManager copyItemAtPath:myFileName toPath:tempDestinationString error:NULL];
		}
	}

	imagePath = [[[[self fileURL] path] stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];

	if ([[NSFileManager defaultManager] fileExistsAtPath: imagePath]) {
		myAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath: imagePath error:NULL];
		self.startDate = [myAttributes objectForKey:NSFileModificationDate];
	}
	else
		self.startDate = nil;

	args = [NSMutableArray array];
	sourcePath = myFileName;
	NSString *workDirectory = ((! writeable) && (! [[myFileName pathExtension] isEqualToString:@"dvi"]))
		? TempOutputKey : [sourcePath stringByDeletingLastPathComponent];

	if ([[myFileName pathExtension] isEqualToString:@"dvi"]) {
		// The command of Settings is a command for .tex files (pdflatex, uplatex2pdf, simpdftex...), which would
		// read the .dvi as TeX input. A .dvi is converted by dvipdfmx, or by dvips and Ghostscript when the
		// Settings are those of the LaTeX - Dvips - Ghostscript profile.
		NSString *outputFolder = writeable ? directoryPath : TempOutputKey;
		workDirectory = outputFolder;
		NSString *base = [[myFileName lastPathComponent] stringByDeletingPathExtension];
		NSString *absoluteDvi = [myFileName stringByStandardizingPath];
		BOOL latexmk = NO;
		if (TSEngineProfileMatchingSettings(SUD, &latexmk) == TSEngineProfileLaTeXDvipsGhostscript) {
			NSString *dvips = [self conversionProgramNamed:@"dvips" inPath:taskPath];
			NSString *wrapper = [[NSBundle mainBundle] pathForResource:@"ps2pdftransparencywrap" ofType:nil inDirectory:@"Shellscripts"];
			if (dvips == nil) {
				[self showConversionFailure:NSLocalizedString(@"dvips was not found. Choose Detect Paths in Settings > Typesetting.", @"") output:nil];
				return;
			}
			if (wrapper == nil) {
				[self showConversionFailure:NSLocalizedString(@"The tool that converts PostScript to PDF is missing from the application.", @"") output:nil];
				return;
			}
			if (! [self ghostscriptIsAvailableAlsoIn: nil path: taskPath])
				return;
			gsPath = [[SUD stringForKey:GSBinPath] stringByExpandingTildeInPath];
			enginePath = @"/bin/sh";
			usedProgram = dvips;
			[args addObjectsFromArray:@[@"-c", TSDvipsConversionScript, @"sh", base, absoluteDvi, wrapper, gsPath ?: @"", dvips]];
		} else {
			NSString *dvipdfmx = [self conversionProgramNamed:@"dvipdfmx" inPath:taskPath];
			if (dvipdfmx == nil) {
				[self showConversionFailure:NSLocalizedString(@"dvipdfmx was not found. Choose Detect Paths in Settings > Typesetting.", @"") output:nil];
				return;
			}
			enginePath = dvipdfmx;
			usedProgram = dvipdfmx;
			[args addObjectsFromArray:@[@"-o", [[outputFolder stringByAppendingPathComponent:base] stringByAppendingPathExtension:@"pdf"], absoluteDvi]];
		}
	} else if ([[myFileName pathExtension] isEqualToString:@"ps"]) {
		if (! [self ghostscriptIsAvailableAlsoIn: nil path: taskPath])
			return;
		// The wrapper adds -dALLOWPSTRANSPARENCY when Ghostscript is 9.51 or later.
		enginePath = [[NSBundle mainBundle] pathForResource:@"ps2pdftransparencywrap" ofType:nil inDirectory:@"Shellscripts"];
		[args addObject: @"Ghostscript"];
		gsPath = [[SUD stringForKey:GSBinPath] stringByExpandingTildeInPath];
		[args addObject: gsPath ?: @""];
		[args addObject: [sourcePath lastPathComponent]]; //this allows spaces in folder names
	} else if  ([[myFileName pathExtension] isEqualToString:@"eps"]) {
		if (! [self ghostscriptIsAvailableAlsoIn: nil path: taskPath])
			return;
		enginePath = [[NSBundle mainBundle] pathForResource:@"epstopdfwrap" ofType:nil inDirectory:@"Shellscripts"];
		[args addObject: @"Ghostscript"];
		gsPath = [[SUD stringForKey:GSBinPath] stringByExpandingTildeInPath];
		[args addObject: gsPath ?: @""];
		tetexBinPath = [[[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath] stringByAppendingString:@"/"];
		epstopdfPath = [tetexBinPath stringByAppendingString:@"epstopdf"];
		[args addObject: epstopdfPath];
		[args addObject: [sourcePath lastPathComponent]];
	}

	// A converter that was found by name is started even if it has gone since, so that the failure is reported.
	if ((enginePath == nil) || ((usedProgram == nil) && (! [[NSFileManager defaultManager] fileExistsAtPath: enginePath])))
		return;

	self.texTask = [[NSTask alloc] init];
	[self.texTask setCurrentDirectoryPath: workDirectory];
	[self.texTask setEnvironment: environment];
	[self launchConversionTask:self.texTask program:enginePath arguments:args usedProgram:usedProgram];
}

// TODO/FIXME: The following method is badly named. What it really does: perform (La)TeX
// taks/job processing (or any other engine).
// The only reason for its current name seems to be that before we typeset a document,
// we always first save it. And at the end of that save process, we perform the
// typesetting.
- (void) saveFinished: (NSDocument *)doc didSave:(BOOL)didSave contextInfo:(void *)contextInfo
{
	NSArray			*myList;
	NSString		*theSource, *theKey, *myEngine, *testString, *programString;
	NSRange			myRange, theRange, programRange, newProgramRange;
	NSUInteger      mystart, myend;
	NSUInteger      start, end, irrelevant;
	NSInteger             whichEngineLocal;
	NSInteger             i, j;
	BOOL            done;
	NSUInteger        length;
	NSInteger             linesTested, offset;
	NSData          *myData;
    BOOL            fromAlternateTemp;
    BOOL            named;
    
    // This method runs as the completion of NSDocument's save and autosave;
    // an exception escaping from here would leave the document unable to
    // save or close.
    @try {
    // Only the request asked for last starts, once, and not when Abort stopped it while it was being saved.
    NSUInteger request = (NSUInteger)(uintptr_t)contextInfo;
    if (request != typesetRequest || request == savedTypesetRequest)
        return;
    savedTypesetRequest = request;
    // A root file takes Alternate with the rest of the request (continueTypesetRequestOf:).
    fromAlternateTemp = typesetRequestFromAlternate;
    // Nor when the save failed or was cancelled: the file is not the text that was asked for.
    if (request == abortedTypesetRequest || ! didSave) {
        typesetRequestFromAlternate = NO;
        useTempEngine = NO;
        // Nothing starts: a script waiting with taskdone goes on.
        taskDone = YES;
        [self endScriptTypesetRunRefusedForAnnotations:NO];
        return;
    }
    [self RescanMagicComments: self];
    if (self.automaticCorrection)
        {
        self.numberingCorrection = 0;
        }
    


	// The engine of the request as it was asked for, not what the toolbar has now.
	useTempEngine = YES;
	tempEngine = _typesetRequestEngine;
	whichEngineLocal = tempEngine;
	named = _typesetRequestNamed;
	// A TS-parameter line is read for this request only.
	parameterExists = NO;

	if (whichEngineLocal == LatexEngine)
		withLatex = YES;
	else if (whichEngineLocal == TexEngine)
		withLatex = NO;
	theScript = whichScript;

	if (!_externalEditor)
		theSource = [[self textView] string];
	else {
		myData = [NSData dataWithContentsOfFile:[[self fileURL] path]];
		theSource = [[NSString alloc] initWithData:myData encoding:NSISOLatin9StringEncoding];
	}

	// A root file typesets instead, with this request's engine (continueTypesetRequestOf:).
	if ([self checkMasterFile:theSource forTask:RootForTexing] || [self checkRootFile_forTask:RootForTexing]) {
		typesetRequestFromAlternate = NO;
		useTempEngine = NO;
		return;
	}
	typesetRequestFromAlternate = NO;

	// New Stuff
    
    
	length = [theSource length];
	done = NO;
	linesTested = 0;
	myRange.location = 0;
	myRange.length = 1;
    
    
// An engine chosen by name runs whatever the TS-program line or an old-style first line says.
if (! named) {
    
    
    length = [theSource length];
    done = NO;
    linesTested = 0;
    myRange.location = 0;
    myRange.length = 1;
    parameterExists = NO;


    while ((myRange.location < length) && (!done) && (linesTested < 20)) {
        [theSource getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
        myRange.location = end;
        myRange.length = 1;
        linesTested++;
        
        theRange.location = start; theRange.length = (end - start);
        testString = [theSource substringWithRange: theRange];
        
        programRange = [testString rangeOfString:@"%!TEX TS-parameter ="];
        offset = 20;
        if (programRange.location == NSNotFound) {
            programRange = [testString rangeOfString:@"% !TEX TS-parameter ="];
            offset = 21;
        }
        if (programRange.location == NSNotFound) {
            programRange = [testString rangeOfString:@"% !TEX parameter ="];
            offset = 18;
        }
        if (programRange.location == NSNotFound) {
            programRange = [testString rangeOfString:@"%!TEX parameter ="];
            offset = 17;
        }
        if (programRange.location != NSNotFound) {
            newProgramRange.location = programRange.location + offset;
            newProgramRange.length = [testString length] - newProgramRange.location;
            if (newProgramRange.length > 0) {
                parameterExists = YES;
                parameterString = [[testString substringWithRange: newProgramRange]
                                   stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            }
        }
    }

    
    // The first line with a name that typesetting knows.
    done = NO;
    programString = [TSDocument knownProgramLineNameInSource:theSource engineTitles:[programButton itemTitles]];
    if (programString != nil) {
				done = YES;
				if ([programString isEqualToString:@"pdftex"]) {
					useTempEngine = YES;
					tempEngine = TexEngine;
					withLatex = NO;
					theScript = kTypesetViaPDFTeX;
				} else if ([programString isEqualToString:@"pdflatex"]) {
					useTempEngine = YES;
					tempEngine = LatexEngine;
					withLatex = YES;
					theScript = kTypesetViaPDFTeX;
				} else if ([programString isEqualToString:@"tex"]) {
					useTempEngine = YES;
					tempEngine = TexEngine;
					withLatex = NO;
					theScript = kTypesetViaGhostScript;
				} else if ([programString isEqualToString:@"latex"]) {
					useTempEngine = YES;
					tempEngine = LatexEngine;
					withLatex = YES;
					theScript = kTypesetViaGhostScript;
				} else if ([programString isEqualToString:@"personaltex"]) {
					useTempEngine = YES;
					tempEngine = TexEngine;
					withLatex = NO;
					theScript = kTypesetViaPersonalScript;
				} else if ([programString isEqualToString:@"personallatex"]) {
					useTempEngine = YES;
					tempEngine = LatexEngine;
					withLatex = YES;
					theScript = kTypesetViaPersonalScript;
				} else if ([programString isEqualToString:@"bibtex"]) {
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
					useTempEngine = YES;
					tempEngine = BibtexEngine;
				} else if ([programString isEqualToString:@"makeindex"]) {
					useTempEngine = YES;
					tempEngine = IndexEngine;
				} else if ([programString isEqualToString:@"metapost"]) {
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
					whichEngine = MetapostEngine;
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
					[self fixMacroMenu];
					useTempEngine = YES;
					tempEngine = MetapostEngine;
				} else {
					// An engine in ~/Library/TeXShop/Engines, numbered as the toolbar numbers it.
					useTempEngine = YES;
					tempEngine = [self engineNumberForProgramName:programString];
				}
	}
    
    if ((!done) && (fromAlternateTemp))
    {
        
        programString = [SUD stringForKey: AlternateEngineKey];
        programString = [programString stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        programString = [programString lowercaseString];
        
        if ([programString isEqualToString:@"pdftex"]) {
            useTempEngine = YES;
            tempEngine = TexEngine;
            withLatex = NO;
            theScript = kTypesetViaPDFTeX;
            done = YES;
        } else if ([programString isEqualToString:@"pdflatex"]) {
            useTempEngine = YES;
            tempEngine = LatexEngine;
            withLatex = YES;
            theScript = kTypesetViaPDFTeX;
            done = YES;
        } else if ([programString isEqualToString:@"tex"]) {
            useTempEngine = YES;
            tempEngine = TexEngine;
            withLatex = NO;
            theScript = kTypesetViaGhostScript;
            done = YES;
        } else if ([programString isEqualToString:@"latex"]) {
            useTempEngine = YES;
            tempEngine = LatexEngine;
            withLatex = YES;
            theScript = kTypesetViaGhostScript;
            done = YES;
        } else if ([programString isEqualToString:@"personaltex"]) {
            useTempEngine = YES;
            tempEngine = TexEngine;
            withLatex = NO;
            theScript = kTypesetViaPersonalScript;
            done = YES;
        } else if ([programString isEqualToString:@"personallatex"]) {
            useTempEngine = YES;
            tempEngine = LatexEngine;
            withLatex = YES;
            theScript = kTypesetViaPersonalScript;
            done = YES;
        } else if ([programString isEqualToString:@"bibtex"]) {
            [[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
            useTempEngine = YES;
            tempEngine = BibtexEngine;
            // whichEngine = BibtexEngine;
            // [[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
            // [self fixMacroMenu];
            done = YES;
        } else if ([programString isEqualToString:@"makeindex"]) {
            // [[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
            useTempEngine = YES;
            tempEngine = IndexEngine;
            // whichEngine = IndexEngine;
            // [[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
            // [self fixMacroMenu];
            done = YES;
        } else if ([programString isEqualToString:@"metapost"]) {
            [[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
            whichEngine = MetapostEngine;
            [[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
            [self fixMacroMenu];
            useTempEngine = YES;
            tempEngine = MetapostEngine;
            done = YES;
        } else {
            i = UserEngine;
            j = [programButton numberOfItems];
            while ((i <= j) && (! done)) {
                i++;
                if ([[[[programButton itemAtIndex: (i - 2)] title] lowercaseString] isEqualToString:programString]) {
                    done = YES;
                    useTempEngine = YES;
                    tempEngine = i - 1;
                }
            }
        }
    }
    
   
	// Old Stuff
	if ((! done) && ([SUD boolForKey:UseOldHeadingCommandsKey])) {
		myRange.length = 1;
		myRange.location = 0;
		mystart = 0;
		myend = 0;
		// The range {0, 1} is out of bounds for an empty document.
		if ([theSource length] > 0)
			[theSource getLineStart:&mystart end: &myend contentsEnd: nil forRange:myRange];
		if (myend > (mystart + 2)) {
			myRange.location = 0;
			myRange.length = myend - mystart - 1;
			theKey = [theSource substringWithRange:myRange];
			myList = [theKey componentsSeparatedByString:@" "];
			if ((theKey) && ([myList count] > 0))
				theKey = [myList objectAtIndex:0];
		}
		else
			theKey = nil;

		if ((theKey) && ([theKey isEqualToString:@"%&pdftex"])) {
			withLatex = NO;
			theScript = kTypesetViaPDFTeX;
		} else if ((theKey) && ([theKey isEqualToString:@"%&pdflatex"])) {
			withLatex = YES;
			theScript = kTypesetViaPDFTeX;
		} else if ((theKey) && ([theKey isEqualToString:@"%&tex"])) {
			withLatex = NO;
			theScript = kTypesetViaGhostScript;
		} else if ((theKey) && ([theKey isEqualToString:@"%&latex"])) {
			withLatex = YES;
			theScript = kTypesetViaGhostScript;
		} else if ((theKey) && ([theKey isEqualToString:@"%&personaltex"])) {
			withLatex = NO;
			theScript = kTypesetViaPersonalScript;
		} else if ((theKey) && ([theKey isEqualToString:@"%&personallatex"])) {
			withLatex = YES;
			theScript = kTypesetViaPersonalScript;
		} else if (theKey) {
			length = [theKey length];
			theRange.location = 0;
			theRange.length = 10;
			if ((length > 10) && ([[theKey substringWithRange:theRange] isEqualToString:@"%&program="])) {
				theRange.location = 10;
				theRange.length = length - 10;
				NSString *programName = [theKey substringWithRange: theRange];
				NSString *lowerprogramName = [programName lowercaseString];

				if ([lowerprogramName isEqualToString:@"pdftex"]) {
					withLatex = NO;
					theScript = kTypesetViaPDFTeX;
				} else if ([lowerprogramName isEqualToString:@"pdflatex"]) {
					withLatex = YES;
					theScript = kTypesetViaPDFTeX;
				} else if ([lowerprogramName isEqualToString:@"tex"]) {
					withLatex = NO;
					theScript = kTypesetViaGhostScript;
				} else if ([lowerprogramName isEqualToString:@"latex"]) {
					withLatex = YES;
					theScript = kTypesetViaGhostScript;
				} else if ([lowerprogramName isEqualToString:@"personaltex"]) {
					withLatex = NO;
					theScript = kTypesetViaPersonalScript;
				} else if ([lowerprogramName isEqualToString:@"personallatex"]) {
					withLatex = YES;
					theScript = kTypesetViaPersonalScript;
				} else if ([lowerprogramName isEqualToString:@"metapost"]) {
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
					whichEngine = MetapostEngine;
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
					[self fixMacroMenu];
					useTempEngine = YES;
					tempEngine = MetapostEngine;
				} else if ([lowerprogramName isEqualToString:@"bibtex"]) {
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
					whichEngine = BibtexEngine;
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
					[self fixMacroMenu];
					useTempEngine = YES;
					tempEngine = BibtexEngine;
				} else if ([lowerprogramName isEqualToString:@"makeindex"]) {
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
					whichEngine = IndexEngine;
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
					[self fixMacroMenu];
					useTempEngine = YES;
					tempEngine = IndexEngine;
				}
                
            /*      else if ([lowerprogramName isEqualToString:@"context"]) {
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
					whichEngine = ContextEngine;
					[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
					[self fixMacroMenu];
				}
             */
                    else {
					i = UserEngine;
					j = [programButton numberOfItems];
					done = NO;
					while ((i <= j) && (! done)) {
						i++;
						if ([[[[programButton itemAtIndex: (i - 2)] title] lowercaseString] isEqualToString:[programName lowercaseString]]) {
							done = YES;
							useTempEngine = YES;
							tempEngine = i - 1;
						}
					}
				}
			}
		}
	}
	
	}

	// End Old Stuff

	if ((! warningGiven) && ((whichEngineLocal == TexEngine) || (whichEngineLocal == LatexEngine)) && (theScript == kTypesetViaPDFTeX) && ([SUD boolForKey:WarnForShellEscapeKey])) {
		if (withLatex)
			myEngine = [[SUD stringForKey:LatexCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
		else
			myEngine = [[SUD stringForKey:TexCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
		
		// search for -shell-escape or --shell-escape
		if (! TSTeXCommandHasShellEscape(myEngine))
			warningGiven = YES;
		else {
			// The answer goes on with this request only (sheetDidEnd:returnCode:contextInfo:).
			NSBeginCriticalAlertSheet (nil, nil, NSLocalizedString(@"Omit Shell Escape", @"Omit Shell Escape"), NSLocalizedString(@"Cancel", @"Cancel"),
									  textWindow, self, @selector(sheetDidEnd:returnCode:contextInfo:), NULL, (void *)(uintptr_t)request,
									  NSLocalizedString(@"Warning: Using Shell Escape", @"Warning: Using Shell Escape"));
			// The engine of this request stays for the answer (completeSaveFinished).
			return;
		}
	}

	[self completeSaveFinished];
    }
    @catch (NSException *exception) {
        NSLog(@"Typesetting stopped by an exception: %@: %@", [exception name], [exception reason]);
        useTempEngine = NO;
        taskDone = YES;
        if (self.texTask == nil) {
            [self endTypesetAnnotationLock];
            [self endScriptTypesetRunRefusedForAnnotations:NO];
        }
    }
}

- (BOOL) startTask: (NSTask*) task running: (NSString*) leafname withArgs: (NSMutableArray*) args inDirectoryContaining: (NSString*) sourcePath withEngine: (NSInteger)theEngine
{
    return [self startTask:task running:leafname withArgs:args inDirectoryContaining:sourcePath withEngine:theEngine usersOwnCommand:NO];
}

// usersOwnCommand: the command is a Personal Script, which the engine profiles do not set.
- (BOOL) startTask: (NSTask*) task running: (NSString*) leafname withArgs: (NSMutableArray*) args inDirectoryContaining: (NSString*) sourcePath withEngine: (NSInteger)theEngine usersOwnCommand: (BOOL)usersOwnCommand
{
    return [self startTask:task running:leafname withArgs:args inDirectoryContaining:sourcePath withEngine:theEngine usersOwnCommand:usersOwnCommand environment:nil];
}

// environment: the one already used to look for Ghostscript for this typesetting; nil makes a new one.
- (BOOL) startTask: (NSTask*) task running: (NSString*) leafname withArgs: (NSMutableArray*) args inDirectoryContaining: (NSString*) sourcePath withEngine: (NSInteger)theEngine usersOwnCommand: (BOOL)usersOwnCommand environment: (NSDictionary *)environment
{
	BOOL            isFile;
	BOOL            isExecutable;
    NSURL           *myFileURL, *myCurrentDirectoryURL;
    BOOL            result;
    NSError         *error = nil;
    BOOL            DisplayLogs, MainLogs;
    
    // Not needed since "sudden halt" bug is fixed
    MainLogs = NO;
    DisplayLogs = NO;
    
    if (MainLogs)
        NSLog(@"startTask");
    
    doAbort = NO;
	
    // Ensure we have an absolute filename for the executable, prepending  the teTeX bin path if need be.
   NSString* filename = leafname;
   if (filename != nil && [filename length] > 0 && ([filename characterAtIndex: 0] != '/') && ([filename characterAtIndex: 0] != '~')) {
       NSString* tetexBinPath = [[[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath] stringByAppendingString:@"/"];
       filename = [tetexBinPath stringByAppendingString: leafname];
   }
	
	// If the executable doesn't exist, we can't launch it.
	filename = [filename stringByExpandingTildeInPath];
	
	if (theEngine >= UserEngine) {
		isFile = [[NSFileManager defaultManager] fileExistsAtPath: filename];
		if (! isFile) {
			NSBeginAlertSheet(NSLocalizedString(@"Can't find required tool.", @"Can't find required tool."),
							  nil, nil, nil,[textView window], nil, nil, nil, nil,
							  NSLocalizedString(@"%@ does not exist.", @"%@ does not exist."), filename);
			return FALSE;
		} else
			isExecutable = [[NSFileManager defaultManager] isExecutableFileAtPath: filename];
		if (! isExecutable) {
			NSBeginAlertSheet(NSLocalizedString(@"Can't find required tool.", @"Can't find required tool."),
							  nil,nil,nil,[textView window],nil,nil,nil,nil,
							  NSLocalizedString(@"%@ does not have the executable bit set.", @"%@ does not have the executable bit set."), filename);
			return FALSE;
		}
	}
	else
		isExecutable = [[NSFileManager defaultManager] isExecutableFileAtPath: filename];
	if (filename == nil || [filename length] == 0 || isExecutable == FALSE) {
        NSBeginAlertSheet(NSLocalizedString(@"Can't find required tool.", @"Can't find required tool."),
                          nil, nil, nil, [textView window], nil, nil, nil, nil, @"%@",
                          TSMissingProgramAdvice(leafname, filename, usersOwnCommand));
        return FALSE;
    }
	
	// We know the executable is okay, so give it a go...

    [task setArguments: args];
    [task setEnvironment: environment ?: [self environmentForSubTask]];
    [task setStandardOutput: self.outputPipe];
    [task setStandardError: self.outputPipe];
    [task setStandardInput: self.inputPipe];

    
    if (task != self.indexTask)
    {
    
    if (MainLogs)
        NSLog(@"got to using termination Handler");
        
    // The handler reads nothing from the task's output. That pipe is the console's: what the task
    // printed last, as TeX does all at once after an answer in the console, reaches the console
    // through writeTexOutput:, also after the task has ended.
    task.terminationHandler = ^(NSTask *myTask){
        int theReason = (int)myTask.terminationReason;
        int theStatus = [myTask terminationStatus];
        if (DisplayLogs)
            NSLog(@"The status is %d:", theStatus);
        self->doAbort = NO;
        if ((theReason != NSTaskTerminationReasonExit || theStatus != 0) && DisplayLogs) {
            NSMutableArray *cmd = [NSMutableArray arrayWithObject: myTask.launchPath ?: @""];
            [cmd addObjectsFromArray: myTask.arguments ?: @[]];
            NSLog(@"Failed executing: %@.", [cmd componentsJoinedByString: @" "]);
            NSLog(@"Termination Reason: %d.", theReason);
        }
         
        [self performSelectorOnMainThread: @selector(checkATaskStatusFromTerminationRoutine:) withObject:myTask waitUntilDone:NO];
    };
    }
        
    NSString *failureReason = nil;
    result = NO;
    @try {
#ifdef HIGHSIERRAORHIGHER
    if (atLeastHighSierra) // && (task != self.indexTask))
        {
            myFileURL = [NSURL fileURLWithPath:filename isDirectory:NO];
            task.executableURL = myFileURL;
            myCurrentDirectoryURL = [NSURL fileURLWithPath:[sourcePath stringByDeletingLastPathComponent] isDirectory:YES];
            task.currentDirectoryURL = myCurrentDirectoryURL;
            if (DisplayLogs)
                NSLog(@"Start task");
            result = [task launchAndReturnError:&error];
            if (! result)
                failureReason = [error localizedDescription];
        }
    else
#endif
        {
            [task setLaunchPath: filename];
            [task setCurrentDirectoryPath: [sourcePath stringByDeletingLastPathComponent]];
            [task launch];
            result = YES;
        }
    }
    @catch (NSException *exception) {
        result = NO;
        failureReason = [exception reason];
    }

    // A task that failed to launch must not stay referenced: terminating
    // an unlaunched NSTask raises an exception.
    if (! result) {
        NSString *failureMessage = [NSString stringWithFormat: @"\nFailed executing: %@\n%@\n", filename, (failureReason ?: @"")];
        NSLog(@"%@", failureMessage);
        TSAppendConsoleOutput(outputText, failureMessage, nil);
        if (task == self.texTask)
            self.texTask = nil;
        else if (task == self.bibTask)
            self.bibTask = nil;
        else if (task == self.indexTask)
            self.indexTask = nil;
        else if (task == self.metaFontTask)
            self.metaFontTask = nil;
        return FALSE;
    }
    [self recordProcessGroupOfTask: task];
    [self consoleRunStartedTask: task];
        return TRUE;
}


- (void) completeSaveFinished
{
	NSString		*myFileName;
	NSMutableArray	*args;
	NSDictionary	*myAttributes;
	NSString		*imagePath;
	NSString		*sourcePath;
	NSString            *gsPath;
	BOOL                continuous;
	NSInteger                 whichEngineLocal;
    BOOL        MainLogs;
    BOOL        KeepConsoleClosed;
    NSString   *userEngineName1, *userEnginePath1, *normalizedEnginePath1, *textOfEngine1;
    
    KeepConsoleClosed = NO;

    self.PreviewType = 0;
    
	whichEngineLocal = useTempEngine ? tempEngine : whichEngine;

	// The engine file of the document that asked to typeset is not in this window's list.
	if (whichEngineLocal > [programButton numberOfItems]) {
		NSAlert *alert = [[NSAlert alloc] init];
		alert.messageText = NSLocalizedString(@"Typesetting engine cannot be found.", @"Typesetting engine cannot be found.");
		alert.informativeText = [(_typesetRequestEngineTitle ?: @"") stringByAppendingString:@".engine"];
		NSWindow *window = [self windowForSheet];
		if (window != nil && window.attachedSheet == nil)
			[alert beginSheetModalForWindow:window completionHandler:nil];
		else
			[alert runModal];
		useTempEngine = NO;
		taskDone = YES;
		// A script waiting with taskdone goes on.
		[self endScriptTypesetRunRefusedForAnnotations:NO];
		return;
	}

    // Unsaved annotations are asked about before files are trashed or the PDF is replaced (Issue #92).
    if (! [self annotationsLetTypesetStart]) {
        useTempEngine = NO;
        taskDone = YES;
        // A script waiting with taskdone is told why nothing started.
        [self endScriptTypesetRunRefusedForAnnotations:YES];
        return;
    }
    
    if (whichEngineLocal >= UserEngine)
    {
        userEngineName1 = [[[programButton itemAtIndex:(whichEngineLocal - 1)] title] stringByAppendingString:@".engine"];
        userEnginePath1 = [[EnginePath stringByAppendingString:@"/"] stringByAppendingString: userEngineName1];
        normalizedEnginePath1 = [userEnginePath1 stringByExpandingTildeInPath];
        textOfEngine1 = [NSString stringWithContentsOfFile: normalizedEnginePath1 encoding:NSISOLatin9StringEncoding  error: NULL];
        if ([textOfEngine1 containsString: @"!TEX-noConsole"])
             KeepConsoleClosed = YES;
    }
         
    
    
    
    
    // Not needed since "sudden halt" bug is fixed
    MainLogs = NO;
    
    if (MainLogs)
        NSLog(@"completeSaveFinished");
    
	continuous = typesetContinuously;
	typesetContinuously = NO;

	myFileName = [[self fileURL] path];
	if ([myFileName length] > 0) {
		
		if (self.startDate != nil) {
	//		[self.startDate release];
			self.startDate = nil;
		}
		
		imagePath = [[[[self fileURL] path] stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
		
		if ([[NSFileManager defaultManager] fileExistsAtPath: imagePath]) {
			myAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath: imagePath error:NULL];
			self.startDate = [myAttributes objectForKey:NSFileModificationDate];
		} else
			self.startDate = nil;
		
		sourcePath = myFileName;
		
		
		
		args = [NSMutableArray array];
		
		self.outputPipe = [NSPipe pipe];
		self.readHandle = [self.outputPipe fileHandleForReading];
		// [self.readHandle readInBackgroundAndNotify];
        [self.readHandle waitForDataInBackgroundAndNotify];
		self.inputPipe = [NSPipe pipe];
		self.writeHandle = [self.inputPipe fileHandleForWriting];
		
		consoleCleanStart = YES;
		[self beginConsoleRun];
		[outputText setSelectable: YES];
		[outputText selectAll:self];
		[outputText replaceCharactersInRange: [outputText selectedRange] withString:@""];
		[texCommand setStringValue:@""];
		// Output can be selected and copied while TeX runs; it is never editable.
		[outputText setEditable: NO];
		[outputText setSelectable: YES];
		typesetStart = NO;
		// The following command produces an unwanted tex input event for reasons
		//     I do not understand; the event will be discarded because typesetStart = NO
		//     and it is received before tex output to the console occurs.
		//     RMK; 7/3/2001.
		[outputWindow makeFirstResponder: texCommand];
		
		
		[self showConsoleTitleForPath: imagePath];
		if (self.consoleRunBehavior == TSConsoleShowOnError) {
			if (![outputWindow isVisible])
				[outputWindow orderBack: self];
				// BOOL front = [SUD boolForKey: BringPdfFrontOnTypesetKey];
				//if (front)
				//		[outputWindow makeKeyWindow];
		} else if (self.consoleRunBehavior == TSConsoleShowKeepingFocus) {
			if (! KeepConsoleClosed)
				[self showConsoleKeepingFocus];
		} else if (! KeepConsoleClosed)
            {
			if ([SUD boolForKey: BringPdfFrontOnTypesetKey])
				[outputWindow makeKeyAndOrderFront: self];
			else
				[outputWindow orderFront: self];
            }
        
		
		
		
		//   if (whichEngine < 5)
        if ((whichEngineLocal == TexEngine) || (whichEngineLocal == LatexEngine) || (whichEngineLocal == MetapostEngine)) { //} || (whichEngineLocal == ContextEngine)) {
			NSString* enginePath = 0;
			NSString* myEngine = 0;
			if (self.texTask != nil) {
				if ([self.texTask isRunning])
					[self.texTask terminate];
		//		[self.texTask release];
				self.texTask = nil;
			}
			self.texTask = [[NSTask alloc] init];
			
    /*
			if (whichEngineLocal == ContextEngine) {
				if (theScript == kTypesetViaPDFTeX) {
					enginePath = [[NSBundle mainBundle] pathForResource:@"contextwrap" ofType:nil inDirectory:@"Shellscripts"];
					[args addObject: [[[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath] stringByAppendingString:@"/"]];
					if (continuous)
						[args addObject:@"YES"];
					else
						[args addObject:@"NO"];
				} else {
					enginePath = [[NSBundle mainBundle] pathForResource:@"contextdviwrap" ofType:nil inDirectory:@"Shellscripts"];
					if (continuous)
						[args addObject:@"YES"];
					else
						[args addObject:@"NO"];
					gsPath = [[SUD stringForKey:GSBinPath] stringByExpandingTildeInPath]; // 1.35 (D)
					[args addObject: gsPath];
					if (([SUD integerForKey:DistillerCommandKey] == 1) && (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_2))
						[args addObject: @"Panther"];
					else
						[args addObject: @"Ghostscript"];
					[args addObject: [[[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath] stringByAppendingString:@"/"]];
					[args addObject: @"no"];
				}
			} else
     */
            BOOL personalScriptCommand = NO;
            if (whichEngineLocal == MetapostEngine) {
				NSString* mpEngineString = @"metapostwrap";
				enginePath = [[NSBundle mainBundle] pathForResource:mpEngineString ofType:nil inDirectory:@"Shellscripts"];
				if (continuous)
					[args addObject: @"YES"];
				else
					[args addObject: @"NO"];
				gsPath = [[SUD stringForKey:GSBinPath] stringByExpandingTildeInPath]; // 1.35 (D)
				[args addObject: gsPath];
				[args addObject: [[[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath] stringByAppendingString:@"/"]];
			} else {
				switch (theScript) {
					case kTypesetViaPDFTeX:
						if (withLatex)
							myEngine = [[SUD stringForKey:LatexCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
						else
							myEngine = [[SUD stringForKey:TexCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
						
						// Run from a script, TeX must not stop at an error to wait for an answer.
						if (continuous) {
							myEngine = [myEngine stringByAppendingFormat:@" %@interaction=nonstopmode ", TSTeXOptionDashes(myEngine)];
						}
							
							if (omitShellEscape) {
								if (TSTeXCommandHasShellEscape(myEngine))
									myEngine = TSTeXCommandWithoutShellEscape(myEngine);
								else
									warningGiven = YES;
							}
							break;
						
					case kTypesetViaGhostScript:
						if (continuous) {
							if (withLatex) {
								enginePath = [[NSBundle mainBundle] pathForResource:@"altpdflatex" ofType:nil inDirectory:@"Shellscripts"];
								myEngine = [enginePath stringByAppendingString:@" --maxpfb --tex-path "];
								myEngine = [myEngine stringByAppendingString: [[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath]]; // 1.35 (D)
																																				  // fixPath = NO;
							} else {
								enginePath = [[NSBundle mainBundle] pathForResource:@"altpdftex" ofType:nil inDirectory:@"Shellscripts"];
								myEngine = [enginePath stringByAppendingString:@" --maxpfb --tex-path "];
								myEngine = [myEngine stringByAppendingString: [[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath]]; // 1.35 (D)
																																				  // fixPath = NO;
							}
						} else {
							[self testGSCommandKey];
							if (withLatex)
								myEngine = [[SUD stringForKey:LatexGSCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
							else
								myEngine = [[SUD stringForKey:TexGSCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
						}
						
						break;
						
					case kTypesetViaPersonalScript:
						
						if (withLatex)
							myEngine = [[SUD stringForKey:LatexScriptCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
						else
							myEngine = [[SUD stringForKey:TexScriptCommandKey] stringByExpandingTildeInPath]; // 1.35 (D;
						
						// The factory Personal Script is a single space: that is no script either.
						if ([myEngine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) {
							if (withLatex)
								myEngine = [[SUD stringForKey:LatexCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
							else
								myEngine = [[SUD stringForKey:TexCommandKey] stringByExpandingTildeInPath]; // 1.35 (D)
						} else
							personalScriptCommand = YES;
							
						break;
						
				}
			}
			
			
			//  if ((whichEngine != 2) && (whichEngine != 3) && (whichEngine != 4)) {
            if ((whichEngineLocal != MetapostEngine)) { //} && (whichEngineLocal != ContextEngine)) {
				
				enginePath = [self separate:myEngine into:args];

          
               
                
			}
			
			// Koch: Feb 20; this allows spaces everywhere in path except
			// file name itself
			[args addObject: [sourcePath lastPathComponent]];
			// metapostwrap takes the MetaPost command of Settings > Typesetting after the file name:
			// the program, then its options.
			if (whichEngineLocal == MetapostEngine) {
				NSString *metapostCommand = [[SUD stringForKey:MetaPostEngineKey] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
				NSMutableArray *metapostOptions = [NSMutableArray array];
				NSString *metapostProgram = [self separate:(metapostCommand.length > 0 ? metapostCommand : @"mpost") into:metapostOptions];
				[args addObject: [metapostProgram stringByExpandingTildeInPath]];
				[args addObjectsFromArray: metapostOptions];
			}
			
			/*
			 if ((enginePath != nil) && ([[NSFileManager defaultManager] fileExistsAtPath: enginePath])) {
				 [texTask setCurrentDirectoryPath: [sourcePath stringByDeletingLastPathComponent]];
				 [texTask setEnvironment: [self environmentForSubTask]];
				 [texTask setLaunchPath:enginePath];
				 [texTask setArguments:args];
				 [texTask setStandardOutput: outputPipe];
				 [texTask setStandardError: outputPipe];
				 [texTask setStandardInput: inputPipe];
				 [texTask launch];
				 
			 }
			 else {
				 */
			NSArray *ghostscriptFolders = (theScript == kTypesetViaGhostScript) ? TSGhostscriptFoldersForCommand(enginePath, args) : nil;
			// The typesetting looks for Ghostscript in the PATH it gives the command.
			NSDictionary *typesetEnvironment = [self environmentForSubTask];
			if ((ghostscriptFolders != nil) && ! [self ghostscriptIsAvailableAlsoIn: ghostscriptFolders path: [typesetEnvironment objectForKey:@"PATH"]]) {
				self.texTask = nil;
			} else if ([self startTask: self.texTask running: enginePath withArgs: args inDirectoryContaining: sourcePath withEngine:whichEngineLocal usersOwnCommand:personalScriptCommand environment: typesetEnvironment] == FALSE) {
		//		[self.inputPipe release];
		//		[self.outputPipe release];
		//		[self.texTask release];
				self.texTask = nil;
			}
			 } else if (whichEngineLocal == BibtexEngine) {
                 
                 // New Stuff
                 NSUInteger length;
                 BOOL       done;
                 NSUInteger linesTested, offset;
                 NSRange    myRange, theRange, bibRange, newBibRange;
                 NSString   *theSource, *testString, *bibString;
                 NSUInteger start, end, irrelevant;
                 
                 theSource = [[self textView] string];
                 
                 length = [theSource length];
                 done = NO;
                 linesTested = 0;
                 myRange.location = 0;
                 myRange.length = 1;
                 
                 
                 while ((myRange.location < length) && (!done) && (linesTested < 20)) {
                         [theSource getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
                         myRange.location = end;
                         myRange.length = 1;
                         linesTested++;
                         
                         theRange.location = start; theRange.length = (end - start);
                         testString = [theSource substringWithRange: theRange];
                         
                         bibRange = [testString rangeOfString:@"% !BIB TS-program ="];
                         offset = 19;
                         if (bibRange.location == NSNotFound) {
                             bibRange = [testString rangeOfString:@"%!BIB TS-program ="];
                             offset = 18;
                         }
                         if (bibRange.location == NSNotFound) {
                             bibRange = [testString rangeOfString:@"% !BIB program ="];
                             offset = 16;
                         }
                         if (bibRange.location == NSNotFound) {
                             bibRange = [testString rangeOfString:@"%!BIB program ="];
                             offset = 15;
                         }
                         if (bibRange.location != NSNotFound) {
                             newBibRange.location = bibRange.location + offset;
                             newBibRange.length = [testString length] - newBibRange.location;
                             if (newBibRange.length > 0) {
                                 bibString = [[testString substringWithRange: newBibRange]
                                                  stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                                 done = YES;
                             }
                         }
                 }
                    
				 NSString* bibPath = [sourcePath stringByDeletingPathExtension];
				 // Koch: ditto; allow spaces in path
				 [args addObject: [bibPath lastPathComponent]];
				 
				 if (self.bibTask != nil) {
					 if ([self.bibTask isRunning])
					     [self.bibTask terminate];
			//		 [self.bibTask release];
					 self.bibTask = nil;
				 }
				
                 
                 NSMutableArray *bibtexArgs;
                 NSString *bibtexEngineString;
                 NSString *bibProgramPath, *tetexBinPath;;
                 
                 if (done) {
                     bibtexArgs = [NSMutableArray arrayWithCapacity:0];
                     bibtexEngineString = [self separate: bibString into:bibtexArgs];
                     [bibtexArgs addObjectsFromArray:args];
                     
                    }
                 
                
                 else {
                 
                 // modified by Terada
                 bibtexArgs = [NSMutableArray arrayWithCapacity:0];
                 // Only text is a command: -stringForKey: would turn a number or a Boolean into "17" or "0".
                 id bibSetting = [SUD objectForKey:BibTeXengineKey];
                 bibtexEngineString = [self separate:([bibSetting isKindOfClass:NSString.class] ? bibSetting : nil) into:bibtexArgs];
                 [bibtexArgs addObjectsFromArray:args];
                 }
                 
                 
                 // `% !BIB program =` without a program, or a cleared BibTeX setting: BibTeX itself.
                 if (bibtexEngineString.length == 0)
                     bibtexEngineString = @"bibtex";
                 tetexBinPath = [[[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath] stringByAppendingString:@"/"];
                 bibProgramPath = [tetexBinPath stringByAppendingString: bibtexEngineString];
                 
                 if ( ! [[NSFileManager defaultManager] fileExistsAtPath: bibProgramPath]) {
                     NSString *message = NSLocalizedString(@"The program ", @"The program ");
                     message = [[message stringByAppendingString: bibtexEngineString] stringByAppendingString: NSLocalizedString(@" does not exist.", @" does not exist.")];
                     
                     NSRunAlertPanel(NSLocalizedString(@"Error", @"Error"), @"%@", 
                                  nil,
                                     nil, nil, message);
                 }
                 else {
                     
                     
                     self.bibTask = [[NSTask alloc] init];
                     if ([self startTask: self.bibTask running: bibtexEngineString withArgs: bibtexArgs inDirectoryContaining: sourcePath withEngine:whichEngineLocal] == FALSE)
                         self.bibTask = nil;
                 }
             
        
		 
                 
                  /*
				 NSString* bibtexEngineString;
				
				  switch ([SUD integerForKey:BibtexCommandKey]) {
				  case 0: bibtexEngineString = @"bibtex"; break;
				  case 1: bibtexEngineString = @"jbibtex"; break;
				  default: bibtexEngineString = @"bibtex"; break;
				  } // comment out by Terada
				 bibtexEngineString = [SUD objectForKey:BibTeXengineKey]; // modified by Terada
                 [self startTask: bibTask running: bibtexEngineString withArgs: args inDirectoryContaining: sourcePath withEngine:whichEngineLocal];
                 */
                 
             }  else if (whichEngineLocal == IndexEngine) {
				 NSString* indexPath = [sourcePath stringByDeletingPathExtension];
				 // Koch: ditto, spaces in path
                 // The index command of Settings > Typesetting, with its options before the index file.
                 NSString *indexCommand = [[SUD stringForKey:MakeIndexEngineKey] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                 NSString *indexEngineString = [self separate:(indexCommand.length > 0 ? indexCommand : @"makeindex") into:args];
                 [args addObject: [[indexPath lastPathComponent] stringByAppendingPathExtension: @"idx"]];
				 
				 if (self.indexTask != nil) {
					 if ([self.indexTask isRunning])
					     [self.indexTask terminate];
			//		 [self.indexTask release];
					 self.indexTask = nil;
				 }
				 self.indexTask = [[NSTask alloc] init];
				 if ([self startTask: self.indexTask running: indexEngineString withArgs: args inDirectoryContaining: sourcePath withEngine:whichEngineLocal] == FALSE)
					 self.indexTask = nil;
			  } else if (whichEngineLocal >= UserEngine) {
				 NSString* userEngineName = [[[programButton itemAtIndex:(whichEngineLocal - 1)] title] stringByAppendingString:@".engine"];
				 NSString* userEnginePath = [[EnginePath stringByAppendingString:@"/"] stringByAppendingString: userEngineName];
                  
                  NSString* normalizedEnginePath;
                  NSString* textOfEngine;
                  
                  normalizedEnginePath = [userEnginePath stringByExpandingTildeInPath];
                  textOfEngine = [NSString stringWithContentsOfFile: normalizedEnginePath encoding:NSISOLatin9StringEncoding  error: NULL];
                  if ([textOfEngine containsString: @"!TEX-noPreview"])
                      self.PreviewType = 1;
                  else if ([textOfEngine containsString: @"!TEX-bothPreview"])
                      self.PreviewType = 4;
                  else if ([textOfEngine containsString: @"!TEX-pdfPreview"])
                      self.PreviewType = 2;
                  else if ([textOfEngine containsString: @"!TEX-htmlPreview"])
                      self.PreviewType = 3;
                  
                   // NSLog(@"This is the spot to consult the engine script");
                  
                  
				 // NSString* userPath = [sourcePath stringByDeletingPathExtension];
				 // Koch: ditto, spaces in path
				 // [args addObject: [userPath lastPathComponent]];
				 [args addObject: [sourcePath lastPathComponent]];
                  
                  if (parameterExists)
                      [args addObject: parameterString];
                  else
                      [args addObject: @" "];
                  
                  NSString *tetexBinPath = [[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath];
                  NSString *alternateBinPath = [[SUD stringForKey:AltPathKey] stringByExpandingTildeInPath];
                  if ( self.useAlternatePath )
                      [args addObject: alternateBinPath];
                  else
                      [args addObject: tetexBinPath];

				 
				 if (self.texTask != nil) {
					 if ([self.texTask isRunning])
					     [self.texTask terminate];
		//			 [self.texTask release];
					 self.texTask = nil;
				 }
				 self.texTask = [[NSTask alloc] init];
				 
				 if ([self startTask: self.texTask running: userEnginePath withArgs: args inDirectoryContaining: sourcePath withEngine:whichEngineLocal] == FALSE) {
		//			 [self.inputPipe release];
		//			 [self.outputPipe release];
		//			 [self.texTask release];
					 self.texTask = nil;
				 }
			 }
			}
	useTempEngine = NO;
	// No job started: the PDF may be edited again.
	if (self.texTask == nil)
		[self endTypesetAnnotationLock];
	// A script waits for BibTeX and MakeIndex as well, until their tasks end.
	if (! [self typesetRunHasTask])
		[self endScriptTypesetRunRefusedForAnnotations:NO];
}

// Whether a task of the run in progress is still to end: TeX, BibTeX, MakeIndex or MetaFont.
- (BOOL)typesetRunHasTask
{
	return self.texTask != nil || self.bibTask != nil || self.indexTask != nil || self.metaFontTask != nil;
}


-(void)sheetDidEnd:(NSWindow *)sheet returnCode:(NSInteger)returnCode contextInfo:(void *)contextInfo
{
	// Only the Typeset asked for last goes on, and not one that Abort stopped while the sheet was up.
	NSUInteger request = (NSUInteger)(uintptr_t)contextInfo;
	if (request != typesetRequest || request == abortedTypesetRequest)
		return;
	switch (returnCode) {
		case NSAlertDefaultReturn:
			warningGiven = YES;
			[self completeSaveFinished];
			break;
			
		case NSAlertAlternateReturn: // this says omit -shell-escape
			warningGiven = YES;
			omitShellEscape = YES;
			[self completeSaveFinished];
			break;
			
		case NSAlertOtherReturn:
			// Nothing starts: a script waiting with taskdone goes on.
			taskDone = YES;
			[self endScriptTypesetRunRefusedForAnnotations:NO];
			break;
	}
}

// Chosen by name: the engine runs whatever a % !TEX TS-program line says, also for a root file.
- (void) doTex: sender
{
	_typesetNamedNext = YES;
	[self doTex1: sender];
}

- (void) doTex1: sender
{
    
// added by mitsu --(J++) Program popup button indicating Program name
	[programButton selectItemWithTitle: @"plain TeX"];
    [sprogramButton selectItemWithTitle: @"plain TeX"];
	[programButtonEE selectItemWithTitle: @"plain TeX"];
// end addition

	[self doJob:TexEngine withError:YES runContinuously:NO];
}

// Chosen by name: the engine runs whatever a % !TEX TS-program line says, also for a root file.
- (void) doLatex: sender
{
	_typesetNamedNext = YES;
	[self doLatex1: sender];
}

- (void) doLatex1: sender
{
    
// added by mitsu --(J++) Program popup button indicating Program name
	[programButton selectItemWithTitle: @"LaTeX"];
    [sprogramButton selectItemWithTitle: @"LaTeX"];
	[programButtonEE selectItemWithTitle: @"LaTeX"];
// end addition
	[self doJob:LatexEngine withError:YES runContinuously:NO];
}

/*
- (void) doContext: sender
{
	_typesetNamedNext = YES;
	[self doContext1: sender];
}

- (void) doContext1: sender
{
// added by mitsu --(J++) Program popup button indicating Program name
	[programButton selectItemWithTitle: @"ConTeXt"];
    [sprogramButton selectItemWithTitle: @"ConTeXt"];
	[programButtonEE selectItemWithTitle: @"ConTeXt"];
// end addition
	[self doJob:ContextEngine withError:YES runContinuously:NO];
}
*/

// Chosen by name: the engine runs whatever a % !TEX TS-program line says, also for a root file.
- (void) doMetapost: sender
{
	_typesetNamedNext = YES;
	[self doMetapost1: sender];
}

- (void) doMetapost1: sender
{
    
    
// added by mitsu --(J++) Program popup button indicating Program name
	[programButton selectItemWithTitle: @"MetaPost"];
    [sprogramButton selectItemWithTitle: @"MetaPost"];
	[programButtonEE selectItemWithTitle: @"MetaPost"];
// end addition

	[self doJob:MetapostEngine withError:YES runContinuously:NO];
}

- (void) doBibtex: sender
{
    
// added by mitsu --(J++) Program popup button indicating Program name
	// [programButton selectItemWithTitle: @"BibTeX"];
    // [sprogramButton selectItemWithTitle: @"BibTeX"];
	// [programButtonEE selectItemWithTitle: @"BibTeX"];
// end addition
	[self doJob:BibtexEngine withError:NO runContinuously:NO];
}

- (void) doIndex: sender
{
    
// added by mitsu --(J++) Program popup button indicating Program name
	// [programButton selectItemWithTitle: @"MakeIndex"];
    // [sprogramButton selectItemWithTitle: @"MakeIndex"];
	// [programButtonEE selectItemWithTitle: @"MakeIndex"];
// end addition
	[self doJob:IndexEngine withError:NO runContinuously:NO];
}

- (void) doMetaFont: sender
{
	// [self doMetaFont1: sender];
}

- (void) doMetaFont1: sender
{
// added by mitsu --(J++) Program popup button indicating Program name
	// [programButton selectItemWithTitle: @"MetaFont"];
    // [sprogramButton selectItemWithTitle: @"MetaFont"];
	// [programButtonEE selectItemWithTitle: @"MetaFont"];
// end addition
	// [self doJob:MetafontEngine withError:NO runContinuously:NO];
}

// The temp forms which follow do not reset the default typeset buttons
- (void) doTexTemp: sender
{
    [self doJobForScript:TexEngine withError:YES runContinuously:NO];
}

- (void) doLatexTemp: sender
{
    [self doJobForScript:LatexEngine withError:YES runContinuously:NO];
}

- (void) doBibtexTemp: sender
{
    [self doJobForScript:BibtexEngine withError:YES runContinuously:NO];
}

- (void) doMetapostTemp: sender
{
    [self doJobForScript:MetapostEngine withError:YES runContinuously:NO];
}
/*
- (void) doContextTemp: sender
{
	[self doJobForScript:ContextEngine withError:YES runContinuously:NO];
}
*/

- (void) doIndexTemp: sender
{
    [self doJobForScript:IndexEngine withError:YES runContinuously:NO];
}

- (void) doMetaFontTemp: sender
{
	// [self doJobForScript:MetafontEngine withError:YES runContinuously:NO];
}

- (void) doTypesetEE: sender
{
    [self doTypeset: sender];
}

- (void) doTypesetForScriptContinuously:(BOOL)method
{
	BOOL	useError;

	useError = NO;
	if ((whichEngine == TexEngine) || (whichEngine == LatexEngine) || (whichEngine == MetapostEngine)) // || (whichEngine == ContextEngine))
		useError = YES;
	if (whichEngine >= UserEngine)
		useError = YES;
// changed by mitsu --(J) Typeset commmand
	[self doJob: whichEngine withError:useError runContinuously:method];
// end change
}

// The keyboard is in this window and part of it when typesetting begins. A field being edited
// stands for its field editor. A root typeset for another file keeps the place handed over by that file.
- (void) recordTypesetReturn
{
    // Separate windows return to the place of the other file only, not to their own WindowAfterTypeset.
    self.typesetReturnFromOtherFile = self.typesetReturnHandedOver;
    if (self.typesetReturnHandedOver) {
        self.typesetReturnHandedOver = NO;
        return;
    }
    NSWindow *window = [NSApp keyWindow];
    NSResponder *responder = window.firstResponder;
    if ([responder isKindOfClass: [NSTextView class]] && [(NSTextView *)responder isFieldEditor]
        && [[(NSTextView *)responder delegate] isKindOfClass: [NSResponder class]])
        responder = (NSResponder *)[(NSTextView *)responder delegate];
    [self setTypesetReturnWindow: window responder: responder];
}

- (void) setTypesetReturnWindow:(NSWindow *)window responder:(NSResponder *)responder
{
    self.typesetReturnWindow = window;
    self.typesetReturnResponder = responder;
}

// This document is typeset as the root of the other one: the keyboard returns to where typesetting
// began in the other one, also through a root of this root.
- (void) takeTypesetReturnFrom:(TSDocument *)document
{
    [self setTypesetReturnWindow: document.typesetReturnWindow responder: document.typesetReturnResponder];
    self.typesetReturnHandedOver = YES;
}

// The windows typesetting returns to, as in separate windows: those with the source, the console and the log.
- (BOOL) holdsTypesetReturnWindow:(NSWindow *)window
{
    return window != nil && (window == textWindow || window == fullSplitWindow || window == outputWindow || window == self.logWindow);
}

// "Return to the original window": the keyboard goes back to where it was when typesetting began, the
// source or the Preview in one of their parts, or the console or the log, also of the file typeset with
// this one as its root. In separate windows this is used for that other file only.
- (BOOL) returnAfterTypeset
{
    if ([SUD integerForKey: BringFrontOnTypesetKey] != 2)
        return NO;
    NSWindow *window = self.typesetReturnWindow;
    if (window == nil || ! [window isVisible])
        return NO;
    TSDocument *owner = [self holdsTypesetReturnWindow: window] ? self : nil;
    for (id document in [[NSDocumentController sharedDocumentController] documents])
        if (owner == nil && [document isKindOfClass: [TSDocument class]] && [(TSDocument *)document holdsTypesetReturnWindow: window])
            owner = document;
    if (owner == nil)
        return NO;
    if (window != fullSplitWindow)
        [window makeKeyAndOrderFront: self];
    NSResponder *responder = self.typesetReturnResponder;
    if ([responder isKindOfClass: [NSView class]] && [(NSView *)responder window] == window
        && ! [(NSView *)responder isHiddenOrHasHiddenAncestor] && [window makeFirstResponder: responder])
        return YES;
    // A part that is hidden or no longer in the window, such as the lower part of a source that was
    // unsplit, does not take the keyboard. In a single window the Preview takes it instead, in the part
    // used last, or the source when the Preview is folded away.
    if (window == [owner fullSplitWindow])
        [window makeFirstResponder: [owner.fullSplitDivider isFolded: NO] ? [owner textView] : [owner fullSplitPreviewPart]];
    return YES;
}

- (void) doTypeset: sender;

 {
    if ([self experimentHasKeyWindow]) {
        [self typesetScrap:sender];
        return;
    }

    NSInteger prefValue = [SUD integerForKey: BringFrontOnTypesetKey];
    if (prefValue == 2)
        WindowAfterTypeset = [NSApplication.sharedApplication keyWindow];
    else
        WindowAfterTypeset = nil;
    self.directRootCommand = YES;
     
//    NSString	*titleString;
	BOOL	useError;
    
    
    NSUInteger modifiers = ([NSEvent modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask);
    
    if (
        (([sender respondsToSelector: @selector(tag)]) && ([sender tag] == -2)) ||
        (modifiers == NSEventModifierFlagOption)
        )
   {
        // Trashed when typesetting starts, after unsaved annotations were asked about (Issue #92).
        _trashAUXForNextRequest = YES;
        _trashAUXNextPDF = ([NSEvent modifierFlags] & NSEventModifierFlagShift) != 0;
   }

   
   useError = NO;
	if ((whichEngine == TexEngine) || (whichEngine == LatexEngine) || (whichEngine == MetapostEngine)) // || (whichEngine == ContextEngine))
		useError = YES;
	if (whichEngine >= UserEngine)
		useError = YES;
// changed by mitsu --(J) Typeset commmand
	[self doJob: whichEngine withError:useError runContinuously:NO];
// end change

/*
	titleString = [sender title];
	if ([titleString isEqualToString: @"TeX"])
		[self doTex:self];
	else if ([titleString isEqualToString: @"LaTeX"])
		[self doLatex: self];
	else if ([titleString isEqualToString: @"MetaPost"])
		[self doMetapost: self];
	else if ([titleString isEqualToString: @"ConTeXt"])
		[self doContext: self];
	else if ([titleString isEqualToString: @"BibTeX"])
		[self doBibtex: self];
	else if ([titleString isEqualToString: @"Index"])
		[self doIndex: self];
	else if ([titleString isEqualToString: @"MetaFont"])
		[self doMetaFont: self];
*/
}

- (void)doAlternateTypeset: sender
{
    BOOL    useError;

    
    fromAlternate = YES;
    useError = NO;
    if ((whichEngine == TexEngine) || (whichEngine == LatexEngine) || (whichEngine == MetapostEngine)) // || (whichEngine == ContextEngine))
        useError = YES;
    if (whichEngine >= UserEngine)
        useError = YES;
// changed by mitsu --(J) Typeset commmand
    [self doJob: whichEngine withError:useError runContinuously:NO];
// end change


}

// This document is the root file of document, which asked to typeset: it typesets with document's engine,
// named or not, Alternate, and the interaction asked for. Its own toolbar choice stays as it is; its own
// % !TEX TS-program line comes first unless the engine was chosen by name.
- (void) continueTypesetRequestOf:(TSDocument *)document
{
	NSInteger engine = document->_typesetRequestEngine;
	NSString *title = nil;
	if (engine >= UserEngine) {
		// An engine file goes by its title; one this window does not list may still give way to this
		// file's own line or the Alternate Engine.
		title = document->_typesetRequestEngineTitle;
		engine = [self engineNumberForProgramName:(title ?: @"")];
		if (engine == 0)
			engine = TSEngineNotListed;
	}
	fromAlternate = document->typesetRequestFromAlternate;
	_typesetContinuedEngineTitle = title;
	// The document the request was made in, also along a chain of roots; taken only if the request is accepted, so
	// a request refused here leaves the requester of the one running.
	self.typesetRequesterNext = document.typesetRequester ?: document;
	[self doTemporaryJob:engine named:document->_typesetRequestNamed withError:document->makeError
		 runContinuously:document->typesetContinuously];
	self.typesetRequesterNext = nil;
}

// The names a % !TEX TS-program line may give besides the engines in ~/Library/TeXShop/Engines.
static NSArray<NSString *> *TSProgramLineBuiltInNames(void)
{
	return @[@"pdftex", @"pdflatex", @"tex", @"latex", @"personaltex", @"personallatex", @"bibtex", @"makeindex", @"metapost"];
}

+ (NSString *) knownProgramLineNameInSource:(NSString *)source engineTitles:(NSArray<NSString *> *)engineTitles
{
	NSUInteger length = [source length];
	NSUInteger start, end, contentsEnd;
	NSRange lineRange = NSMakeRange(0, 0);
	NSInteger linesTested = 0;

	while ((lineRange.location < length) && (linesTested < 20)) {
		[source getLineStart: &start end: &end contentsEnd: &contentsEnd forRange: NSMakeRange(lineRange.location, 0)];
		lineRange.location = end;
		linesTested++;
		NSString *line = [source substringWithRange: NSMakeRange(start, end - start)];
		NSRange programRange = NSMakeRange(NSNotFound, 0);
		for (NSString *form in @[@"%!TEX TS-program =", @"% !TEX TS-program =", @"% !TEX program =", @"%!TEX program ="]) {
			NSRange found = [line rangeOfString: form];
			if (found.location != NSNotFound) {
				programRange = NSMakeRange(NSMaxRange(found), [line length] - NSMaxRange(found));
				break;
			}
		}
		if (programRange.location == NSNotFound || programRange.length == 0)
			continue;
		NSString *name = [[[line substringWithRange: programRange]
						   stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
		if ([TSProgramLineBuiltInNames() containsObject: name])
			return name;
		for (NSUInteger i = UserEngine - 1; i < [engineTitles count]; i++)
			if ([[engineTitles[i] lowercaseString] isEqualToString: name])
				return name;
	}
	return nil;
}

// The number of the engine named name in the toolbar's engine menu, from UserEngine on; 0: none.
// The title of engine in the toolbar menu of this window when it is one of ~/Library/TeXShop/Engines, else nil.
- (NSString *) titleOfUserEngine:(NSInteger)engine
{
	if ((engine < UserEngine) || (engine > [programButton numberOfItems]))
		return nil;
	return [[programButton itemAtIndex:(engine - 1)] title];
}

- (NSInteger) engineNumberForProgramName:(NSString *)name
{
	NSArray<NSString *> *titles = [programButton itemTitles];
	for (NSUInteger i = UserEngine - 1; i < [titles count]; i++)
		if ([[titles[i] lowercaseString] isEqualToString: [name lowercaseString]])
			return (NSInteger)i + 1;
	return 0;
}

- (void) doTexCommand: sender
{
	if ([self sendConsoleLine: [texCommand stringValue]])
		[texCommand setStringValue: @""];
}

// Sends a line to the running TeX and shows it in the console. Returns NO when
// nothing is running that reads input, or when the line cannot be written.
- (BOOL) sendConsoleLine: (NSString *)line
{
	NSData *myData;
	NSString *command;
	NSError *error = nil;
	BOOL sent;

	if (! typesetStart || ! self.inputPipe)
		return NO;
	command = [line stringByAppendingString:@"\n"];
	command = [self filterBackslashes:command];

	// TeX reads what is typed in the encoding of the document (UTF-8 for a UTF-16 document),
	// with backslashes and tildes written as 0x5C and 0x7E, as when the source is saved.
	// In yen mode a yen sign stands for the backslash in every encoding, UTF-8 included.
	myData = [[TSEncodingSupport sharedInstance] dataForText: (g_shouldFilter == kMacJapaneseFilterMode ? filterYenToBackslash(command) : command)
		encoding: (_encoding == NSUnicodeStringEncoding ? NSUTF8StringEncoding : _encoding) byteOrderMark: TSNoByteOrderMark];
	// TeX may have just quit, closing its input.
	sent = TSWriteConsoleInput(self.writeHandle, myData, &error);
	if (! sent) {
		NSBeep();
		return NO;
	}
	[self.consoleWaitDetector inputSent];
	// added by mitsu --(L) reflect tex input and clear tex input field in console window
	BOOL redOutput = [SUD boolForKey: RedConsoleAfterErrorKey];
	TSAppendConsoleOutput(outputText, command, redOutput ? [NSColor redColor] : nil);
	if (redOutput)
		consoleCleanStart = NO;
	// end addition
	return YES;
}

- (void)abort:(id)sender
{
    if ([self experimentHasKeyWindow]) {
        [self.experimentConsole abort:sender];
        return;
    }
    // Option with the console's button stops the output alone; the menu's key equivalent holds Option too
    // (Control-Option-Command-A), so a menu item always stops the tasks.
    BOOL outputOnly = ! [sender isKindOfClass:[NSMenuItem class]]
        && ([[NSApp currentEvent] modifierFlags] & NSEventModifierFlagOption) != 0;
    [self abortTypesettingOutputOnly:outputOnly announcingIdle:YES];
}

// Stops the typesetting of this document and of the roots typesetting for a request made here, however far along
// the roots it went and whichever of them are still open (Abort & Trash Aux Files of the console).
- (void)abortTypesettingAskedForHere
{
    [self abortTypesettingOutputOnly:NO announcingIdle:NO];
    for (NSDocument *document in [NSDocumentController sharedDocumentController].documents)
        if (document != self && [document isKindOfClass:[TSDocument class]] && ((TSDocument *)document).typesetRequester == self)
            [(TSDocument *)document abortTypesettingOutputOnly:NO announcingIdle:NO];
}

- (BOOL)hasRunningJobTask
{
    return self.texTask != nil || self.bibTask != nil || self.indexTask != nil || self.metaFontTask != nil;
}

// outputOnly: the console's output stops and the tasks go on. announcingIdle: NO says nothing when no task runs.
- (void)abortTypesettingOutputOnly:(BOOL)outputOnly announcingIdle:(BOOL)announcingIdle
{
    BOOL running = [self hasRunningJobTask];
    doAbort = YES;
    // A Typeset whose document is being saved does not start when the save ends (saveFinished:).
    abortedTypesetRequest = typesetRequest;
    
	if (! fileIsTex)
		return;
	
    if (outputOnly)
    {
        // NSLog(@"option pressed in abort");
        TSAppendConsoleOutput(outputText, @"\nConsole output killed.\n", nil);
        [self endConsoleRun];
        
        [self.readHandle closeFile];
        self.readHandle = nil;
        return;
       // [self.readHandle waitForDataInBackgroundAndNotify];
    }

	/* The lines of code below kill previously running tasks. This is
	necessary because otherwise the source file will be open when the
	system tries to save a new version. If the source file is open,
	NSDocument makes a backup in /tmp which is never removed. */


   // [outputText setSelectable: YES];
   // [outputText selectAll:self];
	if (running || announcingIdle)
		TSAppendConsoleOutput(outputText, @"\nProcess aborted\n", nil);
	
	// NSString *theString = @"very strange\n"; 
	// NSData *theData = [theString dataUsingEncoding: NSASCIIStringEncoding];
	// [[inputPipe fileHandleForWriting] writeData: theData ];
	
    [outputText setSelectable: YES];

	taskDone = YES;

	[self killRunningTasks];

//	[self.inputPipe release];
	self.inputPipe = 0;
}


// The two routines below run after each Task exits. The crucial tasks are texTask, indexTask, bibTask, metafontTask. For these
// the system uses the new NSTask API for High Sierra and above, including a TerminationHandler. This handler then calls
// "checkATaskStatusFromTerminationRoutine" to clean up for texTask, indexTask, bibTask, and metafontTask.
//
// Until 2018, we did not use a TerminationHandler, and instead relied on NSTaskDidTerminateNotification, which was handled by
// "checkATaskStatus", one routine below. This still holds for many tasks: displayPackageHelpTask (calling texdoc to display
// documentation), convertTask (to
// convert tiff to pdf), and scriptTask (to run Applescript). All of these tasks still use the old NSTask API and call "checkATaskStatus".
// Experiment jobs own their completion and output handlers separately.
// All other tasks are sent to checkATaskStatusFromTerminationRoutine, but this routine really does something significant only
// for the key tasks sent there directly from the TerminationHandler.

- (void)checkATaskStatusFromTerminationRoutine: (NSTask *)theTask
{
    NSString        *imagePath, *htmlImagePath;
    NSString        *alternatePath;
    NSDictionary    *myAttributes;
    NSDate            *endDate;
    NSInteger                status;
    BOOL            alreadyFound;
    BOOL            front;
    BOOL            MainLogs;
    BOOL            doPDF, doHTML;
    NSURL           *theURL;
    NSURLRequest    *theRequest;
    NSURL           *existingURL;
    NSInteger       myFrontOnTypeset;
    
    // Crucial note: I now know that when the bug occurs, this routine is called,
    // possibly with terminationStatus = 13
    
    // Not needed since "sudden halt" bug is fixed
    MainLogs = NO;
    
    if (MainLogs)
        NSLog(@"checkATaskStatusFromTerminationRoutine");

    // The task has exited and is being cleaned up; its process group must
    // not be signalled later.
    [self forgetProcessGroupOfTask: theTask];
    [self consoleRunTaskEnded: theTask];
    if (theTask != nil){
        if (MainLogs)
            NSLog(@"%@", theTask.launchPath);
        if (MainLogs)
            NSLog(@"The status is %d:", [theTask terminationStatus]);
 //       if ([theTask terminationStatus] == 13)
 //           return;
    }
    
    // Not needed since "sudden halt" bug is fixed

//    if (DisplayLogs)
//    {
//        NSLog(@"CheckATaskStatusNew");
//        if (theTask != nil)
//            NSLog(theTask.launchPath);
//    }
    
//    status = [theTask terminationStatus];
//    [outputText setSelectable: YES];
//    taskDone = YES;  // for Applescript
    
    // Key Point: This routine does nothing else except for bibTask, indexTask, metaFontTask, and texTask
    
    if ((theTask == self.bibTask) || (theTask == self.indexTask) || (theTask == self.metaFontTask)) {
        if (self.inputPipe == [theTask standardInput]) {
            //        [self.outputPipe release];
            [self.writeHandle closeFile];
            //        [self.inputPipe release];
            self.inputPipe = 0;
        }
            if (theTask == self.bibTask) {
                if ([self.bibTask isRunning])
                    [self.bibTask terminate];
                //            [self.bibTask release];
                self.bibTask = nil;
            } else if (theTask == self.indexTask) {
                if ([self.indexTask isRunning])
                    [self.indexTask terminate];
                //            [self.indexTask release];
                self.indexTask = nil;
            } else if (theTask == self.metaFontTask) {
                if ([self.metaFontTask isRunning])
                    [self.metaFontTask terminate];
                //            [self.metaFontTask release];
                self.metaFontTask = nil;
            }
            // The run of BibTeX, MakeIndex or MetaFont is over: a script waiting for it goes on.
            if (! [self typesetRunHasTask])
                [self endScriptTypesetRunRefusedForAnnotations:NO];
        }
    
    if (theTask == self.backwardSyncTask)
        [self finishBackwardContextSync];
    
    if (theTask == self.backwardSyncTaskExternal)
        [self finishBackwardContextSyncExternal];
    
    if (theTask == self.forwardSyncTask)
        [self finishForwardContextSync];
   
    [outputText setSelectable: YES];
    taskDone = YES; // for Applescript
    
    if (theTask != self.texTask)
    { //  NSLog(@"not tex task, %l and %l", theTask, self.texTask);
        return;
    }
    
 //   [outputText setSelectable: YES];
 //   taskDone = YES;  // for Applescript
    
    if (self.inputPipe == [theTask standardInput]) {
        status = [theTask terminationStatus];
        
        if ((status == 0) || (status == 1))  {
            
            doPDF = NO; doHTML = NO;
            if ((self.PreviewType == 0) || (self.PreviewType == 2) || (self.PreviewType == 4))
                doPDF = YES;
            if ((self.PreviewType == 3) || (self.PreviewType == 4))
                doHTML = YES;
            
            imagePath = [[[[self fileURL] path] stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
            htmlImagePath = [[[[self fileURL] path] stringByDeletingPathExtension] stringByAppendingPathExtension:@"html"];
            if (doPDF)
            {
            alreadyFound = NO;
            // The original of an Illustrator file shown as a PDF, or a folder holding one, is neither read
            // as the result nor removed; the task still ends as usual.
            if ([[NSFileManager defaultManager] fileExistsAtPath: imagePath]
                && ! [TSDocument illustratorProtectsURL: [NSURL fileURLWithPath: imagePath]]) {
                myAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath: imagePath error:NULL];
                endDate = [myAttributes objectForKey:NSFileModificationDate];
                // A PDF with unsaved annotations is kept: the new one is shown when they are dealt with (Issue #92).
                BOOL pdfChanged = (self.startDate == nil) || ! [self.startDate isEqualToDate: endDate] || self.annotationPDFUpdatePending;
                if (pdfChanged && [self keepAnnotatedPDFAfterTypesetAtPath: imagePath])
                    alreadyFound = YES;
                else if (pdfChanged) {
                    alreadyFound = YES;
                    PDFfromKit = YES;
                    BOOL split = self.pdfKitWindow.windowIsSplit;
                    if (split)
                        [self.myPDFKitView2 prepareSecond];
                    [self.myPDFKitView reShowWithPath: imagePath];
                    // [[self.myPDFKitView document] retain];
                    if (split) {
                        [self.myPDFKitView2 setDocument: [self.myPDFKitView document]];
                        [self.myPDFKitView2 reShowForSecond];
                    }
                    // The Preview window is named after the new PDF also while it is hidden in the single window.
                    [self showPreviewTitleForPath: imagePath];
                    if (! useFullSplitWindow) {
                        [self.pdfKitWindow setRepresentedFilename: imagePath];
                        [self fillLogWindowIfVisible];
                        
                        front = [SUD boolForKey: BringPdfFrontOnTypesetKey];
                        if (front || (! [self.pdfKitWindow isVisible]))
                            [self.pdfKitWindow makeKeyAndOrderFront: self];
                        {
                            if (self.useOldSyncParser)
                                [self allocateSyncScannerOld];
                            else if (! self.useConTeXtSyncParser)
                                [self allocateSyncScanner];
                        }
                        
                        myFrontOnTypeset = [SUD integerForKey: BringFrontOnTypesetKey];
                        if (myFrontOnTypeset == 2)
                        {
                            // A root typeset for another file returns to the window and part of that file.
                            if (self.typesetReturnFromOtherFile)
                                [self returnAfterTypeset];

                            else if (WindowAfterTypeset == textWindow)
                                [self.textWindow makeKeyAndOrderFront: self];
                            
                            // else if (WindowAfterTypeset == self.pdfKitWindow)
                            //    [self.pdfKitWindow makeKeyAndOrderFront: self];
                            
                            else if (WindowAfterTypeset == outputWindow)
                                [outputWindow makeKeyAndOrderFront: self];
                            
                            else if (WindowAfterTypeset == self.logWindow)
                                [self.logWindow makeKeyAndOrderFront: self];
                            
                            /*
                             {
                             if (self.useOldSyncParser)
                             [self allocateSyncScannerOld];
                             else if (! self.useConTeXtSyncParser)
                             [self allocateSyncScanner];
                             }
                             */
                            
                        }
                        
                        /*
                        else
                        {
                            
                            
                            
                            front = [SUD boolForKey: BringPdfFrontOnTypesetKey];
                            if ((front) || (! [self.pdfKitWindow isVisible]))
                                [self.pdfKitWindow makeKeyAndOrderFront: self];
                            {
                                if (self.useOldSyncParser)
                                    [self allocateSyncScannerOld];
                                else if (! self.useConTeXtSyncParser)
                                    [self allocateSyncScanner];
                            }
                        }
                        */
                    }
                    else {
                        [self fillLogWindowIfVisible];
                        front = [SUD boolForKey: BringPdfFrontOnTypesetKey];
                        if (front) {
                            [fullSplitWindow makeKeyAndOrderFront: self];
                            // A Preview folded away stays folded and does not take the keyboard.
                            if (! [self returnAfterTypeset] && ! [self.fullSplitDivider isFolded: NO])
                                [fullSplitWindow makeFirstResponder:[self fullSplitPreviewPart]];
                        }
                        {
                            if (self.useOldSyncParser)
                                [self allocateSyncScannerOld];
                            else if (! self.useConTeXtSyncParser)
                                [self allocateSyncScanner];
                        }
                        
                    }
                   
                }
            }
            
            if (! alreadyFound)  { // see if there is a temporary file
                alternatePath = [[TempOutputKey stringByAppendingString:@"/"] stringByAppendingString:[imagePath lastPathComponent]];
                if ([[NSFileManager defaultManager] fileExistsAtPath: alternatePath]
                    && ! [TSDocument illustratorProtectsURL: [NSURL fileURLWithPath: alternatePath]]) {
                    self.texRep = (NSPDFImageRep *)[NSPDFImageRep imageRepWithContentsOfFile: alternatePath] ;
                    // It may have become such an original while it was read.
                    if (! [TSDocument illustratorProtectsURL: [NSURL fileURLWithPath: alternatePath]])
                        [[NSFileManager defaultManager] removeItemAtPath: alternatePath error:NULL];
                    if (self.texRep) {
                        [self showImageTitleForPath: imagePath];
                        [pdfView setImageRep: self.texRep];
                        [pdfView setNeedsDisplay:YES];
                        [pdfWindow makeKeyAndOrderFront: self];
                    }
                }
                
            }
            }
            
            if (doHTML)
            {
                alreadyFound = NO;
                 
               //  NSLog(htmlImagePath);
               //  NSLog(newURL);
                
                // theURL = [NSURL URLWithString: newURL];
                theURL = [NSURL fileURLWithPath: htmlImagePath isDirectory: NO];
                
                existingURL = [self.htmlView URL];
                
                 
                if ((existingURL != nil) && ([theURL isEqual: existingURL]))
                        
                        {
                        [self.htmlView reload];
                        [self.htmlWindow makeKeyAndOrderFront: self];
                        }
                    else
                    {
                        theRequest = [NSURLRequest requestWithURL: theURL];
                        [self.htmlView loadRequest: theRequest];
                        self.htmlView.allowsMagnification = YES;
                        [self.htmlWindow makeKeyAndOrderFront: self];
                    }
                }
                
 
                    
            
            if ([self.texTask isRunning])
                [self.texTask terminate];
            //        [self.texTask release];
        }
        
        //    [self.outputPipe release];
        [self.writeHandle closeFile];
        //    [self.inputPipe release];
        self.inputPipe = 0;
        self.texTask = nil;
        
    }
    self.PreviewType = 0;
    // The typeset run is over: the PDF may be edited again, and a script waiting for it goes on.
    [self endTypesetAnnotationLock];
    [self endScriptTypesetRunRefusedForAnnotations:NO];
}

- (void)checkATaskStatus:(NSNotification *)aNotification
{
    BOOL            DisplayLogs, MainLogs;
    
    // Not needed since "sudden halt" bug is fixed
    MainLogs = NO;
    
    if (MainLogs)
        NSLog(@"checkATaskStatus");
    
    // Not needed since "sudden halt" bug is fixed
    DisplayLogs = NO;
    
    if (DisplayLogs)
        NSLog(@"CheckATaskStatus");
    
    
   [self checkATaskStatusFromTerminationRoutine:[aNotification object]];
    
    
/*
    
    status = [[aNotification object] terminationStatus];
    // NSLog(@"The termination status is %d", (int) status);

	[outputText setSelectable: YES];
    // [texCommand setSelectable: NO];
    // [outputText setEditable: YES];
    
    // [outputText setEditable: YES];

	if (([aNotification object] == self.bibTask) || ([aNotification object] == self.indexTask) || ([aNotification object] == self.metaFontTask)) {
		if (self.inputPipe == [[aNotification object] standardInput]) {
	//		[self.outputPipe release];
			[self.writeHandle closeFile];
	//		[self.inputPipe release];
			self.inputPipe = 0;
			if ([aNotification object] == self.bibTask) {
				[self.bibTask terminate];
	//			[self.bibTask release];
				self.bibTask = nil;
			} else if ([aNotification object] == self.indexTask) {
				[self.indexTask terminate];
	//			[self.indexTask release];
				self.indexTask = nil;
			} else if ([aNotification object] == self.metaFontTask) {
				[self.metaFontTask terminate];
	//			[self.metaFontTask release];
				self.metaFontTask = nil;
			}
		}
	}

	taskDone = YES;  // for Applescript

	if ([aNotification object] != self.texTask)
		return;

	if (self.inputPipe == [[aNotification object] standardInput]) {
		status = [[aNotification object] terminationStatus];

		if ((status == 0) || (status == 1))  {
			imagePath = [[[[self fileURL] path] stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];

			alreadyFound = NO;
			if ([[NSFileManager defaultManager] fileExistsAtPath: imagePath]) {
				myAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath: imagePath error:NULL];
				endDate = [myAttributes objectForKey:NSFileModificationDate];
				BOOL pdfChanged = (self.startDate == nil) || ! [self.startDate isEqualToDate: endDate] || self.annotationPDFUpdatePending;
				if (pdfChanged && [self keepAnnotatedPDFAfterTypesetAtPath: imagePath])
					alreadyFound = YES;
				else if (pdfChanged) {
					alreadyFound = YES;
					PDFfromKit = YES;
					BOOL split = self.pdfKitWindow.windowIsSplit;
					if (split)
						[self.myPDFKitView2 prepareSecond];
					[self.myPDFKitView reShowWithPath: imagePath];
					// [[self.myPDFKitView document] retain];
					if (split) {
						[self.myPDFKitView2 setDocument: [self.myPDFKitView document]];
						[self.myPDFKitView2 reShowForSecond];
					}
                    if (! useFullSplitWindow) {
                        [self.pdfKitWindow setRepresentedFilename: imagePath];
                        //[pdfKitWindow setTitle: [imagePath lastPathComponent]]; // removed by Terada
                        [self.pdfKitWindow setTitle: [[[self fileTitleName] stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"]]; // removed by Terada
                        [self fillLogWindowIfVisible];
                        front = [SUD boolForKey: BringPdfFrontOnTypesetKey];
                        if ((front) || (! [self.pdfKitWindow isVisible]))
                            [self.pdfKitWindow makeKeyAndOrderFront: self];
                        {
                            if (self.useOldSyncParser)
                                [self allocateSyncScannerOld];
                            else if (! self.useConTeXtParser)
                                [self allocateSyncScanner];
                        }
                        }
                    else {
                        [self fillLogWindowIfVisible];
                        front = [SUD boolForKey: BringPdfFrontOnTypesetKey];
                        if (front) {
                            [fullSplitWindow makeKeyAndOrderFront: self];
                            // A Preview folded away stays folded and does not take the keyboard.
                            if (! [self returnAfterTypeset] && ! [self.fullSplitDivider isFolded: NO])
                                [fullSplitWindow makeFirstResponder:[self fullSplitPreviewPart]];
                        }
                        {
                            if (self.useOldSyncParser)
                                [self allocateSyncScannerOld];
                            else if (! self.useConTeXtSyncParser)
                                [self allocateSyncScanner];
                        }
                        
                    }
				}
			}

			if (! alreadyFound)  { // see if there is a temporary file
				alternatePath = [[TempOutputKey stringByAppendingString:@"/"] stringByAppendingString:[imagePath lastPathComponent]];
				if ([[NSFileManager defaultManager] fileExistsAtPath: alternatePath]) {
					self.texRep = [NSPDFImageRep imageRepWithContentsOfFile: alternatePath] ;
					[[NSFileManager defaultManager] removeItemAtPath: alternatePath error:NULL];
					if (self.texRep) {
						[pdfWindow setTitle: [imagePath lastPathComponent]];
						[pdfView setImageRep: self.texRep];
						[pdfView setNeedsDisplay:YES];
						[pdfWindow makeKeyAndOrderFront: self];
					}
				}

			}
			[self.texTask terminate];
	//		[self.texTask release];
		}

	//	[self.outputPipe release];
		[self.writeHandle closeFile];
	//	[self.inputPipe release];
		self.inputPipe = 0;
		self.texTask = nil;
	}
*/
}

- (BOOL) getWillClose
{
	return willClose;
}

- (void) setWillClose: (BOOL)value
{
	willClose = value;
}



@end
