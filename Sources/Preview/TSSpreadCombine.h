//
//  TSSpreadCombine.h
//  TeXShop
//
//  Preview › Combine Spreads (#81): the pages of a PDF shown two by two, joined side by side or top
//  to bottom into one page each, as they are seen now: each page in the box the Preview shows and at
//  the turn it shows (the turn of the file and the turn given in TeXShop). This part computes the
//  sheets and writes the plain pdfTeX source that places the pages, which pdfTeX copies without
//  drawing them again. It knows no window or document, so that its tests run it as the app does.
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TSSpreadCombineDirection) {
    TSSpreadCombineSideBySide = 0,
    TSSpreadCombineTopToBottom = 1,
};

// One page as the Preview shows it. Boxes are in the coordinates of the page; turns are in degrees,
// clockwise, as PDF and PDFKit count them.
typedef struct {
    CGRect mediaBox;        // the MediaBox of the page in the file
    CGRect shownBox;        // the box shown (TSPageBoxEffectiveBounds of the box the Preview shows)
    NSInteger fileTurn;     // the turn the file gives the page (/Rotate)
    NSInteger shownTurn;    // the turn shown: the file's and TeXShop's (PDFPage.rotation)
} TSSpreadCombinePage;

// A page placed on a sheet.
@interface TSSpreadCombinePlacement : NSObject
@property (nonatomic, readonly) NSUInteger pageIndex;           // 0-based, in the PDF
@property (nonatomic, readonly) CGRect frame;                   // in the sheet, in bp
@property (nonatomic, readonly) CGAffineTransform transform;    // from pdfTeX's placing of the page to the sheet
@property (nonatomic, readonly) CGSize importedSize;            // the size pdfTeX gives the page it imports
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

// One page of the combined PDF.
@interface TSSpreadCombineSheet : NSObject
@property (nonatomic, readonly) NSUInteger pairIndex;           // 0-based, among all pairs of the PDF
@property (nonatomic, readonly) CGSize size;                    // in bp, before its turn
@property (nonatomic, readonly) NSInteger turn;                 // the /Rotate the sheet is written with
@property (nonatomic, readonly, copy) NSArray<TSSpreadCombinePlacement *> *placements;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

// The pairs a two-page display shows, as the Preview pairs them: with a cover, page 1 alone and then
// 2-3, 4-5, ...; without, 1-2, 3-4, .... A page with no partner is alone in its pair.
NSUInteger TSSpreadCombinePairCount(NSUInteger pageCount, BOOL cover);
NSUInteger TSSpreadCombinePairOfPage(NSUInteger pageIndex, BOOL cover);
// The pages of a pair in the order of the PDF; NSNotFound where the pair has no page. The cover is
// the second page of its pair, a last page with no partner the first.
void TSSpreadCombinePagesOfPair(NSUInteger pair, NSUInteger pageCount, BOOL cover, NSUInteger *first, NSUInteger *second);

// The transform that takes the coordinates of a page to its box turned by a turn, the box's lower left
// corner at the origin: turnTransform(box, 0) moves the box to the origin, 90 turns it clockwise.
CGAffineTransform TSSpreadCombineTurnTransform(CGRect box, NSInteger turn);

// The sheets for the pairs: every pair when onlyPair is NSNotFound, else that pair alone. Side by side,
// the pages are in the order the display shows them (right to left reverses it); top to bottom, the
// earlier page of the PDF is on top. A sheet is as long as the longer page along the seam, the other
// centred; a page alone leaves a space of its own size. Returns nil when a size is not usable.
NSArray<TSSpreadCombineSheet *> * _Nullable TSSpreadCombineSheets(const TSSpreadCombinePage *pages, NSUInteger pageCount,
    TSSpreadCombineDirection direction, BOOL cover, BOOL rightToLeft, NSUInteger onlyPair);

// Every page on a sheet of its own, its whole MediaBox as the file has it, the sheet turned by the turn
// shown: a PDF saved with the turns given in TeXShop. nil when a size is not usable.
NSArray<TSSpreadCombineSheet *> * _Nullable TSSpreadCombineTurnedSheets(const TSSpreadCombinePage *pages, NSUInteger pageCount);

// The plain pdfTeX source (for pdftex -ini) that writes the sheets from ./input.pdf. After each sheet it
// writes the line "TSCOMBINE <n>" to the terminal. A page pdfTeX imports at another size than expected
// stops it with an error.
NSString *TSSpreadCombineTeXSource(NSArray<TSSpreadCombineSheet *> *sheets);

// The largest length of a sheet TeX can write, in bp.
extern const CGFloat TSSpreadCombineLargestLength;

NS_ASSUME_NONNULL_END
