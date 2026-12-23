//
//  TSSpreadCombineUI.h
//  TeXShop
//
//  Preview › Open Combined Spreads (#81): the four items, their icons, the submenu of the Preview menu
//  and of the toolbar, and the reading of the pages as the Preview shows them.
//

#import <AppKit/AppKit.h>
#import <PDFKit/PDFKit.h>
#import "TSSpreadCombine.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TSSpreadCombineKind) {
    TSSpreadCombineKindSpreadSideBySide = 0,
    TSSpreadCombineKindSpreadTopToBottom = 1,
    TSSpreadCombineKindAllSideBySide = 2,
    TSSpreadCombineKindAllTopToBottom = 3,
};

// The actions of the four items, taken by the windows of the Preview.
@protocol TSSpreadCombineActions
- (void)combineSpreadSideBySide:(nullable id)sender;
- (void)combineSpreadTopToBottom:(nullable id)sender;
- (void)combineAllSpreadsSideBySide:(nullable id)sender;
- (void)combineAllSpreadsTopToBottom:(nullable id)sender;
@end

// The kind of an item by its action; -1 for another action.
NSInteger TSSpreadCombineKindOfAction(SEL _Nullable action);
SEL TSSpreadCombineActionOfKind(TSSpreadCombineKind kind);

// The icon of an item: two pages side by side (1|2, or 2|1 right to left) or one above the other; the
// items for all spreads add the two lines the items that turn all pages have.
// The page numbers in an icon, left to right or top to bottom.
NSArray<NSString *> *TSSpreadCombineIconNumbers(BOOL sideBySide, BOOL rightToLeft, BOOL cover);
NSImage *TSSpreadCombineImage(TSSpreadCombineKind kind, BOOL rightToLeft, BOOL cover, NSString *label);
// Puts the icon on a menu item for the order the Preview shows (macOS 26 and later show icons in menus).
void TSSpreadCombineUpdateItemImage(NSMenuItem *item, NSInteger kind, BOOL rightToLeft, BOOL cover);

// The toolbar item of the Preview: a button with a menu of the four items, not in the toolbar unless
// the user puts it there.
static NSString * const TSSpreadCombineToolbarID = @"TSSpreadCombine";
// The tag of the items of the toolbar item, which act on their window's document from wherever it is.
static const NSInteger TSSpreadCombineToolbarTag = 81;
NSMenuToolbarItem *TSSpreadCombineToolbarItem(id _Nullable target);

// The submenu with the four items, its items aimed at the first responder.
NSMenu *TSSpreadCombineSubmenu(void);
// Puts Open Combined Spreads in the Preview menu after the items that turn pages, before the shortcuts
// are read from the menu.
void TSInstallSpreadCombineMenu(NSMenu * _Nullable mainMenu);

// The pages of a PDF shown in a Preview, for TSSpreadCombineSheets: the boxes and turns as the model
// shows them, the MediaBox and turn of each page as the PDF given to pdfTeX (input) has them: the PDF the
// model was read from, whose pages may be turned since, or one written from the model.
// NO when that PDF does not have the pages of the model.
BOOL TSSpreadCombineReadPages(PDFDocument *model, PDFDisplayBox box, NSURL *input, TSSpreadCombinePage *pages);

NS_ASSUME_NONNULL_END
