// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSDocument-AnnotationGuard.m
 *
 * The question asked before an action would lose the unsaved annotations of the Preview's
 * PDF, and the saves of the annotation toolbar (Issue #92). See TSAnnotationGuard.h.
 */

#import "TSDocument.h"
#import "MyPDFKitView.h"
#import "TSAnnotationAutosaver.h"
#import "TSAnnotationTextPopover.h"
#import "TSExternalPDFReload.h"
#import "globals.h"
#import "TSDocument-SpreadCombine.h"
#import "TSSpreadCombineJob.h"
#import "TSHelpCopies.h"
#import <objc/message.h>

// Kept in TSDocument.m.
@interface TSDocument (ExternalPDFState)
- (NSUInteger)externalPDFGeneration;
- (void)setExternalPDFGeneration:(NSUInteger)generation;
- (void)setExternalPDFPendingSignature:(NSString *)signature;
- (NSString *)previewPDFPath;
- (void)setShownPDFSignature:(NSString *)signature;
- (void)setShownPDFChangeTime:(NSString *)changeTime;
- (void)acceptExternalPDFAtPath:(NSString *)path signature:(NSString *)signature changeTime:(NSString *)changeTime
                        document:(PDFDocument *)document;
- (void)prepareExternalPDFContent;
@end

// The question and the save panel, modal for the application.
@interface TSAnnotationGuardPanels : NSObject <TSAnnotationGuardUI>
@end

// A typeset request of a script: whether it has ended, and the PDF whose unsaved annotations kept
// it from starting.
@interface TSScriptTypesetRequest : NSObject
@property BOOL done, reported;
@property (copy) NSString *refusedName;
@end

@implementation TSScriptTypesetRequest
@end

@implementation TSAnnotationGuardPanels

- (TSAnnotationAnswer)askToSaveAnnotationsOf:(NSString *)name cancellable:(BOOL)cancellable
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"Do you want to save the changes you made to the annotations of “%@”?",
                                                                     @"Asked before typesetting, closing or quitting loses changes made to annotations; %@ is the name of the PDF"),
                         name];
    alert.informativeText = NSLocalizedString(@"Your changes will be lost if you don’t save them.",
                                              @"Asked before changes made to annotations are lost");
    NSButton *save = [alert addButtonWithTitle:NSLocalizedString(@"Save…", @"Saves the annotations before they are lost")];
    NSButton *cancel = cancellable ? [alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"Cancel")] : nil;
    NSButton *dontSave = [alert addButtonWithTitle:NSLocalizedString(@"Don't Save", @"Don't Save")];
    save.keyEquivalent = @"\r";
    cancel.keyEquivalent = @"\033";
    dontSave.keyEquivalent = @"d";
    dontSave.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    dontSave.hasDestructiveAction = YES;
    NSModalResponse response = [alert runModal];
    if (response == NSAlertFirstButtonReturn)
        return TSAnnotationAnswerSave;
    if (response == (cancellable ? NSAlertThirdButtonReturn : NSAlertSecondButtonReturn))
        return TSAnnotationAnswerDontSave;
    // Cancel, and any other way the alert ends.
    return TSAnnotationAnswerCancel;
}

- (NSURL *)chooseURLWithName:(NSString *)name inDirectory:(NSURL *)directory
{
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[UTTypePDF];
    panel.nameFieldStringValue = name;
    if (directory)
        panel.directoryURL = directory;
    NSURL *url = [panel runModal] == NSModalResponseOK ? panel.URL : nil;
    [panel orderOut:nil];
    return url;
}

- (void)reportForbiddenURL:(NSURL *)url
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"“%@” is replaced when the document is typeset. Save the annotations with another name.",
                                                                     @"The annotations cannot be saved to the PDF that typesetting writes; %@ is its name"),
                         url.lastPathComponent];
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
    [alert runModal];
}

- (void)reportProtectedURL:(NSURL *)url
{
    if ([TSDocument illustratorProtectsURL:url]) {
        [TSDocument reportIllustratorProtectedURL:url];
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedString(@"The PDF cannot be saved here.", @"Combine Spreads: a place Save As refuses");
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
    [alert runModal];
}

- (void)reportFailureToWriteURL:(NSURL *)url
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"The annotations could not be saved to “%@”.",
                                                                     @"Writing the annotated PDF failed; %@ is the name of the file"),
                         url.lastPathComponent];
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
    [alert runModal];
}

@end

// A PDF with pages, before the one with unsaved annotations is given up for it.
static BOOL TSAnnotationPDFIsReadable(NSString *path)
{
    CGPDFDocumentRef document = path ? CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path]) : NULL;
    if (document == NULL)
        return NO;
    BOOL readable = CGPDFDocumentGetNumberOfPages(document) > 0;
    CGPDFDocumentRelease(document);
    return readable;
}

// Tests put their own answers in place of the panels.
static id<TSAnnotationGuardUI> TSAnnotationGuardUIInUse;

void TSAnnotationGuardUseUI(id<TSAnnotationGuardUI> ui)
{
    TSAnnotationGuardUIInUse = ui;
}

static id<TSAnnotationGuardUI> TSAnnotationGuardUI(void)
{
    if (TSAnnotationGuardUIInUse == nil)
        TSAnnotationGuardUIInUse = [[TSAnnotationGuardPanels alloc] init];
    return TSAnnotationGuardUIInUse;
}


// Passed to NSDocument in place of the caller of canCloseDocumentWithDelegate:...: "Don't Save"
// is taken back when the close does not happen, or when the PDF changed meanwhile.
@interface TSAnnotationCloseReply : NSObject
@property (weak) TSDocument *document;
@property (strong) id delegate;
@property SEL selector;
@property void *contextInfo;
@property TSAnnotationToken token;
@end

@implementation TSAnnotationCloseReply

- (void)document:(NSDocument *)document shouldClose:(BOOL)shouldClose contextInfo:(void *)contextInfo
{
    TSDocument *host = self.document;
    // Annotations changed meanwhile, as while the text was asked to be saved: they are not lost.
    if (shouldClose && host && ![host annotationModelMayBeDiscardedWithToken:self.token]) {
        NSBeep();
        shouldClose = NO;
    }
    if (!shouldClose)
        [host revokeAnnotationDiscardWithToken:self.token];
    if (self.delegate && self.selector)
        ((void (*)(id, SEL, NSDocument *, BOOL, void *))objc_msgSend)(self.delegate, self.selector, document, shouldClose, self.contextInfo);
    CFBridgingRelease((__bridge CFTypeRef)self);
}

@end

// The folder of the last save, while it is there to save in again.
static NSURL *TSAnnotationExistingFolder(NSURL *folder)
{
    BOOL isFolder = NO;
    NSString *path = folder.path;
    return path && [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isFolder] && isFolder &&
        [NSFileManager.defaultManager isWritableFileAtPath:path] && !TSSpreadCombineURLIsTemporary(folder) &&
        !TSSpreadCombineURLIsTemporary([folder URLByAppendingPathComponent:@"PDF.pdf"]) &&
        !TSHelpHoldsURL(folder) ? folder : nil;
}

@implementation TSDocument (AnnotationGuard)

- (PDFDocument *)annotationModel
{
    PDFView *view = self.myPDFKitView;
    return [view isKindOfClass:[MyPDFKitView class]] ? view.document : nil;
}

- (BOOL)annotationPDFUpdatePending
{
    return _annotationPDFUpdatePending;
}

- (void)setAnnotationPDFUpdatePending:(BOOL)pending
{
    _annotationPDFUpdatePending = pending;
}

// The PDF that typesetting writes: saving the annotations over it would lose them at once.
- (NSArray<NSURL *> *)annotationForbiddenURLs
{
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSString *path = [self previewPDFPath];
    if (path && ![self documentIsPDF])
        [urls addObject:[NSURL fileURLWithPath:path]];
    // The private copy the PDF is read from is never written.
    NSURL *clone = TSExternalPDFCloneURL(self.annotationModel);
    if (clone)
        [urls addObject:clone];
    // A combined PDF is a temporary file: it is kept elsewhere, never over the PDFs it was made from.
    NSURL *combined = self.isSpreadCombineResult ? self.fileURL : nil;
    if (combined) {
        [urls addObject:combined];
        [urls addObjectsFromArray:self.spreadCombineOriginFiles];
    }
    return urls;
}

// The folder of the combined PDFs takes no saved PDF: what is there goes when its window closes.
// A combined PDF is not saved over the PDFs it was made from or those of open documents either.
- (BOOL)annotationRefusesURL:(NSURL *)url
{
    if (TSSpreadCombineURLIsTemporary(url) || TSSpreadCombineURLIsTemporary(url.URLByDeletingLastPathComponent))
        return YES;
    // Nothing is added to TeXShop itself, nor to the copies of its PDFs, which are replaced when they differ.
    if (TSHelpHoldsURL(url))
        return YES;
    return self.isSpreadCombineResult && [self spreadCombineRefusesURL:url];
}

- (NSString *)annotationShownName
{
    NSString *path = [self previewPDFPath];
    return path.lastPathComponent ?: self.displayName;
}

- (NSURL *)annotationDefaultDirectory
{
    if (self.isSpreadCombineResult)
        return [self spreadCombineSaveFolder];
    NSString *path = [self previewPDFPath];
    if (path && TSHelpHoldsURL([NSURL fileURLWithPath:path]))
        return [NSFileManager.defaultManager URLForDirectory:NSDocumentDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:NO error:NULL];
    return path ? [NSURL fileURLWithPath:path.stringByDeletingLastPathComponent isDirectory:YES] : nil;
}

- (NSString *)annotationDefaultNameForAllPages:(BOOL)allPages
{
    // A combined PDF is kept under its own name.
    if (self.isSpreadCombineResult)
        return [self annotationShownName];
    return TSAnnotationCopyName([self annotationShownName], allPages, [self annotationDefaultDirectory]);
}

- (void)noteAnnotationSaveToURL:(NSURL *)url
{
    if (_annotationRescueURLs == nil)
        _annotationRescueURLs = [NSMutableArray array];
    BOOL known = NO;
    for (NSURL *other in _annotationRescueURLs)
        if (TSAnnotationSameFile(other, url))
            known = YES;
    if (!known)
        [_annotationRescueURLs addObject:url];
    _annotationSaveURL = url;
    // Only the file saved last is saved to by itself.
    [_annotationAutosaver stop];
    _annotationAutosaver = nil;
    [self noteAnnotationsWrittenToURL:url];
}

// A PDF opened by itself saved over its own file: what was read from the file before is not shown
// over the saved annotations, and the file is not read again, as it holds what is shown.
- (void)noteAnnotationsWrittenToURL:(NSURL *)url
{
    NSString *path = [self previewPDFPath];
    if ([self documentIsPDF] && path && TSAnnotationSameFile(url, [NSURL fileURLWithPath:path])) {
        self.externalPDFGeneration = self.externalPDFGeneration + 1;
        self.externalPDFPendingSignature = nil;
        NSString *changeTime = nil;
        NSString *signature = TSExternalPDFState(path, &changeTime);
        self.shownPDFSignature = signature;
        self.shownPDFChangeTime = changeTime;
        // No document: its private copy is the file as it was before.
        [self acceptExternalPDFAtPath:path signature:signature changeTime:changeTime document:nil];
    }
}

#pragma mark Saving by itself (Issue #123)

// All the pages of the PDF were saved to this file: changes made from now on are saved to it by themselves.
- (void)startAnnotationAutosaveOfModel:(PDFDocument *)model toURL:(NSURL *)url
{
    [_annotationAutosaver stop];
    _annotationAutosaver = nil;
    if (model == nil || model != self.annotationModel)
        return;
    TSAnnotationAutosaver *autosaver = [[TSAnnotationAutosaver alloc] initWithModel:model url:url delay:3];
    __weak TSDocument *weakSelf = self;
    __weak PDFDocument *weakModel = model;
    autosaver.isEditing = ^BOOL {
        TSDocument *document = weakSelf;
        // The mouse may be up before the drag of an annotation has ended, which gives it its date.
        return NSEvent.pressedMouseButtons != 0 || [document annotationTextPending]
            || [document.myPDFKitView annotationDragUnderway] || [document.myPDFKitView2 annotationDragUnderway];
    };
    autosaver.mayReplace = ^BOOL(NSURL *place) { return [weakSelf annotationsOfModel:weakModel mayBeSavedByThemselvesToURL:place]; };
    autosaver.didSave = ^(NSURL *place) { [weakSelf noteAnnotationsWrittenToURL:place]; };
    _annotationAutosaver = autosaver;
}

- (BOOL)annotationsOfModel:(PDFDocument *)model mayBeSavedByThemselvesToURL:(NSURL *)url
{
    // Another PDF is shown, as after typesetting.
    if (model == nil || model != self.annotationModel)
        return NO;
    if ([TSDocument illustratorProtectsURL:url] || [self annotationRefusesURL:url])
        return NO;
    for (NSURL *other in [self annotationForbiddenURLs])
        if (TSAnnotationSameFile(url, other))
            return NO;
    return YES;
}

- (void)checkAnnotationAutosaveFile
{
    [_annotationAutosaver checkFile];
}

- (void)endAnnotationAutosaveOfEarlierPDF
{
    if (_annotationAutosaver == nil || _annotationAutosaver.model == self.annotationModel)
        return;
    [_annotationAutosaver stop];
    _annotationAutosaver = nil;
}

// Before an action that needs the annotations saved and asks nothing.
- (void)autosaveAnnotationsNow
{
    [self endAnnotationAutosaveOfEarlierPDF];
    if (_annotationAutosaver == nil || _annotationAutosaver.stopped || TSAnnotationIsBusy(self.annotationModel))
        return;
    [self annotationsWillBeSaved];
    [_annotationAutosaver saveNow];
}

- (TSAnnotationGuardResult)guardAnnotationsWithToken:(TSAnnotationToken)token interactive:(BOOL)interactive
{
    return [self guardAnnotationsWithToken:token interactive:interactive cancellable:YES];
}

- (TSAnnotationGuardResult)guardAnnotationsWithToken:(TSAnnotationToken)token interactive:(BOOL)interactive cancellable:(BOOL)cancellable
{
    PDFDocument *model = self.annotationModel;
    if (model == nil)
        return TSAnnotationGuardContinue;
    if (TSAnnotationIsBusy(model)) {
        if (interactive)
            NSBeep();
        return TSAnnotationGuardRefused;
    }
    // The text being edited goes into its annotation first: it is kept whatever is chosen.
    [self annotationsWillBeSaved];
    // Nothing is asked about annotations that are saved by themselves. Those just let go stay unsaved.
    [self endAnnotationAutosaveOfEarlierPDF];
    if (!TSAnnotationIsDirty(model) || !TSAnnotationMayDiscard(model, token))
        [_annotationAutosaver saveNow];
    TSAnnotationSaveTarget *target = [[TSAnnotationSaveTarget alloc] init];
    target.shownName = [self annotationShownName];
    target.fileName = _annotationSaveURL.lastPathComponent ?: [self annotationDefaultNameForAllPages:YES];
    target.directory = TSAnnotationExistingFolder(_annotationSaveURL.URLByDeletingLastPathComponent) ?: [self annotationDefaultDirectory];
    target.forbiddenURLs = [self annotationForbiddenURLs];
    __weak TSDocument *weakSelf = self;
    target.isProtected = ^BOOL(NSURL *url) { return [TSDocument illustratorProtectsURL:url] || [weakSelf annotationRefusesURL:url]; };
    target.cancellable = cancellable;
    TSAnnotationGuardResult result = TSAnnotationGuardRun(model, token, interactive, target, TSAnnotationGuardUI());
    if (target.savedURL) {
        [self noteAnnotationSaveToURL:target.savedURL];
        [self startAnnotationAutosaveOfModel:model toURL:target.savedURL];
    }
    return result;
}

- (BOOL)annotationModelMayBeDiscardedWithToken:(TSAnnotationToken)token
{
    PDFDocument *model = self.annotationModel;
    [_annotationAutosaver checkFile];
    return !TSAnnotationIsBusy(model) && TSAnnotationMayDiscard(model, token) && ![self annotationTextPending];
}

- (BOOL)annotationsUnsaved
{
    [_annotationAutosaver checkFile];
    return TSAnnotationIsDirty(self.annotationModel) || [self annotationTextPending];
}

- (void)revokeAnnotationDiscardWithToken:(TSAnnotationToken)token
{
    TSAnnotationRevokeDiscard(self.annotationModel, token);
}

- (void)saveAnnotationsOfModel:(PDFDocument *)model output:(PDFDocument *)output allPages:(BOOL)allPages
{
    id<TSAnnotationGuardUI> ui = TSAnnotationGuardUI();
    NSURL *last = allPages ? _annotationSaveURL : _annotationExportURL;
    NSString *name = last.lastPathComponent ?: [self annotationDefaultNameForAllPages:allPages];
    NSURL *directory = TSAnnotationExistingFolder(last.URLByDeletingLastPathComponent) ?: [self annotationDefaultDirectory];
    NSArray<NSURL *> *forbidden = [self annotationForbiddenURLs];
    TSAnnotationSetBusy(model, YES);
    @try {
        for (;;) {
            NSURL *url = [ui chooseURLWithName:name inDirectory:directory];
            if (url == nil)
                return;
            name = url.lastPathComponent;
            directory = url.URLByDeletingLastPathComponent;
            // The originals of the Illustrator files shown, as they are now.
            if ([TSDocument illustratorProtectsURL:url] || [self annotationRefusesURL:url]) {
                if ([ui respondsToSelector:@selector(reportProtectedURL:)])
                    [ui reportProtectedURL:url];
                else
                    [ui reportForbiddenURL:url];
                continue;
            }
            BOOL refused = NO;
            for (NSURL *other in forbidden)
                if (TSAnnotationSameFile(url, other))
                    refused = YES;
            if (refused) {
                [ui reportForbiddenURL:url];
                continue;
            }
            // The pages with annotations are an export: the PDF stays unsaved.
            __weak TSDocument *weakSelf = self;
            BOOL (^mayReplace)(NSURL *) = ^BOOL(NSURL *place) {
                if ([TSDocument illustratorProtectsURL:place] || [weakSelf annotationRefusesURL:place])
                    return NO;
                for (NSURL *other in forbidden)
                    if (TSAnnotationSameFile(place, other))
                        return NO;
                return YES;
            };
            BOOL written = allPages ? TSAnnotationWriteAllPages(model, url, mayReplace) : TSAnnotationWriteVerified(output, url, mayReplace);
            if (!written) {
                [ui reportFailureToWriteURL:url];
                return;
            }
            if (allPages) {
                [self noteAnnotationSaveToURL:url];
                [self startAnnotationAutosaveOfModel:model toURL:url];
            } else
                _annotationExportURL = url;
            return;
        }
    }
    @finally {
        TSAnnotationSetBusy(model, NO);
    }
}

+ (NSArray<NSURL *> *)annotationProtectedFiles
{
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSDocument *document in [[NSDocumentController sharedDocumentController] documents])
        if ([document isKindOfClass:[TSDocument class]] && ((TSDocument *)document)->_annotationRescueURLs)
            [files addObjectsFromArray:((TSDocument *)document)->_annotationRescueURLs];
    return files;
}

- (void)annotationGuardedCloseWithDelegate:(id)delegate shouldCloseSelector:(SEL)shouldCloseSelector
                               contextInfo:(void *)contextInfo
                                     token:(TSAnnotationToken)token
                               interactive:(BOOL)interactive
                                     ahead:(void (^)(id delegate, SEL selector, void *contextInfo))ahead
{
    if (!TSAnnotationGuardGoesOn([self guardAnnotationsWithToken:token interactive:interactive])) {
        if (delegate && shouldCloseSelector)
            ((void (*)(id, SEL, NSDocument *, BOOL, void *))objc_msgSend)(delegate, shouldCloseSelector, self, NO, contextInfo);
        return;
    }
    TSAnnotationCloseReply *reply = [[TSAnnotationCloseReply alloc] init];
    reply.document = self;
    reply.delegate = delegate;
    reply.selector = shouldCloseSelector;
    reply.contextInfo = contextInfo;
    reply.token = token;
    // Kept until NSDocument answers.
    CFBridgingRetain(reply);
    ahead(reply, @selector(document:shouldClose:contextInfo:), NULL);
}

#pragma mark AppleScript

// Whether a script command may show the question: not when its sender said it may not
// interact. Commands sent within TeXShop (macros) carry no level and may.
static BOOL TSAnnotationScriptMayInteract(NSScriptCommand *command)
{
    NSAppleEventDescriptor *level = [command.appleEvent attributeDescriptorForKeyword:keyInteractLevelAttr];
    if (level == nil)
        return YES;
    return (level.int32Value & 0x30) != kAENeverInteract;
}

- (void)refuseScriptCommandForAnnotations:(NSScriptCommand *)command
{
    command.scriptErrorNumber = errAEEventFailed;
    command.scriptErrorString = [NSString stringWithFormat:NSLocalizedString(@"The annotations of “%@” are not saved.",
                                                                             @"A script asked for an action that would lose unsaved annotations; %@ is the name of the PDF"),
                                 [self annotationShownName]];
}

- (BOOL)annotationScriptCommand:(NSScriptCommand *)command mayTypesetWithEngine:(NSInteger)engine
{
    BOOL interactive = TSAnnotationScriptMayInteract(command);
    PDFDocument *model = self.annotationModel;
    if (!interactive)
        [self autosaveAnnotationsNow];
    if ([self typesetMayReplacePreviewWithEngine:engine]
        && (TSAnnotationIsBusy(model) || (!interactive && [self annotationsUnsaved]))) {
        [self refuseScriptCommandForAnnotations:command];
        return NO;
    }
    _typesetMayAskNext = interactive;
    // A new request: taskdone answers for it alone.
    _scriptRequest = [[TSScriptTypesetRequest alloc] init];
    _scriptRequestNext = _scriptRequest;
    return YES;
}

- (void)refreshPDFForScriptCommand:(NSScriptCommand *)command front:(BOOL)front
{
    BOOL interactive = TSAnnotationScriptMayInteract(command);
    PDFDocument *model = self.annotationModel;
    if (!interactive)
        [self autosaveAnnotationsNow];
    if (TSAnnotationIsBusy(model) || (!interactive && TSAnnotationIsDirty(model))) {
        [self refuseScriptCommandForAnnotations:command];
        return;
    }
    if (TSAnnotationEditingLockOwner(model) != TSAnnotationTokenNone) {
        [self refuseScriptCommandForAnnotations:command];
        return;
    }
    // Not read because the annotations were kept: the script is told.
    if (![self refreshPDFAndBringFront:front interactive:interactive]) {
        // An Illustrator file shown as a PDF that is missing or cannot be read is told so, whatever its
        // annotations: they did not keep it from being read.
        NSInteger failure = [self illustratorRefreshError];
        if (failure != 0) {
            command.scriptErrorNumber = failure;
            command.scriptErrorString = [NSString stringWithFormat: failure == fnfErr
                ? NSLocalizedString(@"“%@” is not found.", @"A script asked to read again an Illustrator file shown as a PDF that is missing; %@ is its name")
                : NSLocalizedString(@"The PDF content of “%@” cannot be read.", @"An Illustrator file that begins as a PDF but cannot be read as one; %@ is its name"),
                self.fileURL.lastPathComponent ?: @""];
        } else if ([self annotationsUnsaved])
            [self refuseScriptCommandForAnnotations:command];
    }
}

- (void)readPendingAnnotatedPDF
{
    if (_annotationPDFUpdatePending)
        [self refreshPDFAndBringFront:NO interactive:YES orderWindow:![self useFullSplitWindow]];
}

// close saving no: the script lets the annotations go. Otherwise they are asked about.
- (id)handleCloseScriptCommand:(NSCloseCommand *)command
{
    PDFDocument *model = self.annotationModel;
    if (TSAnnotationIsBusy(model)) {
        [self refuseScriptCommandForAnnotations:command];
        return nil;
    }
    if (command.saveOptions == NSSaveOptionsNo) {
        [_annotationAutosaver stop];
        if (TSAnnotationIsDirty(model))
            TSAnnotationApproveDiscard(model, TSAnnotationTokenClose);
    } else if (!TSAnnotationGuardGoesOn([self guardAnnotationsWithToken:TSAnnotationTokenClose
                                                            interactive:TSAnnotationScriptMayInteract(command)])) {
        [self refuseScriptCommandForAnnotations:command];
        return nil;
    }
    return [super handleCloseScriptCommand:command];
}

#pragma mark Typesetting

// A root file typesets for the file that asked: what was asked goes along with the request.
- (void)takeTypesetRequestOptionsFrom:(TSDocument *)document
{
    _trashAUXForNextRequest = document->_trashAUXRequest != 0;
    _trashAUXNextPDF = document->_trashAUXPDF;
    _typesetMayAskNext = document->_typesetMayAsk;
    document->_trashAUXRequest = 0;
    // A script's request goes along: it ends with the run of this root file.
    _scriptRequestNext = document->_scriptRequestRun;
    document->_scriptRequestRun = nil;
}

- (id)answerTaskDoneCommand:(NSScriptCommand *)command
{
    TSScriptTypesetRequest *request = _scriptRequest;
    if (request == nil)
        return @(taskDone);
    // A request that did not start because of unsaved annotations ends with an error, once.
    if (request.done && request.refusedName != nil && !request.reported) {
        request.reported = YES;
        command.scriptErrorNumber = errAEEventFailed;
        command.scriptErrorString = [NSString stringWithFormat:NSLocalizedString(@"The annotations of “%@” are not saved.",
                                                                                 @"A script asked for an action that would lose unsaved annotations; %@ is the name of the PDF"),
                                     request.refusedName];
    }
    return @(request.done);
}

- (TSScriptTypesetRequest *)takeNextScriptTypesetRequest
{
    TSScriptTypesetRequest *request = _scriptRequestNext;
    _scriptRequestNext = nil;
    return request;
}

- (void)endScriptTypesetRequest:(TSScriptTypesetRequest *)request
{
    request.done = YES;
}

- (void)beginScriptTypesetRun:(TSScriptTypesetRequest *)request
{
    _scriptRequestRun = request;
}

- (void)endScriptTypesetRunRefusedForAnnotations:(BOOL)refused
{
    TSScriptTypesetRequest *request = _scriptRequestRun;
    _scriptRequestRun = nil;
    if (refused)
        request.refusedName = [self annotationShownName];
    request.done = YES;
}

// BibTeX and MakeIndex leave the PDF alone; every other engine may write it.
- (BOOL)typesetMayReplacePreviewWithEngine:(NSInteger)engine
{
    return engine != BibtexEngine && engine != IndexEngine;
}

// Asks before the PDF is replaced, keeps it from being edited until the run ends, then trashes
// the files Trash Aux & Typeset asked for. NO: the request goes no further.
- (BOOL)annotationsLetTypesetStart
{
    NSInteger engine = useTempEngine ? tempEngine : whichEngine;
    BOOL trash = _trashAUXRequest != 0;
    _trashAUXRequest = 0;
    TSAnnotationToken token = TSAnnotationTokenForTypeset(typesetRequest);
    PDFDocument *model = self.annotationModel;
    BOOL locked = NO;
    if (model && [self typesetMayReplacePreviewWithEngine:engine]) {
        // Nothing can be typed into a text that could not be put in until the run ends.
        [self keepAndCloseAnnotationText];
        if (!TSAnnotationGuardGoesOn([self guardAnnotationsWithToken:token interactive:_typesetMayAsk]))
            return NO;
        TSAnnotationLockEditing(model, token);
        locked = YES;
    }
    if (trash) {
        _trashAUXPDFOverride = _trashAUXPDF ? 1 : 0;
        BOOL trashed = [self trashAUXFilesAggressively:NO];
        _trashAUXPDFOverride = -1;
        if (!trashed) {
            if (locked) {
                TSAnnotationUnlockEditing(model, token);
                TSAnnotationRevokeDiscard(model, token);
            }
            return NO;
        }
    }
    return YES;
}

// The run ended: whether its PDF is shown. A PDF that may not be discarded stays, and the new
// one is shown after the next question (Command-1, or the next typeset run).
- (BOOL)keepAnnotatedPDFAfterTypesetAtPath:(NSString *)path
{
    PDFDocument *model = self.annotationModel;
    [_annotationAutosaver checkFile];
    if (!TSAnnotationIsBusy(model) && TSAnnotationMayDiscard(model, TSAnnotationTokenForTypeset(typesetRequest))
        && (!TSAnnotationIsDirty(model) || TSAnnotationPDFIsReadable(path))) {
        _annotationPDFUpdatePending = NO;
        return NO;
    }
    // Unsaved annotations are not given up for a PDF that cannot be shown.
    _annotationPDFUpdatePending = YES;
    return YES;
}

- (void)endTypesetAnnotationLock
{
    PDFDocument *model = self.annotationModel;
    TSAnnotationToken owner = TSAnnotationEditingLockOwner(model);
    if (owner >= TSAnnotationTokenForTypeset(0)) {
        TSAnnotationUnlockEditing(model, owner);
        TSAnnotationRevokeDiscard(model, owner);
    }
}

@end
