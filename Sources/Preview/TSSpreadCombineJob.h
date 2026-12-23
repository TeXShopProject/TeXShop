//
//  TSSpreadCombineJob.h
//  TeXShop
//
//  Preview › Combine Spreads (#81): the folders the combined PDFs are written in, their names, and the
//  run of pdfTeX that writes one. A combined PDF is a temporary file: it lives in a folder of its own
//  under $TMPDIR, which goes away when its window closes; File › Save To keeps a copy.
//  None of this knows a window or a document, so that the tests run it as the app does.
//

#import <Foundation/Foundation.h>
#import "TSSpreadCombine.h"

NS_ASSUME_NONNULL_BEGIN

// pdftex in the folder of Settings › Engine (TetexBinPath), when it is an executable file there: the
// folder must be an absolute path once ~ is expanded. PATH is not searched.
NSString * _Nullable TSSpreadCombinePDFTeXInFolder(NSString * _Nullable folder);

// The folder all combined PDFs are written under: $TMPDIR/<bundle id>/Combined PDFs.
NSURL *TSSpreadCombineRoot(void);
// A new folder for one combined PDF, only the user may enter: <pid>-<UUID> under the root. This process
// remembers it, to remove it when its window closes and when TeXShop quits.
NSURL * _Nullable TSSpreadCombineNewWorkFolder(NSError **error);
// Whether a file is under the root: a combined PDF, which is not listed among recent documents, not
// restored, and has no SyncTeX.
BOOL TSSpreadCombineURLIsTemporary(NSURL * _Nullable url);
// Removes the folder of a combined PDF, if this process made it.
void TSSpreadCombineRemoveWorkFolderOfURL(NSURL * _Nullable url);
// At launch: removes the folders of processes that no longer run. At quit: those of this process.
void TSSpreadCombineRemoveStaleFolders(void);
void TSSpreadCombineRemoveOwnFolders(void);

// The name of a combined PDF: the name of the PDF without its extension, a space and the words of the
// item, and for one spread its pages ("main side by side p50-51.pdf"); the part of the PDF's name is
// shortened so that the name keeps within 255 bytes.
NSString *TSSpreadCombineFileName(NSString *sourceName, NSString *words, NSString * _Nullable pages);

typedef NS_ENUM(NSInteger, TSSpreadCombineOutcome) {
    TSSpreadCombineSucceeded,
    TSSpreadCombineCancelled,
    TSSpreadCombineFailed,
};

// One run of pdfTeX in a work folder that already holds input.pdf. Started and finished on the main
// thread; the progress and the completion come on the main thread, the completion once.
@interface TSSpreadCombineJob : NSObject

- (instancetype)initWithPDFTeX:(NSString *)pdftex
                    workFolder:(NSURL *)workFolder
                        sheets:(NSArray<TSSpreadCombineSheet *> *)sheets
                    searchPath:(NSString *)searchPath
                    outputName:(NSString *)outputName NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Asked once, on the main thread, when pdfTeX could not make the PDF from input.pdf: puts another
// input.pdf in the work folder and returns the sheets for it, which are then tried; nil gives up.
@property (nonatomic, copy, nullable) NSArray<TSSpreadCombineSheet *> * _Nullable (^otherInput)(void);

// Sheets written so far, as pdfTeX tells them.
@property (nonatomic, copy, nullable) void (^progress)(NSUInteger done, NSUInteger total);
@property (nonatomic, readonly) NSUInteger sheetCount;
@property (nonatomic, readonly) BOOL finished;

// The combined PDF in the work folder on success; on failure, the first error of pdfTeX's log when it
// has one (one line, at most 200 characters). The work folder is removed on failure and cancelling.
- (void)startWithCompletion:(void (^)(TSSpreadCombineOutcome outcome, NSURL * _Nullable output, NSString * _Nullable detail))completion;
- (void)cancel;
// TeXShop quits: pdfTeX is stopped at once and the work folder removed before this returns.
- (void)stopNow;

@end

// Copies a PDF to a new file only the user may read, as a clone where the volume can: the same bytes.
// NO, with no file left, when it cannot, or when there is a file already.
BOOL TSSpreadCombineCopyPDF(NSURL *source, NSURL *copy);

// The PDF with its pages turned by the given degrees (clockwise, for each page: the turn it is to show),
// written by pdfTeX, which copies the pages as they are. It waits for pdfTeX, at most a minute. The PDF is in
// a work folder of its own, for TSSpreadCombineRemoveWorkFolderOfURL; nil, with nothing left, on failure.
NSURL * _Nullable TSSpreadCombineTurnedPDF(NSURL *source, NSArray<NSNumber *> *turns, NSString *pdftex, NSString *searchPath);

// Which file is at a place, its size and the times of its last changes; nil when there is none.
NSString * _Nullable TSSpreadCombineFileState(NSURL *url);

// A new folder on the volume of a place, only the user may enter, to make ready what is put there; the
// caller removes it with the function below. The system's folder for that, or one beside the place on a
// volume without; nil when it cannot be the user's alone.
NSURL * _Nullable TSSpreadCombineFolderForPlace(NSURL *url);
// Removes it with what is in it: the very folder made, not another put under its name.
void TSSpreadCombineRemoveFolderForPlace(NSURL * _Nullable folder);

// Puts a copy of a PDF at url, as PDFKit writes one there: a file replaced keeps its permissions, tags and
// other attributes, and a file that may not be written, a link or a folder is not replaced. The file is
// replaced whole or not at all. mayReplace is asked last, when the copy is ready beside its place; where
// there was no file then, one that appears is not replaced.
BOOL TSSpreadCombinePutPDF(NSURL *pdf, NSURL *url, BOOL (^mayReplace)(NSURL *url));

// The first error line of a TeX log, its wrapped lines joined: nil when there is none.
NSString * _Nullable TSSpreadCombineFirstError(NSString *log);

NS_ASSUME_NONNULL_END
