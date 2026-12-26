// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSPreviewDrawerPanes.m
 */

#import "TSPreviewDrawerPanes.h"

static const CGFloat TSPanesControlBand = 34;

@implementation TSPreviewDrawerPanes
{
    NSArray<NSView *> *_outlineViews;
}

- (instancetype)initWithContentView:(NSView *)contentView list:(TSAnnotationListViewController *)list
{
    self = [super init];
    if (self == nil)
        return nil;
    _list = list;
    _outlineViews = [contentView.subviews copy];
    NSRect bounds = contentView.bounds;
    for (NSView *view in _outlineViews) {
        NSRect frame = view.frame;
        frame.size.height -= TSPanesControlBand;
        view.frame = frame;
    }
    _control = [NSSegmentedControl segmentedControlWithLabels:@[NSLocalizedString(@"Outline", @"Drawer of the Preview: the outline of the PDF"),
                                                                NSLocalizedString(@"Annotations", @"Drawer of the Preview: the list of the annotations")]
                                                 trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(paneChosen:)];
    _control.segmentDistribution = NSSegmentDistributionFillEqually;
    _control.selectedSegment = 0;
    CGFloat height = _control.fittingSize.height;
    _control.frame = NSMakeRect(8, NSMaxY(bounds) - 5 - height, fmax(NSWidth(bounds) - 16, 0), height);
    _control.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [contentView addSubview:_control];
    NSView *listView = list.view;
    listView.frame = NSMakeRect(0, 0, NSWidth(bounds), fmax(NSHeight(bounds) - TSPanesControlBand, 0));
    listView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    listView.hidden = YES;
    [contentView addSubview:listView];
    return self;
}

- (void)paneChosen:(NSSegmentedControl *)sender
{
    self.showsAnnotations = sender.selectedSegment == 1;
}

- (void)setShowsAnnotations:(BOOL)shows
{
    BOOL changed = _showsAnnotations != shows;
    _showsAnnotations = shows;
    _control.selectedSegment = shows ? 1 : 0;
    for (NSView *view in _outlineViews)
        view.hidden = shows;
    _list.view.hidden = !shows;
    [self updateList];
    if (changed && self.shownPaneChanged != nil)
        self.shownPaneChanged();
}

- (void)setOpen:(BOOL)open
{
    _open = open;
    [self updateList];
}

- (void)updateList
{
    _list.shown = self.open && self.showsAnnotations;
}

@end
