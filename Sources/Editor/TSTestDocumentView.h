// SPDX-License-Identifier: GPL-2.0-or-later
// A test document: a short LaTeX text, colored and set as a source window shows it, to try a macro (the macro
// editor's Test) or a command of the LaTeX Panel on. The text can be edited; it is not saved, and a new view starts
// with the sample again.
#import <AppKit/AppKit.h>

@class TSAdvancedFindFieldStyle;

NS_ASSUME_NONNULL_BEGIN

/// Inserts `string` in `textView` as a source inserts a macro or a command of the LaTeX Panel: #SEL# becomes the
/// selected text, #PASTE# the text on the clipboard, and the insertion point goes where #INS# was (after the text
/// without it). `filter`, when given, changes the text after that (the backslashes into yens of the Japanese
/// encodings). The change goes through the view's shouldChangeTextInRange: and didChangeText, so it is undone as one
/// change, named `undoActionName`. NO when the view refused it.
FOUNDATION_EXPORT BOOL TSInsertSpecialText(NSTextView *textView, NSString *string, NSString *_Nullable undoActionName,
                                           NSString *_Nonnull (^_Nullable filter)(NSString *text));

NS_SWIFT_NAME(TestDocumentView)
@interface TSTestDocumentView : NSView

/// The text first shown: a section of LaTeX with math, as a source has it, commands beginning with a backslash.
@property (class, nonatomic, readonly, copy) NSString *sampleText;
/// What is selected in the sample at first (a^2 + b^2 in the first $a^2 + b^2 = c^2$), so that #SEL# has text.
@property (class, nonatomic, readonly) NSRange sampleSelectedRange;

/// How the source of a light or a dark window looks: its font, theme colors and syntax coloring (TSAppDelegate sets
/// it). Without it, the view takes +[TSAdvancedFindFieldStyle styleForAppearance:].
@property (class, nonatomic, copy, nullable) TSAdvancedFindFieldStyle *_Nullable (^styleProvider)(BOOL dark);

/// The scroll view, which fills the view, and the text view in it, with an undo manager of its own.
@property (nonatomic, readonly) NSScrollView *scrollView;
@property (nonatomic, readonly) NSTextView *textView;
/// The style now applied (for the light or dark appearance of the view).
@property (nonatomic, readonly, nullable) TSAdvancedFindFieldStyle *style;

- (instancetype)initWithFrame:(NSRect)frame NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/// The sample again, with its selection, and nothing to undo.
- (void)resetText;
/// Inserts a macro or a command of the LaTeX Panel as a source window does (TSInsertSpecialText), the commands
/// beginning with the source's character for them, and makes the text view the first responder so that ⌘Z undoes it.
/// NO when nothing was inserted.
- (BOOL)insertSpecial:(NSString *)string undoActionName:(nullable NSString *)undoActionName;
/// Takes the style for the view's appearance again (the view does this itself when the appearance, the theme, the
/// source font or the settings of syntax coloring change).
- (void)updateStyle;
/// Scrolls the text so that the selection, which #SEL# takes, is in sight, after the view has been laid out.
- (void)scrollSelectionToVisible;

@end

NS_ASSUME_NONNULL_END
