// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface TSThemeFileStore : NSObject
@property (readonly, copy) NSURL *directory;
// Whether a dictionary read from a theme file is a theme (nil: every dictionary is). A file that is not is read as
// nil, like one that cannot be read, and is never written into.
@property (copy, nullable) BOOL (^acceptsColors)(NSDictionary<NSString *, id> *colors);
// Whether a theme is TeXShop's, which is neither renamed nor moved to the Trash (nil: none is). Asked in the coordinated
// write of the folder's record, with the record as it is then.
@property (copy, nullable) BOOL (^keepsTitle)(NSString *title);
// The names of TeXShop's themes that a folder without a record (or with one without the list of copied names) has had,
// as the launch reads such a folder (TSThemesBeforeDelivery, TSColorSupport.h); a record written for it has them as copied. Nil: not known, and any name made here is recorded as the user's.
@property (class, copy, nullable) NSArray<NSString *> *namesCopiedWithoutRecord;
// The names of the themes that come with this TeXShop, as the launch reads them (TSBundledThemeNames, TSColorSupport.h).
// A theme made here under one of them is the user's even when the record does not have the name as copied (the launch
// copied the theme but could not write the record, and the theme was removed since). Nil: none is known.
@property (class, copy, nullable) NSArray<NSString *> *bundledNames;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)initWithDirectory:(NSURL *)directory NS_DESIGNATED_INITIALIZER;
- (nullable NSURL *)URLForTitle:(NSString *)title;
- (nullable NSDictionary<NSString *, id> *)readTitle:(NSString *)title;
- (BOOL)writeColors:(NSDictionary<NSString *, id> *)colors title:(NSString *)title error:(NSError * _Nullable * _Nullable)error;
// Writes the colors that differ between before and after into the theme file as it is at that moment, and keeps its
// other colors. Returns the colors written, or nil; nil also when the file is no longer there (renamed or deleted
// elsewhere), which is not made again, and when it cannot be read as a theme, which is kept as it is. The title
// inside the file is written as the folder names the file (after a rename elsewhere in case only, its new name).
- (nullable NSDictionary<NSString *, id> *)writeChangesFrom:(NSDictionary<NSString *, id> *)before to:(NSDictionary<NSString *, id> *)after title:(NSString *)title error:(NSError * _Nullable * _Nullable)error;

// The themes in the folder (files, not folders), with composed names, in the order of the Finder.
- (NSArray<NSString *> *)titles;
// The listed title of the theme that `title` names (the same, or differing only in case after a rename elsewhere, or
// in its Unicode form), or nil when there is none.
- (nullable NSString *)existingTitleForTitle:(NSString *)title;
// The title itself when no item of the folder has it (in any case, also of the extension), else the title followed by
// the first free number from 2.
- (NSString *)availableTitleForTitle:(NSString *)title;
// Adds a theme under the title or, when it is taken (also meanwhile, by another TeXShop), the next free one; never
// replaces a file. Returns the title given, or nil. A theme made under the name of one of TeXShop's themes that was
// removed from the folder is the user's own (so is one renamed to such a name, or imported under it): the folder's
// record (TSBundledThemesUsersOwnKey, TSLibraryRepair.h) has the name as the user's, written in one coordinated write
// with the theme, and the theme is not made when the record cannot be read (also when it is a link or is not as
// TeXShop writes it) or written. A folder without a record gets one with the name as the user's. Renaming a theme
// (not only in case) or moving it to the Trash takes its old name out of the names of the user's own in the same way,
// once it is done.
- (nullable NSString *)addColors:(NSDictionary<NSString *, id> *)colors title:(NSString *)title error:(NSError * _Nullable * _Nullable)error;
// Renames a theme's file, composing the new title. A change of case only is allowed; another theme with the new title
// is never replaced, and a theme that keepsTitle keeps is not renamed (NSFileWriteNoPermissionError). The colors are
// those of the file when it is moved.
- (BOOL)renameTitle:(NSString *)title to:(NSString *)newTitle error:(NSError * _Nullable * _Nullable)error;
// Moves a theme's file (never a folder) to the Trash, but not one that keepsTitle keeps.
- (BOOL)trashTitle:(NSString *)title error:(NSError * _Nullable * _Nullable)error;
// Copies the theme's file as it is to url, when it can be read as a theme and `check` (what an import of it would
// require) accepts it; else fails (NSFileReadCorruptFileError, or the error of reading the file) and makes or
// replaces nothing at url.
- (BOOL)exportTitle:(NSString *)title toURL:(NSURL *)url check:(nullable BOOL (^)(NSData *data))check error:(NSError * _Nullable * _Nullable)error;
// Adds the colors of a theme file under the file's name (composed), as addColors:title:error: does. The file must be a
// property list of colors that `check` accepts. Returns the title given, or nil.
- (nullable NSString *)importFileAtURL:(NSURL *)url check:(BOOL (^)(NSData *data))check error:(NSError * _Nullable * _Nullable)error;
@end
NS_ASSUME_NONNULL_END
