// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

// What a file dropped on the source inserts, by its extension (Settings › Editor › Dropping Files).
//
// The setting DroppedFileInsertions is an array of dictionaries, each with Extensions (the extensions separated by
// spaces, such as "pdf png") and Insertion (the text inserted, with the slots %r, %F, %f, %n and %e and the marks of
// TSSpecialInsertion.h). The last one, whose Extensions is "*", is used for files that no other row names. Its
// default comes from FactoryDefaults.plist.
FOUNDATION_EXPORT NSString *const TSDroppedFileInsertionsKey;

/// One row: the extensions it is used for, or the row of other files, and what it inserts.
@interface TSDroppedFileInsertion : NSObject
/// The extensions, lowercase without a dot, each once; empty for the row of other files.
@property (copy, readonly) NSArray<NSString *> *extensions;
@property (readonly, getter=isOther) BOOL other;
@property (copy, readonly) NSString *insertion;
- (instancetype)initWithExtensions:(NSArray<NSString *> *)extensions insertion:(NSString *)insertion;
+ (instancetype)otherWithInsertion:(NSString *)insertion;
/// The extensions as the list shows them: separated by spaces.
@property (copy, readonly) NSString *extensionsText;
- (instancetype)init NS_UNAVAILABLE;
@end

/// The extensions in `text`: separated by spaces or commas, a leading dot and case dropped, each once, in order.
NSArray<NSString *> *TSDroppedFileExtensionsFromText(NSString *text);

/// The rows of a saved value. A row that is not a dictionary of two strings, or that names no extension, is left out;
/// an extension named by an earlier row is left out of a later one. The row of other files is always the last, once;
/// without one, it inserts \input{%r} and a line break.
NSArray<TSDroppedFileInsertion *> *TSDroppedFileInsertionsFromPropertyList(id _Nullable propertyList);
/// The value to save for `rows`.
NSArray<NSDictionary<NSString *, NSString *> *> *TSDroppedFileInsertionsPropertyList(NSArray<TSDroppedFileInsertion *> *rows);

/// The rows in `defaults`. A saved value that gives neither a row with an extension nor the row of other files gives the registered rows, and one without the
/// row of other files takes the registered row of other files.
NSArray<TSDroppedFileInsertion *> *TSDroppedFileInsertionsInDefaults(NSUserDefaults *defaults);
/// Saves `rows` in `defaults`; rows equal to the registered default remove the saved value.
void TSSaveDroppedFileInsertions(NSArray<TSDroppedFileInsertion *> *rows, NSUserDefaults *defaults);

/// What the row naming `extension` inserts; nil when no row names it.
NSString *_Nullable TSDroppedFileInsertionForExtension(NSArray<TSDroppedFileInsertion *> *rows, NSString *extension);
/// What the row of other files inserts.
NSString *TSDroppedFileOtherInsertion(NSArray<TSDroppedFileInsertion *> *rows);

/// Set once the items of the Drag & Drop submenu of the Macros menu have been moved into the rows (TSMoveDragAndDropMacros).
FOUNDATION_EXPORT NSString *const TSDragAndDropMacrosMovedKey;

/// The rows with the items of the Drag & Drop submenus of `macros` (the Macros menu as TSMacroMenuController reads it),
/// which a drop used before these rows: an item named after an extension, such as .pdf, takes the extension out of its
/// row into a row of its own (items with the same text in one row), and the item .* gives the text of the row of other
/// files. As before, the first item of a name counts, and a name that no file's extension could match (with capitals or
/// a second dot) is left out, as is a name the rows would read as other extensions (with a space or a comma). `rows`
/// themselves when there is no such item.
NSArray<TSDroppedFileInsertion *> *TSDroppedFileInsertionsTakingMacros(NSArray<TSDroppedFileInsertion *> *rows,
                                                                      NSDictionary<NSString *, id> *_Nullable macros);
/// The macros of every engine in `folder` that has them, those of LaTeX first, then plain TeX, BibTeX, MakeIndex and
/// MetaPost, a file that `isMissing` (TSLibraryPathIsMissing) leaves out; nil when a file is there that cannot be read or
/// that `check` does not pass now (it may be being saved or be a link to a file that is away; the next launch tries again).
NSArray<NSDictionary<NSString *, id> *> *_Nullable TSDragAndDropMacroSets(NSString *folder, BOOL (^check)(NSData *data),
                                                                        BOOL (^isMissing)(NSString *path));
/// Once: the rows of `defaults` saved with the items of the Drag & Drop submenus of `macroSets` (TSDragAndDropMacroSets),
/// so that a drop inserts what it did; for an extension that the engines give different texts, the first counts. Nothing
/// is done while the macros could not be read (nil).
void TSMoveDragAndDropMacros(NSUserDefaults *defaults, NSArray<NSDictionary<NSString *, id> *> *_Nullable macroSets);

NS_ASSUME_NONNULL_END
