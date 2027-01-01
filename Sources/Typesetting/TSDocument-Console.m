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
#import "TSWindowTitles.h"
#import "TSConsoleButtonRow.h"


static NSString *const TSShownConsolePathKey = @"TSShownConsolePath";
// In place of the path of the file itself, which may be renamed before the next launch.
static NSString *const TSShownConsoleIsOwn = @".";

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
            return [document namesRootDocumentLeadingToConsole:self];
    return NO;
}

// Whether root is the root of this file, or of its root and so on, among the open files.
- (BOOL)namesRootDocumentLeadingToConsole:(TSDocument *)root
{
    NSMutableArray<TSDocument *> *others = [[TSDocument consoleDocuments] mutableCopy];
    TSDocument *file = self;
    while (file != nil) {
        if ([file namesRootDocument:root])
            return YES;
        [others removeObject:file];
        TSDocument *next = nil;
        for (TSDocument *document in others)
            if ([file namesRootDocument:document]) {
                next = document;
                break;
            }
        file = next;
    }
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
    self.consoleShownByTypesetting = NO;
    self.consoleReturnWindow = TSConsoleReturnWindow(self.consolePendingReturnWindow, ^BOOL(NSWindow *window) {
        return [self isConsoleReturnCandidate:window];
    });
    self.consolePendingReturnWindow = nil;
}

- (void)beginConsoleRun
{
    [self endConsoleRun];
    self.consoleRunBehavior = TSConsoleBehaviorFromValue([SUD integerForKey: ConsoleBehaviorKey]);
    if (self.consoleRunBehavior != TSConsoleShowKeepingFocus)
        self.consoleShownByTypesetting = NO;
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
    else if (showing == TSConsoleShowInFront) {
        // In full screen, it is hidden again when the output goes on.
        if (self.consoleRunBehavior == TSConsoleShowKeepingFocus && ! [outputWindow isVisible] &&
            TSConsoleCoversFullScreen(outputWindow, [TSDocument consoleLowerCandidates]))
            [self showConsoleKeepingFocus];
        else
            [outputWindow orderFront: self];
    }
}

// Show Without Changing Focus: the console comes to the front without the keyboard, and is put back
// behind the frontmost document window a moment later, unless it is needed by then. Over a window in
// full screen it is hidden instead, unless it was open before or has been used.
- (void)showConsoleKeepingFocus
{
    if ([NSApp keyWindow] == outputWindow)
        return;
    if (! [outputWindow isVisible])
        self.consoleShownByTypesetting = YES;
    BOOL covered = TSConsoleCoversFullScreen(outputWindow, [TSDocument consoleLowerCandidates]);
    [outputWindow orderFront: self];
    if ([outputWindow isKindOfClass:[TSConsoleWindow class]]) {
        TSConsoleWindow *console = (TSConsoleWindow *)outputWindow;
        [self putConsoleBackInRun:self.consoleRunGeneration keyCount:console.keyCount hideCount:console.hideCount covered:covered];
    }
}

- (void)putConsoleBackInRun:(NSUInteger)generation keyCount:(NSUInteger)keyCount hideCount:(NSUInteger)hideCount covered:(BOOL)covered
{
    __weak TSDocument *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TSConsoleLowerDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSDocument *document = weakSelf;
        if (document == nil)
            return;
        TSConsoleWindow *console = (TSConsoleWindow *)document->outputWindow;
        TSConsoleWaitDetector *detector = document.consoleWaitDetector;
        if (document.consoleRunGeneration != generation ||
            console.keyCount != keyCount || console.hideCount != hideCount || ! [console isVisible] || [console isKeyWindow])
            return;
        BOOL waits = detector.state != TSConsoleNotWaiting;
        NSArray<NSWindow *> *candidates = [TSDocument consoleLowerCandidates];
        // Full screen may have begun or ended meanwhile. On another space, what was found at first counts.
        BOOL covers = [console isOnActiveSpace] ? TSConsoleCoversFullScreen(console, candidates) : covered;
        if (! covers) {
            if (! waits)
                TSConsoleLower(console, candidates);
        } else if (waits || (detector != nil && ! detector.stopped && TSConsoleLineMayAsk(detector.lastLine)))
            // The program waits for an answer, or seems to, until its output goes on.
            [document putConsoleBackInRun:generation keyCount:keyCount hideCount:hideCount covered:covers];
        else if (document.consoleShownByTypesetting)
            [console orderOut: nil];
    });
}

// The reason is in the console, which would otherwise stay hidden, or be hidden again, in full screen.
- (void)consoleRunFailedToLaunch
{
    if (! TSConsoleCoversFullScreen(outputWindow, [TSDocument consoleLowerCandidates]))
        return;
    self.consoleRunGeneration++;
    if (self.consoleRunBehavior == TSConsoleShowOnError)
        [outputWindow orderFront: self];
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
    [self consoleStateChanged];
}

- (void)consoleStateChanged
{
    // A document that shows only its Preview, as with an external editor, is kept with the Preview.
    if (skipTextWindow)
        [self.pdfKitWindow invalidateRestorableState];
    else
        [self invalidateRestorableState];
}

- (void)encodeConsoleWithCoder:(NSCoder *)coder
{
    // The document whose console was shown for this file is known on the next launch too.
    NSString *shownPath = self.restoredConsolePath;
    if (shownPath == nil && self.shownConsoleDocument != nil)
        shownPath = self.shownConsoleDocument == self ? TSShownConsoleIsOwn : self.shownConsoleDocument.fileURL.path.stringByStandardizingPath;
    if (shownPath != nil)
        [coder encodeObject: shownPath forKey: TSShownConsolePathKey];
    // A log file is read again on the next launch.
    if (outputText == nil || ! self.consoleHasRun)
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
    if (self.shownConsoleDocument == nil || self.shownConsoleDocument == self)
        self.restoredConsolePath = [coder decodeObjectOfClass: [NSString class] forKey: TSShownConsolePathKey] ?: self.restoredConsolePath;
    // The output of a run that has begun already stays; a log file does not. A document without a file, such
    // as a copy, has not been typeset.
    if (outputText == nil || self.consoleHasRun || self.fileURL == nil)
        return;
    TSConsoleContents *contents = [TSConsoleContents contentsWithStateCoder: coder];
    if (contents == nil)
        return;
    self.consoleHasRun = YES;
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
    [self replaceConsoleOutputWith: contents.output];
}

#pragma mark - The log file in the console (#129)

- (void)replaceConsoleOutputWith:(NSString *)output
{
    // Without a selection, the end of the new output is shown.
    [outputText setSelectedRange: NSMakeRange(0, 0)];
    [outputText replaceCharactersInRange: NSMakeRange(0, outputText.string.length) withString: @""];
    TSAppendConsoleOutput(outputText, output, nil);
}

- (void)showLogInConsole
{
    if (outputText == nil || self.consoleHasRun)
        return;
    NSString *base = self.fileURL.path.stringByDeletingPathExtension;
    NSString *logPath = [base stringByAppendingPathExtension: @"log"];
    NSData *data = logPath != nil ? TSEndOfLogFile(logPath) : nil;
    // The bytes are read as text before the text is cut, as TeX can break a line inside a character.
    NSString *log = data != nil ? TSEndOfConsoleOutput([TSEncodingSupport displayStringForData: data encoding: _encoding]) : @"";
    errorNumber = 0;
    whichError = 0;
    // The same log stays where it is scrolled to.
    if (! [outputText.string isEqualToString: log])
        [self replaceConsoleOutputWith: log];
    if (base != nil)
        [self showConsoleTitleForPath: data != nil ? logPath : [base stringByAppendingPathExtension: @"pdf"]];
}

- (BOOL)canGotoError
{
    return ! TSConsolePathIsLog([self errorDocument].consoleTitlePath);
}

// The console's Abort is disabled while the console shows the log file, as no typesetting is shown. The one
// button that also trashes the auxiliary files stays enabled.
- (void)updateConsoleAbortEnabled
{
    TSSetConsoleButtonEnabled(outputWindow, @selector(abort:), ! TSConsolePathIsLog(self.consoleTitlePath));
    TSSetConsoleButtonEnabled(outputWindow, @selector(abortAndTrashAUXFiles:), YES);
}

// Abort Typesetting of the menu is disabled then too, except in the Experiment panels and while a Typeset asked
// for here waits for the save or for the answer about -shell-escape.
- (BOOL)canAbort
{
    if (! TSConsolePathIsLog(self.consoleTitlePath) || [self experimentHasKeyWindow])
        return YES;
    return typesetRequest != abortedTypesetRequest &&
        (typesetRequest != savedTypesetRequest || typesetRequest == askingTypesetRequest);
}

- (void)recordShownConsoleDocument:(TSDocument *)document
{
    self.shownConsoleDocument = document;
    self.restoredConsolePath = nil;
    [self consoleStateChanged];
}

// After a relaunch, the document of the last launch, once it is open, until another console is shown for this file.
- (void)takeRestoredConsoleDocument
{
    if (self.restoredConsolePath == nil)
        return;
    if ([self.restoredConsolePath isEqualToString:TSShownConsoleIsOwn]) {
        self.shownConsoleDocument = self;
        self.restoredConsolePath = nil;
        return;
    }
    for (TSDocument *document in [TSDocument consoleDocuments])
        if ([document.fileURL.path.stringByStandardizingPath isEqualToString:self.restoredConsolePath]) {
            self.shownConsoleDocument = document;
            self.restoredConsolePath = nil;
            return;
        }
}

- (TSDocument *)errorDocument
{
    // In the console itself, its button and the menu item are about the same console.
    if ([outputWindow isKeyWindow])
        return self;
    [self takeRestoredConsoleDocument];
    // It has not been opened: its errors are not known, and those of another file are not taken for them.
    if (self.restoredConsolePath != nil)
        return nil;
    return self.shownConsoleDocument ?: (self.rootDocument ?: self);
}

@end
