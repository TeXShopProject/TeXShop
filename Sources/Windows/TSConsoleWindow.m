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
 * $Id: TSConsoleWindow.m 108 2006-02-10 13:50:25Z fingolfin $
 *
 * Originally part of TSDocument. Broken out by dirk on Tue Jan 09 2001.
 *
 */

#import <AppKit/AppKit.h>
#import "TSConsoleWindow.h"
#import "TSDocument.h"
#import "globals.h"
#import "TSConsoleContents.h"

NSUserInterfaceItemIdentifier const TSConsoleWindowRestorationIdentifier = @"TSConsoleWindow";
static NSString *const TSConsoleRestorationWidthKey = @"TSConsoleWindowWidth";


@implementation TSConsoleWindow : NSWindow

- (id)initWithContentRect:(NSRect)contentRect styleMask:(NSWindowStyleMask)styleMask backing:(NSBackingStoreType)backingType defer:(BOOL)flag
{
	id  result;
	self.firstResize = NO;
	result = [super initWithContentRect:contentRect styleMask:styleMask backing:backingType defer:flag];
 	CGFloat alpha = [SUD floatForKey: ConsoleWindowAlphaKey];
	if (alpha < 0.999)
		 [self setAlphaValue:alpha];
	return result;
}

// The console waits for its document, which macOS opens again with the source window or, with an external
// editor, the Preview. When the document does not come, nor does the console, after five seconds.
static void TSRestoreConsole(NSURL *url, NSInteger triesLeft, void (^completionHandler)(NSWindow *, NSError *))
{
    NSDocument *document = [[NSDocumentController sharedDocumentController] documentForURL:url];
    if ([document isKindOfClass:[TSDocument class]]) {
        completionHandler([(TSDocument *)document consoleWindowForRestoration], nil);
        return;
    }
    if (triesLeft <= 0) {
        completionHandler(nil, nil);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSRestoreConsole(url, triesLeft - 1, completionHandler);
    });
}

+ (void)restoreWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state
                  completionHandler:(void (^)(NSWindow *, NSError *))completionHandler
{
    NSURL *url = TSDecodeRestorationFileURL(state);
    if (url && [identifier isEqualToString:TSConsoleWindowRestorationIdentifier])
        TSRestoreConsole(url, 100, completionHandler);
    else
        completionHandler(nil, nil);
}

- (void)encodeRestorableStateWithCoder:(NSCoder *)coder
{
    [super encodeRestorableStateWithCoder:coder];
    TSEncodeRestorationFileURL(self.myDocument.fileURL, coder);
    [coder encodeDouble:NSWidth(self.frame) forKey:TSConsoleRestorationWidthKey];
}

- (void)restoreStateWithCoder:(NSCoder *)coder
{
    [super restoreStateWithCoder:coder];
    // macOS asks windowWillResize:toSize: as it gives back the frame, which keeps the width the console opened with.
    NSRect frame = self.frame;
    frame.size.width = [coder decodeDoubleForKey:TSConsoleRestorationWidthKey];
    if (NSWidth(frame) <= 0)
        return;
    // Not wider than the screen, which may be a smaller one now.
    if (self.screen)
        frame.size.width = MIN(NSWidth(frame), NSWidth(self.screen.visibleFrame));
    [self setFrame:frame display:NO];
}

- (void) doChooseMethod: sender
{
	[self.myDocument doChooseMethod: sender];
}

- (void) doError: sender
{
	[self.myDocument doError: sender];
}

// Goto Error and Abort Typesetting are disabled with their buttons, while the console shows the log file.
- (BOOL)validateMenuItem:(NSMenuItem *)item
{
	if (item.action == @selector(doError:))
		return [self.myDocument canGotoError];
	if (item.action == @selector(abort:))
		return [self.myDocument canAbort];
	return [super validateMenuItem: item];
}

- (void) doTypeset: sender
{
	[self.myDocument doTypeset: sender];
}

- (void) doAlternateTypeset: sender
{
    [self.myDocument doAlternateTypeset: sender];
}


- (void) displayLog: sender
{
	[self.myDocument displayLog: sender];
}

- (void) displayConsole: sender
{
	[self.myDocument displayConsole: sender];
}

- (void)becomeKeyWindow
{
	[super becomeKeyWindow];
	self.keyCount++;
	[self.myDocument consoleDidBecomeKey];
}

- (void)resignKeyWindow
{
	[super resignKeyWindow];
	[self.myDocument consoleDidResignKey];
}

- (void)orderOut:(id)sender
{
	self.hideCount++;
	[super orderOut:sender];
}

- (void)close
{
	self.hideCount++;
	[super close];
}

- (void)associatedWindow: (id)sender
{
    
    TSDocument *myDocument = (TSDocument*)self.myDocument;
    [myDocument doError: sender];
    if ([myDocument externalEditor])
        return;
    if ([myDocument useFullSplitWindow])
    {
        if ([self.myDocument experimentActive])
           [self.myDocument switchExperimentWindows];
        else {
            [[myDocument fullSplitWindow] makeKeyAndOrderFront:self];
            [myDocument doAssociatedWindow];
        }
    }
    else if ([myDocument documentType] == isTeX) {
        
        if ([self.myDocument experimentActive])
           [self.myDocument switchExperimentWindows];
        else if ([myDocument getCallingWindow] == nil)
            [[myDocument textWindow] makeKeyAndOrderFront: self];
        else
            [[myDocument getCallingWindow] makeKeyAndOrderFront: self];
        
    }
}

- (void) abort: sender
{
	[self.myDocument abort: sender];
}

- (void) trashAUXFiles: sender
{
	[self.myDocument trashAUXFiles: sender];
}


- (NSRect)windowWillUseStandardFrame:(NSWindow *)window defaultFrame:(NSRect)defaultFrame
{
	NSRect	oldFrame;
	NSRect	newFrame;
	CGFloat	newWidth;
	
	oldFrame = [window frame];
	newFrame = defaultFrame;
	
	newWidth = oldFrame.size.width;
	newFrame.size.width = newWidth; 
	newFrame.origin = oldFrame.origin;
	
	return newFrame;
}



- (NSSize)windowWillResize:(NSWindow *)window toSize:(NSSize)proposedFrameSize
{

	NSRect	oldFrame;
	NSSize	newFrameSize;
	
	if ([SUD boolForKey:ConsoleWidthResizeKey])
		return proposedFrameSize;
	
	if (self.firstResize) {
		newFrameSize = proposedFrameSize;
		oldFrame = [window frame];
		newFrameSize.width = oldFrame.size.width;
		return newFrameSize;
		}
	else {
		self.firstResize = YES;
		return proposedFrameSize;
		}
}

- (IBAction) convertTiff:(id)sender
{
    [(TSDocument *)self.myDocument convertTiff:sender];
}


// for scripting
- (TSDocument *)document
{
	return self.myDocument;
}
// end addition


@end
