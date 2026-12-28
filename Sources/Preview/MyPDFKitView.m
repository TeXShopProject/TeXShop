#import "TSDocument-SpreadCombine.h"
#import "TSSpreadCombine.h"
#import "TSPreferenceProfile.h"
#import "TSKeyboardShortcuts.h"
#import "TSAdvancedFindController.h"
#import "TSOlderPanelLayout.h"
#import "TSPDFScreenRendering.h" // added by Terada
/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2005 Richard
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
 * $Id: MyPDFKitView.m 261 2007-08-09 20:10:11Z richard_koch $
 *
 * Parts of this code are taken from Apple's example PDFKitViewer.
 *
 */
 
 // WARNING --------------------------------------------
 // In Leopard, particularly when using the new Image Resolution ability, 
 // NSWindow's cacheImageInRect, restoreCachedImage, and discardCachedImage
 // do not work. Engineers at WWDC recommended better methods of rubber banding.
 // 
 // The code below is messy because the old cacheImage mechanism is present but
 // commented out. It has been replaced by equivalent methods which work on Leopard
 // and also on older operating systems.
 // Eventually I'll clean up these routines, but for the moment I thought it
 // best to leave the old code in place
 // -----------------------------------------------------

 // See comments below for further changes required by Mavericks. Koch.

// // QUESTIONABLE_BUG_FIX  (Search for this)


#import "MyPDFKitView.h"
#import "TSDrawerSide.h"
#import "TSPreviewDrawerPanes.h"
#import "TSPreviewPageBox.h"
#import "TSAnnotationGuard.h"
#import "TSContentZoom.h"
#import "TSZoomSteps.h"
#import "TSExternalPDFReload.h"
#import "TSPreviewHorizontalPosition.h"
#import "TSPreviewScrollerKeeper.h"
#import "TSAnnotationSharpness.h"
#import "TSScrollPageTurn.h"
#import "TSLinkPreviewGeometry.h"
#import "TSLinkPreviewView.h"
#import "TSOutlineExpansion.h"
#import "MyPDFView.h"
#import "globals.h"
#import "TSDocument.h"
#import "TSEncodingSupport.h"
#import "MyDragView.h"
#import "TSPreviewWindow.h"
#import "TSFullSplitWindow.h"
#import "TSDocumentWindowGlass.h"
#import "TSColorSupport.h"
#import "TSFontSupport.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationTextPopover.h"
#import "TSPreviewAppearance.h"  // added by Terada
#import "TSPreviewWindowFocus.h"
#import "TSPreviewSplitDivider.h"
#import "TSPreviewAutoscroll.h"
#import "TSPreviewDetectedLinks.h"
#import "TSMagnificationFieldWatcher.h"

// PDFView's own handling of a link click, which delegates may replace (see PDFView.h).
@interface PDFView (TSLinkClick)
- (void)PDFViewWillClickOnLink:(PDFView *)sender withURL:(NSURL *)url;
@end


#define NUMBER_OF_SOURCE_FILES	60

#define NSAppKitVersionNumber10_9 1265
#define NSAppKitVersionNumber10_10_Max 1349



@interface MyPDFKitView () <TSSplitDividerColors, PDFDocumentDelegate, TSContentWidthMeasuring>
@property (atomic, strong, readwrite) NSColor *previewPaperColor;
@end

// The place a part keeps while it shows another page box (Preview › Page Box): the point at the
// middle of the top edge of the visible area, on the page there or the nearest page, moved into
// the box shown, and where it was in the window.
typedef struct {
    BOOL valid;
    NSUInteger pageIndex;
    NSPoint pagePoint;
    NSPoint windowPoint;
} TSPageBoxAnchor;

// A selection on a page, in the coordinates of the page drawn in a box (drawWithBox:): the box
// shown with its origin at zero and the page turned. The frame gets the whole box as drawn.
static NSRect TSPageBoxDrawnRect(PDFPage *page, PDFDisplayBox box, NSRect selection, NSRect *frame)
{
    NSRect effective = TSPageBoxEffectiveBounds(page, box);
    CGAffineTransform toDrawn = [page transformForBox:box];
    NSRect drawnBox = NSRectFromCGRect(CGRectStandardize(CGRectApplyAffineTransform(NSRectToCGRect(effective), toDrawn)));
    if (frame) *frame = NSMakeRect(0, 0, NSMaxX(drawnBox), NSMaxY(drawnBox));
    NSRect drawn = NSRectFromCGRect(CGRectStandardize(CGRectApplyAffineTransform(NSRectToCGRect(selection), toDrawn)));
    return NSIntersectionRect(drawn, drawnBox);
}

static TSPageBoxAnchor TSPageBoxCaptureAnchor(PDFView *view)
{
    TSPageBoxAnchor anchor = {0};
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    if (!view.document.pageCount || !clip || NSIsEmptyRect(clip.bounds)) return anchor;
    NSRect bounds = clip.bounds, frame = clip.frame;
    CGFloat scaleX = NSWidth(frame) > 0 ? NSWidth(bounds) / NSWidth(frame) : 1;
    NSPoint edge = TSPreviewPaneEdge(scroll);
    CGFloat right = NSMaxX(bounds) - scroll.contentInsets.right * scaleX;
    NSPoint top = [view convertPoint:NSMakePoint((edge.x + right) / 2, edge.y) fromView:clip];
    PDFDisplayBox box = view.displayBox;
    PDFPage *best = nil;
    NSRect bestRect = NSZeroRect;
    CGFloat bestDistance = CGFLOAT_MAX;
    // Off the pages, the nearest page; at the same distance, the first one read: the upper one,
    // then the right one from right to left, the left one otherwise.
    for (PDFPage *page in view.visiblePages) {
        NSRect shown = [view convertRect:TSPageBoxEffectiveBounds(page, box) fromPage:page];
        if (NSIsEmptyRect(shown)) continue;
        CGFloat dx = fmax(0, fmax(NSMinX(shown) - top.x, top.x - NSMaxX(shown)));
        CGFloat dy = fmax(0, fmax(NSMinY(shown) - top.y, top.y - NSMaxY(shown)));
        CGFloat distance = hypot(dx, dy);
        BOOL better = distance < bestDistance - 0.01;
        if (!better && best && fabs(distance - bestDistance) <= 0.01) {
            if (fabs(NSMidY(shown) - NSMidY(bestRect)) > 0.5)
                better = view.isFlipped ? NSMidY(shown) < NSMidY(bestRect) : NSMidY(shown) > NSMidY(bestRect);
            else
                better = view.displaysRTL ? NSMidX(shown) > NSMidX(bestRect) : NSMidX(shown) < NSMidX(bestRect);
        }
        if (better) {
            best = page;
            bestRect = shown;
            bestDistance = distance;
        }
    }
    if (!best) return anchor;
    NSPoint point = TSPageBoxPointInBox([view convertPoint:top toPage:best], TSPageBoxEffectiveBounds(best, box));
    anchor.valid = YES;
    anchor.pageIndex = [view.document indexForPage:best];
    anchor.pagePoint = point;
    anchor.windowPoint = [view convertPoint:[view convertPoint:point fromPage:best] toView:nil];
    return anchor;
}

static void TSPageBoxRestoreAnchor(PDFView *view, TSPageBoxAnchor anchor)
{
    if (!anchor.valid || anchor.pageIndex >= view.document.pageCount) return;
    PDFPage *page = [view.document pageAtIndex:anchor.pageIndex];
    TSPreviewPanePlace place = {0};
    place.valid = YES;
    place.pageIndex = anchor.pageIndex;
    place.pagePoint = TSPageBoxPointInBox(anchor.pagePoint, TSPageBoxEffectiveBounds(page, view.displayBox));
    TSPreviewPaneRestoreAt(view, place, anchor.windowPoint);
}

// A part fitting the content width to a box not measured yet keeps the place once more when the
// measure is done, unless the place shown has been changed in the meantime.
@interface MyPDFKitView ()
@property TSPageBoxAnchor pageBoxPendingAnchor;
@property NSPoint pageBoxPendingOrigin;
@property CGFloat pageBoxPendingScale;
@property (weak) PDFPage *pageBoxPendingPage;
@end

// A selection kept for another view, if all of it is in the PDF shown (#60).
static PDFSelection *TSSelectionInDocument(PDFSelection *selection, PDFDocument *document)
{
    if (!selection || !document || !selection.pages.count) return nil;
    for (PDFPage *page in selection.pages)
        if (page.document != document) return nil;
    return selection;
}

// The outline in the drawer (its class in the TSDocument nib of every language). Return or Enter
// goes to the selected entry, as a click does, so an entry chosen with the arrow keys or by
// typing its number can be shown (#61).
@interface TSDrawerOutlineView : NSOutlineView
@end

@implementation TSDrawerOutlineView

- (void)keyDown:(NSEvent *)event
{
	NSString *key = [event charactersIgnoringModifiers];
	NSEventModifierFlags modifiers = [event modifierFlags]
		& (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption);
	if (modifiers == 0 && [key length] == 1 && [self selectedRow] >= 0 && [self action] != NULL)
	{
		unichar c = [key characterAtIndex: 0];
		if (c == NSCarriageReturnCharacter || c == NSEnterCharacter || c == NSNewlineCharacter)
		{
			[self sendAction: [self action] to: [self target]];
			return;
		}
	}
	[super keyDown: event];
}

@end

@class TSPreviewDrawerFieldEditorSource;

@interface MyPDFKitView ()
- (BOOL)performPreviewFindKeyEquivalent:(NSEvent *)theEvent;
- (NSText *)previewFindFieldEditorForWindow:(NSWindow *)window;
- (void)doFindAgainBackwards;
- (void)previewDrawerDidOpen:(NSNotification *)notification;
// Strong: the drawer window's delegate is weak. Only this object is that delegate.
@property (strong) TSPreviewDrawerFieldEditorSource *drawerFieldEditorSource;
// Set while stepPageForward:sender: turns a page that keeps its place (#96).
@property (nonatomic) BOOL turningPageKeepingPlace;
// Set while scrollSyncSelectionToVisible: shows a SyncTeX result.
@property (nonatomic) BOOL showingSyncResult;
@end

// Field editor of the Preview search fields. The ordinary editor would run Edit › Find
// inside the few characters of the field, and would enable Replace and the other source commands.
@interface TSPreviewSearchFieldEditor : NSTextView
@property (weak) MyPDFKitView *owner;
@end

@implementation TSPreviewSearchFieldEditor

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(performFindPanelAction:))
        return [self.owner validateMenuItem:item];
    return [super validateMenuItem:item];
}

- (void)performFindPanelAction:(id)sender
{
    [self.owner performFindPanelAction:sender];
}

- (BOOL)performKeyEquivalent:(NSEvent *)theEvent
{
    if ([self.owner performPreviewFindKeyEquivalent:theEvent])
        return YES;
    return [super performKeyEquivalent:theEvent];
}

@end

// The drawer window's delegate is in the action responder chain when it is a view.
// This object only supplies the field editor, so zoom, copy and print still reach the
// active preview, or the source, while the outline or the drawer search is key.
@interface TSPreviewDrawerFieldEditorSource : NSObject <NSWindowDelegate>
@property (weak) MyPDFKitView *owner;
@end

@implementation TSPreviewDrawerFieldEditorSource
- (id)windowWillReturnFieldEditor:(NSWindow *)sender toObject:(id)client
{
    return [self.owner windowWillReturnFieldEditor:sender toObject:client];
}
@end

@implementation MyPDFKitView : PDFView
{
    TSExternalPDFPosition secondViewport;
    id linkPreviewEventMonitor;
    // The popup that hovering over a link shows, and the popup pinned with Option, which
    // stays until Escape, also when this part goes elsewhere (#35).
    TSLinkPreviewView *linkPreview;
    TSLinkPreviewView *pinnedLinkPreview;
    // The link whose popup is to come or shown by hovering. Another link touching it closes
    // that popup and starts the wait for its own.
    __weak PDFAnnotation *hoveredLink;
    BOOL showsLinkPreviewCursor;
    BOOL pointerIsUnderToolbar;
    BOOL keepsPinnedLinkPreview;
    // Set while a change that puts the pages elsewhere keeps the pinned popup on its page (#56).
    BOOL keepsPinnedLinkPreviewOnPage;
    // A move to another place holds the place of this pinned popup until the move is done (#35).
    __weak TSLinkPreviewView *movingPinnedLinkPreview;
    BOOL pinnedLinkPreviewMovePending;
    NSUInteger pinnedLinkPreviewMoveCount;
    BOOL _skipLinks;
    // The other view of Switch Views in a window that is not split (#60), kept while oldUsed.
    TSPreviewPanePlace otherViewPlace;
    NSInteger otherViewPageStyle, otherViewFirstPageStyle, otherViewResizeOption;
    BOOL otherViewAutoScales;
    CGFloat otherViewScale;
    PDFSelection *otherViewSelection;
    TSLinkPreviewView *otherViewPinnedLinkPreview;
    // The page under that popup's upper left corner when it was put away; nil when not known.
    __weak PDFPage *otherViewPinnedLinkPreviewPage;
    // Closing the window keeps that popup, as it does those shown; a new PDF closes it (#60, #70).
    // The popup's frame in window coordinates, less the top left corner of this view.
    NSRect otherViewPinnedLinkPreviewFrame;
    // The place and pinned popup restored on the next launch, put back once the window is laid out (#71).
    TSPreviewPanePlace restoringPlace;
    TSLinkPreviewView *restoringPopup;
    PDFPage *restoringPopupPage, *restoringPopupHome;
    NSRect restoringPopupOnPage, restoringPopupHomeOnPage;
    // One field editor per window. The editor points back here weakly.
    NSMapTable *previewFindFieldEditors;
    // Set for the one call of doFindAgain that is Find Previous. The menu tag decides, not Shift:
    // a customized Find Previous need not include Shift, and a customized Find Next might.
    BOOL previewFindBackwards;
    // Find All opens the drawer, then this focuses its search field once the drawer is open.
    BOOL focusDrawerSearchWhenOpen;
}

+ (void)initialize
{
    // The link popup takes the place of PDFKit's "Go to page" tool tip (#17).
    if (self == [MyPDFKitView class]) TSLinkPreviewInstallToolTipFilter();
    // Notes the scroll being handled, for "Turn pages by scrolling".
    if (self == [MyPDFKitView class]) TSScrollPageTurnInstallMonitor();
}

- (void)dealloc
{
    if (linkPreviewEventMonitor) [NSEvent removeMonitor:linkPreviewEventMonitor];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (external_scanner != NULL)
        synctex_scanner_free(external_scanner);
    external_scanner = NULL;
}


- (void) breakConnections
{
    // Breaks retain cycles to prevent memory leaks.
    [self cleanupMarquee: YES];
    if (_drawer.contentView.window.delegate == self.drawerFieldEditorSource)
        _drawer.contentView.window.delegate = nil;
    self.drawerFieldEditorSource = nil;
    [self.myPDFWindow setDelegate:nil];
    [[self document] setDelegate:nil];
    [self setDocument:nil];
	
	// No more notifications.
	[[NSNotificationCenter defaultCenter] removeObserver: self];
}

- (id)init
{
	// WARNING: This may never be called. (??) See initializeDisplay below!
	if ((self = [super init])) {
		protectFind = NO;
        self.handlingLink = 0;
        self.timerNumber = 0;
        self.oneOffSearchString = NULL;
        self.locationSaved = NO;
        self.verticalSplitSaved = NO;
        self.horizontalSplitSaved = NO;
        }
     return self;
}

- (void)awakeFromNib
{
    mouseMode = [SUD integerForKey:PdfMouseModeKey];
    if (!mouseMode) mouseMode = MOUSE_MODE_MAG_GLASS;
    currentMouseMode = mouseMode;
    [mouseModeMatrix selectCellWithTag: mouseMode];
    [[mouseModeMenu itemWithTag: mouseMode] setState: NSControlStateValueOn];
    // Only the first view is connected to the page number, page count and magnification of
    // the single window toolbar; the second view shows its page (#14) and its magnification
    // (#101) there too.
    MyPDFKitView *first = self.myDocument.myPDFKitView;
    if (first && first != self) {
        if (!scurrentPage)
            scurrentPage = first->scurrentPage;
        if (!stotalPage)
            stotalPage = first->stotalPage;
        if (!smyScale)
            smyScale = first->smyScale;
        if (!smyStepper)
            smyStepper = first->smyStepper;
    }
    // The arrows beside the magnification go through TSZoomSteps.h (-doStepper:).
    TSPrepareZoomStepper(myStepper);
    TSPrepareZoomStepper(smyStepper);
    TSPrepareZoomStepper(myStepper1);
    TSApplyMagnificationFieldWhenLeft(myScale);
    TSApplyMagnificationFieldWhenLeft(smyScale);
}

/*
- (BOOL)resignFirstResponder
{
 //   NSLog(@"resign");
    BOOL result = [super resignFirstResponder];
    [self cleanupMarquee: YES];
    return result;
}
*/

/*
- (BOOL)wantsScrollEventsForSwipeTrackingOnAxis:(NSEventGestureAxis)axis
{ 
    return YES;
}

- (void)scrollWheel:(NSEvent *)theEvent
{
    // NSLog(@"scrollWheel Called");
    [super scrollWheel:theEvent];
}
*/


/*
- (void)scheduleAddingToolips
{
}
*/


- (void)setScaleFactor:(CGFloat)scale
{
    // Fit to Content Width stays while it sets the magnification itself, and when the
    // magnification is only set again, as when a page step puts the place back. Any other
    // change makes the magnification fixed.
    BOOL keep = _fittingContentWidth ||
        (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH && fabs(scale - self.scaleFactor) < 1e-6);
    TSPreviewChangeScale(self, ^{ [super setScaleFactor: scale]; });
    if (!keep)
        resizeOption =  NEW_PDF_FIT_TO_NONE;
}

// Fit to Content Width (TSContentZoom.h): the content of the pages fills the width of the view.
- (void)fitContentWidth
{
    [self fitContentWidthKeepingTop:TSContentTopOf(self)];
}

- (void)fitContentWidthKeepingTop:(TSContentTop)top
{
    if (resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH || _fittingContentWidth || !self.document.pageCount)
        return;
    if (self.document.isLocked) return;
    // Nothing moves until every page is in the resolution-1.0 store (#62).
    if (!TSContentWidthIsComplete(self.document, self.displayBox)) {
        if (self.autoScales) {
            self.autoScales = NO;
            [self scaleChanged:nil];
        }
        [self measureContentLater];
        return;
    }
    _fittingContentWidth = YES;
    if (self.autoScales)
        self.autoScales = NO;
    BOOL fitted = TSContentFitWidthKeeping(self, top, ^CGFloat(CGFloat scale) {
        [self setScaleFactor: MAX(0.2, MIN(scale, PDF_MAX_SCALE / 100.0))];
        return self.scaleFactor;
    });
    _fittingContentWidth = NO;
    if (fitted) [self scaleChanged: nil];
}

// The finished measurement moves the view only when its edges are not already in place.
- (void)applyMeasuredContentWidth
{
    if (resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH || !TSContentWidthIsComplete(self.document, self.displayBox))
        return;
    // After another page box, the place kept then goes back once more, unless it was changed meanwhile.
    TSPageBoxAnchor anchor = self.pageBoxPendingAnchor;
    self.pageBoxPendingAnchor = (TSPageBoxAnchor){0};
    if (anchor.valid) {
        NSClipView *clip = self.documentView.enclosingScrollView.contentView;
        NSPoint origin = clip.bounds.origin, kept = self.pageBoxPendingOrigin;
        if (fabs(origin.x - kept.x) > 0.5 || fabs(origin.y - kept.y) > 0.5 ||
            fabs(self.scaleFactor - self.pageBoxPendingScale) > 0.0001 || self.currentPage != self.pageBoxPendingPage)
            anchor.valid = NO;
    }
    // Every page blank in the box shown: the magnification stays, the page goes to the middle.
    if (TSContentAllBlank(self)) {
        TSContentCentreBlank(self);
        return;
    }
    if (!TSContentWidthShouldRefit(self)) return;
    [self fitContentWidthKeepingTop:TSContentTopOf(self)];
    if (anchor.valid) {
        TSPageBoxRestoreAnchor(self, anchor);
        TSContentPlaceSideways(self);
    }
}

// The pages that are not measured yet are measured away from the main thread when the
// document allows it, and a few at a time on the main thread otherwise. The magnification
// stays as it is until every page is known.
- (void)measureContentLater
{
    PDFDocument *document = self.document;
    if (_measuringContent || _fittingContentWidth || resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH || !document)
        return;
    if (document.isLocked || document.pageCount == 0 || TSContentWidthIsComplete(document, self.displayBox) ||
        TSContentWidthHasFailure(document, self.displayBox))
        return;
    _measuringContent = YES;
    __weak MyPDFKitView *weakSelf = self;
    PDFDisplayBox box = self.displayBox;
    NSUInteger token = TSContentWidthTakeToken(self);
    // The workers read each page's annotations and draw it. A rejected annotation comes
    // back as PDFKit, and the main thread does not walk the pages first (#62).
    TSContentWidthScan scan = TSContentWidthPrepareFast(document, box, 0.008);
    if (scan == TSContentWidthScanPending) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.01 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MyPDFKitView *view = weakSelf;
            if (!view || !TSContentWidthTokenCurrent(view, token)) return;
            view->_measuringContent = NO;
            [view measureContentLater];
        });
        return;
    }
    if (scan == TSContentWidthScanDeny) {
        _measuringContent = NO;
        [self measureContentWithPDFKit];
        return;
    }
    if (TSContentWidthScheduleFast(self, ^(TSContentWidthResult result) {
        MyPDFKitView *view = weakSelf;
        if (!view || !TSContentWidthTokenCurrent(view, token)) return;
        view->_measuringContent = NO;
        if (view.resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH || view.document != document) return;
        if (view.displayBox != box) {
            [view measureContentLater];
            return;
        }
        if (result == TSContentWidthResultPDFKit) [view measureContentWithPDFKit];
        else if (result == TSContentWidthResultRetry) [view measureContentLater];
        else [view applyMeasuredContentWidth];
    })) return;
    _measuringContent = NO;
    [self measureContentWithPDFKit];
}

- (void)measureContentWithPDFKit
{
    PDFDocument *document = self.document;
    if (_measuringContent || resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH || !document) return;
    if (document.isLocked || document.pageCount == 0 || TSContentWidthHasFailure(document, self.displayBox)) return;
    if (TSContentWidthIsComplete(document, self.displayBox)) {
        [self applyMeasuredContentWidth];
        return;
    }
    _measuringContent = YES;
    __weak MyPDFKitView *weakSelf = self;
    NSUInteger token = TSContentWidthTakeToken(self);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.01 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf measureContentOf:document token:token];
    });
}

- (void)measureContentOf:(PDFDocument *)document token:(NSUInteger)token
{
    if (!TSContentWidthTokenCurrent(self, token)) return;
    _measuringContent = NO;
    if (resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH)
        return;
    if (document != self.document)
        [self measureContentLater];
    else {
        BOOL failed = NO;
        if (!TSContentWidthMeasureSlice(document, self.displayBox, 0.008, &failed)) {
            if (failed) TSContentWidthRecordFailure(document, self.displayBox);
            else [self measureContentWithPDFKit];
        } else
            [self applyMeasuredContentWidth];
    }
}

// Fit to Content Width, one page or one row at a time: the content of the new page or row
// comes to the middle, after the page step has put the place back.
- (void)centreContentRowLater
{
    if (resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH || TSContentContinuous(self))
        return;
    __weak MyPDFKitView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        MyPDFKitView *view = weakSelf;
        if (view.resizeOption != NEW_PDF_FIT_TO_CONTENT_WIDTH) return;
        // With pages turned a quarter, a page turned otherwise than the last one has another
        // magnification (#81).
        if ([view turnsPages] && TSContentWidthShouldRefit(view))
            [view fitContentWidth];
        else
            TSContentCentreRow(view);
    });
}

// The width of the view sets the magnification of Fit to Content Width. The text at the top
// is taken before PDFKit moves to the top of the page. Otherwise the text at the top stays
// while the magnification does (#53).
// Auto Layout can lay out the view after a change of its size, and PDFKit then moves it.
- (void)layout
{
    [super layout];
    TSPreviewViewDidLayout(self);
}

- (void)setFrameSize:(NSSize)newSize
{
    BOOL refit = resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH && self.document.pageCount &&
        fabs(newSize.width - NSWidth(self.frame)) >= 0.5;
    if (!refit) {
        TSPreviewChangeSize(self, ^{ [super setFrameSize:newSize]; });
        return;
    }
    TSContentTop top = TSContentTopOf(self);
    PDFPage *topPage = top.page;
    [super setFrameSize:newSize];
    top.page = topPage;
    [self fitContentWidthKeepingTop:top];
}


- (NSInteger)pageStyle
{
    return pageStyle;
}

- (NSInteger)firstPageStyle
{
    return firstPageStyle;
}

- (NSInteger)resizeOption
{
    return resizeOption;
}

- (void)setPageStyle: (NSInteger)thePageStyle
{
    pageStyle = thePageStyle;
}

// Restoring the Preview on the next launch of TeXShop, as macOS does with the windows of an
// application that is quit with its windows kept (#71). The display is restored as faithfully
// as possible: display format and magnification, the place at the top edge, the pinned popup at
// its place on its page, and the other view of Switch Views with its own popup.
static NSString *TSPreviewStateKey(NSString *prefix, NSString *name)
{
    return [prefix stringByAppendingString:name];
}

static void TSPreviewEncodePlace(NSCoder *coder, NSString *prefix, TSPreviewPanePlace place)
{
    if (!place.valid) return;
    [coder encodeInteger:(NSInteger)place.pageIndex forKey:TSPreviewStateKey(prefix, @"PageIndex")];
    [coder encodePoint:place.pagePoint forKey:TSPreviewStateKey(prefix, @"PagePoint")];
}

// The PDF may have fewer pages since; its last page is used then.
static TSPreviewPanePlace TSPreviewDecodePlace(NSCoder *coder, NSString *prefix, NSUInteger pageCount)
{
    TSPreviewPanePlace place = {0};
    if (!pageCount || ![coder containsValueForKey:TSPreviewStateKey(prefix, @"PageIndex")]) return place;
    NSInteger index = [coder decodeIntegerForKey:TSPreviewStateKey(prefix, @"PageIndex")];
    place.valid = YES;
    place.pageIndex = (index < 0) ? 0 : MIN((NSUInteger)index, pageCount - 1);
    place.pagePoint = [coder decodePointForKey:TSPreviewStateKey(prefix, @"PagePoint")];
    return place;
}

static void TSPreviewEncodeDisplay(NSCoder *coder, NSString *prefix, NSInteger style, NSInteger first,
                                   NSInteger resize, BOOL autoScales, CGFloat scale)
{
    [coder encodeInteger:style forKey:TSPreviewStateKey(prefix, @"PageStyle")];
    [coder encodeInteger:first forKey:TSPreviewStateKey(prefix, @"FirstPageStyle")];
    [coder encodeInteger:resize forKey:TSPreviewStateKey(prefix, @"ResizeOption")];
    [coder encodeBool:autoScales forKey:TSPreviewStateKey(prefix, @"AutoScales")];
    [coder encodeDouble:scale forKey:TSPreviewStateKey(prefix, @"Scale")];
}

// The place a popup away from its place goes back to (#35).
static void TSPreviewEncodePopupHome(NSCoder *coder, NSString *prefix, TSLinkPreviewView *popup, PDFDocument *document)
{
    NSRect home;
    PDFPage *page = [popup awayPlaceOnPage:&home];
    NSUInteger index = page ? [document indexForPage:page] : NSNotFound;
    if (index == NSNotFound) return;
    [coder encodeInteger:(NSInteger)index forKey:TSPreviewStateKey(prefix, @"PopupHomePage")];
    [coder encodeRect:home forKey:TSPreviewStateKey(prefix, @"PopupHomeOnPage")];
}

static PDFPage *TSPreviewDecodePopupHome(NSCoder *coder, NSString *prefix, PDFDocument *document, NSRect *rect)
{
    if (![coder containsValueForKey:TSPreviewStateKey(prefix, @"PopupHomePage")]) return nil;
    NSInteger index = [coder decodeIntegerForKey:TSPreviewStateKey(prefix, @"PopupHomePage")];
    if (index < 0 || (NSUInteger)index >= document.pageCount) return nil;
    *rect = [coder decodeRectForKey:TSPreviewStateKey(prefix, @"PopupHomeOnPage")];
    return [document pageAtIndex:index];
}

- (void)encodePreviewStateWithCoder:(NSCoder *)coder prefix:(NSString *)prefix
{
    if (![[self document] pageCount]) return;
    TSPreviewEncodeDisplay(coder, prefix, pageStyle, firstPageStyle, resizeOption, self.autoScales, self.scaleFactor);
    TSPreviewEncodePlace(coder, prefix, TSPreviewPaneCapture(self));
    // The pinned popup, at its place on the page under its upper left corner (#56).
    if ([self hasPinnedLinkPreview]) {
        NSRect frame = [self convertRect:pinnedLinkPreview.frame fromView:pinnedLinkPreview.superview];
        NSPoint corner = NSMakePoint(NSMinX(frame), self.isFlipped ? NSMinY(frame) : NSMaxY(frame));
        PDFPage *page = [self pageForPoint:corner nearest:YES];
        if (page) {
            [coder encodeInteger:(NSInteger)[[self document] indexForPage:page] forKey:TSPreviewStateKey(prefix, @"PopupPage")];
            [coder encodeRect:[self convertRect:frame toPage:page] forKey:TSPreviewStateKey(prefix, @"PopupOnPage")];
            [pinnedLinkPreview encodeContentWithCoder:coder prefix:TSPreviewStateKey(prefix, @"Popup")];
            // Away from its place, it keeps the place it goes back to (#35).
            TSPreviewEncodePopupHome(coder, prefix, pinnedLinkPreview, [self document]);
        }
    }
    // The other view of Switch Views, with its own display and popup (#60).
    if (self.oldUsed) {
        NSString *other = TSPreviewStateKey(prefix, @"Other");
        TSPreviewEncodeDisplay(coder, other, otherViewPageStyle, otherViewFirstPageStyle, otherViewResizeOption,
                               otherViewAutoScales, otherViewScale);
        TSPreviewEncodePlace(coder, other, otherViewPlace);
        if (otherViewPinnedLinkPreview) {
            [coder encodeRect:otherViewPinnedLinkPreviewFrame forKey:TSPreviewStateKey(other, @"PopupFrame")];
            [otherViewPinnedLinkPreview encodeContentWithCoder:coder prefix:TSPreviewStateKey(other, @"Popup")];
            TSPreviewEncodePopupHome(coder, other, otherViewPinnedLinkPreview, [self document]);
            NSUInteger popupPage = otherViewPinnedLinkPreviewPage ? [[self document] indexForPage:otherViewPinnedLinkPreviewPage] : NSNotFound;
            if (popupPage != NSNotFound)
                [coder encodeInteger:(NSInteger)popupPage forKey:TSPreviewStateKey(other, @"PopupPage")];
        }
    }
}

- (BOOL)restorePreviewDisplayWithCoder:(NSCoder *)coder prefix:(NSString *)prefix
{
    restoringPlace = (TSPreviewPanePlace){0};
    restoringPopup = nil;
    restoringPopupHome = nil;
    NSUInteger pageCount = [[self document] pageCount];
    if (!pageCount || ![coder containsValueForKey:TSPreviewStateKey(prefix, @"PageStyle")]) return NO;
    NSInteger style = [coder decodeIntegerForKey:TSPreviewStateKey(prefix, @"PageStyle")];
    NSInteger first = [coder decodeIntegerForKey:TSPreviewStateKey(prefix, @"FirstPageStyle")];
    NSInteger resize = [coder decodeIntegerForKey:TSPreviewStateKey(prefix, @"ResizeOption")];
    BOOL autoScales = [coder decodeBoolForKey:TSPreviewStateKey(prefix, @"AutoScales")];
    double scale = [coder decodeDoubleForKey:TSPreviewStateKey(prefix, @"Scale")];

    BOOL newStyle = NO;
    if ((first == PDF_FIRST_LEFT || first == PDF_FIRST_RIGHT) && first != firstPageStyle) {
        firstPageStyle = first;
        newStyle = YES;
    }
    if (style >= PDF_SINGLE_PAGE_STYLE && style <= PDF_DOUBLE_MULTI_PAGE_STYLE && style != pageStyle) {
        pageStyle = style;
        newStyle = YES;
    }
    if (newStyle)
        [self setupPageStyle];
    if (autoScales)
        [self setAutoScales:YES];
    else if (scale > 0) {
        [self setAutoScales:NO];
        [self setMagnification:scale];
    }
    // After the magnification, which makes it fixed: Actual Size and Fit to Content Width stay
    // chosen; the latter is fitted again once the window is laid out.
    if (resize >= NEW_PDF_ACTUAL_SIZE && resize <= NEW_PDF_FIT_TO_CONTENT_WIDTH)
        resizeOption = resize;
    [self scaleChanged:nil];
    restoringPlace = TSPreviewDecodePlace(coder, prefix, pageCount);

    // The pinned popup, placed once the place is restored: where it is, or, when the page it was
    // brought to is gone, at the place on its own page it goes back to (#35).
    NSString *popup = TSPreviewStateKey(prefix, @"Popup");
    if ([coder containsValueForKey:TSPreviewStateKey(prefix, @"PopupPage")]) {
        NSInteger index = [coder decodeIntegerForKey:TSPreviewStateKey(prefix, @"PopupPage")];
        PDFPage *current = (index >= 0 && (NSUInteger)index < pageCount) ? [[self document] pageAtIndex:index] : nil;
        NSRect homeRect = NSZeroRect;
        PDFPage *home = TSPreviewDecodePopupHome(coder, prefix, [self document], &homeRect);
        if (current || home) {
            restoringPopup = [TSLinkPreviewView linkPreviewWithCoder:coder prefix:popup document:[self document] frame:NSZeroRect];
            restoringPopupPage = current;
            restoringPopupOnPage = [coder decodeRectForKey:TSPreviewStateKey(prefix, @"PopupOnPage")];
            restoringPopupHome = home;
            restoringPopupHomeOnPage = homeRect;
        }
    }

    // The other view of Switch Views comes back with its display and popup (#60).
    NSString *other = TSPreviewStateKey(prefix, @"Other");
    if ([coder containsValueForKey:TSPreviewStateKey(other, @"PageStyle")]) {
        NSInteger otherStyle = [coder decodeIntegerForKey:TSPreviewStateKey(other, @"PageStyle")];
        NSInteger otherFirst = [coder decodeIntegerForKey:TSPreviewStateKey(other, @"FirstPageStyle")];
        NSInteger otherResize = [coder decodeIntegerForKey:TSPreviewStateKey(other, @"ResizeOption")];
        otherViewPageStyle = (otherStyle >= PDF_SINGLE_PAGE_STYLE && otherStyle <= PDF_DOUBLE_MULTI_PAGE_STYLE) ? otherStyle : pageStyle;
        otherViewFirstPageStyle = (otherFirst == PDF_FIRST_LEFT || otherFirst == PDF_FIRST_RIGHT) ? otherFirst : firstPageStyle;
        otherViewResizeOption = (otherResize >= NEW_PDF_ACTUAL_SIZE && otherResize <= NEW_PDF_FIT_TO_CONTENT_WIDTH) ? otherResize : resizeOption;
        otherViewAutoScales = [coder decodeBoolForKey:TSPreviewStateKey(other, @"AutoScales")];
        double otherScale = [coder decodeDoubleForKey:TSPreviewStateKey(other, @"Scale")];
        otherViewScale = otherScale > 0 ? otherScale : self.scaleFactor;
        otherViewPlace = TSPreviewDecodePlace(coder, other, pageCount);
        otherViewSelection = nil;
        otherViewPinnedLinkPreview = [TSLinkPreviewView linkPreviewWithCoder:coder prefix:TSPreviewStateKey(other, @"Popup")
                                                                    document:[self document] frame:NSZeroRect];
        otherViewPinnedLinkPreviewFrame = [coder decodeRectForKey:TSPreviewStateKey(other, @"PopupFrame")];
        otherViewPinnedLinkPreviewPage = nil;
        if (otherViewPinnedLinkPreview && [coder containsValueForKey:TSPreviewStateKey(other, @"PopupPage")]) {
            NSInteger popupPage = [coder decodeIntegerForKey:TSPreviewStateKey(other, @"PopupPage")];
            if (popupPage >= 0 && (NSUInteger)popupPage < pageCount)
                otherViewPinnedLinkPreviewPage = [[self document] pageAtIndex:popupPage];
        }
        NSRect otherHome = NSZeroRect;
        PDFPage *otherHomePage = TSPreviewDecodePopupHome(coder, other, [self document], &otherHome);
        if (otherHomePage)
            [otherViewPinnedLinkPreview setAwayPlaceOnPage:otherHomePage rect:otherHome];
        self.oldUsed = YES;
        // As after the first Switch Views: a new PDF closes the popup of the other view.
        [[NSNotificationCenter defaultCenter] removeObserver:self name:PDFViewDocumentChangedNotification object:self];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(otherViewDocumentChanged:)
            name:PDFViewDocumentChangedNotification object:self];
    }
    return YES;
}

- (void)finishRestoringPreview
{
    TSPreviewPanePlace place = restoringPlace;
    TSLinkPreviewView *popup = restoringPopup;
    PDFPage *popupPage = restoringPopupPage;
    restoringPlace = (TSPreviewPanePlace){0};
    restoringPopup = nil;
    restoringPopupPage = nil;
    if (![[self document] pageCount]) return;
    if (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH)
        [self fitContentWidth];
    if (place.valid && place.pageIndex < [[self document] pageCount])
        TSPreviewPaneRestore(self, place);
    PDFPage *home = restoringPopupHome.document == [self document] ? restoringPopupHome : nil;
    restoringPopupHome = nil;
    if (popup && popupPage.document == [self document]) {
        NSRect frame = [self convertRect:[self convertRect:restoringPopupOnPage fromPage:popupPage] toView:nil];
        if ([self placePinnedLinkPreview:popup windowFrame:frame] && home)
            [popup setAwayPlaceOnPage:home rect:restoringPopupHomeOnPage];
    } else if (popup && home) {
        // The page it was brought to is gone: it goes to its own place, or, while its page is not
        // shown, is kept in view away from it, as before.
        PDFDisplayMode mode = self.displayMode;
        BOOL shown = mode == kPDFDisplaySinglePageContinuous || mode == kPDFDisplayTwoUpContinuous
            || [self.visiblePages containsObject:home];
        NSRect frame;
        if (shown)
            frame = [self convertRect:[self convertRect:restoringPopupHomeOnPage fromPage:home] toView:nil];
        else {
            NSRect visible = [self convertRect:self.bounds toView:nil];
            CGFloat scale = self.scaleFactor;
            NSSize size = NSMakeSize(NSWidth(restoringPopupHomeOnPage) * scale, NSHeight(restoringPopupHomeOnPage) * scale);
            // On a page turned a quarter, the popup's width on the screen is its height on the page.
            if (((home.rotation % 180) + 180) % 180 == 90)
                size = NSMakeSize(size.height, size.width);
            frame = NSMakeRect(NSMinX(visible), NSMaxY(visible) - size.height, size.width, size.height);
        }
        if ([self placePinnedLinkPreview:popup windowFrame:frame] && !shown) {
            [popup setAwayPlaceOnPage:home rect:restoringPopupHomeOnPage];
            [popup keepInView];
        }
    }
}

// The turns the user gave the pages, kept with the first part, which turns them (#71, #81):
// a turn of all pages, and the turns of single pages on top of it, by page index.
- (MyPDFKitView *)rotationOwner
{
    MyPDFKitView *first = (MyPDFKitView *)((TSPreviewWindow *)self.myPDFWindow).myPDFKitView;
    return first ?: self;
}

- (NSInteger)previewRotation
{
    return [self rotationOwner]->totalRotation;
}

- (NSDictionary<NSNumber *, NSNumber *> *)previewPageRotations
{
    MyPDFKitView *owner = [self rotationOwner];
    return owner->pageRotations.count ? [owner->pageRotations copy] : @{};
}

// Turning pages closes a pinned popup that lies on one of them or shows one of them, and one whose
// page is not known (#81).
static BOOL TSLinkPreviewTouchesPages(TSLinkPreviewView *popup, PDFPage *placePage, NSIndexSet *pages)
{
    if (!popup) return NO;
    PDFDocument *document = placePage.document;
    NSUInteger index = document ? [document indexForPage:placePage] : NSNotFound;
    if (index == NSNotFound || [pages containsIndex:index]) return YES;
    for (PDFPage *shown in [popup shownPages]) {
        NSUInteger shownIndex = shown.document == document ? [document indexForPage:shown] : NSNotFound;
        if (shownIndex == NSNotFound || [pages containsIndex:shownIndex]) return YES;
    }
    return NO;
}

static NSInteger TSQuarterTurns(NSInteger degrees)
{
    return ((degrees % 360) + 360) % 360;
}

// The turn the user gave the page at index, beyond the one in the PDF.
- (NSInteger)userRotationOfPageAtIndex:(NSUInteger)index
{
    MyPDFKitView *owner = [self rotationOwner];
    return TSQuarterTurns(owner->totalRotation + [owner->pageRotations[@(index)] integerValue]);
}

- (BOOL)turnsPages
{
    MyPDFKitView *owner = [self rotationOwner];
    return owner->totalRotation != 0 || owner->pageRotations.count > 0;
}

// A new PDF, as after typesetting, gets the turns again; pages beyond its end keep theirs for
// when they come back. The content measured for Fit to Content Width is in page coordinates and
// holds for any turn.
- (void)turnPagesOfNewDocument
{
    PDFDocument *document = [self document];
    for (NSUInteger i = 0; i < document.pageCount; i++) {
        NSInteger turn = [self userRotationOfPageAtIndex:i];
        if (turn) {
            PDFPage *page = [document pageAtIndex:i];
            page.rotation = page.rotation + turn;
        }
    }
    // The other part already shows the new PDF; it lays the turned pages out too. The caller
    // lays out this part.
    MyPDFKitView *second = (MyPDFKitView *)((TSPreviewWindow *)self.myPDFWindow).myPDFKitView2;
    if (second && second != self && second.document == document) [second layoutDocumentView];
}

// Sets the turns, turning each page by what changes for it.
- (void)setRotation:(NSInteger)rotation pages:(NSDictionary<NSNumber *, NSNumber *> *)pages
{
    MyPDFKitView *owner = [self rotationOwner];
    PDFDocument *document = [owner document];
    NSUInteger count = document.pageCount;
    NSMutableArray<NSNumber *> *before = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++)
        [before addObject:@([owner userRotationOfPageAtIndex:i])];
    owner->totalRotation = TSQuarterTurns(rotation);
    NSMutableDictionary<NSNumber *, NSNumber *> *kept = [NSMutableDictionary dictionary];
    [pages enumerateKeysAndObjectsUsingBlock:^(NSNumber *key, NSNumber *value, BOOL *stop) {
        if (![key isKindOfClass:[NSNumber class]] || ![value isKindOfClass:[NSNumber class]] || key.integerValue < 0) return;
        NSInteger turn = TSQuarterTurns(value.integerValue / 90 * 90);
        if (turn) kept[@(key.integerValue)] = @(turn);
    }];
    owner->pageRotations = kept;
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger change = [owner userRotationOfPageAtIndex:i] - before[i].integerValue;
        if (change) {
            PDFPage *page = [document pageAtIndex:i];
            page.rotation = page.rotation + change;
        }
    }
}

- (void)restorePreviewRotation:(NSInteger)rotation pages:(NSDictionary<NSNumber *, NSNumber *> *)pages
{
    if (rotation % 90 != 0) rotation = 0;
    [self setRotation:rotation pages:pages];
    [self layoutDocumentView];
    MyPDFKitView *second = (MyPDFKitView *)((TSPreviewWindow *)self.myPDFWindow).myPDFKitView2;
    if (second && second != self && second.document == self.document) [second layoutDocumentView];
}

- (void)previewStateChanged
{
    // The window renews the document's state as well (TSPreviewWindow).
    [self.window invalidateRestorableState];
}

- (void)setFirstPageStyle: (NSInteger)theFirstPageStyle;
{
    firstPageStyle = theFirstPageStyle;
}

- (void)setResizeOption: (NSInteger)theResizeOption
{
    resizeOption = theResizeOption;
}


- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent
{
    return YES;
}

- (void) initializeDisplay
{
    double tempDelay;
    
    _editMode = NO;
    
    protectFind = NO;
    if (self.handlingLink || pinnedLinkPreview) [self doKillPopup];
    [self increaseTimerNumber];
    self.oneOffSearchString = NULL;
    self.PDFFlashFix = [SUD boolForKey: FlashFixKey];
    tempDelay = [SUD doubleForKey: FlashDelayKey];
    if (tempDelay < 0.0)
        tempDelay = 0.0;
    if (tempDelay > 2.0)
        tempDelay = 2.0;
    self.PDFFlashDelay = tempDelay;
   
    // changed by Terada (from this line): Remove snapshot overlays when reinitializing after an invalid PDF.
    [self.myHideView1 removeFromSuperview];
    [self.myHideView2 removeFromSuperview];
    self.myHideView1 = nil;
    self.myHideView2 = nil;
    // changed by Terada (until this line)
    
    self.oldUsed = NO;
    
//    self.skipLinks = NO;
    
    // A document holds its own state from when it was opened; see skipLinks.
    if (!self.myDocument)
        self.skipLinks = (! [SUD boolForKey: LinkPopupsKey]);
   // self.useAnnotationMenu = NO;
    
    
    // The initial Sierra beta had horrible scrolling, which the line below fixed
    // Apple fixed the bug in the second beta, but I kept the line through 3.73
    // I removed it in 3.74, but Sierra scrolling then became somewhat jerky. I think this is
    // a bug, and it may have crept back in 10.12.1. At any rate, DON"T REMOVE THE LINE
    [self setDisplayMode: kPDFDisplaySinglePage];
    
    [self.myPDFWindow setDelegate: self];
    [self observePreviewDrawerFind];
    [self setupAnnotationList];
    
	downOverLink = NO;
	
    // pageStyle = kPDFDisplaySinglePage;
    // [self setupPageStyle];
	drawMark = NO;
	showSync = NO;
	if ([SUD boolForKey:ShowSyncMarksKey])
		showSync = YES;
    if (self.myDocument.pdfSinglePage)
        pageStyle = kPDFDisplaySinglePage;
	else
        pageStyle = [SUD integerForKey: PdfPageStyleKey];
	firstPageStyle = [SUD integerForKey: PdfFirstPageStyleKey];
	resizeOption = [SUD integerForKey: PdfKitFitSizeKey];
	if ((resizeOption == NEW_PDF_FIT_TO_WIDTH) || (resizeOption == NEW_PDF_FIT_TO_HEIGHT))
		resizeOption = PDF_FIT_TO_WINDOW;


	// Display mode
	[self setupPageStyle];

	// Size Option
	[self setupMagnificationStyle];
	
	/*
	backColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:PdfPageBack_RKey]
		green: [SUD floatForKey:PdfPageBack_GKey] blue: [SUD floatForKey:PdfPageBack_BKey]
		alpha: 1];
	*/
    

}

- (void) setupPageStyle
{
    // Keep the resolved arrangement ready even in single-page modes, including
    // later switches made by PDFKit's own context menu.
    self.displaysAsBook = self.myDocument.previewDisplaysAsBook;
    self.displaysRTL = self.myDocument.previewDisplaysRTL;
    switch (pageStyle) {
        case PDF_SINGLE_PAGE_STYLE: [self setDisplayMode:kPDFDisplaySinglePage]; break;
        case PDF_TWO_PAGE_STYLE: [self setDisplayMode:kPDFDisplayTwoUp]; break;
        case PDF_MULTI_PAGE_STYLE: [self setDisplayMode:kPDFDisplaySinglePageContinuous]; break;
        case PDF_DOUBLE_MULTI_PAGE_STYLE: [self setDisplayMode:kPDFDisplayTwoUpContinuous]; break;
    }
    [self setDisplaysPageBreaks:pageStyle != PDF_SINGLE_PAGE_STYLE];
    [self previewStateChanged];
}

- (void) setupMagnificationStyle
{
	double	theMagnification;
	
		switch (resizeOption) {

		case NEW_PDF_ACTUAL_SIZE:	theMagnification = 1.0;
									[self setScaleFactor: theMagnification];
									// Setting the magnification made it fixed; Actual Size stays chosen.
									resizeOption = NEW_PDF_ACTUAL_SIZE;
									break;

		case NEW_PDF_FIT_TO_NONE:	theMagnification = [SUD floatForKey:PdfMagnificationKey];
									[self setScaleFactor: theMagnification];
									break;


		case NEW_PDF_FIT_TO_WIDTH:
		case NEW_PDF_FIT_TO_HEIGHT:
		case NEW_PDF_FIT_TO_WINDOW:	[self setAutoScales: YES];
									break;

		case NEW_PDF_FIT_TO_CONTENT_WIDTH:
									[self setAutoScales: NO];
									[self fitContentWidth];
									break;

		}
}

- (void) setupOutline
{
    // NSLog(@"setup outline");
    
	if (![SUD boolForKey: UseOutlineKey])
		return;
    
    
//	if (_outline)
//		[_outline release];
//	_outline = NULL;
	if (_outlineView != nil && self.outlineExpansion == nil)
		self.outlineExpansion = [[TSOutlineExpansion alloc] initWithOutlineView: _outlineView];
	self.outline = [[self document] outlineRoot];
	if (self.outline)
	{
//        NSLog(@"outline exists");
		// Remove text that says, "No outline."
//		[_noOutlineText removeFromSuperview];
//		_noOutlineText = NULL;

		// Force it to load up, opening again the entries that were open before.
		[self.outlineExpansion reloadOutline];
		[_outlineView display];
	}
	else
	{
//        NSLog(@"no outline");
        [self.outlineExpansion reloadOutline];
        [_outlineView display];
        
		// Remove outline view (leaving instead text that says, "No outline.").
//		[[_outlineView enclosingScrollView] removeFromSuperview];
//		_outlineView = NULL;
	}
}

- (void) notificationSetup;
{
    // This runs again for each PDF the first view shows and when the window is split;
    // observe each notification once (#14).
    for (NSNotificationName name in @[PDFViewPageChangedNotification, PDFViewScaleChangedNotification,
                                      NSViewBoundsDidChangeNotification, NSScrollViewWillStartLiveMagnifyNotification,
                                      NSScrollViewDidEndLiveMagnifyNotification, MagnificationChangedNotification,
                                      PreviewColorChangedNotification])
        [[NSNotificationCenter defaultCenter] removeObserver:self name:name object:nil];
    // [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(documentChanged:)
    //                                            name: PDFViewDocumentChangedNotification object: self];
    
	 [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(pageChanged:)
												 name: PDFViewPageChangedNotification object: self];
	[[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(scaleChanged:)
												 name: PDFViewScaleChangedNotification object: self];
// added by Terada (from this line)
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(previewZoomBoundsChanged:)
        name:NSViewBoundsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(previewLiveMagnify:)
        name:NSScrollViewWillStartLiveMagnifyNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(previewLiveMagnify:)
        name:NSScrollViewDidEndLiveMagnifyNotification object:nil];
// added by Terada (until this line)

    
    
	// Find notifications.
    /*
    [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(documentDidBeginDocumentFind:)
												 name: PDFDocumentDidBeginFindNotification object: NULL];
	[[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(documentDidEndPageFind:)
												 name: PDFDocumentDidEndPageFindNotification object: NULL];
   	[[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(documentDidEndDocumentFind:)
												 name: PDFDocumentDidEndFindNotification object: NULL];
  //  [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(documentDidFindMatch:)
  //                                               name: PDFDocumentDidFindMatchNotification object: NULL];
  //  [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(didMatchString:)
  //                                               name: PDFDocumentDidFindMatchNotification object: NULL];
     */
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(changeMagnification:)
												 name:MagnificationChangedNotification object:nil];


   
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(previewBackgroundChange:)
                                                 name:PreviewColorChangedNotification object:nil];
    /*
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(cancelPreviewBackgroundChange:)
                                                 name:CancelPreviewColorChangedNotification object:nil];
	*/
}

- (void) setup
{
    [self notificationSetup];
	
	// lines below were moved to toolbar setup to avoid "toolbar bug"
	// mouseMode = [SUD integerForKey: PdfKitMouseModeKey];
	// [[myDocument mousemodeMatrix] selectCellWithTag: mouseMode];
	
	[[[self.myDocument mousemodeMenu] itemWithTag: mouseMode] setState: NSControlStateValueOn];
	currentMouseMode = mouseMode;
	self.selRectTimer = nil;
	
	totalRotation = 0;
	
	[self initializeDisplay];
}

- (BOOL) doReleaseDocument
{
// This entire routine was protection for a bug in Tiger. So we can
//     bypass it
    
    return YES;
}

- (void) showWithPath: (NSString *)imagePath
{

    NSString *loadedChangeTime = nil;
    NSString *loadedSignature = TSExternalPDFState(imagePath, &loadedChangeTime);
    PDFDocument	*pdfDoc;
	NSData	*theData;

	// The PDF on display must survive an in-place overwrite of its file, as it is
	// checked against the file. If no snapshot can be made, load the file itself.
	pdfDoc = [self.myDocument externalPDFChecksAllowed] ? TSInitialPDFSnapshot(imagePath, loadedSignature) : nil;
	if (pdfDoc) {
	} else if ([self doReleaseDocument]) {
		pdfDoc = [[TSLivePDFDocument alloc] initWithURL: [NSURL fileURLWithPath: imagePath]];
		// [pdfDoc release];
	} else {
		theData = [NSData dataWithContentsOfURL: [NSURL fileURLWithPath: imagePath]];
		pdfDoc = [[TSLivePDFDocument alloc] initWithData: theData];
	}
	[self showDocument: pdfDoc path: imagePath signature: loadedSignature changeTime: loadedChangeTime];
}

// Show a PDF already read from the file at the path, in the file state given, for the first time.
- (void) showDocument: (PDFDocument *)pdfDoc path: (NSString *)imagePath signature: (NSString *)loadedSignature changeTime: (NSString *)loadedChangeTime
{
    PDFPage        *aPage;
    NSRect          visibleRect;
    
    
    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max) || (! [self.myDocument externalEditor]))
        NSDisableScreenUpdates();
	
	self.sourceFiles = nil;
	
	// For the next line, we initialize once, but then when reshowing, 
	// or even closing and opening the window, we keep the previous value
	
	mouseMode = [SUD integerForKey: PdfKitMouseModeKey];
	
	[self setDocument: pdfDoc];
    
    
    
    [self shareDocumentWithSecondView];
    [self.myDocument notePDFLoadedAtPath:imagePath signature:loadedSignature changeTime:loadedChangeTime];
	[self setup];
	totalPages = [[self document] pageCount];
	[totalPage setIntegerValue:totalPages];
    [stotalPage setIntegerValue:totalPages];
	[totalPage1 setIntegerValue:totalPages];
	[totalPage display];
    [stotalPage display];
	[totalPage1 display];
    
    
    if (self.myDocument.numberingCorrection == 0)
        {
            [currentPage0 setIntegerValue: 1];
            [scurrentPage setIntegerValue: 1];
            [currentPage1 setIntegerValue: 1];
        }
     else
        {
            [currentPage0 setStringValue: @"1#"];
            [scurrentPage setStringValue: @"1#"];
            [currentPage1 setStringValue: @"1#"];
        }
     [currentPage0 display];
     [scurrentPage display];
     [currentPage1 display];
    
	[[self document] setDelegate: self];
    
    // either set page 
    
    [self setupOutline];
    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max) || ( ! [self.myDocument externalEditor]))
        NSEnableScreenUpdates();
	
   
    [self.myPDFWindow makeKeyAndOrderFront: self];
	if ([SUD boolForKey:PreviewDrawerOpenKey])
		[self toggleDrawer: self];
   
    
    aPage = [[self document] pageAtIndex: 0];
    [self goToPage: aPage];
    
     visibleRect = [[self documentView] bounds];
// changed by Terada (from this line)
      visibleRect.origin.x = NSMidX(visibleRect) - 5;
     visibleRect.origin.y = self.documentView.isFlipped ? NSMinY(visibleRect) : NSMaxY(visibleRect) - 10;
// changed by Terada (until this line)
    // visibleRect.origin.x = 0;
    // visibleRect.origin.y = 0;
     visibleRect.size.width = 10;
     visibleRect.size.height = 10;
    [[self documentView] scrollRectToVisible: visibleRect];
    
//    NSLog(@"This is page routine.");
     
    
    
    
    
    

}

- (void) showForSecond;
{
    
    
	// totalRotation = 0;
	self.sourceFiles = nil;
	
	if (mouseMode == 0)
		mouseMode = currentMouseMode = [SUD integerForKey: PdfKitMouseModeKey];
	totalPages = [[self document] pageCount];
	[self notificationSetup];
	[self initializeDisplay];
    
}

// The code below is a crucial routine used to fix the "flash after typesetting" bug in High Sierra and beyond.
// The idea of the fix is to add an extra transparent view on top of the PDFView just before switching to the
// new version of the pdf document. This transparent view then shows an Image of the old contents of the PDFView.
// While the PDFView switches to the new document, there are flashes, but they are not visible to the user because
// the extra view hides them. After a second, the new view is removed and the new contents underneath appear to the
// user without a flash.
//
// So a key step is to obtain and Image containing the contents of the PDFView before the switch. Several methods
// are possible, including a call to write to data a PDF representation of these contents, But these alternate
// versions don't work well; for instance, the imaging of the PDF representation doesn't match the original image.
// What is needed is a bitmap of the image, but standard ways to obtain this bitmap didn't seem to work.
//
// Then I found the code below, which works beautifully. This code comes from stackoverflow, specifically
//
// https://stackoverflow.com/questions/11948241/cocoa-how-to-render-view-to-image
//
// The basic code was provided by "Remizorrr", who actual name is hidden, in August of 2012.
//
// In July of 2013, Darren Wheatley edited the code to work with multiple monitors. The routine below is his
// version of the code.
//
// Note that if the image fails in multiple monitor situations or other obscure situations, new methods can be
// supplied, and only this one routine needs to be rewritten.
//
// September 6, 2019: I had to replace the routine below, which worked beautifully, because it created a memory leak.
// Today I finally read the createCGImage:fromRect: documentation; I hadn't read it earlier because I just copied this routine from the web
// Note that cgim if a Core Graphics image object, not a Cocoa object; the documentation says "you are responsible for releasing the
// returned image when you no longer need it". Documentation elsewhere says that this is done using CGImageRelease, even when using ARC.
// Hence the revised code below, which has no memory leak.
// (Michael Ledoux)

- (NSImage *) screenCacheImageForView:(NSView*)aView
{
    
    NSRect originRect = [aView convertRect:[aView bounds] toView:[[aView window] contentView]];
    
    NSArray *screens = [NSScreen screens];
    NSScreen *primaryScreen = [screens objectAtIndex:0];
    
    NSRect rect1 = originRect;
    rect1.origin.y = 0;
    rect1.origin.x += [aView window].frame.origin.x;
    rect1.origin.y = primaryScreen.frame.size.height - [aView window].frame.origin.y - originRect.origin.y - originRect.size.height;

    
    CGImageRef cgimg = CGWindowListCreateImage(rect1,
                                               kCGWindowListOptionIncludingWindow,
                                               (CGWindowID)[[aView window] windowNumber],
                                               kCGWindowImageDefault);
    NSImage *myImage =  [[NSImage alloc] initWithCGImage:cgimg size:[aView bounds].size];
    CGImageRelease(cgimg);
    return myImage;
    
    
    
}




// This file contains code for all myPDFKitView objects. In particular, if a window is split, then both portions use this code.
// However, reShowWithPath below only runs for the top view, and reShowForSecond below only runs for the bottom view.
//
// The code below contains a fix for the "flash after typesetting" bug in High Sierra and beyond. The fix consists of adding a
// transparent HideView on top of the PDFView. This view then shows an image of the old pdf before typesetting for one second,
// while the view underneath flashes and then shows the new typeset version (but is invisible to the user). Then the HideView
// is removed, revealing the new pdfFile
//
// Notice there are two instance variables for HideView1, on the top, and for HideView2, on the bottom. But actually the code
// running for the top view of a split view will only set and use HideView1, and the code for the bottom view of a split view
// will only set and use HideView2. In particular, the routines to remove HideView1 and HideView2 cannot be combined into just
// one routine since only one variable will be known when the code runs.

/*
- (void) reShowWithPathOld: (NSString *)imagePath
{
    
    
	PDFDocument	        *pdfDoc, *oldDoc;
	PDFPage		        *aPage;
	NSInteger			theindex, oldindex;
	BOOL		        needsInitialization;
	NSInteger			i, amount, newAmount;
	PDFPage		        *myPage;
	NSData		        *theData;
    NSRect              sizeRect;
    BOOL                visibleRectExists;


 	// A note below explains dangers of NSDisableScreenUpdates
    // but these dangers don't apply to Intel on recent systems.
    // Experiments show that in single page mode, "disableFlushWindow"
    // adds a flash showing the initial page before switching to the
    // current page. NSDisableScreenUpdates fixes that.
    
    
//	 [[self window] disableFlushWindow];
    
    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max) || (! [self.myDocument externalEditor]))
        NSDisableScreenUpdates();

	[self cleanupMarquee: YES];
	
	if (self.sourceFiles != nil) {
//		[self.sourceFiles release];
		self.sourceFiles = nil;
	}
	if ([self document] == nil)
		needsInitialization = YES;
	else
		needsInitialization = NO;
	
	// NSRect visibleRect = [[self documentView] visibleRect];
    
    NSRect visibleRect = [[[self documentView] enclosingScrollView] documentVisibleRect];
    
//    double a, b, c, d;
//    a = visibleRect.origin.x; b = visibleRect.origin.y; c = visibleRect.size.height; d = visibleRect.size.width;
//    if ((a * a < 0.5) && (b * b < 0.5) && (c * c < 0.5) && (d * d < 0.5))
      if ((visibleRect.origin.x == 0) && (visibleRect.origin.y == 0) && (visibleRect.size.height == 0) && (visibleRect.size.height == 0))
        visibleRectExists = NO;
    else
        visibleRectExists = YES;
    
      
    // NSLog(@"1: OriginX = %f, OriginY = %f, Size.height = %f, Size.width = %f", visibleRect.origin.x, visibleRect.origin.y, visibleRect.size.height, visibleRect.size.width);
    
	NSRect fullRect = [[self documentView] bounds];
	
	drawMark = NO;
	aPage = [self currentPage];
	theindex = [[self document] indexForPage: aPage];
	oldindex = theindex;
	theindex++;
	if ([[self document] isFinding])
		[[self document] cancelFindString];
	if (_searchResults != NULL) {
		[_searchResults removeAllObjects];
		[_searchTable reloadData];
//		[_searchResults release];
		_searchResults = NULL;
	}
    
   if ((atLeastHighSierra) && self.PDFFlashFix && (self.myHideView1 == nil))
// if ((atLeastHighSierra) && self.PDFFlashFix && (self.myHideView1 == nil) && ((pageStyle == PDF_MULTI_PAGE_STYLE) || (pageStyle == PDF_DOUBLE_MULTI_PAGE_STYLE)))
    {
        NSView *myView;
        
        // NSView *myView = [[self documentView] enclosingScrollView];
        // NSView *myView = [[self window] contentView];
        
        NSImage *myImage;
      

        
    // First method
        
 //      switch (myChoice)
 //       {
 //   case 0:
        
 //       data = [myView dataWithPDFInsideRect:[myView frame]];
 //       myImage = [[NSImage alloc] initWithData:data];
 //       break;
        
    // Alternate method, creates some blur
        
 //    case 1:
        
 //      myRep = [myView bitmapImageRepForCachingDisplayInRect: [myView bounds]];
 //       [myView cacheDisplayInRect: [myView bounds] toBitmapImageRep: myRep];
 //      mySize = [myView bounds].size;
 //       imgSize = NSMakeSize( mySize.width, mySize.height );
 //      myImage = [[NSImage alloc]initWithSize:imgSize];
 //      [myImage addRepresentation:myRep];
 //      break;
        
        
    // Alternate method, has giant memory leak
        
 //   default:
        
 //       myImage = [self screenCacheImageForView: myView];
 //       break;
 //   }
 
     if (atLeastMojave)
     {
         myView = [[self window] contentView];
         myImage = [self screenCacheImageForView: myView];
     }

    else
    {
        myView = [[self documentView] enclosingScrollView];
        myImage = [self screenCacheImageForView: myView];
    }

 //     else
 //     {
 //         myView = [[self documentView] enclosingScrollView];
 //         myRep = [myView bitmapImageRepForCachingDisplayInRect: [myView bounds]];
 //         [myView cacheDisplayInRect: [myView bounds] toBitmapImageRep: myRep];
 //         mySize = [myView bounds].size;
 //         imgSize = NSMakeSize( mySize.width, mySize.height );
 //         myImage = [[NSImage alloc]initWithSize:imgSize];
 //         [myImage addRepresentation:myRep];
//     }
 
        
        sizeRect = [myView bounds];
       
        self.myHideView1 = [[HideView alloc] initWithFrame: sizeRect];
        [self.myHideView1 setSizeRect: sizeRect];
        self.myHideView1.originalImage = myImage;
        
        [myView addSubview: self.myHideView1];
   }

	if ([self doReleaseDocument]) {
		// NSLog(@"texshop release");
		pdfDoc = [[TSLivePDFDocument alloc] initWithURL: [NSURL fileURLWithPath: imagePath]];
		[self setDocument: pdfDoc];
		// [pdfDoc release];
	} else {
		oldDoc = [self document];
		theData = [NSData dataWithContentsOfURL: [NSURL fileURLWithPath: imagePath]];
		pdfDoc = [[TSLivePDFDocument alloc] initWithData: theData];
		// pdfDoc = [[TSLivePDFDocument alloc] initWithData: theData];
		[self setDocument: pdfDoc];
		if (oldDoc != NULL) {
			[oldDoc setDelegate: NULL];
//			[oldDoc release];
		}
	}

	[[self document] setDelegate: self];
	totalPages = [[self document] pageCount];
	[totalPage setIntegerValue:totalPages];
    [stotalPage setIntegerValue:totalPages];
	[totalPage1 setIntegerValue:totalPages];
	[totalPage display];
    [stotalPage display];
	[totalPage1 display];
	if (theindex > totalPages)
		theindex = totalPages;
	theindex--;
	if (needsInitialization)
		[self setup];
	if ([self turnsPages]) {
	    [self turnPagesOfNewDocument];
	    [self layoutDocumentView];
	}
	[self setupOutline];
		
	// WARNING: The next 9 lines of code are very fragile. Initially I used
	// NSDisableScreenUpdates until I discovered that this call is only in 10.4.3 and above
	// and works on Intel but not on PowerPC.
	// In the code below, you'd think that goToPage should be inside the disableFlushWindow,
	// but it doesn't seem to work there. If changes are made, be sure to test on
	// Intel and on PowerPC.
	 
    aPage = [[self document] pageAtIndex: theindex];
    [self goToPage: aPage];
    
   
    NSRect newFullRect = [[self documentView] bounds];
    NSInteger difference = newFullRect.size.height - fullRect.size.height;
    
    
 //   The fix below was required because otherwise the pages scrolled slightly with each
 //   typesetting. Yusuke Terada has discovered that the bug was apparently fixed in amountrecent Yosemite
 //   release, so the "fix" has been removed. Only time will tell ...
    
    
	visibleRect.origin.y = visibleRect.origin.y + difference ;
    
    //comment this out in August, 2021
   //  visibleRect.origin.y = visibleRect.origin.y  - 1;
    
//  The line below is an attempt to fix the slight displacement after typesetting. The idea behind the fix is that
//  documentation claims the scrolling is just enough to display the visible rect. So we make it very thin so the stuff at the bottom doesn't
//  cause problems. This seems to work (at first glance!). 8/8/2021; Koch
    visibleRect.size.height = 3;
//    NSLog(@"The value is %@", @(difference - 1));
    if ((visibleRect.size.width > 0.5) && (visibleRect.origin.y > 0.5))
    {
        [[self documentView] scrollRectToVisible: visibleRect];
   // NSLog(@"2: New OriginX = %f, OriginY = %f, Size.height = %f, Size.width = %f", visibleRect.origin.x, visibleRect.origin.y, visibleRect.size.height, visibleRect.size.width);
    }
    else if (! visibleRectExists)
    {
        aPage = [[self document] pageAtIndex: 0];
       [self goToPage: aPage];
       visibleRect = [[self documentView] bounds];
        visibleRect.origin.x = visibleRect.size.width / 2.0;
       visibleRect.origin.y = visibleRect.size.height;
        // visibleRect.origin.x = 0;
        // visibleRect.origin.y = 0;
        visibleRect.size.width = 10;
        visibleRect.size.height = 10;
       [[self documentView] scrollRectToVisible: visibleRect];
       //  NSLog(@"Should be at top");
    }
    else
    {
       //  NSLog(@"Fell through");
       //  NSLog(@"The index is %d", theindex);
        visibleRect.origin.x = 0;
        visibleRect.origin.y = 0;
        visibleRect.size.width = 10;
        visibleRect.size.height = 10;
       [[self documentView] scrollRectToVisible: visibleRect];

    }
    
    
//    NSLog(@"The index is %d", theindex);
//    [currentPage setIntegerValue:theindex];
//    [currentPage display];
//   [self pageChanged: nil];
    
    
 

//   The test just below seems to show that we need to adjust by -1, and then
//   the visible rect ends up in the correct spot. Perhaps this is the width of the
//   line around the rectange (?)
    
//    NSNumber *myNumber = [NSNumber numberWithInteger: visibleRect.origin.y];
   // NSLog([myNumber stringValue]);
//    myNumber = [NSNumber numberWithInteger: visibleRect.size.height];
   // NSLog([myNumber stringValue]);
//
//   NSInteger difference = -1;
    
//    NSRect  modifiedVisibleRect = NSInsetRect(visibleRect, 1, 1);
 //   if (NSIsEmptyRect(modifiedVisibleRect))
 //       modifiedVisibleRect = visibleRect;
    
//	visibleRect.origin.y = visibleRect.origin.y + difference;
//	[[self documentView] scrollRectToVisible: visibleRect];
    
//    [self scrollRectToVisible: modifiedVisibleRect];

	//[[self window] enableFlushWindow];
//    [self display];
    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max) || ( ! [self.myDocument externalEditor]))
        NSEnableScreenUpdates();
    
    
//	[self display]; //this is needed outside disableFlushWindow when the user does not bring the window forward
 
if ((atLeastHighSierra) && (self.PDFFlashFix))
// if ((atLeastHighSierra) && self.PDFFlashFix && ((pageStyle == PDF_MULTI_PAGE_STYLE) || (pageStyle == PDF_DOUBLE_MULTI_PAGE_STYLE)))
    {
            [NSTimer scheduledTimerWithTimeInterval:self.PDFFlashDelay
                                              target:self
                                           selector:@selector(removeHideView1:)
                                            userInfo:Nil
                                             repeats:NO];
     }

}
*/


/* THE ROUTINE BELOW WAS USED THROUGH VERSION 5.28; the key feature of this code was to remove small creeps each time
 the document was typeset. A bug was fixed in 5.30, creating a new "reShowWithPath", but it failed in all modes with fixed magnification.
 So I reverted to the routine below in these other modes.
 */

/*
- (void) reShowWithPath: (NSString *)imagePath
{
    
    PDFDocument            *pdfDoc, *oldDoc;
    PDFPage                *aPage, *fixingPage;
    NSInteger            theindex, fixingindex;
    BOOL                needsInitialization;
    NSInteger            i, amount, newAmount;
    PDFPage                *myPage;
    NSData                *theData;
    NSRect              sizeRect;
    BOOL                visibleRectExists;

    
    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max) || (! [self.myDocument externalEditor]))
        NSDisableScreenUpdates();

    [self cleanupMarquee: YES];
    
    if (self.sourceFiles != nil)
        self.sourceFiles = nil;
   
    if ([self document] == nil)
        needsInitialization = YES;
    else
        needsInitialization = NO;
    
    NSRect visibleRect = [[[self documentView] enclosingScrollView] documentVisibleRect];
    
      if ((visibleRect.origin.x == 0) && (visibleRect.origin.y == 0) && (visibleRect.size.height == 0) && (visibleRect.size.height == 0))
        visibleRectExists = NO;
    else
        visibleRectExists = YES;
    
    NSRect fullRect = [[self documentView] bounds];
    
    drawMark = NO;
    aPage = [self currentPage];
    theindex = [[self document] indexForPage: aPage];
    if ((self.displayMode == kPDFDisplaySinglePage) || (self.displayMode == kPDFDisplayTwoUp))
        theindex++; // mysteriously, this seems to fix the "jump to next page" problem in multiple and double multiple page modes
   
    if ([[self document] isFinding])
        [[self document] cancelFindString];
    if (_searchResults != NULL) {
        [_searchResults removeAllObjects];
        [_searchTable reloadData];
        _searchResults = NULL;
    }
    
   if ((atLeastHighSierra) && self.PDFFlashFix && (self.myHideView1 == nil))
    {
        NSView *myView;
        
         NSImage *myImage;
      
        if (atLeastMojave)
        {
            myView = [[self window] contentView];
            myImage = [self screenCacheImageForView: myView];
        }

        else
        {
            myView = [[self documentView] enclosingScrollView];
            myImage = [self screenCacheImageForView: myView];
        }
        
        sizeRect = [myView bounds];
       
        self.myHideView1 = [[HideView alloc] initWithFrame: sizeRect];
        [self.myHideView1 setSizeRect: sizeRect];
        self.myHideView1.originalImage = myImage;
        
        [myView addSubview: self.myHideView1];
   }

    if ([self doReleaseDocument]) {
        pdfDoc = [[TSLivePDFDocument alloc] initWithURL: [NSURL fileURLWithPath: imagePath]];
        [self setDocument: pdfDoc];
   } else {
        oldDoc = [self document];
        theData = [NSData dataWithContentsOfURL: [NSURL fileURLWithPath: imagePath]];
        pdfDoc = [[TSLivePDFDocument alloc] initWithData: theData];
        [self setDocument: pdfDoc];
        if (oldDoc != NULL) {
            [oldDoc setDelegate: NULL];
        }
    }

    [[self document] setDelegate: self];
    totalPages = [[self document] pageCount];
    [totalPage setIntegerValue:totalPages];
    [stotalPage setIntegerValue:totalPages];
    [totalPage1 setIntegerValue:totalPages];
    [totalPage display];
    [stotalPage display];
    [totalPage1 display];
    if (theindex > totalPages)
        theindex = totalPages;
    theindex--;
    if (needsInitialization)
        [self setup];
    if ([self turnsPages]) {
        [self turnPagesOfNewDocument];
        [self layoutDocumentView];
    }
    [self setupOutline];
        
    // WARNING: The next 9 lines of code are very fragile. Initially I used
    // NSDisableScreenUpdates until I discovered that this call is only in 10.4.3 and above
    // and works on Intel but not on PowerPC.
    // In the code below, you'd think that goToPage should be inside the disableFlushWindow,
    // but it doesn't seem to work there. If changes are made, be sure to test on
    // Intel and on PowerPC.
     
    aPage = [[self document] pageAtIndex: theindex];
    
    
    if ((self.displayMode == kPDFDisplaySinglePage) || (self.displayMode == kPDFDisplayTwoUp))
        [self goToPage: aPage];
    
     NSRect newFullRect = [[self documentView] bounds];
     NSInteger difference = newFullRect.size.height - fullRect.size.height;
     
     
     //   The fix below was required because otherwise the pages scrolled slightly with each
     //   typesetting. Yusuke Terada has discovered that the bug was apparently fixed in amountrecent Yosemite
     //   release, so the "fix" has been removed. Only time will tell ...
     
  
       visibleRect.origin.y = visibleRect.origin.y + difference ;
       
       visibleRect.size.height = 3;
       if ((visibleRect.size.width > 0.5) && (visibleRect.origin.y > 0.5))
       {
           
           [[self documentView] scrollRectToVisible: visibleRect];
           
           // fixingPage = [self currentPage];
           // fixingindex = [[self document] indexForPage: fixingPage];
           // [self fixPageChanges: fixingindex];
           
       }
       else if (! visibleRectExists)
       {
           aPage = [[self document] pageAtIndex: 0];
           [self goToPage: aPage];
           visibleRect = [[self documentView] bounds];
           visibleRect.origin.x = visibleRect.size.width / 2.0;
           visibleRect.origin.y = visibleRect.size.height;
           visibleRect.size.width = 10;
           visibleRect.size.height = 10;
           [[self documentView] scrollRectToVisible: visibleRect];
       }
       else
       {
           visibleRect.origin.x = 0;
           visibleRect.origin.y = 0;
           visibleRect.size.width = 10;
           visibleRect.size.height = 10;
           [[self documentView] scrollRectToVisible: visibleRect];
       }
   
 
    
    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max) || ( ! [self.myDocument externalEditor]))
        NSEnableScreenUpdates();
    
    
if ((atLeastHighSierra) && (self.PDFFlashFix))
    {
            [NSTimer scheduledTimerWithTimeInterval:self.PDFFlashDelay
                                              target:self
                                           selector:@selector(removeHideView1:)
                                            userInfo:Nil
                                             repeats:NO];
     }

}
*/



/*
In March, 2024, an important bug surfaced in the previous routine. The routine below contains a fix. The basic idea of the earlier
 routine was to calculate a precise visible region for the pdf just before replacing it with a new typeset version. After the
 replacement, "scrollRectToVisible" took us back to the appropriate place. Note that if a document had a table of contents, and was
 typeset after killing aux files, then the new version would temporarily have no table of contents, and we would not return to the
 original location. This small problem was acceptable.
 
 But there was another more important problem. If the old visible rect is near the end of the document and  sufficiently many
 pages are removed, then the old visible rect may be past the end of the new version of the pdf file. I believe that in old versions
 of macOS, the routine "scrollrectToVisible" adjusted for this, But certainly in Sonoma and perhaps earlier systems, the adjustment
 is unpleasant. The pdf jumps to its starting page, but if in "fit-to-window" mode it also changes magnification to 1 (i.e., 100%).
 Moreover, the resulting page number on the pdf toolbar is a large negative number!
 
 The fix works as follows. Before switching from the old pdf to the new typeset version, we remember the numberofpages in
 the old pdf, and the index of the current page. Then we switch to the new pdf. We "scrollrectToVisible" provided the
 index of the old current page is small enough to be the index of some page in the new pdf. Note that the visibleRect might not
 be entirely inside the current pdf, but that does not matter.
 
 If, however, the old current page is not longer a possible page in the new version of the pdf, we instead go to the last page of the
 current pdf.
 
 Experiments show that this solves all problems, including the problem of negative page numbers. Those negative page numbers would
 be reported to the routine "pageChanged". But to be absolutely safe, if a negative page number or an impossibly large page number
 is reported to "pageChanged", we change it to "1". This only affects the display on the toolbar, not the actual operation of the program.

 */

/*
 More fundamental discussion: There are two key routines to display the pdf output. The routine "showWithPath" is called
 when TeXShop first opens a source document. It's job is to initialize and then display the associated pdf file. The
 routine "reShowWithPath" is called each time TeXShop typesets. It's job is to replace the old pdf data with the new
 pdf data in the preview window, and then scroll so nothing seems to change except the revised TeX output.
 
 However, there are two tricky special cases. The first occurs if a new source is created, or if a source file is opened
 which has not been typeset so there is no associated pdf file. In that case, "showWithPath" is never called. When the
 user typesets, "reShowWithPath" is called. To in this case it must initialize the PdfView, load the data, and display
 the file. It should not scroll because there is no previous scroll position selected by the user. Instead it should
 display the start of the pdf file.
 
 The second tricky case occurred when the user closed the preview window. Since this window is part of the NSDocument object
 associated with the source file, the window is not removed from memory. It disappears from the screen, but its scroll
 position and configuration are still known. Up to TeXShop 6.00 RC2, reShowWithPath displayed the start of the pdf file
 if the window remained closed until typesetting finished. Now the window keeps its place, as after any other typeset
 run, and Command-1 shows a closed window again without reading the pdf file when it has not changed, so it also keeps
 its pinned popups (#70). previewClosed still keeps external reloads from reading the pdf file while the window is closed.
 
 We handle the first case with a boolean value attached to the preview window: noPdfFile.
 If noPdfFile = YES, then there was no pdf file when the document was opened and so reShowWithPath must initialize
 the PdfView. It also sets noPdfFile --> NO so this doesn't happen with further typesetting.
 */



// PDFView's setDocument: replaces the document's rendering properties without
// synchronization, while PDFKit draws the pages of a displayed document on
// background queues; a concurrent read can then crash. The second view holds
// the document only while the preview is split. Then give it the document
// before this view scrolls and draws it; the caller's later setDocument: finds
// the same document and does nothing.
- (void)shareDocumentWithSecondView
{
    PDFView *second = self.myDocument.myPDFKitView2;
    if (second && second != self && self.myDocument.pdfKitWindow.windowIsSplit)
        [second setDocument:[self document]];
}

// External reloads supply one validated, immutable PDF snapshot.
- (void)reShowWithPath:(NSString *)imagePath
{
    NSString *loadedChangeTime = nil;
    NSString *loadedSignature = TSExternalPDFState(imagePath, &loadedChangeTime);
    PDFDocument *pdfDoc = [self.myDocument externalPDFChecksAllowed] ? TSInitialPDFSnapshot(imagePath, loadedSignature) : nil;
    // If no snapshot can be made, load the file itself.
    if (!pdfDoc && [self doReleaseDocument])
        pdfDoc = [[TSLivePDFDocument alloc] initWithURL:[NSURL fileURLWithPath:imagePath]];
    else if (!pdfDoc)
        pdfDoc = [[TSLivePDFDocument alloc] initWithData:[NSData dataWithContentsOfFile:imagePath]];
    [self reShowWithDocument:pdfDoc];
    [self.myDocument notePDFLoadedAtPath:imagePath signature:loadedSignature changeTime:loadedChangeTime];
}

- (void)reShowWithDocument:(PDFDocument *)pdfDoc
{
    
    PDFDocument            *oldDoc;
    PDFPage                *aPage;
    NSInteger            theindex;
    NSInteger           theindexold, totalpagesold;
    BOOL                needsInitialization;
    NSRect              sizeRect;
    BOOL                visibleRectExists;
    
    // self.PDFFlashFix = NO;
    
    // A Preview that was closed keeps its place, as after any other typeset run (#70).
    if (self.myPDFWindow.noPdfFile)
    {
        
        if ([[self document] isFinding])
            [[self document] cancelFindString];
        if (_searchResults != NULL) {
            [_searchResults removeAllObjects];
            [_searchTable reloadData];
            _searchResults = NULL;
        }
        
        oldDoc = self.document;
        [self setDocument:pdfDoc];
        if (oldDoc != pdfDoc) oldDoc.delegate = nil;
        // As for any PDF shown: the part hears when the PDF is unlocked with its password (#55).
        [[self document] setDelegate: self];
        [self shareDocumentWithSecondView];

        totalPages = [[self document] pageCount];
        [totalPage setIntegerValue:totalPages];
        [stotalPage setIntegerValue:totalPages];
        [totalPage1 setIntegerValue:totalPages];
        [totalPage display];
        [stotalPage display];
        [totalPage1 display];
     
        if (self.myDocument.numberingCorrection == 0)
            {
                [currentPage0 setIntegerValue: 1];
                [scurrentPage setIntegerValue: 1];
                [currentPage1 setIntegerValue: 1];
            }
         else
            {
                [currentPage0 setStringValue: @"1#"];
                [scurrentPage setStringValue: @"1#"];
                [currentPage1 setStringValue: @"1#"];
            }
         [currentPage0 display];
         [scurrentPage display];
         [currentPage1 display];
         
        
        if (self.sourceFiles != nil)
            self.sourceFiles = nil;
        
        if (self.myPDFWindow.noPdfFile)
            [self setup];
        
        self.myPDFWindow.noPdfFile = NO;
        self.myPDFWindow.previewClosed = NO;

        // The drawer's outline is rebuilt from the new PDF, as on every other load. Its
        // entries for the old PDF lead nowhere (#59).
        [self setupOutline];
        [self searchDrawerAgain];

        aPage = [[self document] pageAtIndex: 0];
        [self goToPage: aPage];
        // The page may not change, so mark its entry in the new outline here.
        [self showActivePartInOutline];

        return;
        
    }
    


    
    
    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max) || (! [self.myDocument externalEditor]))
        NSDisableScreenUpdates();

    [self cleanupMarquee: YES];
    
    if (self.sourceFiles != nil)
        self.sourceFiles = nil;
   
    if ([self document] == nil)
        needsInitialization = YES;
    else
        needsInitialization = NO;
    
    // Document-view coordinates can move when later pages are added or removed.
    // Preserve the visible point in page coordinates, as external reloads do.
    TSExternalPDFPosition viewport = TSExternalPDFCapture(self);
    NSRect visibleRect = [[[self documentView] enclosingScrollView] documentVisibleRect];
    
    if ((visibleRect.origin.x == 0) && (visibleRect.origin.y == 0) && (visibleRect.size.height == 0) && (visibleRect.size.width == 0))
        visibleRectExists = NO;
    else
        visibleRectExists = YES;
    
     
    NSRect fullRect = [[self documentView] bounds];
    
    drawMark = NO;
    totalpagesold = [[self document] pageCount];
    aPage = [self currentPage];
    theindexold = [[self document] indexForPage: aPage];
    theindex = theindexold;
    
//    if ((self.displayMode == kPDFDisplaySinglePage) || (self.displayMode == kPDFDisplayTwoUp))
 //       theindex++; // mysteriously, this seems to fix the "jump to next page" problem in multiple and double multiple page modes
   
    if ([[self document] isFinding])
        [[self document] cancelFindString];
    if (_searchResults != NULL) {
        [_searchResults removeAllObjects];
        [_searchTable reloadData];
        _searchResults = NULL;
    }
    
   // A closed Preview shows nothing on the screen to cover the reload with; its picture of the
   // screen would cover the PDF for a moment once the window is shown (#70).
   if ((atLeastHighSierra) && self.PDFFlashFix && (self.myHideView1 == nil) && [[self window] isVisible])
    {
        NSView *myView;
        
         NSImage *myImage;
      
        if (atLeastMojave)
        {
            myView = [[self window] contentView];
            myImage = [self screenCacheImageForView: myView];
        }

        else
        {
            myView = [[self documentView] enclosingScrollView];
            myImage = [self screenCacheImageForView: myView];
        }
        
        sizeRect = [myView bounds];
       
        self.myHideView1 = [[HideView alloc] initWithFrame: sizeRect];
        [self.myHideView1 setSizeRect: sizeRect];
        self.myHideView1.originalImage = myImage;
        
        [myView addSubview: self.myHideView1];
   }

    oldDoc = self.document;
    [self setDocument:pdfDoc];
    if (oldDoc != pdfDoc) oldDoc.delegate = nil;
    [self shareDocumentWithSecondView];
    
  

    [[self document] setDelegate: self];
    totalPages = [[self document] pageCount];
    [totalPage setIntegerValue:totalPages];
    [stotalPage setIntegerValue:totalPages];
    [totalPage1 setIntegerValue:totalPages];
    [totalPage display];
    [stotalPage display];
    [totalPage1 display];
    
    if (theindex >  (totalPages - 1))
        theindex = totalPages - 1;
    
    
    if (needsInitialization)
        [self setup];
    if ([self turnsPages]) {
        [self turnPagesOfNewDocument];
        [self layoutDocumentView];
    }
    [self setupOutline];
    [self searchDrawerAgain];
        
    // WARNING: The next 9 lines of code are very fragile. Initially I used
    // NSDisableScreenUpdates until I discovered that this call is only in 10.4.3 and above
    // and works on Intel but not on PowerPC.
    // In the code below, you'd think that goToPage should be inside the disableFlushWindow,
    // but it doesn't seem to work there. If changes are made, be sure to test on
    // Intel and on PowerPC.
     
    
    
    if ((self.displayMode == kPDFDisplaySinglePage) || (self.displayMode == kPDFDisplayTwoUp))
    {
        aPage = [[self document] pageAtIndex: theindex];
        [self goToPage: aPage];
    }
    
  

     NSRect newFullRect = [[self documentView] bounds];
     NSInteger difference = newFullRect.size.height - fullRect.size.height;
     
     
     //   The fix below was required because otherwise the pages scrolled slightly with each
     //   typesetting. Yusuke Terada has discovered that the bug was apparently fixed in amountrecent Yosemite
     //   release, so the "fix" has been removed. Only time will tell ...
     
  
       visibleRect.origin.y = visibleRect.origin.y + difference ;
       
     //  visibleRect.size.height = 3; fix by Martin Hairer <martin.hairer@epfl.ch>
     //  if ((visibleRect.size.width > 0.5) && (visibleRect.origin.y > 0.5)) // && ((totalpagesold <= totalPages) || (theindexold < totalPages)))
       
    if (visibleRectExists && ((totalpagesold <= totalPages) || (theindexold < totalPages)))
       {
           
          // NSLog(@"visibleRect exists and regular scroll to visible");
           if (viewport.valid && viewport.pageIndex < self.document.pageCount)
               TSExternalPDFRestore(self, viewport);
           else
               [[self documentView] scrollRectToVisible: visibleRect];
           
       }
    
        else if (! visibleRectExists)
            
        {
           // This was the original fix covering everything else, rather than just
           // no visibleRect. Then we found a better fix, given just below.
           // The case "no visibleRect" seems to never occur. We keep this code just in case.
           
            
          // NSLog(@"no visible rect");
          // NSLog(@"Got here");
          // NSLog(@"the factor is %f", self.scaleFactor);
          //  self.scaleFactor = theScale;
          //  self.displayMode = theMode;
           
        }
    
        else
            
        {
            // NSLog(@"new option");
            
            aPage = [[self document] pageAtIndex: theindex];
            [self goToPage: aPage];
            
        }
    
    
   
    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max) || ( ! [self.myDocument externalEditor]))
        NSEnableScreenUpdates();
    
    
if ((atLeastHighSierra) && (self.PDFFlashFix))
    {
            [NSTimer scheduledTimerWithTimeInterval:self.PDFFlashDelay
                                              target:self
                                           selector:@selector(removeHideView1:)
                                            userInfo:Nil
                                             repeats:NO];
     }

}


- (void)saveLocation
{
    splitPlace = TSPreviewPaneCapture(self);
}

- (void)saveLocationAt:(TSPreviewPanePlace)place
{
    splitPlace = place;
}

- (void)restoreLocation
{
    TSPreviewPaneRestore(self, splitPlace);
}


- (void)removeHideView1: (NSTimer *) theTimer
{
    if (self.myHideView1) {
                [self.myHideView1 removeFromSuperview];
                self.myHideView1 = nil;
                }
}


- (void)removeHideView2: (NSTimer *) theTimer
{
    if (self.myHideView2) {
        [self.myHideView2 removeFromSuperview];
        self.myHideView2 = nil;
    }
}


- (NSInteger)index
{
    PDFPage		*aPage;
	NSInteger	theindex;
    
    aPage = [self currentPage];
	theindex = [[self document] indexForPage: aPage];
    return theindex;
}

- (void)moveSplitToCorrectSpot:(NSInteger)index;
{
    PDFPage		*aPage;
    
    aPage = [[self document] pageAtIndex: index];
    [self goToPage: aPage];
    
}

- (void)prepareSecond
{	PDFPage		*aPage;
	
	[self cleanupMarquee: YES];
	
	if ([self document] == nil)
		secondNeedsInitialization = YES;
	else
		secondNeedsInitialization = NO;
	
	
    secondViewport = TSExternalPDFCapture(self);
	secondVisibleRect = [[self documentView] visibleRect];
	secondFullRect = [[self documentView] bounds];
	
	
	drawMark = NO;
	aPage = [self currentPage];
	secondTheIndex = [[self document] indexForPage: aPage];
	secondTheIndex++;
	
	/*
	 if ([[self document] isFinding])
	 [[self document] cancelFindString];
	 if (_searchResults != NULL) {
	 [_searchResults removeAllObjects];
	 [_searchTable reloadData];
	 [_searchResults release];
	 _searchResults = NULL;
	 }
	*/ 
}	 

- (void) reShowForSecond
{
	PDFPage	*aPage;
    NSView  *myView;
    NSImage *myImage2;
    NSRect  sizeRect;

if ((atLeastHighSierra) && (! atLeastMojave) && (self.myDocument.pdfKitWindow.windowIsSplit) && (self.PDFFlashFix) && (self.myHideView2 == nil))
    {
 
        myView = [[self documentView] enclosingScrollView];
        myImage2 = [self screenCacheImageForView: myView];
        sizeRect = [myView  frame];
    
        self.myHideView2 = [[HideView alloc] initWithFrame: sizeRect];
        [self.myHideView2 setSizeRect: sizeRect];
        self.myHideView2.originalImage = myImage2;
        [myView addSubview: self.myHideView2];
     }

    
    
    if (floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max)
    {
        [[self window] disableFlushWindow];
    }
	totalPages = [[self document] pageCount];
    
	if (secondTheIndex > totalPages)
		secondTheIndex = totalPages;
	secondTheIndex--;
 

	if (secondNeedsInitialization)
		[self initializeDisplay];
	
	
	// WARNING: The next 9 lines of code are very fragile. Initially I used
	// NSDisableScreenUpdates until I discovered that this call is only in 10.4.3 and above
	// and works on Intel but not on PowerPC.
	// In the code below, you'd think that goToPage should be inside the disableFlushWindow,
	// but it doesn't seem to work there. If changes are made, be sure to test on
	// Intel and on PowerPC.
	
	if (self.sourceFiles != nil) {
//		[self.sourceFiles release];
		self.sourceFiles = nil;
	}
	aPage = [[self document] pageAtIndex: secondTheIndex];
	[self goToPage: aPage];
	
	NSRect newFullRect = [[self documentView] bounds];
	NSInteger difference = newFullRect.size.height - secondFullRect.size.height;
	secondVisibleRect.origin.y = secondVisibleRect.origin.y + difference;
	
	// [self display];
    if (secondViewport.valid && secondViewport.pageIndex < self.document.pageCount)
        TSExternalPDFRestore(self, secondViewport);
    else
        [[self documentView] scrollRectToVisible: secondVisibleRect];
    if (floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max)
        [[self window] enableFlushWindow];
    //[[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow:1]];
    [self display]; //this is needed outside disableFlushWindow when the user does not bring the window forward
    // The outline may have been rebuilt while this part showed another page; when this part
    // is in use, its entry is marked now that its page is back (#59).
    if (self.myPDFWindow.activeView == self)
        [self showActivePartInOutline];


if ((atLeastHighSierra) && (! atLeastMojave) && (self.myDocument.pdfKitWindow.windowIsSplit) && (self.PDFFlashFix))
    {
        
         [NSTimer scheduledTimerWithTimeInterval:self.PDFFlashDelay
                                         target:self
                                       selector:@selector(removeHideView2:)
                                       userInfo:Nil
                                        repeats:NO];
    }


}

// Preview › Rotate Page turns the page whose number the toolbar shows, with the page beside it
// in two-page display; Rotate All Page Views turns every page (#81). The parts of a split window and
// the other view of Switch Views show the same pages, turned the same way.
- (NSIndexSet *)pagesTurnedWithCurrentPage
{
    PDFDocument *document = [self document];
    PDFPage *page = self.currentPage;
    NSUInteger index = page ? [document indexForPage:page] : NSNotFound;
    if (index == NSNotFound || index >= document.pageCount) return nil;
    NSMutableIndexSet *pages = [NSMutableIndexSet indexSetWithIndex:index];
    PDFDisplayMode mode = self.displayMode;
    if (mode == kPDFDisplayTwoUp || mode == kPDFDisplayTwoUpContinuous) {
        // The rows hold pages 0-1, 2-3, ..., and with a cover (book) page 0 alone, then 1-2, 3-4, ...:
        // the pairs Open Combined Spreads joins.
        NSUInteger first = NSNotFound, second = NSNotFound;
        TSSpreadCombinePagesOfPair(TSSpreadCombinePairOfPage(index, self.displaysAsBook), document.pageCount, self.displaysAsBook, &first, &second);
        if (first != NSNotFound) [pages addIndex:first];
        if (second != NSNotFound) [pages addIndex:second];
    }
    return pages;
}

- (void)rotatePagesClockwise:(BOOL)clockwise onlyCurrent:(BOOL)onlyCurrent
{
    PDFDocument *document = [self document];
    if (!document.pageCount || document.isLocked) return;
    NSIndexSet *turned = onlyCurrent ? [self pagesTurnedWithCurrentPage] : [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, document.pageCount)];
    if (!turned.count) return;
    NSInteger turn = clockwise ? 90 : -90;
    MyPDFKitView *owner = [self rotationOwner];
    NSMutableDictionary<NSNumber *, NSNumber *> *pageTurns = [owner->pageRotations mutableCopy] ?: [NSMutableDictionary dictionary];
    NSInteger all = owner->totalRotation;
    if (onlyCurrent)
        [turned enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
            pageTurns[@(index)] = @(TSQuarterTurns([pageTurns[@(index)] integerValue] + turn));
        }];
    else
        all += turn;
    [self turnPagesTo:all pages:pageTurns
           actionName:onlyCurrent ? NSLocalizedString(@"Rotate Page View", @"Undo action: Rotate Page View Clockwise or Counterclockwise")
                                  : NSLocalizedString(@"Rotate All Page Views", @"Undo action: Rotate All Page Views Clockwise or Counterclockwise")];
}

// The undo history of the turns, kept with the first part, which keeps the turns.
- (NSUndoManager *)rotationUndoManager
{
    MyPDFKitView *owner = [self rotationOwner];
    if (!owner->rotationUndoManager) owner->rotationUndoManager = [[NSUndoManager alloc] init];
    return owner->rotationUndoManager;
}

// Gives the pages the turns: a turn of all pages, and the turns of single pages on top of it.
// Turning the pages, and undoing or redoing a turn, come here; Undo then brings back the turns
// as they were.
- (void)turnPagesTo:(NSInteger)all pages:(NSDictionary<NSNumber *, NSNumber *> *)pageTurns actionName:(NSString *)actionName
{
    PDFDocument *document = [self document];
    if (!document.pageCount || document.isLocked) return;
    MyPDFKitView *owner = [self rotationOwner];
    NSInteger allBefore = owner->totalRotation;
    NSDictionary<NSNumber *, NSNumber *> *pagesBefore = [owner->pageRotations copy] ?: @{};
    NSMutableIndexSet *turned = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < document.pageCount; i++)
        if (TSQuarterTurns(all + [pageTurns[@(i)] integerValue]) != TSQuarterTurns(allBefore + [pagesBefore[@(i)] integerValue]))
            [turned addIndex:i];
    if (!turned.count) return;
    NSUndoManager *undo = [self rotationUndoManager];
    [undo registerUndoWithTarget:owner handler:^(MyPDFKitView *target) {
        [target turnPagesTo:allBefore pages:pagesBefore actionName:actionName];
    }];
    [undo setActionName:actionName];
    TSPreviewWindow *window = (TSPreviewWindow *)self.myPDFWindow;

    // The parts that show the pages: the first, and the second of a split window.
    NSMutableArray<MyPDFKitView *> *parts = [NSMutableArray arrayWithObject:owner];
    MyPDFKitView *second = (MyPDFKitView *)window.myPDFKitView2;
    if (second && second != owner && second.document == document && window.windowIsSplit)
        [parts addObject:second];
    if (![parts containsObject:self]) [parts addObject:self];

    // Each part keeps its current page in view: the point of that page nearest the middle of
    // the part stays in the middle.
    NSMutableArray<NSValue *> *places = [NSMutableArray array], *middles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *began = [NSMutableArray array];
    for (MyPDFKitView *part in parts) {
        [part cleanupMarqueeKeepingPinnedLinkPreview];
        if (part.handlingLink) [part killTransientLinkPreview];
        // The part not under a toolbar or a bar.
        NSRect visible = [part convertRect:part.bounds toView:nil];
        NSClipView *clip = part.documentView.enclosingScrollView.contentView;
        NSRect area = TSContentVisibleArea(part);
        if (clip && !NSIsEmptyRect(area)) visible = [clip convertRect:area toView:nil];
        NSPoint middle = NSMakePoint(NSMidX(visible), NSMidY(visible));
        TSPreviewPanePlace place = {0};
        PDFPage *page = part.currentPage;
        if (page) {
            NSPoint point = [part convertPoint:[part convertPoint:middle fromView:nil] toPage:page];
            NSRect bounds = [page boundsForBox:part.displayBox];
            point.x = MIN(MAX(point.x, NSMinX(bounds)), NSMaxX(bounds));
            point.y = MIN(MAX(point.y, NSMinY(bounds)), NSMaxY(bounds));
            place.valid = YES;
            place.pageIndex = [document indexForPage:page];
            place.pagePoint = point;
        }
        [places addObject:[NSValue valueWithBytes:&place objCType:@encode(TSPreviewPanePlace)]];
        [middles addObject:[NSValue valueWithPoint:middle]];
        // A pinned popup that lies on a page that turns, or shows one as it was, goes; the others
        // stay at their place on their page.
        BOOL keeping = [part beginKeepingPinnedLinkPreviewOnPage];
        if ([part hasPinnedLinkPreview] && TSLinkPreviewTouchesPages(part->pinnedLinkPreview, [part pinnedLinkPreviewPlacePage], turned))
            [part closePinnedLinkPreview];
        [began addObject:@(keeping)];
    }
    // So does the popup kept by the other view of Switch Views.
    [owner closeOtherViewPinnedLinkPreviewOnPages:turned];
    if (second && second != owner) [second closeOtherViewPinnedLinkPreviewOnPages:turned];

    [owner setRotation:all pages:pageTurns];

    for (NSUInteger i = 0; i < parts.count; i++) {
        MyPDFKitView *part = parts[i];
        [part layoutDocumentView];
        // Turned pages have other widths.
        [part fitContentWidth];
        // Fit to Content Width has set the place sideways; the page shown keeps its place down.
        BOOL fitsWidth = part->resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH;
        NSClipView *clip = part.documentView.enclosingScrollView.contentView;
        CGFloat sideways = NSMinX(clip.bounds);
        TSPreviewPanePlace place;
        [places[i] getValue:&place];
        NSPoint middle = middles[i].pointValue;
        TSPreviewPaneRestoreToPoint(part, place, &middle);
        if (fitsWidth && clip && fabs(NSMinX(clip.bounds) - sideways) > 0.01)
            TSPreviewScrollHorizontally(part.documentView.enclosingScrollView, sideways);
        [part endKeepingPinnedLinkPreviewOnPage:began[i].boolValue];
        [part scaleChanged:nil];
    }
    // The order of the annotations on a turned page is another one.
    if (document != nil)
        [NSNotificationCenter.defaultCenter postNotificationName:TSAnnotationsDidChangeNotification object:document];
    [self previewStateChanged];
}

// Undo and Redo of the turns and of the annotations while the Preview has the focus; Undo and
// Redo in the source stay with its text.
- (void)undo:(id)sender
{
    [self undoOrRedo:NO];
}

- (void)redo:(id)sender
{
    [self undoOrRedo:YES];
}

// The annotations are not changed while a typeset run may replace the PDF, or while the user is
// asked about them or saves them.
- (BOOL)mayUndoOrRedo:(BOOL)redo
{
    NSUndoManager *undo = [self rotationUndoManager];
    // A PDF no part shows any more, after a typeset run or a reload: Undo and Redo of its
    // annotations leave the history.
    NSMutableArray<PDFDocument *> *shown = [NSMutableArray array];
    for (PDFView *part in @[self, (PDFView *)self.myDocument.myPDFKitView ?: self, (PDFView *)self.myDocument.myPDFKitView2 ?: self]) {
        // Not while an annotation is being dragged: the drag becomes one action when it ends.
        if ([part isKindOfClass:[MyPDFKitView class]] && [(MyPDFKitView *)part annotationDragUnderway])
            return NO;
        if (part.document)
            [shown addObject:part.document];
    }
    TSAnnotationHistoryForgetAllBut(undo, shown);
    if (!(redo ? undo.canRedo : undo.canUndo))
        return NO;
    return !TSAnnotationHistoryIsNext(undo, redo) || TSAnnotationEditingAllowed(self.document);
}

- (void)undoOrRedo:(BOOL)redo
{
    // Text still being written for an annotation is the last change: it goes in first.
    [self.myDocument keepPendingAnnotationText];
    if (![self mayUndoOrRedo:redo]) {
        NSBeep();
        return;
    }
    NSUndoManager *undo = [self rotationUndoManager];
    TSAnnotationHistorySetActingView(self);
    if (redo)
        [undo redo];
    else
        [undo undo];
    TSAnnotationHistorySetActingView(nil);
    [self.myDocument annotationTextMayHaveChanged];
}

// Rotate All Page Views Clockwise and Counterclockwise.
- (void) rotateClockwise:sender
{
	[self rotatePagesClockwise:YES onlyCurrent:NO];
}

- (void) rotateCounterclockwise:sender
{
	[self rotatePagesClockwise:NO onlyCurrent:NO];
}

// Rotate Page View Clockwise and Counterclockwise.
- (void) rotatePageClockwise:sender
{
	[self rotatePagesClockwise:YES onlyCurrent:YES];
}

- (void) rotatePageCounterclockwise:sender
{
	[self rotatePagesClockwise:NO onlyCurrent:YES];
}

// Back and Forward go to another place: the pinned popup of this part stays on its page (#35).
- (void) goBack:sender
{
	BOOL moves = [self canGoBack];
	if (moves)
		[self keepPinnedLinkPreviewThroughMove];
	if  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))
		[self cleanupMarqueeKeepingPinnedLinkPreview];
	[super goBack:sender];
	// The place noted before the move comes back where it was, not lower by the band (#78).
	if (moves)
		TSPreviewHistoryPlaceToTop(self);
}

- (void) goForward: sender
{
	BOOL moves = [self canGoForward];
	if (moves)
		[self keepPinnedLinkPreviewThroughMove];
	if  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))
		[self cleanupMarqueeKeepingPinnedLinkPreview];
	[super goForward:sender];
	// The place noted before the move comes back where it was, not lower by the band (#78).
	if (moves)
		TSPreviewHistoryPlaceToTop(self);
}

// added by Terada (from this line)
- (void)previewZoomBoundsChanged:(NSNotification *)notification
{
    if (notification.object != self.documentView.enclosingScrollView.contentView) return;
    // Scrolling, zooming and a new layout move the place kept for the next launch (#71).
    [self previewStateChanged];
    if (scaleMag != lround(self.scaleFactor * 100.0))
        [self scaleChanged:nil];
}

- (void)previewLiveMagnify:(NSNotification *)notification
{
    if (notification.object != self.documentView.enclosingScrollView) return;
    self.autoScales = NO;
    resizeOption = NEW_PDF_FIT_TO_NONE;
    [self scaleChanged:nil];
}
// added by Terada (until this line)
- (void) scaleChanged: (NSNotification *) notification
{
	CGFloat	theScale;
	NSInteger		magsize;
	
   //  NSLog(@"scaleChange");
    
	theScale = [self scaleFactor];
// changed by Terada (from this line)
	magsize = lround(theScale * 100.0);
// changed by Terada (until this line)
	scaleMag = magsize;
	if ([self isPartInUse]) {
		[myScale setIntegerValue:magsize];
        [smyScale setIntegerValue:magsize];
		[myScale1 setIntegerValue:magsize];
		[myScale display];
		}
}

// The magnification fields are shared by both parts and show the part in use: the part clicked
// last, or the first part before either was (#101).
- (BOOL)isPartInUse
{
	MyPDFKitView *active = (MyPDFKitView *)self.myPDFWindow.activeView;
	if ([active isKindOfClass:[MyPDFKitView class]] && active.window == self.window)
		return active == self;
	return self == [self.myDocument topView];
}




- (void) pageChanged: (NSNotification *) notification
{
    PDFPage            *aPage;
    NSInteger          pageNumber;
    
    if (notification.object == self)
        [self centreContentRowLater];
    
    if (notification.object != self.myPDFWindow.activeView)
        return;
    
    aPage = [self currentPage];
    pageNumber = [[self document] indexForPage: aPage];
    
    // the following fixes a bug that no longer occurs, but
    // does no harm
    if ((pageNumber > 1000000) || (pageNumber < 0))
        pageNumber = 1;
    
    [self makePageChanges: pageNumber];
}


- (void) didUnlock
{
//    NSLog(@"did unlock called");
    [self setupOutline];
}

// PDFKit asks for the password of a locked PDF in its own field and unlocks the PDF there.
// Only then can the pages be counted and the PDF's own settings be read (#55).
- (void)documentDidUnlock:(NSNotification *)notification
{
    PDFDocument *document = notification.object;
    if (document != [self document])
        return;
    [self adoptUnlockedDocument];
    // A Preview split before the password was typed shows the PDF in both parts.
    for (MyPDFKitView *part in @[self.myDocument.myPDFKitView ?: self, self.myDocument.myPDFKitView2 ?: self])
        if (part != self && [part document] == document)
            [part adoptUnlockedDocument];
    [self.myDocument updatePreviewLayoutControls];
    [totalPage setIntegerValue:totalPages];
    [stotalPage setIntegerValue:totalPages];
    [totalPage1 setIntegerValue:totalPages];
    [(self.myDocument.myPDFKitView ?: self) searchDrawerAgain];
    // The outline is read first, so that the entry for the page can be marked in it (#59).
    [self setupOutline];
    PDFView *activePart = self.myPDFWindow.activeView ?: self;
    if ([activePart currentPage])
        [self makePageChanges: [document indexForPage: [activePart currentPage]]];
}

- (void)adoptUnlockedDocument
{
    totalPages = [[self document] pageCount];
    if (self.myDocument) {
        self.displaysAsBook = self.myDocument.previewDisplaysAsBook;
        self.displaysRTL = self.myDocument.previewDisplaysRTL;
    }
    if (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH)
        [self fitContentWidth];
}

- (NSString *)romanStringValue: (NSInteger) n
{
    NSNumber    *aNumber;
    NSString    *romanString;
 
    /*
    switch (n) {
    case 1: return @"i"; break;
    case 2: return @"ii"; break;
    case 3: return @"iii"; break;
    case 4: return @"iv"; break;
    case 5: return @"v"; break;
    case 6: return @"vi"; break;
    case 7: return @"vii"; break;
    case 8: return @"viii"; break;
    case 9: return @"ix"; break;
    case 10: return @"x"; break;
    case 11: return @"xi"; break;
    case 12: return @"xii"; break;
    case 13: return @"xiii"; break;
    case 14: return @"xiv"; break;
    case 15: return @"xv"; break;
    }
   
  
    switch (n) {
    case 1: return @"I"; break;
    case 2: return @"II"; break;
    case 3: return @"III"; break;
    case 4: return @"IV"; break;
    case 5: return @"V"; break;
    case 6: return @"VI"; break;
    case 7: return @"VII"; break;
    case 8: return @"VIII"; break;
    case 9: return @"IX"; break;
    case 10: return @"X"; break;
    case 11: return @"XI"; break;
    case 12: return @"XII"; break;
    case 13: return @"XIII"; break;
    case 14: return @"XIV"; break;
    case 15: return @"XV"; break;
    }
   */
    
    aNumber = [NSNumber numberWithInteger: n];
    romanString = [aNumber stringValue];
    romanString = [romanString stringByAppendingString:@"#"];
    return romanString;
    
     
    
// ---------------------------------
    
    
    NSString *theRomanString = @"";
    NSInteger theNumber = n;
    NSInteger i;
    
    
    /*
     // NSLog(@"the page is %d", n);
     
     switch (theNumber) {
     
     case 1: return @"i"; break;
     case 2: return @"ii"; break;
     case 3: return @"iii"; break;
     case 4: return @"iv"; break;
     case 5: return @"v"; break;
     default: return @"0"; break;
     }
     return @"0";
     */
    
    if (theNumber < 1)
        return @"0";
    if (theNumber > 8000)
        return @"0";
    
    /*
     
     See https://www.appypie.com/roman-numerals-swift.
     By Aasif Khan | December 28, 2021 5:50 pm
     
     */
    
    theNumber = 7;
    
    NSInteger decimals[13] = {1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1};
    //   NSString  *numerals[13] = @[@"m", @"cm", @"d", @"cd", @"c", @"xc", @"l", @"xl", @"x",  @"ix", @"v", @"iv", @"i"];
    NSString *numerals[13] = {@"M", @"CM", @"D", @"CD", @"C", @"XC", @"L", @"XL", @"X", @"IX", @"V", @"IV", @"I"};
    
    
    
    while (theNumber > 0)
    {
       
        if (theNumber >= decimals[i])
        {
           // NSLog(@"the number is %d", theNumber);
            theNumber = theNumber - decimals[i];
            theRomanString = [theRomanString stringByAppendingString: numerals[i]];
         //   if (theNumber == 0)
         //       return theRomanString;
        }
    }
     return theRomanString;
}



- (void) fixPageChanges: (NSInteger) pageNumber
{
    [self displayPageChange: pageNumber];
    
    /*
    NSUInteger        newPageIndex;
    
    newPageIndex = pageNumber + 1;
    [currentPage0 setIntegerValue:newPageIndex];
    [scurrentPage setIntegerValue:newPageIndex];
    [currentPage1 setIntegerValue:newPageIndex];
    [currentPage0 display];
    [scurrentPage display];
    [currentPage1 display];
    */
}

// the next is currently unused because I don't think it necessary to revise the total page count
- (void) displayTotalPage: (NSInteger)totalPageCount;
{
    NSInteger revisedCount;
    
    revisedCount = totalPageCount - self.myDocument.numberingCorrection;
    if (revisedCount < 0)
        revisedCount = 0;
    
    [totalPage setIntegerValue:revisedCount];
    [stotalPage setIntegerValue:revisedCount];
    [totalPage1 setIntegerValue:revisedCount];
    [totalPage display];
    [stotalPage display];
    [totalPage1 display];

}

- (void) displayPageChange: (NSInteger)pageNumber
{
    NSInteger      newPageIndex;
    NSInteger       newValue;
    NSString        *romanStringValue;
    
    newPageIndex = pageNumber + 1;
    newValue = newPageIndex - self.myDocument.numberingCorrection;
    
    if (newValue <= 0)
    {
        romanStringValue = [self romanStringValue: newPageIndex];
    }
    
     // [currentPage0 setIntegerValue:newPageIndex];
    // [scurrentPage setIntegerValue:newPageIndex];
    // [currentPage1 setIntegerValue:newPageIndex];
    
    if (newValue > 0)
    {
        [currentPage0 setIntegerValue:newValue];
        [scurrentPage setIntegerValue:newValue];
        [currentPage1 setIntegerValue:newValue];
    }
    else
    {
        [currentPage0 setStringValue:romanStringValue];
        [scurrentPage setStringValue:romanStringValue];
        [currentPage1 setStringValue:romanStringValue];
    }
    
    [currentPage0 display];
    [scurrentPage display];
    [currentPage1 display];

}

- (void) makePageChanges: (NSInteger) pageNumber
{
    // NSInteger       newValue;
    // NSString        *romanStringValue;
    
    [self displayPageChange: pageNumber];
    
/*
    
    newPageIndex = pageNumber + 1;
    newValue = newPageIndex - self.myDocument.numberingCorrection;
    
    if (newValue <= 0)
    {
        romanStringValue = [self romanStringValue: newPageIndex];
    }
    
 	// [currentPage0 setIntegerValue:newPageIndex];
    // [scurrentPage setIntegerValue:newPageIndex];
	// [currentPage1 setIntegerValue:newPageIndex];
    
    if (newValue > 0)
    {
        [currentPage0 setIntegerValue:newValue];
        [scurrentPage setIntegerValue:newValue];
        [currentPage1 setIntegerValue:newValue];
    }
    else
    {
        [currentPage0 setStringValue:romanStringValue];
        [scurrentPage setStringValue:romanStringValue];
        [currentPage1 setStringValue:romanStringValue];
    }
    
    [currentPage0 display];
    [scurrentPage display];
    [currentPage1 display];
 */
    
    [self showPageInOutline: pageNumber];
}

// Marks the entry of the drawer's outline for the page of the part in use, for instance after
// the outline was rebuilt without a change of page (#59). The outline stays where it was
// scrolled to, as it does after typesetting.
- (void)showActivePartInOutline
{
    PDFView *activePart = self.myPDFWindow.activeView ?: self;
    PDFPage *page = [activePart currentPage];
    if (!page || [activePart document] != [self document])
        return;
    MyPDFKitView *firstView = (MyPDFKitView *)self.myPDFWindow.myPDFKitView;
    NSOutlineView *outlineView = _outlineView;
    if (outlineView == nil && [firstView isKindOfClass: [MyPDFKitView class]])
        outlineView = firstView->_outlineView;
    NSScrollView *scrollView = [outlineView enclosingScrollView];
    NSPoint origin = [[scrollView contentView] bounds].origin;
    [self showPageInOutline: [[self document] indexForPage: page]];
    if (scrollView && !NSEqualPoints([[scrollView contentView] bounds].origin, origin))
    {
        [[scrollView contentView] scrollToPoint: origin];
        [scrollView reflectScrolledClipView: [scrollView contentView]];
    }
}

// Selects the entry of the drawer's outline for the page.
- (void) showPageInOutline: (NSInteger) pageNumber
{
	NSInteger		numRows, i, newlySelectedRow;
	NSUInteger	    newPageIndex, newlySelectedPageIndex;
	NSIndexSet		*myIndexSet;
    PDFOutline      *outlineItem;
    
    // Only the first view of the Preview window is connected to the drawer, so the second
    // part of a split window shows its page there through the first view (#25).
    MyPDFKitView *firstView = (MyPDFKitView *)self.myPDFWindow.myPDFKitView;
    if (_outlineView == nil && firstView != self && [firstView isKindOfClass: [MyPDFKitView class]])
    {
        [firstView showPageInOutline: pageNumber];
        return;
    }
    
 	// Skip out if there is no outline.
//	if ([[self document] outlineRoot] == NULL)
//		return;
    if (! self.outline)
        return;
    
    // In Yosemite, a strange bug causes crashes in the code below.
    // The crashes are hard for me to produce; users report a crash, send
    // a tex document causing it, but I cannot reproduce the crash. Eventually
    // Leathart sent a document with a reproducible crash. His document is
    // divided into chapters and has illustrations. To crash:
    //    1) Introduce an error and typeset to the error
    //    2) Don't continue typesetting; instead fix the error
    //    3) Typeset to the end
    //    4) Typeset again.
    // At the second typeset, there is a crash on the indicated
    // crash line below. Testing shows that
    //    a) _outlineView is not nil
    //    b) numRows = 13
    //    c) crash occurs the first time through the loop
    // Consequently, to fix I do not run this routine at all
    
    if (_outlineView == nil)
        return;
    
 	// What is the new page number (zero-based).
    newPageIndex = pageNumber;

	// Walk outline view looking for best firstpage number match: the first entry that starts
	// on the page, or else the last entry that starts before it, so a page between two entries
	// belongs to the earlier one. No entry is selected for a page before the first one (#25).
	newlySelectedRow = -1;
	newlySelectedPageIndex = 0;
	numRows = [_outlineView numberOfRows];
    if (numRows <= 0)
        return;
    
	for (i = 0; i < numRows; i++)
	{
		// PDFOutline	*outlineItem;
		// Get the destination of the given row....
        // THE FOLLOWING CRASHES TEXSHOP
		outlineItem = (PDFOutline *)[_outlineView itemAtRow: i];
		PDFPage *itemPage = [[outlineItem destination] page];
		if (itemPage == nil)
			continue;
		NSUInteger itemPageIndex = [[self document] indexForPage: itemPage];
		if (itemPageIndex == NSNotFound || itemPageIndex > newPageIndex)
			continue;
		if (itemPageIndex == newPageIndex)
		{
			newlySelectedRow = i;
			newlySelectedPageIndex = itemPageIndex;
			break;
		}
		if (newlySelectedRow == -1 || itemPageIndex >= newlySelectedPageIndex)
		{
			newlySelectedRow = i;
			newlySelectedPageIndex = itemPageIndex;
		}
	}

	if (newlySelectedRow == -1)
	{
		[_outlineView deselectAll: nil];
		return;
	}
	// An entry that was clicked stays marked while the page belongs to it, also when an
	// earlier entry, such as its chapter, starts on the same page.
	NSInteger oldRow = [_outlineView selectedRow];
	if (oldRow >= 0 && oldRow != newlySelectedRow)
	{
		PDFPage *oldPage = [[(PDFOutline *)[_outlineView itemAtRow: oldRow] destination] page];
		if (oldPage != nil && [[self document] indexForPage: oldPage] == newlySelectedPageIndex)
			newlySelectedRow = oldRow;
	}
	myIndexSet = [NSIndexSet indexSetWithIndex: newlySelectedRow];
	// [_outlineView selectRow: newlySelectedRow byExtendingSelection: NO]; //this was deprecated, so
	[_outlineView selectRowIndexes: myIndexSet byExtendingSelection: NO];

	// Auto-scroll.
	[_outlineView scrollRowToVisible: newlySelectedRow];
    
}

- (double)magnification
{
// changed by Terada (from this line)
    return self.scaleFactor;
// changed by Terada (until this line)
}

// Zoom In and Zoom Out go to the next magnification of TSZoomSteps.h.
- (void)zoomIn: sender
{
	[self zoomToStep: TSZoomStep(self.scaleFactor * 100.0, 1, 20, PDF_MAX_SCALE)];
}

- (void)zoomOut: sender
{
	[self zoomToStep: TSZoomStep(self.scaleFactor * 100.0, -1, 20, PDF_MAX_SCALE)];
}

// At either end of the list the magnification stays, made fixed as any zoom makes it.
- (void)zoomToStep: (NSInteger)scale
{
	if (scale == NSNotFound)
		scale = MAX(20, MIN(lround(self.scaleFactor * 100.0), PDF_MAX_SCALE));
	scaleMag = scale;
	[myScale setIntegerValue:scale];
	[smyScale setIntegerValue:scale];
	[myScale1 setIntegerValue:scale];
	[self changeScale: self];
}


// Zoom to Content, or Zoom to Content Width (TSContentZoom.h), with the magnification
// set as Zoom In and Zoom Out set it.
- (void)zoomToContentWidthOnly:(BOOL)widthOnly
{
	[self cleanupMarqueeKeepingPinnedLinkPreview];
	TSContentZoom(self, widthOnly, ^CGFloat(CGFloat scale) {
		// Rounded down, so that the content stays within the view.
		NSInteger percent = MAX(20, MIN((NSInteger)floor(scale * 100.0 + 1e-6), PDF_MAX_SCALE));
		self->scaleMag = percent;
		[self->myScale setIntegerValue:percent];
		[self->smyScale setIntegerValue:percent];
		[self changeScale: self];
		return self.scaleFactor;
	});
	// A fixed magnification, as Zoom In sets, also when it did not change.
	resizeOption = NEW_PDF_FIT_TO_NONE;
}

- (void)zoomToContent:(id)sender
{
	[self zoomToContentWidthOnly:NO];
}

- (void)zoomToContentWidth:(id)sender
{
	[self zoomToContentWidthOnly:YES];
}

- (void) changeScale: sender
{
	NSInteger		scale;
	double	magSize;

	// Return in the toolbar field without typing in it leaves the magnification as it is (TSZoomSteps.h).
	if (!TSMagnificationFieldActionWasTyped(sender))
		return;
	
	// The magnification of the single window toolbar is connected to the first view; it sets
	// the part used last, as the arrows beside it do (#101).
	if (sender != nil && sender == smyScale) {
		MyPDFKitView *part = (MyPDFKitView *)self.myPDFWindow.activeView;
		if ([part isKindOfClass:[MyPDFKitView class]] && part != self && part.window == self.window) {
			[part changeScale: sender];
			return;
		}
	}

	// A pinned popup stays, growing and shrinking with the page it is on (#35).
	[self cleanupMarqueeKeepingPinnedLinkPreview];

	if (sender == myScale1) {
		[myScale setIntegerValue:[myScale1 integerValue]];
		scaleMag = [myScale1 integerValue];
		}
    else if (sender == smyScale) {
        [myScale setIntegerValue:[smyScale integerValue]];
		scaleMag = [smyScale integerValue];
        }
	scale = [myScale integerValue];
	if (scale < 20) {
		scale = 20;
		scaleMag = scale;
		[myScale setIntegerValue:scale];
        [smyScale setIntegerValue: scale];
		[myScale1 setIntegerValue:scale];
		[myScale display];
		}
	if (scale > PDF_MAX_SCALE) {
		scale = PDF_MAX_SCALE;
		scaleMag = scale;
		[myScale setIntegerValue:scale];
        [smyScale setIntegerValue:scale];
		[myScale1 setIntegerValue:scale];
		[myScale display];
		}
	if ((sender == myScale) || (sender == myScale1))
		[[self window] makeFirstResponder: myScale];
	// From the number checked above, not read back from the field, whose text may be "2,000".
	magSize = scale / 100.0;
	// PDFKit keeps fitting the window when the magnification set is the one it has.
	[self setAutoScales: NO];
	[self setScaleFactor: magSize];
	// A magnification chosen in the field, with the stepper, Zoom In or Zoom Out is fixed, also
	// when it is the one Fit to Content Width had set.
	resizeOption = NEW_PDF_FIT_TO_NONE;
	if (sender == myScale1) {
		[NSApp endSheet: [self.myDocument magnificationPanel]];
	}

/*
	// mitsu 1.29b
	// uncheck menu item Preview=>Magnification
	NSMenu *previewMenu = [[[NSApp mainMenu] itemWithTitle:
						NSLocalizedString(@"Preview", @"Preview")] submenu];
	NSMenu *menu = [[previewMenu itemWithTitle:
				NSLocalizedString(@"Magnification", @"Magnification")] submenu];
	[[menu itemWithTag: resizeOption] setState: NSControlStateValueOff];
	if (magSize == 1.0)
		resizeOption = NEW_PDF_ACTUAL_SIZE;
	else
		resizeOption = NEW_PDF_FIT_TO_NONE;
	// uncheck menu item Preview=>Magnification
	[[menu itemWithTag: resizeOption] setState: NSControlStateValueOn];
	// end mitsu 1.29
*/
}

// The arrows beside a magnification zoom as Zoom In and Zoom Out do. They are connected to the
// first part of a window or to the window; they act on the part used last, as the menus do.
- (void) doStepper: sender
{
	NSInteger		direction = TSZoomStepperDirection(sender);
	MyPDFKitView	*part = (MyPDFKitView *)self.myPDFWindow.activeView;

	if (! [part isKindOfClass:[MyPDFKitView class]] || part.window != self.window)
		part = self;
	if (direction > 0)
		[part zoomIn: sender];
	else if (direction < 0)
		[part zoomOut: sender];
}
/*
{
	if (sender == myStepper)
		[myScale setIntegerValue:[myStepper integerValue]];
	else
		[myScale setIntegerValue:[myStepper1 integerValue]];
	scaleMag = [myScale integerValue];
	[self changeScale: self];
}
*/


// On macOS 27, single and double page display moves to a page corner whenever
// the page changes: Option or Command with the Up and Down arrows, Space, Home,
// End, the page number field, SyncTeX and Find. Keep the horizontal position, as
// continuous display and earlier systems do. PDFKit's own keys call these methods.
- (void)keepHorizontalPositionDuring:(void (NS_NOESCAPE ^)(void))navigation
{
    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    BOOL keep = NO;
    if (@available(macOS 27.0, *))
        keep = (self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp) &&
            self.document.pageCount && clip && !NSIsEmptyRect(clip.bounds);
    CGFloat x = NSMinX(clip.bounds);
    navigation();
    if (keep)
        TSPreviewScrollHorizontally(self.documentView.enclosingScrollView, x);
    // A change of the size in the same turn of the event loop does not bring its text back (#53).
    TSPreviewPlaceChosenByProgram(self);
}

// The top of a page as it is shown, in the coordinates of the page: on a page turned a quarter
// or half way round it is another side of the page.
- (NSPoint)shownTopOfPage:(PDFPage *)page
{
    NSRect shown = [self convertRect:TSPageBoxEffectiveBounds(page, self.displayBox) fromPage:page];
    return [self convertPoint:NSMakePoint(NSMidX(shown), NSMaxY(shown)) toPage:page];
}

// The top of the page that a page turn went to shows below the toolbar (#78).
- (void)revealCurrentPageBelowToolbar
{
    PDFPage *page = self.currentPage;
    if (page)
        TSPreviewRevealBelowToolbar(self, page, [self shownTopOfPage:page]);
}

- (void)goToPage:(PDFPage *)page
{
    [self keepHorizontalPositionDuring:^{ [super goToPage:page]; }];
    // The top of the page shows below the toolbar (#78).
    if (page)
        TSPreviewRevealBelowToolbar(self, page, [self shownTopOfPage:page]);
}

// Fit to Content Width: going to a place, as the drawer and links do, PDFKit also scrolls
// sideways, to put the place at the left edge. The content goes back to its place sideways,
// so that the margins stay in view (#62).
- (void)keepContentWidthPlaceDuring:(void (NS_NOESCAPE ^)(void))navigation
{
    navigation();
    if (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH && !_fittingContentWidth)
        TSContentPlaceSideways(self);
    // A change of the size in the same turn of the event loop, as when Split Window with Link
    // widens a narrow part, does not bring its text back (#53).
    TSPreviewPlaceChosenByProgram(self);
}

- (void)goToDestination:(PDFDestination *)destination
{
    [self keepContentWidthPlaceDuring:^{ [super goToDestination:destination]; }];
    // The target of a link or an outline entry shows below the toolbar (#78), moved into the box
    // shown (Preview › Page Box). Each side of the screen is taken by itself, on the page of the
    // destination: a height given goes right below the band; a coordinate the destination leaves
    // out keeps the place PDFKit chose, and only the top of the box, if it is under the band,
    // comes below it.
    PDFPage *page = destination.page;
    if (!page || page.document != self.document) return;
    NSPoint point = destination.point;
    BOOL hasX = isfinite(point.x) && fabs(point.x) < kPDFDestinationUnspecifiedValue / 2;
    BOOL hasY = isfinite(point.y) && fabs(point.y) < kPDFDestinationUnspecifiedValue / 2;
    // On a page turned a quarter way round, x of the page runs down the screen.
    BOOL quarter = ((page.rotation % 360 + 360) % 360 / 90) % 2 == 1;
    BOOL hasVertical = quarter ? hasX : hasY, hasHorizontal = quarter ? hasY : hasX;
    NSRect box = TSPageBoxEffectiveBounds(page, self.displayBox);
    NSPoint top = [self shownTopOfPage:page];
    NSPoint target = TSPageBoxPointInBox(NSMakePoint(hasX ? point.x : top.x, hasY ? point.y : top.y), box);
    if (!hasVertical) {
        NSPoint shown = [self convertPoint:target fromPage:page], topShown = [self convertPoint:top fromPage:page];
        target = [self convertPoint:NSMakePoint(shown.x, topShown.y) toPage:page];
        TSPreviewRevealBelowToolbar(self, page, target);
    } else
        TSPreviewPutBelowToolbar(self, page, target);
    // Sideways: a given point out of view comes just into view; without one, the page comes into
    // view only if none of it is in view.
    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    if (!clip || NSIsEmptyRect(clip.bounds)) return;
    NSRect visible = clip.bounds;
    NSRect boxShown = [clip convertRect:[self convertRect:box fromPage:page] fromView:self];
    CGFloat x = NSMinX(visible), width = NSWidth(visible), origin = x;
    if (hasHorizontal) {
        CGFloat at = [clip convertPoint:[self convertPoint:target fromPage:page] fromView:self].x;
        if (at < x || at > x + width) origin = TSPreviewHorizontalOriginShowing(at, at, x, width, 20);
    } else if (NSMaxX(boxShown) <= x || NSMinX(boxShown) >= x + width) {
        if (NSWidth(boxShown) <= width)
            origin = TSPreviewHorizontalOriginShowing(NSMinX(boxShown), NSMaxX(boxShown), x, width, 0);
        else
            origin = self.displaysRTL ? NSMaxX(boxShown) - width : NSMinX(boxShown);
    }
    if (isfinite(origin) && fabs(origin - x) > 0.5) TSPreviewScrollHorizontally(scroll, origin);
}

// "Turn pages by scrolling" turned off (NoScrollPageTurnKey): in single and double page
// display, scrolling with the mouse wheel or the trackpad stops at the edge of the page.
// While it handles a scroll, PDFKit turns the page by asking the view to perform
// goToNextPage: or goToPreviousPage: after a delay. Only a page turn asked for while
// a scroll is being handled (TSScrollPageTurn.h) is dropped: keys, menus, the page
// buttons and other delayed requests still turn the page.
- (BOOL)scrollingKeepsPage
{
    return [SUD boolForKey:NoScrollPageTurnKey] &&
        (self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp);
}

- (BOOL)isPageTurnFromScrolling:(SEL)selector
{
    return (selector == @selector(goToNextPage:) || selector == @selector(goToPreviousPage:)) &&
        TSScrollEventBeingHandled(self.window) != nil && [self scrollingKeepsPage];
}

- (void)performSelector:(SEL)selector withObject:(id)argument afterDelay:(NSTimeInterval)delay
{
    if ([self isPageTurnFromScrolling:selector])
        return;
    [super performSelector:selector withObject:argument afterDelay:delay];
}

- (void)performSelector:(SEL)selector withObject:(id)argument afterDelay:(NSTimeInterval)delay
                inModes:(NSArray<NSRunLoopMode> *)modes
{
    if ([self isPageTurnFromScrolling:selector])
        return;
    [super performSelector:selector withObject:argument afterDelay:delay inModes:modes];
}

- (void)goToNextPage:(id)sender
{
    // A page turn made while a scroll is being handled comes from the scroll.
    if ([self isPageTurnFromScrolling:_cmd])
        return;
    [self keepHorizontalPositionDuring:^{ [super goToNextPage:sender]; }];
    if (!self.turningPageKeepingPlace)
        [self revealCurrentPageBelowToolbar];
}

- (void)goToPreviousPage:(id)sender
{
    if ([self isPageTurnFromScrolling:_cmd])
        return;
    [self keepHorizontalPositionDuring:^{ [super goToPreviousPage:sender]; }];
    if (!self.turningPageKeepingPlace)
        [self revealCurrentPageBelowToolbar];
}

- (void)goToFirstPage:(id)sender
{
    [self keepHorizontalPositionDuring:^{ [super goToFirstPage:sender]; }];
    [self revealCurrentPageBelowToolbar];
}

- (void)goToLastPage:(id)sender
{
    [self keepHorizontalPositionDuring:^{ [super goToLastPage:sender]; }];
    [self revealCurrentPageBelowToolbar];
}

// SyncTeX and Find show their result with scrollSelectionToVisible:. On macOS 27
// PDFKit then also scrolls sideways, to a place that depends on where the line
// is on the page, so the margins moved from one page to the next. Scroll sideways
// only as far as needed to bring the result into view (TSPreviewHorizontalPosition.h).
// A SyncTeX or search result that PDFKit scrolled into view shows below the toolbar (#78).
- (void)revealSelectionBelowToolbar
{
    PDFSelection *selection = self.currentSelection;
    PDFPage *page = selection.pages.firstObject;
    if (!page) return;
    NSRect bounds = [selection boundsForPage:page];
    if (NSIsEmptyRect(bounds)) return;
    // A SyncTeX result goes right below the band, moved into the box shown (Preview › Page Box). A
    // result outside the box, where PDFKit scrolled to a place that is not shown, does the same. A
    // Find result in the box stays where PDFKit showed it.
    NSRect box = TSPageBoxEffectiveBounds(page, self.displayBox);
    NSPoint corner = NSMakePoint(NSMinX(bounds), NSMaxY(bounds)), inBox = TSPageBoxPointInBox(corner, box);
    if (self.showingSyncResult)
        [self putSyncResult:bounds onPage:page];
    else if (NSEqualPoints(corner, inBox))
        TSPreviewRevealBelowToolbar(self, page, corner);
    else
        TSPreviewPutBelowToolbar(self, page, inBox);
}

// The part of rect in the box shown, or the nearest part of the edge of the box; a rect without
// width or height is taken as a line or a point.
static NSRect TSSyncResultInBox(NSRect rect, NSRect box)
{
    rect = NSRectFromCGRect(CGRectStandardize(NSRectToCGRect(rect)));
    NSRect inBox = NSIntersectionRect(rect, box);
    if (NSWidth(inBox) <= 0 || NSHeight(inBox) <= 0) {
        NSPoint low = TSPageBoxPointInBox(rect.origin, box), high = TSPageBoxPointInBox(NSMakePoint(NSMaxX(rect), NSMaxY(rect)), box);
        inBox = NSMakeRect(low.x, low.y, fmax(high.x - low.x, 0.01), fmax(high.y - low.y, 0.01));
    }
    return inBox;
}

// The top left corner as shown of the part of rect in the box shown, or of the nearest part of the
// box, right below the band, or at the top of the part of the window where no band lies over it.
- (void)putSyncResult:(NSRect)rect onPage:(PDFPage *)page
{
    NSRect box = TSPageBoxEffectiveBounds(page, self.displayBox);
    NSRect inBox = TSSyncResultInBox(rect, box);
    NSRect shown = [self convertRect:inBox fromPage:page];
    TSPreviewPutBelowToolbar(self, page, TSPageBoxPointInBox([self convertPoint:NSMakePoint(NSMinX(shown), NSMaxY(shown)) toPage:page], box));
}

- (void)scrollSyncSelectionToVisible:(id)sender
{
    BOOL was = self.showingSyncResult;
    self.showingSyncResult = YES;
    [self scrollSelectionToVisible:sender];
    self.showingSyncResult = was;
}

- (void)showSyncResult:(NSRect)rect onPage:(PDFPage *)page
{
    if (!page || page.document != self.document || !isfinite(NSMinX(rect)) || !isfinite(NSMinY(rect))) return;
    [self putSyncResult:rect onPage:page];
    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    if (!clip || NSIsEmptyRect(clip.bounds)) return;
    NSRect box = TSPageBoxEffectiveBounds(page, self.displayBox);
    NSRect shown = [clip convertRect:[self convertRect:TSSyncResultInBox(rect, box) fromPage:page] fromView:self];
    CGFloat x = NSMinX(clip.bounds), width = NSWidth(clip.bounds);
    if (NSMinX(shown) >= x && NSMaxX(shown) <= x + width) return;
    // Ten points on screen to spare, as for a result PDFKit shows.
    CGFloat margin = NSWidth(clip.frame) > 0 ? 10 * width / NSWidth(clip.frame) : 0;
    CGFloat origin = TSPreviewHorizontalOriginShowing(NSMinX(shown), NSMaxX(shown), x, width, margin);
    if (isfinite(origin) && fabs(origin - x) > 0.5) TSPreviewScrollHorizontally(scroll, origin);
}

- (void)scrollSelectionToVisible:(id)sender
{
    // Fit to Content Width: the result is part of the content, which is in view sideways at
    // its place (#62).
    if (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH) {
        [self keepContentWidthPlaceDuring:^{ [super scrollSelectionToVisible:sender]; }];
        [self revealSelectionBelowToolbar];
        return;
    }
    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    PDFSelection *selection = self.currentSelection;
    BOOL keep = NO;
    if (@available(macOS 27.0, *))
        keep = selection && clip && !NSIsEmptyRect(clip.bounds) && NSWidth(clip.frame) > 0;
    CGFloat x = NSMinX(clip.bounds), width = NSWidth(clip.bounds);
    [super scrollSelectionToVisible:sender];
    [self revealSelectionBelowToolbar];
    if (!keep) return;
    clip = self.documentView.enclosingScrollView.contentView;
    // The result line by line: a result that runs on to another page or column
    // leaves room between its lines that shows none of it.
    NSMutableData *lines = [NSMutableData data];
    NSArray<PDFSelection *> *parts = selection.selectionsByLine;
    for (PDFSelection *part in parts.count ? parts : @[selection]) {
        for (PDFPage *page in part.pages) {
            NSRect bounds = [part boundsForPage:page];
            if (NSIsEmptyRect(bounds) || [self.document indexForPage:page] == NSNotFound) continue;
            // The part of the line in the box shown, or the edge of the box nearest to it.
            NSRect box = TSPageBoxEffectiveBounds(page, self.displayBox);
            NSRect inBox = NSIntersectionRect(bounds, box);
            if (NSIsEmptyRect(inBox)) {
                NSPoint low = TSPageBoxPointInBox(bounds.origin, box), high = TSPageBoxPointInBox(NSMakePoint(NSMaxX(bounds), NSMaxY(bounds)), box);
                inBox = NSMakeRect(low.x, low.y, fmax(high.x - low.x, 0.01), fmax(high.y - low.y, 0.01));
            }
            bounds = inBox;
            bounds = [clip convertRect:[self convertRect:bounds fromPage:page] fromView:self];
            [lines appendBytes:&bounds length:sizeof bounds];
        }
    }
    if (!lines.length) return;
    // Ten points on screen to spare, in clip view units.
    CGFloat margin = 10 * NSWidth(clip.bounds) / NSWidth(clip.frame);
    NSRect visible = clip.bounds;
    visible.origin.x = x;
    visible.size.width = width;
    CGFloat target = TSPreviewHorizontalOriginShowingLines(lines.bytes, lines.length / sizeof(NSRect), visible, x, margin);
    if (!isnan(target))
        TSPreviewScrollHorizontally(self.documentView.enclosingScrollView, target);
}

// The next or the previous page, from the keys, the toolbar and the menu. Single and double page
// display keep the place on the page, as in 5.59 (#96): macOS 26 PDFKit keeps it, macOS 27 moves
// to opposite page corners and the place is put back here. The top of the page is then not shown
// below the toolbar (#78): that is for a turn that goes to the top of a page, as in continuous
// display and from the wheel.
- (void)stepPageForward:(BOOL)forward sender:(id)sender
{
    TSExternalPDFPosition viewport = {0};
    NSUInteger oldPage = NSNotFound;
    // The point at the middle, from the top left corner of the box shown of its page (Preview ›
    // Page Box), in page units: the same place as shown on a page turned round another way, where
    // the same point of the page would be at another side, and on a page whose box starts
    // elsewhere.
    NSPoint fromShownCorner = NSZeroPoint;
    BOOL keepsPlace = self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp;
    if (@available(macOS 27.0, *)) {
        if (keepsPlace) {
            viewport = TSExternalPDFCapture(self);
            PDFPage *page = self.currentPage;
            if (page) oldPage = [self.document indexForPage:page];
            if (viewport.valid && viewport.scale > 0) {
                PDFPage *middle = [self.document pageAtIndex:viewport.pageIndex];
                NSRect shown = [self convertRect:TSPageBoxEffectiveBounds(middle, self.displayBox) fromPage:middle];
                NSPoint point = [self convertPoint:viewport.pagePoint fromPage:middle];
                fromShownCorner = NSMakePoint((point.x - NSMinX(shown)) / viewport.scale,
                                              (NSMaxY(shown) - point.y) / viewport.scale);
            }
        }
    }

    BOOL wasKeepingPlace = self.turningPageKeepingPlace;
    self.turningPageKeepingPlace = keepsPlace;
    if (forward)
        [self goToNextPage:sender];
    else
        [self goToPreviousPage:sender];
    self.turningPageKeepingPlace = wasKeepingPlace;

    if (!viewport.valid || oldPage == NSNotFound || !self.document.pageCount)
        return;
    PDFPage *page = self.currentPage;
    if (!page) return;
    NSUInteger newPage = [self.document indexForPage:page];
    if (newPage == NSNotFound)
        return;

    // macOS 27 moves to opposite page corners. PDFKit on Sequoia and macOS 26 keeps
    // the visible position itself, by its own rule on pages of other sizes. In two-up mode currentPage may be either page.
    if (self.displayMode == kPDFDisplayTwoUp) {
        NSUInteger offset = self.displaysAsBook ? 1 : 0;
        oldPage = oldPage < offset ? 0 : offset + (oldPage - offset) / 2 * 2;
        newPage = newPage < offset ? 0 : offset + (newPage - offset) / 2 * 2;
    }
    NSInteger target = (NSInteger)viewport.pageIndex + (NSInteger)newPage - (NSInteger)oldPage;
    if (self.displayMode == kPDFDisplayTwoUp && self.displaysAsBook && newPage == 0)
        target = 0; // The cover spread has no right-hand companion.
    // The cover shown alone is in the column of the first page of the next spread from left to
    // right, of the second from right to left.
    else if (self.displayMode == kPDFDisplayTwoUp && self.displaysAsBook && self.displaysRTL && oldPage == 0)
        target += 1;
    viewport.pageIndex = (NSUInteger)MAX(0, MIN(target, (NSInteger)self.document.pageCount - 1));
    PDFPage *targetPage = [self.document pageAtIndex:viewport.pageIndex];
    // At the magnification of the page turned to, which an automatic one may have changed; a place
    // beyond the box of that page goes to its edge.
    CGFloat scale = self.scaleFactor > 0 ? self.scaleFactor : viewport.scale;
    viewport.scale = scale;
    NSRect targetBox = TSPageBoxEffectiveBounds(targetPage, self.displayBox);
    NSRect shown = [self convertRect:targetBox fromPage:targetPage];
    viewport.pagePoint = TSPageBoxPointInBox([self convertPoint:NSMakePoint(NSMinX(shown) + fromShownCorner.x * scale,
                                                                            NSMaxY(shown) - fromShownCorner.y * scale)
                                                         toPage:targetPage], targetBox);
    // Let native navigation stand if PDFKit already preserved the viewport.
    // Compare in view points so the tolerance does not grow with zoom.
    TSExternalPDFPosition actual = TSExternalPDFCapture(self);
    if (actual.valid && actual.pageIndex == viewport.pageIndex &&
        actual.autoScales == viewport.autoScales &&
        (viewport.autoScales || actual.scale == viewport.scale) && actual.scale > 0 &&
        hypot(actual.pagePoint.x - viewport.pagePoint.x,
              actual.pagePoint.y - viewport.pagePoint.y) * actual.scale <= 0.5)
        return;
    TSExternalPDFRestore(self, viewport);
}

// Turning one page, like scrolling, keeps a pinned popup at its place on its page; so does going
// to the first or the last page (#35).
- (void) previousPage: (id)sender
{
	// The pinned popup stays at its place on its page, as with any move (#35).
	[self keepPinnedLinkPreviewThroughMove];
	if  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))
		[self cleanupMarqueeKeepingPinnedLinkPreview];
	[self stepPageForward:NO sender:self];
}

- (void) nextPage: (id)sender
{
	// The pinned popup stays at its place on its page, as with any move (#35).
	[self keepPinnedLinkPreviewThroughMove];
	if  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))
		[self cleanupMarqueeKeepingPinnedLinkPreview];
	[self stepPageForward:YES sender:sender];
}

- (void) firstPage: (id)sender
{
	[self keepPinnedLinkPreviewThroughMove];
	if  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))
		[self cleanupMarqueeKeepingPinnedLinkPreview];
	[self goToFirstPage:self];
}

- (void) lastPage: (id)sender
{
	[self keepPinnedLinkPreviewThroughMove];
	if  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))
		[self cleanupMarqueeKeepingPinnedLinkPreview];
	[self goToLastPage:sender];
}

- (void) goToKitPageNumber: (NSInteger) thePage
{
	NSInteger			myPage;
	PDFPage		*aPage;
	
	myPage = thePage;
	
	if  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))
		[self cleanupMarqueeKeepingPinnedLinkPreview];
	


	// Count the pages of the PDF shown now. The second view of a split window gets its
	// PDF when the window is split, after it last counted the pages (#14).
	NSInteger pageCount = (NSInteger)[[self document] pageCount];
	if (pageCount < 1)
		return;
	// A page number goes to another place: the pinned popup of this part stays on its page (#35).
	[self keepPinnedLinkPreviewThroughMove];
	if (myPage < 1)
		myPage = 1;
	if (myPage > pageCount)
		myPage = pageCount;

	// The page number fields show the page as they do after any change of page: with the
	// numbering correction, and front matter pages with "#". Written here, they stay right
	// when the page does not change and no notification comes.
	[self displayPageChange: myPage - 1];

	[[self window] makeFirstResponder: currentPage0];

	myPage = myPage - 1;
	aPage = [[self document] pageAtIndex: myPage];
	[self goToPage: aPage];

}

- (NSInteger) getModifiedValue: (id)sender
{
    NSInteger tempPage, revisedPage;
    NSString  *tempModifier, *tempModifier1, *fixedString;
    
 // When a document has more than 1000 pages, the page box shows something like 1,250
 // Changing this number while leaving the comma fails, so a user cannot just change 0 to 3
 // The new code below fixes this bug.
 /*
    tempPage = [sender integerValue];
    tempModifier = [sender stringValue];
 */
    tempModifier = [sender stringValue];
    tempModifier1 = [tempModifier stringByReplacingOccurrencesOfString:@"." withString:@""];
    fixedString = [tempModifier1 stringByReplacingOccurrencesOfString: @"," withString: @""];
    tempPage = [fixedString integerValue];
    
    
    
    if ([tempModifier containsString: @"#"])
        revisedPage = tempPage;
    else
        revisedPage = tempPage + self.myDocument.numberingCorrection;
    
    return revisedPage;
    
    /*
    if ([tempModifier containsString: @"#"])
        {
            revisedPage = tempPage + self.myDocument.numberingCorrection;
            return revisedPage;
         }
    else
        return tempPage;
    */
}


- (void) goToKitPage: (id)sender
{
	NSInteger		thePage;

	// The page number box goes to another place; the pinned popup stays on its page (#35).
	if  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))
		[self cleanupMarqueeKeepingPinnedLinkPreview];
	// thePage = [sender integerValue]; // only change for inputting numericCorrected page numbers
    thePage = [self getModifiedValue: sender];
	 if (sender == currentPage1)
		[NSApp endSheet:[self.myDocument pagenumberPanel]];
	[self goToKitPageNumber: thePage];


}

- (void)performPreviewLayoutChange:(void (^)(void))change
{
    PDFPage *page = self.currentPage;
    PDFDestination *destination = self.currentDestination;
    NSInteger savedResizeOption = resizeOption;
    CGFloat scale = self.scaleFactor;
    // A pinned popup stays on its page, which the new layout puts elsewhere; it goes back
    // there once the place shown before is back (#56).
    BOOL keepsPopup = [self beginKeepingPinnedLinkPreviewOnPage];
    change();
    [self layoutDocumentView];
    if (savedResizeOption == NEW_PDF_FIT_TO_NONE) {
        [self setScaleFactor:scale];
    } else {
        resizeOption = savedResizeOption;
        [self setupMagnificationStyle];
    }
    resizeOption = savedResizeOption;
    [self settlePagedScrollers];
    if (page && [self.document indexForPage:page] != NSNotFound) {
        // currentDestination can belong to the previous page at the bottom of
        // a continuous view or to the left page of a spread.
        if (destination.page == page) {
            // The current destination lies at the top edge of the clip view, under the band of
            // the toolbar; it goes back there, not below the band (#78).
            [self keepContentWidthPlaceDuring:^{ [super goToDestination:destination]; }];
            TSPreviewPutAtTop(self, destination.page, destination.point);
        } else
            [self goToPage:page];
    }
    [self endKeepingPinnedLinkPreviewOnPage: keepsPopup];
    [self.myDocument updatePreviewLayoutControls];
}

// A change that puts the pages elsewhere, such as another display format, keeps a pinned
// popup at its place on its page; when its page is no longer shown, the popup comes into
// view. A change made within another one leaves the popup to the outer one (#56).
- (BOOL)beginKeepingPinnedLinkPreviewOnPage
{
    if (keepsPinnedLinkPreviewOnPage || ![self hasPinnedLinkPreview]) return NO;
    keepsPinnedLinkPreviewOnPage = YES;
    [pinnedLinkPreview rememberPlaceOnPage];
    return YES;
}

- (void)endKeepingPinnedLinkPreviewOnPage:(BOOL)began
{
    if (!began) return;
    keepsPinnedLinkPreviewOnPage = NO;
    if ([self hasPinnedLinkPreview] && ![pinnedLinkPreview returnToPlaceOnPage])
        [pinnedLinkPreview keepInView];
}

- (void)applyPreviewArrangement
{
    if (!self.document) return;
    // A source reload with unchanged comments must not scroll the PDF.
    if (self.displaysAsBook == self.myDocument.previewDisplaysAsBook &&
        self.displaysRTL == self.myDocument.previewDisplaysRTL) return;
    [self performPreviewLayoutChange:^{ [self setupPageStyle]; }];
}

- (void)changeDisplayBoxTo:(PDFDisplayBox)box
{
    if (self.displayBox == box) return;
    // A part out of sight, or without pages, has no place to keep.
    if (!self.document.pageCount || !self.window || self.isHiddenOrHasHiddenAncestor || NSIsEmptyRect(self.visibleRect)) {
        self.displayBox = box;
        [self updateBoxOutlines];
        return;
    }
    // The selection rectangle belongs to the box shown before; a pinned popup stays on its page.
    [self cleanupMarqueeKeepingPinnedLinkPreview];
    TSPageBoxAnchor anchor = TSPageBoxCaptureAnchor(self);
    NSInteger savedResizeOption = resizeOption;
    CGFloat scale = self.scaleFactor;
    BOOL keepsPopup = [self beginKeepingPinnedLinkPreviewOnPage];
    self.displayBox = box;
    [self layoutDocumentView];
    if (savedResizeOption == NEW_PDF_FIT_TO_NONE) {
        [self setScaleFactor:scale];
    } else {
        resizeOption = savedResizeOption;
        [self setupMagnificationStyle];
    }
    resizeOption = savedResizeOption;
    [self settlePagedScrollers];
    TSPageBoxRestoreAnchor(self, anchor);
    if (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH && !_fittingContentWidth) {
        // Pages blank in the box, measured already, are centred sideways (spec of Fit to Content Width).
        if (TSContentWidthIsComplete(self.document, box) && TSContentAllBlank(self))
            TSContentCentreBlank(self);
        else
            TSContentPlaceSideways(self);
    }
    TSPageBoxAnchor pending = {0};
    if (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH && !TSContentWidthIsComplete(self.document, box)) {
        pending = anchor;
        NSClipView *clip = self.documentView.enclosingScrollView.contentView;
        self.pageBoxPendingOrigin = clip.bounds.origin;
        self.pageBoxPendingScale = self.scaleFactor;
        self.pageBoxPendingPage = self.currentPage;
    }
    self.pageBoxPendingAnchor = pending;
    [self endKeepingPinnedLinkPreviewOnPage:keepsPopup];
    [self updateBoxOutlines];
    // A pinned popup stays where it is and shows its pages in the new box, at the same place on them.
    // One kept for the other view of Switch Views keeps its place until it is shown again, in the box
    // shown then (placePinnedLinkPreview:windowFrame:).
    [pinnedLinkPreview showBox:self.displayBox];
    [pinnedLinkPreview setNeedsDisplay:YES];
    [self.myDocument updatePreviewLayoutControls];
}

- (void)updateBoxOutlines
{
    TSDocument *document = self.myDocument;
    [TSPageBoxOutlineView showOutlines:document ? document.previewBoxOutlines : 0 inView:self];
}

// A selection rectangle lies below the outlines of the page boxes (TSPreviewPageBox.h).
- (void)addSelectionOverView
{
    OverView *overView = self.overView;
    overView.marksSelection = YES;
    TSPageBoxOutlineView *outline = [TSPageBoxOutlineView outlineViewOfView:self];
    if (outline && outline.superview == self.documentView)
        [self.documentView addSubview:overView positioned:NSWindowBelow relativeTo:outline];
    else
        [self.documentView addSubview:overView];
}

- (void)changePageStyleTo:(NSInteger)newStyle
{
    if (newStyle < PDF_SINGLE_PAGE_STYLE || newStyle > PDF_DOUBLE_MULTI_PAGE_STYLE || newStyle == pageStyle) return;
    // A pinned popup stays; the display format does not go elsewhere (#35).
    [self cleanupMarqueeKeepingPinnedLinkPreview];
    [self performPreviewLayoutChange:^{
        self->pageStyle = newStyle;
        [self setupPageStyle];
    }];
}

// action for menu items "Single Page/Double Page/MultiPage/Double MultiPage"
// -- tags should be correctly set
- (void)changePageStyle: (id)sender
{
    NSInteger newStyle;
    newStyle = [sender tag];
    [self changePageStyleTo:newStyle];
    /*
	[self cleanupMarquee: YES];
	if ([sender tag] != pageStyle)
	{
		// mitsu 1.29b uncheck menu item Preview=>Display Format
		NSMenu *previewMenu = [[[NSApp mainMenu] itemWithTitle:
							NSLocalizedString(@"Preview", @"Preview")] submenu];
		NSMenu *menu = [[previewMenu itemWithTitle:
				NSLocalizedString(@"Display Format", @"Display Format")] submenu];
		id item = [menu itemWithTag: pageStyle];
		[item setState: NSControlStateValueOff];
		// end mitsu 1.29b

		// change page style
		pageStyle = [sender tag];
		[self setupPageStyle];

		// mitsu 1.29b check menu item Preview=>Display Format
		item = [menu itemWithTag: pageStyle];
		[item setState: NSControlStateValueOn];
		// end mitsu 1.29b


	//	// clean up the timer for selected rectangle
	//	if (selRectTimer)
	//	{
	//		[selRectTimer invalidate]; // this will release the timer
	//		selRectTimer = nil;
	//		rect = NSMakeRect(0, 0, 1, 1); // [[self window] discardCachedImage];
	//	}

    }
    */
}

- (void)changePDFViewSizeTo: (NSInteger)newResizeOption
{
        NSInteger number, i;
        id item;
    
        // A pinned popup stays, as with any change of magnification (#35).
        [self cleanupMarqueeKeepingPinnedLinkPreview];
        
        if (newResizeOption == 0) return;
        
        
        NSMenu *previewMenu = [[[NSApp mainMenu] itemWithTitle:
                                NSLocalizedString(@"Preview", @"Preview")] submenu];
        NSMenu *menu = [[previewMenu itemWithTitle:
                         NSLocalizedString(@"Magnification", @"Magnification")] submenu];
        number = [menu numberOfItems];
        for (i = 0; i < number; i++)
            [[menu itemAtIndex:i] setState: NSControlStateValueOff];

        // id  item = [menu itemWithTag: resizeOption];
        // [item setState: NSControlStateValueOff];
        
        resizeOption = newResizeOption;
        [self setupMagnificationStyle];
        if (self.displayMode == kPDFDisplaySinglePage || self.displayMode == kPDFDisplayTwoUp) {
            TSPreviewPanePlace place = TSPreviewPaneCapture(self);
            [self settlePagedScrollers];
            TSPreviewPaneRestore(self, place);
        }
        
        /*
         if (resizeOption == PDF_ACTUAL_SIZE)
         {
         [self setMagnification: 1.0];
         }
         else if (resizeOption == PDF_FIT_TO_NONE)
         {
         }
         else if (resizeOption == PDF_FIT_TO_WIDTH || resizeOption == PDF_FIT_TO_HEIGHT
         || resizeOption == PDF_FIT_TO_WINDOW)
         {
         [self fitToSize];
         }
         else // possibley called by a menu in toolbar
         {
         [self setMagnification: ((double)resizeOption)/100];
         resizeOption = PDF_FIT_TO_NONE;
         }
         */
        
        // mitsu: check menu item Preview=>Magnification
        item = [menu itemWithTag: resizeOption];
        [item setState: NSControlStateValueOn];
        // end mitsu

    
    
}

// action for menu items "Actual Size/Fixed Magnification/Fit To ..."
- (void)changePDFViewSize: (id)sender
{
    if (![sender tag]) return;
    
    [self changePDFViewSizeTo:[sender tag]];
     
    return;
	[self cleanupMarquee: YES];

	if (![sender tag]) return;

	NSMenu *previewMenu = [[[NSApp mainMenu] itemWithTitle:
				NSLocalizedString(@"Preview", @"Preview")] submenu];
	NSMenu *menu = [[previewMenu itemWithTitle:
				NSLocalizedString(@"Magnification", @"Magnification")] submenu];
	id  item = [menu itemWithTag: resizeOption];
	[item setState: NSControlStateValueOff];

	resizeOption = [sender tag];
	[self setupMagnificationStyle];

/*
	if (resizeOption == PDF_ACTUAL_SIZE)
	{
		[self setMagnification: 1.0];
	}
	else if (resizeOption == PDF_FIT_TO_NONE)
	{
	}
	else if (resizeOption == PDF_FIT_TO_WIDTH || resizeOption == PDF_FIT_TO_HEIGHT
				|| resizeOption == PDF_FIT_TO_WINDOW)
	{
		[self fitToSize];
	}
	else // possibley called by a menu in toolbar
	{
		[self setMagnification: ((double)resizeOption)/100];
		resizeOption = PDF_FIT_TO_NONE;
	}
*/

	// mitsu: check menu item Preview=>Magnification
	item = [menu itemWithTag: resizeOption];
	[item setState: NSControlStateValueOn];
	// end mitsu
}


- (void) copy: (id)sender
{
	// Text selected last in a pinned popup is what Copy copies.
	NSString *previewText = pinnedLinkPreview.selectionIsRecent ? pinnedLinkPreview.selection.string : nil;
	if (previewText.length) {
		NSPasteboard *pboard = [NSPasteboard generalPasteboard];
		[pboard clearContents];
		[pboard setString:previewText forType:NSPasteboardTypeString];
	}
	else if (mouseMode != NEW_MOUSE_MODE_SELECT_PDF)
		[super copy:sender];
	else {
		NSString *dataType = 0;
		NSPasteboard *pboard = [NSPasteboard generalPasteboard];
		NSInteger imageCopyType = [SUD integerForKey:PdfCopyTypeKey]; // mitsu 1.29b

		if (imageCopyType != IMAGE_TYPE_PDF && imageCopyType != IMAGE_TYPE_EPS)
			dataType = NSTIFFPboardType;
		else if (imageCopyType == IMAGE_TYPE_PDF)
			dataType = NSPDFPboardType;
		else if (imageCopyType == IMAGE_TYPE_EPS)
			dataType = NSPostScriptPboardType;

		NSData *data = [self imageDataFromSelectionType: imageCopyType];
		if (data) {
			// FIXME: If imageCopyType is unknown, then dataType is 0 here!
			[pboard declareTypes:[NSArray arrayWithObjects: dataType, nil] owner:self];
			[pboard setData:data forType:dataType];
		} else
			NSRunAlertPanel(NSLocalizedString(@"Error", @"Error"),
                            NSLocalizedString(@"failed to copy selection.", @"failed to copy selection."),
                            nil, nil, nil);

		}
}


// --------------------------------------------------------------------------------------------------------- toggleDrawer

- (IBAction) toggleDrawer: (id) sender
{
	[_drawer toggle: self];
    [self didUnlock];
}

// ------------------------------------------------------------------------------------------- takeDestinationFromOutline

- (IBAction) takeDestinationFromOutline: (id) sender
{
	// Get the destination associated with the search result list.  Tell the PDFView to go there.
	PDFDestination *destination = [[sender itemAtRow: [sender selectedRow]] destination];
	// The outline goes to another place: the pinned popup of this part stays on its page (#35).
	if (destination)
		[self keepPinnedLinkPreviewThroughMove];
	[self goToDestination: destination];
	// The single window opens a Preview folded away (TSFullSplitWindow).
	if ([self.window respondsToSelector: @selector(revealSideOfView:)])
		[self.window performSelector: @selector(revealSideOfView:) withObject: self];
}


#pragma mark ------ NSOutlineView delegate methods
// ----------------------------------------------------------------------------------- outlineView:numberOfChildrenOfItem

// The outline view is for the PDF outline.  Not all PDF's have an outline.

- (NSInteger) outlineView: (NSOutlineView *) outlineView numberOfChildrenOfItem: (id) item
{
	if (item == NULL)
	{
		if (self.outline)
			return [self.outline numberOfChildren];
		else
			return 0;
	}
	else
		return [(PDFOutline *)item numberOfChildren];
}

// --------------------------------------------------------------------------------------------- outlineView:child:ofItem

- (id) outlineView: (NSOutlineView *) outlineView child: (NSInteger) idx ofItem: (id) item
{
	if (item == NULL)
	{
		if (self.outline)
			return [self.outline childAtIndex: idx];
		else
			return NULL;
	}
	else
		return [(PDFOutline *)item childAtIndex: idx];
}

// ----------------------------------------------------------------------------------------- outlineView:isItemExpandable

- (BOOL) outlineView: (NSOutlineView *) outlineView isItemExpandable: (id) item
{
	if (item == NULL)
	{
		if (self.outline)
			return ([self.outline numberOfChildren] > 0);
		else
			return NO;
	}
	else
		return ([(PDFOutline *)item numberOfChildren] > 0);
}

// ------------------------------------------------------------------------- outlineView:objectValueForTableColumn:byItem

- (id) outlineView: (NSOutlineView *) outlineView objectValueForTableColumn: (NSTableColumn *) tableColumn
		byItem: (id) item
{
	return [(PDFOutline *)item label];
}

/* Koch, May 13, 2024
 
The next three calls are tricky and require a little explanation.
 
TeXShop supports search through the drawer in the Preview Window using sample code provided by Apple.
 But later I added a search field to the Preview Window toolbar. That search is independent
 of the drawer search and is implemented by the next three routines.
 
 The toolbar search works like this: click in the toolbar search field, enter text you want to find, which I'll denote THIS,
 and push RETURN to start the search. If nothing is currently selected, then the first occurrence of the entered text
 will be selected. If some text is selected, not necessarily "THIS", but just anything, then the first occurrence of THIS after that
 selection will be chosen. You can also type command-F, which corresponds to Find/Find... in the Edit menu,
 and the search field will be selected ready to type the search text.
 
 After that, type command-G to find the next element, command-shift-G to find the previous element. Both correspond to menu
 items in Edit/Find. I haven't figured out how these two menu commands reach the pdf code (!!).
 
 Apple provides "toolbar search fields", so it is not mysterious that Edit/Find/Find...
 should be automatically connected to such a field. I provided the action of this field, which is to (indirectly) call doFindOne below.
 This routine sets myPDFKitView.oneOffSearchString to the string the user typed in the search field, and then (simplifying things slightly)
 calls
    
   searchSelection = [[self document] findString: [sender stringValue]
            fromSelection:searchSelection withOptions: NSCaseInsensitiveSearch];
 
 and sets the currentSelection to the result. In this crucial call, [self document] is the PDFKit NSDocument object associated with the
 PDF file, which indeed has a routine findString:fromSelection:withOptions. Thus this call will indeed start with the current selection,
 which is the top of the file if nothing is currently selected, and find the first occurrence of "THIS". Note that "oneOffSearchString"
 is a red herring; it is not used in this call.
 
 There is one very tricky feature of the code below. If the window is split, then there will be two MyPDFKitView objects and each
 will have separate MyPDFKitView code. So, for instance, [self setCurrentSelection: searchSelection] will not do the correct thing
 if the code for the top half of the window is running, but the bottom half of the window is active. Since doFindOne is connected to
 the code for the full window, and thus for the top half of the window in full screen view, we must carefully call the piece of code
 for the bottom window is it is active when doFindOne runs.
 
 Until version 5.34, there was a bug which caused command-G and command-shift-G to fail when the lower half of the preview window
 was active. This bug only occurred in separate window mode; when a single window displayed both source and preview, find worked.
 The initial doFindOne code worked, but after that no subsequent selections were displayed in the lower window.
 
 It turns out that the doFindOne code does not run when command-G and command-shift-G search for subsequent occurrences of "THIS".
 I have not quite deciphered the events in that case, but I know for sure that the PDFKit call setCurrentSelect ultimately chooses
 the new match. For that reason, the first piece of code below has been added to override the default behavior of setCurrentSelection.
 When the top half of the window is active or we are in single window mode, this call calls super and thus the override has no effect.
 But when the bottom half of the window is active in two page mode, we set the new selection in both halves. This has a curious
 effect I don't quite understand. The top half is being used to keep track of the active selection, but the bottom half displays it.
 
 
 */
- (void)setCurrentSelection:(PDFSelection *)selection;
                    
{
    MyPDFKitView                    *theActiveView;
    
    theActiveView = (MyPDFKitView *)self.myDocument.pdfKitWindow.activeView;
    
    if ((self == theActiveView) || ([self.myDocument isSplit]))
    {
        [super setCurrentSelection: selection];
       // NSLog(@"set current selection");
    }
    else
    {
        [super setCurrentSelection: selection];
        [theActiveView setCurrentSelection: selection];
      //  NSLog(@"problem case");
    }
}

// The searches of the toolbar and Find Next. While the search of the drawer goes on, PDFKit would find
// nothing here and end that one early: it is stopped, and made again afterwards.
- (PDFSelection *)findString:(NSString *)string afterSelection:(PDFSelection *)selection options:(NSStringCompareOptions)options
{
    MyPDFKitView *drawerPart = self.myDocument.myPDFKitView ?: self;
    BOOL drawerSearching = [[self document] isFinding];
    if (drawerSearching)
        [[self document] cancelFindString];
    drawerPart.toolbarFind = YES;
    PDFSelection *found = [[self document] findString:string fromSelection:selection withOptions:options];
    drawerPart.toolbarFind = NO;
    if (drawerSearching)
        [drawerPart searchDrawerAgain];
    return found;
}

- (void) doFindOne: (id) sender
{
    PDFSelection                    *searchSelection;
    
    // Koch, May 13, 2024: I strong suspect that the next line is irrelevant!
    self.oneOffSearchString = [sender stringValue];
    
    searchSelection = [self currentSelection];
   
    NSUInteger flags = [[NSApp currentEvent] modifierFlags];
 
    if (flags & NSEventModifierFlagShift)
    
        searchSelection = [self findString: [sender stringValue]
                                        afterSelection:searchSelection options:(NSCaseInsensitiveSearch | NSBackwardsSearch)];
        
   else
        
        searchSelection = [self findString: [sender stringValue]
                                              afterSelection:searchSelection options:NSCaseInsensitiveSearch];
    
    
    if (searchSelection != NULL)
    {
        NSArray *thePages = [searchSelection pages];
        PDFPage *thePage =  [thePages firstObject];
        [(MyPDFKitView *)self.myDocument.pdfKitWindow.activeView keepPinnedLinkPreviewThroughMove];
        [self.myDocument.pdfKitWindow.activeView goToPage: thePage];
        [self.myDocument.pdfKitWindow.activeView setCurrentSelection: searchSelection];
        [self.myDocument.pdfKitWindow.activeView scrollSelectionToVisible:self];
    }
    
   [self.myDocument.pdfKitWindow makeFirstResponder: self.myDocument.pdfKitWindow.activeView ];

}

// NOTE: When the code was written to combine the Source and Preview Windows in one FullSplitWindow, one error was made. When splitting the PDF view, it is
// necessary to keep track of the two pieces and of which of them is active. This was previously done by the TSPreviewWindow code. It is still done there,
// even though that window is not visible, rather than in the visible TSFullSplitWindow! I didn't move it today (July 16, 2022) because it still works.

// However, it causes a strange problem. The Search toolbar tools (in TSPreviewWindow and in TSFullSplitWindow) ultimately use the activeView data to scroll
// the PDFKitView appropriately. So the tool in the TSFullSplitWindow reaches through the TSPreviewWindow to find the active view. This looks strange,
// but works. This happens in the procedure "doFindOne" which the SearchKitTool calls. However, ONE LINE of this procedure fails. It reads
//    [self.myDocument.pdfKitWindow makeFirstResponder: self.myDocument.pdfKitWindow.activeView ]
// and the problem is that the "active View" isn't in the pdfKitWindow, but instead in the TSFullSplitWindow. Out of laziness,
// I wrote a brand new routine "doFindOneFullWindow" which the Search tool in the TSFullSplitWindow calls. It does exactly what "doFindOne" does until this
// last line, when the correct window resets its first responder.
// Perhaps later all of this will be cleaned up!



- (void) doFindOneFullWindow: (id) sender
{
    PDFSelection                    *searchSelection;
    
    // Koch, May 13, 2024: I strong suspect that the next line is irrelevant!
    self.oneOffSearchString = [sender stringValue];
    
    searchSelection = [self currentSelection];
   
    NSUInteger flags = [[NSApp currentEvent] modifierFlags];
                           
    if (flags & NSEventModifierFlagShift)
                           
        searchSelection = [self findString: [sender stringValue]
                afterSelection:searchSelection options:(NSCaseInsensitiveSearch | NSBackwardsSearch)];
                               
    else
                               
        searchSelection = [self findString: [sender stringValue]
                afterSelection:searchSelection options:NSCaseInsensitiveSearch];

    
    if (searchSelection != NULL)
    {
        NSArray *thePages = [searchSelection pages];
        PDFPage *thePage =  [thePages firstObject];
        [(MyPDFKitView *)self.myDocument.pdfKitWindow.activeView keepPinnedLinkPreviewThroughMove];
        [self.myDocument.pdfKitWindow.activeView goToPage: thePage];
        [self setCurrentSelection: searchSelection];
        [self.myDocument.pdfKitWindow.activeView scrollSelectionToVisible:self];
    }
    
        // A Preview folded away opens first.
        if ([self.window respondsToSelector: @selector(revealSideOfView:)])
            [self.window performSelector: @selector(revealSideOfView:) withObject: self];
        [[self.myDocument fullSplitWindow] makeFirstResponder: self.myDocument.pdfKitWindow.activeView ];
}


// The toolbar search field of the window that is actually showing the PDF.
- (NSSearchField *)previewToolbarSearchField
{
    if ([self.myDocument useFullSplitWindow])
        return [self.myDocument myFullSearchField];
    return [self.myDocument mySearchField];
}

// Only the first Preview view is connected to the drawer's search field.
- (MyPDFKitView *)drawerSearchOwner
{
    if (_searchField)
        return self;
    MyPDFKitView *first = (MyPDFKitView *)self.myPDFWindow.myPDFKitView;
    if (first != self && [first isKindOfClass:[MyPDFKitView class]] && first->_searchField)
        return first;
    return nil;
}

- (BOOL)isPreviewSearchClient:(id)client
{
    if (![client isKindOfClass:[NSSearchField class]])
        return NO;
    if (client == [self.myDocument mySearchField] || client == [self.myDocument myFullSearchField])
        return YES;
    MyPDFKitView *owner = [self drawerSearchOwner];
    return owner != nil && client == owner->_searchField;
}

// The part whose selection the next toolbar search starts from.
- (MyPDFKitView *)previewFindView
{
    MyPDFKitView *active = (MyPDFKitView *)self.myDocument.pdfKitWindow.activeView;
    if ([active isKindOfClass:[MyPDFKitView class]])
        return active;
    return self;
}

// The text in the toolbar search field, including a query that has not been committed with Return.
// An empty field that is being edited means the user cleared it: do not reuse the previous query.
- (NSString *)previewToolbarSearchString
{
    NSSearchField *field = [self previewToolbarSearchField];
    id responder = field.window.firstResponder;
    if ([responder isKindOfClass:[NSTextView class]]) {
        NSTextView *editor = responder;
        id<NSObject> delegate = editor.delegate;
        if (editor.isFieldEditor && delegate == field)
            return editor.string.length ? editor.string : nil;
    }
    if (field.stringValue.length)
        return field.stringValue;
    if (self.oneOffSearchString.length)
        return self.oneOffSearchString;
    MyPDFKitView *first = (MyPDFKitView *)[self.myDocument pdfKitView];
    if ([first isKindOfClass:[MyPDFKitView class]] && first != self && first.oneOffSearchString.length)
        return first.oneOffSearchString;
    return nil;
}

- (NSText *)previewFindFieldEditorForWindow:(NSWindow *)window
{
    if (!window)
        return nil;
    if (!previewFindFieldEditors)
        previewFindFieldEditors = [NSMapTable weakToStrongObjectsMapTable];
    TSPreviewSearchFieldEditor *editor = [previewFindFieldEditors objectForKey:window];
    if (!editor) {
        editor = [[TSPreviewSearchFieldEditor alloc] initWithFrame:NSZeroRect];
        editor.fieldEditor = YES;
        editor.owner = self;
        [previewFindFieldEditors setObject:editor forKey:window];
    }
    return editor;
}

- (NSText *)previewFindFieldEditorForWindow:(NSWindow *)window client:(id)client
{
    if (![self isPreviewSearchClient:client])
        return nil;
    return [self previewFindFieldEditorForWindow:window];
}

// The Preview window's own text fields, and the drawer's, use the Preview search commands.
- (id)windowWillReturnFieldEditor:(NSWindow *)sender toObject:(id)client
{
    if (sender == self.myPDFWindow)
        return [self previewFindFieldEditorForWindow:sender];
    if (_searchField && _drawer && sender == _drawer.contentView.window)
        return [self previewFindFieldEditorForWindow:sender];
    return nil;
}

- (void)attachDrawerFindFieldEditor
{
    NSWindow *drawerWindow = _drawer.contentView.window;
    if (!drawerWindow || !_searchField)
        return;
    if (!self.drawerFieldEditorSource) {
        TSPreviewDrawerFieldEditorSource *source = [TSPreviewDrawerFieldEditorSource new];
        source.owner = self;
        self.drawerFieldEditorSource = source;
    }
    if (drawerWindow.delegate != self.drawerFieldEditorSource)
        drawerWindow.delegate = self.drawerFieldEditorSource;
}

- (void)observePreviewDrawerFind
{
    if (!_drawer || !_searchField)
        return;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center removeObserver:self name:NSDrawerDidOpenNotification object:_drawer];
    [center addObserver:self selector:@selector(previewDrawerDidOpen:) name:NSDrawerDidOpenNotification object:_drawer];
    [self attachDrawerFindFieldEditor];
}

- (void)focusSearchField:(NSSearchField *)field
{
    NSWindow *window = field.window;
    if (!field || !window)
        return;
    [window makeFirstResponder:field];
    NSText *editor = (NSText *)window.firstResponder;
    if ([editor isKindOfClass:[NSText class]] && editor.isFieldEditor)
        editor.selectedRange = NSMakeRange(0, editor.string.length);
}

- (void)focusPreviewToolbarSearchField
{
    [self focusSearchField:[self previewToolbarSearchField]];
}

// Edit › Find › Find All: the existing item. Show the drawer and edit the search field in its lower half.
- (void)focusDrawerSearchField
{
    MyPDFKitView *owner = [self drawerSearchOwner];
    if (!owner)
        return;
    NSSearchField *field = owner->_searchField;
    NSDrawer *drawer = owner->_drawer;
    if (!field || !drawer)
        return;
    [owner observePreviewDrawerFind];
    // The search field is beside the outline.
    owner.drawerPanes.showsAnnotations = NO;
    if (drawer.state == NSDrawerOpenState) {
        owner->focusDrawerSearchWhenOpen = NO;
        [owner attachDrawerFindFieldEditor];
        [owner focusSearchField:field];
        return;
    }
    owner->focusDrawerSearchWhenOpen = YES;
    if (drawer && drawer.state != NSDrawerOpeningState)
        [drawer open:owner];
    [owner attachDrawerFindFieldEditor];
}

- (void)previewDrawerDidOpen:(NSNotification *)notification
{
    [self attachDrawerFindFieldEditor];
    if (!focusDrawerSearchWhenOpen)
        return;
    focusDrawerSearchWhenOpen = NO;
    [self focusSearchField:_searchField];
}

- (void)performPreviewFindTag:(NSInteger)tag
{
    if (tag == NSFindPanelActionShowFindPanel)
        [self focusPreviewToolbarSearchField];
    else if (tag == NSFindPanelActionNext)
        [[self previewFindView] doFindAgain];
    else if (tag == NSFindPanelActionPrevious)
        [[self previewFindView] doFindAgainBackwards];
    else if (tag == TSAdvancedFindActionFindAll)
        [self focusDrawerSearchField];
}

- (void)performFindPanelAction:(id)sender
{
    [self performPreviewFindTag:[sender tag]];
}

- (BOOL)performPreviewFindKeyEquivalent:(NSEvent *)theEvent
{
    if ([TSKeyboardShortcuts event:theEvent matchesAction:@selector(performFindPanelAction:) tag:1]) {
        [self performPreviewFindTag:NSFindPanelActionShowFindPanel];
        return YES;
    }

    if ([TSKeyboardShortcuts event:theEvent matchesAction:@selector(performFindPanelAction:) tag:2]) {
        [self performPreviewFindTag:NSFindPanelActionNext];
        return YES;
    }

    if ([TSKeyboardShortcuts event:theEvent matchesAction:@selector(performFindPanelAction:) tag:3]) {
        [self performPreviewFindTag:NSFindPanelActionPrevious];
        return YES;
    }

    if ([TSKeyboardShortcuts event:theEvent matchesAction:@selector(performFindPanelAction:) tag:TSAdvancedFindActionFindAll]) {
        [self performPreviewFindTag:TSAdvancedFindActionFindAll];
        return YES;
    }

    return NO;
}

- (void)doFindAgainBackwards
{
    previewFindBackwards = YES;
    [self doFindAgain];
}

- (void) doFindAgain
{
    PDFSelection                    *searchSelection;
    BOOL                            backwards;

    backwards = previewFindBackwards;
    previewFindBackwards = NO;

    NSString *string = [self previewToolbarSearchString];
    if (!string.length || [self document] == nil)
        return;
    self.oneOffSearchString = string;

    searchSelection = [self currentSelection];

    searchSelection = [self findString:string
                                    afterSelection:searchSelection
                                      options:backwards ? (NSCaseInsensitiveSearch | NSBackwardsSearch) : NSCaseInsensitiveSearch];


    if (searchSelection != NULL)
    {
        NSArray *thePages = [searchSelection pages];
        PDFPage *thePage =  [thePages firstObject];
        [(MyPDFKitView *)self.myDocument.pdfKitWindow.activeView keepPinnedLinkPreviewThroughMove];
        [self.myDocument.pdfKitWindow.activeView goToPage: thePage];
        [self setCurrentSelection: searchSelection];
        [self.myDocument.pdfKitWindow.activeView scrollSelectionToVisible:self];
    }

    if (searchSelection == NULL)
    {
        [self clearSelection];
    }

}


// The search beside the outline, for the next launch (#122).
- (NSString *)drawerSearch
{
    return _searchField.stringValue ?: @"";
}

- (void)setDrawerSearch:(NSString *)search
{
    _searchField.stringValue = search;
}

// Once the text of another PDF can be read: after relaunching, typesetting, or typing the password.
// The page in view stays.
- (void)searchDrawerAgain
{
    if (self.drawerSearch.length)
        [self doFind:_searchField];
}

- (void) doFind: (id) sender
{
    [self previewStateChanged];
    // E. Lazarr discovered that one single space crashes TeXShop; two or more are fine
    if ([[sender stringValue] isEqualToString:@" "])
      return;
    
    self.toolbarFind = NO;
    
    if (protectFind) {
		// NSLog(@"protectFind");
		return;
		}
	
	if ([[self document] isFinding])
		[[self document] cancelFindString];

	// Lazily allocate _searchResults.
	if (_searchResults == NULL)
		_searchResults = [NSMutableArray arrayWithCapacity: 10];

//	[[self document] beginFindString: [sender stringValue] withOptions: NSCaseInsensitiveSearch];

    [[self document] beginFindString: [sender stringValue] withOptions: NSCaseInsensitiveSearch];
}

// ------------------------------------------------------------------------------------------------------------ startFind

- (void) documentDidBeginDocumentFind: (NSNotification *) notification
{
    
    if (self.toolbarFind)
        return;
    
	if (protectFind) {
		// NSLog(@"protectFind: start");
		return;
	}
	
	if ([notification object] != [self document])
		return;
	// Empty arrays.
	if (self != [self.myDocument topView])
		; 
	else {
	[_searchResults removeAllObjects];

	[_searchTable reloadData];
	[_searchProgress startAnimation: self];
	}
}

// --------------------------------------------------------------------------------------------------------- findProgress

- (void) documentDidEndPageFind: (NSNotification *) notification
{
	double		pageIndex;
	
    if (self.toolbarFind)
        return;

    if (protectFind) {
		// NSLog(@"protectFind: progress");
		return;
	}
	
	if ([notification object] != [self document])
		return;

	if (self != [self.myDocument topView])
		; 
	else {
	
	pageIndex = [[[notification userInfo] objectForKey: @"PDFDocumentPageIndex"] doubleValue];
	[_searchProgress setDoubleValue: pageIndex / [[self document] pageCount]];
	}
}

// ------------------------------------------------------------------------------------------------------- didMatchString
// Called when an instance was located. Delegates can instantiate.


- (void) documentDidFindMatch: (NSNotification *) notification
{
    if (self.toolbarFind)
        return;

    if (protectFind) {
        // NSLog(@"protectFind: match");
        return;
    }
    
    if (self != [self.myDocument topView])
        ;
    else {
        
     //   The notification object is the PDFDocument object itself. To determine the string selection found, use the @”PDFDocumentFoundSelection” key to obtain userinfo of type PDFSelection *
        
        
        
        PDFSelection    *instance;
        NSDictionary    *infoDictionary = notification.userInfo;
        instance = (PDFSelection *)[infoDictionary objectForKey: @"PDFDocumentFoundSelection"];
        // Add page label to our array. A match without a page cannot be shown (TSLivePDFPage).
        if (_searchResults != NULL && instance.pages.count > 0){
            [_searchResults addObject: [instance copy]];
            // Force a reload.
            [_searchTable reloadData];
        }
    }
}


/*
- (void) didMatchString: (PDFSelection *) instance
{
 
    if (self.toolbarFind)
        return;
 
    if (protectFind) {
		// NSLog(@"protectFind: match");
		return;
	}
	
	if (self != [self.myDocument topView])
		;
		else {
	// Add page label to our array.
	if (_searchResults != NULL){
		[_searchResults addObject: [instance copy]];
		// Force a reload.
		[_searchTable reloadData];
		}
	}
}
 */


// -------------------------------------------------------------------------------------------------------------- endFind

- (void) documentDidEndDocumentFind: (NSNotification *) notification
{
    
    if (self.toolbarFind)
        return;

    if (protectFind) {
		// NSLog(@"protectFind: end");
		return;
	}
	
	if ([notification object] != [self document])
		return;
	
	if (self != [self.myDocument topView])
		;
	else {
	[_searchProgress stopAnimation: self];
	[_searchProgress setDoubleValue: 0];
	}
}


#pragma mark ------ NSTableView delegate methods
// ---------------------------------------------------------------------------------------------- numberOfRowsInTableView

// The table view is used to hold search results.  Column 1 lists the page number for the search result,
// column two the section in the PDF (x-ref with the PDF outline) where the result appears.

- (NSInteger) numberOfRowsInTableView: (NSTableView *) aTableView
{
	if (self != [self.myDocument topView])
		return ([[self.myDocument topView] numberOfRowsInTableView: aTableView]);
	else
		return ([_searchResults count]);
}

// ------------------------------------------------------------------------------ tableView:objectValueForTableColumn:row

- (id) tableView: (NSTableView *) aTableView objectValueForTableColumn: (NSTableColumn *) theColumn
		row: (NSInteger) rowIndex
{
    PDFPage *thePage;
    PDFSelection *theSelection, *newSelection;
    CGRect theBounds;
    
	if (self != [self.myDocument topView])
		return ([[self.myDocument topView] tableView: aTableView objectValueForTableColumn: theColumn row: rowIndex]);

	else {
		if ([[theColumn identifier] isEqualToString: @"page"])
			return ([[[[_searchResults objectAtIndex: rowIndex] pages] objectAtIndex: 0] label]);
		else if ([[theColumn identifier] isEqualToString: @"section"])
        {
            if ((atLeastHighSierra) || (! self.outline))
            {
            thePage = [[[_searchResults objectAtIndex: rowIndex] pages] objectAtIndex: 0];
            theSelection = [_searchResults objectAtIndex: rowIndex];
            theBounds = [theSelection boundsForPage: thePage];
            theBounds.size.width = theBounds.size.width + 100;
            newSelection = [thePage selectionForRect:theBounds];
            return ([newSelection string]);
            }
           else return ([[[self document] outlineItemForSelection: [_searchResults objectAtIndex: rowIndex]] label]);
        }
		else
			return NULL;
		}
}

// ------------------------------------------------------------------------------------------ tableViewSelectionDidChange

- (void) tableViewSelectionDidChange: (NSNotification *) notification
{
	NSInteger				rowIndex;
	NSMutableArray	*_firstSearchResults;
    PDFSelection    *theSelection;
	
	if ([notification object] != _searchTable)
		return;
	
	// What was selected.  Skip out if the row has not changed.
	rowIndex = [(NSTableView *)[notification object] selectedRow];
	if (rowIndex >= 0)
	{
		// A search result is another place: the pinned popup of the part that goes there stays on its page (#35).
		[self keepPinnedLinkPreviewThroughMove];
		if (self != [self.myDocument topView]) {
			_firstSearchResults = [[self.myDocument topView] getSearchResults];
			[self setCurrentSelection:[_firstSearchResults objectAtIndex: rowIndex]];
            theSelection = [_firstSearchResults objectAtIndex: rowIndex];
			}
        else {
			[self setCurrentSelection: [_searchResults objectAtIndex: rowIndex]];
            theSelection = [_searchResults objectAtIndex: rowIndex];
            }
        
       //  [self.myDocument.pdfKitWindow makeFirstResponder: self.myDocument.pdfKitWindow.activeView ];
        
        if (atLeastSierra) {
            NSArray *thePages = [theSelection pages];
            PDFPage *aPage = [thePages objectAtIndex: 0];
            [self goToPage: aPage];
            // Bring the result itself into view, as the toolbar search field does: a result
            // lower on the page shown was left out of view.
            [self scrollSelectionToVisible: self];
            }
        else 
            [self.myDocument.pdfKitWindow.activeView scrollSelectionToVisible: self.myDocument.pdfKitWindow.activeView];
        // The single window opens a Preview folded away (TSFullSplitWindow).
        if ([self.window respondsToSelector: @selector(revealSideOfView:)])
            [self.window performSelector: @selector(revealSideOfView:) withObject: self];
            
	}
}

// The tool chosen for the mouse (a NEW_MOUSE_MODE value), 0 while none is.
- (NSInteger) mouseTool
{
	return mouseMode;
}

- (void) changeMouseMode: (id)sender
{
	NSInteger	oldMouseMode;

	oldMouseMode = mouseMode;
    
    if ([sender isKindOfClass: [NSSegmentedControl class]])
    {
        [[[self.myDocument mousemodeMenu] itemWithTag: mouseMode] setState: NSControlStateValueOff];
        mouseMode = currentMouseMode = [sender tagForSegment:[sender selectedSegment]];
        //[[self.myDocument mousemodeMatrix] selectCellWithTag: mouseMode];
        [[[self.myDocument mousemodeMenu] itemWithTag: mouseMode] setState: NSControlStateValueOn];
    }
	else if ([sender isKindOfClass: [NSButton class]] || [sender isKindOfClass: [NSMenuItem class]])
	{
		[[[self.myDocument mousemodeMenu] itemWithTag: mouseMode] setState: NSControlStateValueOff];
		mouseMode = currentMouseMode = [sender tag];
		[[self.myDocument mousemodeMatrix] selectCellWithTag: mouseMode];
		[[[self.myDocument mousemodeMenu] itemWithTag: mouseMode] setState: NSControlStateValueOn];
	}
	else if ([sender isKindOfClass: [NSMatrix class]])
	{
		[[[self.myDocument mousemodeMenu] itemWithTag: mouseMode] setState: NSControlStateValueOff];
		mouseMode = currentMouseMode = [[sender selectedCell] tag];
		[[self.myDocument mousemodeMatrix] selectCellWithTag: mouseMode];
		[[[self.myDocument mousemodeMenu] itemWithTag: mouseMode] setState: NSControlStateValueOn];
	}

	if ((oldMouseMode == NEW_MOUSE_MODE_SELECT_PDF) && (mouseMode != NEW_MOUSE_MODE_SELECT_PDF) &&
	(mouseMode != NEW_MOUSE_MODE_SCROLL))

		[self keepingPinnedLinkPreview:^{ [self cleanupMarquee: YES]; }];

	[[self window] invalidateCursorRectsForView: self]; // this updates the cursor rects

/*
//	[[self window] invalidateCursorRectsForView: self]; // this updates the cursor rects
//        [self cleanupMarquee: YES]; // added by koch to erase marquee
*/
}


// mitsu 1.29 (S2)
// derived from Apple's Sample code PDFView/DraggableScrollView.m
- (void)scrollByDragging: (NSEvent *)theEvent
{
	NSPoint 		initialLocation;
	NSRect			visibleRect;
	BOOL			keepGoing;

	initialLocation = [theEvent locationInWindow];
	visibleRect = [[self documentView] visibleRect];
	keepGoing = YES;

	[[NSCursor closedHandCursor] set];

	while (keepGoing)
	{
		theEvent = [[self window] nextEventMatchingMask: NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged];
		switch ([theEvent type])
		{
			case NSEventTypeLeftMouseDragged:
			{
				NSPoint	newLocation;
				NSRect	newVisibleRect;
				CGFloat	xDelta, yDelta;

				newLocation = [theEvent locationInWindow];
				xDelta = initialLocation.x - newLocation.x;
				yDelta = initialLocation.y - newLocation.y;


				//	This was an amusing bug: without checking for flipped,
				//	you could drag up, and the document would sometimes move down!
				if ([self isFlipped])
					yDelta = -yDelta;

				newVisibleRect = NSOffsetRect (visibleRect, xDelta, yDelta);
				[[self documentView] scrollRectToVisible: newVisibleRect];
				//[super scrollRectToVisible: newVisibleRect];
			}
			break;

			case NSEventTypeLeftMouseUp:
				keepGoing = NO;
				break;

			default:
				/* Ignore any other kind of event. */
				break;
		}								// end of switch (event type)
	}									// end of mouse-tracking loop
	[[NSCursor arrowCursor] set];
	[self flagsChanged: theEvent]; // update cursor
}



- (void)resetCursorRects
{
	NSRect	mySelectedRect;

	if (self.selRectTimer)
		mySelectedRect = [self convertRect: selectedRect fromView: [self documentView]];

	// The tool has its cursor over the part of the Preview that can be seen, not over the
	// title bar and the toolbar, which the pages run under on macOS 26 and later (#44).
	NSRect toolRect = TSDocumentWindowRectBelowToolbar(self, [self visibleRect]);

	switch (currentMouseMode)
	{
		case NEW_MOUSE_MODE_SCROLL:
			[super resetCursorRects];
			[self addCursorRect:toolRect cursor:[NSCursor openHandCursor]];
			break;
		case NEW_MOUSE_MODE_SELECT_TEXT:
			[super resetCursorRects];
			break;
		case NEW_MOUSE_MODE_SELECT_PDF:
			[super resetCursorRects];
			[self addCursorRect:toolRect cursor:[NSCursor crosshairCursor]];
			if (self.selRectTimer)
				[self addCursorRect:mySelectedRect cursor:[NSCursor arrowCursor]];
			break;
		case NEW_MOUSE_MODE_MAG_GLASS: // want magnifying glass cursor?
		case NEW_MOUSE_MODE_MAG_GLASS_L:
			[super resetCursorRects];
			[self addCursorRect:toolRect cursor:[NSCursor arrowCursor]];
			break;
		default:
			[super resetCursorRects];
			[self addCursorRect:toolRect cursor:[NSCursor arrowCursor]];
			break;
	}
}

#pragma mark =====drawPage=====

// Every sync from the source to the preview marks where it goes in the part that goes there;
// the pinned popup of that part stays on its page, as with other ways to go to another place (#35).
- (void)setIndexForMark: (NSInteger)idx
{
	[self keepPinnedLinkPreviewThroughMove];
	pageIndexForMark = idx;
}

- (void)setBoundsForMark: (NSRect)bounds
{
	pageBoundsForMark = bounds;
}

- (void)setDrawMark: (BOOL)value
{
	drawMark = value;
}

/*
- (void)drawPage:(PDFPage *)page
{
	[page drawWithBox: kPDFDisplayBoxMediaBox];
}
*/

- (void)setOldSync: (BOOL)value
{
	oldSync = value;
}


/*

- (void)drawPage:(PDFPage *)page
{
	
	NSInteger					pagenumber;
	NSPoint				p;
	NSInteger					rotation;
	NSRect				boxRect;
	NSAffineTransform   *transform;
 
	// boxRect = [page boundsForBox: [self displayBox]];
	boxRect = [page boundsForBox: kPDFDisplayBoxMediaBox];
	rotation = [page rotation];

	// [super drawPage: page];

	[NSGraphicsContext saveGraphicsState];
	switch (rotation)
	{
		case 90:
			transform = [NSAffineTransform transform];
			[transform translateXBy: 0 yBy: boxRect.size.width];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];
			break;

		case 180:
			transform = [NSAffineTransform transform];
			[transform translateXBy: boxRect.size.width yBy: boxRect.size.height];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];

			break;

		case 270:
			transform = [NSAffineTransform transform];
			[transform translateXBy: boxRect.size.height yBy: 0];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];
			break;
	}

	// the following draws the background for dataWithPDFInsideRect etc.
	if (![NSGraphicsContext currentContextDrawingToScreen])
	{
		// set a break point here to check the consistency of dataWithPDFInsideRect
		//NSLog(@"In drawRect aRect: %@", NSStringFromRect(aRect));
		NSColor *backColor;
		if ([SUD boolForKey:PdfColorMapKey] && [SUD stringForKey:PdfBack_RKey])
		{
			backColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:PdfBack_RKey]
												  green: [SUD floatForKey:PdfBack_GKey] blue: [SUD floatForKey:PdfBack_BKey]
												  alpha: [SUD floatForKey:PdfBack_AKey]];
			[backColor set];
			NSRectFill(boxRect);
		}

		else {
			backColor = [NSColor colorWithCalibratedRed: 1 green: 1 blue: 1 alpha: 0];
			[backColor set];
			 NSRectFill(boxRect);
			// NSDrawWindowBackground(boxRect); NO
		}
	}

	else {
		[PreviewBackgroundColor set];
		NSRectFill(boxRect);
	}

		 // NSDrawWindowBackground(boxRect);

	[NSGraphicsContext restoreGraphicsState];
	[page drawWithBox:[self displayBox]];

	// Set up transform to handle rotated page.

	switch (rotation)
	{
		case 90:
			transform = [NSAffineTransform transform];
			[transform translateXBy: 0 yBy: boxRect.size.width];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];
			break;

		case 180:
			transform = [NSAffineTransform transform];
			[transform translateXBy: boxRect.size.width yBy: boxRect.size.height];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];

			break;

		case 270:
			transform = [NSAffineTransform transform];
			[transform translateXBy: boxRect.size.height yBy: 0];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];
			break;
	}

	p.x = 0; p.y = 0;
	pagenumber = [[self document] indexForPage:page];
	[self drawDotsForPage:pagenumber atPoint: p];

	NSInteger theIndex = [[self document] indexForPage: page];
	if (drawMark && (theIndex == pageIndexForMark)) {
		NSBezierPath *myPath = [NSBezierPath bezierPathWithOvalInRect: pageBoundsForMark];
		NSColor *myColor = [NSColor redColor];
		[myColor set];
		[myPath stroke];
	}

}
 
*/


// added by Terada (from this line): Rasterize screen drawing on the CPU while preserving vector printing.
- (void)drawPage:(PDFPage *)page toContext:(CGContextRef)context
{
    void (^drawPage)(CGContextRef) = ^(CGContextRef target) {
        [NSGraphicsContext saveGraphicsState];
        @try {
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:target flipped:NO]];
            [self drawPage:page];
        } @finally {
            [NSGraphicsContext restoreGraphicsState];
        }
    };
    BOOL screen = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO].drawingToScreen;
    // A dark preview inverts the page as it is drawn on screen, on white paper.
    if (screen && TSPreviewPagesInverted(self)) {
        TSDrawPDFScreenTilesProcessed(context, ^(CGContextRef target) {
            TSFillPreviewPaper(target, page, self.displayBox, NSColor.whiteColor);
            drawPage(target);
        }, ^CGImageRef(CGImageRef image) { return TSPreviewCreateInvertedImage(image); });
        return;
    }
    if (@available(macOS 27.0, *)) {
        if (screen) {
            TSDrawPDFScreenTiles(context, drawPage);
            return;
        }
    }
    drawPage(context);
}
// added by Terada (until this line)

- (void)previewBackgroundChange: (NSNotification *)notification
{
    [self display];
}


- (void)drawPage:(PDFPage *)page
{
	
	int					pagenumber;
	NSPoint				p;
	int					rotation;
	NSRect				boxRect;
	NSAffineTransform   *transform;
    BOOL				redOvals;
	NSColor				*myColor;
   

    /*
    if (self.useTemporary != nil)
        myBackgroundColor = [[TSColorSupport sharedInstance] colorFromDictionary:self.useTemporary andKey: @"PreviewBackground"];
    else if ((atLeastMojave) && (self.effectiveAppearance.name == NSAppearanceNameDarkAqua))
        myBackgroundColor = [[TSColorSupport sharedInstance] colorFromDictionary:darkColors andKey: @"PreviewBackground"];
    else
        myBackgroundColor = [[TSColorSupport sharedInstance] colorFromDictionary:liteColors andKey: @"PreviewBackground"];
     */
    
    // The theme's paper of pages shown light. Pages shown dark are not filled with it, as
    // Koch chose in 5.58: they are drawn on white, which the luminosity filter makes deep black.
    if ([NSGraphicsContext currentContextDrawingToScreen])
        TSFillPreviewPaper(NSGraphicsContext.currentContext.CGContext, page, self.displayBox, self.previewPaperColor);
    
	// boxRect = [page boundsForBox: [self displayBox]];
	boxRect = [page boundsForBox: kPDFDisplayBoxMediaBox];
	rotation = (int)[page rotation];
    
	// [super drawPage: page];
    
	[NSGraphicsContext saveGraphicsState];
	switch (rotation)
	{
		case 90:
			transform = [NSAffineTransform transform];
			[transform translateXBy: 0 yBy: boxRect.size.width];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];
			break;
            
		case 180:
			transform = [NSAffineTransform transform];
			[transform translateXBy: boxRect.size.width yBy: boxRect.size.height];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];
            
			break;
            
		case 270:
			transform = [NSAffineTransform transform];
			[transform translateXBy: boxRect.size.height yBy: 0];
			[transform rotateByDegrees: 360 - rotation];
			[transform concat];
			break;
	}
    
	// the following draws the background for dataWithPDFInsideRect etc.
	if (![NSGraphicsContext currentContextDrawingToScreen])
	{
		// set a break point here to check the consistency of dataWithPDFInsideRect
		//NSLog(@"In drawRect aRect: %@", NSStringFromRect(aRect));
		NSColor *backColor;
        
        /*
		if ([SUD boolForKey:PdfColorMapKey] && [SUD stringForKey:PdfBack_RKey])
		{
			backColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:PdfBack_RKey]
												  green: [SUD floatForKey:PdfBack_GKey] blue: [SUD floatForKey:PdfBack_BKey]
												  alpha: [SUD floatForKey:PdfBack_AKey]];
			[backColor set];
			NSRectFill(boxRect);
		}
        */
        
        
        if ([SUD boolForKey:PdfColorMapKey])
        {
            backColor = self.myDocument.imageBackgroundColor;
            [backColor set];
            NSRectFill(boxRect);
        }
        
		else
         {
			backColor = [NSColor colorWithCalibratedRed: 1 green: 1 blue: 1 alpha: 0];
			[backColor set];
            NSRectFill(boxRect);
			// NSDrawWindowBackground(boxRect); NO
		}
	}
    
    /*
	else {
		// [PreviewBackgroundColor set];
        [myBackgroundColor set];
		NSRectFill(boxRect);
	}
     */
    
    // NSDrawWindowBackground(boxRect);
    
	[NSGraphicsContext restoreGraphicsState];
	
if ( ! self.myDocument.useConTeXtSyncParser)
{
    [NSGraphicsContext saveGraphicsState];
	// The marks are in page coordinates: they go where PDFKit draws the page in the box shown.
	CGContextConcatCTM(NSGraphicsContext.currentContext.CGContext, [page transformForBox:self.displayBox]);
	
	p.x = 0; p.y = 0;
	pagenumber = (int)[[self document] indexForPage:page];
	[self drawDotsForPage:pagenumber atPoint: p];
	
    int theIndex = (int)[[self document] indexForPage: page];
//	redOvals = [SUD boolForKey: syncWithRedOvalsKey];
    if (self.myDocument.syncWithOvals == 1)
        redOvals = YES;
    else
        redOvals = NO;
    if (drawMark && (theIndex == pageIndexForMark)) {
        int i = 0;
		NSBezierPath *myPath;
        if (oldSync)
			myColor = [NSColor redColor];
		else if (redOvals) {
			myColor = [NSColor redColor];
        }
        
        /*
		else {
			aColor = [NSColor yellowColor];
			myColor = [aColor colorWithAlphaComponent: 0.5];
        }
        */
        else
            myColor = self.myDocument.previewDirectSyncColor;
        
		[myColor set];
        if (oldSync) {
			myPath = [NSBezierPath bezierPathWithOvalInRect: pageBoundsForMark];
			[myPath stroke];
            }
		else while (i < numberSyncRect) {
			if (redOvals) {
				myPath = [NSBezierPath bezierPathWithOvalInRect: syncRect[i]];
                [myPath stroke];
			}
			else {
				myPath = [NSBezierPath bezierPathWithRect: syncRect[i]];
				[myPath fill];
            }
			i++;
		}
	}
    
    
    
	[NSGraphicsContext restoreGraphicsState];
}
    
    [NSGraphicsContext saveGraphicsState];
    NSInteger interpolationValue = [SUD integerForKey: InterpolationValueKey];
    
    if (interpolationValue < 0)
        interpolationValue = 0;
    if (interpolationValue > 4)
        interpolationValue = 4;
    
    // possible values are
    //      NSImageInterpolationDefault = 0
    //      NSImageInterpolationNone = 1
    //      NSImageInterpolationLow = 2
    //      NSImageInterpolationMedium = 4 (correct, not reversed)
    //      NSImageInterpolationHigh = 3 (correct, not reversed)
    
    switch (interpolationValue) {
            
        case 0: [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationDefault];
            break;
    
        case 1: [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationNone];
            break;
    
        case 2: [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationLow];
            break;
    
        case 4: [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationMedium];
            break;
    
        case 3: [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
            break;
    }
    
	[page drawWithBox:[self displayBox]];
    [NSGraphicsContext restoreGraphicsState];
    
   // FIX
if (self.myDocument.useConTeXtSyncParser)
{
    [NSGraphicsContext saveGraphicsState];
    // The marks are in page coordinates: they go where PDFKit draws the page in the box shown.
    CGContextConcatCTM(NSGraphicsContext.currentContext.CGContext, [page transformForBox:self.displayBox]);
    
    p.x = 0; p.y = 0;
    pagenumber = (int)[[self document] indexForPage:page];
    [self drawDotsForPage:pagenumber atPoint: p];
    
    int theIndex1 = (int)[[self document] indexForPage: page];
//    redOvals = [SUD boolForKey: syncWithRedOvalsKey];
    if (self.myDocument.syncWithOvals == 1)
        redOvals = YES;
    else
        redOvals = NO;
    if (drawMark && (theIndex1 == pageIndexForMark)) {
        int i = 0;
        NSBezierPath *myPath;
        if (oldSync)
            myColor = [NSColor redColor];
        else if (redOvals) {
            myColor = [NSColor redColor];
        }
        
   //     else {
   //         aColor = [NSColor yellowColor];
   //         myColor = [aColor colorWithAlphaComponent: 0.5];
  //      }
        else
            myColor = self.myDocument.previewDirectSyncColor;
        
        [myColor set];
      //  if (oldSync) {
        if (oldSync) {
            myPath = [NSBezierPath bezierPathWithOvalInRect: pageBoundsForMark];
            [myPath stroke];
            }
        else while (i < numberSyncRect) {
            {
                if (redOvals) {
                myPath = [NSBezierPath bezierPathWithOvalInRect: syncRect[i]];
                 [myPath stroke];
            }
            else {
                myPath = [NSBezierPath bezierPathWithRect: syncRect[i]];
                [myPath fill];
                }
            }
            i++;
        }
    }
    
    
    
    [NSGraphicsContext restoreGraphicsState];
}
// END FIX

    
	// Set up transform to handle rotated page.
    /*
     switch (rotation)
     {
     case 90:
     transform = [NSAffineTransform transform];
     [transform translateXBy: 0 yBy: boxRect.size.width];
     [transform rotateByDegrees: 360 - rotation];
     [transform concat];
     break;
     
     case 180:
     transform = [NSAffineTransform transform];
     [transform translateXBy: boxRect.size.width yBy: boxRect.size.height];
     [transform rotateByDegrees: 360 - rotation];
     [transform concat];
     
     break;
     
     case 270:
     transform = [NSAffineTransform transform];
     [transform translateXBy: boxRect.size.height yBy: 0];
     [transform rotateByDegrees: 360 - rotation];
     [transform concat];
     break;
     }
     
     
     p.x = 0; p.y = 0;
     pagenumber = [[self document] indexForPage:page];
     [self drawDotsForPage:pagenumber atPoint: p];
     
     
     int theIndex = [[self document] indexForPage: page];
     if (drawMark && (theIndex == pageIndexForMark)) {
     int i = 0;
     NSBezierPath *myPath;
     NSColor *aColor = [NSColor yellowColor];
     NSColor *myColor = [aColor colorWithAlphaComponent: 0.5];
     [myColor set];
     while (i < numberSyncRect) {
     NSBezierPath *myPath = [NSBezierPath bezierPathWithRect: syncRect[i]];
     [myPath fill];
     i++;
     }
     
     
     
     
     
     //		NSBezierPath *myPath = [NSBezierPath bezierPathWithOvalInRect: pageBoundsForMark];
     //		NSColor *myColor = [NSColor redColor];
     //		[myColor set];
     //		[myPath stroke];
     }
     */
    
    [self annotationDrawPage: page];
       
}




#pragma mark =====mouse routines=====

- (BOOL) toolIsMagnification
{
    if ((currentMouseMode != NEW_MOUSE_MODE_MAG_GLASS) && (currentMouseMode != NEW_MOUSE_MODE_MAG_GLASS_L))
        return NO;
    else
        return YES;
}

- (void) fancyMouseDown: (NSEvent *)theEvent
{
    // A click with the magnifying glass leaves a pinned popup in place, as other clicks do (#14).
    [self keepingPinnedLinkPreview:^{ [self fancyMouseDownKeepingPinnedLinkPreview: theEvent]; }];
}

- (void) fancyMouseDownKeepingPinnedLinkPreview: (NSEvent *)theEvent
{
    switch (currentMouseMode)
    {
        case NEW_MOUSE_MODE_MAG_GLASS:
#ifndef SELECTION_SHOUND_PERSIST
            [self cleanupMarquee: YES];
#endif
            [self doMagnifyingGlass: theEvent level: 0];
            break;
        case NEW_MOUSE_MODE_MAG_GLASS_L:
#ifndef SELECTION_SHOUND_PERSIST
            [self cleanupMarquee: YES];
#endif
            [self doMagnifyingGlass: theEvent level: 1];
            break;
    }
}


// A link to a file relative to the PDF goes to the folder of the PDF, not of the clone read for it.
- (void)PDFViewWillClickOnLink:(PDFView *)sender withURL:(NSURL *)url
{
    NSURL *target = TSExternalPDFLinkURL(self.document, url);
    if (!target) return;
    NSString *path = target.isFileURL ? target.path : nil;
    if ([PDFView instancesRespondToSelector:@selector(PDFViewWillClickOnLink:withURL:)])
        [super PDFViewWillClickOnLink:sender withURL:target];
    else if (!target.isFileURL || (path && [[NSFileManager defaultManager] fileExistsAtPath:path]))
        [[NSWorkspace sharedWorkspace] openURL:target];
    else
        NSBeep();
}

// The tool tip of such a link names the same file.
- (NSString *)toolTip:(NSString *)toolTip forLinkAnnotation:(PDFAnnotation *)annotation
{
    return TSExternalPDFLinkToolTip(self.document, annotation, toolTip);
}

 - (void) mouseDown: (NSEvent *) theEvent
{
    TSPreviewPoolAutoscroll(self.documentView.enclosingScrollView.contentView);
    // A pinned popup stays until Escape; an ordinary one goes away.
    if (self.handlingLink) [self killTransientLinkPreview];
    pinnedLinkPreview.selectionIsRecent = NO;
    [self keepingPinnedLinkPreview:^{ [self mouseDownKeepingPinnedLinkPreview: theEvent]; }];
}

// While `block` runs, -cleanupMarquee: leaves a pinned popup in place: clicks in the preview,
// changes of tool, zoom and turning pages keep it, whereas reloading still dismisses it.
- (void) keepingPinnedLinkPreview: (void (^)(void))block
{
    BOOL previous = keepsPinnedLinkPreview;
    keepsPinnedLinkPreview = YES;
    @try {
        block();
    }
    @finally {
        keepsPinnedLinkPreview = previous;
    }
}

- (void) mouseDownKeepingPinnedLinkPreview: (NSEvent *) theEvent
{
    
    // A note is read, or with Option in edit mode written, in TeXShop's own popover (#123).
    if ([self noteMouseDown: theEvent])
    {
        [[self window] makeFirstResponder: self];
        return;
    }

    if ([self annotationMouseDown: theEvent])
    {
        // As a click on the page does below: Delete and Undo then work on the annotation, not on the
        // search field in the drawer, which may have had the keyboard.
        // Leaving the magnification field applies what was typed there, which moves the page under the
        // pointer. The drag then ends: it started from a place that is no longer there.
        PDFPage *pressedPage = [_activeAnnotation page];
        NSPoint press = [self convertPoint: [theEvent locationInWindow] fromView: nil];
        NSPoint before = [self convertPoint: press toPage: pressedPage];
        [[self window] makeFirstResponder: self];
        NSPoint after = [self convertPoint: press toPage: pressedPage];
        if (fabs(after.x - before.x) > 0.5 || fabs(after.y - before.y) > 0.5)
            [self endAnnotationDrag];
        return;
    }
    
    if (drawMark) {
		[self setDrawMark: NO];
		[self display];
	}


	// koch; Dec 5, 2003

	// The next lines fix a strange bug. Suppose the user has chosen the select tool,
	// but then changes to the source window with command-1 and typesets to get back
	// to the preview. Then the select tool is not active. The reason is that
	// pushing the command key calls "flags changed" but releasing it doesn't call
	// "flags changed" because now another window is active. Koch Jan 11, 2006
	if (!([theEvent modifierFlags] & NSEventModifierFlagOption) &&
		!([theEvent modifierFlags] & NSEventModifierFlagCommand) &&
		!([theEvent modifierFlags] & NSEventModifierFlagControl))
		currentMouseMode = mouseMode;
    
	
	if (!([theEvent modifierFlags] & NSEventModifierFlagOption) && ([theEvent modifierFlags] & NSEventModifierFlagCommand)) {
		currentMouseMode = mouseMode;
		[[self window] invalidateCursorRectsForView: self];
		NSPoint thePoint = [theEvent locationInWindow];
		[self doSync: thePoint];
		return;
	}

	if (([self areaOfInterestForMouse: theEvent] &  kPDFLinkArea) != 0) {
		[self cleanupMarquee: YES];
		downOverLink = YES;
		[super mouseDown: theEvent];
		return;
				}


	//	[[self window] makeFirstResponder: [self window]]; // mitsu 1.29b
	[[self window] makeFirstResponder: self];

#ifndef IMMEDIATEMAGNIFY
	if ([theEvent clickCount] >= 2)
	{
		currentMouseMode = NEW_MOUSE_MODE_MAG_GLASS;
		[[self window] invalidateCursorRectsForView: self];
#ifndef SELECTION_SHOUND_PERSIST
		[self cleanupMarquee: YES];
#endif
		[self doMagnifyingGlass: theEvent level:
			((mouseMode==NEW_MOUSE_MODE_MAG_GLASS_L)?1:((mouseMode==NEW_MOUSE_MODE_MAG_GLASS)?0:(-1)))];
	}
	else
#endif
 
    if ([theEvent clickCount] <= 1)
	{
		switch (currentMouseMode)
		{
			case NEW_MOUSE_MODE_SCROLL:
#ifndef SELECTION_SHOUND_PERSIST
				// [self cleanupMarquee: YES];
#endif
				[self scrollByDragging: theEvent];
				break;
#ifndef IMMEDIATEMAGNIFY
			case NEW_MOUSE_MODE_MAG_GLASS:
#ifndef SELECTION_SHOUND_PERSIST
				[self cleanupMarquee: YES];
#endif
				[self doMagnifyingGlass: theEvent level: 0];
				break;
			case NEW_MOUSE_MODE_MAG_GLASS_L:
#ifndef SELECTION_SHOUND_PERSIST
				[self cleanupMarquee: YES];
#endif
				[self doMagnifyingGlass: theEvent level: 1];
				break;
#endif
 			case NEW_MOUSE_MODE_SELECT_PDF:
                
      //       if (atLeastMavericks && [self overView] && [self mouse: [self convertPoint:
                if ([self overView] && [self mouse: [self convertPoint:
                                                    [theEvent locationInWindow] fromView: nil] inRect: [self convertRect:selectedRect fromView: [self documentView]]])
                 [self startDragging: theEvent];
            
            
            else if (self.selRectTimer && [self mouse: [self convertPoint:
							  [theEvent locationInWindow] fromView: nil] inRect: [self convertRect:selectedRect fromView: [self documentView]]])
                
				
					// mitsu 1.29 drag & drop
					// Koch: I commented out the moveSelection choice since it seems to be broken due to sync
					// if (([theEvent modifierFlags] & NSEventModifierFlagCommand) &&
					//					(mouseMode == NEW_MOUSE_MODE_SELECT_PDF))
					//	[self moveSelection: theEvent];
					// else
					[self startDragging: theEvent];
					// end mitsu 1.29
            
            else
                    [self selectARectForMavericks: theEvent];
                
                
        //        else
		//			[self selectARect: theEvent];
                 
				break;
			case NEW_MOUSE_MODE_SELECT_TEXT:
#ifndef SELECTION_SHOUND_PERSIST
				[self cleanupMarquee: YES];
#endif
				[super mouseDown: theEvent];
				break;
		}
	}

}

// ----------------------------------------------------------------------------------------------------------- mouseMoved

/*
 
 The following code contains the start of a series of calls which implement "hovering over links".
 If the user's mouse hovers over a link in the pdf, a window will open showing the corresponding pdf
 near the linked spot. Thus if hyperref is used and the user hovers over a reference in the text, a window
 appears showing the corresponding spot in the bibliography.
 
 The hover code is inactive when the mouse is drawing selection rectangles. Otherwise it is active.
 
 Roughly speaking, this process requires three steps. First the mouse enters a link. Second, after a pause,
 the link window appears. Third, after a further pause, the link window disappears. A PDFView property keeps
 track of these steps: self.handlingLink. If the value of this variable is zero, nothing is happening.
 If this variable is one, we are waiting to show the window. If the variable is 2, the window has been
 shown and we are waiting to close it. Finally, when the window is closed, the variable is reset to zero.
 
 The technology to accomplish this is essentially the same as our magnification technology. An overlay is
 placed over the pdf window. A pdf image is created from the entire linked page. The overlay then draws by
 copying from a rectangle in this image and pasting into a rectangle in the pdf view.
 
 These steps require two timer calls. One is a wait of a second to begin showing the popUp. The other is
 a wait of four seconds before removing the popUp. 
 
 The "hovering over links" code has a few features making life easier for the user. 
 If the mouse is moved to a different link, the original popUp
  immediately disappears and is replaced by a new popUp. If the mouse is moved away from links,
 the popUp  immediately disappears. If the option key is down when the popUp window appears, the popUp
 will remain while the mouse moves, until Escape is pressed.
 
 It is therefore necessary to avoid the following problem. Suppose the mouse is in one link and is then
 moved to a second link. The original popUp will then be removed by just removing the overlay, and an image
 of the second link appears. But then the timer is called which removes the FIRST popup. If we are not careful,
 this timer will remove the second popup, because popups are removed by removing the overlay. So that second
 popUp will show briefly on the screen and then be removed.
 
 To fix this problem, our PDFView object has a property called timerNumber. This timer number is an integer
 between 0 and 5000. Then the system detects a mouse over a link, it increments the timerNumber (where 5000 + 1 = 0).
The system then remembers the new number and sends is to the Timer which will display the popUp, and also 
 to the Timer which will close it. Each of the Timers will only do something if the current timerNumber equals
 the its value when they were created. Therefore, if the popUp for a later link is being created, neither 
 Timer for an older link will run.

 This code begins its work in the "mouseMoved" routine. This routine does other things unrelated to links.
 But first, if the mouse moves outside a link area, but handlingLink > 0, all popups are cancelled and
 handlingLink is set to zero.
 
 Then the routine checks to see if the mouse moved to a spot over a link. If so and self.handlingLink = 0,
 then this routine fires off a timer to put up a window. If so and self.handlingLink > 0, then we are already
 handling a link and nothing needs to be done, unless it is another link: links can touch, as in a table of
 contents, and then the popup of the first link is cancelled and a timer is fired off for the second.
 
*/

- (void) changeLinkPopups
{
    self.skipLinks = ! self.skipLinks;
    [self linkPopupsChanged];
}

- (void) linkPopupsChanged
{
    if (self.skipLinks) {
        [self doKillPopup];
        // Also the popup pinned in the other view of Switch Views (#60).
        [self closeOtherViewPinnedLinkPreview];
    }
}

// Both panes of a document, whenever they first show a PDF, follow the document's Link
// Popups; a view without a document keeps its own.
- (BOOL) skipLinks
{
    TSDocument *document = self.myDocument;
    return document ? !document.linkPopups : _skipLinks;
}

- (void) setSkipLinks: (BOOL)skip
{
    TSDocument *document = self.myDocument;
    if (document)
        document.linkPopups = !skip;
    else
        _skipLinks = skip;
}

// Whether hovering over a link with these modifier keys shows its popup. Control reverses
// Link Popups for the link under the pointer: with Link Popups on it keeps the popup away,
// as on the way to the contextual menu, and with Link Popups off it shows the popup (#30).
- (BOOL) showsLinkPopupsWithModifierFlags: (NSEventModifierFlags)flags
{
    return !self.skipLinks != ((flags & NSEventModifierFlagControl) != 0);
}

/*
- (void) changeAnnotationMenu
{
    self.useAnnotationMenu = ! self.useAnnotationMenu;
}
*/


- (void) increaseTimerNumber
{
    if (self.timerNumber < 5000)
        self.timerNumber = self.timerNumber + 1;
    else
        self.timerNumber = 0;
}


// The cursor that the cursor rects show for the current tool at the event's location.
- (NSCursor *) cursorForToolWithEvent: (NSEvent *) theEvent
{
	switch (currentMouseMode) {
		case NEW_MOUSE_MODE_SCROLL:
			return [NSCursor openHandCursor];
		case NEW_MOUSE_MODE_SELECT_TEXT: {
			PDFAreaOfInterest area = [self areaOfInterestForMouse: theEvent];
			if (area & kPDFLinkArea) return [NSCursor pointingHandCursor];
			if (area & kPDFTextArea) return [NSCursor IBeamCursor];
			return [NSCursor arrowCursor];
		}
		case NEW_MOUSE_MODE_SELECT_PDF:
			if (self.selRectTimer && NSPointInRect([[self documentView] convertPoint: [theEvent locationInWindow] fromView: nil], selectedRect))
				return [NSCursor arrowCursor];
			return [NSCursor crosshairCursor];
		default:
			return [NSCursor arrowCursor];
	}
}

- (void) showToolCursorOutsideLinkPreviewWithEvent: (NSEvent *) theEvent
{
    showsLinkPreviewCursor = NO;
    [[self window] invalidateCursorRectsForView: self];
    [[self cursorForToolWithEvent: theEvent] set];
}

// The link annotation under the event's location, or nil.
- (PDFAnnotation *) linkAnnotationForEvent: (NSEvent *) theEvent
{
    NSPoint point = [self convertPoint: [theEvent locationInWindow] fromView: nil];
    PDFPage *page = [self pageForPoint: point nearest: NO];
    if (!page) return nil;
    PDFAnnotation *annotation = [page annotationAtPoint: [self convertPoint: point toPage: page]];
    return [[annotation type] isEqualToString: @"Link"] ? annotation : nil;
}

// Whether two link annotations are one link: hyperref makes a link broken over lines one
// annotation per line, all going to the same place, and its popup stays across them.
- (BOOL) link: (PDFAnnotation *) link isSameLinkAs: (PDFAnnotation *) other
{
    if (link == other) return YES;
    if (!link || !other) return NO;
    PDFDestination *here = link.destination, *there = other.destination;
    if (here && there)
        return here.page == there.page && NSEqualPoints(here.point, there.point);
    return !here && !there && link.URL && [link.URL isEqual: other.URL];
}

// Whether the event's location lies in the gap between two lines of the link whose popup is to
// come or shown: between two of its annotations one above the other, no more than a little
// leading apart, across the width of both. The pointer crosses that gap going from one line of
// a link broken over lines to the next, and its popup stays.
- (BOOL) eventIsBetweenLinesOfHoveredLink: (NSEvent *) theEvent
{
    PDFAnnotation *hovered = hoveredLink;
    PDFPage *page = hovered.page;
    if (!hovered || !page) return NO;
    NSPoint inView = [self convertPoint: [theEvent locationInWindow] fromView: nil];
    if ([self pageForPoint: inView nearest: NO] != page) return NO;
    NSPoint point = [self convertPoint: inView toPage: page];
    NSMutableArray<PDFAnnotation *> *lines = [NSMutableArray array];
    for (PDFAnnotation *annotation in page.annotations)
        if ([[annotation type] isEqualToString: @"Link"] && [self link: annotation isSameLinkAs: hovered])
            [lines addObject: annotation];
    for (PDFAnnotation *first in lines)
        for (PDFAnnotation *second in lines) {
            NSRect upper = first.bounds, lower = second.bounds;
            CGFloat gap = NSMinY(upper) - NSMaxY(lower);
            if (first == second || gap < 0 || gap > 4) continue;
            if (point.x >= MIN(NSMinX(upper), NSMinX(lower)) && point.x <= MAX(NSMaxX(upper), NSMaxX(lower))
                && point.y >= NSMaxY(lower) && point.y <= NSMinY(upper))
                return YES;
        }
    return NO;
}

// Starts the wait before the popup of the link under the event's location appears.
- (void) waitForLinkPreviewWithEvent: (NSEvent *) theEvent link: (PDFAnnotation *) link
{
    [self increaseTimerNumber];
    hoveredLink = link;
    NSNumber *timerNumberObject = [NSNumber numberWithInteger: self.timerNumber];
    self.handlingLink = 1;
    NSPoint mouseLocation = [NSEvent mouseLocation];
    NSValue *mouseLocationValue = [NSValue valueWithPoint: mouseLocation];
    NSArray *info = [NSArray arrayWithObjects: timerNumberObject, mouseLocationValue, theEvent, nil];
    [NSTimer scheduledTimerWithTimeInterval:0.2
                                     target:self
                                   selector:@selector(handleLink:)
                                   userInfo:info
                                    repeats:NO];
}

- (void) mouseMoved: (NSEvent *) theEvent
{
    // On macOS 26 and later the pages run under the title bar and the toolbar. A pointer
    // there is over them, not over the page: a link under them shows no popup, and the
    // tool does not show its cursor (#44).
    if (TSDocumentWindowPointIsUnderToolbar(self.window, theEvent.locationInWindow)) {
        if (self.handlingLink > 0) [self killTransientLinkPreview];
        if (! pointerIsUnderToolbar) {
            pointerIsUnderToolbar = YES;
            showsLinkPreviewCursor = NO;
            [[NSCursor arrowCursor] set];
        }
        return;
    }
    pointerIsUnderToolbar = NO;

    // A pinned popup shows how it can be moved or resized. The pointer has left any link
    // there, so a popup it would show goes away.
    NSCursor *previewCursor = [pinnedLinkPreview cursorAtPoint:
        [self.documentView convertPoint:theEvent.locationInWindow fromView:nil]];
    if (previewCursor) {
        if (self.handlingLink) [self killTransientLinkPreview];
        [previewCursor set];
        showsLinkPreviewCursor = YES;
        return;
    }
    // Leaving a pinned popup, however fast, shows the tool's cursor again.
    if (showsLinkPreviewCursor)
        [self showToolCursorOutsideLinkPreviewWithEvent: theEvent];
    
// A popup shown with Control while Link Popups is off goes away like any other. A pinned
// popup does not keep other links from showing theirs (#35).
if (self.handlingLink > 0 || [self showsLinkPopupsWithModifierFlags: [theEvent modifierFlags]])
    
    {
        
        
        BOOL inLink = (([self areaOfInterestForMouse: theEvent] &  kPDFLinkArea) != 0);
        PDFAnnotation *link = inLink ? [self linkAnnotationForEvent: theEvent] : nil;

        if ( (! inLink) && (self.handlingLink > 0) && (mouseMode != 5)
            && ![self eventIsBetweenLinesOfHoveredLink: theEvent]) {
            // [self increaseTimerNumber];
            [self killTransientLinkPreview]; // sets handlingLink to 0
        }
        // The links of a table of contents touch one another, so the pointer goes from one
        // to the next without leaving them. The popup of the link it leaves goes away, and
        // the next link shows its own after the usual wait, when popups are shown for it.
        else if (inLink && (self.handlingLink > 0) && (mouseMode != 5) && link && link != hoveredLink
                 && ![self link: link isSameLinkAs: hoveredLink]) {
            [self killTransientLinkPreview];
            if ([self showsLinkPopupsWithModifierFlags: [theEvent modifierFlags]])
                [self waitForLinkPreviewWithEvent: theEvent link: link];
        }


        else if (inLink && (self.handlingLink == 0) && (mouseMode != 5)) {
            [self waitForLinkPreviewWithEvent: theEvent link: link];
        }

    }
    
    
    
    /*
	if (mouseMode == NEW_MOUSE_MODE_SELECT_TEXT) {
		[super mouseMoved: theEvent];
	}
    
   
	else if (downOverLink) {
        ; //[super mouseMoved: theEvent];
	}
	else if (([self areaOfInterestForMouse: theEvent] & kPDFLinkArea) != 0) {
        ; // [[NSCursor pointingHandCursor] set];
        }
   
        else */
    if (([self areaOfInterestForMouse: theEvent] & kPDFPageArea) != 0) {
		switch (mouseMode) {
			case NEW_MOUSE_MODE_SCROLL:
				[[NSCursor openHandCursor] set];
				break;

			case NEW_MOUSE_MODE_SELECT_PDF:
				[[NSCursor crosshairCursor] set];
				break;
			case NEW_MOUSE_MODE_MAG_GLASS:
			case NEW_MOUSE_MODE_MAG_GLASS_L:
				[[NSCursor arrowCursor] set];
				break;
		}
	}
	else {
        [super mouseMoved: theEvent];
	}
}

/*
- (void)handleLink: (NSTimer *) theTimer
{
    
    NSPoint         mouseDownLoc, mouseLocDocumentView;
    PDFPage         *activePage;
    NSPoint         pagePoint;
    PDFAnnotation   *theAnnotation;
    NSURL           *theURL;
    PDFDestination  *theDestination;
    PDFPage         *linkedPage;
    NSPoint         linkedPoint;
    NSRect          aRect, bRect, vRect;
    NSInteger       H = 120, W = 400;
    NSInteger       leftSide, rightSide;
    NSRect          pageBounds;
    BOOL            largerSize, pushUp, longTerm;
    
    largerSize = NO;
    pushUp = NO;
  //  longTerm = NO;
    
    NSNumber *timerNumberObject = (NSNumber *)theTimer.userInfo[0];
    NSInteger aTimerNumber = [(NSNumber *)theTimer.userInfo[0] integerValue];
    if (aTimerNumber != self.timerNumber)
        return;
    NSPoint originalPoint = [(NSValue *)theTimer.userInfo[1] pointValue];
    NSEvent *theEvent = (NSEvent *)theTimer.userInfo[2];
    NSPoint currentPoint = [NSEvent mouseLocation];
    
    if ((fabs(originalPoint.x - currentPoint.x) > 30) || (fabs(originalPoint.y - currentPoint.y) > 30))
    {
        self.handlingLink = 0;
        return;
    }
    
    mouseDownLoc = [self convertPoint: [theEvent locationInWindow] fromView: NULL]; // in PDFView
    mouseLocDocumentView = [[self documentView] convertPoint: [theEvent locationInWindow] fromView:nil]; // DocumentView
    
    activePage = [self pageForPoint: mouseDownLoc nearest: YES];
    pagePoint = [self convertPoint: mouseDownLoc toPage: activePage];
    theAnnotation = [activePage annotationAtPoint: pagePoint];
    NSString *theType = [theAnnotation type];
    if ([theType isEqualToString: @"Link"]) {
        theURL = [(PDFAnnotationLink *)theAnnotation URL]; // we will do nothing if it is a link to an external page
        theDestination = [(PDFAnnotationLink *)theAnnotation destination];
        if (theDestination) {
            linkedPage = [theDestination page];
            pageBounds = [linkedPage boundsForBox: kPDFDisplayBoxMediaBox];
            linkedPoint = [theDestination point];
            // NSLog(@"The value is %f", linkedPoint.x);
            
            if ([[NSApp currentEvent] modifierFlags] & NSEventModifierFlagCommand)
                largerSize = YES;
            if ([[NSApp currentEvent] modifierFlags] & NSEventModifierFlagShift)
                pushUp = YES;
            if ([[NSApp currentEvent] modifierFlags] & NSEventModifierFlagOption)
                self.globalLongTerm = YES;
            
            // aRect = where text comes from
            if (linkedPoint.x < (pageBounds.size.width / 2))
            {
                aRect.origin.x =  linkedPoint.x - 5 ;
                aRect.origin.y = linkedPoint.y - H + 10   ;
                aRect.size.height = H;
                aRect.size.width = W;
                
                if (largerSize) {
                   // aRect.origin.x =  linkedPoint.x - 5 ;
                    aRect.origin.x =  linkedPoint.x - 10 ;
                    aRect.origin.y = linkedPoint.y - 3 * H  +10  ;
                    aRect.size.height =  3 * H;
                    //aRect.size.width = 1.1 * W;
                    aRect.size.width = 1.1 * W + 5;
                    }
            }
            else
            {
                aRect.origin.x =  linkedPoint.x - W - 5;
                aRect.origin.y = linkedPoint.y - H * 0.6; //0.6;
                aRect.size.height = H;
                aRect.size.width = W;
                
                if (largerSize) {
                   // aRect.origin.x =  linkedPoint.x - 5 ;
                    aRect.origin.x =  linkedPoint.x - W - 10 ;
                    aRect.origin.y = linkedPoint.y - 3 * H * 0.2  -10  ;
                    aRect.size.height =  3 * H;
                    //aRect.size.width = 1.1 * W;
                    aRect.size.width = 1.1 * W + 5;
                    }
            }
            
               
            
            
            
            // bRect = position on viewing screen
            bRect.origin.x = mouseLocDocumentView.x + 10;
            bRect.origin.y = mouseLocDocumentView.y - 2 * H / 3.0 - 10;
            bRect.size.height = 2 * H / 3.0;
            bRect.size.width = 2 * W / 3.0;
            if (pushUp)
                bRect.origin.y = bRect.origin.y + bRect.size.height + 10;
            
            if (largerSize) {
                bRect.origin.x = mouseLocDocumentView.x - 5;
                bRect.origin.y = mouseLocDocumentView.y  - 3 * H - 10 ;
                bRect.size.height = 3 * H ;
                // bRect.size.width = 1.1 * W ;
                bRect.size.width = 1.1 * W + 5;
                if (pushUp)
                    bRect.origin.y = bRect.origin.y + bRect.size.height + 10;
                }
            
            
            
            
            // Now make Tristan Hubsch modification
            
            vRect = [self documentView].visibleRect;
            leftSide = vRect.origin.x;
            rightSide = vRect.origin.x + vRect.size.width;
            if (bRect.origin.x < (leftSide + 5))
                bRect.origin.x = leftSide + 5;
            else if (bRect.origin.x + bRect.size.width > (rightSide - 5))
                bRect.origin.x = rightSide - 5 - bRect.size.width;
             
            
            NSData	*myData = [linkedPage dataRepresentation];
            NSImage *myImageNew = [[NSImage alloc] initWithData: myData];
            OverView *theOverView = [[OverView alloc] initWithFrame: [[self documentView] frame] ];
            if (self.overView) {
                [self.overView removeFromSuperview];
                self.overView = nil;
            }
            self.overView =  theOverView;
            [[self documentView] addSubview: [self overView]];
            
            [[self overView] setDrawRubberBand: NO];
            [[self overView] setDrawMagnifiedRect: NO];
            [[self overView] setDrawMagnifiedImage: YES];
            [[self overView] setSelectionRect: bRect];
            [[self overView] setMagnifiedRect: aRect];
            [[self overView] setMagnifiedImage: myImageNew];
            [[self overView] setNeedsDisplayInRect: [[self documentView] visibleRect]];
            
            // theSelection = [linkedPage selectionForRect: aRect];
            // outputString = [theSelection string];
            // if (outputString)
            // NSLog(outputString);
            self.handlingLink = 2;
            NSArray *info = [NSArray arrayWithObjects: timerNumberObject, nil];
            [NSTimer scheduledTimerWithTimeInterval:4.0
                                             target:self
                                           selector:@selector(killPopup:)
                                           userInfo:info
                                            repeats:NO];
            
            return;
            
        }
        else    self.handlingLink = 0;
    }
    
    // [self doKillPopup];
}
*/

- (void)handleLink: (NSTimer *) theTimer
{
    
    NSPoint         mouseDownLoc, mouseLocDocumentView;
    PDFPage         *activePage;
    NSPoint         pagePoint;
    PDFAnnotation   *theAnnotation;
    PDFDestination  *theDestination;
    PDFPage         *linkedPage;
    NSPoint         linkedPoint;
    NSRect          aRect, bRect;
    BOOL            largerSize, pushUp;
    
    largerSize = NO;
    pushUp = NO;
    
    NSNumber *timerNumberObject = (NSNumber *)theTimer.userInfo[0];
    NSInteger aTimerNumber = [(NSNumber *)theTimer.userInfo[0] integerValue];
    NSEventModifierFlags modifiers = [[NSApp currentEvent] modifierFlags];
    if (aTimerNumber != self.timerNumber || self.handlingLink != 1 || !self.window)
        return;
    // Control, held when the popup would appear, shows it with Link Popups off and keeps it
    // away with Link Popups on.
    if (![self showsLinkPopupsWithModifierFlags: modifiers]) {
        self.handlingLink = 0;
        return;
    }
    NSPoint originalPoint = [(NSValue *)theTimer.userInfo[1] pointValue];
    NSEvent *theEvent = (NSEvent *)theTimer.userInfo[2];
    NSPoint currentPoint = [NSEvent mouseLocation];
    
    if ((fabs(originalPoint.x - currentPoint.x) > 30) || (fabs(originalPoint.y - currentPoint.y) > 30))
    {
        self.handlingLink = 0;
        return;
    }
    // On macOS 26 and later the pages run under the title bar and the toolbar. A pointer that
    // has gone on to them is no longer over the link, though it is still close to it (#44).
    if (TSDocumentWindowPointIsUnderToolbar(self.window, [self.window convertPointFromScreen: currentPoint]))
    {
        self.handlingLink = 0;
        return;
    }
    
    mouseDownLoc = [self convertPoint: [theEvent locationInWindow] fromView: NULL]; // in PDFView
    mouseLocDocumentView = [[self documentView] convertPoint: [theEvent locationInWindow] fromView:nil]; // DocumentView
    
    activePage = [self pageForPoint: mouseDownLoc nearest: YES];
    pagePoint = [self convertPoint: mouseDownLoc toPage: activePage];
    theAnnotation = [activePage annotationAtPoint: pagePoint];
    NSString *theType = [theAnnotation type];
    if ([theType isEqualToString: @"Link"]) {
        theDestination = [(PDFAnnotationLink *)theAnnotation destination];
        if (theDestination) {
            linkedPage = [theDestination page];
            NSSize imageSize;
            CGAffineTransform pageTransform;
            if (!TSLinkPreviewPageGeometryInBox(linkedPage, self.displayBox, &imageSize, &pageTransform)) {
                self.handlingLink = 0;
                return;
            }
            linkedPoint = TSLinkPreviewDestinationPoint([theDestination point], imageSize, pageTransform);

            if (modifiers & NSEventModifierFlagCommand)
                largerSize = YES;
            if (modifiers & NSEventModifierFlagShift)
                pushUp = YES;

            
            
             
            NSView *documentView = self.documentView;
            NSRect textBounds = NSZeroRect;
            if (isfinite(linkedPoint.x) && isfinite(linkedPoint.y))
                textBounds = TSLinkPreviewColumnBounds(linkedPage, imageSize, pageTransform,
                    TSLinkPreviewTextBounds(linkedPage, imageSize, linkedPoint, pageTransform, largerSize));
            if (!TSLinkPreviewHasHorizontalDestination([theDestination point], pageTransform) &&
                !NSIsEmptyRect(textBounds))
                linkedPoint.x = NSMinX(textBounds);
            // In the continuous displays the popup stays below the link, or above it with Shift,
            // even where part of it falls outside the window, so that it does not cover the text
            // around the link (#14).
            PDFDisplayMode displayMode = self.displayMode;
            BOOL keepSide = displayMode == kPDFDisplaySinglePageContinuous ||
                            displayMode == kPDFDisplayTwoUpContinuous;
            // There the popup also goes on with the next page below the linked one, as the
            // display does, so that a statement broken by a page break can be read on (#14).
            PDFDocument *linkedDocument = linkedPage.document;
            NSUInteger linkedIndex = linkedDocument ? [linkedDocument indexForPage:linkedPage] : NSNotFound;
            PDFPage *nextPage = nil;
            NSSize nextSize;
            CGAffineTransform nextTransform;
            if (keepSide && linkedIndex != NSNotFound && linkedIndex + 1 < linkedDocument.pageCount) {
                nextPage = [linkedDocument pageAtIndex:linkedIndex + 1];
                if (!TSLinkPreviewPageGeometryInBox(nextPage, self.displayBox, &nextSize, &nextTransform)) nextPage = nil;
            }
            NSSize previewSize = imageSize;
            NSRect pageRects[2] = {NSMakeRect(0, 0, imageSize.width, imageSize.height), NSZeroRect};
            if (nextPage) {
                previewSize = TSLinkPreviewStrip(imageSize, nextSize, &pageRects[0], &pageRects[1]);
                linkedPoint.x += NSMinX(pageRects[0]);
                linkedPoint.y += NSMinY(pageRects[0]);
                if (!NSIsEmptyRect(textBounds))
                    textBounds = NSOffsetRect(textBounds, NSMinX(pageRects[0]), NSMinY(pageRects[0]));
            }
            // The popup is laid out in the part of the pages below the toolbar (#44).
            if (!TSLinkPreviewRects(previewSize, linkedPoint, textBounds,
                                    TSDocumentWindowRectBelowToolbar(documentView, documentView.visibleRect),
                                    mouseLocDocumentView, largerSize, pushUp, documentView.isFlipped,
                                    keepSide, &aRect, &bRect)) {
                self.handlingLink = 0;
                return;
            }
            NSArray<PDFPage *> *previewPages = nextPage ? @[linkedPage, nextPage] : @[linkedPage];
            // The pages in the box the Preview shows (Preview › Page Box).
            NSImage *myImageNew = nextPage ? TSLinkPreviewStripImageInBox(previewPages, pageRects, previewSize, self.displayBox)
                                           : TSLinkPreviewImageInBox(linkedPage, self.displayBox, imageSize);
            if (!myImageNew) { self.handlingLink = 0; return; }
            if (self.overView) {
                [self.overView removeFromSuperview];
                self.overView = nil;
            }
            [linkPreview removeFromSuperview];
            linkPreview = [[TSLinkPreviewView alloc] initWithFrame:bRect image:myImageNew source:aRect
                                                          pageSize:previewSize pages:previewPages
                                                         pageRects:pageRects box:self.displayBox];
            // Settings can leave out the page number in the corner (#14).
            if (linkedPage.label.length && [SUD boolForKey: LinkPopupPageLabelKey])
                linkPreview.pageLabel = [NSString stringWithFormat:NSLocalizedString(@"Page %@",
                    @"Page label in the corner of a link popup; %@ is the page label given in the PDF"), linkedPage.label];
            __weak MyPDFKitView *weakView = self;
            linkPreview.usesHandTool = ^BOOL {
                MyPDFKitView *view = weakView;
                return view && view->mouseMode == NEW_MOUSE_MODE_SCROLL;
            };
            [documentView addSubview:linkPreview];
            
            // theSelection = [linkedPage selectionForRect: aRect];
            // outputString = [theSelection string];
            // if (outputString)
            // NSLog(outputString);
            self.handlingLink = 2;
            [self observeLinkPreviewEvents];
            NSArray *info = [NSArray arrayWithObjects: timerNumberObject, nil];
            [NSTimer scheduledTimerWithTimeInterval:4.0
                                             target:self
                                           selector:@selector(killPopup:)
                                           userInfo:info
                                            repeats:NO];
            // Option, held when the popup appears, pins it.
            if ([NSEvent modifierFlags] & NSEventModifierFlagOption)
                [self pinLinkPreview];
            
            return;
            
        }
        else    self.handlingLink = 0;
    }
    
    // [self doKillPopup];
}





// Links whose target hovering shows in a popup, which replaces PDFKit's tool tip (#17).
// Control reverses Link Popups here too, and a popup of the link under the pointer that is
// still to come or on screen keeps the tool tip away (#30).
- (BOOL)showsLinkPreviewForAnnotation:(PDFAnnotation *)annotation
{
    BOOL showsPopups = [self showsLinkPopupsWithModifierFlags: [NSEvent modifierFlags]] ||
                       self.handlingLink != 0;
    return showsPopups && mouseMode != NEW_MOUSE_MODE_SELECT_PDF &&
           [annotation.type isEqualToString:@"Link"] && annotation.destination != nil;
}

// Observe only this window; hovering must not steal keyboard focus from its controls.
- (NSEvent *)handleLinkPreviewEvent:(NSEvent *)event
{
    if (!self.window || event.window != self.window)
        return event;
    // Option, pressed while a popup is shown, pins it.
    if (event.type == NSEventTypeFlagsChanged && (event.modifierFlags & NSEventModifierFlagOption)
        && self.handlingLink == 2 && linkPreview)
        [self pinLinkPreview];
    if (pinnedLinkPreview && event.type == NSEventTypeKeyDown
        && !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl
                                    | NSEventModifierFlagOption | NSEventModifierFlagShift))
        && [event.charactersIgnoringModifiers isEqualToString:@"\033"]) {
        // Escape dismisses the pinned popup of the active part only, the part clicked last,
        // which Back and Forward and the toolbar also work with. Both parts of a split window
        // watch Escape; the other one leaves it alone (#14).
        if (![self isActivePreviewPart])
            return event;
        [self closePinnedLinkPreview];
        return nil;
    }
    return event;
}

// Whether this is the part of its window that the toolbar, Back and Forward and Escape work
// with: the part clicked last of a split window, and the only part of an unsplit one.
- (BOOL)isActivePreviewPart
{
    MyPDFKitView *active = (MyPDFKitView *)self.myPDFWindow.activeView;
    return active == self || ![active isKindOfClass:[MyPDFKitView class]] || active.window != self.window;
}

// Keyboard events are watched while this part shows a popup or has one pinned.
- (void)observeLinkPreviewEvents
{
    if (!linkPreview && !pinnedLinkPreview) {
        if (linkPreviewEventMonitor) {
            [NSEvent removeMonitor:linkPreviewEventMonitor];
            linkPreviewEventMonitor = nil;
        }
        [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowWillCloseNotification object:nil];
        return;
    }
    if (linkPreviewEventMonitor) return;
    __weak MyPDFKitView *weakSelf = self;
    linkPreviewEventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:
        NSEventMaskKeyDown | NSEventMaskFlagsChanged handler:^NSEvent *(NSEvent *event) {
            MyPDFKitView *view = weakSelf;
            return view ? [view handleLinkPreviewEvent:event] : event;
        }];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(linkPreviewWindowWillClose:)
        name:NSWindowWillCloseNotification object:self.window];
}

// A closed Preview keeps its pinned popups: Command-1 shows it again as it was closed, while its
// PDF has not changed (#70). The popup shown by hovering goes.
- (void)linkPreviewWindowWillClose:(NSNotification *)notification
{
    [self killTransientLinkPreview];
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow
{
    if (newWindow != self.window && (self.handlingLink || pinnedLinkPreview)) [self doKillPopup];
    [super viewWillMoveToWindow:newWindow];
}

- (void)cleanupMarqueeKeepingPinnedLinkPreview
{
    [self keepingPinnedLinkPreview:^{ [self cleanupMarquee: YES]; }];
}

- (BOOL)hasPinnedLinkPreview
{
    return pinnedLinkPreview.superview != nil;
}

- (BOOL)pinnedLinkPreviewContainsWindowPoint:(NSPoint)point
{
    if (![self hasPinnedLinkPreview] || pinnedLinkPreview.window != self.window) return NO;
    NSView *documentView = pinnedLinkPreview.superview;
    NSPoint local = [documentView convertPoint:point fromView:nil];
    return NSPointInRect(local, TSDocumentWindowRectBelowToolbar(documentView, documentView.visibleRect))
        && NSPointInRect(local, pinnedLinkPreview.frame);
}

- (TSLinkPreviewView *)detachPinnedLinkPreviewWithWindowFrame:(NSRect *)frame
{
    if (![self hasPinnedLinkPreview]) return nil;
    TSLinkPreviewView *preview = pinnedLinkPreview;
    if (frame) *frame = [preview.superview convertRect:preview.frame toView:nil];
    [preview removeFromSuperview];
    pinnedLinkPreview = nil;
    [self doKillPopup];
    return preview;
}

// Puts a pinned popup in this part at a frame given in window coordinates.
- (void)showPinnedLinkPreviewsInDisplayBox
{
    [pinnedLinkPreview showBox:self.displayBox];
    [otherViewPinnedLinkPreview showBox:self.displayBox];
}

- (BOOL)placePinnedLinkPreview:(TSLinkPreviewView *)preview windowFrame:(NSRect)frame
{
    NSView *documentView = self.documentView;
    if (!preview || !documentView || [self hasPinnedLinkPreview]) return NO;
    if (self.handlingLink) [self killTransientLinkPreview];
    // A popup from the other view of Switch Views, another part or a former launch shows the box this
    // view shows, at the same place on its pages.
    [preview showBox:self.displayBox];
    pinnedLinkPreview = preview;
    __weak MyPDFKitView *weakView = self;
    pinnedLinkPreview.usesHandTool = ^BOOL {
        MyPDFKitView *view = weakView;
        return view && view->mouseMode == NEW_MOUSE_MODE_SCROLL;
    };
    [documentView addSubview:pinnedLinkPreview];
    pinnedLinkPreview.frame = [documentView convertRect:frame fromView:nil];
    pinnedLinkPreview.pinned = YES;
    [self observeLinkPreviewEvents];
    [self previewStateChanged];
    return YES;
}

- (void)attachPinnedLinkPreview:(TSLinkPreviewView *)preview windowFrame:(NSRect)frame
{
    if ([self placePinnedLinkPreview:preview windowFrame:frame])
        [self keepPinnedLinkPreviewInView];
}

- (void)showCopyOfPinnedLinkPreviewOfView:(MyPDFKitView *)other
{
    TSLinkPreviewView *source = other->pinnedLinkPreview;
    if (![other hasPinnedLinkPreview] || other.document != self.document || !self.document) return;
    // The page under its upper left corner, as the popup keeps its place (#56).
    NSRect frame = [other convertRect:source.frame fromView:source.superview];
    NSPoint corner = NSMakePoint(NSMinX(frame), other.isFlipped ? NSMinY(frame) : NSMaxY(frame));
    PDFPage *page = [other pageForPoint:corner nearest:YES];
    if (!page) return;
    NSRect onPage = [other convertRect:frame toPage:page];
    NSRect here = [self convertRect:[self convertRect:onPage fromPage:page] toView:nil];
    [self placePinnedLinkPreview:[source copyWithFrame:source.frame] windowFrame:here];
}


// A popup away from its place goes back to it when its page is shown again, as after turning
// a page back to it (#35); otherwise it is kept in view.
- (void)keepPinnedLinkPreviewInView
{
    if (![self hasPinnedLinkPreview]) return;
    if (![pinnedLinkPreview returnToPlaceIfAway]) [pinnedLinkPreview keepInView];
}

// Going to another place keeps the pinned popup of the part that goes there (#35): it stays at
// its place on its page, as when the preview is scrolled or zoomed, and is brought into view
// only when its page is no longer shown. Escape dismisses it. The place is taken before the move;
// every way to go to another place finishes its move while it handles the event, so the popup
// returns to its place right after that, in the next pass of the main queue.
- (void)keepPinnedLinkPreviewThroughMove
{
    // Another popup pinned while an earlier move still holds the place of the one it replaced:
    // that move no longer belongs to the popup shown, so this move takes the new one's place.
    if (pinnedLinkPreviewMovePending && movingPinnedLinkPreview != pinnedLinkPreview) {
        pinnedLinkPreviewMovePending = NO;
        keepsPinnedLinkPreviewOnPage = NO;
    }
    if (![self beginKeepingPinnedLinkPreviewOnPage]) return;
    pinnedLinkPreviewMovePending = YES;
    NSUInteger move = ++pinnedLinkPreviewMoveCount;
    TSLinkPreviewView *kept = pinnedLinkPreview;
    movingPinnedLinkPreview = kept;
    __weak MyPDFKitView *weakSelf = self;
    __weak TSLinkPreviewView *weakKept = kept;
    dispatch_async(dispatch_get_main_queue(), ^{
        MyPDFKitView *view = weakSelf;
        // A later move, or a popup pinned in the meantime, has taken over.
        if (!view || !view->pinnedLinkPreviewMovePending || view->pinnedLinkPreviewMoveCount != move) return;
        view->pinnedLinkPreviewMovePending = NO;
        view->movingPinnedLinkPreview = nil;
        TSLinkPreviewView *preview = weakKept;
        if (preview && view->pinnedLinkPreview == preview)
            [view endKeepingPinnedLinkPreviewOnPage: YES];
        else
            view->keepsPinnedLinkPreviewOnPage = NO;
    });
}

// Pins the popup shown by hovering. It replaces a popup pinned before in this part. The
// pointer is still over its link, which shows no other popup until the pointer leaves it,
// and the popup no longer times out.
- (void)pinLinkPreview
{
    if (!linkPreview) return;
    [pinnedLinkPreview removeFromSuperview];
    pinnedLinkPreview = linkPreview;
    linkPreview = nil;
    pinnedLinkPreview.pinned = YES;
    [self increaseTimerNumber];
    [self previewStateChanged];
}

// Closes the popup shown by hovering, or one still to come; a pinned popup stays.
- (void)killTransientLinkPreview
{
    // Invalidate a pending show timer as well as the previous popup's timeout.
    [self increaseTimerNumber];
    [linkPreview removeFromSuperview];
    linkPreview = nil;
    [self.overView removeFromSuperview];
    self.overView = nil;
    self.handlingLink = 0;
    [self observeLinkPreviewEvents];
}

- (void)closePinnedLinkPreview
{
    if (!pinnedLinkPreview) return;
    [pinnedLinkPreview removeFromSuperview];
    pinnedLinkPreview = nil;
    [self observeLinkPreviewEvents];
    [self previewStateChanged];
}

// Closes both popups.
- (void)doKillPopup
{
    [self closePinnedLinkPreview];
    [self killTransientLinkPreview];
}

- (void)killPopup:(NSTimer *)theTimer
{
    NSInteger aTimerNumber = [(NSNumber *)theTimer.userInfo[0] integerValue];
    if (aTimerNumber != self.timerNumber || self.handlingLink != 2) return;
    [self killTransientLinkPreview];
}


// --------------------------------------------------------------------------------------------------------- mouseDragged

- (void) mouseDragged: (NSEvent *) theEvent
{
    
    if (_pressedNote != nil)
        return;

    if ([self annotationMouseDragged: theEvent])
       return;
    
 	if (downOverLink) {
		[super mouseDragged: theEvent];
		return;
	}

	switch (mouseMode) {

		case NEW_MOUSE_MODE_SCROLL:				break;

		case NEW_MOUSE_MODE_SELECT_TEXT:	    [super mouseDragged: theEvent];
												break;

		case NEW_MOUSE_MODE_MAG_GLASS:			break;

		case NEW_MOUSE_MODE_MAG_GLASS_L:		break;

		case NEW_MOUSE_MODE_SELECT_PDF:			break;

	}

/*
	if ([(MyPDFDocument *)_controller mode] == kViewPDFMode)
	{
		[super mouseDragged: theEvent];
		return;
	}

	// Handle edit mode.
	if ((_partHit != -1) && (_selectedAnnotation))
	{
		NSPoint		mouseDragLocation;
		NSRect		newBounds;

		// Mouse in display view coordinates.
		mouseDragLocation = [self convertPoint: [theEvent locationInWindow] fromView: NULL];

		// Redraw old location.
		[self setNeedsDisplayInRect: [self convertRect: [_selectedAnnotation bounds] fromPage:
				[_selectedAnnotation page]]];

		switch (_partHit)
		{
			case 0:
			newBounds = _oldAnnotationBounds;
			newBounds.origin.x += mouseDragLocation.x - _mouseDownLocation.x;
			newBounds.size.width -= mouseDragLocation.x - _mouseDownLocation.x;
			[_selectedAnnotation setBounds: newBounds];
			break;

			case 1:
			newBounds = _oldAnnotationBounds;
			newBounds.size.width += mouseDragLocation.x - _mouseDownLocation.x;
			[_selectedAnnotation setBounds: newBounds];
			break;

			case 2:
			newBounds = _oldAnnotationBounds;
			newBounds.origin.y += mouseDragLocation.y - _mouseDownLocation.y;
			newBounds.size.height -= mouseDragLocation.y - _mouseDownLocation.y;
			[_selectedAnnotation setBounds: newBounds];
			break;

			case 3:
			newBounds = _oldAnnotationBounds;
			newBounds.size.height += mouseDragLocation.y - _mouseDownLocation.y;
			[_selectedAnnotation setBounds: newBounds];
			break;

			case 4:
			newBounds = _oldAnnotationBounds;
			newBounds.origin.x += mouseDragLocation.x - _mouseDownLocation.x;
			newBounds.origin.y += mouseDragLocation.y - _mouseDownLocation.y;
			[_selectedAnnotation setBounds: newBounds];
			break;

			default:
			break;
		}

		// Redraw new location.
		[self setNeedsDisplayInRect: [self convertRect: [_selectedAnnotation bounds] fromPage:
				[_selectedAnnotation page]]];
	}
*/
}

// -------------------------------------------------------------------------------------------------------------- mouseUp

- (void) mouseUp: (NSEvent *) theEvent
{
    
    if ([self noteMouseUp: theEvent])
        return;

    if ([self annotationMouseUp: theEvent])
        return;
   
    
	if (downOverLink) {
		downOverLink = NO;
		if (([self areaOfInterestForMouse: theEvent] &  kPDFLinkArea) != 0) {
			// Following an internal link goes to another place: the pinned popup of this part
			// stays on its page. A link to a URL or to another file leaves this part where it is (#35).
			if ([self internalLinkDestinationAtPoint: [self convertPoint: [theEvent locationInWindow] fromView: nil]])
				[self keepPinnedLinkPreviewThroughMove];
			[super mouseUp: theEvent];
		}
		return;
	}


	switch (mouseMode) {

		case NEW_MOUSE_MODE_SCROLL:				break;

		case NEW_MOUSE_MODE_SELECT_TEXT:		[super mouseUp: theEvent];
												break;

		case NEW_MOUSE_MODE_MAG_GLASS:			break;

		case NEW_MOUSE_MODE_MAG_GLASS_L:		break;

		case NEW_MOUSE_MODE_SELECT_PDF:			break;

	}

/*
	if ([(MyPDFDocument *)_controller mode] == kViewPDFMode)
	{
		[super mouseUp: theEvent];
		return;
	}

	// Handle edit mode.
	if ((_partHit != -1) && (_selectedAnnotation))
		_oldAnnotationBounds = [_selectedAnnotation bounds];
*/
}



- (BOOL) validateMenuItem:(NSMenuItem *)anItem
{
    if (anItem.action == @selector(undo:) || anItem.action == @selector(redo:)) {
        NSUndoManager *undo = [self rotationUndoManager];
        BOOL isUndo = anItem.action == @selector(undo:);
        // First the history lets go of a PDF no longer shown: the item names what it will undo.
        BOOL enabled = [self mayUndoOrRedo:!isUndo];
        anItem.title = isUndo ? undo.undoMenuItemTitle : undo.redoMenuItemTitle;
        return enabled;
    }
    if (anItem.action == @selector(displayChoicesPanel:))
        return [self.myDocument validateAnnotationBarItem: anItem];
    if (anItem.action == @selector(changePageStyle:))
        return [self.myDocument validatePreviewLayoutItem:anItem];
    if (anItem.action == @selector(changePDFViewSize:))
        anItem.state = anItem.tag == resizeOption ? NSControlStateValueOn : NSControlStateValueOff;
    // The drawer this view opens and closes.
    if (anItem.action == @selector(toggleDrawer:))
        TSCheckDrawerItem(anItem, _drawer);
    if (anItem.action == @selector(zoomToContent:) || anItem.action == @selector(zoomToContentWidth:))
        return self.document.pageCount > 0;
    if (anItem.action == @selector(copy:) && pinnedLinkPreview.selectionIsRecent && pinnedLinkPreview.selection.string.length)
        return YES;

    // Find, Find Next, Find Previous and the existing Find All. The other Find commands stay disabled:
    // they belong to the source editor, which validates them itself when it is first responder.
    if (anItem.action == @selector(performFindPanelAction:)) {
        NSInteger tag = anItem.tag;
        if (tag == NSFindPanelActionShowFindPanel || tag == NSFindPanelActionNext || tag == NSFindPanelActionPrevious)
            return [self previewToolbarSearchField] != nil;
        if (tag == TSAdvancedFindActionFindAll)
            return [self drawerSearchOwner] != nil;
        return NO;
    }
	
		
		return [super validateMenuItem: anItem];	
		

/*
	if ([menuItem action] == @selector(getInfo:))
	{
		enable = [_pdfView selectedAnnotation] != NULL;
	}
	else if ([menuItem action] == @selector(newLink:))
	{
		enable = _mode == kEditPDFMode;
	}
*/

}


#pragma mark =====select and copy=====

// REMARK: by Koch, July 10, 2013.
//
// The section below contains code which selects a region in the pdf window to be copied and pasted elsewhere
// or saved to a file. It also contains the magnifying glass code.
//
// The "rubber band" code selecting a region, and the code controlling the magnifying glass,
// have had periods of instability over the light of TeXShop.
// The original magnifying glass code broke in Leopard and had to be replaced by a different routine. Indeed,
// I talked to the author of PDFKit at WWDC in 2007 about the magnifying code.
//
// Both pieces of code broke again in OS X Mavericks. The fixes below work on Mavericks, but
// don't work on earlier systems. So the old code is used on systems from Leopard through
// Mountain Lion, and the new code is used on Mavericks and beyond.
//
// The key problem with these routines is that PDFView acts "sort of like an NSView" but is not a
// subclass of NSView. So standard techniques for drawing on top of NsView objects often fail for
// PDFView objects. Apple has not yet fully explained the PDFKit code changes in Mavericks. But it appears
// that these code changes make the PDFView closer to a standard NSView.
//
// In a sense, our previous code for rubberbanding and for the magnifying glass depended on
// special routines which "just happened to work" for these tasks. In contrast, the Mavericks code
// is the "right way to handle temporary drawing over a view." It works by temporarily placing a
// transparent view over the PDFView and drawing into that temporary view.
//
// Note that the new routines produce slightly different results. The old rubberbanding code drew
// a dotted border around the seledted region, with a dotted pattern that slowly resolved. The
// new code draws a solid, unchanging border. The magnifying glass does not support as many options
// via using the Control, Shift, and Option keys as the old routines.
//
//


// Previous remark about old routines by 
// select and copy:
// group of routines for selecting a rectangular region and copying as an image
// routines:
//		selectARect: --- to be called from mouseDown: select a rect, and lauches a timer
//		updateMarquee: --- a timer routine which updates the selected rectangle
//		cleanupMarquee: --- cleans up the rect and the timer
//		hasSelection --- check if there is a selected rectangle (by checking if there is a timer)
//		imageDataFromSelectionType: --- create data from the image inside the selected rect
//		copy: --- copies the selection to pasteboard
//		saveSelectionToFile: --- saves the selection to a file, uses the next routine
//			saveSelectionPanelDidEnd:returnCode:contextInfo:
// variables
//		selRectTimer --- holds reference to a timer which redraw the frame of selected rect
//		selectedRect --- selected rectangle in  pdfView coordinate
//		oldVisibleRect --- on exit save the visible rect so that when selectedRect has to be
//					erased we can use a faster drawing if the visible rect is the same
//		[SUD integerForKey:PdfCopyTypeKey](defaults) --- format of image data for copying
//					set in the Preferences, and can be changed on the fly in TSAppDelegate's
//					changeImageCopyType.
//		startFromCenter(global or defaults?) --- should the selection be centered around start point?
// technical points
//	for faster redrawing, use NSWindow's caching mechanisim
//		this is done by calling cacheImageInRect, restoreCachedImage, discardCachedImage
//		make sure that the cached image is consistent with current setting such as visibleRect
//	to draw a clear dotted rectangle frame (usually one gets a fuzzy one),
//		turn off antialiasing by [[NSGraphicsContext currentContext] setShouldAntialias: NO];
//		specify a rectangle whise coordinates in window (or in clip view) are half integers,
//			using NSInsetRect(NSIntegralRect(...), 0.5, 0.5)
//		draw in clip view and use integer values for patterns
// 	getting image data from selection
//		for bitmap image types (JPEG,TIFF,PNG,GIF,BMP), use
//			NSBitmapImageRep's initWithFocusedViewRect, if the entire selection is visible,
//			NSView's dataWithPDFInsideRect and convert via NSImage and NSBitmapImageRep, otherwise.
//		the latter is slower and takes more memory.
//		then convert to the specified type by NSBitmapImageRep's representationUsingType:properties:
//		for PDF and EPS types, use NSView's dataWithPDFInsideRect/dataWithEPSInsideRect
//			the size of the data you get is as big as or bigger than the original data for all pages
//			moreover if the magnification is not 100%, there seems to be an inconsistency
//			between the bounds and the size (if this the way the data is supposed to look?)
//			so rescale the view temporarily and call dataWithPDFInsideRect/dataWithEPSInsideRect.
// to reuse the code in other applications
//		copy the routines and variables mentioned above
//		set the imageCopyType elsewhere (in Preferences; see also TSAppDelegate's changeImageCopyType)
//		supply the rescaling part of imageDataFromSelectionType for PDF/EPS (not necessary?)


// Here are the routines used only by Mavericks
// -----------------------------------------------------------------------

/*
- (void) setOverView:(OverView *)theOverView
{
    overView = theOverView;
}

- (OverView *)overView
{
    return overView;
}
*/

// Obsolete Version
/*
 - (void)selectARectForMavericks: (NSEvent *)theEvent
 {
 NSPoint mouseLocWindow, startPoint, currentPoint;
 BOOL startFromCenter = NO;
 
 [self cleanupMarquee: NO];
 
 OverView *theOverView = [[OverView alloc] initWithFrame: [[self documentView] frame] ];
 [self setOverView: theOverView];
 [self addSelectionOverView];
 
 mouseLocWindow = [theEvent locationInWindow];
 startPoint = [[self documentView] convertPoint: mouseLocWindow fromView:nil];
 rect = NSMakeRect(0, 0, 1, 1);
 
 do {
 if ([theEvent type]==NSEventTypeLeftMouseDragged || [theEvent type]==NSEventTypeLeftMouseDown || [theEvent type]==NSEventTypeFlagsChanged)
 {
 
 
 // [self displayRect: [self visibleRect]];
 // [[self window] flushWindow];
 
 // get Mouse location and check if it is with the view's rect
 if (!([theEvent type]==NSEventTypeFlagsChanged ))
 {
 mouseLocWindow = [theEvent locationInWindow];
 // scroll if the mouse is out of visibleRect
 [[self documentView] autoscroll: theEvent];
 }
 // calculate the rect to select
 currentPoint = [[self documentView] convertPoint: mouseLocWindow fromView:nil];
 
 selectedRect.size.width = abs(currentPoint.x-startPoint.x);
 selectedRect.size.height = abs(currentPoint.y-startPoint.y);
 
 if ([theEvent modifierFlags] & NSEventModifierFlagShift)
 {
 if (selectedRect.size.width > selectedRect.size.height)
 selectedRect.size.height = selectedRect.size.width;
 else
 selectedRect.size.width = selectedRect.size.height;
 }
 
 if (currentPoint.x < startPoint.x || startFromCenter)
 selectedRect.origin.x = startPoint.x - selectedRect.size.width;
 else
 selectedRect.origin.x = startPoint.x;
 if (currentPoint.y < startPoint.y || startFromCenter)
 selectedRect.origin.y = startPoint.y - selectedRect.size.height;
 else
 selectedRect.origin.y = startPoint.y;
 if (startFromCenter)
 {
 selectedRect.size.width *= 2;
 selectedRect.size.height *= 2;
 }
 
 
 [[self overView] setDrawRubberBand: YES];
 [[self overView] setSelectionRect: selectedRect];
 // [[self overView] drawRect: [[self documentView] visibleRect]];
 [[self overView] displayRect: [[self documentView] visibleRect]];
 //[[self window] flushWindow];
 
 }
 else if ([theEvent type]==NSEventTypeLeftMouseUp)
 {
 break;
 }
 theEvent = [[self window] nextEventMatchingMask: NSEventMaskLeftMouseUp |
 NSEventMaskLeftMouseDragged | NSEventMaskFlagsChanged ];
 } while (YES);
 
 [self flagsChanged: theEvent]; // update cursor
 }

 */
 
- (void)selectARectForMavericks: (NSEvent *)theEvent
{
  
//    if ((floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_7) &&
//        ([self displayMode] != kPDFDisplaySinglePageContinuous) && ([self displayMode] != kPDFDisplayTwoUpContinuous))
    
      if (floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_7)
        
        return;
    
   //    if (floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_7)
   //         return;
    
    
    NSPoint mouseLocWindow, startPoint, currentPoint;
    BOOL startFromCenter = NO;
    
    [self cleanupMarquee: NO];
    
    OverView *theOverView = [[OverView alloc] initWithFrame: [[self documentView] frame] ] ;
    [self setOverView: theOverView];
    [self addSelectionOverView];
    
    mouseLocWindow = [theEvent locationInWindow];
    startPoint = [[self documentView] convertPoint: mouseLocWindow fromView:nil];
    rect = NSMakeRect(0, 0, 1, 1);
    
    do {
        if ([theEvent type]==NSEventTypeLeftMouseDragged || [theEvent type]==NSEventTypeLeftMouseDown || [theEvent type]==NSEventTypeFlagsChanged)
        {
            
            
             // get Mouse location and check if it is with the view's rect
            if (!([theEvent type]==NSEventTypeFlagsChanged ))
            {
                mouseLocWindow = [theEvent locationInWindow];
                // scroll if the mouse is out of visibleRect
                [[self documentView] autoscroll: theEvent];
            }
            // calculate the rect to select
            currentPoint = [[self documentView] convertPoint: mouseLocWindow fromView:nil];
            
            selectedRect.size.width = fabs(currentPoint.x-startPoint.x);
            selectedRect.size.height = fabs(currentPoint.y-startPoint.y);
            
            if ([theEvent modifierFlags] & NSEventModifierFlagShift)
            {
                if (selectedRect.size.width > selectedRect.size.height)
                    selectedRect.size.height = selectedRect.size.width;
                else
                    selectedRect.size.width = selectedRect.size.height;
            }
            
            if (currentPoint.x < startPoint.x || startFromCenter)
                selectedRect.origin.x = startPoint.x - selectedRect.size.width;
            else
                selectedRect.origin.x = startPoint.x;
            if (currentPoint.y < startPoint.y || startFromCenter)
                selectedRect.origin.y = startPoint.y - selectedRect.size.height;
            else
                selectedRect.origin.y = startPoint.y;
            if (startFromCenter)
            {
                selectedRect.size.width *= 2;
                selectedRect.size.height *= 2;
            }
            
            
            [[self overView] setDrawRubberBand: YES];
            [[self overView] setSelectionRect: selectedRect];
            // [[self overView] displayRect: [[self documentView] visibleRect]];
            [[self overView] setNeedsDisplayInRect:[[self documentView] visibleRect]];
            
        }
        else if ([theEvent type]==NSEventTypeLeftMouseUp)
        {
            break;
        }
        theEvent = [[self window] nextEventMatchingMask: NSEventMaskLeftMouseUp |
                    NSEventMaskLeftMouseDragged | NSEventMaskFlagsChanged ];
    } while (YES);
    
    [self flagsChanged: theEvent]; // update cursor
}


// Here is a routine used by both techniques to turn off the rubber band
// ------------------------------------------------------------------------------

// earses the frame of selected rectangle and cleans up the cached image
- (void)cleanupMarquee: (BOOL)terminate
{
    if (!keepsPinnedLinkPreview && (self.handlingLink || pinnedLinkPreview)) { [self doKillPopup]; return; }
    if (self.handlingLink) [self killTransientLinkPreview];
    // for Mavericks
   //  if (atLeastMavericks) {
    {
        OverView *theOverView = [self overView];
        if (theOverView) {
            [theOverView removeFromSuperview];
            [self setOverView: nil];
            }
        return;
    }
    
    NSRect		tempRect;
        
        if (self.selRectTimer)
        {
            NSRect visRect = [[self documentView] visibleRect];
            // if (NSEqualRects(visRect, oldVisibleRect))
            //	[self updateBackground: rect]; // [[self window] restoreCachedImage];
            // change by mitsu to cleanup marquee immediately
            if (NSEqualRects(visRect, oldVisibleRect))
            {
                [self updateBackground: rect]; //[[self window] restoreCachedImage];
                [[self window] flushWindow];
            }
            else // the view was moved--do not use the cached image
            {
                rect = NSMakeRect(0, 0, 1, 1); // [[self window] discardCachedImage];
                tempRect =  [self convertRect: NSInsetRect(
                                                           NSIntegralRect([[self documentView] convertRect: selectedRect toView: nil]), -2, -2)
                                     fromView: nil];
                [self displayRect: tempRect];
            }
            oldVisibleRect.size.width = 0; // do not use this cache again
            if (terminate)
            {
                [self.selRectTimer invalidate]; // this will release the timer
                self.selRectTimer = nil;
            }
        }
}




// Here are the routines used only by Mountain Lion and lower
// -------------------------------------------------------------------------

// updates the frame of selected rectangle
- (void)updateMarquee: (NSTimer *)timer
{
	static NSInteger phase = 0;
	CGFloat pattern[2] = {3,3};
	NSView *clipView;
	NSRect selRectSuper, clipBounds;
	NSRect mySelectedRect;
	NSBezierPath *path;
    
	mySelectedRect = [self convertRect: selectedRect fromView: [self documentView]];
    
	if ([[self window] isMainWindow])
	{
		//clipView = [[self documentView] superview];
		clipView = [[self documentView] superview];
		clipBounds = [clipView bounds];
		[clipView lockFocus];
		[[NSGraphicsContext currentContext] setShouldAntialias: NO];
		selRectSuper = [self convertRect:mySelectedRect toView: clipView];
		// selRectSuper = [self convertRect: selRectSuper toView:self];
		selRectSuper = NSInsetRect(NSIntegralRect(selRectSuper), 0.5, 0.5);
		// if the eddges are slightly off the clip view, adjust them.
		if (NSMinX(clipBounds)-1<NSMinX(selRectSuper) && NSMinX(selRectSuper)<NSMinX(clipBounds))
		{
			selRectSuper.origin.x += 1;
			selRectSuper.size.width -= 1;
		}
		else if (NSMaxX(clipBounds)<NSMaxX(selRectSuper) && NSMaxX(selRectSuper)<NSMaxX(clipBounds)+1)
			selRectSuper.size.width -= 1;
		if (NSMinY(clipBounds)-1<NSMinY(selRectSuper) && NSMinY(selRectSuper)<NSMinY(clipBounds))
		{
			selRectSuper.origin.y += 1;
			selRectSuper.size.height -= 1;
		}
		else if (NSMaxY(clipBounds)<NSMaxY(selRectSuper) && NSMaxY(selRectSuper)<NSMaxY(clipBounds)+1)
			selRectSuper.size.height -= 1;
		// create a bezier path and draw
		path = [NSBezierPath bezierPathWithRect: selRectSuper];
		[path setLineWidth: 0.01];
		[[NSColor whiteColor] set];
		[path stroke];
		[path setLineDash: pattern count: 2 phase: phase];
		[[NSColor blackColor] set];
		[path stroke];
		[clipView unlockFocus];
		if (timer)
			[[self window] flushWindow];
		phase = (phase+1) % 6;
	}
}



// recache the image around selected rectangle for quicker response
- (void)recacheMarquee
{
    
	NSRect	theRect;
	
	if (self.selRectTimer)
	{
		theRect = NSInsetRect([[self documentView] convertRect: selectedRect toView: nil], -2, -2);
		// [[self window] cacheImageInRect: theRect];
		rect = [self convertRect: theRect fromView: nil];
		oldVisibleRect = [self visibleRect];
	}
}

- (BOOL)hasSelection
{
	return (self.selRectTimer != nil);
}



- (void)selectARect: (NSEvent *)theEvent
{
	NSPoint mouseLocWindow, startPoint, currentPoint;
	NSRect myBounds, selRectWindow, selRectSuper;
	NSBezierPath *path = [NSBezierPath bezierPath];
	BOOL startFromCenter = NO;
	static NSInteger phase = 0;
	CGFloat xmin, xmax, ymin, ymax, pattern[] = {3,3};

	[path setLineWidth: 0.01];
	mouseLocWindow = [theEvent locationInWindow];
	startPoint = [[self documentView] convertPoint: mouseLocWindow fromView:nil];
	[NSEvent startPeriodicEventsAfterDelay: 0 withPeriod: 0.2];
	[self cleanupMarquee: YES];
	rect = NSMakeRect(0, 0, 1, 1); //[[self window] discardCachedImage];

#ifndef DO_NOT_SHOW_SELECTION_SIZE
	// create a small window displaying the size of selection
	NSRect aRect;
	aRect.origin = [[self window] convertRectToScreen: NSMakeRect(mouseLocWindow.x, mouseLocWindow.y, 0, 0)].origin;
	aRect.origin.x -= SIZE_WINDOW_H_OFFSET;
	aRect.origin.y += SIZE_WINDOW_V_OFFSET;
	aRect.size = NSMakeSize(SIZE_WINDOW_WIDTH, SIZE_WINDOW_HEIGHT);
	NSPanel *sizeWindow = [[NSPanel alloc] initWithContentRect: aRect
			styleMask: NSWindowStyleMaskBorderless | NSWindowStyleMaskUtilityWindow
			backing: NSBackingStoreBuffered //NSBackingStoreRetained
			defer: NO];
	[sizeWindow setOpaque: NO];
	[sizeWindow setHasShadow: SIZE_WINDOW_HAS_SHADOW];
	[sizeWindow orderFront: nil];
	[sizeWindow setFloatingPanel: YES];
#endif

	do {
		if ([theEvent type]==NSEventTypeLeftMouseDragged || [theEvent type]==NSEventTypeLeftMouseDown ||
			[theEvent type]==NSEventTypeFlagsChanged || [theEvent type]==NSEventTypePeriodic)
		{
			// restore the cached image in order to clear the rect
            
            // We replace rect by [self visibleRect] to solve the bug that in MountainLion,
            // garbage is left on the screen. This fix could be improved!
  			 // [self updateBackground: rect]; //[[self window] restoreCachedImage];
            [self updateBackground: [self visibleRect]];
 			 [[self window] flushWindow];
            
			// get Mouse location and check if it is with the view's rect
			if (!([theEvent type]==NSEventTypeFlagsChanged || [theEvent type]==NSEventTypePeriodic))
			{
				mouseLocWindow = [theEvent locationInWindow];
				// scroll if the mouse is out of visibleRect
				[[self documentView] autoscroll: theEvent];
			}
			// calculate the rect to select
			currentPoint = [[self documentView] convertPoint: mouseLocWindow fromView:nil];
            selectedRect.size.width =  fabs(currentPoint.x-startPoint.x);
			selectedRect.size.height = fabs(currentPoint.y-startPoint.y);
			if ([theEvent modifierFlags] & NSEventModifierFlagShift)
			{
				if (selectedRect.size.width > selectedRect.size.height)
					selectedRect.size.height = selectedRect.size.width;
				else
					selectedRect.size.width = selectedRect.size.height;
			}
			if (currentPoint.x < startPoint.x || startFromCenter)
				selectedRect.origin.x = startPoint.x - selectedRect.size.width;
			else
				selectedRect.origin.x = startPoint.x;
			if (currentPoint.y < startPoint.y || startFromCenter)
				selectedRect.origin.y = startPoint.y - selectedRect.size.height;
			else
				selectedRect.origin.y = startPoint.y;
			if (startFromCenter)
			{
				selectedRect.size.width *= 2;
				selectedRect.size.height *= 2;
			}
			// calculate the intersection of selectedRect with bounds
			// -- we do not want to use NSIntersectionRect
			// because even if it's empty, we want information on origin and edges
			// in our case, the only way the intersection can be empty is that
			// one of the edges has length zero.
			myBounds = [[self documentView] bounds];
			xmin = fmax(selectedRect.origin.x, myBounds.origin.x);
			xmax = fmin(selectedRect.origin.x+selectedRect.size.width,
						myBounds.origin.x+myBounds.size.width);
			ymin = fmax(selectedRect.origin.y, myBounds.origin.y);
			ymax = fmin(selectedRect.origin.y+selectedRect.size.height,
						myBounds.origin.y+myBounds.size.height);
			selectedRect = NSMakeRect(xmin,ymin,xmax-xmin,ymax-ymin);
			// do not use selectedRect = NSIntersectionRect(selectedRect, [self bounds]);
			selRectWindow = [[self documentView] convertRect: selectedRect toView: nil];
			// cache the window image
			// [[self window] cacheImageInRect:NSInsetRect(selRectWindow, -2, -2)];
			rect = [self convertRect: NSInsetRect(selRectWindow, -2, -2) fromView: nil];
			// draw rect frame
			[path removeAllPoints]; // reuse path
			// in order to draw a clear frame we draw an adjusted rect in clip view
			// selRectSuper = [[self superview] convertRect:selRectWindow fromView: nil];
			selRectSuper = [self convertRect:selRectWindow fromView: nil];
			if (!NSIsEmptyRect(selRectSuper))
			{	// shift the coordinated by a half integer
				selRectSuper = NSInsetRect(NSIntegralRect(selRectSuper), .5, .5);
				[path appendBezierPathWithRect: selRectSuper];
			}
			else // if width or height is zero, we cannot use NSIntegralRect, which returns zero rect
			{	 // so draw a path by hand
				selRectSuper.origin.x = floor(selRectSuper.origin.x)+0.5;
				selRectSuper.origin.y = floor(selRectSuper.origin.y)+0.5;
				[path appendBezierPathWithPoints: &(selRectSuper.origin) count: 1];
				selRectSuper.origin.x += floor(selRectSuper.size.width);
				selRectSuper.origin.y += floor(selRectSuper.size.height);
				[path appendBezierPathWithPoints: &(selRectSuper.origin) count: 1];
			}
			//[path setLineWidth: 0.01];
			// [[self superview] lockFocus];
            
 			[self lockFocus];
			[[NSGraphicsContext currentContext] setShouldAntialias: NO];
			[[NSColor whiteColor] set];
			[path stroke];
			[path setLineDash: pattern count: 2 phase: phase];
			[[NSColor blackColor] set];
			[path stroke];
			phase = (phase+1) % 6;
			// [[self superview] unlockFocus];
			 [self unlockFocus];
			// display the image drawn in the buffer
			[[self window] flushWindow];
  
#ifndef DO_NOT_SHOW_SELECTION_SIZE

			// update the size window
			// first compute where to show the window
			NSRect contentRect = [[[self window] contentView] bounds];
			xmin = fmax(selRectWindow.origin.x, contentRect.origin.x);
			ymin = fmax(selRectWindow.origin.y, contentRect.origin.y);
			ymax = fmin(selRectWindow.origin.y+selRectWindow.size.height,
						contentRect.origin.y+contentRect.size.height);
			NSPoint aPoint = NSMakePoint(xmin, (ymin+ymax)/2);
			aPoint = [[self window] convertRectToScreen: NSMakeRect(aPoint.x, aPoint.y, 0, 0)].origin;
			aPoint.x -= SIZE_WINDOW_H_OFFSET;
			aPoint.y += SIZE_WINDOW_V_OFFSET;
			[sizeWindow setFrameOrigin: aPoint]; // set the position
			// do the drawing
						NSString *sizeString = [NSString stringWithFormat: @"%ld x %ld",
				(long)floor(selRectWindow.size.width), (long)floor(selRectWindow.size.height)];
						NSView *sizeView = [sizeWindow contentView];
			[sizeView lockFocus];
						[[NSColor colorWithCalibratedRed:1.0 green:1.0 blue:0.5 alpha:0.8] set];//change color?
			NSRectFill([sizeView bounds]);
						[sizeString drawAtPoint: NSMakePoint(SIZE_WINDOW_DRAW_X,SIZE_WINDOW_DRAW_Y)
								withAttributes: [NSDictionary dictionary]];
						[[NSGraphicsContext currentContext] flushGraphics];
			[sizeView unlockFocus];

#endif
		}
		else if ([theEvent type]==NSEventTypeLeftMouseUp)
		{
			break;
		}
		theEvent = [[self window] nextEventMatchingMask: NSEventMaskLeftMouseUp |
				NSEventMaskLeftMouseDragged | NSEventMaskFlagsChanged | NSEventMaskPeriodic];
	} while (YES);

	[NSEvent stopPeriodicEvents];
	if (selectedRect.size.width > 3 && selectedRect.size.height > 3)
	{
		self.selRectTimer = [NSTimer scheduledTimerWithTimeInterval: 0.2 target:self
			selector:@selector(updateMarquee:) userInfo:nil repeats:YES];
		oldVisibleRect = [[self documentView] visibleRect];
	}
	else
	{
		self.selRectTimer = nil;
		[self updateBackground: rect]; //[[self window] restoreCachedImage];
		[[self window] flushWindow];
		rect = NSMakeRect(0, 0, 1, 1); //[[self window] discardCachedImage];
	}
	[self flagsChanged: theEvent]; // update cursor
#ifndef DO_NOT_SHOW_SELECTION_SIZE
	[sizeWindow close];
#endif
}


- (void)selectAll: (id)sender
{
/*
	if ((mouseMode == NEW_MOUSE_MODE_SELECT_PDF) &&
		((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE)
	//	|| ([myRep pageCount] <= 20)
		))
		{
*/
	if ((mouseMode == NEW_MOUSE_MODE_SELECT_PDF) &&
	((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE) ||
	([[self document] pageCount] <= 20)
	))
	{
	NSRect selRectWindow, selRectSuper;
	NSBezierPath *path = [NSBezierPath bezierPath];
	static NSInteger phase = 0;
	CGFloat pattern[] = {3,3};

	[path setLineWidth: 0.01];
	[self cleanupMarquee: YES];
	rect = NSMakeRect(0, 0, 1, 1); // [[self window] discardCachedImage];

		// restore the cached image in order to clear the rect
		[self updateBackground: rect]; //[[self window] restoreCachedImage];


		selectedRect = [self frame];
		// FIX THIS: KOCH
		// selectedRect.size.width = totalWidth;
		//selectedRect.size.height = totalHeight;
		selRectWindow = [self convertRect: selectedRect toView: nil];
		// cache the window image
		// [[self window] cacheImageInRect:NSInsetRect(selRectWindow, -2, -2)];
		rect = [self convertRect: NSInsetRect(selRectWindow, -2, -2) fromView: nil];

		// draw rect frame
		[path removeAllPoints]; // reuse path
		// in order to draw a clear frame we draw an adjusted rect in clip view
		selRectSuper = [[self superview] convertRect:selRectWindow fromView: nil];
		if (!NSIsEmptyRect(selRectSuper))
		{	// shift the coordinated by a half integer
				selRectSuper = NSInsetRect(NSIntegralRect(selRectSuper), .5, .5);
				[path appendBezierPathWithRect: selRectSuper];
		}
		else // if width or height is zero, we cannot use NSIntegralRect, which returns zero rect
		{	 // so draw a path by hand
				selRectSuper.origin.x = floor(selRectSuper.origin.x)+0.5;
				selRectSuper.origin.y = floor(selRectSuper.origin.y)+0.5;
				[path appendBezierPathWithPoints: &(selRectSuper.origin) count: 1];
				selRectSuper.origin.x += floor(selRectSuper.size.width);
				selRectSuper.origin.y += floor(selRectSuper.size.height);
				[path appendBezierPathWithPoints: &(selRectSuper.origin) count: 1];
		}
		//[path setLineWidth: 0.01];
		[[self superview] lockFocus];
		[[NSGraphicsContext currentContext] setShouldAntialias: NO];
		[[NSColor whiteColor] set];
		[path stroke];
		[path setLineDash: pattern count: 2 phase: phase];
		[[NSColor blackColor] set];
		[path stroke];
		phase = (phase+1) % 6;
		[[self superview] unlockFocus];
		// display the image drawn in the buffer
		[[self window] flushWindow];

	self.selRectTimer = [NSTimer scheduledTimerWithTimeInterval: 0.2 target:self
			selector:@selector(updateMarquee:) userInfo:nil repeats:YES];
	oldVisibleRect = [self visibleRect];
	}

}

// end of routines for Mountain Lion and below
// -------------------------------------------------------------------------

- (void) printDocument: sender
{
	[self.myDocument printDocument: sender];
}




- (NSImage *)imageFromSelection
{
    
   if ([self hasSelection])
   {
    NSData *theData = [self imageDataFromSelectionType:IMAGE_TYPE_PDF];
    if (! theData)
        return nil;
    NSPDFImageRep *imageRep = [NSPDFImageRep imageRepWithData: theData];
    if (! imageRep)
        return nil;
    NSImage *theImage = [[NSImage alloc] init];
    [theImage addRepresentation: imageRep];
  //  [theImage autorelease];
    return theImage;
    }
else
    return nil;
}

// Whether a rectangle is selected for an image (the selection of the Select tool, marked by its
// overlay). It does not change the selection; hasSelection tells of the older selection only.
- (BOOL)hasSelectionToShare
{
    OverView *overView = self.overView;
    return overView != nil && overView.marksSelection && overView.superview != nil;
}

// The next routine is only used in Mavericks
- (NSData *)PDFImageDataFromSelection
{
    
    NSRect  aRect;
    
    aRect = selectedRect;
    
    if ([self overView] == nil)
        return nil;
    
    if ((aRect.size.width < 5.0) || (aRect.size.height < 5.0))
        return nil;
    
    [self cleanupMarquee: NO];
    
    // The outlines of the page boxes are only on screen.
    __block NSData *data = nil;
    [TSPageBoxOutlineView hideInView:self during:^{ data = [[self documentView] dataWithPDFInsideRect:aRect]; }];
    return data;
}

- (NSImage *)imageFromRect:(NSRect)myRect
{
    NSPoint myLocation = [[self window] mouseLocationOutsideOfEventStream];
    myLocation = [self convertPoint: myLocation fromView:nil];
    PDFPage *myPage = [self pageForPoint: myLocation nearest:YES];
    // The page drawn in the box shown (Preview › Page Box), the selection in the same coordinates.
    NSRect pageRect = NSZeroRect;
    NSRect pageDataRect = TSPageBoxDrawnRect(myPage, self.displayBox, [self convertRect:myRect toPage:myPage], &pageRect);
    
    MyDragView *myDragView = [[MyDragView alloc] initWithFrame: pageRect];
    myDragView.page = myPage;
    myDragView.box = self.displayBox;
    
    double amount;
    amount = [self magnification];
    NSRect frameRect = [myDragView frame];
    frameRect.size.width = frameRect.size.width * amount;
    frameRect.size.height = frameRect.size.height * amount;
    [myDragView setFrame: frameRect];
    
    NSSize mySize;
    mySize.width = amount;
    mySize.height = amount;
    [myDragView scaleUnitSquareToSize: mySize];
    
    pageDataRect.size.height = pageDataRect.size.height * amount;
    pageDataRect.size.width = pageDataRect.size.width * amount;
    
    return [[NSImage alloc] initWithData:[myDragView dataWithPDFInsideRect: pageDataRect]];
    
}



// get image data from the selected rectangle with specified type
- (NSData *)imageDataFromSelectionType: (NSInteger)type
{
	NSRect visRect, newRect, newRectRevised, pageRect, pageDataRect, selRectWindow, frameRect;
	NSRect mySelectedRect;
	NSData *data = nil;
	NSBitmapImageRep *bitmap = nil;
	NSBitmapImageFileType fileType;
	NSDictionary *dict;
	NSColor *foreColor, *backColor;
	NSSize mySize;
	
    
	offsetPoint.x = 0; offsetPoint.y = 0;

	mySelectedRect = [self convertRect: selectedRect fromView: [self documentView]];
	visRect = [self visibleRect];
	selRectWindow = [[self documentView] convertRect: selectedRect toView: nil];

	//test
	NSSize aSize = [self convertSize: mySelectedRect.size toView: nil];
	if (fabs(selRectWindow.size.width - aSize.width)>1 ||
		fabs(selRectWindow.size.height - aSize.height)>1)
	{
		// I don't know why this can happen, but it does happen from
		// time to time, when the view is rotated and selection is not visible.
		// The same thing happens when calling dataWithPDFInsideRect.
		// (To see this set a break point in drawRect within "if (![ .. drawingToScreen])".
		// and compare selectedRect and aRect.)
		//NSLog(@"a bug! \nconvertRect.size: %@, convertSize: %@",
		//	NSStringFromSize(selRectWindow.size), NSStringFromSize(aSize));
		selRectWindow.size = aSize;
	}

	NS_DURING
	if (type != IMAGE_TYPE_PDF && type != IMAGE_TYPE_EPS)
	{
        // Yusuke Terada Patch
        if(mySelectedRect.size.width == 0 || mySelectedRect.size.height == 0){
            bitmap = nil;
        }
        // end of patch
        
		else if (NSContainsRect(visRect, mySelectedRect))
 		{	// if the rect is contained in visible rect
			[self cleanupMarquee: NO];
			[self recacheMarquee];

			// Apple does not document the size of the imageRep one gets from
			// "initWithFocusedViewRect:".  My experiments show that
			// the size is, in most cases, floor(selRectWindow.size.width/height).
			// However if theMagSize is not 1.0 and selRectWindow.size.width/height
			// is near integer, then the size can be off by one (larger or smaller).
			// So for safety, one might need to use the modified size.

// Yusuke Terada replaced
        /*
			newRect = mySelectedRect;
			// get a bit map image from window for the rect in view coordinate
			[self lockFocus];
			bitmap = [[NSBitmapImageRep alloc] initWithFocusedViewRect:
											newRect] ;
			[self unlockFocus];
		}
		else // there is some portion which is not visible
		{
			// new routine which creates image by directly calling drawRect
			// TODO / FIXME: MyPDFKitView currently does *not* implement imageFromRect:!
			// Hence I am disabling this code for now.
#if 0
			NSImage *image = [self imageFromRect: mySelectedRect];

			if (image) {
				[image setScalesWhenResized: NO];
				[image setSize: NSMakeSize(floor(selRectWindow.size.width),
											floor(selRectWindow.size.height))];
				bitmap = [[[NSBitmapImageRep alloc] initWithData:
										[image TIFFRepresentation]] autorelease];
			}
#endif
		}
        */
// by the following to end YT
            
            newRect = mySelectedRect;
			// get a bit map image from window for the rect in view coordinate
			[self lockFocus];
            bitmap = [[NSBitmapImageRep alloc] initWithData:[[self imageFromRect:newRect] TIFFRepresentation]];
			[self unlockFocus];
		}
		else // there is some portion which is not visible
		{
			NSImage *image = [self imageFromRect: mySelectedRect];
            
			if (image) {
				[image setScalesWhenResized: NO];
				[image setSize: NSMakeSize(floor(selRectWindow.size.width),
                                           floor(selRectWindow.size.height))];
				bitmap = [[NSBitmapImageRep alloc] initWithData:[image TIFFRepresentation]];
			}
		}
            
// end YT
		// color mapping
        
        /*
		if (bitmap && [SUD boolForKey:PdfColorMapKey]) {
			if ([SUD stringForKey:PdfFore_RKey]) {
				foreColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:PdfFore_RKey]
					green: [SUD floatForKey:PdfFore_GKey] blue: [SUD floatForKey:PdfFore_BKey]
					alpha: [SUD floatForKey:PdfFore_AKey]];
			} else
				foreColor = [NSColor colorWithCalibratedRed:0 green:0 blue:0 alpha:1];
			if ([SUD stringForKey:PdfBack_RKey]) {
				backColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:PdfBack_RKey]
					green: [SUD floatForKey:PdfBack_GKey] blue: [SUD floatForKey:PdfBack_BKey]
					alpha: [SUD floatForKey:PdfBack_AKey]];
			} else
				backColor = [NSColor colorWithCalibratedRed:1 green:1 blue:1 alpha:1];
			NSInteger colorParam1 = [SUD integerForKey:PdfColorParam1Key];
			// call transformColor() below to map the colors
			bitmap = transformColor(bitmap, foreColor, backColor, colorParam1);
		}
         */
        
        if (bitmap && [SUD boolForKey:PdfColorMapKey]) {
            // The colors of the theme of this view's document: another document may have another theme.
            NSColor *imageForegroundColor = self.myDocument.imageForegroundColor;
            NSColor *imageBackgroundColor = self.myDocument.imageBackgroundColor;
            if (! (imageForegroundColor == nil)) {
                foreColor = imageForegroundColor;
              } else
                foreColor = [NSColor colorWithCalibratedRed:0 green:0 blue:0 alpha:1];
            if (! (imageBackgroundColor == nil)) {
                backColor = imageBackgroundColor;
            } else
                backColor = [NSColor colorWithCalibratedRed:1 green:1 blue:1 alpha:1];
            NSInteger colorParam1 = [SUD integerForKey:PdfColorParam1Key];
            // call transformColor() below to map the colors
            bitmap = transformColor(bitmap, foreColor, backColor, colorParam1);
        }
        
        
        
        
        
		// convert to the specified format
		if (bitmap && type != IMAGE_TYPE_PICT) {
			switch (type) {
				case IMAGE_TYPE_TIFF_NC:
					fileType = NSBitmapImageFileTypeTIFF;
					dict = [NSDictionary  dictionaryWithObjectsAndKeys:
							[NSNumber numberWithInteger:NSTIFFCompressionNone],
							NSImageCompressionMethod, nil];
					break;
				case IMAGE_TYPE_TIFF_LZW:
					fileType = NSBitmapImageFileTypeTIFF;
					dict = [NSDictionary  dictionaryWithObjectsAndKeys:
							[NSNumber numberWithInteger:NSTIFFCompressionLZW],
							NSImageCompressionMethod, nil];
					break;
				case IMAGE_TYPE_TIFF_PB:
					fileType = NSBitmapImageFileTypeTIFF;
					dict = [NSDictionary  dictionaryWithObjectsAndKeys:
							[NSNumber numberWithInteger:NSTIFFCompressionPackBits],
							NSImageCompressionMethod, nil];
					break;
				case IMAGE_TYPE_JPEG_HIGH:
					fileType = NSBitmapImageFileTypeJPEG;
					dict = [NSDictionary  dictionaryWithObjectsAndKeys:
							[NSNumber numberWithDouble:JPEG_COMPRESSION_HIGH],
							NSImageCompressionFactor, nil];
					break;
				case IMAGE_TYPE_JPEG_MEDIUM:
					fileType = NSBitmapImageFileTypeJPEG;
					dict = [NSDictionary  dictionaryWithObjectsAndKeys:
							[NSNumber numberWithDouble:JPEG_COMPRESSION_MEDIUM],
							NSImageCompressionFactor, nil];
					break;
				case IMAGE_TYPE_JPEG_LOW:
					fileType = NSBitmapImageFileTypeJPEG;
					dict = [NSDictionary  dictionaryWithObjectsAndKeys:
							[NSNumber numberWithDouble:JPEG_COMPRESSION_LOW],
							NSImageCompressionFactor, nil];
					break;
				case IMAGE_TYPE_PNG:
					fileType = NSBitmapImageFileTypePNG;
					dict = [NSDictionary  dictionary];
					break;
				case IMAGE_TYPE_GIF: // GIF is not right format for our purpose
					fileType = NSBitmapImageFileTypeGIF;
					dict = [NSDictionary  dictionary];
					break;
				case IMAGE_TYPE_BMP: // does not work?
					fileType = NSBitmapImageFileTypeBMP;
					dict = [NSDictionary  dictionary];
					break;
				default: //default IMAGE_TYPE_JPEG_MEDIUM?
					fileType = NSBitmapImageFileTypeJPEG;
					dict = [NSDictionary  dictionaryWithObjectsAndKeys:
							[NSNumber numberWithDouble:JPEG_COMPRESSION_MEDIUM],
							NSImageCompressionFactor, nil];
			}
			data = [bitmap representationUsingType: fileType properties: dict];
		} else if (bitmap && type == IMAGE_TYPE_PICT) {
			data = getPICTDataFromBitmap(bitmap);
		}
		else
			data = nil;
	} else { // IMAGE_TYPE_PDF or IMAGE_TYPE_EPS
		// BE CAREFUL: dataWithPDFInsideRect may crash!
		// if the magnification is not 100%, there seems to be an inconsistency between
		// the bounds and the size.  to avoid this problem change the size of selectedRect.
		// see above for discussion on  dataWithPDFInsideRect

		newRect.origin = mySelectedRect.origin;
		// if (rotationAmount == 0)
		newRect.size = selRectWindow.size;
		//else if (rotationAmount == 180)// && theMagSize >= 1.0)//if theMagSize<1.0 image may be clipped?
		//{
		//	newRect.size = selRectWindow.size;
			//future origin is (_.origin.x+_.size.width, _.origin.y+_.size.height)
		//	newRect.origin.x += selectedRect.size.width;
		//	newRect.origin.y += selectedRect.size.height;
			//recalculate new origin given the future origin and size
		//	newRect.origin.x -= newRect.size.width;
		//	newRect.origin.y -= newRect.size.height;
		//}
		//else // probably one should use [NSPrintOperation PDFOperationWithView:insideRect:toData:]
		//	[NSException raise: @"cannot handle rotated view" format: @""];
		
		// -----------------------------------------------------------------
		// Richard Koch: August 9, 2007
		// The code below works around a Leopard bug
		// The following lines fail in Leopard at the final line
		//      oldBackColor = [self backgroundColor]
		//      [self setBackgroundColor: transparentColor];
		//      data = [self dataWithPDFInsideRect: newRect];
		//		[self setBackgroundColor: oldBackColor]
		// However, this problem goes away if we do not call dataWithPDFInsideRect
		// Apparently this line of code destroys oldBackColor
		// To work around this, we must decompose oldBackColor and then reconstruct it

		// oldBackColor = [self backgroundColor];
		
		// Richard Koch: December 10, 2007
		// The above fix failed on the release version of Leopard. Instead
		// an entirely new method is required, which was suggested to me at the
		// developer conference by the author of PDFKit
		
		// The code commented out below is the original fix
		
		/*
		oldBackColor = [[self backgroundColor] colorUsingColorSpaceName:NSCalibratedRGBColorSpace]; 
		float backRedColor, backGreenColor, backBlueColor, backAlphaColor;
		backRedColor = [oldBackColor redComponent];
		backGreenColor = [oldBackColor greenComponent];
		backBlueColor = [oldBackColor blueComponent];
		backAlphaColor = [oldBackColor alphaComponent];
		
		backColor = [NSColor colorWithCalibratedRed: 1.0
		green: 0.0 blue: 0.0
		alpha: 0.0];
		[self setBackgroundColor: backColor];
		*/

		// if (type == IMAGE_TYPE_PDF) 
		// data = [self dataWithPDFInsideRect: newRect];
        
        // NOTE PDF Data selection routine in Mavericks is below !!!
        
        
			NSPoint myLocation = [[self window] mouseLocationOutsideOfEventStream];
			myLocation = [self convertPoint: myLocation fromView:nil];
			PDFPage *myPage = [self pageForPoint: myLocation nearest:YES];
			// The page drawn in the box shown (Preview › Page Box), the selection in the same coordinates.
			NSRect selectionOnPage = [self convertRect:newRect toPage:myPage];
			NSRect effective = TSPageBoxEffectiveBounds(myPage, self.displayBox);
			newRectRevised = [self convertRect:NSIntersectionRect(selectionOnPage, effective) fromPage:myPage];
			offsetPoint.x = newRectRevised.origin.x - newRect.origin.x;
			offsetPoint.y = newRectRevised.origin.y - newRect.origin.y;
			pageDataRect = TSPageBoxDrawnRect(myPage, self.displayBox, selectionOnPage, &pageRect);
			 
			MyDragView *myDragView = [[MyDragView alloc] initWithFrame: pageRect];
			myDragView.page = myPage;
			myDragView.box = self.displayBox;
			
			double amount;
			amount = [self magnification];
			frameRect = [myDragView frame];
			frameRect.size.width = frameRect.size.width * amount;
			frameRect.size.height = frameRect.size.height * amount;
			[myDragView setFrame: frameRect];
			
			mySize.width = amount;
			mySize.height = amount;
			[myDragView scaleUnitSquareToSize: mySize];
			
			
			pageDataRect.size.height = pageDataRect.size.height * amount;
			pageDataRect.size.width = pageDataRect.size.width * amount;
			// pageDataRect.origin.x = pageDataRect.origin.x * amount;
			// pageDataRect.origin.y = pageDataRect.origin.y * amount;
			
		if (type == IMAGE_TYPE_PDF) 
				data = [myDragView dataWithPDFInsideRect: pageDataRect];
			else if (type == IMAGE_TYPE_EPS)
				data = [myDragView dataWithEPSInsideRect: pageDataRect];
			else
				data = nil;
				
	//		[myDragView release];
			
			
		// else // IMAGE_TYPE_EPSfile://localhost/Users/koch/Library/TeXShop/DraggedImages/texshop_image.pdf
		//	data = [self dataWithEPSInsideRect: newRect];
		
		/*
		NSColor *olderBackColor = [NSColor colorWithCalibratedRed: backRedColor green: backGreenColor blue: backBlueColor alpha: backAlphaColor];
		[self setBackgroundColor: olderBackColor];
		// [self setBackgroundColor: oldBackColor];
		
		// end of workaround
		// --------------------------------------------------------------
		*/

	}
	NS_HANDLER
		data = nil;
		//NSRunAlertPanel(@"Error", @"error occured in imageDataFromSelectionType:", nil, nil, nil);
	NS_ENDHANDLER
	return data;
}

-(void)saveSelectionToFile: (id)sender
{
    NSInteger imageExportType;
    
    NSSavePanel *savePanel = [NSSavePanel savePanel];
    TSFitLabelsBeforePopUps(self.imageTypeView);
    [savePanel  setAccessoryView: self.imageTypeView];
//    [self.imageTypeView retain];
    NSInteger itemIndex = [self.imageTypePopup indexOfItemWithTag: [SUD integerForKey: PdfExportTypeKey]];
    if (itemIndex == -1) itemIndex = 0; // default PdfExportTypeKey
     [self.imageTypePopup selectItemAtIndex: itemIndex];
    
    // Note: Originally, the next five lines were replaced by a call to chooseExportImageType:, but this call eventually broke,
    // probably because one of the parameters no longer got passed correctly. The routine chooseExportImageType still exists,
    // but is now irrelevant because it is replaced by these five lines.
    imageExportType = [[self.imageTypePopup selectedItem] tag];
    NSArray *myTypes = [NSArray arrayWithObject: extensionForType(imageExportType)];
    [savePanel setAllowedFileTypes: myTypes];
    if (imageExportType != [SUD integerForKey: PdfExportTypeKey]) {
        [SUD setInteger:imageExportType forKey:PdfExportTypeKey];
    }

    [savePanel setCanSelectHiddenExtension: YES];
    // An Illustrator file shown as a PDF is never written: another name is chosen.
    savePanel.delegate = [TSDocument illustratorSavePanelGuard];

//    [savePanel beginSheetForDirectory:nil file:nil
//        modalForWindow:[self window] modalDelegate:self
//        didEndSelector:@selector(saveSelectionPanelDidEnd:returnCode:contextInfo:)
//        contextInfo:nil];
    
    [savePanel beginSheetModalForWindow: [self window]
            completionHandler:^(NSInteger result) {
                if (result == NSModalResponseOK) {
                    NSData *data = nil;
                     data = [self imageDataFromSelectionType: [SUD integerForKey: PdfExportTypeKey]];
                    
                    if ([SUD integerForKey: PdfExportTypeKey] == IMAGE_TYPE_PICT) {
                        // PICT file needs to start with 512 bytes 0's
                        NSMutableData *pictData = [NSMutableData dataWithLength: 512];//initialized by 0's
                        [pictData appendData: data];
                        data = pictData;
                    }
                    // It became such a file after it was chosen: another name is chosen.
                    if (data && [TSDocument illustratorProtectsURL: [savePanel URL]]) {
                        [TSDocument reportIllustratorProtectedURL: [savePanel URL]];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [TSDocument saveIllustratorRefusedData: data extension: [savePanel URL].pathExtension window: [self window]];
                        });
                    } else if (data)
                        [data writeToFile:[[savePanel URL] path] atomically:YES];
                    else
                        NSRunAlertPanel(NSLocalizedString(@"Error", @"Error"),
                                        NSLocalizedString(@"failed to save selection to the file.", @"failed to save selection to the file."),
                                        nil, nil, nil);
                }
            }];
}



// save the image data from selected rectangle to a file
/*
- (void)saveSelectionPanelDidEnd:(NSSavePanel *)sheet returnCode:(NSInteger)returnCode contextInfo:(void  *)contextInfo
{
	if (returnCode == NSModalResponseOK && [sheet filename]) {
		NSData *data = nil;
		//NSNumber *aNumber;

		//aNumber = [NSNumber numberWithInt: [SUD integerForKey: PdfExportTypeKey]];
		//NSLog([aNumber stringValue]);

		data = [self imageDataFromSelectionType: [SUD integerForKey: PdfExportTypeKey]];

		if ([SUD integerForKey: PdfExportTypeKey] == IMAGE_TYPE_PICT) {
			// PICT file needs to start with 512 bytes 0's
			NSMutableData *pictData = [NSMutableData dataWithLength: 512];//initialized by 0's
			[pictData appendData: data];
			data = pictData;
		}
		if (data)
			[data writeToFile:[sheet filename] atomically:YES];
		else
			NSRunAlertPanel(@"Error", @"failed to save selection to the file.", nil, nil, nil);
	}
}
*/

/*
// control image type popup
- (void) chooseExportImageType: sender
{
	NSInteger imageExportType;
	NSSavePanel *savePanel;

	imageExportType = [[sender selectedItem] tag];
	savePanel = (NSSavePanel *)[sender window];
	// [savePanel setRequiredFileType: extensionForType(imageExportType)];// mitsu 1.29 drag & drop
    NSArray *myTypes = [NSArray arrayWithObject: extensionForType(imageExportType)];
    // below is the bad routine which crashes thingsextension
//    [savePanel setAllowedFileTypes: myTypes];
	if (imageExportType != [SUD integerForKey: PdfExportTypeKey]) {
		[SUD setInteger:imageExportType forKey:PdfExportTypeKey];
	}
}
 */

// mitsu 1.29 drag & drop
#pragma mark =====drag & drop=====

- (void)startDragging: (NSEvent *)theEvent
{
    NSPasteboard *pboard;
    NSInteger imageCopyType;
    NSString *dataType = 0, *filePath;
    NSData *data;
    __block NSData *data1;
    NSImage *image;
    NSSize dragOffset = NSMakeSize(0, 0);
    NSRect    mySelectedRect;
    NSPoint    offset;
    NSInteger rotation;
    
    NSPoint myLocation = [[self window] mouseLocationOutsideOfEventStream];
    myLocation = [self convertPoint: myLocation fromView:nil];
    PDFPage *myPage = [self pageForPoint: myLocation nearest:YES];
    rotation = myPage.rotation;

    mySelectedRect = [self convertRect: selectedRect fromView: [self documentView]];

    
    pboard = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    imageCopyType = [SUD integerForKey:PdfCopyTypeKey];
    if (rotation != 0)
        dataType = NSPDFPboardType;
    else if (imageCopyType != IMAGE_TYPE_PDF && imageCopyType != IMAGE_TYPE_EPS)
        dataType = NSTIFFPboardType;
    else if (imageCopyType == IMAGE_TYPE_PDF)
        dataType = NSPDFPboardType;
    else if (imageCopyType == IMAGE_TYPE_EPS)
        dataType = NSPostScriptPboardType;
    // FIXME: If imageCopyType is unknown, then dataType is 0 here!
    [pboard declareTypes:[NSArray arrayWithObjects: dataType,
                            NSFilenamesPboardType, nil] owner:self];
    
  if ((imageCopyType != IMAGE_TYPE_PDF) && (imageCopyType != IMAGE_TYPE_EPS))
        {
        data = [self imageDataFromSelectionType: imageCopyType];
        if (data) {
            [pboard setData:data forType:dataType];
            filePath = [[DraggedImagePath stringByStandardizingPath]
                    stringByAppendingPathExtension: extensionForType(imageCopyType)];
            if ([data writeToFile: filePath atomically: NO])
                
            // WARNING: the next line causes a crash at program end!
                [pboard setPropertyList:[NSArray arrayWithObject: filePath]
                                    forType:NSFilenamesPboardType];
            image = [[NSImage alloc] initWithData: data] ;
            if (image) {
                // drag pdf image here
                offset = mySelectedRect.origin;
                offset.x = offset.x + offsetPoint.x; offset.y = offset.y + offsetPoint.y;
                [self dragImage:image at:offset offset:dragOffset
                    event:theEvent pasteboard:pboard source:self slideBack:YES];
            }
        }
    }
    
    
  
  else if
    (   ((imageCopyType == IMAGE_TYPE_PDF) || (imageCopyType == IMAGE_TYPE_EPS)) && (rotation == 0)  )
            {
       data = [self imageDataFromSelectionType: imageCopyType];
       if (data) {
           [pboard setData:data forType:dataType];
           filePath = [[DraggedImagePath stringByStandardizingPath]
                   stringByAppendingPathExtension: extensionForType(imageCopyType)];
           if ([data writeToFile: filePath atomically: NO])
               
           // WARNING: the next line causes a crash at program end!
               [pboard setPropertyList:[NSArray arrayWithObject: filePath]
                                   forType:NSFilenamesPboardType];
           image = [[NSImage alloc] initWithData: data] ;
           if (image) {
               // drag pdf image here
               offset = mySelectedRect.origin;
               offset.x = offset.x + offsetPoint.x; offset.y = offset.y + offsetPoint.y;
               [self dragImage:image at:offset offset:dragOffset
                   event:theEvent pasteboard:pboard source:self slideBack:YES];
           }
       }
   }
    
    
       
   else {
       // The outlines of the page boxes are only on screen.
       [TSPageBoxOutlineView hideInView:self during:^{ data1 = [self dataWithPDFInsideRect:mySelectedRect]; }];
       filePath = [[DraggedImagePath stringByStandardizingPath]
               stringByAppendingPathExtension: extensionForType(IMAGE_TYPE_PDF)];
       [data1 writeToFile:filePath atomically:NO];
       image = [[NSImage alloc] initWithData: data1] ;
       [pboard setPropertyList:[NSArray arrayWithObject: filePath]
                           forType:NSFilenamesPboardType];
      [pboard setData:data1 forType:dataType];
       
        if (image) {
           // drag pdf image here
           offset = mySelectedRect.origin;
           
           offset.x = offset.x + offsetPoint.x; offset.y = offset.y + offsetPoint.y;
           [self dragImage:image at:offset offset:dragOffset
               event:theEvent pasteboard:pboard source:self slideBack:YES];
       }
   }
}



// NSDraggingSource required method
- (NSDragOperation)draggingSourceOperationMaskForLocal:(BOOL)isLocal
{
	return (isLocal)?NSDragOperationNone:NSDragOperationCopy;
}

// NSDraggingSource optional method for promised data
- (void)pasteboard:(NSPasteboard *)pboard provideDataForType:(NSString *)type
{
	NSString *filePath;
	NSData *data;
	NSInteger imageCopyType = [SUD integerForKey:PdfCopyTypeKey];

	if ([type isEqualToString: NSTIFFPboardType] ||
		[type isEqualToString: NSPDFPboardType] ||
		[type isEqualToString: NSPostScriptPboardType]) {
		data = [self imageDataFromSelectionType: imageCopyType];
		if (data)
			[pboard setData:data forType:type];
	} else if ([type isEqualToString: NSFilenamesPboardType]) {
		data = [self imageDataFromSelectionType: imageCopyType];
		if (data) {
			filePath = [[DraggedImagePath stringByStandardizingPath]
						stringByAppendingPathExtension: extensionForType(imageCopyType)];
			if ([data writeToFile: filePath atomically: NO])
				[pboard setPropertyList:[NSArray arrayWithObject: filePath]
									forType:NSFilenamesPboardType];
		}
	}
}

// end mitsu 1.29


#pragma mark =====sync=====

- (void)setupSourceFiles
{
	NSString		*sourceText, *searchText, *filePath, *filePathNew, *rootPath;
	NSUInteger	sourceLength;
	BOOL			done;
	NSRange			maskRange, searchRange, newSearchRange, fileRange;
	NSInteger				currentIndex;
	NSFileManager	*manager;
	BOOL			isDir;
	NSUInteger	startIndex, lineEndIndex, contentsEndIndex;

	manager = [NSFileManager defaultManager];

	rootPath = [[[self.myDocument fileURL] path] stringByDeletingLastPathComponent];
	self.sourceFiles = [NSMutableArray arrayWithCapacity: NUMBER_OF_SOURCE_FILES] ;
	currentIndex = 0;
	sourceText = [[self.myDocument textView] string];
	sourceLength = [sourceText length];
	
	
	// TODO: It should be possible to unify the following four loops. There are a few
	// differences, but those aren't a real problem.

	searchText = @"%!TEX projectfile =";
	done = NO;
	maskRange.location = 0;
	maskRange.length = sourceLength;
	
	// experiments show that the syntax is \include{file} where "file" cannot include ".tex" but the name must be "file.tex"
	while ((!done) && (maskRange.length > 0) && (currentIndex < NUMBER_OF_SOURCE_FILES)) {
		searchRange = [sourceText rangeOfString: searchText options:NSLiteralSearch range:maskRange];
		if (searchRange.location == NSNotFound)
			done = YES;
		else {
			maskRange.location = searchRange.location + 1;
			maskRange.length = sourceLength - maskRange.location;
			[sourceText getLineStart: &startIndex end: &lineEndIndex contentsEnd: &contentsEndIndex forRange: searchRange];
			newSearchRange.location = searchRange.location + [searchText length];
			newSearchRange.length = contentsEndIndex - newSearchRange.location;
			filePath = [sourceText substringWithRange: newSearchRange];
			if (filePath)
			    filePath = [filePath stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]]; 
			if (filePath && ([filePath length] > 0)) {
			    if ([filePath characterAtIndex: 0] != '/')
					filePath = [[rootPath stringByAppendingString:@"/"] stringByAppendingString: filePath];
			    filePath = [filePath stringByStandardizingPath];
			    // add this to the array
			    if (([manager fileExistsAtPath: filePath isDirectory:&isDir]) && (!isDir)) {
					[self.sourceFiles insertObject: filePath atIndex: currentIndex];
					currentIndex++;
				}
			}
		}
	}
	
	searchText = @"% !TEX projectfile =";
	done = NO;
	maskRange.location = 0;
	maskRange.length = sourceLength;
	
	// experiments show that the syntax is \include{file} where "file" cannot include ".tex" but the name must be "file.tex"
	while ((!done) && (maskRange.length > 0) && (currentIndex < NUMBER_OF_SOURCE_FILES)) {
		searchRange = [sourceText rangeOfString: searchText options:NSLiteralSearch range:maskRange];
		if (searchRange.location == NSNotFound)
			done = YES;
		else {
			maskRange.location = searchRange.location + 1;
			maskRange.length = sourceLength - maskRange.location;
			[sourceText getLineStart: &startIndex end: &lineEndIndex contentsEnd: &contentsEndIndex forRange: searchRange];
			newSearchRange.location = searchRange.location + [searchText length];
			newSearchRange.length = contentsEndIndex - newSearchRange.location;
			filePath = [sourceText substringWithRange: newSearchRange];
			if (filePath)
			    filePath = [filePath stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]]; 
			if (filePath && ([filePath length] > 0)) {
			    if ([filePath characterAtIndex: 0] != '/')
					filePath = [[rootPath stringByAppendingString:@"/"] stringByAppendingString: filePath];
			    filePath = [filePath stringByStandardizingPath];
			    // add this to the array
			    if (([manager fileExistsAtPath: filePath isDirectory:&isDir]) && (!isDir)) {
					[self.sourceFiles insertObject: filePath atIndex: currentIndex];
					currentIndex++;
				}
			}
		}
	}
	
	searchText = @"\\include{";
	done = NO;
	maskRange.location = 0;
	maskRange.length = sourceLength;

	// experiments show that the syntax is \include{file} where "file" cannot include ".tex" but the name must be "file.tex"
	while ((!done) && (maskRange.length > 0) && (currentIndex < NUMBER_OF_SOURCE_FILES)) {
		searchRange = [sourceText rangeOfString: searchText options:NSLiteralSearch range:maskRange];
		if (searchRange.location == NSNotFound)
			done = YES;
		else {
			maskRange.location = searchRange.location + 1;
			maskRange.length = sourceLength - maskRange.location;
			newSearchRange = [sourceText rangeOfString: @"}" options: NSLiteralSearch range:maskRange];
			if (newSearchRange.location == NSNotFound)
				done = YES;
			else {
				maskRange.location = newSearchRange.location + 1;
				maskRange.length = sourceLength - maskRange.location;
				fileRange.location = searchRange.location + [searchText length];
				fileRange.length = newSearchRange.location - fileRange.location;
				filePath = [sourceText substringWithRange: fileRange];
				// if ([[filePath pathExtension] length] == 0)
					filePath = [filePath stringByAppendingPathExtension: @"tex"];
				filePath = [[rootPath stringByAppendingString:@"/"] stringByAppendingString: filePath];
				filePath = [filePath stringByStandardizingPath];
				// add this to the array
				if (([manager fileExistsAtPath: filePath isDirectory:&isDir]) && (!isDir)) {
					[self.sourceFiles insertObject: filePath atIndex: currentIndex];
					currentIndex++;
				}
			}
		}
	}

	searchText = @"\\input{";
	done = NO;
	maskRange.location = 0;
	maskRange.length = sourceLength;

	// experiments show that the syntax is \input{file} where "file" may or may not end in ".tex" even if the actual file has
	// extension ".tex" and where "file" can also have no extension, or can have some other extension like ".ltx"
	// To handle this, the syntax below first adds ".tex" and looks for the file. If not found, it takes the name as presented
	// and looks for that
	while ((!done) && (maskRange.length > 0) && (currentIndex < NUMBER_OF_SOURCE_FILES)) {
		searchRange = [sourceText rangeOfString: searchText options:NSLiteralSearch range:maskRange];
		if (searchRange.location == NSNotFound)
			done = YES;
		else {
			maskRange.location = searchRange.location + 1;
			maskRange.length = sourceLength - maskRange.location;
			newSearchRange = [sourceText rangeOfString: @"}" options: NSLiteralSearch range:maskRange];
			if (newSearchRange.location == NSNotFound)
				done = YES;
			else {
				maskRange.location = newSearchRange.location + 1;
				maskRange.length = sourceLength - maskRange.location;
				fileRange.location = searchRange.location + [searchText length];
				fileRange.length = newSearchRange.location - fileRange.location;
				filePath = [sourceText substringWithRange: fileRange];
				// if ([[filePath pathExtension] length] == 0)
					filePathNew = [filePath stringByAppendingPathExtension: @"tex"];
				filePathNew = [[rootPath stringByAppendingString:@"/"] stringByAppendingString: filePathNew];
				filePathNew = [filePathNew stringByStandardizingPath];
				// add this to the array
				if (([manager fileExistsAtPath: filePathNew isDirectory:&isDir]) && (!isDir)) {
					[self.sourceFiles insertObject: filePathNew atIndex: currentIndex];
					currentIndex++;
				} else {
					filePath = [[rootPath stringByAppendingString:@"/"] stringByAppendingString: filePath];
					filePath = [filePath stringByStandardizingPath];
					// add this to the array
					if (([manager fileExistsAtPath: filePath isDirectory:&isDir]) && (!isDir)) {
						[self.sourceFiles insertObject: filePath atIndex: currentIndex];
						currentIndex++;
					}
				}
			}
		}
	}

	searchText = @"\\import{";
	done = NO;
	maskRange.location = 0;
	maskRange.length = sourceLength;

	while ((!done) && (maskRange.length > 0) && (currentIndex < NUMBER_OF_SOURCE_FILES)) {
		searchRange = [sourceText rangeOfString: searchText options:NSLiteralSearch range:maskRange];
		if (searchRange.location == NSNotFound)
			done = YES;
		else {
			maskRange.location = searchRange.location + 1;
			maskRange.length = sourceLength - maskRange.location;
			newSearchRange = [sourceText rangeOfString: @"}" options: NSLiteralSearch range:maskRange];
			if (newSearchRange.location == NSNotFound)
				done = YES;
			else {
				maskRange.location = newSearchRange.location + 1;
				maskRange.length = sourceLength - maskRange.location;
				fileRange.location = searchRange.location + [searchText length];
				fileRange.length = newSearchRange.location - fileRange.location;
				filePath = [sourceText substringWithRange: fileRange];
				// if ([[filePath pathExtension] length] == 0)
					filePath = [filePath stringByAppendingPathExtension: @"tex"];
				filePath = [[rootPath stringByAppendingString:@"/"] stringByAppendingString: filePath];
				filePath = [filePath stringByStandardizingPath];
				// add this to the array
				if (([manager fileExistsAtPath: filePath isDirectory:&isDir]) && (!isDir)) {
					[self.sourceFiles insertObject: filePath atIndex: currentIndex];
					currentIndex++;
				}
			}
		}
	}

// These last lines are for debugging only
//	int numberOfFiles = [sourceFiles count];
//	int	i;
//	for (i = 0; i < numberOfFiles; i++) {
//		NSLog([sourceFiles objectAtIndex:i]);
//		}

}

- (BOOL)doSyncTeX: (NSPoint) thePoint
{
    
/* // this section moved to TSDocument-SyncTeX

	myFileName = [[self.myDocument fileURL] path];
	if (! myFileName)
		return NO;
	mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
	if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
		{
		return NO;
		}
	mySyncTeX = [[SUD stringForKey:TetexBinPath] stringByAppendingPathComponent: @"synctex"];
	if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeX])
		{
		return NO;
		} 
*/
		
		 
	NSPoint windowPosition = thePoint;
	NSPoint kitPosition = [self convertPoint: windowPosition fromView:nil];
	PDFPage *thePage = [self pageForPoint: kitPosition nearest:YES];
	if (thePage == NULL)
		return NO;
	NSRect pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
	NSPoint viewPosition = [self convertPoint: kitPosition toPage: thePage];
	NSInteger pageNumber = [[self document] indexForPage: thePage] + 1;
	CGFloat xCoordinate = viewPosition.x;
	CGFloat yOriginalCoordinate = viewPosition.y;
	CGFloat yCoordinate = pageSize.size.height - viewPosition.y;
	
	
	return [self.myDocument doSyncTeXForPage: pageNumber x: xCoordinate y: yCoordinate yOriginal: yOriginalCoordinate];
}


//-----------------------------

/*

- (BOOL)doNewSync: (NSPoint) thePoint
{
    return NO;
}
 
*/

//  This is the "old version" with variables upgraded to 64 bits;
//    should be the GOOD version.

 - (BOOL)doNewSync: (NSPoint) thePoint
 {
 NSInteger						theIndex;
 NSInteger						testIndex;
 NSInteger						numberOfTests;
 NSInteger						searchWindow;
 NSUInteger			sourcelength[NUMBER_OF_SOURCE_FILES + 1];
 NSInteger						startIndex, endIndex;
 NSRange					searchRange, newSearchRange, maskRange, theRange;
 NSString				*searchText;
 NSString				*sourceText[NUMBER_OF_SOURCE_FILES + 1];
 BOOL					found;
 NSInteger						length;
 NSInteger						numberOfFiles;
 NSInteger						i;
 BOOL					foundOne, foundMoreThanOne;
 NSInteger						foundIndex = 0;
 NSRange					foundRange = { 0, 0 };
 NSUInteger			foundlength = 0;
 NSRange					correctedFoundRange;
 TSDocument				*newDocument;
 NSTextView				*myTextView;
 NSWindow				*myTextWindow;
 NSDictionary			*mySelectedAttributes;
 NSMutableDictionary		*newSelectedAttributes;
 
 id						myData;
 NSStringEncoding		theEncoding;
 NSString				*firstBytes, *encodingString, *testString;
 NSRange					encodingRange, newEncodingRange, myRange, theRange1;
 NSUInteger				length1, start, end, irrelevant;
 BOOL					done;
 NSInteger						linesTested, offset;
 NSString				*aString;
 NSInteger						correction;
 
 NSPoint windowPosition = thePoint;
 NSPoint kitPosition = [self convertPoint: windowPosition fromView:nil];
 PDFPage *thePage = [self pageForPoint: kitPosition nearest:YES];
 if (thePage == NULL)
 return NO;
 NSPoint viewPosition = [self convertPoint: kitPosition toPage: thePage];
 NSString *fullText = [thePage string];
 length = [fullText length];
 theIndex = [thePage characterIndexAtPoint:viewPosition];
 if (theIndex < 0)
 return NO;
 
 if (self.sourceFiles == nil)
 [self setupSourceFiles];
 numberOfFiles = [self.sourceFiles count];
 
 sourceText[0] = [[self.myDocument textView] string];
 sourcelength[0] = [sourceText[0] length];
 
 if (numberOfFiles > 0) {
 for (i = 0; i < numberOfFiles; i++) {
 
 theEncoding = [self.myDocument encoding];
 myData = [NSData dataWithContentsOfFile:[self.sourceFiles objectAtIndex:i]];
 
 // data in source
 firstBytes = [[NSString alloc] initWithData:myData encoding:NSMacOSRomanStringEncoding];
 length1 = [firstBytes length];
 done = NO;
 linesTested = 0;
 myRange.location = 0;
 myRange.length = 1;
 
 while ((myRange.location < length1) && (!done) && (linesTested < 20)) {
 [firstBytes getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
 myRange.location = end;
 myRange.length = 1;
 linesTested++;
 
 theRange1.location = start; theRange1.length = (end - start);
 testString = [firstBytes substringWithRange: theRange1];
 encodingRange = [testString rangeOfString:@"%!TEX encoding ="];
 offset = 16;
 if (encodingRange.location == NSNotFound) {
 encodingRange = [testString rangeOfString:@"% !TEX encoding ="];
 offset = 17;
 }
 if (encodingRange.location != NSNotFound) {
 done = YES;
 newEncodingRange.location = encodingRange.location + offset;
 newEncodingRange.length = [testString length] - newEncodingRange.location;
 if (newEncodingRange.length > 0) {
 encodingString = [[testString substringWithRange: newEncodingRange]
 stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
 theEncoding = [[TSEncodingSupport sharedInstance] stringEncodingForKey: encodingString];
 }
 } else if ([SUD boolForKey:UseOldHeadingCommandsKey]) {
 encodingRange = [testString rangeOfString:@"%&encoding="];
 if (encodingRange.location != NSNotFound) {
 done = YES;
 newEncodingRange.location = encodingRange.location + 11;
 newEncodingRange.length = [testString length] - newEncodingRange.location;
 if (newEncodingRange.length > 0) {
 encodingString = [[testString substringWithRange: newEncodingRange]
 stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
 theEncoding = [[TSEncodingSupport sharedInstance] stringEncodingForKey: encodingString];
 }
 }
 }
 }
 
// [firstBytes release];
 
 
 
 aString = [TSEncodingSupport stringForSourceData:myData encoding:theEncoding] ;
 sourceText[i + 1] = aString;
 sourcelength[i + 1] = [sourceText[i + 1] length];
 }
 }
 
 found = NO;
 searchWindow = 10;
 testIndex = theIndex;
 numberOfTests = 1;
 
 while ((! found) && (numberOfTests < 20) && (testIndex >= 0)) {
 
 // get surrounding letters back and forward
 if (testIndex >= searchWindow)
 startIndex = testIndex - searchWindow;
 else
 startIndex = 0;
 if (testIndex < (length - (searchWindow + 1)))
 endIndex = testIndex + searchWindow;
 else
 endIndex = length - 1;
 myRange.location = startIndex;
 myRange.length = endIndex - startIndex;
 
 if (myRange.location > [fullText length])
     return NO;
 searchText = [fullText substringWithRange: myRange];
 testIndex = testIndex - 5;
 numberOfTests++;
 
 // search for this in the source
 
 foundOne = NO;
 foundMoreThanOne = NO;
 for (i = 0; i < numberOfFiles + 1; i++) {
 if (foundMoreThanOne)
 break;
 maskRange.location = 0;
 maskRange.length = sourcelength[i];
 searchRange = [sourceText[i] rangeOfString: searchText options:NSLiteralSearch range:maskRange];
 if (searchRange.location != NSNotFound) {
 maskRange.location = searchRange.location + searchRange.length;
 maskRange.length = sourcelength[i] - maskRange.location;
 newSearchRange = [sourceText[i] rangeOfString: searchText options: NSLiteralSearch range:maskRange];
 if (newSearchRange.location == NSNotFound) {
 if (foundOne)
 foundMoreThanOne = YES;
 foundOne = YES;
 foundIndex = i;
 foundlength = sourcelength[i];
 foundRange = searchRange;
 }
 }
 }
 if (foundOne && (!foundMoreThanOne)) {
 found = YES;
     
 if (foundIndex == 0) {
 myTextView = [self.myDocument textView];
 myTextWindow = [self.myDocument textWindow];
 [self.myDocument setTextSelectionYellow: YES];
 } else {
 newDocument = [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfFile:[self.sourceFiles objectAtIndex:(foundIndex - 1)] display:YES];
 myTextView = [newDocument textView];
 myTextWindow = [newDocument textWindow];
 [newDocument setTextSelectionYellow: YES];
 }
     
 // The mark in the color of the theme of the document shown, which may be another than this view's.
 [(foundIndex == 0 ? self.myDocument : newDocument) applyReverseSyncColorToTextView: myTextView];
 correction = theIndex - testIndex + 5;
 correctedFoundRange.location = foundRange.location + correction;
 correctedFoundRange.length = foundRange.length;
 if ((correction < 0) || (correctedFoundRange.location + correctedFoundRange.length) > foundlength)
 correctedFoundRange = foundRange;
 [myTextView setSelectedRange: correctedFoundRange];
 [myTextView scrollRangeToVisible: correctedFoundRange];
 if (! [self.myDocument useFullSplitWindow])
     [myTextWindow makeKeyAndOrderFront:self];
 else
     [self.myDocument revealFullSplitSide: YES];
 return YES;
 }
 }
 
 testIndex = theIndex + 5;
 numberOfTests = 2;
 while ((! found) && (numberOfTests < 20) && (testIndex < length)) {
 
 // get surrounding letters back and forward
 if (testIndex > searchWindow)
 startIndex = testIndex - searchWindow;
 else
 startIndex = 0;
 if (testIndex < (length - (searchWindow + 1)))
 endIndex = testIndex + searchWindow;
 else
 endIndex = length - 1;
 
 theRange.location = startIndex;
 theRange.length = endIndex - startIndex;
 searchText = [fullText substringWithRange: myRange];
 testIndex = testIndex + 5;
 numberOfTests++;
 
 // search for this in the source
 // search for this in the source
 foundOne = NO;
 foundMoreThanOne = NO;
 for (i = 0; i < (numberOfFiles + 1); i++) {
 if (foundMoreThanOne)
 break;
 maskRange.location = 0;
 maskRange.length = sourcelength[i];
 searchRange = [sourceText[i] rangeOfString: searchText options:NSLiteralSearch range:maskRange];
 if (searchRange.location != NSNotFound) {
 maskRange.location = searchRange.location + searchRange.length;
 maskRange.length = sourcelength[i] - maskRange.location;
 newSearchRange = [sourceText[i] rangeOfString: searchText options: NSLiteralSearch range:maskRange];
 if (newSearchRange.location == NSNotFound) {
 if (foundOne)
 foundMoreThanOne = YES;
 foundOne = YES;
 foundIndex = i;
 foundlength = sourcelength[i];
 foundRange = searchRange;
 }
 }
 }
 if (foundOne && (!foundMoreThanOne)) {
 found = YES;
 if (foundIndex == 0) {
 myTextView = [self.myDocument textView];
 myTextWindow = [self.myDocument textWindow];
 } else {
 newDocument = [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfFile:[self.sourceFiles objectAtIndex:(foundIndex - 1)] display:YES];
 myTextView = [newDocument textView];
 myTextWindow = [newDocument textWindow];
 }
 mySelectedAttributes = [myTextView selectedTextAttributes];
 newSelectedAttributes = [NSMutableDictionary dictionaryWithDictionary: mySelectedAttributes];
 [newSelectedAttributes setObject:[NSColor yellowColor] forKey:NSBackgroundColorAttributeName];
 // FIXME: use temporary attributes instead of abusing the text selection
 [myTextView setSelectedTextAttributes: newSelectedAttributes];
 correction = testIndex - theIndex - 10;
 if ((correction < 0) || (foundRange.location < correction))
 correctedFoundRange = foundRange;
 else {
 correctedFoundRange.location = foundRange.location - correction;
 correctedFoundRange.length = foundRange.length;
 }
 [myTextView setSelectedRange: correctedFoundRange];
 [myTextView scrollRangeToVisible: correctedFoundRange];
 if (! [self.myDocument useFullSplitWindow])
     [myTextWindow makeKeyAndOrderFront:self];
 else
     [self.myDocument revealFullSplitSide: YES];
 return YES;
 }
 }
 
 return NO;
 
 }
 

//


//-----------------------------------------------------

/*
- (BOOL)doNewSync: (NSPoint) thePoint
{
	NSInteger				theIndex;
	NSInteger				testIndex;
	NSInteger				pageNumber, numberOfTests;
	NSInteger				searchWindow;
	NSUInteger              sourcelength[NUMBER_OF_SOURCE_FILES + 1];
	NSInteger				startIndex, endIndex;
	NSRange					searchRange, newSearchRange, maskRange, theRange;
	NSString				*searchText;
	NSString				*sourceText[NUMBER_OF_SOURCE_FILES + 1];
	BOOL					found;
	NSInteger				length;
	NSInteger				numberOfFiles;
	NSInteger				i;
	BOOL					foundOne, foundMoreThanOne;
	NSInteger				foundIndex = 0;
	NSRange					foundRange = { 0, 0 };
	NSUInteger              foundlength = 0;
	NSRange					correctedFoundRange;
	NSTextView				*myTextView;
	NSWindow				*myTextWindow;
	NSDictionary			*mySelectedAttributes;
	NSMutableDictionary		*newSelectedAttributes;
    
	id						myData;
	NSStringEncoding		theEncoding;
	NSString				*firstBytes, *encodingString, *testString;
	NSRange					encodingRange, newEncodingRange, myRange, theRange1;
	NSUInteger				length1, start, end, irrelevant;
	BOOL					done;
	NSInteger				linesTested, offset;
	NSString				*aString;
	NSInteger				correction = 0;
    
// This routine causes hangs in version 3. Since it is old fashioned and no longer needed,
// we temporarily comment it out. For most people who picked the modern SyncTeX, the only
// effect will be that when that method doesn't find a match, it will not call Search TeX
// and possibly hang. The slightly bigger problem is that some users misconfigured their
// machines, disabling SyncTeX. They think they are using it, but they aren't. After this
// fix, they won't sync at all.
    
    return NO;
    
// end of fig
    
    
	NSPoint windowPosition = thePoint;
	NSPoint kitPosition = [self convertPoint: windowPosition fromView:nil];
	PDFPage *thePage = [self pageForPoint: kitPosition nearest:YES];
	if (thePage == NULL)
		return NO;
	NSPoint viewPosition = [self convertPoint: kitPosition toPage: thePage];
	pageNumber = [[self document] indexForPage: thePage];
	NSString *fullText = [thePage string];
	length = [fullText length];
	theIndex = [thePage characterIndexAtPoint:viewPosition];
	if (theIndex < 0)
		return NO;
	
	if (sourceFiles == nil)
		[self setupSourceFiles];
	numberOfFiles = [sourceFiles count];
    
	sourceText[0] = [[self.myDocument textView] string];
	sourcelength[0] = [sourceText[0] length];
    
	if (numberOfFiles > 0) {
		for (i = 0; i < numberOfFiles; i++) {
            
			theEncoding = [self.myDocument encoding];
			myData = [NSData dataWithContentsOfFile:[sourceFiles objectAtIndex:i]];
            
			// data in source
			firstBytes = [[NSString alloc] initWithData:myData encoding:NSISOLatin9StringEncoding];
			length1 = [firstBytes length];
			done = NO;
			linesTested = 0;
			myRange.location = 0;
			myRange.length = 1;
            
			while ((myRange.location < length1) && (!done) && (linesTested < 20)) {
				[firstBytes getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
				myRange.location = end;
				myRange.length = 1;
				linesTested++;
                
				theRange1.location = start; theRange1.length = (end - start);
				testString = [firstBytes substringWithRange: theRange1];
				encodingRange = [testString rangeOfString:@"%!TEX encoding ="];
				offset = 16;
				if (encodingRange.location == NSNotFound) {
					encodingRange = [testString rangeOfString:@"% !TEX encoding ="];
					offset = 17;
                }
				if (encodingRange.location != NSNotFound) {
					done = YES;
					newEncodingRange.location = encodingRange.location + offset;
					newEncodingRange.length = [testString length] - newEncodingRange.location;
					if (newEncodingRange.length > 0) {
						encodingString = [[testString substringWithRange: newEncodingRange]
                                          stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
						theEncoding = [[TSEncodingSupport sharedInstance] stringEncodingForKey: encodingString];
					}
				} else if ([SUD boolForKey:UseOldHeadingCommandsKey]) {
					encodingRange = [testString rangeOfString:@"%&encoding="];
					if (encodingRange.location != NSNotFound) {
						done = YES;
						newEncodingRange.location = encodingRange.location + 11;
						newEncodingRange.length = [testString length] - newEncodingRange.location;
						if (newEncodingRange.length > 0) {
							encodingString = [[testString substringWithRange: newEncodingRange]
                                              stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
							theEncoding = [[TSEncodingSupport sharedInstance] stringEncodingForKey: encodingString];
						}
					}
				}
			}
            
			[firstBytes release];
            
            
            
			aString = [[[NSString alloc] initWithData:myData encoding:theEncoding] autorelease];
			if (! aString) {
				aString = [[[NSString alloc] initWithData:myData encoding:NSISOLatin9StringEncoding] autorelease];
			}
            
			sourceText[i + 1] = aString;
			sourcelength[i + 1] = [sourceText[i + 1] length];
		}
	}
    
	found = NO;
	searchWindow = 10;
	testIndex = theIndex;
	numberOfTests = 1;
    
	while ((! found) && (numberOfTests < 20) && (testIndex >= 0)) {
        
		// get surrounding letters back and forward
		if (testIndex >= searchWindow)
			startIndex = testIndex - searchWindow;
		else
			startIndex = 0;
		if (testIndex < (length - (searchWindow + 1)))
			endIndex = testIndex + searchWindow;
		else
			endIndex = length - 1;
        
		myRange.location = startIndex;
		myRange.length = endIndex - startIndex;
		searchText = [fullText substringWithRange: myRange];
		testIndex = testIndex - 5;
		numberOfTests++;
        
		// search for this in the source
        
		foundOne = NO;
		foundMoreThanOne = NO;
		for (i = 0; i < numberOfFiles + 1; i++) {
			if (foundMoreThanOne)
				break;
			maskRange.location = 0;
			maskRange.length = sourcelength[i];
			searchRange = [sourceText[i] rangeOfString: searchText options:NSLiteralSearch range:maskRange];
			if (searchRange.location != NSNotFound) {
				maskRange.location = searchRange.location + searchRange.length;
				maskRange.length = sourcelength[i] - maskRange.location;
				newSearchRange = [sourceText[i] rangeOfString: searchText options: NSLiteralSearch range:maskRange];
				if (newSearchRange.location == NSNotFound) {
					if (foundOne)
						foundMoreThanOne = YES;
					foundOne = YES;
					foundIndex = i;
					foundlength = sourcelength[i];
					foundRange = searchRange;
				}
			}
		}
		if (foundOne && (!foundMoreThanOne)) {
			found = YES;
			if (foundIndex == 0) {
				myTextView = [self.myDocument textView];
				myTextWindow = [self.myDocument textWindow];
				[self.myDocument setTextSelectionYellow: YES];
                mySelectedAttributes = [myTextView selectedTextAttributes];
                newSelectedAttributes = [NSMutableDictionary dictionaryWithDictionary: mySelectedAttributes];
                [newSelectedAttributes setObject:[NSColor yellowColor] forKey:NSBackgroundColorAttributeName];
                // FIXME: use temporary attributes instead of abusing the text selection
                [myTextView setSelectedTextAttributes: newSelectedAttributes];
                correction = theIndex - testIndex + 5;
                correctedFoundRange.location = foundRange.location + correction;
                correctedFoundRange.length = foundRange.length;
                if ((correction < 0) || (correctedFoundRange.location + correctedFoundRange.length) > foundlength)
                    correctedFoundRange = foundRange;
                [myTextView setSelectedRange: correctedFoundRange];
                [myTextView scrollRangeToVisible: correctedFoundRange];
                if (! useFullSplitWindow)
                    [myTextWindow makeKeyAndOrderFront:self];
                return YES;
			} else {
				// newDocument = [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfFile:[sourceFiles objectAtIndex:(foundIndex - 1)] display:YES];
                [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfURL: [NSURL fileURLWithPath: [sourceFiles objectAtIndex:(foundIndex - 1)]] display:YES
                                                                             completionHandler: ^(NSDocument *document, BOOL documentWasAlreadyOpen, NSError *error)
                 {
                     if (document) {
                         NSTextView *myTextView1 = [(TSDocument *)document textView];
                         NSWindow *myTextWindow1 = [(TSDocument *)document textWindow];
                         [(TSDocument *)document setTextSelectionYellow: YES];
                         NSDictionary *mySelectedAttributes1 = [myTextView1 selectedTextAttributes];
                         NSMutableDictionary *newSelectedAttributes1 = [NSMutableDictionary dictionaryWithDictionary: mySelectedAttributes1];
                         [newSelectedAttributes1 setObject:[NSColor yellowColor] forKey:NSBackgroundColorAttributeName];
                         // FIXME: use temporary attributes instead of abusing the text selection
                         [myTextView1 setSelectedTextAttributes: newSelectedAttributes1];
                         NSInteger correction1 = theIndex - testIndex + 5;
                         NSRange correctedFoundRange1;
                         correctedFoundRange1.location = foundRange.location + correction1;
                         correctedFoundRange1.length = foundRange.length;
                         if ((correction1 < 0) || (correctedFoundRange1.location + correctedFoundRange1.length) > foundlength)
                             correctedFoundRange1 = foundRange;
                         [myTextView1 setSelectedRange: correctedFoundRange1];
                         [myTextView1 scrollRangeToVisible: correctedFoundRange1];
                        if (! useFullSplitWindow)
                            [myTextWindow1 makeKeyAndOrderFront:self];
                        }
                 }];
                // WARNING: Next was commented out
                // newDocument = (TSDocument *)returnDocument;
                // // newDocument = [[NSDocumentController sharedDocumentController] currentDocument];
                // myTextView = [newDocument textView];
                // myTextWindow = [newDocument textWindow];
                // [newDocument setTextSelectionYellow: YES];
                // }
                // mySelectedAttributes = [myTextView selectedTextAttributes];
                 // newSelectedAttributes = [NSMutableDictionary dictionaryWithDictionary: mySelectedAttributes];
                // [newSelectedAttributes setObject:[NSColor yellowColor] forKey:NSBackgroundColorAttributeName];
                 // // FIXME: use temporary attributes instead of abusing the text selection
                // [myTextView setSelectedTextAttributes: newSelectedAttributes];
                // correction = theIndex - testIndex + 5;
                // correctedFoundRange.location = foundRange.location + correction;
                // correctedFoundRange.length = foundRange.length;
                // if ((correction < 0) || (correctedFoundRange.location + correctedFoundRange.length) > foundlength)
                // correctedFoundRange = foundRange;
                // [myTextView setSelectedRange: correctedFoundRange];
                // [myTextView scrollRangeToVisible: correctedFoundRange];
                // if (! useFullSplitWindow)
                //      [myTextWindow makeKeyAndOrderFront:self];
                // END OF COMMENT
                return YES;
            }
        }
        
        testIndex = theIndex + 5;
        numberOfTests = 2;
        while ((! found) && (numberOfTests < 20) && (testIndex < length)) {
            
            // get surrounding letters back and forward
            if (testIndex > searchWindow)
                startIndex = testIndex - searchWindow;
            else
                startIndex = 0;
            if (testIndex < (length - (searchWindow + 1)))
                endIndex = testIndex + searchWindow;
            else
                endIndex = length - 1;
            
            theRange.location = startIndex;
            theRange.length = endIndex - startIndex;
            searchText = [fullText substringWithRange: myRange];
            testIndex = testIndex + 5;
            numberOfTests++;
            
            // search for this in the source
            // search for this in the source
            foundOne = NO;
            foundMoreThanOne = NO;
            for (i = 0; i < (numberOfFiles + 1); i++) {
                if (foundMoreThanOne)
                    break;
                maskRange.location = 0;
                maskRange.length = sourcelength[i];
                searchRange = [sourceText[i] rangeOfString: searchText options:NSLiteralSearch range:maskRange];
                if (searchRange.location != NSNotFound) {
                    maskRange.location = searchRange.location + searchRange.length;
                    maskRange.length = sourcelength[i] - maskRange.location;
                    newSearchRange = [sourceText[i] rangeOfString: searchText options: NSLiteralSearch range:maskRange];
                    if (newSearchRange.location == NSNotFound) {
                        if (foundOne)
                            foundMoreThanOne = YES;
                        foundOne = YES;
                        foundIndex = i;
                        foundlength = sourcelength[i];
                        foundRange = searchRange;
                    }
                }
            }
            if (foundOne && (!foundMoreThanOne)) {
                found = YES;
                if (foundIndex == 0) {
                    myTextView = [self.myDocument textView];
                    myTextWindow = [self.myDocument textWindow];
                    mySelectedAttributes = [myTextView selectedTextAttributes];
                    newSelectedAttributes = [NSMutableDictionary dictionaryWithDictionary: mySelectedAttributes];
                    [newSelectedAttributes setObject:[NSColor yellowColor] forKey:NSBackgroundColorAttributeName];
                    // FIXME: use temporary attributes instead of abusing the text selection
                    [myTextView setSelectedTextAttributes: newSelectedAttributes];
                    correction = testIndex - theIndex - 10;
                    if ((correction < 0) || (foundRange.location < correction))
                        correctedFoundRange = foundRange;
                    else {
                        correctedFoundRange.location = foundRange.location - correction;
                        correctedFoundRange.length = foundRange.length;
                    }
                    [myTextView setSelectedRange: correctedFoundRange];
                    [myTextView scrollRangeToVisible: correctedFoundRange];
                    if (! useFullSplitWindow)
                        [myTextWindow makeKeyAndOrderFront:self];
                    return YES;
                } else {
                    // newDocument = [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfFile:[sourceFiles objectAtIndex:(foundIndex - 1)] display:YES];
                    [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfURL: [NSURL fileURLWithPath: [sourceFiles objectAtIndex:(foundIndex - 1)]] display:YES
                                                                                 completionHandler: ^(NSDocument *document, BOOL documentWasAlreadyOpen, NSError *error)
                     {
                         if (document) {
                             NSTextView *myTextView1 = [(TSDocument *)document textView];
                             NSWindow *myTextWindow1 = [(TSDocument *)document textWindow];
                             [(TSDocument *)document setTextSelectionYellow: YES];
                             NSDictionary *mySelectedAttributes1 = [myTextView1 selectedTextAttributes];
                             NSMutableDictionary *newSelectedAttributes1 = [NSMutableDictionary dictionaryWithDictionary: mySelectedAttributes1];
                             [newSelectedAttributes1 setObject:[NSColor yellowColor] forKey:NSBackgroundColorAttributeName];
                             // FIXME: use temporary attributes instead of abusing the text selection
                             [myTextView1 setSelectedTextAttributes: newSelectedAttributes1];
                             NSInteger correction1 = theIndex - testIndex - 10;
                             NSRange correctedFoundRange1;
                         
                             correctedFoundRange1.location = foundRange.location + correction1;
                             correctedFoundRange1.length = foundRange.length;
                         
                             if ((correction1 < 0) || (foundRange.location < correction))
                                 correctedFoundRange1 = foundRange;
                             else {
                                 correctedFoundRange1.location = foundRange.location - correction;
                                 correctedFoundRange1.length = foundRange.length;
                             }
                             [myTextView1 setSelectedRange: correctedFoundRange1];
                             [myTextView1 scrollRangeToVisible: correctedFoundRange1];
                            if (! useFullSplitWindow)
                                [myTextWindow1 makeKeyAndOrderFront:self];
                            }
                     }];
                    return YES;
                }
            }
            
            // WARNING Next was commented out
             // newDocument = (TSDocument *)returnDocument;
             // // newDocument = [[NSDocumentController sharedDocumentController] currentDocument];
            //  myTextView = [newDocument textView];
            //  myTextWindow = [newDocument textWindow];
            //  }
            //  mySelectedAttributes = [myTextView selectedTextAttributes];
            //  newSelectedAttributes = [NSMutableDictionary dictionaryWithDictionary: mySelectedAttributes];
             // [newSelectedAttributes setObject:[NSColor yellowColor] forKey:NSBackgroundColorAttributeName];
            //  // FIXME: use temporary attributes instead of abusing the text selection
            //  [myTextView setSelectedTextAttributes: newSelectedAttributes];
            //  correction = testIndex - theIndex - 10;
            //  if ((correction < 0) || (foundRange.location < correction))
            //  correctedFoundRange = foundRange;
            //  else {
            //  correctedFoundRange.location = foundRange.location - correction;
            //  correctedFoundRange.length = foundRange.length;
            //  }
            //  [myTextView setSelectedRange: correctedFoundRange];
            //  [myTextView scrollRangeToVisible: correctedFoundRange];
            //  if (! useFullSplitWindow)
            //      [myTextWindow makeKeyAndOrderFront:self];
            //  return YES;
             // END OF WARNING
		}
	}
    
	return NO;
    
}
*/


// TODO: This method is way too big and should be split up / simplified
- (void)doSync: (NSPoint)thePoint
{
	NSFileManager	*fileManager;
	NSNumber        *thePageNumber;
	NSString        *syncInfo, *pageSearchString, *valueString;
	NSString        *searchString;
	NSString        *searchOpenString, *searchCloseString;
	NSRange         searchOpenRange, searchCloseRange, myRange;
	NSRange         searchOpenResultRange, searchCloseResultRange;
	NSRange         searchRange, searchResultRange;
	NSRange         smallerRange;
	NSString        *includeFileName;
	NSString        *keyLine;
	NSInteger       pageNumber;
	NSRange         pageRangeStart;
	NSRange         pageRangeEnd;
	NSRange         remainingRange;
	NSRange         thisRange, newRange, foundRange;
	NSNumber        *anotherNumber;
	NSInteger             aNumber;
	NSInteger             syncNumber, oldSyncNumber, y;
	BOOL            found;
	NSUInteger        theStart, theEnd, theContentsEnd;
	NSString        *newFileName, *theExtension;
	NSUInteger        start, end, irrelevant;
	BOOL			result;
    NSStringEncoding      theEncoding;
    
    // An Illustrator file shown as a PDF, or a combined PDF, neither starts nor receives a sync, even with sync files or sources beside it.
    if ([self.myDocument isIllustratorPreview] || [self.myDocument isSpreadCombineResult])
        return;
    if ([self.myDocument externalEditor])
    {
        [self doExternalSync:thePoint];
        return;
    }
    
 	
	NSInteger syncMethod = [SUD integerForKey:SyncMethodKey];
	
	if (syncMethod == SYNCTEXFIRST) {
		result = [self doSyncTeX: thePoint];
		return; // 3.53 change!
			// syncMethod = SEARCHONLY;
		}
	
  	if ((syncMethod == SEARCHONLY) || (syncMethod == SEARCHFIRST)) {
		result = [self doNewSync: thePoint];
		if (result)
			return;
	}
	if (syncMethod == SEARCHONLY)
		return;
	
	includeFileName = nil;
	
	// The code below finds the page number, and the position of the click
	// in view coordinates.
	
	NSPoint windowPosition = thePoint;
	NSPoint kitPosition = [self convertPoint: windowPosition fromView:nil];
	PDFPage *thePage = [self pageForPoint: kitPosition nearest:YES];
	if (thePage == NULL)
		return;
	NSPoint viewPosition = [self convertPoint: kitPosition toPage: thePage];
	pageNumber = [[self document] indexForPage: thePage];
	/*
	 if (pageStyle == PDF_SINGLE_PAGE_STYLE)
	 pageNumber = [myRep currentPage];
	 else {
		 pageNumber = [self pageNumberForPoint:viewPosition];
		 NSPoint originPoint = [self pointForPage: pageNumber];
		 viewPosition.x = viewPosition.x - originPoint.x;
		 viewPosition.y = viewPosition.y - originPoint.y;
		 if (viewPosition.x < 0)
			 viewPosition.x = 0;
		 if (viewPosition.y < 0)
			 viewPosition.y = 0;
	 }
	 */
	
	pageNumber++;
	
	// logInt = viewPosition.x;
	// logNumber = [NSNumber numberWithInt: logInt];
	// NSLog([logNumber stringValue]);
	
	// logInt = viewPosition.y;
	// logNumber = [NSNumber numberWithInt: logInt];
	// NSLog([logNumber stringValue]);
	
	// now convert to pdf coordinates
	NSInteger tempY = viewPosition.y - 14;
	// int yValue = viewPosition.y * 65536;
	NSInteger yValue = tempY * 65536;
	
	// now see if the sync file exists
	fileManager = [NSFileManager defaultManager];
	NSString *fileName = [[self.myDocument fileURL] path];
	NSString *infoFile = [[fileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"pdfsync"];
	if (![fileManager fileExistsAtPath: infoFile])
		return;
	
	/*
	 // worry that the user has tex + ghostscript and the sync file is out of date
	 // to do that, test the date of mydoc.pdf and mydoc.pdfsync
	 NSString *pdfName = [[fileName stringByDeletingPathExtension] stringByAppendingString: @".pdf"];
	 NSDictionary *fattrs = [fileManager fileAttributesAtPath: pdfName traverseLink:NO];
	 pdfDate = [fattrs objectForKey:NSFileModificationDate];
	 fattrs = [fileManager fileAttributesAtPath: infoFile traverseLink:NO];
	 pdfsyncDate = [fattrs objectForKey:NSFileModificationDate];
	 if ([pdfDate timeIntervalSince1970] > [pdfsyncDate timeIntervalSince1970])
	 return;
	 */
	
	// get the contents of the sync file as a string
	NS_DURING
    syncInfo = [NSString stringWithContentsOfFile:infoFile usedEncoding: &theEncoding error:NULL];
	NS_HANDLER
		return;
	NS_ENDHANDLER
	
	if (! syncInfo)
		return;
	
	// remove the first two lines
	myRange.location = 0;
	myRange.length = 1;
	NS_DURING
		[syncInfo getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
	NS_HANDLER
		return;
	NS_ENDHANDLER
	syncInfo = [syncInfo substringFromIndex: end];
	NS_DURING
		[syncInfo getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
	NS_HANDLER
		return;
	NS_ENDHANDLER
	syncInfo = [syncInfo substringFromIndex: end];
	
	// find the page number in syncInfo and return if it is not there
	thePageNumber = [NSNumber numberWithInteger:pageNumber];
	pageSearchString = [@"s " stringByAppendingString: [thePageNumber stringValue]];
	pageRangeStart = [syncInfo rangeOfString: pageSearchString];
	if (pageRangeStart.location == NSNotFound)
		return;
	[syncInfo getLineStart: &start end: &end contentsEnd: &irrelevant forRange: pageRangeStart];
	if (pageRangeStart.location != start)
		return;
	
	////////////////////////////////////
	
	// Search backward to the previous page number, if one exists
	// Search forward to the next page number, if one exists
	// Replace syncInfo by the information between these two numbers
	pageNumber = pageNumber - 1;
	thePageNumber = [NSNumber numberWithInteger:pageNumber];
	pageSearchString = [@"s " stringByAppendingString: [thePageNumber stringValue]];
	pageRangeStart = [syncInfo rangeOfString: pageSearchString];
	if (pageRangeStart.location != NSNotFound) {
		smallerRange.location = pageRangeStart.location;
		smallerRange.length = [syncInfo length] - pageRangeStart.location;
		NS_DURING
			syncInfo = [syncInfo substringWithRange: smallerRange];
		NS_HANDLER
			return;
		NS_ENDHANDLER
	}
	pageNumber = pageNumber + 2;
	thePageNumber = [NSNumber numberWithInteger:pageNumber];
	pageSearchString = [@"s " stringByAppendingString: [thePageNumber stringValue]];
	pageRangeEnd = [syncInfo rangeOfString: pageSearchString];
	if (pageRangeEnd.location != NSNotFound) {
		smallerRange.location = 0;
		smallerRange.length = pageRangeEnd.location;
		NS_DURING
			syncInfo = [syncInfo substringWithRange: smallerRange];
		NS_HANDLER
			return;
		NS_ENDHANDLER
	}
	
	// Search backwards to any line starting with "p ". Remove this first stuff.
	// Ignore lines beginning with "p* ".
	pageNumber = pageNumber - 1;
	thePageNumber = [NSNumber numberWithInteger:pageNumber];
	pageSearchString = [@"s " stringByAppendingString: [thePageNumber stringValue]];
	pageRangeStart = [syncInfo rangeOfString: pageSearchString];
	
	if (pageRangeStart.location == NSNotFound)
		return;
	[syncInfo getLineStart: &start end: &end contentsEnd: &irrelevant forRange: pageRangeStart];
	if (pageRangeStart.location != start)
		return;
	
	searchString = @"p ";
	searchRange.location = 0; searchRange.length = pageRangeStart.location;
	
	searchResultRange = [syncInfo rangeOfString: searchString options:NSBackwardsSearch range: searchRange];
	if (!(searchResultRange.location == NSNotFound)) {
		NS_DURING
			[syncInfo getLineStart: &theStart end: &theEnd contentsEnd: nil forRange: searchResultRange];
		NS_HANDLER
			return;
		NS_ENDHANDLER
		if (theStart != searchResultRange.location)
			return;
		smallerRange.location = theEnd;
		smallerRange.length = [syncInfo length] - theEnd;
		NS_DURING
			syncInfo = [syncInfo substringWithRange: smallerRange];
		NS_HANDLER
			return;
		NS_ENDHANDLER
	}
	
	// Now syncInfo contains exactly the required information for the given page
	// and nothing more. (Also if includeFileName is not nil, it contains the name
	// of the include file being examined --- NOT NOW)
	
	// Search  for "p 15 683402 6834958" to find the first
	// element whose y-coordinate is lower than the y-coordinate of the click
	// Back up one element and use the first number to find the corresponding
	// line number; select that line
	
	found = YES;
	syncNumber = -1;
	y = 0;
	remainingRange.location = 0;
	remainingRange.length = [syncInfo length];
	do {
		oldSyncNumber = syncNumber;
		searchResultRange = [syncInfo rangeOfString: @"p " options: NSLiteralSearch range: remainingRange];
		if (searchResultRange.location == NSNotFound)
		{found = NO; break;}
		
		NS_DURING
			[syncInfo getLineStart: &theStart end: &theEnd contentsEnd: nil forRange: searchResultRange];
		NS_HANDLER
			return;
		NS_ENDHANDLER
		remainingRange.location = theEnd + 1;
		remainingRange.length = [syncInfo length] - remainingRange.location;
		if (theStart == searchResultRange.location) {
			
			
			newRange.location = theStart;
			newRange.length = theEnd - theStart;
			NS_DURING
				keyLine = [syncInfo substringWithRange: newRange];
			NS_HANDLER
				return;
			NS_ENDHANDLER
			
			searchResultRange = [keyLine rangeOfCharacterFromSet: [NSCharacterSet decimalDigitCharacterSet]];
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			NS_DURING
				keyLine = [keyLine substringWithRange: newRange];
			NS_HANDLER
				return;
			NS_ENDHANDLER
			syncNumber = [keyLine integerValue]; // number of entry
			
			searchResultRange = [keyLine rangeOfString: @" "];
			if (searchResultRange.location == NSNotFound)
				return;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			NS_DURING
				keyLine = [keyLine substringWithRange: newRange];
			NS_HANDLER
				return;
			NS_ENDHANDLER
			searchResultRange = [keyLine rangeOfCharacterFromSet: [NSCharacterSet decimalDigitCharacterSet]];
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			NS_DURING
				keyLine = [keyLine substringWithRange: newRange];
			NS_HANDLER
				return;
			NS_ENDHANDLER
			
			searchResultRange = [keyLine rangeOfString: @" "];
			if (searchResultRange.location == NSNotFound)
				return;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			NS_DURING
				keyLine = [keyLine substringWithRange: newRange];
			NS_HANDLER
				return;
			NS_ENDHANDLER
			y = [keyLine integerValue];
		}
	}
	while (found && (y > yValue));
	
	if ((oldSyncNumber < 0) && (syncNumber < 0))
		return;
	
	if (oldSyncNumber < 0)
		oldSyncNumber = syncNumber;
	
	anotherNumber = [NSNumber numberWithInteger:oldSyncNumber];
	pageSearchString = [@"l " stringByAppendingString: [anotherNumber stringValue]];
	/*
	 pageRangeStart = [syncInfo rangeOfString: pageSearchString];
	 if (pageRangeStart.location == NSNotFound) {
		 syncInfo = [NSString stringWithContentsOfFile:infoFile];
		 pageRangeStart = [syncInfo rangeOfString: pageSearchString];
	 }
	 */
	syncInfo = [NSString stringWithContentsOfFile:infoFile usedEncoding: &theEncoding error:NULL];

	pageRangeStart = [syncInfo rangeOfString: pageSearchString];
	NS_DURING
		[syncInfo getLineStart: &theStart end: &theEnd contentsEnd: nil forRange: pageRangeStart];
	NS_HANDLER
		return;
	NS_ENDHANDLER
	newRange.location = theStart;
	newRange.length = (theEnd - theStart);
	foundRange.location = newRange.location;
	foundRange.length = newRange.length;
	thisRange = [syncInfo rangeOfString: @" " options: NSLiteralSearch range: newRange];
	newRange.location = thisRange.location + 1;
	newRange.length = theEnd - newRange.location;
	thisRange = [syncInfo rangeOfString: @" " options: NSLiteralSearch range: newRange];
	newRange.location = thisRange.location + 1;
	newRange.length = theEnd - newRange.location;
	NS_DURING
		valueString = [syncInfo substringWithRange: newRange];
	NS_HANDLER
		return;
	NS_ENDHANDLER
	
	aNumber = [valueString integerValue];
	
	// at this point, we know the line number containing the click, but we must still find the
	// name of the file which contains that line. So we search backward from found range, for
	// ( without a matching later ). If we found one, then it will give the name of the
	// file. Otherwise the file is the current file.
	
	NSRange         lineRange, oneLineRange;
	NSString        *theLine, *theFile;
	NSMutableArray  *theStack;
	NSInteger             stackPointer;
	
	searchCloseString = @")";
	searchOpenString = @"(";
	
	theStack = [NSMutableArray arrayWithCapacity: 10];
	stackPointer = -1;
	
	lineRange.location = 0;
	lineRange.length = 1;
	while (lineRange.location <= foundRange.location) {
		
		searchCloseRange.location = lineRange.location; searchCloseRange.length = foundRange.location - lineRange.location;
		searchCloseResultRange = [syncInfo rangeOfString: searchCloseString options:0 range: searchCloseRange];
		searchOpenRange.location = lineRange.location; searchOpenRange.length = foundRange.location - lineRange.location;
		searchOpenResultRange = [syncInfo rangeOfString: searchOpenString options:0 range: searchOpenRange];
		if ((searchOpenResultRange.location == NSNotFound) && (searchCloseResultRange.location == NSNotFound))
			break;
		else if (searchOpenResultRange.location == NSNotFound)
			lineRange.location = searchCloseResultRange.location;
		else if (searchCloseResultRange.location == NSNotFound)
			lineRange.location = searchOpenResultRange.location;
		else if (searchOpenResultRange.location <= searchCloseResultRange.location)
			lineRange.location = searchOpenResultRange.location;
		else
			lineRange.location = searchCloseResultRange.location;
		
		NS_DURING
			[syncInfo getLineStart: &theStart end: &theEnd contentsEnd: &theContentsEnd forRange: lineRange];
		NS_HANDLER
			return;
		NS_ENDHANDLER
		
		lineRange.location = theEnd;
		oneLineRange.location = theStart;
		oneLineRange.length = theContentsEnd - theStart;
		if (oneLineRange.length >= 1) {
			theLine = [syncInfo substringWithRange: oneLineRange];
			if ([theLine characterAtIndex:0] == '(') {
				stackPointer++;
				oneLineRange.location++;
				oneLineRange.length--;
				// A bare "(" in a damaged .pdfsync still opens a level, with no file, so the stack stays in step.
				theFile = oneLineRange.length > 0 ? [syncInfo substringWithRange: oneLineRange] : @"";
				[theStack insertObject:theFile atIndex: MIN((NSUInteger)stackPointer, [theStack count])];
			} else if ([theLine characterAtIndex:0] == ')') {
				if (stackPointer >= 0)
					stackPointer--;
			}
			
		}
	}
	
	includeFileName = nil;
	if (stackPointer >= 0 && (NSUInteger)stackPointer < [theStack count])
		includeFileName = [theStack objectAtIndex: stackPointer];
	if ([includeFileName length] == 0)
		includeFileName = nil;
	
	if (includeFileName == nil) {
		[self.myDocument toLine:aNumber];
		[[self.myDocument  textWindow] makeKeyAndOrderFront:self];
	} else {
		newFileName = [[[[self.myDocument fileURL] path] stringByDeletingLastPathComponent] stringByAppendingString:@"/"];
		newFileName = [newFileName stringByAppendingString: includeFileName];
		theExtension = [newFileName pathExtension];
		if ([theExtension length] == 0)
			includeFileName = [[newFileName stringByStandardizingPath] stringByAppendingPathExtension: @"tex"];
		else
			includeFileName = [newFileName stringByStandardizingPath];
            // newDocument = [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfFile:includeFileName display:YES];
            [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfURL: [NSURL fileURLWithPath: includeFileName] display:YES
                    completionHandler: ^(NSDocument *document, BOOL documentWasAlreadyOpen, NSError *error)
                                    {
                                        [(TSDocument *)document toLine:aNumber];
                                        [[(TSDocument *)document textWindow] makeKeyAndOrderFront:self];
                                    }];
       
	}
}



// Magnifying Glass:
// new routine uses NSWindow's caching mechanisim
//		this is done by calling cacheImageInRect, restoreCachedImage, discardCachedImage
// this seems to be faster and the trace is cleaner because it completely redraws
// level:	1=normal (150x100), 2=large (380x250). 3>=whole window
// 		specify the starting level (size) of magnifying glass according to currentMouseMode
// 		or (clickCount and mouseMode).
//		then the level can be incremented by double or more click and/or option key.
//		for example, if mouseMode is not magnifying glass, a quadruple click or
//		(a triple click and option key) gives you the whole window.  Well, this isn't
//		a recommended way to use it, but you get an idea.
// magScale
//		default magScale is 0.4 which is 250%
//		command key sets magScale to 0.25 (400%)
//		control ket sets magScale to 0.66666 (150%)
//		you may combine shift key to shrink


- (void)drawDotsForPage:(NSInteger)page atPoint: (NSPoint)p
{
		NSFileManager	*fileManager;
		NSInteger             pageNumber;
		NSNumber        *thePageNumber;
		NSString         *syncInfo, *pageSearchString, *keyLine;
		NSRange         pageRangeStart, myRange;
		NSRange         pageRangeEnd, smallerRange;
		NSRange         remainingRange, searchResultRange;
		NSRange         newRange;
		NSInteger             x, y;
		NSUInteger        theStart, theEnd;
		double          newx, newy;
		NSRect          smallRect;
		NSColor         *backColor;
		NSUInteger        start, end, irrelevant;
        NSStringEncoding theEncoding;

// BUG: This causes a crash if NSDocument is being closed and the pdf window needs to be redrawn
//	if (! [self.myDocument syncState])
//	 	return;
	
	if (! showSync)
		return;

	pageNumber = page + 1;

	// now convert to pdf coordinates
	// int yValue = viewPosition.y * 65536;

	// now see if the sync file exists
	fileManager = [NSFileManager defaultManager];
	NSString *fileName = [[self.myDocument fileURL] path];
	NSString *infoFile = [[fileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"pdfsync"];
	if (![fileManager fileExistsAtPath: infoFile])
		return;

	// get the contents of the sync file as a string
	NS_DURING
    syncInfo = [NSString stringWithContentsOfFile:infoFile usedEncoding: &theEncoding error:NULL];

	NS_HANDLER
		return;
	NS_ENDHANDLER

	// throw away the first two lines


	if (! syncInfo)
		return;

	// remove the first two lines
	myRange.location = 0;
	myRange.length = 1;
	NS_DURING
	[syncInfo getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
	NS_HANDLER
	return;
	NS_ENDHANDLER
	syncInfo = [syncInfo substringFromIndex: end];
	NS_DURING
	[syncInfo getLineStart: &start end: &end contentsEnd: &irrelevant forRange: myRange];
	NS_HANDLER
	return;
	NS_ENDHANDLER
	syncInfo = [syncInfo substringFromIndex: end];


	// find the page number in syncInfo and return if it is not there
	thePageNumber = [NSNumber numberWithInteger:pageNumber];
	pageSearchString = [@"s " stringByAppendingString: [thePageNumber stringValue]];
	pageRangeStart = [syncInfo rangeOfString: pageSearchString];
	if (pageRangeStart.location == NSNotFound)
		return;
	[syncInfo getLineStart: &start end: &end contentsEnd: &irrelevant forRange: pageRangeStart];
	if (pageRangeStart.location != start) {
		return;
		}

	// Search forward to the next page number, if one exists
	// Replace syncInfo by the information between these two numbers
	smallerRange.location = pageRangeStart.location;
	smallerRange.length = [syncInfo length] - pageRangeStart.location;
	NS_DURING
	syncInfo = [syncInfo substringWithRange: smallerRange];
	NS_HANDLER
	return;
	NS_ENDHANDLER

	pageNumber = pageNumber + 1;
	thePageNumber = [NSNumber numberWithInteger:pageNumber];
	pageSearchString = [@"s " stringByAppendingString: [thePageNumber stringValue]];
	pageRangeEnd = [syncInfo rangeOfString: pageSearchString];
	if (pageRangeEnd.location != NSNotFound) {
		smallerRange.location = 0;
		smallerRange.length = pageRangeEnd.location;
		NS_DURING
		syncInfo = [syncInfo substringWithRange: smallerRange];
		NS_HANDLER
		return;
		NS_ENDHANDLER
		}

	// backColor = [NSColor blackColor];
	backColor = [NSColor colorWithDeviceRed:0.4   green:0.4    blue:0.4     alpha: .60];
	[backColor set];

	remainingRange.location = 0;
	remainingRange.length = [syncInfo length];
	do {
		if (remainingRange.length <= 0)
			return;
		searchResultRange = [syncInfo rangeOfString: @"p" options: NSLiteralSearch range: remainingRange];
		if (searchResultRange.location == NSNotFound)
			return;

		NS_DURING
		[syncInfo getLineStart: &theStart end: &theEnd contentsEnd: nil forRange: searchResultRange];
		NS_HANDLER
		return;
		NS_ENDHANDLER
		remainingRange.location = theEnd + 1;
		remainingRange.length = [syncInfo length] - remainingRange.location;
		if (searchResultRange.location == theStart) {
			newRange.location = theStart;
			newRange.length = theEnd - theStart;
			NS_DURING
			keyLine = [syncInfo substringWithRange: newRange];
			NS_HANDLER
			return;
			NS_ENDHANDLER

			searchResultRange = [keyLine rangeOfCharacterFromSet: [NSCharacterSet decimalDigitCharacterSet]];
			if (newRange.location == NSNotFound)
				break;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			NS_DURING
			keyLine = [keyLine substringWithRange: newRange];
			NS_HANDLER
			return;
			NS_ENDHANDLER

			searchResultRange = [keyLine rangeOfString: @" "];
			if (searchResultRange.location == NSNotFound)
				break;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			NS_DURING
			keyLine = [keyLine substringWithRange: newRange];
			NS_HANDLER
			return;
			NS_ENDHANDLER
			searchResultRange = [keyLine rangeOfCharacterFromSet: [NSCharacterSet decimalDigitCharacterSet]];
			if (searchResultRange.location == NSNotFound)
				break;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			NS_DURING
			keyLine = [keyLine substringWithRange: newRange];
			NS_HANDLER
			return;
			NS_ENDHANDLER
			x = [keyLine integerValue];

			searchResultRange = [keyLine rangeOfString: @" "];
			if (searchResultRange.location == NSNotFound)
				break;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			NS_DURING
			keyLine = [keyLine substringWithRange: newRange];
			NS_HANDLER
			return;
			NS_ENDHANDLER
			y = [keyLine integerValue];

			newx = x / 65536.0;
			newy = y / 65536.0;

			smallRect.origin.x = newx - 2.0 + p.x;
			smallRect.origin.y = newy- 3.0 + p.y;

			smallRect.size.width = 10;
			smallRect.size.height = 10;

			[NSBezierPath fillRect: smallRect];
			}
		}


	while (remainingRange.length > 0);
}

- (void) cancelSearch
{
	if ([[self document] isFinding])
		[[self document] cancelFindString];
}


#pragma mark =====magnifying glass=====

// WARNING: Modified Version

- (void)updateBackground: (NSRect)aRect
{
	NSRect theRect = NSIntersectionRect(aRect, [self visibleRect]);
	[self displayRect: theRect];
}





// change mouse mode when a modifier key is pressed
- (void)flagsChanged:(NSEvent *)theEvent
{
	if (([theEvent modifierFlags] & NSEventModifierFlagCommand) && (!([theEvent modifierFlags] & NSEventModifierFlagOption)))
		currentMouseMode = NEW_MOUSE_MODE_SELECT_TEXT;
	else if ([theEvent modifierFlags] & NSEventModifierFlagControl)
		currentMouseMode = NEW_MOUSE_MODE_SCROLL;
	else if ([theEvent modifierFlags] & NSEventModifierFlagCommand)
		currentMouseMode = NEW_MOUSE_MODE_SELECT_PDF;
	else if ([theEvent modifierFlags] & NSEventModifierFlagOption)
		currentMouseMode = MOUSE_MODE_MAG_GLASS;
	else
		currentMouseMode = mouseMode;
	
	[[self window] invalidateCursorRectsForView: self]; // this updates the cursor rects
}

- (void)setMagnification: (double)magnification
{
	[self cleanupMarqueeKeepingPinnedLinkPreview];

	// The fields show the magnification rounded, as when it changes in other ways, and only for
	// the part in use: the other part of a split takes the magnification of the first (#101).
	[self setScaleFactor: magnification];
	[self scaleChanged: nil];
	[myScale1 display];
}

- (void)resetMagnification
{
	double	theMagnification;

	theMagnification = [SUD floatForKey:PdfMagnificationKey];

	if (theMagnification != [self magnification])
		[self setMagnification: theMagnification];
}


- (void)changeMagnification:(NSNotification *)aNotification
{
	[self resetMagnification];
}






// Left and right arrows perform page up and page down if horizontal scroll bar is inactive
// Replied by Yusuke Terada routine below to fix Yosemite reversal in single and double page mode
/*
- (void)keyDown:(NSEvent *)theEvent
{
	NSString	*theKey;
	unichar		key;
 
 
    

	theKey = [theEvent characters];
	if ([theKey length] >= 1)
		key = [theKey characterAtIndex:0];
	else
		key = 0;
	
	if ((key == NSLeftArrowFunctionKey) && ([theEvent modifierFlags] & NSEventModifierFlagCommand)) {
		[self previousPage:self];
	} else if ((key == NSRightArrowFunctionKey) && ([theEvent modifierFlags] & NSEventModifierFlagCommand)) {
		[self nextPage:self];
	} else if (((key == NSLeftArrowFunctionKey) || (key == NSRightArrowFunctionKey)) &&
				([SUD boolForKey: LeftRightArrowsAlwaysPageKey] ||
				! [[[[self documentView] enclosingScrollView] horizontalScroller] isEnabled])
		) {
		if (key == NSLeftArrowFunctionKey)
			[self previousPage:self];
		else
			[self nextPage:self];
	} else {
		[super keyDown:theEvent];
	}
}
*/

- (BOOL)performKeyEquivalent:(NSEvent *)theEvent
{
    // In the combined window the source editor is another view of this window. Its own Find
    // commands run only when it is first responder; these run only for the Preview view.
    if (([self.myDocument useFullSplitWindow]) && (! ([[self window] firstResponder] == self)))
        return NO;

    return [self performPreviewFindKeyEquivalent:theEvent];
}

    

// In single page and two pages display, the vertical range the shown page or spread can scroll
// through, in clip view coordinates. NO when it cannot scroll: the page fits.
// A hidden overlay scroller still has a scrollable range.
- (BOOL)paginatedScrollMinimum:(CGFloat *)minimumOut maximum:(CGFloat *)maximumOut
{
    if (self.displayMode != kPDFDisplaySinglePage && self.displayMode != kPDFDisplayTwoUp)
        return NO;
    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    if (!self.document.pageCount || !clip || NSIsEmptyRect(clip.bounds)) return NO;
    NSRect bounds = clip.bounds, lower = bounds, upper = bounds;
    NSRect documentRect = clip.documentRect;
    NSEdgeInsets insets = scroll.contentInsets;
    CGFloat margin = bounds.size.height + fabs(insets.top) + fabs(insets.bottom) + 1;
    lower.origin.y = NSMinY(documentRect) - margin;
    upper.origin.y = NSMaxY(documentRect) + margin;
    // Query only the limits: macOS 26 may shift an interior clip-view origin.
    CGFloat minimum = [clip constrainBoundsRect:lower].origin.y;
    CGFloat maximum = [clip constrainBoundsRect:upper].origin.y;
    // The scrollable test is measured on screen; the clip bounds are magnified.
    CGFloat magnification = scroll.magnification;
    if (!isfinite(magnification) || magnification <= 0) magnification = 1;
    if (!isfinite(minimum) || !isfinite(maximum) || (maximum - minimum) * magnification <= 0.5)
        return NO;
    *minimumOut = minimum;
    *maximumOut = maximum;
    return YES;
}

// In paginated views, bare vertical arrows scroll within a zoomed page.
- (BOOL)scrollVerticalArrowWithinPage:(NSEvent *)event
{
    if (self.displayMode != kPDFDisplaySinglePage && self.displayMode != kPDFDisplayTwoUp)
        return NO;
    if (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                               NSEventModifierFlagControl | NSEventModifierFlagShift))
        return NO;
    NSString *characters = event.charactersIgnoringModifiers;
    if (characters.length != 1) return NO;
    unichar key = [characters characterAtIndex:0];
    if (key != NSUpArrowFunctionKey && key != NSDownArrowFunctionKey) return NO;

    CGFloat minimum, maximum;
    if (![self paginatedScrollMinimum:&minimum maximum:&maximum])
        return NO;
    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    NSRect bounds = clip.bounds;
    // Line scrolling is measured on screen; the clip bounds are magnified.
    CGFloat magnification = scroll.magnification;
    if (!isfinite(magnification) || magnification <= 0) magnification = 1;

    CGFloat step = scroll.verticalLineScroll;
    if (!isfinite(step) || step <= 0) step = 10;
    step /= magnification;
    CGFloat direction = key == NSDownArrowFunctionKey ? 1 : -1;
    if (!clip.isFlipped) direction = -direction;
    NSPoint origin = bounds.origin;
    origin.y = fmin(fmax(origin.y + direction * step, minimum), maximum);
    [clip scrollToPoint:origin];
    [scroll reflectScrolledClipView:clip];
    // Consume the event even at the limit, so PDFKit cannot turn the page.
    return YES;
}

// Page Up and Page Down in single page and two pages display, as Preview does on macOS 15 and 26:
// a page or spread that fits turns; a larger one scrolls by a screen, and from its end the next page
// or spread is shown from its top, the previous one from its bottom. On macOS 27, PDFKit does
// neither while the view has a top content inset, as under the toolbar of the Preview window.
// Continuous display is left to PDFKit, which scrolls by a screen there.
- (BOOL)pageKeyInPaginatedView:(NSEvent *)event
{
    if (self.displayMode != kPDFDisplaySinglePage && self.displayMode != kPDFDisplayTwoUp)
        return NO;
    if (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                               NSEventModifierFlagControl | NSEventModifierFlagShift))
        return NO;
    NSString *characters = event.charactersIgnoringModifiers;
    if (characters.length != 1) return NO;
    unichar key = [characters characterAtIndex:0];
    if (key != NSPageUpFunctionKey && key != NSPageDownFunctionKey) return NO;
    if (!self.document.pageCount) return NO;
    BOOL down = key == NSPageDownFunctionKey;

    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    CGFloat magnification = scroll.magnification;
    if (!isfinite(magnification) || magnification <= 0) magnification = 1;
    CGFloat minimum, maximum;
    if ([self paginatedScrollMinimum:&minimum maximum:&maximum]) {
        // The end of the page in the direction of the key: the bottom for Page Down.
        BOOL towardMaximum = down == clip.isFlipped;
        CGFloat end = towardMaximum ? maximum : minimum;
        NSPoint origin = clip.bounds.origin;
        if (fabs(end - origin.y) * magnification > 0.5) {
            // A screen, less the part that stays in view, as AppKit pages a scroll view.
            NSEdgeInsets insets = scroll.contentInsets;
            // The top inset is in clip bounds. The bottom inset stays in screen points.
            CGFloat visible = NSHeight(clip.bounds) - fabs(insets.top) - fabs(insets.bottom) / magnification;
            CGFloat overlap = scroll.verticalPageScroll / magnification;
            CGFloat step = visible - overlap > 0 ? visible - overlap : visible;
            origin.y = fmin(fmax(origin.y + (towardMaximum ? step : -step), minimum), maximum);
            [clip scrollToPoint:origin];
            [scroll reflectScrolledClipView:clip];
            return YES;
        }
    }
    // At the end of the page, or a page that fits: the next or previous page or spread. The first
    // and last pages keep the key, as Preview does.
    if (down ? ![self canGoToNextPage] : ![self canGoToPreviousPage])
        return YES;
    if (down)
        [self goToNextPage:self];
    else
        [self goToPreviousPage:self];
    [self layoutDocumentView];
    if ([self paginatedScrollMinimum:&minimum maximum:&maximum]) {
        // The next page from its top, the previous one from its bottom.
        BOOL top = down;
        NSPoint origin = clip.bounds.origin;
        origin.y = top == clip.isFlipped ? minimum : maximum;
        [clip scrollToPoint:origin];
        [scroll reflectScrolledClipView:clip];
    }
    return YES;
}

- (void)keyDown:(NSEvent *)theEvent
{
    NSString	*theKey;
    unichar		key;
    
    if ([self annotationKeyDown: theEvent])
        return;
    if ([self scrollVerticalArrowWithinPage:theEvent])
        return;
    if ([self pageKeyInPaginatedView:theEvent])
        return;
   
    
// In any case, we want to extend the functionality of the left and right arrow keys
    theKey = theEvent.characters;
    if (theKey.length >= 1)
        key = [theKey characterAtIndex:0];
    else
        key = 0;
    
    if ((key == NSLeftArrowFunctionKey) || (key == NSRightArrowFunctionKey))
    {
        if ((key == NSLeftArrowFunctionKey) && ([theEvent modifierFlags] & NSEventModifierFlagCommand)) {
            [self previousPage:self];
        } else if ((key == NSRightArrowFunctionKey) && ([theEvent modifierFlags] & NSEventModifierFlagCommand)) {
            [self nextPage:self];
        } else if (((key == NSLeftArrowFunctionKey) || (key == NSRightArrowFunctionKey)) &&
                   ([SUD boolForKey: LeftRightArrowsAlwaysPageKey] ||
                    ! [[[[self documentView] enclosingScrollView] horizontalScroller] isEnabled])
                   ) {
            if (key == NSLeftArrowFunctionKey)
                [self previousPage:self];
            else
                [self nextPage:self];
            }
        else
            [super keyDown: theEvent];
        
        return;
    }
    
    [super keyDown: theEvent];
}



// When both parts of a split window show a page, PDFKit can ask the part that showed it last
// for the menu of a click on that page in the other part (#31). The part under the click is
// the one that makes the menu.
- (MyPDFKitView *)previewPartForMenuEvent: (NSEvent *)theEvent
{
    NSWindow *window = self.window;
    NSPoint point = [theEvent locationInWindow];
    if (window == nil || (theEvent.window != nil && theEvent.window != window) ||
        NSPointInRect([self convertPoint: point fromView: nil], self.bounds))
        return self;
    // The part whose visible area holds the click, looked for under the content view.
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject: window.contentView ?: self];
    while (views.count > 0) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if (view.isHiddenOrHasHiddenAncestor)
            continue;
        if ([view isKindOfClass: [MyPDFKitView class]]) {
            if (NSPointInRect([view convertPoint: point fromView: nil], view.visibleRect))
                return (MyPDFKitView *)view;
            continue;
        }
        [views addObjectsFromArray: view.subviews];
    }
    return self;
}

- (NSMenu *)menuForEvent:(NSEvent *)theEvent
{
    NSMenu  *aMenu;
    
    MyPDFKitView *part = [self previewPartForMenuEvent: theEvent];
    if (part != self)
        return [part menuForEvent: theEvent];
    
	NSMenu *theMenu = [super menuForEvent: theEvent];
	if (theMenu != nil) {
		menuPoint = [theEvent locationInWindow];
        // NSLog(@"The new values are %f and %f", menuPoint.x, menuPoint.y);
        
		[theMenu insertItemWithTitle: NSLocalizedString(@"Sync", @"Sync") action:@selector(doMenuSync:) keyEquivalent:@"" atIndex:0];
        NSMenuItem *splitItem = [theMenu insertItemWithTitle: NSLocalizedString(@"Split Window", @"Split Window") action:@selector(splitWindow:) keyEquivalent:@"" atIndex:1];
        // Split Window splits the Preview that was clicked, also when the source has the
        // keyboard in the single window.
        if (self.myPDFWindow != nil)
            splitItem.target = self.myPDFWindow;
        [theMenu insertItemWithTitle: NSLocalizedString(@"Link Popups", @"Link Popups") action:@selector(toggleLinkPopups:) keyEquivalent:@"" atIndex:2];
		[theMenu insertItem:[NSMenuItem separatorItem] atIndex:3];
        // Over an internal link, the other part of the window can show its target (#31).
        PDFDestination *linkDestination = [self internalLinkDestinationAtPoint: [self convertPoint: menuPoint fromView: nil]];
        if (linkDestination) {
            NSMenuItem *linkItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Split Window with Link", @"Split Window with Link")
                                                              action: @selector(splitWindowWithLink:) keyEquivalent: @""];
            linkItem.target = self;
            linkItem.representedObject = linkDestination;
            [theMenu insertItem: linkItem atIndex: 2];
        }
        
        // The commands of the annotation menu go to the part in use, which is the one clicked from now on.
        if (_editMode) {
            aMenu = [self.myDocument getAnnotationMenu];
            if (aMenu) {
                theMenu = aMenu;
                [self.window makeFirstResponder: self];
            }
        }
	}
    return theMenu;
}

// The target of the internal link at a point of this view, or nil where there is no link or
// where the link goes to a URL or to another file. These are the links that show popups.
- (PDFDestination *)internalLinkDestinationAtPoint: (NSPoint)viewPoint
{
    PDFPage *page = [self pageForPoint: viewPoint nearest: NO];
    if (page == nil)
        return nil;
    PDFAnnotation *annotation = [page annotationAtPoint: [self convertPoint: viewPoint toPage: page]];
    if (![annotation.type isEqualToString: @"Link"])
        return nil;
    PDFDestination *destination = annotation.destination;
    if (destination.page == nil || destination.page.document != self.document)
        return nil;
    return destination;
}

// Split Window with Link (#31): the other part of the window goes to the target of the link,
// and this part stays where it is.
- (void)splitWindowWithLink: (id)sender
{
    PDFDestination *destination = [sender representedObject];
    if ([destination isKindOfClass: [PDFDestination class]])
        [self.myPDFWindow showLinkDestination: destination besideView: self];
}

- (void)doMenuSync: (id)theItem
{
	[[self window] invalidateCursorRectsForView: self];
    
    // NSLog(@"The values are %f and %f", menuPoint.x, menuPoint.y);
    [self doSync: menuPoint];
}


- (void)resetSearchDelegate
{
	[_searchTable setDelegate:self];
}

- (void)fixStuff
{
	NSMenu			*previewMenu, *menu;
	NSArray			*menuArray;
	NSEnumerator	*enumerator;
	id				anObject;
	id              item;
	
	//------Display Format Menu-----------------
	previewMenu = [[[NSApp mainMenu] itemWithTitle:
				NSLocalizedString(@"Preview", @"Preview")] submenu];
	menu = [[previewMenu itemWithTitle:
				NSLocalizedString(@"Display Format", @"Display Format")] submenu];
	// for all items in submenu
	menuArray = [menu itemArray];
	enumerator = [menuArray objectEnumerator];
	while ((anObject = [enumerator nextObject]))
		[anObject setState: NSControlStateValueOff];
	item = [menu itemWithTag: pageStyle];
	[item setState: NSControlStateValueOn];
		
	//-------Magnification Menu------------------
	menu = [[previewMenu itemWithTitle:
					 NSLocalizedString(@"Magnification", @"Magnification")] submenu];
	// for all items in submenu
	menuArray = [menu itemArray];
	enumerator = [menuArray objectEnumerator];
	while ((anObject = [enumerator nextObject]))
		[anObject setState: NSControlStateValueOff];
	item = [menu itemWithTag: resizeOption];
	[item setState: NSControlStateValueOn];
	
	//-------Magnification Controls----------
	[self fixMagnificationControls]; //needed when magnify in split mode
	[self scaleChanged: nil];
	// The page number fields show the page of this view, which the toolbar now works with (#14).
	PDFPage *activePage = [self currentPage];
	if (activePage)
		[self displayPageChange: [[self document] indexForPage: activePage]];
}

- (BOOL)becomeFirstResponder
{
	BOOL	result;
    
	((TSPreviewWindow *)self.myPDFWindow).activeView = self;
	result =  [super becomeFirstResponder];
	[self becomeActiveView];
	return result;
}

// Switch Views in a window that is not split (#60). The view shown and the other view change
// places, each with what it shows: the place at the top edge, the display format, the
// magnification, the selection and a pinned link popup, which comes back at the same place in
// the window. The first time only the place shown is kept as the other view; the view shown
// starts from it without the pinned popup, which stays with the other view. When the PDF is
// shown again, as after typesetting, the other view keeps its place, display format and
// magnification, but like the view shown it no longer has its selection and pinned popup.
- (void)switchToOtherView
{
    if (!self.document.pageCount) return;
    [self cleanupMarqueeKeepingPinnedLinkPreview];
    if (self.handlingLink) [self killTransientLinkPreview];

    TSPreviewPanePlace place = TSPreviewPaneCapture(self);
    NSInteger style = pageStyle, firstStyle = firstPageStyle, resize = resizeOption;
    BOOL autoScales = self.autoScales;
    CGFloat scale = self.scaleFactor;
    PDFSelection *selection = self.currentSelection;
    NSRect viewFrame = [self convertRect:self.bounds toView:nil];
    NSRect popupFrame = NSZeroRect;
    PDFPage *popupPage = [self pinnedLinkPreviewCornerPage];
    TSLinkPreviewView *popup = [self detachPinnedLinkPreviewWithWindowFrame:&popupFrame];
    popupFrame = NSOffsetRect(popupFrame, -NSMinX(viewFrame), -NSMaxY(viewFrame));

    if (self.oldUsed) {
        firstPageStyle = otherViewFirstPageStyle;
        if (pageStyle != otherViewPageStyle) {
            pageStyle = otherViewPageStyle;
            [self setupPageStyle];
        }
        resizeOption = otherViewResizeOption;
        if (otherViewAutoScales)
            [self setAutoScales:YES];
        else {
            // Also Fit to Content Width: its place is put back at the magnification it had, which
            // is fitted again below only if the width of the view has changed since.
            [self setAutoScales:NO];
            [self setMagnification:otherViewScale];
        }
        resizeOption = otherViewResizeOption;
        [self settlePagedScrollers];
        // The selection shown when the PDF was shown again can still be in the PDF shown before.
        [self setCurrentSelection:TSSelectionInDocument(otherViewSelection, self.document)];
        TSPreviewPaneRestore(self, otherViewPlace);
        if (resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH) {
            // Fitted to the width the view has now, as after the window was resized; the place
            // is then put back at that magnification.
            [self fitContentWidth];
            TSPreviewPaneRestore(self, otherViewPlace);
        }
        // A popup pinned while Link Popups was off, with Control, comes back too; turning Link
        // Popups off closed those pinned before.
        if (otherViewPinnedLinkPreview)
            [self attachPinnedLinkPreview:otherViewPinnedLinkPreview windowFrame:NSOffsetRect(otherViewPinnedLinkPreviewFrame,
                NSMinX(viewFrame), NSMaxY(viewFrame))];
    }

    [[NSNotificationCenter defaultCenter] removeObserver:self name:PDFViewDocumentChangedNotification object:self];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(otherViewDocumentChanged:)
        name:PDFViewDocumentChangedNotification object:self];
    // Closing the window keeps the popup of the other view, as that of the view shown: Command-1
    // shows the window again as it was closed (#70).
    self.oldUsed = YES;
    otherViewPlace = place;
    otherViewPageStyle = style;
    otherViewFirstPageStyle = firstStyle;
    otherViewResizeOption = resize;
    otherViewAutoScales = autoScales;
    otherViewScale = scale;
    otherViewSelection = selection;
    otherViewPinnedLinkPreview = popup;
    otherViewPinnedLinkPreviewPage = popup ? popupPage : nil;
    otherViewPinnedLinkPreviewFrame = popupFrame;

    [self scaleChanged:nil];
    [self.myDocument updatePreviewLayoutControls];
}

// PDFKit decides whether a display of single or two pages has a vertical scroll bar when its display
// mode is set, from the magnification then. A scroll bar for another magnification could stay after
// switching views, a new display format or a new magnification: always shown, it moves the pages
// sideways, and the same view would be shown elsewhere when it comes back. The display mode is set
// again with the magnification the view now has.
// The top inset of the scroll view does not tell this: it is the band divided by the magnification
// above unit scale, and a new magnification does not set it until the view is laid out again.
// The place at the top of a view that is switched was put that much under the band (#83).
- (NSPoint)readableTopInWindow
{
    NSClipView *clip = self.documentView.enclosingScrollView.contentView;
    NSPoint edge = TSPreviewPaneWindowEdge(self);
    if (!clip)
        return edge;
    NSRect seen = [clip convertRect:TSDocumentWindowRectBelowToolbar(clip, clip.bounds) toView:nil];
    return NSIsEmptyRect(seen) ? edge : NSMakePoint(edge.x, NSMaxY(seen));
}

- (void)settlePagedScrollers
{
    PDFDisplayMode mode = self.displayMode;
    if (mode == kPDFDisplaySinglePage)
        [self setDisplayMode:kPDFDisplaySinglePageContinuous];
    else if (mode == kPDFDisplayTwoUp)
        [self setDisplayMode:kPDFDisplayTwoUpContinuous];
    else
        return;
    [self setDisplayMode:mode];
}

// Another PDF, as after typesetting: the selection and the pinned popup of the other view
// belong to the PDF shown before, and go as those of the view shown do (#60).
- (void)otherViewDocumentChanged:(NSNotification *)notification
{
    otherViewSelection = nil;
    [self closeOtherViewPinnedLinkPreview];
}

- (void)closeOtherViewPinnedLinkPreview
{
    otherViewPinnedLinkPreview = nil;
    otherViewPinnedLinkPreviewPage = nil;
}

- (void)closeOtherViewPinnedLinkPreviewOnPages:(NSIndexSet *)pages
{
    PDFPage *page = otherViewPinnedLinkPreviewPage ?: [otherViewPinnedLinkPreview awayPlaceOnPage:NULL];
    if (page.document != [self document]) page = nil;
    if (TSLinkPreviewTouchesPages(otherViewPinnedLinkPreview, page, pages))
        [self closeOtherViewPinnedLinkPreview];
}

// The page under the upper left corner of the pinned popup, on which it lies (#56); nil without one.
- (PDFPage *)pinnedLinkPreviewCornerPage
{
    if (![self hasPinnedLinkPreview]) return nil;
    NSRect frame = [self convertRect:pinnedLinkPreview.frame fromView:pinnedLinkPreview.superview];
    NSPoint corner = NSMakePoint(NSMinX(frame), self.isFlipped ? NSMinY(frame) : NSMaxY(frame));
    return [self pageForPoint:corner nearest:YES];
}

// The page the pinned popup lies on, or goes back to while it is away from it (#35).
- (PDFPage *)pinnedLinkPreviewPlacePage
{
    if (![self hasPinnedLinkPreview]) return nil;
    return [pinnedLinkPreview awayPlaceOnPage:NULL] ?: [self pinnedLinkPreviewCornerPage];
}

// The toolbar, the Preview menu and the search results work with this view from now on,
// whether or not it has the keyboard focus (#25).
- (void)becomeActiveView
{
	((TSPreviewWindow *)self.myPDFWindow).activeView = self;
	[self fixStuff];
	[self resetSearchDelegate];
	// The drawer's outline shows the page of the active part (#25).
	PDFPage *activePage = [self currentPage];
	if (activePage)
		[self showPageInOutline: [[self document] indexForPage: activePage]];
    [self.myDocument updatePreviewLayoutControls];
    [self previewStateChanged];
}


- (void)fixMagnificationControls
{
	if (scaleMag == 0)
		scaleMag = 100;
	[myScale setIntegerValue:scaleMag];
    [smyScale setIntegerValue:scaleMag];
	[myScale1 setIntegerValue:scaleMag];
}

- (NSMutableArray *)getSearchResults
{
	return _searchResults;
}

- (void)setProtectFind: (BOOL)value
{
	protectFind = value;
}

- (void) setShowSync: (BOOL)value
{	
	showSync = value;
}

- (void)setNumberSyncRect: (int)value
{
	numberSyncRect = value;
}

- (void)setSyncRect: (int)which originX: (float)x originY: (float)y width: (float)width height: (float)height
{
	syncRect[which].origin.x = x;
	syncRect[which].origin.y = y;
	syncRect[which].size.width = width;
	syncRect[which].size.height = height;
}


// NSWindowDelegate methods

- (NSApplicationPresentationOptions)window:(NSWindow *)window willUseFullScreenPresentationOptions:(NSApplicationPresentationOptions)proposedOptions
{
    NSUInteger NSApplicationPresentationAutoHideToolbar = 2048;
    return (proposedOptions | NSApplicationPresentationAutoHideToolbar);
}


- (void)setDisplayMode:(PDFDisplayMode)mode
{
    // PDFKit's contextual menu changes the display format here, not through
    // changePageStyleTo:; a pinned popup stays on its page all the same (#56).
    BOOL keepsPopup = [self beginKeepingPinnedLinkPreviewOnPage];
    [super setDisplayMode: mode];
    if (keepsPopup) [self layoutDocumentView];
    [self endKeepingPinnedLinkPreviewOnPage: keepsPopup];
    switch (mode) {
        case kPDFDisplaySinglePage: pageStyle = PDF_SINGLE_PAGE_STYLE; break;
        case kPDFDisplayTwoUp: pageStyle = PDF_TWO_PAGE_STYLE; break;
        case kPDFDisplaySinglePageContinuous: pageStyle = PDF_MULTI_PAGE_STYLE; break;
        case kPDFDisplayTwoUpContinuous: pageStyle = PDF_DOUBLE_MULTI_PAGE_STYLE; break;
    }
    [self.myDocument updatePreviewLayoutControls];
}

- (void)windowWillEnterFullScreen:(NSNotification *)notification
{
/*
    oldPageStyle = pageStyle;
    oldResizeOption = resizeOption;
    if (fullscreenPageStyle == 0)
        fullscreenPageStyle = 2;
    if (fullscreenResizeOption == 0)
        fullscreenResizeOption = 3;
    [[self.myDocument myPdfKitView] changePDFViewSizeTo:fullscreenResizeOption];
    [[self.myDocument myPdfKitView] changePageStyleTo: fullscreenPageStyle];
    [[self.myDocument myPdfKitView2] changePDFViewSizeTo:fullscreenResizeOption];
    [[self.myDocument myPdfKitView2] changePageStyleTo: fullscreenPageStyle];
*/
    // Preview.app draws full screen dark even when the system is light. Set that
    // before the layout change, and again after it, so a new scroll view follows.
    TSPreviewUseDarkFullScreenChrome(self.myPDFWindow, YES);
    [self.myDocument enterFullScreen: notification];
    TSPreviewUseDarkFullScreenChrome(self.myPDFWindow, YES);
}



- (void)windowWillExitFullScreen:(NSNotification *)notification
{
/*
    fullscreenPageStyle = pageStyle;
    fullscreenResizeOption = resizeOption;
    [[self.myDocument myPdfKitView] changePDFViewSizeTo: oldResizeOption];
    [[self.myDocument myPdfKitView] changePageStyleTo:oldPageStyle];
    [[self.myDocument myPdfKitView2] changePDFViewSizeTo: oldResizeOption];
    [[self.myDocument myPdfKitView2] changePageStyleTo:oldPageStyle];
*/
    TSPreviewUseDarkFullScreenChrome(self.myPDFWindow, NO);
    [self.myDocument exitFullScreen: notification];
    TSPreviewUseDarkFullScreenChrome(self.myPDFWindow, NO);
}

// The dark appearance is set before the transition. If the transition does not
// finish, leaving full screen is not called, so clear it here.
- (void)windowDidFailToEnterFullScreen:(NSNotification *)notification
{
    (void)notification;
    TSPreviewUseDarkFullScreenChrome(self.myPDFWindow, NO);
}


- (void)windowDidFailToExitFullScreen:(NSWindow *)window
{
    TSDocumentWindowDidFailToExitFullScreen(window);
}


- (NSDrawer *)drawer
{
    return _drawer;
}

#pragma mark - Dark Mode Luminosity Inversion

- (void)applyDarkModeInversionFilter
{
#ifdef MOJAVEORHIGHER
    TSApplyPreviewInversion(self.documentView.enclosingScrollView, YES);
#endif
}

- (void)removeDarkModeInversionFilter
{
#ifdef MOJAVEORHIGHER
    TSApplyPreviewInversion(self.documentView.enclosingScrollView, NO);
#endif
}

- (void)updateDarkModeInversion
{
#ifdef MOJAVEORHIGHER
// changed by Terada (from this line)
    // The hidden DarkModeInvertPreview default is no longer consulted;
    // the Appearance toolbar item (TSPreviewAppearanceModeKey) replaces it.
    if (!_pdfViewReady || _updatingPreviewAppearance) return;
    _updatingPreviewAppearance = YES;
    if (TSPreviewShouldInvert([self previewAppearanceMode], NSApp.effectiveAppearance))
        [self applyDarkModeInversionFilter];
    else
        [self removeDarkModeInversionFilter];
    [self updatePreviewPaperColor];
    [self updateDrawerAppearance];
    // CropBox's outline is white on dark ground.
    [TSPageBoxOutlineView redrawInView:self];
    _updatingPreviewAppearance = NO;
// changed by Terada (until this line)
#endif
}




// added by Terada (from this line)
- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) _pdfViewReady = YES;
    return self;
}

- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self) _pdfViewReady = YES;
    return self;
}

// The selection of a dark preview is drawn screened over the page (TSPreviewAppearance.h).
- (void)tsPreviewSelectionChanged:(NSNotification *)note
{
    (void)note;
    TSPreviewSelectionChanged(self);
}

- (void)setDocument:(PDFDocument *)document
{
    if (self.handlingLink || pinnedLinkPreview) [self doKillPopup];
    BOOL preserveZoom = _pdfViewReady && self.document && document && !self.autoScales;
    CGFloat previousScale = preserveZoom ? self.scaleFactor : 0;
    PDFDocument *previousDocument = self.document;
    if (document != previousDocument)
        [self annotationDocumentWillChange];
    // Both parts show the document's page box, also a part given the document only now.
    if (self.myDocument && self.displayBox != self.myDocument.previewDisplayBox)
        self.displayBox = self.myDocument.previewDisplayBox;
    TSPreviewSetDocument(self, ^{ [super setDocument:document]; });
    TSPreviewApplyDetectedLinks(self);
    // A new document view: the outlines go over its pages.
    [self updateBoxOutlines];
    [TSPreviewScrollerKeeper installInView:self];
    [TSAnnotationSharpness installInView:self];
    // A selection in the PDF shown before would still be copied, with text no longer shown (#60).
    if (document != previousDocument && self.currentSelection)
        [super setCurrentSelection:nil];
    // Apply the resolved direction after PDFKit has installed the new catalog.
    // Explicit source comments and toolbar choices take precedence over the PDF.
    if (document && self.myDocument) {
        self.displaysAsBook = self.myDocument.previewDisplaysAsBook;
        self.displaysRTL = self.myDocument.previewDisplaysRTL;
    }
    [self.myDocument updatePreviewLayoutControls];
    if (preserveZoom) {
        [super setScaleFactor:previousScale];
        [self scaleChanged:nil];
    }
    // Fit to Content Width: a new PDF keeps the magnification until its pages are measured.
    // A PDF whose pages are all measured already, as when the other part of a split window
    // showed it first, is fitted now.
    _measuringContent = NO;
    TSContentWidthTakeToken(self);
    TSContentWidthWatch(self);
    if (previousDocument && previousDocument != document)
        TSContentWidthDocumentVisibilityChanged(previousDocument);
    if (document && resizeOption == NEW_PDF_FIT_TO_CONTENT_WIDTH) {
        if (preserveZoom && !TSContentWidthIsComplete(document, self.displayBox))
            [self measureContentLater];
        else
            [self fitContentWidth];
    }
    [self updateDarkModeInversion];
    __weak MyPDFKitView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf updateDarkModeInversion]; });
}

// The Appearance of the document's Preview, which its Appearance item changes for that document only (Issue #117).
- (NSInteger)previewAppearanceMode
{
    return self.myDocument ? [self.myDocument previewAppearanceMode] : [SUD integerForKey:TSPreviewAppearanceModeKey];
}

// Full screen forces a dark window. The colors of the theme still follow the system and the
// Appearance menu, so a light page is not recoloured by that window.
- (BOOL)themeIsDark
{
    NSAppearance *choosing = self.effectiveAppearance;
    if (objc_getAssociatedObject(self.window, TSPreviewFullScreenDarkKey) != nil)
        choosing = NSApp.effectiveAppearance;
    return [[choosing bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
}

// The font of notes in Settings, and the colors of notes in the theme of the document (#123).
- (TSAnnotationNoteStyle *)annotationNoteStyle
{
    BOOL dark = [self themeIsDark];
    NSDictionary *theme = self.myDocument ? [self.myDocument themeColorsForDark:dark] : (dark ? darkColors : liteColors);
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    return [[TSAnnotationNoteStyle alloc] initWithFont:TSNoteFontFromDefaults(SUD, NoteFontNameKey, NoteFontSizeKey)
                                             textColor:[colors opaqueColorForKey:TSThemeNoteTextKey fromDictionary:theme isWindowDark:dark]
                                       backgroundColor:[colors opaqueColorForKey:TSThemeNoteBackgroundKey fromDictionary:theme isWindowDark:dark]];
}

- (void)updatePreviewPaperColor
{
    if (!_pdfViewReady) return;
    [self.myDocument annotationNoteStyleChanged:nil];
    BOOL dark = [self themeIsDark];
    // The theme of the document's windows (Source › Theme), or that of Settings.
    NSDictionary *theme = self.myDocument ? [self.myDocument themeColorsForDark:dark] : (dark ? darkColors : liteColors);
    NSColor *themeColor = [[TSColorSupport sharedInstance] opaqueColorForKey:@"PreviewBackground"
        fromDictionary:theme isWindowDark:dark];
    NSColor *paper = TSPreviewPaperColor([self previewAppearanceMode], NSApp.effectiveAppearance, themeColor);
    NSColor *old = self.previewPaperColor;
    if (old == paper || [old isEqual:paper]) return;
    self.previewPaperColor = paper;
    TSRedrawPreviewPages(self);
    [TSPageBoxOutlineView redrawInView:self];
    [NSNotificationCenter.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:self];
}

// The paper and the backdrop between the pages, as they are shown: the backdrop in the appearance
// its view is drawn in (TSApplyPreviewInversion), and both through the luminosity filter when the
// pages are shown dark.
// In full screen with pages shown light, PDFKit draws the backdrop as a dark material, a little
// darker than its color (#141414 for #282828 off screen on macOS 27); the band stays apart from
// both, so the color stands for the material.
- (NSArray<NSColor *> *)splitDividerBackgroundColors
{
    NSColor *paper = self.previewPaperColor;
    BOOL inverted = TSPreviewShouldInvert([self previewAppearanceMode], NSApp.effectiveAppearance);
    NSAppearance *gutter = TSPreviewGutterIsAqua(self, inverted)
        ? [NSAppearance appearanceNamed:NSAppearanceNameAqua] : self.effectiveAppearance;
    NSMutableArray<NSColor *> *colors = [NSMutableArray array];
    [gutter performAsCurrentDrawingAppearance:^{
        NSColor *shown = paper ?: NSColor.whiteColor;
        NSColor *backdrop = [self.backgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        [colors addObject:inverted ? TSPreviewInvertedColor(NSColor.whiteColor) : shown];
        if (backdrop)
            [colors addObject:inverted ? TSPreviewInvertedColor(backdrop) : backdrop];
    }];
    return colors;
}

// The drawer follows the Appearance toolbar item: Light and Dark set it, System leaves it to
// macOS (#79). The drawer is a window of its own, so the window of the Preview does not pass
// its appearance on to it. Its frame is painted in the window colors of that appearance.
- (void)updateDrawerAppearance
{
    if (!_drawer) return;
    NSWindow *drawerWindow = _drawer.contentView.window;
    if (!drawerWindow) return;
    NSInteger mode = [self previewAppearanceMode];
    NSAppearanceName name = mode == TSPreviewAppearanceLight ? NSAppearanceNameAqua
                          : mode == TSPreviewAppearanceDark ? NSAppearanceNameDarkAqua : nil;
    if ([drawerWindow.appearance.name isEqualToString:name] || (!name && !drawerWindow.appearance)) return;
    drawerWindow.appearance = name ? [NSAppearance appearanceNamed:name] : nil;
}

- (void)previewDrawerWillOpen:(NSNotification *)notification
{
    if (notification.object == _drawer) [self updateDrawerAppearance];
}

- (void)observePreviewAppearance
{
    if (_observingPreviewAppearance) return;
    _observingPreviewAppearance = YES;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(previewAppearanceDefaultsChanged:)
        name:NSUserDefaultsDidChangeNotification object:SUD];
    // Switching "Show scroll bars" changes an overlay knob for a legacy one, or the reverse.
    [center addObserver:self selector:@selector(previewAppearanceDefaultsChanged:)
        name:NSPreferredScrollerStyleDidChangeNotification object:nil];
    // The drawer's window may be made only when the drawer first opens.
    [center addObserver:self selector:@selector(previewDrawerWillOpen:)
        name:NSDrawerWillOpenNotification object:nil];
}

- (void)previewAppearanceDefaultsChanged:(NSNotification *)notification
{
    if (TSPreferenceProfileIsApplying()) return;
    TSPreviewApplyDetectedLinks(self);
    [self updateDarkModeInversion];
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    [TSPreviewScrollerKeeper installInView:self];
    [TSAnnotationSharpness installInView:self];
    // Another window of the same size does not lay the view out again: the band under its
    // toolbar is placed here (#85).
    if (self.window)
        TSPreviewViewDidLayout(self);
    [self observePreviewAppearance];
    [self updateDarkModeInversion];
    TSPreviewFollowOwnWindowFocus(self);
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self updateDarkModeInversion];
    [self.myDocument previewDidChangeEffectiveAppearance];
}
// added by Terada (until this line)
@end
