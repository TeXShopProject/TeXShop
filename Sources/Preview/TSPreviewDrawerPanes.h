// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSPreviewDrawerPanes.h
 *
 * The two panes of the drawer of the Preview: the outline with the search results, as the nib has
 * them, and the annotations (Issue #123). A control at the top switches between them.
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
/// The annotations are shown, not the outline.
@property (nonatomic) BOOL showsAnnotations;
/// The width of the drawer when it was last noted for the next launch.
@property (nonatomic) CGFloat notedWidth;
/// Called after the pane shown has changed.
@property (nonatomic, copy, nullable) void (^shownPaneChanged)(void);
/// The drawer is open: the list is kept up to date only then.
@property (nonatomic, getter=isOpen) BOOL open;

@end

NS_ASSUME_NONNULL_END
