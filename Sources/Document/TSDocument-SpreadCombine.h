//
//  TSDocument-SpreadCombine.h
//  TeXShop
//
//  Preview › Open Combined Spreads (#81).
//

#import "TSDocument.h"
#import "TSSpreadCombineUI.h"

NS_ASSUME_NONNULL_BEGIN

@interface TSDocument (SpreadCombine) <TSSpreadCombineActions>

// A combined PDF: a temporary file under the folder of the combined PDFs.
@property (nonatomic, readonly) BOOL isSpreadCombineResult;
// The folder of the PDF a combined PDF was made from, where it is kept by default.
@property (nonatomic, strong, nullable) NSURL *spreadCombineOriginFolder;
// The PDFs it was made from (each one, when a combined PDF was combined again): never saved over.
@property (nonatomic, copy) NSArray<NSURL *> *spreadCombineOriginFiles;
- (NSURL * _Nullable)spreadCombineSaveFolder;

// The test of the four items, for the menu and the toolbar: updates the icon of a menu item for the
// order the Preview shows.
- (BOOL)validateSpreadCombineItem:(id<NSValidatedUserInterfaceItem>)item;
- (BOOL)spreadCombineAvailable:(BOOL)fresh;
// Stops a job of this document (its window closes).
- (void)cancelSpreadCombineJob;
// File › Save To (and Save As) of a combined PDF.
- (void)saveSpreadCombineResultAs:(nullable id)sender;
// Where a combined PDF is never saved.
- (BOOL)spreadCombineRefusesURL:(NSURL *)url;

@end

// What Share hands on for a file: for a combined PDF, a copy of it that outlives its window; nil
// when no copy can be made.
NSURL * _Nullable TSSpreadCombineShareableURL(NSURL *url);

NS_ASSUME_NONNULL_END
