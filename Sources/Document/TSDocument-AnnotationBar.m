// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSDocument-AnnotationBar.m
 *
 * The annotation toolbar of a document (Issue #49). The document is the bar's host: it
 * turns edit mode on and off in each part of its Preview, chooses the part the tools act on, and
 * shows the bar under the toolbar of the window that shows its Preview: across the Preview
 * window, and over the Preview side only in the window that shows the source too (#82).
 */

#import "TSDocument.h"
#import "MyPDFKitView.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationTextPopover.h"
#import "TSDocumentWindowGlass.h"
#import "TSPreviewPanePlace.h"
#import "TSPreviewDrawerPanes.h"

@implementation TSDocument (AnnotationBar)

#pragma mark Host

- (TSAnnotationBar *)annotationBar
{
    return _annotationBar;
}

static BOOL TSPartIsInEditMode(PDFView *part)
{
    return [part isKindOfClass:MyPDFKitView.class] && [(MyPDFKitView *)part annotationEditMode];
}

- (BOOL)annotationEditMode
{
    return TSPartIsInEditMode([self annotationTargetView]);
}

- (BOOL)annotationSaveAllPages
{
    return _annotationSaveAllPages;
}

- (void)setAnnotationSaveAllPages:(BOOL)all
{
    _annotationSaveAllPages = all;
}

// The window that shows the Preview: the Preview window, or the window that shows both.
- (NSWindow *)annotationBarWindow
{
    return [self useFullSplitWindow] ? [self fullSplitWindow] : self.pdfKitWindow;
}

// The pane the bar is over in the window that shows the source and the Preview: the side
// that holds the Preview. nil in the Preview window, where the bar spans the window.
- (NSView *)annotationBarPane
{
    if (![self useFullSplitWindow])
        return nil;
    NSView *side = self.pdfKitWindow.pdfKitSplitView.superview;
    return side.window == [self fullSplitWindow] ? side : nil;
}

// Puts the bar over its place, or takes it off (window nil); the Preview's parts follow the
// band the bar adds or takes away.
- (void)placeAnnotationBarInWindow:(NSWindow *)window pane:(NSView *)pane
{
    TSAnnotationBar *bar = _annotationBar;
    if (window == nil)
        [bar detach];
    else
        [bar attachToWindow:window pane:pane];
    [self annotationBarShownChanged];
    [self.pdfKitWindow placeSplitViewForToolbar];
}

// The drawer offers the list of the annotations while the bar is shown.
- (void)annotationBarShownChanged
{
    BOOL shown = _annotationBar.attachedWindow != nil;
    for (PDFView *part in [self annotationBarParts])
        ((MyPDFKitView *)part).drawerPanes.annotationBarShown = shown;
    // Kept for the next launch (#122). The window renews the document's state as well.
    [self.pdfKitWindow invalidateRestorableState];
}

- (NSArray<PDFView *> *)annotationBarParts
{
    NSMutableArray<PDFView *> *parts = [NSMutableArray array];
    PDFView *first = self.myPDFKitView, *second = self.myPDFKitView2;
    if ([first isKindOfClass:MyPDFKitView.class])
        [parts addObject:first];
    if ([second isKindOfClass:MyPDFKitView.class] && second != first)
        [parts addObject:second];
    return parts;
}

- (PDFView *)annotationTargetView
{
    TSPreviewWindow *window = self.pdfKitWindow;
    PDFView *active = window.activeView;
    if (active != nil && active == self.myPDFKitView)
        return active;
    if (active != nil && active == self.myPDFKitView2 && window.windowIsSplit)
        return active;
    return self.myPDFKitView;
}

- (BOOL)annotationViewBelongsToHost:(NSResponder *)responder
{
    if (![responder isKindOfClass:NSView.class])
        return NO;
    NSView *view = (NSView *)responder;
    PDFView *first = self.myPDFKitView, *second = self.myPDFKitView2;
    return (first != nil && (view == first || [view isDescendantOf:first])) ||
           (second != nil && (view == second || [view isDescendantOf:second]));
}

- (void)performAnnotationCommand:(SEL)command
{
    PDFView *view = [self annotationTargetView];
    if (view == nil)
        return;
    NSWindow *window = view.window;
    if (window != nil) {
        if (!window.isKeyWindow)
            [window makeKeyAndOrderFront:nil];
        if (window.firstResponder != view)
            [window makeFirstResponder:view];
    }
    [NSApp sendAction:command to:view from:_annotationBar];
}

- (void)setAnnotationEditMode:(BOOL)on
{
    PDFView *part = [self annotationTargetView];
    if (part != nil)
        [self setAnnotationEditMode:on ofPart:part];
}

// The one way into and out of edit mode (Issue #49 spec §3.4.1). Each part of a split Preview has
// its own, so that links can be followed in one while annotations are written in the other (#123).
- (void)setAnnotationEditMode:(BOOL)on ofPart:(PDFView *)part
{
    if (TSPartIsInEditMode(part) == on || ![part isKindOfClass:MyPDFKitView.class]) {
        [_annotationBar updateControls];
        return;
    }
    if (on) {
        if (_annotationReader.boundView == part)
            [self closeAnnotationNote];
        // Edit mode is shown and left with the bar.
        if (_annotationBar.attachedWindow == nil)
            [self showAnnotationBar];
    } else if (_annotationBar.textPopover.boundView == part) {
        // The text being written is kept: only Cancel drops it.
        [_annotationBar.textPopover commitBeforeSaving];
    }
    [(MyPDFKitView *)part applyAnnotationEditMode:on];
    if (!on && ![self annotationsAreEdited])
        [_annotationBar closeSharedPanelsIfOwned];
    [_annotationBar updateControls];
}

- (BOOL)annotationsAreEdited
{
    for (PDFView *part in [self annotationBarParts])
        if (TSPartIsInEditMode(part))
            return YES;
    return NO;
}

- (void)endAnnotationEditing
{
    for (PDFView *part in [self annotationBarParts])
        [self setAnnotationEditMode:NO ofPart:part];
}

- (void)annotationPartsWillSwitch
{
    PDFView *first = self.myPDFKitView, *second = self.myPDFKitView2;
    BOOL firstEdits = TSPartIsInEditMode(first), secondEdits = TSPartIsInEditMode(second);
    if (firstEdits == secondEdits)
        return;
    // On first, so that the bar's panels stay open.
    [self setAnnotationEditMode:YES ofPart:firstEdits ? second : first];
    [self setAnnotationEditMode:NO ofPart:firstEdits ? first : second];
}

#pragma mark Showing the bar

- (void)showAnnotationBar
{
    if (_annotationBar == nil)
        _annotationBar = [[TSAnnotationBar alloc] initWithHost:self];
    NSWindow *window = [self annotationBarWindow];
    NSView *pane = [self annotationBarPane];
    if (window == nil || (_annotationBar.attachedWindow == window && _annotationBar.attachedPane == pane))
        return;
    [self keepPreviewPlaceInWindow:window changed:NO while:^{
        [self placeAnnotationBarInWindow:window pane:pane];
    }];
}

- (void)hideAnnotationBar
{
    TSAnnotationBar *bar = _annotationBar;
    NSWindow *window = bar.attachedWindow;
    if (window == nil)
        return;
    [self endAnnotationEditing];
    [bar.textPopover commitBeforeSaving];
    [bar closeSharedPanelsIfOwned];
    // Unsaved annotations stay unsaved: they are still asked about before they are lost.
    [self keepPreviewPlaceInWindow:window changed:NO while:^{
        [self placeAnnotationBarInWindow:nil pane:nil];
    }];
}

- (IBAction)displayChoicesPanel:(id)sender
{
    if (_annotationBar.attachedWindow != nil)
        [self hideAnnotationBar];
    else
        [self showAnnotationBar];
}

- (BOOL)validateAnnotationBarItem:(NSMenuItem *)item
{
    BOOL shown = _annotationBar.attachedWindow != nil;
    item.title = shown ? NSLocalizedString(@"Hide Annotation Toolbar", @"Preview menu")
                       : NSLocalizedString(@"Show Annotation Toolbar", @"Preview menu");
    // Only from the window that shows the Preview: the document also answers in the source window.
    NSWindow *window = [self annotationBarWindow];
    return window != nil && (window == NSApp.mainWindow || window == NSApp.keyWindow);
}

- (IBAction)editAnnotationText:(id)sender
{
    if (_annotationBar.attachedWindow == nil)
        return;
    [_annotationBar editText:sender];
}

#pragma mark Reading a note

- (void)showAnnotationNote:(PDFAnnotation *)note inView:(PDFView *)view
{
    if (note == nil || view == nil || TSPartIsInEditMode(view))
        return;
    if (_annotationReader == nil)
        _annotationReader = [[TSAnnotationTextPopover alloc] init];
    [_annotationReader showNoteForReading:note inView:view];
}

- (BOOL)annotationNoteIsOpen:(PDFAnnotation *)note
{
    return note != nil && _annotationReader.shown && _annotationReader.boundAnnotation == note;
}

- (void)closeAnnotationNote
{
    [_annotationReader finishWithReason:TSAnnotationTextFinishDiscard];
}

- (void)annotationNoteStyleChanged:(NSNotification *)notification
{
    [_annotationReader updateNoteStyle];
    [_annotationBar.textPopover updateNoteStyle];
}

#pragma mark Following the windows

- (void)annotationBarFollowWindowChange
{
    [self closeAnnotationNote];
    TSAnnotationBar *bar = _annotationBar;
    NSWindow *old = bar.attachedWindow;
    if (old == nil)
        return;
    NSWindow *window = [self annotationBarWindow];
    NSView *pane = [self annotationBarPane];
    if (window == old && bar.attachedPane == pane)
        return;
    // The Preview moves to another window with its PDF: the text being edited is kept in it.
    [bar.textPopover commitBeforeSaving];
    [self placeAnnotationBarInWindow:nil pane:nil];
    // The text went up when the Preview came to a window without the bar: it goes down again with it.
    [self keepPreviewPlaceInWindow:window changed:YES while:^{
        [self placeAnnotationBarInWindow:window pane:pane];
    }];
}

- (void)annotationWindowWillClose:(NSWindow *)window
{
    if (window == nil || _annotationReader.boundView.window == window)
        [self closeAnnotationNote];
    NSWindow *attached = _annotationBar.attachedWindow;
    if (attached == nil || (window != nil && window != attached))
        return;
    // The PDF stays open with its unsaved annotations: the text being edited is kept in it.
    [_annotationBar.textPopover commitBeforeSaving];
    [_annotationBar.textPopover finishWithReason:TSAnnotationTextFinishDiscard];
    [self endAnnotationEditing];
    [_annotationBar closeSharedPanelsIfOwned];
    // As when the bar is hidden: the top insets follow the band, also under the toolbar, where the
    // window shows the Preview again at the same size.
    [self keepPreviewPlaceInWindow:attached changed:NO while:^{
        [self placeAnnotationBarInWindow:nil pane:nil];
    }];
}

- (void)annotationPartWillCollapse:(PDFView *)view
{
    // The PDF stays in the other part: the text being written for it is kept.
    if (_annotationBar.textPopover.boundView == view)
        [_annotationBar.textPopover commitBeforeSaving];
    [_annotationReader discardIfBoundToView:view];
    // It is out of edit mode when the Preview is split again.
    [self setAnnotationEditMode:NO ofPart:view];
}

- (BOOL)annotationTextPending
{
    return [_annotationBar.textPopover hasUncommittedTextForDocument:self.myPDFKitView.document];
}

// A window whose text is as it was stays open. A drag going on ends, so that what it did is saved whole, its date too.
- (void)annotationsWillBeSaved
{
    [self.myPDFKitView annotationWillChange];
    [self keepPendingAnnotationText];
}

- (void)keepPendingAnnotationText
{
    if ([self annotationTextPending])
        [_annotationBar.textPopover commitBeforeSaving];
}

- (void)keepAndCloseAnnotationText
{
    [_annotationBar.textPopover commitBeforeSaving];
}

- (void)annotationTextMayHaveChanged
{
    [_annotationBar.textPopover annotationMayHaveChanged];
}

- (void)keepAnnotationTextOf:(PDFAnnotation *)annotation
{
    if (_annotationBar.textPopover.boundAnnotation == annotation)
        [_annotationBar.textPopover commitBeforeSaving];
}

- (void)annotationWillBeRemoved:(PDFAnnotation *)annotation
{
    [_annotationBar.textPopover discardIfBoundToAnnotation:annotation];
    [_annotationReader discardIfBoundToAnnotation:annotation];
}

// A part of the Preview got another PDF, as after typesetting: the text being edited is dropped.
- (void)annotationViewDocumentChanged:(NSNotification *)notification
{
    id view = notification.object;
    if ([view isKindOfClass:PDFView.class] && [self annotationViewBelongsToHost:view]) {
        [_annotationBar.textPopover discardIfBoundToView:(PDFView *)view];
        [_annotationReader discardIfBoundToView:(PDFView *)view];
    }
}

#pragma mark Keeping the Preview in place (spec §3.8)

// What stays in place while the bar is put on or taken off.
typedef NS_ENUM(NSInteger, TSAnnotationBarKeeping) {
    TSAnnotationBarKeepsText,       // the text, where it is in the window
    TSAnnotationBarKeepsPartTop,    // the text at the top edge of the part, for a top and a bottom part
    TSAnnotationBarKeepsSeenTop,    // the text at the top of what can be seen, for a change of the window
};

// Where a part shows the PDF before the bar is put on or taken off.
typedef struct {
    TSAnnotationBarKeeping keeping;
    TSPreviewPanePlace place;
    NSPoint windowPoint;
    BOOL atTop;     // the beginning of the PDF, which goes below the bar
} TSAnnotationBarPlace;

static TSAnnotationBarPlace TSAnnotationBarPlaceOfPart(MyPDFKitView *part, TSAnnotationBarKeeping keeping)
{
    TSAnnotationBarPlace kept = {0};
    kept.keeping = keeping;
    if (keeping == TSAnnotationBarKeepsSeenTop) {
        kept.place = TSPreviewPaneCaptureAt(part, [part readableTopInWindow]);
        return kept;
    }
    kept.place = TSPreviewPaneCapture(part);
    kept.windowPoint = TSPreviewPaneWindowEdge(part);
    // A page further on also has a top of its own where the pages are shown one by one.
    PDFPage *firstPage = [part.document pageAtIndex:0];
    kept.atTop = firstPage != nil && [part.visiblePages containsObject:firstPage] && TSPreviewPaneIsAtTop(part);
    return kept;
}

static void TSAnnotationBarRestorePart(MyPDFKitView *part, TSAnnotationBarPlace kept)
{
    switch (kept.keeping) {
        case TSAnnotationBarKeepsText:
            TSPreviewPaneRestoreAt(part, kept.place, kept.windowPoint);
            if (kept.atTop)
                TSPreviewPaneScrollToTop(part);
            break;
        case TSAnnotationBarKeepsPartTop:
            TSPreviewPaneRestore(part, kept.place);
            break;
        case TSAnnotationBarKeepsSeenTop:
            TSPreviewPaneRestoreAt(part, kept.place, [part readableTopInWindow]);
            break;
    }
}

// The bar changes the height of what can be seen of the Preview. The text stays where it is in
// the window, and the bar covers its upper lines (#123). At the beginning of the PDF it goes
// below the bar instead, as its first lines would be covered. A split into a top and a
// bottom part keeps the shares of what can be seen, and each part the text at the top of it.
// Where the Preview has just changed its window, the text moves with the bar in every case.
// An open drawer is placed again: where the rounding of the window's top corner ends, beside
// the toolbar and the bar (#67).
- (void)keepPreviewPlaceInWindow:(NSWindow *)window changed:(BOOL)windowChanged while:(void (NS_NOESCAPE ^)(void))change
{
    TSPreviewWindow *preview = self.pdfKitWindow;
    NSSplitView *split = preview.pdfKitSplitView;
    MyPDFKitView *first = (MyPDFKitView *)self.myPDFKitView;
    MyPDFKitView *second = (MyPDFKitView *)self.myPDFKitView2;
    BOOL splitShown = preview.windowIsSplit && split.window == window && split.arrangedSubviews.count >= 2;
    BOOL keepShares = splitShown && !split.isVertical;
    CGFloat firstShare = 0, secondShare = 0;
    if (keepShares) {
        CGFloat hidden = TSDocumentWindowHiddenTop(split);
        firstShare = MAX(0, NSHeight(split.arrangedSubviews[0].frame) - hidden);
        secondShare = NSHeight(split.arrangedSubviews[1].frame);
    }
    BOOL keepFirst = first.window == window && first.document != nil;
    BOOL keepSecond = splitShown && second.document != nil;
    TSAnnotationBarKeeping keeping = windowChanged ? TSAnnotationBarKeepsSeenTop : keepShares ? TSAnnotationBarKeepsPartTop : TSAnnotationBarKeepsText;
    TSAnnotationBarPlace firstPlace = keepFirst ? TSAnnotationBarPlaceOfPart(first, keeping) : (TSAnnotationBarPlace){0};
    TSAnnotationBarPlace secondPlace = keepSecond ? TSAnnotationBarPlaceOfPart(second, keeping) : (TSAnnotationBarPlace){0};

    change();

    [window layoutIfNeeded];
    [window.contentView layoutSubtreeIfNeeded];
    if (keepShares && firstShare + secondShare > 0)
        TSDocumentWindowSplitInShares(split, firstShare, secondShare);
    TSDocumentWindowPlaceDrawers(window);
    // The band changes without a change of the size of the parts, and they are not laid out
    // again: their top insets and scrollers follow the band here (#85).
    NSMutableArray<MyPDFKitView *> *parts = [NSMutableArray array];
    if (first)
        [parts addObject:first];
    if (second)
        [parts addObject:second];
    for (MyPDFKitView *part in parts)
        if (part.window == window)
            TSPreviewViewDidLayout(part);
    if (keepFirst)
        TSAnnotationBarRestorePart(first, firstPlace);
    if (keepSecond)
        TSAnnotationBarRestorePart(second, secondPlace);
    // PDFKit may lay the pages out again once the window has settled.
    __weak MyPDFKitView *weakFirst = first, *weakSecond = second;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (keepFirst && weakFirst)
            TSAnnotationBarRestorePart(weakFirst, firstPlace);
        if (keepSecond && weakSecond)
            TSAnnotationBarRestorePart(weakSecond, secondPlace);
    });
}

@end
