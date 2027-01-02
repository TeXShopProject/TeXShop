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

static BOOL TSIsArrowhead(PDFLineStyle style)
{
    return style == kPDFLineStyleOpenArrow || style == kPDFLineStyleClosedArrow;
}

static TSAnnotationKind TSKindOfAnnotation(PDFAnnotation *annotation)
{
    NSString *type = TSTypeName(annotation);
    // The tool of TeXShop draws arrows; a line without an arrowhead comes from another application.
    if ([type isEqualToString:@"Line"] && !TSIsArrowhead(annotation.startLineStyle) && !TSIsArrowhead(annotation.endLineStyle))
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
        @"^(?:D:)?(\\d{4})(\\d{2})?(\\d{2})?(\\d{2})?(\\d{2})?(\\d{2})?(?:Z(?:00'?00'?)?|([+-])(\\d{2})'?(?:(\\d{2})'?)?)?\\z" options:0 error:NULL];
    NSTextCheckingResult *match = [form firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (match == nil)
        return nil;
    NSInteger (^number)(NSUInteger, NSInteger) = ^NSInteger(NSUInteger group, NSInteger missing) {
        NSRange range = [match rangeAtIndex:group];
        return range.location == NSNotFound ? missing : [text substringWithRange:range].integerValue;
    };
    // No date rather than another one: the calendar would count a 13th month on into the next year.
    NSInteger month = number(2, 1), day = number(3, 1), hour = number(4, 0), minute = number(5, 0), second = number(6, 0);
    NSInteger hoursOff = number(8, 0), minutesOff = number(9, 0);
    if (month < 1 || month > 12 || day < 1 || hour > 23 || minute > 59 || second > 59 || hoursOff > 23 || minutesOff > 59)
        return nil;
    NSRange sign = [match rangeAtIndex:7];
    NSInteger east = sign.location != NSNotFound && [[text substringWithRange:sign] isEqualToString:@"-"] ? -1 : 1;
    NSDateComponents *parts = [[NSDateComponents alloc] init];
    parts.year = number(1, 0);
    parts.month = month;
    parts.day = day;
    parts.hour = hour;
    parts.minute = minute;
    parts.second = second;
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDate *there = [calendar dateFromComponents:parts];
    if (there == nil || [calendar component:NSCalendarUnitDay fromDate:there] != day)
        return nil;
    return [there dateByAddingTimeInterval:-east * (hoursOff * 3600 + minutesOff * 60)];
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

static PDFAnnotationKey const TSCreationDateKey = @"/CreationDate";

void TSAnnotationNoteCreation(PDFAnnotation *annotation)
{
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"'D:'yyyyMMddHHmmss'Z'";
    [annotation setValue:[formatter stringFromDate:[NSDate date]] forAnnotationKey:TSCreationDateKey];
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
    NSDate *modified = TSDateOfEntry(annotation.modificationDate), *created = TSDateOfEntry([annotation valueForAnnotationKey:TSCreationDateKey]);
    _dateModified = [modified ?: created copy];
    _dateCreated = [created ?: modified copy];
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
        && TSSameObject(self.author, other.author) && TSSameObject(self.dateModified, other.dateModified)
        && TSSameObject(self.dateCreated, other.dateCreated) && TSSameObject(self.color, other.color);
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

static NSComparisonResult TSCompareDates(NSDate *_Nullable dateA, NSDate *_Nullable dateB, BOOL newestFirst)
{
    if (dateA != nil && dateB != nil)
        return newestFirst ? [(NSDate *)dateB compare:(NSDate *)dateA] : [(NSDate *)dateA compare:(NSDate *)dateB];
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
            if (!TSAnnotationIsListed(annotation) || !TSAnnotationIsShown(annotation))
                continue;
            [onPage addObject:[[TSAnnotationListItem alloc] initWithAnnotation:annotation kind:TSKindOfAnnotation(annotation) page:page pageIndex:index]];
        }
        [items addObjectsFromArray:[onPage sortedArrayWithOptions:NSSortStable
            usingComparator:^NSComparisonResult(TSAnnotationListItem *a, TSAnnotationListItem *b) { return TSComparePlaces(a, b); }]];
    }
    return [items copy];
}

static NSArray<TSAnnotationListItem *> *TSSortedBy(NSArray<TSAnnotationListItem *> *items, TSAnnotationOrder order)
{
    switch (order) {
        case TSAnnotationOrderPage:
            return items;
        case TSAnnotationOrderModifiedNewest:
        case TSAnnotationOrderModifiedOldest:
            return [items sortedArrayWithOptions:NSSortStable
                usingComparator:^NSComparisonResult(TSAnnotationListItem *a, TSAnnotationListItem *b) {
                    return TSCompareDates(a.dateModified, b.dateModified, order == TSAnnotationOrderModifiedNewest);
                }];
        case TSAnnotationOrderCreatedNewest:
        case TSAnnotationOrderCreatedOldest:
            return [items sortedArrayWithOptions:NSSortStable
                usingComparator:^NSComparisonResult(TSAnnotationListItem *a, TSAnnotationListItem *b) {
                    return TSCompareDates(a.dateCreated, b.dateCreated, order == TSAnnotationOrderCreatedNewest);
                }];
        case TSAnnotationOrderAuthor:
            return [items sortedArrayWithOptions:NSSortStable
                usingComparator:^NSComparisonResult(TSAnnotationListItem *a, TSAnnotationListItem *b) { return TSCompareAuthors(a, b); }];
    }
    return items;
}

NSArray<TSAnnotationListItem *> *TSAnnotationListSorted(NSArray<TSAnnotationListItem *> *items, TSAnnotationOrder order, TSAnnotationOrder earlier)
{
    return order == TSAnnotationOrderPage ? items : TSSortedBy(TSSortedBy(items, earlier), order);
}

NSArray<TSAnnotationListItem *> *TSAnnotationListMatching(NSArray<TSAnnotationListItem *> *items, NSString *search)
{
    NSMutableArray<TSAnnotationListItem *> *found = [NSMutableArray array];
    for (TSAnnotationListItem *item in items)
        if ([item matchesSearch:search])
            [found addObject:item];
    return [found copy];
}
