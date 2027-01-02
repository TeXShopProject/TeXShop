// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationHistory.h
 *
 * Undo and Redo of what the user does to the annotations of the PDF in the Preview: add, delete,
 * move, resize, change the text, the color or the font. The actions go into the undo history of
 * the Preview (the one of the page turns), so Undo there takes back the last thing done in the
 * Preview. Undo and Redo also bring back the saved state of the annotations (TSAnnotationGuard):
 * annotations taken back to how they were saved count as saved.
 */

#import <Quartz/Quartz.h>

NS_ASSUME_NONNULL_BEGIN

/// To be called before the first annotation of the page changes, comes or goes; later calls do nothing. Reads the texts
/// with a style (/RC) that other apps wrote, for Undo.
void TSAnnotationReadStyledTexts(PDFPage *_Nullable page);

/// What the user can change in an annotation: its place and size, the ends of a line, the
/// quadrilateral of a markup, the text, its alignment, the colors and the font.
@interface TSAnnotationLook : NSObject
+ (instancetype)lookOfAnnotation:(PDFAnnotation *)annotation;
/// Another app may also keep the text with its style (/RC), and would go on showing the old text: it goes when the text
/// is changed here, and Undo puts it back. Where it was not found, the PDF counts as changed until it is saved.
- (void)takeStyledTextOffAnnotation:(PDFAnnotation *)annotation;
- (BOOL)isEqualToLook:(nullable TSAnnotationLook *)other;
/// Only the bounds differ.
- (BOOL)differsOnlyInPlaceFrom:(TSAnnotationLook *)other;
/// Writes into the annotation what differs from how it is.
- (void)applyToAnnotation:(PDFAnnotation *)annotation;
@property (nonatomic, readonly) NSRect bounds;
/// The corners of the lines of a markup, from the origin of its bounds.
@property (nonatomic, readonly, copy, nullable) NSArray<NSValue *> *quadrilateralPoints;
@end

typedef NS_ENUM(NSInteger, TSAnnotationChangeKind) {
    TSAnnotationChangeMove,
    TSAnnotationChangeResize,
    TSAnnotationChangeText,
    TSAnnotationChangeColor,
    TSAnnotationChangeFont,
};

/// The Preview part that adds the actions and the one that undoes them.
@protocol TSAnnotationHistoryView <NSObject>
/// The undo history of the Preview (shared by the parts of a split Preview).
- (nullable NSUndoManager *)annotationUndoManager;
/// The annotation is about to go off its page: no part keeps it selected, and text being edited for
/// it is dropped.
- (void)annotationHistoryWillRemove:(PDFAnnotation *)annotation;
/// The annotation came back or changed: every part draws it as it is, and the part that undid or
/// redid selects it.
- (void)annotationHistoryShow:(PDFAnnotation *)annotation;
@end

/// The part that undoes or redoes, while it does: the actions show their annotation there.
void TSAnnotationHistorySetActingView(id<TSAnnotationHistoryView> _Nullable view);

/// The annotation was put on its page. `contentBefore` is TSAnnotationContent before the edit.
void TSAnnotationHistoryRecordAdd(id<TSAnnotationHistoryView> view, PDFAnnotation *annotation, NSUInteger contentBefore);
/// The annotation was taken off `page`, whose annotations were `orderBefore`.
void TSAnnotationHistoryRecordDelete(id<TSAnnotationHistoryView> view, PDFAnnotation *annotation, PDFPage *page,
                                     NSArray<PDFAnnotation *> *orderBefore, NSUInteger contentBefore);
/// The annotation changed from `before` to how it is now: its modification date becomes now, and Undo
/// brings back the date it had. Its author stays. Color and font changes of the same
/// annotation that follow each other closely are one action, as the panels send many.
void TSAnnotationHistoryRecordChange(id<TSAnnotationHistoryView> view, PDFAnnotation *annotation,
                                     TSAnnotationLook *before, TSAnnotationChangeKind kind, NSUInteger contentBefore);

/// The PDF is no longer shown, or its annotations changed in a way that cannot be undone: its
/// actions leave the history.
void TSAnnotationHistoryForget(NSUndoManager *_Nullable undoManager, PDFDocument *_Nullable document);
/// The PDFs not among `shown` leave the history.
void TSAnnotationHistoryForgetAllBut(NSUndoManager *_Nullable undoManager, NSArray<PDFDocument *> *shown);
/// Whether the next Undo (or Redo) of the history is one of the annotations.
BOOL TSAnnotationHistoryIsNext(NSUndoManager *_Nullable undoManager, BOOL redo);
/// The name of an action, as Undo and Redo show it in the Edit menu.
NSString *TSAnnotationHistoryActionName(TSAnnotationChangeKind kind);
NSString *TSAnnotationHistoryAddName(void);
NSString *TSAnnotationHistoryDeleteName(void);

/// Puts the annotations of the page in the order `order` with as few changes as can be: from the
/// first one out of place, they are taken off and put back in that order. PDFKit puts a note's
/// popup on the page with the note; one that `order` does not have is taken off again.
void TSAnnotationArrangePage(PDFPage *page, NSArray<PDFAnnotation *> *order);

/// Takes an annotation off its page and puts it back in its place, with those over it: PDFKit draws them anew,
/// and makes the icons of their texts again.
void TSAnnotationPutOnPageAgain(PDFAnnotation *annotation);

/// Puts those of the annotations that are on the page there again, with those over them, and the others on
/// it and off once more, so that the view that draws the changes of the page draws it as it is now.
void TSAnnotationsDrawAnew(NSArray<PDFAnnotation *> *annotations, PDFPage *page);

NS_ASSUME_NONNULL_END
