//
//  TSDocument-SpreadCombine.m
//  TeXShop
//
//  Preview › Open Combined Spreads (#81): the pages shown two by two, joined into one page each as they
//  are seen now, written by pdfTeX into a temporary PDF that opens in a window of its own.
//

#import "TSDocument.h"
#import "TSDocument-SpreadCombine.h"
#import "TSDocumentController.h"
#import "MyPDFKitView.h"
#import "TSPreviewWindow.h"
#import "TSPageBoxGeometry.h"
#import "TSSpreadCombine.h"
#import "TSSpreadCombineJob.h"
#import "TSHelpCopies.h"
#import "TSSpreadCombineUI.h"
#import "TSExternalPDFReload.h"
#import "TSAnnotationGuard.h"
#import "globals.h"
#import "TSSearchPath.h"
#import <objc/runtime.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface TSDocument ()
- (NSString *)previewPDFPath;
- (NSString *)shownPDFSignature;
- (NSString *)shownPDFChangeTime;
- (void)noteAnnotationSaveToURL:(NSURL *)url;
@end

static const void *TSSpreadCombineJobKey = &TSSpreadCombineJobKey;
static const void *TSSpreadCombineOriginKey = &TSSpreadCombineOriginKey;
static const void *TSSpreadCombineSheetKey = &TSSpreadCombineSheetKey;
static const void *TSSpreadCombineOriginFilesKey = &TSSpreadCombineOriginFilesKey;

// The last combined PDF of each PDF and item, while it is open: the next one takes the place of its window.
static NSMapTable<NSString *, TSDocument *> *TSSpreadCombineLastDocuments(void)
{
    static NSMapTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ table = [NSMapTable strongToWeakObjectsMapTable]; });
    return table;
}

// The progress of a job, as a sheet on the window it was started from.
@interface TSSpreadCombineProgress : NSObject
@property (strong) NSWindow *sheet;
@property (strong) NSTextField *label;
@property (strong) NSProgressIndicator *bar;
@property NSUInteger done;
@property BOOL sourceClosed;    // the window the job was started from closed
@end

@implementation TSSpreadCombineProgress
@end

@implementation TSDocument (SpreadCombine)

#pragma mark - The PDF the item works on

- (TSSpreadCombineJob *)spreadCombineJob
{
    return objc_getAssociatedObject(self, TSSpreadCombineJobKey);
}

- (void)setSpreadCombineJob:(TSSpreadCombineJob *)job
{
    objc_setAssociatedObject(self, TSSpreadCombineJobKey, job, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (NSURL *)spreadCombineOriginFolder
{
    return objc_getAssociatedObject(self, TSSpreadCombineOriginKey);
}

- (void)setSpreadCombineOriginFolder:(NSURL *)folder
{
    objc_setAssociatedObject(self, TSSpreadCombineOriginKey, folder, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The PDFs a combined PDF was made from: the PDF itself, and for a combined PDF combined again, each
// one before it. It is never saved over one of them.
- (NSArray<NSURL *> *)spreadCombineOriginFiles
{
    return objc_getAssociatedObject(self, TSSpreadCombineOriginFilesKey) ?: @[];
}

- (void)setSpreadCombineOriginFiles:(NSArray<NSURL *> *)files
{
    objc_setAssociatedObject(self, TSSpreadCombineOriginFilesKey, files, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

- (BOOL)isSpreadCombineResult
{
    return TSSpreadCombineURLIsTemporary(self.fileURL);
}

// The folder a combined PDF is kept in by default: the folder of the PDF it was made from (of the first
// PDF, when a combined PDF was combined again); the document folder when that folder is gone, or holds the
// PDFs of the Help menu.
- (NSURL *)spreadCombineSaveFolder
{
    NSURL *folder = self.spreadCombineOriginFolder;
    BOOL isFolder = NO;
    NSString *folderPath = folder.path;
    if (folderPath && [NSFileManager.defaultManager fileExistsAtPath:folderPath isDirectory:&isFolder] && isFolder &&
        [NSFileManager.defaultManager isWritableFileAtPath:folderPath] && !TSHelpHoldsURL([folder URLByAppendingPathComponent:@"PDF.pdf"]))
        return folder;
    return [NSFileManager.defaultManager URLForDirectory:NSDocumentDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:NO error:NULL];
}

// The PDFKit view the items act on: the active part of the Preview of this document.
- (MyPDFKitView *)spreadCombineView
{
    if (![self fromKit])
        return nil;
    id view = [self pdfKitView];
    if (![view isKindOfClass:[MyPDFKitView class]])
        return nil;
    MyPDFKitView *kitView = view;
    return kitView.window && kitView.document ? kitView : nil;
}

static NSString *TSSpreadCombinePDFTeX(BOOL fresh)
{
    // Asked again on each validation would read the folder on every menu update: the answer is kept
    // two seconds, and asked anew before each run.
    static NSString *cached;
    static NSString *cachedFolder;
    static CFAbsoluteTime cachedAt;
    NSString *folder = [SUD stringForKey:TetexBinPath] ?: @"";
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (fresh || ![folder isEqualToString:cachedFolder ?: @""] || now - cachedAt > 2.0) {
        // The first folder of the TeX setting, which may list several (#119), that has pdftex.
        cached = nil;
        for (NSString *texFolder in TSTeXFolders())
            if ((cached = TSSpreadCombinePDFTeXInFolder(texFolder)) != nil)
                break;
        cachedFolder = folder;
        cachedAt = now;
    }
    return cached;
}

// Whether the items can run now: the same test for the menu, the toolbar and the run itself.
- (BOOL)spreadCombineAvailable:(BOOL)fresh
{
    return [self spreadCombineReadyWithoutPDFTeX] && TSSpreadCombinePDFTeX(fresh) != nil;
}

// All but pdftex: the Preview, its display and its PDF.
- (BOOL)spreadCombineReadyWithoutPDFTeX
{
    MyPDFKitView *view = [self spreadCombineView];
    PDFDocument *model = view.document;
    if (view == nil || model == nil || model.pageCount == 0 || view.window == nil)
        return NO;
    if (view.displayMode != kPDFDisplayTwoUp && view.displayMode != kPDFDisplayTwoUpContinuous)
        return NO;
    PDFPage *current = view.currentPage;
    if (current == nil || [model indexForPage:current] == NSNotFound)
        return NO;
    if (model.isLocked || model.isEncrypted || !model.allowsCopying || !model.allowsPrinting)
        return NO;
    return self.texTask == nil && self.spreadCombineJob == nil;
}

// Where an item may come from: the toolbar item of a window of this document, or the menu while the
// Preview of this document is the key window (in one window, while the Preview side has the keyboard).
- (BOOL)spreadCombineSenderAllowed:(id)sender
{
    if ([sender isKindOfClass:[NSMenuItem class]] && ((NSMenuItem *)sender).tag == TSSpreadCombineToolbarTag)
        return YES;
    NSWindow *key = NSApp.keyWindow;
    if (key == nil)
        return NO;
    if (key == self.pdfKitWindow)
        return YES;
    return key == [self fullSplitWindow] && [self fullSplitFocusIsInPreview];
}

- (BOOL)validateSpreadCombineItem:(id<NSValidatedUserInterfaceItem>)item
{
    NSInteger kind = TSSpreadCombineKindOfAction(item.action);
    if (kind < 0)
        return NO;
    MyPDFKitView *view = [self spreadCombineView];
    if ([(id)item isKindOfClass:[NSMenuItem class]])
        TSSpreadCombineUpdateItemImage((NSMenuItem *)item, kind, view ? view.displaysRTL : NO, view ? view.displaysAsBook : NO);
    return [self spreadCombineSenderAllowed:item] && view.window.attachedSheet == nil && [self spreadCombineAvailable:NO];
}

#pragma mark - Running

- (void)combineSpreadSideBySide:(id)sender { [self combineSpreadsOfKind:TSSpreadCombineKindSpreadSideBySide sender:sender]; }
- (void)combineSpreadTopToBottom:(id)sender { [self combineSpreadsOfKind:TSSpreadCombineKindSpreadTopToBottom sender:sender]; }
- (void)combineAllSpreadsSideBySide:(id)sender { [self combineSpreadsOfKind:TSSpreadCombineKindAllSideBySide sender:sender]; }
- (void)combineAllSpreadsTopToBottom:(id)sender { [self combineSpreadsOfKind:TSSpreadCombineKindAllTopToBottom sender:sender]; }

- (void)reportSpreadCombineFailureInWindow:(NSWindow *)window detail:(NSString *)detail
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedString(@"The combined PDF could not be created.", @"Combine Spreads failed");
    // Only what the user can act on: the PDF changed since it was shown.
    if (detail.length)
        alert.informativeText = detail;
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
    if (window && window.attachedSheet == nil && window.isVisible)
        [alert beginSheetModalForWindow:window completionHandler:nil];
    else
        [alert runModal];
}

// The file the pages of the model are read from: the Preview's own clone of the PDF, or the PDF itself; nil
// when there is none. changed tells whether that file is no longer the one shown: an overwrite in place
// changes the change time of the file, even one that keeps its size and modification time. To be asked
// before and after the file is read.
- (NSURL *)spreadCombineFileOfModel:(PDFDocument *)model changed:(BOOL (^ __strong *)(void))changed
{
    NSURL *clone = TSExternalPDFCloneURL(model);
    NSString *path = self.loadedPDFPath ?: [self previewPDFPath];
    BOOL readsFile = model.documentURL.isFileURL && path &&
        [model.documentURL.path.stringByStandardizingPath isEqualToString:path.stringByStandardizingPath];
    NSString *shown = self.shownPDFSignature, *shownTime = self.shownPDFChangeTime;
    *changed = ^BOOL{
        if (clone || !readsFile)
            return NO;
        NSString *time = nil, *state = TSExternalPDFState(path, &time);
        return !(shown && shownTime && [shown isEqualToString:state ?: @""] && [shownTime isEqualToString:time ?: @""]);
    };
    return clone ?: (readsFile ? model.documentURL : nil);
}

- (void)combineSpreadsOfKind:(TSSpreadCombineKind)kind sender:(id)sender
{
    CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();
    if (![self spreadCombineSenderAllowed:sender] || ![self spreadCombineReadyWithoutPDFTeX]) {
        NSBeep();
        return;
    }
    // pdftex is looked for once more now, and the path found is the one run.
    NSString *pdftex = TSSpreadCombinePDFTeX(YES);
    if (pdftex == nil) {
        [self reportSpreadCombineFailureInWindow:[self spreadCombineView].window detail:nil];
        return;
    }
    MyPDFKitView *view = [self spreadCombineView];
    NSWindow *window = view.window;
    // A window with a sheet is busy with something else.
    if (window.attachedSheet) {
        NSBeep();
        return;
    }
    PDFDocument *model = view.document;
    BOOL cover = view.displaysAsBook, rightToLeft = view.displaysRTL;
    PDFDisplayBox box = view.displayBox;
    NSInteger style = view.displayMode == kPDFDisplayTwoUpContinuous ? PDF_MULTI_PAGE_STYLE : PDF_SINGLE_PAGE_STYLE;
    NSUInteger count = model.pageCount;
    PDFPage *currentPage = view.currentPage;
    NSUInteger currentIndex = currentPage ? [model indexForPage:currentPage] : NSNotFound;
    if (currentIndex == NSNotFound) {
        NSBeep();
        return;
    }
    NSUInteger currentPair = TSSpreadCombinePairOfPage(currentIndex, cover);
    BOOL all = kind == TSSpreadCombineKindAllSideBySide || kind == TSSpreadCombineKindAllTopToBottom;
    TSSpreadCombineDirection direction = (kind == TSSpreadCombineKindSpreadTopToBottom || kind == TSSpreadCombineKindAllTopToBottom)
        ? TSSpreadCombineTopToBottom : TSSpreadCombineSideBySide;

    NSError *error = nil;
    NSURL *folder = TSSpreadCombineNewWorkFolder(&error);
    if (folder == nil) {
        [self reportSpreadCombineFailureInWindow:window detail:nil];
        return;
    }
    NSURL *input = [folder URLByAppendingPathComponent:@"input.pdf"];
    // The PDF the Preview read (the name of the source may have changed since).
    NSString *sourcePath = self.loadedPDFPath ?: [self previewPDFPath];
    // pdfTeX gets the file the pages are read from, as it is. Written by PDFKit instead, a PDF may take a
    // minute and become many times larger, on the macOS versions that write its images uncompressed. The
    // turns given in TeXShop are in the sheets.
    BOOL (^sourceChanged)(void) = nil;
    NSURL *original = [self spreadCombineFileOfModel:model changed:&sourceChanged];
    NSMutableData *shownPages = [NSMutableData dataWithLength:count * sizeof(TSSpreadCombinePage)];
    NSArray<TSSpreadCombineSheet *> *(^sheetsOfPages)(NSData *) = ^NSArray<TSSpreadCombineSheet *> *(NSData *pages) {
        return TSSpreadCombineSheets(pages.bytes, count, direction, cover, rightToLeft, all ? NSNotFound : currentPair);
    };
    BOOL changed = sourceChanged();
    BOOL copied = !changed && original && TSSpreadCombineCopyPDF(original, input) && TSSpreadCombineReadPages(model, box, input, shownPages.mutableBytes);
    BOOL matches = copied;
    if (!changed && !copied) {
        // No file to copy: the PDF is written from its pages.
        [NSFileManager.defaultManager removeItemAtURL:input error:NULL];
        matches = [model writeToURL:input] && TSSpreadCombineReadPages(model, box, input, shownPages.mutableBytes);
    }
    changed = changed || sourceChanged();
    NSArray<TSSpreadCombineSheet *> *sheets = matches && !changed ? sheetsOfPages(shownPages) : nil;
    if (sheets.count == 0) {
        TSSpreadCombineRemoveWorkFolderOfURL(input);
        [self reportSpreadCombineFailureInWindow:window
                                          detail:changed ? NSLocalizedString(@"The PDF has changed since it was shown.", @"Combine Spreads: the PDF changed") : nil];
        return;
    }

    // The name of the PDF it was made from, the words of the item, and the pages of one spread.
    NSString *sourceName = sourcePath.lastPathComponent ?: self.displayName ?: @"PDF";
    NSString *words = direction == TSSpreadCombineSideBySide ? NSLocalizedString(@"side by side", @"Combine Spreads: file name words")
                                                            : NSLocalizedString(@"top to bottom", @"Combine Spreads: file name words");
    NSString *pagesPart = nil;
    if (!all) {
        NSUInteger first = NSNotFound, second = NSNotFound;
        TSSpreadCombinePagesOfPair(currentPair, count, cover, &first, &second);
        NSUInteger low = first != NSNotFound ? first : second, high = second != NSNotFound ? second : first;
        pagesPart = low == high ? [NSString stringWithFormat:@"p%lu", (unsigned long)low + 1]
                                : [NSString stringWithFormat:@"p%lu-%lu", (unsigned long)low + 1, (unsigned long)high + 1];
    }
    NSString *outputName = TSSpreadCombineFileName(sourceName, words, pagesPart);
    NSURL *origin = self.isSpreadCombineResult ? self.spreadCombineOriginFolder
                                               : (sourcePath ? [NSURL fileURLWithPath:sourcePath.stringByDeletingLastPathComponent isDirectory:YES] : nil);
    NSMutableArray<NSURL *> *originFiles = [self.spreadCombineOriginFiles mutableCopy];
    if (sourcePath)
        [originFiles addObject:[NSURL fileURLWithPath:sourcePath]];
    NSString *key = [NSString stringWithFormat:@"%@\n%ld", sourcePath ?: @"", (long)kind];
    NSUInteger target = all ? currentPair : 0;
    // The window this one may take the place of, as it is now.
    TSDocument *previous = [TSSpreadCombineLastDocuments() objectForKey:key];

    TSSpreadCombineJob *job = [[TSSpreadCombineJob alloc] initWithPDFTeX:pdftex workFolder:folder sheets:sheets
                                                              searchPath:[self subTaskSearchPath] outputName:outputName];
    self.spreadCombineJob = job;
    // A file pdfTeX cannot read though PDFKit does (a damaged one, say) is written once by PDFKit, which
    // puts it in order; the pages are combined as they were seen when the item was chosen.
    if (copied)
        job.otherInput = ^NSArray<TSSpreadCombineSheet *> *{
            NSMutableData *pages = [NSMutableData dataWithLength:shownPages.length];
            [NSFileManager.defaultManager removeItemAtURL:input error:NULL];
            if (model.pageCount != count || sourceChanged() || ![model writeToURL:input] || !TSSpreadCombineReadPages(model, box, input, pages.mutableBytes) || sourceChanged())
                return nil;
            TSSpreadCombinePage *now = pages.mutableBytes;
            const TSSpreadCombinePage *then = shownPages.bytes;
            for (NSUInteger i = 0; i < count; i++) {
                now[i].shownBox = then[i].shownBox;
                now[i].shownTurn = then[i].shownTurn;
            }
            return sheetsOfPages(pages);
        };
    // The progress shows after half a second, when the window has no other sheet by then.
    TSSpreadCombineProgress *progress = [[TSSpreadCombineProgress alloc] init];
    __weak TSDocument *weakSelf = self;
    __weak NSWindow *weakWindow = window;
    job.progress = ^(NSUInteger done, NSUInteger total) {
        progress.done = done;
        progress.label.stringValue = [NSString stringWithFormat:NSLocalizedString(@"Combining Spreads %lu / %lu", @"Combine Spreads progress"),
                                      (unsigned long)done, (unsigned long)total];
        progress.bar.doubleValue = done;
    };
    // Half a second after the click.
    [self showSpreadCombineProgress:progress forJob:job inWindow:window after:MAX(0, 0.5 - (CFAbsoluteTimeGetCurrent() - started))];
    // Closing the window, or quitting, stops the job.
    __weak TSSpreadCombineJob *weakJob = job;
    id closing = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:window queue:nil
                                                             usingBlock:^(NSNotification *note) { progress.sourceClosed = YES; [weakJob cancel]; }];
    id quitting = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil
                                                              usingBlock:^(NSNotification *note) { [weakJob stopNow]; }];
    [job startWithCompletion:^(TSSpreadCombineOutcome outcome, NSURL *output, NSString *detail) {
        [NSNotificationCenter.defaultCenter removeObserver:quitting];
        TSDocument *document = weakSelf;
        if (progress.sheet) {
            [progress.sheet.sheetParent endSheet:progress.sheet];
            progress.sheet = nil;
        }
        if (document == nil) {
            [NSNotificationCenter.defaultCenter removeObserver:closing];
            TSSpreadCombineRemoveWorkFolderOfURL(output);
            return;
        }
        document.spreadCombineJob = nil;
        if (outcome == TSSpreadCombineSucceeded && output) {
            // The window it was made from is watched until the result shows.
            [document openSpreadCombineResult:output progress:progress key:key previous:previous origin:origin originFiles:originFiles style:style page:target
                                         done:^{ [NSNotificationCenter.defaultCenter removeObserver:closing]; }];
            return;
        }
        [NSNotificationCenter.defaultCenter removeObserver:closing];
        if (outcome == TSSpreadCombineFailed)
            [document reportSpreadCombineFailureInWindow:weakWindow detail:nil];
    }];
}

// Tried again every half second while the window has another sheet.
- (void)showSpreadCombineProgress:(TSSpreadCombineProgress *)progress forJob:(TSSpreadCombineJob *)job inWindow:(NSWindow *)window after:(NSTimeInterval)delay
{
    __weak TSDocument *weakSelf = self;
    __weak TSSpreadCombineJob *weakJob = job;
    __weak NSWindow *weakWindow = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSSpreadCombineJob *running = weakJob;
        NSWindow *host = weakWindow;
        if (running == nil || running.finished || host == nil || progress.sheet)
            return;
        if (host.attachedSheet || !host.isVisible)
            [weakSelf showSpreadCombineProgress:progress forJob:running inWindow:host after:0.5];
        else
            [weakSelf showSpreadCombineProgress:progress forJob:running inWindow:host];
    });
}

- (void)showSpreadCombineProgress:(TSSpreadCombineProgress *)progress forJob:(TSSpreadCombineJob *)job inWindow:(NSWindow *)window
{
    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 110) styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:YES];
    NSView *content = sheet.contentView;
    NSTextField *label = [NSTextField labelWithString:[NSString stringWithFormat:NSLocalizedString(@"Combining Spreads %lu / %lu", @"Combine Spreads progress"),
                                                       (unsigned long)progress.done, (unsigned long)job.sheetCount]];
    label.frame = NSMakeRect(20, 72, 320, 18);
    NSProgressIndicator *bar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(20, 48, 320, 16)];
    bar.indeterminate = NO;
    bar.minValue = 0;
    bar.maxValue = MAX(1, job.sheetCount);
    bar.doubleValue = progress.done;
    NSButton *cancel = [NSButton buttonWithTitle:NSLocalizedString(@"Cancel", @"Cancel") target:job action:@selector(cancel)];
    cancel.keyEquivalent = @"\e";
    [cancel sizeToFit];
    cancel.frame = NSMakeRect(340 - MAX(90, NSWidth(cancel.frame)), 12, MAX(90, NSWidth(cancel.frame)), NSHeight(cancel.frame));
    [content addSubview:label];
    [content addSubview:bar];
    [content addSubview:cancel];
    progress.sheet = sheet;
    progress.label = label;
    progress.bar = bar;
    objc_setAssociatedObject(sheet, TSSpreadCombineSheetKey, job, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [window beginSheet:sheet completionHandler:nil];
}

// Closing the document or its window stops its job.
- (void)cancelSpreadCombineJob
{
    [self.spreadCombineJob cancel];
}

- (void)openSpreadCombineResult:(NSURL *)output progress:(TSSpreadCombineProgress *)progress key:(NSString *)key previous:(TSDocument *)previous
                         origin:(NSURL *)origin originFiles:(NSArray<NSURL *> *)originFiles style:(NSInteger)style page:(NSUInteger)page
                           done:(void (^)(void))done
{
    NSMapTable<NSString *, TSDocument *> *last = TSSpreadCombineLastDocuments();
    // Read without a window first: nothing shows if the window it was made from closed meanwhile.
    [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfURL:output display:NO
        completionHandler:^(NSDocument *opened, BOOL alreadyOpen, NSError *error) {
        done();
        if (![opened isKindOfClass:[TSDocument class]]) {
            // Nothing to show: the PDF goes with its folder; the window it would replace stays.
            TSSpreadCombineRemoveWorkFolderOfURL(output);
            return;
        }
        TSDocument *document = (TSDocument *)opened;
        if (alreadyOpen)
            return;
        // The window it was made from closed meanwhile (not only minimized): as if it closed while the
        // PDF was made.
        if (progress.sourceClosed) {
            [document close];
            return;
        }
        if (document.windowControllers.count == 0)
            [document makeWindowControllers];
        [document showWindows];
        if (![document spreadCombineView]) {
            [document close];
            return;
        }
        document.spreadCombineOriginFolder = origin;
        document.spreadCombineOriginFiles = originFiles;
        MyPDFKitView *view = [document spreadCombineView];
        [view changePageStyleTo:style];
        PDFPage *target = page < view.document.pageCount ? [view.document pageAtIndex:page] : nil;
        if (target)
            [view goToPage:target];
        // A later combined PDF of the same item took the place meanwhile: both stay.
        if ([last objectForKey:key] != previous)
            return;
        [last setObject:document forKey:key];
        // The last combined PDF of the same PDF and item gives its place to this one, when nothing
        // in it would be lost: no annotation changed, nothing being edited, no page turned, no sheet.
        // It closes as its window closes, through the questions of its annotations.
        NSWindow *old = previous.pdfKitWindow;
        if (previous && previous != document && target && old.isVisible && old.attachedSheet == nil &&
            ![previous annotationsUnsaved] && !previous.isDocumentEdited && ![previous spreadCombinePagesTurned]) {
            [document.pdfKitWindow setFrame:old.frame display:YES];
            [old performClose:nil];
        }
    }];
}

// A combined PDF is written with no page turned: a page turned since was turned in its window.
- (BOOL)spreadCombinePagesTurned
{
    PDFDocument *model = [self annotationModel];
    for (NSUInteger i = 0; i < model.pageCount; i++)
        if ([model pageAtIndex:i].rotation % 360 != 0)
            return YES;
    return NO;
}

#pragma mark - Keeping a combined PDF

// Where a combined PDF is not written: over a PDF it was made from, over the PDF of an open document or
// the copy it is read from, into the folder of the combined PDFs, an Illustrator file, or where a SyncTeX
// file of the same name would tie it to a source.
- (BOOL)spreadCombineRefusesURL:(NSURL *)url
{
    if (TSSpreadCombineURLIsTemporary(url) || TSSpreadCombineURLIsTemporary(url.URLByDeletingLastPathComponent) ||
        TSHelpHoldsURL(url) || [TSDocument illustratorProtectsURL:url])
        return YES;
    NSMutableArray<NSURL *> *refused = [self.spreadCombineOriginFiles mutableCopy];
    for (NSDocument *document in [[NSDocumentController sharedDocumentController] documents]) {
        if (![document isKindOfClass:[TSDocument class]])
            continue;
        TSDocument *other = (TSDocument *)document;
        for (NSString *path in @[[other previewPDFPath] ?: @"", other.loadedPDFPath ?: @""])
            if (path.length)
                [refused addObject:[NSURL fileURLWithPath:path]];
        NSURL *clone = TSExternalPDFCloneURL([other annotationModel]);
        if (clone)
            [refused addObject:clone];
    }
    for (NSURL *other in refused)
        if (TSAnnotationSameFile(url, other))
            return YES;
    NSString *stem = url.URLByDeletingPathExtension.path ?: @"";
    for (NSString *extension in @[@"synctex.gz", @"synctex"]) {
        NSString *sync = [stem stringByAppendingPathExtension:extension];
        if (sync && [NSFileManager.defaultManager fileExistsAtPath:sync])
            return YES;
    }
    return NO;
}

// The PDF to save for a combined PDF, made in the folder. Without annotations, it is as pdfTeX wrote it, or
// with its pages turned by pdfTeX: PDFKit may write it many times larger (combineSpreadsOfKind:). pdfTeX
// writes no annotation, so one on a page was added in the window; then, and when this fails, PDFKit writes it.
- (NSURL *)spreadCombineResultToSave:(PDFDocument *)model inFolder:(NSURL *)folder
{
    BOOL annotated = NO;
    NSUInteger count = model.pageCount;
    NSMutableArray<NSNumber *> *turns = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        PDFPage *page = [model pageAtIndex:i];
        annotated = annotated || page == nil || page.annotations.count > 0;
        [turns addObject:@(((page.rotation % 360) + 360) % 360)];
    }
    BOOL (^changed)(void) = nil;
    NSURL *file = annotated ? nil : [self spreadCombineFileOfModel:model changed:&changed];
    // A copy known to be the PDF shown, which nothing changes while it is turned and saved.
    NSURL *copy = [folder URLByAppendingPathComponent:@"shown.pdf"];
    if (file && !changed() && TSSpreadCombineCopyPDF(file, copy) && !changed()) {
        if (![self spreadCombinePagesTurned])
            return copy;
        NSString *pdftex = TSSpreadCombinePDFTeX(YES);
        NSURL *turned = pdftex ? TSSpreadCombineTurnedPDF(copy, turns, pdftex, [self subTaskSearchPath]) : nil;
        if (turned)
            return turned;
    }
    NSURL *written = [folder URLByAppendingPathComponent:@"written.pdf"];
    return TSAnnotationWriteVerified(model, written, nil) ? written : nil;
}

- (BOOL)writeSpreadCombineResult:(PDFDocument *)model toURL:(NSURL *)url mayReplace:(BOOL (^)(NSURL *))mayReplace
{
    NSUInteger generation = TSAnnotationEditGeneration(model);
    NSURL *folder = TSSpreadCombineNewWorkFolder(NULL);
    BOOL written = NO;
    if (folder) {
        NSURL *made = [self spreadCombineResultToSave:model inFolder:folder];
        written = made && TSSpreadCombinePutPDF(made, url, mayReplace);
        // A turned PDF is in a folder of its own.
        if (made)
            TSSpreadCombineRemoveWorkFolderOfURL(made);
        TSSpreadCombineRemoveWorkFolderOfURL([folder URLByAppendingPathComponent:@"shown.pdf"]);
    } else {
        // Without a folder to work in (a full disk, say): the PDF itself when nothing was added to it or turned,
        // else as PDFKit gives it.
        BOOL plain = ![self spreadCombinePagesTurned];
        for (NSUInteger i = 0; plain && i < model.pageCount; i++)
            plain = [model pageAtIndex:i] && [model pageAtIndex:i].annotations.count == 0;
        BOOL (^changed)(void) = nil;
        NSURL *file = plain ? [self spreadCombineFileOfModel:model changed:&changed] : nil;
        __block BOOL asked = NO;
        if (file && !changed())
            written = TSSpreadCombinePutPDF(file, url, ^BOOL(NSURL *place) {
                if (changed())
                    return NO;
                asked = YES;
                return mayReplace(place);
            });
        NSData *data = written || asked ? nil : [model dataRepresentation];
        if (data)
            written = TSSpreadCombinePutPDFData(data, url, mayReplace);
    }
    if (written)
        TSAnnotationNoteFullSave(model, generation);
    return written;
}

// File › Save To (and Save As) of a combined PDF writes what it shows (its turns and annotations) where it is kept;
// the window stays the temporary one. Written under another name in the same folder, read back, and
// then put in place, so that a PDF replaced is never left half written.
- (void)saveSpreadCombineResultAs:(id)sender
{
    PDFDocument *model = [self annotationModel];
    if (model == nil || TSAnnotationIsBusy(model)) {
        NSBeep();
        return;
    }
    // The text being edited goes into its annotation first.
    [self annotationsWillBeSaved];
    NSString *name = self.fileURL.lastPathComponent ?: @"PDF.pdf";
    NSURL *directory = [self spreadCombineSaveFolder];
    for (;;) {
        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.allowedContentTypes = @[UTTypePDF];
        panel.nameFieldStringValue = name;
        if (directory)
            panel.directoryURL = directory;
        NSURL *url = [panel runModal] == NSModalResponseOK ? panel.URL : nil;
        // The file the user agreed to replace, or none.
        NSString *chosen = url ? TSSpreadCombineFileState(url) : nil;
        [panel orderOut:nil];
        if (url == nil)
            return;
        name = url.lastPathComponent;
        directory = url.URLByDeletingLastPathComponent;
        if ([self spreadCombineRefusesURL:url]) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = NSLocalizedString(@"The PDF cannot be saved here.", @"Combine Spreads: a place Save As refuses");
            [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
            [alert runModal];
            continue;
        }
        // As annotations are saved: checked before it takes the place of the file, which keeps its
        // permissions; the place is checked once more just before.
        __weak TSDocument *weakSelf = self;
        BOOL (^mayReplace)(NSURL *) = ^BOOL(NSURL *place) {
            NSString *now = TSSpreadCombineFileState(place);
            return (now == chosen || [now isEqualToString:chosen ?: @""]) && ![weakSelf spreadCombineRefusesURL:place];
        };
        BOOL saved = [self writeSpreadCombineResult:model toURL:url mayReplace:mayReplace];
        if (!saved) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = NSLocalizedString(@"The PDF cannot be saved here.", @"Combine Spreads: a place Save As refuses");
            [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
            [alert runModal];
            return;
        }
        [self noteAnnotationSaveToURL:url];
        [[NSDocumentController sharedDocumentController] noteNewRecentDocumentURL:url];
        return;
    }
}

// File › Share of a combined PDF hands on a copy that outlives its window, as the Share item does.
- (void)shareDocumentWithSharingService:(NSSharingService *)sharingService completionHandler:(void (^)(BOOL))completionHandler
{
    NSURL *url = self.fileURL;
    if (url == nil || !self.isSpreadCombineResult) {
        [super shareDocumentWithSharingService:sharingService completionHandler:completionHandler];
        return;
    }
    NSURL *shared = TSSpreadCombineShareableURL(url);
    if (shared == nil || ![sharingService canPerformWithItems:@[shared]]) {
        if (completionHandler)
            completionHandler(NO);
        return;
    }
    [sharingService performWithItems:@[shared]];
    if (completionHandler)
        completionHandler(YES);
}

// Share of a combined PDF hands on a copy of it in a folder of its own, which stays until TeXShop
// quits: the window may close before the file is taken.
NSURL *TSSpreadCombineShareableURL(NSURL *url)
{
    if (!TSSpreadCombineURLIsTemporary(url))
        return url;
    NSURL *folder = TSSpreadCombineNewWorkFolder(NULL);
    if (folder == nil)
        return nil;
    // A copy of its own (a clone on the same volume), not a link: the file shown is left as it is.
    NSURL *shared = [folder URLByAppendingPathComponent:url.lastPathComponent ?: @"PDF.pdf"];
    if (![NSFileManager.defaultManager copyItemAtURL:url toURL:shared error:NULL]) {
        TSSpreadCombineRemoveWorkFolderOfURL(shared);
        return nil;
    }
    return shared;
}

@end
