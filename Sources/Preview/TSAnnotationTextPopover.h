// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationTextPopover.h
 *
 * Edits the text of a text annotation (FreeText), of a note (Text, the Popup tool) or of a
 * commented highlight, underline or strikethrough in a popover from the annotation toolbar, and
 * shows the text of a note or a comment for reading at its icon.
 * PDFKit's own view of a note is not used (Issue #123): it is small, differs with macOS, stays
 * on the page on some of them, and what is typed there goes past Undo and the unsaved state.
 * The popover is bound to the annotation it was opened for, so its text
 * goes there or nowhere. When it closes is decided in one place (Issue #49 spec §3.6.3):
 * - something that makes the binding useless discards at once;
 * - a click outside the popover commits only after what the click started is over,
 *   so a click that hides the bar or ends the split discards first;
 * - saving the annotations commits first, because the save panel runs modally.
 */

#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TSAnnotationTextFinish) {
    TSAnnotationTextFinishCommit,        // OK, Command-Return, the text button, or before saving
    TSAnnotationTextFinishCancel,        // Escape
    TSAnnotationTextFinishDiscard,       // the binding is no longer useful
    TSAnnotationTextFinishOutsideClick,  // a click outside, once what it started is over
};

/// The size of the text in the popover, unless Settings has another one for notes.
FOUNDATION_EXPORT CGFloat const TSAnnotationTextFontSize;

/// How the text of a note is shown; the PDF holds the text alone.
@interface TSAnnotationNoteStyle : NSObject
- (instancetype)initWithFont:(NSFont *)font textColor:(NSColor *)textColor backgroundColor:(NSColor *)backgroundColor NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, strong, readonly) NSFont *font;
@property (nonatomic, strong, readonly) NSColor *textColor;
@property (nonatomic, strong, readonly) NSColor *backgroundColor;
@end

@interface TSAnnotationTextPopover : NSViewController

/// YES for the annotations whose text the popover edits: text, text with a background, notes and comments.
+ (BOOL)canEditAnnotation:(nullable PDFAnnotation *)annotation;
/// YES for a note: an icon on the page whose text is read by clicking it.
+ (BOOL)isNote:(nullable PDFAnnotation *)annotation;
/// YES for a highlight, an underline or a strikethrough with a text or a popup of its own, as
/// other applications write them: PDFKit shows a small icon beside it, which opens the text.
+ (BOOL)isComment:(nullable PDFAnnotation *)annotation;
/// The comment of each icon PDFKit has on a page, in the order of the icons.
+ (NSArray<PDFAnnotation *> *)commentsOfIconsOnPage:(PDFPage *)page;
/// Where the icon of a note or a comment is on its page.
+ (NSRect)iconPlaceOf:(PDFAnnotation *)annotation;

@property (nonatomic, readonly) BOOL shown;
@property (nonatomic, weak, readonly, nullable) PDFView *boundView;
@property (nonatomic, weak, readonly, nullable) PDFAnnotation *boundAnnotation;

/// Opens the popover under a control for the annotation selected in a view.
- (void)showForAnnotation:(PDFAnnotation *)annotation inView:(PDFView *)view relativeToView:(NSView *)anchor;
/// Opens the popover at the icon of a note or a comment, to read its text.
- (void)showNoteForReading:(PDFAnnotation *)note inView:(PDFView *)view;
@property (nonatomic, readonly) BOOL readOnly;
/// The font of notes in Settings or the colors of the theme changed: an open note follows.
- (void)updateNoteStyle;
/// Closes the popover for a reason; only the first reason after it opened counts.
- (void)finishWithReason:(TSAnnotationTextFinish)reason;

/// Saving is about to start: what is shown goes into the annotation first.
- (void)commitBeforeSaving;
/// Text typed into the popover for an annotation of this PDF and not written into it yet.
- (BOOL)hasUncommittedTextForDocument:(PDFDocument *)document;
/// The view's PDF was replaced, or the view stops being a part of the Preview.
- (void)discardIfBoundToView:(PDFView *)view;
/// The annotation is about to be removed from its page.
- (void)discardIfBoundToAnnotation:(PDFAnnotation *)annotation;
/// A click outside a popover has started a drag of an annotation: the text the click keeps is
/// written now, before the drag, rather than when the click is over.
+ (void)finishPendingOutsideClicks;

// For tests.
@property (nonatomic, readonly) NSTextView *textView;
@property (nonatomic, readonly) NSSegmentedControl *alignmentControl;
@property (nonatomic, readonly) NSButton *okButton;
/// What the event monitor does with a click outside the popover: schedule the commit.
- (void)noteOutsideClick;
/// The scheduled commit, run once what the click started is over.
- (void)outsideClickIsOver;

@end

NS_ASSUME_NONNULL_END
