/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2014 Richard Koch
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
 * $Id: TSDocument-Jobs.m 254 2014-06-28 21:09:25Z fingolfin $
 *
 */



#import "TSDocument.h"

#import "MyPDFView.h"
#import "MyPDFKitView.h"

#import "globals.h"

#import "TSWindowManager.h"
#import "TSEncodingSupport.h"
#import "TSConsoleWindow.h"
#import "TSConsoleWaitDetector.h"
#import "TSConsoleOutput.h"
#import "TSConsoleContents.h"
#import "TSSpreadCombineJob.h"


@implementation TSDocument (Console)

/*

 - (NSRect)windowWillUseStandardFrame:(NSWindow *)window defaultFrame:(NSRect)defaultFrame
 {
	return defaultFrame;
 }
 
 - (NSSize)windowWillResize:(NSWindow *)window toSize:(NSSize)proposedFrameSize;

*/

+ (NSArray<TSDocument *> *)consoleDocuments
{
    NSMutableArray<TSDocument *> *documents = [NSMutableArray array];
    for (id document in [[NSDocumentController sharedDocumentController] documents])
        if ([document isKindOfClass:[TSDocument class]])
            [documents addObject:document];
    return documents;
}

+ (void)installConsoleReturnTracker
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [TSConsoleReturnTracker sharedTracker].isReturnWindow = ^BOOL(NSWindow *window) {
            for (TSDocument *document in [TSDocument consoleDocuments])
                if ([document isConsoleReturnWindow:window])
                    return YES;
            return NO;
        };
    });
}

// The source, Preview, combined window and log, and the Experiment panels.
- (BOOL)isConsoleReturnWindow:(NSWindow *)window
{
    return window != nil && (window == textWindow || window == self.pdfKitWindow || window == fullSplitWindow ||
                             window == self.logWindow || window == scrapWindow || window == scrapPDFWindow);
}

- (BOOL)isConsoleReturnCandidate:(NSWindow *)window
{
    if (window == nil)
        return NO;
    if ([self isConsoleReturnWindow:window])
        return YES;
    for (TSDocument *document in [TSDocument consoleDocuments])
        if (document != self && [document isConsoleReturnWindow:window])
            return [document namesRootDocument:self];
    return NO;
}

+ (NSArray<NSWindow *> *)consoleLowerCandidates
{
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    for (TSDocument *document in [self consoleDocuments]) {
        NSWindow *textWindow = document->textWindow, *previewWindow = document.pdfKitWindow;
        NSWindow *fullSplitWindow = document->fullSplitWindow, *logWindow = document.logWindow;
        if (textWindow) [windows addObject:textWindow];
        if (previewWindow) [windows addObject:previewWindow];
        if (fullSplitWindow) [windows addObject:fullSplitWindow];
        if (logWindow) [windows addObject:logWindow];
    }
    return windows;
}

+ (NSArray<NSWindow *> *)experimentConsoleLowerCandidates
{
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    for (TSDocument *document in [self consoleDocuments]) {
        NSWindow *scrapWindow = document->scrapWindow, *scrapPDFWindow = document->scrapPDFWindow;
        if (scrapWindow) [windows addObject:scrapWindow];
        if (scrapPDFWindow) [windows addObject:scrapPDFWindow];
    }
    return windows;
}

// Makes the console key; Show Console in it then returns to origin.
- (void)makeConsoleKeyReturningTo:(NSWindow *)origin
{
    self.consolePendingReturnWindow = (origin == outputWindow) ? nil : origin;
    [outputWindow makeKeyAndOrderFront: self];
    self.consolePendingReturnWindow = nil;
}

// Show Console returns to the window the console was made key from, or else, as when the console
// is clicked or comes forward for a wait, to the window that was key last among those it returns to.
// Either way only to a window of this document or of a file that names it as root.
- (void)consoleDidBecomeKey
{
    self.consoleReturnWindow = TSConsoleReturnWindow(self.consolePendingReturnWindow, ^BOOL(NSWindow *window) {
        return [self isConsoleReturnCandidate:window];
    });
    self.consolePendingReturnWindow = nil;
}

- (void)beginConsoleRun
{
    [self endConsoleRun];
    self.consoleRunBehavior = TSConsoleBehaviorFromValue([SUD integerForKey: ConsoleBehaviorKey]);
    __weak TSDocument *weakSelf = self;
    self.consoleWaitDetector = [[TSConsoleWaitDetector alloc] initWithHandler:^(TSConsoleWaitDetector *detector, TSConsoleWait wait) {
        [weakSelf consoleRun:detector waits:wait];
    }];
}

- (void)consoleRunStartedTask:(NSTask *)task
{
    if (self.consoleWaitTask != nil)
        return;
    self.consoleWaitTask = task;
    [self.consoleWaitDetector startWithProcess:task.processIdentifier];
}

- (void)consoleRunTaskEnded:(NSTask *)task
{
    if (task != nil && task == self.consoleWaitTask)
        [self.consoleWaitDetector stop];
}

- (void)endConsoleRun
{
    self.consoleRunGeneration++;
    [self.consoleWaitDetector stop];
    self.consoleWaitDetector = nil;
    self.consoleWaitTask = nil;
}

- (void)consoleRun:(TSConsoleWaitDetector *)detector waits:(TSConsoleWait)wait
{
    if (detector != self.consoleWaitDetector || [outputWindow isKeyWindow])
        return;
    TSConsoleShowing showing = TSConsoleShowingForWait(NO, (TSConsoleBehavior)self.consoleRunBehavior, wait);
    if (showing == TSConsoleShowAsKey)
        [self makeConsoleKeyReturningTo: [NSApp keyWindow]];
    else if (showing == TSConsoleShowInFront)
        [outputWindow orderFront: self];
}

// Show Without Changing Focus: the console comes to the front without the keyboard, and is put back
// behind the frontmost document window a moment later, unless it is needed by then.
- (void)showConsoleKeepingFocus
{
    if ([NSApp keyWindow] == outputWindow)
        return;
    [outputWindow orderFront: self];
    TSConsoleWindow *console = [outputWindow isKindOfClass:[TSConsoleWindow class]] ? (TSConsoleWindow *)outputWindow : nil;
    NSUInteger generation = self.consoleRunGeneration, keyCount = console.keyCount, hideCount = console.hideCount;
    __weak TSDocument *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TSConsoleLowerDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSDocument *document = weakSelf;
        if (document == nil || console == nil || document->outputWindow != console || document.consoleRunGeneration != generation ||
            console.keyCount != keyCount || console.hideCount != hideCount || ! [console isVisible] || [console isKeyWindow] ||
            document.consoleWaitDetector.state != TSConsoleNotWaiting)
            return;
        TSConsoleLower(console, [TSDocument consoleLowerCandidates]);
    });
}

#pragma mark - The console on the next launch (#71)

- (void)keepConsoleForNextLaunch
{
    // A combined PDF is a temporary file: it does not come back, nor does its console.
    outputWindow.restorable = ! TSSpreadCombineURLIsTemporary(self.fileURL);
    outputWindow.restorationClass = [TSConsoleWindow class];
    outputWindow.identifier = TSConsoleWindowRestorationIdentifier;
    [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(consoleContentsChanged:)
                                                 name: NSTextStorageDidProcessEditingNotification object: outputText.textStorage];
}

// Whatever changes the output comes by here: a run that begins, TeX, Abort, what is typed in the console.
- (void)consoleContentsChanged:(NSNotification *)notification
{
    if (! (((NSTextStorage *)notification.object).editedMask & NSTextStorageEditedCharacters))
        return;
    self.keptConsoleContents = nil;
    // A document that shows only its Preview, as with an external editor, is kept with the Preview.
    if (skipTextWindow)
        [self.pdfKitWindow invalidateRestorableState];
    else
        [self invalidateRestorableState];
}

- (void)encodeConsoleWithCoder:(NSCoder *)coder
{
    if (outputText == nil)
        return;
    if (self.keptConsoleContents == nil) {
        NSMutableArray<TSConsoleError *> *errors = [NSMutableArray array];
        for (NSInteger i = 0; i < errorNumber && i < NUMBEROFERRORS; i++)
            [errors addObject: [[TSConsoleError alloc] initWithLine: errorLine[i] path: errorLinePath[i] text: errorText[i]]];
        self.keptConsoleContents = [[TSConsoleContents alloc] initWithOutput: outputText.string errors: errors];
    }
    [self.keptConsoleContents encodeWithStateCoder: coder];
}

- (void)restoreConsoleWithCoder:(NSCoder *)coder
{
    // The title is set as a run begins: the output of a run that has begun already stays. A document
    // without a file, such as a copy, has not been typeset.
    if (outputText == nil || self.consoleTitlePath != nil || self.fileURL == nil)
        return;
    TSConsoleContents *contents = [TSConsoleContents contentsWithStateCoder: coder];
    if (contents == nil)
        return;
    [self showConsoleTitleForPath: [[self.fileURL.path stringByDeletingPathExtension] stringByAppendingPathExtension: @"pdf"]];
    errorNumber = 0;
    whichError = 0;
    for (TSConsoleError *error in contents.errors) {
        if (errorNumber >= NUMBEROFERRORS)
            break;
        errorLine[errorNumber] = error.line;
        errorLinePath[errorNumber] = error.path;
        errorText[errorNumber] = error.text;
        errorNumber++;
    }
    TSAppendConsoleOutput(outputText, contents.output, nil);
}

@end
