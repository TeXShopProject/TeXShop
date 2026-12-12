// Stand-ins for the Illustrator files shown as PDFs, included in the @implementation of a stand-in
// TSDocument whose own tests have no such file. run-illustrator-preview.py tests the real methods.
- (BOOL)isIllustratorPreview { return NO; }
+ (BOOL)isIllustratorPath:(NSString *)path { return NO; }
+ (BOOL)illustratorProtectsURL:(NSURL *)url { return NO; }
- (BOOL)readIllustratorFileOpenedAtURL:(NSURL *)url result:(BOOL *)result error:(NSError **)error { return NO; }
- (void)illustratorFileURLWillChangeTo:(NSURL *)url {}
- (BOOL)illustratorAllowsWriteToURL:(NSURL *)url error:(NSError **)error { return YES; }
- (BOOL) illustratorShownUnconfirmed { return NO; }
- (void) setIllustratorShownUnconfirmed: (BOOL)unconfirmed {}
