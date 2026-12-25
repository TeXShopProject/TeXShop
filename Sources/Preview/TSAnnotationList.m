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

BOOL TSAnnotationIsListed(PDFAnnotation *annotation)
{
    NSString *type = TSTypeName(annotation);
    return type.length > 0 && ![@[@"Link", @"Widget", @"Popup"] containsObject:type];
}

static TSAnnotationKind TSKindOfAnnotation(PDFAnnotation *annotation)
{
    NSString *type = TSTypeName(annotation);
    // The tool of TeXShop draws arrows; a line without an arrowhead comes from another application.
    if ([type isEqualToString:@"Line"] && annotation.startLineStyle == kPDFLineStyleNone && annotation.endLineStyle == kPDFLineStyleNone)
        return TSAnnotationKindOther;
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

// The words of one line. Only the middle of the line is asked for: the lines beside it touch the mark.
static NSString *_Nullable TSWordsInLine(PDFPage *page, NSRect rect)
{
    NSRect across = NSInsetRect(rect, 0, NSHeight(rect) * 0.35);
    NSString *words = NSIsEmptyRect(across) ? nil : TSTrimmed([page selectionForRect:across].string);
    if (NSWidth(rect) >= NSHeight(rect))
        return words;
    // Taller than wide: vertical writing, a line on a turned page, or a narrow letter.
    CGFloat side = NSWidth(rect) * 0.35;
    NSRect down = NSInsetRect(rect, side, side);
    NSString *vertical = NSIsEmptyRect(down) ? nil : TSTrimmed([page selectionForRect:down].string);
    return vertical.length > words.length ? vertical : words;
}

static NSString *_Nullable TSMarkedText(PDFAnnotation *annotation)
{
    PDFPage *page = annotation.page;
    if (page == nil)
        return nil;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSValue *value in TSMarkedRects(annotation)) {
        NSString *line = TSWordsInLine(page, value.rectValue);
        if (line != nil)
            [lines addObject:line];
    }
    return TSTrimmed([lines componentsJoinedByString:@" "]);
}

static BOOL TSSameObject(NSObject *_Nullable a, NSObject *_Nullable b)
{
    return a == b || (a != nil && [a isEqual:b]);
}

// A date of a PDF: D:YYYYMMDDHHmmSS, of which only the year has to be there, and Z or a difference to UTC as in +01'00'.
static NSDate *_Nullable TSDateOfPDF(NSString *text)
{
    NSRegularExpression *form = [NSRegularExpression regularExpressionWithPattern:
        @"^(?:D:)?(\\d{4})(\\d{2})?(\\d{2})?(\\d{2})?(\\d{2})?(\\d{2})?(?:Z|([+-])(\\d{2})'?(\\d{2})?)?" options:0 error:NULL];
    NSTextCheckingResult *match = [form firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (match == nil)
        return nil;
    NSInteger (^number)(NSUInteger, NSInteger) = ^NSInteger(NSUInteger group, NSInteger missing) {
        NSRange range = [match rangeAtIndex:group];
        return range.location == NSNotFound ? missing : [text substringWithRange:range].integerValue;
    };
    NSRange sign = [match rangeAtIndex:7];
    NSInteger east = sign.location != NSNotFound && [[text substringWithRange:sign] isEqualToString:@"-"] ? -1 : 1;
    NSDateComponents *parts = [[NSDateComponents alloc] init];
    parts.year = number(1, 0);
    parts.month = number(2, 1);
    parts.day = number(3, 1);
    parts.hour = number(4, 0);
    parts.minute = number(5, 0);
    parts.second = number(6, 0) - east * (number(8, 0) * 3600 + number(9, 0) * 60);
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    return [calendar dateFromComponents:parts];
}

// PDFKit gives an entry it was not told the type of as it is in the PDF.
static NSDate *_Nullable TSDateOfEntry(NSObject *_Nullable value)
{
    if ([value isKindOfClass:NSDate.class])
        return (NSDate *)value;
    if ([value isKindOfClass:NSString.class])
        return TSDateOfPDF((NSString *)value);
    return nil;
}

// When the annotation was last changed. For one never changed, some applications give only the date it was made.
static NSDate *_Nullable TSDateOfAnnotation(PDFAnnotation *annotation)
{
    return TSDateOfEntry(annotation.modificationDate) ?: TSDateOfEntry([annotation valueForAnnotationKey:@"/CreationDate"]);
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
    _date = [TSDateOfAnnotation(annotation) copy];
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

- (BOOL)titleIsRead
{
    if (self.contents != nil || _markedTextWasRead || self.annotation == nil)
        return YES;
    return self.kind != TSAnnotationKindHighlight && self.kind != TSAnnotationKindUnderline && self.kind != TSAnnotationKindStrikeout;
}

- (NSString *)title
{
    return self.contents ?: self.markedText ?: TSAnnotationKindName(self.kind);
}

- (BOOL)showsSameAs:(TSAnnotationListItem *)other
{
    PDFAnnotation *annotation = self.annotation;
    return annotation != nil && annotation == other.annotation && self.kind == other.kind && self.pageIndex == other.pageIndex
        && NSEqualRects(self.shownBounds, other.shownBounds) && TSSameObject(self.contents, other.contents)
        && TSSameObject(self.author, other.author) && TSSameObject(self.date, other.date) && TSSameObject(self.color, other.color);
}

- (BOOL)matchesSearch:(NSString *)search
{
    NSString *words = TSTrimmed(search);
    if (words == nil)
        return YES;
    NSString *author = self.author;
    if (author != nil && [author localizedStandardContainsString:words])
        return YES;
    return self.titleIsRead && [self.title localizedStandardContainsString:words];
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
            // One the PDF does not show on the screen has no place to go to.
            if (!TSAnnotationIsListed(annotation) || !annotation.shouldDisplay)
                continue;
            [onPage addObject:[[TSAnnotationListItem alloc] initWithAnnotation:annotation kind:TSKindOfAnnotation(annotation) page:page pageIndex:index]];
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
    NSMutableArray<TSAnnotationListItem *> *found = [NSMutableArray array];
    for (TSAnnotationListItem *item in items)
        if ([item matchesSearch:search])
            [found addObject:item];
    return [found copy];
}
