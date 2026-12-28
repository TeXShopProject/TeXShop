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
 * $Id: MyPDFKitView.h 260 2007-08-08 22:51:09Z richard_koch $
 *
 * Parts of this code are taken from Apple's example PDFKitViewer.
 *
 */

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Quartz/Quartz.h>
#import <AppKit/NSEvent.h>
#import "OverView.h"
#import "TSDocument.h"
#import "HideView.h"
#import "synctex_parser.h"
#import "TSPreviewPanePlace.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationHistory.h"

@class TSPreviewDrawerPanes;
@class TSOutlineExpansion;
@class TSLinkPreviewView;

@interface MyPDFKitView : PDFView <NSTableViewDelegate, NSWindowDelegate>
{
// added by Terada (from this line)
    BOOL _pdfViewReady;
    BOOL _observingPreviewAppearance, _updatingPreviewAppearance;
    // Fit to Content Width sets the magnification; pages are being measured for it.
    BOOL _fittingContentWidth, _measuringContent;
// added by Terada (until this line)
                    IBOutlet	NSTextField								*currentPage0;
    // "currentPage" is a very dangerous choice, because the PDFView class has a method called 'currentPage"
    // used by our code. But the instance variable holds the 'current page textbox' Luckily, the class has no
    // [self currentPage] method returning this variable. Therefore, all uses like [currentPage setValue:19]
    // refer to the textbox, but [self currentPage] gives the PDFPage in the document which is current. Gulp.
    
                    IBOutlet	NSTextField						*scurrentPage;
                    IBOutlet    NSTextField						*totalPage;
                    IBOutlet    NSTextField                     *stotalPage;
                    IBOutlet	NSTextField						*myScale;
                    IBOutlet	NSTextField						*smyScale;
                    IBOutlet	id								myStepper;
                    IBOutlet	id								smyStepper;
                    IBOutlet	NSTextField						*currentPage1;
                    IBOutlet	NSTextField						*totalPage1;
                    IBOutlet	NSTextField						*myScale1;
                    IBOutlet	id 				            	myStepper1;
                       
// @property (weak) IBOutlet	TSDocument						*myDocument;
                    IBOutlet	NSDrawer						*_drawer;
//           PDFOutline						*_outline;
                    IBOutlet	NSTextField						*_noOutlineText;
                    IBOutlet	NSOutlineView					*_outlineView;

//	NSMutableArray					*_searchResults;
                    IBOutlet    NSTableView                     *_searchTable;
                    IBOutlet    NSProgressIndicator             *_searchProgress;
                    IBOutlet    NSMatrix                        *mouseModeMatrix;
                    IBOutlet    NSMenu                          *mouseModeMenu;
                    IBOutlet    NSSearchField                   *_searchField;
   

//	NSWindow						*myPDFWindow;
	NSInteger								pageStyle;
    // NSInteger                               oldPageStyle;
    // NSInteger                               fullscreenPageStyle;
	NSInteger								firstPageStyle;
	NSInteger								resizeOption;
    // NSInteger                               oldResizeOption;
    // NSInteger                               fullscreenResizeOption;

	NSInteger								totalPages;

	NSInteger								mouseMode;
	NSInteger								currentMouseMode;

	// The quarter turns the user gave all pages, and those given to single pages on top (#81).
	NSInteger								totalRotation;
	NSMutableDictionary<NSNumber *, NSNumber *>	*pageRotations;
	// Undo and Redo of the turns while the Preview has the focus, kept with the first part (#81).
	NSUndoManager							*rotationUndoManager;
	NSInteger								scaleMag;  // view's magnification

	NSRect							selectedRect;
	NSRect							oldVisibleRect;
//	NSTimer							*selRectTimer;

	// copy/paste stuff
//	id								imageTypeView;
//	id								imageTypePopup;

	NSInteger						pageIndexForMark;
	NSRect							pageBoundsForMark;
	BOOL							drawMark;
	BOOL							showSync;
//	NSMutableArray					*sourceFiles;


	BOOL							downOverLink;
	NSRect							rect;  // to simulate cacheImageInRect
	
	NSPoint							offsetPoint;
	
	BOOL							secondNeedsInitialization;
	NSInteger								secondTheIndex;
	NSRect							secondFullRect, secondVisibleRect;
	BOOL							protectFind;
    
    BOOL							oldSync;
    NSRect							syncRect[200];
	int								numberSyncRect;
    
    NSTask                          *textMateTask;
    NSTask                          *otherEditorTask;
    struct synctex_scanner_t        *external_scanner;
//    OverView                        *overView;
    
// Variables used when splitting window
    
    TSPreviewPanePlace   splitPlace;
    
// Variables for Annotations
    
    PDFAnnotation    *_activeAnnotation;
    NSPoint            _mouseDownLoc;
    NSPoint            _clickDelta;
    NSRect            _wasBounds;
    NSPoint        _wasPoint;
    BOOL            _mouseDownInAnnotation;
    BOOL            _dragging;
    // The annotation as it was when the mouse went down on it, for Undo of the drag.
    TSAnnotationLook *_dragLook;
    NSUInteger      _dragContent;
    PDFAnnotation   *_dragAnnotation;
    NSUInteger      _dragEditContent;
    // The note the mouse went down on: it opens when the mouse goes up on it, as a link does.
    PDFAnnotation   *_pressedNote;
    // It went down on PDFKit's icon of a comment.
    BOOL            _pressedOnIcon;
    // It was open for reading then: the click only closes it.
    BOOL            _pressedNoteWasOpen;
    BOOL            _resizing;
    BOOL           _resizeLineUsingEnd;
    BOOL            _resizeLineUsingStart;
    BOOL            _editMode;
    NSRect         selectedBounds;
    PDFPage        *selectedPage;
    BOOL           withBorder;
    BOOL           annotationsFound;

    
	
}

// @property BOOL      useAnnotationMenu;
@property (retain) PDFOutline						*outline;
@property (retain) TSOutlineExpansion				*outlineExpansion;
@property (retain) NSMutableArray					*searchResults;
@property (weak) TSPreviewWindow                    *myPDFWindow;
@property (retain) NSTimer							*selRectTimer;
@property (retain) id								imageTypeView;
@property (retain) id								imageTypePopup;
@property (retain) NSMutableArray					*sourceFiles;
@property (retain) OverView                        *overView;
@property           BOOL                            waiting;
@property (weak)    IBOutlet	TSDocument          *myDocument;
@property (retain) NSString                         *oneOffSearchString;
@property           BOOL                            toolbarFind;
@property           NSInteger                       handlingLink; // 0 = NO, 1 = Possible, 2 = ShowingLink
@property           NSInteger                       timerNumber; // 0 <= timerNumber <= 100
@property           NSRect                          olderVisibleRect;
@property (retain)  HideView                        *myHideView1;
@property (retain)  HideView                        *myHideView2;
@property BOOL                                      PDFFlashFix;
@property double                                    PDFFlashDelay;

@property BOOL                                      locationSaved;
@property BOOL                                      verticalSplitSaved;
@property BOOL                                      horizontalSplitSaved;
@property double                                    horizontalHeight1;
@property double                                    horizontalHeight2;
@property double                                    verticalWidth1;
@property double                                    verticalWidth2;

// Whether Switch Views keeps another view of a window that is not split (#60).
@property BOOL                                      oldUsed;
@property BOOL                                      skipLinks;




// - (void) scheduleAddintToolips;
- (id) init;
- (void) awakeFromNib;
- (void) setup;
- (void) initializeDisplay;
- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent;
- (void) showWithPath: (NSString *)imagePath;
- (void) showDocument: (PDFDocument *)pdfDoc path: (NSString *)imagePath signature: (NSString *)loadedSignature changeTime: (NSString *)loadedChangeTime;
- (void) reShowWithPath: (NSString *)imagePath;
- (void)reShowWithDocument:(PDFDocument *)document;
- (void) showForSecond;
- (void) prepareSecond;
- (void) reShowForSecond;
- (void) setupPageStyle;
- (void) setupMagnificationStyle;
- (BOOL) doReleaseDocument;

- (NSInteger)pageStyle;
- (NSInteger)firstPageStyle;
- (NSInteger)resizeOption;
- (void)setPageStyle: (NSInteger)thePageStyle;
- (void)setFirstPageStyle: (NSInteger)theFirstPageStyle;
- (void)setResizeOption: (NSInteger)theResizeOption;

// Preview › Rotate All Page Views Clockwise / Counterclockwise, and Rotate Page View Clockwise /
// Counterclockwise for the current page, with the page beside it in two-page display (#81).
- (void) rotateClockwise:sender;
- (void) rotateCounterclockwise:sender;
- (void) rotatePageClockwise:sender;
- (void) rotatePageCounterclockwise:sender;

- (void) goBack:sender;
- (void) goForward: sender;

- (void) goToKitPageNumber: (NSInteger)thePage;
- (void) goToKitPage: (id)sender;
- (void) previousPage: (id)sender;
- (void) nextPage: (id)sender;
- (void) firstPage: (id)sender;
- (void) lastPage: (id)sender;
- (IBAction) changeScale: sender;
- (IBAction) doStepper: sender;
- (IBAction) doFind: sender;
- (IBAction) doFindOne: sender;
- (void) doFindOneFullWindow: (id) sender;
- (void) doFindAgain;
// Edit › Find while this Preview is the first responder. Find All focuses the drawer's search field.
- (void)performFindPanelAction:(id)sender;
// The field editor for one of this document's preview search fields, or nil for any other control.
- (NSText *)previewFindFieldEditorForWindow:(NSWindow *)window client:(id)client;
- (double)magnification;
- (void) setMagnification: (double)magnification;
- (void) changePageStyle: (id)sender;
- (void) changePDFViewSize: (id)sender;
- (void) copy: (id)sender;
- (void) saveSelectionToFile: (id)sender;
- (IBAction) toggleDrawer: (id) sender;
- (void) takeDestinationFromOutline: (id) sender;
- (void) changeMouseMode: (id)sender;
- (NSInteger) mouseTool;
- (void) mouseDown: (NSEvent *) theEvent;
- (void) mouseUp: (NSEvent *) theEvent;
- (void) mouseDragged: (NSEvent *) theEvent;
- (void) mouseMoved: (NSEvent *) theEvent;
- (void) scrollByDragging: (NSEvent *)theEvent;
- (void) zoomIn: (id)sender;
- (void) zoomOut: (id)sender;
- (void)zoomToContentWidthOnly:(BOOL)widthOnly;
- (void)zoomToContent:(id)sender;
- (void)zoomToContentWidth:(id)sender;
// Fit to Content Width: fits the content of the pages to the width again, keeping the text at the top.
- (void)fitContentWidth;
- (void) fancyMouseDown: (NSEvent *)theEvent;
- (BOOL) toolIsMagnification;
- (BOOL) validateMenuItem:(NSMenuItem *)anItem;
- (void) changeLinkPopups;
- (void) linkPopupsChanged;
// - (void) changeAnnotationMenu;
- (void)setCurrentSelection:(PDFSelection *)selection;
- (void)displayTotalPage: (NSInteger) totalPageCount;
- (void) displayPageChange: (NSInteger)pageNumber;
                    

// printing
- (void) printDocument: sender;
- (void)selectARect: (NSEvent *)theEvent;
- (void)selectAll: (id)sender;
- (void)updateMarquee: (NSTimer *)timer;
- (void)cleanupMarquee: (BOOL)terminate;
// The same cleanup, but a pinned link popup stays: for another window becoming main, for
// splitting or unsplitting the window (#14), and for zoom and turning pages, which do not
// go to another place (#35).
- (void)cleanupMarqueeKeepingPinnedLinkPreview;
// Whether `point`, in window coordinates, is in the visible part of a pinned link popup.
- (BOOL)pinnedLinkPreviewContainsWindowPoint:(NSPoint)point;
- (BOOL)hasPinnedLinkPreview;
// The pinned popups of the view, shown and kept for the other view of Switch Views, show the box
// the view shows (Preview › Page Box), at the same place on their pages: when the Preview closes.
- (void)showPinnedLinkPreviewsInDisplayBox;
// A SyncTeX result: shown as scrollSelectionToVisible: shows the selection, then its top, moved into
// the box shown (Preview › Page Box), right below the toolbar band.
- (void)scrollSyncSelectionToVisible:(id)sender;
// The same for a result given by its rectangle on page, for the ways of syncing that only go to the
// page; sideways only as far as needed to bring it into view.
- (void)showSyncResult:(NSRect)rect onPage:(PDFPage *)page;
// Takes a pinned link popup out of this view, giving its frame in window coordinates, so that
// the other pane can show it when the window is unsplit; nil without one.
- (TSLinkPreviewView *)detachPinnedLinkPreviewWithWindowFrame:(NSRect *)frame;
- (BOOL)placePinnedLinkPreview:(TSLinkPreviewView *)preview windowFrame:(NSRect)frame;
- (void)attachPinnedLinkPreview:(TSLinkPreviewView *)preview windowFrame:(NSRect)frame;
// A copy of the pinned link popup of another part, at the same place on the same page in this
// part, also when that place is out of view here (#66).
- (void)showCopyOfPinnedLinkPreviewOfView:(MyPDFKitView *)other;
// Brings a pinned link popup back into view, as far as dragging it would, after the view
// changed size.
- (void)keepPinnedLinkPreviewInView;
// Closes the pinned link popup of this part, which goes to another place: following a link,
// the outline, Back and Forward, a page number, a search result or a sync (#35).
- (void)closePinnedLinkPreview;
- (void)keepPinnedLinkPreviewThroughMove;
// Switch Views in a window that is not split (#60): this view and the other view it keeps
// change places, each with its own place, display format, magnification, selection and
// pinned link popup. The first time, the place shown is kept as the other view, and the
// pinned popup stays with it.
- (void)switchToOtherView;
- (void)settlePagedScrollers;
// The left end of the top edge of what can be read, in window coordinates: below the toolbar,
// a bar under it and the band of a pane, where these lie over the view.
- (NSPoint)readableTopInWindow;
// Closes the pinned popup kept by the other view, as Link Popups and turning the pages do.
- (void)closeOtherViewPinnedLinkPreview;
- (void)recacheMarquee;
- (BOOL)hasSelection;
- (NSData *)imageDataFromSelectionType: (NSInteger)type;
- (BOOL)hasSelectionToShare;
- (NSData *)PDFImageDataFromSelection;
// - (void)saveSelectionToFile: (id)sender;
// - (void) chooseExportImageType: sender;
// drag & drop
- (void)startDragging: (NSEvent *)theEvent; // mitsu 1.29 drag & drop
- (void)flagsChanged:(NSEvent *)theEvent;
- (void)doSync: (NSPoint)thePoint;
- (BOOL)doNewSync: (NSPoint)thePoint;
- (BOOL)doSyncTeX: (NSPoint)thePoint;
- (void)drawDotsForPage:(NSInteger)page atPoint: (NSPoint)p;
- (void)drawPage:(PDFPage *)page;
- (void)resetCursorRects;
- (void)setIndexForMark: (NSInteger)idx;
- (void)setBoundsForMark: (NSRect)bounds;
- (void)setDrawMark: (BOOL)value;
- (void)setupSourceFiles;
- (void)keyDown:(NSEvent *)theEvent;
- (void)updateBackground: (NSRect)aRect;
// - (void)goToKitPageNumber: (NSInteger) thePage;
- (MyPDFKitView *)previewPartForMenuEvent: (NSEvent *)theEvent;
- (NSMenu *)menuForEvent:(NSEvent *)theEvent;
- (PDFDestination *)internalLinkDestinationAtPoint: (NSPoint)viewPoint;
- (void)splitWindowWithLink: (id)sender;
- (void)fixMagnificationControls;
- (NSMutableArray *)getSearchResults;
- (void)resetSearchDelegate;
// Makes this the view that the toolbar, the Preview menu and the search results work with,
// without taking the keyboard focus.
- (void)becomeActiveView;
- (void)cancelSearch;
- (void)setProtectFind: (BOOL)value;
- (void) setShowSync: (BOOL)value;
- (void)setNumberSyncRect: (int)value;
- (void)setSyncRect: (int)which originX: (float)x originY: (float)y width: (float)width height: (float)height;
- (void)setOldSync: (BOOL)value;
- (void)changePageStyleTo:(NSInteger)newStyle;
- (void)applyPreviewArrangement;
- (void)changePDFViewSizeTo: (NSInteger)newResizeOption;
- (void)moveSplitToCorrectSpot:(NSInteger)index;
// Watches the page and magnification of this view; can be called again.
- (void) notificationSetup;
- (NSInteger)index;
- (NSImage *)imageFromSelection;
- (NSDrawer *)drawer;
// The outline and the list of the annotations in the drawer (MyPDFKitView-AnnotationList.m); only the
// first part has them.
@property (strong) TSPreviewDrawerPanes *drawerPanes;
- (void) breakConnections;
// - (void) setOverView:(OverView *)theOveView;
// - (OverView *)overView;
// - (BOOL)resignFirstResponder;
- (void)applyDarkModeInversionFilter;
- (void)removeDarkModeInversionFilter;
- (void)updateDarkModeInversion;
// The paper of pages shown light, from the theme of the window's appearance; nil
// while pages are shown dark. Read while PDFKit draws pages.
@property (atomic, strong, readonly) NSColor *previewPaperColor;
- (void)updatePreviewPaperColor;

// splittingWindow
- (void)saveLocation;
// Keeps a place taken earlier as the one to show again, instead of the place shown now.
- (void)saveLocationAt:(TSPreviewPanePlace)place;
- (void)restoreLocation;

// The display of this part kept for the next launch of TeXShop (#71): display format,
// magnification, the place at its top edge, its pinned popup and the other view of Switch
// Views, under keys starting with prefix.
- (void)encodePreviewStateWithCoder:(NSCoder *)coder prefix:(NSString *)prefix;
// Puts back the display format, magnification and the other view; NO if the coder has nothing
// for this part. The place and the popup wait for finishRestoringPreview, once the window is laid out.
- (BOOL)restorePreviewDisplayWithCoder:(NSCoder *)coder prefix:(NSString *)prefix;
- (void)finishRestoringPreview;
// The turn of all pages, and the turns of single pages on top of it, by page index (#81).
- (NSInteger)previewRotation;
- (NSDictionary<NSNumber *, NSNumber *> *)previewPageRotations;
- (NSInteger)userRotationOfPageAtIndex:(NSUInteger)index;
- (BOOL)turnsPages;
- (NSUndoManager *)rotationUndoManager;
- (void)turnPagesTo:(NSInteger)all pages:(NSDictionary<NSNumber *, NSNumber *> *)pageTurns actionName:(NSString *)actionName;
- (void)restorePreviewRotation:(NSInteger)rotation pages:(NSDictionary<NSNumber *, NSNumber *> *)pages;
// The state to keep for the next launch has changed.
- (void)previewStateChanged;
// The search beside the outline of the drawer.
@property (copy) NSString *drawerSearch;
- (void)searchDrawerAgain;
// Shows the box of the pages (Preview › Page Box), keeping the place shown at the top of the part.
- (void)changeDisplayBoxTo:(PDFDisplayBox)box;
// Draws the outlines of the boxes the document has on, or none (TSPreviewPageBox.h).
- (void)updateBoxOutlines;


@end

@interface MyPDFKitView (PDFDocumentDelegate)
- (void) documentDidBeginDocumentFind: (NSNotification *) notification;
- (void) documentDidEndDocumentFind: (NSNotification *) notification;
- (void) documentDidEndPageFind: (NSNotification *)notification;
- (void) documentDidFindMatch: (NSNotification *)notification;

@end

@interface MyPDFKitView (Magnification)
- (void)doMagnifyingGlass:(NSEvent *)theEvent level: (NSInteger)level;
- (void)doMagnifyingGlassMavericks:(NSEvent *)theEvent level: (NSInteger)level;
- (void)doMagnifyingGlassML:(NSEvent *)theEvent level: (NSInteger)level;
@end

@interface MyPDFKitView (ExternalEditor)
- (void)doErrorWithLine: (NSInteger)myErrorLine andPath: (NSString *)myErrorPath;
- (void)doExternalSync: (NSPoint)thePoint;
- (void)doNewExternalSync: (NSPoint)thePoint;
- (void)allocateExternalSyncScanner;
- (void)doExternalSyncTeXForPage: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition;
- (void)doExternalSyncTeXForPageConTeXt: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition;
@end

@interface MyPDFKitView (TextMate)
- (void)sendLineToTextMate: (NSInteger)aLine forPath: (NSString *)aPath;
- (void)sendLineToOtherEditor: (NSInteger)aLine forPath: (NSString *)aPath;
@end


@interface MyPDFKitView (Annotations) <TSAnnotationSelecting, TSAnnotationHistoryView>
// No annotation is selected for editing any more.
- (void)deSelectAll;
- (void)strikeoutAnnotation: (id)sender;
- (void)highlightAnnotation: (id)sender;
- (void)underlineAnnotation: (id)sender;
- (void)squareAnnotation: (id)sender;
- (void)bsquareAnnotation: (id)sender;
- (void)circleAnnotation: (id)sender;
- (void)bcircleAnnotation: (id)sender;
- (void)textAnnotation: (id)sender;
- (void)btextAnnotation: (id)sender;
- (void)arrowAnnotation: (id)sender;
- (void)popupAnnotation: (id)sender;
- (void)displayChoicesPanel: (id)sender;
- (IBAction)endTheSheetWithOK:(id)sender;
- (IBAction)endTheSheetWithCancel:(id)sender;


// - (void) saveDocument: (id) sender;
// - (void) saveDocumentAs: (id) sender;
// - (void) delete: (id) sender;
// - (void) reflectFont;
// - (NSRect) resizeThumbForRect: (NSRect) rect rotation: (NSInteger) rotation;

 - (void) transformContextForPage: (PDFPage *) page;
 - (void) selectAnnotation: (PDFAnnotation *) annotation;
 - (void) annotationChanged;
 - (void)setEditMode: (id)sender;
- (void)removeStreams: (id)sender;
- (void)showColorPanel: (id)sender;
- (void)showFontPanel: (id)sender;
- (void)showTextPanel: (id)sender;
- (void)setRunMode: (id)sender;
- (void) applyAnnotationEditMode: (BOOL)edit;
- (BOOL) annotationEditMode;
- (PDFAnnotation *) selectedAnnotationForEditing;
- (void) saveAnnotations: (id)sender;
- (BOOL) annotationEditAllowed;
- (void) noteAnnotationEdit;
- (void) annotationAppearanceChanged: (PDFAnnotation *) annotation;
- (void) putNewAnnotation: (PDFAnnotation *) annotation onPage: (PDFPage *) page withoutPopup: (BOOL) withoutPopup;
- (BOOL) annotationDragUnderway;
- (void) endAnnotationDrag;
- (void) cancelAnnotationDrag;
- (void) annotationDocumentWillChange;
- (void) annotationWillChange;
- (void) annotationTextChanged: (PDFAnnotation *) annotation from: (TSAnnotationLook *) before content: (NSUInteger) contentBefore;
- (void) toggleEditMode: (id)sender;

- (BOOL)annotationDrawPage: (PDFPage *)page;
- (BOOL)annotationMouseDown: (NSEvent *)theEvent;
- (BOOL)noteMouseDown: (NSEvent *)theEvent;
- (BOOL)noteMouseUp: (NSEvent *)theEvent;
- (BOOL)annotationMouseDragged: (NSEvent *)theEvent;
- (BOOL)annotationMouseUp: (NSEvent *)theEvent;
- (BOOL)annotationKeyDown: (NSEvent *)theEvent;


@end

@interface MyPDFKitView (AnnotationList)
- (void)setupAnnotationList;
@end


