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
 * $Id: TSPreviewWindow.h 260 2007-08-08 22:51:09Z richard_koch $
 *
 * Originally part of TSDocument. Broken out by dirk on Tue Jan 09 2001.
 *
 */

#import "UseMitsu.h"

#import <AppKit/NSWindow.h>
#import <Quartz/Quartz.h>


@class TSDocument;
@class TSPreviewSplitDivider;

// Whoever decides which part of a window has the line along it (#14, #89).
@protocol TSActivePartLineOwner <NSObject>
- (void)showActivePart;
@end

// The line along the part `active` among `parts`, shown while `split` and the part's window is key.
void TSShowActivePartLines(NSArray<NSView *> *parts, NSView *active, BOOL split, id<TSActivePartLineOwner> owner);

// The identifier of the Preview window of a PDF opened by itself, which macOS restores on the next
// launch (#71); a source restores its Preview with its own window.
extern NSUserInterfaceItemIdentifier const TSPreviewWindowRestorationIdentifier;
// The Preview window of a source, and the single window of a source and its Preview: macOS keeps their
// place among the windows, and whether they were minimized.
extern NSUserInterfaceItemIdentifier const TSPreviewWindowOfSourceRestorationIdentifier;
extern NSUserInterfaceItemIdentifier const TSFullSplitWindowRestorationIdentifier;

@interface TSPreviewWindow : NSWindow <NSWindowRestoration, TSActivePartLineOwner>
{
//	TSDocument	*myDocument;
//	BOOL		windowIsSplit;
//	BOOL		firstClose;
//	PDFView		*activeView;
//	PDFView		*myPDFKitView;
//	PDFView		*myPDFKitView2;
//	NSSplitView	*pdfKitSplitView;
//	BOOL		willClose;
}

@property               BOOL            firstTime;  // only remove constraints once from split views
@property               BOOL            willClose;
@property (nonatomic)   BOOL            windowIsSplit;
@property               BOOL            firstClose;
@property (nonatomic, retain) PDFView   *activeView;
@property (retain)      PDFView         *myPDFKitView;
@property (retain)      PDFView        *myPDFKitView2;
@property (weak)      NSSplitView    *pdfKitSplitView;
@property (strong)    TSPreviewSplitDivider *previewSplitDivider; // keeps the top of each part when the divider is dragged
@property (strong)    NSArray<NSLayoutConstraint *> *splitViewPlacement; // the split view below the toolbar, while its parts are side by side
@property               NSEdgeInsets    splitViewOutsets;   // how far its frame reached beyond the content view before the parts went side by side
@property               BOOL            splitViewOutsetsTaken;   // kept through a move into the combined window and back
@property (weak)      TSDocument      *myDocument;
@property               double          mytimestamp;
@property               BOOL            horizontal;
@property               double          scrolladjust;
// @property               NSRect          oldVisibleRect;
// @property               NSInteger       oldIndex;
// @property               BOOL            oldUsed;

// The property previewClosed is initialized to NO when the main document is first opened.
// This property is set to YES if the user closes the Preview Window.
// Reopening the window or moving the PDF into the combined window clears this
// property, preserving the user's new position.
// If typesetting finishes while it is still closed, reload starts at the beginning
// and clears the property before showing the window.
//
// noPdfFile will be YES only when the initial source document has no related preview file

@property BOOL                                      previewClosed;
// Whether the window was last ordered in rather than out, while TeXShop was not quitting. Hiding
// TeXShop leaves it as it is (#71).
@property (readonly) BOOL                           orderedIn;
@property BOOL                                      noPdfFile;




- (NSRect)windowWillUseStandardFrame:(NSWindow *)window defaultFrame:(NSRect)defaultFrame;

- (void) close;
- (void) doTextMagnify: sender;   // for toolbar in text mode
- (void) doTextPage: sender;      // for toolbar in text mode
- (void) previousPage: sender;
- (void) nextPage: sender;
- (void) zoomIn: sender;
- (void) zoomToContent: (id)sender;
- (void) zoomToContentWidth: (id)sender;
- (void) zoomOut: sender;

- (void) displayLog: sender;
- (void) displayConsole: sender;
- (void) trashAUXFiles: sender;
- (void) abort: sender;

- (void) firstPage: sender;
- (void) lastPage: sender;
- (void) up: sender;
- (void) down: sender;
- (void) top: sender;
- (void) bottom: sender;
- (void) left: sender; // mitsu 1.29 (O)
- (void) right: sender; // mitsu 1.29 (O)

- (void) doTypeset: sender;
- (void) doAlternateTypeset: sender;
- (void) doError: sender;
- (void) toggleSyntaxColor: sender;
- (void) doChooseMethod: sender;
- (void) rotateClockwise: sender;
- (void) rotateCounterclockwise: sender;
- (void) rotatePageClockwise: sender;
- (void) rotatePageCounterclockwise: sender;
- (void) savePreviewPosition: sender;
 - (void) showHTMLWindow: sender;
 - (void) saveHTMLPosition: sender;
- (void) savePortablePreviewPosition: sender;
- (void) orderOut: sender;
- (void) sendEvent:(NSEvent *)theEvent;
- (void) associatedWindow: sender;
- (BOOL)validateMenuItem:(NSMenuItem *)anItem;
- (void)doMove: (id)sender;
- (void)resignMainWindow;



- (TSDocument *)document;
#ifdef MITSU_PDF
- (void)changePageStyle: (id)sender; // mitsu 1.29 (O)
- (void)changePDFViewSize: (id)sender; // mitsu 1.29 (O)
- (void)saveSelectionToFile: (id)sender; // mitsu 1.29 (O)
#endif
- (void) splitPdfKitWindow: (id)sender; 
// In a full-size window, parts side by side start below the toolbar. On macOS 26 and later
// the Preview window is full-size too, so this placement is used there. Called after the
// window was split or unsplit, and when the split view comes back to it.
- (void) placeSplitViewForToolbar;
// Hands the split view back to its frame, before it moves to another window.
- (void) releaseSplitViewPlacement;
- (void)toggleLinkPopups: (id)sender;
- (void)toggleApplicationMenu: (id)sender;
- (void)switchSplitViews: (id)sender;
- (void) splitWindow: (id)sender; // so menu item can split both source and preview window
- (void)showLinkDestination: (PDFDestination *)destination besideView: (PDFView *)view;
// - (BOOL) validateMenuItem:(NSMenuItem *)anItem;
- (void) changeMouseMode: sender;
- (void) doStepper: sender;
- (void) changeScale: sender;
- (IBAction) goToKitPage: sender;
// - (void) doFind: sender;
- (IBAction) takeDestinationFromOutline: (id) sender;
- (IBAction) convertTiff:(id)sender;

- (BOOL)windowIsSplit;
- (void)showActivePart; // the line along the active part of a split window (#14), decided by the document (#89)
- (void)showActivePartOfPreview; // the same, among the parts of the Preview only

// The state of the Preview kept for the next launch of TeXShop (#71): split or not and how, the
// part in use, the Two-Page Arrangement chosen, and the display of each part.
- (void)encodePreviewStateWithCoder:(NSCoder *)coder;
// NO if the coder holds no such state, as one saved by an earlier version.
- (BOOL)restorePreviewStateWithCoder:(NSCoder *)coder;
// The width of the drawer and which of its panes is shown (#122); before the drawer is opened.
- (void)restoreDrawerContentsWithCoder:(NSCoder *)coder;


@end
