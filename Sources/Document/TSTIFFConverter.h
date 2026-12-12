// File > Convert TIFF: each page of the chosen TIFF files becomes a PNG file next to it, made with ImageIO.
// One page: <name>.png; more: <name>-0.png, <name>-1.png... in the order of the pages in the file.
// A PNG is written to a temporary file and then put in place with rename(2); a selected TIFF, a PNG written
// earlier in the same conversion and anything that is not a regular file are never replaced.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TSTIFFProblemKind) {
    TSTIFFProblemFailed,          // the page (or the whole file when page is NSNotFound) was not converted
    TSTIFFProblemInputProtected,  // the PNG would replace a selected TIFF (otherInput)
    TSTIFFProblemAlreadyWritten,  // the PNG was already written from otherInput in this conversion
    TSTIFFProblemUnverifiable,    // a selected TIFF (otherInput) could not be checked (reason)
};

@interface TSTIFFProblem : NSObject
@property (nonatomic, readonly) TSTIFFProblemKind kind;
@property (nonatomic, readonly, copy) NSString *input;
@property (nonatomic, readonly) NSInteger page;              // from 0; NSNotFound: the whole file
@property (nonatomic, readonly, copy, nullable) NSString *output;
@property (nonatomic, readonly, copy, nullable) NSString *otherInput;
@property (nonatomic, readonly, copy) NSString *reason;     // localized
@end

// Points where the tests change files while a conversion runs.
typedef NS_ENUM(NSInteger, TSTIFFConversionStage) {
    TSTIFFStageBeforeOpening,     // path: the input
    TSTIFFStageOpened,            // path: the input, opened and checked, not read yet
    TSTIFFStageBeforeChecking,    // path: the output; the temporary PNG is written
};

@interface TSTIFFConverter : NSObject

// Converts the files in the given order and returns what went wrong; empty when all pages were written.
// Synchronous: run it on a serial queue, not the main thread.
+ (NSArray<TSTIFFProblem *> *)convertFiles:(NSArray<NSString *> *)paths;

// The text of the one alert for a conversion; nil when there is nothing to tell.
+ (nullable NSString *)reportForProblems:(NSArray<TSTIFFProblem *> *)problems;

// The output names of a file with the given number of pages.
+ (NSArray<NSString *> *)outputPathsForInput:(NSString *)path pageCount:(NSInteger)count;

// The queue conversions run on, one after another.
@property (class, nonatomic, readonly) dispatch_queue_t queue;

// For tests only.
@property (class, nonatomic, copy, nullable) void (^stageHook)(TSTIFFConversionStage stage, NSString *path);

@end

NS_ASSUME_NONNULL_END
