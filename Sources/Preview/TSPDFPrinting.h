// Printing a PDF as Preview does: each page as it is shown (its /Rotate applied),
// turned to suit the paper and scaled to fit it, with Preview's choices in the print panel.
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>

NS_ASSUME_NONNULL_BEGIN

// Keys of the print info dictionary that PDFKit's print view reads while it prints.
extern NSString * const TSPDFPrintAutoRotateKey;
extern NSString * const TSPDFPrintScalingModeKey;

// The print panel section: Auto Rotate, and Scale (a percentage) or Scale to Fit.
@interface TSPDFPrintAccessory : NSViewController <NSPrintPanelAccessorizing>
@property (nonatomic) BOOL autoRotate;
@property (nonatomic) BOOL scaleToFit;
@property (nonatomic) NSInteger scalePercent;
- (instancetype)initWithPrintInfo:(NSPrintInfo *)printInfo;
@end

// Returns the operation with the panel section, on a copy of the document's print info:
// the choices of owner's last print (TSPDFPrintKeepChoices), Auto Rotate and Scale to Fit at first.
NSPrintOperation * _Nullable TSPDFPrintOperation(PDFDocument *document, NSPrintInfo *documentPrintInfo, NSDocument * _Nullable owner);

// The document to print for an open PDF: the PDF itself when it allows printing; otherwise a copy
// without that restriction, each page drawn into the same boxes, rotation and attributes, with
// the same annotations, so that it prints as the PDF prints when printing is allowed. nil while the PDF is locked or when
// a page of the copy cannot be made: then the PDF does not print.
PDFDocument * _Nullable TSPDFPrintableDocument(PDFDocument *document);

// Runs the operation; YES when it printed: it ran, and a job saved as a file (chosen before the
// run or in the panel) wrote its file during the run.
BOOL TSPDFPrintRun(NSPrintOperation *operation);
// The test of TSPDFPrintRun, given the job before the run.
BOOL TSPDFPrintSucceeded(NSPrintOperation *operation, BOOL ran, NSDate *started, NSPrintJobDispositionValue _Nullable dispositionBefore, NSURL * _Nullable urlBefore);

// After a print that succeeded: the document's next print starts from these choices; other
// documents do not. The document's print info, edited state and undo list stay as they are.
void TSPDFPrintKeepChoices(NSPrintOperation *operation, NSDocument *document);

// The name of a label for the panel's summary ("Scale:" gives "Scale").
NSString *TSPDFPrintLabelWithoutColon(NSString *label);

NS_ASSUME_NONNULL_END
