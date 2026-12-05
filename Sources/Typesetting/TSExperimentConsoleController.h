#import <Cocoa/Cocoa.h>

@interface TSExperimentConsoleController : NSWindowController
@property (nonatomic, copy) void (^typesetHandler)(void);
@property (nonatomic, copy) void (^returnHandler)(void);
// Where Show Console in the console returns while the console is key.
@property (nonatomic, weak) NSWindow *returnWindow;
// The windows Show Console in the console returns to; nil: none, and the return handler is used.
@property (nonatomic, copy) BOOL (^acceptsReturnWindow)(NSWindow *window);
// The Experiment panels of all documents, among which the console is put back with Show Without Changing Focus.
@property (nonatomic, copy) NSArray<NSWindow *> *(^lowerCandidates)(void);
// The engine of the next run has !TEX-noConsole: Show Without Changing Focus does not show the console
// when typesetting starts. A wait still shows it.
@property (nonatomic) BOOL keepsClosedAtStart;
/// The output, read-only; nil until the window is loaded.
@property (nonatomic, readonly) NSTextView *outputText;
// The theme of the document that owns Experiment (Source › Theme); nil: that of Settings.
@property (nonatomic, copy) NSDictionary *(^themeColors)(BOOL dark);
- (void)updateConsoleColors:(NSNotification *)notification;
- (void)startExecutable:(NSString *)path arguments:(NSArray<NSString *> *)arguments
           environment:(NSDictionary<NSString *, NSString *> *)environment
             directory:(NSURL *)directory encoding:(NSStringEncoding)encoding title:(NSString *)title
            completion:(void (^)(NSURL *pdfURL))completion;
- (void)toggleFromWindow:(NSWindow *)origin;
/// Names the console after title once it has run.
- (void)renameForSourceTitle:(NSString *)title;
- (void)abort:(id)sender;
- (void)invalidate;
@end
