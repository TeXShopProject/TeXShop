// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationList.m
 */

#import "TSAnnotationList.h"

NSString *TSAnnotationKindName(TSAnnotationKind kind)
{
    switch (kind) {
        case TSAnnotationKindHighlight: return NSLocalizedString(@"Highlight", @"Annotation tool");
        case TSAnnotationKindUnderline: return NSLocalizedString(@"Underline", @"Annotation tool");
        case TSAnnotationKindStrikeout: return NSLocalizedString(@"Strikeout", @"Annotation tool");
        case TSAnnotationKindNote: return NSLocalizedString(@"Popup", @"Annotation tool");
        case TSAnnotationKindText: return NSLocalizedString(@"Text Annotation", @"Annotation tool: text without a background");
        case TSAnnotationKindSquare: return NSLocalizedString(@"Square", @"Annotation tool");
        case TSAnnotationKindCircle: return NSLocalizedString(@"Circle", @"Annotation tool");
        case TSAnnotationKindLine: return NSLocalizedString(@"Arrow", @"Annotation tool");
        case TSAnnotationKindOther: break;
    }
    return NSLocalizedString(@"Annotation", @"Annotation list: an annotation of a kind TeXShop has no tool for");
}

NSString *TSAnnotationKindSymbolName(TSAnnotationKind kind)
{
    switch (kind) {
        case TSAnnotationKindHighlight: return @"highlighter";
        case TSAnnotationKindUnderline: return @"underline";
        case TSAnnotationKindStrikeout: return @"strikethrough";
        case TSAnnotationKindNote: return @"text.bubble";
        case TSAnnotationKindText: return @"character.textbox";
        case TSAnnotationKindSquare: return @"rectangle";
        case TSAnnotationKindCircle: return @"circle";
        case TSAnnotationKindLine: return @"arrow.up.right";
        case TSAnnotationKindOther: break;
    }
    return @"pencil.tip";
}

// The type as PDFKit gives it, with or without the slash of a PDF name.
static NSString *TSTypeName(PDFAnnotation *annotation)
{
    NSString *type = annotation.type;
    if (type == nil)
        return @"";
    return [type hasPrefix:@"/"] ? [type substringFromIndex:1] : type;
}

static BOOL TSIsListed(NSString *type)
{
    return type.length > 0 && ![@[@"Link", @"Widget", @"Popup"] containsObject:type];
}

static TSAnnotationKind TSKindOfType(NSString *type)
{
    NSDictionary<NSString *, NSNumber *> *kinds = @{
        @"Highlight": @(TSAnnotationKindHighlight),
        @"Underline": @(TSAnnotationKindUnderline),
        @"StrikeOut": @(TSAnnotationKindStrikeout),
        @"Text": @(TSAnnotationKindNote),
        @"FreeText": @(TSAnnotationKindText),
        @"Square": @(TSAnnotationKindSquare),
        @"Circle": @(TSAnnotationKindCircle),
        @"Line": @(TSAnnotationKindLine),
    };
    NSNumber *kind = kinds[type];
    if (kind == nil)
        return TSAnnotationKindOther;
    return (TSAnnotationKind)kind.integerValue;
}

// The text without white space at its ends; nil when nothing is left.
static NSString *_Nullable TSTrimmed(NSString *_Nullable text)
{
    if (text == nil)
        return nil;
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return trimmed.length > 0 ? trimmed : nil;
}

// The parts of the page a markup covers, in page coordinates: one for each line of text.
static NSArray<NSValue *> *TSMarkedRects(PDFAnnotation *annotation)
{
    NSArray<NSValue *> *points = annotation.quadrilateralPoints;
    NSRect bounds = annotation.bounds;
    if (points.count < 4)
        return @[[NSValue valueWithRect:bounds]];
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    for (NSUInteger first = 0; first + 4 <= points.count; first += 4) {
        CGFloat left = CGFLOAT_MAX, bottom = CGFLOAT_MAX, right = -CGFLOAT_MAX, top = -CGFLOAT_MAX;
        for (NSUInteger i = first; i < first + 4; i++) {
            NSPoint point = points[i].pointValue;
            left = fmin(left, point.x);
            right = fmax(right, point.x);
            bottom = fmin(bottom, point.y);
            top = fmax(top, point.y);
        }
        // The points count from the corner of the bounds.
        [rects addObject:[NSValue valueWithRect:NSMakeRect(NSMinX(bounds) + left, NSMinY(bounds) + bottom, right - left, top - bottom)]];
    }
    return rects;
}

static NSString *_Nullable TSMarkedText(PDFAnnotation *annotation)
{
    PDFPage *page = annotation.page;
    if (page == nil)
        return nil;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSValue *value in TSMarkedRects(annotation)) {
        NSRect rect = value.rectValue;
        // The middle of the line only: the lines above and below touch the mark.
        BOOL upright = NSWidth(rect) < NSHeight(rect) && page.rotation % 180 != 0;
        NSRect middle = upright ? NSInsetRect(rect, NSWidth(rect) * 0.35, 0) : NSInsetRect(rect, 0, NSHeight(rect) * 0.35);
        if (NSIsEmptyRect(middle))
            continue;
        NSString *line = TSTrimmed([page selectionForRect:middle].string);
        if (line != nil)
            [lines addObject:line];
    }
    return TSTrimmed([lines componentsJoinedByString:@" "]);
}

@interface TSAnnotationListItem ()
- (instancetype)initWithAnnotation:(PDFAnnotation *)annotation kind:(TSAnnotationKind)kind page:(PDFPage *)page
                         pageIndex:(NSUInteger)pageIndex NS_DESIGNATED_INITIALIZER;
/// Where the annotation is on the page as it is shown, turned as the page is.
@property (nonatomic, readonly) NSRect shownBounds;
@end

@implementation TSAnnotationListItem
{
    BOOL _markedTextWasRead;
    NSString *_Nullable _markedText;
}

- (instancetype)initWithAnnotation:(PDFAnnotation *)annotation kind:(TSAnnotationKind)kind page:(PDFPage *)page pageIndex:(NSUInteger)pageIndex
{
    self = [super init];
    if (self == nil)
        return nil;
    _annotation = annotation;
    _kind = kind;
    _pageIndex = pageIndex;
    _contents = [TSTrimmed(annotation.contents) copy];
    _author = [TSTrimmed(annotation.userName) copy];
    _date = [annotation.modificationDate copy];
    _color = [annotation.color copy];
    _shownBounds = NSRectFromCGRect(CGRectApplyAffineTransform(NSRectToCGRect(annotation.bounds),
                                                               [page transformForBox:kPDFDisplayBoxCropBox]));
    return self;
}

- (nullable NSString *)markedText
{
    if (_markedTextWasRead)
        return _markedText;
    PDFAnnotation *annotation = self.annotation;
    if (annotation == nil)
        return nil;
    _markedTextWasRead = YES;
    switch (self.kind) {
        case TSAnnotationKindHighlight:
        case TSAnnotationKindUnderline:
        case TSAnnotationKindStrikeout:
            _markedText = [TSMarkedText(annotation) copy];
            break;
        default:
            break;
    }
    return _markedText;
}

- (NSString *)title
{
    return self.contents ?: self.markedText ?: TSAnnotationKindName(self.kind);
}

- (BOOL)matchesSearch:(NSString *)search
{
    NSString *words = TSTrimmed(search);
    if (words == nil)
        return YES;
    if ([self.title localizedStandardContainsString:words])
        return YES;
    NSString *author = self.author;
    if (author == nil)
        return NO;
    return [author localizedStandardContainsString:words];
}

@end

static NSComparisonResult TSCompareNumbers(CGFloat a, CGFloat b)
{
    if (a == b)
        return NSOrderedSame;
    return a < b ? NSOrderedAscending : NSOrderedDescending;
}

// From the top down, and from the left on the same height.
static NSComparisonResult TSComparePlaces(TSAnnotationListItem *a, TSAnnotationListItem *b)
{
    NSComparisonResult heights = TSCompareNumbers(NSMaxY(b.shownBounds), NSMaxY(a.shownBounds));
    if (heights != NSOrderedSame)
        return heights;
    return TSCompareNumbers(NSMinX(a.shownBounds), NSMinX(b.shownBounds));
}

static NSComparisonResult TSCompareNewest(TSAnnotationListItem *a, TSAnnotationListItem *b)
{
    NSDate *dateA = a.date, *dateB = b.date;
    if (dateA != nil && dateB != nil)
        return [dateB compare:dateA];
    if (dateA == nil && dateB == nil)
        return NSOrderedSame;
    return dateA != nil ? NSOrderedAscending : NSOrderedDescending;
}

static NSComparisonResult TSCompareAuthors(TSAnnotationListItem *a, TSAnnotationListItem *b)
{
    NSString *authorA = a.author, *authorB = b.author;
    if (authorA != nil && authorB != nil)
        return [authorA localizedStandardCompare:authorB];
    if (authorA == nil && authorB == nil)
        return NSOrderedSame;
    return authorA != nil ? NSOrderedAscending : NSOrderedDescending;
}

NSArray<TSAnnotationListItem *> *TSAnnotationListItems(PDFDocument *document)
{
    if (document == nil)
        return @[];
    NSMutableArray<TSAnnotationListItem *> *items = [NSMutableArray array];
    for (NSUInteger index = 0; index < document.pageCount; index++) {
        PDFPage *page = [document pageAtIndex:index];
        if (page == nil)
            continue;
        NSMutableArray<TSAnnotationListItem *> *onPage = [NSMutableArray array];
        for (PDFAnnotation *annotation in page.annotations) {
            NSString *type = TSTypeName(annotation);
            if (!TSIsListed(type))
                continue;
            [onPage addObject:[[TSAnnotationListItem alloc] initWithAnnotation:annotation kind:TSKindOfType(type) page:page pageIndex:index]];
        }
        [items addObjectsFromArray:[onPage sortedArrayWithOptions:NSSortStable
            usingComparator:^NSComparisonResult(TSAnnotationListItem *a, TSAnnotationListItem *b) { return TSComparePlaces(a, b); }]];
    }
    return [items copy];
}

NSArray<TSAnnotationListItem *> *TSAnnotationListSorted(NSArray<TSAnnotationListItem *> *items, TSAnnotationOrder order)
{
    switch (order) {
        case TSAnnotationOrderPage:
            return items;
        case TSAnnotationOrderNewest:
            return [items sortedArrayWithOptions:NSSortStable
                usingComparator:^NSComparisonResult(TSAnnotationListItem *a, TSAnnotationListItem *b) { return TSCompareNewest(a, b); }];
        case TSAnnotationOrderAuthor:
            return [items sortedArrayWithOptions:NSSortStable
                usingComparator:^NSComparisonResult(TSAnnotationListItem *a, TSAnnotationListItem *b) { return TSCompareAuthors(a, b); }];
    }
    return items;
}

NSArray<TSAnnotationListItem *> *TSAnnotationListMatching(NSArray<TSAnnotationListItem *> *items, NSString *search)
{
    return [items filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:
        ^BOOL(TSAnnotationListItem *item, NSDictionary<NSString *, id> *bindings) { return [item matchesSearch:search]; }]];
}
