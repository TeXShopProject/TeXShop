// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationListViewController.h
 *
 * The list of the annotations of the PDF in a Preview (Issue #123): a search field, the order, and
 * a row for each annotation. Choosing a row shows the annotation in the Preview. The list reads the
 * PDF only while it is shown, and never changes it. It does not know where it is shown: today in
 * the drawer of the Preview (TSPreviewDrawerPanes).
 */

#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TSAnnotationList.h"

NS_ASSUME_NONNULL_BEGIN

@interface TSAnnotationListViewController : NSViewController

/// The Preview whose PDF is listed. The list follows it to another PDF.
- (instancetype)initWithPDFView:(PDFView *)pdfView NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibName bundle:(nullable NSBundle *)bundle NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/// The Preview whose PDF is listed.
@property (nonatomic, readonly, weak, nullable) PDFView *pdfView;

/// Called with the annotation of the row that was chosen.
@property (nonatomic, copy, nullable) void (^showAnnotation)(PDFAnnotation *annotation);

/// Whether the list is in view. Shown again, it is brought up to date.
@property (nonatomic, getter=isShown) BOOL shown;

/// Set by date and then by author, the annotations of each author stay by date, and the other way round. Page order ends this.
@property (nonatomic) TSAnnotationOrder order;
/// The order the annotations equal in `order` are in.
@property (nonatomic, readonly) TSAnnotationOrder earlierOrder;
@property (nonatomic, copy) NSString *search;

/// The order and the place the list is scrolled to, for the next launch: a dictionary of numbers.
/// The search is kept apart, and set before the place.
- (NSDictionary<NSString *, NSNumber *> *)restorableState;
/// Takes over such a state. The place is found once the rows are there.
- (void)restoreState:(NSDictionary<NSString *, NSNumber *> *)state;
/// Called after the order or the place has changed.
@property (nonatomic, copy, nullable) void (^stateChanged)(void);

/// The rows, in the order they are shown.
@property (nonatomic, readonly, copy) NSArray<TSAnnotationListItem *> *rows;

// For tests.
@property (nonatomic, readonly) NSTableView *tableView;
@property (nonatomic, readonly) NSTextField *emptyLabel;
/// Brings the list up to date now, not at the end of the event.
- (void)reloadNow;

@end

NS_ASSUME_NONNULL_END
