#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>

// Posted when a popup comes, goes, moves or changes size; the object is the view it lies in (the
// one it leaves, when it goes). Views drawn over the popup's place leave that place to it.
extern NSNotificationName const TSLinkPreviewViewPlaceDidChangeNotification;

// The popup that shows the target of an internal link. Once pinned, it can be moved
// by dragging, resized from its edges and corners, and its page scrolled; until then
// it ignores the mouse so that hovering works as before. With any tool but the hand,
// dragging over text in a pinned popup selects it, as in the preview.
@interface TSLinkPreviewView : NSView

// `transform` maps page space to the image, whose size is `pageSize`.
- (instancetype)initWithFrame:(NSRect)frame image:(NSImage *)image source:(NSRect)source
                     pageSize:(NSSize)pageSize page:(PDFPage *)page
                    transform:(CGAffineTransform)transform;
// An image of one or two pages, such as a page and the next one below it (#14). Each page
// occupies its rectangle in the image, whose size is `pageSize`.
- (instancetype)initWithFrame:(NSRect)frame image:(NSImage *)image source:(NSRect)source
                     pageSize:(NSSize)pageSize pages:(NSArray<PDFPage *> *)pages
                    pageRects:(const NSRect *)pageRects;

// The same in the box of the pages the Preview shows (Preview › Page Box); the others show CropBox.
- (instancetype)initWithFrame:(NSRect)frame image:(NSImage *)image source:(NSRect)source
                     pageSize:(NSSize)pageSize page:(PDFPage *)page
                    transform:(CGAffineTransform)transform box:(PDFDisplayBox)box;
- (instancetype)initWithFrame:(NSRect)frame image:(NSImage *)image source:(NSRect)source
                     pageSize:(NSSize)pageSize pages:(NSArray<PDFPage *> *)pages
                    pageRects:(const NSRect *)pageRects box:(PDFDisplayBox)box;
// The radius of the rounded corners of a popup, in the units of its bounds.
+ (CGFloat)cornerRadius;
// The box the popup shows its pages in.
@property (readonly) PDFDisplayBox displayBox;
// Shows the pages in another box, keeping the place in view on the page, moved into the box,
// and the magnification in the popup where the pages allow it.
- (void)showBox:(PDFDisplayBox)box;

@property (nonatomic) BOOL pinned;
@property (readonly) NSRect source;
// Whether the preview's tool is the hand; with the hand, dragging always moves the popup.
@property (copy) BOOL (^usesHandTool)(void);
@property (readonly) PDFSelection *selection;
// Set when text is selected in the popup; the preview clears it when it is clicked.
@property BOOL selectionIsRecent;

// Shown in the lower right corner at a fixed size on screen, such as "Page 12" with the
// page's label (#17).
@property (copy, nonatomic) NSString *pageLabel;

// The cursor for a point in the superview's coordinates, or nil outside the part of a pinned
// popup that is in view.
- (NSCursor *)cursorAtPoint:(NSPoint)point;
// Moves the popup back into view as far as dragging it would allow, keeping its size.
- (void)keepInView;
// A popup lies on a page of its preview, as the text there does: it grows and shrinks with
// the page and scrolls with it. A new display format or arrangement of the pages puts the
// pages elsewhere; the popup remembers its place on the page under its upper left corner
// before, and goes back to it after. It returns NO, and stays where it is, when that page is
// no longer shown, as in Single Page display showing another page (#56).
- (void)rememberPlaceOnPage;
// Another popup showing the same pages, selection and label, for another preview; the
// caller places and pins it (#66).
- (TSLinkPreviewView *)copyWithFrame:(NSRect)frame;
- (BOOL)returnToPlaceOnPage;
- (BOOL)returnToPlaceIfAway;
// What the popup shows, kept for the next launch of TeXShop (#71): its pages, the part of them
// in view and its label, under keys starting with prefix.
- (void)encodeContentWithCoder:(NSCoder *)coder prefix:(NSString *)prefix;
// A popup showing the same part of the same pages of document, drawn again: the linked page alone
// when the next one is gone, and the part in view moved and kept in proportion when the pages
// changed size. nil when the coder holds none or the linked page is no longer there.
+ (TSLinkPreviewView *)linkPreviewWithCoder:(NSCoder *)coder prefix:(NSString *)prefix
                                    document:(PDFDocument *)document frame:(NSRect)frame;
// While the popup is away from its place because its page is not shown (#35), the page and the
// rectangle on it it goes back to; nil otherwise. Kept for the next launch of TeXShop (#71).
- (PDFPage *)awayPlaceOnPage:(NSRect *)rect;
// The pages in the popup's picture, from top to bottom (#81).
- (NSArray<PDFPage *> *)shownPages;
- (void)setAwayPlaceOnPage:(PDFPage *)page rect:(NSRect)rect;

@end

// PDFKit shows "Go to page n", with the page's index, as a tool tip over a link. Once this
// is installed, a PDFView that implements -showsLinkPreviewForAnnotation: and returns YES
// for the link under the pointer gets no such tool tip, since its popup shows the target and
// its page label (#17). Without the private class or method it relies on, or when PDFKit
// passes something other than that link, tool tips stay as they are. A PDFView that implements
// -toolTip:forLinkAnnotation: may also change the tool tip PDFKit gives for that link.
@interface PDFView (TSLinkPreviewToolTips)
- (BOOL)showsLinkPreviewForAnnotation:(PDFAnnotation *)annotation;
- (NSString *)toolTip:(NSString *)toolTip forLinkAnnotation:(PDFAnnotation *)annotation;
@end
BOOL TSLinkPreviewInstallToolTipFilter(void);

// A PDFView that implements this shows its tool's cursor for the event's location when the
// pointer has left its pinned popup, also when a drag of the popup ends outside it.
@interface PDFView (TSLinkPreviewCursor)
- (void)showToolCursorOutsideLinkPreviewWithEvent:(NSEvent *)event;
@end
