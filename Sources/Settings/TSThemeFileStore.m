// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSThemeFileStore.h"
#import <sys/stat.h>
static NSError *TSThemeStoreError(NSInteger code, NSString *title)
{
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:@{NSFilePathErrorKey: title}];
}
static BOOL TSThemeIsRegularFile(NSURL *url)
{
    NSDictionary<NSFileAttributeKey, id> *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path ?: @"" error:NULL];
    return [attributes[NSFileType] isEqual:NSFileTypeRegular];
}
// The names in a list of the folder's record, which may hold anything when it was written by hand.
static BOOL TSThemeErrorIsMissingFile(NSError *_Nullable error)
{
    // Whether the error of reading a file says that it is not there (and not that it cannot be reached).
    // A folder on the way that is not one (ENOTDIR) is not a missing file: the folder is not what it should be.
    BOOL missing = NO;
    NSError *_Nullable current = error;
    while (current != nil) {
        NSError *checked = current;
        if ([checked.domain isEqualToString:NSPOSIXErrorDomain] && checked.code == ENOTDIR)
            return NO;
        if ([checked.domain isEqualToString:NSCocoaErrorDomain] && (checked.code == NSFileReadNoSuchFileError || checked.code == NSFileNoSuchFileError))
            missing = YES;
        if ([checked.domain isEqualToString:NSPOSIXErrorDomain] && checked.code == ENOENT)
            missing = YES;
        id next = checked.userInfo[NSUnderlyingErrorKey];
        current = [next isKindOfClass:NSError.class] ? next : nil;
    }
    return missing;
}
// Whether a file looked up in the folder and not found is not there, as TSLibraryPathIsMissing tells it: not when the
// folder is a link whose target is away, or is reached through one.
static BOOL TSThemeFolderIsReached(NSString *folder)
{
    NSString *current = folder;
    while (current.length > 0) {
        struct stat info;
        if (stat(current.fileSystemRepresentation, &info) == 0) return S_ISDIR(info.st_mode);
        if (errno == EACCES) return YES;
        if (errno != ENOENT) return NO;
        if (lstat(current.fileSystemRepresentation, &info) == 0 || errno != ENOENT) return NO;
        NSString *up = current.stringByDeletingLastPathComponent;
        if ([up isEqualToString:current]) return NO;
        current = up;
    }
    return NO;
}
static BOOL TSThemeIsMissing(NSURL *url)
{
    // Nothing at the path, the last component not followed (a link whose target is not there now is there), in a folder
    // that is reached.
    NSError *error = nil;
    if ([NSFileManager.defaultManager attributesOfItemAtPath:url.path ?: @"" error:&error] != nil || !TSThemeErrorIsMissingFile(error))
        return NO;
    return TSThemeFolderIsReached(url.path.stringByDeletingLastPathComponent ?: @"");
}
// The noncharacters of Unicode (U+FDD0 to U+FDEF, and the last two of each plane), which APFS does not take in a name.
static NSCharacterSet *TSThemeNoncharacters(void)
{
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *made = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0xFDD0, 32)];
        for (NSUInteger plane = 0; plane <= 0x10; plane++)
            [made addCharactersInRange:NSMakeRange(plane * 0x10000 + 0xFFFE, 2)];
        set = [made copy];
    });
    return set;
}
// Whether a title can be the name of a theme's file (URLForTitle:): also not too long for a file's name with the
// extension (counted as APFS counts it, in UTF-16 units, here of the composed form).
static BOOL TSThemeTitleIsFileName(NSString *title)
{
    if (title.length == 0 || [title hasPrefix:@"."] ||
        [title rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:"]].location != NSNotFound ||
        [title rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [title rangeOfCharacterFromSet:TSThemeNoncharacters()].location != NSNotFound) return NO;
    NSString *_Nullable filename = [title stringByAppendingPathExtension:@"plist"];
    return filename != nil && filename.precomposedStringWithCanonicalMapping.length <= NAME_MAX;
}
static BOOL TSThemeNamesAreList(id _Nullable value)
{
    if (value == nil || ![value isKindOfClass:NSArray.class]) return NO;
    NSArray *items = value;
    for (id item in items) {
        if (![item isKindOfClass:NSString.class]) return NO;
        NSString *name = item;
        if (!TSThemeTitleIsFileName(name)) return NO;
    }
    return YES;
}
// Whether a record is one TeXShop writes, as TSBundledThemesRecordIsUnreadable tells it.
static BOOL TSThemeRecordIsUnderstood(id _Nullable record)
{
    if (record == nil || ![record isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *lists = record;
    for (id key in lists)
        if (![key isEqual:@"Delivered"] && ![key isEqual:@"UsersOwn"]) return NO;
    id _Nullable delivered = lists[@"Delivered"];
    return TSThemeNamesAreList(lists[@"UsersOwn"]) && (delivered == nil || TSThemeNamesAreList(delivered));
}
// The number of keys in a record's XML (TSBundledThemesRecordIsUnreadable).
static NSUInteger TSThemeRecordKeyCount(NSData *bytes)
{
    NSData *mark = [NSData dataWithBytes:"<key" length:4];
    NSUInteger count = 0;
    NSRange range = NSMakeRange(0, bytes.length);
    for (NSRange found = [bytes rangeOfData:mark options:0 range:range]; found.location != NSNotFound;
         found = [bytes rangeOfData:mark options:0 range:range]) {
        // The start tag may end after white space; <keys> or the like is not a key.
        NSUInteger next = NSMaxRange(found);
        unsigned char after = 0;
        if (next < bytes.length)
            [bytes getBytes:&after range:NSMakeRange(next, 1)];
        if (after == '>' || after == '/' || after == ' ' || after == '\t' || after == '\r' || after == '\n')
            count++;
        range = NSMakeRange(next, bytes.length - next);
    }
    return count;
}
static NSArray<NSString *> *TSThemeRecordNames(id _Nullable list)
{
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if (![list isKindOfClass:NSArray.class]) return names;
    NSArray *items = list;
    for (id name in items)
        if ([name isKindOfClass:NSString.class]) [names addObject:name];
    return names;
}
// Theme names are compared as the folder compares them: in any case and Unicode form (TSLibraryThemeNameKey).
static NSString *TSThemeNameKey(NSString *title)
{
    return [title.decomposedStringWithCanonicalMapping stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping;
}
static BOOL TSThemeRecordNamesContain(NSArray<NSString *> *names, NSString *title)
{
    NSString *key = TSThemeNameKey(title);
    for (NSString *name in names)
        if ([TSThemeNameKey(name) isEqualToString:key]) return YES;
    return NO;
}
static NSArray<NSString *> *_Nullable TSThemeNamesCopiedWithoutRecord;
static NSArray<NSString *> *_Nullable TSThemeBundledNames;
@implementation TSThemeFileStore
+ (nullable NSArray<NSString *> *)namesCopiedWithoutRecord
{
    return TSThemeNamesCopiedWithoutRecord;
}
+ (void)setNamesCopiedWithoutRecord:(nullable NSArray<NSString *> *)names
{
    TSThemeNamesCopiedWithoutRecord = [names copy];
}
+ (nullable NSArray<NSString *> *)bundledNames
{
    return TSThemeBundledNames;
}
+ (void)setBundledNames:(nullable NSArray<NSString *> *)names
{
    TSThemeBundledNames = [names copy];
}
- (instancetype)initWithDirectory:(NSURL *)directory
{
    self = [super init];
    if (self == nil) return nil;
    NSURL *standardized = directory.URLByStandardizingPath;
    if (standardized == nil) return nil;
    _directory = [standardized copy];
    return self;
}
- (nullable NSURL *)URLForTitle:(NSString *)title
{
    if (!TSThemeTitleIsFileName(title)) return nil;
    NSString *filename = [title stringByAppendingPathExtension:@"plist"];
    if (filename == nil) return nil;
    NSURL *url = [self.directory URLByAppendingPathComponent:filename];
    // Existing symlinks must not redirect either editing or cloning outside Colors.
    NSString *path = url.path;
    if (path == nil) return nil;
    NSDictionary<NSFileAttributeKey, id> *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
    if ([attributes[NSFileType] isEqual:NSFileTypeSymbolicLink]) return nil;
    if (![url.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath isEqual:self.directory.URLByResolvingSymlinksInPath]) return nil;
    return url;
}
- (nullable NSDictionary<NSString *, id> *)readTitle:(NSString *)title
{
    NSURL *url = [self URLForTitle:title];
    if (url == nil) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (data == nil) return nil;
    id colors = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    if (![colors isKindOfClass:NSDictionary.class]) return nil;
    BOOL (^accepts)(NSDictionary<NSString *, id> *) = self.acceptsColors;
    return accepts == nil || accepts(colors) ? colors : nil;
}
- (BOOL)writeColors:(NSDictionary<NSString *, id> *)colors title:(NSString *)title error:(NSError **)error
{
    NSURL *url = [self URLForTitle:title];
    if (url == nil) {
        if (error != NULL) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteInvalidFileNameError userInfo:nil];
        return NO;
    }
    NSMutableDictionary<NSString *, id> *copy = [colors mutableCopy];
    copy[@"Title"] = title;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:copy format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if (data == nil) return NO;
    // Coordinated with the update of the bundled themes at the launch of another TeXShop.
    __block BOOL written = NO;
    __block NSError *writeError = nil;
    NSError *coordinationError = nil;
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForReplacing error:&coordinationError byAccessor:^(NSURL *fileURL) {
        NSError *accessError = nil;
        written = [data writeToURL:fileURL options:NSDataWritingAtomic error:&accessError];
        writeError = accessError;
    }];
    if (!written && error != NULL) *error = writeError ?: coordinationError;
    return written;
}
// Another TeXShop, the one-time update of the bundled colors or another save in this TeXShop may have changed other
// colors of the file since it was read. The file is read again, the changed colors put in it and the result written in
// one coordinated write, so that two saves that change different colors keep both.
- (nullable NSDictionary<NSString *, id> *)writeChangesFrom:(NSDictionary<NSString *, id> *)before to:(NSDictionary<NSString *, id> *)after title:(NSString *)title error:(NSError **)error
{
    NSURL *url = [self URLForTitle:title];
    if (url == nil) {
        if (error != NULL) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteInvalidFileNameError userInfo:nil];
        return nil;
    }
    __block NSDictionary<NSString *, id> *written = nil;
    __block NSError *writeError = nil;
    NSError *coordinationError = nil;
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForReplacing error:&coordinationError byAccessor:^(NSURL *fileURL) {
        // A theme renamed or deleted elsewhere is not made again under its old name.
        if (!TSThemeIsRegularFile(fileURL)) {
            writeError = TSThemeStoreError(NSFileNoSuchFileError, title);
            return;
        }
        // A file that cannot be read (changed elsewhere into something else) is kept as it is: the save fails.
        NSDictionary<NSString *, id> *current = [self readTitle:title];
        if (current == nil) {
            writeError = TSThemeStoreError(NSFileReadCorruptFileError, title);
            return;
        }
        NSMutableDictionary<NSString *, id> *colors = [current mutableCopy];
        NSMutableSet<NSString *> *keys = [NSMutableSet setWithArray:after.allKeys];
        [keys addObjectsFromArray:before.allKeys];
        [keys removeObject:@"Title"];
        for (NSString *key in keys) {
            id now = after[key];
            if (now == before[key] || [now isEqual:before[key]]) continue;
            if (now != nil)
                colors[key] = now;
            else
                [colors removeObjectForKey:key];
        }
        // The title inside is the file's name as the folder has it: a rename elsewhere in case only (in Finder or in
        // another TeXShop) leaves a file that `title` still finds.
        colors[@"Title"] = [self existingTitleForTitle:title] ?: title;
        NSError *accessError = nil;
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:colors format:NSPropertyListXMLFormat_v1_0 options:0 error:&accessError];
        if (data != nil && [data writeToURL:fileURL options:NSDataWritingAtomic error:&accessError])
            written = [colors copy];
        writeError = accessError;
    }];
    if (written == nil && error != NULL) *error = writeError ?: coordinationError;
    return written;
}
// Every name in the folder that a theme could have, in any case of its extension and whatever the item is: a new
// theme never takes one of them.
- (NSArray<NSString *> *)takenTitles
{
    NSMutableArray<NSString *> *taken = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.directory.path ?: @"" error:NULL])
        if ([name.pathExtension compare:@"plist" options:NSCaseInsensitiveSearch] == NSOrderedSame)
            [taken addObject:name.stringByDeletingPathExtension.precomposedStringWithCanonicalMapping];
    return taken;
}
- (NSArray<NSString *> *)titles
{
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.directory.path ?: @"" error:NULL]) {
        if (![name.pathExtension isEqualToString:@"plist"] || [name hasPrefix:@"."]) continue;
        // The file system may give a name decomposed (NFD); the names kept in the settings are composed.
        NSString *title = name.stringByDeletingPathExtension.precomposedStringWithCanonicalMapping;
        NSURL *url = [self URLForTitle:title];
        // A folder or anything else that is not a file is not a theme.
        if (url != nil && TSThemeIsRegularFile(url) && ![titles containsObject:title]) [titles addObject:title];
    }
    [titles sortUsingSelector:@selector(localizedStandardCompare:)];
    return titles;
}
- (nullable NSString *)existingTitleForTitle:(NSString *)title
{
    NSString *composed = title.precomposedStringWithCanonicalMapping;
    NSArray<NSString *> *titles = [self titles];
    if ([titles containsObject:composed]) return composed;
    for (NSString *listed in titles)
        if ([listed caseInsensitiveCompare:composed] == NSOrderedSame) return listed;
    return nil;
}
- (BOOL)hasTitle:(NSString *)title except:(nullable NSString *)except
{
    NSString *_Nullable exceptedOrNil = except;
    for (NSString *existing in [self takenTitles]) {
        if (exceptedOrNil != nil) {
            NSString *excepted = exceptedOrNil;
            if ([existing isEqualToString:excepted]) continue;
        }
        if ([existing compare:title options:NSCaseInsensitiveSearch] == NSOrderedSame) return YES;
    }
    return NO;
}
// The folder keeps a record of TeXShop's themes (TSLibraryRepair.h, written at launch): the names it has had of them
// ("Delivered"), and those of these names that stand for a theme of the user's own ("UsersOwn"). A name the folder has
// had is free again once TeXShop's theme was removed. The theme made under it here (added, imported or renamed to it)
// is the user's, so the name joins the names of the user's own as the theme is made: the theme list and every later
// launch then take it as the user's. The name stays the user's until the theme is renamed (not only in case) or moved
// to the Trash here, and it is taken out once that is done (a theme removed elsewhere leaves it the user's, so that
// TeXShop's is never put in its place). A record that is missing does not tell which names the folder has had, unless
// the names a folder without a record has had are known (namesCopiedWithoutRecord, as the launch reads such a folder):
// the record written then has them as copied. Otherwise the name is recorded whatever it is. So is the name of a theme
// that comes with this TeXShop (bundledNames), which the folder may have had without the record having it. A record that
// is there but cannot be read, or is a link, or is not as TeXShop writes it, is left alone, and nothing is done. The
// Lite and Dark themes stay TeXShop's: TeXShop makes them again whenever they are missing.
// The record is changed, and the theme made, renamed or moved to the Trash (the action), in one coordinated write of
// the record, as the launch of another TeXShop writes it (TSDeliverBundledThemesIntoDirectory) and Settings in another
// TeXShop changes it: no one else changes the record or makes a theme under the name in between. The action is not
// taken when the record cannot be written (also when it only has an old name to give up afterwards); the record is put
// back when the action fails.
static BOOL TSThemeWriteRecord(NSURL *url, NSDictionary<NSString *, id> *record, NSArray<NSString *> *names, NSError **error)
{
    NSMutableDictionary<NSString *, id> *changed = [record mutableCopy];
    changed[@"UsersOwn"] = names;
    NSData *_Nullable data = [NSPropertyListSerialization dataWithPropertyList:changed format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if (data == nil) return NO;
    NSData *bytes = data;
    return [bytes writeToURL:url options:NSDataWritingAtomic error:error];
}
- (BOOL)recordAdding:(nullable NSString *)added removing:(nullable NSString *)removed error:(NSError **)error during:(BOOL (^)(NSFileCoordinator *coordinator, NSError **actionError))action
{
    if (added != nil && TSThemeRecordNamesContain(@[@"LiteTheme", @"DarkTheme"], added)) added = nil;
    NSString *_Nullable leaving = removed;
    // A change of case only keeps the name the user's.
    if (added != nil && removed != nil && [TSThemeNameKey(added) isEqualToString:TSThemeNameKey(removed)]) removed = nil;
    NSURL *url = [self.directory URLByAppendingPathComponent:@".BundledThemes.plist"];
    __block BOOL ran = NO, recorded = NO, done = NO;
    __block NSError *recordError = nil, *actionError = nil;
    NSError *coordinationError = nil;
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForReplacing error:&coordinationError byAccessor:^(NSURL *fileURL) {
        ran = YES;
        NSDictionary<NSString *, id> *record = @{};
        // A record that is a link is not written (that would put a file in place of the link), nor read: it stops it, as
        // one that cannot be read (TSBundledThemesRecordIsUnreadable).
        NSDictionary<NSFileAttributeKey, id> *_Nullable attributes = [NSFileManager.defaultManager attributesOfItemAtPath:fileURL.path ?: @"" error:NULL];
        if (attributes != nil) {
            NSDictionary<NSFileAttributeKey, id> *found = attributes;
            if ([NSFileTypeSymbolicLink isEqual:found[NSFileType]]) {
                recordError = TSThemeStoreError(NSFileWriteNoPermissionError, added ?: removed ?: @"");
                return;
            }
        }
        // Only a record that is not there is taken as missing: one that cannot be read (nor even looked at, or a link
        // to one that is not there now) stops it.
        NSError *readError = nil;
        NSData *_Nullable original = [NSData dataWithContentsOfURL:fileURL options:0 error:&readError];
        if (original == nil && !(TSThemeErrorIsMissingFile(readError) && TSThemeIsMissing(fileURL))) {
            recordError = readError;
            return;
        }
        if (original != nil) {
            NSData *bytes = original;
            id _Nullable read = [NSPropertyListSerialization propertyListWithData:bytes options:NSPropertyListImmutable format:NULL error:NULL];
            // One that cannot be understood stops it too (TSBundledThemesRecordIsUnreadable): it is not written over.
            // So does one not written as TeXShop writes it: in XML, with each key once.
            // (The whole file is one XML document: Foundation reads a property list that is followed by more, and one in
            // another format.)
            NSDictionary *_Nullable lists = TSThemeRecordIsUnderstood(read) && [[[NSXMLParser alloc] initWithData:bytes] parse] ? read : nil;
            if (lists == nil || TSThemeRecordKeyCount(bytes) != lists.count) {
                recordError = TSThemeStoreError(NSFileReadCorruptFileError, added ?: removed ?: @"");
                return;
            }
            record = read;
        }
        // A theme of TeXShop's (as the record now has it) is neither renamed nor moved to the Trash.
        BOOL (^_Nullable keeps)(NSString *title) = self.keepsTitle;
        if (leaving != nil && keeps != nil) {
            NSString *title = leaving;
            if (keeps(title)) {
                recordError = TSThemeStoreError(NSFileWriteNoPermissionError, title);
                return;
            }
        }
        NSArray<NSString *> *_Nullable copied = TSThemeFileStore.namesCopiedWithoutRecord;
        if (![record[@"Delivered"] isKindOfClass:NSArray.class] && copied != nil) {
            NSMutableDictionary<NSString *, id> *known = [record mutableCopy];
            known[@"Delivered"] = copied;
            record = known;
        }
        id _Nullable delivered = record[@"Delivered"];
        NSArray<NSString *> *names = TSThemeRecordNames(record[@"UsersOwn"]);
        NSMutableArray<NSString *> *updated = [names mutableCopy];
        if (added != nil) {
            NSString *title = added;
            NSArray<NSString *> *_Nullable bundled = TSThemeFileStore.bundledNames;
            BOOL had = ![delivered isKindOfClass:NSArray.class] || TSThemeRecordNamesContain(TSThemeRecordNames(delivered), title) ||
                (bundled != nil && TSThemeRecordNamesContain(bundled, title));
            if (had && !TSThemeRecordNamesContain(updated, title))
                [updated addObject:title];
        }
        // An old name to give up afterwards needs a record that can be written: it is written now, before the action.
        BOOL wrote = NO;
        if (![updated isEqualToArray:names] || (removed != nil && TSThemeRecordNamesContain(names, removed))) {
            NSError *writeError = nil;
            if (!TSThemeWriteRecord(fileURL, record, updated, &writeError)) {
                recordError = writeError;
                return;
            }
            wrote = YES;
        }
        recorded = YES;
        NSError *failure = nil;
        done = action(coordinator, &failure);
        actionError = failure;
        if (!done) {
            if (wrote && original != nil) {
                NSData *bytes = original;
                [bytes writeToURL:fileURL options:NSDataWritingAtomic error:NULL];
            } else if (wrote)
                [NSFileManager.defaultManager removeItemAtURL:fileURL error:NULL];
            return;
        }
        // The old name is taken out once the theme is renamed or in the Trash: until then it is still the user's.
        if (removed != nil) {
            NSString *key = TSThemeNameKey(removed);
            NSMutableArray<NSString *> *kept = [NSMutableArray array];
            for (NSString *name in updated)
                if (![TSThemeNameKey(name) isEqualToString:key]) [kept addObject:name];
            if (![kept isEqualToArray:updated]) TSThemeWriteRecord(fileURL, record, kept, NULL);
        }
    }];
    if (ran && recorded) {
        if (!done && error != NULL) *error = actionError;
        return done;
    }
    // Told as a failure to save the theme: the record is a hidden file of the folder.
    NSError *_Nullable cause = recordError ?: coordinationError;
    NSInteger code = cause != nil && [cause.domain isEqualToString:NSCocoaErrorDomain] ? cause.code : NSFileWriteUnknownError;
    NSString *title = added ?: removed ?: @"";
    NSMutableDictionary<NSErrorUserInfoKey, id> *info = [NSMutableDictionary dictionaryWithObject:title forKey:NSFilePathErrorKey];
    if (cause != nil) info[NSUnderlyingErrorKey] = cause;
    if (error != NULL) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
    return NO;
}
- (NSString *)availableTitleForTitle:(NSString *)title
{
    if (![self hasTitle:title except:nil]) return title;
    for (NSUInteger number = 2; ; number++) {
        NSString *candidate = [NSString stringWithFormat:@"%@ %lu", title, (unsigned long)number];
        if (![self hasTitle:candidate except:nil]) return candidate;
    }
}
- (nullable NSString *)addColors:(NSDictionary<NSString *, id> *)colors title:(NSString *)title error:(NSError **)error
{
    // The file is created only where none is: another TeXShop may take the free name meanwhile, and the next one
    // is tried.
    for (NSUInteger attempt = 0; attempt < 100; attempt++) {
        NSString *candidate = [self availableTitleForTitle:title];
        NSURL *url = [self URLForTitle:candidate];
        if (url == nil) {
            if (error != NULL) *error = TSThemeStoreError(NSFileWriteInvalidFileNameError, candidate);
            return nil;
        }
        NSMutableDictionary<NSString *, id> *copy = [colors mutableCopy];
        copy[@"Title"] = candidate;
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:copy format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
        if (data == nil) return nil;
        NSError *failure = nil;
        BOOL written = [self recordAdding:candidate removing:nil error:&failure during:^BOOL(NSFileCoordinator *coordinator, NSError **actionError) {
            __block BOOL made = NO;
            __block NSError *writeError = nil;
            NSError *coordinationError = nil;
            [coordinator coordinateWritingItemAtURL:url options:0 error:&coordinationError byAccessor:^(NSURL *fileURL) {
                NSError *accessError = nil;
                made = [data writeToURL:fileURL options:NSDataWritingWithoutOverwriting error:&accessError];
                writeError = accessError;
            }];
            if (!made && actionError != NULL) *actionError = writeError ?: coordinationError;
            return made;
        }];
        if (written) return candidate;
        // A name taken meanwhile (by a file put into the folder elsewhere) is passed over.
        if (!([failure.domain isEqualToString:NSCocoaErrorDomain] && failure.code == NSFileWriteFileExistsError) &&
            !([failure.domain isEqualToString:NSPOSIXErrorDomain] && failure.code == EEXIST)) {
            if (error != NULL) *error = failure;
            return nil;
        }
    }
    if (error != NULL) *error = TSThemeStoreError(NSFileWriteFileExistsError, title);
    return nil;
}
- (BOOL)renameTitle:(NSString *)title to:(NSString *)proposed error:(NSError **)error
{
    NSString *newTitle = proposed.precomposedStringWithCanonicalMapping;
    if ([title isEqualToString:newTitle]) return YES;
    NSURL *from = [self URLForTitle:title], *to = [self URLForTitle:newTitle];
    if (from == nil || to == nil) {
        if (error != NULL) *error = TSThemeStoreError(NSFileWriteInvalidFileNameError, newTitle);
        return NO;
    }
    if ([self hasTitle:newTitle except:title]) {
        if (error != NULL) *error = TSThemeStoreError(NSFileWriteFileExistsError, newTitle);
        return NO;
    }
    // The old name no longer stands for a theme of the user's own.
    return [self recordAdding:newTitle removing:title error:error during:^BOOL(NSFileCoordinator *coordinator, NSError **actionError) {
        return [self moveTitle:title to:newTitle from:from to:to coordinator:coordinator error:actionError];
    }];
}
- (BOOL)moveTitle:(NSString *)title to:(NSString *)newTitle from:(NSURL *)from to:(NSURL *)to coordinator:(NSFileCoordinator *)coordinator error:(NSError **)error
{
    // The theme is read, moved and given its new title inside it in one coordinated write: a color saved meanwhile
    // (writeChangesFrom:) waits for it, and one saved before it is kept.
    __block BOOL renamed = NO;
    __block NSError *renameError = nil;
    NSError *coordinationError = nil;
    [coordinator coordinateWritingItemAtURL:from options:NSFileCoordinatorWritingForMoving writingItemAtURL:to options:NSFileCoordinatorWritingForReplacing
                                      error:&coordinationError byAccessor:^(NSURL *oldURL, NSURL *newURL) {
        if ([self hasTitle:newTitle except:title]) {
            renameError = TSThemeStoreError(NSFileWriteFileExistsError, newTitle);
            return;
        }
        NSDictionary<NSString *, id> *colors = TSThemeIsRegularFile(oldURL) ? [self readTitle:title] : nil;
        if (colors == nil) {
            renameError = TSThemeStoreError(NSFileReadCorruptFileError, title);
            return;
        }
        NSMutableDictionary<NSString *, id> *titled = [colors mutableCopy];
        titled[@"Title"] = newTitle;
        NSError *accessError = nil;
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:titled format:NSPropertyListXMLFormat_v1_0 options:0 error:&accessError];
        if (data == nil || ![NSFileManager.defaultManager moveItemAtURL:oldURL toURL:newURL error:&accessError]) {
            renameError = accessError;
            return;
        }
        // Not reported as moved: a save waiting for the old name then finds no file and fails (writeChangesFrom:),
        // instead of writing the old title into the renamed file.
        if (![data writeToURL:newURL options:NSDataWritingAtomic error:&accessError]) {
            [NSFileManager.defaultManager moveItemAtURL:newURL toURL:oldURL error:NULL];
            renameError = accessError;
            return;
        }
        renamed = YES;
    }];
    if (!renamed && error != NULL) *error = renameError ?: coordinationError;
    return renamed;
}
- (BOOL)trashTitle:(NSString *)title error:(NSError **)error
{
    NSURL *url = [self URLForTitle:title];
    // Only a theme's file is moved to the Trash, never a folder that has a theme's name.
    if (url == nil || !TSThemeIsRegularFile(url)) {
        if (error != NULL) *error = TSThemeStoreError(NSFileNoSuchFileError, title);
        return NO;
    }
    // The name no longer stands for a theme of the user's own.
    return [self recordAdding:nil removing:title error:error during:^BOOL(NSFileCoordinator *coordinator, NSError **actionError) {
        return [NSFileManager.defaultManager trashItemAtURL:url resultingItemURL:NULL error:actionError];
    }];
}
- (BOOL)exportTitle:(NSString *)title toURL:(NSURL *)url check:(nullable BOOL (^)(NSData *data))check error:(NSError **)error
{
    NSURL *from = [self URLForTitle:title];
    NSData *data = from != nil ? [NSData dataWithContentsOfURL:from options:0 error:error] : nil;
    if (data == nil) {
        if (from == nil && error != NULL) *error = TSThemeStoreError(NSFileNoSuchFileError, title);
        return NO;
    }
    // Only a file that can be read as a theme (as Settings reads it, acceptsColors) is exported: one changed elsewhere
    // into something else would not be imported again. Nothing is made where it was to go.
    id colors = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    BOOL (^accepts)(NSDictionary<NSString *, id> *) = self.acceptsColors;
    if (![colors isKindOfClass:NSDictionary.class] || (accepts != nil && !accepts(colors)) || (check != nil && !check(data))) {
        if (error != NULL) *error = TSThemeStoreError(NSFileReadCorruptFileError, title);
        return NO;
    }
    return [data writeToURL:url options:NSDataWritingAtomic error:error];
}
- (nullable NSString *)importFileAtURL:(NSURL *)url check:(BOOL (^)(NSData *data))check error:(NSError **)error
{
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    if (data == nil) return nil;
    id colors = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    if (![colors isKindOfClass:NSDictionary.class] || !check(data)) {
        if (error != NULL) *error = TSThemeStoreError(NSFileReadCorruptFileError, url.lastPathComponent ?: @"");
        return nil;
    }
    NSString *base = url.URLByDeletingPathExtension.lastPathComponent.precomposedStringWithCanonicalMapping ?: @"";
    return [self addColors:colors title:base error:error];
}
@end
