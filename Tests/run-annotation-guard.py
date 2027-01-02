#!/usr/bin/env python3
"""The question asked before unsaved annotations are lost (Issue #92), with production code and
nothing on screen.

Compiles the production TSAnnotationGuard.m and the document's save methods (from
TSDocument-AnnotationGuard.m, verbatim, in a stand-in document) with a scripted user in place of the
alert and the save panel, and real PDFs and files in a private folder. Checks:
- the state of a PDF: unsaved after an edit, saved after all its pages were written; a save that
  started earlier does not take back a later one;
- "Don't Save" lets only the action it was given for discard the PDF, only until the PDF changes,
  and can be taken back by that action only; nothing is discarded while the question is up;
- a typeset run's lock: only its owner unlocks it;
- the question: Save, Don't Save, Cancel; the save panel cancelled; a file typesetting replaces
  refused and the panel shown again; a write that fails; an edit made while the panel was up; an
  action that cannot be cancelled (no Cancel, asked again until saved or let go); no one
  to ask; a question already up; a saved PDF, which asks nothing;
- the document: the text being edited goes in first; the PDF beside a source cannot be chosen, a PDF
  opened by itself may be saved over its own file; the names proposed; the pages with annotations
  are an export, which leaves the PDF unsaved; the files saved to are remembered;
- Trash Aux: files the annotations were saved to, and folders that hold them, stay, also through
  a symbolic link or another case; nothing is trashed when such a file cannot be identified or
  looked at (a folder that cannot be read).
- after typesetting: only a PDF that can be shown replaces unsaved annotations, and only with the
  Don't Save of that run; the end of a run unlocks only its own lock and takes its Don't Save back;
- reading the PDF again (production refreshPDFAndBringFront:interactive:orderWindow:): not while a
  run will replace it, nothing asked then; otherwise only after asking, and the answer is used up;
- text typed in the popover and not yet put in keeps the PDF from being discarded;
- SyncTeX follows a PDF read again (not for a PDF opened by itself);
- saved to a file once, a PDF is saved to it by itself (TSAnnotationAutosaver.m; see
  run-annotation-autosave.py): before an action and before a script nothing is asked; not over a PDF
  typesetting writes, not another PDF shown since, not to a file saved to before the last one, and not
  the pages with annotations; its own file saved over is not read again;
- taskdone of a script's request, per request: the request goes with a chapter's run to its root
  file and ends with that run; one refused because of unsaved annotations ends with an error, once,
  to the file asked only; other chapters, the root's own requests and later runs do not change it.

--mutations breaks each rule in turn; every mutation must make the test fail.
"""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import subprocess, sys, tempfile
from production_fragments import method, verify_embedded
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
guard = (root / 'Sources/Preview/TSAnnotationGuard.m').read_text(encoding='utf-8')
category = (root / 'Sources/Document/TSDocument-AnnotationGuard.m').read_text(encoding='utf-8')
names = ['static NSURL *TSAnnotationExistingFolder(NSURL *folder)', '- (NSArray<NSURL *> *)annotationForbiddenURLs', '- (NSString *)annotationShownName',
         '- (NSURL *)annotationDefaultDirectory', '- (NSString *)annotationDefaultNameForAllPages:',
         '- (void)noteAnnotationSaveToURL:', '- (TSAnnotationGuardResult)guardAnnotationsWithToken:(TSAnnotationToken)token interactive:(BOOL)interactive\n{',
         '- (TSAnnotationGuardResult)guardAnnotationsWithToken:(TSAnnotationToken)token interactive:(BOOL)interactive cancellable:',
         '- (BOOL)annotationModelMayBeDiscardedWithToken:', '- (void)revokeAnnotationDiscardWithToken:',
         '- (void)saveAnnotationsOfModel:']
names += ['- (BOOL)annotationRefusesURL:']
# Saving by itself (Issue #123).
names += ['- (void)noteAnnotationsWrittenToURL:', '- (void)startAnnotationAutosaveOfModel:', '- (void)endAnnotationAutosaveOfEarlierPDF', '- (BOOL)annotationsOfModel:', '- (void)autosaveAnnotationsNow']
names += ['- (BOOL)keepAnnotatedPDFAfterTypesetAtPath:', '- (void)endTypesetAnnotationLock']
# refreshpdf of a script, also for an Illustrator file shown as a PDF.
names += ['- (BOOL)annotationsUnsaved', 'static BOOL TSAnnotationScriptMayInteract(NSScriptCommand *command)', '- (void)refuseScriptCommandForAnnotations:',
          '- (void)refreshPDFForScriptCommand:']
methods = [method(category, n) for n in names]
fragments = [(n, category, m) for n, m in zip(names, methods)]
# Whether a PDF typesetting wrote can be shown, and reading the PDF again (Issue #92, second audit).
readable = method(category, 'static BOOL TSAnnotationPDFIsReadable(NSString *path)')
document_source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='utf-8')
refresh = method(document_source, '- (BOOL)refreshPDFAndBringFront:(BOOL)front interactive:(BOOL)interactive orderWindow:(BOOL)orderWindow')
fragments += [('TSAnnotationPDFIsReadable', category, readable), ('refreshPDFAndBringFront:interactive:orderWindow:', document_source, refresh)]
refresh_wrapper = method(document_source, '- (BOOL)refreshPDFAndBringFront:(BOOL)front interactive:(BOOL)interactive\n{')
fragments += [('refreshPDFAndBringFront:interactive:', document_source, refresh_wrapper)]
methods += [refresh, refresh_wrapper]
# taskdone of a script's typeset request, also when a root file typesets for the file asked.
script_names = ['- (void)takeTypesetRequestOptionsFrom:', '- (id)answerTaskDoneCommand:', '- (TSScriptTypesetRequest *)takeNextScriptTypesetRequest',
                '- (void)endScriptTypesetRequest:', '- (void)beginScriptTypesetRun:', '- (void)endScriptTypesetRunRefusedForAnnotations:']
script_methods = [method(category, n) for n in script_names]
fragments += [(n, category, m) for n, m in zip(script_names, script_methods)]
methods += script_methods
request_class = category[category.index('@interface TSScriptTypesetRequest : NSObject'):]
request_class = request_class[:request_class.index('@implementation TSScriptTypesetRequest\n@end\n') + len('@implementation TSScriptTypesetRequest\n@end\n')]
fragments += [('TSScriptTypesetRequest', category, request_class)]
jobs_source = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='utf-8')
lets = category[category.index('- (BOOL)annotationsLetTypesetStart'):]
lets = lets[:lets.index('\n}\n')]
assert 0 <= lets.find('[self keepAndCloseAnnotationText];') < lets.index('guardAnnotationsWithToken:') < lets.index('TSAnnotationLockEditing('), \
    'the text being written is put in and its window closed before typesetting asks about the annotations and locks them'
start = jobs_source.index('    if (! [self annotationsLetTypesetStart]) {')
refused = jobs_source[start:jobs_source.index('        return;\n    }\n', start) + len('        return;\n    }\n')]
fragments += [('completeSaveFinished: the start refused', jobs_source, refused)]
methods += ['- (void)typesetStartsUnlessRefused\n{\n' + refused + '}\n']

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#include <sys/stat.h>
#import "TestAppKitIsolation.h"
#import "TSAnnotationGuard.h"
#import "TSAnnotationAutosaver.h"
static int failures;
#define CHECK(c, m) do { if (!(c)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, m); failures++; } } while (0)

// The user, scripted: the answers to the question and the files chosen in the save panel, in order.
@interface User : NSObject <TSAnnotationGuardUI>
@property NSMutableArray *answers, *choices;
@property NSMutableArray<NSString *> *log;
@property NSUInteger asked, panels, forbidden, failed;
@property BOOL lastCancellable;
@property (copy) NSString *lastName;
@property (copy) NSURL *lastDirectory;
@property (copy) void (^duringPanel)(void);
@end
@implementation User
- (instancetype)init { if ((self = [super init])) { _answers = [NSMutableArray array]; _choices = [NSMutableArray array]; _log = [NSMutableArray array]; } return self; }
- (TSAnnotationAnswer)askToSaveAnnotationsOf:(NSString *)name cancellable:(BOOL)cancellable
{
    self.asked++; self.lastCancellable = cancellable; [self.log addObject:@"asked"];
    NSNumber *a = self.answers.firstObject; if (a) [self.answers removeObjectAtIndex:0];
    return a ? (TSAnnotationAnswer)a.integerValue : TSAnnotationAnswerCancel;
}
- (NSURL *)chooseURLWithName:(NSString *)name inDirectory:(NSURL *)directory
{
    self.panels++; self.lastName = name; self.lastDirectory = directory;
    if (self.duringPanel) { self.duringPanel(); self.duringPanel = nil; }
    id c = self.choices.firstObject; if (c) [self.choices removeObjectAtIndex:0];
    return [c isKindOfClass:[NSURL class]] ? c : nil;
}
- (void)reportForbiddenURL:(NSURL *)url { self.forbidden++; }
- (void)reportFailureToWriteURL:(NSURL *)url { self.failed++; }
@end
static User *user;
static id<TSAnnotationGuardUI> TSAnnotationGuardUI(void) { return user; }
static NSURL *cloneURL;
static NSURL *TSExternalPDFCloneURL(PDFDocument *model) { return cloneURL; }
static NSString *TSExternalPDFState(NSString *path, NSString **changeTime) { *changeTime = @"c"; return [@"state of " stringByAppendingString:path.lastPathComponent]; }

// The document, reduced to what the save methods use.
READABLE
// The Preview, for reading the PDF again: what it was asked to show is recorded, nothing is on screen.
@interface Part : NSObject
@property (copy) NSString *shownPath;
@property PDFDocument *document;
@property BOOL annotationDragUnderway;
@end
@implementation Part
- (void)reShowWithPath:(NSString *)path { self.shownPath = path; }
- (void)reShowWithDocument:(PDFDocument *)document { self.document = document; }
- (void)prepareSecond {}
- (void)reShowForSecond {}
@end
@interface PreviewWindow : NSObject
@property BOOL windowIsSplit;
@property (getter=isVisible) BOOL visible;
@end
@implementation PreviewWindow
- (void)setRepresentedFilename:(NSString *)name {}
- (void)makeKeyAndOrderFront:(id)sender { abort(); }
@end
enum { isTeX = 1, isPDF = 2 };
REQUESTCLASS
// A script command: only its error is looked at.
@interface Command : NSObject
@property NSInteger scriptErrorNumber;
@property (copy) NSString *scriptErrorString;
@property NSAppleEventDescriptor *appleEvent;
@end
@implementation Command
@end
// Preview > Open Combined Spreads (#81): no combined PDFs in this test.
static inline BOOL TSSpreadCombineURLIsTemporary(NSURL *url) { (void)url; return NO; }
static inline void TSSpreadCombineRemoveWorkFolderOfURL(NSURL *url) { (void)url; }
// The PDFs of the Help menu (#130) are tested by run-help-copies.py.
static BOOL TSHelpHoldsURL(NSURL *url) { (void)url; return NO; }
@interface TSDocument : NSObject {
@public
    NSMutableArray<NSURL *> *_annotationRescueURLs;
    NSURL *_annotationSaveURL, *_annotationExportURL;
    TSAnnotationAutosaver *_annotationAutosaver;
    NSUInteger digests;
    BOOL nothingTyped;
    NSUInteger typesetRequest;
    BOOL _annotationPDFUpdatePending, _pdfRefreshTryAgain, PDFfromKit, _externalEditor, _illustratorPreview;
    NSInteger _illustratorRefreshError;
@public PDFDocument *_illustratorRead;
    NSUInteger _illustratorNoted;
    BOOL taskDone, useTempEngine, fromMenu, startRefused;
    BOOL _trashAUXForNextRequest, _trashAUXNextPDF, _trashAUXPDF, _typesetMayAskNext, _typesetMayAsk;
    NSUInteger _trashAUXRequest;
    TSScriptTypesetRequest *_scriptRequest, *_scriptRequestNext, *_scriptRequestRun;
}
@property NSInteger documentType;
@property BOOL useOldSyncParser, useConTeXtSyncParser;
@property NSUInteger syncScans;
@property BOOL annotationPDFUpdatePending;
@property Part *myPDFKitView, *myPDFKitView2;
@property PreviewWindow *pdfKitWindow;
@property PDFDocument *annotationModel;
@property (copy) NSString *pdfPath, *displayName;
@property BOOL isPDF, textPending;
@property NSUInteger externalPDFGeneration, commits;
@property (copy) NSString *externalPDFPendingSignature, *shownPDFSignature, *shownPDFChangeTime, *accepted;
@end
@interface TSDocument (SpreadCombineStubs)
@property (nonatomic, readonly) BOOL isSpreadCombineResult;
@property (nonatomic, copy) NSArray<NSURL *> *spreadCombineOriginFiles;
- (NSURL *)spreadCombineSaveFolder;
- (BOOL)spreadCombineRefusesURL:(NSURL *)url;
- (BOOL)annotationRefusesURL:(NSURL *)url;
- (void)cancelSpreadCombineJob;
@end

@implementation TSDocument
- (BOOL)isSpreadCombineResult { return NO; }
- (NSArray<NSURL *> *)spreadCombineOriginFiles { return @[]; }
- (void)setSpreadCombineOriginFiles:(NSArray<NSURL *> *)files { (void)files; }
- (NSURL *)spreadCombineSaveFolder { return nil; }
- (BOOL)spreadCombineRefusesURL:(NSURL *)url { (void)url; return NO; }
- (void)cancelSpreadCombineJob {}
- (NSString *)previewPDFPath { return self.pdfPath; }
- (void)acceptExternalPDFAtPath:(NSString *)path signature:(NSString *)signature changeTime:(NSString *)changeTime document:(PDFDocument *)document
{ if (document) abort(); self.accepted = signature; digests++; }
- (BOOL)documentIsPDF { return self.isPDF; }
- (BOOL)annotationTextPending { return self.textPending; }
- (void)showPreviewTitleForPath:(NSString *)path {}
- (void)allocateSyncScanner { self.syncScans++; }
- (void)allocateSyncScannerOld { self.syncScans += 100; }
- (BOOL)annotationsLetTypesetStart { return !startRefused; }
- (void)fillLogWindowIfVisible {}
// Illustrator files shown as PDFs are tested by run-illustrator-preview.py.
- (PDFDocument *)readIllustratorPDFAtPath:(NSString *)path signature:(NSString **)signature changeTime:(NSString **)changeTime
{ if (!_illustratorPreview) abort(); *signature = @"s"; *changeTime = @"c"; return _illustratorRead; }
- (void)notePDFLoadedAtPath:(NSString *)path signature:(NSString *)signature changeTime:(NSString *)changeTime { if (!_illustratorPreview) abort(); _illustratorNoted++; }
- (NSInteger)illustratorRefreshError { return _illustratorRefreshError; }
- (void)setIllustratorRefreshError:(NSInteger)error { _illustratorRefreshError = error; }
- (NSURL *)fileURL { return [NSURL fileURLWithPath:self.pdfPath]; }
+ (BOOL)illustratorProtectsURL:(NSURL *)url { return NO; }
- (BOOL)isIllustratorPreview { return _illustratorPreview; }
- (void)keepAndCloseAnnotationText { [user.log addObject:@"text closed"]; }
- (void)annotationsWillBeSaved { self.commits++; [user.log addObject:@"committed"]; if (self.annotationModel && !nothingTyped) TSAnnotationNoteEdit(self.annotationModel); }
METHODS
@end

static PDFDocument *MakePDF(void)
{
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 200, 200);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    for (int i = 0; i < 2; i++) { CGPDFContextBeginPage(context, NULL); CGPDFContextEndPage(context); }
    CGPDFContextClose(context); CGContextRelease(context); CGDataConsumerRelease(consumer);
    return [[PDFDocument alloc] initWithData:data];
}
static NSURL *folder;
static NSURL *In(NSString *path) { return [folder URLByAppendingPathComponent:path]; }
static void Touch(NSURL *url) {
    [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [[NSData data] writeToURL:url atomically:NO];
}
static BOOL Exists(NSURL *url) { return [NSFileManager.defaultManager fileExistsAtPath:url.path]; }

static void TestState(void)
{
    PDFDocument *m = MakePDF();
    CHECK(!TSAnnotationIsDirty(m) && TSAnnotationMayDiscard(m, TSAnnotationTokenNone), "a PDF nobody edited is saved");
    TSAnnotationNoteEdit(m);
    CHECK(TSAnnotationIsDirty(m), "an edit makes the PDF unsaved");
    CHECK(!TSAnnotationMayDiscard(m, TSAnnotationTokenClose) && !TSAnnotationMayDiscard(m, TSAnnotationTokenNone), "an unsaved PDF may not be discarded");
    NSUInteger early = TSAnnotationEditGeneration(m);
    TSAnnotationNoteEdit(m);
    TSAnnotationNoteFullSave(m, TSAnnotationEditGeneration(m));
    CHECK(!TSAnnotationIsDirty(m), "writing all pages saves the PDF");
    TSAnnotationNoteFullSave(m, early);
    CHECK(!TSAnnotationIsDirty(m), "a save that started earlier does not take back a later one");

    TSAnnotationNoteEdit(m);
    TSAnnotationApproveDiscard(m, TSAnnotationTokenClose);
    CHECK(TSAnnotationMayDiscard(m, TSAnnotationTokenClose), "Don't Save lets its action discard the PDF");
    CHECK(!TSAnnotationMayDiscard(m, TSAnnotationTokenQuit) && !TSAnnotationMayDiscard(m, TSAnnotationTokenForTypeset(1)), "only that action");
    CHECK(TSAnnotationIsDirty(m), "Don't Save leaves the PDF unsaved until it is discarded");
    TSAnnotationRevokeDiscard(m, TSAnnotationTokenQuit);
    CHECK(TSAnnotationMayDiscard(m, TSAnnotationTokenClose), "another action cannot take it back");
    TSAnnotationRevokeDiscard(m, TSAnnotationTokenClose);
    CHECK(!TSAnnotationMayDiscard(m, TSAnnotationTokenClose), "the action that stops takes it back");
    TSAnnotationApproveDiscard(m, TSAnnotationTokenClose);
    TSAnnotationNoteEdit(m);
    CHECK(!TSAnnotationMayDiscard(m, TSAnnotationTokenClose), "an edit after Don't Save is not let go");
    TSAnnotationApproveDiscard(m, TSAnnotationTokenNone);
    CHECK(!TSAnnotationMayDiscard(m, TSAnnotationTokenNone), "a reload nobody asked for never discards an unsaved PDF");

    TSAnnotationToken run = TSAnnotationTokenForTypeset(7), other = TSAnnotationTokenForTypeset(8);
    CHECK(run != other && run != TSAnnotationTokenClose && run != TSAnnotationTokenQuit && run != TSAnnotationTokenRefresh, "every run has its own token");
    TSAnnotationLockEditing(m, run);
    CHECK(!TSAnnotationEditingAllowed(m), "a run that will replace the PDF locks it");
    TSAnnotationUnlockEditing(m, other);
    CHECK(!TSAnnotationEditingAllowed(m) && TSAnnotationEditingLockOwner(m) == run, "another run does not unlock it");
    TSAnnotationUnlockEditing(m, run);
    CHECK(TSAnnotationEditingAllowed(m), "its owner unlocks it");
    TSAnnotationSetBusy(m, YES);
    CHECK(!TSAnnotationEditingAllowed(m), "no edits while the question is up");
    TSAnnotationSetBusy(m, NO);
}

static TSAnnotationSaveTarget *Target(NSArray<NSURL *> *forbidden)
{
    TSAnnotationSaveTarget *t = [TSAnnotationSaveTarget new];
    t.shownName = @"main.pdf"; t.fileName = @"main-Annotated.pdf"; t.directory = folder; t.forbiddenURLs = forbidden;
    return t;
}

static void TestQuestion(void)
{
    PDFDocument *m = MakePDF();
    user = [User new];
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenClose, YES, Target(@[]), user) == TSAnnotationGuardContinue && user.asked == 0, "a saved PDF asks nothing");
    TSAnnotationNoteEdit(m);
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenClose, NO, Target(@[]), user) == TSAnnotationGuardRefused && user.asked == 0, "no one to ask: refused, not discarded");
    TSAnnotationSetBusy(m, YES);
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenClose, YES, Target(@[]), user) == TSAnnotationGuardRefused && user.asked == 0, "a question already up: refused");
    TSAnnotationSetBusy(m, NO);

    [user.answers addObject:@(TSAnnotationAnswerCancel)];
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenClose, YES, Target(@[]), user) == TSAnnotationGuardCancelled && TSAnnotationIsDirty(m), "Cancel keeps the PDF unsaved");
    CHECK(!TSAnnotationIsBusy(m), "the question is over");
    CHECK(user.lastCancellable, "the question offers Cancel");

    // An action that cannot be cancelled: no Cancel; the save panel cancelled or a failed write asks again.
    TSAnnotationSaveTarget *fixed = Target(@[]);
    fixed.cancellable = NO;
    NSUInteger askedBefore = user.asked;
    [user.answers addObjectsFromArray:@[@(TSAnnotationAnswerSave), @(TSAnnotationAnswerSave), @(TSAnnotationAnswerDontSave)]];
    [user.choices addObjectsFromArray:@[NSNull.null, In(@"missing/folder/x.pdf")]];
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenQuit, YES, fixed, user) == TSAnnotationGuardDiscardApproved
          && user.asked == askedBefore + 3 && !user.lastCancellable && TSAnnotationMayDiscard(m, TSAnnotationTokenQuit),
          "cannot be cancelled: asked without Cancel until saved or let go");
    TSAnnotationRevokeDiscard(m, TSAnnotationTokenQuit);
    CHECK(user.failed == 1, "the failed write is reported");
    user.failed = 0;

    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenQuit, YES, Target(@[]), user) == TSAnnotationGuardDiscardApproved, "Don't Save goes on");
    CHECK(TSAnnotationMayDiscard(m, TSAnnotationTokenQuit) && !TSAnnotationMayDiscard(m, TSAnnotationTokenClose), "for quitting only");
    NSUInteger asked = user.asked;
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenQuit, YES, Target(@[]), user) == TSAnnotationGuardContinue && user.asked == asked, "the same action is not asked twice");
    TSAnnotationRevokeDiscard(m, TSAnnotationTokenQuit);

    // Save: the panel cancelled.
    [user.answers addObject:@(TSAnnotationAnswerSave)];
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenClose, YES, Target(@[]), user) == TSAnnotationGuardCancelled && TSAnnotationIsDirty(m), "the save panel cancelled cancels the action");
    // A file the action replaces: refused, and the panel is shown again with that name.
    NSURL *generated = In(@"main.pdf"), *rescue = In(@"Rescue.pdf");
    [[NSData data] writeToURL:generated atomically:NO];
    [user.answers addObject:@(TSAnnotationAnswerSave)];
    [user.choices addObjectsFromArray:@[In(@"./MAIN.pdf"), rescue]];
    TSAnnotationSaveTarget *t = Target(@[generated]);
    NSUInteger panels = user.panels;
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenClose, YES, t, user) == TSAnnotationGuardContinue, "a save goes on");
    CHECK(user.forbidden == 1 && user.panels == panels + 2, "the PDF typesetting writes is refused, also in another case");
    CHECK(!TSAnnotationIsDirty(m) && Exists(rescue) && [t.savedURL isEqual:rescue], "the PDF is saved where the user chose");
    CHECK([[[NSData alloc] initWithContentsOfURL:generated] length] == 0, "the PDF typesetting writes is untouched");
    // A write that fails.
    TSAnnotationNoteEdit(m);
    [user.answers addObject:@(TSAnnotationAnswerSave)];
    [user.choices addObject:In(@"missing-folder/x.pdf")];
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenClose, YES, Target(@[]), user) == TSAnnotationGuardCancelled && user.failed == 1 && TSAnnotationIsDirty(m), "a failed write is reported and cancels");
    // While the question and the panel are up, the PDF cannot be edited, and other actions are refused.
    [user.answers addObject:@(TSAnnotationAnswerSave)];
    [user.choices addObject:In(@"During.pdf")];
    __block BOOL editable = YES, refused = NO;
    user.duringPanel = ^{ editable = TSAnnotationEditingAllowed(m); refused = TSAnnotationGuardRun(m, TSAnnotationTokenQuit, YES, Target(@[]), user) == TSAnnotationGuardRefused; };
    CHECK(TSAnnotationGuardRun(m, TSAnnotationTokenClose, YES, Target(@[]), user) == TSAnnotationGuardContinue && !editable && refused, "no edits and no other question while the panel is up");
}

static void TestDocument(void)
{
    user = [User new];
    TSDocument *d = [TSDocument new];
    d.annotationModel = MakePDF();
    d.pdfPath = In(@"doc/main.pdf").path; d.displayName = @"main.tex";
    Touch(In(@"doc/main.pdf"));
    // Closing asks once; the text being edited goes in first.
    [user.answers addObject:@(TSAnnotationAnswerSave)];
    [user.choices addObjectsFromArray:@[In(@"doc/main.pdf"), In(@"doc/kept.pdf")]];
    TSAnnotationGuardResult r = [d guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES];
    CHECK([user.log.firstObject isEqual:@"committed"] && user.asked == 1, "the text being edited goes in before the question");
    CHECK(r == TSAnnotationGuardContinue && user.forbidden == 1, "the PDF beside the source cannot be chosen");
    CHECK([user.lastName isEqual:@"main.pdf"], "the panel comes back with the name chosen");
    CHECK(d->_annotationRescueURLs.count == 1 && [d->_annotationSaveURL isEqual:In(@"doc/kept.pdf")], "the file saved to is remembered");
    // The next save proposes that file. (Saved by itself, as TestAutosave checks, nothing is asked.)
    [d->_annotationAutosaver stop];
    TSAnnotationNoteEdit(d.annotationModel);
    [user.answers addObject:@(TSAnnotationAnswerCancel)];
    [d guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES];
    TSAnnotationNoteEdit(d.annotationModel);
    [user.answers addObject:@(TSAnnotationAnswerSave)];
    [d guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES];
    CHECK([user.lastName isEqual:@"kept.pdf"], "the file saved to last is proposed");

    // Save Annotations…: all pages, then the pages with annotations, each with its own name.
    TSDocument *e = [TSDocument new];
    e.annotationModel = MakePDF(); e.pdfPath = In(@"e/paper.pdf").path; e.displayName = @"paper.tex";
    Touch(In(@"e/paper.pdf"));
    TSAnnotationNoteEdit(e.annotationModel);
    [user.choices addObject:In(@"e/full.pdf")];
    [e saveAnnotationsOfModel:e.annotationModel output:e.annotationModel allPages:YES];
    CHECK([user.lastName isEqual:@"paper-Annotated.pdf"] && [user.lastDirectory.path isEqual:In(@"e").path], "all pages: name and folder proposed");
    CHECK(Exists(In(@"e/full.pdf")) && !TSAnnotationIsDirty(e.annotationModel), "all pages saved: the PDF is saved");
    TSAnnotationNoteEdit(e.annotationModel);
    PDFDocument *pages = MakePDF();
    [user.choices addObject:In(@"e/pages.pdf")];
    [e saveAnnotationsOfModel:e.annotationModel output:pages allPages:NO];
    CHECK([user.lastName isEqual:@"paper-AnnotatedPages.pdf"], "the pages with annotations: their own name");
    CHECK(Exists(In(@"e/pages.pdf")) && TSAnnotationIsDirty(e.annotationModel), "an export leaves the PDF unsaved");
    CHECK(e->_annotationRescueURLs.count == 1, "an export is not a rescue file");
    [user.choices addObject:In(@"e/full.pdf")];
    [e saveAnnotationsOfModel:e.annotationModel output:e.annotationModel allPages:YES];
    CHECK([user.lastName isEqual:@"full.pdf"], "all pages remembers its own file");
    CHECK(!TSAnnotationIsBusy(e.annotationModel), "nothing stays busy");

    // The copy of a copy gets the next number that is free, not a second suffix (#123).
    NSURL *names = In(@"names");
    CHECK([TSAnnotationCopyName(@"a.pdf", YES, names) isEqual:@"a-Annotated.pdf"], "a first copy");
    CHECK([TSAnnotationCopyName(@"a-Annotated.pdf", YES, names) isEqual:@"a-Annotated-2.pdf"], "a second copy");
    CHECK([TSAnnotationCopyName(@"a-annotated-2.pdf", YES, names) isEqual:@"a-annotated-3.pdf"], "a third copy, spelled as it was");
    CHECK([TSAnnotationCopyName(@"a-AnnotatedPages.pdf", NO, names) isEqual:@"a-AnnotatedPages-2.pdf"], "a second copy of the pages");
    CHECK([TSAnnotationCopyName(@"a-AnnotatedPages-2.pdf", YES, names) isEqual:@"a-AnnotatedPages-3.pdf"], "all the pages of a copy of some pages are still some pages");
    CHECK([TSAnnotationCopyName(@"a-Annotated-2.pdf", NO, names) isEqual:@"a-AnnotatedPages.pdf"], "the pages of a full copy");
    CHECK([TSAnnotationCopyName(@"a-Annotated-draft.pdf", YES, names) isEqual:@"a-Annotated-draft-Annotated.pdf"], "another name that holds the word");
    CHECK([TSAnnotationCopyName(@"-Annotated.pdf", YES, names) isEqual:@"-Annotated-Annotated.pdf"], "a name that is only the word");
    CHECK([TSAnnotationCopyName(@"a-Annotated.pdf", YES, nil) isEqual:@"a-Annotated-2.pdf"], "without a folder");
    CHECK([TSAnnotationCopyName(@"a-Annotated-20261225.pdf", YES, names) isEqual:@"a-Annotated-20261225-Annotated.pdf"], "a date is not a number of a copy");
    Touch(In(@"names/a-Annotated-2.pdf")); Touch(In(@"names/a-Annotated-3.pdf")); Touch(In(@"names/a-AnnotatedPages.pdf"));
    CHECK([TSAnnotationCopyName(@"a-Annotated.pdf", YES, names) isEqual:@"a-Annotated-4.pdf"], "numbers taken are passed over");
    CHECK([TSAnnotationCopyName(@"a-Annotated.pdf", NO, names) isEqual:@"a-AnnotatedPages-2.pdf"], "pages exported before are not proposed to be replaced");
    TSDocument *copied = [TSDocument new];
    copied.annotationModel = MakePDF(); copied.pdfPath = In(@"names/a-Annotated.pdf").path; copied.displayName = @"a-Annotated.pdf";
    [user.choices addObject:In(@"names/out.pdf")];
    [copied saveAnnotationsOfModel:copied.annotationModel output:copied.annotationModel allPages:YES];
    CHECK([user.lastName isEqual:@"a-Annotated-4.pdf"], "the panel proposes the next number");

    // A PDF opened by itself may be saved over its own file; its private copy never.
    TSDocument *p = [TSDocument new];
    p.annotationModel = MakePDF(); p.isPDF = YES; p.pdfPath = In(@"p/own.pdf").path; p.displayName = @"own.pdf";
    Touch(In(@"p/own.pdf")); Touch(In(@"p/clone.pdf"));
    cloneURL = In(@"p/clone.pdf");
    p.externalPDFPendingSignature = @"seen"; p.externalPDFGeneration = 4;
    TSAnnotationNoteEdit(p.annotationModel);
    [user.choices addObjectsFromArray:@[In(@"p/clone.pdf"), In(@"p/own.pdf")]];
    NSUInteger forbidden = user.forbidden;
    [p saveAnnotationsOfModel:p.annotationModel output:p.annotationModel allPages:YES];
    CHECK(user.forbidden == forbidden + 1, "the private copy cannot be chosen");
    CHECK(!TSAnnotationIsDirty(p.annotationModel) && [[NSData dataWithContentsOfURL:In(@"p/own.pdf")] length] > 0, "the PDF is saved over its own file");
    CHECK(p.externalPDFGeneration == 5 && p.externalPDFPendingSignature == nil, "a change of the file seen before is not loaded over it");
    cloneURL = nil;

    // Trash Aux keeps the files saved to and the folders that hold them.
    NSURL *rescue = In(@"t/main.aux/rescue.pdf"), *same = In(@"t/other/rescue.pdf");
    Touch(rescue); Touch(same); Touch(In(@"t/main.log"));
    [NSFileManager.defaultManager createSymbolicLinkAtURL:In(@"t/link") withDestinationURL:In(@"t/main.aux") error:NULL];
    NSArray<NSString *> *kept = nil;
    NSArray *candidates = @[In(@"t/main.aux").path, In(@"t/main.log").path, same.path, In(@"t/MAIN.AUX/rescue.pdf").path, In(@"t/link/rescue.pdf").path];
    CHECK(TSAnnotationFilterProtected(candidates, @[rescue], &kept), "the rescue file is identified");
    CHECK([kept isEqual:(@[In(@"t/main.log").path, same.path])], "the rescue file and the folder that holds it stay; another file of that name goes");
    CHECK(TSAnnotationFilterProtected(candidates, @[In(@"t/gone.pdf")], &kept) && kept.count == candidates.count, "a rescue file that is gone protects nothing");
    CHECK(TSAnnotationFilterProtected(candidates, @[In(@"t/main.log/x.pdf")], &kept) && kept.count == candidates.count, "a rescue path through a file protects nothing");
    // A rescue file in a folder that cannot be read: it may be there, so nothing is trashed.
    NSURL *closed = In(@"t/closed");
    Touch(In(@"t/closed/rescue.pdf"));
    chmod(closed.fileSystemRepresentation, 0);
    kept = @[@"untouched"];
    BOOL told = TSAnnotationFilterProtected(candidates, @[In(@"t/closed/rescue.pdf")], &kept);
    chmod(closed.fileSystemRepresentation, 0755);
    CHECK(!told && kept == nil, "a rescue file that cannot be looked at keeps everything");
    CHECK(TSAnnotationSameFile(In(@"t/link/rescue.pdf"), rescue) && TSAnnotationDirectoryHoldsFile(In(@"t"), rescue)
          && !TSAnnotationDirectoryHoldsFile(rescue, rescue), "same file and holding folder");
    // A PDF typesetting has not written yet is the same file under another case of its name.
    CHECK(TSAnnotationSameFile(In(@"t/new/Out.pdf"), In(@"t/new/./out.PDF")) && !TSAnnotationSameFile(In(@"t/new/Out.pdf"), In(@"t/new/Out2.pdf")),
          "a file not written yet is told by its name");
    // Don't Save lets the close go on, but not text typed in the open popover since (Issue #92, F1).
    user = [User new];
    d = [TSDocument new];
    d.annotationModel = MakePDF();
    d.pdfPath = In(@"pending/main.pdf").path; d.displayName = @"main.tex";
    TSAnnotationNoteEdit(d.annotationModel);
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    CHECK([d guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES] == TSAnnotationGuardDiscardApproved
          && [d annotationModelMayBeDiscardedWithToken:TSAnnotationTokenClose], "Don't Save lets the close discard the PDF");
    d.textPending = YES;
    CHECK(![d annotationModelMayBeDiscardedWithToken:TSAnnotationTokenClose], "text not yet put in keeps the PDF");
    d.textPending = NO;
    [d revokeAnnotationDiscardWithToken:TSAnnotationTokenClose];
    CHECK(![d annotationModelMayBeDiscardedWithToken:TSAnnotationTokenClose], "taken back, the PDF is kept");
}

// After typesetting, and when the PDF is read again (Issue #92).
static void TestTypesetAndRefresh(void)
{
    user = [User new];
    TSDocument *d = [TSDocument new];
    d.annotationModel = MakePDF();
    d.pdfPath = In(@"r/main.pdf").path; d.displayName = @"main.tex";
    Touch(In(@"r/empty.pdf"));
    CHECK([MakePDF() writeToURL:In(@"r/main.pdf")], "the new PDF is written");
    d->typesetRequest = 7;
    TSAnnotationToken typeset = TSAnnotationTokenForTypeset(7);
    // Don't Save for this run: a PDF that can be shown replaces the annotations; an empty or damaged one does not.
    TSAnnotationNoteEdit(d.annotationModel);
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    [d guardAnnotationsWithToken:typeset interactive:YES];
    CHECK([d keepAnnotatedPDFAfterTypesetAtPath:In(@"r/empty.pdf").path] && d.annotationPDFUpdatePending,
          "an empty PDF does not replace unsaved annotations");
    CHECK([d keepAnnotatedPDFAfterTypesetAtPath:In(@"r/missing.pdf").path], "a missing PDF does not replace them");
    CHECK(![d keepAnnotatedPDFAfterTypesetAtPath:In(@"r/main.pdf").path] && !d.annotationPDFUpdatePending,
          "a PDF that can be shown replaces them");
    // Another run's answer does not count.
    d->typesetRequest = 8;
    CHECK([d keepAnnotatedPDFAfterTypesetAtPath:In(@"r/main.pdf").path], "Don't Save was for another run");
    // Saved annotations: the new PDF is shown, whatever it is.
    CHECK(TSAnnotationWriteAllPages(d.annotationModel, In(@"r/saved.pdf"), nil), "the annotations are saved");
    CHECK(![d keepAnnotatedPDFAfterTypesetAtPath:In(@"r/empty.pdf").path], "nothing unsaved: the PDF is replaced");

    // The end of a run unlocks only a run's lock, and takes its Don't Save back.
    TSAnnotationNoteEdit(d.annotationModel);
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    [d guardAnnotationsWithToken:typeset interactive:YES];
    TSAnnotationLockEditing(d.annotationModel, typeset);
    [d endTypesetAnnotationLock];
    CHECK(TSAnnotationEditingAllowed(d.annotationModel) && !TSAnnotationMayDiscard(d.annotationModel, typeset), "the end of a run unlocks and takes Don't Save back");
    TSAnnotationLockEditing(d.annotationModel, TSAnnotationTokenRefresh);
    [d endTypesetAnnotationLock];
    CHECK(!TSAnnotationEditingAllowed(d.annotationModel), "the end of a run leaves another lock");
    TSAnnotationUnlockEditing(d.annotationModel, TSAnnotationTokenRefresh);

    // Reading the PDF again: not while a run will replace it, and not before asking.
    d.myPDFKitView = [Part new]; d.myPDFKitView2 = [Part new]; d.pdfKitWindow = [PreviewWindow new];
    d.pdfKitWindow.visible = YES;
    TSAnnotationLockEditing(d.annotationModel, typeset);
    NSUInteger asked = user.asked;
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    CHECK(![d refreshPDFAndBringFront:NO interactive:YES orderWindow:NO] && d.myPDFKitView.shownPath == nil && user.asked == asked,
          "a run will replace the PDF: it is not read, and nothing is asked");
    [user.answers removeAllObjects];
    CHECK(TSAnnotationEditingLockOwner(d.annotationModel) == typeset, "the run keeps its lock");
    TSAnnotationUnlockEditing(d.annotationModel, typeset);
    CHECK(![d refreshPDFAndBringFront:NO interactive:NO orderWindow:NO] && d.myPDFKitView.shownPath == nil,
          "no one to ask: unsaved annotations are kept");
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    d.annotationPDFUpdatePending = YES;
    CHECK(d.syncScans == 0, "nothing read: SyncTeX stays");
    d.documentType = isTeX;
    CHECK([d refreshPDFAndBringFront:NO interactive:YES orderWindow:NO] && [d.myPDFKitView.shownPath isEqual:d.pdfPath]
          && !d.annotationPDFUpdatePending && !TSAnnotationMayDiscard(d.annotationModel, TSAnnotationTokenRefresh),
          "Don't Save: the PDF is read, and the answer is used up");
    CHECK(d.syncScans == 1, "SyncTeX follows the PDF read");
    d.useOldSyncParser = YES;
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    CHECK([d refreshPDFAndBringFront:NO interactive:YES orderWindow:NO] && d.syncScans == 101, "the old SyncTeX parser follows too");
    d.useOldSyncParser = NO; d.documentType = isPDF;
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    CHECK([d refreshPDFAndBringFront:NO interactive:YES orderWindow:NO] && d.syncScans == 101, "a PDF opened by itself has no SyncTeX to follow");

    // An Illustrator file shown as a PDF: refreshpdf of a script tells a missing or unreadable file, also
    // when unsaved annotations were let go for it; annotations kept are told as such.
    TSDocument *ai = [TSDocument new];
    ai->_illustratorPreview = YES; ai.isPDF = YES; ai.documentType = isPDF;
    ai.annotationModel = MakePDF();
    ai.myPDFKitView = [Part new]; ai.myPDFKitView2 = [Part new]; ai.pdfKitWindow = [PreviewWindow new];
    ai.pdfKitWindow.visible = YES;
    ai.pdfPath = In(@"r/figure.ai").path; ai.displayName = @"figure.ai";
    Command *command = [Command new];
    [ai refreshPDFForScriptCommand:(NSScriptCommand *)command front:NO];
    CHECK(command.scriptErrorNumber == fnfErr, "a missing file is told as missing");
    TSAnnotationNoteEdit(ai.annotationModel);
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    command = [Command new];
    [ai refreshPDFForScriptCommand:(NSScriptCommand *)command front:NO];
    CHECK(command.scriptErrorNumber == fnfErr, "missing, also with unsaved annotations that did not keep it");
    Touch(In(@"r/figure.ai"));
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    command = [Command new];
    [ai refreshPDFForScriptCommand:(NSScriptCommand *)command front:NO];
    CHECK(command.scriptErrorNumber == errAECorruptData && ai->_illustratorNoted == 0, "a file that does not read is told so, and nothing is shown");
    CHECK(ai.myPDFKitView.document == nil && ai.myPDFKitView.shownPath == nil, "the PDF shown stays");
    // Brought to the front, too: a file that does not read is told the same way, and unsaved annotations stay.
    PDFDocument *shownModel = ai.annotationModel;
    ai.myPDFKitView.document = shownModel;
    TSAnnotationNoteEdit(ai.annotationModel);
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    command = [Command new];
    [ai refreshPDFForScriptCommand:(NSScriptCommand *)command front:YES];
    CHECK(command.scriptErrorNumber == errAECorruptData && ai->_illustratorNoted == 0 && ai.annotationModel == shownModel
          && TSAnnotationIsDirty(ai.annotationModel), "brought to the front: told so, the annotations kept unsaved");
    CHECK(ai.myPDFKitView.document == shownModel && ai.myPDFKitView.shownPath == nil, "and the PDF shown stays, not read again by its path");
    PDFDocument *read = MakePDF();
    ai->_illustratorRead = read;
    [user.answers removeAllObjects];
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    command = [Command new];
    [ai refreshPDFForScriptCommand:(NSScriptCommand *)command front:NO];
    CHECK(command.scriptErrorNumber == 0 && ai.myPDFKitView.document == read && ai->_illustratorNoted == 1 && ai.myPDFKitView.shownPath == nil,
          "a file that reads is shown as it was checked, not read again by its path");
    // A file that reads, with annotations kept: they are told, not the file.
    TSAnnotationNoteEdit(ai.annotationModel);
    [user.answers addObject:@(TSAnnotationAnswerCancel)];
    command = [Command new];
    [ai refreshPDFForScriptCommand:(NSScriptCommand *)command front:NO];
    CHECK(command.scriptErrorNumber == errAEEventFailed && ai->_illustratorNoted == 1, "annotations kept are told as such");
    [user.answers removeAllObjects];
}

// taskdone for a script's typeset request (Issue #92, second and third audits).
// A script asks a document to typeset: as annotationScriptCommand:mayTypesetWithEngine: and doJobForScript: do.
static void ScriptAsks(TSDocument *d)
{
    d->taskDone = NO;
    d->_scriptRequest = [TSScriptTypesetRequest new];
    d->_scriptRequestNext = d->_scriptRequest;
    [d beginScriptTypesetRun:[d takeNextScriptTypesetRequest]];
}
// A GUI request: no script request; a new run ends the one before (killRunningTasks).
static void RunStarts(TSDocument *d)
{
    TSScriptTypesetRequest *next = [d takeNextScriptTypesetRequest];
    [d endScriptTypesetRunRefusedForAnnotations:NO];
    [d beginScriptTypesetRun:next];
}
// A chapter's run goes to its root file, which starts its own run (TSDocument-RootFile.m, doJob:).
static void TestAutosave(void)
{
    user = [User new];
    TSDocument *d = [TSDocument new];
    PDFDocument *m = MakePDF();
    d.annotationModel = m; d.pdfPath = In(@"auto/main.pdf").path;
    Touch(In(@"auto/main.pdf"));
    NSURL *first = In(@"auto/first.pdf"), *second = In(@"auto/second.pdf"), *some = In(@"auto/some.pdf");
    TSAnnotationNoteEdit(m);
    [user.choices addObject:some];
    [d saveAnnotationsOfModel:m output:MakePDF() allPages:NO];
    CHECK(d->_annotationAutosaver == nil && Exists(some), "the pages with annotations are not saved to by themselves");
    [user.choices addObject:first];
    [d saveAnnotationsOfModel:m output:m allPages:YES];
    TSAnnotationAutosaver *former = d->_annotationAutosaver;
    CHECK([former.url isEqual:first] && !former.stopped && !TSAnnotationIsDirty(m), "saved with all its pages, a PDF is saved by itself");
    NSUInteger asked = user.asked, panels = user.panels;
    TSAnnotationNoteEdit(m);
    CHECK([d guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES] == TSAnnotationGuardContinue && user.asked == asked && !TSAnnotationIsDirty(m), "nothing is asked before an action");
    TSAnnotationNoteEdit(m);
    [d autosaveAnnotationsNow];
    CHECK(!TSAnnotationIsDirty(m) && user.asked == asked && user.panels == panels, "nor for a script");
    d.textPending = YES;
    CHECK(former.isEditing(), "the save waits while a text is typed");
    d.textPending = NO;
    CHECK(!former.isEditing(), "and no longer");
    Part *parts[] = {d.myPDFKitView, d.myPDFKitView2};
    d.myPDFKitView = [Part new]; d.myPDFKitView2 = [Part new];
    for (Part *part in @[d.myPDFKitView, d.myPDFKitView2]) {
        part.annotationDragUnderway = YES;
        CHECK(former.isEditing(), "the save waits for the end of a drag in either part, also once the mouse is up");
        part.annotationDragUnderway = NO;
        CHECK(!former.isEditing(), "and no longer");
    }
    d.myPDFKitView = parts[0]; d.myPDFKitView2 = parts[1];
    // Another file: the one before is left as it is.
    [user.choices addObject:second];
    [d saveAnnotationsOfModel:m output:m allPages:YES];
    CHECK(former.stopped && [d->_annotationAutosaver.url isEqual:second], "only the file saved last is saved to");
    CHECK(!d->_annotationAutosaver.mayReplace(In(@"auto/main.pdf")) && d->_annotationAutosaver.mayReplace(second), "never the PDF typesetting writes");
    // Saved elsewhere in another way, as a combined PDF is.
    TSAnnotationAutosaver *latest = d->_annotationAutosaver;
    [d noteAnnotationSaveToURL:In(@"auto/elsewhere.pdf")];
    CHECK(latest.stopped && d->_annotationAutosaver == nil, "not to the file saved to before that");
    [d startAnnotationAutosaveOfModel:d.annotationModel toURL:second];
    // Let go when it could not be saved: not saved after all by the same action, but by the next one.
    d->nothingTyped = YES;
    TSAnnotationNoteEdit(m);
    NSData *kept = [NSData dataWithContentsOfURL:second];
    BOOL (^may)(NSURL *) = d->_annotationAutosaver.mayReplace;
    d->_annotationAutosaver.mayReplace = ^BOOL(NSURL *place) { return NO; };
    [user.answers addObject:@(TSAnnotationAnswerDontSave)];
    CHECK([d guardAnnotationsWithToken:TSAnnotationTokenQuit interactive:YES] == TSAnnotationGuardDiscardApproved, "not saved, and let go");
    d->_annotationAutosaver.mayReplace = may;
    CHECK(TSAnnotationGuardGoesOn([d guardAnnotationsWithToken:TSAnnotationTokenQuit interactive:YES]) && [kept isEqual:[NSData dataWithContentsOfURL:second]] && TSAnnotationIsDirty(m), "what was let go is not saved by the same action");
    CHECK([d guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES] == TSAnnotationGuardContinue && !TSAnnotationIsDirty(m), "but by another");
    d->nothingTyped = NO;
    // Typesetting shows another PDF.
    NSData *before = [NSData dataWithContentsOfURL:second];
    TSAnnotationNoteEdit(m);
    d.annotationModel = MakePDF();
    CHECK(![d->_annotationAutosaver saveNow] && [before isEqual:[NSData dataWithContentsOfURL:second]] && TSAnnotationIsDirty(m), "a PDF no longer shown is not written");
    TSAnnotationNoteEdit(d.annotationModel);
    TSAnnotationAutosaver *earlier = d->_annotationAutosaver;
    NSUInteger commits = d.commits;
    [d autosaveAnnotationsNow];
    CHECK(d.commits == commits && earlier.stopped && d->_annotationAutosaver == nil, "nor is anything done for the new one");
    [d startAnnotationAutosaveOfModel:m toURL:second];
    CHECK(d->_annotationAutosaver == nil, "a PDF no longer shown is not saved by itself");
    [user.answers addObject:@(TSAnnotationAnswerCancel)];
    CHECK([d guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES] == TSAnnotationGuardCancelled && [before isEqual:[NSData dataWithContentsOfURL:second]], "the new PDF is asked about, not written over the saved one");
    // Saved when asked before an action that did not take place.
    [user.answers addObject:@(TSAnnotationAnswerSave)]; [user.choices addObject:first];
    CHECK([d guardAnnotationsWithToken:TSAnnotationTokenClose interactive:YES] == TSAnnotationGuardContinue && [d->_annotationAutosaver.url isEqual:first] && d->_annotationAutosaver.model == d.annotationModel, "saved when asked: by itself from now on");
    // Its file is deleted: unsaved again wherever the PDF could be given up, also when quitting.
    CHECK(![d annotationsUnsaved], "saved");
    for (int way = 0; way < 3; way++) {
        CHECK(TSAnnotationWriteAllPages(d.annotationModel, first, nil), "saved again");
        [d startAnnotationAutosaveOfModel:d.annotationModel toURL:first];
        [NSFileManager.defaultManager removeItemAtURL:first error:NULL];
        BOOL kept = way == 0 ? [d annotationsUnsaved] : way == 1 ? ![d annotationModelMayBeDiscardedWithToken:TSAnnotationTokenQuit]
            : [d keepAnnotatedPDFAfterTypesetAtPath:In(@"auto/main.pdf").path];
        CHECK(kept && TSAnnotationIsDirty(d.annotationModel), "the file is gone: the PDF is kept");
    }
    // A PDF opened by itself, saved over its own file: the file holds what is shown.
    TSDocument *own = [TSDocument new];
    own.isPDF = YES; own.annotationModel = MakePDF(); own.pdfPath = In(@"auto/own.pdf").path;
    [own.annotationModel writeToURL:In(@"auto/own.pdf")];
    TSAnnotationNoteEdit(own.annotationModel);
    [user.choices addObject:In(@"auto/own.pdf")];
    [own saveAnnotationsOfModel:own.annotationModel output:own.annotationModel allPages:YES];
    CHECK([own.accepted isEqual:@"state of own.pdf"] && [own.shownPDFSignature isEqual:own.accepted] && own->digests == 1, "its own file is not read again after a save");
    NSUInteger generation = own.externalPDFGeneration;
    TSAnnotationNoteEdit(own.annotationModel);
    CHECK([own->_annotationAutosaver saveNow] && own->digests == 2 && own.externalPDFGeneration > generation && !own->_annotationAutosaver.stopped, "nor after a save by itself");
}

static void GoesToRoot(TSDocument *chapter, TSDocument *rootDocument)
{
    [rootDocument takeTypesetRequestOptionsFrom:chapter];
    RunStarts(rootDocument);
}
static BOOL Done(TSDocument *d, BOOL error)
{
    Command *c = [Command new];
    BOOL done = [[d answerTaskDoneCommand:c] boolValue];
    return done && (error ? (c.scriptErrorNumber != 0 && [c.scriptErrorString containsString:@"main.pdf"]) : c.scriptErrorNumber == 0);
}
static BOOL Waiting(TSDocument *d)
{
    Command *c = [Command new];
    return ![[d answerTaskDoneCommand:c] boolValue] && c.scriptErrorNumber == 0;
}

static void TestTaskDone(void)
{
    TSDocument *a = [TSDocument new], *b = [TSDocument new], *rootDocument = [TSDocument new];
    rootDocument.annotationModel = MakePDF(); rootDocument.pdfPath = In(@"td/main.pdf").path;
    a->taskDone = b->taskDone = rootDocument->taskDone = YES;
    // No script request: taskdone as before.
    CHECK(Done(a, NO), "no request: taskdone as before");
    // Two chapters refused at the same root: each is told, once, in any order.
    ScriptAsks(a); GoesToRoot(a, rootDocument);
    CHECK(Waiting(a), "the root file's run is waited for");
    rootDocument->startRefused = YES;
    [rootDocument typesetStartsUnlessRefused];
    ScriptAsks(b); GoesToRoot(b, rootDocument);
    [rootDocument typesetStartsUnlessRefused];
    CHECK(Done(b, YES) && Done(a, YES), "two chapters refused: each taskdone ends with an error");
    CHECK(Done(a, NO) && Done(b, NO), "the error is reported once");
    // The root's own taskdone does not take a chapter's error; a run asked later does not change it.
    ScriptAsks(a); GoesToRoot(a, rootDocument);
    [rootDocument typesetStartsUnlessRefused];
    CHECK(Done(rootDocument, NO), "the root's taskdone does not take a chapter's error");
    rootDocument->startRefused = NO;
    ScriptAsks(rootDocument);
    RunStarts(b); GoesToRoot(b, rootDocument);
    CHECK(Done(a, YES), "later requests keep a refusal not yet reported");
    // A run that starts: waited for, then done without an error; a later refusal goes to its own request.
    ScriptAsks(a); GoesToRoot(a, rootDocument);
    [rootDocument typesetStartsUnlessRefused];
    CHECK(Waiting(a), "a run that started is waited for");
    RunStarts(a);
    CHECK(Waiting(a), "a new run of the chapter itself does not end the root file's run for the script");
    [rootDocument endScriptTypesetRunRefusedForAnnotations:NO];
    CHECK(Done(a, NO), "a run that ended: done without an error");
    rootDocument->startRefused = YES;
    ScriptAsks(b); GoesToRoot(b, rootDocument);
    [rootDocument typesetStartsUnlessRefused];
    CHECK(Done(a, NO) && Done(b, YES), "a later refusal goes to the request refused only");
    // A request replaced by a later one ends without an error.
    rootDocument->startRefused = NO;
    ScriptAsks(a); GoesToRoot(a, rootDocument);
    RunStarts(rootDocument);
    CHECK(Done(a, NO), "a replaced request ends without an error");
    // A request that does not start at all ends.
    ScriptAsks(a);
    TSScriptTypesetRequest *asked = a->_scriptRequest;
    a->_scriptRequestNext = asked; a->_scriptRequestRun = nil;
    [a endScriptTypesetRequest:[a takeNextScriptTypesetRequest]];
    CHECK(Done(a, NO), "a request that did not start ends");
    // A GUI run refused: nothing for a later script.
    RunStarts(rootDocument);
    rootDocument->startRefused = YES;
    [rootDocument typesetStartsUnlessRefused];
    CHECK(Done(rootDocument, NO), "a refusal nobody waited for is not reported");
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    folder = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
    TestState();
    TestQuestion();
    TestDocument();
    TestTypesetAndRefresh();
    TestTaskDone();
    TestAutosave();
    if (failures) return 1;
    printf("PASS: unsaved annotations are asked about, saved where asked, and kept from Trash Aux\n");
} return 0; }
'''


def run(guard_text, methods_text, label, readable_text=readable):
    program = PROGRAM.replace('METHODS', '\n'.join(methods_text)).replace('READABLE', readable_text).replace('REQUESTCLASS', request_class)
    with tempfile.TemporaryDirectory(prefix='texshop-annotation-guard-') as tmp:
        tmp = Path(tmp)
        (tmp / 'test.m').write_text(program, encoding='utf-8')
        (tmp / 'TSAnnotationGuard.m').write_text(guard_text, encoding='utf-8')
        (tmp / 'files').mkdir()
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz', '-I', str(root / 'Tests'),
                        *include_args(root), str(tmp / 'test.m'), str(tmp / 'TSAnnotationGuard.m'), str(root / 'Sources/Preview/TSAnnotationAutosaver.m'), '-o', str(tmp / 'test')], check=True)
        if label == 'production':
            verify_embedded(program, fragments)
        return subprocess.run([str(tmp / 'test'), str((tmp / 'files').resolve())], capture_output=True, text=True, timeout=120)


result = run(guard, methods, 'production')
print(result.stdout, end='')
if result.returncode:
    print(result.stderr, end='')
    raise SystemExit('FAIL: the question about unsaved annotations')
if '--mutations' in sys.argv:
    G, M, R = 'guard', 'methods', 'readable'
    mutations = {
        'an Illustrator file that does not read told as kept annotations': (M, 'NSInteger failure = [self illustratorRefreshError];', 'NSInteger failure = 0;'),
        'Don\'t Save for any action': (G, '    return token != TSAnnotationTokenNone && state.discardToken == token\n        && state.discardGeneration == state.editGeneration;',
                                       '    return state.discardToken != TSAnnotationTokenNone;'),
        'an edit after Don\'t Save is let go': (G, '        && state.discardGeneration == state.editGeneration;', ';'),
        'any action takes it back': (G, 'if (state != nil && state.discardToken == token && token != TSAnnotationTokenNone)', 'if (state != nil)'),
        'an older save takes back a later one': (G, '    if (generation > state.savedGeneration) {\n', '    if (YES) {\n'),
        'any run unlocks': (G, '    if (state != nil && state.lockOwner == owner)\n', '    if (state != nil)\n'),
        'Cancel offered when it cannot be': (G, 'askToSaveAnnotationsOf:target.shownName cancellable:target.cancellable]', 'askToSaveAnnotationsOf:target.shownName cancellable:YES]'),
        'asked once when it cannot be cancelled': (G, '        } while (!target.cancellable && result == TSAnnotationGuardCancelled);', '        } while (NO);'),
        'no one to ask discards': (G, '    if (!interactive)\n        return TSAnnotationGuardRefused;\n', '    if (!interactive)\n        return TSAnnotationGuardContinue;\n'),
        'asked while busy': (G, '    if (TSAnnotationIsBusy(model))\n        return TSAnnotationGuardRefused;\n    if (TSAnnotationMayDiscard', '    if (TSAnnotationMayDiscard'),
        'replaced file allowed': (G, '                if (TSURLIsForbidden(url, target.forbiddenURLs)) {', '                if (NO) {'),
        'edits while asked': (G, '    TSAnnotationSetBusy(model, YES);\n    TSAnnotationGuardResult result', '    TSAnnotationGuardResult result'),
        'unreadable rescue file skipped': (G, '            if (errno == ENOENT || errno == ENOTDIR)\n                continue;\n            return NO;', '            continue;'),
        'holding folder trashed': (G, ' || TSAnnotationDirectoryHoldsFile(candidate, file)) {', ') {'),
        'case or link not followed': (G, '    NSArray<NSString *> *ca = TSResolvedComponents(a), *cb = TSResolvedComponents(b);\n    return ca.count == cb.count && TSSameComponents(ca, cb, ca.count);',
                                      '    return [a.path isEqual:b.path];'),
        'pending text discarded': (M, ' && ![self annotationTextPending]', ''),
        'no commit first': (M, '    [self annotationsWillBeSaved];\n    // Nothing', '    // Nothing'),
        'source PDF allowed': (M, '    if (path && ![self documentIsPDF])\n        [urls addObject:', '    if (NO)\n        [urls addObject:'),
        'export saves the PDF': (M, 'BOOL written = allPages ? TSAnnotationWriteAllPages(model, url, mayReplace) : TSAnnotationWriteVerified(output, url, mayReplace);',
                                 'BOOL written = TSAnnotationWriteAllPages(model, url, mayReplace);'),
        'rescue file forgotten': (M, '    if (!known)\n        [_annotationRescueURLs addObject:url];\n', ''),
        'the pages with annotations saved to': (M, '                _annotationExportURL = url;\n', '                { _annotationExportURL = url; [self startAnnotationAutosaveOfModel:model toURL:url]; }\n'),
        'asked though saved by itself': (M, '        [_annotationAutosaver saveNow];\n    TSAnnotationSaveTarget', '        ;\n    TSAnnotationSaveTarget'),
        'gone, not listed when quitting': (M, '{\n    [_annotationAutosaver checkFile];\n    return TSAnnotationIsDirty', '{\n    return TSAnnotationIsDirty'),
        'gone, given up': (M, '    [_annotationAutosaver checkFile];\n    return !TSAnnotationIsBusy', '    return !TSAnnotationIsBusy'),
        'gone, replaced after typesetting': (M, '    [_annotationAutosaver checkFile];\n    if (!TSAnnotationIsBusy', '    if (!TSAnnotationIsBusy'),
        'saved though let go': (M, '    if (!TSAnnotationIsDirty(model) || !TSAnnotationMayDiscard(model, token))\n        [_annot', '        [_annot'),
        'the earlier PDF kept': (M, '{\n    [self endAnnotationAutosaveOfEarlierPDF];\n', '{\n'),
        'started for the earlier PDF': (M, 'if (model == nil || model != self.annotationModel)\n        return;', 'if (model == nil)\n        return;'),
        'another PDF written': (M, '    if (model == nil || model != self.annotationModel)\n        return NO;\n', ''),
        'the file before the last saved to': (M, '    [_annotationAutosaver stop];\n    _annotationAutosaver = nil;\n    [self noteAnnotationsWritten', '    [self noteAnnotationsWritten'),
        'the typeset PDF saved to': (M, '    for (NSURL *other in [self annotationForbiddenURLs])\n        if (TSAnnotationSameFile(url, other))\n            return NO;\n    return YES;', '    return YES;'),
        'saved before the end of a drag': (M, '\n            || [document.myPDFKitView annotationDragUnderway] || [document.myPDFKitView2 annotationDragUnderway]', ''),
        'saved before the end of a drag in the second part': (M, ' || [document.myPDFKitView2 annotationDragUnderway]', ''),
        'not saved by itself after a question': (M, '        [self startAnnotationAutosaveOfModel:model toURL:target.savedURL];\n', ''),
        'its own file read again': (M, '        [self acceptExternalPDFAtPath:path signature:signature changeTime:changeTime document:nil];\n', ''),
        'stale external change loaded': (M, '        self.externalPDFGeneration = self.externalPDFGeneration + 1;\n', ''),
        'an empty PDF replaces annotations': (R, '{\n    CGPDFDocumentRef document', '{\n    return YES;\n    CGPDFDocumentRef document'),
        'the readable check ignored': (M, ' && (!TSAnnotationIsDirty(model) || TSAnnotationPDFIsReadable(path))) {', ') {'),
        'any run\'s answer replaces': (M, ' && TSAnnotationMayDiscard(model, TSAnnotationTokenForTypeset(typesetRequest))', ''),
        'the end of a run keeps Don\'t Save': (M, '        TSAnnotationRevokeDiscard(model, owner);\n', ''),
        'the end of a run unlocks any lock': (M, '    if (owner >= TSAnnotationTokenForTypeset(0)) {', '    if (owner != TSAnnotationTokenNone) {'),
        'read while a run will replace it': (M, '\tif (TSAnnotationEditingLockOwner(self.annotationModel) != TSAnnotationTokenNone) {', '\tif (NO) {'),
        'read without asking': (M, '\tif (! TSAnnotationGuardGoesOn([self guardAnnotationsWithToken: TSAnnotationTokenRefresh interactive: interactive]))\n\t\treturn NO;\n', ''),
        'SyncTeX not followed': (M, '\t\t\t\t\t[self allocateSyncScanner];\n', '\t\t\t\t\t;\n'),
        'chapter request not passed on': (M, '    _scriptRequestNext = document->_scriptRequestRun;\n', ''),
        'chapter keeps its run': (M, '    document->_scriptRequestRun = nil;\n', ''),
        'refusal not reported': (M, '        command.scriptErrorNumber = errAEEventFailed;\n', ''),
        'refusal reported every time': (M, ' && !request.reported) {', ') {'),
        'refusal not recorded': (M, '    [self endScriptTypesetRunRefusedForAnnotations:YES];\n', '    [self endScriptTypesetRunRefusedForAnnotations:NO];\n'),
        'request not started never ends': (M, '{\n    request.done = YES;\n}', '{\n}'),
        'Don\'t Save kept after reading': (M, '\t[self revokeAnnotationDiscardWithToken: TSAnnotationTokenRefresh];\n\treturn read;', '\treturn read;'),
    }
    def broken(name):
        where, before, after = mutations[name]
        g, ms, rd = guard, list(methods), readable
        if where == G:
            assert g.count(before) == 1, name; g = g.replace(before, after)
        elif where == R:
            assert rd.count(before) == 1, name; rd = rd.replace(before, after)
        else:
            hits = [i for i, m in enumerate(ms) if before in m]
            assert len(hits) == 1 and ms[hits[0]].count(before) == 1, name
            ms[hits[0]] = ms[hits[0]].replace(before, after)
        return run(g, ms, name, rd)

    with ThreadPoolExecutor(5) as pool:
        for name, r in zip(mutations, pool.map(broken, mutations)):
            assert r.returncode and 'FAIL' in r.stderr, (name, r.stdout, r.stderr)
            print('DETECTED', name, '-', r.stderr.strip().splitlines()[0])
print('PASS: run-annotation-guard')
