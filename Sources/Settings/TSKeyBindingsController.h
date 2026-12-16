// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN
// The key binding list in Settings › Keyboard. Each change is written to
// autocompletion.plist, autocompletionDisplayOrder.plist and
// autocompletionPaste.plist at once and takes effect in open documents;
// Edit › Undo restores the previous list.
//
// A row checked in the Paste column is also applied to pasted text. A row whose
// output has #SEL#, #INS#, #PASTE# or a mark cannot be checked: its box is off
// and dimmed, and a check saved before is dropped when the output is saved.
//
// Output strings keep their file format. In the table, #SEL#, #INS#, #PASTE#,
// •, line breaks and tabs are shown as tokens; Insert adds them, the help
// button lists them, and copying an output string copies the file text.
// An input character is a single character; longer ones from a file are kept.
@interface TSKeyBindingsController : NSViewController
@property (readonly) NSTableView *tableView;
@property (readonly) NSPopUpButton *insertButton;
@property (readonly) NSButton *symbolsButton;
// The output strings as written to the file, in display order.
@property (readonly) NSArray<NSString *> *keys;
@property (readonly) NSArray<NSString *> *values;
// The input characters checked in the Paste column, as written to the file.
@property (readonly) NSArray<NSString *> *pasteKeys;
- (void)reloadFromGlobalData;
- (IBAction)add:(nullable id)sender;
- (IBAction)delete:(nullable id)sender;
- (IBAction)insertSymbol:(nullable id)sender;
- (IBAction)showSymbols:(nullable id)sender;
// Asks before an input character replaces another row's; the default shows
// the confirmation sheet on the Settings window.
- (void)askToReplaceKey:(NSString *)key completion:(void (^)(BOOL replace))completion;
// The view shown by the help button; also used for screenshots.
- (NSView *)makeSymbolListView;
// Tokens for symbols, and the file text for tokens.
+ (NSAttributedString *)displayStringForOutput:(NSString *)output font:(NSFont *)font;
// The same with other symbols as tokens; nil for those of the key bindings.
+ (NSAttributedString *)displayStringForOutput:(NSString *)output font:(NSFont *)font symbols:(nullable NSArray<NSString *> *)symbols;
// The list shown by a help button of symbols: how each of `symbols`, and a mark with a note, is shown and typed.
+ (NSView *)symbolListViewForSymbols:(NSArray<NSString *> *)symbols identifier:(NSString *)identifier;
+ (NSString *)outputForDisplayString:(NSAttributedString *)text;
// The font of an output string.
+ (NSFont *)outputFont;
@end

// Edits an output string, for the key bindings and for what a shape of the LaTeX Panel inserts (Settings › LaTeX
// Panel): copying writes the file text (#SEL#, line breaks), pasting and dropping text show its symbols as tokens, and
// Option-Return and Option-Tab insert a line break or a tab.
@interface TSKeyBindingFieldEditor : NSTextView
// The symbols shown as tokens; nil for those of the key bindings.
@property (copy, nullable) NSArray<NSString *> *symbols;
- (void)insertOutput:(NSString *)output;
@end

// The cell of a field of an output string: one line, edited by a TSKeyBindingFieldEditor.
@interface TSKeyBindingOutputCell : NSTextFieldCell
// The symbols its editor shows as tokens; nil for those of the key bindings.
@property (copy, nullable) NSArray<NSString *> *symbols;
@end
NS_ASSUME_NONNULL_END
