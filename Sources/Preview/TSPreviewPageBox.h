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


// The colors of the outlines, as Acrobat shows the boxes: CropBox black, ArtBox red, TrimBox
// green, BleedBox blue; MediaBox magenta. On dark ground CropBox is white.
NSColor *TSPageBoxOutlineColor(PDFDisplayBox box, BOOL darkGround);

// Whether the pages of the view are shown on dark ground: a dark preview, or paper of a theme
// darker than the middle.
BOOL TSPageBoxDarkGround(PDFView *view, NSColor *_Nullable paper);

// The icon of the toolbar item: a page with crop marks at its corners.
NSImage *TSPageBoxIcon(void);
// The sample of an outline's color beside its item, an outline that is not filled.
NSImage *TSPageBoxSwatch(PDFDisplayBox box, BOOL darkGround);

// The main menu's Page Box submenu holds two disabled items in place of the headings of its
// two groups, as Interface Builder has no headings; they become headings here, with their
// titles. Called once at launch.
void TSPageBoxInstallInMainMenu(NSMenu *mainMenu);
// The Page Box submenu of the main menu, or nil.
NSMenu *_Nullable TSPageBoxMainMenu(void);
// Whether the item is the heading of a group of the Page Box menus (also before it became one).
BOOL TSPageBoxIsHeading(NSMenuItem *item);
// The color samples of the Outlines group follow the ground of the document's Preview.
void TSPageBoxUpdateSwatches(NSMenu *menu, BOOL darkGround);

// The toolbar item; its menu has the items of the main menu's submenu, sent to target.
NSMenuToolbarItem *TSPreviewPageBoxItem(id target);

// Strokes the outlines of the boxes in mask on the page, as view displays it, into the current
// graphics context of target: 1 point wide on screen, inside each box, cut to the box the view
// displays. magnify maps target's coordinates to those drawn in (the identity on screen).
void TSPageBoxStrokeOutlines(PDFView *view, PDFPage *page, NSView *target, NSUInteger mask, BOOL darkGround,
                             CGAffineTransform magnify);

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
// takes it away when mask is 0.
+ (void)showOutlines:(NSUInteger)mask inView:(PDFView *)view;
// The view of the PDF view, if it shows outlines.
+ (nullable TSPageBoxOutlineView *)outlineViewOfView:(PDFView *)view;
// Puts the view below the first link popup or magnifying glass, above everything else.
- (void)takePlaceInDocumentView;
// Hidden while block runs, as when the document view is drawn into a PDF.
+ (void)hideInView:(PDFView *)view during:(void (NS_NOESCAPE ^)(void))block;
@end

NS_ASSUME_NONNULL_END
