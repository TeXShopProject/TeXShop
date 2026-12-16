// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN

// Placeholders shown as tokens: rounded pills with a title, in the key binding
// list of Settings › Keyboard and in the contents of the macro editor. The text
// keeps the placeholder as it is written (#SEL#, #FILEPATH#…); only its display
// is a token.

/// What a placeholder stands for: #SEL#, #INS#, #PASTE#, a line break, a tab and the mark • (key bindings and TeX
/// macros), and the paths and the name that an AppleScript macro is given (#FILEPATH# and the others).
NSString *TSPlaceholderTokenTitle(NSString *symbol);

/// The size of the token of `title` in text of `font`.
NSSize TSPlaceholderTokenSize(NSString *title, NSFont *font);

/// Draws the token of `title` for text of `font` into `rect` (as large as TSPlaceholderTokenSize).
void TSDrawPlaceholderToken(NSString *title, NSFont *font, NSRect rect);
/// The same with the label in `labelColor` (where a match of Highlight All shows its text in one color).
void TSDrawPlaceholderTokenWithLabelColor(NSString *title, NSFont *font, NSRect rect, NSColor *labelColor);

/// The token of `title` as an image, for an attachment or a label.
NSImage *TSPlaceholderTokenImage(NSString *title, NSFont *font);

/// What Insert adds, in the order of its menu, for the key bindings and the LaTeX Panel's settings alike: #SEL#,
/// #INS#, #PASTE#, a line break, a tab and the mark •.
NSArray<NSString *> *TSPlaceholderInsertSymbols(void);
/// The slots of a file dropped on the source, in the order of Insert: the path from the source's folder (%r), the full
/// path (%F), the name (%f), the name without its extension (%n) and the extension (%e).
NSArray<NSString *> *TSDroppedFileSlotSymbols(void);
/// A mark with a note, as Insert adds it: •‹›.
NSString *TSPlaceholderMarkWithNote(void);
/// Adds the items of Insert to `menu`: the symbols of TSPlaceholderInsertSymbols by their token titles, a separator
/// before the line break and another before the mark, then Mark with Note. Each item has what it adds as its
/// represented object. Nothing without a menu.
void TSAddPlaceholderInsertItems(NSMenu *_Nullable menu, id _Nullable target, SEL _Nullable action);

/// The symbols of TSPlaceholderInsertSymbols that a dropped file can use: all but #SEL#, since a drop puts the
/// insertion point where the file is dropped and leaves nothing selected.
NSArray<NSString *> *TSDroppedFilePlaceholderSymbols(void);
/// Adds the items of Insert for what a dropped file inserts: the slots of TSDroppedFileSlotSymbols first, a separator,
/// then the items of TSAddPlaceholderInsertItems but Selection (TSDroppedFilePlaceholderSymbols).
void TSAddDroppedFileInsertItems(NSMenu *_Nullable menu, id _Nullable target, SEL _Nullable action);

NS_ASSUME_NONNULL_END
