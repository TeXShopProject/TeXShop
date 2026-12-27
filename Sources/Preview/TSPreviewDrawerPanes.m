// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSPreviewDrawerPanes.m
 */

#import "TSPreviewDrawerPanes.h"
#import "TSAnnotationGuard.h"

static const CGFloat TSPanesControlBand = 34;

@implementation TSPreviewDrawerPanes
{
    NSArray<NSView *> *_outlineViews;
    BOOL _hasAnnotations;
    // The search for the first annotation goes on with this page.
    NSUInteger _nextPage;
    BOOL _isSearching;
    BOOL _searchIsDue;      // something changed while the drawer was closed
}

- (instancetype)initWithContentView:(NSView *)contentView list:(TSAnnotationListViewController *)list
{
    self = [super init];
    if (self == nil)
        return nil;
    _list = list;
    _outlineViews = [contentView.subviews copy];
    NSRect bounds = contentView.bounds;
    _searchIsDue = YES;
    _control = [NSSegmentedControl segmentedControlWithLabels:@[NSLocalizedString(@"Outline", @"Drawer of the Preview: the outline of the PDF"),
                                                                NSLocalizedString(@"Annotations", @"Drawer of the Preview: the list of the annotations")]
                                                 trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(paneChosen:)];
    _control.segmentDistribution = NSSegmentDistributionFillEqually;
    _control.selectedSegment = 0;
    CGFloat height = _control.fittingSize.height;
    _control.frame = NSMakeRect(8, NSMaxY(bounds) - 5 - height, fmax(NSWidth(bounds) - 16, 0), height);
    _control.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _control.hidden = YES;
    [contentView addSubview:_control];
    NSView *listView = list.view;
    listView.frame = NSMakeRect(0, 0, NSWidth(bounds), fmax(NSHeight(bounds) - TSPanesControlBand, 0));
    listView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    listView.hidden = YES;
    [contentView addSubview:listView];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(pdfChanged:) name:PDFViewDocumentChangedNotification object:list.pdfView];
    [center addObserver:self selector:@selector(annotationsChanged:) name:TSAnnotationsDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(annotationsChanged:) name:PDFDocumentDidUnlockNotification object:nil];
    return self;
}

#pragma mark Whether there is anything to list

- (void)pdfChanged:(NSNotification *)notification
{
    [self lookForAnnotations];
}

- (void)annotationsChanged:(NSNotification *)notification
{
    if (notification.object == self.list.pdfView.document)
        [self lookForAnnotations];
}

- (void)setAnnotationBarShown:(BOOL)shown
{
    if (_annotationBarShown == shown)
        return;
    _annotationBarShown = shown;
    [self updateControl];
}

// The control stays as it is until the search has ended.
- (void)lookForAnnotations
{
    if (!self.open) {
        _searchIsDue = YES;
        return;
    }
    _searchIsDue = NO;
    _nextPage = 0;
    if (_isSearching)
        return;
    _isSearching = YES;
    [self goOnLookingLater];
}

// A long PDF without annotations takes a while to go through: a little at a time, so that typing goes on.
- (void)goOnLookingLater
{
    __weak TSPreviewDrawerPanes *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.005 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSPreviewDrawerPanes *panes = weakSelf;
        if (panes == nil || !panes->_isSearching)
            return;
        // Begun again when the drawer opens.
        if (!panes.open) {
            panes->_isSearching = NO;
            panes->_searchIsDue = YES;
            return;
        }
        if ([panes lookForSeconds:0.005])
            panes->_isSearching = NO;
        else
            [panes goOnLookingLater];
    });
}

- (void)lookForAnnotationsNow
{
    _searchIsDue = NO;
    _nextPage = 0;
    _isSearching = NO;
    [self lookForSeconds:INFINITY];
}

// YES when the search has ended.
- (BOOL)lookForSeconds:(NSTimeInterval)seconds
{
    PDFDocument *document = self.list.pdfView.document;
    NSUInteger count = document == nil || document.isLocked ? 0 : document.pageCount;
    NSTimeInterval end = NSProcessInfo.processInfo.systemUptime + seconds;
    while (_nextPage < count) {
        @autoreleasepool {
            for (PDFAnnotation *annotation in [document pageAtIndex:_nextPage].annotations)
                if (TSAnnotationIsListed(annotation) && TSAnnotationIsShown(annotation)) {
                    [self noteHasAnnotations:YES];
                    return YES;
                }
        }
        _nextPage++;
        if (NSProcessInfo.processInfo.systemUptime >= end && _nextPage < count)
            return NO;
    }
    [self noteHasAnnotations:NO];
    return YES;
}

- (void)noteHasAnnotations:(BOOL)has
{
    _hasAnnotations = has;
    [self updateControl];
}

- (void)updateControl
{
    BOOL shown = _hasAnnotations || self.annotationBarShown;
    if (_control.hidden == !shown)
        return;
    _control.hidden = !shown;
    for (NSView *view in _outlineViews) {
        NSRect frame = view.frame;
        frame.size.height += shown ? -TSPanesControlBand : TSPanesControlBand;
        view.frame = frame;
    }
    [self showPane];
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

#pragma mark The panes

- (void)paneChosen:(NSSegmentedControl *)sender
{
    self.showsAnnotations = sender.selectedSegment == 1;
}

- (void)setShowsAnnotations:(BOOL)shows
{
    BOOL changed = _showsAnnotations != shows;
    _showsAnnotations = shows;
    [self showPane];
    if (changed && self.shownPaneChanged != nil)
        self.shownPaneChanged();
}

- (BOOL)listIsInView
{
    return _showsAnnotations && !_control.hidden;
}

- (void)showPane
{
    BOOL shows = [self listIsInView];
    _control.selectedSegment = shows ? 1 : 0;
    for (NSView *view in _outlineViews)
        view.hidden = shows;
    _list.view.hidden = !shows;
    [self updateList];
}

- (void)setOpen:(BOOL)open
{
    _open = open;
    if (open && _searchIsDue)
        [self lookForAnnotations];
    [self updateList];
}

- (void)updateList
{
    _list.shown = self.open && [self listIsInView];
}

@end
