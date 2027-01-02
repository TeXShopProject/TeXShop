// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationGuard.h
 *
 * Unsaved annotations of the PDF shown in the Preview, and the question asked before an
 * action would lose them (Issue #92).
 *
 * A PDF is unsaved when its annotations changed since all its pages were last saved; edits undone
 * back to how they were saved leave it saved. Before typesetting, closing, quitting or reading the
 * PDF again, the user is asked to save the annotations, not to save them, or to cancel the action. "Don't Save" lets that one action
 * discard the PDF; the PDF stays unsaved until it is actually discarded, so an action that is
 * cancelled later loses nothing.
 */

#import <Quartz/Quartz.h>

NS_ASSUME_NONNULL_BEGIN

// Each action that asks has its own token: "Don't Save" given for one does not let another
// discard the PDF. A typeset run's token is made from its request number.
typedef NSUInteger TSAnnotationToken;
extern const TSAnnotationToken TSAnnotationTokenNone;    // a reload nobody asked for: only a saved PDF
extern const TSAnnotationToken TSAnnotationTokenClose;
extern const TSAnnotationToken TSAnnotationTokenQuit;
extern const TSAnnotationToken TSAnnotationTokenRefresh;
TSAnnotationToken TSAnnotationTokenForTypeset(NSUInteger request);

#pragma mark The state of a PDF

// The annotations of the PDF (the object) changed: an edit, an undo, a redo.
extern NSNotificationName const TSAnnotationsDidChangeNotification;

// An edit made by the user. Not for the changes PDFKit makes when it reads or draws a page.
void TSAnnotationNoteEdit(PDFDocument *_Nullable model);
// The same, telling what the edit was. Once the annotations added are all deleted again, and no other was
// changed, the PDF is as it was before they were added, also for whether it is unsaved (Issue #123).
// The annotation was put on the page, whose annotations were `orderBefore`; or taken off it.
void TSAnnotationNoteAddition(PDFDocument *_Nullable model, PDFAnnotation *annotation, PDFPage *page, NSArray<PDFAnnotation *> *orderBefore);
void TSAnnotationNoteRemoval(PDFDocument *_Nullable model, PDFAnnotation *annotation, PDFPage *page, NSArray<PDFAnnotation *> *orderBefore);
// Nothing but this annotation was changed. With nil, a change of an annotation not known.
void TSAnnotationNoteChange(PDFDocument *_Nullable model, PDFAnnotation *_Nullable annotation);
NSUInteger TSAnnotationEditGeneration(PDFDocument *_Nullable model);
BOOL TSAnnotationIsDirty(PDFDocument *_Nullable model);
// All the pages were written as they were at edit generation `generation`.
void TSAnnotationNoteFullSave(PDFDocument *model, NSUInteger generation);
// The annotations as they are now, as a number: Undo and Redo bring back the number they had, so a
// PDF taken back to how it was saved is saved again. Restoring counts as a change for "Don't Save".
NSUInteger TSAnnotationContent(PDFDocument *_Nullable model);
void TSAnnotationRestoreContent(PDFDocument *_Nullable model, NSUInteger content);
/// No earlier content comes back, as when the Undo history of the annotations is dropped: what was added to each is not kept.
void TSAnnotationForgetAdditions(PDFDocument *_Nullable model);
// The edit about to be made loses something Undo cannot bring back: only a save after it makes the PDF saved again.
void TSAnnotationNoteLoss(PDFDocument *_Nullable model);

// "Don't Save" for the action with this token, at the current edit generation.
void TSAnnotationApproveDiscard(PDFDocument *model, TSAnnotationToken token);
// Taken back when the action stops before it discards the PDF; only the action's own.
void TSAnnotationRevokeDiscard(PDFDocument *_Nullable model, TSAnnotationToken token);
// Whether the action with this token may discard the PDF: it is saved, or "Don't Save" was
// chosen for this action and nothing changed since.
BOOL TSAnnotationMayDiscard(PDFDocument *_Nullable model, TSAnnotationToken token);

// The question or the save is under way: other actions on the PDF are refused meanwhile.
BOOL TSAnnotationIsBusy(PDFDocument *_Nullable model);
void TSAnnotationSetBusy(PDFDocument *model, BOOL busy);

// A typeset run that may replace the PDF keeps it from being edited until it ends.
void TSAnnotationLockEditing(PDFDocument *model, TSAnnotationToken owner);
// Only the run that locked it unlocks it.
void TSAnnotationUnlockEditing(PDFDocument *_Nullable model, TSAnnotationToken owner);
TSAnnotationToken TSAnnotationEditingLockOwner(PDFDocument *_Nullable model);
BOOL TSAnnotationEditingAllowed(PDFDocument *_Nullable model);

#pragma mark Files

// The same file, also through a symbolic link or another case of the name.
BOOL TSAnnotationSameFile(NSURL *a, NSURL *b);
// The name proposed for the annotated copy of the PDF named `name`: "paper-Annotated.pdf", or
// "paper-AnnotatedPages.pdf" for the pages with annotations only. The copy of a copy gets a
// number instead of a second suffix, the next one not taken in `directory`: "paper-Annotated-2.pdf".
NSString *TSAnnotationCopyName(NSString *name, BOOL allPages, NSURL *_Nullable directory);
// `directory` holds `file`, at any depth: removing it removes the file.
BOOL TSAnnotationDirectoryHoldsFile(NSURL *directory, NSURL *file);
// The paths of `candidates` that neither are nor hold one of `protectedFiles`. NO when a
// protected file that exists cannot be identified: then nothing may be removed.
BOOL TSAnnotationFilterProtected(NSArray<NSString *> *candidates, NSArray<NSURL *> *protectedFiles,
                                 NSArray<NSString *> *_Nullable *_Nonnull kept);

// Writes all the pages, and records the edit generation they were written at.
// Writes a PDF through a file of another name, checked before it takes the place of the file at url.
BOOL TSAnnotationWriteVerified(PDFDocument *document, NSURL *url, BOOL (^ _Nullable mayReplace)(NSURL *url));
BOOL TSAnnotationWriteAllPages(PDFDocument *model, NSURL *url, BOOL (^ _Nullable mayReplace)(NSURL *url));
/// The same with the pages turned as given by TSAnnotationRotations, not as they are turned in the Preview.
BOOL TSAnnotationWriteAllPagesTurned(PDFDocument *model, NSURL *url, NSArray<NSNumber *> *_Nullable rotations,
                                     BOOL (^ _Nullable mayReplace)(NSURL *url));
NSArray<NSNumber *> *TSAnnotationRotations(PDFDocument *document);

/// A file as it was written: whether it still is that file, with that content.
@interface TSAnnotationWrittenFile : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSURL *url;
@property (nonatomic, readonly, getter=isUnchanged) BOOL unchanged;
/// There is still a file at its place, or it was renamed or moved, but not to the Trash.
@property (nonatomic, readonly, getter=isKept) BOOL kept;
@end

/// The file all the pages were last written to by TSAnnotationWriteAllPages.
TSAnnotationWrittenFile *_Nullable TSAnnotationSavedFile(PDFDocument *_Nullable model);
/// The file the annotations were saved to is gone, or another's: they are unsaved again, also after Undo.
void TSAnnotationForgetSave(PDFDocument *_Nullable model);

#pragma mark The question

typedef NS_ENUM(NSInteger, TSAnnotationAnswer) {
    TSAnnotationAnswerSave,
    TSAnnotationAnswerDontSave,
    TSAnnotationAnswerCancel,
};

typedef NS_ENUM(NSInteger, TSAnnotationGuardResult) {
    TSAnnotationGuardContinue,          // nothing to lose, or saved: go on
    TSAnnotationGuardDiscardApproved,   // "Don't Save": go on, the action may discard the PDF
    TSAnnotationGuardCancelled,         // the user cancelled, or the save did not happen
    TSAnnotationGuardRefused,           // could not ask (busy, or no one to ask)
};

static inline BOOL TSAnnotationGuardGoesOn(TSAnnotationGuardResult result)
{
    return result == TSAnnotationGuardContinue || result == TSAnnotationGuardDiscardApproved;
}

@protocol TSAnnotationGuardUI <NSObject>
// Without cancellable, the question offers only Save and Don't Save.
- (TSAnnotationAnswer)askToSaveAnnotationsOf:(NSString *)name cancellable:(BOOL)cancellable;
// nil when the user cancels.
- (nullable NSURL *)chooseURLWithName:(NSString *)name inDirectory:(nullable NSURL *)directory;
// The chosen file is one the action would replace or remove.
- (void)reportForbiddenURL:(NSURL *)url;
- (void)reportFailureToWriteURL:(NSURL *)url;
@optional
// The chosen file is one TeXShop never writes (an original it shows, TSAnnotationSaveTarget
// isProtected). Without it, reportForbiddenURL: tells.
- (void)reportProtectedURL:(NSURL *)url;
@end

// Where the annotations are saved.
@interface TSAnnotationSaveTarget : NSObject
@property (copy) NSString *shownName;               // the PDF named in the question
@property (copy) NSString *fileName;                // the name proposed in the save panel
@property (copy, nullable) NSURL *directory;
@property (copy) NSArray<NSURL *> *forbiddenURLs;  // files the action would replace
// Files never written, asked about when the file is chosen, as they may change meanwhile.
@property (copy, nullable) BOOL (^isProtected)(NSURL *url);
@property (copy, nullable) NSURL *savedURL;         // set when the save succeeded
@property BOOL cancellable;                         // NO: the action goes on whatever happens; YES by default
@end

// Asks if the PDF is unsaved, and saves it when asked to. Synchronous: the question and the
// save panel are modal for the application. The caller has put the text being edited into its
// annotation already.
TSAnnotationGuardResult TSAnnotationGuardRun(PDFDocument *_Nullable model, TSAnnotationToken token, BOOL interactive,
                                             TSAnnotationSaveTarget *target, id<TSAnnotationGuardUI> ui);

NS_ASSUME_NONNULL_END
