// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationBar.h
 *
 * The annotation toolbar: a band under the toolbar of the Preview window, or of the
 * window that shows the source and the Preview, holding the tools that annotate the
 * PDF of that window's document. It replaces the floating Annotation Panel, so every
 * window shows its own tools and they act on its own document only.
 */

#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>

NS_ASSUME_NONNULL_BEGIN

@class TSAnnotationTextPopover;
@class TSAnnotationNoteStyle;

// The parts of the Preview answer with the annotation selected for editing, and take the
// actions the bar sends them (MyPDFKitView-Annotations.m).
@class TSAnnotationLook;

@protocol TSAnnotationSelecting <NSObject>
- (nullable PDFAnnotation *)selectedAnnotationForEditing;
@optional
// The annotation looks different now: every view that shows its PDF draws it again.
- (void)annotationAppearanceChanged:(PDFAnnotation *)annotation;
// The popover wrote a new text into the annotation, which looked like `before` (Undo brings it back).
- (void)annotationTextChanged:(PDFAnnotation *)annotation from:(TSAnnotationLook *)before content:(NSUInteger)contentBefore;
// An annotation of the view's PDF is about to change: a drag still going on ends first.
- (void)annotationWillChange;
// Scrolls the Preview to the annotation whose text is being written, out from behind the window of the
// text where the PDF allows it. Where the annotation is seen on the screen; empty when it is not.
- (NSRect)showEditedAnnotation:(PDFAnnotation *)annotation clearOfWindow:(NSWindow *)window;
// The font and the colors notes are read and written in.
- (nullable TSAnnotationNoteStyle *)annotationNoteStyle;
- (void)strikeoutAnnotation:(nullable id)sender;
- (void)highlightAnnotation:(nullable id)sender;
- (void)underlineAnnotation:(nullable id)sender;
- (void)squareAnnotation:(nullable id)sender;
- (void)bsquareAnnotation:(nullable id)sender;
- (void)circleAnnotation:(nullable id)sender;
- (void)bcircleAnnotation:(nullable id)sender;
- (void)arrowAnnotation:(nullable id)sender;
- (void)textAnnotation:(nullable id)sender;
- (void)btextAnnotation:(nullable id)sender;
- (void)popupAnnotation:(nullable id)sender;
- (void)showColorPanel:(nullable id)sender;
- (void)showFontPanel:(nullable id)sender;
- (void)removeStreams:(nullable id)sender;
- (void)saveAnnotations:(nullable id)sender;
@end

/// The document whose window shows the bar.
@protocol TSAnnotationBarHost <NSObject>
/// Edit mode of the part of the Preview the tools act on: each part of a split Preview has its own.
@property (nonatomic, readonly) BOOL annotationEditMode;
- (void)setAnnotationEditMode:(BOOL)on;
/// The part of the Preview the tools act on: the active part, or the first part.
- (nullable PDFView *)annotationTargetView;
/// YES for the views of the document's Preview (both parts).
- (BOOL)annotationViewBelongsToHost:(nullable NSResponder *)responder;
/// Sends a tool's action to the target view, which becomes the first responder of its window.
- (void)performAnnotationCommand:(SEL)command;
/// Hides the bar (its close button and the Preview menu item).
- (void)hideAnnotationBar;
/// Whether Save Annotations saves every page, or only the annotated pages.
@property (nonatomic) BOOL annotationSaveAllPages;
@end

@interface TSAnnotationBar : NSTitlebarAccessoryViewController

- (instancetype)initWithHost:(id<TSAnnotationBarHost>)host NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, weak, readonly) id<TSAnnotationBarHost> host;
/// The window the bar is attached to, or nil.
@property (nonatomic, weak, readonly, nullable) NSWindow *attachedWindow;
/// The pane of that window the bar is over, or nil when it spans the window under its toolbar.
@property (nonatomic, weak, readonly, nullable) NSView *attachedPane;
@property (nonatomic, readonly) TSAnnotationTextPopover *textPopover;

/// Puts the bar under the toolbar of a window, moving it from any window it was in.
/// While the bar is shown, the window is at least as wide as the narrowest bar.
- (void)attachToWindow:(NSWindow *)window;
/// Puts the bar over one pane of a window instead, right below the toolbar and as wide as the
/// pane: the Preview side of the window that shows the source and the Preview (#82). The
/// window keeps its minimum size; where the pane is narrow, groups of tools go into ».
/// A nil pane, or one in another window, is the same as attachToWindow:.
- (void)attachToWindow:(NSWindow *)window pane:(nullable NSView *)pane;
/// Takes the bar off its window and gives the window back its minimum size.
- (void)detach;

/// Brings the controls up to date with the host: edit mode, the selected annotation, Save All.
- (void)updateControls;

/// Closes the shared color and font panels if this bar opened them and they still serve this
/// document (see the Issue #49 spec, §3.7). Called when the bar closes or edit mode ends.
- (void)closeSharedPanelsIfOwned;

/// The text button: opens the text of the selected annotation, or brings it to the front when it
/// is open. The text of another annotation that is open is kept first.
- (IBAction)editText:(nullable id)sender;

// For tests: the two layouts and the controls.
@property (nonatomic, readonly) BOOL compact;
@property (nonatomic, readonly) CGFloat fullWidth;
@property (nonatomic, readonly) CGFloat compactWidth;
@property (nonatomic, readonly) NSButton *editModeButton;
@property (nonatomic, readonly) NSArray<NSButton *> *toolButtons;
@property (nonatomic, readonly) NSButton *colorButton;
@property (nonatomic, readonly) NSButton *fontButton;
@property (nonatomic, readonly) NSButton *textButton;
@property (nonatomic, readonly) NSPopUpButton *moreButton;
@property (nonatomic, readonly) NSButton *saveButton;
@property (nonatomic, readonly) NSButton *saveAllCheckBox;
@property (nonatomic, readonly) NSPopUpButton *overflowButton;
@property (nonatomic, readonly) NSButton *closeButton;
@property (nonatomic, readonly) BOOL ownsColorPanel;
@property (nonatomic, readonly) BOOL ownsFontPanel;
/// How many groups of tools are in the bar, from the left; the others are in the menu of ».
@property (nonatomic, readonly) NSUInteger shownToolGroups;
/// YES where not even the edit mode switch fits beside » and close: it is in the menu of ».
@property (nonatomic, readonly) BOOL editModeInMenu;
/// Lays the bar out for a width, as when its window is resized.
- (void)layoutForWidth:(CGFloat)width;

@end

/// The tools of the bar in order: the action each one sends to the Preview, and its name.
typedef struct {
    SEL action;
    __unsafe_unretained NSString *name;
} TSAnnotationTool;
FOUNDATION_EXPORT NSUInteger TSAnnotationToolCount(void);
FOUNDATION_EXPORT TSAnnotationTool TSAnnotationToolAtIndex(NSUInteger index);

NS_ASSUME_NONNULL_END
