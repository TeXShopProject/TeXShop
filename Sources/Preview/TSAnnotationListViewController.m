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
        case TSAnnotationOrderModifiedNewest: return NSLocalizedString(@"Date Modified (Newest First)", @"Annotation list: the order of the rows");
        case TSAnnotationOrderModifiedOldest: return NSLocalizedString(@"Date Modified (Oldest First)", @"Annotation list: the order of the rows");
        case TSAnnotationOrderCreatedNewest: return NSLocalizedString(@"Date Created (Newest First)", @"Annotation list: the order of the rows");
        case TSAnnotationOrderCreatedOldest: return NSLocalizedString(@"Date Created (Oldest First)", @"Annotation list: the order of the rows");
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

// The last line of a row: the page and, when it is known, the date the rows are sorted by, else that of the last change.
static NSString *TSDetails(TSAnnotationListItem *item, TSAnnotationOrder order)
{
    // The number the toolbar shows; the labels a PDF gives its pages can repeat.
    NSString *number = [NSString stringWithFormat:@"%lu", (unsigned long)item.pageIndex + 1];
    NSString *page = [NSString stringWithFormat:NSLocalizedString(@"Page %@", @"Page %@"), number];
    BOOL byCreation = order == TSAnnotationOrderCreatedNewest || order == TSAnnotationOrderCreatedOldest;
    NSDate *date = byCreation ? item.dateCreated : item.dateModified;
    if (date == nil)
        return page;
    // The date is not broken across lines.
    NSString *when = [[TSDateFormatter() stringFromDate:date] stringByReplacingOccurrencesOfString:@" " withString:@"\u00a0"];
    return [NSString stringWithFormat:@"%@ · %@", page, when];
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
- (void)showItem:(TSAnnotationListItem *)item sortedBy:(TSAnnotationOrder)order;
@end

@implementation TSAnnotationRowView
{
    NSImageView *_icon;
    TSAnnotationColorDot *_dot;
    NSTextField *_title;
    NSTextField *_author;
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
    _author = [NSTextField labelWithString:@""];
    _author.lineBreakMode = NSLineBreakByTruncatingTail;
    // In a narrow drawer the date goes to a line of its own.
    _details = [NSTextField wrappingLabelWithString:@""];
    _details.selectable = NO;
    _details.maximumNumberOfLines = 2;
    for (NSTextField *label in @[_author, _details]) {
        label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        label.textColor = NSColor.secondaryLabelColor;
    }
    // Without an author, the line is left out.
    NSStackView *lines = [NSStackView stackViewWithViews:@[_title, _author, _details]];
    lines.orientation = NSUserInterfaceLayoutOrientationVertical;
    lines.alignment = NSLayoutAttributeLeading;
    lines.spacing = 2;
    for (NSView *view in @[_icon, _dot, lines]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    for (NSTextField *label in @[_title, _author, _details]) {
        [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [label.widthAnchor constraintEqualToAnchor:lines.widthAnchor].active = YES;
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
        [lines.topAnchor constraintEqualToAnchor:self.topAnchor constant:6],
        [lines.leadingAnchor constraintEqualToAnchor:_icon.trailingAnchor constant:6],
        [lines.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-2],
        [lines.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6],
    ]];
    return self;
}

- (void)showItem:(TSAnnotationListItem *)item sortedBy:(TSAnnotationOrder)order
{
    NSString *kind = TSAnnotationKindName(item.kind);
    _icon.image = [NSImage imageWithSystemSymbolName:TSAnnotationKindSymbolName(item.kind) accessibilityDescription:kind];
    _icon.toolTip = kind;
    _dot.color = item.color;
    _title.stringValue = item.title;
    // The words of the page are not the annotation's own.
    _title.textColor = item.contents != nil ? NSColor.labelColor : NSColor.secondaryLabelColor;
    _title.toolTip = item.title;
    NSString *author = item.author;
    _author.stringValue = author ?: @"";
    _author.toolTip = author;
    _author.hidden = author == nil;
    _details.stringValue = TSDetails(item, order);
}

@end

#pragma mark - The list

@interface TSAnnotationTableView : NSTableView
/// Before a click selects a row.
@property (nonatomic, copy, nullable) void (^clickBegins)(void);
/// Return, Enter or Space.
@property (nonatomic, copy, nullable) void (^showSelected)(void);
@end

@implementation TSAnnotationTableView

- (void)mouseDown:(NSEvent *)event
{
    if (self.clickBegins != nil)
        self.clickBegins();
    [super mouseDown:event];
}

- (void)keyDown:(NSEvent *)event
{
    NSString *key = event.charactersIgnoringModifiers ?: @"";
    if (self.showSelected != nil && self.selectedRow >= 0 && [@[@"\r", @"\x03", @" "] containsObject:key]) {
        self.showSelected();
        return;
    }
    [super keyDown:event];
}

// Lines between the rows only, not down the empty part below them.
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
    // The click going on selected another row, which showed its annotation.
    BOOL _clickHasShown;
    BOOL _isReadingTitles;
    // The place kept from the last launch or from the PDF before it was read again, until its row is there.
    NSDictionary<NSString *, NSNumber *> *_placeToRestore;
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
    _earlierOrder = TSAnnotationOrderPage;
    __weak TSAnnotationListViewController *weakSelf = self;
    TSAnnotationTableView *table = [[TSAnnotationTableView alloc] initWithFrame:NSZeroRect];
    table.clickBegins = ^{
        TSAnnotationListViewController *list = weakSelf;
        if (list != nil)
            list->_clickHasShown = NO;
    };
    table.showSelected = ^{
        TSAnnotationListViewController *list = weakSelf;
        [list showItem:[list selectedItem]];
    };
    _tableView = table;
    _emptyLabel = [NSTextField labelWithString:@""];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(pdfChanged:) name:PDFViewDocumentChangedNotification object:pdfView];
    [center addObserver:self selector:@selector(annotationsChanged:) name:TSAnnotationsDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(pdfUnlocked:) name:PDFDocumentDidUnlockNotification object:nil];
    // PDFKit does not tell when the text of a popup was typed into its own note, which can be in a
    // window of its own. Other text that ends changes nothing in the list; see reloadNow.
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
    for (NSNumber *order in @[@(TSAnnotationOrderPage), @(TSAnnotationOrderModifiedNewest), @(TSAnnotationOrderModifiedOldest),
                               @(TSAnnotationOrderCreatedNewest), @(TSAnnotationOrderCreatedOldest), @(TSAnnotationOrderAuthor)]) {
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
    scroll.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(listScrolled:) name:NSViewBoundsDidChangeNotification object:scroll.contentView];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(userScrolls:) name:NSScrollViewDidLiveScrollNotification object:scroll];

    _emptyLabel.textColor = NSColor.secondaryLabelColor;
    _emptyLabel.alignment = NSTextAlignmentCenter;

    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 250, 400)];
    for (NSView *part in @[_searchField, _orderButton, scroll, _emptyLabel]) {
        part.translatesAutoresizingMaskIntoConstraints = NO;
        [view addSubview:part];
    }
    // The drawer can be narrower than the controls: they are cut off rather than widen it.
    [_orderButton setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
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
    // The rows of a PDF that is gone lead nowhere. The PDF read again is shown at the same place.
    // It can be read again before all rows of a search are back.
    _placeToRestore = _placeToRestore ?: [self placeInView];
    self.items = @[];
    [self placeRows];
    [self reloadSoon];
}

- (void)pdfUnlocked:(NSNotification *)notification
{
    if (notification.object == self.pdfView.document)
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
    NSArray<TSAnnotationListItem *> *items = [self itemsKeepingUnchanged:TSAnnotationListItems(self.pdfView.document)];
    if (![items isEqualToArray:self.items] || items.count == 0) {
        self.items = items;
        [self placeRowsKeepingPlace];
    }
    [self restorePlace];
    [self readTitlesSoon];
}

// An item that shows the same as before is the same object, with the words read before.
- (NSArray<TSAnnotationListItem *> *)itemsKeepingUnchanged:(NSArray<TSAnnotationListItem *> *)items
{
    NSMapTable<PDFAnnotation *, TSAnnotationListItem *> *before = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                                                                                        valueOptions:NSPointerFunctionsStrongMemory];
    for (TSAnnotationListItem *item in self.items) {
        PDFAnnotation *annotation = item.annotation;
        if (annotation != nil)
            [before setObject:item forKey:annotation];
    }
    NSMutableArray<TSAnnotationListItem *> *kept = [NSMutableArray arrayWithCapacity:items.count];
    for (TSAnnotationListItem *item in items) {
        PDFAnnotation *annotation = item.annotation;
        TSAnnotationListItem *same = annotation != nil ? [before objectForKey:annotation] : nil;
        [kept addObject:same != nil && [same showsSameAs:item] ? same : item];
    }
    return [kept copy];
}

// The marked words of a long PDF take a second to read: a little at a time, so that typing goes on.
- (void)readTitlesSoon
{
    if (_isReadingTitles || !self.shown || ![self hasUnreadTitles])
        return;
    _isReadingTitles = YES;
    __weak TSAnnotationListViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.005 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSAnnotationListViewController *list = weakSelf;
        if (list == nil)
            return;
        list->_isReadingTitles = NO;
        [list readSomeTitles];
    });
}

- (BOOL)hasUnreadTitles
{
    for (TSAnnotationListItem *item in self.items)
        if (!item.titleIsRead)
            return YES;
    return NO;
}

- (void)readSomeTitles
{
    NSTimeInterval end = NSProcessInfo.processInfo.systemUptime + 0.01;
    BOOL finds = NO;
    for (TSAnnotationListItem *item in self.items) {
        if (item.titleIsRead)
            continue;
        BOOL found = [item matchesSearch:self.search];
        (void)item.markedText;
        finds = finds || (!found && [item matchesSearch:self.search]);
        if (NSProcessInfo.processInfo.systemUptime > end)
            break;
    }
    if (finds)
        [self placeRowsKeepingPlace];
    else
        [self updateEmptyLabel];
    [self restorePlace];
    [self readTitlesSoon];
}

#pragma mark The place of the rows on the screen

- (NSInteger)rowOfAnnotation:(nullable PDFAnnotation *)annotation
{
    if (annotation == nil)
        return -1;
    NSUInteger row = [self.rows indexOfObjectPassingTest:
        ^BOOL(TSAnnotationListItem *item, NSUInteger index, BOOL *stop) { return item.annotation == annotation; }];
    return row == NSNotFound ? -1 : (NSInteger)row;
}

// The selected row when it is in view, or else the first row in view whose annotation is still there.
- (nullable TSAnnotationListItem *)itemKeepingItsPlace
{
    if (!self.viewLoaded)
        return nil;
    NSRange shown = [_tableView rowsInRect:_tableView.visibleRect];
    NSInteger selected = _tableView.selectedRow;
    if (selected >= 0 && NSLocationInRange((NSUInteger)selected, shown) && [self itemAtRow:selected].annotation.page != nil)
        return [self itemAtRow:selected];
    for (NSUInteger row = shown.location; row < NSMaxRange(shown); row++) {
        TSAnnotationListItem *item = [self itemAtRow:(NSInteger)row];
        if (item.annotation.page != nil)
            return item;
    }
    return nil;
}

- (void)placeRowsKeepingPlace
{
    TSAnnotationListItem *kept = [self itemKeepingItsPlace];
    CGFloat place = kept != nil ? [self placeOfRow:[self rowOfAnnotation:kept.annotation]] : 0;
    [self placeRows];
    if (kept != nil)
        [self putRow:[self rowOfAnnotation:kept.annotation] atPlace:place];
}

// How far the top of a row is below the top of what is in view.
- (CGFloat)placeOfRow:(NSInteger)row
{
    return row < 0 ? 0 : NSMinY([_tableView rectOfRow:row]) - NSMinY(_tableView.enclosingScrollView.documentVisibleRect);
}

// The heights of rows are estimated until they come into view, so that the place is found in a few steps.
- (void)putRow:(NSInteger)row atPlace:(CGFloat)place
{
    NSClipView *clip = _tableView.enclosingScrollView.contentView;
    if (row < 0 || clip == nil)
        return;
    for (NSUInteger step = 0; step < 8; step++) {
        [_tableView layoutSubtreeIfNeeded];
        CGFloat off = [self placeOfRow:row] - place;
        if (fabs(off) < 0.5)
            break;
        NSRect wanted = clip.bounds;
        wanted.origin.y += off;
        [clip scrollToPoint:[clip constrainBoundsRect:wanted].origin];
        [_tableView.enclosingScrollView reflectScrolledClipView:clip];
    }
}

#pragma mark The next launch

static NSString *const TSListOrderKey = @"order";
static NSString *const TSListEarlierOrderKey = @"earlierOrder";
// The place is that of the first annotation in view: its page, its number among the annotations
// listed on the page, in the order of the PDF, which stays when the page is turned, and how far its
// row is below the top.
static NSString *const TSListPageKey = @"page";
static NSString *const TSListNumberKey = @"number";
static NSString *const TSListPlaceKey = @"place";

- (void)listScrolled:(NSNotification *)notification
{
    [self noteStateChanged];
}

// The user goes elsewhere while a search still waits for the marked words.
- (void)userScrolls:(NSNotification *)notification
{
    _placeToRestore = nil;
}

- (void)noteStateChanged
{
    if (self.stateChanged != nil)
        self.stateChanged();
}

static NSArray<PDFAnnotation *> *TSListedAnnotations(PDFPage *_Nullable page)
{
    NSMutableArray<PDFAnnotation *> *listed = [NSMutableArray array];
    for (PDFAnnotation *annotation in page.annotations)
        if (TSAnnotationIsListed(annotation) && TSAnnotationIsShown(annotation))
            [listed addObject:annotation];
    return listed;
}

// Also while the drawer is closed or shows the outline. nil without rows.
- (nullable NSDictionary<NSString *, NSNumber *> *)placeInView
{
    if (!self.viewLoaded)
        return nil;
    NSRect seen = _tableView.enclosingScrollView.documentVisibleRect;
    NSInteger row = (NSInteger)[_tableView rowsInRect:seen].location;
    TSAnnotationListItem *item = [self itemAtRow:row];
    PDFAnnotation *annotation = item.annotation;
    NSUInteger number = annotation == nil ? NSNotFound : [TSListedAnnotations(annotation.page) indexOfObjectIdenticalTo:annotation];
    if (number == NSNotFound)
        return nil;
    return @{TSListPageKey: @(item.pageIndex), TSListNumberKey: @(number),
             TSListPlaceKey: @(NSMinY([_tableView rectOfRow:row]) - NSMinY(seen))};
}

- (NSDictionary<NSString *, NSNumber *> *)restorableState
{
    NSMutableDictionary<NSString *, NSNumber *> *state = [NSMutableDictionary dictionary];
    // One not restored yet, as when the drawer has stayed closed, goes first.
    [state addEntriesFromDictionary:_placeToRestore ?: [self placeInView] ?: @{}];
    state[TSListOrderKey] = @(self.order);
    state[TSListEarlierOrderKey] = @(self.earlierOrder);
    return [state copy];
}

static BOOL TSIsOrder(NSNumber *_Nullable order)
{
    return order != nil && order.integerValue >= TSAnnotationOrderPage && order.integerValue <= TSAnnotationOrderCreatedOldest;
}

- (void)restoreState:(NSDictionary<NSString *, NSNumber *> *)state
{
    for (NSObject *value in state.allValues)
        if (![value isKindOfClass:NSNumber.class])
            return;
    if (TSIsOrder(state[TSListOrderKey])) {
        NSNumber *earlier = state[TSListEarlierOrderKey];
        [self setOrder:(TSAnnotationOrder)state[TSListOrderKey].integerValue
               earlier:TSIsOrder(earlier) ? (TSAnnotationOrder)earlier.integerValue : TSAnnotationOrderPage];
    }
    NSNumber *place = state[TSListPlaceKey];
    if (state[TSListPageKey] == nil || state[TSListNumberKey] == nil || place == nil || !isfinite(place.doubleValue))
        return;
    _placeToRestore = [state copy];
    if (self.shown)
        [self reloadNow];
}

- (void)viewDidLayout
{
    [super viewDidLayout];
    if (_placeToRestore == nil || !self.shown)
        return;
    __weak TSAnnotationListViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        TSAnnotationListViewController *list = weakSelf;
        if (list.shown)
            [list restorePlace];
    });
}

- (void)restorePlace
{
    // Until the PDF is read: it can still be locked.
    if (_placeToRestore == nil || self.items.count == 0 || !self.viewLoaded)
        return;
    // Nor before the list has its size: see viewDidLayout.
    [self.view layoutSubtreeIfNeeded];
    if (NSHeight(_tableView.enclosingScrollView.contentView.bounds) < 1)
        return;
    NSDictionary<NSString *, NSNumber *> *state = _placeToRestore;
    NSUInteger page = state[TSListPageKey].unsignedIntegerValue, number = state[TSListNumberKey].unsignedIntegerValue;
    PDFDocument *document = self.pdfView.document;
    NSArray<PDFAnnotation *> *listed = page < document.pageCount ? TSListedAnnotations([document pageAtIndex:page]) : @[];
    PDFAnnotation *annotation = number < listed.count ? listed[number] : nil;
    NSInteger row = [self rowOfAnnotation:annotation];
    // A search finds more rows while the marked words are read.
    if (self.search.length == 0 || ![self hasUnreadTitles])
        _placeToRestore = nil;
    [self putRow:row atPlace:state[TSListPlaceKey].doubleValue];
}

// The rows for the order and the search. The row of the selected annotation stays selected.
- (void)placeRows
{
    PDFAnnotation *selected = [self selectedItem].annotation;
    self.rows = TSAnnotationListMatching(TSAnnotationListSorted(self.items, self.order, self.earlierOrder), self.search);
    if (!self.viewLoaded)
        return;
    _isPlacingRows = YES;
    [_tableView reloadData];
    NSInteger row = [self rowOfAnnotation:selected];
    if (row < 0)
        [_tableView deselectAll:nil];
    else
        [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    _isPlacingRows = NO;
    [self updateEmptyLabel];
    // Other rows can be in view without scrolling.
    [self noteStateChanged];
}

- (void)updateEmptyLabel
{
    if (self.items.count > 0)
        _emptyLabel.stringValue = NSLocalizedString(@"Not found", @"Not found");
    else
        _emptyLabel.stringValue = NSLocalizedString(@"No Annotations", @"Annotation list: the PDF has none");
    // Not said before it is known: the PDF is locked, or words are still being read.
    _emptyLabel.hidden = self.rows.count > 0 || self.pdfView.document.isLocked || [self hasUnreadTitles];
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
    [self setOrder:order earlier:order == self.order ? self.earlierOrder : self.order];
}

- (void)setOrder:(TSAnnotationOrder)order earlier:(TSAnnotationOrder)earlier
{
    _placeToRestore = nil;
    _order = order;
    _earlierOrder = order == TSAnnotationOrderPage || earlier == order ? TSAnnotationOrderPage : earlier;
    [_orderButton selectItemWithTag:order];
    [self placeRows];
    [self revealSelectedRow];
}

// In another order or search: the selected annotation, or else the first one.
- (void)revealSelectedRow
{
    if (self.viewLoaded && self.rows.count > 0)
        [self putRow:MAX(_tableView.selectedRow, 0) atPlace:0];
}

- (void)setSearch:(NSString *)search
{
    _placeToRestore = nil;
    _search = [search copy];
    if (![_searchField.stringValue isEqualToString:search])
        _searchField.stringValue = search;
    [self placeRows];
    [self revealSelectedRow];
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

// A click on the row already selected; another row was shown when it was selected.
- (void)rowClicked:(NSTableView *)sender
{
    if (_clickHasShown)
        return;
    [self showItem:[self itemAtRow:sender.clickedRow]];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    if (_isPlacingRows)
        return;
    _placeToRestore = nil;
    _clickHasShown = YES;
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
    [view showItem:item sortedBy:self.order];
    return view;
}

@end
