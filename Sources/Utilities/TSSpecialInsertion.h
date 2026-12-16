// SPDX-License-Identifier: GPL-2.0-or-later
// What the LaTeX Panel, the TeX macros, the Matrix panel and a drop of a file insert into a source: a template, read
// once from the left for #SEL# (the selection), #PASTE# (the clipboard) and #INS# (where the insertion point goes),
// and for the slots %F, %f, %n, %e and %r of a drop; and data (the selection, the clipboard, the cells and the
// brackets typed in the Matrix panel, the names of a file dropped, the source in a PDF dropped), put in as it is.
// Key bindings keep their own way (insertSpecialNonStandard:undoKey:).
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// A piece of what is inserted: of the template, read for the marks, or data, put in as it is.
@interface TSSpecialInsertionPiece : NSObject
+ (instancetype)templatePiece:(NSString *)text;
+ (instancetype)dataPiece:(NSString *)text;
- (instancetype)init NS_UNAVAILABLE;
@property (readonly, copy) NSString *text;
@property (readonly) BOOL isTemplate;
@end

/// What is inserted, the pieces in their order. Template pieces next to each other are read as one; a piece of data
/// (even an empty one) is never read with them, so no mark is made of a template piece and data.
@interface TSSpecialInsertionTemplate : NSObject
- (instancetype)initWithPieces:(NSArray<TSSpecialInsertionPiece *> *)pieces
						 slots:(nullable NSDictionary<NSString *, NSString *> *)slots NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
/// A template of one piece, read for the marks: a command of the LaTeX Panel, a macro.
+ (instancetype)templateWithString:(NSString *)string;
/// Data alone, put in as it is: the source in a PDF dropped.
+ (instancetype)templateWithData:(NSString *)data;
@property (readonly, copy) NSArray<TSSpecialInsertionPiece *> *pieces;
/// The slots of a drop (%F, %f, %n, %e, %r) and what goes in each, read in the template as the marks are.
@property (readonly, copy) NSDictionary<NSString *, NSString *> *slots;
/// The pieces as one string, as they were joined before (the template pieces as they are).
@property (readonly, copy) NSString *joinedString;
@end

/// The text to insert, and where the insertion point goes in it (UTF-16; the end of the text when the template has no
/// #INS#).
@interface TSSpecialInsertionResult : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (readonly, copy) NSString *text;
@property (readonly) NSUInteger insertionPoint;
/// Whether the template had an #INS#: the insertion point is at the end of the text both when it had none and when
/// its #INS# was last.
@property (readonly) BOOL hasInsertionMark;
@end

/// The template read once from the left, matching #SEL#, #PASTE# and #INS# (and the slots) code unit by code unit, the
/// mark that begins first taken where two would overlap; #SEL# becomes the selection, #PASTE# what `clipboard` gives
/// (asked once, and only for a #PASTE#), the first #INS# the insertion point (a later one stays as it is), a slot its
/// value. Data is put in as it is. `filter` is applied to all the text (the yen mode), the insertion point being where
/// the first #INS# is in the text filtered.
FOUNDATION_EXPORT TSSpecialInsertionResult *TSExpandSpecialInsertion(TSSpecialInsertionTemplate *insertion, NSString *selection,
																	  NSString *(^_Nullable clipboard)(void),
																	  NSString *(^_Nullable filter)(NSString *text));

/// Several insertions put in one after another as one: the files dropped at once. Each is read for its own marks and
/// slots as it would be alone (the clipboard asked once for all), a line break put between two when the first does not
/// end with one; the insertion point goes where the first #INS# of them is, else at the end. One insertion is given back
/// as it is.
FOUNDATION_EXPORT TSSpecialInsertionTemplate *TSJoinedSpecialInsertion(NSArray<TSSpecialInsertionTemplate *> *insertions,
																	   NSString *selection,
																	   NSString *(^_Nullable clipboard)(void));

/// The clipboard's text as #PASTE# puts it in: empty when there is none, with LF line endings when ConvertLF is on.
FOUNDATION_EXPORT NSString *TSSpecialInsertionClipboardText(void);

/// Inserts into a text view in place of its selection, as one change to undo (the text, the selection and the
/// insertion point), with `undoKey` as the name of the action. YES when the text view let the text change and it was
/// inserted, even if what was inserted is empty.
FOUNDATION_EXPORT BOOL TSInsertSpecialIntoTextView(NSTextView *textView, TSSpecialInsertionTemplate *insertion,
												   NSString *_Nullable undoKey, NSString *(^_Nullable filter)(NSString *text));

/// What a document tells the sender of a notice asking to insert (completionpanel, matrixpanel), under
/// TSSpecialInsertionOutcomeKey of the notice's userInfo: whether one inserted it.
@interface TSSpecialInsertionOutcome : NSObject
@property BOOL inserted;
@end

FOUNDATION_EXPORT NSString *const TSSpecialInsertionOutcomeKey;
/// The window a notice asking to insert is for, under this key of its userInfo: the document whose source window (or
/// one window with the source) it is inserts, whatever window is in front. Without it, the document whose source
/// window is the main window inserts.
FOUNDATION_EXPORT NSString *const TSSpecialInsertionTargetWindowKey;

NS_ASSUME_NONNULL_END
