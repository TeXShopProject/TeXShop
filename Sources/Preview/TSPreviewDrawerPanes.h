// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSPreviewDrawerPanes.h
 *
 * The two panes of the drawer of the Preview: the outline with the search results, as the nib has
 * them, and the annotations (Issue #123). A control at the top switches between them while the PDF
 * has annotations or the annotation toolbar is shown; otherwise the drawer has the outline alone.
 */

#import <Cocoa/Cocoa.h>
#import "TSAnnotationListViewController.h"

NS_ASSUME_NONNULL_BEGIN

@interface TSPreviewDrawerPanes : NSObject

- (instancetype)init NS_UNAVAILABLE;
/// Puts the control above what the content view of the drawer has, and the list under the control.
- (instancetype)initWithContentView:(NSView *)contentView list:(TSAnnotationListViewController *)list NS_DESIGNATED_INITIALIZER;

@property (nonatomic, readonly) TSAnnotationListViewController *list;
@property (nonatomic, readonly) NSSegmentedControl *control;
/// The annotations were chosen, not the outline. They are shown while the control is.
@property (nonatomic) BOOL showsAnnotations;
/// The annotation toolbar is shown.
@property (nonatomic, getter=isAnnotationBarShown) BOOL annotationBarShown;
/// Looks now whether the PDF has annotations, not a little at a time. For tests.
- (void)lookForAnnotationsNow;
/// The width of the drawer when it was last noted for the next launch.
@property (nonatomic) CGFloat notedWidth;
/// Called after the pane shown has changed.
@property (nonatomic, copy, nullable) void (^shownPaneChanged)(void);
/// The drawer is open: the list is kept up to date only then.
@property (nonatomic, getter=isOpen) BOOL open;

@end

NS_ASSUME_NONNULL_END
