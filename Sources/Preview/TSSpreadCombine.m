//
//  TSSpreadCombine.m
//  TeXShop
//

#import "TSSpreadCombine.h"

const CGFloat TSSpreadCombineLargestLength = 16000.0;

@interface TSSpreadCombinePlacement ()
- (instancetype)initWithPage:(NSUInteger)pageIndex frame:(CGRect)frame transform:(CGAffineTransform)transform importedSize:(CGSize)importedSize NS_DESIGNATED_INITIALIZER;
@end

@implementation TSSpreadCombinePlacement
- (instancetype)initWithPage:(NSUInteger)pageIndex frame:(CGRect)frame transform:(CGAffineTransform)transform importedSize:(CGSize)importedSize
{
    if ((self = [super init])) {
        _pageIndex = pageIndex;
        _frame = frame;
        _transform = transform;
        _importedSize = importedSize;
    }
    return self;
}
@end

@interface TSSpreadCombineSheet ()
- (instancetype)initWithPair:(NSUInteger)pairIndex size:(CGSize)size turn:(NSInteger)turn placements:(NSArray<TSSpreadCombinePlacement *> *)placements NS_DESIGNATED_INITIALIZER;
@end

@implementation TSSpreadCombineSheet
- (instancetype)initWithPair:(NSUInteger)pairIndex size:(CGSize)size turn:(NSInteger)turn placements:(NSArray<TSSpreadCombinePlacement *> *)placements
{
    if ((self = [super init])) {
        _pairIndex = pairIndex;
        _size = size;
        _turn = turn;
        _placements = [placements copy];
    }
    return self;
}
@end

static NSInteger TSSpreadCombineQuarterTurn(NSInteger turn)
{
    NSInteger quarter = ((turn % 360) + 360) % 360;
    return quarter - quarter % 90;
}

NSUInteger TSSpreadCombinePairCount(NSUInteger pageCount, BOOL cover)
{
    if (pageCount == 0) return 0;
    NSUInteger offset = cover ? 1 : 0;
    return offset + (pageCount - offset + 1) / 2;
}

NSUInteger TSSpreadCombinePairOfPage(NSUInteger pageIndex, BOOL cover)
{
    // As -[MyPDFKitView pagesTurnedWithCurrentPage]: with a cover, page 0 alone, then 1-2, 3-4, ...
    NSUInteger offset = cover ? 1 : 0;
    if (pageIndex < offset) return 0;
    return offset + (pageIndex - offset) / 2;
}

void TSSpreadCombinePagesOfPair(NSUInteger pair, NSUInteger pageCount, BOOL cover, NSUInteger *first, NSUInteger *second)
{
    *first = NSNotFound;
    *second = NSNotFound;
    if (pair >= TSSpreadCombinePairCount(pageCount, cover)) return;
    if (cover && pair == 0) {
        *second = 0;
        return;
    }
    NSUInteger offset = cover ? 1 : 0;
    NSUInteger left = offset + (pair - offset) * 2;
    *first = left;
    if (left + 1 < pageCount) *second = left + 1;
}

CGAffineTransform TSSpreadCombineTurnTransform(CGRect box, NSInteger turn)
{
    // x' = a x + c y + tx, y' = b x + d y + ty: the box, turned clockwise, with its lower left at 0.
    CGFloat x = CGRectGetMinX(box), y = CGRectGetMinY(box), w = CGRectGetWidth(box), h = CGRectGetHeight(box);
    switch (TSSpreadCombineQuarterTurn(turn)) {
        case 90:  return (CGAffineTransform){ 0, -1, 1, 0, -y, x + w };
        case 180: return (CGAffineTransform){ -1, 0, 0, -1, x + w, y + h };
        case 270: return (CGAffineTransform){ 0, 1, -1, 0, y + h, -x };
        default:  return (CGAffineTransform){ 1, 0, 0, 1, -x, -y };
    }
}

static CGSize TSSpreadCombineTurnedSize(CGRect box, NSInteger turn)
{
    CGFloat w = CGRectGetWidth(box), h = CGRectGetHeight(box);
    return TSSpreadCombineQuarterTurn(turn) % 180 == 0 ? CGSizeMake(w, h) : CGSizeMake(h, w);
}

static BOOL TSSpreadCombineUsable(CGFloat value)
{
    return isfinite(value) && value > 0.01 && value < TSSpreadCombineLargestLength;
}

static BOOL TSSpreadCombinePageUsable(TSSpreadCombinePage page)
{
    return TSSpreadCombineUsable(CGRectGetWidth(page.mediaBox)) && TSSpreadCombineUsable(CGRectGetHeight(page.mediaBox))
        && TSSpreadCombineUsable(CGRectGetWidth(page.shownBox)) && TSSpreadCombineUsable(CGRectGetHeight(page.shownBox))
        && isfinite(CGRectGetMinX(page.mediaBox)) && isfinite(CGRectGetMinY(page.mediaBox))
        && isfinite(CGRectGetMinX(page.shownBox)) && isfinite(CGRectGetMinY(page.shownBox));
}

static TSSpreadCombinePlacement *TSSpreadCombinePlace(const TSSpreadCombinePage *pages, NSUInteger index, CGPoint origin)
{
    TSSpreadCombinePage page = pages[index];
    CGSize shown = TSSpreadCombineTurnedSize(page.shownBox, page.shownTurn);
    // pdfTeX places the imported MediaBox turned by the file's /Rotate; undo that, then show the box
    // shown at the turn shown, at its place on the sheet.
    CGAffineTransform placedByTeX = TSSpreadCombineTurnTransform(page.mediaBox, page.fileTurn);
    CGAffineTransform shownOnSheet = CGAffineTransformConcat(TSSpreadCombineTurnTransform(page.shownBox, page.shownTurn),
                                                             CGAffineTransformMakeTranslation(origin.x, origin.y));
    CGAffineTransform transform = CGAffineTransformConcat(CGAffineTransformInvert(placedByTeX), shownOnSheet);
    return [[TSSpreadCombinePlacement alloc] initWithPage:index
                                                    frame:CGRectMake(origin.x, origin.y, shown.width, shown.height)
                                                transform:transform
                                             importedSize:TSSpreadCombineTurnedSize(page.mediaBox, page.fileTurn)];
}

NSArray<TSSpreadCombineSheet *> *TSSpreadCombineSheets(const TSSpreadCombinePage *pages, NSUInteger pageCount,
    TSSpreadCombineDirection direction, BOOL cover, BOOL rightToLeft, NSUInteger onlyPair)
{
    for (NSUInteger i = 0; i < pageCount; i++)
        if (!TSSpreadCombinePageUsable(pages[i])) return nil;
    NSUInteger pairCount = TSSpreadCombinePairCount(pageCount, cover);
    if (pairCount == 0 || (onlyPair != NSNotFound && onlyPair >= pairCount)) return nil;
    NSMutableArray<TSSpreadCombineSheet *> *sheets = [NSMutableArray array];
    for (NSUInteger pair = 0; pair < pairCount; pair++) {
        if (onlyPair != NSNotFound && pair != onlyPair) continue;
        NSUInteger first, second;
        TSSpreadCombinePagesOfPair(pair, pageCount, cover, &first, &second);
        // A page alone leaves a space of its own size where its partner would be.
        NSUInteger present = first != NSNotFound ? first : second;
        CGSize firstSize = TSSpreadCombineTurnedSize(pages[present].shownBox, pages[present].shownTurn);
        CGSize secondSize = firstSize;
        if (first != NSNotFound && second != NSNotFound)
            secondSize = TSSpreadCombineTurnedSize(pages[second].shownBox, pages[second].shownTurn);
        NSMutableArray<TSSpreadCombinePlacement *> *placements = [NSMutableArray array];
        CGSize size;
        if (direction == TSSpreadCombineSideBySide) {
            // On the screen: the first page left, or right in a right to left display.
            NSUInteger left = rightToLeft ? second : first, right = rightToLeft ? first : second;
            CGSize leftSize = rightToLeft ? secondSize : firstSize, rightSize = rightToLeft ? firstSize : secondSize;
            size = CGSizeMake(leftSize.width + rightSize.width, fmax(leftSize.height, rightSize.height));
            if (left != NSNotFound)
                [placements addObject:TSSpreadCombinePlace(pages, left, CGPointMake(0, (size.height - leftSize.height) / 2))];
            if (right != NSNotFound)
                [placements addObject:TSSpreadCombinePlace(pages, right, CGPointMake(leftSize.width, (size.height - rightSize.height) / 2))];
        } else {
            // The earlier page of the PDF on top, in either direction.
            size = CGSizeMake(fmax(firstSize.width, secondSize.width), firstSize.height + secondSize.height);
            if (first != NSNotFound)
                [placements addObject:TSSpreadCombinePlace(pages, first, CGPointMake((size.width - firstSize.width) / 2, secondSize.height))];
            if (second != NSNotFound)
                [placements addObject:TSSpreadCombinePlace(pages, second, CGPointMake((size.width - secondSize.width) / 2, 0))];
        }
        if (!TSSpreadCombineUsable(size.width) || !TSSpreadCombineUsable(size.height)) return nil;
        [sheets addObject:[[TSSpreadCombineSheet alloc] initWithPair:pair size:size turn:0 placements:placements]];
    }
    return sheets;
}

NSArray<TSSpreadCombineSheet *> *TSSpreadCombineTurnedSheets(const TSSpreadCombinePage *pages, NSUInteger pageCount)
{
    NSMutableArray<TSSpreadCombineSheet *> *sheets = [NSMutableArray array];
    for (NSUInteger i = 0; i < pageCount; i++) {
        TSSpreadCombinePage page = pages[i];
        NSInteger turn = TSSpreadCombineQuarterTurn(page.shownTurn);
        // The page upright on its sheet; the sheet has the turn.
        page.shownBox = page.mediaBox;
        page.shownTurn = 0;
        if (!TSSpreadCombinePageUsable(page)) return nil;
        TSSpreadCombinePlacement *placement = TSSpreadCombinePlace(&page, 0, CGPointZero);
        placement = [[TSSpreadCombinePlacement alloc] initWithPage:i frame:placement.frame transform:placement.transform importedSize:placement.importedSize];
        [sheets addObject:[[TSSpreadCombineSheet alloc] initWithPair:i size:page.mediaBox.size turn:turn placements:@[placement]]];
    }
    return sheets.count ? sheets : nil;
}

static NSString *TSSpreadCombineNumber(CGFloat value)
{
    // Locale-free, as TeX reads it; tiny values written as 0.
    if (fabs(value) < 0.000005) value = 0;
    return [NSString stringWithFormat:@"%.5f", value];
}

NSString *TSSpreadCombineTeXSource(NSArray<TSSpreadCombineSheet *> *sheets)
{
    NSMutableString *tex = [NSMutableString string];
    // pdftex -ini: no format, so the few category codes and the one macro used are set here.
    [tex appendString:@"\\catcode`\\{=1 \\catcode`\\}=2 \\catcode`\\#=6\n"];
    [tex appendString:@"\\pdfoutput=1 \\pdfminorversion=7 \\pdfinclusionerrorlevel=-1 \\pdfcompresslevel=9\n"];
    [tex appendString:@"\\pdfhorigin=0pt \\pdfvorigin=0pt \\pdfsuppressptexinfo=-1 \\pdfmapfile{}\n"];
    [tex appendString:@"\\def\\TSplace#1{\\hbox to 0pt{#1\\hss}}\n"];
    // A page imported at another size than its MediaBox turned by its /Rotate (an old pdfTeX that does
    // not turn it) stops the job: the transforms would put it elsewhere.
    [tex appendString:@"\\def\\TScheck#1#2#3{\\dimen0=#2bp \\advance\\dimen0 by -\\wd#1 \\ifdim\\dimen0<0pt \\dimen0=-\\dimen0 \\fi"
                      @" \\ifdim\\dimen0>0.01bp \\errmessage{TSCOMBINE size}\\fi"
                      @" \\dimen0=#3bp \\advance\\dimen0 by -\\ht#1 \\ifdim\\dimen0<0pt \\dimen0=-\\dimen0 \\fi"
                      @" \\ifdim\\dimen0>0.01bp \\errmessage{TSCOMBINE size}\\fi}\n"];
    NSUInteger number = 0;
    NSInteger turn = 0;
    for (TSSpreadCombineSheet *sheet in sheets) {
        number++;
        // Kept by pdfTeX for the pages that follow, until it is set again.
        if (sheet.turn != turn) {
            turn = sheet.turn;
            [tex appendFormat:@"\\pdfpageattr{/Rotate %ld}\n", (long)turn];
        }
        NSMutableString *body = [NSMutableString string];
        NSUInteger box = 1;
        for (TSSpreadCombinePlacement *placement in sheet.placements) {
            [tex appendFormat:@"\\pdfximage page %lu mediabox {./input.pdf}\\setbox%lu=\\hbox{\\pdfrefximage\\pdflastximage}"
                              @"\\TScheck{%lu}{%@}{%@}\n",
                (unsigned long)(placement.pageIndex + 1), (unsigned long)box, (unsigned long)box,
                TSSpreadCombineNumber(placement.importedSize.width), TSSpreadCombineNumber(placement.importedSize.height)];
            CGRect f = placement.frame;
            CGAffineTransform t = placement.transform;
            [body appendFormat:@"\\TSplace{\\pdfliteral page{q %@ %@ %@ %@ re W n %@ %@ %@ %@ %@ %@ cm}\\box%lu\\pdfliteral page{Q}}",
                TSSpreadCombineNumber(f.origin.x), TSSpreadCombineNumber(f.origin.y),
                TSSpreadCombineNumber(f.size.width), TSSpreadCombineNumber(f.size.height),
                TSSpreadCombineNumber(t.a), TSSpreadCombineNumber(t.b), TSSpreadCombineNumber(t.c),
                TSSpreadCombineNumber(t.d), TSSpreadCombineNumber(t.tx), TSSpreadCombineNumber(t.ty), (unsigned long)box];
            box++;
        }
        NSString *w = TSSpreadCombineNumber(sheet.size.width), *h = TSSpreadCombineNumber(sheet.size.height);
        [tex appendFormat:@"\\pdfpagewidth=%@bp \\pdfpageheight=%@bp\n\\shipout\\vbox to %@bp{\\vss\\hbox to %@bp{%@\\hss}}\n"
                          @"\\immediate\\write16{TSCOMBINE %lu}\n", w, h, h, w, body, (unsigned long)number];
    }
    [tex appendString:@"\\end\n"];
    return tex;
}
