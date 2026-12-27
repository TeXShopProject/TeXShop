// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationTextPopover.h
 *
 * Edits the text of a text annotation (FreeText), of a note (Text, the Popup tool) or of a
 * commented highlight, underline or strikethrough in a small window over the Preview, and
 * shows the text of a note or a comment for reading in a popover at its icon.
 * PDFKit's own view of a note is not used (Issue #123): it is small, differs with macOS, stays
 * on the page on some of them, and what is typed there goes past Undo and the unsaved state.
 * The window can be moved and resized, and stays open while the PDF is scrolled, searched and
 * copied from. It is bound to the annotation it was opened for, so its text goes there or
 * nowhere:
 * - OK, and whatever ends the editing of that annotation (saving, leaving edit mode, closing the
 *   bar or the Preview), keeps the text;
 * - Cancel, Escape and the close button drop it, after a question when it was changed;
 * - another PDF in the Preview, or the annotation taken off its page, makes the binding useless.
 */

#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TSAnnotationTextFinish) {
    TSAnnotationTextFinishCommit,        // OK, Command-Return, the text button, or before saving
    TSAnnotationTextFinishCancel,        // Cancel, Escape or the close button, once the question is answered
    TSAnnotationTextFinishDiscard,       // the binding is no longer useful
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

/// Opens the window under a control for the annotation selected in a view.
- (void)showForAnnotation:(PDFAnnotation *)annotation inView:(PDFView *)view relativeToView:(NSView *)anchor;
/// Opens the popover at the icon of a note or a comment, to read its text.
- (void)showNoteForReading:(PDFAnnotation *)note inView:(PDFView *)view;
@property (nonatomic, readonly) BOOL readOnly;
/// The window goes on with the keyboard.
- (void)bringToFront;
/// The font of notes in Settings or the colors of the theme changed: an open note follows.
- (void)updateNoteStyle;
/// Drops the text; asks first when it was changed.
- (void)cancel:(nullable id)sender;
/// Closes for a reason, without a question; only the first reason after it opened counts.
- (void)finishWithReason:(TSAnnotationTextFinish)reason;

/// Saving is about to start: what is shown goes into the annotation first.
- (void)commitBeforeSaving;
/// The annotation may have another text or alignment, as after Undo: shown, unless something was typed.
- (void)annotationMayHaveChanged;
/// The owner goes away: the window for writing is closed and released.
- (void)letGoOfPanel;
/// Text typed into the popover for an annotation of this PDF and not written into it yet.
- (BOOL)hasUncommittedTextForDocument:(PDFDocument *)document;
/// The view's PDF was replaced, or the view stops being a part of the Preview.
- (void)discardIfBoundToView:(PDFView *)view;
/// The annotation is about to be removed from its page.
- (void)discardIfBoundToAnnotation:(PDFAnnotation *)annotation;

// For tests.
@property (nonatomic, readonly) NSTextView *textView;
@property (nonatomic, readonly) NSSegmentedControl *alignmentControl;
@property (nonatomic, readonly) NSButton *okButton;
@property (nonatomic, readonly) NSButton *cancelButton;
@property (nonatomic, readonly) NSButton *showButton;
@property (nonatomic, readonly, nullable) NSPanel *panel;
/// Asks whether to discard the changes and calls back with the answer.
@property (nonatomic, copy) void (^askToDiscard)(void (^answer)(BOOL discard));

@end

NS_ASSUME_NONNULL_END
