#pragma once
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TSPageBoxGeometry.h"

NS_ASSUME_NONNULL_BEGIN

// The page box of the Preview: which box of the pages is displayed (MediaBox, CropBox,
// BleedBox, TrimBox or ArtBox), and which boxes have their outlines drawn over the pages.
// Each document has one choice for both parts of its Preview; it is not saved, and closing
// the Preview gives back CropBox without outlines. The choices are the items of the Page Box
// submenu of the Preview menu and of the Page Box toolbar item; their tags are the boxes + 1.

static NSString * const TSPreviewPageBoxToolbarID = @"TSPreviewPageBox";

static inline BOOL TSPageBoxTagIsValid(NSInteger tag) { return tag >= 1 && tag <= 5; }
static inline PDFDisplayBox TSPageBoxForTag(NSInteger tag) { return (PDFDisplayBox)(tag - 1); }
static inline NSInteger TSPageBoxTag(PDFDisplayBox box) { return (NSInteger)box + 1; }
// The outlines on, one bit for each box.
static inline NSUInteger TSPageBoxOutlineBit(PDFDisplayBox box) { return (NSUInteger)1 << (NSUInteger)box; }
// The outlines of all five boxes.
static inline NSUInteger TSPageBoxAllOutlines(void)
{
    return TSPageBoxOutlineBit(kPDFDisplayBoxMediaBox) | TSPageBoxOutlineBit(kPDFDisplayBoxCropBox) |
        TSPageBoxOutlineBit(kPDFDisplayBoxBleedBox) | TSPageBoxOutlineBit(kPDFDisplayBoxTrimBox) |
        TSPageBoxOutlineBit(kPDFDisplayBoxArtBox);
}

// The PDF key of the box, in every language.
NSString *TSPageBoxName(PDFDisplayBox box);
// The letter of the box on the pages, by its outline: M, C, B, T or A.
NSString *TSPageBoxLetter(PDFDisplayBox box);
// The letters of boxes at one place, in the order they are drawn, joined by middle dots; the letters of
// boxes the page does not write (not in written) that come one after another share a pair of
// parentheses: C·(B·T·A), (C)·B·T·(A). MediaBox is always written.
NSString *TSPageBoxLettersOf(NSArray<NSNumber *> *boxes, NSUInteger written);

// The boxes the page's PDF writes, one bit for each box (TSPageBoxOutlineBit): the outline of a box
// written is a solid line, that of a box PDFKit stands in for is dotted. MediaBox always counts as
// written. BleedBox, TrimBox and ArtBox count when the page's dictionary has them as four numbers;
// CropBox also when a Pages node above the page has it so. A page whose dictionary cannot be read
// has MediaBox only, and is asked again the next time.
NSUInteger TSPageBoxWrittenBoxes(PDFPage *page);
// The same, telling in read whether the page's dictionary could be read (it is not known otherwise
// whether the boxes other than MediaBox are written).
NSUInteger TSPageBoxWrittenBoxesRead(PDFPage *page, BOOL *_Nullable read);
// The dictionary of the page; tests put another function here.
extern CGPDFDictionaryRef _Nullable (*_Nonnull TSPageBoxPageDictionary)(PDFPage *page);


// The colors of the outlines, as Acrobat shows the boxes: CropBox black, ArtBox red, TrimBox
// green, BleedBox blue; MediaBox magenta. On dark ground CropBox is white.
NSColor *TSPageBoxOutlineColor(PDFDisplayBox box, BOOL darkGround);

// Whether the pages of the view are shown on dark ground: a dark preview, or paper of a theme
// darker than the middle.
BOOL TSPageBoxDarkGround(PDFView *view, NSColor *_Nullable paper);

// The icon of the toolbar item: a page with crop marks at its corners.
NSImage *TSPageBoxIcon(void);
// How the outline of a box is drawn on the pages in sight, for its sample in the menus.
typedef NS_ENUM(NSInteger, TSPageBoxSwatchStyle) {
    TSPageBoxSwatchUnknown,     // no page, or a page whose dictionary cannot be read yet: a solid sample
    TSPageBoxSwatchSolid,       // written on every page in sight
    TSPageBoxSwatchDotted,      // written on none of them
    TSPageBoxSwatchBoth,        // written on some: a solid and a dotted sample
};
// The sample of an outline's color beside its item, an outline that is not filled: dotted for a box
// stood in for, with an arrow and the letter of the box that stands in for it (source, MediaBox or
// CropBox) when that is the same on every page in sight; width: the width of the image, the same
// for all the items of a menu.
NSImage *TSPageBoxSwatch(PDFDisplayBox box, BOOL darkGround);
NSImage *TSPageBoxStyledSwatch(PDFDisplayBox box, BOOL darkGround, TSPageBoxSwatchStyle style,
                               PDFDisplayBox source, BOOL hasSource, CGFloat width);
// How the outline of box is drawn on pages, and the box standing in for it when that is the same on
// all the pages that do not write it (hasSource).
TSPageBoxSwatchStyle TSPageBoxStyleOnPages(PDFDisplayBox box, NSArray<PDFPage *> *_Nullable pages,
                                           PDFDisplayBox *source, BOOL *hasSource);

// The main menu's Page Box submenu holds two disabled items in place of the headings of its
// two groups, as Interface Builder has no headings; they become headings here, with their
// titles. Called once at launch.
void TSPageBoxInstallInMainMenu(NSMenu *mainMenu);
// The Page Box submenu of the main menu, or nil.
NSMenu *_Nullable TSPageBoxMainMenu(void);
// Whether the item is the heading of a group of the Page Box menus (also before it became one).
BOOL TSPageBoxIsHeading(NSMenuItem *item);
// The color samples of the Outlines group follow the ground of the document's Preview, and how the
// outlines are drawn on its pages in sight (nil: not known).
void TSPageBoxUpdateSwatches(NSMenu *menu, BOOL darkGround, NSArray<PDFPage *> *_Nullable pages);

// The toolbar item; its menu has the items of the main menu's submenu, sent to target.
NSMenuToolbarItem *TSPreviewPageBoxItem(id target);

// Strokes the outlines of the boxes in mask on the page, as view displays it, into the current
// graphics context of target: 1 point wide on screen, inside each box, cut to the box the view
// displays; solid for a box the page writes, dotted for one PDFKit stands in for. Each has its letter
// at the middle of its top edge on screen (TSPageBoxLettersOf). A letter whose top edge meets the top of
// the box shown goes just above it, on the ground around the pages, when there is room there;
// otherwise it goes inside. magnify maps target's
// coordinates to those drawn in (the identity on screen). On screen the letters above the pages are
// left to TSPageBoxLabelView; in the magnifying glass (lens: the inside of the lens, in target's
// coordinates) they are drawn here, on the paper of the lens.
void TSPageBoxStrokeOutlines(PDFView *view, PDFPage *page, NSView *target, NSUInteger mask, BOOL darkGround,
                             CGAffineTransform magnify, NSRect lens);

// Makes the pages of a document opened for printing print the box the Preview shows: the CropBox of
// each page becomes its effective box (TSPageBoxEffectiveBounds, taken from that page). Nothing
// changes for CropBox or for a locked document.
void TSPageBoxPrepareForPrinting(PDFDocument *document, PDFDisplayBox box);

// The view over the pages of a document's Preview that draws the outlines. It lies in the
// document view above the pages and a selection rectangle, below link popups and the
// magnifying glass, takes no mouse events and is not seen by accessibility. It covers the
// visible part of the document view.
@interface TSPageBoxOutlineView : NSView
@property (weak, nullable) PDFView *pdfView;
@property NSUInteger outlines;
// Puts the view of the PDF view, made if needed, in its place in the current document view, or
// takes it away when mask is 0. The view of the letters above the pages (TSPageBoxLabelView) follows.
+ (void)showOutlines:(NSUInteger)mask inView:(PDFView *)view;
// Both views draw again, as when the ground of the pages changes.
+ (void)redrawInView:(PDFView *)view;
// The view of the PDF view, if it shows outlines.
+ (nullable TSPageBoxOutlineView *)outlineViewOfView:(PDFView *)view;
// Puts the view below the first link popup or magnifying glass, above everything else.
- (void)takePlaceInDocumentView;
// Hidden while block runs, as when the document view is drawn into a PDF; so is the view of the
// letters above the pages.
+ (void)hideInView:(PDFView *)view during:(void (NS_NOESCAPE ^)(void))block;
@end

// The view of the letters of the outlines that go above the pages, on the ground around
// them, which may lie outside the document view (around a single page). It lies in the clip view,
// just above the document view, so it scrolls with the pages; it is not inverted in a dark preview,
// keeps below the toolbar band and the scroll bars, takes no mouse events and is not seen by
// accessibility. Link popups and the magnifying glass, which lie below it, are cut out of it.
@interface TSPageBoxLabelView : NSView
@property (weak, nullable) PDFView *pdfView;
@property NSUInteger outlines;
// The view of the PDF view, if it is in place.
+ (nullable TSPageBoxLabelView *)labelViewOfView:(PDFView *)view;
@end

// A link popup or the magnifying glass of the PDF view around view moved, came or went: the letters
// above the pages are drawn again around it.
void TSPageBoxLabelsNeedDisplay(NSView *view);

NS_ASSUME_NONNULL_END
