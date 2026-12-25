// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationListViewController.m
 */

#import "TSAnnotationListViewController.h"
#import "TSAnnotationGuard.h"

static NSString *TSOrderName(TSAnnotationOrder order)
{
    switch (order) {
        case TSAnnotationOrderPage: return NSLocalizedString(@"Page Order", @"Annotation list: the order of the rows");
        case TSAnnotationOrderNewest: return NSLocalizedString(@"Newest First", @"Annotation list: the order of the rows");
        case TSAnnotationOrderAuthor: return NSLocalizedString(@"By Author", @"Annotation list: the order of the rows");
    }
    return @"";
}

static NSDateFormatter *TSDateFormatter(void)
{
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterShortStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        formatter.locale = NSLocale.autoupdatingCurrentLocale;
    });
    return formatter;
}

// The second line of a row: the page, the author and the date, as far as they are known.
static NSString *TSDetails(TSAnnotationListItem *item)
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    // The number the toolbar shows; the labels a PDF gives its pages can repeat.
    NSString *page = [NSString stringWithFormat:@"%lu", (unsigned long)item.pageIndex + 1];
    [parts addObject:[NSString stringWithFormat:NSLocalizedString(@"Page %@", @"Page %@"), page]];
    NSString *author = item.author;
    if (author != nil)
        [parts addObject:author];
    NSString *who = [parts componentsJoinedByString:@" · "];
    NSDate *date = item.date;
    if (date == nil)
        return who;
    // The date is not broken across lines.
    NSString *when = [[TSDateFormatter() stringFromDate:date] stringByReplacingOccurrencesOfString:@" " withString:@"\u00a0"];
    return [NSString stringWithFormat:@"%@ · %@", who, when];
}

#pragma mark - A row

/// A dot in the color of the annotation.
@interface TSAnnotationColorDot : NSView
@property (nonatomic, copy, nullable) NSColor *color;
@end

@implementation TSAnnotationColorDot

- (void)setColor:(nullable NSColor *)color
{
    _color = [color copy];
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSColor *color = self.color;
    if (color == nil)
        return;
    NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(self.bounds, 0.5, 0.5)];
    [color setFill];
    [dot fill];
    [NSColor.tertiaryLabelColor setStroke];
    [dot stroke];
}

@end

@interface TSAnnotationRowView : NSTableCellView
- (void)showItem:(TSAnnotationListItem *)item;
@end

@implementation TSAnnotationRowView
{
    NSImageView *_icon;
    TSAnnotationColorDot *_dot;
    NSTextField *_title;
    NSTextField *_details;
}

- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self == nil)
        return nil;
    _icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    _icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:NSFont.systemFontSize weight:NSFontWeightRegular];
    _icon.contentTintColor = NSColor.secondaryLabelColor;
    _dot = [[TSAnnotationColorDot alloc] initWithFrame:NSZeroRect];
    _title = [NSTextField wrappingLabelWithString:@""];
    _title.selectable = NO;
    _title.maximumNumberOfLines = 3;
    _title.cell.truncatesLastVisibleLine = YES;
    // In a narrow drawer the date goes to a line of its own.
    _details = [NSTextField wrappingLabelWithString:@""];
    _details.selectable = NO;
    _details.maximumNumberOfLines = 2;
    _details.cell.truncatesLastVisibleLine = YES;
    _details.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    _details.textColor = NSColor.secondaryLabelColor;
    for (NSTextField *label in @[_title, _details])
        [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    for (NSView *view in @[_icon, _dot, _title, _details]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    self.textField = _title;
    self.imageView = _icon;
    [NSLayoutConstraint activateConstraints:@[
        [_icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
        [_icon.widthAnchor constraintEqualToConstant:20],
        [_icon.heightAnchor constraintEqualToConstant:18],
        [_icon.topAnchor constraintEqualToAnchor:self.topAnchor constant:5],
        [_dot.centerXAnchor constraintEqualToAnchor:_icon.centerXAnchor],
        [_dot.widthAnchor constraintEqualToConstant:8],
        [_dot.heightAnchor constraintEqualToConstant:8],
        [_dot.centerYAnchor constraintEqualToAnchor:_details.topAnchor constant:7],
        [_title.topAnchor constraintEqualToAnchor:self.topAnchor constant:6],
        [_title.leadingAnchor constraintEqualToAnchor:_icon.trailingAnchor constant:6],
        [_title.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-2],
        [_details.topAnchor constraintEqualToAnchor:_title.bottomAnchor constant:3],
        [_details.leadingAnchor constraintEqualToAnchor:_title.leadingAnchor],
        [_details.trailingAnchor constraintEqualToAnchor:_title.trailingAnchor],
        [_details.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6],
    ]];
    return self;
}

- (void)showItem:(TSAnnotationListItem *)item
{
    NSString *kind = TSAnnotationKindName(item.kind);
    _icon.image = [NSImage imageWithSystemSymbolName:TSAnnotationKindSymbolName(item.kind) accessibilityDescription:kind];
    _icon.toolTip = kind;
    _dot.color = item.color;
    _title.stringValue = item.title;
    // The words of the page are not the annotation's own.
    _title.textColor = item.contents != nil ? NSColor.labelColor : NSColor.secondaryLabelColor;
    _title.toolTip = item.title;
    _details.stringValue = TSDetails(item);
}

@end

#pragma mark - The list

/// Lines between the rows only, not down the empty part below them.
@interface TSAnnotationTableView : NSTableView
@end

@implementation TSAnnotationTableView

- (void)drawGridInClipRect:(NSRect)clipRect
{
    if (self.numberOfRows == 0)
        return;
    NSRect rows = NSUnionRect([self rectOfRow:0], [self rectOfRow:self.numberOfRows - 1]);
    NSRect drawn = NSIntersectionRect(clipRect, rows);
    if (!NSIsEmptyRect(drawn))
        [super drawGridInClipRect:drawn];
}

@end

@interface TSAnnotationListViewController () <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, readonly, weak, nullable) PDFView *pdfView;
@property (nonatomic, copy) NSArray<TSAnnotationListItem *> *items;
@property (nonatomic, readwrite, copy) NSArray<TSAnnotationListItem *> *rows;
@end

@implementation TSAnnotationListViewController
{
    NSSearchField *_searchField;
    NSPopUpButton *_orderButton;
    BOOL _reloadIsPending;
    // The selection changes because the rows do, not because one was chosen.
    BOOL _isPlacingRows;
}

- (instancetype)initWithPDFView:(PDFView *)pdfView
{
    self = [super initWithNibName:nil bundle:nil];
    if (self == nil)
        return nil;
    _pdfView = pdfView;
    _items = @[];
    _rows = @[];
    _search = @"";
    _order = TSAnnotationOrderPage;
    _tableView = [[TSAnnotationTableView alloc] initWithFrame:NSZeroRect];
    _emptyLabel = [NSTextField labelWithString:@""];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(pdfChanged:) name:PDFViewDocumentChangedNotification object:pdfView];
    [center addObserver:self selector:@selector(annotationsChanged:) name:TSAnnotationsDidChangeNotification object:nil];
    // PDFKit does not tell when the text of a popup was typed into its own note.
    [center addObserver:self selector:@selector(textEnded:) name:NSTextDidEndEditingNotification object:nil];
    return self;
}

- (void)loadView
{
    _searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    _searchField.target = self;
    _searchField.action = @selector(searchChanged:);
    _searchField.sendsSearchStringImmediately = YES;

    _orderButton = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _orderButton.controlSize = NSControlSizeSmall;
    _orderButton.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    _orderButton.bordered = NO;
    _orderButton.target = self;
    _orderButton.action = @selector(orderChosen:);
    for (NSNumber *order in @[@(TSAnnotationOrderPage), @(TSAnnotationOrderNewest), @(TSAnnotationOrderAuthor)]) {
        [_orderButton addItemWithTitle:TSOrderName((TSAnnotationOrder)order.integerValue)];
        _orderButton.lastItem.tag = order.integerValue;
    }
    [_orderButton selectItemWithTag:_order];

    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"annotation"];
    column.resizingMask = NSTableColumnAutoresizingMask;
    [_tableView addTableColumn:column];
    _tableView.headerView = nil;
    _tableView.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _tableView.usesAutomaticRowHeights = YES;
    _tableView.rowHeight = 44;
    _tableView.gridStyleMask = NSTableViewSolidHorizontalGridLineMask;
    _tableView.style = NSTableViewStyleFullWidth;
    _tableView.allowsMultipleSelection = NO;
    _tableView.allowsTypeSelect = NO;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.target = self;
    _tableView.action = @selector(rowClicked:);
    _tableView.accessibilityLabel = NSLocalizedString(@"Annotations", @"Drawer of the Preview: the list of the annotations");

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.documentView = _tableView;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;

    _emptyLabel.textColor = NSColor.secondaryLabelColor;
    _emptyLabel.alignment = NSTextAlignmentCenter;

    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 250, 400)];
    for (NSView *part in @[_searchField, _orderButton, scroll, _emptyLabel]) {
        part.translatesAutoresizingMaskIntoConstraints = NO;
        [view addSubview:part];
    }
    // The drawer can be narrower than the controls: they are cut off rather than widen it.
    NSLayoutConstraint *orderEnd = [_orderButton.trailingAnchor constraintLessThanOrEqualToAnchor:view.trailingAnchor constant:-8];
    orderEnd.priority = NSLayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [_searchField.topAnchor constraintEqualToAnchor:view.topAnchor constant:4],
        [_searchField.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:8],
        [_searchField.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-8],
        [_orderButton.topAnchor constraintEqualToAnchor:_searchField.bottomAnchor constant:4],
        [_orderButton.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:4],
        orderEnd,
        [scroll.topAnchor constraintEqualToAnchor:_orderButton.bottomAnchor constant:4],
        [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
        [_emptyLabel.centerXAnchor constraintEqualToAnchor:scroll.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:scroll.centerYAnchor],
    ]];
    self.view = view;
    [self placeRows];
}

#pragma mark Following the PDF

- (void)setShown:(BOOL)shown
{
    if (_shown == shown)
        return;
    _shown = shown;
    if (shown)
        [self reloadNow];
}

- (void)pdfChanged:(NSNotification *)notification
{
    // The rows of a PDF that is gone lead nowhere.
    self.items = @[];
    [self placeRows];
    [self reloadSoon];
}

- (void)annotationsChanged:(NSNotification *)notification
{
    if (notification.object != self.pdfView.document)
        return;
    [self reloadSoon];
}

- (void)textEnded:(NSNotification *)notification
{
    NSTextView *text = [notification.object isKindOfClass:NSTextView.class] ? notification.object : nil;
    if (text == nil || text.isFieldEditor)
        return;
    [self reloadSoon];
}

// Many changes in a row, as while an annotation is dragged, bring the list up to date once.
- (void)reloadSoon
{
    if (_reloadIsPending)
        return;
    _reloadIsPending = YES;
    __weak TSAnnotationListViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSAnnotationListViewController *list = weakSelf;
        if (list == nil)
            return;
        list->_reloadIsPending = NO;
        if (list.shown)
            [list reloadNow];
    });
}

- (void)reloadNow
{
    self.items = TSAnnotationListItems(self.pdfView.document);
    [self placeRows];
}

// The rows for the order and the search. The row of the selected annotation stays selected.
- (void)placeRows
{
    PDFAnnotation *selected = [self selectedItem].annotation;
    self.rows = TSAnnotationListMatching(TSAnnotationListSorted(self.items, self.order), self.search);
    if (!self.viewLoaded)
        return;
    _isPlacingRows = YES;
    [_tableView reloadData];
    NSUInteger row = selected == nil ? NSNotFound : [self.rows indexOfObjectPassingTest:
        ^BOOL(TSAnnotationListItem *item, NSUInteger index, BOOL *stop) { return item.annotation == selected; }];
    if (row == NSNotFound)
        [_tableView deselectAll:nil];
    else
        [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    _isPlacingRows = NO;
    _emptyLabel.hidden = self.rows.count > 0;
    _emptyLabel.stringValue = self.items.count > 0 ? NSLocalizedString(@"Not found", @"Not found")
                                                   : NSLocalizedString(@"No Annotations", @"Annotation list: the PDF has none");
}

- (nullable TSAnnotationListItem *)itemAtRow:(NSInteger)row
{
    if (row < 0 || (NSUInteger)row >= self.rows.count)
        return nil;
    return self.rows[(NSUInteger)row];
}

- (nullable TSAnnotationListItem *)selectedItem
{
    return self.viewLoaded ? [self itemAtRow:_tableView.selectedRow] : nil;
}

#pragma mark Order and search

- (void)setOrder:(TSAnnotationOrder)order
{
    _order = order;
    [_orderButton selectItemWithTag:order];
    [self placeRows];
}

- (void)setSearch:(NSString *)search
{
    _search = [search copy];
    if (![_searchField.stringValue isEqualToString:search])
        _searchField.stringValue = search;
    [self placeRows];
}

- (void)orderChosen:(NSPopUpButton *)sender
{
    self.order = (TSAnnotationOrder)sender.selectedTag;
}

- (void)searchChanged:(NSSearchField *)sender
{
    self.search = sender.stringValue;
}

#pragma mark Choosing a row

- (void)showItem:(nullable TSAnnotationListItem *)item
{
    PDFAnnotation *annotation = item.annotation;
    // Taken off its page, or on a page of a PDF shown before.
    if (annotation == nil || annotation.page.document == nil || annotation.page.document != self.pdfView.document)
        return;
    void (^show)(PDFAnnotation *) = self.showAnnotation;
    if (show != nil)
        show(annotation);
}

// A click also on the row already selected.
- (void)rowClicked:(NSTableView *)sender
{
    [self showItem:[self itemAtRow:sender.clickedRow]];
}

// The arrow keys and VoiceOver; a click is told by rowClicked:.
- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    if (_isPlacingRows)
        return;
    NSEventType type = NSApp.currentEvent != nil ? NSApp.currentEvent.type : NSEventTypeApplicationDefined;
    if (type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseUp || type == NSEventTypeLeftMouseDragged)
        return;
    [self showItem:[self selectedItem]];
}

#pragma mark The table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return (NSInteger)self.rows.count;
}

- (nullable NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(nullable NSTableColumn *)column row:(NSInteger)row
{
    TSAnnotationListItem *item = [self itemAtRow:row];
    if (item == nil)
        return nil;
    NSView *used = [tableView makeViewWithIdentifier:@"annotation" owner:self];
    TSAnnotationRowView *view = [used isKindOfClass:TSAnnotationRowView.class] ? (TSAnnotationRowView *)used : nil;
    if (view == nil) {
        view = [[TSAnnotationRowView alloc] initWithFrame:NSZeroRect];
        view.identifier = @"annotation";
    }
    [view showItem:item];
    return view;
}

@end
